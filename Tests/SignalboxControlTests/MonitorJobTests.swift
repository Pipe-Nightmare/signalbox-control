import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// S-87: a remote job opens its Studio-recorded result. Each reading goes through the S-83 published-reading seam,
// `MonitorPublisher.snapshot`, and crosses the wire as JSON before the viewer reads it. The jobs are inspector rows as the
// Studio shows them (S-03) and the results are what the Studio recorded of a returned gate (S-11), both invented here.

private let languages = ["en", "es", "de", "fr", "ja"]
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private func fixture(_ name: String) -> URL { repository.appendingPathComponent("Tests/Fixtures/" + name) }

private let studio = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0087-4000-8000-0000000000A1")!, name: "Jobs Studio")
private let life = UUID(uuidString: "5A1D0C0E-0087-4000-8000-0000000000E1")!
private func run(_ n: Int) -> UUID { UUID(uuidString: String(format: "5A1D0C0E-0087-4000-8000-%012d", n))! }
private func hash(_ pair: String) -> String { String(repeating: pair, count: 20) }

/// One inspector row as the Studio's own window holds it.
private func row(_ n: Int?, tree: String?, host: String = "5a1d0c0e", provenance: String = "supplied", detail: String? = nil,
                 label: String? = nil, branch: String? = "slice/41-pour", title: String? = "Pour the first glass") -> JobInspectorContent.Row {
    let runID = n.map { run($0).uuidString.lowercased() }
    return JobInspectorContent.Row(
        id: "run|\(host)|\(runID ?? "-")|moon-cola|\(tree ?? "-")", host: host, provenance: provenance, provenanceDetail: detail,
        sourceRevision: nil, repository: n == nil ? nil : "moon-cola", runID: runID, branch: branch, submittedCommit: hash("1a"),
        candidateCommit: hash("1a"), candidateTree: tree, stage: "testing", leaseLabel: label, heldSlots: ["numbered:slot-1"],
        members: [.init(repository: "moon-cola", branch: branch, submittedCommit: hash("1a"),
                        items: [.init(repository: "moon-cola", kind: "slice", id: "S-41", title: title, sourceRevision: hash("5e"))])],
        itemCount: 1, isLastKnown: false)
}
private func part(_ name: String, studio: Bool, _ state: String, executed: Int = 10, failed: Int = 0, skipped: Int = 0) -> RecordedResult.Partition {
    RecordedResult.Partition(partition: name, studio: studio, state: state, executed: executed, failed: failed, skipped: skipped)
}
private func recorded(_ n: Int, tree: String, verdict: Int = 0, partitions: [RecordedResult.Partition]? = nil,
                      issues: [RecordedResult.Issue] = []) -> RecordedResult {
    RecordedResult(run: run(n), candidateTree: tree, plan: "unit", verdict: verdict,
                   partitions: partitions ?? [part("residual", studio: true, "complete", executed: 41), part("remote-1", studio: false, "complete", executed: 39, skipped: 2)],
                   issues: issues, reportDigest: verdict == 0 ? hash("7e") + String(repeating: "7e", count: 12) : nil)
}
/// The viewer's content after the reading crossed the wire as the listener sends it.
private func shown(_ rows: [JobInspectorContent.Row], results: [RecordedResult]?, lastKnown: Bool = false,
                   language: String = "en") throws -> MonitorContent {
    let snapshot = MonitorPublisher.snapshot(PublishedReading(generation: life, revision: 1, resources: nil,
                                                              jobs: JobInspectorContent([], lastKnown: lastKnown).with(rows), results: results),
                                             studio: studio)
    let wire = try JSONEncoder().encode(MonitorReply(snapshot))
    let read = try #require(try JSONDecoder().decode(MonitorReply.self, from: wire).snapshot)
    return MonitorContent(.connected(read), studio: studio, language: language)
}
private func detail(_ content: MonitorContent, _ index: Int) throws -> MonitorJobDetailContent {
    let job = try #require(content.jobs?[index])
    return try #require(MacMonitorView.detail(content, job: job.id))
}

extension JobInspectorContent {
    /// This content with these rows, as the service holds it.
    func with(_ rows: [Row]) -> JobInspectorContent { var copy = self; copy.rows = rows; return copy }
}

