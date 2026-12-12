import Foundation
import Testing
import UserNotifications
@testable import SignalboxControl
// The notices (S-73): a place whose holder's process is gone and a branch entering a state on S-46's list each raise one
// notice when they first become true, none while they stay true, and one again only after clearing and returning. Kept
// and stale sources raise nothing; permission is asked for only by the Settings toggle; a refusal leaves the marks; the one
// action is open; four at once fold into one; and the words in every language. Every centre here is a recording stand-in,
// so no test asks the system for anything or posts a notification.
private typealias Pool = ResourceRowsContent.Pool
private typealias Claim = ResourceRowsContent.Claim
private typealias Item = AttentionNotices.Item
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func fixture(_ name: String) -> URL { repository.appendingPathComponent("Tests/Fixtures/" + name) }
private func poolReport(_ name: String) throws -> PoolReport { try PoolReport.decode(try Data(contentsOf: fixture(name))) }
private func runner() -> RunnerObservation { RunnerObservation.read(fixture("lockkeeper/mixed.json")) }
private func claim(_ id: String, liveness: String?, pid: Int32? = 4242) -> Claim {
    Claim(id: id, lease: liveness == "live" ? "occupied" : "unknown", label: "job " + id, liveness: liveness, ageSeconds: 60,
          workload: nil, reason: nil, exclusive: false, processID: pid, runnerPID: nil)
}
/// The numbered pool read now, holding these claims among six slots.
private func pools(_ claims: [Claim], state: String = "available", lastKnown: Bool = false) -> ResourceRowsContent {
    let slots = (1...6).map { "slot-\($0)" }
    return ResourceRowsContent(state: lastKnown ? "unknown" : "observed", reason: lastKnown ? "adapterFailed" : nil, lastKnown: lastKnown,
                               ageSeconds: nil, pools: [
        Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: "build-lease", state: lastKnown ? "unknown" : state,
             capacity: slots.count, capacityOrigin: "configuration", held: claims.count, unknown: 0, free: slots.count - claims.count,
             claims: claims, slots: slots, members: [], waitsRecorded: true, waiting: 0),
    ])
}
/// The merge queues with one owner's branches in these states, every other owner as the report has it.
private func queues(_ branches: [(String, String)], owner: String = "lvla", lastKnown: Bool = false) throws -> QueuesContent {
    var content = QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: [runner()])
    let index = try #require(content.merge.firstIndex { $0.owner == owner })
    let row = content.merge[index]
    content.merge[index] = QueuesContent.MergeQueue(
        owner: owner, state: lastKnown ? "unknown" : "observed", reason: lastKnown ? "expired" : nil, runnerState: row.runnerState, lastKnown: lastKnown,
        ageSeconds: row.ageSeconds, membershipComplete: row.membershipComplete, memberCount: row.memberCount,
        items: branches.map { QueuesContent.MergeItem(kind: "merge", branch: $0.0, submittedCommit: nil, state: $0.1, detail: nil, position: nil) },
        ownerErrors: 0)
    return content
}
private func card(_ resources: ResourceRowsContent?, _ queues: QueuesContent? = nil, freshness: [SourceAge]? = nil) -> CardContent {
    var content = CardContent.service(.connecting)
    content.resources = resources; content.queues = queues; content.freshness = freshness
    return content
}
private func age(_ source: String, _ state: String) -> SourceAge {
    SourceAge(source: source, state: state, reason: state == SourceAge.current ? nil : state, ageSeconds: 90, generation: UUID(), sequence: 1)
}
private func snapshot(_ resources: ResourceRowsContent, _ queues: QueuesContent) -> ServiceSnapshot {
    ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                    resources: ResourceReading(resources: resources, queues: queues))
}
private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("attention-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
/// A notification centre that records what it is asked and answers as told. It reaches no system service.
@MainActor private final class Recording: AttentionCenter {
    var allows: Bool
    private(set) var requests = 0, checks = 0
    private(set) var posted: [AttentionNotices.Notice] = []
    init(allows: Bool, alreadyAllowed: Bool = false) { self.allows = allows; self.alreadyAllowed = alreadyAllowed }
    private let alreadyAllowed: Bool
    func requestPermission() async -> Bool { requests += 1; return allows }
    func permitted() async -> Bool { checks += 1; return alreadyAllowed }
    func post(_ notice: AttentionNotices.Notice) async { posted.append(notice) }
}
private func defaults() -> UserDefaults {
    let name = "attention-tests-" + UUID().uuidString
    let store = UserDefaults(suiteName: name)!
    store.removePersistentDomain(forName: name)
    return store
}
@Suite(.serialized) @MainActor struct AttentionTests {
    // MARK: Debris
    @Test func aHolderBecomingGoneIsOneNoticeThenNoneThenOneAgainAfterClearing() throws {
        var memory = AttentionNotices.Memory()
        let live = AttentionNotices.reading(card(pools([claim("slot-1", liveness: "live")])))
        #expect(memory.take(live).isEmpty)
        let gone = AttentionNotices.reading(card(pools([claim("slot-1", liveness: "absent")])))
        let first = memory.take(gone)
        #expect(first.count == 1)
        #expect(first.first?.kind == .debris && first.first?.place == "slot-1" && first.first?.processID == 4242)
        // The same reading again says nothing.
        #expect(memory.take(gone).isEmpty)
        // Cleared, then gone again: one more.
        #expect(memory.take(live).isEmpty)
        #expect(memory.take(gone).count == 1)
        // The same place held by another gone process is a new item: it is keyed by place and process.
        #expect(memory.take(AttentionNotices.reading(card(pools([claim("slot-1", liveness: "absent", pid: 7)])))).count == 1)
    }
    @Test func onlyAnAbsentProcessIsDebrisNotEveryUnconfirmedHolder() {
        // A half-written claim, an unreadable one and a present one nothing confirms are not known to be gone.
        let reading = AttentionNotices.reading(card(pools([claim("slot-1", liveness: nil), claim("slot-2", liveness: "unknown"),
                                                           claim("slot-3", liveness: "pid_present"), claim("slot-4", liveness: "absent")])))
        let items = AttentionNotices.diff(from: nil, to: reading)
        #expect(items.map(\.place) == ["slot-4"])
        #expect(AttentionNotices.goneLiveness == "absent")
    }
    @Test func theFixturesGhostIsTheOneDebrisItem() throws {
        let content = ResourceRowsContent(try poolReport("pools-full.json"), failure: nil, ageSeconds: nil)
        let items = AttentionNotices.diff(from: nil, to: AttentionNotices.reading(card(content)))
        #expect(items.count == 1)
        #expect(items.first?.scope == AttentionNotices.poolScope("ui-gate-ios") && items.first?.place == "ios-6" && items.first?.processID == 999999)
    }
    // MARK: Branches
    @Test func aBranchEnteringNeedsInterventionIsOneNoticeAndAQueuedBranchNone() throws {
        var memory = AttentionNotices.Memory()
        #expect(memory.take(AttentionNotices.reading(card(nil, try queues([("slice/a", "queued"), ("slice/b", "gating")])))).isEmpty)
        let entered = memory.take(AttentionNotices.reading(card(nil, try queues([("slice/a", "needs-intervention"), ("slice/b", "gating")]))))
        #expect(entered.map(\.branch) == ["slice/a"])
        #expect(entered.first?.state == "needs-intervention" && entered.first?.scope == AttentionNotices.queueScope("lvla"))
        #expect(memory.take(AttentionNotices.reading(card(nil, try queues([("slice/a", "needs-intervention"), ("slice/b", "gating")])))).isEmpty)
        // A branch moving from one state on the list to the other is a new item: it is keyed by queue, branch and state.
        #expect(memory.take(AttentionNotices.reading(card(nil, try queues([("slice/a", "conflict")])))).map(\.state) == ["conflict"])
    }
    @Test func theListIsS46sAlone() throws {
        // Every state the list names is an item; a word it does not name, however alarming, is not.
        let states = QueuesContent.attentionStates.sorted() + ["failed", "blocked", "stopped", "unknown", "needs-review"]
        let items = AttentionNotices.diff(from: nil, to: AttentionNotices.reading(card(nil, try queues(states.map { ("b/" + $0, $0) }))))
        #expect(Set(items.compactMap(\.state)) == QueuesContent.attentionStates)
        // The fixture’s two branches that needs Greg.
        let mixed = QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: [runner()])
        #expect(AttentionNotices.diff(from: nil, to: AttentionNotices.reading(card(nil, mixed))).map(\.branch) == ["slice/s38-quay-lights", "codex/s12-popcorn-pan"])
    }
    // MARK: Kept and stale
    @Test func lastKnownAndStaleSourcesRaiseNothingAndForgetNothing() throws {
        let gone = pools([claim("slot-1", liveness: "absent")])
        let needs = try queues([("slice/a", "needs-intervention")])
        // A kept pools read, a queue row showing its last word and a report kept after a failed read say nothing.
        #expect(AttentionNotices.diff(from: nil, to: AttentionNotices.reading(card(pools([claim("slot-1", liveness: "absent")], lastKnown: true)))).isEmpty)
        #expect(AttentionNotices.diff(from: nil, to: AttentionNotices.reading(card(nil, try queues([("slice/a", "needs-intervention")], lastKnown: true)))).isEmpty)
        let keptQueues = QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: [runner()]).mergeLastKnown(reason: "expired", ageSeconds: 600)
        #expect(AttentionNotices.diff(from: nil, to: AttentionNotices.reading(card(nil, keptQueues))).isEmpty)
        // A pool its owner could not read says nothing either.
        #expect(AttentionNotices.diff(from: nil, to: AttentionNotices.reading(card(pools([claim("slot-1", liveness: "absent")], state: "unknown")))).isEmpty)
        // Sources the freshness contract calls stale, unavailable or unknown say nothing, whatever they carry.
        for state in [SourceAge.stale, SourceAge.unavailable, SourceAge.unknown] {
            let content = card(gone, needs, freshness: [age(SourceAge.pools, state), age(SourceAge.queues, state)])
            #expect(AttentionNotices.diff(from: nil, to: AttentionNotices.reading(content)).isEmpty, Comment(rawValue: state))
        }
        // Unknown is not cleared: an item seen, then stale, then current again unchanged is not said twice.
        var memory = AttentionNotices.Memory()
        #expect(memory.take(AttentionNotices.reading(card(gone, needs))).count == 2)
        #expect(memory.take(AttentionNotices.reading(card(gone, needs, freshness: [age(SourceAge.pools, SourceAge.stale), age(SourceAge.queues, SourceAge.stale)]))).isEmpty)
        #expect(memory.take(AttentionNotices.reading(card(gone, needs, freshness: [age(SourceAge.pools, SourceAge.current), age(SourceAge.queues, SourceAge.current)]))).isEmpty)
    }
    // MARK: Permission and delivery
    @Test func withoutTheToggleNothingIsAskedAndNothingPosted() async throws {
        let center = Recording(allows: true)
        let model = AttentionModel(defaults: defaults(), center: center)
        await model.start()
        let notices = model.observe(card(pools([claim("slot-1", liveness: "absent")])))
        await model.posting?.value
        // What would be said is worked out, and the items mark the menu-bar item and the window, but nothing is asked or posted.
        #expect(notices.count == 1)
        #expect(center.requests == 0 && center.checks == 0 && center.posted.isEmpty)
        #expect(!model.enabled && !model.delivering && model.marked && model.standing.count == 1)
        // The app makes a notification centre only for the runs that install the menu-bar item: never in a test or a capture.
        let live = try PreviewOptions.parse(["--service", "live"])
        #expect(!SignalboxControlApp.notifies(live, environment: ["XCTestConfigurationFilePath": "/tests.xctestconfiguration"]))
        #expect(!SignalboxControlApp.notifies(try PreviewOptions.parse(["--service", "live", "--capture", "/tmp/out.png"]), environment: [:]))
        #expect(!SignalboxControlApp.notifies(try PreviewOptions.parse([]), environment: [:]))
        #expect(SignalboxControlApp.notifies(live, environment: [:]) == SignalboxControlApp.showsMeter(live, environment: [:]))
    }
    @Test func turningTheToggleOnAsksOnceAndThenNewItemsArePosted() async {
        let store = defaults()
        let center = Recording(allows: true)
        let model = AttentionModel(defaults: store, center: center)
        await model.setEnabled(true)
        #expect(center.requests == 1 && model.delivering && !model.refused)
        #expect(store.bool(forKey: AttentionModel.defaultsKey))
        model.observe(card(pools([claim("slot-1", liveness: "absent")])))
        model.observe(card(pools([claim("slot-1", liveness: "absent")])))
        await model.posting?.value
        #expect(center.posted.count == 1 && !model.marked)
        // Next launch: the toggle is remembered and permission is only checked, never asked again.
        let relaunched = Recording(allows: true, alreadyAllowed: true)
        let again = AttentionModel(defaults: store, center: relaunched)
        await again.start()
        #expect(relaunched.requests == 0 && relaunched.checks == 1 && again.delivering)
        // Turned off: nothing is asked and nothing more is posted.
        await again.setEnabled(false)
        again.observe(card(pools([claim("slot-2", liveness: "absent")])))
        await again.posting?.value
        #expect(relaunched.requests == 0 && relaunched.posted.isEmpty && again.marked)
    }
    @Test func aRefusalLeavesOnlyTheMarks() async {
        let center = Recording(allows: false)
        let model = AttentionModel(defaults: defaults(), center: center)
        await model.setEnabled(true)
        #expect(center.requests == 1 && model.refused && !model.delivering)
        model.observe(card(pools([claim("slot-1", liveness: "absent")]), try? queues([("slice/a", "needs-intervention")])))
        await model.posting?.value
        #expect(center.posted.isEmpty)
        #expect(model.marked && model.standing.count == 2)
        // The menu-bar item carries the mark and says it.
        let segments = MenuBarMeter.segments(pools([claim("slot-1", liveness: "absent")]))
        #expect(MenuBarMeter.size(segments, attention: true).width > MenuBarMeter.size(segments).width)
        #expect(MenuBarMeter.spoken(segments, attention: 2) == MenuBarMeter.spoken(segments) + ", " + AttentionNotices.count(2))
        #expect(MenuBarMeter.spoken(segments, attention: 0) == MenuBarMeter.spoken(segments))
        // Cleared, nothing is marked.
        model.observe(card(pools([claim("slot-1", liveness: "live")]), try? queues([("slice/a", "queued")])))
        #expect(!model.marked && model.standing.isEmpty)
    }
    @Test func itemsAlreadyTrueAtTheFirstReadingAreSaidOnce() async {
        let center = Recording(allows: true, alreadyAllowed: true)
        let store = defaults(); store.set(true, forKey: AttentionModel.defaultsKey)
        let model = AttentionModel(defaults: store, center: center)
        await model.start()
        let content = card(pools([claim("slot-1", liveness: "absent")]), try? queues([("slice/a", "needs-intervention")]))
        #expect(model.observe(content).count == 2)
        #expect(model.observe(content).isEmpty)
        await model.posting?.value
        #expect(center.posted.count == 2 && center.requests == 0)
    }
    // MARK: Notices
    @Test func theOnlyActionIsOpenAndFourAtOnceFoldIntoOne() {
        let three = AttentionNotices.diff(from: nil, to: AttentionNotices.reading(card(pools((1...3).map { claim("slot-\($0)", liveness: "absent") }))))
        let separate = AttentionNotices.notices(three)
        #expect(separate.count == 3 && separate.allSatisfy { !$0.folded && $0.items.count == 1 })
        let four = AttentionNotices.diff(from: nil, to: AttentionNotices.reading(card(pools((1...4).map { claim("slot-\($0)", liveness: "absent") }))))
        let folded = AttentionNotices.notices(four)
        #expect(folded.count == 1 && folded[0].folded && folded[0].items.count == 4)
        #expect(folded[0].title == "4 items need action" && folded[0].body == "4 places held by gone processes")
        for notice in separate + folded { #expect(notice.actions == [.open]) }
        #expect(AttentionNotices.Notice.Action.allCases == [.open])
        // The system's category offers that one action and brings the app forward; it is built without asking the system anything.
        let category = SystemAttentionCenter.notificationCategory()
        #expect(category.identifier == SystemAttentionCenter.category)
        #expect(category.actions.map(\.identifier) == ["open"] && category.actions[0].options.contains(.foreground))
        #expect(category.actions[0].title == PreviewStrings.text("menubar.open"))
    }
    @Test func aNoticeSaysWhatAndWhere() throws {
        let debris = AttentionNotices.notice(Item(kind: .debris, id: "debris:numbered:slot-2:4242", scope: AttentionNotices.poolScope("numbered"),
                                                  place: "slot-2", processID: 4242, label: "verify-app.sh exodrive"))
        #expect(debris.title == "A holder’s process is gone")
        #expect(debris.body == "slot-2 in " + ResourceText.pool("numbered") + " is still held by verify-app.sh exodrive")
        let branch = AttentionNotices.notice(Item(kind: .branch, id: "branch:lvla:slice/a:needs-intervention", scope: AttentionNotices.queueScope("lvla"),
                                                  branch: "slice/a", state: "needs-intervention"))
        #expect(branch.title == "A branch needs action" && branch.body == "slice/a in the LVLA queue: needs-intervention")
        // Nothing offered prunes, releases or retries.
        for word in ["prune", "release", "retry", "clear"] {
            #expect(!(debris.title + debris.body + branch.title + branch.body).lowercased().contains(word))
        }
    }
    @Test func titlesBodiesAndTheFoldedCountReadInEveryLanguage() {
        let mixed = [Item(kind: .debris, id: "d1", scope: AttentionNotices.poolScope("numbered"), place: "slot-1", processID: 1, label: "job one")]
            + (1...3).map { Item(kind: .branch, id: "b\($0)", scope: AttentionNotices.queueScope("lvla"), branch: "slice/\($0)", state: "conflict") }
        for language in languages {
            let note = Comment(rawValue: language)
            let keys = ["attention.debris.title", "attention.debris.body", "attention.branch.title", "attention.branch.body",
                        "settings.attention", "settings.attention.note", "settings.attention.refused"]
            for key in keys { #expect(PreviewStrings.text(key, language: language) != key, note) }
            let debris = AttentionNotices.notice(mixed[0], language: language)
            #expect(debris.body.contains("slot-1") && debris.body.contains("job one") && !debris.body.contains("%"), note)
            let branch = AttentionNotices.notice(mixed[1], language: language)
            #expect(branch.body.contains("slice/1") && branch.body.contains("LVLA") && branch.body.contains("conflict") && !branch.body.contains("%"), note)
            let folded = AttentionNotices.notices(mixed, language: language)
            #expect(folded.count == 1 && folded[0].title.contains("4") && folded[0].body.contains("1") && folded[0].body.contains("3"), note)
            #expect(!folded[0].title.contains("attention.") && !folded[0].body.contains("attention."), note)
            // One and several read differently wherever the language has the distinction.
            let one = AttentionNotices.count(1, language: language), two = AttentionNotices.count(2, language: language)
            #expect(one.contains("1") && two.contains("2") && !one.contains("attention."), note)
            if language != "ja" {
                #expect(one.replacingOccurrences(of: "1", with: "") != two.replacingOccurrences(of: "2", with: ""), note)
                let single = ResourceText.count("attention.folded.debris", 1, language: language)
                let several = ResourceText.count("attention.folded.debris", 2, language: language)
                #expect(single.replacingOccurrences(of: "1", with: "") != several.replacingOccurrences(of: "2", with: ""), note)
            }
        }
        #expect(AttentionNotices.count(1) == "1 item needs action" && AttentionNotices.count(5) == "5 items need action")
    }
    // MARK: The export
    @Test func theAttentionExportListsOneNoticePerNewItemAndNoneForAnIdenticalPair() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let read = ConnectionState.connected(snapshot(ResourceRowsContent(try poolReport("pools-full.json"), failure: nil, ageSeconds: nil),
                                                      QueuesContent(pools: try poolReport("pools-full.json"), poolFailure: nil, poolAgeSeconds: nil,
                                                                    runners: [runner()])))
        // The reading before: the ghost's place not yet gone, and the branch still queued.
        var pools = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: fixture("pools-full.json"))) as? [String: Any])
        var poolRows = try #require(pools["pools"] as? [[String: Any]])
        let gate = try #require(poolRows.firstIndex { $0["id"] as? String == "ui-gate-ios" })
        var slots = try #require(poolRows[gate]["slots"] as? [[String: Any]])
        let ghost = try #require(slots.firstIndex { $0["id"] as? String == "ios-6" })
        var holder = try #require(slots[ghost]["holder"] as? [String: Any])
        holder["liveness"] = "live"; slots[ghost]["holder"] = holder; poolRows[gate]["slots"] = slots; pools["pools"] = poolRows
        let poolsBefore = directory.appendingPathComponent("pools-before.json")
        try JSONSerialization.data(withJSONObject: pools).write(to: poolsBefore)
        let runnersBefore = directory.appendingPathComponent("runner-before.json")
        try String(decoding: try Data(contentsOf: fixture("lockkeeper/mixed.json")), as: UTF8.self)
            .replacingOccurrences(of: "\"needs-intervention\"", with: "\"queued\"").write(to: runnersBefore, atomically: true, encoding: .utf8)
        let replay = ["--observe-snapshot", "/studio.json", "--pools-snapshot", "/pools.json", "--destination", "overview", "--capture-format", "attention-json"]
        func export(_ arguments: [String]) throws -> AttentionNotices.Export {
            let out = directory.appendingPathComponent(UUID().uuidString + ".json")
            try NativeCapture.write(try PreviewOptions.parse(replay + ["--capture", out.path] + arguments), service: read)
            return try JSONDecoder().decode(AttentionNotices.Export.self, from: try Data(contentsOf: out))
        }
        let changed = try export(["--motion-from", poolsBefore.path, "--runners-before", runnersBefore.path])
        #expect(changed.notices.count == 2 && changed.notices.allSatisfy { $0.items.count == 1 && $0.actions == [.open] })
        #expect(changed.notices.map(\.title) == ["A holder’s process is gone", "A branch needs action"])
        #expect(changed.standing.count == 3)
        let changedRunner = try export(["--runners-before", runnersBefore.path, "--runners-before", fixture("lockkeeper/idle.json").path])
        #expect(changedRunner.notices.flatMap(\.items) == ["debris:ui-gate-ios:ios-6:999999", "branch:lvla:slice/s38-quay-lights:needs-intervention"])
        #expect(throws: PreviewError.self) { try export(["--runners-before", runnersBefore.path, "--runners-before", runnersBefore.path]) }
        let identical = try export(["--motion-from", fixture("pools-full.json").path, "--runners-before", fixture("lockkeeper/mixed.json").path])
        #expect(identical.notices.isEmpty && identical.standing.count == 3)
        // With no reading before, as at launch, everything true is said once.
        #expect(try export([]).notices.count == 3)
        // The same export twice is the same bytes.
        let a = directory.appendingPathComponent("a.json"), b = directory.appendingPathComponent("b.json")
        for out in [a, b] { try NativeCapture.write(try PreviewOptions.parse(replay + ["--capture", out.path, "--motion-from", poolsBefore.path]), service: read) }
        #expect(try Data(contentsOf: a) == Data(contentsOf: b))
        // A queue file that is not a supported report fails the capture and writes nothing.
        let garbage = directory.appendingPathComponent("garbage.json"); try Data("{}".utf8).write(to: garbage)
        let refused = directory.appendingPathComponent("refused.json")
        #expect(throws: PreviewError.self) {
            try NativeCapture.write(try PreviewOptions.parse(replay + ["--capture", refused.path, "--runners-before", garbage.path]), service: read)
        }
        #expect(!FileManager.default.fileExists(atPath: refused.path))
    }
    @Test func theRunnersBeforeOptionIsRepeatableAndOnlyForTheAttentionExport() throws {
        let base = ["--observe-snapshot", "/studio.json", "--pools-snapshot", "/pools.json", "--capture", "/tmp/out.json"]
        let parsed = try PreviewOptions.parse(base + ["--capture-format", "attention-json", "--runners-before", "/queues.json", "--runners-before", "/second.json"])
        #expect(parsed.captureFormat == .attentionJSON && parsed.runnersBefore.map(\.path) == ["/queues.json", "/second.json"])
        #expect(throws: PreviewError.self) { try PreviewOptions.parse(base + ["--runners-before", "/queues.json"]) }
        #expect(throws: PreviewError.self) { try PreviewOptions.parse(base + ["--capture-format", "attention-json", "--runners-before", "queues.json"]) }
        // The export needs a capture and a source that reads pools or queues.
        #expect(throws: PreviewError.self) { try PreviewOptions.parse(["--capture-format", "attention-json", "--capture", "/tmp/out.json"]) }
        #expect(throws: PreviewError.self) { try PreviewOptions.parse(["--observe-snapshot", "/studio.json", "--capture-format", "attention-json"]) }
    }
}
