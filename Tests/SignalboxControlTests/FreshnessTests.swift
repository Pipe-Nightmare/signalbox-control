import AppKit
import Foundation
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxControl

// S-15: each source retains its own live age. Every time here is an injected monotonic clock: no
// test sleeps to make a source old, and no figure is a measurement. The Studio, pool, queue and
// device contents are the existing invented fixtures; the journal files are written by the
// scenarios below and checked against what is committed. Nothing reads a real lease, gate, queue,
// device, pairing record or link.

// MARK: - Doubles

private let second: UInt64 = 1_000_000_000
private let t0: UInt64 = 1_000 * second
private let life = UUID(uuidString: "5a1d0c0e-0000-4000-8000-0000000000e1")!
private let nextLife = UUID(uuidString: "6b2e1d1f-0000-4000-8000-0000000000e2")!
private let languages = ["en", "es", "de", "fr", "ja"]

private final class StepClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock()
    private var now = t0
    func nowNanoseconds() -> UInt64 { lock.withLock { now } }
    func advance(seconds: UInt64) { lock.withLock { now += seconds * second } }
}
private struct FixedWall: PresentationClock { func now() -> Date { Date(timeIntervalSince1970: 1_800_000_000) } }
private struct FileExecutor: PresentationExecutor {
    let data: Data
    func execute(_ arguments: [String]) async throws -> Data { data }
}
private struct Accepting: PeerValidating { func validate(_ peer: PeerCredentials) -> PeerDecision { .accepted } }
/// Lets one refresh through for every `release` and holds the rest.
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
/// A read that does not come back until it is let go.
private actor Latch {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async { if released { return }; await withCheckedContinuation { waiters.append($0) } }
    func release() { released = true; let all = waiters; waiters = []; all.forEach { $0.resume() } }
}
/// A Studio source that reads well except on the calls it is told to fail.
private final class ScriptedStudio: StudioObserving, @unchecked Sendable {
    private let lock = NSLock()
    private let good: StudioState
    private let failed: StudioState
    private let failing: Set<Int>
    private var asked = 0
    init(_ good: StudioState, failed: StudioState = .notObserved, failing: Set<Int> = []) { self.good = good; self.failed = failed; self.failing = failing }
    var count: Int { lock.withLock { asked } }
    func observe() async -> StudioState {
        let call = lock.withLock { asked += 1; return asked }
        return failing.contains(call) ? failed : good
    }
}
/// Gives each reading in turn, then the last for ever. The read numbered `held` waits for the latch.
private final class HeldResources: ResourceObserving, @unchecked Sendable {
    private let lock = NSLock()
    private let readings: [ResourceReading]
    private let held: Int?
    private let latch: Latch
    private var asked = 0
    init(_ readings: [ResourceReading], held: Int? = nil, latch: Latch = Latch()) { self.readings = readings; self.held = held; self.latch = latch }
    var count: Int { lock.withLock { asked } }
    func observe() async -> ResourceReading {
        let call = lock.withLock { asked += 1; return asked }
        if call == held { await latch.wait() }
        return readings[min(call, readings.count) - 1]
    }
}
private struct FixedDevices: DeviceObserving {
    let content: PhysicalDeviceContent
    func observe() async -> PhysicalDeviceContent { content }
}
/// The service behind a connection, counting what is asked of it. It can answer a whole-snapshot
/// request with an old one, as a late reply would, and can be a service that keeps no journal.
private final class Recording: ServiceEndpoint, @unchecked Sendable {
    private let lock = NSLock()
    private let host: ControlServiceHost
    private var attachCount = 0, snapshotCount = 0, changeCount = 0
    private var late: ServiceSnapshot?
    private var journalled = true
    private var attached: UUID?
    init(_ host: ControlServiceHost) { self.host = host }
    var attaches: Int { lock.withLock { attachCount } }
    var snapshots: Int { lock.withLock { snapshotCount } }
    var changes: Int { lock.withLock { changeCount } }
    var client: UUID? { lock.withLock { attached } }
    func answerLate(_ snapshot: ServiceSnapshot?) { lock.withLock { late = snapshot } }
    func keepJournal(_ kept: Bool) { lock.withLock { journalled = kept } }
    func attach() async throws -> ServiceAttachment {
        let attachment = try await host.attach()
        lock.withLock { attachCount += 1; attached = attachment.client }
        return attachment
    }
    func snapshot(_ client: UUID) async throws -> ServiceSnapshot {
        let old: ServiceSnapshot? = lock.withLock { snapshotCount += 1; return late }
        if let old { return old }
        return try await host.snapshot(client)
    }
    func changes(_ client: UUID, after cursor: UInt64) async throws -> ServiceChanges {
        let kept: Bool = lock.withLock { changeCount += 1; return journalled }
        guard kept else { throw ServiceError.unavailable }
        return try await host.changes(client, after: cursor)
    }
    func detach(_ client: UUID) async { await host.detach(client) }
    func drain(_ client: UUID) async throws -> ServiceSnapshot { try await host.drain(client) }
}

// MARK: - Fixtures

private func fixtureURL(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/" + name)
}
private func fixture(_ name: String) throws -> Data { try Data(contentsOf: fixtureURL(name)) }
private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("control-freshness-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
private func append(_ data: Data, to url: URL) throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: data)
}
private func inode(_ url: URL) throws -> UInt64? {
    (try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber)?.uint64Value
}
@MainActor private func eventually(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<400 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(25))
    }
    return false
}

/// What each source read: the Studio fixture's jobs, the pools and queues, and the devices.
private struct Fixtures {
    /// The Studio observation as the fixture has it, as a source state and as the service sends it.
    let state: StudioState
    let studio: StudioWire
    /// The same read with its last job gone, as the source might next say it.
    let fewer: StudioWire
    let pools: PoolReport
    let runner: RunnerObservation
    var reading: ResourceReading
    let deviceReport: DeviceReport
    let devices: PhysicalDeviceContent

    static func load() async throws -> Fixtures {
        let config = ObservationConfig(adapter: URL(fileURLWithPath: "/adapter.py"),
                                       roots: ObservationRoots(leases: URL(fileURLWithPath: "/lease"), queues: URL(fileURLWithPath: "/queues")),
                                       machine: UUID(uuidString: "5a1d0c0e-0000-4000-8000-000000000004"),
                                       boot: UUID(uuidString: "5a1d0c0e-0000-4000-8000-0000000000b0"))
        // The Studio fixture's `q` lane holds a ticket that cannot be read, which makes that whole read
        // partial. This is the same read once that ticket is gone: every lane readable, every job current.
        var observed = try #require(JSONSerialization.jsonObject(with: try fixture("studio-full.json")) as? [String: Any])
        var lease = try #require(observed["build_lease"] as? [String: Any])
        lease["lanes"] = try #require(lease["lanes"] as? [[String: Any]]).map { lane in
            var readable = lane
            if readable["state"] as? String == "unknown" { readable["state"] = "waiting" }
            return readable
        }
        observed["build_lease"] = lease
        let client = ObservationClient(config: config, executor: FileExecutor(data: try JSONSerialization.data(withJSONObject: observed)), clock: FixedWall(),
                                       monotonic: StepClock())
        let state = StudioState(await client.observe())
        let studio = StudioWire(state)
        // The fixture is a busy Studio: several jobs, each named once.
        let ids = studio.inspector.rows.map(\.id)
        try #require(studio.status == "testing" && studio.degraded == nil, Comment(rawValue: "status \(studio.status), degraded \(studio.degraded ?? "none")"))
        try #require(ids.count >= 3 && Set(ids).count == ids.count && !studio.jobLabels.isEmpty, Comment(rawValue: "\(ids.count) rows, \(studio.jobLabels.count) labels"))
        var fewer = studio
        fewer.inspector.rows.removeLast(); fewer.jobLabels.removeLast(); fewer.lastKnownJobCount = fewer.jobLabels.count
        let pools = try PoolReport.decode(try fixture("pools-full.json"))
        let runner = RunnerObservation.read(fixtureURL("lockkeeper/mixed.json"))
        let reading = ResourceReading(resources: ResourceRowsContent(pools, failure: nil, ageSeconds: nil),
                                      queues: QueuesContent(pools: pools, poolFailure: nil, poolAgeSeconds: nil, runners: [runner]))
        let report = try DeviceReport.decode(try fixture("devices-mixed.json"))
        return Fixtures(state: state, studio: studio, fewer: fewer, pools: pools, runner: runner, reading: reading, deviceReport: report,
                        devices: PhysicalDeviceContent(report, failure: nil, ageSeconds: nil))
    }
}

private func age(_ source: String, _ state: String, _ reason: String? = nil, _ seconds: Int? = nil, sequence: UInt64 = 1, generation: UUID = life) -> SourceAge {
    SourceAge(source: source, state: state, reason: reason, ageSeconds: seconds, generation: generation, sequence: sequence)
}
/// Every source current, each this many seconds since its own last good read.
private func ages(_ generation: UUID = life, studio: Int = 0, pools: Int = 0, queues: Int = 0, devices: Int = 0) -> [SourceAge] {
    [(SourceAge.studio, studio), (SourceAge.pools, pools), (SourceAge.queues, queues), (SourceAge.devices, devices)].map {
        age($0.0, SourceAge.current, nil, $0.1, generation: generation)
    }
}
private func whole(_ fixtures: Fixtures, epoch: UUID = life, revision: UInt64 = 1, cursor: UInt64 = 3, studio: StudioWire? = nil,
                   freshness: [SourceAge]? = nil) -> ServiceSnapshot {
    ServiceSnapshot(epoch: epoch, revision: revision, admission: .open, clients: 1, work: [], studio: studio ?? fixtures.studio,
                    resources: fixtures.reading, devices: fixtures.devices, freshness: freshness ?? ages(epoch), cursor: cursor)
}
private func event(_ sequence: UInt64, _ source: String, at seconds: UInt64, _ change: SourceEvent.Change? = nil, generation: UUID = life) -> SourceEvent {
    SourceEvent(generation: generation, sequence: sequence, source: source, receivedAtNanoseconds: t0 + seconds * second, change: change)
}
private func jobs(_ model: SnapshotReconciler) -> [String] { model.snapshot?.studio.inspector.rows.map(\.id) ?? [] }
private func outline(_ report: FreshnessReplay.Report) -> [String] {
    report.steps.map { [$0.record, $0.outcome, $0.reason].compactMap { $0 }.joined(separator: ":") }
}

/// The four recorded journals, in the order they are demonstrated. Each is what a reader of the
/// service's journal would have been handed, line by line, ending with the clock it is shown at.
private func scenarios(_ f: Fixtures) -> [(name: String, records: [SourceJournalRecord])] {
    func at(_ seconds: UInt64) -> UInt64 { t0 + seconds * second }
    // The Studio lease is read every 5 seconds; the pools and queues are never read again, and the
    // devices were already 25 seconds old when the snapshot was taken.
    let stale = [SourceJournalRecord(snapshot: whole(f, freshness: ages(devices: 25)), receivedAtNanoseconds: t0)]
        + (1...8).map { SourceJournalRecord(event: event(UInt64(3 + $0), SourceEvent.studio, at: UInt64(5 * $0))) }
        + [SourceJournalRecord(clockNanoseconds: at(40))]
    // Event 5 is lost. Nothing after it is applied until a whole snapshot arrives; event 5 then turns up late.
    let dropped = [
        SourceJournalRecord(snapshot: whole(f), receivedAtNanoseconds: t0),
        SourceJournalRecord(event: event(4, SourceEvent.studio, at: 5, .studio(f.fewer))),
        SourceJournalRecord(event: event(6, SourceEvent.studio, at: 15, .studio(f.studio))),
        SourceJournalRecord(event: event(7, SourceEvent.devices, at: 20)),
        SourceJournalRecord(snapshot: whole(f, revision: 4, cursor: 7, freshness: ages(studio: 5, pools: 10, queues: 10)), receivedAtNanoseconds: at(20)),
        SourceJournalRecord(event: event(5, SourceEvent.resources, at: 10)),
        SourceJournalRecord(event: event(8, SourceEvent.studio, at: 25)),
        SourceJournalRecord(clockNanoseconds: at(25)),
    ]
    // The devices' read is stamped far ahead of the clock the journal is shown at, and the first
    // snapshot arrives a second time, late.
    let skew = [
        SourceJournalRecord(snapshot: whole(f), receivedAtNanoseconds: t0),
        SourceJournalRecord(event: event(4, SourceEvent.devices, at: 500)),
        SourceJournalRecord(event: event(5, SourceEvent.studio, at: 10)),
        SourceJournalRecord(snapshot: whole(f), receivedAtNanoseconds: at(15)),
        SourceJournalRecord(clockNanoseconds: at(20)),
    ]
    // The service restarts as a new generation holding one job fewer. Stragglers from the old one arrive after it.
    let reconnect = [
        SourceJournalRecord(snapshot: whole(f), receivedAtNanoseconds: t0),
        SourceJournalRecord(event: event(4, SourceEvent.studio, at: 5)),
        SourceJournalRecord(event: event(1, SourceEvent.studio, at: 12, .studio(f.fewer), generation: nextLife)),
        SourceJournalRecord(snapshot: whole(f, epoch: nextLife, studio: f.fewer), receivedAtNanoseconds: at(20)),
        SourceJournalRecord(event: event(5, SourceEvent.devices, at: 21)),
        SourceJournalRecord(snapshot: whole(f, revision: 9, cursor: 9), receivedAtNanoseconds: at(22)),
        SourceJournalRecord(event: event(4, SourceEvent.resources, at: 24, generation: nextLife)),
        SourceJournalRecord(clockNanoseconds: at(25)),
    ]
    return [("stale", stale), ("dropped-event", dropped), ("clock-skew", skew), ("reconnect", reconnect)]
}
/// A recorded pre-cutover journal already contains projected queues and keeps its original wire shape.
private func journalQueues(_ name: String) throws -> QueuesContent {
    var tail = JournalTail()
    let recorded = tail.read(fixtureURL("freshness-\(name).jsonl"))
    let readings = recorded.lines.compactMap { SourceJournalRecord.decode($0)?.snapshot?.resources?.queues }
    return try #require(readings.last)
}
private func replay(_ name: String) throws -> FreshnessReplay.Result { try FreshnessReplay.run(fixtureURL("freshness-\(name).jsonl")) }

@Suite(.serialized) @MainActor struct FreshnessTests {
    // MARK: Each source's own age

