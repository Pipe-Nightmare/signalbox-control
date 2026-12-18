import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// S-85: a Mac viewer keeps the Studio reading through a lost connection. Every time here is an injected monotonic
// clock, and every reply comes from a scripted transport: no test sleeps, and nothing reads a real Studio. The two
// readings are the existing invented pools fixtures, published as the Studio would publish them.

private let second: UInt64 = 1_000_000_000
private let t0: UInt64 = 5_000 * second
private let languages = ["en", "es", "de", "fr", "ja"]
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private let studio = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0085-4000-8000-000000000001")!, name: "Recovery Studio")
private let trust = MonitorTestTrust(studio: studio, viewer: UUID(uuidString: "5A1D0C0E-0085-4000-8000-000000000002")!,
                                     credential: "test-credential-0085-not-a-secret")
private let lifeA = UUID(uuidString: "5A1D0C0E-0085-4000-8000-0000000000A1")!
private let lifeB = UUID(uuidString: "5A1D0C0E-0085-4000-8000-0000000000B2")!

private func pools(_ name: String) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name))),
                        failure: nil, ageSeconds: nil)
}
/// One reading as the Studio publishes it: three free places and one held (`pools-sim-waiting.json`), or one held
/// (`pools-one-slot.json`).
private func reading(_ fixture: String, life: UUID, revision: UInt64) throws -> MonitorSnapshot {
    MonitorPublisher.snapshot(PublishedReading(generation: life, revision: revision, resources: try pools(fixture)), studio: studio)
}

private final class StepClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock()
    private var now = t0
    func nowNanoseconds() -> UInt64 { lock.withLock { now } }
    func advance(seconds: UInt64) { lock.withLock { now += seconds * second } }
}
/// Answers each exchange with the next scripted reply, a reply's bytes or a transport error, and counts them.
private final class Scripted: MonitorTransport, @unchecked Sendable {
    enum Step { case reply(Data), fail }
    private let lock = NSLock()
    private var steps: [Step]
    private var count = 0
    init(_ steps: [Step] = []) { self.steps = steps }
    var calls: Int { lock.withLock { count } }
    func then(_ more: Step...) { lock.withLock { steps += more } }
    func exchange(_ request: Data) async throws -> Data {
        let step = lock.withLock { () -> Step in count += 1; return steps.isEmpty ? .fail : steps.removeFirst() }
        switch step {
        case .reply(let data): return data
        case .fail: throw MonitorTransportError.unreachable
        }
    }
}
private func reply(_ snapshot: MonitorSnapshot) throws -> Scripted.Step { .reply(try JSONEncoder().encode(MonitorReply(snapshot))) }
private func reply(_ refusal: MonitorRefusal) throws -> Scripted.Step { .reply(try JSONEncoder().encode(MonitorReply(refusal))) }

extension MonitorRecovery {
    /// The next read's ticket, failing the test if retry had stopped.
    mutating func ticket() throws -> UInt64 {
        let ticket = begin()
        return try #require(ticket)
    }
}

@MainActor struct MonitorRecoveryTests {

    // MARK: Last known

    @Test func lossBeforeAFirstReadingIsUnavailableAndLossAfterOneMarksItLastKnownWithItsAge() async throws {
        let first = try reading("pools-sim-waiting.json", life: lifeA, revision: 3)
        let clock = StepClock()
        let transport = Scripted([.fail, try reply(first), .fail])
        let model = MonitorModel(client: MonitorClient(trust: trust, transport: transport), clock: clock)

        // Nothing has ever been read: the window says unavailable and draws no slot at all, free or otherwise.
        await model.refresh()
        #expect(model.connection == .unavailable(.unreachable) && model.content.slotsUnknown && !model.content.retryStopped)
        #expect(model.content.stateKey == "monitor.state.unreachable" && model.content.poolState == nil)

        clock.advance(seconds: 4)
        await model.refresh()
        #expect(model.connection == .connected(first) && model.content.poolState == "current")
        let current = model.content
        #expect(current.tiles.map(\.state).filter { $0 == .free }.count == 3)

        // The connection drops. The reading stays, marked last known, aged from its own receipt, and nothing in it is free.
        clock.advance(seconds: 6)
        await model.refresh()
        clock.advance(seconds: 24)
        let shown = model.recovery.connection(at: clock.nowNanoseconds())
        guard case .lastKnown(let kept, .unreachable) = shown else { Issue.record("not last known: \(shown)"); return }
        #expect(kept.generation == lifeA && kept.revision == 3 && kept.numbered?.slots == first.numbered?.slots)
        let lastKnown = MonitorContent(shown, studio: studio)
        #expect(lastKnown.stateKey == "monitor.state.lastKnown" && !lastKnown.connected && !lastKnown.retryStopped)
        #expect(lastKnown.studioName == current.studioName && lastKnown.studioID == current.studioID)
        #expect(lastKnown.poolState == "lastKnown" && lastKnown.poolAgeSeconds == 30)
        #expect(lastKnown.tiles.map(\.id) == current.tiles.map(\.id) && !lastKnown.tiles.contains { $0.state == .free })
        #expect(lastKnown.tiles.filter { $0.state == .held }.map(\.title) == current.tiles.filter { $0.state == .held }.map(\.title))

        // The age is the source's own: a pool the Studio already sent as last known carries its age forward, and a pool it
        // could not read stays unknown with no age to give.
        func pool(_ state: String, _ age: Int?) -> MonitorSnapshot {
            MonitorSnapshot(version: MonitorWire.version, studio: studio, generation: lifeA, revision: 1,
                            numbered: MonitorPool(id: "numbered", state: state, ageSeconds: age, capacity: 1,
                                                  slots: [MonitorSlot(id: "slot-1", state: "free", label: nil, ageSeconds: nil)], truncated: false))
        }
        #expect(pool("lastKnown", 7).lastKnown(after: 30).numbered?.ageSeconds == 37)
        #expect(pool("current", nil).lastKnown(after: 12).numbered.map { [$0.state, String($0.ageSeconds ?? -1)] } == ["lastKnown", "12"])
        #expect(pool("unknown", nil).lastKnown(after: 30) == pool("unknown", nil))
        let none = MonitorSnapshot(version: MonitorWire.version, studio: studio, generation: lifeA, revision: 1, numbered: nil)
        #expect(none.lastKnown(after: 30) == none && MonitorContent(.lastKnown(none, .unreachable), studio: studio).slotsUnknown)
        // A clock that reads earlier than the receipt never makes a negative age.
        var early = MonitorRecovery()
        let ticket1 = try early.ticket()
        early.receive(.connected(pool("current", nil)), ticket: ticket1, at: t0)
        let ticket2 = try early.ticket()
        early.receive(.unavailable(.unreachable), ticket: ticket2, at: t0)
        #expect(MonitorContent(early.connection(at: t0 - second), studio: studio).poolAgeSeconds == 0)
    }

