import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SignalboxControl

// The named palette (S-26): every role has a colour set with a dark and a light value, the overview is drawn
// in the roles, and the colours that must not be taken for one another are a stated distance apart.

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func pools(_ name: String) throws -> ResourceRowsContent {
    let report = try PoolReport.decode(try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name)))
    return ResourceRowsContent(report, failure: nil, ageSeconds: nil)
}
/// The overview as the service route draws it, with these pools and no device read.
@MainActor private func overview(_ resources: ResourceRowsContent) -> CardContent {
    CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                   resources: ResourceReading(resources: resources, queues: .notObserved)))).showing(.overview)
}
/// What the overview replay passes the launcher, less its capture: the four fixture reports and these pools in front.
private func replay(_ pools: String) -> [String] {
    let fixture = { repository.appendingPathComponent("Tests/Fixtures/" + $0).path }
    return ["--observe-snapshot", fixture("studio-full.json"), "--pools-snapshot", fixture(pools), "--runner-snapshot", fixture("lockkeeper/mixed.json"),
            "--devices-snapshot", fixture("devices-mixed.json"), "--destination", "overview"]
}
/// The overview the launcher captures of that replay, read through the isolated service it builds: host, pools, waits and devices.
@MainActor private func replayed(_ pools: String) async throws -> CardContent {
    let host = try #require(PreviewOptions.parse(replay(pools)).observe).isolatedService()
    let state = await ServiceConnection(endpoint: host).fetch()
    await host.stopObserving()
    guard case .connected = state else { throw PreviewError.renderingFailed }
    return CardContent.service(state).showing(.overview)
}
/// The colour every pool row, device row and the host card were filled with until S-37, as a capture in an appearance draws it.
private func boxFill(_ appearance: CaptureAppearance) throws -> Palette.Value {
    var found: NSColor?
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        found = NSColor.controlBackgroundColor.usingColorSpace(.sRGB)
    }
    let colour = try #require(found)
    return Palette.Value(red: Double(colour.redComponent), green: Double(colour.greenComponent), blue: Double(colour.blueComponent))
}
private func value(_ hex: String) -> Palette.Value {
    let parts = stride(from: 0, to: 6, by: 2).map { offset -> Double in
        let start = hex.index(hex.startIndex, offsetBy: offset + 1)
        return Double(Int(hex[start..<hex.index(start, offsetBy: 2)], radix: 16) ?? 0) / 255
    }
    return Palette.Value(red: parts[0], green: parts[1], blue: parts[2])
}

/// How a colour looks to someone without one kind of cone, by Machado, Oliveira and Fernandes (2009) at full
/// severity, applied to linear light. Protanopia and deuteranopia are the common, red-green, deficiencies.
private enum Sight: String, CaseIterable {
    case full, protanopia, deuteranopia
    private var matrix: [[Double]] {
        switch self {
        case .full: [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        case .protanopia: [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]]
        case .deuteranopia: [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]]
        }
    }
    func seen(_ colour: Palette.Value) -> Palette.Value {
        let light = [colour.linear.red, colour.linear.green, colour.linear.blue]
        let parts = matrix.map { row -> Double in
            let mixed = min(1, max(0, row[0] * light[0] + row[1] * light[1] + row[2] * light[2]))
            return mixed <= 0.0031308 ? mixed * 12.92 : 1.055 * pow(mixed, 1 / 2.4) - 0.055
        }
        return Palette.Value(red: parts[0], green: parts[1], blue: parts[2])
    }
}

