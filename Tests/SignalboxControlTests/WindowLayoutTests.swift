import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SignalboxControl

// The window's layout stops sharing the capture's fixed frame (S-31): the card lays out in the space it is
// given, a capture supplies that space (1100×760, or `--capture-size`), a width under the stated threshold is
// one column with the devices under the pools, and the window keeps the default capture's frame for now.
// The pictures are read from their own bytes. Two renders of one card can sit one step apart in a few pixels
// (B-08), so "the same picture" is a largest step of at most one.

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func fixture(_ name: String) -> URL { repository.appendingPathComponent("Tests/Fixtures/" + name) }
private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("layout-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
/// What the overview replay passes the launcher, less its capture: the four fixture reports and the pools in front.
/// A pools report named by an absolute path is read from there instead of the fixtures.
private func replay(_ pools: String = "pools-partial.json", runner: String = "lockkeeper/mixed.json") -> [String] {
    ["--observe-snapshot", fixture("studio-full.json").path, "--pools-snapshot", pools.hasPrefix("/") ? pools : fixture(pools).path,
     "--runner-snapshot", fixture(runner).path, "--devices-snapshot", fixture("devices-mixed.json").path, "--destination", "overview"]
}
/// The one read a launcher capture of that replay makes, through the isolated service the launcher builds.
@MainActor private func replayed(_ pools: String = "pools-partial.json", runner: String = "lockkeeper/mixed.json") async throws -> ConnectionState {
    let host = try #require(PreviewOptions.parse(replay(pools, runner: runner)).observe).isolatedService()
    let state = await ServiceConnection(endpoint: host).fetch()
    await host.stopObserving()
    guard case .connected = state else { throw PreviewError.renderingFailed }
    return state
}
/// One state of the review matrix (S-133, STUDIO-BOARD.md § Review) as the launcher's overview replay reads it: the fixture reports with
/// these pools, runner, devices and, where named, a Worker link. A name with a leading slash is read from there instead.
@MainActor private func reviewed(_ pools: String, runner: String = "lockkeeper/mixed.json", devices: String = "devices-mixed.json",
                                 link: String? = nil) async throws -> CardContent {
    func path(_ name: String) -> String { name.hasPrefix("/") ? name : fixture(name).path }
    var arguments = ["--observe-snapshot", fixture("studio-full.json").path, "--pools-snapshot", path(pools), "--runner-snapshot", path(runner),
                     "--devices-snapshot", path(devices), "--destination", "overview"]
    if let link { arguments += ["--link-snapshot", path(link)] }
    let host = try #require(PreviewOptions.parse(arguments).observe).isolatedService()
    let state = await ServiceConnection(endpoint: host).fetch()
    await host.stopObserving()
    guard case .connected = state else { throw PreviewError.renderingFailed }
    return CardContent.service(state).showing(.overview)
}
/// `pools-full.json` with the numbered places in `free` idle and unheld and every other holder labelled `label(place)` where given
/// (S-133's idle, mixed and long-label states). Where any place is free nothing waits: its tickets and lanes are emptied.
private func numberedReport(free: Set<Int>, label: ((Int) -> String)? = nil, in directory: URL, name: String) throws -> URL {
    var report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture("pools-full.json"))) as? [String: Any])
    var pools = try #require(report["pools"] as? [[String: Any]])
    let index = try #require(pools.firstIndex { $0["id"] as? String == "numbered" })
    var pool = pools[index], places = try #require(pool["slots"] as? [[String: Any]])
    for (offset, place) in places.enumerated() {
        let number = offset + 1
        var changed = place
        if free.contains(number) {
            changed["holder"] = NSNull(); changed["state"] = "idle"
        } else if let label, var holder = place["holder"] as? [String: Any] {
            holder["label"] = label(number); changed["holder"] = holder
        }
        places[offset] = changed
    }
    pool["slots"] = places
    pool["held"] = places.count - free.count; pool["free"] = free.count
    if !free.isEmpty {
        pool["waits"] = ["recorded": true, "tickets": [String]()] as [String: Any]
        var waits = try #require(report["resource_waits"] as? [String: Any])
        waits["tickets"] = [Any](); waits["lanes"] = [Any]()
        report["resource_waits"] = waits
    }
    pools[index] = pool
    report["pools"] = pools
    let url = directory.appendingPathComponent(name)
    try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]).write(to: url)
    return url
}
/// `link-tracks.json` with its second Worker's pairing waiting for the owner's approval: the board's pending setup (S-133).
private func pendingLink(in directory: URL) throws -> URL {
    var link = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture("link-tracks.json"))) as? [String: Any])
    var pairing = try #require(link["pairing"] as? [String: Any]), workers = try #require(pairing["workers"] as? [[String: Any]])
    try #require(workers.count >= 2)
    workers[1]["state"] = "pending"
    pairing["workers"] = workers; link["pairing"] = pairing
    let url = directory.appendingPathComponent("link-setup.json")
    try JSONSerialization.data(withJSONObject: link, options: [.sortedKeys]).write(to: url)
    return url
}
/// `pools-full.json` as a Mac whose build cap is 13 reports it (B-09): the numbered pool and the simulator gate that follows
/// the cap each have 13 places, the added ones held by copies of the pool's first holder under their own process.
private func thirteenSlotReport(in directory: URL) throws -> URL {
    var report = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture("pools-full.json"))) as? [String: Any])
    var pools = try #require(report["pools"] as? [[String: Any]])
    for (id, prefix) in [("numbered", "slot-"), ("ui-gate-ios", "ios-")] {
        let index = try #require(pools.firstIndex { $0["id"] as? String == id })
        var pool = pools[index], places = try #require(pool["slots"] as? [[String: Any]])
        let first = try #require(places.first { $0["state"] as? String == "held" })
        for number in (places.count + 1)...13 {
            var place = first, holder = try #require(first["holder"] as? [String: Any])
            var identity = try #require(holder["identity"] as? [String: Any]), source = try #require(holder["source"] as? [String: Any])
            identity["pid"] = 87_000 + 100 * index + number
            source["path"] = "/fixture/lease/\(prefix)\(number)/owner"
            holder["identity"] = identity; holder["source"] = source; holder["label"] = "verify-app.sh job \(number)"
            place["id"] = prefix + String(number); place["holder"] = holder
            places.append(place)
        }
        var capacity = try #require(pool["capacity"] as? [String: Any])
        capacity["value"] = 13
        pool["capacity"] = capacity; pool["slots"] = places
        pool["held"] = places.filter { $0["state"] as? String == "held" }.count
        pools[index] = pool
    }
    report["pools"] = pools
    var configuration = try #require(report["configuration"] as? [String: Any]), values = try #require(configuration["values"] as? [String: Any])
    values["slots"] = 13; configuration["values"] = values; report["configuration"] = configuration
    let url = directory.appendingPathComponent("pools-thirteen.json")
    try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]).write(to: url)
    return url
}
private let wide = CaptureSize.standard
private let narrow = CaptureSize(width: 760, height: 900)
/// The compact capture with the room under the replay's pools that 760×900 had before S-32: the ghosts behind the
/// numbered row are one more line of tiles, a tile and its spacing, 40 points, and since S-36 the pools' words are body
/// text, which makes the compact replay's pools 33 points taller (measured: the device section from row 850 to 883 at
/// 760×1400). At 760×900 the replay now runs off the bottom (ISSUES.md B-09).
private let roomyNarrow = CaptureSize(width: 760, height: 900 + Int(SlotTile.height + SlotTile.spacing) + 33)

/// A picture read a pixel at a time. Anything that is not the bare surface, as its top-left corner has it, is drawn.
private struct Drawn {
    struct Box: Equatable { let left: Int, top: Int, right: Int, bottom: Int }
    let bitmap: NSBitmapImageRep
    let data: UnsafeMutablePointer<UInt8>
    let wide: Int
    let high: Int
    private let stride: Int
    private let samples: Int
    private let surface: (red: Int, green: Int, blue: Int)
    init(_ png: Data) throws {
        bitmap = try #require(NSBitmapImageRep(data: png))
        try #require(bitmap.bitsPerSample == 8 && bitmap.samplesPerPixel >= 3 && !bitmap.isPlanar)
        data = try #require(bitmap.bitmapData)
        wide = bitmap.pixelsWide
        high = bitmap.pixelsHigh
        stride = bitmap.bytesPerRow
        samples = bitmap.samplesPerPixel
        let corner = data + 2 * stride + 2 * samples
        surface = (Int(corner[0]), Int(corner[1]), Int(corner[2]))
    }
    private func pixel(_ x: Int, _ y: Int) -> UnsafeMutablePointer<UInt8> { data + y * stride + x * samples }
    /// 0 is black and 1 is white.
    func brightness(_ x: Int, _ y: Int) -> Double {
        defer { withExtendedLifetime(bitmap) {} }
        let value = pixel(x, y)
        return Double(Int(value[0]) + Int(value[1]) + Int(value[2])) / 765
    }
    func ink(_ x: Int, _ y: Int) -> Bool {
        defer { withExtendedLifetime(bitmap) {} }
        let value = pixel(x, y)
        return abs(Int(value[0]) - surface.red) > 6 || abs(Int(value[1]) - surface.green) > 6 || abs(Int(value[2]) - surface.blue) > 6
    }
    func drawn(column x: Int, rows: Range<Int>) -> Bool { rows.contains { ink(x, $0) } }
    func drawn(row y: Int, columns: Range<Int>) -> Bool { columns.contains { ink($0, y) } }
    /// The first and last drawn column and row of the whole picture.
    var extent: Box {
        Box(left: (0..<wide).first { drawn(column: $0, rows: 0..<high) } ?? -1, top: (0..<high).first { drawn(row: $0, columns: 0..<wide) } ?? -1,
            right: (0..<wide).last { drawn(column: $0, rows: 0..<high) } ?? -1, bottom: (0..<high).last { drawn(row: $0, columns: 0..<wide) } ?? -1)
    }
    /// The first column of the name's own ink in the header: 22 of margin, the 21-point mark and its 12 points (D-52, S-116),
    /// above the header's hairline.
    var titleStart: Int? { (46..<min(wide, 400)).first { drawn(column: $0, rows: 8..<40) } }
    /// The rows the header's first ink is on: its mark, centred in its 48 points (S-116), where the slim line's was 24.
    static let headerInk = 10...20
    /// The bare columns around `probe`, between the title row and the footer: the gap between two columns of the card.
    func gap(around probe: Int, rows given: Range<Int>? = nil) -> ClosedRange<Int>? {
        let rows = given ?? 110..<(high - 70)
        guard probe < wide, !drawn(column: probe, rows: rows) else { return nil }
        var left = probe, right = probe
        while left > 0, !drawn(column: left - 1, rows: rows) { left -= 1 }
        while right < wide - 1, !drawn(column: right + 1, rows: rows) { right += 1 }
        return left...right
    }
    /// The first row of each run of drawn rows in these columns, top to bottom.
    func bandStarts(columns: Range<Int>) -> [Int] {
        (0..<high).filter { drawn(row: $0, columns: columns) && ($0 == 0 || !drawn(row: $0 - 1, columns: columns)) }
    }
    /// The largest step in any channel between this picture and another of the same size, in 255ths.
    func largestStep(to other: Drawn) throws -> Int {
        try #require(wide == other.wide && high == other.high)
        defer { withExtendedLifetime((bitmap, other.bitmap)) {} }
        var largest = 0
        for y in 0..<high {
            let firstRow = pixel(0, y), secondRow = other.pixel(0, y)
            if samples == other.samples, memcmp(firstRow, secondRow, wide * samples) == 0 { continue }
            for x in 0..<wide {
                let first = firstRow + x * samples, second = secondRow + x * other.samples
                for part in 0..<3 { largest = max(largest, abs(Int(first[part]) - Int(second[part]))) }
            }
        }
        return largest
    }
    /// The box around every pixel that differs from another picture's by more than one step, or nil when none does.
    func difference(from other: Drawn) throws -> Box? {
        try #require(wide == other.wide && high == other.high)
        defer { withExtendedLifetime((bitmap, other.bitmap)) {} }
        var left = wide, top = high, right = -1, bottom = -1
        for y in 0..<high {
            let firstRow = pixel(0, y), secondRow = other.pixel(0, y)
            if samples == other.samples, memcmp(firstRow, secondRow, wide * samples) == 0 { continue }
            for x in 0..<wide {
                let first = firstRow + x * samples, second = secondRow + x * other.samples
                if abs(Int(first[0]) - Int(second[0])) > 1 || abs(Int(first[1]) - Int(second[1])) > 1 || abs(Int(first[2]) - Int(second[2])) > 1 {
                    left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
                }
            }
        }
        return right < 0 ? nil : Box(left: left, top: top, right: right, bottom: bottom)
    }
}

