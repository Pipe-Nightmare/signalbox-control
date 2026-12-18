import Foundation
import SignalboxCore

// What the Mac's remote mode holds (S-83): the Studio it was configured to read, and either one whole
// snapshot that Studio sent or why there is none. The window draws `MonitorContent`, made from that and
// nothing else, so a remote window can never show this Mac's own readings in place of the Studio's.
//
// A slot is drawn by the same `SlotTile` the local window uses, through a small adapter that rebuilds a
// numbered pool from the published slots alone. Only a slot the Studio published as free in a pool read
// now is free; an unrecognised state is unread, and a Studio that published no numbered pool shows its
// slots as unknown, never as free or idle.
//
// After a lost connection (S-85) the window keeps the last reading it was sent, marked last known with its age, and
// draws it so that nothing in it is free or current. A failure that recovery must not retry hides it.
//
// The Studio's published jobs (S-87) come with the reading, each with the result the Studio recorded for it, if any. No
// reading, or a reading with no jobs published, shows them as unknown; a kept reading shows them last known.
//
// The queues (S-88) are drawn by the local window's own queue sections, from a `QueuesContent` rebuilt from the published
// runners and waits alone: each runner apart from the resource waits, in Lockkeeper's words, with the gate's places as the
// Studio joined them. A Studio that published no queues, or no runner, shows them unknown; nothing local fills them.
//
// Since S-128 the reading is also the board's pools (`resources`): the numbered pool and every other pool the Studio summarised,
// rebuilt from what was sent alone, so the remote board draws the same numbered row, meters and headline the Studio draws. A
// place leads to a published job only through the link the Studio sent for a verified join (`links`); a held place without one
// has no job linked. Pools a Studio did not send, or withheld to fit one reply, are unknown, never none (`otherPools`).
//
// Since S-129 the reading is also the numbered pool's activity (`history`): the Studio's spans rebuilt as the history export the
// local chart is drawn from, against the snapshot's one anchor, so the remote chart's covered time, peaks and gaps are the
// Studio's. Nothing is kept here between readings: each snapshot's history replaces the last whole, a kept reading ages it (the
// time since is unknown), and no reading, a refusal or another Studio has none. A Studio that sent none, or withheld it, draws
// no chart, never an idle one.
//
// Since S-130 the reading is also the Studio's machines (`machines`): its devices beneath it and its Workers, each Worker's share
// of a run beneath that Worker by key, exactly as sent. A kept reading makes every row last known and older from its own age: the
// device source is unread, no device is free, attached or ready, and every Worker's report is stale, so no share is drawn as current
// work. No reading, a refusal or another Studio has no machines; a Studio from before S-130 sent none.
//
// Since S-135 the content also names the failure that stopped retry (`stopped`): a refusal, another Studio's identity or a
// protocol this app does not read. The board then draws none of its panels, only that one reason and the way to Viewer setup, and
// `read` tells an authorized reading of this Studio (current or kept) from none, so only such a reading can say what it lacks.

/// The remote mode's connection, as its one refresh session last left it.
enum MonitorConnection: Equatable {
    case connecting
    case connected(MonitorSnapshot)
    /// The last snapshot this viewer was sent, kept through a temporary failure and already aged to now (S-85).
    case lastKnown(MonitorSnapshot, MonitorFailure)
    case unavailable(MonitorFailure)
}

/// Why there is no reading. Each is a state the window names; none is ever drawn as an idle Studio.
enum MonitorFailure: String, Equatable, CaseIterable {
    /// The Studio could not be reached, or did not answer in time.
    case unreachable
    /// The Studio refused this viewer.
    case refused
    /// The reply named a different Studio from the one configured.
    case wrongStudio
    /// The reply is a protocol version this app does not read.
    case incompatible
    /// The reply could not be read.
    case unreadable

    var key: String { "monitor.state." + rawValue }

    /// True when retrying cannot help and the viewer must be trusted again (S-85): a definitive refusal, a reply from
    /// another Studio identity, or a protocol this app does not read. The reading kept from before is hidden too.
    var stopsRetry: Bool { self == .refused || self == .wrongStudio || self == .incompatible }

