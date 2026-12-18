#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Darwin
import SignalboxCore
import SwiftUI

// One place in a pool's row, drawn large enough to say what holds it (S-27): the holder's label as its
// source wrote it, and how long it has run. A place that is not held by a confirmed holder says which
// kind it is with a symbol and a word as well as its colour, so no state is told by colour alone.
//
// `SlotTile.Content` is what a tile says. The view draws exactly that and a test reads it, so the
// picture cannot say more or less than the words. A label too long for its tile is cut in the middle
// on screen and is whole in `spoken`, which is the tile's accessibility label.
//
// A running time is a duration in words. It is never a bar, a fraction or a percentage: nothing here
// knows how long a job should take.
//
// A place taken since the reading before fills, and one released drains (S-30). The colour rises through
// the tile from its lower edge, and the words of the state the tile ends in follow over the second half
// of the travel. Where a tile is in its travel is a pure function of a progress from 0 to 1: a capture
// evaluates it at the point it names and the window drives the same function from an animation of its
// own, started when a reading shows the change. At the end of the travel the tile is exactly the tile
// drawn with no travel at all, so nothing is said only by the movement.
//
// Work waiting for a pool stands behind its last place as ghost tiles (S-32): outlined, unfilled, in the
// row's neutral secondary colour, one per ticket and keyed by it. A ghost is not a place. It is never
// among a pool's places, so it is in no headline, meter or count of places, and it never fills or drains.
//
// An admitted ticket travels (S-56). Where the readings tie a filled place to the ticket that waited for it
// (`PoolMotion.admissions`, S-55), that ticket's ghost leaves where it stood behind the pool, or the "+N more" tile it was
// counted in, and moves to the place as the place fills, giving way to the place's own words as it arrives. The ghosts
// behind it close up over the same progress; one the reading now folds goes into the fold, and a ticket that left with no
// admission fades where it stood. Nothing is sent to a place the readings do not tie it to. A moving ghost's frame is a
// pure function of the progress between the frame it leaves and the frame it reaches, both measured from the row as it
// is drawn, because a render runs no matched-geometry animation; the window drives the same function. The row itself is
// the reading now throughout, and at the end of the travel nothing is in mid-air.
//
// A free place while recorded work waits for its pool is waste (S-33): the same hollow tile, outlined and
// worded in the waste role, with its own symbol and the words `ResourceRows.waste` gives. It travels as any
// free place does, and the hollow it drains into is that marked tile.
//
// A closed pool's places are one track (S-35, `ResourceRowsContent.closed`): each gap between two places on a
// line is filled in the held colour, so the row reads as one solid bar, and every tile keeps its own words. What
// waits behind the pool is never joined to it. When the pool closes between two readings the gaps close with
// the last place's fill, on the same progress and the same spring; at rest, and at the end of that change, the
// row is simply closed. Nothing else moves, glows or sounds.
//
// Held places breathe (S-59): a confirmed held place in a pool read now dims very slightly and very slowly and comes
// back, in one phase for the whole row, so a full row looks alive and not painted. The breath is a pure function of
// time to a brightness factor inside a narrow band. It carries no state: the colour, the label and the time already
// say held, and a still frame lacks nothing. Every other tile, and every tile of a pool not read now, is still.
//
// A tile's words are in the overview's type styles (S-36): a job's label is body text, a slot's name is an
// identifier in monospace, and the second line is body text with digits of one width. A place that is not simply
// held carries its symbol beside its first line, so its word has the whole second line. A tile is as large as its
// two lines need at the text size the environment names: its least width and its height grow with the text.
//
// Resting the pointer on a tile shows its whole text (S-63): the label as written, the raw slot identifier, the pool, the
// state in words and the running time, on one line. A ghost gives its ticket's whole name and its place in the owner's
// order. The same text is the tile's accessibility hint, so the keyboard and VoiceOver reach it with no pointer. It is
// composed from words already in the catalog. Source text is never translated or tidied, only escaped where it holds a
// control character, and the text is drawn verbatim: nothing in it is a link or runs.
//
// A held or unconfirmed place's label is read into its parts (S-47, `WorkLabel`): the tile is headed by the project, with
// the work item and kind beneath. A label that does not parse is shown whole as before. What is spoken and the resting text
// keep the label exactly as written.
//
// A confirmed holder's running time ticks between reads (S-57): the age as read plus the whole seconds since that reading
// was received, from `MotionPoint.elapsed` in a capture and a once-a-second timeline in the window. It ticks only while its
// pool is read now. Once the reading is 30 seconds old, the freshness contract's stale age, or once its pool is shown from a
// read kept from before, the time stops at the last value it showed while current and carries the last-known mark, because a
// clock ticking over dead data claims knowledge Control does not have. A holder nothing confirms does not tick: its process
// may be gone. A new reading's age is adopted directly, even when it is lower than the time shown: nothing runs backwards.
// The digits are of one width (`TypeStyle.body`), so a tick does not move the words around them.
//
// A landing-gate place is headed by what it is (S-72, `SlotName`): "Gate · " and the project whose queue runner holds it,
// or the project its holder's label names. That name is spoken after the raw id and written in the resting text beside
// it; the label stays in both, and the tile is still keyed by the raw id. Every other place's tile is as before: it stands
// in a row already named for its pool.
//
// The numbered pool's places are the board's one row across the window (S-117, `PlaceRow`): large tiles about 156 × 115 at
// 1024 points, numbered from 01 in the owner's slot order, each with its state mark at the top and its project, activity and
// running time at the bottom. A confirmed hold is the held colour with dark type; a free place is hollow and says "Free";
// a holder nothing confirms, an unread place and a stopped time each carry their own symbol and word. As many fit on a line
// as the width allows, never fewer than one, and more places wrap in order onto the next line: nothing counts six. Nothing
// waits beside the last place. The same `SlotTile` draws it, so a place's selection, resting text, menu, ticking time and
// travel are the same in either size.

struct SlotTile: View {
    typealias Place = ResourceRowsContent.Place

    struct Content: Equatable, Identifiable {
        /// The place's own id, so a tile is the same tile after another place is released.
        let id: String
        /// The pool the place is in: a change between two readings names both.
        let pool: String
        let state: Place.State
        /// The first line: the holder's label as written, or the slot's own name where there is no
        /// label to show. Nil for a free place its owner gives no name.
        let title: String?
        /// True when the first line is a slot's name: identifiers are the only monospaced text.
        let titleIsIdentifier: Bool
        /// Drawn before the second line. Nil for a held place, which its fill and its label already say.
        let symbol: String?
        /// The second line: a held place's running time, or the state's word.
        var status: String?
        /// The whole tile in words, as it is spoken. Nothing in it is cut short.
        var spoken: String
        /// A free place while recorded work waits for its pool (S-33): drawn in the waste role.
        var wasted = false
        /// A confirmed held place in a pool read now (S-59): only it breathes.
        var breathes = false
        /// A held place's running time and the words around it, so the time can tick between reads (S-57). Nil where the
        /// tile shows no running time.
        var running: Running? = nil
        /// The running time shown is not current (S-57): it has stopped, and carries the last-known mark.
        var stale = false
        /// The tile's menu copies process IDs and can reveal a recorded worktree (S-64, S-67).
        var menu: [TileMenu.Entry] = []
        /// On the board's row (S-117): the label's item and kind, under the project. Nil where the label names neither.
        var activity: String? = nil
        /// On the board's row (S-117): the running time and what follows it, on its own line. Nil where nothing has run.
        var elapsed: String? = nil
    }

    /// No tile is drawn narrower than this at the default text size: a label cut shorter says nothing. A row wraps first.
    static let minimumWidth: CGFloat = 88
    /// Two lines of text and the room round them, at the default text size.
    static let height: CGFloat = 36
    /// A tile's least width at a text size: it grows with the text it holds.
    static func minimumWidth(_ size: DynamicTypeSize) -> CGFloat { TypeScale.scaled(minimumWidth, size) }
    /// No tile is drawn wider than this at the default text size (S-68): a wider window gives its tiles room for longer labels
    /// up to it, and then leaves the rest of the line bare, so a tile never grows into a billboard. It is the pools column of
    /// the first-launch window and the default capture, 1100 points wide, where a pool of one place already fills its line,
    /// so that capture does not move.
    static let maximumWidth: CGFloat = 592
    /// A tile's greatest width at a text size: it grows with the text, as the least width does.
    static func maximumWidth(_ size: DynamicTypeSize) -> CGFloat { TypeScale.scaled(maximumWidth, size) }
    /// A tile's height at a text size: two lines of its text and the room round them.
    static func height(_ size: DynamicTypeSize) -> CGFloat { TypeScale.scaled(height, size) }
    /// How far a word on a tile's second line shrinks before it is cut: enough for the longest state and waste words of
    /// every language on the narrowest tile, with the line to themselves.
    static let shrink: CGFloat = 0.7
    static let spacing: CGFloat = 4
    static let corner: CGFloat = 5
    /// The most tiles ever put on one line, however wide the row.
    static let mostPerLine = 12

    /// The symbol a place that is not simply held carries beside its word.
    static func symbol(_ state: Place.State) -> String? {
        switch state {
        case .held: nil
        case .unconfirmed: "person.fill.questionmark"
        case .free: "square.dashed"
        case .unread: "questionmark.circle"
        }
    }
    /// The catalog key of the word a place that is not simply held carries beside its symbol.
    static func wordKey(_ state: Place.State) -> String? {
        switch state {
        case .held: nil
        case .unconfirmed: "pools.tile.unconfirmed"
        case .free: "pools.tile.free"
        case .unread: "pools.tile.unread"
        }
    }
    /// The palette role a tile's words are written in. Each is read against what the tile is filled with:
    /// the held colour takes its own dark text, a holder nothing confirms is filled in a colour the
    /// surface's own colour reads on in both appearances, and a hollow or tinted tile takes the row's text.
    /// A wasted place's words are the waste role, which reads on the surface in both appearances.
    static func textRole(_ state: Place.State, wasted: Bool = false) -> Palette {
        switch state {
        case .held: Palette.heldText
        case .unconfirmed: Palette.surface
        case .free: wasted ? Palette.waste : Palette.secondaryText
        case .unread: Palette.text
        }
    }

