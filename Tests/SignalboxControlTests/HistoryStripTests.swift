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

        // The replay's picture: its last reading's overview, labelled a replay. Since S-122 the numbered places' days are the
        // activity chart's By slot, so no strip stands under a numbered tile.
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
        // (The header's mark and the counters of the held tile's letters leave small held patches; a strip spans a tile.)
        #expect(try !picture.patches(try #require(Palette.held.value(in: .dark))).contains { $0.high == Int(HistoryStrip.height) && $0.wide > 40 })
        // The export is still the replay's own.
        let json = directory.appendingPathComponent("history.json")
        try NativeCapture.write(try PreviewOptions.parse(["--history-replay", url.path, "--capture-format", "history-json", "--capture", json.path]), service: nil)
        #expect(try Data(contentsOf: json) == replay.export.json())
    }
}

// MARK: - Studio activity (S-121)

/// The chart's right edge in the tests: 08:00 UTC, the replay's clock on `FixtureClock`'s wall plus its day.
private let chartNow = Date(timeIntervalSince1970: 1_800_086_400)
private let utc = TimeZone(identifier: "UTC")!
private func dayReplay() throws -> HoldHistory.Export { try HoldHistoryReplay.run(repository.appendingPathComponent("Tests/Fixtures/history-day.jsonl")) }

/// Something drawn on the surface, `width` points wide at one pixel a point, with the chart's clock fixed.
@MainActor private func rendered(_ view: some View, width: CGFloat, height: CGFloat? = nil, appearance: CaptureAppearance = .dark,
                                 now: Date = chartNow, timeZone: TimeZone = utc) throws -> Capture {
    try Capture(try png(view, width: width, height: height, appearance: appearance, now: now, timeZone: timeZone))
}
@MainActor private func png(_ view: some View, width: CGFloat, height: CGFloat? = nil, appearance: CaptureAppearance = .dark,
                            now: Date = chartNow, timeZone: TimeZone = utc) throws -> Data {
    let framed = view.frame(width: width, height: height).background(Palette.surface.color)
        .environment(\.colorScheme, appearance == .dark ? .dark : .light).environment(\.activityNow, now).environment(\.timeZone, timeZone)
    let renderer = ImageRenderer(content: framed)
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        encoded = Result { try NativeCapture.encode(renderer.nsImage) }
    }
    return try encoded.get()
}
/// The plot's columns `from` to `to` milliseconds before now, a few pixels in from each end.
private func columns(_ chart: ActivityChart, _ from: Int, _ to: Int, width: CGFloat) -> Range<Int> {
    let plot = ActivityChart.plot(width: width)
    return (Int(chart.x(from, in: plot).rounded(.up)) + 3)..<(Int(chart.x(to, in: plot).rounded(.down)) - 3)
}
/// Whether any pixel in these columns and rows is within `steps` of a colour: a stroke's antialiased middle.
private func near(_ capture: Capture, _ colour: Palette.Value, columns: Range<Int>? = nil, rows: ClosedRange<Int>? = nil, steps: Int = 24) throws -> Bool {
    let read = try capture.sRGBReader()
    for y in rows ?? 0...(capture.height - 1) {
        for x in columns ?? 0..<capture.width where Capture.steps(try read(x, y), colour) <= steps { return true }
    }
    return false
}
/// The plot's pixel rows.
private func plotRows(_ width: CGFloat) -> ClosedRange<Int> {
    let plot = ActivityChart.plot(width: width)
    return Int(plot.minY)...Int(plot.maxY)
}

