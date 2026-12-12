import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl
// The Studio and its devices are one track with block sections (S-49): one track per machine whose blocks are its pools
// in a stable order, allowances as notes and never blocks, the devices on a branch beneath the track at every width, and
// an unread machine's track drawn broken with no free tile. Read on the track the card is drawn from, and on the
// picture only for where the devices are.
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func fixture(_ name: String) throws -> Data { try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name)) }
private func pools(_ data: Data, failure: String? = nil) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(data), failure: failure, ageSeconds: failure == nil ? nil : 40)
}
private func pools(_ name: String) throws -> ResourceRowsContent { try pools(try fixture(name)) }
private func devices(_ name: String) throws -> PhysicalDeviceContent {
    PhysicalDeviceContent(try DeviceReport.decode(try fixture(name)), failure: nil, ageSeconds: nil)
}
/// The same report with its pools listed in another order.
private func reordered(_ name: String, _ order: ([Any]) -> [Any]) throws -> Data {
    var object = try #require(try JSONSerialization.jsonObject(with: try fixture(name)) as? [String: Any])
    object["pools"] = order(try #require(object["pools"] as? [Any]))
    return try JSONSerialization.data(withJSONObject: object)
}
/// The overview as the service route draws it, with these pools and devices.
@MainActor private func overview(_ resources: ResourceRowsContent, devices: PhysicalDeviceContent?) -> CardContent {
    var content = CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                               resources: ResourceReading(resources: resources, queues: .notObserved)))).showing(.overview)
    content.devices = devices
    return content
}
/// A picture read from its own bytes.
private struct Picture {
    private let bitmap: NSBitmapImageRep
    private let data: UnsafeMutablePointer<UInt8>
    private let width: Int, height: Int, stride: Int, samples: Int

    init(_ png: Data) throws {
        bitmap = try #require(NSBitmapImageRep(data: png))
        try #require(bitmap.bitsPerSample == 8 && bitmap.samplesPerPixel >= 3 && !bitmap.isPlanar)
        data = try #require(bitmap.bitmapData)
        width = bitmap.pixelsWide
        height = bitmap.pixelsHigh
        stride = bitmap.bytesPerRow
        samples = bitmap.samplesPerPixel
    }
    /// The first and last column and row at which two pictures of one size differ.
    func difference(from other: Picture) throws -> (left: Int, top: Int, right: Int, bottom: Int)? {
        try #require(width == other.width && height == other.height)
        defer { withExtendedLifetime((bitmap, other.bitmap)) {} }
        var left = width, top = height, right = -1, bottom = -1
        for y in 0..<height {
            let firstRow = data + y * stride, secondRow = other.data + y * other.stride
            if samples == other.samples, memcmp(firstRow, secondRow, width * samples) == 0 { continue }
            for x in 0..<width {
                let first = firstRow + x * samples, second = secondRow + x * other.samples
                if abs(Int(first[0]) - Int(second[0])) > 6 || abs(Int(first[1]) - Int(second[1])) > 6 || abs(Int(first[2]) - Int(second[2])) > 6 {
                    left = min(left, x); top = min(top, y); right = max(right, x); bottom = max(bottom, y)
                }
            }
        }
        return right < 0 ? nil : (left, top, right, bottom)
    }
    /// The lowest row with a pixel of this colour, within one step.
    func lowest(_ colour: Palette.Value) -> Int? {
        defer { withExtendedLifetime(bitmap) {} }
        let red = Int((colour.red * 255).rounded()), green = Int((colour.green * 255).rounded()), blue = Int((colour.blue * 255).rounded())
        for y in (0..<height).reversed() {
            let row = data + y * stride
            for x in 0..<width {
                let pixel = row + x * samples
                if abs(Int(pixel[0]) - red) <= 1 && abs(Int(pixel[1]) - green) <= 1 && abs(Int(pixel[2]) - blue) <= 1 { return y }
            }
        }
        return nil
    }
}

