import Foundation
import SignalboxCore

// Each source keeps its own age (S-15). The service notes when every read of every source came
// back, on its own monotonic clock, and says with each snapshot how old each source's last good
// read is. A source that has gone unread keeps what it last showed, as last known, and never
// freezes another source. The native model takes changes in order and takes a whole snapshot when
// anything was lost, so it never goes backwards and never counts a job twice.

/// The limits this file applies, each as SPEC.md → Freshness states it. Core's
/// `SourceSnapshotReducer.snapshot` uses the same two age limits by default.
enum FreshnessContract {
    /// "Mark stale after 30 seconds without a successful observation".
    static let staleAfterNanoseconds: UInt64 = 30_000_000_000
    /// "and unavailable after 60, using monotonic receipt age".
    static let unavailableAfterNanoseconds: UInt64 = 60_000_000_000
    /// "reconcile a snapshot every 15 seconds".
    static let reconcileNanoseconds: UInt64 = 15_000_000_000
}

/// One source's own state and age, as a snapshot carries it and the window shows it.
struct SourceAge: Codable, Equatable, Identifiable {
    static let studio = "studio", pools = "pools", queues = "queues", devices = "devices"
    static let order = [studio, pools, queues, devices]
    static let current = "current", stale = "stale", unavailable = "unavailable", unknown = "unknown"
    var id: String { source }
    var source: String
    /// `current`, `stale`, `unavailable` or `unknown`. Only `current` is current.
    var state: String
    /// Why it is not current: the last read's own failure, or `stale`, `unavailable`,
    /// `notObserved` or `clockBeforeReceipt`.
    var reason: String?
    /// Whole seconds since the last good read came back, or nil when there is none to count from.
    var ageSeconds: Int?
    /// The service life that read it, and how many good reads that life has had of it.
    var generation: UUID
    var sequence: UInt64
}

/// When each source was last read, and last read well. Pure: every time is handed in.
struct SourceLedger: Equatable {
    struct Entry: Equatable {
        var sequence: UInt64 = 0
        /// When the last good read came back.
        var received: UInt64?
        /// When the latest read of any kind came back. Nothing older is counted after it.
        var latest: UInt64?
        /// Why the latest read was not a good one, or nil when it was.
        var failure: String?
    }
    let generation: UUID
    private(set) var entries: [String: Entry] = [:]

    init(generation: UUID) { self.generation = generation }

    /// What a whole snapshot said of each source when it was received at `receivedAt`.
    init(restoring ages: [SourceAge], generation: UUID, receivedAt: UInt64) {
        self.generation = generation
        for age in ages {
            let back = UInt64(max(0, age.ageSeconds ?? 0)) * 1_000_000_000
            let received: UInt64? = age.ageSeconds == nil ? nil : (receivedAt >= back ? receivedAt - back : 0)
            let aged = age.reason == nil || age.reason == age.state || age.reason == "clockBeforeReceipt"
            entries[age.source] = Entry(sequence: age.sequence, received: received, latest: aged ? received : receivedAt,
                                        failure: aged ? nil : age.reason)
        }
    }

    /// One read of `source` came back at `receivedAt`, well (`failure` nil) or not. A read that
    /// claims to have come back before one already counted is not counted: false.
    @discardableResult mutating func record(_ source: String, failure: String?, receivedAt: UInt64) -> Bool {
        var entry = entries[source] ?? Entry()
        if let latest = entry.latest, receivedAt < latest { return false }
        entry.latest = receivedAt; entry.failure = failure
        if failure == nil { entry.received = receivedAt; entry.sequence += 1 }
        entries[source] = entry
        return true
    }

    /// One journalled read, judged by what its source now shows. The pools and the queues are two
    /// sources that one read brings back together.
    mutating func record(read source: String, studio: StudioWire, resources: ResourceReading?, devices: PhysicalDeviceContent?, receivedAt: UInt64) {
        switch source {
        case SourceEvent.studio: record(SourceAge.studio, failure: studio.readFailure, receivedAt: receivedAt)
        case SourceEvent.resources:
            guard let resources else { return }
            record(SourceAge.pools, failure: resources.resources.reason, receivedAt: receivedAt)
            record(SourceAge.queues, failure: resources.queues.mergeReason, receivedAt: receivedAt)
        case SourceEvent.devices:
            guard let devices else { return }
            record(SourceAge.devices, failure: devices.reason, receivedAt: receivedAt)
        default: break
        }
    }