@MainActor struct MonitorJobTests {

    // MARK: Shares and verdict

    @Test func bothHostSharesOfOneRunStayApartFromTheStudioVerdictAndAPartialReturnStaysIncomplete() throws {
        // The same run as the Studio holds it and as the other Mac holds it: two jobs, one recorded result for both.
        let both = try shown([row(1, tree: hash("a1")), row(1, tree: hash("a1"), host: "bbbbbbbb")], results: [recorded(1, tree: hash("a1"))])
        let studioJob = try detail(both, 0), otherJob = try detail(both, 1)
        #expect(studioJob.job.id != otherJob.job.id && studioJob.job.host == "5a1d0c0e" && otherJob.job.host == "bbbbbbbb")
        #expect(studioJob.job.result == otherJob.job.result && studioJob.showsProof && otherJob.showsProof)
        // Each host's share is its own line, apart from the Studio verifier's verdict.
        #expect(studioJob.shares.map(\.key) == ["monitor.share.studio", "monitor.share.other"])
        #expect(studioJob.shares.map(\.stateKey) == ["monitor.share.state.complete", "monitor.share.state.complete"])
        #expect(studioJob.shares.map(\.share.executed) == [41, 39] && studioJob.shares.map(\.share.skipped) == [0, 2])
        #expect(studioJob.verdictKey == "gate.verdict.complete")
        #expect(studioJob.claims.map(\.state) == ["yes", "notEstablished", "notEstablished", "notEstablished"])

        // The other Mac's share never came back whole: that share is incomplete and nothing claims tests passed.
        let partial = try detail(try shown([row(4, tree: hash("d4"))], results: [recorded(4, tree: hash("d4"), verdict: 2,
            partitions: [part("residual", studio: true, "complete"), part("remote-1", studio: false, "unableToVerify", executed: 0)],
            issues: [.init(family: "missing", source: "verifier", code: "missing_partition", partition: "remote-1")])]), 0)
        #expect(partial.showsProof && partial.verdictKey == "gate.verdict.unableToVerify")
        #expect(partial.shares.map(\.stateKey) == ["monitor.share.state.complete", "monitor.share.state.incomplete"])
        #expect(partial.shares[1].share.complete == 0 && partial.shares[1].share.partitions == 1)
        #expect(partial.claims.first?.state == "unknown" && partial.notices.map(\.code) == ["missing_partition"])

        // A verdict that says complete while a share is not covered still does not show tests passed.
        let disagreeing = try detail(try shown([row(5, tree: hash("e5"))], results: [recorded(5, tree: hash("e5"), verdict: 0,
            partitions: [part("residual", studio: true, "complete"), part("remote-1", studio: false, "unableToVerify")])]), 0)
        #expect(disagreeing.verdictKey == "gate.verdict.complete" && disagreeing.claims.first?.state == "unknown")

        // A failed share fails, and a failed verdict says so; a gate pass, landing and acceptance are never established here.
        let failed = try detail(try shown([row(6, tree: hash("f6"))], results: [recorded(6, tree: hash("f6"), verdict: 1,
            partitions: [part("residual", studio: true, "complete"), part("remote-1", studio: false, "failed", failed: 2)])]), 0)
        #expect(failed.shares.map(\.share.state) == ["complete", "failed"] && failed.shares[1].share.failed == 2)
        #expect(failed.claims.map(\.state) == ["failed", "notEstablished", "notEstablished", "notEstablished"])

        // A result with only the Studio's share shows only that share.
        let local = try detail(try shown([row(7, tree: hash("a7"))], results: [recorded(7, tree: hash("a7"),
            partitions: [part("residual", studio: true, "complete"), part("residual-2", studio: true, "complete", executed: 5)])]), 0)
        #expect(local.shares.map(\.share.host) == ["studio"] && local.shares[0].share.partitions == 2 && local.shares[0].share.executed == 15)
    }

    // MARK: Linked by identity

