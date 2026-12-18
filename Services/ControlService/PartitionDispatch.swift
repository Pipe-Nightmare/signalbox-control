import Foundation
import SignalboxCore
// Gives one unit partition one current attempt and keeps what came back from it.
//
// The producer contract is the Studio verifier's whole-plan/residual unit selection (claude-config
// `scripts/PreparedArtifacts`, `verifier-unit-selection-v1`; the Worker-side executor is `UnitExecutor`).
// This file is the controller's side only. It decides whether a partition may be assigned, lets Core's
// `AttemptAuthority` own the generation, and records worker observations against that exact attempt.
// It never builds, compiles, resolves, runs a shell payload, acquires, cancels or releases a lease place:
// local admission stays whatever the Studio's own lease says, and this file only reads what it is told.
//
// What an outcome here proves: one attempt's receipt was bound to its assignment and classified. It does
// not prove the whole plan ran (S-11), that Studio is the only finisher of a gate, a landing, or that a
// remote product can run elsewhere (relocation evidence is supplied by the caller, never inferred).
/// Local trusted state about the repository being verified. Peers never supply it.
struct RepositoryEnrollment: Equatable, Sendable {
    let key: String
    var enabled: Bool
    /// The custom-verifier opt-in has been proven for this repository.
    var proven: Bool
}
/// One partition the controller may assign: the manifest the sender verified byte for byte (S-09).
struct PlannedPartition: Equatable, Sendable {
    let manifest: ArtifactManifest
    let manifestDigest: ArtifactDigest
    init(verified plan: ProductPlan) { manifest = plan.manifest; manifestDigest = plan.manifestDigest }
    init(manifest: ArtifactManifest, digest: ArtifactDigest) { self.manifest = manifest; manifestDigest = digest }
    var identifier: String { manifest.partition.identifier }
}
/// Who would run it, and what the controller currently knows about that Worker.
struct WorkerTarget: Equatable, Sendable {
    let machine: MachineIdentity
    let state: WorkerEligibility
    let capabilities: WorkerCapabilities?
    /// The exact qualified process that will own the attempt (Core requires it).
    let owner: QualifiedProcessIdentity
    let location: ArtifactExecutionLocation
    /// Relocation evidence for a remote target. Never inferred here; absent means `relocationUnverified`.
    let remoteEvidence: ArtifactRemoteEvidence?
}
extension WorkerRegistry {
    /// The target for a paired Worker, taking its readiness and capabilities from what it reported.
    func target(_ machine: MachineIdentity, owner: QualifiedProcessIdentity, location: ArtifactExecutionLocation,
                remoteEvidence: ArtifactRemoteEvidence? = nil) -> WorkerTarget {
        let known = readiness(of: machine)
        return WorkerTarget(machine: machine, state: known.state, capabilities: known.capabilities, owner: owner,
                            location: location, remoteEvidence: remoteEvidence)
    }
}
/// Why an assignment was not made. Nothing was assigned unless the dispatcher says so.
enum DispatchRefusal: Error, Equatable, Sendable {
    case repositoryDisabled, repositoryUnproven
    case unsupportedWorkKind(WorkKind)
    case workerNotReady(WorkerEligibility)
    case capabilitiesUnknown
    case artifact(ArtifactRejection)
    case authority(AttemptRejection)
    case journalFailed, deliveryFailed
    /// After a controller restart nothing is assigned until recovery has reconciled the run's candidate (S-13).
    case recovering(RecoveryBlocker)
    /// The localizable family a person reads (`partition.refusal.<family>`).
    var family: String {
        switch self {
        case .repositoryDisabled: "disabled"
        case .repositoryUnproven: "unproven"
        case .unsupportedWorkKind: "kind"
        case .workerNotReady: "worker"
        case .capabilitiesUnknown: "capabilities"
        case .artifact(let rejection): ProductRefusalReason.eligibility(rejection).family == "remote" ? "remote" : "artifact"
        case .authority(let rejection):
            switch rejection {
            case .workerBusy, .workerUnavailable, .workerQuarantined: "busy"
            case .retryNotAllowed, .generationNotIncreasing, .duplicateAssignment, .staleAttempt: "retry"
            case .admissionStopped: "stopped"
            default: "authority"
            }
        case .journalFailed: "journal"
        case .deliveryFailed: "delivery"
        case .recovering(let blocker): blocker == .candidateChanged ? "candidate" : "recovering"
        }
    }
    /// Raw detail for the exact reason, shown beside the localized family.
    var detail: String {
        switch self {
        case .unsupportedWorkKind(let kind): kind.rawValue
        case .workerNotReady(let state): state.rawValue
        case .artifact(let rejection): rejection.rawValue
        case .authority(let rejection): rejection.rawValue
        case .recovering(let blocker): blocker.rawValue
        default: family
        }
    }
}
enum CollectionRefusal: Error, Equatable, Sendable {
    case unsupportedVersion, unknownAttempt
    /// The receipt names an older generation than the partition's current attempt.
    case staleAttempt
    case alreadyFinished, notRunning, wrongOwner
    case manifestMismatch, candidateMismatch, planMismatch, configurationMismatch, environmentMismatch
    case authority(AttemptRejection)
    /// The result could not be written to the attempt journal, so it was not accepted (S-13).
    case journalFailed
    var family: String {
        switch self {
        case .journalFailed: "unrecorded"
        case .staleAttempt: "stale"
        case .wrongOwner: "owner"
        case .alreadyFinished, .notRunning, .unknownAttempt: "finished"
        case .unsupportedVersion: "authority"
        case .manifestMismatch, .candidateMismatch, .planMismatch, .configurationMismatch, .environmentMismatch: "binding"
        case .authority: "authority"
        }
    }
    var detail: String {
        if case .authority(let rejection) = self { return rejection.rawValue }
        return String(describing: self)
    }
}
enum EventRefusal: Error, Equatable, Sendable {
    case unknownAttempt, notCurrent, wrongOwner, notActive, notAssigned
    case notRemote, transferInvalid, transferIncomplete, malformedAdmission, notAdmitted
    case authority(AttemptRejection)
    /// The observation could not be written to the attempt journal, so it was not applied (S-13).
    case journalFailed
}
/// The Studio's own lease admission, or a Worker's local admission, as last observed. Read only.
struct PartitionAdmission: Equatable, Codable, Sendable {
    /// Core's admission state; the service's own open/draining `AdmissionState` shares the name in this module.
    let state: SignalboxCore.AdmissionState
    let ticket: UUID?
    let order: UInt64?
    let position: UInt64?
    init(state: SignalboxCore.AdmissionState, ticket: UUID? = nil, order: UInt64? = nil, position: UInt64? = nil) {
        self.state = state; self.ticket = ticket; self.order = order; self.position = position
    }
}
enum PartitionEvent: Equatable, Sendable {
    /// Remote only: product bytes the transport consumed.
    case transfer(sent: Int, total: Int)
    case admission(PartitionAdmission)
    case started
    case renewed
    case cleanup(confirmed: Bool)
}
/// Where an attempt stands, in the words a person reads (`partition.stage.<raw>`). A stage never says more
/// than Core's attempt phase and the observations allow: `running` only exists after Core started the attempt.
enum PartitionStage: String, Codable, CaseIterable, Sendable {
    case refused, assigned, transferring, waitingAdmission, admitted, running
    case executed, failed, zeroTests, allSkipped, unreadable
    case neverStarted, expired, disconnected, invalidated, controllerChanged
}
enum OutcomeKind: String, Codable, CaseIterable, Sendable {
    case executed, failed, zeroTests, allSkipped, missing, unparseable
    var stage: PartitionStage {
        switch self {
        case .executed: .executed
        case .failed: .failed
        case .zeroTests: .zeroTests
        case .allSkipped: .allSkipped
        case .missing, .unparseable: .unreadable
        }
    }
    /// What Core is told. Only an executed run with no failures is a completion marker; everything else
    /// that is not a genuine failure is inconclusive, so it can never be mistaken for success.
    var authority: AttemptOutcome {
        switch self {
        case .executed: .succeeded
        case .failed: .testFailed
        default: .infrastructureInconclusive
        }
    }
}
/// The identities that tie one collected outcome to exactly one attempt, product and candidate.
struct EvidenceIdentity: Codable, Equatable, Sendable {
    let run: String
    let partition: String
    let generation: UInt64
    let owner: String
    let manifestDigest: String
    let candidateTree: String
    let plan: String
    let configuration: String
    let bundlePaths: [String]
    var reference: String { "\(run.prefix(8))/\(partition)#\(generation)" }
}
struct CollectedOutcome: Codable, Equatable, Sendable {
    let kind: OutcomeKind
    let passed: Int
    let failed: Int
    let skipped: Int
    let evidence: EvidenceIdentity
}
struct PartitionAssignment: Equatable, Sendable {
    let assignment: AttemptAssignment
    let location: ArtifactExecutionLocation
}
/// Delivery seam. The Worker endpoint (Worker S-06/S-07) is constructed independently of this slice, so the
/// controller talks to a protocol and tests and replays supply fakes. `journal` runs before `deliver`.
protocol PartitionEndpoint: AnyObject {
    func order(for assignment: AttemptAssignment) -> JournaledOrder?
    func journal(_ assignment: AttemptAssignment) throws
    func deliver(_ assignment: AttemptAssignment, partition: PlannedPartition, location: ArtifactExecutionLocation) throws
}
extension PartitionEndpoint {
    func order(for assignment: AttemptAssignment) -> JournaledOrder? { nil }
}
// MARK: - Presentation values
struct PartitionRow: Codable, Equatable, Identifiable {
    struct Evidence: Codable, Equatable {
        let reference: String
        let manifestDigest: String
        let owner: String
        let bundles: [String]
    }
    struct Notice: Codable, Equatable { let family: String; let detail: String }
    var id: String { partition }
    let partition: String
    let location: String
    let host: String
    let candidate: String
    let plan: String
    let configuration: String
    let manifestDigest: String
    let generation: UInt64
    let earlierGenerations: [UInt64]
    let stage: String
    let phase: String
    let admission: String?
    var admissionTicket: UUID? = nil
    let admissionOrder: UInt64?
    let admissionPosition: UInt64?
    let transferSent: Int?
    let transferTotal: Int?
    let holdsStudioSimulator: Bool
    /// True for a Studio-run attempt that was granted the Studio's place, has ended, and whose cleanup nobody has
    /// confirmed (B-02): whether the place is free is not known, so the row claims neither a hold nor none.
    var holdUnconfirmed = false
    let cleanup: String
    let passed: Int?
    let failed: Int?
    let skipped: Int?
    let evidence: Evidence?
    /// The latest thing the dispatcher refused for this partition, if it is newer than the attempt.
    let notice: Notice?
}
struct PartitionContent: Codable, Equatable {
    var label = "synthetic fixture"
    var rows: [PartitionRow]
    var studioSimulatorsHeld: Int
    var fullGateProof = false
    var remoteExecutionProven = false
    /// Present only for a dispatcher restored after a controller restart (S-13).
    var recovery: RecoveryContent? = nil
    func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
}
// MARK: - Planning
struct SelectedPartition: Equatable, Sendable {
    let partition: ArtifactPartition
    let expectedTests: [ResultTestIdentity]
}
struct PartitionSelection: Equatable, Sendable {
    let carved: [SelectedPartition]
    /// The residual keeps everything not carved, so a test added later runs somewhere. Nil when nothing is left.
    let residual: SelectedPartition?
}
enum PlanRefusal: Error, Equatable, Sendable {
    case emptyUniverse, duplicateTest(String), emptyCarve(String), duplicatePartition(String)
    case overlappingTest(String), unknownTest(String), reservedIdentifier
}
enum PartitionPlanner {
    static let residualIdentifier = "unit-residual"
    /// A test's whole suite as the verifier's carve names it: the bundle's name plus the test identifier's
    /// second-to-last `/` component, its class. Nil when either is missing (`byPath` is bundle path to name).
    static func suite(of test: ResultTestIdentity, byPath: [String: String]) -> String? {
        let parts = test.testIdentifier.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2, !parts[parts.count - 2].isEmpty, !parts[parts.count - 1].isEmpty,
              let bundle = byPath[test.bundlePath] else { return nil }
        return bundle + "/" + parts[parts.count - 2]
    }
    /// The one carve the Studio verifier exports and the Worker runs. Both take a carved partition only as whole
    /// `Bundle/Class` suites, the `-only-testing:` selectors (claude-config `UNIT-EXECUTION.md`, Worker `validSuite`),
    /// so the carved partition names those suites, sorted. Its expected tests and the residual's exclusions stay
    /// the individual tests, which Core judges one by one (B-19). `names` is bundle name to bundle path.
    static func select(universe: [ResultTestIdentity], identifier: String, suites: [String], names: [String: String])
        -> Result<PartitionSelection, PlanRefusal> {
        let byPath = Dictionary(names.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let wanted = Set(suites)
        guard wanted.count == suites.count else { return .failure(.overlappingTest(identifier)) }
        var members: [String] = [], found: Set<String> = []
        for test in universe {
            guard let suite = suite(of: test, byPath: byPath), wanted.contains(suite) else { continue }
            members.append(test.testIdentifier)
            found.insert(suite)
        }
        if let absent = wanted.subtracting(found).sorted().first, !members.isEmpty { return .failure(.unknownTest(absent)) }
        switch select(universe: universe, carve: [(identifier, members)]) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let selection):
            let carved = selection.carved[0]
            let partition = ArtifactPartition(identifier: identifier, kind: carved.partition.kind,
                                              bundlePaths: carved.partition.bundlePaths, testIdentifiers: wanted.sorted())
            return .success(PartitionSelection(carved: [SelectedPartition(partition: partition, expectedTests: carved.expectedTests)],
                                               residual: selection.residual))
        }
    }
    /// Splits the discovered tests into explicit carved partitions plus one residual that excludes exactly them.
    static func select(universe: [ResultTestIdentity], carve: [(identifier: String, tests: [String])])
        -> Result<PartitionSelection, PlanRefusal> {
        guard !universe.isEmpty else { return .failure(.emptyUniverse) }
        var byIdentifier: [String: ResultTestIdentity] = [:]
        for test in universe {
            guard byIdentifier.updateValue(test, forKey: test.testIdentifier) == nil else { return .failure(.duplicateTest(test.testIdentifier)) }
        }
        var claimed: Set<String> = [], names: Set<String> = [residualIdentifier]
        var carved: [SelectedPartition] = []
        for request in carve {
            guard request.identifier != residualIdentifier else { return .failure(.reservedIdentifier) }
            guard names.insert(request.identifier).inserted else { return .failure(.duplicatePartition(request.identifier)) }
            guard !request.tests.isEmpty else { return .failure(.emptyCarve(request.identifier)) }
            var members: [ResultTestIdentity] = []
            for id in request.tests {
                guard let test = byIdentifier[id] else { return .failure(.unknownTest(id)) }
                guard claimed.insert(id).inserted else { return .failure(.overlappingTest(id)) }
                members.append(test)
            }
            carved.append(SelectedPartition(
                partition: ArtifactPartition(identifier: request.identifier, kind: .simulatorUnit,
                                             bundlePaths: Array(Set(members.map(\.bundlePath))).sorted(),
                                             testIdentifiers: request.tests),
                expectedTests: members))
        }
        let rest = universe.filter { !claimed.contains($0.testIdentifier) }
        let residual = rest.isEmpty ? nil : SelectedPartition(
            partition: ArtifactPartition(identifier: residualIdentifier, kind: .simulatorUnit,
                                         bundlePaths: Array(Set(rest.map(\.bundlePath))).sorted(), testIdentifiers: [],
                                         excludedTestIdentifiers: claimed.sorted(), isResidual: true),
            expectedTests: rest)
        return .success(PartitionSelection(carved: carved, residual: residual))
    }
}
// MARK: - Recovery seams (S-13)
/// What a journaled attempt was assigned and what it returned, as `Recovery` read it back.
struct RestoredAttempt: Equatable, Sendable {
    let assignment: AttemptAssignment
    let partition: PlannedPartition
    let location: ArtifactExecutionLocation
    var outcome: CollectedOutcome?
    var receipt: ResultReceipt?
}
/// One attempt with Core's own record of it.
struct AttemptAccount: Equatable, Sendable {
    let assignment: AttemptAssignment
    let location: ArtifactExecutionLocation
    let host: String
    let candidateTree: String
    let record: AttemptRecord
    let stage: PartitionStage
    let outcome: CollectedOutcome?
    /// No later generation of the same partition exists.
    let isCurrent: Bool
}
// MARK: - Dispatcher
/// One run's partitions. Core's `AttemptAuthority` owns generations, fencing and expiry; this class only
/// adds the controller's own rules (what may be assigned) and keeps what each attempt reported.
final class PartitionDispatcher: @unchecked Sendable {
    /// The refusal a Worker sends for an attempt that ended after its test process was launched (B-31).
    static let endedInconclusive = "inconclusive"
    private struct Entry {
        let assignment: AttemptAssignment
        let partition: PlannedPartition
        let location: ArtifactExecutionLocation
        let host: String
        var transferSent: Int?
        var transferTotal: Int?
        var admission: PartitionAdmission?
        var outcome: CollectedOutcome?
        var receipt: ResultReceipt?
    }
    private struct Recorded { let notice: PartitionRow.Notice; let entriesAtTheTime: Int }
    private let lock = NSLock()
    private let clock: any MonotonicClock
    private let endpoint: (any PartitionEndpoint)?
    private let run: RunIdentity
    private var authority: AttemptAuthority
    private var enrollment: RepositoryEnrollment
    private var entries: [Entry] = []
    private var notices: [String: Recorded] = [:]
    private var partitions: [String: PlannedPartition] = [:]
    /// Where every accepted authority event is written before it counts (S-13). Nil keeps everything in memory.
    private let journal: AttemptJournal?
    private var hold: RecoveryHold?
    /// A new run. With a journal, the run is opened in it first; a journal that already holds a run is refused,
    /// because that run is recovered (`Recovery.restart`), never started over.
    init(run: RunIdentity, enrollment: RepositoryEnrollment, clock: any MonotonicClock, endpoint: any PartitionEndpoint,
         policy: AttemptPolicy = AttemptPolicy(), journal: AttemptJournal? = nil) throws {
        self.run = run; self.enrollment = enrollment; self.clock = clock; self.endpoint = endpoint; self.journal = journal
        authority = try AttemptAuthority(controller: run.controller, policy: policy)
        try journal?.open(JournalHeader(controller: run.controller, runID: run.runID, policy: policy))
    }
    /// The same run after a controller restart: Core's authority as the journal replays it, what each journaled
    /// attempt was assigned and returned, and a hold that assigns nothing until the candidate is reconciled.
    init(restoring run: RunIdentity, authority: AttemptAuthority, attempts: [RestoredAttempt], enrollment: RepositoryEnrollment,
         clock: any MonotonicClock, endpoint: (any PartitionEndpoint)?, journal: AttemptJournal) {
        self.run = run; self.enrollment = enrollment; self.clock = clock; self.endpoint = endpoint; self.journal = journal
        self.authority = authority
        hold = .candidateUnknown
        for attempt in attempts {
            entries.append(Entry(assignment: attempt.assignment, partition: attempt.partition, location: attempt.location,
                                 host: Self.host(attempt.assignment.owner.machine), outcome: attempt.outcome, receipt: attempt.receipt))
            partitions[attempt.partition.identifier] = attempt.partition
        }
    }
    private static func host(_ machine: MachineIdentity) -> String { String(machine.installationID.uuidString.lowercased().prefix(8)) }
    private enum Step { case applied, rejected(AttemptRejection), unrecorded }
    /// Decides on a copy, journals, then commits: nothing Core accepted is ever held only in memory, and an event
    /// that could not be journaled did not happen. A refused event and a tick are not journaled, except that a
    /// moment at which time alone ended an attempt is kept, so the journal replays to the same ending.
    private func step(_ action: AttemptAction, entry: ((AttemptEvent) -> JournalEntry)? = nil) -> Step {
        let event = AttemptEvent(atNanoseconds: clock.nowNanoseconds(), action: action)
        var trial = authority
        let rejection = trial.apply(event).rejection
        if let journal {
            if rejection == nil, action != .tick {
                do { try journal.append(entry?(event) ?? .event(event)) } catch { return .unrecorded }
            } else if trial.snapshot.attempts != authority.snapshot.attempts {
                // If this cannot be written the attempt is still ended at recovery, by the restart itself.
                try? journal.append(.event(AttemptEvent(atNanoseconds: event.atNanoseconds, action: .tick)))
            }
        }
        authority = trial
        return rejection.map(Step.rejected) ?? .applied
    }
    private func settle(_ step: Step) -> Result<Void, EventRefusal> {
        switch step {
        case .applied: .success(())
        case .rejected(let rejection): .failure(.authority(rejection))
        case .unrecorded: .failure(.journalFailed)
        }
    }
    func setEnrollment(_ value: RepositoryEnrollment) { lock.lock(); enrollment = value; lock.unlock() }
    /// Set by `Recovery`: nothing is assigned until the run's candidate is reconciled, and then only for it.
    func setHold(_ value: RecoveryHold?) { lock.lock(); hold = value; lock.unlock() }
    /// A Worker (or the Studio's own execution identity) was heard from; Core needs this before an assignment.
    func contact(_ machine: MachineIdentity) {
        lock.lock(); defer { lock.unlock() }
        _ = step(.heartbeat(machine))
    }
    /// The transport lost a Worker. Core ends its active attempts as inconclusive and quarantines it.
    @discardableResult func lost(_ machine: MachineIdentity) -> Result<Void, EventRefusal> {
        lock.lock(); defer { lock.unlock() }
        return settle(step(.disconnect(machine)))
    }
    /// Asks Core to release a quarantined Worker. Core refuses unless it was heard from recently and none of
    /// its attempts still has unconfirmed cleanup; nothing here stops a process or frees a claim.
    func reconcile(_ machine: MachineIdentity) -> Result<Void, EventRefusal> {
        lock.lock(); defer { lock.unlock() }
        return settle(step(.reconcile(machine)))
    }
    /// Pausing or draining closes admission only. Running attempts are not cancelled, and it survives a restart.
    @discardableResult func setAdmission(_ mode: AttemptAdmission) -> Result<Void, EventRefusal> {
        lock.lock(); defer { lock.unlock() }
        return settle(step(.admission(mode)))
    }
    // MARK: Assigning
    func dispatch(_ planned: PlannedPartition, to target: WorkerTarget,
                  via route: (any PartitionEndpoint)? = nil) -> Result<PartitionAssignment, DispatchRefusal> {
        lock.lock(); defer { lock.unlock() }
        let id = planned.identifier
        func refuse(_ reason: DispatchRefusal) -> Result<PartitionAssignment, DispatchRefusal> {
            notices[id] = Recorded(notice: .init(family: reason.family, detail: reason.detail), entriesAtTheTime: count(id))
            partitions[id] = partitions[id] ?? planned
            return .failure(reason)
        }
        // A restarted service has no default endpoint. The listener supplies
        // one for this assignment only, after validating the new connection.
        guard let endpoint = route ?? self.endpoint else { return refuse(.deliveryFailed) }
        switch hold {
        case .candidateUnknown?: return refuse(.recovering(.candidateUnknown))
        case .candidateChanged?: return refuse(.recovering(.candidateChanged))
        case .candidate(let tree)? where planned.manifest.candidateTree != tree: return refuse(.recovering(.candidateChanged))
        default: break
        }
        guard enrollment.enabled else { return refuse(.repositoryDisabled) }
        guard enrollment.proven else { return refuse(.repositoryUnproven) }
        // Only the unit profile exists. UI, pointer and device work are never assigned from here.
        guard planned.manifest.partition.kind == .simulatorUnit else { return refuse(.unsupportedWorkKind(planned.manifest.partition.kind)) }
        guard target.state.acceptsNewWork else { return refuse(.workerNotReady(target.state)) }
        guard let capabilities = target.capabilities else { return refuse(.capabilitiesUnknown) }
        let manifest = planned.manifest
        let request = ArtifactEligibilityRequest(manifestDigest: planned.manifestDigest, candidateTree: manifest.candidateTree,
            plan: manifest.plan, configuration: manifest.configuration, partition: manifest.partition,
            environment: manifest.environment, location: target.location, remoteEvidence: target.remoteEvidence)
        // The sender verified the bytes against the manifest (S-09), so the declared entries are the inventory.
        guard let eligibility = try? ArtifactEligibilityPolicy.evaluate(manifest: manifest, inventory: manifest.entries,
                                                                        request: request, capabilities: capabilities)
        else { return refuse(.artifact(.invalidManifest)) }
        if let rejection = eligibility.rejection { return refuse(.artifact(rejection)) }
        let generation = (authority.snapshot.attempts.filter {
            $0.assignment.identity.run.runID == run.runID && $0.assignment.identity.partitionID == id
        }.map(\.assignment.identity.generation).max() ?? 0) + 1
        let assignment = AttemptAssignment(identity: AttemptIdentity(run: run, partitionID: id, generation: generation), owner: target.owner)
        let placement = JournaledPlacement(manifest: manifest, manifestDigest: planned.manifestDigest,
            location: target.location, wireOrder: endpoint.order(for: assignment))
        switch step(.assign(assignment), entry: { .assigned($0, placement) }) {
        case .rejected(let rejection): return refuse(.authority(rejection))
        case .unrecorded: return refuse(.journalFailed)
        case .applied: break
        }
        entries.append(Entry(assignment: assignment, partition: planned, location: target.location, host: Self.host(target.machine)))
        partitions[id] = planned
        notices[id] = nil
        // Core has the assignment and the attempt journal holds it; the endpoint journals before anything leaves.
        // A failure ends it as never started.
        do { try endpoint.journal(assignment) } catch { return abandon(assignment, .journalFailed, id) }
        do { try endpoint.deliver(assignment, partition: planned, location: target.location) }
        catch { return abandon(assignment, .deliveryFailed, id) }
        return .success(PartitionAssignment(assignment: assignment, location: target.location))
    }
    private func abandon(_ assignment: AttemptAssignment, _ reason: DispatchRefusal, _ id: String) -> Result<PartitionAssignment, DispatchRefusal> {
        _ = step(.complete(assignment.identity, .neverStarted))
        notices[id] = Recorded(notice: .init(family: reason.family, detail: reason.detail), entriesAtTheTime: count(id))
        return .failure(reason)
    }
    // MARK: Observing the attempt
    func observe(_ event: PartitionEvent, attempt identity: AttemptIdentity, from owner: QualifiedProcessIdentity) -> Result<Void, EventRefusal> {
        lock.lock(); defer { lock.unlock() }
        _ = step(.tick)
        guard let index = entries.firstIndex(where: { $0.assignment.identity == identity }) else { return .failure(.unknownAttempt) }
        guard entries[index].assignment.owner == owner else { return .failure(.wrongOwner) }
        if case .cleanup(let confirmed) = event {
            // Cleanup of an old generation is welcome; it can never regain result authority.
            let action: AttemptAction = confirmed ? .cleanupConfirmed(identity, owner) : .cleanupUnconfirmed(identity)
            return settle(step(action))
        }
        guard isCurrent(identity) else { return .failure(.notCurrent) }
        guard let record = record(identity), record.isActive else { return .failure(.notActive) }
        switch event {
        case .renewed:
            if case .failure(let refusal) = settle(step(.renew(identity))) { return .failure(refusal) }
        case .transfer(let sent, let total):
            guard entries[index].location == .remote else { return .failure(.notRemote) }
            guard record.phase == .assigned else { return .failure(.notAssigned) }
            guard total > 0, sent >= 0, sent <= total, sent >= (entries[index].transferSent ?? 0),
                  entries[index].transferTotal == nil || entries[index].transferTotal == total else { return .failure(.transferInvalid) }
            entries[index].transferSent = sent; entries[index].transferTotal = total
        case .admission(let admission):
            guard record.phase == .assigned else { return .failure(.notAssigned) }
            switch admission.state {
            case .waiting: guard admission.ticket != nil, admission.order != nil, admission.position != nil else { return .failure(.malformedAdmission) }
            case .admitted: guard admission.ticket != nil else { return .failure(.malformedAdmission) }
            default: break
            }
            entries[index].admission = admission
            // A refused or cancelled reservation means it never started; a quarantined place fences the attempt.
            switch admission.state {
            case .refused, .cancelled: if case .unrecorded = step(.complete(identity, .neverStarted)) { return .failure(.journalFailed) }
            case .quarantined: if case .unrecorded = step(.invalidate(identity)) { return .failure(.journalFailed) }
            default: break
            }
        case .started:
            guard record.phase == .assigned else { return .failure(.authority(.alreadyRunning)) }
            guard entries[index].admission?.state == .admitted else { return .failure(.notAdmitted) }
            if entries[index].location == .remote {
                guard let sent = entries[index].transferSent, sent == entries[index].transferTotal else { return .failure(.transferIncomplete) }
            }
            if case .failure(let refusal) = settle(step(.start(identity))) { return .failure(refusal) }
        case .cleanup: break
        }
        return .success(())
    }
    /// The Worker ended an ordered remote attempt before any test ran and said why (Core B-04's `attemptRefused`, B-27).
    /// No evidence will follow, so the attempt ends here as never started instead of being renewed until its
    /// deadline, the refusal stays readable on the partition, and the Worker's word on cleanup is recorded: confirmed
    /// frees its place, unconfirmed quarantines it, as for any other attempt.
    ///
    /// B-31: the Worker also sends it, with the refusal `inconclusive`, for an attempt that ended after its test process
    /// was launched and will send no evidence (signalbox-worker B-28). That attempt may have run tests, so it ends as
    /// infrastructure-inconclusive, from assigned or running, and never as a pass, a failure or never-started.
    func refused(_ report: AttemptRefusalReport, from owner: QualifiedProcessIdentity) -> Result<Void, EventRefusal> {
        lock.lock(); defer { lock.unlock() }
        _ = step(.tick)
        let identity = report.attempt
        let launched = report.refusal == Self.endedInconclusive
        guard let index = entries.firstIndex(where: { $0.assignment.identity == identity }) else { return .failure(.unknownAttempt) }
        guard entries[index].assignment.owner == owner else { return .failure(.wrongOwner) }
        guard entries[index].location == .remote else { return .failure(.notRemote) }
        guard isCurrent(identity) else { return .failure(.notCurrent) }
        guard let record = record(identity), record.isActive else { return .failure(.notActive) }
        if launched {
            guard record.phase == .assigned || record.phase == .running else { return .failure(.authority(.alreadyRunning)) }
        } else {
            guard record.phase == .assigned else { return .failure(.authority(.alreadyRunning)) }
            guard entries[index].admission?.state == .admitted else { return .failure(.notAdmitted) }
        }
        if case .failure(let refusal) = settle(step(.complete(identity, launched ? .infrastructureInconclusive : .neverStarted))) {
            return .failure(refusal)
        }
        let id = identity.partitionID
        let detail = [report.refusal, report.adapterRefusal, report.detail].compactMap { $0 }.joined(separator: ": ")
        notices[id] = Recorded(notice: .init(family: launched ? Self.endedInconclusive : "refused", detail: detail), entriesAtTheTime: count(id))
        return settle(step(report.cleanupConfirmed ? .cleanupConfirmed(identity, owner) : .cleanupUnconfirmed(identity)))
    }
    // MARK: Collecting
    /// Binds a receipt to the one attempt it names. The classification is this attempt's, never a gate verdict.
    func collect(_ receipt: ResultReceipt) -> Result<CollectedOutcome, CollectionRefusal> {
        lock.lock(); defer { lock.unlock() }
        _ = step(.tick)
        let id = receipt.attempt.partitionID
        func refuse(_ reason: CollectionRefusal) -> Result<CollectedOutcome, CollectionRefusal> {
            if entries.contains(where: { $0.assignment.identity.partitionID == id }) {
                notices[id] = Recorded(notice: .init(family: reason.family, detail: reason.detail), entriesAtTheTime: count(id))
            }
            return .failure(reason)
        }
        guard receipt.version == 1 else { return refuse(.unsupportedVersion) }
        guard let index = entries.firstIndex(where: { $0.assignment.identity == receipt.attempt }) else { return refuse(.unknownAttempt) }
        guard isCurrent(receipt.attempt) else { return refuse(.staleAttempt) }
        guard let record = record(receipt.attempt), record.isActive else { return refuse(.alreadyFinished) }
        guard record.phase == .running else { return refuse(.notRunning) }
        let entry = entries[index], manifest = entry.partition.manifest
        guard receipt.owner == entry.assignment.owner else { return refuse(.wrongOwner) }
        guard receipt.manifestDigest == entry.partition.manifestDigest else { return refuse(.manifestMismatch) }
        guard receipt.candidateTree == manifest.candidateTree else { return refuse(.candidateMismatch) }
        guard receipt.plan == manifest.plan else { return refuse(.planMismatch) }
        guard receipt.configuration == manifest.configuration else { return refuse(.configurationMismatch) }
        guard receipt.environment == manifest.environment else { return refuse(.environmentMismatch) }
        let failed = receipt.tests.filter { $0.outcome == .failed }.count
        let skipped = receipt.tests.filter { $0.outcome == .skipped }.count
        let passed = receipt.tests.count - failed - skipped
        let kind: OutcomeKind
        switch receipt.parseState {
        case .missing: kind = .missing
        case .unparseable: kind = .unparseable
        case .parsed:
            if receipt.tests.isEmpty { kind = .zeroTests }
            else if failed > 0 { kind = .failed }
            else if passed == 0 { kind = .allSkipped }
            else { kind = .executed }
        }
        let outcome = CollectedOutcome(kind: kind, passed: passed, failed: failed, skipped: skipped, evidence: EvidenceIdentity(
            run: receipt.attempt.run.runID.uuidString.lowercased(), partition: id, generation: receipt.attempt.generation,
            owner: "\(receipt.owner.processID)@\(receipt.owner.startNanoseconds)",
            manifestDigest: String(receipt.manifestDigest.sha256.prefix(12)), candidateTree: receipt.candidateTree,
            plan: receipt.plan, configuration: receipt.configuration, bundlePaths: receipt.bundlePaths))
        // The outcome and its receipt are journaled with the completion, so a failure is never forgotten by a restart.
        switch step(.complete(receipt.attempt, kind.authority), entry: { .collected($0, outcome, receipt) }) {
        case .rejected(let rejection): return refuse(.authority(rejection))
        case .unrecorded: return refuse(.journalFailed)
        case .applied: break
        }
        entries[index].outcome = outcome; entries[index].receipt = receipt
        notices[id] = nil
        return .success(outcome)
    }
    /// The receipt retained for exactly this attempt, for the aggregate step (S-11) to validate against raw evidence.
    func receipt(for attempt: AttemptIdentity) -> ResultReceipt? {
        lock.lock(); defer { lock.unlock() }
        return entries.first { $0.assignment.identity == attempt }?.receipt
    }
    /// Core's own reading of the attempts, for consumers that must validate against the same authority.
    func snapshot() -> AttemptSnapshot {
        lock.lock(); defer { lock.unlock() }
        _ = step(.tick)
        return authority.snapshot
    }
    /// Every attempt this run ever assigned, oldest first, with Core's record of it. Recovery reads this to say
    /// which results are kept, which partitions need a new attempt and which claims are still uncertain.
    func accounts() -> [AttemptAccount] {
        lock.lock(); defer { lock.unlock() }
        _ = step(.tick)
        return entries.compactMap { entry in
            record(entry.assignment.identity).map {
                AttemptAccount(assignment: entry.assignment, location: entry.location, host: entry.host,
                               candidateTree: entry.partition.manifest.candidateTree, record: $0, stage: stage(entry, $0),
                               outcome: entry.outcome, isCurrent: isCurrent(entry.assignment.identity))
            }
        }
    }
    func currentAttempt(of partition: String) -> AttemptIdentity? {
        lock.lock(); defer { lock.unlock() }
        return entries.last { $0.assignment.identity.partitionID == partition }?.assignment.identity
    }
    /// What one remote assignment is doing now, for the board (S-124), and how long ago Core assigned it on this run's clock.
    /// A read only: no tick, no journal line, nothing sent. It answers only for the exact attempt and owner it is asked about,
    /// and only while that attempt is the partition's current generation. An attempt that time alone has expired, one that
    /// ended without a collected result, a superseded generation and another owner's attempt are not work: nil. A collected
    /// result is a completion, with no age: it is not current work, and a late result changes nothing here.
    func activity(of assignment: AttemptAssignment) -> (phase: WorkerAssignment.Phase, ageNanoseconds: UInt64?)? {
        lock.lock(); defer { lock.unlock() }
        let identity = assignment.identity
        guard let entry = entries.last(where: { $0.assignment.identity == identity }), entry.assignment.owner == assignment.owner,
              entry.location == .remote, isCurrent(identity), let record = record(identity) else { return nil }
        guard record.isActive else { return entry.outcome == nil ? nil : (.completed, nil) }
        let now = clock.nowNanoseconds()
        // Core ends an unrenewed attempt at its next event; until then this read must not show it as current.
        if now >= record.renewedAtNanoseconds, now - record.renewedAtNanoseconds >= authority.policy.authorizationNanoseconds { return nil }
        let age = now >= record.assignedAtNanoseconds ? now - record.assignedAtNanoseconds : nil
        switch stage(entry, record) {
        case .assigned, .transferring, .waitingAdmission: return (.waitingAdmission, age)
        case .admitted: return (.granted, age)
        // `.started` is observed at the evidence offer, so a running attempt is one returning its evidence: it never dates execution.
        case .running: return (.returningEvidence, age)
        default: return nil
        }
    }
    // MARK: Reading
    private func count(_ partition: String) -> Int { entries.filter { $0.assignment.identity.partitionID == partition }.count }
    private func record(_ identity: AttemptIdentity) -> AttemptRecord? {
        authority.snapshot.attempts.first { $0.assignment.identity == identity }
    }
    /// One current generation per partition: the highest one assigned.
    private func isCurrent(_ identity: AttemptIdentity) -> Bool {
        !entries.contains {
            $0.assignment.identity.partitionID == identity.partitionID && $0.assignment.identity.generation > identity.generation
        }
    }
    private func holdsStudioSimulator(_ entry: Entry) -> Bool {
        guard entry.location == .local, let record = record(entry.assignment.identity), record.isActive else { return false }
        return entry.admission?.state == .admitted
    }
    /// An ended Studio-run attempt that was granted the place and whose cleanup is not confirmed: not known to hold it,
    /// and not known to have let it go. The recovery account calls the same claim unavailable.
    private func holdUnconfirmed(_ entry: Entry, _ record: AttemptRecord) -> Bool {
        entry.location == .local && !record.isActive && record.cleanup == .unconfirmed && entry.admission?.state == .admitted
    }
    func content() -> PartitionContent {
        lock.lock(); defer { lock.unlock() }
        _ = step(.tick)
        var rows: [PartitionRow] = []
        for id in Set(entries.map(\.assignment.identity.partitionID)).union(notices.keys).sorted() {
            let own = entries.filter { $0.assignment.identity.partitionID == id }
            let shown = notices[id].flatMap { recorded in recorded.entriesAtTheTime >= own.count ? recorded.notice : nil }
            guard let current = own.max(by: { $0.assignment.identity.generation < $1.assignment.identity.generation }),
                  let record = record(current.assignment.identity) else {
                // Refused before anything was assigned.
                guard let recorded = notices[id], let planned = partitions[id] else { continue }
                rows.append(refusedRow(id, planned, recorded.notice))
                continue
            }
            rows.append(row(current, record, earlier: own.map(\.assignment.identity.generation).filter { $0 != current.assignment.identity.generation }.sorted(),
                            notice: shown))
        }
        return PartitionContent(rows: rows, studioSimulatorsHeld: entries.filter(holdsStudioSimulator).count)
    }
    private func refusedRow(_ id: String, _ planned: PlannedPartition, _ notice: PartitionRow.Notice) -> PartitionRow {
        let manifest = planned.manifest
        return PartitionRow(partition: id, location: "none", host: "", candidate: manifest.candidateTree, plan: manifest.plan,
            configuration: manifest.configuration, manifestDigest: String(planned.manifestDigest.sha256.prefix(12)), generation: 0,
            earlierGenerations: [], stage: PartitionStage.refused.rawValue, phase: "none", admission: nil, admissionOrder: nil,
            admissionPosition: nil, transferSent: nil, transferTotal: nil, holdsStudioSimulator: false, cleanup: "none",
            passed: nil, failed: nil, skipped: nil, evidence: nil, notice: notice)
    }
    private func row(_ entry: Entry, _ record: AttemptRecord, earlier: [UInt64], notice: PartitionRow.Notice?) -> PartitionRow {
        let manifest = entry.partition.manifest
        return PartitionRow(partition: manifest.partition.identifier, location: entry.location.rawValue, host: entry.host,
            candidate: manifest.candidateTree, plan: manifest.plan, configuration: manifest.configuration,
            manifestDigest: String(entry.partition.manifestDigest.sha256.prefix(12)),
            generation: entry.assignment.identity.generation, earlierGenerations: earlier,
            stage: stage(entry, record).rawValue, phase: record.phase.rawValue, admission: entry.admission?.state.rawValue,
            admissionTicket: entry.admission?.ticket, admissionOrder: entry.admission?.order, admissionPosition: entry.admission?.position,
            transferSent: entry.transferSent, transferTotal: entry.transferTotal,
            holdsStudioSimulator: holdsStudioSimulator(entry), holdUnconfirmed: holdUnconfirmed(entry, record), cleanup: record.cleanup.rawValue,
            passed: entry.outcome?.passed, failed: entry.outcome?.failed, skipped: entry.outcome?.skipped,
            evidence: entry.outcome.map {
                .init(reference: $0.evidence.reference, manifestDigest: $0.evidence.manifestDigest, owner: $0.evidence.owner,
                      bundles: $0.evidence.bundlePaths)
            }, notice: notice)
    }
    private func stage(_ entry: Entry, _ record: AttemptRecord) -> PartitionStage {
        switch record.phase {
        case .running: return .running
        case .assigned:
            if entry.location == .remote, let sent = entry.transferSent, sent != entry.transferTotal { return .transferring }
            switch entry.admission?.state {
            case nil: return .assigned
            case .admitted?: return .admitted
            default: return .waitingAdmission
            }
        case .finished:
            if let outcome = entry.outcome { return outcome.kind.stage }
            switch record.endReason {
            case .authorizationExpired?: return .expired
            case .workerDisconnected?: return .disconnected
            case .invalidated?: return .invalidated
            case .controllerChanged?: return .controllerChanged
            // A launched attempt the Worker ended inconclusive with no evidence (B-31): it may have run, so not "never started".
            default: return record.outcome == .infrastructureInconclusive ? .unreadable : .neverStarted
            }
        }
    }
}

