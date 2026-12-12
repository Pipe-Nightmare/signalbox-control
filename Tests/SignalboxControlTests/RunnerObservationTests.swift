import Foundation
import Testing
@testable import SignalboxControl

private struct RunnerClock: PresentationClock {
    let seconds: Double
    func now() -> Date { Date(timeIntervalSince1970: seconds) }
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

    @Test func replayRejectsDuplicateKeysRelativePathsAndLegacyQueueSources() {
        let runner = ["--runner-snapshot", fixture("lockkeeper/gating.json").path]
        #expect(throws: PreviewError.invalidArguments) {
            try PreviewOptions.parse(runner + ["--runner-snapshot", fixture("lockkeeper/idle.json").path])
        }
        #expect(throws: PreviewError.invalidArguments) {
            try PreviewOptions.parse(["--runner-snapshot", "relative/gating.json"])
        }
        for flag in ["--queues-snapshot", "--queue-owners"] {
            #expect(throws: PreviewError.invalidArguments) {
                try PreviewOptions.parse([flag, "/legacy.json"] + runner)
            }
        }
    }

    private func makeScratch() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        return path
    }
}
