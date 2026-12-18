import CryptoKit
import Foundation
import SignalboxCore

// The viewer-only monitor projection (S-83). A viewer on another Mac reads one bounded, versioned
// whole snapshot of what this service has already published: the Studio's identity and its numbered
// build slots, each with its state, its holder's label and how long it has been held. Since S-88 it also
// carries the queues the service already reads: each Lockkeeper runner as published (its state, current
// batch, waiting and held members, last red, prose lane and the build-lease places its gate holds) and,
// apart from them, the tickets waiting for the Studio's own resources. S-87's jobs are said below.
// Process IDs, ticket names, holder identities, working directories, owners, item details, the link,
// the devices and the slot history stay on the Studio, and so does every path: a holder label or a wait
// reason that names one is withheld, never shortened.
//
// The projection is a pure function of a published reading. Reading it attaches no client, starts
// no observation, runs no report and changes no admission, so a viewer can neither start work nor
// see more than the service has already read. A Studio that has published no numbered pool sends
// none, and the viewer shows its slots as unknown, never as free.
//
// S-87 adds the Studio's jobs: each job identity row the Studio already shows in its own window (S-03), with the
// result the Studio recorded for that exact run and candidate (S-11) when there is one. A job is linked to a result only
// by its run identifier and candidate tree together. A result for the run that names another candidate is mismatched and
// shows no proof, a job with no recorded result is missing, and without a published result source every result is
// unknown. A result recorded for one run is never offered for another, whatever else they share. Only identifiers,
// counts, verdict words and issue codes cross: no path, raw log, issue detail or label naming a path.
//
// S-128 fills the viewer's board. Each other pool of places (the board's "Other resources") is summarised as the numbered
// pool is: its places, their states, its own count and capacity and how many wait for it, with the same allowlist. A place
// is linked to a published job only by an opaque job key, and only where the join is verified: the pool and the job read are
// both current, the place is held, and exactly one job's held places name it. No ticket, process, owner or path crosses. A
// snapshot whose additions would pass the reply limit withholds them and says so, so a viewer reads them as unknown, never as
// none. Every addition is optional, so an older viewer ignores it and an older Studio's snapshot reads as before.
//
// S-129 sends the numbered pool's activity: each place's observed spans of the Studio's day, in milliseconds before the instant
// the snapshot was made, which every place shares, so the viewer draws the Studio's chart with the same covered time, peaks and
// gaps. Only the state of each span crosses (held, unconfirmed or idle): no holder, process, path or place name, and never the
// history's own export. Time no span covers is unknown, so a gap reaches the viewer as a gap. A place keeps at most its share of
// `MonitorWire.mostHistorySpans`, its latest, and leaves what is older unknown and says so; a history that would pass the reply
// limit is withheld and says so. A viewer with no history, from an older Studio or withheld, draws no chart and no idle line.
//
// S-130 sends the Studio's machines and devices: what its own board's "Machines & devices" draws from what the service has
// already published, the devices it last read and the link it last read for its window. Each row crosses under an opaque key (a
// digest, never a UDID or an installation ID), with the parent it hangs from as another key: every device hangs from the Studio,
// and each Worker's share of a run hangs from that Worker's key. Only display text, the owners' words, a claim's label and age, a
// Worker's readiness and capacity, and its share's phase, project, kind of work and age cross. No pairing request, code, key,
// fingerprint, event, port, process, path or run identifier crosses, and nothing that answers or approves anything. A share whose
// Worker is not sent is not sent. Each list is bounded and says when it was cut; a reply that would pass the limit withholds the
// section and says so, after every other optional addition, so the base reading is never what is lost.
//
// The wire is SPEC.md's viewer read boundary; MonitorListener.swift owns who may read it.

/// The protocol's fixed limits. A larger request is refused before it is decoded.
enum MonitorWire {
    static let version = 1
    /// The one request there is.
    static let read = "read"
    static let mostRequestBytes = 4096
    /// Raised from 64 KiB by S-88, so the most a snapshot can hold with its queues still fits.
    static let mostReplyBytes = 262_144
    /// At most this many places of the numbered pool are sent; the rest are counted as truncated.
    static let mostSlots = 32
    static let mostIDCharacters = 64
    static let mostLabelCharacters = 120
    static let mostNameCharacters = 64
    /// At most this many jobs are sent (S-87); the rest are counted as truncated. Each carries at most this many work
    /// items and issue notices, so a whole reply stays inside `mostReplyBytes`.
    static let mostJobs = 12
    static let mostItems = 4
    static let mostNotices = 4
    static let mostHeldSlots = 4
    /// The queues' limits (S-88): runners, the branches each list of a runner names, failing tests, tickets,
    /// the holders each ticket names, lanes, and the length of an owner's state word.
    static let mostRunners = 8
    static let mostBranches = 16
    static let mostFailingTests = 8
    static let mostWaits = 16
    static let mostHolders = 8
    static let mostLanes = 8
    static let mostWordCharacters = 32
    /// The other pools of places a snapshot summarises (S-128); the rest are counted as truncated.
    static let mostPools = 8
    /// The observed spans of the numbered pool's activity a snapshot carries in all (S-129), shared equally among its places.
    static let mostHistorySpans = 1_536
    /// The machines a snapshot carries (S-130): the Studio's devices, the Workers its link shows, the aliases a device is
    /// configured with, and the pools of places and the blockers each Worker reports. The rest are counted as truncated.
    static let mostDevices = 16
    static let mostWorkers = 8
    static let mostAliases = 4
    static let mostWorkerPlaces = 4
    static let mostBlockers = 8
}

/// Which Studio this is: a stable identifier the viewer is configured with, and the name it shows.
struct MonitorStudio: Codable, Equatable, Sendable {
    let id: UUID
    let name: String
}

/// A viewer's whole request. `studio` is the Studio the viewer was configured to read; a service that is
/// not that Studio answers nothing.
struct MonitorRequest: Codable, Equatable, Sendable {
    let version: Int
    let request: String
    let studio: UUID
    let viewer: UUID
    let credential: String
}

