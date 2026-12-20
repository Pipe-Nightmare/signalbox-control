import CryptoKit
import Foundation
import Network
import Security
import SignalboxCore

// The Studio's listener for Worker links (S-20). Mutual TLS 1.3 only: a caller with no certificate,
// an unusable one or an older TLS never gets as far as an introduction, and there is no plain
// listener. The Worker speaks first; only its pairing request (`enrollment`) is answered. Since B-11
// that request is four messages: the Worker commits to a nonce, this Mac names itself with its S-19
// identity and commits to its own, the Worker reveals, then this Mac reveals. Neither side sees the
// other's nonce before it is bound to its own, and the code covers both public keys. The request
// becomes a pending row carrying the code the Worker shows for the same exchange. It approves
// nothing. No message here can run a command.
// A listener given `LinkSessions` (S-22) also answers `control` and `bulk`, for an approved Worker
// only, with the same identity on both, and hands the open lanes to it. Without one it answers
// pairing requests and nothing else.
// The Worker's half is the contract: signalbox-worker `docs/INSTALLATION.md`, endpoint contract.

// MARK: - Wire

/// A Worker's introduction, exactly as it sends it.
struct WorkerIntroduction: Codable, Equatable, Sendable {
    /// Who is calling. `machine` is the one this Worker's readiness reports carry.
    struct Worker: Codable, Equatable, Sendable {
        let machine: MachineIdentity
        let instanceID: UUID
    }
    let version: Int
    let lane: String
    /// A working lane's fresh nonce. Absent from a pairing request.
    let nonce: Data?
    /// A pairing request's commitment: SHA-256 of the nonce the Worker reveals third. Absent elsewhere.
    let commitment: Data?
    let worker: Worker
    /// An introduction on a working lane.
    init(version: Int = 1, lane: String, nonce: Data, worker: Worker) {
        self.version = version; self.lane = lane; self.nonce = nonce; commitment = nil; self.worker = worker
    }
    /// A pairing request.
    init(version: Int = 1, enrollment commitment: Data, worker: Worker) {
        self.version = version; lane = LinkWire.enrollment; nonce = nil; self.commitment = commitment; self.worker = worker
    }
}

/// The reply on a working lane: exactly these four keys in Foundation's default JSON coding. The
/// Worker re-encodes what it reads and refuses any difference, so nothing may be added, renamed or
/// reformatted here. The same holds for the three enrollment messages below.
struct ControllerHello: Codable, Equatable, Sendable {
    let version: Int
    let controller: ControllerIdentity
    let workerNonce: Data
    let controllerNonce: Data
}

/// A pairing request's second message: this Mac's identity, the Worker's commitment echoed and this
/// Mac's own commitment, sent before it has seen the Worker's nonce.
struct ControllerCommitment: Codable, Equatable, Sendable {
    let version: Int
    let controller: ControllerIdentity
    let workerCommitment: Data
    let controllerCommitment: Data
}
/// The third: the Worker's nonce, which must hash to the commitment it introduced itself with.
struct WorkerReveal: Codable, Equatable, Sendable {
    let workerNonce: Data
}
/// The fourth: this Mac's nonce, which the Worker checks against the commitment it was sent.
struct ControllerReveal: Codable, Equatable, Sendable {
    let controllerNonce: Data
}

/// Why the listener answered nobody, or closed a lane it had answered. Typed; copy is looked up by
/// `messageKey` in every shipped language.
enum LinkRefusal: String, Error, Equatable, Sendable, CaseIterable {
    /// The secure connection was never made.
    case noCertificate, tlsVersion, certificate, handshake
    /// The caller was not heard out.
    case timedOut, busy
    /// The introduction itself.
    case oversized, malformed, version, unknownLane, unnamedWorker
    /// A well-formed introduction for a lane this listener does not answer.
    case laneNotServed
    /// `bulk` from a Worker with no open `control`.
    case laneOrder
    /// An open link closed from this side: bytes arrived on `bulk`, which nothing reads yet, or the
    /// Worker sent nothing for too long.
    case bulkNotServed, silent