    // MARK: Backoff, reconnect and late replies

    @Test func aTemporaryFailureBacksOffAndReconnectWithANewGenerationReplacesTheReadingAndDropsALateReply() async throws {
        var recovery = MonitorRecovery()
        #expect(recovery.nextWait == .seconds(2) && recovery.connection(at: t0) == .connecting)
        // Each temporary failure doubles the wait, up to thirty seconds; an unreadable reply is temporary too.
        var waits: [Duration?] = []
        for failure in [MonitorFailure.unreachable, .unreachable, .unreadable, .unreachable, .unreachable] {
            let ticket3 = try recovery.ticket()
            #expect(recovery.receive(.unavailable(failure), ticket: ticket3, at: t0) == .failed)
            waits.append(recovery.nextWait)
        }
        #expect(waits == [.seconds(4), .seconds(8), .seconds(16), .seconds(30), .seconds(30)] && recovery.failures == 5)
        let first = try reading("pools-sim-waiting.json", life: lifeA, revision: 3)
        let ticket4 = try recovery.ticket()
        #expect(recovery.receive(.connected(first), ticket: ticket4, at: t0) == .applied)
        #expect(recovery.nextWait == .seconds(2) && recovery.failures == 0 && recovery.connection(at: t0 + second) == .connected(first))

        // Lost again; two reads go out before either comes back.
        let ticket5 = try recovery.ticket()
        #expect(recovery.receive(.unavailable(.unreachable), ticket: ticket5, at: t0 + 2 * second) == .failed)
        let ticket6 = try recovery.ticket()
        let ticket7 = try recovery.ticket()
        let older = ticket6, newer = ticket7
        // The Studio came back as a new service life whose revisions count from the start again. Its whole snapshot
        // replaces the reading, whole, although its revision is lower.
        let restarted = try reading("pools-one-slot.json", life: lifeB, revision: 1)
        #expect(recovery.receive(.connected(restarted), ticket: newer, at: t0 + 9 * second) == .applied)
        #expect(recovery.connection(at: t0 + 9 * second) == .connected(restarted) && recovery.nextWait == .seconds(2))
        // The earlier read's reply arrives late, from the old life with a higher revision: it is dropped.
        let late = try reading("pools-sim-waiting.json", life: lifeA, revision: 9)
        #expect(recovery.receive(.connected(late), ticket: older, at: t0 + 10 * second) == .ignored("late"))
        #expect(recovery.receive(.unavailable(.unreachable), ticket: older, at: t0 + 10 * second) == .ignored("late"))
        #expect(recovery.receive(.connected(late), ticket: newer + 5, at: t0 + 10 * second) == .ignored("late"))
        // A later read that still reaches the old life is not heard either, and the new life never goes backwards.
        let ticket8 = try recovery.ticket()
        #expect(recovery.receive(.connected(late), ticket: ticket8, at: t0 + 11 * second) == .ignored("retiredGeneration"))
        let newerB = try reading("pools-one-slot.json", life: lifeB, revision: 4)
        let ticket9 = try recovery.ticket()
        #expect(recovery.receive(.connected(newerB), ticket: ticket9, at: t0 + 12 * second) == .applied)
        let ticket10 = try recovery.ticket()
        #expect(recovery.receive(.connected(restarted), ticket: ticket10, at: t0 + 13 * second) == .ignored("outOfOrder"))
        #expect(recovery.held == newerB && recovery.heldAt == t0 + 12 * second)
        let ticket11 = try recovery.ticket()
        #expect(recovery.receive(.connecting, ticket: ticket11, at: t0) == .ignored("noReply"))

        // The window's session does the same through its transport, and waits as recovery says.
        let clock = StepClock()
        let transport = Scripted([try reply(first), .fail, .fail, try reply(restarted)])
        let model = MonitorModel(client: MonitorClient(trust: trust, transport: transport), clock: clock)
        #expect(await model.refresh() == .seconds(2))
        #expect(await model.refresh() == .seconds(4))
        clock.advance(seconds: 4)
        #expect(await model.refresh() == .seconds(8))
        #expect(model.content.stateKey == "monitor.state.lastKnown" && model.content.poolAgeSeconds == 4)
        clock.advance(seconds: 8)
        #expect(await model.refresh() == .seconds(2))
        let reconnected = model.content
        #expect(model.connection == .connected(restarted) && reconnected.connected && reconnected.poolState == "current")
        #expect(reconnected.tiles.map(\.id) == MonitorContent(.connected(restarted), studio: studio).tiles.map(\.id) && reconnected.tiles.count == 1)
        #expect(transport.calls == 4)
    }

    // MARK: Failures retrying cannot mend

