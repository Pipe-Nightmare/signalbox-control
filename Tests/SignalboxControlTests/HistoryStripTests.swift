import AppKit
import Foundation
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxControl
// Each slot's last 24 hours as a strip beneath its tile (S-52): position linear in time, held and unconfirmed in their
// roles, idle hollow, unknown hatched in the stale role, a short hold still one pixel, a missing day unknown and never idle,
// and a summary in words whose parts add up to the day, in every language.
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private let hour = 3_600.0
private let day = 86_400.0

/// One place of a history export, with these spans in seconds before now.
private func place(_ spans: [(String, Double, Double)], pool: String = "numbered", poolClass: String = "numbered", ordinal: Int = 1,
                   from: Double = -day) throws -> HoldHistory.Export.Place {
    let object: [String: Any] = ["pool": pool, "poolClass": poolClass, "place": ordinal, "slot": "slot-\(ordinal)", "from": from,
                                 "spans": spans.map { ["state": $0.0, "from": $0.1, "to": $0.2] }]
    return try JSONDecoder().decode(HoldHistory.Export.Place.self, from: try JSONSerialization.data(withJSONObject: object))
}
private func export(_ places: [HoldHistory.Export.Place]) -> HoldHistory.Export {
    HoldHistory.Export(clockNanoseconds: 0, windowSeconds: Int(day), places: places)
}
/// The strip drawn alone, `width` pixels wide on the surface, at one pixel a point.
@MainActor private func drawn(_ strip: HistoryStrip, width: CGFloat, appearance: CaptureAppearance = .dark) throws -> Capture {
    let view = HistoryStripView(strip: strip).frame(width: width).background(Palette.surface.color)
        .environment(\.colorScheme, appearance == .dark ? .dark : .light)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        encoded = Result { try NativeCapture.encode(renderer.nsImage) }
    }
    return try Capture(try encoded.get())
}
@MainActor private func height(_ view: some View, width: CGFloat) throws -> Int {
    let renderer = ImageRenderer(content: view.frame(width: width))
    renderer.scale = 1
    return Int(try #require(renderer.nsImage).size.height)
}
private func pools(_ name: String) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name))), failure: nil, ageSeconds: nil)
}