@Suite @MainActor struct MachineTrackTests {
    static let blockOrder = ["numbered", "gate", "ui", "interactive", "ui-gate-macos", "ui-gate-ios"]

    @Test func theFullReportIsOneStudioTrackWhoseBlocksAreItsPoolsInOrder() throws {
        let resources = try pools("pools-full.json")
        let tracks = MachineTrack.tracks(overview(resources, devices: try devices("devices-mixed.json")))
        try #require(tracks.count == 1)
        let studio = tracks[0]
        #expect(studio.id == MachineTrack.studioID && studio.name() == "Mac Studio" && !studio.broken)
        // The numbered pool first, then the pools the app knows in the order it learnt of them.
        #expect(studio.blocks.map(\.id) == Self.blockOrder, Comment(rawValue: "\(studio.blocks.map(\.id))"))
        #expect(studio.blocks.first?.pool.poolClass == "numbered")
        // Every pool of places is a block, once: none is left off the track and none is drawn twice.
        let placed = resources.pools.filter { !MachineTrack.isAllowance($0) }
        #expect(Set(studio.blocks.map(\.id)) == Set(placed.map(\.id)) && studio.blocks.count == placed.count)
        // What the blocks are drawn from is the same read, in the track's order: its state, age and headline are the read's own.
        #expect(studio.drawn.pools.map(\.id) == Self.blockOrder && studio.drawn.state == resources.state && studio.drawn.headline == resources.headline)
        // The partial fixture lists the same pools, so it draws the same track.
        #expect(MachineTrack.studio(try pools("pools-partial.json"), devices: nil).blocks.map(\.id) == Self.blockOrder)
        // No pools shown, no track: a panel's host card draws none.
        var bare = overview(resources, devices: nil)
        bare.resources = nil
        #expect(MachineTrack.tracks(bare).isEmpty)
    }