/// A rendered capture, read from its own bytes. "The same colour" is within one step in 255 in every channel,
/// because the renderer does not repeat itself to the last bit (B-08). The tile tests (S-27) read captures with it too.
struct Capture {
    /// One connected patch of a colour: its edges, and how many of the pixels inside them are that colour.
    struct Patch {
        let left: Int, top: Int, right: Int, bottom: Int, pixels: Int
        var wide: Int { right - left + 1 }
        var high: Int { bottom - top + 1 }
        /// A pixel of the patch that no label is drawn over: just inside its left edge, half way down.
        var inside: (x: Int, y: Int) { (left + 2, (top + bottom) / 2) }
    }
    let bitmap: NSBitmapImageRep
    let width: Int, height: Int
    init(_ png: Data) throws {
        bitmap = try #require(NSBitmapImageRep(data: png))
        width = bitmap.pixelsWide; height = bitmap.pixelsHigh
        try #require(bitmap.bitsPerSample == 8 && bitmap.samplesPerPixel >= 3 && !bitmap.isPlanar)
    }
    /// A palette value as this bitmap's own bytes hold it.
    private func stored(_ colour: Palette.Value) throws -> [Int] {
        let converted = try #require(NSColor(srgbRed: colour.red, green: colour.green, blue: colour.blue, alpha: 1).usingColorSpace(bitmap.colorSpace))
        return [converted.redComponent, converted.greenComponent, converted.blueComponent].map { Int(($0 * 255).rounded()) }
    }
    /// The pixel as sRGB, the space the palette is written in, from the bitmap's own bytes and its own colour
    /// space. `colorAt(x:y:)` is not used: it answers in a generic space, up to 27 steps away from the file's value.
    func colour(_ x: Int, _ y: Int) throws -> Palette.Value {
        let data = try #require(bitmap.bitmapData)
        let offset = y * bitmap.bytesPerRow + x * bitmap.samplesPerPixel
        return try Self.sRGB(data + offset, from: bitmap.colorSpace)
    }
    private static func sRGB(_ pixel: UnsafePointer<UInt8>, from space: NSColorSpace) throws -> Palette.Value {
        var parts = [CGFloat(pixel[0]) / 255, CGFloat(pixel[1]) / 255, CGFloat(pixel[2]) / 255, 1]
        let colour = try #require(NSColor(colorSpace: space, components: &parts, count: 4).usingColorSpace(.sRGB))
        return Palette.Value(red: Double(colour.redComponent), green: Double(colour.greenComponent), blue: Double(colour.blueComponent))
    }
    /// Read a region using the same conversion as `colour`, which compares the three stored channels at alpha 1.
    /// A flat area contains many equal pixels. Convert each byte triple once per reader in this bitmap's colour space.
    func sRGBReader() throws -> (Int, Int) throws -> Palette.Value {
        let owner = bitmap
        let data = try #require(owner.bitmapData)
        let samples = owner.samplesPerPixel, rowBytes = owner.bytesPerRow, space = owner.colorSpace
        var converted: [UInt32: Palette.Value] = [:]
        var previousKey = UInt32.max
        var previous = Palette.Value(red: 0, green: 0, blue: 0)
        return { x, y in
            defer { withExtendedLifetime(owner) {} }
            let pixel = data + y * rowBytes + x * samples
            let key = UInt32(pixel[0]) << 16 | UInt32(pixel[1]) << 8 | UInt32(pixel[2])
            if key != previousKey {
                if let colour = converted[key] {
                    previous = colour
                } else {
                    previous = try Self.sRGB(pixel, from: space)
                    converted[key] = previous
                }
                previousKey = key
            }
            return previous
        }
    }
    static func steps(_ one: Palette.Value, _ other: Palette.Value) -> Int {
        let red = abs(one.red - other.red), green = abs(one.green - other.green), blue = abs(one.blue - other.blue)
        return Int((max(red, max(green, blue)) * 255).rounded())
    }
    /// Whether a pixel is one colour, within one step, read from the bitmap's own bytes: for reading many pixels at once.
    func matcher(_ colour: Palette.Value) throws -> (Int, Int) -> Bool {
        let target = try stored(colour)
        let data = try #require(bitmap.bitmapData)
        let samples = bitmap.samplesPerPixel, rowBytes = bitmap.bytesPerRow
        return { x, y in
            let offset = y * rowBytes + x * samples
            return abs(Int(data[offset]) - target[0]) <= 1 && abs(Int(data[offset + 1]) - target[1]) <= 1 && abs(Int(data[offset + 2]) - target[2]) <= 1
        }
    }
    /// The rows a line of one colour crosses from one edge of these columns to the other: every pixel of the row between them that colour.
    func lines(_ colour: Palette.Value, across columns: Range<Int>) throws -> [Int] {
        let matches = try matcher(colour)
        return (0..<height).filter { y in columns.allSatisfy { matches($0, y) } }
    }
    /// The four corners of the card, a few pixels in from each edge.
    func corners() throws -> [Palette.Value] {
        try [(2, 2), (width - 3, 2), (2, height - 3), (width - 3, height - 3)].map { try colour($0.0, $0.1) }
    }
    /// Every connected patch of one colour, whatever its size or shape.
    func patches(_ colour: Palette.Value) throws -> [Patch] {
        let target = try stored(colour)
        let data = try #require(bitmap.bitmapData)
        let samples = bitmap.samplesPerPixel, rowBytes = bitmap.bytesPerRow
        func matches(_ x: Int, _ y: Int) -> Bool {
            let offset = y * rowBytes + x * samples
            return abs(Int(data[offset]) - target[0]) <= 1 && abs(Int(data[offset + 1]) - target[1]) <= 1 && abs(Int(data[offset + 2]) - target[2]) <= 1
        }
        var visited = [Bool](repeating: false, count: width * height)
        var found: [Patch] = []
        for y in 0..<height {
            for x in 0..<width where !visited[y * width + x] && matches(x, y) {
                var left = x, right = x, top = y, bottom = y, pixels = 0
                var queue = [(x, y)]
                visited[y * width + x] = true
                while let (px, py) = queue.popLast() {
                    pixels += 1
                    left = min(left, px); right = max(right, px); top = min(top, py); bottom = max(bottom, py)
                    for (nx, ny) in [(px + 1, py), (px - 1, py), (px, py + 1), (px, py - 1)]
                    where nx >= 0 && nx < width && ny >= 0 && ny < height && !visited[ny * width + nx] && matches(nx, ny) {
                        visited[ny * width + nx] = true
                        queue.append((nx, ny))
                    }
                }
                found.append(Patch(left: left, top: top, right: right, bottom: bottom, pixels: pixels))
            }
        }
        return found
    }
    /// Every filled slot tile drawn in one colour: a patch at least 40 pixels wide and 20 high, more than half
    /// of it that colour. A letter or a device's small square is too small, and a hollow tile's outline is too
    /// empty. A tile's label is written across it, so its middle is not its colour: read `inside`.
    func tiles(_ colour: Palette.Value) throws -> [Patch] {
        try patches(colour).filter { $0.wide >= 40 && $0.high >= 20 && $0.pixels * 2 > $0.wide * $0.high }
    }
}

