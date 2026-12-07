import Foundation
import SignalboxCore

// The controller's view of each paired Worker's readiness. It records what a Worker reports and says
// why the Worker may not take new work; it dispatches nothing and changes no Studio capacity. A Worker's
// local admission stays authoritative, so `ready` here means only "reported ready, with nothing in the
// observations contradicting it". Connection alone never produces `ready`.

/// Why a Worker card reads the way it does. `ready` is the only state that accepts new work.
enum WorkerEligibility: String, Codable, Equatable, Sendable, CaseIterable {
    case ready, busy, paused, draining, stale, setupBlocked, unknown
    var acceptsNewWork: Bool { self == .ready }
}

enum WorkerRejection: Error, Equatable, Sendable {
    /// The snapshot names a source machine other than the authenticated peer.
    case sourceMismatch
    /// Core's receiver refused the event (out of order, wrong generation, partial, unsolicited reply).
    case eventRejected
    case registryFull
}

enum WorkerIngest: Equatable, Sendable {
    /// A readiness snapshot was accepted and now backs the Worker's card.
    case recorded
    /// A heartbeat or capabilities frame proved contact only; it says nothing about readiness.
    case contactOnly
    /// Not a readiness input (for example an admission response, which belongs to a later slice).
    case ignored
    case rejected(WorkerRejection)
}

/// The pure rule from a retained report to a card state. No clock and no I/O.
enum WorkerReadinessRule {
    /// Blockers that mean "occupied", not "needs setup".
    static let busyBlockers: Set<ReadinessBlocker> = [.capacityOccupied, .leaseUnavailable]

    struct Verdict: Equatable {
        var state: WorkerEligibility
        var blockers: [ReadinessBlocker]
        /// Lease presentation retained as the admission reason of a busy Worker.
        var lease: LeasePresentation?
        var requirementsMismatched = false
    }

    /// Observations that say a Worker cannot take work whatever it advises. Unknown is never treated as fine.
    static func contradictions(_ report: ReadinessReport, requirements: ReadinessRequirements?) -> [ReadinessBlocker] {
        var found: [ReadinessBlocker] = []
        guard let capabilities = report.capabilities else { return [.capabilitiesUnavailable] }
        if report.runtimeInventoryComplete != true { found.append(.runtimeInventoryIncomplete) }
        if !report.batteryAllowed {
            switch report.externalPower {
            case nil: found.append(.powerUnknown)
            case false: found.append(.externalPowerRequired)
            default: break
            }
        }
        switch report.pressureNormal { case nil: found.append(.pressureUnknown); case false: found.append(.pressure); default: break }
        switch report.awake { case nil: found.append(.presenceUnknown); case false: found.append(.sleeping); default: break }
        if report.executionUserAvailable != true { found.append(.executionUserUnavailable) }
        if let requirements {
            if capabilities.availableStorageBytes < requirements.minimumStorageBytes { found.append(.storageLow) }
            if !environmentMatches(capabilities, requirements) { found.append(.environmentMismatch) }
        }
        return found
    }

    private static func environmentMatches(_ capabilities: WorkerCapabilities, _ requirements: ReadinessRequirements) -> Bool {
        let environment = requirements.environment
        guard capabilities.architecture == environment.architecture,
              capabilities.xcodeVersion == environment.xcodeVersion,
              capabilities.xcodeBuild == environment.xcodeBuild,
              capabilities.allowedWorkKinds.contains(requirements.workKind) else { return false }
        guard let runtime = environment.runtimeIdentifier else { return true }
        return capabilities.simulators.contains {
            $0.runtimeIdentifier == runtime
                && (environment.runtimeBuild == nil || $0.runtimeBuild == environment.runtimeBuild)
                && (environment.modelIdentifier == nil || $0.modelIdentifiers.contains(environment.modelIdentifier!))
        }
    }

    /// Precedence: no report, then stale source, then paused, draining, setup, busy, advice.
    static func classify(_ contact: ReadinessContact, requirements: ReadinessRequirements?) -> Verdict {
        guard let report = contact.report else { return Verdict(state: .unknown, blockers: []) }
        let live = classifyReport(report, match: contact.requirementsMatch, requirements: requirements)
        switch contact.source.status {
        case .current, .empty: return live
        case .stale, .unavailable:
            // The last reported blockers stay visible; the label says they are old.
            return Verdict(state: .stale, blockers: live.blockers, lease: live.lease,
                           requirementsMismatched: live.requirementsMismatched)
        case .partial, .unknown: return Verdict(state: .unknown, blockers: live.blockers)
        }
    }

