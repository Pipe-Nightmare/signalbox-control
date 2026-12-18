import AppKit
import CryptoKit
import Foundation
import Network
import Security
import SignalboxCore
import Testing
@testable import SignalboxControl

// MARK: - Helpers

// Every listener here binds this Mac's loopback address on a port the system picks, and every caller
// is the stand-in over real mutual TLS 1.3. The identities are the throwaway fixtures of the test
// bundle (`Tests/Fixtures/link-test-*.p12`, password `fixture-only`), imported into this process's
// memory and never into a Keychain; their private keys are public knowledge. Never pair a real Mac
// with one. Time is the two injected clocks; an interval runs when the test fires it.

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private final class BundleAnchor {}

private func fingerprint(_ identity: SecIdentity) throws -> PublicKeyFingerprint {
    var certificate: SecCertificate?
    #expect(SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess)
    let leaf = try #require(certificate)
    let key = try #require(SecCertificateCopyKey(leaf))
    let bytes = try #require(SecKeyCopyExternalRepresentation(key, nil) as Data?)
    return try PublicKeyFingerprint(sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
}
private func der(_ identity: SecIdentity) throws -> Data {
    var certificate: SecCertificate?
    #expect(SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess)
    return SecCertificateCopyData(try #require(certificate)) as Data
}
private func caller(_ n: Int = 1, instance: Int? = nil) -> WorkerIntroduction.Worker {
    WorkerIntroduction.Worker(machine: MachineIdentity(installationID: UUID(uuidString: String(format: "A0000%03d-0000-4000-8000-000000000001", n))!),
                              instanceID: UUID(uuidString: String(format: "B0000%03d-0000-4000-8000-000000000001", instance ?? n))!)
}
private func name(_ worker: WorkerIntroduction.Worker) -> String { String(worker.machine.installationID.uuidString.lowercased().prefix(8)) }
private func source(_ worker: WorkerIntroduction.Worker) -> SourceIdentity { SourceIdentity(machine: worker.machine, localSourceID: "worker-readiness") }
private let generation = UUID(uuidString: "77777777-7777-4777-8777-777777777777")!

/// One report as a Worker frames it: a full snapshot, protocol 1.1. `machine` is who the report says it is from.
private func frame(_ report: ReadinessReport = LinkReplay.report(externalPower: false), from worker: WorkerIntroduction.Worker = caller(),
                   sequence: UInt64 = 1, request: UUID = UUID(), inReplyTo: UUID? = nil, machine: MachineIdentity? = nil) -> ControlFrame {
    let named = SourceIdentity(machine: machine ?? worker.machine, localSourceID: "worker-readiness")
    let event = SnapshotEvent(source: named, generation: generation, sequence: sequence, receivedAtNanoseconds: 0, kind: .full)
    return ControlFrame(version: ProtocolVersion(major: 1, minor: 1), requestID: request,
                        operation: .readinessSnapshot(ReadinessSnapshot(event: event, report: report, inReplyTo: inReplyTo)))
}
private func heartbeat(_ sequence: UInt64 = 1) -> ControlFrame { ControlFrame(requestID: UUID(), operation: .heartbeat(sequence: sequence)) }

private final class StoredCertificate: LinkKeychain, @unchecked Sendable {
    let stored: Data
    init(_ certificate: Data) { stored = certificate }
    func certificate(label: String) throws -> Data? { stored }
    func publicKey(label: String) throws -> Data? { nil }
    func createKey(label: String) throws -> Data { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
    func sign(_ message: Data, label: String) throws -> Data { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
    func addCertificate(_ certificate: Data, label: String) throws { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
}
private final class MemoryRecords: LinkIdentityRecordStore, @unchecked Sendable {
    var record: LinkIdentityRecord?
    func load() throws -> LinkIdentityRecord? { record }
    func save(_ record: LinkIdentityRecord) throws { self.record = record }
}
private struct Credentials: LinkCredentialSource, @unchecked Sendable {
    var identity: SecIdentity?
    func identity(label: String) throws -> SecIdentity? { identity }
}

/// An interval a test runs by hand, on the listener's own queue, and waits for.
private final class ManualTicker: LinkTicker, @unchecked Sendable {
    private let lock = NSLock()
    private var tick: (@Sendable () -> Void)?
    private var queue: DispatchQueue?
    private var seconds: TimeInterval?
    private var stopped = false
    var interval: TimeInterval? { lock.lock(); defer { lock.unlock() }; return seconds }
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func start(every seconds: TimeInterval, on queue: DispatchQueue, _ tick: @escaping @Sendable () -> Void) {
        lock.lock(); self.seconds = seconds; self.queue = queue; self.tick = tick; stopped = false; lock.unlock()
    }
    func cancel() { lock.lock(); tick = nil; stopped = true; lock.unlock() }
    func fire() {
        lock.lock(); let tick = self.tick, queue = self.queue; lock.unlock()
        if let tick, let queue { queue.sync(execute: tick) }
    }
}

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

/// One controller listening with sessions, a registry that holds no requirements, and two Worker keys.
@MainActor private struct Rig {
    let clock = SteppedClock(start)
    let mono = SteppedMonotonicClock()
    let store: MemoryPairingStore
    let endpoint: PairingEndpoint
    let registry: WorkerRegistry
    let ticker = ManualTicker()
    let sessions: LinkSessions
    let records = MemoryRecords()
    let keychain: StoredCertificate
    let controller: SecIdentity, worker: SecIdentity, rekeyed: SecIdentity
    var manager: LinkIdentityManager { LinkIdentityManager(keychain: keychain, records: records) }

    /// nil where the system cannot import an identity into memory only (before macOS 15).
    static func make(_ seeded: [PairingRecord] = [], limits: LinkSessions.Limits = .init(), realTimer: Bool = false) throws -> Rig? {
        guard #available(macOS 15.0, *) else { return nil }
        let controller = try bundled("controller")
        return Rig(seeded, controller: controller, worker: try bundled("worker"), rekeyed: try bundled("worker-rekeyed"),
                   certificate: try der(controller), limits: limits, realTimer: realTimer)
    }
    private init(_ seeded: [PairingRecord], controller: SecIdentity, worker: SecIdentity, rekeyed: SecIdentity, certificate: Data,
                 limits: LinkSessions.Limits, realTimer: Bool) {
        self.controller = controller; self.worker = worker; self.rekeyed = rekeyed
        store = MemoryPairingStore(seeded)
        endpoint = PairingEndpoint(store: store, clock: clock)
        registry = WorkerRegistry(clock: mono, requirements: nil)
        sessions = LinkSessions(endpoint: endpoint, registry: registry, clock: mono, limits: limits, ticker: realTimer ? TimerTicker() : ticker)
        keychain = StoredCertificate(certificate)
        records.record = LinkIdentityRecord(installationID: UUID(uuidString: "C0000001-0000-4000-8000-000000000001")!,
                                            instanceID: UUID(uuidString: "C0000001-0000-4000-8000-000000000002")!, startCounter: 4)
    }
    func listener() -> LinkListener {
        LinkListener(manager: manager, credentials: Credentials(identity: controller), endpoint: endpoint, clock: clock, sessions: sessions)
    }
    /// The whole pairing: the Worker asks over the link and the owner types the code the Worker derived.
    func pair(_ port: UInt16, _ who: WorkerIntroduction.Worker = caller(), with credential: SecIdentity? = nil) async throws {
        let proposal = try await LinkStandIn.request(worker: who, port: port, credential: credential ?? worker, clock: clock, timeout: patience)
        _ = try endpoint.approve(who.machine, code: proposal.code).get()
    }
    func lane(_ lane: String, _ port: UInt16, _ who: WorkerIntroduction.Worker = caller(), with credential: SecIdentity? = nil) async throws -> LinkStandIn.Lane {
        try await LinkStandIn.Lane.open(lane, worker: who, port: port, credential: credential ?? worker, clock: clock, timeout: patience)
    }
    /// Both lanes, `control` first, as a Worker opens them.
    func link(_ port: UInt16, _ who: WorkerIntroduction.Worker = caller(), with credential: SecIdentity? = nil) async throws
        -> (control: LinkStandIn.Lane, bulk: LinkStandIn.Lane) {
        let control = try await lane(LinkWire.control, port, who, with: credential)
        return (control, try await lane(LinkWire.bulk, port, who, with: credential))
    }
    /// The refusal a lane's introduction met: the listener closed without a reply.
    func refused(_ lane: String, _ port: UInt16, _ who: WorkerIntroduction.Worker = caller(), with credential: SecIdentity? = nil) async -> Bool {
        do { _ = try await self.lane(lane, port, who, with: credential); return false }
        catch { return error as? LinkStandIn.Failure == .unanswered }
    }
    func card(_ who: WorkerIntroduction.Worker = caller()) -> WorkerCardRow? { registry.content().workers.first { $0.host == name(who) } }
    func outcomes() -> [String] { endpoint.events.map(\.outcome) }
    func accepted() -> [String] { endpoint.events.compactMap(\.operation) }
    func record(_ who: WorkerIntroduction.Worker, _ identity: SecIdentity, _ state: PairingState) throws -> PairingRecord {
        PairingRecord(machine: who.machine, instanceID: who.instanceID, fingerprint: try fingerprint(identity), state: state)
    }
}

/// How long any live-link wait in this file allows: each `eventually`, and every stand-in dial and read. GitHub's
/// hosted Mac runner stops the whole test process for 26-40 s in nearly every run, and starves it besides (B-21), so
/// a minute. Only a failing wait ever reaches it: one that succeeds returns as soon as its condition holds.
private let patience: TimeInterval = 60

/// What another queue does shows a moment later. Real time, because the lanes are real connections. A process that
/// was paused can wake past the deadline before the task it waits on has run again, so a passed deadline only ends
/// the wait after fifty more looks, a second of real progress at least, and a pause cannot fail it on its first look.
/// True when the condition held, so a test can stop rather than read on past a wait that failed.
@discardableResult @MainActor private func eventually(_ what: String, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(patience)
    var lateLooks = 0
    while !condition() {
        if ContinuousClock.now >= deadline { lateLooks += 1; if lateLooks > 50 { break } }
        try? await Task.sleep(for: .milliseconds(20))
    }
    let held = condition()
    #expect(held, Comment(rawValue: what))
    return held
}

private final class DeliveryLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [DeliveryEvent] = []
    var values: [DeliveryEvent] { lock.lock(); defer { lock.unlock() }; return events }
    func add(_ event: DeliveryEvent) { lock.lock(); events.append(event); lock.unlock() }
}

@Suite(.serialized) @MainActor struct LinkSessionTests {
    @Test func approvedPeerWithNoOrderCannotOfferEvidence() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        let lanes = try await rig.link(started.port)
        defer { lanes.control.close(); lanes.bulk.close() }
        let plan = PartitionFixture.planned(PartitionFixture.selection().carved[0].partition)
        let attempt = AttemptIdentity(run: RunIdentity(controller: started.controller, runID: UUID()),
                                      partitionID: plan.identifier, generation: 1)
        let owner = QualifiedProcessIdentity(machine: caller().machine, bootGeneration: UUID(), processID: 52, startNanoseconds: 10)
        let receipt = PartitionFixture.receipt(attempt, plan, owner: owner)
        let offer = EvidenceOffer(orderID: UUID(), receipt: receipt,
            result: EvidenceStream(path: "test.xcresult", byteCount: 1, digest: ArtifactDigest(content: Data([1]))),
            log: EvidenceStream(path: "test.log", byteCount: 0, digest: ArtifactDigest(content: Data())))
        try await lanes.control.send(ControlFrame(version: ProtocolVersion(minor: 6), requestID: UUID(),
                                                  operation: .evidenceOffer(offer)))
        #expect(await lanes.control.closed(within: patience))
        #expect(await lanes.bulk.closed(within: patience))
    }

    @Test func onlyTheSelectedPeerCanConfirmTheExactOffer() async throws {
        guard let rig = try Rig.make() else { return }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? TransferFixture.remove(scratch) }
        let fixture = try TransferFixture.write(into: scratch)
        let digest = fixture.product.manifestDigest
        var sender = ArtifactSender()
        sender.limits.chunkBytes = 1024
        let package = try sender.package(fixture.product, request: fixture.request, capabilities: TransferFixture.capabilities,
            evidence: ArtifactRemoteEvidence(manifestDigest: digest, relocationVerified: true))
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        let worker = caller()
        let other = caller(2)
        try await rig.pair(started.port)
        try await rig.pair(started.port, other, with: rig.rekeyed)
        for scenario in ["interrupted", "changed", "cache", "stalled", "matched"] {
            let lanes = try await rig.link(started.port)
            defer { lanes.control.close(); lanes.bulk.close() }
            let before = rig.accepted().count
            try await lanes.control.send(heartbeat())
            await eventually("worker heard") { rig.accepted().count > before }
            let log = DeliveryLog()
            listener.deliver(package, to: worker.machine) { log.add($0) }
            let presentation = try await lanes.control.frame(within: patience)
            let approval = ControllerApproval.approved(ControllerPin(machine: started.controller.machine,
                instanceID: started.controller.instanceID, fingerprint: lanes.control.fingerprint))
            let peer = PresentedController(identity: lanes.control.controller, fingerprint: lanes.control.fingerprint)
            let paired = try PairedAuthority(presentation: ControlFrameCodec.encode(presentation), approval: approval, peer: peer)
            let frame = try await lanes.control.frame(within: patience)
            var transfer = try ProductTransfer(request: ControlFrameCodec.encode(frame), paired: paired,
                                               worker: worker.machine, approval: approval, peer: peer)
            #expect(transfer.offer.evidence.manifestDigest == digest)
            if scenario == "changed" {
                let original = String(decoding: try ControlFrameCodec.encode(frame).dropFirst(4), as: UTF8.self)
                let changed = original.replacingOccurrences(of: digest.sha256, with: ArtifactDigest(content: Data()).sha256)
                #expect(throws: FrameRejection.malformed) {
                    try ProductTransfer(request: LinkWire.framed(Data(changed.utf8)), paired: paired,
                                        worker: worker.machine, approval: approval, peer: peer)
                }
                print("S-93 changed offer refused before receiving bytes")
            }
            let busy = DeliveryLog()
            listener.deliver(package, to: worker.machine) { busy.add($0) }
            await eventually("one transfer per Worker") { busy.values == [.refused] }
            let empty = transfer
            var received = Data()
            while transfer.offset < transfer.offer.byteCount {
                let bytes = try await lanes.bulk.chunk(within: patience)
                #expect(bytes.count <= 1024)
                try transfer.append(at: transfer.offset, bytes: bytes)
                received.append(bytes)
                if received.count == 1024 {
                    rig.ticker.fire()
                    #expect(try await lanes.control.frame(within: patience).operation == .heartbeat(sequence: 1))
                }
            }
            #expect(received == package.bytes)
            await eventually("only locally sent") { log.values.last == .sent }
            let offsets = log.values.compactMap { event -> Int? in
                guard case .sending(let offset, let total) = event else { return nil }
                #expect(total == received.count && offset <= total)
                return offset
            }
            #expect(offsets.first == 0 && offsets.last == received.count && offsets == offsets.sorted())
            let ack = try transfer.acknowledgement(for: digest, source: .received)
            let reply = ControlFrame(version: ProtocolVersion(minor: 4), requestID: UUID(), operation: .productAcknowledgement(ack))
            if scenario == "interrupted" {
                lanes.bulk.close()
                await eventually("interrupted") { log.values.last == .refused }
            } else if scenario == "cache" {
                let cache = try empty.acknowledgement(for: digest, source: .cacheHit)
                try await lanes.control.send(ControlFrame(version: ProtocolVersion(minor: 4), requestID: UUID(),
                                                         operation: .productAcknowledgement(cache)))
                await eventually("wrong acknowledgement type") { log.values.last == .refused }
            } else if scenario == "stalled" {
                rig.mono.set(seconds: 31)
                let before = rig.accepted().count
                try await lanes.control.send(heartbeat(2))
                await eventually("heard from peer") { rig.accepted().count > before }
                rig.ticker.fire()
                await eventually("no transfer progress") { log.values.last == .refused }
            } else if scenario == "changed" {
                let text = String(decoding: try ControlFrameCodec.encode(reply).dropFirst(4), as: UTF8.self)
                let changed = text.replacingOccurrences(of: digest.sha256, with: ArtifactDigest(content: Data()).sha256)
                try await lanes.control.send(LinkWire.framed(Data(changed.utf8)))
                await eventually("changed digest") { log.values.last == .refused }
            } else {
                let foreign = try await rig.link(started.port, other, with: rig.rekeyed)
                defer { foreign.control.close(); foreign.bulk.close() }
                let count = rig.accepted().count
                try await foreign.control.send(reply)
                await eventually("foreign reply processed") { rig.accepted().count > count }
                #expect(log.values.last == .sent)
                try await lanes.control.send(reply)
                await eventually("exact match") { log.values.last == .delivered(ack) }
            }
            print("S-93", scenario, digest.sha256, offsets, log.values.suffix(2))
            #expect(rig.card()?.acceptsNewWork != true)
        }
    }

    // MARK: A report becomes the card

    @Test func aPairedWorkerMustAnswerForEachPreparedProduct() async throws {
        guard let rig = try Rig.make() else { return }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? TransferFixture.remove(scratch) }
        func prepare(_ label: String) throws -> ProductPlan {
            let package = try TransferFixture.write(into: scratch.appendingPathComponent(label),
                                                    extraFiles: ["identity": Data(label.utf8)])
            return try ArtifactSender().prepare(package.product, request: package.request, capabilities: TransferFixture.capabilities).get()
        }
        let first = try prepare("A"), second = try prepare("B")
        #expect(first.manifestDigest != second.manifestDigest)
        let live = LiveLink(manager: rig.manager, credentials: Credentials(identity: rig.controller), store: rig.store,
                            clock: rig.clock, monotonic: rig.mono, preparedProduct: first, port: 0, bind: .loopback, ticker: rig.ticker)
        let started = await live.start()
        defer { live.stop() }
        let port = try #require(started?.port)
        try await rig.pair(port)
        func card() -> WorkerCardRow? { live.snapshot().workers.workers.first }
        func export(_ phase: String, ready: Bool) throws {
            let data = try live.snapshot().workers.json()
            let row = try #require(JSONDecoder.pairing.decode(WorkerContent.self, from: data).workers.first)
            #expect(row.link == "linked" && row.acceptsNewWork == ready)
            print("S-92 " + phase + " " + String(decoding: data, as: UTF8.self))
        }
        func challenge(_ lane: LinkStandIn.Lane, _ plan: ProductPlan) async throws -> (ReadinessRequirements, UUID) {
            let frame = try await lane.frame(within: patience)
            guard case .readinessContext(let context) = frame.operation else { throw LinkStandIn.Failure.unanswered }
            let required = try #require(context.requirements)
            #expect(context.source == source(caller()))
            #expect(required.environment == plan.manifest.environment && required.workKind == .simulatorUnit)
            #expect(required.minimumStorageBytes == UInt64(plan.totalBytes))
            let ask = try await lane.frame(within: patience)
            #expect(ask.operation == .requestSnapshot(source(caller())))
            return (required, ask.requestID)
        }
        func echo(_ requirements: ReadinessRequirements) -> ReadinessReport {
            ReadinessReport(requirements: requirements, capabilities: TransferFixture.capabilities, runtimeInventoryComplete: true,
                            externalPower: true, pressureNormal: true, awake: true, executionUserAvailable: true,
                            lease: .available, advice: .ready)
        }

        let lanes = try await rig.link(port)
        try await lanes.control.send(frame())
        let (a, firstID) = try await challenge(lanes.control, first)
        try await lanes.control.send(frame(echo(a), sequence: 2, inReplyTo: firstID))
        await eventually("first product ready") { card()?.acceptsNewWork == true }
        live.setPreparedProduct(first)
        try export("first", ready: true)

        live.setPreparedProduct(second)
        try export("changed", ready: false)
        rig.ticker.fire()
        let (b, secondID) = try await challenge(lanes.control, second)
        #expect(a.identifier != b.identifier)
        #expect(try await lanes.control.frame(within: patience).operation == .heartbeat(sequence: 1))
        try await lanes.control.send(frame(echo(a), sequence: 3, inReplyTo: firstID))
        try await lanes.control.send(heartbeat())
        try await lanes.control.send(frame(echo(b), sequence: 4))
        await eventually("uncorrelated report shown") { card()?.requirementsMismatched == false }
        #expect(card()?.acceptsNewWork == false)
        try await lanes.control.send(frame(echo(b), sequence: 5, inReplyTo: secondID))
        await eventually("second product ready") { card()?.acceptsNewWork == true }
        try export("second", ready: true)

        let again = try await rig.link(port)
        let (current, reconnectID) = try await challenge(again.control, second)
        #expect(reconnectID != secondID && card()?.acceptsNewWork == false)
        try await again.control.send(frame(echo(current), sequence: 6, inReplyTo: reconnectID))
        await eventually("fresh after reconnect") { card()?.acceptsNewWork == true }
        live.setPreparedProduct(nil)
        #expect(card()?.acceptsNewWork == false)
        rig.ticker.fire()
        #expect(try await again.control.frame(within: patience).operation == .readinessContext(.init(source: source(caller()), requirements: nil)))
    }

    @Test func anApprovedWorkersReportAppearsAsItsCardWithWhatItSent() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        // Approved and not yet linked: nothing shows a card for it.
        #expect(rig.registry.content().workers.isEmpty)
        let lanes = try await rig.link(started.port)
        // Linked is not ready: the card says no report has come.
        await eventually("linked") { rig.card()?.link == "linked" }
        let silent = try #require(rig.card())
        #expect(silent.state == "unknown" && !silent.acceptsNewWork && silent.blockers.isEmpty && silent.ageSeconds == nil && silent.capabilities == nil)
        #expect(WorkerCard(row: silent, language: "en").reasons == ["readiness.noreport"])

        rig.mono.set(seconds: 100)
        try await lanes.control.send(frame(LinkReplay.report(externalPower: false)))
        await eventually("first report") { rig.card()?.power == "battery" }
        rig.mono.set(seconds: 107)
        let first = try #require(rig.card())
        #expect(first.host == "a0000001" && first.state == "setupBlocked" && !first.acceptsNewWork && first.link == "linked")
        // Its own reasons, in its own order, the unavailable lease observation among them.
        #expect(first.blockers == ["externalPowerRequired", "leaseUnavailable", "requirementsUnknown"])
        #expect(first.power == "battery" && first.ageSeconds == 7 && first.places == [.init(pool: "simulator", count: 1)])
        #expect(first.capabilities == .init(architecture: "arm64", operatingSystem: "27.2 (24C101)", xcode: "27.2 (18C99)"))
        // This Mac holds no requirements, so it sent none, and the card says so.
        #expect(first.requirementsSent == false && first.lastKnownState == nil && !first.requirementsMismatched)
        #expect(rig.registry.content().capacity.workerPlaces == 1)

        try await lanes.control.send(frame(LinkReplay.report(externalPower: true), sequence: 2))
        await eventually("second report") { rig.card()?.power == "external" }
        let second = try #require(rig.card())
        #expect(second.state == "setupBlocked" && second.blockers == ["leaseUnavailable", "requirementsUnknown"] && second.ageSeconds == 0)
        #expect(rig.accepted() == ["readinessSnapshot", "readinessSnapshot"] && rig.outcomes() == ["accepted", "accepted"])
        // Nothing this Mac sent made it ready, and nothing it holds could: no requirements exist to send.
        #expect(rig.registry.readiness(of: caller().machine).state == .setupBlocked)
    }

    @Test func bothLaneRepliesCarryOneIdenticalControllerIdentity() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        let lanes = try await rig.link(started.port)
        // What the Worker requires before it uses either lane: one controller, start counter included, one key.
        #expect(lanes.control.controller == lanes.bulk.controller && lanes.control.controller == started.controller)
        #expect(started.controller.epoch == 5 && rig.records.record?.startCounter == 5)
        #expect(lanes.control.fingerprint == started.fingerprint && lanes.bulk.fingerprint == started.fingerprint)
        #expect(try lanes.control.fingerprint == fingerprint(rig.controller))
    }

    // MARK: Who gets a lane

    @Test func anUnknownPendingRevokedOrWrongKeyPeerGetsNoLaneAndNoFrameOfItsIsRead() async throws {
        guard let seeding = try Rig.make() else { return }
        // Worker 3 is revoked; Worker 4 is approved with the other key; Worker 5 is approved with this key.
        let seeded = [try seeding.record(caller(3), seeding.worker, .revoked), try seeding.record(caller(4), seeding.rekeyed, .approved),
                      try seeding.record(caller(5), seeding.worker, .approved)]
        guard let rig = try Rig.make(seeded) else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        var expected: [String] = []
        for lane in [LinkWire.control, LinkWire.bulk] {
            // Unknown: never asked to pair.
            #expect(await rig.refused(lane, started.port, caller(1)))
            // Revoked.
            #expect(await rig.refused(lane, started.port, caller(3)))
            // An approved Worker's name with a key that is not its record's.
            #expect(await rig.refused(lane, started.port, caller(5), with: rig.rekeyed))
            // An approved key naming a Worker other than its own record: one unknown, one approved with another key.
            #expect(await rig.refused(lane, started.port, caller(6)))
            #expect(await rig.refused(lane, started.port, caller(4)))
            // The approved Worker's machine and key, but not the installation instance that was approved.
            #expect(await rig.refused(lane, started.port, caller(5, instance: 9)))
            expected += ["unpaired", "revoked", "pinMismatch", "unpaired", "pinMismatch", "identityMismatch"]
        }
        // Pending: asked, and not yet approved.
        _ = try await LinkStandIn.request(worker: caller(2), port: started.port, credential: rig.worker, clock: rig.clock, timeout: patience)
        for lane in [LinkWire.control, LinkWire.bulk] { #expect(await rig.refused(lane, started.port, caller(2))) }
        #expect(rig.outcomes() == expected + ["pending", "pending"])
        // Nothing was read from any of them: no frame was judged and no card exists.
        #expect(rig.accepted().isEmpty && rig.registry.content().workers.isEmpty)
        #expect(rig.endpoint.events.allSatisfy { $0.messageKey.hasPrefix("pairing.reject.") })
        // The approved Worker is answered on `bulk` only beside its open `control`, which it always opens first.
        #expect(await rig.refused(LinkWire.bulk, started.port, caller(5)))
        #expect(rig.outcomes().last == "link.laneOrder" && rig.endpoint.events.last?.host == "a0000005" && rig.registry.content().workers.isEmpty)
        let lanes = try await rig.link(started.port, caller(5))
        await eventually("linked") { rig.card(caller(5))?.link == "linked" }
        #expect(lanes.control.controller == lanes.bulk.controller)
    }

    @Test func aRefusedCallerNamingALinkedWorkerDoesNotEndItsLink() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        let lanes = try await rig.link(started.port)
        // Another key claims to be the linked Worker. It is refused, and the endpoint forgets its pin for that name.
        #expect(await rig.refused(LinkWire.control, started.port, caller(), with: rig.rekeyed))
        #expect(rig.outcomes() == ["pinMismatch"])
        // The real Worker's next frame is still judged from its own lane, and counts.
        try await lanes.control.send(frame())
        await eventually("report after the impostor") { rig.card()?.power == "battery" }
        #expect(rig.outcomes() == ["pinMismatch", "noSession", "accepted"] && rig.card()?.link == "linked")
    }

    // MARK: Frames that are refused

    @Test func aReportNamingAnotherMachineChangesNoCard() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        let lanes = try await rig.link(started.port)
        await eventually("linked") { rig.card()?.link == "linked" }
        let before = rig.registry.content()
        try await lanes.control.send(frame(machine: caller(7).machine))
        try await lanes.control.send(heartbeat())
        await eventually("the frame after it") { rig.accepted().last == "heartbeat" }
        // The frame is a valid Worker frame, so the endpoint took it; the registry refused what it claims.
        #expect(rig.outcomes() == ["accepted", "report.sourceMismatch", "accepted"])
        #expect(rig.endpoint.events[1] == PairingEvent(host: "a0000001", outcome: "report.sourceMismatch", operation: nil, messageKey: "worker.reject.sourceMismatch"))
        #expect(rig.registry.content() == before && rig.card()?.state == "unknown" && rig.card(caller(7)) == nil)
        // The lane goes on: its own report is still its card.
        try await lanes.control.send(frame(sequence: 2))
        await eventually("own report") { rig.card()?.state == "setupBlocked" }
    }

    @Test func aReplayedRequestAndAControllerOnlyOperationAreRefusedAndTheLaneGoesOn() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        let lanes = try await rig.link(started.port)
        let once = frame(LinkReplay.report(externalPower: false), request: UUID(uuidString: "30000000-0000-4000-8000-000000000001")!)
        try await lanes.control.send(once)
        // The same request again, here carrying a different report: it is refused before it is read as one.
        try await lanes.control.send(frame(LinkReplay.report(externalPower: true), sequence: 2, request: once.requestID))
        // Operations only a controller may send.
        try await lanes.control.send(ControlFrame(requestID: UUID(), operation: .pause))
        try await lanes.control.send(ControlFrame(requestID: UUID(), operation: .requestSnapshot(source(caller()))))
        // Bytes that are a whole frame and not a Signalbox message.
        try await lanes.control.send(LinkWire.framed(Data("{\"version\":1}".utf8)))
        try await lanes.control.send(heartbeat())
        await eventually("the frame after them") { rig.accepted().last == "heartbeat" }
        #expect(rig.outcomes() == ["accepted", "replayed", "operation", "operation", "frame.malformed", "accepted"])
        let row = try #require(rig.card())
        #expect(row.power == "battery" && row.blockers == ["externalPowerRequired", "leaseUnavailable", "requirementsUnknown"] && row.link == "linked")

        // A frame larger than Core allows is refused from its header, before any of it is read, and the lanes close.
        try await lanes.control.send(Data([0, 0x41, 0, 1]))
        #expect(await lanes.control.closed(within: patience))
        #expect(await lanes.bulk.closed(within: patience))
        await eventually("link lost") { rig.card()?.link == "lost" }
        #expect(rig.outcomes().last == "frame.oversized" && rig.endpoint.events.last?.messageKey == "pairing.reject.oversized")
        #expect(rig.card()?.blockers == row.blockers)
    }

    // MARK: Heartbeats and snapshot requests

    @Test func aHeartbeatLeavesAtEachIntervalAndNothingElseIsSentBeforeAFirstReport() async throws {
        guard let rig = try Rig.make() else { return }
        #expect(LinkSessions.Limits() == .init(heartbeatSeconds: 10, silenceSeconds: 30))
        #expect(rig.ticker.interval == nil)
        let listener = rig.listener()
        let started = try await listener.start()
        // The interval the Worker's 30-second wait is answered at.
        await eventually("interval started") { rig.ticker.interval == 10 }
        try await rig.pair(started.port)
        let lanes = try await rig.link(started.port)
        await eventually("linked") { rig.card()?.link == "linked" }
        // One per interval, counted from one, and no snapshot request before the Worker has named its source.
        for sequence in UInt64(1)...3 {
            rig.ticker.fire()
            let next = try await lanes.control.frame(within: patience)
            #expect(next.operation == .heartbeat(sequence: sequence) && next.version == ProtocolVersion(major: 1, minor: 0))
        }
        // A Worker that dials again starts a new count.
        let again = try await rig.link(started.port)
        #expect(await lanes.control.closed(within: patience))
        rig.ticker.fire()
        #expect(try await again.control.frame(within: patience).operation == .heartbeat(sequence: 1))
        listener.stop()
        await eventually("interval stopped") { rig.ticker.cancelled }
    }

    @Test func theRealIntervalSendsHeartbeatsNoSoonerThanItsLength() async throws {
        guard let rig = try Rig.make(limits: .init(heartbeatSeconds: 0.2, silenceSeconds: 30), realTimer: true) else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        let begun = Date()
        let lanes = try await rig.link(started.port)
        let first = try await lanes.control.frame(within: patience), second = try await lanes.control.frame(within: patience), third = try await lanes.control.frame(within: patience)
        #expect(first.operation == .heartbeat(sequence: 1) && second.operation == .heartbeat(sequence: 2) && third.operation == .heartbeat(sequence: 3))
        // A timer is never early: the third heartbeat cannot come within one interval of the link. How late
        // it is depends on the Mac, so only that floor is checked.
        #expect(Date().timeIntervalSince(begun) >= 0.2)
    }

    @Test func aStoppedIntervalFiresNoMore() async throws {
        let ticker = TimerTicker()
        let count = Counter()
        let queue = DispatchQueue(label: "signalbox.test.ticker")
        ticker.start(every: 0.02, on: queue) { count.add() }
        await eventually("ticking") { count.value >= 2 }
        // Starting again replaces the interval; cancelling ends it.
        ticker.start(every: 0.02, on: queue) { count.add() }
        await eventually("still ticking") { count.value >= 4 }
        ticker.cancel()
        queue.sync {}
        let stopped = count.value
        try await Task.sleep(for: .milliseconds(150))
        #expect(count.value == stopped)
        ticker.cancel()
    }

    @Test func aWorkerThatDialsAgainIsAskedForAFullReportAndOneRequestIsOutAtATime() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        let first = try await rig.link(started.port)
        try await first.control.send(frame(LinkReplay.report(externalPower: false), sequence: 5))
        await eventually("first report") { rig.card()?.power == "battery" }
        #expect(!rig.registry.awaitsSnapshot(from: caller().machine))

        // The Worker dials again. Its new lanes replace the old, and it is asked at once, by the source it named.
        let lanes = try await rig.link(started.port)
        #expect(await first.control.closed(within: patience))
        #expect(await first.bulk.closed(within: patience))
        let asked = try await lanes.control.frame(within: patience)
        #expect(asked.operation == .requestSnapshot(source(caller())) && rig.registry.awaitsSnapshot(from: caller().machine))
        #expect(rig.card()?.link == "linked")
        // A reply that echoes some other request is not the answer and changes nothing.
        try await lanes.control.send(frame(LinkReplay.report(externalPower: true), sequence: 6, inReplyTo: UUID()))
        // Nor is a report older than the one held.
        try await lanes.control.send(frame(LinkReplay.report(externalPower: true), sequence: 4))
        try await lanes.control.send(heartbeat())
        await eventually("both refused") { rig.accepted().last == "heartbeat" }
        #expect(rig.outcomes().suffix(5) == ["accepted", "report.eventRejected", "accepted", "report.eventRejected", "accepted"])
        #expect(rig.card()?.power == "battery" && rig.registry.awaitsSnapshot(from: caller().machine))
        // The answer: a full report echoing the request.
        try await lanes.control.send(frame(LinkReplay.report(externalPower: true), sequence: 7, inReplyTo: asked.requestID))
        await eventually("the answer") { rig.card()?.power == "external" }
        #expect(!rig.registry.awaitsSnapshot(from: caller().machine))
        // While that request was out, the refused reports asked for nothing more: the next frame is the interval's heartbeat.
        rig.ticker.fire()
        #expect(try await lanes.control.frame(within: patience).operation == .heartbeat(sequence: 1))

        // With no request out, a report out of order is answered by asking for a full one, once.
        try await lanes.control.send(frame(LinkReplay.report(externalPower: false), sequence: 2))
        let healing = try await lanes.control.frame(within: patience)
        #expect(healing.operation == .requestSnapshot(source(caller())) && healing.requestID != asked.requestID)
        try await lanes.control.send(frame(LinkReplay.report(externalPower: false), sequence: 3))
        rig.ticker.fire()
        #expect(try await lanes.control.frame(within: patience).operation == .heartbeat(sequence: 2))
        try await lanes.control.send(frame(LinkReplay.report(externalPower: false), sequence: 8, inReplyTo: healing.requestID))
        await eventually("healed") { rig.card()?.power == "battery" }
        #expect(rig.card()?.state == "setupBlocked" && rig.card()?.link == "linked")
    }

    // MARK: Losing the link

    @Test func aDroppedLinkTurnsTheCardStaleThenUnavailableWithItsLastReportAndAge() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        let lanes = try await rig.link(started.port)
        rig.mono.set(seconds: 50)
        try await lanes.control.send(frame(LinkReplay.report(externalPower: true)))
        await eventually("report") { rig.card()?.power == "external" }
        // The Worker goes away. The card says so at once and still shows what it last reported.
        lanes.control.close(); lanes.bulk.close()
        await eventually("link lost") { rig.card()?.link == "lost" }
        let reasons = ["leaseUnavailable", "requirementsUnknown"]
        for (seconds, state, age) in [(50.0, "setupBlocked", 0), (79.9, "setupBlocked", 29), (80.0, "stale", 30), (109.9, "stale", 59),
                                      (110.0, "unavailable", 60), (4_000.0, "unavailable", 3_950)] {
            rig.mono.set(seconds: seconds)
            let row = try #require(rig.card())
            #expect(row.state == state && row.ageSeconds == age && row.link == "lost", Comment(rawValue: "\(seconds)"))
            #expect(row.blockers == reasons && row.power == "external" && !row.acceptsNewWork && row.capabilities != nil)
            #expect(row.lastKnownState == (state == "setupBlocked" ? nil : "setupBlocked"))
        }
        #expect(rig.registry.readiness(of: caller().machine).state == .unavailable)
        // The Worker comes back: linked again at once, and current again only when it reports.
        let again = try await rig.link(started.port)
        await eventually("linked again") { rig.card()?.link == "linked" }
        #expect(rig.card()?.state == "unavailable")
        let asked = try await again.control.frame(within: patience)
        try await again.control.send(frame(LinkReplay.report(externalPower: true), sequence: 2, inReplyTo: asked.requestID))
        await eventually("current again") { rig.card()?.state == "setupBlocked" }
        #expect(rig.card()?.ageSeconds == 0 && rig.card()?.lastKnownState == nil)
    }

    @Test func revokingClosesBothLanes() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        try await rig.pair(started.port, caller(2), with: rig.rekeyed)
        let one = try await rig.link(started.port), two = try await rig.link(started.port, caller(2), with: rig.rekeyed)
        try await one.control.send(frame())
        await eventually("report") { rig.card()?.power == "battery" }

        // Revoked by the owner: the next interval reads the store again and both lanes close.
        _ = try rig.endpoint.revoke(caller().machine).get()
        rig.ticker.fire()
        #expect(await one.control.closed(within: patience))
        #expect(await one.bulk.closed(within: patience))
        #expect(rig.card()?.link == "lost" && rig.card()?.blockers == ["externalPowerRequired", "leaseUnavailable", "requirementsUnknown"])
        #expect(rig.outcomes() == ["accepted", "revoked"])
        // The other Worker is untouched by it and got that interval's heartbeat.
        #expect(try await two.control.frame(within: patience).operation == .heartbeat(sequence: 1))
        #expect(rig.card(caller(2))?.link == "linked")
        // A revoked Worker gets no lane back.
        #expect(await rig.refused(LinkWire.control, started.port))

        // Revoked by another process, which changes the same records: this time the Worker's own next frame meets it.
        _ = try PairingEndpoint(store: rig.store, clock: rig.clock).revoke(caller(2).machine).get()
        try await two.control.send(frame(from: caller(2)))
        #expect(await two.control.closed(within: patience))
        #expect(await two.bulk.closed(within: patience))
        await eventually("second link lost") { rig.card(caller(2))?.link == "lost" }
        #expect(rig.outcomes().suffix(2) == ["revoked", "revoked"] && rig.card(caller(2))?.state == "unknown")
    }

    @Test func aWorkerHeardNothingFromForThirtySecondsIsLetGo() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        try await rig.pair(started.port)
        rig.mono.set(seconds: 10)
        let lanes = try await rig.link(started.port)
        try await lanes.control.send(frame())
        await eventually("report") { rig.card()?.power == "battery" }
        // Any whole frame is a sign of life, a refused one included.
        rig.mono.set(seconds: 30)
        try await lanes.control.send(ControlFrame(requestID: UUID(), operation: .drain))
        await eventually("refused frame") { rig.outcomes().last == "operation" }
        rig.mono.set(seconds: 59.9)
        rig.ticker.fire()
        #expect(try await lanes.control.frame(within: patience).operation == .heartbeat(sequence: 1))
        #expect(rig.card()?.link == "linked")
        // Thirty seconds of nothing: a Mac that went to sleep. Its lanes are closed here, not left reading linked.
        rig.mono.set(seconds: 60)
        rig.ticker.fire()
        #expect(await lanes.control.closed(within: patience))
        #expect(await lanes.bulk.closed(within: patience))
        // Its last report is 50 seconds old by now, and still shown.
        #expect(rig.card()?.link == "lost" && rig.card()?.state == "stale" && rig.card()?.lastKnownState == "setupBlocked" && rig.card()?.ageSeconds == 50)
        #expect(rig.endpoint.events.last == PairingEvent(host: "a0000001", outcome: "link.silent", operation: nil, messageKey: "link.refused.silent"))
    }

    @Test func theBulkLaneIsHeldIdleAndEitherLaneClosingEndsBoth() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        try await rig.pair(started.port)
        // No evidence offer is active. Unsolicited bytes end the link.
        let lanes = try await rig.link(started.port)
        try await lanes.bulk.send(Data([1, 2, 3]))
        #expect(await lanes.control.closed(within: patience))
        await eventually("link lost") { rig.card()?.link == "lost" }
        #expect(rig.endpoint.events.last == PairingEvent(host: "a0000001", outcome: "link.bulkNotServed", operation: nil, messageKey: "link.refused.bulkNotServed"))
        // A Worker closing `bulk` has closed its link.
        let again = try await rig.link(started.port)
        await eventually("linked again") { rig.card()?.link == "linked" }
        again.bulk.close()
        #expect(await again.control.closed(within: patience))
        await eventually("lost again") { rig.card()?.link == "lost" }
        #expect(rig.outcomes() == ["link.bulkNotServed"])
        // A second `bulk` beside one `control` replaces the first and leaves the link up.
        let third = try await rig.link(started.port)
        let spare = try await rig.lane(LinkWire.bulk, started.port)
        #expect(await third.bulk.closed(within: patience))
        try await third.control.send(frame())
        await eventually("still linked") { rig.card()?.power == "battery" && rig.card()?.link == "linked" }
        // Stopping the listener closes every lane.
        listener.stop()
        #expect(await third.control.closed(within: patience))
        #expect(await spare.closed(within: patience))
        await eventually("stopped") { rig.card()?.link == "lost" }
    }

    // MARK: The registry's part

    @Test func theRegistryKeepsALinkBesideAReportAndNeverReadsOneAsReadiness() throws {
        let clock = SteppedMonotonicClock()
        let registry = WorkerRegistry(clock: clock, requirements: nil)
        let worker = caller(), peer = PresentedWorker(machine: worker.machine, instanceID: worker.instanceID,
                                                      fingerprint: try PublicKeyFingerprint(sha256: String(repeating: "a", count: 64)))
        // A link closing for a Worker nobody has heard of makes no card. One opening does.
        registry.linked(worker.machine, false)
        #expect(registry.content().workers.isEmpty)
        #expect(registry.snapshotRequest(to: worker.machine, requestID: UUID()) == nil && !registry.awaitsSnapshot(from: worker.machine))
        registry.linked(worker.machine, true)
        #expect(registry.content().workers.map(\.link) == ["linked"] && registry.readiness(of: worker.machine).state == .unknown)
        // Linked, and still nothing to ask by: the Worker has not said what its source is.
        #expect(registry.snapshotRequest(to: worker.machine, requestID: UUID()) == nil)
        #expect(registry.receive(frame(), from: peer) == .recorded)
        let asked = UUID()
        #expect(registry.snapshotRequest(to: worker.machine, requestID: asked) == source(worker) && registry.awaitsSnapshot(from: worker.machine))
        // A report nobody asked for is welcome and is not the answer.
        #expect(registry.receive(frame(sequence: 2), from: peer) == .recorded && registry.awaitsSnapshot(from: worker.machine))
        #expect(registry.receive(frame(sequence: 3, inReplyTo: UUID()), from: peer) == .rejected(.eventRejected))
        #expect(registry.receive(frame(sequence: 4, inReplyTo: asked), from: peer) == .recorded && !registry.awaitsSnapshot(from: worker.machine))
        // A fixture's Worker, which no listener answered, claims no link and no word about requirements.
        let other = caller(2), fixture = PresentedWorker(machine: other.machine, instanceID: other.instanceID, fingerprint: peer.fingerprint)
        #expect(registry.receive(frame(from: other), from: fixture) == .recorded)
        let rows = registry.content().workers
        #expect(rows.map(\.link) == ["linked", nil] && rows.map(\.requirementsSent) == [false, nil] && rows[1].capabilities != nil)
        #expect(try !String(decoding: WorkerContent(workers: [rows[1]], capacity: registry.content().capacity).json(), as: UTF8.self).contains("link"))
        // A link with no source yet has not been sent its requirements.
        let environment = ArtifactEnvironment(sdk: "iphonesimulator", architecture: "arm64", xcodeVersion: "27.2", xcodeBuild: "18C99",
                                              runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifier: "iPhone-17", verifierVersion: "v")
        let holding = WorkerRegistry(clock: clock, requirements: ReadinessRequirements(identifier: UUID(), environment: environment,
                                                                                       workKind: .simulatorUnit, minimumStorageBytes: 1))
        holding.linked(worker.machine, true)
        #expect(holding.content().workers.first?.requirementsSent == false)
        // The registry is bounded: a link beyond its limit makes no card.
        let full = WorkerRegistry(clock: clock, requirements: nil)
        for n in 0..<WorkerRegistry.workerLimit { full.linked(caller(100 + n).machine, true) }
        full.linked(worker.machine, true)
        #expect(full.content().workers.count == WorkerRegistry.workerLimit && !full.content().workers.contains { $0.host == "a0000001" })
        for reason in [WorkerRejection.sourceMismatch, .eventRejected, .registryFull] {
            #expect(reason.event(host: "h") == PairingEvent(host: "h", outcome: reason.code, operation: nil, messageKey: reason.messageKey))
        }
        #expect(Set([WorkerRejection.sourceMismatch, .eventRejected, .registryFull].map(\.code)) == ["report.sourceMismatch", "report.eventRejected", "report.registryFull"])
    }

    // MARK: The replay

    @Test func aReportsLaneFailureKeepsTheFinalDialButTheCommandWithholdsIt() async throws {
        var calls = 0
        do {
            _ = try await LinkReplay.openReportLane(LinkWire.bulk, phase: .initial, port: 51949) {
                calls += 1
                throw LinkStandIn.Failure.refused("EADDRINUSE attempt \(calls)")
            }
            Issue.record("A refused lane opened")
        } catch let failure as LinkReplay.LaneFailure {
            #expect(calls == LinkStandIn.dialAttempts)
            #expect(failure == .init(phase: .initial, lane: LinkWire.bulk, port: 51949, attempts: calls,
                                     cause: .refused("EADDRINUSE attempt \(calls)")))
            #expect(LinkReplayCommand.refusal(failure) == .init(code: "standIn.notLinked", key: "link.error.standInLinked"))
        }

        let expected = LinkReplay.LaneFailure(phase: .reconnect, lane: LinkWire.control, port: 49319,
                                              attempts: 1, cause: .invalidReply)
        await #expect(throws: expected) {
            _ = try await LinkReplay.openReportLane(LinkWire.control, phase: .reconnect, port: 49319) {
                throw LinkStandIn.Failure.invalidReply
            }
        }
    }

    @Test func theReportsReplayTakesItsStandInFromARequestToACardThatReadsSetupBlocked() async throws {
        guard let rig = try Rig.make() else { return }
        let outcome = try await LinkReplay.runReports(manager: rig.manager, credentials: Credentials(identity: rig.controller),
                                                      clock: rig.clock, monotonic: rig.mono)
        let row = try #require(outcome.content.workers.first)
        #expect(outcome.content.workers.count == 1 && row.host == "5a1d0c0e" && row.state == "setupBlocked" && !row.acceptsNewWork)
        // The second report, sent when the controller asked for it: on external power, with the reasons a real one gives.
        #expect(row.blockers == ["leaseUnavailable", "requirementsUnknown"] && row.power == "external" && row.ageSeconds == 0)
        #expect(row.link == "linked" && row.requirementsSent == false && row.places == [.init(pool: "simulator", count: 1)])
        #expect(row.capabilities == .init(architecture: "arm64", operatingSystem: "27.2 (24C101)", xcode: "27.2 (18C99)"))
        #expect(outcome.content.link == LinkContent(source: "replay", port: outcome.report.port, startCounter: 5) && outcome.report.port > 0)
        let lanes = ["control", "bulk", "control", "bulk"]
        #expect(outcome.report.linked == LinkReplay.Linked(approved: true, lanes: lanes, oneController: true, reportsSent: 2, snapshotRequestsAnswered: 1,
                                                          card: "setupBlocked", reasons: ["leaseUnavailable", "requirementsUnknown"]))
        #expect(try outcome.report.worker == "5a1d0c0e" && outcome.report.startCounter == 5 && outcome.report.controllerFingerprint == fingerprint(rig.controller).sha256)
        // A real start of this controller, counted; the stand-in's approval lived in the replay's own memory and is gone.
        #expect(try rig.records.record?.startCounter == 5 && rig.store.load().isEmpty)
        // The card says it is a replay, and whose Worker this is.
        let card = CardContent.workers(outcome.content)
        #expect(card.detailKey == "link.replay.overview" && card.noteKey == "link.replay.reports.note" && card.footerKey == "link.replay.footer")
        #expect(WorkersPanel.noteKey(outcome.content) == "link.replay.reports.note")

        // The launch-argument request prints the stand-in's account, or the typed reason there is none.
        let ran = await LinkReplayCommand.runReports(manager: rig.manager, credentials: Credentials(identity: rig.controller), clock: rig.clock, monotonic: rig.mono)
        let printed = try JSONDecoder.pairing.decode(LinkReplay.Report.self, from: ran.report)
        #expect(ran.succeeded && ran.errorKey == nil && printed.linked?.card == "setupBlocked" && printed.startCounter == 6)
        #expect(ran.content?.workers.first?.state == "setupBlocked" && ran.content?.link?.startCounter == 6)
        let withheld = await LinkReplayCommand.runReports(manager: rig.manager, credentials: Credentials(identity: nil), clock: rig.clock, monotonic: rig.mono)
        #expect(!withheld.succeeded && withheld.content == nil && withheld.errorKey == "link.error.credentialUnavailable")
        #expect(String(decoding: withheld.report, as: UTF8.self).contains("\"credentialUnavailable\""))
        // The stand-in refusing the listener's certificate (here, by date) fails at the request, as in the shorter replay.
        let late = await LinkReplayCommand.runReports(manager: rig.manager, credentials: Credentials(identity: rig.controller),
                                                      clock: SteppedClock(Date(timeIntervalSince1970: 7_300_000_000)), monotonic: rig.mono)
        #expect(!late.succeeded && late.errorKey == "link.error.standIn" && String(decoding: late.report, as: UTF8.self).contains("\"standIn\""))
        // A later step that does not happen names itself.
        #expect(LinkReplayCommand.refusal(LinkStandIn.Failure.unanswered) == .init(code: "standIn", key: "link.error.standIn"))
        #expect(LinkReplayCommand.refusal(LinkListener.StartFailure.notListening) == .init(code: "notListening", key: "link.error.notListening"))
        for step in [LinkReplay.ReportsFailure.notApproved, .notLinked, .lanesDisagree, .notAsked, .notShown] {
            #expect(LinkReplayCommand.refusal(step) == .init(code: "standIn." + step.rawValue, key: "link.error.standInLinked"))
        }
        // The shorter replay is unchanged: its report has no account of a link, and prints none.
        let short = try await LinkReplay.run(manager: rig.manager, credentials: Credentials(identity: rig.controller), clock: rig.clock)
        #expect(try short.report.linked == nil && !String(decoding: JSONEncoder.pairing.encode(short.report), as: UTF8.self).contains("linked"))
    }

    @Test func theLauncherTakesTheReportsReplayOnLoopbackInMemoryOnly() throws {
        let reports = try PreviewOptions.parse(["--link-replay", "loopback-reports", "--capture", "/o.json", "--capture-format", "inspector-json"])
        #expect(reports.linkReplay && reports.linkReports && reports.captureFormat == .inspectorJSON)
        #expect(try !PreviewOptions.parse(["--link-replay", "loopback"]).linkReports && !PreviewOptions.parse([]).linkReports)
        // It approves its stand-in, so it never takes a records file; nor does it ride on another source.
        for extra in [["--pairing-store", "/tmp/p.json"], ["--fixture", "active"], ["--readiness-replay", "/s.json"], ["--service", "live"],
                      ["--pairing", "approve", "5a1d0c0e", "--code", "00000000", "--pairing-store", "/tmp/p.json"]] {
            #expect(throws: (any Error).self, Comment(rawValue: extra.joined(separator: " "))) {
                try PreviewOptions.parse(["--link-replay", "loopback-reports"] + extra)
            }
        }
        for value in ["reports", "loopback-live", "loopback-reports-4433"] {
            #expect(throws: (any Error).self, Comment(rawValue: value)) { try PreviewOptions.parse(["--link-replay", value]) }
        }
    }

    // MARK: Wording and capture

    private func rows() -> (linked: WorkerCardRow, lost: WorkerCardRow, fixture: WorkerCardRow) {
        let reasons = ["leaseUnavailable", "requirementsUnknown"]
        let machine = WorkerCardRow.Capabilities(architecture: "arm64", operatingSystem: "27.2 (24C101)", xcode: "27.2 (18C99)")
        let linked = WorkerCardRow(host: "5a1d0c0e", state: "setupBlocked", acceptsNewWork: false, blockers: reasons, lease: nil,
                                   requirementsMismatched: false, lastKnownState: nil, ageSeconds: 3, power: "external",
                                   places: [.init(pool: "simulator", count: 1)], capabilities: machine, link: "linked", requirementsSent: false)
        let lost = WorkerCardRow(host: "a0000001", state: "unavailable", acceptsNewWork: false, blockers: reasons, lease: nil,
                             requirementsMismatched: false, lastKnownState: "setupBlocked", ageSeconds: 75, power: "battery",
                                 places: linked.places, capabilities: machine, link: "lost", requirementsSent: false)
        let fixture = WorkerCardRow(host: "10000001", state: "setupBlocked", acceptsNewWork: false, blockers: reasons, lease: nil,
                                    requirementsMismatched: false, lastKnownState: nil, ageSeconds: 3, power: "external",
                                    places: linked.places, capabilities: machine)
        return (linked, lost, fixture)
    }

    @Test func linkedLinkLostAndRequirementsNotSentReadInEveryLanguage() throws {
        let (linked, lost, fixture) = rows()
        let card = WorkerCard(row: linked, language: "en")
        #expect(card.linkKey == "worker.link.linked" && card.requirementsKey == "worker.requirements.notSent")
        #expect(card.machine == "arm64 · macOS 27.2 (24C101) · Xcode 27.2 (18C99)")
        #expect(card.reasons == ["readiness.blocker.leaseUnavailable", "readiness.blocker.requirementsUnknown"])
        #expect(card.accessibilityText == "Setup blocked, 5a1d0c0e, Linked, Simulator place unavailable, Studio requirements unknown, "
                + "This Mac has not sent this Worker its requirements, so the Worker cannot be ready yet.")
        let gone = WorkerCard(row: lost, language: "en")
        #expect(gone.linkKey == "worker.link.lost" && gone.accessibilityText.hasPrefix("Unavailable, a0000001, Link lost, Simulator place unavailable"))
        // A fixture's Worker claims no link, and a linked one that was sent requirements is not told otherwise.
        let plain = WorkerCard(row: fixture, language: "en")
        #expect(plain.linkKey == nil && plain.requirementsKey == nil && plain.machine == nil)
        #expect(plain.accessibilityText == "Setup blocked, 10000001, Simulator place unavailable, Studio requirements unknown")
        var sent = linked; sent.requirementsSent = true
        #expect(WorkerCard(row: sent, language: "en").requirementsKey == nil)

        let keys = ["worker.link.linked", "worker.link.lost", "worker.requirements.notSent", "worker.state.unavailable",
                    "worker.reject.sourceMismatch", "worker.reject.eventRejected", "worker.reject.registryFull",
                    "link.refused.laneOrder", "link.refused.bulkNotServed", "link.refused.silent", "link.replay.reports.note", "link.error.standInLinked"]
        let both = WorkerContent(workers: [linked, lost], capacity: CapacityGrouping(studioPlaces: nil, rows: [linked, lost]),
                                 link: LinkContent(source: "replay", port: 52002, startCounter: 7))
        var renders: [Data] = []
        var wording: [String: Set<String>] = [:]
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key, Comment(rawValue: language + " " + key))
                wording[key, default: []].insert(value)
            }
            #expect(WorkerCard(row: linked, language: language).accessibilityText.contains(PreviewStrings.text("worker.link.linked", language: language)))
            #expect(WorkerCard(row: lost, language: language).accessibilityText.contains(PreviewStrings.text("worker.link.lost", language: language)))
            #expect(WorkerCard(row: linked, language: language).accessibilityText.hasSuffix(PreviewStrings.text("worker.requirements.notSent", language: language)))
            let png = try NativeCapture.png(CardContent.workers(both), language: language)
            #expect(png.count > 10_000)
            renders.append(png)
        }
        #expect(Set(renders).count == 5)
        // Each is a sentence of its own in each language, not the English carried over.
        for key in keys { #expect(wording[key]?.count == 5, Comment(rawValue: key)) }
        // Linked, link lost and a fixture's Worker are each a different picture.
        var states: Set<Data> = []
        for row in [linked, lost, fixture, sent] {
            states.insert(try NativeCapture.png(CardContent.workers(WorkerContent(workers: [row], capacity: CapacityGrouping(studioPlaces: nil, rows: [row])))))
        }
        states.insert(renders[0])
        #expect(states.count == 5)
    }

    @Test func aCaptureOfLinkedWorkersWritesTheCardOrTheJSONItIsBuiltFrom() throws {
        let (linked, lost, _) = rows()
        let content = WorkerContent(workers: [linked, lost], capacity: CapacityGrouping(studioPlaces: nil, rows: [linked, lost]),
                                    link: LinkContent(source: "replay", port: 52002, startCounter: 7))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("link-reports-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = directory.appendingPathComponent("workers.png"), json = directory.appendingPathComponent("workers.json")
        try NativeCapture.write(PreviewOptions.parse(["--link-replay", "loopback-reports", "--capture", png.path]), workers: content)
        try NativeCapture.write(PreviewOptions.parse(["--link-replay", "loopback-reports", "--capture", json.path, "--capture-format", "inspector-json"]),
                                workers: content)
        #expect(try Data(contentsOf: png).count > 10_000)
        let exported = try Data(contentsOf: json)
        #expect(try JSONDecoder.pairing.decode(WorkerContent.self, from: exported) == content)
        let text = String(decoding: exported, as: UTF8.self)
        for expected in ["\"linked\"", "\"lost\"", "\"replay\"", "\"unavailable\"", "\"requirementsSent\" : false", "\"27.2 (18C99)\"", "\"leaseUnavailable\""] {
            #expect(text.contains(expected), Comment(rawValue: expected))
        }
    }

    // MARK: A Worker's current assignment reaches the board (S-124)

    /// S-23's hosted link with S-10's dispatcher through the service's own injected endpoint: a paired Worker is ready with
    /// nothing assigned, then takes the run's carved share, waits, is admitted and returns evidence, and then its link drops.
    /// At each step the service snapshot carries exactly what the Worker's own link carries, and reading it sends nothing.
    @Test func aLinkedWorkersAssignmentReachesTheSnapshotOnlyWhileItsOwnLinkCarriesIt() async throws {
        guard let rig = try Rig.make() else { return }
        let fixture = try PilotFixture()
        defer { fixture.remove() }
        let scratch = try privateScratch("s124")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let worker = caller().machine, tree = fixture.candidate.candidateTree
        let ids = ["Tests/A/test()", "Tests/B/test()"].map { ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: $0) }
        let carve = ArtifactPartition(identifier: "unit-a", kind: .simulatorUnit, bundlePaths: ["Fixture.app"], testIdentifiers: ["Tests/A"])
        let product = try TransferFixture.write(into: scratch, partition: carve, candidate: tree)
        let caps = TransferFixture.capabilities, sender = ArtifactSender()
        let plan = try sender.prepare(product.product, request: product.request, capabilities: caps).get()
        let evidence = ArtifactRemoteEvidence(manifestDigest: plan.manifestDigest, relocationVerified: true)
        let package = try sender.package(product.product, request: product.request, capabilities: caps, evidence: evidence)
        let live = LiveLink(manager: rig.manager, credentials: Credentials(identity: rig.controller), store: rig.store,
                            clock: rig.clock, monotonic: rig.mono, preparedProduct: plan, port: 0, bind: .loopback, ticker: rig.ticker)
        let host = ControlServiceHost(observer: QuietStudio(), link: live, monotonic: rig.mono, optIn: fixture.source)
        let started = try #require(await live.start())
        defer { live.stop() }
        let client = try await host.attach().client
        try await rig.pair(started.port)
        let lanes = try await rig.link(started.port)
        defer { lanes.control.close(); lanes.bulk.close() }
        try await lanes.control.send(frame(LinkReplay.report(externalPower: true)))
        guard case .readinessContext(let context) = try await lanes.control.frame(within: patience).operation else { throw LinkStandIn.Failure.unanswered }
        let ask = try await lanes.control.frame(within: patience)
        let ready = ReadinessReport(requirements: context.requirements, capabilities: caps, runtimeInventoryComplete: true,
            externalPower: true, pressureNormal: true, awake: true, executionUserAvailable: true, lease: .available, advice: .ready)
        try await lanes.control.send(frame(ready, sequence: 2, inReplyTo: ask.requestID))
        await eventually("ready") { live.snapshot().workers.workers.first?.acceptsNewWork == true }
        func read() async throws -> LinkSnapshot { try #require(try await host.snapshot(client).link) }
        func row(_ link: LinkSnapshot) throws -> MachineRows.Row {
            try MachineRows.worker(#require(MachineTrack.workers(link.workers, pairing: link.pairing, assignments: link.assignments).first))
        }

        // Before: ready, reporting its place, and nothing assigned. The line is broken.
        let before = try await read()
        #expect(before.assignments == [] && before.workers.workers.first?.state == "ready")
        let idleRow = try row(before)
        #expect(idleRow.rail == [.unknown] && idleRow.state == "Ready" && idleRow.elapsed == nil)
        try board(before, "before")

        try fixture.store(.current(worker: worker.installationID,
            pilot: PilotAuthorization(repositoryKey: fixture.key, worker: worker.installationID, candidateTree: tree)))
        try FileManager.default.createDirectory(at: scratch.appendingPathComponent("evidence"), withIntermediateDirectories: false)
        let gate = GateDescription(run: RunIdentity(controller: started.controller, runID: UUID()), repositoryKey: fixture.key,
            candidateCommit: String(repeating: "b", count: 40), candidateTree: tree, plan: "Unit", configurations: ["Debug"],
            bundlePathsByName: ["Tests": "Fixture.app"], verifier: started.controller.machine,
            evidenceRoot: scratch.appendingPathComponent("evidence").resolvingSymlinksInPath())
        let source = SourceIdentity(machine: worker, localSourceID: "admission")
        let job = UnitJob(gate: gate, universe: ids, carve: carve, package: package,
            owner: QualifiedProcessIdentity(machine: worker, bootGeneration: generation, processID: 52, startNanoseconds: 10),
            resource: ResourceIdentity(machine: worker, poolKind: "simulator", localResourceID: UUID().uuidString),
            admissionSource: source, journal: AttemptJournal(store: MemoryJournalStore()))
        let approval = ControllerApproval.approved(ControllerPin(machine: started.controller.machine,
            instanceID: started.controller.instanceID, fingerprint: lanes.control.fingerprint))
        let peer = PresentedController(identity: lanes.control.controller, fingerprint: lanes.control.fingerprint)
        rig.mono.set(seconds: 5)
        let accepted = Task { try await host.dispatchUnit(job) }
        let presentation = try await lanes.control.frame(within: patience)
        let paired = try PairedAuthority(presentation: ControlFrameCodec.encode(presentation), approval: approval, peer: peer)
        var transfer = try ProductTransfer(request: ControlFrameCodec.encode(try await lanes.control.frame(within: patience)), paired: paired,
                                           worker: worker, approval: approval, peer: peer)
        while transfer.offset < transfer.offer.byteCount { try transfer.append(at: transfer.offset, bytes: try await lanes.bulk.chunk(within: patience)) }
        let ack = try transfer.acknowledgement(for: plan.manifestDigest, source: .received)
        try await lanes.control.send(ControlFrame(version: ProtocolVersion(minor: 4), requestID: UUID(), operation: .productAcknowledgement(ack)))
        let run = try await accepted.value
        let acquire = try await lanes.control.frame(within: patience)
        guard case .admissionRequest(let request) = acquire.operation else { throw LinkStandIn.Failure.unanswered }
        let ticket = UUID(), workerGeneration = UUID()
        func reply(_ incoming: ControlFrame, _ state: SignalboxCore.AdmissionState) async throws {
            guard case .admissionRequest(let asked) = incoming.operation else { throw LinkStandIn.Failure.unanswered }
            let response = AdmissionResponse(binding: asked.binding, inReplyTo: incoming.requestID, requestSequence: asked.sequence,
                action: asked.action.kind, source: source, generation: workerGeneration, sequence: asked.sequence, state: state,
                ticket: ticket, order: 7, position: state == .waiting ? 2 : nil)
            try await lanes.control.send(ControlFrame(version: ProtocolVersion(minor: 2), requestID: UUID(), operation: .admissionResponse(response)))
        }
        // The exact attempt: this Worker by host, this run, the carved partition and its first generation.
        func expected(_ phase: WorkerAssignment.Phase, age: Int?) -> WorkerAssignment {
            WorkerAssignment(host: name(caller()), run: gate.run.runID.uuidString.lowercased(), partition: "unit-a", generation: 1,
                             phase: phase.rawValue, project: fixture.key, kind: "simulatorUnit", ageSeconds: age)
        }
        #expect(request.binding.attempt == run.assignment.identity)

        // Waiting admission: the Worker queued the reservation. The age counts from Core's assignment, at 5 s.
        try await reply(acquire, .waiting)
        await eventually("waiting") { run.dispatcher.content().rows.first?.admissionTicket == ticket }
        rig.mono.set(seconds: 9)
        let waiting = try await read()
        #expect(waiting.assignments == [expected(.waitingAdmission, age: 4)])
        // Reading it again and again renewed, polled and sent nothing: the next interval's renewal is still the first.
        for _ in 0..<3 { _ = try await read(); _ = live.snapshot() }
        rig.ticker.fire()
        let poll = try await lanes.control.frame(within: patience)
        guard case .admissionRequest(let check) = poll.operation else { throw LinkStandIn.Failure.unanswered }
        #expect(check.action == .poll(ticket: ticket))
        #expect(try await lanes.control.frame(within: patience).operation == .renewAttempt(run.assignment.identity, sequence: 1))
        #expect(try await lanes.control.frame(within: patience).operation == .heartbeat(sequence: 1))

        // Granted: the Worker admitted it and the order went out. The line is solid with the project and the phase.
        try await reply(poll, .admitted)
        let order = try await lanes.control.frame(within: patience)
        guard case .unitOrder = order.operation else { throw LinkStandIn.Failure.unanswered }
        rig.mono.set(seconds: 17)
        let granted = try await read()
        #expect(granted.assignments == [expected(.granted, age: 12)])
        let grantedRow = try row(granted)
        #expect(grantedRow.rail == [.active] && grantedRow.state == "moon-cola · Unit tests" && grantedRow.elapsed == "12 s")
        #expect(grantedRow.spoken.contains("assigned 12 s ago"), Comment(rawValue: grantedRow.spoken))
        try board(granted, "admitted")
        try board(granted, "admitted", appearance: .light)

        // Returning evidence: the evidence offer is the first thing that says the attempt started. It never dates the tests.
        let receipt = ResultReceipt(attempt: run.assignment.identity, owner: job.owner, manifestDigest: plan.manifestDigest,
            candidateTree: tree, plan: "Unit", configuration: product.manifest.configuration, environment: product.manifest.environment,
            bundlePaths: carve.bundlePaths, tests: [ResultTest(identity: ids[0], outcome: .passed)])
        let raw = Data([1, 2, 3]), log = Data("log".utf8)
        let offer = EvidenceOffer(orderID: order.requestID, receipt: receipt,
            result: EvidenceStream(path: "remote/result.xcresult", byteCount: UInt64(raw.count), digest: ArtifactDigest(content: raw)),
            log: EvidenceStream(path: "remote/worker.log", byteCount: UInt64(log.count), digest: ArtifactDigest(content: log)))
        try await lanes.control.send(ControlFrame(version: ProtocolVersion(minor: 6), requestID: UUID(), operation: .evidenceOffer(offer)))
        guard case .evidenceAcknowledgement = try await lanes.control.frame(within: patience).operation else { throw LinkStandIn.Failure.unanswered }
        rig.mono.set(seconds: 20)
        #expect(try await read().assignments == [expected(.returningEvidence, age: 15)])
        try board(try await read(), "returning")

        // A link heard nothing from for its silence limit is not current: no assignment, before any interval lets it go.
        rig.mono.set(seconds: 51)
        #expect(try await read().assignments == [])

        // The link drops: Core ends the attempt disconnected, and nothing is assigned. A late result revives nothing.
        lanes.control.close()
        await eventually("link lost") { live.snapshot().workers.workers.first?.link == "lost" }
        await eventually("attempt ended") { run.dispatcher.content().rows.first?.stage == "disconnected" }
        let lost = try await read()
        #expect(lost.assignments == [] && run.dispatcher.activity(of: run.assignment) == nil)
        #expect({ if case .failure = run.dispatcher.collect(receipt) { true } else { false } }())
        #expect(try await read().assignments == [] && run.dispatcher.activity(of: run.assignment) == nil)
        let lostRow = try row(lost)
        #expect(lostRow.rail == [.unknown] && lostRow.elapsed == nil)
        try board(lost, "disconnected")
        await host.endUnit(run)
    }
}

private struct QuietStudio: StudioObserving { func observe() async -> StudioState { .notObserved } }
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
/// The board as the service snapshot with this link draws it, over the partial pools fixture, attached for review (S-124).
@MainActor private func board(_ link: LinkSnapshot, _ name: String, appearance: CaptureAppearance = .dark) throws {
    let pools = ResourceRowsContent(try PoolReport.decode(Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/pools-partial.json"))),
                                    failure: nil, ageSeconds: nil)
    let snapshot = ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved, link: link,
                                   resources: ResourceReading(resources: pools, queues: .notObserved))
    let png = try NativeCapture.png(CardContent.service(.connected(snapshot)).showing(.overview), appearance: appearance)
    #expect(png.count > 10_000)
    Attachment.record(Attachment(png, named: "s124-hosted-\(name)-\(appearance.rawValue).png"))
}

// MARK: - The owner's readiness route (S-114)

/// A directory under the temporary root with every link resolved and only this user's access, as the owner makes one.
private func privateScratch(_ name: String) throws -> URL {
    let parent = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
    defer { free(parent) }
    let url = URL(fileURLWithPath: String(cString: parent)).appendingPathComponent("sbx-s114-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return url
}
/// What the Studio verifier leaves for one export: the sealed package as `prepared-v1`, its reference beside it.
private func verifierExport(in base: URL, label: String = "A", fullGateProof: Bool = false) throws -> (directory: URL, digest: ArtifactDigest) {
    let written = try TransferFixture.write(into: base.appendingPathComponent("build-" + label), extraFiles: ["identity": Data(label.utf8)])
    // The route takes a product path in Foundation's canonical form, which drops the temporary root's `/private`.
    let export = base.resolvingSymlinksInPath().appendingPathComponent("export-" + label)
    try FileManager.default.createDirectory(at: export, withIntermediateDirectories: false)
    try FileManager.default.moveItem(at: written.product.root, to: export.appendingPathComponent(ReadinessProduct.packageDirectory))
    func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) }
    let reference: [String: Any] = ["version": 1, "api": PilotVerifierRun.referenceAPI, "fullGateProof": fullGateProof,
                                    "manifestDigest": try object(written.product.manifestDigest),
                                    "provenanceDigest": try object(written.product.provenanceDigest), "manifest": try object(written.manifest)]
    try JSONSerialization.data(withJSONObject: reference).write(to: export.appendingPathComponent(ReadinessProduct.referenceFile))
    return (export, written.product.manifestDigest)
}
private func ask(_ owner: URL, _ worker: MachineIdentity, product: URL, deadline: Int64 = Int64(start.timeIntervalSince1970) + 600) throws {
    let request = ReadinessRequest(api: ReadinessRequest.api, worker: worker.installationID, product: product.path, deadline: deadline)
    try OwnerOnlyFiles.write(JSONEncoder().encode(request), to: owner, ReadinessRequest.filename)
}
/// A report as the real Worker composes one: without requirements it says requirementsUnknown itself, and an
/// unobserved lease is `leaseUnavailable` with the lease unknown.
private func workerReport(_ requirements: ReadinessRequirements?, lease: LeasePresentation = .available,
                          capabilities: WorkerCapabilities = TransferFixture.capabilities) -> ReadinessReport {
    var blockers: [ReadinessBlocker] = requirements == nil ? [.requirementsUnknown] : []
    if lease == .occupied { blockers += [.capacityOccupied, .leaseUnavailable] }
    if lease == .unknown { blockers += [.leaseUnavailable] }
    return ReadinessReport(requirements: requirements, capabilities: capabilities, runtimeInventoryComplete: true, externalPower: true,
                           pressureNormal: true, awake: true, executionUserAvailable: true, lease: lease,
                           advice: blockers.isEmpty ? .ready : .blocked, blockers: blockers)
}
/// The route's link over a registry alone, so a test decides exactly which frames the Worker's side delivers.
private final class RegistryLink: ReadinessLink, @unchecked Sendable {
    let registry: WorkerRegistry
    var currentController: ControllerIdentity?
    init(_ registry: WorkerRegistry, listening: Bool = true) {
        self.registry = registry
        currentController = listening ? ControllerIdentity(machine: MachineIdentity(installationID: UUID()), instanceID: UUID(), epoch: 1) : nil
    }
    func readiness(of machine: MachineIdentity) -> (state: WorkerEligibility, capabilities: WorkerCapabilities?) { registry.readiness(of: machine) }
    func setPreparedProduct(_ product: ProductPlan?) { registry.setPreparedProduct(product) }
    func isPrepared(_ digest: ArtifactDigest) -> Bool { registry.prepared(digest) }
    func answer(of machine: MachineIdentity) -> WorkerRegistry.Answer { registry.answer(of: machine) }
}