/// Why a request was answered with no reading.
enum MonitorRefusal: String, Codable, Error, Equatable, Sendable, CaseIterable {
    case malformed, oversized, unsupportedVersion, unsupportedRequest, unauthorized, wrongStudio
}

/// One place of the numbered pool. `state` is `ResourceRowsContent.Place.State`'s word.
struct MonitorSlot: Codable, Equatable, Sendable {
    let id: String
    let state: String
    let label: String?
    let ageSeconds: Int?
    /// The published job (`MonitorJob.id`) holding this place, sent only for a verified join (S-128). Nil for no link,
    /// and from a Studio before S-128: then the place reads as held with no job linked, never as another place's job.
    var job: String? = nil
}

/// The numbered build slots as published. `state` is `current` for a pool read now, `lastKnown` for a
/// read kept after a failed one, and `unknown` otherwise; only a current pool can have a free place.
struct MonitorPool: Codable, Equatable, Sendable {
    let id: String
    let state: String
    let ageSeconds: Int?
    let capacity: Int?
    var slots: [MonitorSlot]
    /// True when the pool had more places than `MonitorWire.mostSlots`.
    let truncated: Bool
    /// The owner's class for a pool of the board's other resources (S-128): `reserved` or `shared`. Nil for the numbered pool.
    var poolClass: String? = nil
    /// The owner's own count of held places, nil where it did not count them (S-128). A viewer before S-128 ignores it.
    var held: Int? = nil
    /// Where the capacity comes from, in the owner's word (`configuration`, `discovered`).
    var origin: String? = nil
    /// How many tickets wait for this pool, for a pool read now whose owner records its waiters.
    var waiting: Int? = nil
    /// False when the owner keeps no waiter records for this pool, so its waiters are unknown, not none.
    var waitersRecorded: Bool? = nil
}

/// The board's other pools of places (S-128), each summarised as the numbered pool is. `withheld` says the summaries would
/// not fit one reply and were left out: a viewer then reads the pools as unknown, never as none.
struct MonitorOtherPools: Codable, Equatable, Sendable {
    var rows: [MonitorPool]
    /// True when the Studio had more pools than `MonitorWire.mostPools`, or any of them more places than it sends.
    let truncated: Bool
    var withheld = false
}

/// One merge-queue branch as its runner listed it: its name, the runner's own word for it and its published place.
struct MonitorMergeItem: Codable, Equatable, Sendable {
    let branch: String
    let state: String
    let position: Int?
}

/// One Lockkeeper runner as the Studio read it (S-88). `state` is `observed` for a publication read now, else `unknown`
/// with why; `lastKnown` says the facts below are its last good publication's. Lockkeeper's words are sent as themselves.
struct MonitorRunner: Codable, Equatable, Sendable {
    let owner: String
    var state: String
    var reason: String?
    var lastKnown: Bool
    var ageSeconds: Int?
    let runnerState: String?
    let runnerVersion: String?
    let membershipComplete: Bool?
    let memberCount: Int?
    let items: [MonitorMergeItem]
    let batch: RunnerPublication.Batch?
    let waiting: [String]?
    let held: [RunnerPublication.Held]?
    let lastRed: RunnerPublication.LastRed?
    var lastRedAgeSeconds: Int?
    let proseLane: RunnerPublication.ProseLane?
    /// The build-lease places the runner's gate holds, joined on the Studio: `slot-<n>` for a numbered place and `gate`
    /// for a landing-gate place, whose id carries its holder's process number and so stays on the Studio.
    var heldPlaces: [String]?
    /// True when a list of this runner's had more entries than `MonitorWire.mostBranches` or `mostFailingTests`.
    let truncated: Bool
}

/// One ticket waiting for a Studio resource, without its ticket name or process: its lane, its place, what it waits
/// for and who holds that, each as the owner recorded it.
struct MonitorWait: Codable, Equatable, Sendable {
    let lane: String
    let pool: String
    let lanePosition: Int?
    let ahead: Int?
    var ageSeconds: Int?
    let workload: String?
    let alsoNeeds: String?
    let admission: String?
    let state: String
    let liveness: String?
    let reason: String?
    let reasonSource: String
    let holders: [String]
    /// The ticket's label as display text (S-128), so the remote waiting line names each ticket as the Studio's line does.
    /// Withheld whole where it names a path; the ticket's own name, which carries its process number, never crosses.
    var label: String? = nil
}

/// The waits for the Studio's own resources, from its pool report. `state` is `observed` or `unknown` with why.
struct MonitorWaits: Codable, Equatable, Sendable {
    var state: String
    var reason: String?
    var lastKnown: Bool
    var ageSeconds: Int?
    let lanes: [QueuesContent.Lane]
    var tickets: [MonitorWait]
    /// Pools whose owner keeps no waiter records: their waiters are unknown, not absent.
    let unrecordedPools: [String]
    let truncated: Bool
}

/// The Studio's queues (S-88): its runners, and apart from them its resource waits. `runnersState` is `observed` when
/// at least one runner is configured and read, else `unknown` with why; no runner is ever made up to fill it.
struct MonitorQueues: Codable, Equatable, Sendable {
    var runnersState: String
    var runnersReason: String?
    var runners: [MonitorRunner]
    let runnersTruncated: Bool
    var waits: MonitorWaits
}

/// One whole snapshot. `generation` names one service life and `revision` counts its published readings.
struct MonitorSnapshot: Codable, Equatable, Sendable {
    let version: Int
    let studio: MonitorStudio
    let generation: UUID
    let revision: UInt64
    /// The numbered pool, or nil when this service has published none.
    var numbered: MonitorPool?
    /// The Studio's jobs (S-87), or nil when it publishes none: a viewer then shows them as unknown, never as none.
    var jobs: MonitorJobs? = nil
    /// The queues (S-88), or nil when this service has read none, or is a Studio from before S-88.
    var queues: MonitorQueues? = nil
    /// The other pools of places (S-128), or nil when this service has read none, or is a Studio from before S-128.
    var pools: MonitorOtherPools? = nil
    /// The numbered pool's activity over the Studio's day (S-129), or nil when it keeps none, or is a Studio from before S-129.
    var history: MonitorHistory? = nil
    /// The Studio's machines and devices (S-130), or nil when it publishes neither, or is a Studio from before S-130.
    var machines: MonitorMachines? = nil
}

