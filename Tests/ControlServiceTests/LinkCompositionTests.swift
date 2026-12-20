import AppKit
import Foundation
import Network
import Security
import SignalboxCore
import Testing
@testable import SignalboxControl

// MARK: - Helpers

// The live link composed and read through the service, on this Mac's loopback address only: every
// listener here is built with `.loopback` on a port the system picks, and no test starts one that
// another Mac could reach. The identities are the throwaway fixtures of the test bundle
// (`Tests/Fixtures/link-test-*.p12`, password `fixture-only`), imported into this process's memory
// and never into a Keychain; their private keys are public knowledge. No test builds
// `LinkIdentityManager.system()` or `SystemLinkKeychain`. Records and state files live in a scratch
// folder that each test removes.

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private final class BundleAnchor {}

private func der(_ identity: SecIdentity) throws -> Data {
    var certificate: SecCertificate?
    #expect(SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess)
    return SecCertificateCopyData(try #require(certificate)) as Data
}
private func caller(_ n: Int = 1) -> WorkerIntroduction.Worker {
    WorkerIntroduction.Worker(machine: MachineIdentity(installationID: UUID(uuidString: String(format: "A0000%03d-0000-4000-8000-000000000001", n))!),
                              instanceID: UUID(uuidString: String(format: "B0000%03d-0000-4000-8000-000000000001", n))!)
}
private let generation = UUID(uuidString: "77777777-7777-4777-8777-777777777777")!
/// One report as a Worker frames it: a full snapshot, protocol 1.1.
private func frame(_ report: ReadinessReport, from worker: WorkerIntroduction.Worker = caller(), sequence: UInt64 = 1, reply: UUID? = nil) -> ControlFrame {
    let named = SourceIdentity(machine: worker.machine, localSourceID: "worker-readiness")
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
    var record: LinkIdentityRecord? { lock.lock(); defer { lock.unlock() }; return stored }
    func load() throws -> LinkIdentityRecord? { record }
    func save(_ record: LinkIdentityRecord) throws { lock.lock(); stored = record; lock.unlock() }
}
private struct Credentials: LinkCredentialSource, @unchecked Sendable {
    var identity: SecIdentity?
    func identity(label: String) throws -> SecIdentity? { identity }
}
/// An interval a test runs by hand, on the listener's own queue.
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
/// A pause that never ends by itself, so a host here reads and writes only when a test asks it to.
private actor Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async { await withCheckedContinuation { waiters.append($0) } }
    func release() { let all = waiters; waiters = []; all.forEach { $0.resume() } }
}
private struct Accepting: PeerValidating { func validate(_ peer: PeerCredentials) -> PeerDecision { .accepted } }
/// What the stand-in said, as a Worker's screen would show it.
private final class Announcements: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [Data] = []
    func add(_ line: Data) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [Data] { lock.lock(); defer { lock.unlock() }; return lines }
}
private struct Refused: Decodable { let error: String }

@available(macOS 15.0, *)
private func bundled(_ name: String) throws -> SecIdentity {
    let url = try #require(Bundle(for: BundleAnchor.self).url(forResource: "link-test-" + name, withExtension: "p12"))
    var items: CFArray?
    let options = [kSecImportExportPassphrase as String: "fixture-only", kSecImportToMemoryOnly as String: true] as CFDictionary
    #expect(SecPKCS12Import(try Data(contentsOf: url) as CFData, options, &items) == errSecSuccess)
    let value = try #require((items as? [[String: Any]])?.first?[kSecImportItemIdentity as String])
    #expect(CFGetTypeID(value as CFTypeRef) == SecIdentityGetTypeID())
    return value as! SecIdentity
}

/// One controller identity, one Worker key, and a scratch folder for the records and state files.
@MainActor private struct Rig {
    let clock = SteppedClock(start)
    let mono = SteppedMonotonicClock()
    let ticker = ManualTicker()
    let gate = Gate()
    let records = MemoryRecords(LinkIdentityRecord(installationID: UUID(uuidString: "C0000001-0000-4000-8000-000000000001")!,
                                                   instanceID: UUID(uuidString: "C0000001-0000-4000-8000-000000000002")!, startCounter: 4))
    let certificate: Data
    let controller: SecIdentity, worker: SecIdentity
    let directory: URL
    var store: URL { directory.appendingPathComponent("pairing-records.json") }
    var state: URL { directory.appendingPathComponent("link-state.json") }
    var manager: LinkIdentityManager { LinkIdentityManager(keychain: StoredCertificate(certificate), records: records) }

    /// nil where the system cannot import an identity into memory only (before macOS 15).
    static func make() throws -> Rig? {
        guard #available(macOS 15.0, *) else { return nil }
        let controller = try bundled("controller")
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sbx-s23-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return Rig(certificate: try der(controller), controller: controller, worker: try bundled("worker"), directory: directory)
    }
    func remove() { try? FileManager.default.removeItem(at: directory) }
    /// The live composition, on loopback. Its records are the scratch file unless a manager or store says otherwise.
    func link(port: UInt16 = 0, manager: LinkIdentityManager? = nil, credentials: Credentials? = nil,
              backoff: LiveLink.Backoff = LiveLink.Backoff()) -> LiveLink {
        LiveLink(manager: manager ?? self.manager, credentials: credentials ?? Credentials(identity: controller), store: FilePairingStore(url: store),
                 clock: clock, monotonic: mono, port: port, bind: .loopback, ticker: ticker, backoff: backoff)
    }
    func host(_ link: LiveLink?, file: URL? = nil) -> ControlServiceHost {
        let gate = self.gate
        // The host's own monotonic clock, never stepped: the Studio reading stays current however long a slow
        // machine takes over the test, instead of going stale after 30 real seconds. Not `mono`, which tests step.
        return ControlServiceHost(observer: IdleStudio(), pause: { await gate.wait() }, link: link, linkPause: { await gate.wait() },
                                  linkFile: file.map { LinkStateFile(url: $0) }, linkClock: clock, monotonic: SteppedMonotonicClock())
    }
    /// The owner's command, as its own process runs it: a second endpoint on the same records file.
    func approve(_ name: String, code: String) -> PairingCommandReport {
        PairingCommand.run(.approve(worker: name, code: code), store: FilePairingStore(url: store), clock: clock).report
    }
    func request(_ port: UInt16, _ who: WorkerIntroduction.Worker = caller()) async throws -> LinkStandIn.Proposal {
        try await LinkStandIn.request(worker: who, port: port, credential: worker, clock: clock)
    }
    /// Both lanes, `control` first, as a Worker opens them.
    func lanes(_ port: UInt16, _ who: WorkerIntroduction.Worker = caller()) async throws -> (control: LinkStandIn.Lane, bulk: LinkStandIn.Lane) {
        let control = try await LinkStandIn.Lane.open(LinkWire.control, worker: who, port: port, credential: worker, clock: clock)
        return (control, try await LinkStandIn.Lane.open(LinkWire.bulk, worker: who, port: port, credential: worker, clock: clock))
    }
}

/// A loopback port the system handed out and took straight back: nothing is bound to it, so a dial to it is refused at
/// once (B-07). A port still bound by a socket that does not listen is no use: this Mac drops the dial until it times out.
private func releasedPort() -> UInt16? {
    let made = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    guard made >= 0 else { return nil }
    defer { close(made) }
    var address = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET), sin_port: 0,
                              sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(made, $0, length) == 0 && getsockname(made, $0, &length) == 0 }
    }
    return bound ? UInt16(bigEndian: address.sin_port) : nil
}
/// A listening loopback socket on `port`, or -1 when the port is still taken: a stand-in for whatever holds a port.
private func holdPort(_ port: UInt16) -> Int32 {
    let made = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    guard made >= 0 else { return -1 }
    var address = sockaddr_in(sin_len: UInt8(MemoryLayout<sockaddr_in>.size), sin_family: sa_family_t(AF_INET), sin_port: port.bigEndian,
                              sin_addr: in_addr(s_addr: inet_addr("127.0.0.1")), sin_zero: (0, 0, 0, 0, 0, 0, 0, 0))
    let bound = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(made, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
    }
    guard bound, listen(made, 1) == 0 else { close(made); return -1 }
    return made
}
/// The link's backoff with its waits held by the test (B-51): each wait is recorded and lasts until `release`,
/// or ends at once when its task is cancelled. Nothing waits for real seconds.
private final class Pauses: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Duration] = []
    private var waiting: [Int: CheckedContinuation<Void, Error>] = [:]
    private var released = 0
    private var cancels = 0
    var delays: [Duration] { lock.lock(); defer { lock.unlock() }; return recorded }
    var cancelled: Int { lock.lock(); defer { lock.unlock() }; return cancels }
    var backoff: LiveLink.Backoff {
        LiveLink.Backoff(first: .milliseconds(1), cap: .milliseconds(4), sleep: { [self] in try await wait($0) })
    }
    /// Ends the oldest wait, or the next one if none is waiting yet.
    func release() {
        lock.lock(); released += 1; let ready = waiting.keys.sorted().first.flatMap { $0 < released ? $0 : nil }
        let continuation = ready.flatMap { waiting.removeValue(forKey: $0) }; lock.unlock()
        continuation?.resume()
    }
    private func wait(_ delay: Duration) async throws {
        lock.lock(); let index = recorded.count; recorded.append(delay); lock.unlock()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if Task.isCancelled { cancels += 1; lock.unlock(); continuation.resume(throwing: CancellationError()); return }
                if index < released { lock.unlock(); continuation.resume(); return }
                waiting[index] = continuation; lock.unlock()
            }
        } onCancel: {
            lock.lock(); let continuation = waiting.removeValue(forKey: index); if continuation != nil { cancels += 1 }; lock.unlock()
            continuation?.resume(throwing: CancellationError())
        }
    }
}
/// What another queue does shows a moment later. Real time, because the lanes are real connections.
@MainActor private func eventually(_ what: String, within seconds: TimeInterval = 10, _ condition: () -> Bool) async {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    #expect(condition(), Comment(rawValue: what))
}