    static func classifyReport(_ report: ReadinessReport, match: ReadinessRequirementsMatch,
                                       requirements: ReadinessRequirements?) -> Verdict {
        let reported = report.blockers
        if reported.contains(.paused) { return Verdict(state: .paused, blockers: reported) }
        if reported.contains(.draining) { return Verdict(state: .draining, blockers: reported) }
        var setup = reported.filter { !busyBlockers.contains($0) }
        let derived = contradictions(report, requirements: requirements)
        for blocker in derived where !setup.contains(blocker) { setup.append(blocker) }
        let mismatched = match == .mismatched
        if !setup.isEmpty || mismatched {
            return Verdict(state: .setupBlocked, blockers: setup, requirementsMismatched: mismatched)
        }
        let busy = reported.filter { busyBlockers.contains($0) }
        if !busy.isEmpty { return Verdict(state: .busy, blockers: busy, lease: report.lease) }
        switch report.advice {
        case .ready:
            guard match == .matched else { return Verdict(state: .setupBlocked, blockers: [.requirementsUnknown]) }
            guard report.lease == .available else { return Verdict(state: .unknown, blockers: [], lease: report.lease) }
            return Verdict(state: .ready, blockers: [])
        case .blocked: return Verdict(state: .setupBlocked, blockers: [])
        case .unknown: return Verdict(state: .unknown, blockers: [])
        }
    }
}

/// Worker-reported capacity beside the Studio's, never added to it.
struct CapacityGrouping: Codable, Equatable {
    /// The Studio's own simulator places, passed through untouched. Nil when no Studio source is attached.
    let studioPlaces: Int?
    /// Sum of one-slot simulator places Workers report. A Worker's place is its own host's.
    let workerPlaces: Int
    /// Workers contribute no compilation capacity; builds stay on the Studio.
    let compilationPlaces = 0
    init(studioPlaces: Int?, rows: [WorkerCardRow]) {
        self.studioPlaces = studioPlaces
        workerPlaces = rows.reduce(0) { $0 + $1.places.filter { $0.pool == "simulator" }.reduce(0) { $0 + $1.count } }
    }
    private enum CodingKeys: String, CodingKey { case studioPlaces, workerPlaces, compilationPlaces }
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        studioPlaces = try container.decodeIfPresent(Int.self, forKey: .studioPlaces)
        workerPlaces = try container.decode(Int.self, forKey: .workerPlaces)
    }
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(studioPlaces, forKey: .studioPlaces)
        try container.encode(workerPlaces, forKey: .workerPlaces)
        try container.encode(compilationPlaces, forKey: .compilationPlaces)
    }
}

/// One Worker machine card. Public values only.
struct WorkerCardRow: Codable, Equatable, Identifiable {
    struct Place: Codable, Equatable { let pool: String; let count: Int }
    var id: String { host }
    let host: String
    /// A `WorkerEligibility` raw value.
    let state: String
    let acceptsNewWork: Bool
    /// `ReadinessBlocker` raw values, in the order reported. Empty for ready and for "reason not reported".
    let blockers: [String]
    /// A `LeasePresentation` raw value, kept as the admission reason of a busy Worker.
    let lease: String?
    let requirementsMismatched: Bool
    /// What the card showed before it went stale, so an old label never reads as current.
    let lastKnownState: String?
    let ageSeconds: Int?
    /// `external`, `battery` or `unknown`.
    let power: String
    /// Resource groups this host reports (one simulator place on the MacBook).
    let places: [Place]
}

/// What the readiness card renders and what `--capture-format inspector-json` exports.
struct WorkerContent: Codable, Equatable {
    var workers: [WorkerCardRow]
    var capacity: CapacityGrouping
    func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
}

final class WorkerRegistry: @unchecked Sendable {
    static let workerLimit = 64
    private struct Entry { var receiver: ReadinessReceiver? }
    private let lock = NSLock()
    private let clock: any MonotonicClock
    private let requirements: ReadinessRequirements?
    private var entries: [UUID: Entry] = [:]
    /// `requirements` is the controller's own context. Without it no Worker can be `ready`.
    init(clock: any MonotonicClock, requirements: ReadinessRequirements?) {
        self.clock = clock; self.requirements = requirements
    }