    var code: String { "link." + rawValue }
    var messageKey: String { "link.refused." + rawValue }
    /// The log entry. `host` is empty until a Worker has named itself; nothing the caller sent is copied.
    func event(host: String = "") -> PairingEvent {
        PairingEvent(host: host, outcome: code, operation: nil, messageKey: messageKey)
    }
    /// What a failed handshake was, as far as the system says.
    init(handshake error: NWError) {
        guard case .tls(let status) = error else { self = .handshake; return }
        switch status {
        case errSSLCertificateRequired: self = .noCertificate
        case errSSLPeerProtocolVersion: self = .tlsVersion
        case errSSLBadCert: self = .certificate
        default: self = .handshake
        }
    }
}

enum LinkWire {
    /// An introduction, and its reply, are at most this many bytes of JSON.
    static let helloLimit = 4096
    static let nonceBytes = 32
    static let commitmentBytes = 32
    static let enrollment = "enrollment"
    static let control = "control"
    static let bulk = "bulk"
    static let lanes: Set<String> = [enrollment, control, bulk]

    /// A message as sent: a 4-byte big-endian byte count, then that many bytes.
    static func framed(_ payload: Data) -> Data {
        let count = UInt32(payload.count)
        return Data([UInt8(count >> 24), UInt8((count >> 16) & 255), UInt8((count >> 8) & 255), UInt8(count & 255)]) + payload
    }
    static func count(header: Data) -> Int { header.reduce(0) { ($0 << 8) | Int($1) } }
    static func nonce() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<nonceBytes).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    /// Reads an introduction, naming the first thing wrong with it. The version is judged first, so a
    /// later version's different shape is reported as its version and not as damage.
    static func introduction(_ payload: Data) -> Result<WorkerIntroduction, LinkRefusal> {
        struct Version: Decodable { let version: Int }
        struct Lane: Decodable { let lane: String }
        struct Named: Decodable { let worker: WorkerIntroduction.Worker }
        let decoder = JSONDecoder()
        guard let version = try? decoder.decode(Version.self, from: payload) else { return .failure(.malformed) }
        guard version.version == 1 else { return .failure(.version) }
        guard let lane = try? decoder.decode(Lane.self, from: payload) else { return .failure(.malformed) }
        guard lanes.contains(lane.lane) else { return .failure(.unknownLane) }
        guard (try? decoder.decode(Named.self, from: payload)) != nil else { return .failure(.unnamedWorker) }
        guard let hello = try? decoder.decode(WorkerIntroduction.self, from: payload), matches(payload, hello) else { return .failure(.malformed) }
        // A pairing request carries a commitment and no nonce; a working lane a nonce and no commitment.
        if hello.lane == enrollment {
            guard hello.nonce == nil, hello.commitment?.count == commitmentBytes else { return .failure(.malformed) }
        } else {
            guard hello.commitment == nil, hello.nonce?.count == nonceBytes else { return .failure(.malformed) }
        }
        return .success(hello)
    }
    /// The Worker's reveal, when it is exactly one 32-byte nonce whose SHA-256 is `commitment`.
    static func reveal(_ payload: Data, committed commitment: Data) -> Data? {
        guard let reveal = try? JSONDecoder().decode(WorkerReveal.self, from: payload), matches(payload, reveal),
              reveal.workerNonce.count == nonceBytes, LinkCode.commitment(reveal.workerNonce) == commitment else { return nil }
        return reveal.workerNonce
    }
    /// True when `payload` holds exactly what `value` encodes to: no other key, type or spelling.
    static func matches<Value: Encodable>(_ payload: Data, _ value: Value) -> Bool {
        guard let original = try? JSONSerialization.jsonObject(with: payload) as? NSDictionary,
              let canonical = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? NSDictionary else { return false }
        return original == canonical
    }
}

enum LinkCode {
    /// What each side sends before its nonce (B-11): SHA-256 of the 32 nonce bytes.
    static func commitment(_ nonce: Data) -> Data { Data(SHA256.hash(data: nonce)) }
    /// The eight characters both Macs show for one exchange: the first four bytes of SHA-256 over the
    /// Worker's nonce, the controller's nonce, the Worker's lower-case hexadecimal public-key
    /// fingerprint as UTF-8, then the controller's, in upper-case hexadecimal. Both nonces were
    /// committed before either was revealed. A comparison aid, never a credential.
    static func derive(workerNonce: Data, controllerNonce: Data, worker: PublicKeyFingerprint, controller: PublicKeyFingerprint) -> String {
        var hash = SHA256()
        hash.update(data: workerNonce); hash.update(data: controllerNonce)
        hash.update(data: Data(worker.sha256.utf8)); hash.update(data: Data(controller.sha256.utf8))
        return hash.finalize().prefix(4).map { String(format: "%02X", $0) }.joined()
    }
}