    /// What the tile for one place says. The place's claim, where it has one, is the pool's claim of the same id.
    /// `waits` are the tickets of the same read, where the rows were handed them: a wasted place shows the reasons
    /// their owner records for not admitting them.
    static func content(_ place: Place, in pool: ResourceRowsContent.Pool, waits: [QueuesContent.Wait]? = nil, language: String = "en",
                        worktrees: WorktreeLocations = .local) -> Content {
        let text = { PreviewStrings.text($0, language: language) }
        let claim = pool.claims.first { $0.id == place.id }
        // Labels are display data from the source, shown verbatim and never executed.
        let label = claim?.label.flatMap { $0.isEmpty ? nil : $0 }
        let time = claim?.ageSeconds.map { ResourceText.running($0, language: language) }
        let exclusive = claim?.exclusive == true ? text("pools.claim.exclusive") : nil
        let word = wordKey(place.state).map(text)
        let menu = TileMenu.entries(claim, language: language, worktrees: worktrees,
                                    canReveal: place.state == .held && pool.state == "available")
        // A gate tied to its work is headed by that, before the label (S-72).
        let slot = SlotName(place.id, in: pool, language: language)
        let named = slot.namesItsWork ? slot.readable : nil
        switch place.state {
        case .held:
            let title = label ?? text("pools.claim.unlabelled")
            let facts = [time, exclusive].compactMap { $0 }
            // The label as its parts (S-47): the project first, its item and kind beneath, before the time. What is spoken
            // keeps the label as written.
            let work = label.map(WorkLabel.init)
            let shown = (work?.beneath ?? []) + facts
            // On the board's row a gate tied to its work keeps the label's heading as its activity (S-117).
            let beneath = (named == nil ? work?.beneath : work.map { [$0.heading] }) ?? []
            var tile = Content(id: place.id, pool: pool.id, state: .held, title: named ?? work?.heading ?? title, titleIsIdentifier: false, symbol: nil,
                               status: shown.isEmpty ? nil : shown.joined(separator: " · "),
                               spoken: ([place.id, named, title].compactMap { $0 } + facts).joined(separator: ", "), breathes: pool.state == "available",
                               menu: menu, activity: beneath.isEmpty ? nil : beneath.joined(separator: " · "),
                               elapsed: facts.isEmpty ? nil : facts.joined(separator: " · "))
            // The time and the words around it, so it can tick (S-57). As read, a pool read now shows exactly the words above.
            guard let age = claim?.ageSeconds else { return tile }
            tile.running = Running(seconds: age, current: pool.state == "available", beneath: work?.beneath ?? [],
                                   spokenBefore: [place.id, named, title].compactMap { $0 },
                                   after: [exclusive].compactMap { $0 }, language: language,
                                   holder: claim?.processID.map { Holder(process: $0, start: claim?.processStart) })
            return ticked(tile, elapsed: 0)
        case .unconfirmed:
            // The tile has room for a short word; the sentence it stands for is spoken in full. The second line is the word, so
            // the label's project heads the tile and its item and kind are in what is spoken and the resting text (S-47).
            let beneath = named == nil ? (label.map { WorkLabel($0).beneath } ?? []) : []
            return Content(id: place.id, pool: pool.id, state: .unconfirmed, title: named ?? label.map { WorkLabel($0).heading } ?? place.id,
                           titleIsIdentifier: named == nil && label == nil,
                           symbol: symbol(.unconfirmed), status: word,
                           spoken: [place.id, named, text("pools.claim.unknown"), label, time, exclusive].compactMap { $0 }.joined(separator: ", "),
                           menu: menu, activity: beneath.isEmpty ? nil : beneath.joined(separator: " · "))
        case .free:
            // An owner that names no slot for a free place has no name to show: the id is then this app's own key.
            let name = (pool.slots ?? []).contains(place.id) ? place.id : nil
            // Waste says what was seen and why, where the owner records it, after the words; the mark stays first.
            if place.wasted, let waste = ResourceRows.waste(pool, waits: waits, language: language) {
                let status = ([waste.words] + waste.reasons).joined(separator: " · ")
                return Content(id: place.id, pool: pool.id, state: .free, title: name, titleIsIdentifier: true, symbol: ResourceRows.wasteSymbol,
                               status: status, spoken: ([name, waste.words] + waste.reasons).compactMap { $0 }.joined(separator: ", "), wasted: true)
            }
            return Content(id: place.id, pool: pool.id, state: .free, title: name, titleIsIdentifier: true, symbol: symbol(.free), status: word,
                           spoken: [name, word].compactMap { $0 }.joined(separator: ", "))
        case .unread:
            // A slot nothing current vouches for has a name and no holder to label it with.
            return Content(id: place.id, pool: pool.id, state: .unread, title: place.id, titleIsIdentifier: true, symbol: symbol(.unread), status: word,
                           spoken: [place.id, word].compactMap { $0 }.joined(separator: ", "))
        }
    }
    /// One tile per place of the pool, in the owner's slot order. Every place is drawn: no count caps them.
    static func contents(_ pool: ResourceRowsContent.Pool, waits: [QueuesContent.Wait]? = nil, language: String = "en",
                         worktrees: WorktreeLocations = .local) -> [Content] {
        ResourceRowsContent.places(pool).map { content($0, in: pool, waits: waits, language: language, worktrees: worktrees) }
    }
    /// The tiles as the lines they are drawn in, a fixed number to a line and the rest on the last.
    static func lines<Tile>(_ tiles: [Tile], perLine: Int) -> [[Tile]] {
        let width = max(1, perLine)
        return stride(from: 0, to: tiles.count, by: width).map { Array(tiles[$0..<min($0 + width, tiles.count)]) }
    }

    // MARK: Travel

    /// Which way a place is travelling between the reading before and this one.
    enum Travel: Equatable { case fill, drain }

    /// How long the window takes over one travel. Shorter than the time between two reads, so a travel has
    /// ended before the next reading can start another.
    static let travelSeconds = 0.6

    /// The travel two readings show for a tile's place, or none. Only a place the reading now shows occupied
    /// fills and only one it shows free drains, so a change that does not agree with what is drawn moves
    /// nothing. A holder replaced in one place is the new holder arriving. A place not read never moves.
    static func travel(_ content: Content, _ changes: PoolMotion.Changes) -> Travel? {
        switch content.state {
        case .held, .unconfirmed: changes.filled(content.id, in: content.pool) ? .fill : nil
        case .free: changes.drained(content.id, in: content.pool) ? .drain : nil
        case .unread: nil
        }
    }
    /// Whether the window starts a travel when what the readings show for a tile changes. A travel starts
    /// when one appears or turns into the other. It does not start when the change goes, which is the same
    /// reading delivered again, or when a tile is first drawn, which is the window opening on a state.
    static func starts(from old: Travel?, to new: Travel?) -> Bool { new != nil && new != old }

    /// The spring: how much of a tile is filled at each point of a fill. It is the first swing of a spring
    /// let go at empty, ended where the spring turns and scaled so that point is full. It is 0 at progress 0
    /// and exactly 1 at progress 1, where it has stopped moving, and it rises all the way between: it does
    /// not pass full and come back.
    static func fillFraction(_ progress: Double) -> Double {
        guard progress > 0 else { return 0 }
        guard progress < 1 else { return 1 }
        let damping = 0.6
        // The spring turns half a swing after it is let go: that is progress 1.
        let swing = Double.pi
        let natural = swing / (1 - damping * damping).squareRoot()
        func position(_ time: Double) -> Double {
            1 - exp(-damping * natural * time) * (cos(swing * time) + damping * natural / swing * sin(swing * time))
        }
        return position(progress) / position(1)
    }
    /// A drain is the fill run backwards: full at progress 0 and exactly empty at progress 1.
    static func drainFraction(_ progress: Double) -> Double { fillFraction(1 - progress) }
    /// How much of the tile, from its lower edge, is drawn occupied at a point of a travel.
    static func level(_ travel: Travel, _ progress: Double) -> Double {
        switch travel {
        case .fill: fillFraction(progress)
        case .drain: drainFraction(progress)
        }
    }
    /// How strongly a tile's words are drawn at a point of its travel: not at all through the first half,
    /// then rising evenly to whole at the end.
    static func labelOpacity(_ progress: Double) -> Double { min(1, max(0, (progress - 0.5) * 2)) }
    /// Where a tile is in its travel. A capture names a point and drives nothing, so the point is the
    /// answer. In the window the point is always the end, and the tile's own animation carries `position`
    /// from the travel before (`target` less one) to `target`.
    static func progress(given: Double, position: Double, target: Int) -> Double {
        let driven = 1 - (Double(target) - position)
        return min(1, max(0, min(given, driven)))
    }

    let content: Content
    /// What resting the pointer on the tile shows, and its accessibility hint (S-63). Nil gives neither.
    var help: String? = nil
    var language = "en"
    /// The row's breath: what its one repeating animation moves from 0 to 1 over a period (S-59). At rest it is 0.
    var breath: Double = 0
    /// The place's number in its pool's slot order, from 1, where it is drawn on the board's row (S-117). Nil draws the small tile.
    var number: Int? = nil
    @Environment(\.motionPoint) private var point
    @Environment(\.poolChanges) private var changes
    /// The selected place and what a click does (S-66).
    @Environment(\.slotSelection) private var selection
    @Environment(\.selectSlot) private var select
    /// The travel this tile's own animation is showing. It is kept here because the change that started it
    /// is gone from the environment at the next read, which may come before the travel ends.
    @State private var driven: Travel?
    /// The place as the reading before showed it, where the travel being shown started from it (S-132), kept with `driven`.
    @State private var from: Content?
    /// How many travels this tile has started. Each is one step of the animated position.
    @State private var runs = 0
    /// When the window received the reading this tile's running time was read in (S-57). A capture renders at once, so its
    /// timeline adds no whole second and the time is the point's alone.
    @State private var received = Date()
    /// The value a running time stopped at when its pool stopped being read now (S-57), kept until a new reading, and the least it
    /// shows while the same holder's time ticks on (S-132).
    @State private var clock = Clock()

