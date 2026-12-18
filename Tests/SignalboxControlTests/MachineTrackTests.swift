import AppKit
import Foundation
import SignalboxCore
import SwiftUI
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
    /// The lowest row with a pixel of this colour, within one step, at or right of a column.
    func lowest(_ colour: Palette.Value, from left: Int = 0) -> Int? {
        defer { withExtendedLifetime(bitmap) {} }
        let red = Int((colour.red * 255).rounded()), green = Int((colour.green * 255).rounded()), blue = Int((colour.blue * 255).rounded())
        for y in (0..<height).reversed() {
            let row = data + y * stride
            for x in max(0, left)..<width {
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
            // Wide, the other pools' meters stand in the host's column (S-119): the devices are below what is held in the track's.
            let wide = CardLayout.sizeClass(width: size.size.width) == .wide
            let trackColumn = Int(CardLayout.margin + CardLayout(size: size.size).hostColumn + CardLayout.gap)
            let lowestTile = try #require(empty.lowest(held, from: wide ? trackColumn : 0) ?? empty.lowest(held))
            #expect(shown.top > lowestTile, Comment(rawValue: "\(size.width): devices from \(shown.top), tiles to \(lowestTile)"))
            if wide {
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

    // MARK: Other resources (S-119)

    /// A pool of places for the other-resources tests: these claims held, in these slots, with this capacity, read now.
    private func place(_ id: String, poolClass: String = "reserved", held: [String], idle: [String] = [], capacity: Int?,
                       claimKind: String = "physical", waiting: Int? = 0, recorded: Bool = true) -> ResourceRowsContent.Pool {
        let claims = held.map { ResourceRowsContent.Claim(id: $0, lease: "occupied", label: "verify-app.sh " + $0, liveness: "live", ageSeconds: 60,
                                                          workload: nil, reason: nil, exclusive: false, processID: nil, runnerPID: nil) }
        return ResourceRowsContent.Pool(id: id, poolClass: poolClass, claimKind: claimKind, owner: "build-lease", state: "available", capacity: capacity,
                                        capacityOrigin: "configuration", held: held.count, unknown: 0,
                                        free: capacity.map { _ in idle.count }, claims: claims, slots: held + idle, members: [],
                                        waitsRecorded: recorded, waiting: recorded ? waiting : nil)
    }
    private func shown(_ pools: [ResourceRowsContent.Pool], lastKnown: Bool = false) -> ResourceRowsContent {
        ResourceRowsContent(state: lastKnown ? "unknown" : "observed", reason: lastKnown ? "adapterFailed" : nil, lastKnown: lastKnown,
                            ageSeconds: lastKnown ? 40 : nil, pools: pools)
    }
    /// The block as the board draws it, on the surface, at the host column's width.
    private func meters(_ content: ResourceRowsContent, appearance: CaptureAppearance = .dark, selection: SlotSelection? = nil) throws -> Data {
        let view = ResourceMetersView(content: content).frame(width: CardLayout().hostColumn).background(Palette.surface.color)
            .environment(\.slotSelection, selection).environment(\.colorScheme, appearance == .dark ? .dark : .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
        return try encoded.get()
    }
    /// The meters' segments in a picture of the block, one line of them per row: each a small patch of one colour, nine high.
    private func segments(_ capture: Capture, _ colours: [Palette.Value]) throws -> [[Capture.Patch]] {
        let found = try colours.flatMap { try capture.patches($0) }
            .filter { (7...10).contains($0.high) && (3...Int(ResourceMeters.segmentWidth) + 1).contains($0.wide) }
        var lines: [[Capture.Patch]] = []
        for patch in found.sorted(by: { ($0.top, $0.left) < ($1.top, $1.left) }) {
            if let last = lines.indices.last, abs(lines[last][0].top - patch.top) <= 1 { lines[last].append(patch) } else { lines.append([patch]) }
        }
        return lines.map { $0.sorted { $0.left < $1.left } }
    }
    /// The first and last column, in a band of rows, at which anything is drawn on the surface.
    private func inked(_ capture: Capture, rows: ClosedRange<Int>, from: Int = 0, to: Int? = nil) throws -> (left: Int, right: Int)? {
        let read = try capture.sRGBReader(), surface = try #require(Palette.surface.value(in: .dark))
        var left: Int?, right: Int?
        for x in from..<(to ?? capture.width) {
            for y in rows where y >= 0 && y < capture.height {
                if Capture.steps(try read(x, y), surface) > 60 { left = left ?? x; right = x; break }
            }
        }
        guard let left, let right else { return nil }
        return (left, right)
    }

    @Test func aNumberedHoldBesideAReservedHoldIsStillOneNumberedHold() throws {
        // One job holds a numbered place and a landing gate: the headline counts the numbered hold once, over the numbered cap.
        let numbered = place("numbered", poolClass: "numbered", held: ["slot-1"], idle: ["slot-2", "slot-3", "slot-4", "slot-5", "slot-6"], capacity: 6)
        let gate = place("gate", held: ["slot-gate-1"], idle: ["slot-gate-2"], capacity: 2)
        let both = shown([gate, numbered]), alone = shown([numbered])
        #expect(both.headline.occupied == 1 && both.headline.capacity == 6 && both.headline == alone.headline)
        #expect(ResourceRows.headline(both) == ResourceRows.headline(alone) && !ResourceRows.atCapacity(both))
        // The gate is its own row with its own count; the numbered pool is never a row of its own here.
        let rows = ResourceMeters(both).rows
        #expect(rows.map(\.id) == ["gate"] && rows[0].count == "1 / 2" && rows[0].counted)
        #expect(rows[0].segments.map(\.state) == [.held, .free] && rows[0].segments.map(\.key) == ["gate:slot-gate-1", "gate:slot-gate-2"])
        #expect(ResourceMeters(alone).rows.isEmpty && ResourceMeters(alone).empty == "No other resources")
        // A full gate beside a numbered pool with room does not make the board say "At capacity".
        let fullGate = place("gate", held: ["slot-gate-1", "slot-gate-2"], capacity: 2)
        #expect(!ResourceRows.atCapacity(shown([numbered, fullGate])) && shown([numbered, fullGate]).headline == alone.headline)
        #expect(ResourceMeters(shown([numbered, fullGate])).rows.first?.full == true)
    }

    @Test func reorderedPoolsKeepTheirRowsAndTheirMetersAndCountsInOneColumn() throws {
        // The full report and a pool this app has no name for: gate, UI, interactive, the two allowances, the Mac and simulator
        // gates, and "zeta-farm" with one of three places held.
        func withUnfamiliar(_ data: Data) throws -> ResourceRowsContent {
            var content = try pools(data)
            content.pools.insert(place("zeta-farm", held: ["farm-1"], idle: ["farm-2", "farm-3"], capacity: 3), at: 2)
            return content
        }
        let listed = try withUnfamiliar(try fixture("pools-full.json"))
        let expected = ["gate", "ui", "interactive", "ui-gate-macos", "ui-gate-ios", "zeta-farm"]
        let first = ResourceMeters(listed)
        #expect(first.rows.map(\.id) == expected, Comment(rawValue: "\(first.rows.map(\.id))"))
        #expect(first.rows.map(\.name) == ["Landing checks", "UI builds", "Interactive builds", "Mac UI tests", "Simulators", "zeta-farm"])
        #expect(first.rows.map(\.count) == ["2 / 2", "1 / 1", "1 / 1", "1 / 1", "6 / 6", "1 / 3"])
        let picture = try meters(listed)
        Attachment.record(Attachment(picture, named: "s119-meters-full-dark.png"))
        let orders: [([Any]) -> [Any]] = [{ $0.reversed() }, { Array($0.dropFirst(3) + $0.prefix(3)) }]
        for (index, order) in orders.enumerated() {
            let other = try withUnfamiliar(try reordered("pools-full.json", order))
            #expect(other.pools.map(\.id) != listed.pools.map(\.id))
            // The same rows, the same segments and the same picture, whatever order the report listed its pools in.
            #expect(ResourceMeters(other) == first, Comment(rawValue: "order \(index)"))
            #expect(try samePicture(meters(other), picture), Comment(rawValue: "order \(index)"))
        }
        // In the picture: every row's first segment stands in one column, and every count ends at one edge.
        let capture = try Capture(picture)
        let colours = try [Palette.held, .unconfirmed, .freeEdge].map { try #require($0.value(in: .dark)) }
        let lines = try segments(capture, colours)
        #expect(lines.map(\.count) == [2, 1, 1, 1, 6, 3], Comment(rawValue: "\(lines.map(\.count))"))
        let starts = Set(lines.map { $0[0].left })
        #expect(starts.count == 1, Comment(rawValue: "meters start at \(starts.sorted())"))
        let meterEnd = try #require(starts.first) + Int(ResourceMeters.width)
        let ends = try lines.map { line in try #require(try inked(capture, rows: (line[0].top - 4)...(line[0].bottom + 4), from: meterEnd)).right }
        #expect((ends.max() ?? 0) - (ends.min() ?? 0) <= 2, Comment(rawValue: "counts end at \(ends)"))
        // The names start at the margin, the counts end at the column's edge, and nothing reaches past it.
        let names = try lines.map { line in try #require(try inked(capture, rows: (line[0].top - 4)...(line[0].bottom + 4), to: 60)).left }
        #expect(names.allSatisfy { $0 <= 3 } && ends.allSatisfy { $0 >= capture.width - 4 && $0 < capture.width }, Comment(rawValue: "\(names) \(ends)"))
        // Each segment is the study's: 17 by 9, 4 apart, and the unfamiliar pool's two free places in the free fill.
        let simulators = lines[4]
        #expect(simulators.allSatisfy { $0.wide == 17 && $0.high == 9 } && zip(simulators, simulators.dropFirst()).allSatisfy { $1.left - $0.right - 1 == 4 },
                Comment(rawValue: "\(simulators)"))
        let free = try capture.patches(colours[2]).filter { $0.high == 9 && $0.wide == 17 }
        #expect(free.count == 2, Comment(rawValue: "\(free)"))
        // A meter of more places than fit the column narrows its segments and its gaps and keeps to it.
        #expect(ResourceMeters.segments(6) == (17, 4) && ResourceMeters.segments(12).width * 12 + 2 * 11 <= ResourceMeters.width + 0.001)
        #expect(ResourceMeters.segments(12).gap == 2)
    }

    @Test func unknownCapacityDrawsNoFreeSegmentAndAFullPoolReadsFullAndOpensItsHoldersAndWaits() throws {
        // Not read: every configured pool keeps its row and says so, with no segment at all.
        let unavailable = ResourceMeters(try pools("pools-unavailable.json"))
        #expect(unavailable.rows.map(\.id) == ["gate", "ui", "interactive", "ui-gate-macos", "ui-gate-ios"])
        #expect(unavailable.rows.allSatisfy { !$0.counted && $0.segments.isEmpty && $0.count == "Not read" }, Comment(rawValue: "\(unavailable.rows.map(\.count))"))
        // Read, but its capacity unknown: its holder is no figure, and no free segment is made up for it.
        let uncapped = ResourceMeters(shown([place("gate", held: ["slot-gate-1"], idle: ["slot-gate-2"], capacity: nil)]))
        let row = try #require(uncapped.rows.first)
        #expect(!row.counted && row.count == "Capacity unknown" && !row.segments.contains { $0.state == .free })
        #expect(!row.spoken.contains("free"), Comment(rawValue: row.spoken))
        // Nothing observed at all: one line that says so.
        #expect(ResourceMeters(.notObserved).rows.isEmpty && ResourceMeters(.notObserved).empty == "Not read")
        // Kept as last known: the figures stay, marked, and an idle place is never drawn free.
        let kept = ResourceMeters(try pools(try fixture("pools-full.json"), failure: "adapterFailed"))
        #expect(kept.rows.map(\.count) == ["2 / 2", "1 / 1", "1 / 1", "1 / 1", "6 / 6"] && kept.rows.allSatisfy { $0.spoken.contains("Last known") })
        #expect(!kept.rows.contains { $0.segments.contains { $0.state == .free } } && !kept.rows.contains(where: \.full))
        // Drawn: the unread block has no segment of any colour.
        let blank = try Capture(meters(try pools("pools-unavailable.json")))
        let colours = try [Palette.held, .unconfirmed, .freeEdge].map { try #require($0.value(in: .dark)) }
        #expect(try segments(blank, colours).isEmpty)

        // A known full pool: the landing gate, both its places held by live holders, reads full.
        let resources = try pools("pools-full.json")
        let queues = QueuesContent(pools: try PoolReport.decode(try fixture("pools-full.json")), poolFailure: nil, poolAgeSeconds: nil, runners: [])
        let gate = try #require(ResourceMeters(resources).rows.first { $0.id == "gate" })
        #expect(gate.full && gate.count == "2 / 2" && gate.segments.allSatisfy { $0.state == .held })
        #expect(gate.spoken == "Landing checks, 2 of 2 in use, Full, 1 waiting", Comment(rawValue: gate.spoken))
        // It opens its holders, by their places' own ids, and the ticket waiting for it, in the owner's order.
        let detail = ResourceMeters.detail(gate.pool, in: resources, waits: queues.waits)
        #expect(detail.title == "Landing checks" && detail.count == "2 / 2")
        #expect(detail.tiles.map(\.id) == ["slot-gate-86593", "slot-gate-86594"] && detail.tiles.allSatisfy { $0.state == .held && $0.title != nil })
        #expect(detail.ghosts.map(\.id) == ["1796760778-0086611"] && detail.ghosts.allSatisfy { $0.kind == .ticket })
        // And the allowance its second place uses, in one line.
        #expect(detail.notes.count == 1 && detail.notes[0].hasPrefix(ResourceText.pool("gate-render")) && detail.notes[0].contains("slot-gate-86594"))
        // A full pool whose owner records no waiters opens that mark, never "none".
        let ui = try #require(resources.pools.first { $0.id == "ui" })
        #expect(ResourceMeters.detail(ui, in: resources, waits: queues.waits).ghosts.map(\.kind) == [.unrecorded])
        // The detail is drawn, dark and light: its places as tiles in the held colour.
        for appearance in CaptureAppearance.allCases {
            let view = ResourceMeterDetailView(pool: gate.pool, content: resources, waits: queues.waits).environment(\.colorScheme, appearance == .dark ? .dark : .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
            NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
            let data = try encoded.get()
            Attachment.record(Attachment(data, named: "s119-detail-gate-\(appearance.rawValue).png"))
            let tiles = try Capture(data).tiles(try #require(Palette.held.value(in: appearance)))
            #expect(tiles.count >= 1, Comment(rawValue: "\(appearance) \(tiles.count)"))
        }
    }

    @Test func anAllowanceAddsNoSegmentAndNoNumberedCapacity() throws {
        let resources = try pools("pools-full.json")
        let meters = ResourceMeters(resources)
        // The two allowances are no row, and their members are counted where they stand.
        #expect(!meters.rows.contains { MachineTrack.isAllowance($0.pool) } && !meters.rows.contains { ["render", "gate-render"].contains($0.id) })
        let segments = meters.rows.flatMap(\.segments).count
        let places = resources.pools.filter { !MachineTrack.isAllowance($0) && $0.poolClass != "numbered" }.map { ResourceRowsContent.places($0).count }.reduce(0, +)
        #expect(segments == places && segments == 11, Comment(rawValue: "\(segments) \(places)"))
        // Without them the rows and the headline are the same: an allowance adds no segment and no capacity.
        var bare = resources
        bare.pools.removeAll(where: MachineTrack.isAllowance)
        #expect(ResourceMeters(bare).rows.map(\.segments) == meters.rows.map(\.segments) && bare.headline == resources.headline)
        // The shared simulator gate, which follows the build lease's cap, is its own meter and never the numbered capacity.
        let simulators = try #require(meters.rows.first { $0.id == "ui-gate-ios" })
        #expect(simulators.pool.poolClass == "shared" && simulators.segments.count == 6 && resources.headline.capacity == 6)
        // An allowance alone gives no row: the block says there is nothing besides the numbered pool.
        let numbered = try #require(resources.headlinePool)
        let alone = ResourceMeters(shown([numbered] + resources.pools.filter(MachineTrack.isAllowance)))
        #expect(alone.rows.isEmpty && alone.empty == "No other resources")
        // On the board the track no longer draws the pools as blocks: they are the meters, and its allowances stay as notes.
        let track = StudioCard.belowTheRow(MachineTrack.studio(resources, devices: nil))
        #expect(track.metersElsewhere && track.allowances.map(\.id) == ["render", "gate-render"])
    }

    @Test func aReservePlaceIsSelectedOnItsMeterAndTheKeysReachEverySegment() throws {
        let resources = try pools("pools-full.json")
        let selection = try #require(SlotSelection.select("gate:slot-gate-86593", in: resources))
        let plain = try Capture(meters(resources)), selected = try Capture(meters(resources, selection: selection))
        let ring = try #require(Palette.text.value(in: .dark)), held = try #require(Palette.held.value(in: .dark))
        let first = try #require(try segments(plain, [held]).first?.first)
        func ringed(_ capture: Capture, _ segment: Capture.Patch) throws -> Int {
            try (segment.left...segment.right).filter { x in try (2...3).contains { Capture.steps(try capture.colour(x, segment.top - $0), ring) <= 60 } }.count
        }
        #expect(try ringed(selected, first) * 10 >= first.wide * 6 && ringed(plain, first) == 0)
        // Its place's detail is the sidebar's, as a tile's is: no job is linked to this landing gate in the replay.
        let sidebar = try #require(selection.sidebar(resources: resources, inspector: nil))
        #expect(sidebar.kind == .noJob && sidebar.facts?.contains("slot-gate-86593") == true)
        // Every segment is a cell the arrow keys move over, in the rows' order, keyed as its place.
        final class Box { var items: [String] = [] }
        let box = Box()
        let view = ResourceMetersView(content: resources).frame(width: CardLayout().hostColumn)
            .overlayPreferenceValue(SlotCells.self) { items in
                let _ = { box.items = items.map(\.key) }()
                Color.clear
            }
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        _ = renderer.nsImage
        #expect(box.items == ResourceMeters(resources).rows.flatMap { $0.segments.map(\.key) } && box.items.count == 11, Comment(rawValue: "\(box.items)"))
        // The board, selected on that place: ringed on its meter, its sidebar beside the board (the demonstration).
        let card = overview(resources, devices: try devices("devices-mixed.json"))
        let png = try NativeCapture.png(card, appearance: .dark, size: .standard, selection: selection)
        Attachment.record(Attachment(png, named: "s119-select-gate-dark.png"))
        #expect(try Capture(png).height == CaptureSize.standard.height)
    }
}

// MARK: - Machines & devices (S-123)

extension MachineTrackTests {
    @Test func theStudioRowIsOneSegmentPerNumberedPlaceAndNeverFreeWhereItWasNotRead() throws {
        // The partial fixture: five numbered places held and one free, in slot order.
        let partial = try pools("pools-partial.json")
        let row = MachineRows.studio(partial, name: "Mac Studio")
        let places = ResourceRowsContent.places(try #require(partial.headlinePool))
        #expect(row.rail.count == places.count && row.rail.count == 6 && row.state == "5 of 6 builds", Comment(rawValue: "\(row.rail)"))
        #expect(row.rail == places.map { $0.state == .free ? MachineRows.Mark.empty : .active })
        // A holder nothing confirms is its own segment, and it still occupies its place.
        let claim = ResourceRowsContent.Claim(id: "slot-1", lease: "unknown", label: "verify-app.sh doubted", liveness: "unknown", ageSeconds: 60,
                                              workload: nil, reason: nil, exclusive: false, processID: nil, runnerPID: nil)
        let doubted = shown([ResourceRowsContent.Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: "build-lease", state: "available",
                                                      capacity: 3, capacityOrigin: "configuration", held: 1, unknown: 1, free: 2, claims: [claim],
                                                      slots: ["slot-1", "slot-2", "slot-3"], members: [], waitsRecorded: true, waiting: 0)])
        #expect(MachineRows.studio(doubted, name: "Mac Studio").rail == [.unconfirmed, .empty, .empty])
        // Unread, failed or with no numbered pool: every segment unknown, never free, and the words say it was not read.
        for resources in [try pools("pools-unavailable.json"), ResourceRowsContent.notObserved, ResourceRowsContent(nil, failure: "adapterFailed", ageSeconds: nil)] {
            let unread = MachineRows.studio(resources, name: "Mac Studio")
            #expect(!unread.rail.isEmpty && unread.rail.allSatisfy { $0 == .unknown } && unread.state == "Not read", Comment(rawValue: "\(unread.rail)"))
        }
        // A read kept after a failure keeps its figure, said as last known, in the stale role.
        let kept = MachineRows.studio(try pools(try fixture("pools-partial.json"), failure: "adapterFailed"), name: "Mac Studio")
        #expect(kept.state == "5 of 6 builds" && kept.stateRole == .stale && kept.spoken.contains(PreviewStrings.text(ResourceMeters.lastKnownKey)))
        // The rows come from the board's own track: the Studio's name and pools, and the devices on its branch, in their order.
        let content = overview(partial, devices: try devices("devices-mixed.json"))
        let track = try #require(MachineTrack.tracks(content).first)
        let rows = MachineRows(track)
        #expect(rows.studio == row && rows.devices.map(\.id) == track.branch?.ids.map { "device." + $0 })
        #expect(MachineRows(try #require(MachineTrack.tracks(overview(partial, devices: nil)).first)).devices.isEmpty)
    }

    @Test func noPhysicalDeviceAltersNumberedCapacityWaitingBuildsOrActivityHistory() throws {
        let resources = try pools("pools-partial.json")
        let bare = overview(resources, devices: nil)
        let studio = MachineRows.studio(resources, name: "Mac Studio")
        var pictures: [Data] = []
        for name in ["devices-mixed.json", "devices-blocked.json", "devices-no-lease.json", "devices-stale.json"] {
            let content = overview(resources, devices: try devices(name))
            // The figures the board's top is drawn from are the same with and without the devices.
            #expect(content.resources?.headline == bare.resources?.headline && content.queues == bare.queues && content.history == bare.history, Comment(rawValue: name))
            #expect(WaitingLine.line(content.queues, numbered: resources.headlinePool) == WaitingLine.line(bare.queues, numbered: resources.headlinePool))
            let track = try #require(MachineTrack.tracks(content).first)
            #expect(MachineRows(track).studio == studio && track.history == MachineTrack.tracks(bare).first?.history, Comment(rawValue: name))
            #expect(track.source == resources && !track.blocks.contains { $0.pool.id == "physical_device" })
            // In the picture: nothing above the lower columns moves, and nothing in the meters' column either.
            let size = CaptureSize(width: 1024, height: 768)
            let with = try NativeCapture.png(content, appearance: .dark, size: size), without = try NativeCapture.png(bare, appearance: .dark, size: size)
            Attachment.record(Attachment(with, named: "s123-unchanged-top-\(name.replacingOccurrences(of: ".json", with: "")).png"))
            let changed = try #require(try Picture(with).difference(from: try Picture(without)), Comment(rawValue: name))
            let column = Int(CardLayout.margin + CardLayout(size: size.size).hostColumn + CardLayout.gap)
            let held = try #require(Palette.held.value(in: .dark))
            let lowestTile = try Capture(without).tiles(held).map(\.bottom).max() ?? 0
            #expect(lowestTile > 100, Comment(rawValue: "\(name): the places are drawn"))
            #expect(changed.top > lowestTile && changed.left >= column - 1, Comment(rawValue: "\(name): changed from \(changed.left),\(changed.top), tiles to \(lowestTile)"))
            pictures.append(with)
        }
        #expect(Set(pictures).count == pictures.count)
    }

    @Test func theMachinesColumnIsOfferedTheHeightBesideItWhereAStackWouldGiveItLess() throws {
        // A column 300 high beside a choice of 250 or 10: offered no height, the choice still gets the 300 beside it, and takes 250.
        let view = LowerColumns(leading: 100, spacing: 20, trailing: nil) {
            Color(.sRGB, red: 1, green: 0, blue: 0).frame(width: 100, height: 300)
            ViewThatFits(in: .vertical) {
                Color(.sRGB, red: 0, green: 1, blue: 0).frame(height: 250)
                Color(.sRGB, red: 0, green: 0, blue: 1).frame(height: 10)
            }
        }
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: 400, height: 40)
        renderer.scale = 1
        let png = try NativeCapture.encode(renderer.nsImage)
        let capture = try Capture(png)
        let greens: [Capture.Patch] = try capture.patches(Palette.Value(red: 0, green: 1, blue: 0))
        let blues: [Capture.Patch] = try capture.patches(Palette.Value(red: 0, green: 0, blue: 1))
        #expect(capture.height == 300 && blues.isEmpty, Comment(rawValue: "\(capture.width)x\(capture.height)"))
        let green = try #require(greens.first)
        let placed: Bool = green.left == 120 && green.wide == 280 && green.high == 250
        #expect(greens.count == 1 && placed, Comment(rawValue: "\(green.left) \(green.wide)x\(green.high)"))
        // With a sidebar it stands at the trailing edge and the machines take what is between.
        let three = LowerColumns(leading: 100, spacing: 20, trailing: 80) {
            Color(.sRGB, red: 1, green: 0, blue: 0).frame(width: 100, height: 50)
            Color(.sRGB, red: 0, green: 1, blue: 0)
            Color(.sRGB, red: 0, green: 0, blue: 1)
        }.frame(width: 400, height: 50)
        let threeRenderer = ImageRenderer(content: three)
        threeRenderer.scale = 1
        let sides = try Capture(try NativeCapture.encode(threeRenderer.nsImage))
        let middles: [Capture.Patch] = try sides.patches(Palette.Value(red: 0, green: 1, blue: 0))
        let rights: [Capture.Patch] = try sides.patches(Palette.Value(red: 0, green: 0, blue: 1))
        let middle = try #require(middles.first), right = try #require(rights.first)
        let between: Bool = middle.left == 120 && middle.wide == 180
        let trailing: Bool = right.left == 320 && right.wide == 80
        #expect(between && trailing, Comment(rawValue: "\(middle.left) \(middle.wide) \(right.left) \(right.wide)"))
    }

    @Test func theStudioRowOpensItsPlacesAndADeviceRowOpensThatDeviceAloneWithTheFullRowsInDiagnostics() throws {
        // The board's rows are one line each; what they open is the study's panel (S-125), with the detail the board used to draw in
        // place (S-49, S-48) behind its Diagnostics disclosure.
        let resources = try pools("pools-full.json"), mixed = try devices("devices-mixed.json")
        let track = MachineTrack.studio(resources, devices: mixed)
        let rows = MachineRows(track)
        func picture(_ view: some View, width: CGFloat) throws -> Capture {
            let renderer = ImageRenderer(content: view.frame(width: width).background(Palette.surface.color).environment(\.colorScheme, .dark))
            renderer.scale = 1
            return try Capture(try NativeCapture.encode(renderer.nsImage))
        }
        // Closed, the Studio's panel is its places; opened, its diagnostics add the whole track with every device on its branch.
        let closed = try picture(MachinesView.studioDetail(track, row: rows.studio, language: "en", simulatorWaitCount: 2), width: MachineDetailView<EmptyView>.width)
        let opened = try picture(MachinesView.studioDetail(track, row: rows.studio, language: "en", simulatorWaitCount: 2, diagnosticsShown: true),
                                 width: MachineDetailView<EmptyView>.width)
        #expect(opened.height > closed.height + mixed.devices.count * Int(MachinesView.rowHeight), Comment(rawValue: "\(closed.height) \(opened.height)"))
        // The same track drawn in place, as a Worker's still is, fits its rows to the room it has, and a narrow room still names
        // the branch and how many devices it holds.
        let roomy = try picture(MachineTrackView(track: track, language: "en").frame(height: 900, alignment: .top), width: 520)
        let cramped = try picture(MachineTrackView(track: track, language: "en").frame(height: 120, alignment: .top), width: 520)
        #expect(roomy.height == 900 && cramped.height == 120)
        let bare = try roomy.matcher(try #require(Palette.surface.value(in: .dark)))
        let lowest = (0..<roomy.height).last { y in (0..<roomy.width).contains { !bare($0, y) } } ?? 0
        #expect(lowest > 120, Comment(rawValue: "drawn to row \(lowest)"))
        // A device's opens that device and no other: its diagnostics are the same full row the device list draws for it alone.
        let device = try #require(mixed.devices.first), row = try #require(rows.devices.first)
        var alone = mixed; alone.devices = [device]
        #expect(mixed.only(device) == alone)
        let one = try picture(MachinesView.deviceDetail(device, row: row, of: mixed, host: "Mac Studio", language: "en", simulatorWaitCount: nil,
                                                        diagnosticsShown: true), width: MachineDetailView<EmptyView>.width)
        let shut = try picture(MachinesView.deviceDetail(device, row: row, of: mixed, host: "Mac Studio", language: "en", simulatorWaitCount: nil),
                               width: MachineDetailView<EmptyView>.width)
        let full = try picture(PhysicalDeviceRows(content: alone, language: "en", scrolling: true), width: MachineDetailView<EmptyView>.width - 48)
        #expect(one.height > shut.height + full.height - 8 && one.height < opened.height,
                Comment(rawValue: "\(one.height) \(shut.height) \(full.height) \(opened.height)"))
    }

}

// MARK: - Machine detail (S-125)
private let detailWidth = MachineDetailView<EmptyView>.width
/// One panel drawn alone, as a capture draws it, in one appearance.
@MainActor private func panel(_ view: some View, _ appearance: CaptureAppearance = .dark) throws -> Data {
    let renderer = ImageRenderer(content: view.fixedSize().environment(\.colorScheme, appearance == .dark ? .dark : .light))
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        encoded = Result { try NativeCapture.encode(renderer.nsImage) }
    }
    return try encoded.get()
}
private func fact(_ detail: MachineDetail, _ label: String) -> MachineDetail.Fact? { detail.facts.first { $0.label == label } }

extension MachineTrackTests {
    @Test func aHostAndItsDeviceKeepTheirNameWorkClaimAgeReadinessAndBlockerApart() throws {
        let resources = try pools("pools-full.json"), mixed = try devices("devices-mixed.json")
        let track = MachineTrack.studio(resources, devices: mixed)
        let rows = MachineRows(track)
        // The host: the controller, by its own name, and one row per numbered place in slot order, each its holder's own label.
        let studio = MachineDetail.studio(track, row: rows.studio)
        let places = try #require(resources.headlinePool.map(ResourceRowsContent.places))
        #expect(studio.tag == "Controller" && studio.title == "Mac Studio" && studio.subtitle == "Local build slots")
        #expect(studio.facts.map(\.label) == places.indices.map { "Slot " + PlaceRow.number($0 + 1) })
        let tiles = SlotTile.contents(try #require(resources.headlinePool))
        #expect(zip(studio.facts, tiles).allSatisfy { $0.value.hasPrefix($1.title ?? "Free") }, Comment(rawValue: "\(studio.facts.map(\.value))"))
        // Its child, the locked phone a live run holds: its name, the holder's own label as its work, the claim's age as "Held for",
        // its waiters, and what is in its way said beside the claim, never instead of it.
        let index = try #require(mixed.devices.firstIndex { $0.id.hasSuffix("0002") })
        let phone = MachineDetail.device(mixed.devices[index], row: rows.devices[index], host: studio.title)
        #expect(phone.tag == "Physical device" && phone.title == "Bench iPhone" && phone.title != studio.title)
        #expect(phone.subtitle == "verify-app.sh tidepool --device bench-phone" && phone.message == nil)
        #expect(fact(phone, "Host")?.value == "Mac Studio" && fact(phone, "Platform")?.value == "iPhone 16 · 19.1")
        #expect(fact(phone, "Connection")?.value == "Locked" && fact(phone, "Connection")?.role == .attention)
        #expect(fact(phone, "Held for")?.value == "95 s" && fact(phone, "Waiting")?.value == "2 runs")
        // The host's work is never the device's, and the device's age is its claim's: the Studio has no "Held for".
        #expect(fact(studio, "Held for") == nil && !studio.facts.contains { $0.value.contains("tidepool") })
        // A free attached tablet is available, with no age and no waiters: nothing is made up for it.
        let tablet = MachineDetail.device(mixed.devices[0], row: rows.devices[0], host: studio.title)
        #expect(tablet.subtitle == "Available" && tablet.message == nil && fact(tablet, "Held for") == nil && fact(tablet, "Waiting") == nil)
        #expect(fact(tablet, "Connection")?.value == "Attached" && fact(tablet, "Platform")?.value == "iPad Pro 11-inch (M4) · 19.1")
        // An unnamed device keeps the name the row gives it, the end of its UDID, and no platform it did not report.
        let missing = MachineDetail.device(mixed.devices[2], row: rows.devices[2], host: studio.title)
        #expect(missing.title == rows.devices[2].name && fact(missing, "Platform") == nil && fact(missing, "Connection")?.value == "Missing")
    }

    @Test func identifiersTrustAndEventsAreOnlyInDiagnosticsWhichOpenOnlyWhenAsked() throws {
        let mixed = try devices("devices-mixed.json")
        let track = MachineTrack.studio(try pools("pools-full.json"), devices: mixed)
        let rows = MachineRows(track)
        for (index, device) in mixed.devices.enumerated() {
            let detail = MachineDetail.device(device, row: rows.devices[index], host: "Mac Studio")
            // The UDID and the holder's process are diagnostics, drawn as identifiers, and never a fact on the panel.
            #expect(detail.diagnostics.first == MachineDetail.Fact(label: "Device ID", value: device.id, identifier: true))
            #expect(!detail.facts.contains { $0.value.contains(device.id) || $0.identifier }, Comment(rawValue: device.id))
            if let process = device.holder?.processID { #expect(detail.diagnostics.contains { $0.value == String(process) }) }
        }
        // Drawn closed by default, the disclosure hides them; asked for, it shows them under the same panel.
        let phone = try #require(mixed.devices.firstIndex { $0.id.hasSuffix("0002") })
        func drawn(_ shown: Bool) throws -> Capture {
            try Capture(try panel(MachinesView.deviceDetail(mixed.devices[phone], row: rows.devices[phone], of: mixed, host: "Mac Studio",
                                                            language: "en", simulatorWaitCount: nil, diagnosticsShown: shown)))
        }
        let closed = try drawn(false), opened = try drawn(true)
        #expect(closed.width == Int(detailWidth) && opened.width == Int(detailWidth), Comment(rawValue: "\(closed.width)"))
        #expect(opened.height > closed.height + 2 * Int(MachineDetailView<EmptyView>.factHeight), Comment(rawValue: "\(closed.height) \(opened.height)"))
    }

    @Test func aRemovedMachineLosesItsDetailAndADuplicateNameCannotInheritItsSelection() throws {
        // Two devices with one name: each its own row id, so selecting one never selects the other.
        let mixed = try devices("devices-mixed.json")
        let bench = try #require(mixed.devices.first)
        let twin = PhysicalDeviceContent.Device(id: "00008FA1-000A0000C0DE9999", aliases: bench.aliases, configured: bench.configured, pool: bench.pool,
                                                state: bench.state, connection: bench.connection, readiness: bench.readiness, lock: bench.lock,
                                                name: bench.name, model: bench.model, osVersion: bench.osVersion, connectionState: bench.connectionState,
                                                transport: bench.transport, developerMode: bench.developerMode, lastKnownState: nil,
                                                lastKnownAgeSeconds: nil, claim: bench.claim, lease: bench.lease, holder: nil,
                                                waitingState: bench.waitingState, waiting: [])
        var both = mixed; both.devices = [bench, twin]
        let resources = try pools("pools-full.json")
        let pair = MachineRows(MachineTrack.studio(resources, devices: both))
        #expect(pair.devices.map(\.id) == ["device." + bench.id, "device." + twin.id])
        #expect(pair.devices[0].name != pair.devices[1].name && pair.devices.allSatisfy { $0.name.hasPrefix("Bench iPad") })
        var selection = MachineSelection()
        selection.select(pair.devices[0].id)
        #expect(selection.open == "device." + bench.id && selection.focused == selection.open)
        // A read that keeps it keeps its detail open, in whatever order the rows come.
        #expect(selection.resolved(pair.devices.map(\.id).reversed() + ["studio"]) == selection)
        // The first is removed and the second, with the same name, stays: the second does not inherit the open detail or the focus.
        var later = both; later.devices = [twin]
        let after = selection.resolved(MachineRows(MachineTrack.studio(resources, devices: later)).devices.map(\.id) + ["studio"])
        #expect(after.open == nil && after.focused == nil)
        // Close returns focus to the row it was opened from, with the host still selected for focus.
        var cancelled = MachineSelection()
        cancelled.select("studio")
        cancelled.cancel()
        #expect(cancelled.open == nil && cancelled.focused == "studio" && cancelled.resolved(["studio"]).focused == "studio")
    }

    @Test func detailWordsAndSpokenLabelsReadInEveryLanguageWithTheirPlurals() throws {
        for language in languages {
            let bundle = PreviewStrings.bundle(language)
            for key in MachineDetail.keys {
                #expect(bundle.localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            for key in MachineDetail.pluralKeys {
                #expect(ResourceText.count(key, 1, language: language) != ResourceText.count(key, 2, language: language), Comment(rawValue: language + " " + key))
            }
        }
        let words: [String: (String, String, String, String)] = [
            "en": ("1 run", "2 runs", "Slot 01", "Mac Studio details"),
            "es": ("1 ejecución", "2 ejecuciones", "Espacio 01", "Detalles de Mac Studio"),
            "de": ("1 Lauf", "2 Läufe", "Platz 01", "Details zu Mac Studio"),
            "fr": ("1 exécution", "2 exécutions", "Emplacement 01", "Détails de Mac Studio"),
            "ja": ("1 件の実行", "2 件の実行", "枠 01", "Mac Studio の詳細"),
        ]
        let track = MachineTrack.studio(try pools("pools-full.json"), devices: try devices("devices-mixed.json"))
        for (language, expected) in words {
            #expect(ResourceText.count(MachineDetail.waitersKey, 1, language: language) == expected.0, Comment(rawValue: language))
            #expect(ResourceText.count(MachineDetail.waitersKey, 2, language: language) == expected.1, Comment(rawValue: language))
            let studio = MachineDetail.studio(track, row: MachineRows(track, language: language).studio, language: language)
            #expect(studio.facts.first?.label == expected.2, Comment(rawValue: language))
            #expect(studio.spoken(language: language).hasPrefix(expected.3), Comment(rawValue: studio.spoken(language: language)))
            // A row is spoken as its label and its value.
            let first = try #require(studio.facts.first)
            #expect(MachineDetail.spoken(first) == first.label + ", " + first.value)
        }
    }

    @Test func theHostAndDevicePanelsAreDrawnInDarkAndLight() throws {
        let resources = try pools("pools-full.json"), mixed = try devices("devices-mixed.json")
        let track = MachineTrack.studio(resources, devices: mixed)
        let rows = MachineRows(track)
        let phone = try #require(mixed.devices.firstIndex { $0.id.hasSuffix("0002") })
        for appearance in CaptureAppearance.allCases {
            let studio = try panel(MachinesView.studioDetail(track, row: rows.studio, language: "en", simulatorWaitCount: nil, dismiss: {}), appearance)
            let device = try panel(MachinesView.deviceDetail(mixed.devices[phone], row: rows.devices[phone], of: mixed, host: "Mac Studio",
                                                             language: "en", simulatorWaitCount: nil, dismiss: {}), appearance)
            let tablet = try panel(MachinesView.deviceDetail(mixed.devices[0], row: rows.devices[0], of: mixed, host: "Mac Studio",
                                                             language: "en", simulatorWaitCount: nil, dismiss: {}, diagnosticsShown: true), appearance)
            Attachment.record(Attachment(studio, named: "s125-detail-studio-\(appearance.rawValue).png"))
            Attachment.record(Attachment(device, named: "s125-detail-device-\(appearance.rawValue).png"))
            Attachment.record(Attachment(tablet, named: "s125-detail-device-diagnostics-\(appearance.rawValue).png"))
            // The tag is the held colour on the dark panel, and words on the light one, where that yellow is too pale to read.
            let held = try #require(Palette.held.value(in: appearance))
            let tagInk = try Capture(studio).patches(held).filter { $0.top < 60 }
            #expect(appearance == .dark ? !tagInk.isEmpty : tagInk.isEmpty, Comment(rawValue: "\(appearance) \(tagInk.count)"))
            // A row per place: the panel is taller than its places' rows.
            #expect(try Capture(studio).height > 6 * Int(MachineDetailView<EmptyView>.factHeight))
        }
    }
}

// MARK: - The machines on a viewer (S-130)
private let viewerStudio = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0130-4000-8000-000000000001")!, name: "Track Studio")
/// The synthetic link of S-124's tracks: Worker 10000130 busy with a granted share of moon-cola's unit tests, 312 s old, and Worker
/// 10000131 ready with no share. Both approved.
private func linkTracks() throws -> LinkSnapshot { try JSONDecoder.pairing.decode(LinkSnapshot.self, from: try fixture("link-tracks.json")) }
/// The Studio's machines as its own board draws them: its track with its devices beneath it, and each Worker's track.
private func localMachines(_ resources: ResourceRowsContent, _ devices: PhysicalDeviceContent, _ link: LinkSnapshot) -> (MachineTrack, [MachineTrack]) {
    (StudioCard.belowTheRow(MachineTrack.studio(resources, devices: devices)),
     MachineTrack.workers(link.workers, pairing: link.pairing, assignments: link.assignments))
}
/// The same reading published, sent as bytes and read as the viewer reads it.
private func viewer(_ resources: ResourceRowsContent, _ devices: PhysicalDeviceContent?, _ link: LinkSnapshot?) throws -> MonitorContent {
    var reading = PublishedReading(generation: UUID(), revision: 3, resources: resources)
    reading.devices = devices; reading.link = link
    let bytes = try JSONEncoder().encode(MonitorReply(MonitorPublisher.snapshot(reading, studio: viewerStudio)))
    return MonitorContent(MonitorClient.accept(bytes, studio: viewerStudio), studio: viewerStudio)
}
/// A view drawn at one width on the board's surface, in one appearance.
@MainActor private func board(_ view: some View, width: CGFloat, _ appearance: CaptureAppearance) throws -> Data {
    let renderer = ImageRenderer(content: view.frame(width: width).fixedSize(horizontal: false, vertical: true).background(Palette.surface.color)
        .environment(\.colorScheme, appearance == .dark ? .dark : .light))
    renderer.scale = 1
    var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        encoded = Result { try NativeCapture.encode(renderer.nsImage) }
    }
    return try encoded.get()
}

extension MachineTrackTests {
    @Test func theViewerDrawsTheStudiosMachinesWithTheWorkersShareAndTheTabletsClaimAsTheStudioDoes() throws {
        let resources = try pools("pools-full.json"), blocked = try devices("devices-blocked.json"), link = try linkTracks()
        let (studio, workers) = localMachines(resources, blocked, link)
        let shown = try viewer(resources, blocked, link)
        guard case .tracks(let remote, let remoteWorkers, let partial) = MonitorMachinesSection.shown(shown) else {
            Issue.record("no machines on the viewer"); return
        }
        #expect(!partial)
        // One Studio, with the same six places it counts on its own board: the Workers add none to it.
        #expect(SlotTile.contents(try #require(remote.source.headlinePool)).count == 6)
        #expect(SlotTile.contents(try #require(remote.source.headlinePool)).map(\.title) == SlotTile.contents(try #require(studio.source.headlinePool)).map(\.title))
        // The same rows in the same words: the Studio, its four devices beneath it, then the two Workers.
        let near = MachineRows(studio), far = MachineRows(remote)
        #expect(far.studio.spoken == near.studio.spoken && far.devices.map(\.spoken) == near.devices.map(\.spoken))
        #expect(far.devices.map(\.name) == ["Bench iPad", "Bench iPhone", near.devices[2].name, "Old iPhone"])
        #expect(remoteWorkers.map { MachineRows.worker($0).spoken } == workers.map { MachineRows.worker($0).spoken })
        // The Worker's share and the tablet's claim are each their own, under their own hosts: the busy Worker's share is moon-cola's
        // unit tests for 312 s, and the tablet beneath the Studio is held by its own run for 540 s. The ready Worker has no share.
        let busy = try #require(remoteWorkers.first), ready = try #require(remoteWorkers.last)
        #expect(busy.current?.project == "moon-cola" && busy.current?.ageSeconds == 312 && busy.current?.known == .granted)
        #expect(ready.worker?.state == "ready" && ready.assignment == nil && ready.current == nil)
        let tablet = try #require(remote.branch?.devices.devices.first)
        #expect(tablet.holder?.label == "verify-app.sh orchard-ios --device bench-ipad" && tablet.holder?.ageSeconds == 540 && tablet.waiting.count == 2)
        let busyDetail = MachineDetail.worker(busy, row: MachineRows.worker(busy), language: "en")
        let tabletDetail = MachineDetail.device(tablet, row: far.devices[0], host: far.studio.name)
        #expect(fact(tabletDetail, "Host")?.value == "Mac Studio" && fact(tabletDetail, "Held for")?.value == "9 min")
        #expect(tabletDetail.subtitle == "verify-app.sh orchard-ios --device bench-ipad")
        #expect(!busyDetail.facts.contains { $0.value.contains("orchard") } && !tabletDetail.facts.contains { $0.value.contains("moon-cola") })
        // Each detail reads as the Studio's own, but for its diagnostics, which the viewer was never sent.
        let localBusy = MachineDetail.worker(try #require(workers.first), row: MachineRows.worker(try #require(workers.first)), language: "en")
        #expect(busyDetail.read(only: true).facts == localBusy.facts && busyDetail.title == localBusy.title && busyDetail.subtitle == localBusy.subtitle)
        let localTablet = MachineDetail.device(blocked.devices[0], row: near.devices[0], host: near.studio.name)
        #expect(tabletDetail.facts == localTablet.facts && tabletDetail.title == localTablet.title && tabletDetail.subtitle == localTablet.subtitle)
        #expect(tabletDetail.read(only: true).diagnostics.isEmpty && !tabletDetail.diagnostics.contains { $0.value.contains(blocked.devices[0].id) })

        // The pictures: the section the viewer draws is the Studio's own, pixel for pixel, in dark and light.
        for appearance in CaptureAppearance.allCases {
            let mine = try board(MachinesView(track: studio, workers: workers, link: link), width: 1000, appearance)
            let theirs = try board(MonitorMachinesSection(content: shown), width: 1000, appearance)
            Attachment.record(Attachment(mine, named: "s130-machines-local-\(appearance.rawValue).png"))
            Attachment.record(Attachment(theirs, named: "s130-machines-viewer-\(appearance.rawValue).png"))
            let a = try Picture(mine), b = try Picture(theirs)
            let difference = try a.difference(from: b)
            #expect(difference == nil, Comment(rawValue: "\(appearance) \(String(describing: difference))"))
            // The read-only panels: the Worker's and the tablet's as the viewer opens them, beside the Studio's own.
            let localWorker = try panel(MachinesView.workerDetail(try #require(workers.first), row: MachineRows.worker(try #require(workers.first)),
                                                                  link: link, language: "en", dismiss: {}), appearance)
            let viewerWorker = try panel(MachinesView.workerDetail(busy, row: MachineRows.worker(busy), language: "en", dismiss: {}, readOnly: true), appearance)
            let localDevice = try panel(MachinesView.deviceDetail(blocked.devices[0], row: near.devices[0], of: blocked, host: near.studio.name,
                                                                  language: "en", simulatorWaitCount: nil, dismiss: {}), appearance)
            let viewerDevice = try panel(MachinesView.deviceDetail(tablet, row: far.devices[0], of: try #require(remote.branch?.devices), host: far.studio.name,
                                                                   language: "en", simulatorWaitCount: nil, dismiss: {}, readOnly: true), appearance)
            Attachment.record(Attachment(localWorker, named: "s130-detail-worker-local-\(appearance.rawValue).png"))
            Attachment.record(Attachment(viewerWorker, named: "s130-detail-worker-viewer-\(appearance.rawValue).png"))
            Attachment.record(Attachment(localDevice, named: "s130-detail-tablet-local-\(appearance.rawValue).png"))
            Attachment.record(Attachment(viewerDevice, named: "s130-detail-tablet-viewer-\(appearance.rawValue).png"))
            // The viewer's panel is the Studio's, cut above its Diagnostics disclosure: the same width, the same top, and shorter.
            for (local, far) in [(localWorker, viewerWorker), (localDevice, viewerDevice)] {
                let l = try Capture(local), f = try Capture(far)
                #expect(l.width == Int(detailWidth) && f.width == l.width && f.height < l.height, Comment(rawValue: "\(l.height) \(f.height)"))
            }
        }
    }

    @Test func noViewerRowIsMadeUpFromReadinessAStrayShareAnOmittedParentOrADuplicateName() throws {
        let resources = try pools("pools-full.json"), blocked = try devices("devices-blocked.json"), link = try linkTracks()
        let sent = try #require(try viewer(resources, blocked, link).machines)
        let busyKey = try #require(sent.workers?.first?.key), readyKey = try #require(sent.workers?.last?.key)
        // A share for a Worker that was not sent, or a second one for the same Worker, hangs from nothing: one share, its own Worker's.
        var stray = sent
        stray.assignments = (sent.assignments ?? []) + [MonitorAssignment(worker: "worker-0000", phase: "granted", project: "p", kind: "k", ageSeconds: 1),
                                                        MonitorAssignment(worker: busyKey, phase: "running", project: "other", kind: "k", ageSeconds: 2)]
        #expect(stray.shares.count == 1 && stray.shares[busyKey]?.project == "moon-cola" && stray.shares[readyKey] == nil)
        #expect(stray.tracks.compactMap(\.current).map(\.project) == ["moon-cola"])
        // A ready Worker with places is no share: readiness and capacity alone never draw work.
        #expect(stray.tracks.last?.current == nil && stray.tracks.last?.worker?.acceptsNewWork == true)
        // A share whose Worker's link is lost, or whose Worker is stale, is not current work.
        var lost = sent
        lost.workers = sent.workers?.map { var worker = $0; worker.link = "lost"; return worker }
        #expect(lost.tracks.allSatisfy { $0.current == nil })
        // A device hung from anything but the Studio is not drawn beneath it.
        var orphan = sent
        orphan.devices?.rows[1].host = "worker-0000"
        let drawn = orphan.studio(resources)
        #expect(drawn.branch?.devices.devices.count == 3 && drawn.branch?.devices.devices.contains { $0.id == sent.devices?.rows[1].key } == false)
        // Two devices with one name stay two rows, each its own key and short distinction, as on the Studio.
        var twins = blocked
        twins.devices[1] = PhysicalDeviceContent.Device(id: "00008FA1-000A0000C0DE7777", aliases: [], configured: true, pool: "physical_device",
            state: "attached", connection: "attached", readiness: "unknown", lock: "unlocked", name: "Bench iPad", model: "iPad mini", osVersion: "19.1",
            connectionState: nil, transport: nil, developerMode: nil, lastKnownState: nil, lastKnownAgeSeconds: nil, claim: "idle", lease: "available",
            holder: nil, waitingState: "idle", waiting: [])
        let pair = try #require(try viewer(resources, twins, nil).machines)
        let rows = MachineRows(pair.studio(resources)).devices
        let local = MachineRows(MachineTrack.studio(resources, devices: twins)).devices
        #expect(rows.count == 4 && rows[0].name != rows[1].name && rows.map(\.name) == local.map(\.name) && Set(rows.map(\.id)).count == 4)
        // A Studio that sent devices and no link draws no Worker; one that sent neither draws the honest line.
        #expect(pair.tracks.isEmpty)
        #expect(MonitorMachinesSection.shown(try viewer(resources, nil, nil)) == .note(MonitorHostBlock.machinesKey))
        // Withheld, the section says so, and draws no row at all.
        var withheld = sent
        withheld.devices = nil; withheld.workers = nil; withheld.assignments = nil; withheld.withheld = true
        #expect(withheld.tracks.isEmpty && withheld.deviceContent == .notObserved)
    }
}
