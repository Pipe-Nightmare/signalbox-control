import Foundation
import SignalboxCore
import SwiftUI
import Testing
import UIKit
@testable import SignalboxControlPad

// S-90, S-131: a touch opens Studio work and its result. Since S-131 a place opens its details as the Mac's board does, and the
// Studio's jobs open from the board's "Jobs and results" row; each job opens the result the Studio recorded for it, kept by the
// job's stable key. These run hosted in the iPad app over the fixture Studio. Every reading is a value built here; no test touches
// a screen, reads a real Studio or waits for time.
//
// `SIGNALBOX_PAD_CAPTURES` (passed to the runner as `TEST_RUNNER_SIGNALBOX_PAD_CAPTURES`) names a folder for the pages' captures;
// without it they are drawn and checked but not written.

private let languages = ["en", "es", "de", "fr", "ja"]
private let studio = PadFixture.studio
private let job = PadFixture.job

private func reading(_ snapshot: MonitorSnapshot = PadFixture.snapshot) -> MonitorContent { MonitorContent(.connected(snapshot), studio: studio) }
/// The fixture's snapshot with other jobs, as a later reading.
private func later(jobs: [MonitorJob]) -> MonitorSnapshot {
    var snapshot = PadFixture.snapshot
    snapshot.jobs = MonitorJobs(lastKnown: false, resultsPublished: true, rows: jobs, truncated: false)
    let slots = (snapshot.numbered?.slots ?? []).map { slot in
        var kept = slot
        kept.job = jobs.contains { $0.id == slot.job } ? slot.job : nil
        return kept
    }
    snapshot.numbered?.slots = slots
    return snapshot
}
/// Another job holding the same place, under another stable key.
private var otherJob: MonitorJob {
    MonitorJob(id: "5a1d0c0e0090f2y8", host: job.host, provenance: "supplied", detail: nil, repository: "moon-cola", run: nil, branch: nil,
               submittedCommit: nil, candidateCommit: nil, candidateTree: nil, stage: "testing", label: "other build", heldSlots: job.heldSlots,
               items: [], itemCount: 0, resultState: "unknown", result: nil)
}
private func capture(_ name: String, _ data: Data) throws {
    guard let folder = ProcessInfo.processInfo.environment["SIGNALBOX_PAD_CAPTURES"], !folder.isEmpty else { return }
    let url = URL(fileURLWithPath: folder, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try data.write(to: url.appendingPathComponent(name))
}

@MainActor struct PadInspectionTests {
    @Test func aPlaceOpensItsOwnJobAndALostJobShowsUnavailableWithoutPickingAnother() throws {
        let content = reading()
        var navigation = PadNavigation()
        #expect(navigation.selection == nil && navigation.source == nil && navigation.path(.narrow).isEmpty)
        // The held place's details name the job linked to it alone, by the job's stable key; a free place's name none.
        navigation.select(PadFixture.key(1), in: CardContent.viewer(content))
        let board = PadDashboardContent(content)
        #expect(PadBoard.detail(board, navigation: navigation)?.jobs.map(\.id) == [job.id])
        navigation.select(PadFixture.key(5), in: CardContent.viewer(content))
        let free = try #require(PadBoard.detail(board, navigation: navigation))
        #expect(free.jobs.isEmpty && free.kind == .free)

        // The selected job leaves the reading: its page says the Studio no longer publishes it, and the job now holding the same
        // place is not opened in its place.
        navigation.open(job: job.id)
        #expect(PadDetailContent(job: job.id, reading: reading(later(jobs: [otherJob]))).body == .gone(key: "monitor.job.gone"))
        // The job comes back: the same page shows it again.
        guard case .job(let back) = PadDetailContent(job: job.id, reading: content).body else { Issue.record("the returning job was not shown"); return }
        #expect(back.job.id == job.id)
        // No reading at all: the jobs are unknown, and the page is marked as the board is.
        let unreachable = PadDetailContent(job: job.id, reading: MonitorContent(.unavailable(.unreachable), studio: studio))
        #expect(unreachable.body == .unknown(key: "monitor.jobs.unknown") && unreachable.mark == "Studio unreachable")
        // A kept reading shows the job, marked last known on the page as on the board.
        let kept = PadDetailContent(job: job.id, reading: MonitorContent(.lastKnown(PadFixture.snapshot, .unreachable), studio: studio))
        guard case .job(let stale) = kept.body else { Issue.record("a kept reading lost the job"); return }
        #expect(stale.lastKnown && kept.mark == PreviewStrings.text("monitor.state.lastKnown") && kept.spoken.contains(kept.mark ?? "-"))
        // A selected place that leaves the reading closes: nothing else is selected in its place.
        var place = PadNavigation()
        place.select(PadFixture.key(6), in: CardContent.viewer(content))
        var shrunk = PadFixture.snapshot
        shrunk.numbered?.slots = Array(PadFixture.snapshot.numbered?.slots.prefix(4) ?? [])
        place.follow(CardContent.viewer(reading(shrunk)))
        #expect(place.selection == nil && place.path(.narrow).isEmpty)
    }

    @Test func theResultReportsStudioProvenanceAndLargeTextAndVoiceOverExposeIt() throws {
        let opened = PadDetailContent(job: job.id, reading: reading())
        guard case .job(let shown) = opened.body else { Issue.record("no job"); return }
        // The result is the Studio's, named by the Studio this viewer trusted, with its verdict apart from both hosts' shares.
        #expect(shown.showsProof && shown.studioName == "Fixture Studio" && shown.studioID == "5a1d0c0e")
        #expect(shown.verdictKey == "gate.verdict.unableToVerify")
        #expect(shown.shares.map(\.key) == ["monitor.share.studio", "monitor.share.other"])
        #expect(shown.shares.map(\.stateKey) == ["monitor.share.state.complete", "monitor.share.state.incomplete"])
        // A partial return stays incomplete: tests passed is not established, and nothing past it is.
        #expect(shown.claims.map(\.state) == ["unknown", "notEstablished", "notEstablished", "notEstablished"])

        // VoiceOver hears the Studio's provenance and verdict and both shares.
        let spoken = opened.spoken
        for part in ["Recorded by Fixture Studio (5a1d0c0e)", PreviewStrings.text("gate.verdict.unableToVerify"),
                     "Studio's share: Complete", "Other Mac's share: Incomplete"] {
            #expect(spoken.contains(part), "\(part) is not spoken")
        }
        #expect(opened.mark == nil)
        // What is spoken does not depend on the text size: it is made from the reading alone.
        #expect(PadDetailContent(job: job.id, reading: reading()).spoken == spoken)
        // The list a narrow window pushes and the result under it, at the largest text, each whole.
        let content = PadDashboardContent(reading())
        let list = try PadCapture.page(.jobs, content: content, width: 375, appearance: .light, textSize: .accessibility3)
        let result = try PadCapture.page(.job(job.id), content: content, width: 375, appearance: .light, textSize: .accessibility3)
        #expect(list.height > 200 && result.height > list.height)
        try capture("page-jobs-375-accessibility3-light.png", list.data)
        try capture("page-job-375-accessibility3-light.png", result.data)
    }

    @Test func everyPageAndUnavailableLabelIsTranslated() throws {
        let content = reading()
        var pages = [PadDetailContent(job: job.id, reading: content),
                     PadDetailContent(job: job.id, reading: reading(later(jobs: [otherJob]))),
                     PadDetailContent(job: job.id, reading: MonitorContent(.unavailable(.unreachable), studio: studio))]
        pages.append(PadDetailContent(job: PadFixture.mergeJob.id, reading: content))
        var keys = Set(pages.flatMap(\.keys))
        keys.formUnion(["monitor.jobs.lastKnown", "monitor.jobs.truncated", "monitor.jobs.none", "monitor.job.open", "monitor.result.title"])
        for key in ["monitor.job.gone", "monitor.jobs.unknown", "monitor.result.linked"] {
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
        // The page is spoken whole in each language.
        for language in languages {
            let opened = PadDetailContent(job: job.id, reading: content, language: language)
            #expect(opened.spoken.contains("Fixture Studio"))
            let gone = PadDetailContent(job: job.id, reading: reading(later(jobs: [])), language: language)
            #expect(gone.spoken.contains(PreviewStrings.text("monitor.job.gone", language: language)))
        }
    }
}
