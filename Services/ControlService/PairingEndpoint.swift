import Foundation
import SignalboxCore

// The controller endpoint for remote Workers. It decides only whether a presented peer may speak and
// whether one frame is acceptable; it executes nothing and never approves a peer on its own.
// Core owns the frame schema and the fingerprint value. Approval comes only from the native approval
// owner (`requestApproval`/`approve`/`revoke`). Mutual TLS, certificate checks and installation
// identity are S-18: `PresentedWorker` is what the service supplies after that validation, and a
// value here proves no handshake. Fixtures claim no network trust and no installation result.

/// A reference to a credential held elsewhere (the Keychain). The material itself is never accepted,
/// stored, printed or captured.
struct CredentialReference: Codable, Equatable, Sendable, CustomStringConvertible {
    let label: String
    init?(label: String) {
        guard label.hasPrefix("keychain:") else { return nil }
        let name = label.dropFirst("keychain:".count)
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        guard (1...48).contains(name.count), name.allSatisfy({ allowed.contains($0) }) else { return nil }
        self.label = label
    }
    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        guard let parsed = CredentialReference(label: value) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "credential reference"))
        }
        self = parsed
    }
    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(label)
    }
    var description: String { "credential reference (redacted)" }
}

/// What the service presents after validating the peer's connection. Public values only.
struct PresentedWorker: Equatable, Sendable {
    let machine: MachineIdentity
    let instanceID: UUID
    let fingerprint: PublicKeyFingerprint
    var host: String { String(machine.installationID.uuidString.lowercased().prefix(8)) }
}

enum PairingState: String, Codable, Equatable, Sendable { case pending, approved, revoked }

struct PairingRecord: Codable, Equatable, Sendable {
    let machine: MachineIdentity
    let instanceID: UUID
    let fingerprint: PublicKeyFingerprint
    var state: PairingState
    /// Approval is short-lived: past this instant the peer is no longer accepted.
    var expiresAt: Date?
    var credential: CredentialReference?
}

struct PairingPolicy: Equatable, Sendable {
    var approvalLifetime: TimeInterval = 600
    /// Request IDs remembered per Worker for replay detection. When full, frames are refused rather than
    /// forgetting an ID, because a forgotten ID would let a replay through.
    var rememberedRequests = 4096
    static let standard = PairingPolicy()
}

/// Typed reasons only; copy is looked up by `messageKey` in every shipped language.
enum PairingRejection: Error, Equatable, Sendable {
    case unpaired, pendingApproval, revoked, expired, identityMismatch, pinMismatch
    case noSession, replayed, requestBudgetExhausted
    case frame(FrameRejection)
    case notWorkerOperation(ControlOperation.Kind)

    var code: String {
        switch self {
        case .unpaired: "unpaired"
        case .pendingApproval: "pending"
        case .revoked: "revoked"
        case .expired: "expired"
        case .identityMismatch: "identityMismatch"
        case .pinMismatch: "pinMismatch"
        case .noSession: "noSession"
        case .replayed: "replayed"
        case .requestBudgetExhausted: "budget"
        case .frame(let reason): "frame." + reason.rawValue
        case .notWorkerOperation: "operation"
        }
    }
    var messageKey: String {
        switch self {
        case .frame(let reason):
            switch reason {
            case .oversized: "pairing.reject.oversized"
            case .unsupportedMajor, .unsupportedMinor: "pairing.reject.version"
            default: "pairing.reject.malformed"
            }
        default: "pairing.reject." + code
        }
    }
}

protocol PairingStore: Sendable {
    func load() throws -> [PairingRecord]
    func save(_ records: [PairingRecord]) throws
}

/// Persists records as JSON. The file holds public fingerprints, state, expiry and credential
/// references, never key material.
struct FilePairingStore: PairingStore {
    let url: URL
    func load() throws -> [PairingRecord] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder.pairing.decode([PairingRecord].self, from: Data(contentsOf: url))
    }
    func save(_ records: [PairingRecord]) throws {
        let encoder = JSONEncoder.pairing
        try encoder.encode(records).write(to: url, options: .atomic)
    }
}

