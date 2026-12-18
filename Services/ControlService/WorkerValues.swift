import Foundation

// The public values a Worker's machine row is drawn from (S-131): its card, from its last report, and the share of a Studio run its
// own link carries. They were the registry's and the link session's; they stand apart so the iPad, which runs neither, draws a
// viewer's Worker rows with the same types the Studio's board does.

/// One Worker machine card. Public values only.
struct WorkerCardRow: Codable, Equatable, Identifiable {
    struct Place: Codable, Equatable { let pool: String; let count: Int }
    /// What the Worker's last report says the machine is, as it sent it. Shown verbatim.
    struct Capabilities: Codable, Equatable {
        let architecture: String
        /// Version and build, as `27.2 (24C101)`.
        let operatingSystem: String
        let xcode: String
    }
    var id: String { host }
    let host: String
    /// A `WorkerEligibility` raw value.
    let state: String
    let acceptsNewWork: Bool
    /// `ReadinessBlocker` raw values, in the order reported. Empty for ready and for "reason not reported".
    let blockers: [String]
    /// A `LeasePresentation` raw value, kept as the admission reason of a busy Worker.
    let lease: String?
    let requirementsMismatched: Bool
    /// What the card showed before it went stale, so an old label never reads as current.
    let lastKnownState: String?
    let ageSeconds: Int?
    /// `external`, `battery` or `unknown`.
    let power: String
    /// Resource groups this host reports (one simulator place on the MacBook).
    let places: [Place]
    /// Absent until a report carries capabilities.
    var capabilities: Capabilities? = nil
    /// `linked` while this Worker's lanes are open on the link listener, `lost` once they closed.
    /// Absent for a Worker no listener has answered: a fixture's Worker claims no link.
    var link: String? = nil
    /// False when this Mac holds no requirements to send, so no Worker can have been told what the
    /// work needs. Present only beside `link`.
    var requirementsSent: Bool? = nil
}

/// One paired Worker's current share of a Studio run, as its own authenticated link carries it (S-124). It names the attempt
/// exactly (machine by host, run, partition and generation), the phase the dispatcher has observed, the project and kind of
/// work, and how long ago Core assigned it on this Mac's monotonic clock. The phases are the dispatcher's own: waiting for the
/// Worker's admission, granted, returning evidence (the evidence offer is when `.started` is observed, so this never dates
/// test execution), and completed once a result was collected. Public values only.
struct WorkerAssignment: Codable, Equatable, Sendable {
    enum Phase: String, Codable, CaseIterable, Sendable {
        case waitingAdmission, granted, returningEvidence, completed
        /// Whether the phase is current work. A completion is not.
        var isCurrent: Bool { self != .completed }
    }
    /// The Worker's host as its card names it: the first eight characters of its installation ID.
    let host: String
    /// The run's ID, lowercased.
    let run: String
    let partition: String
    let generation: UInt64
    /// A `Phase` raw value. Kept as text so a phase this app does not know is read as no assignment, not as a decode failure.
    let phase: String
    /// The gate's repository key: the project the work is for.
    let project: String
    /// A `WorkKind` raw value.
    let kind: String
    /// Seconds since Core assigned this attempt, on this Mac's monotonic clock. Nil once it is completed.
    let ageSeconds: Int?
    /// The phase, where this app knows it.
    var known: Phase? { Phase(rawValue: phase) }
}
