import Foundation
import SignalboxCore

// Who held each slot over the last day (S-51). The service keeps, for every numbered and reserved place, the
// intervals each holder occupied it, by the monotonic time each pools reading came back, as `SourceLedger` counts it.
//
// Only a good reading is evidence. Between two good readings no further apart than a source may go before it is
// stale, the same holder at both ends held the place throughout and idle at both ends was idle; a change between
// them, a failed read, a reading the clock cannot place, a place the owner could not read, a stopped service or a
// sleeping Mac leaves the span between unknown, which is neither idle nor held. Nothing here is gate or landing
// evidence, and nothing here reads, runs or changes anything: it is handed readings the service already made.
//
// A landing gate's place is named for the runner that holds it, so a place is keyed by its pool and its position in
// that pool's row (`ResourceRowsContent.places`), never by its name. A reserved pool's places are its own and never
// appear under the numbered pool.
//
// Bounded: 24 hours, and at most `cap` intervals a place. An unchanged holder is one interval however often it is
// read, so the cap is reached only by changes; past it the oldest interval goes and that place's window starts
// where it ended, which the export says. Kept across a restart by S-74 (D-12): with a store, the host writes this value
// after every pools reading it takes in, on the wall clock, and a new life starts from what the store kept.

struct HoldHistory: Codable, Equatable {
    /// The day the history covers.
    static let windowNanoseconds: UInt64 = 86_400_000_000_000
    /// Intervals kept for one place before the oldest goes.
    static let defaultCap = 400
    /// Two good readings further apart than this have unobserved time between them: SPEC.md → Freshness's stale age.
    static let longestGapNanoseconds = FreshnessContract.staleAfterNanoseconds

    struct Interval: Codable, Equatable {
        /// `held` by a holder its owner's own test calls live; `unconfirmed` for a claim that is not, which still
        /// occupies; `idle` where the owner counts the place free.
        enum State: String, Codable { case held, unconfirmed, idle }
        var state: State
        /// Display text from the source, kept verbatim and never executed. Nil while idle.
        var holder: String?
        var processID: Int32?
        /// Monotonic receipt times of the first and last good readings that saw it.
        var start: UInt64
        var end: UInt64
        var confirmed: Bool { state == .held }
    }
    struct Place: Codable, Equatable {
        var pool: String
        var poolClass: String
        /// The place's position in its pool's row, from 1.
        var ordinal: Int
        /// The owner's name for the place at the latest reading that listed it.
        var slot: String
        var intervals: [Interval] = []
        /// Nothing before this is claimed: where the newest interval the cap dropped ended.
        var horizon: UInt64?
        /// True while the newest interval was seen at the latest good reading and nothing has broken since.
        var open = false
    }

    var cap: Int
    private(set) var places: [Place] = []
    /// When the latest reading of any kind came back, and the latest good one.
    private(set) var latest: UInt64?
    private(set) var latestGood: UInt64?

    init(cap: Int = HoldHistory.defaultCap) { self.cap = max(1, cap) }

