import Foundation

// The service's bounded record of what each source last did (S-15). Every read of a source is one
// event: what the source now reads when that changed, or nothing but the fact that it was read
// again. A reader that has every event since its last one is up to date; one that has missed any
// is told so and takes a whole snapshot instead. Order is the journal's own count and the service's
// monotonic receipt time, never a wall clock and never a source's own clock.

/// One read of one source, as the service journals it.
struct SourceEvent: Codable, Equatable {
    enum Change: Codable, Equatable {
        case studio(StudioWire)
        case resources(ResourceReading)
        case devices(PhysicalDeviceContent)
        case link(LinkSnapshot?)
    }
    static let studio = "studio", resources = "resources", devices = "devices", link = "link"
    /// The service life that wrote it. A restarted service is a new generation.
    var generation: UUID
    /// The journal's own count, from 1, one more for every event of this generation.
    var sequence: UInt64
    /// `studio`, `resources`, `devices` or `link`.
    var source: String
    /// The service's monotonic clock when the read came back.
    var receivedAtNanoseconds: UInt64
    /// What the source now reads, or nil when this read found it as the last one left it.
    var change: Change?
}

/// The newest events of one service life, oldest dropped first. It never grows past `capacity`.
struct EventJournal: Equatable {
    static let defaultCapacity = 512
    let generation: UUID
    let capacity: Int
    private(set) var events: [SourceEvent] = []
    /// The sequence of the newest event written, or 0 before the first.
    private(set) var head: UInt64 = 0

    init(generation: UUID, capacity: Int = EventJournal.defaultCapacity) {
        self.generation = generation; self.capacity = max(1, capacity)
    }

    /// The sequence just before the oldest event still held. A reader at or past it has lost nothing.
    var floor: UInt64 { head - UInt64(events.count) }

    @discardableResult mutating func append(source: String, change: SourceEvent.Change?, receivedAt: UInt64) -> SourceEvent {
        head += 1
        let event = SourceEvent(generation: generation, sequence: head, source: source, receivedAtNanoseconds: receivedAt, change: change)
        events.append(event)
        if events.count > capacity { events.removeFirst(events.count - capacity) }
        return event
    }

    /// Every event after `cursor`, in order, or nil when the journal no longer holds them all or
    /// never wrote that far: the reader then needs a whole snapshot.
    func events(after cursor: UInt64) -> [SourceEvent]? {
        guard cursor >= floor, cursor <= head else { return nil }
        return Array(events.suffix(Int(head - cursor)))
    }
}

/// One line of a journal file: a whole snapshot as a reader received it, one event, or the clock a
/// replay renders at. Exactly one of the three.
struct SourceJournalRecord: Codable, Equatable {
    var snapshot: ServiceSnapshot? = nil
    /// When the reader received that snapshot, on the service's monotonic clock.
    var receivedAtNanoseconds: UInt64? = nil
    var event: SourceEvent? = nil
    var clockNanoseconds: UInt64? = nil

    /// The record as one line, newline included. Sorted keys, so one record is always the same bytes.
    func line() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self) + Data("\n".utf8)
    }
    /// Nil for a line that is not one whole record of exactly one kind.
    static func decode(_ line: Data) -> SourceJournalRecord? {
        guard let record = try? JSONDecoder.pairing.decode(SourceJournalRecord.self, from: line) else { return nil }
        let kinds = (record.snapshot == nil ? 0 : 1) + (record.event == nil ? 0 : 1) + (record.clockNanoseconds == nil ? 0 : 1)
        guard kinds == 1, (record.snapshot == nil) == (record.receivedAtNanoseconds == nil) else { return nil }
        return record
    }
}

/// Reads a journal file a whole line at a time, as often as it is asked, and remembers how far it
/// got. A last line with no newline yet is left for the next read. A file that was replaced,
/// rotated away or cut back is read again from its start and says so: whoever applies the lines
/// drops the ones it has already applied, so nothing is counted twice.
struct JournalTail {
    struct Batch: Equatable {
        var lines: [Data] = []
        /// The file is not the one read last time, or is shorter than it was: read from its start.
        var restarted = false
        /// Bytes of an unfinished last line, left where they are.
        var pending = 0
        /// Lines dropped whole for being longer than any record may be.
        var oversized = 0
        var missing = false
    }
    static let maxLineBytes = 4 * 1024 * 1024
    private static let openingBytes = 64
    private var offset: UInt64 = 0
    private var file: UInt64?
    /// The first bytes already read, to notice a file cut back and written again in place.
    private var opening = Data()

    mutating func read(_ url: URL) -> Batch {
        var batch = Batch()
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let handle = try? FileHandle(forReadingFrom: url) else { batch.missing = true; return batch }
        defer { try? handle.close() }
        let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let start = (try? handle.read(upToCount: opening.count)) ?? Data()
        if offset > 0, file != inode || size < offset || start != opening {
            offset = 0; batch.restarted = true
        }
        file = inode
        try? handle.seek(toOffset: offset)
        let data = (try? handle.readToEnd()) ?? Data()
        var whole = 0
        if let last = data.lastIndex(of: 0x0A) {
            whole = data.distance(from: data.startIndex, to: last) + 1
            for line in data.prefix(whole).split(separator: 0x0A, omittingEmptySubsequences: true) {
                if line.count > Self.maxLineBytes { batch.oversized += 1 } else { batch.lines.append(Data(line)) }
            }
        }
        batch.pending = data.count - whole
        // An unfinished line longer than any record is not waited for: it is passed over.
        if batch.pending > Self.maxLineBytes { whole = data.count; batch.pending = 0; batch.oversized += 1 }
        offset += UInt64(whole)
        try? handle.seek(toOffset: 0)
        opening = (try? handle.read(upToCount: Int(min(UInt64(Self.openingBytes), offset)))) ?? Data()
        return batch
    }
}