@Suite(.serialized) @MainActor struct ReadinessRouteTests {
    /// One linked Worker that has reported without requirements, an owner directory and one export.
    private struct Desk {
        let clock = SteppedClock(start)
        let mono = SteppedMonotonicClock()
        let registry: WorkerRegistry
        let link: RegistryLink
        let base: URL, owner: URL, export: URL
        let digest: ArtifactDigest
        let worker = caller()
        let peer: PresentedWorker
        /// Off until a test wants a deadline to pass; then each pass of the runner moves the owner's clock a second.
        let expiring = Expiring()
        init(listening: Bool = true, capabilities: WorkerCapabilities = TransferFixture.capabilities, report: Bool = true) throws {
            registry = WorkerRegistry(clock: mono, requirements: nil)
            link = RegistryLink(registry, listening: listening)
            base = try privateScratch("route")
            owner = base.appendingPathComponent("readiness")
            try FileManager.default.createDirectory(at: owner, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            (export, digest) = try verifierExport(in: base)
            peer = PresentedWorker(machine: worker.machine, instanceID: worker.instanceID,
                                   fingerprint: try PublicKeyFingerprint(sha256: String(repeating: "a", count: 64)))
            registry.linked(worker.machine, true)
            if report { #expect(registry.receive(frame(workerReport(nil, capabilities: capabilities)), from: peer) == .recorded) }
        }
        /// Once `expiring` is on, each pass moves the owner's clock a second, so a deadline arrives without waiting for it.
        func runner() -> ReadinessRunner {
            let clock = clock, expiring = expiring
            return ReadinessRunner(live: link, directory: owner, clock: clock, pause: {
                try? await Task.sleep(for: .milliseconds(5))
                if expiring.on { clock.set(clock.now().addingTimeInterval(1)) }
            })
        }
        /// What the listener does once a product is set: the context goes out and a full report is asked for.
        func challenge() -> (ReadinessRequirements, UUID)? {
            guard let context = registry.takeContext(for: worker.machine), let required = context.requirements else { return nil }
            let id = UUID()
            _ = registry.snapshotRequest(to: worker.machine, requestID: id)
            return (required, id)
        }
        func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: owner.path).sorted() }
    }