@Suite(.serialized) @MainActor struct PaletteTests {
    @Test func everyRoleHasAColourSetWithADarkAndALightValue() throws {
        #expect(Palette.allCases.count == 16 && Set(Palette.allCases.map(\.assetName)).count == 16)
        for role in Palette.allCases {
            #expect(role.value(in: .dark) != nil && role.value(in: .light) != nil, Comment(rawValue: role.rawValue))
        }
        // Dark is the design: the brand's two values, exactly.
        #expect(Palette.surface.value(in: .dark)?.hex == "#111315")
        #expect(Palette.held.value(in: .dark)?.hex == "#FFD400")
        // The header's caution is the board study's orange (D-52).
        #expect(Palette.caution.value(in: .dark)?.hex == "#FFAD71")
        // Secondary text and the hairlines are the study's (S-117, Greg 2026-12-17), and both still read in light.
        #expect(Palette.secondaryText.value(in: .dark)?.hex == "#A3AAAE" && Palette.hairline.value(in: .dark)?.hex == "#303538")
        let paper = try #require(Palette.surface.value(in: .light)), quiet = try #require(Palette.secondaryText.value(in: .light))
        #expect(quiet.contrast(with: paper) >= Palette.minimumContrast)
        // A free place on the board and the headline's "/ 6" are the study's in dark (S-117, Greg 2026-12-17).
        #expect(Palette.freeFill.value(in: .dark)?.hex == "#181C1E" && Palette.freeEdge.value(in: .dark)?.hex == "#363C3F"
                && Palette.capacityText.value(in: .dark)?.hex == "#80898E")
        #expect(Palette.surface.assetName == "PaletteSurface" && Palette.secondaryText.assetName == "PaletteSecondaryText")
        // A name the catalogue does not hold has no value in either appearance: nothing stands in for it.
        for appearance in CaptureAppearance.allCases {
            #expect(Palette.value(named: "PaletteNoSuchRole", in: appearance) == nil)
            #expect(Palette.value(named: "", in: appearance) == nil)
        }
        // The catalogue holds one colour set a role and, beside them, only the app's accent (H-05), each with a default
        // (light) and a dark value, and each role reads back the value written for the appearance it was asked in.
        let catalogue = repository.appendingPathComponent("Resources/Assets.xcassets")
        let sets = try FileManager.default.contentsOfDirectory(atPath: catalogue.path).filter { $0.hasSuffix(".colorset") }
        #expect(Set(sets) == Set(Palette.allCases.map { $0.assetName + ".colorset" } + ["AccentColor.colorset"]))
        func written(_ entry: [String: Any]) throws -> String {
            let colour = try #require(entry["color"] as? [String: Any])
            #expect(colour["color-space"] as? String == "srgb")
            let parts = try #require(colour["components"] as? [String: String])
            #expect(parts["alpha"] == "1.000")
            return "#" + (try ["red", "green", "blue"].map { try #require(parts[$0]).replacingOccurrences(of: "0x", with: "") }).joined()
        }
        for role in Palette.allCases {
            let file = catalogue.appendingPathComponent(role.assetName + ".colorset/Contents.json")
            let contents = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            let entries = try #require(contents["colors"] as? [[String: Any]])
            #expect(entries.count == 2, Comment(rawValue: role.rawValue))
            let light = try #require(entries.first { $0["appearances"] == nil }, Comment(rawValue: role.rawValue))
            let dark = try #require(entries.first { entry in
                (entry["appearances"] as? [[String: String]]) == [["appearance": "luminosity", "value": "dark"]]
            }, Comment(rawValue: role.rawValue))
            let lightHex = try written(light), darkHex = try written(dark)
            #expect(role.value(in: .light)?.hex == lightHex, Comment(rawValue: role.rawValue))
            #expect(role.value(in: .dark)?.hex == darkHex, Comment(rawValue: role.rawValue))
        }
        // A role is one colour wherever it is named, and no two roles are one colour set.
        #expect(Palette.held.color == Palette.held.color && Palette.held.color != Palette.unconfirmed.color)
        for role in Palette.allCases {
            for other in Palette.allCases where other != role { #expect(role.color != other.color, Comment(rawValue: "\(role) \(other)")) }
        }
    }

    @Test func theAppsAccentIsTheFreeOutlineRoleInBothAppearances() throws {
        // H-05 (D-42, D-43): both configurations of the Mac app and of the iPad app (S-89) name `AccentColor` as the
        // app's accent, so the catalogue holds a colour
        // set by that name, and it carries the free-outline role's two values, so a selected control, a focus ring and a
        // default button are drawn in the palette's neutral grey and in no state's colour.
        let project = try String(contentsOf: repository.appendingPathComponent("SignalboxControl.xcodeproj/project.pbxproj"), encoding: .utf8)
        #expect(project.components(separatedBy: "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;").count == 5)
        let catalogue = repository.appendingPathComponent("Resources/Assets.xcassets")
        let accent = try JSONSerialization.jsonObject(with: Data(contentsOf: catalogue.appendingPathComponent("AccentColor.colorset/Contents.json")))
        let role = try JSONSerialization.jsonObject(with: Data(contentsOf: catalogue.appendingPathComponent(Palette.freeOutline.assetName + ".colorset/Contents.json")))
        #expect((accent as? NSDictionary) == (role as? NSDictionary))
        for appearance in CaptureAppearance.allCases {
            let value = try #require(Palette.value(named: "AccentColor", in: appearance), Comment(rawValue: appearance.rawValue))
            #expect(value == Palette.freeOutline.value(in: appearance), Comment(rawValue: appearance.rawValue))
            // A ring or a selected segment in it stands off the surface by 3 to 1, the least for a control's edge.
            let surface = try #require(Palette.surface.value(in: appearance))
            #expect(value.contrast(with: surface) >= 3, Comment(rawValue: appearance.rawValue))
        }
        // The built app names it: the asset compiler writes the key only when the catalogue holds the colour set.
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSAccentColorName") as? String == "AccentColor")
    }
    @Test func theMeasuresThePaletteIsHeldToAreTheStandardOnes() {
        let black = Palette.Value(red: 0, green: 0, blue: 0), white = Palette.Value(red: 1, green: 1, blue: 1)
        #expect(abs(black.contrast(with: white) - 21) < 0.001 && abs(white.contrast(with: black) - 21) < 0.001)
        #expect(white.contrast(with: white) == 1 && black.luminance == 0 && abs(white.luminance - 1) < 0.0001)
        #expect(abs(black.distance(to: white) - 100) < 0.01 && white.distance(to: white) == 0)
        #expect(abs(value("#FFD400").distance(to: value("#B18CFF")) - 145.56) < 0.05)
        #expect(abs(value("#111315").contrast(with: value("#FFD400")) - 13.01) < 0.01)
        #expect(value("#FFD400").hex == "#FFD400" && value("#111315").hex == "#111315")
        // A part outside the range is written as the nearest end of it.
        #expect(Palette.Value(red: 1.2, green: -0.1, blue: 0.5).hex == "#FF0080")
        // The simulation does what it is for: red and green, far apart in full sight, close without either cone.
        let red = value("#FF0000"), green = value("#00A000")
        #expect(Sight.full.seen(red).hex == red.hex && Sight.full.seen(green).hex == green.hex && red.distance(to: green) > 140)
        #expect(Sight.protanopia.seen(red).distance(to: Sight.protanopia.seen(green)) < Palette.minimumDistance)
        #expect(Sight.deuteranopia.seen(red).distance(to: Sight.deuteranopia.seen(green)) < Palette.minimumDistance)
        #expect(Palette.minimumDistance == 40 && Palette.minimumContrast == 4.5)
    }

