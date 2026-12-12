import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SignalboxControl
// A changed count rolls to its new value (S-58): the old digit rolls out and the new one in, upward for an increase and
// downward for a decrease, and only digits that changed move. The layout is a pure function of the old text, the new
// text and S-29's progress; the pictures are read from their own bytes.
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func pools(_ name: String) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name))), failure: nil, ageSeconds: nil)
}
private typealias Segment = RollingNumeral.Segment
/// A view drawn once, dark, at one point per pixel.
@MainActor private func render(_ view: some View, point: MotionPoint = .rest, changes: PoolMotion.Changes = .none) throws -> Capture {
    let renderer = ImageRenderer(content: view.environment(\.motionPoint, point).environment(\.poolChanges, changes)
        .environment(\.colorScheme, .dark).background(Palette.surface.color))
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
    return try Capture(try encoded.get())
}
/// How many pixels of these columns and rows differ between two pictures by more than one step.
private func differing(_ one: Capture, _ other: Capture, columns: Range<Int>, rows: Range<Int>) throws -> Int {
    let firstPixel = try one.sRGBReader(), secondPixel = try other.sRGBReader()
    var count = 0
    for y in rows { for x in columns where Capture.steps(try firstPixel(x, y), try secondPixel(x, y)) > 1 { count += 1 } }
    return count
}
/// The count as the headline draws it: the numeral style, on one line.
@MainActor private func numeral(_ old: String?, _ new: String, at progress: Double) -> some View {
    RollingText(old: old, new: new, given: progress, target: 0, position: 0).typeStyle(.numeral).lineLimit(1).fixedSize()
}

