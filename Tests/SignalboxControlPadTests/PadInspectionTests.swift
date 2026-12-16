import Foundation
import SignalboxCore
import SwiftUI
import Testing
import UIKit
@testable import SignalboxControlPad

// S-90: a touch opens Studio work and its result. These run hosted in the iPad app over the fixture Studio, which publishes
// one job holding slot 1 with a partial result, and one ticket waiting for a slot. Every reading is a value built here; no
// test touches a screen, reads a real Studio or waits for time.
//
// `SIGNALBOX_PAD_CAPTURES` (passed to the runner as `TEST_RUNNER_SIGNALBOX_PAD_CAPTURES`) names a folder for the journey's
// captures; without it they are drawn and checked but not written.

private let languages = ["en", "es", "de", "fr", "ja"]
private let studio = PadFixture.studio
private let job = PadFixture.job
private let heldSlot = "build:1"
private let freeSlot = "build:2"

private func reading(_ snapshot: MonitorSnapshot = PadFixture.snapshot) -> MonitorContent { MonitorContent(.connected(snapshot), studio: studio) }
/// The fixture's snapshot with other jobs and, optionally, other slots, as a later reading.
private func later(jobs: [MonitorJob], slots: [MonitorSlot]? = nil) -> MonitorSnapshot {
    let base = PadFixture.snapshot
    let pool = base.numbered.map { MonitorPool(id: $0.id, state: $0.state, ageSeconds: $0.ageSeconds, capacity: $0.capacity, slots: slots ?? $0.slots, truncated: false) }
    return MonitorSnapshot(version: base.version, studio: base.studio, generation: base.generation, revision: base.revision + 1, numbered: pool,
                           jobs: MonitorJobs(lastKnown: false, resultsPublished: true, rows: jobs, truncated: false), queues: base.queues)
}
/// Another job holding the same slot, under another stable key.
private var otherJob: MonitorJob {
    MonitorJob(id: "5a1d0c0e0090f2y8", host: job.host, provenance: "supplied", detail: nil, repository: "moon-cola", run: nil, branch: nil,
               submittedCommit: nil, candidateCommit: nil, candidateTree: nil, stage: "testing", label: "other build", heldSlots: [heldSlot],
               items: [], itemCount: 0, resultState: "unknown", result: nil)
}
private func capture(_ name: String, _ data: Data) throws {
    guard let folder = ProcessInfo.processInfo.environment["SIGNALBOX_PAD_CAPTURES"], !folder.isEmpty else { return }
    let url = URL(fileURLWithPath: folder, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try data.write(to: url.appendingPathComponent(name))
}
/// The height a view takes at a width, as UIKit lays it out.
@MainActor private func height<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize = .large) -> CGFloat {
    UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
}
private func detail(_ navigation: PadNavigation, _ content: MonitorContent, language: String = "en") throws -> PadDetailContent {
    PadDetailContent(route: try #require(navigation.route), source: try #require(navigation.source), reading: content, language: language)
}

@MainActor struct PadInspectionTests {
    @Test func touchSizedControlsOpenTheStableJobFromASlotOrTheJobListAndReturnToItAfterBack() throws {
        let content = reading()
        var navigation = PadNavigation()
        #expect(navigation.route == nil && navigation.source == nil && navigation.slotSelection == nil)

        // The held slot opens the job whose held slots name it, by the job's stable key.
        navigation.open(.slot(heldSlot), in: content)
        #expect(navigation.route == .job(job.id) && navigation.source == .slot(heldSlot))
        let opened = try detail(navigation, content)
        guard case .job(let shown) = opened.body else { Issue.record("a held slot opened \(opened.body)"); return }
        #expect(shown.job.id == job.id && opened.origin == "Opened from slot 1" && opened.back == "Back to slot 1")
        // Back returns to the dashboard with the touched slot still the selection, ringed on its tile.
        navigation.back()
        #expect(navigation.route == nil && navigation.source == .slot(heldSlot) && navigation.slotSelection?.key == heldSlot)
        #expect(navigation.selectedJob == nil)

        // A row of the job list opens the same job; back leaves that row selected.
        navigation.open(.job(job.id), in: content)
        #expect(navigation.route == .job(job.id) && navigation.selectedJob == job.id && navigation.slotSelection == nil)
        #expect(try detail(navigation, content).back == "Back to Studio jobs")
        navigation.back()
        #expect(navigation.route == nil && navigation.selectedJob == job.id)

        // A slot no job holds opens the place itself, which says it is free; a held slot with no job says none is linked.
        navigation.open(.slot(freeSlot), in: content)
        #expect(navigation.route == .slot(freeSlot))
        guard case .place(let tile, let note) = try detail(navigation, content).body else { Issue.record("a free slot opened no place"); return }
        #expect(tile.id == "2" && note == "pools.tile.free")
        let unjoined = reading(later(jobs: []))
        navigation.open(.slot(heldSlot), in: unjoined)
        #expect(navigation.route == .slot(heldSlot))
        guard case .place(_, let held) = try detail(navigation, unjoined).body else { Issue.record("an unjoined slot opened no place"); return }
        #expect(held == "inspector.selection.noJob")

        // The controls are at least a touch high: a slot tile, which is drawn shorter, and a job row.
        #expect(SlotTile.height < PadTouch.minimum && PadTouch.minimum >= 44)
        let tile0 = try #require(content.tiles.first)
        #expect(height(PadSlotCell(tile: tile0), width: SlotTile.minimumWidth * 2) >= PadTouch.minimum)
        #expect(height(PadJobRow(job: job, resultsPublished: true, selected: false), width: 375) >= PadTouch.minimum)
        #expect(height(PadJobInspector(content: opened), width: 375) > PadTouch.minimum)

        // A resource wait has no job identity on the wire: it is drawn in the queues, apart from the runners, and opens nothing.
        let dashboard = PadDashboardContent(content)
        #expect(dashboard.waitLines.count == 1 && dashboard.waitLines[0].contains("fixture build"))
        #expect(dashboard.runnerLines == [QueuesView.reason("not_configured")])
    }

    @Test func aWidthChangeKeepsTheSelectionAndALostJobShowsUnavailableWithoutPickingAnother() throws {
        let content = reading()
        let navigator = PadNavigator(width: .regular)
        navigator.open(.slot(heldSlot), in: content)
        // Regular: the detail stands beside the dashboard, so nothing is pushed.
        #expect(navigator.path.isEmpty && navigator.navigation.route == .job(job.id))
        // Narrow: the same detail is pushed on the stack.
        navigator.width = .narrow
        #expect(navigator.path == [.job(job.id)] && navigator.navigation.source == .slot(heldSlot))
        // Regular again: still open, and an empty path the stack reports on the way does not close it.
        navigator.width = .regular
        navigator.setPath([])
        #expect(navigator.path.isEmpty && navigator.navigation.route == .job(job.id))
        // Only a narrow stack's pop goes back, and it keeps the selection.
        navigator.width = .narrow
        navigator.setPath([])
        #expect(navigator.navigation.route == nil && navigator.navigation.source == .slot(heldSlot) && navigator.path.isEmpty)

        // The selected job leaves the reading: its detail says the Studio no longer publishes it, and the job now holding the
        // same slot is not opened in its place.
        var navigation = PadNavigation()
        navigation.open(.slot(heldSlot), in: content)
        let moved = reading(later(jobs: [otherJob]))
        #expect(try detail(navigation, moved).body == .gone(key: "monitor.job.gone"))
        #expect(navigation.route == .job(job.id))
        // The job comes back: the same detail shows it again.
        guard case .job(let back) = try detail(navigation, content).body else { Issue.record("the returning job was not shown"); return }
        #expect(back.job.id == job.id)
        // No reading at all: the jobs are unknown, and the detail is marked as the dashboard is.
        let unreachable = PadDetailContent(route: .job(job.id), source: .slot(heldSlot), reading: MonitorContent(.unavailable(.unreachable), studio: studio))
        #expect(unreachable.body == .unknown(key: "monitor.jobs.unknown") && unreachable.mark == "Studio unreachable")
        // A kept reading shows the job, marked last known in the detail as on the dashboard.
        let kept = PadDetailContent(route: .job(job.id), source: .job(job.id), reading: MonitorContent(.lastKnown(PadFixture.snapshot, .unreachable), studio: studio))
        guard case .job(let stale) = kept.body else { Issue.record("a kept reading lost the job"); return }
        #expect(stale.lastKnown && kept.mark == PreviewStrings.text("monitor.state.lastKnown") && kept.spoken.contains(kept.mark ?? "-"))
        // A selected slot that leaves the reading says so; a reading with no slots says they are unknown.
        var place = PadNavigation()
        place.open(.slot(freeSlot), in: content)
        let shrunk = reading(later(jobs: [job], slots: Array(PadFixture.snapshot.numbered!.slots.prefix(1))))
        #expect(try detail(place, shrunk).body == .gone(key: "pad.slot.gone"))
        #expect(try detail(place, MonitorContent(.connecting, studio: studio)).body == .unknown(key: "monitor.slots.unknown"))
    }

    @Test func theResultReportsStudioProvenanceAndLargeTextAndVoiceOverExposeTheRouteStateAndReturn() throws {
        var navigation = PadNavigation()
        navigation.open(.slot(heldSlot), in: reading())
        let opened = try detail(navigation, reading())
        guard case .job(let shown) = opened.body else { Issue.record("no job"); return }
        // The result is the Studio's, named by the Studio this viewer trusted, with its verdict apart from both hosts' shares.
        #expect(shown.showsProof && shown.studioName == "Fixture Studio" && shown.studioID == "5a1d0c0e")
        #expect(shown.verdictKey == "gate.verdict.unableToVerify")
        #expect(shown.shares.map(\.key) == ["monitor.share.studio", "monitor.share.other"])
        #expect(shown.shares.map(\.stateKey) == ["monitor.share.state.complete", "monitor.share.state.incomplete"])
        // A partial return stays incomplete: tests passed is not established, and nothing past it is.
        #expect(shown.claims.map(\.state) == ["unknown", "notEstablished", "notEstablished", "notEstablished"])

        // VoiceOver hears where the detail came from, the Studio's provenance and verdict, both shares, and the return.
        let spoken = opened.spoken
        for part in ["Opened from slot 1", "Recorded by Fixture Studio (5a1d0c0e)", PreviewStrings.text("gate.verdict.unableToVerify"),
                     "Studio's share: Complete", "Other Mac's share: Incomplete"] {
            #expect(spoken.contains(part), "\(part) is not spoken")
        }
        #expect(opened.mark == nil && opened.back == "Back to slot 1")

        // Larger text keeps every line of the detail and of the job row, wrapping rather than cutting.
        let large = try PadCapture.detail(opened, width: 375)
        let largest = try PadCapture.detail(opened, width: 375, size: .accessibility3)
        #expect(largest.height > large.height)
        #expect(height(PadJobRow(job: job, resultsPublished: true, selected: true), width: 375, size: .accessibility3)
                > height(PadJobRow(job: job, resultsPublished: true, selected: true), width: 375))
        // What is spoken does not depend on the text size: it is made from the reading alone.
        #expect(PadDetailContent(route: .job(job.id), source: .slot(heldSlot), reading: reading()).spoken == spoken)
    }

    @Test func aNavigationJourneyIsDrawnAtRegularWidthAndAtNarrowWidthWithLargeText() throws {
        let content = PadDashboardContent(reading(), language: "en", fixture: true)
        var navigation = PadNavigation()
        // Regular: the dashboard, then the held slot's job beside it, then back with the slot still ringed.
        let before = try PadCapture.png(content, width: 1024, appearance: .dark)
        navigation.open(.slot(heldSlot), in: content.reading)
        let open = try PadCapture.png(content, width: 1024, appearance: .dark, navigation: navigation)
        navigation.back()
        let after = try PadCapture.png(content, width: 1024, appearance: .dark, navigation: navigation)
        #expect(open.data != before.data && after.data != open.data && after.data != before.data)
        try capture("journey-regular-1-dashboard.png", before.data)
        try capture("journey-regular-2-open.png", open.data)
        try capture("journey-regular-3-back.png", after.data)

        // Narrow with the largest text: the job row is touched, its detail is pushed whole, and back marks the row.
        var narrow = PadNavigation()
        let dashboard = try PadCapture.png(content, width: 375, appearance: .dark, size: .accessibility3)
        narrow.open(.job(job.id), in: content.reading)
        let pushed = try PadCapture.detail(try detail(narrow, content.reading), width: 375, appearance: .dark, size: .accessibility3)
        // The narrow layout never draws the detail beside the dashboard: it is pushed on the stack instead.
        let beside = try PadCapture.png(content, width: 375, appearance: .dark, size: .accessibility3, navigation: narrow)
        narrow.back()
        let returned = try PadCapture.png(content, width: 375, appearance: .dark, size: .accessibility3, navigation: narrow)
        #expect(beside.height == returned.height && pushed.height > 200 && returned.data != dashboard.data)
        try capture("journey-narrow-ax3-1-dashboard.png", dashboard.data)
        try capture("journey-narrow-ax3-2-detail.png", pushed.data)
        try capture("journey-narrow-ax3-3-back.png", returned.data)
    }

    @Test func everyDetailAndUnavailableLabelIsTranslated() throws {
        let content = reading()
        var details: [PadDetailContent] = []
        for (route, source) in [(PadRoute.job(job.id), PadSource.slot(heldSlot)), (.job(job.id), .job(job.id)), (.slot(freeSlot), .slot(freeSlot))] {
            details.append(PadDetailContent(route: route, source: source, reading: content))
        }
        details.append(PadDetailContent(route: .slot(heldSlot), source: .slot(heldSlot), reading: reading(later(jobs: []))))
        details.append(PadDetailContent(route: .job(job.id), source: .job(job.id), reading: reading(later(jobs: [otherJob]))))
        details.append(PadDetailContent(route: .slot(freeSlot), source: .slot(freeSlot), reading: reading(later(jobs: [], slots: Array(PadFixture.snapshot.numbered!.slots.prefix(1))))))
        details.append(PadDetailContent(route: .job(job.id), source: .slot(heldSlot), reading: MonitorContent(.unavailable(.unreachable), studio: studio)))
        details.append(PadDetailContent(route: .slot(heldSlot), source: .slot(heldSlot), reading: MonitorContent(.connecting, studio: studio)))
        var keys = Set(details.flatMap(\.keys))
        keys.formUnion(PadDashboardContent(content).keys)
        keys.formUnion(PadDashboardContent(MonitorContent(.connecting, studio: studio)).keys)
        keys.formUnion(["pad.slot.title", "queues.merge.title", "queues.resource.title", "queues.resource.empty"])
        for key in ["pad.route.slot", "pad.route.jobs", "pad.back.slot", "pad.back.jobs", "pad.slot.gone", "pad.slot.open", "monitor.job.gone",
                    "monitor.jobs.unknown", "monitor.slots.unknown", "monitor.queues.unknown", "monitor.result.linked", "inspector.selection.noJob"] {
            #expect(keys.contains(key), "\(key) is not drawn by any state")
        }
        for key in keys.sorted() {
            let english = PreviewStrings.text(key, language: "en")
            #expect(english != key, "\(key) has no English text in the iPad app")
            for language in languages.dropFirst() {
                let translated = PreviewStrings.text(key, language: language)
                #expect(translated != key && !translated.isEmpty, "\(key) has no \(language) text in the iPad app")
            }
        }
        // The route and the return name the slot in every language, and the detail is spoken whole in each.
        for language in languages {
            let opened = PadDetailContent(route: .job(job.id), source: .slot(heldSlot), reading: content, language: language)
            #expect(opened.origin.contains("1") && opened.back.contains("1") && !opened.origin.contains("%"))
            #expect(opened.spoken.contains("Fixture Studio") && opened.spoken.contains(opened.origin))
            let gone = PadDetailContent(route: .job(job.id), source: .job(job.id), reading: reading(later(jobs: [])), language: language)
            #expect(gone.spoken.contains(PreviewStrings.text("monitor.job.gone", language: language)))
        }
    }
}