    @Test func anUnconfirmedHolderIsToldFromHeldAndFromWasteInBothAppearancesAndWithoutRedOrGreenCones() throws {
        for appearance in CaptureAppearance.allCases {
            let unconfirmed = try #require(Palette.unconfirmed.value(in: appearance))
            for other in [Palette.held, .waste] {
                let against = try #require(other.value(in: appearance))
                for sight in Sight.allCases {
                    let distance = sight.seen(unconfirmed).distance(to: sight.seen(against))
                    #expect(distance >= Palette.minimumDistance, Comment(rawValue: "\(appearance) \(other) \(sight) \(distance)"))
                }
            }
            // Hollow is not a colour a filled place could be taken for either.
            let outline = try #require(Palette.freeOutline.value(in: appearance))
            for filled in [Palette.held, .unconfirmed] {
                let distance = try #require(filled.value(in: appearance)).distance(to: outline)
                #expect(distance >= Palette.minimumDistance, Comment(rawValue: "\(appearance) \(filled) \(distance)"))
            }
        }
    }

    @Test func wordsMeetTheContrastRatioOnWhatTheyAreWrittenOnInBothAppearances() throws {
        for appearance in CaptureAppearance.allCases {
            let surface = try #require(Palette.surface.value(in: appearance)), held = try #require(Palette.held.value(in: appearance))
            // Every role that colours words, on the surface.
            for role in [Palette.text, .secondaryText, .unconfirmed, .waste, .attention, .stale, .caution, .capacityText] {
                let ratio = try #require(role.value(in: appearance)).contrast(with: surface)
                #expect(ratio >= Palette.minimumContrast, Comment(rawValue: "\(appearance) \(role) \(ratio)"))
            }
            let onHeld = try #require(Palette.heldText.value(in: appearance)).contrast(with: held)
            #expect(onHeld >= Palette.minimumContrast, Comment(rawValue: "\(appearance) \(onHeld)"))
            // A free place's word is secondary text on the free fill (S-117), and reads there as on the surface.
            let freeFill = try #require(Palette.freeFill.value(in: appearance))
            let onFree = try #require(Palette.secondaryText.value(in: appearance)).contrast(with: freeFill)
            #expect(onFree >= Palette.minimumContrast, Comment(rawValue: "\(appearance) \(onFree)"))
        }
        // The light values are chosen, not the study's (it has no light board): the edge stands 3 to 1 off the light surface and
        // off the fill inside it, the least for a shape's edge; the fill is a step off the surface the way dark's is, so a free
        // place reads as a place and not as a filled one; and "/ 6" stays quieter than secondary text in both appearances.
        let paper = try #require(Palette.surface.value(in: .light)), fill = try #require(Palette.freeFill.value(in: .light))
        let edge = try #require(Palette.freeEdge.value(in: .light))
        #expect(edge.contrast(with: paper) >= 3 && edge.contrast(with: fill) >= 3, Comment(rawValue: "\(edge.contrast(with: paper)) \(edge.contrast(with: fill))"))
        #expect(fill.luminance < paper.luminance && fill.contrast(with: paper) < 1.2, Comment(rawValue: "\(fill.contrast(with: paper))"))
        for appearance in CaptureAppearance.allCases {
            let surface = try #require(Palette.surface.value(in: appearance))
            let capacity = try #require(Palette.capacityText.value(in: appearance)).contrast(with: surface)
            let secondary = try #require(Palette.secondaryText.value(in: appearance)).contrast(with: surface)
            #expect(capacity < secondary, Comment(rawValue: "\(appearance) \(capacity) \(secondary)"))
        }
        // Why text on held is its own role: in dark the text colour cannot be read on the held colour.
        let text = try #require(Palette.text.value(in: .dark)), held = try #require(Palette.held.value(in: .dark))
        #expect(text.contrast(with: held) < Palette.minimumContrast)
        // The surfaces are what the appearance says: near-black, and light.
        let darkSurface = try #require(Palette.surface.value(in: .dark)), lightSurface = try #require(Palette.surface.value(in: .light))
        #expect(darkSurface.luminance < 0.02 && lightSurface.luminance > 0.8)
    }

