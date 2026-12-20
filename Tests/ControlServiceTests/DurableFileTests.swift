import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// B-49: the Studio's trust records are replaced through a private temporary file that is flushed to the drive
// (F_FULLFSYNC, else fsync), renamed into place, and then the folder is flushed. Every test records the calls
// through the helper's seam and forwards them to the system, inside its own temporary folder; none touches a real
// record, the Keychain or a pairing. No power is interrupted: these are the contract, not a power-loss trial.

/// Where a recorded call landed: the temporary file (by name) or the folder.
private enum Target: Equatable, Sendable, CustomStringConvertible {
    case file(String), folder
    init(_ descriptor: Int32) {
        var status = stat()
        if fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFDIR { self = .folder; return }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        self = fcntl(descriptor, F_GETPATH, &path) == 0 ? .file(URL(fileURLWithPath: String(cString: path)).lastPathComponent) : .file("?")
    }
    var isFile: Bool { if case .file = self { true } else { false } }
    var description: String { switch self { case .file(let name): "file(\(name))"; case .folder: "folder" } }
}
private enum Call: Equatable, CustomStringConvertible {
    case fullSync(Target), sync(Target), rename(from: String, to: String)
    var description: String {
        switch self {
        case .fullSync(let target): "fullSync(\(target))"
        case .sync(let target): "sync(\(target))"
        case .rename(let from, let to): "rename(\(from) -> \(to))"
        }
    }
}
/// Records each call, fails the ones asked for and forwards the rest to the system.
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Call] = []
    var calls: [Call] { lock.withLock { recorded } }
    func durable(fullSyncFails: @escaping @Sendable (Target) -> Bool = { _ in false },
                 syncFails: @escaping @Sendable (Target) -> Bool = { _ in false }) -> DurableFile {
        DurableFile(calls: .init(
            fullSync: { [self] descriptor in
                let target = Target(descriptor)
                lock.withLock { recorded.append(.fullSync(target)) }
                return fullSyncFails(target) ? -1 : DurableFile.system.calls.fullSync(descriptor)
            },
            sync: { [self] descriptor in
                let target = Target(descriptor)
                lock.withLock { recorded.append(.sync(target)) }
                return syncFails(target) ? -1 : DurableFile.system.calls.sync(descriptor)
            },
            rename: { [self] folder, from, to in
                lock.withLock { recorded.append(.rename(from: from, to: to)) }
                return DurableFile.system.calls.rename(folder, from, to)
            }))
    }
}
private func scratch() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("control-durable-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    return folder
}
private func mode(_ file: URL) throws -> Int {
    try #require(FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int)
}

