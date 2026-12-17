import AppKit
import Darwin
import Foundation
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxControl

private struct RunnerClock: PresentationClock {
    let seconds: Double
    func now() -> Date { Date(timeIntervalSince1970: seconds) }
}

private struct RunnerMonotonic: MonotonicClock {
    func nowNanoseconds() -> UInt64 { 0 }
}

private func fixture(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/" + name)
}

private func changedFixture(_ name: String = "gating", _ change: (inout [String: Any]) throws -> Void) throws -> Data {
    let data = try Data(contentsOf: fixture("lockkeeper/\(name).json"))
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    try change(&object)
    return try JSONSerialization.data(withJSONObject: object)
}

private func queues(_ reading: RunnerObservation) -> [QueuesContent.MergeQueue] {
    QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: [reading]).merge
}

@Suite("Lockkeeper runner observation")
struct RunnerObservationTests {
    @Test func readsTheProseLaneWhileItsBatchGates() throws {
        let replay = RunnerObservation.read(fixture("lockkeeper/prose-landing.json"))
        let publication = try #require(replay.publication)
        #expect(publication.proseLane == .init(state: "landing", branch: "slice/notes"))
        #expect(publication.batch?.gate?.stage == "run")
        #expect(publication.waiting == ["slice/notes"])
        #expect(publication.items.contains { $0.branch == "slice/notes" && $0.member })

        let idle = try #require(RunnerObservation.read(fixture("lockkeeper/idle.json")).publication)
        #expect(idle.proseLane == .init(state: "idle", branch: nil))

        let omitted = try changedFixture { $0.removeValue(forKey: "prose_lane") }
        let older = try #require(RunnerObservation.decode(omitted, fallbackOwner: "fixture").publication)
        #expect(older.proseLane == nil)
    }

    @Test func readsLastRedAndMeasuresItsAgeAgainstTheWallClock() throws {
        let file = fixture("lockkeeper/after-red.json")
        let replay = RunnerObservation.read(file)
        let red = try #require(replay.publication?.lastRed)
        #expect(red == .init(batch: "batch-1", at: 1090, failingTests: ["Tests/first", "Tests/second"], rejected: "slice/first"))
        #expect(replay.lastRedAgeSeconds == 10)
        let live = RunnerObservation.read(file, clock: RunnerClock(seconds: 1130.75))
        #expect(live.lastRedAgeSeconds == 40)
        let expired = RunnerObservation.read(file, clock: RunnerClock(seconds: 1220))
        #expect(expired.reason == "expired" && expired.lastRedAgeSeconds == 130)
        let idle = try #require(RunnerObservation.read(fixture("lockkeeper/idle.json")).publication)
        #expect(idle.lastRed == nil)

        let omitted = try changedFixture("after-red") { $0.removeValue(forKey: "last_red") }
        let old = try #require(RunnerObservation.decode(omitted, fallbackOwner: "fixture").publication)
        #expect(old.lastRed == nil)
        #expect(red.age(at: 1080) == 0)
        #expect(red.age(at: Double(Int.max) * 2) == Int.max)
    }

    @Test(arguments: ["idle", "gating", "after-red"])
    func copiedFixturesKeepRunnerFactsAndOnlyMemberRows(_ fixtureName: String) throws {
        let reading = RunnerObservation.read(fixture("lockkeeper/\(fixtureName).json"))
        let publication = try #require(reading.publication)
        let queue = try #require(queues(reading).first)
        #expect(publication.schema == "lockkeeper-observation/v2")
        #expect(publication.source.version == "0.1.0")
        #expect(queue.owner == "example")
        #expect(QueuesView.ownerName(queue.owner) == "example")
        #expect(queue.state == "observed")
        #expect(queue.runnerState == "running")
        #expect(queue.runnerPID == 123)
        #expect(queue.ageSeconds == 0)
        #expect(queue.membershipComplete == true)
        #expect(queue.memberCount == (fixtureName == "gating" ? 2 : 0))
        #expect(queue.items.map(\.branch) == (fixtureName == "gating" ? ["slice/first", "slice/second"] : []))
        #expect(queue.items.map(\.state) == (fixtureName == "gating" ? ["gating", "held"] : []))
        #expect(queue.items.map(\.position) == (fixtureName == "gating" ? [1, 2] : []))
    }