    /// One pools reading came back at `receivedAt`. A reading that claims to have come back before one already
    /// counted is not counted: false. A reading that is not a current read of the owners' records only breaks
    /// every place's interval.
    @discardableResult mutating func record(_ content: ResourceRowsContent, receivedAt: UInt64) -> Bool {
        if let latest, receivedAt < latest { return false }
        latest = receivedAt
        defer { prune(now: receivedAt) }
        guard content.state == "observed", !content.lastKnown else { close(); return true }
        if let last = latestGood, receivedAt - last > Self.longestGapNanoseconds { close() }
        latestGood = receivedAt
        var seen = Set<Int>()
        for pool in content.pools where pool.poolClass == "numbered" || pool.poolClass == "reserved" {
            let claims = Dictionary(pool.claims.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (offset, shown) in ResourceRowsContent.places(pool).enumerated() {
                let index = place(pool: pool, ordinal: offset + 1)
                seen.insert(index)
                places[index].slot = shown.id
                // A pool whose owner's records could not be read says nothing of its places.
                guard pool.state == "available", let observed = Self.observation(shown, claims[shown.id]) else {
                    places[index].open = false; continue
                }
                extend(index, with: observed, at: receivedAt)
            }
        }
        for index in places.indices where !seen.contains(index) { places[index].open = false }
        return true
    }

    /// What one place showed, or nil when nothing current says.
    private static func observation(_ place: ResourceRowsContent.Place, _ claim: ResourceRowsContent.Claim?) -> Interval? {
        switch place.state {
        case .held: Interval(state: .held, holder: claim?.label, processID: claim?.processID, start: 0, end: 0)
        case .unconfirmed: Interval(state: .unconfirmed, holder: claim?.label, processID: claim?.processID, start: 0, end: 0)
        case .free: Interval(state: .idle, holder: nil, processID: nil, start: 0, end: 0)
        case .unread: nil
        }
    }

    private mutating func place(pool: ResourceRowsContent.Pool, ordinal: Int) -> Int {
        if let index = places.firstIndex(where: { $0.pool == pool.id && $0.ordinal == ordinal }) { return index }
        places.append(Place(pool: pool.id, poolClass: pool.poolClass, ordinal: ordinal, slot: ""))
        return places.count - 1
    }

    /// The same holder seen again carries its interval on; anything else opens a new one, and the span between the
    /// last sighting and this one is left unknown. A holder whose confirmation changed held the place throughout:
    /// the earlier interval runs to this reading and the new one starts there.
    private mutating func extend(_ index: Int, with observed: Interval, at time: UInt64) {
        var observed = observed
        observed.start = time; observed.end = time
        defer { places[index].open = true }
        if places[index].open, let last = places[index].intervals.indices.last {
            let before = places[index].intervals[last]
            let occupied: Set<Interval.State> = [.held, .unconfirmed]
            let same = before.holder == observed.holder && before.processID == observed.processID
                && (before.state == observed.state || occupied.contains(before.state) && occupied.contains(observed.state))
            if same {
                places[index].intervals[last].end = time
                if before.state == observed.state { return }
            }
        }
        places[index].intervals.append(observed)
        while places[index].intervals.count > cap {
            let dropped = places[index].intervals.removeFirst()
            places[index].horizon = max(places[index].horizon ?? 0, dropped.end)
        }
    }

    /// Every interval stops at its last sighting: the next reading opens a new one.
    private mutating func close() { for index in places.indices { places[index].open = false } }

    /// Intervals that ended before the day began go.
    private mutating func prune(now: UInt64) {
        guard now > Self.windowNanoseconds else { return }
        let cutoff = now - Self.windowNanoseconds
        for index in places.indices { places[index].intervals.removeAll { $0.end < cutoff } }
    }

    /// The day as `now` finds it.
    func export(now: UInt64) -> Export {
        Export(clockNanoseconds: now, windowSeconds: Int(Self.windowNanoseconds / 1_000_000_000), places: places.map { place in
            Export.Place(place, now: now)
        })
    }

    // MARK: - The export

    /// The history as the snapshot carries it and the `history-json` capture writes it: for each place, every span
    /// of its window in order, held, unconfirmed, idle or unknown, in seconds before the clock it was made at.
    struct Export: Codable, Equatable {
        static let currentVersion = 1
        struct Span: Codable, Equatable {
            /// `held`, `unconfirmed`, `idle`, or `unknown` for time no good reading covers.
            var state: String
            var holder: String?
            var processID: Int32?
            /// Seconds relative to the clock, to the millisecond: zero or less.
            var from: Double
            var to: Double
        }
        struct Place: Codable, Equatable {
            var pool: String
            var poolClass: String
            var place: Int
            var slot: String
            /// Where this place's window starts: the whole day, or later when the cap dropped its oldest intervals.
            var from: Double
            var spans: [Span]

            init(_ place: HoldHistory.Place, now: UInt64) {
                pool = place.pool; poolClass = place.poolClass; self.place = place.ordinal; slot = place.slot
                let day = -Int64(HoldHistory.windowNanoseconds)
                let start = max(day, place.horizon.map { Export.offset($0, now) } ?? day)
                from = Export.seconds(start)
                var spans: [Span] = []
                var cursor = start
                for interval in place.intervals {
                    let begins = max(Export.offset(interval.start, now), cursor), ends = min(Export.offset(interval.end, now), 0)
                    guard ends >= begins, ends >= start else { continue }
                    if begins > cursor { spans.append(Span(state: "unknown", from: Export.seconds(cursor), to: Export.seconds(begins))) }
                    spans.append(Span(state: interval.state.rawValue, holder: interval.holder, processID: interval.processID,
                                      from: Export.seconds(begins), to: Export.seconds(ends)))
                    cursor = ends
                }
                if cursor < 0 { spans.append(Span(state: "unknown", from: Export.seconds(cursor), to: 0)) }
                self.spans = spans
            }
        }
        var version = Export.currentVersion
        /// The monotonic time the export describes.
        var clockNanoseconds: UInt64
        var windowSeconds: Int
        var places: [Place]

        /// Nanoseconds from `now` to `time`, negative before it.
        static func offset(_ time: UInt64, _ now: UInt64) -> Int64 {
            time >= now ? Int64(clamping: time - now) : -Int64(clamping: now - time)
        }
        /// Whole milliseconds as seconds, so equal inputs always write the same text.
        static func seconds(_ nanoseconds: Int64) -> Double { Double(nanoseconds / 1_000_000) / 1000 }
        #if os(macOS)
        // The export's encoding is the pairing service's; the iPad (S-89) exports nothing.
        func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
        #endif
    }
}

// MARK: - The day's use (S-53), over a chosen range (S-121)

// Figures for the numbered pool over the window the export covers, or over its last `seconds` (S-121: one, six or 24
// hours): time at capacity, peak, idle slot-minutes and the average. They count only time in which every one of the
// pool's places was observed (D-23). Time at capacity is the time every place was occupied; peak is the most places
// occupied at once, stated with the places the history keeps for the pool; idle slot-minutes is the sum, over places, of
// the time each was observed idle; the average is occupied slot-time over the slot-time the covered time makes available.
// Occupied includes a holder nothing confirms, as the headline counts one. Time in which any place is unknown counts toward
// none of them, and is what the coverage leaves out, so a quiet day and a blind day cannot read alike. A reserved pool's
// places are never counted. Nothing here compares, ranks or is evidence.
//
// The same sweep gives the activity chart its steps (S-121): the occupied count over each covered stretch, cut at the
// range's start, one step for each run of time the count did not change, and none across time that is not covered. The
// steps come from the retained intervals alone, so they and the figures are the same at any width the chart is drawn.

extension HoldHistory.Export {
    /// The numbered pool's day in figures. Every time is whole milliseconds.
    struct Summary: Equatable {
        /// The places the history keeps for the pool: what the peak is stated with.
        var places: Int
        /// The range the figures count over: the export's window, or the part of it asked for.
        var windowMilliseconds: Int
        /// The part of the window in which every place was observed, held, unconfirmed or idle.
        var coveredMilliseconds: Int
        /// Within the covered part, the time every place was occupied.
        var fullMilliseconds: Int
        /// Within the covered part, the most places occupied at once.
        var peak: Int
        /// Within the covered part, the sum over places of the time each was idle.
        var idleSlotMilliseconds: Int
        /// Within the covered part, the sum over places of the time each was occupied (S-121).
        var occupiedSlotMilliseconds: Int
        /// True when part of the window is not covered.
        var hasUnknown: Bool { coveredMilliseconds < windowMilliseconds }
        /// Whole idle slot-minutes, rounded down: never more than was observed.
        var idleSlotMinutes: Int { idleSlotMilliseconds / 60_000 }
        /// Occupied slot-time over the slot-time the covered time makes available, from 0 to 1 (S-121). Nil with no
        /// covered time: zero coverage gives no percentage, and known idle gives zero.
        var average: Double? {
            guard coveredMilliseconds > 0, places > 0 else { return nil }
            return Double(occupiedSlotMilliseconds) / (Double(coveredMilliseconds) * Double(places))
        }
    }
    /// One covered stretch of the range in which the occupied count did not change (S-121), in milliseconds relative to the
    /// export's clock: `from` before `to`, both within the range.
    struct Step: Equatable {
        var from: Int
        var to: Int
        var occupied: Int
    }
    /// The figures and the steps of one range, from one sweep.
    struct Activity: Equatable {
        var summary: Summary
        /// In order. Two steps that touch are one run of the line; where one ends before the next begins, nothing was
        /// covered between them and the line breaks.
        var steps: [Step]
    }