/// The Studio's machines and devices as a viewer is sent them (S-130): its devices, each beneath the Studio, the Workers its link
/// shows, and each Worker's current share of a run, beneath that Worker. Every row has an opaque key that is the same from reading
/// to reading, and names its parent by key. `withheld` says the section would not fit one reply and was left out: a viewer then
/// reads the machines as unknown, never as none.
struct MonitorMachines: Codable, Equatable, Sendable {
    /// The parent key every device of the Studio's own names.
    static let studioKey = "studio"
    /// The Studio's devices as its device source last read them, or nil when it observes none.
    var devices: MonitorDevices?
    /// The Workers the Studio's link shows, in its order, or nil when it runs no link.
    var workers: [MonitorWorker]?
    /// Each Worker's share of a run as its own link carries it now, by the Worker's key. Nil with no link.
    var assignments: [MonitorAssignment]?
    /// True when the Studio had more devices or Workers than are sent, or a row more aliases, pools or blockers.
    let truncated: Bool
    var withheld = false
}

/// The Studio's device source as read (S-123): its state and age, and whether its claim record and device list were read, then each
/// device. `cause` is the source's word for why it is not current.
struct MonitorDevices: Codable, Equatable, Sendable {
    var state: String
    var cause: String?
    var lastKnown: Bool
    var ageSeconds: Int?
    let claims: String
    let claimsSource: String
    let inventory: String
    var inventoryAgeSeconds: Int?
    let lockAsked: Bool
    var rows: [MonitorDevice]
}

/// One device beneath its host: its name as the Studio's board shows it, what its list says it is, its connection and readiness in
/// Core's words, and its claim's holder label and age. No UDID, process or ticket crosses: waiters are counted.
struct MonitorDevice: Codable, Equatable, Sendable {
    /// An opaque digest of the device's identity, the same from reading to reading.
    let key: String
    /// The key of the machine it hangs from: `MonitorMachines.studioKey`.
    var host: String
    /// The name the Studio's own board shows, with its short distinction where two share a name.
    let name: String
    /// The device's own name and the aliases it is configured with, as display text.
    let deviceName: String?
    let aliases: [String]
    /// Whether the Studio's configuration names it; nil where the configuration could not be read.
    let configured: Bool?
    let model: String?
    let osVersion: String?
    let state: String
    var connection: String
    var readiness: String
    let lock: String
    let connectionState: String?
    let developerMode: String?
    let lastKnownState: String?
    var lastKnownAgeSeconds: Int?
    let claim: String
    var lease: String
    var holder: MonitorClaim?
    let waitingState: String
    /// How many runs wait for it.
    let waiting: Int
}

/// Who holds a device, as display text: the owner's word, the holder's own label and how long it has held the device.
struct MonitorClaim: Codable, Equatable, Sendable {
    let state: String
    let label: String?
    let liveness: String?
    var ageSeconds: Int?
}

/// One Worker as the Studio's link shows it (S-50, S-124): its readiness, what it reports and how old that is, never its identity.
struct MonitorWorker: Codable, Equatable, Sendable {
    struct Place: Codable, Equatable, Sendable { let pool: String; let count: Int }
    /// An opaque digest of the Worker's identity, the same from reading to reading.
    let key: String
    /// The name the Studio's board shows for it: the eight characters its own screen shows.
    let name: String
    var state: String
    let acceptsNewWork: Bool
    let blockers: [String]
    let lease: String?
    let requirementsMismatched: Bool
    var lastKnownState: String?
    var ageSeconds: Int?
    let power: String
    let places: [Place]
    /// `linked`, `lost` or `notConnected`, as the link said it; nil where no listener answered it.
    var link: String?
    let requirementsSent: Bool?
}

/// One Worker's share of a run as its own link carries it (S-124), beneath that Worker by its key: the phase the dispatcher observed,
/// the project, the kind of work and how long ago it was assigned. No run, partition or generation crosses.
struct MonitorAssignment: Codable, Equatable, Sendable {
    /// The key of the Worker it hangs from.
    let worker: String
    let phase: String
    let project: String
    let kind: String
    var ageSeconds: Int?
}

/// The numbered pool's activity as a viewer is sent it (S-129): each place's observed spans in milliseconds before the instant
/// the snapshot was made, one anchor for every place. Time no span covers is unknown, never idle.
struct MonitorHistory: Codable, Equatable, Sendable {
    /// One stretch of a place's day in one state: `held`, `unconfirmed` or `idle`. No holder or process.
    struct Span: Codable, Equatable, Sendable {
        let state: String
        /// Milliseconds relative to the snapshot: `from` before `to`, both between minus the window and zero.
        let from: Int
        let to: Int
    }
    struct Place: Codable, Equatable, Sendable {
        /// The place's position in the numbered pool's row, from 1, as the history keys it.
        let place: Int
        var spans: [Span]
    }
    /// The day the spans fall in, in seconds before the snapshot.
    let windowSeconds: Int
    var places: [Place]
    /// True when a place had more spans than its share, so its oldest were left unknown, or the pool more places than are sent.
    let truncated: Bool
    /// True when the history would not fit one reply and was left out: a viewer then reads it as unknown, never as idle.
    var withheld = false
}

/// One share of a recorded result: the Studio's own partitions, or those another Mac ran (S-87).
struct MonitorShare: Codable, Equatable, Sendable {
    /// `studio` for the Studio's own share, `other` for the share another Mac ran.
    let host: String
    let partitions: Int
    /// How many of them the Studio verifier read as complete.
    let complete: Int
    /// `complete` only when every partition is; `failed` when any failed; `incomplete` otherwise.
    let state: String
    let executed: Int
    let failed: Int
    let skipped: Int
}

/// One reason a recorded result is not complete: its family, who found it and its code. Never its detail.
struct MonitorNotice: Codable, Equatable, Sendable {
    let family: String
    let source: String
    let code: String
    let partition: String?
}

