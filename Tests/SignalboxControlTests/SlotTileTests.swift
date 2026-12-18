import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SignalboxControl

// Each pool is a row of large tiles naming its job (S-27): a held tile says its holder's label and its
// running time, every other tile says its state in a symbol and a word, every place is drawn however many
// there are, and an allowance with no member is one line. The pictures are read from their own bytes.
//
// A place taken since the reading before fills and one released drains (S-30): where a tile is in that
// travel is a pure function of a progress, a capture draws it at any point, and at the end the tile is
// the tile as it is always drawn.
//
// Work waiting for a pool stands behind its last place as ghost tiles (S-32), in the owner's order, folded
// past the most drawn into one exact count, and never counted as a place.
//
// A full pool closes into one solid track (S-35): with every place held by a confirmed holder its gaps are the
// held colour and a word says "full"; anything less leaves it open. A closed row is one patch of the held colour
// in a capture, so a test that means its places splits the track into them (`split`).

private typealias Pool = ResourceRowsContent.Pool
private typealias Claim = ResourceRowsContent.Claim
private typealias Place = ResourceRowsContent.Place
private typealias Changes = PoolMotion.Changes

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func pools(_ name: String) throws -> ResourceRowsContent {
    let report = try PoolReport.decode(try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name)))
    return ResourceRowsContent(report, failure: nil, ageSeconds: nil)
}
/// The partial fixture with nothing waiting for its numbered pool, so its slot-5 is plainly free and not waste (S-33).
private func quietPartial() throws -> ResourceRowsContent {
    let url = repository.appendingPathComponent("Tests/Fixtures/pools-partial.json")
    var object = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    var all = try #require(object["pools"] as? [[String: Any]])
    all[0]["waits"] = ["recorded": true, "tickets": [String]()]
    object["pools"] = all
    return ResourceRowsContent(try PoolReport.decode(try JSONSerialization.data(withJSONObject: object)), failure: nil, ageSeconds: nil)
}
private func claim(_ id: String, _ label: String?, age: Int? = 60, confirmed: Bool = true, exclusive: Bool = false) -> Claim {
    Claim(id: id, lease: confirmed ? "occupied" : "unknown", label: label, liveness: confirmed ? "live" : "absent", ageSeconds: age,
          workload: nil, reason: nil, exclusive: exclusive, processID: nil, runnerPID: nil)
}
/// A board place's tile held by a process named by its ID and start where given (S-132), read now or kept from before.
private func heldBy(_ process: Int32?, start: String?, age: Int, label: String = "verify-app.sh alpha S-1", kept: Bool = false) -> SlotTile.Content {
    let held = Claim(id: "slot-1", lease: "occupied", label: label, liveness: "live", ageSeconds: age, workload: nil, reason: nil,
                     exclusive: false, processID: process, runnerPID: nil, processStart: start)
    let row = pool([held], capacity: 2)
    let shownPool = kept ? ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: [row])
        .lastKnown(reason: "stale", ageSeconds: 40).pools[0] : row
    return SlotTile.contents(shownPool)[0]
}
/// A pool of places: its claims, the slots its owner lists (its claims' own unless said), and its free count. Its capacity
/// is its places unless said: one more than it lists keeps a pool of held places open (S-35), so each tile is its own patch.
private func pool(_ claims: [Claim], id: String = "numbered", poolClass: String = "numbered", slots: [String]? = nil, free: Int? = 0,
                  capacity: Int? = nil) -> Pool {
    Pool(id: id, poolClass: poolClass, claimKind: "physical", owner: "build-lease", state: "available", capacity: capacity ?? claims.count + (free ?? 0),
         capacityOrigin: "configuration", held: claims.count, unknown: 0, free: free, claims: claims, slots: slots ?? claims.map(\.id),
         members: [], waitsRecorded: true, waiting: 0)
}
private func allowance(_ id: String = "render", members: [String], capacity: Int? = 1) -> Pool {
    Pool(id: id, poolClass: "allowance", claimKind: "logicalReservation", owner: "build-lease", state: "available", capacity: capacity,
         capacityOrigin: "owner_default", held: members.count, unknown: 0, free: capacity.map { $0 - members.count }, claims: [], slots: [],
         members: members, waitsRecorded: true, waiting: 0)
}
/// A pasteboard that keeps what it is given (S-64). Other sessions share this Mac's real one: no test writes to it.
private final class RecordingPasteboard: TilePasteboard {
    private(set) var written: [String] = []
    func write(_ text: String) { written.append(text) }
}
private final class RecordingRevealer: WorktreeRevealer {
    private(set) var folders: [URL] = []
    func reveal(_ folder: URL) { folders.append(folder) }
}

private func worktreeReport(path: Any?, capability: Any? = true, holderState: String = "held") throws -> PoolReport {
    let fixture = repository.appendingPathComponent("Tests/Fixtures/pools-full.json")
    var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any])
    var pools = try #require(object["pools"] as? [[String: Any]])
    var slots = try #require(pools[0]["slots"] as? [[String: Any]])
    var holder = try #require(slots[0]["holder"] as? [String: Any])
    holder["working_directory"] = path
    holder["state"] = holderState
    slots[0]["holder"] = holder
    pools[0]["slots"] = slots
    object["pools"] = pools
    var capabilities = try #require(object["capabilities"] as? [String: Any])
    capabilities["holder_working_directory"] = capability
    object["capabilities"] = capabilities
    return try PoolReport.decode(JSONSerialization.data(withJSONObject: object))
}

private func withWorktreeRoots(_ exercise: (URL, URL, WorktreeLocations) throws -> Void) throws {
    let files = FileManager.default
    let scratch = files.temporaryDirectory.appendingPathComponent("control-reveal-" + UUID().uuidString, isDirectory: true)
    let approved = scratch.appendingPathComponent("work", isDirectory: true)
    let outside = scratch.appendingPathComponent("work-other", isDirectory: true)
    try files.createDirectory(at: approved, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: scratch) }
    try files.createDirectory(at: outside, withIntermediateDirectories: false)
    let alias = scratch.appendingPathComponent("approved-alias", isDirectory: true)
    try files.createSymbolicLink(at: alias, withDestinationURL: approved)
    try exercise(approved, outside, WorktreeLocations(roots: [alias]))
}

private func firstWorktreeTile(_ reading: ResourceRowsContent, worktrees: WorktreeLocations) throws -> SlotTile.Content {
    let pool = try #require(reading.pools.first)
    return try #require(SlotTile.contents(pool, worktrees: worktrees).first)
}