    @Test func aRefusalProtocolMismatchOrIdentityChangeStopsRetriesAndHidesTheReadingUntilTrustedAgain() async throws {
        let first = try reading("pools-sim-waiting.json", life: lifeA, revision: 3)
        let otherStudio = MonitorPublisher.snapshot(PublishedReading(generation: lifeB, revision: 1, resources: try pools("pools-one-slot.json")),
                                                    studio: MonitorStudio(id: UUID(), name: "Recovery Studio"))
        var mismatch = try JSONSerialization.jsonObject(with: JSONEncoder().encode(MonitorReply(first))) as! [String: Any]
        mismatch["version"] = MonitorWire.version + 1
        let cases: [(Scripted.Step, MonitorFailure)] = [
            (try reply(.unauthorized), .refused), (.reply(try JSONSerialization.data(withJSONObject: mismatch)), .incompatible),
            (try reply(.unsupportedVersion), .incompatible), (try reply(otherStudio), .wrongStudio), (try reply(.wrongStudio), .wrongStudio)]
        for (step, failure) in cases {
            let clock = StepClock()
            let transport = Scripted([try reply(first), step])
            let model = MonitorModel(client: MonitorClient(trust: trust, transport: transport), clock: clock)
            #expect(await model.refresh() == .seconds(2))
            clock.advance(seconds: 2)
            // The failure stops retrying, and the reading held before it is gone: unavailable, slots unknown, said so.
            #expect(await model.refresh() == nil, "\(failure)")
            #expect(model.connection == .unavailable(failure) && model.content.slotsUnknown && model.content.retryStopped, "\(failure)")
            #expect(model.recovery.held == nil && model.recovery.stopped && model.content.stateKey == failure.key)
            // Nothing more is read, however often the session refreshes or however long it waits.
            transport.then(try reply(first))
            clock.advance(seconds: 3_600)
            let again = await model.refresh(), andAgain = await model.refresh()
            #expect(again == nil && andAgain == nil && transport.calls == 2, "\(failure)")
            #expect(model.connection == .unavailable(failure))
            // Trusting the Studio again is a new session, which reads afresh.
            let retrusted = MonitorModel(client: MonitorClient(trust: trust, transport: transport), clock: clock)
            #expect(await retrusted.refresh() == .seconds(2) && retrusted.connection == .connected(first) && transport.calls == 3)
        }
        #expect(MonitorFailure.allCases.filter(\.stopsRetry) == [.refused, .wrongStudio, .incompatible])

        // Once stopped, a reply still in flight is not taken and nothing is shown from before.
        var recovery = MonitorRecovery()
        let ticket12 = try recovery.ticket()
        recovery.receive(.connected(first), ticket: ticket12, at: t0)
        let ticket13 = try recovery.ticket()
        let inFlight = ticket13
        let ticket14 = try recovery.ticket()
        #expect(recovery.receive(.unavailable(.refused), ticket: ticket14, at: t0) == .stopped)
        #expect(recovery.receive(.connected(first), ticket: inFlight, at: t0) == .ignored("stopped") && recovery.begin() == nil)
        #expect(recovery.connection(at: t0) == .unavailable(.refused) && recovery.nextWait == nil)

        // The loop ends once retry stops.
        let transport = Scripted([try reply(.unauthorized)])
        let model = MonitorModel(client: MonitorClient(trust: trust, transport: transport), clock: StepClock())
        model.start()
        for _ in 0..<200 where model.connection == .connecting { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.connection == .unavailable(.refused))
        try await Task.sleep(for: .milliseconds(50))
        #expect(transport.calls == 1)
        model.stop()
    }

    // MARK: Route and words

