import Foundation
import SignalboxCore
// What a restarted controller does before it assigns anything again.
//
// A restart is a new controller epoch. `Recovery.restart` reads the attempt journal, replays it through
// Core's `AttemptAuthority`, and tells Core the controller changed: every attempt that was still active ends
// as inconclusive, its owner is quarantined, and every Worker counts as disconnected until it is heard from
// again. Nothing is assigned until the run's candidate has been reconciled, and Core itself refuses a Worker
// that has not been heard from, is quarantined, or still has an attempt whose cleanup nobody confirmed.
//
// What survives: a genuine test failure and a completed result keep their outcome, receipt and evidence
// identity, and are never assigned again. Only a partition whose last attempt was inconclusive or never
// started gets a new generation, and a late result from the generation it replaced is refused.
//
// What recovery does not do: it stops no process, cancels no ticket, frees no claim and writes no proof. A
// claim whose cleanup is unknown stays unavailable until its own owner confirms it. Real interruption and
// owned cleanup on real hosts are S-18's to record.
/// Why nothing is being assigned after a restart.
enum RecoveryBlocker: String, Codable, CaseIterable, Sendable { case candidateUnknown, candidateChanged }
/// What the dispatcher is held to after a restart.
enum RecoveryHold: Equatable, Sendable { case candidateUnknown, candidateChanged, candidate(String) }
/// A restart that could not be recovered. No dispatcher exists and nothing is assigned.
enum RecoveryRefusal: Error, Equatable, Sendable {
    case journal(JournalFailure)
    /// No run was ever journaled, so there is nothing to recover; the caller starts a new run.
    case nothingToRecover
    /// The journal is intact but does not replay into a history Core accepts.
    case inconsistent(record: Int)
    /// The restarted controller must be the same machine with a higher epoch.
    case controllerNotNewer
    /// The restart itself could not be journaled.
    case unrecorded
    /// The localizable family a person reads (`recovery.refusal.<family>`).
    var family: String {
        switch self {
        case .journal(.unreadable): "unreadable"
        case .journal: "corrupt"
        case .nothingToRecover: "empty"
        case .inconsistent: "inconsistent"
        case .controllerNotNewer: "epoch"
        case .unrecorded: "unwritable"
        }
    }
    var detail: String {
        switch self {
        case .journal(let failure): String(describing: failure)
        case .inconsistent(let record): "record \(record)"
        default: family
        }
    }
}
/// The restarted process's clock, continued from the last journaled instant so Core never sees time run
/// backwards. When the process clock started over, the time the controller was down is not counted; nothing
/// relies on it, because the restart itself ends every attempt that was active.
struct ResumedClock: MonotonicClock {
    let base: any MonotonicClock
    let floor: UInt64
    private let origin: UInt64
    init(_ base: any MonotonicClock, after floor: UInt64) { self.base = base; self.floor = floor; origin = base.nowNanoseconds() }
    func nowNanoseconds() -> UInt64 {
        let now = base.nowNanoseconds()
        return max(now, floor + (now > origin ? now - origin : 0))
    }
}
// MARK: - Presentation values
/// What recovery found and what is still uncertain, in the same value the JSON export carries.
struct RecoveryContent: Codable, Equatable {
    struct Attempt: Codable, Equatable, Identifiable {
        var id: String { reference }
        /// `<partition>#<generation>`.
        let reference: String
        let partition: String
        let generation: UInt64
        /// The controller epoch that assigned it.
        let epoch: UInt64
        let location: String
        let host: String
        /// How it stands or ended, as a `PartitionStage`.
        let stage: String
        /// `kept`, `keptFailure`, `reschedule`, `replaced`, `current` or `superseded`.
        let disposition: String
        /// `held`, `released` or `unavailable` (cleanup not confirmed).
        let claim: String
        let passed: Int?
        let failed: Int?
        let skipped: Int?
        let evidence: String?
    }
    struct Worker: Codable, Equatable, Identifiable {
        var id: String { host }
        let host: String
        /// `unheard`, `quarantined` or `reconciled`.
        let state: String
        /// Attempts on this machine whose cleanup nobody confirmed. Their claims stay unavailable.
        let retainedClaims: [String]
    }
    /// `refused`, `waiting`, `reconciled`, `paused`, `draining` or `drained`.
    let state: String
    let epoch: UInt64
    let previousEpoch: UInt64?
    let records: Int
    let tornTail: Bool
    /// `unknown`, `confirmed` or `changed`.
    let candidate: String
    let candidateTree: String?
    let admission: String
    let drainComplete: Bool
    let blockers: [String]
    let attempts: [Attempt]
    let workers: [Worker]
    let refusal: String?
    let refusalDetail: String?
    static func refused(_ refusal: RecoveryRefusal, epoch: UInt64) -> RecoveryContent {
        RecoveryContent(state: "refused", epoch: epoch, previousEpoch: nil, records: 0, tornTail: false, candidate: "unknown",
                        candidateTree: nil, admission: "unknown", drainComplete: false, blockers: [refusal.family], attempts: [],
                        workers: [], refusal: refusal.family, refusalDetail: refusal.detail)
    }
}
// MARK: - Recovery
final class Recovery: @unchecked Sendable {
    enum Candidate: Equatable, Sendable { case unknown, confirmed(String), changed(String) }
    /// The run's dispatcher, restored. Every assignment, observation and result goes through it as before.
    let dispatcher: PartitionDispatcher
    let previous: ControllerIdentity
    let controller: ControllerIdentity
    let records: Int
    let tornTail: Bool
    private let lock = NSLock()
    private let journaledCandidates: Set<String>
    private var reconciled = Candidate.unknown
    private init(dispatcher: PartitionDispatcher, previous: ControllerIdentity, controller: ControllerIdentity, reading: JournalReading,
                 candidates: Set<String>) {
        self.dispatcher = dispatcher; self.previous = previous; self.controller = controller
        records = reading.records; tornTail = reading.tornTail; journaledCandidates = candidates
    }
    /// Reads the journal, replays it and opens the new epoch. Nothing is delivered and nothing is assigned.
    static func restart(journal: AttemptJournal, as next: ControllerIdentity, enrollment: RepositoryEnrollment,
                        clock: any MonotonicClock, endpoint: (any PartitionEndpoint)?,
                        sameInstance: Bool = false) -> Result<Recovery, RecoveryRefusal> {
        let reading: JournalReading
        switch journal.read() {
        case .failure(let failure): return .failure(.journal(failure))
        case .success(let value): reading = value
        }
        guard let header = reading.header else { return .failure(.nothingToRecover) }
        guard var authority = try? AttemptAuthority(controller: header.controller, policy: header.policy) else { return .failure(.inconsistent(record: 1)) }
        var restored: [RestoredAttempt] = []
        var last: UInt64 = 0
        for (index, entry) in reading.entries.enumerated() {
            // Record 1 is the header.
            let record = index + 2
            guard let event = entry.event, authority.apply(event).rejection == nil else { return .failure(.inconsistent(record: record)) }
            switch (entry, event.action) {
            case (.assigned(_, let placement), .assign(let assignment)):
                // The product must be the one its digest names, for this run and this partition.
                guard assignment.identity.run.runID == header.runID, (try? placement.manifest.digest()) == placement.manifestDigest,
                      placement.manifest.partition.identifier == assignment.identity.partitionID
                else { return .failure(.inconsistent(record: record)) }
                restored.append(RestoredAttempt(assignment: assignment, partition: PlannedPartition(manifest: placement.manifest, digest: placement.manifestDigest),
                                                location: placement.location, outcome: nil, receipt: nil))
            case (.collected(_, let outcome, let receipt), .complete(let identity, let reported)):
                guard receipt.attempt == identity, outcome.kind.authority == reported,
                      let known = restored.firstIndex(where: { $0.assignment.identity == identity }), restored[known].receipt == nil
                else { return .failure(.inconsistent(record: record)) }
                restored[known].outcome = outcome; restored[known].receipt = receipt
            case (.event, .assign), (.event, .complete(_, .succeeded)), (.event, .complete(_, .testFailed)):
                // An assignment with no product, or a result with no receipt, is not something this controller wrote.
                return .failure(.inconsistent(record: record))
            case (.event, _): break
            default: return .failure(.inconsistent(record: record))
            }
            last = event.atNanoseconds
        }
        let previous = authority.controller
        guard next.machine == previous.machine, next.epoch > previous.epoch,
              !sameInstance || next.instanceID == previous.instanceID else { return .failure(.controllerNotNewer) }
        let resumed = ResumedClock(clock, after: last)
        // No session survived the restart: the epoch changes first, then every known machine is disconnected.
        // Each is journaled before it counts, like everything else.
        for action in [AttemptAction.controllerChanged(next)] + authority.snapshot.workers.map({ AttemptAction.disconnect($0.machine) }) {
            let event = AttemptEvent(atNanoseconds: resumed.nowNanoseconds(), action: action)
            var trial = authority
            guard trial.apply(event).rejection == nil else { return .failure(.inconsistent(record: reading.records + 1)) }
            do { try journal.append(.event(event)) } catch { return .failure(.unrecorded) }
            authority = trial
        }
        let dispatcher = PartitionDispatcher(restoring: RunIdentity(controller: next, runID: header.runID), authority: authority,
                                             attempts: restored, enrollment: enrollment, clock: resumed, endpoint: endpoint, journal: journal)
        return .success(Recovery(dispatcher: dispatcher, previous: previous, controller: next, reading: reading,
                                 candidates: Set(restored.map(\.partition.manifest.candidateTree))))
    }
    /// The runner says which candidate the run is on now. Unknown assigns nothing; a different candidate ends
    /// this run's assignments, because results journaled for another tree do not apply to this one.
    @discardableResult func reconcile(candidate tree: String?) -> Candidate {
        lock.lock(); defer { lock.unlock() }
        guard let tree, !tree.isEmpty else {
            reconciled = .unknown; dispatcher.setHold(.candidateUnknown)
            return reconciled
        }
        if journaledCandidates.isSubset(of: [tree]) {
            reconciled = .confirmed(tree); dispatcher.setHold(.candidate(tree))
        } else {
            reconciled = .changed(tree); dispatcher.setHold(.candidateChanged)
        }
        return reconciled
    }
    /// A machine was heard from under the new epoch.
    func heard(_ machine: MachineIdentity) { dispatcher.contact(machine) }
    /// Asks Core to release a machine. Core refuses while it is unheard or any of its attempts is uncleaned.
    func reconcile(_ machine: MachineIdentity) -> Result<Void, EventRefusal> { dispatcher.reconcile(machine) }
    var candidate: Candidate { lock.lock(); defer { lock.unlock() }; return reconciled }
    /// The partition rows with what recovery found beside them.
    func content() -> PartitionContent {
        var content = dispatcher.content()
        content.recovery = summary()
        return content
    }
    func summary() -> RecoveryContent {
        let candidate = self.candidate
        let snapshot = dispatcher.snapshot()
        let accounts = dispatcher.accounts().sorted {
            ($0.assignment.identity.partitionID, $0.assignment.identity.generation) < ($1.assignment.identity.partitionID, $1.assignment.identity.generation)
        }
        func reference(_ account: AttemptAccount) -> String { "\(account.assignment.identity.partitionID)#\(account.assignment.identity.generation)" }
        let attempts = accounts.map { account -> RecoveryContent.Attempt in
            let record = account.record
            let disposition: String
            if case .changed(let tree) = candidate, account.candidateTree != tree { disposition = "superseded" }
            else if !account.isCurrent { disposition = "replaced" }
            else if record.isActive { disposition = "current" }
            else if record.outcome == .succeeded { disposition = "kept" }
            else if record.outcome == .testFailed { disposition = "keptFailure" }
            else { disposition = "reschedule" }
            return RecoveryContent.Attempt(reference: reference(account), partition: account.assignment.identity.partitionID,
                generation: account.assignment.identity.generation, epoch: account.assignment.identity.run.controller.epoch,
                location: account.location.rawValue, host: account.host, stage: account.stage.rawValue, disposition: disposition,
                claim: record.cleanup == .confirmed ? "released" : record.isActive ? "held" : "unavailable",
                passed: account.outcome?.passed, failed: account.outcome?.failed, skipped: account.outcome?.skipped,
                evidence: account.outcome?.evidence.reference)
        }
        let workers = snapshot.workers.map { worker in
            RecoveryContent.Worker(host: String(worker.machine.installationID.uuidString.lowercased().prefix(8)),
                state: worker.availability != .fresh ? "unheard" : worker.quarantined ? "quarantined" : "reconciled",
                retainedClaims: accounts.filter { $0.assignment.owner.machine == worker.machine && $0.record.cleanup == .unconfirmed && !$0.record.isActive }
                    .map(reference))
        }.sorted { $0.host < $1.host }
        var blockers: [String] = []
        let name: String, tree: String?
        switch candidate {
        case .unknown: name = "unknown"; tree = nil; blockers.append(RecoveryBlocker.candidateUnknown.rawValue)
        case .confirmed(let value): name = "confirmed"; tree = value
        case .changed(let value): name = "changed"; tree = value; blockers.append(RecoveryBlocker.candidateChanged.rawValue)
        }
        if snapshot.admission != .accepting { blockers.append(snapshot.admission.rawValue) }
        let state: String
        if snapshot.drainComplete { state = "drained" }
        else if snapshot.admission == .draining { state = "draining" }
        else if snapshot.admission == .paused { state = "paused" }
        else if case .confirmed = candidate { state = "reconciled" }
        else { state = "waiting" }
        return RecoveryContent(state: state, epoch: controller.epoch, previousEpoch: previous.epoch, records: records, tornTail: tornTail,
                               candidate: name, candidateTree: tree, admission: snapshot.admission.rawValue, drainComplete: snapshot.drainComplete,
                               blockers: blockers, attempts: attempts, workers: workers, refusal: nil, refusalDetail: nil)
    }
}
// MARK: - Replay
// A permanent fake run, journal, Worker and clock. Epoch 1 assigns three partitions through the real
// dispatcher into an in-memory journal: one completes, one has a genuine test failure, and the Worker running
// the third goes silent until its authority expires. The controller is then restarted as epoch 2 through the
// real `Recovery`. It is labelled synthetic: no process was started or stopped, no lease or claim was touched,
// and no real Worker, restart or cleanup is shown (S-18 owns those).
/// The dispatcher, its journal and a stepped clock for the first epoch, and the restart into the second.
final class RecoveryRig {
    static let digestID = "unit-digest"
    static let next = ControllerIdentity(machine: PartitionFixture.studio, instanceID: UUID(uuidString: "66666666-6666-6666-6666-666666666666")!, epoch: 2)
    /// The Studio's own execution identity after the restart: a new process.
    static let studioOwnerAfterRestart = QualifiedProcessIdentity(machine: PartitionFixture.studio, bootGeneration: PartitionFixture.boot,
                                                                 processID: 4300, startNanoseconds: 9_000)
    static let enrollment = RepositoryEnrollment(key: "fixture-repository", enabled: true, proven: true)
    let store = MemoryJournalStore()
    let clock = SteppedMonotonicClock()
    /// The restarted process's own clock, which starts over.
    let restartClock = SteppedMonotonicClock()
    let endpoint = RecordingEndpoint()
    let restartEndpoint = RecordingEndpoint()
    let dispatcher: PartitionDispatcher
    let services: PlannedPartition
    let digest: PlannedPartition
    let residual: PlannedPartition
    struct Assigned { let services: AttemptIdentity; let digest: AttemptIdentity; let residual: AttemptIdentity }
    init(policy: AttemptPolicy = AttemptPolicy()) throws {
        let serviceTests = PartitionFixture.universe.filter { $0.bundlePath == "ServiceTests.xctest" }.map(\.testIdentifier)
        guard case .success(let selection) = PartitionPlanner.select(universe: PartitionFixture.universe, carve: [
            (PartitionFixture.servicesID, serviceTests), (Self.digestID, ["ParserTests/CoreTests/testDigest", "ParserTests/CoreTests/testPaths"]),
        ]), let rest = selection.residual else { throw PreviewError.invalidArguments }
        services = PartitionFixture.planned(selection.carved[0].partition)
        digest = PartitionFixture.planned(selection.carved[1].partition)
        residual = PartitionFixture.planned(rest.partition)
        dispatcher = try PartitionDispatcher(run: PartitionFixture.run, enrollment: Self.enrollment, clock: clock, endpoint: endpoint,
                                             policy: policy, journal: AttemptJournal(store: store))
        dispatcher.contact(PartitionFixture.studio); dispatcher.contact(PartitionFixture.worker)
    }
    static func local(owner: QualifiedProcessIdentity = PartitionFixture.studioOwner) -> WorkerTarget {
        WorkerTarget(machine: PartitionFixture.studio, state: .ready, capabilities: TransferFixture.capabilities, owner: owner, location: .local, remoteEvidence: nil)
    }
    /// Admitted and started on the Studio. The Studio's own lease decides admission; this only reports it.
    static func runLocal(_ dispatcher: PartitionDispatcher, _ attempt: AttemptIdentity, owner: QualifiedProcessIdentity = PartitionFixture.studioOwner) throws {
        try dispatcher.observe(.admission(PartitionAdmission(state: .admitted, ticket: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, order: 1)), attempt: attempt, from: owner).get()
        try dispatcher.observe(.started, attempt: attempt, from: owner).get()
    }
    /// The first epoch: one result kept, one genuine failure, and a Worker that stops answering after 10 s.
    /// Ends at 101 s, after the controller has seen the Worker's attempt expire.
    @discardableResult func beforeRestart(drain: Bool = false) throws -> Assigned {
        let d = dispatcher, studio = PartitionFixture.studioOwner, worker = PartitionFixture.workerOwner
        let first = try d.dispatch(services, to: Self.local()).get().assignment.identity
        let remote = try d.dispatch(residual, to: PartitionFixture.remote(residual)).get().assignment.identity
        clock.set(seconds: 1)
        try Self.runLocal(d, first)
        try d.observe(.transfer(sent: 6, total: 6), attempt: remote, from: worker).get()
        try d.observe(.admission(PartitionAdmission(state: .admitted, ticket: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, order: 1)), attempt: remote, from: worker).get()
        try d.observe(.started, attempt: remote, from: worker).get()
        clock.set(seconds: 10)
        d.contact(PartitionFixture.studio); d.contact(PartitionFixture.worker)
        try d.observe(.renewed, attempt: first, from: studio).get()
        // The last anyone hears from the Worker.
        try d.observe(.renewed, attempt: remote, from: worker).get()
        clock.set(seconds: 20)
        d.contact(PartitionFixture.studio)
        _ = try d.collect(PartitionFixture.receipt(first, services, owner: studio)).get()
        try d.observe(.cleanup(confirmed: true), attempt: first, from: studio).get()
        clock.set(seconds: 21)
        let second = try d.dispatch(digest, to: Self.local()).get().assignment.identity
        try Self.runLocal(d, second)
        clock.set(seconds: 30)
        d.contact(PartitionFixture.studio)
        _ = try d.collect(PartitionFixture.receipt(second, digest, owner: studio, outcomes: [.passed, .failed])).get()
        try d.observe(.cleanup(confirmed: true), attempt: second, from: studio).get()
        if drain { clock.set(seconds: 40); try d.setAdmission(.draining).get() }
        for seconds in [60.0, 90.0] { clock.set(seconds: seconds); d.contact(PartitionFixture.studio) }
        clock.set(seconds: 101)
        _ = d.content()
        return Assigned(services: first, digest: second, residual: remote)
    }
    /// A new process: its own journal object over the same store, its own clock and its own endpoint.
    func restart(as controller: ControllerIdentity = RecoveryRig.next, clock: (any MonotonicClock)? = nil) -> Result<Recovery, RecoveryRefusal> {
        Recovery.restart(journal: AttemptJournal(store: store), as: controller, enrollment: Self.enrollment,
                         clock: clock ?? restartClock, endpoint: restartEndpoint)
    }
}
enum RecoveryReplay {
    static let scenarios = ["restarted", "recovered", "drained", "damaged"]
    static func run(_ name: String) throws -> PartitionContent {
        guard scenarios.contains(name) else { throw PreviewError.invalidArguments }
        let rig = try RecoveryRig()
        let assigned = try rig.beforeRestart(drain: name == "drained")
        let late = PartitionFixture.receipt(assigned.residual, rig.residual, owner: PartitionFixture.workerOwner)
        let studio = RecoveryRig.local(owner: RecoveryRig.studioOwnerAfterRestart)
        if name == "damaged" {
            // One journal line is altered after it was written. Recovery refuses the whole journal.
            let text = String(decoding: rig.store.bytes ?? Data(), as: UTF8.self)
            rig.store.bytes = Data(text.replacingOccurrences(of: "\"sequence\":2,", with: "\"sequence\":9,").utf8)
        }
        let recovery: Recovery
        switch rig.restart() {
        case .failure(let refusal):
            return PartitionContent(rows: [], studioSimulatorsHeld: 0, recovery: .refused(refusal, epoch: RecoveryRig.next.epoch))
        case .success(let value): recovery = value
        }
        let d = recovery.dispatcher
        switch name {
        case "restarted":
            // Nothing is reconciled yet. The lost attempt's late success is refused and nothing is assigned.
            _ = d.collect(late)
            _ = d.dispatch(rig.residual, to: studio)
        case "drained":
            // Draining was requested before the restart and still holds after it.
            recovery.reconcile(candidate: PartitionFixture.candidate)
            rig.restartClock.set(seconds: 2)
            recovery.heard(PartitionFixture.studio)
            _ = recovery.reconcile(PartitionFixture.studio)
            _ = d.dispatch(rig.residual, to: studio)
        default:
            recovery.reconcile(candidate: PartitionFixture.candidate)
            rig.restartClock.set(seconds: 2)
            recovery.heard(PartitionFixture.studio); recovery.heard(PartitionFixture.worker)
            _ = recovery.reconcile(PartitionFixture.studio)
            // The Worker is back but cannot say its old process stopped: it stays quarantined and its claim unavailable.
            _ = d.observe(.cleanup(confirmed: false), attempt: assigned.residual, from: PartitionFixture.workerOwner)
            _ = recovery.reconcile(PartitionFixture.worker)
            // The lost partition gets a new generation on the Studio. The old generation's late success is refused.
            let replacement = try d.dispatch(rig.residual, to: studio).get().assignment.identity
            rig.restartClock.set(seconds: 3)
            try RecoveryRig.runLocal(d, replacement, owner: RecoveryRig.studioOwnerAfterRestart)
            _ = d.collect(late)
            // The genuine failure is still a failure: asking again is refused.
            _ = d.dispatch(rig.digest, to: studio)
        }
        return recovery.content()
    }
}