    @Test func oneCandidateWithAVerifiedResultLinksByIdentityAndKeepsStudioProvenance() throws {
        let content = try shown([row(1, tree: hash("a1")), row(3, tree: hash("c3"))], results: [recorded(1, tree: hash("a1"))])
        let job = try #require(content.jobs?.first)
        let linked = try detail(content, 0)
        #expect(job.resultState == "linked" && linked.resultKey == "monitor.result.linked" && linked.showsProof)
        // The result is the one recorded for this run and this candidate, and it is named as the Studio's.
        let result = try #require(job.result)
        #expect(result.run == job.run && result.candidateTree == job.candidateTree && result.candidateTree == hash("a1"))
        #expect(result.reportDigest == "7e7e7e7e7e7e" && result.plan == "unit")
        #expect(linked.studioName == "Jobs Studio" && linked.studioID == "5a1d0c0e")
        let words = try #require(JSONSerialization.jsonObject(with: MonitorCapture.summary(content, selectedJob: job.id)) as? [String: Any])
        let drawn = try #require(words["detail"] as? [String: Any])
        #expect(drawn["recordedBy"] as? String == "Recorded by Jobs Studio (5a1d0c0e)")
        #expect(drawn["run"] as? String == run(1).uuidString.lowercased() && drawn["candidateTree"] as? String == hash("a1"))
        #expect(drawn["verdict"] as? String == "complete" && (drawn["shares"] as? [[String: Any]])?.count == 2)
        #expect(words["jobsUnknown"] as? Bool == false && (words["jobs"] as? [[String: Any]])?.count == 2)
        // The job keeps its key from one reading to the next, so a selection stays on it.
        let again = try shown([row(3, tree: hash("c3")), row(1, tree: hash("a1"))], results: [recorded(1, tree: hash("a1"))])
        #expect(again.job(job.id)?.result == job.result)

        // A kept reading shows the same jobs last known; a reading of another Studio shows none of them.
        let snapshot = MonitorPublisher.snapshot(PublishedReading(generation: life, revision: 1, resources: nil,
            jobs: JobInspectorContent([]).with([row(1, tree: hash("a1"))]), results: [recorded(1, tree: hash("a1"))]), studio: studio)
        let kept = MonitorContent(.lastKnown(snapshot.lastKnown(after: 30), .unreachable), studio: studio)
        #expect(kept.jobsLastKnown && kept.jobs?.first?.result == job.result)
        #expect(try detail(kept, 0).lastKnown && MonitorContent(.connected(snapshot), studio: studio).jobsLastKnown == false)
        let elsewhere = MonitorStudio(id: UUID(), name: "Other Studio")
        #expect(MonitorContent(.connected(snapshot), studio: elsewhere).jobs == nil)
        #expect(MonitorContent(.connecting, studio: studio).jobs == nil && MonitorContent(.unavailable(.refused), studio: studio).jobs == nil)
    }

    // MARK: No proof without the job's own result

    @Test func aMissingOrMismatchedResultShowsNoProofAndAPriorResultIsNeverAssignedToAnotherJob() throws {
        let results = [recorded(0, tree: hash("c3")), recorded(2, tree: hash("b9"))]
        let content = try shown([row(3, tree: hash("c3")), row(2, tree: hash("b2")), row(2, tree: nil),
                                 row(nil, tree: nil, provenance: "unlinked", label: "S-41 verify")], results: results)
        // A valid result for an earlier run names the same candidate tree; it is still not this run's.
        let missing = try detail(content, 0)
        #expect(missing.job.resultState == "missing" && missing.resultKey == "monitor.result.missing")
        // A result recorded for this run but another candidate, or a job naming no candidate, is mismatched.
        let mismatched = try detail(content, 1), noTree = try detail(content, 2)
        #expect(mismatched.job.resultState == "mismatched" && noTree.job.resultState == "mismatched")
        // A job with no run identity cannot be joined at all.
        let unlinked = try detail(content, 3)
        #expect(unlinked.job.resultState == "unknown" && unlinked.resultKey == "monitor.result.unjoined")
        for item in [missing, mismatched, noTree, unlinked] {
            #expect(!item.showsProof && item.job.result == nil && item.claims.isEmpty && item.shares.isEmpty && item.verdictKey == nil)
            #expect(item.spoken().contains("No proof is shown for this job."))
        }
        // With no result source published, every result is unknown, even one that would join.
        let unpublished = try shown([row(1, tree: hash("a1"))], results: nil)
        #expect(!unpublished.resultsPublished && unpublished.jobs?.first?.resultState == "unknown")
        #expect(try detail(unpublished, 0).resultKey == "monitor.result.unknown")
        // The newest record for the run and candidate is the one shown.
        let retried = try shown([row(1, tree: hash("a1"))], results: [recorded(1, tree: hash("a1"), verdict: 1,
            partitions: [part("residual", studio: true, "failed", failed: 1)]), recorded(1, tree: hash("a1"))])
        #expect(retried.jobs?.first?.result?.verdict == "complete")

        // A selected job the Studio no longer publishes opens nothing in its place.
        let gone = try shown([row(2, tree: hash("b2"))], results: results)
        let selected = try #require(content.jobs?.first?.id)
        #expect(gone.job(selected) == nil && MacMonitorView.detail(gone, job: selected) == nil)
        let words = try #require(JSONSerialization.jsonObject(with: MonitorCapture.summary(gone, selectedJob: selected)) as? [String: Any])
        let drawn = try #require(words["detail"] as? [String: Any])
        #expect(drawn["published"] as? Bool == false && drawn["run"] == nil && drawn["verdict"] == nil)
        // No published jobs read as unknown, never as none.
        let none = MonitorContent(.connected(MonitorPublisher.snapshot(PublishedReading(generation: life, revision: 1, resources: nil), studio: studio)),
                                  studio: studio)
        #expect(none.jobs == nil)
        let empty = try shown([], results: results)
        #expect(empty.jobs == [])
    }