    var body: some View {
        let shown = Self.travel(content, changes)
        TimelineView(TickSchedule(from: received, ticks: Self.ticks(content) && clock.stopped == nil)) { context in
            SlotFace(content: Self.ticked(content, elapsed: elapsed(at: context.date), stoppedAt: clock.stopped, floor: clock.floor),
                     before: driven == nil ? Self.before(content, changes, language: language) : from, travel: driven ?? shown,
                     given: point.progress, target: runs, position: Double(runs), breathAt: Self.breathTime(point), breath: breath, number: number)
        }
        .modifier(RestingText(text: help))
        .modifier(TileMenuModifier(entries: content.menu, language: language))
        // A selected place is ringed, outside its own shape, so its fill, words and outline are as they were (S-66).
        .overlay {
            if Self.selected(content, selection) {
                RoundedRectangle(cornerRadius: (number == nil ? Self.corner : PlaceRow.corner) + Self.ringGap).strokeBorder(Palette.text.color, lineWidth: Self.ringWidth)
                    .padding(-Self.ringGap).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { select?(SlotSelection.key(pool: content.pool, place: content.id)) }
        .accessibilityAddTraits(Self.selected(content, selection) ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select?(SlotSelection.key(pool: content.pool, place: content.id)) }
        // VoiceOver comes back to the place whose details were closed (S-131), where a window gives it the seam.
        .modifier(PlaceFocus(key: SlotSelection.key(pool: content.pool, place: content.id)))
        .onChange(of: shown) { old, new in
            guard Self.starts(from: old, to: new) else { return }
            driven = new
            from = Self.before(content, changes, language: language)
            // Even in time: the spring is in the function the face draws with, not in the animation.
            withAnimation(.linear(duration: Self.travelSeconds)) { runs += 1 }
        }
        .onChange(of: content.running) { old, new in
            guard !Self.continues(from: old, to: new) else { return }
            let now = Date()
            let shown = old.map { Self.shownSeconds($0, elapsed: elapsed(at: now), clock: clock) } ?? 0
            clock = Self.clock(from: old, shown: shown, to: new)
            received = now
        }
    }
    /// Whether a tile's place is the one selected (S-66): its pool and id make the selection's key.
    static func selected(_ content: Content, _ selection: SlotSelection?) -> Bool {
        selection?.key == SlotSelection.key(pool: content.pool, place: content.id)
    }
    /// The ring round a selected tile: this far outside its edge, in the text role, this thick. The gap between two tiles
    /// (`spacing`) is wider than the ring reaches into it, so it never touches the next tile.
    static let ringGap: CGFloat = 2
    static let ringWidth: CGFloat = 1.5
    /// The tile of its place in the reading before, where the readings compared it (S-132): the first frame of a travel says what
    /// stood there, a free place before a fill or the holder before a release, and never anything the reading before did not show.
    static func before(_ content: Content, _ changes: PoolMotion.Changes, language: String = "en") -> Content? {
        guard travel(content, changes) != nil, let earlier = changes.before(content.id, in: content.pool) else { return nil }
        return Self.content(earlier.place, in: earlier.pool, waits: changes.waitedBefore, language: language)
    }
    /// The seconds since this tile's reading: the point's, and in the window the whole seconds its timeline has counted.
    private func elapsed(at date: Date) -> Double { point.elapsed + max(0, date.timeIntervalSince(received)).rounded(.down) }
}

/// One tile at one point of its travel, or at rest. `position` is what an animation moves; everything
/// drawn comes from `SlotTile.progress`, `level` and `labelOpacity`, which a capture evaluates as well.
struct SlotFace: View, Animatable {
    let content: SlotTile.Content
    /// The place as the reading before showed it, where a travel starts from it (S-132). Nil draws the travel's start bare.
    var before: SlotTile.Content? = nil
    let travel: SlotTile.Travel?
    /// The progress the environment names: a capture's point, and the end in the window.
    let given: Double
    let target: Int
    var position: Double
    /// Where a capture's point puts the breath, in seconds, and the row's animated breath (S-59).
    var breathAt: Double = 0
    var breath: Double = 0
    /// The place's number on the board's row (S-117): the tile is drawn large. Nil draws the small tile.
    var number: Int? = nil
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }
    @Environment(\.dynamicTypeSize) private var size
    /// The iPad's board, which scrolls (S-131): a board tile alone on its line may be narrower than its least width, so a narrow window
    /// at the largest text keeps it inside the window. Its ideal width is the least still, so a line of several never takes it.
    @Environment(\.boardGrows) private var grows

    /// A state's or the waste's word is longer than a running time: the symbol stands beside the first line instead, so
    /// the word has the whole second line. A place with no name to show keeps its symbol below.
    private var symbolBesideTitle: Bool { content.symbol != nil && content.title != nil }

    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let title = content.title {
                // The middle gives way: a label's start names the tool and its end names the job.
                let name = Text(verbatim: title).typeStyle(content.titleIsIdentifier ? .identifier : .body)
                    .lineLimit(1).truncationMode(.middle)
                if symbolBesideTitle, let symbol = content.symbol {
                    HStack(spacing: 3) { Image(systemName: symbol).typeStyle(.body).accessibilityHidden(true); name }
                } else {
                    name
                }
            }
            if let status = content.status {
                HStack(spacing: 3) {
                    if !symbolBesideTitle, let symbol = content.symbol { Image(systemName: symbol).accessibilityHidden(true) }
                    // A running time that has stopped says it is not current (S-57); what is spoken says it in words.
                    if content.stale { Image(systemName: ResourceRows.lastKnownSymbol).accessibilityHidden(true) }
                    // A state's word is never the part cut short: it shrinks first. A held place's item and kind give way in
                    // the middle, so its item and its running time stay (S-47).
                    Text(verbatim: status).lineLimit(1).minimumScaleFactor(SlotTile.shrink)
                        .truncationMode(content.state == .held ? .middle : .tail)
                }.typeStyle(.body)
            }
        }
        .foregroundStyle(SlotTile.textRole(content.state, wasted: content.wasted).color)
        .padding(.horizontal, 6)
        .frame(minWidth: SlotTile.minimumWidth(size), idealWidth: SlotTile.minimumWidth(size), maxWidth: SlotTile.maximumWidth(size),
               minHeight: SlotTile.height(size), maxHeight: SlotTile.height(size), alignment: .leading)
    }
    /// The board's tile (S-117): the number and the state's mark along the top; the project, its activity and the running time,
    /// or the state's word, along the bottom. The project is the names' tier; the rest is body text, the activity a little quieter.
    private func board(_ number: Int, _ content: SlotTile.Content, parts: PlaceRow.Parts = .all, role: Palette? = nil) -> some View {
        let face = PlaceRow.face(content)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Text(verbatim: PlaceRow.number(number)).fontWeight(.medium).typeStyle(.body).lineLimit(1).fixedSize()
                    .opacity(parts.number ? 1 : 0)
                Spacer(minLength: 0)
                mark(face.mark).opacity(parts.rest ? 1 : 0)
            }
            Spacer(minLength: 4)
            Group {
            if let heading = face.heading {
                // The middle gives way: a label's start names the project and its end the work.
                Text(verbatim: heading).tracking(-0.45).typeStyle(.name).lineLimit(1).truncationMode(.middle)
            }
            if let activity = face.activity {
                // The kind is at the end of the line, so the middle gives way and the kind stays legible.
                Text(verbatim: activity).typeStyle(.body).opacity(PlaceRow.activityOpacity).lineLimit(1).truncationMode(.middle)
            }
            if let foot = face.foot {
                HStack(spacing: 4) {
                    if let symbol = face.footSymbol { Image(systemName: symbol).accessibilityHidden(true) }
                    Text(verbatim: foot).fontWeight(.medium).lineLimit(1).minimumScaleFactor(SlotTile.shrink)
                }
                .typeStyle(.body).padding(.top, face.heading == nil && face.activity == nil ? 0 : PlaceRow.footGap)
            }
            }
            .opacity(parts.rest ? 1 : 0)
        }
        .foregroundStyle((role ?? SlotTile.textRole(content.state, wasted: content.wasted)).color)
        .padding(PlaceRow.padding)
        .frame(minWidth: grows ? 0 : PlaceRow.least(size), idealWidth: PlaceRow.least(size), maxWidth: PlaceRow.most(size),
               minHeight: PlaceRow.height(size), maxHeight: PlaceRow.height(size), alignment: .topLeading)
    }
    /// The state's mark at the top of a board tile: a filled bar for a place occupied, a hollow one for a free place, and
    /// a symbol for every state that must not be read as either.
    @ViewBuilder private func mark(_ mark: PlaceRow.Mark) -> some View {
        switch mark {
        case .filled:
            RoundedRectangle(cornerRadius: 2).frame(width: PlaceRow.markWidth, height: 4).accessibilityHidden(true)
        case .hollow:
            RoundedRectangle(cornerRadius: 1.5).strokeBorder(lineWidth: 1).frame(width: PlaceRow.markWidth, height: 3).accessibilityHidden(true)
        case .symbol(let name):
            Image(systemName: name).typeStyle(.body).accessibilityHidden(true)
        }
    }
    @ViewBuilder private var face: some View {
        if let number { board(number, content) } else { words }
    }
    private var faceHeight: CGFloat { number == nil ? SlotTile.height(size) : PlaceRow.height(size) }
    private var outline: RoundedRectangle { RoundedRectangle(cornerRadius: number == nil ? SlotTile.corner : PlaceRow.corner) }
    private func tileLook(_ state: ResourceRowsContent.Place.State, wasted: Bool = false) -> (fill: Color, edge: Color) {
        number == nil ? ResourceRows.tile(state, wasted: wasted) : PlaceRow.tile(state, wasted: wasted)
    }
    /// The hollow a fill rises in: the free place the reading before drew, a waste place's look included, where it is known (S-132).
    private var hollowLook: (fill: Color, edge: Color) {
        guard number != nil, let before, before.state == .free else { return tileLook(.free) }
        return tileLook(.free, wasted: before.wasted)
    }

    /// The words of a tile part of the way through its travel. A small tile's come in over the second half (S-30). A board tile
    /// (S-132) keeps its number whole throughout, since its position never changes, and crossfades from the place as the reading
    /// before showed it to the place now, each in the ink of what lies under it: the hollow's above the level, the fill's below.
    /// So the first frame and the middle one say what stood there and the last says what stands there, and every word is legible.
    @ViewBuilder private func travelling(_ travel: SlotTile.Travel, progress: Double, level: CGFloat) -> some View {
        if let number {
            // The hollow's ink: a fill rises in the free place before (a waste place's ink included), a drain ends as the place now.
            let hollowRole = travel == .drain ? SlotTile.textRole(.free, wasted: content.wasted)
                : SlotTile.textRole(.free, wasted: before?.state == .free && before?.wasted == true)
            let occupiedRole = travel == .fill ? SlotTile.textRole(content.state, wasted: content.wasted) : SlotTile.textRole(.held)
            let shown = SlotTile.labelOpacity(progress)
            ZStack(alignment: .topLeading) {
                if let before {
                    inked(board(number, before, parts: .rest, role: hollowRole), board(number, before, parts: .rest, role: occupiedRole), level: level)
                        .opacity(1 - shown)
                }
                inked(board(number, content, parts: .rest, role: hollowRole), board(number, content, parts: .rest, role: occupiedRole), level: level)
                    .opacity(shown)
                inked(board(number, content, parts: .number, role: hollowRole), board(number, content, parts: .number, role: occupiedRole), level: level)
            }
        } else {
            face.opacity(SlotTile.labelOpacity(progress))
        }
    }
    /// One layer of words drawn twice: in the hollow's ink above `level` and in the fill's ink below it.
    private func inked<Hollow: View, Occupied: View>(_ hollow: Hollow, _ occupied: Occupied, level: CGFloat) -> some View {
        ZStack {
            hollow.mask(alignment: .top) { Rectangle().frame(height: max(0, faceHeight - level)) }
            occupied.mask(alignment: .bottom) { Rectangle().frame(height: max(0, level)) }
        }
    }

    var body: some View {
        let progress = SlotTile.progress(given: given, position: position, target: target)
        let look = tileLook(content.state, wasted: content.wasted)
        Group {
            if let travel, progress < 1 {
                // Part of the way: the hollow tile, and over its lower part the occupied one. What fills is
                // drawn as the tile will be; what drains is drawn as a held place, into the hollow it ends as.
                let level = faceHeight * SlotTile.level(travel, progress)
                let occupied = travel == .fill ? look : tileLook(.held)
                let hollow = content.state == .free ? look : hollowLook
                travelling(travel, progress: progress, level: level)
                    .background {
                        // A board tile's hollow is filled as the free place is at rest (S-132), so its first frame is that place.
                        if number != nil { outline.fill(hollow.fill) }
                        outline.fill(occupied.fill).mask(alignment: .bottom) { Rectangle().frame(height: level) }
                    }
                    .overlay {
                        outline.strokeBorder(hollow.edge, lineWidth: 1)
                        outline.strokeBorder(occupied.edge, lineWidth: 1).mask(alignment: .bottom) { Rectangle().frame(height: level) }
                    }
            } else {
                // At rest, and at the end of every travel: the tile as it is always drawn, its fill breathing if it is held (S-59).
                face
                    .background { BreathShade(breathes: content.breathes, seconds: breathAt, phase: breath) }
                    .background(look.fill, in: outline)
                    .overlay(outline.strokeBorder(look.edge, lineWidth: 1))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.spoken)
    }
}

// MARK: Running times tick (S-57)