struct PendingUnit: Sendable {
    let job: UnitJob
    let recovery: Recovery
    let order: JournaledOrder

    init(job: UnitJob, controller: ControllerIdentity, clock: any MonotonicClock) throws {
        guard job.gate.run.controller == controller else { throw RecoveryRefusal.controllerNotNewer }
        try job.validate()
        self.job = job
        order = try job.journal.read().get().pendingOrder(for: job)
        recovery = try Recovery.restart(journal: job.journal, as: controller,
            enrollment: RepositoryEnrollment(key: job.gate.repositoryKey, enabled: false, proven: false),
            clock: clock, endpoint: nil, sameInstance: true).get()
    }

    /// The trusted owner supplies the exact stopped attempt, independently of
    /// Worker readiness. A new heartbeat alone cannot release a retained claim.
    func reconcile(candidate: String?, stopped: AttemptAssignment?) throws {
        switch recovery.reconcile(candidate: candidate) {
        case .unknown: throw DispatchRefusal.recovering(.candidateUnknown)
        case .changed: throw DispatchRefusal.recovering(.candidateChanged)
        case .confirmed: break
        }
        let dispatcher = recovery.dispatcher
        guard let prior = dispatcher.accounts().first(where: { $0.assignment.identity == order.value.binding.attempt }),
              prior.isCurrent, prior.record.outcome == .infrastructureInconclusive || prior.record.outcome == .neverStarted
        else { throw DispatchRefusal.authority(.retryNotAllowed) }
        if prior.record.cleanup != .confirmed {
            guard stopped == prior.assignment else { throw ServiceError.admissionClosed }
            try dispatcher.observe(.cleanup(confirmed: true), attempt: prior.assignment.identity, from: prior.assignment.owner).get()
        }
    }