    // MARK: Allowlist, bounds and languages

    @Test func theProjectionCarriesOnlyAllowedIdentifiersAndSummariesInEveryLanguage() throws {
        // Labels, details, branches and titles that name a path are withheld whole; issue details never cross.
        let leaky = row(1, tree: hash("a1"), detail: "~/Library/secret", label: "verify /Users/greg/Projects/x",
                        branch: "/tmp/branch", title: "see /var/log/system.log")
        let content = try shown([leaky], results: [recorded(1, tree: hash("a1"),
            issues: [.init(family: "missing", source: "verifier", code: "missing_partition", partition: "remote-1")])])
        let job = try #require(content.jobs?.first)
        #expect(job.label == nil && job.detail == nil && job.branch == nil && job.items.first?.title == nil)
        let snapshot = MonitorPublisher.snapshot(PublishedReading(generation: life, revision: 1, resources: nil,
            jobs: JobInspectorContent([]).with([leaky]), results: [recorded(1, tree: hash("a1"))]), studio: studio)
        let wire = String(decoding: try JSONEncoder().encode(MonitorReply(snapshot)), as: UTF8.self)
        for leak in ["/Users", "~/", "/var/", "/tmp/", "run|", "evidenceRoot"] { #expect(!wire.contains(leak), "\(leak)") }
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(job)) as? [String: Any])
        #expect(Set(object.keys).isSubset(of: ["id", "host", "provenance", "detail", "repository", "run", "branch", "submittedCommit",
                                               "candidateCommit", "candidateTree", "stage", "label", "heldSlots", "items", "itemCount",
                                               "resultState", "result"]))
        let sent = try #require(job.result)
        let result = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(sent)) as? [String: Any])
        #expect(Set(result.keys) == ["run", "candidateTree", "plan", "verdict", "shares", "notices", "reportDigest"])
        #expect(job.id.hasPrefix("job-") && job.id.count == 24 && job.id == MonitorPublisher.key(leaky.id))

        // Many long jobs stay within one reply: twelve are sent and the rest counted.
        let long = String(repeating: "W", count: 400)
        let many = (0..<20).map { n -> JobInspectorContent.Row in
            let base = row(n, tree: hash("a1"), label: long, title: long)
            return JobInspectorContent.Row(
                id: base.id, host: base.host, provenance: base.provenance, provenanceDetail: long, sourceRevision: nil, repository: long,
                runID: base.runID, branch: long, submittedCommit: long, candidateCommit: long, candidateTree: base.candidateTree, stage: long,
                leaseLabel: long, heldSlots: Array(repeating: long, count: 10),
                members: [.init(repository: long, branch: nil, submittedCommit: nil,
                                items: (0..<10).map { _ in .init(repository: long, kind: long, id: long, title: long, sourceRevision: "") })],
                itemCount: 10, isLastKnown: false)
        }
        let issues = (0..<10).map { _ in RecordedResult.Issue(family: long, source: long, code: long, partition: long) }
        let full = MonitorPublisher.snapshot(PublishedReading(generation: life, revision: 1, resources: nil, jobs: JobInspectorContent([]).with(many),
            results: (0..<20).map { recorded($0, tree: hash("a1"), issues: issues) }), studio: studio)
        let jobs = try #require(full.jobs)
        #expect(jobs.rows.count == MonitorWire.mostJobs && jobs.truncated)
        #expect(jobs.rows.allSatisfy { $0.items.count == MonitorWire.mostItems && ($0.result?.notices.count ?? 0) == MonitorWire.mostNotices })
        #expect(try JSONEncoder().encode(MonitorReply(full)).count < MonitorWire.mostReplyBytes)

        // Every new word is in all five languages, and each result state draws and speaks differently in each.
        let keys = ["monitor.jobs.title", "monitor.jobs.unknown", "monitor.jobs.none", "monitor.jobs.lastKnown", "monitor.jobs.truncated",
                    "monitor.job.open", "monitor.job.gone", "monitor.result.title", "monitor.result.linked", "monitor.result.missing",
                    "monitor.result.mismatched", "monitor.result.unjoined", "monitor.result.unknown", "monitor.result.noProof",
                    "monitor.result.recordedBy", "monitor.result.verdict", "monitor.share.studio", "monitor.share.other",
                    "monitor.share.state.complete", "monitor.share.state.failed", "monitor.share.state.incomplete", "monitor.share.partitions"]
        let rows = [row(1, tree: hash("a1")), row(3, tree: hash("c3")), row(2, tree: hash("b2"))]
        let results = [recorded(1, tree: hash("a1")), recorded(2, tree: hash("b9"))]
        for language in languages {
            for key in keys {
                let text = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(text != "MISSING" && text != key, "\(language) \(key)")
            }
            let shownContent = try shown(rows, results: results, language: language)
            let spoken = try (0..<3).map { try detail(shownContent, $0).spoken(language: language) }
            #expect(Set(spoken).count == 3 && spoken.allSatisfy { !$0.isEmpty }, "\(language)")
            #expect(spoken[0].contains(String(format: PreviewStrings.text("monitor.result.recordedBy", language: language), "Jobs Studio", "5a1d0c0e")))
            let listed = try #require(shownContent.jobs).map { MonitorJobList.spoken($0, resultsPublished: true, language: language) }
            #expect(Set(listed).count == 3, "\(language)")
            let pictures = try [nil, shownContent.jobs?[0].id, shownContent.jobs?[1].id].map {
                try MonitorCapture.png(shownContent, language: language, selectedJob: $0)
            }
            #expect(pictures.allSatisfy { $0.count > 10_000 } && Set(pictures).count == 3, "\(language)")
        }
        let unknown = try MonitorCapture.png(MonitorContent(.connecting, studio: studio))
        #expect(unknown != (try MonitorCapture.png(try shown([], results: nil))))
    }

    // MARK: The service and the launcher

    @Test func theStudioPublishesItsOwnJobRowsAndTheDemonstrationFixturesJoinAsTheirCasesSay() async throws {
        // The fixture Studio's four registered runs, joined as its own window joins them.
        let observation = try AdapterObservation.decode(try Data(contentsOf: fixture("studio-jobs.json")))
        let machine = MachineIdentity(installationID: UUID(uuidString: "5a1d0c0e-0000-4000-8000-000000000004")!)
        let rows = JobInspectorContent(IdentityJoiner().join(observation, host: machine))
        let results = try JSONDecoder().decode([RecordedResult].self, from: Data(contentsOf: fixture("monitor-results.json")))
        let jobs = try #require(MonitorPublisher.jobs(rows, results: results))
        let byRun = Dictionary(uniqueKeysWithValues: jobs.rows.compactMap { job in job.run.map { ($0, job) } })
        #expect(jobs.rows.count == 4 && jobs.resultsPublished && !jobs.truncated)
        #expect(byRun[run(1).uuidString.lowercased()]?.resultState == "linked")
        #expect(byRun[run(2).uuidString.lowercased()]?.resultState == "mismatched")
        #expect(byRun[run(3).uuidString.lowercased()]?.resultState == "missing")
        #expect(byRun[run(4).uuidString.lowercased()]?.result?.shares.map(\.state) == ["complete", "incomplete"])

        // The service publishes its own window's rows once the Studio is read, and none before; it publishes its
        // recorded results, which an isolated service that returned no gate has none of.
        let options = try #require(try PreviewOptions.parse(["--observe-snapshot", fixture("studio-jobs.json").path,
                                                              "--pools-snapshot", fixture("pools-one-slot.json").path]).observe)
        let host = options.isolatedService()
        let before = await host.publishedReading()
        #expect(before.jobs == nil && before.results == [])
        await host.startObserving()
        let after = await host.publishedReading()
        #expect(after.jobs?.rows.count == 4 && after.results == [])
        let served = MonitorPublisher.snapshot(after, studio: studio)
        #expect(served.jobs?.rows.allSatisfy { $0.resultState == "missing" } == true && served.numbered != nil)
        // The fixture route's results file stands in for the recorded results, and only for them.
        let fileRead = await MonitorServe.RecordedReading(host: host, results: results).publishedReading()
        #expect(fileRead.results == results && fileRead.jobs == after.jobs && fileRead.resources == after.resources)
        await host.stopObserving()

        // The routes: a results file beside the serve options, and a selection only with a single capture.
        let serve = try #require(try MonitorServe.parse(["--monitor-serve", "/v.json", "--observe-snapshot", "/s.json", "--pools-snapshot", "/p.json",
                                                         "--results-snapshot", "/r.json"]))
        #expect(serve.resultsSnapshot == URL(fileURLWithPath: "/r.json"))
        #expect(throws: (any Error).self) {
            try MonitorServe.parse(["--monitor-serve", "/v.json", "--observe-snapshot", "/s.json", "--pools-snapshot", "/p.json", "--results-snapshot", "r.json"])
        }
        let selected = try ControlLaunch.parse(["--monitor-remote", "/t.json", "--monitor-port", "7", "--capture", "/o.png", "--select-job", "job-0123"])
        #expect(selected == .remote(MonitorRemote(trust: URL(fileURLWithPath: "/t.json"), port: 7, capture: URL(fileURLWithPath: "/o.png"),
                                                  appearance: .unspecified, job: "job-0123")))
        for args in [["--monitor-remote", "/t.json", "--monitor-port", "7", "--select-job", "job-0123"],
                     ["--monitor-remote", "/t.json", "--monitor-port", "7", "--capture-frames", "2", "--select-job", "job-0123"],
                     ["--monitor-remote", "/t.json", "--monitor-port", "7", "--capture", "/o.png", "--select-job", ""]] {
            #expect(throws: (any Error).self) { try ControlLaunch.parse(args) }
        }
    }
}