// MARK: - One service job, backed by the Studio verifier's whole selection

struct UnitJob: Sendable {
    let gate: GateDescription
    let universe: [ResultTestIdentity]
    let carve: ArtifactPartition
    let package: PairedPackage
    let owner: QualifiedProcessIdentity
    let resource: ResourceIdentity
    let admissionSource: SourceIdentity
    let journal: AttemptJournal

    /// The carve as whole suites over the universe (B-19).
    private func selected() -> Result<PartitionSelection, PlanRefusal> {
        PartitionPlanner.select(universe: universe, identifier: carve.identifier, suites: carve.testIdentifiers,
                                names: gate.bundlePathsByName)
    }
    /// The individual tests the carved suites hold: what the Worker's receipt must name. Empty when the carve does not select.
    var carvedTests: [ResultTestIdentity] {
        guard case .success(let selection) = selected(), let carved = selection.carved.first else { return [] }
        return carved.expectedTests
    }

    @discardableResult func validate() throws -> SelectedPartition {
        let manifest = package.manifest
        let selection = try selected().get()
        guard gate.isWholePlan, gate.verifier == gate.run.controller.machine, gate.verifier != owner.machine,
              resource.machine == owner.machine, admissionSource.machine == owner.machine,
              manifest.candidateTree == gate.candidateTree, manifest.plan == gate.plan,
              gate.configurations.contains(manifest.configuration),
              selection.carved.first?.partition == carve, manifest.partition == carve,
              let residual = selection.residual else { throw DispatchRefusal.artifact(.invalidManifest) }
        return residual
    }

