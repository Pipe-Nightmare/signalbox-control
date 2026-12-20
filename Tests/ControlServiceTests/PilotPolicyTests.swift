import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl
// Every record in this file is written by the test. No product was built, no Worker was contacted and no
// gate ran: these tests hold the policy to its rules over recorded results, and prove nothing about a real run.
// MARK: - Helpers
private typealias F = PartitionFixture
private typealias Policy = RemoteOptInPolicy
private let tree = "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"
private let otherTree = String(repeating: "0", count: 40)
private let repository = "fixture-repository"
private let pins = PilotRevisions.resolved
private let studioID = F.studio.installationID
private let workerID = F.worker.installationID
private let residualID = PartitionPlanner.residualIdentifier
private func hex(_ character: Character) -> String { String(repeating: character, count: 64) }
private func environment(xcodeBuild: String = "18C99", runtimeBuild: String = "24C101") -> ArtifactEnvironment {
    ArtifactEnvironment(sdk: "iphonesimulator", architecture: "arm64", xcodeVersion: "27.2", xcodeBuild: xcodeBuild,
        runtimeIdentifier: "iOS-27-2", runtimeBuild: runtimeBuild, modelIdentifier: "iPhone-17", verifierVersion: "fixture-verifier")
}
private func capabilities(places: [UInt32] = [1], kinds: [WorkKind] = [.simulatorUnit]) -> WorkerCapabilities {
    WorkerCapabilities(architecture: "arm64", operatingSystemVersion: "27.2", operatingSystemBuild: "24C101", xcodeVersion: "27.2", xcodeBuild: "18C99",
        simulators: [SimulatorCapability(runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifiers: ["iPhone-17"])],
        verifierVersion: "fixture-verifier", protocolVersion: ProtocolVersion(major: 1, minor: 1), availableStorageBytes: 1_000_000_000,
        capacities: places.map { ResourceCapacity(poolKind: "simulator", count: $0) } + [ResourceCapacity(poolKind: "build", count: 4)],
        allowedWorkKinds: kinds)
}
private func request(_ key: String = repository, kind: WorkKind = .simulatorUnit, candidate: String = tree,
                     capabilities reported: WorkerCapabilities? = capabilities(), worker: MachineIdentity = F.worker) -> RemoteOptInRequest {
    RemoteOptInRequest(repositoryKey: key, worker: worker, workKind: kind, candidateTree: candidate, capabilities: reported)
}
private func host(_ machine: UUID, digest: String = hex("a"), candidate: String = tree, environment recorded: ArtifactEnvironment = environment(),
                  compiled: Bool, resolved: Bool) -> HostRunRecord {
    HostRunRecord(machine: machine, manifestDigest: digest, candidateTree: candidate, environment: recorded, compiled: compiled, resolvedPackages: resolved)
}
/// A unit run as both hosts would record it: the Studio built, the Worker only ran.
private func unitRun(studio: HostRunRecord? = nil, worker: HostRunRecord? = nil, key: String = repository, executed: Int = 5, failed: Int = 0,
                     skipped: Int = 0, raw: String = hex("b"), revisions: PilotRevisions = pins) -> UnitRunEvidence {
    UnitRunEvidence(repositoryKey: key, partition: residualID, studio: studio ?? host(studioID, compiled: true, resolved: true),
                    worker: worker ?? host(workerID, compiled: false, resolved: false), executed: executed, failed: failed, skipped: skipped,
                    rawDigest: raw, revisions: revisions)
}
private func sample(_ managed: Int, _ unmanaged: Int, _ waiting: Int) -> OccupancySample {
    OccupancySample(managed: managed, unmanaged: unmanaged, waiting: waiting)
}
/// Idle, one gate running, a second gate waiting behind it, then a gate waiting behind a simulator nobody leased.
private let contested = [sample(0, 0, 0), sample(1, 0, 0), sample(1, 0, 1), sample(0, 1, 1), sample(0, 1, 2)]
private let placed = [GatePartitionRecord(partition: "unit-journal", location: .local, machine: studioID, manifestDigest: hex("c")),
                      GatePartitionRecord(partition: residualID, location: .remote, machine: workerID, manifestDigest: hex("a"))]