extension SlotTile {
    /// A held place's running time as read, and the words around it on the tile and in what is spoken.
    struct Running: Equatable {
        /// The claim's age as read, in seconds.
        let seconds: Int
        /// The place's pool is read now. Only then does the time tick; a read kept from before shows it stopped.
        let current: Bool
        /// The label's item and kind, before the time on the second line (S-47).
        let beneath: [String]
        /// What is spoken before the time: the slot and the label as written.
        let spokenBefore: [String]
        /// What follows the time, on the tile and spoken: "exclusive" where the holder holds exclusively.
        let after: [String]
        let language: String
        /// Who holds the place, as D-26 names a process: its ID and its start (S-132). Nil where the claim names no process, as a
        /// viewer's reading never does: such a holder is never said to be the same as another, by its label or anything else.
        var holder: Holder? = nil
    }
    /// A holder's process identity: its ID, and its start where the owner records one.
    struct Holder: Equatable {
        let process: Int32
        let start: String?
    }
    /// Whether two readings' running times are the same holder's (S-132, D-26): true only where both name the same process with the
    /// same start; false where they name different processes or starts; nil where either names no process or no start, since a
    /// reused process ID cannot then be told from the same process, and nothing else (a label, a place) may say two holders are one.
    static func sameHolder(_ old: Running, _ new: Running) -> Bool? {
        guard let one = old.holder, let other = new.holder else { return nil }
        guard one.process == other.process else { return false }
        guard let first = one.start, let second = other.start else { return nil }
        return first == second
    }
    /// What the window keeps of a tile's time between its readings (S-57, S-132): the value it stopped at, or the least it may show
    /// while it ticks on. Neither is set for a reading adopted as read.
    struct Clock: Equatable {
        /// The time stopped at, last known, until fresh evidence arrives.
        var stopped: Int? = nil
        /// The time the same holder's current reading counts on from, where it was read a little earlier than what was shown.
        var floor: Int? = nil
    }
    /// What the window keeps when a tile's reading changes, given what it `shown` just before (S-57, D-25, S-132):
    /// - The same holder kept from before (a stale source) freezes the time at what was shown, and it stays frozen while kept.
    ///   A holder nothing names freezes only where its age is the one already shown, as before S-132.
    /// - The same holder read now counts on from what was shown where its age is lower, so a slightly older refresh never runs
    ///   the time backwards; a higher age is adopted. Fresh evidence after a freeze resumes the count the same way.
    /// - A new holder, a holder nothing names, or no time at all starts fresh, as read.
    static func clock(from old: Running?, shown: Int, to new: Running?) -> Clock {
        guard let old, let new else { return Clock() }
        let same = sameHolder(old, new)
        guard same != false else { return Clock() }
        if !new.current {
            return same == true || new.seconds == old.seconds ? Clock(stopped: shown) : Clock()
        }
        return same == true && shown > new.seconds ? Clock(floor: shown) : Clock()
    }
    /// How long a reading is current: the freshness contract's stale age. A time stops before it.
    static let tickLimit = Double(FreshnessContract.staleAfterNanoseconds) / 1_000_000_000
    /// How much of its colour a section of tiles keeps, from its source's own receipt age (S-60): all of it while current,
    /// a straight ramp from the stale age (30 seconds, still whole) to the unavailable age (60, none), and none beyond. A
    /// pure function of the age and `FreshnessContract`'s two limits, which it never changes. The fade is an addition: the
    /// stale mark, word and age say the same at 30 seconds whatever this is, and a held tile keeps its fill, label and
    /// last-known mark at 0, so it never reads as free. A source with no age to count from keeps its colour. A section
    /// draws it as `.grayscale(1 - saturation)`: a capture's `ImageRenderer` draws `.grayscale` and ignores `.saturation`.
    static func saturation(ageSeconds: Int?) -> Double {
        guard let age = ageSeconds else { return 1 }
        let stale = tickLimit, unavailable = Double(FreshnessContract.unavailableAfterNanoseconds) / 1_000_000_000
        let seconds = Double(age)
        if seconds <= stale { return 1 }
        if seconds >= unavailable { return 0 }
        return (unavailable - seconds) / (unavailable - stale)
    }
    /// A section's saturation: a source read now is whole, whatever age it gives, so colour returns at once on recovery; only
    /// what is kept as last known fades, by its age.
    static func saturation(lastKnown: Bool, ageSeconds: Int?) -> Double { lastKnown ? saturation(ageSeconds: ageSeconds) : 1 }
    /// Whether a tile's time ticks: a confirmed holder with an age, in a pool read now.
    static func ticks(_ content: Content) -> Bool { content.running?.current == true }
    /// The running time `elapsed` seconds after its reading was received: the age as read plus the whole seconds since, while
    /// the reading is current. It stops at the last whole second before the stale age. A time that does not tick is as read.
    static func runningSeconds(_ running: Running, elapsed: Double, floor: Int? = nil) -> Int {
        let from = max(running.seconds, floor ?? running.seconds)
        guard running.current, elapsed > 0 else { return from }
        return from + Int(min(elapsed, tickLimit - 1).rounded(.down))
    }
    /// The seconds a tile shows `elapsed` seconds after its reading, with what the window kept (S-132).
    static func shownSeconds(_ running: Running, elapsed: Double, clock: Clock) -> Int {
        clock.stopped ?? (running.current ? runningSeconds(running, elapsed: elapsed, floor: clock.floor) : max(running.seconds, clock.floor ?? 0))
    }
    /// The tile `elapsed` seconds after its reading was received, or with its time stopped at `stoppedAt`. Its second line and
    /// what is spoken carry the time it then shows; one that has stopped is marked, and says "last known" when spoken. A tile
    /// with no running time is as it was. At 0 seconds a current tile is the tile as read.
    static func ticked(_ content: Content, elapsed: Double, stoppedAt: Int? = nil, floor: Int? = nil) -> Content {
        guard let running = content.running else { return content }
        let seconds: Int, stale: Bool
        if let stoppedAt {
            (seconds, stale) = (stoppedAt, true)
        } else if !running.current {
            (seconds, stale) = (running.seconds, true)
        } else {
            (seconds, stale) = (runningSeconds(running, elapsed: elapsed, floor: floor), !(elapsed < tickLimit))
        }
        let time = ResourceText.running(seconds, language: running.language)
        let mark = stale ? [PreviewStrings.text("source.state.lastKnown", language: running.language)] : []
        var tile = content
        tile.status = (running.beneath + [time] + running.after).joined(separator: " · ")
        tile.elapsed = ([time] + running.after).joined(separator: " · ")
        tile.spoken = (running.spokenBefore + [time] + running.after + mark).joined(separator: ", ")
        tile.stale = stale
        return tile
    }
    /// Whether a change of a tile's running time is the same reading: the same age, current or not as it was. The window then
    /// keeps counting from when it was received. The words around it may change; the count does not start again.
    static func continues(from old: Running?, to new: Running?) -> Bool {
        guard let old, let new else { return old == nil && new == nil }
        return old.seconds == new.seconds && old.current == new.current && old.holder == new.holder
    }
    /// What the window keeps when a tile's reading changes. The same holder's reading kept from before, which is what a stale
    /// source shows, stops the time at what it showed `elapsed` seconds after the current one was received, and it stays
    /// stopped while that reading is kept. Any other reading is adopted as read, even when its age is lower than the time
    /// shown, so nothing runs backwards through the difference.
    static func stoppedAt(from old: Running?, elapsed: Double, stopped: Int?, to new: Running?) -> Int? {
        guard let old else { return nil }
        return clock(from: old, shown: shownSeconds(old, elapsed: elapsed, clock: Clock(stopped: stopped)), to: new).stopped
    }
}

/// When a tile's time is redrawn (S-57): once a whole second after its reading was received, until the reading is no longer
/// current and once at the stale age, and only at the reading itself where the time does not tick. A timeline that is not driven draws its first entry.
struct TickSchedule: TimelineSchedule {
    let from: Date
    let ticks: Bool
    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        // Never a first entry after `start`, so the timeline always has one to draw at once; then whole seconds after `from`.
        var early: Date? = start < from ? start : nil
        var second = ticks ? max(0, start.timeIntervalSince(from).rounded(.down)) : 0
        var done = false
        return AnyIterator {
            if let date = early { early = nil; if !ticks { done = true }; return date }
            // The last entry is the stale age itself, where the time is marked as stopped.
            guard !done, second <= SlotTile.tickLimit else { return nil }
            let date = from.addingTimeInterval(second)
            if ticks { second += 1 } else { done = true }
            return date
        }
    }
}

// MARK: The closed track (S-35)

extension SlotTile {
    /// Whether two readings show a closed pool closing: a place of it filled that was not occupied before. A holder
    /// replaced in one place (a drain and a fill of it) is no closing, and neither is a pool that is not closed now.
    static func closes(_ pool: String, closed: Bool, changes: PoolMotion.Changes) -> Bool {
        closed && changes.filled.contains { $0.pool == pool && !changes.drained.contains($0) }
    }
    /// How far the gaps of a pool's row are closed: 0 for a pool that is open, 1 for one closed at rest, and while it
    /// closes the fill of its last place at that point, so the gaps close with it and are shut where it is full.
    static func closure(closed: Bool, closing: Bool, progress: Double) -> Double {
        guard closed else { return 0 }
        return closing ? fillFraction(progress) : 1
    }
    /// How wide a gap between two places is drawn: the spacing open, nothing closed, and narrowing between.
    static func gap(_ closure: Double) -> CGFloat { spacing * CGFloat(1 - min(1, max(0, closure))) }
    /// What joins a place to the next on its line, from and to, measured from the place's trailing edge. Nothing for a
    /// row that is open. While closing, only the gap is filled, from this side, so a place still filling stays hollow
    /// above its level. Closed, the joint reaches a corner's width into both places, under their rounded corners.
    static func joint(_ closure: Double) -> (from: CGFloat, to: CGFloat)? {
        guard closure > 0 else { return nil }
        guard closure < 1 else { return (-corner, spacing + corner) }
        return (0, spacing - gap(closure))
    }
}

/// The joint behind one place, filling the gap to the next place on its line when the pool is closed. It is there
/// whether the pool is closed or not, so that in the window the gap can close from open: there the joint's own
/// position is animated over a travel's length, and a capture names its point instead, as a tile does.
struct TrackJoint: View {
    let pool: String
    let closed: Bool
    /// The row's breath (S-59): a closed track's joints breathe with its places, so the track stays one colour.
    var breath: Double = 0
    @Environment(\.motionPoint) private var point
    @Environment(\.poolChanges) private var changes

    var body: some View {
        let closing = SlotTile.closes(pool, closed: closed, changes: changes)
        // Only a closing moves: a pool that opens, or closes with no place filled, is drawn as it now is.
        JointFace(closed: closed, closing: closing, given: point.progress, position: closed ? 1 : 0,
                  breathAt: SlotTile.breathTime(point), breath: breath)
            .animation(closing ? .linear(duration: SlotTile.travelSeconds) : nil, value: closed)
            .accessibilityHidden(true)
    }
}

/// One joint at one point of a closing, or at rest. `position` is what the window's animation moves.
struct JointFace: View, Animatable {
    let closed: Bool
    let closing: Bool
    /// The progress the environment names: a capture's point, and the end in the window.
    let given: Double
    var position: Double
    var breathAt: Double = 0
    var breath: Double = 0
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        if let joint = SlotTile.joint(SlotTile.closure(closed: closed, closing: closing, progress: min(given, position))) {
            // Set against the place's trailing edge and moved out by its far end: it spans from `from` to `to`.
            Rectangle().fill(ResourceRows.tile(.held).fill)
                .overlay { BreathShade(breathes: closed, seconds: breathAt, phase: breath, corner: 0) }
                .frame(width: joint.to - joint.from).offset(x: joint.to)
        }
    }
}

