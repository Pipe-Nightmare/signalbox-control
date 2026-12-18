#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

// The window and a capture draw one card but no longer share one frame (S-31). The card lays out in
// the space it is given, told by a `CardLayout`; whoever shows it supplies the frame. A capture's is
// `CaptureSize`: 1100×760 unless `--capture-size` names another. The window's is whatever the person sizes it to (S-68):
// from `WindowLayout.minimum` up, with no maximum, opening first at `WindowLayout.first`.

/// The size of one capture, in whole points: what `--capture-size <width>x<height>` names.
struct CaptureSize: Equatable {
    let width: Int
    let height: Int
    /// What a capture is drawn at when no size is named.
    static let standard = CaptureSize(width: 1100, height: 760)
    /// The points either side may be. A capture is one still, drawn whole: it has no use for a side of nothing.
    static let sides = 1...8000
    /// The launcher's answer to anything else. It is a diagnostic for the person at the terminal, not interface wording.
    static var usage: String {
        "--capture-size takes <width>x<height> in whole points, each from \(sides.lowerBound) to \(sides.upperBound)"
    }
    init(width: Int, height: Int) { self.width = width; self.height = height }
    /// Two whole numbers with one lowercase x between them and nothing else: no sign, no space, no fraction.
    init?(_ word: String) {
        let parts = word.split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let width = Self.side(parts[0]), let height = Self.side(parts[1]) else { return nil }
        self.init(width: width, height: height)
    }
    private static func side(_ digits: Substring) -> Int? {
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let points = Int(digits), sides.contains(points) else { return nil }
        return points
    }
    var size: CGSize { CGSize(width: width, height: height) }
}

/// How the card lays out in the space it is offered: in two columns or in one, and whether it can scroll.
struct CardLayout: Equatable {
    /// Wide sets the host and its devices beside the panel. Compact is one column: the pools, then the devices under them.
    enum SizeClass: Equatable { case wide, compact }
    /// A width under this is compact. At 1000 points the pools column is 531 wide; under it both columns are squeezed.
    static let compactBelow: CGFloat = 1000
    static func sizeClass(width: CGFloat) -> SizeClass { width < compactBelow ? .compact : .wide }
    /// The card's own margin, the header's with it (D-52's 22-point side margins), and the gap between its two columns.
    static let margin: CGFloat = 22
    static let gap: CGFloat = 24

    /// The space the card is offered.
    let size: CGSize
    /// A window scrolls its lists; a render has no scroll view, so it draws what fits and says what it left out.
    var scrolling: Bool
    var sizeClass: SizeClass { Self.sizeClass(width: size.width) }
    /// Whether the board under a window's header scrolls as one (S-134, B-43): the one screen of a window that reads pools, at
    /// every width. Its sections then draw every row and none scrolls in place. A render never scrolls; a window's other views
    /// (the queue, the inspector and the panels) keep scrolling their own lists in place, as they always have.
    func scrollsBoard(_ content: CardContent) -> Bool {
        scrolling && content.destination == .overview && content.resources != nil
    }

    init(size: CGSize = CaptureSize.standard.size, scrolling: Bool = false) {
        self.size = size; self.scrolling = scrolling
    }
    /// The host column of the wide layout: the share of the card's width it has in the default capture, where it is 440.
    var hostColumn: CGFloat {
        let columns = max(0, size.width - 2 * Self.margin - Self.gap)
        let standard = CaptureSize.standard.size.width - 2 * Self.margin - Self.gap
        return (columns * 440 / standard).rounded()
    }
    /// The room a wide render has for device rows beneath a host card of `hostLines` further lines. It is what
    /// was measured on the default capture, and every point of height beyond that capture's is room for more rows.
    func deviceRoom(hostLines: Int) -> CGFloat {
        PhysicalDeviceRows.renderHeight(hostLines: hostLines) + size.height - CaptureSize.standard.size.height
    }
    /// The rooms a compact render tries for its device rows, most rows first: each is the first, counting down
    /// from the card's own height, at which a row fewer is shown. The last shows one device and how many it left out.
    static func deviceRooms(_ devices: PhysicalDeviceContent, within height: CGFloat, language: String = "en") -> [CGFloat] {
        var rooms: [CGFloat] = [], shown = -1
        for room in stride(from: max(0, height.rounded()), through: 0, by: -1) {
            let count = PhysicalDeviceRows.fitted(devices, height: room, language: language)
            if count != shown { rooms.append(room); shown = count }
        }
        return rooms
    }
}

