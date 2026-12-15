import SwiftUI

// Each slot's last 24 hours as a strip beneath its tile (S-52). The left edge is 24 hours ago and the right edge is now,
// and position is linear in time. A held span takes the held role and an unconfirmed one its own; idle is hollow, an
// outline with nothing inside, as a free tile is; time nothing observed is unknown, hatched in the stale role, so it is
// visibly neither held nor idle. Where the history keeps less than the whole day, the part it does not cover is unknown,
// never blank. A hold narrower than one pixel still draws one pixel.
//
// The strip is data, not decoration (D-07): spans are drawn as they are, with no smoothing and no gradient, on a `Canvas`
// that `ImageRenderer` renders. A strip of colour says nothing to VoiceOver, so each one is spoken as its summary: how
// long the place was held, held by a holder nothing confirms, idle and unknown, in whole minutes that add up to the day.
//
// The strips come from the service's history export (S-51), matched to tiles by pool and position in the pool's row, as
// the history keys a place. A reserved pool's places carry their own strips under their own tiles, and are never added
// to the numbered pool's. A snapshot with no history draws no strip; a history with nothing for a place draws its whole
// day unknown.

struct HistoryStrip: Equatable {
    enum Kind: String, CaseIterable { case held, unconfirmed, idle, unknown }
    /// One stretch of the day, in seconds relative to now: `from` before `to`, both between minus the window and zero.
    struct Span: Equatable {
        var kind: Kind
        var from: Double
        var to: Double
    }
    /// The day the strip spans, in seconds.
    let window: Double
    /// Every moment of the window, in order, adjacent spans of one kind merged.
    let spans: [Span]

    /// The strip's height, in points: thin, under a tile of 36.
    static let height: CGFloat = 4
    /// The space between a tile and its strip.
    static let gap: CGFloat = 2
    /// The hatching of unknown time: one stale dot in every this many along each row, moved one on each row.
    static let hatch = 3

    /// The strip of one place, from its part of the export: the whole window unknown where there is none.
    init(_ place: HoldHistory.Export.Place?, windowSeconds: Int = Int(HoldHistory.windowNanoseconds / 1_000_000_000)) {
        let window = Double(max(1, windowSeconds))
        self.window = window
        var spans: [Span] = []
        func add(_ kind: Kind, _ from: Double, _ to: Double) {
            // Never before the window or the span before, never after now.
            let from = max(min(0, max(-window, from)), spans.last?.to ?? -window), to = min(0, max(-window, to))
            guard to > from else { return }
            if let last = spans.last, last.kind == kind, last.to == from { spans[spans.count - 1].to = to; return }
            spans.append(Span(kind: kind, from: from, to: to))
        }
        var cursor = -window
        for span in place?.spans ?? [] {
            // Anything the export does not cover, before its window starts or between its spans, is unknown.
            if span.from > cursor { add(.unknown, cursor, span.from) }
            add(Kind(rawValue: span.state) ?? .unknown, max(cursor, span.from), span.to)
            cursor = max(cursor, span.to)
        }
        if cursor < 0 { add(.unknown, cursor, 0) }
        self.spans = spans
    }

    /// The strips of a pool's places, keyed by each place's id, or nil where there is no history to draw from. Only a
    /// numbered or reserved pool's places have one: an allowance and a shared pool are not kept.
    static func strips(_ pool: ResourceRowsContent.Pool, history: HoldHistory.Export?) -> [String: HistoryStrip]? {
        guard let history, pool.poolClass == "numbered" || pool.poolClass == "reserved" else { return nil }
        var strips: [String: HistoryStrip] = [:]
        for (offset, place) in ResourceRowsContent.places(pool).enumerated() {
            let kept = history.places.first { $0.pool == pool.id && $0.poolClass == pool.poolClass && $0.place == offset + 1 }
            strips[place.id] = HistoryStrip(kept, windowSeconds: history.windowSeconds)
        }
        return strips
    }

    // MARK: Drawing

    /// One run of whole pixel columns drawn in one treatment.
    struct Band: Equatable {
        let kind: Kind
        let x: Int
        let width: Int
    }
    /// The column a moment falls on, for a strip `width` pixels wide.
    private func column(_ seconds: Double, width: Int) -> Int {
        Int((Double(width) * (seconds + window) / window).rounded())
    }
    /// The spans as columns of a strip `width` pixels wide, in the order they are drawn: unknown and idle first, then
    /// occupied time over them, so a short hold widened to its one pixel is never covered by its neighbours.
    func bands(width: Int) -> [Band] {
        guard width > 0 else { return [] }
        let bands = spans.map { span -> Band in
            var start = column(span.from, width: width), end = column(span.to, width: width)
            if end <= start { start = min(start, width - 1); end = start + 1 }
            return Band(kind: span.kind, x: start, width: end - start)
        }
        return bands.filter { $0.kind == .unknown || $0.kind == .idle } + bands.filter { $0.kind == .held || $0.kind == .unconfirmed }
    }

    // MARK: Words