    /// The state, reason and age of a source last read well at `received`, as `now` finds it.
    /// A failed read is unknown at once; 30 seconds without a good read is stale, 60 unavailable.
    static func verdict(received: UInt64?, failure: String?, now: UInt64) -> (state: String, reason: String?, ageSeconds: Int?) {
        guard let received else { return (SourceAge.unknown, failure ?? "notObserved", nil) }
        // A clock that reads before the receipt cannot say how old the read is.
        guard now >= received else { return (SourceAge.unknown, "clockBeforeReceipt", nil) }
        let age = now - received
        let seconds = Int(age / 1_000_000_000)
        if age >= FreshnessContract.unavailableAfterNanoseconds { return (SourceAge.unavailable, failure ?? SourceAge.unavailable, seconds) }
        if age >= FreshnessContract.staleAfterNanoseconds { return (SourceAge.stale, failure ?? SourceAge.stale, seconds) }
        if let failure { return (SourceAge.unknown, failure, seconds) }
        return (SourceAge.current, nil, seconds)
    }

    /// Every source this ledger has heard of, in the window's order, each with its own age.
    func ages(now: UInt64) -> [SourceAge] {
        SourceAge.order.compactMap { source in
            guard let entry = entries[source] else { return nil }
            let verdict = Self.verdict(received: entry.received, failure: entry.failure, now: now)
            return SourceAge(source: source, state: verdict.state, reason: verdict.reason, ageSeconds: verdict.ageSeconds,
                             generation: generation, sequence: entry.sequence)
        }
    }
}

/// What the service sends a client that asks what changed since `after`.
struct ServiceChanges: Codable, Equatable {
    var epoch: UUID
    var after: UInt64
    /// The newest event the service has written.
    var head: UInt64
    var events: [SourceEvent]
    /// True when the journal no longer holds everything after `after`: only a whole snapshot will do.
    var snapshotRequired: Bool
    var revision: UInt64
    var admission: AdmissionState
    var clients: Int
    var work: [OwnedWorkRecord]
    /// Each source's age when this reply was made.
    var freshness: [SourceAge]
    /// Who held each place over the last day when this reply was made (S-51): every pools read moves it, changed or
    /// not, so it travels whole beside the ages. Absent from an older service, and from one not observing the pools.
    var history: HoldHistory.Export? = nil
}

/// The native model's copy of the service. Changes are applied in order and once; anything lost,
/// late or from another service life is refused, and a whole snapshot puts it right.
struct SnapshotReconciler {
    enum Outcome: Equatable {
        case applied
        /// Old news. Nothing changed and nothing went backwards.
        case ignored(String)
        /// Something was lost. Only a whole snapshot is taken from here on.
        case snapshotRequired(String)
    }
    /// The service as last reconciled, each source as its own read left it.
    private(set) var snapshot: ServiceSnapshot?
    /// The newest event applied.
    private(set) var cursor: UInt64 = 0
    private(set) var required = true
    private var retired: Set<UUID> = []
    private var lastWhole: UInt64?
    private var ledger: SourceLedger?

    mutating func apply(_ whole: ServiceSnapshot, receivedAt: UInt64) -> Outcome {
        if retired.contains(whole.epoch) { return .ignored("retiredGeneration") }
        if let held = snapshot {
            if held.epoch != whole.epoch {
                retired.insert(held.epoch)
            } else if whole.revision < held.revision || (whole.cursor ?? 0) < cursor {
                // One service life never goes backwards: an older snapshot that arrives late is dropped.
                return .ignored("outOfOrder")
            }
        }
        snapshot = whole; cursor = whole.cursor ?? 0; required = false; lastWhole = receivedAt
        ledger = SourceLedger(restoring: whole.freshness ?? [], generation: whole.epoch, receivedAt: receivedAt)
        return .applied
    }

    mutating func apply(_ event: SourceEvent) -> Outcome {
        if retired.contains(event.generation) { return .ignored("retiredGeneration") }
        guard var held = snapshot else { return .snapshotRequired("noSnapshot") }
        guard event.generation == held.epoch else { required = true; return .snapshotRequired("generationChanged") }
        // Seen already, or older than what is held: never applied twice and never a step back.
        if event.sequence <= cursor { return .ignored("outOfOrder") }
        guard !required else { return .snapshotRequired("snapshotRequired") }
        guard event.sequence == cursor + 1 else { required = true; return .snapshotRequired("gap") }
        switch event.change {
        case .studio(let wire)?: held.studio = wire
        case .resources(let reading)?: held.resources = reading
        case .devices(let content)?: held.devices = content
        case .link(let link)?: held.link = link
        case nil: break
        }
        cursor = event.sequence; held.cursor = cursor
        ledger?.record(read: event.source, studio: held.studio, resources: held.resources, devices: held.devices,
                       receivedAt: event.receivedAtNanoseconds)
        snapshot = held
        return .applied
    }

