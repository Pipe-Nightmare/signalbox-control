import Foundation
import SignalboxCore

// A permanent fake Worker readiness source. A scenario names approved Workers and the readiness each
// reports at a stepped time; the replay sends every frame through a real `PairingEndpoint` and
// `WorkerRegistry`, so a capture shows what the controller decided. It contacts no real Worker and
// claims no network trust, TLS, installation or real capability result (all S-18).
struct ReadinessScenario: Codable, Equatable {
    struct Requirements: Codable, Equatable {
        let sdk: String, architecture: String, xcodeVersion: String, xcodeBuild: String
        let runtimeIdentifier: String, runtimeBuild: String, modelIdentifier: String
        let verifierVersion: String
        let workKind: WorkKind
        let minimumStorageBytes: UInt64
        func value(identifier: UUID) -> ReadinessRequirements {
            ReadinessRequirements(identifier: identifier,
                environment: ArtifactEnvironment(sdk: sdk, architecture: architecture, xcodeVersion: xcodeVersion,
                    xcodeBuild: xcodeBuild, runtimeIdentifier: runtimeIdentifier, runtimeBuild: runtimeBuild,
                    modelIdentifier: modelIdentifier, verifierVersion: verifierVersion),
                workKind: workKind, minimumStorageBytes: minimumStorageBytes)
        }
    }
    struct Worker: Codable, Equatable {
        let name: String
        let installation: UUID
        let instance: UUID
        let fingerprint: String
    }
    /// What one Worker reports. Omitted observations are unknown, never assumed healthy.
    struct Report: Codable, Equatable {
        /// `external`, `battery` or omitted for unknown.
        var power: String?
        /// `normal`, `high` or omitted for unknown.
        var pressure: String?
        var awake: Bool?
        var executionUser: Bool?
        var inventoryComplete: Bool?
        var storageBytes: UInt64?
        var xcodeBuild: String?
        var batteryAllowed: Bool?
        /// `occupied`, `available`, `conflicting` or omitted for unknown.
        var lease: String?
        /// `ready` or `blocked`; omitted is unknown.
        var advice: String?
        var blockers: [ReadinessBlocker]?
        /// `match` (the controller's context), `other` or `none`.
        var requirements: String?
        /// One-slot simulator places this host reports; omitted reports no capabilities.
        var simulatorPlaces: UInt32?
    }
    struct Step: Codable, Equatable {
        let worker: String
        let atSeconds: Double
        let readiness: Report?
        /// `heartbeat` sends contact only.
        let heartbeat: Bool?
        /// A snapshot naming another machine, as a confused or hostile peer might send.
        let spoofMachine: UUID?
    }
    let version: Int
    let requirements: Requirements?
    let studioPlaces: Int?
    let workers: [Worker]
    let steps: [Step]
    let endSeconds: Double
}

enum ReadinessReplayError: Error, Equatable { case unsupportedVersion, badWorker(String) }

final class SteppedMonotonicClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock()
    private var nanoseconds: UInt64 = 0
    func nowNanoseconds() -> UInt64 { lock.lock(); defer { lock.unlock() }; return nanoseconds }
    func set(seconds: Double) { lock.lock(); nanoseconds = UInt64(seconds * 1_000_000_000); lock.unlock() }
}

