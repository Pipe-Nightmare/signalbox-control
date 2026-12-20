import AppKit
import Foundation
import SignalboxCore
import SwiftUI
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
                   generation: UUID = generation, source: MachineIdentity? = nil, reply: UUID? = nil) -> ControlFrame {
    let identity = SourceIdentity(machine: source ?? worker.machine, localSourceID: "worker-readiness")
    let event = SnapshotEvent(source: identity, generation: generation, sequence: sequence, receivedAtNanoseconds: 0, kind: .full)
    return ControlFrame(version: ProtocolVersion(major: 1, minor: 1), requestID: UUID(uuidString: String(format: "30000000-0000-0000-0000-%012d", request))!,
                        operation: .readinessSnapshot(ReadinessSnapshot(event: event, report: report, inReplyTo: reply)))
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

// MARK: - The link and replay panels as the overview draws (S-39)
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
/// The five panels and the link panel, each as its capture draws it: every scenario its launcher option offers.
@MainActor private func panelCards() throws -> [(name: String, card: CardContent)] {
    let fixtures = fixtureURL.deletingLastPathComponent()
    let pairing = try PairingReplay.run(PairingReplay.load(fixtures.appendingPathComponent("pairing-replay.json")))
    let workers = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
    let scratch = temp("transfer").resolvingSymlinksInPath()
    defer { try? FileManager.default.removeItem(at: scratch) }
    var cards: [(String, CardContent)] = [("pairing", .pairing(pairing)), ("readiness", .workers(workers))]
    for name in TransferReplay.scenarios {
        let root = scratch.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        cards.append(("transfer-" + name, .transfer(try TransferReplay.run(name, scratch: root))))
    }
    cards += try PartitionReplay.scenarios.map { ("partition-" + $0, CardContent.partition(try PartitionReplay.run($0))) }
    cards += try RecoveryReplay.scenarios.map { ("recovery-" + $0, CardContent.partition(try RecoveryReplay.run($0))) }
    cards += try gateContents().map { ("gate-" + $0.verdict, CardContent.gate($0)) }
    cards.append(("link", CardContent.linkState(try linkPanel(pairing: pairing, workers: workers), studio: .connecting)))
    return cards
}
/// Gate details as the gate replay exports them, one a verdict: a failure, a complete set, and one that cannot be verified.
private func gateContents() throws -> [GateContent] {
    func gate(_ verdict: String, code: Int, tests: String, state: String, notices: String, receipt: String = "") throws -> GateContent {
        let json = """
        {"label": "replay fixture", "candidate": "0123456789ab", "plan": "Unit", "run": "44444444", "verdict": "\(verdict)",
         "verdictCode": \(code), "testsPassed": "\(tests)", "gatePassed": "notEstablished", "landed": "notEstablished",
         "accepted": "notEstablished", "handoff": "notOffered", "fullGateProof": false, "passStampWritten": false, \(receipt)
         "partitions": [{"partition": "unit-a", "configuration": "Debug", "residual": false, "generation": 1, "state": "\(state)",
                         "received": 1, "read": 1, "executed": 21, "failed": \(state == "failed" ? 1 : 0), "skipped": 0, "rawDigest": "7628e2f32c47"},
                        {"partition": "unit-residual", "configuration": "Debug", "residual": true, "generation": 2, "state": "\(state)",
                         "received": 1, "read": 1, "executed": 9, "failed": 0, "skipped": 1, "rawDigest": null}],
         "notices": [\(notices)]}
        """
        return try JSONDecoder().decode(GateContent.self, from: Data(json.utf8))
    }
    return [try gate("failed", code: 1, tests: "failed", state: "failed",
                     notices: #"{"family": "failure", "source": "authority", "code": "testFailure", "partition": "unit-a"}"#),
            try gate("complete", code: 0, tests: "yes", state: "complete", notices: "",
                     receipt: #""receipt": {"api": "v1", "requestDigest": "aa11", "reportDigest": "bb22", "partitions": 2, "executed": 30, "skipped": 1},"#),
            try gate("unableToVerify", code: 2, tests: "unknown", state: "unableToVerify",
                     notices: #"{"family": "missing", "source": "control", "code": "missing", "partition": "unit-residual"}"#)]
}
/// A link that is listening, with this Mac's identity, the readiness replay's cards and the pairing replay's requests and events.
private func linkPanel(pairing: PairingContent, workers: WorkerContent) throws -> LinkPanelContent {
    let identity = LinkIdentityContent(.ready(LinkIdentity(fingerprint: try PublicKeyFingerprint(sha256: hexA), machine: peer(9).machine,
                                                           instanceID: peer(9).instanceID, startCounter: 1, certificate: Data())))
    return LinkPanelContent(link: LinkSnapshot(state: "listening", port: 52002, startCounter: 1, error: nil, identity: identity,
                                               pairing: pairing, workers: workers))
}
/// The column a panel is drawn in, beside the host, in a wide capture of this size.
private func panelColumn(_ size: CaptureSize) -> Range<Int> {
    let layout = CardLayout(size: size.size), margin = Int(CardLayout.margin)
    return margin + Int(layout.hostColumn + CardLayout.gap)..<size.width - margin
}
/// A colour AppKit gives for an appearance, as a capture in that appearance draws it.
private func system(_ colour: NSColor, _ appearance: CaptureAppearance) throws -> Palette.Value {
    var found: NSColor?
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        found = colour.usingColorSpace(.sRGB)
    }
    let value = try #require(found)
    return Palette.Value(red: Double(value.redComponent), green: Double(value.greenComponent), blue: Double(value.blueComponent))
}
/// The source a scan reads: a view file whole, or the link panel alone out of the card's file.
private func viewSource(_ name: String) throws -> String {
    let file = try String(contentsOf: repository.appendingPathComponent("Apps/Control/" + name), encoding: .utf8)
    guard name == "StudioCard.swift" else { return file }
    let start = try #require(file.range(of: "struct LinkPanel: View {")), end = try #require(file.range(of: "private extension CaptureAppearance {"))
    return String(file[start.lowerBound..<end.lowerBound])
}
/// One view drawn alone, dark, as a capture draws.
@MainActor private func rendered<Content: View>(_ view: Content) throws -> Capture {
    let renderer = ImageRenderer(content: view.fixedSize().environment(\.colorScheme, .dark))
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
    return try Capture(encoded.get())
}
@MainActor private func width<Content: View>(_ view: Content) throws -> Int { try rendered(view).width }

// MARK: - Worker tracks (S-50)
private let languages = ["en", "es", "de", "fr", "ja"]
/// The full pool report, as the service reads it.
private func fullPools() throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(Data(contentsOf: fixtureURL.deletingLastPathComponent().appendingPathComponent("pools-full.json"))),
                        failure: nil, ageSeconds: nil)
}
/// The overview as the service snapshot (S-23) draws it: the full pools, and the link with these Workers where one runs.
@MainActor private func serviceOverview(_ link: LinkSnapshot?) throws -> CardContent {
    CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                   link: link, resources: ResourceReading(resources: try fullPools(), queues: .notObserved))))
        .showing(.overview)
}
/// A Worker in one state, reporting one simulator place, three seconds ago.
private func workerRow(_ host: String = "10000021", state: String, places: [WorkerCardRow.Place] = [WorkerCardRow.Place(pool: "simulator", count: 1)]) -> WorkerCardRow {
    WorkerCardRow(host: host, state: state, acceptsNewWork: state == "ready", blockers: [], lease: nil, requirementsMismatched: false,
                  lastKnownState: nil, ageSeconds: 3, power: "external", places: places)
}
/// One view drawn alone, dark, as a capture's bytes.
@MainActor private func picture<Content: View>(_ view: Content) throws -> Data {
    let renderer = ImageRenderer(content: view.frame(width: 520).fixedSize().environment(\.colorScheme, .dark))
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
    return try encoded.get()
}

