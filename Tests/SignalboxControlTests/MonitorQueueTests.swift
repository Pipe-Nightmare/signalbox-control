import AppKit
import Foundation
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxControl

// S-88: a remote queue shows the Studio's runners and waits. Two Lockkeeper runners and one resource wait are read as the
// Studio reads them, published through the viewer monitor, sent over the wire as bytes and read back as the remote
// window reads them. The window must say of each what the Studio's own window says. Every input is an invented fixture.

private let languages = ["en", "es", "de", "fr", "ja"]
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let studio = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0088-4000-8000-000000000001")!, name: "Queue Studio")
private let life = UUID(uuidString: "5A1D0C0E-0088-4000-8000-0000000000A1")!

private func fixture(_ name: String) -> URL { repository.appendingPathComponent("Tests/Fixtures/" + name) }
private func report(_ name: String = "pools-lockkeeper.json") throws -> PoolReport { try PoolReport.decode(try Data(contentsOf: fixture(name))) }
/// A Lockkeeper fixture with its JSON changed, read as the runner it now names.
private func runner(_ name: String, _ change: (inout [String: Any]) throws -> Void = { _ in }) throws -> RunnerObservation {
    var object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: fixture("lockkeeper/" + name))) as? [String: Any])
    try change(&object)
    return RunnerObservation.decode(try JSONSerialization.data(withJSONObject: object), fallbackOwner: name)
}
/// Runner `example` gating batch-1 with a waiting and a held branch and its prose lane landing; runner `lvla` stopped after
/// a red batch. The pools hold `example`'s gate places, and one ticket waits for a numbered slot.
private func studioQueues() throws -> (resources: ResourceRowsContent, queues: QueuesContent) {
    let pools = try report()
    let example = try runner("prose-landing.json")
    let lvla = try runner("after-red.json") {
        var source = try #require($0["source"] as? [String: Any]); source["key"] = "lvla"; $0["source"] = source
        $0["runner"] = ["state": "stopped"]
    }
    var queues = QueuesContent(pools: pools, poolFailure: nil, poolAgeSeconds: nil, runners: [example, lvla])
    queues.waits = [try #require(queues.waits.first)]
    return (ResourceRowsContent(pools, failure: nil, ageSeconds: nil), queues)
}
/// What the Studio's own window shows: the same readings, joined as a card joins them.
private func local(_ resources: ResourceRowsContent, _ queues: QueuesContent) -> QueuesContent {
    var joined = queues
    var pools: ResourceRowsContent? = resources
    QueuesContent.joinLockkeeperPlaces(&joined, &pools)
    return joined
}
/// The bytes the Studio sends for a reading.
private func wire(_ reading: PublishedReading) throws -> Data {
    try JSONEncoder().encode(MonitorReply(MonitorPublisher.snapshot(reading, studio: studio)))
}
/// What the remote window shows for those bytes.
private func remote(_ bytes: Data, studio configured: MonitorStudio = studio) -> MonitorContent {
    MonitorContent(MonitorClient.accept(bytes, studio: configured), studio: configured)
}

@MainActor @Suite struct MonitorQueueTests {
    @Test func twoRunnersAndOneWaitReadAsTheStudioReadsThemAndStayApart() throws {
        let (resources, queues) = try studioQueues()
        let bytes = try wire(PublishedReading(generation: life, revision: 4, resources: resources, queues: queues))
        let shown = try #require(remote(bytes).queues)
        let studioSide = local(resources, queues)

        // Each runner is its own queue, in the Studio's order, with its own runner word.
        #expect(shown.merge.map(\.owner) == ["example", "lvla"])
        #expect(shown.merge.map(\.runnerState) == ["running", "stopped"])
        #expect(shown.mergeState == "observed" && SourceState.merge(shown) == nil)
        for (remoteQueue, localQueue) in zip(shown.merge, studioSide.merge) {
            // The window says of each runner, and of each of its branches, exactly what the Studio's window says.
            #expect(QueuesView.accessibilityText(remoteQueue) == QueuesView.accessibilityText(localQueue))
            let remoteRows = remoteQueue.rows, localRows = localQueue.rows
            for (mine, theirs) in [(remoteRows.batch, localRows.batch), (remoteRows.waiting, localRows.waiting),
                                   (remoteRows.held, localRows.held), (remoteRows.other, localRows.other)] {
                #expect(mine.map { QueuesView.accessibilityText($0, in: remoteQueue) } == theirs.map { QueuesView.accessibilityText($0, in: localQueue) })
            }
        }
        // Held and waiting order: the batch member, then the waiting branch at its published place, then the held one.
        let example = try #require(shown.merge.first)
        #expect(example.rows.batch.map(\.item.branch) == ["slice/first"])
        #expect(example.rows.held.map(\.item.branch) == ["slice/second"])
        #expect(QueuesView.rowDetail(try #require(example.rows.held.first), in: example) == "Held behind slice/first")
        // The gate-slot link survives: both places the gate holds are named, as the Studio names them.
        #expect(example.heldPlaces == ["slot-3", MonitorRunner.gatePlace])
        #expect(QueuesView.batchLine(example) == QueuesView.batchLine(studioSide.merge[0]))
        #expect(QueuesView.batchLine(example)?.hasSuffix("Slots: Build slots · 3, Gate · example") == true)
        #expect(shown.merge[1].heldPlaces == nil)

        // The one resource wait is a resource wait, said as the Studio says it, and never a merge queue's branch.
        #expect(shown.waits.count == 1 && shown.waits[0].kind == QueueKind.resource.rawValue)
        #expect(QueuesView.accessibilityText(shown.waits[0]) == QueuesView.accessibilityText(studioSide.waits[0]))
        #expect(shown.waits[0].ageSeconds == studioSide.waits[0].ageSeconds && shown.waits[0].lanePosition == 1)
        #expect(shown.merge.allSatisfy { $0.items.allSatisfy { $0.kind == QueueKind.merge.rawValue } })
        #expect(shown.mergeItemCount == studioSide.mergeItemCount)
        #expect(shown.lanes == studioSide.lanes && shown.unrecordedPools == studioSide.unrecordedPools)

        // No process number, ticket name, item detail or log path crossed the wire.
        let text = String(decoding: bytes, as: UTF8.self)
        for withheld in ["86593", "86606", "1796760798-0086606", "runnerPID", "\"pid\"", "submittedCommit", "/example/logs", "readError"] {
            #expect(!text.contains(withheld), Comment(rawValue: withheld))
        }
    }

    @Test func anAbsentRunnerPublicationIsUnknownAndNothingFillsIt() throws {
        let (resources, queues) = try studioQueues()
        // A Studio that read no queues, and a Studio from before S-88 whose reply has no queues at all.
        let none = remote(try wire(PublishedReading(generation: life, revision: 1, resources: resources)))
        #expect(none.queues == nil && none.connected && !none.slotsUnknown)
        var older = try #require(JSONSerialization.jsonObject(with: wire(PublishedReading(generation: life, revision: 1, resources: resources,
                                                                                            queues: queues))) as? [String: Any])
        var snapshot = try #require(older["snapshot"] as? [String: Any])
        snapshot.removeValue(forKey: "queues"); older["snapshot"] = snapshot
        #expect(remote(try JSONSerialization.data(withJSONObject: older)).queues == nil)
        let said = try #require(JSONSerialization.jsonObject(with: MonitorCapture.summary(none)) as? [String: Any])
        #expect(said["queuesUnknown"] as? Bool == true && said["runners"] == nil && said["waits"] == nil)

        // A Studio with no runner configured is unknown, never an empty queue; its waits are still its waits.
        var noRunners = queues; noRunners.merge = []
        let unconfigured = try #require(remote(try wire(PublishedReading(generation: life, revision: 2, resources: resources,
                                                                         queues: noRunners))).queues)
        #expect(unconfigured.mergeState == "unknown" && unconfigured.mergeReason == "not_configured" && unconfigured.merge.isEmpty)
        #expect(SourceState.merge(unconfigured)?.kind == .unread && unconfigured.waits.count == 1)

        // A configured runner whose publication is missing reads unknown, with nothing from anywhere else in its place.
        var missing = queues
        missing.merge[1] = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [
            RunnerObservation(owner: "lvla", publication: nil, reason: "publication_missing", ageSeconds: nil)]).merge[0]
        let shown = try #require(remote(try wire(PublishedReading(generation: life, revision: 3, resources: resources, queues: missing))).queues)
        let lvla = shown.merge[1]
        #expect(lvla.state == "unknown" && lvla.reason == "publication_missing" && !lvla.lastKnown)
        #expect(lvla.items.isEmpty && lvla.runnerState == nil && lvla.batch == nil && lvla.lastRed == nil)
        #expect(QueuesView.status(lvla) == "Unknown · its runner has never published · runner state not published")

        // Nothing is ever drawn for another Studio, its queues included.
        let other = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0088-4000-8000-0000000000FF")!, name: "Other")
        #expect(remote(try wire(PublishedReading(generation: life, revision: 1, resources: resources, queues: queues)), studio: other).queues == nil)
    }

    @Test func theRemoteWindowSaysOfEachRunnerWhatTheBoardsRowSays() throws {
        // S-120: the remote window draws each runner as the board's one row. It says of each, in every language, what the
        // Studio's own row says: phase, elapsed time, linked slot, members and the last failure, in the Studio's order.
        let (resources, queues) = try studioQueues()
        let shown = try #require(remote(try wire(PublishedReading(generation: life, revision: 1, resources: resources, queues: queues))).queues)
        let studioSide = local(resources, queues)
        for language in languages {
            #expect(RunnerSummary.summaries(shown, language: language) == RunnerSummary.summaries(studioSide, language: language),
                    Comment(rawValue: language))
            #expect(RunnerSummary.heading(shown, language: language)?.text == RunnerSummary.heading(studioSide, language: language)?.text)
        }
        let rows = RunnerSummary.summaries(shown)
        #expect(rows.map(\.id) == ["example", "lvla"] && RunnerSummary.heading(shown)?.text == "1 running")
        #expect(rows[0].phase == "run" && rows[0].slot == "Slot 03" && rows[0].members == "1 held" && rows[0].failure == nil)
        // The stopped runner's red batch is its own row, never its batch now: it has none.
        #expect(rows[1].phase == "stopped" && rows[1].elapsed == nil && rows[1].slot == nil)
        #expect(rows[1].failure?.detail.hasPrefix("batch-1") == true && rows[1].failure?.words == "Last check failed")

        // A configured runner whose publication is missing is unknown and counts nothing; no runner configured is no row at all.
        var missing = queues
        missing.merge[1] = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [
            RunnerObservation(owner: "lvla", publication: nil, reason: "publication_missing", ageSeconds: nil)]).merge[0]
        let unread = try #require(remote(try wire(PublishedReading(generation: life, revision: 2, resources: resources, queues: missing))).queues)
        let lvla = RunnerSummary(unread.merge[1])
        #expect(lvla.phase == QueuesView.reason("publication_missing") && lvla.phaseRole == .attention)
        #expect(lvla.members == nil && lvla.slot == nil && lvla.elapsed == nil && lvla.failure == nil && lvla.attention == nil)
        var noRunners = queues; noRunners.merge = []
        let unconfigured = try #require(remote(try wire(PublishedReading(generation: life, revision: 3, resources: resources, queues: noRunners))).queues)
        #expect(RunnerSummary.summaries(unconfigured).isEmpty && RunnerSummary.heading(unconfigured) == nil && SourceState.merge(unconfigured) != nil)

        // The remote window draws the rows above the waits.
        let renderer = ImageRenderer(content: MonitorQueueView(queues: shown).frame(width: 1000, height: 700)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color).environment(\.colorScheme, .dark))
        renderer.scale = 1
        var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
        let png = try encoded.get()
        Attachment.record(Attachment(png, named: "s120-remote-queues-dark.png"))
        let picture = try #require(NSBitmapImageRep(data: png))
        #expect(picture.pixelsWide == 1000 && picture.pixelsHigh == 700)
    }

    @Test func lastRedAndTheProseLaneFollowTheSuppliedPublications() throws {
        let (resources, queues) = try studioQueues()
        let shown = try #require(remote(try wire(PublishedReading(generation: life, revision: 1, resources: resources, queues: queues))).queues)
        let red = try #require(QueuesView.lastRedLines(shown.merge[1]))
        #expect(Array(red.testIDs) == ["Tests/first", "Tests/second"] && red.rejection == "Rejected slice/first")
        #expect(red.spoken == QueuesView.lastRedLines(queues.merge[1])?.spoken)
        #expect(QueuesView.lastRedLines(shown.merge[0]) == nil)
        #expect(QueuesView.proseLine(shown.merge[0])?.text == "Prose lane: landing · slice/notes")
        #expect(QueuesView.proseLine(shown.merge[1]) == nil)

        // A different supplied result is followed, not remembered: another red batch and an idle prose lane.
        let changed = try runner("prose-landing.json") {
            $0["last_red"] = ["batch": "batch-0", "at": 1095, "failing_tests": ["Tests/third"], "rejected": NSNull()]
            $0["prose_lane"] = ["state": "idle", "branch": NSNull()]
        }
        var next = queues; next.merge[0] = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [changed]).merge[0]
        let after = try #require(remote(try wire(PublishedReading(generation: life, revision: 2, resources: resources, queues: next))).queues)
        let lines = try #require(QueuesView.lastRedLines(after.merge[0]))
        #expect(Array(lines.testIDs) == ["Tests/third"] && lines.heading.hasPrefix("Last failed batch batch-0"))
        #expect(lines.rejection == PreviewStrings.text("queues.red.noneRejected") && QueuesView.proseLine(after.merge[0]) == nil)
    }

    @Test func emptyUnknownAndStaleLabelsAreTranslatedAndSpoken() throws {
        let (resources, queues) = try studioQueues()
        var empty = queues; empty.waits = []
        let snapshot = MonitorPublisher.snapshot(PublishedReading(generation: life, revision: 1, resources: resources, queues: empty), studio: studio)
        // Forty seconds after the connection was lost, the kept reading is stale with its age, and nothing in it is current.
        let stale = MonitorContent(.lastKnown(snapshot.lastKnown(after: 40), .unreachable), studio: studio)
        let staleQueues = try #require(stale.queues)
        let english = (unknown: PreviewStrings.text("monitor.queues.unknown"), truncated: PreviewStrings.text("monitor.queues.truncated"),
                       empty: PreviewStrings.text("queues.resource.empty"))
        for language in languages {
            let note = Comment(rawValue: language)
            for key in ["monitor.queues.unknown", "monitor.queues.truncated", "monitor.queues.resource.subtitle", "queues.resource.empty",
                        "queues.stale", "queues.reason.stale"] {
                let localized = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(localized != "MISSING" && localized != key, Comment(rawValue: language + " " + key))
            }
            if language != "en" {
                #expect(PreviewStrings.text("monitor.queues.unknown", language: language) != english.unknown, note)
                #expect(PreviewStrings.text("monitor.queues.truncated", language: language) != english.truncated, note)
                #expect(PreviewStrings.text("queues.resource.empty", language: language) != english.empty, note)
                // The remote waits are the Studio's, never "this Mac's".
                #expect(PreviewStrings.text("monitor.queues.resource.subtitle", language: language)
                    != PreviewStrings.text("queues.resource.subtitle", language: language), note)
            }
            // VoiceOver hears each stale runner's mark with its age, and the waits section's state with its reason.
            for queue in staleQueues.merge {
                let mark = try #require(QueuesView.staleMark(queue, language: language), note)
                #expect(mark.contains(ResourceText.age(40, language: language)), note)
                #expect(QueuesView.accessibilityText(queue, language: language).contains(mark), note)
            }
            let waits = try #require(SourceState.waits(staleQueues, language: language), note)
            #expect(waits.kind == .lastKnown && waits.ageSeconds == 40, note)
            #expect(waits.spoken("queues.resource.title", language: language).contains(QueuesView.reason("stale", language: language)), note)
            // The pictures draw: unknown, empty and stale, in every language.
            // A still with queues is drawn taller, so the slots, runners and waits fit whole; one without keeps the standard size.
            for content in [MonitorContent(.unavailable(.unreachable), studio: studio), MonitorContent(.connected(snapshot), studio: studio), stale] {
                let picture = try #require(NSBitmapImageRep(data: try MonitorCapture.png(content, language: language)), note)
                let size = content.queues == nil ? CaptureSize.standard : MonitorCapture.queuesSize
                #expect(picture.pixelsWide == size.width && picture.pixelsHigh == size.height, note)
            }
        }
        #expect(stale.queues?.merge.allSatisfy { $0.lastKnown && $0.state == "unknown" && $0.heldPlaces == nil } == true)
        #expect(MonitorContent(.connected(snapshot), studio: studio).queues?.waits.isEmpty == true)
    }

    @Test func agingKeepsWhatWasUnknownUnknownAndAgesWhatWasKept() throws {
        let (resources, queues) = try studioQueues()
        var mixed = queues
        mixed.merge[1] = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [
            RunnerObservation(owner: "lvla", publication: nil, reason: "publication_missing", ageSeconds: nil)]).merge[0]
        let published = try #require(MonitorPublisher.queues(mixed, resources: resources))
        let aged = published.lastKnown(after: 30)
        #expect(aged.runners[0].lastKnown && aged.runners[0].reason == "stale" && aged.runners[0].ageSeconds == 30)
        #expect(aged.runners[0].heldPlaces == nil && published.runners[0].heldPlaces == ["slot-3", "gate"])
        #expect(aged.runners[1] == published.runners[1])
        #expect(aged.waits.lastKnown && aged.waits.state == "unknown" && aged.waits.ageSeconds == 30)
        #expect(aged.waits.tickets[0].ageSeconds == published.waits.tickets[0].ageSeconds.map { $0 + 30 })
        // Aged again it grows older from what it was, and never becomes current.
        let older = aged.lastKnown(after: 10)
        #expect(older.runners[0].ageSeconds == 40 && older.waits.ageSeconds == 40 && older.waits.reason == "stale")
        // Waits the Studio could not read and kept nothing of stay unknown, with no age.
        var unread = published; unread.waits.state = "unknown"; unread.waits.reason = "adapterFailed"; unread.waits.lastKnown = false
        #expect(unread.lastKnown(after: 30).waits == unread.waits)
        // A snapshot with no numbered pool still ages its queues.
        let bare = MonitorSnapshot(version: MonitorWire.version, studio: studio, generation: life, revision: 1, numbered: nil, queues: published)
        #expect(bare.lastKnown(after: 5).queues?.runners[0].ageSeconds == 5 && bare.lastKnown(after: 5).numbered == nil)
    }

    @Test func thePublicationIsBoundedAndWithholdsPathsAndProcesses() throws {
        let (resources, queues) = try studioQueues()
        // A holder naming a path is withheld; a gate place's id is sent as `gate`; any other label is sent bounded.
        var wait = queues.waits[0]
        wait = QueuesContent.Wait(id: wait.id, kind: wait.kind, lane: wait.lane, pool: wait.pool, lanePosition: wait.lanePosition, ahead: wait.ahead,
                                  ageSeconds: wait.ageSeconds, workload: wait.workload, alsoNeeds: wait.alsoNeeds, admission: wait.admission,
                                  state: wait.state, liveness: wait.liveness, reason: "waits on ~/secret", reasonSource: "recorded",
                                  holders: ["verify-app.sh /Users/someone/repo", "slot-gate-86593", String(repeating: "x", count: 300)],
                                  processID: 86606, processStart: "then")
        var withPaths = queues; withPaths.waits = [wait]
        let sent = try #require(MonitorPublisher.queues(withPaths, resources: resources)).waits.tickets[0]
        #expect(sent.holders.count == 2 && sent.holders[0] == "gate" && sent.holders[1].count == MonitorWire.mostLabelCharacters)
        #expect(sent.reason == nil && sent.reasonSource == "recorded")

        // More than one snapshot carries is cut, said to be cut, and still fits in one reply.
        let long = (1...40).map { "slice/" + String(repeating: "b", count: 150) + String($0) }
        var many = queues
        let big = try runner("prose-landing.json") {
            $0["items"] = long.enumerated().map { index, branch in
                ["branch": branch, "submitted_commit": String(repeating: "a", count: 40), "member": true, "state": "queued",
                 "detail": "", "position": index + 1] as [String: Any]
            }
            $0["membership"] = ["complete": true, "observed_at": 1100, "refs": Dictionary(uniqueKeysWithValues: long.map { ($0, String(repeating: "a", count: 40)) })]
            $0["waiting"] = long
            $0["held"] = long.map { ["branch": $0, "behind": $0] }
            $0["last_red"] = ["batch": "batch-0", "at": 1095, "failing_tests": long, "rejected": long[0]]
        }
        many.merge = (0..<12).map { index in
            QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [RunnerObservation(
                owner: "runner-\(index)", publication: big.publication, reason: nil, ageSeconds: 0)]).merge[0]
        }
        many.waits = Array(repeating: QueuesContent.Wait(id: "t", kind: "resource", lane: "q", pool: "numbered", lanePosition: 1, ahead: 0,
                                                         ageSeconds: 1, workload: "build", alsoNeeds: nil, admission: "slot", state: "waiting",
                                                         liveness: "live", reason: nil, reasonSource: "not_recorded",
                                                         holders: Array(repeating: String(repeating: "h", count: 200), count: 20)), count: 40)
        let bytes = try wire(PublishedReading(generation: life, revision: 1, resources: resources, queues: many))
        #expect(bytes.count <= MonitorWire.mostReplyBytes)
        let shown = remote(bytes)
        let content = try #require(shown.queues)
        #expect(shown.queuesTruncated && content.merge.count == MonitorWire.mostRunners && content.waits.count == MonitorWire.mostWaits)
        #expect(content.merge[0].items.count == MonitorWire.mostBranches && content.merge[0].lastRed?.failingTests.count == MonitorWire.mostFailingTests)
        #expect(content.waits[0].holders.count == MonitorWire.mostHolders)
        #expect(content.merge[0].items[0].branch.count == MonitorWire.mostLabelCharacters)
        // A snapshot that fits says nothing was cut.
        #expect(!remote(try wire(PublishedReading(generation: life, revision: 1, resources: resources, queues: queues))).queuesTruncated)
    }

    @Test func theLoopbackServiceTakesRunnerPublicationsOnlyAsAbsoluteFiles() throws {
        let base = ["--monitor-serve", "/v/viewers.json", "--observe-snapshot", "/v/studio.json", "--pools-snapshot", "/v/pools.json"]
        #expect(try MonitorServe.parse(base)?.runnerSnapshots == [])
        let two = try MonitorServe.parse(base + ["--runner-snapshot", "/v/a.json", "--runner-snapshot", "/v/b.json"])
        #expect(two?.runnerSnapshots.map(\.path) == ["/v/a.json", "/v/b.json"] && two?.poolsSnapshot.path == "/v/pools.json")
        #expect(throws: PreviewError.self) { try MonitorServe.parse(base + ["--runner-snapshot", "relative.json"]) }
        #expect(throws: PreviewError.self) { try MonitorServe.parse(base + ["--runner-snapshot"]) }
        let nine = (0...MonitorServe.mostRunnerSnapshots).flatMap { ["--runner-snapshot", "/v/\($0).json"] }
        #expect(throws: PreviewError.self) { try MonitorServe.parse(base + nine) }
    }
}