    func authorize(_ registry: WorkerRegistry, policy: any RemoteOptInSource) throws -> (RepositoryEnrollment, WorkerTarget) {
        let target = registry.target(owner.machine, owner: owner, location: .remote, remoteEvidence: package.evidence)
        let request = RemoteOptInRequest(repositoryKey: gate.repositoryKey, worker: owner.machine,
            workKind: carve.kind, candidateTree: gate.candidateTree, capabilities: target.capabilities)
        let decision = RemoteOptInPolicy.evaluate(request, source: policy)
        guard decision.optedIn else { throw DispatchRefusal.repositoryDisabled }
        guard registry.prepared(package.evidence.manifestDigest), target.state.acceptsNewWork else {
            throw DispatchRefusal.workerNotReady(target.state)
        }
        return (decision.enrollment, target)
    }
}

struct UnitRun: Sendable {
    let dispatcher: PartitionDispatcher
    let residual: SelectedPartition
    let collector: ResultCollector
    let assignment: AttemptAssignment
}

/// Core's `AdmissionReceiver` takes the Worker's admission generation up front, but the Worker draws it at random
/// each time its service starts and publishes it nowhere (B-17). This pins it from the first reply on the paired link
/// that Core accepts as the answer to the request in flight: the same binding, source, `inReplyTo`, request
/// sequence and action. It holds that generation for the attempt, so a reply from any other generation, a restarted
/// Worker included, is refused like any other unanswered reply.
struct PinnedAdmission: Sendable {
    let binding: AdmissionBinding
    let source: SourceIdentity
    /// Nil until a reply answers the request in flight; then fixed for the attempt.
    private(set) var generation: UUID?
    /// Before the pin it only checks outgoing requests, and never accepts a reply.
    private var receiver: AdmissionReceiver
    private var inFlight: (frame: ControlFrame, sent: UInt64)?