    mutating func apply(_ changes: ServiceChanges) -> Outcome {
        if retired.contains(changes.epoch) { return .ignored("retiredGeneration") }
        guard let held = snapshot else { return .snapshotRequired("noSnapshot") }
        guard changes.epoch == held.epoch else { required = true; return .snapshotRequired("generationChanged") }
        guard !required else { return .snapshotRequired("snapshotRequired") }
        if changes.snapshotRequired { required = true; return .snapshotRequired("journalTrimmed") }
        if changes.after < cursor || changes.revision < held.revision { return .ignored("outOfOrder") }
        // The whole reply is checked before any of it is applied.
        let unbroken = changes.events.enumerated().allSatisfy { $1.generation == changes.epoch && $1.sequence == cursor + UInt64($0) + 1 }
        guard changes.after == cursor, unbroken, changes.head == cursor + UInt64(changes.events.count) else {
            required = true; return .snapshotRequired("gap")
        }
        for event in changes.events { _ = apply(event) }
        snapshot?.revision = changes.revision; snapshot?.admission = changes.admission
        snapshot?.clients = changes.clients; snapshot?.work = changes.work; snapshot?.freshness = changes.freshness
        snapshot?.history = changes.history
        return .applied
    }

    /// True when a whole snapshot is owed: something was lost, or the last one is 15 seconds old.
    func reconcileDue(now: UInt64) -> Bool {
        guard !required, let lastWhole, now >= lastWhole else { return true }
        return now - lastWhole >= FreshnessContract.reconcileNanoseconds
    }

    /// The model as `now` finds it, on the service's clock: every source aged from its own last good read.
    func snapshot(at now: UInt64) -> ServiceSnapshot? {
        var aged = snapshot
        aged?.freshness = ledger?.ages(now: now)
        return aged
    }
}

// MARK: - What an unread source shows

extension StudioWire {
    /// Why this read is not a good one, or nil when it is.
    var readFailure: String? {
        if let degraded { return String(degraded.prefix { $0 != ":" }) }
        return status == "unknown" ? SourceAge.unknown : nil
    }
    /// The row once its source has gone unread: unknown, never idle, offering nothing, with what it last held.
    func lastKnown(ageSeconds: Int?) -> StudioWire {
        var kept = self
        kept.status = "unknown"; kept.jobLabels = []; kept.availableCapacity = nil; kept.ageSeconds = ageSeconds
        kept.inspector.lastKnown = true
        kept.inspector.rows = inspector.rows.map { row in
            JobInspectorContent.Row(id: row.id, host: row.host, provenance: row.provenance, provenanceDetail: row.provenanceDetail,
                                    sourceRevision: row.sourceRevision, repository: row.repository, runID: row.runID, branch: row.branch,
                                    submittedCommit: row.submittedCommit, candidateCommit: row.candidateCommit, candidateTree: row.candidateTree,
                                    stage: row.stage, leaseLabel: row.leaseLabel, heldSlots: row.heldSlots, members: row.members,
                                    itemCount: row.itemCount, isLastKnown: true)
        }
        return kept
    }
}

extension ResourceRowsContent {
    /// The pools once their source has gone unread for `age` seconds: what `init(_:failure:ageSeconds:)`
    /// makes of the same report and a failed read. A failure the content already carries is kept.
    func lastKnown(reason why: String, ageSeconds age: Int?) -> ResourceRowsContent {
        var kept = self
        kept.lastKnown = state == "observed" || lastKnown
        kept.state = "unknown"; kept.reason = reason ?? why
        kept.ageSeconds = kept.lastKnown ? age : nil
        kept.simulatorWait = nil
        kept.pools = pools.map { pool in
            Pool(id: pool.id, poolClass: pool.poolClass, claimKind: pool.claimKind, owner: pool.owner, state: "unknown", capacity: pool.capacity,
                 capacityOrigin: pool.capacityOrigin, held: pool.held, unknown: pool.unknown, free: nil, claims: pool.claims,
                 slots: pool.slots, members: pool.members, waitsRecorded: pool.waitsRecorded, waiting: nil)
        }
        return kept
    }
}

