import Foundation
import Darwin
import Network
import Security
import SignalboxCore
// The persistent service: it owns the observation supervisor and any admitted work, and it
// outlives every UI client. Closing or quitting the app is a `detach`, never a cancel.
// Everything effectful (observer, pause, lock directory, listener) is injected, so lifecycle
// logic is testable without a system permission. Actual SMAppService registration is S-18.

enum AdmissionState: String, Codable, Equatable { case open, draining }

enum ServiceError: Error, Equatable {
    case unknownClient, admissionClosed, unavailable, badReply, alreadyRunning
}

/// What the service tells a client about one observed Studio source. Codable for the XPC wire.
struct StudioWire: Codable, Equatable {
    var status: String
    var jobLabels: [String]
    var ageSeconds: Int?
    var lastKnownJobCount: Int?
    var availableCapacity: Int?
    var degraded: String?
    var inspector: JobInspectorContent
    static let notObserved = StudioWire(StudioState.notObserved)
    init(_ state: StudioState) {
        switch state.status { case .testing: status = "testing"; case .idle: status = "idle"; case .unknown: status = "unknown" }
        jobLabels = state.jobLabels; ageSeconds = state.ageSeconds; lastKnownJobCount = state.lastKnownJobCount
        availableCapacity = state.availableCapacity
        switch state.degraded {
        case nil: degraded = nil
        case .adapterFailed?: degraded = "adapterFailed"
        case .schemaUnsupported?: degraded = "schemaUnsupported"
        case .identityNotSupplied?: degraded = "identityNotSupplied"
        case .sourceIncomplete(let text)?: degraded = "sourceIncomplete:" + text
        }
        inspector = JobInspectorContent(state.identities, lastKnown: state.identitiesAreLastKnown)
    }
    /// The status an unrecognised wire value maps to is Unknown, never Idle.
    var studioState: StudioState {
        let mapped: StudioState.Status = status == "testing" ? .testing : status == "idle" ? .idle : .unknown
        return StudioState(status: mapped, jobLabels: jobLabels, ageSeconds: ageSeconds,
                           lastKnownJobCount: lastKnownJobCount, availableCapacity: availableCapacity, degraded: nil)
    }
}

struct OwnedWorkRecord: Codable, Equatable { let id: String; let finished: Bool }

/// One consistent view of the service. `epoch` names one service life; `revision` counts published
/// observations, so two clients reading the same pair are looking at the same service-owned state.
struct ServiceSnapshot: Codable, Equatable {
    var epoch: UUID
    var revision: UInt64
    var admission: AdmissionState
    var clients: Int
    var work: [OwnedWorkRecord]
    var studio: StudioWire
    /// The Worker link, when this service runs one (S-23). Absent otherwise, and from an older service.
    var link: LinkSnapshot? = nil
    /// This Mac's pools and the queues, when this service observes them (S-04). Absent otherwise,
    /// and from an older service.
    var resources: ResourceReading? = nil
    /// This Mac's physical devices, when this service observes them (S-05). Absent otherwise, and
    /// from an older service.
    var devices: PhysicalDeviceContent? = nil
    /// Each observed source's own state and age when this snapshot was made (S-15). Absent from an older service.
    var freshness: [SourceAge]? = nil
    /// The newest journal event this snapshot includes, for a client that then asks only for changes.
    var cursor: UInt64? = nil
    /// Who held each numbered and reserved place over the last day, when this service observes the pools (S-51).
    /// Absent otherwise, and from an older service.
    var history: HoldHistory.Export? = nil
}

struct ServiceAttachment: Codable, Equatable { let client: UUID; let snapshot: ServiceSnapshot }

/// The five operations a UI client has. No operation here can run a command or take a lease.
protocol ServiceEndpoint: Sendable {
    func attach() async throws -> ServiceAttachment
    func snapshot(_ client: UUID) async throws -> ServiceSnapshot
    /// What changed since the event `cursor`, or that only a whole snapshot will do.
    func changes(_ client: UUID, after cursor: UInt64) async throws -> ServiceChanges
    func detach(_ client: UUID) async
    func drain(_ client: UUID) async throws -> ServiceSnapshot
}

extension ServiceEndpoint {
    /// A service that keeps no journal has no changes to give: its client takes whole snapshots.
    func changes(_ client: UUID, after cursor: UInt64) async throws -> ServiceChanges { throw ServiceError.unavailable }
}

protocol StudioObserving: Sendable { func observe() async -> StudioState }

/// Wraps the S-02 pure adapter client. The host calls it from one supervisor task, so it is
/// never entered concurrently.
final class ObservationClientObserver: StudioObserving, @unchecked Sendable {
    private let client: ObservationClient
    init(_ client: ObservationClient) { self.client = client }
    func observe() async -> StudioState { await StudioState(client.observe()) }
}

/// Work the service owns. Only an explicit `cancel(workID:)` ever reaches `cancel()`.
protocol OwnedWork: Sendable {
    var id: String { get }
    var isFinished: Bool { get }
    func cancel()
}

