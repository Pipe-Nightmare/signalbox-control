import CryptoKit
import Foundation

// The viewer-only monitor projection (S-83). A viewer on another Mac reads one bounded, versioned
// whole snapshot of what this service has already published: the Studio's identity and its numbered
// build slots, each with its state, its holder's label and how long it has been held. Nothing else
// crosses the wire. Process IDs, holder identities, working directories, owners, reasons, waits, the
// queues, the link, the devices and the slot history stay on the Studio, and so does every path:
// a holder label that names one is withheld, never shortened.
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
// The wire is SPEC.md's viewer read boundary; MonitorListener.swift owns who may read it.

/// The protocol's fixed limits. A larger request is refused before it is decoded.
enum MonitorWire {
    static let version = 1
    /// The one request there is.
    static let read = "read"
    static let mostRequestBytes = 4096
    static let mostReplyBytes = 65_536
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
}

/// The numbered build slots as published. `state` is `current` for a pool read now, `lastKnown` for a
/// read kept after a failed one, and `unknown` otherwise; only a current pool can have a free place.
struct MonitorPool: Codable, Equatable, Sendable {
    let id: String
    let state: String
    let ageSeconds: Int?
    let capacity: Int?
    let slots: [MonitorSlot]
    /// True when the pool had more places than `MonitorWire.mostSlots`.
    let truncated: Bool
}

/// One whole snapshot. `generation` names one service life and `revision` counts its published readings.
struct MonitorSnapshot: Codable, Equatable, Sendable {
    let version: Int
    let studio: MonitorStudio
    let generation: UUID
    let revision: UInt64
    /// The numbered pool, or nil when this service has published none.
    let numbered: MonitorPool?
    /// The Studio's jobs (S-87), or nil when it publishes none: a viewer then shows them as unknown, never as none.
    var jobs: MonitorJobs? = nil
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
        MonitorSnapshot(version: MonitorWire.version, studio: MonitorStudio(id: studio.id, name: bounded(studio.name, MonitorWire.mostNameCharacters)),
                        generation: reading.generation, revision: reading.revision, numbered: numbered(reading.resources),
                        jobs: jobs(reading.jobs, results: reading.results))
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

    /// The numbered pool's places, in the owner's order, with only the allowlisted facts of each.
    static func numbered(_ resources: ResourceRowsContent?) -> MonitorPool? {
        guard let resources, let pool = resources.pools.first(where: { $0.poolClass == "numbered" }) else { return nil }
        let current = resources.state == "observed" && !resources.lastKnown && pool.state == "available"
        let state = current ? "current" : resources.lastKnown ? "lastKnown" : "unknown"
        let places = ResourceRowsContent.places(pool)
        let slots = places.prefix(MonitorWire.mostSlots).map { place -> MonitorSlot in
            // A place that is not current is never free: nothing vouches for it.
            let shown: ResourceRowsContent.Place.State = !current && place.state == .free ? .unread : place.state
            let claim = shown == .held || shown == .unconfirmed ? pool.claims.first { $0.id == place.id } : nil
            return MonitorSlot(id: bounded(place.id, MonitorWire.mostIDCharacters), state: shown.rawValue,
                               label: label(claim?.label), ageSeconds: claim?.ageSeconds)
        }
        return MonitorPool(id: bounded(pool.id, MonitorWire.mostIDCharacters), state: state,
                           ageSeconds: state == "lastKnown" ? resources.ageSeconds : nil,
                           capacity: pool.capacity, slots: slots, truncated: places.count > MonitorWire.mostSlots)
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