// MARK: Breathing (S-59)

extension SlotTile {
    /// One breath, in seconds: very slow, and the same for every tile, so a row breathes as one.
    static let breathPeriod: Double = 8
    /// How far a held fill dims at the bottom of a breath: to 92 % of its colour, and never brighter than itself.
    static let breathDepth: Double = 0.08
    /// The band the factor stays in.
    static let breathBand: ClosedRange<Double> = (1 - breathDepth)...1
    /// The brightness factor `seconds` into a breath: 1 at its start, the band's foot half a period in, and 1 again at
    /// each whole period. Smooth all the way, so there is no moment it jumps.
    static func breath(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 1 }
        let phase = seconds.truncatingRemainder(dividingBy: breathPeriod) / breathPeriod
        return 1 - breathDepth * (1 - cos(2 * Double.pi * phase)) / 2
    }
    /// A tile's factor `seconds` in: a held place's breath, and 1 for every other tile at every moment.
    static func breath(_ content: Content, at seconds: Double) -> Double { content.breathes ? breath(seconds) : 1 }
    /// Where a frame is in the breath: the seconds its point names, scaled by how far through the strip the frame is.
    /// A plain capture (progress 1) is at `elapsed`, a strip's frames run from 0 to it, and rest is the start.
    static func breathTime(_ point: MotionPoint) -> Double { max(0, point.elapsed) * min(1, max(0, point.progress)) }
}

/// The breath over a held fill (S-59): black at the opacity that leaves the fill at the breath's factor of its colour.
/// `phase` is what the window's one repeating animation moves, from 0 to 1 a period; `seconds` is where a capture's
/// point puts the breath. A whole period is no change, so the animation's end is its start. Still tiles draw nothing.
struct BreathShade: View, Animatable {
    let breathes: Bool
    let seconds: Double
    var phase: Double
    var corner: CGFloat = SlotTile.corner
    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }
    var body: some View {
        let factor = breathes ? SlotTile.breath(seconds + phase * SlotTile.breathPeriod) : 1
        if factor < 1 {
            RoundedRectangle(cornerRadius: corner).fill(Color.black.opacity(1 - factor)).accessibilityHidden(true)
        }
    }
}

// MARK: Ghosts (S-32)

extension SlotTile {
    /// One tile behind a pool's last place: a ticket waiting for the pool, the fold of the tickets past the
    /// most that are drawn, or the mark of a pool whose owner records no waiters. None of them is a place.
    struct Ghost: Equatable, Identifiable {
        enum Kind: Equatable { case ticket, more, unrecorded }
        let kind: Kind
        /// The ticket's own name, so a ghost is the same ghost while the tickets before it are served. The fold
        /// and the mark are keyed by their pool and a word of this app's own.
        let id: String
        let pool: String
        /// A ticket's label as its owner wrote it. Nil for the fold and the mark, which are only their words.
        let title: String?
        let symbol: String
        /// The second line: how long a ticket has waited, or the fold's count, or the mark's words.
        let status: String?
        /// The whole ghost in words, as it is spoken.
        let spoken: String
        /// What resting the pointer on the ghost shows, and its accessibility hint (S-63): its pool, and a ticket's whole
        /// name and its place in the owner's order.
        let help: String
    }
    /// The most tickets drawn behind one pool. Past it the rest are one tile whose count is exact.
    static let mostGhosts = 5
    /// The symbol each kind of ghost carries beside its words. Unrecorded waiters are unknown, so their mark
    /// carries the symbol every unknown carries.
    static func ghostSymbol(_ kind: Ghost.Kind) -> String {
        switch kind {
        case .ticket: "hourglass"
        case .more: "ellipsis"
        case .unrecorded: "questionmark.circle"
        }
    }
    /// A ticket whose owner calls it anything but waiting (unreadable, or its process gone) keeps its place in
    /// the line, neutral like the rest, and carries the unknown symbol in place of the hourglass.
    static let unsureTicketSymbol = "questionmark.circle"
}

/// A ghost drawn: the outline of a tile in the row's secondary colour, broken into dashes, and inside it only
/// the surface. Ordinary waiting is neutral, so no ghost takes a state's colour.
struct GhostTile: View {
    let ghost: SlotTile.Ghost
    static let dash: [CGFloat] = [3, 2]
    @Environment(\.dynamicTypeSize) private var size
    /// The ghost the arrow keys rest on, if any (S-70).
    @Environment(\.keyedGhost) private var keyed

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: SlotTile.corner)
        VStack(alignment: .leading, spacing: 1) {
            if let title = ghost.title {
                // A ticket's label is source text: shown as written, cut in the middle where it is too long.
                Text(verbatim: title).typeStyle(.identifier).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: 3) {
                Image(systemName: ghost.symbol).accessibilityHidden(true)
                // With no label above them, the fold's and the mark's words may take both lines before they are cut.
                if let status = ghost.status { Text(verbatim: status).lineLimit(ghost.title == nil ? 2 : 1).minimumScaleFactor(SlotTile.shrink) }
            }.typeStyle(.body)
        }
        .foregroundStyle(Palette.secondaryText.color)
        .padding(.horizontal, 6)
        .frame(minWidth: SlotTile.minimumWidth(size), idealWidth: SlotTile.minimumWidth(size), maxWidth: SlotTile.maximumWidth(size),
               minHeight: SlotTile.height(size), maxHeight: SlotTile.height(size), alignment: .leading)
        .background(Palette.surface.color, in: outline)
        .overlay(outline.strokeBorder(Palette.secondaryText.color, style: StrokeStyle(lineWidth: 1, dash: Self.dash)))
        // Reached by the arrow keys, a ghost is ringed as a selected place is, round its own shape (S-70).
        .overlay {
            if keyed == SlotSelection.key(pool: ghost.pool, place: ghost.id) {
                RoundedRectangle(cornerRadius: SlotTile.corner + SlotTile.ringGap).strokeBorder(Palette.text.color, lineWidth: SlotTile.ringWidth)
                    .padding(-SlotTile.ringGap).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ghost.spoken)
        .accessibilityAddTraits(keyed == SlotSelection.key(pool: ghost.pool, place: ghost.id) ? .isSelected : [])
        .modifier(RestingText(text: ghost.help))
    }
}

// MARK: Ticket travel (S-56)

extension SlotTile {
    /// How the ghosts of the reading before move to where the reading now puts them, for one pool.
    struct GhostMotion: Equatable {
        /// Where a ghost of the reading before goes.
        enum Goal: Equatable {
            /// An admitted ticket: into the place with this id, where it is gone on arrival.
            case place(String)
            /// A ticket still waiting: to the ghost at this index of the reading now, where it stays.
            case ghost(Int)
            /// A ticket now folded into "+N more": into the fold at this index, where it is gone on arrival.
            case folds(Int)
            /// A ticket that left with no admission, or a tile the reading now lacks: it fades where it stood.
            case fades
        }
        struct Mover: Equatable {
            /// What is drawn moving: the ticket's ghost, as the reading now gives it where it still waits.
            let ghost: Ghost
            /// Its index among the ghosts of the reading before.
            let from: Int
            let goal: Goal
        }
        let movers: [Mover]
        /// The movers in the order they are drawn: those that stay behind the pool first and those going to a place last, so a
        /// ticket on its way is never hidden behind one that still waits.
        var drawn: [Mover] {
            let going = movers.filter { if case .place = $0.goal { return true } else { return false } }
            return movers.filter { mover in !going.contains(mover) } + going
        }
        /// The ghosts of the reading now that the travel draws while it runs, in place of the row.
        var hidden: Set<String> {
            Set(movers.compactMap { mover -> String? in
                guard case .ghost = mover.goal else { return nil }
                return mover.ghost.id
            })
        }
    }

    /// How the ghosts behind one pool move between two readings, or nil where nothing moves. `places` are the pool's tiles
    /// now, `before` and `now` its ghosts in each reading, `admissions` the pool's own and `admitted` the ghost of each
    /// admitted ticket, keyed by its ticket. An admitted ticket leaves its own ghost, or the fold it was counted in, for its
    /// place; a ghost that stays goes to its place now, closing up behind those that left; a ticket the reading now folds
    /// goes into the fold; anything else the reading now lacks fades where it stood. A ticket travels only to a place the
    /// readings tie it to, never to a place that merely filled.
    static func ghostMotion(places: [Content], before: [Ghost], now: [Ghost], admitted: [String: Ghost],
                            admissions: [PoolMotion.Admission]) -> GhostMotion? {
        let fold = before.firstIndex { $0.kind == .more }, foldNow = now.firstIndex { $0.kind == .more }
        let index = Dictionary(now.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        var movers: [GhostMotion.Mover] = [], left = Set<String>()
        for admission in admissions {
            guard let ghost = admitted[admission.ticket], places.contains(where: { $0.id == admission.place && $0.pool == admission.pool }),
                  let from = before.firstIndex(where: { $0.kind == .ticket && $0.id == admission.ticket }) ?? fold else { continue }
            movers.append(.init(ghost: ghost, from: from, goal: .place(admission.place)))
            left.insert(admission.ticket)
        }
        for (from, ghost) in before.enumerated() where !left.contains(ghost.id) {
            if let to = index[ghost.id] {
                if to != from { movers.append(.init(ghost: now[to], from: from, goal: .ghost(to))) }
            } else if ghost.kind == .ticket, let foldNow {
                movers.append(.init(ghost: ghost, from: from, goal: .folds(foldNow)))
            } else {
                movers.append(.init(ghost: ghost, from: from, goal: .fades))
            }
        }
        return movers.isEmpty ? nil : GhostMotion(movers: movers)
    }

    /// Where a moving tile is at a point of the travel: between the frame it leaves and the frame it reaches, along the
    /// fill's own spring, so it arrives as its place fills. At 0 it is the frame it leaves and at 1 the one it reaches.
    static func travelFrame(from start: CGRect, to end: CGRect, progress: Double) -> CGRect {
        let level = CGFloat(fillFraction(progress))
        func between(_ one: CGFloat, _ other: CGFloat) -> CGFloat { one + (other - one) * level }
        return CGRect(x: between(start.minX, end.minX), y: between(start.minY, end.minY),
                      width: between(start.width, end.width), height: between(start.height, end.height))
    }
    /// How strongly a moving ghost is drawn at a point of the travel. One that arrives in a place or the fold gives way to
    /// it as the place's own words come in; one that fades is gone as a place fills; one that closes up stays whole.
    static func travelOpacity(_ goal: GhostMotion.Goal, _ progress: Double) -> Double {
        switch goal {
        case .place, .folds: 1 - labelOpacity(progress)
        case .ghost: 1
        case .fades: 1 - fillFraction(progress)
        }
    }
    /// The frame of the tile at an index of a pool's row: the one measured there, or, past the last one measured, the
    /// next along the same line, so a ghost the reading now has no tile for still has somewhere to leave from.
    static func cell(_ index: Int, in cells: [Int: CGRect]) -> CGRect? {
        if let frame = cells[index] { return frame }
        guard let last = cells.keys.filter({ $0 < index }).max(), let frame = cells[last] else { return nil }
        return frame.offsetBy(dx: CGFloat(index - last) * (frame.width + spacing), dy: 0)
    }
    /// Where a moving ghost is drawn at a point of the travel, from the frames of the row's tiles, or nil where the row has
    /// no frame to move it from or to. Ghosts stand after `places` tiles.
    static func travelFrame(_ mover: GhostMotion.Mover, places: [Content], cells: [Int: CGRect], progress: Double) -> CGRect? {
        guard let start = cell(places.count + mover.from, in: cells) else { return nil }
        let end: CGRect?
        switch mover.goal {
        case .place(let id): end = places.firstIndex { $0.id == id }.flatMap { cells[$0] }
        case .ghost(let to), .folds(let to): end = cell(places.count + to, in: cells)
        case .fades: end = start
        }
        return end.map { travelFrame(from: start, to: $0, progress: progress) }
    }
}

/// The tiles of one row, keyed by their index in it: places, then ghosts, then the room left on the last line.
struct RowCells: PreferenceKey {
    static let defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { first, _ in first })
    }
}

