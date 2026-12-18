import SignalboxCore
import SwiftUI

// The seam every motion is built and tested on (S-29). `ImageRenderer` draws one still and runs no
// animation, and nobody watches the Studio's screen, so a motion is never something that only happens in
// a window: it is a pure function of the reading before, the reading now and a point, which the window's
// animation and a capture both evaluate.
//
// `PoolMotion.changes` names what two readings show to have changed and never invents a change: a place is
// compared only where both readings read its pool, and a place either reading could not vouch for says
// nothing. Given both readings' waiting tickets it also names the fills that are admissions (S-55): a ticket
// that waited before and whose own process holds the filled place now. It keeps the tickets of the reading before,
// so the ghosts can be drawn moving from where they stood (S-56). `MotionPoint` says where in the change a frame is. Both travel in the SwiftUI environment and
// both default to rest, which is the still final frame, so a view that reads neither draws as it always did.

/// Where in a motion a frame is drawn.
struct MotionPoint: Codable, Equatable {
    /// How far through the change from the reading before to the reading now: 0 at its start, 1 at its end.
    var progress: Double
    /// Seconds since the reading now was received.
    var elapsed: Double
    /// Where every motion ends, and what a capture that names no point draws.
    static let rest = MotionPoint(progress: 1, elapsed: 0)
    /// How a frame of a strip is labelled: its progress in whole hundredths, in digits and nothing else,
    /// so it reads the same in every language and no string is needed for it.
    var label: String { String(Int((progress * 100).rounded())) }
}

enum PoolMotion {
    /// One place of one pool, by the ids the pools content gives them.
    struct Place: Codable, Equatable, Hashable {
        let pool: String
        let place: String
    }
    /// A ticket that waited in the reading before and now holds the place it was admitted to (S-55).
    struct Admission: Codable, Equatable, Hashable {
        /// The owner's ticket name.
        let ticket: String
        let pool: String
        let place: String
    }
    /// What changed between two readings. A holder replaced in one place is in both lists.
    struct Changes: Codable, Equatable {
        /// Places not occupied in the reading before and occupied now, in the pools' and the owner's order.
        var filled: [Place] = []
        /// Places occupied in the reading before and not occupied now.
        var drained: [Place] = []
        /// Filled places the readings tie to the ticket that waited for them, in the order of `filled`. Only a
        /// comparison that was given both readings' tickets names any.
        var admissions: [Admission] = []
        /// The tickets that waited in the reading before, in the owner's order, where both readings' pools and waits were
        /// read now; nil otherwise (S-56). They say where each ghost stood, so an admitted ticket travels from there and a
        /// ticket that left with no admission fades there. They are where a change is drawn from, not a change, so two
        /// comparisons that name the same fills, drains and admissions are equal whatever they hold.
        var waitedBefore: [QueuesContent.Wait]? = nil
        /// The pools of the reading before that were compared, by id (S-132): what a place that filled or drained showed before, so
        /// the first frame of its travel says what was there. Like `waitedBefore` it is where a change is drawn from, not a change.
        var poolsBefore: [ResourceRowsContent.Pool] = []
        static let none = Changes()
        var isEmpty: Bool { filled.isEmpty && drained.isEmpty }
        static func == (one: Changes, other: Changes) -> Bool {
            one.filled == other.filled && one.drained == other.drained && one.admissions == other.admissions
        }
        func filled(_ place: String, in pool: String) -> Bool { filled.contains(Place(pool: pool, place: place)) }
        func drained(_ place: String, in pool: String) -> Bool { drained.contains(Place(pool: pool, place: place)) }
        /// A place as the reading before showed it, with its pool, where that pool was compared and listed the place (S-132).
        func before(_ place: String, in pool: String) -> (place: ResourceRowsContent.Place, pool: ResourceRowsContent.Pool)? {
            guard let earlier = poolsBefore.first(where: { $0.id == pool }),
                  let shown = ResourceRowsContent.places(earlier).first(where: { $0.id == place }) else { return nil }
            return (shown, earlier)
        }
    }

