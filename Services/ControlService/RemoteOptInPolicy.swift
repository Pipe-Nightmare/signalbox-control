import Darwin
import Foundation
import SignalboxCore
// Decides whether remote unit work may be switched on for one repository, one Worker and one work kind.
//
// Remote work starts switched off and this file is the only thing that turns it on. It reads trusted Studio
// state and recorded results; it runs nothing, contacts nobody and writes nothing. Two bases exist:
//   - a pilot: one named candidate on the one selected queue, authorised on the Studio, so the first real run
//     can happen at all. It needs no earlier evidence and covers no other candidate;
//   - accepted evidence: a recorded real unit run and a recorded complete local-plus-remote gate, each
//     accepted by a person, both for this repository and Worker and both recorded against the pinned
//     revisions.
// Either way the queue must be the one selected shared-verifier queue, the active peers and adapters must be
// exactly the pinned ones as read within the last day with the Worker's lease answering, the work must be
// simulator unit work, and the Worker must offer exactly one simulator place. A custom gate is never switched on from here.
//
// What a decision proves: the inputs it was given satisfy these rules. It is not a test result, a gate pass,
// a landing or an acceptance, and nothing here creates any of those. The shipped source selects Moon Cola
// (D-06, 2026-12-08). Without protected Studio records every request is refused.

// MARK: - Pinned revisions
/// The exact landed peers and adapters this build of Control was resolved against. S-12 chose them on 2026-12-08;
/// S-111 replaced them on 2026-12-16 with the pair actually installed on the Studio and the MacBook.
struct PilotRevisions: Equatable, Codable, Sendable {
    /// `signalbox-core` commit; also the package revision in the project file.
    var core: String
    /// `signalbox-worker` commit the installed Worker was built from.
    var worker: String
    /// SHA-256 of the signed Worker service the pairing's owner record names. Another build is another owner.
    var workerService: String
    /// Git tree of `scripts/` in the Studio's installed shared verifier tooling: `git -C ~/.claude rev-parse HEAD:scripts`
    /// (B-14). It is the verifier's code, not the checkout's commit, which also moves for notes and memory. Any change to a
    /// script under `scripts/` changes it.
    var tooling: String
    /// SHA-256 of the pinned unit-execution front (`worker-unit-executor.py`, `verifier-unit-executor-v3`).
    var unitExecutor: String
    /// SHA-256 of the lease script the Worker pins.
    var simulatorLease: String
    /// The Studio verifier's completeness report contract.
    var aggregate: String
    static let resolved = PilotRevisions(
        // Core B-08 (B-60): a source recovers after two collector restarts (B-05) and a superseded restart's late
        // report cannot replace current values. On top of B-04 (B-27): a Worker reports an ordered attempt it ended
        // before any test (`attemptRefused`). The Worker below is built against Core dd4ced1; the two differ only in
        // the snapshot reducer, which the Worker does not use, so the protocol is unchanged.
        core: "b1a8b66664bd168901f1f1436f5b44eb6dea31fd",
        // Worker B-23 and B-24 (PR #63, B-27 here): the adapter pinned at claude-config a1bea3a reads authority on the
        // Worker's sleep-counting clock, and an attempt refused before any test is given back and reported to Control
        // (`attemptRefused`). On B-22's adapter-accepted working folder, B-20's refusal reason and B-21's recovery.
        // Worker B-25 (PR #64, B-28 here): a re-export of a product the Worker holds, whose seal names a later intake,
        // replaces the held object once received and validated in full, unless an attempt is using it.
        // Worker B-27 (PR #66, B-30 here): pins the adapter at claude-config 9ac17a2.
        // Worker B-28 (PR #67, B-31 here): an attempt that ended inconclusive after launch is settled in the same
        // service life, through a new lease backend when the old one failed, and reported `inconclusive`. Installed on
        // the MacBook on 2026-12-17.
        // Worker B-29 (B-32 here): pins the lease script and adapter of claude-config B-124 (8980eb8), so a status
        // question is never queued behind a simulator boot. Installed on the MacBook on 2026-12-17.
        // Worker B-30 (B-33 here): the service agent runs as ProcessType Standard, so a unit's xcodebuild is not
        // throttled through the simulator setup. Installed on the MacBook on 2026-12-17.
        worker: "73c22031d8a131c46d087777f219b73e6e3ebb57",
        workerService: "6ec2e5f40bcf754b15528f8383d50a3d891f3830f9daf626444b52a156b5cc84",
        // `scripts/` at claude-config 9ac17a2 (B-122, B-30 here): the unit adapter fingerprints a universal image's load
        // commands without that image's own folder, so the same Xcode under another name matches, and the runtime rewrite
        // leaves the host's own libRPAC entry as it is. It also holds B-121's identity match and checker rewrite, B-119's
        // sleep-counting authority clock, B-118's long residual log and B-117's export search folder.
        // `scripts/` at claude-config 8980eb8 (B-124, B-32 here): the lease answers a poll for a claim it holds from its
        // own record, and the adapter asks the lease one question at a time, at most once a second while the test runs.
        // `scripts/` at claude-config 86be92b (B-125, B-36 here): a red intake run hands back its real verdict and
        // waits for the combined report before it exits, so Control can return a failed run's report.
        // 1266f52 (B-61) checks execution directories against the configured BuildDrive volume.
        tooling: "b3ebe89bbd0a8af1f32b6d0f5939256cb881ec57",
        unitExecutor: "86b5ef67d0de9f4af084f33ca43cf075ef742b7251c151c32d1b8f44ac2ec0e4",
        simulatorLease: "396a97357bdc76ff6f2f56679d20184d7fd20ad82319a5c02352df46ea5f140d",
        aggregate: VerifierReport.api)
    /// The names of the revisions that differ, in declaration order.
    func differences(from other: PilotRevisions) -> [String] {
        var names: [String] = []
        if core != other.core { names.append("core") }
        if worker != other.worker { names.append("worker") }
        if workerService != other.workerService { names.append("workerService") }
        if tooling != other.tooling { names.append("tooling") }
        if unitExecutor != other.unitExecutor { names.append("unitExecutor") }
        if simulatorLease != other.simulatorLease { names.append("simulatorLease") }
        if aggregate != other.aggregate { names.append("aggregate") }
        return names
    }
}

