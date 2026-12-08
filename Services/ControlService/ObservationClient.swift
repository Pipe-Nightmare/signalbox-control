import Foundation
import SignalboxCore

// Read-only observation of the Studio lease source through claude-config's pure snapshot
// adapter (`scripts/verification-fleet.py`, schema 1, kind `studio_observation`). This file
// never calls a lease status/prune/acquire function, never builds, tests, fetches or cleans.
// S-06 moves this direct launch into the persistent service.

// MARK: - Adapter schema (decoded subset; unknown keys are ignored)

struct AdapterSource: Decodable, Equatable {
    let status: String
    let reason: String?
}
struct AdapterProcessIdentity: Decodable, Equatable {
    let pid: Int32?
    let processStart: String?
}
struct AdapterResource: Decodable, Equatable {
    let id: String
    let pool: String
    let state: String
    let source: AdapterSource
    let identity: AdapterProcessIdentity?
    let label: String?
    // S-03: legacy lookups the adapter associated with exactly one registered run (`inferred`).
    let correlation: String?
    let envelope: Lenient<RunEnvelope>?
    let correlationSource: AdapterCorrelationSource?
}
struct AdapterLane: Decodable, Equatable {
    let id: String
    let state: String
    let source: AdapterSource
}
struct AdapterBuildLease: Decodable, Equatable {
    let source: AdapterSource
    let configuredCapacity: Int?
    let capacitySource: AdapterSource
    let resources: [AdapterResource]
    let lanes: [AdapterLane]
}
struct AdapterMachine: Decodable, Equatable {
    let installationId: String?
    let bootSessionId: String?
}
struct AdapterQueue: Decodable, Equatable {
    let name: String
    let state: String
    let source: AdapterSource?
    let events: [AdapterQueueEvent]
}
struct AdapterQueueEvent: Decodable, Equatable { let event: String? }
struct AdapterObservation: Decodable, Equatable {
    let schemaVersion: Int
    let kind: String
    let observedAt: Double
    let machine: AdapterMachine
    let processSource: AdapterSource
    let buildLease: AdapterBuildLease
    let queues: [AdapterQueue]
    /// Registered run metadata the adapter was told about; absent from older adapters.
    let jobs: [AdapterJob]?

    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: data)
    }
}

// MARK: - Configuration, errors, results

enum ObservationError: Error, Equatable {
    case refusedCommand, timedOut, outputTooLarge, failed(Int32), unreadable, unsupported, identityNotSupplied
}

struct ObservationConfig: Equatable {
    var adapter: URL
    var roots: ObservationRoots
    var config: URL? = nil
    var queues: URL? = nil
    /// Explicit run-metadata descriptors (`--run-metadata`); nil leaves batch identity unsupported.
    var runMetadata: URL? = nil
    /// Supplied installation identity. This client never generates or discovers one.
    var machine: UUID? = nil
    var boot: UUID? = nil
    var localSourceID = "studio-build-lease"

    static let defaultAdapter = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/scripts/verification-fleet.py")
    static let defaultRoots = ObservationRoots(
        leases: URL(fileURLWithPath: "/private/tmp/claude-build-lease.d"),
        queues: URL(fileURLWithPath: "/private/tmp"))

    /// The fixed, read-only argument vector. Values are paths and numbers, never free text.
    func arguments(now: Date) -> [String] {
        var args = ["-B", adapter.path, "--mode", "studio",
                    "--now", String(format: "%.3f", now.timeIntervalSince1970),
                    "--lease-root", roots.leases.path]
        if let config { args += ["--config", config.path] }
        if let queues { args += ["--queues", queues.path] }
        if let runMetadata { args += ["--run-metadata", runMetadata.path] }
        if let machine { args += ["--machine-id", machine.uuidString.lowercased()] }
        if let boot { args += ["--boot-id", boot.uuidString.lowercased()] }
        return args
    }
}

struct QueueObservation: Equatable {
    let name: String
    let sourceStatus: String
    let eventCount: Int
}

/// Why the latest read did not produce a complete observation; nil when it did.
enum DegradedReason: Equatable {
    case adapterFailed, schemaUnsupported, identityNotSupplied
    case sourceIncomplete(String)
}

struct ObservationResult: Equatable {
    /// Nil only when no source identity was ever supplied, so no source can be named.
    let snapshot: SourceSnapshot?
    /// Capacity minus held slots, only while the snapshot is current or authoritatively empty.
    let availableCapacity: Int?
    let queues: [QueueObservation]
    let degraded: DegradedReason?
    /// Every job identity of the latest usable read, or of the last good read when
    /// `identitiesAreLastKnown`. Never presented as current after a failed read.
    var identities: [JobIdentity] = []
    var identitiesAreLastKnown = false
}

// MARK: - Pure mapping

enum ObservationMapper {
    struct Mapped {
        let kind: SnapshotEventKind
        let values: SnapshotValues
        let degraded: DegradedReason?
        let capacity: Int?
        let held: Int
        let queues: [QueueObservation]
    }