    @Test func aBusyPlaceAnswersAndStaysOccupied() async throws {
        let desk = try Desk(); defer { try? TransferFixture.remove(desk.base) }
        try ask(desk.owner, desk.worker.machine, product: desk.export)
        let pass = Task { await desk.runner().poll() }
        await eventually("product set") { desk.registry.answer(of: desk.worker.machine).requirement != nil }
        let (required, id) = try #require(desk.challenge())
        #expect(desk.registry.receive(frame(workerReport(required, lease: .occupied), sequence: 2, inReplyTo: id), from: desk.peer) == .recorded)
        let outcome = try #require(await pass.value)
        #expect(outcome.state == .cleared && outcome.requirement == required.identifier.uuidString.lowercased())
        #expect(outcome.after?.state == "busy" && outcome.after?.lease == "occupied" && outcome.after?.acceptsNewWork == false)
        #expect(outcome.after?.blockers.contains("requirementsUnknown") == false && outcome.before?.blockers == ["requirementsUnknown"])
        #expect(try desk.files() == [ReadinessRequest.filename, ReadinessOutcome.filename])
    }

    @Test func anEarlierProductsReplyAndAnEarlierRequestDoNotAnswerIt() async throws {
        let desk = try Desk(); defer { try? TransferFixture.remove(desk.base) }
        // A product the Worker was asked about before: its requirement and request are both earlier.
        let earlier = try verifierExport(in: desk.base, label: "B")
        try ask(desk.owner, desk.worker.machine, product: earlier.directory)
        let first = Task { await desk.runner().poll() }
        await eventually("earlier product set") { desk.registry.answer(of: desk.worker.machine).requirement != nil }
        let (old, oldID) = try #require(desk.challenge())
        #expect(desk.registry.receive(frame(workerReport(old), sequence: 2, inReplyTo: oldID), from: desk.peer) == .recorded)
        #expect(try #require(await first.value).state == .cleared)

        try ask(desk.owner, desk.worker.machine, product: desk.export, deadline: Int64(desk.clock.now().timeIntervalSince1970) + 30)
        let pass = Task { await desk.runner().poll() }
        await eventually("current product set") { desk.registry.answer(of: desk.worker.machine).requirement != old.identifier }
        let (required, id) = try #require(desk.challenge())
        // The earlier product's requirement echoed to this request, and a reply to the earlier request: both refused.
        #expect(desk.registry.receive(frame(workerReport(old), sequence: 3, inReplyTo: id), from: desk.peer) == .rejected(.eventRejected))
        #expect(desk.registry.receive(frame(workerReport(required), sequence: 4, inReplyTo: oldID), from: desk.peer) == .rejected(.eventRejected))
        desk.expiring.on = true
        let outcome = try #require(await pass.value)
        #expect(outcome.state == .unanswered && outcome.requirement == required.identifier.uuidString.lowercased())
        #expect(outcome.after?.acceptsNewWork == false && outcome.manifest == desk.digest.sha256)
        // The same request is answered once; a second pass changes nothing.
        #expect(await desk.runner().poll() == nil)
    }

