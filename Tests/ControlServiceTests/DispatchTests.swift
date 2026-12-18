import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl
// MARK: - Helpers
private typealias F = PartitionFixture
private func makeRig(_ enrollment: RepositoryEnrollment = RepositoryEnrollment(key: "fixture-repository", enabled: true, proven: true),
                 policy: AttemptPolicy = AttemptPolicy()) throws -> PartitionRig {
    try PartitionRig(enrollment: enrollment, policy: policy)
}
private func refusal(_ result: Result<PartitionAssignment, DispatchRefusal>) -> DispatchRefusal? {
    if case .failure(let reason) = result { return reason }
    return nil
}
private func row(_ content: PartitionContent, _ partition: String) -> PartitionRow? { content.rows.first { $0.partition == partition } }
private func partition(_ id: String, kind: WorkKind = .simulatorUnit, bundles: [String] = ["ServiceTests.xctest"], tests: [String] = ["ServiceTests/JournalTests/testReplay"],
                       residual: Bool = false) -> PlannedPartition {
    F.planned(ArtifactPartition(identifier: id, kind: kind, bundlePaths: bundles, testIdentifiers: residual ? [] : tests, isResidual: residual))
}
private func capabilities(arch: String = "arm64", kinds: [WorkKind] = [.simulatorUnit], places: UInt32 = 1) -> WorkerCapabilities {
    WorkerCapabilities(architecture: arch, operatingSystemVersion: "27.2", operatingSystemBuild: "24C101", xcodeVersion: "27.2", xcodeBuild: "18C99",
        simulators: [SimulatorCapability(runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifiers: ["iPhone-17"])],
        verifierVersion: "fixture-verifier", protocolVersion: ProtocolVersion(major: 1, minor: 1), availableStorageBytes: 1_000_000_000,
        capacities: [ResourceCapacity(poolKind: "simulator", count: places)], allowedWorkKinds: kinds)
}
private func target(_ base: WorkerTarget, state: WorkerEligibility? = nil, capabilities: WorkerCapabilities?? = nil) -> WorkerTarget {
    WorkerTarget(machine: base.machine, state: state ?? base.state, capabilities: capabilities ?? base.capabilities, owner: base.owner,
                 location: base.location, remoteEvidence: base.remoteEvidence)
}
private func attempts(_ rig: PartitionRig) -> [AttemptRecord] { rig.dispatcher.snapshot().attempts }
@Suite(.serialized) @MainActor struct DispatchTests {
    // MARK: The Worker's admission generation (B-17)
    @Test func theFirstAnsweredAdmissionReplyPinsTheWorkersGenerationAndAnotherGenerationIsRefused() throws {
        let worker = MachineIdentity(installationID: UUID())
        let source = SourceIdentity(machine: worker, localSourceID: "worker-admission")
        let binding = AdmissionBinding(attempt: AttemptIdentity(run: F.run, partitionID: "unit-a", generation: 1), backendAttemptID: UUID(),
            resource: ResourceIdentity(machine: worker, poolKind: "simulator", localResourceID: UUID().uuidString))
        let ticket = UUID(), pinned = UUID(), restarted = UUID()
        var admission = PinnedAdmission(binding: binding, source: source)
        func ask(_ sequence: UInt64, _ action: AdmissionAction, at time: UInt64) throws -> (frame: ControlFrame, request: AdmissionRequest) {
            let request = AdmissionRequest(binding: binding, sequence: sequence, action: action)
            let frame = ControlFrame(version: ProtocolVersion(minor: 2), requestID: UUID(), operation: .admissionRequest(request))
            try admission.expectResponse(to: frame, sentAtNanoseconds: time)
            return (frame, request)
        }
        func answer(_ asked: (frame: ControlFrame, request: AdmissionRequest), _ generation: UUID, _ state: SignalboxCore.AdmissionState,
                    sequence: UInt64, from: SourceIdentity? = nil, inReplyTo: UUID? = nil, binding other: AdmissionBinding? = nil) -> ControlFrame {
            ControlFrame(version: ProtocolVersion(minor: 2), requestID: UUID(), operation: .admissionResponse(AdmissionResponse(
                binding: other ?? binding, inReplyTo: inReplyTo ?? asked.frame.requestID, requestSequence: asked.request.sequence,
                action: asked.request.action.kind, source: from ?? source, generation: generation, sequence: sequence, state: state,
                ticket: ticket, order: 3, position: state == .waiting ? 1 : nil)))
        }
        func received(_ frame: ControlFrame, at time: UInt64) -> Bool { admission.receive(frame, receivedAtNanoseconds: time) }
        let acquire = try ask(1, .acquire(label: "unit-a"), at: 10)
        // Nothing pins from a reply that does not answer the request in flight.
        let elsewhere = AdmissionBinding(attempt: binding.attempt, backendAttemptID: UUID(), resource: binding.resource)
        #expect(!received(answer(acquire, restarted, .waiting, sequence: 1, inReplyTo: UUID()), at: 11))
        #expect(!received(answer(acquire, restarted, .waiting, sequence: 1,
            from: SourceIdentity(machine: worker, localSourceID: "other")), at: 11))
        #expect(!received(answer(acquire, restarted, .waiting, sequence: 1, binding: elsewhere), at: 11))
        #expect(admission.generation == nil)
        // The answer carries a generation Control was never told, and pins it.
        #expect(received(answer(acquire, pinned, .waiting, sequence: 1), at: 12))
        #expect(admission.generation == pinned)
        // A later generation, a restarted Worker's, is refused for this attempt and the pin holds.
        let poll = try ask(2, .poll(ticket: ticket), at: 20)
        #expect(!received(answer(poll, restarted, .admitted, sequence: 2), at: 21))
        #expect(admission.generation == pinned)
        #expect(received(answer(poll, pinned, .admitted, sequence: 2), at: 22))
        #expect(!received(answer(poll, pinned, .admitted, sequence: 3), at: 23))
    }

    // MARK: Refusing an assignment
    @Test func theWorkerTicketSurvivesPositionChangesAndPartitionExport() throws {
        let rig = try makeRig()
        let remote = try rig.assignRemote()
        let ticket = UUID()
        for position: UInt64 in [2, 1] {
            try rig.event(.admission(PartitionAdmission(state: .waiting, ticket: ticket, order: 7, position: position)), remote)
            let content = try JSONDecoder.pairing.decode(PartitionContent.self, from: rig.dispatcher.content().json())
            let row = try #require(content.rows.first)
            #expect(row.admissionTicket == ticket && row.admissionPosition == position && row.admissionOrder == 7)
            #expect(!row.holdsStudioSimulator && content.studioSimulatorsHeld == 0)
        }
    }

    @Test func aDisabledOrUnprovenRepositoryRefusesBeforeAnythingIsJournaledOrSent() throws {
        let off = try makeRig(RepositoryEnrollment(key: "r", enabled: false, proven: true))
        #expect(refusal(off.dispatcher.dispatch(off.localPlan, to: F.local())) == .repositoryDisabled)
        let unproven = try makeRig(RepositoryEnrollment(key: "r", enabled: true, proven: false))
        #expect(refusal(unproven.dispatcher.dispatch(unproven.localPlan, to: F.local())) == .repositoryUnproven)
        for each in [off, unproven] {
            #expect(each.endpoint.events.isEmpty && attempts(each).isEmpty)
            let shown = try #require(row(each.dispatcher.content(), F.servicesID))
            #expect(shown.stage == "refused" && shown.generation == 0 && shown.notice?.family != nil)
        }
        // Enrolment can change later and the same partition is then assigned.
        unproven.dispatcher.setEnrollment(RepositoryEnrollment(key: "r", enabled: true, proven: true))
        #expect((try? unproven.assignLocal())?.generation == 1)
        #expect(unproven.dispatcher.content().rows.count == 1)
    }
    @Test func onlySimulatorUnitWorkIsAssignedNeverUIPointerOrDeviceWork() throws {
        let rig = try makeRig()
        for kind in [WorkKind.simulatorUI, .localPointerUI, .attachedPhysicalDevice] {
            let asked = partition("p-\(kind.rawValue)", kind: kind)
            #expect(refusal(rig.dispatcher.dispatch(asked, to: F.local())) == .unsupportedWorkKind(kind))
        }
        #expect(rig.endpoint.events.isEmpty && attempts(rig).isEmpty)
        #expect(row(rig.dispatcher.content(), "p-simulatorUI")?.notice == .init(family: "kind", detail: "simulatorUI"))
    }
    @Test func aWorkerThatIsNotReadyOrWhoseCapabilitiesAreUnknownTakesNothing() throws {
        let rig = try makeRig()
        for state in WorkerEligibility.allCases where state != .ready {
            let result = rig.dispatcher.dispatch(rig.localPlan, to: target(F.local(), state: state))
            #expect(refusal(result) == .workerNotReady(state), Comment(rawValue: state.rawValue))
        }
        let unknown = target(F.local(), capabilities: .some(nil))
        #expect(refusal(rig.dispatcher.dispatch(rig.localPlan, to: unknown)) == .capabilitiesUnknown)
        // A ready worker that cannot run this product refuses with Core's concrete reason.
        #expect(refusal(rig.dispatcher.dispatch(rig.localPlan, to: target(F.local(), capabilities: capabilities(arch: "x86_64"))))
                == .artifact(.architectureMismatch))
        #expect(refusal(rig.dispatcher.dispatch(rig.localPlan, to: target(F.local(), capabilities: capabilities(kinds: [.simulatorUI]))))
                == .artifact(.workKindNotAllowed))
        #expect(refusal(rig.dispatcher.dispatch(rig.localPlan, to: target(F.local(), capabilities: capabilities(places: 0))))
                == .artifact(.noSimulatorCapacity))
        #expect(rig.endpoint.events.isEmpty && attempts(rig).isEmpty)
    }
    @Test func aRemoteTargetNeedsRelocationEvidenceForThatExactProduct() throws {
        let rig = try makeRig()
        let none = rig.dispatcher.dispatch(rig.remotePlan, to: F.remote(nil))
        #expect(refusal(none) == .artifact(.relocationUnverified) && refusal(none)?.family == "remote")
        let other = ArtifactRemoteEvidence(manifestDigest: rig.localPlan.manifestDigest, relocationVerified: true)
        let wrong = WorkerTarget(machine: F.worker, state: .ready, capabilities: TransferFixture.capabilities, owner: F.workerOwner,
                                 location: .remote, remoteEvidence: other)
        #expect(refusal(rig.dispatcher.dispatch(rig.remotePlan, to: wrong)) == .artifact(.proofDigestMismatch))
        let unproven = ArtifactRemoteEvidence(manifestDigest: rig.remotePlan.manifestDigest, relocationVerified: false)
        let notProven = WorkerTarget(machine: F.worker, state: .ready, capabilities: TransferFixture.capabilities, owner: F.workerOwner,
                                     location: .remote, remoteEvidence: unproven)
        #expect(refusal(rig.dispatcher.dispatch(rig.remotePlan, to: notProven)) == .artifact(.relocationUnverified))
        #expect(attempts(rig).isEmpty)
        // The same product runs locally without any relocation evidence: locality is not remote eligibility.
        #expect((try? rig.assignLocal())?.generation == 1)
        #expect((try? rig.assignRemote())?.generation == 1)
    }
    @Test func aRefusedDispatchNeverReplacesTheLiveRowOfAnActiveAttempt() throws {
        let rig = try makeRig()
        let attempt = try rig.assignLocal(); try rig.runLocal(attempt)
        // A second request for the same partition while it is active is refused by Core's authority.
        let again = rig.dispatcher.dispatch(rig.localPlan, to: F.local())
        #expect(refusal(again) == .authority(.retryNotAllowed))
        let shown = try #require(row(rig.dispatcher.content(), F.servicesID))
        #expect(shown.stage == "running" && shown.generation == 1 && shown.notice == .init(family: "retry", detail: "retryNotAllowed"))
        #expect(attempts(rig).count == 1)
    }
    @Test func aWorkerWithAnUnfinishedAttemptOrAStoppedControllerRefusesTheNextAssignment() throws {
        let rig = try makeRig()
        let first = try rig.assignLocal(); try rig.runLocal(first)
        _ = try rig.dispatcher.collect(F.receipt(first, rig.localPlan, owner: F.studioOwner)).get()
        // Cleanup is not confirmed yet, so the same machine is busy (Core's rule), whatever else is free.
        let next = partition("unit-next", tests: ["ServiceTests/LeaseTests/testReadOnly"])
        let busy = rig.dispatcher.dispatch(next, to: F.local())
        #expect(refusal(busy) == .authority(.workerBusy) && refusal(busy)?.family == "busy")
        try rig.event(.cleanup(confirmed: true), first)
        #expect((try? rig.dispatcher.dispatch(next, to: F.local()).get())?.assignment.identity.generation == 1)
        #expect(attempts(rig).count == 2)
    }
    // MARK: One current generation per partition
    @Test func eachPartitionHasOneCurrentGenerationAndAReplacementSupersedesTheExpiredOne() throws {
        let rig = try makeRig()
        let first = try rig.assignLocal(); try rig.runLocal(first)
        #expect(first.generation == 1)
        rig.clock.set(seconds: 100)                       // never renewed: Core expires the attempt
        let expired = try #require(row(rig.dispatcher.content(), F.servicesID))
        #expect(expired.stage == "expired" && expired.generation == 1 && expired.phase == "finished" && expired.passed == nil)
        rig.dispatcher.contact(F.studio)
        try rig.event(.cleanup(confirmed: true), first)
        let second = try rig.assignLocal()
        #expect(second.generation == 2 && rig.dispatcher.currentAttempt(of: F.servicesID) == second)
        // The remote partition has its own, independent generation counter.
        rig.dispatcher.contact(F.worker)
        #expect(try rig.assignRemote().generation == 1)
        try rig.runLocal(second)
        let shown = try #require(row(rig.dispatcher.content(), F.servicesID))
        #expect(shown.generation == 2 && shown.earlierGenerations == [1] && shown.stage == "running")
        #expect(rig.dispatcher.content().rows.filter { $0.partition == F.servicesID }.count == 1)
    }
    @Test func aLateSuccessFromAReplacedGenerationIsRefusedAndNeverTouchesTheCurrentAttempt() throws {
        let rig = try makeRig()
        let first = try rig.assignLocal(); try rig.runLocal(first)
        rig.clock.set(seconds: 100)
        rig.dispatcher.contact(F.studio)
        try rig.event(.cleanup(confirmed: true), first)
        let second = try rig.assignLocal(); try rig.runLocal(second)
        let late = F.receipt(first, rig.localPlan, owner: F.studioOwner)
        #expect({ if case .failure(.staleAttempt) = rig.dispatcher.collect(late) { true } else { false } }())
        #expect(rig.dispatcher.receipt(for: first) == nil)
        let shown = try #require(row(rig.dispatcher.content(), F.servicesID))
        #expect(shown.stage == "running" && shown.generation == 2 && shown.notice == .init(family: "stale", detail: "staleAttempt"))
        // Observations naming the old generation are refused too, except cleanup, which may always arrive.
        #expect({ if case .failure(.notCurrent) = rig.dispatcher.observe(.renewed, attempt: first, from: F.studioOwner) { true } else { false } }())
        // The current attempt still collects normally afterwards.
        #expect(try rig.dispatcher.collect(F.receipt(second, rig.localPlan, owner: F.studioOwner)).get().kind == .executed)
    }
    @Test func aGenuineTestFailureStaysFailedAndCannotBeRetried() throws {
        let rig = try makeRig()
        let attempt = try rig.assignLocal(); try rig.runLocal(attempt)
        let outcome = try rig.dispatcher.collect(F.receipt(attempt, rig.localPlan, owner: F.studioOwner, outcomes: [.passed, .failed, .passed])).get()
        #expect(outcome.kind == .failed && outcome.passed == 2 && outcome.failed == 1 && outcome.skipped == 0)
        try rig.event(.cleanup(confirmed: true), attempt)
        #expect(refusal(rig.dispatcher.dispatch(rig.localPlan, to: F.local())) == .authority(.retryNotAllowed))
        let shown = try #require(row(rig.dispatcher.content(), F.servicesID))
        #expect(shown.stage == "failed" && shown.generation == 1 && shown.failed == 1)
        #expect(attempts(rig).first?.outcome == .testFailed)
    }
    @Test func anAttemptThatNeverStartedMayBeAssignedAgainWithANewGeneration() throws {
        let rig = try makeRig()
        let first = try rig.assignLocal()
        try rig.event(.admission(PartitionAdmission(state: .refused)), first)
        let shown = try #require(row(rig.dispatcher.content(), F.servicesID))
        #expect(shown.stage == "neverStarted" && shown.phase == "finished")
        try rig.event(.cleanup(confirmed: true), first)
        #expect(try rig.assignLocal().generation == 2)
    }
    /// B-27: a Worker's `attemptRefused` (Core B-04) ends the ordered remote attempt as never started, keeps the
    /// refusal readable, and records the Worker's word on cleanup. On 2026-12-16 nothing did: Control renewed a refused
    /// MacBook attempt 239 times toward its deadline and held the Worker's place for it.
    @Test func aWorkersRefusalEndsTheAttemptItNamedAndNothingElse() throws {
        let rig = try makeRig()
        let attempt = try rig.assignRemote()
        func report(_ id: AttemptIdentity = attempt, confirmed: Bool = true) -> AttemptRefusalReport {
            AttemptRefusalReport(orderID: UUID(), attempt: id, refusal: "adapter", adapterRefusal: "adapter",
                                 detail: "authority clock unavailable", cleanupConfirmed: confirmed)
        }
        func refused(_ value: AttemptRefusalReport, from owner: QualifiedProcessIdentity = F.workerOwner) -> EventRefusal? {
            if case .failure(let reason) = rig.dispatcher.refused(value, from: owner) { return reason }
            return nil
        }
        // Before the reservation was admitted no order was sent, so there is nothing for a refusal to end.
        try rig.event(.transfer(sent: 6, total: 6), attempt)
        #expect(refused(report()) == .notAdmitted)
        try rig.event(rig.admitted, attempt)
        // Another process, or a refusal for an attempt this dispatcher never made, ends nothing.
        #expect(refused(report(), from: F.studioOwner) == .wrongOwner)
        #expect(refused(report(AttemptIdentity(run: attempt.run, partitionID: attempt.partitionID, generation: 9))) == .unknownAttempt)
        #expect(refused(report()) == nil)
        let shown = try #require(row(rig.dispatcher.content(), attempt.partitionID))
        #expect(shown.stage == "neverStarted" && shown.phase == "finished" && shown.cleanup == "confirmed")
        #expect(shown.notice == .init(family: "refused", detail: "adapter: adapter: authority clock unavailable"))
        // It ended: a renewal or a second refusal is refused, and the partition may be tried again.
        #expect({ if case .failure(.notActive) = rig.dispatcher.observe(.renewed, attempt: attempt, from: F.workerOwner) { true } else { false } }())
        #expect(refused(report()) == .notActive)
        #expect(try rig.assignRemote().generation == 2)

        // A refusal whose cleanup the Worker could not confirm quarantines it, as any unconfirmed cleanup does.
        let held = try makeRig()
        let other = try held.assignRemote()
        try held.event(.transfer(sent: 6, total: 6), other); try held.event(held.admitted, other)
        #expect({ if case .success = held.dispatcher.refused(report(other, confirmed: false), from: F.workerOwner) { true } else { false } }())
        #expect(held.dispatcher.snapshot().workers.first { $0.machine == F.workerOwner.machine }?.quarantined == true)
        // Once evidence started the attempt, a refusal cannot end it as never started.
        let running = try makeRig()
        let third = try running.assignRemote(); try running.runRemote(third)
        #expect({ if case .failure(.authority(.alreadyRunning)) = running.dispatcher.refused(report(third), from: F.workerOwner) { true } else { false } }())
    }
    /// B-31: an attempt that ended after its test process was launched and sends no evidence (signalbox-worker B-28)
    /// is reported `inconclusive`. On 2026-12-16 pilot run `4ccd158b` was renewed until the Worker was re-registered.
    @Test func aWorkersInconclusiveEndFinishesALaunchedAttemptAsInconclusive() throws {
        func report(_ id: AttemptIdentity, confirmed: Bool = true) -> AttemptRefusalReport {
            AttemptRefusalReport(orderID: UUID(), attempt: id, refusal: "inconclusive",
                                 detail: "exit 2; verdict unableToVerify; cleanup confirmed", cleanupConfirmed: confirmed)
        }
        // From running (evidence had started it) and from assigned (the Worker started it, no evidence came).
        for started in [true, false] {
            let rig = try makeRig()
            let attempt = try rig.assignRemote()
            if started { try rig.runRemote(attempt) } else { try rig.event(.transfer(sent: 6, total: 6), attempt); try rig.event(rig.admitted, attempt) }
            #expect({ if case .failure(.wrongOwner) = rig.dispatcher.refused(report(attempt), from: F.studioOwner) { true } else { false } }())
            #expect({ if case .success = rig.dispatcher.refused(report(attempt), from: F.workerOwner) { true } else { false } }())
            let shown = try #require(row(rig.dispatcher.content(), attempt.partitionID))
            #expect(shown.stage == "unreadable" && shown.phase == "finished" && shown.cleanup == "confirmed", "\(started)")
            #expect(shown.notice == .init(family: "inconclusive", detail: "inconclusive: exit 2; verdict unableToVerify; cleanup confirmed"))
            // It ended: no renewal keeps it, and a second report ends nothing.
            #expect({ if case .failure(.notActive) = rig.dispatcher.observe(.renewed, attempt: attempt, from: F.workerOwner) { true } else { false } }())
            #expect({ if case .failure(.notActive) = rig.dispatcher.refused(report(attempt), from: F.workerOwner) { true } else { false } }())
        }
        // Unconfirmed cleanup quarantines the Worker's place, as any unconfirmed cleanup does.
        let held = try makeRig()
        let other = try held.assignRemote(); try held.runRemote(other)
        #expect({ if case .success = held.dispatcher.refused(report(other, confirmed: false), from: F.workerOwner) { true } else { false } }())
        #expect(held.dispatcher.snapshot().workers.first { $0.machine == F.workerOwner.machine }?.quarantined == true)
    }
    // MARK: Residual selection
    @Test func theResidualRetainsEveryTestNotCarvedIncludingOnesAddedLater() throws {
        let selection = F.selection()
        let added = ResultTestIdentity(bundlePath: "ParserTests.xctest", testIdentifier: "ParserTests/CoreTests/testNewlyAdded")
        let later = F.selection(extraTests: [added])
        let before = try #require(selection.residual), after = try #require(later.residual)
        #expect(!before.expectedTests.contains(added) && after.expectedTests.contains(added))
        #expect(after.expectedTests.count == before.expectedTests.count + 1)
        // The carved partition is unchanged by an addition elsewhere, and the residual excludes exactly it.
        #expect(selection.carved == later.carved)
        #expect(after.partition.isResidual && after.partition.testIdentifiers.isEmpty)
        #expect(Set(after.partition.excludedTestIdentifiers) == Set(selection.carved[0].partition.testIdentifiers))
        // Every discovered test belongs to exactly one partition.
        let all = later.carved.flatMap(\.expectedTests) + after.expectedTests
        #expect(Set(all).count == all.count && Set(all) == Set(F.universe + [added]))
        // A test added to the carved bundle's namespace but not carved also lands in the residual.
        let more = ResultTestIdentity(bundlePath: "ServiceTests.xctest", testIdentifier: "ServiceTests/JournalTests/testBrandNew")
        #expect(F.selection(extraTests: [more]).residual?.expectedTests.contains(more) == true)
    }
    @Test func theWholePlanWithNothingCarvedIsOneResidualAndACompleteCarveLeavesNone() throws {
        let whole = try PartitionPlanner.select(universe: F.universe, carve: []).get()
        #expect(whole.carved.isEmpty && whole.residual?.expectedTests == F.universe && whole.residual?.partition.excludedTestIdentifiers.isEmpty == true)
        #expect(whole.residual?.partition.bundlePaths == ["ParserTests.xctest", "ServiceTests.xctest"])
        let everything = try PartitionPlanner.select(universe: F.universe, carve: [("all", F.universe.map(\.testIdentifier))]).get()
        #expect(everything.residual == nil && everything.carved.count == 1)
        // The planner's partitions are what Core's eligibility accepts: a residual and a carved one both dispatch.
        let rig = try makeRig()
        #expect((try? rig.assignLocal()) != nil && (try? rig.assignRemote()) != nil)
    }
    @Test func aBadCarveIsRefusedWithTheExactTestOrPartition() {
        let a = F.universe[0].testIdentifier, b = F.universe[1].testIdentifier
        func failure(_ universe: [ResultTestIdentity], _ carve: [(identifier: String, tests: [String])]) -> PlanRefusal? {
            if case .failure(let reason) = PartitionPlanner.select(universe: universe, carve: carve) { return reason }
            return nil
        }
        #expect(failure([], []) == .emptyUniverse)
        #expect(failure(F.universe + [F.universe[0]], []) == .duplicateTest(a))
        #expect(failure(F.universe, [("x", [])]) == .emptyCarve("x"))
        #expect(failure(F.universe, [("x", [a]), ("x", [b])]) == .duplicatePartition("x"))
        #expect(failure(F.universe, [("x", [a]), ("y", [a])]) == .overlappingTest(a))
        #expect(failure(F.universe, [("x", ["Missing/test"])]) == .unknownTest("Missing/test"))
        #expect(failure(F.universe, [(PartitionPlanner.residualIdentifier, [a])]) == .reservedIdentifier)
    }
    /// B-19: the verifier's export and the Worker take a carve only as whole `Bundle/Class` suites. The carved
    /// partition names them, sorted; its expected tests and the residual's exclusions stay the individual tests.
    @Test func aSuiteCarveNamesWholeSuitesAndKeepsTheirTestsAsTheExpectedOnes() throws {
        let names = ["ServiceTests": "ServiceTests.xctest", "ParserTests": "ParserTests.xctest"]
        func select(_ suites: [String], _ universe: [ResultTestIdentity] = F.universe) -> Result<PartitionSelection, PlanRefusal> {
            PartitionPlanner.select(universe: universe, identifier: "unit-remote", suites: suites, names: names)
        }
        let selection = try select(["ServiceTests/LeaseTests", "ServiceTests/JournalTests"]).get()
        let carved = try #require(selection.carved.first), residual = try #require(selection.residual)
        #expect(carved.partition == ArtifactPartition(identifier: "unit-remote", kind: .simulatorUnit, bundlePaths: ["ServiceTests.xctest"],
                                                      testIdentifiers: ["ServiceTests/JournalTests", "ServiceTests/LeaseTests"]))
        #expect(carved.expectedTests == Array(F.universe.prefix(3)))
        #expect(residual.partition.excludedTestIdentifiers == F.universe.prefix(3).map(\.testIdentifier).sorted())
        #expect(residual.expectedTests == Array(F.universe.dropFirst(3)))
        // Xcode's own `test://` names carve by the bundle's name and the class, as the verifier names them.
        let url = ["MoonColaTests/SeededGeneratorTests/a()", "MoonColaTests/SeededGeneratorTests/b()", "MoonColaTests/OtherTests/c()"]
            .map { ResultTestIdentity(bundlePath: "MoonCola.app/PlugIns/MoonColaTests.xctest", testIdentifier: "test://com.apple.xcode/MoonCola/" + $0) }
        let moon = try PartitionPlanner.select(universe: url, identifier: "unit-remote", suites: ["MoonColaTests/SeededGeneratorTests"],
                                               names: ["MoonColaTests": "MoonCola.app/PlugIns/MoonColaTests.xctest"]).get()
        #expect(moon.carved[0].partition.testIdentifiers == ["MoonColaTests/SeededGeneratorTests"] && moon.carved[0].expectedTests == Array(url.prefix(2)))
        // A suite with no test, a repeated suite, a bundle the names do not hold and an empty carve are refused.
        #expect(select(["ServiceTests/JournalTests", "ServiceTests/GoneTests"]) == .failure(.unknownTest("ServiceTests/GoneTests")))
        #expect(select(["ServiceTests/JournalTests", "ServiceTests/JournalTests"]) == .failure(.overlappingTest("unit-remote")))
        #expect(select(["Unnamed/JournalTests"]) == .failure(.emptyCarve("unit-remote")))
        #expect(select([]) == .failure(.emptyCarve("unit-remote")))
        // Carving every suite leaves no Studio share.
        #expect(try select(["ServiceTests/JournalTests", "ServiceTests/LeaseTests", "ParserTests/CoreTests"]).get().residual == nil)
    }
    // MARK: Local progress and remote waiting
    @Test func localExecutionProgressesWhileTheRemoteTransferAndAdmissionWaitWithoutHoldingAStudioPlace() throws {
        let rig = try makeRig()
        let local = try rig.assignLocal(), remote = try rig.assignRemote()
        // The remote partition is mid-transfer; the local one is waiting for the Studio's own place.
        try rig.event(.transfer(sent: 2, total: 6), remote)
        try rig.event(rig.waiting(5, 3), local)
        var content = rig.dispatcher.content()
        #expect(row(content, F.servicesID)?.stage == "waitingAdmission" && row(content, F.servicesID)?.holdsStudioSimulator == false)
        #expect(row(content, "unit-residual")?.stage == "transferring" && content.studioSimulatorsHeld == 0)
        // The Studio grants the local place and the attempt runs while the remote one is still sending.
        try rig.event(rig.admitted, local); try rig.event(.started, local)
        content = rig.dispatcher.content()
        #expect(row(content, F.servicesID)?.stage == "running" && row(content, F.servicesID)?.holdsStudioSimulator == true)
        #expect(row(content, "unit-residual")?.stage == "transferring" && row(content, "unit-residual")?.holdsStudioSimulator == false)
        #expect(content.studioSimulatorsHeld == 1)
        // The remote product finishes sending and waits for the Worker's own admission: still no Studio place.
        try rig.event(.transfer(sent: 6, total: 6), remote); try rig.event(rig.waiting(9, 2), remote)
        content = rig.dispatcher.content()
        #expect(row(content, "unit-residual")?.stage == "waitingAdmission" && row(content, "unit-residual")?.admissionPosition == 2)
        #expect(content.studioSimulatorsHeld == 1)
        // The local attempt finishes and its place goes with it, while the remote one is untouched.
        _ = try rig.dispatcher.collect(F.receipt(local, rig.localPlan, owner: F.studioOwner)).get()
        content = rig.dispatcher.content()
        #expect(content.studioSimulatorsHeld == 0 && row(content, F.servicesID)?.stage == "executed" && row(content, "unit-residual")?.stage == "waitingAdmission")
        // A remote attempt does not hold a Studio place even when it runs.
        try rig.event(rig.admitted, remote); try rig.event(.started, remote)
        content = rig.dispatcher.content()
        #expect(row(content, "unit-residual")?.stage == "running" && content.studioSimulatorsHeld == 0)
    }
    @Test func anEndedStudioAttemptWhoseCleanupIsUnconfirmedClaimsNeitherAHoldNorNone() throws {
        // B-02: once a Studio-run attempt that was granted the place has ended, only its confirmed cleanup says the place is free.
        let rig = try makeRig()
        let local = try rig.assignLocal(), remote = try rig.assignRemote()
        func shown(_ id: String) throws -> PartitionRow { try #require(row(rig.dispatcher.content(), id)) }
        #expect(PartitionPanel.holdKey(try shown(F.servicesID)) == "partition.noHold")      // assigned, never granted
        try rig.runLocal(local); try rig.runRemote(remote)
        let running = try shown(F.servicesID)
        #expect(running.holdsStudioSimulator && !running.holdUnconfirmed && PartitionPanel.holdKey(running) == "partition.holds")
        // Both end; nobody has confirmed either cleanup.
        _ = try rig.dispatcher.collect(F.receipt(local, rig.localPlan, owner: F.studioOwner)).get()
        _ = try rig.dispatcher.collect(F.receipt(remote, rig.remotePlan, owner: F.workerOwner)).get()
        let ended = try shown(F.servicesID)
        #expect(!ended.holdsStudioSimulator && ended.holdUnconfirmed && ended.cleanup == "unconfirmed" && ended.stage == "executed")
        #expect(PartitionPanel.holdKey(ended) == "partition.holdUnconfirmed")
        // A Worker's attempt never held a Studio place, whatever its cleanup says.
        let worker = try shown("unit-residual")
        #expect(!worker.holdUnconfirmed && worker.cleanup == "unconfirmed" && PartitionPanel.holdKey(worker) == "partition.noHold")
        // A report that cleanup is still not confirmed changes nothing; a confirmed one says the place is free.
        try rig.event(.cleanup(confirmed: false), local)
        #expect(PartitionPanel.holdKey(try shown(F.servicesID)) == "partition.holdUnconfirmed")
        let unconfirmed = rig.dispatcher.content()
        try rig.event(.cleanup(confirmed: true), local)
        let confirmed = try shown(F.servicesID)
        #expect(!confirmed.holdUnconfirmed && confirmed.cleanup == "confirmed" && PartitionPanel.holdKey(confirmed) == "partition.noHold")
        // The export carries it and reads back; the card draws the third wording in every language, apart from the other two.
        #expect(try JSONDecoder.pairing.decode(PartitionContent.self, from: unconfirmed.json()) == unconfirmed)
        for language in ["en", "es", "de", "fr", "ja"] {
            let words = ["partition.holds", "partition.noHold", "partition.holdUnconfirmed"].map { PreviewStrings.text($0, language: language) }
            #expect(Set(words).count == 3 && !words[2].hasPrefix("partition."), Comment(rawValue: language))
            #expect(language == "en" || words[2] != PreviewStrings.text("partition.holdUnconfirmed"), Comment(rawValue: language))
            let drawn = try NativeCapture.png(CardContent.partition(unconfirmed), language: language)
            let released = try NativeCapture.png(CardContent.partition(rig.dispatcher.content()), language: language)
            #expect(drawn.count > 10_000 && drawn != released, Comment(rawValue: language))
        }
    }
    @Test func anAttemptNeverReadsAsRunningBeforeCoreStartedItAndStartNeedsTheAdmissionAndTheTransfer() throws {
        let rig = try makeRig()
        let local = try rig.assignLocal(), remote = try rig.assignRemote()
        func stage(_ id: String) -> String? { row(rig.dispatcher.content(), id)?.stage }
        #expect(stage(F.servicesID) == "assigned" && stage("unit-residual") == "assigned")
        func fails(_ result: Result<Void, EventRefusal>, _ expected: EventRefusal) -> Bool { { if case .failure(let reason) = result { reason == expected } else { false } }() }
        #expect(fails(rig.dispatcher.observe(.started, attempt: local, from: F.studioOwner), .notAdmitted))
        try rig.event(rig.waiting(1, 1), local)
        #expect(fails(rig.dispatcher.observe(.started, attempt: local, from: F.studioOwner), .notAdmitted) && stage(F.servicesID) == "waitingAdmission")
        try rig.event(rig.admitted, local)
        #expect(stage(F.servicesID) == "admitted")                   // a granted place is not a running attempt
        try rig.event(rig.admitted, remote)
        #expect(fails(rig.dispatcher.observe(.started, attempt: remote, from: F.workerOwner), .transferIncomplete))
        try rig.event(.transfer(sent: 6, total: 6), remote); try rig.event(.started, remote)
        #expect(stage("unit-residual") == "running")
        #expect(fails(rig.dispatcher.observe(.started, attempt: remote, from: F.workerOwner), .authority(.alreadyRunning)))
    }
    @Test func workerObservationsAreCheckedAgainstTheAttemptsOwnerAndShape() throws {
        let rig = try makeRig()
        let local = try rig.assignLocal(), remote = try rig.assignRemote()
        func result(_ event: PartitionEvent, _ attempt: AttemptIdentity, _ owner: QualifiedProcessIdentity) -> EventRefusal? {
            if case .failure(let reason) = rig.dispatcher.observe(event, attempt: attempt, from: owner) { return reason }
            return nil
        }
        #expect(result(.renewed, local, F.workerOwner) == .wrongOwner)
        #expect(result(.renewed, AttemptIdentity(run: F.run, partitionID: "nope", generation: 1), F.studioOwner) == .unknownAttempt)
        #expect(result(.transfer(sent: 1, total: 6), local, F.studioOwner) == .notRemote)
        #expect(result(.transfer(sent: 7, total: 6), remote, F.workerOwner) == .transferInvalid)
        #expect(result(.transfer(sent: 0, total: 0), remote, F.workerOwner) == .transferInvalid)
        #expect(result(.transfer(sent: 4, total: 6), remote, F.workerOwner) == nil)
        #expect(result(.transfer(sent: 3, total: 6), remote, F.workerOwner) == .transferInvalid)      // no going backwards
        #expect(result(.transfer(sent: 5, total: 9), remote, F.workerOwner) == .transferInvalid)      // the total is fixed
        #expect(result(.admission(PartitionAdmission(state: .waiting)), local, F.studioOwner) == .malformedAdmission)
        #expect(result(.admission(PartitionAdmission(state: .admitted)), local, F.studioOwner) == .malformedAdmission)
        // Renewal keeps an attempt alive past Core's authorization window.
        try rig.runLocal(local)
        rig.clock.set(seconds: 60); #expect(result(.renewed, local, F.studioOwner) == nil)
        rig.clock.set(seconds: 120); #expect(result(.renewed, local, F.studioOwner) == nil)
        #expect(row(rig.dispatcher.content(), F.servicesID)?.stage == "running")
        // A worker's heartbeat alone (S-08 owns freshness) is not renewal: the remote attempt expired.
        #expect(row(rig.dispatcher.content(), "unit-residual")?.stage == "expired")
        #expect(result(.renewed, remote, F.workerOwner) == .notActive)
    }
    @Test func aQuarantinedAdmissionFencesTheAttemptAndARefusedOneEndsItNeverStarted() throws {
        let rig = try makeRig()
        let local = try rig.assignLocal()
        try rig.event(.admission(PartitionAdmission(state: .quarantined, ticket: UUID())), local)
        #expect(row(rig.dispatcher.content(), F.servicesID)?.stage == "invalidated")
        #expect(attempts(rig).first?.outcome == .infrastructureInconclusive && attempts(rig).first?.endReason == .invalidated)
        // Blocked and unknown admissions are shown, not treated as progress and not as an ending.
        let other = try makeRig()
        let attempt = try other.assignLocal()
        try other.event(.admission(PartitionAdmission(state: .blocked)), attempt)
        #expect(row(other.dispatcher.content(), F.servicesID)?.stage == "waitingAdmission" && row(other.dispatcher.content(), F.servicesID)?.admission == "blocked")
    }
    // MARK: Journal and delivery
    @Test func theAssignmentIsJournaledBeforeItIsDeliveredAndAFailedStepEndsItNeverStarted() throws {
        let rig = try makeRig()
        let attempt = try rig.assignLocal()
        #expect(rig.endpoint.events == [.journal(F.servicesID, 1), .deliver(F.servicesID, 1, .local)])
        _ = attempt
        let journal = try makeRig(); journal.endpoint.journalFails = true
        #expect(refusal(journal.dispatcher.dispatch(journal.localPlan, to: F.local())) == .journalFailed)
        #expect(journal.endpoint.events.isEmpty && attempts(journal).first?.outcome == .neverStarted)
        let delivery = try makeRig(); delivery.endpoint.deliveryFails = true
        #expect(refusal(delivery.dispatcher.dispatch(delivery.localPlan, to: F.local())) == .deliveryFailed)
        #expect(attempts(delivery).first?.outcome == .neverStarted && delivery.endpoint.events == [.journal(F.servicesID, 1)])
        let shown = try #require(row(delivery.dispatcher.content(), F.servicesID))
        #expect(shown.stage == "neverStarted" && shown.notice == .init(family: "delivery", detail: "delivery"))
        // After cleanup, the same partition is assigned again as generation 2.
        delivery.endpoint.deliveryFails = false
        try delivery.event(.cleanup(confirmed: true), try #require(delivery.dispatcher.currentAttempt(of: F.servicesID)))
        #expect(try delivery.assignLocal().generation == 2)
    }
    // MARK: Collected outcomes keep their evidence identity
    @Test func executedZeroSkippedFailedAndUnreadableOutcomesAreDistinctAndNoneButExecutedIsASuccessMarker() throws {
        let cases: [(OutcomeKind, ResultParseState, [ResultTestOutcome], AttemptOutcome)] = [
            (.executed, .parsed, [.passed, .passed, .skipped], .succeeded),
            (.failed, .parsed, [.passed, .failed, .skipped], .testFailed),
            (.zeroTests, .parsed, [], .infrastructureInconclusive),
            (.allSkipped, .parsed, [.skipped, .skipped, .skipped], .infrastructureInconclusive),
            (.missing, .missing, [], .infrastructureInconclusive),
            (.unparseable, .unparseable, [], .infrastructureInconclusive),
        ]
        for (kind, parse, tests, authority) in cases {
            let rig = try makeRig()
            let attempt = try rig.assignLocal(); try rig.runLocal(attempt)
            let receipt = F.receipt(attempt, rig.localPlan, owner: F.studioOwner, parse: parse, outcomes: tests)
            let trimmed = ResultReceipt(attempt: attempt, owner: F.studioOwner, manifestDigest: receipt.manifestDigest, candidateTree: receipt.candidateTree,
                plan: receipt.plan, configuration: receipt.configuration, environment: receipt.environment, parseState: parse,
                bundlePaths: receipt.bundlePaths, tests: Array(receipt.tests.prefix(tests.count)))
            let outcome = try rig.dispatcher.collect(trimmed).get()
            #expect(outcome.kind == kind && kind.authority == authority, Comment(rawValue: kind.rawValue))
            #expect(attempts(rig).first?.outcome == authority && attempts(rig).first?.endReason == .reported)
            #expect(outcome.passed + outcome.failed + outcome.skipped == tests.count)
            let shown = try #require(row(rig.dispatcher.content(), F.servicesID))
            #expect(shown.stage == kind.stage.rawValue && shown.generation == 1 && shown.passed == outcome.passed)
            // The outcome carries the identities that tie it to exactly this attempt, product and candidate.
            #expect(outcome.evidence.partition == F.servicesID && outcome.evidence.generation == 1)
            #expect(outcome.evidence.manifestDigest == String(rig.localPlan.manifestDigest.sha256.prefix(12)))
            #expect(outcome.evidence.candidateTree == F.candidate && outcome.evidence.plan == "Unit" && outcome.evidence.configuration == "Debug")
            #expect(outcome.evidence.bundlePaths == ["ServiceTests.xctest"] && outcome.evidence.owner == "4100@1000")
            #expect(outcome.evidence.reference == "44444444/unit-services#1" && shown.evidence?.reference == outcome.evidence.reference)
            #expect(rig.dispatcher.receipt(for: attempt) == trimmed)
        }
    }
    @Test func aReceiptThatDoesNotMatchItsAttemptIsRefusedAndTheAttemptKeepsRunning() throws {
        let rig = try makeRig()
        let attempt = try rig.assignLocal()
        let good = F.receipt(attempt, rig.localPlan, owner: F.studioOwner)
        func refused(_ receipt: ResultReceipt) -> CollectionRefusal? {
            if case .failure(let reason) = rig.dispatcher.collect(receipt) { return reason }
            return nil
        }
        func variant(owner: QualifiedProcessIdentity? = nil, digest: ArtifactDigest? = nil, candidate: String? = nil, plan: String? = nil,
                     configuration: String? = nil, environment: ArtifactEnvironment? = nil, version: Int = 1, id: AttemptIdentity? = nil) -> ResultReceipt {
            ResultReceipt(version: version, attempt: id ?? attempt, owner: owner ?? good.owner, manifestDigest: digest ?? good.manifestDigest,
                candidateTree: candidate ?? good.candidateTree, plan: plan ?? good.plan, configuration: configuration ?? good.configuration,
                environment: environment ?? good.environment, bundlePaths: good.bundlePaths, tests: good.tests)
        }
        #expect(refused(good) == .notRunning)                       // assigned is not running
        try rig.runLocal(attempt)
        #expect(refused(variant(version: 2)) == .unsupportedVersion)
        #expect(refused(variant(id: AttemptIdentity(run: F.run, partitionID: "nope", generation: 1))) == .unknownAttempt)
        #expect(refused(variant(owner: F.workerOwner)) == .wrongOwner)
        #expect(refused(variant(digest: rig.remotePlan.manifestDigest)) == .manifestMismatch)
        #expect(refused(variant(candidate: "another-tree")) == .candidateMismatch)
        #expect(refused(variant(plan: "Other")) == .planMismatch)
        #expect(refused(variant(configuration: "Release")) == .configurationMismatch)
        let env = ArtifactEnvironment(sdk: "iphonesimulator", architecture: "arm64", xcodeVersion: "27.3", xcodeBuild: "18D00", verifierVersion: "fixture-verifier")
        #expect(refused(variant(environment: env)) == .environmentMismatch)
        let shown = try #require(row(rig.dispatcher.content(), F.servicesID))
        #expect(shown.stage == "running" && shown.notice?.family == "binding" && shown.evidence == nil)
        #expect(attempts(rig).first?.outcome == nil)
        #expect(try rig.dispatcher.collect(good).get().kind == .executed)
        #expect(refused(good) == .staleAttempt || refused(good) == .alreadyFinished)  // a second copy never counts twice
        let done = try #require(row(rig.dispatcher.content(), F.servicesID))
        #expect(done.stage == "executed" && done.evidence?.reference == "44444444/unit-services#1")
    }
    @Test func theSnapshotThePartitionsKeepIsCoresOwnAndNothingHereIsWholeGateProof() throws {
        let rig = try makeRig()
        let local = try rig.assignLocal(); try rig.runLocal(local)
        _ = try rig.dispatcher.collect(F.receipt(local, rig.localPlan, owner: F.studioOwner)).get()
        let snapshot = rig.dispatcher.snapshot()
        #expect(snapshot.controller == F.controller && snapshot.attempts.count == 1 && snapshot.attempts[0].assignment.identity == local)
        let content = rig.dispatcher.content()
        #expect(!content.fullGateProof && !content.remoteExecutionProven && content.label == "synthetic fixture")
        // One partition of two collected does not satisfy Core's completeness: the remote one is missing.
        let required = RequiredResultPartition(manifest: rig.localPlan.manifest, manifestDigest: rig.localPlan.manifestDigest,
            currentAttempt: local, expectedTests: rig.selection.carved[0].expectedTests)
        let other = RequiredResultPartition(manifest: rig.remotePlan.manifest, manifestDigest: rig.remotePlan.manifestDigest,
            currentAttempt: AttemptIdentity(run: F.run, partitionID: "unit-residual", generation: 1), expectedTests: rig.selection.residual!.expectedTests)
        let request = ResultGateRequest(run: F.run, candidateTree: F.candidate, plan: "Unit", required: [required, other], authority: snapshot,
                                        receipts: [try #require(rig.dispatcher.receipt(for: local))])
        let verdict = ResultCompletenessPolicy.evaluate(request)
        #expect(verdict.verdict == .unableToVerify && verdict.diagnostics.contains { $0.issue == .missingPartition && $0.partitionID == "unit-residual" })
        #expect(!verdict.authorizesWholeRunProof)
    }
    // MARK: Worker registry and replay
    @Test func theRegistryNamesAWorkersReadinessAndCapabilitiesForDispatchAndUnknownWorkersAreNotReady() throws {
        let registry = WorkerRegistry(clock: SteppedMonotonicClock(), requirements: nil)
        let unknown = registry.readiness(of: F.worker)
        #expect(unknown.state == .unknown && unknown.capabilities == nil)
        let missing = registry.target(F.worker, owner: F.workerOwner, location: .remote)
        let rig = try makeRig()
        #expect(missing.state == .unknown && refusal(rig.dispatcher.dispatch(rig.remotePlan, to: missing)) == .workerNotReady(.unknown))
        // Without the controller's own requirements no worker can be ready, however healthy its report.
        let fingerprint = try PublicKeyFingerprint(sha256: String(repeating: "a", count: 64))
        let peer = PresentedWorker(machine: F.worker, instanceID: UUID(uuidString: "66666666-6666-6666-6666-666666666666")!, fingerprint: fingerprint)
        let source = SourceIdentity(machine: F.worker, localSourceID: "worker-readiness")
        let event = SnapshotEvent(source: source, generation: UUID(uuidString: "77777777-7777-7777-7777-777777777777")!, sequence: 1, receivedAtNanoseconds: 0, kind: .full)
        let report = ReadinessReport(requirements: nil, capabilities: TransferFixture.capabilities, runtimeInventoryComplete: true, externalPower: true,
            pressureNormal: true, awake: true, executionUserAvailable: true, batteryAllowed: false, lease: .available, advice: .ready, blockers: [])
        let frame = ControlFrame(version: ProtocolVersion(major: 1, minor: 1), requestID: UUID(), operation: .readinessSnapshot(ReadinessSnapshot(event: event, report: report)))
        #expect(registry.receive(frame, from: peer) == .recorded)
        let known = registry.readiness(of: F.worker)
        #expect(known.capabilities == TransferFixture.capabilities && known.state != .ready)
    }
    @Test func everyReplayScenarioRunsTheRealDispatcherAndIsDeterministic() throws {
        for name in PartitionReplay.scenarios {
            let first = try PartitionReplay.run(name), second = try PartitionReplay.run(name)
            #expect(first == second && !first.rows.isEmpty, Comment(rawValue: name))
            #expect(try first.json() == second.json() && !first.fullGateProof && !first.remoteExecutionProven)
            #expect(try JSONDecoder.pairing.decode(PartitionContent.self, from: first.json()) == first)
        }
        #expect(throws: (any Error).self) { try PartitionReplay.run("nope") }
        let plan = try PartitionReplay.run("plan")
        #expect(row(plan, F.servicesID)?.stage == "running" && row(plan, "unit-residual")?.stage == "transferring" && plan.studioSimulatorsHeld == 1)
        #expect(row(plan, "unit-residual")?.transferSent == 3 && row(plan, "unit-residual")?.location == "remote")
        let collected = try PartitionReplay.run("collected")
        #expect(row(collected, F.servicesID)?.stage == "executed" && row(collected, "unit-residual")?.stage == "waitingAdmission" && collected.studioSimulatorsHeld == 0)
        #expect(row(collected, F.servicesID)?.cleanup == "confirmed" && row(collected, "unit-residual")?.cleanup == "unconfirmed")
        let failed = try PartitionReplay.run("failed")
        #expect(row(failed, F.servicesID)?.stage == "failed" && row(failed, F.servicesID)?.failed == 1 && row(failed, F.servicesID)?.notice?.family == "retry")
        #expect(row(failed, "unit-residual")?.stage == "executed" && row(failed, "unit-residual")?.evidence?.reference == "44444444/unit-residual#1")
        let retried = try PartitionReplay.run("retried")
        #expect(row(retried, F.servicesID)?.generation == 2 && row(retried, F.servicesID)?.earlierGenerations == [1] && row(retried, F.servicesID)?.notice?.family == "stale")
        let refused = try PartitionReplay.run("refused")
        #expect(refused.rows.map(\.partition) == ["ui-c", "unit-a", "unit-b", "unit-e", F.servicesID])
        #expect(Dictionary(uniqueKeysWithValues: refused.rows.map { ($0.partition, $0.notice?.family ?? "") }) ==
                ["unit-a": "disabled", "unit-b": "unproven", "ui-c": "kind", F.servicesID: "worker", "unit-e": "remote"])
        #expect(refused.rows.allSatisfy { $0.stage == "refused" && $0.generation == 0 })
    }
    // MARK: Presentation
    @Test func theLauncherAcceptsOnePartitionFixtureAndNeverCombinesItWithAnotherSource() throws {
        let options = try PreviewOptions.parse(["--partition-fixture", "failed", "--capture", "/o.json", "--capture-format", "inspector-json"])
        #expect(options.partitionFixture == "failed" && options.captureFormat == .inspectorJSON)
        #expect(throws: (any Error).self) { try PreviewOptions.parse(["--partition-fixture", "other"]) }
        #expect(throws: (any Error).self) { try PreviewOptions.parse(["--partition-fixture", "plan", "--fixture", "idle"]) }
        #expect(throws: (any Error).self) { try PreviewOptions.parse(["--partition-fixture", "plan", "--pairing-replay", "/s.json"]) }
        #expect(throws: (any Error).self) { try PreviewOptions.parse(["--partition-fixture", "plan", "--transfer-fixture", "sent", "--transfer-scratch", "/t"]) }
        #expect(throws: (any Error).self) { try PreviewOptions.parse(["--partition-fixture", "plan", "--observe", "live"]) }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("part-\(UUID().uuidString).png")
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("part-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: png); try? FileManager.default.removeItem(at: json) }
        let content = try PartitionReplay.run("plan")
        try NativeCapture.write(PreviewOptions.parse(["--partition-fixture", "plan", "--capture", png.path]), partition: content)
        try NativeCapture.write(PreviewOptions.parse(["--partition-fixture", "plan", "--capture", json.path, "--capture-format", "inspector-json"]), partition: content)
        #expect(try Data(contentsOf: png).count > 10_000 && Data(contentsOf: json) == content.json())
        try NativeCapture.write(PreviewOptions.parse(["--partition-fixture", "plan"]), partition: content)    // no destination: nothing written
    }
    @Test func everyStageAdmissionAndReasonLabelResolvesInFiveLocalesAndTheCardRendersInEach() throws {
        var keys = ["partition.title", "partition.overview", "partition.note", "partition.held", "partition.more", "partition.product",
                    "partition.generation", "partition.earlier", "partition.transfer", "partition.queue", "partition.holds", "partition.noHold", "partition.holdUnconfirmed",
                    "partition.counts", "partition.evidence", "partition.cleanup.confirmed", "partition.cleanup.unconfirmed",
                    "partition.location.local", "partition.location.remote", "partition.location.none", "Unit partitions",
                    "Partition fixture is not gate or landing evidence."]
        keys += PartitionStage.allCases.map { "partition.stage." + $0.rawValue }
        keys += ["waiting", "admitted", "blocked", "refused", "cancelled", "released", "quarantined", "unknown"].map { "partition.admission." + $0 }
        let families = ["disabled", "unproven", "kind", "worker", "capabilities", "artifact", "remote", "busy", "retry", "stopped", "authority",
                        "journal", "delivery", "stale", "owner", "binding", "finished", "refused"]
        keys += families.map { "partition.refusal." + $0 }
        #expect(PartitionStage.allCases.count == 16 && Set(SignalboxCore.AdmissionState.allCases.map(\.rawValue)) == ["waiting", "admitted", "blocked", "refused", "cancelled", "released", "quarantined", "unknown"])
        // Every family the dispatcher can emit has a label, so no concrete reason ever reads as a bare key.
        var emitted: Set<String> = []
        for kind in WorkKind.allCases { emitted.insert(DispatchRefusal.unsupportedWorkKind(kind).family) }
        emitted.formUnion([DispatchRefusal.repositoryDisabled, .repositoryUnproven, .workerNotReady(.paused), .capabilitiesUnknown, .journalFailed, .deliveryFailed].map(\.family))
        emitted.formUnion(ArtifactRejection.allCasesForTest.map { DispatchRefusal.artifact($0).family })
        emitted.formUnion(attemptRejections.map { DispatchRefusal.authority($0).family })
        for reason in [CollectionRefusal.unsupportedVersion, .unknownAttempt, .staleAttempt, .alreadyFinished, .notRunning, .wrongOwner, .manifestMismatch,
                       .candidateMismatch, .planMismatch, .configurationMismatch, .environmentMismatch, .authority(.notRunning)] { emitted.insert(reason.family) }
        #expect(emitted.isSubset(of: Set(families)), Comment(rawValue: emitted.subtracting(families).sorted().joined(separator: ",")))
        let scenarios = try ["plan", "failed", "refused", "retried"].map { try PartitionReplay.run($0) }
        var renders: [Data] = []
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            // A localized stage label is never the raw key and, outside English, never the English text unchanged.
            for stage in PartitionStage.allCases {
                let label = PreviewStrings.text("partition.stage." + stage.rawValue, language: language)
                #expect(label != "partition.stage." + stage.rawValue && (language == "en" || label != PreviewStrings.text("partition.stage." + stage.rawValue)))
            }
            for scenario in scenarios { #expect(try NativeCapture.png(CardContent.partition(scenario), language: language).count > 10_000) }
            renders.append(try NativeCapture.png(CardContent.partition(scenarios[0]), language: language))
        }
        #expect(Set(renders).count == 5)
        #expect(PreviewStrings.text("partition.stage.running", language: "de") == "Läuft")
        #expect(PreviewStrings.text("partition.counts", language: "ja").contains("%1$lld"))
    }
    @Test func stageLabelsNeverClaimMoreThanTheAttemptReported() {
        // The only stages that may read as progress or success are the ones Core's phase and the receipt allow.
        let honest: [PartitionStage: [String]] = [
            .assigned: ["nothing reported"], .waitingAdmission: ["Waiting"], .admitted: ["not started"], .transferring: ["Sending"],
            .zeroTests: ["not a pass"], .allSkipped: ["not a pass"], .expired: ["unknown"], .disconnected: ["unknown"],
            .invalidated: ["unknown"], .controllerChanged: ["unknown"], .neverStarted: ["never started"], .refused: ["nothing assigned"],
        ]
        for (stage, words) in honest {
            let label = PreviewStrings.text("partition.stage." + stage.rawValue)
            #expect(words.allSatisfy { label.contains($0) }, Comment(rawValue: label))
            #expect(!label.localizedCaseInsensitiveContains("running") && !label.localizedCaseInsensitiveContains("passed"), Comment(rawValue: label))
        }
        #expect(PreviewStrings.text("partition.stage.executed") == "Executed, no failures")
        #expect(OutcomeKind.allCases.filter { $0.authority == .succeeded } == [.executed])
    }
    @Test func theRowsAnnounceThePartitionStageAndConcreteReasonForAssistiveTechnologyAndTruncate() throws {
        let failed = try PartitionReplay.run("failed")
        let shown = try #require(row(failed, F.servicesID))
        #expect(PartitionPanel.accessibilityText(shown) == "unit-services, Failed: a test failed, This Mac Studio, This partition cannot be assigned again now")
        #expect(PartitionPanel.accessibilityText(shown, language: "de").hasPrefix("unit-services, Fehlgeschlagen"))
        let refused = try #require(row(try PartitionReplay.run("refused"), "unit-a"))
        #expect(PartitionPanel.accessibilityText(refused) == "unit-a, Refused, nothing assigned, This repository is not enabled for partition dispatch")
        // S-39: the stage colours are palette roles; the green, blue and orange they replace stay three apart.
        #expect(PartitionPanel.role("executed") == .text && PartitionPanel.role("running") == .secondaryText && PartitionPanel.role("failed") == .attention)
        var many = failed
        many.rows = (0..<9).map { index in
            PartitionRow(partition: "p\(index)", location: "local", host: "", candidate: "c", plan: "p", configuration: "d", manifestDigest: "abc",
                generation: 1, earlierGenerations: [], stage: "assigned", phase: "assigned", admission: nil, admissionOrder: nil, admissionPosition: nil,
                transferSent: nil, transferTotal: nil, holdsStudioSimulator: false, cleanup: "unconfirmed", passed: nil, failed: nil, skipped: nil,
                evidence: nil, notice: nil)
        }
        #expect(try NativeCapture.png(CardContent.partition(many)).count > 10_000)
        let wrapped = CardContent.partition(failed)
        #expect(wrapped.partition == failed && wrapped.jobCount == nil && wrapped.statusKey == "Unknown" && wrapped.transfer == nil)
    }

    // MARK: What a Worker is doing now, for the board (S-124)
    /// The rig with a journal, so a read that wrote would show.
    private func journaled() throws -> (PartitionDispatcher, SteppedMonotonicClock, RecordingEndpoint, AttemptJournal) {
        let clock = SteppedMonotonicClock(), endpoint = RecordingEndpoint(), journal = AttemptJournal(store: MemoryJournalStore())
        let dispatcher = try PartitionDispatcher(run: F.run, enrollment: RepositoryEnrollment(key: "fixture-repository", enabled: true, proven: true),
                                                 clock: clock, endpoint: endpoint, journal: journal)
        dispatcher.contact(F.studio); dispatcher.contact(F.worker)
        return (dispatcher, clock, endpoint, journal)
    }
    @Test func aRemoteAssignmentReadsItsObservedPhaseAndItsAgeFromCoresAssignmentAndTheReadWritesNothing() throws {
        let (dispatcher, clock, endpoint, journal) = try journaled()
        let selection = F.selection()
        let localPlan = F.planned(selection.carved[0].partition), remotePlan = F.planned(selection.residual!.partition)
        let local = try dispatcher.dispatch(localPlan, to: F.local()).get().assignment
        clock.set(seconds: 5)
        let remote = try dispatcher.dispatch(remotePlan, to: F.remote(remotePlan)).get().assignment
        func observe(_ event: PartitionEvent) throws { try dispatcher.observe(event, attempt: remote.identity, from: F.workerOwner).get() }
        func read() throws -> (phase: WorkerAssignment.Phase, age: UInt64?) {
            // Each read leaves the journal, the endpoint and Core's attempts exactly as they were.
            let entries = try journal.read().get().entries.count, sent = endpoint.events
            let found = try #require(dispatcher.activity(of: remote))
            #expect(try journal.read().get().entries.count == entries && endpoint.events == sent)
            return (found.phase, found.ageNanoseconds)
        }
        clock.set(seconds: 9)
        #expect(try read() == (.waitingAdmission, 4_000_000_000))
        try observe(.transfer(sent: 6, total: 6))
        try observe(.admission(PartitionAdmission(state: .waiting, ticket: UUID(), order: 3, position: 1)))
        #expect(try read().phase == .waitingAdmission)
        try observe(.admission(PartitionAdmission(state: .admitted, ticket: UUID(), order: 3, position: nil)))
        clock.set(seconds: 17)
        #expect(try read() == (.granted, 12_000_000_000))
        try observe(.started)
        #expect(try read().phase == .returningEvidence)
        // The Studio's own share is not a Worker's: it is never read as one.
        #expect(dispatcher.activity(of: local) == nil)
        // Another owner asking about the same attempt gets nothing.
        #expect(dispatcher.activity(of: AttemptAssignment(identity: remote.identity, owner: F.studioOwner)) == nil)
        // A collected result is a completion with no age, and a late copy of it changes nothing.
        _ = try dispatcher.collect(F.receipt(remote.identity, remotePlan, owner: F.workerOwner)).get()
        #expect(try read() == (.completed, nil))
        #expect({ if case .failure(.alreadyFinished) = dispatcher.collect(F.receipt(remote.identity, remotePlan, owner: F.workerOwner)) { true } else { false } }())
        #expect(try read() == (.completed, nil))
    }
    @Test func anExpiredSupersededDisconnectedOrRefusedAttemptIsNoWorkerAssignment() throws {
        let (dispatcher, clock, endpoint, journal) = try journaled()
        let remotePlan = F.planned(F.selection().residual!.partition)
        let first = try dispatcher.dispatch(remotePlan, to: F.remote(remotePlan)).get().assignment
        try dispatcher.observe(.transfer(sent: 6, total: 6), attempt: first.identity, from: F.workerOwner).get()
        try dispatcher.observe(.admission(PartitionAdmission(state: .admitted, ticket: UUID(), order: 1, position: nil)), attempt: first.identity, from: F.workerOwner).get()
        try dispatcher.observe(.started, attempt: first.identity, from: F.workerOwner).get()
        #expect(dispatcher.activity(of: first)?.phase == .returningEvidence)
        // Never renewed past its authorization: not work, even before anything ticks Core to end it, and the read writes nothing.
        clock.set(seconds: 100)
        let entries = try journal.read().get().entries.count
        #expect(dispatcher.activity(of: first) == nil)
        #expect(try journal.read().get().entries.count == entries && dispatcher.content().rows.first?.stage == "expired")
        // A late result from the expired attempt is refused and revives nothing.
        #expect({ if case .failure = dispatcher.collect(F.receipt(first.identity, remotePlan, owner: F.workerOwner)) { true } else { false } }())
        #expect(dispatcher.activity(of: first) == nil)
        // A new generation supersedes it: only the new one is the Worker's assignment.
        dispatcher.contact(F.worker)
        try dispatcher.observe(.cleanup(confirmed: true), attempt: first.identity, from: F.workerOwner).get()
        let second = try dispatcher.dispatch(remotePlan, to: F.remote(remotePlan)).get().assignment
        #expect(second.identity.generation == 2 && dispatcher.activity(of: first) == nil && dispatcher.activity(of: second)?.phase == .waitingAdmission)
        #expect(dispatcher.activity(of: second)?.ageNanoseconds == 0)
        // The link is lost: Core ends it disconnected, and it is no assignment.
        dispatcher.lost(F.worker)
        #expect(dispatcher.activity(of: second) == nil)
        // A refused reservation ended a third attempt as never started: no assignment either.
        let (other, _, _, _) = try journaled()
        let refused = try other.dispatch(remotePlan, to: F.remote(remotePlan)).get().assignment
        try other.observe(.transfer(sent: 6, total: 6), attempt: refused.identity, from: F.workerOwner).get()
        try other.observe(.admission(PartitionAdmission(state: .refused, ticket: nil, order: nil, position: nil)), attempt: refused.identity, from: F.workerOwner).get()
        #expect(other.activity(of: refused) == nil)
        _ = endpoint
    }
}
private let attemptRejections: [AttemptRejection] = [
    .invalidPolicy, .clockRegressed, .admissionStopped, .wrongController, .invalidAssignment, .duplicateAssignment, .generationNotIncreasing,
    .retryNotAllowed, .workerUnavailable, .workerQuarantined, .workerBusy, .unknownAttempt, .staleAttempt, .notActive, .notRunning, .alreadyRunning,
    .cleanupWhileActive, .wrongCleanupOwner, .cleanupAlreadyConfirmed, .invalidControllerChange,
]
extension ArtifactRejection {
    /// Every Core rejection, listed here so a new case that lacks a family fails this test's exhaustive switch in the sender.
    static let allCasesForTest: [ArtifactRejection] = [
        .invalidDigest, .unsupportedManifestVersion, .invalidManifest, .manifestDigestMismatch, .candidateMismatch, .planMismatch,
        .configurationMismatch, .partitionMismatch, .unsafePath, .duplicateEntry, .invalidEntry, .undeclaredPath, .escapingLink, .linkCycle,
        .linkAncestor, .missingEntry, .unverifiedEntry, .entryDigestMismatch, .entryMetadataMismatch, .unexpectedEntry, .environmentMismatch,
        .architectureMismatch, .xcodeMismatch, .runtimeMismatch, .modelMismatch, .verifierMismatch, .protocolMismatch, .workKindNotAllowed,
        .noSimulatorCapacity, .remotePointerUI, .remotePhysicalDevice, .relocationUnverified, .simulatorUIUnverified,
        .pathSensitivityUnverified, .hardwareUnverified, .proofDigestMismatch,
    ]
}
