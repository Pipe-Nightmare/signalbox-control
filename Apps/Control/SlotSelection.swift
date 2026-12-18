#if os(macOS)
import AppKit
#endif
import SwiftUI

// Selecting a slot (S-66). Clicking a tile selects its place, and its details open (since S-126 as a sheet over the board at
// landscape sizes, or a sidebar where the board keeps its places on one line beside it, `InspectorPresentation`). The selection is the place's key, `pool:slot`, which `JobInspectorContent.Row.heldSlots` already uses, and the
// sidebar joins by that key alone. Selection is by identity: it survives a new reading, stays on its place when the holder
// changes (and then says so), and clears only when the place is gone from the reading or the person dismisses it.
// `--select <pool:slot>` selects for a capture, since no test clicks.

struct SlotSelection: Equatable {
    /// Who holds a place, as far as telling one holder from the next goes: its label and its process.
    struct Holder: Equatable {
        let label: String?
        let processID: Int32?
        let processStart: String?
    }
    /// `pool:slot`.
    let key: String
    /// The place's holder in the latest reading, or nil where nothing holds it.
    var holder: Holder?
    /// True once a reading has shown another holder at the place than when it was selected.
    var holderChanged = false
    /// The holder when the place was selected, kept through every reading (S-126), so the details can tell it from the one there now.
    var selected: Holder? = nil

    /// The launcher's answer to a `--select` it cannot use. A diagnostic for the person at the terminal, not interface wording.
    static let usage = "--select takes pool:slot, a place in the pools read, such as numbered:slot-2"
    /// A place's key: its pool and its own id, as the job inspector writes held slots.
    static func key(pool: String, place: String) -> String { pool + ":" + place }
    /// The pool before a key's first colon and the place after it, or nil where either is empty.
    static func parts(_ key: String) -> (pool: String, place: String)? {
        guard let colon = key.firstIndex(of: ":") else { return nil }
        let pool = String(key[..<colon]), place = String(key[key.index(after: colon)...])
        guard !pool.isEmpty, !place.isEmpty, !key.contains(where: \.isNewline) else { return nil }
        return (pool, place)
    }
    /// The pool and place a key names in a reading, or nil where the reading has no such place.
    static func place(_ key: String, in content: ResourceRowsContent?) -> (pool: ResourceRowsContent.Pool, place: ResourceRowsContent.Place)? {
        guard let parts = parts(key), let pool = content?.pools.first(where: { $0.id == parts.pool }),
              let place = ResourceRowsContent.places(pool).first(where: { $0.id == parts.place }) else { return nil }
        return (pool, place)
    }
    /// Who holds a place in its pool: the claim of the same name, for a place that is held or unconfirmed.
    static func holder(of place: ResourceRowsContent.Place, in pool: ResourceRowsContent.Pool) -> Holder? {
        guard place.state == .held || place.state == .unconfirmed, let claim = pool.claims.first(where: { $0.id == place.id }) else { return nil }
        return Holder(label: claim.label, processID: claim.processID, processStart: claim.processStart)
    }
    /// The place a key names, selected in a reading, or nil where the reading has no such place.
    static func select(_ key: String, in content: ResourceRowsContent?) -> SlotSelection? {
        guard let found = place(key, in: content) else { return nil }
        let holder = holder(of: found.place, in: found.pool)
        return SlotSelection(key: key, holder: holder, selected: holder)
    }
    /// The same selection after a new reading: kept while its place is in the reading, saying so once the holder has changed,
    /// and nil once the place is gone.
    func following(_ content: ResourceRowsContent?) -> SlotSelection? {
        guard let found = Self.place(key, in: content) else { return nil }
        let now = Self.holder(of: found.place, in: found.pool)
        return SlotSelection(key: key, holder: now, holderChanged: holderChanged || now != holder, selected: selected)
    }

    /// What the sidebar says of the selected place. A held place with a joined job shows that job's rows; one with none shows
    /// the place's own facts and says no job is linked; a free place says free and an unread one unread. Never empty.
    struct Sidebar: Equatable {
        enum Kind: String, Equatable { case job, noJob, free, unread }
        let key: String
        let kind: Kind
        let state: ResourceRowsContent.Place.State
        /// The place's own words, as resting on its tile gives them (S-63).
        let facts: String?
        /// The jobs whose held slots name this place.
        let jobs: [JobInspectorContent.Row]
        let holderChanged: Bool
        /// The pools shown are an earlier read kept after a failed one.
        let lastKnown: Bool
    }
    /// The sidebar for this selection in a card's pools and jobs, or nil where the place is no longer in the pools.
    func sidebar(resources: ResourceRowsContent?, inspector: JobInspectorContent?, language: String = "en") -> Sidebar? {
        guard let found = Self.place(key, in: resources) else { return nil }
        let jobs = (inspector?.rows ?? []).filter { $0.heldSlots.contains(key) }
        let kind: Sidebar.Kind
        switch found.place.state {
        case .free: kind = .free
        case .unread: kind = .unread
        case .held, .unconfirmed: kind = jobs.isEmpty ? .noJob : .job
        }
        let reason = resources.flatMap { ResourceRows.unreadReason($0, found.pool, language: language) }
        let facts = SlotTile.helps(found.pool, reason: reason, language: language)[found.place.id]
        return Sidebar(key: key, kind: kind, state: found.place.state, facts: facts, jobs: kind == .job ? jobs : [],
                       holderChanged: holderChanged, lastKnown: resources?.lastKnown ?? false)
    }
}

