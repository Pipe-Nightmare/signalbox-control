import AppKit
import CryptoKit
import Foundation
import Network
import Security
import SignalboxCore
import Testing
@testable import SignalboxControl

// MARK: - Helpers

// Every listener here binds this Mac's loopback address on a port the system picks. The three
// identities are throwaway fixtures that exist only in the test bundle (`Tests/Fixtures/link-test-*.p12`,
// password `fixture-only`): they are imported into this process's memory, never into a Keychain,
// and their private keys are public knowledge. Never pair a real Mac with one. No test builds
// `LinkIdentityManager.system()` or `SystemLinkKeychain`.

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private final class BundleAnchor {}

/// The key's fingerprint, worked out here and not by the code under test.
private func fingerprint(_ identity: SecIdentity) throws -> String {
    var certificate: SecCertificate?
    #expect(SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess)
    let leaf = try #require(certificate)
    let key = try #require(SecCertificateCopyKey(leaf))
    let bytes = try #require(SecKeyCopyExternalRepresentation(key, nil) as Data?)
    return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}
private func der(_ identity: SecIdentity) throws -> Data {
    var certificate: SecCertificate?
    #expect(SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess)
    return SecCertificateCopyData(try #require(certificate)) as Data
}
/// The code, worked out here from the bytes on the wire and the two keys seen.
private func expectedCode(_ workerNonce: Data, _ controllerNonce: Data, _ workerFingerprint: String, _ controllerFingerprint: String) -> String {
    SHA256.hash(data: workerNonce + controllerNonce + Data(workerFingerprint.utf8) + Data(controllerFingerprint.utf8))
        .prefix(4).map { String(format: "%02X", $0) }.joined()
}
private func caller(_ n: Int = 1, instance: Int = 1) -> WorkerIntroduction.Worker {
    WorkerIntroduction.Worker(machine: MachineIdentity(installationID: UUID(uuidString: String(format: "A0000%03d-0000-4000-8000-000000000001", n))!),
                              instanceID: UUID(uuidString: String(format: "B0000%03d-0000-4000-8000-000000000001", instance))!)
}
/// The records with each request set aside: what a Worker is pinned to, whatever code its screen shows now.
private func pins(_ records: [PairingRecord]) -> [PairingRecord] { records.map { var record = $0; record.request = nil; return record } }
private func name(_ worker: WorkerIntroduction.Worker) -> String { String(worker.machine.installationID.uuidString.lowercased().prefix(8)) }

/// A Keychain double that holds one public certificate and can do nothing else.
private final class StoredCertificate: LinkKeychain, @unchecked Sendable {
    var certificate: Data?
    init(_ certificate: Data?) { self.certificate = certificate }
    func certificate(label: String) throws -> Data? { certificate }
    func publicKey(label: String) throws -> Data? { nil }
    func createKey(label: String) throws -> Data { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
    func sign(_ message: Data, label: String) throws -> Data { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
    func addCertificate(_ certificate: Data, label: String) throws { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
}
private final class MemoryRecords: LinkIdentityRecordStore, @unchecked Sendable {
    var record: LinkIdentityRecord?
    var failingSave = false
    private(set) var saves = 0
    func load() throws -> LinkIdentityRecord? { record }
    func save(_ record: LinkIdentityRecord) throws {
        if failingSave { throw CocoaError(.fileWriteUnknown) }
        self.record = record; saves += 1
    }
}
/// An identity handed over as a reference; `nil` is "no such pair" and `refusing` a Keychain that will not say.
private struct Credentials: LinkCredentialSource, @unchecked Sendable {
    var identity: SecIdentity?
    var refusing = false
    func identity(label: String) throws -> SecIdentity? {
        if refusing { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
        return identity
    }
}
private struct UnreadableStore: PairingStore {
    func load() throws -> [PairingRecord] { throw CocoaError(.fileReadCorruptFile) }
    func save(_ records: [PairingRecord]) throws {}
}

/// A throwaway identity from the test bundle, imported into this process's memory and nowhere else.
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

/// One controller with its identity record, an endpoint over a memory store, and two Worker keys.
@MainActor private struct Rig {
    static let installation = UUID(uuidString: "C0000001-0000-4000-8000-000000000001")!
    static let instance = UUID(uuidString: "C0000001-0000-4000-8000-000000000002")!
    let clock: SteppedClock
    let store: MemoryPairingStore
    let endpoint: PairingEndpoint
    let records = MemoryRecords()
    let keychain: StoredCertificate
    let controller: SecIdentity, worker: SecIdentity, rekeyed: SecIdentity
    var manager: LinkIdentityManager { LinkIdentityManager(keychain: keychain, records: records) }

    /// nil where the system cannot import an identity into memory only (before macOS 15).
    static func make(store: MemoryPairingStore = MemoryPairingStore(), policy: PairingPolicy = .standard) throws -> Rig? {
        guard #available(macOS 15.0, *) else { return nil }
        let controller = try bundled("controller")
        let rig = Rig(store: store, controller: controller, worker: try bundled("worker"), rekeyed: try bundled("worker-rekeyed"),
                      certificate: try der(controller), policy: policy)
        rig.records.record = LinkIdentityRecord(installationID: installation, instanceID: instance, startCounter: 4)
        return rig
    }
    private init(store: MemoryPairingStore, controller: SecIdentity, worker: SecIdentity, rekeyed: SecIdentity, certificate: Data, policy: PairingPolicy) {
        let clock = SteppedClock(start)
        self.clock = clock; self.store = store; self.controller = controller; self.worker = worker; self.rekeyed = rekeyed
        endpoint = PairingEndpoint(store: store, clock: clock, policy: policy)
        keychain = StoredCertificate(certificate)
    }
    func listener(_ endpoint: PairingEndpoint? = nil, credentials: Credentials? = nil, clock: (any PresentationClock)? = nil,
                  port: UInt16 = 0, limits: LinkListener.Limits = .init()) -> LinkListener {
        LinkListener(manager: manager, credentials: credentials ?? Credentials(identity: controller), endpoint: endpoint ?? self.endpoint,
                     clock: clock ?? self.clock, port: port, limits: limits)
    }
    /// One pairing request from `worker` with `credential`; nil when the listener closed instead of answering.
    func ask(_ port: UInt16, _ worker: WorkerIntroduction.Worker = caller(), with credential: SecIdentity? = nil) async -> LinkStandIn.Proposal? {
        try? await LinkStandIn.request(worker: worker, port: port, credential: credential ?? self.worker, clock: clock)
    }
    /// True when a working lane was answered for `worker`.
    func opens(_ port: UInt16, lane: String, _ worker: WorkerIntroduction.Worker = caller()) async -> Bool {
        guard let opened = try? await LinkStandIn.Lane.open(lane, worker: worker, port: port, credential: self.worker, clock: clock) else { return false }
        opened.close()
        return true
    }
    /// Sends raw bytes as a caller with a good certificate; true when the listener closed without a reply.
    func unanswered(_ port: UInt16, _ bytes: Data) async -> Bool {
        (try? await LinkStandIn.send(bytes, port: port, credential: worker, clock: clock))?.reply == nil
    }
    func outcomes() -> [String] { endpoint.events.map(\.outcome) }
}

private func introduction(_ edit: (inout [String: Any]) -> Void) throws -> Data {
    var object: [String: Any] = ["version": 1, "lane": "enrollment", "commitment": Data(repeating: 5, count: 32).base64EncodedString(),
                                 "worker": ["instanceID": caller().instanceID.uuidString, "machine": ["installationID": caller().machine.installationID.uuidString]]]
    edit(&object)
    return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

/// A caller the product never ships: one with no certificate, or one that offers TLS 1.2 at most.
private func dial(_ port: UInt16, identity: SecIdentity?, onlyTLS12: Bool) async {
    let queue = DispatchQueue(label: "signalbox.test.link.caller")
    let tls = NWProtocolTLS.Options()
    if onlyTLS12 {
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
    }
    if let identity, let local = sec_identity_create(identity) { sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local) }
    // This caller's own trust is not under test: it takes whatever the listener presents.
    sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in complete(true) }, queue)
    let connection = NWConnection(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: tls, tcp: .init()))
    defer { connection.cancel() }
    _ = try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
        let once = LinkOnce(continuation)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in once.finish(.success(true)) }
            case .failed, .waiting, .cancelled: once.finish(.success(false))
            default: break
            }
        }
        queue.asyncAfter(deadline: .now() + 5) { once.finish(.success(false)) }
        connection.start(queue: queue)
    }
}