    init(binding: AdmissionBinding, source: SourceIdentity) {
        self.binding = binding; self.source = source
        receiver = AdmissionReceiver(binding: binding, source: source, generation: UUID())
    }

    mutating func expectResponse(to frame: ControlFrame, sentAtNanoseconds sent: UInt64) throws {
        try receiver.expectResponse(to: frame, sentAtNanoseconds: sent)
        if generation == nil { inFlight = (frame, sent) }
    }

    @discardableResult mutating func receive(_ frame: ControlFrame, receivedAtNanoseconds receipt: UInt64) -> Bool {
        if generation != nil { return receiver.receive(frame, receivedAtNanoseconds: receipt) }
        guard case .admissionResponse(let reply) = frame.operation, let inFlight else { return false }
        var candidate = AdmissionReceiver(binding: binding, source: source, generation: reply.generation)
        guard (try? candidate.expectResponse(to: inFlight.frame, sentAtNanoseconds: inFlight.sent)) != nil,
              candidate.receive(frame, receivedAtNanoseconds: receipt) else { return false }
        receiver = candidate; generation = reply.generation; self.inFlight = nil
        return true
    }

    func contact(clock: any MonotonicClock) -> AdmissionContact { receiver.contact(clock: clock) }
}

struct JournaledOrder: Codable, Equatable, Sendable {
    let requestID: UUID
    let value: UnitOrder
}

