import Foundation
import SignalboxCore

// Read-only observation of this Mac's configured pools and merge queues. The pools and legacy
// queues use claude-config's pure reports. Lockkeeper runners are read directly from their fixed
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

// MARK: - Queue-owner report (decoded subset; unknown keys are ignored)

/// The length of a JSON list whose elements this client never shows (an owner's error texts).
struct ListCount: Decodable, Equatable {
    let count: Int
    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        var seen = 0
        while !list.isAtEnd { _ = try list.decode(Ignored.self); seen += 1 }
        count = seen
    }
    private struct Ignored: Decodable { init(from decoder: Decoder) throws {} }
}

struct QueueOwnerReport: Decodable, Equatable {
    static let kind = "queue_owner_observation"
    static let api = "queue-owner-snapshot-v1"
    struct Runner: Decodable, Equatable { let state: String? }
    struct Membership: Decodable, Equatable { let complete: Bool?; let refs: [String: String]? }
    struct Item: Decodable, Equatable {
        let branch: String
        let submittedCommit: String?
        let member: Bool?
        /// The owner's own word. It is never translated, mapped or dropped.
        let state: String?
        let detail: String?
        /// Null from every owner today; only a number is ever a position.
        let position: Lenient<Int>?
    }
    /// Who holds the queue's runner lock (S-72): only its process ID is read. A report without it, or with one that is
    /// not an object holding a number, reads as before.
    struct Authority: Decodable, Equatable { let pid: Int32? }
    struct Publication: Decodable, Equatable {
        let ageSeconds: Double?
        let runner: Runner?
        let authority: Lenient<Authority>?
        let membership: Membership?
        let items: [Item]?
        let errors: ListCount?
    }
    struct Queue: Decodable, Equatable {
        let owner: String
        let state: String
        let reason: String?
        let current: Publication?
        let lastKnown: Publication?
    }
    let schemaVersion: Int
    let kind: String
    let api: String
    let queues: [Queue]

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
    /// The caller's queue-owner descriptors: trusted local configuration that names real paths and
    /// remotes, so it is never bundled, defaulted or discovered. Nil leaves every queue unknown.
    var queueOwners: URL? = nil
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
    /// The fixed, read-only argument vector of the queue report, or nil when no descriptors were
    /// given. It asks for members only and no history: the whole output was over a megabyte.
    func queueArguments(now: Date) -> [String]? {
        guard let queueOwners else { return nil }
        return ["-B", adapter.path, "--mode", "queues", "--now", String(format: "%.3f", now.timeIntervalSince1970),
                "--queue-owners", queueOwners.path, "--queue-history", "0", "--queue-items", "members"] + identity()
    }
}

/// One reading of both reports, as the window and the XPC snapshot carry it.
struct ResourceReading: Codable, Equatable {
    var resources: ResourceRowsContent
    var queues: QueuesContent
    static let notObserved = ResourceReading(resources: .notObserved, queues: .notObserved)
}

protocol ResourceObserving: Sendable { func observe() async -> ResourceReading }

/// Owns the last good copy of each report. A failed read keeps it and says how old it is; it is
/// then last known, never current, and offers no free place. The host calls this from one
/// supervisor task, so it is never entered concurrently.
final class ResourceObservationClient: ResourceObserving, @unchecked Sendable {
    private let config: ResourceObservationConfig
    private let pools: (any PresentationExecutor)?
    private let queues: (any PresentationExecutor)?
    private let runnerReplay: [RunnerObservation]
    private let clock: any PresentationClock
    private let monotonic: any MonotonicClock
    private var lastPools: (report: PoolReport, received: UInt64)?
    private var lastQueues: (report: QueueOwnerReport, received: UInt64)?
    private var lastRunners: [String: (publication: RunnerPublication, age: Int?, received: UInt64)] = [:]