    /// The failure a refusal is shown as.
    init(_ refusal: MonitorRefusal) {
        switch refusal {
        case .unauthorized: self = .refused
        case .wrongStudio: self = .wrongStudio
        case .unsupportedVersion: self = .incompatible
        case .malformed, .oversized, .unsupportedRequest: self = .unreadable
        }
    }
}

/// What the remote window says.
struct MonitorContent: Equatable {
    /// The Studio as this viewer was configured to read it: never a name a reply supplied.
    let studioName: String
    /// The first eight characters of its identifier, as an identifier is shown.
    let studioID: String
    /// The connection state's catalog key.
    let stateKey: String
    let connected: Bool
    /// `current`, `lastKnown` or `unknown` for a published pool; nil when none is published or there is no reading.
    let poolState: String?
    let poolAgeSeconds: Int?
    /// One tile per published slot, in the Studio's order. Empty when the slots are unknown.
    let tiles: [SlotTile.Content]
    let truncated: Bool
    /// True when the failure stops automatic retry, so nothing more is read until the Studio is trusted again (S-85).
    let retryStopped: Bool
    /// The failure that stopped retry (S-135), which the board shows in place of every panel. Nil while retry goes on.
    let stopped: MonitorFailure?
    /// The Studio's published jobs (S-87), in its order, or nil when there is no reading or it publishes no jobs.
    let jobs: [MonitorJob]?
    /// True when the jobs are from a kept reading or the Studio's own last good job read.
    let jobsLastKnown: Bool
    /// True when the Studio publishes its recorded results; otherwise every job's result is unknown.
    let resultsPublished: Bool
    let jobsTruncated: Bool
    /// The Studio's runners and resource waits as the local queue sections read them (S-88), or nil when it published none.
    let queues: QueuesContent?
    /// True when the Studio had more runners, branches or waits than one snapshot carries.
    let queuesTruncated: Bool
    /// The board's pools rebuilt from the reading (S-128): the numbered pool and the other pools the Studio summarised. Nil with
    /// no reading of this Studio.
    let resources: ResourceRowsContent?
    /// How much of the other pools the reading carries (S-128).
    enum Coverage: String, Equatable { case complete, partial, unknown }
    let otherPools: Coverage
    /// Each place's published job, by the place's selection key, only where the Studio sent a link for a verified join (S-128).
    let links: [String: String]
    /// The numbered pool's activity as the Studio sent it (S-129), as the export the local chart reads. Nil where it sent none.
    let history: HoldHistory.Export?
    /// The Studio's machines and devices as it sent them (S-130). Nil with no reading of this Studio, or from a Studio that sent none.
    let machines: MonitorMachines?

    /// Unknown: no reading, or a reading with no numbered pool.
    var slotsUnknown: Bool { tiles.isEmpty }
    /// True with an authorized reading of this Studio, current or kept through a temporary loss (S-135): only such a reading can say
    /// that the Studio sent no machines. Connecting, unavailable, refused or another Studio's reply is no reading.
    var read: Bool { resources != nil }

    /// The published job with this key, or nil when the reading no longer has it. Nothing else is chosen in its place.
    func job(_ id: String?) -> MonitorJob? { id.flatMap { id in jobs?.first { $0.id == id } } }

