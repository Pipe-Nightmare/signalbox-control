import CryptoKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// S-51: the service remembers who held each slot for a day. Every reading here is written by the test or read from
// `history-day.jsonl`, a synthetic day; the one real report is the adapter's own output over an isolated lease root.

// MARK: - Doubles

private let second: UInt64 = 1_000_000_000
private let t0: UInt64 = 5_000 * second
private final class StepClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock()
    private var now: UInt64
    init(_ start: UInt64 = t0) { now = start }
    func nowNanoseconds() -> UInt64 { lock.withLock { now } }
    func advance(seconds: UInt64) { lock.withLock { now += seconds * second } }
}
/// A pause the test opens one turn at a time, so each refresh is one more read.
private actor Turnstile {
    private var permits = 0
    private var finished = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if finished { try? await Task.sleep(for: .seconds(3600)); return }
        if permits > 0 { permits -= 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() { if waiters.isEmpty { permits += 1 } else { waiters.removeFirst().resume() } }
    func finish() { finished = true; let all = waiters; waiters = []; all.forEach { $0.resume() } }
}
/// Gives the readings in order, then the last one again.
private final class ScriptedPools: ResourceObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var readings: [ResourceReading]
    init(_ readings: [ResourceReading]) { self.readings = readings }
    func observe() async -> ResourceReading { lock.withLock { readings.count > 1 ? readings.removeFirst() : readings[0] } }
}
/// The wall clock, moved by the test alongside the monotonic one (S-74).
private final class WallClock: PresentationClock, @unchecked Sendable {
    private let lock = NSLock()
    private var instant: Date
    init(_ seconds: TimeInterval = 1_800_000_000) { instant = Date(timeIntervalSince1970: seconds) }
    func now() -> Date { lock.withLock { instant } }
    func advance(seconds: TimeInterval) { lock.withLock { instant += seconds } }
}
private struct IdleStudio: StudioObserving { func observe() async -> StudioState { .notObserved } }
private struct Accepting: PeerValidating { func validate(_ peer: PeerCredentials) -> PeerDecision { .accepted } }

// MARK: - Readings

/// A holder as the pool report writes one: live and confirmed, or present but unconfirmed.
private struct Holder { var label: String; var pid: Int32; var live = true }

/// A pool report with a numbered pool of `numbered.count` slots (nil is idle), a reserved landing gate held by
/// `gate`'s runner or free, and an allowance, which owns no place.
private func report(_ numbered: [Holder?], gate: Holder? = nil, gateState: String = "available", numberedState: String = "available",
                    capacityKnown: Bool = true) throws -> PoolReport {
    func holder(_ h: Holder) -> [String: Any] {
        ["state": h.live ? "held" : "unknown", "liveness": h.live ? "live" : "absent", "label": h.label, "identity": ["pid": h.pid]]
    }
    let slots: [[String: Any]] = numbered.enumerated().map { index, h in
        guard let h else { return ["id": "slot-\(index + 1)", "state": "idle"] }
        return ["id": "slot-\(index + 1)", "state": h.live ? "held" : "unknown", "holder": holder(h)]
    }
    let held = numbered.compactMap { $0 }.count
    let gateSlots: [[String: Any]] = gate.map { [["id": "slot-gate-\($0.pid)", "state": "held", "holder": holder($0), "runner_pid": $0.pid]] } ?? []
    let object: [String: Any] = [
        "schema_version": 1, "kind": PoolReport.kind, "api": PoolReport.api,
        "pools": [
            ["id": "numbered", "class": "numbered", "capacity": ["value": capacityKnown ? numbered.count as Any : NSNull(), "origin": "configuration"],
             "state": numberedState, "held": held, "unknown": 0, "free": numbered.count - held, "slots": slots,
             "waits": ["recorded": true, "tickets": [String]()]],
            ["id": "gate", "class": "reserved", "capacity": ["value": 1, "origin": "configuration"], "state": gateState,
             "held": gateSlots.count, "unknown": 0, "free": 1 - gateSlots.count, "slots": gateSlots, "waits": ["recorded": true, "tickets": [String]()]],
            ["id": "ios", "class": "shared", "capacity": ["value": 1, "origin": "follows_build_lease"], "state": "available",
             "held": 0, "unknown": 0, "free": 1, "slots": [["id": "ios-1", "state": "idle"]], "waits": ["recorded": false]],
            ["id": "render", "class": "allowance", "capacity": ["value": 1, "origin": "owner_default"], "state": "available",
             "members": [String](), "waits": ["recorded": true, "tickets": [String]()]],
        ],
        "resource_waits": ["lanes": [Any](), "tickets": [Any]()],
    ]
    return try PoolReport.decode(JSONSerialization.data(withJSONObject: object))
}
private func good(_ numbered: [Holder?], gate: Holder? = nil, gateState: String = "available", numberedState: String = "available",
                  capacityKnown: Bool = true) throws -> ResourceRowsContent {
    ResourceRowsContent(try report(numbered, gate: gate, gateState: gateState, numberedState: numberedState, capacityKnown: capacityKnown),
                        failure: nil, ageSeconds: nil)
}
/// The last good report kept after a read that failed: last known, never current.
private func failed(_ kept: [Holder?]) throws -> ResourceRowsContent {
    ResourceRowsContent(try report(kept), failure: "adapterFailed", ageSeconds: 10)
}
private func reading(_ content: ResourceRowsContent) -> ResourceReading { ResourceReading(resources: content, queues: .notObserved) }

private let a = Holder(label: "verify app", pid: 101)
private let b = Holder(label: "coverage sweep", pid: 202)

/// One place's spans as short words: state, holder, from and to in seconds before the clock.
private func spans(_ export: HoldHistory.Export, _ pool: String = "numbered", _ place: Int = 1) -> [String] {
    (export.places.first { $0.pool == pool && $0.place == place }?.spans ?? []).map { span in
        [span.state, span.holder.map { "\($0)#\(span.processID.map(String.init) ?? "-")" }, "\(span.from)…\(span.to)"].compactMap { $0 }.joined(separator: " ")
    }
}
private func fixtureURL(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/" + name)
}
private func lines(_ objects: [[String: Any]]) throws -> [Data] { try objects.map { try JSONSerialization.data(withJSONObject: $0) } }
/// A numbered pool alone, as the owner writes its report: what a replay line carries.
private func rawReport(_ numbered: [Holder?]) throws -> Data {
    let slots: [[String: Any]] = numbered.enumerated().map { index, h in
        guard let h else { return ["id": "slot-\(index + 1)", "state": "idle"] }
        return ["id": "slot-\(index + 1)", "state": "held", "holder": ["state": "held", "liveness": "live", "label": h.label, "identity": ["pid": h.pid]]]
    }
    let held = numbered.compactMap { $0 }.count
    return try JSONSerialization.data(withJSONObject: [
        "schema_version": 1, "kind": PoolReport.kind, "api": PoolReport.api,
        "pools": [["id": "numbered", "class": "numbered", "capacity": ["value": numbered.count, "origin": "configuration"], "state": "available",
                   "held": held, "unknown": 0, "free": numbered.count - held, "slots": slots, "waits": ["recorded": true, "tickets": [String]()]]],
        "resource_waits": ["lanes": [Any](), "tickets": [Any]()],
    ] as [String: Any])
}

// MARK: - Real-source helpers