    @Test func remoteRecoveryNeverReadsALocalServiceAndItsStatesAreInEveryLanguage() async throws {
        // Recovery holds no endpoint of its own: the session's client and its one transport are everything it reads.
        let transport = Scripted()
        let model = MonitorModel(client: MonitorClient(trust: trust, transport: transport), clock: StepClock())
        let held = (Mirror(reflecting: model).children.map { "\(type(of: $0.value))" } + Mirror(reflecting: model.client).children.map { "\(type(of: $0.value))" })
        #expect(!held.contains { $0.contains("ServiceConnection") || $0.contains("Endpoint") || $0.contains("XPC") || $0.contains("Observation") }, "\(held)")
        for _ in 0..<5 { await model.refresh() }
        #expect(transport.calls == 5 && model.connection == .unavailable(.unreachable) && model.content.slotsUnknown)

        // The frames route is the remote mode's own, and is never taken beside a single capture or a local option.
        let frames = try ControlLaunch.parse(["--monitor-remote", "/t.json", "--monitor-port", "7", "--capture-frames", "4", "--appearance", "light"])
        #expect(frames == .remote(MonitorRemote(trust: URL(fileURLWithPath: "/t.json"), port: 7, capture: nil, appearance: .light, frames: 4)))
        for args in [["--monitor-remote", "/t.json", "--monitor-port", "7", "--capture-frames", "0"],
                     ["--monitor-remote", "/t.json", "--monitor-port", "7", "--capture-frames", "9"],
                     ["--monitor-remote", "/t.json", "--monitor-port", "7", "--capture-frames", "two"],
                     ["--monitor-remote", "/t.json", "--monitor-port", "7", "--capture-frames", "2", "--capture", "/o.png"],
                     ["--monitor-remote", "/t.json", "--monitor-port", "7", "--capture-frames", "2", "--service", "live"]] {
            #expect(throws: (any Error).self) { try ControlLaunch.parse(args) }
        }

        // One recovering session drawn as frames: current, last known, reconnected, then a refusal with nothing retained.
        let first = try reading("pools-sim-waiting.json", life: lifeA, revision: 3)
        let restarted = try reading("pools-sim-waiting.json", life: lifeB, revision: 1)
        let clock = StepClock()
        let scripted = Scripted([try reply(first), .fail, try reply(restarted), try reply(.unauthorized)])
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sbx-s85-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var names = ["current", "lastKnown", "reconnected", "refused", "stopped"]
        var words: [[String: Any]] = []
        let drawn = try MonitorCapture.frames(MonitorClient(trust: trust, transport: scripted), count: 5, clock: clock,
                                              lines: { clock.advance(seconds: 5); return names.isEmpty ? nil : names.removeFirst() },
                                              picture: { root.appendingPathComponent("\($0).png") },
                                              words: { words.append(try #require(JSONSerialization.jsonObject(with: $0) as? [String: Any])) })
        #expect(drawn == 5 && scripted.calls == 4)
        #expect(words.map { $0["frame"] as? String } == ["current", "lastKnown", "reconnected", "refused", "stopped"])
        #expect(words.map { $0["studio"] as? String } == Array(repeating: "Recovery Studio", count: 5))
        #expect(words.map { $0["pool"] as? String } == ["current", "lastKnown", "current", nil, nil])
        #expect(words.map { $0["poolAgeSeconds"] as? Int } == [nil, 5, nil, nil, nil])
        #expect(words.map { $0["retrying"] as? Bool } == [true, true, true, false, false])
        #expect(words.map { $0["slotsUnknown"] as? Bool } == [false, false, false, true, true])
        let pictures = try (0..<5).map { try Data(contentsOf: root.appendingPathComponent("\($0).png")) }
        #expect(pictures.allSatisfy { $0.count > 10_000 } && pictures[0] != pictures[1])
        // Lines that run out end the frames early, which the launch reports as a failure.
        #expect(try MonitorCapture.frames(MonitorClient(trust: trust, transport: Scripted()), count: 3, clock: clock, lines: { nil },
                                          picture: { root.appendingPathComponent("x\($0).png") }, words: { _ in }) == 0)
        // A single capture's words are as they were: no frame fields.
        let single = try #require(JSONSerialization.jsonObject(with: MonitorCapture.summary(MonitorContent(.connected(first), studio: studio))) as? [String: Any])
        #expect(single["frame"] == nil && single["retrying"] == nil && single["poolAgeSeconds"] == nil)

        // Every new word is in all five languages, and each state draws and speaks in each.
        let lastKnown = MonitorContent(.lastKnown(first.lastKnown(after: 90), .unreachable), studio: studio)
        let stopped = MonitorContent(.unavailable(.refused), studio: studio)
        for language in languages {
            for key in ["monitor.state.lastKnown", "monitor.retry.stopped"] {
                let text = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(text != "MISSING" && text != key, "\(language) \(key)")
            }
            #expect(PreviewStrings.text(lastKnown.stateKey, language: language) != PreviewStrings.text("monitor.state.connected", language: language))
            let content = MonitorContent(.lastKnown(first.lastKnown(after: 90), .unreachable), studio: studio, language: language)
            #expect(content.tiles.count == 4 && content.tiles.allSatisfy { !$0.spoken.isEmpty && $0.state != .free }, "\(language)")
            let shownLastKnown = try MonitorCapture.png(lastKnown, language: language)
            let shownStopped = try MonitorCapture.png(stopped, language: language)
            let shownCurrent = try MonitorCapture.png(MonitorContent(.connected(first), studio: studio), language: language)
            #expect(shownLastKnown.count > 10_000 && shownLastKnown != shownCurrent && shownStopped != shownLastKnown, "\(language)")
        }
    }

    /// The client frames its exchange itself so the iPad need not compile the Worker link (S-89); it must stay the
    /// listener's framing byte for byte.
    @Test func theClientFramesExactlyAsTheListenerDoes() {
        for size in [0, 1, 255, 256, 65_537] {
            let payload = Data((0..<size).map { UInt8($0 & 255) })
            let framed = MonitorFrame.framed(payload)
            #expect(framed == LinkWire.framed(payload))
            #expect(MonitorFrame.count(header: framed.prefix(4)) == LinkWire.count(header: framed.prefix(4)))
            #expect(MonitorFrame.count(header: framed.prefix(4)) == size)
        }
    }
}

// S-128: the remote board through a lost connection, a refusal and a change of Studio.
extension MonitorRecoveryTests {
    @Test func disconnectKeepsOnlyAMarkedLastKnownBoardAndRefusalOrAnotherStudioClearsIt() async throws {
        let first = try reading("pools-full.json", life: lifeA, revision: 5)
        let live = MonitorContent(.connected(first), studio: studio)
        #expect(MacMonitorView.header(live).connection == .live && MacMonitorView.header(live).studioName() == "Recovery Studio")
        #expect(live.resources?.lastKnown == false && live.otherPools == .complete)

        // Lost: the whole board is kept, last known with its age, and nothing in it is free, waiting or current.
        let aged = first.lastKnown(after: 90)
        #expect(aged.pools?.rows.allSatisfy { $0.state == "lastKnown" && $0.ageSeconds == 90 && $0.waiting == nil } == true)
        let kept = MonitorContent(.lastKnown(aged, .unreachable), studio: studio)
        let board = try #require(kept.resources)
        #expect(board.lastKnown && board.ageSeconds == 90 && board.state != "observed" && board.pools.count == live.resources?.pools.count)
        #expect(board.pools.allSatisfy { pool in pool.free == nil && pool.waiting == nil && !ResourceRowsContent.places(pool).contains { $0.state == .free } })
        #expect(ResourceRows.headline(board).lastKnown != nil && SourceState.pools(board)?.kind == .lastKnown)
        #expect(ResourceMeters(board).rows.allSatisfy { $0.counted } && MenuBarMeter.segments(board) == [.unknown])
        let header = MacMonitorView.header(kept)
        #expect(header.connection == .offline && header.reportsProblem)
        #expect(!CompactMeter.Reading(CardContent.viewer(kept), header: header).current)

        // A place selected on the board survives a new reading of it; a refusal or another Studio leaves nothing to select.
        let selection = try #require(SlotSelection.select("numbered:slot-1", in: CardContent.viewer(live).resources))
        #expect(MacMonitorWindow.kept(selection, after: kept)?.key == "numbered:slot-1")
        let refused = MonitorContent(.unavailable(.refused), studio: studio)
        #expect(refused.resources == nil && refused.links.isEmpty && MacMonitorWindow.kept(selection, after: refused) == nil)
        #expect(MacMonitorView.header(refused).connection == .setup)
        #expect(CardContent.viewer(refused).resources?.headline.state == .unknown)
        #expect(MenuBarMeter.segments(.unavailable(.refused), studio: studio) == [.unknown])
        let another = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0085-4000-8000-0000000000C3")!, name: "Another Studio")
        let elsewhere = MonitorContent(.connected(first), studio: another)
        #expect(elsewhere.resources == nil && MacMonitorWindow.kept(selection, after: elsewhere) == nil)
        #expect(MenuBarMeter.segments(.connected(first), studio: another) == [.unknown])

        // One session: the window starting it again leaves the one loop running.
        let model = MonitorModel(client: MonitorClient(trust: trust, transport: Scripted([try reply(first)])), clock: StepClock(),
                                 pause: { _ in try? await Task.sleep(for: .seconds(60)) })
        model.start(); model.start()
        #expect(model.started == 1 && model.isReading)
        model.stop()
    }
}

// S-129: the Studio's activity on the viewer. Each snapshot's history replaces the last whole, as its reading does; a kept reading
// moves it back by the time since, which is unknown; a refusal or another Studio leaves no chart.
private let hourMs = 3_600_000
/// One reading of `pools-one-slot.json` with its numbered place's day as these spans, in milliseconds before the snapshot.
private func reading(life: UUID, revision: UInt64, spans: [(String, Int, Int)]) throws -> MonitorSnapshot {
    let resources = try pools("pools-one-slot.json")
    let pool = try #require(resources.pools.first { $0.poolClass == "numbered" }).id
    let history = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: 86_400, places: [
        HoldHistory.Export.Place(pool: pool, poolClass: "numbered", place: 1, slot: "slot-1", from: -86_400, spans: spans.map {
            HoldHistory.Export.Span(state: $0.0, holder: $0.0 == "held" ? "verify app" : nil, processID: $0.0 == "held" ? 4101 : nil,
                                    from: Double($0.1) / 1000, to: Double($0.2) / 1000)
        })])
    return MonitorPublisher.snapshot(PublishedReading(generation: life, revision: revision, resources: resources, history: history), studio: studio)
}

