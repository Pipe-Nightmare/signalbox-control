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
private func claim(_ id: String, process: Int32? = 100, confirmed: Bool = true) -> Claim {
    Claim(id: id, lease: confirmed ? "occupied" : "unknown", label: "job " + id, liveness: confirmed ? "live" : "absent", ageSeconds: 60,
          workload: nil, reason: nil, exclusive: false, processID: process, runnerPID: nil)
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
private func snapshot(_ resources: ResourceRowsContent, epoch: UUID = UUID(), revision: UInt64 = 1, freshness: [SourceAge]? = nil) -> ServiceSnapshot {
    ServiceSnapshot(epoch: epoch, revision: revision, admission: .open, clients: 1, work: [], studio: .notObserved,
                    resources: ResourceReading(resources: resources, queues: .notObserved), freshness: freshness)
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
    private func samples(_ x: Int, _ y: Int, _ data: UnsafeMutablePointer<UInt8>) -> [Int] {
        let offset = y * bitmap.bytesPerRow + x * bitmap.samplesPerPixel
        return [Int(data[offset]), Int(data[offset + 1]), Int(data[offset + 2])]
    }
    /// The largest step in any channel between a region of this picture and the same-sized region of another.
    func largestStep(from origin: (x: Int, y: Int), to other: Picture, from otherOrigin: (x: Int, y: Int), wide: Int, high: Int) throws -> Int {
        let mine = try #require(bitmap.bitmapData), theirs = try #require(other.bitmap.bitmapData)
        try #require(origin.x + wide <= self.wide && origin.y + high <= self.high && otherOrigin.x + wide <= other.wide && otherOrigin.y + high <= other.high)
        var largest = 0
        for y in 0..<high {
            for x in 0..<wide {
                let one = samples(origin.x + x, origin.y + y, mine), two = other.samples(otherOrigin.x + x, otherOrigin.y + y, theirs)
                largest = max(largest, abs(one[0] - two[0]), abs(one[1] - two[1]), abs(one[2] - two[2]))
            }
        }
        return largest
    }
    /// How many pixels of a region are more than one step from the pixel at its top-left corner.
    func marks(from origin: (x: Int, y: Int), wide: Int, high: Int) throws -> Int {
        let data = try #require(bitmap.bitmapData)
        let ground = samples(origin.x, origin.y, data)
        var count = 0
        for y in 0..<high {
            for x in 0..<wide {
                let here = samples(origin.x + x, origin.y + y, data)
                if max(abs(here[0] - ground[0]), abs(here[1] - ground[1]), abs(here[2] - ground[2])) > 1 { count += 1 }
            }
        }
        return count
    }
    /// 0 is black and 1 is white.
    func brightness(_ x: Int, _ y: Int) throws -> Double {
        let here = samples(x, y, try #require(bitmap.bitmapData))
        return Double(here[0] + here[1] + here[2]) / 765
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
        let plain = try capture("plain.png", [])
        #expect(plain.wide == 1100 && plain.high == 760)
        let from = ["--motion-from", fixture("pools-partial.json").path]
        for (name, options) in [("at-1", ["--motion-at", "1"]), ("from", from), ("from-at-1", from + ["--motion-at", "1"]), ("elapsed-0", ["--motion-elapsed", "0"])] {
            let told = try capture(name + ".png", options)
            #expect(told.wide == 1100 && told.high == 760, Comment(rawValue: name))
            #expect(try told.largestStep(from: (0, 0), to: plain, from: (0, 0), wide: 1100, high: 760) <= 1, Comment(rawValue: name))
        }
        // The same holds through the renderer itself, in either appearance.
        let content = CardContent.service(now).showing(.overview)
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
        let plain = try capture("plain.png", ["--appearance", "dark"])
        let strip = try capture("strip.png", ["--appearance", "dark", "--motion-strip", "5"])
        #expect(strip.wide == 5 * 1100 && strip.high == 760 + band)
        Attachment.record(Attachment(try Data(contentsOf: directory.appendingPathComponent("strip.png")), named: "motion-strip-five-dark.png"))
        // Each frame is the whole card, beneath the band that holds its label. The last is at the end of the change.
        #expect(try strip.largestStep(from: (4 * 1100, band), to: plain, from: (0, 0), wide: 1100, high: 760) <= 1)
        // Every frame has a label written in its band, on the card's own dark surface, and the first is not the last.
        for frame in 0..<5 {
            #expect(try strip.marks(from: (frame * 1100, 0), wide: 200, high: band) > 20, Comment(rawValue: "frame \(frame)"))
            let corners = [try strip.brightness(frame * 1100 + 2, 2), try strip.brightness(frame * 1100 + 1097, band + 757)]
            #expect(corners.allSatisfy { $0 < 0.5 }, Comment(rawValue: "frame \(frame) \(corners)"))
        }
        #expect(try strip.largestStep(from: (0, 0), to: strip, from: (4 * 1100, 0), wide: 200, high: band) > 1)
        // A light strip is light, a strip of one is one frame with its band, and twelve is the most.
        let light = try capture("light.png", ["--appearance", "light", "--motion-strip", "2", "--motion-at", "0.5"])
        #expect(light.wide == 2 * 1100 && light.high == 760 + band)
        let lightCorners = [try light.brightness(2, 2), try light.brightness(1100 + 2, band + 757)]
        #expect(lightCorners.allSatisfy { $0 > 0.5 }, Comment(rawValue: "\(lightCorners)"))
        let single = try capture("single.png", ["--motion-strip", "1"])
        #expect(single.wide == 1100 && single.high == 760 + band)
        #expect(MotionStripMetrics.mostFrames == 12)
        // The renderer itself draws one frame a point, whatever the points are.
        let content = CardContent.service(now).showing(.overview)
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
        #expect(Set(object.keys) == ["filled", "drained", "point", "frames"])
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
}