    @Test func aStaleReportOrAnUnobservedLeaseDoesNotClearIt() async throws {
        let desk = try Desk(); defer { try? TransferFixture.remove(desk.base) }
        try ask(desk.owner, desk.worker.machine, product: desk.export)
        let pass = Task { await desk.runner().poll() }
        await eventually("product set") { desk.registry.answer(of: desk.worker.machine).requirement != nil }
        var (required, id) = try #require(desk.challenge())
        #expect(desk.registry.receive(frame(workerReport(required, lease: .unknown), sequence: 2, inReplyTo: id), from: desk.peer) == .recorded)
        let unobserved = try #require(await pass.value)
        #expect(unobserved.state == .notCleared && unobserved.after?.state == "busy" && unobserved.after?.lease == "unknown")

        // Asked again: a current reply clears it, and the same reply thirty seconds later is stale and does not.
        desk.registry.linked(desk.worker.machine, true)
        (required, id) = try #require(desk.challenge())
        #expect(desk.registry.receive(frame(workerReport(required), sequence: 3, inReplyTo: id), from: desk.peer) == .recorded)
        #expect(ReadinessOutcome.classify(desk.registry.answer(of: desk.worker.machine)) == .cleared)
        desk.mono.set(seconds: 31)
        let stale = desk.registry.answer(of: desk.worker.machine)
        #expect(stale.answered && stale.card?.state == "stale" && ReadinessOutcome.classify(stale) == .notCleared)
        // A setup state, and no answer at all, never clear.
        #expect(ReadinessOutcome.classify(.init(requirement: nil, answered: false, card: stale.card)) == .unanswered)
        var blocked = try #require(stale.card)
        blocked = WorkerCardRow(host: blocked.host, state: "setupBlocked", acceptsNewWork: false, blockers: ["environmentMismatch"], lease: nil,
                                requirementsMismatched: false, lastKnownState: nil, ageSeconds: 0, power: "external", places: [])
        #expect(ReadinessOutcome.classify(.init(requirement: required.identifier, answered: true, card: blocked)) == .notCleared)
    }