enum WindowLayout {
    /// The window's size the first time it opens: the default capture's. After that the system restores the frame it had.
    static let first = CaptureSize.standard
    /// The smallest the window can be made (S-68): the least at which the numbered pool's headline and its first line of
    /// tiles are wholly in the window, under the host's lines, with nothing cut at the side. Compact, so the pools have the
    /// whole width.
    static let minimum = CaptureSize(width: 640, height: 600)
    /// The window has no greatest size: a wider window gives its tiles room up to `SlotTile.maximumWidth`, and the rest is bare.
    static let maximum: CaptureSize? = nil
    /// The card's layout in a window of this size: it scrolls what does not fit its height, and never sideways.
    static func card(_ size: CGSize) -> CardLayout { CardLayout(size: size, scrolling: true) }
    /// The compact meter's size (S-69): what the window shrinks to, the least it may then be made, and a compact capture's.
    static let meter = CaptureSize(width: 480, height: 420)
}
// MARK: - The board scrolls under its header (S-134, B-43)
/// Where a window's board scrolls to without the trackpad: its top or its foot, where the merge queues are at every width (S-120).
enum BoardScroll: Hashable {
    case top, foot
    /// Where the edge comes to rest in the window: the top at the top, the foot's last row at the bottom.
    var anchor: UnitPoint { self == .top ? .top : .bottom }
    /// Home and End: the board's top and its last merge queue. Any other key is not the board's.
    static func edge(after key: KeyEquivalent) -> BoardScroll? {
        switch key {
        case .home: .top
        case .end: .foot
        default: nil
        }
    }
    static let keys: Set<KeyEquivalent> = [.home, .end]
    /// A view shortcut's region brought into view (S-71): Command-1's places at the top, Command-2's merge queues at the foot. The
    /// sidebar stands beside the board and scrolls with it, so Command-3 moves nothing.
    static func edge(focusing region: ViewShortcut.Region?) -> BoardScroll? {
        switch region {
        case .pools: .top
        case .queue: .foot
        case .sidebar, nil: nil
        }
    }
}
/// A window's board under its fixed header (S-134, B-43): one vertical scroll through the last merge queue, by trackpad or wheel,
/// Home and End, and a view shortcut. It bounces only where the board is taller than the window, so a board that fits sits still.
struct BoardScrollView<Content: View>: View {
    /// The window's focused region, which a view shortcut moves (S-71).
    var focus: ViewShortcut.Region?
    @ViewBuilder let content: Content
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id(BoardScroll.top)
                    content
                    Color.clear.frame(height: 0).id(BoardScroll.foot)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: focus) { _, region in
                if let edge = BoardScroll.edge(focusing: region) { proxy.scrollTo(edge, anchor: edge.anchor) }
            }
            .onKeyPress(keys: BoardScroll.keys) { press in
                guard let edge = BoardScroll.edge(after: press.key) else { return .ignored }
                proxy.scrollTo(edge, anchor: edge.anchor)
                return .handled
            }
        }
    }
}
// MARK: - Command-1 to Command-3 (S-71, D-10)
/// The three view shortcuts, as D-10 rules them. In a compact window, where the pools, the queue and the inspector are shown
/// one at a time, each key brings up its view. In a wide window, where all three are on the one screen, the same key moves
/// keyboard focus to that region. Each is a command in the View menu, with its title, so it can be found and VoiceOver can
/// reach it. What a key does is a pure function of the key and the layout, never of the view that is current.
enum ViewShortcut: Int, CaseIterable, Identifiable {
    case pools = 1, queue, inspector
    /// A part of the wide window that a shortcut moves keyboard focus to.
    enum Region: Hashable { case pools, queue, sidebar }
    /// What a key does in a layout: bring up a view, or move focus to a region of the one screen.
    enum Target: Equatable {
        case view(Destination)
        case focus(Region)
    }
    var id: Int { rawValue }
    /// The key, held with Command: 1, 2 or 3.
    var key: KeyEquivalent { KeyEquivalent(Character(String(rawValue))) }
    static let modifiers: EventModifiers = .command
    /// The menu item's title.
    var titleKey: String {
        switch self {
        case .pools: "view.shortcut.pools"
        case .queue: "view.shortcut.queue"
        case .inspector: "view.shortcut.inspector"
        }
    }
    func title(language: String = "en") -> String { PreviewStrings.text(titleKey, language: language) }
    /// The view a compact window shows for this key.
    var destination: Destination {
        switch self {
        case .pools: .overview
        case .queue: .queues
        case .inspector: .inspector
        }
    }
    /// The region a wide window focuses for this key.
    var region: Region {
        switch self {
        case .pools: .pools
        case .queue: .queue
        case .inspector: .sidebar
        }
    }
    /// What this key does in a layout.
    func target(in layout: CardLayout) -> Target {
        layout.sizeClass == .compact ? .view(destination) : .focus(region)
    }
    /// The selection after this key. Command-3 with nothing selected selects the first numbered place, so the sidebar has
    /// something to show; every other key, and Command-3 with a selection, leaves the selection as it is.
    func selection(after current: SlotSelection?, in resources: ResourceRowsContent?) -> SlotSelection? {
        guard self == .inspector, current == nil else { return current }
        return Self.firstNumbered(in: resources)
    }
    /// The first place of the numbered pool, selected, or nil where the reading has no numbered pool or it lists no place.
    static func firstNumbered(in resources: ResourceRowsContent?) -> SlotSelection? {
        guard let pool = resources?.headlinePool, let place = ResourceRowsContent.places(pool).first else { return nil }
        return SlotSelection.select(SlotSelection.key(pool: pool.id, place: place.id), in: resources)
    }
}
/// The View menu's three commands. Each is enabled where the window in front can act on it, and does nothing elsewhere.
struct ViewShortcutCommands: Commands {
    @FocusedValue(\.viewShortcut) private var choose: ((ViewShortcut) -> Void)?
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            ForEach(ViewShortcut.allCases) { shortcut in
                Button(shortcut.title()) { choose?(shortcut) }
                    .keyboardShortcut(shortcut.key, modifiers: ViewShortcut.modifiers)
                    .disabled(choose == nil)
            }
        }
    }
}
private struct ViewShortcutKey: FocusedValueKey { typealias Value = (ViewShortcut) -> Void }
private struct FocusRegionKey: EnvironmentKey { static let defaultValue: FocusState<ViewShortcut.Region?>.Binding? = nil }
extension FocusedValues {
    /// What the window in front does with a view shortcut.
    var viewShortcut: ((ViewShortcut) -> Void)? {
        get { self[ViewShortcutKey.self] }
        set { self[ViewShortcutKey.self] = newValue }
    }
}
extension EnvironmentValues {
    /// The window's focus, which a wide card's regions take part in. Nil in a capture, where nothing has focus.
    var focusRegion: FocusState<ViewShortcut.Region?>.Binding? {
        get { self[FocusRegionKey.self] }
        set { self[FocusRegionKey.self] = newValue }
    }
}
extension View {
    /// Makes this view a region a view shortcut can focus, in a window. In a capture it changes nothing.
    func focusRegion(_ region: ViewShortcut.Region) -> some View { modifier(FocusRegionModifier(region: region)) }
}
private struct FocusRegionModifier: ViewModifier {
    let region: ViewShortcut.Region
    @Environment(\.focusRegion) private var focus
    func body(content: Content) -> some View {
        if let focus { content.focusable().focused(focus, equals: region) } else { content }
    }
}
// MARK: - A compact window above the others (S-69)
/// The window, as the compact mode moves it: its frame and its level. AppKit's in the app; a test gives a recording one, so no
/// test opens a window.
protocol WindowSeam: AnyObject {
    /// The window's frame on the screen.
    var frame: CGRect { get }
    func setFrame(_ frame: CGRect)
    /// The window frame that holds content of this size, with its top left corner where the window's is now.
    func frame(holding content: CGSize) -> CGRect
    /// The one place the window's level is set: above other apps' windows, or back among them.
    func setRaised(_ raised: Bool)
}
/// The window's compact mode (S-69): a small meter of the headline and the tile rows, kept above other apps' windows until it
/// is switched off. It is never on at launch, nothing restores it, and no launcher or capture option turns it on: a floating
/// window nobody asked for on the unattended Studio would cover whatever is there.
@MainActor final class CompactMode: ObservableObject {
    @Published private(set) var on = false
    /// The frame the window had before it was made compact, which switching off gives back.
    private(set) var saved: CGRect?
    /// The window this mode moves. Nil until the window is known, and in a capture.
    weak var seam: (any WindowSeam)?
    init(seam: (any WindowSeam)? = nil) { self.seam = seam }
    /// Choosing Compact: on, the frame is kept, the window shrinks to the meter and is raised; again, the kept frame and the
    /// normal level come back.
    func toggle() {
        if on {
            on = false
            if let saved { seam?.setFrame(saved) }
            seam?.setRaised(false)
            saved = nil
        } else {
            saved = seam?.frame
            on = true
            if let seam { seam.setFrame(seam.frame(holding: WindowLayout.meter.size)) }
            seam?.setRaised(true)
        }
    }
    /// The window closed: its level goes back, and the mode is off for whatever opens next.
    func closed() {
        if on { seam?.setRaised(false) }
        on = false
        saved = nil
    }
    /// The least content size the window may take: the meter's while compact, else the window's own minimum (S-68).
    var minimum: CaptureSize { on ? WindowLayout.meter : WindowLayout.minimum }
}
#if os(macOS)
/// AppKit's window, behind the seam.
final class AppKitWindowSeam: WindowSeam {
    weak var window: NSWindow?
    var frame: CGRect { window?.frame ?? .zero }
    func setFrame(_ frame: CGRect) {
        // After SwiftUI has applied the new least size, so AppKit does not hold the window at the old one.
        DispatchQueue.main.async { [weak window] in window?.setFrame(frame, display: true, animate: true) }
    }
    func frame(holding content: CGSize) -> CGRect {
        guard let window else { return CGRect(origin: .zero, size: content) }
        let size = window.frameRect(forContentRect: CGRect(origin: .zero, size: content)).size
        return CGRect(x: window.frame.minX, y: window.frame.maxY - size.height, width: size.width, height: size.height)
    }
    func setRaised(_ raised: Bool) { window?.level = raised ? .floating : .normal }
}
/// Hands the seam the window this view is in.
struct WindowSeamReader: NSViewRepresentable {
    let seam: AppKitWindowSeam
    func makeNSView(context: Context) -> ReaderView { ReaderView(seam: seam) }
    func updateNSView(_ view: ReaderView, context: Context) {}
    final class ReaderView: NSView {
        let seam: AppKitWindowSeam
        init(seam: AppKitWindowSeam) { self.seam = seam; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            seam.window = window
            if let window { WindowChrome.apply(to: window) }
        }
    }
}
// MARK: - One continuous window (S-116, D-52)
/// The window's frame as the Poison Powder apps draw it: the board's surface runs on behind a transparent native titlebar,
/// with no title and no toolbar, so nothing but the board's own header sits above the board. The titlebar itself is the
/// system's: the real traffic lights, dragging by it, double-click to zoom (or whatever the person set), and the window
/// menus. The scene asks for it with `style`; `apply` says the same of the window itself, so a test can hold one to it.
enum WindowChrome {
    static let style = HiddenTitleBarWindowStyle()
    /// What a titled window keeps (close, minimise, zoom, resize) with its content running under the titlebar.
    static let mask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    static func apply(to window: NSWindow) {
        window.styleMask.formUnion(mask)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovable = true
    }
    /// Whether a window is drawn this way: the native buttons there and shown, the titlebar transparent with no title, the
    /// window movable and zoomable, and no toolbar to hold a gear, a view title or a notes control.
    static func isContinuous(_ window: NSWindow) -> Bool {
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        return window.styleMask.isSuperset(of: mask) && window.titlebarAppearsTransparent && window.titleVisibility == .hidden
            && window.isMovable && window.toolbar == nil
            && buttons.allSatisfy { window.standardWindowButton($0).map { !$0.isHidden && $0.isEnabled } == true }
    }
}
#endif
// The compact meter and its window are the Mac's (S-69): an iPad window is sized by the system, and has no Compact (S-131).
#if os(macOS)
/// The compact meter (S-69, S-127), as the board's study draws its `mini` state: the header with the mark, the Studio and an
/// always visible Expand; the numbered pool's headline under the shorter "Build slots"; one row of small marks, one per numbered
/// place in slot order, each only its number; how many wait; and the one actionable alert where there is one. No queue column,
/// no sidebar, no host lines, no other pools and no devices.
///
/// Honest occupancy holds at this size. Each mark is filled and edged as the board's tile for its place, and a place that is not
/// simply held or free keeps its symbol. A reading that is not current (kept after a failed read, a source the service no longer
/// reads, an offline Studio) is drawn muted at once, and none of its places is drawn free: a lost feed never shows idle. The
/// menu bar keeps its own rule for the same reading, the one unknown mark (D-24).
///
/// A click on a mark, or the arrow keys, select its place and open its details as the board's sheet over the meter (S-126).
/// Closing them returns to the same meter, still compact, with that mark ringed where the keyboard left it.
struct CompactMeter: View {
    let content: CardContent
    var language = "en"
    /// A window scrolls what does not fit; a capture runs off the bottom.
    var scrolling = false
    var size = WindowLayout.meter.size
    /// The place whose details were last closed here, ringed until another is chosen. Nil in a capture.
    var rested: String? = nil
    @Environment(\.slotSelection) private var selection
    @Environment(\.dismissSlotSelection) private var dismissSelection
    /// A remote meter's header (S-128): the Studio it reads and that session's connection. Nil on the Studio.
    @Environment(\.boardViewer) private var viewer