/// The result the Studio recorded for one run and candidate, as a viewer is sent it.
struct MonitorResult: Codable, Equatable, Sendable {
    let run: String
    let candidateTree: String
    let plan: String
    /// The Studio verifier's verdict: `complete`, `failed` or `unableToVerify`.
    let verdict: String
    let shares: [MonitorShare]
    let notices: [MonitorNotice]
    /// The first twelve characters of the verifier report's SHA-256, for a complete gate only.
    let reportDigest: String?
}

/// One work item a job names, by its identifiers and title.
struct MonitorWorkItem: Codable, Equatable, Sendable {
    let repository: String
    let kind: String
    let id: String
    let title: String?
}

/// One Studio job as published: its identity row and how it joins a recorded result.
struct MonitorJob: Codable, Equatable, Sendable {
    /// A stable key for the job: a digest of the Studio's qualified identity, so the same job keeps it across readings.
    let id: String
    /// The first eight characters of the installation the job runs on.
    let host: String
    /// `supplied`, `inferred`, `unlinked` or `unavailable`, as the Studio's own inspector says.
    let provenance: String
    let detail: String?
    let repository: String?
    let run: String?
    let branch: String?
    let submittedCommit: String?
    let candidateCommit: String?
    let candidateTree: String?
    let stage: String?
    let label: String?
    let heldSlots: [String]
    let items: [MonitorWorkItem]
    let itemCount: Int
    /// `linked`, `missing`, `mismatched` or `unknown`.
    let resultState: String
    /// The recorded result, present exactly when `resultState` is `linked`.
    let result: MonitorResult?
}

/// The Studio's jobs as published.
struct MonitorJobs: Codable, Equatable, Sendable {
    /// True when the Studio's latest job read failed and these rows are from its last good read.
    let lastKnown: Bool
    /// False when the Studio publishes no result source, so every job's result is unknown.
    let resultsPublished: Bool
    let rows: [MonitorJob]
    let truncated: Bool
}

/// The one reply to a request: a snapshot or a refusal, never both.
struct MonitorReply: Codable, Equatable, Sendable {
    let version: Int
    let snapshot: MonitorSnapshot?
    let refusal: MonitorRefusal?
    init(_ snapshot: MonitorSnapshot) { version = MonitorWire.version; self.snapshot = snapshot; refusal = nil }
    init(_ refusal: MonitorRefusal) { version = MonitorWire.version; snapshot = nil; self.refusal = refusal }
}

/// What the service has published, as it holds it now.
struct PublishedReading: Equatable, @unchecked Sendable {
    let generation: UUID
    let revision: UInt64
    /// This Mac's pools, or nil when the service observes none or has not read them yet.
    let resources: ResourceRowsContent?
    /// The job identity rows the service shows its own window (S-03), or nil when it observes no jobs (S-87).
    var jobs: JobInspectorContent? = nil
    /// The results this service recorded, oldest first, or nil when it publishes no result source (S-87).
    var results: [RecordedResult]? = nil
    /// The queues read with them (S-88), or nil when the service has not read them.
    var queues: QueuesContent? = nil
    /// The slot history as this service kept it, exported at the instant of the reading (S-129), or nil when it keeps none.
    var history: HoldHistory.Export? = nil
    #if os(macOS)
    /// The devices as the service last read them for its window, aged as its window shows them (S-130), or nil when it observes none.
    var devices: PhysicalDeviceContent? = nil
    /// The link as the service last published it for its window (S-130), or nil when it runs none.
    var link: LinkSnapshot? = nil
    #endif
}

/// A result the Studio recorded for one run and candidate (S-87): the Studio verifier's verdict and each partition as
/// the Studio read it. It is made from the S-11 gate evidence on the Mac. Paths, raw logs and issue details never enter it.
struct RecordedResult: Codable, Equatable, Sendable {
    struct Partition: Codable, Equatable, Sendable {
        let partition: String
        /// True for the Studio's own share (the residual), false for a share another Mac ran.
        let studio: Bool
        /// The verifier's word for this partition: `complete`, `failed` or `unableToVerify`.
        let state: String
        let executed: Int
        let failed: Int
        let skipped: Int
    }
    struct Issue: Codable, Equatable, Sendable {
        let family: String
        let source: String
        let code: String
        let partition: String?
    }
    let run: UUID
    let candidateTree: String
    let plan: String
    /// The verifier's verdict code: 0 complete, 1 failed, 2 unable to verify.
    let verdict: Int
    let partitions: [Partition]
    let issues: [Issue]
    /// The verifier report's SHA-256, for a complete gate only.
    let reportDigest: String?
}

#if os(macOS)
extension RecordedResult {
    /// What the Studio records of one returned gate: its verdict, partitions and issue codes, nothing else.
    init(_ evidence: GateEvidence, gate: GateDescription) {
        run = gate.run.runID; candidateTree = gate.candidateTree; plan = gate.plan; verdict = evidence.verdict.rawValue
        partitions = evidence.partitions.map {
            Partition(partition: $0.partition, studio: $0.residual, state: $0.state, executed: $0.executed, failed: $0.failed, skipped: $0.skipped)
        }
        issues = evidence.issues.map { Issue(family: $0.family, source: $0.source, code: $0.code, partition: $0.partition) }
        reportDigest = evidence.receipt?.reportDigest
    }
}
#endif

/// Where a monitor reads the published reading from. Reading it must change nothing.
protocol MonitorReadingSource: Sendable {
    func publishedReading() async -> PublishedReading
}

enum MonitorPublisher {
    /// The snapshot a viewer is sent for this reading.
    static func snapshot(_ reading: PublishedReading, studio: MonitorStudio) -> MonitorSnapshot {
        let links = links(reading.resources, jobs: reading.jobs)
        var snapshot = MonitorSnapshot(version: MonitorWire.version,
                                       studio: MonitorStudio(id: studio.id, name: bounded(studio.name, MonitorWire.mostNameCharacters)),
                                       generation: reading.generation, revision: reading.revision, numbered: numbered(reading.resources, links: links),
                                       jobs: jobs(reading.jobs, results: reading.results),
                                       queues: queues(reading.queues, resources: reading.resources),
                                       pools: others(reading.resources, links: links))
        snapshot.history = history(reading.history, resources: reading.resources)
        #if os(macOS)
        snapshot.machines = machines(devices: reading.devices, link: reading.link)
        #endif
        return fitted(snapshot: &snapshot)
    }