actor ControlServiceHost: ServiceEndpoint {
    nonisolated let epoch: UUID
    private let optIn: any RemoteOptInSource
    private let observer: any StudioObserving
    private let pause: @Sendable () async -> Void
    private let link: (any LinkSource)?
    private let linkPause: @Sendable () async -> Void
    private let linkFile: LinkStateFile?
    private let linkClock: any PresentationClock
    private var lastLink: LinkSnapshot?
    private let resources: (any ResourceObserving)?
    private var resourceReading: ResourceReading?
    /// Every pools reading this service life has had, as intervals per place (S-51), at history times
    /// (`HoldHistoryTimeline.time`). With a store it began from what the store kept and is written back after every
    /// pools reading (S-74); without one a new life starts empty.
    private var history: HoldHistory
    private let historyStore: (any HoldHistoryStore)?
    /// This life's anchor on the wall clock, taken once when it began. Only a host with a store takes one.
    private let historyTimeline: HoldHistoryTimeline?
    /// What the store gave when this life began; nil without a store.
    nonisolated let historyRestore: HoldHistory.Restore?
    /// False after a history write was refused, so the next failure after a success is said once.
    private(set) var historyFileWritten: Bool?
    private let devices: (any DeviceObserving)?
    private var deviceReading: PhysicalDeviceContent?
    private var publisher: Task<Void, Never>?
    /// False after a link state write failed, so the next success and the next failure are each said once.
    private(set) var linkFileWritten: Bool?
    private var studio = StudioWire.notObserved
    /// The gates this service life returned, oldest first, as a viewer may read them (S-87). Only `returnUnit` adds one.
    private var recordedResults: [RecordedResult] = []
    static let mostRecordedResults = 32
    private var revision: UInt64 = 0
    private var admission = AdmissionState.open
    // The caller and live link own runs. Keep only a drain handle here so an
    // ended job does not pin the sealed package and its journal indefinitely.
    private struct DrainHandle { weak var dispatcher: PartitionDispatcher? }
    private var unitDispatchers: [UUID: DrainHandle] = [:]
    private var pendingUnit: PendingUnit?
    private var reopening = false
    private var transferring = Set<UUID>()
    private var clients = Set<UUID>()
    private var work: [String: any OwnedWork] = [:]
    private var order: [String] = []
    private var supervisor: Task<Void, Never>?
    private var firstRead: Task<Void, Never>?
    private(set) var supervisorStarts = 0
    /// The three sources this host reads itself. Each is read on its own, so a slow one holds back no other.
    private enum Collector: CaseIterable { case studio, resources, devices }
    private let monotonic: any MonotonicClock
    private var ledger: SourceLedger
    private var journal: EventJournal
    private var observing = false
    /// Reads still out, and reads asked for while one was out: a source is never read beside itself.
    private var reading: Set<Collector> = []
    private var owed: Set<Collector> = []

    /// `link` is read on every snapshot and at every `linkPause`; `linkFile` is where each reading is
    /// also written for a second process, and nothing is written without one. `history` is where the slot
    /// history is kept across a restart, on `wallClock`'s time; nothing is read or written without one.
    init(observer: any StudioObserving,
         pause: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(5)) },
         link: (any LinkSource)? = nil,
         linkPause: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(1)) },
         linkFile: LinkStateFile? = nil, linkClock: any PresentationClock = SystemPresentationClock(),
         resources: (any ResourceObserving)? = nil, devices: (any DeviceObserving)? = nil,
         monotonic: any MonotonicClock = SystemMonotonicClock(), journalCapacity: Int = EventJournal.defaultCapacity,
         history store: (any HoldHistoryStore)? = nil, wallClock: any PresentationClock = SystemPresentationClock(),
         optIn: any RemoteOptInSource = ShippedOptInSource()) {
        self.optIn = optIn
        self.observer = observer; self.pause = pause
        self.link = link; self.linkPause = linkPause; self.linkFile = linkFile; self.linkClock = linkClock
        self.resources = resources; self.devices = devices; self.monotonic = monotonic
        let life = UUID()
        epoch = life; ledger = SourceLedger(generation: life); journal = EventJournal(generation: life, capacity: journalCapacity)
        historyStore = store
        if let store {
            let timeline = HoldHistoryTimeline(wall: HoldHistoryTimeline.milliseconds(wallClock.now()), monotonic: monotonic.nowNanoseconds())
            let restored = HoldHistory.restoring(from: store, timeline: timeline, at: timeline.monotonic)
            history = restored.history; historyTimeline = timeline; historyRestore = restored.outcome
            if restored.outcome == .unreadable { fputs("Slot history file could not be read; the earlier day is unknown\n", stderr) }
        } else {
            history = HoldHistory(); historyTimeline = nil; historyRestore = nil
        }
    }

    /// Idempotent: a second client, or a reconnect, never starts a second supervisor.
    func start() {
        guard supervisor == nil else { return }
        supervisorStarts += 1
        observing = true
        // The first reading is whole: every source is read, side by side, before anyone is answered.
        let reads = Collector.allCases.compactMap { launch($0) }
        let first = Task { for read in reads { await read.value } }
        firstRead = first
        supervisor = Task {
            await first.value
            while !Task.isCancelled {
                await self.pause()
                if Task.isCancelled { break }
                await self.refresh()
            }
        }
        guard link != nil else { return }
        publisher = Task {
            while !Task.isCancelled {
                await self.publishLink()
                await self.linkPause()
            }
        }
    }
    /// Ends observation only. Admitted work is untouched; this exists for service teardown and tests.
    func stopObserving() { observing = false; supervisor?.cancel(); supervisor = nil; publisher?.cancel(); publisher = nil }
    /// One reading of the link, counted as a new revision when it differs from the last, and written
    /// to the state file when there is one. The file is rewritten at every reading, changed or not,
    /// so its own age says whether this service is still running.
    func publishLink() {
        let snapshot = current()
        guard let link = snapshot.link, let linkFile else { return }
        let written = linkFile.write(LinkExport(writtenAt: linkClock.now(), processID: getpid(), epoch: epoch, revision: snapshot.revision,
                                                studio: snapshot.presented.studio, link: link))
        if written != linkFileWritten, !written { fputs("Link state file could not be written\n", stderr) }
        linkFileWritten = written
    }
    /// Asks for one more read of every source. No read waits for another: a source whose read is
    /// still out is read again when that one returns, and the rest carry on at their own pace.
    private func refresh() { for which in Collector.allCases { launch(which) } }
    @discardableResult private func launch(_ which: Collector) -> Task<Void, Never>? {
        if which == .resources && resources == nil || which == .devices && devices == nil { return nil }
        if reading.contains(which) { owed.insert(which); return nil }
        reading.insert(which)
        return Task { await self.collect(which) }
    }
    private func collect(_ which: Collector) async {
        repeat {
            owed.remove(which)
            switch which {
            case .studio: publish(StudioWire(await observer.observe()))
            case .resources: if let pools = await resources?.observe() { publish(pools) }
            case .devices: if let content = await devices?.observe() { publish(content) }
            }
        } while observing && owed.contains(which)
        reading.remove(which)
    }
    /// Every Studio read is a published observation, changed or not, as it was before S-15.
    private func publish(_ wire: StudioWire) {
        let changed = wire != studio
        studio = wire; revision += 1
        note(SourceEvent.studio, change: changed ? .studio(wire) : nil)
    }
    /// The first reading of the pools and queues arrives with the first Studio read; after that a change is its own revision.
    private func publish(_ reading: ResourceReading) {
        let changed = reading != resourceReading
        if changed, resourceReading != nil { revision += 1 }
        resourceReading = reading
        let received = note(SourceEvent.resources, change: changed ? .resources(reading) : nil)
        history.record(reading.resources, receivedAt: HoldHistoryTimeline.time(received))
        keepHistory()
    }
    /// The history as it stands after a pools reading, written to the store when there is one. A refused write
    /// keeps it in memory only; the next reading tries again.
    private func keepHistory() {
        guard let historyStore, let historyTimeline, let data = try? history.file(historyTimeline)?.json() else { return }
        let written = (try? historyStore.save(data)) != nil
        if written != historyFileWritten, !written { fputs("Slot history file could not be written\n", stderr) }
        historyFileWritten = written
    }
    private func publish(_ content: PhysicalDeviceContent) {
        let changed = content != deviceReading
        if changed { deviceReading = content; revision += 1 }
        note(SourceEvent.devices, change: changed ? .devices(content) : nil)
    }
    /// One read came back now: its source's age starts again if it was a good one, and the journal says what changed.
    @discardableResult private func note(_ source: String, change: SourceEvent.Change?) -> UInt64 {
        let received = monotonic.nowNanoseconds()
        ledger.record(read: source, studio: studio, resources: resourceReading, devices: deviceReading, receivedAt: received)
        journal.append(source: source, change: change, receivedAt: received)
        return received
    }
    private func current() -> ServiceSnapshot {
        // The link is read now, never remembered: a request, an approval made by another process and
        // a Worker's report are each a new revision for every client, whichever of them looks first.
        let reading = link?.snapshot()
        let now = monotonic.nowNanoseconds()
        if reading != lastLink {
            revision += 1; lastLink = reading
            journal.append(source: SourceEvent.link, change: .link(reading), receivedAt: now)
        }
        // Each source's age is worked out now, from when its own last good read came back: a source
        // whose read has not returned grows older here whatever its collector is doing.
        return ServiceSnapshot(epoch: epoch, revision: revision, admission: admission, clients: clients.count,
                               work: order.compactMap { id in work[id].map { OwnedWorkRecord(id: id, finished: $0.isFinished) } },
                               studio: studio, link: reading, resources: resourceReading, devices: deviceReading,
                               freshness: ledger.ages(now: now), cursor: journal.head,
                               history: resources == nil ? nil : history.export(monotonic: now))
    }
    func changes(_ client: UUID, after cursor: UInt64) async throws -> ServiceChanges {
        guard clients.contains(client) else { throw ServiceError.unknownClient }
        let now = current()
        let events = journal.events(after: cursor)
        return ServiceChanges(epoch: epoch, after: cursor, head: journal.head, events: events ?? [], snapshotRequired: events == nil,
                              revision: now.revision, admission: now.admission, clients: now.clients, work: now.work,
                              freshness: now.freshness ?? [], history: now.history)
    }
    /// Attached UI count; a refused peer never adds to it.
    func snapshotClientCount() -> Int { clients.count }
    /// Starts observation if nothing has, and returns once the first whole reading is in. It attaches no client.
    func startObserving() async {
        start()
        await firstRead?.value
        // The link is published with the first whole reading (S-130), as its own loop would a moment later, so a viewer's first
        // read already finds the Workers the window would show.
        if link != nil, lastLink == nil { publishLink() }
    }
    /// What this service has published, for the viewer monitor (S-83): read as it stands, without attaching a client,
    /// starting or refreshing observation, reading the link or changing the admission or the revision.
    /// The jobs are the rows this service shows its own window, unknown until the Studio has been read; the results are
    /// the gates this service life returned (S-87). The slot history is exported as it stands now (S-129), as the window's own
    /// snapshot exports it: reading it keeps, drops and records nothing, so retention and every collector are untouched.
    /// The devices are the last read, aged by the source's own age as the window presents them, and the link is the reading this
    /// service last published, which its own loop renews every second while it runs one (S-130). Neither is read again here.
    func publishedReading() -> PublishedReading {
        let now = monotonic.nowNanoseconds()
        var reading = PublishedReading(generation: epoch, revision: revision, resources: resourceReading?.resources,
                                       jobs: studio == .notObserved ? nil : studio.inspector, results: recordedResults, queues: resourceReading?.queues,
                                       history: resources == nil ? nil : history.export(monotonic: now))
        reading.devices = deviceReading.flatMap { devices in
            ServiceSnapshot(epoch: epoch, revision: revision, admission: admission, clients: 0, work: [], studio: studio, devices: devices,
                            freshness: ledger.ages(now: now)).presented.devices
        }
        reading.link = lastLink
        return reading
    }
    func attach() async throws -> ServiceAttachment {
        start()
        await firstRead?.value
        let id = UUID()
        clients.insert(id)
        return ServiceAttachment(client: id, snapshot: current())
    }
    func snapshot(_ client: UUID) async throws -> ServiceSnapshot {
        guard clients.contains(client) else { throw ServiceError.unknownClient }
        return current()
    }
    /// A UI going away. Observation and owned work carry on.
    func detach(_ client: UUID) async { clients.remove(client) }
    /// Stops new admissions only. Work already admitted and observation continue.
    func drain(_ client: UUID) async throws -> ServiceSnapshot {
        guard clients.contains(client) else { throw ServiceError.unknownClient }
        admission = .draining
        var unrecorded = false
        for handle in unitDispatchers.values {
            if case .failure = handle.dispatcher?.setAdmission(.draining) { unrecorded = true }
        }
        if unrecorded { throw EventRefusal.journalFailed }
        return current()
    }
    /// Service jobs only. A viewer or peer cannot supply policy inputs. Re-read for
    /// each candidate so removing a grant takes effect without restarting the host.
    func remoteEligibility(_ request: RemoteOptInRequest) -> RemoteOptInDecision {
        RemoteOptInPolicy.evaluate(request, source: optIn)
    }

    /// Trusted verifier input only. No viewer or Worker can submit a job.
    func dispatchUnit(_ job: UnitJob) async throws -> UnitRun {
        guard admission == .open else { throw ServiceError.admissionClosed }
        guard let live = link as? LiveLink else { throw DispatchRefusal.deliveryFailed }
        let id = job.gate.run.runID
        unitDispatchers = unitDispatchers.filter { $0.value.dispatcher != nil }
        guard !reopening, !transferring.contains(id), unitDispatchers[id] == nil else { throw ServiceError.admissionClosed }
        try job.validate()
        transferring.insert(id)
        defer { transferring.remove(id) }
        let receipt = try await live.transfer(job, policy: optIn)
        guard admission == .open else { throw ServiceError.admissionClosed }
        let run = try live.listener.assign(job, receipt: receipt, policy: optIn)
        unitDispatchers[id] = DrainHandle(dispatcher: run.dispatcher)
        return run
    }

    /// Trusted Studio call: the run's owner is done with it, whatever its outcome (B-34). Its Worker's link stops
    /// carrying the unit, so it neither renews nor journals into a finished run and the next product can be offered.
    func endUnit(_ run: UnitRun) {
        (link as? LiveLink)?.listener.release(run)
    }

    /// Like dispatchUnit, this is a trusted Studio call, never an XPC viewer
    /// command. Raw decoding and aggregation must not block listener heartbeats.
    /// `aggregator` and `unpack` stand in for the pinned verifier scripts in tests; production passes neither.
    func returnUnit(_ run: UnitRun, job: UnitJob, residual: StudioResidual, to intake: StudioIntake,
                    scripts: URL = ObservationConfig.defaultAdapter.deletingLastPathComponent(),
                    aggregator: (any GateAggregating)? = nil,
                    unpack: (@Sendable (URL, URL, String) throws -> Void)? = nil) async -> GateEvidence {
        let id = job.gate.run.runID
        guard unitDispatchers[id]?.dispatcher === run.dispatcher, !transferring.contains(id) else {
            return run.refusal()
        }
        transferring.insert(id)
        defer { transferring.remove(id) }
        let evidence: GateEvidence = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    let adapter = NativeResultAdapter(scripts: scripts)
                    let evidence = try run.combined(job: job, local: residual, intake: intake,
                        aggregator: aggregator ?? adapter.aggregator(),
                        unpack: unpack ?? adapter.unpack)
                    continuation.resume(returning: evidence)
                } catch {
                    continuation.resume(returning: run.refusal())
                }
            }
        }
        // What the Studio returned for this run and candidate is what a viewer reads as its recorded result (S-87).
        recordedResults = Array((recordedResults + [RecordedResult(evidence, gate: job.gate)]).suffix(Self.mostRecordedResults))
        return evidence
    }

    /// First trusted input on restart. An unreadable journal must never fall
    /// through to fresh dispatch. No UI or peer can reopen or clear this hold.
    func recoverUnit(_ job: UnitJob) throws -> RecoveryContent {
        guard unitDispatchers.isEmpty, transferring.isEmpty else { throw ServiceError.admissionClosed }
        reopening = true
        guard let controller = (link as? LiveLink)?.controller else { throw DispatchRefusal.deliveryFailed }
        let pending = try PendingUnit(job: job, controller: controller, clock: monotonic)
        pendingUnit = pending
        let dispatcher = pending.recovery.dispatcher
        unitDispatchers[job.gate.run.runID] = DrainHandle(dispatcher: dispatcher)
        if dispatcher.snapshot().admission != .accepting { admission = .draining }
        else if admission == .draining { try dispatcher.setAdmission(.draining).get() }
        return pending.recovery.summary()
    }

    func recoveredResult(delivery: UUID) throws -> UnitRun {
        guard let pendingUnit else { throw EvidenceRejection.fenced }
        return try pendingUnit.collected(delivery: delivery)
    }

    func resumeUnit(candidate: String?, stopped: AttemptAssignment?) async throws -> UnitRun {
        guard let pendingUnit, let live = link as? LiveLink, admission == .open, transferring.isEmpty else {
            throw ServiceError.admissionClosed
        }
        try pendingUnit.reconcile(candidate: candidate, stopped: stopped)
        let id = pendingUnit.job.gate.run.runID
        transferring.insert(id)
        defer { transferring.remove(id) }
        let receipt = try await live.transfer(pendingUnit.job, policy: optIn)
        guard admission == .open else { throw ServiceError.admissionClosed }
        let run = try live.listener.assign(pendingUnit.job, receipt: receipt, policy: optIn, pending: pendingUnit)
        self.pendingUnit = nil
        reopening = false
        return run
    }

    func admit(_ item: any OwnedWork) throws {
        guard admission == .open else { throw ServiceError.admissionClosed }
        if work[item.id] == nil { order.append(item.id) }
        work[item.id] = item
    }
    /// The only path that cancels admitted work: an explicit, named request.
    func cancel(workID: String) -> Bool {
        guard let item = work[workID] else { return false }
        item.cancel(); return true
    }
}

