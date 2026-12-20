import CryptoKit
import Foundation
import SignalboxCore
// The controller's own record of what it decided about attempts, written before the decision counts.
//
// `PartitionDispatcher` appends here before it commits anything Core's `AttemptAuthority` accepted, and
// before an assignment leaves for a Worker, so a restarted controller can replay exactly what it had
// promised (`Recovery`). The journal holds Core's own events with the time they were applied, the product an
// assignment named, and the outcome and receipt a completion carried. It holds no credential, command or path.
//
// What a journal is not: it is not evidence that a test ran, a gate verdict or a lease. Replaying it rebuilds
// the controller's memory of its attempts and nothing else. It never stops a process or frees a claim.
/// The run a journal belongs to. Written once, as the first record.
struct JournalHeader: Codable, Equatable, Sendable {
    let controller: ControllerIdentity
    let runID: UUID
    let policy: AttemptPolicy
}
/// The exact product and place an assignment named.
struct JournaledPlacement: Codable, Equatable, Sendable {
    let manifest: ArtifactManifest
    let manifestDigest: ArtifactDigest
    let location: ArtifactExecutionLocation
    /// Optional for older journals and Studio-local attempts.
    var wireOrder: JournaledOrder? = nil
}
enum JournalEntry: Codable, Equatable, Sendable {
    case opened(JournalHeader)
    /// An authority event Core accepted, or the moment time alone ended an attempt.
    case event(AttemptEvent)
    /// An assignment with the product it named. Written before the assignment is delivered.
    case assigned(AttemptEvent, JournaledPlacement)
    /// A completion with the outcome and the receipt it was bound to.
    case collected(AttemptEvent, CollectedOutcome, ResultReceipt)
    var event: AttemptEvent? {
        switch self {
        case .opened: nil
        case .event(let event), .assigned(let event, _), .collected(let event, _, _): event
        }
    }
}
/// One line of the journal. `previous` is the SHA-256 of the line before it, so a removed, reordered or
/// rewritten record is noticed when the journal is read.
struct JournalRecord: Codable, Equatable, Sendable {
    static let currentVersion = 1
    let version: Int
    let sequence: UInt64
    let previous: String
    let entry: JournalEntry
}
enum JournalFailure: Error, Equatable, Sendable {
    /// The store could not be read at all.
    case unreadable
    /// The store refused the write, so the entry was not journaled.
    case unwritable
    /// A complete line is not one record of this schema.
    case malformed(line: Int)
    case unsupportedVersion(line: Int)
    case outOfSequence(line: Int)
    case brokenChain(line: Int)
    /// The first record is not the run's header, or a later one is another header.
    case missingHeader
    case repeatedHeader(line: Int)
    case tooLarge
    /// A new run was opened on a journal that already holds one.
    case notEmpty
}
/// What a read found. `tornTail` means the last line had no terminating newline: that record was never
/// acknowledged, so it is not part of the journal and the next write replaces it.
struct JournalReading: Equatable, Sendable {
    let header: JournalHeader?
    /// Every record after the header, in order.
    let entries: [JournalEntry]
    let tornTail: Bool
    var isEmpty: Bool { header == nil }
    /// Records read, the header included.
    var records: Int { entries.count + (header == nil ? 0 : 1) }
}
/// Where the bytes live. The journal only ever appends, except to cut off a torn last line of its own.
protocol JournalStore: AnyObject, Sendable {
    /// Everything written so far, or nil when nothing has ever been written.
    func read() throws -> Data?
    /// Adds bytes after everything already there and makes them durable before returning.
    func append(_ bytes: Data) throws
    /// Keeps the first `count` bytes and drops the rest.
    func truncate(to count: Int) throws
}
/// A journal held in memory, for tests and replays. `failing` makes every write fail; `bytes` can be damaged.
final class MemoryJournalStore: JournalStore, @unchecked Sendable {
    struct Refused: Error {}
    private let lock = NSLock()
    private var held: Data?
    private var writesFail = false
    private var readsFail = false
    var bytes: Data? {
        get { lock.lock(); defer { lock.unlock() }; return held }
        set { lock.lock(); held = newValue; lock.unlock() }
    }
    var failing: Bool {
        get { lock.lock(); defer { lock.unlock() }; return writesFail }
        set { lock.lock(); writesFail = newValue; lock.unlock() }
    }
    var unreadable: Bool {
        get { lock.lock(); defer { lock.unlock() }; return readsFail }
        set { lock.lock(); readsFail = newValue; lock.unlock() }
    }
    func read() throws -> Data? {
        lock.lock(); defer { lock.unlock() }
        if readsFail { throw Refused() }
        return held
    }
    func append(_ bytes: Data) throws {
        lock.lock(); defer { lock.unlock() }
        if writesFail { throw Refused() }
        if held == nil { held = Data() }
        held?.append(bytes)
    }
    func truncate(to count: Int) throws {
        lock.lock(); defer { lock.unlock() }
        if writesFail { throw Refused() }
        held = held.map { Data($0.prefix(count)) }
    }
}
/// One regular file the controller owns. It is opened without following a symbolic link, created private to
/// the user, and every append is flushed to the disk before it returns.
final class FileJournalStore: JournalStore, @unchecked Sendable {
    enum Refusal: Error, Equatable { case notOwnRegularFile, io(Int32) }
    let file: URL
    let durable: DurableFile
    init(file: URL, durable: DurableFile = .system) { self.file = file; self.durable = durable }
    private func open(_ flags: Int32) throws -> Int32? {
        let descriptor = Darwin.open(file.path, flags | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if descriptor < 0 {
            if errno == ENOENT { return nil }
            throw Refusal.io(errno)
        }
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG, status.st_nlink == 1, status.st_uid == getuid() else {
            close(descriptor)
            throw Refusal.notOwnRegularFile
        }
        return descriptor
    }
    func read() throws -> Data? {
        guard let descriptor = try open(O_RDONLY) else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        return try handle.readToEnd() ?? Data()
    }
    func append(_ bytes: Data) throws {
        guard let descriptor = try open(O_WRONLY | O_APPEND | O_CREAT) else { throw Refusal.io(ENOENT) }
        defer { close(descriptor) }
        var before = stat()
        guard fstat(descriptor, &before) == 0 else { throw Refusal.io(errno) }
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                guard written > 0 else { throw Refusal.io(errno) }
                offset += written
            }
        }
        // `F_FULLFSYNC` (B-59): plain `fsync` leaves the bytes in the drive's cache. A journal with no bytes before
        // this write was just created, so the folder is flushed too or the name can be lost. Bytes that could not
        // be flushed were never journaled: they are cut off again before the failure is reported.
        guard durable.flush(descriptor), before.st_size > 0 || durable.flushFolder(of: file) else {
            let failure = errno
            ftruncate(descriptor, before.st_size)
            throw Refusal.io(failure)
        }
    }
    func truncate(to count: Int) throws {
        guard let descriptor = try open(O_WRONLY) else { return }
        defer { close(descriptor) }
        guard ftruncate(descriptor, off_t(count)) == 0, durable.flush(descriptor) else { throw Refusal.io(errno) }
    }
}
final class AttemptJournal: @unchecked Sendable {
    static let maximumBytes = 16 * 1024 * 1024
    static let maximumRecords = 65_536
    /// A journal past either limit is refused when read and takes no more records when written.
    private let byteLimit: Int
    private let recordLimit: Int
    /// Where the next record goes, learned from one full read.
    private struct Tail { var sequence: UInt64; var previous: String; var completeBytes: Int; var torn: Bool; var hasHeader: Bool }
    private let lock = NSLock()
    private let store: any JournalStore
    private var tail: Tail?
    init(store: any JournalStore, maximumBytes: Int = AttemptJournal.maximumBytes, maximumRecords: Int = AttemptJournal.maximumRecords) {
        self.store = store; byteLimit = maximumBytes; recordLimit = maximumRecords
    }
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
    static func digest(_ line: Data) -> String { SHA256.hash(data: line).map { String(format: "%02x", $0) }.joined() }
    /// Reads and checks the whole journal. Anything but a torn last line makes it unusable as a whole: a journal
    /// that cannot be trusted in one place is not trusted in another.
    func read() -> Result<JournalReading, JournalFailure> {
        lock.lock(); defer { lock.unlock() }
        return scan().map(\.reading)
    }
    private func scan() -> Result<(reading: JournalReading, tail: Tail), JournalFailure> {
        tail = nil
        let data: Data
        do { data = try store.read() ?? Data() } catch { return .failure(.unreadable) }
        guard data.count <= byteLimit else { return .failure(.tooLarge) }
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false).map { Data($0) }
        // Bytes after the last newline are a record that was never finished.
        let torn = !(lines.last?.isEmpty ?? true)
        let unfinished = lines.removeLast().count
        guard lines.count <= recordLimit else { return .failure(.tooLarge) }
        var header: JournalHeader?, entries: [JournalEntry] = [], previous = ""
        for (index, line) in lines.enumerated() {
            guard let record = try? JSONDecoder().decode(JournalRecord.self, from: line) else { return .failure(.malformed(line: index + 1)) }
            guard record.version == JournalRecord.currentVersion else { return .failure(.unsupportedVersion(line: index + 1)) }
            guard record.sequence == UInt64(index) else { return .failure(.outOfSequence(line: index + 1)) }
            guard record.previous == previous else { return .failure(.brokenChain(line: index + 1)) }
            if case .opened(let opened) = record.entry {
                guard index == 0 else { return .failure(.repeatedHeader(line: index + 1)) }
                header = opened
            } else {
                guard index > 0 else { return .failure(.missingHeader) }
                entries.append(record.entry)
            }
            previous = Self.digest(line)
        }
        let found = Tail(sequence: UInt64(lines.count), previous: previous, completeBytes: data.count - unfinished, torn: torn, hasHeader: header != nil)
        tail = found
        return .success((JournalReading(header: header, entries: entries, tornTail: torn), found))
    }
    /// Starts a run in an empty journal.
    func open(_ header: JournalHeader) throws {
        lock.lock(); defer { lock.unlock() }
        guard try position().hasHeader == false else { throw JournalFailure.notEmpty }
        try write(.opened(header))
    }
    /// Adds one entry and returns only once the store holds it.
    func append(_ entry: JournalEntry) throws {
        lock.lock(); defer { lock.unlock() }
        if case .opened = entry { throw JournalFailure.repeatedHeader(line: 0) }
        guard try position().hasHeader else { throw JournalFailure.missingHeader }
        try write(entry)
    }
    private func position() throws -> Tail {
        if let tail { return tail }
        return try scan().get().tail
    }
    private func write(_ entry: JournalEntry) throws {
        var next = try position()
        guard next.sequence < UInt64(recordLimit) else { throw JournalFailure.tooLarge }
        guard let line = try? Self.encoder.encode(JournalRecord(version: JournalRecord.currentVersion, sequence: next.sequence,
                                                               previous: next.previous, entry: entry)),
              next.completeBytes + line.count + 1 <= byteLimit else { throw JournalFailure.tooLarge }
        do {
            // A torn last line was never acknowledged; it is cut off before the next record is written.
            if next.torn { try store.truncate(to: next.completeBytes) }
            try store.append(line + Data([0x0A]))
        } catch {
            // What the store now holds is unknown, so the next write reads it again.
            tail = nil
            throw JournalFailure.unwritable
        }
        next.sequence += 1; next.previous = Self.digest(line); next.completeBytes += line.count + 1; next.torn = false; next.hasHeader = true
        tail = next
    }
}

extension JournalReading {
    /// Only a trusted verifier may identify the pending run. No previously issued
    /// order is sent again. Its product and owner constrain the replacement.
    func pendingOrder(for job: UnitJob) throws -> JournaledOrder {
        let run = job.gate.run
        guard let header, header.runID == run.runID, header.controller.machine == run.controller.machine,
              header.controller.instanceID == run.controller.instanceID else { throw RecoveryRefusal.controllerNotNewer }
        for entry in entries.reversed() {
            guard case .assigned(let event, let placement) = entry,
                  case .assign(let assignment) = event.action,
                  assignment.identity.partitionID == job.carve.identifier else { continue }
            guard placement.location == .remote, placement.manifest == job.package.manifest,
                  placement.manifestDigest == job.package.evidence.manifestDigest,
                  assignment.owner.machine == job.owner.machine, let order = placement.wireOrder,
                  order.value.binding.attempt == assignment.identity,
                  order.value.acknowledgement.manifestDigest == placement.manifestDigest,
                  order.value.partition == job.carve else { throw DispatchRefusal.artifact(.invalidManifest) }
            return order
        }
        throw RecoveryRefusal.nothingToRecover
    }
}