// MARK: - Certificates

enum LinkPeer {
    /// The public-key fingerprint of the leaf in `trust`, when that leaf is valid at `date` as its own
    /// anchor under the basic X.509 policy. No system authority, network fetch or host name takes part:
    /// a valid unknown key earns a pairing request and nothing else. Fingerprinted by S-19's rule.
    static func fingerprint(_ trust: SecTrust, at date: Date) -> PublicKeyFingerprint? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
              let key = SecCertificateCopyKey(leaf), let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data?,
              let fingerprint = LinkCertificate.fingerprint(publicKey: bytes),
              SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetVerifyDate(trust, date as CFDate) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else { return nil }
        return fingerprint
    }
    static func fingerprint(_ certificate: SecCertificate, at date: Date) -> PublicKeyFingerprint? {
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(certificate, SecPolicyCreateBasicX509(), &trust) == errSecSuccess, let trust else { return nil }
        return fingerprint(trust, at: date)
    }
    /// The certificate the other end presented on an established TLS connection.
    static func leaf(_ connection: NWConnection) -> SecCertificate? {
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return nil }
        var chain: [SecCertificate] = []
        sec_protocol_metadata_access_peer_certificate_chain(metadata.securityProtocolMetadata) {
            chain.append(sec_certificate_copy_ref($0).takeRetainedValue())
        }
        return chain.first
    }
}

/// Where a TLS identity comes from: a reference the system signs with in place. Never key bytes.
protocol LinkCredentialSource: Sendable {
    /// The certificate and private key stored under `label`, or nil when there is no such pair.
    func identity(label: String) throws -> SecIdentity?
}

extension SystemLinkKeychain: LinkCredentialSource {
    /// Finds the one certificate under the label and pairs it with its key where the key lives.
    /// Finding it uses no private key; using it later is the Keychain's decision, never a prompt
    /// answered here (see `refusePrompts`).
    func identity(label: String) throws -> SecIdentity? {
        var found: CFTypeRef?
        let query = searching([kSecClass: kSecClassCertificate, kSecAttrLabel: label, kSecReturnRef: true, kSecMatchLimit: kSecMatchLimitAll])
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let items = found as? [AnyObject] else { throw LinkKeychainFailure.status(status) }
        guard items.count <= 1 else { throw LinkKeychainFailure.ambiguous }
        guard let certificate = items.first else { return nil }
        var identity: SecIdentity?
        let made = SecIdentityCreateWithCertificate(target, certificate as! SecCertificate, &identity)
        guard made == errSecSuccess else { throw LinkKeychainFailure.status(made) }
        return identity
    }
}

// MARK: - Listener

/// The listener a pairing panel's rows came through. Public values only.
struct LinkContent: Codable, Equatable {
    /// `replay`: this Mac dialled its own listener on loopback. No other source exists yet.
    let source: String
    let port: Int
    /// The controller start this listener presents: Core's controller epoch.
    let startCounter: UInt64
}

/// Resumes a continuation once, whichever callback gets there first.
final class LinkOnce<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    init(_ continuation: CheckedContinuation<Value, Error>) { self.continuation = continuation }
    func finish(_ result: Result<Value, Error>) {
        lock.lock(); let pending = continuation; continuation = nil; lock.unlock()
        pending?.resume(with: result)
    }
}

final class LinkListener: @unchecked Sendable {
    struct Limits: Equatable, Sendable {
        /// A caller has this long to finish its handshake and its introduction.
        var introductionSeconds: TimeInterval = 10
        /// Callers heard at once; the next is closed unheard.
        var connections = 16
    }
    /// Why no port was opened. Each is a concrete setup state with its own catalog message.
    enum StartFailure: Error, Equatable, Sendable {
        case identityNotReady(LinkIdentitySetup)
        /// No certificate and key answer to the label, or the Keychain would not say.
        case credentialUnavailable
        /// The stored pair is not the identity this Mac reports.
        case credentialMismatch
        case notCounted(LinkIdentityError)
        case notListening