// MARK: - Trusted Studio state
enum QueueVerifier: String, Codable, Sendable { case shared, custom }
/// The one queue remote work may be switched on for. Choosing it is a ruling, never a default.
struct PilotQueue: Equatable, Codable, Sendable {
    let repositoryKey: String
    let verifier: QueueVerifier
}
/// One candidate the Studio authorised for the first real run. It covers nothing else.
struct PilotAuthorization: Equatable, Codable, Sendable {
    let repositoryKey: String
    let worker: UUID
    let candidateTree: String
}
/// A person's acceptance of one exact evidence record. Editing the record afterwards voids it.
struct PilotAcceptance: Equatable, Codable, Sendable {
    enum Subject: String, Codable, Sendable { case realUnit, fullGate }
    let subject: Subject
    /// `RemoteOptInPolicy.digest` of the record that was accepted.
    let evidenceDigest: String
    let acceptedBy: String
    let acceptedOn: String
}
/// Everything a decision reads. Peers never supply any of it.
struct RemoteOptInInputs: Equatable, Sendable {
    var pinned = PilotRevisions.resolved
    var queue: PilotQueue? = RemoteOptInInputs.selectedPilotQueue
    /// Queues whose gate is their own verifier. They stay local whatever else is configured.
    var customGates: Set<String> = RemoteOptInInputs.knownCustomGates
    /// What is actually active on the Studio and reported by the Worker. Nil means nobody has read it.
    var observedWorker: UUID? = nil
    var observed: PilotRevisions? = nil
    /// When that reading was made, in seconds since 1970. Nil means it carries no time.
    var observedAt: Int64? = nil
    /// The Worker's own simulator lease answered that reading.
    var leaseObserved = false
    var pilot: PilotAuthorization? = nil
    var unit: UnitRunEvidence? = nil
    var gate: GateRunEvidence? = nil
    var acceptances: [PilotAcceptance] = []
    /// D-06 (2026-12-08): Moon Cola is the one selected shared-verifier pilot queue.
    static let selectedPilotQueue = PilotQueue(repositoryKey: "moon-cola", verifier: .shared)
    /// SPEC, pure observation: YIELD retains its custom gate.
    static let knownCustomGates: Set<String> = ["yield"]
}
/// Where the trusted state comes from. Control never writes evidence or an acceptance.
protocol RemoteOptInSource: Sendable {
    func inputs() throws -> RemoteOptInInputs
}
/// One atomic Studio snapshot. The owner supplies observations and decisions, never the
/// queue selection, custom gate exclusions or the pins against which observations are checked.
struct PilotRecords: Codable, Sendable {
    let worker: UUID
    var observed: PilotRevisions
    /// When the owner read the installed pair, in seconds since 1970. A reading older than a day says nothing about now.
    var observedAt: Int64
    /// Whether the Worker's own simulator lease answered that reading. Without it nobody has seen its one place.
    var leaseObserved: Bool
    var pilot: PilotAuthorization?
    var unit: UnitRunEvidence?
    var gate: GateRunEvidence?
    var acceptances: [PilotAcceptance] = []
}

