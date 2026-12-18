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

    /// A strip of these spans over a window of `window` seconds before now.
    init(window: Double, spans: [Span]) { self.window = max(1, window); self.spans = spans }
    /// The same strip over its last `seconds` only (S-122): every span cut at the new window's start, nothing moved.
    func clipped(to seconds: Double) -> HistoryStrip {
        let start = -min(window, max(1, seconds))
        return HistoryStrip(window: -start, spans: spans.compactMap { span in
            let from = max(start, span.from)
            return span.to > from ? Span(kind: span.kind, from: from, to: span.to) : nil
        })
    }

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

// MARK: - Studio activity (S-121)

// The numbered pool's use over the last one, six or 24 hours as one chart (STUDIO-BOARD.md § History): a stepped count of
// occupied places on a time axis, with a labelled count scale and subtle grid lines, and the range's figures beside its
// heading: the average, the peak with its cap and the time at capacity. Six hours is the default.
//
// Everything drawn and said comes from `HoldHistory.Export.activity`: the retained intervals swept over the range, counted
// only where every numbered place was observed (D-23). The line is the sweep's steps, one per run of one count; where
// nothing was covered the line stops and starts again after, so it never joins the ends of a gap and nothing is drawn for
// unknown time. Neither the pixels nor the current count supply history, so the figures are the same at any width.
// No history gives no chart, nor does one that has covered none of the day yet: the board says "No history yet" under its
// places instead, as before (D-23). A range the history did not cover says so and gives no percentage, and a range observed
// idle gives zero.
//
// A point is inspected by the pointer, a tap, the keyboard or VoiceOver: each lands on one of the range's 120 columns, so
// the pointer and the keyboard reach the same instants, and the reading says that instant's time and occupied count, or
// that it was not observed. The instant is kept as a time, not a column, so a change of range keeps it where it is still
// inside the range and clamps it to the range where it is not. Times are the viewer's wall clock; an hour that a change from
// daylight saving repeats is named with its zone.
//
// By slot (S-122) draws the same range on the same axis as one lane for each numbered place, in the place's order, in place
// of the strips the tiles carried (S-52): held in the held role, an unconfirmed holder in its own, idle as nothing on the
// surface, and unknown hatched in the stale role, so the four never read alike. A lane is the place's retained spans cut to
// the range; a hold narrower than a pixel still draws one and still counts its own duration in the figures, which are the
// Total's. The inspected instant and its reading stay as they were across the switch, and By slot says each place's state
// at it. Only the numbered pool's places have lanes; a reserved pool's history stays with its meter.

struct ActivityChart: Equatable {
    enum Range: Int, CaseIterable, Identifiable {
        case one = 1, six = 6, day = 24
        var id: Int { rawValue }
        var seconds: Int { rawValue * 3_600 }
        var milliseconds: Int { seconds * 1000 }
    }
    let range: Range
    /// The figures and steps of the range; nil where the history keeps no numbered place.
    let activity: HoldHistory.Export.Activity?
    /// By slot (S-122): one lane for each place the history keeps for the numbered pool, in the pool's order.
    struct Lane: Equatable {
        /// The place's position in the pool's row, from 1: the lane's label.
        let number: Int
        /// The place's retained spans cut to the range.
        let strip: HistoryStrip
    }
    let lanes: [Lane]

    /// The chart's height at the default text size, the study's 108 points: the plot, then the time axis under it.
    static let height: CGFloat = 108
    /// The room under the heading row: the board's 11 points round each heading row (STUDIO-BOARD.md). Its own constant, as the
    /// iPad's target compiles this file without the board's.
    static let headingRoom: CGFloat = 11
    /// The count scale's column at the leading edge, and the room the last time label keeps at the trailing edge.
    static let gutter: CGFloat = 20
    /// The plot's top and its baseline, from the chart's top.
    static let plotTop: CGFloat = 6
    static let baseline: CGFloat = 84
    /// The time labels' line, from the chart's top.
    static let axisLine: CGFloat = 98
    /// The step line's weight, the study's.
    static let lineWidth: CGFloat = 1.7
    /// The fill under the line: the held colour, this strong at the top and this at the baseline.
    static let fillTop = 0.38
    static let fillBottom = 0.035
    /// The room a time label or the cursor's reading is given.
    static let labelRoom: CGFloat = 150
    /// The columns a range is inspected in: the pointer and the keyboard land on the same ones.
    static let columns = 120