/// One service per lock directory. A second process on the same directory is refused, which is
/// what stops two service supervisors from observing and dispatching side by side.
final class InstanceLock {
    private let descriptor: Int32
    init(directory: URL, name: String = "control-service.lock") throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(directory.appendingPathComponent(name).path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw ServiceError.unavailable }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw ServiceError.alreadyRunning }
        descriptor = fd
    }
    deinit { flock(descriptor, LOCK_UN); close(descriptor) }
}

/// A service life: the lock, the host and the listener that serves it.
final class RunningService {
    let host: ControlServiceHost
    let listener: NSXPCListener
    private let delegate: ServiceListenerDelegate
    private let lock: InstanceLock
    fileprivate init(host: ControlServiceHost, listener: NSXPCListener, delegate: ServiceListenerDelegate, lock: InstanceLock) {
        self.host = host; self.listener = listener; self.delegate = delegate; self.lock = lock
    }
    func stop() async { listener.invalidate(); await host.stopObserving() }
}

enum ServiceMain {
    static let machServiceName = "com.signalbox.control.service"
    static let launchAgentPlist = "com.signalbox.control.service.plist"
    /// Composition for the service process (and for isolated fixtures): lock, host, listener.
    /// `listener` is a mach-service listener in production and an anonymous one in tests. `link` is
    /// the Worker link this service runs, already started by its owner, when it runs one.
    static func run(lockDirectory: URL, observer: any StudioObserving, validator: any PeerValidating,
                    requirement: String?, listener: NSXPCListener,
                    pause: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(5)) },
                    link: (any LinkSource)? = nil, linkFile: LinkStateFile? = nil,
                    resources: (any ResourceObserving)? = nil, devices: (any DeviceObserving)? = nil,
                    history: (any HoldHistoryStore)? = nil, optIn: any RemoteOptInSource = ShippedOptInSource()) async throws -> RunningService {
        let lock = try InstanceLock(directory: lockDirectory)
        let host = ControlServiceHost(observer: observer, pause: pause, link: link, linkFile: linkFile, resources: resources, devices: devices,
                                      history: history, optIn: optIn)
        await host.start()
        let delegate = ServiceListenerDelegate(host: host, validator: validator, requirement: requirement)
        listener.delegate = delegate
        listener.resume()
        return RunningService(host: host, listener: listener, delegate: delegate, lock: lock)
    }
}