    @Test func nothingIsSetWithoutAnOwnersRequestOrForAProductTheWorkerCannotRun() async throws {
        // No directory, no request: nothing is read, set or written.
        let none = try Desk(); defer { try? TransferFixture.remove(none.base) }
        #expect(await ReadinessRunner(live: none.link, directory: none.base.appendingPathComponent("absent")).poll() == nil)
        #expect(await none.runner().poll() == nil && none.registry.answer(of: none.worker.machine).requirement == nil)
        // A request another user could change is refused before anything is read.
        try ask(none.owner, none.worker.machine, product: none.export)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: none.owner.appendingPathComponent(ReadinessRequest.filename).path)
        #expect(await none.runner().poll()?.reason == .requestUnreadable)

        func refusal(_ desk: Desk, product: URL? = nil, deadline: Int64 = Int64(start.timeIntervalSince1970) + 3) async throws -> ReadinessOutcome {
            try ask(desk.owner, desk.worker.machine, product: product ?? desk.export, deadline: deadline)
            let outcome = try #require(await desk.runner().poll())
            #expect(outcome.state == .refused && desk.registry.answer(of: desk.worker.machine).requirement == nil)
            return outcome
        }
        // A Worker on another Xcode build: the sender refuses the product and no requirement is set.
        var other = TransferFixture.capabilities
        other = WorkerCapabilities(architecture: other.architecture, operatingSystemVersion: other.operatingSystemVersion,
            operatingSystemBuild: other.operatingSystemBuild, xcodeVersion: other.xcodeVersion, xcodeBuild: "18C100", simulators: other.simulators,
            verifierVersion: other.verifierVersion, protocolVersion: other.protocolVersion, availableStorageBytes: other.availableStorageBytes,
            capacities: other.capacities, allowedWorkKinds: other.allowedWorkKinds)
        let mismatched = try Desk(capabilities: other); defer { try? TransferFixture.remove(mismatched.base) }
        let refused = try await refusal(mismatched)
        #expect(refused.reason == .productRefused && refused.refusal != nil && refused.before?.blockers == ["requirementsUnknown"])
        // A whole-gate proof, a missing reference, a link that is not listening, an expired request, a Worker never heard from.
        let proof = try Desk(); defer { try? TransferFixture.remove(proof.base) }
        #expect(try await refusal(proof, product: verifierExport(in: proof.base, label: "P", fullGateProof: true).directory).reason == .productMismatch)
        #expect(try await refusal(proof, product: proof.base.resolvingSymlinksInPath()).reason == .productUnreadable)
        #expect(try await refusal(proof, product: URL(fileURLWithPath: "/tmp/../etc")).reason == .requestInvalid)
        #expect(try await refusal(proof, deadline: Int64(start.timeIntervalSince1970)).reason == .expired)
        let silent = try Desk(listening: false); defer { try? TransferFixture.remove(silent.base) }
        #expect(try await refusal(silent).reason == .linkNotListening)
        let unheard = try Desk(report: false); defer { try? TransferFixture.remove(unheard.base) }
        unheard.expiring.on = true
        #expect(try await refusal(unheard).reason == .workerNotLinked)
        // Every refusal left only the request and its result: no grant, permission or product was written.
        for desk in [mismatched, proof, silent, unheard] { #expect(try desk.files() == [ReadinessRequest.filename, ReadinessOutcome.filename]) }
    }