/// Bound to the listener queue. The assignment record contains the exact eventual
/// order, even if the Worker never admits it. Only the reservation leaves initially.
final class PairedUnitEndpoint: PartitionEndpoint {
    private let receipt: ProductAcknowledgement
    let job: UnitJob
    private let clock: any MonotonicClock
    private let send: (ControlFrame) throws -> Void
    private let requestID = UUID(), backend = UUID()
    private var admission: PinnedAdmission?
    private var pendingOrder: JournaledOrder?
    private(set) var sentOrder: JournaledOrder?
    private var sequence: UInt64 = 0
    private var renewal: UInt64 = 0
    private var ticket: UUID?

    init(_ job: UnitJob, receipt: ProductAcknowledgement, clock: any MonotonicClock,
         send: @escaping (ControlFrame) throws -> Void) {
        self.job = job; self.receipt = receipt; self.clock = clock; self.send = send
    }

    func order(for assignment: AttemptAssignment) -> JournaledOrder? {
        let binding = AdmissionBinding(attempt: assignment.identity, backendAttemptID: backend, resource: job.resource)
        return JournaledOrder(requestID: requestID, value: UnitOrder(binding: binding, acknowledgement: receipt,
            candidateTree: job.gate.candidateTree, plan: job.gate.plan, configuration: job.package.manifest.configuration,
            partition: job.carve))
    }