    /// The snapshot with its S-128 additions withheld where the whole reply would pass the limit: the other pools say they
    /// were withheld, and every place loses its job link, so what is sent is the base reading a Studio before S-128 sent.
    /// Where it still would not fit, the history (S-129) is withheld too, and says so, and then the machines (S-130). The numbered
    /// pool, the jobs and the queues are never what is dropped.
    static func fitted(snapshot: inout MonitorSnapshot, limit: Int = MonitorWire.mostReplyBytes) -> MonitorSnapshot {
        func fits() -> Bool { (try? JSONEncoder().encode(MonitorReply(snapshot)).count).map { $0 <= limit } ?? false }
        guard !fits() else { return snapshot }
        if let pools = snapshot.pools { snapshot.pools = MonitorOtherPools(rows: [], truncated: pools.truncated || !pools.rows.isEmpty, withheld: true) }
        if var numbered = snapshot.numbered {
            numbered.slots = numbered.slots.map { var slot = $0; slot.job = nil; return slot }
            snapshot.numbered = numbered
        }
        guard !fits() else { return snapshot }
        if let history = snapshot.history {
            snapshot.history = MonitorHistory(windowSeconds: history.windowSeconds, places: [], truncated: history.truncated || !history.places.isEmpty,
                                              withheld: true)
        }
        guard !fits(), let machines = snapshot.machines else { return snapshot }
        let carried = machines.devices.map { !$0.rows.isEmpty } == true || machines.workers.map { !$0.isEmpty } == true
        snapshot.machines = MonitorMachines(devices: nil, workers: nil, assignments: nil, truncated: machines.truncated || carried, withheld: true)
        return snapshot
    }

    /// The numbered pool's activity as it is sent (S-129): for each of its places, in its row's order, the observed spans of the
    /// export in whole milliseconds before the export's clock, which is the snapshot's one anchor. Only each span's state crosses:
    /// two touching spans of one state, which differed only by holder, are one. Unknown spans are not sent, because whatever no
    /// span covers is unknown. Each place keeps its latest spans up to its share of the bound. Nil without a numbered pool or a
    /// history; a history that kept nothing for a place sends that place with no spans, wholly unknown.
    static func history(_ export: HoldHistory.Export?, resources: ResourceRowsContent?) -> MonitorHistory? {
        guard let export, let pool = resources?.pools.first(where: { $0.poolClass == "numbered" }) else { return nil }
        let kept = export.places.filter { $0.poolClass == "numbered" && $0.pool == pool.id && $0.place >= 1 }.sorted { $0.place < $1.place }
        let sent = kept.filter { $0.place <= MonitorWire.mostSlots }
        let share = MonitorWire.mostHistorySpans / max(1, sent.count)
        let window = max(0, export.windowSeconds) * 1000
        var truncated = sent.count < kept.count
        let places = sent.map { place -> MonitorHistory.Place in
            var spans: [MonitorHistory.Span] = []
            for span in place.spans {
                guard ["held", "unconfirmed", "idle"].contains(span.state) else { continue }
                let from = min(0, max(-window, Int((span.from * 1000).rounded()))), to = min(0, max(-window, Int((span.to * 1000).rounded())))
                guard to > from else { continue }
                if let last = spans.last, last.state == span.state, last.to == from {
                    spans[spans.count - 1] = MonitorHistory.Span(state: last.state, from: last.from, to: to)
                } else {
                    spans.append(MonitorHistory.Span(state: span.state, from: from, to: to))
                }
            }
            if spans.count > share { truncated = true; spans = Array(spans.suffix(share)) }
            return MonitorHistory.Place(place: place.place, spans: spans)
        }
        return MonitorHistory(windowSeconds: export.windowSeconds, places: places, truncated: truncated)
    }

    /// Each place's job, by its selection key, where the join is verified (S-128): the pools and the jobs were both read now,
    /// the place is held, and exactly one job's held places name it. A kept reading, an unconfirmed holder, or two jobs
    /// claiming one place link nothing. The key is the job's published key, which names no path, process or holder.
    static func links(_ resources: ResourceRowsContent?, jobs: JobInspectorContent?) -> [String: String] {
        guard let resources, resources.state == "observed", !resources.lastKnown, let jobs, !jobs.lastKnown else { return [:] }
        let published = Set(jobs.rows.prefix(MonitorWire.mostJobs).map(\.id))
        var links: [String: String] = [:]
        for pool in resources.pools where pool.state == "available" {
            for place in ResourceRowsContent.places(pool) where place.state == .held {
                let key = SlotSelection.key(pool: pool.id, place: place.id)
                let holders = jobs.rows.filter { $0.heldSlots.contains(key) }
                guard holders.count == 1, let job = holders.first, !job.isLastKnown, published.contains(job.id) else { continue }
                links[key] = Self.key(job.id)
            }
        }
        return links
    }

    /// The Studio's jobs, each with the result it joins (S-87), or nil when the service observes none.
    static func jobs(_ content: JobInspectorContent?, results: [RecordedResult]?) -> MonitorJobs? {
        guard let content else { return nil }
        let rows = content.rows.prefix(MonitorWire.mostJobs).map { job($0, results: results) }
        return MonitorJobs(lastKnown: content.lastKnown || content.rows.contains(where: \.isLastKnown), resultsPublished: results != nil,
                           rows: rows, truncated: content.rows.count > MonitorWire.mostJobs)
    }