/// The viewer monitor reads only what the host has published (S-83).
extension ControlServiceHost: MonitorReadingSource {}

extension ObserveOptions {
    /// An isolated in-process service over the configured source, for fixtures and captures.
    /// It is the same host the service process runs; it is not the production route.
    /// With `history`, the slot history is kept in that store across a restart (S-74).
    func isolatedService(link: (any LinkSource)? = nil, linkFile: LinkStateFile? = nil, history: (any HoldHistoryStore)? = nil) -> ControlServiceHost {
        ControlServiceHost(observer: ObservationClientObserver(ObservationClient(config: configuration(), executor: executor())),
                           link: link ?? linkSnapshot.map { RecordedLink(file: $0) }, linkFile: linkFile, resources: resourceClient(),
                           devices: deviceClient(), history: history)
    }
}

/// `--link-snapshot <abs .json>` (S-130): one recorded link reading, its Workers, their pairing and the shares their links carry, read
/// once and published as the link at every reading. It listens, dials and approves nothing. A file that cannot be read is no link
/// reading at all: the link says it stopped, with no Worker, rather than draw a Worker from nothing.
struct RecordedLink: LinkSource {
    let reading: LinkSnapshot
    init(file: URL) {
        reading = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder.pairing.decode(LinkSnapshot.self, from: $0) } ?? Self.unread
    }
    func snapshot() -> LinkSnapshot { reading }
    static let unread = LinkSnapshot(state: "stopped", port: 0, startCounter: nil, error: nil, identity: LinkIdentityContent(.setupNeeded(.recordUnreadable)),
                                     pairing: PairingContent(records: [], events: [], now: Date(timeIntervalSince1970: 0)),
                                     workers: WorkerContent(workers: [], capacity: CapacityGrouping(studioPlaces: nil, rows: [])), assignments: [])
}