    func journal(_ assignment: AttemptAssignment) throws {
        guard case .assigned(_, let placement) = try job.journal.read().get().entries.last,
              placement.wireOrder == order(for: assignment) else { throw DispatchRefusal.journalFailed }
        pendingOrder = placement.wireOrder
    }

    func deliver(_ assignment: AttemptAssignment, partition: PlannedPartition, location: ArtifactExecutionLocation) throws {
        guard let pendingOrder, pendingOrder.value.binding.attempt == assignment.identity,
              partition.manifestDigest == receipt.manifestDigest, location == .remote else { throw DispatchRefusal.deliveryFailed }
        admission = PinnedAdmission(binding: pendingOrder.value.binding, source: job.admissionSource)
        try request(.acquire(label: job.carve.identifier))
    }

    private func request(_ action: AdmissionAction) throws {
        guard var receiver = admission else { throw DispatchRefusal.deliveryFailed }
        sequence += 1
        let request = AdmissionRequest(binding: receiver.binding, sequence: sequence, action: action)
        let frame = ControlFrame(version: ProtocolVersion(minor: 2), requestID: UUID(), operation: .admissionRequest(request))
        try receiver.expectResponse(to: frame, sentAtNanoseconds: clock.nowNanoseconds())
        admission = receiver
        try send(frame)
    }

