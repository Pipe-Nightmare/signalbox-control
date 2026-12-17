import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SignalboxControl

// The overview's text follows five named styles (S-36, S-117): one large numeral, titles, names, body text and monospace for
// identifiers. On the Mac each starts from the Studio board's reference size (D-52: a 36-point numeral, 17-point headings,
// 13-point body and secondary text) and follows the text size by its system text style's steps, with digits of one width
// in all four.
// The pictures are read from their own bytes.

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
/// The four view files the overview is drawn by, as this slice converted them.
private let converted = ["ResourceRows.swift", "SlotTile.swift", "PhysicalDeviceRows.swift", "StudioCard.swift"]

/// The overview as the service route draws it: the partial fixture's pools and tickets, and no device read.
@MainActor private func partialOverview() throws -> CardContent {
    let report = try PoolReport.decode(try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/pools-partial.json")))
    let pools = ResourceRowsContent(report, failure: nil, ageSeconds: nil)
    let queues = QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: [])
    return CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                          resources: ResourceReading(resources: pools, queues: queues)))).showing(.overview)
}
/// Any view drawn as a capture draws it, dark, at a text size: the colour scheme and the drawing appearance both named.
@MainActor private func picture<Content: View>(_ view: Content, size: DynamicTypeSize = .large, appearance: CaptureAppearance = .dark) throws -> Data {
    let renderer = ImageRenderer(content: view.environment(\.dynamicTypeSize, size).environment(\.colorScheme, appearance == .dark ? .dark : .light))
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        encoded = Result { try NativeCapture.encode(renderer.nsImage) }
    }
    return try encoded.get()
}
/// The overview capture at a text size: the card in the default capture's frame, as `NativeCapture` lays it out.
@MainActor private func overviewCapture(_ size: DynamicTypeSize, appearance: CaptureAppearance = .dark) throws -> Data {
    let frame = CaptureSize.standard.size
    return try picture(StudioCard(content: try partialOverview(), layout: CardLayout(size: frame)).frame(width: frame.width, height: frame.height),
                       size: size, appearance: appearance)
}
/// The width a piece of text takes in a style, as laid out: what a neighbour beside it is moved by.
@MainActor private func laidWidth(_ words: String, _ style: TypeStyle, size: DynamicTypeSize = .large) throws -> Int {
    try Capture(try picture(Text(verbatim: words).typeStyle(style).fixedSize(), size: size)).width
}

/// Which pixels of a picture are ink of one colour: within `near` steps of it in every channel.
private struct Ink {
    let width: Int, height: Int
    let on: [Bool]
    init(_ capture: Capture, _ colour: Palette.Value, near: Int = 48) throws {
        width = capture.width; height = capture.height
        var on = [Bool](repeating: false, count: width * height)
        let pixel = try capture.sRGBReader()
        for y in 0..<height { for x in 0..<width { on[y * width + x] = Capture.steps(try pixel(x, y), colour) <= near } }
        self.on = on
    }
    subscript(x: Int, y: Int) -> Bool { on[y * width + x] }
    var count: Int { on.filter { $0 }.count }
    /// The columns and rows holding any ink, or nil for none.
    var extent: (left: Int, right: Int, top: Int, bottom: Int)? {
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height { for x in 0..<width where self[x, y] { left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y) } }
        return right < 0 ? nil : (left, right, top, bottom)
    }
    /// Where `piece`'s ink is found whole in this ink, searched with its corner inside `region`: the best place and how
    /// far from whole it is there, as the share of the piece's ink pixels that differ. A piece cut, covered or
    /// squeezed differs in a large share of its pixels wherever it is looked for.
    func find(_ piece: Ink, cornerIn region: (x: Range<Int>, y: Range<Int>)) -> (x: Int, y: Int, off: Double) {
        var best = (x: -1, y: -1, off: Double.infinity)
        let inked = max(1, piece.count)
        for oy in region.y where oy >= 0 && oy + piece.height <= height {
            for ox in region.x where ox >= 0 && ox + piece.width <= width {
                var differ = 0
                for py in 0..<piece.height {
                    let row = (oy + py) * width + ox, own = py * piece.width
                    for px in 0..<piece.width where on[row + px] != piece.on[own + px] { differ += 1 }
                    if Double(differ) / Double(inked) >= best.off { break }
                }
                let off = Double(differ) / Double(inked)
                if off < best.off { best = (ox, oy, off) }
            }
        }
        return best
    }
}