    /// The figures for the numbered pool `pool`, or for the first numbered pool the export lists, over the export's window
    /// or its last `seconds`. Nil where it lists no place of that pool.
    func summary(pool: String? = nil, seconds: Int? = nil) -> Summary? { activity(pool: pool, seconds: seconds)?.summary }

    /// The figures and the chart's steps for the numbered pool over the export's window or its last `seconds` (S-121).
    func activity(pool: String? = nil, seconds: Int? = nil) -> Activity? {
        guard let id = pool ?? places.first(where: { $0.poolClass == "numbered" })?.pool else { return nil }
        let kept = places.filter { $0.poolClass == "numbered" && $0.pool == id }
        guard !kept.isEmpty else { return nil }
        let window = max(0, min(windowSeconds, seconds ?? windowSeconds)) * 1000
        // Clipped at both ends of the range: nothing before its start and nothing after the clock.
        func milliseconds(_ seconds: Double) -> Int { min(0, max(-window, Int((seconds * 1000).rounded()))) }
        // Each place's observed stretches in order, with what the export leaves out of them unknown.
        let observed: [[(occupied: Bool, from: Int, to: Int)]] = kept.map { place in
            place.spans.compactMap { span in
                let occupied: Bool
                switch span.state {
                case HoldHistory.Interval.State.held.rawValue, HoldHistory.Interval.State.unconfirmed.rawValue: occupied = true
                case HoldHistory.Interval.State.idle.rawValue: occupied = false
                default: return nil
                }
                let from = milliseconds(span.from), to = milliseconds(span.to)
                return to > from ? (occupied, from, to) : nil
            }
        }
        var edges: Set<Int> = [-window, 0]
        for stretches in observed { for stretch in stretches { edges.insert(stretch.from); edges.insert(stretch.to) } }
        let sorted = edges.sorted()
        var summary = Summary(places: kept.count, windowMilliseconds: window, coveredMilliseconds: 0, fullMilliseconds: 0, peak: 0,
                              idleSlotMilliseconds: 0, occupiedSlotMilliseconds: 0)
        var steps: [Step] = []
        var cursors = Array(repeating: 0, count: observed.count)
        // Between two neighbouring edges nothing changes, so each piece is wholly known or not, full or not.
        for (start, end) in zip(sorted, sorted.dropFirst()) {
            var occupied = 0, known = true
            for (index, stretches) in observed.enumerated() {
                while cursors[index] < stretches.count, stretches[cursors[index]].to <= start { cursors[index] += 1 }
                guard cursors[index] < stretches.count, stretches[cursors[index]].from <= start else { known = false; break }
                if stretches[cursors[index]].occupied { occupied += 1 }
            }
            guard known else { continue }
            let length = end - start
            summary.coveredMilliseconds += length
            summary.peak = max(summary.peak, occupied)
            summary.idleSlotMilliseconds += length * (kept.count - occupied)
            summary.occupiedSlotMilliseconds += length * occupied
            if occupied == kept.count { summary.fullMilliseconds += length }
            // One step for each run of one count: a piece that carries on the step before it with the same count extends it.
            if let last = steps.last, last.to == start, last.occupied == occupied { steps[steps.count - 1].to = end }
            else { steps.append(Step(from: start, to: end, occupied: occupied)) }
        }
        return Activity(summary: summary, steps: steps)
    }
}

// MARK: - Kept across a restart (S-74)

// The monotonic clock starts again at zero after a reboot, so what is written down carries wall-clock times, from
// the injected `PresentationClock`, against one anchor per service life: the same instant read on both clocks when
// the life began. Inside a life the history keeps counting monotonic time, moved on by a day (`HoldHistoryTimeline`)
// so that the day before a monotonic zero still fits an unsigned count. Because the anchor is taken once, time the
// Mac spent asleep in one life, which the monotonic clock does not count, places that life's later intervals early
// on the wall clock by as long as it slept; the history inside the life is unaffected.
//
// A new life drops what is older than a day, keeps the part of an interval that straddles the window, holds each
// place to the cap and closes everything at the last written time: from then to its own first reading is unknown,
// even when the same holder shows on both sides. A file that cannot be decoded, is of another version, cannot be
// read, is refused or is dated after now gives an unknown earlier day, never an idle one; the host starts and reads
// as usual and its next write replaces the file. A write that is refused keeps the history in memory only.

/// Where the history is kept between service lives: one whole document, replaced at every write.
protocol HoldHistoryStore: Sendable {
    /// The document, or nil when there is none.
    func load() throws -> Data?
    func save(_ data: Data) throws
}

/// For tests and fixtures: the document in memory, with reads or writes that can be made to fail.
final class MemoryHoldHistoryStore: HoldHistoryStore, @unchecked Sendable {
    struct Refused: Error {}
    private let lock = NSLock()
    private var held: Data?
    private var failingReads = false
    private var failingWrites = false
    init(_ data: Data? = nil) { held = data }
    var data: Data? {
        get { lock.withLock { held } }
        set { lock.withLock { held = newValue } }
    }
    var readsFail: Bool {
        get { lock.withLock { failingReads } }
        set { lock.withLock { failingReads = newValue } }
    }
    var writesFail: Bool {
        get { lock.withLock { failingWrites } }
        set { lock.withLock { failingWrites = newValue } }
    }
    func load() throws -> Data? {
        try lock.withLock {
            if failingReads { throw Refused() }
            return held
        }
    }
    func save(_ data: Data) throws {
        try lock.withLock {
            if failingWrites { throw Refused() }
            held = data
        }
    }
}

/// `hold-history.json`: one regular file of the user's own, read without following a symbolic link and replaced
/// whole by an atomic rename of a private temporary file beside it, mode 0600. A link, a directory, a file with a
/// second name or another user's file in its place is refused, for reading and for writing, and left as it is.
final class FileHoldHistoryStore: HoldHistoryStore, @unchecked Sendable {
    enum Refusal: Error, Equatable { case notOwnRegularFile, tooLarge, io(Int32) }
    /// Far more than a day at the cap for every place a Mac has; a bigger file is not one this service wrote.
    static let maximumBytes = 16 * 1024 * 1024
    let file: URL
    init(file: URL) { self.file = file }