    @Test func readsThePublishedBatchAndOptionalGate() throws {
        let runner = RunnerObservation.read(fixture("lockkeeper/gating.json"))
        let batch = try #require(runner.publication?.batch)
        #expect(batch.id == "batch-1")
        #expect(batch.tier == "full")
        #expect(batch.members == ["slice/first"])
        #expect(batch.base == String(repeating: "c", count: 40))
        #expect(batch.tip == String(repeating: "d", count: 40))
        #expect(batch.gate == .init(stage: "run", startedAt: 1090, elapsedSeconds: 10))
        #expect(queues(runner).first?.batch == batch)
        let idle = try #require(RunnerObservation.read(fixture("lockkeeper/idle.json")).publication)
        #expect(idle.batch == nil)

        let noGate = try changedFixture { object in
            var batch = try #require(object["batch"] as? [String: Any])
            batch["gate"] = NSNull()
            object["batch"] = batch
        }
        let stagedBatch = try #require(RunnerObservation.decode(noGate, fallbackOwner: "fixture").publication?.batch)
        #expect(stagedBatch.id == batch.id)
        #expect(stagedBatch.gate == nil)
    }

    @Test func readsWaitingAndHeldInPublicationOrder() throws {
        let original = try #require(RunnerObservation.read(fixture("lockkeeper/gating.json")).publication)
        #expect(original.waiting == [])
        #expect(original.held == [.init(branch: "slice/second", behind: "slice/first")])

        let data = try changedFixture { object in
            object["waiting"] = ["slice/fourth", "slice/third"]
            object["held"] = [
                ["branch": "slice/second", "behind": "slice/first"],
                ["branch": "slice/fifth", "behind": "slice/fourth"],
            ]
        }
        let changed = try #require(RunnerObservation.decode(data, fallbackOwner: "fixture").publication)
        #expect(changed.waiting == ["slice/fourth", "slice/third"])
        #expect(changed.held == [
            .init(branch: "slice/second", behind: "slice/first"),
            .init(branch: "slice/fifth", behind: "slice/fourth"),
        ])
    }

    @Test func preservesUnfamiliarWordsAndExistingAttentionRules() throws {
        let data = try changedFixture { object in
            object["additional"] = ["new field": ["a", "b"]]
            object["runner"] = ["state": "a future word", "additional": true]
            var items = try #require(object["items"] as? [[String: Any]])
            items[0]["state"] = "needs-intervention"
            items[0]["position"] = 0
            items[0]["detail"] = "first line\nsecond line"
            items[1]["state"] = "rejected"
            items[1]["position"] = -4
            var extra = items[0]
            extra["branch"] = "slice/third"
            extra["state"] = "unfamiliar"
            extra["position"] = "3"
            items.append(extra)
            object["items"] = items
        }
        let queue = try #require(queues(RunnerObservation.decode(data, fallbackOwner: "fixture")).first)
        #expect(queue.runnerState == "a future word")
        #expect(queue.items.map(\.state) == ["needs-intervention", "rejected", "unfamiliar"])
        #expect(queue.items.map(\.needsAttention) == [true, false, false])
        #expect(queue.items.map(\.position) == [nil, nil, nil])
        #expect(queue.items.first?.detail == "first line")
    }

    @Test func failuresBecomeUnknownWithTheirReaderReason() throws {
        let old = try changedFixture { $0["schema"] = "queue-owner-observation/v1" }
        let malformed = try changedFixture { $0.removeValue(forKey: "authority") }
        let emptyKey = try changedFixture { $0["source"] = ["key": "", "version": "0.1.0"] }
        let truncated = try Data(contentsOf: fixture("lockkeeper/gating.json")).dropLast(20)
        let oversized = Data(repeating: 32, count: RunnerObservation.maxBytes + 1)
        for (data, owner, reason) in [(old, "example", "unsupported_format"), (malformed, "example", "malformed"),
                                      (emptyKey, "fixture", "malformed"), (truncated, "fixture", "malformed"),
                                      (oversized, "fixture", "publication_unreadable")] {
            let queue = try #require(queues(RunnerObservation.decode(data, fallbackOwner: "fixture")).first)
            #expect(queue.owner == owner)
            #expect(queue.state == "unknown")
            #expect(queue.reason == reason)
            #expect(QueuesContent.reasons.contains(reason))
            #expect(queue.items.isEmpty)
            #expect(!queue.lastKnown)
        }
    }

    @Test func fileReaderRejectsLargeAndNonregularFilesAndKeepsMissingReason() throws {
        let directory = try makeScratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let large = directory.appendingPathComponent("oversized.json")
        try Data(repeating: 32, count: RunnerObservation.maxBytes + 1).write(to: large)
        #expect(RunnerObservation.read(large).reason == "publication_unreadable")
        #expect(RunnerObservation.read(directory).reason == "publication_unreadable")
        #expect(RunnerObservation.read(directory.appendingPathComponent("missing.json")).reason == "publication_missing")
        let atLimit = directory.appendingPathComponent("at-limit.json")
        var padded = try Data(contentsOf: fixture("lockkeeper/idle.json"))
        padded.append(Data(repeating: 32, count: RunnerObservation.maxBytes - padded.count))
        try padded.write(to: atLimit)
        #expect(RunnerObservation.read(atLimit).reason == nil)
    }

    @Test func expiryKeepsRowsAsLastKnownWithoutRunnerPID() throws {
        let file = fixture("lockkeeper/gating.json")
        let before = try #require(queues(RunnerObservation.read(file, clock: RunnerClock(seconds: 1219))).first)
        let at = try #require(queues(RunnerObservation.read(file, clock: RunnerClock(seconds: 1220))).first)
        let after = try #require(queues(RunnerObservation.read(file, clock: RunnerClock(seconds: 1221))).first)
        let future = try #require(queues(RunnerObservation.read(file, clock: RunnerClock(seconds: 1099))).first)
        #expect(before.state == "observed")
        #expect(before.runnerPID == 123)
        #expect(at.state == "unknown")
        #expect(at.reason == "expired")
        #expect(at.lastKnown)
        #expect(at.items == before.items)
        #expect(at.runnerState == before.runnerState)
        #expect(at.ageSeconds == 120)
        #expect(at.runnerPID == nil)
        #expect(after.reason == "expired")
        #expect(future.state == "unknown")
        #expect(future.reason == "from_future")
        #expect(!future.lastKnown)
        #expect(future.items.isEmpty)
        #expect(future.runnerPID == nil)
    }

    @Test func resourceReplayUsesExactlyItsRunnerFilesAndKeepsPoolWaits() async throws {
        let directory = try makeScratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let other = directory.appendingPathComponent("second.json")
        try changedFixture("idle") { object in
            var source = try #require(object["source"] as? [String: Any])
            source["key"] = "other-runner"
            object["source"] = source
            object["observed_at"] = 3000
            object["expires_at"] = 3120
            object["runner"] = ["state": "shadow"]
        }.write(to: other)
        let options = try PreviewOptions.parse(["--observe-snapshot", fixture("studio-full.json").path,
                                                "--pools-snapshot", fixture("pools-full.json").path,
                                                "--runner-snapshot", fixture("lockkeeper/gating.json").path,
                                                "--runner-snapshot", other.path])
        let client = try #require(options.observe?.resourceClient())
        let reading = await client.observe()
        #expect(reading.queues.merge.map(\.owner) == ["example", "other-runner"])
        #expect(reading.queues.merge.map(\.runnerState) == ["running", "shadow"])
        #expect(reading.queues.merge.map(\.ageSeconds) == [0, 0])
        #expect(reading.queues.merge[0].items.count == 2)
        #expect(reading.queues.merge[1].items.isEmpty)
        #expect(reading.queues.resourceState == "observed")
        #expect(!reading.queues.waits.isEmpty)
    }

    @Test func replayRejectsDuplicateKeysAndRelativePaths() {
        let runner = ["--runner-snapshot", fixture("lockkeeper/gating.json").path]
        #expect(throws: PreviewError.invalidArguments) {
            try PreviewOptions.parse(runner + ["--runner-snapshot", fixture("lockkeeper/idle.json").path])
        }
        #expect(throws: PreviewError.invalidArguments) {
            try PreviewOptions.parse(["--runner-snapshot", "relative/gating.json"])
        }

    }

    @Test(arguments: [
        ("--queue-owners", "--runner-config"),
        ("--queues-snapshot", "--runner-snapshot"),
        ("--queues-before", "--runners-before"),
    ])
    func aRetiredQueueFlagNamesItsReplacement(_ old: String, _ replacement: String) {
        for arguments in [[old], [old, "/legacy.json"]] {
            #expect(throws: PreviewError.retiredOption(usage: "Use \(replacement) <absolute file> in place of \(old).")) {
                try PreviewOptions.parse(arguments)
            }
        }
    }

    @Test func liveConfigurationAcceptsAnEmptyListAndRejectsOtherQueueInputs() async throws {
        let directory = try makeScratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("runners.json")
        try Data("[]".utf8).write(to: file)
        let args = ["--observe", "live", "--runner-config", file.path]
        let options = try PreviewOptions.parse(args)
        #expect(options.observe?.runners == [])
        // The pool snapshot avoids running the real adapter in this test.
        let isolated = try PreviewOptions.parse(args + ["--pools-snapshot", fixture("pools-full.json").path])
        let reading = await isolated.observe?.resourceClient()?.observe()
        #expect(reading?.queues.merge.isEmpty == true)
        #expect(reading?.queues.mergeState == "observed")
        for flag in ["--runner-snapshot", "--observe-snapshot", "--runner-config"] {
            #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(args + [flag, file.path]) }
        }
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(["--runner-config", "runners.json"]) }
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(["--runner-config", file.path + "-missing"]) }
    }

    @Test(arguments: [
        #"{"key":"first","home":"/tmp/one"}"#,
        #"[{"key":"first","home":"relative"}]"#,
        #"[{"key":"first","home":"/tmp/one"},{"key":"first","home":"/tmp/two"}]"#,
        #"[{"key":"first","home":"/tmp/one","unrecognized":"field"}]"#,
        #"[{"key":"first","home":"/tmp/one\u0000other"}]"#,
        #"[{"key":"first"}]"#,
        #"[{"key":"","home":"/tmp/one"}]"#,
        #"[{"key":1,"home":"/tmp/one"}]"#
    ])
    func liveConfigurationRefusesInvalidEntries(_ contents: String) throws {
        let directory = try makeScratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("runners.json")
        try Data(contents.utf8).write(to: file)
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(["--runner-config", file.path]) }
    }

    @Test @MainActor func liveRunnerRefusesUnsafePublicationsAndKeepsTheConfiguredKey() throws {
        let directory = try makeScratch()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: directory) }
        let home = directory.appendingPathComponent("runner", isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: false)
        let clock = RunnerClock(seconds: 1105)
        let runner = RunnerConfiguration(key: "expected", home: home)
        let file = home.appendingPathComponent(RunnerObservation.fileName)
        try manager.copyItem(at: fixture("lockkeeper/gating.json"), to: home.appendingPathComponent("another.json"))
        func read() -> RunnerObservation { RunnerObservation.read(runner, clock: clock) }
        #expect(read() == RunnerObservation(owner: "expected", publication: nil, reason: "publication_missing", ageSeconds: nil))

        try manager.createSymbolicLink(at: file, withDestinationURL: fixture("lockkeeper/gating.json"))
        #expect(read().reason == "publication_unreadable")
        #expect(read().readError == "ELOOP")
        try manager.removeItem(at: file)

        try manager.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(read().readError == "EFTYPE")
        try manager.removeItem(at: file)

        #expect(mkfifo(file.path, 0o600) == 0)
        #expect(read().readError == "EFTYPE")
        try manager.removeItem(at: file)

        try Data(repeating: 32, count: RunnerObservation.maxBytes + 1).write(to: file)
        let oversized = try #require(queues(read()).first)
        #expect(oversized.reason == "publication_unreadable" && oversized.readError == "EFBIG")
        #expect(QueuesView.status(oversized).contains("EFBIG"))

        let original = try Data(contentsOf: fixture("lockkeeper/gating.json"))
        try original.write(to: file)
        #expect(read() == RunnerObservation(owner: "expected", publication: nil, reason: "identity_mismatch", ageSeconds: nil))
        let alias = directory.appendingPathComponent("alias", isDirectory: true)
        try manager.createSymbolicLink(at: alias, withDestinationURL: home)
        let refused = RunnerObservation.read(RunnerConfiguration(key: "example", home: alias), clock: clock)
        #expect(refused.reason == "publication_unreadable")
        #expect(refused.readError == "ELOOP" || refused.readError == "ENOTDIR")

        var limit = original
        limit.append(Data(repeating: 32, count: RunnerObservation.maxBytes - limit.count))
        try limit.write(to: file)
        let configured = RunnerConfiguration(key: "example", home: home)
        #expect(RunnerObservation.read(configured, clock: clock).reason == nil)
        #expect(RunnerObservation.read(configured, clock: RunnerClock(seconds: 1099)).reason == "from_future")
        #expect(RunnerObservation.read(configured, clock: RunnerClock(seconds: 1220)).reason == "expired")
    }

    @Test @MainActor func liveCyclesKeepIndependentRowsAndLeaveTheSourceUntouched() async throws {
        let root = try makeScratch()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        let homes = ["example", "second"].map { root.appendingPathComponent($0, isDirectory: true) }
        for home in homes { try manager.createDirectory(at: home, withIntermediateDirectories: false) }
        let files = homes.map { $0.appendingPathComponent(RunnerObservation.fileName) }
        try manager.copyItem(at: fixture("lockkeeper/gating.json"), to: files[0])
        try changedFixture("after-red") { object in
            object["source"] = ["key": "second", "version": "9.8.7"]
            object["observed_at"] = 1101
            object["expires_at"] = 1221
        }.write(to: files[1])
        let configFile = root.appendingPathComponent("runners.json")
        let entries = zip(["example", "second"], homes).map { key, home in ["key": key, "home": home.path] }
        try JSONSerialization.data(withJSONObject: entries).write(to: configFile)
        let options = try PreviewOptions.parse(["--observe", "live", "--runner-config", configFile.path])
        let config = ResourceObservationConfig(adapter: root.appendingPathComponent("unused"), runners: options.observe?.runners)
        let client = ResourceObservationClient(config: config, pools: nil, clock: RunnerClock(seconds: 1105),
                                               monotonic: RunnerMonotonic())
        let before = try observationFingerprint(root)
        let current = await client.observe()
        #expect(current.queues.merge.map(\.owner) == ["example", "second"])
        #expect(current.queues.merge.map(\.state) == ["observed", "observed"])
        #expect(current.queues.merge.map(\.runnerVersion) == ["0.1.0", "9.8.7"])
        #expect(current.queues.merge.map(\.ageSeconds) == [5, 4])
        #expect(current.queues.merge.first?.batch?.id == "batch-1")
        #expect(current.queues.merge.last?.lastRedAgeSeconds == 15)
        for _ in 1..<10 { #expect(await client.observe() == current) }
        #expect(try observationFingerprint(root) == before)

        try manager.removeItem(at: files[0])
        let next = await client.observe()
        let known = try #require(next.queues.merge.first)
        #expect(next.queues.mergeState == "observed" && next.queues.mergeReason == nil)
        #expect(next.queues.merge.last == current.queues.merge.last)
        #expect(known.state == "unknown" && known.reason == "publication_missing" && known.lastKnown)
        #expect(known.batch == current.queues.merge.first?.batch && known.runnerPID == nil)
        #expect(known.ageSeconds == 5)
        #expect(QueuesView.status(known).contains("0.1.0"))
        let freshClient = ResourceObservationClient(config: config, pools: nil, clock: RunnerClock(seconds: 1105))
        let never = try #require(await freshClient.observe().queues.merge.first)
        #expect(!never.lastKnown && never.items.isEmpty && never.reason == "publication_missing")
        try manager.copyItem(at: fixture("lockkeeper/gating.json"), to: files[0])
        #expect(await client.observe() == current)

        try manager.removeItem(at: files[1])
        let afterRed = try #require(await client.observe().queues.merge.last)
        #expect(afterRed.lastKnown && afterRed.lastRedAgeSeconds == 15)
        #expect(afterRed.lastRed == current.queues.merge.last?.lastRed)
    }

    private func makeScratch() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        return path
    }
}

