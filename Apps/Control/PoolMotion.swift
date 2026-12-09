import SignalboxCore
import SwiftUI

// The seam every motion is built and tested on (S-29). `ImageRenderer` draws one still and runs no
// animation, and nobody watches the Studio's screen, so a motion is never something that only happens in
// a window: it is a pure function of the reading before, the reading now and a point, which the window's
// animation and a capture both evaluate.
//
// `PoolMotion.changes` names what two readings show to have changed and never invents a change: a place is
// compared only where both readings read its pool, and a place either reading could not vouch for says
// nothing. `MotionPoint` says where in the change a frame is. Both travel in the SwiftUI environment and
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
    /// What changed between two readings. A holder replaced in one place is in both lists.
    struct Changes: Codable, Equatable {
        /// Places not occupied in the reading before and occupied now, in the pools' and the owner's order.
        var filled: [Place] = []
        /// Places occupied in the reading before and not occupied now.
        var drained: [Place] = []
        static let none = Changes()
        var isEmpty: Bool { filled.isEmpty && drained.isEmpty }
        func filled(_ place: String, in pool: String) -> Bool { filled.contains(Place(pool: pool, place: place)) }
        func drained(_ place: String, in pool: String) -> Bool { drained.contains(Place(pool: pool, place: place)) }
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

    /// The reading before, from a pools report file. A file that is not a supported pools report is an error:
    /// a capture that was told what to compare with never quietly compares with nothing.
    static func reading(_ file: URL) throws -> ResourceRowsContent {
        guard let data = try? Data(contentsOf: file), let report = try? PoolReport.decode(data), report.isSupported else {
            throw PreviewError.motionReadingUnreadable
        }
        return ResourceRowsContent(report, failure: nil, ageSeconds: nil)
    }

    /// The points a strip's frames are drawn at: evenly from the start of the change to `point`. One frame is `point` itself.
    static func points(to point: MotionPoint, frames: Int) -> [MotionPoint] {
        guard frames > 1 else { return [point] }
        return (0..<frames).map { MotionPoint(progress: point.progress * Double($0) / Double(frames - 1), elapsed: point.elapsed) }
    }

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

    /// What `--capture-format motion-json` writes: the changes, the point the capture was asked for, and the
    /// point of each frame a picture of it would hold.
    struct Export: Codable, Equatable {
        var filled: [Place]
        var drained: [Place]
        var point: MotionPoint
        var frames: [MotionPoint]
        init(_ changes: Changes, point: MotionPoint, frames: Int?) {
            filled = changes.filled; drained = changes.drained; self.point = point
            self.frames = PoolMotion.points(to: point, frames: frames ?? 1)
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