    /// Reuse a finished paired result only from its Studio-selected directory.
    /// Recheck the offer and both byte streams against the original order.
    func collected(delivery: UUID) throws -> UnitRun {
        let dispatcher = recovery.dispatcher
        let id = order.value.binding.attempt
        guard let prior = dispatcher.accounts().first(where: { $0.assignment.identity == id }), prior.isCurrent,
              prior.record.outcome == .succeeded || prior.record.outcome == .testFailed,
              let receipt = dispatcher.receipt(for: id) else { throw EvidenceRejection.fenced }
        let name = delivery.uuidString
        let root = job.gate.evidenceRoot.appendingPathComponent(name)
        func file(_ path: String) throws -> URL {
            let url = root.appendingPathComponent(path)
            guard url.resolvingSymlinksInPath() == job.gate.evidenceRoot.resolvingSymlinksInPath()
                    .appendingPathComponent(name).appendingPathComponent(path),
                  try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw EvidenceRejection.mismatch }
            return url
        }
        let saved = try JSONDecoder.pairing.decode(ReceivedResult.self, from: Data(contentsOf: file("delivery.json")))
        var exchange = try EvidenceExchange(request: Data(contentsOf: file("offer")), orderID: order.requestID,
            order: order.value, environment: job.package.manifest.environment)
        guard saved == ReceivedResult(receipt: receipt, resultBundle: name + "/test.xcresult", log: name + "/test.log"),
              receipt == exchange.offer.receipt, receipt.owner == prior.assignment.owner else { throw EvidenceRejection.mismatch }
        for (path, stream) in [("test.xcresult", exchange.offer.result), ("test.log", exchange.offer.log)] {
            let handle = try FileHandle(forReadingFrom: file(path))
            defer { try? handle.close() }
            var count: UInt64 = 0
            while let bytes = try handle.read(upToCount: ProductTransfer.maximumChunkBytes), !bytes.isEmpty {
                try exchange.append(path: stream.path, at: exchange.offset, bytes: bytes, session: order.value.acknowledgement.session)
                count += UInt64(bytes.count)
            }
            guard count == stream.byteCount else { throw EvidenceRejection.mismatch }
        }
        let collector = ResultCollector(job: job, assignment: prior.assignment)
        guard collector.receive(saved) == .recorded else { throw EvidenceRejection.mismatch }
        return UnitRun(dispatcher: dispatcher, residual: try job.validate(), collector: collector, assignment: prior.assignment)
    }
}