    private static func ownRegular(_ status: stat) -> Bool {
        status.st_mode & S_IFMT == S_IFREG && status.st_nlink == 1 && status.st_uid == getuid()
    }
    func load() throws -> Data? {
        let descriptor = Darwin.open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if descriptor < 0 {
            if errno == ENOENT { return nil }
            throw errno == ELOOP ? Refusal.notOwnRegularFile : Refusal.io(errno)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0, Self.ownRegular(status) else { throw Refusal.notOwnRegularFile }
        let data = try handle.read(upToCount: Self.maximumBytes + 1) ?? Data()
        guard data.count <= Self.maximumBytes else { throw Refusal.tooLarge }
        return data
    }
    func save(_ data: Data) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var existing = stat()
        if lstat(file.path, &existing) == 0 {
            guard Self.ownRegular(existing) else { throw Refusal.notOwnRegularFile }
        } else if errno != ENOENT {
            throw Refusal.io(errno)
        }
        let temporary = directory.appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString).tmp")
        let descriptor = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw Refusal.io(errno) }
        var renamed = false
        defer { if !renamed { unlink(temporary.path) } }
        do {
            defer { close(descriptor) }
            guard fchmod(descriptor, 0o600) == 0 else { throw Refusal.io(errno) }
            try data.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let written = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                    guard written > 0 else { throw Refusal.io(errno) }
                    offset += written
                }
            }
            guard fsync(descriptor) == 0 else { throw Refusal.io(errno) }
        }
        guard rename(temporary.path, file.path) == 0 else { throw Refusal.io(errno) }
        renamed = true
    }
}