/// The six records B-49 names, each saved through its own store.
enum TrustRecord: String, CaseIterable, Sendable {
    case pairing, linkIdentity, linkState, delivery, deviceInventory, monitorViewers
    var name: String {
        switch self {
        case .pairing: "pairing-records.json"
        case .linkIdentity: "link-identity.json"
        case .linkState: "link-state.json"
        case .delivery: "delivery.json"
        case .deviceInventory: "physical-device-inventory.json"
        case .monitorViewers: "monitor-viewers.json"
        }
    }
    /// Saves one record in `folder` the way the service does; true when its store reports it saved.
    func save(in folder: URL, _ durable: DurableFile) -> Bool {
        let url = folder.appendingPathComponent(name)
        switch self {
        case .pairing:
            return (try? FilePairingStore(url: url, durable: durable).save([])) != nil
        case .linkIdentity:
            let record = LinkIdentityRecord(installationID: UUID(), instanceID: UUID(), startCounter: 3)
            return (try? FileLinkIdentityRecordStore(url: url, durable: durable).save(record)) != nil
        case .linkState:
            let link = LinkSnapshot(state: "listening", port: 4433, startCounter: 1, error: nil, identity: LinkIdentityContent(.setupNeeded(.notCreated)),
                                    pairing: PairingContent(records: [], events: [], now: Date(timeIntervalSince1970: 1_800_000_000)),
                                    workers: WorkerContent(workers: [], capacity: CapacityGrouping(studioPlaces: nil, rows: [])))
            let export = LinkExport(writtenAt: Date(timeIntervalSince1970: 1_800_000_000), processID: 4242, epoch: UUID(), revision: 1,
                                    studio: .notObserved, link: link)
            return LinkStateFile(url: url, durable: durable).write(export)
        case .delivery:
            return (try? ReceivedResult.writeDelivery(Data(#"{"delivered":true}"#.utf8), in: folder, durable: durable)) != nil
        case .deviceInventory:
            return DeviceInventoryCache(file: url, durable: durable).save(Data(#"{"devices":[]}"#.utf8))
        case .monitorViewers:
            let registry = MonitorViewerRegistry(studio: MonitorStudio(id: UUID(), name: "Test Studio"), viewers: [])
            return (try? FileMonitorViewerStore(url: url, durable: durable).save(registry)) != nil
        }
    }
}

@Suite struct DurableFileTests {
    @Test(arguments: TrustRecord.allCases)
    func eachRecordIsWrittenPrivatelyThroughAFlushedTemporaryFileThenTheFolderIsFlushed(_ record: TrustRecord) throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = Recorder()
        #expect(record.save(in: folder, recorder.durable()))
        #expect(try mode(folder.appendingPathComponent(record.name)) == 0o600, "\(record) is readable by others")
        let calls = recorder.calls
        guard calls.count == 3, case .fullSync(.file(let temporary)) = calls[0] else {
            Issue.record("\(record): expected fullSync(temporary file), rename, fullSync(folder); got \(calls)"); return
        }
        #expect(temporary.hasPrefix("." + record.name + ".") && temporary.hasSuffix(".tmp"), Comment(rawValue: temporary))
        #expect(calls[1] == .rename(from: temporary, to: record.name) && calls[2] == .fullSync(.folder), Comment(rawValue: "\(calls)"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".tmp") }.isEmpty)
    }

    @Test(arguments: TrustRecord.allCases)
    func eachRecordFallsBackToFsyncWhenTheDriveRefusesAFullSync(_ record: TrustRecord) throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = Recorder()
        #expect(record.save(in: folder, recorder.durable(fullSyncFails: { _ in true })))
        let calls = recorder.calls
        guard calls.count == 5, case .fullSync(.file(let temporary)) = calls[0] else {
            Issue.record("\(record): expected a full sync then fsync for the file and for the folder; got \(calls)"); return
        }
        #expect(calls[1...] == [.sync(.file(temporary)), .rename(from: temporary, to: record.name), .fullSync(.folder), .sync(.folder)],
                Comment(rawValue: "\(calls)"))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(record.name).path))
    }

    @Test(arguments: TrustRecord.allCases)
    func aFailingSyncIsReportedAndLeavesThePreviousRecordAsItWas(_ record: TrustRecord) throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(record.name)
        let previous = Data("previous record".utf8)
        try previous.write(to: file)
        let recorder = Recorder()
        let saved = record.save(in: folder, recorder.durable(fullSyncFails: { $0.isFile }, syncFails: { $0.isFile }))
        #expect(!saved, "\(record): a write whose bytes never reached the drive was reported saved")
        #expect(try Data(contentsOf: file) == previous)
        #expect(!recorder.calls.contains { if case .rename = $0 { true } else { false } }, Comment(rawValue: "\(recorder.calls)"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".tmp") }.isEmpty)
    }

    @Test func aPairingChangeWhoseSyncFailsIsNotSavedAndTheStoreStillReads() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(TrustRecord.pairing.name)
        try FilePairingStore(url: url).save([])
        let recorder = Recorder()
        let store = FilePairingStore(url: url, durable: recorder.durable(fullSyncFails: { $0.isFile }, syncFails: { $0.isFile }))
        #expect(throws: PairingStoreFailure.notSaved) { try readChangeSaveForcingAWrite(store) }
        #expect(try FilePairingStore(url: url).load().isEmpty)
    }

    @Test func aWiderModeOnAnExistingRecordIsTightenedByTheNextWrite() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("record.json")
        try Data("old".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try DurableFile.system.replace(file, with: Data("new".utf8))
        #expect(try mode(file) == 0o600 && Data(contentsOf: file) == Data("new".utf8))
    }

    @Test func aMissingFolderIsReportedAndNothingIsCreated() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("missing/record.json")
        #expect(throws: DurableFile.Failure.notReplaced) { try DurableFile.system.replace(file, with: Data("new".utf8)) }
        #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
    }

    @Test func aFolderCanBeFlushedAfterAFileIsCreatedInIt() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = Recorder()
        #expect(recorder.durable().flushFolder(of: folder.appendingPathComponent("journal")))
        #expect(recorder.calls == [.fullSync(.folder)])
        #expect(!recorder.durable().flushFolder(of: folder.appendingPathComponent("missing/journal")))
    }
}