private func gateRun(verdict: Int = 0, key: String = repository, candidate: String = tree, partitions: [GatePartitionRecord] = placed,
                     request: String? = hex("d"), report: String? = hex("e"), writers: [UUID] = [studioID],
                     landing: LandingRecord? = LandingRecord(candidateTree: tree, ahead: 0), places: Int = 1,
                     occupancy: [OccupancySample] = contested, revisions: PilotRevisions = pins) -> GateRunEvidence {
    GateRunEvidence(repositoryKey: key, candidateTree: candidate, verdictCode: verdict, partitions: partitions, requestDigest: request,
                    reportDigest: report, verifier: studioID, proofWriters: writers, landing: landing, workerPlaces: places,
                    occupancy: occupancy, revisions: revisions)
}
private func acceptance(_ subject: PilotAcceptance.Subject, _ digest: String, by: String = "a reviewer", on: String = "2027-01-01") -> PilotAcceptance {
    PilotAcceptance(subject: subject, evidenceDigest: digest, acceptedBy: by, acceptedOn: on)
}
/// Everything in order: the queue selected, the pinned revisions observed, both records present and accepted.
private func accepted(unit: UnitRunEvidence = unitRun(), gate: GateRunEvidence = gateRun()) -> RemoteOptInInputs {
    var inputs = RemoteOptInInputs()
    inputs.queue = PilotQueue(repositoryKey: repository, verifier: .shared)
    inputs.observed = pins
    inputs.observedAt = Policy.currentTime()
    inputs.leaseObserved = true
    inputs.unit = unit
    inputs.gate = gate
    inputs.acceptances = [acceptance(.realUnit, Policy.digest(unit)), acceptance(.fullGate, Policy.digest(gate))]
    return inputs
}
/// The queue, revisions and Worker in order, and nothing recorded: what a pilot starts from.
private func ready() -> RemoteOptInInputs {
    var inputs = RemoteOptInInputs()
    inputs.queue = PilotQueue(repositoryKey: repository, verifier: .shared)
    inputs.observed = pins
    inputs.observedAt = Policy.currentTime()
    inputs.leaseObserved = true
    return inputs
}
private func refusals(_ inputs: RemoteOptInInputs, _ asked: RemoteOptInRequest = request()) -> [RemoteOptInRefusal] {
    Policy.evaluate(asked, inputs: inputs).refusals
}
private func refusal(_ result: Result<PartitionAssignment, DispatchRefusal>) -> DispatchRefusal? {
    if case .failure(let reason) = result { return reason }
    return nil
}
extension PilotRecords {
    /// The pinned pair read just now with the Worker's lease answering: what a test that is not about the reading stores.
    static func current(worker: UUID, pilot: PilotAuthorization? = nil) -> PilotRecords {
        PilotRecords(worker: worker, observed: .resolved, observedAt: RemoteOptInPolicy.currentTime(), leaseObserved: true, pilot: pilot)
    }
}
private struct UnreadableSource: RemoteOptInSource {
    func inputs() throws -> RemoteOptInInputs { throw CocoaError(.fileReadNoPermission) }
}
private struct FixedSource: RemoteOptInSource {
    let value: RemoteOptInInputs
    func inputs() throws -> RemoteOptInInputs { value }
}
private let repositoryRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let standardPlan = GateReplay.Plan(repositoryKey: repository, candidateTree: tree,
    bundles: ["ServiceTests": "ServiceTests.xctest", "ParserTests": "ParserTests.xctest"],
    tests: F.universe.map { .init(bundle: String($0.bundlePath.dropLast(7)), identifier: $0.testIdentifier) },
    carve: [.init(identifier: "unit-journal", tests: ["ServiceTests/JournalTests/testReplay", "ServiceTests/JournalTests/testFence"])])
/// One gate through the real dispatcher, Core authority and collector, in an owned temporary directory.
private final class GateBench {
    let root: URL
    let rig: GateRig
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("control-pilot-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        rig = try GateRig(plan: standardPlan, evidence: root, aggregator: VerifierDouble())
    }
    deinit { try? FileManager.default.removeItem(at: root) }
    /// Where each partition ran: the carved one on the Studio, the residual on the Worker.
    var placements: [GatePartitionRecord] {
        rig.planned.map {
            let remote = $0.manifest.partition.isResidual
            return GatePartitionRecord(partition: $0.identifier, location: remote ? .remote : .local, machine: remote ? workerID : studioID,
                                       manifestDigest: $0.manifestDigest.sha256)
        }
    }
    func record(_ judged: GateEvidence, writers: [UUID], landing: LandingRecord?) -> GateRunEvidence {
        GateRunEvidence(judged, gate: rig.gate, partitions: placements, proofWriters: writers, landing: landing, workerPlaces: 1,
                        occupancy: contested, revisions: pins)
    }
    var files: [String] { (FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []).sorted() }
}