/// One service life's two clocks: the wall-clock milliseconds since 1970 and the monotonic nanoseconds of one
/// instant. History times are monotonic times moved on by a day, so that a day before a monotonic zero still fits.
struct HoldHistoryTimeline: Equatable {
    static let shift = HoldHistory.windowNanoseconds
    var wall: Int64
    var monotonic: UInt64

    static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded(.down)) }
    /// The history time of a monotonic reading.
    static func time(_ monotonic: UInt64) -> UInt64 { monotonic + shift }
    /// The wall-clock milliseconds of a history time, by this life's anchor.
    func wall(time: UInt64) -> Int64 {
        let nanoseconds = Int64(clamping: time) - Int64(clamping: Self.shift) - Int64(clamping: monotonic)
        let milliseconds = nanoseconds / 1_000_000 - (nanoseconds % 1_000_000 < 0 ? 1 : 0)
        return wall + milliseconds
    }
    /// The history time of a wall-clock instant, or nil when it falls before history time zero.
    func time(wall instant: Int64) -> UInt64? {
        let (difference, under) = instant.subtractingReportingOverflow(wall)
        let (nanoseconds, over) = difference.multipliedReportingOverflow(by: 1_000_000)
        guard !under, !over else { return nil }
        let (total, past) = (Int64(clamping: monotonic) + Int64(clamping: Self.shift)).addingReportingOverflow(nanoseconds)
        return past || total < 0 ? nil : UInt64(total)
    }
}

