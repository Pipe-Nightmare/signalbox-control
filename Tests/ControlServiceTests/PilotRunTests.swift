import Foundation
import Network
import Security
import SignalboxCore
import Testing
@testable import SignalboxControl

// The pilot caller (S-108) through the live service, on this Mac's loopback address only. The Worker is the
// test's own stand-in over real lanes, with the throwaway fixture identities of the test bundle imported into
// memory, never into a Keychain. The verifier is files this test writes in the shapes claude-config's intake
// (`verification_fleet/intake.py`) and prepared-product export publish. Every directory is a disposable private
// one; no test reads the live pilot directory, records file or verifier.

// MARK: - Helpers

private final class BundleAnchor {}
private let generation = UUID(uuidString: "77777777-7777-4777-8777-777777777777")!
private let commit = String(repeating: "b", count: 40)
private let tree = String(repeating: "a", count: 40)
private let otherTree = String(repeating: "c", count: 40)
private let key = "moon-cola"
private let carvedTest = "FixtureTests/CarvedTests/testA"
private let keptTest = "FixtureTests/KeptTests/testB"
private let universe = [carvedTest, keptTest].map { ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: $0) }
// The carve names its whole suite, as the verifier's export and the Worker take it (B-19).
private let carve = ArtifactPartition(identifier: "unit-a", kind: .simulatorUnit, bundlePaths: ["Fixture.app"], testIdentifiers: ["FixtureTests/CarvedTests"])