/// The window as the compact mode moves it, recorded: its frame, every frame and level it was given, and no window.
@MainActor private final class RecordingSeam: WindowSeam {
    var frame: CGRect
    var frames: [CGRect] = []
    var levels: [Bool] = []
    var raised: Bool { levels.last ?? false }
    init(frame: CGRect) { self.frame = frame }
    func setFrame(_ frame: CGRect) { self.frame = frame; frames.append(frame) }
    func frame(holding content: CGSize) -> CGRect { CGRect(x: frame.minX, y: frame.maxY - content.height - 28, width: content.width, height: content.height + 28) }
    func setRaised(_ raised: Bool) { levels.append(raised) }
}
private final class GridBox { var grid = SlotGrid(cells: []) }
/// A view drawn once at a size, with the frames its tiles and ghosts report (S-70).
@MainActor private func drawn(_ view: some View, size: CaptureSize) throws -> (png: Data, grid: SlotGrid) {
    let box = GridBox()
    let framed = view.frame(width: size.size.width, height: size.size.height)
        .overlayPreferenceValue(SlotCells.self) { items in
            GeometryReader { proxy in
                let _ = { box.grid = SlotCells.grid(items, in: proxy, headline: "numbered") }()
                Color.clear
            }
        }
        .environment(\.colorScheme, .dark)
    let renderer = ImageRenderer(content: framed)
    renderer.scale = 1
    var png: Data?
    (NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
        png = renderer.nsImage?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    }
    return (try #require(png), box.grid)
}
@Suite(.serialized) @MainActor struct WindowLayoutTests {
    // MARK: The default capture

    @Test func theDefaultCaptureIs1100By760AndEqualsOneAskedForAtThatSize() async throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let state = try await replayed()
        #expect(wide == CaptureSize(width: 1100, height: 760))
        #expect(try PreviewOptions.parse(["--capture", "/o.png"]).captureSize == wide)
        #expect(try PreviewOptions.parse(["--capture", "/o.png", "--capture-size", "1100x760"]).captureSize == wide)
        let writes: [(name: String, source: [String], write: (PreviewOptions) throws -> Void)] = [
            ("overview", replay(), { try NativeCapture.write($0, service: state) }),
            ("fixture", ["--fixture", "active"], { try NativeCapture.write($0) }),
        ]
        for (name, source, write) in writes {
            let plain = directory.appendingPathComponent(name + ".png"), asked = directory.appendingPathComponent(name + "-asked.png")
            try write(PreviewOptions.parse(source + ["--capture", plain.path]))
            try write(PreviewOptions.parse(source + ["--capture", asked.path, "--capture-size", "1100x760"]))
            let untold = try Drawn(Data(contentsOf: plain)), told = try Drawn(Data(contentsOf: asked))
            #expect(told.wide == 1100 && told.high == 760, Comment(rawValue: name))
            if name == "overview" {
                // Since S-116 the headline is 36 points and each title 17 (D-52), so this replay's pools column reached row 750,
                // inside the bottom margin, and a capture that names no size grew to fit it (B-09). Since S-119 the other pools
                // are meters in the host's column and the track keeps only its head, allowances and devices: the replay fits the
                // default size, so a capture that names none is the default, the same picture as one that names it. Since S-120
                // the merge queues are a ruled section across the foot of the board, 8 points under the columns: it still fits.
                let fitted = NativeCapture.fitted(CardContent.service(state).showing(.overview))
                #expect(untold.wide == 1100 && untold.high == fitted.height && untold.high == 760, Comment(rawValue: "\(name) \(untold.wide)x\(untold.high)"))
                #expect(try untold.largestStep(to: told) <= 1, Comment(rawValue: name))
            } else {
                #expect(untold.wide == 1100 && untold.high == 760, Comment(rawValue: name))
                #expect(try untold.largestStep(to: told) <= 1, Comment(rawValue: name))
            }
        }
        // The renderer itself: with no size it is the default, and naming the default changes nothing.
        let content = CardContent.service(state).showing(.overview)
        let plain = try Drawn(NativeCapture.png(content, appearance: .dark)), named = try Drawn(NativeCapture.png(content, appearance: .dark, size: wide))
        let apart = try plain.largestStep(to: named)
        #expect(plain.wide == 1100 && plain.high == 760 && apart <= 1)
    }

    @Test func aCaptureThatNamesNoSizeGrowsToFitAThirteenSlotReport() async throws {
        // B-09 (D-45, D-46): a Mac whose build cap is 13, with a simulator gate that follows it, has three lines of tiles in
        // each where the fixture has one, which ran off the bottom of the default 1100×760 capture.
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let report = try thirteenSlotReport(in: directory)
        let sources = replay(report.path)
        let host = try #require(PreviewOptions.parse(sources).observe).isolatedService()
        let state = await ServiceConnection(endpoint: host).fetch()
        await host.stopObserving()
        guard case .connected = state else { throw PreviewError.renderingFailed }
        let content = CardContent.service(state).showing(.overview)
        try #require(content.resources?.pools.first { $0.id == "numbered" }?.claims.count == 13)
        try #require(content.resources?.pools.first { $0.id == "ui-gate-ios" }?.capacity == 13)
        func capture(_ name: String, _ options: [String]) throws -> Drawn {
            let out = directory.appendingPathComponent(name)
            try NativeCapture.write(PreviewOptions.parse(sources + ["--capture", out.path, "--appearance", "dark"] + options), service: state)
            let png = try Data(contentsOf: out)
            Attachment.record(Attachment(png, named: name))
            return try Drawn(png)
        }
        #expect(try PreviewOptions.parse(sources + ["--capture", "/o.png"]).captureFits)
        #expect(try !PreviewOptions.parse(sources + ["--capture", "/o.png", "--capture-size", "1100x760"]).captureFits)
        #expect(try !PreviewOptions.parse(sources).captureFits)
        let grown = try capture("b-09-thirteen-default-dark.png", [])
        let fixed = try capture("b-09-thirteen-1100x760-dark.png", ["--capture-size", "1100x760"])
        let tall = try capture("b-09-thirteen-1100x2000-dark.png", ["--capture-size", "1100x2000"])
        // The default width, and taller than the default; a size that is named is drawn exactly.
        #expect(grown.wide == 1100 && grown.high > 760, Comment(rawValue: "\(grown.wide)x\(grown.high)"))
        #expect(fixed.wide == 1100 && fixed.high == 760 && tall.high == 2000)
        #expect(NativeCapture.fitted(content) == CaptureSize(width: 1100, height: grown.high))
        // The named default still runs off its bottom: its last drawn row is in the bottom margin or cut by the edge.
        #expect(fixed.extent.bottom >= 760 - Int(CardLayout.margin), Comment(rawValue: "\(fixed.extent)"))
        // The grown capture has its header at the top and the whole card above its bottom margin.
        #expect(grown.titleStart == 55 && grown.extent.top < 48)
        #expect(grown.extent.bottom < grown.high - Int(CardLayout.margin) + 2, Comment(rawValue: "\(grown.extent) in \(grown.high)"))
        // Every held and unconfirmed place and track is drawn whole, where a capture with room to spare draws it. At the named
        // default the tiles still fit; what runs off is the device branch and the footer under them.
        let colours = [try #require(Palette.held.value(in: .dark)), try #require(Palette.unconfirmed.value(in: .dark))]
        func tiles(_ name: String) throws -> [String] {
            let capture = try Capture(Data(contentsOf: directory.appendingPathComponent(name)))
            return try colours.flatMap { try capture.tiles($0) }.map { "\($0.left),\($0.top),\($0.right),\($0.bottom)" }.sorted()
        }
        let grownTiles = try tiles("b-09-thirteen-default-dark.png")
        #expect(grownTiles == (try tiles("b-09-thirteen-1100x2000-dark.png")))
        #expect(!grownTiles.isEmpty)
        // A report that fits keeps the default size: nothing grows that did not run off. Since S-116 the default replay's device
        // branch reaches the bottom margin, so the report that fits has no device read. Since S-117 the row of places stands
        // above the columns, so it also lists the numbered pool alone: the replay with every other pool is 812 high. Since S-118
        // the 40-point waiting line under the places takes the 11 points above the pool's sentence: 841 high. Since S-119 every
        // other pool is a 26-point meter row in the host's column, not a block of tiles on the track: it fits the default.
        // Since S-120 the merge queues' one row stands across the foot of the board, under both columns: it still fits.
        var fits = CardContent.service(try await replayed()).showing(.overview)
        fits.devices = nil
        #expect(NativeCapture.fitted(fits) == .standard)
        let numbered = try #require(fits.resources?.headlinePool?.id)
        fits.resources?.pools.removeAll { $0.id != numbered }
        #expect(NativeCapture.fitted(fits) == .standard)
        // Only the overview grows: the queues are the default size.
        #expect(NativeCapture.fitted(CardContent.service(state).showing(.queues)) == .standard)
    }

    @Test func inTheDefaultCaptureTheTitleTheFirstTileAndTheDeviceColumnStartWhereTheyDid() async throws {
        // Each number below was measured on the launcher's capture of this same replay made before the split.
        let content = CardContent.service(try await replayed()).showing(.overview)
        let png = try NativeCapture.png(content, appearance: .dark)
        Attachment.record(Attachment(png, named: "layout-default-dark.png"))
        let picture = try Drawn(png)
        // Since S-116 the name follows the mark in the header: 22 of margin, the 21-point mark, 12 of spacing (D-52). In the slim
        // line (S-41) it was 24 of margin, the 20-point mark, 8 of spacing. It was 66 behind the
        // 32-point mark. The line is 64 points shorter than the header and title row it replaced, so all below it is 64 higher.
        #expect(picture.titleStart == 55)
        // The first tile of the first pool, on the pools column's edge: since S-37 no row has a box, so none is inset eight
        // points into one or padded three below its top (496,171 before).
        let tiles = try Capture(png).tiles(try #require(Palette.held.value(in: .dark))).sorted { ($0.top, $0.left) < ($1.top, $1.left) }
        let first = try #require(tiles.first)
        // Since S-117 the numbered places lead the board across its whole width, under the headline's line and its 11 points
        // each side: the first tile is at the margin, from row 113 (measured on the launcher's capture of this replay).
        #expect(first.left == 22 && first.top == 113, Comment(rawValue: "\(first)"))
        // The device column: the host card's hairline at the margin, the host card from row 119, the devices
        // beneath it from row 345, and the bare gap before the pools column, which begins at 488. The pools column
        // ends at 725 since S-32 stood the waiting work behind its pools (702 before), and at 735 since S-36 made its
        // words body text, so the footer is now below the picture (B-09). The host card keeps both lines of its
        // sentences since S-36, which moves the devices from 325 to 345.
        // Since S-37 there is no card or row box, whose half-point borders crossed one column into the margin and the gap: the
        // drawing runs from column 24 to 1075, and the gap is 464 to 487. The host's name is on the surface at row 121, its
        // hairline (a line in the hairline role) at 154, the one before the devices at 283, and the devices from row 297. Two
        // gaps of nine points where row boxes were ten end the pools column at 722, so the footer's first rows are now drawn at
        // the bottom of the picture, from row 750, cut by its edge (B-09). Since S-41 all of it is 64 points higher, so the
        // footer is drawn whole and ends at 703. Since S-42 nothing in this replay calls for the footer's sentence, so it is
        // not drawn, and the pools column's end at 658 is the last row. Since S-49 the devices hang on a branch beneath the
        // Studio's track, in the pools column: under the blocks this replay leaves them room for their title and count, which
        // end at 663. Nothing under the host's own lines reaches the host column's last point, so the gap starts at 463. Since
        // S-52 each of the five lines of tiles carries its places' 24-hour strips, four points and a gap of two under it, so the
        // title and count end 30 points lower, at 693. Since S-53 the line of the day's figures under the headline moves them 18
        // points lower, to 711. Since S-65 the merge queues stand in the host's column under a hairline of their own, which
        // crosses that column to its last point, so the gap starts at 464 again; they end above the pools column's end.
        // Since S-116 the side margins are 22 (D-52): the drawing runs from column 22 to 1077 and the gap is 462 to 485, and the
        // first ink is the header's mark. Since S-117 the row of places and the line under it stand above both columns, so the
        // columns start 230 points lower and run off the bottom of the picture; the gap is the same below the row.
        // Since S-118 the waiting line stands under the places, 29 points lower than the pool's sentence began: the hairline
        // under the board is at 302, the gap is read from 309, and the last ink the frame keeps ends at 752.
        // Since S-119 the other pools are meters at the top of the host's column and the track draws no block: everything
        // fits the frame, and the last ink is the merge queues' line at the foot of the host's column, ending at 705.
        // Since S-120 the merge queues are the board's foot (STUDIO-BOARD.md § Work): their rule crosses the whole width at 669,
        // 8 points under the host's last line, and the last ink is the runner's row, ending at 730. The gap is read above the rule.
        // Since S-122 the numbered tiles carry no strips (the activity chart's By slot draws each place's day): everything under
        // the row is six points higher, the board's hairline at 296, the rule at 663 and the last ink at 724. This replay's
        // history covers none of the day yet, so the chart itself is not drawn (S-121).
        // Since S-123 the pools column is "Machines & devices": its first ink is the heading's first letter, one point in, so the
        // gap ends at 486.
        #expect(picture.extent.left == 22 && picture.extent.right == 1077 && Drawn.headerInk.contains(picture.extent.top)
                && picture.extent.bottom == 724, Comment(rawValue: "\(picture.extent)"))
        #expect(picture.gap(around: 473, rows: 303..<663) == 462...486)
        #expect(picture.gap(around: 473, rows: 663..<664) == nil && picture.drawn(row: 663, columns: 22..<1078))
        let column = picture.bandStarts(columns: 22..<462)
        // The host's name and its hairline, under the row. What follows in the host's column is the merge queues, not a device
        // row: the devices' own difference, below, is in the pools column alone.
        // Since S-118 both are 29 points lower, under the waiting line. Since S-119 "Other resources" heads the column at 327,
        // its five rows 26 apart under it, and the host's name and hairline follow them, at 507 and 544. Since S-122, six higher.
        #expect(column.contains(321) && column.contains(501) && column.contains(538), Comment(rawValue: "\(column)"))
        // The layout that draws it: two columns, the host's 440 wide, with the room for device rows it always had.
        let layout = CardLayout(size: wide.size)
        #expect(layout.sizeClass == .wide && layout.hostColumn == 440 && !layout.scrolling && layout == CardLayout())
        for lines in 0...8 { #expect(layout.deviceRoom(hostLines: lines) == PhysicalDeviceRows.renderHeight(hostLines: lines)) }
        // The devices are beneath the track and nowhere else (S-49): without them, nothing in the host's column or above them moves.
        // Under the row the default capture has no room left for them, so this is read from a taller one (S-117).
        // Since S-120 the merge queues stand under both columns and move with the taller, so both are read without them.
        var queueless = content
        queueless.queues?.merge = []
        var bare = queueless
        bare.devices = nil
        let tall = CaptureSize(width: 1100, height: 1100)
        let devices = try #require(try Drawn(NativeCapture.png(queueless, appearance: .dark, size: tall))
            .difference(from: Drawn(NativeCapture.png(bare, appearance: .dark, size: tall))))
        // From the hairline that parts them from the blocks, which is drawn only where there are devices (S-37), below the last tile.
        // Since S-123 the devices are rows under the Studio's row in "Machines & devices", from their branch's rule, 8 points in.
        let lowest = try #require(tiles.map(\.bottom).max())
        #expect(devices.left == 486 + Int(MachinesView.branchMargin) && devices.right <= 1077 && devices.top > lowest, Comment(rawValue: "\(devices) under \(lowest)"))
    }

    // MARK: A capture of another size

    @Test func aCaptureAskedFor760By900IsThatSizeWithNothingClippedAtItsRightEdge() async throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let state = try await replayed()
        let out = directory.appendingPathComponent("narrow.png")
        let options = try PreviewOptions.parse(replay() + ["--capture", out.path, "--capture-size", "760x900", "--appearance", "dark"])
        #expect(options.captureSize == narrow)
        try NativeCapture.write(options, service: state)
        let png = try Data(contentsOf: out)
        Attachment.record(Attachment(png, named: "layout-760x900-dark.png"))
        let picture = try Drawn(png)
        #expect(picture.wide == 760 && picture.high == 900)
        // Nothing is drawn into the right margin, which is where a clipped line would run, and the content reaches
        // it: a hairline ends on the last column before the margin, as it does at 1077 in the default capture (S-37, S-116).
        let margin = 760 - Int(CardLayout.margin)
        #expect(!(margin + 1..<760).contains { picture.drawn(column: $0, rows: 0..<900) })
        #expect(picture.extent.left == 22 && picture.extent.right == margin - 1, Comment(rawValue: "\(picture.extent)"))
        // The header is where it is in any capture, and stays in the picture; so does the footer, with room under it,
        // where the height leaves the room under the pools it had before the ghosts.
        #expect(picture.titleStart == 55 && Drawn.headerInk.contains(picture.extent.top))
        // Since S-117 the board's row of places, two lines at 760, stands above the pools: that height is about 250 points more.
        let roomyBoard = CaptureSize(width: 760, height: roomyNarrow.height + 250)
        let roomy = try Drawn(NativeCapture.png(CardContent.service(state).showing(.overview), appearance: .dark, size: roomyBoard))
        let bottom = roomyBoard.size.height
        #expect(roomy.extent.bottom < Int(bottom) - 12 && !(Int(bottom) - 12..<Int(bottom)).contains { roomy.drawn(row: $0, columns: 0..<760) },
                Comment(rawValue: "\(roomy.extent)"))
        // The same content: every held tile of a wide capture is in a narrow one, each still wide enough to read. Since S-117
        // the board's row takes the top of both and the pools run off the bottom of the default sizes, so both are tall.
        let held = try #require(Palette.held.value(in: .dark))
        let content = CardContent.service(state).showing(.overview)
        let before = try Capture(NativeCapture.png(content, appearance: .dark, size: CaptureSize(width: 1100, height: 1400))).tiles(held)
        let tiles = try Capture(NativeCapture.png(content, appearance: .dark, size: CaptureSize(width: 760, height: 1700))).tiles(held)
        #expect(tiles.count == before.count && !tiles.isEmpty, Comment(rawValue: "\(tiles.count) of \(before.count)"))
        #expect(tiles.allSatisfy { $0.left >= 22 && $0.right <= margin && $0.wide >= Int(SlotTile.minimumWidth) - 1 })
        // Every other card the launcher can capture keeps to the same margin at that size.
        let pairing = try PairingReplay.run(PairingReplay.load(fixture("pairing-replay.json")))
        let workers = try ReadinessReplay.run(ReadinessReplay.load(fixture("readiness-replay.json")))
        let freshness = try FreshnessReplay.run(fixture("freshness-stale.jsonl"))
        var cards: [(String, CardContent)] = [
            ("fixture", FixturePresentation(.active).content), ("pairing", .pairing(pairing)), ("workers", .workers(workers)),
            ("partition", .partition(try PartitionReplay.run("plan"))), ("setup", .service(.setup(.missingFromApp))),
            ("freshness", CardContent.freshnessReplay(freshness).showing(.overview)),
        ]
        for destination in [Destination.queues, .inspector] { cards.append((destination.rawValue, CardContent.service(state).showing(destination))) }
        for (name, card) in cards {
            for language in languages {
                let other = try Drawn(NativeCapture.png(card, language: language, appearance: .dark, size: narrow))
                #expect(other.wide == 760 && other.high == 900, Comment(rawValue: name))
                #expect(!(margin + 1..<760).contains { other.drawn(column: $0, rows: 0..<900) }, Comment(rawValue: "\(name) \(language)"))
            }
        }
        for language in languages {
            let other = try Drawn(NativeCapture.png(content, language: language, appearance: .dark, size: narrow))
            #expect(!(margin + 1..<760).contains { other.drawn(column: $0, rows: 0..<900) } && Drawn.headerInk.contains(other.extent.top), Comment(rawValue: language))
        }
    }

    @Test func widthsUnderOneThousandAreCompactAndCompactPutsDevicesUnderThePools() async throws {
        #expect(CardLayout.compactBelow == 1000)
        for width: CGFloat in [1, 320, 760, 999, 999.5] { #expect(CardLayout.sizeClass(width: width) == .compact, Comment(rawValue: "\(width)")) }
        for width: CGFloat in [1000, 1100, 1400, 8000] { #expect(CardLayout.sizeClass(width: width) == .wide, Comment(rawValue: "\(width)")) }
        #expect(CardLayout(size: narrow.size).sizeClass == .compact && CardLayout(size: CGSize(width: 1400, height: 900)).sizeClass == .wide)
        // The class follows the width alone: a short wide card is wide and a tall narrow one compact.
        #expect(CardLayout(size: CGSize(width: 1100, height: 300)).sizeClass == .wide && CardLayout(size: CGSize(width: 760, height: 3000)).sizeClass == .compact)

        let content = CardContent.service(try await replayed()).showing(.overview)
        var bare = content
        bare.devices = nil
        let held = try #require(Palette.held.value(in: .dark))
        // Tall enough for everything: the pools are drawn first and whole, and the devices are all beneath the last of them.
        let tall = CaptureSize(width: 760, height: 1400)
        let png = try NativeCapture.png(content, appearance: .dark, size: tall)
        Attachment.record(Attachment(png, named: "layout-760x1400-dark.png"))
        let with = try Drawn(png), without = try Drawn(NativeCapture.png(bare, appearance: .dark, size: tall))
        let devices = try #require(try with.difference(from: without))
        let lowestTile = try #require(try Capture(png).tiles(held).map(\.bottom).max())
        #expect(devices.top > lowestTile, Comment(rawValue: "devices from \(devices.top), tiles to \(lowestTile)"))
        // They take the card's whole width there: no second column, so no bare gap where the wide card has one.
        #expect(devices.left <= 40 && devices.right > 600, Comment(rawValue: "\(devices)"))
        #expect(with.gap(around: 24 + Int(CardLayout(size: tall.size).hostColumn) + 12) == nil)
        #expect(try Capture(png).tiles(held).allSatisfy { $0.bottom < devices.top })
        // Since S-49 the wide card at the same height puts them under the pools too: on the branch beneath the Studio's track,
        // in its column, and never beside it in the host's.
        // Since S-120 the merge queues stand under both columns and move with the taller, so both are read without them.
        let roomy = CaptureSize(width: 1100, height: 1400)
        var queueless = content
        queueless.queues?.merge = []
        var queuelessBare = queueless
        queuelessBare.devices = nil
        let roomyPNG = try NativeCapture.png(queueless, appearance: .dark, size: roomy)
        let beside = try #require(try Drawn(roomyPNG).difference(from: Drawn(NativeCapture.png(queuelessBare, appearance: .dark, size: roomy))))
        let lowestWide = try #require(try Capture(roomyPNG).tiles(held).map(\.bottom).max())
        #expect(beside.left >= 486 && beside.top > lowestWide, Comment(rawValue: "\(beside) under \(lowestWide)"))
        // A panel that is beside the host card when wide is under it when compact: the host card spans the width.
        let pairing = CardContent.pairing(try PairingReplay.run(PairingReplay.load(fixture("pairing-replay.json"))))
        let panel = try Drawn(NativeCapture.png(pairing, appearance: .dark, size: narrow))
        let pairingGap = try Drawn(NativeCapture.png(pairing, appearance: .dark)).gap(around: 475)
        // S-39: the pairing rows have no box, so nothing is drawn at 487 where its border stood; the gap is the columns' own, as the overview's.
        // Since S-41 the host's hairline, which ends at 463, is above the rows the gap is read in, so the gap starts there.
        // Since S-116 the margin is 22 (D-52), so the hairline ends at 461 and the pools column starts at 486.
        #expect(pairingGap == 461...485, Comment(rawValue: "\(String(describing: pairingGap))"))
        #expect(panel.gap(around: 24 + Int(CardLayout(size: narrow.size).hostColumn) + 12) == nil)
        #expect((119..<160).contains { panel.ink(700, $0) })
    }

    @Test func aCompactOverviewGivesThePoolsTheWholeWidthAndPutsAnUnreadDeviceSectionUnderThem() throws {
        // Built in memory, reading no file: one pool of twelve held places, and no device read. Its capacity is one more than it
        // lists, so it is not closed (S-35) and each of its tiles is its own patch to count.
        let claims = (1...12).map {
            ResourceRowsContent.Claim(id: "slot-\($0)", lease: "occupied", label: "job \($0)", liveness: "live", ageSeconds: 60, workload: nil,
                                      reason: nil, exclusive: false, processID: nil, runnerPID: nil)
        }
        let pool = ResourceRowsContent.Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: "build-lease", state: "available",
                                            capacity: 13, capacityOrigin: "configuration", held: 12, unknown: 0, free: 0, claims: claims,
                                            slots: claims.map(\.id), members: [], waitsRecorded: true, waiting: 0)
        let resources = ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: [pool])
        var content = CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                                     resources: ResourceReading(resources: resources, queues: .notObserved)))).showing(.overview)
        let held = try #require(Palette.held.value(in: .dark))
        /// How many tiles each line of the pool holds, top line first.
        func lines(_ png: Data) throws -> [Int] {
            Dictionary(grouping: try Capture(png).tiles(held), by: \.top).sorted { $0.key < $1.key }.map(\.value.count)
        }
        let standard = try NativeCapture.png(content, appearance: .dark), compact = try NativeCapture.png(content, appearance: .dark, size: narrow)
        Attachment.record(Attachment(compact, named: "layout-760x900-twelve-dark.png"))
        // Since S-117 the numbered pool is the board's row across the card's whole width in both: six of its places to a
        // line at 1100, four at 760, wrapping in order.
        let wideLines = try lines(standard), compactLines = try lines(compact)
        #expect(wideLines == [6, 6] && compactLines == [4, 4, 4], Comment(rawValue: "\(wideLines) \(compactLines)"))
        let picture = try Drawn(compact), margin = 760 - Int(CardLayout.margin)
        #expect(picture.wide == 760 && picture.high == 900 && Drawn.headerInk.contains(picture.extent.top) && picture.titleStart == 55)
        #expect(!(margin + 1..<760).contains { picture.drawn(column: $0, rows: 0..<900) } && picture.extent.right == margin - 1, Comment(rawValue: "\(picture.extent)"))
        let tiles = try Capture(compact).tiles(held)
        #expect(tiles.allSatisfy { $0.left >= 22 && $0.right <= margin && $0.wide >= Int(SlotTile.minimumWidth) - 1 })
        // The board's row stands at the top in both, under its headline: the first place is as high compact as wide.
        let firstWide = try #require(try Capture(standard).tiles(held).map(\.top).min()), firstCompact = try #require(tiles.map(\.top).min())
        #expect(abs(firstCompact - firstWide) <= 1, Comment(rawValue: "\(firstWide) \(firstCompact)"))
        // `showing(.overview)` gives a card with no device read a device section that says so. It is drawn under
        // the last line of tiles, and taking it away moves nothing above it.
        #expect(content.devices != nil)
        content.devices = nil
        let without = try NativeCapture.png(content, appearance: .dark, size: narrow)
        let devices = try #require(try picture.difference(from: Drawn(without)))
        let lowest = try #require(tiles.map(\.bottom).max())
        #expect(devices.top > lowest && devices.left <= 40, Comment(rawValue: "\(devices) under \(lowest)"))
        #expect(try lines(without) == compactLines)
        // Wide, the same section is beneath the Studio's track, in the pools column, and not in the host's (S-49).
        let beside = try #require(try Drawn(standard).difference(from: Drawn(NativeCapture.png(content, appearance: .dark))))
        let lowestStandard = try #require(try Capture(standard).tiles(held).map(\.bottom).max())
        #expect(beside.left >= 486 && beside.top > lowestStandard, Comment(rawValue: "\(beside) under \(lowestStandard)"))
    }

    @Test func aRenderShowsTheDeviceRowsItsHeightHasRoomFor() async throws {
        let mixed = PhysicalDeviceContent(try DeviceReport.decode(try Data(contentsOf: fixture("devices-mixed.json"))), failure: nil, ageSeconds: nil)
        #expect(mixed.devices.count == 5)
        // Wide: every point of height beyond the default capture's is room for device rows, and a shorter card has less.
        let taller = CardLayout(size: CGSize(width: 1100, height: 900)), shorter = CardLayout(size: CGSize(width: 1100, height: 700))
        for lines in [0, 2, 6] {
            #expect(taller.deviceRoom(hostLines: lines) == PhysicalDeviceRows.renderHeight(hostLines: lines) + 140)
            #expect(shorter.deviceRoom(hostLines: lines) == PhysicalDeviceRows.renderHeight(hostLines: lines) - 60)
        }
        // Beneath a busy host card the default capture has room for one row; 340 points more is room for others.
        #expect(PhysicalDeviceRows.fitted(mixed, height: CardLayout().deviceRoom(hostLines: 6)) == 1)
        #expect(PhysicalDeviceRows.fitted(mixed, height: CardLayout(size: CGSize(width: 1100, height: 1100)).deviceRoom(hostLines: 6)) > 1)
        // The host column keeps its share of the width, and has none where there is no width to share.
        #expect(CardLayout(size: CGSize(width: 1400, height: 900)).hostColumn == 568 && CardLayout(size: CGSize(width: 1000, height: 760)).hostColumn == 397)
        #expect(CardLayout(size: CGSize(width: 40, height: 40)).hostColumn == 0 && CardLayout(size: .zero).hostColumn == 0)
        // Compact: the rooms tried are for every count of rows from all of them down to one, most first.
        let rooms = CardLayout.deviceRooms(mixed, within: 900)
        #expect(rooms.map { PhysicalDeviceRows.fitted(mixed, height: $0) } == [5, 4, 3, 2, 1], Comment(rawValue: "\(rooms)"))
        #expect(rooms == rooms.sorted(by: >) && rooms.first == 900)
        // A card too short for them all starts lower down the same list, and one with no height tries the one-row form.
        #expect(CardLayout.deviceRooms(mixed, within: 120).map { PhysicalDeviceRows.fitted(mixed, height: $0) }.last == 1)
        #expect(CardLayout.deviceRooms(mixed, within: 0) == [0] && CardLayout.deviceRooms(mixed, within: -50) == [0])
        // No device read is one form with no row in it.
        #expect(CardLayout.deviceRooms(.notObserved, within: 900) == [900])

        // In the pictures: a taller wide capture draws further down the device column than a shorter one does. Since S-117
        // the board's row stands above the lower regions, so the default capture's height had no room left for the device
        // rows and the two heights compared were both taller. Since S-119 the track draws no block, so the default capture
        // has room for some of them again, and a taller one draws them all.
        // Since S-123 a device row is 43 points and the default capture shows all five of the replay's beside the meters and the
        // host, so the pictures are read with each device listed twice: ten rows, more than either column has room for.
        var content = CardContent.service(try await replayed()).showing(.overview)
        let listed = content.devices?.devices ?? []
        content.devices?.devices += listed.map { device in
            PhysicalDeviceContent.Device(id: device.id + "-B", aliases: device.aliases, configured: device.configured, pool: device.pool, state: device.state,
                                         connection: device.connection, readiness: device.readiness, lock: device.lock, name: device.name, model: device.model,
                                         osVersion: device.osVersion, connectionState: device.connectionState, transport: device.transport,
                                         developerMode: device.developerMode, lastKnownState: device.lastKnownState,
                                         lastKnownAgeSeconds: device.lastKnownAgeSeconds, claim: device.claim, lease: device.lease, holder: device.holder,
                                         waitingState: device.waitingState, waiting: device.waiting)
        }
        var bare = content
        bare.devices = nil
        func devices(_ size: CaptureSize) throws -> Drawn.Box {
            try #require(try Drawn(NativeCapture.png(content, appearance: .dark, size: size)).difference(from: Drawn(NativeCapture.png(bare, appearance: .dark, size: size))))
        }
        let standard = try devices(.standard), high = try devices(CaptureSize(width: 1100, height: 1100))
        #expect(high.top == standard.top && high.bottom > standard.bottom + 50, Comment(rawValue: "\(standard) \(high)"))
        // A compact capture too short for every row still draws the pools whole and the header where it is; the
        // devices get what is left, and say how many rows they left out. Since S-117 the board's row of six places, two lines
        // of four and two at 760, stands above the pools: the capture is that much taller (about 250 points) to leave the
        // devices the same room.
        let roomyBoard = CaptureSize(width: 760, height: roomyNarrow.height + 250)
        let short = try NativeCapture.png(content, appearance: .dark, size: roomyBoard)
        let all = try NativeCapture.png(content, appearance: .dark, size: CaptureSize(width: 760, height: 1700))
        let held = try #require(Palette.held.value(in: .dark))
        #expect(try Capture(short).tiles(held).count == Capture(all).tiles(held).count)
        #expect(try Drawn.headerInk.contains(Drawn(short).extent.top) && Drawn(short).titleStart == 55)
        let fewer = try devices(roomyBoard), every = try devices(CaptureSize(width: 760, height: 1700))
        #expect(fewer.top == every.top && fewer.bottom - fewer.top < every.bottom - every.top, Comment(rawValue: "\(fewer) \(every)"))
        // What moves with the section (its rows, the line that says how many were left out, and the footer after it) ends
        // above the bottom margin. Since S-49 an allowance is one line on the track and not a pool row, which leaves the
        // devices room here for one row where before there was room only for the section's title and count.
        #expect(fewer.bottom < Int(roomyBoard.size.height) - Int(CardLayout.margin), Comment(rawValue: "\(fewer)"))
    }

    // MARK: The option

    @Test func aSizeThatIsNotAWidthAndAHeightIsAUsageError() throws {
        #expect(CaptureSize("760x900") == narrow && CaptureSize("1100x760") == wide)
        #expect(CaptureSize("1x1") == CaptureSize(width: 1, height: 1) && CaptureSize("8000x8000") == CaptureSize(width: 8000, height: 8000))
        // A number is read as a number: zeros before it change nothing, and one too long to be a number is refused.
        #expect(CaptureSize("0760x0900") == narrow && CaptureSize("000001x1") == CaptureSize(width: 1, height: 1))
        #expect(CaptureSize("99999999999999999999999x900") == nil && CaptureSize("0000x900") == nil)
        #expect(narrow.size == CGSize(width: 760, height: 900))
        let refused = ["0x0", "0x900", "760x0", "760x", "760", "x900", "x", "", "axb", "760xabc", "abcx900", "760x900x2", "760X900", "760×900",
                       " 760x900", "760x900 ", "760 x900", "-760x900", "760x-900", "+760x900", "760.5x900", "760x9e2", "8001x900", "760x8001",
                       "76000x900", "７６０x900", "760x900px"]
        for word in refused {
            #expect(CaptureSize(word) == nil, Comment(rawValue: word))
            #expect(throws: PreviewError.invalidCaptureSize, Comment(rawValue: word)) {
                try PreviewOptions.parse(["--fixture", "idle", "--capture", "/o.png", "--capture-size", word])
            }
        }
        // The option with nothing after it is the same error, wherever a capture is named.
        #expect(throws: PreviewError.invalidCaptureSize) { try PreviewOptions.parse(["--capture", "/o.png", "--capture-size"]) }
        #expect(throws: PreviewError.invalidCaptureSize) { try PreviewOptions.parse(["--capture-size"]) }
        // A size is the size of a capture: with none to draw, nothing would read it.
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(["--capture-size", "760x900"]) }
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(["--fixture", "idle", "--capture-size", "760x900"]) }
        // Named twice, the later one stands, as with every other option.
        #expect(try PreviewOptions.parse(["--capture", "/o.png", "--capture-size", "1x1", "--capture-size", "760x900"]).captureSize == narrow)
        // The answer says what the option takes. It is the launcher's own diagnostic: the catalog gains no key for it.
        #expect(CaptureSize.usage == "--capture-size takes <width>x<height> in whole points, each from 1 to 8000")
        for language in languages {
            #expect(PreviewStrings.bundle(language).localizedString(forKey: CaptureSize.usage, value: "MISSING", table: nil) == "MISSING")
        }
    }

    @Test func theSizeComposesWithTheAppearanceTheMotionStripAndEveryKindOfCapture() async throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let state = try await replayed("pools-full.json")
        func capture(_ name: String, _ options: [String]) throws -> Drawn {
            let out = directory.appendingPathComponent(name)
            try NativeCapture.write(PreviewOptions.parse(replay("pools-full.json") + ["--capture", out.path] + options), service: state)
            return try Drawn(Data(contentsOf: out))
        }
        // Either appearance at the size asked for, in either order of the two options.
        let dark = try capture("dark.png", ["--capture-size", "760x900", "--appearance", "dark"])
        let light = try capture("light.png", ["--appearance", "light", "--capture-size", "760x900"])
        for (picture, isDark) in [(dark, true), (light, false)] {
            #expect(picture.wide == 760 && picture.high == 900)
            let corners = [(2, 2), (757, 2), (2, 897), (757, 897)].map { picture.brightness($0.0, $0.1) }
            #expect(corners.allSatisfy { isDark ? $0 < 0.5 : $0 > 0.5 }, Comment(rawValue: "\(corners)"))
        }
        // With no appearance it is the dark one, as at the default size (S-40).
        #expect(try capture("plain.png", ["--capture-size", "760x900"]).largestStep(to: dark) <= 1)
        // A strip is that many frames of the size asked for, under the band that labels them.
        let band = Int(MotionStripMetrics.labelHeight)
        let from = ["--motion-from", fixture("pools-partial.json").path]
        let strip = try capture("strip.png", from + ["--motion-strip", "2", "--capture-size", "760x900"])
        #expect(strip.wide == 2 * 760 && strip.high == 900 + band)
        #expect(try capture("strip-default.png", from + ["--motion-strip", "2"]).wide == 2 * 1100)
        // An export draws nothing, so a size beside it changes nothing.
        let told = directory.appendingPathComponent("told.json"), untold = directory.appendingPathComponent("untold.json")
        try NativeCapture.write(PreviewOptions.parse(replay() + ["--capture", told.path, "--capture-format", "inspector-json", "--capture-size", "760x900"]), service: state)
        try NativeCapture.write(PreviewOptions.parse(replay() + ["--capture", untold.path, "--capture-format", "inspector-json"]), service: state)
        #expect(try Data(contentsOf: told) == Data(contentsOf: untold))
        // The size reaches every kind of capture the launcher writes, not only the service's.
        let pairingFile = fixture("pairing-replay.json"), readinessFile = fixture("readiness-replay.json"), journal = fixture("freshness-stale.jsonl")
        let pairing = try PairingReplay.run(PairingReplay.load(pairingFile))
        let workers = try ReadinessReplay.run(ReadinessReplay.load(readinessFile))
        let freshness = try FreshnessReplay.run(journal)
        let partition = try PartitionReplay.run("plan")
        let writes: [(name: String, source: [String], write: (PreviewOptions) throws -> Void)] = [
            ("pairing", ["--pairing-replay", pairingFile.path], { try NativeCapture.write($0, pairing: pairing) }),
            ("readiness", ["--readiness-replay", readinessFile.path], { try NativeCapture.write($0, workers: workers) }),
            ("freshness", ["--freshness-replay", journal.path, "--destination", "queues"], { try NativeCapture.write($0, freshness: freshness) }),
            ("partition", ["--partition-fixture", "plan"], { try NativeCapture.write($0, partition: partition) }),
            ("fixture", ["--fixture", "idle"], { try NativeCapture.write($0) }),
        ]
        for (name, source, write) in writes {
            let out = directory.appendingPathComponent(name + ".png")
            try write(PreviewOptions.parse(source + ["--capture", out.path, "--capture-size", "1400x900"]))
            let picture = try Drawn(Data(contentsOf: out))
            #expect(picture.wide == 1400 && picture.high == 900, Comment(rawValue: name))
            #expect(!(1400 - Int(CardLayout.margin)..<1400).contains { picture.drawn(column: $0, rows: 0..<900) }, Comment(rawValue: name))
        }
        // Wider than the default, the two columns keep their shares: the gap is where the host's 568 points end. Since S-37 no
        // box border crosses a column into the gap or the margin. Since S-49 no device row fills the host's column to its
        // last point, so the gap starts one point sooner. Since S-65 the merge queues' hairline does, so it starts at 592.
        // Since S-116 the margin is 22 (D-52): the gap is 590 to 613 and the drawing ends at 1377. Since S-117 the row of places
        // crosses both columns above them, so the gap is read below the row; since S-118 below its waiting line, from 309.
        // Since S-120 the merge queues' rule crosses both columns under them, at 733 here, so the gap is read above it.
        // Since S-123 the replay's five device rows fit beside the meters and the host, so the rule is where the default
        // capture's is, at 663, and the gap ends at the machines heading's first ink.
        let roomy = try capture("roomy.png", ["--capture-size", "1400x900", "--appearance", "dark"])
        #expect(roomy.gap(around: 604, rows: 309..<663) == 590...614 && roomy.extent.right == 1377,
                Comment(rawValue: "\(String(describing: roomy.gap(around: 604, rows: 309..<663))) \(roomy.extent)"))
    }

    // MARK: The window

    @Test func theWindowOpensAtTheDefaultCapturesFrameAndTheCardFillsWhateverFrameItIsGiven() throws {
        // The window opens first at the frame the card used to carry itself (S-68), and from then on is the size it is made.
        #expect(WindowLayout.first == CaptureSize.standard && WindowLayout.first.size == CGSize(width: 1100, height: 760))
        // The window's card scrolls, and is laid out for the window's own size.
        let content = FixturePresentation(.active).content
        #expect(StudioCard(content: content, scrolling: true).layout == CardLayout(size: WindowLayout.first.size, scrolling: true))
        #expect(WindowLayout.card(WindowLayout.first.size) == CardLayout(size: WindowLayout.first.size, scrolling: true))
        #expect(WindowLayout.card(CGSize(width: 1400, height: 900)) == CardLayout(size: CGSize(width: 1400, height: 900), scrolling: true))
        #expect(StudioCard(presentation: FixturePresentation(.active)).layout == CardLayout(size: CaptureSize.standard.size, scrolling: false))
        #expect(CardLayout(scrolling: true) != CardLayout(scrolling: false))
        func render(_ view: some View) throws -> Drawn {
            let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
            renderer.scale = 1
            var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
            try #require(NSAppearance(named: .aqua)).performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
            return try Drawn(try encoded.get())
        }
        let capture = try Drawn(NativeCapture.png(content, appearance: .light))
        // Shown with no frame at all, the card is the default capture's size and its picture.
        let unframed = try render(StudioCard(content: content))
        let apart = try unframed.largestStep(to: capture)
        #expect(unframed.wide == 1100 && unframed.high == 760 && apart <= 1)
        // In the frame the window first opens at, it is that picture too: nothing in the window moved.
        let first = try render(StudioCard(content: content).frame(width: WindowLayout.first.size.width, height: WindowLayout.first.size.height))
        #expect(try first.largestStep(to: capture) <= 1)
        // In any other frame it fills that frame: its surface reaches all four corners and its footer the bottom.
        for size in [CGSize(width: 760, height: 900), CGSize(width: 1400, height: 500)] {
            let dark = ImageRenderer(content: StudioCard(content: content, layout: CardLayout(size: size)).frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark))
            dark.scale = 1
            var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
            try #require(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(dark.nsImage) } }
            let filled = try Drawn(try encoded.get())
            #expect(filled.wide == Int(size.width) && filled.high == Int(size.height))
            let corners = [(2, 2), (filled.wide - 3, 2), (2, filled.high - 3), (filled.wide - 3, filled.high - 3)].map { filled.brightness($0.0, $0.1) }
            #expect(corners.allSatisfy { $0 < 0.2 }, Comment(rawValue: "\(size) \(corners)"))
            // The host's hairline ends on the last column before the margin (S-37; the card's border crossed one column into it).
            #expect(filled.extent.right == filled.wide - Int(CardLayout.margin) - 1 && filled.titleStart == 55, Comment(rawValue: "\(size) \(filled.extent)"))
        }
    }

    // MARK: The window resizes with its content (S-68)

    /// A pool of `count` held places built in memory, one more of capacity than it lists so it stays open (S-35) and each
    /// tile is its own patch, with no device read and nothing else on the card.
    private func onePool(_ count: Int, label: String = "job") -> CardContent {
        let claims = (1...count).map {
            ResourceRowsContent.Claim(id: "slot-\($0)", lease: "occupied", label: "\(label) \($0)", liveness: "live", ageSeconds: 60, workload: nil,
                                      reason: nil, exclusive: false, processID: nil, runnerPID: nil)
        }
        let pool = ResourceRowsContent.Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: "build-lease", state: "available",
                                            capacity: count + 1, capacityOrigin: "configuration", held: count, unknown: 0, free: 0, claims: claims,
                                            slots: claims.map(\.id), members: [], waitsRecorded: true, waiting: 0)
        let resources = ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: [pool])
        return CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                              resources: ResourceReading(resources: resources, queues: .notObserved)))).showing(.overview)
    }

    @Test func theWindowHasAStatedMinimumNoMaximumAndAFlexibleLayout() {
        // Resizable from the minimum up, with no greatest size, opening first at the default capture's size.
        #expect(WindowLayout.minimum == CaptureSize(width: 640, height: 600) && WindowLayout.maximum == nil)
        #expect(WindowLayout.minimum.width < WindowLayout.first.width && WindowLayout.minimum.height < WindowLayout.first.height)
        // The minimum is compact, so the pools have the whole width there; the first size is wide.
        #expect(CardLayout(size: WindowLayout.minimum.size).sizeClass == .compact && CardLayout(size: WindowLayout.first.size).sizeClass == .wide)
        // The layout follows the size it is given and nothing else: every size is a layout of its own.
        let sizes = [WindowLayout.minimum.size, CGSize(width: 760, height: 900), WindowLayout.first.size, CGSize(width: 1400, height: 900)]
        #expect(Set(sizes.map { "\(WindowLayout.card($0))" }).count == sizes.count && sizes.allSatisfy { WindowLayout.card($0).scrolling })
        // A tile has a greatest width, larger than its least, which the default capture's single places already fill.
        #expect(SlotTile.maximumWidth == 592 && SlotTile.maximumWidth > SlotTile.minimumWidth)
        #expect(CaptureSize.standard.size.width - 2 * CardLayout.margin - CardLayout.gap - CardLayout().hostColumn == SlotTile.maximumWidth)
        #expect(SlotTile.maximumWidth(.accessibility3) > SlotTile.maximumWidth(.large))
        // No string is added.
        for language in languages {
            for name in ["window.minimum", "window.resize", "window.size", "tile.maximum"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: name, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + name))
            }
        }
    }

    @Test func atEveryWidthNothingIsCutAtTheSideAndTheClassIsAsStated() async throws {
        let state = try await replayed("pools-full.json")
        let content = CardContent.service(state).showing(.overview)
        let selected = SlotSelection.select("numbered:slot-2", in: content.resources)
        let sizes: [(CaptureSize, CardLayout.SizeClass)] = [(WindowLayout.minimum, .compact), (CaptureSize(width: 760, height: 900), .compact),
                                                            (CaptureSize(width: 1100, height: 760), .wide), (CaptureSize(width: 1400, height: 900), .wide)]
        for (size, kind) in sizes {
            #expect(CardLayout(size: size.size).sizeClass == kind, Comment(rawValue: "\(size)"))
            // With nothing selected, the drawing ends on the last column before the margin.
            let png = try NativeCapture.png(content, appearance: .dark, size: size)
            Attachment.record(Attachment(png, named: "s68-\(size.width)x\(size.height)-dark.png"))
            let picture = try Drawn(png), margin = size.width - Int(CardLayout.margin)
            let note = Comment(rawValue: "\(size) plain \(picture.extent)")
            #expect(picture.wide == size.width && picture.high == size.height, note)
            #expect(!(margin + 1..<size.width).contains { picture.drawn(column: $0, rows: 0..<size.height) } && picture.extent.right <= margin - 1, note)
            #expect(picture.extent.left == 22 && Drawn.headerInk.contains(picture.extent.top), note)
            // With a place selected each of these sizes opens a sheet (S-126): the board under it is the same board, dimmed, so its ink
            // still starts at the margin (B-40: with a sidebar at 1100 it began at 11, 22 points too wide), and the panel's edge ends on
            // the last column before the margin.
            #expect(InspectorPresentation.choose(CardLayout(size: size.size), places: 6) == .sheet, note)
            let selectedPNG = try NativeCapture.png(content, appearance: .dark, size: size, selection: selected)
            Attachment.record(Attachment(selectedPNG, named: "s68-\(size.width)x\(size.height)-selected-dark.png"))
            let sheet = try Drawn(selectedPNG), shot = try Capture(selectedPNG)
            let sheetNote = Comment(rawValue: "\(size) selected \(sheet.extent)")
            #expect(sheet.wide == size.width && sheet.high == size.height && sheet.extent.left == 22, sheetNote)
            let edge = try #require(Palette.freeEdge.value(in: .dark))
            let edges = try (0..<size.width).filter { Capture.steps(try shot.colour($0, size.height / 2), edge) <= 3 }
            #expect(edges.max() == margin - 1 && edges.min() == margin - Int(InspectorView.width), Comment(rawValue: "\(size) \(edges)"))
        }
    }

    @Test func aSelectedPlaceOpensASheetAtLandscapeSizesAndASidebarOnlyWhereTheRowKeepsItsFullSize() async throws {
        // The rule (STUDIO-BOARD.md § Work): a sheet at landscape size, a side panel only if the numbered places still fit at full size.
        func shown(_ width: Int, _ height: Int, places: Int = 6, size: DynamicTypeSize = .large) -> InspectorPresentation {
            InspectorPresentation.choose(CardLayout(size: CGSize(width: width, height: height)), places: places, size: size)
        }
        #expect(abs(InspectorPresentation.rowWidth(places: 6) - CGFloat(6 * 156 + 5 * 9)) < 0.001)
        #expect(shown(1024, 768) == .sheet && shown(1100, 760) == .sheet && shown(1400, 900) == .sheet && shown(640, 600) == .sheet && shown(760, 900) == .sheet)
        #expect(shown(1440, 900) == .sidebar && shown(2400, 900) == .sidebar)
        // The least width with room for both: six full tiles, their gaps, both margins, the sidebar and the gap before it.
        let least = Int(InspectorPresentation.rowWidth(places: 6) + 2 * CardLayout.margin + InspectorView.width + CardLayout.gap)
        #expect(shown(least, 900) == .sidebar && shown(least - 1, 900) == .sheet, Comment(rawValue: "\(least)"))
        // No count of six is assumed: twelve places need more, and a larger text size needs more.
        #expect(shown(1440, 900, places: 12) == .sheet && shown(2600, 900, places: 12) == .sidebar)
        #expect(shown(1440, 900, size: .accessibility3) == .sheet)
        // The board beside a sidebar is laid out for the width it leaves, and is wide.
        let beside = InspectorPresentation.boardLayout(CardLayout(size: CGSize(width: 1440, height: 900)))
        #expect(beside.size.width == 1440 - InspectorView.width - CardLayout.gap && beside.sizeClass == .wide)
        // At 1440 × 900 the six places stand on one line at full size with the sidebar open, as they do with nothing selected.
        let state = try await replayed("pools-full.json")
        let content = CardContent.service(state).showing(.overview)
        let selected = SlotSelection.select("numbered:slot-2", in: content.resources)
        let held = try #require(Palette.held.value(in: .dark))
        let size = CaptureSize(width: 1440, height: 900)
        for selection in [nil, selected] {
            let png = try NativeCapture.png(content, appearance: .dark, size: size, selection: selection)
            Attachment.record(Attachment(png, named: "s126-1440x900\(selection == nil ? "" : "-selected")-dark.png"))
            let tiles = try Capture(png).tiles(held)
            let top = try #require(tiles.map(\.top).min())
            let line = tiles.filter { abs($0.top - top) <= 1 }
            #expect(line.count == 6 && line.allSatisfy { $0.wide >= Int(InspectorPresentation.fullTileWidth) - 1 },
                    Comment(rawValue: "\(selection == nil ? "plain" : "selected") \(line.map(\.wide))"))
            let picture = try Drawn(png)
            #expect(picture.extent.left == 22 && picture.extent.right <= size.width - Int(CardLayout.margin) - 1, Comment(rawValue: "\(picture.extent)"))
        }
    }

    @Test func atTheMinimumSizeTheHeadlineAndTheFirstLineOfTilesAreInside() async throws {
        let held = try #require(Palette.held.value(in: .dark))
        for pools in ["pools-partial.json", "pools-full.json"] {
            let content = CardContent.service(try await replayed(pools)).showing(.overview)
            let size = WindowLayout.minimum
            let png = try NativeCapture.png(content, appearance: .dark, size: size)
            Attachment.record(Attachment(png, named: "s68-minimum-\(pools).png"))
            let tiles = try Capture(png).tiles(held)
            let top = try #require(tiles.map(\.top).min(), Comment(rawValue: pools))
            let first = tiles.filter { abs($0.top - top) <= 1 }
            // A render also draws the slim line, which the window has in its toolbar: the window has more room than this.
            let margin = size.width - Int(CardLayout.margin)
            #expect(!first.isEmpty && first.allSatisfy { $0.bottom < size.height && $0.left >= 22 && $0.right <= margin }, Comment(rawValue: "\(pools) \(first)"))
            #expect(first.allSatisfy { $0.wide >= Int(SlotTile.minimumWidth) - 1 }, Comment(rawValue: pools))
            // The headline stands above the first line of tiles, in the numbered pool's first line, and is drawn: the rows above
            // the tiles and below the host's lines hold ink, the large numeral among them.
            let picture = try Drawn(png)
            #expect((top - 60..<top).contains { picture.drawn(row: $0, columns: 22..<margin) }, Comment(rawValue: pools))
            #expect(!(margin + 1..<size.width).contains { picture.drawn(column: $0, rows: 0..<size.height) }, Comment(rawValue: pools))
        }
    }

    @Test func aTileStopsGrowingAtItsMaximumAndTheRestOfTheLineIsBare() throws {
        let held = try #require(Palette.held.value(in: .dark))
        func widths(_ content: CardContent, _ size: CaptureSize) throws -> [Int] {
            try Capture(NativeCapture.png(content, appearance: .dark, size: size)).tiles(held).map(\.wide)
        }
        // Since S-117 the numbered places are the board's row: a lone place stops at the row's most and leaves the rest bare.
        for size in [CaptureSize(width: 760, height: 900), CaptureSize.standard, CaptureSize(width: 1400, height: 900), CaptureSize(width: 2400, height: 900)] {
            let shown = try widths(onePool(1), size)
            #expect(shown.count == 1 && shown.allSatisfy { abs($0 - Int(PlaceRow.mostWidth)) <= 1 }, Comment(rawValue: "\(size) \(shown)"))
        }
        // Under the most a wider window gives the tiles more room: six places are wider at 1400 than at 1100, and stop at 2400.
        let at1100 = try widths(onePool(6), .standard), at1400 = try widths(onePool(6), CaptureSize(width: 1400, height: 900))
        let at2400 = try widths(onePool(6), CaptureSize(width: 2400, height: 900))
        #expect(at1100.count == 6 && at1400.count == 6 && at1400.allSatisfy { $0 > at1100.max()! } && at1400.allSatisfy { $0 < Int(PlaceRow.mostWidth) },
                Comment(rawValue: "\(at1100) \(at1400)"))
        #expect(at2400.count == 6 && at2400.allSatisfy { abs($0 - Int(PlaceRow.mostWidth)) <= 1 }, Comment(rawValue: "\(at2400)"))
    }

    @Test func aPoolsLineCountNeverRisesAsTheWindowWidensWithinEachLayout() throws {
        let held = try #require(Palette.held.value(in: .dark))
        let content = onePool(12)
        func lines(_ width: Int) throws -> Int {
            let png = try NativeCapture.png(content, appearance: .dark, size: CaptureSize(width: width, height: 640))
            return Set(try Capture(png).tiles(held).map(\.top)).count
        }
        // Each width gives one count, drawn twice the same: nothing flickers at a boundary.
        for width in [700, 760, 1000, 1180] { #expect(try lines(width) == lines(width), Comment(rawValue: "\(width)")) }
        // Since S-117 the numbered row spans the card at every width, so from the minimum up the count only ever falls: the
        // host's column coming beside the other pools at the threshold takes nothing from the row.
        let run = try stride(from: WindowLayout.minimum.width, through: 1400, by: 12).map { ($0, try lines($0)) }
        for (one, next) in zip(run, run.dropFirst()) {
            #expect(next.1 <= one.1, Comment(rawValue: "\(one.0): \(one.1) lines, \(next.0): \(next.1)"))
        }
        #expect(run.first!.1 > run.last!.1, Comment(rawValue: "\(run)"))
        // The count drawn is the row's own arithmetic.
        for (width, count) in run { #expect(count == PlaceRow.lines(12, width: CGFloat(width) - 2 * CardLayout.margin), Comment(rawValue: "\(width)")) }
    }

    // MARK: Six stable places across the window (S-117)

    @Test func at1024SixOccupiedPlacesFormOneYellowRowAcrossTheBoardInSlotOrder() async throws {
        let held = try #require(Palette.held.value(in: .dark))
        let content = CardContent.service(try await replayed("pools-full.json")).showing(.overview)
        let size = CaptureSize(width: 1024, height: 768)
        let png = try NativeCapture.png(content, appearance: .dark, size: size)
        Attachment.record(Attachment(png, named: "s117-full-1024-dark.png"))
        let row = try Capture(png).tiles(held).filter { abs($0.top - 113) <= 1 }.sorted { $0.left < $1.left }
        // Six tiles about 156 × 115, 9 points apart, from the left margin to the right one, on one line.
        #expect(row.count == 6 && row.allSatisfy { (154...157).contains($0.wide) && (114...116).contains($0.high) }, Comment(rawValue: "\(row)"))
        #expect(row.first?.left == 22 && (1000...1002).contains(row.last?.right ?? 0), Comment(rawValue: "\(row)"))
        for (one, next) in zip(row, row.dropFirst()) { #expect((164...166).contains(next.left - one.left), Comment(rawValue: "\(one) \(next)")) }
        // Nothing stands beside the sixth: no ghost, no queue, and nothing past the margin.
        let picture = try Drawn(png)
        let last = try #require(row.last)
        #expect(!((last.right + 1)..<size.width).contains { picture.drawn(column: $0, rows: last.top..<(last.bottom + 1)) })
        // In slot order: the tiles' keys, left to right, are the numbered pool's places in its owner's order.
        let pool = try #require(content.resources?.headlinePool)
        let grid = try drawn(StudioCard(content: content, layout: CardLayout(size: size.size)), size: size).grid
        let cells = grid.cells.filter { $0.pool == pool.id }
        #expect(cells.map(\.key) == ResourceRowsContent.places(pool).map { SlotSelection.key(pool: pool.id, place: $0.id) })
        #expect(Set(cells.map { Int($0.frame.minY.rounded()) }).count == 1 && cells.map(\.frame.minX) == cells.map(\.frame.minX).sorted())
        // The headline says the pool is full.
        #expect(ResourceRows.atCapacity(try #require(content.resources)))
    }

    @Test func oneAndSixPlacesFitAcrossASeventhWrapsInOrderAndWiderRowsGrow() throws {
        let width = CGFloat(1024) - 2 * CardLayout.margin
        // At 1024 points one and six fit across, with no horizontal scroll; a seventh wraps onto a second line.
        #expect(PlaceRow.perLine(1, width: width) == 1 && PlaceRow.perLine(6, width: width) == 6 && PlaceRow.perLine(7, width: width) == 6)
        #expect(PlaceRow.lines(6, width: width) == 1 && PlaceRow.lines(7, width: width) == 2)
        #expect(6 * PlaceRow.leastWidth + 5 * PlaceRow.gap <= width && abs(PlaceRow.tileWidth(perLine: 6, width: width) - 156) < 1)
        // Wider rows respond to the space: at 1440 six tiles are wider, and thirteen places take two lines, not a count of six.
        let wider = CGFloat(1440) - 2 * CardLayout.margin
        #expect(PlaceRow.tileWidth(perLine: 6, width: wider) > PlaceRow.tileWidth(perLine: 6, width: width))
        #expect(PlaceRow.perLine(13, width: wider) == 8 && PlaceRow.lines(13, width: wider) == 2 && PlaceRow.perLine(0, width: wider) == 0)
        // A larger text size gives each tile more room, so fewer fit.
        #expect(PlaceRow.perLine(6, width: width, size: .accessibility1) < 6)
        // Drawn: seven places at 1024, the first six on one line in order and the seventh under the first.
        let size = CaptureSize(width: 1024, height: 768)
        let grid = try drawn(StudioCard(content: onePool(7), layout: CardLayout(size: size.size)), size: size).grid
        let cells = grid.cells.filter { $0.pool == "numbered" }
        #expect(cells.map(\.key) == (1...7).map { "numbered:slot-\($0)" }, Comment(rawValue: "\(cells.map(\.key))"))
        let tops = cells.map { Int($0.frame.minY.rounded()) }
        #expect(Set(tops.prefix(6)).count == 1 && tops[6] > tops[0] && abs(cells[6].frame.minX - cells[0].frame.minX) < 1, Comment(rawValue: "\(tops)"))
        #expect(cells.allSatisfy { $0.frame.maxX <= CGFloat(size.width) - CardLayout.margin + 1 })
        // At 1440 the six are wider than at 1024.
        let wide = CaptureSize(width: 1440, height: 900)
        let wideCells = try drawn(StudioCard(content: onePool(6), layout: CardLayout(size: wide.size)), size: wide).grid.cells.filter { $0.pool == "numbered" }
        #expect(wideCells.count == 6 && wideCells.allSatisfy { $0.frame.width > cells[0].frame.width + 40 }, Comment(rawValue: "\(wideCells.map(\.frame))"))
    }

    // MARK: Command-1 to Command-3 (S-71)

    @Test func inACompactLayoutEachShortcutBringsUpItsView() {
        for size in [WindowLayout.minimum.size, CGSize(width: 760, height: 900), CGSize(width: 999, height: 760)] {
            let layout = WindowLayout.card(size)
            #expect(layout.sizeClass == .compact)
            #expect(ViewShortcut.allCases.map { $0.target(in: layout) } == [.view(.overview), .view(.queues), .view(.inspector)], Comment(rawValue: "\(size)"))
        }
    }

    @Test func inAWideLayoutEachShortcutMovesFocusToItsRegion() {
        for size in [CGSize(width: 1000, height: 760), WindowLayout.first.size, CGSize(width: 1400, height: 900)] {
            let layout = WindowLayout.card(size)
            #expect(layout.sizeClass == .wide)
            #expect(ViewShortcut.allCases.map { $0.target(in: layout) } == [.focus(.pools), .focus(.queue), .focus(.sidebar)], Comment(rawValue: "\(size)"))
        }
    }

    @Test func commandThreeWithNothingSelectedSelectsTheFirstNumberedPlace() async throws {
        let content = CardContent.service(try await replayed("pools-partial.json")).showing(.overview)
        let first = try #require(ViewShortcut.inspector.selection(after: nil, in: content.resources))
        #expect(first.key == "numbered:slot-1" && first == SlotSelection.select("numbered:slot-1", in: content.resources))
        // A selection already made stays, and the other two keys select nothing.
        let other = SlotSelection.select("numbered:slot-3", in: content.resources)
        #expect(other != nil && ViewShortcut.inspector.selection(after: other, in: content.resources) == other)
        #expect(ViewShortcut.pools.selection(after: nil, in: content.resources) == nil && ViewShortcut.queue.selection(after: nil, in: content.resources) == nil)
        #expect(ViewShortcut.pools.selection(after: other, in: content.resources) == other && ViewShortcut.queue.selection(after: other, in: content.resources) == other)
        // With no numbered pool in the reading there is nothing to select.
        #expect(ViewShortcut.inspector.selection(after: nil, in: nil) == nil)
    }

    @Test func aShortcutGivesTheSameTargetWhicheverViewIsCurrent() async throws {
        let content = CardContent.service(try await replayed("pools-full.json"))
        for size in [CGSize(width: 760, height: 900), CGSize(width: 1400, height: 900)] {
            let layout = WindowLayout.card(size)
            for shortcut in ViewShortcut.allCases {
                // Whichever view the window shows, the key's target and the selection it makes are the same.
                let targets = Set(Destination.allCases.map { "\(shortcut.target(in: layout))" + "\(String(describing: shortcut.selection(after: nil, in: content.showing($0).resources)))" })
                #expect(targets.count == 1, Comment(rawValue: "\(size) \(shortcut) \(targets)"))
            }
        }
    }

    @Test func theViewMenuHoldsThreeItemsWithCommandOneToThree() {
        #expect(ViewShortcut.allCases.count == 3 && ViewShortcut.allCases.map(\.rawValue) == [1, 2, 3])
        #expect(ViewShortcut.allCases.map(\.key.character) == ["1", "2", "3"] && ViewShortcut.modifiers == .command)
        #expect(ViewShortcut.allCases.map { $0.title() } == ["Pools", "Queue", "Inspector"])
        #expect(Set(ViewShortcut.allCases.map(\.titleKey)) == ["view.shortcut.pools", "view.shortcut.queue", "view.shortcut.inspector"])
    }

    @Test func theThreeTitlesExistInEveryLanguage() {
        for language in languages {
            let titles = ViewShortcut.allCases.map { shortcut in
                PreviewStrings.bundle(language).localizedString(forKey: shortcut.titleKey, value: "MISSING", table: nil)
            }
            #expect(!titles.contains("MISSING") && Set(titles).count == 3, Comment(rawValue: language + " \(titles)"))
            #expect(ViewShortcut.allCases.map { $0.title(language: language) } == titles, Comment(rawValue: language))
        }
    }

    // MARK: A compact window stays above the others (S-69)

    @Test func atTheMeterSizeTheCompactMeterShowsTheCountOneRowOfEveryPlaceTheWaitsAndTheFailure() async throws {
        let content = CardContent.service(try await replayed("pools-full.json")).showing(.overview)
        let size = WindowLayout.meter
        let meter = try drawn(CompactMeter(content: content), size: size)
        // The demonstration: the overview replay, dark, with `--capture-layout compact --capture-size 480x420`, is that picture.
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let out = directory.appendingPathComponent("compact.png")
        try NativeCapture.write(PreviewOptions.parse(replay("pools-full.json") + ["--capture", out.path, "--appearance", "dark",
                                                                                "--capture-layout", "compact", "--capture-size", "480x420"]),
                                service: try await replayed("pools-full.json"))
        let written = try Data(contentsOf: out)
        Attachment.record(Attachment(written, named: "s127-compact-full-dark.png"))
        let shot = try Drawn(written)
        let same = try samePicture(written, meter.png)
        #expect(shot.wide == size.width && shot.high == size.height && same)
        // One mark per numbered place, in slot order, numbered from 01. No count of six is assumed: it is the pool's own.
        let reading = CompactMeter.Reading(content)
        let numbered = try #require(content.resources?.headlinePool)
        let places = ResourceRowsContent.places(numbered)
        #expect(places.count == 6)
        #expect(reading.marks.map(\.number) == (1...places.count).map(PlaceRow.number))
        #expect(reading.marks.map(\.id) == places.map { SlotSelection.key(pool: numbered.id, place: $0.id) })
        // All of them on one row across the card between its margins, wholly inside the meter.
        let frame = CGRect(origin: .zero, size: size.size)
        let cells = try reading.marks.map { mark in try #require(meter.grid.cell(mark.id), Comment(rawValue: mark.id)) }
        #expect(Set(cells.map { $0.frame.minY }).count == 1, Comment(rawValue: "\(cells.map(\.frame))"))
        for cell in cells { #expect(frame.contains(cell.frame), Comment(rawValue: "\(cell.frame)")) }
        let first = try #require(cells.first).frame, last = try #require(cells.last).frame
        #expect(abs(first.minX - CardLayout.margin) <= 1 && abs(last.maxX - (size.size.width - CardLayout.margin)) <= 1)
        #expect(abs(first.height - CompactMeter.markHeight) <= 1, Comment(rawValue: "\(first)"))
        // Every place is held in this reading: six yellow marks, each the held colour across most of it.
        let held = try #require(Palette.held.value(in: .dark))
        let picture = try Capture(meter.png)
        let marks = try picture.tiles(held).filter { $0.top >= Int(first.minY) - 1 && $0.bottom <= Int(first.maxY) + 1 }
        #expect(marks.count == places.count, Comment(rawValue: "\(marks.map { ($0.left, $0.top, $0.wide, $0.high) })"))
        // The count stands above them under the header's rule, and "Build slots" with it.
        let drawnMeter = try Drawn(meter.png)
        #expect((Int(BoardHeader.contentTop)..<Int(first.minY)).contains { drawnMeter.drawn(row: $0, columns: 22..<(size.width - 22)) })
        #expect(PreviewStrings.text(CompactMeter.titleKey) == "Build slots")
        // How many wait, under the marks: the line's heading alone, in the board's words.
        #expect(reading.waiting.state == .waiting && reading.waiting.heading == ResourceText.count(WaitingLine.countKey, reading.waiting.entries.count))
        let waitRows = Int(last.maxY) + 1..<Int(last.maxY + CompactMeter.waitingHeight)
        #expect(waitRows.contains { drawnMeter.drawn(row: $0, columns: 22..<200) })
        // Nothing needs action in this replay: no alert, and nothing drawn under the waits.
        #expect(reading.failing.isEmpty && reading.connection == nil)
        let alertRows = Int(last.maxY + CompactMeter.waitingHeight)..<size.height
        #expect(!alertRows.contains { drawnMeter.drawn(row: $0, columns: 0..<size.width) })
        // A runner whose last batch went red is the one actionable failure, in the attention role under the waits, and it is
        // all that changes: no queue column and no sidebar come with it.
        let red = CardContent.service(try await replayed("pools-full.json", runner: "lockkeeper/after-red.json")).showing(.overview)
        let failing = CompactMeter.Reading(red)
        #expect(failing.failing.count == 1 && failing.failing.allSatisfy { RunnerSummary($0).failure != nil })
        let redPng = try drawn(CompactMeter(content: red), size: size).png
        Attachment.record(Attachment(redPng, named: "s127-compact-failure-dark.png"))
        let attention = try Capture(redPng).matcher(try #require(Palette.attention.value(in: .dark)))
        #expect(alertRows.reduce(0) { sum, y in sum + (22..<(size.width - 22)).filter { attention($0, y) }.count } > 20)
        let changed = try #require(try Drawn(redPng).difference(from: drawnMeter))
        #expect(changed.top >= alertRows.lowerBound, Comment(rawValue: "\(changed)"))
        // A place's mark is spoken with its number and the tile's own words.
        #expect(reading.marks.first?.spoken.hasPrefix("Slot 01, ") == true)
    }

    @Test func expandStaysVisibleAtTheHeadersTrailingEdgeHoweverTheCompactWindowIsSized() async throws {
        let content = CardContent.service(try await replayed("pools-full.json")).showing(.overview)
        // The meter's least size, taller, wider and much larger: the compact window can be resized from its least size up.
        for size in [WindowLayout.meter, CaptureSize(width: 480, height: 640), CaptureSize(width: 720, height: 420), CaptureSize(width: 1200, height: 800)] {
            let png = try drawn(CompactMeter(content: content), size: size).png
            Attachment.record(Attachment(png, named: "s127-expand-\(size.width)x\(size.height)-dark.png"))
            let picture = try Drawn(png)
            // The header's last ink is Expand's label, ending at the card's margin less the button's own room: never cut or gone.
            let header = 8..<40
            let right = try #require((0..<picture.wide).last { picture.drawn(column: $0, rows: header) })
            let end = size.width - Int(CardLayout.margin + BoardHeader.buttonPadding.trailing)
            #expect((end - 3...end).contains(right), Comment(rawValue: "\(size) \(right) \(end)"))
            // Its icon and label are one run of ink at least 50 points wide, parted from the Studio's name by more than 14 points.
            var left = right
            while left > 14, (left - 14...left - 1).contains(where: { picture.drawn(column: $0, rows: header) }) { left -= 1 }
            #expect(right - left >= 50, Comment(rawValue: "\(size) \(left)...\(right)"))
        }
        #expect(PreviewStrings.text(CardHeader.expandKey) == "Expand")
    }

    @Test func selectingAMarkOpensItsDetailsOverTheMeterAndClosingReturnsToTheSameMark() async throws {
        let content = CardContent.service(try await replayed("pools-full.json")).showing(.overview)
        let size = WindowLayout.meter
        let key = "numbered:slot-2"
        let selection = try #require(SlotSelection.select(key, in: content.resources))
        let plain = try drawn(CompactMeter(content: content), size: size)
        let open = try drawn(CompactMeter(content: content).environment(\.slotSelection, selection), size: size)
        Attachment.record(Attachment(open.png, named: "s127-compact-selected-dark.png"))
        // The details are the board's sheet (S-126): the panel at the card's trailing margin, the meter dimmed behind it.
        let shown = try Drawn(open.png), before = try Drawn(plain.png)
        #expect(shown.brightness(4, size.height / 2) < before.brightness(4, size.height / 2))
        let edge = try Capture(open.png).matcher(try #require(Palette.freeEdge.value(in: .dark)))
        let panelRight = size.width - Int(InspectorPresentation.sheetInset) - 1
        #expect((0..<size.height).filter { edge(panelRight, $0) }.count > 100)
        #expect((0..<size.height).filter { edge(panelRight - Int(InspectorView.width) + 1, $0) }.count > 100)
        // The meter behind is laid out as it was: the selected mark stands where it stood.
        #expect(open.grid.cell(key)?.frame == plain.grid.cell(key)?.frame)
        // Closing returns to the same meter, still the meter, with the same mark ringed and nothing else changed.
        #expect(CompactMeter.resting(after: selection) == key && CompactMeter.resting(after: nil) == nil)
        let rested = try drawn(CompactMeter(content: content, rested: key), size: size)
        Attachment.record(Attachment(rested.png, named: "s127-compact-closed-dark.png"))
        let cell = try #require(plain.grid.cell(key)).frame
        let ring = try #require(try Drawn(rested.png).difference(from: before))
        #expect(ring.left >= Int(cell.minX) - 4 && ring.right <= Int(cell.maxX) + 4 && ring.top >= Int(cell.minY) - 4 && ring.bottom <= Int(cell.maxY) + 4,
                Comment(rawValue: "\(ring) \(cell)"))
    }

    @Test func theAlertNamesAStudioThatCannotBeReachedAndCountsSeveralFailedChecks() async throws {
        let size = WindowLayout.meter
        let attention = try #require(Palette.attention.value(in: .dark)), caution = try #require(Palette.caution.value(in: .dark))
        func inked(_ png: Data, _ colour: Palette.Value, below top: Int) throws -> Int {
            let matches = try Capture(png).matcher(colour)
            return (top..<size.height).reduce(0) { sum, y in sum + (22..<(size.width - 22)).filter { matches($0, y) }.count }
        }
        // No service: no place is drawn, nothing says none wait, and the Studio's state stands where the alert does.
        let lost = CardContent.service(.setup(.unreachable))
        let reading = CompactMeter.Reading(lost)
        #expect(reading.marks.isEmpty && reading.connection != nil && reading.waiting.state != .none)
        let lostPng = try drawn(CompactMeter(content: lost), size: size).png
        Attachment.record(Attachment(lostPng, named: "s127-compact-unreachable-dark.png"))
        #expect(try inked(lostPng, caution, below: Int(BoardHeader.contentTop)) > 20)
        // Two runners whose last batch went red: one line counting them, in the attention role, in place of either row.
        var red = CardContent.service(try await replayed("pools-full.json", runner: "lockkeeper/after-red.json")).showing(.overview)
        let queue = try #require(red.queues?.merge.first)
        var other = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(queue)) as? [String: Any])
        other["owner"] = "second-runner"
        red.queues?.merge.append(try JSONDecoder().decode(QueuesContent.MergeQueue.self, from: JSONSerialization.data(withJSONObject: other)))
        #expect(CompactMeter.Reading(red).failing.map(\.owner) == [queue.owner, "second-runner"])
        let twoPng = try drawn(CompactMeter(content: red), size: size).png
        Attachment.record(Attachment(twoPng, named: "s127-compact-two-failures-dark.png"))
        #expect(try inked(twoPng, attention, below: Int(BoardHeader.contentTop)) > 20)
        #expect(ResourceText.count(CompactMeter.failuresKey, 2) == "2 checks failed")
    }

    @Test func togglingTwiceRestoresTheFrameAndTheLayoutAndTheLevelIsRaisedOnlyWhileCompact() {
        let earlier = CGRect(x: 200, y: 100, width: 1100, height: 788)
        let seam = RecordingSeam(frame: earlier)
        let compact = CompactMode(seam: seam)
        #expect(!compact.on && compact.minimum == WindowLayout.minimum && seam.levels.isEmpty)
        compact.toggle()
        // Compact: the meter's size, at the same top left corner, raised, and the meter's least size.
        #expect(compact.on && seam.raised && compact.minimum == WindowLayout.meter)
        #expect(seam.frame.size == CGSize(width: WindowLayout.meter.size.width, height: WindowLayout.meter.size.height + 28))
        #expect(seam.frame.minX == earlier.minX && seam.frame.maxY == earlier.maxY)
        compact.toggle()
        // Again: the earlier frame, the normal layout's least size, the normal level.
        #expect(!compact.on && !seam.raised && seam.frame == earlier && compact.minimum == WindowLayout.minimum)
        #expect(seam.levels == [true, false] && seam.frames.last == earlier)
        // Closing a compact window puts its level back.
        compact.toggle()
        compact.closed()
        #expect(!compact.on && seam.levels == [true, false, true, false])
        // With no window known it only changes the layout.
        let unseen = CompactMode()
        unseen.toggle()
        #expect(unseen.on && unseen.minimum == WindowLayout.meter)
        #expect(WindowLayout.meter.width < WindowLayout.minimum.width && WindowLayout.meter.height < WindowLayout.minimum.height)
    }

    @Test func aLaunchAfterCompactWasLeftOnStartsNormal() {
        let seam = RecordingSeam(frame: CGRect(x: 0, y: 0, width: 1100, height: 788))
        let before = CompactMode(seam: seam)
        before.toggle()
        #expect(before.on)
        // The mode keeps nothing anywhere: the next window's starts off, at the normal least size, and raises nothing.
        let next = CompactMode(seam: RecordingSeam(frame: seam.frame))
        #expect(!next.on && next.saved == nil && next.minimum == WindowLayout.minimum)
        #expect(!UserDefaults.standard.dictionaryRepresentation().keys.contains { $0.lowercased().contains("compact") || $0.lowercased().contains("float") })
    }

    @Test func noLauncherFlagRaisesTheLevel() throws {
        let capture = ["--capture", "/tmp/s69.png"]
        // `--capture-layout compact` only renders the layout, at the meter's size unless a size is named.
        let options = try PreviewOptions.parse(replay("pools-partial.json") + capture + ["--capture-layout", "compact"])
        #expect(options.captureLayout == .compact && options.captureSize == WindowLayout.meter)
        #expect(try PreviewOptions.parse(replay() + capture + ["--capture-layout", "compact", "--capture-size", "600x500"]).captureSize == CaptureSize(width: 600, height: 500))
        #expect(try PreviewOptions.parse(replay() + capture).captureLayout == nil)
        // It is a picture's option: with no picture, in another format, or naming anything else, it is refused.
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(replay() + ["--capture-layout", "compact"]) }
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(replay() + capture + ["--capture-layout", "compact", "--capture-format", "inspector-json"]) }
        for word in ["floating", "above", "wide", ""] {
            #expect(throws: PreviewError.invalidArguments, Comment(rawValue: word)) { try PreviewOptions.parse(replay() + capture + ["--capture-layout", word]) }
        }
        // No option of the launcher names a level, and every window's mode starts off.
        let names = Mirror(reflecting: options).children.compactMap(\.label).map { $0.lowercased() }
        #expect(!names.contains { $0.contains("float") || $0.contains("level") || $0.contains("raise") || $0.contains("ontop") }, Comment(rawValue: "\(names)"))
        #expect(!CompactMode().on)
    }

    @Test func unreadAndUnconfirmedKeepTheirSymbolAndWordInCompact() async throws {
        let live = CardContent.service(try await replayed("pools-partial.json")).showing(.overview)
        // The same pools as an earlier read kept after a failed one: every free place is then unread.
        var kept = live
        kept.resources = live.resources?.lastKnown(reason: "adapterFailed", ageSeconds: 90)
        var states: Set<ResourceRowsContent.Place.State> = []
        for content in [live, kept] {
            let reading = CompactMeter.Reading(content)
            let pool = try #require(content.resources?.headlinePool)
            let tiles = SlotTile.contents(pool, waits: ResourceRows.waits(content.queues))
            #expect(reading.marks.count == tiles.count)
            // A place that is not simply held or free keeps its symbol and the tile's words.
            for (mark, tile) in zip(reading.marks, tiles) where mark.state == .unread || mark.state == .unconfirmed {
                #expect(mark.symbol != nil && mark.state == tile.state && mark.spoken.hasSuffix(tile.spoken), Comment(rawValue: mark.id))
                states.insert(mark.state)
            }
            // And the meter draws them: each mark reports its frame inside the meter.
            let grid = try drawn(CompactMeter(content: content), size: WindowLayout.meter).grid
            for mark in reading.marks { #expect(grid.cell(mark.id) != nil, Comment(rawValue: mark.id)) }
        }
        #expect(states.contains(.unread))
    }

    // MARK: One continuous window (S-116)

    @Test func aHostedWindowHasAContinuousTitlebarNativeButtonsAndTheBoardsOwnHeader() throws {
        // The scene asks for no system title bar; the window itself is held to the same: a titled window whose content runs
        // under a transparent titlebar with no title, its real close, minimise and zoom buttons shown, movable by its titlebar.
        #expect(type(of: WindowChrome.style) == HiddenTitleBarWindowStyle.self)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: CGSize(width: 1024, height: 768)),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        #expect(!WindowChrome.isContinuous(window))
        let content = FixturePresentation(.active).content
        window.contentView = NSHostingView(rootView: StudioCard(content: content, layout: WindowLayout.card(CGSize(width: 1024, height: 768))))
        WindowChrome.apply(to: window)
        #expect(WindowChrome.isContinuous(window))
        #expect(window.styleMask.contains(.fullSizeContentView) && window.titlebarAppearsTransparent && window.titleVisibility == .hidden)
        // Native buttons, drag and zoom: the system's own, enabled and shown. Nothing stands in for them.
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            let control = try #require(window.standardWindowButton(button), Comment(rawValue: "\(button.rawValue)"))
            #expect(!control.isHidden && control.isEnabled, Comment(rawValue: "\(button.rawValue)"))
        }
        #expect(window.isMovable && window.styleMask.contains(.resizable))
        // No toolbar, so no gear, no repeated view title and no notes control; the board's header names the brand, the
        // Studio and Compact, and the scene's source asks for no toolbar item of any kind.
        #expect(window.toolbar == nil)
        let header = CardHeader(content)
        #expect(header.words().prefix(2) == ["Signalbox", "Mac Studio"] && PreviewStrings.text(CardHeader.compactKey) == "Compact")
        let app = try String(contentsOf: repository.appendingPathComponent("Apps/Control/ControlApp.swift"), encoding: .utf8)
        let notes = try String(contentsOf: repository.appendingPathComponent("Apps/Control/InfoNotes.swift"), encoding: .utf8)
        #expect(!app.contains("ToolbarItem") && !app.contains("headerToolbar") && !app.contains("infoToolbar") && app.contains(".windowStyle(WindowChrome.style)"))
        #expect(!notes.contains("popover") && !notes.contains("struct InfoControl"))
        // A window a capture never raises: it was made, held to the chrome and let go without being shown.
        #expect(!window.isVisible)
        window.close()
    }
    @Test func theHeadersCompactAndTheViewMenusCompactAreOneCommand() throws {
        // The header's button runs the window's compact mode, and its label is Expand while compact, so the way back is visible.
        // The View menu's Compact, which the keyboard reaches as it reaches every menu item, is the same value.
        let earlier = CGRect(x: 40, y: 60, width: 1024, height: 796)
        let seam = RecordingSeam(frame: earlier)
        let mode = CompactMode(seam: seam)
        let command = CompactCommand(mode: mode)
        #expect(!command.on)
        command.toggle()
        #expect(mode.on && CompactCommand(mode: mode).on && seam.levels == [true] && seam.frame != earlier)
        command.toggle()
        #expect(!mode.on && seam.levels == [true, false] && seam.frame == earlier)
        #expect(CardHeader.expandKey != CardHeader.compactKey && CompactCommand.expandSymbol != CompactCommand.symbol)
        // The window hands one value to both: the header's button and the View menu's item.
        let app = try String(contentsOf: repository.appendingPathComponent("Apps/Control/ControlApp.swift"), encoding: .utf8)
        #expect(app.contains(".environment(\\.compactToggle, command?.toggle)") && app.contains(".focusedSceneValue(\\.compactCommand, command)"))
        #expect(app.contains("CompactCommands()"))
    }
    @Test func enterResizeExpandAndCloseRestoreThePriorFrameLeastSizeAndLevel() {
        let earlier = CGRect(x: 120, y: 80, width: 1024, height: 796)
        let seam = RecordingSeam(frame: earlier)
        let mode = CompactMode(seam: seam)
        // A window that has just opened floats over nothing.
        #expect(!mode.on && seam.levels.isEmpty && seam.frames.isEmpty && mode.minimum == WindowLayout.minimum)
        let command = CompactCommand(mode: mode)
        command.toggle()
        #expect(mode.on && seam.raised && mode.minimum == WindowLayout.meter && seam.frame.minX == earlier.minX && seam.frame.maxY == earlier.maxY)
        // The person resizes the compact window and moves it: it stays compact, raised, with the meter's least size.
        seam.setFrame(CGRect(x: 300, y: 200, width: 720, height: 520))
        #expect(mode.on && seam.raised && mode.minimum == WindowLayout.meter)
        // Expand gives back the frame from before Compact, the window's own least size and the normal level.
        command.toggle()
        #expect(!mode.on && !seam.raised && seam.frame == earlier && seam.frames.last == earlier && mode.minimum == WindowLayout.minimum && mode.saved == nil)
        // Compact again, then the window closes: its level goes back and nothing is kept for the next window.
        command.toggle()
        mode.closed()
        #expect(!mode.on && seam.levels == [true, false, true, false] && mode.saved == nil && mode.minimum == WindowLayout.minimum)
        #expect(!CompactMode(seam: RecordingSeam(frame: earlier)).on)
    }
    @Test func theCompactMetersWordsAndSpokenLabelsExistInEveryLanguageWithTheirPlurals() async throws {
        let content = CardContent.service(try await replayed("pools-partial.json")).showing(.overview)
        for language in languages {
            for key in CompactMeter.keys + [CardHeader.expandKey, WaitingLine.countKey] {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key, Comment(rawValue: language + " " + key))
            }
            // The failures' count takes its plural: one and two differ beyond the figure where the language has a singular.
            let one = ResourceText.count(CompactMeter.failuresKey, 1, language: language), two = ResourceText.count(CompactMeter.failuresKey, 2, language: language)
            #expect(one.contains("1") && two.contains("2") && !one.contains("%") && !two.contains("%"), Comment(rawValue: language))
            if language != "ja" {
                #expect(one.replacingOccurrences(of: "1", with: "") != two.replacingOccurrences(of: "2", with: ""), Comment(rawValue: language))
            }
            // Each mark is spoken with its place's tag in that language, then the tile's own words.
            let reading = CompactMeter.Reading(content, language: language)
            let tag = String(format: PreviewStrings.text(PlaceDetail.tagKey, language: language), locale: Locale(identifier: language), "01")
            #expect(reading.marks.first?.spoken.hasPrefix(tag + ", ") == true, Comment(rawValue: language))
            #expect(reading.marks.allSatisfy { !$0.spoken.contains("%") }, Comment(rawValue: language))
        }
        #expect(ResourceText.count(CompactMeter.failuresKey, 1) == "1 check failed" && ResourceText.count(CompactMeter.failuresKey, 3) == "3 checks failed")
        #expect(PreviewStrings.text(CompactMeter.openKey) == "Shows its details")
    }
    @Test func theCompactCommandAndTheButtonsLabelExistInEveryLanguage() {
        for language in languages {
            for key in [CompactCommand.titleKey, CompactCommand.buttonKey] {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key, Comment(rawValue: language + " " + key))
            }
        }
        #expect(PreviewStrings.text(CompactCommand.titleKey) == "Compact" && PreviewStrings.text(CompactCommand.buttonKey) == "Compact Window")
    }
    // MARK: The review matrix (S-133)

    @Test func everyReviewStateIsWholeInsideEveryRequiredSizeInBothAppearancesAndSaysItsOwnState() async throws {
        // STUDIO-BOARD.md § Review: idle, mixed, full, one free, long labels, a blocked device, pending setup, failed checks, a stale
        // source and an unavailable observer, dark and light, at 1024 × 768; the selected place at 1100 × 760; the wide and the
        // narrow window and the compact meter for the pool states. Each picture is read from its own bytes (`ReviewPicture`): the
        // size asked for, drawn, its first ink on the side margin and nothing in the trailing margin or at the foot.
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let long = { (place: Int) in "verify-app.sh croisquessein-companion-extended-edition-\(place) S-1234 (unit tests and coverage)" }
        let idle = try numberedReport(free: Set(1...6), in: directory, name: "pools-idle.json").path
        let mixed = try numberedReport(free: [2, 4, 6], in: directory, name: "pools-mixed.json").path
        let labelled = try numberedReport(free: [], label: long, in: directory, name: "pools-long.json").path
        let setup = try pendingLink(in: directory).path
        struct State { let name: String; let content: CardContent; let held: Int? }
        let states = [
            State(name: "idle", content: try await reviewed(idle, runner: "lockkeeper/idle.json"), held: 0),
            State(name: "mixed", content: try await reviewed(mixed), held: 3),
            State(name: "full", content: try await reviewed("pools-full.json"), held: 6),
            State(name: "onefree", content: try await reviewed("pools-partial.json"), held: 5),
            State(name: "long", content: try await reviewed(labelled), held: 6),
            State(name: "blocked", content: try await reviewed("pools-partial.json", devices: "devices-blocked.json"), held: 5),
            State(name: "setup", content: try await reviewed("pools-partial.json", link: setup), held: 5),
            State(name: "linked", content: try await reviewed("pools-partial.json", link: "link-tracks.json"), held: 5),
            State(name: "failed", content: try await reviewed("pools-partial.json", runner: "lockkeeper/after-red.json"), held: 5),
            State(name: "stale", content: try await reviewed("pools-partial.json", devices: "devices-stale.json"), held: 5),
            State(name: "unavailable", content: try await reviewed("pools-unavailable.json"), held: nil),
        ]
        let board = CaptureSize(width: 1024, height: 768)
        for state in states {
            // The state says itself before it is drawn: the headline's figure is the fixture's count of held places, "At capacity"
            // only when all six are held, and an unread pools report has no figure at all.
            let resources = try #require(state.content.resources, Comment(rawValue: state.name))
            let words = ResourceRows.headline(resources)
            if let held = state.held {
                #expect(resources.headlinePool?.held == held && resources.headlinePool.map { ResourceRowsContent.places($0).count } == 6,
                        Comment(rawValue: state.name))
                #expect(words.figure != nil && ResourceRows.atCapacity(resources) == (held == 6), Comment(rawValue: state.name))
            } else {
                #expect(words.figure == nil && words.unknown != nil && !ResourceRows.atCapacity(resources), Comment(rawValue: state.name))
            }
            for appearance in [CaptureAppearance.dark, .light] {
                let png = try NativeCapture.png(state.content, appearance: appearance, size: board)
                Attachment.record(Attachment(png, named: "s133-\(state.name)-1024x768-\(appearance.rawValue).png"))
                let picture = try #require(ReviewPicture(png), Comment(rawValue: state.name))
                let note = Comment(rawValue: "\(state.name) \(appearance.rawValue) \(picture.left),\(picture.top)-\(picture.right),\(picture.bottom)")
                #expect(picture.faults(board).isEmpty && picture.dark == (appearance == .dark), note)
                #expect(Drawn.headerInk.contains(picture.top), note)
            }
        }
        // The states' own words: a pending request is the link's setup; a failed check, a stale or blocked device are each the
        // fixture's; a linked Studio's merge queues stay inside the window with the link's row beside the host (S-133).
        let named = Dictionary(uniqueKeysWithValues: states.map { ($0.name, $0.content) })
        let pending = try #require(named["setup"]?.link?.link), quiet = try #require(named["linked"]?.link?.link)
        #expect(MachinesEntry.needsSetup(pending) && MachinesEntry.summary(pending) == "1 request waiting for approval" && !MachinesEntry.needsSetup(quiet))
        #expect(named["failed"]?.queues?.merge.contains { $0.lastRed != nil } == true && named["onefree"]?.queues?.merge.allSatisfy { $0.lastRed == nil } == true)
        #expect(named["stale"]?.devices?.inventory == "stale" && named["onefree"]?.devices?.inventory != "stale")
        #expect(named["blocked"]?.devices != nil && named["blocked"]?.devices != named["onefree"]?.devices)

        // The pool states at the other required sizes. The wide window gives its room to the tiles; the narrow one is the compact column,
        // which runs on below 640 × 600 (B-43), so only its sides and its first lines are held here; the compact meter holds one row.
        let held = try #require(Palette.held.value(in: .dark))
        for state in states where ["idle", "onefree", "full", "long"].contains(state.name) {
            for appearance in [CaptureAppearance.dark, .light] {
                for (size, foot) in [(CaptureSize(width: 1440, height: 900), true), (CaptureSize(width: 640, height: 600), false)] {
                    let png = try NativeCapture.png(state.content, appearance: appearance, size: size)
                    Attachment.record(Attachment(png, named: "s133-\(state.name)-\(size.width)x\(size.height)-\(appearance.rawValue).png"))
                    let picture = try #require(ReviewPicture(png))
                    #expect(picture.faults(size, foot: foot).isEmpty, Comment(rawValue: "\(state.name) \(size) \(appearance.rawValue) \(picture.right),\(picture.bottom)"))
                    if appearance == .dark, let count = state.held, count > 0 {
                        // Every held place is drawn, whole, on one line of tiles at the wide size and inside the sides at the narrow one.
                        let tiles = try Capture(png).tiles(held)
                        let top = try #require(tiles.map(\.top).min())
                        let line = tiles.filter { abs($0.top - top) <= 1 }
                        #expect(line.allSatisfy { $0.left >= 22 && $0.right <= size.width - 23 && $0.wide >= Int(SlotTile.minimumWidth) - 1 },
                                Comment(rawValue: "\(state.name) \(size) \(line.map(\.wide))"))
                        if size.width == 1440 { #expect(line.count == count, Comment(rawValue: "\(state.name) \(line.count) of \(count)")) }
                    }
                }
                let png = try NativeCapture.png(state.content, appearance: appearance, size: WindowLayout.meter, layout: .compact)
                Attachment.record(Attachment(png, named: "s133-compact-\(state.name)-480x420-\(appearance.rawValue).png"))
                #expect(ReviewPicture.faults(png, WindowLayout.meter).isEmpty, Comment(rawValue: "compact \(state.name) \(appearance.rawValue)"))
            }
        }
        // The selected place at 1100 × 760: its sheet over the dimmed board, tagged with the place's number. In light the sheet's soft
        // shadow reaches the trailing edge, so the trailing margin is held by `atEveryWidthNothingIsCutAtTheSideAndTheClassIsAsStated`.
        let onefree = try #require(named["onefree"])
        let selection = try #require(SlotSelection.select("numbered:slot-3", in: onefree.resources))
        let detail = try #require(PlaceDetail.make(selection, resources: onefree.resources, inspector: onefree.inspector,
                                                   waits: ResourceRows.waits(onefree.queues), history: onefree.history))
        #expect(detail.tag == ResourceText.named(PlaceDetail.tagKey, PlaceRow.number(3)) && detail.tag == "Slot 03")
        #expect(InspectorPresentation.choose(CardLayout(size: wide.size), places: 6) == .sheet)
        for appearance in [CaptureAppearance.dark, .light] {
            let png = try NativeCapture.png(onefree, appearance: appearance, size: wide, selection: selection)
            Attachment.record(Attachment(png, named: "s133-selected-1100x760-\(appearance.rawValue).png"))
            #expect(ReviewPicture.faults(png, wide).filter { $0 != .rightEdge }.isEmpty, Comment(rawValue: "selected \(appearance.rawValue)"))
        }
    }

    // MARK: The board scrolls under its header (S-134, B-43)
    /// The window sizes the record names: the least window, a wide short one and the study's, each with the journals' five runners.
    private static let reach = [CaptureSize(width: 640, height: 600), CaptureSize(width: 1470, height: 680), CaptureSize(width: 1024, height: 768)]
    /// The freshness journals' Studio: five merge queues, one row a runner at the board's foot.
    private func fiveRunners() throws -> CardContent {
        CardContent.freshnessReplay(try FreshnessReplay.run(fixture("freshness-stale.jsonl"))).showing(.overview)
    }
    @Test func aWindowsBoardScrollsAsOneAndNoRenderOrOtherViewDoes() async throws {
        let content = try fiveRunners()
        #expect(content.queues?.merge.count == 5)
        for size in Self.reach {
            #expect(WindowLayout.card(size.size).scrollsBoard(content), Comment(rawValue: "\(size)"))
            // A render keeps its frame and draws what fits; the queue view and a card with no pools keep scrolling in place.
            #expect(!CardLayout(size: size.size).scrollsBoard(content), Comment(rawValue: "\(size)"))
            #expect(!WindowLayout.card(size.size).scrollsBoard(content.showing(.queues)), Comment(rawValue: "\(size)"))
        }
        var unread = content
        unread.resources = nil
        #expect(!WindowLayout.card(WindowLayout.first.size).scrollsBoard(unread))
        #expect(!WindowLayout.card(WindowLayout.first.size).scrollsBoard(FixturePresentation(.active).content.showing(.queues)))
    }
    @Test func homeEndAndTheQueueShortcutReachTheLastRunnerAndTheTop() {
        // End and Command-2 bring the merge queues, the board's foot at every width, to the window's bottom edge; Home and Command-1
        // bring the places back under the header. Command-3's sidebar scrolls with the board, so it moves nothing.
        #expect(BoardScroll.edge(after: .end) == .foot && BoardScroll.edge(after: .home) == .top)
        #expect(BoardScroll.edge(after: .downArrow) == nil && BoardScroll.edge(after: .pageDown) == nil && BoardScroll.keys == [.home, .end])
        #expect(BoardScroll.foot.anchor == .bottom && BoardScroll.top.anchor == .top)
        #expect(BoardScroll.edge(focusing: .queue) == .foot && BoardScroll.edge(focusing: .pools) == .top)
        #expect(BoardScroll.edge(focusing: .sidebar) == nil && BoardScroll.edge(focusing: nil) == nil)
        // In a wide window Command-2 is that focus; in a compact one it brings up the queue view, which lists every runner itself.
        for size in Self.reach {
            let layout = WindowLayout.card(size.size)
            let target = ViewShortcut.queue.target(in: layout)
            if layout.sizeClass == .wide {
                #expect(target == .focus(.queue) && BoardScroll.edge(focusing: .queue) == .foot, Comment(rawValue: "\(size)"))
            } else {
                #expect(target == .view(.queues), Comment(rawValue: "\(size)"))
            }
        }
    }
    @Test func atEachRequiredSizeTheLastRunnerScrollsIntoViewBeneathAFixedHeader() async throws {
        let content = try fiveRunners()
        for size in Self.reach {
            for appearance in [CaptureAppearance.dark, .light] {
                let hosted = HostedBoard(content, size: size, appearance: appearance)
                let top = try hosted.png()
                Attachment.record(Attachment(top, named: "s134-five-\(size.width)x\(size.height)-top-\(appearance.rawValue).png"))
                let end = try hosted.scrolledToEnd()
                Attachment.record(Attachment(end, named: "s134-five-\(size.width)x\(size.height)-end-\(appearance.rawValue).png"))
                try hosted.expectReachable(top: top, end: end, Comment(rawValue: "five \(size) \(appearance.rawValue)"))
                hosted.close()
            }
        }
    }
    @Test func aLinkedStudioWithAFailedCheckGrowsUnderTheSameHeaderWithNoScrollInsideAndTheSelectedFitStays() async throws {
        // A running Worker link (its row under the host) and a failed check (a second merge-queue row) each lengthen the board.
        let grown = try await reviewed("pools-partial.json", runner: "lockkeeper/after-red.json", link: "link-tracks.json")
        #expect(grown.link != nil && grown.queues?.merge.contains { $0.lastRed != nil } == true)
        for size in [CaptureSize(width: 1024, height: 768), CaptureSize(width: 1470, height: 680), CaptureSize(width: 640, height: 600)] {
            let hosted = HostedBoard(grown, size: size)
            let top = try hosted.png(), end = try hosted.scrolledToEnd()
            Attachment.record(Attachment(end, named: "s134-grown-\(size.width)x\(size.height)-end-dark.png"))
            try hosted.expectReachable(top: top, end: end, Comment(rawValue: "grown \(size)"))
            hosted.close()
        }
        // The selected place at 1100 × 760 is still the sheet over the board, and the board under it is laid out as the capture's.
        let onefree = try await reviewed("pools-partial.json")
        let selection = try #require(SlotSelection.select("numbered:slot-3", in: onefree.resources))
        let wide = CaptureSize.standard
        #expect(InspectorPresentation.choose(WindowLayout.card(wide.size), places: 6) == .sheet)
        for appearance in [CaptureAppearance.dark, .light] {
            let hosted = HostedBoard(onefree, size: wide, appearance: appearance, selection: selection)
            let window = try hosted.png()
            Attachment.record(Attachment(window, named: "s134-selected-1100x760-\(appearance.rawValue).png"))
            let scroll = try #require(hosted.board, Comment(rawValue: "selected \(appearance.rawValue)"))
            #expect(!hosted.overflows(scroll), Comment(rawValue: "selected \(appearance.rawValue): the board fits, so nothing moves; \(scroll.documentView?.frame.height ?? 0) in \(scroll.contentView.bounds.height)"))
            #expect(ReviewPicture.faults(window, wide).filter { $0 != .rightEdge }.isEmpty, Comment(rawValue: "selected \(appearance.rawValue)"))
            let capture = try ReviewPicture(NativeCapture.png(onefree, appearance: appearance, size: wide, selection: selection))
            let drawn = try #require(ReviewPicture(window))
            #expect(capture?.top == drawn.top && capture?.left == drawn.left && abs((capture?.bottom ?? 0) - drawn.bottom) <= 1,
                    Comment(rawValue: "selected \(appearance.rawValue) \(drawn.left),\(drawn.top)-\(drawn.bottom) vs \(String(describing: capture.map { ($0.left, $0.top, $0.bottom) }))"))
            hosted.close()
        }
    }
    @Test func theFiveRunnersWordsAndSpokenLabelsExistInEveryLanguageWithTheirPlurals() throws {
        // The rows the board scrolls to say themselves in each language, and the heading's count takes that language's plural.
        let content = try fiveRunners()
        let queues = try #require(content.queues)
        let english = queues.merge.map { RunnerSummary($0, language: "en").spoken }
        for language in languages {
            let spoken = queues.merge.map { RunnerSummary($0, language: language).spoken }
            #expect(spoken.allSatisfy { !$0.isEmpty && !$0.contains("board.") }, Comment(rawValue: language))
            if language != "en" { #expect(spoken != english, Comment(rawValue: language)) }
            #expect(PreviewStrings.text(MergeQueueColumn.titleKey, language: language) != MergeQueueColumn.titleKey, Comment(rawValue: language))
            let one = ResourceText.count(RunnerSummary.runningKey, 1, language: language), five = ResourceText.count(RunnerSummary.runningKey, 5, language: language)
            #expect(one.contains("1") && five.contains("5") && !one.contains("board.") && !five.contains("board."), Comment(rawValue: language))
        }
        // The heading's count has its language's plural forms: one and other where the language parts them, other alone in Japanese.
        let catalog = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: repository.appendingPathComponent("Resources/Localizable.xcstrings"))) as? [String: Any])
        let entry = try #require(((catalog["strings"] as? [String: Any])?[RunnerSummary.runningKey] as? [String: Any])?["localizations"] as? [String: Any])
        for language in languages {
            let plural = try #require(((entry[language] as? [String: Any])?["variations"] as? [String: Any])?["plural"] as? [String: Any], Comment(rawValue: language))
            #expect(plural["other"] != nil && (language == "ja" || plural["one"] != nil), Comment(rawValue: language))
        }
    }
}