/// A pairing change that does change the records, so the store must save them.
private func readChangeSaveForcingAWrite(_ store: FilePairingStore) throws {
    let worker = MachineIdentity(installationID: UUID(uuidString: "B0000001-0000-4000-8000-000000000001")!)
    let fingerprint = try PublicKeyFingerprint(sha256: String(repeating: "cd", count: 32))
    try store.update { records in
        records.append(PairingRecord(machine: worker, instanceID: UUID(uuidString: "B0000001-0000-4000-8000-000000000002")!,
                                     fingerprint: fingerprint, state: .pending))
    }
}

// B-59: the attempt journal and the hold history go through the same helper. Every write to the journal is flushed
// with F_FULLFSYNC (else fsync), the folder is flushed when a write gives the journal its first bytes, and a write
// that cannot be flushed is reported and cut off again, so that nothing is acted on that the drive may not hold.
// Hold history is replaced the way the trust records above are. Temporary folders only; no power is interrupted.

/// A failure a test turns on and off between writes.
private final class Switch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var on: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
private let journalHeader = JournalHeader(controller: PartitionFixture.controller, runID: PartitionFixture.run.runID, policy: AttemptPolicy())
private func tick(_ seconds: UInt64) -> JournalEntry { .event(AttemptEvent(atNanoseconds: seconds * 1_000_000_000, action: .tick)) }
private func size(_ file: URL) throws -> Int {
    try #require(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
}