private func fingerprint(_ root: URL) throws -> [String] {
    var records: [String] = []
    let manager = FileManager.default
    var paths = [root.path]
    if let walker = manager.enumerator(atPath: root.path) { paths += walker.compactMap { $0 as? String }.map { root.path + "/" + $0 } }
    for path in paths.sorted() {
        let attributes = try manager.attributesOfItem(atPath: path)
        var digest = "-"
        if (attributes[.type] as? FileAttributeType) == .typeRegular {
            digest = SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: path))).map { String(format: "%02x", $0) }.joined()
        }
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        records.append("\(path)|\(attributes[.size] ?? 0)|\(modified)|\(attributes[.posixPermissions] ?? 0)|\(digest)")
    }
    return records
}
private func ownStart() throws -> String {
    let process = Process(); let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/ps"); process.arguments = ["-axo", "pid=,lstart="]
    process.environment = ["LC_ALL": "C"]; process.standardOutput = pipe
    try process.run(); let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
    let pid = String(ProcessInfo.processInfo.processIdentifier)
    let line = try #require(String(decoding: data, as: UTF8.self).split(separator: "\n").first { $0.split(separator: " ").first.map(String.init) == pid })
    return line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)
}
private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("control-history-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root.resolvingSymlinksInPath()
}
private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: false, encoding: .utf8)
}
private func eventually(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<200 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(25))
    }
    return false
}
/// One service life on `store`: it reads each of `readings` in turn, `every` seconds apart on both clocks, and gives
/// the day as it stands after the last, with the host it ran on.
private func life(_ store: any HoldHistoryStore, _ readings: [ResourceReading], monotonic: StepClock, wall: WallClock,
                  every: UInt64 = 5) async throws -> (export: HoldHistory.Export, host: ControlServiceHost) {
    let turn = Turnstile()
    let host = ControlServiceHost(observer: IdleStudio(), pause: { await turn.wait() }, resources: ScriptedPools(readings),
                                  monotonic: monotonic, history: store, wallClock: wall)
    let attached = try await host.attach()
    for step in readings.indices.dropFirst() {
        let before = try await host.snapshot(attached.client).cursor ?? 0
        monotonic.advance(seconds: every); wall.advance(seconds: TimeInterval(every)); await turn.release()
        let read = await eventually { ((try? await host.snapshot(attached.client).cursor) ?? 0) >= before + 2 }
        #expect(read, Comment(rawValue: "read \(step)"))
    }
    let snapshot = try await host.snapshot(attached.client)
    let export = try #require(snapshot.history)
    await host.stopObserving(); await turn.finish()
    return (export, host)
}
private func decoded(_ data: Data?) throws -> HoldHistoryFile { try JSONDecoder().decode(HoldHistoryFile.self, from: try #require(data)) }
/// `FixtureClock`'s instant, in the history file's wall-clock milliseconds.
private let fixtureWall: Int64 = 1_800_000_000_000
private let hourMs: Int64 = 3_600_000
private func stored(_ holder: String, from: Int64, to: Int64, before now: Int64 = fixtureWall) -> HoldHistoryFile.Interval {
    HoldHistoryFile.Interval(state: .held, holder: holder, processID: 1, start: now - from, end: now - to)
}
private func storedPlace(_ ordinal: Int, horizon: Int64? = nil, _ intervals: [HoldHistoryFile.Interval]) -> HoldHistoryFile.Place {
    HoldHistoryFile.Place(pool: "numbered", poolClass: "numbered", ordinal: ordinal, slot: "slot-\(ordinal)", horizon: horizon, intervals: intervals)
}

/// One place of an export, with these spans in seconds before the clock (S-53).
private func exportPlace(_ ordinal: Int, _ spans: [(String, Double, Double)], pool: String = "numbered",
                         poolClass: String = "numbered") throws -> HoldHistory.Export.Place {
    let object: [String: Any] = ["pool": pool, "poolClass": poolClass, "place": ordinal, "slot": "slot-\(ordinal)", "from": -86_400.0,
                                 "spans": spans.map { ["state": $0.0, "from": $0.1, "to": $0.2] }]
    return try JSONDecoder().decode(HoldHistory.Export.Place.self, from: try JSONSerialization.data(withJSONObject: object))
}
@Suite(.serialized) @MainActor struct HoldHistoryTests {
    // MARK: Intervals

    @Test func aHolderSeenAcrossThreeReadingsIsOneIntervalAndAChangeOfHolderOpensAnother() throws {
        var history = HoldHistory()
        for step in 0..<3 { #expect(history.record(try good([a, nil]), receivedAt: t0 + UInt64(step) * 10 * second)) }
        var export = history.export(now: t0 + 20 * second)
        #expect(spans(export) == ["unknown -86400.0…-20.0", "held verify app#101 -20.0…0.0"])
        #expect(history.places.first { $0.pool == "numbered" && $0.ordinal == 1 }?.intervals.count == 1)
        // Idle throughout is one idle interval, beside it.
        #expect(spans(export, "numbered", 2) == ["unknown -86400.0…-20.0", "idle -20.0…0.0"])

        // Another holder: the first interval ends at its last sighting and the new one starts at its first. When the
        // change happened between the two readings is not known, so that span is unknown, not given to either.
        history.record(try good([b, nil]), receivedAt: t0 + 30 * second)
        history.record(try good([b, nil]), receivedAt: t0 + 40 * second)
        export = history.export(now: t0 + 45 * second)
        #expect(spans(export) == ["unknown -86400.0…-45.0", "held verify app#101 -45.0…-25.0", "unknown -25.0…-15.0",
                                  "held coverage sweep#202 -15.0…-5.0", "unknown -5.0…0.0"])
        // The same label under another process is another holder.
        var again = HoldHistory()
        again.record(try good([a]), receivedAt: t0)
        again.record(try good([Holder(label: a.label, pid: 999)]), receivedAt: t0 + 5 * second)
        #expect(spans(again.export(now: t0 + 5 * second)) == ["unknown -86400.0…-5.0", "held verify app#101 -5.0…-5.0",
                                                                "unknown -5.0…0.0", "held verify app#999 0.0…0.0"])
        // A holder that goes leaves its place idle from the next reading.
        var freed = HoldHistory()
        freed.record(try good([a]), receivedAt: t0)
        freed.record(try good([nil]), receivedAt: t0 + 5 * second)
        #expect(spans(freed.export(now: t0 + 5 * second)) == ["unknown -86400.0…-5.0", "held verify app#101 -5.0…-5.0",
                                                                "unknown -5.0…0.0", "idle 0.0…0.0"])
    }

    @Test func aFailedReadOrAnUnobservedSpanBetweenTwoHoldsIsUnknown() throws {
        // The same holder at both ends of a failed read: the span between is unknown, not held.
        var history = HoldHistory()
        history.record(try good([a]), receivedAt: t0)
        history.record(try good([a]), receivedAt: t0 + 5 * second)
        history.record(try failed([a]), receivedAt: t0 + 10 * second)
        history.record(try good([a]), receivedAt: t0 + 15 * second)
        #expect(spans(history.export(now: t0 + 20 * second)) == ["unknown -86400.0…-20.0", "held verify app#101 -20.0…-15.0",
                                                                  "unknown -15.0…-5.0", "held verify app#101 -5.0…-5.0", "unknown -5.0…0.0"])
        // A report the service could not read at all, with nothing kept, is no reading of any place either.
        var unread = HoldHistory()
        unread.record(try good([a]), receivedAt: t0)
        unread.record(ResourceRowsContent(nil, failure: "adapterFailed", ageSeconds: nil), receivedAt: t0 + 5 * second)
        unread.record(try good([a]), receivedAt: t0 + 10 * second)
        #expect(spans(unread.export(now: t0 + 10 * second)).filter { $0.hasPrefix("unknown") } == ["unknown -86400.0…-10.0", "unknown -10.0…0.0"])

        // No reading for longer than a source may go before it is stale (a sleeping Mac, a stopped service): unknown.
        // Readings that close together are one unbroken interval.
        var sleep = HoldHistory()
        sleep.record(try good([a]), receivedAt: t0)
        sleep.record(try good([a]), receivedAt: t0 + 30 * second)
        sleep.record(try good([a]), receivedAt: t0 + 61 * second)
        #expect(spans(sleep.export(now: t0 + 61 * second)) == ["unknown -86400.0…-61.0", "held verify app#101 -61.0…-31.0",
                                                                "unknown -31.0…0.0", "held verify app#101 0.0…0.0"])
        // After the last reading nothing is observed yet: the tail is unknown however short.
        #expect(spans(sleep.export(now: t0 + 63 * second)).last == "unknown -2.0…0.0")
        // A reading older than one already counted is not counted.
        #expect(!sleep.record(try good([b]), receivedAt: t0 + 60 * second))
        #expect(spans(sleep.export(now: t0 + 61 * second)).allSatisfy { !$0.contains("coverage sweep") })
    }

    @Test func aPlaceNothingCurrentDescribesIsUnknownAndAReservedPoolNeverAppearsUnderTheNumberedPool() throws {
        var history = HoldHistory()
        history.record(try good([a, nil], gate: Holder(label: "merge queue runner", pid: 301)), receivedAt: t0)
        history.record(try good([a, nil], gate: Holder(label: "merge queue runner", pid: 301)), receivedAt: t0 + 5 * second)
        // The gate's place is named for its runner: another runner holds the same place, keyed by its position.
        history.record(try good([a, nil], gate: Holder(label: "merge queue runner", pid: 302)), receivedAt: t0 + 10 * second)
        var export = history.export(now: t0 + 10 * second)
        // Only numbered and reserved places: never the shared pool, never the allowance, which owns none.
        #expect(export.places.map { "\($0.pool)#\($0.place)" } == ["numbered#1", "numbered#2", "gate#1"])
        #expect(export.places.map(\.poolClass) == ["numbered", "numbered", "reserved"])
        #expect(export.places.map(\.slot) == ["slot-1", "slot-2", "slot-gate-302"])
        #expect(spans(export, "gate") == ["unknown -86400.0…-10.0", "held merge queue runner#301 -10.0…-5.0", "unknown -5.0…0.0",
                                          "held merge queue runner#302 0.0…0.0"])
        #expect(export.places.filter { $0.pool == "numbered" }.allSatisfy { $0.spans.allSatisfy { $0.holder?.contains("runner") != true } })

        // The gate's owner could not read its records: its place is unknown, the numbered pool carries on.
        history.record(try good([a, nil], gateState: "unknown"), receivedAt: t0 + 15 * second)
        history.record(try good([a, nil]), receivedAt: t0 + 20 * second)
        export = history.export(now: t0 + 20 * second)
        #expect(spans(export, "gate").suffix(3) == ["held merge queue runner#302 -10.0…-10.0", "unknown -10.0…0.0", "idle 0.0…0.0"])
        #expect(spans(export) == ["unknown -86400.0…-20.0", "held verify app#101 -20.0…0.0"])
        // A listed slot nothing current calls free (its pool's free count is not known) is unread, not idle; a held place
        // in a pool its owner could not read says nothing either.
        var unread = HoldHistory()
        unread.record(try good([a, nil]), receivedAt: t0)
        unread.record(try good([a, nil], capacityKnown: false), receivedAt: t0 + 5 * second)
        unread.record(try good([a, nil]), receivedAt: t0 + 10 * second)
        #expect(spans(unread.export(now: t0 + 10 * second), "numbered", 2) == ["unknown -86400.0…-10.0", "idle -10.0…-10.0", "unknown -10.0…0.0", "idle 0.0…0.0"])
        #expect(spans(unread.export(now: t0 + 10 * second)) == ["unknown -86400.0…-10.0", "held verify app#101 -10.0…0.0"])
        unread.record(try good([a, nil], numberedState: "unknown"), receivedAt: t0 + 15 * second)
        unread.record(try good([a, nil]), receivedAt: t0 + 20 * second)
        #expect(spans(unread.export(now: t0 + 20 * second)) == ["unknown -86400.0…-20.0", "held verify app#101 -20.0…-10.0", "unknown -10.0…0.0",
                                                                 "held verify app#101 0.0…0.0"])
        // A place the next reading does not list at all stops where it was last seen.
        history.record(try good([a]), receivedAt: t0 + 25 * second)
        history.record(try good([a, nil]), receivedAt: t0 + 30 * second)
        #expect(spans(history.export(now: t0 + 30 * second), "numbered", 2).suffix(3) == ["idle -30.0…-10.0", "unknown -10.0…0.0", "idle 0.0…0.0"])
    }

    @Test func anUnconfirmedHolderIsUnconfirmedOccupancyAndAChangeOfConfirmationKeepsThePlaceHeld() throws {
        let ghost = Holder(label: "pre-push check", pid: 303, live: false)
        var history = HoldHistory()
        history.record(try good([ghost]), receivedAt: t0)
        history.record(try good([ghost]), receivedAt: t0 + 5 * second)
        let place = try #require(history.places.first)
        #expect(place.intervals.map(\.state) == [.unconfirmed] && place.intervals.map(\.confirmed) == [false])
        // The same holder, now confirmed by its owner: occupied throughout, no unknown between.
        history.record(try good([Holder(label: ghost.label, pid: ghost.pid)]), receivedAt: t0 + 10 * second)
        #expect(spans(history.export(now: t0 + 10 * second)) == ["unknown -86400.0…-10.0", "unconfirmed pre-push check#303 -10.0…0.0",
                                                                  "held pre-push check#303 0.0…0.0"])
        #expect(history.places.first?.intervals.last?.confirmed == true)
    }

    // MARK: Bounds

    @Test func intervalsOlderThanADayGoAndTheCapReportsAShorterWindow() throws {
        var history = HoldHistory()
        history.record(try good([a]), receivedAt: t0)
        // An hour later another holder is read every 20 seconds for two hours.
        for step in 0...360 { history.record(try good([b]), receivedAt: t0 + 3600 * second + UInt64(step) * 20 * second) }
        // A day after the first reading it is the window's first instant; a moment later it has gone.
        let day = HoldHistory.windowNanoseconds
        #expect(spans(history.export(now: t0 + day)).prefix(2) == ["held verify app#101 -86400.0…-86400.0", "unknown -86400.0…-82800.0"])
        history.record(try good([b]), receivedAt: t0 + day + second)
        #expect(history.places.first?.intervals.map(\.holder) == ["coverage sweep", "coverage sweep"])
        let export = history.export(now: t0 + day + 7200 * second)
        // An interval begun before the window is cut at its start.
        #expect(spans(export).prefix(2) == ["held coverage sweep#202 -86400.0…-82800.0", "unknown -82800.0…-7199.0"])
        #expect(export.windowSeconds == 86400 && export.places.first?.from == -86400)

        // An unchanged holder is one interval however often it is read: the cap is never reached by it.
        var capped = HoldHistory(cap: 3)
        for step in 0..<50 { capped.record(try good([a]), receivedAt: t0 + UInt64(step) * 5 * second) }
        #expect(capped.places.first?.intervals.count == 1 && capped.export(now: t0 + 245 * second).places.first?.from == -86400)
        // Changes past the cap drop the oldest, and the place's window now starts where the dropped one ended.
        capped.record(try good([b]), receivedAt: t0 + 300 * second)
        capped.record(try good([a]), receivedAt: t0 + 400 * second)
        capped.record(try good([b]), receivedAt: t0 + 500 * second)
        let shortened = capped.export(now: t0 + 500 * second)
        #expect(capped.places.first?.intervals.count == 3 && capped.places.first?.horizon == t0 + 245 * second)
        #expect(shortened.places.first?.from == -255 && shortened.windowSeconds == 86400)
        #expect(spans(shortened) == ["unknown -255.0…-200.0", "held coverage sweep#202 -200.0…-200.0", "unknown -200.0…-100.0",
                                     "held verify app#101 -100.0…-100.0", "unknown -100.0…0.0", "held coverage sweep#202 0.0…0.0"])
        #expect(HoldHistory(cap: 0).cap == 1)
    }

    // MARK: The service

    @Test func theServiceRecordsEveryPoolsReadAndARestartLeavesTheEarlierDayUnknown() async throws {
        let clock = StepClock(), turn = Turnstile()
        let pools = ScriptedPools([reading(try good([a, nil])), reading(try good([a, nil])), reading(try failed([a, nil])), reading(try good([b, nil]))])
        let host = ControlServiceHost(observer: IdleStudio(), pause: { await turn.wait() }, resources: pools, monotonic: clock)
        let attached = try await host.attach()
        let id = attached.client
        #expect(attached.snapshot.history?.places.map(\.slot) == ["slot-1", "slot-2", "gate#1"])
        #expect(attached.snapshot.history.map { spans($0) } == ["unknown -86400.0…0.0", "held verify app#101 0.0…0.0"])
        func goodPoolReads() async -> UInt64 { (try? await host.snapshot(id).freshness?.first { $0.source == SourceAge.pools }?.sequence) ?? 0 }
        func reads() async -> Int { (try? await host.snapshot(id).cursor).map { Int($0) } ?? 0 }
        for step in 1...3 {
            let before = await reads()
            clock.advance(seconds: 5); await turn.release()
            let read = await eventually { await reads() >= before + 2 }
            #expect(read, Comment(rawValue: "read \(step)"))
        }
        let snapshot = try await host.snapshot(id)
        #expect(await goodPoolReads() == 3)
        let history = try #require(snapshot.history)
        #expect(spans(history) == ["unknown -86400.0…-15.0", "held verify app#101 -15.0…-10.0", "unknown -10.0…0.0", "held coverage sweep#202 0.0…0.0"])
        // A client that takes only changes gets the same day, as the service has it now.
        var model = SnapshotReconciler()
        let since = try await host.changes(id, after: try #require(attached.snapshot.cursor))
        _ = model.apply(attached.snapshot, receivedAt: t0)
        #expect(model.apply(since) == .applied && since.history == history && model.snapshot?.history == history)
        await host.stopObserving(); await turn.finish()

        // A new service life on the same clock has only what it read itself: the earlier day is unknown.
        clock.advance(seconds: 60)
        let restarted = ControlServiceHost(observer: IdleStudio(), pause: { try? await Task.sleep(for: .seconds(3600)) },
                                           resources: ScriptedPools([reading(try good([b, nil]))]), monotonic: clock)
        let after = try await restarted.attach()
        #expect(after.snapshot.history.map { spans($0) } == ["unknown -86400.0…0.0", "held coverage sweep#202 0.0…0.0"])
        await restarted.stopObserving()

        // A service that does not observe the pools has no history to give, and says so by leaving it out.
        let unobserved = ControlServiceHost(observer: IdleStudio(), pause: { try? await Task.sleep(for: .seconds(3600)) }, monotonic: clock)
        let plain = try await unobserved.attach()
        let plainChanges = try await unobserved.changes(plain.client, after: 0)
        #expect(plain.snapshot.history == nil && plainChanges.history == nil)
        await unobserved.stopObserving()
    }

    @Test func aSnapshotWithoutHistoryDecodesAndTheXPCCodingCarriesIt() async throws {
        var history = HoldHistory()
        history.record(try good([a, nil]), receivedAt: t0)
        var with = ServiceSnapshot(epoch: UUID(), revision: 4, admission: .open, clients: 1, work: [], studio: .notObserved)
        with.history = history.export(now: t0 + 2 * second)
        let coded = try JSONEncoder().encode(with)
        #expect(try JSONDecoder().decode(ServiceSnapshot.self, from: coded) == with)
        // What a service built before this slice sends: every field but the history.
        var older = try #require(JSONSerialization.jsonObject(with: coded) as? [String: Any])
        older["history"] = nil
        let decoded = try JSONDecoder().decode(ServiceSnapshot.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(decoded.history == nil && decoded.revision == 4 && decoded.epoch == with.epoch)
        var changes = ServiceChanges(epoch: with.epoch, after: 0, head: 0, events: [], snapshotRequired: false, revision: 4, admission: .open,
                                     clients: 1, work: [], freshness: [])
        var olderChanges = try #require(JSONSerialization.jsonObject(with: try JSONEncoder().encode(changes)) as? [String: Any])
        olderChanges["history"] = nil
        #expect(try JSONDecoder().decode(ServiceChanges.self, from: JSONSerialization.data(withJSONObject: olderChanges)).history == nil)
        changes.history = with.history
        #expect(try JSONDecoder().decode(ServiceChanges.self, from: JSONEncoder().encode(changes)) == changes)
        // The retained value itself is plain data that writes and reads back whole.
        #expect(try JSONDecoder().decode(HoldHistory.self, from: JSONEncoder().encode(history)) == history)

        // And through the real connection: the client reads the day the service holds.
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sbx-s51-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = try await ServiceMain.run(lockDirectory: directory, observer: IdleStudio(), validator: Accepting(), requirement: nil,
                                                listener: .anonymous(), pause: { try? await Task.sleep(for: .seconds(3600)) },
                                                resources: ScriptedPools([reading(try good([a, nil], gate: b))]))
        let client = XPCEndpoint(endpoint: service.listener.endpoint)
        let attached = try await client.attach()
        let carried = try #require(attached.snapshot.history)
        #expect(carried.places.map { "\($0.pool)#\($0.place)" } == ["numbered#1", "numbered#2", "gate#1"])
        // On the system clock the snapshot is made a moment after the read: what it saw, then the unknown since.
        #expect(carried.places.map { $0.spans.dropLast().last?.state } == ["held", "idle", "held"])
        #expect(carried.places.map { $0.spans.dropLast().last?.holder } == ["verify app", nil, "coverage sweep"])
        #expect(carried.places.map(\.slot) == ["slot-1", "slot-2", "slot-gate-202"] && carried.places.allSatisfy { $0.spans.last?.state == "unknown" })
        let again = try await client.snapshot(attached.client)
        #expect(again.history?.places.map(\.slot) == carried.places.map(\.slot) && again.history?.clockNanoseconds ?? 0 >= carried.clockNanoseconds)
        client.close()
        await service.stop()
    }

    @Test func readingAnIsolatedLeaseRootForTheHistoryChangesNothingInIt() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let lease = root.appendingPathComponent("lease"), gate = root.appendingPathComponent("ui-gate")
        let pid = ProcessInfo.processInfo.processIdentifier, start = try ownStart()
        try write("slots=2\ngate_slots=1\n", to: root.appendingPathComponent("build-lease.conf"))
        try write("\(pid)\nS-51 history label\n\(start)\n", to: lease.appendingPathComponent("slot-1/owner"))
        try write("1796000000\n", to: lease.appendingPathComponent("slot-1/at"))
        try FileManager.default.createDirectory(at: gate, withIntermediateDirectories: true)
        let adapter = ObservationConfig.defaultAdapter
        let config = ResourceObservationConfig(adapter: adapter, leaseRoot: lease, uiGateRoot: gate, config: root.appendingPathComponent("build-lease.conf"),
                                               machine: UUID(uuidString: "11111111-2222-3333-4444-555555555555"),
                                               boot: UUID(uuidString: "99999999-2222-3333-4444-555555555555"))
        let reader = ResourceObservationClient(config: config, pools: ProcessExecutor(script: adapter))
        let turn = Turnstile()
        let host = ControlServiceHost(observer: IdleStudio(), pause: { await turn.wait() }, resources: reader)
        let before = try fingerprint(root)
        let attached = try await host.attach()
        let first = try #require(attached.snapshot.history?.places.first)
        #expect(first.pool == "numbered" && first.slot == "slot-1")
        let seen = try #require(first.spans.last { $0.state != "unknown" })
        #expect(seen.state == "held" && seen.holder == "S-51 history label" && seen.processID == pid)
        await turn.release()
        let second = await eventually { (try? await host.snapshot(attached.client).freshness?.first { $0.source == SourceAge.pools }?.sequence) == 2 }
        #expect(second)
        #expect(try fingerprint(root) == before)
        await host.stopObserving(); await turn.finish()
    }

    // MARK: The replay and its export

    @Test func theDayReplayListsEachSlotsHoldersWithTheUnobservedSpansUnknown() throws {
        let export = try HoldHistoryReplay.run(fixtureURL("history-day.jsonl"))
        #expect(export.version == 1 && export.clockNanoseconds == 86_400 * second && export.windowSeconds == 86400)
        #expect(export.places.map { "\($0.pool)#\($0.place)" } == ["numbered#1", "numbered#2", "numbered#3", "gate#1"])
        #expect(export.places.allSatisfy { $0.from == -86400 })
        // Not running until 02:00, the read failing from 10:00 to 11:00 and the Mac asleep from 14:00 to 16:00: unknown.
        #expect(spans(export, "numbered", 1) == ["unknown -86400.0…-79200.0", "held verify app#4101 -79200.0…-50415.0",
                                                 "unknown -50415.0…-46800.0", "idle -46800.0…-36015.0", "unknown -36015.0…-28800.0",
                                                 "held verify app#4104 -28800.0…0.0"])
        #expect(spans(export, "numbered", 2) == ["unknown -86400.0…-79200.0", "idle -79200.0…-57615.0", "unknown -57615.0…-57600.0",
                                                 "held coverage sweep#4202 -57600.0…-50415.0", "unknown -50415.0…-46800.0",
                                                 "held coverage sweep#4202 -46800.0…-36015.0", "unknown -36015.0…-28800.0", "idle -28800.0…0.0"])
        #expect(spans(export, "numbered", 3) == ["unknown -86400.0…-79200.0", "idle -79200.0…-50415.0", "unknown -50415.0…-46800.0",
                                                 "unconfirmed pre-push check#4303 -46800.0…-36015.0", "unknown -36015.0…-28800.0",
                                                 "idle -28800.0…0.0"])
        #expect(spans(export, "gate", 1) == ["unknown -86400.0…-79200.0", "idle -79200.0…-57615.0", "unknown -57615.0…-57600.0",
                                             "held merge queue runner#4301 -57600.0…-50415.0", "unknown -50415.0…-46800.0",
                                             "idle -46800.0…-36015.0", "unknown -36015.0…-28800.0", "held merge queue runner#4302 -28800.0…0.0"])
        // Every place's spans tile its window exactly: no gap, no overlap.
        for place in export.places {
            #expect(place.spans.first?.from == place.from && place.spans.last?.to == 0)
            #expect(zip(place.spans, place.spans.dropFirst()).allSatisfy { $0.to == $1.from })
        }
        // Two exports of one replay are the same bytes.
        let url = fixtureURL("history-day.jsonl")
        #expect(try HoldHistoryReplay.run(url).json() == HoldHistoryReplay.run(url).json())
        // Public values only: no path, no host, no identifier.
        let text = String(decoding: try export.json(), as: UTF8.self)
        #expect(!text.contains("/") && !text.contains("machine") && !text.contains("boot"))
    }

    @Test func theReplayRefusesWhatItCannotReadAndTreatsAnUnsupportedReportAsAFailedRead() throws {
        let held = try JSONSerialization.jsonObject(with: try rawReport([a]))
        var unsupported = try #require(held as? [String: Any]); unsupported["api"] = "other-v9"
        let restart = try HoldHistoryReplay.run(lines: try lines([
            ["from": 0, "to": 10, "every": 5, "pools": held], ["at": 15, "restart": true], ["at": 20, "pools": held],
            ["at": 25, "pools": unsupported], ["at": 30, "pools": held], ["clock": 30],
        ]) + [Data(), Data("  ".utf8)])
        // The restart forgets the morning; the unsupported report is a failed read between two sightings.
        #expect(spans(restart) == ["unknown -86400.0…-10.0", "held verify app#101 -10.0…-10.0", "unknown -10.0…0.0", "held verify app#101 0.0…0.0"])
        let failedLine = try HoldHistoryReplay.run(lines: try lines([
            ["at": 0, "pools": held], ["at": 5, "failed": "adapterFailed"], ["at": 10, "pools": held], ["clock": 10],
        ]))
        #expect(spans(failedLine) == ["unknown -86400.0…-10.0", "held verify app#101 -10.0…-10.0", "unknown -10.0…0.0", "held verify app#101 0.0…0.0"])

        #expect(throws: HoldHistoryReplay.Failure.noClock) { try HoldHistoryReplay.run(lines: try lines([["at": 0, "pools": held]])) }
        #expect(throws: HoldHistoryReplay.Failure.unreadable) { try HoldHistoryReplay.run(URL(fileURLWithPath: "/nonexistent/history.jsonl")) }
        let refused: [(Data, Int)] = [
            (Data("not json".utf8), 1),
            (try JSONSerialization.data(withJSONObject: ["at": 0]), 1),
            (try JSONSerialization.data(withJSONObject: ["at": 0, "pools": held, "failed": "adapterFailed"]), 1),
            (try JSONSerialization.data(withJSONObject: ["at": -1, "pools": held]), 1),
            (try JSONSerialization.data(withJSONObject: ["at": 0, "from": 0, "pools": held]), 1),
            (try JSONSerialization.data(withJSONObject: ["from": 10, "to": 0, "every": 5, "pools": held]), 1),
            (try JSONSerialization.data(withJSONObject: ["from": 0, "to": 10, "every": 0, "pools": held]), 1),
            (try JSONSerialization.data(withJSONObject: ["from": 0, "to": 1_000_000, "every": 1, "pools": held]), 1),
            (try JSONSerialization.data(withJSONObject: ["at": 0, "pools": "text"]), 1),
            (try JSONSerialization.data(withJSONObject: ["clock": "noon"]), 1),
        ]
        for (line, number) in refused {
            #expect(throws: HoldHistoryReplay.Failure.malformed(line: number), Comment(rawValue: String(decoding: line, as: UTF8.self))) {
                try HoldHistoryReplay.run(lines: [line, try JSONSerialization.data(withJSONObject: ["clock": 0])])
            }
        }
    }

    @Test func theLauncherTakesAHistoryReplayOnlyForTheHistoryExportOrItsPicture() throws {
        let file = fixtureURL("history-day.jsonl").path
        let options = try PreviewOptions.parse(["--history-replay", file, "--capture-format", "history-json", "--capture", "/tmp/h.json"])
        #expect(options.historyReplay?.path == file && options.captureFormat == .historyJSON)
        // A picture of the replay's day is its overview (S-52).
        #expect(try PreviewOptions.parse(["--history-replay", file, "--appearance", "dark", "--capture", "/tmp/h.png"]).captureFormat == .png)
        // The export of the service's day also comes from an observed source or the service.
        #expect(try PreviewOptions.parse(["--observe", "live", "--capture-format", "history-json", "--capture", "-"]).captureFormat == .historyJSON)
        #expect(try PreviewOptions.parse(["--service", "live", "--capture-format", "history-json", "--capture", "-"]).observe == nil)
        let refused: [[String]] = [
            ["--history-replay", "relative.jsonl", "--capture-format", "history-json", "--capture", "-"],
            ["--history-replay", file, "--capture-format", "history-json"],
            ["--history-replay", file, "--capture-format", "inspector-json", "--capture", "-"],
            ["--history-replay", file, "--history-file", "/k.json", "--capture", "-"],
            ["--history-replay", file, "--capture-format", "history-json", "--capture", "-", "--observe", "live"],
            ["--history-replay", file, "--capture-format", "history-json", "--capture", "-", "--service", "live"],
            ["--history-replay", file, "--capture-format", "history-json", "--capture", "-", "--fixture", "active"],
            ["--history-replay", file, "--capture-format", "history-json", "--capture", "-", "--freshness-replay", file],
            ["--history-replay", file, "--capture-format", "history-json", "--capture", "-", "--pairing-replay", file],
            ["--history-replay", file, "--capture-format", "history-json", "--capture", "-", "--destination", "overview"],
            ["--history-replay", file, "--capture-format", "history-json", "--capture", "-", "--link-state", "/s.json"],
            ["--capture-format", "history-json", "--capture", "-"],
            ["--capture-format", "history-json", "--capture", "-", "--freshness-replay", file],
            ["--observe", "live", "--capture-format", "history-json"],
        ]
        for arguments in refused {
            #expect(throws: PreviewError.self, Comment(rawValue: arguments.joined(separator: " "))) { try PreviewOptions.parse(arguments) }
        }
    }

    @Test func theHistoryCaptureWritesTheReplaysExportOrTheServicesDay() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sbx-s51-capture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = fixtureURL("history-day.jsonl")
        let out = directory.appendingPathComponent("history.json")
        let options = try PreviewOptions.parse(["--history-replay", fixture.path, "--capture-format", "history-json", "--capture", out.path])
        try NativeCapture.write(options, service: nil)
        #expect(try Data(contentsOf: out) == HoldHistoryReplay.run(fixture).json())

        // From the service: the snapshot's own day, or a refusal when the service keeps none.
        var history = HoldHistory()
        history.record(try good([a]), receivedAt: t0)
        var snapshot = ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved)
        snapshot.history = history.export(now: t0)
        let live = directory.appendingPathComponent("live.json")
        let observed = try PreviewOptions.parse(["--observe", "live", "--capture-format", "history-json", "--capture", live.path])
        try NativeCapture.write(observed, service: .connected(snapshot))
        #expect(try Data(contentsOf: live) == snapshot.history?.json())
        snapshot.history = nil
        #expect(throws: PreviewError.self) { try NativeCapture.write(observed, service: .connected(snapshot)) }
    }

    // MARK: Kept across a restart (S-74)

    @Test func aSecondServiceOnTheFirstsStoreListsItsIntervalsUnchangedAndTheGapBetweenAsUnknown() async throws {
        let store = MemoryHoldHistoryStore(), clock = StepClock(), wall = WallClock()
        let first = try await life(store, [reading(try good([a, nil])), reading(try good([a, nil])), reading(try good([a, b]))],
                                   monotonic: clock, wall: wall)
        #expect(first.host.historyRestore == .absent)
        let written = await first.host.historyFileWritten
        #expect(written == true)
        #expect(spans(first.export) == ["unknown -86400.0…-10.0", "held verify app#101 -10.0…0.0"])
        #expect(spans(first.export, "numbered", 2) == ["unknown -86400.0…-10.0", "idle -10.0…-5.0", "unknown -5.0…0.0", "held coverage sweep#202 0.0…0.0"])
        // The store holds the day on the wall clock, written after the last reading.
        let kept = try decoded(store.data)
        #expect(kept.version == 1 && kept.writtenAt == fixtureWall + 10_000)
        #expect(kept.places.first?.intervals.map(\.start) == [fixtureWall] && kept.places.first?.intervals.map(\.end) == [fixtureWall + 10_000])

        // A minute later a new life on the same store: the first one's intervals as they were, the minute it was not
        // running unknown, even though the same holder shows on both sides of it.
        clock.advance(seconds: 60); wall.advance(seconds: 60)
        let second = try await life(store, [reading(try good([a, nil]))], monotonic: clock, wall: wall)
        #expect(second.host.historyRestore == .restored)
        #expect(second.export.places.map(\.slot) == first.export.places.map(\.slot))
        #expect(spans(second.export) == ["unknown -86400.0…-70.0", "held verify app#101 -70.0…-60.0", "unknown -60.0…0.0", "held verify app#101 0.0…0.0"])
        #expect(spans(second.export, "numbered", 2) == ["unknown -86400.0…-70.0", "idle -70.0…-65.0", "unknown -65.0…-60.0",
                                                        "held coverage sweep#202 -60.0…-60.0", "unknown -60.0…0.0", "idle 0.0…0.0"])
        #expect(try decoded(store.data).places.first?.intervals.count == 2)
    }

    @Test func aServiceWhoseMonotonicClockStartedAgainAfterARebootPlacesTheKeptDayByTheWallClock() async throws {
        let store = MemoryHoldHistoryStore(), clock = StepClock(), wall = WallClock()
        _ = try await life(store, [reading(try good([a])), reading(try good([a]))], monotonic: clock, wall: wall)
        // The Mac restarted: its monotonic clock began again at zero half a minute ago, and the wall clock moved on an hour.
        let rebooted = StepClock(30 * second)
        wall.advance(seconds: 3600)
        let after = try await life(store, [reading(try good([b]))], monotonic: rebooted, wall: wall)
        #expect(after.host.historyRestore == .restored && after.export.clockNanoseconds == 30 * second)
        #expect(spans(after.export) == ["unknown -86400.0…-3605.0", "held verify app#101 -3605.0…-3600.0", "unknown -3600.0…0.0",
                                        "held coverage sweep#202 0.0…0.0"])
        // Written back on the wall clock again, whatever the monotonic clock says.
        #expect(try decoded(store.data).places.first?.intervals.map(\.start) == [fixtureWall, fixtureWall + 3_605_000])
    }

    @Test func aKeptDayOlderThanADayAddsNothingOneStraddlingTheWindowKeepsItsPartAndTheCapHolds() async throws {
        let hour = hourMs
        let file = HoldHistoryFile(writtenAt: fixtureWall - 60_000, places: [
            storedPlace(1, horizon: fixtureWall - 27 * hour, [stored("old", from: 26 * hour, to: 25 * hour),
                                                               stored("straddling", from: 25 * hour, to: 23 * hour),
                                                               stored("recent", from: 2 * hour, to: 60_000)]),
            storedPlace(2, [stored("one", from: 5 * hour, to: 4 * hour), stored("two", from: 3 * hour, to: 2 * hour),
                            stored("three", from: hour, to: hour / 2)]),
        ])
        let timeline = HoldHistoryTimeline(wall: fixtureWall, monotonic: t0)
        let (history, outcome) = HoldHistory.restoring(from: MemoryHoldHistoryStore(try file.json()), timeline: timeline, at: t0, cap: 2)
        #expect(outcome == .restored)
        let export = history.export(monotonic: t0)
        #expect(export.clockNanoseconds == t0)
        // Older than a day: gone, horizon and all. Straddling the window's start: cut at it.
        #expect(spans(export) == ["held straddling#1 -86400.0…-82800.0", "unknown -82800.0…-7200.0", "held recent#1 -7200.0…-60.0", "unknown -60.0…0.0"])
        #expect(export.places.first?.from == -86400)
        // Three intervals for a cap of two: the oldest goes and the place's window starts where it ended.
        #expect(spans(export, "numbered", 2) == ["unknown -14400.0…-10800.0", "held two#1 -10800.0…-7200.0", "unknown -7200.0…-3600.0",
                                                 "held three#1 -3600.0…-1800.0", "unknown -1800.0…0.0"])
        #expect(export.places.last?.from == -14400)

        // A whole stored day older than a day: the service has only what it reads itself.
        let stale = HoldHistoryFile(writtenAt: fixtureWall - 25 * hour, places: [storedPlace(1, [stored("old", from: 26 * hour, to: 25 * hour)])])
        let store = MemoryHoldHistoryStore(try stale.json())
        let late = try await life(store, [reading(try good([b]))], monotonic: StepClock(), wall: WallClock())
        #expect(late.host.historyRestore == .restored)
        #expect(spans(late.export) == ["unknown -86400.0…0.0", "held coverage sweep#202 0.0…0.0"])
        #expect(try decoded(store.data).places.first?.intervals.map(\.holder) == ["coverage sweep"])
    }

    @Test func aKeptDayThatCannotBeReadOrTrustedIsAnUnknownEarlierDayAndTheServiceStillReads() async throws {
        let valid = HoldHistoryFile(writtenAt: fixtureWall - hourMs / 2, places: [storedPlace(1, [stored("verify app", from: hourMs, to: hourMs / 2)])])
        let bytes = try valid.json()
        // The valid one is restored, for contrast.
        let restored = HoldHistory.restoring(from: MemoryHoldHistoryStore(bytes), timeline: HoldHistoryTimeline(wall: fixtureWall, monotonic: t0), at: t0)
        #expect(restored.outcome == .restored && restored.history.places.count == 1)
        var other = valid; other.version = 2
        var later = valid; later.writtenAt = fixtureWall + hourMs
        var disordered = valid; disordered.places[0].intervals[0].end = fixtureWall
        var doubled = valid; doubled.places.append(valid.places[0])
        var shared = valid; shared.places[0].poolClass = "shared"
        let unreadable = MemoryHoldHistoryStore(bytes); unreadable.readsFail = true
        let cases: [(String, MemoryHoldHistoryStore)] = [
            ("garbage", MemoryHoldHistoryStore(Data("not a history".utf8))),
            ("another version", MemoryHoldHistoryStore(try other.json())),
            ("truncated", MemoryHoldHistoryStore(bytes.prefix(bytes.count / 2))),
            ("unreadable store", unreadable),
            ("dated after now", MemoryHoldHistoryStore(try later.json())),
            ("an interval after the last written time", MemoryHoldHistoryStore(try disordered.json())),
            ("one place twice", MemoryHoldHistoryStore(try doubled.json())),
            ("a place no history keeps", MemoryHoldHistoryStore(try shared.json())),
        ]
        for (name, store) in cases {
            let note = Comment(rawValue: name)
            let run = try await life(store, [reading(try good([b, nil]))], monotonic: StepClock(), wall: WallClock())
            #expect(run.host.historyRestore == .unreadable, note)
            // Unknown, never idle, and the service read as usual.
            #expect(spans(run.export) == ["unknown -86400.0…0.0", "held coverage sweep#202 0.0…0.0"], note)
            #expect(spans(run.export, "numbered", 2) == ["unknown -86400.0…0.0", "idle 0.0…0.0"], note)
            // Its first write replaced the file.
            store.readsFail = false
            let replaced = try decoded(store.data)
            #expect(replaced.writtenAt == fixtureWall && replaced.places.first?.intervals.map(\.holder) == ["coverage sweep"], note)
        }
    }

    @Test func aRefusedWriteKeepsTheHistoryAndTheNextSavesItAndTheFileStoreRefusesALink() async throws {
        let store = MemoryHoldHistoryStore(); store.writesFail = true
        let clock = StepClock(), wall = WallClock(), turn = Turnstile()
        let host = ControlServiceHost(observer: IdleStudio(), pause: { await turn.wait() },
                                      resources: ScriptedPools([reading(try good([a])), reading(try good([b]))]),
                                      monotonic: clock, history: store, wallClock: wall)
        let attached = try await host.attach()
        let refused = await host.historyFileWritten
        #expect(refused == false && store.data == nil)
        #expect(attached.snapshot.history.map { spans($0) } == ["unknown -86400.0…0.0", "held verify app#101 0.0…0.0"])
        store.writesFail = false
        let before = attached.snapshot.cursor ?? 0
        clock.advance(seconds: 5); wall.advance(seconds: 5); await turn.release()
        let read = await eventually { ((try? await host.snapshot(attached.client).cursor) ?? 0) >= before + 2 }
        #expect(read)
        let taken = await host.historyFileWritten
        #expect(taken == true)
        #expect(try decoded(store.data).places.first?.intervals.map(\.holder) == ["verify app", "coverage sweep"])
        await host.stopObserving(); await turn.finish()

        // The file store, in a temporary folder: absent is no document; a write is the user's own, private, whole.
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("kept/hold-history.json")
        let files = FileHoldHistoryStore(file: file)
        #expect(try files.load() == nil)
        try files.save(Data("one".utf8))
        try files.save(Data("two".utf8))
        #expect(try files.load() == Data("two".utf8))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["hold-history.json"])
        try files.save(Data())
        #expect(try files.load() == Data())

        // A link in its place is refused for reading and for writing, and neither it nor what it names changes.
        let target = root.appendingPathComponent("elsewhere.json")
        try Data("theirs".utf8).write(to: target)
        let linked = root.appendingPathComponent("linked.json")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: target)
        let viaLink = FileHoldHistoryStore(file: linked)
        #expect(throws: FileHoldHistoryStore.Refusal.notOwnRegularFile) { try viaLink.load() }
        #expect(throws: FileHoldHistoryStore.Refusal.notOwnRegularFile) { try viaLink.save(Data("mine".utf8)) }
        #expect(try Data(contentsOf: target) == Data("theirs".utf8))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: linked.path) == target.path)
        // So is a second name for a file, a directory, and a file far larger than any day this service writes.
        let second = root.appendingPathComponent("second.json")
        try FileManager.default.linkItem(at: target, to: second)
        #expect(throws: FileHoldHistoryStore.Refusal.notOwnRegularFile) { try FileHoldHistoryStore(file: second).load() }
        #expect(throws: FileHoldHistoryStore.Refusal.notOwnRegularFile) { try FileHoldHistoryStore(file: second).save(Data()) }
        let folder = root.appendingPathComponent("folder.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(throws: FileHoldHistoryStore.Refusal.notOwnRegularFile) { try FileHoldHistoryStore(file: folder).load() }
        #expect(throws: FileHoldHistoryStore.Refusal.notOwnRegularFile) { try FileHoldHistoryStore(file: folder).save(Data()) }
        let large = root.appendingPathComponent("large.json")
        try Data(count: FileHoldHistoryStore.maximumBytes + 1).write(to: large)
        #expect(throws: FileHoldHistoryStore.Refusal.tooLarge) { try FileHoldHistoryStore(file: large).load() }
        // A folder it cannot create is a refused write.
        #expect(throws: (any Error).self) { try FileHoldHistoryStore(file: target.appendingPathComponent("under-a-file.json")).save(Data()) }

        // A service on the linked file: an unknown earlier day, a refused write, and the day kept in memory.
        let onLink = try await life(viaLink, [reading(try good([a]))], monotonic: StepClock(), wall: WallClock())
        let linkWritten = await onLink.host.historyFileWritten
        #expect(onLink.host.historyRestore == .unreadable && linkWritten == false)
        #expect(spans(onLink.export) == ["unknown -86400.0…0.0", "held verify app#101 0.0…0.0"])
        #expect(try Data(contentsOf: target) == Data("theirs".utf8))
    }

    @Test func theDayReplayKeptInAStoreResumesAfterAnUnknownHourAndOneReplayTwiceWritesTheSameBytes() throws {
        let day = fixtureURL("history-day.jsonl"), resume = fixtureURL("history-resume.jsonl")
        // With a store the day's export is S-51's, byte for byte, and running it again writes the same document.
        let store = MemoryHoldHistoryStore()
        #expect(try HoldHistoryReplay.run(day, store: store).json() == HoldHistoryReplay.run(day).json())
        let first = try #require(store.data)
        _ = try HoldHistoryReplay.run(day, store: store)
        #expect(store.data == first)
        #expect(try decoded(first).writtenAt == fixtureWall + 86_400_000)
        // And in a file, in a temporary folder.
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let file = FileHoldHistoryStore(file: root.appendingPathComponent("hold-history.json"))
        _ = try HoldHistoryReplay.run(day, store: file)
        let once = try file.load()
        _ = try HoldHistoryReplay.run(day, store: file)
        #expect(try file.load() == once && once == first)

        // An hour after the day ended, after a reboot: the first run's intervals, the hour unknown, then the resumed ones.
        let resumed = try HoldHistoryReplay.run(resume, store: store)
        #expect(resumed.clockNanoseconds == 7200 * second && resumed.places.map { "\($0.pool)#\($0.place)" } == ["numbered#1", "numbered#2", "numbered#3", "gate#1"])
        #expect(spans(resumed, "numbered", 1) == ["held verify app#4101 -86400.0…-61215.0", "unknown -61215.0…-57600.0", "idle -57600.0…-46815.0",
                                                  "unknown -46815.0…-39600.0", "held verify app#4104 -39600.0…-10800.0", "unknown -10800.0…-7200.0",
                                                  "held verify app#4104 -7200.0…-15.0", "unknown -15.0…0.0"])
        #expect(spans(resumed, "numbered", 2).suffix(6) == ["idle -39600.0…-10800.0", "unknown -10800.0…-7200.0", "held lint#4205 -7200.0…-3615.0",
                                                            "unknown -3615.0…-3600.0", "idle -3600.0…-15.0", "unknown -15.0…0.0"])
        #expect(spans(resumed, "gate", 1).suffix(6) == ["held merge queue runner#4302 -39600.0…-10800.0", "unknown -10800.0…-7200.0",
                                                        "idle -7200.0…-3615.0", "unknown -3615.0…-3600.0",
                                                        "held merge queue runner#4304 -3600.0…-15.0", "unknown -15.0…0.0"])
        for place in resumed.places {
            #expect(place.spans.first?.from == place.from && place.spans.last?.to == 0)
            #expect(zip(place.spans, place.spans.dropFirst()).allSatisfy { $0.to == $1.from })
        }
        // Without the store the resumed replay knows only its own two hours.
        #expect(spans(try HoldHistoryReplay.run(resume), "numbered", 1) == ["unknown -86400.0…-7200.0", "held verify app#4104 -7200.0…-15.0", "unknown -15.0…0.0"])

        // A garbled file: an unknown earlier day, and the run still exports and replaces it.
        store.data = Data("garbled".utf8)
        let garbled = try HoldHistoryReplay.run(resume, store: store)
        #expect(spans(garbled, "numbered", 1) == ["unknown -86400.0…-7200.0", "held verify app#4104 -7200.0…-15.0", "unknown -15.0…0.0"])
        #expect(try decoded(store.data).writtenAt == fixtureWall + 97_185_000)

        // A restart line starts again from the store; a replay that reads nothing shows the store's day at its clock.
        let held = try JSONSerialization.jsonObject(with: try rawReport([a]))
        let kept = MemoryHoldHistoryStore()
        let restart = try HoldHistoryReplay.run(lines: try lines([
            ["from": 0, "to": 10, "every": 5, "pools": held], ["at": 15, "restart": true], ["at": 20, "pools": held], ["clock": 20],
        ]), store: kept)
        #expect(spans(restart) == ["unknown -86400.0…-20.0", "held verify app#101 -20.0…-10.0", "unknown -10.0…0.0", "held verify app#101 0.0…0.0"])
        let idle = try HoldHistoryReplay.run(lines: try lines([["clock": 30]]), store: kept)
        #expect(spans(idle) == ["unknown -86400.0…-30.0", "held verify app#101 -30.0…-20.0", "unknown -20.0…-10.0", "held verify app#101 -10.0…-10.0",
                                "unknown -10.0…0.0"])
        // The wall clock is named before anything is read, as a plain number of seconds.
        for (line, number) in [([["wall": -1]], 1), ([["wall": "noon"]], 1), ([["at": 0, "pools": held], ["wall": 1_800_000_000]], 2)] as [([[String: Any]], Int)] {
            #expect(throws: HoldHistoryReplay.Failure.malformed(line: number)) { try HoldHistoryReplay.run(lines: try lines(line + [["clock": 0]])) }
        }
    }

    @Test func theLauncherTakesAHistoryFileOnlyWhereAServiceInThisProcessKeepsOne() throws {
        let replay = fixtureURL("history-day.jsonl").path, kept = "/private/var/empty/sbx-s74/hold-history.json"
        let options = try PreviewOptions.parse(["--history-replay", replay, "--history-file", kept, "--capture-format", "history-json", "--capture", "-"])
        #expect(options.historyFile?.path == kept && options.historyReplay?.path == replay)
        #expect(try PreviewOptions.parse(["--observe", "live", "--history-file", kept, "--capture-format", "history-json", "--capture", "-"]).historyFile?.path == kept)
        #expect(try PreviewOptions.parse(["--link", "live", "--history-file", kept]).historyFile?.path == kept)
        #expect(try PreviewOptions.parse(["--history-replay", replay, "--capture-format", "history-json", "--capture", "-"]).historyFile == nil)
        let refused: [[String]] = [
            ["--history-replay", replay, "--history-file", "hold-history.json", "--capture-format", "history-json", "--capture", "-"],
            ["--history-file", kept],
            ["--history-file", kept, "--capture", "-"],
            ["--service", "live", "--history-file", kept, "--capture-format", "history-json", "--capture", "-"],
            ["--fixture", "active", "--history-file", kept, "--capture", "-"],
            ["--link-state", "/s.json", "--history-file", kept, "--capture", "-"],
            ["--history-replay", replay, "--history-file"],
        ]
        for arguments in refused {
            #expect(throws: PreviewError.self, Comment(rawValue: arguments.joined(separator: " "))) { try PreviewOptions.parse(arguments) }
        }
        // The live service keeps its history beside its identity record. Working the path out reads nothing.
        #expect(LiveLink.history.lastPathComponent == "hold-history.json")
        #expect(LiveLink.history.deletingLastPathComponent() == LiveLink.records.deletingLastPathComponent())
    }
    // MARK: The day's use (S-53)
    @Test func aReplayedDayOfKnownShapeYieldsTheThreeFiguresExactly() throws {
        // Both slots held for the first ten hours, then the second idle until four hours before the clock, then nothing read.
        let both = try JSONSerialization.jsonObject(with: try rawReport([a, b])), one = try JSONSerialization.jsonObject(with: try rawReport([a, nil]))
        let export = try HoldHistoryReplay.run(lines: try lines([
            ["from": 0, "to": 36_000, "every": 15, "pools": both], ["from": 36_015, "to": 72_000, "every": 15, "pools": one], ["clock": 86_400],
        ]))
        let summary = try #require(export.summary())
        // The second slot's change of holder leaves 15 seconds unknown between its last hold and its first idle reading.
        #expect(summary == HoldHistory.Export.Summary(places: 2, windowMilliseconds: 86_400_000, coveredMilliseconds: 71_985_000,
                                                      fullMilliseconds: 36_000_000, peak: 2, idleSlotMilliseconds: 35_985_000,
                                                      occupiedSlotMilliseconds: 107_985_000))
        #expect(summary.idleSlotMinutes == 599 && summary.hasUnknown)
        #expect(export.summary(pool: "numbered") == summary)
        // The S-51 day: never at full, two slots at most, and its unread morning, failed hour and silent afternoon uncovered.
        let fixture = try #require(try HoldHistoryReplay.run(fixtureURL("history-day.jsonl")).summary())
        #expect(fixture == HoldHistory.Export.Summary(places: 3, windowMilliseconds: 86_400_000, coveredMilliseconds: 68_355_000,
                                                      fullMilliseconds: 0, peak: 2, idleSlotMilliseconds: 118_740_000,
                                                      occupiedSlotMilliseconds: 86_325_000))
        // A history with no numbered place has no figures, not zeros.
        #expect(HoldHistory().export(now: t0).summary() == nil)
        #expect(export.summary(pool: "gate") == nil)
    }
    @Test func aSpanWithOneUnknownPlaceIsLeftOutOfHoursAtFullAndOutOfIdle() throws {
        let hour = 3_600.0, day = 86_400.0
        // Both held for the first twelve hours; then the first is idle, while the second is unknown for six hours and idle after.
        let export = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: Int(day), places: [
            try exportPlace(1, [("held", -day, -12 * hour), ("idle", -12 * hour, 0)]),
            try exportPlace(2, [("held", -day, -12 * hour), ("unknown", -12 * hour, -6 * hour), ("idle", -6 * hour, 0)]),
        ])
        let summary = try #require(export.summary())
        // The six hours in which the second place is unknown count toward nothing, the first place's idle time in them included.
        #expect(summary.coveredMilliseconds == 18 * 3_600_000 && summary.fullMilliseconds == 12 * 3_600_000)
        #expect(summary.idleSlotMilliseconds == 2 * 6 * 3_600_000 && summary.peak == 2)
        // Unknown before a place's first span is unknown too: a place with nothing observed leaves the whole day uncovered.
        let blind = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: Int(day), places: [
            try exportPlace(1, [("held", -day, 0)]), try exportPlace(2, [("unknown", -day, 0)]),
        ])
        #expect(try #require(blind.summary()) == HoldHistory.Export.Summary(places: 2, windowMilliseconds: 86_400_000, coveredMilliseconds: 0,
                                                                            fullMilliseconds: 0, peak: 0, idleSlotMilliseconds: 0,
                                                                            occupiedSlotMilliseconds: 0))
        // A whole day observed has no unknown.
        let seen = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: Int(day), places: [try exportPlace(1, [("idle", -day, -hour), ("held", -hour, 0)])])
        #expect(try #require(seen.summary()).hasUnknown == false)
    }
    @Test func anUnconfirmedHolderCountsAsOccupiedAndAReservedPoolsHoldsChangeNothing() throws {
        let ghost = Holder(label: "pre-push check", pid: 303, live: false)
        var withGate = HoldHistory(), without = HoldHistory()
        for step in 0..<4 {
            withGate.record(try good([a, ghost], gate: b), receivedAt: t0 + UInt64(step) * 10 * second)
            without.record(try good([a, ghost]), receivedAt: t0 + UInt64(step) * 10 * second)
        }
        let summary = try #require(withGate.export(now: t0 + 30 * second).summary())
        #expect(summary == HoldHistory.Export.Summary(places: 2, windowMilliseconds: 86_400_000, coveredMilliseconds: 30_000,
                                                      fullMilliseconds: 30_000, peak: 2, idleSlotMilliseconds: 0,
                                                      occupiedSlotMilliseconds: 60_000))
        #expect(without.export(now: t0 + 30 * second).summary() == summary)
        // The gate's held place is in the export, under its own pool, and is not counted.
        #expect(withGate.export(now: t0 + 30 * second).places.contains { $0.poolClass == "reserved" && $0.spans.contains { $0.state == "held" } })
    }
}