    @Test func exactBoundariesMarkStaleAndUnavailableByReceiptAge() {
        #expect(FreshnessContract.staleAfterNanoseconds == 30 * second && FreshnessContract.unavailableAfterNanoseconds == 60 * second)
        #expect(FreshnessContract.reconcileNanoseconds == 15 * second)
        var ledger = SourceLedger(generation: life)
        #expect(ledger.ages(now: t0).isEmpty)
        let counted = ledger.record(SourceAge.studio, failure: nil, receivedAt: t0)
        #expect(counted)
        let studio = SourceAge.studio
        func at(_ now: UInt64) -> SourceAge? { ledger.ages(now: now).first }
        // One nanosecond short of each limit is still the state before it.
        #expect(at(t0) == age(studio, SourceAge.current, nil, 0))
        #expect(at(t0 + 30 * second - 1) == age(studio, SourceAge.current, nil, 29))
        #expect(at(t0 + 30 * second) == age(studio, SourceAge.stale, "stale", 30))
        #expect(at(t0 + 60 * second - 1) == age(studio, SourceAge.stale, "stale", 59))
        #expect(at(t0 + 60 * second) == age(studio, SourceAge.unavailable, "unavailable", 60))
        #expect(at(t0 + 86_400 * second) == age(studio, SourceAge.unavailable, "unavailable", 86_400))

        // A failed read is unknown at once, with its own reason, and its age still runs from the last good read.
        let failed = ledger.record(studio, failure: "adapterFailed", receivedAt: t0 + 5 * second)
        #expect(failed)
        #expect(at(t0 + 5 * second) == age(studio, SourceAge.unknown, "adapterFailed", 5))
        #expect(at(t0 + 30 * second) == age(studio, SourceAge.stale, "adapterFailed", 30))
        #expect(at(t0 + 60 * second) == age(studio, SourceAge.unavailable, "adapterFailed", 60))
        // A read that claims to have come back before one already counted is not counted.
        let late = ledger.record(studio, failure: nil, receivedAt: t0 + 4 * second)
        #expect(!late && at(t0 + 5 * second) == age(studio, SourceAge.unknown, "adapterFailed", 5))
        // A good read starts the age again and is one more good read.
        let again = ledger.record(studio, failure: nil, receivedAt: t0 + 70 * second)
        #expect(again && at(t0 + 71 * second) == age(studio, SourceAge.current, nil, 1, sequence: 2))
        // A clock that reads before the receipt cannot say how old the read is: no age is made up.
        #expect(at(t0 + 70 * second - 1) == age(studio, SourceAge.unknown, "clockBeforeReceipt", nil, sequence: 2))

        // A source never read well has no age at any time, and one source's reads move no other's.
        ledger.record(SourceAge.devices, failure: "adapterFailed", receivedAt: t0)
        #expect(ledger.ages(now: t0 + 600 * second).map(\.source) == [studio, SourceAge.devices])
        #expect(ledger.ages(now: t0 + 600 * second).last == age(SourceAge.devices, SourceAge.unknown, "adapterFailed", nil, sequence: 0))
        #expect(at(t0 + 71 * second) == age(studio, SourceAge.current, nil, 1, sequence: 2))
        #expect(SourceLedger.verdict(received: nil, failure: nil, now: t0).reason == "notObserved")
        #expect(SourceLedger.verdict(received: nil, failure: nil, now: t0).state == SourceAge.unknown)
    }

    @Test func aSourceGoneUnreadKeepsItsLastValuesAndLeavesTheOthersAlone() async throws {
        let f = try await Fixtures.load()
        let base = whole(f)
        // Every source current: what is shown is what was read.
        #expect(base.presented == base)
        for (state, seconds) in [(SourceAge.stale, 30), (SourceAge.unavailable, 60)] {
            func shown(_ source: String) -> ServiceSnapshot {
                var snapshot = base
                snapshot.freshness = base.freshness?.map { $0.source == source ? age(source, state, state, seconds) : $0 }
                return snapshot.presented
            }
            // The Studio row: unknown, never idle, offering nothing, every job it last held still there.
            let studio = shown(SourceAge.studio).studio
            #expect(studio.status == "unknown" && studio.jobLabels.isEmpty && studio.availableCapacity == nil && studio.ageSeconds == seconds)
            #expect(studio.lastKnownJobCount == base.studio.lastKnownJobCount && studio.inspector.lastKnown)
            #expect(studio.inspector.rows.map(\.id) == base.studio.inspector.rows.map(\.id) && studio.inspector.rows.allSatisfy(\.isLastKnown))
            #expect(studio.inspector.rows.map(\.leaseLabel) == base.studio.inspector.rows.map(\.leaseLabel))
            #expect(shown(SourceAge.studio).resources == base.resources && shown(SourceAge.studio).devices == base.devices)

            // The pools: every claim kept, no place offered, and the resource waits that much older.
            let pools = try #require(shown(SourceAge.pools).resources)
            #expect(pools.resources.state == "unknown" && pools.resources.reason == state && pools.resources.lastKnown && pools.resources.ageSeconds == seconds)
            #expect(pools.resources.pools.map(\.claims) == f.reading.resources.pools.map(\.claims))
            #expect(pools.resources.pools.map(\.held) == f.reading.resources.pools.map(\.held))
            #expect(pools.resources.pools.allSatisfy { $0.state == "unknown" && $0.free == nil && $0.waiting == nil })
            #expect(pools.queues.resourceLastKnown && pools.queues.resourceReason == state && pools.queues.resourceAgeSeconds == seconds)
            #expect(pools.queues.waits.map(\.id) == f.reading.queues.waits.map(\.id))
            #expect(pools.queues.waits.map(\.ageSeconds) == f.reading.queues.waits.map { $0.ageSeconds.map { $0 + seconds } })
            #expect(pools.queues.merge == f.reading.queues.merge && pools.queues.mergeState == "observed")
            #expect(shown(SourceAge.pools).studio == base.studio && shown(SourceAge.pools).devices == base.devices)

            // The merge queues: every branch kept, no owner's row current, the pools beside them untouched.
            let queues = try #require(shown(SourceAge.queues).resources)
            #expect(queues.resources == f.reading.resources && queues.queues.waits == f.reading.queues.waits)
            #expect(queues.queues.mergeState == "unknown" && queues.queues.mergeReason == state)
            #expect(queues.queues.merge.map(\.items) == f.reading.queues.merge.map(\.items))
            #expect(queues.queues.merge.allSatisfy { $0.state == "unknown" && $0.reason == state })
            #expect(shown(SourceAge.queues).studio == base.studio && shown(SourceAge.queues).devices == base.devices)

            // The devices: every device kept, none attached, ready or free.
            let devices = try #require(shown(SourceAge.devices).devices)
            #expect(devices.state == "unknown" && devices.reason == state && devices.lastKnown && devices.ageSeconds == seconds)
            #expect(devices.devices.map(\.id) == f.devices.devices.map(\.id) && devices.devices.map(\.holder) == f.devices.devices.map(\.holder))
            #expect(devices.devices.allSatisfy { $0.connection == DeviceConnection.unknown.rawValue && $0.lease != LeasePresentation.available.rawValue })
            #expect(shown(SourceAge.devices).studio == base.studio && shown(SourceAge.devices).resources == base.resources)
        }
        // A current source is shown as it was read, and the card says the lease's age as its receipt gives it.
        var later = base
        later.freshness = ages(studio: 12, pools: 7)
        #expect(later.presented == later && CardContent.service(.connected(later)).ageSeconds == 12)
        #expect(CardContent.service(.connected(base)).ageSeconds == 0 && base.studio.ageSeconds == 0)
        // A row that never had an age is given none.
        var unseen = base
        unseen.studio = .notObserved
        #expect(CardContent.service(.connected(unseen)).ageSeconds == nil)
        // A read that failed a moment ago is shown as its own source said it: nothing is rewritten.
        var failed = base
        failed.freshness = base.freshness?.map { $0.source == SourceAge.pools ? age(SourceAge.pools, SourceAge.unknown, "adapterFailed", 5) : $0 }
        #expect(failed.presented == failed)
        // A read that cannot be dated is last known with no age.
        var undated = base
        undated.freshness = base.freshness?.map { $0.source == SourceAge.devices ? age(SourceAge.devices, SourceAge.unknown, "clockBeforeReceipt") : $0 }
        let kept = try #require(undated.presented.devices)
        #expect(kept.lastKnown && kept.ageSeconds == nil && kept.reason == "clockBeforeReceipt" && kept.devices.map(\.id) == f.devices.devices.map(\.id))
        #expect(undated.presented.resources == base.resources)
        // A snapshot from a service built before this slice says nothing of ages and is shown as it is.
        var older = base
        older.freshness = nil
        #expect(older.presented == older && CardContent.service(.connected(older)).freshness == nil)
    }