extension MonitorRecoveryTests {
    @Test func reconnectReplacesTheHistoryWholeAKeptReadingAgesItAndRefusalOrAnotherStudioClearsTheChart() async throws {
        // Life A: held for the last two hours. The viewer's chart reads it: the hour is wholly covered and at capacity.
        let first = try reading(life: lifeA, revision: 3, spans: [("held", -2 * hourMs, 0)])
        let clock = StepClock()
        let transport = Scripted([try reply(first), .fail])
        let model = MonitorModel(client: MonitorClient(trust: trust, transport: transport), clock: clock)
        await model.refresh()
        let live = try #require(model.content.history)
        #expect(live.summary(seconds: 3_600) == HoldHistory.Export.Summary(places: 1, windowMilliseconds: hourMs, coveredMilliseconds: hourMs,
                                                                           fullMilliseconds: hourMs, peak: 1, idleSlotMilliseconds: 0,
                                                                           occupiedSlotMilliseconds: hourMs))
        #expect(CardContent.viewer(model.content).history == live && ActivityChart.shows(live, pool: model.content.resources?.headlinePool))

        // Lost for ten minutes: the same day, ten minutes earlier, and the ten minutes since unknown, never held or idle.
        clock.advance(seconds: 600)
        await model.refresh()
        #expect(model.content.stateKey == "monitor.state.lastKnown")
        let kept = try #require(model.content.history)
        let keptHour = try #require(kept.activity(seconds: 3_600))
        #expect(keptHour.summary.coveredMilliseconds == hourMs - 600_000 && keptHour.summary.fullMilliseconds == hourMs - 600_000)
        #expect(keptHour.steps == [HoldHistory.Export.Step(from: -hourMs, to: -600_000, occupied: 1)])
        #expect(ActivityChart(kept, range: .one).reading(at: -60_000, now: Date(timeIntervalSince1970: 1_800_000_000),
                                                         timeZone: TimeZone(identifier: "UTC")!).hasSuffix("Not observed"))

        // The Studio came back as a new life, idle for the last hour: its history replaces the old whole, nothing of life A in it.
        let restarted = try reading(life: lifeB, revision: 1, spans: [("idle", -hourMs, 0)])
        transport.then(try reply(restarted))
        clock.advance(seconds: 8)
        await model.refresh()
        #expect(model.connection == .connected(restarted))
        let replaced = try #require(model.content.history)
        #expect(replaced == MonitorContent(.connected(restarted), studio: studio).history)
        #expect(replaced.places.flatMap(\.spans).map(\.state) == ["idle"])
        #expect(replaced.summary(seconds: 7_200)?.coveredMilliseconds == hourMs && replaced.summary(seconds: 7_200)?.peak == 0)

        // A refusal hides the reading and with it the chart; so does a reply from another Studio.
        transport.then(try reply(.unauthorized))
        clock.advance(seconds: 2)
        await model.refresh()
        #expect(model.connection == .unavailable(.refused) && model.content.history == nil)
        let refusedCard = CardContent.viewer(model.content)
        #expect(refusedCard.history == nil && !ActivityChart.shows(refusedCard.history, pool: refusedCard.resources?.headlinePool))
        let another = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0085-4000-8000-0000000000C3")!, name: "Another Studio")
        #expect(MonitorContent(.connected(restarted), studio: another).history == nil)
        #expect(MonitorContent(.connecting, studio: studio).history == nil)
    }
}

// S-130: the Studio's machines on the viewer through a lost connection, a refusal and a change of Studio. A kept reading keeps every
// row, each marked last known and aged from its own age, and draws no current work; a refusal or another Studio draws no row at all.
/// One reading of the full pools with the blocked devices and the synthetic link of S-124's two Workers.
private func machinesReading(life: UUID, revision: UInt64) throws -> MonitorSnapshot {
    func data(_ name: String) throws -> Data { try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name)) }
    var reading = PublishedReading(generation: life, revision: revision, resources: try pools("pools-full.json"))
    reading.devices = PhysicalDeviceContent(try DeviceReport.decode(try data("devices-blocked.json")), failure: nil, ageSeconds: nil)
    reading.link = try JSONDecoder.pairing.decode(LinkSnapshot.self, from: try data("link-tracks.json"))
    return MonitorPublisher.snapshot(reading, studio: studio)
}