    @Test func aProductReplacedWhileWaitingEndsTheRequestUnanswered() async throws {
        let desk = try Desk(); defer { try? TransferFixture.remove(desk.base) }
        try ask(desk.owner, desk.worker.machine, product: desk.export)
        let pass = Task { await desk.runner().poll() }
        await eventually("product set") { desk.registry.answer(of: desk.worker.machine).requirement != nil }
        desk.registry.setPreparedProduct(nil)
        #expect(try #require(await pass.value).reason == .superseded)
    }

    /// The live listener end to end (Done-when): the owner's request reaches the paired Worker as its requirement and
    /// a request for a full report, the Worker's current answer clears requirementsUnknown, and nothing else is sent.
    @Test func aCompatibleProductClearsRequirementsUnknownOverTheLiveLinkAndSendsNoProduct() async throws {
        guard let rig = try Rig.make() else { return }
        let base = try privateScratch("live"); defer { try? TransferFixture.remove(base) }
        let owner = base.appendingPathComponent("readiness")
        try FileManager.default.createDirectory(at: owner, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let export = try verifierExport(in: base)
        let live = LiveLink(manager: rig.manager, credentials: Credentials(identity: rig.controller), store: rig.store,
                            clock: rig.clock, monotonic: rig.mono, port: 0, bind: .loopback, ticker: rig.ticker)
        let started = await live.start()
        defer { live.stop() }
        let port = try #require(started?.port)
        try await rig.pair(port)
        let lanes = try await rig.link(port)
        let worker = caller().machine
        try await lanes.control.send(frame(workerReport(nil)))
        await eventually("first report") { live.answer(of: worker).card?.blockers == ["requirementsUnknown"] }
        #expect(live.snapshot().workers.workers.first?.requirementsSent == false)

        try ask(owner, worker, product: export.directory)
        let runner = ReadinessRunner(live: live, directory: owner, clock: rig.clock, pause: { try? await Task.sleep(for: .milliseconds(20)) })
        let pass = Task { await runner.poll() }
        // The interval is this test's own, so its first tick fires only once the product is set and the requirement
        // goes out ahead of the heartbeat by construction (B-21). A wait that fails stops here, before a tick it
        // would misread as the frame order.
        guard await eventually("product set", { live.isPrepared(export.digest) }) else { return }
        rig.ticker.fire()
        let context = try await lanes.control.frame(within: patience)
        guard case .readinessContext(let sent) = context.operation, let required = sent.requirements else {
            Issue.record("expected the requirement first, got \(context.operation)"); return
        }
        #expect(required.environment == TransferFixture.environment && required.workKind == .simulatorUnit)
        let request = try await lanes.control.frame(within: patience)
        #expect(request.operation == .requestSnapshot(source(caller())))
        #expect(try await lanes.control.frame(within: patience).operation == .heartbeat(sequence: 1))
        try await lanes.control.send(frame(workerReport(required), sequence: 2, inReplyTo: request.requestID))
        let outcome = try #require(await pass.value)
        #expect(outcome.state == .cleared && outcome.manifest == export.digest.sha256)
        #expect(outcome.requirement == required.identifier.uuidString.lowercased())
        #expect(outcome.before?.state == "setupBlocked" && outcome.before?.blockers == ["requirementsUnknown"] && outcome.before?.requirementsSent == false)
        #expect(outcome.after?.state == "ready" && outcome.after?.blockers == [] && outcome.after?.requirementsSent == true)
        // The next interval carries a heartbeat only: no product, no order, no second request.
        rig.ticker.fire()
        #expect(try await lanes.control.frame(within: patience).operation == .heartbeat(sequence: 2))
        #expect(try FileManager.default.contentsOfDirectory(atPath: owner.path).sorted() == [ReadinessRequest.filename, ReadinessOutcome.filename])
        #expect(await runner.poll() == nil)
    }
}

private final class Expiring: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var on: Bool {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func add() { lock.lock(); count += 1; lock.unlock() }
}