    /// Takes a frame the pairing endpoint already accepted for `peer`.
    func receive(_ frame: ControlFrame, from peer: PresentedWorker) -> WorkerIngest {
        lock.lock(); defer { lock.unlock() }
        let key = peer.machine.installationID
        switch frame.operation {
        case .heartbeat, .capabilities:
            guard entries[key] != nil || entries.count < Self.workerLimit else { return .rejected(.registryFull) }
            if entries[key] == nil { entries[key] = Entry(receiver: nil) }
            return .contactOnly
        case .readinessSnapshot(let snapshot):
            // Core requires the caller to bind the source machine to the authenticated peer.
            guard snapshot.event.source.machine == peer.machine else { return .rejected(.sourceMismatch) }
            guard entries[key] != nil || entries.count < Self.workerLimit else { return .rejected(.registryFull) }
            var receiver = entries[key]?.receiver ?? ReadinessReceiver(source: snapshot.event.source)
            guard receiver.receive(snapshot, receivedAtNanoseconds: clock.nowNanoseconds()) else {
                // A rejected event keeps what was known; an unseen Worker still shows as contacted.
                if entries[key] == nil { entries[key] = Entry(receiver: nil) }
                return .rejected(.eventRejected)
            }
            entries[key] = Entry(receiver: receiver)
            return .recorded
        default: return .ignored
        }
    }

    /// The pairing endpoint decides who may speak and whether the frame is acceptable; only then does the
    /// registry see it. An unpaired, revoked or expired peer never reaches the registry.
    func ingest(_ bytes: Data, from peer: PresentedWorker, through endpoint: PairingEndpoint) -> Result<WorkerIngest, PairingRejection> {
        endpoint.receive(bytes, from: peer).map { receive($0, from: peer) }
    }

    /// What dispatch may ask about one Worker: its card state and the capabilities it last reported.
    func readiness(of machine: MachineIdentity) -> (state: WorkerEligibility, capabilities: WorkerCapabilities?) {
        lock.lock(); defer { lock.unlock() }
        guard let receiver = entries[machine.installationID]?.receiver else { return (.unknown, nil) }
        let contact = receiver.contact(clock: clock, requirements: requirements)
        return (WorkerReadinessRule.classify(contact, requirements: requirements).state, contact.report?.capabilities)
    }
    func content(studioPlaces: Int? = nil) -> WorkerContent {
        lock.lock(); defer { lock.unlock() }
        let rows = entries.map { key, entry in row(key, entry) }.sorted { $0.host < $1.host }
        return WorkerContent(workers: rows, capacity: CapacityGrouping(studioPlaces: studioPlaces, rows: rows))
    }

    private func row(_ key: UUID, _ entry: Entry) -> WorkerCardRow {
        let host = String(key.uuidString.lowercased().prefix(8))
        guard let receiver = entry.receiver else {
            return WorkerCardRow(host: host, state: WorkerEligibility.unknown.rawValue, acceptsNewWork: false, blockers: [],
                                 lease: nil, requirementsMismatched: false, lastKnownState: nil, ageSeconds: nil,
                                 power: "unknown", places: [])
        }
        let contact = receiver.contact(clock: clock, requirements: requirements)
        let verdict = WorkerReadinessRule.classify(contact, requirements: requirements)
        var lastKnown: WorkerEligibility?
        if verdict.state == .stale, let report = contact.report {
            // Re-run the rule on the retained report, only to label what was last known.
            lastKnown = WorkerReadinessRule.classifyReport(report, match: contact.requirementsMatch, requirements: requirements).state
        }
        let report = contact.report
        let power: String
        switch report?.externalPower { case true?: power = "external"; case false?: power = "battery"; case nil: power = "unknown" }
        let places = (report?.capabilities?.capacities ?? [])
            .map { WorkerCardRow.Place(pool: $0.poolKind, count: Int($0.count)) }
            .sorted { ($0.pool, $0.count) < ($1.pool, $1.count) }
        return WorkerCardRow(host: host, state: verdict.state.rawValue, acceptsNewWork: verdict.state.acceptsNewWork,
                             blockers: verdict.blockers.map(\.rawValue), lease: verdict.lease?.rawValue,
                             requirementsMismatched: verdict.requirementsMismatched, lastKnownState: lastKnown?.rawValue,
                             ageSeconds: contact.source.ageNanoseconds.map { Int($0 / 1_000_000_000) },
                             power: power, places: places)
    }
}