enum ReadinessReplay {
    static let requirementsID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
    static func load(_ url: URL) throws -> ReadinessScenario {
        try JSONDecoder().decode(ReadinessScenario.self, from: Data(contentsOf: url))
    }
    static func run(_ scenario: ReadinessScenario) throws -> WorkerContent {
        guard scenario.version == 1 else { throw ReadinessReplayError.unsupportedVersion }
        let mono = SteppedMonotonicClock()
        let date = SteppedClock(PairingReplay.start)
        // Every Worker in a readiness scenario is already paired: the replay puts those records in its own store.
        var paired: [PairingRecord] = []
        let requirements = scenario.requirements?.value(identifier: requirementsID)
        let registry = WorkerRegistry(clock: mono, requirements: requirements)
        var peers: [String: PresentedWorker] = [:]
        var sequences: [String: UInt64] = [:]
        for worker in scenario.workers {
            guard let fingerprint = try? PublicKeyFingerprint(sha256: worker.fingerprint) else {
                throw ReadinessReplayError.badWorker(worker.name)
            }
            let peer = PresentedWorker(machine: MachineIdentity(installationID: worker.installation),
                                       instanceID: worker.instance, fingerprint: fingerprint)
            peers[worker.name] = peer
            paired.append(PairingRecord(machine: peer.machine, instanceID: peer.instanceID, fingerprint: fingerprint, state: .approved))
        }
        let endpoint = PairingEndpoint(store: MemoryPairingStore(paired), clock: date)
        for (index, step) in scenario.steps.enumerated() {
            guard let peer = peers[step.worker] else { throw ReadinessReplayError.badWorker(step.worker) }
            mono.set(seconds: step.atSeconds)
            date.set(PairingReplay.start.addingTimeInterval(step.atSeconds))
            guard endpoint.establish(peer) == nil else { continue }
            let sequence = (sequences[step.worker] ?? 0) + 1
            sequences[step.worker] = sequence
            let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index + 1))!
            let operation: ControlOperation
            if step.heartbeat == true { operation = .heartbeat(sequence: sequence) }
            else if let report = step.readiness {
                operation = .readinessSnapshot(snapshot(report, peer: peer, step: step, sequence: sequence,
                                                        requirements: requirements, studio: scenario))
            } else { continue }
            let bytes = try ControlFrameCodec.encode(ControlFrame(version: ProtocolVersion(major: 1, minor: 1),
                                                                   requestID: id, operation: operation))
            _ = registry.ingest(bytes, from: peer, through: endpoint)
        }
        mono.set(seconds: scenario.endSeconds)
        return registry.content(studioPlaces: scenario.studioPlaces)
    }

    private static func snapshot(_ spec: ReadinessScenario.Report, peer: PresentedWorker, step: ReadinessScenario.Step,
                                 sequence: UInt64, requirements: ReadinessRequirements?,
                                 studio: ReadinessScenario) -> ReadinessSnapshot {
        let machine = step.spoofMachine.map { MachineIdentity(installationID: $0) } ?? peer.machine
        let source = SourceIdentity(machine: machine, localSourceID: "worker-readiness")
        let environment = studio.requirements
        let capabilities = spec.simulatorPlaces.map { places in
            WorkerCapabilities(architecture: environment?.architecture ?? "arm64", operatingSystemVersion: "27.2",
                operatingSystemBuild: "24C101", xcodeVersion: environment?.xcodeVersion ?? "27.2",
                xcodeBuild: spec.xcodeBuild ?? environment?.xcodeBuild ?? "18C99",
                simulators: environment.map { [SimulatorCapability(runtimeIdentifier: $0.runtimeIdentifier,
                    runtimeBuild: $0.runtimeBuild, modelIdentifiers: [$0.modelIdentifier])] } ?? [],
                verifierVersion: environment?.verifierVersion ?? "fixture-verifier", protocolVersion: ProtocolVersion(major: 1, minor: 1),
                availableStorageBytes: spec.storageBytes ?? 0,
                capacities: [ResourceCapacity(poolKind: "simulator", count: places)],
                allowedWorkKinds: [.simulatorUnit, .simulatorUI])
        }
        let reported: ReadinessRequirements?
        switch spec.requirements {
        case "match": reported = requirements
        case "other": reported = requirements.map {
            ReadinessRequirements(identifier: UUID(uuidString: "55555555-5555-5555-5555-555555555555")!,
                                  environment: $0.environment, workKind: $0.workKind, minimumStorageBytes: $0.minimumStorageBytes)
        }
        default: reported = nil
        }
        let report = ReadinessReport(requirements: reported, capabilities: capabilities,
            runtimeInventoryComplete: spec.inventoryComplete,
            externalPower: spec.power.map { $0 == "external" },
            pressureNormal: spec.pressure.map { $0 == "normal" },
            awake: spec.awake, executionUserAvailable: spec.executionUser,
            batteryAllowed: spec.batteryAllowed ?? false,
            lease: spec.lease.flatMap(LeasePresentation.init(rawValue:)) ?? .unknown,
            advice: spec.advice.flatMap(ReadinessAdvice.init(rawValue:)) ?? .unknown,
            blockers: spec.blockers ?? [])
        // The generation is stable per Worker so successive snapshots continue one source.
        let generation = UUID(uuid: peer.machine.installationID.uuid)
        let event = SnapshotEvent(source: source, generation: generation, sequence: sequence,
                                  receivedAtNanoseconds: 0, kind: .full)
        return ReadinessSnapshot(event: event, report: report)
    }
}
