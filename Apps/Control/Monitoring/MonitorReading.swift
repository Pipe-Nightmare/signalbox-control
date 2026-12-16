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
    /// The Studio's published jobs (S-87), in its order, or nil when there is no reading or it publishes no jobs.
    let jobs: [MonitorJob]?
    /// True when the jobs are from a kept reading or the Studio's own last good job read.
    let jobsLastKnown: Bool
    /// True when the Studio publishes its recorded results; otherwise every job's result is unknown.
    let resultsPublished: Bool
    let jobsTruncated: Bool

    /// Unknown: no reading, or a reading with no numbered pool.
    var slotsUnknown: Bool { tiles.isEmpty }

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
        if case .unavailable(let failure) = connection { retryStopped = failure.stopsRetry } else { retryStopped = false }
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
        guard let snapshot = reading, snapshot.studio.id == studio.id, let pool = snapshot.numbered else {
            poolState = nil; poolAgeSeconds = nil; tiles = []; truncated = false
            return
        }
        poolState = pool.state; poolAgeSeconds = pool.ageSeconds
        tiles = pool.tiles(language: language)
        truncated = pool.truncated
    }
}

extension MonitorPool {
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
        return ResourceRowsContent.Pool(id: id, poolClass: "numbered", claimKind: "physical", owner: nil,
                                        state: isCurrent ? "available" : "unknown", capacity: capacity, capacityOrigin: "published",
                                        held: nil, unknown: nil, free: isCurrent ? free : nil, claims: claims, slots: slots.map(\.id),
                                        members: [], waitsRecorded: false, waiting: nil)
    }

    /// One tile per published slot, as the local window draws a place.
    func tiles(language: String = "en") -> [SlotTile.Content] {
        let pool = rows
        return places.map { SlotTile.content($0, in: pool, language: language) }
    }
}
