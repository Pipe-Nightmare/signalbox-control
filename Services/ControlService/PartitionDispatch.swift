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
        }
    }
    /// Raw detail for the exact reason, shown beside the localized family.
    var detail: String {
        switch self {
        case .unsupportedWorkKind(let kind): kind.rawValue
        case .workerNotReady(let state): state.rawValue
        case .artifact(let rejection): rejection.rawValue
        case .authority(let rejection): rejection.rawValue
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
    var family: String {
        switch self {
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
    func journal(_ assignment: AttemptAssignment) throws
    func deliver(_ assignment: AttemptAssignment, partition: PlannedPartition, location: ArtifactExecutionLocation) throws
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
    let admissionOrder: UInt64?
    let admissionPosition: UInt64?
    let transferSent: Int?
    let transferTotal: Int?
    let holdsStudioSimulator: Bool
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
// MARK: - Dispatcher
/// One run's partitions. Core's `AttemptAuthority` owns generations, fencing and expiry; this class only
/// adds the controller's own rules (what may be assigned) and keeps what each attempt reported.
final class PartitionDispatcher: @unchecked Sendable {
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
    private let endpoint: any PartitionEndpoint
    private let run: RunIdentity
    private var authority: AttemptAuthority
    private var enrollment: RepositoryEnrollment
    private var entries: [Entry] = []
    private var notices: [String: Recorded] = [:]
    private var partitions: [String: PlannedPartition] = [:]
    init(run: RunIdentity, enrollment: RepositoryEnrollment, clock: any MonotonicClock, endpoint: any PartitionEndpoint,
         policy: AttemptPolicy = AttemptPolicy()) throws {
        self.run = run; self.enrollment = enrollment; self.clock = clock; self.endpoint = endpoint
        authority = try AttemptAuthority(controller: run.controller, policy: policy)
    }
    func setEnrollment(_ value: RepositoryEnrollment) { lock.lock(); enrollment = value; lock.unlock() }
    /// A Worker (or the Studio's own execution identity) was heard from; Core needs this before an assignment.
    func contact(_ machine: MachineIdentity) {
        lock.lock(); defer { lock.unlock() }
        _ = authority.apply(.heartbeat(machine), clock: clock)
    }
    // MARK: Assigning
    func dispatch(_ planned: PlannedPartition, to target: WorkerTarget) -> Result<PartitionAssignment, DispatchRefusal> {
        lock.lock(); defer { lock.unlock() }
        let id = planned.identifier
        func refuse(_ reason: DispatchRefusal) -> Result<PartitionAssignment, DispatchRefusal> {
            notices[id] = Recorded(notice: .init(family: reason.family, detail: reason.detail), entriesAtTheTime: count(id))
            partitions[id] = partitions[id] ?? planned
            return .failure(reason)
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
        if let rejection = authority.apply(.assign(assignment), clock: clock).rejection { return refuse(.authority(rejection)) }
        entries.append(Entry(assignment: assignment, partition: planned, location: target.location,
                             host: String(target.machine.installationID.uuidString.lowercased().prefix(8))))
        partitions[id] = planned
        notices[id] = nil
        // Core has the assignment; journal before anything leaves. A failure ends it as never started.
        do { try endpoint.journal(assignment) } catch { return abandon(assignment, .journalFailed, id) }
        do { try endpoint.deliver(assignment, partition: planned, location: target.location) }
        catch { return abandon(assignment, .deliveryFailed, id) }
        return .success(PartitionAssignment(assignment: assignment, location: target.location))
    }
    private func abandon(_ assignment: AttemptAssignment, _ reason: DispatchRefusal, _ id: String) -> Result<PartitionAssignment, DispatchRefusal> {
        _ = authority.apply(.complete(assignment.identity, .neverStarted), clock: clock)
        notices[id] = Recorded(notice: .init(family: reason.family, detail: reason.detail), entriesAtTheTime: count(id))
        return .failure(reason)
    }
    // MARK: Observing the attempt
    func observe(_ event: PartitionEvent, attempt identity: AttemptIdentity, from owner: QualifiedProcessIdentity) -> Result<Void, EventRefusal> {
        lock.lock(); defer { lock.unlock() }
        _ = authority.apply(.tick, clock: clock)
        guard let index = entries.firstIndex(where: { $0.assignment.identity == identity }) else { return .failure(.unknownAttempt) }
        guard entries[index].assignment.owner == owner else { return .failure(.wrongOwner) }
        if case .cleanup(let confirmed) = event {
            // Cleanup of an old generation is welcome; it can never regain result authority.
            let action: AttemptAction = confirmed ? .cleanupConfirmed(identity, owner) : .cleanupUnconfirmed(identity)
            if let rejection = authority.apply(action, clock: clock).rejection { return .failure(.authority(rejection)) }
            return .success(())
        }
        guard isCurrent(identity) else { return .failure(.notCurrent) }
        guard let record = record(identity), record.isActive else { return .failure(.notActive) }
        switch event {
        case .renewed:
            if let rejection = authority.apply(.renew(identity), clock: clock).rejection { return .failure(.authority(rejection)) }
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
            case .refused, .cancelled: _ = authority.apply(.complete(identity, .neverStarted), clock: clock)
            case .quarantined: _ = authority.apply(.invalidate(identity), clock: clock)
            default: break
            }
        case .started:
            guard record.phase == .assigned else { return .failure(.authority(.alreadyRunning)) }
            guard entries[index].admission?.state == .admitted else { return .failure(.notAdmitted) }
            if entries[index].location == .remote {
                guard let sent = entries[index].transferSent, sent == entries[index].transferTotal else { return .failure(.transferIncomplete) }
            }
            if let rejection = authority.apply(.start(identity), clock: clock).rejection { return .failure(.authority(rejection)) }
        case .cleanup: break
        }
        return .success(())
    }
    // MARK: Collecting
    /// Binds a receipt to the one attempt it names. The classification is this attempt's, never a gate verdict.
    func collect(_ receipt: ResultReceipt) -> Result<CollectedOutcome, CollectionRefusal> {
        lock.lock(); defer { lock.unlock() }
        _ = authority.apply(.tick, clock: clock)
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
        if let rejection = authority.apply(.complete(receipt.attempt, kind.authority), clock: clock).rejection { return refuse(.authority(rejection)) }
        let outcome = CollectedOutcome(kind: kind, passed: passed, failed: failed, skipped: skipped, evidence: EvidenceIdentity(
            run: receipt.attempt.run.runID.uuidString.lowercased(), partition: id, generation: receipt.attempt.generation,
            owner: "\(receipt.owner.processID)@\(receipt.owner.startNanoseconds)",
            manifestDigest: String(receipt.manifestDigest.sha256.prefix(12)), candidateTree: receipt.candidateTree,
            plan: receipt.plan, configuration: receipt.configuration, bundlePaths: receipt.bundlePaths))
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
        _ = authority.apply(.tick, clock: clock)
        return authority.snapshot
    }
    func currentAttempt(of partition: String) -> AttemptIdentity? {
        lock.lock(); defer { lock.unlock() }
        return entries.last { $0.assignment.identity.partitionID == partition }?.assignment.identity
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
    func content() -> PartitionContent {
        lock.lock(); defer { lock.unlock() }
        _ = authority.apply(.tick, clock: clock)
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
            admissionOrder: entry.admission?.order, admissionPosition: entry.admission?.position,
            transferSent: entry.transferSent, transferTotal: entry.transferTotal,
            holdsStudioSimulator: holdsStudioSimulator(entry), cleanup: record.cleanup.rawValue,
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
            default: return .neverStarted
            }
        }
    }
}
