import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SignalboxControl

// The motion seam (S-29): two readings of the pools name the places that filled and drained and never a
// change nothing showed; a capture can be drawn at any point of that change, alone or as a strip of
// labelled frames, and can export the changes; and the window's model keeps the reading before beside
// the current one. No view reads the point yet, so a frame's own pixels are the plain capture's.

private typealias Pool = ResourceRowsContent.Pool
private typealias Claim = ResourceRowsContent.Claim
private typealias Changes = PoolMotion.Changes

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func fixture(_ name: String) -> URL { repository.appendingPathComponent("Tests/Fixtures/" + name) }
private func pools(_ name: String) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(try Data(contentsOf: fixture(name))), failure: nil, ageSeconds: nil)
}
private func moved(_ place: String, in pool: String = "numbered") -> PoolMotion.Place { PoolMotion.Place(pool: pool, place: place) }
private func claim(_ id: String, process: Int32? = 100, start: String? = nil, confirmed: Bool = true) -> Claim {
    Claim(id: id, lease: confirmed ? "occupied" : "unknown", label: "job " + id, liveness: confirmed ? "live" : "absent", ageSeconds: 60,
          workload: nil, reason: nil, exclusive: false, processID: process, runnerPID: nil, processStart: start)
}
/// A pool of places: its claims, the slots its owner lists (its claims' own unless said), and its free count.
private func pool(_ claims: [Claim], id: String = "numbered", slots: [String]? = nil, free: Int? = 0, state: String = "available") -> Pool {
    Pool(id: id, poolClass: "numbered", claimKind: "physical", owner: "build-lease", state: state, capacity: claims.count + (free ?? 0),
         capacityOrigin: "configuration", held: claims.count, unknown: 0, free: free, claims: claims, slots: slots ?? claims.map(\.id),
         members: [], waitsRecorded: true, waiting: 0)
}
private func allowance(members: [String]) -> Pool {
    Pool(id: "render", poolClass: "allowance", claimKind: "logicalReservation", owner: "build-lease", state: "available", capacity: 1,
         capacityOrigin: "owner_default", held: members.count, unknown: 0, free: 1 - members.count, claims: [], slots: [],
         members: members, waitsRecorded: true, waiting: 0)
}
private func shown(_ pools: [Pool]) -> ResourceRowsContent {
    ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: pools)
}
private func snapshot(_ resources: ResourceRowsContent, queues: QueuesContent = .notObserved, epoch: UUID = UUID(), revision: UInt64 = 1,
                      freshness: [SourceAge]? = nil) -> ServiceSnapshot {
    ServiceSnapshot(epoch: epoch, revision: revision, admission: .open, clients: 1, work: [], studio: .notObserved,
                    resources: ResourceReading(resources: resources, queues: queues), freshness: freshness)
}
/// A pools report as the owner wrote it, to be changed before it is read.
private func report(_ name: String) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture(name))) as? [String: Any])
}
/// A report with slot-5's holder identity and each waiting ticket changed: what a reading of it carries, pools and waits both.
private func edited(_ name: String, holder: (inout [String: Any]) -> Void = { _ in }, ticket: (inout [String: Any]) -> Void = { _ in }) throws -> [String: Any] {
    var object = try report(name)
    var pools = try #require(object["pools"] as? [[String: Any]])
    for index in pools.indices where pools[index]["id"] as? String == "numbered" {
        var slots = try #require(pools[index]["slots"] as? [[String: Any]])
        for slot in slots.indices where slots[slot]["id"] as? String == "slot-5" {
            guard var held = slots[slot]["holder"] as? [String: Any], var identity = held["identity"] as? [String: Any] else { continue }
            holder(&identity); held["identity"] = identity; slots[slot]["holder"] = held
        }
        pools[index]["slots"] = slots
    }
    object["pools"] = pools
    var waits = try #require(object["resource_waits"] as? [String: Any])
    var tickets = try #require(waits["tickets"] as? [[String: Any]])
    for index in tickets.indices { ticket(&tickets[index]) }
    waits["tickets"] = tickets; object["resource_waits"] = waits
    return object
}
private func reading(_ object: [String: Any]) throws -> ResourceReading {
    let report = try PoolReport.decode(try JSONSerialization.data(withJSONObject: object))
    return ResourceReading(resources: ResourceRowsContent(report, failure: nil, ageSeconds: nil),
                           queues: QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: []))
}
private func reading(_ name: String) throws -> ResourceReading { try reading(try report(name)) }
/// The ticket the admitted fixture admits: the first that waits for a numbered slot in `pools-partial.json`.
private let admittedTicket = "1796760798-0086606"
/// Changes the identity of the admitted ticket alone.
private func admittedIdentity(_ change: @escaping (inout [String: Any]) -> Void) -> (inout [String: Any]) -> Void {
    { ticket in
        guard ticket["ticket"] as? String == admittedTicket, var identity = ticket["identity"] as? [String: Any] else { return }
        change(&identity); ticket["identity"] = identity
    }
}
/// Resource waits read just now: these tickets and nothing else.
private func waiting(_ waits: [QueuesContent.Wait]) -> QueuesContent {
    var queues = QueuesContent.notObserved
    queues.resourceState = "observed"; queues.resourceReason = nil; queues.waits = waits
    return queues
}
private func ticket(_ id: String, for pool: String = "numbered", process: Int32?, start: String? = nil) -> QueuesContent.Wait {
    QueuesContent.Wait(id: id, kind: "resource", lane: "q", pool: pool, lanePosition: 1, ahead: 0, ageSeconds: 30, workload: "build", alsoNeeds: nil,
                       admission: "slot", state: "waiting", liveness: "live", reason: nil, reasonSource: "not_recorded", holders: [],
                       processID: process, processStart: start)
}
private func admitted(_ ticket: String, to place: String, in pool: String = "numbered") -> PoolMotion.Admission {
    PoolMotion.Admission(ticket: ticket, pool: pool, place: place)
}
private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("motion-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
/// What the overview replay passes the launcher, less its capture: an observed source showing the pools.
private let replay = ["--observe-snapshot", "/studio.json", "--pools-snapshot", "/pools.json", "--destination", "overview"]

/// A rendered picture read from its own bytes. Two renders of one card can sit one step apart in a few
/// pixels (B-08), so "the same picture" is a largest step of at most one.
private struct Picture {
    let bitmap: NSBitmapImageRep
    var wide: Int { bitmap.pixelsWide }
    var high: Int { bitmap.pixelsHigh }
    init(_ png: Data) throws {
        bitmap = try #require(NSBitmapImageRep(data: png))
        try #require(bitmap.bitsPerSample == 8 && bitmap.samplesPerPixel >= 3 && !bitmap.isPlanar)
    }
    private func samples(_ x: Int, _ y: Int, _ data: UnsafeMutablePointer<UInt8>) -> (red: Int, green: Int, blue: Int) {
        let offset = y * bitmap.bytesPerRow + x * bitmap.samplesPerPixel
        return (Int(data[offset]), Int(data[offset + 1]), Int(data[offset + 2]))
    }
    /// The largest step in any channel between a region of this picture and the same-sized region of another.
    func largestStep(from origin: (x: Int, y: Int), to other: Picture, from otherOrigin: (x: Int, y: Int), wide: Int, high: Int) throws -> Int {
        let mine = try #require(bitmap.bitmapData), theirs = try #require(other.bitmap.bitmapData)
        try #require(origin.x + wide <= self.wide && origin.y + high <= self.high && otherOrigin.x + wide <= other.wide && otherOrigin.y + high <= other.high)
        defer { withExtendedLifetime((bitmap, other.bitmap)) {} }
        let mineStride = bitmap.bytesPerRow, theirsStride = other.bitmap.bytesPerRow
        let mineSamples = bitmap.samplesPerPixel, theirsSamples = other.bitmap.samplesPerPixel
        var largest = 0
        for y in 0..<high {
            let first = mine + (origin.y + y) * mineStride + origin.x * mineSamples
            let second = theirs + (otherOrigin.y + y) * theirsStride + otherOrigin.x * theirsSamples
            if mineSamples == theirsSamples, memcmp(first, second, wide * mineSamples) == 0 { continue }
            for x in 0..<wide {
                let one = first + x * mineSamples, two = second + x * theirsSamples
                for part in 0..<3 { largest = max(largest, abs(Int(one[part]) - Int(two[part]))) }
            }
        }
        return largest
    }
    /// How many pixels of a region are more than one step from the pixel at its top-left corner.
    func marks(from origin: (x: Int, y: Int), wide: Int, high: Int) throws -> Int {
        let data = try #require(bitmap.bitmapData)
        defer { withExtendedLifetime(bitmap) {} }
        let ground = samples(origin.x, origin.y, data)
        let stride = bitmap.bytesPerRow, samplesPerPixel = bitmap.samplesPerPixel
        var count = 0
        for y in 0..<high {
            let row = data + (origin.y + y) * stride + origin.x * samplesPerPixel
            for x in 0..<wide {
                let here = row + x * samplesPerPixel
                if abs(Int(here[0]) - ground.red) > 1 || abs(Int(here[1]) - ground.green) > 1 || abs(Int(here[2]) - ground.blue) > 1 { count += 1 }
            }
        }
        return count
    }
    /// 0 is black and 1 is white.
    func brightness(_ x: Int, _ y: Int) throws -> Double {
        let here = samples(x, y, try #require(bitmap.bitmapData))
        return Double(here.red + here.green + here.blue) / 765
    }
}

/// What a view inside a capture finds in the environment, noted as it is drawn.
@MainActor private final class Seen {
    var points: [MotionPoint] = []
    var changes: [Changes] = []
}
private struct Probe: View {
    @Environment(\.motionPoint) private var point
    @Environment(\.poolChanges) private var changes
    let seen: Seen
    var body: some View {
        seen.points.append(point); seen.changes.append(changes)
        return Color.clear.frame(width: 40, height: 20)
    }
}

/// A service that hands out the readings it was given, one a fetch, and then has none left.
private final class Readings: ServiceEndpoint, @unchecked Sendable {
    private let lock = NSLock()
    private var left: [ServiceSnapshot]
    private let client = UUID()
    init(_ readings: [ServiceSnapshot]) { left = readings }
    private func next() throws -> ServiceSnapshot {
        try lock.withLock {
            guard !left.isEmpty else { throw ServiceError.unavailable }
            return left.removeFirst()
        }
    }
    func attach() async throws -> ServiceAttachment { ServiceAttachment(client: client, snapshot: try next()) }
    func snapshot(_ client: UUID) async throws -> ServiceSnapshot { try next() }
    func detach(_ client: UUID) async {}
    func drain(_ client: UUID) async throws -> ServiceSnapshot { throw ServiceError.unavailable }
}

@Suite(.serialized) @MainActor struct MotionTests {
    // MARK: What changed between two readings

    @Test func aSlotTakenBetweenTwoReadingsFilledAndTheSameSlotReleasedDrained() throws {
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        let taken = PoolMotion.changes(from: partial, to: full)
        #expect(taken == Changes(filled: [moved("slot-5")], drained: []))
        #expect(taken.filled("slot-5", in: "numbered") && !taken.drained("slot-5", in: "numbered") && !taken.isEmpty)
        // The same name in another pool is another place.
        #expect(!taken.filled("slot-5", in: "gate") && !taken.filled("slot-6", in: "numbered"))
        let released = PoolMotion.changes(from: full, to: partial)
        #expect(released == Changes(filled: [], drained: [moved("slot-5")]))
        #expect(released.drained("slot-5", in: "numbered") && !released.filled("slot-5", in: "numbered"))
        // The same reading twice is a pair with no change in it.
        #expect(PoolMotion.changes(from: full, to: full) == .none && PoolMotion.changes(from: partial, to: partial).isEmpty)
        #expect(Changes.none == Changes() && Changes.none.isEmpty)
    }
    @Test func aHolderReplacedInOneSlotIsADrainAndAFillOfThatSlot() {
        let before = shown([pool([claim("slot-1", process: 11), claim("slot-2", process: 12)])])
        let after = shown([pool([claim("slot-1", process: 11), claim("slot-2", process: 99)])])
        #expect(PoolMotion.changes(from: before, to: after) == Changes(filled: [moved("slot-2")], drained: [moved("slot-2")]))
        // A holder whose process either reading does not name is taken to be the same holder: no change is made up.
        let unnamed = shown([pool([claim("slot-1", process: 11), claim("slot-2", process: nil)])])
        #expect(PoolMotion.changes(from: before, to: unnamed) == .none)
        #expect(PoolMotion.changes(from: unnamed, to: after) == .none)
        // A replacement nothing confirms is still a replacement, and the same holder losing its confirmation is not one.
        let doubted = shown([pool([claim("slot-1", process: 11), claim("slot-2", process: 99, confirmed: false)])])
        #expect(PoolMotion.changes(from: before, to: doubted) == Changes(filled: [moved("slot-2")], drained: [moved("slot-2")]))
        let lapsed = shown([pool([claim("slot-1", process: 11), claim("slot-2", process: 12, confirmed: false)])])
        #expect(PoolMotion.changes(from: before, to: lapsed) == .none && PoolMotion.changes(from: lapsed, to: before) == .none)
    }
    @Test func aHolderNothingConfirmsStillOccupiesItsPlace() {
        let free = shown([pool([claim("slot-1")], slots: ["slot-1", "slot-2"], free: 1)])
        let doubted = shown([pool([claim("slot-1"), claim("slot-2", confirmed: false)])])
        #expect(PoolMotion.changes(from: free, to: doubted) == Changes(filled: [moved("slot-2")], drained: []))
        #expect(PoolMotion.changes(from: doubted, to: free) == Changes(filled: [], drained: [moved("slot-2")]))
    }
    @Test func aPoolUnreadBeforeOrAfterReportsNoChange() throws {
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        // No reading before, or none now.
        #expect(PoolMotion.changes(from: nil, to: full) == .none && PoolMotion.changes(from: partial, to: nil) == .none)
        #expect(PoolMotion.changes(from: .notObserved, to: full) == .none && PoolMotion.changes(from: partial, to: .notObserved) == .none)
        // A reading kept after a failed read is not current: nothing in it is compared, on either side.
        let kept = partial.lastKnown(reason: "stale", ageSeconds: 40)
        #expect(kept.lastKnown && kept.pools.count == partial.pools.count)
        #expect(PoolMotion.changes(from: kept, to: full) == .none && PoolMotion.changes(from: full, to: kept) == .none)
        let failed = ResourceRowsContent(try PoolReport.decode(try Data(contentsOf: fixture("pools-partial.json"))), failure: "adapterFailed", ageSeconds: 3)
        #expect(PoolMotion.changes(from: failed, to: full) == .none && PoolMotion.changes(from: full, to: failed) == .none)
        // One pool its owner could not read says nothing, while the pool beside it still does.
        let read = pool([claim("slot-1")], slots: ["slot-1", "slot-2"], free: 1), taken = pool([claim("slot-1"), claim("slot-2")])
        let gateFree = pool([], id: "gate", slots: ["g-1"], free: 1), gateHeld = pool([claim("g-1")], id: "gate")
        let unreadGate = pool([claim("g-1")], id: "gate", free: nil, state: "unknown")
        #expect(PoolMotion.changes(from: shown([read, gateFree]), to: shown([taken, gateHeld])) == Changes(filled: [moved("slot-2"), moved("g-1", in: "gate")], drained: []))
        #expect(PoolMotion.changes(from: shown([read, gateFree]), to: shown([taken, unreadGate])) == Changes(filled: [moved("slot-2")], drained: []))
        #expect(PoolMotion.changes(from: shown([read, unreadGate]), to: shown([taken, gateFree])) == Changes(filled: [moved("slot-2")], drained: []))
        // A pool only one reading has was not read by the other.
        #expect(PoolMotion.changes(from: shown([read]), to: shown([taken, gateHeld])) == Changes(filled: [moved("slot-2")], drained: []))
        #expect(PoolMotion.changes(from: shown([read, gateHeld]), to: shown([taken])) == Changes(filled: [moved("slot-2")], drained: []))
        // A place a readable pool cannot vouch for (its free count is not known) is unread, and says nothing either way.
        let uncounted = pool([claim("slot-1")], slots: ["slot-1", "slot-2"], free: nil)
        #expect(ResourceRowsContent.places(uncounted).map(\.state) == [.held, .unread])
        #expect(PoolMotion.changes(from: shown([uncounted]), to: shown([taken])) == .none)
        #expect(PoolMotion.changes(from: shown([taken]), to: shown([uncounted])) == .none)
    }
    @Test func anAllowanceNeverAppears() throws {
        // An allowance owns no place: its members are places of other pools, and a member arriving is no fill of it.
        let held = pool([claim("slot-3")])
        #expect(PoolMotion.changes(from: shown([held, allowance(members: [])]), to: shown([held, allowance(members: ["slot-3"])])) == .none)
        #expect(PoolMotion.changes(from: shown([held, allowance(members: ["slot-3"])]), to: shown([held, allowance(members: [])])) == .none)
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        let allowances = Set(full.pools.filter { $0.poolClass == "allowance" }.map(\.id))
        #expect(allowances == ["render", "gate-render"])
        for changes in [PoolMotion.changes(from: partial, to: full), PoolMotion.changes(from: full, to: partial)] {
            #expect((changes.filled + changes.drained).allSatisfy { !allowances.contains($0.pool) })
        }
    }
    @Test func aPlaceListedOnlyWhileHeldFillsWhenItAppearsAndDrainsWhenItGoes() {
        // A landing gate has a slot only while it is held: its free place is named by position and is never a change.
        let one = pool([claim("slot-gate-1", process: 1)], id: "gate", free: 1)
        let two = pool([claim("slot-gate-1", process: 1), claim("slot-gate-2", process: 2)], id: "gate")
        #expect(ResourceRowsContent.places(one).map(\.id) == ["slot-gate-1", "gate#2"])
        #expect(PoolMotion.changes(from: shown([one]), to: shown([two])) == Changes(filled: [moved("slot-gate-2", in: "gate")], drained: []))
        #expect(PoolMotion.changes(from: shown([two]), to: shown([one])) == Changes(filled: [], drained: [moved("slot-gate-2", in: "gate")]))
        // A runner replaced by another is one gate drained and another filled: two places, not one.
        let other = pool([claim("slot-gate-1", process: 1), claim("slot-gate-3", process: 3)], id: "gate")
        #expect(PoolMotion.changes(from: shown([two]), to: shown([other]))
                == Changes(filled: [moved("slot-gate-3", in: "gate")], drained: [moved("slot-gate-2", in: "gate")]))
    }
    @Test func changesAreInThePoolsOrderThenTheOwnersOrderWithAPlaceNoLongerListedLast() {
        let before = shown([pool([claim("a"), claim("b"), claim("c")], slots: ["a", "b", "c"]), pool([], id: "gate", slots: ["g-1", "g-2"], free: 2)])
        let after = shown([pool([claim("g-1"), claim("g-2")], id: "gate"), pool([claim("d"), claim("c")], slots: ["d", "c"])])
        #expect(PoolMotion.changes(from: before, to: after)
                == Changes(filled: [moved("g-1", in: "gate"), moved("g-2", in: "gate"), moved("d")], drained: [moved("a"), moved("b")]))
        // A pool a reading lists twice is compared once, as its first listing.
        let twice = shown([pool([claim("a"), claim("b"), claim("c"), claim("d")]), pool([claim("a")])])
        #expect(PoolMotion.changes(from: shown([pool([claim("a"), claim("b"), claim("c")], slots: ["a", "b", "c", "d"], free: 1)]), to: twice)
                == Changes(filled: [moved("d")], drained: []))
    }

    // MARK: The point

    @Test func aPointDefaultsToRestAndIsLabelledInDigitsOnly() {
        #expect(MotionPoint.rest == MotionPoint(progress: 1, elapsed: 0))
        #expect(EnvironmentValues().motionPoint == .rest && EnvironmentValues().poolChanges == .none)
        var environment = EnvironmentValues()
        environment.motionPoint = MotionPoint(progress: 0.25, elapsed: 3)
        environment.poolChanges = Changes(filled: [moved("slot-5")], drained: [])
        #expect(environment.motionPoint == MotionPoint(progress: 0.25, elapsed: 3) && environment.poolChanges.filled("slot-5", in: "numbered"))
        // A strip runs evenly from the start of the change to the point named, and keeps the point's elapsed time.
        #expect(PoolMotion.points(to: .rest, frames: 5).map(\.progress) == [0, 0.25, 0.5, 0.75, 1])
        #expect(PoolMotion.points(to: MotionPoint(progress: 0.5, elapsed: 2), frames: 3)
                == [MotionPoint(progress: 0, elapsed: 2), MotionPoint(progress: 0.25, elapsed: 2), MotionPoint(progress: 0.5, elapsed: 2)])
        #expect(PoolMotion.points(to: MotionPoint(progress: 0.4, elapsed: 0), frames: 1) == [MotionPoint(progress: 0.4, elapsed: 0)])
        #expect(PoolMotion.points(to: .rest, frames: 0) == [.rest])
        // Labels are whole hundredths of the way through, in digits and nothing else: no separator, sign or unit.
        #expect(PoolMotion.points(to: .rest, frames: 5).map(\.label) == ["0", "25", "50", "75", "100"])
        #expect(PoolMotion.points(to: MotionPoint(progress: 0.5, elapsed: 0), frames: 5).map(\.label) == ["0", "13", "25", "38", "50"])
        for step in 0...1000 {
            let label = MotionPoint(progress: Double(step) / 1000, elapsed: 7.5).label
            #expect(!label.isEmpty && label.allSatisfy { "0123456789".contains($0) }, Comment(rawValue: label))
        }
        // So no string is added: a label is not a catalog key in any language.
        for language in languages {
            for label in ["0", "25", "50", "75", "100"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: label, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + label))
            }
        }
    }
    @Test func eachFrameOfAStripIsDrawnAtItsOwnPointWithTheChanges() throws {
        // With nothing said, a view finds rest and no change.
        let plain = Seen()
        let alone = ImageRenderer(content: Probe(seen: plain))
        #expect(alone.nsImage != nil)
        #expect(!plain.points.isEmpty && plain.points.allSatisfy { $0 == .rest } && plain.changes.allSatisfy { $0 == .none })
        // In a strip each frame finds its own point, and every frame the same changes.
        let seen = Seen()
        let changes = Changes(filled: [moved("slot-5")], drained: [])
        let points = PoolMotion.points(to: MotionPoint(progress: 1, elapsed: 4), frames: 5)
        let strip = ImageRenderer(content: MotionStrip(points: points, changes: changes) { Probe(seen: seen) })
        strip.scale = 1
        let image = try #require(strip.nsImage)
        #expect(Int(image.size.width) == 5 * 40 && Int(image.size.height) == 20 + Int(MotionStripMetrics.labelHeight))
        var met: [MotionPoint] = []
        for point in seen.points where !met.contains(point) { met.append(point) }
        #expect(met.sorted { $0.progress < $1.progress } == points)
        #expect(!seen.changes.isEmpty && seen.changes.allSatisfy { $0 == changes })
    }

    // MARK: The launcher's options

    @Test func theMotionOptionsParse() throws {
        let capture = replay + ["--capture", "/o.png"]
        let plain = try PreviewOptions.parse(capture)
        #expect(plain.motionFrom == nil && plain.motionAt == nil && plain.motionElapsed == nil && plain.motionStrip == nil)
        #expect(plain.motionPoint == .rest)
        let all = try PreviewOptions.parse(capture + ["--motion-from", "/before/pools.json", "--motion-at", "0.5", "--motion-elapsed", "1.9", "--motion-strip", "5"])
        #expect(all.motionFrom?.path == "/before/pools.json" && all.motionAt == 0.5 && all.motionElapsed == 1.9 && all.motionStrip == 5)
        #expect(all.motionPoint == MotionPoint(progress: 0.5, elapsed: 1.9))
        #expect(all.captureFormat == .png && all.destination == .overview)
        // Each stands alone, and the ends of the range are points like any other.
        #expect(try PreviewOptions.parse(capture + ["--motion-at", "0"]).motionPoint == MotionPoint(progress: 0, elapsed: 0))
        #expect(try PreviewOptions.parse(capture + ["--motion-at", "1"]).motionPoint == .rest)
        #expect(try PreviewOptions.parse(capture + ["--motion-at", ".25"]).motionAt == 0.25)
        #expect(try PreviewOptions.parse(capture + ["--motion-elapsed", "30"]).motionPoint == MotionPoint(progress: 1, elapsed: 30))
        #expect(try PreviewOptions.parse(capture + ["--motion-strip", "1"]).motionStrip == 1)
        #expect(try PreviewOptions.parse(capture + ["--motion-strip", "12"]).motionStrip == MotionStripMetrics.mostFrames)
        // The export of the changes is a capture format, and it needs the reading before.
        let export = try PreviewOptions.parse(replay + ["--capture", "/o.json", "--capture-format", "motion-json", "--motion-from", "/before/pools.json"])
        #expect(export.captureFormat == .motionJSON && PreviewOptions.CaptureFormat(rawValue: "motion-json") == .motionJSON)
        // The service is a source with readings too, and an appearance goes beside a motion.
        let service = try PreviewOptions.parse(["--service", "live", "--capture", "/o.png", "--motion-from", "/b.json", "--motion-strip", "3", "--appearance", "dark"])
        #expect(service.service && service.motionStrip == 3 && service.appearance == .dark)
    }
    @Test func aPointOutsideTheChangeARelativePathAndAnEmptyStripAreUsageErrors() {
        let capture = replay + ["--capture", "/o.png"]
        let wrong: [[String]] = [
            ["--motion-at", "1.2"], ["--motion-at", "-0.1"], ["--motion-at", "half"], ["--motion-at", "nan"], ["--motion-at", "1e-1"],
            ["--motion-at", "0x1p-1"], ["--motion-at", ""], ["--motion-at", "."], ["--motion-at", "0,5"], ["--motion-at"],
            ["--motion-from", "before/pools.json"], ["--motion-from", "pools.json"], ["--motion-from", ""], ["--motion-from"],
            ["--motion-strip", "0"], ["--motion-strip", "13"], ["--motion-strip", "-1"], ["--motion-strip", "2.5"], ["--motion-strip", "five"],
            ["--motion-strip", ""], ["--motion-strip"],
            ["--motion-elapsed", "-1"], ["--motion-elapsed", "soon"], ["--motion-elapsed", "inf"], ["--motion-elapsed", ""], ["--motion-elapsed"],
        ]
        for arguments in wrong {
            #expect(throws: PreviewError.invalidArguments, Comment(rawValue: arguments.joined(separator: " "))) { try PreviewOptions.parse(capture + arguments) }
        }
        // A motion is drawn by a capture: with none, nothing would read it.
        for option in [["--motion-from", "/b.json"], ["--motion-at", "0.5"], ["--motion-elapsed", "1"], ["--motion-strip", "5"]] {
            #expect(throws: PreviewError.invalidArguments, Comment(rawValue: option[0])) { try PreviewOptions.parse(replay + option) }
        }
        // It is a change between readings of an observed source or the service: a fixture or a replay has none.
        for source in [["--fixture", "idle"], [], ["--pairing-replay", "/s.json"], ["--partition-fixture", "plan"],
                       ["--freshness-replay", "/j.jsonl", "--destination", "overview"]] {
            #expect(throws: PreviewError.invalidArguments, Comment(rawValue: source.first ?? "nothing")) {
                try PreviewOptions.parse(source + ["--capture", "/o.png", "--motion-at", "0.5"])
            }
        }
        #expect(throws: PreviewError.invalidArguments) {
            try PreviewOptions.parse(["--link-state", "/state.json", "--capture", "/o.png", "--motion-strip", "3"])
        }
        // The export says what changed since the reading before: without one it has nothing to say.
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(replay + ["--capture", "/o.json", "--capture-format", "motion-json"]) }
        #expect(throws: PreviewError.invalidArguments) {
            try PreviewOptions.parse(["--fixture", "idle", "--capture", "/o.json", "--capture-format", "motion-json", "--motion-from", "/b.json"])
        }
    }

    // MARK: Captures

    @Test func aCaptureWithNoMotionOptionEqualsOneAtTheEndOfTheChange() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let now = ConnectionState.connected(snapshot(try pools("pools-full.json")))
        func capture(_ name: String, _ options: [String]) throws -> Picture {
            let out = directory.appendingPathComponent(name)
            try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", out.path] + options), service: now)
            return try Picture(Data(contentsOf: out))
        }
        // A capture that names no size grows to fit the card (B-09): since S-117 the row of places stands above the columns,
        // so this replay's card was taller than 760. Since S-119 the other pools are 26-point meter rows in the host's column,
        // so it fits the default: every capture of it is the fitted height, 760.
        let content = CardContent.service(now).showing(.overview)
        let fit = NativeCapture.fitted(content)
        let plain = try capture("plain.png", [])
        #expect(plain.wide == 1100 && plain.high == fit.height && fit == .standard, Comment(rawValue: "\(fit)"))
        let from = ["--motion-from", fixture("pools-partial.json").path]
        for (name, options) in [("at-1", ["--motion-at", "1"]), ("from", from), ("from-at-1", from + ["--motion-at", "1"]), ("elapsed-0", ["--motion-elapsed", "0"])] {
            let told = try capture(name + ".png", options)
            #expect(told.wide == 1100 && told.high == plain.high, Comment(rawValue: "\(name) \(told.high)"))
            #expect(try told.largestStep(from: (0, 0), to: plain, from: (0, 0), wide: 1100, high: plain.high) <= 1, Comment(rawValue: name))
        }
        // The same holds through the renderer itself, in either appearance.
        for appearance in CaptureAppearance.allCases {
            let untold = try Picture(NativeCapture.png(content, appearance: appearance))
            let rest = try Picture(NativeCapture.png(content, appearance: appearance, point: .rest, changes: Changes(filled: [moved("slot-5")], drained: [])))
            #expect(try rest.largestStep(from: (0, 0), to: untold, from: (0, 0), wide: 1100, high: 760) <= 1, Comment(rawValue: appearance.rawValue))
        }
    }
    @Test func aStripOfFiveIsFiveFramesWideEachLabelledAndTheLastIsThePlainCapture() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let now = ConnectionState.connected(snapshot(try pools("pools-full.json")))
        let band = Int(MotionStripMetrics.labelHeight)
        func capture(_ name: String, _ options: [String]) throws -> Picture {
            let out = directory.appendingPathComponent(name)
            try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", out.path, "--motion-from", fixture("pools-partial.json").path] + options), service: now)
            return try Picture(Data(contentsOf: out))
        }
        // A capture that names no size is the card's fitted height (B-09), taller than 760 from S-117's row of places until
        // S-119 made the other pools meters, 760 again: each frame of a strip is that high.
        let content = CardContent.service(now).showing(.overview)
        let high = NativeCapture.fitted(content).height
        let plain = try capture("plain.png", ["--appearance", "dark"])
        let strip = try capture("strip.png", ["--appearance", "dark", "--motion-strip", "5"])
        #expect(plain.high == high && high == 760 && strip.wide == 5 * 1100 && strip.high == high + band, Comment(rawValue: "\(high) \(plain.high) \(strip.high)"))
        Attachment.record(Attachment(try Data(contentsOf: directory.appendingPathComponent("strip.png")), named: "motion-strip-five-dark.png"))
        // Each frame is the whole card, beneath the band that holds its label. The last is at the end of the change.
        #expect(try strip.largestStep(from: (4 * 1100, band), to: plain, from: (0, 0), wide: 1100, high: high) <= 1)
        // Every frame has a label written in its band, on the card's own dark surface, and the first is not the last.
        for frame in 0..<5 {
            #expect(try strip.marks(from: (frame * 1100, 0), wide: 200, high: band) > 20, Comment(rawValue: "frame \(frame)"))
            let corners = [try strip.brightness(frame * 1100 + 2, 2), try strip.brightness(frame * 1100 + 1097, band + high - 3)]
            #expect(corners.allSatisfy { $0 < 0.5 }, Comment(rawValue: "frame \(frame) \(corners)"))
        }
        #expect(try strip.largestStep(from: (0, 0), to: strip, from: (4 * 1100, 0), wide: 200, high: band) > 1)
        // A light strip is light, a strip of one is one frame with its band, and twelve is the most.
        let light = try capture("light.png", ["--appearance", "light", "--motion-strip", "2", "--motion-at", "0.5"])
        #expect(light.wide == 2 * 1100 && light.high == high + band, Comment(rawValue: "\(light.high)"))
        let lightCorners = [try light.brightness(2, 2), try light.brightness(1100 + 2, band + high - 3)]
        #expect(lightCorners.allSatisfy { $0 > 0.5 }, Comment(rawValue: "\(lightCorners)"))
        let single = try capture("single.png", ["--motion-strip", "1"])
        #expect(single.wide == 1100 && single.high == high + band, Comment(rawValue: "\(single.high)"))
        #expect(MotionStripMetrics.mostFrames == 12)
        // The renderer itself draws one frame a point, whatever the points are, at the size it is given: 1100 × 760 by default.
        let three = try Picture(NativeCapture.strip(content, points: PoolMotion.points(to: .rest, frames: 3)))
        #expect(three.wide == 3 * 1100 && three.high == 760 + band)
    }
    @Test func theMotionExportNamesTheSlotsThatFilledAndDrained() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        func export(_ name: String, from before: String, to current: String, _ options: [String] = []) throws -> Data {
            let out = directory.appendingPathComponent(name)
            let arguments = replay + ["--capture", out.path, "--capture-format", "motion-json", "--motion-from", fixture(before).path] + options
            try NativeCapture.write(PreviewOptions.parse(arguments), service: .connected(snapshot(try pools(current))))
            return try Data(contentsOf: out)
        }
        let taken = try export("taken.json", from: "pools-partial.json", to: "pools-full.json")
        let decoded = try JSONDecoder().decode(PoolMotion.Export.self, from: taken)
        #expect(decoded.filled == [moved("slot-5")] && decoded.drained.isEmpty)
        #expect(decoded.point == .rest && decoded.frames == [.rest])
        // As a reader with no knowledge of the app's types finds it.
        let object = try #require(JSONSerialization.jsonObject(with: taken) as? [String: Any])
        #expect(Set(object.keys) == ["filled", "drained", "admissions", "point", "frames", "symbols"])
        // Readings that carry no waits give no admissions (S-55).
        #expect(decoded.admissions.isEmpty && (object["admissions"] as? [Any])?.isEmpty == true)
        let filled = try #require(object["filled"] as? [[String: String]])
        #expect(filled == [["pool": "numbered", "place": "slot-5"]] && (object["drained"] as? [Any])?.isEmpty == true)
        // Two exports of one pair of readings are the same bytes.
        #expect(try export("again.json", from: "pools-partial.json", to: "pools-full.json") == taken)
        let released = try JSONDecoder().decode(PoolMotion.Export.self, from: try export("released.json", from: "pools-full.json", to: "pools-partial.json"))
        #expect(released.drained == [moved("slot-5")] && released.filled.isEmpty)
        let same = try JSONDecoder().decode(PoolMotion.Export.self, from: try export("same.json", from: "pools-full.json", to: "pools-full.json"))
        #expect(same.filled.isEmpty && same.drained.isEmpty)
        // It names the point it was asked for, and the point of each frame a strip of it would hold.
        let strip = try JSONDecoder().decode(PoolMotion.Export.self, from: try export("strip.json", from: "pools-partial.json", to: "pools-full.json",
                                                                                      ["--motion-strip", "5", "--motion-at", "0.5", "--motion-elapsed", "2"]))
        #expect(strip.point == MotionPoint(progress: 0.5, elapsed: 2) && strip.frames.map(\.label) == ["0", "13", "25", "38", "50"])
        #expect(strip.frames.allSatisfy { $0.elapsed == 2 } && strip.filled == [moved("slot-5")])
        // A source that shows no pools has nothing to compare: the export says nothing changed.
        let out = directory.appendingPathComponent("none.json")
        try NativeCapture.write(PreviewOptions.parse(["--service", "live", "--capture", out.path, "--capture-format", "motion-json",
                                                      "--motion-from", fixture("pools-partial.json").path]), service: .setup(.missingFromApp))
        #expect(try JSONDecoder().decode(PoolMotion.Export.self, from: Data(contentsOf: out)).filled.isEmpty)
        // The other exports are what they were, with or without a reading before.
        let whole = directory.appendingPathComponent("pools.json"), wholeFrom = directory.appendingPathComponent("pools-from.json")
        let full = try pools("pools-full.json")
        let now = ConnectionState.connected(snapshot(full))
        try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", whole.path, "--capture-format", "inspector-json"]), service: now)
        try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", wholeFrom.path, "--capture-format", "inspector-json",
                                                               "--motion-from", fixture("pools-partial.json").path]), service: now)
        let written = try Data(contentsOf: whole), expected = try full.json()
        #expect(try Data(contentsOf: wholeFrom) == written)
        #expect(written == expected)
    }
    @Test func aReadingBeforeThatCannotBeReadFailsTheCaptureAndWritesNothing() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let now = ConnectionState.connected(snapshot(try pools("pools-full.json")))
        let garbage = directory.appendingPathComponent("garbage.json"), other = directory.appendingPathComponent("other.json")
        try Data("not a report".utf8).write(to: garbage)
        // A report of another kind is not a pools report, however well formed.
        var report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture("pools-full.json"))) as? [String: Any])
        report["kind"] = "queue_owner_observation"
        try JSONSerialization.data(withJSONObject: report).write(to: other)
        for (name, file) in [("missing", directory.appendingPathComponent("no-such.json")), ("garbage", garbage), ("other", other)] {
            #expect(throws: PreviewError.motionReadingUnreadable, Comment(rawValue: name)) { try PoolMotion.reading(file) }
            for format in ["png", "motion-json", "inspector-json"] {
                let out = directory.appendingPathComponent(name + "-" + format)
                let options = try PreviewOptions.parse(replay + ["--capture", out.path, "--capture-format", format, "--motion-from", file.path])
                #expect(throws: PreviewError.motionReadingUnreadable, Comment(rawValue: name + " " + format)) { try NativeCapture.write(options, service: now) }
                #expect(!FileManager.default.fileExists(atPath: out.path), Comment(rawValue: name + " " + format))
            }
        }
        let partial = try pools("pools-partial.json")
        #expect(try PoolMotion.reading(fixture("pools-partial.json")) == partial)
    }

    // MARK: Admissions (S-55)

    @Test func theTicketWhoseProcessNowHoldsSlot5IsAdmittedToIt() throws {
        let partial = try reading("pools-partial.json"), now = try reading("pools-admitted.json")
        let changes = PoolMotion.changes(from: partial, to: now)
        #expect(changes == Changes(filled: [moved("slot-5")], drained: [], admissions: [admitted(admittedTicket, to: "slot-5")]))
        // The fixture: the first ticket waiting for a numbered slot waits no more, and slot-5 is held by its process.
        let waited = try #require(partial.queues.waits.first { $0.pool == "numbered" })
        #expect(waited.id == admittedTicket && waited.processID == 86606 && waited.processStart == "Tue Dec  8 20:13:47 2026")
        #expect(!now.queues.waits.contains { $0.id == admittedTicket } && now.queues.waits.count == partial.queues.waits.count - 1)
        let holder = try #require(now.resources.pools.first { $0.id == "numbered" }?.claims.first { $0.id == "slot-5" })
        #expect(holder.processID == 86606 && holder.processStart == waited.processStart)
        // The pools alone name the fill and no admission, and so does a fill by a process no ticket had.
        #expect(PoolMotion.changes(from: partial.resources, to: now.resources) == Changes(filled: [moved("slot-5")], drained: []))
        #expect(PoolMotion.changes(from: partial, to: try reading("pools-full.json")) == Changes(filled: [moved("slot-5")], drained: []))
        // A slot given back admits nobody, and neither does a reading compared with itself or with nothing.
        #expect(PoolMotion.changes(from: now, to: partial) == Changes(filled: [], drained: [moved("slot-5")]))
        #expect(PoolMotion.changes(from: now, to: now) == .none && PoolMotion.changes(from: nil, to: now) == .none)
        #expect(PoolMotion.changes(from: partial, to: nil) == .none)
    }
    @Test func theSameProcessIDWithAnotherStartOrAMissingIDIsNoAdmission() throws {
        let partial = try reading("pools-partial.json"), now = try reading("pools-admitted.json")
        func admissions(from before: ResourceReading, to after: ResourceReading, _ name: String) -> [PoolMotion.Admission] {
            let changes = PoolMotion.changes(from: before, to: after)
            // Whatever the identities say, slot-5 still filled.
            #expect(changes.filled == [moved("slot-5")] && changes.drained.isEmpty, Comment(rawValue: name))
            return changes.admissions
        }
        let otherStart: (inout [String: Any]) -> Void = { $0["process_start"] = "Wed Dec  9 07:00:00 2026" }
        let noStart: (inout [String: Any]) -> Void = { $0["process_start"] = NSNull() }
        let noPID: (inout [String: Any]) -> Void = { $0["pid"] = NSNull() }
        let cases: [(String, ResourceReading, ResourceReading)] = [
            // A reused process ID: the holder's process started at another time than the ticket's.
            ("holder restarted", partial, try reading(edited("pools-admitted.json", holder: otherStart))),
            ("ticket restarted", try reading(edited("pools-partial.json", ticket: admittedIdentity(otherStart))), now),
            // An ID missing on either side, as a null, or with the identity gone.
            ("holder without pid", partial, try reading(edited("pools-admitted.json", holder: noPID))),
            ("ticket without pid", try reading(edited("pools-partial.json", ticket: admittedIdentity(noPID))), now),
            ("ticket without identity", try reading(edited("pools-partial.json", ticket: { $0["identity"] = nil })), now),
            ("ticket with null identity", try reading(edited("pools-partial.json", ticket: { $0["identity"] = NSNull() })), now),
        ]
        // Where either record gives no start there is nothing to tell a reused process ID from the same process (S-132, D-26):
        // no journey is drawn, only the fill.
        let startless: [(String, ResourceReading, ResourceReading)] = [
            ("holder without start", partial, try reading(edited("pools-admitted.json", holder: noStart))),
            ("ticket without start", try reading(edited("pools-partial.json", ticket: admittedIdentity(noStart))), now),
            ("neither with a start", try reading(edited("pools-partial.json", ticket: admittedIdentity(noStart))),
             try reading(edited("pools-admitted.json", holder: noStart))),
        ]
        for (name, before, after) in cases + startless {
            #expect(admissions(from: before, to: after, name).isEmpty, Comment(rawValue: name))
        }
        #expect(admissions(from: partial, to: now, "both starts") == [admitted(admittedTicket, to: "slot-5")])
    }
    @Test func twoAdmissionsInOneReadingPairEachTicketWithItsOwnSlot() {
        let before = ResourceReading(resources: shown([pool([claim("slot-1", process: 11, start: "p11")], slots: ["slot-1", "slot-2", "slot-3"], free: 2)]),
                                     queues: waiting([ticket("t-a", process: 21, start: "p21"), ticket("t-b", process: 22, start: "b"), ticket("t-c", process: 23, start: "p23")]))
        let after = ResourceReading(resources: shown([pool([claim("slot-1", process: 11, start: "p11"), claim("slot-2", process: 22, start: "b"), claim("slot-3", process: 21, start: "p21")])]),
                                    queues: waiting([ticket("t-c", process: 23, start: "p23")]))
        #expect(PoolMotion.changes(from: before, to: after)
                == Changes(filled: [moved("slot-2"), moved("slot-3")], drained: [], admissions: [admitted("t-b", to: "slot-2"), admitted("t-a", to: "slot-3")]))
        // A holder replaced by a waiting ticket's process is a drain, a fill and an admission of that one place.
        let replaced = ResourceReading(resources: shown([pool([claim("slot-1", process: 21, start: "p21")])]), queues: waiting([]))
        let held = ResourceReading(resources: shown([pool([claim("slot-1", process: 11, start: "p11")])]), queues: waiting([ticket("t-a", process: 21, start: "p21")]))
        #expect(PoolMotion.changes(from: held, to: replaced)
                == Changes(filled: [moved("slot-1")], drained: [moved("slot-1")], admissions: [admitted("t-a", to: "slot-1")]))
        // A ticket or a place appears in at most one: where the readings cannot tell which pairs with which, none does.
        let twins = ResourceReading(resources: before.resources, queues: waiting([ticket("t-a", process: 21, start: "p21"), ticket("t-b", process: 21, start: "p21")]))
        let one = ResourceReading(resources: shown([pool([claim("slot-1", process: 11, start: "p11"), claim("slot-2", process: 21, start: "p21")], slots: ["slot-1", "slot-2", "slot-3"], free: 1)]),
                                  queues: waiting([]))
        #expect(PoolMotion.changes(from: twins, to: one) == Changes(filled: [moved("slot-2")], drained: []))
        let both = ResourceReading(resources: shown([pool([claim("slot-1", process: 11, start: "p11"), claim("slot-2", process: 21, start: "p21"), claim("slot-3", process: 21, start: "p21")])]),
                                   queues: waiting([]))
        #expect(PoolMotion.changes(from: ResourceReading(resources: before.resources, queues: waiting([ticket("t-a", process: 21, start: "p21")])), to: both)
                == Changes(filled: [moved("slot-2"), moved("slot-3")], drained: []))
    }
    @Test func aVanishedTicketWithNoMatchingHolderAndAGateTicketPairWithNothing() throws {
        let free = shown([pool([claim("slot-1", process: 11, start: "p11")], slots: ["slot-1", "slot-2"], free: 1)])
        let taken = shown([pool([claim("slot-1", process: 11, start: "p11"), claim("slot-2", process: 99, start: "p99")])])
        // The ticket went and the slot filled, but with a process the ticket never named: a plain fill and a vanished ticket.
        #expect(PoolMotion.changes(from: ResourceReading(resources: free, queues: waiting([ticket("t-a", process: 21, start: "p21")])),
                                   to: ResourceReading(resources: taken, queues: waiting([]))) == Changes(filled: [moved("slot-2")], drained: []))
        // A ticket that went with no slot filled is no change at all.
        #expect(PoolMotion.changes(from: ResourceReading(resources: free, queues: waiting([ticket("t-a", process: 21, start: "p21")])),
                                   to: ResourceReading(resources: free, queues: waiting([]))) == .none)
        // A ticket still waiting is not admitted, whatever holds the slot.
        let byTicket = shown([pool([claim("slot-1", process: 11, start: "p11"), claim("slot-2", process: 21, start: "p21")])])
        #expect(PoolMotion.changes(from: ResourceReading(resources: free, queues: waiting([ticket("t-a", process: 21, start: "p21")])),
                                   to: ResourceReading(resources: byTicket, queues: waiting([ticket("t-a", process: 21, start: "p21")]))).admissions.isEmpty)
        // A gate ticket never pairs with a numbered slot, even one its own process holds; it does pair with a gate.
        let gateFree = pool([], id: "gate", slots: ["g-1"], free: 1), gateHeld = pool([claim("g-1", process: 21, start: "p21")], id: "gate")
        let gateWait = waiting([ticket("t-g", for: "gate", process: 21, start: "p21")])
        #expect(PoolMotion.changes(from: ResourceReading(resources: shown([free.pools[0], gateFree]), queues: gateWait),
                                   to: ResourceReading(resources: shown([byTicket.pools[0], gateFree]), queues: waiting([])))
                == Changes(filled: [moved("slot-2")], drained: []))
        #expect(PoolMotion.changes(from: ResourceReading(resources: shown([free.pools[0], gateFree]), queues: gateWait),
                                   to: ResourceReading(resources: shown([free.pools[0], gateHeld]), queues: waiting([]))).admissions
                == [admitted("t-g", to: "g-1", in: "gate")])
        // Waits either reading could not read now say nothing of who was admitted: not read, or kept after a failed read.
        let partial = try reading("pools-partial.json"), now = try reading("pools-admitted.json")
        let kept = partial.queues.resourcesLastKnown(reason: "stale", ageSeconds: 40)
        for (name, before, after) in [("unread before", ResourceReading(resources: partial.resources, queues: .notObserved), now),
                                      ("unread now", partial, ResourceReading(resources: now.resources, queues: .notObserved)),
                                      ("kept before", ResourceReading(resources: partial.resources, queues: kept), now),
                                      ("kept now", partial, ResourceReading(resources: now.resources, queues: now.queues.resourcesLastKnown(reason: "stale", ageSeconds: 40)))] {
            #expect(PoolMotion.changes(from: before, to: after) == Changes(filled: [moved("slot-5")], drained: []), Comment(rawValue: name))
        }
        // Pools unread on either side compare nothing, so admit nothing.
        #expect(PoolMotion.changes(from: ResourceReading(resources: .notObserved, queues: partial.queues), to: now) == .none)
        #expect(PoolMotion.changes(from: partial, to: ResourceReading(resources: partial.resources.lastKnown(reason: "stale", ageSeconds: 40), queues: now.queues)) == .none)
    }
    @Test func aReportWithNoTicketIdentityDecodesAndGivesTheContentItGaveBefore() throws {
        let whole = try reading("pools-partial.json")
        #expect(whole.queues.waits.allSatisfy { $0.processID != nil && $0.processStart != nil })
        // Without the field, the waits are what they were before this slice read it: the same, less the process.
        var before = whole.queues
        before.waits = whole.queues.waits.map { wait in var wait = wait; wait.processID = nil; wait.processStart = nil; return wait }
        let unreadable: [(String, (inout [String: Any]) -> Void)] = [
            ("absent", { $0["identity"] = nil }), ("null", { $0["identity"] = NSNull() }), ("text", { $0["identity"] = "86606" }),
            ("a list", { $0["identity"] = [86606] }), ("pid as text", { $0["identity"] = ["pid": "86606", "process_start": "Tue Dec  8 20:13:47 2026"] }),
        ]
        for (name, change) in unreadable {
            let read = try reading(edited("pools-partial.json", ticket: change))
            #expect(read.queues == before && read.resources == whole.resources, Comment(rawValue: name))
        }
        // A start that is not text is no start, and the ID beside it still stands; the same holds for a holder's.
        let numberStart = try reading(edited("pools-partial.json", ticket: { ticket in
            guard var identity = ticket["identity"] as? [String: Any] else { return }
            identity["process_start"] = 12; ticket["identity"] = identity
        }))
        #expect(numberStart.queues.waits.map(\.processID) == whole.queues.waits.map(\.processID))
        #expect(numberStart.queues.waits.allSatisfy { $0.processStart == nil })
        let holderNumber = try reading(edited("pools-admitted.json", holder: { $0["process_start"] = 12 }))
        let slot5 = try #require(holderNumber.resources.pools.first { $0.id == "numbered" }?.claims.first { $0.id == "slot-5" })
        #expect(slot5.processID == 86606 && slot5.processStart == nil)
        // The queues export carries the process beside each ticket and reads back as itself.
        #expect(try JSONDecoder().decode(QueuesContent.self, from: whole.queues.json()) == whole.queues)
        #expect(try JSONDecoder().decode(QueuesContent.self, from: before.json()) == before)
    }
    @Test func theMotionExportNamesTheTicketAndSlot5AsAnAdmission() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let now = try reading("pools-admitted.json")
        func export(_ name: String, queues: QueuesContent) throws -> Data {
            let out = directory.appendingPathComponent(name)
            try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", out.path, "--capture-format", "motion-json",
                                                                   "--motion-from", fixture("pools-partial.json").path]),
                                    service: .connected(snapshot(now.resources, queues: queues)))
            return try Data(contentsOf: out)
        }
        let data = try export("admitted.json", queues: now.queues)
        let decoded = try JSONDecoder().decode(PoolMotion.Export.self, from: data)
        #expect(decoded.filled == [moved("slot-5")] && decoded.drained.isEmpty && decoded.admissions == [admitted(admittedTicket, to: "slot-5")])
        // As a reader with no knowledge of the app's types finds it.
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["filled", "drained", "admissions", "point", "frames", "symbols"])
        #expect(object["admissions"] as? [[String: String]] == [["ticket": admittedTicket, "pool": "numbered", "place": "slot-5"]])
        #expect(try export("again.json", queues: now.queues) == data)
        // A service that does not read the waits now has no ticket to name: the fill is plain.
        let unread = try JSONDecoder().decode(PoolMotion.Export.self, from: try export("unread.json", queues: .notObserved))
        #expect(unread.filled == [moved("slot-5")] && unread.admissions.isEmpty)
        // No string is added: what an admission says is the owner's own names, and none of them, nor its fields, is a catalog key.
        for language in languages {
            for word in ["admissions", "ticket", "pool", "place", admittedTicket, "slot-5"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: word, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + word))
            }
        }
    }

    // MARK: Observed changes on the board (S-132)

    @Test func oneAdmittedTicketTravelsFromItsEntryToItsMatchingSlotAndNothingElseMoves() throws {
        let partial = try reading("pools-partial.json"), now = try reading("pools-admitted.json")
        let changes = PoolMotion.changes(from: partial, to: now)
        let pool = try #require(now.resources.headlinePool), earlier = try #require(partial.resources.headlinePool)
        let journey = try #require(BoardJourney.make(changes, pool: pool))
        // One traveller: the ticket whose process and start now hold slot-5, from its entry on the line before.
        #expect(journey.travellers.map(\.entry.id) == [admittedTicket] && journey.travellers.map(\.place) == ["slot-5"])
        #expect(journey.hidden == [admittedTicket])
        // Until it arrives the line is the reading before's, every other entry where it stood; at the end it is the line now.
        let before = WaitingLine.line(partial.queues, numbered: earlier), after = WaitingLine.line(now.queues, numbered: pool)
        #expect(journey.before == before && before.entries.count == after.entries.count + 1)
        for progress in [0.0, 0.5, 0.99] {
            let drawn = journey.line(after, progress: progress)
            #expect(drawn.line == before && drawn.hidden == [admittedTicket], Comment(rawValue: "\(progress)"))
        }
        let end = journey.line(after, progress: 1)
        #expect(end.line == after && end.hidden.isEmpty)
        // It leaves from its entry's words and arrives at the slot's padding, along the fill's spring, whole until the words come in.
        let start = CGRect(x: 100, y: 300, width: 80, height: 20), place = CGRect(x: 400, y: 100, width: 156, height: 115)
        #expect(BoardJourney.origin(from: start, to: place, progress: 0) == CGPoint(x: 100, y: 310))
        #expect(BoardJourney.origin(from: start, to: place, progress: 1) == CGPoint(x: 400 + PlaceRow.padding.leading, y: place.midY))
        #expect(BoardJourney.opacity(0) == 1 && BoardJourney.opacity(1) == 0)
        // The place it fills is the only one that moves, and its first frame is the free place the reading before drew.
        #expect(changes.filled == [moved("slot-5")] && changes.drained.isEmpty)
        let was = try #require(changes.before("slot-5", in: "numbered"))
        #expect(was.place.state == .free && was.pool == earlier && changes.before("slot-1", in: "gate") == nil)
        // The count rolls from 5 to 6 and "At capacity" comes in with it, never beside a count that is not.
        #expect(ResourceRows.previousOccupied(now.resources, changes: changes) == 5 && ResourceRows.atCapacity(now.resources))
        #expect(ResourceRows.wasAtCapacity(now.resources, changes: changes) == false)
        #expect(ResourceRows.wasAtCapacity(partial.resources, changes: PoolMotion.changes(from: now, to: partial)) == true)
        #expect(ResourceRows.wasAtCapacity(now.resources, changes: .none) == nil)
        #expect(CapacityWord.opacity(now: true, before: false, progress: 0) == 0 && CapacityWord.opacity(now: true, before: false, progress: 1) == 1)
        #expect(CapacityWord.opacity(now: false, before: true, progress: 0) == 1 && CapacityWord.opacity(now: false, before: true, progress: 1) == 0)
        #expect(CapacityWord.opacity(now: true, before: nil, progress: 0) == 1 && CapacityWord.opacity(now: false, before: nil, progress: 0.5) == 0)
        #expect(CapacityWord.opacity(now: true, before: true, progress: 0) == 1)
    }
    @Test func aReusedProcessAnAbsentStartAReleaseOrALostFeedDrawsNoJourney() throws {
        let partial = try reading("pools-partial.json"), now = try reading("pools-admitted.json")
        let pool = try #require(now.resources.headlinePool)
        let otherStart: (inout [String: Any]) -> Void = { $0["process_start"] = "Wed Dec  9 07:00:00 2026" }
        let noStart: (inout [String: Any]) -> Void = { $0["process_start"] = NSNull() }
        let kept = now.queues.resourcesLastKnown(reason: "stale", ageSeconds: 40)
        let cases: [(String, ResourceReading, ResourceReading)] = [
            ("reused process ID", partial, try reading(edited("pools-admitted.json", holder: otherStart))),
            ("holder without start", partial, try reading(edited("pools-admitted.json", holder: noStart))),
            ("ticket without start", try reading(edited("pools-partial.json", ticket: admittedIdentity(noStart))), now),
            ("release", now, partial),
            ("waits lost now", partial, ResourceReading(resources: now.resources, queues: .notObserved)),
            ("waits kept now", partial, ResourceReading(resources: now.resources, queues: kept)),
            ("pools lost now", partial, ResourceReading(resources: now.resources.lastKnown(reason: "stale", ageSeconds: 40), queues: now.queues)),
        ]
        for (name, before, after) in cases {
            let changes = PoolMotion.changes(from: before, to: after)
            #expect(changes.admissions.isEmpty && BoardJourney.make(changes, pool: after.resources.headlinePool ?? pool) == nil, Comment(rawValue: name))
        }
        // The pools alone, as a viewer reads them, name no tickets: the slot fills with no journey, and nothing is joined by position.
        let pools = PoolMotion.changes(from: partial.resources, to: now.resources)
        #expect(pools.filled == [moved("slot-5")] && pools.waitedBefore == nil && BoardJourney.make(pools, pool: pool) == nil)
        // An admission to a place this pool does not draw, or to another pool, is no journey on its board.
        var elsewhere = PoolMotion.changes(from: partial, to: now)
        elsewhere.admissions = [admitted(admittedTicket, to: "slot-9")]
        #expect(BoardJourney.make(elsewhere, pool: pool) == nil && BoardJourney.make(PoolMotion.changes(from: partial, to: now), pool: nil) == nil)
        elsewhere.admissions = [admitted(admittedTicket, to: "slot-5", in: "gate")]
        #expect(BoardJourney.make(elsewhere, pool: pool) == nil)
    }
    @Test func theAdmittedReplayKeepsItsLabelsInEveryFrameAndItsLastFrameIsThePlainCapture() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let now = try reading("pools-admitted.json")
        let service = ConnectionState.connected(snapshot(now.resources, queues: now.queues))
        let band = Int(MotionStripMetrics.labelHeight)
        func capture(_ name: String, _ options: [String]) throws -> Picture {
            let out = directory.appendingPathComponent(name)
            try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", out.path] + options), service: service)
            return try Picture(Data(contentsOf: out))
        }
        let from = ["--motion-from", fixture("pools-partial.json").path]
        for appearance in ["dark", "light"] {
            let plain = try capture("plain-\(appearance).png", ["--appearance", appearance])
            let strip = try capture("strip-\(appearance).png", ["--appearance", appearance, "--motion-strip", "3"] + from)
            Attachment.record(Attachment(try Data(contentsOf: directory.appendingPathComponent("strip-\(appearance).png")), named: "admitted-strip-three-\(appearance).png"))
            #expect(plain.wide == 1100 && strip.wide == 3 * 1100 && strip.high == plain.high + band, Comment(rawValue: "\(plain.high) \(strip.high)"))
            // The last frame is the plain capture: the journey and the line before draw nothing at the end.
            #expect(try strip.largestStep(from: (2 * 1100, band), to: plain, from: (0, 0), wide: 1100, high: plain.high) <= 1, Comment(rawValue: appearance))
            // The first and middle frames are not: the slot is filling and the ticket is on its way.
            for frame in [0, 1] {
                #expect(try strip.largestStep(from: (frame * 1100, band), to: plain, from: (0, 0), wide: 1100, high: plain.high) > 1,
                        Comment(rawValue: "\(appearance) frame \(frame)"))
            }
            // Each frame carries its label.
            for frame in 0..<3 { #expect(try strip.marks(from: (frame * 1100, 0), wide: 200, high: band) > 20, Comment(rawValue: "\(appearance) \(frame)")) }
            // The first frame is the reading before: its count, its free slot-5 and its line with the ticket where it waited. Measured
            // from the attachment, only the Studio's machine rail, which shows the reading now and does not travel, differs, below row 340.
            let earlier = ConnectionState.connected(snapshot(try reading("pools-partial.json").resources, queues: try reading("pools-partial.json").queues))
            let out = directory.appendingPathComponent("before-\(appearance).png")
            try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", out.path, "--appearance", appearance]), service: earlier)
            let before = try Picture(Data(contentsOf: out))
            let firstApart = try strip.largestStep(from: (0, band), to: before, from: (0, 0), wide: 1100, high: 340)
            #expect(before.high == plain.high && firstApart <= 1, Comment(rawValue: "\(appearance) \(firstApart)"))
        }
    }

    // MARK: Elapsed time

    @Test func elapsedTimeIsAddedToEverySourcesAge() throws {
        let epoch = UUID()
        func age(_ source: String, _ state: String, _ seconds: Int?, reason: String? = nil) -> SourceAge {
            SourceAge(source: source, state: state, reason: reason, ageSeconds: seconds, generation: epoch, sequence: 7)
        }
        let ages = [age(SourceAge.studio, SourceAge.current, 0), age(SourceAge.pools, SourceAge.current, 3),
                    age(SourceAge.queues, SourceAge.unknown, nil, reason: "notObserved"), age(SourceAge.devices, SourceAge.unknown, 5, reason: "adapterFailed")]
        let read = ConnectionState.connected(snapshot(try pools("pools-full.json"), epoch: epoch, freshness: ages))
        func aged(_ seconds: Double) throws -> [SourceAge] {
            guard case .connected(let later) = PoolMotion.elapsed(read, seconds: seconds) else { Issue.record("not connected"); return [] }
            // Nothing but the ages is touched.
            guard case .connected(var first) = read else { return [] }
            first.freshness = later.freshness
            #expect(first == later)
            return try #require(later.freshness)
        }
        #expect(PoolMotion.elapsed(read, seconds: 0) == read)
        // Ten seconds on, each source that has an age is ten seconds older; one with none to add to stays as it was.
        #expect(try aged(10) == [age(SourceAge.studio, SourceAge.current, 10), age(SourceAge.pools, SourceAge.current, 13),
                                 age(SourceAge.queues, SourceAge.unknown, nil, reason: "notObserved"), age(SourceAge.devices, SourceAge.unknown, 15, reason: "adapterFailed")])
        // Part of a second is not a second yet.
        #expect(try aged(1.9).map(\.ageSeconds) == [1, 4, nil, 6])
        // The freshness contract judges the new age: stale at 30 seconds and unavailable at 60, each source by its own.
        #expect(try aged(27) == [age(SourceAge.studio, SourceAge.current, 27), age(SourceAge.pools, SourceAge.stale, 30, reason: SourceAge.stale),
                                 age(SourceAge.queues, SourceAge.unknown, nil, reason: "notObserved"), age(SourceAge.devices, SourceAge.stale, 32, reason: "adapterFailed")])
        #expect(try aged(60).map(\.state) == [SourceAge.unavailable, SourceAge.unavailable, SourceAge.unknown, SourceAge.unavailable])
        #expect(try aged(60).map(\.ageSeconds) == [60, 63, nil, 65])
        // A length of time no clock could count is still only a long time.
        #expect(try aged(1e30).map(\.state) == [SourceAge.unavailable, SourceAge.unavailable, SourceAge.unknown, SourceAge.unavailable])
        // A service that says no ages has none to add to, and a state that is no reading is left alone.
        let ageless = ConnectionState.connected(snapshot(try pools("pools-full.json"), epoch: epoch))
        #expect(PoolMotion.elapsed(ageless, seconds: 45) == ageless)
        #expect(PoolMotion.elapsed(.setup(.unreachable), seconds: 45) == .setup(.unreachable) && PoolMotion.elapsed(.connecting, seconds: 45) == .connecting)
        // A source's name this app has no word for is kept as it was.
        let foreign = ConnectionState.connected(snapshot(try pools("pools-full.json"), epoch: epoch, freshness: [age("weather", SourceAge.current, 2)]))
        #expect(PoolMotion.elapsed(foreign, seconds: 45) == foreign)
    }
    @Test func aCaptureDrawnLaterShowsItsSourcesAsThatMuchOlder() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let epoch = UUID()
        let ages = [SourceAge(source: SourceAge.pools, state: SourceAge.current, reason: nil, ageSeconds: 0, generation: epoch, sequence: 1)]
        let now = ConnectionState.connected(snapshot(try pools("pools-full.json"), epoch: epoch, freshness: ages))
        func export(_ name: String, _ options: [String]) throws -> [String: Any] {
            let out = directory.appendingPathComponent(name)
            try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", out.path] + options), service: now)
            return try #require(JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any])
        }
        // Read just now the pools are current; twenty-nine seconds later they still are; at thirty they are an earlier read, kept.
        for elapsed in ["0", "29"] {
            let current = try export("current-\(elapsed).json", ["--capture-format", "inspector-json", "--motion-elapsed", elapsed])
            #expect(current["state"] as? String == "observed" && current["lastKnown"] as? Bool == false, Comment(rawValue: elapsed))
        }
        let stale = try export("stale.json", ["--capture-format", "inspector-json", "--motion-elapsed", "30"])
        #expect(stale["state"] as? String == "unknown" && stale["lastKnown"] as? Bool == true && stale["ageSeconds"] as? Int == 30)
        // A reading that has gone stale is compared with nothing: the slot that filled is not said to have.
        let from = ["--capture-format", "motion-json", "--motion-from", fixture("pools-partial.json").path]
        let fresh = try export("fresh.json", from)
        #expect((fresh["filled"] as? [Any])?.count == 1)
        let late = try export("late.json", from + ["--motion-elapsed", "30"])
        #expect((late["filled"] as? [Any])?.isEmpty == true && (late["drained"] as? [Any])?.isEmpty == true)
        #expect((late["point"] as? [String: Any])?["elapsed"] as? Double == 30)
        // The picture is the stale one too: it is not the picture of the reading as it was read.
        let asRead = directory.appendingPathComponent("as-read.png"), later = directory.appendingPathComponent("later.png")
        try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", asRead.path]), service: now)
        try NativeCapture.write(PreviewOptions.parse(replay + ["--capture", later.path, "--motion-elapsed", "30"]), service: now)
        let first = try Picture(Data(contentsOf: asRead)), second = try Picture(Data(contentsOf: later))
        #expect(try second.largestStep(from: (0, 0), to: first, from: (0, 0), wide: 1100, high: 760) > 1)
    }

    // MARK: The window's pair

    @Test func theModelKeepsTheReadingBeforeBesideTheCurrentOne() async throws {
        let epoch = UUID()
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        let model = ServiceModel(connection: ServiceConnection(endpoint: Readings([
            snapshot(partial, epoch: epoch, revision: 1), snapshot(full, epoch: epoch, revision: 2), snapshot(full, epoch: epoch, revision: 3),
            snapshot(partial, epoch: epoch, revision: 4),
        ])))
        // Before anything is read there is no pair, and the first reading has nothing before it.
        #expect(model.before == nil && model.changes == .none)
        await model.refresh()
        #expect(model.before == .connecting && model.content.resources == partial && model.changes == .none)
        // The next reading has the first before it: slot-5 filled.
        await model.refresh()
        #expect(model.content.resources == full && model.changes == Changes(filled: [moved("slot-5")], drained: []))
        guard case .connected(let earlier)? = model.before else { Issue.record("no reading before"); return }
        #expect(earlier.resources?.resources == partial)
        // The same reading delivered again is a pair with no change in it: a fill is not shown twice.
        await model.refresh()
        #expect(model.content.resources == full && model.changes == .none)
        await model.refresh()
        #expect(model.changes == Changes(filled: [], drained: [moved("slot-5")]))
        // A reading that could not be had is no reading: nothing is said to have changed into it or out of it.
        await model.refresh()
        #expect(model.state == .setup(.unreachable) && model.changes == .none)
        // The window is given the pair's changes; the picture it draws is the card's.
        let renderer = ImageRenderer(content: ServiceStudioView(model: model, requested: .overview))
        renderer.scale = 1
        #expect(try NativeCapture.encode(renderer.nsImage).count > 10_000)
    }
    // MARK: Views crossfade (S-61)
    /// A reading of the full pools and the mixed merge queues, as the service gives them together.
    private func viewsReading(_ pools: String = "pools-full.json") throws -> ConnectionState {
        let report = try PoolReport.decode(try Data(contentsOf: fixture(pools)))
        let runner = RunnerObservation.read(fixture("lockkeeper/mixed.json"))
        let queues = QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: [runner])
        return .connected(snapshot(ResourceRowsContent(report, failure: nil, ageSeconds: nil), queues: queues))
    }
    private static let compact = CaptureSize("760x900")!
    /// The rows under the header, where the two views are drawn: the header is the same throughout (S-116).
    private static let belowHeader = Int(BoardHeader.contentTop) + 4
    /// The card drawn as far through a change of view as `progress`, or plainly with no change.
    private func fadeFrame(_ read: ConnectionState, to destination: Destination, from: Destination? = nil, at progress: Double = 1,
                           size: CaptureSize = compact) throws -> Data {
        try NativeCapture.png(CardContent.service(read).showing(destination), appearance: .dark,
                              point: MotionPoint(progress: progress, elapsed: 0), size: size, from: from)
    }
    /// Pixels under the slim line that one picture draws and another leaves as the bare surface, each with its colour.
    private func unique(_ one: Capture, against other: Capture, surface: Palette.Value) throws -> [(x: Int, y: Int, colour: Palette.Value)] {
        var found: [(x: Int, y: Int, colour: Palette.Value)] = []
        let firstPixel = try one.sRGBReader(), secondPixel = try other.sRGBReader()
        for y in stride(from: Self.belowHeader, to: one.height, by: 2) {
            for x in stride(from: 0, to: one.width, by: 2) {
                let mine = try firstPixel(x, y)
                guard Capture.steps(mine, surface) > 80, Capture.steps(try secondPixel(x, y), surface) <= 1 else { continue }
                found.append((x, y, mine))
            }
        }
        return found
    }

    @Test func halfwayThroughAChangeOfViewBothViewsShowAtPartStrength() throws {
        let read = try viewsReading()
        let surface = try #require(Palette.surface.value(in: .dark))
        let pools = try Capture(try fadeFrame(read, to: .overview)), queues = try Capture(try fadeFrame(read, to: .queues))
        let half = try fadeFrame(read, to: .queues, from: .overview, at: 0.5)
        Attachment.record(Attachment(half, named: "s61-overview-to-queues-0.5-dark.png"))
        let middle = try Capture(half)
        let middlePixel = try middle.sRGBReader()
        // A pixel only the one screen draws, and one only the queues draw: each is in the middle frame, at about half strength.
        for (name, view, other) in [("overview", pools, queues), ("queues", queues, pools)] {
            let marks = try unique(view, against: other, surface: surface)
            try #require(marks.count > 200, Comment(rawValue: "\(name): \(marks.count) pixels of its own"))
            let partial = try marks.filter { mark in
                let shown = try middlePixel(mark.x, mark.y)
                let whole = Double(Capture.steps(mark.colour, surface)), now = Double(Capture.steps(shown, surface))
                return now >= whole * 0.3 && now <= whole * 0.7
            }
            #expect(partial.count * 10 >= marks.count * 9, Comment(rawValue: "\(name): \(partial.count) of \(marks.count) at part strength"))
        }
    }

    @Test func theEndOfAChangeOfViewIsTheDestinationsPlainCapture() throws {
        let read = try viewsReading()
        let plain = try fadeFrame(read, to: .queues)
        #expect(try samePicture(fadeFrame(read, to: .queues, from: .overview, at: 1), plain))
        // The start is the view it left, under the destination's slim line; every point between is neither.
        let start = try Picture(fadeFrame(read, to: .queues, from: .overview, at: 0)), left = try Picture(fadeFrame(read, to: .overview))
        let high = 900 - Self.belowHeader
        #expect(try start.largestStep(from: (0, Self.belowHeader), to: left, from: (0, Self.belowHeader), wide: 760, high: high) <= 1)
        let middle = try Picture(fadeFrame(read, to: .queues, from: .overview, at: 0.5))
        #expect(try middle.largestStep(from: (0, 0), to: Picture(plain), from: (0, 0), wide: 760, high: 900) > 1)
        // The inspector and back: each change ends on its destination's plain capture.
        #expect(try samePicture(fadeFrame(read, to: .inspector, from: .overview, at: 1), fadeFrame(read, to: .inspector)))
        #expect(try samePicture(fadeFrame(read, to: .overview, from: .inspector, at: 1), fadeFrame(read, to: .overview)))
        // Named as the view already shown, nothing changes, so nothing fades.
        #expect(try samePicture(fadeFrame(read, to: .queues, from: .queues, at: 0.5), plain))
    }

    @Test func aWideCardReplacesNothingSoNothingFades() throws {
        let read = try viewsReading()
        for progress in [0, 0.5] {
            #expect(try samePicture(fadeFrame(read, to: .queues, from: .overview, at: progress, size: .standard),
                                    fadeFrame(read, to: .queues, size: .standard)), Comment(rawValue: "\(progress)"))
        }
        let content = CardContent.service(read).showing(.queues)
        let wide = ViewFade.layers(content, fade: ViewFade(from: .overview), progress: 0.5, layout: CardLayout(size: CaptureSize.standard.size))
        #expect(wide == [ViewFade.Layer(content: content, opacity: 1)])
    }

    @Test func aReadingThatArrivesMidFadeIsDrawnByBothViews() throws {
        let compact = CardLayout(size: Self.compact.size)
        let before = CardContent.service(try viewsReading("pools-full.json")).showing(.queues)
        let after = CardContent.service(try viewsReading("pools-partial.json")).showing(.queues)
        try #require(before.resources != after.resources)
        // Both layers come from the reading the card holds when it is drawn, never from one kept from before the change.
        let layers = ViewFade.layers(after, fade: ViewFade(from: .overview), progress: 0.4, layout: compact)
        #expect(layers.map(\.content) == [after.showing(.overview), after] && layers.map(\.opacity) == [0.6, 0.4])
        #expect(layers.allSatisfy { $0.content.resources == after.resources && $0.content.queues == after.queues })
        // Drawn mid-fade, the new reading is in the frame: it is not the frame of the reading before at the same point.
        let old = try fadeFrame(try viewsReading("pools-full.json"), to: .queues, from: .overview, at: 0.5)
        let new = try fadeFrame(try viewsReading("pools-partial.json"), to: .queues, from: .overview, at: 0.5)
        #expect(try !samePicture(old, new))
        // No change, or a change that is over, is the card alone.
        #expect(ViewFade.layers(after, fade: nil, progress: 0.5, layout: compact) == [ViewFade.Layer(content: after, opacity: 1)])
        #expect(ViewFade.layers(after, fade: ViewFade(from: .overview), progress: 1, layout: compact).count == 1)
        // A window's fade carries its own progress; a capture's follows the motion's point.
        #expect(ViewFade(from: .overview, progress: 0.25).progress == 0.25 && ViewFade(from: .overview).progress == nil)
    }

    @Test func theViewLeftIsNamedLikeADestinationAndAnyOtherWordIsAUsageError() throws {
        let capture = ["--capture", "/tmp/s61.png"]
        let parsed = try PreviewOptions.parse(replay + capture + ["--motion-from-view", "queues", "--capture-size", "760x900"])
        #expect(parsed.motionFromView == .queues && parsed.destination == .overview)
        for view in ["overview", "queues", "inspector"] {
            #expect(try PreviewOptions.parse(replay + capture + ["--motion-from-view", view]).motionFromView?.rawValue == view)
        }
        #expect(try PreviewOptions.parse(replay + capture).motionFromView == nil)
        for word in ["weather", "automatic", "Overview", ""] {
            #expect(throws: PreviewError.invalidArguments, Comment(rawValue: word)) {
                try PreviewOptions.parse(replay + capture + ["--motion-from-view", word])
            }
        }
        // Like every motion option it needs a capture; and a change of view needs the view it went to.
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(replay + ["--motion-from-view", "queues"]) }
        #expect(throws: PreviewError.invalidArguments) {
            try PreviewOptions.parse(["--observe-snapshot", "/studio.json", "--pools-snapshot", "/pools.json", "--motion-from-view", "queues"] + capture)
        }
    }

    @Test func theDemonstrationStripFadesThePoolsOutAsTheQueueFadesIn() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let read = try viewsReading()
        let out = directory.appendingPathComponent("strip.png")
        let options = ["--observe-snapshot", "/studio.json", "--pools-snapshot", "/pools.json", "--destination", "queues", "--appearance", "dark",
                       "--capture-size", "760x900", "--motion-from-view", "overview", "--motion-strip", "5", "--capture", out.path]
        try NativeCapture.write(PreviewOptions.parse(options), service: read)
        let data = try Data(contentsOf: out)
        Attachment.record(Attachment(data, named: "s61-strip-overview-to-queues-dark.png"))
        let strip = try Picture(data)
        let band = Int(MotionStripMetrics.labelHeight)
        #expect(strip.wide == 5 * 760 && strip.high == 900 + band)
        let plain = try Picture(fadeFrame(read, to: .queues)), left = try Picture(fadeFrame(read, to: .overview))
        let high = 900 - Self.belowHeader
        // The first frame is the one screen under the queues' slim line; the last is the queues' plain capture.
        #expect(try strip.largestStep(from: (0, band + Self.belowHeader), to: left, from: (0, Self.belowHeader), wide: 760, high: high) <= 1)
        #expect(try strip.largestStep(from: (4 * 760, band), to: plain, from: (0, 0), wide: 760, high: 900) <= 1)
        // Every frame between is neither.
        for frame in 1...3 {
            #expect(try strip.largestStep(from: (frame * 760, band), to: plain, from: (0, 0), wide: 760, high: 900) > 1, Comment(rawValue: "\(frame)"))
            #expect(try strip.largestStep(from: (frame * 760, band + Self.belowHeader), to: left, from: (0, Self.belowHeader), wide: 760, high: high) > 1,
                    Comment(rawValue: "\(frame)"))
        }
    }

    @Test func aChangeOfViewAddsNoString() {
        for language in languages {
            for name in ["crossfade", "fade", "motion.fromView", "destination.from", "view.change"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: name, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + name))
            }
        }
    }
}