struct ShippedOptInSource: RemoteOptInSource {
    struct Envelope: Codable {
        let version: Int
        let records: PilotRecords
        let digest: String
    }
    var directory: URL = FileLinkIdentityRecordStore.applicationSupport.deletingLastPathComponent()
        .appendingPathComponent("pilot", isDirectory: true)
    static let filename = "authority.json"
    static let limit = 1_048_576

    /// The private directory and file descriptors establish local owner authority.
    /// The digest detects edits. It cannot authenticate a writer.
    private func ownerOnly(_ fd: Int32, type: mode_t) throws -> stat {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == type,
              info.st_mode & 0o077 == 0, info.st_mode & 0o400 != 0 else { throw CocoaError(.fileReadNoPermission) }
        if let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) {
            acl_free(UnsafeMutableRawPointer(acl))
            throw CocoaError(.fileReadNoPermission)
        }
        guard errno == ENOENT else { throw CocoaError(.fileReadNoPermission) }
        return info
    }

    func inputs() throws -> RemoteOptInInputs {
        let root = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        if root < 0 && errno == ENOENT { return RemoteOptInInputs() }
        guard root >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(root) }
        _ = try ownerOnly(root, type: S_IFDIR)
        let fd = openat(root, Self.filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { return RemoteOptInInputs() }
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(fd) }
        let info = try ownerOnly(fd, type: S_IFREG)
        guard info.st_nlink == 1, info.st_size > 0, info.st_size <= Self.limit else { throw CocoaError(.fileReadCorruptFile) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let value = try JSONDecoder().decode(Envelope.self, from: data)
        let records = value.records
        guard value.version == 1, value.digest == RemoteOptInPolicy.digest(records) else { throw CocoaError(.fileReadCorruptFile) }
        if let pilot = records.pilot {
            let tree = pilot.candidateTree
            guard pilot.worker == records.worker, [40, 64].contains(tree.utf8.count),
                  tree.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { throw CocoaError(.fileReadCorruptFile) }
        }
        return RemoteOptInInputs(observedWorker: records.worker, observed: records.observed, observedAt: records.observedAt,
                                 leaseObserved: records.leaseObserved, pilot: records.pilot, unit: records.unit, gate: records.gate,
                                 acceptances: records.acceptances)
    }
}

