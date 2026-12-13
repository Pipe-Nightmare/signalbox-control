import Foundation
import Network
import Security
import SignalboxCore

// A stand-in Worker and the replay built on it (S-20). The stand-in speaks the Worker's half of one
// introduction over real mutual TLS, to this Mac's loopback address and nowhere else, and checks the
// reply the way the Worker does; since B-11 a pairing request is the four-message exchange in
// `LinkListener.swift`, commitments first. `--link-replay loopback` starts the real listener with this Mac's
// own S-19 identity, dials it as the stand-in with that same identity, and shows the pending row
// beside the code the stand-in worked out for itself. It contacts no other Mac and approves nothing:
// it proves the two halves agree, not that any Worker is paired. Its rows live in memory unless a
// pairing store file is named (S-21), where the request then waits for the owner's typed code.
// `--link-replay loopback-reports` (S-22) goes on: the stand-in is approved with the code it derived
// itself, opens `control` and `bulk` as a Worker does, and sends two reports shaped like a MacBook's
// before the Studio has told it what the work needs. The replay shows the card those reports back.
// All of it is in memory and gone at exit: a stand-in is never approved into a records file.

enum LinkStandIn {
    enum Failure: Error, Equatable, Sendable {
        case notConnected, unanswered, invalidReply
        /// A held lane: the listener closed it, or nothing arrived in time.
        case closed, timedOut
        /// The system turned the dial down before any listener's certificate was seen, in its own words (B-07). It is
        /// dialled again `dialAttempts` times in all before this is thrown.
        case refused(String)
    }
    /// How many times one dial is tried while the system turns it down before it reaches a listener (B-07).
    static let dialAttempts = 3
    static let redialPause: Duration = .milliseconds(100)
    /// A connection the system refused before any TLS was spoken: a local address it could not use, or nobody
    /// answering on loopback. A certificate refused, a timeout or any other failure is not dialled again.
    static func refusedBeforeLeaving(_ error: NWError) -> Bool {
        guard case .posix(let code) = error else { return false }
        return [.EADDRINUSE, .EADDRNOTAVAIL, .ECONNREFUSED].contains(code)
    }
    /// Runs `attempt` until it is not refused by the system, at most `attempts` times, a pause apart. The last refusal,
    /// with the system's reason, is what is thrown; every other failure is thrown at once.
    static func redialing<T>(attempts: Int = dialAttempts, pause: Duration = redialPause, _ attempt: () async throws -> T) async throws -> T {
        var tries = 0
        while true {
            tries += 1
            do { return try await attempt() }
            catch Failure.refused where tries < attempts {
                try? await Task.sleep(for: pause)
            }
        }
    }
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

