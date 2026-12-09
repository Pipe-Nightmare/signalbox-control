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
/// A pool of places: its claims, the slots its owner lists (its claims' own unless said), and its free count.
private func pool(_ claims: [Claim], id: String = "numbered", poolClass: String = "numbered", slots: [String]? = nil, free: Int? = 0) -> Pool {
    Pool(id: id, poolClass: poolClass, claimKind: "physical", owner: "build-lease", state: "available", capacity: claims.count + (free ?? 0),
         capacityOrigin: "configuration", held: claims.count, unknown: 0, free: free, claims: claims, slots: slots ?? claims.map(\.id),
         members: [], waitsRecorded: true, waiting: 0)
}
private func allowance(_ id: String = "render", members: [String], capacity: Int? = 1) -> Pool {
    Pool(id: id, poolClass: "allowance", claimKind: "logicalReservation", owner: "build-lease", state: "available", capacity: capacity,
         capacityOrigin: "owner_default", held: members.count, unknown: 0, free: capacity.map { $0 - members.count }, claims: [], slots: [],
         members: members, waitsRecorded: true, waiting: 0)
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
            QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, queues: nil, queueFailure: "notObserved", queueAgeSeconds: nil))
}
/// A ticket waiting for a pool, in the owner's words.
private func wait(_ id: String, for pool: String = "numbered", age: Int? = 30, state: String = "waiting") -> QueuesContent.Wait {
    QueuesContent.Wait(id: id, kind: "resource", lane: "q", pool: pool, lanePosition: 1, ahead: 0, ageSeconds: age, workload: "build", alsoNeeds: nil,
                       admission: "slot", state: state, liveness: "live", reason: nil, reasonSource: "not_recorded", holders: [])
}
/// The ghosts drawn in a capture: patches of the surface colour a tile's size, set inside a row. The card's own
/// surface is one patch far wider than any tile.
private func ghostsDrawn(_ capture: Capture, _ appearance: CaptureAppearance) throws -> [Capture.Patch] {
    try capture.tiles(try #require(Palette.surface.value(in: appearance))).filter { $0.wide <= 400 && $0.high <= Int(SlotTile.height) + 2 }
}
/// One view drawn by itself, in the light values, at the width it is given and the height it asks for.
@MainActor private func drawn<Content: View>(_ view: Content, width: CGFloat) throws -> Capture {
    let renderer = ImageRenderer(content: view.frame(width: width).environment(\.colorScheme, .light))
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: .aqua)).performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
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
private func largestStep(_ one: Capture, from origin: (x: Int, y: Int) = (0, 0), _ other: Capture, wide: Int, high: Int) throws -> Int {
    let mine = try #require(one.bitmap.bitmapData), theirs = try #require(other.bitmap.bitmapData)
    try #require(origin.x + wide <= one.width && origin.y + high <= one.height && wide <= other.width && high <= other.height)
    var largest = 0
    for y in 0..<high {
        for x in 0..<wide {
            let here = (origin.y + y) * one.bitmap.bytesPerRow + (origin.x + x) * one.bitmap.samplesPerPixel
            let there = y * other.bitmap.bytesPerRow + x * other.bitmap.samplesPerPixel
            for channel in 0..<3 { largest = max(largest, abs(Int(mine[here + channel]) - Int(theirs[there + channel]))) }
        }
    }
    return largest
}
/// The fifth tile of the first line of held tiles: slot-5 of the numbered pool, where it is held.
private func fifth(_ capture: Capture, _ colour: Palette.Value) throws -> Capture.Patch {
    let held = try capture.tiles(colour)
    let top = try #require(held.map(\.top).min())
    let line = held.filter { $0.top == top }.sorted { $0.left < $1.left }
    try #require(line.count == 6)
    return line[4]
}
/// A service that hands out the readings it was given, one a fetch, and then has none left.
private final class Readings: ServiceEndpoint, @unchecked Sendable {
    private let lock = NSLock()
    private var left: [ServiceSnapshot]
    private let client = UUID()
    init(_ readings: [ResourceRowsContent]) {
        let epoch = UUID()
        left = readings.enumerated().map {
            ServiceSnapshot(epoch: epoch, revision: UInt64($0.offset + 1), admission: .open, clients: 1, work: [], studio: .notObserved,
                            resources: ResourceReading(resources: $0.element, queues: .notObserved))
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
        // The label as its source wrote it, whole, and the time the claim has run. A held tile has no symbol:
        // its fill and its label say it.
        #expect(numbered.map(\.title) == ["verify-app.sh orchard-ios S-12", "S-140", "verify-app.sh lantern-mac (render)",
                                           "canary:slice/s07-tide-table", "verify-app.sh harbour-ios (simulator reserved)", "coverage sweep"])
        #expect(numbered.map(\.status) == ["9 min", "95 s", "21 min", "61 s", "40 min", "12 s"])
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
                #expect(tile.title == claim.label && tile.status == ResourceText.running(age), Comment(rawValue: tile.id))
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
        #expect(unconfirmed == SlotTile.Content(id: "ios-6", pool: "ui-gate-ios", state: .unconfirmed, title: "verify-app.sh ghost", titleIsIdentifier: false,
                                                symbol: "person.fill.questionmark", status: "Not confirmed",
                                                spoken: "ios-6, holder not confirmed, verify-app.sh ghost, 50 min"))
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

        // Drawn: the partial fixture's free place, with nothing waiting, is a hollow tile the size of the held ones, and nothing fills it.
        let quiet = try quietPartial()
        for appearance in [CaptureAppearance.dark, .light] {
            let capture = try Capture(NativeCapture.png(overview(quiet), appearance: appearance))
            let held = try capture.tiles(try #require(Palette.held.value(in: appearance)))
            let outline = try #require(Palette.freeOutline.value(in: appearance))
            // Its outline is its edges; where a rounded corner blends into what is behind it they need not join up.
            let edges = try capture.patches(outline).filter { $0.wide >= 40 || $0.high >= 20 }
            let filled = try capture.tiles(outline)
            #expect(!edges.isEmpty && filled.isEmpty, Comment(rawValue: "\(appearance) \(edges)"))
            let ring = Capture.Patch(left: edges.map(\.left).min() ?? 0, top: edges.map(\.top).min() ?? 0, right: edges.map(\.right).max() ?? 0,
                                     bottom: edges.map(\.bottom).max() ?? 0, pixels: edges.map(\.pixels).reduce(0, +))
            // The fifth place of the first row: four held tiles to its left on its own line, one to its right.
            let line = held.filter { abs($0.top - ring.top) <= 1 }
            let beside = try #require(line.first)
            #expect(abs(ring.wide - beside.wide) <= 1 && abs(ring.high - beside.high) <= 1, Comment(rawValue: "\(appearance) \(ring) \(beside)"))
            #expect(ring.pixels * 4 < ring.wide * ring.high, Comment(rawValue: "\(appearance) \(ring)"))
            #expect(line.filter { $0.left < ring.left }.count == 4 && line.filter { $0.left > ring.left }.count == 1, Comment(rawValue: "\(appearance)"))
        }
    }

    @Test func aPoolWithTwelveHeldPlacesDrawsTwelveTiles() throws {
        let twelve = pool((1...12).map { claim("ios-\($0)", "verify-app.sh job \($0)", age: 60 * $0) }, id: "ui-gate-ios")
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
            #expect(heights.allSatisfy { abs($0 - Int(SlotTile.height)) <= 1 }, note)
            // The second line sits under the first, column for column.
            let first = held.filter { $0.top == tops.first }.map(\.left).sorted(), second = held.filter { $0.top == tops.last }.map(\.left).sorted()
            #expect(first == second, note)
        }
        // Tiles fill their row: a pool of two is two equal tiles as wide together as a line of six, and one holder is one tile.
        let mixed = try Capture(NativeCapture.png(overview(shown([twelve, pool([claim("g-1", "a"), claim("g-2", "b")], id: "gate"),
                                                                  pool([claim("u-1", "c")], id: "ui")])), appearance: .dark))
        let all = try mixed.tiles(try #require(Palette.held.value(in: .dark)))
        let lineTops = Set(all.map(\.top)).sorted()
        #expect(all.count == 15 && lineTops.count == 4, Comment(rawValue: "\(all)"))
        let six = all.filter { $0.top == lineTops[0] }, pair = all.filter { $0.top == lineTops[2] }, single = all.filter { $0.top == lineTops[3] }
        try #require(six.count == 6 && pair.count == 2 && single.count == 1)
        func span(_ line: [Capture.Patch]) -> Int { (line.map(\.right).max() ?? 0) - (line.map(\.left).min() ?? 0) + 1 }
        let across = span(six), pairAcross = span(pair), singleAcross = span(single)
        #expect(abs(pair[0].wide - pair[1].wide) <= 1 && pair[0].wide > 2 * six[0].wide, Comment(rawValue: "\(pair)"))
        #expect(abs(pairAcross - across) <= 1 && abs(singleAcross - across) <= 1, Comment(rawValue: "\(across) \(pairAcross) \(singleAcross)"))

        // A row too narrow for six wraps to more lines before any tile is narrower than its least width.
        let narrow = try drawn(ResourceRows(content: shown([pool([claim("a", "one"), claim("b", "two"), claim("c", "three"), claim("d", "four"),
                                                                 claim("e", "five"), claim("f", "six")])])), width: 220)
        let wrapped = try narrow.tiles(try #require(Palette.held.value(in: .light)))
        #expect(wrapped.count == 6 && Set(wrapped.map(\.top)).count == 3 && wrapped.allSatisfy { $0.wide >= Int(SlotTile.minimumWidth) },
                Comment(rawValue: "\(wrapped)"))
        // The two fixtures draw a tile a place: every held place, and the one nothing confirms.
        for name in ["pools-full.json", "pools-partial.json"] {
            let content = try pools(name)
            let places = content.pools.flatMap(ResourceRowsContent.places)
            let capture = try Capture(NativeCapture.png(overview(content), appearance: .dark))
            let heldDrawn = try capture.tiles(try #require(Palette.held.value(in: .dark))).count
            let unconfirmedDrawn = try capture.tiles(try #require(Palette.unconfirmed.value(in: .dark))).count
            #expect(heldDrawn == places.filter { $0.state == .held }.count, Comment(rawValue: name))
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
        #expect((18...28).contains(row) && one > none, Comment(rawValue: "\(none) \(one) \(both)"))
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
        let row = pool(labels.enumerated().map { claim("slot-\($0.offset + 1)", $0.element, age: 540) })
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
        let plain = pool(["a", "S-140", "coverage sweep", "b", "c", "d"].enumerated().map { claim("slot-\($0.offset + 1)", $0.element, age: 540) })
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
            #expect(SlotTile.contents(partial.pools[0], language: language)[0].title == "verify-app.sh orchard-ios S-12")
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
        let after = try Capture(NativeCapture.png(overview(full), appearance: .dark))
        let before = try Capture(NativeCapture.png(overview(partial), appearance: .dark))
        let tile = try fifth(after, held)
        let x = tile.left + 3, lower = tile.bottom - 3, upper = tile.top + 3
        // What is behind a hollow tile: the same pixel of the free tile the reading before drew.
        let behind = try before.colour(x, upper)
        let hollowBelow = try away(before, x, lower, behind)
        #expect(Capture.steps(behind, held) > 20 && hollowBelow <= 1)

        let midway = try Capture(NativeCapture.png(overview(full), appearance: .dark, point: at(0.5), changes: changes))
        let lowerPixel = try midway.colour(x, lower), upperPixel = try midway.colour(x, upper)
        #expect(Capture.steps(lowerPixel, held) <= 1, Comment(rawValue: lowerPixel.hex))
        #expect(Capture.steps(upperPixel, behind) <= 1, Comment(rawValue: upperPixel.hex))
        // It is filled from its lower edge to the height the spring gives, across its whole width.
        // The tile's own pixels run one row above and below the patch of whole rows: its blended edge.
        let edge = tile.top - 1
        for column in [x, (tile.left + tile.right) / 2, tile.right - 3] {
            let whole = try filled(after, x: column, from: edge, through: tile.bottom + 1, held)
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
        // Every other tile is where it was and as it was: only the place that changed moves.
        let others = try midway.tiles(held).filter { $0.high >= Int(SlotTile.height) - 1 }
        let whole = try after.tiles(held).count
        #expect(others.count == whole - 1)
        #expect(try largestStep(midway, after, wide: tile.left - 2, high: 760) <= 1)

        // Frame by frame it rises, and it ends full with its label: the strip the demonstration makes.
        let strip = try NativeCapture.strip(overview(full), appearance: .dark, points: PoolMotion.points(to: .rest, frames: 5), changes: changes)
        Attachment.record(Attachment(strip, named: "slot-fill-strip-five-dark.png"))
        let frames = try Capture(strip), band = Int(MotionStripMetrics.labelHeight)
        #expect(frames.width == 5 * 1100 && frames.height == 760 + band)
        let heights = try (0..<5).map { try filled(frames, x: $0 * 1100 + x, from: band + edge, through: band + tile.bottom + 1, held) }
        let fullHigh = try filled(after, x: x, from: edge, through: tile.bottom + 1, held)
        let rising = (0..<5).map { SlotTile.fillFraction(Double($0) / 4) }
        #expect(heights.first == 0 && heights.last == fullHigh && zip(heights, heights.dropFirst()).allSatisfy { $0 < $1 }, Comment(rawValue: "\(heights)"))
        #expect(zip(heights, rising).allSatisfy { about($0, $1, of: fullHigh) }, Comment(rawValue: "\(heights) \(fullHigh)"))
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
        let ghost = try #require(try Capture(NativeCapture.png(overview(now), appearance: .dark)).tiles(unconfirmed).first)
        let arriving = try Capture(NativeCapture.png(overview(now), appearance: .dark, point: at(0.5), changes: arrived))
        let ghostWhole = try filled(try Capture(NativeCapture.png(overview(now), appearance: .dark)), x: ghost.left + 3, from: ghost.top - 1, through: ghost.bottom + 1, unconfirmed)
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
                let plain = try Capture(NativeCapture.png(overview(reading), appearance: appearance))
                let end = try Capture(NativeCapture.png(overview(reading), appearance: appearance, point: at(1), changes: changes))
                let apart = try largestStep(end, plain, wide: 1100, high: 760)
                #expect(apart <= 1, Comment(rawValue: "\(appearance) \(changes) \(apart)"))
            }
        }
        // So what the tile says at the end is what it always says: a state is in its words and its symbol, never only in the movement.
        let filledTile = SlotTile.contents(full.pools[0])[4], drainedTile = SlotTile.contents(partial.pools[0])[4]
        #expect(SlotTile.travel(filledTile, taken) == .fill && filledTile.state == .held && filledTile.title == "verify-app.sh harbour-ios (simulator reserved)")
        #expect(filledTile.status == "40 min" && filledTile.spoken == "slot-5, verify-app.sh harbour-ios (simulator reserved), 40 min")
        // Five tickets wait for the pool it drains in, so it ends as the free tile marked as waste (S-33).
        #expect(SlotTile.travel(drainedTile, released) == .drain && drainedTile.state == .free && drainedTile.symbol == ResourceRows.wasteSymbol)
        #expect(drainedTile.status == "Free while 5 wait" && drainedTile.spoken == "slot-5, Free while 5 wait" && drainedTile.wasted)

        // A drain, frame by frame: full of the held colour, part-filled midway, and hollow with its words at the end.
        let held = try #require(Palette.held.value(in: .dark)), outline = try #require(Palette.waste.value(in: .dark))
        let tile = try fifth(try Capture(NativeCapture.png(overview(full), appearance: .dark)), held)
        let x = tile.left + 3
        let strip = try NativeCapture.strip(overview(partial), appearance: .dark, points: PoolMotion.points(to: .rest, frames: 5), changes: released)
        Attachment.record(Attachment(strip, named: "slot-drain-strip-five-dark.png"))
        let frames = try Capture(strip), band = Int(MotionStripMetrics.labelHeight)
        let heights = try (0..<5).map { try filled(frames, x: $0 * 1100 + x, from: band + tile.top - 1, through: band + tile.bottom + 1, held) }
        let whole = try filled(try Capture(NativeCapture.png(overview(full), appearance: .dark)), x: x, from: tile.top - 1, through: tile.bottom + 1, held)
        let falling = (0..<5).map { SlotTile.drainFraction(Double($0) / 4) }
        // Full at the start (its blended lower edge is drawn over the hollow outline, so up to two rows short), empty at the end, falling between.
        #expect(heights.last == 0 && zip(heights, heights.dropFirst()).allSatisfy { $0 >= $1 } && heights[1] > heights[3], Comment(rawValue: "\(heights)"))
        #expect(zip(heights, falling).allSatisfy { about($0, $1, of: whole) } && heights[2] > 0 && heights[2] < whole - 4, Comment(rawValue: "\(heights) \(whole)"))
        // The last frame is the plain capture of the reading in which the place is free, and its outline is the free tile's,
        // in the waste role while work waits for the pool (S-33).
        let plain = try Capture(NativeCapture.png(overview(partial), appearance: .dark))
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
            let png = try NativeCapture.png(overview(full.pools, queues: full.queues), appearance: appearance)
            Attachment.record(Attachment(png, named: "ghost-tiles-full-\(appearance.rawValue).png"))
            let capture = try Capture(png)
            let held = try capture.tiles(try #require(Palette.held.value(in: appearance)))
            let ghosts = try ghostsDrawn(capture, appearance)
            let note = Comment(rawValue: "\(appearance) \(ghosts)")
            let tops = Set(held.map(\.top)).sorted()
            let first = held.filter { $0.top == tops[0] }.sorted { $0.left < $1.left }
            try #require(first.count == 6, note)
            let behind = ghosts.filter { $0.top > first[0].bottom && $0.top < first[0].bottom + Int(SlotTile.height) }.sorted { $0.left < $1.left }
            #expect(behind.count == 5, note)
            for (ghost, tile) in zip(behind, first) {
                #expect(abs(ghost.left - tile.left) <= 2 && abs(ghost.wide - tile.wide) <= 2, Comment(rawValue: "\(appearance) \(ghost) \(tile)"))
            }
            let gates = held.filter { $0.top == tops[1] }.sorted { $0.left < $1.left }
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
                                   status: "Waits not recorded", spoken: "Waits not recorded")])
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
            let current = try ghostsDrawn(try Capture(NativeCapture.png(overview(full.pools, queues: full.queues), appearance: appearance)), appearance)
            let keptPng = try NativeCapture.png(overview(keptPools, queues: keptQueues), appearance: appearance)
            Attachment.record(Attachment(keptPng, named: "ghost-tiles-kept-\(appearance.rawValue).png"))
            let kept = try ghostsDrawn(try Capture(keptPng), appearance)
            #expect(current.count == 10 && kept.isEmpty, Comment(rawValue: "\(appearance) \(current.count) \(kept)"))
        }
    }

    @Test func fortyWaitingTicketsDrawTheMostAndOneTileWithTheExactRest() throws {
        let six = pool((1...6).map { claim("slot-\($0)", "job \($0)") })
        let forty = (1...40).map { wait("t-\($0)") }
        let ghosts = ResourceRows.ghosts(six, waits: forty)
        // The most drawn, in order, then one tile whose count is the rest exactly.
        #expect(SlotTile.mostGhosts == 5 && ghosts.count == SlotTile.mostGhosts + 1)
        #expect(ghosts.prefix(5).map(\.id) == (1...5).map { "t-\($0)" } && ghosts.prefix(5).allSatisfy { $0.kind == .ticket })
        #expect(ghosts.last == SlotTile.Ghost(kind: .more, id: "numbered#more", pool: "numbered", title: nil, symbol: "ellipsis",
                                              status: "+35 more", spoken: "+35 more"))
        // Exactly at the most nothing folds; one past it folds one.
        #expect(ResourceRows.ghosts(six, waits: Array(forty.prefix(5))).map(\.kind) == Array(repeating: .ticket, count: 5))
        #expect(ResourceRows.ghosts(six, waits: Array(forty.prefix(6))).last?.status == "+1 more")
        // The count of the rest is only of this pool's tickets.
        #expect(ResourceRows.ghosts(six, waits: forty + (1...9).map { wait("g-\($0)", for: "gate") }).last?.status == "+35 more")

        // Drawn at the overview's width: six held tiles on one line and, under them, five ghosts and the fold.
        let rows = try drawn(ResourceRows(content: shown([six]), waits: forty), width: 588)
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
            let with = try Capture(NativeCapture.png(overview(full.pools, queues: full.queues), appearance: appearance))
            let without = try Capture(NativeCapture.png(overview(full.pools), appearance: appearance))
            // The same held tiles and the same meters, mark for mark: the ghosts take no place and fill nothing. A meter's
            // mark is a patch of the held colour eight points high and at most the meter's width.
            func marks(_ capture: Capture) throws -> Int {
                try capture.patches(heldColour).filter { (7...9).contains($0.high) && $0.wide <= Int(ResourceRows.meterWidth) && $0.pixels + 2 >= $0.wide * $0.high }.count
            }
            let marksWith = try marks(with), marksWithout = try marks(without)
            #expect(marksWith == marksWithout && marksWith >= 4, Comment(rawValue: "\(appearance) \(marksWith) \(marksWithout)"))
            let tilesWith = try with.tiles(heldColour).count, tilesWithout = try without.tiles(heldColour).count
            #expect(tilesWith == 16 && tilesWithout == 16)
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
}
