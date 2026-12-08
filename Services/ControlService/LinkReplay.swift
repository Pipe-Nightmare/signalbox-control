import Foundation
import Network
import Security
import SignalboxCore

// A stand-in Worker and the replay built on it (S-20). The stand-in speaks the Worker's half of one
// introduction over real mutual TLS, to this Mac's loopback address and nowhere else, and checks the
// reply the way the Worker does. `--link-replay loopback` starts the real listener with this Mac's
// own S-19 identity, dials it as the stand-in with that same identity, and shows the pending row
// beside the code the stand-in worked out for itself. It contacts no other Mac and approves nothing:
// it proves the two halves agree, not that any Worker is paired. Its rows live in memory unless a
// pairing store file is named (S-21), where the request then waits for the owner's typed code.

enum LinkStandIn {
    enum Failure: Error, Equatable, Sendable { case notConnected, unanswered, invalidReply }
    /// What a Worker would hold after its introduction was answered.
    struct Proposal: Equatable, Sendable {
        let controller: ControllerIdentity
        /// The controller key seen in the TLS handshake, not one the reply claims.
        let fingerprint: PublicKeyFingerprint
        let code: String
    }
    /// What came back for the bytes sent: the reply's JSON, or nil when the listener closed without one.
    struct Answer: Equatable, Sendable {
        let reply: Data?
        let controller: PublicKeyFingerprint
    }

    /// The introduction as a Worker sends it: sorted keys, framed.
    static func introduction(lane: String, nonce: Data, worker: WorkerIntroduction.Worker) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return LinkWire.framed(try encoder.encode(WorkerIntroduction(version: 1, lane: lane, nonce: nonce, worker: worker)))
    }

    /// The Worker's own check of a reply: exactly the four keys, version 1, its nonce echoed, 32 fresh bytes.
    static func accept(_ reply: Data, nonce: Data) throws -> ControllerHello {
        guard let hello = try? JSONDecoder().decode(ControllerHello.self, from: reply), LinkWire.matches(reply, hello),
              hello.version == 1, hello.workerNonce == nonce, hello.controllerNonce.count == LinkWire.nonceBytes else {
            throw Failure.invalidReply
        }
        return hello
    }

    /// Dials this Mac's loopback address with TLS 1.3 and `credential`, sends `bytes` as they are and
    /// returns what came back. The listener's certificate must be valid as its own anchor at the
    /// clock's time and, when `pin` is given, carry exactly that key.
    static func send(_ bytes: Data, port: UInt16, credential: SecIdentity, pin: PublicKeyFingerprint? = nil,
                     clock: any PresentationClock, timeout: TimeInterval = 10) async throws -> Answer {
        guard let local = sec_identity_create(credential), let port = NWEndpoint.Port(rawValue: port) else { throw Failure.notConnected }
        let queue = DispatchQueue(label: "com.signalbox.control.link.standin", qos: .userInitiated)
        let seen = Seen()
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let fingerprint = LinkPeer.fingerprint(sec_trust_copy_ref(trust).takeRetainedValue(), at: clock.now())
            let accepted = fingerprint != nil && (pin == nil || fingerprint == pin)
            seen.set(accepted ? fingerprint : nil)
            complete(accepted)
        }, queue)
        let connection = NWConnection(host: .ipv4(.loopback), port: port, using: NWParameters(tls: tls, tcp: .init()))
        defer { connection.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            let once = LinkOnce(continuation)
            func finish(_ reply: Data?) {
                guard let controller = seen.get() else { once.finish(.failure(Failure.notConnected)); return }
                once.finish(.success(Answer(reply: reply, controller: controller)))
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: bytes, completion: .contentProcessed { _ in })
                    connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { header, _, _, _ in
                        guard let header, header.count == 4 else { finish(nil); return }
                        let count = LinkWire.count(header: header)
                        guard count > 0, count <= LinkWire.helloLimit else { finish(nil); return }
                        connection.receive(minimumIncompleteLength: count, maximumLength: count) { payload, _, _, _ in
                            finish(payload?.count == count ? payload : nil)
                        }
                    }
                // Before the listener's certificate was accepted this is no connection; after, a closed one.
                case .failed, .waiting, .cancelled: finish(nil)
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { once.finish(.failure(Failure.notConnected)) }
            connection.start(queue: queue)
        }
    }

    /// One whole introduction on `lane`, and the code this side derives from what it sent, what it
    /// read and the key it saw: never from anything the listener says the code is.
    static func request(lane: String = LinkWire.enrollment, worker: WorkerIntroduction.Worker, port: UInt16, credential: SecIdentity,
                        pin: PublicKeyFingerprint? = nil, clock: any PresentationClock) async throws -> Proposal {
        let nonce = LinkWire.nonce()
        let answer = try await send(introduction(lane: lane, nonce: nonce, worker: worker), port: port, credential: credential, pin: pin, clock: clock)
        guard let reply = answer.reply else { throw Failure.unanswered }
        let hello = try accept(reply, nonce: nonce)
        return Proposal(controller: hello.controller, fingerprint: answer.controller,
                        code: LinkCode.derive(workerNonce: nonce, controllerNonce: hello.controllerNonce, controller: answer.controller))
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var fingerprint: PublicKeyFingerprint?
        func set(_ value: PublicKeyFingerprint?) { lock.lock(); fingerprint = value; lock.unlock() }
        func get() -> PublicKeyFingerprint? { lock.lock(); defer { lock.unlock() }; return fingerprint }
    }
}