/// A handshake the listener refuses is reported on its own queue, a moment after the caller sees it.
@MainActor private func eventually(_ what: String, _ condition: () -> Bool) async {
    let deadline = Date().addingTimeInterval(5)
    while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    #expect(condition(), Comment(rawValue: what))
}

@Suite(.serialized) @MainActor struct LinkListenerTests {
    // MARK: A pairing request

    @Test func aPairingRequestIsAnsweredAndShownWithTheCodeTheWorkerDerives() async throws {
        guard let rig = try Rig.make() else { return }
        // This test speaks each message from the main actor, which other suites' rendering can hold for seconds
        // on a loaded Mac, so the caller gets a minute; no deadline is under test here.
        let listener = rig.listener(limits: .init(introductionSeconds: 60, connections: 16))
        let started = try await listener.start()
        defer { listener.stop() }
        let controllerKey = try fingerprint(rig.controller), workerKey = try fingerprint(rig.worker)
        #expect(started.port != 0 && started.fingerprint.sha256 == controllerKey)

        // The four messages by hand, as a Worker sends them. A nonce whose base64 is all slashes: the
        // Worker's encoder escapes each one, and a reader must not mind.
        let nonce = Data(repeating: 0xFF, count: 32)
        let commitment = Data(SHA256.hash(data: nonce))
        let conversation = try await LinkStandIn.Conversation.open(port: started.port, credential: rig.worker, clock: rig.clock, timeout: 60)
        defer { conversation.close() }
        #expect(conversation.controller.sha256 == controllerKey)
        let reveal = try LinkStandIn.reveal(nonce)
        #expect(String(decoding: reveal, as: UTF8.self).contains("\\/"))
        let first = try #require(await conversation.say(try LinkStandIn.introduction(commitment: commitment, worker: caller())))
        // Second: exactly the four agreed keys, the Worker's commitment echoed, and no nonce of either side yet.
        let keys = try #require(JSONSerialization.jsonObject(with: first) as? [String: Any]).keys
        #expect(Set(keys) == ["version", "controller", "workerCommitment", "controllerCommitment"])
        let committed = try JSONDecoder().decode(ControllerCommitment.self, from: first)
        // The Worker holds each reply to what it would re-encode to, as values: key order is not agreed.
        let received = try #require(JSONSerialization.jsonObject(with: first) as? NSDictionary)
        let reencoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(committed)) as? NSDictionary)
        #expect(received == reencoded)
        #expect(committed.version == 1 && committed.workerCommitment == commitment && committed.controllerCommitment.count == 32)
        #expect(committed.controller == ControllerIdentity(machine: MachineIdentity(installationID: Rig.installation), instanceID: Rig.instance, epoch: 5))
        #expect(committed.controller == started.controller)
        // Nothing is recorded until the Worker has revealed the nonce it committed to.
        #expect(rig.endpoint.content().workers.isEmpty)
        let second = try #require(await conversation.say(reveal))
        #expect(Set(try #require(JSONSerialization.jsonObject(with: second) as? [String: Any]).keys) == ["controllerNonce"])
        let controllerNonce = try JSONDecoder().decode(ControllerReveal.self, from: second).controllerNonce
        // Fourth: the controller's nonce is the one it committed to before it saw the Worker's.
        #expect(controllerNonce.count == 32 && Data(SHA256.hash(data: controllerNonce)) == committed.controllerCommitment)

        let code = expectedCode(nonce, controllerNonce, workerKey, controllerKey)
        let content = rig.endpoint.content()
        let row = try #require(content.workers.first)
        #expect(content.workers.count == 1 && content.events.isEmpty)
        #expect(row.host == "a0000001" && row.state == "pending" && row.code == code && row.codeLapsesInSeconds == 120)
        #expect(row.fingerprint == String(workerKey.prefix(12)) && row.codeAttemptsLeft == 3)
        // It grants nothing: the Worker is recorded, unapproved, with the key it presented and its request beside it.
        #expect(try pins(rig.store.load()) == [PairingRecord(machine: caller().machine, instanceID: caller().instanceID,
                                                              fingerprint: try PublicKeyFingerprint(sha256: workerKey), state: .pending)])
        #expect(try rig.store.load().first?.request == PairingRequest(code: code, lapsesAt: start.addingTimeInterval(120)))
        let peer = PresentedWorker(machine: caller().machine, instanceID: caller().instanceID, fingerprint: try PublicKeyFingerprint(sha256: workerKey))
        #expect(rig.endpoint.establish(peer) == .pendingApproval)

        // The whole exchange again, as a Worker does it: the code it derives is the one in the row, and the nonce is fresh.
        let proposal = try #require(await rig.ask(started.port))
        let again = try #require(rig.endpoint.content().workers.first)
        #expect(proposal.code == again.code && proposal.code != code && proposal.fingerprint.sha256 == controllerKey)
        #expect(proposal.controller == started.controller)
    }

    @Test func theCodeIsEightUpperCaseHexCharactersOfTheAgreedDigest() throws {
        let worker = Data(repeating: 1, count: 32), controller = Data(repeating: 2, count: 32)
        let workerKey = try PublicKeyFingerprint(sha256: String(repeating: "ab", count: 32))
        let key = try PublicKeyFingerprint(sha256: String(repeating: "cd", count: 32))
        let code = LinkCode.derive(workerNonce: worker, controllerNonce: controller, worker: workerKey, controller: key)
        #expect(code == expectedCode(worker, controller, workerKey.sha256, key.sha256))
        // The same vector is pinned in signalbox-worker's PairingTests: both Macs must show these eight characters.
        #expect(code == "3313A4FE")
        #expect(LinkCode.commitment(worker).base64EncodedString() == "cs1uhCLEB/ttCYaQ8RMLfe1+wvf14dML2dUh8BU2N5M=")
        #expect(code.count == 8 && code.allSatisfy { "0123456789ABCDEF".contains($0) })
        // Each of the four inputs is in the digest, in that order: both nonces and both keys.
        let other = try PublicKeyFingerprint(sha256: String(repeating: "ef", count: 32))
        #expect(Set([code, LinkCode.derive(workerNonce: controller, controllerNonce: worker, worker: workerKey, controller: key),
                     LinkCode.derive(workerNonce: worker, controllerNonce: Data(repeating: 3, count: 32), worker: workerKey, controller: key),
                     LinkCode.derive(workerNonce: worker, controllerNonce: controller, worker: other, controller: key),
                     LinkCode.derive(workerNonce: worker, controllerNonce: controller, worker: workerKey, controller: other),
                     LinkCode.derive(workerNonce: worker, controllerNonce: controller, worker: key, controller: workerKey)]).count == 6)
        #expect(LinkWire.nonce().count == 32 && LinkWire.nonce() != LinkWire.nonce())
        #expect(LinkWire.framed(Data([7, 8])) == Data([0, 0, 0, 2, 7, 8]) && LinkWire.count(header: Data([0, 0, 0x10, 0x01])) == 4097)
    }

    // MARK: Refusals

    @Test func aCallerWithoutACertificateOrWithOldTLSIsRefusedByNameAndLeavesNoRow() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        await dial(started.port, identity: nil, onlyTLS12: false)
        await eventually("no certificate") { rig.outcomes() == ["link.noCertificate"] }
        await dial(started.port, identity: rig.worker, onlyTLS12: true)
        await eventually("TLS 1.2") { rig.outcomes() == ["link.noCertificate", "link.tlsVersion"] }
        let content = rig.endpoint.content()
        #expect(content.workers.isEmpty && content.events.allSatisfy { $0.host.isEmpty && $0.operation == nil })
        #expect(content.events.map(\.messageKey) == ["link.refused.noCertificate", "link.refused.tlsVersion"])
        #expect(try rig.store.load().isEmpty)
        // What the system reports for a handshake maps to one typed reason each, and anything else to the general one.
        #expect(LinkRefusal(handshake: .tls(errSSLCertificateRequired)) == .noCertificate)
        #expect(LinkRefusal(handshake: .tls(errSSLPeerProtocolVersion)) == .tlsVersion)
        #expect(LinkRefusal(handshake: .tls(errSSLBadCert)) == .certificate)
        #expect(LinkRefusal(handshake: .tls(errSSLClosedAbort)) == .handshake && LinkRefusal(handshake: .posix(.ECONNRESET)) == .handshake)
    }

    @Test func aDamagedIntroductionIsRefusedByNameAndLeavesNoRow() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        let cases: [(String, Data)] = [
            ("link.version", LinkWire.framed(try introduction { $0["version"] = 2 })),
            ("link.unknownLane", LinkWire.framed(try introduction { $0["lane"] = "shell" })),
            ("link.unnamedWorker", LinkWire.framed(try introduction { $0["worker"] = nil })),
            ("link.oversized", LinkWire.framed(try introduction { $0["padding"] = String(repeating: "x", count: 4096) })),
            // A header alone is enough to refuse: nothing it announces is read.
            ("link.oversized", Data([0, 0, 0x10, 0x01])),
            ("link.malformed", LinkWire.framed(try introduction { $0["command"] = "rm -rf /" })),
            ("link.malformed", LinkWire.framed(try introduction { $0["commitment"] = Data(repeating: 5, count: 31).base64EncodedString() })),
            // A Worker from before B-11 sends its nonce on a pairing request: refused, so no mismatched code is ever shown.
            ("link.malformed", LinkWire.framed(try introduction { $0["commitment"] = nil; $0["nonce"] = Data(repeating: 5, count: 32).base64EncodedString() })),
            ("link.malformed", LinkWire.framed(Data("not json".utf8))),
            ("link.malformed", Data([0, 0, 0, 0])),
        ]
        for (index, (expected, bytes)) in cases.enumerated() {
            #expect(await rig.unanswered(started.port, bytes), Comment(rawValue: expected))
            #expect(rig.outcomes().count == index + 1 && rig.outcomes().last == expected, Comment(rawValue: "\(index) \(expected)"))
        }
        let content = rig.endpoint.content()
        #expect(content.workers.isEmpty && content.events.allSatisfy { $0.host.isEmpty })
        #expect(try rig.store.load().isEmpty)
        // Nothing a caller sent is copied into what is shown or exported.
        #expect(!String(decoding: try content.json(), as: UTF8.self).contains("rm -rf"))
    }

    @Test func anIntroductionIsReadStrictlyAndItsVersionIsJudgedFirst() throws {
        func read(_ edit: (inout [String: Any]) -> Void) throws -> Result<WorkerIntroduction, LinkRefusal> { LinkWire.introduction(try introduction(edit)) }
        let good = try read { _ in }.get()
        #expect(good == WorkerIntroduction(enrollment: Data(repeating: 5, count: 32), worker: caller()))
        func working(_ lane: String) -> (inout [String: Any]) -> Void {
            { $0["lane"] = lane; $0["commitment"] = nil; $0["nonce"] = Data(repeating: 6, count: 32).base64EncodedString() }
        }
        for lane in ["control", "bulk"] {
            #expect(try read(working(lane)).get() == WorkerIntroduction(lane: lane, nonce: Data(repeating: 6, count: 32), worker: caller()))
        }
        func refusal(_ edit: (inout [String: Any]) -> Void) throws -> LinkRefusal? {
            if case .failure(let reason) = try read(edit) { return reason }
            return nil
        }
        // A later version may look nothing like this one; it is still named as its version.
        #expect(try refusal { $0 = ["version": 2, "anything": [1, 2, 3]] } == .version)
        #expect(try refusal { $0["version"] = 0 } == .version)
        #expect(try refusal { $0["version"] = "1" } == .malformed)
        #expect(try refusal { $0["version"] = true } == .malformed)
        #expect(try refusal { $0["version"] = nil } == .malformed)
        #expect(try refusal { $0["lane"] = nil } == .malformed)
        #expect(try refusal { $0["lane"] = 7 } == .malformed)
        #expect(try refusal { $0["lane"] = "Enrollment" } == .unknownLane)
        #expect(try refusal { $0["worker"] = "a0000001" } == .unnamedWorker)
        #expect(try refusal { $0["worker"] = ["instanceID": "not-a-uuid", "machine": ["installationID": caller().machine.installationID.uuidString]] } == .unnamedWorker)
        #expect(try refusal { $0["worker"] = ["instanceID": caller().instanceID.uuidString] } == .unnamedWorker)
        // A pairing request carries a 32-byte commitment and no nonce; a working lane the reverse.
        #expect(try refusal { $0["commitment"] = nil } == .malformed)
        #expect(try refusal { $0["commitment"] = "not base64!" } == .malformed)
        #expect(try refusal { $0["commitment"] = Data(repeating: 5, count: 33).base64EncodedString() } == .malformed)
        #expect(try refusal { $0["nonce"] = Data(repeating: 6, count: 32).base64EncodedString() } == .malformed)
        #expect(try refusal { $0["commitment"] = NSNull() } == .malformed)
        #expect(try refusal { working("control")(&$0); $0["nonce"] = nil } == .malformed)
        #expect(try refusal { working("control")(&$0); $0["nonce"] = Data(repeating: 6, count: 31).base64EncodedString() } == .malformed)
        #expect(try refusal { working("bulk")(&$0); $0["commitment"] = Data(repeating: 5, count: 32).base64EncodedString() } == .malformed)
        // An extra key anywhere, or an identifier not in the agreed spelling, is damage and not a variant.
        #expect(try refusal { $0["worker"] = ["instanceID": caller().instanceID.uuidString, "name": "studio",
                                              "machine": ["installationID": caller().machine.installationID.uuidString]] } == .malformed)
        #expect(try refusal { $0["worker"] = ["instanceID": caller().instanceID.uuidString.lowercased(),
                                              "machine": ["installationID": caller().machine.installationID.uuidString]] } == .malformed)
        #expect(LinkWire.introduction(Data("[1]".utf8)) == .failure(.malformed))
        #expect(LinkWire.introduction(Data()) == .failure(.malformed))
    }

    @Test func theWorkingLanesAreRefusedForEveryPeerAndEachStartIsCounted() async throws {
        guard let rig = try Rig.make() else { return }
        let first = rig.listener()
        let started = try await first.start()
        #expect(started.controller.epoch == 5 && rig.records.record?.startCounter == 5)
        // Unknown, then waiting, then approved: no state earns an answer on a working lane.
        #expect(await !rig.opens(started.port, lane: "control") && rig.endpoint.content().workers.isEmpty)
        let waiting = try #require(await rig.ask(started.port))
        for lane in ["control", "bulk"] { #expect(await !rig.opens(started.port, lane: lane)) }
        _ = try rig.endpoint.approve(caller().machine, code: waiting.code).get()
        let approved = try rig.store.load()
        for lane in ["control", "bulk"] { #expect(await !rig.opens(started.port, lane: lane)) }
        #expect(rig.outcomes() == Array(repeating: "link.laneNotServed", count: 5))
        #expect(rig.endpoint.events.allSatisfy { $0.host == "a0000001" && $0.messageKey == "link.refused.laneNotServed" })
        // Refusing a lane changes nothing: the record is as it was, and the code that approved it is used up.
        #expect(try rig.store.load() == approved && approved.map(\.state) == [.approved] && rig.endpoint.content().workers.first?.code == nil)
        first.stop()

        // The same controller started again presents a higher count, saved before any reply carries it.
        let second = rig.listener()
        let restarted = try await second.start()
        defer { second.stop() }
        #expect(restarted.controller.epoch == 6 && rig.records.record?.startCounter == 6)
        let proposal = try #require(await rig.ask(restarted.port))
        #expect(proposal.controller.epoch == 6 && proposal.controller.epoch > waiting.controller.epoch)
        #expect(proposal.controller.instanceID == waiting.controller.instanceID && proposal.controller.machine == waiting.controller.machine)
    }

    // MARK: Repeat, approved, changed and revoked callers

    @Test func aRepeatRequestReplacesAPendingRecordAndAnApprovedWorkerKeepsItsRecord() async throws {
        guard let rig = try Rig.make() else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        let workerKey = try PublicKeyFingerprint(sha256: try fingerprint(rig.worker))
        let rekeyedKey = try PublicKeyFingerprint(sha256: try fingerprint(rig.rekeyed))

        // Unapproved, so nothing is pinned yet: the same Mac asking again, even with another key, replaces its request.
        let first = try #require(await rig.ask(started.port))
        #expect(try rig.store.load().map(\.fingerprint) == [workerKey])
        let second = try #require(await rig.ask(started.port, caller(1, instance: 2), with: rig.rekeyed))
        let pending = try rig.store.load()
        #expect(pending.count == 1 && pending[0].fingerprint == rekeyedKey && pending[0].instanceID == caller(1, instance: 2).instanceID && pending[0].state == .pending)
        #expect(rig.endpoint.content().workers.map(\.code) == [second.code] && second.code != first.code)

        // Approved: asking again with the pinned key and instance shows a new code and leaves the record alone.
        _ = try rig.endpoint.approve(caller().machine, code: second.code).get()
        let approved = try rig.store.load()
        #expect(approved.map(\.state) == [.approved] && approved.map(\.request) == [nil])
        let third = try #require(await rig.ask(started.port, caller(1, instance: 2), with: rig.rekeyed))
        var row = try #require(rig.endpoint.content().workers.first)
        #expect(try pins(rig.store.load()) == approved && row.state == "approved" && row.code == third.code && third.code != second.code)
        #expect(row.codeLapsesInSeconds == 120 && rig.endpoint.events.isEmpty)

        // A changed key, or a changed instance, is refused and shown; the pin and the open code stay.
        #expect(await rig.ask(started.port, caller(1, instance: 2), with: rig.worker) == nil)
        #expect(await rig.ask(started.port, caller(1, instance: 1), with: rig.rekeyed) == nil)
        #expect(rig.outcomes() == ["pinMismatch", "identityMismatch"] && rig.endpoint.events.allSatisfy { $0.host == "a0000001" })
        row = try #require(rig.endpoint.content().workers.first)
        #expect(try pins(rig.store.load()) == approved && row.state == "approved" && row.code == third.code)

        // Revoked: refused and shown, with no code left on its row.
        _ = try rig.endpoint.revoke(caller().machine).get()
        let revoked = try rig.store.load()
        #expect(await rig.ask(started.port, caller(1, instance: 2), with: rig.rekeyed) == nil)
        row = try #require(rig.endpoint.content().workers.first)
        #expect(rig.outcomes().last == "revoked" && rig.endpoint.events.last?.messageKey == "pairing.reject.revoked")
        #expect(try rig.store.load() == revoked && row.state == "revoked" && row.code == nil && row.codeLapsesInSeconds == nil)
    }

    @Test func aPendingRequestLapsesByTheClockAndAFullSetRefusesTheNextCaller() throws {
        func peer(_ n: Int) throws -> PresentedWorker {
            PresentedWorker(machine: caller(n).machine, instanceID: caller(n).instanceID, fingerprint: try PublicKeyFingerprint(sha256: String(format: "%064x", n)))
        }
        let clock = SteppedClock(start), store = MemoryPairingStore()
        let endpoint = PairingEndpoint(store: store, clock: clock, policy: PairingPolicy(pendingRequests: 2))
        let request = try endpoint.enroll(try peer(1), code: "0A1B2C3D").get()
        #expect(request == PairingRequest(code: "0A1B2C3D", lapsesAt: start.addingTimeInterval(120)))
        clock.set(start.addingTimeInterval(119))
        var row = try #require(endpoint.content().workers.first)
        #expect(row.state == "pending" && row.code == "0A1B2C3D" && row.codeLapsesInSeconds == 1)
        clock.set(start.addingTimeInterval(120))
        row = try #require(endpoint.content().workers.first)
        #expect(row.state == "lapsed" && row.code == nil && row.codeLapsesInSeconds == nil)
        // Lapsed is still unapproved: the record grants nothing and waits for the Worker to ask again.
        #expect(endpoint.establish(try peer(1)) == .pendingApproval)
        #expect(try store.load().map(\.state) == [.pending])
        _ = try endpoint.enroll(try peer(1), code: "11112222").get()
        row = try #require(endpoint.content().workers.first)
        #expect(row.state == "pending" && row.code == "11112222" && row.codeLapsesInSeconds == 120)

        // Two open requests are the limit here: a third caller is refused while both can still be approved.
        _ = try endpoint.enroll(try peer(2), code: "33334444").get()
        #expect(endpoint.enroll(try peer(3), code: "55556666") == .failure(.requestsFull))
        #expect(endpoint.events.last == PairingEvent(host: "a0000003", outcome: "requestsFull", operation: nil, messageKey: "pairing.reject.requestsFull"))
        #expect(Set(try store.load().map(\.machine)) == [caller(1).machine, caller(2).machine])
        // An approved Worker takes no place, and is never the one that makes room.
        _ = try endpoint.approve(caller(1).machine, code: "11112222").get()
        _ = try endpoint.enroll(try peer(3), code: "55556666").get()
        #expect(endpoint.enroll(try peer(4), code: "77778888") == .failure(.requestsFull))
        // Once the open ones lapse they give way to the next caller; the approved record stays.
        clock.set(start.addingTimeInterval(120 + 121))
        _ = try endpoint.enroll(try peer(4), code: "77778888").get()
        #expect(Set(try store.load().map(\.machine)) == [caller(1).machine, caller(4).machine])
        #expect(endpoint.content().workers.map(\.state) == ["approved", "pending"])
        // A record made the older way, with no request behind it, is stale by definition and gives way too.
        try endpoint.requestApproval(try peer(5))
        #expect(endpoint.content().workers.map(\.state) == ["approved", "pending", "pending"])
        _ = try endpoint.enroll(try peer(6), code: "9999AAAA").get()
        #expect(Set(try store.load().map(\.machine)) == [caller(1).machine, caller(4).machine, caller(6).machine])
    }

    @Test func aStoreThatCannotBeReadOrWrittenAnswersNobody() async throws {
        guard let rig = try Rig.make(store: MemoryPairingStore(failing: true)) else { return }
        let listener = rig.listener()
        let started = try await listener.start()
        defer { listener.stop() }
        #expect(await rig.ask(started.port) == nil)
        #expect(rig.outcomes() == ["notRecorded"] && rig.endpoint.content().workers.isEmpty)
        let unreadable = PairingEndpoint(store: UnreadableStore(), clock: rig.clock)
        let key = try PublicKeyFingerprint(sha256: try fingerprint(rig.worker))
        #expect(unreadable.enroll(PresentedWorker(machine: caller().machine, instanceID: caller().instanceID, fingerprint: key), code: "0A1B2C3D") == .failure(.notRecorded))
        #expect(unreadable.content().storeUnreadable && unreadable.content().workers.isEmpty)
        // A stale request whose replacement cannot be saved is refused too, and the old record is kept.
        let store = FlakyStore()
        let endpoint = PairingEndpoint(store: store, clock: rig.clock)
        let peer = PresentedWorker(machine: caller().machine, instanceID: caller().instanceID, fingerprint: key)
        _ = try endpoint.enroll(peer, code: "0A1B2C3D").get()
        store.failing = true
        let other = PresentedWorker(machine: caller().machine, instanceID: caller(1, instance: 2).instanceID, fingerprint: key)
        #expect(endpoint.enroll(other, code: "11112222") == .failure(.notRecorded))
        #expect(endpoint.content().workers.first?.code == "0A1B2C3D" && store.saved.map(\.instanceID) == [caller().instanceID])
        for reason in [PairingRejection.requestsFull, .notRecorded] { #expect(reason.messageKey == "pairing.reject." + reason.code) }
    }

    // MARK: Starting

    @Test func noPortOpensWithoutThisMacsIdentityAndItsOwnKey() async throws {
        guard let rig = try Rig.make() else { return }
        func failure(_ listener: LinkListener) async -> LinkListener.StartFailure? {
            do { _ = try await listener.start(); listener.stop(); return nil } catch { return error as? LinkListener.StartFailure }
        }
        // The stored pair missing, withheld, or not the identity this Mac reports: no port, and the start is not counted.
        #expect(await failure(rig.listener(credentials: Credentials(identity: nil))) == .credentialUnavailable)
        #expect(await failure(rig.listener(credentials: Credentials(identity: rig.controller, refusing: true))) == .credentialUnavailable)
        #expect(await failure(rig.listener(credentials: Credentials(identity: rig.worker))) == .credentialMismatch)
        #expect(rig.records.saves == 0 && rig.records.record?.startCounter == 4)
        // A start that cannot be counted is not made.
        rig.records.failingSave = true
        #expect(await failure(rig.listener()) == .notCounted(.recordNotWritten))
        rig.records.failingSave = false
        // A port already taken is a named state, not a crash; the first listener carries on.
        let first = rig.listener()
        let started = try await first.start()
        defer { first.stop() }
        #expect(await failure(rig.listener(port: started.port)) == .notListening)
        #expect(await rig.ask(started.port) != nil)
        // No identity at all is the setup state the identity itself reports.
        rig.keychain.certificate = nil
        #expect(await failure(rig.listener()) == .identityNotReady(.incomplete))
        rig.records.record = nil
        #expect(await failure(rig.listener()) == .identityNotReady(.notCreated))
        let all: [LinkListener.StartFailure] = [.identityNotReady(.notCreated), .credentialUnavailable, .credentialMismatch, .notCounted(.notReady), .notListening]
        #expect(Set(all.map(\.code)).count == all.count && all.allSatisfy { $0.messageKey == "link.error." + $0.code })
    }

    @Test func theListenerBindsLoopbackOnlyAndOnlyWithTLS() throws {
        guard let rig = try Rig.make() else { return }
        let local = try #require(sec_identity_create(rig.controller))
        let tls = LinkListener.tls(local: local, queue: .main) { _ in false }
        let fixed = LinkListener.parameters(tls: tls, port: 4433), free = LinkListener.parameters(tls: tls, port: 0)
        #expect(fixed.requiredLocalEndpoint == .hostPort(host: .ipv4(.loopback), port: 4433))
        #expect(free.requiredLocalEndpoint == .hostPort(host: .ipv4(.loopback), port: .any))
        for parameters in [fixed, free] {
            #expect(parameters.defaultProtocolStack.applicationProtocols.first is NWProtocolTLS.Options)
            #expect(parameters.defaultProtocolStack.applicationProtocols.count == 1)
        }
    }

    @Test func aSilentCallerIsClosedAndTooManyCallersAreTurnedAway() async throws {
        guard let rig = try Rig.make() else { return }
        let patient = rig.listener(limits: .init(introductionSeconds: 0.4, connections: 16))
        var started = try await patient.start()
        // Connected with a good certificate, then nothing: closed at the limit, by name.
        #expect(await rig.unanswered(started.port, Data([0, 0])))
        #expect(rig.outcomes() == ["link.timedOut"])
        patient.stop()
        // A caller that announces more than it sends, then goes away.
        let waiting = rig.listener(limits: .init(introductionSeconds: 30, connections: 16))
        started = try await waiting.start()
        let partial = Data([0, 0, 0, 100]) + Data(repeating: 0x20, count: 10)
        #expect((try? await LinkStandIn.send(partial, port: started.port, credential: rig.worker, clock: rig.clock, timeout: 0.4)) == nil)
        await eventually("gone mid-introduction") { rig.outcomes() == ["link.timedOut", "link.malformed"] }
        waiting.stop()
        // No room: turned away unheard, whoever it is.
        let full = rig.listener(limits: .init(introductionSeconds: 10, connections: 0))
        started = try await full.start()
        defer { full.stop() }
        #expect(await rig.ask(started.port) == nil)
        await eventually("busy") { rig.outcomes() == ["link.timedOut", "link.malformed", "link.busy"] }
        #expect(rig.endpoint.content().workers.isEmpty && rig.endpoint.events.allSatisfy { $0.host.isEmpty })
    }

    // MARK: Certificates

    @Test func aCertificateIsJudgedAsItsOwnAnchorAtTheClocksTimeAndFingerprintedByItsKey() async throws {
        guard let rig = try Rig.make() else { return }
        var certificate: SecCertificate?
        #expect(SecIdentityCopyCertificate(rig.worker, &certificate) == errSecSuccess)
        let leaf = try #require(certificate)
        #expect(LinkPeer.fingerprint(leaf, at: start)?.sha256 == (try fingerprint(rig.worker)))
        // Outside its dates it is no certificate at all, whatever key it carries.
        #expect(LinkPeer.fingerprint(leaf, at: Date(timeIntervalSince1970: 0)) == nil)
        #expect(LinkPeer.fingerprint(leaf, at: Date(timeIntervalSince1970: 7_300_000_000)) == nil)
        // S-19's own certificate shape passes the same check.
        let key = P256.Signing.PrivateKey()
        let tbs = try #require(LinkCertificate.tbs(publicKey: key.publicKey.x963Representation, commonName: "test"))
        let made = try #require(SecCertificateCreateWithData(nil, LinkCertificate.certificate(tbs: tbs, signature: try key.signature(for: tbs).derRepresentation) as CFData))
        #expect(LinkPeer.fingerprint(made, at: start) == LinkCertificate.fingerprint(publicKey: key.publicKey.x963Representation))

        // Over the wire: a listener whose clock is past the caller's dates refuses the handshake by name.
        let late = SteppedClock(Date(timeIntervalSince1970: 7_300_000_000))
        let listener = rig.listener(clock: late)
        let started = try await listener.start()
        defer { listener.stop() }
        #expect(await rig.ask(started.port) == nil)
        await eventually("certificate") { rig.outcomes() == ["link.certificate"] }
        #expect(rig.endpoint.content().workers.isEmpty)
        // A stand-in that expects another controller key never speaks.
        let wrong = try PublicKeyFingerprint(sha256: try fingerprint(rig.rekeyed))
        await #expect(throws: LinkStandIn.Failure.notConnected) {
            _ = try await LinkStandIn.request(worker: caller(), port: started.port, credential: rig.worker, pin: wrong, clock: rig.clock)
        }
        #expect(rig.endpoint.content().workers.isEmpty)
    }

    @Test func aControllerThatChoosesItsNonceSecondCannotSteerTheCode() async throws {
        // B-11: before the fix this listener picked its nonce after reading the Worker's, so a controller
        // could search for one that made the code it wanted. Now each side commits first, and a reveal
        // that is not the committed nonce is refused, on either side.
        let committed = Data(repeating: 4, count: 32), workerNonce = Data(repeating: 7, count: 32)
        let workerKey = try PublicKeyFingerprint(sha256: String(repeating: "ab", count: 32))
        let controllerKey = try PublicKeyFingerprint(sha256: String(repeating: "cd", count: 32))
        // What an impostor answering second would do with the Worker's nonce in hand: find a nonce whose code starts "00".
        var steered = Data()
        for counter in UInt32.min ... UInt32.max {
            let candidate = Data(SHA256.hash(data: withUnsafeBytes(of: counter.bigEndian) { Data($0) }))
            if LinkCode.derive(workerNonce: workerNonce, controllerNonce: candidate, worker: workerKey, controller: controllerKey).hasPrefix("00") {
                steered = candidate; break
            }
        }
        #expect(steered.count == 32 && steered != committed)
        let reveal = { (nonce: Data) in try JSONEncoder().encode(ControllerReveal(controllerNonce: nonce)) }
        // The Worker's side refuses it: the steered nonce is not the one the controller committed to.
        #expect(throws: LinkStandIn.Failure.invalidReply) { try LinkStandIn.accept(reveal: try reveal(steered), committed: LinkCode.commitment(committed)) }
        #expect(try LinkStandIn.accept(reveal: try reveal(committed), committed: LinkCode.commitment(committed)) == committed)
        for bad in [Data(repeating: 4, count: 31), Data()] {
            #expect(throws: LinkStandIn.Failure.invalidReply) { try LinkStandIn.accept(reveal: try reveal(bad), committed: LinkCode.commitment(bad)) }
        }
        #expect(throws: LinkStandIn.Failure.invalidReply) {
            try LinkStandIn.accept(reveal: Data(#"{"controllerNonce":"\#(committed.base64EncodedString())","code":"00000000"}"#.utf8), committed: LinkCode.commitment(committed))
        }

        // The listener's side, over the wire: a Worker that reveals anything but its committed nonce gets no
        // nonce back and leaves no row, so it can neither steer the code nor learn the controller's nonce.
        guard let rig = try Rig.make() else { return }
        // Each message is spoken from the main actor, as above, so each caller gets a minute.
        let listener = rig.listener(limits: .init(introductionSeconds: 60, connections: 16))
        let started = try await listener.start()
        defer { listener.stop() }
        for wrong in [try LinkStandIn.reveal(steered), try LinkStandIn.reveal(Data(repeating: 7, count: 31)),
                      LinkWire.framed(Data(#"{"workerNonce":"\#(workerNonce.base64EncodedString())","extra":1}"#.utf8)), LinkWire.framed(Data("[]".utf8))] {
            let conversation = try await LinkStandIn.Conversation.open(port: started.port, credential: rig.worker, clock: rig.clock, timeout: 60)
            defer { conversation.close() }
            let first = try #require(await conversation.say(try LinkStandIn.introduction(commitment: LinkCode.commitment(workerNonce), worker: caller())))
            #expect(try LinkStandIn.accept(commitment: first, workerCommitment: LinkCode.commitment(workerNonce)).controller == started.controller)
            #expect(await conversation.say(wrong) == nil)
        }
        await eventually("four refusals") { rig.outcomes() == Array(repeating: "link.malformed", count: 4) }
        #expect(try rig.endpoint.content().workers.isEmpty && rig.store.load().isEmpty)
    }

    @Test func theStandInChecksAReplyTheWayAWorkerDoes() throws {
        let nonce = Data(repeating: 9, count: 32)
        let controller = ControllerIdentity(machine: MachineIdentity(installationID: Rig.installation), instanceID: Rig.instance, epoch: 3)
        func reply(_ edit: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
            let hello = ControllerHello(version: 1, controller: controller, workerNonce: nonce, controllerNonce: Data(repeating: 4, count: 32))
            var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(hello)) as? [String: Any])
            edit(&object)
            return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        }
        // Key order is not part of the agreement; everything else is.
        #expect(try LinkStandIn.accept(try reply(), nonce: nonce).controller == controller)
        let bad: [(inout [String: Any]) -> Void] = [
            { $0["extra"] = 1 }, { $0["version"] = 2 }, { $0["workerNonce"] = Data(repeating: 8, count: 32).base64EncodedString() },
            { $0["controllerNonce"] = Data(repeating: 4, count: 31).base64EncodedString() }, { $0["controller"] = nil }, { $0["code"] = "0A1B2C3D" },
        ]
        for edit in bad { #expect(throws: LinkStandIn.Failure.invalidReply) { try LinkStandIn.accept(try reply(edit), nonce: nonce) } }
        #expect(throws: LinkStandIn.Failure.invalidReply) { try LinkStandIn.accept(Data("{}".utf8), nonce: nonce) }
        // A pairing request's second message is held the same way, against the Worker's own commitment.
        let commitment = LinkCode.commitment(nonce)
        func committed(_ edit: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
            let value = ControllerCommitment(version: 1, controller: controller, workerCommitment: commitment, controllerCommitment: Data(repeating: 4, count: 32))
            var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
            edit(&object)
            return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        }
        #expect(try LinkStandIn.accept(commitment: try committed(), workerCommitment: commitment).controller == controller)
        let damaged: [(inout [String: Any]) -> Void] = [
            { $0["extra"] = 1 }, { $0["version"] = 2 }, { $0["workerCommitment"] = Data(repeating: 8, count: 32).base64EncodedString() },
            { $0["controllerCommitment"] = Data(repeating: 4, count: 31).base64EncodedString() }, { $0["controller"] = nil },
            // A controller that sends its nonce at this step, as before B-11, is refused.
            { $0["controllerNonce"] = Data(repeating: 4, count: 32).base64EncodedString(); $0["controllerCommitment"] = nil },
        ]
        for edit in damaged { #expect(throws: LinkStandIn.Failure.invalidReply) { try LinkStandIn.accept(commitment: try committed(edit), workerCommitment: commitment) } }
    }

    // MARK: Replay, launcher, rendering, catalog

    @Test func theReplayShowsARowCarryingTheCodeItsStandInDerived() async throws {
        guard let rig = try Rig.make() else { return }
        let key = try fingerprint(rig.controller)
        let outcome = try await LinkReplay.run(manager: rig.manager, credentials: Credentials(identity: rig.controller), clock: rig.clock)
        let row = try #require(outcome.content.workers.first)
        #expect(outcome.content.workers.count == 1 && outcome.content.events.isEmpty)
        #expect(row.state == "pending" && row.host == "5a1d0c0e" && row.code == outcome.report.code && row.codeLapsesInSeconds == 120)
        let code = try #require(row.code), port = try #require(outcome.content.link?.port)
        #expect(outcome.report == LinkReplay.Report(worker: "5a1d0c0e", code: code, controllerFingerprint: key, startCounter: 5, port: port))
        #expect(outcome.content.link == LinkContent(source: "replay", port: outcome.report.port, startCounter: 5) && outcome.report.port > 0)
        #expect(outcome.content.identity?.fingerprint == key && outcome.content.identity?.startCounter == 5)
        // It is a real start of this controller, so it is counted; nothing else of it outlives the call.
        #expect(try rig.records.record?.startCounter == 5 && rig.store.load().isEmpty)
        // The card says it is a replay, in the replay's own words.
        let card = CardContent.pairing(outcome.content)
        #expect(card.detailKey == "link.replay.overview" && card.noteKey == "link.replay.note" && card.footerKey == "link.replay.footer")

        // The launch-argument request prints the stand-in's report, or the typed reason there is none.
        let ran = await LinkReplayCommand.run(manager: rig.manager, credentials: Credentials(identity: rig.controller), clock: rig.clock)
        let printed = try JSONDecoder.pairing.decode(LinkReplay.Report.self, from: ran.report)
        #expect(ran.succeeded && ran.errorKey == nil && printed.code == ran.content.workers.first?.code && printed.startCounter == 6)
        let withheld = await LinkReplayCommand.run(manager: rig.manager, credentials: Credentials(identity: nil), clock: rig.clock)
        #expect(!withheld.succeeded && withheld.errorKey == "link.error.credentialUnavailable")
        #expect(String(decoding: withheld.report, as: UTF8.self).contains("\"credentialUnavailable\""))
        #expect(withheld.content.workers.isEmpty && withheld.content.link == nil && withheld.content.identity?.isReady == true)
        // The stand-in refusing the listener's certificate (here, by date) is its own named failure.
        let late = await LinkReplayCommand.run(manager: rig.manager, credentials: Credentials(identity: rig.controller),
                                               clock: SteppedClock(Date(timeIntervalSince1970: 7_300_000_000)))
        #expect(!late.succeeded && late.errorKey == "link.error.standIn" && String(decoding: late.report, as: UTF8.self).contains("\"standIn\""))
        rig.keychain.certificate = nil; rig.records.record = nil
        let none = await LinkReplayCommand.run(manager: rig.manager, credentials: Credentials(identity: rig.controller), clock: rig.clock)
        #expect(!none.succeeded && none.errorKey == "link.error.identityNotReady" && none.content.identity?.state == "notCreated")
    }

    @Test func aReplayIntoANamedStoreLeavesARequestTheOwnersCommandApprovesByItsCode() async throws {
        guard let rig = try Rig.make() else { return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("link-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pairing.json")
        let ran = await LinkReplayCommand.run(manager: rig.manager, credentials: Credentials(identity: rig.controller),
                                              store: FilePairingStore(url: url), clock: rig.clock)
        let standIn = try JSONDecoder.pairing.decode(LinkReplay.Report.self, from: ran.report)
        #expect(ran.succeeded && standIn.worker == "5a1d0c0e" && ran.content.workers.map(\.state) == ["pending"])
        // The replay approved nothing, and its request outlived it: it waits in the file with the code the stand-in derived.
        let waiting = try FilePairingStore(url: url).load()
        #expect(waiting.map(\.state) == [.pending] && waiting.first?.request?.code == standIn.code)

        // A second process, as the launcher runs it. A wrong code leaves the request waiting and is not told the right one.
        let wrong = standIn.code == "00000000" ? "11111111" : "00000000"
        let refused = PairingCommand.run(.approve(worker: standIn.worker, code: wrong), store: FilePairingStore(url: url), clock: rig.clock)
        #expect(refused.report.outcome == "codeMismatch" && refused.report.attemptsLeft == 2 && !refused.report.succeeded)
        #expect(refused.content.workers.map(\.state) == ["pending"] && refused.content.workers.first?.code == nil)
        #expect(try FilePairingStore(url: url).load().first?.request?.code == standIn.code)
        #expect(try !String(decoding: refused.report.printed(), as: UTF8.self).contains(standIn.code))
        // The code the stand-in logged, typed back: approved, and the Worker is named.
        let done = PairingCommand.run(.approve(worker: standIn.worker, code: standIn.code.lowercased()), store: FilePairingStore(url: url), clock: rig.clock)
        #expect(done.report.succeeded && done.report.outcome == "approved" && done.report.worker == "5a1d0c0e")
        #expect(done.content.workers.map(\.state) == ["approved"] && done.content.workers.first?.code == nil)
        // The same stand-in asking again is the approved Worker asking again: a new code beside a record that stays approved.
        let again = await LinkReplayCommand.run(manager: rig.manager, credentials: Credentials(identity: rig.controller),
                                                store: FilePairingStore(url: url), clock: rig.clock)
        #expect(again.succeeded && again.content.workers.map(\.state) == ["approved"] && again.content.workers.first?.code != nil)
    }

    @Test func theLauncherTakesALinkReplayOnlyOnLoopbackAndOnlyOnItsOwn() throws {
        let replay = try PreviewOptions.parse(["--link-replay", "loopback", "--capture", "/o.json", "--capture-format", "inspector-json"])
        #expect(replay.linkReplay && replay.captureFormat == .inspectorJSON && replay.capture?.path == "/o.json")
        #expect(try PreviewOptions.parse(["--link-replay", "loopback"]).linkReplay && !PreviewOptions.parse([]).linkReplay)
        let transfer = try #require(TransferReplay.scenarios.first), partition = try #require(PartitionReplay.scenarios.first)
        let recovery = try #require(RecoveryReplay.scenarios.first), gate = try #require(GateReplay.scenarios.first)
        // There is no value that listens anywhere else, and a replay never rides on another source.
        for extra in [["live"], ["any"], ["0.0.0.0"], ["4433"], [], ["loopback", "--fixture", "active"], ["loopback", "--service", "live"],
                      ["loopback", "--observe", "live"], ["loopback", "--pairing-replay", "/s.json"], ["loopback", "--readiness-replay", "/s.json"],
                      ["loopback", "--link-identity", "status"], ["loopback", "--transfer-fixture", transfer, "--transfer-scratch", "/t"],
                      ["loopback", "--partition-fixture", partition], ["loopback", "--recovery-fixture", recovery],
                      ["loopback", "--gate-fixture", gate, "--gate-evidence", "/e"]] {
            #expect(throws: (any Error).self, Comment(rawValue: extra.joined(separator: " "))) { try PreviewOptions.parse(["--link-replay"] + extra) }
        }
    }

    private func shown() throws -> PairingContent {
        let key = try PublicKeyFingerprint(sha256: String(repeating: "c", count: 64))
        func record(_ n: Int, _ state: PairingState, _ code: String? = nil, _ seconds: TimeInterval = 0) -> PairingRecord {
            PairingRecord(machine: caller(n).machine, instanceID: caller(n).instanceID, fingerprint: key, state: state,
                          request: code.map { PairingRequest(code: $0, lapsesAt: start.addingTimeInterval(seconds)) })
        }
        var content = PairingContent(records: [record(1, .pending, "0A1B2C3D", 90), record(2, .pending, "11112222", 0), record(3, .approved, "33334444", 5),
                                               record(4, .pending)],
                                     events: [LinkRefusal.noCertificate.event(), LinkRefusal.laneNotServed.event(host: "a0000001")], now: start)
        content.link = LinkContent(source: "replay", port: 50123, startCounter: 7)
        return content
    }

    @Test func aCaptureWritesTheRowsOrTheJSONTheyAreBuiltFrom() throws {
        let content = try shown()
        #expect(content.workers.map(\.state) == ["pending", "lapsed", "approved", "pending"])
        #expect(content.workers.map(\.code) == ["0A1B2C3D", nil, "33334444", nil] && content.workers.map(\.codeLapsesInSeconds) == [90, nil, 5, nil])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = directory.appendingPathComponent("link.png"), json = directory.appendingPathComponent("link.json")
        try NativeCapture.write(PreviewOptions.parse(["--link-replay", "loopback", "--capture", png.path]), pairing: content)
        try NativeCapture.write(PreviewOptions.parse(["--link-replay", "loopback", "--capture", json.path, "--capture-format", "inspector-json"]), pairing: content)
        #expect(try Data(contentsOf: png).count > 10_000)
        let exported = try Data(contentsOf: json)
        #expect(try JSONDecoder.pairing.decode(PairingContent.self, from: exported) == content)
        let text = String(decoding: exported, as: UTF8.self)
        #expect(text.contains("\"0A1B2C3D\"") && text.contains("\"replay\"") && !text.contains(String(repeating: "c", count: 13)))
        // A panel with no listener and no request exports as it did before: neither key appears.
        let waiting = PairingRecord(machine: caller().machine, instanceID: caller().instanceID,
                                    fingerprint: try PublicKeyFingerprint(sha256: String(repeating: "c", count: 64)), state: .pending)
        let plain = String(decoding: try PairingContent(records: [waiting], events: [], now: start).json(), as: UTF8.self)
        #expect(!plain.contains("link") && !plain.contains("code") && plain.contains("\"pending\""))
    }

    @Test func theRowCodeLapseAndRefusalsRenderInEveryLanguageAndTheCatalogCoversTheirKeys() throws {
        let content = try shown()
        var keys = ["pairing.state.lapsed", "pairing.code", "pairing.code.lapses", "pairing.reject.requestsFull", "pairing.reject.notRecorded",
                    "link.replay.listening", "link.replay.overview", "link.replay.note", "link.replay.footer", "link.error.standIn"]
        keys += LinkRefusal.allCases.map(\.messageKey)
        keys += [LinkListener.StartFailure.identityNotReady(.notCreated), .credentialUnavailable, .credentialMismatch, .notCounted(.notReady), .notListening].map(\.messageKey)
        #expect(keys.count == 30 && Set(keys).count == 30 && LinkRefusal.allCases.count == 15)
        #expect(Set(LinkRefusal.allCases.map(\.code)).count == 15 && LinkRefusal.oversized.event(host: "h") ==
                PairingEvent(host: "h", outcome: "link.oversized", operation: nil, messageKey: "link.refused.oversized"))
        var renders: [Data] = []
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key, Comment(rawValue: language + " " + key))
            }
            #expect(PreviewStrings.text("pairing.code.lapses", language: language).contains("%d"))
            // A port is shown digit for digit, never grouped like a quantity.
            let listening = PairingView.listening(LinkContent(source: "replay", port: 52002, startCounter: 1), language: language)
            #expect(listening.contains("52002") && !listening.contains("%"), Comment(rawValue: language + " " + listening))
            let png = try NativeCapture.png(CardContent.pairing(content), language: language)
            #expect(png.count > 10_000)
            renders.append(png)
        }
        #expect(Set(renders).count == 5)
        // An open request, a lapsed one and no listener are each a native state of their own.
        var states: Set<Data> = [renders[0]]
        var lapsed = content
        lapsed.workers = lapsed.workers.map { var row = $0; row.code = nil; row.codeLapsesInSeconds = nil; return row }
        states.insert(try NativeCapture.png(CardContent.pairing(lapsed)))
        var unlistened = content; unlistened.link = nil
        states.insert(try NativeCapture.png(CardContent.pairing(unlistened)))
        var unnamed = content; unnamed.events = [LinkRefusal.noCertificate.event(host: "a0000009")]
        states.insert(try NativeCapture.png(CardContent.pairing(unnamed)))
        #expect(states.count == 4)
        #expect(CardContent.pairing(unlistened).footerKey == "Pairing replay is not gate or landing evidence.")
    }
}

/// A store that works until told not to.
private final class FlakyStore: PairingStore, @unchecked Sendable {
    var failing = false
    private(set) var saved: [PairingRecord] = []
    func load() throws -> [PairingRecord] { saved }
    func save(_ records: [PairingRecord]) throws {
        if failing { throw CocoaError(.fileWriteUnknown) }
        saved = records
    }
}
