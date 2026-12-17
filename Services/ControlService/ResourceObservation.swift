import Foundation
import SignalboxCore

// Read-only observation of this Mac's configured pools and merge queues. The pools use
// claude-config's pure report. Lockkeeper runners are read directly from their fixed
// observation file. The reads neither take locks nor start runners or contact remotes.
//
// Facts the owners do not record, such as why a build ticket still waits and a merge item's place
// in its queue, are carried as not recorded.

// MARK: - Pool report (decoded subset; unknown keys are ignored)

struct PoolReport: Decodable, Equatable {
    static let kind = "pool_observation"
    static let api = "configured-pool-snapshot-v1"
    struct Source: Decodable, Equatable { let status: String; let reason: String? }
    struct Capacity: Decodable, Equatable { let value: Int?; let origin: String }
    /// The process a holder's or a waiting ticket's record names. Its start is the owner's own text, compared only
    /// for equality, and anything but text is carried as nothing.
    struct HolderIdentity: Decodable, Equatable {
        let pid: Int32?
        let processStart: Lenient<String>?
    }
    struct Holder: Decodable, Equatable {
        let state: String
        let liveness: String?
        let label: String?
        let ageSeconds: Double?
        let reason: String?
        let workload: String?
        let exclusive: Bool?
        let identity: HolderIdentity?
        /// Claim-time metadata from the authority that granted this slot (D-11).
        let workingDirectory: Lenient<String>?
    }
    struct Slot: Decodable, Equatable {
        let id: String
        let state: String
        let holder: Holder?
        let runnerPid: Int32?
    }
    struct Waits: Decodable, Equatable { let recorded: Bool; let tickets: [String]? }
    struct Pool: Decodable, Equatable {
        let id: String
        let poolClass: String
        let owner: String?
        let capacity: Capacity
        let state: String
        let held: Int?
        let unknown: Int?
        let free: Int?
        let slots: [Slot]?
        let members: [String]?
        let waits: Waits
        enum CodingKeys: String, CodingKey {
            case id, poolClass = "class", owner, capacity, state, held, unknown, free, slots, members, waits
        }
    }
    struct Lane: Decodable, Equatable {
        let id: String
        let state: String
        let count: Int?
        let truncated: Bool?
    }
    struct Ticket: Decodable, Equatable {
        let ticket: String
        let lane: String
        let ageSeconds: Double?
        let workload: String?
        let waitsFor: String
        let alsoNeeds: String?
        let admission: String?
        let lanePosition: Int?
        let ahead: Int?
        let state: String
        let liveness: String?
        /// Null from the owner today. Anything but text is carried as nothing rather than guessed at.
        let blocker: Lenient<String>?
        let blockerSource: String?
        /// The waiting process (S-55). The report belongs to shared tooling, so it is never required: one that is
        /// missing, null or not an identity is nothing, and the rest of the ticket decodes as before.
        let identity: Lenient<HolderIdentity>?
        /// The free text the waiting process gave its ticket, the same text a holder's `label` is (B-39). Never required:
        /// one that is missing, null or not text is nothing, and the ticket is still named by `ticket`.
        let label: Lenient<String>?
    }
    struct ResourceWaits: Decodable, Equatable { let lanes: [Lane]; let tickets: [Ticket] }
    let schemaVersion: Int
    let kind: String
    let api: String
    struct Machine: Decodable, Equatable { let installationId: String? }
    struct Capabilities: Decodable, Equatable {
        let uiGateWaiters: Bool?
        let holderWorkingDirectory: Lenient<Bool>?
    }
    let machine: Machine?
    let capabilities: Capabilities?
    let pools: [Pool]
    let resourceWaits: ResourceWaits

    /// Only tickets the gate lists and the observer confirms as live waiters count as evidence.
    var simulatorWait: ResourceRowsContent.SimulatorWait? {
        let gateID = "ui-gate-ios"
        guard capabilities?.uiGateWaiters == true, let host = machine?.installationId, !host.isEmpty,
              let gate = pools.first(where: { $0.id == gateID }), gate.waits.recorded,
              let tickets = gate.waits.tickets else { return nil }
        let waiting = Set(resourceWaits.tickets.lazy
            .filter { $0.waitsFor == gateID && $0.state == "waiting" && $0.liveness == "live" }
            .map(\.ticket))
        let count = waiting.intersection(tickets).count
        return count > 0 ? ResourceRowsContent.SimulatorWait(host: host, count: count) : nil
    }

    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: data)
    }
    var isSupported: Bool { schemaVersion == 1 && kind == Self.kind && api == Self.api }
}

// MARK: - Configuration and command vectors

struct ResourceObservationConfig: Equatable {
    var adapter: URL
    /// Nil leaves the report on the owners' own default locations.
    var leaseRoot: URL? = nil
    var uiGateRoot: URL? = nil
    var config: URL? = nil
    var runners: [RunnerConfiguration]? = nil
    var machine: UUID? = nil
    var boot: UUID? = nil

