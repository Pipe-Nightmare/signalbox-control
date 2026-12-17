import AppKit
import CryptoKit
import Foundation
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxControl

// MARK: - Builders (adapter schema 1, run-envelope contract)
private final class Script: PresentationExecutor {
    var responses: [Result<Data, Error>]
    var calls: [[String]] = []
    init(_ responses: [Result<Data, Error>]) { self.responses = responses }
    func execute(_ arguments: [String]) async throws -> Data {
        calls.append(arguments)
        return try responses.removeFirst().get()
    }
}
private struct Wall: PresentationClock { func now() -> Date { Date(timeIntervalSince1970: 1_800_000_000) } }
private final class Ticking: MonotonicClock, @unchecked Sendable {
    var now: UInt64 = 1_000_000_000_000
    func nowNanoseconds() -> UInt64 { now }
}
private let hostA = UUID(uuidString: "aaaaaaaa-0000-4000-8000-000000000001")!
private let hostB = UUID(uuidString: "bbbbbbbb-0000-4000-8000-000000000002")!
private let controller = UUID(uuidString: "cccccccc-0000-4000-8000-000000000003")!
private let instance = UUID(uuidString: "dddddddd-0000-4000-8000-000000000004")!
private let bootID = UUID(uuidString: "99999999-2222-3333-4444-555555555555")!
private func hash(_ character: Character) -> String { String(repeating: character, count: 40) }
private func orNull(_ value: Any?) -> Any { value ?? NSNull() }

private func item(_ repo: String, _ kind: String, _ id: String, title: String?, revision: String = "5") -> [String: Any] {
    var result: [String: Any] = ["identity": ["repository": ["key": repo], "sourceRevision": hash(Character(revision)),
                                              "kind": kind, "id": id]]
    if let title { result["title"] = title }
    return result
}
private func member(_ repo: String, branch: String? = nil, submitted: String? = nil, items: [[String: Any]]) -> [String: Any] {
    var result: [String: Any] = ["repository": ["key": repo], "workItems": items]
    if let branch { result["branch"] = branch }
    if let submitted { result["submittedCommit"] = submitted }
    return result
}
private func envelope(run: String, repo: String, branch: String? = "slice/03", submitted: String? = nil,
                      commit: String? = nil, tree: String? = nil, attempt: Int? = 1,
                      members: [[String: Any]]) -> [String: Any] {
    var result: [String: Any] = [
        "version": 1,
        "identity": ["controller": ["machine": ["installationID": controller.uuidString], "instanceID": instance.uuidString, "epoch": 3],
                     "runID": run],
        "repository": ["key": repo], "batchMembers": members, "stage": "testing"]
    if let branch { result["branch"] = branch }
    if let submitted { result["submittedCommit"] = submitted }
    if let commit { result["candidateCommit"] = commit }
    if let tree { result["candidateTree"] = tree }
    if let attempt { result["attemptGeneration"] = attempt }
    return result
}
private func run(_ n: Int) -> String { String(format: "eeeeeeee-0000-4000-8000-%012d", n) }
private func decode(_ envelope: [String: Any]) throws -> RunEnvelope {
    try JSONDecoder().decode(RunEnvelope.self, from: JSONSerialization.data(withJSONObject: envelope))
}
private func held(_ slot: Int, pid: Int, label: String?, correlation: String = "unknown",
                  envelope: Any? = nil, method: String? = nil, revision: String? = nil,
                  start: String = "Mon Dec  7 09:00:00 2026") -> [String: Any] {
    var result: [String: Any] = ["id": "slot-\(slot)", "pool": "numbered", "state": "held",
                                 "source": ["status": "available", "reason": NSNull()],
                                 "label": orNull(label), "correlation": correlation,
                                 "identity": ["pid": pid, "process_start": start]]
    if let envelope { result["envelope"] = envelope }
    if method != nil || revision != nil {
        result["correlation_source"] = ["method": orNull(method), "source_revision": orNull(revision)]
    }
    return result
}
private func idle(_ slot: Int) -> [String: Any] {
    ["id": "slot-\(slot)", "pool": "numbered", "state": "idle", "source": ["status": "available", "reason": NSNull()],
     "identity": NSNull(), "label": NSNull(), "correlation": "unknown"]
}
private func registration(_ name: String, _ envelope: [String: Any], revision: String,
                          commit: String = hash("b"), tree: String = hash("c")) -> [String: Any] {
    ["name": name, "status": "available", "correlation": "explicit", "envelope": envelope,
     "candidate_commit": commit, "candidate_tree": tree, "source_revision": revision,
     "source": ["status": "available", "reason": NSNull()], "reason": NSNull(),
     "owner": ["pid": 1234, "process_start": "x", "machine_id": hostA.uuidString.lowercased(), "boot_session_id": "b"]]
}
private func adapter(machine: UUID = hostA, slots: [[String: Any]], jobs: [[String: Any]]? = [], capacity: Int = 3) -> AdapterObservation {
    try! AdapterObservation.decode(adapterData(machine: machine, slots: slots, jobs: jobs, capacity: capacity))
}
private func adapterData(machine: UUID = hostA, slots: [[String: Any]], jobs: [[String: Any]]? = [], capacity: Int = 3) -> Data {
    var object: [String: Any] = [
        "schema_version": 1, "kind": "studio_observation", "observed_at": 1_800_000_000.0,
        "machine": ["installation_id": machine.uuidString, "boot_session_id": NSNull()],
        "process_source": ["status": "available", "reason": NSNull()],
        "build_lease": ["source": ["status": "available", "reason": NSNull()], "configured_capacity": capacity,
                        "capacity_source": ["status": "available", "reason": NSNull()], "resources": slots,
                        "lanes": ["q", "q-short", "q-gate"].map { ["id": $0, "state": "idle", "source": ["status": "available", "reason": NSNull()]] }],
        "queues": []]
    if let jobs { object["jobs"] = jobs }
    return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}