    @Test func eachStateIsDrawnInItsOwnRole() {
        #expect(ResourceRows.role("occupied") == .held && ResourceRows.role("available") == .freeOutline)
        #expect(ResourceRows.role("unknown") == .unconfirmed && ResourceRows.role("a word of the owner's") == .unconfirmed)
        #expect(ResourceRows.tint("occupied") == Palette.held.color && ResourceRows.tint("unknown") == Palette.unconfirmed.color)
        // Words are never in the held colour, which a light surface cannot carry: a held tile's are in its own text role.
        #expect(SlotTile.textRole(.held) == .heldText && Palette.allCases.filter { $0 != .held }.contains(SlotTile.textRole(.free)))
        // The four places: held and unconfirmed filled in their own colour, free hollow, unread tinted through.
        let held = ResourceRows.tile(.held), unconfirmed = ResourceRows.tile(.unconfirmed), free = ResourceRows.tile(.free), unread = ResourceRows.tile(.unread)
        #expect(held.fill == Palette.held.color && held.edge == Palette.held.color)
        #expect(unconfirmed.fill == Palette.unconfirmed.color && unconfirmed.edge == Palette.unconfirmed.color)
        #expect(free.fill == Color.clear && free.edge == Palette.freeOutline.color)
        // On the board's row (S-117) a free place is filled and edged in the board's free roles; a wasted one keeps the waste
        // edge, and every other state is drawn as anywhere else.
        let board = PlaceRow.tile(.free), boardWaste = PlaceRow.tile(.free, wasted: true)
        #expect(board.fill == Palette.freeFill.color && board.edge == Palette.freeEdge.color)
        #expect(boardWaste.fill == Color.clear && boardWaste.edge == Palette.waste.color)
        for state in [ResourceRowsContent.Place.State.held, .unconfirmed, .unread] {
            #expect(PlaceRow.tile(state).fill == ResourceRows.tile(state).fill && PlaceRow.tile(state).edge == ResourceRows.tile(state).edge)
        }
        #expect(unread.edge == Palette.unconfirmed.color && unread.fill != Color.clear && unread.fill != Palette.unconfirmed.color && unread.fill != Palette.held.color)
        // Pools that are not current: an earlier read that was kept is stale, one never read asks for attention.
        let kept = ResourceRowsContent(state: "unknown", reason: "adapterFailed", lastKnown: true, ageSeconds: 90, pools: [])
        #expect(ResourceRows.unreadRole(kept) == .stale && ResourceRows.unreadRole(.notObserved) == .attention)
        // A device: attached is quiet, because attached is not ready; any other state is a thing in the way.
        #expect(PhysicalDeviceRows.role("attached") == .secondaryText && PhysicalDeviceRows.tint("attached") == Palette.secondaryText.color)
        for state in ["locked", "unavailable", "missing", "unknown", "a word of the owner's"] {
            #expect(PhysicalDeviceRows.role(state) == .attention && PhysicalDeviceRows.tint(state) == Palette.attention.color, Comment(rawValue: state))
        }
        // A source: current is quiet, stale is stale, and anything else asks for attention.
        #expect(FreshnessStrip.role(SourceAge.current) == .secondaryText && FreshnessStrip.role(SourceAge.stale) == .stale)
        for state in [SourceAge.unavailable, SourceAge.unknown, "a word of the service's"] {
            #expect(FreshnessStrip.role(state) == .attention, Comment(rawValue: state))
        }
    }