/// The ghosts of one row in their travel (S-56), drawn over the row from the frames of its tiles. `position` is what the
/// window's animation moves; at the end of the travel, and with no travel, it draws nothing, so the row is as it is
/// always drawn.
struct GhostTravel: View, Animatable {
    let motion: SlotTile.GhostMotion?
    let places: [SlotTile.Content]
    let cells: [Int: CGRect]
    let given: Double
    let target: Int
    var position: Double
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let progress = SlotTile.progress(given: given, position: position, target: target)
        // A tile's frame is measured at its top: a place with a strip beneath it (S-52) is a tile's height of it.
        let tall = SlotTile.height(size)
        let shown = cells.mapValues { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: tall) }
        if let motion, progress < 1 {
            ForEach(Array(motion.drawn.enumerated()), id: \.offset) { _, mover in
                if let frame = SlotTile.travelFrame(mover, places: places, cells: shown, progress: progress) {
                    GhostTile(ghost: mover.ghost).frame(width: frame.width, height: frame.height)
                        .opacity(SlotTile.travelOpacity(mover.goal, progress))
                        .position(x: frame.midX, y: frame.midY)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// A ghost of the reading now in its place in the row, or, while the travel draws it moving to there, nothing.
struct GhostStand: View, Animatable {
    let ghost: SlotTile.Ghost
    let moving: Bool
    let given: Double
    let target: Int
    var position: Double
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }
    var body: some View {
        let away = moving && SlotTile.progress(given: given, position: position, target: target) < 1
        GhostTile(ghost: ghost).opacity(away ? 0 : 1)
    }
}

// MARK: Resting on a tile (S-63)

extension SlotTile {
    /// Every catalog key the resting text reads, beside the pool names, ages, lane names and waste words the rows already show.
    /// None of them was added for it.
    static let helpKeys = ["devices.claim.held", "devices.claim.unconfirmed", "pools.claim.unlabelled", "pools.claim.exclusive",
                           "pools.tile.free", "pools.tile.unread", "queues.wait.unknown"]
    /// Between the parts of the resting text, as between the facts on a tile's second line.
    static let helpSeparator = " · "

    /// What resting the pointer on one place's tile shows: the holder's whole label as written, with the state it is held
    /// in, then the raw slot identifier, the pool, the running time and "exclusive" where they are known. A free place
    /// gives its slot and "free", or the waste's words where it is wasted (S-33); an unread one gives its slot, "not
    /// read" and `reason`, the source's reason. A free place its owner names no slot for has no identifier to give.
    static func help(_ place: Place, in pool: ResourceRowsContent.Pool, reason: String? = nil, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        let claim = pool.claims.first { $0.id == place.id }
        // Escaped before it is put in its sentence, so nothing in it can reach the sentence's own direction.
        let label = escaped(claim?.label.flatMap { $0.isEmpty ? nil : $0 } ?? text("pools.claim.unlabelled"))
        let time = claim?.ageSeconds.map { ResourceText.running($0, language: language) }
        let exclusive = claim?.exclusive == true ? text("pools.claim.exclusive") : nil
        let name = ResourceText.pool(pool.id, language: language)
        // A gate tied to its work is named beside its raw id (S-72).
        let slot = SlotName(place.id, in: pool, language: language)
        let named = slot.namesItsWork ? escaped(slot.readable) : nil
        let parts: [String?]
        switch place.state {
        case .held:
            parts = [ResourceText.named("devices.claim.held", label, language: language), named, place.id, name, time, exclusive]
        case .unconfirmed:
            parts = [ResourceText.named("devices.claim.unconfirmed", label, language: language), named, place.id, name, time, exclusive]
        case .free:
            let slot = (pool.slots ?? []).contains(place.id) ? place.id : nil
            // The waste's count, without the reasons, which need the tickets: the export has none, and the tile says them.
            let waste = place.wasted ? ResourceRows.waste(pool, waits: nil, language: language)?.words : nil
            parts = [slot, name, waste ?? text("pools.tile.free")]
        case .unread:
            parts = [place.id, name, text("pools.tile.unread"), reason]
        }
        return escaped(parts.compactMap { $0 }.joined(separator: helpSeparator))
    }
    /// The resting text of each of a pool's places, keyed by the place's id.
    static func helps(_ pool: ResourceRowsContent.Pool, reason: String? = nil, language: String = "en") -> [String: String] {
        Dictionary(ResourceRowsContent.places(pool).map { ($0.id, help($0, in: pool, reason: reason, language: language)) },
                   uniquingKeysWith: { first, _ in first })
    }
    /// Text kept on one line and shown as it is: each control character, line or paragraph separator and bidirectional
    /// embedding, override or isolate is written as its escape (`\n`, `\r`, `\t`, else `\u{1B}`), and nothing else changes.
    static func escaped(_ text: String) -> String {
        var shown = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n": shown += "\\n"
            case "\r": shown += "\\r"
            case "\t": shown += "\\t"
            default:
                if shownEscaped(scalar) { shown += "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}" }
                else { shown.unicodeScalars.append(scalar) }
            }
        }
        return shown
    }
    static func shownEscaped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: true
        default: (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value)
        }
    }
}

/// The resting text on a tile (S-63): its help, shown when the pointer rests on it, and the same text as its accessibility
/// hint. Both are verbatim text, never a localized key or markup.
/// The place VoiceOver is on, by its key, as a window holds it (S-131): closing a place's details puts VoiceOver back on that place, as
/// the keyboard's focus goes back to the places (S-126). Nil in a capture and in a window that does not hold one.
private struct PlaceFocusKey: EnvironmentKey { static let defaultValue: AccessibilityFocusState<String?>.Binding? = nil }
extension EnvironmentValues {
    var placeFocus: AccessibilityFocusState<String?>.Binding? {
        get { self[PlaceFocusKey.self] }
        set { self[PlaceFocusKey.self] = newValue }
    }
}
struct PlaceFocus: ViewModifier {
    let key: String
    @Environment(\.placeFocus) private var focus
    func body(content: Content) -> some View {
        if let focus { content.accessibilityFocused(focus, equals: key) } else { content }
    }
}

struct RestingText: ViewModifier {
    let text: String?
    /// What the modifier gives the tile: the text shown on resting and its accessibility hint, one text for both. Nil, or
    /// empty text, gives neither.
    var shown: (help: String, hint: String)? {
        guard let text, !text.isEmpty else { return nil }
        return (text, text)
    }
    func body(content: Content) -> some View {
        if let shown {
            content.help(Text(verbatim: shown.help)).accessibilityHint(Text(verbatim: shown.hint))
        } else {
            content
        }
    }
}

/// A pool's tiles, equal in width and filling their row, in as few lines as leave each tile its least
/// width: a pool of two is two wide tiles, and a pool too large for one line wraps before a tile is
/// narrower than a label can be read in. A capture has no lazy container to draw with, so the lines are
/// plain stacks: the arrangement with the most tiles to a line that fits is chosen from them, and a short
/// last line is padded so its tiles are as wide as every other. What waits for the pool follows its last
/// place, in the same lines and at the same width. A closed pool's places on a line are joined into one track.
struct SlotTileRows: View {
    let tiles: [SlotTile.Content]
    var ghosts: [SlotTile.Ghost] = []
    /// The pool is closed (S-35): its places are joined, and nothing behind them is.
    var closed = false
    /// Each place's resting text, keyed by its id (S-63). A ghost carries its own.
    var helps: [String: String] = [:]
    /// Each place's last 24 hours, keyed by its id, drawn beneath its tile (S-52). A ghost has none.
    var strips: [String: HistoryStrip] = [:]
    var language = "en"
    /// How the ghosts of the reading before move to where these are (S-56). Nil where nothing behind the pool moves.
    var motion: SlotTile.GhostMotion? = nil
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.motionPoint) private var point
    /// The row's one breath (S-59): moved from 0 to 1 a period by one repeating animation the window runs. A render runs no
    /// animation, and a whole period is no change, so a capture is drawn at its point whether this is 0 or 1.
    @State private var breath = 0.0
    /// The ghosts' travel the window's own animation is showing, kept because the change that started it is gone at the
    /// next read (S-56), and how many it has started, each one step of the animated position, as a tile keeps its own.
    @State private var driven: SlotTile.GhostMotion?
    @State private var runs = 0

    /// One tile of the row: a place, or a ghost behind the places.
    enum Entry: Identifiable {
        case place(SlotTile.Content), ghost(SlotTile.Ghost)
        /// Keyed by the slot or by the ticket: a tile is the same tile after another place is released or
        /// another ticket is served.
        var id: String {
            switch self {
            case .place(let content): "place " + content.id
            case .ghost(let ghost): "ghost " + ghost.id
            }
        }
    }
    static func entries(_ tiles: [SlotTile.Content], _ ghosts: [SlotTile.Ghost]) -> [Entry] { tiles.map(Entry.place) + ghosts.map(Entry.ghost) }
    /// Whether the entry at an index of a line is a place followed on that line by another place: only there is a gap a
    /// closed track fills. The last place on a line, a place before a ghost and a ghost are never joined.
    static func joined(_ line: [Entry], at index: Int) -> Bool {
        guard index + 1 < line.count, case .place = line[index], case .place = line[index + 1] else { return false }
        return true
    }

    var body: some View {
        let count = tiles.count + ghosts.count
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: max(1, min(count, SlotTile.mostPerLine)), through: 1, by: -1)), id: \.self) { perLine in
                lines(perLine)
            }
        }
        .onAppear {
            withAnimation(.linear(duration: SlotTile.breathPeriod).repeatForever(autoreverses: false)) { breath = 1 }
        }
        .onChange(of: motion) { old, new in
            // As a tile's travel: it starts when a new one appears, never when it goes or a reading is delivered again.
            guard let new, new != old else { return }
            driven = new
            withAnimation(.linear(duration: SlotTile.travelSeconds)) { runs += 1 }
        }
    }
    private func lines(_ perLine: Int) -> some View {
        let moving = driven ?? motion, hidden = moving?.hidden ?? []
        return VStack(alignment: .leading, spacing: SlotTile.spacing) {
            ForEach(Array(SlotTile.lines(Self.entries(tiles, ghosts), perLine: perLine).enumerated()), id: \.offset) { number, line in
                // Tops aligned: a ghost stands level with the tiles, not halfway down a tile's strip (S-52).
                HStack(alignment: .top, spacing: SlotTile.spacing) {
                    ForEach(Array(line.enumerated()), id: \.element.id) { index, entry in
                        // Each tile's frame, by its index in the row, for the ghosts' travel (S-56).
                        let cell = number * perLine + index
                        switch entry {
                        case .place(let content):
                            // Behind a place, the joint to the next one: drawn under both, it is covered by the tiles but for the gap.
                            VStack(spacing: HistoryStrip.gap) {
                                SlotTile(content: content, help: helps[content.id], language: language, breath: breath)
                                    .anchorPreference(key: RowCells.self, value: .bounds) { [cell: $0] }
                                    // Where the place stands, for the arrow keys (S-70).
                                    .anchorPreference(key: SlotCells.self, value: .bounds) {
                                        [SlotCells.Item(key: SlotSelection.key(pool: content.pool, place: content.id), pool: content.pool, anchor: $0)]
                                    }
                                    .background(alignment: .trailing) {
                                        if Self.joined(line, at: index) { TrackJoint(pool: content.pool, closed: closed, breath: breath) }
                                    }
                                if let strip = strips[content.id] { HistoryStripView(strip: strip, language: language) }
                            }
                        case .ghost(let ghost):
                            GhostStand(ghost: ghost, moving: hidden.contains(ghost.id), given: point.progress, target: runs, position: Double(runs))
                                .anchorPreference(key: RowCells.self, value: .bounds) { [cell: $0] }
                                // A pool's ghosts follow its last place for the arrow keys (S-70).
                                .anchorPreference(key: SlotCells.self, value: .bounds) {
                                    [SlotCells.Item(key: SlotSelection.key(pool: ghost.pool, place: ghost.id), pool: ghost.pool, anchor: $0, ghost: true)]
                                }
                        }
                    }
                    ForEach(Array(0..<(perLine - line.count)), id: \.self) { room in
                        Color.clear.frame(minWidth: SlotTile.minimumWidth(size), idealWidth: SlotTile.minimumWidth(size), maxWidth: SlotTile.maximumWidth(size), maxHeight: 0)
                            .anchorPreference(key: RowCells.self, value: .bounds) { [number * perLine + line.count + room: $0] }
                    }
                }
            }
        }
        .overlayPreferenceValue(RowCells.self) { anchors in
            GeometryReader { proxy in
                GhostTravel(motion: moving, places: tiles, cells: anchors.mapValues { proxy[$0] }, given: point.progress, target: runs,
                            position: Double(runs))
            }
        }
    }
}