// MARK: - Covered time over a range (S-121)

extension HoldHistoryTests {
    private static let minute = 60_000
    /// Two slots: ten minutes with the first held, twenty with both, then a gap, ten minutes before the clock.
    private func twoSlots() throws -> HoldHistory.Export {
        let m = 60.0
        return HoldHistory.Export(clockNanoseconds: 0, windowSeconds: 86_400, places: [
            try exportPlace(1, [("unknown", -86_400, -40 * m), ("held", -40 * m, -10 * m), ("unknown", -10 * m, 0)]),
            try exportPlace(2, [("unknown", -86_400, -40 * m), ("idle", -40 * m, -30 * m), ("held", -30 * m, -10 * m), ("unknown", -10 * m, 0)]),
        ])
    }

    @Test func tenMinutesAtOneHeldAndTwentyAtTwoGiveTheAverageThePeakTimeAtFullIdleAndCoverage() throws {
        let export = try twoSlots()
        for hours in [1, 6, 24] {
            let activity = try #require(export.activity(seconds: hours * 3_600))
            let summary = activity.summary
            // 50 occupied slot-minutes over the 60 the 30 covered minutes make available: 83⅓ % before any rounding.
            #expect(summary.average == 50.0 / 60.0, "\(hours) h")
            #expect(summary.peak == 2 && summary.places == 2)
            #expect(summary.fullMilliseconds == 20 * Self.minute && summary.idleSlotMilliseconds == 10 * Self.minute)
            #expect(summary.coveredMilliseconds == 30 * Self.minute && summary.occupiedSlotMilliseconds == 50 * Self.minute)
            #expect(summary.windowMilliseconds == hours * 3_600_000 && summary.hasUnknown)
            // One step for each count, ending where the gap begins.
            #expect(activity.steps == [HoldHistory.Export.Step(from: -40 * Self.minute, to: -30 * Self.minute, occupied: 1),
                                       HoldHistory.Export.Step(from: -30 * Self.minute, to: -10 * Self.minute, occupied: 2)])
            #expect(export.summary(seconds: hours * 3_600) == summary)
        }
        // With no range the export's own window counts, as S-53 did.
        #expect(export.summary()?.windowMilliseconds == 86_400_000 && export.summary()?.coveredMilliseconds == 30 * Self.minute)
    }

    @Test func eachRangeIsClippedAtItsStartAndAtTheClock() throws {
        let m = 60.0
        // Idle from ninety minutes to thirty minutes before the clock, then held, on a place observed all day.
        let export = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: 86_400, places: [
            try exportPlace(1, [("idle", -86_400, -30 * m), ("held", -30 * m, 0)]),
        ])
        let hour = try #require(export.activity(seconds: 3_600))
        #expect(hour.steps == [HoldHistory.Export.Step(from: -60 * Self.minute, to: -30 * Self.minute, occupied: 0),
                               HoldHistory.Export.Step(from: -30 * Self.minute, to: 0, occupied: 1)])
        #expect(hour.summary.coveredMilliseconds == 3_600_000 && !hour.summary.hasUnknown && hour.summary.average == 0.5)
        let six = try #require(export.activity(seconds: 6 * 3_600))
        #expect(six.steps.first == HoldHistory.Export.Step(from: -6 * 3_600_000, to: -30 * Self.minute, occupied: 0))
        #expect(six.summary.idleSlotMilliseconds == 330 * Self.minute && six.summary.fullMilliseconds == 30 * Self.minute)
        // A span that would run past the clock, or before the day, is cut at both.
        let past = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: 86_400, places: [try exportPlace(1, [("held", -90_000, 60)])])
        #expect(try #require(past.activity(seconds: 3_600)).steps == [HoldHistory.Export.Step(from: -3_600_000, to: 0, occupied: 1)])
        // A range longer than the export's window is the window.
        #expect(try #require(export.summary(seconds: 100_000)).windowMilliseconds == 86_400_000)
    }

    @Test func unconfirmedOccupiesWhileIncompleteCoverageReservesARestartAndACapacityChangeAreLeftOut() throws {
        let both = try JSONSerialization.jsonObject(with: try rawReport([a, b]))
        let three = try JSONSerialization.jsonObject(with: try rawReport([a, b, nil]))
        // A restart with a store keeps both lives' holds; the ten minutes the service was stopped count toward nothing.
        let store = MemoryHoldHistoryStore()
        let restarted = try HoldHistoryReplay.run(lines: try lines([
            ["from": 0, "to": 1_800, "every": 15, "pools": both], ["at": 2_400, "restart": true],
            ["from": 2_400, "to": 3_600, "every": 15, "pools": both], ["clock": 3_600],
        ]), store: store)
        let lives = try #require(restarted.activity(seconds: 3_600))
        #expect(lives.summary.coveredMilliseconds == 3_000_000 && lives.summary.fullMilliseconds == 3_000_000)
        #expect(lives.steps.count == 2 && lives.steps[0].to == -1_800_000 && lives.steps[1].from == -1_200_000, "no step across the stop")
        // A third place configured halfway through is unknown before its first reading, so only the time after counts.
        let grown = try HoldHistoryReplay.run(lines: try lines([
            ["from": 0, "to": 1_800, "every": 15, "pools": both], ["from": 1_815, "to": 3_600, "every": 15, "pools": three], ["clock": 3_600],
        ]))
        let after = try #require(grown.activity(seconds: 3_600))
        #expect(after.summary.places == 3 && after.summary.coveredMilliseconds == 1_785_000 && after.summary.peak == 2)
        #expect(after.steps == [HoldHistory.Export.Step(from: -1_785_000, to: 0, occupied: 2)])
        // The interval cap: a place that dropped its oldest intervals starts where the newest dropped one ended.
        var capped = HoldHistory(cap: 1)
        for (step, holders) in [[a], [b], [a]].enumerated() {
            capped.record(try good(holders), receivedAt: t0 + UInt64(step) * 60 * second)
            capped.record(try good(holders), receivedAt: t0 + UInt64(step) * 60 * second + 30 * second)
        }
        let kept = try #require(capped.export(now: t0 + 150 * second).activity(seconds: 3_600))
        #expect(kept.steps == [HoldHistory.Export.Step(from: -30_000, to: 0, occupied: 1)])
        // An unconfirmed holder occupies its place; a held reserved place adds nothing.
        let ghost = Holder(label: "pre-push check", pid: 303, live: false)
        var history = HoldHistory()
        for step in 0..<3 { history.record(try good([ghost, nil], gate: a), receivedAt: t0 + UInt64(step) * 30 * second) }
        let unconfirmed = try #require(history.export(now: t0 + 60 * second).activity(seconds: 3_600))
        #expect(unconfirmed.steps == [HoldHistory.Export.Step(from: -60_000, to: 0, occupied: 1)])
        #expect(unconfirmed.summary.places == 2 && unconfirmed.summary.average == 0.5)
    }

    @Test func noExportWhollyUnknownAndObservedIdleStayDistinctAndNoStepJoinsAGap() throws {
        // No numbered place: no figures and no steps at all.
        #expect(HoldHistory().export(now: t0).activity(seconds: 3_600) == nil)
        // Kept but never observed: figures with no coverage, no percentage and no steps.
        let blind = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: 86_400, places: [try exportPlace(1, [("unknown", -86_400, 0)])])
        let unknown = try #require(blind.activity(seconds: 3_600))
        #expect(unknown.steps.isEmpty && unknown.summary.coveredMilliseconds == 0 && unknown.summary.average == nil)
        // Observed idle: a zero, covered, drawn as one level step.
        let quiet = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: 86_400, places: [try exportPlace(1, [("idle", -86_400, 0)])])
        let idle = try #require(quiet.activity(seconds: 3_600))
        #expect(idle.summary.average == 0 && idle.summary.peak == 0 && idle.steps == [HoldHistory.Export.Step(from: -3_600_000, to: 0, occupied: 0)])
        // A gap between two holds of the same count leaves two steps that do not touch.
        let gapped = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: 86_400, places: [
            try exportPlace(1, [("held", -86_400, -1_800), ("unknown", -1_800, -1_785), ("held", -1_785, 0)]),
        ])
        let broken = try #require(gapped.activity(seconds: 3_600))
        #expect(broken.steps.count == 2 && broken.steps[0].to == -1_800_000 && broken.steps[1].from == -1_785_000)
        #expect(broken.summary.coveredMilliseconds == 3_585_000)
    }

    @Test func aHolderReadEveryFifteenSecondsIsOneStepAndTheStepsStayWithinTheIntervalCap() throws {
        let one = try JSONSerialization.jsonObject(with: try rawReport([a, nil]))
        // 240 readings of one unchanged holder: one interval, one step.
        let steady = try HoldHistoryReplay.run(lines: try lines([["from": 0, "to": 3_600, "every": 15, "pools": one], ["clock": 3_600]]))
        #expect(try #require(steady.activity(seconds: 3_600)).steps.count == 1)
        // A holder that changes at every second reading, under a cap of three intervals a place: one step per kept interval, as
        // each change leaves the fifteen seconds before it unknown, and no more than the cap keeps.
        var history = HoldHistory(cap: 3)
        for step in 0..<40 { history.record(try good([step / 2 % 2 == 0 ? a : b]), receivedAt: t0 + UInt64(step) * 15 * second) }
        let export = history.export(now: t0 + 39 * 15 * second)
        let activity = try #require(export.activity(seconds: 3_600))
        let intervals = export.places.filter { $0.poolClass == "numbered" }.map { $0.spans.filter { $0.state != "unknown" }.count }.reduce(0, +)
        #expect(intervals == 3 && activity.steps.count == intervals)
    }
}