    private static let readFailures: Set<String> = ["partial", "unavailable", "stale"]

    /// Complete means the read can honestly say "nothing else is held": every source readable,
    /// capacity known, and no record whose state is unknown. Anything less is partial.
    static func map(_ observation: AdapterObservation, machine: MachineIdentity, boot: UUID?) -> Mapped {
        let lease = observation.buildLease
        let queues = observation.queues.map {
            QueueObservation(name: $0.name, sourceStatus: $0.source?.status ?? "unknown", eventCount: $0.events.count)
        }
        var values = SnapshotValues()
        var problem: String?
        func note(_ text: String) { if problem == nil { problem = text } }
        if observation.processSource.status != "available" { note("process table unavailable") }
        if lease.source.status != "available" { note("lease root " + lease.source.status) }
        if lease.capacitySource.status != "available" || lease.configuredCapacity == nil { note("capacity unknown") }
        // A lane directory that does not exist holds no tickets; one that exists but cannot be
        // read, or holds an unreadable ticket, leaves queued work unknown.
        for lane in lease.lanes where readFailures.contains(lane.source.status)
            || (lane.state == "unknown" && lane.source.status != "missing") {
            note("queue lane " + lane.id + " unreadable")
        }
        for resource in lease.resources {
            switch resource.state {
            case "held":
                let key = resource.pool + ":" + resource.id
                values.jobs[key] = IdentityJoin.correlation(for: resource)
                var process: QualifiedProcessIdentity?
                if let boot, let pid = resource.identity?.pid,
                   let start = resource.identity?.processStart.flatMap(processStartNanoseconds) {
                    process = QualifiedProcessIdentity(machine: machine, bootGeneration: boot,
                                                       processID: pid, startNanoseconds: start)
                }
                values.resources[key] = ResourceObservation(
                    identity: ResourceIdentity(machine: machine, poolKind: resource.pool, localResourceID: resource.id),
                    process: process, jobKey: key)
            case "idle": break
            default: note("slot " + resource.id + " unknown")
            }
        }
        let kind: SnapshotEventKind = problem == nil ? .full : .partial
        return Mapped(kind: kind, values: values, degraded: problem.map(DegradedReason.sourceIncomplete),
                      capacity: lease.configuredCapacity, held: values.jobs.count, queues: queues)
    }

    /// `ps lstart` in the C locale, interpreted in the local zone; nil when it does not parse.
    static func processStartNanoseconds(_ text: String) -> UInt64? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        guard let date = formatter.date(from: text.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")),
              date.timeIntervalSince1970 >= 0 else { return nil }
        return UInt64(date.timeIntervalSince1970 * 1_000_000_000)
    }
}

// MARK: - Executors

/// Runs only the one configured adapter script, in one of its read-only report modes, with that mode's fixed flag set.
struct ProcessExecutor: PresentationExecutor {
    let script: URL
    var timeout: TimeInterval = 15
    var outputLimit = 4 * 1024 * 1024
    private static let python = URL(fileURLWithPath: "/usr/bin/python3")
    /// The four read-only reports this client may ask for, each with its own flags and no others.
    /// The mode is named once, first: a later flag can never change which report runs.
    private static let flags: [String: Set<String>] = [
        "studio": ["--now", "--lease-root", "--config", "--queues", "--machine-id", "--boot-id", "--run-metadata"],
        "pools": ["--now", "--lease-root", "--ui-gate-root", "--config", "--machine-id", "--boot-id"],
        "queues": ["--now", "--queue-owners", "--queue-history", "--queue-items", "--machine-id", "--boot-id"],
        "devices": ["--now", "--device-root", "--config", "--device-inventory", "--machine-id", "--boot-id"],
    ]
    /// Flags that take no value. `--device-probe` lists this Mac's own device registry and sends
    /// nothing to a device. The lock probe, which does message the device, is not here and is refused.
    private static let switches: [String: Set<String>] = ["devices": ["--device-probe"]]

    static func permits(_ arguments: [String], script: URL) -> Bool {
        guard arguments.count >= 4, arguments[0] == "-B", arguments[1] == script.path,
              arguments[2] == "--mode", let flags = flags[arguments[3]] else { return false }
        let valueless = Self.switches[arguments[3]] ?? []
        var index = 4
        while index < arguments.count {
            if valueless.contains(arguments[index]) { index += 1; continue }
            guard flags.contains(arguments[index]), index + 1 < arguments.count else { return false }
            index += 2
        }
        return true
    }