    init(_ connection: MonitorConnection, studio: MonitorStudio, language: String = "en") {
        studioName = studio.name
        studioID = String(studio.id.uuidString.lowercased().prefix(8))
        switch connection {
        case .connecting: stateKey = "monitor.state.connecting"; connected = false
        case .connected: stateKey = "monitor.state.connected"; connected = true
        case .lastKnown: stateKey = "monitor.state.lastKnown"; connected = false
        case .unavailable(let failure): stateKey = failure.key; connected = false
        }
        if case .unavailable(let failure) = connection, failure.stopsRetry { stopped = failure } else { stopped = nil }
        retryStopped = stopped != nil
        let reading: MonitorSnapshot?
        switch connection {
        case .connected(let snapshot), .lastKnown(let snapshot, _): reading = snapshot
        case .connecting, .unavailable: reading = nil
        }
        // A snapshot for another Studio is never drawn, whoever built the connection.
        let published = reading.flatMap { $0.studio.id == studio.id ? $0.jobs : nil }
        jobs = published?.rows
        var kept = false
        if case .lastKnown = connection { kept = true }
        jobsLastKnown = published.map { $0.lastKnown || kept } ?? false
        resultsPublished = published?.resultsPublished ?? false
        jobsTruncated = published?.truncated ?? false
        guard let snapshot = reading, snapshot.studio.id == studio.id else {
            poolState = nil; poolAgeSeconds = nil; tiles = []; truncated = false; queues = nil; queuesTruncated = false
            resources = nil; otherPools = .unknown; links = [:]; history = nil; machines = nil
            return
        }
        machines = snapshot.machines
        queues = snapshot.queues?.content
        queuesTruncated = snapshot.queues?.truncated ?? false
        resources = snapshot.resources
        otherPools = snapshot.pools.map { $0.withheld ? .unknown : $0.truncated ? .partial : .complete } ?? .unknown
        links = snapshot.links(jobs: published?.rows)
        history = snapshot.numbered.flatMap { pool in snapshot.history?.export(pool: pool) }
        guard let pool = snapshot.numbered else {
            poolState = nil; poolAgeSeconds = nil; tiles = []; truncated = false
            return
        }
        poolState = pool.state; poolAgeSeconds = pool.ageSeconds
        tiles = pool.tiles(language: language)
        truncated = pool.truncated
    }
}

extension MonitorSnapshot {
    /// The board's pools as this reading sent them (S-128): the numbered pool first, then each other pool, every one rebuilt from
    /// its published places alone. A reading that is not current is unknown, last known where the Studio kept it, and never free.
    var resources: ResourceRowsContent {
        let pools = [numbered?.rows].compactMap { $0 } + (self.pools?.rows.map(\.rows) ?? [])
        let state = numbered?.state ?? self.pools?.rows.first?.state
        let lastKnown = state == "lastKnown"
        return ResourceRowsContent(state: state == "current" ? "observed" : "unknown", reason: state == "current" ? nil : lastKnown ? "stale" : "notReported",
                                   lastKnown: lastKnown, ageSeconds: lastKnown ? (numbered?.ageSeconds ?? self.pools?.rows.first?.ageSeconds) : nil,
                                   pools: pools)
    }

    /// Each place's job by the place's selection key: only a link the Studio sent, in a pool read now, to a job this reading
    /// publishes. Nothing is joined here by label, branch or held places.
    func links(jobs: [MonitorJob]?) -> [String: String] {
        let published = Set((jobs ?? []).map(\.id))
        var links: [String: String] = [:]
        for pool in [numbered].compactMap({ $0 }) + (self.pools?.rows ?? []) where pool.isCurrent {
            for slot in pool.slots {
                if let job = slot.job, published.contains(job) { links[SlotSelection.key(pool: pool.id, place: slot.id)] = job }
            }
        }
        return links
    }
}

extension MonitorHistory {
    /// The history as the local chart reads it (S-129): an export of the numbered pool `pool` with each sent place's spans in
    /// seconds before the snapshot, every place the pool's own in its row, named by the place the Studio sent in that position.
    /// A withheld history is none: unknown, never idle.
    func export(pool: MonitorPool) -> HoldHistory.Export? {
        guard !withheld else { return nil }
        let window = max(0, windowSeconds)
        let seconds = { (milliseconds: Int) in HoldHistory.Export.seconds(Int64(milliseconds) * 1_000_000) }
        let rows = places.filter { $0.place >= 1 }.map { place in
            HoldHistory.Export.Place(pool: pool.id, poolClass: "numbered", place: place.place,
                                     slot: pool.slots.indices.contains(place.place - 1) ? pool.slots[place.place - 1].id : "slot-\(place.place)",
                                     from: -Double(window), spans: place.spans.compactMap { span in
                                         guard ["held", "unconfirmed", "idle"].contains(span.state) else { return nil }
                                         return HoldHistory.Export.Span(state: span.state, from: seconds(span.from), to: seconds(span.to))
                                     })
        }
        return HoldHistory.Export(clockNanoseconds: 0, windowSeconds: window, places: rows)
    }