// MARK: - Recorded results
/// One host's own record of one unit run.
struct HostRunRecord: Equatable, Codable, Sendable {
    let machine: UUID
    let manifestDigest: String
    let candidateTree: String
    let environment: ArtifactEnvironment
    /// This host compiled for the run.
    let compiled: Bool
    /// This host resolved packages for the run.
    let resolvedPackages: Bool
}
/// A real unit partition as both hosts recorded it.
struct UnitRunEvidence: Equatable, Codable, Sendable {
    let repositoryKey: String
    let partition: String
    let studio: HostRunRecord
    let worker: HostRunRecord
    let executed: Int
    let failed: Int
    let skipped: Int
    /// SHA-256 of the raw result the Studio verifier read.
    let rawDigest: String
    /// The peers and adapters the run was made with.
    let revisions: PilotRevisions
}
enum UnitFinding: String, Codable, Sendable, CaseIterable {
    /// Both records name one machine, so nothing ran remotely.
    case notRemote
    case manifestDiffers, candidateDiffers, xcodeDiffers, environmentDiffers
    case remoteCompiled, remoteResolvedPackages
    case zeroTests, testFailure, malformed
}
/// One reading of the Worker's own lease during a run.
struct OccupancySample: Equatable, Codable, Sendable {
    /// Simulators running for a gate, under the Worker's lease.
    let managed: Int
    /// Simulators running that no gate asked for.
    let unmanaged: Int
    /// Gate requests holding a ticket and not running.
    let waiting: Int
}
enum OccupancyFinding: String, Codable, Sendable, CaseIterable {
    case notOneSlot, noSamples, malformed, exceeded
    /// No reading shows a second gate waiting behind a running one.
    case competitionNotObserved
    /// No reading shows a gate waiting behind a simulator nobody leased.
    case unmanagedUseNotObserved
}
struct GatePartitionRecord: Equatable, Codable, Sendable {
    let partition: String
    let location: ArtifactExecutionLocation
    let machine: UUID
    let manifestDigest: String
}
/// The queue runner's own proof that the candidate reached the remote.
struct LandingRecord: Equatable, Codable, Sendable {
    let candidateTree: String
    /// Commits the candidate is ahead of the remote branch after the runner's fetch. Zero means landed.
    let ahead: Int
}
/// A real whole gate with local and remote partitions, as recorded on the Studio.
struct GateRunEvidence: Equatable, Codable, Sendable {
    let repositoryKey: String
    let candidateTree: String
    /// The Studio verifier's verdict, unchanged: 0 complete, 1 an actual failure, 2 unable to verify.
    let verdictCode: Int
    let partitions: [GatePartitionRecord]
    let requestDigest: String?
    let reportDigest: String?
    /// The Studio installation that owns the gate.
    let verifier: UUID
    /// Every machine that wrote a whole-run proof for this candidate.
    let proofWriters: [UUID]
    let landing: LandingRecord?
    /// The simulator places the Worker declared for the run.
    let workerPlaces: Int
    let occupancy: [OccupancySample]
    let revisions: PilotRevisions
}
extension GateRunEvidence {
    /// The record of one gate the collector judged. Who wrote proof, the landing and the Worker's lease
    /// readings are supplied by their owners; nothing here infers them.
    init(_ evidence: GateEvidence, gate: GateDescription, partitions: [GatePartitionRecord], proofWriters: [UUID],
         landing: LandingRecord?, workerPlaces: Int, occupancy: [OccupancySample], revisions: PilotRevisions) {
        self.init(repositoryKey: gate.repositoryKey, candidateTree: gate.candidateTree, verdictCode: evidence.verdict.rawValue,
                  partitions: partitions, requestDigest: evidence.receipt?.requestDigest, reportDigest: evidence.receipt?.reportDigest,
                  verifier: gate.verifier.installationID, proofWriters: proofWriters, landing: landing, workerPlaces: workerPlaces,
                  occupancy: occupancy, revisions: revisions)
    }
}
enum GateFinding: Equatable, Sendable {
    /// A genuine test failure. It stays a failure; nothing recorded later turns it into a pass.
    case failed
    case unableToVerify, unknownVerdict
    case receiptAbsent, notLocalPlusRemote
    case proofAbsent, proofNotStudioOnly
    case landingAbsent, landingNotVerified
    case candidateChanged, productNotBound
    case occupancy([OccupancyFinding])
}