private func firstWorktreeTile(_ report: PoolReport, worktrees: WorktreeLocations) throws -> SlotTile.Content {
    try firstWorktreeTile(ResourceRowsContent(report, failure: nil, ageSeconds: nil), worktrees: worktrees)
}
private func shown(_ pools: [Pool]) -> ResourceRowsContent {
    ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: pools)
}
/// The overview as the service route draws it, with these pools and no device read, and the waits it is handed.
@MainActor private func overview(_ resources: ResourceRowsContent, queues: QueuesContent = .notObserved) -> CardContent {
    CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                   resources: ResourceReading(resources: resources, queues: queues)))).showing(.overview)
}
/// A fixture's pool report, its pools and its tickets, as one read of the service gives them both.
private func reading(_ name: String) throws -> (report: PoolReport, pools: ResourceRowsContent, queues: QueuesContent) {
    let report = try PoolReport.decode(try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name)))
    return (report, ResourceRowsContent(report, failure: nil, ageSeconds: nil),
            QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: []))
}
/// A fixture with its pools edited as the owner's JSON, read as one read of the service gives it.
private func edited(_ name: String, _ edit: (inout [[String: Any]]) throws -> Void) throws -> ResourceRowsContent {
    let url = repository.appendingPathComponent("Tests/Fixtures/" + name)
    var object = try #require(JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any])
    var all = try #require(object["pools"] as? [[String: Any]])
    try edit(&all)
    object["pools"] = all
    return ResourceRowsContent(try PoolReport.decode(try JSONSerialization.data(withJSONObject: object)), failure: nil, ageSeconds: nil)
}
/// A ticket waiting for a pool, in the owner's words.
private func wait(_ id: String, for pool: String = "numbered", age: Int? = 30, state: String = "waiting") -> QueuesContent.Wait {
    QueuesContent.Wait(id: id, kind: "resource", lane: "q", pool: pool, lanePosition: 1, ahead: 0, ageSeconds: age, workload: "build", alsoNeeds: nil,
                       admission: "slot", state: state, liveness: "live", reason: nil, reasonSource: "not_recorded", holders: [])
}
/// The ghosts drawn in a capture, found by their dashed outlines. Until S-37 a ghost was a patch of the surface inside a
/// row's box; with the boxes gone its inside and the card around it are one surface, joined through the gaps in its
/// dashes. So a ghost is a top edge and a bottom edge about a tile's height apart, each a row of short dashes with the
/// bare surface between them, joined by a dashed side at each end. A held tile is filled and a free one's outline is
/// solid, so neither is a ghost. The patch spans the outline, its edge rows included; its pixel count is not counted.
/// The track capture (the compact meter until S-127) as wide as the board's pools column was before S-117 (its 22-point margins about a 592-point column),
/// where a numbered row of six places puts the tickets waiting for it on the line beneath.
let poolsColumn = CaptureSize(width: 636, height: 760)
private func ghostsDrawn(_ capture: Capture, _ appearance: CaptureAppearance) throws -> [Capture.Patch] {
    let surface = try #require(Palette.surface.value(in: appearance))
    let target = try capture.colour(0, 0), data = try #require(capture.bitmap.bitmapData)
    try #require(Capture.steps(target, surface) <= 1, "the capture's corner is the surface")
    let samples = capture.bitmap.samplesPerPixel, rowBytes = capture.bitmap.bytesPerRow
    let corner = (0..<3).map { Int(data[$0]) }
    func ink(_ x: Int, _ y: Int) -> Bool { (0..<3).contains { abs(Int(data[y * rowBytes + x * samples + $0]) - corner[$0]) > 6 } }
    /// A row's runs of dashes: ink at most four pixels long, bare at most three, alternating for at least 40 pixels.
    func dashes(_ y: Int) -> [ClosedRange<Int>] {
        var segments: [(ink: Bool, from: Int, to: Int)] = []
        for x in 0..<capture.width {
            let on = ink(x, y)
            if let last = segments.last, last.ink == on { segments[segments.count - 1].to = x } else { segments.append((on, x, x)) }
        }
        var runs: [ClosedRange<Int>] = [], start: Int?, end = 0, gaps = 0
        func close() { if let first = start, end - first >= 40, gaps >= 6 { runs.append(first...end) }; start = nil; gaps = 0 }
        for (index, segment) in segments.enumerated() {
            let length = segment.to - segment.from + 1
            if segment.ink {
                if length <= 4 { if start == nil { start = segment.from }; end = segment.to } else { close() }
            } else if start != nil, length <= 3, index + 1 < segments.count {
                gaps += 1
            } else { close() }
        }
        close()
        return runs
    }
    let rows = (0..<capture.height).map(dashes)
    func overlaps(_ one: ClosedRange<Int>, _ other: ClosedRange<Int>) -> Bool { one.overlaps(other) && min(one.upperBound, other.upperBound) - max(one.lowerBound, other.lowerBound) > one.count / 2 }
    var found: [Capture.Patch] = []
    let tall = Int(SlotTile.height)
    for (top, runs) in rows.enumerated() {
        for run in runs where top == 0 || !rows[top - 1].contains(where: { overlaps($0, run) }) {
            // The bottom edge's last row, about a tile's height below.
            let lowest = top + tall - 4, highest = min(capture.height - 1, top + tall + 3)
            guard lowest <= highest, let bottom = (lowest...highest).last(where: { y in rows[y].contains { overlaps($0, run) } }) else { continue }
            // The sides: going out from each end of the run of dashes, the first column that is itself dashed down its middle. The
            // words inside are not dashed, and the next tile's edge is further out than the ghost's own.
            guard bottom - top > 12 else { continue }
            let middle = Array((top + 6)...(bottom - 6))
            func dashed(_ x: Int) -> Bool {
                guard x >= 0, x < capture.width else { return false }
                var marks = 0, length = 0, last: Bool?
                for y in middle {
                    let on = ink(x, y)
                    if on == last { length += 1 } else {
                        // A dash is at most seven pixels where a gap between two is blended away; a gap is at most three.
                        if let was = last, length > (was ? 7 : 3), !(was == false && marks == 0) { return false }
                        if on { marks += 1 }
                        last = on; length = 1
                    }
                }
                return marks >= 3 && !(last == true && length > 7)
            }
            guard let left = (run.lowerBound - 14...run.lowerBound).reversed().first(where: dashed),
                  let right = (run.upperBound...run.upperBound + 14).first(where: dashed) else { continue }
            found.append(Capture.Patch(left: left, top: top, right: right, bottom: bottom, pixels: 0))
        }
    }
    return found
}
/// One view drawn by itself, in the light values unless said, at the width it is given and the height it asks for.
@MainActor private func drawn<Content: View>(_ view: Content, width: CGFloat, appearance: CaptureAppearance = .light) throws -> Capture {
    let renderer = ImageRenderer(content: view.frame(width: width).environment(\.colorScheme, appearance == .dark ? .dark : .light))
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        encoded = Result { try NativeCapture.encode(renderer.nsImage) }
    }
    return try Capture(try encoded.get())
}
/// One colour laid over another at an opacity, as a tinted tile is over what is behind it.
private func laid(_ top: Palette.Value, over under: Palette.Value, opacity: Double) -> Palette.Value {
    Palette.Value(red: top.red * opacity + under.red * (1 - opacity), green: top.green * opacity + under.green * (1 - opacity),
                  blue: top.blue * opacity + under.blue * (1 - opacity))
}
/// A point of a travel, with no time passed since the reading.
private func at(_ progress: Double) -> MotionPoint { MotionPoint(progress: progress, elapsed: 0) }
/// How many pixels of one column, between two rows, are a colour: how high a tile is filled there.
private func filled(_ capture: Capture, x: Int, from top: Int, through bottom: Int, _ colour: Palette.Value) throws -> Int {
    try (top...bottom).filter { try away(capture, x, $0, colour) <= 1 }.count
}
/// A tile is not placed on whole pixels, so its first and last rows are blended with what is around it: a
/// filled part's height in whole rows of its colour can be two short of the true height. "About" allows that.
private func about(_ measured: Int, _ fraction: Double, of whole: Int) -> Bool {
    abs(Double(measured) - fraction * Double(whole)) <= 2
}
/// How far one pixel is from a colour, in steps of its furthest channel.
private func away(_ capture: Capture, _ x: Int, _ y: Int, _ colour: Palette.Value) throws -> Int {
    Capture.steps(try capture.colour(x, y), colour)
}
/// The largest step in any channel between a region of one picture and the same-sized region of another.
/// Two renders of one card can sit one step apart in a few pixels (B-08), so "the same picture" is at most one.
private func largestStep(_ one: Capture, from origin: (x: Int, y: Int) = (0, 0), _ other: Capture, at start: (x: Int, y: Int) = (0, 0),
                         wide: Int, high: Int) throws -> Int {
    let mine = try #require(one.bitmap.bitmapData), theirs = try #require(other.bitmap.bitmapData)
    try #require(origin.x + wide <= one.width && origin.y + high <= one.height && start.x + wide <= other.width && start.y + high <= other.height)
    defer { withExtendedLifetime((one.bitmap, other.bitmap)) {} }
    let mineStride = one.bitmap.bytesPerRow, theirsStride = other.bitmap.bytesPerRow
    let mineSamples = one.bitmap.samplesPerPixel, theirsSamples = other.bitmap.samplesPerPixel
    var largest = 0
    for y in 0..<high {
        let first = mine + (origin.y + y) * mineStride + origin.x * mineSamples
        let second = theirs + (start.y + y) * theirsStride + start.x * theirsSamples
        if mineSamples == theirsSamples, memcmp(first, second, wide * mineSamples) == 0 { continue }
        for x in 0..<wide {
            let here = first + x * mineSamples, there = second + x * theirsSamples
            for channel in 0..<3 { largest = max(largest, abs(Int(here[channel]) - Int(there[channel]))) }
        }
    }
    return largest
}
/// The smallest box, from the top left of both pictures, holding every pixel more than one step apart (B-08), or nil
/// where none is.
private func apartBox(_ one: Capture, _ other: Capture, wide: Int, high: Int) throws -> (left: Int, top: Int, right: Int, bottom: Int)? {
    let mine = try #require(one.bitmap.bitmapData), theirs = try #require(other.bitmap.bitmapData)
    try #require(wide <= one.width && high <= one.height && wide <= other.width && high <= other.height)
    defer { withExtendedLifetime((one.bitmap, other.bitmap)) {} }
    let mineStride = one.bitmap.bytesPerRow, theirsStride = other.bitmap.bytesPerRow
    let mineSamples = one.bitmap.samplesPerPixel, theirsSamples = other.bitmap.samplesPerPixel
    var box: (left: Int, top: Int, right: Int, bottom: Int)?
    for y in 0..<high {
        let first = mine + y * mineStride, second = theirs + y * theirsStride
        if mineSamples == theirsSamples, memcmp(first, second, wide * mineSamples) == 0 { continue }
        for x in 0..<wide {
            let here = first + x * mineSamples, there = second + x * theirsSamples
            guard abs(Int(here[0]) - Int(there[0])) > 1 || abs(Int(here[1]) - Int(there[1])) > 1
                || abs(Int(here[2]) - Int(there[2])) > 1 else { continue }
            box = box.map { (min($0.left, x), min($0.top, y), max($0.right, x), max($0.bottom, y)) } ?? (x, y, x, y)
        }
    }
    return box
}
/// A closed track's places (S-35): its equal parts, with the spacing between them. Tiles are not on whole pixels, so
/// an edge found this way can be a pixel from the true one.
private func split(_ track: Capture.Patch, into count: Int) -> [Capture.Patch] {
    let spacing = Double(SlotTile.spacing), wide = (Double(track.wide) - Double(count - 1) * spacing) / Double(count)
    return (0..<count).map { index in
        let left = Double(track.left) + Double(index) * (wide + spacing)
        return Capture.Patch(left: Int(left.rounded()), top: track.top, right: Int((left + wide).rounded()) - 1, bottom: track.bottom,
                             pixels: Int(wide) * track.high)
    }
}
/// The places of one line of held tiles, left to right: the tiles of an open pool, or the parts of a closed pool's track.
private func places(_ held: [Capture.Patch], onLineAt top: Int, count: Int) -> [Capture.Patch] {
    let line = held.filter { abs($0.top - top) <= 1 }.sorted { $0.left < $1.left }
    return line.count == 1 && count > 1 ? split(line[0], into: count) : line
}
/// The fifth tile of the first line of held tiles: slot-5 of the numbered pool, where it is held.
private func fifth(_ capture: Capture, _ colour: Palette.Value) throws -> Capture.Patch {
    let held = try capture.tiles(colour)
    let line = places(held, onLineAt: try #require(held.map(\.top).min()), count: 6)
    try #require(line.count == 6)
    return line[4]
}
/// How many patches of the held colour an overview capture at the default width draws for these pools: one for each held
/// place of an open pool, and one track for a closed pool (S-35), every closed pool of the fixtures fitting one line there.
func heldPatches(_ content: ResourceRowsContent) -> Int {
    content.pools.map { ResourceRowsContent.closed($0) ? 1 : ResourceRowsContent.places($0).filter { $0.state == .held }.count }.reduce(0, +)
}
/// The held patches the board draws (S-117): the numbered pool is its row of places, which stand apart even when the pool is
/// closed. Since S-117 the rows of small tiles for the numbered pool, with the tickets standing behind them and the closed
/// track, are the track capture's (`layout: .track`, the compact meter until S-127), and the tests of those rows read that capture. Since S-119 every other
/// pool is its meter under "Other resources", whose segments are too small to be a tile: the board's tiles are the numbered
/// pool's alone.
func boardPatches(_ content: ResourceRowsContent) -> Int {
    content.headlinePool.map { ResourceRowsContent.places($0).filter { $0.state == .held }.count } ?? 0
}
/// A service that hands out the readings it was given, one a fetch, and then has none left.
private final class Readings: ServiceEndpoint, @unchecked Sendable {
    private let lock = NSLock()
    private var left: [ServiceSnapshot]
    private let client = UUID()
    convenience init(_ readings: [ResourceRowsContent]) { self.init(readings: readings.map { ResourceReading(resources: $0, queues: .notObserved) }) }
    /// The readings with their waits, as the service gives the pools and queues together (S-56).
    init(readings: [ResourceReading]) {
        let epoch = UUID()
        left = readings.enumerated().map {
            ServiceSnapshot(epoch: epoch, revision: UInt64($0.offset + 1), admission: .open, clients: 1, work: [], studio: .notObserved,
                            resources: $0.element)
        }
    }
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

@Suite(.serialized) @MainActor struct SlotTileTests {
    @Test func aHeldTileSaysItsLabelAndItsRunningTime() throws {
        let full = try pools("pools-full.json")
        let numbered = SlotTile.contents(full.pools[0])
        // The label read into its parts (S-47): the project heads the tile, its item and kind are beneath, before the time
        // the claim has run; a label that does not parse is whole. A held tile has no symbol: its fill and its label say it.
        #expect(numbered.map(\.title) == ["orchard-ios", "S-140", "lantern-mac", "slice/s07-tide-table", "harbour-ios", "coverage sweep"])
        #expect(numbered.map(\.status) == ["S-12 · verify-app.sh · 9 min", "95 s", "render · 21 min", "canary · 61 s",
                                            "simulator reserved · 40 min", "12 s"])
        #expect(numbered.allSatisfy { $0.state == .held && $0.symbol == nil && !$0.titleIsIdentifier })
        #expect(numbered.map(\.id) == (1...6).map { "slot-\($0)" })
        #expect(numbered[0].spoken == "slot-1, verify-app.sh orchard-ios S-12, 9 min")
        // Every held place in the fixture, in every pool, is a tile with its own label and a time.
        for pool in full.pools {
            let tiles = SlotTile.contents(pool)
            #expect(tiles.map(\.id) == ResourceRowsContent.places(pool).map(\.id), Comment(rawValue: pool.id))
            for tile in tiles where tile.state == .held {
                let claim = try #require(pool.claims.first { $0.id == tile.id })
                let age = try #require(claim.ageSeconds)
                let work = WorkLabel(try #require(claim.label))
                // A landing gate is headed by its name (S-72); its label's parts are still beneath.
                let slot = SlotName(tile.id, in: pool)
                #expect(tile.title == (slot.namesItsWork ? slot.readable : work.heading)
                        && tile.status == (work.beneath + [ResourceText.running(age)]).joined(separator: " · "), Comment(rawValue: tile.id))
            }
        }

        // A running time is a duration in whole units: hours and minutes past an hour, days and hours past a day.
        #expect(ResourceText.running(3_700) == "1 h 1 min")
        let times = [0: "0 s", 59: "59 s", 119: "119 s", 120: "2 min", 3_599: "59 min", 3_600: "1 h", 7_199: "1 h 59 min", 7_260: "2 h 1 min",
                     86_399: "23 h 59 min", 86_400: "1 d", 90_000: "1 d 1 h", 200_000: "2 d 7 h", -5: "0 s"]
        for (seconds, words) in times { #expect(ResourceText.running(seconds) == words, Comment(rawValue: "\(seconds)")) }
        // Never a fraction, a ratio or a percentage, whatever the time.
        for seconds in stride(from: 0, through: 400_000, by: 37) {
            let words = ResourceText.running(seconds)
            #expect(!words.contains(where: { ".,/%½:".contains($0) }) && !words.isEmpty, Comment(rawValue: "\(seconds) \(words)"))
        }
        // Under an hour it is the age every other line shows; past it, the same units in each language.
        #expect(ResourceText.running(540) == ResourceText.age(540) && ResourceText.running(95) == ResourceText.age(95))
        #expect(ResourceText.running(3_700, language: "de") == "1 Std. 1 Min." && ResourceText.running(3_700, language: "ja") == "1時間 1分")
        #expect(ResourceText.running(90_000, language: "fr") == "1 j 1 h" && ResourceText.running(3_700, language: "es") == "1 h 1 min")
        #expect(SlotTile.content(Place(id: "a", state: .held), in: pool([claim("a", "long job", age: 3_700)])).status == "1 h 1 min")

        // A holder with no label says so; one that holds exclusively says that beside its time; one whose
        // age was not read shows no time and none is made up.
        let odd = pool([claim("a", nil), claim("b", ""), claim("c", "render", age: 540, exclusive: true), claim("d", "undated", age: nil),
                        claim("e", "alone", age: nil, exclusive: true)])
        let tiles = SlotTile.contents(odd)
        #expect(tiles[0].title == "No label recorded" && tiles[1].title == "No label recorded" && tiles[0].status == "60 s")
        #expect(tiles[2].status == "9 min · exclusive" && tiles[2].spoken == "c, render, 9 min, exclusive")
        #expect(tiles[3].status == nil && tiles[3].spoken == "d, undated" && tiles[4].status == "exclusive")
        // A held place always has its words in the role made for the held colour.
        #expect(tiles.allSatisfy { SlotTile.textRole($0.state) == .heldText && SlotTile.symbol($0.state) == nil && SlotTile.wordKey($0.state) == nil })
    }

    @Test func freeUnconfirmedAndUnreadTilesEachCarryTheirOwnSymbolAndWord() throws {
        let full = try pools("pools-full.json"), partial = try pools("pools-partial.json")
        // Free: hollow, naming its slot. (The fixture's own slot-5 is also waste, with five waiting: S-33 tests that.)
        let free = SlotTile.content(Place(id: "slot-5", state: .free), in: partial.pools[0])
        #expect(free == SlotTile.Content(id: "slot-5", pool: "numbered", state: .free, title: "slot-5", titleIsIdentifier: true, symbol: "square.dashed",
                                         status: "Free", spoken: "slot-5, Free"))
        // Unconfirmed: its own symbol and word, with its label; the sentence the word stands for is spoken in full, with its age.
        let unconfirmed = SlotTile.contents(full.pools[7])[5]
        #expect(unconfirmed == SlotTile.Content(id: "ios-6", pool: "ui-gate-ios", state: .unconfirmed, title: "ghost", titleIsIdentifier: false,
                                                symbol: "person.fill.questionmark", status: "Not confirmed",
                                                spoken: "ios-6, holder not confirmed, verify-app.sh ghost, 50 min",
                                                menu: [TileMenu.Entry(action: .copyProcessID, title: "Copy Process ID", value: "999999")],
                                                activity: "verify-app.sh"))
        // Unread: the unknown symbol, its word and the slot's name; no holder's label, because nothing current names one.
        let kept = partial.lastKnown(reason: "adapterFailed", ageSeconds: 90)
        let unread = SlotTile.contents(kept.pools[0])[4]
        #expect(unread == SlotTile.Content(id: "slot-5", pool: "numbered", state: .unread, title: "slot-5", titleIsIdentifier: true, symbol: "questionmark.circle",
                                           status: "Not read", spoken: "slot-5, Not read"))
        #expect(SlotTile.contents(kept.pools[0]).map(\.state) == [.held, .held, .held, .held, .unread, .held])

        // The three are told apart by symbol and by word as well as by colour, and a held tile has neither.
        let states: [Place.State] = [.free, .unconfirmed, .unread]
        #expect(Set(states.compactMap(SlotTile.symbol)).count == 3 && Set(states.compactMap(SlotTile.wordKey)).count == 3)
        #expect(SlotTile.symbol(.held) == nil && SlotTile.wordKey(.held) == nil)
        let looks = ([.held] + states).map { ResourceRows.tile($0) }
        #expect(Set(looks.map { [$0.fill, $0.edge] }).count == 4 && looks[1].fill == Color.clear)

        // A holder nothing confirms that has no label is named by its slot; one with no label and no age still says its word.
        let bare = SlotTile.contents(pool([claim("ios-1", nil, age: 3_000, confirmed: false), claim("ios-2", "", age: nil, confirmed: false),
                                           claim("ios-3", "ghost", age: 30, confirmed: false, exclusive: true)], id: "ui-gate-ios"))
        #expect(bare.allSatisfy { $0.state == .unconfirmed && $0.status == "Not confirmed" && $0.symbol == "person.fill.questionmark" })
        #expect(bare[0].title == "ios-1" && bare[0].titleIsIdentifier && bare[0].spoken == "ios-1, holder not confirmed, 50 min")
        #expect(bare[1].title == "ios-2" && bare[1].spoken == "ios-2, holder not confirmed")
        #expect(bare[2].title == "ghost" && !bare[2].titleIsIdentifier && bare[2].spoken == "ios-3, holder not confirmed, ghost, 30 s, exclusive")
        // A free place its owner gives no name has none to show: the id it is keyed by is this app's own.
        let gate = pool([claim("slot-gate-7", "runner")], id: "gate", free: 1)
        let unnamed = SlotTile.contents(gate)
        #expect(unnamed.map(\.id) == ["slot-gate-7", "gate#2"] && unnamed[1].title == nil && unnamed[1].status == "Free" && unnamed[1].spoken == "Free")
        // A service built before slots were listed sends none: its free places are unnamed too.
        let older = Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: nil, state: "available", capacity: 2, capacityOrigin: "configuration",
                         held: 1, unknown: 0, free: 1, claims: [claim("slot-1", "job")], slots: nil, members: [], waitsRecorded: true, waiting: 0)
        #expect(SlotTile.contents(older).map(\.title) == ["job", nil])

        // Words on a tile meet the contrast ratio against what the tile is filled with, in both appearances.
        for appearance in CaptureAppearance.allCases {
            let surface = try #require(Palette.surface.value(in: appearance))
            let fills: [(Place.State, Palette.Value)] = [
                (.held, try #require(Palette.held.value(in: appearance))), (.unconfirmed, try #require(Palette.unconfirmed.value(in: appearance))),
                (.free, surface),
                // An unread tile is the unconfirmed colour laid thinly over what is behind it.
                (.unread, laid(try #require(Palette.unconfirmed.value(in: appearance)), over: surface, opacity: 0.3))]
            for (state, fill) in fills {
                let ratio = try #require(SlotTile.textRole(state).value(in: appearance)).contrast(with: fill)
                #expect(ratio >= Palette.minimumContrast, Comment(rawValue: "\(appearance) \(state) \(ratio)"))
            }
        }
        #expect(SlotTile.textRole(.unconfirmed) == .surface && SlotTile.textRole(.free) == .secondaryText && SlotTile.textRole(.unread) == .text)
        #expect(laid(Palette.Value(red: 1, green: 0, blue: 0), over: Palette.Value(red: 0, green: 0, blue: 1), opacity: 0.25).hex == "#4000BF")

        // Drawn: the partial fixture's free place, with nothing waiting, is a tile the size of the held ones. Since S-117 it is a
        // place on the board's row, drawn as the study draws it: filled a step off the surface in the free fill, inside an edge
        // in the free edge, and no outline of a small tile's is filled.
        let quiet = try quietPartial()
        for appearance in [CaptureAppearance.dark, .light] {
            let capture = try Capture(NativeCapture.png(overview(quiet), appearance: appearance))
            let held = try capture.tiles(try #require(Palette.held.value(in: appearance)))
            let outline = try #require(Palette.freeEdge.value(in: appearance))
            // Its outline is its edges; where a rounded corner blends into what is behind it they need not join up.
            let edges = try capture.patches(outline).filter { $0.wide >= 40 || $0.high >= 20 }
            let filled = try capture.tiles(try #require(Palette.freeFill.value(in: appearance)))
            let small = try capture.tiles(try #require(Palette.freeOutline.value(in: appearance)))
            #expect(!edges.isEmpty && filled.count == 1 && small.isEmpty,
                    Comment(rawValue: "\(appearance) \(edges) \(filled)"))
            let ring = Capture.Patch(left: edges.map(\.left).min() ?? 0, top: edges.map(\.top).min() ?? 0, right: edges.map(\.right).max() ?? 0,
                                     bottom: edges.map(\.bottom).max() ?? 0, pixels: edges.map(\.pixels).reduce(0, +))
            // The fifth place of the first row: four held tiles to its left on its own line, one to its right.
            let line = held.filter { abs($0.top - ring.top) <= 1 }
            let beside = try #require(line.first)
            #expect(abs(ring.wide - beside.wide) <= 1 && abs(ring.high - beside.high) <= 1, Comment(rawValue: "\(appearance) \(ring) \(beside)"))
            #expect(ring.pixels * 4 < ring.wide * ring.high, Comment(rawValue: "\(appearance) \(ring)"))
            // The fill is inside the edge, all but its one-point line.
            let inside = try #require(filled.first)
            #expect(inside.left > ring.left && inside.right < ring.right && inside.top > ring.top && inside.bottom < ring.bottom
                    && ring.wide - inside.wide <= 4 && ring.high - inside.high <= 4, Comment(rawValue: "\(appearance) \(ring) \(inside)"))
            #expect(line.filter { $0.left < ring.left }.count == 4 && line.filter { $0.left > ring.left }.count == 1, Comment(rawValue: "\(appearance)"))
        }
    }

    @Test func aPoolWithTwelveHeldPlacesDrawsTwelveTiles() throws {
        // One more place of capacity than it lists keeps it open, so each of its tiles is its own patch (S-35 closes a full one).
        let twelve = pool((1...12).map { claim("ios-\($0)", "verify-app.sh job \($0)", age: 60 * $0) }, id: "ui-gate-ios", capacity: 13)
        let tiles = SlotTile.contents(twelve)
        #expect(tiles.count == 12 && tiles.map(\.id) == (1...12).map { "ios-\($0)" } && tiles.allSatisfy { $0.state == .held })
        // The lines they are drawn in: a fixed number to a line and the rest on the last. No count leaves a place out.
        #expect(SlotTile.lines(tiles, perLine: 6).map { $0.map(\.id) } == [(1...6).map { "ios-\($0)" }, (7...12).map { "ios-\($0)" }])
        #expect(SlotTile.lines(tiles, perLine: 5).map(\.count) == [5, 5, 2] && SlotTile.lines(tiles, perLine: 12).map(\.count) == [12])
        #expect(SlotTile.lines(tiles, perLine: 40).map(\.count) == [12] && SlotTile.lines(tiles, perLine: 0).map(\.count) == Array(repeating: 1, count: 12))
        #expect(SlotTile.lines([SlotTile.Content](), perLine: 6).isEmpty && SlotTile.mostPerLine == 12)

        // Drawn in the overview: twelve filled tiles in the held colour, equal in width, six to a line on two lines.
        for appearance in [CaptureAppearance.dark, .light] {
            let png = try NativeCapture.png(overview(shown([twelve])), appearance: appearance)
            Attachment.record(Attachment(png, named: "slot-tiles-twelve-\(appearance.rawValue).png"))
            let capture = try Capture(png)
            let held = try capture.tiles(try #require(Palette.held.value(in: appearance)))
            let note = Comment(rawValue: "\(appearance) \(held)")
            #expect(held.count == 12, note)
            let tops = Set(held.map(\.top)).sorted()
            #expect(tops.count == 2 && held.filter { $0.top == tops.first }.count == 6 && held.filter { $0.top == tops.last }.count == 6, note)
            let widths = held.map(\.wide), heights = held.map(\.high)
            #expect((widths.max() ?? 0) - (widths.min() ?? 0) <= 1 && (widths.min() ?? 0) >= Int(SlotTile.minimumWidth), note)
            // Since S-117 the numbered places are the board's large tiles.
            #expect(heights.allSatisfy { abs($0 - Int(PlaceRow.tileHeight)) <= 1 }, note)
            // The second line sits under the first, column for column.
            let first = held.filter { $0.top == tops.first }.map(\.left).sorted(), second = held.filter { $0.top == tops.last }.map(\.left).sorted()
            #expect(first == second, note)
        }
        // Tiles fill their row. On the board the other pools are their meters' segments since S-119, too small to be a tile, so
        // its tiles are the numbered twelve alone, on their two lines.
        let mixedContent = shown([twelve, pool([claim("g-1", "a"), claim("g-2", "b")], id: "gate", capacity: 3),
                                  pool([claim("u-1", "c")], id: "ui", capacity: 2)])
        let board = try Capture(NativeCapture.png(overview(mixedContent), appearance: .dark)).tiles(try #require(Palette.held.value(in: .dark)))
        #expect(board.count == 12 && Set(board.map(\.top)).count == 2, Comment(rawValue: "\(board)"))
        // In the rows the pools are still drawn in (a pool's own places, the iPad), at the width the board's pools column had: a
        // pool of two is two equal tiles as wide together as a line of six, and one holder is one tile as wide.
        let rows = try drawn(ResourceRows(content: mixedContent), width: SlotTile.maximumWidth)
        let all = try rows.tiles(try #require(Palette.held.value(in: .light)))
        let lineTops = Set(all.map(\.top)).sorted()
        #expect(all.count == 15 && lineTops.count == 4, Comment(rawValue: "\(all)"))
        try #require(lineTops.count == 4)
        let six = all.filter { $0.top == lineTops[0] }, pair = all.filter { $0.top == lineTops[2] }, single = all.filter { $0.top == lineTops[3] }
        try #require(six.count == 6 && pair.count == 2 && single.count == 1)
        func span(_ line: [Capture.Patch]) -> Int { (line.map(\.right).max() ?? 0) - (line.map(\.left).min() ?? 0) + 1 }
        let across = span(six), pairAcross = span(pair), singleAcross = span(single)
        #expect(abs(pair[0].wide - pair[1].wide) <= 1 && pair[0].wide > six[0].wide, Comment(rawValue: "\(pair)"))
        #expect(abs(pairAcross - singleAcross) <= 1 && abs(across - pairAcross) <= 1, Comment(rawValue: "\(across) \(pairAcross) \(singleAcross)"))

        // A row too narrow for six wraps to more lines before any tile is narrower than its least width.
        let narrow = try drawn(ResourceRows(content: shown([pool([claim("a", "one"), claim("b", "two"), claim("c", "three"), claim("d", "four"),
                                                                 claim("e", "five"), claim("f", "six")], capacity: 7)])), width: 220)
        let wrapped = try narrow.tiles(try #require(Palette.held.value(in: .light)))
        #expect(wrapped.count == 6 && Set(wrapped.map(\.top)).count == 3 && wrapped.allSatisfy { $0.wide >= Int(SlotTile.minimumWidth) },
                Comment(rawValue: "\(wrapped)"))
        // The two fixtures draw a tile a place: every held place, and the one nothing confirms. The places of a closed pool are
        // drawn as one track (S-35), so each closed pool is one patch of the held colour.
        for name in ["pools-full.json", "pools-partial.json"] {
            let content = try pools(name)
            let places = content.pools.flatMap(ResourceRowsContent.places)
            let capture = try Capture(NativeCapture.png(overview(content), appearance: .dark))
            let heldDrawn = try capture.tiles(try #require(Palette.held.value(in: .dark))).count
            let unconfirmed = try #require(Palette.unconfirmed.value(in: .dark))
            // Since S-119 a holder nothing confirms in another pool is its meter's segment, too small to be a tile.
            let unconfirmedDrawn = try capture.tiles(unconfirmed).count
                + capture.patches(unconfirmed).filter { (7...10).contains($0.high) && (3...18).contains($0.wide) }.count
            #expect(heldDrawn == boardPatches(content), Comment(rawValue: name))
            #expect(unconfirmedDrawn == places.filter { $0.state == .unconfirmed }.count, Comment(rawValue: name))
            let said = content.pools.map { SlotTile.contents($0).count }.reduce(0, +)
            #expect(said == places.count && places.count == 17)
        }
    }

    @Test func anAllowanceWithNoMemberIsOneLineAndWithMembersItListsThem() throws {
        let empty = allowance(members: []), two = allowance(members: ["slot-3", "slot-4"], capacity: 2)
        // An allowance owns no place, used or not: it never has a tile.
        #expect(SlotTile.contents(empty).isEmpty && SlotTile.contents(two).isEmpty)
        // With none there is nothing beneath its one line, and the line says so with its limit. With two it lists both.
        #expect(ResourceRows.memberLine(empty) == nil && ResourceRows.memberLine(two) == "slot-3 · slot-4")
        #expect(ResourceRows.summary(empty) == "None of 1 in use" && ResourceRows.summary(two) == "2 of 2 in use")
        #expect(ResourceRows.accessibilityText(empty) == "Render allowance, Allowance, None of 1 in use")
        // The fixture's own allowances each have one member, by its slot's name.
        let full = try pools("pools-full.json")
        #expect(ResourceRows.memberLine(full.pools[4]) == "slot-3" && ResourceRows.memberLine(full.pools[5]) == full.pools[1].claims[1].id)
        // A pool of places lists no members, and an allowance of unknown limit with no member claims no use.
        #expect(ResourceRows.memberLine(full.pools[0]) == nil && ResourceRows.memberLine(pool([claim("a", "job")])) == nil)
        #expect(ResourceRows.summary(allowance(members: [], capacity: nil)) == "Capacity unknown")

        // Drawn: the empty allowance's row is one line of text high, the one with members is a line taller,
        // and a pool with a tile is a tile taller.
        func height(_ pools: [Pool]) throws -> Int { try drawn(ResourceRows(content: shown(pools)), width: 588).height }
        let none = try height([]), one = try height([empty]), both = try height([empty, allowance("gate-render", members: [])])
        // A reserved pool, so that each of these is drawn without the numbered pool's large figure (S-28).
        let listed = try height([two]), tiled = try height([pool([claim("a", "job")], id: "gate", poolClass: "reserved")])
        let row = both - one
        // A row is its line, its padding of three above and below, and the four between rows: a second line would add twelve or more.
        // Since S-116 the allowance's name is a 17-point title where it was 13 (D-52), so its one line is 29 high.
        #expect((22...32).contains(row) && one > none, Comment(rawValue: "\(none) \(one) \(both)"))
        #expect((10...20).contains(listed - one), Comment(rawValue: "\(one) \(listed)"))
        let tile = Int(SlotTile.height)
        #expect((tile...(tile + 6)).contains(tiled - one), Comment(rawValue: "\(one) \(tiled)"))
        // Many members wrap; none is left out.
        let many = allowance(members: (1...40).map { "slot-gate-\(10_000 + $0)" }, capacity: 40)
        let wrapped = try height([many])
        #expect(wrapped > listed && ResourceRows.memberLine(many)?.components(separatedBy: " · ").count == 40)
    }

    @Test func aLongLabelTruncatesInTheTileAndIsWholeInTheAccessibilityLabel() throws {
        let long = "verify-app.sh " + (1...30).map { "orchard-ios-\($0)" }.joined(separator: " ") + " S-12"
        #expect(long.count > 400)
        let labels = [long, "S-140", "coverage sweep", "b", "c", "d"]
        // Kept open by one more place of capacity than it lists, so each tile is its own patch (S-35).
        let row = pool(labels.enumerated().map { claim("slot-\($0.offset + 1)", $0.element, age: 540) }, capacity: 7)
        let tile = SlotTile.contents(row)[0]
        // What the tile says is the whole label, and so is what is spoken; only the drawing cuts it.
        #expect(tile.title == long && tile.spoken == "slot-1, \(long), 9 min" && tile.spoken.contains("orchard-ios-17"))

        // Drawn alone at a tile's width it is a tile's size: the label did not widen it or take a second line.
        let alone = try drawn(SlotTile(content: tile), width: 92)
        #expect(alone.width == 92 && alone.height == Int(SlotTile.height))
        let short = try drawn(SlotTile(content: SlotTile.contents(row)[1]), width: 92)
        #expect(short.width == alone.width && short.height == alone.height)
        // Drawn in its row it is the width of the tiles beside it, on their line, and the card is its own size.
        let png = try NativeCapture.png(overview(shown([row])), appearance: .dark)
        Attachment.record(Attachment(png, named: "slot-tiles-long-label-dark.png"))
        let capture = try Capture(png)
        let held = try capture.tiles(try #require(Palette.held.value(in: .dark)))
        #expect(capture.width == 1100 && capture.height == 760 && held.count == 6, Comment(rawValue: "\(held)"))
        let widths = held.map(\.wide)
        #expect(Set(held.map(\.top)).count == 1 && (widths.max() ?? 0) - (widths.min() ?? 0) <= 1, Comment(rawValue: "\(held)"))
        // The same row with every label short is laid out the same: the long label moved nothing.
        let plain = pool(["a", "S-140", "coverage sweep", "b", "c", "d"].enumerated().map { claim("slot-\($0.offset + 1)", $0.element, age: 540) }, capacity: 7)
        let other = try Capture(NativeCapture.png(overview(shown([plain])), appearance: .dark)).tiles(try #require(Palette.held.value(in: .dark)))
        let lefts: [Int] = held.map(\.left).sorted(), otherLefts: [Int] = other.map(\.left).sorted()
        let otherWidths: [Int] = other.map(\.wide).sorted()
        #expect(otherLefts == lefts && otherWidths == widths.sorted())
        // A long label on a holder nothing confirms is whole when spoken too, and its word is not what gives way.
        let ghost = SlotTile.content(Place(id: "ios-6", state: .unconfirmed), in: pool([claim("ios-6", long, age: 3_000, confirmed: false)], id: "ui-gate-ios"))
        #expect(ghost.title == long && ghost.status == "Not confirmed" && ghost.spoken == "ios-6, holder not confirmed, \(long), 50 min")
    }

    @Test func theFreeUnreadAndEmptyAllowanceWordsExistInEveryLanguage() throws {
        let keys = ["pools.tile.free", "pools.tile.unread", "pools.tile.unconfirmed", "pools.allowance.empty"]
        let words = ["en": ["Free", "Not read", "Not confirmed", "None of 3 in use"], "es": ["Libre", "Sin leer", "Sin confirmar", "Ninguno de 3 en uso"],
                     "de": ["Frei", "Nicht gelesen", "Nicht bestätigt", "Keiner von 3 in Gebrauch"], "fr": ["Libre", "Non lu", "Non confirmé", "Aucun sur 3 utilisé"],
                     "ja": ["空き", "未読", "未確認", "3 中 使用なし"]]
        let partial = try quietPartial()
        let kept = partial.lastKnown(reason: "adapterFailed", ageSeconds: 90)
        let unused = allowance("spare-allowance", members: [], capacity: 3)
        var pictures: [Data] = []
        for language in languages {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            // Each word is what its tile, or the allowance's line, says in that language.
            let said = [SlotTile.contents(partial.pools[0], language: language)[4].status, SlotTile.contents(kept.pools[0], language: language)[4].status,
                        SlotTile.contents(partial.pools[7], language: language)[5].status, ResourceRows.summary(unused, language: language)]
            #expect(said == words[language], Comment(rawValue: language))
            // The spoken tile is in that language as well, with the full sentence for a holder nothing confirms.
            #expect(SlotTile.contents(partial.pools[7], language: language)[5].spoken.contains(PreviewStrings.text("pools.claim.unknown", language: language)))
            #expect(SlotTile.contents(partial.pools[0], language: language)[4].spoken == "slot-5, " + (words[language]?[0] ?? ""))
            // Source text stays verbatim in every language.
            #expect(SlotTile.contents(partial.pools[0], language: language)[0].title == "orchard-ios")
            // The pools as an earlier read that was kept: the worst case for room, and every state but free.
            let png = try NativeCapture.png(overview(kept), language: language, appearance: .dark)
            Attachment.record(Attachment(png, named: "slot-tiles-states-\(language).png"))
            pictures.append(png)
        }
        #expect(Set(pictures).count == 5 && pictures.allSatisfy { $0.count > 10_000 })
    }

    // MARK: Fill and drain (S-30)

    @Test func theFillRisesAlongASpringAndADrainIsTheSameRunBackwards() {
        // Empty at the start, exactly full at the end, and part of the way between.
        #expect(SlotTile.fillFraction(0) == 0 && SlotTile.fillFraction(1) == 1)
        let half = SlotTile.fillFraction(0.5)
        #expect(half > 0 && half < 1)
        // Midway the tile is visibly part-filled, not all but full: a spring does most of its travel early.
        #expect((0.5...0.85).contains(half), Comment(rawValue: "\(half)"))
        // It rises all the way and never passes full.
        let steps = (0...200).map { SlotTile.fillFraction(Double($0) / 200) }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 < $1 } && steps.allSatisfy { (0...1).contains($0) })
        // It has stopped by the end: the last hundredth of the travel moves it less than a thousandth of the tile.
        #expect(1 - SlotTile.fillFraction(0.99) < 0.001 && SlotTile.fillFraction(0.01) > 0)
        // A point outside the travel is its nearer end, and a point that is no number is the start.
        #expect(SlotTile.fillFraction(-0.5) == 0 && SlotTile.fillFraction(1.5) == 1 && SlotTile.fillFraction(.nan) == 0)

        // The drain mirrors it: full at the start, exactly empty at the end, the same curve run backwards.
        #expect(SlotTile.drainFraction(0) == 1 && SlotTile.drainFraction(1) == 0)
        #expect(SlotTile.drainFraction(0.5) > 0 && SlotTile.drainFraction(0.5) < 1)
        for step in 0...200 {
            let progress = Double(step) / 200
            #expect(SlotTile.drainFraction(progress) == SlotTile.fillFraction(1 - progress), Comment(rawValue: "\(progress)"))
            #expect(SlotTile.level(.fill, progress) == SlotTile.fillFraction(progress) && SlotTile.level(.drain, progress) == SlotTile.drainFraction(progress))
        }

        // The words wait for the first half of the travel and are whole at its end.
        for step in 0...100 { #expect(SlotTile.labelOpacity(Double(step) / 200) == 0, Comment(rawValue: "\(step)")) }
        #expect(SlotTile.labelOpacity(1) == 1 && SlotTile.labelOpacity(0.75) == 0.5)
        let strengths = (0...200).map { SlotTile.labelOpacity(Double($0) / 200) }
        #expect(zip(strengths, strengths.dropFirst()).allSatisfy { $0 <= $1 } && strengths.allSatisfy { (0...1).contains($0) })
        #expect(SlotTile.labelOpacity(-1) == 0 && SlotTile.labelOpacity(2) == 1)

        // A capture names a point and drives nothing: the point is where the tile is.
        #expect(SlotTile.progress(given: 0.5, position: 0, target: 0) == 0.5 && SlotTile.progress(given: 1, position: 0, target: 0) == 1)
        #expect(SlotTile.progress(given: 0, position: 0, target: 0) == 0 && SlotTile.progress(given: 0.25, position: 3, target: 3) == 0.25)
        // In the window the point is the end and the tile's own position travels from one whole number to the next.
        #expect(SlotTile.progress(given: 1, position: 0, target: 1) == 0 && SlotTile.progress(given: 1, position: 0.5, target: 1) == 0.5)
        #expect(SlotTile.progress(given: 1, position: 1, target: 1) == 1 && SlotTile.progress(given: 1, position: 2.25, target: 3) == 0.25)
        // Never outside the travel, whatever it is given.
        #expect(SlotTile.progress(given: 1, position: 0, target: 2) == 0 && SlotTile.progress(given: 1, position: 4, target: 3) == 1)
        #expect(SlotTile.progress(given: 1.5, position: 0, target: 0) == 1 && SlotTile.progress(given: -1, position: 0, target: 0) == 0)
        // A travel in the window is over before the next read, two seconds later, can start another.
        #expect(SlotTile.travelSeconds > 0 && SlotTile.travelSeconds < 2)
    }

    @Test func midwayThroughAFillTheLowerPartOfTheTileIsTheHeldColourAndTheUpperPartIsStillHollow() throws {
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        let changes = PoolMotion.changes(from: partial, to: full)
        #expect(changes == Changes(filled: [PoolMotion.Place(pool: "numbered", place: "slot-5")], drained: []))
        let held = try #require(Palette.held.value(in: .dark))
        // Where slot-5's tile is, from the reading in which it is held; and the same card before it was taken.
        let after = try Capture(NativeCapture.png(overview(full), appearance: .dark, layout: .track))
        let before = try Capture(NativeCapture.png(overview(partial), appearance: .dark, layout: .track))
        let tile = try fifth(after, held)
        let x = tile.left + 3, lower = tile.bottom - 3, upper = tile.top + 3
        // What is behind a hollow tile: the same pixel of the free tile the reading before drew.
        let behind = try before.colour(x, upper)
        let hollowBelow = try away(before, x, lower, behind)
        #expect(Capture.steps(behind, held) > 20 && hollowBelow <= 1)

        let midwayPng = try NativeCapture.png(overview(full), appearance: .dark, point: at(0.5), changes: changes, layout: .track)
        Attachment.record(Attachment(midwayPng, named: "slot-fill-midway-dark.png"))
        let midway = try Capture(midwayPng)
        let lowerPixel = try midway.colour(x, lower), upperPixel = try midway.colour(x, upper)
        #expect(Capture.steps(lowerPixel, held) <= 1, Comment(rawValue: lowerPixel.hex))
        #expect(Capture.steps(upperPixel, behind) <= 1, Comment(rawValue: upperPixel.hex))
        // It is filled from its lower edge to the height the spring gives, across its whole width.
        // The tile's own pixels run one row above and below the patch of whole rows: its blended edge.
        let edge = tile.top - 1
        // How high the tile is at rest, column by column. In the reading after, its pool is a closed track (S-35), whose joints
        // fill the rounded corners a moving tile keeps; so near an edge it is measured on slot-6 of the reading before, the
        // same tile in the same line of a pool that was open.
        let sixth = try #require(try before.tiles(held).filter { abs($0.top - tile.top) <= 1 }.max { $0.left < $1.left })
        // Since S-37 a tile's width is not whole points, so slot-5 and slot-6 are drawn a different fraction of a pixel wide: a
        // column near an edge is matched on slot-6 at the same distance from that same edge.
        func whole(_ column: Int) throws -> Int {
            let nearLeft = column - tile.left <= Int(SlotTile.corner) + 1, nearRight = tile.right - column <= Int(SlotTile.corner) + 1
            let matched = nearLeft ? sixth.left + column - tile.left : nearRight ? sixth.right - (tile.right - column) : column
            return try filled(nearLeft || nearRight ? before : after, x: matched, from: edge, through: tile.bottom + 1, held)
        }
        let middle = (tile.left + tile.right) / 2
        for column in [x, middle, tile.right - 3] {
            // Since S-36 the label is body text and crosses the tile's middle at rest: there a tile at rest is as high as its patch.
            let whole = column == middle ? tile.high : try whole(column)
            let high = try filled(midway, x: column, from: edge, through: tile.bottom + 1, held)
            #expect(about(high, SlotTile.fillFraction(0.5), of: whole) && high < whole - 4, Comment(rawValue: "\(column) \(high) \(whole)"))
            // Its upper edge is still the free tile's outline, as the reading before drew it.
            let upperEdge = try away(midway, column, edge, try before.colour(column, edge))
            #expect(upperEdge <= 1, Comment(rawValue: "\(column) \(upperEdge)"))
        }
        // No word is drawn yet: the filled part is one colour and so is the hollow part.
        for row in (tile.top + 2)...(tile.bottom - 2) {
            let first = try midway.colour(x, row)
            let marked = try stride(from: tile.left + 3, through: tile.right - 3, by: 1).filter { try away(midway, $0, row, first) > 1 }
            #expect(marked.isEmpty, Comment(rawValue: "\(row) \(marked)"))
        }
        // Every other tile is where it was and as it was: only the place that changed moves, and the gaps of its pool, which
        // close with it (S-35). Above and below its line, and inside each of the four tiles before it, nothing differs, but
        // for the headline above: its count went from 5 to 6, so midway its digit rolls (S-58). What differs above the line
        // is one digit of the numeral, in columns where the two readings drew different figures; mid-roll the digit runs a few
        // rows past the still figure's, within one numeral's line.
        let line = (top: tile.top - 2, bottom: tile.bottom + 2)
        let rolled = try apartBox(midway, after, wide: tile.left - 2, high: line.top)
        let figures = try #require(try apartBox(before, after, wide: tile.left - 2, high: line.top))
        #expect(rolled.map { box in
            // Since S-116 the numeral is 36 points (D-52), where it was 26: its line, and the roll within it, is ten points taller.
            box.bottom - box.top < 36 + 10 && box.right - box.left < 30
                && box.left >= figures.left && box.right <= figures.right && box.top <= figures.bottom && box.bottom >= figures.top
        } ?? false, Comment(rawValue: "\(String(describing: rolled)) \(figures)"))
        #expect(try largestStep(midway, from: (0, line.bottom), after, at: (0, line.bottom), wide: tile.left - 2, high: 760 - line.bottom) <= 1)
        let track = try #require(try after.tiles(held).first { abs($0.top - tile.top) <= 1 })
        for before in split(track, into: 6).prefix(4) {
            let inner = (x: before.left + Int(SlotTile.corner) + 1, y: before.top)
            let apart = try largestStep(midway, from: inner, after, at: inner, wide: before.wide - 2 * Int(SlotTile.corner) - 2, high: before.high)
            #expect(apart <= 1, Comment(rawValue: "\(before) \(apart)"))
        }
        // While the gaps close, the four tiles before it stand apart, each whole with the part of the gap it has closed.
        let apartNow = try midway.tiles(held).filter { abs($0.top - tile.top) <= 1 && $0.high >= Int(SlotTile.height) - 1 && $0.left < tile.left - 10 }
        #expect(apartNow.count == 4 && apartNow.allSatisfy { $0.wide <= tile.wide + Int(SlotTile.spacing) + 1 }, Comment(rawValue: "\(apartNow)"))

        // Frame by frame it rises, and it ends full with its label: the strip the demonstration makes.
        let strip = try NativeCapture.strip(overview(full), appearance: .dark, points: PoolMotion.points(to: .rest, frames: 5), changes: changes, layout: .track)
        Attachment.record(Attachment(strip, named: "slot-fill-strip-five-dark.png"))
        let frames = try Capture(strip), band = Int(MotionStripMetrics.labelHeight)
        #expect(frames.width == 5 * 1100 && frames.height == 760 + band)
        let heights = try (0..<5).map { try filled(frames, x: $0 * 1100 + x, from: band + edge, through: band + tile.bottom + 1, held) }
        let fullHigh = try filled(after, x: x, from: edge, through: tile.bottom + 1, held), openHigh = try whole(x)
        let rising = (0..<5).map { SlotTile.fillFraction(Double($0) / 4) }
        #expect(heights.first == 0 && heights.last == fullHigh && zip(heights, heights.dropFirst()).allSatisfy { $0 < $1 }, Comment(rawValue: "\(heights)"))
        #expect(zip(heights, rising).allSatisfy { about($0, $1, of: openHigh) }, Comment(rawValue: "\(heights) \(openHigh) \(fullHigh)"))
        // Empty at the start: the hollow outline and nothing in it.
        let emptyEdge = try away(frames, x, band + edge, try before.colour(x, edge)), emptyInside = try away(frames, x, band + lower, behind)
        #expect(emptyEdge <= 1 && emptyInside <= 1, Comment(rawValue: "\(emptyEdge) \(emptyInside)"))
        // The label is only in the later frames: across the filled part, the third frame is one colour and the last is not.
        func written(_ frame: Int) throws -> Int {
            try stride(from: tile.left + 3, through: tile.right - 3, by: 1).filter { column in
                try ((tile.top + 14)...(tile.bottom - 3)).contains { try away(frames, frame * 1100 + column, band + $0, held) > 1 }
            }.count
        }
        let midwayWords = try written(2), lastWords = try written(4)
        #expect(midwayWords == 0 && lastWords > 10, Comment(rawValue: "\(midwayWords) \(lastWords)"))
        // The last frame is the plain capture of the later reading.
        #expect(try largestStep(frames, from: (4 * 1100, band), after, wide: 1100, high: 760) <= 1)

        // A holder nothing confirms that arrives fills in its own colour, not the held one.
        let unconfirmed = try #require(Palette.unconfirmed.value(in: .dark))
        let was = shown([pool([claim("ios-1", "job")], id: "ui-gate-ios", slots: ["ios-1", "ios-2"], free: 1)])
        let now = shown([pool([claim("ios-1", "job"), claim("ios-2", "ghost", confirmed: false)], id: "ui-gate-ios")])
        let arrived = PoolMotion.changes(from: was, to: now)
        #expect(arrived == Changes(filled: [PoolMotion.Place(pool: "ui-gate-ios", place: "ios-2")], drained: []))
        let ghost = try #require(try Capture(NativeCapture.png(overview(now), appearance: .dark, layout: .track)).tiles(unconfirmed).first)
        let arriving = try Capture(NativeCapture.png(overview(now), appearance: .dark, point: at(0.5), changes: arrived, layout: .track))
        let ghostWhole = try filled(try Capture(NativeCapture.png(overview(now), appearance: .dark, layout: .track)), x: ghost.left + 3, from: ghost.top - 1, through: ghost.bottom + 1, unconfirmed)
        let ghostHigh = try filled(arriving, x: ghost.left + 3, from: ghost.top - 1, through: ghost.bottom + 1, unconfirmed)
        let ghostLower = try away(arriving, ghost.left + 3, ghost.bottom - 3, unconfirmed)
        let ghostInHeld = try filled(arriving, x: ghost.left + 3, from: ghost.top, through: ghost.bottom, held)
        #expect(about(ghostHigh, SlotTile.fillFraction(0.5), of: ghostWhole) && ghostLower <= 1 && ghostInHeld == 0, Comment(rawValue: "\(ghostHigh) \(ghostLower) \(ghostInHeld)"))
        // The confirmed holder beside it did not move.
        let confirmed = try arriving.tiles(held).count
        #expect(confirmed == 1)
    }

    @Test func theEndOfATravelIsTheTileAsItIsAlwaysDrawnAndADrainEndsInTheHollowFreeTile() throws {
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        let taken = PoolMotion.changes(from: partial, to: full), released = PoolMotion.changes(from: full, to: partial)
        #expect(released == Changes(filled: [], drained: [PoolMotion.Place(pool: "numbered", place: "slot-5")]))
        // The frame at the end of a change is the plain capture of the later reading, in both appearances and both directions.
        for appearance in CaptureAppearance.allCases {
            for (reading, changes) in [(full, taken), (partial, released)] {
                let plain = try Capture(NativeCapture.png(overview(reading), appearance: appearance, layout: .track))
                let end = try Capture(NativeCapture.png(overview(reading), appearance: appearance, point: at(1), changes: changes, layout: .track))
                let apart = try largestStep(end, plain, wide: 1100, high: 760)
                #expect(apart <= 1, Comment(rawValue: "\(appearance) \(changes) \(apart)"))
            }
        }
        // So what the tile says at the end is what it always says: a state is in its words and its symbol, never only in the movement.
        let filledTile = SlotTile.contents(full.pools[0])[4], drainedTile = SlotTile.contents(partial.pools[0])[4]
        #expect(SlotTile.travel(filledTile, taken) == .fill && filledTile.state == .held && filledTile.title == "harbour-ios")
        #expect(filledTile.status == "simulator reserved · 40 min" && filledTile.spoken == "slot-5, verify-app.sh harbour-ios (simulator reserved), 40 min")
        // Five tickets wait for the pool it drains in, so it ends as the free tile marked as waste (S-33).
        #expect(SlotTile.travel(drainedTile, released) == .drain && drainedTile.state == .free && drainedTile.symbol == ResourceRows.wasteSymbol)
        #expect(drainedTile.status == "Free while 5 wait" && drainedTile.spoken == "slot-5, Free while 5 wait" && drainedTile.wasted)

        // A drain, frame by frame: full of the held colour, part-filled midway, and hollow with its words at the end.
        let held = try #require(Palette.held.value(in: .dark)), outline = try #require(Palette.waste.value(in: .dark))
        let tile = try fifth(try Capture(NativeCapture.png(overview(full), appearance: .dark, layout: .track)), held)
        let x = tile.left + 3
        let strip = try NativeCapture.strip(overview(partial), appearance: .dark, points: PoolMotion.points(to: .rest, frames: 5), changes: released, layout: .track)
        Attachment.record(Attachment(strip, named: "slot-drain-strip-five-dark.png"))
        let frames = try Capture(strip), band = Int(MotionStripMetrics.labelHeight)
        let heights = try (0..<5).map { try filled(frames, x: $0 * 1100 + x, from: band + tile.top - 1, through: band + tile.bottom + 1, held) }
        // How high a held tile at rest is at that column, on slot-6 of the reading in which the pool is open: in the full reading
        // the pool is a closed track (S-35), whose joints fill the rounded corners a moving tile keeps.
        let open = try Capture(NativeCapture.png(overview(partial), appearance: .dark, layout: .track))
        let sixth = try #require(try open.tiles(held).filter { abs($0.top - tile.top) <= 1 }.max { $0.left < $1.left })
        let whole = try filled(open, x: sixth.left + 3, from: tile.top - 1, through: tile.bottom + 1, held)
        let falling = (0..<5).map { SlotTile.drainFraction(Double($0) / 4) }
        // Full at the start (its blended lower edge is drawn over the hollow outline, so up to two rows short), empty at the end, falling between.
        #expect(heights.last == 0 && zip(heights, heights.dropFirst()).allSatisfy { $0 >= $1 } && heights[1] > heights[3], Comment(rawValue: "\(heights)"))
        #expect(zip(heights, falling).allSatisfy { about($0, $1, of: whole) } && heights[2] > 0 && heights[2] < whole - 4, Comment(rawValue: "\(heights) \(whole)"))
        // The last frame is the plain capture of the reading in which the place is free, and its outline is the free tile's,
        // in the waste role while work waits for the pool (S-33).
        let plain = try Capture(NativeCapture.png(overview(partial), appearance: .dark, layout: .track))
        let lastApart = try largestStep(frames, from: (4 * 1100, band), plain, wide: 1100, high: 760)
        let freeEdge = try away(plain, x + 20, tile.top, outline)
        #expect(lastApart <= 1 && freeEdge <= 1, Comment(rawValue: "\(lastApart) \(freeEdge)"))
        // The free tile's words are there at the end and not at the start: the first frame's tile is one colour inside.
        func written(_ frame: Int, on ground: Palette.Value) throws -> Int {
            try stride(from: tile.left + 3, through: tile.right - 3, by: 1).filter { column in
                try ((tile.top + 3)...(tile.bottom - 3)).contains { try away(frames, frame * 1100 + column, band + $0, ground) > 1 }
            }.count
        }
        let behind = try plain.colour(x, tile.top + 2)
        let firstWords = try written(0, on: held), lastWords = try written(4, on: behind)
        #expect(firstWords == 0 && lastWords > 10, Comment(rawValue: "\(firstWords) \(lastWords)"))

        // The window's own drive draws the frame a capture draws at the same progress: one function, two callers.
        let moving = SlotTile(content: filledTile).environment(\.poolChanges, taken)
        for progress in [0.0, 0.25, 0.5, 0.75] {
            let captured = try drawn(moving.environment(\.motionPoint, at(progress)), width: 92)
            let driven = try drawn(SlotFace(content: filledTile, travel: .fill, given: 1, target: 3, position: 2 + progress), width: 92)
            #expect(captured.width == 92 && captured.height == Int(SlotTile.height) && driven.width == 92 && driven.height == captured.height)
            let apart = try largestStep(driven, captured, wide: 92, high: Int(SlotTile.height))
            #expect(apart <= 1, Comment(rawValue: "\(progress) \(apart)"))
        }
        // At the end of the drive, and with no travel at all, it is the tile as it is always drawn; midway it is not.
        let rest = try drawn(SlotTile(content: filledTile), width: 92)
        func apart<Other: View>(_ view: Other, _ other: Capture) throws -> Int { try largestStep(try drawn(view, width: 92), other, wide: 92, high: Int(SlotTile.height)) }
        let driveEnded = try apart(SlotFace(content: filledTile, travel: .fill, given: 1, target: 3, position: 3), rest)
        let noTravel = try apart(SlotFace(content: filledTile, travel: nil, given: 0.5, target: 0, position: 0), rest)
        let captureEnded = try apart(moving.environment(\.motionPoint, at(1)), rest)
        let captureMidway = try apart(moving.environment(\.motionPoint, at(0.5)), rest)
        #expect(driveEnded <= 1 && noTravel <= 1 && captureEnded <= 1 && captureMidway > 20, Comment(rawValue: "\(driveEnded) \(noTravel) \(captureEnded) \(captureMidway)"))
        // A tile whose place did not change is at rest at every point.
        let first = SlotTile.contents(full.pools[0])[0]
        let unmoved = try apart(SlotTile(content: first).environment(\.poolChanges, taken).environment(\.motionPoint, at(0.5)), try drawn(SlotTile(content: first), width: 92))
        #expect(unmoved <= 1 && SlotTile.travel(first, taken) == nil)
        // A drained tile driven by the window is the capture's too, and midway it is not yet the free tile.
        let leaving = SlotTile(content: drainedTile).environment(\.poolChanges, released).environment(\.motionPoint, at(0.5))
        let drivenOut = SlotFace(content: drainedTile, travel: .drain, given: 1, target: 1, position: 0.5)
        let sameDrain = try apart(drivenOut, try drawn(leaving, width: 92)), notYetFree = try apart(drivenOut, try drawn(SlotTile(content: drainedTile), width: 92))
        #expect(sameDrain <= 1 && notYetFree > 20, Comment(rawValue: "\(sameDrain) \(notYetFree)"))
    }

    @Test func aReadingDeliveredTwiceMovesATileOnceAndAPoolThatWasNotReadMovesNone() async throws {
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        /// Every tile the pair of readings moves, as pool, place and direction.
        func travels(_ content: ResourceRowsContent?, _ changes: Changes) -> [String] {
            (content?.pools ?? []).flatMap { SlotTile.contents($0) }.compactMap { tile in
                SlotTile.travel(tile, changes).map { "\(tile.pool) \(tile.id) \($0)" }
            }
        }
        // The window's own model, read five times: free, taken, the same again, released, the same again.
        let model = ServiceModel(connection: ServiceConnection(endpoint: Readings([partial, full, full, partial, partial])))
        var seen: [[String]] = [], told: [SlotTile.Travel?] = []
        for _ in 0..<5 {
            await model.refresh()
            seen.append(travels(model.content.resources, model.changes))
            let tiles = SlotTile.contents(try #require(model.content.resources).pools[0])
            told.append(SlotTile.travel(tiles[4], model.changes))
        }
        #expect(seen == [[], ["numbered slot-5 fill"], [], ["numbered slot-5 drain"], []])
        // What slot-5's tile is shown, read by read, and whether each step starts a travel: one fill and one drain, each once.
        #expect(told == [nil, .fill, nil, .drain, nil])
        #expect(zip(told, told.dropFirst()).map { SlotTile.starts(from: $0, to: $1) } == [true, false, true, false])
        // A travel starts when a change appears or turns into the other, and never when it goes or stays.
        #expect(SlotTile.starts(from: nil, to: .fill) && SlotTile.starts(from: nil, to: .drain) && SlotTile.starts(from: .fill, to: .drain))
        #expect(!SlotTile.starts(from: .fill, to: nil) && !SlotTile.starts(from: nil, to: nil) && !SlotTile.starts(from: .fill, to: .fill))

        // A pool that was not read moves nothing: an earlier read that was kept is compared with nothing.
        let kept = full.lastKnown(reason: "adapterFailed", ageSeconds: 90)
        #expect(PoolMotion.changes(from: partial, to: kept) == .none && travels(kept, PoolMotion.changes(from: partial, to: kept)).isEmpty)
        #expect(PoolMotion.changes(from: kept, to: full) == .none)
        let plain = try Capture(NativeCapture.png(overview(kept), appearance: .dark))
        let midway = try Capture(NativeCapture.png(overview(kept), appearance: .dark, point: at(0.5), changes: PoolMotion.changes(from: partial, to: kept)))
        let keptApart = try largestStep(midway, plain, wide: 1100, high: 760)
        #expect(keptApart <= 1)
        // A place that is not read never moves, whatever it is told changed.
        let slot = PoolMotion.Place(pool: "numbered", place: "slot-5")
        let both = Changes(filled: [slot], drained: [slot])
        let unread = SlotTile.contents(partial.lastKnown(reason: "adapterFailed", ageSeconds: 90).pools[0])[4]
        #expect(unread.state == .unread && SlotTile.travel(unread, both) == nil)
        // A change that does not agree with what the reading shows moves nothing: a free place did not fill, a held one did not drain.
        let free = SlotTile.contents(partial.pools[0])[4], heldTile = SlotTile.contents(full.pools[0])[4]
        #expect(SlotTile.travel(free, Changes(filled: [slot], drained: [])) == nil && SlotTile.travel(heldTile, Changes(filled: [], drained: [slot])) == nil)
        // A holder replaced in one place is both a drain and a fill of it: the tile shows the new holder arriving.
        #expect(SlotTile.travel(heldTile, both) == .fill && SlotTile.travel(free, both) == .drain)
        // The same slot name in another pool is another place, and no change at all is no travel.
        #expect(SlotTile.travel(heldTile, Changes(filled: [PoolMotion.Place(pool: "gate", place: "slot-5")], drained: [])) == nil)
        #expect(SlotTile.travel(heldTile, .none) == nil && SlotTile.travel(free, .none) == nil)
        // Every tile knows its pool, which a change names beside the place.
        for pool in full.pools { #expect(SlotTile.contents(pool).allSatisfy { $0.pool == pool.id }) }
        // A holder nothing confirms that arrives is a fill too.
        let ghost = SlotTile.content(Place(id: "ios-2", state: .unconfirmed), in: pool([claim("ios-2", "ghost", confirmed: false)], id: "ui-gate-ios"))
        #expect(SlotTile.travel(ghost, Changes(filled: [PoolMotion.Place(pool: "ui-gate-ios", place: "ios-2")], drained: [])) == .fill)
    }

    @Test func aTravelAddsNoString() throws {
        // The words on a tile are the same words whether or not it is moving: a travel is drawn, never worded.
        let source = try String(contentsOf: repository.appendingPathComponent("Apps/Control/SlotTile.swift"), encoding: .utf8)
        let keys = Set(source.matches(of: try Regex(#""pools\.[a-z.]+""#)).map { String(source[$0.range]).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) })
        #expect(keys == ["pools.tile.unconfirmed", "pools.tile.free", "pools.tile.unread", "pools.claim.exclusive", "pools.claim.unlabelled", "pools.claim.unknown"])
        // A direction's name is the code's: no language's catalog holds it.
        for language in languages {
            for name in ["fill", "drain", "travel"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: name, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + name))
            }
        }
    }

    // MARK: Ticket travel (S-56)

    /// The admission fixtures as two reads of the service: `pools-partial.json` before, `pools-admitted.json` now (S-55).
    private func admittedPair() throws -> (before: ResourceReading, now: ResourceReading, changes: Changes) {
        let partial = try reading("pools-partial.json"), admitted = try reading("pools-admitted.json")
        let before = ResourceReading(resources: partial.pools, queues: partial.queues)
        let now = ResourceReading(resources: admitted.pools, queues: admitted.queues)
        return (before, now, PoolMotion.changes(from: before, to: now))
    }
    /// How the ghosts behind the numbered pool move between two readings, as the overview draws them.
    private func numberedMotion(_ now: ResourceReading, _ changes: Changes) throws -> SlotTile.GhostMotion? {
        let pool = try #require(now.resources.pools.first { $0.id == "numbered" })
        let waits = ResourceRows.waits(now.queues)
        return ResourceRows.ghostMotion(pool, tiles: SlotTile.contents(pool, waits: waits), ghosts: ResourceRows.ghosts(pool, waits: waits),
                                        waits: waits, changes: changes)
    }
    private let admittedTicket = "1796760798-0086606"
    /// A row's tiles laid out as the overview lays the numbered pool's: six to a line, 88 wide, 4 apart, a tile's height a line.
    private func gridCells(_ count: Int) -> [Int: CGRect] {
        Dictionary(uniqueKeysWithValues: (0..<count).map { index in
            (index, CGRect(x: CGFloat(index % 6) * 92, y: CGFloat(index / 6) * (SlotTile.height + SlotTile.spacing), width: 88, height: SlotTile.height))
        })
    }
    /// The first ghost behind the numbered pool in a dark overview: the leftmost on the line under its places.
    private func firstGhost(_ capture: Capture, under place: Capture.Patch) throws -> Capture.Patch? {
        try ghostsDrawn(capture, .dark).filter { $0.top > place.bottom && $0.top < place.bottom + Int(SlotTile.height) }.min { $0.left < $1.left }
    }
    private func travels(_ mover: SlotTile.GhostMotion.Mover) -> Bool {
        guard case .place = mover.goal else { return false }
        return true
    }
    private func centre(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    private func centre(_ patch: Capture.Patch) -> CGPoint { CGPoint(x: Double(patch.left + patch.right) / 2, y: Double(patch.top + patch.bottom) / 2) }
    private func strictlyBetween(_ point: CGPoint, _ one: CGPoint, _ other: CGPoint) -> Bool {
        func inside(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> Bool { value > min(low, high) && value < max(low, high) }
        return inside(point.x, one.x, other.x) && inside(point.y, one.y, other.y)
    }

    @Test func midwayTheAdmittedTicketsGhostIsBetweenWhereItWaitedAndSlot5() throws {
        let pair = try admittedPair()
        #expect(pair.changes.admissions == [PoolMotion.Admission(ticket: admittedTicket, pool: "numbered", place: "slot-5")])
        // The admitted ticket leaves the first place behind the pool for slot-5, the fifth place; the four behind it close up by one.
        let motion = try #require(try numberedMotion(pair.now, pair.changes))
        let rest = ["1796760628-0086607", "1796759628-0086608", "1796760178-0086610", "1796760818-0999998"]
        #expect(motion.movers.map(\.ghost.id) == [admittedTicket] + rest)
        #expect(motion.movers.map(\.from) == [0, 1, 2, 3, 4])
        #expect(motion.movers.map(\.goal) == [.place("slot-5"), .ghost(0), .ghost(1), .ghost(2), .ghost(3)])
        #expect(motion.hidden == Set(rest))
        // The ticket on its way is drawn over those that still wait.
        #expect(motion.drawn.map(\.ghost.id) == rest + [admittedTicket])
        // Its frame is a pure function of the progress between the ghost's frame and the slot's: the ghost's at 0, the slot's
        // at 1, and at 0.5 its centre strictly between the two.
        let pool = try #require(pair.now.resources.pools.first { $0.id == "numbered" })
        let tiles = SlotTile.contents(pool), cells = gridCells(12)
        let ghostCell = try #require(cells[6]), slotCell = try #require(cells[4])
        #expect(SlotTile.travelFrame(motion.movers[0], places: tiles, cells: cells, progress: 0) == ghostCell)
        #expect(SlotTile.travelFrame(motion.movers[0], places: tiles, cells: cells, progress: 1) == slotCell)
        let midway = try #require(SlotTile.travelFrame(motion.movers[0], places: tiles, cells: cells, progress: 0.5))
        #expect(strictlyBetween(centre(midway), centre(ghostCell), centre(slotCell)), Comment(rawValue: "\(midway)"))
        // It is whole midway and gone on arrival, giving way to the slot's own words as they come in.
        #expect(SlotTile.travelOpacity(.place("slot-5"), 0.5) == 1 && SlotTile.travelOpacity(.place("slot-5"), 1) == 0)
        // The last of the four leaves a place the reading now has no tile for: the next one along its line.
        #expect(SlotTile.cell(10, in: gridCells(10)) == CGRect(x: 4 * 92, y: SlotTile.height + SlotTile.spacing, width: 88, height: SlotTile.height))

        // Drawn, dark, in the track capture's rows (since S-117 the board's row draws no ghosts): midway one ghost stands strictly between the first ghost of the reading before and slot-5 of the reading now.
        let content = overview(pair.now.resources, queues: pair.now.queues)
        let before = try Capture(NativeCapture.png(overview(pair.before.resources, queues: pair.before.queues), appearance: .dark, size: poolsColumn, layout: .track))
        let after = try Capture(NativeCapture.png(content, appearance: .dark, size: poolsColumn, layout: .track))
        let held = try #require(Palette.held.value(in: .dark))
        let slot5 = try fifth(after, held)
        let waited = try #require(try firstGhost(before, under: slot5))
        let frame = try Capture(NativeCapture.png(content, appearance: .dark, point: at(0.5), changes: pair.changes, size: poolsColumn, layout: .track))
        let found = try ghostsDrawn(frame, .dark)
        #expect(found.contains { strictlyBetween(centre($0), centre(waited), centre(slot5)) }, Comment(rawValue: "\(waited) \(slot5) \(found)"))
        // It arrives as the slot fills (S-30): midway slot-5's lower part is the held colour and its upper part is not yet.
        let lower = try away(frame, slot5.left + 3, slot5.bottom - 3, held), upper = try away(frame, slot5.left + 3, slot5.top + 3, held)
        #expect(lower <= 1 && upper > 20, Comment(rawValue: "\(lower) \(upper)"))
        // The demonstration: five frames from the reading before to the reading now.
        let strip = try NativeCapture.strip(content, appearance: .dark, points: PoolMotion.points(to: .rest, frames: 5), changes: pair.changes, size: poolsColumn, layout: .track)
        Attachment.record(Attachment(strip, named: "ticket-travel-strip-five-dark.png"))
    }

    @Test func atTheEndTheFrameIsThePlainCaptureOfTheLaterReading() throws {
        let pair = try admittedPair()
        let content = overview(pair.now.resources, queues: pair.now.queues)
        for appearance in CaptureAppearance.allCases {
            let plain = try Capture(NativeCapture.png(content, appearance: appearance, layout: .track))
            let end = try Capture(NativeCapture.png(content, appearance: appearance, point: at(1), changes: pair.changes, layout: .track))
            let apart = try largestStep(end, plain, wide: 1100, high: 760)
            #expect(apart <= 1, Comment(rawValue: "\(appearance) \(apart)"))
            // Midway it is not: something is in mid-air.
            let midway = try Capture(NativeCapture.png(content, appearance: appearance, point: at(0.5), changes: pair.changes, layout: .track))
            #expect(try largestStep(midway, plain, wide: 1100, high: 760) > 20)
        }
        // The last frame of a strip is the same picture: slot-5 held and labelled, one ghost fewer, nothing in mid-air.
        let strip = try Capture(NativeCapture.strip(content, appearance: .dark, points: PoolMotion.points(to: .rest, frames: 5), changes: pair.changes, layout: .track))
        let plain = try Capture(NativeCapture.png(content, appearance: .dark, layout: .track))
        let lastApart = try largestStep(strip, from: (4 * 1100, Int(MotionStripMetrics.labelHeight)), plain, wide: 1100, high: 760)
        #expect(lastApart <= 1, Comment(rawValue: "\(lastApart)"))
        let before = try Capture(NativeCapture.png(overview(pair.before.resources, queues: pair.before.queues), appearance: .dark, layout: .track))
        #expect(try ghostsDrawn(plain, .dark).count == ghostsDrawn(before, .dark).count - 1)
    }

    @Test func aFillThatIsNotAnAdmissionDrawsNoTravellingTile() throws {
        // pools-full.json fills slot-5 with a process no ticket had: the same five tickets wait in both readings.
        let partial = try reading("pools-partial.json"), full = try reading("pools-full.json")
        let before = ResourceReading(resources: partial.pools, queues: partial.queues), now = ResourceReading(resources: full.pools, queues: full.queues)
        let changes = PoolMotion.changes(from: before, to: now)
        #expect(changes.filled == [PoolMotion.Place(pool: "numbered", place: "slot-5")] && changes.admissions.isEmpty && changes.waitedBefore != nil)
        #expect(try numberedMotion(now, changes) == nil)
        // Midway it is the fill in place and nothing else (S-30): the same frame as the pools alone draw.
        let content = overview(full.pools, queues: full.queues)
        let travel = try Capture(NativeCapture.png(content, appearance: .dark, point: at(0.5), changes: changes))
        let fillOnly = try Capture(NativeCapture.png(content, appearance: .dark, point: at(0.5), changes: PoolMotion.changes(from: partial.pools, to: full.pools)))
        #expect(try largestStep(travel, fillOnly, wide: 1100, high: 760) <= 1)
        // Whatever else moves behind a pool, only a ticket the readings tie to a place goes to one.
        let pair = try admittedPair()
        var fills = pair.changes
        fills.admissions = []
        let unmatched = try #require(try numberedMotion(pair.now, fills))
        #expect(!unmatched.movers.contains(where: travels))
    }

    @Test func aVanishedTicketWithNoAdmissionFadesWhereItStoodAndNeverMovesTowardASlot() throws {
        // The admission fixtures with slot-5's holder tied to no ticket: the first ticket is gone with nothing to say where.
        let pair = try admittedPair()
        var unmatched = pair.changes
        unmatched.admissions = []
        let motion = try #require(try numberedMotion(pair.now, unmatched))
        let gone = try #require(motion.movers.first { $0.ghost.id == admittedTicket })
        #expect(gone.goal == .fades && gone.from == 0)
        let pool = try #require(pair.now.resources.pools.first { $0.id == "numbered" })
        let tiles = SlotTile.contents(pool), cells = gridCells(12)
        for progress in [0.0, 0.25, 0.5, 0.75, 1.0] {
            #expect(SlotTile.travelFrame(gone, places: tiles, cells: cells, progress: progress) == cells[6], Comment(rawValue: "\(progress)"))
        }
        // It fades: whole at the start, fainter as the slot fills, gone at the end.
        let faint = [0.0, 0.25, 0.5, 0.75, 1.0].map { SlotTile.travelOpacity(.fades, $0) }
        #expect(faint.first == 1 && faint.last == 0 && zip(faint, faint.dropFirst()).allSatisfy { $0 > $1 }, Comment(rawValue: "\(faint)"))
        // A ticket that left a pool with no ghosts drawn behind it moves nothing at all.
        #expect(ResourceRows.ghostMotion(pool, tiles: tiles, ghosts: [], waits: nil, changes: unmatched) == nil)
        // Drawn, midway nothing stands between where it waited and slot-5.
        let content = overview(pair.now.resources, queues: pair.now.queues)
        let before = try Capture(NativeCapture.png(overview(pair.before.resources, queues: pair.before.queues), appearance: .dark, layout: .track))
        let held = try #require(Palette.held.value(in: .dark))
        let slot5 = try fifth(try Capture(NativeCapture.png(content, appearance: .dark, layout: .track)), held)
        let waited = try #require(try firstGhost(before, under: slot5))
        let frame = try Capture(NativeCapture.png(content, appearance: .dark, point: at(0.5), changes: unmatched, layout: .track))
        let found = try ghostsDrawn(frame, .dark)
        #expect(!found.contains { strictlyBetween(centre($0), centre(waited), centre(slot5)) }, Comment(rawValue: "\(found)"))
    }

    @Test func twoAdmissionsGoToTwoSlotsAndTheRestEndWhereTheLaterReadingPutsThem() throws {
        // Two free places taken by the first two of three tickets; the third closes up to the front.
        let row = pool([claim("slot-1", "one"), claim("slot-2", "two")], slots: ["slot-1", "slot-2"])
        let tiles = SlotTile.contents(row)
        let before = ResourceRows.ghosts(row, waits: [wait("t1"), wait("t2"), wait("t3")]), now = ResourceRows.ghosts(row, waits: [wait("t3")])
        let admissions = [PoolMotion.Admission(ticket: "t1", pool: "numbered", place: "slot-1"),
                          PoolMotion.Admission(ticket: "t2", pool: "numbered", place: "slot-2")]
        let admitted = Dictionary(uniqueKeysWithValues: before.prefix(2).map { ($0.id, $0) })
        let motion = try #require(SlotTile.ghostMotion(places: tiles, before: before, now: now, admitted: admitted, admissions: admissions))
        #expect(motion.movers.map(\.goal) == [.place("slot-1"), .place("slot-2"), .ghost(0)] && motion.movers.map(\.from) == [0, 1, 2])
        // Each to its own slot, and the third, at the end, exactly where the later reading draws it.
        let cells = gridCells(6)
        let ends = motion.movers.compactMap { SlotTile.travelFrame($0, places: tiles, cells: cells, progress: 1) }
        #expect(ends == [cells[0], cells[1], cells[2]] && Set(ends.prefix(2).map(\.minX)).count == 2)
        // Drawn: at the end the row is the later reading's row, and midway it is not.
        let later = SlotTileRows(tiles: tiles, ghosts: now)
        let moving = SlotTileRows(tiles: tiles, ghosts: now, motion: motion)
        let plain = try drawn(later, width: 588)
        let end = try drawn(moving.environment(\.motionPoint, at(1)), width: 588)
        let midway = try drawn(moving.environment(\.motionPoint, at(0.5)), width: 588)
        #expect(end.height == plain.height && midway.height == plain.height)
        #expect(try largestStep(end, plain, wide: 588, high: plain.height) <= 1 && largestStep(midway, plain, wide: 588, high: plain.height) > 20)
        // A ticket counted in "+N more" emerges from that tile: seven waited, the sixth is admitted.
        let seven = (1...7).map { wait("w\($0)") }
        let folded = ResourceRows.ghosts(row, waits: seven), left = ResourceRows.ghosts(row, waits: seven.filter { $0.id != "w6" })
        let sixth = try #require(ResourceRows.ghosts(row, waits: [seven[5]]).first)
        let emerging = try #require(SlotTile.ghostMotion(places: tiles, before: folded, now: left, admitted: ["w6": sixth],
                                                         admissions: [PoolMotion.Admission(ticket: "w6", pool: "numbered", place: "slot-1")]))
        #expect(folded[SlotTile.mostGhosts].kind == .more && emerging.movers == [.init(ghost: sixth, from: SlotTile.mostGhosts, goal: .place("slot-1"))])
        // A ticket admitted to a place of another pool, or with no ghost to leave, goes nowhere.
        #expect(SlotTile.ghostMotion(places: tiles, before: folded, now: folded, admitted: ["w6": sixth],
                                     admissions: [PoolMotion.Admission(ticket: "w6", pool: "gate", place: "slot-1")]) == nil)
        #expect(SlotTile.ghostMotion(places: tiles, before: [], now: [], admitted: admitted, admissions: admissions) == nil)
    }

    @Test func theWindowsPairNamesTheAdmissionAndATravelAddsNoString() async throws {
        // The window's own model, given the pools and the waits of each read, names the admission a capture names.
        let pair = try admittedPair()
        let model = ServiceModel(connection: ServiceConnection(endpoint: Readings(readings: [pair.before, pair.now, pair.now])))
        await model.refresh()
        #expect(model.changes.admissions.isEmpty)
        await model.refresh()
        #expect(model.changes == pair.changes && model.changes.waitedBefore?.map(\.id) == pair.before.queues.waits.map(\.id))
        let motion = try numberedMotion(pair.now, model.changes), captured = try numberedMotion(pair.now, pair.changes)
        #expect(motion == captured && motion != nil)
        // The same reading delivered again moves nothing behind the pool.
        await model.refresh()
        let again = try numberedMotion(pair.now, model.changes)
        #expect(model.changes == .none && again == nil)
        // Every moving ghost is a ghost one of the two readings draws: its words are theirs, and none is added.
        let pool = try #require(pair.now.resources.pools.first { $0.id == "numbered" })
        let drawnGhosts = ResourceRows.ghosts(pool, waits: pair.before.queues.waits) + ResourceRows.ghosts(pool, waits: pair.now.queues.waits)
        #expect(try #require(motion).movers.allSatisfy { drawnGhosts.contains($0.ghost) })
        let source = try String(contentsOf: repository.appendingPathComponent("Apps/Control/SlotTile.swift"), encoding: .utf8)
        let start = try #require(source.range(of: "// MARK: Ticket travel (S-56)"))
        let end = try #require(source.range(of: "// MARK: Resting on a tile (S-63)", range: start.upperBound..<source.endIndex))
        let section = source[start.upperBound..<end.lowerBound]
        #expect(!section.isEmpty && !section.contains("PreviewStrings") && !section.contains("Text("))
    }

    // MARK: Ghost tiles (S-32)

    @Test func fiveGhostsStandBehindTheNumberedRowInTheOwnersOrderAndOneBehindTheGates() throws {
        let full = try reading("pools-full.json")
        let waits = try #require(ResourceRows.waits(full.queues))
        let numbered = ResourceRows.ghosts(full.pools.pools[0], waits: waits)
        let tickets = ["1796760798-0086606", "1796760628-0086607", "1796759628-0086608", "1796760178-0086610", "1796760818-0999998"]
        // One ghost per ticket waiting for the numbered pool, keyed by the ticket and labelled with its name, in the
        // order the owner published them: the pool's own list of its waiters says the same.
        #expect(numbered.map(\.id) == tickets && full.report.pools[0].waits.tickets == tickets)
        #expect(numbered.allSatisfy { $0.kind == .ticket && $0.pool == "numbered" && $0.title == $0.id })
        // Never the order they arrived in: the longest waiting ticket is third in the owner's order, and stays third.
        let arrived = waits.filter { $0.pool == "numbered" }.sorted { ($0.ageSeconds ?? 0) > ($1.ageSeconds ?? 0) }.map(\.id)
        #expect(arrived != tickets && arrived.first == tickets[2])
        // The order handed is the order drawn, whatever it is.
        #expect(ResourceRows.ghosts(full.pools.pools[0], waits: Array(waits.reversed())).map(\.id) == Array(tickets.reversed()))
        // How long each has waited, neutral. A ticket its owner cannot vouch for keeps its place and says so.
        #expect(numbered.map(\.status) == ["30 s", "3 min", "20 min", "10 min", "10 s"])
        #expect(numbered.map(\.symbol) == ["hourglass", "hourglass", "hourglass", "hourglass", "questionmark.circle"])
        #expect(numbered[0].spoken == "1796760798-0086606, " + QueuesView.place(waits[0]) + ", 30 s")
        #expect(numbered[4].spoken.hasSuffix(", 10 s, ticket unreadable or its process is gone"))
        // One ghost behind the landing gates; none behind the render allowance, whose ticket waits for the numbered pool.
        #expect(ResourceRows.ghosts(full.pools.pools[1], waits: waits).map(\.id) == ["1796760778-0086611"])
        #expect(full.pools.pools[4].poolClass == "allowance" && ResourceRows.ghosts(full.pools.pools[4], waits: waits).isEmpty)
        // A ghost is keyed apart from a place, even one whose slot shares a ticket's name.
        let same = SlotTileRows.entries([SlotTile.Content(id: "x", pool: "numbered", state: .free, title: nil, titleIsIdentifier: true, symbol: nil, status: nil, spoken: "")],
                                        ResourceRows.ghosts(pool([]), waits: [wait("x")]))
        #expect(same.map(\.id) == ["place x", "ghost x"])

        // Drawn: the five stand in a line under the first five held tiles, column for column, and the gate's ghost
        // follows its two places on their line, as wide as they are.
        for appearance in [CaptureAppearance.dark, .light] {
            let png = try NativeCapture.png(overview(full.pools, queues: full.queues), appearance: appearance, size: poolsColumn, layout: .track)
            Attachment.record(Attachment(png, named: "ghost-tiles-full-\(appearance.rawValue).png"))
            let capture = try Capture(png)
            let held = try capture.tiles(try #require(Palette.held.value(in: appearance)))
            let ghosts = try ghostsDrawn(capture, appearance)
            let note = Comment(rawValue: "\(appearance) \(ghosts)")
            let tops = Set(held.map(\.top)).sorted()
            // Both pools are full, so each is one closed track (S-35): their places are its parts.
            let first = places(held, onLineAt: tops[0], count: 6)
            try #require(first.count == 6, note)
            let behind = ghosts.filter { $0.top > first[0].bottom && $0.top < first[0].bottom + Int(SlotTile.height) }.sorted { $0.left < $1.left }
            #expect(behind.count == 5, note)
            for (ghost, tile) in zip(behind, first) {
                #expect(abs(ghost.left - tile.left) <= 2 && abs(ghost.wide - tile.wide) <= 2, Comment(rawValue: "\(appearance) \(ghost) \(tile)"))
            }
            let gates = places(held, onLineAt: tops[1], count: 2)
            let gateGhost = ghosts.filter { abs($0.top - gates[0].top) <= 2 }
            #expect(gates.count == 2 && gateGhost.count == 1, note)
            if let ghost = gateGhost.first, gates.count == 2 {
                #expect(ghost.left > gates[1].right && abs(ghost.wide - gates[0].wide) <= 2, Comment(rawValue: "\(appearance) \(ghost) \(gates)"))
            }
            // The outline is broken: along its top edge the dashes alternate with the surface showing through. The gaps
            // are the surface, so the patch's first rows are the edge; a tile is not on whole pixels, so try two.
            if let ghost = behind.first {
                let surface = try #require(Palette.surface.value(in: appearance))
                let rows = try [ghost.top, ghost.top + 1].map { row in try (ghost.left + 6...ghost.right - 6).map { try away(capture, $0, row, surface) } }
                #expect(rows.contains { edge in edge.filter { $0 <= 2 }.count > 5 && edge.filter { $0 >= 30 }.count > 5 }, Comment(rawValue: "\(appearance) \(rows)"))
            }
        }
    }

    @Test func aTicketForTheGatePoolNeverStandsBehindTheNumberedRow() throws {
        let full = try reading("pools-full.json")
        let numbered = full.pools.pools[0], gates = full.pools.pools[1]
        // Handed first, the gate's ticket still stands behind the gates and only there; a ticket for a pool nobody
        // draws stands nowhere.
        let waits = [wait("gate-ticket", for: "gate"), wait("a"), wait("elsewhere", for: "somewhere-else"), wait("b")]
        #expect(ResourceRows.ghosts(numbered, waits: waits).map(\.id) == ["a", "b"])
        #expect(ResourceRows.ghosts(gates, waits: waits).map(\.id) == ["gate-ticket"])
        #expect(full.pools.pools.flatMap { ResourceRows.ghosts($0, waits: waits) }.filter { $0.id == "elsewhere" }.isEmpty)
        // In the fixture the gate's one ticket is behind no pool but its own.
        let fixture = try #require(ResourceRows.waits(full.queues))
        for pool in full.pools.pools where pool.id != "gate" {
            #expect(!ResourceRows.ghosts(pool, waits: fixture).contains { $0.id == "1796760778-0086611" }, Comment(rawValue: pool.id))
        }
        // An allowance has no place to stand behind, even for a ticket naming it.
        #expect(ResourceRows.ghosts(full.pools.pools[4], waits: [wait("r", for: "render")]).isEmpty)
    }

    @Test func waitsNotRecordedSaysSoAndAPoolThatWasNotReadDrawsNeitherGhostsNorNone() throws {
        let full = try reading("pools-full.json")
        let waits = try #require(ResourceRows.waits(full.queues))
        // A pool whose owner records no waiters says so where its ghosts would stand, and its drawn sentence no longer says it twice.
        let ui = full.pools.pools[2]
        #expect(!ui.waitsRecorded && ResourceRows.ghosts(ui, waits: waits)
                == [SlotTile.Ghost(kind: .unrecorded, id: "ui#unrecorded", pool: "ui", title: nil, symbol: "questionmark.circle",
                                   status: "Waits not recorded", spoken: "Waits not recorded", help: "UI test build · Waits not recorded")])
        #expect(ResourceRows.summary(ui) == "1 of 1 held · 0 free · waiters not recorded")
        #expect(ResourceRows.summary(ui, waits: false) == "1 of 1 held · 0 free" && ResourceRows.accessibilityText(ui).contains("waiters not recorded"))
        // Every pool of places with no records has the mark, and only that: ui, interactive, the macOS gate and the simulator gate.
        let marked = full.pools.pools.filter { ResourceRows.ghosts($0, waits: waits).contains { $0.kind == .unrecorded } }.map(\.id)
        #expect(marked == ["ui", "interactive", "ui-gate-macos", "ui-gate-ios"])
        // The numbered pool's line leaves its waiting to the ghosts; what is spoken still counts it.
        let words = ResourceRows.headline(full.pools)
        #expect(ResourceRows.headlineLine(full.pools.pools[0], words) == "5 waiting · from configuration")
        #expect(ResourceRows.headlineLine(full.pools.pools[0], words, waits: false) == "from configuration")
        #expect(ResourceRows.accessibilityText(full.pools.pools[0], words).hasSuffix("5 waiting"))

        // An earlier read that was kept has no pool that is read: no ghost, no mark, and no tickets handed at all.
        let keptPools = full.pools.lastKnown(reason: "adapterFailed", ageSeconds: 90)
        let keptQueues = full.queues.resourcesLastKnown(reason: "adapterFailed", ageSeconds: 90)
        #expect(ResourceRows.waits(keptQueues) == nil && ResourceRows.waits(nil) == nil && ResourceRows.waits(.notObserved) == nil)
        #expect(keptPools.pools.allSatisfy { ResourceRows.ghosts($0, waits: waits).isEmpty && !ResourceRows.standsBehind($0, waits: waits) })
        // A pool unread in a current report: neither ghosts nor any word saying there are none.
        let unread = Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: nil, state: "unknown", capacity: 6, capacityOrigin: "configuration",
                          held: nil, unknown: nil, free: nil, claims: [], slots: ["slot-1"], members: [], waitsRecorded: true, waiting: nil)
        let unreadLine = ResourceRows.summary(unread, waits: false)
        #expect(ResourceRows.ghosts(unread, waits: waits).isEmpty && unreadLine == ResourceRows.summary(unread) && !unreadLine.contains("waiting"), Comment(rawValue: unreadLine))
        // A pool read with nobody waiting draws nothing behind it, and rows handed no tickets count as before.
        #expect(ResourceRows.ghosts(pool([claim("a", "job")]), waits: []).isEmpty && ResourceRows.ghosts(full.pools.pools[0], waits: nil).isEmpty)
        #expect(!ResourceRows.standsBehind(full.pools.pools[0], waits: nil) && ResourceRows.standsBehind(full.pools.pools[0], waits: []))

        // Drawn: the current read has ten tiles behind places, five, one and four marks; the kept read has none.
        for appearance in [CaptureAppearance.dark, .light] {
            let current = try ghostsDrawn(try Capture(NativeCapture.png(overview(full.pools, queues: full.queues), appearance: appearance, layout: .track)), appearance)
            let keptPng = try NativeCapture.png(overview(keptPools, queues: keptQueues), appearance: appearance, layout: .track)
            Attachment.record(Attachment(keptPng, named: "ghost-tiles-kept-\(appearance.rawValue).png"))
            let kept = try ghostsDrawn(try Capture(keptPng), appearance)
            #expect(current.count == 10 && kept.isEmpty, Comment(rawValue: "\(appearance) \(current.count) \(kept)"))
        }
    }

    @Test func fortyWaitingTicketsDrawTheMostAndOneTileWithTheExactRest() throws {
        // One more place of capacity than it lists keeps it open (S-35), so each held tile is its own patch to count.
        let six = pool((1...6).map { claim("slot-\($0)", "job \($0)") }, capacity: 7)
        let forty = (1...40).map { wait("t-\($0)") }
        let ghosts = ResourceRows.ghosts(six, waits: forty)
        // The most drawn, in order, then one tile whose count is the rest exactly.
        #expect(SlotTile.mostGhosts == 5 && ghosts.count == SlotTile.mostGhosts + 1)
        #expect(ghosts.prefix(5).map(\.id) == (1...5).map { "t-\($0)" } && ghosts.prefix(5).allSatisfy { $0.kind == .ticket })
        #expect(ghosts.last == SlotTile.Ghost(kind: .more, id: "numbered#more", pool: "numbered", title: nil, symbol: "ellipsis",
                                              status: "+35 more", spoken: "+35 more", help: "Build slots · +35 more"))
        // Exactly at the most nothing folds; one past it folds one.
        #expect(ResourceRows.ghosts(six, waits: Array(forty.prefix(5))).map(\.kind) == Array(repeating: .ticket, count: 5))
        #expect(ResourceRows.ghosts(six, waits: Array(forty.prefix(6))).last?.status == "+1 more")
        // The count of the rest is only of this pool's tickets.
        #expect(ResourceRows.ghosts(six, waits: forty + (1...9).map { wait("g-\($0)", for: "gate") }).last?.status == "+35 more")

        // Drawn at the overview's width: six held tiles on one line and, under them, five ghosts and the fold.
        // On the surface, as the overview draws it: since S-37 no row has a box of its own to stand on.
        let rows = try drawn(ResourceRows(content: shown([six]), waits: forty).background(Palette.surface.color), width: 588)
        let held = try rows.tiles(try #require(Palette.held.value(in: .light)))
        let behind = try ghostsDrawn(rows, .light)
        #expect(held.count == 6 && behind.count == 6, Comment(rawValue: "\(held) \(behind)"))
        #expect(Set(behind.map(\.top)).count == 1 && (behind.first?.top ?? 0) > (held.first?.bottom ?? .max), Comment(rawValue: "\(behind)"))
        // The same row with no ticket handed is a line shorter, and with no one waiting it is that too.
        let none = try drawn(ResourceRows(content: shown([six]), waits: []), width: 588), alone = try drawn(ResourceRows(content: shown([six])), width: 588)
        #expect(rows.height - none.height >= Int(SlotTile.height) && none.height == alone.height, Comment(rawValue: "\(rows.height) \(none.height) \(alone.height)"))
    }

    @Test func ghostsChangeNoPlaceNoHeadlineAndNoMeterAndTheirInsideIsTheSurface() throws {
        let full = try reading("pools-full.json")
        let waits = try #require(ResourceRows.waits(full.queues))
        // A ghost is never one of a pool's places: no ticket is a place, and the places, headline, meters and export
        // are those of the pools alone, whatever waits behind them.
        for pool in full.pools.pools {
            let places = Set(ResourceRowsContent.places(pool).map(\.id))
            #expect(ResourceRows.ghosts(pool, waits: waits).allSatisfy { !places.contains($0.id) }, Comment(rawValue: pool.id))
        }
        #expect(full.pools.headline.occupied == 6 && full.pools.headline.capacity == 6)
        let crowded = waits + (1...40).map { wait("extra-\($0)") }
        #expect(full.pools.pools.allSatisfy { ResourceRows.ghosts($0, waits: crowded).count <= SlotTile.mostGhosts + 1 })
        #expect(full.pools.pools.compactMap(ResourceRowsContent.meter).count == 5)

        for appearance in [CaptureAppearance.dark, .light] {
            let surface = try #require(Palette.surface.value(in: appearance)), heldColour = try #require(Palette.held.value(in: appearance))
            let with = try Capture(NativeCapture.png(overview(full.pools, queues: full.queues), appearance: appearance, layout: .track))
            let without = try Capture(NativeCapture.png(overview(full.pools), appearance: appearance, layout: .track))
            // The same held tiles and the same meters, mark for mark: the ghosts take no place and fill nothing. A meter's
            // mark is a patch of the held colour eight points high and at most the meter's width.
            func marks(_ capture: Capture) throws -> Int {
                try capture.patches(heldColour).filter { (7...9).contains($0.high) && $0.wide <= Int(ResourceRows.meterWidth) && $0.pixels + 2 >= $0.wide * $0.high }.count
            }
            let marksWith = try marks(with), marksWithout = try marks(without)
            #expect(marksWith == marksWithout && marksWith >= 4, Comment(rawValue: "\(appearance) \(marksWith) \(marksWithout)"))
            // Sixteen held places, the six of the numbered pool and the two of the gates each one closed track (S-35).
            let tilesWith = try with.tiles(heldColour).count, tilesWithout = try without.tiles(heldColour).count
            #expect(tilesWith == heldPatches(full.pools) && tilesWithout == tilesWith && tilesWith == 10, Comment(rawValue: "\(tilesWith) \(tilesWithout)"))
            // A ticket's ghost is the surface at its centre: outlined, never filled.
            let ghosts = try ghostsDrawn(with, appearance)
            let tickets = ghosts.filter { $0.top < (ghosts.map(\.top).min() ?? 0) + 4 }
            #expect(tickets.count == 5, Comment(rawValue: "\(appearance) \(ghosts)"))
            for ghost in tickets {
                let centre = try away(with, (ghost.left + ghost.right) / 2, (ghost.top + ghost.bottom) / 2, surface)
                #expect(centre <= 1, Comment(rawValue: "\(appearance) \(ghost) \(centre)"))
            }
            // Its words are the row's secondary colour, readable on the surface.
            let ratio = try #require(Palette.secondaryText.value(in: appearance)).contrast(with: surface)
            #expect(ratio >= Palette.minimumContrast, Comment(rawValue: "\(appearance) \(ratio)"))
        }
        // Every symbol a ghost carries is one the system draws: a missing name would draw nothing and say so only in a log.
        for symbol in [SlotTile.ghostSymbol(.ticket), SlotTile.ghostSymbol(.more), SlotTile.ghostSymbol(.unrecorded), SlotTile.unsureTicketSymbol] {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, Comment(rawValue: symbol))
        }
    }

    @Test func waitsNotRecordedAndTheFoldExistInEveryLanguageWithPlurals() throws {
        let unrecorded = ["en": "Waits not recorded", "es": "Esperas no registradas", "de": "Wartende nicht erfasst", "fr": "Attentes non enregistrées",
                          "ja": "待機は記録されません"]
        let one = ["en": "+1 more", "es": "+1 más", "de": "+1 weiterer", "fr": "+1 autre", "ja": "ほか 1 件"]
        let many = ["en": "+35 more", "es": "+35 más", "de": "+35 weitere", "fr": "+35 autres", "ja": "ほか 35 件"]
        let full = try reading("pools-full.json")
        let six = pool((1...6).map { claim("slot-\($0)", "job \($0)") })
        for language in languages {
            for key in ["pools.ghost.unrecorded", "pools.ghost.more"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            // Each is what the tile says in that language, the fold in its singular and its plural.
            #expect(ResourceRows.ghosts(full.pools.pools[2], waits: [], language: language).first?.status == unrecorded[language], Comment(rawValue: language))
            #expect(ResourceRows.ghosts(six, waits: (1...6).map { wait("t-\($0)") }, language: language).last?.status == one[language], Comment(rawValue: language))
            #expect(ResourceRows.ghosts(six, waits: (1...40).map { wait("t-\($0)") }, language: language).last?.status == many[language], Comment(rawValue: language))
            // A ticket's name stays as its owner wrote it in every language.
            #expect(ResourceRows.ghosts(six, waits: [wait("1796760798-0086606")], language: language).first?.title == "1796760798-0086606")
            let png = try NativeCapture.png(overview(full.pools, queues: full.queues), language: language, appearance: .dark)
            Attachment.record(Attachment(png, named: "ghost-tiles-full-\(language).png"))
        }
    }

    // MARK: The closed track (S-35)

    @Test func aFullPoolIsClosedAndOneHolderNothingConfirmsLeavesItOpen() throws {
        let full = try pools("pools-full.json"), partial = try pools("pools-partial.json")
        // Every place held by a confirmed holder: the full fixture's numbered pool is closed, and the partial one's, with a
        // slot free, is not. Reserved pools close by the same rule on their own places; the simulator gate, with a holder
        // nothing confirms, and the allowances, which own no place, do not.
        #expect(full.pools.map(\.id) == ["numbered", "gate", "ui", "interactive", "render", "gate-render", "ui-gate-macos", "ui-gate-ios"])
        #expect(full.pools.map(ResourceRowsContent.closed) == [true, true, true, true, false, false, true, false])
        #expect(partial.pools.map(ResourceRowsContent.closed) == [false, true, true, true, false, false, true, false])
        // One numbered holder its owner's own test does not call live: it still occupies its place, so the headline still
        // reads six of six, and the pool is not closed, because it is not known to be fully used.
        let doubted = try edited("pools-full.json") { pools in
            var slots = try #require(pools[0]["slots"] as? [[String: Any]])
            slots[5]["state"] = "unknown"
            pools[0]["slots"] = slots
        }
        #expect(ResourceRowsContent.places(doubted.pools[0]).map(\.state) == [.held, .held, .held, .held, .held, .unconfirmed])
        #expect(!ResourceRowsContent.closed(doubted.pools[0]) && ResourceRows.headline(doubted).figure == "6 of 6" && doubted.headline.unconfirmed == 1)
        // Closing does not touch the headline: the same figure, from the numbered pool alone.
        #expect(full.headline == ResourceRowsContent.Headline(state: .current, occupied: 6, capacity: 6, unconfirmed: 0, ageSeconds: nil, reason: nil))
        #expect(ResourceRows.headline(full).figure == "6 of 6" && ResourceRows.headline(full).unconfirmed == nil)

        // A last-known full reading, an unknown capacity, capacity zero and an allowance are each not closed.
        let kept = full.lastKnown(reason: "adapterFailed", ageSeconds: 90)
        #expect(kept.headline.state == .lastKnown && kept.headline.occupied == 6 && kept.pools.allSatisfy { !ResourceRowsContent.closed($0) })
        let six = (1...6).map { claim("slot-\($0)", "job \($0)") }
        func numbered(capacity: Int?, held: Int?, free: Int?, state: String = "available", claims: [Claim] = six) -> Pool {
            Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: "build-lease", state: state, capacity: capacity,
                 capacityOrigin: "configuration", held: held, unknown: 0, free: free, claims: claims, slots: claims.map(\.id), members: [],
                 waitsRecorded: true, waiting: 0)
        }
        let uncapped = numbered(capacity: nil, held: 6, free: nil)
        #expect(ResourceRowsContent.places(uncapped).allSatisfy { $0.state == .held } && !ResourceRowsContent.closed(uncapped))
        #expect(!ResourceRowsContent.closed(numbered(capacity: 0, held: 0, free: 0, claims: [])))
        // Capacity zero is never full, even with a holder over it.
        #expect(!ResourceRowsContent.closed(numbered(capacity: 0, held: 1, free: 0, claims: [claim("slot-1", "over")])))
        #expect(!ResourceRowsContent.closed(allowance(members: ["slot-3"], capacity: 1)) && !ResourceRowsContent.closed(full.pools[4]))
        #expect(ResourceRowsContent.places(full.pools[4]).isEmpty && full.pools[4].free == 0)
        // Nor is a pool with a free or an unread place, one its owner did not count, one not read now, or one listing fewer
        // places than its capacity. The same six held places with nothing of that kind are closed.
        #expect(ResourceRowsContent.closed(numbered(capacity: 6, held: 6, free: 0)) && ResourceRowsContent.closed(pool(six)))
        #expect(!ResourceRowsContent.closed(pool(six, free: 1)) && !ResourceRowsContent.closed(pool(six, capacity: 7)))
        let unread = pool(six, slots: six.map(\.id) + ["slot-7"], free: nil)
        #expect(ResourceRowsContent.places(unread).last?.state == .unread && !ResourceRowsContent.closed(unread))
        #expect(!ResourceRowsContent.closed(numbered(capacity: 6, held: nil, free: 0)) && !ResourceRowsContent.closed(numbered(capacity: 6, held: 6, free: nil, state: "unknown")))
        // A pool holding more than its capacity, every place confirmed, is full.
        #expect(ResourceRowsContent.closed(numbered(capacity: 5, held: 6, free: 0)))

        // Said in words beside the name, and spoken: "full" for a closed pool and nothing for an open one.
        #expect(ResourceRows.full(full.pools[0]) == "Full" && ResourceRows.full(full.pools[1]) == "Full")
        #expect(ResourceRows.full(partial.pools[0]) == nil && ResourceRows.full(doubted.pools[0]) == nil && ResourceRows.full(full.pools[4]) == nil)
        #expect(ResourceRows.accessibilityText(full.pools[1]).hasPrefix("Landing gates, Reserved, Full, 2 of 2 held · 0 free"))
        #expect(ResourceRows.accessibilityText(full.pools[0], ResourceRows.headline(full)).hasPrefix("Build slots, Numbered, Full, "))
        #expect(ResourceRows.accessibilityText(partial.pools[0], ResourceRows.headline(partial)) == "Build slots, Numbered, 5 of 6 build slots in use, 5 waiting")
        #expect(!ResourceRows.accessibilityText(full.pools[7]).contains("Full"))

        // The export carries `closed` for every pool, true or false, beside the places it is read from.
        let rows = try #require((JSONSerialization.jsonObject(with: try full.json()) as? [String: Any])?["pools"] as? [[String: Any]])
        #expect(rows.map { $0["closed"] as? Bool } == [true, true, true, true, false, false, true, false])
        let partialRows = try #require((JSONSerialization.jsonObject(with: try partial.json()) as? [String: Any])?["pools"] as? [[String: Any]])
        #expect(partialRows.map { $0["closed"] as? Bool } == [false, true, true, true, false, false, true, false])
        let keptRows = try #require((JSONSerialization.jsonObject(with: try kept.json()) as? [String: Any])?["pools"] as? [[String: Any]])
        #expect(keptRows.allSatisfy { $0["closed"] as? Bool == false })
        // It is derived, like the places: read back, the export is the content it came from.
        #expect(try JSONDecoder().decode(ResourceRowsContent.self, from: try full.json()) == full)
    }

    @Test func theGapsOfAClosedRowAreTheHeldColourAndOfAnOpenRowTheSurfaceAndWhatWaitsIsNeverJoined() throws {
        let full = try reading("pools-full.json")
        let tiles = SlotTile.contents(full.pools.pools[0])
        let surface = try #require(Palette.surface.value(in: .dark)), held = try #require(Palette.held.value(in: .dark))
        func row(_ closed: Bool) throws -> Capture {
            try drawn(SlotTileRows(tiles: tiles, closed: closed).background(Palette.surface.color), width: 588, appearance: .dark)
        }
        let open = try row(false), closed = try row(true)
        // Open, six tiles stand apart; closed, they are one track from the first tile's left edge to the last one's right.
        let apart = try open.tiles(held).sorted { $0.left < $1.left }, track = try closed.tiles(held)
        try #require(apart.count == 6, Comment(rawValue: "\(apart)"))
        #expect(track.count == 1 && abs((track.first?.left ?? 0) - apart[0].left) <= 1 && abs((track.first?.right ?? 0) - apart[5].right) <= 1,
                Comment(rawValue: "\(track) \(apart)"))
        // Between two tiles, from the first row clear of the edge's blend to the last, the closed row is the held colour; the
        // open row's gap is the surface.
        for (one, next) in zip(apart, apart.dropFirst()) {
            let gap = (one.right + 1)..<next.left
            #expect(gap.count >= 2, Comment(rawValue: "\(one) \(next)"))
            let notHeld = try gap.flatMap { x in try ((one.top + 1)...(one.bottom - 1)).filter { try away(closed, x, $0, held) > 1 }.map { (x, $0) } }
            #expect(notHeld.isEmpty, Comment(rawValue: "\(one) \(next) \(notHeld.prefix(5))"))
            let openGap = try away(open, (one.right + next.left) / 2, (one.top + one.bottom) / 2, surface)
            #expect(openGap <= 1, Comment(rawValue: "\(one) \(next) \(openGap)"))
        }
        // Each tile keeps its own words: inside it, clear of its rounded corners, the closed row is the open row.
        for tile in apart {
            let inner = (x: tile.left + Int(SlotTile.corner) + 1, y: tile.top)
            let same = try largestStep(closed, from: inner, open, at: inner, wide: tile.wide - 2 * Int(SlotTile.corner) - 2, high: tile.high)
            #expect(same <= 1, Comment(rawValue: "\(tile) \(same)"))
        }

        // In the overview, both appearances: the numbered row is one track and its five ghosts stand under it, apart; the
        // gates' two places are one track and their ghost follows it, apart; an open pool's tiles stay apart.
        for appearance in [CaptureAppearance.dark, .light] {
            let colour = try #require(Palette.held.value(in: appearance))
            let png = try NativeCapture.png(overview(full.pools, queues: full.queues), appearance: appearance, size: poolsColumn, layout: .track)
            Attachment.record(Attachment(png, named: "closed-track-full-\(appearance.rawValue).png"))
            let capture = try Capture(png)
            let patches = try capture.tiles(colour), ghosts = try ghostsDrawn(capture, appearance)
            let note = Comment(rawValue: "\(appearance) \(patches)")
            #expect(patches.count == heldPatches(full.pools) && patches.count == 10, note)
            let tops = Set(patches.map(\.top)).sorted()
            let numberedTrack = try #require(patches.first { $0.top == tops[0] }, note)
            #expect(patches.filter { $0.top == tops[0] }.count == 1 && numberedTrack.wide >= 6 * Int(SlotTile.minimumWidth) + 5 * Int(SlotTile.spacing), note)
            let under = ghosts.filter { $0.top > numberedTrack.bottom && $0.top < numberedTrack.bottom + Int(SlotTile.height) }
            #expect(under.count == 5 && under.allSatisfy { $0.top >= numberedTrack.bottom + 2 }, Comment(rawValue: "\(appearance) \(under)"))
            let gateTrack = try #require(patches.first { $0.top == tops[1] }, note)
            let gateGhost = try #require(ghosts.first { abs($0.top - gateTrack.top) <= 2 }, Comment(rawValue: "\(appearance) \(ghosts)"))
            #expect(patches.filter { $0.top == tops[1] }.count == 1 && gateTrack.wide >= 2 * Int(SlotTile.minimumWidth) + Int(SlotTile.spacing), note)
            // Between the gates' track and their ghost nothing is the held colour: what waits is not joined to the places.
            let middle = (gateTrack.top + gateTrack.bottom) / 2
            let joined = try ((gateTrack.right + 1)..<gateGhost.left).filter { try away(capture, $0, middle, colour) <= 1 }
            #expect(gateGhost.left > gateTrack.right + 1 && joined.isEmpty, Comment(rawValue: "\(appearance) \(gateTrack) \(gateGhost) \(joined)"))
            // The simulator gate, with a holder nothing confirms, is open: five held tiles apart on their line.
            let simulators = patches.filter { $0.top == tops.last }
            #expect(simulators.count == 5 && simulators.allSatisfy { $0.wide < 2 * Int(SlotTile.minimumWidth) }, note)
        }

        // A closed pool too large for one line is one track on each of its lines: twelve held places, six to a line.
        let twelve = pool((1...12).map { claim("ios-\($0)", "verify-app.sh job \($0)", age: 60 * $0) }, id: "ui-gate-ios")
        #expect(ResourceRowsContent.closed(twelve))
        let lines = try Capture(NativeCapture.png(overview(shown([twelve])), appearance: .dark, size: poolsColumn, layout: .track)).tiles(held)
        #expect(lines.count == 2 && Set(lines.map(\.top)).count == 2 && lines.allSatisfy { $0.wide >= 6 * Int(SlotTile.minimumWidth) + 5 * Int(SlotTile.spacing) },
                Comment(rawValue: "\(lines)"))
    }

    @Test func midwayThroughTheClosingTheGapIsNarrowerThanOpenAndWiderThanClosed() throws {
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        let taken = PoolMotion.changes(from: partial, to: full)
        // The numbered pool closes with slot-5's fill. The gates, full in both readings, do not close again; nor does a pool
        // that is not closed now, or a holder replaced in a pool that was already full.
        #expect(SlotTile.closes("numbered", closed: true, changes: taken) && !SlotTile.closes("gate", closed: true, changes: taken))
        #expect(!SlotTile.closes("numbered", closed: false, changes: taken) && !SlotTile.closes("numbered", closed: true, changes: .none))
        let slot = PoolMotion.Place(pool: "numbered", place: "slot-5")
        #expect(!SlotTile.closes("numbered", closed: true, changes: Changes(filled: [slot], drained: [slot])))
        #expect(SlotTile.closes("numbered", closed: true, changes: Changes(filled: [slot], drained: [PoolMotion.Place(pool: "numbered", place: "slot-2")])))
        // How far the gaps are closed: not at all for an open pool, wholly at rest, and while closing, the last place's fill.
        #expect(SlotTile.closure(closed: false, closing: true, progress: 1) == 0 && SlotTile.closure(closed: true, closing: false, progress: 0) == 1)
        for step in 0...20 {
            let progress = Double(step) / 20
            #expect(SlotTile.closure(closed: true, closing: true, progress: progress) == SlotTile.fillFraction(progress), Comment(rawValue: "\(progress)"))
        }
        let half = SlotTile.closure(closed: true, closing: true, progress: 0.5)
        #expect(SlotTile.gap(0) == SlotTile.spacing && SlotTile.gap(1) == 0 && SlotTile.gap(half) > 0 && SlotTile.gap(half) < SlotTile.spacing)
        #expect(SlotTile.gap(-1) == SlotTile.spacing && SlotTile.gap(2) == 0)
        // The joint: nothing while open; while closing, only the part of the gap that is shut, from the place's own edge; closed,
        // the whole gap and a corner's width into each place.
        #expect(SlotTile.joint(0) == nil && SlotTile.joint(-0.5) == nil)
        let midJoint = try #require(SlotTile.joint(half)), shut = try #require(SlotTile.joint(1))
        #expect(midJoint.from == 0 && abs(midJoint.to - (SlotTile.spacing - SlotTile.gap(half))) < 0.0001)
        #expect(shut.from == -SlotTile.corner && shut.to == SlotTile.spacing + SlotTile.corner && SlotTile.joint(1.5)?.to == shut.to)
        // Only a place followed on its line by another place is joined: never the last place, nor one before a ghost, nor a ghost.
        let gates = SlotTileRows.entries(SlotTile.contents(full.pools[1]), ResourceRows.ghosts(full.pools[1], waits: [wait("g", for: "gate")]))
        #expect((0..<gates.count).map { SlotTileRows.joined(gates, at: $0) } == [true, false, false])
        #expect(!SlotTileRows.joined([], at: 0) && !SlotTileRows.joined(gates, at: 7))

        // Drawn, dark: the gap between slot-1 and slot-2 is open at the start of the closing, narrower midway, and shut at its end.
        let tiles = SlotTile.contents(full.pools[0]), held = try #require(Palette.held.value(in: .dark))
        func row(_ closed: Bool, at point: MotionPoint = .rest, changes: Changes = .none) throws -> Capture {
            try drawn(SlotTileRows(tiles: tiles, closed: closed).background(Palette.surface.color)
                        .environment(\.poolChanges, changes).environment(\.motionPoint, point), width: 588, appearance: .dark)
        }
        let open = try row(false), start = try row(true, at: at(0), changes: taken), midway = try row(true, at: at(0.5), changes: taken)
        let end = try row(true, at: at(1), changes: taken), closed = try row(true)
        let apart = try open.tiles(held).sorted { $0.left < $1.left }
        try #require(apart.count == 6, Comment(rawValue: "\(apart)"))
        let one = apart[0], next = apart[1], middle = (one.top + one.bottom) / 2
        func gap(_ capture: Capture) throws -> Int { try ((one.right - 1)...(next.left + 1)).filter { try away(capture, $0, middle, held) > 1 }.count }
        let gaps = try [open, start, midway, end, closed].map(gap)
        #expect(gaps[0] >= 3 && gaps[1] == gaps[0] && gaps[2] > 0 && gaps[2] < gaps[0] && gaps[3] == 0 && gaps[4] == 0, Comment(rawValue: "\(gaps)"))
        // Every gap closes together, with the same width midway.
        let midwayGaps = try zip(apart, apart.dropFirst()).map { pair in
            try ((pair.0.right - 1)...(pair.1.left + 1)).filter { try away(midway, $0, middle, held) > 1 }.count
        }
        #expect(midwayGaps.allSatisfy { $0 > 0 && $0 < gaps[0] }, Comment(rawValue: "\(midwayGaps)"))
        // At its start the closing is the open row, but for slot-5, which has not begun to fill; at its end it is the closed row.
        #expect(try largestStep(start, open, wide: apart[4].left - 2, high: open.height) <= 1)
        #expect(try largestStep(end, closed, wide: closed.width, high: closed.height) <= 1)
        // The window's own drive draws the joint a capture draws at the same point: its animated position is the progress.
        func joint<Joint: View>(_ view: Joint) throws -> Capture {
            try drawn(Color.clear.frame(width: 40, height: SlotTile.height).background(alignment: .trailing) { view }.padding(.trailing, 20)
                        .background(Palette.surface.color), width: 60, appearance: .dark)
        }
        let restJoint = try joint(JointFace(closed: true, closing: false, given: 1, position: 1))
        for progress in [0.25, 0.5, 0.75] {
            let captured = try joint(TrackJoint(pool: "numbered", closed: true).environment(\.poolChanges, taken).environment(\.motionPoint, at(progress)))
            let driven = try joint(JointFace(closed: true, closing: true, given: 1, position: progress))
            let same = try largestStep(driven, captured, wide: 60, high: Int(SlotTile.height)), notYet = try largestStep(driven, restJoint, wide: 60, high: Int(SlotTile.height))
            #expect(same <= 1 && notYet > 20, Comment(rawValue: "\(progress) \(same) \(notYet)"))
        }
        // At the end of the drive it is the joint at rest, and an open pool's joint draws nothing at any point.
        let ended = try largestStep(try joint(JointFace(closed: true, closing: true, given: 1, position: 1)), restJoint, wide: 60, high: Int(SlotTile.height))
        let openJoint = try joint(JointFace(closed: false, closing: false, given: 0.5, position: 0.5))
        let nothing = try (0..<60).filter { try away(openJoint, $0, Int(SlotTile.height) / 2, try #require(Palette.surface.value(in: .dark))) > 1 }
        #expect(ended <= 1 && nothing.isEmpty, Comment(rawValue: "\(ended) \(nothing)"))
        // A pool already full, read again, does not move: at any point it is the closed row.
        #expect(try largestStep(try row(true, at: at(0.5)), closed, wide: closed.width, high: closed.height) <= 1)

        // The overview, frame by frame, for a look: the gaps close as slot-5 fills, and the last frame is the plain capture.
        let strip = try NativeCapture.strip(overview(full), appearance: .dark, points: PoolMotion.points(to: .rest, frames: 5), changes: taken)
        Attachment.record(Attachment(strip, named: "closed-track-closing-strip-dark.png"))
        let plain = try Capture(NativeCapture.png(overview(full), appearance: .dark))
        #expect(try largestStep(try Capture(strip), from: (4 * 1100, Int(MotionStripMetrics.labelHeight)), plain, wide: 1100, high: 760) <= 1)
    }

    @Test func fullExistsInEveryLanguageAndItsSymbolIsOneTheSystemDraws() throws {
        let words = ["en": "Full", "es": "Completo", "de": "Voll", "fr": "Complet", "ja": "満杯"]
        let full = try reading("pools-full.json"), partial = try pools("pools-partial.json")
        for language in languages {
            #expect(PreviewStrings.bundle(language).localizedString(forKey: "pools.full", value: "MISSING", table: nil) == words[language], Comment(rawValue: language))
            #expect(ResourceRows.full(full.pools.pools[0], language: language) == words[language] && ResourceRows.full(partial.pools[0], language: language) == nil)
            #expect(ResourceRows.accessibilityText(full.pools.pools[1], language: language).contains(words[language] ?? "MISSING"), Comment(rawValue: language))
            let png = try NativeCapture.png(overview(full.pools, queues: full.queues), language: language, appearance: .dark)
            Attachment.record(Attachment(png, named: "closed-track-full-dark-\(language).png"))
        }
        #expect(NSImage(systemSymbolName: ResourceRows.fullSymbol, accessibilityDescription: nil) != nil)
    }
    // MARK: Breathing (S-59)

    @Test func theBreathIsOneAtRestStaysInItsNarrowBandThroughAPeriodAndReturnsToOne() {
        #expect(SlotTile.breath(0) == 1 && SlotTile.breath(SlotTile.breathPeriod) == 1 && SlotTile.breath(3 * SlotTile.breathPeriod) == 1)
        // Very slow and very slight: a period of several seconds, and never more than a tenth darker. Never brighter.
        #expect(SlotTile.breathPeriod >= 6 && SlotTile.breathDepth > 0 && SlotTile.breathDepth <= 0.1)
        let samples = stride(from: 0.0, through: SlotTile.breathPeriod, by: SlotTile.breathPeriod / 200).map(SlotTile.breath)
        #expect(samples.allSatisfy { SlotTile.breathBand.contains($0) })
        #expect(abs(SlotTile.breath(SlotTile.breathPeriod / 2) - SlotTile.breathBand.lowerBound) < 1e-12)
        // It falls to the middle and rises back the same way, with no jump anywhere.
        #expect(abs(SlotTile.breath(SlotTile.breathPeriod / 4) - SlotTile.breath(3 * SlotTile.breathPeriod / 4)) < 1e-12)
        #expect(zip(samples, samples.dropFirst()).allSatisfy { abs($0 - $1) < SlotTile.breathDepth / 50 })
        // Where a frame is: rest is the start, a plain capture is at its elapsed time, a strip's frames run up to it.
        #expect(SlotTile.breathTime(.rest) == 0 && SlotTile.breathTime(MotionPoint(progress: 1, elapsed: 6)) == 6)
        #expect(SlotTile.breathTime(MotionPoint(progress: 0.5, elapsed: 6)) == 3 && SlotTile.breathTime(MotionPoint(progress: 0, elapsed: 6)) == 0)
    }
    /// The held colour at the bottom of a breath, in one appearance.
    private func dimmest(_ appearance: CaptureAppearance) throws -> Palette.Value {
        let held = try #require(Palette.held.value(in: appearance)), factor = SlotTile.breath(SlotTile.breathPeriod / 2)
        return Palette.Value(red: held.red * factor, green: held.green * factor, blue: held.blue * factor)
    }
    @Test func atTheDimmestPointTheTextOnAHeldTileStillMeetsTheContrastMinimum() throws {
        for appearance in CaptureAppearance.allCases {
            let text = try #require(Palette.heldText.value(in: appearance))
            let contrast = text.contrast(with: try dimmest(appearance))
            #expect(contrast >= Palette.minimumContrast, Comment(rawValue: "\(appearance) \(contrast)"))
        }
    }
    @Test func atTheDimmestPointHeldIsStillFarFromUnconfirmedAndFromWaste() throws {
        for appearance in CaptureAppearance.allCases {
            let dim = try dimmest(appearance)
            for other in [Palette.unconfirmed, .waste] {
                let distance = dim.distance(to: try #require(other.value(in: appearance)))
                #expect(distance > Palette.minimumDistance, Comment(rawValue: "\(appearance) \(other) \(distance)"))
            }
        }
    }
    @Test func onlyAConfirmedHeldPlaceInAPoolReadNowBreathes() throws {
        let row = pool([claim("slot-1", "verify-app.sh alpha S-1"), claim("slot-2", "verify-app.sh beta S-2", confirmed: false)],
                       slots: ["slot-1", "slot-2", "slot-3"], free: 1)
        let tiles = SlotTile.contents(row)
        #expect(tiles.map(\.state) == [.held, .unconfirmed, .free] && tiles.map(\.breathes) == [true, false, false])
        // A read kept from before, which is what a stale source shows, draws its held places still, and so does an unread slot.
        let kept = shown([row]).lastKnown(reason: "stale", ageSeconds: 70).pools[0]
        let still = SlotTile.contents(kept)
        #expect(still.first?.state == .held && still.allSatisfy { !$0.breathes })
        let unread = SlotTile.contents(pool([claim("slot-1", "x")], slots: ["slot-1", "slot-2"], free: nil))
        #expect(unread.map(\.state) == [.held, .unread] && unread.map(\.breathes) == [true, false])
        let wasted = try reading("pools-partial.json").pools.pools[0]
        let waste = SlotTile.contents(wasted).filter { $0.wasted }
        #expect(!waste.isEmpty && waste.allSatisfy { !$0.breathes })
        for seconds in stride(from: 0.0, through: 2 * SlotTile.breathPeriod, by: 0.25) {
            for tile in tiles.dropFirst() + still + unread.dropFirst() + waste {
                #expect(SlotTile.breath(tile, at: seconds) == 1, Comment(rawValue: "\(tile.id) \(seconds)"))
            }
            #expect(SlotTile.breath(tiles[0], at: seconds) == SlotTile.breath(seconds))
        }
    }
    @Test func twoPlainCapturesOfOneFixtureAreTheSamePictureAndAWholeBreathChangesNothing() throws {
        let content = overview(try pools("pools-full.json"))
        let first = try NativeCapture.png(content, appearance: .dark), second = try NativeCapture.png(content, appearance: .dark)
        // The same picture, within B-08's one step: a plain capture is at rest, so nothing breathes in it.
        let again = try Capture(second), once = try Capture(first)
        #expect(once.width == again.width && once.height == again.height)
        var largest = 0
        let firstPixel = try once.sRGBReader(), secondPixel = try again.sRGBReader()
        for y in stride(from: 0, to: once.height, by: 2) { for x in stride(from: 0, to: once.width, by: 2) {
            largest = max(largest, Capture.steps(try firstPixel(x, y), try secondPixel(x, y)))
        } }
        #expect(largest <= 1, Comment(rawValue: "\(largest)"))
        // A whole period later the tile is where it started; half a period in, the held colour is the band's foot.
        let held = try #require(Palette.held.value(in: .dark))
        let tile = try #require(try once.tiles(held).first)
        let whole = try Capture(NativeCapture.png(content, appearance: .dark, point: MotionPoint(progress: 1, elapsed: SlotTile.breathPeriod)))
        let half = try Capture(NativeCapture.png(content, appearance: .dark, point: MotionPoint(progress: 1, elapsed: SlotTile.breathPeriod / 2)))
        let atWhole = try whole.colour(tile.inside.x, tile.inside.y), atHalf = try half.colour(tile.inside.x, tile.inside.y), foot = try dimmest(.dark)
        #expect(Capture.steps(atWhole, held) <= 1, Comment(rawValue: atWhole.hex))
        #expect(Capture.steps(atHalf, foot) <= 2, Comment(rawValue: "\(atHalf.hex) for \(foot.hex)"))
    }
    @Test func aStripAcrossOneBreathShowsTheHeldColourDimAndReturnAndNoStringIsAdded() throws {
        let content = overview(try pools("pools-full.json"))
        let points = PoolMotion.points(to: MotionPoint(progress: 1, elapsed: SlotTile.breathPeriod), frames: 5)
        let png = try NativeCapture.strip(content, appearance: .dark, points: points)
        Attachment.record(Attachment(png, named: "breath-strip-full-dark.png"))
        let strip = try Capture(png), frame = CaptureSize.standard.width
        #expect(strip.width == 5 * frame)
        let held = try #require(Palette.held.value(in: .dark))
        // A held tile of the first frame, which is at rest, and the same pixel of each frame after it.
        let tile = try #require(try strip.tiles(held).filter { $0.right < frame }.first)
        let seen = try (0..<5).map { try strip.colour(tile.inside.x + $0 * frame, tile.inside.y) }
        let distinct = seen.reduce(into: [Palette.Value]()) { found, value in
            if !found.contains(where: { Capture.steps($0, value) <= 1 }) { found.append(value) }
        }
        #expect(distinct.count >= 2, Comment(rawValue: seen.map(\.hex).joined(separator: " ")))
        // It dims to the middle frame and comes back: the first and the last are the held colour.
        #expect(Capture.steps(seen[0], held) <= 1 && Capture.steps(seen[4], held) <= 1, Comment(rawValue: seen.map(\.hex).joined(separator: " ")))
        #expect(seen[2].luminance < seen[1].luminance && seen[1].luminance < seen[0].luminance, Comment(rawValue: seen.map(\.hex).joined(separator: " ")))
        // The breath is drawn, never worded: the tile's words are the ones they were, and no catalog holds its name.
        let source = try String(contentsOf: repository.appendingPathComponent("Apps/Control/SlotTile.swift"), encoding: .utf8)
        let keys = Set(source.matches(of: try Regex(#""pools\.[a-z.]+""#)).map { String(source[$0.range]).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) })
        #expect(keys == ["pools.tile.unconfirmed", "pools.tile.free", "pools.tile.unread", "pools.claim.exclusive", "pools.claim.unlabelled", "pools.claim.unknown"])
        for language in languages {
            for name in ["breath", "breathe", "breathing"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: name, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + name))
            }
        }
    }

    // MARK: Running times tick (S-57)

    @Test func aRunningTimeAdvancesOneWholeSecondAtATimeBetweenReads() throws {
        let full = try pools("pools-full.json")
        for tile in SlotTile.contents(full.pools[0]) {
            let running = try #require(tile.running, Comment(rawValue: tile.id))
            let age = running.seconds
            // At 0, 1 and 1.9 seconds the tile reads the age, the age plus one, and the age plus one, on the tile and spoken.
            let seen = [0, 1, 1.9].map { SlotTile.ticked(tile, elapsed: $0) }
            #expect([0, 1, 1.9].map { SlotTile.runningSeconds(running, elapsed: $0) } == [age, age + 1, age + 1])
            for (tick, seconds) in zip(seen, [age, age + 1, age + 1]) {
                let time = ResourceText.running(seconds)
                #expect(tick.status == (running.beneath + [time] + running.after).joined(separator: " · "), Comment(rawValue: tile.id))
                #expect(tick.spoken == (running.spokenBefore + [time] + running.after).joined(separator: ", "), Comment(rawValue: tile.id))
                #expect(!tick.stale && tick.title == tile.title && tick.state == .held && tick.breathes)
            }
        }
        // The words around the time stay where they were: the item and kind before it, "exclusive" after it.
        let exclusive = SlotTile.contents(pool([claim("a", "verify-app.sh orchard-ios S-12", age: 540, exclusive: true)]))[0]
        #expect(SlotTile.ticked(exclusive, elapsed: 2).status == "S-12 · verify-app.sh · 9 min · exclusive")
        #expect(SlotTile.ticked(exclusive, elapsed: 2).spoken == "a, verify-app.sh orchard-ios S-12, 9 min, exclusive")
        // A holder whose age was not read has no time to tick, and none is made up.
        let undated = SlotTile.contents(pool([claim("d", "undated", age: nil)]))[0]
        #expect(undated.running == nil && SlotTile.ticked(undated, elapsed: 5) == undated && !SlotTile.ticks(undated))
        // In the window the tile is redrawn once a whole second after the reading, until the stale age.
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let entries = Array(TickSchedule(from: start, ticks: true).entries(from: start.addingTimeInterval(0.4), mode: .normal))
        #expect(entries.first == start && entries.last == start.addingTimeInterval(SlotTile.tickLimit) && entries.count == 31)
        #expect(zip(entries, entries.dropFirst()).allSatisfy { $1.timeIntervalSince($0) == 1 })
        #expect(Array(TickSchedule(from: start, ticks: false).entries(from: start.addingTimeInterval(5), mode: .normal)) == [start])
        #expect(Array(TickSchedule(from: start, ticks: true).entries(from: start.addingTimeInterval(-0.5), mode: .normal)).prefix(2)
                == [start.addingTimeInterval(-0.5), start])
    }
    @Test func aStaleTimeStaysAtItsLastValueAndIsMarked() throws {
        let row = pool([claim("slot-1", "verify-app.sh alpha S-1", age: 60)], capacity: 2)
        let tile = SlotTile.contents(row)[0]
        // Past the stale age a reading not replaced stops at the last second it was current, and says so.
        for elapsed in [29.0, 29.99] {
            let last = SlotTile.ticked(tile, elapsed: elapsed)
            #expect(last.status == "S-1 · verify-app.sh · 89 s" && !last.stale, Comment(rawValue: "\(elapsed)"))
        }
        for elapsed in [30.0, 45, 600, .infinity] {
            let stopped = SlotTile.ticked(tile, elapsed: elapsed)
            #expect(stopped.status == "S-1 · verify-app.sh · 89 s" && stopped.stale, Comment(rawValue: "\(elapsed)"))
            #expect(stopped.spoken == "slot-1, verify-app.sh alpha S-1, 89 s, Last known", Comment(rawValue: "\(elapsed)"))
        }
        // A read kept from before, which is what a stale source shows, never ticks, and is marked however late it is drawn.
        let kept = SlotTile.contents(shown([row]).lastKnown(reason: "stale", ageSeconds: 70).pools[0])[0]
        #expect(kept.stale && !SlotTile.ticks(kept) && kept.status == "S-1 · verify-app.sh · 60 s")
        for elapsed in [0.0, 1, 45] { #expect(SlotTile.ticked(kept, elapsed: elapsed) == kept) }
        // In the window the same holder's reading kept from before stops the time where it was, and it stays there.
        let at = try #require(SlotTile.stoppedAt(from: tile.running, elapsed: 12.4, stopped: nil, to: kept.running))
        #expect(at == 72 && !SlotTile.continues(from: tile.running, to: kept.running))
        let held = SlotTile.ticked(kept, elapsed: 40, stoppedAt: at)
        #expect(held.status == "S-1 · verify-app.sh · 72 s" && held.stale && held.spoken.hasSuffix(", Last known"))
        #expect(SlotTile.stoppedAt(from: kept.running, elapsed: 30, stopped: at, to: kept.running) == at)
        // The mark is drawn: the stopped tile differs from the current one in the picture, beside its words.
        let current = try drawn(SlotFace(content: tile, travel: nil, given: 1, target: 0, position: 0), width: 200)
        let marked = try drawn(SlotFace(content: SlotTile.ticked(tile, elapsed: 0, stoppedAt: 100), travel: nil, given: 1, target: 0, position: 0),
                               width: 200)
        #expect(try largestStep(current, marked, wide: 200, high: current.height) > 1)
        // Every language says the stopped time is last known in words the catalog already had.
        for language in languages {
            let word = PreviewStrings.text("source.state.lastKnown", language: language)
            let worded = SlotTile.ticked(SlotTile.contents(row, language: language)[0], elapsed: 31)
            #expect(word != "source.state.lastKnown" && worded.spoken.hasSuffix(", " + word), Comment(rawValue: language))
        }
    }
    @Test func aHolderNothingConfirmsDoesNotTick() throws {
        let row = pool([claim("slot-1", "verify-app.sh alpha S-1", age: 100, confirmed: false)], capacity: 2)
        let tile = SlotTile.contents(row)[0]
        #expect(tile.state == .unconfirmed && tile.running == nil && !SlotTile.ticks(tile))
        for elapsed in [1.0, 1.9, 29, 45] { #expect(SlotTile.ticked(tile, elapsed: elapsed) == tile, Comment(rawValue: "\(elapsed)")) }
        #expect(tile.spoken.contains(ResourceText.running(100)) && !tile.spoken.contains(ResourceText.running(101)))
        // A confirmed holder that stops being confirmed takes the new reading's age and does not tick on from the old one.
        let before = SlotTile.contents(pool([claim("slot-1", "verify-app.sh alpha S-1", age: 98)], capacity: 2))[0]
        #expect(SlotTile.stoppedAt(from: before.running, elapsed: 2, stopped: nil, to: tile.running) == nil)
    }
    @Test func aNewReadingWithALowerAgeShowsThatAge() throws {
        let old = SlotTile.contents(pool([claim("slot-1", "verify-app.sh alpha S-1", age: 100)], capacity: 2))[0]
        let new = SlotTile.contents(pool([claim("slot-1", "verify-app.sh beta S-2", age: 90)], capacity: 2))[0]
        // The window had shown 105; the new reading says 90, and 90 is what it shows, at once.
        #expect(SlotTile.ticked(old, elapsed: 5).status == "S-1 · verify-app.sh · 105 s")
        #expect(!SlotTile.continues(from: old.running, to: new.running))
        #expect(SlotTile.stoppedAt(from: old.running, elapsed: 5, stopped: nil, to: new.running) == nil)
        #expect(SlotTile.ticked(new, elapsed: 0).status == "S-2 · verify-app.sh · 90 s")
        // A stopped time is let go by the next current reading, even one older than the stop.
        let kept = SlotTile.contents(shown([pool([claim("slot-1", "verify-app.sh alpha S-1", age: 100)], capacity: 2)])
            .lastKnown(reason: "stale", ageSeconds: 31).pools[0])[0]
        #expect(SlotTile.stoppedAt(from: kept.running, elapsed: 3, stopped: 129, to: new.running) == nil)
        // The same reading delivered again keeps counting from when it came.
        #expect(SlotTile.continues(from: old.running, to: old.running))
    }
    @Test func aSlightlyOlderRefreshOfTheSameHolderNeverRunsItsTimeBackwardsAndANewHolderStartsFresh() throws {
        let first = heldBy(86606, start: "Tue Dec  8 20:13:47 2026", age: 100)
        let running = try #require(first.running)
        #expect(running.holder == SlotTile.Holder(process: 86606, start: "Tue Dec  8 20:13:47 2026"))
        // The window has shown 105; the same process, read a little earlier by the Studio's next report, says 103.
        let shown = SlotTile.shownSeconds(running, elapsed: 5, clock: SlotTile.Clock())
        let older = heldBy(86606, start: "Tue Dec  8 20:13:47 2026", age: 103)
        #expect(shown == 105 && !SlotTile.continues(from: first.running, to: older.running))
        let clock = SlotTile.clock(from: first.running, shown: shown, to: older.running)
        #expect(clock == SlotTile.Clock(floor: 105))
        #expect(SlotTile.ticked(older, elapsed: 0, floor: clock.floor).status == "S-1 · verify-app.sh · 105 s")
        #expect(SlotTile.ticked(older, elapsed: 2, floor: clock.floor).status == "S-1 · verify-app.sh · 107 s")
        #expect(SlotTile.shownSeconds(try #require(older.running), elapsed: 2, clock: clock) == 107)
        // A higher age is adopted as read.
        #expect(SlotTile.clock(from: first.running, shown: shown, to: heldBy(86606, start: "Tue Dec  8 20:13:47 2026", age: 110).running) == SlotTile.Clock())
        // A new holder starts fresh: another process, or the same process ID with another start, which is a reused ID.
        for (name, other) in [("another process", heldBy(90001, start: "Tue Dec  8 20:13:47 2026", age: 2)),
                              ("reused process ID", heldBy(86606, start: "Wed Dec  9 07:00:00 2026", age: 2))] {
            let fresh = SlotTile.clock(from: first.running, shown: shown, to: other.running)
            #expect(SlotTile.sameHolder(running, try #require(other.running)) == false, Comment(rawValue: name))
            #expect(fresh == SlotTile.Clock() && SlotTile.ticked(other, elapsed: 0, floor: fresh.floor).status == "S-1 · verify-app.sh · 2 s",
                    Comment(rawValue: name))
        }
        // A holder named without a start, or not named at all as on a viewer, is never said to be the same, whatever its label says:
        // its age is taken as read, as before S-132.
        for (name, other) in [("no start", heldBy(86606, start: nil, age: 103)), ("no process", heldBy(nil, start: nil, age: 103))] {
            #expect(SlotTile.sameHolder(running, try #require(other.running)) == nil, Comment(rawValue: name))
            #expect(SlotTile.clock(from: first.running, shown: shown, to: other.running) == SlotTile.Clock(), Comment(rawValue: name))
        }
        #expect(SlotTile.sameHolder(try #require(heldBy(86606, start: nil, age: 1).running), try #require(heldBy(86606, start: nil, age: 1).running)) == nil)
        #expect(SlotTile.clock(from: nil, shown: 5, to: first.running) == SlotTile.Clock() && SlotTile.clock(from: first.running, shown: 5, to: nil) == SlotTile.Clock())
    }
    @Test func aStaleTimeFreezesAndResumesOnlyOnFreshEvidence() throws {
        let start = "Tue Dec  8 20:13:47 2026"
        let current = heldBy(86606, start: start, age: 60), kept = heldBy(86606, start: start, age: 60, kept: true)
        // The window has shown 72 when the Studio's reading goes stale: the same holder kept from before stops it there.
        let shown = SlotTile.shownSeconds(try #require(current.running), elapsed: 12.4, clock: SlotTile.Clock())
        let frozen = SlotTile.clock(from: current.running, shown: shown, to: kept.running)
        #expect(shown == 72 && frozen == SlotTile.Clock(stopped: 72))
        // While it is kept it stays there, marked, however late it is drawn, and the same reading delivered again changes nothing.
        #expect(SlotTile.continues(from: kept.running, to: kept.running))
        for elapsed in [0.0, 30, 600] {
            let drawn = SlotTile.ticked(kept, elapsed: elapsed, stoppedAt: frozen.stopped)
            #expect(drawn.status == "S-1 · verify-app.sh · 72 s" && drawn.stale, Comment(rawValue: "\(elapsed)"))
        }
        let keptRunning = try #require(kept.running)
        #expect(SlotTile.shownSeconds(keptRunning, elapsed: 50, clock: frozen) == 72)
        // Another kept reading of the same holder, at another age, keeps the stop: it is no fresh evidence.
        #expect(SlotTile.clock(from: kept.running, shown: 72, to: heldBy(86606, start: start, age: 61, kept: true).running) == SlotTile.Clock(stopped: 72))
        // Fresh evidence resumes the count from the stop, never below it: the same process read now at 70 s counts on from 72.
        let fresh = heldBy(86606, start: start, age: 70)
        let resumed = SlotTile.clock(from: kept.running, shown: 72, to: fresh.running)
        #expect(resumed == SlotTile.Clock(floor: 72))
        let first = SlotTile.ticked(fresh, elapsed: 0, floor: resumed.floor)
        #expect(first.status == "S-1 · verify-app.sh · 72 s" && !first.stale)
        #expect(SlotTile.ticked(fresh, elapsed: 1, floor: resumed.floor).status == "S-1 · verify-app.sh · 73 s")
        // A fresh reading past the stop is adopted as read, and a new holder after it starts fresh.
        #expect(SlotTile.clock(from: kept.running, shown: 72, to: heldBy(86606, start: start, age: 80).running) == SlotTile.Clock())
        #expect(SlotTile.clock(from: kept.running, shown: 72, to: heldBy(90001, start: start, age: 1).running) == SlotTile.Clock())
        // A holder nothing names, as on a viewer, freezes only where the kept age is the one it had (S-57), and is otherwise read.
        let anonymous = heldBy(nil, start: nil, age: 60)
        #expect(SlotTile.clock(from: anonymous.running, shown: 72, to: heldBy(nil, start: nil, age: 60, kept: true).running) == SlotTile.Clock(stopped: 72))
        #expect(SlotTile.clock(from: anonymous.running, shown: 72, to: heldBy(nil, start: nil, age: 64, kept: true).running) == SlotTile.Clock())
        // The S-57 entry point says the same.
        #expect(SlotTile.stoppedAt(from: current.running, elapsed: 12.4, stopped: nil, to: kept.running) == 72)
        #expect(SlotTile.stoppedAt(from: kept.running, elapsed: 3, stopped: 72, to: fresh.running) == nil)
    }
    @Test func aTravellingBoardTileSaysWhatStoodThereFirstAndWhatStandsThereLast() throws {
        let partial = try reading("pools-partial.json"), admitted = try reading("pools-admitted.json")
        let changes = PoolMotion.changes(from: ResourceReading(resources: partial.pools, queues: partial.queues),
                                         to: ResourceReading(resources: admitted.pools, queues: admitted.queues))
        let pool = try #require(admitted.pools.headlinePool), earlier = try #require(partial.pools.headlinePool)
        let tiles = SlotTile.contents(pool, waits: admitted.queues.waits), was = SlotTile.contents(earlier, waits: partial.queues.waits)
        let filled = try #require(tiles.first { $0.id == "slot-5" }), free = try #require(was.first { $0.id == "slot-5" })
        // The fill's first frame is the place as the reading before drew it, and no other tile has a before.
        #expect(SlotTile.before(filled, changes) == free && free.state == .free && filled.state == .held)
        #expect(tiles.filter { $0.id != "slot-5" }.allSatisfy { SlotTile.before($0, changes) == nil })
        #expect(SlotTile.before(filled, .none) == nil)
        // A release's first frame is the holder that left.
        let released = PoolMotion.changes(from: ResourceReading(resources: admitted.pools, queues: admitted.queues),
                                          to: ResourceReading(resources: partial.pools, queues: partial.queues))
        #expect(SlotTile.before(free, released) == filled)
        // Drawn: midway the words are the place before's, so the frame differs from a travel with no before; at the end the tile is
        // the place as it is always drawn, whatever stood there.
        for appearance in [CaptureAppearance.dark, .light] {
            func face(_ before: SlotTile.Content?, _ progress: Double) throws -> Capture {
                try drawn(SlotFace(content: filled, before: before, travel: .fill, given: progress, target: 0, position: 0, number: 5), width: 156,
                          appearance: appearance)
            }
            let rest = try drawn(SlotFace(content: filled, travel: nil, given: 1, target: 0, position: 0, number: 5), width: 156, appearance: appearance)
            let named = try face(free, 0.25), bare = try face(nil, 0.25), end = try face(free, 1)
            // Its first frame is the free place before as it is always drawn: its look, its ink and its words.
            let was = try drawn(SlotFace(content: free, travel: nil, given: 1, target: 0, position: 0, number: 5), width: 156, appearance: appearance)
            #expect(try largestStep(try face(free, 0), was, wide: 156, high: was.height) <= 1, Comment(rawValue: appearance.rawValue))
            #expect(try largestStep(named, bare, wide: 156, high: named.height) > 1, Comment(rawValue: appearance.rawValue))
            #expect(try largestStep(end, rest, wide: 156, high: rest.height) <= 1, Comment(rawValue: appearance.rawValue))
            // Halfway the place before is already fading and the place now coming in: neither picture is the other's.
            #expect(try largestStep(try face(free, 0.75), named, wide: 156, high: named.height) > 1, Comment(rawValue: appearance.rawValue))
        }
    }
    @Test func aPlainCaptureShowsTheAgeAsReadAndOneSecondOnShowsTheNextSecond() throws {
        let full = try pools("pools-full.json")
        for pool in full.pools {
            for tile in SlotTile.contents(pool) where tile.state == .held {
                let claim = try #require(pool.claims.first { $0.id == tile.id })
                #expect(SlotTile.ticked(tile, elapsed: MotionPoint.rest.elapsed) == tile, Comment(rawValue: tile.id))
                #expect(tile.status?.contains(ResourceText.running(try #require(claim.ageSeconds))) == true, Comment(rawValue: tile.id))
            }
        }
        // The tile reads the capture's point: drawn at rest twice it is one picture, and a second on its words differ.
        let tile = SlotTile.contents(pool([claim("slot-1", "verify-app.sh alpha S-1", age: 59)], capacity: 2))[0]
        func picture(_ elapsed: Double) throws -> Capture {
            try drawn(SlotTile(content: tile).environment(\.motionPoint, MotionPoint(progress: 1, elapsed: elapsed)), width: 200)
        }
        let rest = try picture(0), again = try picture(0), later = try picture(1)
        #expect(try largestStep(rest, again, wide: 200, high: rest.height) <= 1)
        #expect(try largestStep(rest, later, wide: 200, high: rest.height) > 1)
        // A free tile has no time, and a second changes nothing in it.
        let free = SlotTile.contents(pool([], slots: ["slot-1"], free: 1))[0]
        #expect(free.running == nil && SlotTile.ticked(free, elapsed: 1) == free)
    }
    @Test func fiftyNineSecondsToOneMinuteIsWordedInEveryLanguageWithNoKeyAdded() throws {
        let sixty = ["en": "60 s", "es": "60 s", "de": "60 s", "fr": "60 s", "ja": "60秒"]
        let two = ["en": "2 min", "es": "2 min", "de": "2 Min.", "fr": "2 min", "ja": "2分"]
        for language in languages {
            let at59 = SlotTile.contents(pool([claim("slot-1", "verify-app.sh alpha S-1", age: 59)], capacity: 2), language: language)[0]
            let at119 = SlotTile.contents(pool([claim("slot-1", "verify-app.sh alpha S-1", age: 119)], capacity: 2), language: language)[0]
            #expect(SlotTile.ticked(at59, elapsed: 1).status == "S-1 · verify-app.sh · " + (sixty[language] ?? ""), Comment(rawValue: language))
            #expect(SlotTile.ticked(at119, elapsed: 1).status == "S-1 · verify-app.sh · " + (two[language] ?? ""), Comment(rawValue: language))
            // Through the age keys the catalog already had: the ticked words are the running time of the new second.
            #expect(SlotTile.ticked(at59, elapsed: 1.5).status?.hasSuffix(ResourceText.running(60, language: language)) == true)
        }
        // No string is added: the catalog has no key for a tick, and the tile reads only keys it read before and the mark's.
        for language in languages {
            for name in ["tick", "ticking", "pools.tile.ticking", "pools.claim.stale"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: name, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + name))
            }
        }
    }

    // MARK: Resting on a tile (S-63)

    /// Every resting-text modifier a view's body applies, found by reading the body's structure: an offscreen host builds no
    /// accessibility tree to read, and a test must not put a window in front of anyone.
    private func restingTexts(_ value: Any, depth: Int = 0) -> [RestingText] {
        guard depth < 40 else { return [] }
        if let found = value as? RestingText { return [found] }
        return Mirror(reflecting: value).children.flatMap { restingTexts($0.value, depth: depth + 1) }
    }
    @Test func aLongLabelIsWholeWhenTheTileIsRestedOnAndCutInTheTile() throws {
        let long = "verify-app.sh orchard-ios " + String(repeating: "lantern-mac ", count: 8) + "harbour-ios S-12 coverage sweep tail-end"
        let label = String(long.prefix(120))
        #expect(label.count == 120)
        let row = pool([claim("slot-1", label, age: 540), claim("slot-2", "S-140", age: 95)], capacity: 3)
        let place = ResourceRowsContent.places(row)[0]
        let help = SlotTile.help(place, in: row)
        // Resting on it gives the whole label, then the slot, the pool and the time, on one line.
        #expect(help == "Held by: \(label) · slot-1 · Build slots · 9 min")
        // The tile is handed the whole label and cuts it only in the drawing: at a tile's width it is one line of a tile's height,
        // and the label is far wider than that line.
        let tile = SlotTile.contents(row)[0]
        #expect(tile.title == label)
        let alone = try drawn(SlotTile(content: tile, help: help), width: 92)
        #expect(alone.width == 92 && alone.height == Int(SlotTile.height))
        let natural = (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width
        #expect(natural > 92 * 4, Comment(rawValue: "\(natural)"))
        // The resting text changes nothing that is drawn.
        #expect(try largestStep(alone, try drawn(SlotTile(content: tile), width: 92), wide: 92, high: alone.height) <= 1)
    }
    @Test func eachKindOfTileGivesItsIdentifierAndItsStateWhenRestedOn() throws {
        let full = try pools("pools-full.json"), partial = try pools("pools-partial.json"), quiet = try quietPartial()
        func help(_ content: ResourceRowsContent, pool index: Int, place: Int) -> String {
            let pool = content.pools[index]
            return SlotTile.help(ResourceRowsContent.places(pool)[place], in: pool, reason: ResourceRows.unreadReason(content, pool))
        }
        // Held: the state with the whole label, then the slot, the pool and the time.
        #expect(help(full, pool: 0, place: 0) == "Held by: verify-app.sh orchard-ios S-12 · slot-1 · Build slots · 9 min")
        // A holder nothing confirms says so with its label.
        #expect(help(full, pool: 7, place: 5) == "Holder on record, not confirmed: verify-app.sh ghost · ios-6 · Simulator UI gate · 50 min")
        // Free: its slot and "free"; wasted, the waste's words in place of "free".
        #expect(help(quiet, pool: 0, place: 4) == "slot-5 · Build slots · Free")
        #expect(help(partial, pool: 0, place: 4) == "slot-5 · Build slots · Free while 5 wait")
        // Unread: its slot, "not read" and the source's reason, for a read kept after a failed one and for a pool not read.
        let kept = partial.lastKnown(reason: "adapterFailed", ageSeconds: 90)
        #expect(help(kept, pool: 0, place: 4) == "slot-5 · Build slots · Not read · Last read 90 s ago. Nothing shown here is current.")
        let unreadPool = Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: nil, state: "unknown", capacity: 6,
                              capacityOrigin: "configuration", held: nil, unknown: nil, free: nil, claims: [], slots: ["slot-1"], members: [],
                              waitsRecorded: true, waiting: nil)
        #expect(help(shown([unreadPool]), pool: 0, place: 0) == "slot-1 · Build slots · Not read · Unknown. No free place is shown.")
        let uncapped = Pool(id: "ui", poolClass: "reserved", claimKind: "physical", owner: nil, state: "available", capacity: nil,
                            capacityOrigin: "unknown", held: 0, unknown: 0, free: nil, claims: [], slots: ["ui-1"], members: [],
                            waitsRecorded: true, waiting: 0)
        #expect(help(shown([uncapped]), pool: 0, place: 0) == "ui-1 · UI test build · Not read · Capacity unknown")
        // An unlabelled, exclusive holder: the words for no label, and "exclusive" after its time.
        let odd = pool([claim("a", nil, age: 540, exclusive: true)])
        #expect(SlotTile.help(Place(id: "a", state: .held), in: odd) == "Held by: No label recorded · a · Build slots · 9 min · exclusive")
        // A free place its owner names no slot for has no identifier to give: its pool and "free".
        let gate = Pool(id: "gate", poolClass: "reserved", claimKind: "physical", owner: nil, state: "available", capacity: 2,
                        capacityOrigin: "configuration", held: 0, unknown: 0, free: 2, claims: [], slots: [], members: [], waitsRecorded: true, waiting: 0)
        #expect(ResourceRowsContent.places(gate).map { SlotTile.help($0, in: gate) } == ["Landing gates · Free", "Landing gates · Free"])
        // Ghosts: a ticket's whole name, its pool and its place in the owner's order; one nothing vouches for says so.
        let six = pool((1...6).map { claim("slot-\($0)", "job \($0)") }, capacity: 7)
        let ghosts = ResourceRows.ghosts(six, waits: [wait("t-1"), wait("t-2", state: "dead")] + (3...7).map { wait("t-\($0)") })
        #expect(ghosts[0].help == "t-1 · Build slots · Main lane · place 1 in its lane · 0 tickets served first · 30 s")
        #expect(ghosts[1].help == "t-2 · Build slots · Main lane · place 1 in its lane · 0 tickets served first · 30 s · ticket unreadable or its process is gone")
        #expect(ghosts.last?.help == "Build slots · +2 more")
        // Every tile of the fixtures, read now and kept, holds its identifier and its state in words.
        for content in [full, partial, kept] {
            for pool in content.pools {
                let reason = ResourceRows.unreadReason(content, pool)
                for place in ResourceRowsContent.places(pool) {
                    let text = SlotTile.help(place, in: pool, reason: reason)
                    let word = switch place.state {
                    case .held: "Held by: "
                    case .unconfirmed: "Holder on record, not confirmed: "
                    case .free: place.wasted ? "Free while" : "Free"
                    case .unread: "Not read"
                    }
                    let named = (pool.slots ?? []).contains(place.id)
                    #expect(text.contains(word) && (!named || text.contains(place.id)) && text.contains(ResourceText.pool(pool.id)), Comment(rawValue: text))
                }
            }
        }
    }
    @Test func aLabelWithANewlineOrAnEscapeSequenceIsShownEscapedOnOneLine() throws {
        let label = "build\nstep \u{1B}[31mred\u{1B}[0m\ttab\r\nend\u{2028}line \u{202E}txt.exe"
        let row = pool([claim("slot-1", label, age: 60)], capacity: 2)
        let help = SlotTile.help(ResourceRowsContent.places(row)[0], in: row)
        #expect(help == #"Held by: build\nstep \u{1B}[31mred\u{1B}[0m\ttab\r\nend\u{2028}line \u{202E}txt.exe · slot-1 · Build slots · 60 s"#)
        #expect(!help.unicodeScalars.contains(where: SlotTile.shownEscaped) && help.split(whereSeparator: \.isNewline).count == 1)
        // Nothing else is tidied: spaces, case, format specifiers, markup and links are as written, and none of them is followed.
        let plain = "  Two  spaces %@ %d **bold** [site](https://example.com) `rm -rf ~` "
        let other = pool([claim("slot-1", plain, age: 60)], capacity: 2)
        #expect(SlotTile.help(ResourceRowsContent.places(other)[0], in: other) == "Held by: \(plain) · slot-1 · Build slots · 60 s")
        // A slot's own name and a ticket's are escaped the same way.
        let odd = pool([claim("slot\t1", "job", age: 60)], capacity: 2)
        #expect(SlotTile.help(ResourceRowsContent.places(odd)[0], in: odd) == #"Held by: job · slot\t1 · Build slots · 60 s"#)
        let ghost = try #require(ResourceRows.ghosts(pool([claim("a", "job")], capacity: 2), waits: [wait("t\n1")]).first)
        #expect(ghost.help.hasPrefix(#"t\n1 · Build slots · "#) && ghost.title == "t\n1")
        // Only control characters, separators and direction overrides are escaped: other text in any script is as written.
        #expect(SlotTile.escaped("ビルド · Größe · ½ · 🚦") == "ビルド · Größe · ½ · 🚦")
    }
    @Test func theRestingTextIsTheAccessibilityHint() throws {
        let full = try pools("pools-full.json")
        let pool = full.pools[0]
        let tile = SlotTile.contents(pool)[0], help = SlotTile.help(ResourceRowsContent.places(pool)[0], in: pool)
        // One modifier gives a tile both, from one text: what resting shows and the hint VoiceOver and the keyboard read.
        let resting = try #require(RestingText(text: help).shown)
        #expect(resting.help == help && resting.hint == help)
        #expect(RestingText(text: nil).shown == nil && RestingText(text: "").shown == nil)
        // A tile handed its text applies that modifier once, with that text; a tile with none applies none that shows anything.
        #expect(restingTexts(SlotTile(content: tile, help: help).body).map(\.text) == [help])
        #expect(restingTexts(SlotTile(content: tile).body).allSatisfy { $0.shown == nil })
        // A ghost the same, with its own text.
        let ghost = try #require(ResourceRows.ghosts(pool, waits: [wait("t-1")]).first)
        #expect(restingTexts(GhostTile(ghost: ghost).body).map(\.text) == [ghost.help])
        // In a row, each tile is handed its own place's text.
        let helps = SlotTile.helps(pool)
        #expect(helps.count == 6 && helps.keys.sorted() == SlotTile.contents(pool).map(\.id).sorted())
        for (index, place) in ResourceRowsContent.places(pool).enumerated() {
            #expect(helps[place.id] == SlotTile.help(place, in: pool), Comment(rawValue: "\(index)"))
        }
    }
    @Test func theRestingTextResolvesInEveryLanguageFromKeysTheCatalogAlreadyHad() throws {
        let full = try pools("pools-full.json"), partial = try pools("pools-partial.json")
        let kept = partial.lastKnown(reason: "adapterFailed", ageSeconds: 90)
        for language in languages {
            let text = { PreviewStrings.text($0, language: language) }
            for key in SlotTile.helpKeys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            let numbered = full.pools[0]
            let age = try #require(numbered.claims.first { $0.id == "slot-1" }?.ageSeconds)
            let held = SlotTile.help(ResourceRowsContent.places(numbered)[0], in: numbered, language: language)
            #expect(held == [ResourceText.named("devices.claim.held", "verify-app.sh orchard-ios S-12", language: language), "slot-1",
                             text("pools.name.numbered"), ResourceText.running(age, language: language)].joined(separator: " · "), Comment(rawValue: held))
            let unread = SlotTile.help(ResourceRowsContent.places(kept.pools[0])[4], in: kept.pools[0],
                                       reason: ResourceRows.unreadReason(kept, kept.pools[0], language: language), language: language)
            #expect(unread.contains(text("pools.tile.unread")) && unread.contains(ResourceText.age(90, language: language)), Comment(rawValue: unread))
            let ghost = try #require(ResourceRows.ghosts(numbered, waits: [wait("t-1", state: "dead")], language: language).first)
            #expect(ghost.help.contains(text("queues.wait.unknown")) && ghost.help.contains(text("queues.lane.q")), Comment(rawValue: ghost.help))
            // No text is left as its key, in any place of any fixture, held, kept or unread.
            for content in [full, partial, kept] {
                for pool in content.pools {
                    for help in SlotTile.helps(pool, reason: ResourceRows.unreadReason(content, pool, language: language), language: language).values {
                        #expect(!["pools.", "devices.", "queues.", "MISSING"].contains(where: help.contains), Comment(rawValue: language + " " + help))
                    }
                }
            }
        }
        // The catalog gains none: no key for a resting text, a hover or a hint, and the tile's words are the four they were.
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: repository.appendingPathComponent("Resources/Localizable.xcstrings"))) as? [String: Any])
        let keys = try #require(root["strings"] as? [String: Any]).keys
        #expect(keys.filter { ["help", "hover", "hint", "resting", "tooltip"].contains(where: $0.lowercased().contains) } == ["pairing.command.help"])
        #expect(Set(keys.filter { $0.hasPrefix("pools.tile.") }) == ["pools.tile.free", "pools.tile.unread", "pools.tile.unconfirmed", "pools.tile.wasted"])
    }
    @Test func theOverviewExportCarriesTheRestingTextOfEveryPlace() throws {
        let partial = try pools("pools-partial.json")
        for content in [try pools("pools-full.json"), partial, partial.lastKnown(reason: "adapterFailed", ageSeconds: 90)] {
            for language in ["en", "ja"] {
                let object = try #require(JSONSerialization.jsonObject(with: try content.json(language: language)) as? [String: Any])
                let rows = try #require(object["pools"] as? [[String: Any]])
                #expect(rows.count == content.pools.count)
                for (row, pool) in zip(rows, content.pools) {
                    let places = try #require(row["places"] as? [[String: Any]])
                    let expected = ResourceRowsContent.places(pool)
                    #expect(places.map { $0["id"] as? String } == expected.map(\.id))
                    #expect(places.map { $0["help"] as? String } == expected.map {
                        SlotTile.help($0, in: pool, reason: ResourceRows.unreadReason(content, pool, language: language), language: language)
                    }, Comment(rawValue: pool.id))
                    #expect(places.allSatisfy { ($0["help"] as? String)?.isEmpty == false }, Comment(rawValue: pool.id))
                }
            }
            // Read back, the export is still the content it came from, and two exports of one state are the same bytes.
            #expect(try JSONDecoder().decode(ResourceRowsContent.self, from: try content.json()) == content && (try content.json()) == (try content.json()))
        }
        // The demonstration: the export for the full fixture lists each place's text.
        let full = try pools("pools-full.json")
        let text = String(decoding: try full.json(), as: UTF8.self)
        Attachment.record(Attachment(Data(text.utf8), named: "pools-full-overview-help.json"))
        #expect(text.contains(#""help" : "Held by: verify-app.sh orchard-ios S-12 · slot-1 · Build slots · 9 min""#))
    }
    // MARK: The tile's menu (S-64)
    @Test func aHeldTileOffersCopyProcessIDAndChoosingItWritesExactlyTheDigits() throws {
        let pasteboard = RecordingPasteboard()
        let held = SlotTile.contents(try pools("pools-full.json").pools[0])[0]
        #expect(held.state == .held && held.menu.map(\.action) == [.copyProcessID] && held.menu.allSatisfy(\.enabled))
        #expect(held.menu[0].title == "Copy Process ID")
        #expect(TileMenu.choose(held.menu[0], on: pasteboard, revealer: RecordingRevealer()) == .completed && pasteboard.written == ["86587"])
        #expect(pasteboard.written.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isNumber } })
        // A holder nothing confirms still has a process on record: the same entry.
        let unconfirmed = SlotTile.contents(try pools("pools-full.json").pools[7])[5]
        #expect(unconfirmed.state == .unconfirmed && unconfirmed.menu.map(\.value) == ["999999"])
    }
    @Test func aGatePlaceOffersBothEntriesAndEachCopiesItsOwnNumber() throws {
        let gate = try #require(try pools("pools-full.json").pools.first { $0.id == "gate" })
        let tile = SlotTile.contents(gate)[0]
        #expect(tile.id == "slot-gate-86593" && tile.menu.map(\.action) == [.copyProcessID, .copyRunnerProcessID])
        #expect(tile.menu.map(\.title) == ["Copy Process ID", "Copy Runner Process ID"])
        let pasteboard = RecordingPasteboard()
        let revealer = RecordingRevealer()
        for entry in tile.menu { TileMenu.choose(entry, on: pasteboard, revealer: revealer) }
        #expect(pasteboard.written == ["86595", "86593"])
    }
    @Test func freeUnreadAndGhostTilesHaveNoMenuAndAMissingProcessIDIsDisabled() throws {
        let partial = try pools("pools-partial.json")
        let free = SlotTile.content(Place(id: "slot-5", state: .free), in: partial.pools[0])
        let unread = SlotTile.contents(partial.lastKnown(reason: "adapterFailed", ageSeconds: 90).pools[0])[4]
        #expect(free.menu.isEmpty && unread.state == .unread && unread.menu.isEmpty)
        let row = pool([claim("slot-1", "verify-app.sh orchard-ios S-12")], free: 0)
        let ghosts = ResourceRows.ghosts(row, waits: [wait("t1"), wait("t2")])
        #expect(!ghosts.isEmpty && ghosts.allSatisfy { $0.menu.isEmpty })
        // A held place whose record names no process: the entry is there, disabled, and choosing it writes nothing.
        let bare = SlotTile.contents(row)[0]
        let pasteboard = RecordingPasteboard()
        #expect(bare.menu.map(\.action) == [.copyProcessID] && !bare.menu[0].enabled && bare.menu[0].value == nil)
        #expect(TileMenu.choose(bare.menu[0], on: pasteboard, revealer: RecordingRevealer()) == .disabled && pasteboard.written.isEmpty)
    }
    @Test func everyEntryIsACopyOrARevealAndTheRealPasteboardIsUntouched() throws {
        let before = NSPasteboard.general.changeCount
        // The allow-list: an entry of any other kind fails here.
        #expect(Set(TileMenu.Kind.allCases.map(\.rawValue)) == ["copy", "reveal"])
        #expect(TileMenu.Action.allCases.allSatisfy { [TileMenu.Kind.copy, .reveal].contains($0.kind) })
        for word in ["stop", "kill", "signal", "release", "prune", "retry", "cancel"] {
            #expect(!TileMenu.Action.allCases.contains { $0.rawValue.lowercased().contains(word) }, Comment(rawValue: word))
        }
        // Every tile of every fixture, its menu chosen in full, on the recording pasteboard only.
        let pasteboard = RecordingPasteboard()
        let revealer = RecordingRevealer()
        for name in ["pools-full.json", "pools-partial.json", "pools-admitted.json"] {
            for pool in try pools(name).pools { for tile in SlotTile.contents(pool) { for entry in tile.menu { TileMenu.choose(entry, on: pasteboard, revealer: revealer) } } }
        }
        #expect(!pasteboard.written.isEmpty && revealer.folders.isEmpty)
        #expect(NSPasteboard.general.changeCount == before)
    }
    @Test func menuEntriesAndUnavailableMessageExistInEveryLanguage() {
        for language in languages {
            let keys = TileMenu.Action.allCases.map(\.titleKey) + [TileMenu.worktreeUnavailableKey]
            let texts = keys.map { PreviewStrings.bundle(language).localizedString(forKey: $0, value: "MISSING", table: nil) }
            #expect(!texts.contains("MISSING") && Set(texts).count == keys.count, Comment(rawValue: language))
            if language != "en" {
                #expect(zip(keys, texts).allSatisfy { PreviewStrings.text($0) != $1 }, Comment(rawValue: language))
            }
        }
    }

    @Test func aRecordedWorktreeReachesTheHeldTileAndOnlyTheInjectedRevealer() throws {
        try withWorktreeRoots { approved, _, worktrees in
            let folder = approved.appendingPathComponent("job #1", isDirectory: true)
            let link = approved.appendingPathComponent("job alias", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
            let reported = worktrees.roots[0].appendingPathComponent("job alias", isDirectory: true)
            let report = try worktreeReport(path: reported.path)
            let fresh = ResourceRowsContent(report, failure: nil, ageSeconds: nil)
            let sent = try JSONDecoder().decode(ResourceRowsContent.self, from: JSONEncoder().encode(fresh))
            #expect(sent.pools.first?.claims.first?.workingDirectory == reported.path)
            let tile = try firstWorktreeTile(sent, worktrees: worktrees)
            #expect(tile.menu.map(\.action) == [.copyProcessID, .revealWorktree])
            let entry = try #require(tile.menu.last)
            #expect(entry.title == "Reveal Worktree in Finder" && entry.enabled && entry.action.kind == .reveal)
            let revealer = RecordingRevealer()
            let pasteboard = RecordingPasteboard()
            #expect(TileMenu.choose(entry, on: pasteboard, revealer: revealer, worktrees: worktrees) == .completed)
            let selected = try #require(revealer.folders.first)
            // Foundation may fold /private/var to /var when comparing the same temporary directory.
            #expect(selected.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path)
            #expect(revealer.folders.count == 1 && selected.lastPathComponent == folder.lastPathComponent && pasteboard.written.isEmpty)

            let kept = try firstWorktreeTile(fresh.lastKnown(reason: "stale", ageSeconds: 70), worktrees: worktrees)
            #expect(kept.menu.map(\.action) == [.copyProcessID])
            let unconfirmed = try firstWorktreeTile(worktreeReport(path: reported.path, holderState: "unknown"), worktrees: worktrees)
            #expect(unconfirmed.state == .unconfirmed && unconfirmed.menu.map(\.action) == [.copyProcessID])
        }
    }

    @Test func missingOrMalformedWorkingDirectoryMetadataLeavesTheCopyMenuIntact() throws {
        let worktrees = WorktreeLocations(roots: [])
        let legacy = try firstWorktreeTile(pools("pools-full.json"), worktrees: worktrees)
        #expect(legacy.menu.map(\.action) == [.copyProcessID])
        for path: Any? in [nil, NSNull(), 17, ["unexpected": true]] {
            let report = try worktreeReport(path: path)
            #expect(report.pools.first?.slots?.first?.holder?.workingDirectory?.value == nil)
            #expect(try firstWorktreeTile(report, worktrees: worktrees).menu == legacy.menu)
        }
        try withWorktreeRoots { approved, _, worktrees in
            let folder = approved.appendingPathComponent("job", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            for capability: Any? in [nil, false, "true"] {
                let report = try worktreeReport(path: folder.path, capability: capability)
                #expect(try firstWorktreeTile(report, worktrees: worktrees).menu == legacy.menu)
            }
        }
    }

    @Test func unapprovedPathsOfferNoReveal() throws {
        try withWorktreeRoots { approved, outside, worktrees in
            let across = approved.appendingPathComponent("external-link", isDirectory: true)
            let dangling = approved.appendingPathComponent("dangling-link", isDirectory: true)
            try FileManager.default.createSymbolicLink(at: across, withDestinationURL: outside)
            try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: outside.appendingPathComponent("missing"))
            let refused = ["job", approved.path + "/../work/job", outside.path, across.path,
                           across.path + "/missing", dangling.path, dangling.path + "/missing",
                           approved.path + "/job\0ignored", approved.path + "/" + String(repeating: "x", count: 1024)]
            for path in refused {
                let tile = try firstWorktreeTile(worktreeReport(path: path), worktrees: worktrees)
                #expect(tile.menu.map(\.action) == [.copyProcessID], Comment(rawValue: path))
            }
        }
    }

    @Test func choosingRevealAfterRemovalOrReplacementReportsUnavailableWithoutOpeningAnything() throws {
        try withWorktreeRoots { approved, outside, worktrees in
            let files = FileManager.default
            let folder = approved.appendingPathComponent("job", isDirectory: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
            let report = try worktreeReport(path: folder.path)
            let entry = try #require(firstWorktreeTile(report, worktrees: worktrees).menu.first { $0.action == .revealWorktree })
            let revealer = RecordingRevealer()
            let pasteboard = RecordingPasteboard()
            try files.removeItem(at: folder)
            #expect(try firstWorktreeTile(report, worktrees: worktrees).menu.contains(entry))
            #expect(TileMenu.choose(entry, on: pasteboard, revealer: revealer, worktrees: worktrees) == .worktreeUnavailable)
            try Data().write(to: URL(fileURLWithPath: folder.path))
            #expect(TileMenu.choose(entry, on: pasteboard, revealer: revealer, worktrees: worktrees) == .worktreeUnavailable)
            try files.removeItem(at: folder)
            try files.createSymbolicLink(at: folder, withDestinationURL: outside)
            #expect(TileMenu.choose(entry, on: pasteboard, revealer: revealer, worktrees: worktrees) == .worktreeUnavailable)
            #expect(revealer.folders.isEmpty && pasteboard.written.isEmpty)
        }
    }

    // MARK: Six stable places across the window (S-117)

    @Test func freeingTheThirdSlotKeepsEveryOtherPlacesOrderNumberSelectionAndRunningTime() throws {
        let ids = (1...6).map { "slot-\($0)" }
        // The sixth has run for over an hour, so its time is in two units ("1 h 5 min").
        let ages = [272, 77, 526, 166, 38, 3_900]
        let claims = zip(ids, ages).map { claim($0, "verify-app.sh orchard-ios S-\($1)", age: $1) }
        let before = SlotTile.contents(pool(claims, slots: ids))
        var released = claims
        released.remove(at: 2)
        let after = SlotTile.contents(pool(released, slots: ids, free: 1))
        // The same places in the same order, so each keeps its number (its position) and its key.
        #expect(before.map(\.id) == ids && after.map(\.id) == ids)
        #expect(after.indices.map { PlaceRow.number($0 + 1) } == ["01", "02", "03", "04", "05", "06"])
        // The third is free: hollow, and it says so. Every other tile is exactly what it was, running time and all.
        #expect(after[2].state == .free && PlaceRow.face(after[2]) == PlaceRow.Face(mark: .hollow, heading: nil, activity: nil, foot: "Free", footSymbol: nil))
        for index in [0, 1, 3, 4, 5] { #expect(after[index] == before[index], Comment(rawValue: ids[index])) }
        #expect(after[5].elapsed == ResourceText.running(3_900) && after[5].elapsed == "1 h 5 min")
        #expect(after[0].elapsed == ResourceText.running(272))
        // A selection is by key, so the fourth place stays selected and the third is not taken for it.
        let fourth = SlotSelection(key: SlotSelection.key(pool: "numbered", place: "slot-4"))
        #expect(SlotTile.selected(after[3], fourth) && !SlotTile.selected(after[2], fourth))
        // A tick moves each running time on by the same seconds; the freed place has none to tick.
        #expect(SlotTile.ticked(after[5], elapsed: 3).elapsed == ResourceText.running(3_903) && SlotTile.ticked(after[2], elapsed: 3) == after[2])
    }

    @Test func aConfirmedHoldIsYellowWithDarkTypeAndFreeUnreadUnconfirmedAndLastKnownDifferWithoutColour() throws {
        let held = SlotTile.content(Place(id: "slot-1", state: .held), in: pool([claim("slot-1", "verify-app.sh orchard-ios S-12")]))
        let face = PlaceRow.face(held)
        #expect(face.mark == .filled && face.heading == "orchard-ios" && face.activity == "S-12 · verify-app.sh" && face.foot == ResourceText.running(60))
        #expect(SlotTile.textRole(.held) == .heldText)
        // Drawn: the board's tile is the held colour, with the dark text role's ink on it.
        for appearance in [CaptureAppearance.dark, .light] {
            let yellow = try #require(Palette.held.value(in: appearance)), ink = try #require(Palette.heldText.value(in: appearance))
            let capture = try drawn(SlotTile(content: held, number: 1).fixedSize(horizontal: false, vertical: true), width: 156, appearance: appearance)
            let tiles = try capture.tiles(yellow)
            #expect(tiles.count == 1 && tiles.allSatisfy { $0.wide >= 150 && $0.high >= Int(PlaceRow.tileHeight) - 1 }, Comment(rawValue: "\(appearance) \(tiles)"))
            #expect(try capture.patches(ink).reduce(0) { $0 + $1.pixels } > 40, Comment(rawValue: "\(appearance)"))
        }
        // Each state that is not a confirmed hold carries its own mark or symbol and its own word, so none is told by colour.
        let mixed = pool([claim("slot-2", "verify-app.sh ghost", confirmed: false)], slots: ["slot-1", "slot-2", "slot-3"], free: 1, capacity: 3)
        let tiles = SlotTile.contents(mixed)
        let free = try #require(tiles.first { $0.state == .free }), unconfirmed = try #require(tiles.first { $0.state == .unconfirmed })
        let unread = SlotTile.content(Place(id: "slot-9", state: .unread), in: mixed)
        let stale = SlotTile.ticked(held, elapsed: 0, stoppedAt: 61)
        let faces = [held, free, unread, unconfirmed, stale].map(PlaceRow.face)
        let marks = faces.map { "\($0.mark) \($0.footSymbol ?? "-")" }
        #expect(Set(marks).count == faces.count, Comment(rawValue: "\(marks)"))
        #expect(faces[1].foot == "Free" && faces[2].foot == "Not read" && faces[3].foot == "Not confirmed")
        #expect(faces[2].mark == .symbol("questionmark.circle") && faces[3].mark == .symbol("person.fill.questionmark"))
        #expect(faces[4].mark == .filled && faces[4].footSymbol == ResourceRows.lastKnownSymbol && stale.stale)
        #expect(faces.allSatisfy { $0.foot?.isEmpty == false })
    }

    @Test func aLongProjectKeepsItsKindLegibleAndItsWholeTextReachable() throws {
        let label = "verify-app.sh a-project-whose-name-is-far-longer-than-any-tile-has-room-for S-99 (unit tests)"
        let shown = pool([claim("slot-1", label, age: 61)])
        let tile = SlotTile.content(Place(id: "slot-1", state: .held), in: shown)
        let face = PlaceRow.face(tile)
        // The project heads the tile and gives way in the middle; the item and the kind are a line of their own.
        #expect(face.heading == "a-project-whose-name-is-far-longer-than-any-tile-has-room-for" && face.activity == "S-99 · unit tests")
        // The whole label is spoken and is in the resting text.
        #expect(tile.spoken.contains(label) && SlotTile.help(Place(id: "slot-1", state: .held), in: shown).contains(label))
        // Drawn at the board's width the tile holds its four lines and is no wider than it is given.
        let capture = try drawn(SlotTile(content: tile, number: 1).fixedSize(horizontal: false, vertical: true), width: 156, appearance: .dark)
        let tiles = try capture.tiles(try #require(Palette.held.value(in: .dark)))
        #expect(tiles.count == 1 && tiles.allSatisfy { $0.wide <= 156 && $0.high <= Int(PlaceRow.tileHeight) + 1 }, Comment(rawValue: "\(tiles)"))
    }

    @Test func onlyAFullNumberedPoolSaysAtCapacity() throws {
        // Every numbered place occupied: at capacity. A holder nothing confirms still occupies its place.
        #expect(ResourceRows.atCapacity(try pools("pools-full.json")))
        #expect(!ResourceRows.atCapacity(try pools("pools-partial.json")))
        let dubious = pool([claim("slot-1", "verify-app.sh orchard-ios S-12"), claim("slot-2", "verify-app.sh ghost", confirmed: false)])
        #expect(ResourceRows.atCapacity(shown([dubious])))
        // A full reserved pool beside a numbered one with room is not.
        let room = pool([claim("slot-1", "verify-app.sh orchard-ios S-12")], slots: ["slot-1", "slot-2"], free: 1)
        let reserved = pool([claim("ui-1", "verify-app.sh harbour-ios --ui")], id: "ui", poolClass: "reserved")
        #expect(!ResourceRows.atCapacity(shown([room, reserved])) && !ResourceRows.atCapacity(shown([reserved])))
        // A figure kept from an earlier read is not said to be at capacity now, and neither is an unread pool.
        var kept = shown([dubious])
        kept.lastKnown = true
        #expect(!ResourceRows.atCapacity(kept) && !ResourceRows.atCapacity(.notObserved))
        // The board's words exist in every language.
        for language in languages {
            for key in [BoardSlots.titleKey, BoardSlots.atCapacityKey, BoardSlots.capacityKey] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
        }
    }

    // MARK: A waiting line beneath the slots (S-118)

    @Test func onTheBoardEveryTicketStandsInTheWaitingLineAndNoneBehindAPool() throws {
        let full = try reading("pools-full.json")
        let waits = ResourceRows.waits(full.queues)
        let gate = try #require(full.pools.pools.first { $0.id == "gate" }), ui = try #require(full.pools.pools.first { $0.id == "ui" })
        let numbered = try #require(full.pools.headlinePool)
        // Under the board's line no pool has a ticket or a fold behind it: the landing gate's one ticket is in the line.
        for pool in full.pools.pools {
            #expect(!ResourceRows.behind(pool, waits: waits, lineAbove: true).contains { $0.kind != .unrecorded }, Comment(rawValue: pool.id))
        }
        let line = WaitingLine.line(full.queues, numbered: numbered)
        #expect(line.entries.contains { $0.id == "1796760778-0086611" && $0.pool == "Landing gates" })
        // A pool whose owner records no waiters keeps its mark there, because unknown is never none.
        #expect(ResourceRows.behind(ui, waits: waits, lineAbove: true).map(\.kind) == [.unrecorded])
        // Where no line stands above them (the track capture) the rows still draw each ticket behind its pool.
        #expect(ResourceRows.behind(gate, waits: waits, lineAbove: false).map(\.id) == ["1796760778-0086611"])
        #expect(ResourceRows.behind(numbered, waits: waits, lineAbove: false).filter { $0.kind == .ticket }.count == 5)
        // Drawn: the board at 1024 × 768 has no dashed ghost beside the landing gates' two places.
        let board = try Capture(NativeCapture.png(overview(full.pools, queues: full.queues), appearance: .dark, size: CaptureSize(width: 1024, height: 768)))
        let ghosts = try ghostsDrawn(board, .dark)
        #expect(!ghosts.contains { $0.top < 420 && $0.left > 700 }, Comment(rawValue: "\(ghosts)"))
    }
    @Test func theLineStandsUnderThePlacesOnOneLineFromTheMargin() throws {
        let full = try reading("pools-full.json")
        for appearance in [CaptureAppearance.dark, .light] {
            let png = try NativeCapture.png(overview(full.pools, queues: full.queues), appearance: appearance, size: CaptureSize(width: 1024, height: 768))
            Attachment.record(Attachment(png, named: "s118-line-full-\(appearance).png"))
            let capture = try Capture(png)
            let places = try capture.tiles(try #require(Palette.held.value(in: appearance))).filter { $0.wide >= 150 && $0.top < 200 }
            #expect(places.count == 6, Comment(rawValue: "\(appearance) \(places)"))
            let bottom = try #require(places.map(\.bottom).max())
            // The heading is text-role ink on one line starting at the side margin, within the line's 40 points under the strips.
            let text = try capture.matcher(try #require(Palette.text.value(in: appearance)))
            let rows = (bottom + 1..<bottom + 60).filter { y in (22..<1002).contains { text($0, y) } }
            let first = try #require(rows.first), last = try #require(rows.last)
            #expect(first >= bottom + 12 && last - first <= 14, Comment(rawValue: "\(appearance) rows \(rows) under \(bottom)"))
            let left = try #require((0..<1024).first { x in rows.contains { text(x, $0) } })
            #expect((22...24).contains(left), Comment(rawValue: "\(appearance) left \(left)"))
        }
    }
    @Test func aFreedPlaceWithASamePoolWaitKeepsTheWasteMarker() throws {
        let full = try reading("pools-full.json"), partial = try reading("pools-partial.json")
        // Slot 5 is given back between the two readings, while tickets still wait for the numbered pool.
        #expect(PoolMotion.changes(from: full.pools, to: partial.pools).drained.map(\.place) == ["slot-5"])
        let numbered = try #require(partial.pools.headlinePool)
        let tiles = SlotTile.contents(numbered, waits: ResourceRows.waits(partial.queues))
        let freed = try #require(tiles.first { $0.id == "slot-5" })
        #expect(freed.state == .free && freed.wasted && freed.status?.hasPrefix(ResourceText.count("pools.tile.wasted", 5)) == true)
        // The board's tile is drawn in the waste role, and the line still says who waits for it.
        #expect(PlaceRow.tile(.free, wasted: true).edge == Palette.waste.color)
        let line = WaitingLine.line(partial.queues, numbered: numbered)
        #expect(line.entries.filter { $0.pool == nil }.count == 5 && line.heading == "6 waiting")
        // With nothing waiting for its pool the freed place is plainly free.
        let quiet = try quietPartial()
        #expect(SlotTile.contents(try #require(quiet.headlinePool), waits: []).first { $0.id == "slot-5" }?.wasted == false)
    }
    @Test func theFullListShowsEveryTicketWithItsPositionAndReason() throws {
        let full = try reading("pools-full.json")
        let line = WaitingLine.line(full.queues, numbered: full.pools.headlinePool)
        let one = WaitingLine(state: line.state, heading: line.heading, entries: Array(line.entries.prefix(1)))
        for appearance in [CaptureAppearance.dark, .light] {
            let list = try drawn(WaitingListView(line: line).background(Palette.surface.color).fixedSize(horizontal: false, vertical: true),
                                 width: WaitingListView.width, appearance: appearance)
            let short = try drawn(WaitingListView(line: one).fixedSize(horizontal: false, vertical: true), width: WaitingListView.width, appearance: appearance)
            // Six tickets, each with its own lines under it, take more room than one, and every one of them is drawn in words.
            #expect(list.height > short.height + 5 * 40, Comment(rawValue: "\(appearance) \(list.height) \(short.height)"))
            let read = try list.sRGBReader(), ground = try read(0, 0)
            let inked = try (0..<list.height).filter { y in try (0..<list.width).contains { Capture.steps(try read($0, y), ground) > 60 } }
            // Two lines of each ticket's words, at least, and words down to its last ticket's reason.
            #expect(inked.count > 6 * 2 * 8 && (inked.last ?? 0) > list.height - 40, Comment(rawValue: "\(appearance) \(inked.count) rows to \(inked.last ?? 0)"))
            let png = try NativeCapture.encode(ImageRenderer(content: WaitingListView(line: line).background(Palette.surface.color)
                .environment(\.colorScheme, appearance == .dark ? .dark : .light)).nsImage)
            Attachment.record(Attachment(png, named: "s118-full-list-\(appearance).png"))
        }
    }

    // MARK: Other resources' words (S-119)

    @Test func theOtherResourcesWordsAndSpokenRowsReadInFiveLanguagesWithTheirPlurals() throws {
        // Every key the block reads is in the catalog in each language, and translated.
        for key in ResourceMeters.keys {
            var seen = Set<String>()
            for language in languages {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key, Comment(rawValue: "\(language) \(key)"))
                // A plural's entry is its format, the same in every language: what it says is its count's forms, read below.
                seen.insert(ResourceMeters.pluralKeys.contains(key) ? ResourceText.count(key, 2, language: language) : value)
            }
            // The count is figures and a slash in every language; everything else is translated.
            #expect(key == ResourceMeters.countKey || seen.count > 1, Comment(rawValue: "\(key) is translated"))
        }
        // The board's names, as the study has them.
        #expect(ResourceMeters.named.map { ResourceMeters.name($0) } == ["Landing checks", "UI builds", "Interactive builds", "Mac UI tests", "Simulators"])
        #expect(ResourceMeters.name("zeta-farm", language: "de") == "zeta-farm" && ResourceMeters.name("render") == ResourceText.pool("render"))
        // Plural forms where the language has them: one free place and two, one waiting and two.
        let free = languages.map { (ResourceText.count(ResourceMeters.freeKey, 1, language: $0), ResourceText.count(ResourceMeters.freeKey, 2, language: $0)) }
        #expect(free.map(\.0) == ["1 free", "1 libre", "1 frei", "1 libre", "空き 1 件"] && free.map(\.1) == ["2 free", "2 libres", "2 frei", "2 libres", "空き 2 件"],
                Comment(rawValue: "\(free)"))
        let waiting = languages.map { ResourceText.count(ResourceMeters.waitingKey, 1, language: $0) + " | " + ResourceText.count(ResourceMeters.waitingKey, 3, language: $0) }
        #expect(waiting == ["1 waiting | 3 waiting", "1 en espera | 3 en espera", "1 wartet | 3 warten", "1 en attente | 3 en attente", "待機 1 件 | 待機 3 件"],
                Comment(rawValue: "\(waiting)"))
        // A row is heard as its name, its use, full where it is, what is free and who waits, in each language.
        let content = try quietPartial()
        let numbered = try #require(content.headlinePool)
        let gate = pool([claim("slot-gate-1", "Gate · east")], id: "gate", poolClass: "reserved", slots: ["slot-gate-1", "slot-gate-2"], free: 1)
        let ui = Pool(id: "ui", poolClass: "reserved", claimKind: "physical", owner: "build-lease", state: "available", capacity: 1,
                      capacityOrigin: "owner_fixed", held: 1, unknown: 0, free: 0, claims: [claim("slot-ui", "ui")], slots: ["slot-ui"], members: [],
                      waitsRecorded: false, waiting: nil)
        let rows = { (language: String) in ResourceMeters(shown([numbered, gate, ui]), language: language).rows }
        #expect(rows("en").map(\.spoken) == ["Landing checks, 1 of 2 in use, 1 free", "UI builds, 1 of 1 in use, Full, Waits not recorded"],
                Comment(rawValue: "\(rows("en").map(\.spoken))"))
        #expect(rows("de").map(\.spoken) == ["Landing-Prüfungen, 1 von 2 belegt, 1 frei", "UI-Builds, 1 von 1 belegt, Voll, Wartende nicht erfasst"],
                Comment(rawValue: "\(rows("de").map(\.spoken))"))
        for language in languages {
            for row in rows(language) {
                #expect(row.spoken.hasPrefix(ResourceMeters.name(row.id, language: language)), Comment(rawValue: "\(language) \(row.spoken)"))
                #expect(row.count == "\(row.segments.filter { $0.state != .free }.count) / \(row.segments.count)", Comment(rawValue: "\(language) \(row.count)"))
            }
            // The heading and the hint that a row opens its places.
            #expect(PreviewStrings.text(ResourceMeters.titleKey, language: language) != ResourceMeters.titleKey)
        }
        #expect(PreviewStrings.text(ResourceMeters.titleKey) == "Other resources" && PreviewStrings.text(ResourceMeters.openKey) == "Shows its places")
    }
}
