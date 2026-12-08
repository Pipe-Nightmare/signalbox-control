import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// MARK: - Helpers
private let hexA = String(repeating: "a", count: 64)
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let generation = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!
private let environment = ArtifactEnvironment(sdk: "iphonesimulator", architecture: "arm64", xcodeVersion: "27.2", xcodeBuild: "18C99",
    runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifier: "iPhone-17", verifierVersion: "fixture-verifier")
private let required = ReadinessRequirements(identifier: UUID(uuidString: "44444444-4444-4444-4444-444444444444")!,
    environment: environment, workKind: .simulatorUnit, minimumStorageBytes: 50)
private func peer(_ n: Int = 1) -> PresentedWorker {
    PresentedWorker(machine: MachineIdentity(installationID: UUID(uuidString: String(format: "10000%03d-0000-0000-0000-000000000001", n))!),
                    instanceID: UUID(uuidString: String(format: "20000%03d-0000-0000-0000-000000000001", n))!,
                    fingerprint: try! PublicKeyFingerprint(sha256: hexA))
}
private func capabilities(xcodeBuild: String = "18C99", storage: UInt64 = 1_000, kinds: [WorkKind] = [.simulatorUnit],
                          runtime: String = "iOS-27-2", pools: [ResourceCapacity] = [ResourceCapacity(poolKind: "simulator", count: 1)]) -> WorkerCapabilities {
    WorkerCapabilities(architecture: "arm64", operatingSystemVersion: "27.2", operatingSystemBuild: "24C101", xcodeVersion: "27.2",
        xcodeBuild: xcodeBuild, simulators: [SimulatorCapability(runtimeIdentifier: runtime, runtimeBuild: "24C101", modelIdentifiers: ["iPhone-17"])],
        verifierVersion: "fixture-verifier", protocolVersion: ProtocolVersion(major: 1, minor: 1), availableStorageBytes: storage,
        capacities: pools, allowedWorkKinds: kinds)
}
/// A healthy, ready report unless a field is overridden. Nil arguments mean "unknown", as in core.
private func report(requirements: ReadinessRequirements? = required, capabilities: WorkerCapabilities? = capabilities(),
                    inventory: Bool? = true, power: Bool? = true, pressure: Bool? = true, awake: Bool? = true, user: Bool? = true,
                    battery: Bool = false, lease: LeasePresentation = .available, advice: ReadinessAdvice = .ready,
                    blockers: [ReadinessBlocker] = []) -> ReadinessReport {
    ReadinessReport(requirements: requirements, capabilities: capabilities, runtimeInventoryComplete: inventory, externalPower: power,
                    pressureNormal: pressure, awake: awake, executionUserAvailable: user, batteryAllowed: battery,
                    lease: lease, advice: advice, blockers: blockers)
}
private func frame(_ report: ReadinessReport, for worker: PresentedWorker = peer(), sequence: UInt64 = 1, request: Int = 1,
                   generation: UUID = generation, source: MachineIdentity? = nil) -> ControlFrame {
    let identity = SourceIdentity(machine: source ?? worker.machine, localSourceID: "worker-readiness")
    let event = SnapshotEvent(source: identity, generation: generation, sequence: sequence, receivedAtNanoseconds: 0, kind: .full)
    return ControlFrame(version: ProtocolVersion(major: 1, minor: 1), requestID: UUID(uuidString: String(format: "30000000-0000-0000-0000-%012d", request))!,
                        operation: .readinessSnapshot(ReadinessSnapshot(event: event, report: report)))
}
private func newRegistry(requirements: ReadinessRequirements? = required, clock: SteppedMonotonicClock = SteppedMonotonicClock()) -> WorkerRegistry {
    WorkerRegistry(clock: clock, requirements: requirements)
}
/// Sends one report from one Worker and returns that Worker's card.
private func card(_ report: ReadinessReport, requirements: ReadinessRequirements? = required) -> WorkerCardRow {
    let registry = newRegistry(requirements: requirements)
    #expect(registry.receive(frame(report), from: peer()) == .recorded)
    return registry.content().workers[0]
}
private func temp(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("worker-\(UUID().uuidString)-\(name)")
}
private let fixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Fixtures/readiness-replay.json")