@Suite(.serialized) struct HistoryStripTests {
    @Test @MainActor func aHoldFromSixHoursAgoToThreeCoversTheMatchingEighthToThePixel() throws {
        let strip = HistoryStrip(try place([("idle", -day, -6 * hour), ("held", -6 * hour, -3 * hour), ("idle", -3 * hour, 0)]))
        // 192 pixels: 24 hours at 8 pixels an hour, so the hold is columns 144 to 167.
        #expect(strip.bands(width: 192).contains(HistoryStrip.Band(kind: .held, x: 144, width: 24)))
        for appearance in [CaptureAppearance.dark, .light] {
            let capture = try drawn(strip, width: 192, appearance: appearance)
            #expect(capture.width == 192 && capture.height == Int(HistoryStrip.height))
            let held = try capture.matcher(try #require(Palette.held.value(in: appearance)))
            for y in 0..<capture.height {
                #expect((144..<168).allSatisfy { held($0, y) }, "row \(y) is held from 6 to 3 hours ago")
                #expect(!held(143, y) && !held(168, y), "row \(y) is held nowhere else")
            }
            #expect((0..<192).filter { held($0, 1) }.count == 24, "an eighth of the strip")
        }
    }

    @Test @MainActor func unknownTimeIsHatchedInTheStaleRoleAndIsNotIdle() throws {
        let unknown = HistoryStrip(nil), idle = HistoryStrip(try place([("idle", -day, 0)]))
        #expect(unknown.spans == [HistoryStrip.Span(kind: .unknown, from: -day, to: 0)])
        let hatched = try drawn(unknown, width: 88), hollow = try drawn(idle, width: 88)
        let stale = try hatched.matcher(try #require(Palette.stale.value(in: .dark)))
        let surface = try hollow.matcher(try #require(Palette.surface.value(in: .dark)))
        let outline = try hollow.matcher(try #require(Palette.freeOutline.value(in: .dark)))
        // Idle is hollow: its outline above and below, the surface between. Unknown is the stale dots on every row.
        #expect((0..<88).allSatisfy { outline($0, 0) && outline($0, hollow.height - 1) })
        #expect((1..<(hollow.height - 1)).allSatisfy { y in (0..<88).allSatisfy { surface($0, y) } })
        for y in 0..<hatched.height {
            let dots = (0..<88).filter { stale($0, y) }
            #expect(dots.count >= 88 / HistoryStrip.hatch && dots.count < 88, "row \(y) is hatched, not filled")
        }
        var differing = 0
        for y in 0..<hatched.height { for x in 0..<88 where Capture.steps(try hatched.colour(x, y), try hollow.colour(x, y)) > 20 { differing += 1 } }
        #expect(differing > 88)
        // A day the history keeps only part of is unknown before it, never blank and never idle.
        let short = HistoryStrip(try place([("idle", -2 * hour, 0)], from: -2 * hour))
        #expect(short.spans == [HistoryStrip.Span(kind: .unknown, from: -day, to: -2 * hour), HistoryStrip.Span(kind: .idle, from: -2 * hour, to: 0)])
    }

    @Test @MainActor func aTwentySecondHoldDrawsAtLeastOnePixel() throws {
        let strip = HistoryStrip(try place([("idle", -day, -hour), ("held", -hour, -hour + 20), ("idle", -hour + 20, 0)]))
        // At 88 pixels one pixel is about 16 minutes: the hold is widened to one, and drawn over what is beside it.
        let band = try #require(strip.bands(width: 88).first { $0.kind == .held })
        #expect(band.width == 1 && band.x == 84)
        #expect(strip.bands(width: 88).last?.kind == .held)
        let capture = try drawn(strip, width: 88)
        let held = try capture.matcher(try #require(Palette.held.value(in: .dark)))
        #expect((0..<88).filter { held($0, 2) } == [84])
        // An unconfirmed holder is its own role.
        let unconfirmed = HistoryStrip(try place([("unknown", -day, -hour), ("unconfirmed", -hour, -hour + 20), ("unknown", -hour + 20, 0)]))
        let mark = try drawn(unconfirmed, width: 88).matcher(try #require(Palette.unconfirmed.value(in: .dark)))
        #expect((0..<88).filter { mark($0, 2) } == [84])
    }

    @Test @MainActor func anEmptyHistoryIsWhollyUnknownAndNoHistoryDrawsNoStrip() throws {
        let content = try pools("pools-full.json")
        let numbered = try #require(content.pools.first { $0.poolClass == "numbered" })
        // A history that keeps nothing yet: every place's day is unknown, never idle.
        let strips = try #require(HistoryStrip.strips(numbered, history: export([])))
        #expect(strips.count == ResourceRowsContent.places(numbered).count && !strips.isEmpty)
        #expect(strips.values.allSatisfy { $0.spans == [HistoryStrip.Span(kind: .unknown, from: -day, to: 0)] })
        #expect(HistoryStrip.strips(numbered, history: nil) == nil)
        // An allowance owns no place and keeps no day.
        if let allowance = content.pools.first(where: { $0.poolClass == "allowance" }) { #expect(HistoryStrip.strips(allowance, history: export([])) == nil) }

        // The service's snapshot carries its day to the card and the Studio's track; one without it carries none.
        var snapshot = ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                       resources: ResourceReading(resources: content, queues: .notObserved))
        #expect(CardContent.service(.connected(snapshot)).history == nil)
        #expect(MachineTrack.tracks(CardContent.service(.connected(snapshot))).first?.history == nil)
        snapshot.history = export([])
        #expect(CardContent.service(.connected(snapshot)).history == export([]))
        #expect(MachineTrack.tracks(CardContent.service(.connected(snapshot))).first?.history == export([]))

        // Drawn: rows with no history are as tall as before; with one, each line of tiles grows by its strip and the gap.
        let plain = try height(ResourceRows(content: content), width: 588)
        let striped = try height(ResourceRows(content: content, history: export([])), width: 588)
        #expect(striped > plain)
        #expect((striped - plain) % Int(HistoryStrip.height + HistoryStrip.gap) == 0)
    }

    @Test func aStripsSummaryDurationsAddUpToItsWindow() throws {
        let strip = HistoryStrip(try place([("unknown", -day, -20 * hour - 0.4), ("idle", -20 * hour - 0.4, -5 * hour + 29.7),
                                            ("held", -5 * hour + 29.7, -hour - 31), ("unconfirmed", -hour - 31, -hour + 9.9), ("idle", -hour + 9.9, 0)]))
        let durations = strip.durations
        #expect(durations.total == Int(day) * 1000)
        #expect(durations.unknown == 4 * 3_600_000 - 400 && durations.unconfirmed == 40_900)
        let minutes = strip.minutes
        #expect(minutes.values.reduce(0, +) == 1_440, "whole minutes that add up to the day")
        // Rounded down, 1,437 minutes; the three left over go to the parts that lost most: unknown, held, unconfirmed.
        #expect(minutes == [.held: 239, .unconfirmed: 1, .idle: 960, .unknown: 240])
        // The words say each part's minutes, in the order held, unconfirmed, idle, unknown, and the parts add up to the day.
        #expect(strip.summary() == "Last 24 hours: held 3 hours 59 minutes, unconfirmed 1 minute, idle 16 hours, unknown 4 hours")
        // A wholly unknown day says only that; a state under a minute says so.
        #expect(HistoryStrip(nil).summary() == "Last 24 hours: unknown 24 hours")
        let brief = HistoryStrip(try place([("idle", -day, -hour), ("held", -hour, -hour + 20), ("idle", -hour + 20, 0)]))
        #expect(brief.durations.total == Int(day) * 1000 && brief.durations.held == 20_000)
        #expect(brief.summary() == "Last 24 hours: held less than 1 minute, idle 24 hours")
        // Nothing the summary leaves out is time: a part is said only where it lasted.
        #expect(!HistoryStrip(try place([("idle", -day, 0)])).summary().contains("held"))
    }

    @Test func theSummaryIsPluralCorrectInEveryLanguage() throws {
        let expected: [String: [Int: String]] = [
            "en": [1: "1 minute", 5: "5 minutes", 60: "1 hour", 120: "2 hours", 61: "1 hour 1 minute", 125: "2 hours 5 minutes"],
            "es": [1: "1 minuto", 5: "5 minutos", 60: "1 hora", 120: "2 horas", 61: "1 hora 1 minuto", 125: "2 horas 5 minutos"],
            "de": [1: "1 Minute", 5: "5 Minuten", 60: "1 Stunde", 120: "2 Stunden", 61: "1 Stunde 1 Minute", 125: "2 Stunden 5 Minuten"],
            "fr": [1: "1 minute", 5: "5 minutes", 60: "1 heure", 120: "2 heures", 61: "1 heure 1 minute", 125: "2 heures 5 minutes"],
            "ja": [1: "1分", 5: "5分", 60: "1時間", 120: "2時間", 61: "1時間1分", 125: "2時間5分"],
        ]
        for language in languages {
            for (minutes, words) in try #require(expected[language]) {
                #expect(HistoryStrip.duration(minutes, language: language) == words, "\(language) \(minutes)")
            }
            #expect(HistoryStrip.duration(0, language: language) != "history.lessThanMinute")
            // Every word of the summary is the language's own, never a key.
            let said = HistoryStrip(try place([("held", -day, -hour), ("idle", -hour, -hour + 60), ("unconfirmed", -hour + 60, -hour + 120)]))
                .summary(language: language)
            #expect(!said.contains("history."), "\(language): \(said)")
            #expect(said.contains(HistoryStrip.duration(23 * 60, language: language)) && said.contains(HistoryStrip.duration(1, language: language)))
            #expect(said.contains(HistoryStrip.duration(58, language: language)))
        }
    }

    @Test @MainActor func theReplaysStripsMatchItsExportSlotBySlot() throws {
        let url = repository.appendingPathComponent("Tests/Fixtures/history-day.jsonl")
        let replay = try HoldHistoryReplay.replay(url)
        #expect(replay.export == (try HoldHistoryReplay.run(url)))
        let content = try #require(replay.pools)
        let numbered = try #require(content.pools.first { $0.poolClass == "numbered" })
        let strips = try #require(HistoryStrip.strips(numbered, history: replay.export))
        for (offset, shown) in ResourceRowsContent.places(numbered).enumerated() {
            let kept = try #require(replay.export.places.first { $0.pool == numbered.id && $0.place == offset + 1 })
            let strip = try #require(strips[shown.id])
            // Every span the export lists is the strip's, held where it says held and unknown where it says unknown.
            func merged(_ spans: [HoldHistory.Export.Span]) -> [HistoryStrip.Span] {
                spans.filter { $0.to > $0.from }.reduce(into: [HistoryStrip.Span]()) { result, span in
                    let kind = HistoryStrip.Kind(rawValue: span.state) ?? .unknown
                    if let last = result.last, last.kind == kind, last.to == span.from { result[result.count - 1].to = span.to }
                    else { result.append(HistoryStrip.Span(kind: kind, from: span.from, to: span.to)) }
                }
            }
            #expect(strip.spans == merged(kept.spans), "\(shown.id)")
            #expect(strip.spans.contains { $0.kind == .unknown } && strip.durations.total == Int(day) * 1000)
        }
        #expect(strips.values.contains { $0.spans.contains { $0.kind == .held } })
        // A reserved pool's strips are its own places', never the numbered pool's.
        if let gate = content.pools.first(where: { $0.poolClass == "reserved" }) {
            let own = try #require(HistoryStrip.strips(gate, history: replay.export))
            #expect(Set(own.keys) == Set(ResourceRowsContent.places(gate).map(\.id)) && Set(own.keys).isDisjoint(with: Set(strips.keys)))
        }

        // The replay's picture: its last reading's overview, each numbered slot with its day beneath it, labelled a replay.
        let card = CardContent.historyReplay(replay.export, pools: content)
        #expect(card.headerKey == "history.replay.header" && card.destination == .overview && card.history == replay.export)
        #expect(MachineTrack.tracks(card).first?.history == replay.export)
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sbx-s52-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let out = directory.appendingPathComponent("history.png")
        try NativeCapture.write(try PreviewOptions.parse(["--history-replay", url.path, "--appearance", "dark", "--capture", out.path]), service: nil)
        let picture = try Capture(try Data(contentsOf: out))
        #expect(picture.width == Int(CaptureSize.standard.size.width) && picture.height == Int(CaptureSize.standard.size.height))
        #expect(try picture.patches(try #require(Palette.held.value(in: .dark))).contains { $0.high == Int(HistoryStrip.height) })
        // The export is still the replay's own.
        let json = directory.appendingPathComponent("history.json")
        try NativeCapture.write(try PreviewOptions.parse(["--history-replay", url.path, "--capture-format", "history-json", "--capture", json.path]), service: nil)
        #expect(try Data(contentsOf: json) == replay.export.json())
    }
}
