import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SignalboxControl

// Each pool is a row of large tiles naming its job (S-27): a held tile says its holder's label and its
// running time, every other tile says its state in a symbol and a word, every place is drawn however many
// there are, and an allowance with no member is one line. The pictures are read from their own bytes.

private typealias Pool = ResourceRowsContent.Pool
private typealias Claim = ResourceRowsContent.Claim
private typealias Place = ResourceRowsContent.Place

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func pools(_ name: String) throws -> ResourceRowsContent {
    let report = try PoolReport.decode(try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name)))
    return ResourceRowsContent(report, failure: nil, ageSeconds: nil)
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
/// The overview as the service route draws it, with these pools and no device read.
@MainActor private func overview(_ resources: ResourceRowsContent) -> CardContent {
    CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                   resources: ResourceReading(resources: resources, queues: .notObserved)))).showing(.overview)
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
        // Free: hollow, naming its slot.
        let free = SlotTile.contents(partial.pools[0])[4]
        #expect(free == SlotTile.Content(id: "slot-5", state: .free, title: "slot-5", titleIsIdentifier: true, symbol: "square.dashed",
                                         status: "Free", spoken: "slot-5, Free"))
        // Unconfirmed: its own symbol and word, with its label; the sentence the word stands for is spoken in full, with its age.
        let unconfirmed = SlotTile.contents(full.pools[7])[5]
        #expect(unconfirmed == SlotTile.Content(id: "ios-6", state: .unconfirmed, title: "verify-app.sh ghost", titleIsIdentifier: false,
                                                symbol: "person.fill.questionmark", status: "Not confirmed",
                                                spoken: "ios-6, holder not confirmed, verify-app.sh ghost, 50 min"))
        // Unread: the unknown symbol, its word and the slot's name; no holder's label, because nothing current names one.
        let kept = partial.lastKnown(reason: "adapterFailed", ageSeconds: 90)
        let unread = SlotTile.contents(kept.pools[0])[4]
        #expect(unread == SlotTile.Content(id: "slot-5", state: .unread, title: "slot-5", titleIsIdentifier: true, symbol: "questionmark.circle",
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

        // Drawn: the partial fixture's free place is a hollow tile the size of the held ones, and nothing fills it.
        for appearance in [CaptureAppearance.dark, .light] {
            let capture = try Capture(NativeCapture.png(overview(partial), appearance: appearance))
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
        let partial = try pools("pools-partial.json")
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
}