    /// One job's row with only its allowlisted facts, joined to its recorded result.
    static func job(_ row: JobInspectorContent.Row, results: [RecordedResult]?) -> MonitorJob {
        let (state, result) = join(row, results)
        let items = row.members.flatMap(\.items)
        return MonitorJob(id: key(row.id), host: bounded(row.host, MonitorWire.mostIDCharacters), provenance: row.provenance,
                          detail: label(row.provenanceDetail), repository: identifier(row.repository), run: identifier(row.runID),
                          branch: label(row.branch), submittedCommit: identifier(row.submittedCommit),
                          candidateCommit: identifier(row.candidateCommit), candidateTree: identifier(row.candidateTree),
                          stage: identifier(row.stage), label: label(row.leaseLabel),
                          heldSlots: row.heldSlots.prefix(MonitorWire.mostHeldSlots).map { bounded($0, MonitorWire.mostIDCharacters) },
                          items: items.prefix(MonitorWire.mostItems).map {
                              MonitorWorkItem(repository: bounded($0.repository, MonitorWire.mostIDCharacters), kind: bounded($0.kind, MonitorWire.mostIDCharacters),
                                              id: bounded($0.id, MonitorWire.mostIDCharacters), title: label($0.title))
                          },
                          itemCount: row.itemCount, resultState: state, result: result)
    }

    /// The result a job joins: only one recorded for the job's own run and candidate tree, both exact. A job with no run
    /// identity cannot be joined, so its result is unknown, as every result is when no result source is published.
    static func join(_ row: JobInspectorContent.Row, _ results: [RecordedResult]?) -> (state: String, result: MonitorResult?) {
        guard let results, let run = row.runID.flatMap(UUID.init(uuidString:)) else { return ("unknown", nil) }
        let forRun = results.filter { $0.run == run }
        if forRun.isEmpty { return ("missing", nil) }
        guard let tree = row.candidateTree, let recorded = forRun.last(where: { $0.candidateTree == tree }) else { return ("mismatched", nil) }
        return ("linked", result(recorded))
    }

    /// A recorded result as it is sent: each share summarised apart from the Studio verifier's own verdict.
    static func result(_ recorded: RecordedResult) -> MonitorResult {
        let shares = [true, false].compactMap { studio -> MonitorShare? in
            let parts = recorded.partitions.filter { $0.studio == studio }
            guard !parts.isEmpty else { return nil }
            let complete = parts.filter { $0.state == "complete" }.count
            let state = complete == parts.count ? "complete" : parts.contains { $0.state == "failed" } ? "failed" : "incomplete"
            return MonitorShare(host: studio ? "studio" : "other", partitions: parts.count, complete: complete, state: state,
                                executed: parts.reduce(0) { $0 + $1.executed }, failed: parts.reduce(0) { $0 + $1.failed },
                                skipped: parts.reduce(0) { $0 + $1.skipped })
        }
        let verdict = ["complete", "failed", "unableToVerify"].indices.contains(recorded.verdict)
            ? ["complete", "failed", "unableToVerify"][recorded.verdict] : "unableToVerify"
        return MonitorResult(run: recorded.run.uuidString.lowercased(), candidateTree: bounded(recorded.candidateTree, MonitorWire.mostIDCharacters),
                             plan: bounded(recorded.plan, MonitorWire.mostIDCharacters), verdict: verdict, shares: shares,
                             notices: recorded.issues.prefix(MonitorWire.mostNotices).map {
                                 MonitorNotice(family: bounded($0.family, MonitorWire.mostIDCharacters), source: bounded($0.source, MonitorWire.mostIDCharacters),
                                               code: bounded($0.code, MonitorWire.mostIDCharacters),
                                               partition: $0.partition.map { bounded($0, MonitorWire.mostIDCharacters) })
                             },
                             reportDigest: recorded.reportDigest.map { String($0.prefix(12)) })
    }