        var code: String {
            switch self {
            case .identityNotReady: "identityNotReady"
            case .credentialUnavailable: "credentialUnavailable"
            case .credentialMismatch: "credentialMismatch"
            case .notCounted: "notCounted"
            case .notListening: "notListening"
            }
        }
        var messageKey: String { "link.error." + code }
    }
    struct Started {
        let port: UInt16
        /// The identity every reply of this start carries; its epoch is the new start count.
        let controller: ControllerIdentity
        let fingerprint: PublicKeyFingerprint
        let credential: SecIdentity
    }
    /// Which of this Mac's addresses a listener answers on.
    enum Bind: Equatable, Sendable {
        /// This Mac only: every replay and every test.
        case loopback
        /// Every address this Mac has, IPv4 and IPv6, so another Mac on the same network can dial it.
        /// Only the live link (S-23) asks for it. Mutual TLS is still the only thing answered there.
        case network
    }
    private struct Session {
        let controller: ControllerIdentity
        let fingerprint: PublicKeyFingerprint
    }
    private final class Caller {
        let connection: NWConnection
        /// The handshake finished: from here a failure is the caller going away, not a refused handshake.
        var connected = false
        init(_ connection: NWConnection) { self.connection = connection }
    }

    private let manager: LinkIdentityManager
    private let credentials: any LinkCredentialSource
    private let endpoint: PairingEndpoint
    private let clock: any PresentationClock
    private let port: UInt16
    private let bind: Bind
    private let limits: Limits
    /// The approved Workers' open lanes, when this listener answers them.
    private let sessions: LinkSessions?
    /// What a restart reopens (B-51): the started listener's TLS options, its session and the port it got.
    private struct Opened {
        let tls: NWProtocolTLS.Options
        let session: Session
        let port: UInt16
    }
    /// One NWListener's way to ready. Touched only on `queue`.
    private final class Opening: @unchecked Sendable { var ready = false }
    private let queue = DispatchQueue(label: "com.signalbox.control.link", qos: .userInitiated)
    // Touched only on `queue`.
    private var listener: NWListener?
    private var callers: [ObjectIdentifier: Caller] = [:]
    private var opened: Opened?
    /// Set by `stop`, cleared by `start`: a restart after a stop opens nothing.
    private var closed = false
    /// Told when a started listener stops listening by itself.
    private var lost: (@Sendable () -> Void)?

    /// `port` 0 asks the system for a free one. The listener binds this Mac's loopback address only,
    /// unless the live link (S-23) asks for `.network` so that another Mac can reach it. `sessions` must
    /// be built on the same `endpoint`; without it the working lanes are refused for every peer.
    init(manager: LinkIdentityManager, credentials: any LinkCredentialSource, endpoint: PairingEndpoint,
         clock: any PresentationClock, port: UInt16 = 0, bind: Bind = .loopback, limits: Limits = Limits(), sessions: LinkSessions? = nil) {
        self.manager = manager; self.credentials = credentials; self.endpoint = endpoint
        self.clock = clock; self.port = port; self.bind = bind; self.limits = limits; self.sessions = sessions
    }
    deinit { listener?.cancel() }