/// The history as `hold-history.json` keeps it: every time in wall-clock milliseconds since 1970.
struct HoldHistoryFile: Codable, Equatable {
    static let currentVersion = 1
    struct Interval: Codable, Equatable {
        var state: HoldHistory.Interval.State
        var holder: String?
        var processID: Int32?
        var start: Int64
        var end: Int64
    }
    struct Place: Codable, Equatable {
        var pool: String
        var poolClass: String
        var ordinal: Int
        var slot: String
        var horizon: Int64?
        var intervals: [Interval]
    }
    var version = HoldHistoryFile.currentVersion
    /// When the last reading the history had taken in came back: the last written time.
    var writtenAt: Int64
    var places: [Place]

    #if os(macOS)
    // The export's encoding is the pairing service's; the iPad (S-89) exports nothing.
    func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
    #endif

    /// True when every time is in order and none is later than the last written time.
    var isConsistent: Bool {
        var keys = Set<String>()
        for place in places {
            guard place.ordinal >= 1, place.poolClass == "numbered" || place.poolClass == "reserved",
                  keys.insert("\(place.pool)#\(place.ordinal)").inserted else { return false }
            var previous = place.horizon ?? Int64.min
            guard previous <= writtenAt else { return false }
            for interval in place.intervals {
                guard interval.start >= previous, interval.start <= interval.end, interval.end <= writtenAt else { return false }
                previous = interval.end
            }
        }
        return true
    }
}

extension HoldHistory {
    /// What a new life found in its store.
    enum Restore: Equatable {
        /// No document: the earlier day is unknown.
        case absent
        case restored
        /// A document that could not be read, decoded or trusted: the earlier day is unknown, and the next write replaces it.
        case unreadable
    }

    /// The history as the store keeps it, by this life's anchor. Nil before the first reading.
    func file(_ timeline: HoldHistoryTimeline) -> HoldHistoryFile? {
        guard let latest else { return nil }
        return HoldHistoryFile(writtenAt: timeline.wall(time: latest), places: places.map { place in
            HoldHistoryFile.Place(pool: place.pool, poolClass: place.poolClass, ordinal: place.ordinal, slot: place.slot,
                                  horizon: place.horizon.map(timeline.wall(time:)), intervals: place.intervals.map { interval in
                HoldHistoryFile.Interval(state: interval.state, holder: interval.holder, processID: interval.processID,
                                         start: timeline.wall(time: interval.start), end: timeline.wall(time: interval.end))
            })
        })
    }