// MARK: - The live link (S-23)

// The Worker link composed into the service: S-19's identity, S-20's listener, S-21's records file
// and S-22's lanes and registry, started once and read as one value. It runs in the app's
// in-process service host for now, so it ends when Control quits; the installed background service
// is S-18's. A prepared unit product supplies readiness requirements. Nothing here approves anyone: that is the owner's typed code, in a
// second process, against the same records file.

/// The link as the service holds it: whether this Mac is listening, its own identity, every pairing
/// request and decided record, and one card per paired Worker. Public values only: no code, key,
/// credential or path. The window, the XPC snapshot and the state file all carry exactly this.
struct LinkSnapshot: Codable, Equatable {
    /// `starting`, `listening`, `setup` when no port was opened, `restarting` while a listener that was
    /// listening is down and being opened again (B-51), or `stopped`. A reader that finds the state file
    /// old shows `stale` instead of whatever was written.
    var state: String
    /// The port asked for, which is the one open while `state` is `listening`.
    var port: Int
    /// The controller start this listener presents. Absent until a start was counted.
    var startCounter: UInt64?
    /// A `LinkListener.StartFailure` code, present exactly when `state` is `setup`.
    var error: String?
    var identity: LinkIdentityContent
    /// Requests and records as the pairing store reads now, with every code left out: a code is
    /// read from the Worker's own screen and typed, never copied from this Mac.
    var pairing: PairingContent
    /// One card per approved Worker: its last report, or `notConnected` when it has not linked
    /// since this start. A Worker that is not approved has a pairing row and no card.
    var workers: WorkerContent
    /// Each approved Worker's current share of a Studio run, as its own link carries it now (S-124). Absent from an older
    /// service and from a state file it wrote, which then shows no activity; empty where no link carries a unit.
    var assignments: [WorkerAssignment]? = nil
}

protocol LinkSource: Sendable {
    /// The link as it is now, read again on every call.
    func snapshot() -> LinkSnapshot
}

/// What the state file holds: one reading of the link and when it was taken.
struct LinkExport: Codable, Equatable {
    static let currentVersion = 1
    var version = LinkExport.currentVersion
    /// A whole second on the writing Mac's clock. A reader works out the file's age from it.
    var writtenAt: Date
    /// The process that wrote it, so its launcher can stop that process and no other.
    var processID: Int32
    /// The service life and revision this reading belongs to.
    var epoch: UUID
    var revision: UInt64
    /// The Studio row of the same reading, so the file is the whole overview: this Mac, then its Workers.
    var studio: StudioWire
    var link: LinkSnapshot
}

enum LinkStateFailure: Error, Equatable { case unreadable, version }

/// The link state as a file, for a second process: nobody watches this Mac's screen. Replaced whole
/// and atomically at every reading, so a reader never sees half of one.
struct LinkStateFile: Sendable {
    let url: URL
    var durable: DurableFile = .system
    func write(_ export: LinkExport) -> Bool {
        guard let data = try? JSONEncoder.pairing.encode(export) else { return false }
        return (try? durable.replace(url, with: data)) != nil
    }
    func read() throws -> LinkExport {
        guard let data = try? Data(contentsOf: url), let export = try? JSONDecoder.pairing.decode(LinkExport.self, from: data) else {
            throw LinkStateFailure.unreadable
        }
        guard export.version == LinkExport.currentVersion else { throw LinkStateFailure.version }
        return export
    }
}

final class LiveLink: LinkSource, @unchecked Sendable {
    static let defaultPort: UInt16 = 4433
    /// How long the link waits before each attempt to reopen a listener it lost (B-51): `first`, doubled after
    /// every attempt that fails, never more than `cap`. A reopened listener that is lost again starts at `first`.
    struct Backoff: Sendable {
        var first: Duration = .seconds(1)
        var cap: Duration = .seconds(30)
        /// A test passes its own, so no test waits for real seconds.
        var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        func delay(after failures: Int) -> Duration {
            var delay = min(first, cap)
            for _ in 0..<failures where delay < cap { delay = min(delay * 2, cap) }
            return delay
        }
    }
    /// The live link's pairing records: `pairing-records.json` beside this Mac's identity record, in
    /// this user's Application Support. The owner's approve command must name this same file.
    static var records: URL {
        FileLinkIdentityRecordStore.applicationSupport.deletingLastPathComponent().appendingPathComponent("pairing-records.json")
    }
    /// The live service's slot history (S-74): `hold-history.json` beside the same identity record.
    static var history: URL {
        FileLinkIdentityRecordStore.applicationSupport.deletingLastPathComponent().appendingPathComponent("hold-history.json")
    }
    /// The owner's readiness requests (S-114): a private `readiness` directory beside the same identity record.
    /// The service never creates it; absent means no request.
    static var readiness: URL {
        FileLinkIdentityRecordStore.applicationSupport.deletingLastPathComponent().appendingPathComponent("readiness", isDirectory: true)
    }
    private let manager: LinkIdentityManager
    private let endpoint: PairingEndpoint
    private let registry: WorkerRegistry
    fileprivate let listener: LinkListener
    /// The listener's working lanes, read for each linked Worker's current assignment (S-124).
    private let sessions: LinkSessions
    private let port: UInt16
    private let lock = NSLock()
    private var began = false
    private var stopped = false
    private var started: LinkListener.Started?
    private var failure: LinkListener.StartFailure?
    private var identity: LinkIdentityContent?
    private let backoff: Backoff
    /// The started listener was lost and is not listening again yet (B-51).
    private var down = false
    /// The one task reopening it, while there is one.
    private var recovery: Task<Void, Never>?
    /// Lost again after a reopen and before the reopening task heard it worked.
    private var lostAgain = false

    /// `bind` is `.network` for the live link, so another Mac can dial it; a test passes `.loopback`.
    init(manager: LinkIdentityManager, credentials: any LinkCredentialSource, store: any PairingStore,
         clock: any PresentationClock = SystemPresentationClock(), monotonic: any MonotonicClock = SystemMonotonicClock(),
         preparedProduct: ProductPlan? = nil, port: UInt16 = LiveLink.defaultPort, bind: LinkListener.Bind = .network, ticker: any LinkTicker = TimerTicker(),
         backoff: Backoff = Backoff()) {
        self.manager = manager; self.port = port; self.backoff = backoff
        endpoint = PairingEndpoint(store: store, clock: clock)
        registry = WorkerRegistry(clock: monotonic, requirements: nil)
        registry.setPreparedProduct(preparedProduct)
        sessions = LinkSessions(endpoint: endpoint, registry: registry, clock: monotonic, ticker: ticker)
        listener = LinkListener(manager: manager, credentials: credentials, endpoint: endpoint, clock: clock, port: port, bind: bind, sessions: sessions)
    }