/// A link as a file might say it was: listening, one linked Worker with its reasons, one open request.
private func written(port: Int = 4433) -> LinkSnapshot {
    let card = WorkerCardRow(host: "a0000001", state: "setupBlocked", acceptsNewWork: false, blockers: ["leaseUnavailable", "requirementsUnknown"],
                             lease: nil, requirementsMismatched: false, lastKnownState: nil, ageSeconds: 2, power: "external",
                             places: [.init(pool: "simulator", count: 1)],
                             capabilities: .init(architecture: "arm64", operatingSystem: "27.2 (24C101)", xcode: "27.2 (18C99)"),
                             link: "linked", requirementsSent: false)
    var pairing = PairingContent(records: [], events: [PairingEvent(host: "a0000002", outcome: "pending", operation: nil, messageKey: "pairing.reject.pendingApproval")],
                                 now: start)
    pairing.workers = [PairingContent.Row(host: "a0000001", state: "approved", hasCredentialReference: false, fingerprint: "0123456789ab"),
                       PairingContent.Row(host: "a0000002", state: "pending", hasCredentialReference: false, fingerprint: "ba9876543210",
                                          codeLapsesInSeconds: 100, codeAttemptsLeft: 3)]
    let identity = LinkIdentityContent(.ready(LinkIdentity(fingerprint: try! PublicKeyFingerprint(sha256: String(repeating: "ab", count: 32)),
                                                           machine: MachineIdentity(installationID: UUID(uuidString: "C0000001-0000-4000-8000-000000000001")!),
                                                           instanceID: UUID(uuidString: "C0000001-0000-4000-8000-000000000002")!, startCounter: 12,
                                                           certificate: Data())))
    return LinkSnapshot(state: "listening", port: port, startCounter: 12, error: nil, identity: identity, pairing: pairing,
                        workers: WorkerContent(workers: [card], capacity: CapacityGrouping(studioPlaces: nil, rows: [card])))
}
private func connected(_ link: LinkSnapshot? = nil, draining: Bool = false) -> ConnectionState {
    .connected(ServiceSnapshot(epoch: UUID(), revision: 3, admission: draining ? .draining : .open, clients: 1, work: [],
                               studio: StudioWire(StudioState(status: .idle, jobLabels: [], ageSeconds: 2, lastKnownJobCount: 0, availableCapacity: 2, degraded: nil)),
                               link: link))
}

/// Runs a launcher script to its end and returns what it printed and how it exited.
private func run(_ script: URL, _ arguments: [String], environment: [String: String] = [:]) throws -> (status: Int32, output: String) {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/bash")
    process.arguments = [script.path] + arguments
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    process.standardOutput = pipe; process.standardError = pipe; process.standardInput = FileHandle.nullDevice
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    return (process.terminationStatus, output)
}
private func alive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

// MARK: - Tests