// S-128: a place on the remote board opens its own job, through the link the Studio sent for a verified join, or says none is
// linked. Nothing a local action would use (a process, a path, a worktree) crosses with it.
/// A row holding exactly these places.
private func holding(_ row: JobInspectorContent.Row, _ slots: [String], lastKnown: Bool = false) -> JobInspectorContent.Row {
    JobInspectorContent.Row(id: row.id, host: row.host, provenance: row.provenance, provenanceDetail: row.provenanceDetail,
                            sourceRevision: row.sourceRevision, repository: row.repository, runID: row.runID, branch: row.branch,
                            submittedCommit: row.submittedCommit, candidateCommit: row.candidateCommit, candidateTree: row.candidateTree,
                            stage: row.stage, leaseLabel: row.leaseLabel, heldSlots: slots, members: row.members, itemCount: row.itemCount,
                            isLastKnown: lastKnown)
}
/// The Studio's one held place (`pools-one-slot.json`), as its service reads it: its holder's process and source path included.
private func onePlace(failure: String? = nil) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(try Data(contentsOf: fixture("pools-one-slot.json"))), failure: failure, ageSeconds: failure == nil ? nil : 30)
}
/// What crosses and what the viewer makes of it, for these pools and job rows.
private func board(_ rows: [JobInspectorContent.Row], pools: ResourceRowsContent?, lastKnown: Bool = false) throws -> (sent: Data, shown: MonitorContent) {
    let snapshot = MonitorPublisher.snapshot(PublishedReading(generation: life, revision: 1, resources: pools,
                                                              jobs: JobInspectorContent([], lastKnown: lastKnown).with(rows),
                                                              results: [recorded(1, tree: hash("2b"))]), studio: studio)
    let sent = try JSONEncoder().encode(MonitorReply(snapshot))
    return (sent, MonitorContent(MonitorClient.accept(sent, studio: studio), studio: studio))
}
/// The details the remote board opens for a place, as its sheet draws them.
@MainActor private func opened(_ content: MonitorContent, _ key: String) throws -> PlaceDetail {
    let card = CardContent.viewer(content)
    let selection = try #require(SlotSelection.select(key, in: card.resources))
    return try #require(PlaceDetail.make(selection, resources: card.resources, inspector: card.inspector, waits: ResourceRows.waits(card.queues)))
}