final class MemoryPairingStore: PairingStore, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [PairingRecord]
    private let failing: Bool
    init(_ records: [PairingRecord] = [], failing: Bool = false) { self.records = records; self.failing = failing }
    func load() throws -> [PairingRecord] { lock.lock(); defer { lock.unlock() }; return records }
    func save(_ records: [PairingRecord]) throws {
        if failing { throw CocoaError(.fileWriteUnknown) }
        lock.lock(); self.records = records; lock.unlock()
    }
}

extension JSONEncoder {
    static var pairing: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}
extension JSONDecoder {
    static var pairing: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// One outcome, redacted by construction: no request ID, fingerprint, frame bytes or credential.
struct PairingEvent: Codable, Equatable, Sendable {
    let host: String
    /// `accepted` or a `PairingRejection.code`.
    let outcome: String
    /// Set only for an accepted frame.
    let operation: String?
    let messageKey: String
}

final class PairingEndpoint: @unchecked Sendable {
    /// The one place a Worker's own messages are admitted. Everything else is controller-to-Worker.
    static let workerOperations: Set<ControlOperation.Kind> = [.capabilities, .heartbeat, .readinessSnapshot, .admissionResponse]
    static let eventLimit = 64

    private let store: any PairingStore
    private let clock: any PresentationClock
    private let policy: PairingPolicy
    private let lock = NSLock()
    private var records: [String: PairingRecord] = [:]
    private var sessions: [String: String] = [:]
    private var seen: [String: Set<UUID>] = [:]
    private var log: [PairingEvent] = []
    /// The store could not be read: nobody is trusted until the owner repairs it.
    private(set) var storeUnreadable = false

    init(store: any PairingStore, clock: any PresentationClock, policy: PairingPolicy = .standard) {
        self.store = store; self.clock = clock; self.policy = policy
        do { for record in try store.load() { records[Self.key(record.machine)] = record } }
        catch { storeUnreadable = true }
    }
    private static func key(_ machine: MachineIdentity) -> String { machine.installationID.uuidString.lowercased() }

    // MARK: Approval owner

    /// A Worker asks to pair. It stays pending, and is never accepted, until the owner approves.
    @discardableResult
    func requestApproval(_ peer: PresentedWorker, credential: CredentialReference? = nil) throws -> PairingRecord {
        lock.lock(); defer { lock.unlock() }
        guard !storeUnreadable else { throw PairingRejection.unpaired }
        if let existing = records[Self.key(peer.machine)] { return existing }
        let record = PairingRecord(machine: peer.machine, instanceID: peer.instanceID, fingerprint: peer.fingerprint,
                                   state: .pending, expiresAt: nil, credential: credential)
        try persist(inserting: record)
        return record
    }
    func approve(_ machine: MachineIdentity, lifetime: TimeInterval? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        guard var record = records[Self.key(machine)], record.state != .revoked else { throw PairingRejection.unpaired }
        record.state = .approved
        record.expiresAt = clock.now().addingTimeInterval(lifetime ?? policy.approvalLifetime)
        try persist(inserting: record)
    }
    func revoke(_ machine: MachineIdentity) throws {
        lock.lock(); defer { lock.unlock() }
        guard var record = records[Self.key(machine)] else { throw PairingRejection.unpaired }
        record.state = .revoked; record.expiresAt = nil
        sessions[Self.key(machine)] = nil
        try persist(inserting: record)
    }
    private func persist(inserting record: PairingRecord) throws {
        var next = records
        next[Self.key(record.machine)] = record
        try store.save(next.values.sorted { $0.machine.installationID.uuidString < $1.machine.installationID.uuidString })
        records = next
    }

    // MARK: Worker messages

    /// Pins a session to the approved peer. Returns nil on success, else the concrete reason (logged) when it is not approved.
    func establish(_ peer: PresentedWorker) -> PairingRejection? {
        lock.lock(); defer { lock.unlock() }
        if let reason = trustFailure(peer) {
            sessions[Self.key(peer.machine)] = nil
            record(peer, .failure(reason))
            return reason
        }
        sessions[Self.key(peer.machine)] = peer.fingerprint.sha256
        return nil
    }