enum LinkReplay {
    /// The stand-in's fixed identifiers: plainly not a Mac's, and the same in every replay.
    static let standIn = WorkerIntroduction.Worker(machine: MachineIdentity(installationID: UUID(uuidString: "5A1D0C0E-0000-4000-8000-000000000001")!),
                                                   instanceID: UUID(uuidString: "5A1D0C0E-0000-4000-8000-000000000002")!)

    /// What the stand-in logs: the name and code a Worker's own screen would show. Public values only.
    struct Report: Codable, Equatable {
        let worker: String
        let code: String
        /// The controller key the stand-in saw in the handshake.
        let controllerFingerprint: String
        let startCounter: UInt64
        let port: Int
    }
    struct Outcome: Equatable {
        let content: PairingContent
        let report: Report
    }

    /// Starts the listener on a free loopback port, makes one pairing request as the stand-in with the
    /// same identity, and stops the listener. The request is recorded in `store`: in memory, and gone
    /// when this returns, unless the caller names a file.
    static func run(manager: LinkIdentityManager, credentials: any LinkCredentialSource, store: any PairingStore = MemoryPairingStore(),
                    clock: any PresentationClock = SystemPresentationClock()) async throws -> Outcome {
        let endpoint = PairingEndpoint(store: store, clock: clock)
        let listener = LinkListener(manager: manager, credentials: credentials, endpoint: endpoint, clock: clock)
        let started = try await listener.start()
        defer { listener.stop() }
        let proposal = try await LinkStandIn.request(worker: standIn, port: started.port, credential: started.credential,
                                                     pin: started.fingerprint, clock: clock)
        var content = endpoint.content()
        content.identity = LinkIdentityContent(manager.status())
        content.link = LinkContent(source: "replay", port: Int(started.port), startCounter: started.controller.epoch)
        let name = String(standIn.machine.installationID.uuidString.lowercased().prefix(8))
        return Outcome(content: content, report: Report(worker: name, code: proposal.code, controllerFingerprint: proposal.fingerprint.sha256,
                                                        startCounter: proposal.controller.epoch, port: Int(started.port)))
    }
}

/// The launch-argument request: what to print, what to render and whether it worked.
enum LinkReplayCommand {
    struct Result {
        /// JSON for standard output: the stand-in's report, or the reason there is none.
        let report: Data
        let content: PairingContent
        let succeeded: Bool
        /// Why nothing was replayed, as a catalog key.
        let errorKey: String?
    }
    private struct Refused: Codable { let error: String }

    static func run(manager: LinkIdentityManager, credentials: any LinkCredentialSource, store: any PairingStore = MemoryPairingStore(),
                    clock: any PresentationClock = SystemPresentationClock()) async -> Result {
        do {
            let outcome = try await LinkReplay.run(manager: manager, credentials: credentials, store: store, clock: clock)
            return Result(report: (try? JSONEncoder.pairing.encode(outcome.report)) ?? Data(), content: outcome.content, succeeded: true, errorKey: nil)
        } catch {
            // The panel still says what state this Mac's identity is in; it shows no row and no listener.
            let failure = error as? LinkListener.StartFailure
            return Result(report: (try? JSONEncoder.pairing.encode(Refused(error: failure?.code ?? "standIn"))) ?? Data(),
                          content: PairingContent(identity: LinkIdentityContent(manager.status())), succeeded: false,
                          errorKey: failure?.messageKey ?? "link.error.standIn")
        }
    }
}