private func sha(_ text: String) -> String { ResultCollector.sha256(Data(text.utf8)) }
private func der(_ identity: SecIdentity) throws -> Data {
    var certificate: SecCertificate?
    #expect(SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess)
    return SecCertificateCopyData(try #require(certificate)) as Data
}
private func caller() -> WorkerIntroduction.Worker {
    WorkerIntroduction.Worker(machine: MachineIdentity(installationID: UUID(uuidString: "A0000001-0000-4000-8000-000000000001")!),
                              instanceID: UUID(uuidString: "B0000001-0000-4000-8000-000000000001")!)
}
/// One report as a Worker frames it: a full snapshot, protocol 1.1.
private func frame(_ report: ReadinessReport, sequence: UInt64 = 1, reply: UUID? = nil) -> ControlFrame {
    let named = SourceIdentity(machine: caller().machine, localSourceID: "worker-readiness")
    let event = SnapshotEvent(source: named, generation: generation, sequence: sequence, receivedAtNanoseconds: 0, kind: .full)
    return ControlFrame(version: ProtocolVersion(major: 1, minor: 1), requestID: UUID(),
                        operation: .readinessSnapshot(ReadinessSnapshot(event: event, report: report, inReplyTo: reply)))
}
private final class StoredCertificate: LinkKeychain, @unchecked Sendable {
    let stored: Data?
    init(_ certificate: Data?) { stored = certificate }
    func certificate(label: String) throws -> Data? { stored }
    func publicKey(label: String) throws -> Data? { nil }
    func createKey(label: String) throws -> Data { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
    func sign(_ message: Data, label: String) throws -> Data { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
    func addCertificate(_ certificate: Data, label: String) throws { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
}
private final class MemoryRecords: LinkIdentityRecordStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: LinkIdentityRecord?
    init(_ record: LinkIdentityRecord?) { stored = record }
    func load() throws -> LinkIdentityRecord? { lock.lock(); defer { lock.unlock() }; return stored }
    func save(_ record: LinkIdentityRecord) throws { lock.lock(); stored = record; lock.unlock() }
}
private struct Credentials: LinkCredentialSource, @unchecked Sendable {
    var identity: SecIdentity?
    func identity(label: String) throws -> SecIdentity? { identity }
}
/// The listener's interval, run by hand on its own queue.
private final class ManualTicker: LinkTicker, @unchecked Sendable {
    private let lock = NSLock()
    private var tick: (@Sendable () -> Void)?
    private var queue: DispatchQueue?
    func start(every seconds: TimeInterval, on queue: DispatchQueue, _ tick: @escaping @Sendable () -> Void) {
        lock.lock(); self.queue = queue; self.tick = tick; lock.unlock()
    }
    func cancel() { lock.lock(); tick = nil; lock.unlock() }
    func fire() {
        lock.lock(); let tick = self.tick, queue = self.queue; lock.unlock()
        if let tick, let queue { queue.sync(execute: tick) }
    }
}
private struct IdleStudio: StudioObserving {
    func observe() async -> StudioState {
        StudioState(status: .idle, jobLabels: [], ageSeconds: 1, lastKnownJobCount: 0, availableCapacity: 2, degraded: nil)
    }
}
@available(macOS 15.0, *)
private func bundled(_ name: String) throws -> SecIdentity {
    let url = try #require(Bundle(for: BundleAnchor.self).url(forResource: "link-test-" + name, withExtension: "p12"))
    var items: CFArray?
    let options = [kSecImportExportPassphrase as String: "fixture-only", kSecImportToMemoryOnly as String: true] as CFDictionary
    #expect(SecPKCS12Import(try Data(contentsOf: url) as CFData, options, &items) == errSecSuccess)
    let value = try #require((items as? [[String: Any]])?.first?[kSecImportItemIdentity as String])
    return value as! SecIdentity
}
/// The time limit of a case that drives a linked Worker; the bench's reads wait most of it (B-37).
private let linkedCaseMinutes = 1
@MainActor private func eventually(_ what: String, within seconds: TimeInterval = 10, _ condition: () -> Bool) async {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    #expect(condition(), Comment(rawValue: what))
}
/// A directory under the temporary root with every link resolved, so the readers' no-link checks stay intact.
private func scratch(_ name: String, mode: Int = 0o700) throws -> URL {
    let parent = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
    defer { free(parent) }
    let url = URL(fileURLWithPath: String(cString: parent)).appendingPathComponent("sbx-s108-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: mode])
    return url
}

/// One Studio with its live link on loopback, a pilot directory, and one verifier run's files for one candidate.
@MainActor private final class Bench {
    let clock = SteppedClock(Date(timeIntervalSince1970: 1_800_000_000))
    let mono = SteppedMonotonicClock()
    let ticker = ManualTicker()
    let records = MemoryRecords(LinkIdentityRecord(installationID: UUID(uuidString: "C0000001-0000-4000-8000-000000000001")!,
                                                   instanceID: UUID(uuidString: "C0000001-0000-4000-8000-000000000002")!, startCounter: 4))
    let fixture: PilotFixture
    let base: URL
    let controllerKey: SecIdentity, workerKey: SecIdentity
    let certificate: Data
    let run = UUID()
    var live: LiveLink!
    var host: ControlServiceHost!
    var started: LinkListener.Started!
    var product: TransferFixture.Package!
    var residual: ArtifactManifest!
    let double = VerifierDouble()
    var logs: URL { base.appendingPathComponent("logs") }
    var metadata: URL { base.appendingPathComponent("metadata") }
    var evidence: URL { base.appendingPathComponent("evidence") }
    var authority: URL { base.appendingPathComponent("authority") }
    var pilot: URL { fixture.source.directory }
    var worker: MachineIdentity { caller().machine }
    var studio: MachineIdentity { started.controller.machine }
    var deadline: Int64 { Int64(clock.now().timeIntervalSince1970) + 600 }

    private init(controller: SecIdentity, worker: SecIdentity) throws {
        controllerKey = controller; workerKey = worker
        certificate = try der(controller)
        fixture = try PilotFixture()
        // Foundation's own canonical form (/var, not /private/var), as the evidence root and the package must be.
        base = try scratch("verifier").resolvingSymlinksInPath()
    }
    static func make() async throws -> Bench? {
        guard #available(macOS 15.0, *) else { return nil }
        let bench = try Bench(controller: try bundled("controller"), worker: try bundled("worker"))
        try await bench.startLink()
        try bench.publish()
        return bench
    }
    func remove() {
        live?.stop()
        try? TransferFixture.remove(logs.appendingPathComponent("prepared-v1"))
        try? FileManager.default.removeItem(at: base)
        fixture.remove()
    }
    func startLink() async throws {
        let manager = LinkIdentityManager(keychain: StoredCertificate(certificate), records: records)
        live = LiveLink(manager: manager, credentials: Credentials(identity: controllerKey),
                        store: FilePairingStore(url: base.appendingPathComponent("pairing-records.json")),
                        clock: clock, monotonic: mono, port: 0, bind: .loopback, ticker: ticker)
        host = ControlServiceHost(observer: IdleStudio(), link: live, monotonic: mono, optIn: fixture.source)
        let opened: LinkListener.Started = try #require(await live.start())
        started = opened
    }
    func runner(alive: Bool = true) -> PilotRunner {
        PilotRunner(host: host, live: live, policy: fixture.source, directory: pilot, clock: clock,
                    pause: { try? await Task.sleep(for: .milliseconds(20)) }, scripts: base,
                    aggregator: double, unpack: { _, output, _ in
                        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
                    }, verifierAlive: { _ in alive })
    }
    func grant(_ candidate: String = tree, worker: UUID? = nil) throws {
        try fixture.store(.current(worker: worker ?? self.worker.installationID,
            pilot: PilotAuthorization(repositoryKey: key, worker: worker ?? self.worker.installationID, candidateTree: candidate)))
    }
    func revoke() throws { try fixture.store(.current(worker: worker.installationID)) }

    /// What the verifier publishes in its intake run, up to the binding it links after its export, and the owner's
    /// request for it.
    func publish(scope partition: String? = "unit-a", challenge: ((inout [String: Any]) -> Void)? = nil,
                 reference: ((inout [String: Any]) -> Void)? = nil, planned amendPlan: ((inout [String: Any]) -> Void)? = nil,
                 bound: Bool = true, binding amendBinding: ((inout [String: Any]) -> Void)? = nil,
                 request change: ((inout PilotRequest) -> Void)? = nil) throws {
        let manager = FileManager.default
        for url in [logs, metadata, evidence, authority] where !manager.fileExists(atPath: url.path) {
            try manager.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        if product == nil {
            let staging = try scratch("product")
            let written = try TransferFixture.write(into: staging, partition: carve, candidate: tree)
            try manager.moveItem(at: written.product.root, to: logs.appendingPathComponent("prepared-v1"))
            try? manager.removeItem(at: staging)
            product = written
            residual = PartitionFixture.planned(try PartitionPlanner.select(universe: universe, identifier: carve.identifier, suites: carve.testIdentifiers, names: ["FixtureTests": "Fixture.app"])
                .get().residual!.partition, candidate: tree).manifest
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
        func write(_ value: Any, _ url: URL) throws {
            try? manager.removeItem(at: url)
            try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]).write(to: url)
        }
        let owner: [String: Any] = ["machine_id": studio.installationID.uuidString, "boot_session_id": generation.uuidString,
                                    "pid": Int(getpid()), "process_start": "fixture-start"]
        let gateRun = RunIdentity(controller: started.controller, runID: run)
        let envelope = RunEnvelope(identity: gateRun, repository: RepositoryIdentity(key: key), candidateCommit: commit,
                                   candidateTree: tree, plan: "Unit", configuration: partition == nil ? nil : "Debug", partitionID: partition)
        let registration: [String: Any] = ["registration_path": logs.path, "status": "available", "owner": owner,
                                           "envelope": try object(envelope), "candidate_commit": commit, "candidate_tree": tree]
        try write(registration, logs.appendingPathComponent("run-envelope.json"))
        let registered = ResultCollector.sha256(try Data(contentsOf: logs.appendingPathComponent("run-envelope.json")))
        var intake: [String: Any] = ["api": StudioIntake.api, "owner": owner, "registration_sha256": registered, "nonce": sha("nonce")]
        challenge?(&intake)
        try write(intake, logs.appendingPathComponent("intake.json"))
        var prepared: [String: Any] = ["version": 1, "api": "verifier-prepared-product-v1", "manifestDigest": try object(product.product.manifestDigest),
            "manifest": try object(product.manifest), "provenanceDigest": try object(product.product.provenanceDigest),
            "relocation": "testroot-relative-only-v1; execution relocation unverified", "fullGateProof": false]
        reference?(&prepared)
        try write(prepared, logs.appendingPathComponent("prepared-product-reference.json"))
        try write(try object(ArtifactRemoteEvidence(manifestDigest: product.product.manifestDigest, relocationVerified: true)),
                  logs.appendingPathComponent("prepared-remote-evidence.json"))

        // The intake plan is the aggregate request Control will build, without its results, and without the
        // exported partition's digest: the plan is fixed before the build (D-50, claude-config S-116).
        let gate = GateDescription(run: gateRun, repositoryKey: key, candidateCommit: commit, candidateTree: tree, plan: "Unit",
            configurations: ["Debug"], bundlePathsByName: ["FixtureTests": "Fixture.app"], verifier: studio, evidenceRoot: evidence)
        let residualDigest = try residual.digest()
        let required = [
            RequiredResultPartition(manifest: product.manifest, manifestDigest: product.product.manifestDigest,
                currentAttempt: AttemptIdentity(run: gateRun, partitionID: carve.identifier, generation: 1), expectedTests: [universe[0]]),
            RequiredResultPartition(manifest: residual, manifestDigest: residualDigest,
                currentAttempt: AttemptIdentity(run: gateRun, partitionID: PartitionPlanner.residualIdentifier, generation: 1),
                expectedTests: [universe[1]])
        ]
        let collector = ResultCollector(gate: gate, required: required, aggregator: VerifierDouble(), verifier: HeldReceipts(),
                                        requests: base.appendingPathComponent("unused"))
        let built = try #require(collector.request().data)
        var body = try #require(try JSONSerialization.jsonObject(with: built) as? [String: Any])
        body.removeValue(forKey: "results")
        body["required"] = try #require(body["required"] as? [[String: Any]]).map { item in
            var item = item
            if item["partition_id"] as? String == carve.identifier { item["manifest_sha256"] = NSNull() }
            return item
        }
        var plan: [String: Any] = ["api": StudioIntake.api, "request": body, "authority_root": authority.path,
            "executors": [carve.identifier: worker.installationID.uuidString.lowercased(),
                          PartitionPlanner.residualIdentifier: studio.installationID.uuidString.lowercased()],
            "carved": ["FixtureTests/CarvedTests"], "wait_seconds": 60]
        amendPlan?(&plan)
        try write(plan, metadata.appendingPathComponent("intake-plan.json"))

        // After the export, the verifier links its binding (`verifier-intake.py bind`), once, after the reference.
        let bindingURL = logs.appendingPathComponent(PilotVerifierRun.bindingFile)
        try? manager.removeItem(at: bindingURL)
        if bound {
            var document: [String: Any] = ["api": StudioIntake.api, "kind": "export-binding", "nonce": intake["nonce"] ?? "",
                "registration_sha256": registered, "run_id": run.uuidString.lowercased(),
                "plan_sha256": ResultCollector.sha256(try Data(contentsOf: metadata.appendingPathComponent("intake-plan.json"))),
                "partition_id": carve.identifier, "generation": 1, "manifest_sha256": product.product.manifestDigest.sha256,
                "reference": "prepared-product-reference.json",
                "reference_sha256": ResultCollector.sha256(try Data(contentsOf: logs.appendingPathComponent("prepared-product-reference.json")))]
            amendBinding?(&document)
            try write(document, bindingURL)
        }

        var request = PilotRequest(api: PilotRequest.api, run: run, repositoryKey: key, candidateCommit: commit, candidateTree: tree,
            worker: worker.installationID, plan: "Unit", configuration: "Debug", bundlePathsByName: ["FixtureTests": "Fixture.app"],
            universe: universe, carve: carve, residual: residual,
            workerOwner: QualifiedProcessIdentity(machine: worker, bootGeneration: generation, processID: 52, startNanoseconds: 10),
            resource: ResourceIdentity(machine: worker, poolKind: "simulator", localResourceID: "5E000001-0000-4000-8000-000000000001"),
            admissionSource: SourceIdentity(machine: worker, localSourceID: "admission"),
            verifierLogs: logs.path, verifierMetadata: metadata.path, evidenceRoot: evidence.path, deadline: deadline)
        change?(&request)
        try store(request)
    }
    func store(_ request: PilotRequest) throws {
        let file = pilot.appendingPathComponent(PilotRequest.filename)
        try? FileManager.default.removeItem(at: file)
        try JSONEncoder().encode(request).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    var request: PilotRequest {
        get throws { try JSONDecoder().decode(PilotRequest.self, from: Data(contentsOf: pilot.appendingPathComponent(PilotRequest.filename))) }
    }
    var result: PilotOutcome? {
        (try? Data(contentsOf: pilot.appendingPathComponent(PilotOutcome.filename))).flatMap { try? JSONDecoder().decode(PilotOutcome.self, from: $0) }
    }
    var journal: URL { pilot.appendingPathComponent("attempts-\(run.uuidString.lowercased()).jsonl") }

    /// The verifier's own stage is over: the packed result and log first, the document last and by link.
    func handBack(outcome: String = "passed", generation: UInt64 = 1, nonce: String = sha("nonce"),
                  streamDigest: String? = nil, log: Bool = true) throws {
        let stream = Data("SBXR0001 studio share".utf8), text = Data("studio residual log\n** TEST SUCCEEDED **\n".utf8)
        try stream.write(to: logs.appendingPathComponent(PilotHandBack.stream))
        if log { try text.write(to: logs.appendingPathComponent(PilotHandBack.log)) }
        let registered = ResultCollector.sha256(try Data(contentsOf: logs.appendingPathComponent("run-envelope.json")))
        let document: [String: Any] = ["api": StudioIntake.api, "kind": "studio-residual", "nonce": nonce, "registration_sha256": registered,
            "run_id": run.uuidString.lowercased(), "partition_id": PartitionPlanner.residualIdentifier, "generation": generation,
            "manifest_sha256": try residual.digest().sha256, "plan": "Unit", "configuration": "Debug",
            "candidate": ["commit": commit, "tree": tree], "skipped_suites": ["FixtureTests/CarvedTests"],
            "executor": ["machine": studio.installationID.uuidString.lowercased(), "process": Int(getpid())],
            "stream": PilotHandBack.stream, "stream_sha256": streamDigest ?? ResultCollector.sha256(stream),
            "log": PilotHandBack.log, "log_sha256": ResultCollector.sha256(text), "outcome": outcome]
        let temporary = logs.appendingPathComponent(PilotHandBack.filename + ".tmp")
        try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]).write(to: temporary)
        try FileManager.default.linkItem(at: temporary, to: logs.appendingPathComponent(PilotHandBack.filename))
        try FileManager.default.removeItem(at: temporary)
    }
}

/// The paired Worker, driven frame by frame over the real lanes.
@MainActor private struct Peer {
    let control: LinkStandIn.Lane, bulk: LinkStandIn.Lane
    let approval: ControllerApproval, peer: PresentedController
    static func link(_ bench: Bench) async throws -> Peer {
        let port = bench.started.port, clock = bench.clock
        let proposal = try await LinkStandIn.request(worker: caller(), port: port, credential: bench.workerKey, clock: clock)
        let records = FilePairingStore(url: bench.base.appendingPathComponent("pairing-records.json"))
        try #require(PairingCommand.run(.approve(worker: "a0000001", code: proposal.code), store: records, clock: clock).report.succeeded)
        let control = try await LinkStandIn.Lane.open(LinkWire.control, worker: caller(), port: port, credential: bench.workerKey, clock: clock)
        let bulk = try await LinkStandIn.Lane.open(LinkWire.bulk, worker: caller(), port: port, credential: bench.workerKey, clock: clock)
        let approval = ControllerApproval.approved(ControllerPin(machine: bench.started.controller.machine,
            instanceID: bench.started.controller.instanceID, fingerprint: control.fingerprint))
        return Peer(control: control, bulk: bulk, approval: approval,
                    peer: PresentedController(identity: control.controller, fingerprint: control.fingerprint))
    }
    func close() { control.close(); bulk.close() }
    /// B-37: a read gives up only after most of the case's own limit, not the lane's fixed 10 s, so a frame that is
    /// merely slow on a loaded runner still arrives; one that never comes still fails here, before the limit would
    /// end the case without saying where.
    nonisolated static let deadline = TimeInterval(linkedCaseMinutes * 60) * 3 / 4
    /// A read that gave up, and the step of the exchange it was waiting for (B-37).
    struct Unanswered: Error, CustomStringConvertible {
        let wait: String, error: any Error
        var description: String { "no \(wait) within \(Int(Peer.deadline)) s: \(error)" }
    }
    private static func waiting<T>(for wait: String, _ read: () async throws -> T) async throws -> T {
        do { return try await read() } catch { throw Unanswered(wait: wait, error: error) }
    }
    /// The next frame that is not a heartbeat.
    func next(_ wait: String) async throws -> ControlFrame {
        while true {
            let incoming = try await Self.waiting(for: wait) { try await control.frame(within: Self.deadline) }
            if case .heartbeat = incoming.operation { continue }
            return incoming
        }
    }
    /// Reports, answers the product's readiness context, takes the product and is admitted for the order.
    func carry(_ bench: Bench) async throws -> (ack: ProductAcknowledgement, order: ControlFrame) {
        let worker = caller().machine
        // The first report says what this Worker is, before any product is named.
        try await control.send(frame(ReadinessReport(requirements: nil, capabilities: TransferFixture.capabilities, runtimeInventoryComplete: true,
            externalPower: true, pressureNormal: true, awake: true, executionUserAvailable: true, batteryAllowed: false, lease: .unknown,
            advice: .blocked, blockers: [.leaseUnavailable, .requirementsUnknown])))
        await eventually("the product was set for this Worker") { bench.live.isPrepared(bench.product.product.manifestDigest) }
        bench.ticker.fire()
        guard case .readinessContext(let context) = try await next("readiness context").operation else { throw LinkStandIn.Failure.unanswered }
        let ask = try await next("snapshot request")
        let report = ReadinessReport(requirements: context.requirements, capabilities: TransferFixture.capabilities,
            runtimeInventoryComplete: true, externalPower: true, pressureNormal: true, awake: true, executionUserAvailable: true,
            lease: .available, advice: .ready)
        try await control.send(frame(report, sequence: 2, reply: ask.requestID))
        let presentation = try await next("controller presentation")
        let paired = try PairedAuthority(presentation: ControlFrameCodec.encode(presentation), approval: approval, peer: peer)
        let offer = try await next("product offer")
        var transfer = try ProductTransfer(request: ControlFrameCodec.encode(offer), paired: paired, worker: worker, approval: approval, peer: peer)
        while transfer.offset < transfer.offer.byteCount {
            let bytes = try await Self.waiting(for: "product chunk at \(transfer.offset)") { try await bulk.chunk(within: Self.deadline) }
            try transfer.append(at: transfer.offset, bytes: bytes)
        }
        let ack = try transfer.acknowledgement(for: bench.product.product.manifestDigest, source: .received)
        try await control.send(ControlFrame(version: ProtocolVersion(minor: 4), requestID: UUID(), operation: .productAcknowledgement(ack)))
        let acquire = try await next("admission request")
        guard case .admissionRequest(let request) = acquire.operation else { throw LinkStandIn.Failure.unanswered }
        let response = AdmissionResponse(binding: request.binding, inReplyTo: acquire.requestID, requestSequence: request.sequence,
            action: request.action.kind, source: SourceIdentity(machine: worker, localSourceID: "admission"), generation: generation,
            sequence: request.sequence, state: .admitted, ticket: UUID(), order: 7, position: nil)
        try await control.send(ControlFrame(version: ProtocolVersion(minor: 2), requestID: UUID(), operation: .admissionResponse(response)))
        let order = try await next("unit order")
        guard case .unitOrder = order.operation else { throw LinkStandIn.Failure.unanswered }
        return (ack, order)
    }
    /// The Worker's raw result and log for the order, through the evidence exchange.
    func evidence(_ bench: Bench, order: ControlFrame, ack: ProductAcknowledgement, outcome: ResultTestOutcome) async throws {
        guard case .unitOrder(let unit) = order.operation else { throw LinkStandIn.Failure.unanswered }
        let manifest = bench.product.manifest
        let owner = QualifiedProcessIdentity(machine: caller().machine, bootGeneration: generation, processID: 52, startNanoseconds: 10)
        let receipt = ResultReceipt(attempt: unit.binding.attempt, owner: owner, manifestDigest: bench.product.product.manifestDigest,
            candidateTree: tree, plan: "Unit", configuration: manifest.configuration, environment: manifest.environment,
            bundlePaths: carve.bundlePaths, tests: [ResultTest(identity: universe[0], outcome: outcome)])
        let raw = Data([1, 2, 3]), log = Data("worker log".utf8)
        let offer = EvidenceOffer(orderID: order.requestID, receipt: receipt,
            result: EvidenceStream(path: "remote/result.xcresult", byteCount: UInt64(raw.count), digest: ArtifactDigest(content: raw)),
            log: EvidenceStream(path: "remote/worker.log", byteCount: UInt64(log.count), digest: ArtifactDigest(content: log)))
        let bytes = try ControlFrameCodec.encode(ControlFrame(version: ProtocolVersion(minor: 6), requestID: UUID(), operation: .evidenceOffer(offer)))
        func checkpoint(_ wait: String) async throws {
            guard case .evidenceAcknowledgement(let reply) = try await next(wait).operation, reply.session == ack.session else {
                throw LinkStandIn.Failure.unanswered
            }
        }
        try await control.send(bytes)
        try await checkpoint("acknowledgement of the evidence offer")
        try await bulk.send(LinkWire.framed(raw))
        try await checkpoint("acknowledgement of the result")
        try await bulk.send(LinkWire.framed(log))
        try await checkpoint("acknowledgement of the log")
        try await control.send(bytes)
        try await checkpoint("acknowledgement of the repeated offer")
    }
}

private func assigned(_ file: URL, partition: String) throws -> Int {
    let journal = AttemptJournal(store: FileJournalStore(file: file))
    return try journal.read().get().entries.filter {
        if case .assigned(let event, _) = $0, case .assign(let assignment) = event.action { return assignment.identity.partitionID == partition }
        return false
    }.count
}

// MARK: - Tests

@Suite(.serialized) @MainActor struct PilotRunTests {
    /// Each refusal happens before anything is prepared for, offered to or journaled for a Worker.
    /// A request that got past the reads would wait for a Worker no test links: the limit turns that into a failure.
    @Test(.timeLimit(.minutes(1)), arguments: ["otherTree", "noGrant", "otherWorker", "shared", "linked", "challenge", "registration", "unscoped", "reference", "plan",
                      "named", "unbound", "binding", "expired", "invalid", "place"])
    func aRequestThatIsNotGrantedPrivateOrBoundToItsRunReachesNoWorker(_ scenario: String) async throws {
        guard let bench = try await Bench.make() else { return }
        defer { bench.remove() }
        try bench.grant()
        let expected: PilotRefusal
        switch scenario {
        case "otherTree": try bench.grant(otherTree); expected = .otherCandidate
        case "noGrant": try bench.revoke(); expected = .notGranted
        case "otherWorker": try bench.grant(worker: UUID()); expected = .otherWorker
        case "shared":
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: bench.pilot.appendingPathComponent(PilotRequest.filename).path)
            expected = .requestUnreadable
        case "linked":
            let file = bench.pilot.appendingPathComponent(PilotRequest.filename), elsewhere = bench.pilot.appendingPathComponent("elsewhere.json")
            try FileManager.default.moveItem(at: file, to: elsewhere)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
            expected = .requestUnreadable
        case "challenge": try bench.publish(challenge: { $0["registration_sha256"] = sha("another run") }); expected = .challengeMismatch
        case "registration": try bench.publish(scope: PartitionPlanner.residualIdentifier); expected = .registrationMismatch
        // An unscoped run exports nothing, so it has no product of its own to carry (D-50).
        case "unscoped": try bench.publish(scope: nil); expected = .registrationMismatch
        case "reference":
            try bench.publish(reference: { $0["manifestDigest"] = ["sha256": sha("another product")] }); expected = .productMismatch
        case "plan":
            try bench.publish()
            try Data(#"{"api":"verifier-intake-v1"}"#.utf8).write(to: bench.metadata.appendingPathComponent("intake-plan.json"))
            expected = .planMismatch
        case "named":
            // The pre-D-50 plan named the carve's digest before the build; the verifier refuses such a plan.
            let exported = bench.product.product.manifestDigest.sha256
            try bench.publish(planned: { plan in
                var body = plan["request"] as? [String: Any] ?? [:]
                body["required"] = (body["required"] as? [[String: Any]] ?? []).map { item in
                    var item = item
                    if item["partition_id"] as? String == carve.identifier { item["manifest_sha256"] = exported }
                    return item
                }
                plan["request"] = body
            })
            expected = .planMismatch
        case "unbound": try bench.publish(bound: false); expected = .verifierUnreadable
        case "binding": try bench.publish(binding: { $0["manifest_sha256"] = sha("another product") }); expected = .bindingMismatch
        case "expired": try bench.publish(request: { $0 = PilotRequest(copying: $0, deadline: 1) }); expected = .expired
        case "invalid": try bench.publish(request: { $0 = PilotRequest(copying: $0, tree: "not-a-tree") }); expected = .requestInvalid
        case "place":
            // A lowercase place would be assigned and then refused at admission: it is refused before anything is journaled.
            try bench.publish(request: { $0 = PilotRequest(copying: $0, place: "5e000001-0000-4000-8000-000000000001") })
            expected = .requestInvalid
        default: Issue.record("Unknown scenario"); return
        }
        let runner = bench.runner()
        let outcome = try #require(await runner.poll())
        #expect(outcome.state == .refused && outcome.reason == expected)
        #expect(bench.result == outcome)
        #expect(!bench.live.isPrepared(bench.product.product.manifestDigest))
        #expect(!FileManager.default.fileExists(atPath: bench.journal.path))
        // Said once: the same request is not read into a second outcome.
        #expect(await runner.poll() == nil)
        print("S108 refused", scenario, outcome.reason?.rawValue ?? "-", "prepared", bench.live.isPrepared(bench.product.product.manifestDigest))
    }

    /// B-23: a product the sender refuses reaches no Worker, and the result carries the sender's reason and path rather
    /// than a bare `productRefused`. The member is sparse and one byte past the product bound, so it is refused on its
    /// size before anything is read, offered or prepared.
    @Test(.timeLimit(.minutes(1)))
    func aProductTheSenderRefusesSaysWhyInTheResult() async throws {
        guard let bench = try await Bench.make() else { return }
        defer { bench.remove() }
        try bench.grant()
        let sparse = bench.logs.appendingPathComponent("prepared-v1/payload/zz-oversized")
        #expect(FileManager.default.createFile(atPath: sparse.path, contents: nil))
        let handle = try FileHandle(forWritingTo: sparse)
        try handle.truncate(atOffset: UInt64(SenderLimits().maximumBytes + 1))
        try handle.close()
        let runner = bench.runner()
        let running = Task { await runner.poll() }
        let worker = try await Peer.link(bench)
        defer { worker.close() }
        try await worker.control.send(frame(ReadinessReport(requirements: nil, capabilities: TransferFixture.capabilities, runtimeInventoryComplete: true,
            externalPower: true, pressureNormal: true, awake: true, executionUserAvailable: true, batteryAllowed: false, lease: .unknown,
            advice: .blocked, blockers: [.leaseUnavailable, .requirementsUnknown])))
        let outcome = try #require(await running.value)
        #expect(outcome.state == .refused && outcome.reason == .productRefused)
        #expect(outcome.issues == ["tooLarge at zz-oversized"])
        #expect(bench.result == outcome && !bench.live.isPrepared(bench.product.product.manifestDigest))
        print("B23 refused", outcome.reason?.rawValue ?? "-", outcome.issues)
    }

    /// The export binding is read only once linked into place, within its bound, and only when every field it lists
    /// names this run's challenge, registration, plan, carve and product, and nothing else (D-50, claude-config S-116).
    @Test(arguments: ["valid", "api", "kind", "nonce", "registration", "run", "plan", "partition", "generation", "flag",
                      "manifest", "reference", "referenceDigest", "extra", "linking", "oversized"])
    func theExportBindingMustNameThisRunsPlanAndProduct(_ scenario: String) async throws {
        guard let bench = try await Bench.make() else { return }
        defer { bench.remove() }
        let binding = bench.logs.appendingPathComponent(PilotVerifierRun.bindingFile)
        var expected = PilotRefusal.bindingMismatch
        switch scenario {
        case "valid": break
        case "api": try bench.publish(binding: { $0["api"] = "verifier-intake-v0" })
        case "kind": try bench.publish(binding: { $0["kind"] = "studio-residual" })
        case "nonce": try bench.publish(binding: { $0["nonce"] = sha("replaced") })
        case "registration": try bench.publish(binding: { $0["registration_sha256"] = sha("another run") })
        case "run": try bench.publish(binding: { [run = bench.run] in $0["run_id"] = run.uuidString })
        case "plan": try bench.publish(binding: { $0["plan_sha256"] = sha("another plan") })
        case "partition": try bench.publish(binding: { $0["partition_id"] = PartitionPlanner.residualIdentifier })
        case "generation": try bench.publish(binding: { $0["generation"] = 2 })
        case "flag": try bench.publish(binding: { $0["generation"] = true })
        case "manifest": try bench.publish(binding: { $0["manifest_sha256"] = sha("another product") })
        case "reference": try bench.publish(binding: { $0["reference"] = "prepared-v1/manifest.json" })
        case "referenceDigest": try bench.publish(binding: { $0["reference_sha256"] = sha("another reference") })
        case "extra": try bench.publish(binding: { $0["note"] = "unbound" })
        case "linking":
            // Mid-link: the binding is linked once and never over an earlier one, so two names read as absent.
            try FileManager.default.linkItem(at: binding, to: bench.logs.appendingPathComponent(PilotVerifierRun.bindingFile + ".tmp"))
            expected = .verifierUnreadable
        case "oversized":
            // A well-formed binding padded past 64 KiB is still refused unread.
            var bytes = try Data(contentsOf: binding)
            bytes.append(Data(repeating: 0x20, count: 65_536))
            try FileManager.default.removeItem(at: binding)
            try bytes.write(to: binding)
            expected = .verifierUnreadable
        default: Issue.record("Unknown scenario"); return
        }
        let request = try bench.request
        guard scenario == "valid" else {
            #expect(throws: expected) { try PilotVerifierRun.read(request, studio: bench.studio, controller: bench.started.controller) }
            return
        }
        let verifier = try PilotVerifierRun.read(request, studio: bench.studio, controller: bench.started.controller)
        // The plan's own bytes are what the binding hashes; the bound copy differs only by the exported digest.
        #expect(verifier.plan == (try Data(contentsOf: bench.metadata.appendingPathComponent("intake-plan.json"))))
        func required(_ data: Data) throws -> [String: String?] {
            let contract = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let items = try #require((contract["request"] as? [String: Any])?["required"] as? [[String: Any]])
            return Dictionary(uniqueKeysWithValues: items.map { ($0["partition_id"] as? String ?? "", $0["manifest_sha256"] as? String) })
        }
        let planned = try required(verifier.plan), boundDigests = try required(verifier.boundPlan)
        #expect(planned[carve.identifier] == .some(nil) && boundDigests[carve.identifier] == bench.product.product.manifestDigest.sha256)
        #expect(planned[PartitionPlanner.residualIdentifier] == boundDigests[PartitionPlanner.residualIdentifier])
        var restored = try #require(try JSONSerialization.jsonObject(with: verifier.boundPlan) as? [String: Any])
        var body = try #require(restored["request"] as? [String: Any])
        body["required"] = try #require(body["required"] as? [[String: Any]]).map { item in
            var item = item
            if item["partition_id"] as? String == carve.identifier { item["manifest_sha256"] = NSNull() }
            return item
        }
        restored["request"] = body
        #expect((restored as NSDictionary).isEqual(to: try #require(try JSONSerialization.jsonObject(with: verifier.plan) as? [String: Any])))
        print("S113 bound", carve.identifier, "null ->", verifier.productRequest.manifestDigest.sha256.prefix(12))
    }

    /// The hand-back is read only once the verifier linked it into place, and only for this run.
    @Test(arguments: ["absent", "linking", "valid", "nonce", "generation", "digest", "partial", "inconclusive"])
    func theStudioShareIsReadOnlyWhenCompleteAndBoundToThisRun(_ scenario: String) async throws {
        guard let bench = try await Bench.make() else { return }
        defer { bench.remove() }
        let request = try bench.request
        let verifier = try PilotVerifierRun.read(request, studio: bench.studio, controller: bench.started.controller)
        #expect(verifier.carvedSuites == ["FixtureTests/CarvedTests"] && verifier.authority.path == bench.authority.path)
        switch scenario {
        case "absent": break
        case "linking":
            try bench.handBack()
            // Mid-link: the temporary name and the final one share the file.
            try FileManager.default.linkItem(at: bench.logs.appendingPathComponent(PilotHandBack.filename),
                                             to: bench.logs.appendingPathComponent("intake-residual.json.tmp"))
        case "valid", "inconclusive": try bench.handBack(outcome: scenario == "valid" ? "passed" : "inconclusive")
        case "nonce": try bench.handBack(nonce: sha("replaced"))
        case "generation": try bench.handBack(generation: 2)
        case "digest": try bench.handBack(streamDigest: sha("other stream"))
        case "partial": try bench.handBack(log: false)
        default: Issue.record("Unknown scenario"); return
        }
        switch scenario {
        case "absent", "linking": #expect(try PilotHandBack.read(request, verifier, generation: 1) == nil)
        case "valid", "inconclusive":
            let read = try #require(try PilotHandBack.read(request, verifier, generation: 1))
            #expect(read.document.outcome == (scenario == "valid" ? "passed" : "inconclusive") && read.logBytes.count > 0)
        default:
            #expect(throws: PilotRefusal.residualMismatch) { try PilotHandBack.read(request, verifier, generation: 1) }
        }
    }

    /// The whole caller: one granted request reaches one assignment and one return, and every way short of that
    /// stays short of it.
    @Test(.timeLimit(.minutes(linkedCaseMinutes)), arguments: ["passed", "failed", "residual", "revoked", "expired", "restart"])
    func oneGrantedRequestIsCarriedToTheWorkerAndBackToTheVerifier(_ scenario: String) async throws {
        guard let bench = try await Bench.make() else { return }
        defer { bench.remove() }
        try bench.grant()
        let runner = bench.runner()
        let running = Task { await runner.poll() }
        let worker = try await Peer.link(bench)
        defer { worker.close() }
        let (ack, order) = try await worker.carry(bench)
        #expect(try assigned(bench.journal, partition: carve.identifier) == 1)
        #expect(bench.live.carriesUnit(for: bench.worker))
        if scenario == "restart" {
            running.cancel()
            #expect(await running.value == nil && bench.result == nil)
            worker.close()
            bench.live.stop()
            try await bench.startLink()
            let restarted = bench.runner()
            let outcome = try #require(await restarted.poll())
            #expect(outcome.state == .recovered && outcome.recovery?.candidate == "unknown")
            #expect(outcome.recovery?.attempts.map(\.partition) == [carve.identifier])
            #expect(try assigned(bench.journal, partition: carve.identifier) == 1)
            #expect(await restarted.poll() == nil)
            print("S108 restart recovered", outcome.recovery?.attempts.map(\.reference) ?? [], "assigned once")
            return
        }
        try await worker.evidence(bench, order: order, ack: ack, outcome: scenario == "failed" ? .failed : .passed)
        switch scenario {
        case "revoked": try bench.revoke()
        case "expired": bench.clock.set(bench.clock.now().addingTimeInterval(601))
        case "residual": try bench.handBack(streamDigest: sha("another stream"))
        default: try bench.handBack()
        }
        let outcome = try #require(await running.value)
        #expect(bench.result == outcome && outcome.run == bench.run.uuidString.lowercased() && outcome.candidateTree == tree)
        #expect(try assigned(bench.journal, partition: carve.identifier) == 1)
        // B-34: however the run ended, the still-linked Worker's link lets its unit go, so the next product is offered.
        // On 2026-12-17 pilot run 6376c083 ended and its link kept the unit: the next run was refused `deliveryFailed`.
        #expect(bench.live.snapshot().workers.workers.first?.link == "linked")
        #expect(!bench.live.carriesUnit(for: bench.worker))
        let current = bench.authority.appendingPathComponent("current.json")
        switch scenario {
        case "passed":
            #expect(outcome.state == .returned && outcome.verdict == "complete" && outcome.handoff == "returned")
            let published = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: current)) as? [String: Any])
            let partitions = try #require(published["partitions"] as? [String: [String: String]])
            #expect(published["nonce"] as? String == sha("nonce") && published["current"] as? Bool == true)
            #expect(partitions[PartitionPlanner.residualIdentifier]?["stream_sha256"] == ResultCollector.sha256(Data("SBXR0001 studio share".utf8)))
            #expect(Set(partitions.keys) == [carve.identifier, PartitionPlanner.residualIdentifier])
            #expect(FileManager.default.fileExists(atPath: bench.evidence.appendingPathComponent("report.json").path))
            print("S108 returned", outcome.run ?? "-", outcome.candidateTree ?? "-", "partitions", partitions.keys.sorted(), "handoff", outcome.handoff ?? "-")
        case "failed":
            #expect(outcome.state == .failed && outcome.verdict == "failed")
            let published = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: current)) as? [String: Any])
            let partitions = try #require(published["partitions"] as? [String: [String: String]])
            #expect(partitions[carve.identifier]?["outcome"] == "failed")
            #expect(!FileManager.default.fileExists(atPath: bench.evidence.appendingPathComponent("report.json").path))
            print("S108 failure returned as", outcome.verdict ?? "-", partitions[carve.identifier] ?? [:])
        case "revoked":
            #expect(outcome.state == .incomplete && outcome.reason == .revoked)
            #expect(try Data(contentsOf: current) == Data(#"{"current":false}"#.utf8))
        default:
            #expect(outcome.state == .incomplete && outcome.reason == (scenario == "expired" ? .expired : .residualMismatch))
            #expect(!FileManager.default.fileExists(atPath: current.path))
        }
    }
}

private extension PilotRequest {
    init(copying other: PilotRequest, tree: String? = nil, deadline: Int64? = nil, place: String? = nil) {
        self.init(api: other.api, run: other.run, repositoryKey: other.repositoryKey, candidateCommit: other.candidateCommit,
                  candidateTree: tree ?? other.candidateTree, worker: other.worker, plan: other.plan, configuration: other.configuration,
                  bundlePathsByName: other.bundlePathsByName, universe: other.universe, carve: other.carve, residual: other.residual,
                  workerOwner: other.workerOwner,
                  resource: place.map { ResourceIdentity(machine: other.resource.machine, poolKind: "simulator", localResourceID: $0) } ?? other.resource, admissionSource: other.admissionSource,
                  verifierLogs: other.verifierLogs,
                  verifierMetadata: other.verifierMetadata, evidenceRoot: other.evidenceRoot, deadline: deadline ?? other.deadline)
    }
}
