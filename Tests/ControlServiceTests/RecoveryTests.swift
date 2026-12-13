import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl
// MARK: - Helpers
private typealias F = PartitionFixture
private typealias R = RecoveryRig
private func refused(_ result: Result<PartitionAssignment, DispatchRefusal>) -> DispatchRefusal? {
    if case .failure(let reason) = result { return reason }
    return nil
}
private func refused(_ result: Result<CollectedOutcome, CollectionRefusal>) -> CollectionRefusal? {
    if case .failure(let reason) = result { return reason }
    return nil
}
private func refused(_ result: Result<Void, EventRefusal>) -> EventRefusal? {
    if case .failure(let reason) = result { return reason }
    return nil
}
private func refused(_ result: Result<Recovery, RecoveryRefusal>) -> RecoveryRefusal? {
    if case .failure(let reason) = result { return reason }
    return nil
}
private func row(_ content: PartitionContent, _ partition: String) -> PartitionRow? { content.rows.first { $0.partition == partition } }
private func attempt(_ content: RecoveryContent, _ reference: String) -> RecoveryContent.Attempt? { content.attempts.first { $0.reference == reference } }
private func worker(_ content: RecoveryContent, _ machine: MachineIdentity) -> RecoveryContent.Worker? {
    content.workers.first { $0.host == String(machine.installationID.uuidString.lowercased().prefix(8)) }
}
private func reading(_ store: any JournalStore) throws -> JournalReading { try AttemptJournal(store: store).read().get() }
private func lines(_ store: MemoryJournalStore) -> [String] {
    String(decoding: store.bytes ?? Data(), as: UTF8.self).split(separator: "\n").map(String.init)
}
private func put(_ lines: [String], into store: MemoryJournalStore) { store.bytes = Data((lines.joined(separator: "\n") + "\n").utf8) }
private func encoded(_ record: JournalRecord) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(record), as: UTF8.self)
}
/// One line rewritten in place. Its own chain link still holds; the next line's no longer does.
private func rewritten(_ line: String, _ change: (JournalRecord) -> JournalRecord) throws -> String {
    try encoded(change(try JSONDecoder().decode(JournalRecord.self, from: Data(line.utf8))))
}
private let header = JournalHeader(controller: F.controller, runID: F.run.runID, policy: AttemptPolicy())
/// A journal written through the real writer, holding exactly these entries after its header.
private func journal(_ entries: [JournalEntry], header opened: JournalHeader = header) throws -> MemoryJournalStore {
    let store = MemoryJournalStore()
    let journal = AttemptJournal(store: store)
    try journal.open(opened)
    for entry in entries { try journal.append(entry) }
    return store
}
private func restart(_ store: any JournalStore, as controller: ControllerIdentity = R.next) -> Result<Recovery, RecoveryRefusal> {
    Recovery.restart(journal: AttemptJournal(store: store), as: controller, enrollment: R.enrollment, clock: SteppedMonotonicClock(),
                     endpoint: RecordingEndpoint())
}
private func event(_ seconds: UInt64, _ action: AttemptAction) -> AttemptEvent { AttemptEvent(atNanoseconds: seconds * 1_000_000_000, action: action) }
private func runRemote(_ dispatcher: PartitionDispatcher, _ attempt: AttemptIdentity) throws {
    try dispatcher.observe(.transfer(sent: 6, total: 6), attempt: attempt, from: F.workerOwner).get()
    try dispatcher.observe(.admission(PartitionAdmission(state: .admitted, ticket: UUID(), order: 1)), attempt: attempt, from: F.workerOwner).get()
    try dispatcher.observe(.started, attempt: attempt, from: F.workerOwner).get()
}
/// Both partitions running and nothing finished: the state a crash interrupts.
private func runningRig() throws -> (rig: RecoveryRig, services: AttemptIdentity, residual: AttemptIdentity) {
    let rig = try RecoveryRig()
    let services = try rig.dispatcher.dispatch(rig.services, to: R.local()).get().assignment.identity
    let residual = try rig.dispatcher.dispatch(rig.residual, to: F.remote(rig.residual)).get().assignment.identity
    rig.clock.set(seconds: 1)
    try R.runLocal(rig.dispatcher, services)
    try runRemote(rig.dispatcher, residual)
    rig.clock.set(seconds: 5)
    return (rig, services, residual)
}
/// The restarted Studio, heard from and with nothing of its own left uncleaned.
private func recovered(_ rig: RecoveryRig) throws -> Recovery {
    let recovery = try rig.restart().get()
    recovery.reconcile(candidate: F.candidate)
    rig.restartClock.set(seconds: 2)
    recovery.heard(F.studio)
    try recovery.reconcile(F.studio).get()
    return recovery
}
private let studioAfterRestart = R.local(owner: R.studioOwnerAfterRestart)
private let stranger = QualifiedProcessIdentity(machine: F.worker, bootGeneration: F.boot, processID: 9_999, startNanoseconds: 1)
/// Watches the journal at the moment the controller hands an assignment to the endpoint.
private final class ProbeEndpoint: PartitionEndpoint {
    let store: MemoryJournalStore
    var assignedRecordsAtJournal: [Int] = []
    var assignedRecordsAtDelivery: [Int] = []
    init(store: MemoryJournalStore) { self.store = store }
    private func assigned() -> Int {
        ((try? reading(store))?.entries ?? []).filter { if case .assigned = $0 { true } else { false } }.count
    }
    func journal(_ assignment: AttemptAssignment) throws { assignedRecordsAtJournal.append(assigned()) }
    func deliver(_ assignment: AttemptAssignment, partition: PlannedPartition, location: ArtifactExecutionLocation) throws {
        assignedRecordsAtDelivery.append(assigned())
    }
}
@Suite(.serialized) @MainActor struct RecoveryTests {
    @Test func aServiceRestartCannotChangeInstanceOrReuseAnEpoch() throws {
        let rig = try RecoveryRig()
        let before = rig.store.bytes
        for controller in [F.controller, R.next] {
            let result = Recovery.restart(journal: AttemptJournal(store: rig.store), as: controller,
                enrollment: R.enrollment, clock: rig.restartClock, endpoint: nil, sameInstance: true)
            #expect(refused(result) == .controllerNotNewer)
            #expect(rig.store.bytes == before)
        }
        let next = ControllerIdentity(machine: F.studio, instanceID: F.controller.instanceID, epoch: 2)
        let recovery = try Recovery.restart(journal: AttemptJournal(store: rig.store), as: next,
            enrollment: R.enrollment, clock: rig.restartClock, endpoint: nil, sameInstance: true).get()
        recovery.reconcile(candidate: F.candidate)
        #expect(refused(recovery.dispatcher.dispatch(rig.services, to: R.local())) == .deliveryFailed)
    }