    init(_ history: HoldHistory.Export, pool: String? = nil, range: Range = .six) {
        self.range = range
        activity = history.activity(pool: pool, seconds: range.seconds)
        let id = pool ?? history.places.first { $0.poolClass == "numbered" }?.pool
        lanes = history.places.filter { $0.poolClass == "numbered" && $0.pool == id }.sorted { $0.place < $1.place }.map { place in
            Lane(number: place.place, strip: HistoryStrip(place, windowSeconds: history.windowSeconds).clipped(to: Double(range.seconds)))
        }
    }
    /// The chart of the numbered pool the board heads with, or nil where there is no history to draw from.
    static func chart(_ history: HoldHistory.Export?, pool: ResourceRowsContent.Pool?, range: Range = .six) -> ActivityChart? {
        guard let history else { return nil }
        if let pool, pool.poolClass != "numbered" { return nil }
        return ActivityChart(history, pool: pool?.id, range: range)
    }
    /// Whether the board draws the chart: where the history has covered any of the numbered pool's day. Until then the
    /// board says "No history yet" under its places, as it did before the chart (D-23), and keeps its height.
    static func shows(_ history: HoldHistory.Export?, pool: ResourceRowsContent.Pool?) -> Bool {
        guard let history, pool?.poolClass ?? "numbered" == "numbered" else { return false }
        return (history.summary(pool: pool?.id)?.coveredMilliseconds ?? 0) > 0
    }
    var summary: HoldHistory.Export.Summary? { activity?.summary }
    /// The places the history keeps for the pool: the top of the count scale. Never fewer than one, so a scale is drawn.
    var places: Int { max(1, summary?.places ?? 0) }
    var steps: [HoldHistory.Export.Step] { activity?.steps ?? [] }

    // MARK: Geometry

    /// Runs of steps that touch: each is drawn as one line, and a gap between two runs is never crossed.
    var runs: [[HoldHistory.Export.Step]] {
        steps.reduce(into: [[HoldHistory.Export.Step]]()) { runs, step in
            if let last = runs.last?.last, last.to == step.from { runs[runs.count - 1].append(step) } else { runs.append([step]) }
        }
    }
    /// The plot inside a chart `width` wide.
    static func plot(width: CGFloat) -> CGRect {
        CGRect(x: gutter, y: plotTop, width: max(1, width - 2 * gutter), height: baseline - plotTop)
    }
    /// Where an instant, in milliseconds before now, falls across the plot.
    func x(_ milliseconds: Int, in plot: CGRect) -> CGFloat {
        plot.minX + plot.width * CGFloat(milliseconds + range.milliseconds) / CGFloat(range.milliseconds)
    }
    /// Where a count of occupied places stands in the plot.
    func y(_ occupied: Int, in plot: CGRect) -> CGFloat { plot.maxY - plot.height * CGFloat(occupied) / CGFloat(places) }
    /// One run as a stepped line: level along each step, straight up or down where the count changes, nothing between runs.
    func line(_ run: [HoldHistory.Export.Step], in plot: CGRect) -> Path {
        var path = Path()
        for (index, step) in run.enumerated() {
            let start = CGPoint(x: x(step.from, in: plot), y: y(step.occupied, in: plot))
            if index == 0 { path.move(to: start) } else { path.addLine(to: start) }
            path.addLine(to: CGPoint(x: x(step.to, in: plot), y: y(step.occupied, in: plot)))
        }
        return path
    }
    /// The run's line closed down to the baseline: the area the fill takes.
    func area(_ run: [HoldHistory.Export.Step], in plot: CGRect) -> Path {
        guard let first = run.first, let last = run.last else { return Path() }
        var path = line(run, in: plot)
        path.addLine(to: CGPoint(x: x(last.to, in: plot), y: plot.maxY))
        path.addLine(to: CGPoint(x: x(first.from, in: plot), y: plot.maxY))
        path.closeSubpath()
        return path
    }
    /// The counts the scale labels, with a grid line at each: every count up to four places, then about three steps.
    var scale: [Int] {
        let step = places <= 4 ? 1 : Int((Double(places) / 3).rounded(.up))
        return Array(stride(from: 0, through: places, by: step))
    }