/// Only synthetic values in a private, disposable directory. No test consults live owner records.
struct PilotFixture {
    let source: ShippedOptInSource
    let key = "moon-cola"
    var file: URL { source.directory.appendingPathComponent(ShippedOptInSource.filename) }
    init() throws {
        // Foundation abbreviates /private/var to /var even after resolvingSymlinksInPath.
        // Resolve the test parent only, keeping the reader's no-links check intact.
        let parent = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(parent) }
        let root = URL(fileURLWithPath: String(cString: parent)).appendingPathComponent(UUID().uuidString)
        source = ShippedOptInSource(directory: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
    func remove() { try? FileManager.default.removeItem(at: source.directory) }
    var observation: PilotRecords { .current(worker: workerID) }
    var grant: PilotRecords {
        var value = observation
        value.pilot = PilotAuthorization(repositoryKey: key, worker: workerID, candidateTree: tree)
        return value
    }
    var reviewed: PilotRecords {
        let records = accepted(unit: unitRun(key: key), gate: gateRun(key: key))
        return PilotRecords(worker: workerID, observed: pins, observedAt: Policy.currentTime(), leaseObserved: true, unit: records.unit,
                            gate: records.gate, acceptances: records.acceptances)
    }
    var candidate: RemoteOptInRequest { request(key) }
    var next: RemoteOptInRequest { request(key, candidate: otherTree) }
    func store(_ snapshot: PilotRecords, version: Int = 1, digest: String? = nil) throws {
        let value = ShippedOptInSource.Envelope(version: version, records: snapshot, digest: digest ?? Policy.digest(snapshot))
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

@Suite(.serialized) @MainActor struct PilotPolicyTests {
    @Test func protectedRecordsCannotOverrideTheQueueWorkerOrPins() throws {
        let f = try PilotFixture()
        defer { f.remove() }
        func check(_ asked: RemoteOptInRequest) -> [RemoteOptInRefusal] {
            Policy.evaluate(asked, source: f.source).refusals
        }
        var drift = f.grant
        drift.observed.tooling = "changed"
        try f.store(drift)
        #expect(check(f.candidate).contains(.revisionMismatch(["tooling"])))
        try f.store(drift, digest: Policy.digest(f.grant))
        #expect(check(f.candidate) == [.recordsUnreadable])
        try f.store(f.grant, version: 2)
        #expect(check(f.candidate) == [.recordsUnreadable])
        var invalid = f.observation
        invalid.pilot = PilotAuthorization(repositoryKey: f.key, worker: workerID, candidateTree: "")
        try f.store(invalid)
        #expect(check(request(f.key, candidate: "")) == [.recordsUnreadable])
        try f.store(f.grant)
        #expect(check(request(f.key, worker: F.studio)).contains(.observedWorkerMismatch))
        #expect(check(request("yield")).contains(.customGate))
        #expect(check(request(f.key, kind: .simulatorUI)).contains(.workKind(.simulatorUI)))
        #expect(check(request(f.key, capabilities: capabilities(places: [2]))).contains(.workerNotOneSlot(2)))
        var changed = f.reviewed
        changed.unit = unitRun(key: f.key, executed: 7)
        try f.store(changed)
        #expect(check(f.candidate) == [.unitNotAccepted])
        var overflow = f.reviewed
        overflow.gate = gateRun(key: f.key, occupancy: [sample(.max, 1, 0)])
        try f.store(overflow)
        #expect(check(f.candidate).contains(.gateNotAccepted))
    }

    @Test func unreadableSharedLinkedOrOversizedFilesNeverAuthorize() throws {
        let f = try PilotFixture()
        defer { f.remove() }
        let fm = FileManager.default
        func refused() -> Bool { Policy.evaluate(f.candidate, source: f.source).refusals == [.recordsUnreadable] }
        let absent = ShippedOptInSource(directory: f.source.directory.appendingPathComponent("missing"))
        #expect(try absent.inputs() == RemoteOptInInputs())
        let alias = f.source.directory.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: f.source.directory)
        try f.store(f.grant)
        #expect(Policy.evaluate(f.candidate, source: ShippedOptInSource(directory: alias)).refusals == [.recordsUnreadable])
        for mode in [0o000, 0o640] {
            try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: f.file.path)
            #expect(refused())
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.file.path)
        try fm.setAttributes([.posixPermissions: 0o750], ofItemAtPath: f.source.directory.path)
        #expect(refused())
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.source.directory.path)
        // An ACL can grant access outside the mode bits. Exercise its presence on
        // a private fixture using a deny entry so no access is granted.
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "everyone deny execute", f.file.path]
        try chmod.run()
        chmod.waitUntilExit()
        try #require(chmod.terminationStatus == 0)
        #expect(refused())
        try fm.removeItem(at: f.file)
        try f.store(f.grant)
        let other = f.source.directory.appendingPathComponent("other")
        try fm.linkItem(at: f.file, to: other)
        #expect(refused())
        try fm.removeItem(at: f.file)
        try fm.createSymbolicLink(at: f.file, withDestinationURL: other)
        #expect(refused())
        try fm.removeItem(at: f.file)
        for data in [Data(), Data("{}".utf8), Data(count: ShippedOptInSource.limit + 1)] {
            try data.write(to: f.file)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.file.path)
            #expect(refused())
        }
    }

    // MARK: Off by default
    @Test func theShippedStateRefusesEveryQueueAndAssignsNothing() throws {
        let fixture = try PilotFixture()
        defer { fixture.remove() }
        let source = fixture.source
        for owner in ["exodrive", "lvla", "matter", "moon-cola", "yield", repository] {
            let decision = Policy.evaluate(request(owner), source: source)
            #expect(decision.basis == .refused && !decision.optedIn && decision.candidateTree == nil && decision.repositoryKey == owner)
            #expect(decision.refusals.contains(.revisionsUnknown) && decision.refusals.contains(.unitEvidenceAbsent))
            #expect(decision.refusals.contains(.gateEvidenceAbsent))
            // Moon Cola is selected (D-06), YIELD keeps its custom gate, and every other queue is refused as another queue.
            switch owner {
            case "moon-cola":
                #expect(!decision.refusals.contains(.queueNotSelected) && !decision.refusals.contains(.otherQueue))
            case "yield":
                #expect(decision.refusals.contains(.customGate))
            default:
                #expect(decision.refusals.contains(.otherQueue))
            }
            #expect(decision.enrollment == RepositoryEnrollment(key: owner, enabled: false, proven: false))
        }
        #expect(try source.inputs() == RemoteOptInInputs())
        let shipped = RemoteOptInInputs()
        #expect(shipped.queue == PilotQueue(repositoryKey: "moon-cola", verifier: .shared))
        #expect(shipped.observed == nil && shipped.pilot == nil && shipped.unit == nil && shipped.gate == nil)
        #expect(shipped.acceptances.isEmpty && shipped.pinned == pins && shipped.customGates == ["yield"])
        // The real dispatcher, given that enrolment, journals and sends nothing.
        let rig = try PartitionRig(enrollment: Policy.evaluate(request(), source: source).enrollment)
        #expect(refusal(rig.dispatcher.dispatch(rig.remotePlan, to: F.remote(rig.remotePlan))) == .repositoryDisabled)
        #expect(refusal(rig.dispatcher.dispatch(rig.localPlan, to: F.local())) == .repositoryDisabled)
        #expect(rig.endpoint.events.isEmpty && rig.dispatcher.snapshot().attempts.isEmpty)
    }
    @Test func anUnreadableSourceRefusesAndAReadableOneIsUsed() {
        let unreadable = Policy.evaluate(request(), source: UnreadableSource())
        #expect(unreadable.basis == .refused && unreadable.refusals == [.recordsUnreadable])
        #expect(unreadable.enrollment == RepositoryEnrollment(key: repository, enabled: false, proven: false))
        #expect(Policy.evaluate(request(), source: FixedSource(value: accepted())).basis == .accepted)
    }
    // MARK: Accepted evidence
    @Test func acceptedUnitAndGateEvidenceOnTheSelectedQueueOptsInAndTheDispatcherAssigns() throws {
        let decision = Policy.evaluate(request(), inputs: accepted())
        #expect(decision.basis == .accepted && decision.optedIn && decision.refusals.isEmpty && decision.candidateTree == nil)
        #expect(decision.enrollment == RepositoryEnrollment(key: repository, enabled: true, proven: true))
        // Standing opt-in is not tied to the candidate that produced the evidence.
        #expect(Policy.evaluate(request(candidate: otherTree), inputs: accepted()).basis == .accepted)
        let rig = try PartitionRig(enrollment: decision.enrollment)
        let assigned = try rig.dispatcher.dispatch(rig.remotePlan, to: F.remote(rig.remotePlan)).get()
        #expect(assigned.location == .remote && rig.endpoint.events.count == 2)
    }
    @Test func optInRefusesAbsentUnitOrGateEvidence() {
        var noUnit = accepted(); noUnit.unit = nil
        #expect(refusals(noUnit) == [.unitEvidenceAbsent])
        var noGate = accepted(); noGate.gate = nil
        #expect(refusals(noGate) == [.gateEvidenceAbsent])
        let neither = Policy.evaluate(request(), inputs: ready())
        #expect(neither.refusals == [.unitEvidenceAbsent, .gateEvidenceAbsent] && neither.basis == .refused)
        // The queue, revisions and Worker are in order, so the repository is proven but stays switched off.
        #expect(neither.enrollment == RepositoryEnrollment(key: repository, enabled: false, proven: true))
    }
    @Test func recordedEvidenceNobodyAcceptedDoesNotOptIn() {
        var none = accepted(); none.acceptances = []
        #expect(refusals(none) == [.unitNotAccepted, .gateNotAccepted])
        var unitOnly = accepted(); unitOnly.acceptances.removeLast()
        #expect(refusals(unitOnly) == [.gateNotAccepted])
        var gateOnly = accepted(); gateOnly.acceptances.removeFirst()
        #expect(refusals(gateOnly) == [.unitNotAccepted])
        // An acceptance names one exact record: the other subject's, an edited record's or an unsigned one does not count.
        var swapped = accepted()
        swapped.acceptances = [acceptance(.fullGate, Policy.digest(unitRun())), acceptance(.realUnit, Policy.digest(gateRun()))]
        #expect(refusals(swapped) == [.unitNotAccepted, .gateNotAccepted])
        var edited = accepted(); edited.unit = unitRun(executed: 6)
        #expect(refusals(edited) == [.unitNotAccepted])
        var unsigned = accepted()
        unsigned.acceptances = [acceptance(.realUnit, Policy.digest(unitRun()), by: "  "), acceptance(.fullGate, Policy.digest(gateRun()), on: "")]
        #expect(refusals(unsigned) == [.unitNotAccepted, .gateNotAccepted])
        #expect(Policy.digest(unitRun()) == Policy.digest(unitRun()) && Policy.digest(unitRun()) != Policy.digest(unitRun(executed: 6)))
        #expect(Policy.digest(unitRun()).count == 64)
    }
    @Test func evidenceForAnotherRepositoryOrWorkerDoesNotOptIn() {
        let stranger = MachineIdentity(installationID: UUID(uuidString: "99999999-9999-9999-9999-999999999999")!)
        #expect(refusals(accepted(), request(worker: stranger)) == [.unitEvidenceForAnother, .gateEvidenceForAnother])
        let elsewhere = accepted(unit: unitRun(key: "another-repository"), gate: gateRun(key: "another-repository"))
        #expect(refusals(elsewhere) == [.unitEvidenceForAnother, .gateEvidenceForAnother])
    }
    // MARK: Pinned revisions
    @Test func aMismatchedOrUnreadAdapterRevisionRefuses() {
        var unread = accepted(); unread.observed = nil
        #expect(refusals(unread) == [.revisionsUnknown])
        let changes: [(String, (inout PilotRevisions) -> Void)] = [
            ("core", { $0.core = hex("1") }), ("worker", { $0.worker = hex("2") }), ("workerService", { $0.workerService = hex("6") }),
            ("tooling", { $0.tooling = hex("3") }),
            ("unitExecutor", { $0.unitExecutor = hex("4") }), ("simulatorLease", { $0.simulatorLease = hex("5") }),
            ("aggregate", { $0.aggregate = "verifier-gate-aggregate-v2" }),
        ]
        for (name, change) in changes {
            var other = pins; change(&other)
            var active = accepted(); active.observed = other
            let decision = Policy.evaluate(request(), inputs: active)
            #expect(decision.refusals == [.revisionMismatch([name])])
            #expect(decision.enrollment == RepositoryEnrollment(key: repository, enabled: false, proven: false))
            // Evidence recorded with other revisions is not evidence for these.
            #expect(refusals(accepted(unit: unitRun(revisions: other))) == [.evidenceRevision(.realUnit, [name])])
            #expect(refusals(accepted(gate: gateRun(revisions: other))) == [.evidenceRevision(.fullGate, [name])])
        }
        var several = pins; several.tooling = hex("3"); several.unitExecutor = hex("4")
        var active = accepted(); active.observed = several
        #expect(refusals(active) == [.revisionMismatch(["tooling", "unitExecutor"])])
        #expect(pins.differences(from: pins).isEmpty)
    }
    /// B-14, re-pinned by B-20 and B-22. The owner's readings below were made on the Studio's `~/.claude` on 2026-12-16. The
    /// tooling pin is the verifier's scripts, so the checkout gaining notes commits keeps the decision, and any change to a
    /// script refuses it.
    @Test func aNotesOnlyToolingCommitKeepsTheDecisionAndAChangedScriptRefuses() {
        // `git rev-parse 1266f52:scripts`, BuildDrive executor (B-61), landed 2026-12-20.
        #expect(pins.unitExecutor == "86b5ef67d0de9f4af084f33ca43cf075ef742b7251c151c32d1b8f44ac2ec0e4")
        let readings = ["1266f525ac03089b3f5751babb68ba95ff7216d3": "b3ebe89bbd0a8af1f32b6d0f5939256cb881ec57"]
        for (commit, scripts) in readings {
            var installed = pins; installed.tooling = scripts
            var active = accepted(); active.observed = installed
            #expect(refusals(active).isEmpty, "notes-only commit \(commit)")
            #expect(Policy.evaluate(request(), inputs: active).optedIn)
            // A reading of the checkout's commit is not the verifier's scripts and is refused.
            installed.tooling = commit; active.observed = installed
            #expect(refusals(active) == [.revisionMismatch(["tooling"])], "commit read as \(commit)")
        }
        // `scripts/` at 8980eb8, the B-32 pin, whose red intake run exits before Control can return its combined report
        // (claude-config B-125): another verifier.
        var exiting = pins; exiting.tooling = "0a6aafc15f76db346c18c9e5dce4bc36ee29e1d4"
        var early = accepted(); early.observed = exiting
        #expect(refusals(early) == [.revisionMismatch(["tooling"])])
        // `scripts/` at 9ac17a2 and 1d7ce87, the B-30 pin, whose adapter asked the lease every quarter second and whose
        // lease answered each poll through CoreSimulator (claude-config B-124): another verifier.
        var paced = pins; paced.tooling = "84752274255dc76872e82154592466104b7926df"
        var unpaced = accepted(); unpaced.observed = paced
        #expect(refusals(unpaced) == [.revisionMismatch(["tooling"])])
        // `scripts/` at 55b0557 (B-103), whose scripts differ from 1f2295c's in 43 files: another verifier.
        var changed = pins; changed.tooling = "f06dcfabe73ebf7367d1c8c8fb96599c4c042bc9"
        var active = accepted(); active.observed = changed
        #expect(refusals(active) == [.revisionMismatch(["tooling"])])
        // `scripts/` at f66e388, the B-14 pin, whose verify-app.sh exports a stale seal (B-20): another verifier too.
        var stale = pins; stale.tooling = "690994bc6d6c4124d88fbe6b48029f7eefc54f41"
        var before = accepted(); before.observed = stale
        #expect(refusals(before) == [.revisionMismatch(["tooling"])])
        // `scripts/` at 58065ab, the B-20 pin, whose exporter refuses a `Testing` build's search folder (B-22): another too.
        var debugOnly = pins; debugOnly.tooling = "5bd0cf5bd75a61e528068958051d0ba8dee66f5b"
        var refused = accepted(); refused.observed = debugOnly
        #expect(refusals(refused) == [.revisionMismatch(["tooling"])])
        // `scripts/` at ba00a55, the B-29 pin, whose fingerprint of a universal image carries its Xcode folder (B-122): another too.
        var folderBound = pins; folderBound.tooling = "ba304140164bc85281710eb367f639568d065fc7"
        var bound = accepted(); bound.observed = folderBound
        #expect(refusals(bound) == [.revisionMismatch(["tooling"])])
        // `scripts/` at a1bea3a, the B-27 pin, whose native profile compares the Studio's folder paths (B-121): another too.
        var pathBound = pins; pathBound.tooling = "0b032a0670e818d527ee575e862af6493455a2b8"
        var foreign = accepted(); foreign.observed = pathBound
        #expect(refusals(foreign) == [.revisionMismatch(["tooling"])])
        // `scripts/` at 53442c9, the B-26 pin, whose unit adapter reads authority on the awake clock (B-119): another too.
        var awakeClock = pins; awakeClock.tooling = "fbd2e057ed16e71eb6349e727bf2c98ec18d95d0"
        var asleep = accepted(); asleep.observed = awakeClock
        #expect(refusals(asleep) == [.revisionMismatch(["tooling"])])
        // `scripts/` at 78e66c1, the B-22 pin, whose hand-back refuses a residual log over 256 KiB (B-118): another too.
        var shortLog = pins; shortLog.tooling = "1b3a4e1eca1b52c95516749a02819fce0391cf23"
        var refusing = accepted(); refusing.observed = shortLog
        #expect(refusals(refusing) == [.revisionMismatch(["tooling"])])
        #expect(refusals(accepted(unit: unitRun(revisions: changed))) == [.evidenceRevision(.realUnit, ["tooling"])])
    }
    @Test func thePinsAreTheRevisionsTheProjectAndTheAcceptanceRecordName() throws {
        let project = try String(contentsOf: repositoryRoot.appendingPathComponent("SignalboxControl.xcodeproj/project.pbxproj"), encoding: .utf8)
        #expect(project.contains("revision = \(pins.core);"))
        let record = try String(contentsOf: repositoryRoot.appendingPathComponent("docs/ACCEPTANCE.md"), encoding: .utf8)
        for value in [pins.core, pins.worker, pins.workerService, pins.tooling, pins.unitExecutor, pins.simulatorLease, pins.aggregate] {
            #expect(record.contains("`\(value)`"))
        }
        #expect(pins.aggregate == "verifier-gate-aggregate-v1")
        // The record claims nothing: every item is still open.
        #expect(record.contains("No acceptance has happened.") && !record.contains("- [x]"))
    }
    @Test func theInstalledPairsReadingMustBeCurrentNameThePairedOwnerAndIncludeTheLease() throws {
        let now = Policy.currentTime()
        func decided(_ change: (inout RemoteOptInInputs) -> Void) -> RemoteOptInDecision {
            var inputs = accepted(); change(&inputs)
            return Policy.evaluate(request(), inputs: inputs, now: now)
        }
        #expect(decided { $0.observedAt = now - Policy.maximumObservationAge }.basis == .accepted)
        // A reading from more than a day ago, one with no time and one from the future all say nothing about now.
        for at in [now - Policy.maximumObservationAge - 1, nil, now + 1] as [Int64?] {
            let stale = decided { $0.observedAt = at }
            #expect(stale.refusals == [.observationStale] && !stale.optedIn)
            #expect(stale.enrollment == RepositoryEnrollment(key: repository, enabled: false, proven: false))
        }
        // The Worker's signed service rebuilt or replaced is another owner, even with every commit unchanged.
        var owner = pins; owner.workerService = hex("6")
        #expect(decided { $0.observed = owner }.refusals == [.revisionMismatch(["workerService"])])
        // The B-17 Worker and service installed before B-18, whose cache refused any product over 64 MiB (B-23): another too.
        var capped = pins
        capped.worker = "ba33a4ccdf6b10fdcc2fc76c5fe0a8583e0a873f"
        capped.workerService = "d36f8c539b1278fe4482ec9e8d1f220cc20d8955fa58bfe196330b02e95bae19"
        #expect(decided { $0.observed = capped }.refusals == [.revisionMismatch(["worker", "workerService"])])
        let unleased = decided { $0.leaseObserved = false }
        #expect(unleased.refusals == [.leaseUnobserved] && !unleased.optedIn)
        // A pilot does not stand in for any of these.
        var granted = ready()
        granted.pilot = PilotAuthorization(repositoryKey: repository, worker: workerID, candidateTree: tree)
        #expect(Policy.evaluate(request(), inputs: granted, now: now).basis == .pilot)
        granted.leaseObserved = false; granted.observedAt = now - Policy.maximumObservationAge - 1
        let ungrounded = Policy.evaluate(request(), inputs: granted, now: now)
        #expect(ungrounded.basis == .refused && ungrounded.refusals.filter { !$0.concernsEvidence } == [.observationStale, .leaseUnobserved])
        // The owner's file carries the reading; the shipped source keeps it as written.
        let f = try PilotFixture()
        defer { f.remove() }
        var reading = f.grant; reading.observedAt = now - 60; reading.leaseObserved = false
        try f.store(reading)
        let read = try f.source.inputs()
        #expect(read.observedAt == now - 60 && !read.leaseObserved && read.observed == pins)
        let fromFile = Policy.evaluate(f.candidate, source: f.source, now: now)
        #expect(fromFile.basis == .refused && fromFile.refusals.filter { !$0.concernsEvidence } == [.leaseUnobserved])
        // A file written before the reading carried a time is unreadable, never current.
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(f.grant)) as! [String: Any]
        legacy["observedAt"] = nil; legacy["leaseObserved"] = nil
        let legacyRecords = try JSONSerialization.data(withJSONObject: legacy)
        let envelope: [String: Any] = ["version": 1, "records": legacy, "digest": ResultCollector.sha256(legacyRecords)]
        try JSONSerialization.data(withJSONObject: envelope).write(to: f.file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.file.path)
        #expect(Policy.evaluate(f.candidate, source: f.source, now: now).refusals == [.recordsUnreadable])
    }
    // MARK: One selected queue
    @Test func onlyTheOneSelectedSharedVerifierQueueIsEligibleAndCustomGatesStayOff() {
        #expect(refusals(accepted(), request("another-repository")).first == .otherQueue)
        var unselected = accepted(); unselected.queue = nil
        #expect(refusals(unselected) == [.queueNotSelected])
        var custom = accepted(); custom.queue = PilotQueue(repositoryKey: repository, verifier: .custom)
        #expect(refusals(custom) == [.customGate])
        // A known custom gate stays local even when it is selected and called shared.
        var named = accepted(); named.queue = PilotQueue(repositoryKey: "yield", verifier: .shared)
        #expect(refusals(named, request("yield")).first == .customGate)
        var listed = accepted(); listed.customGates = [repository]
        let decision = Policy.evaluate(request(), inputs: listed)
        #expect(decision.refusals == [.customGate] && decision.enrollment == RepositoryEnrollment(key: repository, enabled: false, proven: false))
    }
    @Test func onlySimulatorUnitWorkIsEligible() {
        for kind in WorkKind.allCases where kind != .simulatorUnit {
            #expect(refusals(accepted(), request(kind: kind)) == [.workKind(kind)])
        }
        #expect(refusals(accepted(), request(capabilities: capabilities(kinds: [.simulatorUI]))) == [.workerKindNotAllowed])
    }
    // MARK: One built product on both hosts
    @Test func aUnitRunBindsOneManifestXcodeAndCandidateOnBothHostsWithNoRemoteBuild() {
        #expect(Policy.assess(unitRun()).isEmpty)
        let cases: [(UnitRunEvidence, [UnitFinding])] = [
            (unitRun(worker: host(studioID, compiled: false, resolved: false)), [.notRemote]),
            (unitRun(worker: host(workerID, digest: hex("9"), compiled: false, resolved: false)), [.manifestDiffers]),
            (unitRun(worker: host(workerID, candidate: otherTree, compiled: false, resolved: false)), [.candidateDiffers]),
            (unitRun(worker: host(workerID, environment: environment(xcodeBuild: "18C100"), compiled: false, resolved: false)), [.xcodeDiffers]),
            (unitRun(worker: host(workerID, environment: environment(runtimeBuild: "24C102"), compiled: false, resolved: false)), [.environmentDiffers]),
            (unitRun(worker: host(workerID, compiled: true, resolved: false)), [.remoteCompiled]),
            (unitRun(worker: host(workerID, compiled: false, resolved: true)), [.remoteResolvedPackages]),
            (unitRun(worker: host(workerID, compiled: true, resolved: true)), [.remoteCompiled, .remoteResolvedPackages]),
            (unitRun(executed: 0), [.zeroTests]),
            (unitRun(executed: 5, failed: 1), [.testFailure]),
            (unitRun(executed: 1, failed: 2), [.testFailure, .malformed]),
            (unitRun(executed: -1), [.zeroTests, .malformed]),
            (unitRun(skipped: -1), [.malformed]),
            (unitRun(raw: "not-a-digest"), [.malformed]),
            (unitRun(raw: hex("B")), [.malformed]),
            (unitRun(studio: host(studioID, digest: "short", compiled: true, resolved: true),
                     worker: host(workerID, digest: "short", compiled: false, resolved: false)), [.malformed]),
            (unitRun(studio: host(studioID, candidate: "", compiled: true, resolved: true),
                     worker: host(workerID, candidate: "", compiled: false, resolved: false)), [.malformed]),
        ]
        for (evidence, expected) in cases {
            #expect(Policy.assess(evidence) == expected)
            // Accepting such a record changes nothing: it still does not opt in.
            #expect(refusals(accepted(unit: evidence)).contains(.unitEvidence(expected)))
        }
    }
    // MARK: One Worker place
    @Test func competingGatesAndUnmanagedSimulatorUseNeverExceedTheOneWorkerPlace() {
        #expect(Policy.workerSimulatorPlaces == 1 && Policy.assess(occupancy: contested, places: 1).isEmpty)
        // Two gates running at once, or a gate running beside a simulator nobody leased, is over the one place.
        #expect(Policy.assess(occupancy: contested + [sample(2, 0, 0)], places: 1) == [.exceeded])
        #expect(Policy.assess(occupancy: contested + [sample(1, 1, 0)], places: 1) == [.exceeded])
        #expect(Policy.assess(occupancy: contested + [sample(0, 2, 1)], places: 1) == [.exceeded])
        // A record that never shows the competition, or the unmanaged use, has not exercised the rule.
        #expect(Policy.assess(occupancy: [sample(1, 0, 0), sample(0, 1, 1)], places: 1) == [.competitionNotObserved])
        #expect(Policy.assess(occupancy: [sample(1, 0, 1), sample(0, 1, 0)], places: 1) == [.unmanagedUseNotObserved])
        #expect(Policy.assess(occupancy: [sample(0, 0, 0)], places: 1) == [.competitionNotObserved, .unmanagedUseNotObserved])
        #expect(Policy.assess(occupancy: [], places: 1) == [.noSamples])
        #expect(Policy.assess(occupancy: [], places: 2) == [.notOneSlot, .noSamples])
        #expect(Policy.assess(occupancy: contested, places: 2) == [.notOneSlot])
        #expect(Policy.assess(occupancy: contested, places: 0) == [.notOneSlot])
        for broken in [sample(-1, 0, 0), sample(0, -1, 0), sample(0, 0, -1)] {
            #expect(Policy.assess(occupancy: contested + [broken], places: 1) == [.malformed])
        }
        // A gate record carries the Worker's readings, and a breach in them keeps the gate from counting.
        let breached = gateRun(occupancy: contested + [sample(1, 1, 1)])
        #expect(Policy.assess(breached, unit: unitRun()) == [.occupancy([.exceeded])])
        #expect(refusals(accepted(gate: breached)) == [.gateEvidence([.occupancy([.exceeded])])])
        #expect(Policy.assess(gateRun(places: 2), unit: unitRun()) == [.occupancy([.notOneSlot])])
    }
    @Test func aWorkerThatDoesNotReportExactlyOneSimulatorPlaceIsRefused() {
        #expect(refusals(accepted(), request(capabilities: nil)) == [.workerUnknown])
        #expect(refusals(accepted(), request(capabilities: capabilities(places: [2]))) == [.workerNotOneSlot(2)])
        #expect(refusals(accepted(), request(capabilities: capabilities(places: [1, 1]))) == [.workerNotOneSlot(2)])
        #expect(refusals(accepted(), request(capabilities: capabilities(places: []))) == [.workerNotOneSlot(0)])
        // Other pools the Worker reports are not simulator places.
        #expect(refusals(accepted(), request(capabilities: capabilities(places: [1]))).isEmpty)
    }
    // MARK: The whole gate
    @Test func aDeliberateTestFailureStaysAGateFailureWhateverIsRecordedOrAcceptedLater() throws {
        let bench = try GateBench()
        try bench.rig.finish(0, outcomes: bench.rig.oneFailure(0))
        try bench.rig.finish(1)
        let judged = bench.rig.evaluate()
        #expect(judged.verdict == .failed && judged.verdict.rawValue == 1 && judged.receipt == nil && bench.rig.held.receipts.isEmpty)
        let record = bench.record(judged, writers: [studioID], landing: LandingRecord(candidateTree: tree, ahead: 0))
        #expect(record.verdictCode == 1 && record.requestDigest == nil && record.reportDigest == nil)
        #expect(Policy.assess(record, unit: nil) == [.failed])
        // Accepting the failed gate, or pairing it with a clean unit run, does not turn it into an opt-in.
        let decision = Policy.evaluate(request(), inputs: accepted(gate: record))
        #expect(decision.basis == .refused && decision.refusals.contains(.gateEvidence([.failed, .productNotBound])))
        #expect(Policy.assess(gateRun(verdict: 1, request: nil, report: nil), unit: unitRun()) == [.failed])
        #expect(Policy.assess(gateRun(verdict: 2, request: nil, report: nil), unit: unitRun()) == [.unableToVerify])
        #expect(Policy.assess(gateRun(verdict: 3), unit: unitRun()) == [.unknownVerdict])
    }
    @Test func completeRawLocalPlusRemoteResultsAreEvidenceAndOnlyTheStudioWritesProof() throws {
        let bench = try GateBench()
        try bench.rig.finish(0); try bench.rig.finish(1)
        let judged = bench.rig.evaluate()
        let receipt = try #require(judged.receipt)
        #expect(judged.verdict == .complete && bench.rig.held.receipts == [receipt])
        // The receipt is evidence handed to the verifier. It is not proof, and Control wrote only its own request.
        #expect(!receipt.fullGateProof && !receipt.passStampWritten)
        #expect(bench.files.count == 2 && bench.files[0] == GateReplay.requestsDirectory)
        #expect(bench.files[1].hasPrefix(GateReplay.requestsDirectory + "/gate-request-") && bench.files[1].hasSuffix(".json"))
        let landed = LandingRecord(candidateTree: tree, ahead: 0)
        let record = bench.record(judged, writers: [studioID], landing: landed)
        #expect(record.verdictCode == 0 && record.requestDigest == receipt.requestDigest && record.reportDigest == receipt.reportDigest)
        #expect(record.verifier == studioID && record.candidateTree == tree && record.repositoryKey == repository)
        let remote = try #require(record.partitions.first { $0.location == .remote })
        let unit = unitRun(studio: host(studioID, digest: remote.manifestDigest, compiled: true, resolved: true),
                           worker: host(workerID, digest: remote.manifestDigest, compiled: false, resolved: false))
        #expect(remote.partition == residualID && Policy.assess(record, unit: unit).isEmpty && Policy.assess(record, unit: nil).isEmpty)
        #expect(Policy.evaluate(request(), inputs: accepted(unit: unit, gate: record)).basis == .accepted)
        // Without the Studio verifier's own proof the complete evidence is not a gate pass; a Worker's proof is refused.
        #expect(Policy.assess(bench.record(judged, writers: [], landing: landed), unit: unit) == [.proofAbsent])
        #expect(Policy.assess(bench.record(judged, writers: [workerID], landing: landed), unit: unit) == [.proofNotStudioOnly])
        #expect(Policy.assess(bench.record(judged, writers: [studioID, workerID], landing: landed), unit: unit) == [.proofNotStudioOnly])
        // The queue's own runner proves the landing; Control does not.
        #expect(Policy.assess(bench.record(judged, writers: [studioID], landing: nil), unit: unit) == [.landingAbsent])
        #expect(Policy.assess(bench.record(judged, writers: [studioID], landing: LandingRecord(candidateTree: tree, ahead: 1)), unit: unit) == [.landingNotVerified])
        #expect(Policy.assess(bench.record(judged, writers: [studioID], landing: LandingRecord(candidateTree: otherTree, ahead: 0)), unit: unit) == [.candidateChanged])
    }
    @Test func aGateMustBeLocalPlusRemoteAndBindTheUnitRunsProductAndCandidate() {
        #expect(Policy.assess(gateRun(), unit: unitRun()).isEmpty)
        #expect(Policy.assess(gateRun(request: nil), unit: unitRun()) == [.receiptAbsent])
        #expect(Policy.assess(gateRun(report: "not-a-digest"), unit: unitRun()) == [.receiptAbsent])
        let onlyLocal = [placed[0]], onlyRemote = [placed[1]]
        #expect(Policy.assess(gateRun(partitions: onlyLocal), unit: nil) == [.notLocalPlusRemote])
        #expect(Policy.assess(gateRun(partitions: onlyRemote), unit: nil) == [.notLocalPlusRemote])
        // A "remote" partition on the Studio, a "local" one elsewhere, or one partition twice is not that gate.
        let onStudio = [placed[0], GatePartitionRecord(partition: residualID, location: .remote, machine: studioID, manifestDigest: hex("a"))]
        #expect(Policy.assess(gateRun(partitions: onStudio), unit: nil) == [.notLocalPlusRemote])
        let offStudio = placed + [GatePartitionRecord(partition: "unit-extra", location: .local, machine: workerID, manifestDigest: hex("f"))]
        #expect(Policy.assess(gateRun(partitions: offStudio), unit: nil) == [.notLocalPlusRemote])
        #expect(Policy.assess(gateRun(partitions: placed + [placed[1]]), unit: nil) == [.notLocalPlusRemote])
        // The unit run's product has to be the one the gate ran remotely, for the same candidate.
        let otherProduct = unitRun(studio: host(studioID, digest: hex("7"), compiled: true, resolved: true),
                                   worker: host(workerID, digest: hex("7"), compiled: false, resolved: false))
        #expect(Policy.assess(gateRun(), unit: otherProduct) == [.productNotBound])
        let otherCandidate = unitRun(studio: host(studioID, candidate: otherTree, compiled: true, resolved: true),
                                     worker: host(workerID, candidate: otherTree, compiled: false, resolved: false))
        #expect(Policy.assess(gateRun(), unit: otherCandidate) == [.candidateChanged])
        #expect(refusals(accepted(unit: otherCandidate)) == [.gateEvidence([.candidateChanged])])
        // A landing for another candidate is reported once, not twice.
        let moved = gateRun(landing: LandingRecord(candidateTree: otherTree, ahead: 0))
        #expect(Policy.assess(moved, unit: otherCandidate) == [.candidateChanged])
    }
    // MARK: The pilot
    @Test func aPilotIsOneAuthorizedCandidateOnTheSelectedQueueAndNothingElse() throws {
        var inputs = ready()
        inputs.pilot = PilotAuthorization(repositoryKey: repository, worker: workerID, candidateTree: tree)
        let decision = Policy.evaluate(request(), inputs: inputs)
        #expect(decision.basis == .pilot && decision.optedIn && decision.refusals.isEmpty && decision.candidateTree == tree)
        #expect(decision.enrollment == RepositoryEnrollment(key: repository, enabled: true, proven: true))
        let rig = try PartitionRig(enrollment: decision.enrollment)
        #expect(try rig.dispatcher.dispatch(rig.remotePlan, to: F.remote(rig.remotePlan)).get().location == .remote)
        // Another candidate, Worker or repository is not covered.
        let other = Policy.evaluate(request(candidate: otherTree), inputs: inputs)
        #expect(other.basis == .refused && other.refusals == [.unitEvidenceAbsent, .gateEvidenceAbsent, .pilotForAnotherCandidate])
        #expect(other.enrollment == RepositoryEnrollment(key: repository, enabled: false, proven: true))
        var elsewhere = inputs
        elsewhere.pilot = PilotAuthorization(repositoryKey: repository, worker: studioID, candidateTree: tree)
        #expect(refusals(elsewhere) == [.unitEvidenceAbsent, .gateEvidenceAbsent])
        elsewhere.pilot = PilotAuthorization(repositoryKey: "another-repository", worker: workerID, candidateTree: tree)
        #expect(refusals(elsewhere) == [.unitEvidenceAbsent, .gateEvidenceAbsent])
        // A pilot stands in for evidence only: the queue, revisions, work kind and Worker rules still hold.
        var unselected = inputs; unselected.queue = nil
        #expect(Policy.evaluate(request(), inputs: unselected).refusals.first == .queueNotSelected)
        var drifted = inputs; drifted.observed = nil
        #expect(Policy.evaluate(request(), inputs: drifted).basis == .refused)
        #expect(Policy.evaluate(request(kind: .simulatorUI), inputs: inputs).basis == .refused)
        #expect(Policy.evaluate(request(capabilities: capabilities(places: [2])), inputs: inputs).basis == .refused)
        var custom = inputs; custom.customGates = [repository]
        #expect(Policy.evaluate(request(), inputs: custom).basis == .refused)
        // Once evidence is accepted the standing basis is reported, pilot or not.
        var both = accepted(); both.pilot = inputs.pilot
        #expect(Policy.evaluate(request(), inputs: both).basis == .accepted)
    }
}