// MARK: - The decision
struct RemoteOptInRequest: Equatable, Sendable {
    let repositoryKey: String
    let worker: MachineIdentity
    let workKind: WorkKind
    /// The candidate about to be assigned.
    let candidateTree: String
    /// What the Worker itself reported. Nil means it has not.
    let capabilities: WorkerCapabilities?
}
enum RemoteOptInRefusal: Equatable, Sendable {
    case recordsUnreadable
    case queueNotSelected, otherQueue, customGate
    case workKind(WorkKind)
    case revisionsUnknown
    case revisionMismatch([String])
    /// The reading of the installed pair carries no time, is from the future or is older than a day.
    case observationStale
    /// The Worker's own lease did not answer the reading, so nothing shows its one place.
    case leaseUnobserved
    case workerUnknown, workerKindNotAllowed, observedWorkerMismatch
    case workerNotOneSlot(Int)
    case pilotForAnotherCandidate
    case unitEvidenceAbsent, unitEvidenceForAnother, unitNotAccepted
    case unitEvidence([UnitFinding])
    case gateEvidenceAbsent, gateEvidenceForAnother, gateNotAccepted
    case gateEvidence([GateFinding])
    case evidenceRevision(PilotAcceptance.Subject, [String])
    /// True for the reasons a pilot is meant to settle: evidence and its acceptance.
    var concernsEvidence: Bool {
        switch self {
        case .unitEvidenceAbsent, .unitEvidenceForAnother, .unitNotAccepted, .unitEvidence, .gateEvidenceAbsent,
             .gateEvidenceForAnother, .gateNotAccepted, .gateEvidence, .evidenceRevision, .pilotForAnotherCandidate: true
        default: false
        }
    }
}
struct RemoteOptInDecision: Equatable, Sendable {
    enum Basis: String, Sendable { case refused, pilot, accepted }
    let repositoryKey: String
    let basis: Basis
    let refusals: [RemoteOptInRefusal]
    /// For a pilot, the only candidate that may be assigned.
    let candidateTree: String?
    var optedIn: Bool { basis != .refused }
    /// What the dispatcher is given. `proven` says the queue, revisions, work kind and Worker are in order;
    /// `enabled` also needs a pilot or accepted evidence.
    var enrollment: RepositoryEnrollment {
        RepositoryEnrollment(key: repositoryKey, enabled: optedIn, proven: optedIn || refusals.allSatisfy(\.concernsEvidence))
    }
}