@Suite(.serialized) @MainActor struct WorkerReadinessTests {
    @Test func aLinkedWorkerNeedsACurrentAnswerAndEnoughStorageAndPower() throws {
        let registry = newRegistry(), worker = peer()
        let machine = worker.machine
        registry.linked(machine, true)
        #expect(registry.takeContext(for: machine) == nil)
        #expect(registry.receive(frame(report()), from: worker) == .recorded)
        #expect(registry.takeContext(for: machine)?.requirements == required)
        #expect(registry.readiness(of: machine).state != .ready)
        let request = UUID()
        _ = registry.snapshotRequest(to: machine, requestID: request)
        #expect(registry.receive(frame(report(capabilities: capabilities(storage: 49)), sequence: 2, reply: request), from: worker) == .recorded)
        #expect(registry.content().workers.first?.blockers == ["storageLow"])
        #expect(registry.receive(frame(report(power: false), sequence: 3), from: worker) == .recorded)
        #expect(registry.content().workers.first?.blockers == ["externalPowerRequired"])
        #expect(registry.receive(frame(report(), sequence: 4), from: worker) == .recorded)
        #expect(registry.readiness(of: machine).state == .ready)
        registry.linked(machine, false)
        #expect(registry.readiness(of: machine).state != .ready)
        registry.linked(machine, true)
        _ = registry.takeContext(for: machine)
        let next = UUID()
        _ = registry.snapshotRequest(to: machine, requestID: next)
        #expect(registry.receive(frame(report(), sequence: 5, reply: request), from: worker) == .rejected(.eventRejected))
        #expect(registry.receive(ControlFrame(requestID: UUID(), operation: .heartbeat(sequence: 1)), from: worker) == .contactOnly)
        #expect(registry.readiness(of: machine).state != .ready)
        #expect(registry.receive(frame(report(requirements: nil), sequence: 5, reply: next), from: worker) == .rejected(.eventRejected))
        #expect(registry.awaitsSnapshot(from: machine))
        #expect(registry.receive(frame(report(), sequence: 6, reply: next), from: worker) == .recorded)
        #expect(registry.readiness(of: machine).state == .ready)
        registry.setPreparedProduct(nil)
        #expect(registry.readiness(of: machine).state != .ready)
    }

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
                    "readiness.lease.conflicting", "worker.power.external", "worker.power.battery", "worker.power.unknown",
                    "tracks.track", "tracks.block", "tracks.broken", MachineTrack.capacityKey]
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

    // MARK: The link and replay panels match the overview (S-39)
    @Test func eachLinkAndReplayPanelIsOnTheOverviewsSurfaceWithNoBoxAndNoSystemColour() throws {
        let surface = try #require(Palette.surface.value(in: .dark))
        let box = try system(.controlBackgroundColor, .dark)
        let systems = try [("orange", NSColor.systemOrange), ("green", .systemGreen), ("blue", .systemBlue), ("red", .systemRed), ("yellow", .systemYellow)]
            .map { ($0.0, try system($0.1, .dark)) }
        #expect(Capture.steps(box, surface) > 1)
        let cards = try panelCards()
        #expect(cards.count == 2 + TransferReplay.scenarios.count + PartitionReplay.scenarios.count + RecoveryReplay.scenarios.count + 3 + 1)
        let column = panelColumn(.standard)
        for (name, card) in cards {
            let png = try NativeCapture.png(card, appearance: .dark)
            if ["pairing", "readiness", "transfer-progress", "partition-plan", "recovery-restarted", "gate-failed", "link"].contains(name) {
                Attachment.record(Attachment(png, named: "panel-\(name)-dark.png"))
            }
            let capture = try Capture(png), note = Comment(rawValue: name)
            // The card's corners are the near-black surface.
            #expect(try capture.corners().allSatisfy { Capture.steps($0, surface) <= 1 }, note)
            // No row or summary is boxed in the colour the panels' rows used to be filled with.
            #expect(try capture.tiles(box).isEmpty, note)
            // Nothing in the panel's column is drawn in a system colour: every colour there is a role.
            for (colour, value) in systems {
                let matches = try capture.matcher(value)
                let found = (100..<capture.height).reduce(0) { count, y in count + column.filter { matches($0, y) }.count }
                #expect(found == 0, Comment(rawValue: "\(name) \(colour) \(found)"))
            }
        }
        // The tests see what they are for: a box in the old fill, and a system orange, are each found where drawn.
        let boxed = try rendered(Rectangle().fill(Color(nsColor: .controlBackgroundColor)).frame(width: 60, height: 30))
        #expect(try boxed.tiles(box).count == 1)
        let orange = try rendered(Rectangle().fill(Color(nsColor: .systemOrange)).frame(width: 60, height: 30))
        let isOrange = try orange.matcher(try system(.systemOrange, .dark))
        #expect(isOrange(30, 15))
    }
    @Test func rowsArePartedByAHairlineAcrossThePanelColumn() throws {
        let tall = CaptureSize(width: 1100, height: 2400)
        let hairline = try #require(Palette.hairline.value(in: .dark))
        let workers = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        let shown = min(workers.workers.count, WorkersPanel.renderedRowLimit)
        let readiness = try Capture(NativeCapture.png(CardContent.workers(workers), appearance: .dark, size: tall))
        Attachment.record(Attachment(try NativeCapture.png(CardContent.workers(workers), appearance: .dark, size: tall), named: "panel-readiness-tall-dark.png"))
        // One above each Worker's track and one under the last, before the places line: the Studio's track above them, drawn
        // by its head, is a rail and not a hairline (S-50).
        // The header's hairline (S-116) is above the card and parts no Worker.
        let lines = try readiness.lines(hairline, across: panelColumn(tall)).filter { $0 >= Int(BoardHeader.contentTop) }
        #expect(shown >= 2 && lines.count == shown + 1, Comment(rawValue: "\(lines)"))
        #expect(zip(lines, lines.dropFirst()).allSatisfy { $1 - $0 > 20 }, Comment(rawValue: "\(lines)"))
        // Every other panel parts its rows the same way.
        for (name, card) in try panelCards() where name != "readiness" {
            let found = try Capture(NativeCapture.png(card, appearance: .dark, size: tall)).lines(hairline, across: panelColumn(tall))
            #expect(!found.isEmpty, Comment(rawValue: "\(name) \(found)"))
        }
    }
    @Test func eachWorkerStateKeepsADistinctSymbolAndWord() {
        let named = ["ready", "busy", "paused", "draining", "stale", "setupBlocked"]
        let states = WorkerEligibility.allCases.map(\.rawValue)
        #expect(Set(named).isSubset(of: Set(states)))
        #expect(Set(states.map(WorkerCard.symbol)).count == states.count)
        for language in ["en", "es", "de", "fr", "ja"] {
            let words = states.map { PreviewStrings.text("worker.state." + $0, language: language) }
            #expect(Set(words).count == states.count && !words.contains { $0.hasPrefix("worker.state.") }, Comment(rawValue: language))
        }
        // A state with no word of ours is shown as unknown is, and each state's colour is a role: stale its own, the rest by kind.
        #expect(WorkerCard.symbol("a new state") == WorkerCard.symbol("unknown"))
        #expect(WorkerCard.role("ready") == .text && WorkerCard.role("stale") == .stale && WorkerCard.role("setupBlocked") == .attention)
        #expect(WorkerCard.role("paused") == .secondaryText && WorkerCard.role("unknown") == .unconfirmed && WorkerCard.role("unavailable") == .attention)
        #expect(WorkerCard.linkRole("linked") == .text && WorkerCard.linkRole("lost") == .attention)
    }
    @Test func theFourProofStatesInTheGateDetailDifferPairwiseByWordAndSymbol() throws {
        let gate = try #require(gateContents().first)
        let claims = GatePanel.claims(gate).map(\.key)
        #expect(claims == ["gate.claim.tests", "gate.claim.gate", "gate.claim.landed", "gate.claim.accepted"])
        #expect(Set(claims.map(GatePanel.symbol)).count == 4)
        for language in ["en", "es", "de", "fr", "ja"] {
            let words = claims.map { PreviewStrings.text($0, language: language) }
            #expect(Set(words).count == 4 && !words.contains { $0.hasPrefix("gate.claim.") }, Comment(rawValue: language))
        }
        // A state's role says what the state is, and the three kinds of state stay apart.
        #expect(Set(["yes", "failed", "notEstablished"].map(GatePanel.role)).count == 3)
        #expect(GatePanel.role("complete") == GatePanel.role("yes") && GatePanel.role("unknown") == GatePanel.role("notEstablished"))
    }
    @Test func eachStateTakesARoleAndEveryRefusalAsksForAttention() {
        #expect(TransferPanel.role("sent") == .text && TransferPanel.role("refused") == .attention && TransferPanel.role("sending") == .secondaryText)
        #expect(Set(["approved", "pending", "revoked"].map(WorkerPairingRow.role)).count == 3 && WorkerPairingRow.role("lapsed") == .attention)
        #expect(PairingView.eventRole("accepted") == .text && PairingView.eventRole("refused") == .attention)
        #expect(PairingView.eventSymbol("accepted") != PairingView.eventSymbol("refused") && PairingView.commandRole(false) == .attention)
        #expect(LinkIdentityRow.role(ready: true) == .text && LinkIdentityRow.role(ready: false) == .attention)
        for stage in PartitionStage.allCases {
            let expected: Palette = stage == .executed ? .text
                : [.running, .admitted, .transferring, .waitingAdmission, .assigned].contains(stage) ? .secondaryText : .attention
            #expect(PartitionPanel.role(stage.rawValue) == expected, Comment(rawValue: stage.rawValue))
        }
        #expect(Set(["reconciled", "refused", "waiting"].map(PartitionPanel.recoveryRole)).count == 3)
    }
    @Test func thePairingCodeKeepsTheIdentifierStyleAndItsPresentSize() throws {
        // The third title's size, as before, and larger than any other identifier, because a person reads it aloud.
        #expect(WorkerPairingRow.codePointSize() == NSFont.preferredFont(forTextStyle: .title3).pointSize)
        #expect(WorkerPairingRow.codePointSize() > TypeScale.pointSize(.identifier))
        #expect(WorkerPairingRow.codePointSize(.accessibility5) > WorkerPairingRow.codePointSize())
        // Monospace, digits and letters alike.
        for size in [DynamicTypeSize.large, .accessibility5] {
            let font = WorkerPairingRow.codeFont(size)
            #expect(try width(Text(verbatim: "111111").font(font)) == width(Text(verbatim: "888888").font(font)))
            #expect(try width(Text(verbatim: "IIIIII").font(font)) == width(Text(verbatim: "WWWWWW").font(font)))
        }
        #expect(try width(Text(verbatim: "IIIIII").font(.title3)) != width(Text(verbatim: "WWWWWW").font(.title3)))
    }
    @Test func theFiveViewFilesAndTheLinkPanelNameNoInlineColourAndNoFontSize() throws {
        // A word boundary is not used: by Unicode's rules "secondary.opacity" is one word, so `\b` would let it through.
        let inline = try Regex(#"\.(orange|green|blue|accentColor|red|yellow|purple|pink|separator)(?![A-Za-z0-9_])|Color\.(primary|secondary)(?![A-Za-z0-9_])|\.foregroundStyle\(\.(primary|secondary)\)|windowBackgroundColor|controlBackgroundColor|RoundedRectangle\("#)
        let size = try Regex(#"size:\s*[0-9]"#)
        let files = ["PairingView.swift", "WorkerCard.swift", "TransferDetail.swift", "PartitionRows.swift", "GateDetail.swift", "StudioCard.swift"]
        for name in files {
            let source = try viewSource(name), note = Comment(rawValue: name)
            let found = source.matches(of: inline).map { String(source[$0.range]) }
            #expect(found.isEmpty, Comment(rawValue: "\(name) \(found)"))
            #expect(source.firstMatch(of: size) == nil && !source.contains(".caption2") && !source.contains(".font(."), note)
            #expect(source.contains(".typeStyle(") && source.contains("Palette."), note)
        }
        #expect(try viewSource("StudioCard.swift").hasPrefix("struct LinkPanel: View {"))
        // The scan sees what it is for.
        #expect("x.foregroundStyle(.orange)".contains(inline) && "Color.secondary.opacity(0.2)".contains(inline) && !"parts.joined(separator: x)".contains(inline)
                && "Color.red.opacity(0.5)".contains(inline) && !"Palette.secondaryText.color".contains(inline) && !"x.redacted".contains(inline))
        #expect("x.font(.system(size: 14))".firstMatch(of: size) != nil && "minimumScaleFactor(0.6)".firstMatch(of: size) == nil)
    }
    @Test func theConversionAddsNoString() {
        // The symbols and roles are the code's: no language's catalog holds one, and every word the panels say still resolves.
        let symbols = WorkerEligibility.allCases.map { WorkerCard.symbol($0.rawValue) }
            + ["gate.claim.tests", "gate.claim.gate", "gate.claim.landed", "gate.claim.accepted"].map(GatePanel.symbol)
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in symbols {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + key))
            }
        }
    }

    // MARK: Each linked Worker is a track beside the Studio's (S-50)
    @Test func aPairedWorkerYieldsOneTrackWithThePoolsAndCountsItReported() throws {
        let content = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        let tracks = MachineTrack.workers(CardContent.workers(content))
        #expect(tracks.map(\.id) == content.workers.map { MachineTrack.workerPrefix + $0.host }.sorted())
        for track in tracks {
            let row = try #require(content.workers.first { $0.host == track.name() })
            // The Worker's own report, its pools and counts as it sent them, and nothing of the Studio's.
            #expect(track.worker == row && track.capacity == row.places && track.capacity.map(\.count) == [1], Comment(rawValue: track.id))
            #expect(track.blocks.isEmpty && track.allowances.isEmpty && track.branch == nil && !track.broken, Comment(rawValue: track.id))
            #expect(track.label() == row.host + " track" && track.symbol == MachineTrack.workerSymbol)
        }
        // A Worker reporting two pools has one track with a block for each, its counts as reported.
        let registry = newRegistry()
        let two = report(capabilities: capabilities(pools: [ResourceCapacity(poolKind: "simulator", count: 1), ResourceCapacity(poolKind: "compile", count: 8)]))
        #expect(registry.receive(frame(two), from: peer()) == .recorded)
        let track = try #require(MachineTrack.workers(registry.content()).first)
        #expect(MachineTrack.workers(registry.content()).count == 1)
        #expect(track.capacity == [WorkerCardRow.Place(pool: "compile", count: 8), WorkerCardRow.Place(pool: "simulator", count: 1)])
        #expect(track.spoken().hasSuffix("compile block, 8 places it reports, simulator block, 1 place it reports"), Comment(rawValue: track.spoken()))
        // Through the service snapshot: the Studio's track first, then each Worker's beneath it.
        let link = try linkPanel(pairing: PairingContent(records: [], events: [], now: start), workers: content).link
        let overview = try serviceOverview(link)
        let all = MachineTrack.tracks(overview)
        #expect(all.map(\.id) == [MachineTrack.studioID] + tracks.map(\.id))
        #expect(all.first?.worker == nil && all.dropFirst().allSatisfy { $0.worker != nil })
        // The card draws them: the overview with its Workers is a different picture from the one without.
        #expect(try NativeCapture.png(overview, appearance: .dark) != NativeCapture.png(try serviceOverview(nil), appearance: .dark))
    }
    @Test func aWorkersPlacesAreNotFreePlacesAndEnterNeitherTheHeadlineNorAnyStudioMeter() throws {
        let content = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        let link = try linkPanel(pairing: PairingContent(records: [], events: [], now: start), workers: content).link
        let alone = MachineTrack.tracks(try serviceOverview(nil)), linked = MachineTrack.tracks(try serviceOverview(link))
        let studio = try #require(alone.first), withWorkers = try #require(linked.first)
        // The Studio's track is the same with Workers or without: its blocks, places, headline and every meter.
        #expect(withWorkers == studio && withWorkers.drawn == studio.drawn)
        #expect(ResourceRows.headline(withWorkers.drawn) == ResourceRows.headline(studio.drawn))
        #expect(withWorkers.blocks.map { ResourceRowsContent.meter($0.pool) } == studio.blocks.map { ResourceRowsContent.meter($0.pool) })
        #expect(withWorkers.blocks.flatMap(\.places) == studio.blocks.flatMap(\.places))
        // A Worker's track has no place and no tile of the Studio's kind: its blocks are counts it reports, not free places.
        let workers = Array(linked.dropFirst())
        #expect(workers.count == content.workers.count && workers.allSatisfy { $0.blocks.isEmpty && $0.drawn.pools.isEmpty })
        for language in languages {
            let free = PreviewStrings.text("pools.tile.free", language: language)
            for count in [1, 2, 6] {
                let words = MachineTrack.capacity(WorkerCardRow.Place(pool: "simulator", count: count), language: language)
                #expect(!words.localizedCaseInsensitiveContains(free) && words != ResourceText.count("pools.free", count, language: language),
                        Comment(rawValue: "\(language) \(words)"))
            }
        }
        // The Workers' places stay beside the Studio's, never added to them.
        #expect(content.capacity.studioPlaces == nil && content.capacity.workerPlaces == 6)
    }
    @Test func eachReadinessStateKeepsItsSymbolAndWordAtTheHeadOfTheTrack() throws {
        let states = WorkerEligibility.allCases.map(\.rawValue)
        var pictures: [Data] = []
        for state in states {
            let track = MachineTrack.worker(workerRow(state: state))
            for language in languages {
                let word = PreviewStrings.text("worker.state." + state, language: language)
                // The head says the host's track, then the state's word, as the card says it.
                #expect(track.spoken(language: language).hasPrefix(track.label(language: language) + ", " + word), Comment(rawValue: "\(language) \(state)"))
            }
            pictures.append(try picture(MachineTrackView(track: track)))
        }
        // Each state draws its own head: its own symbol beside its own word.
        #expect(Set(states.map(WorkerCard.symbol)).count == states.count && Set(pictures).count == states.count)
        // A Worker whose requirements were never sent reads setup blocked, with this Mac's side of it, and is not available.
        let registry = newRegistry(requirements: nil)
        #expect(registry.receive(frame(report()), from: peer()) == .recorded)
        registry.linked(peer().machine, true)
        let row = try #require(registry.content().workers.first)
        #expect(row.state == "setupBlocked" && !row.acceptsNewWork && row.requirementsSent == false && row.link == "linked")
        let sentence = MachineTrack.worker(row).spoken(), spoken = sentence.components(separatedBy: ", ")
        #expect(spoken.contains("Setup blocked") && !spoken.contains("Ready") && sentence.contains(PreviewStrings.text("worker.requirements.notSent")),
                Comment(rawValue: sentence))
        #expect(spoken.contains(PreviewStrings.text("readiness.blocker.requirementsUnknown")), Comment(rawValue: sentence))
    }
    @Test func aStaleOrUnavailableWorkerKeepsItsLastReportAndAge() throws {
        let content = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        let stale = try #require(MachineTrack.workers(content).first { $0.name() == "10000015" })
        #expect(stale.worker?.state == "stale" && stale.worker?.lastKnownState == "ready" && stale.worker?.ageSeconds == 45)
        #expect(stale.capacity == [WorkerCardRow.Place(pool: "simulator", count: 1)] && stale.lastKnown() == "Last known: Ready")
        #expect(stale.spoken().contains("Last known: Ready, " + PreviewStrings.age(45)), Comment(rawValue: stale.spoken()))
        // A current Worker says nothing of a last report.
        #expect(MachineTrack.workers(content).first { $0.name() == "10000011" }?.lastKnown() == nil)
        // The link drops: a state file left by a link that ended reads every Worker unavailable, and each track keeps its
        // last report, its blocks and its age, ninety seconds older.
        let panel = try linkPanel(pairing: PairingContent(records: [], events: [], now: start), workers: content)
        let export = LinkExport(writtenAt: start, processID: 1, epoch: UUID(), revision: 1, studio: .notObserved, link: panel.link)
        let dropped = MachineTrack.workers(CardContent.linkState(export.presented(at: start.addingTimeInterval(90)), studio: .connecting))
        #expect(dropped.count == content.workers.count)
        for track in dropped {
            let before = try #require(content.workers.first { $0.host == track.name() }), note = Comment(rawValue: track.id)
            #expect(track.worker?.state == "unavailable" && track.worker?.link == "stale" && track.worker?.acceptsNewWork == false, note)
            #expect(track.worker?.lastKnownState == (before.lastKnownState ?? before.state) && track.capacity == before.places, note)
            #expect(track.worker?.ageSeconds == before.ageSeconds.map { $0 + 90 } && track.lastKnown() != nil, note)
            #expect(try !picture(MachineTrackView(track: track)).isEmpty, note)
        }
    }
    @Test func pendingAndRevokedWorkersDrawNoTrackAndTwoWorkersKeepOneStableOrder() throws {
        let endpoint = PairingEndpoint(store: MemoryPairingStore(), clock: SteppedClock(start))
        let registry = newRegistry()
        let pending = peer(1), member = peer(2), revoked = peer(3), other = peer(4)
        for (worker, code) in [(member, "0A1B2C3D"), (revoked, "1B2C3D4E"), (other, "2C3D4E5F")] {
            _ = try endpoint.enroll(worker, code: code).get(); _ = try endpoint.approve(worker.machine, code: code).get()
            #expect(endpoint.establish(worker) == nil)
        }
        _ = try endpoint.enroll(pending, code: "3D4E5F6A").get()
        for (n, worker) in [other, member, revoked].enumerated() {
            #expect(registry.ingest(try ControlFrameCodec.encode(frame(report(), for: worker, request: n + 1)), from: worker, through: endpoint)
                    == .success(.recorded))
        }
        _ = try endpoint.revoke(revoked.machine).get()
        // The listener saw the pending Worker's lanes open: the registry holds a row for it, and it still has no track.
        registry.linked(pending.machine, true)
        let pairing = endpoint.content(), workers = registry.content()
        #expect(Dictionary(uniqueKeysWithValues: pairing.workers.map { ($0.host, $0.state) })
                == ["10000001": "pending", "10000002": "approved", "10000003": "revoked", "10000004": "approved"])
        #expect(workers.workers.map(\.host) == ["10000001", "10000002", "10000003", "10000004"])
        let tracks = MachineTrack.workers(workers, pairing: pairing)
        #expect(tracks.map { $0.name() } == ["10000002", "10000004"])
        // Through the link as the service holds it: the same two tracks, and the requests stay in the link panel.
        let panel = try linkPanel(pairing: pairing, workers: workers)
        #expect(MachineTrack.workers(CardContent.linkState(panel, studio: .connecting)) == tracks)
        #expect(LinkPanel(content: panel).requests.map(\.host) == ["10000001", "10000003"])
        // Two Workers keep one order whatever order they are listed in, and from read to read.
        var reversed = workers
        reversed.workers.reverse()
        #expect(MachineTrack.workers(reversed, pairing: pairing) == tracks && MachineTrack.workers(registry.content(), pairing: pairing) == tracks)
        #expect(Set(tracks.map(\.id)).count == tracks.count)
    }
    @Test func theCapacityWordingIsPluralCorrectInEveryLanguage() throws {
        func words(_ count: Int, _ language: String) -> String {
            MachineTrack.capacity(WorkerCardRow.Place(pool: "simulator", count: count), language: language)
        }
        for language in languages {
            #expect(PreviewStrings.bundle(language).localizedString(forKey: MachineTrack.capacityKey, value: "MISSING", table: nil) != "MISSING",
                    Comment(rawValue: language))
            #expect(words(1, language).contains("1") && words(2, language).contains("2") && !words(2, language).contains("%"), Comment(rawValue: language))
        }
        #expect(words(1, "en") == "1 place it reports" && words(2, "en") == "2 places it reports" && words(0, "en") == "0 places it reports")
        #expect(words(1, "es") == "1 plaza que declara" && words(3, "es") == "3 plazas que declara")
        #expect(words(1, "de") == "1 Platz laut seiner Meldung" && words(2, "de") == "2 Plätze laut seiner Meldung")
        #expect(words(1, "fr") == "1 place qu’il annonce" && words(2, "fr") == "2 places qu’il annonce")
        #expect(words(1, "ja") == "申告された枠 1 件" && words(4, "ja") == "申告された枠 4 件")
        // Every language draws the readiness panel's tracks in its own words.
        let content = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        let spoken = languages.map { language in MachineTrack.workers(content).map { $0.spoken(language: language) }.joined() }
        #expect(Set(spoken).count == languages.count && !spoken.contains { $0.contains("tracks.") || $0.contains("worker.") })
    }

    // MARK: The antenna moves while the link listens (S-62)

    @Test func listeningAndLinkedMarkTheAntennaActiveAndStoppedNoIdentityAndPortInUseDoNot() throws {
        let fixtures = fixtureURL.deletingLastPathComponent()
        let pairing = try PairingReplay.run(PairingReplay.load(fixtures.appendingPathComponent("pairing-replay.json")))
        let workers = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        let panel = try linkPanel(pairing: pairing, workers: workers)
        // Listening, with the readiness replay's Workers linked to it.
        #expect(panel.link.state == "listening" && !panel.link.workers.workers.isEmpty)
        #expect(SymbolMotion.antennaMoves(panel.link))
        #expect(SymbolMotion.of(.linkState(panel, studio: .connecting)) == SymbolMotion(active: ["antenna"], fired: []))
        var alone = panel.link
        alone.workers.workers = []
        #expect(SymbolMotion.antennaMoves(alone))
        // Not running, no identity, a port that would not open, starting, reopening, or an old file: still.
        for (state, error) in [("stopped", nil), ("setup", "identityNotReady"), ("setup", "notListening"), ("setup", "credentialUnavailable"),
                               ("starting", nil), ("restarting", nil), ("stale", nil)] as [(String, String?)] {
            var link = panel.link
            link.state = state; link.error = error
            #expect(!SymbolMotion.antennaMoves(link), Comment(rawValue: state + " " + (error ?? "")))
            var still = panel
            still.link = link
            #expect(SymbolMotion.of(.linkState(still, studio: .connecting)).active.isEmpty)
        }
        // A replay's listener is shown only while it listens; a card with no listener moves nothing.
        #expect(SymbolMotion.of(.pairing(pairing)).active == (pairing.link == nil ? [] : ["antenna"]))
        #expect(SymbolMotion.of(.workers(workers)).active == (workers.link == nil ? [] : ["antenna"]))
        #expect(SymbolMotion.of(.service(.connecting)) == SymbolMotion())
    }

    @Test func everyActiveAntennaHasItsStateWordInTheSameView() throws {
        let fixtures = fixtureURL.deletingLastPathComponent()
        let pairing = try PairingReplay.run(PairingReplay.load(fixtures.appendingPathComponent("pairing-replay.json")))
        let workers = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        let panel = try linkPanel(pairing: pairing, workers: workers)
        // Where the live link's antenna moves, its label says listening, and a waiting listener never says linked.
        #expect(LinkPanel.listenerKey(panel.link) == "link.live.listening")
        #expect(LinkPanel.listener(panel.link).contains(String(panel.link.port)))
        for language in ["en", "es", "de", "fr", "ja"] {
            let words = PreviewStrings.text("link.live.listening", language: language)
            #expect(!words.isEmpty && words != "link.live.listening", Comment(rawValue: language))
        }
        // In each view the moving antenna is the icon of the label whose title is the listener's words.
        for name in ["StudioCard.swift", "WorkerCard.swift", "PairingView.swift"] {
            let source = try viewSource(name)
            let effects = source.components(separatedBy: ".symbolEffect(").dropFirst()
            #expect(effects.count == 1, Comment(rawValue: name))
            let before = try #require(source.components(separatedBy: ".symbolEffect(").first)
            let label = try #require(before.range(of: "Label {", options: .backwards))
            let title = String(before[label.upperBound...])
            #expect(title.contains("listener(") || title.contains("listening("), Comment(rawValue: name))
            #expect(title.contains("SymbolMotion.antennaSymbol"), Comment(rawValue: name))
        }
    }

    @Test func theLinkExportListsTheMovingAntennaWithSortedKeysAndNoStringIsAdded() throws {
        let fixtures = fixtureURL.deletingLastPathComponent()
        let pairing = try PairingReplay.run(PairingReplay.load(fixtures.appendingPathComponent("pairing-replay.json")))
        let workers = try ReadinessReplay.run(ReadinessReplay.load(fixtureURL))
        let panel = try linkPanel(pairing: pairing, workers: workers)
        let out = temp("s62-link.json")
        defer { try? FileManager.default.removeItem(at: out) }
        // The link's state, exported for its motion: no reading before is needed, the antenna moves by its state.
        let options = try PreviewOptions.parse(["--link-state", "/state.json", "--capture", out.path, "--capture-format", "motion-json"])
        try NativeCapture.write(options, link: panel, studio: .connecting)
        let data = try Data(contentsOf: out)
        Attachment.record(Attachment(data, named: "s62-link-motion.json"))
        let export = try JSONDecoder().decode(PoolMotion.Export.self, from: data)
        #expect(export.symbols == SymbolMotion(active: ["antenna"], fired: []) && export.filled.isEmpty && export.drained.isEmpty)
        let text = try #require(String(data: data, encoding: .utf8))
        let keys = ["\"admissions\"", "\"drained\"", "\"filled\"", "\"frames\"", "\"point\"", "\"symbols\""].compactMap { text.range(of: $0)?.lowerBound }
        #expect(keys.count == 6 && keys == keys.sorted())
        // Stopped, the same export lists nothing moving.
        var stopped = panel
        stopped.link.state = "stopped"
        try NativeCapture.write(options, link: stopped, studio: .connecting)
        #expect(try JSONDecoder().decode(PoolMotion.Export.self, from: Data(contentsOf: out)).symbols == SymbolMotion())
        // The replays export the same way, and with any other motion option the link's export is refused.
        #expect(throws: PreviewError.invalidArguments) {
            try PreviewOptions.parse(["--link-state", "/state.json", "--capture", out.path, "--capture-format", "motion-json", "--motion-at", "0.5"])
        }
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(["--link-state", "/state.json", "--capture-format", "motion-json"]) }
        try NativeCapture.write(try PreviewOptions.parse(["--pairing-replay", fixtures.appendingPathComponent("pairing-replay.json").path,
                                                          "--capture", out.path, "--capture-format", "motion-json"]), pairing: pairing)
        #expect(try JSONDecoder().decode(PoolMotion.Export.self, from: Data(contentsOf: out)).symbols == SymbolMotion.of(.pairing(pairing)))
        // No string is added for the motion.
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in ["link.antenna", "symbols.antenna", "link.live.moving"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + key))
            }
        }
    }

    // MARK: A Worker's current assignment on its row (S-124)
    @Test func aSplitRunsShareFillsOnlyItsOwnWorkersLineAndTheStudioCountsOnlyItsHolds() throws {
        // Two linked Workers: one carries the run's remote share, the other is ready with nothing assigned. A third assignment
        // names a host with no card and lands nowhere.
        let carrying = linkedRow("10000021", state: "busy"), idle = linkedRow("10000022", state: "ready")
        let share = assignment("10000021", .granted, age: 75)
        let overview = try serviceOverview(linked([carrying, idle], [share, assignment("10000099", .granted, age: 5)]))
        let tracks = MachineTrack.tracks(overview), workers = Array(tracks.dropFirst())
        #expect(workers.map { $0.name() } == ["10000021", "10000022"])
        #expect(workers[0].current == share && workers[1].current == nil && workers[1].assignment == nil)
        // The row names exactly that attempt: this host, the run, the carved partition and its generation.
        #expect(workers[0].current?.run == runID && workers[0].current?.partition == "unit-residual" && workers[0].current?.generation == 2)
        let rows = workers.map { MachineRows.worker($0) }
        #expect(rows[0].kind == .worker && rows[0].rail == [.active] && rows[0].state == "moon-cola · Unit tests" && rows[0].elapsed == "75 s")
        #expect(rows[0].spoken == "10000021, Admitted, moon-cola, Unit tests, assigned 75 s ago", Comment(rawValue: rows[0].spoken))
        #expect(rows[1].rail == [.unknown] && rows[1].state == "Ready" && rows[1].elapsed == nil)
        #expect(rows[1].spoken == "10000022, Ready, No current assignment", Comment(rawValue: rows[1].spoken))
        // The Studio counts only its numbered holds: the same track, row and headline with the assignment or without.
        let without = MachineTrack.tracks(try serviceOverview(linked([carrying, idle], [])))
        let studio = try #require(tracks.first), alone = try #require(without.first)
        #expect(studio == alone && MachineRows(studio).studio == MachineRows(alone).studio)
        #expect(ResourceRows.headline(studio.drawn) == ResourceRows.headline(alone.drawn))
        // Drawn: the assigned Worker's line adds held pixels to the section, and a ready Worker without one adds none.
        let assigned = try heldPixels(overview), bare = try heldPixels(try serviceOverview(linked([carrying, idle], [])))
        let noWorkers = try heldPixels(try serviceOverview(nil))
        #expect(assigned - bare > Int(MachinesView.railHeight * MachinesView.railLeast) / 2, Comment(rawValue: "\(assigned) \(bare)"))
        #expect(abs(bare - noWorkers) <= 4, Comment(rawValue: "\(bare) \(noWorkers)"))
    }
    @Test func capacityReadinessOrAHeartbeatAloneNeverFillTheLineAndNoLostStaleOrOldReadingRevivesWork() throws {
        func row(_ worker: WorkerCardRow, _ assigned: WorkerAssignment?) throws -> MachineRows.Row {
            try MachineRows.worker(#require(MachineTrack.workers(WorkerContent(workers: [worker], capacity: CapacityGrouping(studioPlaces: nil, rows: [worker])),
                                                                 assignments: assigned.map { [$0] }).first))
        }
        // Ready, reporting a place, heard three seconds ago, and nothing assigned: broken.
        let ready = linkedRow("10000021", state: "ready")
        #expect(ready.acceptsNewWork && !ready.places.isEmpty && ready.ageSeconds == 3)
        let readyRow = try row(ready, nil)
        #expect(readyRow.rail == [.unknown] && readyRow.elapsed == nil)
        // Setup trouble keeps its own word in the attention role.
        let blocked = try row(linkedRow("10000021", state: "setupBlocked"), nil)
        #expect(blocked.rail == [.unknown] && blocked.state == "Setup blocked" && blocked.stateRole == .attention)
        let granted = assignment("10000021", .granted, age: 40)
        #expect(try row(linkedRow("10000021", state: "busy"), granted).rail == [.active])
        // Waiting for the Worker's admission is assigned work too, and says it waits rather than naming the tests as running.
        let waiting = try row(linkedRow("10000021", state: "busy"), assignment("10000021", .waitingAdmission, age: 4))
        #expect(waiting.rail == [.active] && waiting.state == "moon-cola · Waiting" && waiting.elapsed == "4 s")
        let returning = try row(linkedRow("10000021", state: "busy"), assignment("10000021", .returningEvidence, age: 4))
        #expect(returning.state == "moon-cola · Unit tests" && returning.spoken.contains("Returning results"), Comment(rawValue: returning.spoken))
        // The same assignment beside a lost link, a stale report, a Worker no listener answered, or a phase this app does not know.
        var lost = linkedRow("10000021", state: "busy"); lost.link = "lost"
        var stale = linkedRow("10000021", state: "stale"); stale = WorkerCardRow(host: stale.host, state: "stale", acceptsNewWork: false, blockers: [],
            lease: nil, requirementsMismatched: false, lastKnownState: "busy", ageSeconds: 45, power: "external", places: stale.places, link: "linked")
        let unlinked = workerRow("10000021", state: "busy")
        let strange = WorkerAssignment(host: "10000021", run: runID, partition: "unit-residual", generation: 2, phase: "executing",
                                       project: "moon-cola", kind: "simulatorUnit", ageSeconds: 9)
        for (name, worker, assigned) in [("lost", lost, granted), ("stale", stale, granted), ("unlinked", unlinked, granted), ("strange", linkedRow("10000021", state: "busy"), strange)] {
            let shown = try row(worker, assigned)
            #expect(shown.rail == [.unknown] && shown.elapsed == nil && !shown.spoken.contains("moon-cola"), Comment(rawValue: name + " " + shown.spoken))
        }
        let staleRow = try row(stale, granted)
        #expect(staleRow.state == "Last known: Busy" && staleRow.stateRole == .stale)
        // A completed attempt is said, with no age, and is not work.
        let completed = try row(linkedRow("10000021", state: "ready"), assignment("10000021", .completed, age: nil))
        #expect(completed.rail == [.unknown] && completed.state == "moon-cola · Completed" && completed.elapsed == nil)
        #expect(completed.spoken == "10000021, Completed, moon-cola, Unit tests, No current assignment", Comment(rawValue: completed.spoken))
        // A state file read fresh keeps the link's assignment; one too old to be live keeps none.
        let link = try linked([linkedRow("10000021", state: "busy")], [granted])
        let export = LinkExport(writtenAt: start, processID: 1, epoch: UUID(), revision: 1, studio: .notObserved, link: link)
        let fresh = MachineTrack.workers(CardContent.linkState(export.presented(at: start.addingTimeInterval(2)), studio: .connecting))
        #expect(fresh.first?.current == granted)
        let old = export.presented(at: start.addingTimeInterval(90))
        #expect(old.link.assignments == nil && MachineTrack.workers(CardContent.linkState(old, studio: .connecting)).allSatisfy { $0.current == nil })
        // The readiness replay's Workers carry no assignment, so every one of them, ready or not, has a broken line.
        let replay = MachineTrack.workers(try ReadinessReplay.run(ReadinessReplay.load(fixtureURL)))
        #expect(!replay.isEmpty && replay.allSatisfy { $0.current == nil && MachineRows.worker($0).rail == [.unknown] })
        #expect(replay.contains { $0.worker?.state == "ready" })
    }
    @Test func anOldSnapshotDecodesWithoutActivityAndTheWireCarriesTheAssignment() throws {
        let link = try linked([linkedRow("10000021", state: "busy")], [assignment("10000021", .returningEvidence, age: 30)])
        let snapshot = ServiceSnapshot(epoch: UUID(), revision: 4, admission: .open, clients: 1, work: [], studio: .notObserved, link: link)
        let wire = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(ServiceSnapshot.self, from: wire) == snapshot)
        // An older service's snapshot has no assignments: it decodes, and nothing is drawn as work.
        var object = try #require(JSONSerialization.jsonObject(with: wire) as? [String: Any])
        var older = try #require(object["link"] as? [String: Any])
        older["assignments"] = nil
        object["link"] = older
        let decoded = try JSONDecoder().decode(ServiceSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.link?.assignments == nil && decoded.link?.workers == link.workers)
        let tracks = MachineTrack.tracks(try serviceOverview(decoded.link))
        #expect(tracks.count == 2 && tracks.allSatisfy { $0.current == nil && $0.assignment == nil })
        // The state file the live link writes carries it too, and a reader of an older file finds none.
        let export = LinkExport(writtenAt: start, processID: 1, epoch: UUID(), revision: 1, studio: .notObserved, link: link)
        #expect(try JSONDecoder.pairing.decode(LinkExport.self, from: JSONEncoder.pairing.encode(export)).link.assignments == link.assignments)
    }
    @Test func assignmentWordsAndSpokenLabelsReadInEveryLanguage() throws {
        for language in languages {
            let note = Comment(rawValue: language)
            for key in MachineRows.assignmentKeys {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key && !value.isEmpty, Comment(rawValue: language + " " + key))
            }
            let phases = WorkerAssignment.Phase.allCases.map { MachineRows.phase($0, language: language) }
            let kinds = WorkKind.allCases.map { MachineRows.kind($0.rawValue, language: language) }
            #expect(Set(phases).count == phases.count && Set(kinds).count == kinds.count, note)
            // The current row says the phase, the project, the kind and the assignment's age; a broken one says it has none.
            let shown = MachineRows.worker(try track(linkedRow("10000021", state: "busy"), assignment("10000021", .returningEvidence, age: 150)),
                                           language: language)
            let age = ResourceText.named(MachineRows.ageKey, ResourceText.running(150, language: language), language: language)
            #expect(shown.spoken.contains(MachineRows.phase(.returningEvidence, language: language)) && shown.spoken.contains("moon-cola"), note)
            #expect(shown.spoken.contains(MachineRows.kind("simulatorUnit", language: language)) && shown.spoken.hasSuffix(age), note)
            #expect(shown.elapsed == ResourceText.running(150, language: language) && shown.state?.hasPrefix("moon-cola · ") == true, note)
            let none = MachineRows.worker(try track(linkedRow("10000021", state: "ready"), nil), language: language)
            #expect(none.spoken.hasSuffix(PreviewStrings.text(MachineRows.noneKey, language: language)) && !none.spoken.contains(age), note)
            for words in [shown.spoken, none.spoken, shown.state ?? ""] {
                #expect(!words.contains("board.") && !words.contains("%") && !words.contains("worker.state"), Comment(rawValue: language + " " + words))
            }
            // The age is in whole units, one and many alike: the age keys carry the count and nothing is pluralised by hand.
            #expect(ResourceText.running(1, language: language).contains("1") && ResourceText.running(150, language: language).contains("2"), note)
        }
        // The words themselves, as reviewed.
        func phrase(_ language: String, _ seconds: Int) -> String {
            ResourceText.named(MachineRows.ageKey, ResourceText.running(seconds, language: language), language: language)
        }
        #expect(phrase("en", 150) == "assigned 2 min ago" && phrase("en", 1) == "assigned 1 s ago")
        #expect(phrase("es", 150) == "asignado hace 2 min" && phrase("de", 150) == "vor 2 Min. zugewiesen")
        #expect(phrase("fr", 150) == "assigné il y a 2 min" && phrase("ja", 150) == "2分前に割り当て")
        #expect(MachineRows.phase(.granted, language: "de") == "Zugelassen" && MachineRows.phase(.returningEvidence, language: "fr") == "Renvoie les résultats")
        #expect(MachineRows.phase(.waitingAdmission, language: "ja") == "待機中" && MachineRows.kind("simulatorUnit", language: "es") == "Pruebas unitarias")
        // A kind this app has no word for is shown as reported.
        #expect(MachineRows.kind("futureKind") == "futureKind")
    }
    @Test func theBoardDrawsEachWorkerStateAsARowInDarkAndLight() throws {
        let states: [(String, WorkerCardRow, WorkerAssignment?)] = [
            ("ready", linkedRow("10000021", state: "ready"), nil),
            ("waiting", linkedRow("10000021", state: "busy"), assignment("10000021", .waitingAdmission, age: 4)),
            ("admitted", linkedRow("10000021", state: "busy"), assignment("10000021", .granted, age: 75)),
            ("returning", linkedRow("10000021", state: "busy"), assignment("10000021", .returningEvidence, age: 260)),
            ("setup", linkedRow("10000021", state: "setupBlocked"), nil),
        ]
        var pictures: [Data] = []
        for (name, worker, assigned) in states {
            for appearance in CaptureAppearance.allCases {
                let png = try NativeCapture.png(try serviceOverview(linked([worker, linkedRow("10000022", state: "ready")], assigned.map { [$0] } ?? [])),
                                                appearance: appearance)
                Attachment.record(Attachment(png, named: "s124-board-\(name)-\(appearance.rawValue).png"))
                if appearance == .dark { pictures.append(png) }
            }
        }
        // Every state draws its own picture.
        #expect(Set(pictures).count == states.count)
        // The readiness panel draws a ready Worker's line broken, and an assigned one's solid, as the board does.
        let held = try #require(Palette.held.value(in: .dark))
        let solid = try Capture(picture(MachineTrackView(track: try track(linkedRow("10000021", state: "busy"), assignment("10000021", .granted, age: 5)))))
        let broken = try Capture(picture(MachineTrackView(track: try track(linkedRow("10000021", state: "ready"), nil))))
        // The broken line's bars stay inside the line's own frame, the last one cut short, and a solid line is the frame itself.
        let frame = CGRect(x: 0.5, y: 0, width: 23, height: 2)
        #expect(RailBars(dash: (6, 4)).path(in: frame).boundingRect == frame && RailBars(dash: nil).path(in: frame).boundingRect == frame)
        #expect(RailBars(dash: (6, 4)).path(in: CGRect(x: 0, y: 0, width: 13, height: 2)).boundingRect.maxX == 13)
        let solidPatches = try solid.patches(held), brokenPatches = try broken.patches(held)
        #expect(solidPatches.contains { $0.wide > 40 } && !brokenPatches.contains { $0.wide > 40 })
    }
}