@Suite(.serialized) @MainActor struct WorkerReadinessTests {
    // MARK: Setup blockers
    @Test func aHealthyAdvisedWorkerWithMatchingRequirementsIsReady() {
        let row = card(report())
        #expect(row.state == "ready" && row.acceptsNewWork && row.blockers.isEmpty)
        #expect(row.power == "external" && row.places == [.init(pool: "simulator", count: 1)])
    }
    @Test func eachSuppliedMismatchShowsItsOwnConcreteBlocker() {
        let supplied: [ReadinessBlocker] = [.environmentMismatch, .externalPowerRequired, .pressure, .storageLow,
                                            .runtimeInventoryIncomplete, .toolsUnavailable, .storageUnavailable]
        for blocker in supplied {
            let row = card(report(advice: .blocked, blockers: [blocker]))
            #expect(row.state == "setupBlocked" && !row.acceptsNewWork, Comment(rawValue: blocker.rawValue))
            #expect(row.blockers == [blocker.rawValue], Comment(rawValue: blocker.rawValue))
        }
    }
    @Test func aReadyAdviceCannotOverrideObservationsThatContradictIt() {
        let cases: [(ReadinessReport, ReadinessBlocker)] = [
            (report(power: false), .externalPowerRequired), (report(power: nil), .powerUnknown),
            (report(pressure: false), .pressure), (report(pressure: nil), .pressureUnknown),
            (report(awake: false), .sleeping), (report(awake: nil), .presenceUnknown),
            (report(user: false), .executionUserUnavailable), (report(inventory: false), .runtimeInventoryIncomplete),
            (report(inventory: nil), .runtimeInventoryIncomplete), (report(capabilities: nil), .capabilitiesUnavailable),
            (report(capabilities: capabilities(storage: 49)), .storageLow),
            (report(capabilities: capabilities(xcodeBuild: "18C100")), .environmentMismatch),
            (report(capabilities: capabilities(kinds: [.simulatorUI])), .environmentMismatch),
            (report(capabilities: capabilities(runtime: "iOS-26-0")), .environmentMismatch)]
        for (index, (input, blocker)) in cases.enumerated() {
            let row = card(input)
            #expect(row.state == "setupBlocked" && row.blockers.contains(blocker.rawValue), Comment(rawValue: "case \(index) \(blocker)"))
        }
    }
    @Test func batteryIsAcceptedOnlyWhenTheWorkerAllowsIt() {
        #expect(card(report(power: false, battery: true)).state == "ready")
        #expect(card(report(power: nil, battery: true)).state == "ready")
        #expect(card(report(power: false, battery: true)).power == "battery")
    }
    @Test func reportedAndDerivedBlockersAreListedOnceInReportedOrderFirst() {
        let row = card(report(power: false, advice: .blocked, blockers: [.environmentMismatch, .externalPowerRequired]))
        #expect(row.blockers == ["environmentMismatch", "externalPowerRequired"])
        #expect(card(report(power: false, advice: .blocked, blockers: [.environmentMismatch])).blockers == ["environmentMismatch", "externalPowerRequired"])
    }
    @Test func aBlockedAdviceWithNoReasonSaysSoInsteadOfInventingOne() {
        let row = card(report(advice: .blocked))
        #expect(row.state == "setupBlocked" && row.blockers.isEmpty)
        #expect(WorkerCard(row: row, language: "en").reasons == ["worker.reason.none"])
    }
    // MARK: Paused, draining, busy
    @Test func pausedAndDrainingStayVisibleButTakeNoNewWork() {
        for (blocker, state) in [(ReadinessBlocker.paused, "paused"), (.draining, "draining")] {
            let row = card(report(advice: .blocked, blockers: [blocker]))
            #expect(row.state == state && !row.acceptsNewWork && row.blockers == [blocker.rawValue])
            #expect(row.places == [.init(pool: "simulator", count: 1)] && row.ageSeconds == 0)
        }
    }
    @Test func pausedOutranksDrainingAndBothOutrankSetupAndBusy() {
        #expect(card(report(advice: .blocked, blockers: [.draining, .paused])).state == "paused")
        #expect(card(report(power: false, advice: .blocked, blockers: [.draining, .capacityOccupied])).state == "draining")
        #expect(card(report(power: false, advice: .blocked, blockers: [.paused])).state == "paused")
    }
    @Test func busyKeepsItsAdmissionReason() {
        let row = card(report(lease: .occupied, advice: .blocked, blockers: [.capacityOccupied]))
        #expect(row.state == "busy" && !row.acceptsNewWork)
        #expect(row.blockers == ["capacityOccupied"] && row.lease == "occupied")
        let unavailable = card(report(lease: .conflicting, advice: .blocked, blockers: [.leaseUnavailable]))
        #expect(unavailable.state == "busy" && unavailable.lease == "conflicting")
        #expect(WorkerCard(row: unavailable, language: "en").reasons == ["readiness.blocker.leaseUnavailable", "readiness.lease.conflicting"])
    }
    @Test func aSetupProblemOutranksBusyBecauseBusyEndsAndSetupDoesNot() {
        // The state is setup; every reason the Worker gave stays listed, in its order (S-22).
        let row = card(report(advice: .blocked, blockers: [.capacityOccupied, .storageLow]))
        #expect(row.state == "setupBlocked" && row.blockers == ["capacityOccupied", "storageLow"])
        #expect(card(report(power: false, advice: .blocked, blockers: [.leaseUnavailable])).blockers == ["leaseUnavailable", "externalPowerRequired"])
    }
    // MARK: Ready is never inferred
    @Test func contactAloneIsNotReadiness() {
        let registry = newRegistry()
        let worker = peer()
        #expect(registry.receive(ControlFrame(requestID: UUID(), operation: .heartbeat(sequence: 1)), from: worker) == .contactOnly)
        var row = registry.content().workers[0]
        #expect(row.state == "unknown" && !row.acceptsNewWork && row.ageSeconds == nil && row.places.isEmpty && row.power == "unknown")
        #expect(WorkerCard(row: row, language: "en").reasons == ["readiness.noreport"])
        #expect(registry.receive(ControlFrame(requestID: UUID(), operation: .capabilities(capabilities())), from: worker) == .contactOnly)
        row = registry.content().workers[0]
        #expect(row.state == "unknown")
        // A later heartbeat never disturbs a retained report.
        #expect(registry.receive(frame(report()), from: worker) == .recorded)
        #expect(registry.receive(ControlFrame(requestID: UUID(), operation: .heartbeat(sequence: 2)), from: worker) == .contactOnly)
        #expect(registry.content().workers[0].state == "ready")
    }
    @Test func withoutStudioRequirementsNothingIsReady() {
        let row = card(report(), requirements: nil)
        #expect(row.state == "setupBlocked" && row.blockers == ["requirementsUnknown"])
        #expect(card(report(requirements: nil)).blockers == ["requirementsUnknown"])
    }
    @Test func aReportAboutOtherWorkIsNotReadyForThisWork() {
        let other = ReadinessRequirements(identifier: UUID(), environment: environment, workKind: .simulatorUnit, minimumStorageBytes: 50)
        let row = card(report(requirements: other))
        #expect(row.state == "setupBlocked" && row.requirementsMismatched && row.blockers.isEmpty)
        #expect(WorkerCard(row: row, language: "en").reasons == ["readiness.requirements.mismatched"])
    }
    @Test func unknownAdviceAndUnknownLeaseNeverBecomeReady() {
        let unknownAdvice = card(report(advice: .unknown))
        #expect(unknownAdvice.state == "unknown" && !unknownAdvice.acceptsNewWork)
        let leaseUnknown = card(report(lease: .unknown))
        #expect(leaseUnknown.state == "unknown")
        #expect(WorkerCard(row: leaseUnknown, language: "en").reasons == ["readiness.lease.unknown"])
        #expect(card(report(lease: .occupied)).state == "unknown")
    }
    // MARK: Stale, with an injected clock
    @Test func staleLabelsComeFromTheInjectedClockAndKeepTheLastKnownState() {
        let clock = SteppedMonotonicClock()
        let registry = newRegistry(clock: clock)
        clock.set(seconds: 10)
        #expect(registry.receive(frame(report(advice: .blocked, blockers: [.paused])), from: peer()) == .recorded)
        // Thirty seconds old is stale; a minute old is unavailable (S-22). Either keeps what was last known.
        for (seconds, state, age) in [(10.0, "paused", 0), (39.9, "paused", 29), (40.0, "stale", 30), (69.0, "stale", 59), (70.0, "unavailable", 60),
                                      (200.0, "unavailable", 190)] {
            clock.set(seconds: seconds)
            let row = registry.content().workers[0]
            #expect(row.state == state && row.ageSeconds == age, Comment(rawValue: "\(seconds)"))
            #expect(row.acceptsNewWork == false)
            if state != "paused" { #expect(row.lastKnownState == "paused" && row.blockers == ["paused"]) } else { #expect(row.lastKnownState == nil) }
        }
        // A fresh full snapshot heals it.
        clock.set(seconds: 201)
        #expect(registry.receive(frame(report(), sequence: 2, request: 2), from: peer()) == .recorded)
        #expect(registry.content().workers[0].state == "ready")
    }
    @Test func aStaleReadyWorkerIsNotReady() {
        let clock = SteppedMonotonicClock()
        let registry = newRegistry(clock: clock)
        #expect(registry.receive(frame(report()), from: peer()) == .recorded)
        clock.set(seconds: 31)
        let row = registry.content().workers[0]
        #expect(row.state == "stale" && !row.acceptsNewWork && row.lastKnownState == "ready")
    }
    @Test func aClockBehindTheReceiptIsUnknownNotReady() {
        let clock = SteppedMonotonicClock()
        clock.set(seconds: 100)
        let registry = newRegistry(clock: clock)
        #expect(registry.receive(frame(report()), from: peer()) == .recorded)
        clock.set(seconds: 50)
        #expect(registry.content().workers[0].state == "unknown")
    }
    // MARK: Capacity
    @Test func aWorkersOneSlotIsReportedBesideStudioPlacesNeverAddedToThem() throws {
        let registry = newRegistry()
        for n in 1...3 { #expect(registry.receive(frame(report(), for: peer(n), request: n), from: peer(n)) == .recorded) }
        let content = registry.content(studioPlaces: 4)
        #expect(content.capacity.studioPlaces == 4 && content.capacity.workerPlaces == 3 && content.capacity.compilationPlaces == 0)
        #expect(registry.content().capacity.studioPlaces == nil)
        // Only simulator places are counted, and a Worker claiming a large compile pool adds no compilation capacity.
        let greedy = report(capabilities: capabilities(pools: [ResourceCapacity(poolKind: "simulator", count: 1), ResourceCapacity(poolKind: "compile", count: 8)]))
        let other = newRegistry()
        #expect(other.receive(frame(greedy), from: peer()) == .recorded)
        let grouped = other.content(studioPlaces: 2)
        #expect(grouped.capacity.workerPlaces == 1 && grouped.capacity.compilationPlaces == 0 && grouped.capacity.studioPlaces == 2)
        #expect(grouped.workers[0].places == [WorkerCardRow.Place(pool: "compile", count: 8), WorkerCardRow.Place(pool: "simulator", count: 1)])
        let decoded = try JSONDecoder.pairing.decode(WorkerContent.self, from: content.json())
        #expect(decoded == content)
        #expect(String(decoding: try content.json(), as: UTF8.self).contains("\"compilationPlaces\" : 0"))
    }
    // MARK: Trust and ingestion
    @Test func onlyPairedUnrevokedWorkersReachTheRegistry() throws {
        let clock = SteppedClock(start)
        let endpoint = PairingEndpoint(store: MemoryPairingStore(), clock: clock)
        let registry = newRegistry()
        let stranger = peer(1), member = peer(2)
        _ = try endpoint.enroll(member, code: "0A1B2C3D").get(); _ = try endpoint.approve(member.machine, code: "0A1B2C3D").get()
        #expect(endpoint.establish(stranger) == .unpaired)
        let bytes = try ControlFrameCodec.encode(frame(report(), for: stranger))
        #expect(registry.ingest(bytes, from: stranger, through: endpoint) == .failure(.unpaired))
        #expect(endpoint.establish(member) == nil)
        let good = try ControlFrameCodec.encode(frame(report(), for: member, request: 2))
        #expect(registry.ingest(good, from: member, through: endpoint) == .success(.recorded))
        #expect(registry.content().workers.map(\.host) == ["10000002"])
        _ = try endpoint.revoke(member.machine).get()
        let later = try ControlFrameCodec.encode(frame(report(), for: member, sequence: 2, request: 3))
        #expect(registry.ingest(later, from: member, through: endpoint) == .failure(.revoked))
        #expect(registry.content().workers[0].state == "ready")
    }
    /// B-03. More reports than the endpoint remembers request IDs for: every one is still taken and the card is
    /// the latest. A report old enough to have left that memory is let through by the endpoint and refused by
    /// Core's order, so it changes no card; a recent one is refused by the endpoint itself.
    @Test func aWorkerReportingPastTheReplayMemoryKeepsACurrentCardAndAnOldReportChangesNothing() throws {
        let mono = SteppedMonotonicClock()
        let endpoint = PairingEndpoint(store: MemoryPairingStore(), clock: SteppedClock(start))
        let registry = newRegistry(clock: mono)
        let member = peer()
        _ = try endpoint.enroll(member, code: "0A1B2C3D").get(); _ = try endpoint.approve(member.machine, code: "0A1B2C3D").get()
        #expect(endpoint.establish(member) == nil)
        let first = try ControlFrameCodec.encode(frame(report(advice: .blocked, blockers: [.paused]), sequence: 1, request: 1))
        #expect(registry.ingest(first, from: member, through: endpoint) == .success(.recorded))
        let reports = PairingPolicy.standard.rememberedRequests + 64
        var refused: [String] = [], last = first
        for n in 2...reports where refused.isEmpty {
            mono.set(seconds: Double(n) * 10)
            last = try ControlFrameCodec.encode(frame(report(), sequence: UInt64(n), request: n))
            let outcome = registry.ingest(last, from: member, through: endpoint)
            if outcome != .success(.recorded) { refused.append("report \(n): \(outcome)") }
        }
        #expect(refused == [])
        var row = registry.content().workers[0]
        #expect(row.state == "ready" && row.ageSeconds == 0 && row.lastKnownState == nil)
        #expect(registry.ingest(first, from: member, through: endpoint) == .success(.rejected(.eventRejected)))
        #expect(registry.ingest(last, from: member, through: endpoint) == .failure(.replayed))
        row = registry.content().workers[0]
        #expect(row.state == "ready" && row.ageSeconds == 0 && row.blockers.isEmpty)
    }
    @Test func aSnapshotNamingAnotherMachineIsRejectedAndRecordsNothing() {
        let registry = newRegistry()
        #expect(registry.receive(frame(report(), source: peer(2).machine), from: peer(1)) == .rejected(.sourceMismatch))
        #expect(registry.content().workers.isEmpty)
    }
    @Test func rejectedEventsKeepWhatWasKnown() {
        let clock = SteppedMonotonicClock()
        let registry = newRegistry(clock: clock)
        #expect(registry.receive(frame(report(), sequence: 5), from: peer()) == .recorded)
        // Replayed and older sequences, an unsolicited reply and a changed source name are all refused.
        #expect(registry.receive(frame(report(advice: .blocked, blockers: [.paused]), sequence: 5, request: 2), from: peer()) == .rejected(.eventRejected))
        #expect(registry.receive(frame(report(advice: .blocked, blockers: [.paused]), sequence: 4, request: 3), from: peer()) == .rejected(.eventRejected))
        let identity = SourceIdentity(machine: peer().machine, localSourceID: "another-source")
        let renamed = ReadinessSnapshot(event: SnapshotEvent(source: identity, generation: generation, sequence: 6, receivedAtNanoseconds: 0, kind: .full),
                                        report: report(advice: .blocked, blockers: [.paused]))
        #expect(registry.receive(ControlFrame(version: ProtocolVersion(major: 1, minor: 1), requestID: UUID(), operation: .readinessSnapshot(renamed)),
                                 from: peer()) == .rejected(.eventRejected))
        #expect(registry.content().workers[0].state == "ready")
        // A first snapshot that is refused still shows the Worker as contacted but unknown.
        let fresh = newRegistry()
        let reply = ReadinessSnapshot(event: SnapshotEvent(source: SourceIdentity(machine: peer().machine, localSourceID: "worker-readiness"),
                                      generation: generation, sequence: 1, receivedAtNanoseconds: 0, kind: .full), report: report(), inReplyTo: UUID())
        #expect(fresh.receive(ControlFrame(version: ProtocolVersion(major: 1, minor: 1), requestID: UUID(), operation: .readinessSnapshot(reply)),
                              from: peer()) == .rejected(.eventRejected))
        #expect(fresh.content().workers.map(\.state) == ["unknown"])
    }
    @Test func operationsThatAreNotReadinessInputsAreIgnored() {
        let registry = newRegistry()
        #expect(registry.receive(ControlFrame(requestID: UUID(), operation: .pause), from: peer()) == .ignored)
        #expect(registry.content().workers.isEmpty)
    }
    @Test func theRegistryIsBoundedByWorkerCount() {
        let registry = newRegistry()
        for n in 1...WorkerRegistry.workerLimit {
            #expect(registry.receive(frame(report(), for: peer(n), request: n), from: peer(n)) == .recorded)
        }
        #expect(registry.receive(frame(report(), for: peer(900), request: 900), from: peer(900)) == .rejected(.registryFull))
        #expect(registry.receive(ControlFrame(requestID: UUID(), operation: .heartbeat(sequence: 1)), from: peer(900)) == .rejected(.registryFull))
        #expect(registry.content().workers.count == WorkerRegistry.workerLimit)
        // Known Workers still update when the registry is full.
        #expect(registry.receive(frame(report(), for: peer(1), sequence: 2, request: 1000), from: peer(1)) == .recorded)
    }
    @Test func cardsAreSortedByHostAndDeterministic() {
        let registry = newRegistry()
        for n in [3, 1, 2] { _ = registry.receive(frame(report(), for: peer(n), request: n), from: peer(n)) }
        #expect(registry.content().workers.map(\.host) == ["10000001", "10000002", "10000003"])
        #expect(registry.content() == registry.content())
    }
    // MARK: Replay fixture
    @Test func theFixtureReplaysEveryEligibilityIntoItsOwnCard() throws {
        let content = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        let states = Dictionary(uniqueKeysWithValues: content.workers.map { ($0.host, $0) })
        #expect(states["10000011"]?.state == "ready" && states["10000011"]?.acceptsNewWork == true)
        #expect(states["10000012"]?.state == "busy" && states["10000012"]?.lease == "occupied")
        #expect(states["10000013"]?.state == "paused" && states["10000014"]?.state == "draining")
        #expect(states["10000015"]?.state == "stale" && states["10000015"]?.lastKnownState == "ready" && states["10000015"]?.ageSeconds == 45)
        #expect(states["10000016"]?.state == "setupBlocked" && states["10000016"]?.blockers == ["environmentMismatch", "externalPowerRequired"])
        #expect(states["10000016"]?.power == "battery")
        #expect(content.capacity.workerPlaces == 6 && content.capacity.studioPlaces == nil && content.capacity.compilationPlaces == 0)
        #expect(try ReadinessReplay.run(ReadinessReplay.load(fixtureURL)) == content)
    }
    private func scenario(_ steps: [ReadinessScenario.Step], workers: Int = 1, end: Double = 5, version: Int = 1) -> ReadinessScenario {
        let template = ReadinessScenario.Requirements(sdk: "iphonesimulator", architecture: "arm64", xcodeVersion: "27.2", xcodeBuild: "18C99",
            runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifier: "iPhone-17", verifierVersion: "fixture-verifier",
            workKind: .simulatorUnit, minimumStorageBytes: 50)
        let list = (1...max(workers, 1)).map { n in
            ReadinessScenario.Worker(name: "w\(n)", installation: peer(n).machine.installationID, instance: peer(n).instanceID, fingerprint: hexA)
        }
        return ReadinessScenario(version: version, requirements: template, studioPlaces: nil, workers: list, steps: steps, endSeconds: end)
    }
    private func ready(_ worker: String = "w1", at: Double = 0, spoof: UUID? = nil) -> ReadinessScenario.Step {
        ReadinessScenario.Step(worker: worker, atSeconds: at, readiness: ReadinessScenario.Report(power: "external", pressure: "normal",
            awake: true, executionUser: true, inventoryComplete: true, storageBytes: 1_000, lease: "available", advice: "ready",
            requirements: "match", simulatorPlaces: 1), heartbeat: nil, spoofMachine: spoof)
    }
    @Test func replayRefusesBadScenariosAndSkipsFramesItCannotSend() throws {
        #expect(throws: ReadinessReplayError.unsupportedVersion) { try ReadinessReplay.run(scenario([], version: 2)) }
        #expect(throws: ReadinessReplayError.badWorker("ghost")) { try ReadinessReplay.run(scenario([ready("ghost")])) }
        var bad = scenario([])
        bad = ReadinessScenario(version: 1, requirements: bad.requirements, studioPlaces: nil,
                                workers: [ReadinessScenario.Worker(name: "w", installation: UUID(), instance: UUID(), fingerprint: "xyz")], steps: [], endSeconds: 1)
        #expect(throws: ReadinessReplayError.badWorker("w")) { try ReadinessReplay.run(bad) }
        // A step with neither a report nor a heartbeat sends nothing; a spoofed source is refused.
        let idle = ReadinessScenario.Step(worker: "w1", atSeconds: 0, readiness: nil, heartbeat: nil, spoofMachine: nil)
        #expect(try ReadinessReplay.run(scenario([idle])).workers.isEmpty)
        #expect(try ReadinessReplay.run(scenario([ready(spoof: UUID())])).workers.isEmpty)
        let heartbeat = ReadinessScenario.Step(worker: "w1", atSeconds: 0, readiness: nil, heartbeat: true, spoofMachine: nil)
        #expect(try ReadinessReplay.run(scenario([heartbeat])).workers.map(\.state) == ["unknown"])
        // Without Studio requirements no replayed Worker is ready.
        var noRequirements = scenario([ready()])
        noRequirements = ReadinessScenario(version: 1, requirements: nil, studioPlaces: 3, workers: noRequirements.workers, steps: noRequirements.steps, endSeconds: 5)
        let content = try ReadinessReplay.run(noRequirements)
        #expect(content.workers.map(\.blockers) == [["requirementsUnknown"]] && content.capacity.studioPlaces == 3)
        // Requirements that differ from the Studio's show as a mismatch; omitted observations stay unknown.
        var other = ready(); other = ReadinessScenario.Step(worker: "w1", atSeconds: 0, readiness: {
            var r = other.readiness!; r.requirements = "other"; r.power = nil; r.simulatorPlaces = nil; return r }(), heartbeat: nil, spoofMachine: nil)
        let mismatched = try ReadinessReplay.run(scenario([other])).workers[0]
        #expect(mismatched.state == "setupBlocked" && mismatched.requirementsMismatched && mismatched.power == "unknown")
        #expect(mismatched.blockers.contains("capabilitiesUnavailable"))
    }
    @Test func aScenarioFileRoundTripsAndReplaysDeterministically() throws {
        let url = temp("scenario.json")
        defer { try? FileManager.default.removeItem(at: url) }
        let built = scenario([ready(at: 0), ready("w2", at: 10)], workers: 2, end: 20)
        try JSONEncoder().encode(built).write(to: url)
        #expect(try ReadinessReplay.load(url) == built)
        #expect(try ReadinessReplay.run(ReadinessReplay.load(url)) == ReadinessReplay.run(built))
        #expect(throws: (any Error).self) { try ReadinessReplay.load(temp("absent.json")) }
        // Ages are measured from the scenario end at t=20.
        #expect(try ReadinessReplay.run(built).workers.map { $0.ageSeconds } == [20, 10])
    }
    // MARK: Launcher, rendering, catalog
    @Test func theLauncherAcceptsAReadinessReplayOnlyOnItsOwn() throws {
        let options = try PreviewOptions.parse(["--readiness-replay", "/s.json", "--capture", "/o.json", "--capture-format", "inspector-json"])
        #expect(options.readinessReplay?.path == "/s.json" && options.captureFormat == .inspectorJSON)
        for args in [["--readiness-replay", "relative.json"], ["--readiness-replay", "/s.json", "--fixture", "active"],
                     ["--readiness-replay", "/s.json", "--service", "live"], ["--readiness-replay", "/s.json", "--observe", "live"],
                     ["--readiness-replay", "/s.json", "--pairing-replay", "/p.json"]] {
            #expect(throws: (any Error).self) { try PreviewOptions.parse(args) }
        }
    }
    @Test func aCaptureWritesTheCardOrTheJSONItIsBuiltFrom() throws {
        let content = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        let png = temp("workers.png"), json = temp("workers.json")
        defer { try? FileManager.default.removeItem(at: png); try? FileManager.default.removeItem(at: json) }
        try NativeCapture.write(PreviewOptions.parse(["--readiness-replay", "/s.json", "--capture", png.path]), workers: content)
        try NativeCapture.write(PreviewOptions.parse(["--readiness-replay", "/s.json", "--capture", json.path,
                                                      "--capture-format", "inspector-json"]), workers: content)
        #expect(try Data(contentsOf: png).count > 10_000)
        #expect(try JSONDecoder.pairing.decode(WorkerContent.self, from: Data(contentsOf: json)) == content)
        try NativeCapture.write(PreviewOptions.parse(["--readiness-replay", "/s.json"]), workers: content)
    }
    @Test func workerCardsRenderInEveryLanguageAndTheCatalogCoversEveryKey() throws {
        let content = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        var keys = ["Worker readiness", "Readiness replay is not gate or landing evidence.", "worker.title", "worker.overview", "worker.empty",
                    "worker.note", "worker.accepts", "worker.refuses", "worker.lastKnown", "worker.reason.none", "worker.places",
                    "readiness.requirements.mismatched", "readiness.noreport", "readiness.lease.occupied", "readiness.lease.unknown",
                    "readiness.lease.conflicting", "worker.power.external", "worker.power.battery", "worker.power.unknown"]
        keys += WorkerEligibility.allCases.map { "worker.state." + $0.rawValue }
        keys += ReadinessBlocker.allCases.map { "readiness.blocker." + $0.rawValue }
        var renders: [Data] = []
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING",
                        Comment(rawValue: language + " " + key))
            }
            let png = try NativeCapture.png(CardContent.workers(content), language: language)
            #expect(png.count > 10_000)
            renders.append(png)
        }
        #expect(Set(renders).count == 5)
        let places = { (n: Int, l: String) in String(format: PreviewStrings.text("worker.places", language: l), locale: Locale(identifier: l), n) }
        #expect(places(1, "en").hasPrefix("1 Worker simulator place,") && places(2, "en").hasPrefix("2 Worker simulator places"))
        #expect(places(1, "fr").contains("place de") && places(2, "fr").contains("places de"))
        #expect(places(1, "ja").contains("1") && places(3, "es").contains("plazas"))
        #expect(PreviewStrings.text("worker.lastKnown", language: "de").contains("%@"))
        // Empty and over-long lists are native states too.
        let empty = WorkerContent(workers: [], capacity: CapacityGrouping(studioPlaces: nil, rows: []))
        #expect(try NativeCapture.png(CardContent.workers(empty)).count > 10_000)
        let many = WorkerContent(workers: (0..<12).map { n in
            WorkerCardRow(host: String(format: "%08d", n), state: "unknown", acceptsNewWork: false, blockers: [], lease: nil,
                          requirementsMismatched: false, lastKnownState: nil, ageSeconds: nil, power: "unknown", places: [])
        }, capacity: CapacityGrouping(studioPlaces: nil, rows: []))
        #expect(try NativeCapture.png(CardContent.workers(many)).count > 10_000)
    }
    @Test func cardReasonsAndAccessibilityNameTheStateTheHostAndEachReason() {
        let stale = WorkerCardRow(host: "10000015", state: "stale", acceptsNewWork: false, blockers: ["paused"], lease: nil,
                                  requirementsMismatched: false, lastKnownState: "paused", ageSeconds: 45, power: "external", places: [])
        let card = WorkerCard(row: stale, language: "en")
        #expect(card.reasons == ["readiness.blocker.paused"])
        #expect(card.accessibilityText == "Stale, 10000015, Paused by its operator")
        #expect(WorkerCard(row: stale, language: "es").accessibilityText.hasPrefix("Desactualizado, 10000015"))
        let wrapped = CardContent.workers(WorkerContent(workers: [stale], capacity: CapacityGrouping(studioPlaces: nil, rows: [stale])))
        #expect(wrapped.workers?.workers == [stale] && wrapped.jobCount == nil && wrapped.statusKey == "Unknown")
    }
}