@Suite struct DurableJournalTests {
    @Test func eachJournalWriteIsFullySyncedAndTheFolderIsFlushedWhenTheJournalIsCreated() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("attempts.jsonl")
        let recorder = Recorder()
        let store = FileJournalStore(file: file, durable: recorder.durable())
        try store.append(Data("one\n".utf8))
        #expect(recorder.calls == [.fullSync(.file("attempts.jsonl")), .fullSync(.folder)])
        // Later appends and a cut change no name in the folder, so only the file is flushed.
        try store.append(Data("two\n".utf8))
        #expect(Array(recorder.calls.dropFirst(2)) == [.fullSync(.file("attempts.jsonl"))])
        try store.truncate(to: 4)
        #expect(Array(recorder.calls.dropFirst(3)) == [.fullSync(.file("attempts.jsonl"))])
        #expect(try store.read() == Data("one\n".utf8))
        #expect(try mode(file) == 0o600)
    }

    @Test func aJournalWriteFallsBackToFsyncWhenTheDriveRefusesAFullSync() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("attempts.jsonl")
        let recorder = Recorder()
        let store = FileJournalStore(file: file, durable: recorder.durable(fullSyncFails: { _ in true }))
        try store.append(Data("one\n".utf8))
        let journal = Target.file("attempts.jsonl")
        #expect(recorder.calls == [.fullSync(journal), .sync(journal), .fullSync(.folder), .sync(.folder)])
        try store.truncate(to: 0)
        #expect(Array(recorder.calls.dropFirst(4)) == [.fullSync(journal), .sync(journal)])
        #expect(try store.read() == Data())
    }

    @Test func aJournalWriteWhoseSyncFailsIsReportedAndOnlyTheEntriesBeforeItStand() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("attempts.jsonl")
        let failing = Switch()
        let durable = Recorder().durable(fullSyncFails: { $0.isFile && failing.on }, syncFails: { $0.isFile && failing.on })
        let journal = AttemptJournal(store: FileJournalStore(file: file, durable: durable))
        try journal.open(journalHeader)
        try journal.append(tick(1))
        let before = try Data(contentsOf: file)
        failing.on = true
        #expect(throws: JournalFailure.unwritable) { try journal.append(tick(2)) }
        #expect(throws: FileJournalStore.Refusal.self) { try FileJournalStore(file: file, durable: durable).truncate(to: before.count) }
        #expect(try Data(contentsOf: file) == before, "a record the drive may not hold was left in the journal")
        failing.on = false
        try journal.append(tick(3))
        let reading = try AttemptJournal(store: FileJournalStore(file: file)).read().get()
        #expect(reading == JournalReading(header: journalHeader, entries: [tick(1), tick(3)], tornTail: false))
    }

    @Test func aNewJournalWhoseFolderCannotBeFlushedIsNotOpenedAndTheNextWriteFlushesTheFolderAgain() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("attempts.jsonl")
        let failing = Switch()
        let recorder = Recorder()
        let durable = recorder.durable(fullSyncFails: { $0 == .folder && failing.on }, syncFails: { $0 == .folder && failing.on })
        let journal = AttemptJournal(store: FileJournalStore(file: file, durable: durable))
        failing.on = true
        #expect(throws: JournalFailure.unwritable) { try journal.open(journalHeader) }
        #expect(try size(file) == 0, "a header whose name may not survive was left in the journal")
        failing.on = false
        let earlier = recorder.calls.count
        try journal.open(journalHeader)
        #expect(Array(recorder.calls.dropFirst(earlier)) == [.fullSync(.file("attempts.jsonl")), .fullSync(.folder)])
        try journal.append(tick(1))
        #expect(recorder.calls.last == .fullSync(.file("attempts.jsonl")) && recorder.calls.count == earlier + 3)
    }

    @Test func anAssignmentWhoseJournalSyncFailsIsNeitherSentNorRemembered() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("attempts.jsonl")
        let failing = Switch()
        let durable = Recorder().durable(fullSyncFails: { $0.isFile && failing.on }, syncFails: { $0.isFile && failing.on })
        let endpoint = RecordingEndpoint()
        let dispatcher = try PartitionDispatcher(run: PartitionFixture.run, enrollment: RecoveryRig.enrollment, clock: SteppedMonotonicClock(),
                                                 endpoint: endpoint, journal: AttemptJournal(store: FileJournalStore(file: file, durable: durable)))
        dispatcher.contact(PartitionFixture.studio)
        let plan = PartitionFixture.planned(PartitionFixture.selection().carved[0].partition)
        failing.on = true
        let refused = dispatcher.dispatch(plan, to: RecoveryRig.local())
        guard case .failure(.journalFailed) = refused else { Issue.record("expected journalFailed, got \(refused)"); return }
        #expect(endpoint.events.isEmpty && dispatcher.snapshot().attempts.isEmpty)
        failing.on = false
        #expect(try dispatcher.dispatch(plan, to: RecoveryRig.local()).get().assignment.identity.generation == 1)
        #expect(endpoint.events == [.journal(PartitionFixture.servicesID, 1), .deliver(PartitionFixture.servicesID, 1, .local)])
        // A new process reading the file finds the one assignment that was sent, and not the refused one.
        let entries = try AttemptJournal(store: FileJournalStore(file: file)).read().get().entries
        #expect(entries.filter { if case .assigned = $0 { true } else { false } }.count == 1)
    }

    @Test func holdHistoryIsWrittenPrivatelyThroughAFlushedTemporaryFileThenTheFolderIsFlushed() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("kept/hold-history.json")
        let recorder = Recorder()
        try FileHoldHistoryStore(file: file, durable: recorder.durable()).save(Data("one".utf8))
        let calls = recorder.calls
        guard calls.count == 3, case .fullSync(.file(let temporary)) = calls[0] else {
            Issue.record("expected fullSync(temporary file), rename, fullSync(folder); got \(calls)"); return
        }
        #expect(temporary.hasPrefix(".hold-history.json.") && temporary.hasSuffix(".tmp"), Comment(rawValue: temporary))
        #expect(calls[1] == .rename(from: temporary, to: "hold-history.json") && calls[2] == .fullSync(.folder), Comment(rawValue: "\(calls)"))
        #expect(try Data(contentsOf: file) == Data("one".utf8) && mode(file) == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["hold-history.json"])
    }

    @Test func holdHistoryFallsBackToFsyncWhenTheDriveRefusesAFullSync() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("hold-history.json")
        let recorder = Recorder()
        try FileHoldHistoryStore(file: file, durable: recorder.durable(fullSyncFails: { _ in true })).save(Data("one".utf8))
        let calls = recorder.calls
        guard calls.count == 5, case .fullSync(.file(let temporary)) = calls[0] else {
            Issue.record("expected a full sync then fsync for the file and for the folder; got \(calls)"); return
        }
        #expect(calls[1...] == [.sync(.file(temporary)), .rename(from: temporary, to: "hold-history.json"), .fullSync(.folder), .sync(.folder)],
                Comment(rawValue: "\(calls)"))
        #expect(try Data(contentsOf: file) == Data("one".utf8))
    }

    @Test func holdHistoryWhoseSyncFailsIsReportedAndLeavesThePreviousHistoryAsItWas() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("hold-history.json")
        let previous = Data("previous history".utf8)
        try FileHoldHistoryStore(file: file).save(previous)
        let recorder = Recorder()
        let store = FileHoldHistoryStore(file: file, durable: recorder.durable(fullSyncFails: { $0.isFile }, syncFails: { $0.isFile }))
        #expect(throws: FileHoldHistoryStore.Refusal.self) { try store.save(Data("new history".utf8)) }
        #expect(try Data(contentsOf: file) == previous)
        #expect(!recorder.calls.contains { if case .rename = $0 { true } else { false } }, Comment(rawValue: "\(recorder.calls)"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["hold-history.json"])
    }
}