@Suite(.serialized) @MainActor struct LinkCompositionTests {
    @Test(arguments: ["disconnect", "truncated", "oversized", "corrupt", "complete", "restart", "handoff"])
    func pairedUnitOrderMatchesTheJournalAndRetainsTheOriginalTicket(_ scenario: String) async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let fixture = try PilotFixture()
        defer { fixture.remove() }
        let worker = caller().machine, tree = fixture.candidate.candidateTree
        let ids = ["Tests/A/test()", "Tests/B/test()"].map { ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: $0) }
        // The carve names its whole suite, as the verifier's export and the Worker take it (B-19).
        let carve = ArtifactPartition(identifier: "unit-a", kind: .simulatorUnit, bundlePaths: ["Fixture.app"], testIdentifiers: ["Tests/A"])
        let product = try TransferFixture.write(into: rig.directory, partition: carve, candidate: tree)
        let caps = TransferFixture.capabilities, sender = ArtifactSender()
        let plan = try sender.prepare(product.product, request: product.request, capabilities: caps).get()
        let evidence = ArtifactRemoteEvidence(manifestDigest: plan.manifestDigest, relocationVerified: true)
        let package = try sender.package(product.product, request: product.request, capabilities: caps, evidence: evidence)
        let live = rig.link()
        live.setPreparedProduct(plan)
        let host = ControlServiceHost(observer: IdleStudio(), link: live, monotonic: rig.mono, optIn: fixture.source)
        let started = try #require(await live.start())
        defer { live.stop() }
        let client = try await host.attach().client
        let proposal = try await rig.request(started.port)
        try #require(rig.approve("a0000001", code: proposal.code).succeeded)
        let lanes = try await rig.lanes(started.port)
        defer { lanes.control.close(); lanes.bulk.close() }
        try await lanes.control.send(frame(LinkReplay.report(externalPower: true)))
        guard case .readinessContext(let context) = try await lanes.control.frame().operation else { throw LinkStandIn.Failure.unanswered }
        let ask = try await lanes.control.frame()
        let report = ReadinessReport(requirements: context.requirements, capabilities: caps, runtimeInventoryComplete: true,
            externalPower: true, pressureNormal: true, awake: true, executionUserAvailable: true, lease: .available, advice: .ready)
        try await lanes.control.send(frame(report, sequence: 2, reply: ask.requestID))
        await eventually("answered for this product") { live.snapshot().workers.workers.first?.acceptsNewWork == true }

        let journal = AttemptJournal(store: FileJournalStore(file: rig.directory.appendingPathComponent("attempts")))
        let source = SourceIdentity(machine: worker, localSourceID: "admission")
        let resource = ResourceIdentity(machine: worker, poolKind: "simulator", localResourceID: UUID().uuidString)
        func job(_ candidate: String, _ store: AttemptJournal) -> UnitJob {
            let gate = GateDescription(run: RunIdentity(controller: started.controller, runID: UUID()), repositoryKey: fixture.key,
                candidateCommit: String(repeating: "b", count: 40), candidateTree: candidate, plan: "Unit", configurations: ["Debug"], bundlePathsByName: ["Tests": "Fixture.app"],
                verifier: started.controller.machine, evidenceRoot: rig.directory.appendingPathComponent("evidence").resolvingSymlinksInPath())
            return UnitJob(gate: gate, universe: ids, carve: carve, package: package,
                owner: QualifiedProcessIdentity(machine: worker, bootGeneration: generation, processID: 52, startNanoseconds: 10),
                resource: resource, admissionSource: source, journal: store)
        }
        try FileManager.default.createDirectory(at: rig.directory.appendingPathComponent("evidence"), withIntermediateDirectories: false)
        let current = job(tree, journal)
        await #expect(throws: DispatchRefusal.repositoryDisabled) { try await host.dispatchUnit(current) }
        try fixture.store(.current(worker: worker.installationID,
            pilot: PilotAuthorization(repositoryKey: fixture.key, worker: worker.installationID, candidateTree: tree)))
        await #expect(throws: DispatchRefusal.artifact(.invalidManifest)) { try await host.dispatchUnit(job("other", journal)) }
        rig.mono.set(seconds: 35)
        await #expect(throws: DispatchRefusal.workerNotReady(.stale)) { try await host.dispatchUnit(current) }
        try await lanes.control.send(frame(report, sequence: 3))
        await eventually("fresh again") { live.snapshot().workers.workers.first?.acceptsNewWork == true }
        let approval = ControllerApproval.approved(ControllerPin(machine: started.controller.machine,
            instanceID: started.controller.instanceID, fingerprint: lanes.control.fingerprint))
        let peer = PresentedController(identity: lanes.control.controller, fingerprint: lanes.control.fingerprint)
        func acknowledge(_ paired: PairedAuthority) async throws -> ProductAcknowledgement {
            let offer = try await lanes.control.frame()
            var transfer = try ProductTransfer(request: ControlFrameCodec.encode(offer), paired: paired,
                                               worker: worker, approval: approval, peer: peer)
            while transfer.offset < transfer.offer.byteCount {
                let bytes = try await lanes.bulk.chunk()
                try transfer.append(at: transfer.offset, bytes: bytes)
            }
            let ack = try transfer.acknowledgement(for: plan.manifestDigest, source: .received)
            try await lanes.control.send(ControlFrame(version: ProtocolVersion(minor: 4), requestID: UUID(),
                                                       operation: .productAcknowledgement(ack)))
            return ack
        }
        let full = AttemptJournal(store: MemoryJournalStore(), maximumRecords: 2)
        let denied = Task { try await host.dispatchUnit(job(tree, full)) }
        let presentation = try await lanes.control.frame()
        let paired = try PairedAuthority(presentation: ControlFrameCodec.encode(presentation), approval: approval, peer: peer)
        _ = try await acknowledge(paired)
        await #expect(throws: DispatchRefusal.journalFailed) { try await denied.value }
        let accepted = Task { try await host.dispatchUnit(current) }
        let ack = try await acknowledge(paired)
        let run = try await accepted.value
        let acquire = try await lanes.control.frame()
        guard case .admissionRequest(let request) = acquire.operation,
              case .assigned(let event, let placement) = try journal.read().get().entries.last else { throw LinkStandIn.Failure.unanswered }
        let stored = try #require(placement.wireOrder)
        #expect(event.action == .assign(run.assignment))
        #expect(request.binding == stored.value.binding && request.action.kind == .acquire)
        #expect(run.residual.expectedTests == [ids[1]])
        let ticket = UUID()
        // The Worker draws its admission generation at random each time its service starts and publishes it
        // nowhere (B-17), so Control is never told it: it pins it from this attempt's first answered reply.
        let workerGeneration = UUID()
        func reply(_ incoming: ControlFrame, ticket: UUID, state: SignalboxCore.AdmissionState) async throws {
            guard case .admissionRequest(let request) = incoming.operation else { throw LinkStandIn.Failure.unanswered }
            let response = AdmissionResponse(binding: request.binding, inReplyTo: incoming.requestID,
                requestSequence: request.sequence, action: request.action.kind, source: source, generation: workerGeneration,
                sequence: request.sequence, state: state, ticket: ticket, order: 7, position: state == .waiting ? 2 : nil)
            try await lanes.control.send(ControlFrame(version: ProtocolVersion(minor: 2), requestID: UUID(),
                                                       operation: .admissionResponse(response)))
        }
        try await reply(acquire, ticket: ticket, state: .waiting)
        await eventually("waiting") { run.dispatcher.content().rows.first?.admissionTicket == ticket }
        let waiting = try #require(run.dispatcher.content().rows.first)
        #expect(waiting.admissionOrder == 7 && waiting.admissionPosition == 2 && !waiting.holdsStudioSimulator)
        #expect(waiting.transferSent == package.bytes.count && waiting.stage == "waitingAdmission")
        rig.ticker.fire()
        let poll = try await lanes.control.frame()
        guard case .admissionRequest(let check) = poll.operation else { throw LinkStandIn.Failure.unanswered }
        #expect(check.action == .poll(ticket: ticket) && check.binding == request.binding)
        #expect(try await lanes.control.frame().operation == .renewAttempt(run.assignment.identity, sequence: 1))
        #expect(try await lanes.control.frame().operation == .heartbeat(sequence: 1))
        try await reply(poll, ticket: UUID(), state: .admitted)
        try await reply(poll, ticket: ticket, state: .admitted)
        let order = try await lanes.control.frame()
        let wire = try ControlFrameCodec.encode(order)
        var receiver = UnitOrderReceiver()
        let selected = try receiver.receive(wire, paired: paired, worker: worker, approval: approval, peer: peer,
            admitted: request.binding, acknowledged: ack, manifest: product.manifest, inventory: product.manifest.entries,
            environment: product.manifest.environment, evidence: evidence, capabilities: caps)
        #expect(!selected.isReplay && selected.requestID == stored.requestID && selected.order == stored.value)
        #expect(!String(decoding: wire, as: UTF8.self).contains("processID"))
        #expect(run.dispatcher.content().rows.first?.admissionTicket == ticket)
        try await reply(poll, ticket: ticket, state: .admitted)
        if scenario == "restart" {
            let kept = try finishResidual(run, job: current)
            lanes.control.close()
            await eventually("old connection fenced") { run.dispatcher.snapshot().attempts.first?.isActive == false }
            live.stop()
            try await restartPaired(rig, current, fixture, plan, run.assignment, approval, kept: kept)
            return
        }
        if scenario != "complete" && scenario != "handoff" {
            _ = try await host.drain(client)
            await #expect(throws: ServiceError.admissionClosed) { try await host.dispatchUnit(job(tree, journal)) }
        }
        rig.ticker.fire()
        #expect(try await lanes.control.frame().operation == .renewAttempt(run.assignment.identity, sequence: 2))
        #expect(try await lanes.control.frame().operation == .heartbeat(sequence: 2))
        if scenario != "disconnect" {
            let raw = Data([1, 2, 3]), log = Data("failure".utf8)
            let attempt = run.assignment.identity
            let receipt = ResultReceipt(attempt: attempt, owner: current.owner, manifestDigest: plan.manifestDigest,
                candidateTree: tree, plan: "Unit", configuration: product.manifest.configuration,
                environment: product.manifest.environment, bundlePaths: carve.bundlePaths,
                tests: [ResultTest(identity: ids[0], outcome: scenario == "handoff" ? .passed : .failed)])
            let offer = EvidenceOffer(orderID: stored.requestID, receipt: receipt,
                result: EvidenceStream(path: "remote/result.xcresult", byteCount: UInt64(raw.count), digest: ArtifactDigest(content: raw)),
                log: EvidenceStream(path: "remote/worker.log", byteCount: UInt64(log.count), digest: ArtifactDigest(content: log)))
            let bytes = try ControlFrameCodec.encode(ControlFrame(version: ProtocolVersion(minor: 6),
                requestID: UUID(), operation: .evidenceOffer(offer)))
            func checkpoint(_ prefix: Data) async throws {
                guard case .evidenceAcknowledgement(let reply) = try await lanes.control.frame().operation else {
                    throw LinkStandIn.Failure.unanswered
                }
                #expect(reply.session == ack.session && reply.offerDigest == ArtifactDigest(content: bytes))
                #expect(reply.offset == UInt64(prefix.count) && reply.prefixDigest == ArtifactDigest(content: prefix))
            }
            try await lanes.control.send(bytes)
            try await checkpoint(Data())
            try await lanes.bulk.send(LinkWire.framed(raw))
            try await checkpoint(raw)
            #expect(run.collector.received.isEmpty && run.dispatcher.receipt(for: attempt) == nil)
            if scenario != "complete" && scenario != "handoff" {
                switch scenario {
                case "truncated":
                    try await lanes.bulk.send(Data(LinkWire.framed(log).dropLast()))
                    lanes.bulk.close()
                case "oversized": try await lanes.bulk.send(Data([0, 1, 0, 1]))
                case "corrupt": try await lanes.bulk.send(LinkWire.framed(Data(repeating: 0, count: log.count)))
                default: Issue.record("Unknown scenario")
                }
                #expect(await lanes.control.closed())
                #expect(run.collector.received.isEmpty && run.dispatcher.receipt(for: attempt) == nil)
                return
            }
            try await lanes.bulk.send(LinkWire.framed(log))
            try await checkpoint(raw + log)
            try await lanes.control.send(bytes)
            try await checkpoint(raw + log)
            let received = try #require(run.collector.received.first)
            #expect(run.collector.received == [received] && received.receipt == receipt)
            #expect(run.dispatcher.receipt(for: attempt) == receipt)
            let saved = try Data(contentsOf: current.gate.evidenceRoot.appendingPathComponent(received.resultBundle))
            let savedLog = try Data(contentsOf: current.gate.evidenceRoot.appendingPathComponent(received.log))
            #expect(saved == raw && savedLog == log && !received.log.contains("remote"))
            let requestData = try #require(run.collector.request().data)
            let document = try #require(JSONSerialization.jsonObject(with: requestData) as? [String: Any])
            let entries = try #require(document["results"] as? [[String: Any]])
            let gate = try #require(document["gate"] as? [String: Any])
            #expect(gate["scope"] as? String == "scoped")
            #expect(entries.count == 1 && entries.first?["result_bundle"] as? String == received.resultBundle)
            #expect(entries.first?["log"] as? String == received.log)
            if scenario == "handoff" {
                try await verifyReturn(host: host, job: current, run: run, received: received, root: rig.directory.resolvingSymlinksInPath())
                return
            }
            #expect(run.dispatcher.snapshot().attempts.first?.outcome == .testFailed)
            #expect(run.collector.evaluate(authority: run.dispatcher.snapshot()).verdict == .failed)
            print("S95 result", ResultCollector.sha256(saved), "log", ResultCollector.sha256(savedLog),
                  "duplicate replay, entries", entries.count, String(decoding: requestData, as: UTF8.self))
            live.stop()
            try await restartPaired(rig, current, fixture, plan, run.assignment, approval, failure: received)
            return
        }
        lanes.control.close()
        await eventually("loss fenced the assignment") { run.dispatcher.content().rows.first?.stage == "disconnected" }
        rig.ticker.fire()
        let actions = try journal.read().get().entries.compactMap(\.event?.action)
        #expect(actions.last == .disconnect(worker))
        #expect(actions.filter { if case .renew = $0 { true } else { false } }.count == 2)
        print("S94 journal", stored.requestID, "received", selected.requestID, "partition", selected.order.partition.identifier,
              "generation", request.binding.attempt.generation, "ticket", ticket, "residual", run.residual.expectedTests,
              "drain refused next, disconnected", actions.last as Any)
        live.stop()
        try await restartPaired(rig, current, fixture, plan, run.assignment, approval)
    }

    private func verifyReturn(host: ControlServiceHost, job: UnitJob, run: UnitRun,
                              received: ReceivedResult, root: URL) async throws {
        let receipt = try finishResidual(run, job: job)
        let local = StudioResidual(receipt: receipt, stream: job.gate.evidenceRoot.appendingPathComponent(received.resultBundle),
                                   digest: ArtifactDigest(content: Data([1, 2, 3])), log: Data("local".utf8))
        let planned = PartitionFixture.planned(run.residual.partition, candidate: job.gate.candidateTree)
        let required = [
            RequiredResultPartition(manifest: job.package.manifest, manifestDigest: job.package.evidence.manifestDigest,
                currentAttempt: run.assignment.identity, expectedTests: [job.universe[0]]),
            RequiredResultPartition(manifest: planned.manifest, manifestDigest: planned.manifestDigest,
                currentAttempt: receipt.attempt, expectedTests: [job.universe[1]])
        ]
        let adapter = VerifierDouble()
        let expected = ResultCollector(gate: job.gate, required: required, aggregator: adapter,
                                       verifier: HeldReceipts(), requests: root)
        let authority = root.appendingPathComponent("authority")
        let request = try #require(expected.request().data)
        let intake = try fixtureIntake(gate: job.gate, request: request, authority: authority,
                                       worker: job.owner.machine, scenario: "valid")
        let refused = await host.returnUnit(run, job: job, residual: local, to: intake, scripts: root)
        #expect(refused.handoff == .failed && refused.verdict == .unableToVerify && refused.receipt == nil)
        // What the Studio returned is what a viewer reads as this run's recorded result (S-87).
        let published = await host.publishedReading()
        let recorded = try #require(published.results?.last)
        #expect(recorded.run == job.gate.run.runID && recorded.candidateTree == job.gate.candidateTree && recorded.verdict == 2)
        let evidence = try run.combined(job: job, local: local, intake: intake, aggregator: adapter) { source, output, digest in
            let bytes = try Data(contentsOf: source)
            #expect(digest == ResultCollector.sha256(bytes))
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        }
        let returned = try #require(evidence.receipt)
        #expect(evidence.handoff == .returned && evidence.verdict == .complete)
        #expect(returned.run == job.gate.run.runID.uuidString.lowercased())
        #expect(returned.partitions.count == 2 && !returned.passStampWritten && !returned.fullGateProof)
        #expect(try Data(contentsOf: job.gate.evidenceRoot.appendingPathComponent("request.json")) == adapter.lastRequest)
        #expect(try Data(contentsOf: job.gate.evidenceRoot.appendingPathComponent("report.json")) == returned.document)
        print("combined", returned.run, returned.candidateTree, returned.requestDigest, evidence.handoff.rawValue)
    }

    private func finishResidual(_ run: UnitRun, job: UnitJob) throws -> ResultReceipt {
        let studio = job.gate.verifier
        let owner = QualifiedProcessIdentity(machine: studio, bootGeneration: generation, processID: 32, startNanoseconds: 10)
        let target = WorkerTarget(machine: studio, state: .ready, capabilities: TransferFixture.capabilities, owner: owner,
                                  location: .local, remoteEvidence: nil)
        let planned = PartitionFixture.planned(run.residual.partition, candidate: job.gate.candidateTree)
        let dispatcher = run.dispatcher
        dispatcher.contact(studio)
        let id = try dispatcher.dispatch(planned, to: target, via: RecordingEndpoint()).get().assignment.identity
        try RecoveryRig.runLocal(dispatcher, id, owner: owner)
        let receipt = ResultReceipt(attempt: id, owner: owner, manifestDigest: planned.manifestDigest,
            candidateTree: job.gate.candidateTree, plan: job.gate.plan, configuration: planned.manifest.configuration,
            environment: planned.manifest.environment, bundlePaths: planned.manifest.partition.bundlePaths,
            tests: run.residual.expectedTests.map { ResultTest(identity: $0, outcome: .passed) })
        _ = try dispatcher.collect(receipt).get()
        try dispatcher.observe(.cleanup(confirmed: true), attempt: id, from: owner).get()
        return receipt
    }

    private func restartPaired(_ rig: Rig, _ original: UnitJob, _ fixture: PilotFixture, _ plan: ProductPlan,
                               _ prior: AttemptAssignment, _ approval: ControllerApproval,
                               kept: ResultReceipt? = nil, failure: ReceivedResult? = nil) async throws {
        let live = rig.link()
        live.setPreparedProduct(plan)
        let started = try #require(await live.start())
        defer { live.stop() }
        let host = ControlServiceHost(observer: IdleStudio(), link: live, monotonic: rig.mono, optIn: fixture.source)
        let tree = original.gate.candidateTree, worker = original.owner.machine
        let gate = GateDescription(run: RunIdentity(controller: started.controller, runID: original.gate.run.runID),
            repositoryKey: fixture.key, candidateTree: tree, plan: "Unit", configurations: ["Debug"],
            bundlePathsByName: original.gate.bundlePathsByName, verifier: started.controller.machine, evidenceRoot: original.gate.evidenceRoot)
        func job(_ journal: AttemptJournal) -> UnitJob {
            UnitJob(gate: gate, universe: original.universe, carve: original.carve, package: original.package,
                owner: original.owner, resource: original.resource, admissionSource: original.admissionSource,
                journal: journal)
        }
        let reopened = job(AttemptJournal(store: FileJournalStore(file: rig.directory.appendingPathComponent("attempts"))))
        let corrupt = MemoryJournalStore()
        corrupt.bytes = Data("not a record\n".utf8)
        await #expect(throws: JournalFailure.malformed(line: 1)) { try await host.recoverUnit(job(AttemptJournal(store: corrupt))) }
        await #expect(throws: ServiceError.admissionClosed) { try await host.dispatchUnit(reopened) }
        let held = try await host.recoverUnit(reopened)
        #expect(held.epoch == prior.identity.run.controller.epoch + 1 && held.candidate == "unknown")
        if let failure {
            #expect(held.admission == "accepting" && held.attempts.first?.disposition == "keptFailure")
            let delivery = try #require(UUID(uuidString: String(failure.log.prefix(36))))
            let restored = try await host.recoveredResult(delivery: delivery)
            #expect(restored.collector.received == [failure])
            #expect(restored.collector.evaluate(authority: restored.dispatcher.snapshot()).verdict == .failed)
            await #expect(throws: DispatchRefusal.authority(.retryNotAllowed)) {
                try await host.resumeUnit(candidate: tree, stopped: prior)
            }
            try Data([0]).write(to: original.gate.evidenceRoot.appendingPathComponent(failure.log))
            await #expect(throws: EvidenceRejection.mismatch) { try await host.recoveredResult(delivery: delivery) }
            return
        }
        guard let kept else {
            #expect(held.admission == "draining" && held.attempts.first?.claim == "unavailable")
            await #expect(throws: ServiceError.admissionClosed) { try await host.resumeUnit(candidate: tree, stopped: prior) }
            return
        }
        #expect(held.attempts.map(\.disposition).sorted() == ["kept", "reschedule"])
        #expect(held.workers.flatMap(\.retainedClaims) == ["unit-a#1"])
        await #expect(throws: DispatchRefusal.recovering(.candidateUnknown)) { try await host.resumeUnit(candidate: nil, stopped: prior) }
        await #expect(throws: DispatchRefusal.recovering(.candidateChanged)) { try await host.resumeUnit(candidate: "other", stopped: prior) }
        await #expect(throws: ServiceError.admissionClosed) { try await host.resumeUnit(candidate: tree, stopped: nil) }
        let wrong = AttemptAssignment(identity: prior.identity, owner: kept.owner)
        await #expect(throws: ServiceError.admissionClosed) { try await host.resumeUnit(candidate: tree, stopped: wrong) }
        let lanes = try await rig.lanes(started.port)
        defer { lanes.control.close(); lanes.bulk.close() }
        try await lanes.control.send(frame(LinkReplay.report(externalPower: true)))
        guard case .readinessContext(let context) = try await lanes.control.frame().operation else { throw LinkStandIn.Failure.unanswered }
        let ask = try await lanes.control.frame()
        let report = ReadinessReport(requirements: context.requirements, capabilities: TransferFixture.capabilities,
            runtimeInventoryComplete: true, externalPower: true, pressureNormal: true, awake: true,
            executionUserAvailable: true, lease: .available, advice: .ready)
        try await lanes.control.send(frame(report, sequence: 2, reply: ask.requestID))
        await eventually("reconnected") { live.snapshot().workers.workers.first?.acceptsNewWork == true }
        let task = Task { try await host.resumeUnit(candidate: tree, stopped: prior) }
        let peer = PresentedController(identity: lanes.control.controller, fingerprint: lanes.control.fingerprint)
        let presentation = try await lanes.control.frame()
        let paired = try PairedAuthority(presentation: ControlFrameCodec.encode(presentation), approval: approval, peer: peer)
        let offer = try await lanes.control.frame()
        var transfer = try ProductTransfer(request: ControlFrameCodec.encode(offer), paired: paired,
            worker: worker, approval: approval, peer: peer)
        while transfer.offset < transfer.offer.byteCount {
            let chunk = try await lanes.bulk.chunk()
            try transfer.append(at: transfer.offset, bytes: chunk)
        }
        let ack = try transfer.acknowledgement(for: plan.manifestDigest, source: .received)
        try await lanes.control.send(ControlFrame(version: ProtocolVersion(minor: 4), requestID: UUID(),
                                                 operation: .productAcknowledgement(ack)))
        let run = try await task.value
        let acquire = try await lanes.control.frame()
        guard case .admissionRequest(let request) = acquire.operation else { throw LinkStandIn.Failure.unanswered }
        let id = run.assignment.identity
        #expect(request.binding.attempt == id && id.generation == 2 && id.run == gate.run)
        #expect(run.dispatcher.receipt(for: kept.attempt) == kept && run.collector.received.isEmpty)
        let late = PartitionFixture.receipt(prior.identity, PlannedPartition(verified: plan), owner: prior.owner)
        #expect(throws: CollectionRefusal.staleAttempt) { try run.dispatcher.collect(late).get() }
        await #expect(throws: ServiceError.admissionClosed) { try await host.resumeUnit(candidate: tree, stopped: prior) }
        print("S97 held", held.attempts, "after", run.dispatcher.content().rows, "late result rejected")
    }

    @Test func serviceRechecksProtectedAuthorityForEveryCandidate() async throws {
        let fixture = try PilotFixture()
        defer { fixture.remove() }
        let service = try await ServiceMain.run(lockDirectory: fixture.source.directory, observer: IdleStudio(),
                                                validator: Accepting(), requirement: nil, listener: .anonymous(), optIn: fixture.source)
        do {
            let host = service.host
            let empty = await host.remoteEligibility(fixture.candidate)
            #expect(empty.basis == .refused && empty.refusals.contains(.revisionsUnknown))
            try fixture.store(fixture.observation)
            let observed = await host.remoteEligibility(fixture.candidate)
            #expect(observed.basis == .refused && observed.refusals == [.unitEvidenceAbsent, .gateEvidenceAbsent])
            try fixture.store(fixture.grant)
            let pilot = await host.remoteEligibility(fixture.candidate)
            #expect(pilot.basis == .pilot && pilot.candidateTree == fixture.candidate.candidateTree)
            let other = await host.remoteEligibility(fixture.next)
            #expect(other.basis == .refused && other.refusals.contains(.pilotForAnotherCandidate))
            try fixture.store(fixture.reviewed)
            let accepted = await host.remoteEligibility(fixture.next)
            #expect(accepted.basis == .accepted && accepted.candidateTree == nil)
            var revoked = fixture.reviewed
            revoked.acceptances.removeLast()
            try fixture.store(revoked)
            let partial = await host.remoteEligibility(fixture.next)
            #expect(partial.basis == .refused && partial.refusals == [.gateNotAccepted])
            try FileManager.default.removeItem(at: fixture.file)
            #expect(await host.remoteEligibility(fixture.candidate) == empty)
            print("Pilot fixture", fixture.key, fixture.candidate.worker.installationID, fixture.candidate.workKind,
                  empty, observed, pilot, other, accepted, partial)
        } catch {
            await service.stop()
            throw error
        }
        await service.stop()
    }

    // MARK: The snapshot

    @Test func aRequestAnApprovalFromAnotherStoreAndAReportEachEnterTheSnapshotAndRaiseItsRevision() async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let live = rig.link()
        let host = rig.host(live)
        let started = try #require(await live.start())
        defer { live.stop() }
        // A client that attached before anything happened.
        let attached = try await host.attach()
        let first = try #require(attached.snapshot.link)
        #expect(first.state == "listening" && first.port == Int(started.port) && first.startCounter == 5 && first.error == nil)
        #expect(first.identity.isReady && first.identity.startCounter == 5 && first.pairing.workers.isEmpty && first.workers.workers.isEmpty)
        // Nothing changed, so the same client reads the same revision again.
        let unchanged = try await host.snapshot(attached.client)
        #expect(unchanged.revision == attached.snapshot.revision && unchanged.link == first)

        // A Worker asks to pair: a pending row, with no code to copy, and no card yet.
        let proposal = try await rig.request(started.port)
        let pending = try await host.snapshot(attached.client)
        #expect(pending.revision > attached.snapshot.revision)
        let row = try #require(pending.link?.pairing.workers.first)
        #expect(row.host == "a0000001" && row.state == "pending" && row.code == nil && row.codeLapsesInSeconds == 120 && row.codeAttemptsLeft == 3)
        #expect(pending.link?.workers.workers.isEmpty == true)
        // The lanes are refused until the owner types the code.
        let early = try? await rig.lanes(started.port)
        #expect(early == nil)

        // The owner's command runs in another process: a second endpoint over the same file. The
        // running listener is not told and not restarted.
        let report = rig.approve("a0000001", code: proposal.code)
        #expect(report.succeeded && report.outcome == "approved")
        let paired = try await host.snapshot(attached.client)
        #expect(paired.revision > pending.revision)
        #expect(paired.link?.pairing.workers.map(\.state) == ["approved"])
        let idle = try #require(paired.link?.workers.workers.first)
        #expect(idle.host == "a0000001" && idle.link == "notConnected" && idle.state == "unknown" && !idle.acceptsNewWork && idle.requirementsSent == false)
        #expect(idle.ageSeconds == nil && idle.blockers.isEmpty && idle.capabilities == nil)

        // The approval took effect in the listener that was already running: both lanes are answered now.
        let lanes = try await rig.lanes(started.port)
        try await lanes.control.send(frame(LinkReplay.report(externalPower: false)))
        await eventually("report") { live.snapshot().workers.workers.first?.power == "battery" }
        let linked = try await host.snapshot(attached.client)
        #expect(linked.revision > paired.revision)
        let card = try #require(linked.link?.workers.workers.first)
        #expect(card.state == "setupBlocked" && card.link == "linked" && !card.acceptsNewWork && card.requirementsSent == false)
        #expect(card.blockers == ["externalPowerRequired", "leaseUnavailable", "requirementsUnknown"])
        #expect(card.capabilities == .init(architecture: "arm64", operatingSystem: "27.2 (24C101)", xcode: "27.2 (18C99)"))
        #expect(linked.link?.workers.capacity.workerPlaces == 1 && linked.link?.workers.workers.count == 1)

        // The card the window draws from that snapshot: the Studio row, the Worker beside it, and the quit note.
        let content = CardContent.service(.connected(linked))
        #expect(content.link == LinkPanelContent(link: try #require(linked.link)) && content.statusKey == "Idle")
        #expect(content.serviceNotes == ["link.live.quit.note"])
        #expect(try NativeCapture.png(content) != NativeCapture.png(CardContent.service(connected())))
        lanes.control.close(); lanes.bulk.close()
    }

    // MARK: A lost listener (B-51)
    /// A started listener fails, through the test seam and with no real network change: the snapshot says so while
    /// it is down, and after the backoff it listens on the same port, under the same start, with the paired Worker's
    /// record and its open lanes untouched.
    @Test func aStartedListenerThatFailsIsReportedAndListensAgain() async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let pauses = Pauses()
        let live = rig.link(backoff: pauses.backoff)
        let started = try #require(await live.start())
        defer { live.stop() }
        // A paired Worker with both lanes open, reporting.
        let proposal = try await rig.request(started.port)
        #expect(rig.approve("a0000001", code: proposal.code).succeeded)
        let lanes = try await rig.lanes(started.port)
        try await lanes.control.send(frame(LinkReplay.report(externalPower: false)))
        await eventually("report") { live.snapshot().workers.workers.first?.power == "battery" }
        let approved = try #require(live.snapshot().pairing.workers.first { $0.host == "a0000001" })
        #expect(live.snapshot().state == "listening" && approved.state == "approved")
        live.simulateListener(.failed(.posix(.ENETDOWN)))
        // Down: said so, and the port answers nobody, while the link waits out its first delay.
        await eventually("first wait") { pauses.delays.count == 1 }
        let down = live.snapshot()
        #expect(down.state == "restarting" && down.port == Int(started.port) && down.startCounter == started.controller.epoch && down.error == nil)
        #expect(LinkPanel.listenerKey(down) == "link.live.restarting")
        #expect((try? await rig.request(started.port, caller(2))) == nil)
        pauses.release()
        await eventually("listening again") { live.snapshot().state == "listening" }
        let again = live.snapshot()
        #expect(again.port == Int(started.port) && again.startCounter == started.controller.epoch && rig.records.record?.startCounter == started.controller.epoch)
        #expect(pauses.delays == [.milliseconds(1)])
        // A new caller is answered on the same port by the same start; nothing was re-paired or rewritten.
        let second = try await rig.request(started.port, caller(2))
        #expect(second.controller == started.controller)
        #expect(again.pairing.workers == [approved])
        let paired = live.snapshot().pairing.workers
        #expect(paired.count == 2 && paired.first { $0.host == "a0000001" } == approved && paired.contains { $0.state == "pending" })
        // The open lanes were never closed: the Worker's next report still arrives on them.
        try await lanes.control.send(frame(LinkReplay.report(externalPower: true), sequence: 2))
        await eventually("report after the restart") { live.snapshot().workers.workers.first?.power == "external" }
        #expect(live.snapshot().workers.workers.first?.link == "linked")
        lanes.control.close(); lanes.bulk.close()
    }
    /// Attempts that cannot open the port (another socket holds it) wait twice as long each time, up to the cap, and
    /// the link says it is restarting throughout; once the port is free it listens again, and nothing was counted.
    @Test func repeatedFailedRestartsBackOffToTheCapAndThenListen() async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let pauses = Pauses()
        let live = rig.link(backoff: pauses.backoff)
        let started = try #require(await live.start())
        defer { live.stop() }
        live.simulateListener(.failed(.posix(.ENETDOWN)))
        await eventually("first wait") { pauses.delays.count == 1 }
        // The port is taken by a plain loopback socket as soon as the lost listener has let it go.
        var holder: Int32 = -1
        let deadline = Date().addingTimeInterval(5)
        while holder < 0, Date() < deadline {
            holder = holdPort(started.port)
            if holder < 0 { try? await Task.sleep(for: .milliseconds(20)) }
        }
        try #require(holder >= 0)
        for waits in 2...6 {
            pauses.release()
            await eventually("wait \(waits)") { pauses.delays.count == waits }
            #expect(live.snapshot().state == "restarting")
        }
        #expect(pauses.delays == [1, 2, 4, 4, 4, 4].map { .milliseconds($0) })
        // Freed, the port can stay reserved for a moment, so a try or two may still fail: each just waits the cap again.
        close(holder)
        let freed = Date().addingTimeInterval(5)
        while live.snapshot().state != "listening", Date() < freed {
            let waits = pauses.delays.count
            pauses.release()
            while live.snapshot().state != "listening", pauses.delays.count == waits, Date() < freed { try? await Task.sleep(for: .milliseconds(10)) }
        }
        #expect(live.snapshot().state == "listening")
        #expect(pauses.delays.dropFirst(6).allSatisfy { $0 == .milliseconds(4) })
        #expect(live.snapshot().port == Int(started.port) && live.snapshot().startCounter == started.controller.epoch)
        #expect(rig.records.record?.startCounter == started.controller.epoch)
        #expect(try await rig.request(started.port).controller == started.controller)
        // Lost again later, it starts over from the first delay.
        live.simulateListener(.failed(.posix(.ENETDOWN)))
        let before = pauses.delays.count
        await eventually("a new first wait") { pauses.delays.count == before + 1 }
        #expect(pauses.delays.last == .milliseconds(1))
    }
    /// Stopping the service while it waits to reopen ends the waiting: no listener opens, and it reads stopped.
    @Test func stoppingDuringTheBackoffStopsTheRestarts() async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let pauses = Pauses()
        let live = rig.link(backoff: pauses.backoff)
        let started = try #require(await live.start())
        live.simulateListener(.failed(.posix(.ENETDOWN)))
        await eventually("first wait") { pauses.delays.count == 1 }
        live.stop()
        await eventually("the wait is cancelled") { pauses.cancelled == 1 }
        pauses.release()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pauses.delays.count == 1 && live.snapshot().state == "stopped")
        #expect((try? await rig.request(started.port)) == nil)
        // A late failure of the stopped listener starts nothing either.
        live.simulateListener(.failed(.posix(.ENETDOWN)))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(pauses.delays.count == 1)
    }
    /// What each listener state means (B-51). A start never waits: `.waiting` before ready refuses the start, as
    /// `.failed` does, and the link shows `setup` with the port line; after ready either one is a lost listener.
    @Test func aWaitingStartIsRefusedAndOnlyAStartedListenerIsRestarted() async throws {
        typealias L = LinkListener
        let waiting = NWListener.State.waiting(.posix(.ENETDOWN)), failed = NWListener.State.failed(.posix(.EADDRINUSE))
        #expect(L.outcome(of: .ready, wasReady: false) == .ready && L.outcome(of: .ready, wasReady: true) == .none)
        #expect(L.outcome(of: waiting, wasReady: false) == .notListening && L.outcome(of: failed, wasReady: false) == .notListening)
        #expect(L.outcome(of: waiting, wasReady: true) == .lost && L.outcome(of: failed, wasReady: true) == .lost)
        #expect(L.outcome(of: .cancelled, wasReady: false) == .notListening && L.outcome(of: .cancelled, wasReady: true) == .none)
        #expect(L.outcome(of: .setup, wasReady: false) == .none)
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        // A port that cannot be opened at start is setup, as before, and is not retried.
        let pauses = Pauses()
        let first = rig.link()
        let started = try #require(await first.start())
        defer { first.stop() }
        let taken = rig.link(port: started.port, backoff: pauses.backoff)
        #expect(await taken.start() == nil)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(taken.snapshot().state == "setup" && taken.snapshot().error == "notListening" && pauses.delays.isEmpty)
        // A listener never restarts beside an open one, nor before a start or after a stop: there is never a second.
        let listener = LinkListener(manager: rig.manager, credentials: Credentials(identity: rig.controller),
                                    endpoint: PairingEndpoint(store: FilePairingStore(url: rig.store), clock: rig.clock), clock: rig.clock)
        await #expect(throws: LinkListener.StartFailure.notListening) { try await listener.restart() }
        _ = try await listener.start()
        await #expect(throws: LinkListener.StartFailure.notListening) { try await listener.restart() }
        listener.stop()
        await #expect(throws: LinkListener.StartFailure.notListening) { try await listener.restart() }
        // The real backoff: a second, doubling, never more than thirty.
        #expect((0...7).map(LiveLink.Backoff().delay(after:)) == [1, 2, 4, 8, 16, 30, 30, 30].map { .seconds($0) })
    }
    @Test func aServiceWithoutALinkCarriesNoneAndCountsNoRevisionForIt() async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let host = rig.host(nil, file: rig.state)
        let attached = try await host.attach()
        #expect(attached.snapshot.link == nil && attached.snapshot.revision == 1)
        await host.publishLink()
        let again = try await host.snapshot(attached.client)
        #expect(again.revision == 1 && !FileManager.default.fileExists(atPath: rig.state.path))
        let content = CardContent.service(.connected(again))
        #expect(content.link == nil && content.serviceNotes == ["service.quit.note"])
        await host.stopObserving()
    }

    @Test func theWireRoundTripsTheLinkAndStillReadsASnapshotWithoutOne() async throws {
        let with = ServiceSnapshot(epoch: UUID(), revision: 9, admission: .open, clients: 2, work: [], studio: .notObserved, link: written())
        let coded = try JSONEncoder().encode(with)
        #expect(try JSONDecoder().decode(ServiceSnapshot.self, from: coded) == with)
        // What a service built before this slice sends: every field but the link.
        var older = try #require(JSONSerialization.jsonObject(with: coded) as? [String: Any])
        older["link"] = nil
        let decoded = try JSONDecoder().decode(ServiceSnapshot.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(decoded.link == nil && decoded.revision == 9 && decoded.epoch == with.epoch && decoded.clients == 2)
        let attachment = ServiceAttachment(client: UUID(), snapshot: with)
        #expect(try JSONDecoder().decode(ServiceAttachment.self, from: JSONEncoder().encode(attachment)) == attachment)

        // And through the real connection: the client reads the link the service holds.
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let live = rig.link()
        let started = try #require(await live.start())
        defer { live.stop() }
        let gate = rig.gate
        let service = try await ServiceMain.run(lockDirectory: rig.directory, observer: IdleStudio(), validator: Accepting(), requirement: nil,
                                                listener: .anonymous(), pause: { await gate.wait() }, link: live)
        let client = XPCEndpoint(endpoint: service.listener.endpoint)
        let attached = try await client.attach()
        #expect(attached.snapshot.link == live.snapshot() && attached.snapshot.link?.port == Int(started.port))
        _ = try await rig.request(started.port)
        let next = try await client.snapshot(attached.client)
        #expect(next.link?.pairing.workers.map(\.state) == ["pending"] && next.revision > attached.snapshot.revision)
        client.close()
        await service.stop()
    }

    // MARK: The state file

    @Test func theStateFileEqualsTheSnapshotsLinkHoldsPublicValuesOnlyAndIsAbsentWithoutOne() async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let live = rig.link()
        let host = rig.host(live, file: rig.state)
        let started = try #require(await live.start())
        defer { live.stop() }
        let proposal = try await rig.request(started.port)
        let attached = try await host.attach()
        await host.publishLink()
        let file = LinkStateFile(url: rig.state)
        let export = try file.read()
        let snapshot = try await host.snapshot(attached.client)
        #expect(export.link == snapshot.link && export.revision == snapshot.revision && export.epoch == host.epoch)
        // The Studio row of the same reading sits beside the link, so the file is the whole overview.
        #expect(export.studio == snapshot.studio && export.studio.status == "idle" && export.studio.availableCapacity == 2)
        #expect(export.version == 1 && export.writtenAt == start && export.processID == getpid())
        #expect(export.link.state == "listening" && export.link.pairing.workers.map(\.state) == ["pending"])
        // Public values only: not the request's code, not a path, not a key or a credential.
        let text = String(decoding: try Data(contentsOf: rig.state), as: UTF8.self)
        let stored = String(decoding: try Data(contentsOf: rig.store), as: UTF8.self)
        #expect(stored.contains(proposal.code) && !text.contains(proposal.code) && !text.contains("\"code\""))
        #expect(!text.contains(rig.directory.path) && !text.contains(NSHomeDirectory()) && !text.contains("PRIVATE") && !text.contains("credential\""))
        // It is written again at every reading, so its age says whether the service is still there.
        rig.clock.set(start.addingTimeInterval(3))
        await host.publishLink()
        let later = try file.read()
        #expect(later.writtenAt == start.addingTimeInterval(3) && later.revision > export.revision)
        #expect(later.link.pairing.workers.first?.codeLapsesInSeconds == 117)
        #expect(await host.linkFileWritten == true)
        await host.stopObserving()

        // Without a state file nothing is written, and a file that cannot be written is noticed, not fatal.
        let quiet = rig.host(live)
        _ = try await quiet.attach()
        await quiet.publishLink()
        #expect(await quiet.linkFileWritten == nil)
        let nowhere = rig.directory.appendingPathComponent("missing/link-state.json")
        let failing = rig.host(live, file: nowhere)
        _ = try await failing.attach()
        await failing.publishLink()
        #expect(await failing.linkFileWritten == false && !FileManager.default.fileExists(atPath: nowhere.path))
        await quiet.stopObserving(); await failing.stopObserving()

        // A file that is not one whole reading, or is another version's, is unreadable: never an empty link.
        try Data("{".utf8).write(to: rig.state)
        #expect(throws: LinkStateFailure.unreadable) { try file.read() }
        #expect(throws: LinkStateFailure.unreadable) { try LinkStateFile(url: nowhere).read() }
        var other = export; other.version = 2
        #expect(file.write(other))
        #expect(throws: LinkStateFailure.version) { try file.read() }
    }

    @Test func aCaptureOfAnOldStateFileReadsStaleAndNeverLive() async throws {
        let export = LinkExport(writtenAt: start, processID: 4242, epoch: UUID(), revision: 7, studio: .notObserved, link: written())
        // Three seconds old: as written, with the open request's time brought up to date.
        let fresh = export.presented(at: start.addingTimeInterval(3.9))
        #expect(!fresh.stale && fresh.exportAgeSeconds == 3 && fresh.link.state == "listening")
        #expect(fresh.link.workers.workers.first?.link == "linked" && fresh.link.workers.workers.first?.state == "setupBlocked")
        #expect(fresh.link.pairing.workers.last?.codeLapsesInSeconds == 97 && fresh.link.pairing.workers.last?.codeAttemptsLeft == 3)
        #expect(fresh.link.pairing.workers.first == export.link.pairing.workers.first)
        // Ten seconds old: Control rewrites the file every second, so this one was left behind.
        let old = export.presented(at: start.addingTimeInterval(10))
        #expect(old.stale && old.exportAgeSeconds == 10 && old.link.state == "stale" && old.link.port == 4433)
        let card = try #require(old.link.workers.workers.first)
        #expect(card.state == "unavailable" && card.lastKnownState == "setupBlocked" && card.link == "stale" && !card.acceptsNewWork && card.ageSeconds == 12)
        #expect(card.blockers == ["leaseUnavailable", "requirementsUnknown"] && card.power == "external" && card.capabilities != nil)
        // No request is said to be open: no time left and no attempts to use.
        #expect(old.link.pairing.workers.last == PairingContent.Row(host: "a0000002", state: "pending", hasCredentialReference: false, fingerprint: "ba9876543210"))
        #expect(export.presented(at: start.addingTimeInterval(500)).link.pairing.workers.last?.state == "lapsed")
        #expect(export.presented(at: start.addingTimeInterval(500)).link.workers.workers.first?.ageSeconds == 502)
        // A request whose time ran out since a fresh file was written reads lapsed, not open.
        var closing = export; closing.link.pairing.workers[1].codeLapsesInSeconds = 4
        #expect(closing.presented(at: start.addingTimeInterval(5)).link.pairing.workers.last?.state == "lapsed")
        #expect(!closing.presented(at: start.addingTimeInterval(5)).stale)
        // A file from the future is not fresher than an old one.
        let ahead = export.presented(at: start.addingTimeInterval(-60))
        #expect(ahead.stale && ahead.exportAgeSeconds == 0 && ahead.link.state == "stale")
        #expect(!export.presented(at: start.addingTimeInterval(-1)).stale)

        // What is drawn: the stale line with the file's age, the card as last known, nothing green.
        #expect(LinkPanel.listenerKey(old.link) == "link.export.stale" && LinkPanel.listenerKey(fresh.link) == "link.live.listening")
        #expect(LinkPanel.listener(old.link).contains("old") && LinkPanel.listener(old.link).contains("4433"))
        #expect(LinkPanel.age(10) == "Link state written 10 s ago")
        #expect(WorkerCard(row: card, language: "en").linkKey == "worker.link.stale")
        #expect(WorkerCard(row: card, language: "en").accessibilityText.contains("Link not confirmed"))
        let studio = connected()
        let drawn = CardContent.linkState(old, studio: studio)
        #expect(drawn.link == old && drawn.headerKey == "link.export.header" && drawn.statusKey == "Idle" && drawn.serviceNotes == ["link.live.quit.note"])
        #expect(try NativeCapture.png(drawn) != NativeCapture.png(CardContent.linkState(fresh, studio: studio)))

        // The second process's capture writes that card as the window opens on it, the board (S-115), or the panel's own JSON.
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sbx-s23-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let picture = root.appendingPathComponent("link.png"), json = root.appendingPathComponent("link.json")
        try NativeCapture.write(try PreviewOptions.parse(["--link-state", "/state.json", "--capture", picture.path]), link: old, studio: studio)
        #expect(try samePicture(Data(contentsOf: picture), NativeCapture.png(drawn.showing(.overview))))
        try NativeCapture.write(try PreviewOptions.parse(["--link-state", "/state.json", "--capture", json.path, "--capture-format", "inspector-json"]),
                                link: old, studio: studio)
        #expect(try JSONDecoder().decode(LinkPanelContent.self, from: Data(contentsOf: json)) == old)
        try NativeCapture.write(try PreviewOptions.parse(["--link", "live"]), link: old, studio: studio) // no capture asked for, nothing written
    }

    // MARK: Setup states

    @Test func noIdentityIsASetupStateWithNoOpenPortAndAPortInUseIsACardState() async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        // Before anything was tried the link says so.
        #expect(rig.link().snapshot().state == "starting" && LinkPanel.listenerKey(rig.link().snapshot()) == "link.live.starting")

        // No identity: nothing is opened and no start is counted.
        let empty = MemoryRecords(nil)
        let none = rig.link(manager: LinkIdentityManager(keychain: StoredCertificate(nil), records: empty))
        #expect(await none.start() == nil)
        let setup = none.snapshot()
        #expect(setup.state == "setup" && setup.error == "identityNotReady" && setup.startCounter == nil && setup.port == 0)
        #expect(!setup.identity.isReady && setup.identity.state == "notCreated" && empty.record == nil)
        #expect(LinkPanel.listenerKey(setup) == "link.live.setup" && LinkPanel.errorKey(setup) == "link.error.identityNotReady")
        #expect(try NativeCapture.png(CardContent.service(connected(setup))).count > 10_000)

        // The key withheld: the same, by its own name.
        let withheld = rig.link(credentials: Credentials(identity: nil))
        #expect(await withheld.start() == nil)
        #expect(withheld.snapshot().error == "credentialUnavailable" && rig.records.record?.startCounter == 4)

        // A port already in use: a state the card names with the port, never a crash.
        let holder = rig.link()
        let started = try #require(await holder.start())
        defer { holder.stop() }
        #expect(await holder.start()?.port == started.port && rig.records.record?.startCounter == 5) // a second call opens nothing more
        let second = rig.link(port: started.port)
        #expect(await second.start() == nil)
        let busy = second.snapshot()
        #expect(busy.state == "setup" && busy.error == "notListening" && busy.port == Int(started.port) && busy.identity.isReady)
        #expect(LinkPanel.listenerKey(busy) == "link.live.error.notListening" && LinkPanel.errorKey(busy) == nil)
        #expect(LinkPanel.listener(busy).contains(String(started.port)) && LinkPanel.listener(busy).contains("could not be opened"))
        #expect(try NativeCapture.png(CardContent.service(connected(busy))) != NativeCapture.png(CardContent.service(connected(setup))))
        // The first listener is untouched by the second's failure, and still answers.
        #expect(holder.snapshot().state == "listening")
        _ = try await rig.request(started.port)

        // Stopped is said too.
        second.stop()
        #expect(second.snapshot().state == "stopped" && second.snapshot().error == nil && LinkPanel.listenerKey(second.snapshot()) == "link.live.stopped")
    }

    @Test func afterARestartAStoredPairingReadsNotConnectedUntilTheWorkerDialsAgain() async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        // The first life: paired with the typed code, linked and heard.
        let first = rig.link()
        var started = try #require(await first.start())
        let proposal = try await rig.request(started.port)
        #expect(rig.approve("A0000001", code: proposal.code).succeeded)
        var lanes = try await rig.lanes(started.port)
        try await lanes.control.send(frame(LinkReplay.report(externalPower: true)))
        await eventually("linked") { first.snapshot().workers.workers.first?.link == "linked" && first.snapshot().workers.workers.first?.power == "external" }
        // Control quits: the lanes close and that life's card says the link is lost, keeping its report.
        first.stop()
        await eventually("lost") { first.snapshot().workers.workers.first?.link == "lost" }
        #expect(first.snapshot().workers.workers.first?.state == "setupBlocked" && first.snapshot().state == "stopped")
        lanes.control.close(); lanes.bulk.close()

        // The next life reads the same records file. The pairing is still there; nothing is linked.
        let second = rig.link()
        started = try #require(await second.start())
        defer { second.stop() }
        let after = second.snapshot()
        #expect(after.startCounter == 6 && after.pairing.workers.map(\.state) == ["approved"])
        let card = try #require(after.workers.workers.first)
        #expect(after.workers.workers.count == 1 && card.host == "a0000001" && card.link == "notConnected" && card.state == "unknown")
        #expect(card.ageSeconds == nil && card.blockers.isEmpty && card.power == "unknown" && !card.acceptsNewWork)
        #expect(WorkerCard(row: card, language: "en").linkKey == "worker.link.notConnected")
        #expect(WorkerCard(row: card, language: "en").reasons == ["readiness.noreport"])
        // The Worker dials again with its pinned key: linked without being approved a second time.
        lanes = try await rig.lanes(started.port)
        await eventually("linked again") { second.snapshot().workers.workers.first?.link == "linked" }
        #expect(second.snapshot().workers.workers.first?.state == "unknown")
        lanes.control.close(); lanes.bulk.close()
    }

    // MARK: The stand-in

    @Test func theStandInIsLinkedOnlyAfterItsOwnCodeIsTypedAndLinksAgainAfterALostLink() async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let live = rig.link()
        let started = try #require(await live.start())
        defer { live.stop() }
        let said = Announcements()
        let pace = LiveStandIn.Pace(retry: .milliseconds(40), report: .milliseconds(40), attempts: 2_000)
        let credential = started.credential, pin = started.fingerprint, clock = rig.clock
        let standIn = Task.detached {
            await LiveStandIn.run(port: started.port, credential: credential, pin: pin, clock: clock, pace: pace) { said.add($0) }
        }
        defer { standIn.cancel() }
        // What a Worker's screen would show: its name and the code it worked out itself.
        await eventually("announced") { !said.all.isEmpty }
        let shown = try JSONDecoder().decode(LinkReplay.Report.self, from: try #require(said.all.first))
        #expect(shown.worker == "5a1d0c0e" && shown.code.count == 8 && shown.port == Int(started.port) && shown.startCounter == 5)
        // Asked and refused, again and again: a pending row and no card.
        await eventually("refused") { live.snapshot().pairing.events.contains { $0.outcome == "pending" } }
        #expect(live.snapshot().pairing.workers.map(\.state) == ["pending"] && live.snapshot().workers.workers.isEmpty)
        // A wrong code from the owner's command approves nothing.
        #expect(rig.approve("5a1d0c0e", code: shown.code == "00000000" ? "11111111" : "00000000").outcome == "codeMismatch")
        #expect(live.snapshot().workers.workers.isEmpty)
        // The code the stand-in showed, typed in the other process's store: the running link takes it.
        #expect(rig.approve("5a1d0c0e", code: shown.code).succeeded)
        await eventually("linked") { live.snapshot().workers.workers.first?.link == "linked" && live.snapshot().workers.workers.first?.power == "external" }
        let card = try #require(live.snapshot().workers.workers.first)
        #expect(card.host == "5a1d0c0e" && card.state == "setupBlocked" && card.blockers == ["leaseUnavailable", "requirementsUnknown"] && !card.acceptsNewWork)
        #expect(said.all.count == 1)

        // The link is let go as a silent one would be. The stand-in dials again, as a Worker does.
        let accepted = { live.snapshot().pairing.events.filter { $0.outcome == "accepted" }.count }
        var seconds = 100.0
        for _ in 0..<40 where !live.snapshot().pairing.events.contains(where: { $0.outcome == "link.silent" }) {
            seconds += 100
            rig.mono.set(seconds: seconds)
            rig.ticker.fire()
        }
        #expect(live.snapshot().pairing.events.contains { $0.outcome == "link.silent" })
        let before = accepted()
        await eventually("linked again") { live.snapshot().workers.workers.first?.link == "linked" && accepted() > before }
        #expect(live.snapshot().workers.workers.first?.state != "unknown")
    }

    @Test func aStandInNobodyApprovesGivesUpAndOneWithNoListenerSaysSo() async throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let live = rig.link()
        let started = try #require(await live.start())
        let said = Announcements()
        await LiveStandIn.run(port: started.port, credential: started.credential, pin: started.fingerprint, clock: rig.clock,
                              pace: .init(retry: .milliseconds(10), report: .milliseconds(10), attempts: 3)) { said.add($0) }
        #expect(said.all.count == 2)
        #expect(try JSONDecoder().decode(Refused.self, from: try #require(said.all.last)).error == "standIn.notLinked")
        #expect(live.snapshot().pairing.workers.map(\.state) == ["pending"] && live.snapshot().workers.workers.isEmpty)
        // Nothing listening: the request is unanswered and that is all it says.
        live.stop()
        var answered = true
        for _ in 0..<200 where answered {
            answered = (try? await rig.request(started.port)) != nil
            if answered { try await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(!answered)
        let silent = Announcements()
        await LiveStandIn.run(port: started.port, credential: started.credential, pin: started.fingerprint, clock: rig.clock) { silent.add($0) }
        #expect(silent.all.count == 1)
        #expect(try JSONDecoder().decode(Refused.self, from: try #require(silent.all.first)).error == "standIn")
        #expect(LiveStandIn.Pace() == .init(retry: .seconds(3), report: .seconds(5), attempts: 60))
    }

    @Test func aDialTheSystemTurnsDownSaysWhyAndIsDialledAgain() async throws {
        // B-07: a dial the system refused before any TLS was spoken is dialled again; nothing else is.
        for code in [POSIXErrorCode.EADDRINUSE, .EADDRNOTAVAIL, .ECONNREFUSED] { #expect(LinkStandIn.refusedBeforeLeaving(.posix(code))) }
        for error in [NWError.posix(.ETIMEDOUT), .posix(.ECONNRESET), .tls(errSSLBadCert)] { #expect(!LinkStandIn.refusedBeforeLeaving(error)) }
        final class Tries: @unchecked Sendable { var count = 0 }
        let tries = Tries()
        let value = try await LinkStandIn.redialing(pause: .milliseconds(1)) { () async throws -> Int in
            tries.count += 1
            if tries.count < LinkStandIn.dialAttempts { throw LinkStandIn.Failure.refused("POSIXErrorCode(rawValue: 48): Address already in use") }
            return 7
        }
        #expect(value == 7 && tries.count == LinkStandIn.dialAttempts)
        // Refused every time: the last refusal is thrown with the system's words, after the last try.
        tries.count = 0
        await #expect(throws: LinkStandIn.Failure.refused("refused")) {
            try await LinkStandIn.redialing(pause: .milliseconds(1)) { () async throws -> Int in tries.count += 1; throw LinkStandIn.Failure.refused("refused") }
        }
        #expect(tries.count == LinkStandIn.dialAttempts)
        // Any other failure is thrown at once.
        tries.count = 0
        await #expect(throws: LinkStandIn.Failure.notConnected) {
            try await LinkStandIn.redialing(pause: .milliseconds(1)) { () async throws -> Int in tries.count += 1; throw LinkStandIn.Failure.notConnected }
        }
        #expect(tries.count == 1)
        // Over the wire: a loopback port nothing is bound to is refused by the system at once, and the stand-in says so in
        // the system's words, not as a bare notConnected. A stopped listener's port is not used: how soon it refuses
        // depends on the Mac.
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let port = try #require(releasedPort())
        do {
            _ = try await rig.request(port)
            Issue.record("answered on a port nobody listens on")
        } catch {
            let refused = try #require(error as? LinkStandIn.Failure)
            guard case .refused(let reason) = refused else { Issue.record("not refused by name: \(refused)"); return }
            #expect(reason.contains("Connection refused"), Comment(rawValue: reason))
        }
    }
    // MARK: The bind

    @Test func onlyTheLiveBindNamesNoLocalAddressAndItIsStillTLSOnly() throws {
        guard let rig = try Rig.make() else { return }
        defer { rig.remove() }
        let local = try #require(sec_identity_create(rig.controller))
        let tls = LinkListener.tls(local: local, queue: .main) { _ in false }
        // Every replay and every test: this Mac's loopback address, whatever the port.
        #expect(LinkListener.parameters(tls: tls, port: 4433).requiredLocalEndpoint == .hostPort(host: .ipv4(.loopback), port: 4433))
        #expect(LinkListener.parameters(tls: tls, port: 4433, bind: .loopback).requiredLocalEndpoint == .hostPort(host: .ipv4(.loopback), port: 4433))
        // The live link: no local address is named, so every address of this Mac answers on the port.
        let network = LinkListener.parameters(tls: tls, port: 4433, bind: .network)
        #expect(network.requiredLocalEndpoint == nil)
        #expect(network.defaultProtocolStack.applicationProtocols.first is NWProtocolTLS.Options && network.defaultProtocolStack.applicationProtocols.count == 1)
        // Built, never started: no test opens a port another Mac could reach.
        let reachable = try #require(LinkListener.listener(tls: tls, port: 0, bind: .network))
        #expect(reachable.parameters.requiredLocalEndpoint == nil && reachable.state == .setup)
        reachable.cancel()
        let loopback = try #require(LinkListener.listener(tls: tls, port: 0, bind: .loopback))
        #expect(loopback.parameters.requiredLocalEndpoint == .hostPort(host: .ipv4(.loopback), port: .any))
        loopback.cancel()
        #expect(LiveLink.defaultPort == 4433)
    }

    // MARK: Launch arguments

    @Test func launchArgumentsKeepTheLiveLinkApartFromEveryStagedSource() throws {
        let plain = try PreviewOptions.parse(["--link", "live"])
        #expect(plain.linkLive && plain.linkPort == nil && plain.linkState == nil && !plain.linkStandIn && plain.pairingStore == nil && plain.observe == nil)
        let full = try PreviewOptions.parse(["--link", "live", "--link-port", "4433", "--link-state", "/scratch/link-state.json",
                                             "--pairing-store", "/scratch/pairing.json", "--link-standin", "loopback", "--observe-snapshot", "/s.json"])
        #expect(full.linkLive && full.linkPort == 4433 && full.linkState?.path == "/scratch/link-state.json" && full.linkStandIn)
        #expect(full.pairingStore?.path == "/scratch/pairing.json" && full.observe?.snapshot?.path == "/s.json")
        // The records file of the live link sits beside this Mac's identity record, under one fixed name.
        #expect(LiveLink.records.lastPathComponent == "pairing-records.json")
        #expect(LiveLink.records.deletingLastPathComponent() == FileLinkIdentityRecordStore.applicationSupport.deletingLastPathComponent())
        let real = LiveLink.records.path
        for arguments in [["--link", "dead"], ["--link", "live", "--fixture", "active"], ["--link", "live", "--service", "live"],
                          ["--link", "live", "--capture", "/out.png"], ["--link", "live", "--capture-format", "inspector-json"],
                          ["--link", "live", "--link-replay", "loopback"], ["--link", "live", "--link-identity", "status"],
                          ["--link", "live", "--pairing-replay", "/p.json"], ["--link", "live", "--readiness-replay", "/r.json"],
                          ["--link-port", "4433"], ["--link", "live", "--link-port", "0"], ["--link", "live", "--link-port", "70000"],
                          ["--link", "live", "--link-port", "ssh"], ["--link-standin", "loopback"],
                          // The stand-in is approved like a Worker, so it needs a records file of its own and never the real one.
                          ["--link", "live", "--link-standin", "loopback"], ["--link", "live", "--link-standin", "loopback", "--pairing-store", real],
                          ["--link", "live", "--link-standin", "lan", "--pairing-store", "/scratch/pairing.json"],
                          ["--link", "live", "--link-state", "relative.json"], ["--link", "live", "--link-state", "/a/../b.json"],
                          // A state file alone is one to render: it needs somewhere to render to, and nothing staged beside it.
                          ["--link-state", "/scratch/link-state.json"], ["--link-state", "/scratch/link-state.json", "--capture", "/o.png", "--fixture", "idle"],
                          ["--link-state", "/scratch/link-state.json", "--capture", "/o.png", "--pairing-store", "/scratch/pairing.json"],
                          ["--link-state", "/scratch/link-state.json", "--capture", "/o.png", "--link-replay", "loopback"]] {
            #expect(throws: (any Error).self, Comment(rawValue: arguments.joined(separator: " "))) { try PreviewOptions.parse(arguments) }
        }
        // The owner's command is its own process: it never rides on the link's.
        for arguments in [["--link", "live", "--pairing", "approve", "a0000001", "--code", "AB12CD34", "--pairing-store", "/scratch/pairing.json"],
                          ["--link-state", "/s.json", "--capture", "/o.png", "--pairing", "revoke", "a0000001", "--pairing-store", "/scratch/pairing.json"]] {
            #expect(throws: PreviewError.invalidPairingCommand, Comment(rawValue: arguments.joined(separator: " "))) { try PreviewOptions.parse(arguments) }
        }
        let reader = try PreviewOptions.parse(["--link-state", "/scratch/link-state.json", "--capture", "/o.png"])
        #expect(!reader.linkLive && reader.linkState?.path == "/scratch/link-state.json" && reader.captureFormat == .png)
        let exported = try PreviewOptions.parse(["--link-state", "/scratch/link-state.json", "--capture", "/o.json", "--capture-format", "inspector-json",
                                                 "--observe-snapshot", "/s.json"])
        #expect(exported.captureFormat == .inspectorJSON && exported.observe?.snapshot?.path == "/s.json" && !exported.linkLive)
        // Without the flag there is no link in the launch, so no host is given one and no file is named.
        #expect(try !PreviewOptions.parse(["--observe", "live"]).linkLive)
        #expect(try PreviewOptions.parse(["--observe", "live"]).linkState == nil)
    }

    // MARK: The launcher

    @Test func runLinkLeavesItsProcessRunningHoldsNoGateOrLeaseAndStopsOnlyThatProcess() async throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/run-link.sh")
        try #require(FileManager.default.isExecutableFile(atPath: script.path))
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sbx-s23-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // A stand-in for the built app: it says what it was given, writes a first reading naming itself and stays up.
        let app = root.appendingPathComponent("stub-app")
        try Data("""
        #!/bin/bash
        echo "$@"
        [[ "$1" == --pairing ]] && exit 1
        state=""
        while [[ $# -gt 0 ]]; do [[ "$1" == --link-state ]] && state="$2"; shift; done
        printf '{\\n  "link" : {\\n    "port" : 45999,\\n    "state" : "listening"\\n  },\\n  "processID" : %d\\n}\\n' "$$" > "$state"
        while :; do sleep 1; done

        """.utf8).write(to: app)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.path)
        let state = root.appendingPathComponent("out/link-state.json").path, store = root.appendingPathComponent("records/pairing.json").path
        let environment = ["SIGNALBOX_LINK_APP": app.path]

        let launched = try run(script, ["--built", "--link-state", state, "--link-port", "45999", "--pairing-store", store], environment: environment)
        #expect(launched.status == 0, Comment(rawValue: launched.output))
        let line = try #require(launched.output.split(separator: "\n").first { $0.hasPrefix("run-link: process ") })
        let pid = try #require(Int32(line.dropFirst("run-link: process ".count)))
        defer { kill(pid, SIGKILL) }
        // The launcher has returned and its process is still up, as nobody's child: nothing holds it open.
        #expect(alive(pid) && pid != getpid())
        let ps = Process(), pipe = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps"); ps.arguments = ["-o", "ppid=", "-p", String(pid)]; ps.standardOutput = pipe
        try ps.run(); ps.waitUntilExit()
        #expect(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "1")
        // It printed the process, the state file, the log, the records file and how to stop it.
        for expected in ["run-link: state " + state, "run-link: log " + state + ".log", "run-link: pairing store " + store,
                         "run-link: link listening, port 45999", "--stop --link-state " + state] {
            #expect(launched.output.contains(expected), Comment(rawValue: expected))
        }
        // The app was given the live link, that state file, that port and that records file, and nothing else.
        let log = String(decoding: try Data(contentsOf: URL(fileURLWithPath: state + ".log")), as: UTF8.self)
        #expect(log.hasPrefix("--link live --link-state \(state) --link-port 45999 --pairing-store \(store)\n"))
        // Launching takes neither the UI gate nor a build-lease slot: with `--built` the script runs no
        // shared tool at all, and it names neither of those two anywhere.
        let text = String(decoding: try Data(contentsOf: script), as: UTF8.self)
        #expect(!text.contains("ui-test-gate") && !text.contains("ui_gate_acquire") && !text.contains("build-lease.sh"))
        #expect(text.components(separatedBy: ".claude/scripts/").count == 2 && text.contains(".claude/scripts/verify-app.sh\" --repo \"$repo\" --platform macos --arena \"$arena\" --build-only"))

        // A second launch on the same state file is refused while the first is up.
        let again = try run(script, ["--built", "--link-state", state], environment: environment)
        #expect(again.status == 1 && again.output.contains("already running as process \(pid)") && alive(pid))
        // Stopping ends that process and no other.
        let stopped = try run(script, ["--stop", "--link-state", state], environment: environment)
        #expect(stopped.status == 0 && stopped.output.contains("stopped process \(pid)"))
        for _ in 0..<100 where alive(pid) { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!alive(pid) && alive(getpid()))
        let twice = try run(script, ["--stop", "--link-state", state], environment: environment)
        #expect(twice.status == 0 && twice.output.contains("no running link"))
        // A state file that names some other live process stops nothing: this test process is not a link.
        try Data("{\n  \"processID\" : \(getpid())\n}\n".utf8).write(to: URL(fileURLWithPath: state))
        let other = try run(script, ["--stop", "--link-state", state], environment: environment)
        #expect(other.status == 0 && other.output.contains("no running link") && alive(getpid()))
        // The owner's command goes straight to the built app as a second process, with the app's own
        // exit status (here the stub's refusal) and the fixed records file when none is named.
        let typed = try run(script, ["--pairing", "approve", "5a1d0c0e", "--code", "AB12CD34", "--pairing-store", store], environment: environment)
        #expect(typed.status == 1 && typed.output == "--pairing approve 5a1d0c0e --code AB12CD34 --pairing-store \(store)\n")
        let fixed = try run(script, ["--pairing", "revoke", "5a1d0c0e"], environment: ["SIGNALBOX_LINK_APP": app.path, "HOME": root.path])
        #expect(fixed.status == 1, Comment(rawValue: fixed.output))
        #expect(fixed.output == "--pairing revoke 5a1d0c0e --pairing-store \(root.path)/Library/Application Support/com.signalbox.control/pairing-records.json\n")
        // A capture is a render and is not this script's; no built app means nothing was run.
        #expect(try run(script, ["--pairing", "approve", "5a1d0c0e", "--code", "AB12CD34", "--capture", "/o.png"], environment: environment).status == 2)
        let unbuilt = try run(script, ["--pairing", "revoke", "5a1d0c0e"], environment: ["SIGNALBOX_LINK_APP": root.appendingPathComponent("absent").path])
        #expect(unbuilt.status == 2 && unbuilt.output.contains("Nothing was run"))
        // Arguments it cannot read are refused before anything is built or started.
        #expect(try run(script, ["--built"], environment: environment).status == 2)
        #expect(try run(script, ["--built", "--link-state", "relative.json"], environment: environment).status == 2)
        #expect(try run(script, ["--built", "--link-state", state, "--link-port", "ssh"], environment: environment).status == 2)
        #expect(try run(script, ["--built", "--link-state", state, "--loud"], environment: environment).status == 2)
        // An app that ends before it writes a reading is a failed launch, said with its log.
        let dying = root.appendingPathComponent("dying-app")
        try Data("#!/bin/bash\necho no identity today\nexit 3\n".utf8).write(to: dying)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dying.path)
        let failed = try run(script, ["--built", "--link-state", root.appendingPathComponent("dead/link-state.json").path], environment: ["SIGNALBOX_LINK_APP": dying.path])
        #expect(failed.status == 1 && failed.output.contains("exited before it wrote") && failed.output.contains("no identity today"))
        let missing = try run(script, ["--built", "--link-state", state], environment: ["SIGNALBOX_LINK_APP": root.appendingPathComponent("absent").path])
        #expect(missing.status == 1 && missing.output.contains("no built app"))
    }

    // MARK: Copy

    @Test func everyLanguageCoversTheLinkPanelTheQuitNoteAndThePortAndSetupErrors() throws {
        var keys: Set<String> = ["link.live.title", "link.live.listening", "link.live.starting", "link.live.restarting", "link.live.stopped",
                                 "link.live.setup", "link.live.error.notListening", "link.live.quit.note", "link.live.workers.empty", "link.live.requests", "link.live.note",
                                 "worker.link.notConnected", "worker.link.stale", "worker.link.linked", "worker.link.lost",
                                 "link.export.header", "link.export.age", "link.export.stale", "link.export.unreadable"]
        let failures: [LinkListener.StartFailure] = [.identityNotReady(.notCreated), .credentialUnavailable, .credentialMismatch, .notCounted(.notReady), .notListening]
        failures.forEach { keys.insert($0.messageKey) }
        var listening = written(port: 52002)
        listening.pairing.storeUnreadable = true
        var empty = written(); empty.workers.workers = []; empty.pairing.workers = []; empty.pairing.events = []
        var states: [LinkPanelContent] = [LinkPanelContent(link: listening), LinkPanelContent(link: empty),
                                          LinkExport(writtenAt: start, processID: 1, epoch: UUID(), revision: 1, studio: .notObserved, link: listening).presented(at: start.addingTimeInterval(90))]
        for failure in failures {
            var setup = empty; setup.state = "setup"; setup.error = failure.code; setup.startCounter = nil
            states.append(LinkPanelContent(link: setup))
            // Every start failure has a line of its own on the card: the port line, or the failure's message.
            #expect(LinkPanel.errorKey(setup) == (failure == .notListening ? nil : failure.messageKey))
            #expect(LinkPanel.listenerKey(setup) == (failure == .notListening ? "link.live.error.notListening" : "link.live.setup"))
        }
        // A lost listener being reopened (B-51) has its own line and asks for attention without asking for setup.
        var restarting = empty; restarting.state = "restarting"
        states.append(LinkPanelContent(link: restarting))
        #expect(LinkPanel.listenerKey(restarting) == "link.live.restarting" && LinkPanel.errorKey(restarting) == nil)
        #expect(LinkPanel.listenerRole(restarting) == .attention && !MachinesEntry.needsSetup(restarting))
        var renders: Set<Data> = []
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            // A port is a name: its digits are never grouped, in any language.
            #expect(LinkPanel.listener(listening, language: language).contains("52002"))
            #expect(LinkPanel.age(1_234, language: language).contains("234"))
            for state in states {
                let picture = try NativeCapture.png(CardContent.linkState(state, studio: connected()), language: language)
                #expect(picture.count > 10_000)
                renders.insert(picture)
            }
        }
        #expect(renders.count == states.count * 5)
        #expect(PreviewStrings.text("link.live.quit.note") == "The Worker link runs inside this app for now. It ends when Signalbox Control quits.")
        #expect(PreviewStrings.text("link.live.error.notListening").contains("Another process is most likely using it"))
        // The panel lists approved Workers as cards and everything else as requests, never both.
        let panel = LinkPanel(content: LinkPanelContent(link: listening))
        #expect(panel.requests.map(\.host) == ["a0000002"] && listening.workers.workers.map(\.host) == ["a0000001"])
        // A draining service still says the link ends with the app.
        #expect(CardContent.service(connected(listening, draining: true)).serviceNotes == ["link.live.quit.note", "service.draining"])
    }
}