    fileprivate var controller: ControllerIdentity? {
        lock.lock(); defer { lock.unlock() }
        return stopped ? nil : started?.controller
    }

    fileprivate func transfer(_ job: UnitJob, policy: any RemoteOptInSource) async throws -> ProductAcknowledgement {
        _ = try job.authorize(registry, policy: policy)
        return try await withCheckedThrowingContinuation { continuation in
            listener.deliver(job.package, to: job.owner.machine) { event in
                switch event {
                case .delivered(let receipt): continuation.resume(returning: receipt)
                case .refused: continuation.resume(throwing: DispatchRefusal.deliveryFailed)
                case .sending, .sent: break
                }
            }
        }
    }

    /// Service-side only. The viewer's LinkSource remains read-only.
    func setPreparedProduct(_ product: ProductPlan?) {
        registry.setPreparedProduct(product)
    }

    /// The pilot caller's reads (S-108), service-side only: this listener's controller while it runs, what one
    /// paired Worker last reported, and whether the product it was asked to check is still the prepared one.
    var currentController: ControllerIdentity? { controller }
    func readiness(of machine: MachineIdentity) -> (state: WorkerEligibility, capabilities: WorkerCapabilities?) {
        registry.readiness(of: machine)
    }
    func isPrepared(_ digest: ArtifactDigest) -> Bool { registry.prepared(digest) }
    /// Whether the paired Worker's link still carries a unit; while it does, nothing else is offered to it (B-34).
    func carriesUnit(for machine: MachineIdentity) -> Bool { listener.carriesUnit(for: machine) }
    /// The readiness route's read (S-114): the requirement held, whether `machine` answered it, and its card.
    func answer(of machine: MachineIdentity) -> WorkerRegistry.Answer { registry.answer(of: machine) }

    /// Opens the port once, or records why not: without S-19's identity and its key nothing is
    /// opened, and a port already in use is a state to show, never a crash. A second call changes nothing.
    @discardableResult func start() async -> LinkListener.Started? {
        lock.lock(); let again = began; began = true; let before = started; lock.unlock()
        if again { return before }
        var opened: LinkListener.Started?, refused: LinkListener.StartFailure?
        do { opened = try await listener.start(lost: { [weak self] in self?.lost() }) }
        catch { refused = error as? LinkListener.StartFailure ?? .notListening }
        let identity = LinkIdentityContent(manager.status())
        lock.lock(); started = opened; failure = refused; self.identity = identity; lock.unlock()
        return opened
    }
    /// Tests only (B-51): fails or otherwise moves the open listener as Network would.
    func simulateListener(_ state: NWListener.State) { listener.simulate(state) }
    /// Closes the port and every Worker's lanes, and ends any reopening. Each card keeps its last report and reads link lost.
    func stop() {
        listener.stop()
        lock.lock(); stopped = true; let reopening = recovery; recovery = nil; lock.unlock()
        reopening?.cancel()
    }

    /// The started listener stopped listening by itself (B-51): show it, and reopen it with backoff. One task at a time.
    private func lost() {
        lock.lock(); defer { lock.unlock() }
        guard !stopped else { return }
        down = true
        guard recovery == nil else { lostAgain = true; return }
        recovery = Task.detached { [weak self] in await self?.reopen() }
    }
    /// Waits, tries the same port again, and waits longer after each try that fails, until it listens or the link stops.
    private func reopen() async {
        var failures = 0
        while true {
            do { try await backoff.sleep(backoff.delay(after: failures)) } catch { break }
            lock.lock(); let ended = stopped || Task.isCancelled; lock.unlock()
            if ended { break }
            if (try? await listener.restart()) != nil {
                lock.lock()
                if !lostAgain && !stopped { down = false; recovery = nil; lock.unlock(); return }
                let ended = stopped; lostAgain = false; lock.unlock()
                if ended { break }
            }
            failures += 1
        }
        lock.lock(); if !stopped { recovery = nil }; lock.unlock()
    }

    func snapshot() -> LinkSnapshot {
        lock.lock(); let started = self.started, failure = self.failure, stopped = self.stopped, down = self.down, known = self.identity; lock.unlock()
        var pairing = endpoint.content()
        pairing.workers = pairing.workers.map { var row = $0; row.code = nil; return row }
        let cards = registry.content().workers
        let paired = pairing.workers.filter { $0.state == PairingState.approved.rawValue }.map { row in
            // Approved and not heard from since this start: a card that claims nothing but the pairing.
            cards.first { $0.host == row.host } ?? WorkerCardRow(host: row.host, state: WorkerEligibility.unknown.rawValue, acceptsNewWork: false,
                blockers: [], lease: nil, requirementsMismatched: false, lastKnownState: nil, ageSeconds: nil, power: "unknown", places: [],
                link: "notConnected", requirementsSent: false)
        }
        let state = stopped ? "stopped" : down ? "restarting" : started != nil ? "listening" : failure != nil ? "setup" : "starting"
        // Only an approved Worker's link can carry work to show; a stopped link carries none.
        let approved = Set(paired.map(\.host))
        let carried = stopped ? [] : sessions.assignments().filter { approved.contains($0.host) }
        return LinkSnapshot(state: state, port: Int(started?.port ?? port), startCounter: started?.controller.epoch,
                            error: stopped ? nil : failure?.code, identity: known ?? LinkIdentityContent(manager.status()), pairing: pairing,
                            workers: WorkerContent(workers: paired, capacity: CapacityGrouping(studioPlaces: nil, rows: paired)), assignments: carried)
    }
}

/// `--link-standin loopback`: this Mac's own stand-in Worker, kept linked to the live listener over
/// loopback so the whole path can be watched on one Mac. It asks to pair and says the code a
/// Worker's screen would show; it is approved only when the owner's command types that code against
/// the same records file; then it holds both lanes and reports as a Worker does. Its reports are
/// examples, and it is never given the real records file (the launch arguments refuse that).
enum LiveStandIn {
    struct Pace: Equatable, Sendable {
        /// How long between tries while the listener will not answer its lanes yet.
        var retry: Duration = .seconds(3)
        /// How often it reports once linked. A Worker reports at least every 10 seconds.
        var report: Duration = .seconds(5)
        /// Tries before it gives up waiting for approval: longer than a request lives.
        var attempts = 60
    }
    /// Sends reports in order: a reply to a snapshot request and the next interval's report never cross.
    private actor Reporter {
        private var sequence: UInt64
        init(from sequence: UInt64) { self.sequence = sequence }
        var sent: UInt64 { sequence }
        func send(on lane: LinkStandIn.Lane, inReplyTo: UUID? = nil) async throws {
            sequence += 1
            try await lane.send(LinkReplay.frame(LinkReplay.report(externalPower: true), sequence: sequence, inReplyTo: inReplyTo))
        }
    }
    private struct Refused: Codable { let error: String }