extension QueuesContent {
    /// The resource waits once the pool report has gone unread: every ticket has waited that much longer.
    func resourcesLastKnown(reason why: String, ageSeconds age: Int?) -> QueuesContent {
        var kept = self
        let moved = max(0, (age ?? 0) - (resourceAgeSeconds ?? 0))
        kept.resourceLastKnown = resourceState == "observed" || resourceLastKnown
        kept.resourceState = "unknown"; kept.resourceReason = resourceReason ?? why
        kept.resourceAgeSeconds = kept.resourceLastKnown ? age : nil
        kept.waits = waits.map { wait in
            Wait(id: wait.id, kind: wait.kind, lane: wait.lane, pool: wait.pool, lanePosition: wait.lanePosition, ahead: wait.ahead,
                 ageSeconds: wait.ageSeconds.map { $0 + moved }, workload: wait.workload, alsoNeeds: wait.alsoNeeds, admission: wait.admission,
                 state: wait.state, liveness: wait.liveness, reason: wait.reason, reasonSource: wait.reasonSource, holders: wait.holders,
                 processID: wait.processID, processStart: wait.processStart)
        }
        return kept
    }
    /// The merge queues once the queue report has gone unread: no owner's row is current, and each
    /// publication is that much older. A report whose last read already failed is left as that read left it.
    func mergeLastKnown(reason why: String, ageSeconds age: Int?) -> QueuesContent {
        guard mergeState == "observed" else { return self }
        var kept = self
        kept.mergeState = "unknown"; kept.mergeReason = why
        kept.merge = merge.map { queue in
            func advanced(_ seconds: Int?) -> Int? {
                seconds.map { previous in
                    let (sum, overflow) = previous.addingReportingOverflow(age ?? 0)
                    return overflow ? Int.max : sum
                }
            }
            return MergeQueue(owner: queue.owner, state: "unknown", reason: why, runnerState: queue.runnerState,
                       lastKnown: queue.state == "observed" || queue.lastKnown, ageSeconds: advanced(queue.ageSeconds),
                       membershipComplete: queue.membershipComplete, memberCount: queue.memberCount, items: queue.items,
                       ownerErrors: queue.ownerErrors, batch: queue.batch, runnerVersion: queue.runnerVersion,
                       waiting: queue.waiting, held: queue.held, lastRed: queue.lastRed,
                       lastRedAgeSeconds: advanced(queue.lastRedAgeSeconds), proseLane: queue.proseLane)
        }
        return kept
    }
}

extension PhysicalDeviceContent {
    /// The devices once their source has gone unread: what `init(_:failure:ageSeconds:)` makes of the
    /// same report and a failed read. Nothing is attached, ready or free; a held device stays held.
    func lastKnown(reason why: String, ageSeconds age: Int?) -> PhysicalDeviceContent {
        var kept = self
        kept.lastKnown = state == "observed" || lastKnown
        kept.state = "unknown"; kept.reason = reason ?? why
        kept.ageSeconds = kept.lastKnown ? age : nil
        kept.devices = devices.map { device in
            Device(id: device.id, aliases: device.aliases, configured: device.configured, pool: device.pool, state: device.state,
                   connection: DeviceConnection.unknown.rawValue, readiness: DeviceReadiness.unknown.rawValue, lock: device.lock,
                   name: device.name, model: device.model, osVersion: device.osVersion, connectionState: device.connectionState,
                   transport: device.transport, developerMode: device.developerMode, lastKnownState: device.lastKnownState,
                   lastKnownAgeSeconds: device.lastKnownAgeSeconds, claim: device.claim,
                   lease: device.lease == LeasePresentation.available.rawValue ? LeasePresentation.unknown.rawValue : device.lease,
                   holder: device.holder, waitingState: device.waitingState, waiting: device.waiting)
        }
        return kept
    }
}

extension ServiceSnapshot {
    /// What the native model shows. A source its own age calls stale or unavailable, or whose age
    /// cannot be told, keeps its last values as last known; every other source is untouched.
    var presented: ServiceSnapshot {
        guard let freshness else { return self }
        var shown = self
        for age in freshness where age.state != SourceAge.current {
            let unread = age.state == SourceAge.stale || age.state == SourceAge.unavailable
            guard unread || age.reason == "clockBeforeReceipt" else { continue }
            let why = unread ? age.state : "clockBeforeReceipt"
            switch age.source {
            case SourceAge.studio: shown.studio = shown.studio.lastKnown(ageSeconds: age.ageSeconds)
            case SourceAge.pools:
                shown.resources = shown.resources.map {
                    ResourceReading(resources: $0.resources.lastKnown(reason: why, ageSeconds: age.ageSeconds),
                                    queues: $0.queues.resourcesLastKnown(reason: why, ageSeconds: age.ageSeconds))
                }
            case SourceAge.queues:
                shown.resources = shown.resources.map {
                    ResourceReading(resources: $0.resources, queues: $0.queues.mergeLastKnown(reason: why, ageSeconds: age.ageSeconds))
                }
            case SourceAge.devices: shown.devices = shown.devices?.lastKnown(reason: why, ageSeconds: age.ageSeconds)
            default: break
            }
        }
        return shown
    }
}