@Suite(.serialized) @MainActor struct TypeScaleTests {
    @Test func eachStyleResolvesOnItsSystemTextStyleAndTheNumeralIsAClearStepAboveTheTitle() throws {
        // Five styles and no others: S-117 adds the names' tier (Greg, 2026-12-17).
        #expect(TypeStyle.allCases == [.numeral, .title, .name, .body, .identifier])
        // The board's reference sizes at the default text size (D-52, STUDIO-BOARD.md § Window): the headline numeral 36, section
        // headings 17, project and Studio names 15, and body and secondary text 13, which identifiers share. Headings, names and
        // the numeral are semibold.
        #expect(TypeStyle.allCases.map { TypeScale.pointSize($0) } == [36, 17, 15, 13, 13])
        #expect(TypeStyle.numeral.weight == .semibold && TypeStyle.title.weight == .semibold && TypeStyle.name.weight == .semibold
                && TypeStyle.body.weight == nil)
        // A name is proportional and sits between a heading and body text, in its size and in the height it draws.
        #expect(TypeStyle.name.design == .default && TypeScale.pointSize(.title) > TypeScale.pointSize(.name)
                && TypeScale.pointSize(.name) > TypeScale.pointSize(.body))
        // Body text is the Mac's own body size: only the numeral and the headings were retuned.
        #expect(TypeScale.pointSize(.body) == NSFont.preferredFont(forTextStyle: .body).pointSize)
        for style in TypeStyle.allCases {
            #expect(TypeScale.pointSize(style) == style.reference && TypeScale.defaultSize(style) == style.reference, Comment(rawValue: style.rawValue))
            // It draws: a word in it has ink.
            let drawn = try Capture(try picture(Text(verbatim: "Hg 5").typeStyle(style).foregroundStyle(Palette.text.color).fixedSize()))
            #expect(try Ink(drawn, try #require(Palette.text.value(in: .dark))).count > 20, Comment(rawValue: style.rawValue))
            // It follows the text size: larger at the largest accessibility size, smaller at the smallest.
            #expect(TypeScale.pointSize(style, .accessibility5) > TypeScale.pointSize(style, .large), Comment(rawValue: style.rawValue))
            #expect(TypeScale.pointSize(style, .xSmall) < TypeScale.pointSize(style, .large), Comment(rawValue: style.rawValue))
        }
        #expect(TypeStyle.numeral.textStyle == .largeTitle && TypeStyle.title.textStyle == .headline && TypeStyle.body.textStyle == .body)
        #expect(TypeStyle.identifier.design == .monospaced && TypeStyle.allCases.filter { $0.design == .monospaced } == [.identifier])
        // A clear step: the numeral is at least half as large again as a title, in its size and in the height it draws.
        #expect(TypeScale.pointSize(.numeral) >= 1.5 * TypeScale.pointSize(.title))
        let numeral = try Capture(try picture(Text(verbatim: "5 of 6").typeStyle(.numeral).fixedSize()))
        let title = try Capture(try picture(Text(verbatim: "5 of 6").typeStyle(.title).fixedSize()))
        #expect(Double(numeral.height) >= 1.5 * Double(title.height), Comment(rawValue: "\(numeral.height) \(title.height)"))
        // The large numeral grows less than body text does, as the system's own table has it, so it stays on its line.
        #expect(TypeScale.step(.accessibility5, for: .largeTitle) < TypeScale.step(.accessibility5) && TypeScale.step(.large) == 1)
        // The room text is drawn in grows by body text's step, and a tile with it.
        #expect(TypeScale.scaled(10, .large) == 10 && TypeScale.scaled(10, .accessibility5) > 30)
        #expect(SlotTile.height(.large) == SlotTile.height && SlotTile.height(.accessibility5) > SlotTile.height)
        #expect(SlotTile.minimumWidth(.large) == SlotTile.minimumWidth && SlotTile.minimumWidth(.accessibility5) > SlotTile.minimumWidth)
        // Every text size the system names has a step, and the steps rise with it.
        let steps = DynamicTypeSize.allCases.map { TypeScale.step($0) }
        #expect(steps == steps.sorted() && Set(steps).count == steps.count)
    }

    @Test func atTheLargestAccessibilitySizeTheHeadlineAndATileLabelAreUnclipped() throws {
        let largest = DynamicTypeSize.accessibility5
        let png = try overviewCapture(largest)
        Attachment.record(Attachment(png, named: "type-overview-partial-ax5-dark.png"))

        let capture = try Capture(png)
        let text = try #require(Palette.text.value(in: .dark)), held = try #require(Palette.held.value(in: .dark))
        let heldText = try #require(Palette.heldText.value(in: .dark))
        // Where the board's row starts in the default capture (S-117): at the card's margin, across the whole width.
        let column = Int(CardLayout.margin)

        // The headline's count, as it is drawn alone at that size on the row's own background, is found whole in the
        // capture, at the start of the board.
        let figure = String(try #require(try partialOverview().resources!.headline.occupied))
        let alone = try Capture(try picture(Text(verbatim: figure).tracking(-2).typeStyle(.numeral).foregroundStyle(Palette.text.color).fixedSize()
            .padding(2).background(Color(nsColor: .controlBackgroundColor)), size: largest))
        let headline = try Ink(alone, text)
        let found = try Ink(capture, text).find(headline, cornerIn: (column - 8..<column + 40, 40..<500))
        #expect(found.off <= 0.25 && found.x >= column - 2 && found.x + headline.width <= capture.width - Int(CardLayout.margin) + 2,
                Comment(rawValue: "headline \(figure) at \(found)"))

        // The tiles grew with the text: every held tile is as high as two lines of it need, and the board's places (S-117)
        // as high as their face scaled to that size.
        // A render runs off the bottom where the card is taller than the capture (B-09): only whole tiles are read.
        let tiles = try capture.tiles(held).filter { $0.bottom < capture.height - 3 }
        let tall = Int(SlotTile.height(largest)), place = Int(PlaceRow.height(largest))
        #expect(!tiles.isEmpty && tiles.allSatisfy { abs($0.high - tall) <= 2 || abs($0.high - place) <= 2 },
                Comment(rawValue: "\(tiles.map(\.high)) against \(tall) and \(place)"))
        // A short label ("S-140", the partial fixture's slot-2) is drawn whole inside its tile: the label drawn alone in its
        // tile's colours is found there. Since S-117 slot-2 is a place on the board, whose project name is set in the name
        // style, at the place's left padding, anywhere down its face.
        let label = try Capture(try picture(Text(verbatim: "S-140").tracking(-0.45).typeStyle(.name).foregroundStyle(Palette.heldText.color).fixedSize()
            .padding(2).background(Palette.held.color), size: largest))
        let labelInk = try Ink(label, heldText)
        let ink = try Ink(capture, heldText)
        let inTile = tiles.filter { abs($0.high - place) <= 2 }.map { tile in
            (tile, ink.find(labelInk, cornerIn: (tile.left - 2..<tile.left + 16, tile.top - 2..<tile.bottom - labelInk.height + 3)))
        }
        #expect(inTile.contains { $0.1.off <= 0.25 }, Comment(rawValue: "\(inTile.map(\.1))"))
        // No tile's words spill above or below it. In dark the held text is as dark as the surface, so this is read in light,
        // where the words are dark and what is around a tile is not.
        let lightPNG = try overviewCapture(largest, appearance: .light)
        Attachment.record(Attachment(lightPNG, named: "type-overview-partial-ax5-light.png"))
        let light = try Capture(lightPNG)
        let lightInk = try Ink(light, try #require(Palette.heldText.value(in: .light)), near: 24)
        let lightTiles = try light.tiles(try #require(Palette.held.value(in: .light))).filter { $0.bottom < light.height - 3 }
        #expect(lightTiles.count == tiles.count)
        for tile in lightTiles {
            let spill = (tile.left...tile.right).contains { x in
                [tile.top - 3, tile.top - 2, tile.bottom + 2, tile.bottom + 3].contains { y in y >= 0 && y < light.height && lightInk[x, y] }
            }
            #expect(!spill, Comment(rawValue: "\(tile)"))
        }
        // In a frame tall enough for all of it, every tile of the default capture is drawn whole at that size too: what does not
        // fit the default capture runs off its bottom (B-09), and nothing is dropped. The two pictures are the measure of how
        // much taller the card is at the largest size and at the largest size that is not an accessibility size.
        let standard = try Capture(try overviewCapture(.large)).tiles(held)
        for (size, name) in [(largest, "ax5"), (DynamicTypeSize.xxxLarge, "xxxl")] {
            let tallFrame = CGSize(width: CaptureSize.standard.size.width, height: 4000)
            let tallPNG = try picture(StudioCard(content: try partialOverview(), layout: CardLayout(size: tallFrame)).frame(width: tallFrame.width, height: tallFrame.height), size: size)
            Attachment.record(Attachment(tallPNG, named: "type-overview-partial-\(name)-tall-dark.png"))
            #expect(try Capture(tallPNG).tiles(held).count == standard.count, Comment(rawValue: name))
        }
        // The default size keeps the tiles as they were: the slice changes their words, not their room. The board's places
        // are their own height (S-117).
        #expect(!standard.isEmpty && standard.allSatisfy { abs($0.high - Int(SlotTile.height)) <= 1 || abs($0.high - Int(PlaceRow.tileHeight)) <= 1 },
                Comment(rawValue: "\(standard.map(\.high))"))
    }

    @Test func aSlotIdIsDrawnInMonospaceAndAJobLabelIsNot() throws {
        // A free slot's name is an identifier and a held place's label is a job's: the tile says which.
        let pool = ResourceRowsContent.Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: "build-lease", state: "available",
                                            capacity: 2, capacityOrigin: "configuration", held: 1, unknown: 0, free: 1,
                                            claims: [ResourceRowsContent.Claim(id: "slot-1", lease: "occupied", label: "verify app", liveness: "live",
                                                                               ageSeconds: 60, workload: nil, reason: nil, exclusive: false,
                                                                               processID: nil, runnerPID: nil)],
                                            slots: ["slot-1", "slot-2"], members: [], waitsRecorded: true, waiting: 0)
        let tiles = SlotTile.contents(pool)
        #expect(tiles.map(\.titleIsIdentifier) == [false, true])

        // Drawn: a first line of narrow letters and one of wide letters take the same width when it is a slot's name, and
        // not when it is a job's label.
        func firstLine(_ title: String, identifier: Bool, state: ResourceRowsContent.Place.State) throws -> Int {
            let content = SlotTile.Content(id: "x", pool: "numbered", state: state, title: title, titleIsIdentifier: identifier,
                                           symbol: SlotTile.symbol(state), status: nil, spoken: title)
            let capture = try Capture(try picture(SlotFace(content: content, travel: nil, given: 1, target: 0, position: 0).frame(width: 240)))
            let role = try #require(SlotTile.textRole(state).value(in: .dark))
            // The first line's ink, away from the tile's outline.
            let ink = try Ink(capture, role)
            var left = capture.width, right = -1
            for y in 3..<(capture.height - 3) { for x in 3..<(capture.width - 3) where ink[x, y] { left = min(left, x); right = max(right, x) } }
            return right - left
        }
        let narrowName = try firstLine("iiiiii", identifier: true, state: .free), wideName = try firstLine("MMMMMM", identifier: true, state: .free)
        let narrowLabel = try firstLine("iiiiii", identifier: false, state: .held), wideLabel = try firstLine("MMMMMM", identifier: false, state: .held)
        #expect(abs(narrowName - wideName) <= 3, Comment(rawValue: "slot names \(narrowName) \(wideName)"))
        #expect(wideLabel - narrowLabel >= 20, Comment(rawValue: "job labels \(narrowLabel) \(wideLabel)"))
        // The same holds for the styles themselves, laid out.
        #expect(try laidWidth("iiiiii", .identifier) == (try laidWidth("MMMMMM", .identifier)))
        #expect(try laidWidth("MMMMMM", .body) - (try laidWidth("iiiiii", .body)) >= 20)
    }

    @Test func aStateSymbolStandsBesideTheNameAndBelowOnlyWhereThereIsNoName() throws {
        // A state's word is longer than a running time, so in body text its symbol stands beside the place's name and the
        // word has the second line to itself. A place with no name to show keeps its symbol before its word.
        func tile(_ title: String?) throws -> (capture: Capture, ink: Ink) {
            let content = SlotTile.Content(id: "x", pool: "numbered", state: .free, title: title, titleIsIdentifier: true,
                                           symbol: SlotTile.symbol(.free), status: "Free", spoken: "Free")
            let capture = try Capture(try picture(SlotFace(content: content, travel: nil, given: 1, target: 0, position: 0).frame(width: 160)))
            return (capture, try Ink(capture, try #require(SlotTile.textRole(.free).value(in: .dark))))
        }
        /// The columns holding ink between two rows, away from the outline.
        func span(_ drawn: (capture: Capture, ink: Ink), rows: Range<Int>) -> Int {
            var left = drawn.capture.width, right = -1
            for y in rows { for x in 3..<(drawn.capture.width - 3) where drawn.ink[x, y] { left = min(left, x); right = max(right, x) } }
            return right - left
        }
        let named = try tile("slot-2"), unnamed = try tile(nil)
        let middle = Int(SlotTile.height) / 2
        // Named: the second line is the word alone, narrower than the first, which is the symbol and the name.
        let word = span(named, rows: (middle + 1)..<(named.capture.height - 3)), first = span(named, rows: 3..<middle)
        // Unnamed: its one line is the symbol and the word, wider than the word alone by at least the symbol.
        let alone = span(unnamed, rows: 3..<(unnamed.capture.height - 3))
        #expect(word > 0 && first > word && alone >= word + 10, Comment(rawValue: "word \(word), first line \(first), unnamed \(alone)"))
    }

    @Test func oneElevenAndEightEightyEightHaveEqualWidthInTheRunningTimeStyle() throws {
        // A running time is body text on its tile: "1:11" and "8:88" take one width, so a ticking time moves nothing beside it.
        for size in [DynamicTypeSize.large, .accessibility5] {
            for style in TypeStyle.allCases {
                #expect(try laidWidth("1:11", style, size: size) == (try laidWidth("8:88", style, size: size)), Comment(rawValue: "\(style) \(size)"))
            }
        }
        // Without one width for digits the two differ, so the check sees what it is for.
        let plainOne = try Capture(try picture(Text(verbatim: "1:11").font(.body).fixedSize())).width
        let plainEight = try Capture(try picture(Text(verbatim: "8:88").font(.body).fixedSize())).width
        #expect(plainOne != plainEight, Comment(rawValue: "\(plainOne) \(plainEight)"))
    }

    @Test func theConvertedFilesNameNoFontSizeAndNoCaptionTwo() throws {
        // Every font in the overview's four files comes from a style: no literal size, no caption2, no font named by hand.
        for name in converted {
            var source = try String(contentsOf: repository.appendingPathComponent("Apps/Control/" + name), encoding: .utf8)
            // The link panel shares the card's file and is converted by its own slice (S-39).
            if name == "StudioCard.swift", let start = source.range(of: "struct LinkPanel: View {"),
               let end = source.range(of: "private extension CaptureAppearance {") {
                source.removeSubrange(start.lowerBound..<end.lowerBound)
            }
            #expect(!source.contains(".caption2"), Comment(rawValue: name))
            #expect(!source.contains(".font("), Comment(rawValue: name))
            #expect(source.firstMatch(of: try Regex(#"size:\s*[0-9]"#)) == nil, Comment(rawValue: name))
            #expect(source.contains(".typeStyle("), Comment(rawValue: name))
        }
        // The scan sees what it is for.
        let sizeLiteral = try Regex(#"size:\s*[0-9]"#)
        #expect("x.font(.system(size: 14, weight: .medium))".firstMatch(of: sizeLiteral) != nil && "minimumScaleFactor(0.8)".firstMatch(of: sizeLiteral) == nil)
        // The style file names no font size by hand: its only sizes are the board's four references (D-52), each scaled by a step.
        let styles = try String(contentsOf: repository.appendingPathComponent("Apps/Control/TypeScale.swift"), encoding: .utf8)
        #expect(styles.firstMatch(of: sizeLiteral) == nil && !styles.contains(".caption2"))
    }

    @Test func noStringIsAdded() throws {
        // A style's name is the code's: no language's catalog holds it, and the style file looks no word up.
        for language in languages {
            for style in TypeStyle.allCases {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: style.rawValue, value: "MISSING", table: nil) == "MISSING",
                        Comment(rawValue: language + " " + style.rawValue))
            }
        }
        let styles = try String(contentsOf: repository.appendingPathComponent("Apps/Control/TypeScale.swift"), encoding: .utf8)
        #expect(!styles.contains("PreviewStrings") && !styles.contains("localized"))
    }
}
