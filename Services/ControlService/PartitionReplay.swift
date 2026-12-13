import Foundation
import SignalboxCore
// A permanent fake plan, Worker and executor. It cuts a synthetic test universe into one local carved
// partition and one remote residual, runs the real `PartitionDispatcher` and the real Core attempt authority
// against scripted worker observations, and reports what the dispatcher decided. It is labelled synthetic:
// no product was built, no Worker was contacted, no Studio lease place was taken, and the "remote" evidence is
// a fixture value. It proves nothing about real execution, relocation, a gate or a landing (S-12 owns that).
/// Records what the controller handed to the endpoint. Either step can be made to fail.
final class RecordingEndpoint: PartitionEndpoint {
    enum Event: Equatable { case journal(String, UInt64), deliver(String, UInt64, ArtifactExecutionLocation) }
    struct Down: Error {}
    private(set) var events: [Event] = []
    var journalFails = false
    var deliveryFails = false
    func journal(_ assignment: AttemptAssignment) throws {
        if journalFails { throw Down() }
        events.append(.journal(assignment.identity.partitionID, assignment.identity.generation))
    }
    func deliver(_ assignment: AttemptAssignment, partition: PlannedPartition, location: ArtifactExecutionLocation) throws {
        if deliveryFails { throw Down() }
        events.append(.deliver(assignment.identity.partitionID, assignment.identity.generation, location))
    }
}
enum PartitionFixture {
    static let studio = MachineIdentity(installationID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!)
    static let worker = MachineIdentity(installationID: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!)
    static let controller = ControllerIdentity(machine: studio, instanceID: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!, epoch: 1)
    static let run = RunIdentity(controller: controller, runID: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!)
    static let boot = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!
    static let studioOwner = QualifiedProcessIdentity(machine: studio, bootGeneration: boot, processID: 4100, startNanoseconds: 1_000)
    static let workerOwner = QualifiedProcessIdentity(machine: worker, bootGeneration: boot, processID: 5200, startNanoseconds: 2_000)
    static let candidate = "fixture-tree-0001"
    static let universe: [ResultTestIdentity] = [
        ("ServiceTests.xctest", "ServiceTests/JournalTests/testReplay"), ("ServiceTests.xctest", "ServiceTests/JournalTests/testFence"),
        ("ServiceTests.xctest", "ServiceTests/LeaseTests/testReadOnly"),
        ("ParserTests.xctest", "ParserTests/CoreTests/testDigest"), ("ParserTests.xctest", "ParserTests/CoreTests/testPaths"),
        ("ParserTests.xctest", "ParserTests/CoreTests/testLinks"), ("ParserTests.xctest", "ParserTests/CoreTests/testModes"),
    ].map { ResultTestIdentity(bundlePath: $0.0, testIdentifier: $0.1) }
    static let servicesID = "unit-services"
    /// The whole plan cut into one explicit local partition and the residual.
    static func selection(extraTests: [ResultTestIdentity] = []) -> PartitionSelection {
        let services = universe.filter { $0.bundlePath == "ServiceTests.xctest" }.map(\.testIdentifier)
        guard case .success(let selection) = PartitionPlanner.select(universe: universe + extraTests, carve: [(servicesID, services)])
        else { fatalError("the fixture plan is valid") }
        return selection
    }
    /// A manifest whose entries declare the xctestrun and each bundle directory, as the producer does.
    static func planned(_ partition: ArtifactPartition, candidate: String = candidate) -> PlannedPartition {
        var entries = [ArtifactEntry(path: "Fixture.xctestrun", kind: .file, digest: ArtifactDigest(content: Data("synthetic xctestrun\n".utf8)), mode: 0o444)]
        entries += partition.bundlePaths.map { ArtifactEntry(path: $0, kind: .directory, mode: 0o555) }
        let manifest = ArtifactManifest(candidateTree: candidate, plan: "Unit", configuration: "Debug", environment: TransferFixture.environment,
            xctestrunPath: "Fixture.xctestrun", requiredPaths: partition.bundlePaths, entries: entries.sorted { $0.path < $1.path }, partition: partition)
        return PlannedPartition(manifest: manifest, digest: try! manifest.digest())
    }
    static func evidence(for planned: PlannedPartition) -> ArtifactRemoteEvidence {
        ArtifactRemoteEvidence(manifestDigest: planned.manifestDigest, relocationVerified: true, pathSensitivityVerified: true)
    }
    static func local(state: WorkerEligibility = .ready) -> WorkerTarget {
        WorkerTarget(machine: studio, state: state, capabilities: TransferFixture.capabilities, owner: studioOwner, location: .local, remoteEvidence: nil)
    }
    static func remote(_ planned: PlannedPartition?, state: WorkerEligibility = .ready) -> WorkerTarget {
        WorkerTarget(machine: worker, state: state, capabilities: TransferFixture.capabilities, owner: workerOwner, location: .remote,
                     remoteEvidence: planned.map(evidence(for:)))
    }
    static func receipt(_ attempt: AttemptIdentity, _ planned: PlannedPartition, owner: QualifiedProcessIdentity,
                        parse: ResultParseState = .parsed, outcomes: [ResultTestOutcome]? = nil) -> ResultReceipt {
        let wanted = planned.manifest.partition.isResidual
            ? universe.filter { !planned.manifest.partition.excludedTestIdentifiers.contains($0.testIdentifier) }
            : universe.filter { planned.manifest.partition.testIdentifiers.contains($0.testIdentifier) }
        let tests = zip(wanted, outcomes ?? Array(repeating: .passed, count: wanted.count)).map { ResultTest(identity: $0, outcome: $1) }
        return ResultReceipt(attempt: attempt, owner: owner, manifestDigest: planned.manifestDigest, candidateTree: planned.manifest.candidateTree,
            plan: planned.manifest.plan, configuration: planned.manifest.configuration, environment: planned.manifest.environment,
            parseState: parse, bundlePaths: planned.manifest.partition.bundlePaths, tests: tests)
    }
}
/// The dispatcher, its fake endpoint and a stepped clock, wired as the service would.
final class PartitionRig {
    let clock = SteppedMonotonicClock()
    let endpoint = RecordingEndpoint()
    let dispatcher: PartitionDispatcher
    let selection = PartitionFixture.selection()
    let localPlan: PlannedPartition
    let remotePlan: PlannedPartition
    init(enrollment: RepositoryEnrollment = RepositoryEnrollment(key: "fixture-repository", enabled: true, proven: true),
         policy: AttemptPolicy = AttemptPolicy()) throws {
        dispatcher = try PartitionDispatcher(run: PartitionFixture.run, enrollment: enrollment, clock: clock, endpoint: endpoint, policy: policy)
        localPlan = PartitionFixture.planned(selection.carved[0].partition)
        remotePlan = PartitionFixture.planned(selection.residual!.partition)
        dispatcher.contact(PartitionFixture.studio); dispatcher.contact(PartitionFixture.worker)
    }
    @discardableResult func assignLocal() throws -> AttemptIdentity {
        try dispatcher.dispatch(localPlan, to: PartitionFixture.local()).get().assignment.identity
    }
    @discardableResult func assignRemote() throws -> AttemptIdentity {
        try dispatcher.dispatch(remotePlan, to: PartitionFixture.remote(remotePlan)).get().assignment.identity
    }
    func event(_ event: PartitionEvent, _ attempt: AttemptIdentity) throws {
        try dispatcher.observe(event, attempt: attempt, from: attempt.partitionID == localPlan.identifier ? PartitionFixture.studioOwner : PartitionFixture.workerOwner).get()
    }
    func waiting(_ order: UInt64, _ position: UInt64) -> PartitionEvent {
        .admission(PartitionAdmission(state: .waiting, ticket: UUID(uuidString: "00000000-0000-4000-8000-000000000007")!, order: order, position: position))
    }
    var admitted: PartitionEvent { .admission(PartitionAdmission(state: .admitted, ticket: UUID(uuidString: "00000000-0000-4000-8000-000000000007")!, order: 1)) }
    /// Local: waiting, admitted, started. The Studio's own lease decides admission; this only reports it.
    func runLocal(_ attempt: AttemptIdentity) throws {
        try event(waiting(1, 2), attempt); try event(admitted, attempt); try event(.started, attempt)
    }
    func runRemote(_ attempt: AttemptIdentity) throws {
        try event(.transfer(sent: 6, total: 6), attempt); try event(admitted, attempt); try event(.started, attempt)
    }
}
enum PartitionReplay {
    static let scenarios = ["plan", "collected", "failed", "refused", "retried"]
    static func run(_ name: String) throws -> PartitionContent {
        guard scenarios.contains(name) else { throw PreviewError.invalidArguments }
        let rig = try PartitionRig()
        let d = rig.dispatcher
        switch name {
        case "plan":
            // The local partition is running while the remote product is still being sent.
            let local = try rig.assignLocal(); rig.clock.set(seconds: 1)
            try rig.runLocal(local); rig.clock.set(seconds: 2)
            let remote = try rig.assignRemote()
            try rig.event(.transfer(sent: 3, total: 6), remote)
        case "collected":
            let local = try rig.assignLocal(); let remote = try rig.assignRemote()
            try rig.runLocal(local)
            try rig.event(.transfer(sent: 6, total: 6), remote); try rig.event(rig.waiting(7, 2), remote)
            _ = try d.collect(PartitionFixture.receipt(local, rig.localPlan, owner: PartitionFixture.studioOwner)).get()
            try rig.event(.cleanup(confirmed: true), local)
        case "failed":
            let local = try rig.assignLocal(); let remote = try rig.assignRemote()
            try rig.runLocal(local); try rig.runRemote(remote)
            _ = try d.collect(PartitionFixture.receipt(local, rig.localPlan, owner: PartitionFixture.studioOwner,
                                                       outcomes: [.passed, .failed, .passed])).get()
            _ = try d.collect(PartitionFixture.receipt(remote, rig.remotePlan, owner: PartitionFixture.workerOwner)).get()
            try rig.event(.cleanup(confirmed: true), local)
            // A genuine failure is not retried: asking again is refused and the row stays failed.
            _ = d.dispatch(rig.localPlan, to: PartitionFixture.local())
        case "refused":
            let a = PartitionFixture.planned(ArtifactPartition(identifier: "unit-a", kind: .simulatorUnit, bundlePaths: ["ServiceTests.xctest"], testIdentifiers: ["ServiceTests/JournalTests/testReplay"]))
            let b = PartitionFixture.planned(ArtifactPartition(identifier: "unit-b", kind: .simulatorUnit, bundlePaths: ["ServiceTests.xctest"], testIdentifiers: ["ServiceTests/JournalTests/testFence"]))
            let c = PartitionFixture.planned(ArtifactPartition(identifier: "ui-c", kind: .simulatorUI, bundlePaths: ["ServiceTests.xctest"], testIdentifiers: ["ServiceTests/LeaseTests/testReadOnly"]))
            let e = PartitionFixture.planned(ArtifactPartition(identifier: "unit-e", kind: .simulatorUnit, bundlePaths: ["ParserTests.xctest"], testIdentifiers: ["ParserTests/CoreTests/testDigest"]))
            d.setEnrollment(RepositoryEnrollment(key: "fixture-repository", enabled: false, proven: true)); _ = d.dispatch(a, to: PartitionFixture.local())
            d.setEnrollment(RepositoryEnrollment(key: "fixture-repository", enabled: true, proven: false)); _ = d.dispatch(b, to: PartitionFixture.local())
            d.setEnrollment(RepositoryEnrollment(key: "fixture-repository", enabled: true, proven: true))
            _ = d.dispatch(c, to: PartitionFixture.local())
            _ = d.dispatch(rig.localPlan, to: PartitionFixture.local(state: .paused))
            _ = d.dispatch(e, to: PartitionFixture.remote(nil))
        default:
            // The first attempt is not renewed, so Core expires it. A new generation replaces it and the
            // old attempt's late success is refused.
            let first = try rig.assignLocal(); try rig.runLocal(first)
            rig.clock.set(seconds: 100)
            d.contact(PartitionFixture.studio)
            try rig.event(.cleanup(confirmed: true), first)
            let second = try rig.assignLocal()
            try rig.runLocal(second)
            _ = d.collect(PartitionFixture.receipt(first, rig.localPlan, owner: PartitionFixture.studioOwner))
        }
        return d.content()
    }
}
