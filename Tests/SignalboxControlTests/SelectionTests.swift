import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SignalboxControl

// Selecting a slot (S-66): a place is selected by its key, `pool:slot`, the inspector opens as a trailing sidebar on the job
// whose held slots hold that key, and the selection follows its place through new readings until the place is gone.

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func fixture(_ name: String) -> String { repository.appendingPathComponent("Tests/Fixtures/" + name).path }
/// The overview replay, less its capture, with these pools in front.
private func replay(_ pools: String = "pools-full.json") -> [String] {
    ["--observe-snapshot", fixture("studio-full.json"), "--pools-snapshot", fixture(pools), "--queues-snapshot", fixture("queues-mixed.json"),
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

    @Test func aSelectCaptureDrawsTheSidebarAndRingsThatTile() async throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let state = try await read("pools-partial.json")
        func capture(_ name: String, _ options: [String]) throws -> Capture {
            let out = directory.appendingPathComponent(name)
            try NativeCapture.write(PreviewOptions.parse(replay("pools-partial.json") + ["--capture", out.path, "--appearance", "dark"] + options), service: state)
            let data = try Data(contentsOf: out)
            Attachment.record(Attachment(data, named: "s66-" + name))
            return try Capture(data)
        }
        let plain = try capture("plain.png", []), selected = try capture("select-slot-2.png", ["--select", "numbered:slot-2"])
        let held = try #require(Palette.held.value(in: .dark)), ring = try #require(Palette.text.value(in: .dark))
        let hairline = try #require(Palette.hairline.value(in: .dark))
        // The numbered pool's first line of held tiles: slot-1 to slot-4 and slot-6, with slot-5 free between them.
        // In reading order the first two held tiles are slot-1 and slot-2, however the narrower pools wrap.
        let tiles = try selected.tiles(held)
        let top = try #require(tiles.map(\.top).min())
        let line = tiles.filter { abs($0.top - top) <= 1 }.sorted { $0.left < $1.left }
        try #require(line.count >= 2, Comment(rawValue: "\(line.count) tiles on the first line"))
        /// How many pixels of the row just above a tile are the ring's colour, across the tile's width.
        func ringed(_ capture: Capture, _ tile: Capture.Patch) throws -> Int {
            try (tile.left...tile.right).filter { x in try (2...4).contains { Capture.steps(try capture.colour(x, tile.top - $0), ring) <= 40 } }.count
        }
        // Slot-2's tile, the second, is ringed and no other.
        #expect(try ringed(selected, line[1]) * 10 >= line[1].wide * 8)
        for tile in tiles where tile.left != line[1].left || tile.top != line[1].top {
            #expect(try ringed(selected, tile) * 10 < tile.wide * 2, Comment(rawValue: "tile at \(tile.left),\(tile.top)"))
        }
        // The sidebar stands at the card's trailing edge, parted from the pools by a rule in the hairline role.
        let rule = Int(CaptureSize.standard.size.width - CardLayout.margin - InspectorView.width)
        func ruled(_ capture: Capture) throws -> Bool {
            try (rule - 3...rule + 3).contains { x in
                var run = 0, longest = 0
                for y in 0..<capture.height { run = Capture.steps(try capture.colour(x, y), hairline) <= 2 ? run + 1 : 0; longest = max(longest, run) }
                return longest >= 40
            }
        }
        #expect(try ruled(selected) && !ruled(plain))
        // The plain capture rings nothing.
        let plainLine = try plain.tiles(held).filter { abs($0.top - top) <= 3 }
        for tile in plainLine { #expect(try ringed(plain, tile) * 10 < tile.wide * 2) }
    }

    @Test func aPlaceWithNoJobAFreePlaceAndAnUnreadPlaceEachSayTheirOwnWords() throws {
        // A held place no job names: its own facts, and the line that says no job is linked.
        let full = try pools("pools-full.json")
        let lonely = try #require(SlotSelection.select("numbered:slot-2", in: full)?.sidebar(resources: full, inspector: nil))
        #expect(lonely.kind == .noJob && lonely.jobs.isEmpty && lonely.facts?.contains("slot-2") == true)
        let facts = try #require(lonely.facts)
        #expect(InspectorView.lines(lonely) == ["No job is linked to this place.", facts])
        // An unconfirmed place no job names is a held place for this: its facts, and no job.
        let unconfirmed = try #require(SlotSelection.select("ui-gate-ios:ios-6", in: full)?.sidebar(resources: full, inspector: nil))
        #expect(unconfirmed.kind == .noJob && unconfirmed.state == .unconfirmed)
        // A free place says free.
        let partial = try pools("pools-partial.json")
        let free = try #require(SlotSelection.select("numbered:slot-5", in: partial)?.sidebar(resources: partial, inspector: nil))
        #expect(free.kind == .free && InspectorView.lines(free).first == "Free" && free.holderChanged == false)
        // An unread place says unread, with why.
        // Slot-5 of the partial pools, listed with no claim, where nothing current says how many places are free.
        let p = try #require(partial.pools.first { $0.id == "numbered" })
        let numbered = ResourceRowsContent.Pool(id: p.id, poolClass: p.poolClass, claimKind: p.claimKind, owner: p.owner, state: "unknown",
                                                capacity: p.capacity, capacityOrigin: p.capacityOrigin, held: p.held, unknown: p.unknown, free: nil,
                                                claims: p.claims, slots: p.slots, members: p.members, waitsRecorded: p.waitsRecorded, waiting: nil)
        let unread = ResourceRowsContent(state: "unknown", reason: "adapterFailed", lastKnown: false, ageSeconds: nil, pools: [numbered])
        let place = try #require(ResourceRowsContent.places(numbered).first { $0.id == "slot-5" })
        try #require(place.state == .unread)
        let shown = try #require(SlotSelection.select("numbered:" + place.id, in: unread)?.sidebar(resources: unread, inspector: nil))
        #expect(shown.kind == .unread && InspectorView.lines(shown).first == "Not read")
        // Each is drawn: the sidebar is never empty.
        for sidebar in [lonely, free, shown] {
            let renderer = ImageRenderer(content: InspectorView(sidebar: sidebar).frame(width: InspectorView.width).environment(\.colorScheme, .dark))
            renderer.scale = 1
            let png = try NativeCapture.encode(renderer.nsImage)
            #expect(try Capture(png).height > 60, Comment(rawValue: sidebar.kind.rawValue))
        }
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
        #expect(sidebar.holderChanged && InspectorView.lines(sidebar).first == "The holder changed since this place was selected.")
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
        #expect(try samePicture(Data(contentsOf: out), NativeCapture.png(card)))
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

    @Test func theSidebarsWordsReadInFiveLanguages() {
        let keys = ["inspector.selection.noJob", "inspector.selection.holderChanged", "inspector.selection.close"]
        for key in keys {
            var seen: Set<String> = []
            for language in languages {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key && !value.contains("%"), Comment(rawValue: language + " " + key))
                seen.insert(value)
            }
            #expect(seen.count == 5, Comment(rawValue: key))
        }
    }
}