    /// The marks' height and the room between them: the study's 48-point `mini` tiles, 6 points apart.
    static let markHeight: CGFloat = 48
    static let markGap: CGFloat = 6
    /// The waiting line's least height under the marks (the study's 45 points in `mini`).
    static let waitingHeight: CGFloat = 45
    static let titleKey = "board.compact.title"
    static let openKey = "board.compact.open"
    static let failuresKey = "board.compact.failures"
    /// Every catalog key the meter reads of its own.
    static let keys = [titleKey, openKey, failuresKey]
    /// The mark ringed once the details of `selection` close: the same place, so closing returns to the meter as it was left.
    static func resting(after selection: SlotSelection?) -> String? { selection?.key }

    /// What the meter draws, as a value a test reads without drawing.
    struct Reading: Equatable {
        struct Mark: Equatable, Identifiable {
            /// The place's selection key, `pool:place`.
            let id: String
            /// "01": its position in slot order, never its id.
            let number: String
            /// How it is drawn. A place of a reading that is not current is never free.
            let state: ResourceRowsContent.Place.State
            let wasted: Bool
            /// The symbol beside the number of a place that is not simply held or free.
            let symbol: String?
            /// "Slot 03, harbour-ios, 4 min": the tile's own words after its number.
            let spoken: String
        }
        let resources: ResourceRowsContent
        let marks: [Mark]
        /// The reading is current: read now, not kept, and the Studio answers. Otherwise the meter is muted.
        let current: Bool
        let waiting: WaitingLine
        /// The runners whose last batch went red, in configured order: the actionable failures.
        let failing: [QueuesContent.MergeQueue]
        /// The connection's own words where the Studio cannot be reached or set up, or nothing it reads is current.
        let connection: String?
        /// How strongly the marks are drawn: the board's emphasis, and its retained emphasis whenever the reading is not current.
        var emphasis: Double { current ? ResourceRows.emphasis(resources) : ResourceRows.retainedEmphasis }
        /// Its colour fades with the kept reading's age, as the board's places do (S-60); the emphasis alone mutes it at once.
        var saturation: Double { ResourceRows.saturation(resources) }

