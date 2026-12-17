import AppKit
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
/// The compact meter: the Studio's headline figure and its tile rows, and nothing else. No queue column, no sidebar, no host
/// lines and no devices. Honest occupancy holds at this size: the rows are the one screen's own, so an unread pool still
/// draws unknown, unconfirmed keeps its colour and symbol, and a track with nothing read is drawn broken. Compact drops
/// detail, not truth. A card with no pools read is the compact card itself, which says what it does know.
struct CompactMeter: View {
    let content: CardContent
    var language = "en"
    /// A window scrolls what does not fit; a capture runs off the bottom.
    var scrolling = false
    var size = WindowLayout.meter.size
    /// The Studio's track as the one screen draws it, without its devices.
    static func track(_ content: CardContent) -> MachineTrack? {
        guard let resources = content.resources else { return nil }
        var track = MachineTrack.studio(resources, devices: nil)
        track.history = content.history
        return track
    }
    var body: some View {
        if let track = Self.track(content) {
            // The arrow keys move the selection here as on the one screen (S-70); in a capture they do nothing.
            let rows = MachineTrackView(track: track, language: language, scrolling: scrolling, waits: ResourceRows.waits(content.queues))
                .slotKeys(headline: content.resources?.headlinePool?.id)
            Group {
                if scrolling { ScrollView(.vertical) { rows.padding(CardLayout.margin) } } else { rows.padding(CardLayout.margin) }
            }
            .frame(minWidth: 0, idealWidth: size.width, maxWidth: .infinity, minHeight: 0, idealHeight: size.height, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(Palette.text.color)
            .typeStyle(.body)
            .background(Palette.surface.color)
        } else {
            StudioCard(content: content, language: language, layout: CardLayout(size: size, scrolling: scrolling))
        }
    }
}
/// The View menu's Compact command (S-69): checked while the window in front is compact. It has no shortcut.
struct CompactCommand {
    let on: Bool
    let toggle: () -> Void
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
/// `--capture-layout`: a layout a capture draws in place of the card (S-69).
enum CaptureLayout: String, Equatable {
    case compact
}