    /// A message as a Worker sends it: sorted keys, framed.
    static func framed<Message: Encodable>(_ message: Message) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return LinkWire.framed(try encoder.encode(message))
    }
    /// The introduction on a working lane.
    static func introduction(lane: String, nonce: Data, worker: WorkerIntroduction.Worker) throws -> Data {
        try framed(WorkerIntroduction(lane: lane, nonce: nonce, worker: worker))
    }
    /// A pairing request: a commitment to the nonce in place of the nonce.
    static func introduction(commitment: Data, worker: WorkerIntroduction.Worker) throws -> Data {
        try framed(WorkerIntroduction(enrollment: commitment, worker: worker))
    }
    /// A pairing request's third message: the nonce committed to.
    static func reveal(_ nonce: Data) throws -> Data { try framed(WorkerReveal(workerNonce: nonce)) }

    /// The Worker's own check of a working lane's reply: exactly the four keys, version 1, its nonce echoed, 32 fresh bytes.
    static func accept(_ reply: Data, nonce: Data) throws -> ControllerHello {
        guard let hello = try? JSONDecoder().decode(ControllerHello.self, from: reply), LinkWire.matches(reply, hello),
              hello.version == 1, hello.workerNonce == nonce, hello.controllerNonce.count == LinkWire.nonceBytes else {
            throw Failure.invalidReply
        }
        return hello
    }
    /// The Worker's check of a pairing request's second message: exactly the four keys, version 1, its
    /// commitment echoed and a 32-byte commitment from the controller.
    static func accept(commitment reply: Data, workerCommitment: Data) throws -> ControllerCommitment {
        guard let value = try? JSONDecoder().decode(ControllerCommitment.self, from: reply), LinkWire.matches(reply, value),
              value.version == 1, value.workerCommitment == workerCommitment, value.controllerCommitment.count == LinkWire.commitmentBytes else {
            throw Failure.invalidReply
        }
        return value
    }
    /// The Worker's check of the fourth: exactly one 32-byte nonce whose SHA-256 is the commitment it
    /// was sent. A controller that picked another nonce after seeing the Worker's is refused here.
    static func accept(reveal reply: Data, committed: Data) throws -> Data {
        guard let value = try? JSONDecoder().decode(ControllerReveal.self, from: reply), LinkWire.matches(reply, value),
              value.controllerNonce.count == LinkWire.nonceBytes, LinkCode.commitment(value.controllerNonce) == committed else {
            throw Failure.invalidReply
        }
        return value.controllerNonce
    }
    /// The fingerprint of the key `credential` signs with, by S-19's rule.
    static func fingerprint(of credential: SecIdentity) -> PublicKeyFingerprint? {
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(credential, &certificate) == errSecSuccess, let certificate else { return nil }
        return LinkCertificate.publicKey(of: SecCertificateCopyData(certificate) as Data).flatMap(LinkCertificate.fingerprint(publicKey:))
    }

    /// Dials this Mac's loopback address with TLS 1.3 and `credential`, sends `bytes` as they are and
    /// returns what came back. The listener's certificate must be valid as its own anchor at the
    /// clock's time and, when `pin` is given, carry exactly that key.
    static func send(_ bytes: Data, port: UInt16, credential: SecIdentity, pin: PublicKeyFingerprint? = nil,
                     clock: any PresentationClock, timeout: TimeInterval = 10) async throws -> Answer {
        try await redialing { try await sendOnce(bytes, port: port, credential: credential, pin: pin, clock: clock, timeout: timeout) }
    }
    private static func sendOnce(_ bytes: Data, port: UInt16, credential: SecIdentity, pin: PublicKeyFingerprint?,
                                 clock: any PresentationClock, timeout: TimeInterval) async throws -> Answer {
        let queue = DispatchQueue(label: "com.signalbox.control.link.standin", qos: .userInitiated)
        let seen = Seen()
        guard let connection = dial(port: port, credential: credential, pin: pin, clock: clock, queue: queue, seen: seen) else { throw Failure.notConnected }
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
                // Before the listener's certificate was accepted this is no connection; after, a closed one. A dial the
                // system turned down says why, and is dialled again.
                case .failed(let error), .waiting(let error):
                    if seen.get() == nil, refusedBeforeLeaving(error) { once.finish(.failure(Failure.refused(String(describing: error)))) }
                    else { finish(nil) }
                case .cancelled: finish(nil)
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { once.finish(.failure(Failure.notConnected)) }
            connection.start(queue: queue)
        }
    }

    /// One whole pairing request, and the code this side derives from the two nonces, its own key and
    /// the key it saw: never from anything the listener says the code is. `unanswered` is a listener
    /// that closed instead of answering one of the two steps.
    static func request(worker: WorkerIntroduction.Worker, port: UInt16, credential: SecIdentity, pin: PublicKeyFingerprint? = nil,
                        clock: any PresentationClock, timeout: TimeInterval = 10) async throws -> Proposal {
        guard let own = fingerprint(of: credential) else { throw Failure.notConnected }
        return try await redialing {
            try await requestOnce(worker: worker, own: own, port: port, credential: credential, pin: pin, clock: clock, timeout: timeout)
        }
    }
    private static func requestOnce(worker: WorkerIntroduction.Worker, own: PublicKeyFingerprint, port: UInt16, credential: SecIdentity,
                                    pin: PublicKeyFingerprint?, clock: any PresentationClock, timeout: TimeInterval) async throws -> Proposal {
        let conversation = try await Conversation.open(port: port, credential: credential, pin: pin, clock: clock, timeout: timeout)
        defer { conversation.close() }
        let nonce = LinkWire.nonce(), commitment = LinkCode.commitment(nonce)
        guard let first = await conversation.say(try introduction(commitment: commitment, worker: worker)) else { throw Failure.unanswered }
        let committed = try accept(commitment: first, workerCommitment: commitment)
        // Only now, with the controller bound to its nonce, is this side's revealed.
        guard let second = await conversation.say(try reveal(nonce)) else { throw Failure.unanswered }
        let controllerNonce = try accept(reveal: second, committed: committed.controllerCommitment)
        return Proposal(controller: committed.controller, fingerprint: conversation.controller,
                        code: LinkCode.derive(workerNonce: nonce, controllerNonce: controllerNonce, worker: own, controller: conversation.controller))
    }

    /// One connection on which one message at a time is sent and each reply read: the stand-in's
    /// pairing request, or a test saying what a Worker never would at any step.
    final class Conversation: @unchecked Sendable {
        /// The listener's key, seen in this connection's handshake.
        let controller: PublicKeyFingerprint
        private let connection: NWConnection
        private let queue: DispatchQueue
        private let timeout: TimeInterval
        private init(connection: NWConnection, queue: DispatchQueue, controller: PublicKeyFingerprint, timeout: TimeInterval) {
            self.connection = connection; self.queue = queue; self.controller = controller; self.timeout = timeout
        }
        deinit { connection.cancel() }

        /// Dials and finishes the handshake; nothing is sent yet.
        static func open(port: UInt16, credential: SecIdentity, pin: PublicKeyFingerprint? = nil, clock: any PresentationClock,
                         timeout: TimeInterval = 10) async throws -> Conversation {
            let queue = DispatchQueue(label: "com.signalbox.control.link.standin", qos: .userInitiated)
            let seen = Seen()
            guard let connection = dial(port: port, credential: credential, pin: pin, clock: clock, queue: queue, seen: seen) else { throw Failure.notConnected }
            do {
                try await ready(connection, queue: queue, seen: seen, timeout: timeout)
                guard let controller = seen.get() else { throw Failure.notConnected }
                return Conversation(connection: connection, queue: queue, controller: controller, timeout: timeout)
            } catch {
                connection.cancel()
                throw error
            }
        }
        /// Sends `bytes` as they are and returns the framed reply's JSON, or nil when the listener closed instead.
        func say(_ bytes: Data) async -> Data? {
            do {
                try await Lane.write(bytes, to: connection)
                let count = LinkWire.count(header: try await Lane.read(4, from: connection, on: queue, within: timeout))
                guard count > 0, count <= LinkWire.helloLimit else { return nil }
                return try await Lane.read(count, from: connection, on: queue, within: timeout)
            } catch { return nil }
        }
        func close() { connection.cancel() }
    }
    /// Starts `connection` and waits for its handshake. A dial the system turned down before any
    /// listener's certificate was seen says why, so it can be dialled again.
    private static func ready(_ connection: NWConnection, queue: DispatchQueue, seen: Seen, timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = LinkOnce(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.finish(.success(()))
                case .failed(let error), .waiting(let error):
                    let refused = seen.get() == nil && refusedBeforeLeaving(error)
                    once.finish(.failure(refused ? Failure.refused(String(describing: error)) : Failure.notConnected))
                case .cancelled: once.finish(.failure(Failure.notConnected))
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { once.finish(.failure(Failure.notConnected)) }
            connection.start(queue: queue)
        }
    }

    /// A TLS 1.3 connection to this Mac's loopback address, not yet started. `seen` holds the
    /// listener's key once its certificate was accepted.
    private static func dial(port: UInt16, credential: SecIdentity, pin: PublicKeyFingerprint?, clock: any PresentationClock,
                             queue: DispatchQueue, seen: Seen) -> NWConnection? {
        guard let local = sec_identity_create(credential), let port = NWEndpoint.Port(rawValue: port) else { return nil }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let fingerprint = LinkPeer.fingerprint(sec_trust_copy_ref(trust).takeRetainedValue(), at: clock.now())
            let accepted = fingerprint != nil && (pin == nil || fingerprint == pin)
            seen.set(accepted ? fingerprint : nil)
            complete(accepted)
        }, queue)
        return NWConnection(host: .ipv4(.loopback), port: port, using: NWParameters(tls: tls, tcp: .init()))
    }

    /// A working lane held open the way a Worker holds one: introduced, answered, then frames either way.
    final class Lane: @unchecked Sendable {
        /// The controller the reply named, and the key seen in this lane's own handshake.
        let controller: ControllerIdentity
        let fingerprint: PublicKeyFingerprint
        private let connection: NWConnection
        private let queue: DispatchQueue
        private init(connection: NWConnection, queue: DispatchQueue, controller: ControllerIdentity, fingerprint: PublicKeyFingerprint) {
            self.connection = connection; self.queue = queue; self.controller = controller; self.fingerprint = fingerprint
        }
        deinit { connection.cancel() }

        /// Dials, introduces `worker` on `lane` and checks the reply as a Worker does. `unanswered` is
        /// a listener that closed without replying, which is how it refuses.
        static func open(_ lane: String, worker: WorkerIntroduction.Worker, port: UInt16, credential: SecIdentity,
                         pin: PublicKeyFingerprint? = nil, clock: any PresentationClock, timeout: TimeInterval = 10) async throws -> Lane {
            try await LinkStandIn.redialing {
                try await openOnce(lane, worker: worker, port: port, credential: credential, pin: pin, clock: clock, timeout: timeout)
            }
        }
        fileprivate static func openOnce(_ lane: String, worker: WorkerIntroduction.Worker, port: UInt16, credential: SecIdentity,
                                     pin: PublicKeyFingerprint?, clock: any PresentationClock, timeout: TimeInterval) async throws -> Lane {
            let queue = DispatchQueue(label: "com.signalbox.control.link.standin.lane", qos: .userInitiated)
            let seen = Seen()
            guard let connection = LinkStandIn.dial(port: port, credential: credential, pin: pin, clock: clock, queue: queue, seen: seen) else { throw Failure.notConnected }
            do {
                try await LinkStandIn.ready(connection, queue: queue, seen: seen, timeout: timeout)
                guard let fingerprint = seen.get() else { throw Failure.notConnected }
                let nonce = LinkWire.nonce()
                try await write(LinkStandIn.introduction(lane: lane, nonce: nonce, worker: worker), to: connection)
                let reply: Data
                do {
                    let count = LinkWire.count(header: try await read(4, from: connection, on: queue, within: timeout))
                    guard count > 0, count <= LinkWire.helloLimit else { throw Failure.unanswered }
                    reply = try await read(count, from: connection, on: queue, within: timeout)
                } catch { throw Failure.unanswered }
                let hello = try LinkStandIn.accept(reply, nonce: nonce)
                return Lane(connection: connection, queue: queue, controller: hello.controller, fingerprint: fingerprint)
            } catch {
                connection.cancel()
                throw error
            }
        }

        func send(_ frame: ControlFrame) async throws { try await send(ControlFrameCodec.encode(frame)) }
        /// Bytes exactly as given, so a test can send what a Worker never would.
        func send(_ bytes: Data) async throws { try await Lane.write(bytes, to: connection) }
        /// One bounded bulk record. Validate the declared size before receiving its payload.
        func chunk(within timeout: TimeInterval = 10) async throws -> Data {
            let header = try await Lane.read(4, from: connection, on: queue, within: timeout)
            let count = LinkWire.count(header: header)
            guard count > 0, count <= ProductTransfer.maximumChunkBytes else { throw Failure.unanswered }
            return try await Lane.read(count, from: connection, on: queue, within: timeout)
        }
        /// The next frame from the controller. A lane that timed out reading must not be read again:
        /// the read that gave up is still waiting and would swallow what comes next.
        func frame(within timeout: TimeInterval = 10) async throws -> ControlFrame {
            let header = try await Lane.read(4, from: connection, on: queue, within: timeout)
            let payload = try await Lane.read(ControlFrameCodec.payloadLength(header: header), from: connection, on: queue, within: timeout)
            return try ControlFrameCodec.decode(header + payload)
        }
        /// True once the listener has closed this lane. False when it sent something, or left it open for `timeout`.
        func closed(within timeout: TimeInterval = 10) async -> Bool {
            do { _ = try await Lane.read(1, from: connection, on: queue, within: timeout); return false }
            catch { return error as? Failure == .closed }
        }
        func close() { connection.cancel() }

        fileprivate static func write(_ bytes: Data, to connection: NWConnection) async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let once = LinkOnce(continuation)
                connection.send(content: bytes, completion: .contentProcessed { error in
                    once.finish(error == nil ? .success(()) : .failure(Failure.closed))
                })
            }
        }
        fileprivate static func read(_ count: Int, from connection: NWConnection, on queue: DispatchQueue, within timeout: TimeInterval) async throws -> Data {
            try await withCheckedThrowingContinuation { continuation in
                let once = LinkOnce(continuation)
                connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, _ in
                    guard let data, data.count == count else { once.finish(.failure(Failure.closed)); return }
                    once.finish(.success(data))
                }
                queue.asyncAfter(deadline: .now() + timeout) { once.finish(.failure(Failure.timedOut)) }
            }
        }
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
        /// What followed the request, when the replay went on to reports (S-22).
        var linked: Linked? = nil
    }
    /// The stand-in's account of being approved, linked and heard. Public values only.
    struct Linked: Codable, Equatable {
        /// Approved with the code the stand-in derived itself, in memory only.
        let approved: Bool
        /// The lanes answered, in the order a Worker opens them, each time it dialled.
        let lanes: [String]
        /// True when every lane's reply named one controller identity, start counter included.
        let oneController: Bool
        let reportsSent: Int
        /// Snapshot requests from the controller that the stand-in answered with a full report.
        let snapshotRequestsAnswered: Int
        /// The card after the last report: its state and its reasons, as the capture shows them.
        let card: String
        let reasons: [String]
    }
    struct Outcome: Equatable {
        let content: PairingContent
        let report: Report
    }
    struct ReportsOutcome: Equatable {
        let content: WorkerContent
        let report: Report
    }
    enum ReportsPhase: Sendable { case initial, reconnect }

    /// Diagnostics for the in-process replay only. Never export arbitrary error text or pairing data.
    struct LaneFailure: Error, Equatable, Sendable {
        let phase: ReportsPhase
        let lane: String
        let port: UInt16
        let attempts: Int
        let cause: LinkStandIn.Failure?
    }

    static func openReportLane(_ lane: String, phase: ReportsPhase, port: UInt16,
                               attempt: () async throws -> LinkStandIn.Lane) async throws -> LinkStandIn.Lane {
        var attempts = 0
        do {
            return try await LinkStandIn.redialing {
                attempts += 1
                return try await attempt()
            }
        } catch {
            throw LaneFailure(phase: phase, lane: lane, port: port, attempts: attempts, cause: error as? LinkStandIn.Failure)
        }
    }

    /// Which step of the longer replay did not happen. Each is the stand-in's own view.
    enum ReportsFailure: String, Error, Equatable, Sendable { case notApproved, notLinked, lanesDisagree, notAsked, notShown }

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

