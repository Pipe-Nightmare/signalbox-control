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
    /// The card's own margin, and the gap between its two columns.
    static let margin: CGFloat = 24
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