// MARK: - The tile's menu (S-64)

/// A held or unconfirmed tile's context menu, as a model a test reads without a pointer. It copies the holder's process ID,
/// and on a gate place its runner's, as decimal digits and nothing else. A place no process holds (free, unread, a ghost)
/// has no menu, not an empty one.
///
/// Read-only is the whole design. Every entry copies or reveals; none stops, signals, releases, prunes or retries anything,
/// and none ever may. Whoever adds the next entry gives it one of `Kind`'s two kinds, which a test holds to copy and reveal.
enum TileMenu {
    /// What an entry does. Only these two kinds exist.
    enum Kind: String, CaseIterable { case copy, reveal }
    enum Action: String, CaseIterable {
        case copyProcessID, copyRunnerProcessID, revealWorktree
        var kind: Kind {
            switch self {
            case .copyProcessID, .copyRunnerProcessID: .copy
            case .revealWorktree: .reveal
            }
        }
        var titleKey: String { "tile.menu." + rawValue }
    }
    struct Entry: Equatable, Identifiable {
        let action: Action
        /// The entry's words, in the tile's language.
        let title: String
        /// The number to copy or the owner's path to reveal. A copy without a number is disabled.
        let value: String?
        var id: String { action.rawValue }
        var enabled: Bool { value != nil }
    }
    /// The entries for a place's claim. A gate place's claim also names its runner, which gets a second entry.
    static func entries(_ claim: ResourceRowsContent.Claim?, language: String, worktrees: WorktreeLocations, canReveal: Bool) -> [Entry] {
        #if !os(macOS)
        // Copy a process number and Reveal a worktree are this Mac's own commands (S-63). An iPad has neither the Studio's processes
        // nor its folders, so it offers neither, not even disabled (S-131).
        return []
        #else
        guard let claim else { return [] }
        let text = { PreviewStrings.text($0, language: language) }
        var entries = [Entry(action: .copyProcessID, title: text(Action.copyProcessID.titleKey), value: claim.processID.map { String($0) })]
        if let runner = claim.runnerPID {
            entries.append(Entry(action: .copyRunnerProcessID, title: text(Action.copyRunnerProcessID.titleKey), value: String(runner)))
        }
        if canReveal, let path = claim.workingDirectory, worktrees.approvedURL(for: path) != nil {
            entries.append(Entry(action: .revealWorktree, title: text(Action.revealWorktree.titleKey), value: path))
        }
        return entries
        #endif
    }
    enum Choice: Equatable { case disabled, completed, worktreeUnavailable }
    static let worktreeUnavailableKey = "tile.menu.worktreeUnavailable"

    @discardableResult static func choose(_ entry: Entry, on pasteboard: any TilePasteboard,
                                          revealer: any WorktreeRevealer, worktrees: WorktreeLocations = .local) -> Choice {
        guard let value = entry.value else { return .disabled }
        switch entry.action.kind {
        case .copy:
            pasteboard.write(value)
        case .reveal:
            // Recheck the original path when chosen: a directory or symbolic link can change while the menu is open.
            guard let folder = worktrees.approvedURL(for: value),
                  (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return .worktreeUnavailable }
            revealer.reveal(folder)
        }
        return .completed
    }
}

/// Only the Studio's project and worktree collections. The report supplies candidates, never roots.
struct WorktreeLocations {
    let roots: [URL]
    #if os(macOS)
    static let local = WorktreeLocations(roots: [
        "Projects", "Documents/ChatGPT", "BuildDrive/codex-worktrees", "BuildDrive/claude-worktrees"
    ].map { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0, isDirectory: true) })
    #else
    /// An iPad holds no Studio worktree (S-89): no path a reading names is ever one it can show.
    static let local = WorktreeLocations(roots: [])
    #endif

    func approvedURL(for path: String) -> URL? {
        let parts = path.split(separator: "/")
        guard path.hasPrefix("/"), !parts.contains(".."), !path.utf8.contains(0), path.utf8.count < Int(PATH_MAX),
              let resolved = Self.resolve("/" + parts.filter { $0 != "." }.joined(separator: "/"), allowMissing: true),
              roots.contains(where: { root in
                  guard let approved = Self.resolve(root.path, allowMissing: false) else { return false }
                  return resolved.utf8.starts(with: (approved + "/").utf8)
              }) else { return nil }
        return URL(fileURLWithPath: resolved, isDirectory: true)
    }

    private static func resolve(_ path: String, allowMissing: Bool) -> String? {
        var candidate = path
        var suffix: [String] = []
        while true {
            if let canonical = realpath(candidate, nil) {
                defer { free(canonical) }
                guard let prefix = String(validatingCString: canonical) else { return nil }
                return suffix.isEmpty ? prefix : ([prefix == "/" ? "" : prefix] + suffix.reversed()).joined(separator: "/")
            }
            // A missing leaf can be shown so a click can explain its absence. An unresolved link, even a dangling one,
            // has its own filesystem entry and must fail here instead of falling back to its parent.
            guard allowMissing, errno == ENOENT, candidate != "/" else { return nil }
            var info = stat()
            guard lstat(candidate, &info) == -1, errno == ENOENT,
                  let separator = candidate.lastIndex(of: "/") else { return nil }
            suffix.append(String(candidate[candidate.index(after: separator)...]))
            candidate = separator == candidate.startIndex ? "/" : String(candidate[..<separator])
        }
    }
}

protocol WorktreeRevealer { func reveal(_ folder: URL) }
/// The Finder on the Mac. An iPad has no Finder and no local worktree to show (S-89), so there it shows nothing.
struct FinderWorktreeRevealer: WorktreeRevealer {
    func reveal(_ folder: URL) {
        #if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
        #endif
    }
}