private struct SlotSelectionKey: EnvironmentKey { static let defaultValue: SlotSelection? = nil }
private struct SelectSlotKey: EnvironmentKey { static let defaultValue: ((String) -> Void)? = nil }
private struct DismissSelectionKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues {
    /// The selected place, if any: set by a capture's `--select` or by the window.
    var slotSelection: SlotSelection? {
        get { self[SlotSelectionKey.self] }
        set { self[SlotSelectionKey.self] = newValue }
    }
    /// What a click on a tile does with its place's key. Nil in a capture, where nothing is clicked.
    var selectSlot: ((String) -> Void)? {
        get { self[SelectSlotKey.self] }
        set { self[SelectSlotKey.self] = newValue }
    }
    /// What the sidebar's close control does. Nil in a capture.
    var dismissSlotSelection: (() -> Void)? {
        get { self[DismissSelectionKey.self] }
        set { self[DismissSelectionKey.self] = newValue }
    }
}
// MARK: - Arrow keys (S-70)
/// The places and ghosts as they are laid out, which the arrow keys move over: each by its key, its pool and its frame in one
/// space, in reading order. A pool's ghosts follow its last place, in the owner's order, as the tiles draw them.
struct SlotGrid: Equatable {
    struct Cell: Equatable {
        /// `pool:slot` for a place; `pool:ticket` for a ghost.
        let key: String
        let pool: String
        let frame: CGRect
        /// A ghost: a waiting ticket, the fold or the mark, which has no job to show.
        var ghost = false
    }
    var cells: [Cell]
    /// The numbered pool, whose first place an arrow selects when nothing is selected.
    var headline: String?
    /// Two cells whose tops are this close stand on one line.
    static let tolerance: CGFloat = 1
    func cell(_ key: String) -> Cell? { cells.first { $0.key == key } }
}
/// A key the selection answers to.
enum SlotKey: Equatable, CaseIterable {
    case left, right, up, down, escape
    /// The key SwiftUI reports, or nil for any other: the four arrows and Escape (an iPad's keyboard, S-131).
    init?(_ key: KeyEquivalent) {
        switch key {
        case .leftArrow: self = .left
        case .rightArrow: self = .right
        case .downArrow: self = .down
        case .upArrow: self = .up
        case .escape: self = .escape
        default: return nil
        }
    }
    /// The key for a key code, or nil for any other: the four arrows and Escape.
    init?(keyCode: UInt16) {
        switch keyCode {
        case 123: self = .left
        case 124: self = .right
        case 125: self = .down
        case 126: self = .up
        case 53: self = .escape
        default: return nil
        }
    }
}
extension SlotSelection {
    /// Where a key leaves the selection, by key, in a laid-out grid. A pure function, so it is tested with no window and no
    /// key event.
    /// - Left and Right go to the previous and next cell in the pool's order: its places, then its ghosts.
    /// - Up and Down go to the nearest line above or below, whichever pool or machine it is in, so a pool's wrapped lines come
    ///   before the next pool, and to the cell there nearest the same horizontal position.
    /// - At an edge the selection stays: nothing wraps round, which would mislead about order.
    /// - With nothing selected, or a selection the grid no longer holds, an arrow selects the numbered pool's first place.
    /// - Escape clears.
    static func move(_ key: SlotKey, from selected: String?, in grid: SlotGrid) -> String? {
        if key == .escape { return nil }
        guard let selected, let current = grid.cell(selected) else {
            return (grid.cells.first { $0.pool == grid.headline } ?? grid.cells.first)?.key
        }
        switch key {
        case .left, .right:
            let pool = grid.cells.filter { $0.pool == current.pool }
            guard let index = pool.firstIndex(of: current) else { return selected }
            let next = key == .right ? index + 1 : index - 1
            return pool.indices.contains(next) ? pool[next].key : selected
        case .up, .down:
            let lines = grid.cells.filter {
                key == .down ? $0.frame.minY > current.frame.minY + SlotGrid.tolerance : $0.frame.minY < current.frame.minY - SlotGrid.tolerance
            }
            guard let edge = key == .down ? lines.map(\.frame.minY).min() : lines.map(\.frame.minY).max() else { return selected }
            let line = lines.filter { abs($0.frame.minY - edge) <= SlotGrid.tolerance }
            // The nearest by its middle; of two as near, the one on the left.
            return line.min { a, b in
                let da = abs(a.frame.midX - current.frame.midX), db = abs(b.frame.midX - current.frame.midX)
                return da == db ? a.frame.minX < b.frame.minX : da < db
            }?.key ?? selected
        case .escape:
            return nil
        }
    }
}
/// Every place's and ghost's frame, in reading order, as the tiles lay them out (S-70).
struct SlotCells: PreferenceKey {
    struct Item {
        let key: String
        let pool: String
        let anchor: Anchor<CGRect>
        var ghost = false
    }
    static let defaultValue: [Item] = []
    static func reduce(value: inout [Item], nextValue: () -> [Item]) { value += nextValue() }
    /// The grid these frames make in one space. A key listed twice keeps its first frame.
    static func grid(_ items: [Item], in proxy: GeometryProxy, headline: String?) -> SlotGrid {
        var seen = Set<String>()
        let cells = items.filter { seen.insert($0.key).inserted }.map { SlotGrid.Cell(key: $0.key, pool: $0.pool, frame: proxy[$0.anchor], ghost: $0.ghost) }
        return SlotGrid(cells: cells, headline: headline)
    }
}
private struct KeyedGhostKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    /// The ghost the arrow keys rest on, by key (S-70). A ghost is no place, so it is not a selection and opens no sidebar.
    var keyedGhost: String? {
        get { self[KeyedGhostKey.self] }
        set { self[KeyedGhostKey.self] = newValue }
    }
}
extension View {
    /// The arrow keys and Escape move the selection over the tiles inside this view (S-70). In a capture, where nothing
    /// selects, it changes nothing.
    func slotKeys(headline: String?) -> some View { modifier(SlotKeys(headline: headline)) }
}
/// The window's arrow keys. It reads the tiles' laid-out frames, answers the four arrows and Escape in its own window while
/// no text field is being edited, and sets the selection by key just as a click does. A key that lands on a ghost rings the
/// ghost and clears the selection, since a ghost has no job to show.
private struct SlotKeys: ViewModifier {
    let headline: String?
    @Environment(\.slotSelection) private var selection
    @Environment(\.selectSlot) private var select
    @Environment(\.dismissSlotSelection) private var dismiss
    @State private var ghost: String?
    @State private var grid = SlotGrid(cells: [])
    func body(content: Content) -> some View {
        if select == nil {
            content
        } else {
            content
                .environment(\.keyedGhost, selection == nil ? ghost : nil)
                .overlayPreferenceValue(SlotCells.self) { items in
                    GeometryReader { proxy in
                        let laid = SlotCells.grid(items, in: proxy, headline: headline)
                        Color.clear
                            .onAppear { grid = laid }
                            .onChange(of: laid) { _, new in grid = new }
                    }
                }
                #if os(macOS)
                .background(KeyMonitor { key in press(key) })
                #else
                // An iPad's hardware keyboard (S-131): the same keys, while the places have focus, set the same selection.
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .escape]) { press in
                    guard let key = SlotKey(press.key) else { return .ignored }
                    return self.press(key) ? .handled : .ignored
                }
                #endif
                .onChange(of: selection?.key) { _, new in if new != nil { ghost = nil } }
        }
    }
    /// Answers a key; false lets it go on to whatever else would take it.
    private func press(_ key: SlotKey) -> Bool {
        let from = selection?.key ?? ghost
        if key == .escape {
            guard from != nil else { return false }
            ghost = nil
            dismiss?()
            return true
        }
        guard !grid.cells.isEmpty, let next = SlotSelection.move(key, from: from, in: grid) else { return false }
        if next == from { return true }
        if grid.cell(next)?.ghost == true {
            ghost = next
            dismiss?()
        } else {
            ghost = nil
            select?(next)
        }
        return true
    }
}
#if os(macOS)
/// A key-down monitor for the window that holds this view, removed with the view. It passes on every key it does not answer,
/// any key held with Command, Option or Control, and every key while a text field is being edited.
private struct KeyMonitor: NSViewRepresentable {
    let handle: (SlotKey) -> Bool
    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.handle = handle }
    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stop() }
    final class MonitorView: NSView {
        var handle: ((SlotKey) -> Bool)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.isKeyWindow,
                      !(window.firstResponder is NSText),
                      event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                      let key = SlotKey(keyCode: event.keyCode), self.handle?(key) == true else { return event }
                return nil
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
#endif