    func receive(_ frame: ControlFrame, run: UnitRun) throws {
        guard let pendingOrder, case .admissionResponse(let response) = frame.operation,
              admission?.receive(frame, receivedAtNanoseconds: clock.nowNanoseconds()) == true else { return }
        let id = run.assignment.identity
        let reading = PartitionAdmission(state: response.state, ticket: response.ticket,
            order: response.order ?? admission?.contact(clock: clock).order, position: response.position)
        try run.dispatcher.observe(.admission(reading), attempt: id, from: job.owner).get()
        switch response.state {
        case .waiting: ticket = response.ticket
        case .admitted:
            try send(ControlFrame(version: ProtocolVersion(minor: 5), requestID: pendingOrder.requestID,
                                  operation: .unitOrder(pendingOrder.value)))
            sentOrder = pendingOrder
            self.pendingOrder = nil
        default: throw DispatchRefusal.deliveryFailed
        }
    }

    func beat(_ run: UnitRun) throws {
        let id = run.assignment.identity
        try run.dispatcher.observe(.renewed, attempt: id, from: job.owner).get()
        if pendingOrder != nil, let ticket, admission?.contact(clock: clock).responsePending == false {
            try request(.poll(ticket: ticket))
        }
        renewal += 1
        try send(ControlFrame(version: ProtocolVersion(minor: 3), requestID: UUID(),
                              operation: .renewAttempt(id, sequence: renewal)))
    }
}