        /// `header` is a remote board's (S-128); the Studio's own is the card's.
        init(_ content: CardContent, language: String = "en", header given: CardHeader? = nil) {
            let header = given ?? CardHeader(content)
            let resources = content.resources ?? .notObserved
            self.resources = resources
            current = content.resources != nil && resources.state == "observed" && !resources.lastKnown
                && AttentionNotices.current(content, SourceAge.pools) && !header.reportsProblem
            let pool = resources.headlinePool
            let tiles = pool.map { SlotTile.contents($0, waits: ResourceRows.waits(content.queues), language: language) } ?? []
            let current = current
            marks = tiles.enumerated().map { index, tile in
                let number = PlaceRow.number(index + 1)
                // A place nothing current vouches for is unknown, never free.
                let state: ResourceRowsContent.Place.State = !current && tile.state == .free ? .unread : tile.state
                let symbol: String? = switch state {
                case .held: nil
                case .free: tile.wasted ? (tile.symbol ?? ResourceRows.wasteSymbol) : nil
                case .unconfirmed, .unread: (state == tile.state ? tile.symbol : nil) ?? SlotTile.symbol(state)
                }
                let tag = String(format: PreviewStrings.text(PlaceDetail.tagKey, language: language), locale: Locale(identifier: language), number)
                let words = state == tile.state ? tile.spoken : PreviewStrings.text(SlotTile.wordKey(state) ?? "pools.tile.unread", language: language)
                return Mark(id: SlotSelection.key(pool: tile.pool, place: tile.id), number: number, state: state,
                            wasted: state == .free && tile.wasted, symbol: symbol, spoken: tag + ", " + words)
            }
            waiting = WaitingLine.line(content.queues, numbered: pool, language: language)
            failing = (content.queues?.merge ?? []).filter { RunnerSummary($0, language: language).failure != nil }
            connection = header.reportsProblem ? PreviewStrings.text(header.connectionKey, language: language) : nil
        }
    }

