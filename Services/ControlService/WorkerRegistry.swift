import Foundation
import SignalboxCore

// The controller's view of each paired Worker's readiness. It records what a Worker reports and says
// why the Worker may not take new work; it dispatches nothing and changes no Studio capacity. A Worker's
// local admission stays authoritative, so `ready` here means only "reported ready, with nothing in the
// observations contradicting it". Connection alone never produces `ready`.
// A Worker whose reports arrive over the link listener (S-22) also carries its link's state: `linked`
// while its lanes are open and `lost` once they closed. The link says nothing about readiness; a card
// whose link is lost keeps its last report and its age, turns stale, then unavailable.

/// Why a Worker card reads the way it does. `ready` is the only state that accepts new work.
enum WorkerEligibility: String, Codable, Equatable, Sendable, CaseIterable {
    /// `stale` is a last report 30 seconds old; `unavailable` one a minute old or a source that could not be read.
    case ready, busy, paused, draining, stale, unavailable, setupBlocked, unknown
    var acceptsNewWork: Bool { self == .ready }
}

enum WorkerRejection: Error, Equatable, Sendable {
    /// The snapshot names a source machine other than the authenticated peer.
    case sourceMismatch
    /// Core's receiver refused the event (out of order, wrong generation, partial, unsolicited reply).
    case eventRejected
    case registryFull