    /// The height of each lane's row in the plot: the study's 13 points, less where more places must share the plot.
    var lanePitch: CGFloat { min(13, (Self.baseline - Self.plotTop) / CGFloat(max(1, lanes.count))) }
    /// A lane's bar inside its row, the study's 9 points in 13, from the top of the plot.
    func laneBar(_ index: Int, in plot: CGRect) -> CGRect {
        let pitch = lanePitch, bar = (pitch * 9 / 13).rounded()
        return CGRect(x: plot.minX, y: (plot.minY + CGFloat(index) * pitch + (pitch - bar) / 2).rounded(), width: plot.width, height: bar)
    }
    /// The lines between the lanes, and above the first and under the last.
    func laneRules(in plot: CGRect) -> [CGFloat] {
        (0...lanes.count).map { (plot.minY + CGFloat($0) * lanePitch).rounded(.down) + 0.5 }
    }

    // MARK: Time

    /// The time labels under the plot, in milliseconds before now: whole steps of a sixth of the range on the viewer's
    /// clock, then "Now" at the end. A label too close to "Now" to stand beside it is left out.
    func ticks(now: Date, timeZone: TimeZone) -> [Int] {
        let step = range.seconds / 6
        let wall = Int(now.timeIntervalSince1970.rounded(.down)) + timeZone.secondsFromGMT(for: now)
        var tick = -((wall % step + step) % step) * 1000 - Int(now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) * 1000)
        var ticks: [Int] = []
        while tick >= -range.milliseconds {
            if tick < -range.milliseconds / 12 { ticks.append(tick) }
            tick -= step * 1000
        }
        return ticks.reversed()
    }
    /// A time on the viewer's clock, "06:15", with its zone where daylight saving's change repeats that hour: "01:30 BST",
    /// "01:30 GMT".
    static func time(_ date: Date, timeZone: TimeZone, language: String = "en") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language)
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        let said = formatter.string(from: date)
        guard repeated(date, in: timeZone), let zone = timeZone.abbreviation(for: date) else { return said }
        return said + " " + zone
    }
    /// True when the clock reads the same at another instant within two hours: the hour a change from daylight saving repeats.
    static func repeated(_ date: Date, in timeZone: TimeZone) -> Bool {
        let offset = timeZone.secondsFromGMT(for: date)
        for probe in [-7_200.0, 7_200.0] {
            let other = timeZone.secondsFromGMT(for: date.addingTimeInterval(probe))
            guard other != offset else { continue }
            if timeZone.secondsFromGMT(for: date.addingTimeInterval(TimeInterval(offset - other))) == other { return true }
        }
        return false
    }

    // MARK: Inspection

    /// The column an x in the plot falls in, clamped to the plot.
    static func column(x: CGFloat, in plot: CGRect) -> Int {
        min(columns - 1, max(0, Int(((x - plot.minX) / plot.width * CGFloat(columns)).rounded(.down))))
    }
    /// The column an instant falls in, clamped to the range.
    func column(_ milliseconds: Int) -> Int {
        min(Self.columns - 1, max(0, (milliseconds + range.milliseconds) * Self.columns / range.milliseconds))
    }
    /// The instant a column is inspected at, in milliseconds before now: its middle.
    func instant(column: Int) -> Int {
        let column = min(Self.columns - 1, max(0, column))
        return -range.milliseconds + (2 * column + 1) * range.milliseconds / (2 * Self.columns)
    }
    /// The keyboard's next instant: one column on from the instant now inspected, or the last column where none is.
    func step(from milliseconds: Int?, by columns: Int) -> Int {
        guard let milliseconds else { return instant(column: columns < 0 ? Self.columns - 1 : 0) }
        return instant(column: column(clamped(milliseconds)) + columns)
    }
    /// An instant brought inside the range: a cursor from a longer range stands at the range's nearest end.
    func clamped(_ milliseconds: Int) -> Int { min(0, max(-range.milliseconds, milliseconds)) }
    /// What the history says of one instant: the occupied count where every place was observed, or nil where it was not.
    func occupied(at milliseconds: Int) -> Int? {
        let at = clamped(milliseconds)
        return steps.first { $0.from <= at && (at < $0.to || at == 0 && $0.to == 0) }?.occupied
    }

    // MARK: Words

    private static func text(_ key: String, _ language: String) -> String { PreviewStrings.text(key, language: language) }
    private static func format(_ key: String, _ language: String, _ arguments: CVarArg...) -> String {
        String(format: text(key, language), locale: Locale(identifier: language), arguments: arguments)
    }
    /// The range's figures as the heading shows them. A figure the history cannot give is nil: no percentage without coverage.
    struct Figures: Equatable {
        /// "83%"
        var average: String?
        /// "2 / 3"
        var peak: String?
        /// "20 min"
        var atCapacity: String?
        /// "Not observed", where none of the range was covered.
        var none: String?
        /// "Covers 30 minutes of the last 6 hours", where part of the range was not covered.
        var coverage: String?
        /// "10 idle slot-minutes"
        var idle: String?
        /// The figures as VoiceOver says them, in one sentence.
        var spoken: String
    }
    /// The range in words: "Last 6 hours".
    func rangeWords(language: String = "en") -> String { ResourceText.count("board.activity.last", range.rawValue, language: language) }
    func figures(language: String = "en") -> Figures {
        let range = rangeWords(language: language)
        guard let summary, let average = summary.average else {
            let none = Self.text("board.activity.none", language)
            return Figures(none: none, spoken: Self.format("board.activity.spokenNone", language, range, none))
        }
        let percent = Self.format("board.activity.percent", language, Int((average * 100).rounded()))
        let peak = Self.format("board.activity.peakValue", language, summary.peak, summary.places)
        let full = ResourceText.running(summary.fullMilliseconds / 1000, language: language)
        let idle = ResourceText.count("history.figures.idle", summary.idleSlotMinutes, language: language)
        let covered = HistoryStrip.duration(summary.coveredMilliseconds / 60_000, language: language)
        let coverage = summary.hasUnknown
            ? Self.format("board.activity.coverage", language, covered, HistoryStrip.duration(self.range.rawValue * 60, language: language)) : nil
        // The figures, the idle slot-minutes, and where part of the range was not covered, how much was, as its own sentence.
        let spoken = Self.format("board.activity.spoken", language, range, percent, summary.peak,
                                 ResourceText.count("history.figures.slots", summary.places, language: language), full)
            + Self.text("history.separator", language) + idle + (coverage.map { Self.text("board.activity.then", language) + $0 } ?? "")
        return Figures(average: percent, peak: peak, atCapacity: full, coverage: coverage, idle: idle, spoken: spoken)
    }
    /// The reading at an instant as the cursor's label shows it: "06:15 · 2 of 3", or "06:15 · Not observed".
    func reading(at milliseconds: Int, now: Date, timeZone: TimeZone, language: String = "en") -> String {
        let at = clamped(milliseconds), time = Self.time(now.addingTimeInterval(Double(at) / 1000), timeZone: timeZone, language: language)
        guard let occupied = occupied(at: at) else { return Self.format("board.activity.unobserved", language, time) }
        return Self.format("board.activity.reading", language, time, occupied, places)
    }
    /// Each place's state at an instant, in lane order (S-122): held, unconfirmed, idle, or unknown where nothing observed it.
    func states(at milliseconds: Int) -> [HistoryStrip.Kind] {
        let at = Double(clamped(milliseconds)) / 1000
        return lanes.map { lane in
            lane.strip.spans.first { $0.from <= at && (at < $0.to || at == 0 && $0.to == 0) }?.kind ?? .unknown
        }
    }
    /// By slot's reading as VoiceOver says it: the instant and occupied count, then each place in turn: "06:15, 1 of 3 slots
    /// occupied, slot 1 held, slot 2 idle, slot 3 not observed".
    func spokenLanes(at milliseconds: Int, now: Date, timeZone: TimeZone, language: String = "en") -> String {
        let places = zip(lanes, states(at: milliseconds)).map { lane, kind in
            ResourceText.count("board.bySlot." + kind.rawValue, lane.number, language: language)
        }
        return ([spokenReading(at: milliseconds, now: now, timeZone: timeZone, language: language)] + places)
            .joined(separator: Self.text("history.separator", language))
    }
    /// The same reading as VoiceOver says it: "06:15, 2 of 3 slots occupied", or "06:15, not observed".
    func spokenReading(at milliseconds: Int, now: Date, timeZone: TimeZone, language: String = "en") -> String {
        let at = clamped(milliseconds), time = Self.time(now.addingTimeInterval(Double(at) / 1000), timeZone: timeZone, language: language)
        guard let occupied = occupied(at: at) else { return Self.format("board.activity.unobservedSpoken", language, time) }
        return Self.format("board.activity.readingSpoken", language, time, occupied,
                           ResourceText.count("history.figures.slots", places, language: language))
    }
}