// MARK: - Replay

/// `--freshness-replay <journal file>`: reads a recorded journal through the tail reader and the
/// reconciler and shows the model as the file's own clock finds it. It runs nothing, reads no
/// lease and contacts nobody; the clock is the one written in the file, never this Mac's.
enum FreshnessReplay {
    struct Step: Codable, Equatable {
        /// `snapshot`, `event`, `clock` or `malformed`.
        var record: String
        var generation: String?
        var sequence: UInt64?
        var source: String?
        /// `applied`, `ignored` or `snapshotRequired`, with why for the last two.
        var outcome: String?
        var reason: String?
    }
    struct Report: Codable, Equatable {
        var clockNanoseconds: UInt64
        var generation: String?
        var cursor: UInt64
        /// True when the file ends with something lost and no whole snapshot after it.
        var snapshotRequired: Bool
        var sources: [SourceAge]
        /// The Studio row as shown, and the jobs it last held: once each, however often they were read.
        var studioStatus: String
        var jobs: [String]
        var steps: [Step]
        func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
    }
    struct Result: Equatable {
        /// The reconciled service with each source's age at the file's clock, or nil when the file held no snapshot.
        var snapshot: ServiceSnapshot?
        var report: Report
    }
    enum Failure: Error, Equatable { case unreadable, noClock }

    static func run(_ url: URL) throws -> Result {
        var tail = JournalTail()
        let batch = tail.read(url)
        guard !batch.missing else { throw Failure.unreadable }
        return try run(lines: batch.lines)
    }

    static func run(lines: [Data]) throws -> Result {
        var reconciler = SnapshotReconciler()
        var steps: [Step] = []
        var clock: UInt64?
        func step(_ record: String, _ outcome: SnapshotReconciler.Outcome, generation: UUID, sequence: UInt64?, source: String?) -> Step {
            var made = Step(record: record, generation: String(generation.uuidString.lowercased().prefix(8)), sequence: sequence, source: source)
            switch outcome {
            case .applied: made.outcome = "applied"
            case .ignored(let why): made.outcome = "ignored"; made.reason = why
            case .snapshotRequired(let why): made.outcome = "snapshotRequired"; made.reason = why
            }
            return made
        }
        for line in lines {
            guard let record = SourceJournalRecord.decode(line) else { steps.append(Step(record: "malformed")); continue }
            if let whole = record.snapshot, let at = record.receivedAtNanoseconds {
                steps.append(step("snapshot", reconciler.apply(whole, receivedAt: at), generation: whole.epoch, sequence: whole.cursor, source: nil))
            } else if let event = record.event {
                steps.append(step("event", reconciler.apply(event), generation: event.generation, sequence: event.sequence, source: event.source))
            } else if let at = record.clockNanoseconds {
                clock = at; steps.append(Step(record: "clock"))
            }
        }
        guard let clock else { throw Failure.noClock }
        let snapshot = reconciler.snapshot(at: clock)
        let shown = snapshot?.presented
        return Result(snapshot: snapshot, report: Report(
            clockNanoseconds: clock, generation: snapshot.map { String($0.epoch.uuidString.lowercased().prefix(8)) }, cursor: reconciler.cursor,
            snapshotRequired: reconciler.required, sources: snapshot?.freshness ?? [], studioStatus: shown?.studio.status ?? SourceAge.unknown,
            jobs: snapshot?.studio.inspector.rows.map(\.id) ?? [], steps: steps))
    }
}

extension CardContent {
    /// The card a freshness replay shows: the service card, labelled as a replay of a recorded journal.
    static func freshnessReplay(_ result: FreshnessReplay.Result) -> CardContent {
        var content = CardContent.service(result.snapshot.map(ConnectionState.connected) ?? .connecting)
        content.headerKey = "freshness.replay.header"; content.headerSymbol = "clock.arrow.circlepath"
        content.noteKey = "freshness.replay.note"; content.footerKey = "Fixture data is not gate or landing evidence."
        content.serviceNotes = []
        return content
    }
}