    /// This history `seconds` after it was received with no newer reading (S-85's rule): every span moves that much earlier,
    /// and what falls before the window goes. The time since is covered by no span, so it is unknown, never idle or held.
    func lastKnown(after seconds: Int) -> MonitorHistory {
        let shift = max(0, seconds) * 1000, start = -max(0, windowSeconds) * 1000
        var aged = self
        aged.places = places.map { place in
            MonitorHistory.Place(place: place.place, spans: place.spans.compactMap { span in
                let from = max(start, span.from - shift), to = span.to - shift
                return to > from ? MonitorHistory.Span(state: span.state, from: from, to: to) : nil
            })
        }
        return aged
    }
}

extension MonitorMachines {
    /// These machines `seconds` after they were received with no newer reading (S-85's rule): the device source is last known and
    /// older, and each device is neither attached, ready nor free; each Worker's report is stale with what it last said, and its
    /// link is no longer vouched for. Every age grows from its own value, so a row that was already old keeps its own age.
    func lastKnown(after seconds: Int) -> MonitorMachines {
        let later = { (age: Int?) in age.map { $0 + max(0, seconds) } }
        var aged = self
        aged.devices = devices.map { source in
            var source = source
            guard source.state == "observed" || source.lastKnown else { return source }
            source.lastKnown = true
            if source.state == "observed" { source.state = "unknown"; source.cause = "stale" }
            source.ageSeconds = (source.ageSeconds ?? 0) + max(0, seconds)
            source.inventoryAgeSeconds = later(source.inventoryAgeSeconds)
            source.rows = source.rows.map { row in
                var row = row
                row.connection = "unknown"; row.readiness = "unknown"
                if row.lease == "available" { row.lease = "unknown" }
                row.lastKnownAgeSeconds = later(row.lastKnownAgeSeconds)
                if var holder = row.holder { holder.ageSeconds = later(holder.ageSeconds); row.holder = holder }
                return row
            }
            return source
        }
        aged.workers = workers?.map { worker in
            var worker = worker
            if !["stale", "unavailable"].contains(worker.state) { worker.lastKnownState = worker.state; worker.state = "stale" }
            worker.ageSeconds = later(worker.ageSeconds)
            worker.link = nil
            return worker
        }
        aged.assignments = assignments?.map { var share = $0; share.ageSeconds = later(share.ageSeconds); return share }
        return aged
    }

    /// Each Worker's share by the Worker's key: only a share whose Worker this reading sent, and one for each Worker at most. A share
    /// whose Worker was not sent hangs from nothing and is dropped; a name never joins a share to a Worker.
    var shares: [String: MonitorAssignment] {
        let sent = Set((workers ?? []).map(\.key))
        var shares: [String: MonitorAssignment] = [:]
        for share in assignments ?? [] where sent.contains(share.worker) && shares[share.worker] == nil { shares[share.worker] = share }
        return shares
    }
}

extension HoldHistory.Export.Place {
    /// A place of an export made from what a viewer was sent (S-129), not from a history this Mac kept.
    init(pool: String, poolClass: String, place: Int, slot: String, from: Double, spans: [HoldHistory.Export.Span]) {
        self.pool = pool; self.poolClass = poolClass; self.place = place; self.slot = slot; self.from = from; self.spans = spans
    }
}