// MARK: - S-120: runner summaries below the board

/// A Lockkeeper fixture read as the runner `key` names, with its JSON changed.
private func runner(_ name: String, key: String? = nil, _ change: (inout [String: Any]) throws -> Void = { _ in }) throws -> RunnerObservation {
    let data = try changedFixture(name) { object in
        if let key {
            var source = try #require(object["source"] as? [String: Any]); source["key"] = key; object["source"] = source
        }
        try change(&object)
    }
    return RunnerObservation.decode(data, fallbackOwner: key ?? name)
}
/// Runners read beside the Studio's pools (`pools-lockkeeper.json`, whose slot 3 and one gate place are held by
/// `lockkeeper example batch-1`) and joined as a card joins them (S-82). The pools' six resource tickets come with them.
private func joined(_ runners: [RunnerObservation]) throws -> QueuesContent {
    let report = try PoolReport.decode(Data(contentsOf: fixture("pools-lockkeeper.json")))
    var queues = QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: runners)
    var resources: ResourceRowsContent? = ResourceRowsContent(report, failure: nil, ageSeconds: nil)
    QueuesContent.joinLockkeeperPlaces(&queues, &resources)
    return queues
}
/// `example` gating batch-1 in slot 3, with two members waiting in published order, one held, and a member that needs action.
private func busyExample(_ change: (inout [String: Any]) throws -> Void = { _ in }) throws -> RunnerObservation {
    try runner("gating") { object in
        var items = try #require(object["items"] as? [[String: Any]])
        for (branch, state) in [("slice/third", "queued"), ("slice/fourth", "queued"), ("slice/fifth", "needs-intervention")] {
            items.append(["branch": branch, "submitted_commit": String(repeating: "e", count: 40), "member": true, "state": state,
                          "status_code": 3, "detail": "", "position": NSNull()])
        }
        object["items"] = items
        object["waiting"] = ["slice/fourth", "slice/third"]
        try change(&object)
    }
}
private let runnerLanguages = ["en", "es", "de", "fr", "ja"]
/// `busyExample` with its gate at `stage`, or with no gate running where `stage` is nil.
private func gated(_ stage: String?) throws -> RunnerObservation {
    try busyExample { object in
        var batch = try #require(object["batch"] as? [String: Any])
        if let stage {
            var gate = try #require(batch["gate"] as? [String: Any]); gate["stage"] = stage; batch["gate"] = gate
        } else {
            batch["gate"] = NSNull()
        }
        object["batch"] = batch
    }
}
/// The first runner's row.
private func first(_ queues: QueuesContent) throws -> RunnerSummary { try #require(RunnerSummary.summaries(queues).first) }

/// S-120's tests stand in the runner suite, so the board's `runners` check (`scripts/check-board.sh runners`) runs them.
extension RunnerObservationTests {
    @Test @MainActor func twoConfiguredRunnersKeepSeparateRowsCountsAndOrderAndUnknownStaysUnknown() throws {
        let unread = RunnerObservation.decode(try Data(contentsOf: fixture("lockkeeper/gating.json")).dropLast(20), fallbackOwner: "matter")
        let queues = try joined([try busyExample(), try runner("mixed"), unread])
        let rows = RunnerSummary.summaries(queues)
        // One row each, in the configured order, each with its own facts.
        #expect(rows.map(\.id) == ["example", "lvla", "matter"])
        #expect(RunnerSummary.summaries(try joined([try runner("mixed"), try busyExample()])).map(\.id) == ["lvla", "example"])
        let example = rows[0], lvla = rows[1], matter = rows[2]
        let age = queues.merge[0].ageSeconds ?? 0
        #expect(example.name == "example" && example.phase == "run" && example.phaseRole == .text)
        #expect(example.elapsed == ResourceText.running(10 + age) && example.slot == "Slot 03")
        #expect(example.members == "2 waiting · 1 held" && example.attention == "1 branch needs action")
        #expect(example.failure == nil && example.stale == nil)
        #expect(lvla.name == "LVLA" && lvla.phase == "No batch" && lvla.elapsed == nil && lvla.slot == nil)
        #expect(lvla.members == nil && lvla.attention == "2 branches need action")
        // A runner that could not be read says why and counts nothing: no zero, no idle, no slot.
        #expect(queues.merge[2].state == "unknown" && queues.merge[2].reason == "malformed")
        #expect(matter.phase == QueuesView.reason("malformed") && matter.phaseRole == .attention)
        #expect(matter.elapsed == nil && matter.slot == nil && matter.members == nil && matter.attention == nil && matter.failure == nil)
        // Each row is spoken with its own facts, in the order they are drawn.
        #expect(example.spoken == "example, run, \(ResourceText.running(10 + age)), Slot 03, 1 branch needs action, 2 waiting · 1 held")
        #expect(matter.name == "Matter" && matter.spoken == "Matter, " + QueuesView.reason("malformed"))
        // The heading counts the gates running among the runners read now.
        #expect(RunnerSummary.heading(queues)?.text == "1 running")
        #expect(RunnerSummary.heading(try joined([try runner("mixed"), try runner("idle")]))?.text == "Idle")
        #expect(RunnerSummary.heading(try joined([unread])) == nil)
    }

    @Test @MainActor func theStageElapsedTimeAndSlotAreShownOnlyWhereSupplied() throws {
        // A gate the pools do not tie to this runner's batch links no slot: the pools here were not read.
        let unjoined = try first(QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: [try busyExample()]))
        #expect(unjoined.phase == "run" && unjoined.elapsed != nil && unjoined.slot == nil)
        // A batch whose gate is not running has no stage and no elapsed time; the pools then tie no slot to it either.
        let staged = try first(try joined([try gated(nil)]))
        #expect(staged.phase == "Gate not running" && staged.elapsed == nil && staged.slot == nil)
        // An unfamiliar stage is the runner's own word, shown as itself.
        let warming = try first(try joined([try gated("warming")]))
        #expect(warming.phase == "warming" && warming.slot == "Slot 03")
        // No batch: idle where the runner lists no member, else no batch; a stopped runner says so in its word.
        let idle = try first(try joined([try runner("idle")]))
        #expect(idle.phase == "Idle" && idle.elapsed == nil && idle.slot == nil && idle.members == nil)
        let stopped = try first(try joined([try runner("idle") { $0["runner"] = ["state": "stopped"] }]))
        #expect(stopped.phase == "stopped" && stopped.phaseRole == .secondaryText)
        // A runner that published no word for itself is said to have published none.
        let silent = QueuesContent.MergeQueue(owner: "matter", state: "observed", reason: nil, runnerState: nil, lastKnown: false, ageSeconds: 0,
                                              membershipComplete: true, memberCount: 0, items: [], ownerErrors: 0)
        #expect(RunnerSummary(silent).phase == "runner state not published")
        // A runner kept from its last word is marked stale, its facts in the stale role, and links no slot: the join is of now.
        let expired = RunnerObservation.read(fixture("lockkeeper/gating.json"), clock: RunnerClock(seconds: 1220))
        let kept = try joined([expired])
        let last = try first(kept)
        #expect(last.stale == QueuesView.staleMark(kept.merge[0]) && last.stale != nil && last.phaseRole == .stale)
        #expect(last.phase == "run" && last.elapsed == ResourceText.running(10) && last.slot == nil)
        #expect(RunnerSummary.heading(kept)?.text == "Last known" && RunnerSummary.heading(kept)?.role == .stale)
    }

    @Test @MainActor func aRowOpensItsMembersInterventionProseAndFailureWithoutTakingThePreviousFailureForTheBatch() throws {
        let queues = try joined([try busyExample {
            $0["last_red"] = ["batch": "batch-0", "at": 1080, "failing_tests": ["Tests/first", "Tests/second", "Tests/third", "Tests/fourth"],
                              "rejected": "slice/zero"]
            $0["prose_lane"] = ["state": "landing", "branch": "slice/notes"]
        }])
        let queue = try #require(queues.merge.first)
        let summary = RunnerSummary(queue)
        // The failure's row names the batch that failed, never the one gating now, and the runner's row names no failure.
        let failure = try #require(summary.failure)
        #expect(failure.words == "Last check failed" && failure.detail.hasPrefix("batch-0") && !failure.detail.contains("batch-1"))
        #expect(failure.spoken.hasPrefix("example, Last check failed, Last failed batch batch-0") && failure.spoken.contains("Rejected slice/zero"))
        #expect(!summary.spoken.contains("batch-0") && summary.phase == "run")
        // What both rows open: the batch now, its slots, the members waiting in published order and the one held with what it is
        // held behind, the member that needs action, the prose lane, and the last red batch's tests apart from the current batch.
        let rows = queue.rows
        #expect(QueuesView.batchLine(queue)?.hasPrefix("Batch batch-1") == true)
        #expect(QueuesView.batchLine(queue)?.contains("Slots: Build slots · 3") == true)
        #expect(rows.waiting.map(\.item.branch) == ["slice/fourth", "slice/third"])
        #expect(rows.held.map { QueuesView.rowDetail($0, in: queue) } == ["Held behind slice/first"])
        #expect(rows.other.map(\.item.branch) == ["slice/fifth"] && rows.other[0].item.needsAttention)
        #expect(QueuesView.proseLine(queue)?.text == "Prose lane: landing · slice/notes")
        let red = try #require(QueuesView.lastRedLines(queue))
        #expect(red.heading.hasPrefix("Last failed batch batch-0") && Array(red.testIDs) == ["Tests/first", "Tests/second", "Tests/third"])
        #expect(red.more == "1 more" && red.rejection == "Rejected slice/zero")
        // The detail is drawn, dark and light, every member listed; it is taller with the failure than without it.
        var quiet = queue; quiet.lastRed = nil
        for appearance in CaptureAppearance.allCases {
            let full = try draw(RunnerDetailView(queue: queue), appearance: appearance)
            Attachment.record(Attachment(full, named: "s120-runner-detail-\(appearance.rawValue).png"))
            let without = try draw(RunnerDetailView(queue: quiet), appearance: appearance)
            let (fullPicture, quietPicture) = (try Capture(full), try Capture(without))
            #expect(fullPicture.width == Int(RunnerDetailView.width) && fullPicture.height > quietPicture.height + 60,
                    Comment(rawValue: "\(appearance) \(fullPicture.height) \(quietPicture.height)"))
            #expect(try inkedRows(fullPicture, appearance: appearance) > 120, Comment(rawValue: "\(appearance)"))
        }
    }

    @Test @MainActor func aRunningCheckOrPassingTestsNeverReadAsLandedAndNoTicketEntersARunnerTotal() throws {
        // The stage and the members' words are the runner's own: a gate running or tests passing is shown as itself.
        for stage in ["run", "passed", "tests-passed"] {
            let summary = try first(try joined([try gated(stage)]))
            #expect(summary.phase == stage)
            for language in runnerLanguages {
                let words = RunnerSummary(try #require(try joined([try busyExample()]).merge.first), language: language)
                #expect(words.phase == "run")
                for word in ["landed", "Landed", "merged", "Merged"] {
                    #expect(!words.spoken.contains(word) && !summary.spoken.contains(word), Comment(rawValue: "\(language) \(word)"))
                }
            }
        }
        // The pools' six resource tickets are builds waiting for places: with or without them every runner's row is the same.
        let queues = try joined([try busyExample(), try runner("mixed")])
        #expect(queues.waits.count == 6)
        var bare = queues; bare.waits = []
        #expect(RunnerSummary.summaries(queues) == RunnerSummary.summaries(bare))
        #expect(RunnerSummary.heading(queues)?.text == RunnerSummary.heading(bare)?.text)
        #expect(RunnerSummary.summaries(queues).compactMap(\.members) == ["2 waiting · 1 held"])
    }

    @Test @MainActor func theRowsWordsArePluralCorrectAndSpokenInFiveLanguages() throws {
        let english = Dictionary(uniqueKeysWithValues: RunnerSummary.keys.map { ($0, PreviewStrings.text($0, language: "en")) })
        let forms: [String: [String: [String]]] = [
            RunnerSummary.waitingKey: ["en": ["1 waiting", "2 waiting"], "es": ["1 en espera", "2 en espera"], "de": ["1 wartet", "2 warten"],
                                       "fr": ["1 en attente", "2 en attente"], "ja": ["待機 1 件", "待機 2 件"]],
            RunnerSummary.heldKey: ["en": ["1 held", "2 held"], "es": ["1 retenida", "2 retenidas"], "de": ["1 zurückgehalten", "2 zurückgehalten"],
                                    "fr": ["1 retenue", "2 retenues"], "ja": ["保留 1 件", "保留 2 件"]],
            RunnerSummary.runningKey: ["en": ["1 running", "2 running"], "es": ["1 en curso", "2 en curso"], "de": ["1 laufen", "2 laufen"],
                                       "fr": ["1 en cours", "2 en cours"], "ja": ["実行中 1 件", "実行中 2 件"]],
        ]
        #expect(Set(forms.keys) == RunnerSummary.pluralKeys)
        let queue = try #require(try joined([try busyExample()]).merge.first)
        for language in runnerLanguages {
            for key in RunnerSummary.keys where !RunnerSummary.pluralKeys.contains(key) {
                let words = PreviewStrings.text(key, language: language)
                #expect(words != key && !words.isEmpty, Comment(rawValue: "\(language) \(key)"))
                if language != "en" && key != RunnerSummary.slotKey { #expect(words != english[key], Comment(rawValue: "\(language) \(key)")) }
            }
            for (key, byLanguage) in forms {
                #expect([1, 2].map { ResourceText.count(key, $0, language: language) } == byLanguage[language], Comment(rawValue: "\(language) \(key)"))
            }
            // The row is spoken in the language it is drawn in, its counts in that language's forms.
            let summary = RunnerSummary(queue, language: language)
            #expect(summary.slot == ResourceText.named(RunnerSummary.slotKey, "03", language: language))
            #expect(summary.members == [ResourceText.count(RunnerSummary.waitingKey, 2, language: language),
                                        ResourceText.count(RunnerSummary.heldKey, 1, language: language)].joined(separator: " · "))
            let members = try #require(summary.members), slot = try #require(summary.slot)
            #expect(summary.spoken.contains(members) && summary.spoken.contains(slot))
            #expect(RunnerSummary.heading(try joined([try busyExample()]), language: language)?.text
                    == ResourceText.count(RunnerSummary.runningKey, 1, language: language))
        }
    }

    @Test @MainActor func theRowsStandAcrossTheBoardsWidthDarkAndLight() throws {
        let queues = try joined([try busyExample { $0["last_red"] = ["batch": "batch-0", "at": 1080, "failing_tests": ["Tests/first"], "rejected": NSNull()] },
                                 try runner("mixed")])
        let width = CaptureSize.standard.size.width - 2 * CardLayout.margin
        for appearance in CaptureAppearance.allCases {
            let png = try draw(RunnerRowsView(content: queues).frame(width: width), appearance: appearance)
            Attachment.record(Attachment(png, named: "s120-runner-rows-\(appearance.rawValue).png"))
            let picture = try Capture(png)
            // The heading and the room under it, then three 26-point rows: two runners and one failure.
            let rows = RunnerRowsView.rowHeight * 3
            #expect(CGFloat(picture.height) >= rows + RunnerRowsView.headingBottom + 20, Comment(rawValue: "\(picture.height)"))
            // Words at the margin and at the far edge: the row runs the board's whole width, past the host's column.
            let read = try picture.sRGBReader()
            let surface = try #require(Palette.surface.value(in: appearance))
            func inked(_ columns: Range<Int>) throws -> Bool {
                for y in 0..<picture.height { for x in columns where Capture.steps(try read(x, y), surface) > 60 { return true } }
                return false
            }
            let margin = try inked(0..<20), edge = try inked(picture.width - 30..<picture.width)
            let pastTheHostColumn = try inked(Int(CardLayout().hostColumn + CardLayout.gap)..<picture.width - 30)
            #expect(margin && edge && pastTheHostColumn)
            // The failure's row is drawn in the attention role.
            let attention = try picture.matcher(try #require(Palette.attention.value(in: appearance)))
            var red = 0
            for y in 0..<picture.height { for x in 0..<picture.width where attention(x, y) { red += 1 } }
            #expect(red > 30, Comment(rawValue: "\(appearance) \(red)"))
        }
    }

    @MainActor private func draw(_ view: some View, appearance: CaptureAppearance) throws -> Data {
        // On the card's surface in its text colour, as the board draws them.
        let renderer = ImageRenderer(content: view.foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.colorScheme, appearance == .dark ? .dark : .light))
        renderer.scale = 1
        var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            encoded = Result { try NativeCapture.encode(renderer.nsImage) }
        }
        return try encoded.get()
    }
    /// Rows of the picture with a pixel well apart from the surface: drawn words.
    @MainActor private func inkedRows(_ picture: Capture, appearance: CaptureAppearance) throws -> Int {
        let read = try picture.sRGBReader()
        let surface = try #require(Palette.surface.value(in: appearance))
        var count = 0
        for y in 0..<picture.height {
            for x in 0..<picture.width where Capture.steps(try read(x, y), surface) > 60 { count += 1; break }
        }
        return count
    }
}