// MARK: - S-124 helpers
private let runID = "44444444-4444-4444-4444-444444444444"
/// A Worker in one state whose link answers now.
private func linkedRow(_ host: String, state: String) -> WorkerCardRow {
    var row = workerRow(host, state: state)
    row.link = "linked"; row.requirementsSent = true
    return row
}
/// The run's remote share as the link carries it.
private func assignment(_ host: String, _ phase: WorkerAssignment.Phase, age: Int?) -> WorkerAssignment {
    WorkerAssignment(host: host, run: runID, partition: "unit-residual", generation: 2, phase: phase.rawValue, project: "moon-cola",
                     kind: "simulatorUnit", ageSeconds: age)
}
/// A listening link with these Workers approved and linked, carrying these assignments.
private func linked(_ rows: [WorkerCardRow], _ assignments: [WorkerAssignment]) throws -> LinkSnapshot {
    var link = try linkPanel(pairing: PairingContent(records: [], events: [], now: start),
                             workers: WorkerContent(workers: rows, capacity: CapacityGrouping(studioPlaces: nil, rows: rows))).link
    link.assignments = assignments
    return link
}
private func track(_ row: WorkerCardRow, _ assigned: WorkerAssignment?) throws -> MachineTrack {
    try #require(MachineTrack.workers(WorkerContent(workers: [row], capacity: CapacityGrouping(studioPlaces: nil, rows: [row])),
                                      assignments: assigned.map { [$0] }).first)
}
/// The held-colour pixels in the lower right of the board, where "Machines & devices" is drawn.
@MainActor private func heldPixels(_ content: CardContent) throws -> Int {
    let capture = try Capture(NativeCapture.png(content, appearance: .dark))
    let matches = try capture.matcher(try #require(Palette.held.value(in: .dark)))
    let size = CaptureSize.standard, layout = CardLayout(size: size.size)
    let left = Int(CardLayout.margin + layout.hostColumn + CardLayout.gap)
    return (capture.height / 2..<capture.height).reduce(0) { sum, y in sum + (left..<capture.width).filter { matches($0, y) }.count }
}

// MARK: - Machine detail (S-125)
/// A pairing record for `peer(n)`: approved, or a request still open for `open` seconds after `start` with `wrong` codes already typed.
private func record(_ n: Int, _ state: PairingState, open: TimeInterval = 120, wrong: Int = 0) -> PairingRecord {
    let worker = peer(n)
    return PairingRecord(machine: worker.machine, instanceID: worker.instanceID, fingerprint: worker.fingerprint, state: state, credential: nil,
                         request: state == .pending ? PairingRequest(code: "0A1B2C3D", lapsesAt: start.addingTimeInterval(open), wrongCodes: wrong) : nil)
}
/// A link in `state` with these Workers linked, these pairing records and this Worker's events.
private func link(_ rows: [WorkerCardRow], records: [PairingRecord], events: [PairingEvent] = [], state: String = "listening",
                  assignments: [WorkerAssignment] = []) throws -> LinkSnapshot {
    var snapshot = try linked(rows, assignments)
    snapshot.pairing = PairingContent(records: records, events: events, now: start)
    snapshot.state = state
    snapshot.error = state == "setup" ? "notListening" : nil
    return snapshot
}
/// One panel drawn alone, as a capture draws it.
@MainActor private func detailPicture(_ view: some View, _ appearance: CaptureAppearance) throws -> Data {
    let renderer = ImageRenderer(content: view.fixedSize().environment(\.colorScheme, appearance == .dark ? .dark : .light))
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        encoded = Result { try NativeCapture.encode(renderer.nsImage) }
    }
    return try encoded.get()
}