extension MonitorRecoveryTests {
    @Test func aDroppedLinkKeepsEveryMachineMarkedLastKnownWithItsOwnAgeAndRefusalOrAnotherStudioDiscardsThem() async throws {
        let first = try machinesReading(life: lifeA, revision: 2)
        let clock = StepClock(), transport = Scripted([try reply(first), .fail])
        let model = MonitorModel(client: MonitorClient(trust: trust, transport: transport), clock: clock)
        await model.refresh()
        guard case .tracks(let studioTrack, let workers, _) = MonitorMachinesSection.shown(model.content) else { Issue.record("no machines"); return }
        #expect(workers.compactMap(\.current).map(\.project) == ["moon-cola"] && studioTrack.branch?.devices.lastKnown == false)
        let liveRows = MachineRows(studioTrack)

        // Lost for 90 s: every row is still drawn, under the same host, and none is live. The devices are last known 90 s old; the
        // tablet's claim is 630 s old, its own 540 and the 90 since; each Worker is stale with what it last said, its own report age
        // grown by the same 90, and the busy Worker's share is no current work.
        clock.advance(seconds: 90)
        await model.refresh()
        #expect(model.content.stateKey == "monitor.state.lastKnown")
        guard case .tracks(let kept, let keptWorkers, _) = MonitorMachinesSection.shown(model.content) else { Issue.record("rows dropped"); return }
        let devices = try #require(kept.branch?.devices)
        #expect(devices.lastKnown && devices.state != "observed" && devices.ageSeconds == 90)
        #expect(devices.devices.count == 4 && devices.devices.allSatisfy { $0.connection == "unknown" && $0.readiness == "unknown" && $0.lease != "available" })
        #expect(devices.devices.first?.holder?.ageSeconds == 630 && devices.devices.first?.holder?.label == "verify-app.sh orchard-ios --device bench-ipad")
        #expect(MachineRows(kept).devices.map(\.name) == liveRows.devices.map(\.name))
        #expect(keptWorkers.map { $0.worker?.state } == ["stale", "stale"] && keptWorkers.map { $0.worker?.lastKnownState } == ["busy", "ready"])
        #expect(keptWorkers.map { $0.worker?.ageSeconds } == [94, 96] && keptWorkers.allSatisfy { $0.current == nil && $0.worker?.link == nil })
        #expect(keptWorkers.first?.assignment?.ageSeconds == 402)
        // The kept board as the viewer draws it, for the receipt: the same rows, each last known.
        for appearance in CaptureAppearance.allCases {
            let picture = try MonitorCapture.png(model.content, appearance: appearance, size: CaptureSize(width: 1024, height: 768))
            Attachment.record(Attachment(picture, named: "s130-board-lastknown-1024x768-\(appearance.rawValue).png"))
        }
        let spoken = MonitorMachinesSection.spoken(model.content)
        #expect(spoken.count == 7 && spoken != MonitorMachinesSection.spoken(MonitorContent(.connected(first), studio: studio)))

        // Refused: the reading goes, and every machine with it; with no reading the section is not read (S-135, B-42), never the older
        // Studio's line, and the board draws it nowhere: one reason and Viewer setup stand in place of every panel.
        transport.then(try reply(.unauthorized))
        clock.advance(seconds: 2)
        await model.refresh()
        #expect(model.content.machines == nil && MonitorMachinesSection.shown(model.content) == .note(MonitorHostBlock.machinesUnreadKey))
        #expect(model.content.stopped == .refused)
        // Another Studio's reading draws none of its machines; nor does a reading not yet made.
        let another = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0085-4000-8000-0000000000C3")!, name: "Another Studio")
        #expect(MonitorContent(.connected(first), studio: another).machines == nil)
        #expect(MonitorContent(.connecting, studio: studio).machines == nil)
        // A Studio from before S-130 is read with its honest line, never an empty track.
        var older = first; older.machines = nil
        #expect(MonitorMachinesSection.shown(MonitorContent(.connected(older), studio: studio)) == .note(MonitorHostBlock.machinesKey))
        #expect(MonitorMachinesSection.spoken(MonitorContent(.connected(older), studio: studio)) == ["Not sent to viewers yet: shown on the Studio"])
    }

    @Test func theMachinesLinesReadInFiveLanguages() throws {
        for language in languages {
            let bundle = PreviewStrings.bundle(language)
            for key in [MonitorHostBlock.machinesWithheldKey, MonitorHostBlock.machinesPartialKey] {
                let value = bundle.localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key, Comment(rawValue: language + " " + key))
            }
        }
    }
}

// S-135: a failure retrying cannot mend, after one authorized reading, leaves the remote board one reason and Viewer setup, on the board,
// in Compact, with a job open and in the menu; a temporary loss keeps the board, and only an authorized reading that came without
// machines says the Studio does not send them (B-42).