    @Test func anOverviewCaptureDrawsHeldTilesInTheHeldColourOnTheSurfaceAndAnUnconfirmedHolderInItsOwn() throws {
        let full = try pools("pools-full.json"), partial = try pools("pools-partial.json")
        func count(_ content: ResourceRowsContent, _ state: ResourceRowsContent.Place.State) -> Int {
            content.pools.flatMap(ResourceRowsContent.places).filter { $0.state == state }.count
        }
        // The fixture is a full Mac with one holder nothing confirms; the partial one has a build slot free.
        #expect(count(full, .held) == 16 && count(full, .unconfirmed) == 1 && count(full, .free) == 0)
        #expect(count(partial, .held) == 15 && count(partial, .unconfirmed) == 1 && count(partial, .free) == 1)
        for appearance in CaptureAppearance.allCases {
            let surface = try #require(Palette.surface.value(in: appearance)), held = try #require(Palette.held.value(in: appearance))
            let unconfirmed = try #require(Palette.unconfirmed.value(in: appearance))
            for (name, content) in [("full", full), ("partial", partial)] {
                let png = try NativeCapture.png(overview(content), appearance: appearance)
                Attachment.record(Attachment(png, named: "palette-overview-\(name)-\(appearance.rawValue).png"))
                let capture = try Capture(png)
                let note = Comment(rawValue: "\(name) \(appearance)")
                #expect(capture.width == 1100 && capture.height == 760)
                // The corner pixel is the surface.
                for corner in try capture.corners() { #expect(Capture.steps(corner, surface) <= 1, note) }
                // One filled tile a held place, a pixel of it clear of its label the held colour, and likewise the unconfirmed. A
                // closed pool's places are one track (S-35), one patch of the held colour.
                let heldTiles = try capture.tiles(held), unconfirmedTiles = try capture.tiles(unconfirmed)
                // Since S-119 the other pools' places are their meters' segments (17 × 9): a holder nothing confirms there is a
                // segment in its own colour.
                let unconfirmedSegments = try capture.patches(unconfirmed).filter { (7...10).contains($0.high) && (3...18).contains($0.wide) }
                #expect(heldTiles.count == boardPatches(content), note)
                #expect(unconfirmedTiles.count + unconfirmedSegments.count == count(content, .unconfirmed), note)
                for tile in heldTiles {
                    let inside = try capture.colour(tile.inside.x, tile.inside.y)
                    #expect(Capture.steps(inside, held) <= 1, note)
                }
                for tile in unconfirmedTiles {
                    let inside = try capture.colour(tile.inside.x, tile.inside.y)
                    #expect(Capture.steps(inside, unconfirmed) <= 1, note)
                }
                // Nothing is filled in the colour of the hollow's outline: a free place stays hollow.
                let outlined = try capture.tiles(try #require(Palette.freeOutline.value(in: appearance)))
                #expect(outlined.isEmpty, note)
            }
        }
        // In dark, to the value: hazard yellow tiles on the near-black surface.
        let dark = try Capture(NativeCapture.png(overview(full), appearance: .dark))
        let darkCorners = try dark.corners()
        #expect(darkCorners.allSatisfy { Capture.steps($0, value("#111315")) <= 1 }, Comment(rawValue: "\(darkCorners.map(\.hex))"))
        let tile = try #require(dark.tiles(value("#FFD400")).first)
        let inside = try dark.colour(tile.inside.x, tile.inside.y)
        #expect(Capture.steps(inside, value("#FFD400")) <= 1, Comment(rawValue: inside.hex))
        // A capture that names no appearance is now the dark one, in the dark values (S-40).
        let plain = try Capture(NativeCapture.png(overview(full)))
        let plainHeld = try plain.tiles(value("#FFD400")), plainLight = try plain.tiles(try #require(Palette.held.value(in: .light)))
        // Since S-117 the numbered pool's six are the board's row, apart; since S-119 the other pools are meters, whose
        // segments are no tile: six patches.
        #expect(plainHeld.count == boardPatches(full) && plainHeld.count == 6 && plainLight.isEmpty)
    }

    @Test func theConvertedViewsNameNoInlineColour() throws {
        func source(_ name: String) throws -> String { try String(contentsOf: repository.appendingPathComponent("Apps/Control/" + name), encoding: .utf8) }
        var card = try source("StudioCard.swift")
        // The link panel shares the card's file and keeps its colours until its own slice converts it (S-39).
        if let panel = card.range(of: "struct LinkPanel: View {"), let after = card.range(of: "private extension CaptureAppearance") {
            card.removeSubrange(panel.lowerBound..<after.lowerBound)
        }
        #expect(card.contains("struct StudioCard: View {") && card.contains("struct BoardHeader: View {"))
        let inline = try Regex(#"\.(orange|green|blue|accentColor|red|yellow|purple|pink|separator)\b|Color\.(primary|secondary)\b|\.foregroundStyle\(\.(primary|secondary)\)|windowBackgroundColor"#)
        for (name, text) in [("StudioCard.swift", card), ("ResourceRows.swift", try source("ResourceRows.swift")),
                             ("PhysicalDeviceRows.swift", try source("PhysicalDeviceRows.swift")), ("SlotTile.swift", try source("SlotTile.swift"))] {
            let found = text.matches(of: inline).map { String(text[$0.range]) }
            #expect(found.isEmpty, Comment(rawValue: "\(name) \(found)"))
            #expect(text.contains("Palette."), Comment(rawValue: name))
        }
        // The scan sees what it is for.
        #expect("x.foregroundStyle(.orange)".contains(inline) && "Color.accentColor".contains(inline) && !"parts.joined(separator: x)".contains(inline))
    }

    @Test func aRoleIsNeverAWordOnTheScreen() {
        // The palette adds no string: a role's name is the code's, and no language's catalog holds it.
        for language in languages {
            for role in Palette.allCases {
                for key in [role.rawValue, role.assetName] {
                    #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + key))
                }
            }
        }
    }

    // MARK: One surface parted by hairlines (S-37)

    /// The two columns of the wide card, in pixels: the host, and the pools with the devices beneath them (S-49).
    private static func columns(_ size: CaptureSize) -> (host: Range<Int>, pools: Range<Int>) {
        let layout = CardLayout(size: size.size), margin = Int(CardLayout.margin)
        return (margin..<margin + Int(layout.hostColumn), margin + Int(layout.hostColumn + CardLayout.gap)..<size.width - margin)
    }
    /// A frame tall enough for every pool and device row of the replay, so that each gap between them is in the picture.
    private static let whole = CaptureSize(width: 1100, height: 1300)

    @Test func theOverviewIsOneSurfaceWithAHairlineBetweenEachTwoPoolsAndDevicesAndNoBoxAroundAnyRow() async throws {
        for name in ["pools-full.json", "pools-partial.json"] {
            let content = try await replayed(name)
            let resources = try #require(content.resources), devices = try #require(content.devices)
            #expect(resources.pools.count == 8 && devices.devices.count == 5, Comment(rawValue: name))
            for appearance in CaptureAppearance.allCases {
                let note = Comment(rawValue: "\(name) \(appearance)")
                let png = try NativeCapture.png(content, appearance: appearance, size: Self.whole)
                Attachment.record(Attachment(png, named: "surface-\(name.replacingOccurrences(of: ".json", with: ""))-\(appearance.rawValue).png"))
                let capture = try Capture(png), columns = Self.columns(Self.whole)
                let surface = try #require(Palette.surface.value(in: appearance)), hairline = try #require(Palette.hairline.value(in: appearance))
                // Nothing is filled in the colour the rows and the host card were boxed in: not one patch a tile's size.
                let fill = try boxFill(appearance)
                let boxes = try capture.tiles(fill)
                #expect(Capture.steps(fill, surface) > 1 && boxes.isEmpty, Comment(rawValue: "\(note) \(boxes.count) boxes"))
                // Since S-49 the pools are the blocks of the Studio's track, and an allowance is a line on it, not a block. Between
                // each two blocks exactly one hairline, one pixel high, crossing the pools column from edge to edge, and one more
                // between the last block and the branch of devices beneath the track.
                let track = MachineTrack.studio(resources, devices: devices)
                // Since S-116 the header's own hairline crosses the whole width on its last row, above where the card begins.
                let allLines = try capture.lines(hairline, across: columns.pools)
                // Since S-120 the merge queues are the board's foot: their rule crosses both columns under everything, so it is
                // the last line across the pools column and across the host's. It parts no pool, so it is read on its own.
                let hostLines = try capture.lines(hairline, across: columns.host)
                var poolLines = allLines.filter { $0 >= Int(BoardHeader.contentTop) }
                if !(content.queues?.merge.isEmpty ?? true) {
                    let last = poolLines.popLast()
                    let foot = try #require(last, note)
                    #expect(hostLines.last == foot && allLines.last == foot, Comment(rawValue: "\(note) foot \(foot) \(hostLines)"))
                }
                #expect(allLines.filter { $0 < Int(BoardHeader.contentTop) } == [Int(BoardHeader.height) - 1], Comment(rawValue: "\(note) \(allLines)"))
                // Since S-119 every pool but the numbered one is a meter in the host's column, so the track draws no block: the
                // lines across the pools column are the board's, under its row, and the one above the branch of devices.
                // Since S-123 the column is "Machines & devices", the Studio's row and its devices' rows under it, with no line
                // above the branch: the board's line under its row is the only one.
                #expect(track.blocks.count == 6 && poolLines.count == 1, Comment(rawValue: "\(note) \(poolLines)"))
                #expect(zip(poolLines, poolLines.dropFirst()).allSatisfy { $1 - $0 > 20 }, Comment(rawValue: "\(note) \(poolLines)"))
                // In the host's column the line under the host's name and, since S-65, the line that parts the merge queues from
                // the host and one between each two branches they list. Its devices are on the branch, not beside the track.
                #expect(hostLines.count >= 2 && hostLines == hostLines.sorted(), Comment(rawValue: "\(note) \(hostLines)"))
                // On the branch, inset by its line: one hairline between each two devices. Every device fits this frame.
                // Since S-123 the devices are parted by their rows' height alone, as the study draws them: no hairline crosses the
                // branch, and each device's row draws its branch's one-point rule, 8 points in, in the free edge's role.
                let branch = (columns.pools.lowerBound + Int(MachineTrackView.branchIndent))..<columns.pools.upperBound
                let deviceLines = try capture.lines(hairline, across: branch)
                    .filter { !poolLines.contains($0) && $0 >= Int(BoardHeader.contentTop) && $0 < allLines.last! }
                #expect(deviceLines.isEmpty, Comment(rawValue: "\(note) \(deviceLines)"))
                let rules = try capture.patches(try #require(Palette.freeEdge.value(in: appearance)))
                    .filter { $0.wide == 1 && $0.left == columns.pools.lowerBound + Int(MachinesView.branchMargin) && $0.high >= 10 }
                #expect(rules.count == devices.devices.count, Comment(rawValue: "\(note) \(rules.map(\.top))"))
                // Where a row's border was drawn, a few points above and below its content, is the surface: every row of the gap
                // next to a hairline, edge to edge, the column's two edges included, where a box's sides and rounded corners stood.
                let bare = try capture.matcher(surface)
                for (line, column) in poolLines.map({ ($0, columns.pools) }) + deviceLines.map({ ($0, branch) }) {
                    let gap = Int(ResourceRows.poolGap) - 1
                    for y in Array(line - gap..<line) + Array(line + 1...line + gap) {
                        #expect(column.allSatisfy { bare($0, y) }, Comment(rawValue: "\(note) row \(y) by the hairline at \(line)"))
                    }
                }
            }
        }
    }

    @Test func insideAPoolItsLinesSitCloserThanTheNextPool() async throws {
        // Without boxes the grouping is the spacing: a pool's own lines are nearer each other than the hairline gap to the next pool.
        #expect(ResourceRows.poolSpacing < 2 * ResourceRows.poolGap + Hairline.thickness)
        #expect(SlotTile.spacing < 2 * ResourceRows.poolGap + Hairline.thickness)
        #expect(PhysicalDeviceRows.rowGap == ResourceRows.poolGap)
        for name in ["pools-full.json", "pools-partial.json"] {
            // Since S-120 the merge queues' rule is the board's foot, under every pool: this reads the pools without them.
            var content = try await replayed(name)
            content.queues?.merge = []
            let png = try NativeCapture.png(content, appearance: .dark, size: Self.whole)
            let capture = try Capture(png), pools = Self.columns(Self.whole).pools
            let bare = try capture.matcher(try #require(Palette.surface.value(in: .dark)))
            // The header's hairline (S-116) is above the card and parts no pool, so the lines are the card's own.
            let lines = try capture.lines(try #require(Palette.hairline.value(in: .dark)), across: pools).filter { $0 >= Int(BoardHeader.contentTop) }
            // Since S-49: five between the track's six blocks, and the one above the branch of devices. Since S-119 the track
            // draws no block (the other pools are meters in the host's column): the board's line under its row, and the one
            // above the branch. Between them the track's head and its allowance notes sit closer than either line's gap.
            // Since S-123 the column is "Machines & devices" and the board's line is the only one across it: the section's rows
            // are grouped by spacing alone, as the study draws them, every row the same height, its devices under the
            // Studio's row on the branch.
            try #require(lines.count == 1, Comment(rawValue: "\(name) \(lines)"))
            let rules = try capture.patches(try #require(Palette.freeEdge.value(in: .dark)))
                .filter { $0.wide == 1 && $0.left == pools.lowerBound + Int(MachinesView.branchMargin) && $0.high >= 10 }.map(\.top).sorted()
            let pitch = zip(rules, rules.dropFirst()).map { $1 - $0 }
            #expect(rules.count == content.devices?.devices.count && pitch.allSatisfy { abs($0 - Int(MachinesView.rowHeight)) <= 1 },
                    Comment(rawValue: "\(name) \(rules) \(pitch)"))
            let drawn = (0..<capture.height).filter { y in !lines.contains(y) && pools.contains { !bare($0, y) } }
            let first = try #require(rules.first), last = try #require(rules.last)
            #expect(drawn.contains { $0 > last } && drawn.first { $0 > lines[0] } ?? 0 < first, Comment(rawValue: "\(name)"))
        }
    }

    @Test func theOuterMarginIs22PointsOnAllFourSidesOfTheDefaultCapture() throws {
        // The default capture of the full fixture's pools with no queue or device read: one that names no size, drawn at the
        // height it fits (B-09). Since S-117 the row of places stands above the columns, so that is taller than 760.
        let content = overview(try pools("pools-full.json"))
        let size = NativeCapture.fitted(content)
        let png = try NativeCapture.png(content, appearance: .dark, size: size)
        Attachment.record(Attachment(png, named: "surface-margin-full-dark.png"))
        let capture = try Capture(png), margin = Int(CardLayout.margin)
        #expect(capture.width == 1100 && capture.height == size.height && size.height >= 760 && margin == 22, Comment(rawValue: "\(size)"))
        let bare = try capture.matcher(try #require(Palette.surface.value(in: .dark)))
        // Nothing is drawn in the margin: the band along each edge is the bare surface. Since S-116 the top band is the header's
        // (D-52): its 48 points hold the mark, the name and Compact centred, so its ink starts above the margin's line, and only
        // the rows above that ink are bare.
        let inner = margin..<(capture.width - margin), high = margin..<(capture.height - margin)
        let headerInk = try #require((0..<margin).first { y in inner.contains { !bare($0, y) } })
        #expect(headerInk >= 10 && headerInk < margin, Comment(rawValue: "header ink from row \(headerInk)"))
        for y in 0..<capture.height {
            for x in 0..<capture.width where !inner.contains(x) || y < headerInk || y >= capture.height - margin {
                if !bare(x, y) { Issue.record(Comment(rawValue: "drawn at \(x),\(y) inside the margin")); return }
            }
        }
        // And the card reaches it on the left, the top and the right: the mark at the left and top, a hairline at the right.
        #expect(high.contains { !bare(margin, $0) } && inner.contains { !bare($0, margin) } && high.contains { !bare(capture.width - margin - 1, $0) })
        // At the bottom the last thing drawn is inside the margin. Since S-42 that is the end of the pools, not the footer:
        // nothing here calls for the footer's sentence, so it waits behind the window's info control.
        let last = try #require(high.last { y in inner.contains { !bare($0, y) } })
        #expect(InfoNotes(content).footerLines.isEmpty && last < capture.height - margin, Comment(rawValue: "last drawn row \(last)"))
    }

    @Test func outsideTheTilesTheOverviewDrawsNoBoxAroundARow() throws {
        // The three files that draw the overview's rows put nothing behind them but the surface, and border nothing: what parts
        // them is the hairline. A tile keeps its own rounded shape; it is the picture, and it lives in SlotTile.swift.
        let boxed = try Regex(#"controlBackgroundColor|in:\s*RoundedRectangle|\.background\(\s*RoundedRectangle|\.(stroke|strokeBorder)\(\s*Palette\.hairline|Divider\(\)"#)
        for name in ["StudioCard.swift", "ResourceRows.swift", "PhysicalDeviceRows.swift"] {
            let text = try String(contentsOf: repository.appendingPathComponent("Apps/Control/" + name), encoding: .utf8)
            let found = text.matches(of: boxed).map { String(text[$0.range]) }
            #expect(found.isEmpty, Comment(rawValue: "\(name) \(found)"))
            #expect(text.contains("Hairline()"), Comment(rawValue: name))
        }
        // The scan sees what it is for: each way a row was boxed before S-37, and not the meter's marks or the logo's corners.
        for line in [".background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))",
                     ".overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.hairline.color, lineWidth: 0.5))", "Divider()",
                     ".background(RoundedRectangle(cornerRadius: 8).fill(x))"] {
            #expect(line.contains(boxed), Comment(rawValue: line))
        }
        for line in ["RoundedRectangle(cornerRadius: 1).fill(look.fill).overlay(RoundedRectangle(cornerRadius: 1).strokeBorder(look.edge, lineWidth: 0.5))",
                     ".clipShape(RoundedRectangle(cornerRadius: 7))", ".background(Palette.surface.color)"] {
            #expect(!line.contains(boxed), Comment(rawValue: line))
        }
    }

    @Test func aHairlineAddsNoString() throws {
        // A hairline is drawn, never read or spoken: no language's catalog holds its name, and it looks no word up.
        for language in languages {
            for key in ["Hairline", "hairline"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + key))
            }
        }
        // It lives with the palette since S-89, which shares it with the iPad.
        let card = try String(contentsOf: repository.appendingPathComponent("Apps/Control/Palette.swift"), encoding: .utf8)
        let start = try #require(card.range(of: "struct Hairline: View {")), end = try #require(card[start.upperBound...].range(of: "\n}\n"))
        let hairline = card[start.lowerBound..<end.upperBound]
        #expect(hairline.contains(".accessibilityHidden(true)") && !hairline.contains("Text(") && !hairline.contains("PreviewStrings") && !hairline.contains("Label("))
    }
}