    /// Runs until cancelled, or until it was never approved. `announce` is given one JSON object:
    /// what a Worker's own screen would show for the request, or the step that did not happen.
    static func run(port: UInt16, credential: SecIdentity, pin: PublicKeyFingerprint, clock: any PresentationClock = SystemPresentationClock(),
                    pace: Pace = Pace(), announce: @escaping @Sendable (Data) -> Void) async {
        let worker = LinkReplay.standIn
        guard let proposal = try? await LinkStandIn.request(worker: worker, port: port, credential: credential, pin: pin, clock: clock) else {
            announce((try? JSONEncoder.pairing.encode(Refused(error: "standIn"))) ?? Data())
            return
        }
        let name = String(worker.machine.installationID.uuidString.lowercased().prefix(8))
        announce((try? JSONEncoder.pairing.encode(LinkReplay.Report(worker: name, code: proposal.code, controllerFingerprint: proposal.fingerprint.sha256,
                                                                    startCounter: proposal.controller.epoch, port: Int(port)))) ?? Data())
        var sequence: UInt64 = 0
        var waited = 0
        while !Task.isCancelled {
            // Refused until the owner's code approves it, then answered: `control` first, as a Worker dials.
            guard let control = try? await LinkStandIn.Lane.open(LinkWire.control, worker: worker, port: port, credential: credential, pin: pin, clock: clock),
                  let bulk = try? await LinkStandIn.Lane.open(LinkWire.bulk, worker: worker, port: port, credential: credential, pin: pin, clock: clock) else {
                waited += 1
                if waited >= pace.attempts {
                    announce((try? JSONEncoder.pairing.encode(Refused(error: "standIn.notLinked"))) ?? Data())
                    return
                }
                try? await Task.sleep(for: pace.retry)
                continue
            }
            waited = 0
            let reporter = Reporter(from: sequence)
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    while !Task.isCancelled {
                        guard (try? await reporter.send(on: control)) != nil else { return }
                        try? await Task.sleep(for: pace.report)
                    }
                }
                group.addTask {
                    // Heartbeats are read and dropped; a snapshot request for this source is answered in full.
                    while let frame = try? await control.frame(within: 86_400) {
                        guard case .requestSnapshot(let named) = frame.operation, named == LinkReplay.source else { continue }
                        guard (try? await reporter.send(on: control, inReplyTo: frame.requestID)) != nil else { return }
                    }
                }
                // Either ending is the link ending: closing the lanes ends the other.
                await group.next()
                control.close(); bulk.close()
                group.cancelAll()
            }
            sequence = await reporter.sent
            try? await Task.sleep(for: pace.retry)
        }
    }
}

// MARK: - Fresh readiness for a compatible product (S-114)

// The owner's route from one product the Studio verifier already exported to a paired Worker's fresh readiness
// reply, before any pilot grant. The owner writes one request into the private `readiness` directory; the
// running service reads the verifier's `verifier-prepared-product-v1` reference beside the package, verifies the
// package with this Mac's own sender against the Worker's last reported capabilities, sets the plan on the live
// link and waits for the Worker's current, full reply to exactly that requirement. Its result goes to a private
// file for the owner. It sends no product bytes, makes no order, takes no lease and writes no grant or permission:
// the only thing the Worker receives is the requirement, as it would before any dispatch.

/// What the owner names. A Worker or viewer supplies none of it.
struct ReadinessRequest: Codable, Equatable, Sendable {
    static let api = "signalbox-readiness-request-v1"
    static let filename = "readiness-request.json"
    static let limit = 65_536
    let api: String
    /// The paired Worker's installation.
    let worker: UUID
    /// The verifier's export directory: `prepared-product-reference.json` beside the sealed `prepared-v1` package.
    let product: String
    /// Unix seconds. Nothing is set or waited for at or after it.
    let deadline: Int64
}

enum ReadinessRefusal: String, Error, Codable, Equatable, Sendable {
    case requestUnreadable, requestInvalid, expired
    case productUnreadable, productMismatch, productRefused
    case linkNotListening, workerNotLinked, superseded
}

/// What the owner reads afterwards. `cleared` means the Worker answered this product's requirement with a current,
/// full report and its card no longer waits on requirements. It is never a grant and never says the Worker is ready.
struct ReadinessOutcome: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        /// Nothing was set on the link, or what was set was replaced before an answer.
        case refused
        /// A fresh reply to this requirement that observed the Worker's lease, and a current card that no longer
        /// reads requirementsUnknown. An occupied place stays occupied: the card says busy.
        case cleared
        /// A fresh reply to this requirement, but the card is not current (stale, unavailable or unknown), the reply
        /// did not observe the Worker's lease, or the card still waits on requirements.
        case notCleared
        /// No fresh reply to this requirement before the deadline.
        case unanswered
    }
    static let filename = "readiness-result.json"
    let state: State
    let reason: ReadinessRefusal?
    /// The sender's own refusal, when it refused the product for this Worker.
    var refusal: ProductRefusal? = nil
    /// SHA-256 of the exact request file this outcome is for.
    let request: String
    var worker: String? = nil
    var manifest: String? = nil
    /// The requirement identifier this Mac sent, lowercased.
    var requirement: String? = nil
    var before: WorkerCardRow? = nil
    var after: WorkerCardRow? = nil

    static func refused(_ reason: ReadinessRefusal, request: String, worker: UUID? = nil) -> ReadinessOutcome {
        ReadinessOutcome(state: .refused, reason: reason, request: request, worker: worker?.uuidString.lowercased())
    }

    /// The pure rule from an answer to the outcome state. Only a current card that is ready, or busy with the lease
    /// the Worker observed, clears: a ready card already required an available lease, a busy card keeps the lease it
    /// was given, and `unknown` or `conflicting` there is no observation. Stale, unavailable, unknown and every setup
    /// state, requirementsUnknown included, do not.
    static func classify(_ answer: WorkerRegistry.Answer) -> State {
        guard answer.answered, let card = answer.card else { return .unanswered }
        switch card.state {
        case WorkerEligibility.ready.rawValue: return .cleared
        case WorkerEligibility.busy.rawValue:
            let observed = [LeasePresentation.occupied, .available].map(\.rawValue)
            return card.lease.map(observed.contains) == true ? .cleared : .notCleared
        default: return .notCleared
        }
    }
}

/// The verifier's export as this route reads it: the same reference checks the pilot caller makes (S-108), without
/// a run, a plan or a binding, because nothing here is carried or returned.
enum ReadinessProduct {
    static let referenceFile = "prepared-product-reference.json"
    static let packageDirectory = "prepared-v1"