    private var name: String {
        switch self {
        case .sourceMismatch: "sourceMismatch"
        case .eventRejected: "eventRejected"
        case .registryFull: "registryFull"
        }
    }
    var code: String { "report." + name }
    var messageKey: String { "worker.reject." + name }
    /// The log entry for a report the registry refused after the pairing endpoint accepted its frame.
    func event(host: String) -> PairingEvent { PairingEvent(host: host, outcome: code, operation: nil, messageKey: messageKey) }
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
            // The last reported blockers stay visible; the label says how old they are.
            return Verdict(state: contact.source.status == .stale ? .stale : .unavailable, blockers: live.blockers, lease: live.lease,
                           requirementsMismatched: live.requirementsMismatched)
        case .partial, .unknown: return Verdict(state: .unknown, blockers: live.blockers)
        }
    }

    static func classifyReport(_ report: ReadinessReport, match: ReadinessRequirementsMatch,
                                       requirements: ReadinessRequirements?) -> Verdict {
        let reported = report.blockers
        if reported.contains(.paused) { return Verdict(state: .paused, blockers: reported) }
        if reported.contains(.draining) { return Verdict(state: .draining, blockers: reported) }
        let setup = reported.filter { !busyBlockers.contains($0) }
        let derived = contradictions(report, requirements: requirements).filter { !reported.contains($0) }
        let mismatched = match == .mismatched
        if !setup.isEmpty || !derived.isEmpty || mismatched {
            // Every reason the Worker gave, in its order, then what this Mac's own reading adds. An
            // occupied or unavailable simulator place stays listed; the state says setup comes first.
            return Verdict(state: .setupBlocked, blockers: reported + derived, requirementsMismatched: mismatched)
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
    /// What the Worker's last report says the machine is, as it sent it. Shown verbatim.
    struct Capabilities: Codable, Equatable {
        let architecture: String
        /// Version and build, as `27.2 (24C101)`.
        let operatingSystem: String
        let xcode: String
    }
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
    /// Absent until a report carries capabilities.
    var capabilities: Capabilities? = nil
    /// `linked` while this Worker's lanes are open on the link listener, `lost` once they closed.
    /// Absent for a Worker no listener has answered: a fixture's Worker claims no link.
    var link: String? = nil
    /// False when this Mac holds no requirements to send, so no Worker can have been told what the
    /// work needs. Present only beside `link`.
    var requirementsSent: Bool? = nil
}

/// What the readiness card renders and what `--capture-format inspector-json` exports.
struct WorkerContent: Codable, Equatable {
    var workers: [WorkerCardRow]
    var capacity: CapacityGrouping
    /// The listener these cards' reports came through, when there was one (S-22). A fixture replay has none.
    var link: LinkContent? = nil
    func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
}

final class WorkerRegistry: @unchecked Sendable {
    static let workerLimit = 64
    private struct Entry {
        var receiver: ReadinessReceiver?
        /// Whether the link listener holds this Worker's lanes open; nil when none ever answered it.
        var link: Bool? = nil
        /// The snapshot request this Mac last sent and has not seen answered.
        var awaiting: UUID? = nil
        var needsContext = false
        /// A current, full reply is required after every link or product change.
        var confirmed = false
    }
    private let lock = NSLock()
    private let clock: any MonotonicClock
    private var requirements: ReadinessRequirements?
    private var productDigest: ArtifactDigest?
    private var entries: [UUID: Entry] = [:]
    /// `requirements` is the controller's own context. Without it no Worker can be `ready`.
    init(clock: any MonotonicClock, requirements: ReadinessRequirements?) {
        self.clock = clock; self.requirements = requirements
    }

    /// Only the local sender supplies verified products. Even two builds for an identical
    /// environment get distinct challenges. Re-reading the same plan leaves a live reply intact.
    func setPreparedProduct(_ plan: ProductPlan?) {
        let unit = plan?.manifest.partition.kind == .simulatorUnit ? plan : nil
        lock.lock(); defer { lock.unlock() }
        guard productDigest != unit?.manifestDigest || (unit == nil && requirements != nil) else { return }
        productDigest = unit?.manifestDigest
        requirements = unit.map {
            ReadinessRequirements(identifier: UUID(), environment: $0.manifest.environment,
                                  workKind: .simulatorUnit, minimumStorageBytes: UInt64($0.totalBytes))
        }
        for key in entries.keys {
            entries[key]?.confirmed = false
            entries[key]?.awaiting = nil
            entries[key]?.needsContext = true
        }
    }

    /// The listener takes the context once it knows this authenticated Worker's source.
    /// A nil requirement explicitly clears the previous product on the other Mac.
    func takeContext(for machine: MachineIdentity) -> ReadinessContext? {
        lock.lock(); defer { lock.unlock() }
        let key = machine.installationID
        guard let entry = entries[key], entry.link == true, entry.needsContext,
              let receiver = entry.receiver else { return nil }
        entries[key]?.needsContext = false
        return ReadinessContext(source: receiver.contact(clock: clock).source.source, requirements: requirements)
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
            // Superseded replies must not consume the current challenge, even when Core
            // still remembers an earlier request. A first unsolicited reply follows the
            // normal rejection path below, retaining contact with an unknown Worker.
            if let entry = entries[key], let reply = snapshot.inReplyTo {
                guard reply == entry.awaiting else { return .rejected(.eventRejected) }
                if let requirements, snapshot.report.requirements != requirements { return .rejected(.eventRejected) }
            }
            var receiver = entries[key]?.receiver ?? ReadinessReceiver(source: snapshot.event.source)
            guard receiver.receive(snapshot, receivedAtNanoseconds: clock.nowNanoseconds()) else {
                // A rejected event keeps what was known; an unseen Worker still shows as contacted.
                if entries[key] == nil { entries[key] = Entry(receiver: nil) }
                return .rejected(.eventRejected)
            }
            var entry = entries[key] ?? Entry(receiver: nil)
            entry.receiver = receiver
            if snapshot.inReplyTo != nil {
                entry.awaiting = nil
                entry.confirmed = entry.link == true && !entry.needsContext && requirements != nil
            }
            entries[key] = entry
            return .recorded
        default: return .ignored
        }
    }

    /// The pairing endpoint decides who may speak and whether the frame is acceptable; only then does the
    /// registry see it. An unpaired or revoked peer never reaches the registry.
    func ingest(_ bytes: Data, from peer: PresentedWorker, through endpoint: PairingEndpoint) -> Result<WorkerIngest, PairingRejection> {
        endpoint.receive(bytes, from: peer).map { receive($0, from: peer) }
    }

    // MARK: The link (S-22)

    /// The listener's word that `machine`'s lanes are open, or that they closed. It changes no report
    /// and no readiness: a linked Worker with no report is still unknown.
    func linked(_ machine: MachineIdentity, _ up: Bool) {
        lock.lock(); defer { lock.unlock() }
        let key = machine.installationID
        guard entries[key] != nil || (up && entries.count < Self.workerLimit) else { return }
        var entry = entries[key] ?? Entry(receiver: nil)
        entry.link = up
        entry.confirmed = false
        entry.awaiting = nil
        entry.needsContext = entry.needsContext || requirements != nil
        entries[key] = entry
    }
    /// The source to name in a snapshot request to `machine`, once one of its reports has said what
    /// that source is; nil before. The reply is accepted only if it echoes `requestID`, and only a
    /// full snapshot can be one (Core's rule).
    func snapshotRequest(to machine: MachineIdentity, requestID: UUID) -> SourceIdentity? {
        lock.lock(); defer { lock.unlock() }
        let key = machine.installationID
        guard var entry = entries[key], var receiver = entry.receiver else { return nil }
        receiver.expectSnapshotResponse(requestID: requestID)
        entry.receiver = receiver; entry.awaiting = requestID
        entries[key] = entry
        return receiver.contact(clock: clock).source.source
    }
    /// True while a snapshot request to `machine` has had no accepted reply.
    func awaitsSnapshot(from machine: MachineIdentity) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return entries[machine.installationID]?.awaiting != nil
    }

    /// Keep the last report visible while waiting, but never offer it to dispatch as ready.
    private func verdict(_ contact: ReadinessContact, entry: Entry) -> WorkerReadinessRule.Verdict {
        let result = WorkerReadinessRule.classify(contact, requirements: requirements)
        if result.state == .ready, entry.link != nil, !entry.confirmed {
            return .init(state: .setupBlocked, blockers: [.requirementsUnknown])
        }
        return result
    }

    /// What dispatch may ask about one Worker: its card state and the capabilities it last reported.
    func prepared(_ digest: ArtifactDigest) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return productDigest == digest
    }

    /// What the owner's readiness route reads after it set a product (S-114): the requirement this Mac now
    /// holds, whether `machine` has given a current full reply to exactly it since, and its card as it reads now.
    struct Answer: Equatable {
        let requirement: UUID?
        let answered: Bool
        let card: WorkerCardRow?
    }
    func answer(of machine: MachineIdentity) -> Answer {
        lock.lock(); defer { lock.unlock() }
        let key = machine.installationID
        guard let entry = entries[key] else { return Answer(requirement: requirements?.identifier, answered: false, card: nil) }
        return Answer(requirement: requirements?.identifier, answered: entry.confirmed && requirements != nil, card: row(key, entry))
    }

    func readiness(of machine: MachineIdentity) -> (state: WorkerEligibility, capabilities: WorkerCapabilities?) {
        lock.lock(); defer { lock.unlock() }
        guard let entry = entries[machine.installationID], let receiver = entry.receiver else { return (.unknown, nil) }
        let contact = receiver.contact(clock: clock, requirements: requirements)
        return (verdict(contact, entry: entry).state, contact.report?.capabilities)
    }
    func content(studioPlaces: Int? = nil) -> WorkerContent {
        lock.lock(); defer { lock.unlock() }
        let rows = entries.map { key, entry in row(key, entry) }.sorted { $0.host < $1.host }
        return WorkerContent(workers: rows, capacity: CapacityGrouping(studioPlaces: studioPlaces, rows: rows))
    }
    /// A linked Worker's card says whether its lanes are open and whether this Mac had requirements to send it.
    private func linked(_ row: WorkerCardRow, _ entry: Entry) -> WorkerCardRow {
        guard let up = entry.link else { return row }
        var row = row
        row.link = up ? "linked" : "lost"
        row.requirementsSent = requirements != nil && !entry.needsContext
        return row
    }

    private func row(_ key: UUID, _ entry: Entry) -> WorkerCardRow {
        let host = String(key.uuidString.lowercased().prefix(8))
        guard let receiver = entry.receiver else {
            return linked(WorkerCardRow(host: host, state: WorkerEligibility.unknown.rawValue, acceptsNewWork: false, blockers: [],
                                        lease: nil, requirementsMismatched: false, lastKnownState: nil, ageSeconds: nil,
                                        power: "unknown", places: []), entry)
        }
        let contact = receiver.contact(clock: clock, requirements: requirements)
        let verdict = verdict(contact, entry: entry)
        var lastKnown: WorkerEligibility?
        if verdict.state == .stale || verdict.state == .unavailable, let report = contact.report {
            // Re-run the rule on the retained report, only to label what was last known.
            lastKnown = WorkerReadinessRule.classifyReport(report, match: contact.requirementsMatch, requirements: requirements).state
        }
        let report = contact.report
        let power: String
        switch report?.externalPower { case true?: power = "external"; case false?: power = "battery"; case nil: power = "unknown" }
        let places = (report?.capabilities?.capacities ?? [])
            .map { WorkerCardRow.Place(pool: $0.poolKind, count: Int($0.count)) }
            .sorted { ($0.pool, $0.count) < ($1.pool, $1.count) }
        let capabilities = report?.capabilities.map {
            WorkerCardRow.Capabilities(architecture: $0.architecture, operatingSystem: $0.operatingSystemVersion + " (" + $0.operatingSystemBuild + ")",
                                       xcode: $0.xcodeVersion + " (" + $0.xcodeBuild + ")")
        }
        return linked(WorkerCardRow(host: host, state: verdict.state.rawValue, acceptsNewWork: verdict.state.acceptsNewWork,
                                    blockers: verdict.blockers.map(\.rawValue), lease: verdict.lease?.rawValue,
                                    requirementsMismatched: verdict.requirementsMismatched, lastKnownState: lastKnown?.rawValue,
                                    ageSeconds: contact.source.ageNanoseconds.map { Int($0 / 1_000_000_000) },
                                    power: power, places: places, capabilities: capabilities), entry)
    }
}