    /// A reading that says what is so now. One kept after a failed read, or not read at all, is compared with nothing.
    private static func current(_ content: ResourceRowsContent) -> Bool { content.state == "observed" && !content.lastKnown }
    /// What one reading says of a pool's places: each place's state and, where its claim names one, its holder's process.
    private static func places(_ pool: ResourceRowsContent.Pool) -> (order: [String], states: [String: ResourceRowsContent.Place.State], holders: [String: Int32]) {
        let listed = ResourceRowsContent.places(pool)
        let holders = pool.claims.reduce(into: [String: Int32]()) { found, claim in
            if let process = claim.processID, found[claim.id] == nil { found[claim.id] = process }
        }
        let states = listed.reduce(into: [String: ResourceRowsContent.Place.State]()) { found, place in
            if found[place.id] == nil { found[place.id] = place.state }
        }
        return (listed.map(\.id), states, holders)
    }

    /// The places that filled and drained between two readings, compared by the place's own id.
    ///
    /// A place is occupied when it is held or when a holder nothing confirms still sits in it. It filled when
    /// it was not occupied before and is now, and drained when it was and is not; one the owner lists only
    /// while it is held (a landing gate) counts as not occupied in the reading that does not list it. Two
    /// different process ids in one place are a drain and a fill of that place; a holder whose process either
    /// reading does not name is taken to be the same holder. A pool either reading could not read, a pool only
    /// one reading has, and a place either reading shows as unread all yield no change. An allowance owns no
    /// place, so it never appears.
    static func changes(from before: ResourceRowsContent?, to now: ResourceRowsContent?) -> Changes {
        guard let before, let now, current(before), current(now) else { return .none }
        var changes = Changes()
        var compared = Set<String>()
        for pool in now.pools where pool.state == "available" && compared.insert(pool.id).inserted {
            guard let earlier = before.pools.first(where: { $0.id == pool.id }), earlier.state == "available" else { continue }
            changes.poolsBefore.append(earlier)
            let was = places(earlier), isNow = places(pool)
            // The owner's order now, then any place it no longer lists, in the order it had.
            for id in isNow.order + was.order.filter({ isNow.states[$0] == nil }) {
                let old = was.states[id], new = isNow.states[id]
                guard old != .unread, new != .unread else { continue }
                let place = Place(pool: pool.id, place: id)
                switch (old == .held || old == .unconfirmed, new == .held || new == .unconfirmed) {
                case (false, true): changes.filled.append(place)
                case (true, false): changes.drained.append(place)
                case (true, true):
                    guard let left = was.holders[id], let arrived = isNow.holders[id], left != arrived else { continue }
                    changes.drained.append(place); changes.filled.append(place)
                case (false, false): continue
                }
            }
        }
        return changes
    }

    /// The places that filled and drained between two readings, and the admissions among the fills.
    static func changes(from before: ResourceReading?, to now: ResourceReading?) -> Changes {
        var changes = changes(from: before?.resources, to: now?.resources)
        changes.admissions = admissions(changes.filled, from: before, to: now)
        if let before, let now, current(before.resources), current(now.resources), current(before.queues), current(now.queues) {
            changes.waitedBefore = before.queues.waits
        }
        return changes
    }

    /// Resource waits that say what is so now: read just now, not kept after a failed read.
    private static func current(_ queues: QueuesContent) -> Bool { queues.resourceState == "observed" && !queues.resourceLastKnown }

    /// The fills that are admissions, joined on process identity (S-55, D-26). A ticket is admitted to a place when it
    /// waited for that place's pool in the reading before and waits no more, the place filled between the two
    /// readings, and the place's holder now has the ticket's process ID and the same process start (S-132: both records
    /// must give one), so a reused process ID is no admission. Anything short of that is a plain fill and a vanished
    /// ticket: an ID or a start missing on either side, resource waits either reading could not read now, or holders
    /// whose IDs match no ticket. A ticket that would pair with two places, or a place with two tickets, pairs with none,
    /// so each ticket and each place is in at most one admission. Nothing is ever joined by label or by position.
    static func admissions(_ filled: [Place], from before: ResourceReading?, to now: ResourceReading?) -> [Admission] {
        guard let before, let now, !filled.isEmpty, current(before.queues), current(now.queues) else { return [] }
        let waiting = Set(now.queues.waits.map(\.id))
        var seen = Set<String>()
        let gone = before.queues.waits.filter { seen.insert($0.id).inserted && !waiting.contains($0.id) && $0.processID != nil }
        func holder(_ place: Place) -> ResourceRowsContent.Claim? {
            now.resources.pools.first { $0.id == place.pool }?.claims.first { $0.id == place.place }
        }
        func joins(_ ticket: QueuesContent.Wait, _ place: Place) -> Bool {
            guard ticket.pool == place.pool, let claim = holder(place), let process = claim.processID, process == ticket.processID else { return false }
            // Without both starts a reused process ID cannot be told from the same process: no journey is drawn.
            guard let held = claim.processStart, let waited = ticket.processStart else { return false }
            return held == waited
        }
        let pairs = filled.flatMap { place in gone.filter { joins($0, place) }.map { (ticket: $0.id, place: place) } }
        let tickets = Dictionary(pairs.map { ($0.ticket, 1) }, uniquingKeysWith: +)
        let places = Dictionary(pairs.map { ($0.place, 1) }, uniquingKeysWith: +)
        return pairs.filter { tickets[$0.ticket] == 1 && places[$0.place] == 1 }
            .map { Admission(ticket: $0.ticket, pool: $0.place.pool, place: $0.place.place) }
    }