    static func read(_ path: String) throws -> (product: TrustedProduct, request: ProductRequest) {
        guard let directory = VerifierFiles.canonical(path) else { throw ReadinessRefusal.requestInvalid }
        // Absent, linked, not this user's or too large all read as unreadable: nothing was exported here for this owner.
        guard let bytes = try? VerifierFiles.read(directory.appendingPathComponent(referenceFile), limit: PilotVerifierRun.metadataLimit)
        else { throw ReadinessRefusal.productUnreadable }
        guard let reference = try? JSONDecoder().decode(PilotVerifierRun.Reference.self, from: bytes),
              let digest = try? reference.manifest.digest(), reference.version == 1, reference.api == PilotVerifierRun.referenceAPI,
              digest == reference.manifestDigest, !reference.fullGateProof, reference.manifest.partition.kind == .simulatorUnit
        else { throw ReadinessRefusal.productMismatch }
        let manifest = reference.manifest
        return (TrustedProduct(root: directory.appendingPathComponent(packageDirectory), manifestDigest: digest,
                               provenanceDigest: reference.provenanceDigest),
                ProductRequest(manifestDigest: digest, candidateTree: manifest.candidateTree, plan: manifest.plan,
                               configuration: manifest.configuration, partition: manifest.partition, environment: manifest.environment))
    }
}

/// The readiness link the route needs: the running listener's reads and the one service-side write.
protocol ReadinessLink: AnyObject, Sendable {
    var currentController: ControllerIdentity? { get }
    func readiness(of machine: MachineIdentity) -> (state: WorkerEligibility, capabilities: WorkerCapabilities?)
    func setPreparedProduct(_ product: ProductPlan?)
    func isPrepared(_ digest: ArtifactDigest) -> Bool
    func answer(of machine: MachineIdentity) -> WorkerRegistry.Answer
}
extension LiveLink: ReadinessLink {}

/// Polls the owner's readiness request and answers it once per exact request.
final class ReadinessRunner: @unchecked Sendable {
    let live: any ReadinessLink
    let directory: URL
    private let clock: any PresentationClock
    private let pause: @Sendable () async -> Void
    private let sender = ArtifactSender()

    init(live: any ReadinessLink, directory: URL = LiveLink.readiness, clock: any PresentationClock = SystemPresentationClock(),
         pause: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(1)) }) {
        self.live = live; self.directory = directory; self.clock = clock; self.pause = pause
    }

    func watch(every interval: Duration = .seconds(5)) async {
        while !Task.isCancelled {
            _ = await poll()
            try? await Task.sleep(for: interval)
        }
    }

    /// One pass. nil when there is no request, it already has its outcome, or the pass was cancelled.
    func poll() async -> ReadinessOutcome? {
        let data: Data
        do {
            guard let read = try OwnerOnlyFiles.read(directory, ReadinessRequest.filename, limit: ReadinessRequest.limit) else { return nil }
            data = read
        } catch {
            if earlier()?.request == Self.unreadable { return nil }
            return record(.refused(.requestUnreadable, request: Self.unreadable))
        }
        let digest = ResultCollector.sha256(data)
        if earlier()?.request == digest { return nil }
        guard let outcome = await answer(data, digest: digest) else { return nil }
        return record(outcome)
    }

    private static let unreadable = "unreadable"
    private func earlier() -> ReadinessOutcome? {
        guard let data = try? OwnerOnlyFiles.read(directory, ReadinessOutcome.filename, limit: 1_048_576) else { return nil }
        return try? JSONDecoder().decode(ReadinessOutcome.self, from: data)
    }
    @discardableResult private func record(_ outcome: ReadinessOutcome) -> ReadinessOutcome {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        if let bytes = try? encoder.encode(outcome) {
            do { try OwnerOnlyFiles.write(bytes, to: directory, ReadinessOutcome.filename) }
            catch { fputs("Readiness result file could not be written\n", stderr) }
        }
        return outcome
    }
    private var now: Int64 { Int64(clock.now().timeIntervalSince1970) }

    /// Waits for `ready` until the deadline; nil at the deadline.
    private func wait<T>(_ deadline: Int64, until ready: () throws -> T?) async throws -> T? {
        while true {
            try Task.checkCancellation()
            if let value = try ready() { return value }
            guard now < deadline else { return nil }
            await pause()
        }
    }

    private func answer(_ data: Data, digest: String) async -> ReadinessOutcome? {
        guard let request = try? JSONDecoder().decode(ReadinessRequest.self, from: data), request.api == ReadinessRequest.api
        else { return .refused(.requestInvalid, request: digest) }
        let worker = MachineIdentity(installationID: request.worker)
        guard now < request.deadline else { return .refused(.expired, request: digest, worker: request.worker) }
        let source: (product: TrustedProduct, request: ProductRequest)
        do { source = try ReadinessProduct.read(request.product) }
        catch { return .refused(error as? ReadinessRefusal ?? .productUnreadable, request: digest, worker: request.worker) }
        guard live.currentController != nil else { return .refused(.linkNotListening, request: digest, worker: request.worker) }
        do {
            // The Worker's own last report says what it is; the product is checked against that before it is set.
            guard let capabilities = try await wait(request.deadline, until: { live.readiness(of: worker).capabilities }) else {
                return .refused(.workerNotLinked, request: digest, worker: request.worker)
            }
            var outcome = ReadinessOutcome.refused(.productRefused, request: digest, worker: request.worker)
            outcome.manifest = source.product.manifestDigest.sha256
            outcome.before = live.answer(of: worker).card
            let plan: ProductPlan
            switch sender.prepare(source.product, request: source.request, capabilities: capabilities) {
            case .success(let value): plan = value
            case .failure(let refusal): outcome.refusal = refusal; return outcome
            }
            live.setPreparedProduct(plan)
            let requirement = live.answer(of: worker).requirement
            let answered = try await wait(request.deadline) { () -> WorkerRegistry.Answer? in
                guard live.isPrepared(plan.manifestDigest) else { throw ReadinessRefusal.superseded }
                let answer = live.answer(of: worker)
                guard answer.requirement == requirement else { throw ReadinessRefusal.superseded }
                return answer.answered ? answer : nil
            }
            let final = answered ?? live.answer(of: worker)
            return ReadinessOutcome(state: answered.map { ReadinessOutcome.classify($0) } ?? .unanswered, reason: nil, request: digest,
                                    worker: request.worker.uuidString.lowercased(), manifest: plan.manifestDigest.sha256,
                                    requirement: requirement?.uuidString.lowercased(), before: outcome.before, after: final.card)
        } catch is CancellationError {
            return nil
        } catch {
            return .refused(error as? ReadinessRefusal ?? .superseded, request: digest, worker: request.worker)
        }
    }
}