    var body: some View {
        let reading = Reading(content, language: language, header: viewer?.header)
        let meter = VStack(alignment: .leading, spacing: 0) {
            SlotsHeadline(resources: reading.resources, words: ResourceRows.headline(reading.resources, language: language),
                          language: language, titleKey: Self.titleKey)
                .padding(.vertical, BoardSlots.padding)
            if !reading.marks.isEmpty {
                CompactMarks(marks: reading.marks, selected: selection?.key ?? rested, language: language)
                    // A reading that is not current is muted at once (S-116) and loses its colour with age (S-60), as the board's places do.
                    .grayscale(1 - reading.saturation).opacity(reading.emphasis)
            }
            CompactWaiting(line: reading.waiting, language: language)
            CompactAlert(reading: reading, language: language)
        }
        .padding(.horizontal, CardLayout.margin)
        .padding(.bottom, CardLayout.margin)
        // The arrow keys move the selection over the marks as over the board's places (S-70); in a capture they do nothing.
        .slotKeys(headline: reading.resources.headlinePool?.id)
        VStack(alignment: .leading, spacing: 0) {
            BoardHeader(header: viewer?.header ?? CardHeader(content), language: language, compact: true)
            Group {
                if scrolling { ScrollView(.vertical) { meter } } else { meter }
            }
            .padding(.top, BoardHeader.gap)
            if !scrolling { Spacer(minLength: 0) }
        }
        .frame(minWidth: 0, idealWidth: size.width, maxWidth: .infinity, minHeight: 0, idealHeight: size.height, maxHeight: .infinity, alignment: .topLeading)
        // The selected place's details as the board's sheet (S-126), over the meter, which stays as it was, dimmed behind.
        .overlay {
            if let selection, let detail = PlaceDetail.make(selection, resources: content.resources, inspector: content.inspector,
                                                           waits: ResourceRows.waits(content.queues), history: content.history, language: language) {
                InspectorSheet(detail: detail, language: language, scrolling: scrolling, dismiss: dismissSelection)
            }
        }
        .foregroundStyle(Palette.text.color)
        .typeStyle(.body)
        .background { Palette.surface.color.ignoresSafeArea() }
    }
}
/// The compact meter's row (S-127): one mark per numbered place, as wide as the row shares out, at most `SlotTile.mostPerLine` to a
/// line and the rest wrapping in order. No count of six is assumed.
struct CompactMarks: View {
    let marks: [CompactMeter.Reading.Mark]
    /// The place ringed: the one selected, or the one whose details were last closed.
    var selected: String? = nil
    var language = "en"
    @Environment(\.selectSlot) private var select
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        VStack(alignment: .leading, spacing: CompactMeter.markGap) {
            ForEach(Array(SlotTile.lines(marks, perLine: SlotTile.mostPerLine).enumerated()), id: \.offset) { _, line in
                HStack(spacing: CompactMeter.markGap) {
                    ForEach(line) { mark in view(mark) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PreviewStrings.text(CompactMeter.titleKey, language: language))
    }
    private func view(_ mark: CompactMeter.Reading.Mark) -> some View {
        let tile = PlaceRow.tile(mark.state, wasted: mark.wasted)
        let shape = RoundedRectangle(cornerRadius: PlaceRow.corner)
        let ringed = selected == mark.id
        return HStack(spacing: 3) {
            Text(verbatim: mark.number).fontWeight(.medium).typeStyle(.name).monospacedDigit()
            if let symbol = mark.symbol { Image(systemName: symbol).typeStyle(.body).accessibilityHidden(true) }
        }
        .lineLimit(1)
        .foregroundStyle(SlotTile.textRole(mark.state, wasted: mark.wasted).color)
        .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(CompactMeter.markHeight, size), maxHeight: TypeScale.scaled(CompactMeter.markHeight, size))
        .background(shape.fill(tile.fill))
        .overlay(shape.strokeBorder(tile.edge, lineWidth: 1))
        // Where the place stands, for the arrow keys (S-70).
        .anchorPreference(key: SlotCells.self, value: .bounds) {
            [SlotCells.Item(key: mark.id, pool: SlotSelection.parts(mark.id)?.pool ?? "", anchor: $0)]
        }
        // The selected place is ringed outside its own shape, as on the board (S-66).
        .overlay {
            if ringed {
                RoundedRectangle(cornerRadius: PlaceRow.corner + SlotTile.ringGap).strokeBorder(Palette.text.color, lineWidth: SlotTile.ringWidth)
                    .padding(-SlotTile.ringGap).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { select?(mark.id) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mark.spoken)
        .accessibilityHint(PreviewStrings.text(CompactMeter.openKey, language: language))
        .accessibilityAddTraits(ringed ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select?(mark.id) }
    }
}
/// How many wait (S-127): the waiting line's heading alone, in its own words and role, "3 waiting" in semibold. Where tickets
/// wait it opens the full list, as the board's fold does.
struct CompactWaiting: View {
    let line: WaitingLine
    var language = "en"
    @Environment(\.dynamicTypeSize) private var size
    @State private var listShown = false
    var body: some View {
        let heading = Text(verbatim: line.heading).fontWeight(line.state == .waiting ? .semibold : .regular).typeStyle(.body)
            .foregroundStyle(line.headingRole.color).lineLimit(1)
        Group {
            if line.entries.isEmpty {
                heading
            } else {
                Button { listShown = true } label: { heading.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(line.spoken(showing: 0, language: language))
                    .accessibilityHint(line.moreSpoken(language: language))
                    .popover(isPresented: $listShown, arrowEdge: .bottom) {
                        ScrollView { WaitingListView(line: line, language: language) }.frame(width: WaitingListView.width)
                            .frame(maxHeight: WaitingListView.mostHeight)
                    }
            }
        }
        .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(CompactMeter.waitingHeight, size), alignment: .leading)
    }
}
/// The one actionable alert under the meter (S-127): the Studio that cannot be reached or set up, in the caution role; else a
/// runner's failed check as its board row says it, which opens that runner's detail; or, where several failed, how many, which
/// opens each one's. Nothing where there is nothing to act on.
struct CompactAlert: View {
    let reading: CompactMeter.Reading
    var language = "en"
    @State private var listShown = false
    var body: some View {
        if let connection = reading.connection {
            Text(verbatim: connection).typeStyle(.body).foregroundStyle(Palette.caution.color).lineLimit(1)
        } else if reading.failing.count == 1, let queue = reading.failing.first {
            RunnerRow(summary: RunnerSummary(queue, language: language), queue: queue, language: language, failureRow: true)
        } else if reading.failing.count > 1 {
            let words = ResourceText.count(CompactMeter.failuresKey, reading.failing.count, language: language)
            Button { listShown = true } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: words)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
                }
                .foregroundStyle(Palette.attention.color)
                .typeStyle(.body)
                .frame(minHeight: RunnerRowsView.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(words)
            .popover(isPresented: $listShown, arrowEdge: .top) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(reading.failing) { queue in RunnerDetailView(queue: queue, language: language) }
                    }
                }
                .frame(maxHeight: RunnerDetailView.mostHeight)
            }
        }
    }
}
/// The View menu's Compact command (S-69): checked while the window in front is compact. It has no shortcut.
struct CompactCommand {
    let on: Bool
    let toggle: () -> Void
    /// The window's own command (S-127): the header's Compact / Expand and the View menu's Compact both run this one, so the
    /// pointer and the keyboard reach the same mode. `on` is the window's as last drawn.
    @MainActor init(mode: CompactMode, on: Bool? = nil) {
        self.on = on ?? mode.on
        toggle = { [weak mode] in mode?.toggle() }
    }
    init(on: Bool, toggle: @escaping () -> Void) { self.on = on; self.toggle = toggle }
    static let titleKey = "window.compact"
    /// The toolbar button's label.
    static let buttonKey = "window.compact.button"
    static let symbol = "pip"
    /// The header's Expand, which gives the window back (S-116).
    static let expandSymbol = "pip.exit"
}
struct CompactCommands: Commands {
    @FocusedValue(\.compactCommand) private var command: CompactCommand?
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Toggle(PreviewStrings.text(CompactCommand.titleKey), isOn: Binding(get: { command?.on ?? false }, set: { _ in command?.toggle() }))
                .disabled(command == nil)
        }
    }
}
private struct CompactCommandKey: FocusedValueKey { typealias Value = CompactCommand }
extension FocusedValues {
    /// The Compact command of the window in front.
    var compactCommand: CompactCommand? {
        get { self[CompactCommandKey.self] }
        set { self[CompactCommandKey.self] = newValue }
    }
}
/// The window's content, laid out for the window's own size (S-68), with its compact mode (S-69): one mode per window, off
/// when the window opens, with the least size it sets, and the window's level put back when it closes.
struct CompactWindow<Content: View>: View {
    @StateObject private var compact = CompactMode()
    @State private var seam = AppKitWindowSeam()
    let content: (CGSize, CompactMode) -> Content
    init(@ViewBuilder content: @escaping (CGSize, CompactMode) -> Content) { self.content = content }
    var body: some View {
        GeometryReader { window in content(window.size, compact) }
            .frame(minWidth: compact.minimum.size.width, minHeight: compact.minimum.size.height)
            .background(WindowSeamReader(seam: seam))
            .onAppear { compact.seam = seam }
            .onDisappear { compact.closed() }
    }
}
#endif
/// `--capture-layout`: a layout a capture draws in place of the card (S-69).
enum CaptureLayout: String, Equatable {
    /// The compact meter (S-127), as the compact window draws it.
    case compact
    /// The Studio's track alone (`TrackCapture`): the numbered pool's small tiles and their motion, which no window draws since
    /// S-127 gave the compact window its own meter.
    case track
}
/// The Studio's pools as their track draws them, without the devices: each pool's row of small tiles with what waits behind
/// it. It was the compact meter from S-69 to S-127; a capture still draws it so the small tiles' motion (S-29, S-59) can be
/// looked at and pinned for the numbered pool. A card with no pools read is the card itself, which says what it does know.
struct TrackCapture: View {
    let content: CardContent
    var language = "en"
    var size = CaptureSize.standard.size
    /// The Studio's track as the one screen draws it, without its devices.
    static func track(_ content: CardContent) -> MachineTrack? {
        guard let resources = content.resources else { return nil }
        var track = MachineTrack.studio(resources, devices: nil)
        track.history = content.history
        return track
    }
    var body: some View {
        if let track = Self.track(content) {
            MachineTrackView(track: track, language: language, scrolling: false, waits: ResourceRows.waits(content.queues))
                .slotKeys(headline: content.resources?.headlinePool?.id)
                .padding(CardLayout.margin)
                .frame(minWidth: 0, idealWidth: size.width, maxWidth: .infinity, minHeight: 0, idealHeight: size.height, maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(Palette.text.color)
                .typeStyle(.body)
                .background(Palette.surface.color)
        } else {
            StudioCard(content: content, language: language, layout: CardLayout(size: size, scrolling: false))
        }
    }
}