    // MARK: The journal is written before a decision counts
    @Test func anAssignmentIsInTheJournalWithItsProductBeforeItIsDelivered() throws {
        let store = MemoryJournalStore()
        let endpoint = ProbeEndpoint(store: store)
        let dispatcher = try PartitionDispatcher(run: F.run, enrollment: R.enrollment, clock: SteppedMonotonicClock(), endpoint: endpoint,
                                                 journal: AttemptJournal(store: store))
        dispatcher.contact(F.studio)
        let plan = F.planned(F.selection().carved[0].partition)
        let assigned = try dispatcher.dispatch(plan, to: F.local()).get().assignment
        #expect(endpoint.assignedRecordsAtJournal == [1] && endpoint.assignedRecordsAtDelivery == [1])
        let read = try reading(store)
        #expect(read.header == header && read.records == 3 && !read.tornTail)
        #expect(read.entries == [
            .event(event(0, .heartbeat(F.studio))),
            .assigned(event(0, .assign(assigned)), JournaledPlacement(manifest: plan.manifest, manifestDigest: plan.manifestDigest, location: .local)),
        ])
    }
    @Test func everyAcceptedDecisionIsJournaledAndRefusedOnesAndIdleTicksAreNot() throws {
        let rig = try RecoveryRig()
        let assigned = try rig.beforeRestart()
        let before = try reading(rig.store)
        // Reading the state again, and a refused request, add nothing.
        _ = rig.dispatcher.content(); _ = rig.dispatcher.snapshot(); _ = rig.dispatcher.accounts()
        #expect(refused(rig.dispatcher.dispatch(rig.digest, to: R.local())) == .authority(.retryNotAllowed))
        #expect(refused(rig.dispatcher.observe(.renewed, attempt: assigned.residual, from: F.workerOwner)) == .notActive)
        #expect(try reading(rig.store) == before)
        let actions = before.entries.compactMap(\.event?.action)
        #expect(actions.filter { if case .assign = $0 { true } else { false } }.count == 3)
        #expect(actions.filter { if case .start = $0 { true } else { false } }.count == 3)
        #expect(actions.filter { if case .renew = $0 { true } else { false } }.count == 2)
        #expect(actions.filter { if case .cleanupConfirmed = $0 { true } else { false } }.count == 2)
        // The two results carry their outcome and the receipt they were bound to.
        let collected: [(CollectedOutcome, ResultReceipt)] = before.entries.compactMap { if case .collected(_, let outcome, let receipt) = $0 { (outcome, receipt) } else { nil } }
        #expect(collected.map(\.0.kind) == [.executed, .failed] && collected.map(\.1.attempt) == [assigned.services, assigned.digest])
        // Time alone ended the Worker's attempt at 101 s; that moment is the last record.
        #expect(before.entries.last == .event(event(101, .tick)))
    }
    @Test func replayingTheJournalRebuildsExactlyWhatCoreHeld() throws {
        let rig = try RecoveryRig()
        let assigned = try rig.beforeRestart()
        let live = rig.dispatcher.snapshot()
        let read = try reading(rig.store)
        var replayed = try AttemptAuthority(controller: try #require(read.header).controller, policy: AttemptPolicy())
        for entry in read.entries { #expect(replayed.apply(try #require(entry.event)).rejection == nil) }
        #expect(replayed.snapshot == live)
        let lost = try #require(live.attempts.first { $0.assignment.identity == assigned.residual })
        #expect(lost.endReason == .authorizationExpired && lost.outcome == .infrastructureInconclusive && lost.cleanup == .unconfirmed)
    }
    @Test func anAssignmentThatCannotBeJournaledIsRefusedAndNothingIsSentOrRemembered() throws {
        let rig = try RecoveryRig()
        rig.store.failing = true
        let result = rig.dispatcher.dispatch(rig.services, to: R.local())
        #expect(refused(result) == .journalFailed && refused(result)?.family == "journal")
        #expect(rig.endpoint.events.isEmpty && rig.dispatcher.snapshot().attempts.isEmpty && rig.dispatcher.currentAttempt(of: F.servicesID) == nil)
        #expect(row(rig.dispatcher.content(), F.servicesID)?.stage == "refused")
        rig.store.failing = false
        #expect(try rig.dispatcher.dispatch(rig.services, to: R.local()).get().assignment.identity.generation == 1)
        #expect(rig.endpoint.events == [.journal(F.servicesID, 1), .deliver(F.servicesID, 1, .local)])
    }
    @Test func aResultOrObservationThatCannotBeJournaledDoesNotHappen() throws {
        let rig = try RecoveryRig()
        let d = rig.dispatcher
        let services = try d.dispatch(rig.services, to: R.local()).get().assignment.identity
        let residual = try d.dispatch(rig.residual, to: F.remote(rig.residual)).get().assignment.identity
        try d.observe(.admission(PartitionAdmission(state: .admitted, ticket: UUID(), order: 1)), attempt: services, from: F.studioOwner).get()
        let before = rig.store.bytes
        rig.store.failing = true
        #expect(refused(d.observe(.started, attempt: services, from: F.studioOwner)) == .journalFailed)
        #expect(refused(d.observe(.renewed, attempt: services, from: F.studioOwner)) == .journalFailed)
        #expect(refused(d.observe(.cleanup(confirmed: false), attempt: services, from: F.studioOwner)) == .journalFailed)
        #expect(refused(d.observe(.admission(PartitionAdmission(state: .refused)), attempt: residual, from: F.workerOwner)) == .journalFailed)
        #expect(refused(d.observe(.admission(PartitionAdmission(state: .quarantined)), attempt: residual, from: F.workerOwner)) == .journalFailed)
        #expect(refused(d.lost(F.worker)) == .journalFailed)
        // What Core itself refuses is refused as before: a refusal needs no journal.
        #expect(refused(d.reconcile(F.studio)) == .authority(.workerBusy))
        #expect(refused(d.setAdmission(.draining)) == .journalFailed)
        // Nothing moved: both attempts are still assigned, nobody is quarantined and admission is open.
        let held = d.snapshot()
        #expect(held.attempts.map(\.phase) == [.assigned, .assigned] && held.workers.allSatisfy { !$0.quarantined } && held.admission == .accepting)
        #expect(rig.store.bytes == before)
        rig.store.failing = false
        try d.observe(.started, attempt: services, from: F.studioOwner).get()
        rig.store.failing = true
        let receipt = F.receipt(services, rig.services, owner: F.studioOwner, outcomes: [.passed, .failed, .passed])
        let lost = d.collect(receipt)
        #expect(refused(lost) == .journalFailed && refused(lost)?.family == "unrecorded" && refused(lost)?.detail == "journalFailed")
        #expect(d.receipt(for: services) == nil && d.snapshot().attempts.first?.phase == .running)
        #expect(row(d.content(), F.servicesID)?.notice == .init(family: "unrecorded", detail: "journalFailed"))
        // Once the journal takes it, the same failure is accepted and kept.
        rig.store.failing = false
        #expect(try d.collect(receipt).get().kind == .failed)
        #expect(d.receipt(for: services) == receipt)
    }
    // MARK: Reading a journal
    @Test func aJournalDamagedAnywhereIsRefusedWholeWithTheLineThatBrokeIt() throws {
        let rig = try RecoveryRig()
        try rig.beforeRestart()
        let good = lines(rig.store)
        #expect(good.count == (try reading(rig.store)).records && good.count > 20)
        func outcome(_ changed: [String]) -> JournalFailure? {
            put(changed, into: rig.store)
            if case .failure(let failure) = AttemptJournal(store: rig.store).read() { return failure }
            return nil
        }
        var changed = good; changed[2] = "{}"
        #expect(outcome(changed) == .malformed(line: 3))
        changed = good; changed[2] = "not json"
        #expect(outcome(changed) == .malformed(line: 3))
        changed = good; changed[4] = try rewritten(good[4]) { JournalRecord(version: 2, sequence: $0.sequence, previous: $0.previous, entry: $0.entry) }
        #expect(outcome(changed) == .unsupportedVersion(line: 5))
        changed = good; changed.remove(at: 3)
        #expect(outcome(changed) == .outOfSequence(line: 4))
        changed = good; changed.swapAt(5, 6)
        #expect(outcome(changed) == .outOfSequence(line: 6))
        // A record whose content was changed still reads; the record after it no longer links to it.
        changed = good; changed[6] = try rewritten(good[6]) { JournalRecord(version: 1, sequence: $0.sequence, previous: $0.previous, entry: .event(event(7, .tick))) }
        #expect(outcome(changed) == .brokenChain(line: 8))
        changed = good; changed[0] = try encoded(JournalRecord(version: 1, sequence: 0, previous: "", entry: .event(event(0, .tick))))
        #expect(outcome(changed) == .missingHeader)
        changed = [good[0], try encoded(JournalRecord(version: 1, sequence: 1, previous: AttemptJournal.digest(Data(good[0].utf8)), entry: .opened(header)))]
        #expect(outcome(changed) == .repeatedHeader(line: 2))
        // Every one of them stops a restart before anything is rebuilt or sent.
        changed = good; changed[2] = "{}"
        put(changed, into: rig.store)
        let result = rig.restart()
        #expect(refused(result) == .journal(.malformed(line: 3)) && refused(result)?.family == "corrupt")
        #expect(refused(result)?.detail == "malformed(line: 3)" && rig.restartEndpoint.events.isEmpty)
        #expect(lines(rig.store) == changed)
        // The untouched journal still recovers.
        put(good, into: rig.store)
        #expect(try rig.restart().get().records == good.count)
    }
    @Test func anUnreadableOrOversizedJournalIsRefusedAndAnEmptyOneHasNothingToRecover() throws {
        let rig = try RecoveryRig()
        try rig.beforeRestart()
        rig.store.unreadable = true
        #expect(refused(rig.restart()) == .journal(.unreadable) && refused(rig.restart())?.family == "unreadable")
        rig.store.unreadable = false
        let count = lines(rig.store).count, size = rig.store.bytes?.count ?? 0
        #expect({ if case .failure(.tooLarge) = AttemptJournal(store: rig.store, maximumRecords: count - 1).read() { true } else { false } }())
        #expect({ if case .failure(.tooLarge) = AttemptJournal(store: rig.store, maximumBytes: size - 1).read() { true } else { false } }())
        #expect((try AttemptJournal(store: rig.store, maximumBytes: size, maximumRecords: count).read().get()).records == count)
        // A journal at its limit takes no more records, so the dispatcher refuses what it cannot write down.
        #expect(throws: JournalFailure.tooLarge) { try AttemptJournal(store: rig.store, maximumRecords: count).append(.event(event(200, .tick))) }
        #expect(throws: JournalFailure.tooLarge) { try AttemptJournal(store: rig.store, maximumBytes: size + 10).append(.event(event(200, .tick))) }
        #expect(lines(rig.store).count == count)
        let empty = MemoryJournalStore()
        #expect(try reading(empty).isEmpty && (try reading(empty)).records == 0)
        #expect(refused(restart(empty)) == .nothingToRecover && refused(restart(empty))?.family == "empty")
        #expect(RecoveryRefusal.nothingToRecover.detail == "empty")
    }
    @Test func aTornLastRecordIsDroppedOnReadAndCutOffBeforeTheNextWrite() throws {
        let rig = try RecoveryRig()
        let assigned = try rig.beforeRestart()
        let whole = try reading(rig.store)
        // The process died while writing its last record: the line has no end.
        let bytes = try #require(rig.store.bytes)
        rig.store.bytes = Data(bytes.dropLast(9))
        let torn = try reading(rig.store)
        #expect(torn.tornTail && torn.records == whole.records - 1 && torn.entries == Array(whole.entries.dropLast()))
        // A complete record that only lacks its newline was never acknowledged either.
        rig.store.bytes = Data(bytes.dropLast(1))
        #expect(try reading(rig.store).tornTail && (try reading(rig.store)).records == whole.records - 1)
        // Recovery says so, cuts the fragment off and carries on in a journal that still reads cleanly.
        rig.store.bytes = Data(bytes.dropLast(9))
        let recovery = try rig.restart().get()
        #expect(recovery.tornTail && recovery.records == whole.records - 1 && recovery.summary().tornTail)
        let after = try reading(rig.store)
        #expect(!after.tornTail && after.records == whole.records - 1 + 3)
        // The dropped record was the moment the expiry was seen; the restart still ends that attempt.
        let lost = try #require(recovery.dispatcher.snapshot().attempts.first { $0.assignment.identity == assigned.residual })
        #expect(!lost.isActive && lost.outcome == .infrastructureInconclusive)
        // A store that cannot cut the fragment off takes no record at all.
        let stuck = MemoryJournalStore()
        try AttemptJournal(store: stuck).open(header)
        stuck.bytes = (stuck.bytes ?? Data()) + Data("{\"entry\"".utf8)
        stuck.failing = true
        #expect(throws: JournalFailure.unwritable) { try AttemptJournal(store: stuck).append(.event(event(1, .tick))) }
        stuck.failing = false
        let writer = AttemptJournal(store: stuck)
        try writer.append(.event(event(1, .tick)))
        #expect(try reading(stuck) == JournalReading(header: header, entries: [.event(event(1, .tick))], tornTail: false))
    }
    @Test func aJournalHoldsOneRunAndItsHeaderComesFirst() throws {
        let store = MemoryJournalStore()
        let journal = AttemptJournal(store: store)
        #expect(throws: JournalFailure.missingHeader) { try journal.append(.event(event(0, .tick))) }
        try journal.open(header)
        #expect(throws: JournalFailure.notEmpty) { try journal.open(header) }
        #expect(throws: JournalFailure.repeatedHeader(line: 0)) { try journal.append(.opened(header)) }
        // A new run is never started over a journal that already holds one: that run is recovered instead.
        #expect(throws: JournalFailure.notEmpty) {
            _ = try PartitionDispatcher(run: F.run, enrollment: R.enrollment, clock: SteppedMonotonicClock(), endpoint: RecordingEndpoint(),
                                        journal: AttemptJournal(store: store))
        }
        // A failed write leaves the writer unsure of the store, so it reads it again before the next one.
        store.failing = true
        #expect(throws: JournalFailure.unwritable) { try journal.append(.event(event(1, .tick))) }
        store.failing = false
        try journal.append(.event(event(2, .tick)))
        #expect(try reading(store).entries == [.event(event(2, .tick))])
        #expect(JournalEntry.opened(header).event == nil && JournalEntry.event(event(2, .tick)).event == event(2, .tick))
        // The in-memory store refuses a cut while it is failing and keeps what it had.
        store.failing = true
        #expect(throws: (any Error).self) { try store.truncate(to: 0) }
        store.failing = false
        try store.truncate(to: 0)
        #expect(store.bytes?.isEmpty == true)
    }
    @Test func theFileStoreAppendsDurablyToOnePrivateFileItOwnsAndFollowsNoLink() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("attempts.journal")
        let store = FileJournalStore(file: file)
        #expect(try store.read() == nil)
        try store.truncate(to: 0)                                   // nothing there: nothing to cut
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try store.append(Data("one\n".utf8)); try store.append(Data("two\n".utf8))
        #expect(try FileJournalStore(file: file).read() == Data("one\ntwo\n".utf8))
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        try store.truncate(to: 4)
        #expect(try store.read() == Data("one\n".utf8))
        // A symbolic link, a second name for the same file and a directory are all refused.
        let link = directory.appendingPathComponent("link.journal")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(throws: FileJournalStore.Refusal.io(ELOOP)) { _ = try FileJournalStore(file: link).read() }
        #expect(throws: FileJournalStore.Refusal.io(ELOOP)) { try FileJournalStore(file: link).append(Data("x".utf8)) }
        #expect(throws: FileJournalStore.Refusal.notOwnRegularFile) { _ = try FileJournalStore(file: directory).read() }
        let second = directory.appendingPathComponent("second.journal")
        try FileManager.default.linkItem(at: file, to: second)
        #expect(throws: FileJournalStore.Refusal.notOwnRegularFile) { _ = try store.read() }
        #expect(throws: FileJournalStore.Refusal.notOwnRegularFile) { try store.append(Data("x".utf8)) }
        #expect(throws: FileJournalStore.Refusal.notOwnRegularFile) { try store.truncate(to: 0) }
        try FileManager.default.removeItem(at: second)
        #expect(try store.read() == Data("one\n".utf8))
        // An unreadable file is an unreadable journal, never an empty one.
        #expect({ if case .failure(.unreadable) = AttemptJournal(store: FileJournalStore(file: link)).read() { true } else { false } }())
    }
    @Test func aRunJournaledToARealFileIsRecoveredFromThatFileByANewProcess() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("attempts.journal")
        let clock = SteppedMonotonicClock()
        let plan = F.planned(F.selection().carved[0].partition)
        let first = try PartitionDispatcher(run: F.run, enrollment: R.enrollment, clock: clock, endpoint: RecordingEndpoint(),
                                            journal: AttemptJournal(store: FileJournalStore(file: file)))
        first.contact(F.studio)
        let running = try first.dispatch(plan, to: F.local()).get().assignment.identity
        try R.runLocal(first, running)
        // A new process: nothing is shared with the first but the file.
        let recovery = try restart(FileJournalStore(file: file)).get()
        // The header, one heartbeat, the assignment and its start; the admission it waited for is not journaled.
        #expect(recovery.records == 4 && recovery.previous == F.controller && recovery.controller == R.next)
        let ended = try #require(recovery.dispatcher.snapshot().attempts.first)
        #expect(ended.assignment.identity == running && ended.endReason == .controllerChanged)
        // The restart added the epoch change and the one known machine's disconnection.
        #expect(try reading(FileJournalStore(file: file)).records == 6)
    }
    // MARK: Restart
    @Test func aRestartEndsWhatWasRunningQuarantinesItsOwnersAndSendsNothing() throws {
        let (rig, services, residual) = try runningRig()
        let recovery = try rig.restart().get()
        let snapshot = recovery.dispatcher.snapshot()
        #expect(snapshot.controller == R.next && recovery.previous == F.controller && recovery.controller == R.next)
        #expect(snapshot.attempts.map(\.assignment.identity) == [services, residual])
        #expect(snapshot.attempts.allSatisfy { $0.phase == .finished && $0.outcome == .infrastructureInconclusive && $0.endReason == .controllerChanged && $0.cleanup == .unconfirmed })
        #expect(snapshot.workers.count == 2 && snapshot.workers.allSatisfy { $0.quarantined && !$0.connected && $0.availability == .unavailable })
        #expect(rig.restartEndpoint.events.isEmpty && rig.endpoint.events.count == 4)
        // The epoch change and both disconnections are in the journal, in that order, before anything else happens.
        let read = try reading(rig.store)
        #expect(read.entries.suffix(3).compactMap(\.event?.action) == [.controllerChanged(R.next), .disconnect(F.studio), .disconnect(F.worker)])
        let shown = recovery.content()
        #expect(row(shown, F.servicesID)?.stage == "controllerChanged" && row(shown, "unit-residual")?.stage == "controllerChanged")
        #expect(shown.studioSimulatorsHeld == 0 && !shown.fullGateProof && !shown.remoteExecutionProven)
        let summary = try #require(shown.recovery)
        #expect(summary.state == "waiting" && summary.epoch == 2 && summary.previousEpoch == 1 && summary.records == read.records - 3)
        #expect(summary.candidate == "unknown" && summary.candidateTree == nil && summary.blockers == ["candidateUnknown"] && summary.refusal == nil)
        #expect(summary.attempts.map(\.reference) == ["unit-residual#1", "unit-services#1"])
        #expect(summary.attempts.allSatisfy { $0.disposition == "reschedule" && $0.claim == "unavailable" && $0.epoch == 1 && $0.evidence == nil })
        #expect(summary.workers.map(\.state) == ["unheard", "unheard"])
        #expect(worker(summary, F.studio)?.retainedClaims == ["unit-services#1"] && worker(summary, F.worker)?.retainedClaims == ["unit-residual#1"])
    }
    @Test func nothingIsAssignedUntilTheCandidateTheMachineAndItsCleanupAreReconciled() throws {
        let (rig, services, _) = try runningRig()
        let recovery = try rig.restart().get()
        let d = recovery.dispatcher
        // 1. The candidate. Unknown assigns nothing, whoever asks and however ready they are.
        let held = d.dispatch(rig.services, to: studioAfterRestart)
        #expect(refused(held) == .recovering(.candidateUnknown) && refused(held)?.family == "recovering" && refused(held)?.detail == "candidateUnknown")
        #expect(recovery.reconcile(candidate: nil) == .unknown && recovery.reconcile(candidate: "") == .unknown)
        #expect(refused(d.dispatch(rig.services, to: studioAfterRestart)) == .recovering(.candidateUnknown))
        #expect(recovery.reconcile(candidate: F.candidate) == .confirmed(F.candidate) && recovery.candidate == .confirmed(F.candidate))
        // 2. The machine. Nobody has been heard from under the new epoch.
        #expect(refused(d.dispatch(rig.services, to: studioAfterRestart)) == .authority(.workerUnavailable))
        #expect(refused(recovery.reconcile(F.studio)) == .authority(.workerUnavailable))
        rig.restartClock.set(seconds: 2)
        recovery.heard(F.studio)
        // 3. Its cleanup. The Studio's old process may still be running, so the Studio stays quarantined.
        let quarantined = d.dispatch(rig.services, to: studioAfterRestart)
        #expect(refused(quarantined) == .authority(.workerQuarantined) && refused(quarantined)?.family == "busy")
        #expect(refused(recovery.reconcile(F.studio)) == .authority(.workerBusy))
        #expect(recovery.summary().workers.first?.state == "quarantined" && recovery.summary().state == "reconciled")
        // Only the attempt's own owner can say it stopped.
        #expect(refused(d.observe(.cleanup(confirmed: true), attempt: services, from: R.studioOwnerAfterRestart)) == .wrongOwner)
        #expect(rig.restartEndpoint.events.isEmpty && d.snapshot().attempts.count == 2)
        try d.observe(.cleanup(confirmed: true), attempt: services, from: F.studioOwner).get()
        // Recovery names its new attempt: the next generation, under the new controller epoch.
        let next = try d.dispatch(rig.services, to: studioAfterRestart).get().assignment
        #expect(next.identity.generation == 2 && next.identity.run == RunIdentity(controller: R.next, runID: F.run.runID) && next.owner == R.studioOwnerAfterRestart)
        #expect(rig.restartEndpoint.events == [.journal(F.servicesID, 2), .deliver(F.servicesID, 2, .local)])
        let summary = recovery.summary()
        #expect(attempt(summary, "unit-services#2")?.epoch == 2 && attempt(summary, "unit-services#2")?.disposition == "current")
        #expect(attempt(summary, "unit-services#1")?.disposition == "replaced" && attempt(summary, "unit-services#1")?.claim == "released")
        #expect(worker(summary, F.studio)?.state == "reconciled" && worker(summary, F.studio)?.retainedClaims == [])
    }
    // MARK: Done when — a late success from an expired generation
    @Test func aLateOrDuplicateSuccessFromAnExpiredGenerationIsRefusedBeforeAndAfterItIsReplaced() throws {
        let rig = try RecoveryRig()
        let assigned = try rig.beforeRestart()
        let recovery = try recovered(rig)
        let d = recovery.dispatcher
        let late = F.receipt(assigned.residual, rig.residual, owner: F.workerOwner)
        // Before a replacement exists the attempt is simply over.
        #expect(refused(d.collect(late)) == .alreadyFinished)
        #expect(row(recovery.content(), "unit-residual")?.notice == .init(family: "finished", detail: "alreadyFinished"))
        let replacement = try d.dispatch(rig.residual, to: studioAfterRestart).get().assignment.identity
        #expect(replacement.generation == 2 && replacement.run.controller.epoch == 2 && d.currentAttempt(of: "unit-residual") == replacement)
        // Recovery names the new attempt and the claim it could not release.
        var summary = recovery.summary()
        let old = try #require(attempt(summary, "unit-residual#1")), new = try #require(attempt(summary, "unit-residual#2"))
        #expect(old.stage == "expired" && old.disposition == "replaced" && old.claim == "unavailable" && old.epoch == 1 && old.host == "22222222" && old.location == "remote")
        #expect(new.stage == "assigned" && new.disposition == "current" && new.claim == "held" && new.epoch == 2 && new.host == "11111111" && new.location == "local")
        #expect(worker(summary, F.worker)?.retainedClaims == ["unit-residual#1"] && worker(summary, F.worker)?.state == "unheard")
        // After it, the old generation's success is stale: it touches nothing.
        #expect(refused(d.collect(late)) == .staleAttempt && d.receipt(for: assigned.residual) == nil)
        #expect(refused(d.observe(.renewed, attempt: assigned.residual, from: F.workerOwner)) == .notCurrent)
        var shown = try #require(row(recovery.content(), "unit-residual"))
        #expect(shown.generation == 2 && shown.earlierGenerations == [1] && shown.stage == "assigned" && shown.passed == nil)
        #expect(shown.notice == .init(family: "stale", detail: "staleAttempt"))
        // The replacement runs and collects normally; a second copy of its own success is refused too.
        rig.restartClock.set(seconds: 3)
        try R.runLocal(d, replacement, owner: R.studioOwnerAfterRestart)
        let result = F.receipt(replacement, rig.residual, owner: R.studioOwnerAfterRestart)
        #expect(try d.collect(result).get().kind == .executed)
        #expect(refused(d.collect(result)) == .alreadyFinished && refused(d.collect(late)) == .staleAttempt)
        shown = try #require(row(recovery.content(), "unit-residual"))
        #expect(shown.stage == "executed" && shown.passed == 2 && shown.evidence?.reference == "44444444/unit-residual#2")
        summary = recovery.summary()
        #expect(attempt(summary, "unit-residual#2")?.disposition == "kept" && attempt(summary, "unit-residual#1")?.disposition == "replaced")
        // Core's own record agrees: the expired generation never became a success.
        let records = d.snapshot().attempts.filter { $0.assignment.identity.partitionID == "unit-residual" }
        #expect(records.map(\.outcome) == [.infrastructureInconclusive, .succeeded] && records.map(\.endReason) == [.authorizationExpired, .reported])
        #expect(d.receipt(for: replacement) == result)
    }
    @Test func aDisconnectedWorkersLateSuccessIsRefusedTheSameWayAndTheReasonSurvivesARestart() throws {
        let (rig, services, residual) = try runningRig()
        let d = rig.dispatcher
        try d.lost(F.worker).get()
        #expect(row(d.content(), "unit-residual")?.stage == "disconnected")
        let late = F.receipt(residual, rig.residual, owner: F.workerOwner)
        #expect(refused(d.collect(late)) == .alreadyFinished)
        // The Worker reconnects but cannot say its process stopped, so it takes nothing.
        d.contact(F.worker)
        try d.observe(.cleanup(confirmed: false), attempt: residual, from: F.workerOwner).get()
        #expect(refused(d.dispatch(rig.residual, to: F.remote(rig.residual))) == .authority(.workerQuarantined))
        // The Studio finishes its own partition and takes the lost one as generation 2.
        _ = try d.collect(F.receipt(services, rig.services, owner: F.studioOwner)).get()
        try d.observe(.cleanup(confirmed: true), attempt: services, from: F.studioOwner).get()
        let replacement = try d.dispatch(rig.residual, to: R.local()).get().assignment.identity
        #expect(replacement.generation == 2 && refused(d.collect(late)) == .staleAttempt)
        let recovery = try rig.restart().get()
        let summary = recovery.summary()
        #expect(attempt(summary, "unit-residual#1")?.stage == "disconnected" && attempt(summary, "unit-residual#1")?.disposition == "replaced")
        #expect(attempt(summary, "unit-residual#2")?.stage == "controllerChanged" && attempt(summary, "unit-residual#2")?.disposition == "reschedule")
        #expect(attempt(summary, "unit-services#1")?.disposition == "kept")
        #expect(refused(recovery.dispatcher.collect(late)) == .staleAttempt)
    }
    // MARK: Uncertain claims
    @Test func unknownCleanupQuarantinesTheWorkerAndKeepsItsClaimUnavailable() throws {
        let rig = try RecoveryRig()
        let assigned = try rig.beforeRestart()
        let recovery = try recovered(rig)
        let d = recovery.dispatcher
        #expect(worker(recovery.summary(), F.worker)?.state == "unheard")
        recovery.heard(F.worker)
        #expect(worker(recovery.summary(), F.worker) == .init(host: "22222222", state: "quarantined", retainedClaims: ["unit-residual#1"]))
        // The Worker reports that it cannot tell whether its old process stopped.
        try d.observe(.cleanup(confirmed: false), attempt: assigned.residual, from: F.workerOwner).get()
        #expect(refused(recovery.reconcile(F.worker)) == .authority(.workerBusy))
        let again = d.dispatch(rig.residual, to: F.remote(rig.residual))
        #expect(refused(again) == .authority(.workerQuarantined) && refused(again)?.family == "busy")
        #expect(attempt(recovery.summary(), "unit-residual#1")?.claim == "unavailable")
        #expect(d.snapshot().workers.first { $0.machine == F.worker }?.quarantined == true)
        // Somebody else saying so does not release it, and nothing here ever stops a process.
        #expect(refused(d.observe(.cleanup(confirmed: true), attempt: assigned.residual, from: stranger)) == .wrongOwner)
        #expect(refused(d.observe(.cleanup(confirmed: true), attempt: assigned.residual, from: R.studioOwnerAfterRestart)) == .wrongOwner)
        #expect(worker(recovery.summary(), F.worker)?.retainedClaims == ["unit-residual#1"] && rig.restartEndpoint.events.isEmpty)
        // The Studio is unaffected: the lost Worker blocks only itself.
        #expect(worker(recovery.summary(), F.studio) == .init(host: "11111111", state: "reconciled", retainedClaims: []))
        // Only the attempt's own owner confirming cleanup releases the claim and the Worker.
        try d.observe(.cleanup(confirmed: true), attempt: assigned.residual, from: F.workerOwner).get()
        #expect(worker(recovery.summary(), F.worker) == .init(host: "22222222", state: "reconciled", retainedClaims: []))
        #expect(attempt(recovery.summary(), "unit-residual#1")?.claim == "released")
        #expect(refused(d.observe(.cleanup(confirmed: true), attempt: assigned.residual, from: F.workerOwner)) == .authority(.cleanupAlreadyConfirmed))
        let remote = try d.dispatch(rig.residual, to: F.remote(rig.residual)).get()
        #expect(remote.assignment.identity.generation == 2 && remote.location == .remote)
    }
    // MARK: What persists and what is assigned again
    @Test func aGenuineFailureAndACompletedResultPersistAndOnlyTheInconclusivePartitionIsAssignedAgain() throws {
        let rig = try RecoveryRig()
        let assigned = try rig.beforeRestart()
        let kept = try #require(rig.dispatcher.receipt(for: assigned.services)), failure = try #require(rig.dispatcher.receipt(for: assigned.digest))
        let recovery = try recovered(rig)
        let d = recovery.dispatcher
        let summary = recovery.summary()
        let services = try #require(attempt(summary, "unit-services#1")), digest = try #require(attempt(summary, "unit-digest#1"))
        #expect(services.disposition == "kept" && services.stage == "executed" && services.claim == "released")
        #expect(services.passed == 3 && services.failed == 0 && services.skipped == 0 && services.evidence == "44444444/unit-services#1")
        #expect(digest.disposition == "keptFailure" && digest.stage == "failed" && digest.passed == 1 && digest.failed == 1 && digest.evidence == "44444444/unit-digest#1")
        #expect(attempt(summary, "unit-residual#1")?.disposition == "reschedule")
        // The receipts themselves came back from the journal, for the gate step to read.
        #expect(d.receipt(for: assigned.services) == kept && d.receipt(for: assigned.digest) == failure && d.receipt(for: assigned.residual) == nil)
        let shown = recovery.content()
        #expect(row(shown, F.servicesID)?.stage == "executed" && row(shown, F.servicesID)?.evidence?.reference == "44444444/unit-services#1")
        #expect(row(shown, R.digestID)?.stage == "failed" && row(shown, R.digestID)?.failed == 1 && row(shown, R.digestID)?.evidence != nil)
        // Core still holds both as reported: neither is retried, to green or otherwise.
        let records = d.snapshot().attempts
        #expect(records.first { $0.assignment.identity == assigned.digest }?.outcome == .testFailed)
        #expect(records.first { $0.assignment.identity == assigned.digest }?.endReason == .reported)
        #expect(records.first { $0.assignment.identity == assigned.services }?.outcome == .succeeded)
        #expect(refused(d.dispatch(rig.digest, to: studioAfterRestart)) == .authority(.retryNotAllowed))
        #expect(refused(d.dispatch(rig.services, to: studioAfterRestart)) == .authority(.retryNotAllowed))
        #expect(row(recovery.content(), R.digestID)?.stage == "failed" && row(recovery.content(), R.digestID)?.notice?.family == "retry")
        #expect(rig.restartEndpoint.events.isEmpty)
        #expect(try d.dispatch(rig.residual, to: studioAfterRestart).get().assignment.identity.generation == 2)
        #expect(d.snapshot().attempts.count == 4)
    }
    @Test func aGateInterruptedByARestartIsCompleteFromTheSuccessItKeptAndTheRestFinishedAfterIt() throws {
        // B-01: Control restarts mid-gate, keeps one success from before, finishes the rest after, and asks Core
        // whether the gate is complete. Core accepts a result kept from an earlier epoch of the same controller
        // and run (signalbox-core D-05, at the pinned revision); before that it refused the whole gate.
        let rig = try RecoveryRig()
        let d = rig.dispatcher, studio = F.studioOwner, after = R.studioOwnerAfterRestart
        // Epoch 1: one partition succeeds on the Studio while the Worker runs another; nothing else has started.
        let kept = try d.dispatch(rig.services, to: R.local()).get().assignment.identity
        let lost = try d.dispatch(rig.residual, to: F.remote(rig.residual)).get().assignment.identity
        rig.clock.set(seconds: 1)
        try R.runLocal(d, kept)
        try runRemote(d, lost)
        rig.clock.set(seconds: 10)
        d.contact(F.studio)
        _ = try d.collect(F.receipt(kept, rig.services, owner: studio)).get()
        try d.observe(.cleanup(confirmed: true), attempt: kept, from: studio).get()
        rig.clock.set(seconds: 11)
        // The restart, as a real one is numbered: the same instance and the next start counter, as
        // `LinkIdentityManager.beginStart` makes it (`RecoveryRig.next` names another instance, which Core's
        // D-05 does not count as the same controller). The success is kept; the Worker's partition is assigned again.
        let restarted = ControllerIdentity(machine: F.studio, instanceID: F.controller.instanceID, epoch: 2)
        let recovery = try rig.restart(as: restarted).get()
        recovery.reconcile(candidate: F.candidate)
        rig.restartClock.set(seconds: 2)
        recovery.heard(F.studio)
        try recovery.reconcile(F.studio).get()
        let r = recovery.dispatcher
        #expect(attempt(recovery.summary(), "unit-services#1")?.disposition == "kept")
        #expect(attempt(recovery.summary(), "unit-residual#1")?.disposition == "reschedule")
        // The rest is finished under the new epoch, by the restarted Studio.
        var finished: [AttemptIdentity] = []
        for (index, planned) in [rig.digest, rig.residual].enumerated() {
            let next = try r.dispatch(planned, to: studioAfterRestart).get().assignment.identity
            rig.restartClock.set(seconds: 3 + Double(index) * 2)
            try R.runLocal(r, next, owner: after)
            _ = try r.collect(F.receipt(next, planned, owner: after)).get()
            try r.observe(.cleanup(confirmed: true), attempt: next, from: after).get()
            finished.append(next)
        }
        #expect(kept.run.controller.epoch == 1 && finished.map(\.run.controller.epoch) == [2, 2])
        #expect(finished.map(\.generation) == [1, 2] && Set(([kept, lost] + finished).map(\.run.runID)) == [F.run.runID])
        // Completeness, asked as the restarted Control's run over Core's own reading of the attempts.
        let run = RunIdentity(controller: restarted, runID: F.run.runID)
        let parts = [(rig.services, kept), (rig.digest, finished[0]), (rig.residual, finished[1])]
        let required = parts.map { planned, current in
            RequiredResultPartition(manifest: planned.manifest, manifestDigest: planned.manifestDigest, currentAttempt: current,
                                    expectedTests: F.receipt(current, planned, owner: studio).tests.map(\.identity))
        }
        let receipts = try parts.map { try #require(r.receipt(for: $0.1)) }
        let request = ResultGateRequest(run: run, candidateTree: F.candidate, plan: "Unit", required: required, authority: r.snapshot(), receipts: receipts)
        let verdict = ResultCompletenessPolicy.evaluate(request)
        #expect(verdict.verdict == .passed && verdict.diagnostics.isEmpty, Comment(rawValue: "\(verdict.diagnostics)"))
        #expect(verdict.executedTests == F.universe.count && verdict.skippedTests == 0 && !verdict.authorizesWholeRunProof)
        // The lost attempt from epoch 1 is not the current one, so naming it in place of its replacement is refused.
        var stale = required; stale[2] = RequiredResultPartition(manifest: rig.residual.manifest, manifestDigest: rig.residual.manifestDigest,
                                                                   currentAttempt: lost, expectedTests: required[2].expectedTests)
        let refused = ResultCompletenessPolicy.evaluate(ResultGateRequest(run: run, candidateTree: F.candidate, plan: "Unit", required: stale,
                                                                          authority: r.snapshot(), receipts: receipts))
        #expect(refused.verdict == .unableToVerify)
    }
    @Test func anAttemptThatNeverStartedIsAssignedAgainAfterARestart() throws {
        let rig = try RecoveryRig()
        rig.endpoint.deliveryFails = true
        #expect(refused(rig.dispatcher.dispatch(rig.services, to: R.local())) == .deliveryFailed)
        let first = try #require(rig.dispatcher.currentAttempt(of: F.servicesID))
        #expect(try reading(rig.store).entries.last == .event(event(0, .complete(first, .neverStarted))))
        let recovery = try rig.restart().get()
        recovery.reconcile(candidate: F.candidate)
        rig.restartClock.set(seconds: 2)
        recovery.heard(F.studio)
        let found = try #require(attempt(recovery.summary(), "unit-services#1"))
        #expect(found.stage == "neverStarted" && found.disposition == "reschedule" && found.claim == "unavailable")
        try recovery.dispatcher.observe(.cleanup(confirmed: true), attempt: first, from: F.studioOwner).get()
        #expect(try recovery.dispatcher.dispatch(rig.services, to: studioAfterRestart).get().assignment.identity.generation == 2)
    }
    @Test func aChangedCandidateAssignsNothingAndCarriesNoJournaledResultOver() throws {
        let rig = try RecoveryRig()
        try rig.beforeRestart()
        let recovery = try recovered(rig)
        let d = recovery.dispatcher
        #expect(recovery.reconcile(candidate: "another-tree") == .changed("another-tree"))
        let old = d.dispatch(rig.residual, to: studioAfterRestart)
        #expect(refused(old) == .recovering(.candidateChanged) && refused(old)?.family == "candidate" && refused(old)?.detail == "candidateChanged")
        // A product for the new tree is not this run's to assign either: its journal is for another candidate.
        let moved = F.planned(rig.residual.manifest.partition, candidate: "another-tree")
        #expect(refused(d.dispatch(moved, to: studioAfterRestart)) == .recovering(.candidateChanged))
        let summary = recovery.summary()
        #expect(summary.state == "waiting" && summary.candidate == "changed" && summary.candidateTree == "another-tree" && summary.blockers == ["candidateChanged"])
        #expect(summary.attempts.count == 3 && summary.attempts.allSatisfy { $0.disposition == "superseded" })
        #expect(rig.restartEndpoint.events.isEmpty && d.snapshot().attempts.count == 3)
        // Confirmed for the journaled tree, only that tree's products are assigned.
        #expect(recovery.reconcile(candidate: F.candidate) == .confirmed(F.candidate))
        #expect(refused(d.dispatch(moved, to: studioAfterRestart)) == .recovering(.candidateChanged))
        #expect(try d.dispatch(rig.residual, to: studioAfterRestart).get().assignment.identity.generation == 2)
        // A run that had assigned nothing has no journaled candidate to disagree with.
        let fresh = try RecoveryRig()
        let empty = try fresh.restart().get()
        #expect(empty.reconcile(candidate: "any-tree") == .confirmed("any-tree") && empty.summary().attempts.isEmpty)
    }
    // MARK: Draining
    @Test func aDrainRequestedBeforeTheRestartStillHoldsAfterItAndNeverCancelsWhatIsRunning() throws {
        let rig = try RecoveryRig()
        try rig.beforeRestart(drain: true)
        let recovery = try recovered(rig)
        let d = recovery.dispatcher
        let stopped = d.dispatch(rig.residual, to: studioAfterRestart)
        #expect(refused(stopped) == .authority(.admissionStopped) && refused(stopped)?.family == "stopped")
        var summary = recovery.summary()
        #expect(summary.state == "drained" && summary.admission == "draining" && summary.drainComplete && summary.blockers == ["draining"])
        // A finished drain frees no claim: the lost Worker's is still unavailable.
        #expect(worker(summary, F.worker)?.retainedClaims == ["unit-residual#1"] && rig.restartEndpoint.events.isEmpty)
        // Paused is a third state; reopening admission is an explicit, journaled decision.
        try d.setAdmission(.paused).get()
        summary = recovery.summary()
        #expect(summary.state == "paused" && summary.blockers == ["paused"] && !summary.drainComplete)
        #expect(refused(d.dispatch(rig.residual, to: studioAfterRestart)) == .authority(.admissionStopped))
        try d.setAdmission(.accepting).get()
        #expect(recovery.summary().state == "reconciled" && recovery.summary().blockers.isEmpty)
        let running = try d.dispatch(rig.residual, to: studioAfterRestart).get().assignment.identity
        try R.runLocal(d, running, owner: R.studioOwnerAfterRestart)
        // Draining closes admission only. The running attempt keeps running and its result is still taken.
        try d.setAdmission(.draining).get()
        summary = recovery.summary()
        #expect(summary.state == "draining" && !summary.drainComplete && attempt(summary, "unit-residual#2")?.stage == "running")
        #expect(try d.collect(F.receipt(running, rig.residual, owner: R.studioOwnerAfterRestart)).get().kind == .executed)
        #expect(recovery.summary().state == "drained" && recovery.summary().drainComplete)
        #expect(try reading(rig.store).entries.compactMap(\.event?.action).filter { if case .admission = $0 { true } else { false } }
                == [.admission(.draining), .admission(.paused), .admission(.accepting), .admission(.draining)])
    }
    // MARK: Epochs
    @Test func aSecondRestartReplaysBothEpochsAndGenerationsKeepIncreasing() throws {
        let rig = try RecoveryRig()
        try rig.beforeRestart()
        let second = try recovered(rig)
        let replacement = try second.dispatcher.dispatch(rig.residual, to: studioAfterRestart).get().assignment.identity
        try R.runLocal(second.dispatcher, replacement, owner: R.studioOwnerAfterRestart)
        // The journal now belongs to epoch 2: the same epoch, an older one or another machine cannot take it over.
        #expect(refused(rig.restart()) == .controllerNotNewer && refused(rig.restart())?.family == "epoch")
        #expect(refused(rig.restart(as: F.controller)) == .controllerNotNewer)
        let elsewhere = ControllerIdentity(machine: F.worker, instanceID: UUID(), epoch: 9)
        #expect(refused(rig.restart(as: elsewhere)) == .controllerNotNewer)
        let before = try reading(rig.store).records
        let third = ControllerIdentity(machine: F.studio, instanceID: UUID(uuidString: "77777777-7777-7777-7777-777777777777")!, epoch: 3)
        let clock = SteppedMonotonicClock()
        let recovery = try rig.restart(as: third, clock: clock).get()
        #expect(recovery.previous == R.next && recovery.controller == third && recovery.records == before)
        recovery.reconcile(candidate: F.candidate)
        clock.set(seconds: 1)
        recovery.heard(F.studio)
        var summary = recovery.summary()
        #expect(summary.epoch == 3 && summary.previousEpoch == 2)
        #expect(summary.attempts.filter { $0.partition == "unit-residual" }.map(\.stage) == ["expired", "controllerChanged"])
        #expect(summary.attempts.filter { $0.partition == "unit-residual" }.map(\.epoch) == [1, 2])
        #expect(attempt(summary, "unit-digest#1")?.disposition == "keptFailure" && attempt(summary, "unit-services#1")?.disposition == "kept")
        try recovery.dispatcher.observe(.cleanup(confirmed: true), attempt: replacement, from: R.studioOwnerAfterRestart).get()
        let owner = QualifiedProcessIdentity(machine: F.studio, bootGeneration: F.boot, processID: 4_500, startNanoseconds: 12_000)
        let next = try recovery.dispatcher.dispatch(rig.residual, to: R.local(owner: owner)).get().assignment.identity
        #expect(next.generation == 3 && next.run.controller == third)
        summary = recovery.summary()
        #expect(summary.attempts.filter { $0.partition == "unit-residual" }.map(\.disposition) == ["replaced", "replaced", "current"])
        // A late success from either earlier generation is still stale.
        #expect(refused(recovery.dispatcher.collect(F.receipt(replacement, rig.residual, owner: R.studioOwnerAfterRestart))) == .staleAttempt)
    }
    @Test func timeNeverRunsBackwardsAfterARestartEvenWhenTheProcessClockStartsOver() throws {
        let base = SteppedMonotonicClock()
        base.set(seconds: 4)
        let resumed = ResumedClock(base, after: 101_000_000_000)
        #expect(resumed.nowNanoseconds() == 101_000_000_000)
        base.set(seconds: 9)
        #expect(resumed.nowNanoseconds() == 106_000_000_000)
        base.set(seconds: 1)
        #expect(resumed.nowNanoseconds() == 101_000_000_000 && resumed.floor == 101_000_000_000)
        // A clock that kept counting through the restart is already past the journal and is used as it is.
        let counting = SteppedMonotonicClock()
        counting.set(seconds: 250)
        let kept = ResumedClock(counting, after: 101_000_000_000)
        #expect(kept.nowNanoseconds() == 250_000_000_000)
        counting.set(seconds: 300)
        #expect(kept.nowNanoseconds() == 300_000_000_000)
        // Through a real restart: Core accepts every event after it, none is refused as a clock regression.
        let rig = try RecoveryRig()
        try rig.beforeRestart()
        let recovery = try rig.restart().get()
        #expect(recovery.dispatcher.snapshot().atNanoseconds == 101_000_000_000)
        rig.restartClock.set(seconds: 2)
        recovery.heard(F.studio)
        let snapshot = recovery.dispatcher.snapshot()
        #expect(snapshot.atNanoseconds == 103_000_000_000 && snapshot.workers.first { $0.machine == F.studio }?.availability == .fresh)
        // The restarted clock still expires what is not renewed: 90 s after its assignment the new attempt ends.
        recovery.reconcile(candidate: F.candidate)
        try recovery.reconcile(F.studio).get()
        let again = try recovery.dispatcher.dispatch(rig.residual, to: studioAfterRestart).get().assignment.identity
        rig.restartClock.set(seconds: 93)
        #expect(recovery.dispatcher.snapshot().attempts.first { $0.assignment.identity == again }?.endReason == .authorizationExpired)
        #expect(try reading(rig.store).entries.last == .event(AttemptEvent(atNanoseconds: 194_000_000_000, action: .tick)))
    }
    @Test func aJournalThatDoesNotReplayIntoAConsistentHistoryIsRefused() throws {
        let plan = F.planned(F.selection().carved[0].partition)
        let placement = JournaledPlacement(manifest: plan.manifest, manifestDigest: plan.manifestDigest, location: .local)
        let identity = AttemptIdentity(run: F.run, partitionID: F.servicesID, generation: 1)
        let assignment = AttemptAssignment(identity: identity, owner: F.studioOwner)
        let receipt = F.receipt(identity, plan, owner: F.studioOwner)
        let outcome = CollectedOutcome(kind: .executed, passed: 3, failed: 0, skipped: 0, evidence: EvidenceIdentity(
            run: F.run.runID.uuidString.lowercased(), partition: F.servicesID, generation: 1, owner: "4100@1000", manifestDigest: "abc",
            candidateTree: F.candidate, plan: "Unit", configuration: "Debug", bundlePaths: ["ServiceTests.xctest"]))
        let heard = JournalEntry.event(event(0, .heartbeat(F.studio)))
        let assigned = JournalEntry.assigned(event(0, .assign(assignment)), placement)
        let started = JournalEntry.event(event(1, .start(identity)))
        func record(_ entries: [JournalEntry], header opened: JournalHeader = header) throws -> RecoveryRefusal? { refused(restart(try journal(entries, header: opened))) }
        // The whole history, written honestly, recovers.
        let honest = try restart(try journal([heard, assigned, started, .collected(event(2, .complete(identity, .succeeded)), outcome, receipt)])).get()
        #expect(honest.dispatcher.receipt(for: identity) == receipt && honest.summary().attempts.first?.disposition == "kept")
        // Core refuses the event: an attempt nobody assigned, or time running backwards.
        #expect(try record([started]) == .inconsistent(record: 2))
        #expect(try record([.event(event(5, .heartbeat(F.studio))), .event(event(4, .heartbeat(F.studio)))]) == .inconsistent(record: 3))
        #expect(try record([.collected(event(2, .complete(identity, .succeeded)), outcome, receipt)]) == .inconsistent(record: 2))
        // An assignment with no product, a product its digest does not name, another run's or another partition's.
        #expect(try record([heard, .event(event(0, .assign(assignment)))]) == .inconsistent(record: 3))
        let other = F.planned(F.selection().residual!.partition)
        #expect(try record([heard, .assigned(event(0, .assign(assignment)), JournaledPlacement(manifest: plan.manifest, manifestDigest: other.manifestDigest, location: .local))])
                == .inconsistent(record: 3))
        #expect(try record([heard, .assigned(event(0, .assign(assignment)), JournaledPlacement(manifest: other.manifest, manifestDigest: other.manifestDigest, location: .local))])
                == .inconsistent(record: 3))
        let foreign = AttemptAssignment(identity: AttemptIdentity(run: RunIdentity(controller: F.controller, runID: UUID()), partitionID: F.servicesID, generation: 1), owner: F.studioOwner)
        #expect(try record([heard, .assigned(event(0, .assign(foreign)), placement)]) == .inconsistent(record: 3))
        #expect(try record([.assigned(event(0, .heartbeat(F.studio)), placement)]) == .inconsistent(record: 2))
        // A result with no receipt, a receipt for another attempt, an outcome the completion does not match, a second result.
        #expect(try record([heard, assigned, started, .event(event(2, .complete(identity, .succeeded)))]) == .inconsistent(record: 5))
        #expect(try record([heard, assigned, started, .event(event(2, .complete(identity, .testFailed)))]) == .inconsistent(record: 5))
        let elsewhere = F.receipt(AttemptIdentity(run: F.run, partitionID: F.servicesID, generation: 7), plan, owner: F.studioOwner)
        #expect(try record([heard, assigned, started, .collected(event(2, .complete(identity, .succeeded)), outcome, elsewhere)]) == .inconsistent(record: 5))
        #expect(try record([heard, assigned, started, .collected(event(2, .complete(identity, .testFailed)), outcome, receipt)]) == .inconsistent(record: 5))
        #expect(try record([heard, assigned, started, .collected(event(2, .heartbeat(F.studio)), outcome, receipt)]) == .inconsistent(record: 5))
        // A policy Core will not run under.
        let invalid = JournalHeader(controller: F.controller, runID: F.run.runID, policy: AttemptPolicy(heartbeatIntervalNanoseconds: 0))
        #expect(try record([], header: invalid) == .inconsistent(record: 1))
        #expect(RecoveryRefusal.inconsistent(record: 5).family == "inconsistent" && RecoveryRefusal.inconsistent(record: 5).detail == "record 5")
    }
    @Test func aRestartThatCannotBeJournaledChangesNothing() throws {
        let rig = try RecoveryRig()
        try rig.beforeRestart()
        let before = rig.store.bytes
        rig.store.failing = true
        #expect(refused(rig.restart()) == .unrecorded && refused(rig.restart())?.family == "unwritable")
        #expect(rig.store.bytes == before && rig.restartEndpoint.events.isEmpty)
        rig.store.failing = false
        #expect(try rig.restart().get().controller == R.next)
    }
    // MARK: Replay and presentation
    @Test func everyRecoveryScenarioRunsTheRealJournalAndRecoveryAndIsDeterministic() throws {
        for name in RecoveryReplay.scenarios {
            let first = try RecoveryReplay.run(name), second = try RecoveryReplay.run(name)
            #expect(first == second && first.recovery != nil, Comment(rawValue: name))
            #expect(try first.json() == second.json() && !first.fullGateProof && !first.remoteExecutionProven)
            #expect(try JSONDecoder.pairing.decode(PartitionContent.self, from: first.json()) == first)
        }
        #expect(throws: (any Error).self) { try RecoveryReplay.run("nope") }
        #expect(RecoveryReplay.scenarios == ["restarted", "recovered", "drained", "damaged"])
        let restarted = try RecoveryReplay.run("restarted"), waiting = try #require(restarted.recovery)
        #expect(waiting.state == "waiting" && waiting.epoch == 2 && waiting.previousEpoch == 1 && waiting.blockers == ["candidateUnknown"])
        #expect(waiting.attempts.map(\.reference) == ["unit-digest#1", "unit-residual#1", "unit-services#1"])
        #expect(waiting.attempts.map(\.disposition) == ["keptFailure", "reschedule", "kept"] && waiting.workers.map(\.state) == ["unheard", "unheard"])
        #expect(row(restarted, "unit-residual")?.stage == "expired" && row(restarted, "unit-residual")?.notice == .init(family: "recovering", detail: "candidateUnknown"))
        let recovered = try RecoveryReplay.run("recovered"), account = try #require(recovered.recovery)
        #expect(account.state == "reconciled" && account.candidate == "confirmed" && account.candidateTree == F.candidate && account.blockers.isEmpty)
        #expect(account.attempts.map(\.reference) == ["unit-digest#1", "unit-residual#1", "unit-residual#2", "unit-services#1"])
        #expect(account.attempts.map(\.disposition) == ["keptFailure", "replaced", "current", "kept"])
        #expect(account.attempts.map(\.claim) == ["released", "unavailable", "held", "released"] && account.attempts.map(\.epoch) == [1, 1, 2, 1])
        #expect(account.workers == [.init(host: "11111111", state: "reconciled", retainedClaims: []),
                                    .init(host: "22222222", state: "quarantined", retainedClaims: ["unit-residual#1"])])
        let residual = try #require(row(recovered, "unit-residual"))
        #expect(residual.stage == "running" && residual.generation == 2 && residual.earlierGenerations == [1] && residual.location == "local")
        #expect(residual.notice == .init(family: "stale", detail: "staleAttempt") && residual.holdsStudioSimulator && recovered.studioSimulatorsHeld == 1)
        #expect(row(recovered, R.digestID)?.stage == "failed" && row(recovered, R.digestID)?.notice?.family == "retry")
        #expect(row(recovered, R.digestID)?.evidence?.reference == "44444444/unit-digest#1" && row(recovered, F.servicesID)?.stage == "executed")
        let drained = try RecoveryReplay.run("drained"), drain = try #require(drained.recovery)
        #expect(drain.state == "drained" && drain.admission == "draining" && drain.drainComplete && drain.blockers == ["draining"])
        #expect(row(drained, "unit-residual")?.notice?.family == "stopped" && row(drained, "unit-residual")?.generation == 1)
        #expect(drain.workers.last == .init(host: "22222222", state: "unheard", retainedClaims: ["unit-residual#1"]))
        let damaged = try RecoveryReplay.run("damaged"), refusal = try #require(damaged.recovery)
        #expect(damaged.rows.isEmpty && damaged.studioSimulatorsHeld == 0 && refusal.state == "refused" && refusal.refusal == "corrupt")
        #expect(refusal.refusalDetail == "outOfSequence(line: 3)" && refusal.blockers == ["corrupt"] && refusal.attempts.isEmpty && refusal.epoch == 2)
        #expect(refusal.previousEpoch == nil && refusal.records == 0)
    }
    @Test func theLauncherAcceptsOneRecoveryFixtureAndNeverCombinesItWithAnotherSource() throws {
        let options = try PreviewOptions.parse(["--recovery-fixture", "recovered", "--capture", "/o.json", "--capture-format", "inspector-json"])
        #expect(options.recoveryFixture == "recovered" && options.captureFormat == .inspectorJSON && options.partitionFixture == nil)
        #expect(try PreviewOptions.parse(["--partition-fixture", "plan"]).recoveryFixture == nil)
        #expect(throws: (any Error).self) { try PreviewOptions.parse(["--recovery-fixture", "other"]) }
        for other in [["--fixture", "idle"], ["--pairing-replay", "/s.json"], ["--readiness-replay", "/s.json"], ["--observe", "live"], ["--service", "live"],
                      ["--partition-fixture", "plan"], ["--transfer-fixture", "sent", "--transfer-scratch", "/t"], ["--gate-fixture", "exact", "--gate-evidence", "/g"]] {
            #expect(throws: (any Error).self, Comment(rawValue: other[0])) { try PreviewOptions.parse(["--recovery-fixture", "recovered"] + other) }
        }
        let png = FileManager.default.temporaryDirectory.appendingPathComponent("recovery-\(UUID().uuidString).png")
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("recovery-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: png); try? FileManager.default.removeItem(at: json) }
        let content = try RecoveryReplay.run("recovered")
        try NativeCapture.write(PreviewOptions.parse(["--recovery-fixture", "recovered", "--capture", png.path]), partition: content)
        try NativeCapture.write(PreviewOptions.parse(["--recovery-fixture", "recovered", "--capture", json.path, "--capture-format", "inspector-json"]), partition: content)
        #expect(try Data(contentsOf: png).count > 10_000 && Data(contentsOf: json) == content.json())
        // The export carries the whole account, including what a render has no room for.
        let exported = try JSONDecoder.pairing.decode(PartitionContent.self, from: Data(contentsOf: json))
        #expect(exported.recovery?.attempts.count == 4 && exported.rows.count == 3)
    }
    @Test func everyRecoveryLabelResolvesInFiveLocalesAndTheCardRendersInEach() throws {
        var keys = ["Recovery", "Recovery replay is not gate or landing evidence.", "recovery.title", "recovery.overview", "recovery.note", "recovery.epoch",
                    "recovery.epoch.refused", "recovery.torn", "recovery.attempt", "recovery.worker", "recovery.claims", "recovery.more",
                    "recovery.admission.paused", "recovery.admission.draining", "partition.refusal.recovering", "partition.refusal.candidate",
                    "partition.refusal.unrecorded"]
        let states = ["refused", "waiting", "reconciled", "paused", "draining", "drained"]
        let dispositions = ["kept", "keptFailure", "reschedule", "replaced", "current", "superseded"]
        let refusals = ["unreadable", "corrupt", "inconsistent", "empty", "epoch", "unwritable"]
        keys += states.map { "recovery.state." + $0 } + dispositions.map { "recovery.disposition." + $0 }
        keys += ["held", "released", "unavailable"].map { "recovery.claim." + $0 } + ["unheard", "quarantined", "reconciled"].map { "recovery.worker." + $0 }
        keys += ["unknown", "confirmed", "changed"].map { "recovery.candidate." + $0 } + refusals.map { "recovery.refusal." + $0 }
        // Every family recovery and the journaled dispatcher can emit has a label.
        let emitted: [RecoveryRefusal] = [.journal(.unreadable), .journal(.malformed(line: 1)), .journal(.tooLarge), .journal(.brokenChain(line: 2)),
                                          .nothingToRecover, .inconsistent(record: 2), .controllerNotNewer, .unrecorded]
        #expect(Set(emitted.map(\.family)) == Set(refusals))
        #expect(Set(RecoveryBlocker.allCases.map { DispatchRefusal.recovering($0).family }) == ["recovering", "candidate"])
        #expect(CollectionRefusal.journalFailed.family == "unrecorded")
        // The scenarios between them show every state but paused and every disposition but superseded; those are built here.
        let scenarios = try RecoveryReplay.scenarios.map { try RecoveryReplay.run($0) }
        #expect(Set(scenarios.compactMap(\.recovery?.state)) == ["waiting", "reconciled", "drained", "refused"])
        var renders: [Data] = []
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            // Outside English a state, disposition or refusal never reads as the English text unchanged.
            for key in (states.map { "recovery.state." + $0 } + dispositions.map { "recovery.disposition." + $0 } + refusals.map { "recovery.refusal." + $0 }) where language != "en" {
                #expect(PreviewStrings.text(key, language: language) != PreviewStrings.text(key), Comment(rawValue: language + " " + key))
            }
            for scenario in scenarios { #expect(try NativeCapture.png(CardContent.partition(scenario), language: language).count > 10_000) }
            renders.append(try NativeCapture.png(CardContent.partition(scenarios[1]), language: language))
        }
        #expect(Set(renders).count == 5)
        #expect(PreviewStrings.text("recovery.state.drained", language: "de") == "Leerung abgeschlossen: kein Versuch läuft")
        #expect(PreviewStrings.text("recovery.epoch", language: "ja").contains("%3$lld"))
        // A recovery replay is carried by the partition card under its own header and disclaimer.
        let card = CardContent.partition(scenarios[1])
        #expect(card.headerKey == "Recovery" && card.footerKey == "Recovery replay is not gate or landing evidence." && card.accessibilityKey == "recovery.title")
        #expect(card.detailKey == "recovery.overview" && card.noteKey == "recovery.note" && card.statusKey == "Unknown" && card.jobCount == nil)
        #expect(card.partition == scenarios[1] && card.gate == nil)
        #expect(CardContent.partition(try PartitionReplay.run("plan")).headerKey == "Unit partitions")
    }
    @Test func recoveryWordingNeverClaimsMoreThanIsKnown() throws {
        #expect(PreviewStrings.text("recovery.claim.unavailable") == "Cleanup not confirmed: claim kept unavailable")
        #expect(PreviewStrings.text("recovery.disposition.reschedule").contains("unknown"))
        #expect(PreviewStrings.text("recovery.disposition.keptFailure") == "Failure kept, never retried")
        #expect(PreviewStrings.text("recovery.note").contains("No process was stopped"))
        #expect(PreviewStrings.text("recovery.state.drained") == "Drain complete: no attempt is running")
        #expect(PreviewStrings.text("recovery.state.draining").contains("running ones continue"))
        for key in ["recovery.state.reconciled", "recovery.disposition.kept", "recovery.claim.released", "recovery.worker.reconciled", "recovery.state.drained"] {
            let label = PreviewStrings.text(key)
            for word in ["passed", "gate", "landed", "accepted", "proof"] { #expect(!label.localizedCaseInsensitiveContains(word), Comment(rawValue: label)) }
        }
        // An attempt whose cleanup is unconfirmed never reads as released, whatever else is true of it.
        let recovered = try #require(try RecoveryReplay.run("recovered").recovery)
        #expect(recovered.attempts.filter { $0.claim == "released" }.allSatisfy { $0.stage == "executed" || $0.stage == "failed" })
        #expect(attempt(recovered, "unit-residual#1")?.claim == "unavailable")
    }
    @Test func theRecoveryAccountAnnouncesItselfForAssistiveTechnologyAndTruncates() throws {
        let recovered = try #require(try RecoveryReplay.run("recovered").recovery)
        #expect(PartitionPanel.accessibilityText(recovered)
                == "Reconciled: new attempts may be assigned, Candidate unchanged: fixture-tree-0001, Claims kept unavailable: unit-residual#1")
        #expect(PartitionPanel.accessibilityText(recovered, language: "de").hasPrefix("Abgeglichen: neue Versuche können zugewiesen werden, Kandidat unverändert: fixture-tree-0001"))
        #expect(PartitionPanel.accessibilityText(try #require(attempt(recovered, "unit-residual#1")))
                == "unit-residual#1, Authority expired, outcome unknown, Replaced by a newer generation, Cleanup not confirmed: claim kept unavailable")
        #expect(PartitionPanel.accessibilityText(try #require(attempt(recovered, "unit-digest#1")), language: "fr")
                == "unit-digest#1, Échec : un test a échoué, Échec conservé, jamais relancé, Nettoyage confirmé, 44444444/unit-digest#1")
        // One row fits under the account: the partition whose late result was refused, else the first.
        let replayed = try RecoveryReplay.run("recovered")
        #expect(PartitionPanel.shownRows(replayed).map(\.partition) == ["unit-residual"] && replayed.rows.first?.partition == R.digestID)
        #expect(PartitionPanel.shownRows(try RecoveryReplay.run("restarted")).map(\.partition) == [R.digestID])
        var plain = replayed
        plain.recovery = nil
        #expect(PartitionPanel.shownRows(plain).map(\.partition) == replayed.rows.map(\.partition))
        let waiting = try #require(try RecoveryReplay.run("restarted").recovery)
        #expect(PartitionPanel.accessibilityText(waiting)
                == "Not reconciled yet: nothing is assigned, The run's candidate is not confirmed yet, Claims kept unavailable: unit-residual#1")
        let refused = try #require(try RecoveryReplay.run("damaged").recovery)
        #expect(PartitionPanel.accessibilityText(refused) == "Recovery refused: nothing is assigned, The attempt journal is damaged and is not trusted")
        // S-39: the colours are palette roles; the green, red and orange they replace stay three apart.
        #expect(PartitionPanel.recoveryRole("reconciled") == .text && PartitionPanel.recoveryRole("keptFailure") == .attention && PartitionPanel.recoveryRole("refused") == .attention)
        #expect(PartitionPanel.recoveryRole("unavailable") == .unconfirmed && PartitionPanel.recoveryRole("waiting") == .unconfirmed)
        // More attempts and machines than a render has room for, a torn journal, a pause and a changed candidate.
        var content = try RecoveryReplay.run("recovered")
        let many = (1...9).map { index in
            RecoveryContent.Attempt(reference: "p\(index)#1", partition: "p\(index)", generation: 1, epoch: 1, location: "remote", host: "22222222", stage: "expired",
                                    disposition: "superseded", claim: "unavailable", passed: nil, failed: nil, skipped: nil, evidence: nil)
        }
        let machines = (1...5).map { RecoveryContent.Worker(host: "0000000\($0)", state: "unheard", retainedClaims: ["p\($0)#1"]) }
        content.recovery = RecoveryContent(state: "paused", epoch: 3, previousEpoch: 2, records: 40, tornTail: true, candidate: "changed", candidateTree: "t",
                                           admission: "paused", drainComplete: false, blockers: ["candidateChanged", "paused"], attempts: many, workers: machines,
                                           refusal: nil, refusalDetail: nil)
        #expect(many.count > PartitionPanel.renderedAttemptLimit && machines.count > PartitionPanel.renderedWorkerLimit)
        #expect(content.rows.count > PartitionPanel.renderedRowLimitAfterRecovery)
        #expect(try NativeCapture.png(CardContent.partition(content)).count > 10_000)
        #expect(PartitionPanel.accessibilityText(try #require(content.recovery)).hasPrefix("Paused: no new attempts, The candidate changed"))
        content.recovery = RecoveryContent(state: "draining", epoch: 2, previousEpoch: 1, records: 4, tornTail: false, candidate: "unknown", candidateTree: nil,
                                           admission: "draining", drainComplete: false, blockers: ["draining"], attempts: [], workers: [], refusal: nil, refusalDetail: nil)
        #expect(try NativeCapture.png(CardContent.partition(content)).count > 10_000)
        #expect(many[0].id == "p1#1" && machines[0].id == "00000001")
    }
}