    /// Trust is re-checked for every frame, so a revocation or expiry takes effect mid-session.
    func receive(_ bytes: Data, from peer: PresentedWorker) -> Result<ControlFrame, PairingRejection> {
        lock.lock(); defer { lock.unlock() }
        let machine = Self.key(peer.machine)
        let outcome: Result<ControlFrame, PairingRejection>
        if let reason = trustFailure(peer) {
            sessions[machine] = nil
            outcome = .failure(reason)
        } else if sessions[machine] != peer.fingerprint.sha256 {
            outcome = .failure(.noSession)
        } else {
            outcome = accept(bytes, machine: machine)
        }
        record(peer, outcome.map { $0.operation.kind.rawValue })
        return outcome
    }

    private func accept(_ bytes: Data, machine: String) -> Result<ControlFrame, PairingRejection> {
        let frame: ControlFrame
        do { frame = try ControlFrameCodec.decode(bytes) }
        catch { return .failure(.frame(error as? FrameRejection ?? .malformed)) }
        // A Worker never sends controller commands such as execute, cancel, pause or drain.
        guard Self.workerOperations.contains(frame.operation.kind) else {
            return .failure(.notWorkerOperation(frame.operation.kind))
        }
        var ids = seen[machine] ?? []
        guard !ids.contains(frame.requestID) else { return .failure(.replayed) }
        guard ids.count < policy.rememberedRequests else { return .failure(.requestBudgetExhausted) }
        ids.insert(frame.requestID)
        seen[machine] = ids
        return .success(frame)
    }

    private func trustFailure(_ peer: PresentedWorker) -> PairingRejection? {
        guard !storeUnreadable, let record = records[Self.key(peer.machine)] else { return .unpaired }
        switch record.state {
        case .pending: return .pendingApproval
        case .revoked: return .revoked
        case .approved:
            guard let expiry = record.expiresAt, clock.now() < expiry else { return .expired }
            guard record.instanceID == peer.instanceID else { return .identityMismatch }
            guard record.fingerprint == peer.fingerprint else { return .pinMismatch }
            return nil
        }
    }

    private func record(_ peer: PresentedWorker, _ outcome: Result<String?, PairingRejection>) {
        let event: PairingEvent
        switch outcome {
        case .success(let operation):
            event = PairingEvent(host: peer.host, outcome: "accepted", operation: operation, messageKey: "pairing.accepted")
        case .failure(let reason):
            event = PairingEvent(host: peer.host, outcome: reason.code, operation: nil, messageKey: reason.messageKey)
        }
        log.append(event)
        if log.count > Self.eventLimit { log.removeFirst(log.count - Self.eventLimit) }
    }

    // MARK: Presentation

    var events: [PairingEvent] { lock.lock(); defer { lock.unlock() }; return log }
    func content() -> PairingContent {
        lock.lock(); defer { lock.unlock() }
        return PairingContent(records: Array(records.values), events: log, now: clock.now(), storeUnreadable: storeUnreadable)
    }
}

/// What the pairing view renders and what `--capture-format inspector-json` exports. Public values only.
struct PairingContent: Codable, Equatable {
    struct Row: Codable, Equatable, Identifiable {
        var id: String { host }
        let host: String
        /// `pending`, `approved`, `expired` or `revoked`.
        let state: String
        let expiresInSeconds: Int?
        let hasCredentialReference: Bool
        /// First twelve characters of the public fingerprint.
        let fingerprint: String
    }
    var workers: [Row]
    var events: [PairingEvent]
    var storeUnreadable: Bool
    /// This Mac's own link identity, when the panel was asked for it (S-19). A replay claims none.
    var identity: LinkIdentityContent? = nil
    init(records: [PairingRecord], events: [PairingEvent], now: Date, storeUnreadable: Bool = false) {
        self.events = events; self.storeUnreadable = storeUnreadable
        workers = records.map { record in
            let remaining = record.expiresAt.map { Int($0.timeIntervalSince(now).rounded(.down)) }
            let expired = record.state == .approved && (remaining ?? 0) <= 0
            return Row(host: String(record.machine.installationID.uuidString.lowercased().prefix(8)),
                       state: expired ? "expired" : record.state.rawValue,
                       expiresInSeconds: record.state == .approved && !expired ? remaining : nil,
                       hasCredentialReference: record.credential != nil,
                       fingerprint: String(record.fingerprint.sha256.prefix(12)))
        }.sorted { $0.host < $1.host }
    }
    func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
}
