import Foundation
import SignalboxCore

// The controller endpoint for remote Workers. It decides only whether a presented peer may speak and
// whether one frame is acceptable; it executes nothing and never approves a peer on its own.
// Core owns the frame schema and the fingerprint value. Approval comes only from the owner typing the
// code a person read from the Worker's screen (`approve`, S-21): there is no approval without a code,
// and an approved Worker stays paired until `revoke`. Records, each open request's code and its lapse
// time live in the store, which is re-read before every decision and changed only as one locked
// read-change-save step, so a second process can approve or revoke and this one sees it at once.
// `PresentedWorker` is what a transport supplies after its own validation: the link listener (S-20)
// after mutual TLS and the Worker's introduction, or a fixture, which claims no network trust. A
// value here proves no handshake by itself.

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

/// One pairing request a Worker made over the link: the code both Macs show for it, when it lapses
/// and how many wrong codes were typed against it. A comparison aid, never a credential. It is kept
/// in the store beside its record, so a second process can approve it and a restart keeps it.
struct PairingRequest: Codable, Equatable, Sendable {
    let code: String
    /// A whole second, which is what the store file holds.
    let lapsesAt: Date
    var wrongCodes = 0
}

/// One Worker as the store holds it. An approved record has no expiry: only its request is
/// short-lived, and the pin lasts until it is revoked.
struct PairingRecord: Codable, Equatable, Sendable {
    let machine: MachineIdentity
    let instanceID: UUID
    let fingerprint: PublicKeyFingerprint
    var state: PairingState
    var credential: CredentialReference?
    /// The Worker's latest request while there is one. The code that approves a Worker is used up
    /// with it; an approved Worker asking again carries a new one for its own screen's comparison.
    var request: PairingRequest?
}

struct PairingPolicy: Equatable, Sendable {
    /// How long a Worker's request stays open: the Worker's own window for approving its half.
    var requestLifetime: TimeInterval = 120
    /// Wrong codes one request allows. The last of them ends it and the Worker has to ask again.
    var codeAttempts = 3
    /// Unapproved requests kept at once. Any caller with a certificate can make one, so the store is
    /// bounded: a lapsed one gives way to a new caller, a full set of open ones refuses the next.
    var pendingRequests = 8
    /// How many of a Worker's most recent accepted frames have their request ID remembered, so the same
    /// frame sent again is refused. The oldest is let go of when a new one is taken: a Worker is never
    /// refused for having stayed linked, and a frame older than these is not recognised (B-03). At
    /// least the frame just taken is always remembered.
    var rememberedRequests = 4096
    static let standard = PairingPolicy()
}

/// Typed reasons only; copy is looked up by `messageKey` in every shipped language.
enum PairingRejection: Error, Equatable, Sendable {
    case unpaired, pendingApproval, revoked, identityMismatch, pinMismatch
    case noSession, replayed
    /// A pairing request that was not answered: too many are open, or it could not be saved.
    case requestsFull, notRecorded
    case frame(FrameRejection)
    case notWorkerOperation(ControlOperation.Kind)

