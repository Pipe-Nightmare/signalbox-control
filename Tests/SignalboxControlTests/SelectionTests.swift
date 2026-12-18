import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SignalboxControl

// Selecting a slot (S-66): a place is selected by its key, `pool:slot`, its details open on the job whose held slots hold that
// key, and the selection follows its place through new readings until the place is gone. Since S-126 the details are a sheet
// over the board at landscape sizes, which leaves the row as it was, and a sidebar only where six places keep their full size.

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func fixture(_ name: String) -> String { repository.appendingPathComponent("Tests/Fixtures/" + name).path }
/// The overview replay, less its capture, with these pools in front.
private func replay(_ pools: String = "pools-full.json") -> [String] {
    ["--observe-snapshot", fixture("studio-full.json"), "--pools-snapshot", fixture(pools), "--runner-snapshot", fixture("lockkeeper/mixed.json"),
     "--devices-snapshot", fixture("devices-mixed.json"), "--destination", "overview"]
}
/// What the launcher reads for that replay, through the isolated service it builds.
@MainActor private func read(_ pools: String = "pools-full.json") async throws -> ConnectionState {
    let host = try #require(PreviewOptions.parse(replay(pools)).observe).isolatedService()
    let state = await ServiceConnection(endpoint: host).fetch()
    await host.stopObserving()
    guard case .connected = state else { throw PreviewError.renderingFailed }
    return state
}
/// A pools report as the owner wrote it, edited, then read.
private func edited(_ name: String, _ edit: (inout [[String: Any]]) throws -> Void) throws -> ResourceRowsContent {
    var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: fixture(name)))) as? [String: Any])
    var pools = try #require(object["pools"] as? [[String: Any]])
    try edit(&pools)
    object["pools"] = pools
    return ResourceRowsContent(try PoolReport.decode(try JSONSerialization.data(withJSONObject: object)), failure: nil, ageSeconds: nil)
}
private func pools(_ name: String) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(try Data(contentsOf: URL(fileURLWithPath: fixture(name)))), failure: nil, ageSeconds: nil)
}
/// The numbered pool's slot-2 holder, changed in the owner's words.
private func slot2(_ change: @escaping (inout [String: Any]) -> Void) -> (inout [[String: Any]]) throws -> Void {
    { pools in
        for index in pools.indices where pools[index]["id"] as? String == "numbered" {
            var slots = try #require(pools[index]["slots"] as? [[String: Any]])
            for slot in slots.indices where slots[slot]["id"] as? String == "slot-2" { change(&slots[slot]) }
            pools[index]["slots"] = slots
        }
    }
}
private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("selection-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A grid laid out by hand: each line is a pool, a top and its cells' left edges, 100 wide and 36 high. Keys are `pool:id`.
private func grid(_ lines: [(pool: String, top: CGFloat, cells: [(id: String, left: CGFloat)])], ghosts: Set<String> = [],
                  headline: String? = "numbered") -> SlotGrid {
    SlotGrid(cells: lines.flatMap { line in
        line.cells.map { cell in
            let key = SlotSelection.key(pool: line.pool, place: cell.id)
            return SlotGrid.Cell(key: key, pool: line.pool, frame: CGRect(x: cell.left, y: line.top, width: 100, height: 36), ghost: ghosts.contains(key))
        }
    }, headline: headline)
}
/// The numbered pool on one line, slot-1 to slot-6 then two waiting tickets; the gate pool under it, its two places
/// standing under slot-2 and slot-5.
private let table = grid([
    ("numbered", 0, [("slot-1", 0), ("slot-2", 104), ("slot-3", 208), ("slot-4", 312), ("slot-5", 416), ("slot-6", 520), ("ticket-a", 624), ("ticket-b", 728)]),
    ("gate", 80, [("slot-gate-1", 110), ("slot-gate-2", 420)]),
], ghosts: ["numbered:ticket-a", "numbered:ticket-b"])
/// The grid a card lays out, read from the tiles' own frames as the window reads them.
@MainActor private func laidOut(_ content: CardContent, size: CaptureSize = .standard, selection: SlotSelection? = nil) -> SlotGrid {
    final class Box { var grid = SlotGrid(cells: []) }
    let box = Box()
    let card = StudioCard(content: content, layout: CardLayout(size: size.size)).frame(width: size.size.width, height: size.size.height)
        .environment(\.slotSelection, selection)
        .overlayPreferenceValue(SlotCells.self) { items in
            GeometryReader { proxy in
                let _ = { box.grid = SlotCells.grid(items, in: proxy, headline: content.resources?.headlinePool?.id) }()
                Color.clear
            }
        }
    let renderer = ImageRenderer(content: card)
    renderer.scale = 1
    _ = renderer.nsImage
    return box.grid
}
/// The full pools with slot-2's holder working in `path`, which the owner says it records.
private func working(in path: String) throws -> ResourceRowsContent {
    let fixture = repository.appendingPathComponent("Tests/Fixtures/pools-full.json")
    var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any])
    var pools = try #require(object["pools"] as? [[String: Any]])
    let edit = slot2 { slot in
        var holder = slot["holder"] as? [String: Any] ?? [:]
        holder["working_directory"] = path
        slot["holder"] = holder
    }
    try edit(&pools)
    object["pools"] = pools
    var capabilities = try #require(object["capabilities"] as? [String: Any])
    capabilities["holder_working_directory"] = true
    object["capabilities"] = capabilities
    return ResourceRowsContent(try PoolReport.decode(JSONSerialization.data(withJSONObject: object)), failure: nil, ageSeconds: nil)
}
/// A details panel drawn alone, as the card draws it, at one pixel a point.
@MainActor private func panel(_ detail: PlaceDetail, _ scheme: ColorScheme, presentation: InspectorPresentation = .sheet, open: Bool = false) throws -> Data {
    let renderer = ImageRenderer(content: InspectorView(detail: detail, presentation: presentation, diagnosticsShown: open).padding(8)
        .background(Palette.surface.color).environment(\.colorScheme, scheme))
    renderer.scale = 1
    return try NativeCapture.encode(renderer.nsImage)
}
@Suite(.serialized) @MainActor struct SelectionTests {
    @Test func selectingAPlaceShowsTheJobWhoseHeldSlotsHoldItsKey() async throws {
        let card = CardContent.service(try await read()).showing(.overview)
        let selection = try #require(SlotSelection.select("numbered:slot-2", in: card.resources))
        #expect(selection.key == "numbered:slot-2" && !selection.holderChanged && selection.holder?.label == "S-140")
        let sidebar = try #require(selection.sidebar(resources: card.resources, inspector: card.inspector))
        let joined = try #require(card.inspector?.rows.filter { $0.heldSlots.contains("numbered:slot-2") })
        try #require(!joined.isEmpty)
        #expect(sidebar.kind == .job && sidebar.jobs == joined && sidebar.jobs.allSatisfy { $0.heldSlots.contains("numbered:slot-2") })
        // The join is by the key alone: another place's job is not in it.
        let other = try #require(SlotSelection.select("numbered:slot-1", in: card.resources)?.sidebar(resources: card.resources, inspector: card.inspector))
        #expect(other.jobs.allSatisfy { $0.heldSlots.contains("numbered:slot-1") } && other.jobs != sidebar.jobs)
        // A key is a pool and a place; nothing else selects.
        let parts = try #require(SlotSelection.parts("numbered:slot-2"))
        #expect(parts.pool == "numbered" && parts.place == "slot-2")
        for word in ["numbered", ":slot-2", "numbered:", "", "numbered:slot\n2"] { #expect(SlotSelection.parts(word) == nil, Comment(rawValue: word)) }
        #expect(SlotSelection.select("numbered:slot-9", in: card.resources) == nil && SlotSelection.select("weather:slot-2", in: card.resources) == nil)
    }

    @Test func atLandscapeSizesASelectedPlaceOpensASheetAndTheRowStaysAsItWas() async throws {
        let card = CardContent.service(try await read("pools-partial.json")).showing(.overview)
        let selection = try #require(SlotSelection.select("numbered:slot-2", in: card.resources))
        let edge = try #require(Palette.freeEdge.value(in: .dark)), fill = try #require(Palette.freeFill.value(in: .dark))
        for size in [CaptureSize(width: 1024, height: 768), CaptureSize.standard] {
            let note = Comment(rawValue: "\(size)")
            #expect(InspectorPresentation.choose(CardLayout(size: size.size), places: 6) == .sheet, note)
            // The board is laid out exactly as with nothing selected: every place in the same frame, the six numbered on one line at
            // their full size.
            let plain = laidOut(card, size: size), selected = laidOut(card, size: size, selection: selection)
            #expect(plain == selected && !plain.cells.isEmpty, note)
            let numbered = selected.cells.filter { $0.pool == "numbered" && !$0.ghost }
            #expect(numbered.count == 6 && Set(numbered.map { Int($0.frame.minY.rounded()) }).count == 1, note)
            #expect(numbered.allSatisfy { $0.frame.width >= InspectorPresentation.fullTileWidth - 1 }, note)
            // The capture: the panel at the trailing margin, centred, the study's 375 points wide, edged and filled in the board's
            // raised roles, the board behind it the plain board darkened.
            let before = try Capture(NativeCapture.png(card, appearance: .dark, size: size))
            let png = try NativeCapture.png(card, appearance: .dark, size: size, selection: selection)
            Attachment.record(Attachment(png, named: "s126-sheet-\(size.width)x\(size.height)-dark.png"))
            let shot = try Capture(png)
            #expect(shot.width == size.width && shot.height == size.height, note)
            let middle = size.height / 2, right = size.width - Int(CardLayout.margin) - 1, left = right - Int(InspectorView.width) + 1
            let edges = [try shot.colour(right, middle), try shot.colour(left, middle)], fills = [try shot.colour(left + 6, middle), try shot.colour(right - 6, middle)]
            #expect(edges.allSatisfy { Capture.steps($0, edge) <= 3 } && fills.allSatisfy { Capture.steps($0, fill) <= 3 }, note)
            let first = try #require(numbered.first)
            for (x, y) in [(2, 2), (Int(first.frame.minX) + 4, Int(first.frame.midY)), (Int(first.frame.minX) + 4, size.height - 4)] {
                let was = try before.colour(x, y), now = try shot.colour(x, y)
                let dimmed = Palette.Value(red: was.red * 0.6, green: was.green * 0.6, blue: was.blue * 0.6)
                #expect(Capture.steps(now, dimmed) <= 4, Comment(rawValue: "\(size) \(x),\(y) \(was.hex) \(now.hex)"))
            }
        }
    }

    @Test func whereSixPlacesKeepTheirFullSizeBesideItASidebarOpensAndRingsThatTile() async throws {
        let card = CardContent.service(try await read("pools-partial.json")).showing(.overview)
        let size = CaptureSize(width: 1440, height: 900)
        #expect(InspectorPresentation.choose(CardLayout(size: size.size), places: 6) == .sidebar)
        let selection = try #require(SlotSelection.select("numbered:slot-2", in: card.resources))
        // The board beside the sidebar: the six numbered places on one line, each at least the full size, all left of the sidebar.
        let laid = laidOut(card, size: size, selection: selection)
        let numbered = laid.cells.filter { $0.pool == "numbered" && !$0.ghost }
        let sidebar = CGFloat(size.width) - CardLayout.margin - InspectorView.width
        #expect(numbered.count == 6 && Set(numbered.map { Int($0.frame.minY.rounded()) }).count == 1)
        #expect(numbered.allSatisfy { $0.frame.width >= InspectorPresentation.fullTileWidth && $0.frame.maxX <= sidebar - CardLayout.gap },
                Comment(rawValue: "\(numbered.map(\.frame))"))
        let png = try NativeCapture.png(card, appearance: .dark, size: size, selection: selection)
        Attachment.record(Attachment(png, named: "s126-sidebar-1440x900-dark.png"))
        let shot = try Capture(png)
        // Nothing is dimmed, and the sidebar stands at the trailing margin beside the row.
        let surface = try #require(Palette.surface.value(in: .dark)), edge = try #require(Palette.freeEdge.value(in: .dark))
        let corner = try shot.colour(2, 2)
        #expect(Capture.steps(corner, surface) <= 2)
        let firstPlace = try #require(numbered.first)
        let row = Int(firstPlace.frame.midY), right = size.width - Int(CardLayout.margin) - 1
        let sides = [try shot.colour(right, row), try shot.colour(Int(sidebar), row)]
        #expect(sides.allSatisfy { Capture.steps($0, edge) <= 3 })
        // Slot-2's tile, the second, is ringed and no other.
        let held = try #require(Palette.held.value(in: .dark)), ring = try #require(Palette.text.value(in: .dark))
        let tiles = try shot.tiles(held)
        let top = try #require(tiles.map(\.top).min())
        let line = tiles.filter { abs($0.top - top) <= 1 }.sorted { $0.left < $1.left }
        try #require(line.count >= 2, Comment(rawValue: "\(line.count) tiles on the first line"))
        func ringed(_ tile: Capture.Patch) throws -> Int {
            try (tile.left...tile.right).filter { x in try (2...4).contains { Capture.steps(try shot.colour(x, tile.top - $0), ring) <= 40 } }.count
        }
        #expect(try ringed(line[1]) * 10 >= line[1].wide * 8)
        for tile in line where tile.left != line[1].left { #expect(try ringed(tile) * 10 < tile.wide * 2, Comment(rawValue: "tile at \(tile.left)")) }
    }

    @Test func theDetailsLeadWithProjectKindAndDurationAndAFreeUnlinkedOrUnreadPlaceNeverBorrowsAJob() async throws {
        let card = CardContent.service(try await read("pools-partial.json")).showing(.overview)
        let resources = try #require(card.resources), inspector = try #require(card.inspector)
        let pool = try #require(resources.headlinePool)
        try #require(inspector.rows.contains { $0.heldSlots.contains("numbered:slot-2") })
        func detail(_ key: String, in resources: ResourceRowsContent? = nil, inspector: JobInspectorContent? = nil,
                    history: HoldHistory.Export? = nil) throws -> PlaceDetail {
            let reading = resources ?? card.resources
            let selection = try #require(SlotSelection.select(key, in: reading))
            return try #require(PlaceDetail.make(selection, resources: reading, inspector: inspector, history: history, worktrees: WorktreeLocations(roots: [])))
        }
        // A held place with its job: "Slot 02", the project and its kind as the tile heads them, then how long it has been held and
        // where, then the job's branch and the holder's process. The job rows are its own alone.
        let held = try detail("numbered:slot-2", inspector: inspector)
        let place = try #require(ResourceRowsContent.places(pool).first { $0.id == "slot-2" })
        let tile = SlotTile.content(place, in: pool)
        let claim = try #require(pool.claims.first { $0.id == "slot-2" })
        #expect(held.kind == .job && held.tag == "Slot 02" && held.title == tile.title && held.subtitle == tile.activity)
        #expect(held.facts.first == MachineDetail.Fact(label: "Held for", value: ResourceText.running(try #require(claim.ageSeconds))))
        #expect(held.facts.contains(MachineDetail.Fact(label: "Machine", value: "Mac Studio")))
        #expect(held.facts.contains(MachineDetail.Fact(label: "Process", value: String(try #require(claim.processID)), identifier: true)))
        #expect(!held.jobs.isEmpty && held.jobs.allSatisfy { $0.heldSlots.contains("numbered:slot-2") })
        if let branch = held.jobs.first?.branch { #expect(held.facts.contains { $0.label == "Branch" && $0.value == branch }) }
        #expect(held.diagnostics.first == MachineDetail.Fact(label: "Place key", value: "numbered:slot-2", identifier: true))
        // Its day, where a history was read: the place's own strip, by its position in the pool.
        let day = try JSONDecoder().decode(HoldHistory.Export.Place.self, from: JSONSerialization.data(withJSONObject: [
            "pool": "numbered", "poolClass": "numbered", "place": 2, "slot": "slot-2", "from": -86_400.0,
            "spans": [["state": "held", "from": -3_600.0, "to": 0.0]]] as [String: Any]))
        let history = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: 86_400, places: [day])
        let recorded = try detail("numbered:slot-2", inspector: inspector, history: history)
        #expect(recorded.history == HistoryStrip(day) && recorded.history != nil && held.history == nil)
        // A free place, with the same jobs to hand: free, and none of them, no process and nothing to copy.
        let free = try detail("numbered:slot-5", inspector: inspector, history: history)
        #expect(free.kind == .free && free.title == "Free" && free.subtitle == "Nothing holds this place" && free.jobs.isEmpty && free.actions.isEmpty)
        #expect(!free.facts.contains { ["Held for", "Process", "Branch", "Activity"].contains($0.label) } && free.history != nil)
        // A held place no job names: its own facts, the line that says no job is linked, and no branch.
        let lonely = try detail("numbered:slot-2")
        #expect(lonely.kind == .noJob && lonely.jobs.isEmpty && lonely.messages.map(\.text) == ["No job is linked to this place."])
        #expect(!lonely.facts.contains { $0.label == "Branch" || $0.label == "Activity" } && lonely.title == held.title)
        // An unconfirmed place no job names is a held place for this, and says it is not confirmed.
        let full = try pools("pools-full.json")
        let unconfirmed = try detail("ui-gate-ios:ios-6", in: full)
        #expect(unconfirmed.kind == .noJob && unconfirmed.messages.first?.text == "Not confirmed" && !unconfirmed.tag.hasPrefix("Slot"))
        // An unread place says unread, with why: slot-5 of the partial pools, listed with no claim, where nothing current says how many
        // places are free.
        let p = pool
        let numbered = ResourceRowsContent.Pool(id: p.id, poolClass: p.poolClass, claimKind: p.claimKind, owner: p.owner, state: "unknown",
                                                capacity: p.capacity, capacityOrigin: p.capacityOrigin, held: p.held, unknown: p.unknown, free: nil,
                                                claims: p.claims, slots: p.slots, members: p.members, waitsRecorded: p.waitsRecorded, waiting: nil)
        let unread = ResourceRowsContent(state: "unknown", reason: "adapterFailed", lastKnown: false, ageSeconds: nil, pools: [numbered])
        try #require(ResourceRowsContent.places(numbered).first { $0.id == "slot-5" }?.state == .unread)
        let shown = try detail("numbered:slot-5", in: unread, inspector: inspector)
        #expect(shown.kind == .unread && shown.title == "Not read" && shown.jobs.isEmpty && shown.actions.isEmpty)
        #expect(shown.subtitle == ResourceRows.unreadReason(unread, numbered))
        // Each is drawn, dark and light: never empty, and the held one with its diagnostics open too.
        let drawn: [(String, PlaceDetail, Bool)] = [("job", held, false), ("job-diagnostics", held, true), ("history", recorded, false),
                                                    ("free", free, false), ("unlinked", lonely, false), ("unconfirmed", unconfirmed, false),
                                                    ("unread", shown, false)]
        for (name, item, open) in drawn {
            for scheme in [ColorScheme.dark, .light] {
                let png = try panel(item, scheme, open: open)
                Attachment.record(Attachment(png, named: "s126-detail-\(name)-\(scheme == .dark ? "dark" : "light").png"))
                #expect(try Capture(png).height > 150, Comment(rawValue: name))
            }
        }
    }

    @Test func copyAndRevealAppearOnlyWithTheirLocalValue() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("selection-reveal-" + UUID().uuidString, isDirectory: true)
        let work = root.appendingPathComponent("work", isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let reading = try working(in: work.path)
        let selection = try #require(SlotSelection.select("numbered:slot-2", in: reading))
        // A holder with a process and a recorded worktree under an approved root: both, as its tile's menu has them.
        let both = try #require(PlaceDetail.make(selection, resources: reading, inspector: nil, worktrees: WorktreeLocations(roots: [root])))
        #expect(both.actions.map(\.action) == [.copyProcessID, .revealWorktree] && both.actions.allSatisfy(\.enabled))
        // The same worktree outside every approved root: Copy alone.
        let copy = try #require(PlaceDetail.make(selection, resources: reading, inspector: nil, worktrees: WorktreeLocations(roots: [])))
        #expect(copy.actions.map(\.action) == [.copyProcessID])
        // No process recorded: nothing to copy, so no Copy.
        let anonymous = try edited("pools-full.json", slot2 { slot in
            var holder = slot["holder"] as? [String: Any] ?? [:]
            var identity = holder["identity"] as? [String: Any] ?? [:]
            identity["pid"] = nil
            holder["identity"] = identity
            slot["holder"] = holder
        })
        let unnamed = try #require(SlotSelection.select("numbered:slot-2", in: anonymous))
        let none = try #require(PlaceDetail.make(unnamed, resources: anonymous, inspector: nil, worktrees: WorktreeLocations(roots: [root])))
        #expect(none.actions.isEmpty && !none.facts.contains { $0.label == "Process" })
        // A free place has neither.
        let partial = try pools("pools-partial.json")
        let five = try #require(SlotSelection.select("numbered:slot-5", in: partial))
        let free = try #require(PlaceDetail.make(five, resources: partial, inspector: nil))
        #expect(free.actions.isEmpty)
        // Each action is the tile menu's own entry, with its words.
        #expect(both.actions.map(\.title) == ["Copy Process ID", "Reveal Worktree in Finder"])
    }

    @Test func theSelectionFollowsItsPlaceThroughNewReadings() throws {
        let first = try pools("pools-full.json")
        let selection = try #require(SlotSelection.select("numbered:slot-2", in: first))
        // The same holder in a new reading: kept, and nothing said.
        let again = try edited("pools-full.json") { _ in }
        #expect(selection.following(again) == selection)
        // Another holder at the place: kept on the place, with the line that says the holder changed.
        let taken = try edited("pools-full.json", slot2 { slot in
            var holder = slot["holder"] as? [String: Any] ?? [:]
            holder["label"] = "S-141"
            var identity = holder["identity"] as? [String: Any] ?? [:]
            identity["pid"] = 90001
            holder["identity"] = identity
            slot["holder"] = holder
        })
        let moved = try #require(selection.following(taken))
        #expect(moved.key == "numbered:slot-2" && moved.holderChanged && moved.holder?.label == "S-141")
        let sidebar = try #require(moved.sidebar(resources: taken, inspector: nil))
        #expect(sidebar.holderChanged)
        // The details tell the holder that was selected from the one there now (S-126).
        #expect(moved.selected?.label == "S-140" && moved.holder?.label == "S-141")
        let detail = try #require(PlaceDetail.make(moved, resources: taken, inspector: nil))
        #expect(detail.messages.first == PlaceDetail.Message(text: "The holder changed since this place was selected.", role: .attention))
        #expect(detail.title == "S-141" && detail.facts.contains(MachineDetail.Fact(label: "When selected", value: "S-140")))
        let unchanged = try #require(PlaceDetail.make(selection, resources: first, inspector: nil))
        #expect(!unchanged.facts.contains { $0.label == "When selected" } && !unchanged.messages.contains { $0.role == .attention })
        // It stays said through the next reading of the same new holder, and the place released is a change too.
        #expect(moved.following(taken)?.holderChanged == true)
        let released = try edited("pools-partial.json") { _ in }
        let five = try #require(SlotSelection.select("numbered:slot-5", in: first))
        #expect(five.following(released)?.holderChanged == true && five.following(released)?.holder == nil)
        // The place gone from the reading: the selection clears.
        let gone = try edited("pools-full.json") { pools in pools.removeAll { $0["id"] as? String == "numbered" } }
        #expect(selection.following(gone) == nil && selection.following(nil) == nil && selection.following(.notObserved) == nil)
    }

    @Test func withNoSelectionTheCaptureIsTheOneScreenAndThereIsNoSwitch() async throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let state = try await read()
        let out = directory.appendingPathComponent("plain.png")
        try NativeCapture.write(PreviewOptions.parse(replay() + ["--capture", out.path]), service: state)
        let card = CardContent.service(state).showing(.overview)
        // Since S-116 this replay runs into the bottom margin at the default size, so a capture that names none grows to fit it
        // (B-09): it is the renderer's picture at that fitted size.
        #expect(try samePicture(Data(contentsOf: out), NativeCapture.png(card, size: NativeCapture.fitted(card))))
        // Selected, the same reading is another picture; the selection in the environment is what draws the sidebar.
        let selection = SlotSelection.select("numbered:slot-2", in: card.resources)
        #expect(try !samePicture(NativeCapture.png(card, selection: selection), NativeCapture.png(card)))
        #expect(Destination.offered.isEmpty)
        // A tile reads its selection by its key, so one place's ring is never another's.
        let tiles = SlotTile.contents(try #require(card.resources?.pools.first { $0.id == "numbered" }))
        #expect(tiles.filter { SlotTile.selected($0, selection) }.map(\.id) == ["slot-2"])
        #expect(!tiles.contains { SlotTile.selected($0, nil) })
    }

    @Test func selectTakesPoolColonSlotAndAnUnknownPlaceIsAUsageErrorThatStatesTheForm() async throws {
        let capture = ["--capture", "/tmp/s66.png"]
        #expect(try PreviewOptions.parse(replay() + capture + ["--select", "numbered:slot-2"]).select == "numbered:slot-2")
        #expect(try PreviewOptions.parse(replay() + capture).select == nil)
        for word in ["numbered", "numbered:", ":slot-2"] {
            #expect(throws: PreviewError.invalidSelection, Comment(rawValue: word)) { try PreviewOptions.parse(replay() + capture + ["--select", word]) }
        }
        #expect(throws: PreviewError.invalidSelection) { try PreviewOptions.parse(replay() + capture + ["--select"]) }
        // It selects for a capture of the one screen, from an observed source or the service.
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(replay() + ["--select", "numbered:slot-2"]) }
        let queues = replay().dropLast(2) + ["--destination", "queues"]
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(Array(queues) + capture + ["--select", "numbered:slot-2"]) }
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(["--fixture", "busy"] + capture + ["--select", "numbered:slot-2"]) }
        // A place the pools read do not hold fails the capture as a usage error, and nothing is written.
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let out = directory.appendingPathComponent("unknown.png")
        let state = try await read()
        #expect(throws: PreviewError.invalidSelection) {
            try NativeCapture.write(PreviewOptions.parse(replay() + ["--capture", out.path, "--select", "numbered:slot-9"]), service: state)
        }
        #expect(!FileManager.default.fileExists(atPath: out.path))
        #expect(SlotSelection.usage.contains("pool:slot") && SlotSelection.usage.contains("--select") && SlotSelection.usage.contains("numbered:slot-2"))
    }

    @Test func theDetailsWordsAndSpokenLabelsReadInFiveLanguages() throws {
        let keys = PlaceDetail.keys + [PlaceDetail.noJobKey, PlaceDetail.holderChangedKey]
        #expect(keys.allSatisfy { $0.hasPrefix("board.selection.") || $0.hasPrefix("inspector.selection.") } && Set(keys).count == keys.count)
        // The catalog rule (S-63): no key of the details is named for resting text.
        #expect(!keys.contains { key in ["help", "hover", "hint", "resting", "tooltip"].contains { key.lowercased().contains($0) } })
        let reading = try pools("pools-full.json")
        let selection = try #require(SlotSelection.select("numbered:slot-2", in: reading))
        for language in languages {
            for key in keys {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key, Comment(rawValue: language + " " + key))
            }
            // The two formats take one word each; the plural reads its count in both forms.
            for key in [PlaceDetail.tagKey, PlaceDetail.spokenKey] {
                #expect(ResourceText.named(key, "XYZ", language: language).contains("XYZ"), Comment(rawValue: language + " " + key))
            }
            let one = ResourceText.count(PlaceDetail.waitersKey, 1, language: language), two = ResourceText.count(PlaceDetail.waitersKey, 2, language: language)
            #expect(one.contains("1") && two.contains("2") && !one.contains("%"), Comment(rawValue: language))
            if language != "ja" { #expect(one.replacingOccurrences(of: "1", with: "2") != two, Comment(rawValue: language + " plural")) }
            // What VoiceOver says of the panel: its tag in the details' own words, the title, and each row as its label and value.
            let detail = try #require(PlaceDetail.make(selection, resources: reading, inspector: nil, language: language))
            let spoken = detail.spoken(language: language)
            #expect(spoken.hasPrefix(ResourceText.named(PlaceDetail.spokenKey, detail.tag, language: language)) && spoken.contains(detail.title),
                    Comment(rawValue: language + " " + spoken))
            #expect(detail.tag == ResourceText.named(PlaceDetail.tagKey, "02", language: language), Comment(rawValue: language))
            #expect(detail.facts.allSatisfy { MachineDetail.spoken($0) == $0.label + ", " + $0.value })
        }
        // Different words in different languages, where a language has its own.
        for key in [PlaceDetail.closeSpokenKey, PlaceDetail.freeKey, PlaceDetail.lastKnownKey, PlaceDetail.noJobKey, PlaceDetail.holderChangedKey] {
            let seen = Set(languages.map { PreviewStrings.bundle($0).localizedString(forKey: key, value: "MISSING", table: nil) })
            #expect(seen.count == 5, Comment(rawValue: key))
        }
    }

    @Test func rightGoesThroughThePoolsPlacesThenItsGhostsAndStopsAtTheEnd() {
        #expect(SlotSelection.move(.right, from: "numbered:slot-2", in: table) == "numbered:slot-3")
        #expect(SlotSelection.move(.right, from: "numbered:slot-6", in: table) == "numbered:ticket-a")
        #expect(SlotSelection.move(.right, from: "numbered:ticket-a", in: table) == "numbered:ticket-b")
        #expect(SlotSelection.move(.right, from: "numbered:ticket-b", in: table) == "numbered:ticket-b")
        // Left runs back the same way and stops at the first place: nothing wraps round.
        #expect(SlotSelection.move(.left, from: "numbered:ticket-a", in: table) == "numbered:slot-6")
        #expect(SlotSelection.move(.left, from: "numbered:slot-1", in: table) == "numbered:slot-1")
        // Right and Left keep to the pool: the gate pool's last place does not lead into another pool.
        #expect(SlotSelection.move(.right, from: "gate:slot-gate-2", in: table) == "gate:slot-gate-2")
    }

    @Test func downGoesToTheNearestPlaceInThePoolBelowAndUpComesBack() {
        #expect(SlotSelection.move(.down, from: "numbered:slot-5", in: table) == "gate:slot-gate-2")
        #expect(SlotSelection.move(.up, from: "gate:slot-gate-2", in: table) == "numbered:slot-5")
        #expect(SlotSelection.move(.down, from: "numbered:slot-2", in: table) == "gate:slot-gate-1")
        #expect(SlotSelection.move(.up, from: "gate:slot-gate-1", in: table) == "numbered:slot-2")
        // At the top and the bottom it stays.
        #expect(SlotSelection.move(.up, from: "numbered:slot-3", in: table) == "numbered:slot-3")
        #expect(SlotSelection.move(.down, from: "gate:slot-gate-1", in: table) == "gate:slot-gate-1")
        // Down and Up cross from one machine's pools to the next as they cross pools: a line below is a line below.
        let machines = grid([("numbered", 0, [("slot-1", 0), ("slot-2", 104)]), ("worker-numbered", 300, [("slot-1", 0), ("slot-2", 104)])])
        #expect(SlotSelection.move(.down, from: "numbered:slot-2", in: machines) == "worker-numbered:slot-2")
    }

    @Test func withWrappedLinesDownGoesToThePoolsSecondLineFirst() {
        let wrapped = grid([
            ("numbered", 0, [("slot-1", 0), ("slot-2", 104), ("slot-3", 208)]),
            ("numbered", 40, [("slot-4", 0), ("slot-5", 104)]),
            ("gate", 120, [("slot-gate-1", 0)]),
        ])
        #expect(SlotSelection.move(.down, from: "numbered:slot-2", in: wrapped) == "numbered:slot-5")
        #expect(SlotSelection.move(.down, from: "numbered:slot-5", in: wrapped) == "gate:slot-gate-1")
        #expect(SlotSelection.move(.up, from: "gate:slot-gate-1", in: wrapped) == "numbered:slot-4")
        // Down from the end of the longer line takes the nearest place on the shorter one.
        #expect(SlotSelection.move(.down, from: "numbered:slot-3", in: wrapped) == "numbered:slot-5")
        // Right runs on from the end of the first line to the start of the second: it is the pool's order.
        #expect(SlotSelection.move(.right, from: "numbered:slot-3", in: wrapped) == "numbered:slot-4")
    }

    @Test func withNoSelectionAnArrowSelectsTheFirstNumberedPlaceAndEscapeClears() {
        let gateFirst = grid([("gate", 0, [("slot-gate-1", 0)]), ("numbered", 80, [("slot-1", 0), ("slot-2", 104)])])
        for key in [SlotKey.left, .right, .up, .down] {
            #expect(SlotSelection.move(key, from: nil, in: gateFirst) == "numbered:slot-1")
            // A selection whose place has gone from the grid starts over the same way.
            #expect(SlotSelection.move(key, from: "numbered:slot-9", in: gateFirst) == "numbered:slot-1")
        }
        #expect(SlotSelection.move(.escape, from: "numbered:slot-2", in: gateFirst) == nil)
        #expect(SlotSelection.move(.escape, from: nil, in: gateFirst) == nil)
        #expect(SlotSelection.move(.right, from: nil, in: SlotGrid(cells: [])) == nil)
        // The window answers the four arrows and Escape, by their key codes, and no other key.
        #expect([123, 124, 125, 126, 53].map { SlotKey(keyCode: $0) } == [.left, .right, .down, .up, .escape])
        #expect(SlotKey(keyCode: 36) == nil && SlotKey(keyCode: 49) == nil && SlotKey(keyCode: 18) == nil)
    }

    @Test func theGridIsReadFromTheTilesAsTheyAreLaidOutAndAKeyedSelectionShowsWhatAClickDoes() async throws {
        let card = CardContent.service(try await read("pools-partial.json")).showing(.overview)
        for size in [CaptureSize.standard, CaptureSize(width: 1024, height: 768), CaptureSize(width: 760, height: 900)] {
            let laid = laidOut(card, size: size)
            let keys = laid.cells.map(\.key)
            // Every place of every pool, once each, in the pools' order, numbered first.
            #expect(Set(keys).count == keys.count && keys.first == "numbered:slot-1" && laid.headline == "numbered", Comment(rawValue: "\(size) \(keys)"))
            let numbered = try #require(card.resources?.headlinePool)
            #expect(Array(keys.prefix(ResourceRowsContent.places(numbered).count)) == ResourceRowsContent.places(numbered).map { "numbered:" + $0.id })
            // Right from slot-2 is slot-3 in the laid-out card too, and Down leaves the first line.
            let right = try #require(SlotSelection.move(.right, from: "numbered:slot-2", in: laid))
            #expect(right == "numbered:slot-3", Comment(rawValue: "\(size)"))
            let down = try #require(SlotSelection.move(.down, from: "numbered:slot-1", in: laid))
            #expect(try #require(laid.cell(down)).frame.minY > (try #require(laid.cell("numbered:slot-1"))).frame.minY, Comment(rawValue: "\(size) \(down)"))
            // A key's selection is the click's: the same place, the same sidebar.
            let keyed = SlotSelection.select(right, in: card.resources), clicked = SlotSelection.select("numbered:slot-3", in: card.resources)
            #expect(keyed != nil && keyed == clicked)
            #expect(keyed?.sidebar(resources: card.resources, inspector: card.inspector) == clicked?.sidebar(resources: card.resources, inspector: card.inspector))
            // With the sheet open the keys move over the same grid, the details follow, and Escape closes them and hands focus back to
            // the places (S-126).
            let open = try #require(keyed)
            #expect(laidOut(card, size: size, selection: open) == laid, Comment(rawValue: "\(size)"))
            let keyedDetail = PlaceDetail.make(open, resources: card.resources, inspector: card.inspector)
            #expect(keyedDetail != nil && keyedDetail == clicked.flatMap { PlaceDetail.make($0, resources: card.resources, inspector: card.inspector) })
            #expect(keyedDetail?.tag == "Slot 03")
            #expect(SlotSelection.move(.escape, from: right, in: laid) == nil && InspectorPresentation.focusAfterClose == .pools)
        }
        // The demonstration: the overview replay, dark, selected where Right from slot-2 leads, which rings slot-3.
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let out = directory.appendingPathComponent("select-right-of-slot-2.png")
        let state = try await read("pools-partial.json")
        let right = try #require(SlotSelection.move(.right, from: "numbered:slot-2", in: laidOut(card)))
        try NativeCapture.write(PreviewOptions.parse(replay("pools-partial.json") + ["--capture", out.path, "--appearance", "dark", "--select", right]), service: state)
        let data = try Data(contentsOf: out)
        Attachment.record(Attachment(data, named: "s70-select-right-of-slot-2-dark.png"))
        // A selection changes no layout (S-126); a capture that names no size is still drawn at the size it fits (B-09).
        let selected = SlotSelection.select("numbered:slot-3", in: card.resources)
        #expect(try samePicture(data, NativeCapture.png(card, appearance: .dark, size: NativeCapture.fitted(card, selection: selected), selection: selected)))
    }

    @Test func aGhostIsRingedWhenTheKeysRestOnItAndNoStringIsAdded() throws {
        let ghost = SlotTile.Ghost(kind: .ticket, id: "ticket-a", pool: "numbered", title: "orchard-ios S-12", symbol: "hourglass", status: "2m",
                                   spoken: "orchard-ios S-12, waiting", help: "")
        func png(_ keyed: String?) throws -> Data {
            let view = GhostTile(ghost: ghost).padding(8).environment(\.keyedGhost, keyed).environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let tiff = try #require(renderer.nsImage?.tiffRepresentation)
            return try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        }
        // Ringed only when the keys rest on that ghost, by its pool and its own name.
        let plain = try png(nil)
        #expect(try !samePicture(png("numbered:ticket-a"), plain))
        #expect(try samePicture(png("numbered:ticket-b"), plain) && samePicture(png("gate:ticket-a"), plain))
        // The keys add no words: a tile or a ghost says what it said before, and no key has a string of its own.
        for language in languages {
            for key in ["selection.move", "selection.keys", "selection.arrow", "slot.keyboard"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + key))
            }
        }
    }
}
