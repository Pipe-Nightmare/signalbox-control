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
// where it ended, which the export says. Kept in memory: a new service begins an empty day whose earlier part is
// unknown. Keeping the day across a restart is S-74, which writes and reads back this value.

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
        func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
    }
}

// MARK: - Replay

/// `--history-replay <absolute .jsonl>`: timed pools readings fed through the pools decoder and `HoldHistory` on the
/// file's own monotonic clock, then the day as that clock finds it at the end. It reads that one file: no lease, no
/// adapter, no process. One JSON object a line, times in seconds on the replay's clock:
///
/// - `{"at": 7200, "pools": {…}}` one reading; `{"from": 7200, "to": 28800, "every": 15, "pools": {…}}` one every
///   15 seconds from the first time to the last, inclusive. `pools` is a pool report as the owner writes it, read as
///   the service reads one: a report it does not support is a failed read.
/// - `{"at": …, "failed": "adapterFailed"}`, or the same with `from`, `to` and `every`: reads that failed. The
///   service then keeps the last good report as last known, which is never current.
/// - `{"at": …, "restart": true}`: the service starts again with nothing kept.
/// - `{"clock": 86400}`: when the export is made. Required; the last one counts.
///
/// No line for a span is a span nobody read: a stopped service or a sleeping Mac.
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
    }

    static func run(_ url: URL) throws -> HoldHistory.Export {
        guard let text = try? Data(contentsOf: url) else { throw Failure.unreadable }
        return try run(lines: text.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).map { Data($0) })
    }

    static func run(lines: [Data]) throws -> HoldHistory.Export {
        var history = HoldHistory()
        var kept: PoolReport?
        var clock: UInt64 = 0
        var exportAt: UInt64?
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
            if line.restart == true {
                if let at = line.at { clock = max(clock, try nanoseconds(at, line: number)) }
                kept = nil; history = HoldHistory(); continue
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
            for time in times {
                clock = time
                history.record(content, receivedAt: clock)
            }
        }
        guard let exportAt else { throw Failure.noClock }
        return history.export(now: exportAt)
    }
}