    /// A new life at the monotonic time `at`, begun from what `store` kept: the last day of it, every place closed.
    static func restoring(from store: any HoldHistoryStore, timeline: HoldHistoryTimeline, at monotonic: UInt64,
                          cap: Int = HoldHistory.defaultCap) -> (history: HoldHistory, outcome: Restore) {
        let empty = HoldHistory(cap: cap)
        let data: Data?
        do { data = try store.load() } catch { return (empty, .unreadable) }
        guard let data else { return (empty, .absent) }
        let now = timeline.wall(time: HoldHistoryTimeline.time(monotonic))
        guard let file = try? JSONDecoder().decode(HoldHistoryFile.self, from: data), file.version == HoldHistoryFile.currentVersion,
              file.writtenAt <= now, file.isConsistent else { return (empty, .unreadable) }
        let cutoff = now - Int64(windowNanoseconds / 1_000_000)
        var history = empty
        for stored in file.places {
            var place = Place(pool: stored.pool, poolClass: stored.poolClass, ordinal: stored.ordinal, slot: stored.slot)
            if let horizon = stored.horizon, horizon >= cutoff { place.horizon = timeline.time(wall: horizon) }
            for interval in stored.intervals where interval.end >= cutoff {
                guard let start = timeline.time(wall: max(interval.start, cutoff)), let end = timeline.time(wall: interval.end) else { continue }
                place.intervals.append(Interval(state: interval.state, holder: interval.holder, processID: interval.processID, start: start, end: end))
            }
            while place.intervals.count > history.cap {
                let dropped = place.intervals.removeFirst()
                place.horizon = max(place.horizon ?? 0, dropped.end)
            }
            history.places.append(place)
        }
        return (history, .restored)
    }

    /// The day as the monotonic time `now` finds it, for history times made by `HoldHistoryTimeline.time`.
    func export(monotonic now: UInt64) -> Export {
        var export = export(now: HoldHistoryTimeline.time(now))
        export.clockNanoseconds = now
        return export
    }
}

// MARK: - Replay

// A replay is a Mac capture's; the iPad (S-89) keeps no history file.
#if os(macOS)
/// `--history-replay <absolute .jsonl>`: timed pools readings fed through the pools decoder and `HoldHistory` on the
/// file's own monotonic clock, then the day as that clock finds it at the end. It reads that one file: no lease, no
/// adapter, no process. One JSON object a line, times in seconds on the replay's clock:
///
/// - `{"at": 7200, "pools": {…}}` one reading; `{"from": 7200, "to": 28800, "every": 15, "pools": {…}}` one every
///   15 seconds from the first time to the last, inclusive. `pools` is a pool report as the owner writes it, read as
///   the service reads one: a report it does not support is a failed read.
/// - `{"at": …, "failed": "adapterFailed"}`, or the same with `from`, `to` and `every`: reads that failed. The
///   service then keeps the last good report as last known, which is never current.
/// - `{"at": …, "restart": true}`: the service starts again with what its store kept, or with nothing without one.
/// - `{"clock": 86400}`: when the export is made. Required; the last one counts.
/// - `{"wall": 1800090000}`: the wall-clock time at the replay's clock zero, in seconds since 1970, before any reading
///   or restart (S-74). Without it, `FixtureClock`'s. A replay takes both its clocks from its file.
///
/// No line for a span is a span nobody read: a stopped service or a sleeping Mac. With a store (`--history-file`) the
/// replay's service starts at its first reading from what the store kept, and leaves its own day in the store after
/// every line that read; a store that will not take it leaves the day in memory only, as the service does.
enum HoldHistoryReplay {
    enum Failure: Error, Equatable { case unreadable, malformed(line: Int), noClock }
    /// Readings one line may ask for, so a mistyped `every` cannot run for ever.
    static let mostReadingsPerLine = 100_000

    private struct Line: Decodable {
        var at: Double?
        var from: Double?
        var to: Double?
        var every: Double?
        var failed: String?
        var restart: Bool?
        var clock: Double?
        var wall: Double?
    }

    static func run(_ url: URL, store: (any HoldHistoryStore)? = nil) throws -> HoldHistory.Export {
        try replay(url, store: store).export
    }

    static func run(lines: [Data], store: (any HoldHistoryStore)? = nil) throws -> HoldHistory.Export {
        try replay(lines: lines, store: store).export
    }