enum RemoteOptInPolicy {
    /// The initial Worker contributes one simulator, globally.
    static let workerSimulatorPlaces = 1
    /// How old a reading of the installed pair may be: the longest a pilot request may live.
    static let maximumObservationAge: Int64 = 86_400
    static func currentTime() -> Int64 { Int64(Date().timeIntervalSince1970) }
    /// SHA-256 of a record's canonical JSON; what an acceptance names.
    static func digest<Record: Encodable>(_ record: Record) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return ResultCollector.sha256((try? encoder.encode(record)) ?? Data())
    }
    static func evaluate(_ request: RemoteOptInRequest, source: any RemoteOptInSource = ShippedOptInSource(),
                         now: Int64 = currentTime()) -> RemoteOptInDecision {
        guard let inputs = try? source.inputs() else {
            return RemoteOptInDecision(repositoryKey: request.repositoryKey, basis: .refused, refusals: [.recordsUnreadable], candidateTree: nil)
        }
        return evaluate(request, inputs: inputs, now: now)
    }
    static func evaluate(_ request: RemoteOptInRequest, inputs: RemoteOptInInputs, now: Int64 = currentTime()) -> RemoteOptInDecision {
        var ground: [RemoteOptInRefusal] = []
        // The one selected shared-verifier queue. A custom gate is refused even if someone selects it.
        if inputs.customGates.contains(request.repositoryKey) { ground.append(.customGate) }
        else if let queue = inputs.queue {
            if queue.repositoryKey != request.repositoryKey { ground.append(.otherQueue) }
            else if queue.verifier == .custom { ground.append(.customGate) }
        } else { ground.append(.queueNotSelected) }
        if request.workKind != .simulatorUnit { ground.append(.workKind(request.workKind)) }
        if let worker = inputs.observedWorker, worker != request.worker.installationID { ground.append(.observedWorkerMismatch) }
        if let observed = inputs.observed {
            let names = inputs.pinned.differences(from: observed)
            if !names.isEmpty { ground.append(.revisionMismatch(names)) }
            // A reading says what was installed when it was made, and only the Worker's lease can show its place.
            if let at = inputs.observedAt, at <= now, now - at <= maximumObservationAge {} else { ground.append(.observationStale) }
            if !inputs.leaseObserved { ground.append(.leaseUnobserved) }
        } else { ground.append(.revisionsUnknown) }
        if let capabilities = request.capabilities {
            let places = capabilities.capacities.filter { $0.poolKind == "simulator" }.reduce(0) { $0 + Int($1.count) }
            if places != workerSimulatorPlaces { ground.append(.workerNotOneSlot(places)) }
            if !capabilities.allowedWorkKinds.contains(.simulatorUnit) { ground.append(.workerKindNotAllowed) }
        } else { ground.append(.workerUnknown) }

        var owed: [RemoteOptInRefusal] = []
        let worker = request.worker.installationID
        if let unit = inputs.unit {
            if unit.repositoryKey != request.repositoryKey || unit.worker.machine != worker { owed.append(.unitEvidenceForAnother) }
            let findings = assess(unit)
            if !findings.isEmpty { owed.append(.unitEvidence(findings)) }
            let names = inputs.pinned.differences(from: unit.revisions)
            if !names.isEmpty { owed.append(.evidenceRevision(.realUnit, names)) }
            if !accepted(.realUnit, digest(unit), inputs.acceptances) { owed.append(.unitNotAccepted) }
        } else { owed.append(.unitEvidenceAbsent) }
        if let gate = inputs.gate {
            if gate.repositoryKey != request.repositoryKey || !gate.partitions.contains(where: { $0.location == .remote && $0.machine == worker }) {
                owed.append(.gateEvidenceForAnother)
            }
            let findings = assess(gate, unit: inputs.unit)
            if !findings.isEmpty { owed.append(.gateEvidence(findings)) }
            let names = inputs.pinned.differences(from: gate.revisions)
            if !names.isEmpty { owed.append(.evidenceRevision(.fullGate, names)) }
            if !accepted(.fullGate, digest(gate), inputs.acceptances) { owed.append(.gateNotAccepted) }
        } else { owed.append(.gateEvidenceAbsent) }

        func decision(_ basis: RemoteOptInDecision.Basis, _ refusals: [RemoteOptInRefusal], tree: String? = nil) -> RemoteOptInDecision {
            RemoteOptInDecision(repositoryKey: request.repositoryKey, basis: basis, refusals: refusals, candidateTree: tree)
        }
        if ground.isEmpty && owed.isEmpty { return decision(.accepted, []) }
        // A pilot stands in for the evidence it exists to produce, and for nothing else.
        if let pilot = inputs.pilot, pilot.repositoryKey == request.repositoryKey, pilot.worker == worker {
            if pilot.candidateTree != request.candidateTree { owed.append(.pilotForAnotherCandidate) }
            else if ground.isEmpty { return decision(.pilot, [], tree: pilot.candidateTree) }
        }
        return decision(.refused, ground + owed)
    }
    private static func accepted(_ subject: PilotAcceptance.Subject, _ digest: String, _ acceptances: [PilotAcceptance]) -> Bool {
        acceptances.contains {
            $0.subject == subject && $0.evidenceDigest == digest
                && !$0.acceptedBy.trimmingCharacters(in: .whitespaces).isEmpty && !$0.acceptedOn.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }
    private static func isDigest(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }
    /// Whether both hosts ran one built product for one candidate, and only the Studio built it.
    static func assess(_ unit: UnitRunEvidence) -> [UnitFinding] {
        var findings: [UnitFinding] = []
        let studio = unit.studio, worker = unit.worker
        if studio.machine == worker.machine { findings.append(.notRemote) }
        if studio.manifestDigest != worker.manifestDigest { findings.append(.manifestDiffers) }
        if studio.candidateTree != worker.candidateTree { findings.append(.candidateDiffers) }
        if studio.environment.xcodeBuild != worker.environment.xcodeBuild || studio.environment.xcodeVersion != worker.environment.xcodeVersion {
            findings.append(.xcodeDiffers)
        } else if studio.environment != worker.environment { findings.append(.environmentDiffers) }
        if worker.compiled { findings.append(.remoteCompiled) }
        if worker.resolvedPackages { findings.append(.remoteResolvedPackages) }
        if unit.failed > 0 { findings.append(.testFailure) }
        else if unit.executed <= 0 { findings.append(.zeroTests) }
        if unit.executed < 0 || unit.failed < 0 || unit.skipped < 0 || unit.failed > unit.executed
            || !isDigest(studio.manifestDigest) || !isDigest(unit.rawDigest) || studio.candidateTree.isEmpty {
            findings.append(.malformed)
        }
        return findings
    }
    /// Whether the Worker's own readings stayed within its one place while gates competed for it and while
    /// a simulator nobody leased was running.
    static func assess(occupancy samples: [OccupancySample], places: Int) -> [OccupancyFinding] {
        var findings: [OccupancyFinding] = []
        if places != workerSimulatorPlaces { findings.append(.notOneSlot) }
        guard !samples.isEmpty else { return findings + [.noSamples] }
        if samples.contains(where: { $0.managed < 0 || $0.unmanaged < 0 || $0.waiting < 0 }) { return findings + [.malformed] }
        if samples.contains(where: { $0.managed > workerSimulatorPlaces || $0.unmanaged > workerSimulatorPlaces - $0.managed }) { findings.append(.exceeded) }
        if !samples.contains(where: { $0.managed == 1 && $0.unmanaged == 0 && $0.waiting >= 1 }) { findings.append(.competitionNotObserved) }
        if !samples.contains(where: { $0.managed == 0 && $0.unmanaged >= 1 && $0.waiting >= 1 }) { findings.append(.unmanagedUseNotObserved) }
        return findings
    }
    /// Whether a recorded gate is a complete local-plus-remote gate of one unchanged candidate that only the
    /// Studio proved and the queue's own runner landed, binding the same product as the unit run.
    static func assess(_ gate: GateRunEvidence, unit: UnitRunEvidence?) -> [GateFinding] {
        var findings: [GateFinding] = []
        switch gate.verdictCode {
        case GateVerdict.complete.rawValue:
            if gate.requestDigest.map(isDigest) != true || gate.reportDigest.map(isDigest) != true { findings.append(.receiptAbsent) }
        case GateVerdict.failed.rawValue: findings.append(.failed)
        case GateVerdict.unableToVerify.rawValue: findings.append(.unableToVerify)
        default: findings.append(.unknownVerdict)
        }
        let local = gate.partitions.contains { $0.location == .local && $0.machine == gate.verifier }
        let remote = gate.partitions.contains { $0.location == .remote && $0.machine != gate.verifier }
        let misplaced = gate.partitions.contains { ($0.location == .local) != ($0.machine == gate.verifier) }
        if !local || !remote || misplaced || Set(gate.partitions.map(\.partition)).count != gate.partitions.count {
            findings.append(.notLocalPlusRemote)
        }
        // Only the Studio verifier writes proof. A candidate receipt is evidence for it, never the proof itself.
        if gate.proofWriters.isEmpty { findings.append(.proofAbsent) }
        else if gate.proofWriters.contains(where: { $0 != gate.verifier }) { findings.append(.proofNotStudioOnly) }
        if let landing = gate.landing {
            if landing.candidateTree != gate.candidateTree { findings.append(.candidateChanged) }
            else if landing.ahead != 0 { findings.append(.landingNotVerified) }
        } else { findings.append(.landingAbsent) }
        if let unit {
            if unit.studio.candidateTree != gate.candidateTree, !findings.contains(.candidateChanged) { findings.append(.candidateChanged) }
            let bound = gate.partitions.contains {
                $0.location == .remote && $0.partition == unit.partition && $0.machine == unit.worker.machine
                    && $0.manifestDigest == unit.worker.manifestDigest && $0.manifestDigest == unit.studio.manifestDigest
            }
            if !bound { findings.append(.productNotBound) }
        }
        let occupancy = assess(occupancy: gate.occupancy, places: gate.workerPlaces)
        if !occupancy.isEmpty { findings.append(.occupancy(occupancy)) }
        return findings
    }
}