    func execute(_ arguments: [String]) async throws -> Data {
        guard Self.permits(arguments, script: script) else { throw ObservationError.refusedCommand }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(with: Result { try run(arguments) }) }
        }
    }

    private func run(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = Self.python
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "LC_ALL": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        let reader = DispatchGroup()
        var output = Data()
        reader.enter()
        DispatchQueue.global().async { output = pipe.fileHandleForReading.readDataToEndOfFile(); reader.leave() }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 2)
            throw ObservationError.timedOut
        }
        reader.wait()
        guard process.terminationStatus == 0 else { throw ObservationError.failed(process.terminationStatus) }
        guard output.count <= outputLimit else { throw ObservationError.outputTooLarge }
        return output
    }
}

/// Launcher-injected adapter output. Reads one file; never launches anything.
struct SnapshotFileExecutor: PresentationExecutor {
    let file: URL
    func execute(_ arguments: [String]) async throws -> Data { try Data(contentsOf: file) }
}

// MARK: - Client

struct SystemMonotonicClock: MonotonicClock {
    func nowNanoseconds() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
}

/// Owns one Core reducer. A failed or partial read keeps the last good values and their age;
/// only a complete read with nothing held can produce `empty`.
final class ObservationClient {
    private let config: ObservationConfig
    private let executor: any PresentationExecutor
    private let clock: any PresentationClock
    private let monotonic: any MonotonicClock
    private let generation = UUID()
    private var sequence: UInt64 = 0
    private var reducer: SourceSnapshotReducer?
    private var knownIdentity: MachineIdentity?
    private var lastCapacity: Int?
    private var lastHeld = 0
    private var lastQueues: [QueueObservation] = []
    private var lastIdentities: [JobIdentity] = []
    private let joiner = IdentityJoiner()

    init(config: ObservationConfig, executor: any PresentationExecutor,
         clock: any PresentationClock = SystemPresentationClock(),
         monotonic: any MonotonicClock = SystemMonotonicClock()) {
        self.config = config; self.executor = executor; self.clock = clock; self.monotonic = monotonic
    }

    func observe() async -> ObservationResult {
        let received = monotonic.nowNanoseconds()
        var mapped: ObservationMapper.Mapped?
        var identity = config.machine.map(MachineIdentity.init(installationID:)) ?? knownIdentity
        var boot: UUID?
        var failure: DegradedReason?
        var joined: [JobIdentity]?
        do {
            let data = try await executor.execute(config.arguments(now: clock.now()))
            let observation: AdapterObservation
            do { observation = try AdapterObservation.decode(data) } catch { throw ObservationError.unreadable }
            guard observation.schemaVersion == 1, observation.kind == "studio_observation" else {
                throw ObservationError.unsupported
            }
            // Identity is supplied by the caller or reported by the adapter; never invented here.
            guard let machine = config.machine ?? observation.machine.installationId.flatMap(UUID.init(uuidString:)) else {
                throw ObservationError.identityNotSupplied
            }
            identity = MachineIdentity(installationID: machine)
            knownIdentity = identity
            boot = config.boot ?? observation.machine.bootSessionId.flatMap(UUID.init(uuidString:))
            mapped = ObservationMapper.map(observation, machine: identity!, boot: boot)
            joined = joiner.join(observation, host: identity!)
        } catch ObservationError.unsupported {
            failure = .schemaUnsupported
        } catch ObservationError.identityNotSupplied {
            failure = .identityNotSupplied
        } catch {
            failure = .adapterFailed
        }
        guard let identity else { return unidentified(failure ?? .adapterFailed) }
        let source = SourceIdentity(machine: identity, localSourceID: config.localSourceID)
        if reducer == nil || reducer?.source != source { reducer = SourceSnapshotReducer(source: source) }
        sequence += 1
        let event = SnapshotEvent(
            source: source, generation: generation, sequence: sequence,
            observedAtNanoseconds: nil, receivedAtNanoseconds: received,
            kind: mapped?.kind ?? .unreadable, values: mapped?.values ?? SnapshotValues())
        reducer?.apply(event)
        if let mapped, mapped.kind == .full {
            lastCapacity = mapped.capacity; lastHeld = mapped.held
        }
        if let mapped { lastQueues = mapped.queues }
        if let joined { lastIdentities = joined }
        let snapshot = reducer!.snapshot(clock: monotonic)
        let usable = snapshot.status == .current || snapshot.status == .empty
        let available = usable ? lastCapacity.map { max(0, $0 - lastHeld) } : nil
        return ObservationResult(snapshot: snapshot, availableCapacity: available,
                                 queues: lastQueues, degraded: mapped?.degraded ?? failure,
                                 identities: lastIdentities,
                                 identitiesAreLastKnown: joined == nil && !lastIdentities.isEmpty)
    }

    /// Without a supplied identity Core cannot name a source, so nothing is claimed.
    private func unidentified(_ reason: DegradedReason) -> ObservationResult {
        ObservationResult(snapshot: nil, availableCapacity: nil, queues: lastQueues, degraded: reason,
                          identities: lastIdentities, identitiesAreLastKnown: !lastIdentities.isEmpty)
    }
}

struct SystemPresentationClock: PresentationClock { func now() -> Date { Date() } }