extension HistoryStripTests {
    @Test @MainActor func switchingAmongOneSixAndTwentyFourHoursRedrawsTheTotalAndItsFigures() throws {
        let export = try dayReplay()
        // The S-51 day: unread until two hours in, then holds, a failed hour, a silent afternoon, and slot 1 held for the last eight.
        let hour = ActivityChart(export, range: .one), six = ActivityChart(export, range: .six), day = ActivityChart(export, range: .day)
        #expect(hour.steps == [HoldHistory.Export.Step(from: -3_600_000, to: 0, occupied: 1)])
        #expect(six.steps == [HoldHistory.Export.Step(from: -21_600_000, to: 0, occupied: 1)])
        // The day starts at its first reading and is cut wherever a reading failed, a holder changed or nothing read.
        #expect(day.steps.first?.from == -79_200_000 && day.steps.last == HoldHistory.Export.Step(from: -28_800_000, to: 0, occupied: 1))
        #expect(day.runs.count > 1 && day.steps.map(\.occupied).max() == 2)
        // Each range's figures, checked against the replay's own edges.
        #expect(hour.figures() == ActivityChart.Figures(average: "33%", peak: "1 / 3", atCapacity: "0 s", coverage: nil, idle: "120 idle slot-minutes",
                                                         spoken: "Last 1 hour: average 33%, peak 1 of 3 slots, at capacity 0 s, 120 idle slot-minutes"))
        #expect(six.figures().average == "33%" && six.figures().idle == "720 idle slot-minutes" && six.figures().coverage == nil)
        let whole = day.figures()
        // 86,325 occupied slot-seconds over 68,355 covered seconds of three places: 42.1 %.
        #expect(whole.average == "42%" && whole.peak == "2 / 3" && whole.atCapacity == "0 s")
        #expect(whole.coverage == "Covers 18 hours 59 minutes of the last 24 hours" && whole.idle == "1,979 idle slot-minutes")
        #expect(whole.spoken == "Last 24 hours: average 42%, peak 2 of 3 slots, at capacity 0 s, 1,979 idle slot-minutes. Covers 18 hours 59 minutes of the last 24 hours")
        // Drawn: every range in both appearances, its heading's figures and the range it shows.
        for range in ActivityChart.Range.allCases {
            for appearance in [CaptureAppearance.dark, .light] {
                let picture = try png(ActivitySection(history: export, range: range), width: 980, appearance: appearance)
                Attachment.record(Attachment(picture, named: "s121-activity-\(range.rawValue)h-\(appearance.rawValue).png"))
                let capture = try Capture(picture)
                #expect(capture.width == 980 && capture.height > Int(ActivityChart.height))
                let held = try #require(Palette.held.value(in: appearance))
                #expect(try near(capture, held, steps: 64), "the line is drawn at \(range.rawValue) h in \(appearance.rawValue)")
            }
        }
    }

    @Test @MainActor func noLineOrFillIsDrawnAcrossAGapAndTwoWidthsGiveTheSameFigures() throws {
        let export = try dayReplay()
        let day = ActivityChart(export, range: .day)
        for width in [600.0, 980.0] {
            let capture = try rendered(ActivityChartView(chart: day, selected: .constant(nil)), width: width, height: ActivityChart.height)
            let surface = try capture.matcher(try #require(Palette.surface.value(in: .dark)))
            let grid = try capture.matcher(try #require(Palette.hairline.value(in: .dark)))
            // The silent afternoon (ten to eight hours before the clock) and the failed hour (fourteen to thirteen): nothing
            // but the surface and the grid, so no line joins the ends of either gap and nothing is filled under one.
            for (from, to) in [(-36_000_000, -28_800_000), (-50_400_000, -46_800_000), (-86_400_000, -79_200_000)] {
                for x in columns(day, from, to, width: width) {
                    for y in plotRows(width) { #expect(surface(x, y) || grid(x, y), "\(Int(width)) pt: pixel \(x), \(y) inside a gap") }
                }
            }
            // Beside the gap, slot 1's last eight hours are drawn at one place held.
            let plot = ActivityChart.plot(width: width)
            let held = try #require(Palette.held.value(in: .dark))
            let x = Int(day.x(-14_400_000, in: plot)), y = Int(day.y(1, in: plot))
            #expect(try near(capture, held, columns: x..<(x + 1), rows: (y - 2)...(y + 2), steps: 64))
        }
        // The figures come from the intervals: the same at any width, and never from a pixel.
        #expect(ActivityChart(export, range: .day).figures() == day.figures())
        let narrow = try rendered(ActivitySection(history: export, range: .day), width: 700)
        let wide = try rendered(ActivitySection(history: export, range: .day), width: 1_200)
        #expect(narrow.width == 700 && wide.width == 1_200)
    }

    @Test @MainActor func noHistoryDrawsNoChartAWhollyUnknownRangeSaysSoAndAnIdleRangeIsZero() throws {
        // No history: the board draws no chart (as no strip), and no numbered pool gives no figures.
        #expect(ActivityChart.chart(nil, pool: nil) == nil)
        let content = try pools("pools-full.json")
        let gate = try #require(content.pools.first { $0.poolClass != "numbered" })
        #expect(ActivityChart.chart(export([]), pool: gate) == nil)
        // A history with nothing observed: no percentage, said as no history yet, and no line.
        let blind = ActivityChart(export([try place([("unknown", -day, 0)])]))
        #expect(blind.steps.isEmpty && blind.figures().average == nil && blind.figures().none == "Not observed")
        #expect(blind.figures().spoken == "Last 6 hours: Not observed")
        #expect(ActivityChart(export([])).figures().none == "Not observed")
        // Until the history covers some of the day the board draws no chart and keeps saying "No history yet" under its places.
        let numbered = try #require(content.pools.first { $0.poolClass == "numbered" })
        #expect(!ActivityChart.shows(export([try place([("unknown", -day, 0)])]), pool: numbered) && !ActivityChart.shows(nil, pool: numbered))
        #expect(!ActivityChart.shows(export([try place([("idle", -day, 0)])]), pool: gate))
        #expect(ActivityChart.shows(export([try place([("idle", -day, -day + 1)])]), pool: numbered))
        #expect(ResourceRows.figures(export([try place([("unknown", -day, 0)])]), pool: numbered)?.lines == ["No history yet"])
        // Observed idle: a zero, not an absence.
        let idle = ActivityChart(export([try place([("idle", -day, 0)])]), range: .one)
        #expect(idle.figures().average == "0%" && idle.figures().peak == "0 / 1" && idle.steps.count == 1)
        // An unconfirmed holder occupies its place on the chart.
        let unsure = ActivityChart(export([try place([("unconfirmed", -day, 0)])]), range: .one)
        #expect(unsure.figures().average == "100%" && unsure.occupied(at: -60_000) == 1)
        // The section is drawn on the board only with a history: its card carries the replay's.
        let replay = try HoldHistoryReplay.replay(repository.appendingPathComponent("Tests/Fixtures/history-day.jsonl"))
        #expect(CardContent.historyReplay(replay.export, pools: replay.pools).history == replay.export)
        #expect(ActivityChart.shows(replay.export, pool: replay.pools?.headlinePool))
    }

    @Test @MainActor func anInstantReadsItsTimeAndCountOrThatItWasNotObservedAndThePointerAndKeysLandOnTheSameColumns() throws {
        let day = ActivityChart(try dayReplay(), range: .day)
        // Two hours before the clock slot 1 is held; eleven hours before, the afternoon nothing read.
        #expect(day.reading(at: -7_200_000, now: chartNow, timeZone: utc) == "06:00 · 1 of 3")
        #expect(day.reading(at: -36_000_000, now: chartNow, timeZone: utc) == "22:00 · Not observed")
        #expect(day.spokenReading(at: -7_200_000, now: chartNow, timeZone: utc) == "06:00, 1 of 3 slots occupied")
        #expect(day.occupied(at: -36_000_000) == nil, "a gap gives no value, never one carried across it")
        // A cursor before the range stands at its start; one after the clock at the end.
        #expect(day.clamped(-90_000_000) == -86_400_000 && day.clamped(5_000) == 0)
        // The pointer's column and the keyboard's steps reach the same instants.
        let plot = ActivityChart.plot(width: 900)
        for column in [0, 37, 119] {
            let x = plot.minX + plot.width * (CGFloat(column) + 0.5) / CGFloat(ActivityChart.columns)
            let pointed = day.instant(column: ActivityChart.column(x: x, in: plot))
            var keyed = day.step(from: nil, by: 1)
            for _ in 0..<column { keyed = day.step(from: keyed, by: 1) }
            #expect(pointed == keyed, "column \(column)")
            #expect(day.spokenReading(at: pointed, now: chartNow, timeZone: utc) == day.spokenReading(at: keyed, now: chartNow, timeZone: utc))
        }
        #expect(day.step(from: day.instant(column: 119), by: 1) == day.instant(column: 119), "the last column is the end")
    }

    @Test func theActivityWordsAndSpokenLabelsAreEachLanguagesOwnAndPluralCorrect() throws {
        let export = try dayReplay()
        let last: [String: [Int: String]] = [
            "en": [1: "Last 1 hour", 6: "Last 6 hours"], "es": [1: "Última 1 hora", 6: "Últimas 6 horas"],
            "de": [1: "Letzte 1 Stunde", 6: "Letzte 6 Stunden"], "fr": [1: "Dernière 1 heure", 6: "6 dernières heures"],
            "ja": [1: "過去1時間", 6: "過去6時間"],
        ]
        for language in languages {
            for (hours, words) in try #require(last[language]) {
                #expect(ResourceText.count("board.activity.last", hours, language: language) == words, "\(language) \(hours)")
            }
            for key in ["title", "average", "peak", "atCapacity", "now", "chart"] {
                let said = PreviewStrings.text("board.activity." + key, language: language)
                #expect(!said.isEmpty && said != "board.activity." + key, "\(language) \(key)")
            }
            for range in ActivityChart.Range.allCases {
                let chart = ActivityChart(export, range: range), figures = chart.figures(language: language)
                for words in [figures.average, figures.peak, figures.atCapacity, figures.coverage, figures.idle, figures.spoken,
                              chart.reading(at: -7_200_000, now: chartNow, timeZone: utc, language: language),
                              chart.spokenReading(at: -36_000_000, now: chartNow, timeZone: utc, language: language),
                              ResourceText.count("board.activity.range", range.rawValue, language: language)].compactMap({ $0 }) {
                    #expect(!words.contains("board.") && !words.contains("history.") && !words.contains("%@") && !words.contains("%l"), "\(language): \(words)")
                }
                #expect(figures.spoken.contains(chart.rangeWords(language: language)))
            }
        }
        // The percentage follows each language's spacing.
        #expect(ActivityChart(export, range: .day).figures(language: "fr").average == "42 %")
        #expect(ActivityChart(export, range: .day).figures(language: "ja").average == "42%")
    }
}

// MARK: - Compare slots on a shared time axis (S-122)

/// Places of a numbered pool, one per list of spans, ordered as given.
private func numbered(_ places: [[(String, Double, Double)]]) throws -> HoldHistory.Export {
    export(try places.enumerated().map { try place($0.element, ordinal: $0.offset + 1) })
}
/// The columns in one pixel row whose colour is within `steps` of a colour.
private func columnsNear(_ capture: Capture, _ colour: Palette.Value, row: Int, steps: Int = 40) throws -> [Int] {
    let read = try capture.sRGBReader()
    return try (0..<capture.width).filter { Capture.steps(try read($0, row), colour) <= steps }
}

extension HistoryStripTests {
    @Test @MainActor func bySlotKeepsTheRangeAndTheSelectedInstantAndOccupancyOfTheTotalAtAKnownEdge() throws {
        // Slot 1 held all hour; slot 2 idle until thirty minutes ago, then held: the edge where the count goes from 1 to 2.
        let history = try numbered([[("held", -day, 0)], [("idle", -day, -1_800), ("held", -1_800, 0)]])
        let chart = ActivityChart(history, range: .one)
        #expect(chart.lanes.map(\.number) == [1, 2] && chart.lanes.allSatisfy { $0.strip.window == 3_600 })
        for (at, count, states) in [(-1_800_001, 1, [HistoryStrip.Kind.held, .idle]), (-1_800_000, 2, [.held, .held])] {
            #expect(chart.occupied(at: at) == count && chart.states(at: at) == states, "\(at)")
            // By slot says the Total's reading first, then each place: the same instant and the same count.
            let total = chart.spokenReading(at: at, now: chartNow, timeZone: utc), lanes = chart.spokenLanes(at: at, now: chartNow, timeZone: utc)
            #expect(lanes.hasPrefix(total + ", "), "\(lanes)")
        }
        #expect(chart.spokenLanes(at: -60_000, now: chartNow, timeZone: utc) == "07:59, 2 of 2 slots occupied, slot 1 held, slot 2 held")
        // A cursor older than the range stands at its start in both modes; the range is not changed by the switch.
        #expect(chart.clamped(-2 * 86_400_000) == -3_600_000)
        #expect(chart.spokenLanes(at: -2 * 86_400_000, now: chartNow, timeZone: utc).hasPrefix(chart.spokenReading(at: -3_600_000, now: chartNow, timeZone: utc)))
        // Drawn with the cursor at ten minutes ago: the cursor stands in the same columns in both modes.
        let selected = chartNow.addingTimeInterval(-600)
        let rule = try #require(Palette.secondaryText.value(in: .dark))
        var found: [[Int]] = []
        for bySlot in [false, true] {
            let picture = try png(ActivityChartView(chart: chart, selected: .constant(selected), bySlot: bySlot), width: 900, height: ActivityChart.height)
            Attachment.record(Attachment(picture, named: "s122-cursor-\(bySlot ? "by-slot" : "total")-dark.png"))
            let capture = try Capture(picture)
            // Row 40 is clear of the Total's line (one of two at row 45) and under By slot's two lanes: only the cursor crosses it.
            found.append(try columnsNear(capture, rule, row: 40))
        }
        let x = Int(chart.x(-600_000, in: ActivityChart.plot(width: 900)))
        #expect(ActivityChart.headingRoom == BoardSlots.padding)
        #expect(!found[0].isEmpty && found[0] == found[1] && found[0].allSatisfy { abs($0 - x) <= 1 }, "\(found)")
        // One slot, with the cursor moved into a gap: both modes say it was not observed at the same time, in the same columns.
        let one = ActivityChart(try numbered([[("held", -day, -1_200), ("unknown", -1_200, -600), ("idle", -600, 0)]]), range: .one)
        #expect(one.lanes.count == 1 && one.reading(at: -900_000, now: chartNow, timeZone: utc) == "07:45 · Not observed")
        #expect(one.spokenLanes(at: -900_000, now: chartNow, timeZone: utc) == "07:45, not observed, slot 1 not observed")
        var gap: [[Int]] = []
        for bySlot in [false, true] {
            let picture = try png(ActivityChartView(chart: one, selected: .constant(chartNow.addingTimeInterval(-900)), bySlot: bySlot), width: 900,
                                  height: ActivityChart.height)
            Attachment.record(Attachment(picture, named: "s122-one-slot-gap-\(bySlot ? "by-slot" : "total")-dark.png"))
            gap.append(try columnsNear(try Capture(picture), rule, row: 40))
        }
        let gapX = Int(one.x(-900_000, in: ActivityChart.plot(width: 900)))
        #expect(!gap[0].isEmpty && gap[0] == gap[1] && gap[0].allSatisfy { abs($0 - gapX) <= 1 }, "\(gap)")
        // The section's own switch: the same history and range drawn both ways, in both appearances, for review.
        for appearance in [CaptureAppearance.dark, .light] {
            for bySlot in [false, true] {
                let picture = try png(ActivitySection(history: try dayReplay(), range: .day, selected: chartNow.addingTimeInterval(-7_200), bySlot: bySlot),
                                      width: 980, appearance: appearance)
                Attachment.record(Attachment(picture, named: "s122-section-\(bySlot ? "by-slot" : "total")-24h-\(appearance.rawValue).png"))
            }
        }
    }

    @Test @MainActor func heldUnconfirmedIdleAndUnknownLanesStayDistinctAndAGapInventsNoValue() throws {
        let history = try numbered([[("held", -day, 0)], [("unconfirmed", -day, 0)], [("idle", -day, 0)], [("unknown", -day, 0)]])
        let chart = ActivityChart(history, range: .one)
        #expect(chart.states(at: -60_000) == [.held, .unconfirmed, .idle, .unknown])
        // One place unknown leaves the whole hour uncovered: no count, no percentage, and By slot says which place it was.
        #expect(chart.occupied(at: -60_000) == nil && chart.steps.isEmpty && chart.figures().average == nil)
        #expect(chart.spokenLanes(at: -60_000, now: chartNow, timeZone: utc)
                == "07:59, not observed, slot 1 held, slot 2 held, unconfirmed, slot 3 idle, slot 4 not observed")
        for appearance in [CaptureAppearance.dark, .light] {
            let picture = try png(ActivityChartView(chart: chart, selected: .constant(nil), bySlot: true), width: 600, height: ActivityChart.height,
                                  appearance: appearance)
            Attachment.record(Attachment(picture, named: "s122-lanes-four-states-\(appearance.rawValue).png"))
            let capture = try Capture(picture)
            let plot = ActivityChart.plot(width: 600)
            let middle = { (index: Int) in Int(chart.laneBar(index, in: plot).midY) }
            let held = try capture.matcher(try #require(Palette.held.value(in: appearance)))
            let unconfirmed = try capture.matcher(try #require(Palette.unconfirmed.value(in: appearance)))
            let surface = try capture.matcher(try #require(Palette.surface.value(in: appearance)))
            let stale = try capture.matcher(try #require(Palette.stale.value(in: appearance)))
            let lane = (Int(plot.minX) + 2)..<(Int(plot.maxX) - 2)
            #expect(lane.allSatisfy { held($0, middle(0)) }, "slot 1 held across the hour")
            #expect(lane.allSatisfy { unconfirmed($0, middle(1)) }, "slot 2 in the unconfirmed role")
            #expect(lane.allSatisfy { surface($0, middle(2)) }, "slot 3 idle: nothing drawn")
            let dots = lane.filter { stale($0, middle(3)) }.count
            #expect(dots >= lane.count / HistoryStrip.hatch - 1 && dots < lane.count / 2, "slot 4 hatched, neither idle nor held: \(dots)")
        }
        // A gap in one place's lane is drawn as unknown, and the Total has no point in it.
        let gapped = ActivityChart(try numbered([[("held", -day, -1_200), ("unknown", -1_200, -600), ("held", -600, 0)]]), range: .one)
        #expect(gapped.occupied(at: -900_000) == nil && gapped.states(at: -900_000) == [.unknown] && gapped.runs.count == 2)
        #expect(gapped.reading(at: -900_000, now: chartNow, timeZone: utc) == "07:45 · Not observed")
    }

    @Test @MainActor func pointerAndKeyboardSelectTheSameInstantAndSpokenTimeAndTheRepeatedHourIsNamed() throws {
        let chart = ActivityChart(try numbered([[("held", -day, -7_200), ("idle", -7_200, 0)], [("idle", -day, 0)]]), range: .six)
        let plot = ActivityChart.plot(width: 980)
        for column in [0, 61, 119] {
            let pointed = chart.instant(column: ActivityChart.column(x: plot.minX + plot.width * (CGFloat(column) + 0.5) / 120, in: plot))
            var keyed = chart.step(from: nil, by: -1)
            for _ in 0..<(119 - column) { keyed = chart.step(from: keyed, by: -1) }
            #expect(pointed == keyed, "column \(column)")
            #expect(chart.spokenLanes(at: pointed, now: chartNow, timeZone: utc) == chart.spokenLanes(at: keyed, now: chartNow, timeZone: utc))
        }
        // The clocks go back at 01:00 UTC on 25 October 2026 in London: 01:00 to 02:00 is lived twice, and is named each time.
        let london = try #require(TimeZone(identifier: "Europe/London"))
        let after = try #require(ISO8601DateFormatter().date(from: "2026-10-25T03:00:00Z"))
        let summer = after.addingTimeInterval(-3 * 3_600 + 1_800), winter = after.addingTimeInterval(-2 * 3_600 + 1_800)
        #expect(ActivityChart.repeated(summer, in: london) && ActivityChart.repeated(winter, in: london))
        let first = ActivityChart.time(summer, timeZone: london), second = ActivityChart.time(winter, timeZone: london)
        #expect(first.hasPrefix("01:30 ") && second.hasPrefix("01:30 ") && first != second, "\(first) / \(second)")
        #expect(ActivityChart.time(after, timeZone: london) == "03:00" && ActivityChart.time(after.addingTimeInterval(-4 * 3_600), timeZone: london) == "00:00")
        // The axis over that night: whole hours by the clock, the repeated one twice and told apart.
        let ticks = chart.ticks(now: after, timeZone: london).map { ActivityChart.time(after.addingTimeInterval(Double($0) / 1000), timeZone: london) }
        #expect(ticks.count == 6 && ticks.filter { $0.hasPrefix("01:00 ") }.count == 2 && Set(ticks).count == 6, "\(ticks)")
        // The spoken reading of an instant in each repeated hour says which one it was.
        #expect(chart.spokenLanes(at: -9_000_000, now: after, timeZone: london) != chart.spokenLanes(at: -5_400_000, now: after, timeZone: london))
        // An ordinary night has no zone on any label.
        #expect(!ActivityChart.repeated(chartNow, in: london) && ActivityChart.time(chartNow, timeZone: utc) == "08:00")
    }

    @Test @MainActor func onlyNumberedLanesAndRetainedSpansCountAndASubpixelHoldKeepsItsDuration() throws {
        // Two numbered places and a held reserved one: two lanes, and the reserved hold is in no figure.
        let history = export([try place([("idle", -day, -3_600), ("held", -3_600, -3_580), ("idle", -3_580, 0)], ordinal: 1),
                              try place([("idle", -day, 0)], ordinal: 2),
                              try place([("held", -day, 0)], pool: "gate", poolClass: "reserved", ordinal: 1)])
        let chart = ActivityChart(history, range: .day)
        #expect(chart.lanes.map(\.number) == [1, 2] && chart.summary?.places == 2)
        // Twenty seconds held in a day: under a pixel at 600 points, drawn as one, counted as exactly twenty seconds.
        #expect(chart.summary?.occupiedSlotMilliseconds == 20_000 && chart.summary?.peak == 1)
        let width = Int(ActivityChart.plot(width: 600).width)
        let band = try #require(chart.lanes[0].strip.bands(width: width).first { $0.kind == .held })
        #expect(band.width == 1)
        let capture = try rendered(ActivityChartView(chart: chart, selected: .constant(nil), bySlot: true), width: 600, height: ActivityChart.height)
        let held = try capture.matcher(try #require(Palette.held.value(in: .dark)))
        let row = Int(chart.laneBar(0, in: ActivityChart.plot(width: 600)).midY)
        #expect((0..<capture.width).filter { held($0, row) } == [Int(ActivityChart.plot(width: 600).minX) + band.x])
        // A lane is the place's retained spans cut to the range: nothing before its start.
        let hour = ActivityChart(history, range: .one)
        #expect(hour.lanes.allSatisfy { $0.strip.spans.first?.from == -3_600 && $0.strip.durations.total == 3_600_000 })
        // Many places share the plot: the lanes shrink to fit it, every second one labelled.
        let twelve = ActivityChart(try numbered(Array(repeating: [("idle", -day, 0)], count: 12)), range: .one)
        let plot = ActivityChart.plot(width: 600)
        #expect(twelve.lanes.count == 12 && twelve.laneBar(11, in: plot).maxY <= plot.maxY && twelve.lanePitch < 9)
    }

    @Test func theBySlotWordsAndSpokenLabelsAreEachLanguagesOwnAndPluralCorrect() throws {
        let plural: [String: [Int: String]] = [
            "en": [1: "Activity by slot, 1 slot", 3: "Activity by slot, 3 slots"], "es": [1: "Actividad por plaza, 1 plaza", 3: "Actividad por plaza, 3 plazas"],
            "de": [1: "Aktivität nach Platz, 1 Platz", 3: "Aktivität nach Platz, 3 Plätze"], "fr": [1: "Activité par place, 1 place", 3: "Activité par place, 3 places"],
            "ja": [1: "スロット別のアクティビティ、1 枠", 3: "スロット別のアクティビティ、3 枠"],
        ]
        let chart = ActivityChart(try numbered([[("held", -day, 0)], [("unconfirmed", -day, 0)], [("idle", -day, 0)], [("unknown", -day, 0)]]), range: .one)
        for language in languages {
            for (count, words) in try #require(plural[language]) {
                #expect(ResourceText.count("board.bySlot.chart", count, language: language) == words, "\(language) \(count)")
            }
            for key in ["show", "total", "showSpoken", "totalSpoken"] {
                let said = PreviewStrings.text("board.bySlot." + key, language: language)
                #expect(!said.isEmpty && !said.hasPrefix("board."), "\(language) \(key)")
            }
            let spoken = chart.spokenLanes(at: -60_000, now: chartNow, timeZone: utc, language: language)
            #expect(!spoken.contains("board.") && !spoken.contains("%"), "\(language): \(spoken)")
            // Each of the four states is said in its own words.
            let parts = HistoryStrip.Kind.allCases.map { ResourceText.count("board.bySlot." + $0.rawValue, 2, language: language) }
            #expect(Set(parts).count == 4, "\(language)")
            #expect(spoken.contains(ResourceText.count("board.bySlot.held", 1, language: language)))
            #expect(spoken.contains(ResourceText.count("board.bySlot.unknown", 4, language: language)))
        }
    }
}

// MARK: - The same chart on a viewer (S-129)

private let viewerStudio = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0129-4000-8000-000000000001")!, name: "Activity Studio")
/// The history a viewer draws: the Studio's export and pools published, sent as one reply's bytes and read as the viewer reads them.
private func viewed(_ history: HoldHistory.Export, pools: ResourceRowsContent) throws -> (history: HoldHistory.Export, pool: ResourceRowsContent.Pool?) {
    let snapshot = MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 1, resources: pools, history: history), studio: viewerStudio)
    let content = MonitorContent(MonitorClient.accept(try JSONEncoder().encode(MonitorReply(snapshot)), studio: viewerStudio), studio: viewerStudio)
    let card = CardContent.viewer(content)
    return (try #require(card.history), card.resources?.headlinePool)
}

extension HistoryStripTests {
    @Test @MainActor func oneUnknownSpanAmidTwoObservedSpansDrawsTheSameTotalsLanesAndFiguresOnBothMacsInEveryRange() throws {
        // Place 1 is held, then nothing reads it for an hour, then it is idle; place 2 changes holder halfway through its hold, which
        // the viewer is never told; place 3 is unconfirmed for the last two hours. The unknown hour breaks the Total on both Macs.
        let published = try pools("pools-sim-waiting.json")
        let id = try #require(published.pools.first { $0.poolClass == "numbered" }).id
        var host = try numbered([[("held", -5 * hour, -3 * hour), ("unknown", -3 * hour, -2 * hour), ("idle", -2 * hour, 0)],
                                 [("idle", -day, -4 * hour), ("held", -4 * hour, -hour), ("held", -hour, 0)],
                                 [("idle", -day, -2 * hour), ("unconfirmed", -2 * hour, 0)]])
        host.places = host.places.map { place in
            var place = place
            place.pool = id
            place.spans = place.spans.enumerated().map { index, span in
                var span = span
                if span.state == "held" { span.holder = "holder \(index)"; span.processID = Int32(4100 + index) }
                return span
            }
            return place
        }
        let remote = try viewed(host, pools: published)
        let local = published.headlinePool
        for range in ActivityChart.Range.allCases {
            let studio = ActivityChart(host, pool: local?.id, range: range), viewer = ActivityChart(remote.history, pool: remote.pool?.id, range: range)
            #expect(viewer.activity == studio.activity && viewer.lanes == studio.lanes, "\(range.rawValue) h")
            #expect(viewer.figures() == studio.figures() && viewer.runs.count == studio.runs.count, "\(range.rawValue) h")
            for at in [-150 * 60_000, -90 * 60_000, -30 * 60_000] {
                #expect(viewer.reading(at: at, now: chartNow, timeZone: utc) == studio.reading(at: at, now: chartNow, timeZone: utc))
                #expect(viewer.spokenLanes(at: at, now: chartNow, timeZone: utc) == studio.spokenLanes(at: at, now: chartNow, timeZone: utc))
            }
        }
        // The six hours: the unknown hour is a gap in both, between two runs of the line.
        let six = ActivityChart(remote.history, pool: remote.pool?.id, range: .six)
        #expect(six.runs.count == 2 && six.summary?.coveredMilliseconds == 4 * 3_600_000)
        #expect(six.reading(at: -150 * 60_000, now: chartNow, timeZone: utc) == "05:30 · Not observed")
    }

    @Test @MainActor func theReplayedDayDrawsPixelForPixelTheSameChartOnTheViewerInBothModes() throws {
        let replay = try HoldHistoryReplay.replay(repository.appendingPathComponent("Tests/Fixtures/history-day.jsonl"))
        let replayed = try #require(replay.pools)
        let remote = try viewed(replay.export, pools: replayed)
        let local = replayed.headlinePool
        #expect(ActivityChart.shows(remote.history, pool: remote.pool) && ActivityChart.shows(replay.export, pool: local))
        // The board's own line under the places says the same: the figures are the chart's, with no "No history yet".
        #expect(ResourceRows.figures(remote.history, pool: remote.pool) == ResourceRows.figures(replay.export, pool: local))
        let selected = chartNow.addingTimeInterval(-6 * 3_600)
        for range in ActivityChart.Range.allCases {
            for bySlot in [false, true] {
                for appearance in [CaptureAppearance.dark, .light] where range == .day || appearance == .dark {
                    let studio = try png(ActivitySection(history: replay.export, pool: local, range: range, selected: selected, bySlot: bySlot),
                                         width: 980, appearance: appearance)
                    let viewer = try png(ActivitySection(history: remote.history, pool: remote.pool, range: range, selected: selected, bySlot: bySlot),
                                         width: 980, appearance: appearance)
                    let name = "s129-\(bySlot ? "by-slot" : "total")-\(range.rawValue)h-\(appearance.rawValue)"
                    Attachment.record(Attachment(studio, named: name + "-studio.png"))
                    Attachment.record(Attachment(viewer, named: name + "-viewer.png"))
                    #expect(viewer == studio, "\(name): the viewer's chart is the Studio's, pixel for pixel")
                }
            }
        }
    }
}