extension WorkerReadinessTests {
    @Test func aWorkersDetailNamesItsWorkCapacityActivityAndAgeApartAndSetupNeededWithItsReason() throws {
        func detail(_ row: WorkerCardRow, _ assigned: WorkerAssignment?, link snapshot: LinkSnapshot? = nil) throws -> MachineDetail {
            let track = try track(row, assigned)
            return MachineDetail.worker(track, row: MachineRows.worker(track), link: snapshot)
        }
        func value(_ detail: MachineDetail, _ label: String) -> String? { detail.facts.first { $0.label == label }?.value }
        // Assigned: the project and the kind of work as its line, the observed phase as its activity, and the assignment's age as an age.
        let admitted = try detail(linkedRow("10000021", state: "busy"), assignment("10000021", .granted, age: 75))
        #expect(admitted.tag == "Linked worker" && admitted.title == "10000021" && admitted.subtitle == "moon-cola · Unit tests")
        #expect(value(admitted, "Reported capacity") == "simulator · 1 place it reports" && value(admitted, "Test activity") == "Admitted")
        #expect(value(admitted, "Assignment age") == "75 s" && value(admitted, "Connection") == "Linked" && value(admitted, "Power") == "External power")
        // Busy takes no new work by its own choice, which is not a block.
        #expect(value(admitted, "New work") == "No new work" && admitted.facts.first { $0.label == "New work" }?.role == .secondaryText)
        // Ready with no report of a job: its own word, and its test activity unknown, never running and never an age.
        let ready = try detail(linkedRow("10000021", state: "ready"), nil)
        #expect(ready.subtitle == "Ready" && value(ready, "Test activity") == "Unknown" && value(ready, "Assignment age") == nil)
        #expect(value(ready, "New work") == "Accepted" && ready.message == nil)
        // A completed attempt is said as completed, with no age.
        let done = try detail(linkedRow("10000021", state: "ready"), assignment("10000021", .completed, age: 9))
        #expect(value(done, "Test activity") == "Completed" && value(done, "Assignment age") == nil)
        // Setup blocked, and this Mac sent no requirements: the study's panel, its name as the tag, "Setup needed" and the reason.
        var blocked = linkedRow("10000021", state: "setupBlocked")
        blocked.requirementsSent = false
        let setup = try detail(blocked, nil)
        #expect(setup.tag == "10000021" && setup.title == "Setup needed" && setup.subtitle == nil)
        #expect(setup.message?.hasPrefix("This Mac has not sent this Worker its requirements") == true && setup.messageRole == .caution)
        #expect(value(setup, "Connection") == "Linked" && value(setup, "Power") == "External power" && value(setup, "New work") == "Blocked")
        // A Worker whose link was lost says what it last read, in the stale role.
        var lost = linkedRow("10000021", state: "stale")
        lost.link = "lost"
        let old = WorkerCardRow(host: lost.host, state: "stale", acceptsNewWork: false, blockers: [], lease: nil, requirementsMismatched: false,
                                lastKnownState: "ready", ageSeconds: 40, power: "external", places: lost.places, link: "lost", requirementsSent: true)
        let stale = try detail(old, assignment("10000021", .granted, age: 5))
        #expect(stale.message == "Last known: Ready" && stale.messageRole == .stale && value(stale, "Test activity") == "Unknown")
        // Its name, key, trust and events are diagnostics, and none of them a fact on the panel.
        let worker = peer(21)
        let events = [PairingEvent(host: worker.host, outcome: "accepted", operation: "readiness", messageKey: "pairing.accepted"),
                      PairingEvent(host: "99999999", outcome: "unpaired", operation: nil, messageKey: "pairing.reject.unpaired")]
        let row = linkedRow(worker.host, state: "ready")
        let snapshot = try link([row], records: [record(21, .approved)], events: events)
        let trusted = try detail(row, nil, link: snapshot)
        #expect(trusted.diagnostics.map(\.label) == ["Worker name", "Key", "Trust", "Message"], Comment(rawValue: "\(trusted.diagnostics.map(\.label))"))
        #expect(trusted.diagnostics[1].value == String(hexA.prefix(12)) && trusted.diagnostics[1].identifier)
        #expect(trusted.diagnostics[2].value == "Approved · Paired until revoked · No credential reference")
        #expect(trusted.diagnostics[3].value == "Message accepted")
        #expect(!trusted.facts.contains { $0.identifier || $0.value.contains(String(hexA.prefix(12))) || $0.label == "Message" })
    }