@Suite(.serialized) @MainActor struct RollingNumeralTests {
    @Test func fiveToSixAtTheMidpointShowsBothNumeralsInPartClippedToOneLineAndAtTheEndOnlyTheSix() throws {
        #expect(RollingNumeral.segments(from: "5 of 6", to: "6 of 6") == [.roll(old: "5", new: "6", direction: .up), .still(" of 6")])
        #expect(RollingNumeral.frame(.up, 0.5) == RollingNumeral.Frame(oldOffset: -0.5, newOffset: 0.5, oldOpacity: 0.5, newOpacity: 0.5))
        #expect(RollingNumeral.frame(.up, 0) == RollingNumeral.Frame(oldOffset: 0, newOffset: 1, oldOpacity: 1, newOpacity: 0))
        #expect(RollingNumeral.frame(.up, 1) == RollingNumeral.Frame(oldOffset: -1, newOffset: 0, oldOpacity: 0, newOpacity: 1))
        let five = try render(Text(verbatim: "5 of 6").typeStyle(.numeral).fixedSize()), six = try render(Text(verbatim: "6 of 6").typeStyle(.numeral).fixedSize())
        let midway = try render(numeral("5 of 6", "6 of 6", at: 0.5)), end = try render(numeral("5 of 6", "6 of 6", at: 1))
        // One line high, however far the digits are moved: what leaves and what arrives is cut off at the line's edges.
        #expect(midway.height == six.height && midway.width == six.width, Comment(rawValue: "\(midway.width)x\(midway.height) \(six.width)x\(six.height)"))
        // At the midpoint the first digit's place is neither the 5 nor the 6; the rest of the text is the 6's own.
        let digit = 0..<(six.width / 6), rest = (six.width / 3)..<six.width, rows = 0..<six.height
        #expect(try differing(midway, five, columns: digit, rows: rows) > 10 && differing(midway, six, columns: digit, rows: rows) > 10)
        #expect(try differing(midway, six, columns: rest, rows: rows) == 0)
        // At the end it is exactly the plain text.
        #expect(try end.width == six.width && end.height == six.height && differing(end, six, columns: 0..<six.width, rows: rows) == 0)
    }
    @Test func nineToTenRollsIntoTwoDigitsWithoutMovingTheTextAfterIt() throws {
        #expect(RollingNumeral.segments(from: "9 of 10", to: "10 of 10")
                == [.roll(old: nil, new: "1", direction: .up), .roll(old: "9", new: "0", direction: .up), .still(" of 10")])
        let midway = try render(numeral("9 of 10", "10 of 10", at: 0.5)), ten = try render(Text(verbatim: "10 of 10").typeStyle(.numeral).fixedSize())
        // Two digits wide all the way, so " of 10" stands where it will stand.
        #expect(midway.width == ten.width && midway.height == ten.height, Comment(rawValue: "\(midway.width) \(ten.width)"))
        let after = (ten.width * 3 / 8)..<ten.width
        #expect(try differing(midway, ten, columns: after, rows: 0..<ten.height) == 0)
        // And the other way, a digit lost at the front.
        #expect(RollingNumeral.segments(from: "10 of 10", to: "9 of 10")
                == [.roll(old: "1", new: nil, direction: .down), .roll(old: "0", new: "9", direction: .down), .still(" of 10")])
    }
    @Test func aDecreaseRollsTheOtherWayAndAnUnchangedValueDoesNotMove() throws {
        #expect(RollingNumeral.segments(from: "6 of 6", to: "5 of 6") == [.roll(old: "6", new: "5", direction: .down), .still(" of 6")])
        let down = RollingNumeral.frame(.down, 0.25), up = RollingNumeral.frame(.up, 0.25)
        // Up: the old digit leaves upward and the new one rises from below. Down: the reverse.
        #expect(up.oldOffset < 0 && up.newOffset > 0 && down.oldOffset > 0 && down.newOffset < 0)
        #expect(down.oldOffset == -up.oldOffset && down.newOffset == -up.newOffset && down.oldOpacity == up.oldOpacity)
        // Nothing changed: nothing rolls. Only the digit that changed moves.
        #expect(RollingNumeral.segments(from: "5 of 6", to: "5 of 6") == nil)
        #expect(RollingNumeral.segments(from: "15 of 20", to: "16 of 20") == [.still("1"), .roll(old: "5", new: "6", direction: .up), .still(" of 20")])
        #expect(RollingNumeral.segments(from: "19 of 20", to: "20 of 20")
                == [.roll(old: "1", new: "2", direction: .up), .roll(old: "9", new: "0", direction: .up), .still(" of 20")])
        let still = try render(numeral("5 of 6", "5 of 6", at: 0.5)), plain = try render(Text(verbatim: "5 of 6").typeStyle(.numeral).fixedSize())
        #expect(try still.width == plain.width && differing(still, plain, columns: 0..<plain.width, rows: 0..<plain.height) == 0)
    }
    @Test func aCountThatIsOrWasUnknownDoesNotRoll() throws {
        // No text before: the count was unknown. Other words: it is unknown now. Either changes directly.
        #expect(RollingNumeral.segments(from: nil, to: "6 of 6") == nil)
        #expect(RollingNumeral.segments(from: "5 of 6", to: "Build slots in use: unknown") == nil)
        #expect(RollingNumeral.segments(from: "Build slots in use: unknown", to: "6 of 6") == nil)
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        let changes = PoolMotion.changes(from: partial, to: full)
        #expect(ResourceRows.previousFigure(full, changes: changes) == "5 of 6" && ResourceRows.headline(full).figure == "6 of 6")
        // No change, a figure kept from an earlier read, or no figure now: nothing to roll from.
        #expect(ResourceRows.previousFigure(full, changes: .none) == nil)
        let kept = full.lastKnown(reason: "stale", ageSeconds: 70)
        #expect(ResourceRows.headline(kept).figure == "6 of 6" && ResourceRows.previousFigure(kept, changes: changes) == nil)
        // A reading that was not current compares nothing, so the headline after it does not roll either.
        #expect(PoolMotion.changes(from: partial.lastKnown(reason: "stale", ageSeconds: 70), to: full) == .none)
        var unread = full
        unread.pools = full.pools.filter { $0.poolClass != "numbered" }
        #expect(ResourceRows.headline(unread).figure == nil && ResourceRows.previousFigure(unread, changes: changes) == nil)
        // Back the other way it rolls down from six.
        #expect(ResourceRows.previousFigure(partial, changes: PoolMotion.changes(from: full, to: partial)) == "6 of 6")
    }
    @Test func inJapaneseAndGermanTheRollingNumberSitsWhereTheFormatPlacesIt() throws {
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        let changes = PoolMotion.changes(from: partial, to: full)
        // Japanese puts the capacity first: the occupied count, which changed, is the second number and the one that rolls.
        let ja = try #require(ResourceRows.previousFigure(full, changes: changes, language: "ja"))
        #expect(ja == "6 中 5" && ResourceRows.headline(full, language: "ja").figure == "6 中 6")
        #expect(RollingNumeral.segments(from: ja, to: "6 中 6") == [.still("6 中 "), .roll(old: "5", new: "6", direction: .up)])
        let de = try #require(ResourceRows.previousFigure(full, changes: changes, language: "de"))
        #expect(de == "5 von 6" && RollingNumeral.segments(from: de, to: "6 von 6") == [.roll(old: "5", new: "6", direction: .up), .still(" von 6")])
        for language in languages {
            let old = try #require(ResourceRows.previousFigure(full, changes: changes, language: language))
            let new = try #require(ResourceRows.headline(full, language: language).figure)
            let segments = try #require(RollingNumeral.segments(from: old, to: new), Comment(rawValue: language))
            // One digit rolls, and the words round it are the language's own, in its own order.
            #expect(segments.filter { if case .roll = $0 { true } else { false } }.count == 1, Comment(rawValue: language))
        }
    }
    @Test func theHeadlineRollsInTheOverviewAndIsSpokenAsItsFinalTextAndNoStringIsAdded() throws {
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        let changes = PoolMotion.changes(from: partial, to: full)
        let rows = { ResourceRows(content: full).frame(width: 600) }
        let midway = try render(rows(), point: MotionPoint(progress: 0.5, elapsed: 0), changes: changes)
        let end = try render(rows(), point: .rest, changes: changes), plain = try render(rows())
        // The headline's line, at the top of the rows: rolling at the midpoint, and at the end as it is drawn with no change.
        let line = 0..<120, top = 0..<24
        #expect(try differing(midway, end, columns: line, rows: top) > 10)
        #expect(try differing(end, plain, columns: 0..<600, rows: 0..<min(end.height, plain.height)) == 0 && end.height == plain.height)
        // The strip the Demonstrate step names, made headlessly.
        let content = CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                                     resources: ResourceReading(resources: full, queues: .notObserved)))).showing(.overview)
        let strip = try NativeCapture.strip(content, appearance: .dark, points: PoolMotion.points(to: .rest, frames: 5), changes: changes)
        Attachment.record(Attachment(strip, named: "rolling-headline-strip-dark.png"))
        // What is spoken is the final value, once: the row's words are the reading now, and nothing says the old count.
        let words = ResourceRows.headline(full)
        #expect(words.spoken == "6 of 6 build slots in use")
        let pool = try #require(full.headlinePool)
        let spoken = ResourceRows.accessibilityText(pool, words)
        #expect(spoken.contains("6 of 6") && !spoken.contains("5 of 6"), Comment(rawValue: spoken))
        // A roll is drawn, never worded: the new file asks the catalog for nothing, and no language holds its name.
        let source = try String(contentsOf: repository.appendingPathComponent("Apps/Control/RollingNumeral.swift"), encoding: .utf8)
        #expect(!source.contains("PreviewStrings") && !source.contains("ResourceText"))
        for language in languages {
            for name in ["roll", "rolling", "RollingNumeral"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: name, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + name))
            }
        }
    }
}