    /// How long the window was in each state, in milliseconds. Together they are the window.
    struct Durations: Equatable {
        var held = 0, unconfirmed = 0, idle = 0, unknown = 0
        var total: Int { held + unconfirmed + idle + unknown }
        subscript(kind: Kind) -> Int {
            get {
                switch kind { case .held: held; case .unconfirmed: unconfirmed; case .idle: idle; case .unknown: unknown }
            }
            set {
                switch kind { case .held: held = newValue; case .unconfirmed: unconfirmed = newValue; case .idle: idle = newValue; case .unknown: unknown = newValue }
            }
        }
    }
    private static func milliseconds(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
    /// Each span's length from its rounded ends, so the parts add up to the window exactly.
    var durations: Durations {
        var durations = Durations()
        for span in spans { durations[span.kind] += Self.milliseconds(span.to) - Self.milliseconds(span.from) }
        return durations
    }
    /// The durations in whole minutes that add up to the window's: each part rounded down, then the minutes left over
    /// given to the parts that lost most, in the order held, unconfirmed, idle, unknown where they lost the same.
    var minutes: [Kind: Int] {
        let parts = durations, minute = 60_000
        var whole = Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, parts[$0] / minute) })
        let left = Self.milliseconds(window) / minute - whole.values.reduce(0, +)
        let order = Kind.allCases.filter { parts[$0] > 0 }.sorted { parts[$0] % minute > parts[$1] % minute }
        for kind in order.prefix(max(0, left)) { whole[kind, default: 0] += 1 }
        return whole
    }
    /// The strip in words, as VoiceOver says it: "Last 24 hours: held 3 hours, idle 20 hours 30 minutes, unknown 30 minutes".
    /// A state the window never had is left out; one that lasted under a minute says so.
    func summary(language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        func format(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
        }
        let parts = durations, minutes = minutes
        let said = Kind.allCases.compactMap { kind -> String? in
            guard parts[kind] > 0 else { return nil }
            return format("history." + kind.rawValue, Self.duration(minutes[kind] ?? 0, language: language))
        }
        return format("history.summary", said.joined(separator: text("history.separator")))
    }
    /// Whole minutes in words: hours and minutes, each plural-correct, or "less than 1 minute".
    static func duration(_ minutes: Int, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        func count(_ key: String, _ value: Int) -> String { String(format: text(key), locale: Locale(identifier: language), arguments: [value]) }
        guard minutes > 0 else { return text("history.lessThanMinute") }
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return count("history.minutes", rest) }
        if rest == 0 { return count("history.hours", hours) }
        return String(format: text("history.duration"), locale: Locale(identifier: language), count("history.hours", hours), count("history.minutes", rest))
    }
}

/// A place's strip, drawn on a `Canvas` the width it is given and `HistoryStrip.height` high.
struct HistoryStripView: View {
    let strip: HistoryStrip
    var language = "en"
    @Environment(\.displayScale) private var scale

    var body: some View {
        Canvas { context, size in
            // Pixels, not points: a span is whole pixels wide and the hatching is set on the pixel grid.
            let pixel = 1 / max(1, scale)
            let width = Int((size.width / pixel).rounded(.down)), high = Int((size.height / pixel).rounded(.down))
            for band in strip.bands(width: width) {
                let rect = CGRect(x: CGFloat(band.x) * pixel, y: 0, width: CGFloat(band.width) * pixel, height: CGFloat(high) * pixel)
                switch band.kind {
                case .held: context.fill(Path(rect), with: .color(Palette.held.color))
                case .unconfirmed: context.fill(Path(rect), with: .color(Palette.unconfirmed.color))
                case .idle:
                    // Hollow: its top and bottom rows in the free outline, nothing between them.
                    context.fill(Path(CGRect(x: rect.minX, y: 0, width: rect.width, height: pixel)), with: .color(Palette.freeOutline.color))
                    context.fill(Path(CGRect(x: rect.minX, y: CGFloat(high - 1) * pixel, width: rect.width, height: pixel)),
                                 with: .color(Palette.freeOutline.color))
                case .unknown:
                    var dots = Path()
                    for row in 0..<high {
                        for x in band.x..<(band.x + band.width) where (x + row) % HistoryStrip.hatch == 0 {
                            dots.addRect(CGRect(x: CGFloat(x) * pixel, y: CGFloat(row) * pixel, width: pixel, height: pixel))
                        }
                    }
                    context.fill(dots, with: .color(Palette.stale.color))
                }
            }
        }
        .frame(height: HistoryStrip.height)
        .accessibilityElement()
        .accessibilityLabel(strip.summary(language: language))
    }
}

// A replay's card is the Mac's; the iPad (S-89) shares the strip only.
#if os(macOS)
extension CardContent {
    /// The card a history replay draws (S-52): the overview of the replay's last pools reading, each place with the day
    /// the replay's own readings made. Nothing else is read: the Studio's jobs are unknown and the card says it is a replay.
    static func historyReplay(_ history: HoldHistory.Export, pools: ResourceRowsContent?) -> CardContent {
        var content = CardContent.live(.notObserved)
        content.headerKey = "history.replay.header"; content.headerSymbol = "clock.arrow.circlepath"
        content.noteKey = "history.replay.note"; content.footerKey = "Fixture data is not gate or landing evidence."
        content.resources = pools ?? .notObserved
        content.history = history
        return content.showing(.overview)
    }
}
#endif