/// Where a copy goes. The app's is the general pasteboard; a test injects its own, since other sessions share this Mac's.
protocol TilePasteboard { func write(_ text: String) }
struct GeneralTilePasteboard: TilePasteboard {
    func write(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// The menu and the same entries as accessibility actions, so the keyboard reaches them. No entries, no menu.
struct TileMenuModifier: ViewModifier {
    let entries: [TileMenu.Entry]
    let language: String
    var pasteboard: any TilePasteboard = GeneralTilePasteboard()
    var revealer: any WorktreeRevealer = FinderWorktreeRevealer()
    @State private var worktreeUnavailable = false

    func body(content: Content) -> some View {
        if entries.isEmpty {
            content
        } else {
            content
                .contextMenu {
                    ForEach(entries) { entry in
                        Button(entry.title) { choose(entry) }.disabled(!entry.enabled)
                    }
                }
                .accessibilityActions {
                    ForEach(entries.filter(\.enabled)) { entry in
                        Button(entry.title) { choose(entry) }
                    }
                }
                .alert(PreviewStrings.text(TileMenu.worktreeUnavailableKey, language: language), isPresented: $worktreeUnavailable) {
                    Button("OK", role: .cancel) {}
                }
        }
    }

    private func choose(_ entry: TileMenu.Entry) {
        if TileMenu.choose(entry, on: pasteboard, revealer: revealer) == .worktreeUnavailable {
            worktreeUnavailable = true
        }
    }
}

extension SlotTile.Ghost {
    /// A ghost stands for a waiting ticket, which holds no place: it has no menu (S-64).
    var menu: [TileMenu.Entry] { [] }
}

// MARK: - The board's row of places (S-117)

/// What a place's large tile on the board says and how the row is laid out (S-117). A pure function of the tile's content
/// and the width it is given, so a test reads exactly what the view draws.
enum PlaceRow {
    /// Which of a board tile's words a layer draws (S-132): its number, everything else, or both. The others keep their room.
    enum Parts {
        case all, number, rest
        var number: Bool { self != .rest }
        var rest: Bool { self != .number }
    }
    /// The mark at the top right of a tile: filled for a place occupied by a confirmed holder, hollow for a free one, and a
    /// symbol for a holder nothing confirms, a waste place and an unread one, so no state is told by colour alone.
    enum Mark: Equatable { case filled, hollow, symbol(String) }
    struct Face: Equatable {
        let mark: Mark
        /// The project, in the names' tier. Nil for a place nothing holds.
        let heading: String?
        /// The work item and kind under it, a little quieter.
        let activity: String?
        /// The last line: a held place's running time, or the state's word.
        let foot: String?
        /// Beside the last line: the last-known mark of a time that has stopped (S-57).
        let footSymbol: String?
    }
    static func face(_ content: SlotTile.Content) -> Face {
        switch content.state {
        case .held:
            Face(mark: .filled, heading: content.title, activity: content.activity, foot: content.elapsed,
                 footSymbol: content.stale ? ResourceRows.lastKnownSymbol : nil)
        case .unconfirmed:
            Face(mark: .symbol(content.symbol ?? SlotTile.symbol(.unconfirmed) ?? ResourceRows.unknownSymbol), heading: content.title,
                 activity: content.activity, foot: content.status, footSymbol: nil)
        case .free:
            Face(mark: content.wasted ? .symbol(content.symbol ?? ResourceRows.wasteSymbol) : .hollow, heading: nil, activity: nil,
                 foot: content.status, footSymbol: nil)
        case .unread:
            Face(mark: .symbol(content.symbol ?? ResourceRows.unknownSymbol), heading: nil, activity: nil, foot: content.status, footSymbol: nil)
        }
    }
    /// A place's number in its pool's slot order: "01" for the first. It is the place's position and never its id, which
    /// stays the key.
    static func number(_ position: Int) -> String { String(format: "%02d", locale: Locale(identifier: "en_US_POSIX"), position) }

    /// The board's reference proportions at the default text size (STUDIO-BOARD.md § Window): 9-point gaps, 11-point corners,
    /// 12 × 11 padding, a 17-point state mark, 6 points above the running time and the activity at 82 % of its colour.
    static let gap: CGFloat = 9
    static let corner: CGFloat = 11
    static let padding = EdgeInsets(top: 11, leading: 12, bottom: 11, trailing: 12)
    static let markWidth: CGFloat = 17
    static let footGap: CGFloat = 6
    static let activityOpacity = 0.82
    /// A tile is never narrower than this, so six fit across the 980 points a 1024-point window leaves, and never wider than
    /// the most, so a lone place does not become a billboard. Its height holds its four lines.
    static let leastWidth: CGFloat = 148
    static let mostWidth: CGFloat = 320
    static let tileHeight: CGFloat = 115
    static func least(_ size: DynamicTypeSize) -> CGFloat { TypeScale.scaled(leastWidth, size) }
    static func most(_ size: DynamicTypeSize) -> CGFloat { TypeScale.scaled(mostWidth, size) }
    static func height(_ size: DynamicTypeSize) -> CGFloat { TypeScale.scaled(tileHeight, size) }
    /// How a place is drawn on the row: as everywhere (`ResourceRows.tile`), except that a free place that wastes nothing is
    /// filled and edged in the board's own free roles, as the study draws it, where a small tile is hollow.
    static func tile(_ state: ResourceRowsContent.Place.State, wasted: Bool = false) -> (fill: Color, edge: Color) {
        state == .free && !wasted ? (Palette.freeFill.color, Palette.freeEdge.color) : ResourceRows.tile(state, wasted: wasted)
    }
    /// How many places stand on one line of a row `width` wide: as many as fit at their least width, never more than there
    /// are, never fewer than one. More places wrap onto the next line in order. No count of six is assumed.
    static func perLine(_ count: Int, width: CGFloat, size: DynamicTypeSize = .large) -> Int {
        guard count > 0 else { return 0 }
        let fit = Int(((width + gap) / (least(size) + gap)).rounded(.down))
        return max(1, min(count, fit, SlotTile.mostPerLine))
    }
    /// A tile's width on a line of `perLine` in a row `width` wide: the line's share, up to the most.
    static func tileWidth(perLine: Int, width: CGFloat, size: DynamicTypeSize = .large) -> CGFloat {
        let count = CGFloat(max(1, perLine))
        return min(most(size), max(0, (width - gap * (count - 1)) / count))
    }
    /// The lines a row of `count` places takes `width` wide.
    static func lines(_ count: Int, width: CGFloat, size: DynamicTypeSize = .large) -> Int {
        let each = perLine(count, width: width, size: size)
        return each == 0 ? 0 : (count + each - 1) / each
    }
    /// The height of the row's tiles, their lines and the gaps between them.
    static func rowHeight(_ count: Int, width: CGFloat, size: DynamicTypeSize = .large) -> CGFloat {
        let lines = lines(count, width: width, size: size)
        return lines == 0 ? 0 : CGFloat(lines) * height(size) + CGFloat(lines - 1) * gap
    }
}

/// The numbered pool's places as the board's row (S-117): numbered tiles in the owner's slot order, as many to a line as fit,
/// the rest wrapping in order. A capture has no lazy container, so the arrangements are plain stacks and the one with the most
/// tiles to a line that fits is chosen. A short last line is padded so its tiles are as wide as the others. Nothing waits
/// beside the last place: the waiting is said under the row.
struct PlaceRowView: View {
    let tiles: [SlotTile.Content]
    /// Each place's resting text, keyed by its id (S-63).
    var helps: [String: String] = [:]
    /// Each place's last 24 hours, keyed by its id, drawn beneath its tile (S-52).
    var strips: [String: HistoryStrip] = [:]
    var language = "en"
    @Environment(\.dynamicTypeSize) private var size
    /// The row's one breath (S-59), as a pool's row of small tiles has it.
    @State private var breath = 0.0

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: max(1, min(tiles.count, SlotTile.mostPerLine)), through: 1, by: -1)), id: \.self) { perLine in
                lines(perLine)
            }
        }
        .onAppear {
            withAnimation(.linear(duration: SlotTile.breathPeriod).repeatForever(autoreverses: false)) { breath = 1 }
        }
    }
    private func lines(_ perLine: Int) -> some View {
        VStack(alignment: .leading, spacing: PlaceRow.gap) {
            ForEach(Array(SlotTile.lines(Array(tiles.enumerated()), perLine: perLine).enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: PlaceRow.gap) {
                    ForEach(line, id: \.element.id) { position, content in
                        VStack(spacing: HistoryStrip.gap) {
                            SlotTile(content: content, help: helps[content.id], language: language, breath: breath, number: position + 1)
                                // Where the place stands, for the arrow keys (S-70).
                                .anchorPreference(key: SlotCells.self, value: .bounds) {
                                    [SlotCells.Item(key: SlotSelection.key(pool: content.pool, place: content.id), pool: content.pool, anchor: $0)]
                                }
                                // And for a ticket admitted to it (S-132).
                                .anchorPreference(key: BoardCells.self, value: .bounds) { [BoardCells.place(content.id): $0] }
                            if let strip = strips[content.id] { HistoryStripView(strip: strip, language: language) }
                        }
                    }
                    ForEach(Array(0..<(perLine - line.count)), id: \.self) { _ in
                        Color.clear.frame(minWidth: PlaceRow.least(size), idealWidth: PlaceRow.least(size), maxWidth: PlaceRow.most(size), maxHeight: 0)
                    }
                }
            }
        }
    }
}

// MARK: - A ticket's journey on the board (S-132)

/// Where the board's places and its waiting line's entries stand, keyed `place <id>`, `ticket <id>` and `fold`, so an admitted
/// ticket can be drawn from its entry to its place in one coordinate space.
struct BoardCells: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { first, _ in first })
    }
    static func place(_ id: String) -> String { "place " + id }
    static func ticket(_ id: String) -> String { "ticket " + id }
    static let fold = "fold"
}

/// The admissions the board draws between two readings (S-132, STUDIO-BOARD.md § Review): each ticket the readings tie to a place
/// of the numbered pool (D-26: its process and its start, `PoolMotion.admissions`) leaves its entry on the waiting line as the reading
/// before drew it and travels to that place as it fills. Nothing else moves: the other entries keep their places until the travel
/// ends, when the line is the reading now's. A pure function of the change, so a capture and the window draw the same frames.
///
/// There is no journey without both readings' waits read now (`waitedBefore`) and at least one admission to a place this pool
/// draws now. A fill no ticket is tied to fills without one; a ticket that left without an admission is simply gone at the end.
struct BoardJourney: Equatable {
    struct Traveller: Equatable {
        /// The ticket's entry as the line before drew it.
        let entry: WaitingLine.Entry
        /// The place it was admitted to, by id.
        let place: String
    }
    /// The line as the reading before drew it: every ticket that waited then, in the owner's order.
    let before: WaitingLine
    let travellers: [Traveller]
    /// The entries the line before leaves empty while they travel.
    var hidden: Set<String> { Set(travellers.map(\.entry.id)) }

    static func make(_ changes: PoolMotion.Changes, pool: ResourceRowsContent.Pool?, language: String = "en") -> BoardJourney? {
        guard let pool, let waited = changes.waitedBefore else { return nil }
        let places = Set(ResourceRowsContent.places(pool).map(\.id))
        let entries = waited.map { WaitingLine.entry($0, numbered: pool.id, language: language) }
        let travellers = changes.admissions.compactMap { admission -> Traveller? in
            guard admission.pool == pool.id, places.contains(admission.place),
                  let entry = entries.first(where: { $0.id == admission.ticket }) else { return nil }
            return Traveller(entry: entry, place: admission.place)
        }
        guard !travellers.isEmpty else { return nil }
        let heading = ResourceText.count(WaitingLine.countKey, entries.count, language: language)
        return BoardJourney(before: WaitingLine(state: .waiting, heading: heading, entries: entries), travellers: travellers)
    }
    /// The line drawn at a point of the journey: the line before, its travellers' room left empty, until the end, then the line now.
    func line(_ now: WaitingLine, progress: Double) -> (line: WaitingLine, hidden: Set<String>) {
        progress < 1 ? (before, hidden) : (now, [])
    }
    /// Where a traveller is drawn at a point of its journey: its words' leading edge from where its entry stood (or the fold it was
    /// counted in) to the place's padding, and its middle from the entry's to the place's, along the fill's spring so it arrives as
    /// the place fills. Nil where either end has no frame.
    static func origin(from start: CGRect, to place: CGRect, progress: Double) -> CGPoint {
        let level = CGFloat(SlotTile.fillFraction(progress))
        let end = CGPoint(x: place.minX + PlaceRow.padding.leading, y: place.midY)
        let begin = CGPoint(x: start.minX, y: start.midY)
        return CGPoint(x: begin.x + (end.x - begin.x) * level, y: begin.y + (end.y - begin.y) * level)
    }
    /// How strongly a traveller is drawn: whole until the place's own words come in, then giving way to them (D-27's crossfade).
    static func opacity(_ progress: Double) -> Double { SlotTile.travelOpacity(.place(""), progress) }
}

/// The waiting line at a point of the board's journey (S-132): the line before with its travellers' room empty while they travel,
/// and the line now at the end and with no journey. `position` is what the window's animation moves.
struct BoardWaitingLine: View, Animatable {
    let now: WaitingLine
    let journey: BoardJourney?
    let given: Double
    let target: Int
    var position: Double
    var language = "en"
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }
    var body: some View {
        let progress = SlotTile.progress(given: given, position: position, target: target)
        let drawn: (line: WaitingLine, hidden: Set<String>) = journey?.line(now, progress: progress) ?? (now, [])
        WaitingLineView(line: drawn.line, language: language, hidden: drawn.hidden)
    }
}

/// The admitted tickets on their way, drawn over the board from the frames of its entries and places (S-132). At the end of the
/// journey, and with none, it draws nothing, so the board is as it is always drawn.
struct BoardTravel: View, Animatable {
    let journey: BoardJourney?
    let cells: [String: CGRect]
    let given: Double
    let target: Int
    var position: Double
    var language = "en"
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }
    var body: some View {
        let progress = SlotTile.progress(given: given, position: position, target: target)
        if let journey, progress < 1 {
            ZStack(alignment: .topLeading) {
                ForEach(journey.travellers, id: \.entry.id) { traveller in
                    if let start = cells[BoardCells.ticket(traveller.entry.id)] ?? cells[BoardCells.fold],
                       let place = cells[BoardCells.place(traveller.place)] {
                        let at = BoardJourney.origin(from: start, to: place, progress: progress)
                        // Its leading edge at `at.x` and its middle at `at.y`.
                        // A frame of no size holds the words by their leading edge and their middle, and stands at `at`.
                        WaitingEntryWords(entry: traveller.entry, language: language).fixedSize()
                            .frame(width: 0, height: 0, alignment: .leading)
                            .offset(x: at.x, y: at.y)
                            .opacity(BoardJourney.opacity(progress))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityHidden(true)
        }
    }
}