    @Test func theLastKnownFormIsWhatAFailedReadOfTheSameReportShows() async throws {
        let f = try await Fixtures.load()
        // One rule for an unread source and a failed read: the report-based forms are the reference.
        #expect(f.reading.resources.lastKnown(reason: "adapterFailed", ageSeconds: 90) == ResourceRowsContent(f.pools, failure: "adapterFailed", ageSeconds: 90))
        #expect(f.reading.queues.resourcesLastKnown(reason: "adapterFailed", ageSeconds: 90)
                == QueuesContent(pools: f.pools, poolFailure: "adapterFailed", poolAgeSeconds: 90, runners: [f.runner]))
        let kept = f.reading.queues.mergeLastKnown(reason: "adapterFailed", ageSeconds: 90)
        let keptRunner = try #require(kept.merge.first)
        #expect(kept.mergeReason == "adapterFailed" && keptRunner.reason == "adapterFailed" && keptRunner.lastKnown)
        #expect(keptRunner.ageSeconds == 90 && keptRunner.runnerPID == nil)
        #expect(keptRunner.items == f.reading.queues.merge.first?.items && kept.waits == f.reading.queues.waits)
        #expect(f.devices.lastKnown(reason: "adapterFailed", ageSeconds: 90) == PhysicalDeviceContent(f.deviceReport, failure: "adapterFailed", ageSeconds: 90))
        // Aged twice, a source is no older than its age says: nothing is added to itself.
        let once = f.reading.queues.resourcesLastKnown(reason: "stale", ageSeconds: 40)
        #expect(once.resourcesLastKnown(reason: "unavailable", ageSeconds: 70)
                == QueuesContent(pools: f.pools, poolFailure: "stale", poolAgeSeconds: 70, runners: [f.runner]))
        // A failure the content already carries is kept as its reason.
        let unread = ResourceRowsContent(f.pools, failure: "adapterFailed", ageSeconds: 31)
        #expect(unread.lastKnown(reason: "stale", ageSeconds: 31) == unread)
        #expect(ResourceRowsContent.notObserved.lastKnown(reason: "stale", ageSeconds: 31) == ResourceRowsContent.notObserved)
        // A queue report whose last read already failed is left as that read left it.
        let unreadable = f.reading.queues.mergeLastKnown(reason: "adapterFailed", ageSeconds: 12)
        #expect(unreadable.mergeLastKnown(reason: "stale", ageSeconds: 31) == unreadable)

        // Why a Studio read is not a good one.
        var wire = f.studio
        #expect(wire.readFailure == nil)
        wire.degraded = "sourceIncomplete:lane q"
        #expect(wire.readFailure == "sourceIncomplete")
        wire.degraded = "adapterFailed"
        #expect(wire.readFailure == "adapterFailed" && StudioWire.notObserved.readFailure == SourceAge.unknown)
        #expect(QueuesContent.reasons.isSuperset(of: ["stale", "unavailable", "clockBeforeReceipt"]))
    }

    @Test func aFailedWholeRunnerReadKeepsEveryRunnerAtTheMonotonicAge() async throws {
        let f = try await Fixtures.load()
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FileManager.default
        let runners = try ["example", "second"].map { key in
            let home = root.appendingPathComponent(key, isDirectory: true)
            try manager.createDirectory(at: home, withIntermediateDirectories: false)
            var json = try #require(JSONSerialization.jsonObject(with: fixture("lockkeeper/gating.json")) as? [String: Any])
            json["source"] = ["key": key, "version": "9.0"]
            json["observed_at"] = 1_799_999_996
            json["expires_at"] = 1_800_000_120
            try JSONSerialization.data(withJSONObject: json).write(to: home.appendingPathComponent(RunnerObservation.fileName))
            return RunnerConfiguration(key: key, home: home)
        }
        let clock = StepClock()
        let config = ResourceObservationConfig(adapter: root.appendingPathComponent("unused"), runners: runners)
        let client = ResourceObservationClient(config: config, pools: nil, clock: FixedWall(), monotonic: clock)
        var ledger = SourceLedger(generation: life)
        var snapshot = whole(f)
        let first = await client.observe()
        ledger.record(read: SourceEvent.resources, studio: snapshot.studio, resources: first, devices: nil,
                      receivedAt: clock.nowNanoseconds())
        #expect(ledger.ages(now: t0).first { $0.source == SourceAge.queues }
                == age(SourceAge.queues, SourceAge.current, nil, 0))
        #expect(first.queues.merge.map(\.ageSeconds) == [4, 4])
        #expect(first.queues.merge.allSatisfy { $0.state == "observed" && $0.batch != nil })

        // A per-runner missing publication does not fail the entire cycle.
        clock.advance(seconds: 7)
        try manager.removeItem(at: runners[0].home.appendingPathComponent(RunnerObservation.fileName))
        let partial = await client.observe()
        ledger.record(read: SourceEvent.resources, studio: snapshot.studio, resources: partial, devices: nil,
                      receivedAt: clock.nowNanoseconds())
        #expect(ledger.ages(now: t0 + 7 * second).first { $0.source == SourceAge.queues }
                == age(SourceAge.queues, SourceAge.current, nil, 0, sequence: 2))
        #expect(partial.queues.merge[0].lastKnown && partial.queues.merge[0].ageSeconds == 11)
        #expect(partial.queues.merge[1].state == "observed")

        // A whole failed read keeps the last completed cycle and dates it from the source ledger.
        clock.advance(seconds: 5)
        ledger.record(SourceAge.queues, failure: "adapterFailed", receivedAt: clock.nowNanoseconds())
        clock.advance(seconds: 30)
        snapshot.resources = partial
        snapshot.freshness = ledger.ages(now: clock.nowNanoseconds())
        #expect(snapshot.freshness?.first { $0.source == SourceAge.queues }
                == age(SourceAge.queues, SourceAge.stale, "adapterFailed", 35, sequence: 2))
        let shown = try #require(snapshot.presented.resources?.queues)
        #expect(shown.mergeState == "unknown" && shown.mergeReason == "stale")
        #expect(shown.merge.map(\.ageSeconds) == [46, 39])
        #expect(shown.merge.map(\.batch) == first.queues.merge.map(\.batch))
        #expect(shown.merge.allSatisfy { $0.lastKnown && $0.state == "unknown" && $0.runnerPID == nil && $0.runnerVersion == "9.0" })
    }

    // MARK: Reconciliation

    @Test func lostAndOutOfOrderEventsForceAWholeSnapshotAndNeverRewindASource() async throws {
        let f = try await Fixtures.load()
        var model = SnapshotReconciler()
        #expect(model.required && model.snapshot == nil && model.cursor == 0 && model.reconcileDue(now: t0) && model.snapshot(at: t0) == nil)
        func reply(after: UInt64, head: UInt64, _ events: [SourceEvent] = [], revision: UInt64 = 6, trimmed: Bool = false, epoch: UUID = life) -> ServiceChanges {
            ServiceChanges(epoch: epoch, after: after, head: head, events: events, snapshotRequired: trimmed, revision: revision, admission: .draining,
                           clients: 2, work: [OwnedWorkRecord(id: "w", finished: false)], freshness: ages(epoch, studio: 1))
        }
        // Nothing is applied before there is a snapshot to apply it to.
        var seen = [model.apply(event(4, SourceEvent.studio, at: 1, .studio(f.fewer))), model.apply(reply(after: 0, head: 0))]
        #expect(seen == [.snapshotRequired("noSnapshot"), .snapshotRequired("noSnapshot")])

        let base = whole(f)
        seen = [model.apply(base, receivedAt: t0), model.apply(event(4, SourceEvent.studio, at: 5, .studio(f.fewer)))]
        #expect(seen == [.applied, .applied] && model.cursor == 4 && !model.required && model.snapshot?.cursor == 4)
        #expect(model.snapshot?.studio == f.fewer && model.snapshot?.resources == base.resources && model.snapshot?.devices == base.devices)
        // The same event again, and an older one carrying the job list as it was: neither is applied.
        seen = [model.apply(event(4, SourceEvent.studio, at: 5, .studio(f.fewer))), model.apply(event(3, SourceEvent.studio, at: 2, .studio(f.studio)))]
        #expect(seen == [.ignored("outOfOrder"), .ignored("outOfOrder")] && model.snapshot?.studio == f.fewer && jobs(model) == f.fewer.inspector.rows.map(\.id))
        // Event 5 never arrives. Event 6 is not applied, and nor is anything after it, in order or not.
        seen = [model.apply(event(6, SourceEvent.studio, at: 15, .studio(f.studio))), model.apply(event(5, SourceEvent.devices, at: 10)),
                model.apply(reply(after: 4, head: 4))]
        #expect(seen == [.snapshotRequired("gap"), .snapshotRequired("snapshotRequired"), .snapshotRequired("snapshotRequired")])
        #expect(model.required && model.cursor == 4 && model.snapshot?.studio == f.fewer && model.reconcileDue(now: t0))
        // A whole snapshot older than what is held does not heal it and does not rewind it.
        seen = [model.apply(whole(f, revision: 1, cursor: 2), receivedAt: t0 + 6 * second), model.apply(whole(f, revision: 0, cursor: 9), receivedAt: t0 + 6 * second)]
        #expect(seen == [.ignored("outOfOrder"), .ignored("outOfOrder")] && model.required && model.snapshot?.studio == f.fewer)
        // A newer one does.
        seen = [model.apply(whole(f, revision: 5, cursor: 6), receivedAt: t0 + 10 * second)]
        #expect(seen == [.applied] && !model.required && model.cursor == 6 && jobs(model) == f.studio.inspector.rows.map(\.id))

        // A reply of changes is applied whole or not at all.
        let two = [event(7, SourceEvent.studio, at: 12, .studio(f.fewer)), event(8, SourceEvent.devices, at: 13)]
        seen = [model.apply(reply(after: 6, head: 8, two))]
        #expect(seen == [.applied] && model.cursor == 8 && model.snapshot?.studio == f.fewer && model.snapshot?.revision == 6)
        #expect(model.snapshot?.clients == 2 && model.snapshot?.work == [OwnedWorkRecord(id: "w", finished: false)] && model.snapshot?.freshness == ages(studio: 1))
        #expect(model.snapshot?.cursor == 8 && model.snapshot.map { CardContent.service(.connected($0)).serviceNotes.contains("service.draining") } == true)
        // The same reply again, and one from before a revision already held, change nothing.
        seen = [model.apply(reply(after: 6, head: 8, two)), model.apply(reply(after: 8, head: 8, revision: 5))]
        #expect(seen == [.ignored("outOfOrder"), .ignored("outOfOrder")] && model.cursor == 8 && model.snapshot?.revision == 6)
        // A reply missing an event, one whose events are out of order, and one the journal could not fill.
        let healed = whole(f, revision: 7, cursor: 10)
        seen = [model.apply(reply(after: 8, head: 10, [event(9, SourceEvent.studio, at: 14)])), model.apply(reply(after: 8, head: 8)),
                model.apply(healed, receivedAt: t0 + 16 * second),
                model.apply(reply(after: 10, head: 12, [event(12, SourceEvent.studio, at: 18), event(11, SourceEvent.studio, at: 17)], revision: 8)),
                model.apply(healed, receivedAt: t0 + 19 * second),
                model.apply(reply(after: 10, head: 14, revision: 8, trimmed: true))]
        #expect(seen == [.snapshotRequired("gap"), .snapshotRequired("snapshotRequired"), .applied, .snapshotRequired("gap"), .applied,
                         .snapshotRequired("journalTrimmed")])
        #expect(model.required && model.cursor == 10 && model.snapshot == healed)

        // A restarted service is a new generation. Nothing of it is applied to the old one's model,
        // its own snapshot replaces that model even though it counts from the start again, and the
        // old generation is never heard again.
        seen = [model.apply(healed, receivedAt: t0 + 20 * second), model.apply(reply(after: 10, head: 11, epoch: nextLife)),
                model.apply(event(1, SourceEvent.studio, at: 21, .studio(f.fewer), generation: nextLife))]
        #expect(seen == [.applied, .snapshotRequired("generationChanged"), .snapshotRequired("generationChanged")] && model.snapshot == healed)
        let restarted = whole(f, epoch: nextLife, revision: 1, cursor: 1, studio: f.fewer)
        seen = [model.apply(restarted, receivedAt: t0 + 22 * second), model.apply(event(11, SourceEvent.studio, at: 23, .studio(f.studio))),
                model.apply(whole(f, revision: 99, cursor: 99), receivedAt: t0 + 24 * second), model.apply(reply(after: 10, head: 10, revision: 99))]
        #expect(seen == [.applied, .ignored("retiredGeneration"), .ignored("retiredGeneration"), .ignored("retiredGeneration")])
        #expect(model.snapshot == restarted && model.cursor == 1 && !model.required && jobs(model) == f.fewer.inspector.rows.map(\.id))
        #expect(Set(jobs(model)).count == jobs(model).count)
    }

    @Test func aWholeSnapshotIsOwedEveryFifteenSecondsAndAgesRunFromEachReceipt() async throws {
        let f = try await Fixtures.load()
        var timed = SnapshotReconciler()
        _ = timed.apply(whole(f), receivedAt: t0)
        #expect(!timed.reconcileDue(now: t0) && !timed.reconcileDue(now: t0 + 15 * second - 1))
        #expect(timed.reconcileDue(now: t0 + 15 * second) && timed.reconcileDue(now: t0 - 1))

        // A snapshot says how old each source was when it was made; from then each ages from its own receipt.
        var aged = SnapshotReconciler()
        _ = aged.apply(whole(f, freshness: ages(studio: 4, devices: 29)), receivedAt: t0)
        #expect(aged.snapshot(at: t0 + second)?.freshness == [age(SourceAge.studio, SourceAge.current, nil, 5), age(SourceAge.pools, SourceAge.current, nil, 1),
                                                              age(SourceAge.queues, SourceAge.current, nil, 1), age(SourceAge.devices, SourceAge.stale, "stale", 30)])
        // One good read of the devices makes the devices current again and moves nothing else.
        _ = aged.apply(event(4, SourceEvent.devices, at: 20))
        #expect(aged.snapshot(at: t0 + 26 * second)?.freshness == [age(SourceAge.studio, SourceAge.stale, "stale", 30), age(SourceAge.pools, SourceAge.current, nil, 26),
                                                                   age(SourceAge.queues, SourceAge.current, nil, 26),
                                                                   age(SourceAge.devices, SourceAge.current, nil, 6, sequence: 2)])
        // One read of the pools and queues is one read of each.
        _ = aged.apply(event(5, SourceEvent.resources, at: 25))
        #expect(aged.snapshot(at: t0 + 26 * second)?.freshness?[1] == age(SourceAge.pools, SourceAge.current, nil, 1, sequence: 2))
        #expect(aged.snapshot(at: t0 + 26 * second)?.freshness?[2] == age(SourceAge.queues, SourceAge.current, nil, 1, sequence: 2))
        // A Studio read that failed is unknown at once, by its own reason, and still ages from the last good one.
        var failedWire = f.studio
        failedWire.status = "unknown"; failedWire.degraded = "adapterFailed"
        _ = aged.apply(event(6, SourceEvent.studio, at: 26, .studio(failedWire)))
        #expect(aged.snapshot(at: t0 + 26 * second)?.freshness?[0] == age(SourceAge.studio, SourceAge.stale, "adapterFailed", 30))
        // The link is journalled too, and is no observed source: it has no age of its own here.
        _ = aged.apply(event(7, SourceEvent.link, at: 26, .link(nil)))
        #expect(aged.cursor == 7 && aged.snapshot(at: t0 + 26 * second)?.freshness?.map(\.source) == SourceAge.order)

        // What a snapshot said of a failed read, and of a source never read, is kept as it was said.
        var said = SnapshotReconciler()
        _ = said.apply(whole(f, freshness: [age(SourceAge.studio, SourceAge.unknown, "adapterFailed", 12), age(SourceAge.devices, SourceAge.unknown, "notObserved", nil, sequence: 0)]),
                       receivedAt: t0)
        #expect(said.snapshot(at: t0 + 3 * second)?.freshness == [age(SourceAge.studio, SourceAge.unknown, "adapterFailed", 15),
                                                                  age(SourceAge.devices, SourceAge.unknown, "notObserved", nil, sequence: 0)])
        #expect(said.snapshot(at: t0 + 18 * second)?.freshness?.first == age(SourceAge.studio, SourceAge.stale, "adapterFailed", 30))
        #expect(said.snapshot(at: t0 + 3_600 * second)?.freshness?.last == age(SourceAge.devices, SourceAge.unknown, "notObserved", nil, sequence: 0))
        // An older service's snapshot carries no ages and no cursor: it is taken whole, with nothing to age.
        var older = whole(f)
        older.freshness = nil; older.cursor = nil
        var plain = SnapshotReconciler()
        let taken = plain.apply(older, receivedAt: t0)
        #expect(taken == .applied && plain.cursor == 0 && plain.snapshot == older && plain.snapshot(at: t0 + 90 * second)?.freshness == [])
    }

    // MARK: The journal

    @Test func theJournalIsBoundedAndSaysWhenAReaderHasFallenBehind() async throws {
        var journal = EventJournal(generation: life, capacity: 4)
        #expect(journal.head == 0 && journal.floor == 0 && journal.events(after: 0) == [] && journal.events(after: 1) == nil)
        for count in 1...10 {
            let written = journal.append(source: count.isMultiple(of: 2) ? SourceEvent.devices : SourceEvent.studio, change: nil, receivedAt: t0 + UInt64(count) * second)
            #expect(written.sequence == UInt64(count) && written.generation == life)
            // It never holds more than its capacity, whatever is written.
            #expect(journal.events.count == min(count, 4))
        }
        #expect(journal.head == 10 && journal.floor == 6 && journal.events.map(\.sequence) == [7, 8, 9, 10])
        #expect(journal.events(after: 6)?.map(\.sequence) == [7, 8, 9, 10] && journal.events(after: 9)?.map(\.sequence) == [10])
        #expect(journal.events(after: 10) == [] && journal.events(after: 5) == nil && journal.events(after: 0) == nil && journal.events(after: 11) == nil)
        // A journal cannot be made to hold nothing: the newest event is always there.
        var least = EventJournal(generation: life, capacity: 0)
        least.append(source: SourceEvent.studio, change: nil, receivedAt: t0); least.append(source: SourceEvent.studio, change: nil, receivedAt: t0)
        #expect(least.capacity == 1 && least.events.map(\.sequence) == [2] && EventJournal.defaultCapacity == 512)

        // Over the service: a client that has every event is given only what is new, and one that has
        // fallen behind the journal is told to take a whole snapshot.
        let f = try await Fixtures.load()
        let turn = Turnstile()
        let host = ControlServiceHost(observer: ScriptedStudio(f.state), pause: { await turn.wait() }, resources: HeldResources([f.reading]),
                                      devices: FixedDevices(content: f.devices), monotonic: StepClock(), journalCapacity: 2)
        let attached = try await host.attach()
        #expect(attached.snapshot.cursor == 3 && attached.snapshot.epoch == host.epoch)
        let upToDate = try await host.changes(attached.client, after: 3)
        #expect(upToDate.events.isEmpty && !upToDate.snapshotRequired && upToDate.head == 3 && upToDate.after == 3 && upToDate.epoch == host.epoch)
        let oneBehind = try await host.changes(attached.client, after: 1)
        #expect(oneBehind.events.map(\.sequence) == [2, 3] && !oneBehind.snapshotRequired)
        let trimmed = try await host.changes(attached.client, after: 0)
        #expect(trimmed.events.isEmpty && trimmed.snapshotRequired && trimmed.freshness == attached.snapshot.freshness)
        let ahead = try await host.changes(attached.client, after: 4)
        #expect(ahead.events.isEmpty && ahead.snapshotRequired)
        await #expect(throws: ServiceError.unknownClient) { _ = try await host.changes(UUID(), after: 0) }
        await host.stopObserving(); await turn.finish()
    }

    @Test func rotationTruncationPartialRecordsAndARestartedReaderNeverCountAJobTwice() async throws {
        let f = try await Fixtures.load()
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("journal.jsonl")
        let records = [SourceJournalRecord(snapshot: whole(f), receivedAtNanoseconds: t0),
                       SourceJournalRecord(event: event(4, SourceEvent.studio, at: 5, .studio(f.fewer))),
                       SourceJournalRecord(event: event(5, SourceEvent.devices, at: 6)),
                       SourceJournalRecord(event: event(6, SourceEvent.studio, at: 10, .studio(f.studio))),
                       SourceJournalRecord(event: event(7, SourceEvent.resources, at: 12))]
        let lines = try records.map { try $0.line() }
        let clock = try SourceJournalRecord(clockNanoseconds: t0 + 13 * second).line()
        let all = f.studio.inspector.rows.map(\.id), fewer = f.fewer.inspector.rows.map(\.id)
        var tail = JournalTail()
        var model = SnapshotReconciler()
        var outcomes: [SnapshotReconciler.Outcome] = []
        func take(_ batch: JournalTail.Batch) {
            outcomes = []
            for line in batch.lines {
                guard let record = SourceJournalRecord.decode(line) else { continue }
                if let whole = record.snapshot, let received = record.receivedAtNanoseconds { outcomes.append(model.apply(whole, receivedAt: received)) }
                else if let event = record.event { outcomes.append(model.apply(event)) }
            }
        }
        #expect(tail.read(url).missing)

        // A record half written is left where it is until the rest of it arrives.
        let half = lines[2].prefix(lines[2].count / 2)
        try (lines[0] + lines[1] + half).write(to: url)
        var batch = tail.read(url)
        #expect(batch.lines == [lines[0].dropLast(), lines[1].dropLast()] && batch.pending == half.count && !batch.restarted && batch.oversized == 0 && !batch.missing)
        take(batch)
        #expect(outcomes == [.applied, .applied] && model.cursor == 4 && jobs(model) == fewer)
        batch = tail.read(url)
        #expect(batch.lines.isEmpty && batch.pending == half.count && !batch.restarted)
        try append(lines[2].dropFirst(half.count) + lines[3], to: url)
        batch = tail.read(url)
        #expect(batch.lines.count == 2 && batch.pending == 0 && !batch.restarted)
        take(batch)
        #expect(outcomes == [.applied, .applied] && model.cursor == 6 && jobs(model) == all)

        // Rotation: the file is moved away and a new one takes its name, holding the same history and one more event.
        let first = try inode(url)
        try FileManager.default.moveItem(at: url, to: directory.appendingPathComponent("journal.1.jsonl"))
        try lines.reduce(Data(), +).write(to: url)
        #expect(try inode(url) != first)
        batch = tail.read(url)
        #expect(batch.restarted && batch.lines.count == 5 && batch.pending == 0)
        take(batch)
        // Everything already applied is dropped; only the new event is taken. No job appears twice.
        #expect(outcomes == [.ignored("outOfOrder"), .ignored("outOfOrder"), .ignored("outOfOrder"), .ignored("outOfOrder"), .applied])
        #expect(model.cursor == 7 && jobs(model) == all && Set(jobs(model)).count == all.count)

        // Truncation: the same file cut back to less than was already read.
        let rotated = try inode(url)
        try lines[0].write(to: url)
        #expect(try inode(url) == rotated)
        batch = tail.read(url)
        #expect(batch.restarted && batch.lines.count == 1)
        take(batch)
        #expect(outcomes == [.ignored("outOfOrder")] && model.cursor == 7 && jobs(model) == all)
        // Cut back and written again in place, longer than before: its opening bytes give it away.
        try (clock + lines.reduce(Data(), +)).write(to: url)
        #expect(try inode(url) == rotated)
        batch = tail.read(url)
        #expect(batch.restarted && batch.lines.count == 6)
        take(batch)
        #expect(outcomes == Array(repeating: .ignored("outOfOrder"), count: 5) && model.cursor == 7 && jobs(model) == all)
        // Nothing new: nothing is read again.
        batch = tail.read(url)
        #expect(batch.lines.isEmpty && !batch.restarted && batch.pending == 0)

        // A reader that starts again reads the file from its start. Applied to the model it already
        // fed, nothing changes; applied to a new model, it ends where the first one did.
        var restartedReader = JournalTail()
        batch = restartedReader.read(url)
        #expect(!batch.restarted && batch.lines.count == 6)
        take(batch)
        #expect(outcomes == Array(repeating: .ignored("outOfOrder"), count: 5) && model.cursor == 7 && jobs(model) == all)
        let again = try FreshnessReplay.run(url)
        #expect(again.report.jobs == all && again.report.cursor == 7 && !again.report.snapshotRequired && again.snapshot?.studio == model.snapshot?.studio)
        #expect(again.snapshot?.resources == model.snapshot?.resources && again.snapshot?.devices == model.snapshot?.devices)

        // A line longer than any record is passed over whole, finished or not, and the next one is read.
        let big = directory.appendingPathComponent("big.jsonl")
        let long = Data(repeating: 0x41, count: JournalTail.maxLineBytes + 1)
        try (long + Data("\n".utf8) + lines[0]).write(to: big)
        var bigTail = JournalTail()
        batch = bigTail.read(big)
        #expect(batch.oversized == 1 && batch.lines == [lines[0].dropLast()] && batch.pending == 0)
        try append(long, to: big)
        batch = bigTail.read(big)
        #expect(batch.oversized == 1 && batch.lines.isEmpty && batch.pending == 0)
        try append(Data("\n".utf8) + lines[1], to: big)
        batch = bigTail.read(big)
        #expect(batch.oversized == 0 && batch.lines == [lines[1].dropLast()] && !batch.restarted)

        // A line that is not one whole record of one kind is no record.
        #expect(SourceJournalRecord.decode(Data("not json".utf8)) == nil && SourceJournalRecord.decode(Data("{}".utf8)) == nil)
        #expect(SourceJournalRecord.decode(Data(half)) == nil)
        #expect(SourceJournalRecord.decode(try SourceJournalRecord(snapshot: whole(f)).line()) == nil)
        #expect(SourceJournalRecord.decode(try SourceJournalRecord(event: event(4, SourceEvent.studio, at: 5), clockNanoseconds: t0).line()) == nil)
        for (record, line) in zip(records, lines) { #expect(SourceJournalRecord.decode(line) == record) }
        let untidy = try FreshnessReplay.run(lines: [Data("not json".utf8), lines[0], Data(half), lines[1], clock])
        #expect(outline(untidy.report) == ["malformed", "snapshot:applied", "malformed", "event:applied", "clock"] && untidy.report.jobs == fewer)
        // A replay needs its file and its clock.
        #expect(throws: FreshnessReplay.Failure.unreadable) { try FreshnessReplay.run(directory.appendingPathComponent("none.jsonl")) }
        #expect(throws: FreshnessReplay.Failure.noClock) { try FreshnessReplay.run(lines: [lines[0]]) }
        let empty = try FreshnessReplay.run(lines: [clock])
        #expect(empty.snapshot == nil && empty.report.sources.isEmpty && empty.report.snapshotRequired && empty.report.studioStatus == SourceAge.unknown)
        #expect(empty.report.jobs.isEmpty && CardContent.freshnessReplay(empty).statusKey == "Unknown" && CardContent.freshnessReplay(empty).freshness == nil)
    }

    // MARK: The service

    @Test func oneSourceThatStopsAnsweringLeavesEveryOtherSourceUpdating() async throws {
        let f = try await Fixtures.load()
        let clock = StepClock(), turn = Turnstile(), latch = Latch()
        let lastKnown = StudioState(status: .unknown, jobLabels: [], ageSeconds: 20, lastKnownJobCount: f.state.jobLabels.count, availableCapacity: nil,
                                    degraded: .adapterFailed, identities: f.state.identities, identitiesAreLastKnown: true)
        let studio = ScriptedStudio(f.state, failed: lastKnown, failing: [3])
        var changed = f.reading
        changed.resources.pools.removeLast()
        // The second read of the pools and queues does not come back until the test lets it.
        let pools = HeldResources([f.reading, changed], held: 2, latch: latch)
        let host = ControlServiceHost(observer: studio, pause: { await turn.wait() }, resources: pools, devices: FixedDevices(content: f.devices), monotonic: clock)
        let attached = try await host.attach()
        let id = attached.client
        func source(_ name: String) async throws -> SourceAge {
            let snapshot = try await host.snapshot(id)
            return try #require(snapshot.freshness?.first { $0.source == name })
        }
        /// How many good reads each source has had, in the window's order.
        func reads() async -> [UInt64] { (try? await host.snapshot(id).freshness?.map(\.sequence)) ?? [] }
        // The first reading is whole: every source read once, each with its own age.
        #expect(attached.snapshot.freshness == ages(host.epoch) && attached.snapshot.cursor == 3 && attached.snapshot.presented == attached.snapshot)

        // 10 seconds on, the pools read hangs. The Studio lease and the devices are read again all the same.
        clock.advance(seconds: 10); await turn.release()
        let secondRead = await eventually { await reads() == [2, 1, 1, 2] }
        #expect(secondRead)
        var now = try await host.snapshot(id)
        #expect(now.freshness == [age(SourceAge.studio, SourceAge.current, nil, 0, sequence: 2, generation: host.epoch),
                                  age(SourceAge.pools, SourceAge.current, nil, 10, generation: host.epoch),
                                  age(SourceAge.queues, SourceAge.current, nil, 10, generation: host.epoch),
                                  age(SourceAge.devices, SourceAge.current, nil, 0, sequence: 2, generation: host.epoch)])

        // 30 seconds without a good read: the pools and queues are stale, with everything they last
        // held, and the hung source is not read beside itself. In the same pass the Studio read fails:
        // unknown at once, by its own reason, aged from its last good read. The devices carry on.
        clock.advance(seconds: 20); await turn.release()
        let failedRead = await eventually {
            let failure = try? await source(SourceAge.studio).reason
            return failure == "adapterFailed"
        }
        let thirdRead = await eventually { await reads() == [2, 1, 1, 3] }
        #expect(failedRead && thirdRead && studio.count == 3 && pools.count == 2)
        now = try await host.snapshot(id)
        #expect(now.freshness == [age(SourceAge.studio, SourceAge.unknown, "adapterFailed", 20, sequence: 2, generation: host.epoch),
                                  age(SourceAge.pools, SourceAge.stale, "stale", 30, generation: host.epoch),
                                  age(SourceAge.queues, SourceAge.stale, "stale", 30, generation: host.epoch),
                                  age(SourceAge.devices, SourceAge.current, nil, 0, sequence: 3, generation: host.epoch)])
        // The service clears nothing: it holds what each source last said.
        #expect(now.resources == f.reading && now.studio == StudioWire(lastKnown) && now.devices == f.devices)
        var shown = now.presented
        #expect(shown.resources?.resources.lastKnown == true && shown.resources?.resources.ageSeconds == 30)
        #expect(shown.resources?.resources.pools.map(\.claims) == f.reading.resources.pools.map(\.claims))
        // A failed read is shown as its own source said it; the unread one is shown as last known.
        #expect(shown.resources?.queues.mergeState == "unknown" && shown.studio == now.studio && shown.devices == f.devices)
        let card = CardContent.service(.connected(now))
        #expect(card.freshness == now.freshness && card.resources?.lastKnown == true && card.devices == f.devices)
        #expect(card.inspector?.lastKnown == true && card.inspector?.rows.map(\.id) == f.studio.inspector.rows.map(\.id))

        // 60 seconds: unavailable. The Studio lease reads well again and is current, whatever the pools are doing.
        clock.advance(seconds: 30); await turn.release()
        let fourthRead = await eventually { await reads() == [3, 1, 1, 4] }
        #expect(fourthRead && studio.count == 4 && pools.count == 2)
        now = try await host.snapshot(id)
        #expect(now.freshness == [age(SourceAge.studio, SourceAge.current, nil, 0, sequence: 3, generation: host.epoch),
                                  age(SourceAge.pools, SourceAge.unavailable, "unavailable", 60, generation: host.epoch),
                                  age(SourceAge.queues, SourceAge.unavailable, "unavailable", 60, generation: host.epoch),
                                  age(SourceAge.devices, SourceAge.current, nil, 0, sequence: 4, generation: host.epoch)])
        shown = now.presented
        #expect(shown.studio == f.studio && shown.resources?.resources.ageSeconds == 60 && shown.devices == f.devices)
        #expect(shown.resources?.resources.reason == "unavailable" && shown.resources?.resources.lastKnown == true && now.resources == f.reading)

        // The hung read comes back with a change. The pools and queues are current again, and the
        // read that was owed while it was out is made straight after it.
        await latch.release()
        let returned = await eventually { await reads() == [3, 3, 3, 4] }
        #expect(returned && pools.count == 3)
        clock.advance(seconds: 5); await turn.release()
        let fifthRead = await eventually { await reads() == [4, 4, 4, 5] }
        #expect(fifthRead)
        now = try await host.snapshot(id)
        #expect(now.freshness?.map(\.state) == Array(repeating: SourceAge.current, count: 4) && now.freshness?.map(\.ageSeconds) == [0, 0, 0, 0])
        #expect(now.resources == changed && now.studio == f.studio && now.presented == now)

        // Everything since the first snapshot, applied in order to that snapshot, is the service as it now is.
        var model = SnapshotReconciler()
        let cursor = try #require(attached.snapshot.cursor)
        let since = try await host.changes(id, after: cursor)
        let outcomes = [model.apply(attached.snapshot, receivedAt: t0), model.apply(since)]
        now = try await host.snapshot(id)
        #expect(outcomes == [.applied, .applied] && !since.snapshotRequired && since.head == now.cursor)
        #expect(since.events.map(\.sequence) == Array((cursor + 1)...since.head) && since.events.allSatisfy { $0.generation == host.epoch })
        #expect(model.snapshot == now)
        // An unchanged read is journalled as a read and carries nothing; a changed one carries what changed.
        #expect(since.events.filter { $0.source == SourceEvent.devices }.allSatisfy { $0.change == nil })
        #expect(since.events.filter { $0.source == SourceEvent.resources }.compactMap(\.change) == [.resources(changed)])
        #expect(since.events.filter { $0.source == SourceEvent.studio }.compactMap(\.change) == [.studio(StudioWire(lastKnown)), .studio(f.studio)])
        await host.stopObserving(); await turn.finish()
    }

    @Test func theWindowTakesOnlyChangesAndAWholeSnapshotWhenSomethingWasLost() async throws {
        let f = try await Fixtures.load()
        let turn = Turnstile(), clock = StepClock()
        let host = ControlServiceHost(observer: ScriptedStudio(f.state), pause: { await turn.wait() }, resources: HeldResources([f.reading]),
                                      devices: FixedDevices(content: f.devices), monotonic: clock)
        let endpoint = Recording(host)
        let connection = ServiceConnection(endpoint: endpoint, monotonic: clock)
        func fetch() async throws -> ServiceSnapshot {
            guard case .connected(let snapshot) = await connection.fetch() else { throw ServiceError.unavailable }
            return snapshot
        }
        func service() async throws -> ServiceSnapshot { try await host.snapshot(try #require(endpoint.client)) }
        // The first fetch attaches and is a whole snapshot. The next asks only what changed.
        let first = try await fetch()
        #expect(first.cursor == 3 && endpoint.attaches == 1 && endpoint.snapshots == 0 && endpoint.changes == 0)
        var held = try await fetch()
        var said = try await service()
        #expect(held == said && endpoint.changes == 1 && endpoint.snapshots == 0)
        await turn.release()
        let read = await eventually { (try? await service().cursor) == 6 }
        #expect(read)
        held = try await fetch(); said = try await service()
        #expect(held == said && held.cursor == 6 && held.revision > first.revision && endpoint.changes == 2 && endpoint.snapshots == 0)

        // 15 seconds after the last whole snapshot one is owed. An old one arriving late is not
        // taken: the window keeps what it holds, and asks again.
        clock.advance(seconds: 15)
        endpoint.answerLate(first)
        let kept = try await fetch()
        #expect(kept.cursor == 6 && kept.revision == held.revision && kept.studio == held.studio && endpoint.snapshots == 1 && endpoint.changes == 2)
        endpoint.answerLate(nil)
        held = try await fetch(); said = try await service()
        #expect(held == said && endpoint.snapshots == 2 && endpoint.changes == 2)
        held = try await fetch()
        #expect(endpoint.snapshots == 2 && endpoint.changes == 3)
        // One second short of 15, still only changes.
        clock.advance(seconds: 14)
        held = try await fetch()
        #expect(endpoint.snapshots == 2 && endpoint.changes == 4 && held.freshness?.map(\.ageSeconds) == [29, 29, 29, 29])

        // A service that keeps no journal: the window takes whole snapshots and still works.
        endpoint.keepJournal(false)
        held = try await fetch(); said = try await service()
        #expect(held == said && endpoint.snapshots == 3 && endpoint.changes == 5)
        endpoint.keepJournal(true)
        // A service that no longer knows this window is attached to again, as before.
        await host.detach(try #require(endpoint.client))
        held = try await fetch(); said = try await service()
        #expect(held == said && endpoint.attaches == 2)
        await host.stopObserving(); await turn.finish()

        // A window that has fallen behind the journal is told so and takes a whole snapshot.
        let shortTurn = Turnstile()
        let short = ControlServiceHost(observer: ScriptedStudio(f.state), pause: { await shortTurn.wait() }, resources: HeldResources([f.reading]),
                                       devices: FixedDevices(content: f.devices), monotonic: clock, journalCapacity: 1)
        let behind = Recording(short)
        let window = ServiceConnection(endpoint: behind, monotonic: clock)
        guard case .connected(let start) = await window.fetch() else { Issue.record("not connected"); return }
        await shortTurn.release()
        let behindClient = try #require(behind.client)
        let moved = await eventually { (try? await short.snapshot(behindClient).cursor) == 6 }
        #expect(moved && start.cursor == 3)
        guard case .connected(let caught) = await window.fetch() else { Issue.record("not connected"); return }
        #expect(caught.cursor == 6 && behind.changes == 1 && behind.snapshots == 1)
        guard case .connected(let after) = await window.fetch() else { Issue.record("not connected"); return }
        #expect(after.cursor == 6 && behind.changes == 2 && behind.snapshots == 1)
        await short.stopObserving(); await shortTurn.finish()
    }

    @Test func changesCrossTheServiceBoundaryAndAnOlderSnapshotStillReads() async throws {
        let f = try await Fixtures.load()
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let turn = Turnstile()
        let service = try await ServiceMain.run(lockDirectory: directory, observer: ScriptedStudio(f.state), validator: Accepting(), requirement: nil,
                                                listener: .anonymous(), pause: { await turn.wait() }, resources: HeldResources([f.reading]),
                                                devices: FixedDevices(content: f.devices))
        let xpc = XPCEndpoint(endpoint: service.listener.endpoint)
        let attached = try await xpc.attach()
        #expect(attached.snapshot.freshness?.map(\.source) == SourceAge.order && attached.snapshot.cursor == 3)
        #expect(attached.snapshot.freshness?.allSatisfy { $0.state == SourceAge.current && $0.generation == attached.snapshot.epoch && $0.sequence == 1 } == true)
        let none = try await xpc.changes(attached.client, after: 3)
        #expect(none.events.isEmpty && !none.snapshotRequired && none.head == 3 && none.epoch == attached.snapshot.epoch)
        await turn.release()
        let read = await eventually { (try? await xpc.snapshot(attached.client).cursor) == 6 }
        #expect(read)
        let some = try await xpc.changes(attached.client, after: 3)
        let direct = try await service.host.changes(attached.client, after: 3)
        #expect(some.events.map(\.sequence) == [4, 5, 6] && Set(some.events.map(\.source)) == [SourceEvent.studio, SourceEvent.resources, SourceEvent.devices])
        #expect(some.events == direct.events && some.revision == direct.revision && some.freshness.map(\.sequence) == [2, 2, 2, 2])
        let lost = try await xpc.changes(attached.client, after: 99)
        #expect(lost.snapshotRequired && lost.events.isEmpty)
        await #expect(throws: ServiceError.unknownClient) { _ = try await xpc.changes(UUID(), after: 0) }
        // The window's own connection over the same boundary.
        let other = XPCEndpoint(endpoint: service.listener.endpoint)
        let connection = ServiceConnection(endpoint: other)
        guard case .connected(let one) = await connection.fetch(), case .connected(let two) = await connection.fetch() else { Issue.record("not connected"); return }
        #expect(one.cursor == 6 && two.cursor == 6 && two.studio == f.studio && two.resources == f.reading && two.devices == f.devices)
        await connection.close()
        xpc.close(); other.close()
        await service.stop(); await turn.finish()

        // Every kind of change, a reply and a journal record are the same after the wire.
        let changes: [SourceEvent.Change?] = [.studio(f.fewer), .resources(f.reading), .devices(f.devices), .link(nil), nil]
        let events = changes.enumerated().map { event(UInt64($0.offset + 1), SourceEvent.studio, at: UInt64($0.offset), $0.element) }
        #expect(try JSONDecoder().decode([SourceEvent].self, from: JSONEncoder().encode(events)) == events)
        #expect(try JSONDecoder().decode(ServiceChanges.self, from: JSONEncoder().encode(some)) == some)
        let attachment = ServiceAttachment(client: UUID(), snapshot: attached.snapshot)
        #expect(try JSONDecoder().decode(ServiceAttachment.self, from: JSONEncoder().encode(attachment)) == attachment)
        // What a service built before this slice sends has neither ages nor a cursor, and still reads.
        var older = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(attached.snapshot)) as? [String: Any])
        older["freshness"] = nil; older["cursor"] = nil
        let decoded = try JSONDecoder().decode(ServiceSnapshot.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(decoded.freshness == nil && decoded.cursor == nil && decoded.studio == attached.snapshot.studio && decoded.resources == attached.snapshot.resources)
        // An endpoint with no journal says so, and its client falls back to whole snapshots.
        struct Plain: ServiceEndpoint {
            func attach() async throws -> ServiceAttachment { throw ServiceError.unavailable }
            func snapshot(_ client: UUID) async throws -> ServiceSnapshot { throw ServiceError.unavailable }
            func detach(_ client: UUID) async {}
            func drain(_ client: UUID) async throws -> ServiceSnapshot { throw ServiceError.unavailable }
        }
        await #expect(throws: ServiceError.unavailable) { _ = try await Plain().changes(UUID(), after: 0) }
    }

    // MARK: Replay, launcher and window

    @Test func theCommittedJournalsAreWhatTheScenariosWrite() async throws {
        var f = try await Fixtures.load()
        // These recordings were written before the cutover. Reconstruct their timeline using
        // the captured projection and compare all fields of every serialized record.
        f.reading.queues = try journalQueues("stale")
        for (name, records) in scenarios(f) {
            let bytes = try records.reduce(Data()) { try $0 + $1.line() }
            Attachment.record(Attachment(bytes, named: "freshness-\(name).jsonl"))
            var tail = JournalTail()
            let committed = tail.read(fixtureURL("freshness-\(name).jsonl"))
            #expect(!committed.missing && committed.pending == 0 && committed.oversized == 0, Comment(rawValue: name))
            #expect(committed.lines.map(SourceJournalRecord.decode) == records.map(Optional.some), Comment(rawValue: name))
        }
    }

    @Test func aStaleJournalShowsEachSourceByItsOwnAge() async throws {
        let f = try await Fixtures.load()
        let result = try replay("stale")
        // The lease read 0 seconds ago is current; the pools and queues, unread for 40, are stale;
        // the devices, unread for 65, are unavailable. Each by its own receipt, none by another's.
        #expect(result.report.sources == [age(SourceAge.studio, SourceAge.current, nil, 0, sequence: 9), age(SourceAge.pools, SourceAge.stale, "stale", 40),
                                          age(SourceAge.queues, SourceAge.stale, "stale", 40), age(SourceAge.devices, SourceAge.unavailable, "unavailable", 65)])
        #expect(result.report.clockNanoseconds == t0 + 40 * second && result.report.cursor == 11 && !result.report.snapshotRequired)
        #expect(result.report.generation == "5a1d0c0e" && result.report.studioStatus == "testing" && result.report.jobs == f.studio.inspector.rows.map(\.id))
        #expect(outline(result.report) == ["snapshot:applied"] + Array(repeating: "event:applied", count: 8) + ["clock"])
        // What the journal holds is untouched; what the window shows keeps every last value as last known.
        let recordedQueues = try journalQueues("stale")
        #expect(result.snapshot?.resources == ResourceReading(resources: f.reading.resources, queues: recordedQueues))
        #expect(result.snapshot?.devices == f.devices && result.snapshot?.studio == f.studio)
        let card = CardContent.freshnessReplay(result).showing(.overview)
        #expect(card.freshness == result.report.sources && card.headerKey == "freshness.replay.header" && card.noteKey == "freshness.replay.note")
        #expect(card.footerKey == "Fixture data is not gate or landing evidence." && card.serviceNotes.isEmpty)
        #expect(card.statusKey == CardContent.live(f.state).statusKey && card.jobCount == CardContent.live(f.state).jobCount && card.inspector == f.studio.inspector)
        let pools = try #require(card.resources), queues = try #require(card.queues), devices = try #require(card.devices)
        #expect(pools.lastKnown && pools.ageSeconds == 40 && pools.reason == "stale" && pools.pools.map(\.claims) == f.reading.resources.pools.map(\.claims))
        #expect(pools.pools.allSatisfy { $0.free == nil } && ResourceRows.statusLine(pools) == "Last read 40 s ago. Nothing shown here is current.")
        #expect(queues.resourceLastKnown && queues.mergeState == "unknown" && queues.mergeReason == "stale" && queues.merge.map(\.items) == recordedQueues.merge.map(\.items))
        #expect(devices.lastKnown && devices.ageSeconds == 65 && devices.reason == "unavailable" && devices.devices.map(\.id) == f.devices.devices.map(\.id))
        #expect(try JSONDecoder.pairing.decode(FreshnessReplay.Report.self, from: result.report.json()) == result.report)
    }

    @Test func aDroppedEventJournalHoldsStillUntilAWholeSnapshot() async throws {
        let f = try await Fixtures.load()
        let result = try replay("dropped-event")
        #expect(outline(result.report) == ["snapshot:applied", "event:applied", "event:snapshotRequired:gap", "event:snapshotRequired:snapshotRequired",
                                          "snapshot:applied", "event:ignored:outOfOrder", "event:applied", "clock"])
        #expect(result.report.steps.compactMap(\.sequence) == [3, 4, 6, 7, 7, 5, 8])
        #expect(result.report.cursor == 8 && !result.report.snapshotRequired && result.report.jobs == f.studio.inspector.rows.map(\.id))
        #expect(Set(result.report.jobs).count == result.report.jobs.count)
        #expect(result.report.sources == [age(SourceAge.studio, SourceAge.current, nil, 0, sequence: 2), age(SourceAge.pools, SourceAge.current, nil, 15),
                                          age(SourceAge.queues, SourceAge.current, nil, 15), age(SourceAge.devices, SourceAge.current, nil, 5)])
        // Cut off before the whole snapshot arrives, the model is still owed one and shows what it
        // last applied: the job list from event 4, never the one event 6 carried past the gap.
        var tail = JournalTail()
        let lines = tail.read(fixtureURL("freshness-dropped-event.jsonl")).lines
        let cut = try FreshnessReplay.run(lines: Array(lines.prefix(4)) + [try SourceJournalRecord(clockNanoseconds: t0 + 20 * second).line()])
        #expect(cut.report.snapshotRequired && cut.report.cursor == 4 && cut.report.jobs == f.fewer.inspector.rows.map(\.id))
        #expect(cut.report.sources.map(\.ageSeconds) == [15, 20, 20, 20])
    }

    @Test func aSkewedClockNeverMakesUpAnAge() async throws {
        let f = try await Fixtures.load()
        let result = try replay("clock-skew")
        #expect(outline(result.report) == ["snapshot:applied", "event:applied", "event:applied", "snapshot:ignored:outOfOrder", "clock"])
        // The devices' read is stamped after the clock: its age cannot be told, and none is shown.
        // The other three are aged by their own receipts and nothing else.
        #expect(result.report.sources == [age(SourceAge.studio, SourceAge.current, nil, 10, sequence: 2), age(SourceAge.pools, SourceAge.current, nil, 20),
                                          age(SourceAge.queues, SourceAge.current, nil, 20),
                                          age(SourceAge.devices, SourceAge.unknown, "clockBeforeReceipt", nil, sequence: 2)])
        // The sources' own clocks disagree by weeks in these fixtures. No age above is read from them.
        let studio = try #require(JSONSerialization.jsonObject(with: try fixture("studio-full.json")) as? [String: Any])
        let owners = try #require(JSONSerialization.jsonObject(with: try fixture("lockkeeper/mixed.json")) as? [String: Any])
        let leaseObserved = try #require(studio["observed_at"] as? Double), queuesObserved = try #require(owners["observed_at"] as? Double)
        #expect(abs(queuesObserved - leaseObserved) > 86_400)
        let card = CardContent.freshnessReplay(result).showing(.overview)
        let devices = try #require(card.devices), pools = try #require(card.resources)
        #expect(devices.lastKnown && devices.ageSeconds == nil && devices.reason == "clockBeforeReceipt" && devices.devices.map(\.id) == f.devices.devices.map(\.id))
        let recordedQueues = try journalQueues("clock-skew")
        #expect(pools == f.reading.resources && ResourceRows.statusLine(pools) == nil && card.queues == recordedQueues)
        // The host card says the same age for the lease as the strip does: the receipt's, 10 seconds.
        #expect(card.ageSeconds == 10 && card.statusKey == CardContent.live(f.state).statusKey)
        // Pools whose read cannot be dated say so in words and show no age.
        let undated = f.reading.resources.lastKnown(reason: "clockBeforeReceipt", ageSeconds: nil)
        #expect(ResourceRows.statusLine(undated) == "Last read at a time that cannot be told. Nothing shown here is current.")
    }

    @Test func aRestartedServiceReplacesTheModelAndItsJobsAppearOnce() async throws {
        let f = try await Fixtures.load()
        let result = try replay("reconnect")
        #expect(outline(result.report) == ["snapshot:applied", "event:applied", "event:snapshotRequired:generationChanged", "snapshot:applied",
                                          "event:ignored:retiredGeneration", "snapshot:ignored:retiredGeneration", "event:applied", "clock"])
        #expect(result.report.steps.compactMap(\.generation) == ["5a1d0c0e", "5a1d0c0e", "6b2e1d1f", "6b2e1d1f", "5a1d0c0e", "5a1d0c0e", "6b2e1d1f"])
        #expect(result.snapshot?.epoch == nextLife && result.report.generation == "6b2e1d1f" && result.report.cursor == 4 && !result.report.snapshotRequired)
        // The new generation's jobs, once each: nothing of the old generation is added to them.
        #expect(result.report.jobs == f.fewer.inspector.rows.map(\.id) && Set(result.report.jobs).count == result.report.jobs.count)
        #expect(result.report.sources == [age(SourceAge.studio, SourceAge.current, nil, 5, generation: nextLife),
                                          age(SourceAge.pools, SourceAge.current, nil, 1, sequence: 2, generation: nextLife),
                                          age(SourceAge.queues, SourceAge.current, nil, 1, sequence: 2, generation: nextLife),
                                          age(SourceAge.devices, SourceAge.current, nil, 5, generation: nextLife)])
    }

    @Test func theLauncherReplaysOneJournalAndNothingBesideIt() async throws {
        let options = try PreviewOptions.parse(["--freshness-replay", "/j/journal.jsonl", "--destination", "overview", "--capture", "/o/shot.png"])
        #expect(options.freshnessReplay?.path == "/j/journal.jsonl" && options.destination == .overview && options.observe == nil && !options.service)
        #expect(options.captureFormat == .png && !options.linkLive)
        #expect(try PreviewOptions.parse(["--freshness-replay", "/j.jsonl", "--capture", "/o.json", "--capture-format", "inspector-json"]).captureFormat == .inspectorJSON)
        #expect(try PreviewOptions.parse(["--freshness-replay", "/j.jsonl", "--destination", "queues"]).destination == .queues)
        #expect(try PreviewOptions.parse([]).freshnessReplay == nil)
        // A journal is its own source: a relative path, a live source, the service, a fixture, another replay or the link beside it is refused.
        for extra in [["--observe", "live"], ["--service", "live"], ["--fixture", "active"], ["--pairing-replay", "/p.json"], ["--readiness-replay", "/p.json"],
                      ["--link", "live"], ["--link-state", "/s.json"], ["--capture-format", "devices-json"], ["--gate-fixture", "exact", "--gate-evidence", "/o"]] {
            #expect(throws: (any Error).self, Comment(rawValue: extra.joined(separator: " "))) { try PreviewOptions.parse(["--freshness-replay", "/j.jsonl"] + extra) }
        }
        #expect(throws: (any Error).self) { try PreviewOptions.parse(["--freshness-replay", "journal.jsonl"]) }
        #expect(throws: (any Error).self) { try PreviewOptions.parse(["--freshness-replay"]) }

        // A capture is the card as the journal's clock finds it, or the replay's own report.
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = fixtureURL("freshness-stale.jsonl")
        let result = try FreshnessReplay.run(journal)
        let picture = directory.appendingPathComponent("stale.png"), exported = directory.appendingPathComponent("stale.json")
        try NativeCapture.write(try PreviewOptions.parse(["--freshness-replay", journal.path, "--destination", "overview", "--capture", picture.path]), freshness: result)
        // A capture that names no size is drawn at the card's fitted height (B-09), taller than 760 since S-117's row of places.
        let card = CardContent.freshnessReplay(result).showing(.overview)
        #expect(try samePicture(Data(contentsOf: picture), NativeCapture.png(card, size: NativeCapture.fitted(card))))
        try NativeCapture.write(try PreviewOptions.parse(["--freshness-replay", journal.path, "--capture", exported.path, "--capture-format", "inspector-json"]),
                                freshness: result)
        #expect(try JSONDecoder.pairing.decode(FreshnessReplay.Report.self, from: Data(contentsOf: exported)) == result.report)
        // Without `--capture` nothing is written.
        try NativeCapture.write(try PreviewOptions.parse(["--freshness-replay", journal.path]), freshness: result)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() == ["stale.json", "stale.png"])
    }

    // MARK: Ages only once stale (S-43)

    @Test func aReadAgeAppearsOnlyOnceItsSourceIsStale() {
        // The service's own ledger, on the injected clock: the strip shows what its state says, and no threshold of its own.
        var ledger = SourceLedger(generation: life)
        ledger.record(SourceAge.pools, failure: nil, receivedAt: t0)
        func pools(at seconds: UInt64) -> SourceAge? { ledger.ages(now: t0 + seconds * second).first }
        for seconds: UInt64 in [0, 5, 29] {
            let current = pools(at: seconds)
            #expect(current?.state == SourceAge.current && current?.ageSeconds == Int(seconds) && current.flatMap(FreshnessStrip.shownAge) == nil,
                    Comment(rawValue: "\(seconds) s"))
            #expect(current.map { FreshnessStrip.label($0) } == "Pools: current", Comment(rawValue: "\(seconds) s"))
        }
        let stale = pools(at: 30), unavailable = pools(at: 60), later = pools(at: 31)
        #expect(stale?.state == SourceAge.stale && stale.map { FreshnessStrip.label($0) } == "Pools: stale, 30 s ago")
        #expect(later.map { FreshnessStrip.label($0) } == "Pools: stale, 31 s ago" && later.map { FreshnessStrip.spoken($0) } == "Pools: stale, last read 31 s ago")
        #expect(unavailable?.state == SourceAge.unavailable && unavailable.map { FreshnessStrip.label($0) } == "Pools: unavailable, 60 s ago")
        // A failed read 3 seconds after the last good one is last known, and last-known data always says its age.
        ledger.record(SourceAge.pools, failure: "adapterFailed", receivedAt: t0 + 3 * second)
        let lastKnown = pools(at: 3)
        #expect(lastKnown == age(SourceAge.pools, SourceAge.unknown, "adapterFailed", 3) && lastKnown.flatMap(FreshnessStrip.shownAge) == 3)
        #expect(lastKnown.map { FreshnessStrip.label($0) } == "Pools: unknown, 3 s ago" && lastKnown.map { FreshnessStrip.spoken($0) } == "Pools: unknown, last read 3 s ago")
        // A source whose age cannot be told still shows none, rather than a made-up one.
        #expect(FreshnessStrip.label(age(SourceAge.devices, SourceAge.unknown, "clockBeforeReceipt")) == "Devices: unknown")

        // Spoken, a current source names itself and says it is current, and says no number at all.
        let fresh = age(SourceAge.studio, SourceAge.current, nil, 5)
        for language in languages {
            let said = FreshnessStrip.spoken(fresh, language: language)
            #expect(said.contains(PreviewStrings.text("freshness.source.studio", language: language)), Comment(rawValue: language))
            #expect(said.contains(PreviewStrings.text("freshness.state.current", language: language)), Comment(rawValue: language))
            #expect(said.rangeOfCharacter(from: .decimalDigits) == nil && !said.contains("%"), Comment(rawValue: language + " " + said))
        }
        #expect(FreshnessStrip.spoken(fresh) == "Jobs: current")
        #expect(FreshnessStrip.summary([fresh]) == "1 source, Jobs: current")

        // One stale source shows its age; the others, current, show none.
        let mixed = [age(SourceAge.studio, SourceAge.current, nil, 2), age(SourceAge.pools, SourceAge.stale, "stale", 31),
                     age(SourceAge.queues, SourceAge.current, nil, 4), age(SourceAge.devices, SourceAge.current, nil, 12)]
        #expect(mixed.map { FreshnessStrip.label($0) } == ["Jobs: current", "Pools: stale, 31 s ago", "Queues: current", "Devices: current"])
        #expect(mixed.map(FreshnessStrip.shownAge) == [nil, 31, nil, nil])
    }

    @Test func theStaleJournalShowsAnAgeOnlyOnItsStaleSources() async throws {
        let f = try await Fixtures.load()
        let result = try replay("stale")
        let labels = result.report.sources.map { FreshnessStrip.label($0) }
        #expect(labels == ["Jobs: current", "Pools: stale, 40 s ago", "Queues: stale, 40 s ago", "Devices: unavailable, 65 s ago"])
        // The host card's "observed … ago" is the Studio source's read age: current, so not shown.
        let card = CardContent.freshnessReplay(result).showing(.overview)
        #expect(card.ageSeconds == 0 && FreshnessStrip.hostAge(card) == nil)
        #expect(FreshnessStrip.hostAge(CardContent.freshnessReplay(try replay("clock-skew")).showing(.overview)) == nil)
        // The same source gone stale shows its age on the host card as in the strip.
        var unread = whole(f)
        unread.freshness = unread.freshness?.map { $0.source == SourceAge.studio ? age(SourceAge.studio, SourceAge.stale, "stale", 31) : $0 }
        let shown = CardContent.service(.connected(unread))
        #expect(shown.ageSeconds == 31 && FreshnessStrip.hostAge(shown) == 31)
        // A card that carries no source ages, a fixture's, keeps its observed age as before.
        let fixture = CardContent.live(f.state)
        #expect(fixture.freshness == nil && FreshnessStrip.hostAge(fixture) == fixture.ageSeconds)
        // What is drawn follows: the replay's card is a different picture from the same card with its Studio source stale.
        var staleHost = card
        staleHost.freshness = card.freshness?.map { $0.source == SourceAge.studio ? age(SourceAge.studio, SourceAge.stale, "stale", 30) : $0 }
        #expect(try NativeCapture.png(staleHost) != NativeCapture.png(card))
    }

    @Test func theCurrentAndAgedFormsReadInFiveLanguagesWithNoKeyAddedOrRemoved() throws {
        let current = age(SourceAge.pools, SourceAge.current, nil, 12), stale = age(SourceAge.pools, SourceAge.stale, "stale", 31)
        for language in languages {
            let text = { PreviewStrings.text($0, language: language) }
            let locale = Locale(identifier: language)
            #expect(FreshnessStrip.label(current, language: language)
                    == String(format: text("freshness.label"), locale: locale, text("freshness.source.pools"), text("freshness.state.current")), Comment(rawValue: language))
            #expect(FreshnessStrip.label(stale, language: language)
                    == String(format: text("freshness.label.aged"), locale: locale, text("freshness.source.pools"), text("freshness.state.stale"),
                              ResourceText.age(31, language: language)), Comment(rawValue: language))
            for key in ["freshness.label", "freshness.label.aged", "freshness.label.spoken"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
        }
        // The catalog's freshness keys are the ones S-15 added, no more and no fewer.
        let catalog = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Localizable.xcstrings")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        #expect(Set(strings.keys.filter { $0.hasPrefix("freshness.") }) == [
            "freshness.label", "freshness.label.aged", "freshness.label.spoken", "freshness.lastKnown.undated", "freshness.replay.header",
            "freshness.replay.note", "freshness.source.devices", "freshness.source.pools", "freshness.source.queues", "freshness.source.studio",
            "freshness.sources", "freshness.state.current", "freshness.state.stale", "freshness.state.unavailable", "freshness.state.unknown",
        ])
        #expect(strings["observed.age"] != nil)
    }

    // MARK: One source's failure kept small (S-44)

    /// The service's card for these sources, as the overview shows it.
    private func overview(_ snapshot: ServiceSnapshot) -> CardContent { CardContent.service(.connected(snapshot)).showing(.overview) }
    private func unavailablePools(_ f: Fixtures) throws -> ServiceSnapshot {
        let unreadable = try PoolReport.decode(try fixture("pools-unavailable.json"))
        var snapshot = whole(f)
        snapshot.resources = ResourceReading(resources: ResourceRowsContent(unreadable, failure: nil, ageSeconds: nil),
                                             queues: QueuesContent(pools: unreadable, poolFailure: nil, poolAgeSeconds: nil, runners: [f.runner]))
        return snapshot
    }
    private func unread(_ snapshot: ServiceSnapshot, _ sources: Set<String>, seconds: Int = 40) -> ServiceSnapshot {
        var shown = snapshot
        shown.freshness = snapshot.freshness?.map { sources.contains($0.source) ? age($0.source, SourceAge.stale, "stale", seconds) : $0 }
        return shown
    }

    @Test func onePoolSourceUnreadIsASmallStateOnThePoolsAlone() async throws {
        let f = try await Fixtures.load()
        let card = overview(try unavailablePools(f))
        // The title position speaks for the whole: the service is connected and the Studio's jobs are what it read. The
        // header says Live and names no source (S-116).
        let header = CardHeader(card)
        #expect(header.connection == .live && !header.reportsProblem && header.connectionRole == .secondaryText)
        #expect(!header.words().contains(PreviewStrings.text("pools.title")) && header.failing == 1)
        #expect(HostTitle(card) == HostTitle(symbol: card.symbol, detailKey: "Verification job in progress", statusKey: "Testing", role: .text))
        #expect(SourceState.studio(card) == nil)
        // The pools header carries the small state; the devices header carries none.
        let pools = try #require(card.resources), devices = try #require(card.devices)
        let state = try #require(SourceState.pools(pools))
        #expect(state.kind == .unread && state.ageSeconds == nil && state.words() == "Not read" && state.role == .attention)
        #expect(state.symbol == "exclamationmark.triangle" && state.reason == ResourceRows.headline(pools).unknown)
        #expect(SourceState.devices(devices) == nil)
        // Every pool is still there, unknown, and none offers a free place.
        #expect(pools.pools.count == 8 && pools.pools.allSatisfy { ResourceRowsContent.places($0).allSatisfy { $0.state != .free } })
        // Current pools carry no state at all.
        #expect(SourceState.pools(f.reading.resources) == nil && SourceState.waits(f.reading.queues) == nil && SourceState.merge(f.reading.queues) == nil)
        let png = try NativeCapture.png(card)
        Attachment.record(Attachment(png, named: "s44-pools-unavailable-en.png"))
        #expect(try png != NativeCapture.png(overview(whole(f))))
    }

    @Test func theSmallStateIsNoLargerThanASectionTitle() {
        #expect(SourceState.style == .body)
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3] {
            #expect(TypeScale.pointSize(SourceState.style, size) <= TypeScale.pointSize(.title, size), Comment(rawValue: "\(size)"))
            #expect(TypeScale.pointSize(SourceState.style, size) < TypeScale.pointSize(.numeral, size), Comment(rawValue: "\(size)"))
        }
        // It keeps its role colour, symbol and words: a failure is made small, never hidden.
        let kept = SourceState(kind: .lastKnown, ageSeconds: 40, reason: "r"), lost = SourceState(kind: .unread, ageSeconds: nil, reason: "r")
        #expect(kept.role == .stale && lost.role == .attention && kept.symbol != lost.symbol)
        #expect(kept.words() == "Last known, 40 s ago" && lost.words() == "Not read")
    }

    @Test func theTitleSpeaksForTheWholeOnly() async throws {
        let f = try await Fixtures.load()
        // The Studio's jobs unread while the rest is current: the title says the service is connected, and the jobs say
        // their own failure, small, with their age, under the host's name. The card's age line gives way to it.
        let jobs = overview(unread(whole(f), [SourceAge.studio]))
        #expect(HostTitle(jobs) == HostTitle(symbol: "gearshape.2", detailKey: "service.connected", statusKey: "Connected", role: .text))
        let small = try #require(SourceState.studio(jobs))
        #expect(small.kind == .lastKnown && small.ageSeconds == 40 && small.words() == "Last known, 40 s ago" && small.role == .stale)
        #expect(jobs.inspector?.lastKnown == true && jobs.inspector?.rows.map(\.id) == f.studio.inspector.rows.map(\.id))
        let jobPools = try #require(jobs.resources), jobDevices = try #require(jobs.devices)
        #expect(SourceState.pools(jobPools) == nil && SourceState.devices(jobDevices) == nil)
        // Every source unread: that is the whole, and the title says so, in the attention role.
        let all = overview(unread(whole(f), Set(SourceAge.order)))
        #expect(HostTitle(all) == HostTitle(symbol: "exclamationmark.triangle", detailKey: "sources.unread.detail", statusKey: "sources.unread.title", role: .attention))
        #expect(PreviewStrings.text(HostTitle(all).statusKey) == "Nothing read")
        let allPools = try #require(all.resources), allDevices = try #require(all.devices)
        #expect([SourceState.studio(all), SourceState.pools(allPools), SourceState.devices(allDevices)].allSatisfy { $0?.kind == .lastKnown })
        // Two sources unread of four is not the whole.
        #expect(HostTitle(overview(unread(whole(f), [SourceAge.studio, SourceAge.pools]))).statusKey == "Connected")
        // A card with no source ages, a fixture's, keeps its own title.
        let fixture = CardContent.live(f.state)
        #expect(HostTitle(fixture) == HostTitle(symbol: fixture.symbol, detailKey: fixture.detailKey, statusKey: fixture.statusKey, role: .text))
        #expect(try NativeCapture.png(jobs) != NativeCapture.png(overview(whole(f))))
    }

    @Test func lastKnownPoolsKeepTheirPlacesMarkedAndDrawNoFreeTile() async throws {
        let f = try await Fixtures.load()
        let card = overview(unread(whole(f), [SourceAge.pools], seconds: 45))
        let pools = try #require(card.resources)
        let state = try #require(SourceState.pools(pools))
        #expect(state.kind == .lastKnown && state.ageSeconds == 45 && state.words() == "Last known, 45 s ago" && state.symbol == ResourceRows.lastKnownSymbol)
        // Every claim stays in its place; nothing is free, nothing is emptied.
        #expect(pools.lastKnown && pools.pools.map(\.claims) == f.reading.resources.pools.map(\.claims))
        #expect(pools.pools.map { ResourceRowsContent.places($0).count } == f.reading.resources.pools.map { ResourceRowsContent.places($0).filter { $0.state != .free }.count })
        #expect(pools.pools.allSatisfy { ResourceRowsContent.places($0).allSatisfy { $0.state != .free } && $0.free == nil })
        // The waits that come from the same report say so on their own section, with the same age.
        let queues = try #require(card.queues)
        let waits = try #require(SourceState.waits(queues))
        #expect(waits.kind == .lastKnown && waits.ageSeconds == 45)
        // Devices last known say so on theirs, and their failure line moves into the state.
        let devices = try #require(overview(unread(whole(f), [SourceAge.devices], seconds: 65)).devices)
        let kept = try #require(SourceState.devices(devices))
        #expect(kept.kind == .lastKnown && kept.ageSeconds == 65)
        // The section's own sentence stays under its header, in body text, as the reason.
        #expect(PhysicalDeviceRows.statusLines(devices).first?.text == "Last read 65 s ago. Nothing shown here is current.")
    }

    @Test func theOwnersReasonIsSpokenAndExported() async throws {
        let f = try await Fixtures.load()
        // A failed read keeps the last report: the reason is the owner's, in words aloud and as its code in the export.
        let pools = f.reading.resources.lastKnown(reason: "adapterFailed", ageSeconds: 50)
        let state = try #require(SourceState.pools(pools))
        #expect(state.spoken("pools.title") == "Pools on this Mac, Last known, 50 s ago, The pool report could not be read.")
        let exported = try #require(try JSONSerialization.jsonObject(with: pools.json()) as? [String: Any])
        #expect(exported["reason"] as? String == "adapterFailed" && exported["lastKnown"] as? Bool == true && exported["ageSeconds"] as? Int == 50)
        let devices = f.devices.lastKnown(reason: "schemaUnsupported", ageSeconds: 70)
        let said = try #require(SourceState.devices(devices)).spoken("devices.title")
        #expect(said.contains("The device report is a version this app does not read.") && said.contains("70 s"))
        let device = try #require(try JSONSerialization.jsonObject(with: devices.json()) as? [String: Any])
        #expect(device["reason"] as? String == "schemaUnsupported")
        // Unread for want of a good read: the reason is the freshness rule's own words.
        #expect(SourceState.pools(f.reading.resources.lastKnown(reason: "stale", ageSeconds: 31))?.reason == "no good read for 30 seconds or more")
        // Never read at all: unread, with no age, and the section's own sentence.
        let never = ResourceRowsContent(nil, failure: "adapterFailed", ageSeconds: nil)
        #expect(SourceState.pools(never) == SourceState(kind: .unread, ageSeconds: nil, reason: "The pool report could not be read."))
        #expect(SourceState.pools(.notObserved)?.reason == "No pool source is observed.")
        // The pools that could not be read are said so in the pools-unavailable report's export too: its headline is unknown.
        let unreadable = try #require(overview(try unavailablePools(f)).resources)
        let headline = try #require(try JSONSerialization.jsonObject(with: unreadable.json()) as? [String: Any])["headline"] as? [String: Any]
        #expect(headline?["state"] as? String == "unknown" && headline?["reason"] != nil)
        // The Studio's jobs: the reason is the freshness words, or the card's own sentence for a failed read.
        let jobs = try #require(SourceState.studio(overview(unread(whole(f), [SourceAge.studio]))))
        #expect(jobs.spoken("freshness.source.studio") == "Jobs, Last known, 40 s ago, no good read for 30 seconds or more")
        var failed = whole(f)
        failed.studio = .notObserved
        failed.freshness = failed.freshness?.map { $0.source == SourceAge.studio ? age(SourceAge.studio, SourceAge.unknown, "notObserved", nil) : $0 }
        let card = overview(failed)
        #expect(SourceState.studio(card) == SourceState(kind: .unread, ageSeconds: nil, reason: "no source is observed"))
        #expect(HostTitle(card).statusKey == "Connected")
        // A partial read whose jobs are still shown is no failure of the whole source: the title keeps the Studio's state.
        var partial = whole(f)
        partial.freshness = partial.freshness?.map { $0.source == SourceAge.studio ? age(SourceAge.studio, SourceAge.unknown, "sourceIncomplete", 0) : $0 }
        let shown = overview(partial)
        #expect(SourceState.studio(shown) == nil && HostTitle(shown).statusKey == "Testing")
    }

    @Test func theShortStateWordsReadInFiveLanguages() {
        let keys = ["source.state.lastKnown", "source.state.unread", "source.state.aged", "Connected", "service.connected", "sources.unread.title", "sources.unread.detail"]
        var words: [String] = []
        for language in languages {
            for key in keys {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && (value != key || key == "Connected"), Comment(rawValue: language + " " + key))
            }
            let kept = SourceState(kind: .lastKnown, ageSeconds: 40, reason: "r").words(language: language)
            let lost = SourceState(kind: .unread, ageSeconds: nil, reason: "r").words(language: language)
            #expect(kept.contains(ResourceText.age(40, language: language)) && !kept.contains("%") && kept != lost, Comment(rawValue: language))
            // Two or three words: short enough for a header line.
            #expect(lost.split(separator: " ").count <= 3 && PreviewStrings.text("source.state.lastKnown", language: language).split(separator: " ").count <= 3,
                    Comment(rawValue: language))
            words.append(kept)
        }
        #expect(Set(words).count == 5)
        #expect(SourceState(kind: .lastKnown, ageSeconds: 40, reason: "r").words(language: "de") == "Letzter Stand, vor 40 s")
    }

    @Test func agesAndStatesReadInFiveLanguagesAndRenderOnTheCard() async throws {
        let keys = SourceAge.order.map { "freshness.source." + $0 }
            + [SourceAge.current, SourceAge.stale, SourceAge.unavailable, SourceAge.unknown].map { "freshness.state." + $0 }
            + ["freshness.label", "freshness.label.aged", "freshness.label.spoken", "freshness.sources", "freshness.lastKnown.undated", "freshness.replay.header", "freshness.replay.note",
               "queues.reason.stale", "queues.reason.unavailable", "queues.reason.clockBeforeReceipt"]
        let stale = age(SourceAge.pools, SourceAge.stale, "stale", 40), undated = age(SourceAge.devices, SourceAge.unknown, "clockBeforeReceipt")
        var labels: [String] = []
        for language in languages {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            // The count of sources takes its number, and the singular and plural differ.
            let one = ResourceText.count("freshness.sources", 1, language: language), four = ResourceText.count("freshness.sources", 4, language: language)
            #expect(one.contains("1") && four.contains("4") && one != four, Comment(rawValue: language))
            // A label names its source and state in that language and carries the age; one with no age carries none.
            let aged = FreshnessStrip.label(stale, language: language), bare = FreshnessStrip.label(undated, language: language)
            #expect(aged.contains(PreviewStrings.text("freshness.source.pools", language: language)) && aged.contains(PreviewStrings.text("freshness.state.stale", language: language)))
            #expect(aged.contains(ResourceText.age(40, language: language)) && !aged.contains("%"), Comment(rawValue: language))
            #expect(bare.contains(PreviewStrings.text("freshness.state.unknown", language: language)) && !bare.contains("%") && !bare.contains("0"), Comment(rawValue: language))
            // Spoken, the same label is said in full, and the whole strip is one sentence.
            let said = FreshnessStrip.spoken(stale, language: language)
            #expect(said != aged && said.contains(ResourceText.age(40, language: language)) && !said.contains("%"), Comment(rawValue: language))
            #expect(FreshnessStrip.spoken(undated, language: language) == bare)
            #expect(FreshnessStrip.summary([stale, undated], language: language) == [ResourceText.count("freshness.sources", 2, language: language), said, bare].joined(separator: ", "))
            labels.append(aged)
        }
        #expect(Set(labels).count == 5)
        #expect(FreshnessStrip.label(stale) == "Pools: stale, 40 s ago" && FreshnessStrip.label(undated) == "Devices: unknown")
        #expect(FreshnessStrip.spoken(stale) == "Pools: stale, last read 40 s ago")
        #expect(FreshnessStrip.label(stale, language: "de") == "Pools: veraltet, vor 40 s" && FreshnessStrip.spoken(stale, language: "de") == "Pools: veraltet, vor 40 s gelesen")
        // The Studio lease's source goes by the card's own word for what it holds.
        #expect(FreshnessStrip.label(age(SourceAge.studio, SourceAge.current, nil, 0)) == "Jobs: current")
        #expect(FreshnessStrip.label(age(SourceAge.queues, SourceAge.unavailable, "unavailable", 125)) == "Queues: unavailable, \(ResourceText.age(125)) ago")
        #expect(FreshnessStrip.summary([stale]) == "1 source, Pools: stale, last read 40 s ago")
        #expect(ResourceText.count("freshness.sources", 1) == "1 source" && ResourceText.count("freshness.sources", 4) == "4 sources")
        // A source or state this build has no word for is shown as it was sent, never as a blank or as current.
        #expect(FreshnessStrip.label(age("tides", "ebbing")) == "tides: ebbing" && FreshnessStrip.spoken(age("tides", "ebbing", nil, 7)) == "tides: ebbing, 7 s ago")
        #expect(Set([SourceAge.current, SourceAge.stale, SourceAge.unavailable, SourceAge.unknown].map(FreshnessStrip.symbol)).count == 4)
        #expect(FreshnessStrip.symbol("ebbing") == FreshnessStrip.symbol(SourceAge.unknown))

        // The card: one render a language for the stale journal, and one for each other journal. Each is drawn whole, at the
        // height a capture that names no size takes (B-09): since S-117 the row of places stands above the columns, and at
        // 1100 × 760 the devices' title, all that tells the clock-skew card from another, is below the picture.
        var renders: [Data] = []
        let staleResult = try replay("stale")
        for language in languages {
            let card = CardContent.freshnessReplay(staleResult).showing(.overview)
            let png = try NativeCapture.png(card, language: language, size: NativeCapture.fitted(card, language: language))
            #expect(png.count > 10_000, Comment(rawValue: language))
            Attachment.record(Attachment(png, named: "freshness-stale-\(language).png"))
            renders.append(png)
        }
        for name in ["dropped-event", "clock-skew", "reconnect"] {
            let card = CardContent.freshnessReplay(try replay(name)).showing(.overview)
            let png = try NativeCapture.png(card, size: NativeCapture.fitted(card))
            Attachment.record(Attachment(png, named: "freshness-\(name)-en.png"))
            renders.append(png)
        }
        let waits = try NativeCapture.png(CardContent.freshnessReplay(staleResult).showing(.queues))
        Attachment.record(Attachment(waits, named: "freshness-stale-queues-en.png"))
        renders.append(waits)
        #expect(Set(renders).count == 9)
        // Since S-116 there is no strip of every source's age: what tells the clock-skew card from the dropped-event one is the
        // devices' own state, named on the devices' title line even where the branch has room for nothing else.
        let skewed = CardContent.freshnessReplay(try replay("clock-skew")).showing(.overview)
        #expect(SourceState.failing(skewed).map(\.source) == [SourceAge.devices])
        #expect(SourceState.failing(CardContent.freshnessReplay(try replay("dropped-event")).showing(.overview)).isEmpty)
        // The ages are part of the picture: the same card without them is a different one.
        var bare = CardContent.freshnessReplay(staleResult).showing(.overview)
        bare.freshness = nil
        #expect(try NativeCapture.png(bare) != renders[0])
        bare.freshness = []
        #expect(try NativeCapture.png(bare) != renders[0])
    }

    // MARK: One header, each failure at its own section (S-116)

    @Test func twoFailedSourcesAreEachNamedOnceAtTheirOwnSectionsWithTheirAgesAndReasons() async throws {
        let f = try await Fixtures.load()
        let card = overview(aged(aged(whole(f), [SourceAge.pools], seconds: 31), [SourceAge.devices], seconds: 54))
        let failing = SourceState.failing(card)
        // Two sources, each once, in its own section, each with its own age since its last good read and its reason spoken.
        #expect(failing.map(\.source) == [SourceAge.pools, SourceAge.devices] && failing.map(\.sectionKey) == ["pools.title", "devices.title"])
        #expect(failing.map(\.state.ageSeconds) == [31, 54] && failing.allSatisfy { $0.state.kind == .lastKnown })
        for failure in failing {
            let spoken = failure.state.spoken(failure.sectionKey)
            #expect(spoken.hasPrefix(PreviewStrings.text(failure.sectionKey)) && spoken.contains(failure.state.words())
                    && spoken.hasSuffix(failure.state.reason) && !failure.state.reason.isEmpty, Comment(rawValue: spoken))
        }
        #expect(failing[0].state.words() == "Last known, \(ResourceText.age(31)) ago" && failing[1].state.words() == "Last known, \(ResourceText.age(54)) ago")
        // The Studio's jobs are healthy and stay current: counted, listed, and not named as a failure anywhere.
        #expect(SourceState.studio(card) == nil && card.jobCount != nil && HostTitle(card).statusKey == "Testing")
        // The header names neither source and draws no age: it says Live, and counts the two only aloud.
        let header = CardHeader(card)
        #expect(header.connection == .live && header.failing == 2)
        #expect(header.words() == ["Signalbox", "Mac Studio", "Live"])
        #expect(header.spoken() == "Signalbox, Mac Studio, Live, 2 sources not current")
        // In each language the two ages are the sections' own, and the spoken count takes its plural.
        for language in languages {
            let words = SourceState.failing(card, language: language).map { $0.state.words(language: language) }
            #expect(words.count == 2 && words[0] != words[1] && words.allSatisfy { !$0.isEmpty }, Comment(rawValue: language))
            #expect(CardHeader(card).spoken(language: language).hasSuffix(ResourceText.count(CardHeader.sourcesKey, 2, language: language)))
        }
        let png = try NativeCapture.png(card, appearance: .dark, size: CaptureSize(width: 1024, height: 768))
        Attachment.record(Attachment(png, named: "s116-two-failed-1024x768-dark.png"))
    }

    @Test func anOldHeldSlotIsMutedAtOnceAndAFirstFailureMakesNoFreePlace() async throws {
        let f = try await Fixtures.load()
        let current = overview(whole(f)), failed = overview(aged(whole(f), [SourceAge.pools], seconds: 31))
        let now = try #require(current.resources), kept = try #require(failed.resources)
        // Muted on the first failure, not by degrees from 30 to 60 seconds: the retained reading is drawn at less than full strength.
        #expect(ResourceRows.emphasis(now) == 1 && ResourceRows.emphasis(kept) == ResourceRows.retainedEmphasis && ResourceRows.retainedEmphasis < 0.7)
        // No place the reading held is shown free, and no free place is made: held and free counts are not raised.
        func count(_ content: ResourceRowsContent, _ state: ResourceRowsContent.Place.State) -> Int {
            content.pools.reduce(0) { $0 + ResourceRowsContent.places($1).filter { $0.state == state }.count }
        }
        #expect(count(kept, .free) <= count(now, .free) && count(kept, .free) == 0, Comment(rawValue: "\(count(kept, .free)) of \(count(now, .free))"))
        #expect(count(now, .held) > 0)
        // In the picture: no tile keeps the held colour, and each held tile is still a patch, never the surface.
        let held = try #require(Palette.held.value(in: .dark)), surface = try #require(Palette.surface.value(in: .dark))
        let size = CaptureSize(width: 1024, height: 768)
        let livePicture = try Capture(try NativeCapture.png(current, appearance: .dark, size: size))
        let mutedPNG = try NativeCapture.png(failed, appearance: .dark, size: size)
        Attachment.record(Attachment(mutedPNG, named: "s116-pools-31s-muted-dark.png"))
        let muted = try Capture(mutedPNG)
        let tiles = try livePicture.tiles(held)
        try #require(!tiles.isEmpty)
        #expect(try muted.tiles(held).isEmpty)
        // The muted picture names the failed pools at their section, so its tiles are found in it, not where the live ones are.
        let shown = try mutedTiles(muted, surface: surface)
        // Every place the live picture finds as a tile is still one; muted, a label covers less of its fill, so the small
        // tiles the live picture's labels hide from the search are found too, and none is found that the reading did not hold.
        #expect(shown.tiles.count >= tiles.count && shown.tiles.count <= count(now, .held), Comment(rawValue: "\(shown.tiles.count) of \(tiles.count), \(count(now, .held)) held"))
        #expect(Capture.steps(shown.fill, surface) > 40 && Capture.steps(shown.fill, held) > 40, Comment(rawValue: "\(shown.fill)"))
        for tile in shown.tiles {
            let colour = try muted.colour(tile.inside.x, tile.inside.y)
            #expect(Capture.steps(colour, surface) > 40 && Capture.steps(colour, held) > 40, Comment(rawValue: "\(tile.inside)"))
        }
    }

    @Test func aRepeatedFailureUpdatesOneMessageAndRecoveryClearsOnlyThatSource() async throws {
        let f = try await Fixtures.load()
        // The pools fail and keep failing: one message, at the pools, its age moving on.
        for seconds in [31, 38, 45] {
            let failing = SourceState.failing(overview(aged(whole(f), [SourceAge.pools], seconds: seconds)))
            #expect(failing.map(\.source) == [SourceAge.pools] && failing.first?.state.ageSeconds == seconds, Comment(rawValue: "\(seconds) s"))
        }
        // Both fail, then the pools are read again: only the pools' message goes, and the devices' stays as it was.
        let both = SourceState.failing(overview(aged(aged(whole(f), [SourceAge.pools], seconds: 40), [SourceAge.devices], seconds: 40)))
        let recovered = SourceState.failing(overview(aged(whole(f), [SourceAge.devices], seconds: 40)))
        #expect(both.map(\.source) == [SourceAge.pools, SourceAge.devices] && recovered.map(\.source) == [SourceAge.devices])
        #expect(recovered.first == both.last)
        #expect(ResourceRows.emphasis(try #require(overview(aged(whole(f), [SourceAge.devices], seconds: 40)).resources)) == 1)
        // Nothing failing, nothing named, and the header says Live with no count.
        let healthy = overview(whole(f))
        #expect(SourceState.failing(healthy).isEmpty && CardHeader(healthy).failing == 0 && CardHeader(healthy).spoken() == "Signalbox, Mac Studio, Live")
        // Every source unread at once is the whole: the header says Offline, in the attention role.
        let all = overview(aged(whole(f), Set(SourceAge.order), seconds: 61))
        #expect(CardHeader(all).connection == .offline && CardHeader(all).reportsProblem && CardHeader(all).connectionRole == .caution && CardHeader(all).words()[2] == "Offline")
    }

    // MARK: Colour lost by degrees (S-60)

    /// The held tiles of a picture whose pools are kept as last known, found in that picture itself: a muted picture can be
    /// laid out unlike the current one (S-116 names the failed source at its section, and its state words can wrap), so the
    /// current picture's tile positions say nothing about it. The muted held tiles share one fill, the commonest colour under
    /// the header that is not the surface; the tiles are the patches of it, top to bottom.
    private func mutedTiles(_ capture: Capture, surface: Palette.Value) throws -> (fill: Palette.Value, tiles: [Capture.Patch]) {
        let data = try #require(capture.bitmap.bitmapData)
        let samples = capture.bitmap.samplesPerPixel, rowBytes = capture.bitmap.bytesPerRow
        let bare = try capture.matcher(surface)
        var counts: [UInt32: (count: Int, x: Int, y: Int)] = [:]
        for y in Int(BoardHeader.contentTop)..<capture.height {
            for x in 0..<capture.width where !bare(x, y) {
                let pixel = data + y * rowBytes + x * samples
                let key = UInt32(pixel[0]) << 16 | UInt32(pixel[1]) << 8 | UInt32(pixel[2])
                counts[key, default: (0, x, y)].count += 1
            }
        }
        let commonest = try #require(counts.values.max { $0.count < $1.count })
        let fill = try capture.colour(commonest.x, commonest.y)
        return (fill, try capture.tiles(fill).sorted { ($0.top, $0.left) < ($1.top, $1.left) })
    }
    /// The snapshot with these sources this many seconds since their last good read, stale or unavailable as the contract has it.
    private func aged(_ snapshot: ServiceSnapshot, _ sources: Set<String>, seconds: Int) -> ServiceSnapshot {
        let state = seconds >= 60 ? SourceAge.unavailable : SourceAge.stale
        var shown = snapshot
        shown.freshness = snapshot.freshness?.map { sources.contains($0.source) ? age($0.source, state, state, seconds) : $0 }
        return shown
    }
    /// How saturated a pixel is: the spread of its channels over the largest, 0 for a grey.
    private func saturation(_ colour: Palette.Value) -> Double {
        let high = max(colour.red, colour.green, colour.blue), low = min(colour.red, colour.green, colour.blue)
        return high == 0 ? 0 : (high - low) / high
    }

    @Test func saturationIsWholeUntilStaleThenFallsToNoneAtUnavailable() async throws {
        let f = try await Fixtures.load()
        // The service's own ledger, on the injected clock: the pools read well once, at t0.
        var ledger = SourceLedger(generation: life)
        ledger.record(SourceAge.pools, failure: nil, receivedAt: t0)
        func shown(at seconds: UInt64) throws -> ResourceRowsContent {
            let snapshot = whole(f, freshness: ledger.ages(now: t0 + seconds * second)).presented
            return try #require(snapshot.resources?.resources)
        }
        for seconds: UInt64 in [0, 15, 29] { #expect(ResourceRows.saturation(try shown(at: seconds)) == 1, Comment(rawValue: "\(seconds) s")) }
        // From the stale age to the unavailable age every second takes some colour away, and none is left from 60 on.
        let ramp = try (30...60).map { ResourceRows.saturation(try shown(at: UInt64($0))) }
        #expect(ramp.first == 1 && zip(ramp, ramp.dropFirst()).allSatisfy { $0 > $1 } && ramp.last == 0)
        #expect(ResourceRows.saturation(try shown(at: 45)) == 0.5)
        for seconds: UInt64 in [60, 61, 90, 3_600] { #expect(ResourceRows.saturation(try shown(at: seconds)) == 0, Comment(rawValue: "\(seconds) s")) }
        // The same function of the age alone, with the freshness contract's own limits.
        #expect(SlotTile.saturation(ageSeconds: 29) == 1 && SlotTile.saturation(ageSeconds: 30) == 1 && SlotTile.saturation(ageSeconds: 60) == 0)
        #expect(FreshnessContract.staleAfterNanoseconds == 30 * second && FreshnessContract.unavailableAfterNanoseconds == 60 * second)
        // An age that cannot be told is not made up, so it takes no colour away; nor does any age of a source read now.
        #expect(SlotTile.saturation(ageSeconds: nil) == 1 && SlotTile.saturation(lastKnown: false, ageSeconds: 45) == 1)
        // The next good reading gives the colour back at once, not by degrees.
        ledger.record(SourceAge.pools, failure: nil, receivedAt: t0 + 50 * second)
        let recovered = try shown(at: 50), after = try shown(at: 51)
        #expect(ResourceRows.saturation(recovered) == 1 && ResourceRows.saturation(after) == 1)
        // The waits behind the pools come from the same report and fade with them; the devices go by their own age.
        let kept = aged(whole(f), [SourceAge.pools], seconds: 45).presented
        let keptWaits = try #require(kept.resources?.queues), keptDevices = try #require(kept.devices)
        #expect(QueuesView.waitSaturation(keptWaits) == 0.5 && PhysicalDeviceRows.saturation(keptDevices) == 1)
        #expect(QueuesView.waitSaturation(f.reading.queues) == 1 && PhysicalDeviceRows.saturation(f.devices) == 1 && ResourceRows.saturation(f.reading.resources) == 1)
        let devices = aged(whole(f), [SourceAge.devices], seconds: 54).presented
        let staleDevices = try #require(devices.devices), currentPools = try #require(devices.resources?.resources)
        #expect(PhysicalDeviceRows.saturation(staleDevices) == 0.2 && ResourceRows.saturation(currentPools) == 1)
    }

    @Test func aHeldTileGrowsGreyerWithItsSourcesAgeAndNeverBecomesTheSurface() async throws {
        let f = try await Fixtures.load()
        let held = try #require(Palette.held.value(in: .dark)), surface = try #require(Palette.surface.value(in: .dark))
        func capture(_ seconds: Int) throws -> Capture {
            let png = try NativeCapture.png(overview(aged(whole(f), [SourceAge.pools], seconds: seconds)), appearance: .dark)
            Attachment.record(Attachment(png, named: "s60-pools-\(seconds)s-dark.png"))
            return try Capture(png)
        }
        let at30 = try capture(30), at45 = try capture(45), at60 = try capture(60)
        // Read now, the pools are in full colour, so their held tiles are found by the held colour itself. Kept as last known
        // they are muted at once (S-116): from 30 seconds no tile is drawn in the held colour.
        let tiles = try Capture(try NativeCapture.png(overview(whole(f)), appearance: .dark)).tiles(held)
        try #require(!tiles.isEmpty)
        // Nothing moved between the three: only the colour changed.
        #expect(at45.width == at30.width && at45.height == at30.height && at60.width == at30.width && at60.height == at30.height)
        #expect(try at30.tiles(held).isEmpty && at45.tiles(held).isEmpty && at60.tiles(held).isEmpty)
        // Each kept picture's own tiles (S-116 lays it out unlike the current one): the same tiles in all three, at least every one
        // the live picture finds, compared one for one in order.
        let kept = try [at30, at45, at60].map { try mutedTiles($0, surface: surface).tiles }
        #expect(kept.allSatisfy { $0.count == kept[0].count && $0.count >= tiles.count }, Comment(rawValue: "\(kept.map(\.count)) of \(tiles.count)"))
        for index in kept.map(\.count).min().map({ 0..<$0 }) ?? 0..<0 {
            let (x, y) = kept[0][index].inside, (x45, y45) = kept[1][index].inside, (x60, y60) = kept[2][index].inside
            let full = try at30.colour(x, y), half = try at45.colour(x45, y45), none = try at60.colour(x60, y60)
            let note = Comment(rawValue: "tile at \(x),\(y)")
            #expect(saturation(half) < saturation(full) && saturation(half) > saturation(none), note)
            #expect(saturation(none) < 0.02, note)
            // The fill stays: a held tile at no colour is a grey patch, never the surface, so it never reads as free.
            for colour in [full, half, none] { #expect(Capture.steps(colour, surface) > 40, note) }
        }
    }

    @Test func theOverviewReplayDrawnLaterHasGreyerPoolsStillMarkedStale() async throws {
        // The demonstration through the launcher's own seam: the overview, dark, `--motion-elapsed` 30, 45 and 60.
        let f = try await Fixtures.load()
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let held = try #require(Palette.held.value(in: .dark)), surface = try #require(Palette.surface.value(in: .dark))
        let replay = ["--observe-snapshot", "/studio.json", "--pools-snapshot", "/pools.json", "--destination", "overview", "--appearance", "dark"]
        func capture(_ elapsed: String, format: [String] = []) throws -> Data {
            let out = directory.appendingPathComponent(elapsed + (format.isEmpty ? ".png" : ".json"))
            try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", out.path, "--motion-elapsed", elapsed] + format), service: .connected(whole(f)))
            return try Data(contentsOf: out)
        }
        let pictures = try ["30", "45", "60"].map { elapsed -> Capture in
            let png = try capture(elapsed)
            Attachment.record(Attachment(png, named: "s60-overview-elapsed-\(elapsed)-dark.png"))
            return try Capture(png)
        }
        // The current reading finds the held tiles; kept as last known, every later picture is muted from 30 seconds (S-116).
        let tiles = try Capture(try NativeCapture.png(overview(whole(f)), appearance: .dark)).tiles(held)
        try #require(!tiles.isEmpty)
        #expect(try pictures[0].tiles(held).isEmpty && pictures[1].tiles(held).isEmpty && pictures[2].tiles(held).isEmpty)
        // Each picture's own tiles, the same in all three and at least every one the live picture finds, compared one for one:
        // S-116 lays the kept pools out unlike the current.
        let kept = try pictures.map { try mutedTiles($0, surface: surface).tiles }
        #expect(kept.allSatisfy { $0.count == kept[0].count && $0.count >= tiles.count }, Comment(rawValue: "\(kept.map(\.count)) of \(tiles.count)"))
        for index in kept.map(\.count).min().map({ 0..<$0 }) ?? 0..<0 {
            let shades = try (0..<3).map { try pictures[$0].colour(kept[$0][index].inside.x, kept[$0][index].inside.y) }
            let note = Comment(rawValue: "\(kept[0][index].inside)")
            #expect(saturation(shades[0]) > saturation(shades[1]) && saturation(shades[1]) > saturation(shades[2]), note)
            #expect(shades.allSatisfy { Capture.steps($0, surface) > 40 }, note)
        }
        // Still marked stale, with their age, at each: the export says so as the picture does.
        for elapsed in [30, 45, 60] {
            let export = try #require(JSONSerialization.jsonObject(with: capture("\(elapsed)", format: ["--capture-format", "inspector-json"])) as? [String: Any])
            #expect(export["lastKnown"] as? Bool == true && export["ageSeconds"] as? Int == elapsed, Comment(rawValue: "\(elapsed)"))
        }
    }

    @Test func theStaleMarkAndAgeAreThereWhateverTheSaturation() async throws {
        let f = try await Fixtures.load()
        let stale = try #require(Palette.stale.value(in: .dark))
        for seconds in [30, 45, 60, 90] {
            let card = overview(aged(whole(f), [SourceAge.pools], seconds: seconds))
            let pools = try #require(card.resources)
            let state = try #require(SourceState.pools(pools))
            let note = Comment(rawValue: "\(seconds) s")
            #expect(state.kind == .lastKnown && state.ageSeconds == seconds && state.words() == "Last known, \(ResourceText.age(seconds)) ago" && state.role == .stale, note)
            #expect(state.symbol == ResourceRows.lastKnownSymbol && ResourceRows.statusLine(pools) == "Last read \(ResourceText.age(seconds)) ago. Nothing shown here is current.", note)
            // The mark is drawn outside what fades: the stale colour is still in the picture at no saturation.
            let capture = try Capture(try NativeCapture.png(card, appearance: .dark))
            #expect(try !capture.patches(stale).filter { $0.pixels >= 4 }.isEmpty, note)
        }
    }

    /// One section drawn by itself, dark, at a column's width and the height it asks for.
    private func section(_ view: some View) throws -> Data {
        let renderer = ImageRenderer(content: view.frame(width: 700).environment(\.colorScheme, .dark))
        renderer.scale = 1
        var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        try #require(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
        return try encoded.get()
    }
    /// How many pixels of a picture are coloured.
    private func coloured(_ png: Data) throws -> Int {
        let capture = try Capture(png)
        let pixel = try capture.sRGBReader()
        var count = 0
        for y in 0..<capture.height { for x in 0..<capture.width where saturation(try pixel(x, y)) > 0.3 { count += 1 } }
        return count
    }

    @Test func onlyTheSourceThatIsStaleLosesItsColour() async throws {
        let f = try await Fixtures.load()
        let held = try #require(Palette.held.value(in: .dark))
        let current = overview(whole(f)), pools = overview(aged(whole(f), [SourceAge.pools], seconds: 60))
        let devices = overview(aged(whole(f), [SourceAge.devices], seconds: 60)), devicesAt30 = overview(aged(whole(f), [SourceAge.devices], seconds: 30))
        func poolRows(_ card: CardContent) throws -> Data { try section(ResourceRows(content: try #require(card.resources))) }
        func deviceRows(_ card: CardContent) throws -> Data { try section(PhysicalDeviceRows(content: try #require(card.devices))) }
        // Grey pools beside current devices: the pools' held tiles are gone from the held colour, the devices are as they were.
        #expect(try !Capture(poolRows(current)).tiles(held).isEmpty && Capture(poolRows(pools)).tiles(held).isEmpty)
        #expect(try samePicture(deviceRows(pools), deviceRows(current)))
        // And the reverse: grey devices beside current pools, which keep every held tile.
        #expect(try samePicture(poolRows(devices), poolRows(current)))
        let full = try coloured(deviceRows(devicesAt30)), none = try coloured(deviceRows(devices))
        #expect(none < full, Comment(rawValue: "\(full) coloured at 30 s, \(none) at 60 s"))
        // On the card, too, a source read now keeps its held colour while the other is grey.
        let card = try Capture(try NativeCapture.png(devices, appearance: .dark)).tiles(held).count
        #expect(card == (try Capture(try NativeCapture.png(current, appearance: .dark)).tiles(held).count) && card > 0)
    }

    @Test func fadingAddsNoString() {
        for language in languages {
            for name in ["saturation", "fade", "fading", "pools.fade", "freshness.fade", "freshness.saturation"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: name, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + name))
            }
        }
    }
    // MARK: The review matrix (S-133)

    @Test func theStaleLostAndRecoveredReviewStatesAreWholeInBothAppearancesAndSayTheirOwnAges() async throws {
        // STUDIO-BOARD.md § Review: a stale source, a lost event, a reconnect and a skewed clock, each journal replayed to its board at
        // 1024 × 768, and the board kept as last known after its Studio stopped answering: whole in both appearances (`ReviewPicture`).
        // The journals' Studio has five merge queues, a row each, which run on below a 1024 × 768 board (about 875 points tall, B-43):
        // their sides are held here, and their foot only where it is drawn whole, in a board of the height they take.
        let board = CaptureSize(width: 1024, height: 768), tall = CaptureSize(width: 1024, height: 900)
        for name in ["stale", "dropped-event", "reconnect", "clock-skew"] {
            let card = CardContent.freshnessReplay(try replay(name)).showing(.overview)
            #expect(card.queues?.merge.count == 5, Comment(rawValue: name))
            for appearance in [CaptureAppearance.dark, .light] {
                let png = try NativeCapture.png(card, appearance: appearance, size: board)
                Attachment.record(Attachment(png, named: "s133-journal-\(name)-1024x768-\(appearance.rawValue).png"))
                let picture = try #require(ReviewPicture(png), Comment(rawValue: name))
                #expect(picture.faults(board, foot: false).isEmpty && picture.dark == (appearance == .dark),
                        Comment(rawValue: "\(name) \(appearance.rawValue) \(picture.faults(board)) \(picture.right),\(picture.bottom)"))
                let whole = try NativeCapture.png(card, appearance: appearance, size: tall)
                #expect(ReviewPicture.faults(whole, tall).isEmpty, Comment(rawValue: "\(name) \(appearance.rawValue) 1024x900 \(ReviewPicture.faults(whole, tall))"))
            }
        }
        // The stale journal names each source by its own age in every language, the number kept in each.
        let stale = try replay("stale")
        for language in languages {
            let labels = stale.report.sources.map { FreshnessStrip.label($0, language: language) }
            #expect(labels.count == 4 && labels[1].contains("40") && labels[2].contains("40") && labels[3].contains("65") && !labels[0].contains("40"),
                    Comment(rawValue: "\(language) \(labels)"))
        }
        // After the reconnect nothing is aged: every source reads current again, with no age beside it.
        let recovered = try replay("reconnect")
        #expect(recovered.report.sources.allSatisfy { FreshnessStrip.shownAge($0) == nil }, Comment(rawValue: "\(recovered.report.sources.map { FreshnessStrip.label($0) })"))
        // Disconnect: the Studio's last reading drawn 45 seconds after it stopped answering, through the launcher's own write.
        let f = try await Fixtures.load()
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        for appearance in [CaptureAppearance.dark, .light] {
            let out = directory.appendingPathComponent("lost-\(appearance.rawValue).png")
            try NativeCapture.write(PreviewOptions.parse(["--observe-snapshot", "/studio.json", "--pools-snapshot", "/pools.json", "--destination", "overview",
                                                          "--capture", out.path, "--capture-size", "1024x768", "--appearance", appearance.rawValue,
                                                          "--motion-elapsed", "45"]), service: .connected(whole(f)))
            let png = try Data(contentsOf: out)
            Attachment.record(Attachment(png, named: "s133-lost-45s-1024x768-\(appearance.rawValue).png"))
            #expect(ReviewPicture.faults(png, board).isEmpty, Comment(rawValue: "lost \(appearance.rawValue) \(ReviewPicture.faults(png, board))"))
        }
    }
}