    @Test func theOrderIsTheSameWhenTheReportListsItsPoolsInAnotherOrder() throws {
        let listed = MachineTrack.studio(try pools("pools-full.json"), devices: nil)
        let orders: [([Any]) -> [Any]] = [{ $0.reversed() }, { Array($0.dropFirst(3) + $0.prefix(3)) }, { pools in stride(from: 1, to: pools.count, by: 2).map { pools[$0] } + stride(from: 0, to: pools.count, by: 2).map { pools[$0] } }]
        for (index, order) in orders.enumerated() {
            let data = try reordered("pools-full.json", order)
            let other = try pools(data)
            #expect(other.pools.map(\.id) != listed.source.pools.map(\.id), Comment(rawValue: "order \(index) lists the pools differently"))
            let track = MachineTrack.studio(other, devices: nil)
            #expect(track.blocks.map(\.id) == listed.blocks.map(\.id) && track.allowances.map(\.id) == listed.allowances.map(\.id),
                    Comment(rawValue: "order \(index): \(track.blocks.map(\.id))"))
            // Each block keeps its places' ids, whichever order the pools came in.
            #expect(track.blocks.map { $0.places.map(\.id) } == listed.blocks.map { $0.places.map(\.id) })
            // Two reads of one report give one track: order and ids hold from read to read.
            #expect(MachineTrack.studio(try pools(data), devices: nil) == track)
        }
        // A pool the app has no name for goes after those it knows, by its id, and the numbered pool stays first wherever it is listed.
        var resources = try pools("pools-full.json")
        let gate = try #require(resources.pools.first { $0.id == "gate" })
        func renamed(_ id: String) -> ResourceRowsContent.Pool {
            ResourceRowsContent.Pool(id: id, poolClass: "reserved", claimKind: gate.claimKind, owner: gate.owner, state: gate.state, capacity: gate.capacity,
                                     capacityOrigin: gate.capacityOrigin, held: gate.held, unknown: gate.unknown, free: gate.free, claims: [], slots: [],
                                     members: [], waitsRecorded: gate.waitsRecorded, waiting: gate.waiting)
        }
        resources.pools = [renamed("zeta"), renamed("alpha")] + resources.pools.reversed()
        #expect(MachineTrack.studio(resources, devices: nil).blocks.map(\.id) == Self.blockOrder + ["alpha", "zeta"])
        // Where a report lists two pools of the numbered class, the one the headline counts leads the track, so the headline
        // drawn beside it is the read's own.
        resources = try pools("pools-full.json")
        resources.pools = [renamed("zeta"), renamed("alpha")].map { pool in
            ResourceRowsContent.Pool(id: pool.id, poolClass: "numbered", claimKind: pool.claimKind, owner: pool.owner, state: pool.state, capacity: pool.capacity,
                                     capacityOrigin: pool.capacityOrigin, held: pool.held, unknown: pool.unknown, free: pool.free, claims: [], slots: [],
                                     members: [], waitsRecorded: pool.waitsRecorded, waiting: pool.waiting)
        } + resources.pools
        let two = MachineTrack.studio(resources, devices: nil)
        #expect(two.blocks.first?.id == "zeta" && two.drawn.headline == resources.headline, Comment(rawValue: "\(two.blocks.map(\.id))"))
    }

    @Test func anAllowanceIsNotABlockAndDevicesAreOnlyOnTheBranchUnderTheirHost() async throws {
        let resources = try pools("pools-full.json"), mixed = try devices("devices-mixed.json")
        let studio = MachineTrack.studio(resources, devices: mixed)
        // The two allowances are notes on the track, in the same order, and neither is among the blocks or drawn as one.
        #expect(studio.allowances.map(\.id) == ["render", "gate-render"])
        #expect(!studio.blocks.contains { MachineTrack.isAllowance($0.pool) } && !studio.drawn.pools.contains(where: MachineTrack.isAllowance))
        for pool in studio.allowances {
            let note = MachineTrack.note(pool)
            #expect(!note.contains("\n") && note.hasPrefix(ResourceText.pool(pool.id)), Comment(rawValue: note))
            #expect(ResourceRowsContent.places(pool).isEmpty)
        }
        // The devices are the branch's, each as S-48's glyph, and no block holds one.
        let branch = try #require(studio.branch)
        #expect(branch.ids == mixed.devices.map(\.id) && branch.glyphs == mixed.devices.map(PhysicalDeviceRows.glyph))
        let places = Set(studio.blocks.flatMap { $0.places.map(\.id) })
        #expect(places.isDisjoint(with: branch.ids) && Set(studio.blocks.map(\.id)).isDisjoint(with: branch.ids))
        // With no device section the track has no branch.
        #expect(MachineTrack.studio(resources, devices: nil).branch == nil)
        // In the picture, at every width: the device section is drawn below the last held tile, and wide it is in the track's
        // column, never in the host's beside it.
        let content = overview(resources, devices: mixed)
        var bare = content
        bare.devices = nil
        let held = try #require(Palette.held.value(in: .dark))
        for size in [CaptureSize(width: 1100, height: 1400), CaptureSize(width: 760, height: 1400)] {
            let with = try NativeCapture.png(content, appearance: .dark, size: size), without = try NativeCapture.png(bare, appearance: .dark, size: size)
            Attachment.record(Attachment(with, named: "track-\(size.width)x\(size.height)-dark.png"))
            let drawn = try Picture(with), empty = try Picture(without)
            let shown = try #require(try drawn.difference(from: empty))
            let lowestTile = try #require(empty.lowest(held))
            #expect(shown.top > lowestTile, Comment(rawValue: "\(size.width): devices from \(shown.top), tiles to \(lowestTile)"))
            if CardLayout.sizeClass(width: size.size.width) == .wide {
                let trackColumn = Int(CardLayout.margin + CardLayout(size: size.size).hostColumn + CardLayout.gap)
                #expect(shown.left >= trackColumn - 1, Comment(rawValue: "wide: devices from x \(shown.left), track column from \(trackColumn)"))
            }
        }
    }

    @Test func anUnreadPoolsSourceGivesABrokenTrackWithTheUnknownWordsAndNoFreeTile() throws {
        let unread: [(String, ResourceRowsContent)] = [
            ("not observed", .notObserved), ("failed", ResourceRowsContent(nil, failure: "adapterFailed", ageSeconds: nil)),
            ("unavailable", try pools("pools-unavailable.json")),
        ]
        for (name, resources) in unread {
            let track = MachineTrack.studio(resources, devices: nil)
            #expect(track.broken, Comment(rawValue: name))
            #expect(!track.blocks.contains { $0.places.contains { $0.state == .free } }, Comment(rawValue: name))
            #expect(!track.blocks.contains { $0.tiles().contains { $0.state == .free } }, Comment(rawValue: name))
            for language in languages {
                let words = PreviewStrings.text(MachineTrack.brokenKey, language: language)
                #expect(track.spoken(language: language).contains(words), Comment(rawValue: "\(name) \(language)"))
            }
            #expect(MachineTrack.brokenSymbol == ResourceRows.unknownSymbol)
        }
        // Its configured pools still stand on the broken track, every place of them unread.
        let unavailable = MachineTrack.studio(try pools("pools-unavailable.json"), devices: nil)
        #expect(unavailable.blocks.map(\.id) == Self.blockOrder && unavailable.blocks.allSatisfy { $0.places.allSatisfy { $0.state == .unread } })
        // A read kept after a failed one is shown, marked, and is not broken; it still has no free tile. A current read is whole.
        let kept = MachineTrack.studio(try pools(try fixture("pools-full.json"), failure: "adapterFailed"), devices: nil)
        #expect(!kept.broken && !kept.blocks.contains { $0.places.contains { $0.state == .free } })
        let full = MachineTrack.studio(try pools("pools-full.json"), devices: nil)
        #expect(!full.broken && !full.spoken().contains(PreviewStrings.text(MachineTrack.brokenKey)))
    }

    @Test func aBlocksTilesCarryTheSamePlaceIDsAsTheOwnersSlots() throws {
        for name in ["pools-full.json", "pools-partial.json", "pools-unavailable.json"] {
            let resources = try pools(name)
            let track = MachineTrack.studio(resources, devices: nil)
            for block in track.blocks {
                let pool = try #require(resources.pools.first { $0.id == block.id })
                let ids = ResourceRowsContent.places(pool).map(\.id)
                #expect(block.places.map(\.id) == ids && block.tiles().map(\.id) == ids, Comment(rawValue: "\(name) \(block.id)"))
                #expect(block.tiles().allSatisfy { $0.pool == block.id }, Comment(rawValue: "\(name) \(block.id)"))
            }
        }
    }

    @Test func trackBlockAndBranchLabelsExistInEveryLanguage() throws {
        let track = MachineTrack.studio(try pools("pools-full.json"), devices: try devices("devices-mixed.json"))
        let branch = try #require(track.branch)
        for key in ["tracks.track", "tracks.block", "tracks.branch", MachineTrack.brokenKey] {
            var seen = Set<String>()
            for language in languages {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key, Comment(rawValue: "\(language) \(key)"))
                #expect(key == MachineTrack.brokenKey || value.contains("%@"), Comment(rawValue: "\(language) \(key) \(value)"))
                seen.insert(value)
            }
            #expect(seen.count > 1, Comment(rawValue: "\(key) is translated"))
        }
        for language in languages {
            let name = track.name(language: language)
            #expect(track.label(language: language).contains(name), Comment(rawValue: language))
            #expect(branch.spoken(host: name, language: language).contains(name), Comment(rawValue: language))
            let block = try #require(track.blocks.first)
            #expect(block.spoken(language: language).contains(ResourceText.pool(block.id, language: language)), Comment(rawValue: language))
            // The track is spoken as its label and then each block in order.
            #expect(track.spoken(language: language) == ([track.label(language: language)] + track.blocks.map { $0.spoken(language: language) }).joined(separator: ", "))
        }
    }
}