private struct ActivityNowKey: EnvironmentKey { static let defaultValue: Date? = nil }
extension EnvironmentValues {
    /// The wall-clock time the activity chart's right edge is (S-121). Nil, as in the window, is the time it is drawn; a test
    /// sets one so its time labels do not move.
    var activityNow: Date? {
        get { self[ActivityNowKey.self] }
        set { self[ActivityNowKey.self] = newValue }
    }
}

/// The board's "Studio activity" section (S-121): its heading with the range's figures and the range control, then the chart,
/// then, where part of the range was not covered, how much was.
struct ActivitySection: View {
    let history: HoldHistory.Export
    var pool: ResourceRowsContent.Pool? = nil
    var language = "en"
    @State private var range: ActivityChart.Range
    /// The inspected instant, as a time: kept across a change of range.
    @State private var selected: Date?
    /// By slot (S-122) in place of the Total.
    @State private var bySlot: Bool
    /// The iPad's board, which scrolls (S-131): where the heading's one line does not fit, its figures and its controls go under the
    /// title, each whole, and the coverage wraps. A Mac window never sets it.
    @Environment(\.boardGrows) private var grows

    init(history: HoldHistory.Export, pool: ResourceRowsContent.Pool? = nil, language: String = "en", range: ActivityChart.Range = .six,
         selected: Date? = nil, bySlot: Bool = false) {
        self.history = history; self.pool = pool; self.language = language
        _range = State(initialValue: range); _selected = State(initialValue: selected); _bySlot = State(initialValue: bySlot)
    }
    static let titleKey = "board.activity.title"
    /// The room between two figures, and between the figures and the range control.
    static let spacing: CGFloat = 12
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        let chart = ActivityChart(history, pool: pool?.id, range: range)
        let figures = chart.figures(language: language)
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if grows {
                    ViewThatFits(in: .horizontal) {
                        heading(figures)
                        VStack(alignment: .leading, spacing: 8) {
                            title
                            ViewThatFits(in: .horizontal) {
                                ActivityFiguresView(figures: figures, language: language)
                                ActivityFiguresView(figures: figures, language: language, stacked: true)
                            }
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .center, spacing: Self.spacing) { ActivityRangeControl(range: $range, language: language); bySlotButton }
                                VStack(alignment: .leading, spacing: 8) { ActivityRangeControl(range: $range, language: language); bySlotButton }
                            }
                        }
                    }
                } else {
                    heading(figures)
                }
            }
            .padding(.bottom, ActivityChart.headingRoom)
            ActivityChartView(chart: chart, selected: $selected, bySlot: bySlot, language: language)
                .frame(height: ActivityChart.height)
                // The chart's own labels stand in its fixed geometry: on the iPad's board (S-131) they stop growing at the largest
                // ordinary text size, where they still fit it. The chart's figures above it and its spoken reading grow on.
                .dynamicTypeSize(grows ? DynamicTypeSize.xSmall ... .xxxLarge : DynamicTypeSize.xSmall ... .accessibility5)
            if let coverage = figures.coverage {
                Text(verbatim: coverage).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(grows ? nil : 1)
                    .fixedSize(horizontal: false, vertical: grows)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text(Self.titleKey))
    }
    private var title: some View {
        Text(text(Self.titleKey)).tracking(-0.35).typeStyle(.title).lineLimit(1).fixedSize()
            .accessibilityAddTraits(.isHeader)
    }
    /// The heading's one line, as every Mac window draws it: the title, the figures, the range and By slot.
    private func heading(_ figures: ActivityChart.Figures) -> some View {
        HStack(alignment: .center, spacing: Self.spacing) {
            title
            Spacer(minLength: Self.spacing)
            ActivityFiguresView(figures: figures, language: language)
            ActivityRangeControl(range: $range, language: language)
            bySlotButton
        }
    }
    /// "By slot" switches to the lanes and "Total" back, keeping the range and the inspected instant (S-122).
    private var bySlotButton: some View {
        Button { bySlot.toggle() } label: {
            Text(text(bySlot ? "board.bySlot.total" : "board.bySlot.show")).typeStyle(.body).lineLimit(1).fixedSize()
                .foregroundStyle(Palette.text.color).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text(bySlot ? "board.bySlot.totalSpoken" : "board.bySlot.showSpoken"))
    }
}

