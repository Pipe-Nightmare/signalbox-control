import AppKit
import CryptoKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// MARK: - Doubles

private final class ScriptedExecutor: PresentationExecutor {
    var responses: [Result<Data, Error>]
    var calls: [[String]] = []
    init(_ responses: [Result<Data, Error>]) { self.responses = responses }
    func execute(_ arguments: [String]) async throws -> Data {
        calls.append(arguments)
        return try responses.removeFirst().get()
    }
}
private final class TickingClock: MonotonicClock, @unchecked Sendable {
    var now: UInt64 = 1_000_000_000_000
    func nowNanoseconds() -> UInt64 { now }
    func advance(seconds: UInt64) { now += seconds * 1_000_000_000 }
}
private struct FixedWall: PresentationClock { func now() -> Date { Date(timeIntervalSince1970: 1_800_000_000) } }

private let machineID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
private let bootID = UUID(uuidString: "99999999-2222-3333-4444-555555555555")!

private func orNull(_ value: Any?) -> Any { value ?? NSNull() }
private func source(_ status: String = "available", reason: String? = nil) -> [String: Any] {
    ["status": status, "reason": orNull(reason)]
}
private func slot(_ id: Int, held label: String? = nil, state: String? = nil,
                  pid: Int = 4242, start: String = "Mon Dec  7 09:00:00 2026") -> [String: Any] {
    let isHeld = label != nil
    return ["id": "slot-\(id)", "pool": "numbered", "state": state ?? (isHeld ? "held" : "idle"),
            "source": source(), "label": orNull(label),
            "identity": isHeld ? ["pid": pid, "process_start": start] : NSNull()]
}
private func adapterJSON(slots: [[String: Any]], capacity: Int? = 2, rootStatus: String = "available",
                         processStatus: String = "available", capacityStatus: String = "available",
                         lanes: [[String: Any]]? = nil, queues: [[String: Any]] = [],
                         machine: UUID? = machineID, kind: String = "studio_observation", schema: Int = 1) -> Data {
    let defaultLanes = ["q", "q-front", "q-short", "q-gate"].map { name -> [String: Any] in
        ["id": name, "state": name == "q-front" ? "unknown" : "idle",
         "source": source(name == "q-front" ? "missing" : "available")]
    }
    let object: [String: Any] = [
        "schema_version": schema, "kind": kind, "observed_at": 1_800_000_000.0,
        "machine": ["installation_id": orNull(machine?.uuidString), "boot_session_id": NSNull()],
        "process_source": source(processStatus),
        "build_lease": ["source": source(rootStatus), "configured_capacity": orNull(capacity),
                        "capacity_source": source(capacityStatus), "resources": slots,
                        "lanes": lanes ?? defaultLanes],
        "queues": queues, "jobs": [],
    ]
    return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

private func client(_ executor: ScriptedExecutor, clock: TickingClock = TickingClock(),
                    machine: UUID? = nil, boot: UUID? = nil) -> ObservationClient {
    let config = ObservationConfig(adapter: URL(fileURLWithPath: "/adapter.py"),
                                   roots: ObservationRoots(leases: URL(fileURLWithPath: "/lease"),
                                                           queues: URL(fileURLWithPath: "/queues")),
                                   machine: machine, boot: boot)
    return ObservationClient(config: config, executor: executor, clock: FixedWall(), monotonic: clock)
}

// MARK: - Real-source helpers

func observationFingerprint(_ root: URL) throws -> [String] {
    var records: [String] = []
    let manager = FileManager.default
    var paths = [root.path]
    if let walker = manager.enumerator(atPath: root.path) { paths += walker.compactMap { $0 as? String }.map { root.path + "/" + $0 } }
    for path in paths.sorted() {
        let attributes = try manager.attributesOfItem(atPath: path)
        var digest = "-"
        if (attributes[.type] as? FileAttributeType) == .typeRegular {
            digest = SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: path))).map { String(format: "%02x", $0) }.joined()
        }
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        records.append("\(path)|\(attributes[.size] ?? 0)|\(modified)|\(attributes[.posixPermissions] ?? 0)|\(digest)")
    }
    return records
}
private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("control-observation-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root.resolvingSymlinksInPath()
}
private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: false, encoding: .utf8)
}
private func realConfig(root: URL, adapter: URL, queues: URL? = nil) -> ObservationConfig {
    var config = ObservationConfig(adapter: adapter, roots: ObservationRoots(leases: root.appendingPathComponent("lease"), queues: root),
                                   machine: machineID, boot: bootID)
    config.config = root.appendingPathComponent("build-lease.conf")
    config.queues = queues
    return config
}
private func realClient(root: URL, queues: URL) -> ObservationClient {
    let config = realConfig(root: root, adapter: ObservationConfig.defaultAdapter, queues: queues)
    return ObservationClient(config: config, executor: ProcessExecutor(script: config.adapter), clock: FixedWall())
}