    private func identity() -> [String] {
        var args: [String] = []
        if let machine { args += ["--machine-id", machine.uuidString.lowercased()] }
        if let boot { args += ["--boot-id", boot.uuidString.lowercased()] }
        return args
    }
    /// The fixed, read-only argument vector of the pool report. Values are paths and numbers.
    func poolArguments(now: Date) -> [String] {
        var args = ["-B", adapter.path, "--mode", "pools", "--now", String(format: "%.3f", now.timeIntervalSince1970)]
        if let leaseRoot { args += ["--lease-root", leaseRoot.path] }
        if let uiGateRoot { args += ["--ui-gate-root", uiGateRoot.path] }
        if let config { args += ["--config", config.path] }
        return args + identity()
    }
}

/// One reading of both reports, as the window and the XPC snapshot carry it.
struct ResourceReading: Codable, Equatable {
    var resources: ResourceRowsContent
    var queues: QueuesContent
    static let notObserved = ResourceReading(resources: .notObserved, queues: .notObserved)
}

protocol ResourceObserving: Sendable { func observe() async -> ResourceReading }

// The observation itself runs the Studio's own reports, so it is the Mac's alone; the iPad (S-89) shares only the
// report and reading types above, which a published reading is built from.
#if os(macOS)
/// Owns the last good copy of each report. A failed read keeps it and says how old it is; it is
/// then last known, never current, and offers no free place. The host calls this from one
/// supervisor task, so it is never entered concurrently.
final class ResourceObservationClient: ResourceObserving, @unchecked Sendable {
    private let config: ResourceObservationConfig
    private let pools: (any PresentationExecutor)?
    private let runnerReplay: [RunnerObservation]
    private let clock: any PresentationClock
    private let monotonic: any MonotonicClock
    private var lastPools: (report: PoolReport, received: UInt64)?
    private var lastRunners: [String: (reading: RunnerObservation, received: UInt64)] = [:]

    init(config: ResourceObservationConfig, pools: (any PresentationExecutor)?,
         runnerReplay: [RunnerObservation] = [], clock: any PresentationClock = SystemPresentationClock(),
         monotonic: any MonotonicClock = SystemMonotonicClock()) {
        self.config = config; self.pools = pools; self.runnerReplay = runnerReplay
        self.clock = clock; self.monotonic = monotonic
    }

    private enum Failure: Error { case unsupported }

    func observe() async -> ResourceReading {
        let received = monotonic.nowNanoseconds()
        func age(_ since: UInt64) -> Int { Int((received >= since ? received - since : 0) / 1_000_000_000) }
        var poolFailure: String?
        if let pools {
            do {
                let report: PoolReport
                do { report = try PoolReport.decode(try await pools.execute(config.poolArguments(now: clock.now()))) }
                guard report.isSupported else { throw Failure.unsupported }
                lastPools = (report, received)
            } catch Failure.unsupported { poolFailure = "schemaUnsupported" } catch { poolFailure = "adapterFailed" }
        } else { poolFailure = "notObserved" }
        let poolAge = poolFailure == nil ? nil : lastPools.map { age($0.received) }
        let resources = ResourceRowsContent(lastPools?.report, failure: poolFailure, ageSeconds: poolAge)
        let readings = config.runners?.map { runner in
            let reading = RunnerObservation.read(runner, clock: clock)
            if reading.reason == nil, reading.publication != nil {
                lastRunners[runner.key] = (reading, received)
            } else if let last = lastRunners[runner.key] {
                let elapsed = age(last.received)
                func advanced(_ seconds: Int?) -> Int? {
                    seconds.map { previous in
                        let (sum, overflow) = previous.addingReportingOverflow(elapsed)
                        return overflow ? Int.max : sum
                    }
                }
                return RunnerObservation(owner: runner.key, publication: last.reading.publication, reason: reading.reason,
                                         ageSeconds: advanced(last.reading.ageSeconds), readError: reading.readError,
                                         lastRedAgeSeconds: advanced(last.reading.lastRedAgeSeconds))
            }
            return reading
        } ?? runnerReplay
        return ResourceReading(resources: resources,
                               queues: QueuesContent(pools: lastPools?.report, poolFailure: poolFailure,
                                                     poolAgeSeconds: poolAge, runners: readings))
    }
}

extension ObserveOptions {
    /// What reads the pools and the queues for these options, or nil when nothing does. A live
    /// observation reads the pool report and any explicitly configured queue source. An
    /// injected Studio snapshot is a replay, so each report then comes only from a file named
    /// beside it and the adapter is never run.
    func resourceClient() -> ResourceObservationClient? {
        let replay = snapshot != nil
        if replay && poolsSnapshot == nil && runnerReplay.isEmpty { return nil }
        let script = adapter ?? ObservationConfig.defaultAdapter
        let pools: (any PresentationExecutor)? = poolsSnapshot.map { SnapshotFileExecutor(file: $0) }
            ?? (replay ? nil : ProcessExecutor(script: script))
        let config = ResourceObservationConfig(adapter: script, leaseRoot: leaseRoot, uiGateRoot: uiGateRoot, config: config,
                                               runners: runners, machine: machine, boot: boot)
        return ResourceObservationClient(config: config, pools: pools, runnerReplay: runnerReplay)
    }
}
#endif
