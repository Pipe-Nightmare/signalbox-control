import Darwin
import Foundation
import SignalboxCore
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