    /// The day the replay makes, and the pools as its last reading left them, for a picture of the replay (S-52). Nil
    /// pools where the file has no reading.
    static func replay(_ url: URL, store: (any HoldHistoryStore)? = nil) throws -> (export: HoldHistory.Export, pools: ResourceRowsContent?) {
        guard let text = try? Data(contentsOf: url) else { throw Failure.unreadable }
        return try replay(lines: text.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { Data($0) }, store: store)
    }

    static func replay(lines: [Data], store: (any HoldHistoryStore)? = nil) throws -> (export: HoldHistory.Export, pools: ResourceRowsContent?) {
        var history = HoldHistory()
        var shown: ResourceRowsContent?
        var kept: PoolReport?
        var clock: UInt64 = 0
        var exportAt: UInt64?
        var timeline = HoldHistoryTimeline(wall: HoldHistoryTimeline.milliseconds(FixtureClock().now()), monotonic: 0)
        var begun = false
        /// A service life starts at `time`: from its store's day, or from nothing.
        func begin(at time: UInt64) {
            begun = true
            history = store.map { HoldHistory.restoring(from: $0, timeline: timeline, at: time).history } ?? HoldHistory()
        }
        func nanoseconds(_ seconds: Double, line: Int) throws -> UInt64 {
            guard seconds.isFinite, seconds >= 0, seconds < 9_000_000_000 else { throw Failure.malformed(line: line) }
            return UInt64((seconds * 1_000_000_000).rounded())
        }
        for (offset, raw) in lines.enumerated() {
            let number = offset + 1
            guard raw.contains(where: { ![UInt8(ascii: " "), UInt8(ascii: "\r"), UInt8(ascii: "\t")].contains($0) }) else { continue }
            guard let line = try? JSONDecoder().decode(Line.self, from: raw),
                  let object = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { throw Failure.malformed(line: number) }
            if let at = line.clock { exportAt = try nanoseconds(at, line: number); continue }
            if let wall = line.wall {
                guard !begun, wall.isFinite, wall >= 0, wall < 100_000_000_000 else { throw Failure.malformed(line: number) }
                timeline.wall = Int64((wall * 1000).rounded()); continue
            }
            if line.restart == true {
                if let at = line.at { clock = max(clock, try nanoseconds(at, line: number)) }
                kept = nil; begin(at: clock); continue
            }
            let report = try object["pools"].map { body -> Data in
                guard JSONSerialization.isValidJSONObject(body), let data = try? JSONSerialization.data(withJSONObject: body) else {
                    throw Failure.malformed(line: number)
                }
                return data
            }
            guard (report == nil) != (line.failed == nil) else { throw Failure.malformed(line: number) }
            var times: [UInt64] = []
            if let at = line.at, line.from == nil, line.to == nil, line.every == nil {
                times = [try nanoseconds(at, line: number)]
            } else if line.at == nil, let from = line.from, let to = line.to, let every = line.every, to >= from {
                let first = try nanoseconds(from, line: number), last = try nanoseconds(to, line: number), step = try nanoseconds(every, line: number)
                guard step > 0, (last - first) / step < UInt64(mostReadingsPerLine) else { throw Failure.malformed(line: number) }
                times = Array(stride(from: first, through: last, by: Int(step)))
            } else { throw Failure.malformed(line: number) }
            // As `ResourceObservationClient` reads one: a good report replaces the kept one; anything else keeps it as last known.
            var failure = line.failed
            if let report {
                if let decoded = try? PoolReport.decode(report), decoded.isSupported { kept = decoded } else { failure = "schemaUnsupported" }
            }
            let content = ResourceRowsContent(kept, failure: failure, ageSeconds: nil)
            shown = content
            if !begun, let first = times.first { begin(at: first) }
            for time in times {
                clock = time
                history.record(content, receivedAt: HoldHistoryTimeline.time(clock))
            }
            if let store, let file = history.file(timeline), let data = try? file.json() { try? store.save(data) }
        }
        guard let exportAt else { throw Failure.noClock }
        if !begun { begin(at: exportAt) }
        return (history.export(monotonic: exportAt), shown)
    }
}
#endif