// MARK: - Reports (S-22)

extension LinkReplay {
    /// The stand-in's readiness source and generation. A real Worker names its own.
    static let source = SourceIdentity(machine: standIn.machine, localSourceID: "worker-readiness")
    static let generation = UUID(uuidString: "5A1D0C0E-0000-4000-8000-000000000003")!

    /// A report shaped like a MacBook Worker's before the Studio has sent it any requirements: it says
    /// what the machine is, what power it is on, and why it cannot take work, in the order a Worker
    /// lists its reasons. Its lease observation is unavailable, as it is on a Mac with no enrolment.
    /// Example values: nothing here was observed on any Mac.
    static func report(externalPower: Bool) -> ReadinessReport {
        let capabilities = WorkerCapabilities(architecture: "arm64", operatingSystemVersion: "27.2", operatingSystemBuild: "24C101",
            xcodeVersion: "27.2", xcodeBuild: "18C99",
            simulators: [SimulatorCapability(runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifiers: ["iPhone-17"])],
            verifierVersion: "replay-verifier", protocolVersion: ProtocolVersion(major: 1, minor: 2), availableStorageBytes: 200_000_000_000,
            capacities: [ResourceCapacity(poolKind: "simulator", count: 1)], allowedWorkKinds: [.simulatorUnit, .simulatorUI])
        let blockers: [ReadinessBlocker] = (externalPower ? [] : [.externalPowerRequired]) + [.leaseUnavailable, .requirementsUnknown]
        return ReadinessReport(requirements: nil, capabilities: capabilities, runtimeInventoryComplete: true, externalPower: externalPower,
                               pressureNormal: true, awake: true, executionUserAvailable: true, batteryAllowed: false, lease: .unknown,
                               advice: .blocked, blockers: blockers)
    }
    /// The frame a Worker sends for one report: a full snapshot, protocol 1.1, a request ID of its own.
    static func frame(_ report: ReadinessReport, sequence: UInt64, inReplyTo: UUID? = nil, requestID: UUID = UUID()) -> ControlFrame {
        let event = SnapshotEvent(source: source, generation: generation, sequence: sequence, receivedAtNanoseconds: 0, kind: .full)
        return ControlFrame(version: ProtocolVersion(major: 1, minor: 1), requestID: requestID,
                            operation: .readinessSnapshot(ReadinessSnapshot(event: event, report: report, inReplyTo: inReplyTo)))
    }
    /// Waits for something another queue does. Real time: the replay's lanes are real connections.
    static func until(_ condition: () -> Bool, within seconds: TimeInterval = 10) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }

    /// The whole path on loopback, in memory: the stand-in asks to pair, is approved with the code it
    /// derived itself, opens both lanes and reports on battery; then, as a Worker does after an
    /// interruption, dials again, is asked for a full report and answers on external power. Nothing
    /// is sent to it but heartbeats and that request: no requirements, so its card reads setup blocked.
    static func runReports(manager: LinkIdentityManager, credentials: any LinkCredentialSource,
                           clock: any PresentationClock = SystemPresentationClock(),
                           monotonic: any MonotonicClock = SystemMonotonicClock()) async throws -> ReportsOutcome {
        let endpoint = PairingEndpoint(store: MemoryPairingStore(), clock: clock)
        // No requirements: Core forbids inventing them, and no real product's exist before the S-12 pilot.
        let registry = WorkerRegistry(clock: monotonic, requirements: nil)
        let sessions = LinkSessions(endpoint: endpoint, registry: registry, clock: monotonic)
        let listener = LinkListener(manager: manager, credentials: credentials, endpoint: endpoint, clock: clock, sessions: sessions)
        let started = try await listener.start()
        defer { listener.stop() }
        let proposal = try await LinkStandIn.request(worker: standIn, port: started.port, credential: started.credential,
                                                     pin: started.fingerprint, clock: clock)
        // The code typed is the one the stand-in worked out, as a person reads it from the Worker's screen.
        guard case .success = endpoint.approve(standIn.machine, code: proposal.code) else { throw ReportsFailure.notApproved }
        /// Both lanes, `control` first, each reply checked the way a Worker checks it: one controller, start counter included.
        func dial(_ phase: ReportsPhase) async throws -> (control: LinkStandIn.Lane, bulk: LinkStandIn.Lane) {
            var lanes: [LinkStandIn.Lane] = []
            for lane in [LinkWire.control, LinkWire.bulk] {
                let opened = try await openReportLane(lane, phase: phase, port: started.port) {
                    try await LinkStandIn.Lane.openOnce(lane, worker: standIn, port: started.port, credential: started.credential,
                                                        pin: started.fingerprint, clock: clock, timeout: 10)
                }
                lanes.append(opened)
            }
            guard lanes.allSatisfy({ $0.controller == proposal.controller && $0.fingerprint == proposal.fingerprint }) else { throw ReportsFailure.lanesDisagree }
            return (lanes[0], lanes[1])
        }
        func card() -> WorkerCardRow? { registry.content().workers.first }

        var lanes = try await dial(.initial)
        guard (try? await lanes.control.send(frame(report(externalPower: false), sequence: 1))) != nil,
              await until({ card()?.power == "battery" }) else { throw ReportsFailure.notShown }

        // A Worker dials again five seconds after an interruption. The stand-in does not wait.
        lanes.control.close(); lanes.bulk.close()
        lanes = try await dial(.reconnect)
        // The controller knows this Worker's source now, so it asks for a full report. Heartbeats may come first.
        var asked: UUID?
        for _ in 0..<8 where asked == nil {
            guard let next = try? await lanes.control.frame() else { break }
            if case .requestSnapshot(let named) = next.operation, named == source { asked = next.requestID }
        }
        guard let asked else { throw ReportsFailure.notAsked }
        guard (try? await lanes.control.send(frame(report(externalPower: true), sequence: 2, inReplyTo: asked))) != nil,
              await until({ card()?.power == "external" && card()?.link == "linked" }), let shown = card() else { throw ReportsFailure.notShown }

        var content = registry.content()
        content.link = LinkContent(source: "replay", port: Int(started.port), startCounter: started.controller.epoch)
        lanes.control.close(); lanes.bulk.close()
        let name = String(standIn.machine.installationID.uuidString.lowercased().prefix(8))
        let linked = Linked(approved: true, lanes: [LinkWire.control, LinkWire.bulk, LinkWire.control, LinkWire.bulk], oneController: true,
                            reportsSent: 2, snapshotRequestsAnswered: 1, card: shown.state, reasons: shown.blockers)
        return ReportsOutcome(content: content, report: Report(worker: name, code: proposal.code, controllerFingerprint: proposal.fingerprint.sha256,
                                                              startCounter: proposal.controller.epoch, port: Int(started.port), linked: linked))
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

    struct ReportsResult {
        let report: Data
        /// The Worker cards, or nil when the replay did not reach one.
        let content: WorkerContent?
        let succeeded: Bool
        let errorKey: String?
    }
    /// `--link-replay loopback-reports`: the stand-in's report with its `linked` account, and the card its reports back.
    static func runReports(manager: LinkIdentityManager, credentials: any LinkCredentialSource,
                           clock: any PresentationClock = SystemPresentationClock(),
                           monotonic: any MonotonicClock = SystemMonotonicClock()) async -> ReportsResult {
        do {
            let outcome = try await LinkReplay.runReports(manager: manager, credentials: credentials, clock: clock, monotonic: monotonic)
            return ReportsResult(report: (try? JSONEncoder.pairing.encode(outcome.report)) ?? Data(), content: outcome.content, succeeded: true, errorKey: nil)
        } catch {
            let refusal = refusal(error)
            return ReportsResult(report: (try? JSONEncoder.pairing.encode(Refused(error: refusal.code))) ?? Data(), content: nil, succeeded: false,
                                 errorKey: refusal.key)
        }
    }
    struct Refusal: Equatable {
        /// Printed as the report's `error`.
        let code: String
        /// The catalog message for it.
        let key: String
    }
    /// Why the longer replay showed no card. No port, or the request itself failing, reads as it does
    /// for the shorter replay; a later step that did not happen names itself.
    static func refusal(_ error: any Error) -> Refusal {
        if let start = error as? LinkListener.StartFailure { return Refusal(code: start.code, key: start.messageKey) }
        if error is LinkReplay.LaneFailure { return refusal(LinkReplay.ReportsFailure.notLinked) }
        if let step = error as? LinkReplay.ReportsFailure { return Refusal(code: "standIn." + step.rawValue, key: "link.error.standInLinked") }
        return Refusal(code: "standIn", key: "link.error.standIn")
    }
}
