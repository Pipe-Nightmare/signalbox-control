import SwiftUI

// Selecting a slot (S-66). Clicking a tile selects its place, and the inspector opens as a trailing sidebar on that place's
// job. The selection is the place's key, `pool:slot`, which `JobInspectorContent.Row.heldSlots` already uses, and the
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
        return SlotSelection(key: key, holder: holder(of: found.place, in: found.pool))
    }
    /// The same selection after a new reading: kept while its place is in the reading, saying so once the holder has changed,
    /// and nil once the place is gone.
    func following(_ content: ResourceRowsContent?) -> SlotSelection? {
        guard let found = Self.place(key, in: content) else { return nil }
        let now = Self.holder(of: found.place, in: found.pool)
        return SlotSelection(key: key, holder: now, holderChanged: holderChanged || now != holder)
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