extension MonitorJobTests {
    @Test func aPlaceOpensOnlyItsVerifiedJobAndNoLocalActionPathOrProcessCrosses() throws {
        let place = "numbered:slot-1"
        let job = row(1, tree: hash("2b"))
        let linkKey = MonitorPublisher.key(job.id)

        // Verified: the pools and the jobs were read now and one job holds the place. The link is the job's opaque key.
        let (sent, linked) = try board([job], pools: try onePlace())
        #expect(linked.links == [place: linkKey])
        let detail = try opened(linked, place)
        #expect(detail.kind == .job && detail.jobs.map(\.id) == [linkKey] && detail.jobs.first?.heldSlots == [place])
        #expect(detail.facts.contains { $0.value == "slice/41-pour" } && detail.facts.contains { $0.value == "testing" })
        // No local action and no process: the viewer has neither, so the sheet offers neither.
        #expect(detail.actions.isEmpty && !detail.facts.contains { $0.label == PreviewStrings.text(PlaceDetail.processKey) })
        // Its recorded result is reachable from the same reading, as the Studio recorded it for that run and candidate.
        #expect(MacMonitorView.detail(linked, job: linkKey)?.showsProof == true)
        let text = String(decoding: sent, as: UTF8.self)
        for local in ["86587", "processID", "runnerPID", "workingDirectory", "/fixture", "\"pid\"", job.id] {
            #expect(!text.contains(local), "\(local) crossed the wire")
        }

        // A job that holds another place links nothing here: the held place says no job is linked, and borrows none.
        let (_, elsewhere) = try board([holding(job, ["numbered:slot-9"])], pools: try onePlace())
        #expect(elsewhere.links.isEmpty)
        let missing = try opened(elsewhere, place)
        #expect(missing.kind == .noJob && missing.jobs.isEmpty && missing.messages.map(\.text).contains(PreviewStrings.text(PlaceDetail.noJobKey)))

        // Two jobs naming one place, a job read kept from before, a kept job row and kept pools are not verified: no link.
        #expect(try board([job, row(2, tree: hash("3c"))], pools: try onePlace()).shown.links.isEmpty)
        #expect(try board([job], pools: try onePlace(), lastKnown: true).shown.links.isEmpty)
        #expect(try board([holding(job, [place], lastKnown: true)], pools: try onePlace()).shown.links.isEmpty)
        #expect(try board([job], pools: try onePlace(failure: "adapterFailed")).shown.links.isEmpty)
        // A link to a job the reading does not publish leads nowhere.
        var forged = MonitorPublisher.snapshot(PublishedReading(generation: life, revision: 2, resources: try onePlace()), studio: studio)
        forged.numbered?.slots[0].job = linkKey
        #expect(MonitorContent(.connected(forged), studio: studio).links.isEmpty)

        // Once the reading is kept after a lost connection the Studio no longer vouches for the join: the link goes.
        let read = try #require(try JSONDecoder().decode(MonitorReply.self, from: sent).snapshot)
        #expect(read.numbered?.slots.first?.job == linkKey && read.lastKnown(after: 5).numbered?.slots.first?.job == nil)
        let kept = MonitorContent(.lastKnown(read.lastKnown(after: 5), .unreachable), studio: studio)
        let keptDetail = try opened(kept, place)
        #expect(kept.links.isEmpty && keptDetail.kind == .noJob)
    }
}