    var code: String {
        switch self {
        case .unpaired: "unpaired"
        case .pendingApproval: "pending"
        case .revoked: "revoked"
        case .identityMismatch: "identityMismatch"
        case .pinMismatch: "pinMismatch"
        case .noSession: "noSession"
        case .replayed: "replayed"
        case .requestsFull: "requestsFull"
        case .notRecorded: "notRecorded"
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

/// Why a typed code approved nothing, or a named Worker was not revoked. Typed reasons only; copy is
/// looked up by `messageKey` in every shipped language. None of them carries the request's own code.
enum ApprovalRefusal: Error, Equatable, Sendable {
    case unknownWorker, ambiguousWorker
    /// Nothing was typed. It is not counted as a wrong code.
    case codeMissing
    /// Not this request's code. `attemptsLeft` more wrong codes and the request ends.
    case codeMismatch(attemptsLeft: Int)
    /// The last allowed wrong code was this one, or an earlier one: the Worker has to ask again.
    case requestEnded
    /// The request's window ran out, or no request with a code is behind the record.
    case requestLapsed
    /// The Worker is approved already; the code that did it approves nothing more.
    case alreadyApproved
    case workerRevoked
    case storeUnreadable, notRecorded

    var code: String {
        switch self {
        case .unknownWorker: "unknownWorker"
        case .ambiguousWorker: "ambiguousWorker"
        case .codeMissing: "codeMissing"
        case .codeMismatch: "codeMismatch"
        case .requestEnded: "requestEnded"
        case .requestLapsed: "requestLapsed"
        case .alreadyApproved: "alreadyApproved"
        case .workerRevoked: "workerRevoked"
        case .storeUnreadable: "storeUnreadable"
        case .notRecorded: "notRecorded"
        }
    }
    var messageKey: String { self == .storeUnreadable ? "pairing.store.unreadable" : "pairing.approval." + code }
}

enum PairingStoreFailure: Error, Equatable, Sendable { case unreadable, notSaved }

protocol PairingStore: Sendable {
    func load() throws -> [PairingRecord]
    func save(_ records: [PairingRecord]) throws
    /// Reads the records, changes them and saves them as one step that no other writer of the same
    /// store can come between. Nothing is saved when the records cannot be read, when `change`
    /// throws or when it changes nothing.
    func update<T>(_ change: (inout [PairingRecord]) throws -> T) throws -> T
}
extension PairingStore {
    /// Enough for a store only one endpoint writes. One that others share supplies a locked step.
    func update<T>(_ change: (inout [PairingRecord]) throws -> T) throws -> T { try readChangeSave(self, change) }
}
private func readChangeSave<T>(_ store: some PairingStore, _ change: (inout [PairingRecord]) throws -> T) throws -> T {
    let before: [PairingRecord]
    do { before = try store.load() } catch { throw PairingStoreFailure.unreadable }
    var after = before
    let value = try change(&after)
    if after != before {
        do { try store.save(after) } catch { throw PairingStoreFailure.notSaved }
    }
    return value
}

/// Persists records as JSON. The file holds public fingerprints, state, each open request's code and
/// lapse time, and credential references; never key material. No file yet is no pairing yet; a file
/// that does not read whole is unreadable, never empty. Writers in any process take turns on an
/// exclusive lock held on `<file>.lock`, which is left in place, and each replaces the file whole,
/// privately and durably (B-49).
struct FilePairingStore: PairingStore {
    let url: URL
    var durable: DurableFile = .system
    func load() throws -> [PairingRecord] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder.pairing.decode([PairingRecord].self, from: Data(contentsOf: url))
    }
    func save(_ records: [PairingRecord]) throws {
        try durable.replace(url, with: JSONEncoder.pairing.encode(records))
    }
    func update<T>(_ change: (inout [PairingRecord]) throws -> T) throws -> T {
        let descriptor = open(url.path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw PairingStoreFailure.notSaved }
        // Closing gives the lock up, as does this process ending for any reason.
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw PairingStoreFailure.notSaved }
        }
        return try readChangeSave(self, change)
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
    func update<T>(_ change: (inout [PairingRecord]) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        var after = records
        let value = try change(&after)
        if after != records {
            if failing { throw PairingStoreFailure.notSaved }
            records = after
        }
        return value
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

/// The request IDs of one Worker's most recent accepted frames, in the order they were taken. It
/// holds at most `limit` and replaces the oldest, so its size does not grow with how long a Worker
/// stays linked.
struct RecentRequests: Sendable {
    private var held: Set<UUID> = []
    private var order: [UUID] = []
    /// Where the oldest ID sits once `order` is full.
    private var oldest = 0

    var count: Int { held.count }
    func contains(_ id: UUID) -> Bool { held.contains(id) }
    /// Remembers `id`, letting go of the oldest when `limit` are held. An ID already held changes nothing.
    mutating func remember(_ id: UUID, limit: Int) {
        guard held.insert(id).inserted else { return }
        guard order.count >= max(1, limit) else { order.append(id); return }
        held.remove(order[oldest])
        order[oldest] = id
        oldest = (oldest + 1) % order.count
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
    /// `attemptRefused` (Core B-04): the Worker ended an ordered attempt before any test ran (B-27). Without it here the
    /// report never reached the link, and Control renewed the refused attempt until its deadline.
    static let workerOperations: Set<ControlOperation.Kind> = [.capabilities, .heartbeat, .readinessSnapshot, .admissionResponse, .productAcknowledgement, .evidenceOffer,
                                                               .attemptRefused]
    static let eventLimit = 64

    private let store: any PairingStore
    private let clock: any PresentationClock
    private let policy: PairingPolicy
    private let lock = NSLock()
    /// The store as last read. Never decided from without reading it again first.
    private var records: [String: PairingRecord] = [:]
    private var sessions: [String: String] = [:]
    /// Per Worker, for the life of this process. No lane owns it: dialling again forgets nothing.
    private var seen: [String: RecentRequests] = [:]
    private var log: [PairingEvent] = []
    /// The store could not be read: nobody is trusted until the owner repairs it.
    private(set) var storeUnreadable = false

    init(store: any PairingStore, clock: any PresentationClock, policy: PairingPolicy = .standard) {
        self.store = store; self.clock = clock; self.policy = policy
        refresh()
    }
    private static func key(_ machine: MachineIdentity) -> String { machine.installationID.uuidString.lowercased() }
    private static func keyed(_ list: [PairingRecord]) -> [String: PairingRecord] {
        Dictionary(list.map { (key($0.machine), $0) }, uniquingKeysWith: { _, last in last })
    }
    private static func sorted(_ records: [String: PairingRecord]) -> [PairingRecord] {
        records.values.sorted { $0.machine.installationID.uuidString < $1.machine.installationID.uuidString }
    }

    // MARK: The store

    /// Reads the store again, so a change another process made is the one decided from.
    private func refresh() {
        do { records = Self.keyed(try store.load()); storeUnreadable = false }
        catch { records = [:]; storeUnreadable = true }
    }
    /// One change, made to the records as they are in the store now and saved in the same locked step.
    /// Throws only the store's own failure; a change that is refused returns its refusal as a value.
    private func transact<T>(_ change: (inout [String: PairingRecord]) -> T) throws -> T {
        do {
            let (value, map) = try store.update { list -> (T, [String: PairingRecord]) in
                var map = Self.keyed(list)
                let value = change(&map)
                list = Self.sorted(map)
                return (value, map)
            }
            records = map; storeUnreadable = false
            return value
        } catch PairingStoreFailure.unreadable {
            records = [:]; storeUnreadable = true
            throw PairingStoreFailure.unreadable
        }
    }

    // MARK: Requests

    /// A fixture's request: a pending record with no code behind it. It can never be approved, because
    /// approval compares a typed code with the request's own and this has none.
    @discardableResult
    func requestApproval(_ peer: PresentedWorker, credential: CredentialReference? = nil) throws -> PairingRecord {
        lock.lock(); defer { lock.unlock() }
        do {
            return try transact { map -> PairingRecord in
                if let existing = map[Self.key(peer.machine)] { return existing }
                let record = PairingRecord(machine: peer.machine, instanceID: peer.instanceID, fingerprint: peer.fingerprint,
                                           state: .pending, credential: credential)
                map[Self.key(peer.machine)] = record
                return record
            }
        } catch PairingStoreFailure.unreadable { throw PairingRejection.unpaired }
    }
    /// A Worker's pairing request, made over the link after mutual TLS (S-20). An answered request is
    /// recorded with the code both Macs show; it approves nothing and lapses on its own. A stale
    /// unapproved record gives way to the new one. An approved or revoked record is never replaced:
    /// an approved Worker asking again with its pinned key and instance gets a fresh code beside its
    /// record, because its own window may have lapsed after the Studio approved; a changed key, a
    /// changed instance or a revoked Worker is refused, and the refusal is logged.
    func enroll(_ peer: PresentedWorker, code: String) -> Result<PairingRequest, PairingRejection> {
        lock.lock(); defer { lock.unlock() }
        let outcome = admit(peer, code: code)
        if case .failure(let reason) = outcome { record(peer, .failure(reason)) }
        return outcome
    }
    private func admit(_ peer: PresentedWorker, code: String) -> Result<PairingRequest, PairingRejection> {
        let key = Self.key(peer.machine), now = clock.now(), policy = self.policy
        let lapse = Date(timeIntervalSince1970: (now.timeIntervalSince1970 + policy.requestLifetime).rounded(.down))
        let request = PairingRequest(code: code, lapsesAt: lapse)
        let fresh = PairingRecord(machine: peer.machine, instanceID: peer.instanceID, fingerprint: peer.fingerprint,
                                  state: .pending, request: request)
        do {
            return try transact { map -> Result<PairingRequest, PairingRejection> in
                var next = map
                switch map[key]?.state {
                case .revoked: return .failure(.revoked)
                case .approved:
                    guard map[key]?.fingerprint == peer.fingerprint else { return .failure(.pinMismatch) }
                    guard map[key]?.instanceID == peer.instanceID else { return .failure(.identityMismatch) }
                    next[key]?.request = request
                case .pending:
                    next[key] = fresh
                case nil:
                    var waiting = next.filter { $0.value.state == .pending }.map(\.key)
                    if waiting.count >= policy.pendingRequests {
                        // Only a request nobody can still approve makes room; an open one is never dropped.
                        for stale in waiting where !Self.approvable(next[stale]?.request, at: now, policy) { next[stale] = nil }
                        waiting = next.filter { $0.value.state == .pending }.map(\.key)
                    }
                    guard waiting.count < policy.pendingRequests else { return .failure(.requestsFull) }
                    next[key] = fresh
                }
                map = next
                return .success(request)
            }
        } catch { return .failure(.notRecorded) }
    }
    /// True while a typed code could still approve this request: inside its window, with an attempt left.
    private static func approvable(_ request: PairingRequest?, at now: Date, _ policy: PairingPolicy) -> Bool {
        guard let request else { return false }
        return now < request.lapsesAt && request.wrongCodes < policy.codeAttempts
    }
    /// A refusal made before any Worker was named, or by the transport itself. Typed keys only.
    func note(_ event: PairingEvent) {
        lock.lock(); defer { lock.unlock() }
        append(event)
    }

    // MARK: Approval owner

    /// A Worker's name as the owner types it, or the machine itself.
    private enum Target { case machine(MachineIdentity), name(String) }
    /// What was typed, as it is compared: without spaces, in upper case.
    static func normalized(code typed: String) -> String {
        String(String.UnicodeScalarView(typed.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })).uppercased()
    }

    /// The owner's approval of `machine`'s open request. `typed` is the code a person read from the
    /// Worker's screen; the Worker is approved only when it equals the code this Mac derived for that
    /// request. Case and spacing do not matter. A wrong code is counted, and the last one allowed ends
    /// the request. Nothing here approves without a code, and no refusal says what the code is.
    @discardableResult
    func approve(_ machine: MachineIdentity, code typed: String) -> Result<PairingRecord, ApprovalRefusal> {
        approve(.machine(machine), typed)
    }
    /// The same, naming the Worker by the eight characters its own screen shows.
    @discardableResult
    func approve(worker name: String, code typed: String) -> Result<PairingRecord, ApprovalRefusal> {
        approve(.name(name), typed)
    }
    private func approve(_ target: Target, _ typed: String) -> Result<PairingRecord, ApprovalRefusal> {
        lock.lock(); defer { lock.unlock() }
        let code = Self.normalized(code: typed), now = clock.now(), attempts = policy.codeAttempts
        return decide(target) { record in
            switch record.state {
            case .revoked: return .workerRevoked
            case .approved: return .alreadyApproved
            case .pending: break
            }
            guard !code.isEmpty else { return .codeMissing }
            guard var request = record.request, now < request.lapsesAt else { return .requestLapsed }
            guard request.wrongCodes < attempts else { return .requestEnded }
            guard code == request.code else {
                request.wrongCodes += 1
                record.request = request
                return request.wrongCodes < attempts ? .codeMismatch(attemptsLeft: attempts - request.wrongCodes) : .requestEnded
            }
            // The pin lasts until it is revoked. The code is used up and is not kept.
            record.state = .approved
            record.request = nil
            return nil
        }
    }
    /// Ends a Worker's pairing, at once and for every session. Revoking a revoked Worker changes nothing.
    @discardableResult
    func revoke(_ machine: MachineIdentity) -> Result<PairingRecord, ApprovalRefusal> { revoke(.machine(machine)) }
    @discardableResult
    func revoke(worker name: String) -> Result<PairingRecord, ApprovalRefusal> { revoke(.name(name)) }
    private func revoke(_ target: Target) -> Result<PairingRecord, ApprovalRefusal> {
        lock.lock(); defer { lock.unlock() }
        let outcome = decide(target) { record in
            record.state = .revoked
            record.request = nil
            return nil
        }
        if case .success(let record) = outcome { sessions[Self.key(record.machine)] = nil }
        return outcome
    }
    /// Finds the one record `target` names in the store as it is now and applies `change` to it. What
    /// `change` leaves in the record is saved even when it refuses: a wrong code has to be counted.
    private func decide(_ target: Target, _ change: (inout PairingRecord) -> ApprovalRefusal?) -> Result<PairingRecord, ApprovalRefusal> {
        do {
            return try transact { map -> Result<PairingRecord, ApprovalRefusal> in
                let found: [PairingRecord]
                switch target {
                case .machine(let machine): found = map[Self.key(machine)].map { [$0] } ?? []
                case .name(let name):
                    let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    found = map.filter { $0.key.prefix(8) == wanted }.map(\.value)
                }
                guard var record = found.first else { return .failure(.unknownWorker) }
                // Two Workers answering to one name: the owner has to say which, and nothing guesses.
                guard found.count == 1 else { return .failure(.ambiguousWorker) }
                let refusal = change(&record)
                map[Self.key(record.machine)] = record
                return refusal.map { .failure($0) } ?? .success(record)
            }
        } catch PairingStoreFailure.unreadable { return .failure(.storeUnreadable) }
        catch { return .failure(.notRecorded) }
    }

    // MARK: Worker messages

    /// Pins a session to the approved peer. Returns nil on success, else the concrete reason (logged) when it is not approved.
    func establish(_ peer: PresentedWorker) -> PairingRejection? {
        lock.lock(); defer { lock.unlock() }
        refresh()
        if let reason = trustFailure(peer) {
            sessions[Self.key(peer.machine)] = nil
            record(peer, .failure(reason))
            return reason
        }
        sessions[Self.key(peer.machine)] = peer.fingerprint.sha256
        return nil
    }

    /// Trust is re-read from the store for every frame, so a revocation, made here or by another
    /// process, takes effect mid-session.
    func receive(_ bytes: Data, from peer: PresentedWorker) -> Result<ControlFrame, PairingRejection> {
        lock.lock(); defer { lock.unlock() }
        refresh()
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
        // Only an accepted frame is remembered, and remembering one never refuses the next (B-03).
        guard seen[machine]?.contains(frame.requestID) != true else { return .failure(.replayed) }
        seen[machine, default: RecentRequests()].remember(frame.requestID, limit: policy.rememberedRequests)
        return .success(frame)
    }

    private func trustFailure(_ peer: PresentedWorker) -> PairingRejection? {
        guard !storeUnreadable, let record = records[Self.key(peer.machine)] else { return .unpaired }
        switch record.state {
        case .pending: return .pendingApproval
        case .revoked: return .revoked
        case .approved:
            // No expiry: an approved Worker stays paired until it is revoked.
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
        append(event)
    }
    private func append(_ event: PairingEvent) {
        log.append(event)
        if log.count > Self.eventLimit { log.removeFirst(log.count - Self.eventLimit) }
    }

    // MARK: Presentation

    var events: [PairingEvent] { lock.lock(); defer { lock.unlock() }; return log }
    func content() -> PairingContent {
        lock.lock(); defer { lock.unlock() }
        refresh()
        return PairingContent(records: Array(records.values), events: log, now: clock.now(), storeUnreadable: storeUnreadable,
                              codeAttempts: policy.codeAttempts)
    }
}

/// What the pairing view renders and what `--capture-format inspector-json` exports. Public values only.
struct PairingContent: Codable, Equatable {
    struct Row: Codable, Equatable, Identifiable {
        var id: String { host }
        let host: String
        /// `pending`, `lapsed`, `ended`, `approved` or `revoked`. `lapsed` is an unapproved request
        /// whose window ran out and `ended` one that took its last wrong code; either way the Worker
        /// has to ask again. `approved` has no expiry.
        let state: String
        let hasCredentialReference: Bool
        /// First twelve characters of the public fingerprint.
        let fingerprint: String
        /// The eight characters the Worker shows for its open request. Absent once it lapses, ends or
        /// approves the Worker.
        var code: String? = nil
        var codeLapsesInSeconds: Int? = nil
        /// Wrong codes the open request still allows. Present only while a typed code could approve it.
        var codeAttemptsLeft: Int? = nil
    }
    var workers: [Row]
    var events: [PairingEvent]
    var storeUnreadable: Bool
    /// This Mac's own link identity, when the panel was asked for it (S-19). A fixture replay claims none.
    var identity: LinkIdentityContent? = nil
    /// The listener these rows came through, when there was one (S-20). A fixture replay has none.
    var link: LinkContent? = nil
    /// The owner's command these rows were read after, when there was one (S-21).
    var command: PairingCommandReport? = nil
    init(records: [PairingRecord], events: [PairingEvent], now: Date, storeUnreadable: Bool = false,
         codeAttempts: Int = PairingPolicy.standard.codeAttempts) {
        self.events = events; self.storeUnreadable = storeUnreadable
        workers = records.map { record in
            let request = record.state == .revoked ? nil : record.request
            let open = request.map { Int($0.lapsesAt.timeIntervalSince(now).rounded(.down)) }.flatMap { $0 > 0 ? $0 : nil }
            let left = request.map { codeAttempts - $0.wrongCodes } ?? 0
            let waiting = record.state == .pending && request != nil
            let state = waiting && open == nil ? "lapsed" : waiting && left <= 0 ? "ended" : record.state.rawValue
            let shown = open != nil && state != "ended"
            return Row(host: String(record.machine.installationID.uuidString.lowercased().prefix(8)), state: state,
                       hasCredentialReference: record.credential != nil,
                       fingerprint: String(record.fingerprint.sha256.prefix(12)),
                       code: shown ? request?.code : nil, codeLapsesInSeconds: shown ? open : nil,
                       codeAttemptsLeft: shown && record.state == .pending ? left : nil)
        }.sorted { $0.host < $1.host }
    }
    func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
}

// MARK: - The owner's command

/// `--pairing approve <worker name> --code <code>` or `--pairing revoke <worker name>`.
enum PairingAction: Equatable, Sendable {
    case approve(worker: String, code: String)
    case revoke(worker: String)
}

/// What the command did, for a person and for an agent. It never holds a request's own code: the
/// code comes from the Worker's screen, and a wrong guess is not told what the right one was.
struct PairingCommandReport: Codable, Equatable, Sendable {
    /// `approve` or `revoke`.
    let action: String
    /// The Worker's eight-character name: the record's own once one was found, else as it was typed.
    let worker: String
    /// `approved`, `revoked`, or an `ApprovalRefusal.code`.
    let outcome: String
    let succeeded: Bool
    /// Wrong codes the request still allows. Present only after a wrong code that left some.
    var attemptsLeft: Int? = nil
    let messageKey: String

    /// The outcome as a sentence. It names the Worker, or says how many attempts are left.
    func message(language: String = "en") -> String {
        let format = PreviewStrings.text(messageKey, language: language)
        if let attemptsLeft { return String(format: format, locale: Locale(identifier: language), attemptsLeft) }
        return String(format: format, worker)
    }
    /// The line the command prints: this report and its sentence, as JSON.
    func printed(language: String = "en") throws -> Data {
        struct Line: Encodable {
            let action: String, worker: String, outcome: String, succeeded: Bool, attemptsLeft: Int?, message: String
        }
        return try JSONEncoder.pairing.encode(Line(action: action, worker: worker, outcome: outcome, succeeded: succeeded,
                                                   attemptsLeft: attemptsLeft, message: message(language: language)))
    }
}

enum PairingCommand {
    struct Result: Equatable {
        let report: PairingCommandReport
        /// The pairing panel as the store reads after the command, with every row's code left out.
        let content: PairingContent
    }

    /// Runs one command against `store` in a process of its own: the listener that owns the same store
    /// reads it again before its next decision. An approval takes the typed code and nothing else.
    static func run(_ action: PairingAction, store: any PairingStore, clock: any PresentationClock = SystemPresentationClock(),
                    policy: PairingPolicy = .standard) -> Result {
        let endpoint = PairingEndpoint(store: store, clock: clock, policy: policy)
        let verb: String, typed: String, outcome: Swift.Result<PairingRecord, ApprovalRefusal>
        switch action {
        case .approve(let worker, let code): (verb, typed, outcome) = ("approve", worker, endpoint.approve(worker: worker, code: code))
        case .revoke(let worker): (verb, typed, outcome) = ("revoke", worker, endpoint.revoke(worker: worker))
        }
        let named = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let report: PairingCommandReport
        switch outcome {
        case .success(let record):
            let done = verb == "approve" ? "approved" : "revoked"
            report = PairingCommandReport(action: verb, worker: String(record.machine.installationID.uuidString.lowercased().prefix(8)),
                                          outcome: done, succeeded: true, messageKey: "pairing.approval." + done)
        case .failure(let refusal):
            var left: Int?
            if case .codeMismatch(let attemptsLeft) = refusal { left = attemptsLeft }
            report = PairingCommandReport(action: verb, worker: named, outcome: refusal.code, succeeded: false, attemptsLeft: left,
                                          messageKey: refusal.messageKey)
        }
        var content = endpoint.content()
        // This is where a code is typed, so nothing it hands back shows one: not the report and not its panel.
        content.workers = content.workers.map { var row = $0; row.code = nil; return row }
        content.command = report
        return Result(report: report, content: content)
    }
}