@Suite(.serialized) @MainActor struct ObservationTests {
    // MARK: Mapping and states

    // B-60. A client mints one generation for its whole life, so the restart sequence is fed to
    // the pinned Core reducer the client uses, seeded with what a real client read produced.
    @Test func aSecondRestartRecoversAndTheFirstRestartsLateReportChangesNothing() async throws {
        let clock = TickingClock()
        let read = await client(ScriptedExecutor([.success(adapterJSON(slots: [slot(1, held: "A verify"), slot(2)]))]),
                                clock: clock, machine: machineID).observe()
        let seed = try #require(read.snapshot)
        #expect(seed.status == .current)
        let a = try #require(seed.generation), b = UUID(), c = UUID()
        var reducer = SourceSnapshotReducer(source: seed.source)
        func receive(_ generation: UUID, _ sequence: UInt64, _ kind: SnapshotEventKind,
                     _ values: SnapshotValues) -> SourceSnapshot {
            clock.advance(seconds: 1)
            reducer.apply(SnapshotEvent(source: seed.source, generation: generation, sequence: sequence,
                observedAtNanoseconds: nil, receivedAtNanoseconds: clock.nowNanoseconds(), kind: kind, values: values))
            return reducer.snapshot(clock: clock)
        }
        func values(_ label: String) -> SnapshotValues { SnapshotValues(jobs: ["job": .unknown(knownLabel: label)]) }
        let initial = receive(a, try #require(seed.sequence), .full, seed.values)
        #expect(initial.status == .current && initial.values == seed.values)
        // Restart B is first seen in a delta: unknown, holding A's values, until a full arrives.
        let gap = receive(b, 1, .delta, values("B"))
        #expect(gap.status == .unknown && gap.snapshotRequired)
        #expect(gap.values == seed.values)
        // Restart C's first full is current straight away.
        let recovered = receive(c, 1, .full, values("C"))
        #expect(recovered.status == .current && recovered.issue == nil)
        #expect(recovered.generation == c && recovered.values == values("C"))
        // B's late full is refused and C's values stay; C's next full is current again.
        let late = receive(b, 2, .full, values("late B"))
        #expect(late.issue == .outOfOrder && late.snapshotRequired)
        #expect(late.generation == c && late.values == values("C"))
        let next = receive(c, 2, .full, values("C again"))
        #expect(next.status == .current && next.values == values("C again"))
    }

    @Test func suppliedHeldSlotShowsOneJobWithQualifiedProcess() async throws {
        let executor = ScriptedExecutor([.success(adapterJSON(slots: [slot(1, held: "S-02 verify"), slot(2)]))])
        let result = await client(executor, boot: bootID).observe()
        let snapshot = try #require(result.snapshot)
        #expect(snapshot.status == .current)
        let state = StudioState(result)
        #expect(state.status == .testing)
        #expect(state.jobLabels == ["S-02 verify"])
        #expect(state.availableCapacity == 1)
        let resource = try #require(snapshot.values.resources["numbered:slot-1"])
        #expect(resource.identity.localResourceID == "slot-1")
        #expect(resource.process?.processID == 4242)
        #expect(resource.process?.bootGeneration == bootID)
        #expect(snapshot.values.jobs["numbered:slot-1"] == .unknown(knownLabel: "S-02 verify"))
        // A missing boot identity leaves the process unqualified instead of inventing one.
        let noBoot = await client(ScriptedExecutor([.success(adapterJSON(slots: [slot(1, held: "x")]))])).observe()
        #expect(try #require(noBoot.snapshot).values.resources["numbered:slot-1"]?.process == nil)
    }

    @Test func emptyAuthoritativeSourceAloneYieldsIdle() async throws {
        let result = await client(ScriptedExecutor([.success(adapterJSON(slots: [slot(1), slot(2)]))])).observe()
        let state = StudioState(result)
        #expect(state.status == .idle)
        #expect(state.lastKnownJobCount == 0)
        #expect(state.availableCapacity == 2)
    }

    @Test func nothingBelowAFullReadYieldsIdleOrCapacity() async throws {
        let cases: [(String, Data)] = [
            ("missing root", adapterJSON(slots: [], rootStatus: "missing")),
            ("unavailable process table", adapterJSON(slots: [slot(1), slot(2)], processStatus: "unavailable")),
            ("unknown capacity", adapterJSON(slots: [], capacity: nil, capacityStatus: "missing")),
            ("unknown slot", adapterJSON(slots: [slot(1, held: "x", state: "unknown"), slot(2)])),
            ("unreadable lane", adapterJSON(slots: [slot(1), slot(2)], lanes: [
                ["id": "q", "state": "unknown", "source": source("unavailable", reason: "denied")]])),
            ("unreadable ticket", adapterJSON(slots: [slot(1), slot(2)], lanes: [
                ["id": "q", "state": "unknown", "source": source("available")]])),
        ]
        for (name, data) in cases {
            let result = await client(ScriptedExecutor([.success(data)])).observe()
            let state = StudioState(result)
            #expect(state.status == .unknown, Comment(rawValue: name))
            #expect(state.availableCapacity == nil, Comment(rawValue: name))
            #expect(state.jobLabels.isEmpty, Comment(rawValue: name))
            #expect(result.degraded != nil, Comment(rawValue: name))
        }
    }

    @Test func partialObservationRetainsAgeAndReportsUnknownNotIdle() async throws {
        let clock = TickingClock()
        let executor = ScriptedExecutor([
            .success(adapterJSON(slots: [slot(1, held: "job"), slot(2)])),
            .success(adapterJSON(slots: [slot(1, held: "job", state: "unknown"), slot(2)])),
            .failure(ObservationError.timedOut),
            .success(Data("not json".utf8)),
        ])
        let observer = client(executor, clock: clock)
        #expect(StudioState(await observer.observe()).status == .testing)
        clock.advance(seconds: 7)
        let partial = StudioState(await observer.observe())
        #expect(partial.status == .unknown)
        #expect(partial.ageSeconds == 7)
        #expect(partial.lastKnownJobCount == 1)
        #expect(partial.availableCapacity == nil)
        clock.advance(seconds: 5)
        let unreadable = StudioState(await observer.observe())
        #expect(unreadable.status == .unknown)
        #expect(unreadable.ageSeconds == 12)
        #expect(unreadable.degraded == .adapterFailed)
        clock.advance(seconds: 1)
        let malformed = StudioState(await observer.observe())
        #expect(malformed.status == .unknown)
        #expect(malformed.ageSeconds == 13)
        #expect(malformed.lastKnownJobCount == 1)
    }

    @Test func recoveryFromUnknownNeedsAFullRead() async throws {
        let executor = ScriptedExecutor([
            .success(adapterJSON(slots: [slot(1), slot(2)])),
            .failure(ObservationError.failed(1)),
            .success(adapterJSON(slots: [slot(1), slot(2)])),
        ])
        let observer = client(executor)
        #expect(StudioState(await observer.observe()).status == .idle)
        #expect(StudioState(await observer.observe()).status == .unknown)
        #expect(StudioState(await observer.observe()).status == .idle)
    }

    @Test func staleObservationsAgeOutToUnknown() async throws {
        let clock = TickingClock()
        let observer = client(ScriptedExecutor([.success(adapterJSON(slots: [slot(1), slot(2)])),
                                                .failure(ObservationError.timedOut)]), clock: clock)
        _ = await observer.observe()
        clock.advance(seconds: 45)
        let state = StudioState(await observer.observe())
        #expect(state.status == .unknown)
        #expect(state.ageSeconds == 45)
    }

    @Test func unsuppliedIdentityOrUnsupportedSchemaClaimsNothing() async throws {
        let noIdentity = await client(ScriptedExecutor([.success(adapterJSON(slots: [slot(1), slot(2)], machine: nil))])).observe()
        #expect(noIdentity.snapshot == nil)
        #expect(noIdentity.degraded == .identityNotSupplied)
        #expect(StudioState(noIdentity) == StudioState(status: .unknown, jobLabels: [], ageSeconds: nil,
                                                       lastKnownJobCount: nil, availableCapacity: nil,
                                                       degraded: .identityNotSupplied))
        for data in [adapterJSON(slots: [], kind: "worker_resource_observation"), adapterJSON(slots: [], schema: 2)] {
            let result = await client(ScriptedExecutor([.success(data)]), machine: machineID).observe()
            #expect(result.degraded == .schemaUnsupported)
            #expect(StudioState(result).status == .unknown)
        }
        // An identity supplied by the caller outranks the adapter's own report.
        let supplied = await client(ScriptedExecutor([.success(adapterJSON(slots: [slot(1), slot(2)], machine: nil))]),
                                    machine: machineID).observe()
        #expect(StudioState(supplied).status == .idle)
    }

    @Test func processStartParsingIsStrict() {
        #expect(ObservationMapper.processStartNanoseconds("Mon Dec  7 09:00:00 2026") != nil)
        #expect(ObservationMapper.processStartNanoseconds("garbage") == nil)
        #expect(ObservationMapper.processStartNanoseconds("") == nil)
    }

    @Test func queueEventSourcesNeverImplyIdleOrCurrentQueue() async throws {
        let queues: [[String: Any]] = [["name": "lvla", "state": "unknown", "source": source(),
                                        "events": [["event": "enqueued"], ["event": "landed"]]]]
        let result = await client(ScriptedExecutor([.success(adapterJSON(slots: [slot(1), slot(2)], queues: queues))])).observe()
        #expect(result.queues == [QueueObservation(name: "lvla", sourceStatus: "available", eventCount: 2)])
        #expect(StudioState(result).status == .idle)  // idle is the lease source's claim, not the queue's
    }

    // MARK: Read-only command surface

    @Test func commandVectorIsFixedAndPermitted() throws {
        var config = ObservationConfig(adapter: URL(fileURLWithPath: "/a/verification-fleet.py"),
                                       roots: ObservationRoots(leases: URL(fileURLWithPath: "/lease"), queues: URL(fileURLWithPath: "/q")),
                                       machine: machineID, boot: bootID)
        config.config = URL(fileURLWithPath: "/c.conf"); config.queues = URL(fileURLWithPath: "/queues.json")
        let args = config.arguments(now: Date(timeIntervalSince1970: 5))
        #expect(args.prefix(4) == ["-B", "/a/verification-fleet.py", "--mode", "studio"])
        #expect(ProcessExecutor.permits(args, script: config.adapter))
        for forbidden in ["--simulator-root", "--sequence"] {
            #expect(!ProcessExecutor.permits(args + [forbidden, "x"], script: config.adapter))
        }
        #expect(!ProcessExecutor.permits(["-c", "print(1)"], script: config.adapter))
        #expect(!ProcessExecutor.permits(["-B", "/other.py", "--mode", "studio"], script: config.adapter))
        #expect(!ProcessExecutor.permits(["-B", "/a/verification-fleet.py", "--mode", "worker"], script: config.adapter))
        #expect(!ProcessExecutor.permits(args + ["--now"], script: config.adapter))
    }

    @Test func executorRefusesUnlistedCommandsAndSurfacesFailure() async throws {
        let refusing = ProcessExecutor(script: URL(fileURLWithPath: "/a/verification-fleet.py"))
        await #expect(throws: ObservationError.refusedCommand) { try await refusing.execute(["-c", "import os"]) }
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let failing = root.appendingPathComponent("exit3.py")
        try write("import sys\nsys.exit(3)\n", to: failing)
        await #expect(throws: ObservationError.failed(3)) {
            try await ProcessExecutor(script: failing).execute(["-B", failing.path, "--mode", "studio"])
        }
        let slow = root.appendingPathComponent("slow.py")
        try write("import time\ntime.sleep(30)\n", to: slow)
        var timed = ProcessExecutor(script: slow); timed.timeout = 0.5
        await #expect(throws: ObservationError.timedOut) { try await timed.execute(["-B", slow.path, "--mode", "studio"]) }
        let loud = root.appendingPathComponent("loud.py")
        try write("print('x' * 5000)\n", to: loud)
        var capped = ProcessExecutor(script: loud); capped.outputLimit = 100
        await #expect(throws: ObservationError.outputTooLarge) { try await capped.execute(["-B", loud.path, "--mode", "studio"]) }
    }

    @Test func snapshotFileExecutorReadsOnlyItsFile() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("snapshot.json")
        try adapterJSON(slots: [slot(1, held: "injected"), slot(2)]).write(to: file)
        let config = ObservationConfig(adapter: URL(fileURLWithPath: "/never-run.py"),
                                       roots: ObservationConfig.defaultRoots, machine: machineID)
        let result = await ObservationClient(config: config, executor: SnapshotFileExecutor(file: file), clock: FixedWall()).observe()
        #expect(StudioState(result).jobLabels == ["injected"])
        let missing = await ObservationClient(config: config, executor: SnapshotFileExecutor(file: root.appendingPathComponent("none.json")),
                                              clock: FixedWall()).observe()
        #expect(StudioState(missing).status == .unknown)
    }

    // MARK: The real adapter against isolated roots, source fingerprints unchanged

    @Test func realAdapterReadsEveryStateWithoutChangingTheSource() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let lease = root.appendingPathComponent("lease")
        let start = "Mon Dec  7 09:00:00 2026"
        let launcher = try studioAdapterLauncher(in: root)
        try writeStudioInventory(in: root, processes: ["4242": start])
        let config = realConfig(root: root, adapter: launcher)
        // Inspect the very bytes mapped by Control. A second adapter read could miss the failure.
        func read(expecting degradation: DegradedReason? = nil) async throws -> ObservationResult {
            let before = try observationFingerprint(root)
            let raw = try await ProcessExecutor(script: config.adapter).execute(config.arguments(now: FixedWall().now()))
            #expect(try observationFingerprint(root) == before)
            let source = try AdapterObservation.decode(raw).processSource
            let result = await ObservationClient(config: config, executor: ScriptedExecutor([.success(raw)]),
                                                 clock: FixedWall()).observe()
            let detail: Comment = "Inventory \(source.status), reason \(source.reason ?? "none"), degraded \(String(describing: result.degraded))"
            #expect(result.degraded == degradation, detail)
            let unavailable = degradation == .sourceIncomplete("process table unavailable")
            #expect(source.status == (unavailable ? "unavailable" : "available"), detail)
            #expect(source.reason == (unavailable ? "fixture process inventory unavailable" : nil), detail)
            return result
        }
        try write("slots=3\n", to: root.appendingPathComponent("build-lease.conf"))
        try write("4242\nS-02 live label\n\(start)\n", to: lease.appendingPathComponent("slot-1/owner"))
        // slot-2 names a process that cannot exist; slot-3 is absent (idle after a successful listing).
        try write("999999\nghost\nMon Dec  7 09:00:00 2026\n", to: lease.appendingPathComponent("slot-2/owner"))
        try FileManager.default.createDirectory(at: lease.appendingPathComponent("q"), withIntermediateDirectories: true)
        let populated = try await read(expecting: .sourceIncomplete("slot slot-2 unknown"))
        // The stale owner keeps the whole read partial: unknown, never idle, never free capacity.
        let state = StudioState(populated)
        #expect(state.status == .unknown)
        #expect(state.availableCapacity == nil)

        try FileManager.default.removeItem(at: lease.appendingPathComponent("slot-2"))
        let healed = try await read()
        #expect(StudioState(healed).status == .testing)
        #expect(StudioState(healed).jobLabels == ["S-02 live label"])
        #expect(StudioState(healed).availableCapacity == 2)

        try writeStudioInventory(in: root, processes: nil)
        let unknown = try await read(expecting: .sourceIncomplete("process table unavailable"))
        #expect(StudioState(unknown).status == .unknown)
        #expect(StudioState(unknown).jobLabels.isEmpty)
        #expect(StudioState(unknown).availableCapacity == nil)

        try writeStudioInventory(in: root, processes: ["4242": start])
        try FileManager.default.removeItem(at: lease.appendingPathComponent("slot-1"))
        let idle = try await read()
        #expect(StudioState(idle).status == .idle)
        #expect(StudioState(idle).availableCapacity == 3)

        // A partially written owner record and a missing root are unknown, not idle.
        try write("4242\nhalf", to: lease.appendingPathComponent("slot-3/owner"))
        let partial = try await read(expecting: .sourceIncomplete("slot slot-3 unknown"))
        #expect(StudioState(partial).status == .unknown)
        try FileManager.default.removeItem(at: lease)
        let missingRoot = try await read(expecting: .sourceIncomplete("lease root missing"))
        #expect(StudioState(missingRoot).status == .unknown)
        #expect(StudioState(missingRoot).availableCapacity == nil)
    }

    @Test func queueDiscoveryFollowsPointerFileWorktrees() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let common = root.appendingPathComponent("main/.git")
        let worktreeGit = common.appendingPathComponent("worktrees/wt")
        try write("{\"ts\":\"1\",\"event\":\"enqueued\",\"branch\":\"b\",\"commit\":\"c\"}\n", to: common.appendingPathComponent("lvla-queue/events.jsonl"))
        try write("../..\n", to: worktreeGit.appendingPathComponent("commondir"))
        let worktree = root.appendingPathComponent("wt")
        try write("gitdir: \(worktreeGit.path)\n", to: worktree.appendingPathComponent(".git"))
        let descriptors = root.appendingPathComponent("queues.json")
        try write("[{\"name\":\"lvla-events\",\"repo\":\"\(worktree.path)\",\"source\":\"lvla-queue/events.jsonl\"}]", to: descriptors)
        try write("slots=1\n", to: root.appendingPathComponent("build-lease.conf"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("lease"), withIntermediateDirectories: true)
        let before = try observationFingerprint(root)
        let result = await realClient(root: root, queues: descriptors).observe()
        #expect(try observationFingerprint(root) == before)
        #expect(result.queues == [QueueObservation(name: "lvla-events", sourceStatus: "available", eventCount: 1)])
        // Event history is not current queue state: the row is still the lease source's claim only.
        #expect(StudioState(result).status == .idle)
        // A repository with no resolvable common directory reports an unavailable source.
        try write("[{\"name\":\"gone\",\"repo\":\"\(root.path)/nowhere\",\"source\":\"x.jsonl\"}]", to: descriptors)
        let gone = await realClient(root: root, queues: descriptors).observe()
        #expect(gone.queues == [QueueObservation(name: "gone", sourceStatus: "unavailable", eventCount: 0)])
    }

    // MARK: Launcher options and rendering

    @Test func launcherOptionsValidateLiveSources() throws {
        let options = try PreviewOptions.parse(["--observe", "live", "--lease-root", "/tmp/root", "--machine-id", machineID.uuidString,
                                                "--boot-id", bootID.uuidString, "--adapter", "/a.py", "--lease-config", "/c",
                                                "--queues", "/q.json", "--capture", "-"])
        let observe = try #require(options.observe)
        #expect(observe.leaseRoot?.path == "/tmp/root")
        let configuration = observe.configuration()
        #expect(configuration.machine == machineID && configuration.boot == bootID)
        #expect(configuration.roots.leases.path == "/tmp/root")
        #expect(observe.executor() is ProcessExecutor)
        let injected = try #require(PreviewOptions.parse(["--observe-snapshot", "/s.json"]).observe)
        #expect(injected.executor() is SnapshotFileExecutor)
        #expect(try PreviewOptions.parse([]).observe == nil)
        for args in [["--observe", "dead"], ["--observe", "live", "--fixture", "active"], ["--lease-root", "relative"],
                     ["--machine-id", "not-a-uuid"], ["--boot-id", "x"], ["--queues", "q.json"]] {
            #expect(throws: (any Error).self) { try PreviewOptions.parse(args) }
        }
    }

    @Test func liveCardsRenderDistinctNativeStatesInEveryLanguage() throws {
        func state(_ status: StudioState.Status, jobs: [String] = [], age: Int? = nil) -> StudioState {
            StudioState(status: status, jobLabels: jobs, ageSeconds: age, lastKnownJobCount: nil, availableCapacity: nil, degraded: nil)
        }
        let cards = [state(.testing, jobs: ["S-02 verify"], age: 3), state(.idle, age: 3), state(.unknown, age: 31), state(.unknown)]
        var renders: [Data] = []
        for card in cards {
            let png = try NativeCapture.png(CardContent.live(card))
            #expect(try #require(NSBitmapImageRep(data: png)).pixelsWide == 1100)
            renders.append(png)
        }
        #expect(Set(renders).count == 4)
        let content = CardContent.live(cards[2])
        #expect(content.statusKey == "Unknown" && content.jobCount == nil && content.ageSeconds == 31)
        #expect(CardContent.live(cards[0]).jobCount == 1)
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in ["Live observation", "Verification job in progress", "No jobs held in the observed source",
                        "Source could not be read. Last state is unknown.", "Read-only observation of the Studio lease source.",
                        "Live observation is not gate or landing evidence.", "Studio live overview", "observed.age",
                        "Observation unavailable. Last state is unknown."] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING")
            }
            #expect(PreviewStrings.age(31, language: language).contains("31"))
            #expect(try NativeCapture.png(CardContent.live(cards[0]), language: language).count > 10_000)
        }
        #expect(PreviewStrings.age(5) == "Observed 5 s ago")
    }

    @Test func modelPublishesObservedStateAndCaptureUsesIt() async throws {
        let executor = ScriptedExecutor([.success(adapterJSON(slots: [slot(1, held: "job"), slot(2)]))])
        let model = StudioModel(client: client(executor))
        #expect(model.state == .notObserved)
        await model.refresh()
        #expect(model.state.status == .testing)
        #expect(executor.calls.count == 1)
        #expect(ProcessExecutor.permits(executor.calls[0], script: URL(fileURLWithPath: "/adapter.py")))
        let options = try PreviewOptions.parse(["--capture", "/dev/null/never.png", "--observe-snapshot", "/s.json"])
        #expect(throws: (any Error).self) { try NativeCapture.write(options, live: model.state) }
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let out = root.appendingPathComponent("live.png")
        try NativeCapture.write(try PreviewOptions.parse(["--capture", out.path, "--observe-snapshot", "/s.json"]), live: model.state)
        #expect(try samePicture(Data(contentsOf: out), NativeCapture.png(CardContent.live(model.state))))
        let blocking = LiveCapture.observeOnce(StudioModel(client: client(ScriptedExecutor([.success(adapterJSON(slots: [slot(1), slot(2)]))]))))
        #expect(blocking.status == .idle)
    }
}