extension MonitorContent {
    /// The jobs a place leads to on the remote board (S-128), as the local inspector's rows: each linked job with exactly the places
    /// linked to it as its held places, so a selected place opens its own job or none. Nil with no jobs published.
    var linkedJobs: JobInspectorContent? {
        guard let jobs else { return nil }
        var content = JobInspectorContent([], lastKnown: jobsLastKnown)
        content.rows = jobs.compactMap { job in
            let keys = links.filter { $0.value == job.id }.map(\.key).sorted()
            guard !keys.isEmpty else { return nil }
            let row = MonitorJobDetailContent.row(job, lastKnown: jobsLastKnown)
            return JobInspectorContent.Row(id: row.id, host: row.host, provenance: row.provenance, provenanceDetail: row.provenanceDetail,
                                           sourceRevision: row.sourceRevision, repository: row.repository, runID: row.runID, branch: row.branch,
                                           submittedCommit: row.submittedCommit, candidateCommit: row.candidateCommit, candidateTree: row.candidateTree,
                                           stage: row.stage, leaseLabel: row.leaseLabel, heldSlots: keys, members: row.members, itemCount: row.itemCount,
                                           isLastKnown: row.isLastKnown)
        }
        return content
    }
}

extension MonitorPool {
    /// This pool `seconds` after it was received with no newer reading: last known and older where it was read, unknown where it
    /// was not, and with no job link and no waiting count, which only a current reading vouches for.
    func lastKnown(after seconds: Int) -> MonitorPool {
        var aged = self
        if state != "unknown" {
            aged = MonitorPool(id: id, state: "lastKnown", ageSeconds: (ageSeconds ?? 0) + max(0, seconds), capacity: capacity, slots: slots,
                               truncated: truncated, poolClass: poolClass, held: held, origin: origin)
        }
        aged.waiting = nil; aged.waitersRecorded = nil
        aged.slots = aged.slots.map { var slot = $0; slot.job = nil; return slot }
        return aged
    }

    /// Whether this pool was read now on the Studio.
    var isCurrent: Bool { state == "current" }

    /// The place each published slot is: its state as published, unread where the word is not one this app knows,
    /// and never free unless the pool is current.
    var places: [ResourceRowsContent.Place] {
        slots.map { slot in
            let state = ResourceRowsContent.Place.State(rawValue: slot.state) ?? .unread
            return ResourceRowsContent.Place(id: slot.id, state: !isCurrent && state == .free ? .unread : state)
        }
    }

    /// The numbered pool the local tiles are drawn from, rebuilt from the published slots alone: no owner, process,
    /// directory or wait reaches it, because none was sent.
    var rows: ResourceRowsContent.Pool {
        let claims = zip(slots, places).compactMap { slot, place -> ResourceRowsContent.Claim? in
            guard place.state == .held || place.state == .unconfirmed else { return nil }
            return ResourceRowsContent.Claim(id: slot.id, lease: (place.state == .held ? LeasePresentation.occupied : .unknown).rawValue,
                                             label: slot.label, liveness: nil, ageSeconds: slot.ageSeconds, workload: nil, reason: nil,
                                             exclusive: false, processID: nil, runnerPID: nil)
        }
        let free = places.filter { $0.state == .free }.count
        // The owner's own count where the Studio sent it (S-128); from an older Studio, the held places it sent, where it sent them all.
        let counted = held ?? (truncated ? nil : places.filter { $0.state == .held || $0.state == .unconfirmed }.count)
        return ResourceRowsContent.Pool(id: id, poolClass: poolClass ?? "numbered", claimKind: "physical", owner: nil,
                                        state: isCurrent ? "available" : "unknown", capacity: capacity, capacityOrigin: origin.flatMap { word in MonitorPublisher.originWords.first { $0.value == word }?.key } ?? "published",
                                        held: state == "unknown" ? nil : counted, unknown: nil, free: isCurrent ? free : nil, claims: claims,
                                        slots: slots.map(\.id), members: [], waitsRecorded: isCurrent && (waitersRecorded ?? false),
                                        waiting: isCurrent ? waiting : nil)
    }

    /// One tile per published slot, as the local window draws a place.
    func tiles(language: String = "en") -> [SlotTile.Content] {
        let pool = rows
        return places.map { SlotTile.content($0, in: pool, language: language) }
    }
}