private func client(_ script: Script, ticking: Ticking = Ticking()) -> ObservationClient {
    let config = ObservationConfig(adapter: URL(fileURLWithPath: "/adapter.py"),
                                   roots: ObservationRoots(leases: URL(fileURLWithPath: "/lease"), queues: URL(fileURLWithPath: "/q")),
                                   machine: hostA)
    return ObservationClient(config: config, executor: script, clock: Wall(), monotonic: ticking)
}
private func machine(_ id: UUID) -> MachineIdentity { MachineIdentity(installationID: id) }

// MARK: - Real-source helpers
private func fingerprint(_ root: URL) throws -> [String] {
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
func writeStudioInventory(in root: URL, processes: [String: String]?) throws {
    try write(try json(["adapter": ObservationConfig.defaultAdapter.path, "processes": orNull(processes)]),
              to: root.appendingPathComponent("process-inventory.json"))
}

// Run the real adapter CLI in a child process, supplying only the process inventory that
// its Studio collector normally gets from ps. All lease and registration reads stay real.
func studioAdapterLauncher(in root: URL) throws -> URL {
    let launcher = root.appendingPathComponent("studio-adapter.py")
    try write("""
        import json
        import runpy
        import sys
        from pathlib import Path

        fixture = json.loads(Path(__file__).with_name("process-inventory.json").read_text())
        adapter = Path(fixture["adapter"])
        sys.path.insert(0, str(adapter.parent))
        from verification_fleet import snapshot

        def process_starts():
            processes = fixture["processes"]
            if processes is None:
                return None, "fixture process inventory unavailable"
            return {int(pid): start for pid, start in processes.items()}, None

        snapshot.process_starts = process_starts
        runpy.run_path(str(adapter), run_name="__main__")
        """, to: launcher)
    return launcher
}
private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("control-identity-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    // The adapter compares `Path.resolve()`, so use the kernel's canonical path, not Foundation's.
    guard let real = realpath(root.path, nil) else { return root.resolvingSymlinksInPath() }
    defer { free(real) }
    return URL(fileURLWithPath: String(cString: real))
}
private func write(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}
private func write(_ text: String, to url: URL) throws { try write(Data(text.utf8), to: url) }
private func json(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) }

// MARK: - Matching the overview (S-38)
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
/// The overview replay's arguments with the inspector in front, as the slice's demonstration passes them.
private func inspectorReplay() -> [String] {
    let fixture = { repository.appendingPathComponent("Tests/Fixtures/" + $0).path }
    return ["--observe-snapshot", fixture("studio-full.json"), "--pools-snapshot", fixture("pools-full.json"), "--runner-snapshot",
            fixture("lockkeeper/mixed.json"), "--devices-snapshot", fixture("devices-mixed.json"), "--destination", "inspector"]
}
/// One inspector row of a provenance, with every field the view can draw.
private func row(_ provenance: String, _ index: Int) -> JobInspectorContent.Row {
    let linked = provenance == "supplied" || provenance == "inferred"
    return JobInspectorContent.Row(
        id: "row-\(index)", host: "aaaaaaaa", provenance: provenance,
        provenanceDetail: provenance == "inferred" ? "unique-qualified-process-registration" : provenance == "unavailable" ? "metadata does not exist"
            : provenance == "unlinked" ? "verify-app.sh orchard-ios S-12" : nil,
        sourceRevision: linked ? hash("5") : nil, repository: linked ? "alpha" : nil, runID: nil,
        branch: linked ? "slice/03" : nil, submittedCommit: linked ? hash("a") : nil, candidateCommit: linked ? hash("b") : nil,
        candidateTree: linked ? hash("c") : nil, stage: linked ? "testing" : nil,
        leaseLabel: provenance == "supplied" ? nil : "verify-app.sh orchard-ios S-12", heldSlots: provenance == "supplied" ? [] : ["numbered:slot-\(index)"],
        members: linked ? [JobInspectorContent.Member(repository: "alpha", branch: "slice/03", submittedCommit: hash("a"),
                                                      items: [JobInspectorContent.Item(repository: "alpha", kind: "slice", id: "S-03", title: "Three", sourceRevision: hash("5"))])] : [],
        itemCount: linked ? 1 : 0, isLastKnown: false)
}
/// A live card whose inspector shows one job of each provenance, last known or not.
@MainActor private func everyProvenance(lastKnown: Bool) -> CardContent {
    var card = CardContent.live(StudioState(status: .testing, jobLabels: ["x"], ageSeconds: 2, lastKnownJobCount: 4, availableCapacity: 1,
                                            degraded: lastKnown ? .adapterFailed : nil, identities: [], identitiesAreLastKnown: lastKnown))
    var inspector = JobInspectorContent([], lastKnown: lastKnown)
    inspector.rows = JobRowView.provenances.enumerated().map { row($0.element, $0.offset + 1) }
    card.inspector = inspector
    return card
}
private func systemColours(_ appearance: CaptureAppearance) throws -> [String: Palette.Value] {
    var found: [String: Palette.Value] = [:]
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        for (name, colour) in [("orange", NSColor.systemOrange), ("green", NSColor.systemGreen), ("blue", NSColor.systemBlue)] {
            if let srgb = colour.usingColorSpace(.sRGB) {
                found[name] = Palette.Value(red: Double(srgb.redComponent), green: Double(srgb.greenComponent), blue: Double(srgb.blueComponent))
            }
        }
    }
    try #require(found.count == 3)
    return found
}
/// How many pixels of a capture are each system colour, within one step.
private func systemPixels(_ capture: Capture, _ appearance: CaptureAppearance) throws -> [String: Int] {
    var counts: [String: Int] = [:]
    for (name, colour) in try systemColours(appearance) {
        let matches = try capture.matcher(colour)
        var count = 0
        for y in 0..<capture.height { for x in 0..<capture.width where matches(x, y) { count += 1 } }
        if count > 0 { counts[name] = count }
    }
    return counts
}