    /// TLS 1.3 at least, this Mac's identity, and a client certificate that must pass `verify`.
    static func tls(local: sec_identity_t, queue: DispatchQueue, verify: @escaping (SecTrust) -> Bool) -> NWProtocolTLS.Options {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local)
        sec_protocol_options_set_peer_authentication_required(tls.securityProtocolOptions, true)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            complete(verify(sec_trust_copy_ref(trust).takeRetainedValue()))
        }, queue)
        return tls
    }
    /// TLS over TCP, bound to loopback unless `.network` is asked for, which names no local address
    /// and so answers on all of them. There is no parameter set without TLS.
    static func parameters(tls: NWProtocolTLS.Options, port: UInt16, bind: Bind = .loopback) -> NWParameters {
        let parameters = NWParameters(tls: tls, tcp: .init())
        if bind == .loopback {
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        }
        return parameters
    }
    /// The listener for those parameters. A loopback bind carries its port in its local endpoint.
    static func listener(tls: NWProtocolTLS.Options, port: UInt16, bind: Bind) -> NWListener? {
        let parameters = Self.parameters(tls: tls, port: port, bind: bind)
        if bind == .loopback { return try? NWListener(using: parameters) }
        return try? NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? .any)
    }

    /// What one state of an NWListener means. Before it was ready, `.waiting` is a start failure like
    /// `.failed` (a port in use, most likely, or no network); a start never waits. After it was ready,
    /// either means the listener was lost and must be restarted (B-51).
    enum Outcome: Equatable { case ready, notListening, lost, none }
    static func outcome(of state: NWListener.State, wasReady: Bool) -> Outcome {
        switch state {
        case .ready: wasReady ? .none : .ready
        case .failed, .waiting: wasReady ? .lost : .notListening
        case .cancelled: wasReady ? .none : .notListening
        default: .none
        }
    }

    /// Opens the port, or says why not. Nothing is opened without S-19's identity and its own key,
    /// and every start is counted before a caller can be answered. `lost` is told, on the listener's
    /// queue, when the started listener later stops listening by itself; `restart` opens it again.
    func start(lost: (@Sendable () -> Void)? = nil) async throws -> Started {
        let identity: LinkIdentity
        switch manager.status() {
        case .ready(let ready): identity = ready
        case .setupNeeded(let setup): throw StartFailure.identityNotReady(setup)
        }
        guard let credential = try? credentials.identity(label: manager.label) else { throw StartFailure.credentialUnavailable }
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(credential, &certificate) == errSecSuccess, let certificate,
              LinkCertificate.publicKey(of: SecCertificateCopyData(certificate) as Data).flatMap(LinkCertificate.fingerprint(publicKey:)) == identity.fingerprint,
              let local = sec_identity_create(credential) else { throw StartFailure.credentialMismatch }
        let controller: ControllerIdentity
        do { controller = try manager.beginStart() }
        catch { throw StartFailure.notCounted(error as? LinkIdentityError ?? .notReady) }

        let clock = self.clock
        let tls = Self.tls(local: local, queue: queue) { LinkPeer.fingerprint($0, at: clock.now()) != nil }
        let session = Session(controller: controller, fingerprint: identity.fingerprint)
        let opened = try await listen(tls: tls, port: port, session: session, first: true, lost: lost)
        return Started(port: opened, controller: controller, fingerprint: identity.fingerprint, credential: credential)
    }

    /// Opens the port again after the started listener was lost (B-51): the same TLS identity, controller
    /// start, port and open lanes, so nothing is counted, re-paired or closed. Refused while a listener is
    /// open, before a start and after `stop`, so there is never a second listener.
    func restart() async throws -> UInt16 {
        let reopen: Opened? = queue.sync { closed || listener != nil ? nil : opened }
        guard let reopen else { throw StartFailure.notListening }
        return try await listen(tls: reopen.tls, port: reopen.port, session: reopen.session, first: false, lost: nil)
    }

    /// One NWListener, ready on its port or refused. Only the first start begins the sessions' heartbeat.
    private func listen(tls: NWProtocolTLS.Options, port: UInt16, session: Session, first: Bool,
                        lost: (@Sendable () -> Void)?) async throws -> UInt16 {
        guard let listener = Self.listener(tls: tls, port: port, bind: bind) else { throw StartFailure.notListening }
        let sessions = self.sessions, queue = self.queue
        return try await withCheckedThrowingContinuation { continuation in
            let once = LinkOnce(continuation)
            let opening = Opening()
            listener.stateUpdateHandler = { [weak self] state in
                switch Self.outcome(of: state, wasReady: opening.ready) {
                case .ready:
                    opening.ready = true
                    let port = listener.port?.rawValue ?? 0
                    if first { sessions?.begin(on: queue) }
                    self?.opened = Opened(tls: tls, session: session, port: port)
                    once.finish(.success(port))
                case .notListening:
                    // A port already in use, most likely. Nothing stays half-open, or in the way of the next try.
                    listener.cancel()
                    if self?.listener === listener { self?.listener = nil }
                    once.finish(.failure(StartFailure.notListening))
                case .lost:
                    // A network change, most likely. Callers being heard and open lanes are their own connections and stay.
                    listener.cancel()
                    self?.lose(listener)
                case .none: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                self.accept(connection, session)
            }
            queue.async {
                if first { self.closed = false; self.lost = lost }
                // A restart that a stop or another listener overtook opens nothing.
                guard first || (!self.closed && self.listener == nil) else { once.finish(.failure(StartFailure.notListening)); return }
                self.listener = listener
                listener.start(queue: queue)
            }
        }
    }

    /// The current listener was lost: forget it and say so once. A late state of an older listener changes nothing.
    private func lose(_ listener: NWListener) {
        guard self.listener === listener else { return }
        self.listener = nil
        lost?()
    }

    /// Called only by the service actor. Admit on the listener queue before the
    /// actor can process a drain, with no suspension between the two decisions.
    func assign(_ job: UnitJob, receipt: ProductAcknowledgement, policy: any RemoteOptInSource,
                pending: PendingUnit? = nil) throws -> UnitRun {
        try queue.sync {
            guard let sessions else { throw DispatchRefusal.deliveryFailed }
            return try sessions.assign(job, receipt: receipt, policy: policy, pending: pending)
        }
    }

    /// Called only by the service actor once the run's owner is done with it (B-34): the link lets its unit go.
    func release(_ run: UnitRun) {
        queue.sync { sessions?.release(run) }
    }

    /// Whether the Worker's link still carries a unit (B-34).
    func carriesUnit(for worker: MachineIdentity) -> Bool {
        queue.sync { sessions?.carriesUnit(for: worker) ?? false }
    }

    /// Call after preparing the package off the listener queue. No admission or order is implied.
    func deliver(_ package: PairedPackage, to worker: MachineIdentity,
                 report: @escaping @Sendable (DeliveryEvent) -> Void) {
        queue.async {
            guard let sessions = self.sessions else { report(.refused); return }
            sessions.deliver(package, to: worker, report: report)
        }
    }

    /// Tests only (B-51): hands `state` to the open listener's own state handler, as Network does after a
    /// network change, so a test can fail a started listener without changing any real network.
    func simulate(_ state: NWListener.State) {
        queue.async { self.listener?.stateUpdateHandler?(state) }
    }

    /// Closes the port, every caller still being heard and every Worker's open lanes.
    func stop() {
        queue.async {
            self.closed = true
            self.listener?.cancel(); self.listener = nil
            self.sessions?.end()
            let open = self.callers.values.map(\.connection)
            self.callers = [:]
            open.forEach { $0.cancel() }
        }
    }

    private func accept(_ connection: NWConnection, _ session: Session) {
        guard callers.count < limits.connections else {
            endpoint.note(LinkRefusal.busy.event())
            connection.cancel()
            return
        }
        let caller = Caller(connection)
        callers[ObjectIdentifier(connection)] = caller
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                caller.connected = true
                self?.hear(connection, session)
            case .failed(let error), .waiting(let error):
                // Before the handshake finished this is the handshake's own failure; after it, a caller that went away.
                self?.end(connection, caller.connected ? .malformed : LinkRefusal(handshake: error))
            default: break
            }
        }
        queue.asyncAfter(deadline: .now() + limits.introductionSeconds) { [weak self] in self?.end(connection, .timedOut) }
        connection.start(queue: queue)
    }

    /// Closes a caller once. A refusal is logged with fixed vocabulary; an answered caller leaves a row instead.
    private func end(_ connection: NWConnection, _ refusal: LinkRefusal?, host: String = "") {
        guard callers.removeValue(forKey: ObjectIdentifier(connection)) != nil else { return }
        if let refusal { endpoint.note(refusal.event(host: host)) }
        connection.cancel()
    }

    /// Reads one introduction: the header first, so an oversized one is refused before any of it is read.
    private func hear(_ connection: NWConnection, _ session: Session) {
        guard let leaf = LinkPeer.leaf(connection), let peer = LinkPeer.fingerprint(leaf, at: clock.now()) else {
            end(connection, .certificate)
            return
        }
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, _ in
            guard let self else { return }
            guard let header, header.count == 4 else { self.end(connection, .malformed); return }
            let count = LinkWire.count(header: header)
            guard count <= LinkWire.helloLimit else { self.end(connection, .oversized); return }
            guard count > 0 else { self.end(connection, .malformed); return }
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] payload, _, _, _ in
                guard let self else { return }
                guard let payload, payload.count == count else { self.end(connection, .malformed); return }
                self.answer(connection, session, peer: peer, payload: payload)
            }
        }
    }

    private func answer(_ connection: NWConnection, _ session: Session, peer: PublicKeyFingerprint, payload: Data) {
        let hello: WorkerIntroduction
        switch LinkWire.introduction(payload) {
        case .failure(let refusal): end(connection, refusal); return
        case .success(let value): hello = value
        }
        let worker = PresentedWorker(machine: hello.worker.machine, instanceID: hello.worker.instanceID, fingerprint: peer)
        guard hello.lane == LinkWire.enrollment else { serve(connection, session, worker: worker, hello: hello); return }
        // `LinkWire.introduction` admits a pairing request only with its commitment.
        guard let workerCommitment = hello.commitment else { end(connection, .malformed); return }
        // This Mac commits to its nonce before it has seen the Worker's, and reveals it only after the
        // Worker has revealed one that matches its own commitment, so neither side can steer the code.
        let nonce = LinkWire.nonce()
        let commitment = ControllerCommitment(version: 1, controller: session.controller, workerCommitment: workerCommitment,
                                              controllerCommitment: LinkCode.commitment(nonce))
        guard let committed = try? JSONEncoder().encode(commitment) else { end(connection, nil); return }
        connection.send(content: LinkWire.framed(committed), completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil { self.end(connection, .malformed); return }
            self.message(connection) { [weak self] payload in
                guard let self else { return }
                // A reveal that is damaged, or is not the nonce the Worker committed to, earns nothing.
                guard let workerNonce = LinkWire.reveal(payload, committed: workerCommitment) else { self.end(connection, .malformed); return }
                let code = LinkCode.derive(workerNonce: workerNonce, controllerNonce: nonce, worker: peer, controller: session.fingerprint)
                // The endpoint decides, and logs its own refusals; a refused caller is closed without this Mac's nonce.
                guard case .success = self.endpoint.enroll(worker, code: code),
                      let revealed = try? JSONEncoder().encode(ControllerReveal(controllerNonce: nonce)) else {
                    self.end(connection, nil)
                    return
                }
                connection.send(content: LinkWire.framed(revealed), completion: .contentProcessed { [weak self] _ in self?.end(connection, nil) })
            }
        })
    }

    /// Reads one more framed message of at most `helloLimit` bytes from a caller still being heard.
    private func message(_ connection: NWConnection, then body: @escaping (Data) -> Void) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, _ in
            guard let self else { return }
            guard let header, header.count == 4 else { self.end(connection, .malformed); return }
            let count = LinkWire.count(header: header)
            guard count <= LinkWire.helloLimit else { self.end(connection, .oversized); return }
            guard count > 0 else { self.end(connection, .malformed); return }
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] payload, _, _, _ in
                guard let self else { return }
                guard let payload, payload.count == count else { self.end(connection, .malformed); return }
                body(payload)
            }
        }
    }

    /// A working lane. A refused caller is closed without a reply, so none of its frames is ever read.
    /// An answered one gets the same controller identity on `control` and on `bulk`, start counter
    /// included, which is what the Worker requires before it uses either.
    private func serve(_ connection: NWConnection, _ session: Session, worker: PresentedWorker, hello: WorkerIntroduction) {
        // Without sessions only pairing requests are answered, for every peer, paired or not.
        guard let sessions else { end(connection, .laneNotServed, host: worker.host); return }
        switch sessions.admit(hello.lane, worker) {
        case .served: break
        // The endpoint decided, and logged its own refusal.
        case .unapproved: end(connection, nil); return
        case .refused(let refusal): end(connection, refusal, host: worker.host); return
        }
        // `LinkWire.introduction` admits a working lane only with its nonce.
        guard let workerNonce = hello.nonce else { end(connection, .malformed, host: worker.host); return }
        let reply = ControllerHello(version: 1, controller: session.controller, workerNonce: workerNonce, controllerNonce: LinkWire.nonce())
        guard let bytes = try? JSONEncoder().encode(reply) else { end(connection, nil); return }
        connection.send(content: LinkWire.framed(bytes), completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil { self.end(connection, nil); return }
            // No longer a caller being heard: the lane is the sessions' to hold. One closed meanwhile stays closed.
            guard self.callers.removeValue(forKey: ObjectIdentifier(connection)) != nil else { return }
            sessions.open(hello.lane, connection, for: worker, controller: session.controller)
        })
    }
}