    /// The reading before, pools and waits both, from a pools report file. A file that is not a supported pools
    /// report is an error, as for `reading`.
    static func resourceReading(_ file: URL) throws -> ResourceReading {
        guard let data = try? Data(contentsOf: file), let report = try? PoolReport.decode(data), report.isSupported else {
            throw PreviewError.motionReadingUnreadable
        }
        return ResourceReading(resources: ResourceRowsContent(report, failure: nil, ageSeconds: nil),
                               queues: QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil,
                                                     runners: []))
    }

    /// The reading before, from a pools report file. A file that is not a supported pools report is an error:
    /// a capture that was told what to compare with never quietly compares with nothing.
    static func reading(_ file: URL) throws -> ResourceRowsContent { try resourceReading(file).resources }
    #if os(macOS)
    /// The devices of `--devices-before`, read as the overview shows them (S-62). One that cannot be read fails the capture.
    static func devices(_ file: URL) throws -> PhysicalDeviceContent {
        guard let data = try? Data(contentsOf: file), let report = try? DeviceReport.decode(data) else { throw PreviewError.motionReadingUnreadable }
        return PhysicalDeviceContent(report, failure: nil, ageSeconds: nil)
    }
    #endif

    /// The points a strip's frames are drawn at: evenly from the start of the change to `point`. One frame is `point` itself.
    static func points(to point: MotionPoint, frames: Int) -> [MotionPoint] {
        guard frames > 1 else { return [point] }
        return (0..<frames).map { MotionPoint(progress: point.progress * Double($0) / Double(frames - 1), elapsed: point.elapsed) }
    }

    #if os(macOS)
    /// The service as it is found `seconds` after it was read, with nothing read since: every source's age is
    /// that much older and its state is what the freshness contract makes of the new age. A source with no
    /// age to add to stays as it was.
    static func elapsed(_ state: ConnectionState, seconds: Double) -> ConnectionState {
        guard case .connected(var snapshot) = state, seconds > 0, let ages = snapshot.freshness else { return state }
        let start: UInt64 = 1 << 50
        let later = start + UInt64(min(seconds, 1_000_000_000) * 1_000_000_000)
        snapshot.freshness = ages.map { age in
            SourceLedger(restoring: [age], generation: age.generation, receivedAt: start).ages(now: later).first ?? age
        }
        return .connected(snapshot)
    }
    #endif

    /// What `--capture-format motion-json` writes: the changes with their admissions, the point the capture was
    /// asked for, and the point of each frame a picture of it would hold.
    struct Export: Codable, Equatable {
        var filled: [Place]
        var drained: [Place]
        var admissions: [Admission]
        var point: MotionPoint
        var frames: [MotionPoint]
        /// Which status symbols move in this reading (S-62).
        var symbols: SymbolMotion
        init(_ changes: Changes, point: MotionPoint, frames: Int?, symbols: SymbolMotion = SymbolMotion()) {
            filled = changes.filled; drained = changes.drained; admissions = changes.admissions; self.point = point
            self.frames = PoolMotion.points(to: point, frames: frames ?? 1)
            self.symbols = symbols
        }
        /// Sorted keys so two exports of one pair of readings are byte-identical.
        func json() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            return try encoder.encode(self)
        }
    }
}