/// "Average 47%   Peak 6 / 6   At capacity 33 min", or "No history yet". The idle slot-minutes and the coverage rest under the
/// pointer and are spoken.
struct ActivityFiguresView: View {
    let figures: ActivityChart.Figures
    var language = "en"
    /// One figure to a line: the iPad's narrow window at the largest text (S-131).
    var stacked = false
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: ActivitySection.spacing))
        layout {
            if let none = figures.none {
                Text(verbatim: none).foregroundStyle(Palette.secondaryText.color)
            }
            ForEach([("board.activity.average", figures.average), ("board.activity.peak", figures.peak),
                     ("board.activity.atCapacity", figures.atCapacity)], id: \.0) { key, value in
                if let value {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(text(key)).foregroundStyle(Palette.secondaryText.color)
                        Text(verbatim: value).fontWeight(.medium).foregroundStyle(Palette.text.color)
                    }
                }
            }
        }
        .typeStyle(.body).lineLimit(1).fixedSize()
        .help(([figures.coverage, figures.idle] as [String?]).compactMap { $0 }.joined(separator: "\n"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(figures.spoken)
    }
}

/// The 1h / 6h / 24h control: a quiet track with the chosen range raised on it, as the study draws it. Each is a button.
struct ActivityRangeControl: View {
    @Binding var range: ActivityChart.Range
    var language = "en"
    var body: some View {
        HStack(spacing: 1) {
            ForEach(ActivityChart.Range.allCases) { option in
                let chosen = option == range
                Button { range = option } label: {
                    Text(verbatim: ResourceText.count("board.activity.range", option.rawValue, language: language))
                        .typeStyle(.body).lineLimit(1).fixedSize()
                        .foregroundStyle((chosen ? Palette.text : Palette.secondaryText).color)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background { if chosen { RoundedRectangle(cornerRadius: 6).fill(Palette.freeEdge.color) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ResourceText.count("board.activity.last", option.rawValue, language: language))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.freeFill.color))
    }
}

/// The chart itself: the count scale and its grid, the stepped line and its fill, the time axis, and the cursor where an instant
/// is inspected.
struct ActivityChartView: View {
    let chart: ActivityChart
    @Binding var selected: Date?
    /// One lane for each numbered place in place of the stepped total (S-122).
    var bySlot = false
    var language = "en"
    @Environment(\.activityNow) private var fixedNow
    @Environment(\.timeZone) private var timeZone
    @Environment(\.displayScale) private var scale
    /// The iPad's board (S-131), whose narrow window or largest text leaves the time labels too little room: they thin out rather than
    /// run into each other. A Mac window never sets it.
    @Environment(\.boardGrows) private var grows
    @Environment(\.dynamicTypeSize) private var textSize
    /// The room one time label ("06:00") needs beside the next at the default text size, its gap included.
    static let tickRoom: CGFloat = 52

    /// The time labels drawn: every one where a Mac window draws them; on the iPad's board, every second or third where they would
    /// otherwise touch, and none so close to "Now" that it would touch it.
    private func shownTicks(_ ticks: [Int], plot: CGRect) -> [Int] {
        guard grows, ticks.count > 1 else { return ticks }
        let room = TypeScale.scaled(Self.tickRoom, textSize)
        let pitch = abs(chart.x(ticks[1], in: plot) - chart.x(ticks[0], in: plot))
        let every = max(1, Int((room / max(pitch, 1)).rounded(.up)))
        return ticks.enumerated().filter { $0.offset % every == 0 && plot.maxX - chart.x($0.element, in: plot) >= room }.map(\.element)
    }

    var body: some View {
        let now = fixedNow ?? Date()
        GeometryReader { proxy in
            let plot = ActivityChart.plot(width: proxy.size.width)
            let at = selected.map { chart.clamped(Int(($0.timeIntervalSince(now) * 1000).rounded())) }
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    if bySlot {
                        lanes(context, plot: plot)
                    } else {
                        total(context, plot: plot)
                    }
                    if let at {
                        var cursor = Path()
                        // On the pixel grid, so the rule is one crisp pixel wherever the instant falls.
                        let x = chart.x(at, in: plot).rounded(.down) + 0.5
                        cursor.move(to: CGPoint(x: x, y: plot.minY)); cursor.addLine(to: CGPoint(x: x, y: plot.maxY))
                        context.stroke(cursor, with: .color(Palette.secondaryText.color), lineWidth: 1)
                    }
                }
                if bySlot {
                    // Each lane's place number at the leading edge, as the tiles number them.
                    ForEach(Array(chart.lanes.enumerated()), id: \.offset) { index, lane in
                        if chart.lanePitch >= 9 || index % 2 == 0 {
                            Text(verbatim: "\(lane.number)").typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize()
                                .frame(width: ActivityChart.gutter, alignment: .leading)
                                .position(x: ActivityChart.gutter / 2 + 1, y: chart.laneBar(index, in: plot).midY)
                        }
                    }
                } else {
                    // The count scale at the leading edge, each label on its grid line.
                    ForEach(chart.scale, id: \.self) { count in
                        Text(verbatim: "\(count)").typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize()
                            .frame(width: ActivityChart.gutter, alignment: .leading)
                            .position(x: ActivityChart.gutter / 2 + 1, y: chart.y(count, in: plot))
                    }
                }
                // The time axis: the viewer's clock at whole steps, and "Now" at the end.
                // A label at the range's start begins at its instant, as the study's first label does; the others are centred on theirs.
                ForEach(shownTicks(chart.ticks(now: now, timeZone: timeZone), plot: plot), id: \.self) { tick in
                    let first = tick < -chart.range.milliseconds + chart.range.milliseconds / 12
                    Text(verbatim: ActivityChart.time(now.addingTimeInterval(Double(tick) / 1000), timeZone: timeZone, language: language))
                        .typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize()
                        .frame(width: ActivityChart.labelRoom, alignment: first ? .leading : .center)
                        .position(x: chart.x(tick, in: plot) + (first ? ActivityChart.labelRoom / 2 : 0), y: ActivityChart.axisLine)
                }
                Text(PreviewStrings.text("board.activity.now", language: language)).typeStyle(.body)
                    .foregroundStyle(Palette.secondaryText.color).fixedSize()
                    .frame(width: proxy.size.width, alignment: .trailing)
                    .position(x: proxy.size.width / 2, y: ActivityChart.axisLine)
                if let at {
                    Text(verbatim: chart.reading(at: at, now: now, timeZone: timeZone, language: language))
                        .typeStyle(.body).foregroundStyle(Palette.text.color).fixedSize()
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.hairline.color))
                        .offset(x: min(max(plot.minX, chart.x(at, in: plot) + 6), plot.maxX - ActivityChart.labelRoom))
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): selected = date(ActivityChart.column(x: point.x, in: plot), now: now)
                case .ended: selected = nil
                }
            }
            .gesture(SpatialTapGesture().onEnded { tap in selected = date(ActivityChart.column(x: tap.location.x, in: plot), now: now) })
        }
        .focusable()
        // The window's arrow keys move the board's selection; with Option they move the chart's instant.
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            move(press.key == .leftArrow ? -1 : 1, now: now)
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel((bySlot ? ResourceText.count("board.bySlot.chart", chart.lanes.count, language: language)
                             : PreviewStrings.text("board.activity.chart", language: language)) + ", " + chart.rangeWords(language: language))
        .accessibilityValue(selected.map { spoken(Int(($0.timeIntervalSince(now) * 1000).rounded()), now: now) } ?? chart.figures(language: language).spoken)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(1, now: now)
            case .decrement: move(-1, now: now)
            @unknown default: break
            }
        }
    }
    /// The Total: the count scale's grid, then each run's fill and stepped line.
    private func total(_ context: GraphicsContext, plot: CGRect) {
        for count in chart.scale {
            let y = chart.y(count, in: plot).rounded(.down) + 0.5
            var grid = Path()
            grid.move(to: CGPoint(x: plot.minX, y: y)); grid.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(grid, with: .color(Palette.hairline.color), lineWidth: Hairline.thickness)
        }
        let gradient = Gradient(colors: [Palette.held.color.opacity(ActivityChart.fillTop), Palette.held.color.opacity(ActivityChart.fillBottom)])
        for run in chart.runs {
            context.fill(chart.area(run, in: plot), with: .linearGradient(gradient, startPoint: CGPoint(x: 0, y: plot.minY),
                                                                           endPoint: CGPoint(x: 0, y: plot.maxY)))
            context.stroke(chart.line(run, in: plot), with: .color(Palette.held.color),
                           style: StrokeStyle(lineWidth: ActivityChart.lineWidth, lineCap: .butt, lineJoin: .miter))
        }
    }
    /// By slot (S-122): the lanes' rules, then each lane's spans on the plot's pixel columns, occupied time over the rest so a
    /// hold narrower than a pixel still draws one.
    private func lanes(_ context: GraphicsContext, plot: CGRect) {
        for y in chart.laneRules(in: plot) {
            var rule = Path()
            rule.move(to: CGPoint(x: plot.minX, y: y)); rule.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(rule, with: .color(Palette.hairline.color), lineWidth: Hairline.thickness)
        }
        let pixel = 1 / max(1, scale)
        let columns = Int((plot.width / pixel).rounded(.down))
        for (index, lane) in chart.lanes.enumerated() {
            let bar = chart.laneBar(index, in: plot)
            for band in lane.strip.bands(width: columns) {
                let rect = CGRect(x: plot.minX + CGFloat(band.x) * pixel, y: bar.minY, width: CGFloat(band.width) * pixel, height: bar.height)
                switch band.kind {
                case .held: context.fill(Path(rect), with: .color(Palette.held.color))
                case .unconfirmed: context.fill(Path(rect), with: .color(Palette.unconfirmed.color))
                case .idle: break
                case .unknown:
                    var dots = Path()
                    let rows = Int((bar.height / pixel).rounded(.down))
                    for row in 0..<rows {
                        for x in band.x..<(band.x + band.width) where (x + row) % HistoryStrip.hatch == 0 {
                            dots.addRect(CGRect(x: plot.minX + CGFloat(x) * pixel, y: bar.minY + CGFloat(row) * pixel, width: pixel, height: pixel))
                        }
                    }
                    context.fill(dots, with: .color(Palette.stale.color))
                }
            }
        }
    }
    private func date(_ column: Int, now: Date) -> Date { now.addingTimeInterval(Double(chart.instant(column: column)) / 1000) }
    /// The inspected instant in words: its count, and By slot each place's state at it.
    private func spoken(_ milliseconds: Int, now: Date) -> String {
        bySlot ? chart.spokenLanes(at: milliseconds, now: now, timeZone: timeZone, language: language)
            : chart.spokenReading(at: milliseconds, now: now, timeZone: timeZone, language: language)
    }
    private func move(_ columns: Int, now: Date) {
        let at = selected.map { Int(($0.timeIntervalSince(now) * 1000).rounded()) }
        selected = now.addingTimeInterval(Double(chart.step(from: at, by: columns)) / 1000)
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