/// A window's board as the app hosts it (S-134): a window that is never shown, its content the card laid out for the window's size,
/// as `ServiceStudioView` lays it out. Its pictures are drawn from the window's own views at one pixel a point.
@MainActor private final class HostedBoard {
    let window: NSWindow
    let host: NSView
    let size: CaptureSize
    let appearance: CaptureAppearance
    /// The window's appearance, which AppKit's colours and the drawing follow.
    var drawing: NSAppearance { NSAppearance(named: appearance == .dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing() }
    init(_ content: CardContent, size: CaptureSize, appearance: CaptureAppearance = .dark, selection: SlotSelection? = nil) {
        self.size = size; self.appearance = appearance
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
        host = NSHostingView(rootView: StudioCard(content: content, layout: WindowLayout.card(size.size))
            .frame(width: size.size.width, height: size.size.height)
            .environment(\.slotSelection, selection)
            .environment(\.colorScheme, appearance == .dark ? .dark : .light))
        host.frame = CGRect(origin: .zero, size: size.size)
        window.contentView = host
        settle()
    }
    func close() { window.close() }
    private func settle() {
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
    /// Every scroll view in the window, outermost first.
    var scrollViews: [NSScrollView] {
        var found: [NSScrollView] = [], queue: [NSView] = [host]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let scroll = view as? NSScrollView { found.append(scroll) }
            queue += view.subviews
        }
        return found
    }
    /// The board's own scroll: as wide as the window, from the header's foot to the window's.
    var board: NSScrollView? { scrollViews.first { abs($0.frame.width - size.size.width) < 1 } }
    /// The scroll's frame in the window, from its top.
    func frame(_ scroll: NSScrollView) -> CGRect {
        let rect = scroll.convert(scroll.bounds, to: host)
        return host.isFlipped ? rect : CGRect(x: rect.minX, y: host.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }
    func overflows(_ scroll: NSScrollView) -> Bool {
        (scroll.documentView?.frame.height ?? 0) > scroll.contentView.bounds.height + 0.5
    }
    /// The window drawn as it stands.
    func png() throws -> Data {
        settle()
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size.width, pixelsHigh: size.height, bitsPerSample: 8,
                                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = size.size
        drawing.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: bitmap) }
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    /// The board scrolled as far down as it goes, as a trackpad's swipe leaves it, then drawn.
    func scrolledToEnd() throws -> Data {
        if let scroll = board, let document = scroll.documentView {
            let room = scroll.contentView.bounds.height
            let y = document.isFlipped ? max(0, document.frame.height - room) : 0
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        return try png()
    }
    /// The header stays where it is, the board under it is its only scroll and moves where it is taller than the window, and scrolled
    /// to its end the last row stands whole above the window's foot.
    func expectReachable(top: Data, end: Data, _ note: Comment) throws {
        let scroll = try #require(board, note)
        #expect(abs(frame(scroll).minY - BoardHeader.height) < 0.5 && abs(frame(scroll).maxY - size.size.height) < 0.5,
                Comment(rawValue: "\(note.rawValue) scroll \(frame(scroll))"))
        let document = try #require(scroll.documentView, note)
        #expect(scrollViews.filter { $0 !== scroll && $0.isDescendant(of: document) }.isEmpty, Comment(rawValue: "\(note.rawValue): a scroll inside the board"))
        let first = try Drawn(top), last = try Drawn(end)
        let header = Int(BoardHeader.height) - 1
        let topPicture = try #require(ReviewPicture(top), note), endPicture = try #require(ReviewPicture(end), note)
        #expect(Drawn.headerInk.contains(topPicture.top) && Drawn.headerInk.contains(endPicture.top), Comment(rawValue: "\(note.rawValue) header \(topPicture.top) \(endPicture.top)"))
        // The header's rows are the same picture before and after the scroll.
        #expect((0..<header).allSatisfy { y in (0..<size.width).allSatisfy { first.brightness($0, y) == last.brightness($0, y) } },
                Comment(rawValue: "\(note.rawValue): the header moved"))
        #expect(endPicture.faults(size, foot: true).filter { $0 != .rightEdge }.isEmpty,
                Comment(rawValue: "\(note.rawValue) end \(endPicture.faults(size)) bottom \(endPicture.bottom)"))
        if overflows(scroll) {
            #expect(try first.difference(from: last) != nil, Comment(rawValue: "\(note.rawValue): scrolling moved nothing"))
        }
    }
}