private struct MotionPointKey: EnvironmentKey { static let defaultValue = MotionPoint.rest }
private struct PoolChangesKey: EnvironmentKey { static let defaultValue = PoolMotion.Changes.none }
extension EnvironmentValues {
    /// The point of the motion a view is drawn at. Rest unless a capture names a point or an animation drives one.
    var motionPoint: MotionPoint {
        get { self[MotionPointKey.self] }
        set { self[MotionPointKey.self] = newValue }
    }
    /// What changed between the reading before and the one being drawn. Nothing unless a pair of readings was compared.
    var poolChanges: PoolMotion.Changes {
        get { self[PoolChangesKey.self] }
        set { self[PoolChangesKey.self] = newValue }
    }
}

/// Frames of one view side by side, each drawn at its own point and labelled with it above its top-left corner.
/// The band the label sits in is added above each frame, so a frame's own pixels are the capture's.
struct MotionStrip<Frame: View>: View {
    let points: [MotionPoint]
    let changes: PoolMotion.Changes
    @ViewBuilder var frame: () -> Frame

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                frame().environment(\.motionPoint, point)
                    .padding(.top, MotionStripMetrics.labelHeight)
                    .overlay(alignment: .topLeading) {
                        Text(verbatim: point.label).font(.title3.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(Palette.secondaryText.color)
                            .padding(.leading, MotionStripMetrics.labelInset)
                            .frame(height: MotionStripMetrics.labelHeight)
                            .accessibilityHidden(true)
                    }
                    .background(Palette.surface.color)
            }
        }
        .environment(\.poolChanges, changes)
    }
}
enum MotionStripMetrics {
    /// The band above each frame that holds its label.
    static let labelHeight: CGFloat = 28
    /// The label starts where the card's own content does.
    static let labelInset: CGFloat = 24
    /// The most frames one strip holds: twelve cards side by side is already 13,200 points wide.
    static let mostFrames = 12
}
// MARK: - Status symbols that move (S-62)
/// Which status symbols move, as pure values, since `ImageRenderer` cannot capture a symbol effect in flight: a frame cannot be
/// the test, the trigger is. Two symbols move. The antenna pulses its waves while the link is listening for or holding a
/// Worker, and is still when the link is not running, has no identity or could not open its port. A device glyph plays one
/// short effect in the reading where the device goes from not attached to attached, and not again until it has left and come
/// back. The state word beside each symbol already says listening, linked or attached, so a still frame lacks nothing.
struct SymbolMotion: Codable, Equatable {
    /// The symbols moving while their state holds, by name, sorted: `antenna`, or nothing.
    var active: [String] = []
    /// The one-shot effects this reading fires against the one before, sorted: `device:<id>` for each device that connected.
    var fired: [String] = []
    static let antenna = "antenna"
    static let antennaSymbol = "antenna.radiowaves.left.and.right"
    static func device(_ id: String) -> String { "device:" + id }
    // What moves is read from the Mac card's link and devices; the iPad (S-89) draws neither.
    #if os(macOS)
    /// The live link's antenna moves while it listens, with a Worker linked or not; starting, stopped, stale and every setup
    /// failure (no identity, a port that would not open) leave it still.
    static func antennaMoves(_ link: LinkSnapshot) -> Bool { link.state == "listening" }
    /// A replay's listener is shown only while it listens: its antenna moves wherever it is shown.
    static func antennaMoves(_ link: LinkContent?) -> Bool { link != nil }
    /// Whether a device connected between two readings: not attached before, attached now. A first reading, or a device
    /// whose attachment nothing said before, fires nothing, because no change was observed.
    static func connects(from before: PhysicalDeviceContent.Device?, to now: PhysicalDeviceContent.Device) -> Bool {
        before?.connection == DeviceConnection.disconnected.rawValue && now.connection == DeviceConnection.attached.rawValue
    }
    /// The devices that connected between two readings, by id, in the order the reading now lists them.
    static func connected(from before: PhysicalDeviceContent?, to now: PhysicalDeviceContent?) -> [String] {
        guard let before, let now else { return [] }
        let earlier = Dictionary(before.devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return now.devices.filter { connects(from: earlier[$0.id], to: $0) }.map(\.id)
    }
    /// What moves in a card, against the devices of the reading before.
    static func of(_ content: CardContent, devicesBefore: PhysicalDeviceContent? = nil) -> SymbolMotion {
        let listening = content.link.map { antennaMoves($0.link) } ?? (antennaMoves(content.pairing?.link) || antennaMoves(content.workers?.link))
        return SymbolMotion(active: listening ? [antenna] : [], fired: connected(from: devicesBefore, to: content.devices).map(device).sorted())
    }
    #endif
}