    /// A stable key for a qualified identity: its SHA-256, shortened. The identity itself is not sent whole.
    static func key(_ identity: String) -> String {
        "job-" + SHA256.hash(data: Data(identity.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    /// An identifier as sent: bounded, and withheld whole when it names a path.
    static func identifier(_ text: String?) -> String? {
        label(text).map { bounded($0, MonitorWire.mostIDCharacters) }
    }

    /// The queues as published: each runner with the places its gate holds joined from the pools read with it, and the
    /// resource waits apart, each bounded and allowlisted. Nil when the service has read no queues.
    static func queues(_ queues: QueuesContent?, resources: ResourceRowsContent?) -> MonitorQueues? {
        guard var joined = queues else { return nil }
        var pools = resources
        QueuesContent.joinLockkeeperPlaces(&joined, &pools)
        let runners = joined.merge.prefix(MonitorWire.mostRunners).map(runner)
        // A Studio with no runner configured, or none read, has no runner to show: that is unknown, never an empty queue.
        let state = joined.mergeState == "observed" && !runners.isEmpty ? "observed" : "unknown"
        let reason = state == "observed" ? nil : joined.mergeState == "observed" ? "not_configured" : joined.mergeReason
        return MonitorQueues(runnersState: state, runnersReason: reason.map(word), runners: runners,
                             runnersTruncated: joined.merge.count > MonitorWire.mostRunners, waits: waits(joined))
    }

    static func runner(_ queue: QueuesContent.MergeQueue) -> MonitorRunner {
        let most = MonitorWire.mostBranches
        let branch = { (text: String) in bounded(text, MonitorWire.mostLabelCharacters) }
        let batch = queue.batch.map { batch in
            RunnerPublication.Batch(id: bounded(batch.id, MonitorWire.mostIDCharacters), tier: word(batch.tier),
                                    members: batch.members.prefix(most).map(branch), base: bounded(batch.base, MonitorWire.mostIDCharacters),
                                    tip: bounded(batch.tip, MonitorWire.mostIDCharacters),
                                    gate: batch.gate.map { .init(stage: word($0.stage), startedAt: $0.startedAt, elapsedSeconds: $0.elapsedSeconds) })
        }
        let lastRed = queue.lastRed.map { red in
            RunnerPublication.LastRed(batch: bounded(red.batch, MonitorWire.mostIDCharacters), at: red.at,
                                      failingTests: red.failingTests.prefix(MonitorWire.mostFailingTests).map(branch),
                                      rejected: red.rejected.map(branch))
        }
        let places = queue.heldPlaces?.compactMap { id -> String? in
            if SlotName.isGate(id) { return "gate" }
            return SlotName.ordinal(id) != nil ? id : nil
        }
        let truncated = queue.items.count > most || (queue.batch?.members.count ?? 0) > most || (queue.waiting?.count ?? 0) > most
            || (queue.held?.count ?? 0) > most || (queue.lastRed?.failingTests.count ?? 0) > MonitorWire.mostFailingTests
        return MonitorRunner(owner: bounded(queue.owner, MonitorWire.mostIDCharacters), state: queue.state, reason: queue.reason.map(word),
                             lastKnown: queue.lastKnown, ageSeconds: queue.ageSeconds, runnerState: queue.runnerState.map(word),
                             runnerVersion: queue.runnerVersion.map(word), membershipComplete: queue.membershipComplete,
                             memberCount: queue.memberCount,
                             items: queue.items.prefix(most).map { MonitorMergeItem(branch: branch($0.branch), state: word($0.state), position: $0.position) },
                             batch: batch, waiting: queue.waiting?.prefix(most).map(branch),
                             held: queue.held?.prefix(most).map { .init(branch: branch($0.branch), behind: branch($0.behind)) },
                             lastRed: lastRed, lastRedAgeSeconds: queue.lastRedAgeSeconds,
                             proseLane: queue.proseLane.map { .init(state: word($0.state), branch: $0.branch.map(branch)) },
                             heldPlaces: places.flatMap { $0.isEmpty ? nil : $0 }, truncated: truncated)
    }

    /// The resource waits, without a ticket's name or process. A holder that is a landing-gate place's id, which carries
    /// a process number, is sent as `gate`; any other holder is a label, withheld whole where it names a path.
    static func waits(_ queues: QueuesContent) -> MonitorWaits {
        let tickets = queues.waits.prefix(MonitorWire.mostWaits).map { wait in
            var ticket = MonitorWait(lane: word(wait.lane), pool: word(wait.pool), lanePosition: wait.lanePosition, ahead: wait.ahead,
                        ageSeconds: wait.ageSeconds, workload: wait.workload.map(word), alsoNeeds: wait.alsoNeeds.map(word),
                        admission: wait.admission.map(word), state: word(wait.state), liveness: wait.liveness.map(word),
                        reason: label(wait.reason), reasonSource: word(wait.reasonSource),
                        holders: wait.holders.prefix(MonitorWire.mostHolders).compactMap { SlotName.isGate($0) ? "gate" : label($0) })
            ticket.label = label(wait.label)
            return ticket
        }
        return MonitorWaits(state: queues.resourceState, reason: queues.resourceReason.map(word), lastKnown: queues.resourceLastKnown,
                            ageSeconds: queues.resourceAgeSeconds,
                            lanes: queues.lanes.prefix(MonitorWire.mostLanes).map { .init(id: word($0.id), state: word($0.state), count: $0.count, truncated: $0.truncated) },
                            tickets: tickets, unrecordedPools: queues.unrecordedPools.prefix(MonitorWire.mostLanes).map(word),
                            truncated: queues.waits.count > MonitorWire.mostWaits)
    }

    /// An owner's state word, bounded.
    static func word(_ text: String) -> String { bounded(text, MonitorWire.mostWordCharacters) }

    /// Where a pool's capacity comes from, in the wire's own closed words (S-128): the owner's two words lose the owner, so the
    /// owner's name and the word for it never cross, and a word outside the vocabulary is not sent at all.
    static let originWords = ["configuration": "configuration", "environment": "environment", "owner_default": "default",
                              "owner_fixed": "fixed", "follows_build_lease": "followsLease", "unknown": "unknown"]
    static func originWord(_ origin: String) -> String? { originWords[origin] }

    /// The numbered pool's places, in the owner's order, with only the allowlisted facts of each.
    static func numbered(_ resources: ResourceRowsContent?, links: [String: String] = [:]) -> MonitorPool? {
        guard let resources, let pool = resources.pools.first(where: { $0.poolClass == "numbered" }) else { return nil }
        return summary(pool, in: resources, links: links, numbered: true)
    }

    /// Every other pool of places, in the owner's order, summarised as the numbered pool is (S-128). An allowance owns no
    /// place and is not sent. Nil when no pools were read, which a viewer shows as unknown.
    static func others(_ resources: ResourceRowsContent?, links: [String: String] = [:]) -> MonitorOtherPools? {
        guard let resources else { return nil }
        let pools = resources.pools.filter { $0.poolClass != "numbered" && $0.claimKind != ResourceClaimKind.logicalReservation.rawValue }
        let rows = pools.prefix(MonitorWire.mostPools).map { summary($0, in: resources, links: links, numbered: false) }
        return MonitorOtherPools(rows: rows, truncated: pools.count > MonitorWire.mostPools || rows.contains { $0.truncated })
    }

    /// One pool's places with only the allowlisted facts of each: id, state, holder label, age and a verified job link.
    static func summary(_ pool: ResourceRowsContent.Pool, in resources: ResourceRowsContent, links: [String: String], numbered: Bool) -> MonitorPool {
        let current = resources.state == "observed" && !resources.lastKnown && pool.state == "available"
        let state = current ? "current" : resources.lastKnown ? "lastKnown" : "unknown"
        let places = ResourceRowsContent.places(pool)
        var gates = 0
        let slots = places.prefix(MonitorWire.mostSlots).map { place -> MonitorSlot in
            // A place that is not current is never free: nothing vouches for it.
            let shown: ResourceRowsContent.Place.State = !current && place.state == .free ? .unread : place.state
            let claim = shown == .held || shown == .unconfirmed ? pool.claims.first { $0.id == place.id } : nil
            // A landing-gate place's id carries its holder's process number, which stays on the Studio: it crosses as the
            // pool's nth gate place, still a gate place to the viewer, and its job link moves with it.
            let id: String
            if SlotName.isGate(place.id) { gates += 1; id = "slot-gate-\(gates)" } else { id = bounded(place.id, MonitorWire.mostIDCharacters) }
            var slot = MonitorSlot(id: id, state: shown.rawValue,
                                   label: label(claim?.label), ageSeconds: claim?.ageSeconds)
            slot.job = current ? links[SlotSelection.key(pool: pool.id, place: place.id)] : nil
            return slot
        }
        var summary = MonitorPool(id: bounded(pool.id, MonitorWire.mostIDCharacters), state: state,
                                  ageSeconds: state == "lastKnown" ? resources.ageSeconds : nil,
                                  capacity: pool.capacity, slots: slots, truncated: places.count > MonitorWire.mostSlots)
        summary.poolClass = numbered ? nil : word(pool.poolClass)
        summary.held = state == "unknown" ? nil : pool.held
        summary.origin = originWord(pool.capacityOrigin)
        summary.waitersRecorded = current ? pool.waitsRecorded : nil
        summary.waiting = current ? pool.waiting : nil
        return summary
    }

    #if os(macOS)
    /// The machines as they are sent (S-130): the Studio's devices beneath it and the Workers its link shows, each Worker's share
    /// beneath it, each row as the Studio's own board names and draws it, allowlisted and bounded. Nil when the Studio observes no
    /// devices and runs no link. The Workers are the board's: a request that is not approved, or a revoked Worker, has no row.
    static func machines(devices: PhysicalDeviceContent?, link: LinkSnapshot?) -> MonitorMachines? {
        guard devices != nil || link != nil else { return nil }
        var truncated = false
        let sentDevices = devices.map { content -> MonitorDevices in
            let names = MachineRows.names(content.devices)
            truncated = truncated || content.devices.count > MonitorWire.mostDevices
            let rows = content.devices.prefix(MonitorWire.mostDevices).map { device -> MonitorDevice in
                truncated = truncated || device.aliases.count > MonitorWire.mostAliases
                return MonitorDevice(key: machineKey("device", device.id), host: MonitorMachines.studioKey,
                                     name: label(names[device.id]).map { bounded($0, MonitorWire.mostNameCharacters) } ?? "",
                                     deviceName: label(device.name).map { bounded($0, MonitorWire.mostNameCharacters) },
                                     aliases: device.aliases.prefix(MonitorWire.mostAliases).compactMap { label($0).map { bounded($0, MonitorWire.mostNameCharacters) } },
                                     configured: device.configured,
                                     model: label(device.model).map { bounded($0, MonitorWire.mostNameCharacters) }, osVersion: device.osVersion.map(word),
                                     state: word(device.state), connection: word(device.connection), readiness: word(device.readiness), lock: word(device.lock),
                                     connectionState: device.connectionState.map(word), developerMode: device.developerMode.map(word),
                                     lastKnownState: device.lastKnownState.map(word), lastKnownAgeSeconds: device.lastKnownAgeSeconds,
                                     claim: word(device.claim), lease: word(device.lease),
                                     holder: device.holder.map { MonitorClaim(state: word($0.state), label: label($0.label), liveness: $0.liveness.map(word),
                                                                              ageSeconds: $0.ageSeconds) },
                                     waitingState: word(device.waitingState), waiting: device.waiting.count)
            }
            return MonitorDevices(state: word(content.state), cause: content.reason.map(word), lastKnown: content.lastKnown, ageSeconds: content.ageSeconds,
                                  claims: word(content.claims), claimsSource: word(content.claimsSource), inventory: word(content.inventory),
                                  inventoryAgeSeconds: content.inventoryAgeSeconds, lockAsked: content.lockAsked, rows: rows)
        }
        var workers: [MonitorWorker]?, assignments: [MonitorAssignment]?
        if let link {
            let tracks = MachineTrack.workers(link.workers, pairing: link.pairing, assignments: link.assignments ?? [])
            truncated = truncated || tracks.count > MonitorWire.mostWorkers
            var sent: [MonitorWorker] = [], shares: [MonitorAssignment] = []
            for track in tracks.prefix(MonitorWire.mostWorkers) {
                guard let row = track.worker else { continue }
                let key = machineKey("worker", row.host)
                truncated = truncated || row.places.count > MonitorWire.mostWorkerPlaces || row.blockers.count > MonitorWire.mostBlockers
                sent.append(MonitorWorker(key: key, name: bounded(row.host, MonitorWire.mostNameCharacters), state: word(row.state),
                                          acceptsNewWork: row.acceptsNewWork, blockers: row.blockers.prefix(MonitorWire.mostBlockers).map(word),
                                          lease: row.lease.map(word), requirementsMismatched: row.requirementsMismatched,
                                          lastKnownState: row.lastKnownState.map(word), ageSeconds: row.ageSeconds, power: word(row.power),
                                          places: row.places.prefix(MonitorWire.mostWorkerPlaces).map { .init(pool: word($0.pool), count: $0.count) },
                                          link: row.link.map(word), requirementsSent: row.requirementsSent))
                // Only the share the Worker's own link carries for it: matched by host on the Studio, sent by the Worker's key.
                if let share = track.assignment {
                    shares.append(MonitorAssignment(worker: key, phase: word(share.phase), project: label(share.project).map {
                        bounded($0, MonitorWire.mostNameCharacters) } ?? "", kind: word(share.kind), ageSeconds: share.ageSeconds))
                }
            }
            workers = sent; assignments = shares
        }
        return MonitorMachines(devices: sentDevices, workers: workers, assignments: assignments, truncated: truncated)
    }
    #endif

    /// An opaque key for a machine's identity (S-130): its kind and a shortened SHA-256 of the identity, so a UDID or an installation
    /// is never sent, and the same machine keeps its key from reading to reading.
    static func machineKey(_ kind: String, _ identity: String) -> String {
        kind + "-" + SHA256.hash(data: Data((kind + ":" + identity).utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    /// A holder's label as display text: control characters removed and its length bounded. A label naming
    /// a path, as a word starting with `/` or `~`, is withheld whole, because part of a path is still a path.
    static func label(_ text: String?) -> String? {
        guard let text else { return nil }
        let words = text.split(whereSeparator: \.isWhitespace)
        if words.contains(where: { $0.hasPrefix("/") || $0.hasPrefix("~") }) { return nil }
        let cleaned = String(String.UnicodeScalarView(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        return cleaned.isEmpty ? nil : bounded(cleaned, MonitorWire.mostLabelCharacters)
    }

    static func bounded(_ text: String, _ most: Int) -> String {
        text.count > most ? String(text.prefix(most - 1)) + "…" : text
    }
}