    /// `pools` and `queues` each run one report; nil means that report is not observed at all. A
    /// queue executor with no descriptors to pass (`queueArguments` nil) must ignore its arguments,
    /// which only an injected report file does. A runner replay supplies already-read queues instead.
    init(config: ResourceObservationConfig, pools: (any PresentationExecutor)?, queues: (any PresentationExecutor)?,
         runnerReplay: [RunnerObservation] = [], clock: any PresentationClock = SystemPresentationClock(),
         monotonic: any MonotonicClock = SystemMonotonicClock()) {
        self.config = config; self.pools = pools; self.queues = queues; self.runnerReplay = runnerReplay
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
        if let configuredRunners = config.runners {
            let readings = configuredRunners.map { runner in
                let reading = RunnerObservation.read(runner, clock: clock)
                if reading.reason == nil, let publication = reading.publication {
                    lastRunners[runner.key] = (publication, reading.ageSeconds, received)
                } else if let last = lastRunners[runner.key] {
                    let keptAge = last.age.map { previous in
                        let (sum, overflow) = previous.addingReportingOverflow(age(last.received))
                        return overflow ? Int.max : sum
                    }
                    return RunnerObservation(owner: runner.key, publication: last.publication, reason: reading.reason,
                                             ageSeconds: keptAge, readError: reading.readError)
                }
                return reading
            }
            return ResourceReading(resources: resources,
                                   queues: QueuesContent(pools: lastPools?.report, poolFailure: poolFailure,
                                                         poolAgeSeconds: poolAge, runners: readings))
        }
        if !runnerReplay.isEmpty {
            return ResourceReading(resources: resources,
                                   queues: QueuesContent(pools: lastPools?.report, poolFailure: poolFailure,
                                                         poolAgeSeconds: poolAge, runners: runnerReplay))
        }
        var queueFailure: String?
        if let queues {
            do {
                let report = try QueueOwnerReport.decode(try await queues.execute(config.queueArguments(now: clock.now()) ?? []))
                guard report.isSupported else { throw Failure.unsupported }
                lastQueues = (report, received)
            } catch Failure.unsupported { queueFailure = "schemaUnsupported" } catch { queueFailure = "adapterFailed" }
        } else { queueFailure = QueuesContent.notConfigured }
        let queueAge = queueFailure == nil ? nil : lastQueues.map { age($0.received) }
        return ResourceReading(
            resources: resources,
            queues: QueuesContent(pools: lastPools?.report, poolFailure: poolFailure, poolAgeSeconds: poolAge,
                                  queues: lastQueues?.report, queueFailure: queueFailure, queueAgeSeconds: queueAge))
    }
}

extension ObserveOptions {
    /// What reads the pools and the queues for these options, or nil when nothing does. A live
    /// observation reads the pool report and any explicitly configured queue source. An
    /// injected Studio snapshot is a replay, so each report then comes only from a file named
    /// beside it and the adapter is never run.
    func resourceClient() -> ResourceObservationClient? {
        let replay = snapshot != nil
        if replay && poolsSnapshot == nil && queuesSnapshot == nil && runnerReplay.isEmpty { return nil }
        let script = adapter ?? ObservationConfig.defaultAdapter
        let pools: (any PresentationExecutor)? = poolsSnapshot.map { SnapshotFileExecutor(file: $0) }
            ?? (replay ? nil : ProcessExecutor(script: script))
        let queues: (any PresentationExecutor)? = queuesSnapshot.map { SnapshotFileExecutor(file: $0) }
            ?? (replay || queueOwners == nil ? nil : ProcessExecutor(script: script))
        let config = ResourceObservationConfig(adapter: script, leaseRoot: leaseRoot, uiGateRoot: uiGateRoot, config: config,
                                               queueOwners: queueOwners, runners: runners, machine: machine, boot: boot)
        return ResourceObservationClient(config: config, pools: pools, queues: queues, runnerReplay: runnerReplay)
    }
}
