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
}

/// Where a monitor reads the published reading from. Reading it must change nothing.
protocol MonitorReadingSource: Sendable {
    func publishedReading() async -> PublishedReading
}

enum MonitorPublisher {
    /// The snapshot a viewer is sent for this reading.
    static func snapshot(_ reading: PublishedReading, studio: MonitorStudio) -> MonitorSnapshot {
        MonitorSnapshot(version: MonitorWire.version, studio: MonitorStudio(id: studio.id, name: bounded(studio.name, MonitorWire.mostNameCharacters)),
                        generation: reading.generation, revision: reading.revision, numbered: numbered(reading.resources))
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