/// True when every pixel from row `top` (in points, at the capture's one pixel a point) to the foot is the colour of the picture's
/// last pixel: nothing is drawn there.
private func blank(_ png: Data, from top: Int) throws -> Bool {
    let picture = try #require(NSBitmapImageRep(data: png))
    let wide = picture.pixelsWide, high = picture.pixelsHigh, step = picture.samplesPerPixel, row = picture.bytesPerRow
    try #require(picture.bitsPerSample == 8 && !picture.isPlanar && top < high)
    let bytes = try #require(picture.bitmapData)
    let last = (high - 1) * row + (wide - 1) * step
    for y in top..<high {
        for x in 0..<wide {
            let at = y * row + x * step
            if (0..<min(3, step)).contains(where: { abs(Int(bytes[at + $0]) - Int(bytes[last + $0])) > 2 }) { return false }
        }
    }
    return true
}
/// The last column with ink, against the picture's last pixel: a header cut at the window's edge has ink in its last columns.
private func rightmostInk(_ png: Data) throws -> Int {
    let picture = try #require(NSBitmapImageRep(data: png))
    let wide = picture.pixelsWide, high = picture.pixelsHigh, step = picture.samplesPerPixel, row = picture.bytesPerRow
    let bytes = try #require(picture.bitmapData)
    let last = (high - 1) * row + (wide - 1) * step
    for x in stride(from: wide - 1, through: 0, by: -1) {
        for y in 0..<high where (0..<min(3, step)).contains(where: { abs(Int(bytes[y * row + x * step + $0]) - Int(bytes[last + $0])) > 2 }) { return x }
    }
    return -1
}
private let stoppingFailures: [MonitorFailure] = [.refused, .wrongStudio, .incompatible]