extension MonitorQueues {
    /// The queues as the local window's queue sections read them: the runners as merge queues and the waits as resource
    /// waits, each only what the Studio sent. No process, ticket name or item detail was sent, so none is here.
    var content: QueuesContent {
        var content = QueuesContent.notObserved
        content.mergeState = runnersState
        content.mergeReason = runnersReason
        content.merge = runners.map(\.queue)
        content.resourceState = waits.state
        content.resourceReason = waits.reason
        content.resourceLastKnown = waits.lastKnown
        content.resourceAgeSeconds = waits.ageSeconds
        content.lanes = waits.lanes
        content.waits = waits.tickets.enumerated().map { $1.wait(number: $0 + 1) }
        content.unrecordedPools = waits.unrecordedPools
        return content
    }

    /// Whether any list was cut to fit one snapshot.
    var truncated: Bool { runnersTruncated || waits.truncated || runners.contains(where: \.truncated) }

    /// These queues `seconds` after they were received with no newer reading (S-85's rule): every runner and the waits that
    /// were current are now last known and stale, everything kept grows older, and no place is linked to a gate any more,
    /// because the Studio no longer vouches that it holds one. What was unknown stays unknown, with no age to give.
    func lastKnown(after seconds: Int) -> MonitorQueues {
        let later = { (age: Int?) in age.map { $0 + max(0, seconds) } }
        var aged = self
        aged.runners = runners.map { runner in
            var runner = runner
            if runner.state == "observed" { runner.state = "unknown"; runner.reason = "stale"; runner.lastKnown = true }
            guard runner.lastKnown else { return runner }
            runner.ageSeconds = later(runner.ageSeconds); runner.lastRedAgeSeconds = later(runner.lastRedAgeSeconds)
            runner.heldPlaces = nil
            return runner
        }
        if waits.state == "observed" || waits.lastKnown {
            if waits.state == "observed" { aged.waits.state = "unknown"; aged.waits.reason = "stale" }
            aged.waits.lastKnown = true
            aged.waits.ageSeconds = (waits.ageSeconds ?? 0) + max(0, seconds)
            aged.waits.tickets = waits.tickets.map { var ticket = $0; ticket.ageSeconds = later(ticket.ageSeconds); return ticket }
        }
        return aged
    }
}

extension MonitorRunner {
    /// The runner as a merge queue. A gate place the Studio named only as `gate` is drawn by its owner's gate name.
    var queue: QueuesContent.MergeQueue {
        QueuesContent.MergeQueue(owner: owner, state: state, reason: reason, runnerState: runnerState, lastKnown: lastKnown,
                                 ageSeconds: ageSeconds, membershipComplete: membershipComplete, memberCount: memberCount,
                                 items: items.map { .init(kind: QueueKind.merge.rawValue, branch: $0.branch, submittedCommit: nil,
                                                          state: $0.state, detail: nil, position: $0.position) },
                                 ownerErrors: 0, runnerPID: nil, batch: batch, runnerVersion: runnerVersion, readError: nil,
                                 waiting: waiting, held: held, lastRed: lastRed, lastRedAgeSeconds: lastRedAgeSeconds,
                                 proseLane: proseLane, heldPlaces: heldPlaces?.map { $0 == "gate" ? MonitorRunner.gatePlace : $0 })
    }
    /// The id a published `gate` place is drawn under: one of the landing gate's shape, naming no process.
    static let gatePlace = "slot-gate-0"
}

extension MonitorWait {
    /// The ticket as a resource wait, numbered in the Studio's order since its own name stays on the Studio.
    func wait(number: Int) -> QueuesContent.Wait {
        var wait = QueuesContent.Wait(id: String(number), kind: QueueKind.resource.rawValue, lane: lane, pool: pool, lanePosition: lanePosition,
                                      ahead: ahead, ageSeconds: ageSeconds, workload: workload, alsoNeeds: alsoNeeds, admission: admission,
                                      state: state, liveness: liveness, reason: reason, reasonSource: reasonSource, holders: holders)
        wait.label = label
        return wait
    }
}