@Suite(.serialized) @MainActor struct JobIdentityTests {
    // MARK: Distinct identity
    @Test func duplicateSliceAndPIDValuesOnDifferentHostsAndReposStayDistinct() throws {
        let alpha1 = envelope(run: run(1), repo: "alpha", members: [member("alpha", items: [item("alpha", "slice", "S-02", title: "Alpha two")])])
        let alpha2 = envelope(run: run(2), repo: "alpha", members: [member("alpha", items: [item("alpha", "slice", "S-02", title: "Alpha two")])])
        let beta = envelope(run: run(3), repo: "beta", members: [member("beta", items: [item("beta", "slice", "S-02", title: "Beta two")])])
        let observationA = adapter(machine: hostA, slots: [
            held(1, pid: 4242, label: "S-02 verify", correlation: "inferred", envelope: alpha1, method: "unique-qualified-process-registration", revision: "r1"),
            held(2, pid: 4243, label: "S-02 verify"),
            held(3, pid: 4244, label: "S-02 verify", correlation: "inferred", envelope: alpha2, method: "unique-qualified-process-registration", revision: "r2")])
        let observationB = adapter(machine: hostB, slots: [
            held(1, pid: 4242, label: "S-02 verify", correlation: "inferred", envelope: beta, method: "unique-qualified-process-registration", revision: "r3"),
            held(2, pid: 4243, label: "S-02 verify")])
        let rows = IdentityJoiner().join([(machine(hostB), observationB), (machine(hostA), observationA)])
        #expect(rows.count == 5)
        #expect(Set(rows.map(\.id)).count == 5)
        // The same slice ID in one repo, on one host, in two different runs stays two rows.
        let alphaRows = rows.filter { $0.envelope?.repository.key == "alpha" }
        #expect(alphaRows.count == 2)
        #expect(alphaRows.allSatisfy { $0.workItems.map(\.id) == ["S-02"] })
        // The same slice ID in another repository, and the same PID on another host, are not merged.
        #expect(rows.filter { $0.workItems.map(\.id) == ["S-02"] }.map { $0.envelope?.repository.key }.sorted { ($0 ?? "") < ($1 ?? "") } == ["alpha", "alpha", "beta"])
        let unlinked = rows.filter(\.isUnlinked)
        #expect(unlinked.count == 2)
        #expect(Set(unlinked.map(\.host)).count == 2)
        #expect(unlinked.allSatisfy { $0.leaseLabel == "S-02 verify" && $0.heldSlots == ["numbered:slot-2"] })
        // Stable order: host first, then run rows before unlinked rows.
        #expect(rows.map(\.host.installationID.uuidString) == rows.map(\.host.installationID.uuidString).sorted())
        #expect(rows.firstIndex { $0.host == machine(hostA) && $0.isUnlinked }! > rows.firstIndex { $0.host == machine(hostA) }!)
    }
    @Test func theSameRunHeldInTwoSlotsIsOneRowNamingBoth() throws {
        let shared = envelope(run: run(7), repo: "alpha", members: [member("alpha", items: [item("alpha", "slice", "S-03", title: nil)])])
        let rows = IdentityJoiner().join(adapter(slots: [
            held(1, pid: 11, label: "a", correlation: "inferred", envelope: shared, method: "m", revision: "r"),
            held(2, pid: 12, label: "b", correlation: "inferred", envelope: shared, method: "m", revision: "r")]), host: machine(hostA))
        #expect(rows.count == 1)
        #expect(rows[0].heldSlots == ["numbered:slot-1", "numbered:slot-2"])
        // A missing title stays missing; nothing is looked up or invented.
        #expect(rows[0].workItems.map(\.title) == [nil])
    }
    // MARK: Batches and unlinked jobs
    @Test func multiItemBatchExpandsToEveryMemberAndMissingMetadataIsUnlinked() throws {
        let batch = envelope(run: run(4), repo: "signalbox-control", members: [
            member("signalbox-core", branch: "slice/02", submitted: hash("1"), items: [
                item("signalbox-core", "slice", "S-02", title: "Identity records", revision: "6"),
                item("signalbox-core", "bug", "B-02", title: nil, revision: "6")]),
            member("signalbox-control", branch: "slice/03", submitted: hash("2"), items: [
                item("signalbox-control", "slice", "S-03", title: "Every job retains its batch identity", revision: "7")])])
        let rows = IdentityJoiner().join(adapter(slots: [
            held(1, pid: 100, label: "batch", correlation: "inferred", envelope: batch, method: "m", revision: "r"),
            held(2, pid: 101, label: "S-03 legacy label"),
            idle(3)]), host: machine(hostA))
        #expect(rows.count == 2)
        let row = try #require(rows.first { !$0.isUnlinked })
        #expect(row.members.count == 2)
        #expect(row.workItems.map { $0.repository + "/" + $0.kind + "/" + $0.id } ==
                ["signalbox-core/slice/S-02", "signalbox-core/bug/B-02", "signalbox-control/slice/S-03"])
        #expect(row.workItems.map(\.title) == ["Identity records", nil, "Every job retains its batch identity"])
        #expect(row.workItems.map(\.sourceRevision) == [hash("6"), hash("6"), hash("7")])
        #expect(row.members.map(\.branch) == ["slice/02", "slice/03"])
        let unlinked = try #require(rows.first { $0.isUnlinked })
        #expect(unlinked.provenance == .unlinked(label: "S-03 legacy label"))
        #expect(unlinked.envelope == nil && unlinked.members.isEmpty)
        // The view model says Unlinked job, never a guessed repository, and keeps the label as display data.
        let content = JobInspectorContent(rows)
        #expect(content.rows.map(\.provenance) == ["inferred", "unlinked"])
        #expect(content.rows[1].repository == nil && content.rows[1].leaseLabel == "S-03 legacy label")
        #expect(content.rows[0].itemCount == 3)
        // The adapter claiming `inferred` without an envelope it can show is still unlinked.
        let bare = IdentityJoiner().join(adapter(slots: [held(1, pid: 5, label: "x", correlation: "inferred")]), host: machine(hostA))
        #expect(bare.map(\.provenance) == [.unlinked(label: "x")])
        let nolabel = IdentityJoiner().join(adapter(slots: [held(1, pid: 5, label: nil)]), host: machine(hostA))
        #expect(nolabel.map(\.provenance) == [.unlinked(label: nil)])
    }
    @Test func submittedCommitDiffersFromCandidateTreeWithoutOverwritingEither() throws {
        let supplied = envelope(run: run(5), repo: "alpha", submitted: hash("a"), commit: nil, tree: nil,
                                members: [member("alpha", submitted: hash("d"), items: [item("alpha", "slice", "S-03", title: "T")])])
        let rows = IdentityJoiner().join(adapter(slots: [idle(1)], jobs: [registration("run-5", supplied, revision: "rev5", commit: hash("b"), tree: hash("c"))]),
                                         host: machine(hostA))
        let row = try #require(rows.first)
        #expect(row.provenance == .supplied(sourceRevision: "rev5"))
        #expect(row.heldSlots.isEmpty)
        #expect(row.envelope?.submittedCommit == hash("a"))
        #expect(row.members[0].submittedCommit == hash("d"))
        #expect(row.candidateCommit == hash("b") && row.candidateTree == hash("c"))
        let model = JobInspectorContent(rows).rows[0]
        #expect([model.submittedCommit, model.candidateCommit, model.candidateTree] == [hash("a"), hash("b"), hash("c")])
        #expect(model.members[0].submittedCommit == hash("d"))
        // A supplied candidate in the envelope itself stays exactly as supplied.
        let full = envelope(run: run(6), repo: "alpha", submitted: hash("a"), commit: hash("b"), tree: hash("c"), members: [])
        let fullRow = IdentityJoiner().join(adapter(slots: [idle(1)], jobs: [registration("run-6", full, revision: "rev6")]), host: machine(hostA))[0]
        #expect(fullRow.envelope?.candidateTree == hash("c") && fullRow.envelope?.submittedCommit == hash("a"))
    }
    // MARK: Provenance
    @Test func inferredJoinsRetainTheirMethodAndSourceRevision() async throws {
        let inferred = envelope(run: run(8), repo: "alpha", commit: hash("b"), tree: hash("c"),
                                members: [member("alpha", items: [item("alpha", "slice", "S-03", title: "Three")])])
        let observation = adapterData(slots: [
            held(1, pid: 90, label: "S-03", correlation: "inferred", envelope: inferred,
                 method: "unique-qualified-process-registration", revision: "rev8"), idle(2), idle(3)],
                                      jobs: [registration("run-8", inferred, revision: "rev8")])
        let result = await client(Script([.success(observation)])).observe()
        let row = try #require(result.identities.first)
        #expect(result.identities.count == 1)
        #expect(row.provenance == .inferred(method: "unique-qualified-process-registration", sourceRevision: "rev8"))
        #expect(row.heldSlots == ["numbered:slot-1"])
        #expect(row.candidateCommit == hash("b"))
        // Core carries the same distinction into the snapshot, not an unknown label.
        let value = try #require(result.snapshot?.values.jobs["numbered:slot-1"])
        #expect(value == .inferred(try decode(inferred)))
        // Explicit supplied metadata that is not held anywhere is listed, but is not a running job.
        let idleResult = await client(Script([.success(adapterData(slots: [idle(1), idle(2), idle(3)],
                                                                    jobs: [registration("run-8", inferred, revision: "rev8")]))])).observe()
        let state = StudioState(idleResult)
        #expect(state.status == .idle && state.jobLabels.isEmpty && state.availableCapacity == 3)
        #expect(idleResult.identities.map(\.provenance) == [.supplied(sourceRevision: "rev8")])
        // An ambiguous or unmatched legacy holder is not borrowed from a registration for the same repo.
        let borrowed = IdentityJoiner().join(adapter(slots: [held(1, pid: 7, label: "alpha S-03")],
                                                     jobs: [registration("run-8", inferred, revision: "rev8")]), host: machine(hostA))
        #expect(borrowed.map(\.isUnlinked).sorted { !$0 && $1 } == [false, true])
        #expect(borrowed.first(where: \.isUnlinked)?.provenance == .unlinked(label: "alpha S-03"))
    }
    @Test func unusableMetadataKeepsItsReasonAndLastKnownEvidence() async throws {
        let previous = envelope(run: run(9), repo: "alpha", members: [member("alpha", items: [item("alpha", "slice", "S-02", title: "Old")])])
        let conflict: [String: Any] = ["name": "run-9", "status": "unavailable", "correlation": "unknown",
                                       "reason": "conflicting exact run metadata", "envelope": NSNull(),
                                       "source": ["status": "available", "reason": NSNull()],
                                       "last_known": ["envelope": previous, "source_revision": "old-rev"]]
        let missing: [String: Any] = ["name": "run-10", "status": "unavailable", "correlation": "unknown",
                                      "reason": "metadata does not exist", "envelope": NSNull()]
        // A held record with an envelope this client cannot read must not make the lease read unreadable.
        let bad = held(1, pid: 3, label: "mystery", correlation: "inferred", envelope: ["version": 99, "identity": 5], method: "m", revision: "r")
        let result = await client(Script([.success(adapterData(slots: [bad, idle(2), idle(3)], jobs: [conflict, missing]))])).observe()
        #expect(StudioState(result).status == .testing)
        let byProvenance = Dictionary(grouping: result.identities, by: { String(describing: $0.provenance) })
        #expect(result.identities.count == 3)
        let reasons = result.identities.compactMap { row -> String? in if case .unavailable(let reason) = row.provenance { reason } else { nil } }
        #expect(reasons.sorted() == ["conflicting exact run metadata", "metadata could not be understood", "metadata does not exist"])
        let lastKnown = try #require(result.identities.first { $0.isLastKnown })
        #expect(lastKnown.workItems.map(\.title) == ["Old"])
        #expect(lastKnown.heldSlots.isEmpty && byProvenance.count == 3)
        // The unreadable envelope falls back to an unknown Core label, never a guessed correlation.
        #expect(result.snapshot?.values.jobs["numbered:slot-1"] == .unknown(knownLabel: "mystery"))
        // Older adapters with no `jobs` key still decode and join.
        let older = IdentityJoiner().join(adapter(slots: [held(1, pid: 3, label: "plain")], jobs: nil), host: machine(hostA))
        #expect(older.map(\.provenance) == [.unlinked(label: "plain")])
    }
    // MARK: Cache by source revision
    @Test func expansionsAreCachedBySourceRevisionAndInvalidatedByChange() throws {
        let one = envelope(run: run(11), repo: "alpha", members: [member("alpha", items: [item("alpha", "slice", "S-03", title: "One")])])
        let joiner = IdentityJoiner()
        let first = adapter(slots: [idle(1)], jobs: [registration("run-11", one, revision: "rev-a")])
        let again = joiner.join(first, host: machine(hostA))
        #expect(joiner.expansionCount == 1)
        #expect(joiner.join(first, host: machine(hostA)) == again)
        #expect(joiner.expansionCount == 1)
        // A new sidecar revision recomputes, so an old title cannot name new work.
        let changed = envelope(run: run(11), repo: "alpha", members: [member("alpha", items: [item("alpha", "slice", "S-03", title: "Renamed")])])
        let second = joiner.join(adapter(slots: [idle(1)], jobs: [registration("run-11", changed, revision: "rev-b")]), host: machine(hostA))
        #expect(joiner.expansionCount == 2)
        #expect(second[0].workItems.map(\.title) == ["Renamed"])
        // Without a revision there is nothing to key a cache on.
        let unversioned = adapter(slots: [held(1, pid: 1, label: "x", correlation: "inferred", envelope: one, method: "m")])
        _ = joiner.join(unversioned, host: machine(hostA)); _ = joiner.join(unversioned, host: machine(hostA))
        #expect(joiner.expansionCount == 4)
        // The cache is bounded.
        let small = IdentityJoiner(cacheLimit: 2)
        for index in 0..<5 {
            _ = small.join(adapter(slots: [idle(1)], jobs: [registration("r", one, revision: "rev-\(index)")]), host: machine(hostA))
        }
        #expect(small.expansionCount == 5)
    }
    // MARK: Failure keeps the last good identities, labelled
    @Test func aFailedReadKeepsLastKnownIdentitiesAndSaysSo() async throws {
        let one = envelope(run: run(12), repo: "alpha", members: [member("alpha", items: [item("alpha", "slice", "S-03", title: "One")])])
        let good = adapterData(slots: [held(1, pid: 5, label: "x", correlation: "inferred", envelope: one, method: "m", revision: "r"), idle(2), idle(3)])
        let script = Script([.failure(ObservationError.timedOut), .success(good), .failure(ObservationError.timedOut), .success(good)])
        let observer = client(script)
        let first = await observer.observe()
        #expect(first.identities.isEmpty && !first.identitiesAreLastKnown)
        let ok = await observer.observe()
        #expect(ok.identities.count == 1 && !ok.identitiesAreLastKnown)
        let failed = await observer.observe()
        #expect(failed.identities == ok.identities && failed.identitiesAreLastKnown)
        #expect(StudioState(failed).identitiesAreLastKnown)
        let content = JobInspectorContent(failed.identities, lastKnown: failed.identitiesAreLastKnown)
        #expect(content.lastKnown && content.rows.allSatisfy(\.isLastKnown))
        #expect(StudioState(failed).status == .unknown)
        let recovered = await observer.observe()
        #expect(!recovered.identitiesAreLastKnown && !JobInspectorContent(recovered.identities).rows[0].isLastKnown)
    }
    // MARK: The real adapter with a registered run, source fingerprints unchanged
    @Test func realAdapterJoinsOneRegisteredRunAndLeavesTheSourceUntouched() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let lease = root.appendingPathComponent("lease")
        let pid = 4242, unlinkedPID = 4243
        let start = "Mon Dec  7 09:00:00 2026", unlinkedStart = "Mon Dec  7 09:01:00 2026"
        let launcher = try studioAdapterLauncher(in: root)
        try writeStudioInventory(in: root, processes: [String(pid): start, String(unlinkedPID): unlinkedStart])
        try write("slots=3\n", to: root.appendingPathComponent("build-lease.conf"))
        try write("\(pid)\nS-03 verify\n\(start)\n", to: lease.appendingPathComponent("slot-1/owner"))
        // Another process in the inventory that no registration names is an unlinked job.
        try write("\(unlinkedPID)\nlegacy gate\n\(unlinkedStart)\n",
                  to: lease.appendingPathComponent("slot-2/owner"))
        let logs = root.appendingPathComponent("verify-logs")
        let repo = root.appendingPathComponent("repo").path
        let bootText = bootID.uuidString.lowercased()
        let batch = envelope(run: run(21), repo: "alpha", submitted: hash("a"), commit: hash("b"), tree: hash("c"), members: [
            member("alpha", branch: "slice/03", submitted: hash("a"), items: [
                item("alpha", "slice", "S-03", title: "Three"), item("alpha", "bug", "B-07", title: "Seven")]),
            member("beta", items: [item("beta", "slice", "S-03", title: "Beta three")])])
        func sidecar(_ name: String, owner: Int, ownerStart: String, envelope: [String: Any]) throws {
            let directory = logs.appendingPathComponent("alpha/\(name)")
            let record: [String: Any] = [
                "schema_version": 1, "kind": "verifier_run_registration",
                "owner": ["pid": owner, "process_start": ownerStart, "machine_id": hostA.uuidString.lowercased(), "boot_session_id": bootText],
                "repository_path": repo, "registration_path": directory.path,
                "candidate_commit": hash("b"), "candidate_tree": hash("c"), "envelope": envelope,
                "metadata_source": ["status": "available", "sha256": String(repeating: "1", count: 64)],
                "status": "available", "reason": NSNull(),
                "producer": ["api": "verify-app-registration-v1", "sha256": String(repeating: "2", count: 64)]]
            try write(try json(record), to: directory.appendingPathComponent("run-envelope.json"))
        }
        try sidecar("run-21", owner: pid, ownerStart: start, envelope: batch)
        // A second registration whose process is gone: listed as registered, never held.
        let other = envelope(run: run(22), repo: "alpha", commit: hash("b"), tree: hash("c"),
                             members: [member("alpha", items: [item("alpha", "slice", "S-03", title: "Three")])])
        try sidecar("run-22", owner: 999_999, ownerStart: "Mon Dec  7 09:00:00 2026", envelope: other)
        func descriptor(_ name: String) -> [String: Any] {
            ["name": name, "root": logs.path, "record": "alpha/\(name)/run-envelope.json", "repository_path": repo,
             "repository_key": "alpha", "machine_id": hostA.uuidString.lowercased(), "boot_session_id": bootText]
        }
        let descriptors = root.appendingPathComponent("descriptors.json")
        try write(try json([descriptor("run-21"), descriptor("run-22")]), to: descriptors)
        var config = ObservationConfig(adapter: launcher,
                                       roots: ObservationRoots(leases: lease, queues: root), machine: hostA, boot: bootID)
        config.config = root.appendingPathComponent("build-lease.conf"); config.runMetadata = descriptors
        let before = try fingerprint(root)
        let executor = ProcessExecutor(script: config.adapter)
        let result = await ObservationClient(config: config, executor: executor, clock: Wall()).observe()
        #expect(try fingerprint(root) == before)
        #expect(result.degraded == nil)
        #expect(result.identities.count == 3)
        let joined = try #require(result.identities.first { $0.heldSlots == ["numbered:slot-1"] })
        #expect(joined.provenance == .inferred(method: "unique-qualified-process-registration", sourceRevision: joined.provenance.revision))
        #expect(joined.provenance.revision?.count == 64)
        #expect(joined.workItems.map { $0.repository + ":" + $0.id } == ["alpha:S-03", "alpha:B-07", "beta:S-03"])
        #expect(joined.candidateCommit == hash("b") && joined.envelope?.submittedCommit == hash("a"))
        let gone = try #require(result.identities.first { $0.envelope?.identity.runID.uuidString.lowercased() == run(22) })
        #expect(gone.heldSlots.isEmpty && gone.provenance.revision?.count == 64)
        let unlinked = try #require(result.identities.first { $0.isUnlinked })
        #expect(unlinked.provenance == .unlinked(label: "legacy gate"))
        #expect(StudioState(result).jobLabels.count == 2)
        // Without registered metadata the same lease records are all unlinked.
        config.runMetadata = nil
        let bare = await ObservationClient(config: config, executor: executor, clock: Wall()).observe()
        #expect(bare.identities.map(\.isUnlinked) == [true, true])
        #expect(try fingerprint(root) == before)

        // If the inventory is unavailable, registrations still exist but prove no slot is held.
        config.runMetadata = descriptors
        try writeStudioInventory(in: root, processes: nil)
        let beforeUnavailableRead = try fingerprint(root)
        let raw = try await executor.execute(config.arguments(now: Wall().now()))
        let source = try AdapterObservation.decode(raw).processSource
        #expect(source.status == "unavailable" && source.reason == "fixture process inventory unavailable")
        let unavailable = await ObservationClient(config: config, executor: Script([.success(raw)]), clock: Wall()).observe()
        #expect(unavailable.degraded == .sourceIncomplete("process table unavailable"))
        #expect(unavailable.availableCapacity == nil)
        #expect(unavailable.identities.count == 2 && unavailable.identities.allSatisfy { $0.heldSlots.isEmpty })
        #expect(try fingerprint(root) == beforeUnavailableRead)
    }
    // MARK: Launcher, executor and export
    @Test func theRunMetadataFlagIsPermittedOnlyWithItsValueAndAbsolute() throws {
        var config = ObservationConfig(adapter: URL(fileURLWithPath: "/a/verification-fleet.py"),
                                       roots: ObservationRoots(leases: URL(fileURLWithPath: "/lease"), queues: URL(fileURLWithPath: "/q")),
                                       machine: hostA)
        #expect(!config.arguments(now: Date()).contains("--run-metadata"))
        config.runMetadata = URL(fileURLWithPath: "/d/descriptors.json")
        let args = config.arguments(now: Date(timeIntervalSince1970: 5))
        #expect(args[(args.firstIndex(of: "--run-metadata") ?? 0) + 1] == "/d/descriptors.json")
        #expect(ProcessExecutor.permits(args, script: config.adapter))
        #expect(!ProcessExecutor.permits(args + ["--run-metadata"], script: config.adapter))
        #expect(!ProcessExecutor.permits(["-B", "/a/verification-fleet.py", "--mode", "studio", "--sequence", "1"], script: config.adapter))
        let options = try PreviewOptions.parse(["--observe", "live", "--run-metadata", "/d/descriptors.json",
                                                "--capture", "/o.json", "--capture-format", "inspector-json"])
        #expect(options.observe?.configuration().runMetadata?.path == "/d/descriptors.json")
        #expect(options.captureFormat == .inspectorJSON)
        for bad in [["--run-metadata", "relative.json"], ["--capture-format", "inspector-json"],
                    ["--observe", "live", "--capture-format", "svg"], ["--fixture", "active", "--capture-format", "inspector-json"]] {
            #expect(throws: (any Error).self) { try PreviewOptions.parse(bad) }
        }
    }
    @Test func exportedViewModelIsDeterministicAndIsWhatTheCaptureWrites() async throws {
        let batch = envelope(run: run(31), repo: "alpha", members: [member("alpha", items: [
            item("alpha", "slice", "S-03", title: "Three"), item("alpha", "slice", "S-04", title: "Four")])])
        let result = await client(Script([.success(adapterData(slots: [
            held(1, pid: 8, label: "x", correlation: "inferred", envelope: batch, method: "m", revision: "r"),
            held(2, pid: 9, label: "legacy"), idle(3)]))])).observe()
        let state = StudioState(result)
        let content = JobInspectorContent(state.identities, lastKnown: state.identitiesAreLastKnown)
        let data = try content.json()
        #expect(data == (try JobInspectorContent(state.identities).json()))
        #expect(try JSONDecoder().decode(JobInspectorContent.self, from: data) == content)
        #expect(String(decoding: data, as: UTF8.self).contains("\"provenance\" : \"unlinked\""))
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let out = root.appendingPathComponent("inspector.json")
        try NativeCapture.write(try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--capture", out.path,
                                                          "--capture-format", "inspector-json"]), live: state)
        #expect(try Data(contentsOf: out) == data)
        #expect(throws: (any Error).self) {
            try NativeCapture.write(try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--capture", out.path,
                                                              "--capture-format", "inspector-json"]), live: nil)
        }
    }
    // MARK: Native rendering and the catalog
    @Test func catalogCoversEveryLocaleWithCountPluralsAndInspectorRenders() throws {
        let keys = ["inspector.title", "inspector.empty", "inspector.lastKnown", "job.unlinked", "provenance.supplied",
                    "provenance.inferred", "provenance.unlinked", "provenance.unavailable", "field.branch",
                    "field.submitted", "field.candidate", "field.tree", "field.held", "field.host",
                    "items.count", "inspector.more"]
        let items = ["en": ["0 work items", "1 work item", "2 work items"],
                     "es": ["0 elementos de trabajo", "1 elemento de trabajo", "2 elementos de trabajo"],
                     "de": ["0 Arbeitselemente", "1 Arbeitselement", "2 Arbeitselemente"],
                     "fr": ["0 élément de travail", "1 élément de travail", "2 éléments de travail"],
                     "ja": ["0件の作業項目", "1件の作業項目", "2件の作業項目"]]
        let more = ["en": ["1 more job", "2 more jobs"], "es": ["1 tarea más", "2 tareas más"],
                    "de": ["1 weiterer Auftrag", "2 weitere Aufträge"], "fr": ["1 autre tâche", "2 autres tâches"],
                    "ja": ["ほか1件のジョブ", "ほか2件のジョブ"]]
        let batch = envelope(run: run(41), repo: "alpha", submitted: hash("a"), commit: hash("b"), tree: hash("c"),
                             members: [member("alpha", branch: "slice/03", submitted: hash("a"), items: [
            item("alpha", "slice", "S-03", title: "Three"), item("alpha", "bug", "B-01", title: "One")])])
        let joiner = IdentityJoiner()
        let rows = joiner.join(adapter(slots: [held(1, pid: 1, label: "x", correlation: "inferred", envelope: batch, method: "m", revision: "r"),
                                               held(2, pid: 2, label: "legacy")]), host: machine(hostA))
        let many = (0..<9).flatMap { index in
            joiner.join(adapter(slots: [held(1, pid: index + 10, label: "job \(index)")]), host: machine(UUID()))
        }
        var renders: [Data] = []
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            for count in 0...2 { #expect(PreviewStrings.items(count, language: language) == items[language]![count]) }
            for count in 1...2 { #expect(PreviewStrings.moreJobs(count, language: language) == more[language]![count - 1]) }
            let content = CardContent.live(StudioState(status: .testing, jobLabels: ["x", "legacy"], ageSeconds: 2,
                                                       lastKnownJobCount: 2, availableCapacity: 1, degraded: nil, identities: rows))
            let png = try NativeCapture.png(content, language: language)
            #expect(png.count > 10_000)
            renders.append(png)
        }
        #expect(Set(renders).count == 5)
        let capped = CardContent.live(StudioState(status: .testing, jobLabels: [], ageSeconds: 1, lastKnownJobCount: 9,
                                                  availableCapacity: 0, degraded: nil, identities: many))
        #expect(capped.inspector?.rows.count == 9)
        #expect(try NativeCapture.png(capped).count > 10_000)
        let stale = CardContent.live(StudioState(status: .unknown, jobLabels: [], ageSeconds: 40, lastKnownJobCount: 2,
                                                 availableCapacity: nil, degraded: .adapterFailed, identities: rows,
                                                 identitiesAreLastKnown: true))
        #expect(stale.inspector?.lastKnown == true)
        #expect(try NativeCapture.png(stale) != NativeCapture.png(CardContent.live(StudioState(status: .unknown, jobLabels: [], ageSeconds: 40,
            lastKnownJobCount: 2, availableCapacity: nil, degraded: .adapterFailed, identities: rows))))
        // An empty inspector is a native state too, and a fixture card is unchanged by the inspector.
        #expect(CardContent.live(.notObserved).inspector?.rows.isEmpty == true)
        #expect(FixturePresentation(.active).content.inspector == nil)
    }
    // MARK: The inspector matches the overview (S-38)

    @Test func inspectorCapturesDrawTheOverviewsSurfaceAndNoSystemOrangeGreenOrBlue() async throws {
        let options = try PreviewOptions.parse(inspectorReplay())
        let host = try #require(options.observe).isolatedService()
        let state = await ServiceConnection(endpoint: host).fetch()
        await host.stopObserving()
        guard case .connected = state else { throw PreviewError.renderingFailed }
        let replayed = CardContent.service(state).showing(options.destination)
        #expect(options.destination == .inspector && (replayed.inspector?.rows.count ?? 0) > JobIdentityView.renderedRowLimit)
        for appearance in [CaptureAppearance.dark, .light] {
            let surface = try #require(Palette.surface.value(in: appearance)), hairline = try #require(Palette.hairline.value(in: appearance))
            // The replay, and a card that shows every provenance and the last-known line: each wrote in a system colour before.
            for (name, card, shown) in [("replay", replayed, JobIdentityView.renderedRowLimit), ("provenances", everyProvenance(lastKnown: false), 4),
                                        ("last-known", everyProvenance(lastKnown: true), 4)] {
                let png = try NativeCapture.png(card, appearance: appearance)
                Attachment.record(Attachment(png, named: "s38-inspector-\(name)-\(appearance.rawValue).png"))
                let capture = try Capture(png)
                for corner in try capture.corners() { #expect(Capture.steps(corner, surface) <= 1, Comment(rawValue: "\(name) \(appearance) \(corner.hex)")) }
                let found = try systemPixels(capture, appearance)
                #expect(found.isEmpty, Comment(rawValue: "\(name) \(appearance) \(found)"))
                // Each job is parted from the next by one hairline across the panel beside the host, and none is boxed.
                // The header's hairline (S-116) is above the card and parts no job.
                let lines = try capture.lines(hairline, across: 494..<1070).filter { $0 >= Int(BoardHeader.contentTop) }
                #expect(lines.count == shown - 1, Comment(rawValue: "\(name) \(appearance) \(lines)"))
            }
        }
        let withLastKnown = try NativeCapture.png(everyProvenance(lastKnown: true), appearance: .dark)
        let current = try NativeCapture.png(everyProvenance(lastKnown: false), appearance: .dark)
        #expect(withLastKnown != current)
    }

    @Test func eachProvenanceKeepsItsOwnSymbolAndWord() throws {
        let provenances = JobRowView.provenances
        #expect(provenances == ["supplied", "inferred", "unlinked", "unavailable"])
        // A symbol of its own for each, every one a real symbol.
        let symbols = provenances.map(JobRowView.symbol)
        #expect(Set(symbols).count == 4)
        for symbol in symbols { #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, Comment(rawValue: symbol)) }
        // A word of its own for each, in every language, from the catalog as before.
        for language in ["en", "es", "de", "fr", "ja"] {
            let words = provenances.map { PreviewStrings.text("provenance." + $0, language: language) }
            #expect(Set(words).count == 4 && words.allSatisfy { !$0.isEmpty && !$0.hasPrefix("provenance.") }, Comment(rawValue: language))
        }
        // The role keeps what each colour said: a link in the text role, an unlinked job quieter, unusable metadata apart.
        #expect(provenances.map(JobRowView.role) == [.text, .text, .secondaryText, .attention])
        // Each row is drawn differently from the others: its symbol and its word, not only its role.
        var drawn: [Data] = []
        for (index, provenance) in provenances.enumerated() {
            let renderer = ImageRenderer(content: JobRowView(row: row(provenance, 1), language: "en").frame(width: 560)
                .padding(8).background(Palette.surface.color).environment(\.colorScheme, .dark))
            renderer.scale = 1
            var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
            try #require(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
            let png = try encoded.get()
            Attachment.record(Attachment(png, named: "s38-row-\(index)-\(provenance).png"))
            drawn.append(png)
        }
        #expect(Set(drawn).count == 4)
        // The view model and its export are unchanged: the provenance is still its word in the JSON.
        var content = JobInspectorContent([]); content.rows = provenances.enumerated().map { row($0.element, $0.offset) }
        let json = String(decoding: try content.json(), as: UTF8.self)
        for provenance in provenances { #expect(json.contains("\"provenance\" : \"\(provenance)\"")) }
    }

    @Test func theInspectorNamesNoInlineColourNoFontSizeAndNoBoxAndAddsNoString() throws {
        let source = try String(contentsOf: repository.appendingPathComponent("Apps/Control/JobIdentityView.swift"), encoding: .utf8)
        for (name, rule) in QueueProjectionTests.overviewRules {
            let found = source.matches(of: rule).map { String(source[$0.range]) }
            #expect(found.isEmpty, Comment(rawValue: "\(name) \(found)"))
        }
        #expect(source.contains(".typeStyle(.title)") && source.contains(".typeStyle(.body)") && source.contains(".typeStyle(.identifier)"))
        #expect(source.contains("Palette.") && source.contains("Hairline()"))
        // The scan sees what this file wrote before S-38.
        for line in ["case \"supplied\": .green", "case \"inferred\": .blue", ".font(.callout.weight(.semibold))", "Text(verbatim: value).monospaced()",
                     ".font(.caption).foregroundStyle(.orange)", ".overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))"] {
            #expect(QueueProjectionTests.overviewRules.contains { line.contains($0.rule) }, Comment(rawValue: line))
        }
        // The keys it looks up are the ones it looked up before; the dotted names it adds are symbols.
        let literals = Set(source.matches(of: try Regex(#""([a-z][A-Za-z]*\.[A-Za-z.]*)""#)).map { String(source[$0.range]).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) })
        let keys = literals.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        #expect(keys == ["field.branch", "field.candidate", "field.held", "field.host", "field.submitted", "field.tree", "inspector.empty",
                         "inspector.lastKnown", "inspector.title", "job.unlinked", "provenance."], Comment(rawValue: "\(keys.sorted())"))
        #expect(literals.subtracting(keys) == Set(["list.bullet.rectangle"] + JobRowView.provenances.map(JobRowView.symbol)).subtracting(["magnifyingglass"]))
        let literalWord = try Regex(#"(Text|Label)\(\s*""#)
        #expect(source.firstMatch(of: literalWord) == nil && "Text(\"Unknown\")".contains(literalWord))
    }
}
extension IdentityProvenance {
    fileprivate var revision: String? {
        switch self {
        case .supplied(let value), .inferred(_, let value): value
        default: nil
        }
    }
}