extension MonitorRecoveryTests {
    @Test func aRefusalAnotherStudioOrAnIncompatibleProtocolAfterOneReadingLeavesOneReasonAndViewerSetupEverywhere() async throws {
        let first = try machinesReading(life: lifeA, revision: 2)
        let otherStudio = MonitorPublisher.snapshot(PublishedReading(generation: lifeB, revision: 1, resources: try pools("pools-one-slot.json")),
                                                    studio: MonitorStudio(id: UUID(), name: "Recovery Studio"))
        let steps: [MonitorFailure: Scripted.Step] = [.refused: try reply(.unauthorized), .wrongStudio: try reply(otherStudio),
                                                      .incompatible: try reply(.unsupportedVersion)]
        let numbered = try #require(first.numbered)
        let key = SlotSelection.key(pool: numbered.id, place: try #require(numbered.slots.first { $0.state == "held" }).id)
        for failure in stoppingFailures {
            let clock = StepClock(), transport = Scripted([try reply(first), try #require(steps[failure])])
            let model = MonitorModel(client: MonitorClient(trust: trust, transport: transport), clock: clock)
            await model.refresh()
            // One authorized reading: its places, machines and runners are on the board, a place is open and the meter counts them.
            let live = model.content
            #expect(live.stopped == nil && live.read && live.machines != nil, "\(failure)")
            let selection = try #require(SlotSelection.select(key, in: CardContent.viewer(live).resources))
            let held = live.tiles.compactMap(\.title).filter { !$0.isEmpty }
            let names = MonitorMachinesSection.spoken(live)
            #expect(!held.isEmpty && !names.isEmpty && MenuBarMeter.segments(model.connection, studio: studio) != [.unknown])
            #expect(MacMonitorWindow.jobs(shown: true, selected: "job-1", after: live) == (true, "job-1"))

            clock.advance(seconds: 2)
            #expect(await model.refresh() == nil, "\(failure)")
            let stopped = model.content
            // Nothing the Studio sent is kept: no place, pool, runner, job, chart, machine or link.
            #expect(stopped.stopped == failure && stopped.retryStopped && !stopped.read, "\(failure)")
            #expect(stopped.tiles.isEmpty && stopped.resources == nil && stopped.queues == nil && stopped.jobs == nil, "\(failure)")
            #expect(stopped.history == nil && stopped.machines == nil && stopped.links.isEmpty, "\(failure)")
            // The sheet, the jobs page and the result close; no place can be opened; the meter is the one unknown mark, and the menu
            // says why with the Studio's configured name.
            #expect(MacMonitorWindow.kept(selection, after: stopped) == nil)
            #expect(MacMonitorWindow.jobs(shown: true, selected: "job-1", after: stopped) == (false, nil))
            #expect(throws: (any Error).self) { try MonitorCapture.png(stopped, select: key) }
            #expect(MenuBarMeter.segments(model.connection, studio: studio) == [.unknown])
            let menu = MenuBarMeter.menuItems(model.connection, studio: studio)[0]
            #expect(menu.hasPrefix("Recovery Studio") && menu.hasSuffix(PreviewStrings.text(failure.key)), "\(menu)")
            // One reason and one action, said once: the state, its sentence, Viewer setup.
            let words = MonitorStoppedBoard.words(failure, offersSetup: true)
            #expect(words == [PreviewStrings.text(failure.key), PreviewStrings.text(MonitorStoppedBoard.reasonKey(failure)), "Viewer setup"])
            #expect(MonitorStoppedBoard.words(failure, offersSetup: false).count == 2)
            #expect(MacMonitorView.header(stopped).connection == .setup && MacMonitorView.header(stopped).studioName() == "Recovery Studio")
            let summary = try MonitorCapture.summary(stopped)
            let drawn = try #require(try JSONSerialization.jsonObject(with: summary) as? [String: Any])
            #expect(drawn["stopped"] as? [String] == words)
            let said = String(decoding: summary + (try JSONEncoder().encode(menu)), as: UTF8.self)
            for word in held + names { #expect(!said.contains(word), "\(failure) still says \(word)") }

            // Drawn: the header and the one panel with nothing beneath it, the same with a job open, and so in Compact.
            for appearance in [CaptureAppearance.dark, .light] {
                let board = try MonitorCapture.png(stopped, appearance: appearance, offersSetup: true)
                #expect(try MonitorCapture.png(stopped, appearance: appearance, offersSetup: true, selectedJob: "job-1") == board)
                #expect(try blank(board, from: 280) && !blank(board, from: 60), "\(failure) \(appearance)")
                let compact = try MonitorCapture.png(stopped, appearance: appearance, offersSetup: true, compact: true)
                #expect(try blank(compact, from: 320) && !blank(compact, from: 60), "\(failure) compact \(appearance)")
                // Compact's own header fits its narrow window: nothing runs into the trailing margin.
                #expect(try rightmostInk(compact) < 480 - Int(CardLayout.margin) + 2, "\(failure) compact \(appearance) cut")
                #expect(try rightmostInk(board) < 1100 - Int(CardLayout.margin) + 2, "\(failure) \(appearance) cut")
                Attachment.record(Attachment(board, named: "s135-board-\(failure.rawValue)-1100x760-\(appearance.rawValue).png"))
                Attachment.record(Attachment(compact, named: "s135-compact-\(failure.rawValue)-480x420-\(appearance.rawValue).png"))
            }
            Attachment.record(Attachment(try MonitorCapture.png(live, appearance: .dark), named: "s135-board-live-\(failure.rawValue)-1100x760-dark.png"))
        }
    }

    @Test func aTemporaryLossWithOrWithoutAReadingKeepsTheBoardAndOnlyAnAuthorizedOlderReadingSaysItsMachinesAreNotSent() async throws {
        let first = try machinesReading(life: lifeA, revision: 2)
        var older = try machinesReading(life: lifeA, revision: 1)
        older.machines = nil
        let clock = StepClock()
        let transport = Scripted([.fail, try reply(older), .fail, try reply(first)])
        let model = MonitorModel(client: MonitorClient(trust: trust, transport: transport), clock: clock)
        #expect(MonitorMachinesSection.shown(model.content) == .note(MonitorHostBlock.machinesUnreadKey))

        // Lost before any reading: unavailable, the board drawn with every section unread, and its machines not read either.
        await model.refresh()
        let none = model.content
        #expect(none.stateKey == "monitor.state.unreachable" && none.stopped == nil && !none.read)
        #expect(MonitorMachinesSection.shown(none) == .note(MonitorHostBlock.machinesUnreadKey))
        #expect(MonitorMachinesSection.spoken(none) == ["Not read"])
        let unread = try MonitorCapture.png(none, appearance: .dark, offersSetup: true)
        #expect(try !blank(unread, from: 280))
        Attachment.record(Attachment(unread, named: "s135-board-unreachable-1100x760-dark.png"))

        // An older Studio answers: an authorized reading with no machines, which alone says they are not sent.
        clock.advance(seconds: 4)
        await model.refresh()
        #expect(model.connection == .connected(older) && MonitorMachinesSection.shown(model.content) == .note(MonitorHostBlock.machinesKey))
        Attachment.record(Attachment(try MonitorCapture.png(model.content, appearance: .dark), named: "s135-board-oldpeer-1100x760-dark.png"))
        // Lost after it: kept, last known, and still the older Studio's line, since what is kept was read and had none.
        clock.advance(seconds: 6)
        await model.refresh()
        #expect(model.content.stateKey == "monitor.state.lastKnown" && model.content.read && model.content.stopped == nil)
        #expect(MonitorMachinesSection.shown(model.content) == .note(MonitorHostBlock.machinesKey))
        // Recovered: the same session reads the whole new snapshot, machines and all, with no failure left over.
        clock.advance(seconds: 8)
        await model.refresh()
        #expect(model.connection == .connected(first) && model.recovery.failures == 0 && transport.calls == 4)
        guard case .tracks = MonitorMachinesSection.shown(model.content) else { Issue.record("no machines after recovery"); return }
        // A kept reading that had machines keeps them as last known rows, never a note.
        let interrupted = MonitorContent(.lastKnown(first.lastKnown(after: 30), .unreachable), studio: studio)
        guard case .tracks = MonitorMachinesSection.shown(interrupted) else { Issue.record("kept machines dropped"); return }
        Attachment.record(Attachment(try MonitorCapture.png(interrupted, appearance: .dark), named: "s135-board-interrupted-1100x760-dark.png"))
        #expect(MonitorMachinesSection.shown(MonitorContent(.connecting, studio: studio)) == .note(MonitorHostBlock.machinesUnreadKey))

        // One session throughout: starting it again leaves the one loop.
        let session = MonitorModel(client: MonitorClient(trust: trust, transport: Scripted([try reply(first)])), clock: StepClock(),
                                   pause: { _ in try? await Task.sleep(for: .seconds(60)) })
        session.start(); session.start()
        #expect(session.started == 1 && session.isReading)
        session.stop()
    }

    @Test func theStoppedBoardAndTheUnreadMachinesReadAndDrawInFiveLanguages() throws {
        let english = PreviewStrings.bundle("en")
        for language in languages {
            let bundle = PreviewStrings.bundle(language)
            for key in MonitorStoppedBoard.keys + [MonitorHostBlock.machinesUnreadKey, MonitorHostBlock.setupKey, "monitor.refused.detail"]
                + stoppingFailures.map(\.key) {
                let value = bundle.localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key, Comment(rawValue: language + " " + key))
                if language != "en" {
                    #expect(value != english.localizedString(forKey: key, value: nil, table: nil), Comment(rawValue: language + " " + key + " is English"))
                }
            }
            for failure in stoppingFailures {
                // Each sentence ends as a sentence and names setup in the words of the setup action it leads to, where it leads there.
                let words = MonitorStoppedBoard.words(failure, offersSetup: true, language: language)
                #expect(words.count == 3 && words.allSatisfy { !$0.isEmpty } && Set(words).count == 3, Comment(rawValue: language))
                if failure != .refused { #expect(words[1].contains(words[2]), Comment(rawValue: "\(language) \(failure): \(words[1])")) }
                let content = MonitorContent(.unavailable(failure), studio: studio, language: language)
                let picture = try MonitorCapture.png(content, language: language, appearance: .dark, offersSetup: true)
                #expect(try blank(picture, from: 280) && !blank(picture, from: 60), Comment(rawValue: "\(language) \(failure)"))
                if failure == .incompatible {
                    Attachment.record(Attachment(picture, named: "s135-board-incompatible-\(language)-1100x760-dark.png"))
                }
            }
            let unread = MonitorMachinesSection.spoken(MonitorContent(.connecting, studio: studio), language: language)
            #expect(unread == [bundle.localizedString(forKey: MonitorHostBlock.machinesUnreadKey, value: nil, table: nil)], Comment(rawValue: language))
        }
    }
}