    @Test func aPendingRequestAndALinkThatCouldNotOpenAreRowsOnTheBoardThatOpenOnlyTheExistingPanel() throws {
        let ready = linkedRow("10000021", state: "ready")
        let records = [record(21, .approved), record(3, .pending), record(4, .pending, open: -5), record(5, .revoked)]
        let snapshot = try link([ready], records: records)
        // The open request waits for the owner; the lapsed one for its Worker. The approved has its Worker row, the revoked nothing.
        let rows = MachineRows.setup(snapshot)
        #expect(rows.map(\.id) == ["request.10000003", "request.10000004"] && rows.allSatisfy { $0.kind == .request && $0.rail == [.unknown] })
        #expect(rows.map(\.state) == ["Waiting for approval", "Request lapsed"] && rows.allSatisfy { $0.stateRole == .attention })
        #expect(rows[0].spoken == "10000003, Pairing request, Waiting for approval")
        // A link that could not open its port is a row of its own, first, and needs the owner.
        let unbound = try link([ready], records: records, state: "setup")
        let setupRows = MachineRows.setup(unbound)
        #expect(setupRows.first?.id == "link" && setupRows.first?.name == "Worker link" && setupRows.first?.state == "Setup needed")
        #expect(MachineRows.setup(nil).isEmpty)
        // Each opens its state and the way to the existing Worker link panel, and nothing that approves.
        let request = MachineDetail.request(try #require(snapshot.pairing.workers.first { $0.host == "10000003" }), link: snapshot)
        #expect(request.tag == "Pairing request" && request.title == "10000003" && request.path == .workerLink)
        #expect(request.message == "Approve it on this Mac with the code shown on the Worker’s own screen. Opening it here approves nothing.")
        let lapsed = MachineDetail.request(try #require(snapshot.pairing.workers.first { $0.host == "10000004" }), link: snapshot)
        #expect(lapsed.message == "This request is no longer open. The Worker must ask to pair again." && lapsed.facts.isEmpty)
        #expect(lapsed.subtitle == "Request lapsed" && request.subtitle == "Waiting for approval")
        let linkDetail = MachineDetail.link(unbound)
        #expect(linkDetail.title == "Setup needed" && linkDetail.path == .workerLink && linkDetail.message?.contains("52002") == true)
        #expect(linkDetail.facts.first?.value == "1 request waiting for approval")
        // Following the path shows the link panel on this Mac, and only shows it: the requests are as they were.
        let card = try serviceOverview(unbound)
        let shown = ServiceStudioView.shown(card, requested: nil, picked: .machines)
        #expect(shown.destination == .machines && shown.link?.link.pairing == unbound.pairing)
        #expect(shown.link?.link.pairing.workers.filter { $0.state == "pending" }.map(\.host) == ["10000003"])
        // On the board in dark and light: the requests and the link under the Workers, each in the attention role.
        for appearance in CaptureAppearance.allCases {
            for (name, state) in [("requests", snapshot), ("unbound", unbound)] {
                let png = try NativeCapture.png(try serviceOverview(state), appearance: appearance)
                Attachment.record(Attachment(png, named: "s125-board-\(name)-\(appearance.rawValue).png"))
                let capture = try Capture(png)
                #expect(capture.width == CaptureSize.standard.width && capture.height == CaptureSize.standard.height)
            }
        }
    }

    @Test func theWorkerRequestAndLinkPanelsAreDrawnInDarkAndLight() throws {
        let busy = linkedRow("10000021", state: "busy")
        var blocked = linkedRow("10000022", state: "setupBlocked")
        blocked.requirementsSent = false
        let snapshot = try link([busy, blocked], records: [record(21, .approved), record(22, .approved), record(3, .pending)],
                                assignments: [assignment("10000021", .granted, age: 221)])
        let unbound = try link([busy], records: [record(21, .approved), record(3, .pending)], state: "setup")
        let tracks = MachineTrack.workers(snapshot.workers, pairing: snapshot.pairing, assignments: snapshot.assignments)
        let requestRow = try #require(MachineRows.setup(snapshot).first), linkRow = try #require(MachineRows.setup(unbound).first)
        for appearance in CaptureAppearance.allCases {
            var drawn: [(String, Data)] = []
            for track in tracks {
                let name = track.worker?.state == "busy" ? "worker-assigned" : "worker-setup"
                drawn.append((name, try detailPicture(MachinesView.workerDetail(track, row: MachineRows.worker(track), link: snapshot, language: "en",
                                                                                dismiss: {}), appearance)))
            }
            drawn.append(("request", try detailPicture(MachinesView.setupDetail(requestRow, link: snapshot, language: "en", dismiss: {}), appearance)))
            drawn.append(("link", try detailPicture(MachinesView.setupDetail(linkRow, link: unbound, language: "en", dismiss: {}), appearance)))
            drawn.append(("worker-diagnostics", try detailPicture(MachinesView.workerDetail(tracks[0], row: MachineRows.worker(tracks[0]), link: snapshot,
                                                                                            language: "en", dismiss: {}, diagnosticsShown: true), appearance)))
            for (name, png) in drawn {
                Attachment.record(Attachment(png, named: "s125-detail-\(name)-\(appearance.rawValue).png"))
                #expect(try Capture(png).width == Int(MachineDetailView<EmptyView>.width), Comment(rawValue: name))
            }
            // Every panel draws its own picture.
            #expect(Set(drawn.map(\.1)).count == drawn.count)
        }
    }
}
