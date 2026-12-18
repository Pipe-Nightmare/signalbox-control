import AppKit
import Foundation
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxControl

private final class ForbiddenEffects: ProcessInspecting, PresentationTransport, PresentationExecutor {
    var calls = 0
    func processStart(_ pid: Int32) throws -> Date? { calls += 1; return nil }
    func request(_ data: Data) async throws -> Data { calls += 1; return Data() }
    func execute(_ arguments: [String]) async throws -> Data { calls += 1; return Data() }
}
private struct FixedClock: PresentationClock { func now() -> Date { Date(timeIntervalSince1970: 42) } }
private func fixtureFile(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/" + name)
}
private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("appearance-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
/// A rendered capture, read a pixel at a time. Positions are in the default 1100×760 card's slim line (S-41): 24 of
/// padding, the 20-point mark, 8 of spacing, then the name in the title style.
private struct Pixels {
    let bitmap: NSBitmapImageRep
    init(_ png: Data) throws { bitmap = try #require(NSBitmapImageRep(data: png)) }
    private func colour(_ x: Int, _ y: Int) throws -> NSColor { try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)) }
    /// 0 is black, 1 is white and mid-grey is 0.5.
    func brightness(_ x: Int, _ y: Int) throws -> Double {
        let colour = try colour(x, y)
        return Double(colour.redComponent + colour.greenComponent + colour.blueComponent) / 3
    }
    /// Relative luminance, the quantity a contrast ratio is made from.
    func luminance(_ x: Int, _ y: Int) throws -> Double {
        let colour = try colour(x, y)
        func linear(_ part: CGFloat) -> Double { part <= 0.04045 ? Double(part) / 12.92 : pow((Double(part) + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(colour.redComponent) + 0.7152 * linear(colour.greenComponent) + 0.0722 * linear(colour.blueComponent)
    }
    /// The four corners of the card's surface, a few pixels in from each edge.
    func corners() throws -> [Double] {
        let right = bitmap.pixelsWide - 3, bottom = bitmap.pixelsHigh - 3
        return try [(2, 2), (right, 2), (2, bottom), (right, bottom)].map { try brightness($0.0, $0.1) }
    }
    /// The surface in the gap between the mark and the title.
    func surfaceBesideTitle() throws -> Double { try luminance(48, 34) }
    /// The darkest and the lightest luminance among the title's own pixels.
    func titleExtremes() throws -> (darkest: Double, lightest: Double) {
        var darkest = 1.0, lightest = 0.0
        for y in 24..<44 { for x in 52..<116 { let value = try luminance(x, y); darkest = min(darkest, value); lightest = max(lightest, value) } }
        return (darkest, lightest)
    }
    static func contrast(_ one: Double, _ other: Double) -> Double { (max(one, other) + 0.05) / (min(one, other) + 0.05) }
    /// How far apart two captures are: how many pixels differ at all, and the largest step in any channel, in 255ths.
    /// The renderer does not repeat itself to the last bit within one process: its first pictures of a card can sit
    /// one step away from its later ones in a few hundred scattered pixels (B-08). So "the same picture" is a largest
    /// step of at most one (`samePicture`), and a different appearance is hundreds of thousands of pixels and many steps away.
    static func distance(_ one: Data, _ other: Data) throws -> (pixels: Int, largest: Int) {
        let a = try Pixels(one).bitmap, b = try Pixels(other).bitmap
        try #require(a.pixelsWide == b.pixelsWide && a.pixelsHigh == b.pixelsHigh && a.samplesPerPixel == b.samplesPerPixel)
        let first = try #require(a.bitmapData), second = try #require(b.bitmapData)
        defer { withExtendedLifetime((a, b)) {} }
        let width = a.pixelsWide, samples = a.samplesPerPixel
        let firstStride = a.bytesPerRow, secondStride = b.bytesPerRow
        var pixels = 0, largest = 0
        for y in 0..<a.pixelsHigh {
            let firstRow = first + y * firstStride, secondRow = second + y * secondStride
            // Ignore row padding. A byte-for-byte match contributes zero to both results.
            guard memcmp(firstRow, secondRow, width * samples) != 0 else { continue }
            for x in 0..<width {
                var step = 0
                for sample in 0..<samples {
                    let offset = x * samples + sample
                    step = max(step, abs(Int(firstRow[offset]) - Int(secondRow[offset])))
                }
                if step > 0 { pixels += 1; largest = max(largest, step) }
            }
        }
        return (pixels, largest)
    }
}

/// Whether two captures are the same picture (B-08): the same size, and no channel of any pixel more than one step in 255
/// from the other's. Within one process the renderer's first two pictures differ from every later one by one step in about
/// fourteen hundred pixels, nearly all of them grey, on the anti-aliased edges of text and symbols. It changes after the
/// second picture, not after a time: a pause of three seconds between the first two moves nothing. After that it repeats
/// itself exactly, for that card and for others. A launcher capture is one picture in its own process. So two renders
/// are compared this way, and never byte for byte.
func samePicture(_ one: Data, _ other: Data) throws -> Bool { try Pixels.distance(one, other).largest <= 1 }

/// A capture as the review matrix reads it (S-133), from its own bytes: its size, whether its bare surface (the top-left corner's
/// colour) is dark, the box its ink fills, how many separate bands of ink run down it and what share of it is ink. A launcher that
/// exits zero can still leave an empty, truncated or clipped picture: `faults` is what says so, whatever the exit said.
struct ReviewPicture {
    enum Fault: String, Equatable {
        /// Not a whole 8-bit picture: empty, truncated or not a PNG at all.
        case corrupt
        /// Not the size it was asked for.
        case wrongSize
        /// Next to nothing drawn: less than half a percent ink, or fewer than three bands of it.
        case blank
        /// The first ink is not at the side margin: the card is shifted or cut on its leading side.
        case leftMargin
        /// Ink inside the trailing margin: something runs past the board's edge.
        case rightEdge
        /// Ink in the last rows: something runs off the foot of the window.
        case bottomEdge
    }
    let wide: Int, high: Int
    let dark: Bool
    let left: Int, top: Int, right: Int, bottom: Int
    let bands: Int
    let ink: Double
    /// The rows at the foot that must stay bare: a line cut by the window's edge reaches them.
    static let foot = 8

    /// A PNG's first eight bytes, and its last: the end chunk and its checksum. A file cut short has no end, though a decoder may still
    /// draw what it has.
    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    static let end: [UInt8] = [0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]

    init?(_ png: Data) {
        guard png.count > 16, Array(png.prefix(8)) == Self.signature, Array(png.suffix(8)) == Self.end,
              let bitmap = NSBitmapImageRep(data: png), bitmap.bitsPerSample == 8, bitmap.samplesPerPixel >= 3, !bitmap.isPlanar,
              let data = bitmap.bitmapData, bitmap.pixelsWide > 4, bitmap.pixelsHigh > 4 else { return nil }
        let wide = bitmap.pixelsWide, high = bitmap.pixelsHigh, stride = bitmap.bytesPerRow, samples = bitmap.samplesPerPixel
        let corner = data + 2 * stride + 2 * samples
        let surface = (Int(corner[0]), Int(corner[1]), Int(corner[2]))
        var columns = [Bool](repeating: false, count: wide), rows = [Bool](repeating: false, count: high), count = 0
        for y in 0..<high {
            let row = data + y * stride
            for x in 0..<wide {
                let pixel = row + x * samples
                if abs(Int(pixel[0]) - surface.0) > 6 || abs(Int(pixel[1]) - surface.1) > 6 || abs(Int(pixel[2]) - surface.2) > 6 {
                    columns[x] = true; rows[y] = true; count += 1
                }
            }
        }
        withExtendedLifetime(bitmap) {}
        self.wide = wide; self.high = high
        dark = surface.0 + surface.1 + surface.2 < 3 * 128
        left = columns.firstIndex(of: true) ?? -1; right = columns.lastIndex(of: true) ?? -1
        top = rows.firstIndex(of: true) ?? -1; bottom = rows.lastIndex(of: true) ?? -1
        bands = rows.indices.filter { rows[$0] && ($0 == 0 || !rows[$0 - 1]) }.count
        ink = Double(count) / Double(wide * high)
    }
    /// What is wrong with the picture as a capture of `size`. `foot` false where the layout is allowed to run on below the window
    /// (B-43: the compact Mac board at 640 × 600).
    func faults(_ size: CaptureSize, foot: Bool = true) -> [Fault] {
        let margin = Int(CardLayout.margin)
        var faults: [Fault] = []
        if wide != size.width || high != size.height { faults.append(.wrongSize) }
        if ink < 0.005 || bands < 3 { faults.append(.blank); return faults }
        if left != margin { faults.append(.leftMargin) }
        if right > wide - margin - 1 { faults.append(.rightEdge) }
        if foot && bottom > high - Self.foot - 1 { faults.append(.bottomEdge) }
        return faults
    }
    static func faults(_ png: Data, _ size: CaptureSize, foot: Bool = true) -> [Fault] {
        ReviewPicture(png).map { $0.faults(size, foot: foot) } ?? [.corrupt]
    }
}

/// A picture of `size` drawn byte by byte (S-133): the bare surface, then each block in the ink colour, in top-left coordinates.
private func painted(_ size: CaptureSize, dark: Bool = true, blocks: [(x: Int, y: Int, wide: Int, high: Int)]) throws -> Data {
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size.width, pixelsHigh: size.height, bitsPerSample: 8,
                                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                               bytesPerRow: 0, bitsPerPixel: 0))
    let data = try #require(bitmap.bitmapData), stride = bitmap.bytesPerRow
    let surface: [UInt8] = dark ? [0x11, 0x13, 0x15, 255] : [0xf6, 0xf6, 0xf3, 255], ink: [UInt8] = [0xff, 0xd4, 0x00, 255]
    for y in 0..<size.height { for x in 0..<size.width { for part in 0..<4 { data[y * stride + 4 * x + part] = surface[part] } } }
    for block in blocks {
        for y in max(0, block.y)..<min(size.height, block.y + block.high) {
            for x in max(0, block.x)..<min(size.width, block.x + block.wide) { for part in 0..<4 { data[y * stride + 4 * x + part] = ink[part] } }
        }
    }
    return try #require(bitmap.representation(using: .png, properties: [:]))
}
private let repositoryRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

@Suite(.serialized) @MainActor struct FixtureTests {
    @Test func distinctTruthfulStates() {
        #expect(StudioFixture.active.jobCount == 1)
        #expect(StudioFixture.active.statusKey == "Testing")
        #expect(StudioFixture.idle.jobCount == 0)
        #expect(StudioFixture.idle.statusKey == "Idle")
        #expect(StudioFixture.unreadable.jobCount == nil)
        #expect(StudioFixture.unreadable.statusKey == "Unknown")
        #expect(StudioFixture.unreadable.detailKey.contains("unavailable"))
    }
    @Test func noForbiddenEffects() throws {
        let effects = ForbiddenEffects()
        let dependencies = FixtureDependencies(clock: FixedClock(), roots: ObservationRoots(
            leases: URL(fileURLWithPath: "/not-a-live-lease-root"), queues: URL(fileURLWithPath: "/not-a-live-queue-root")),
            process: effects, transport: effects, executor: effects)
        for fixture in StudioFixture.allCases {
            let presentation = FixturePresentation(fixture, dependencies: dependencies)
            #expect(presentation.observedAt == Date(timeIntervalSince1970: 42))
            #expect(try NativeCapture.png(presentation).count > 10_000)
        }
        #expect(effects.calls == 0)
    }
    @Test func nativeCapturesAreDeterministicAndDistinct() throws {
        var captures: [Data] = []
        for fixture in StudioFixture.allCases {
            let presentation = FixturePresentation(fixture)
            let first = try NativeCapture.png(presentation)
            let second = try NativeCapture.png(presentation)
            #expect(try samePicture(first, second))
            let bitmap = try #require(NSBitmapImageRep(data: first))
            #expect(bitmap.pixelsWide == 1100)
            #expect(bitmap.pixelsHigh == 760)
            captures.append(first)
        }
        #expect(Set(captures).count == 3)
    }
    @Test func rendersOfOneCardInOneProcessAreTheSamePictureToWithinOneStep() throws {
        // B-08: a card's third and later renders in one process can sit one step from its first two. Four in a row are all
        // the same picture, the first and the last included.
        let pairing = try PairingReplay.run(PairingReplay.load(fixtureFile("pairing-replay.json")))
        let renders = try (0..<4).map { _ in try NativeCapture.png(CardContent.pairing(pairing)) }
        for (one, other) in zip(renders, renders.dropFirst()) { #expect(try samePicture(one, other)) }
        #expect(try samePicture(renders[0], renders[3]))
        // One step in a channel is the same picture; two steps are not, and another appearance is far from it.
        func grey(_ level: UInt8) throws -> Data {
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 16, bitsPerPixel: 32))
            let bytes = try #require(bitmap.bitmapData)
            for offset in 0..<64 { bytes[offset] = offset % 4 == 3 ? 255 : 100 }
            bytes[20] = level
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }
        #expect(try samePicture(grey(100), grey(101)) && samePicture(grey(100), grey(99)))
        #expect(try !samePicture(grey(100), grey(102)))
        #expect(try !samePicture(NativeCapture.png(CardContent.pairing(pairing), appearance: .dark),
                                 NativeCapture.png(CardContent.pairing(pairing), appearance: .light)))
    }
    @Test func failedCaptureCannotProduceEvidence() throws {
        #expect(throws: (any Error).self) { try NativeCapture.encode(nil) }
        let options = try PreviewOptions.parse(["--capture", "/dev/null/no-such-file.png"])
        #expect(throws: (any Error).self) { try NativeCapture.write(options) }
        #expect(try PreviewOptions.parse(["--capture", "-"]).capture?.path == "/dev/stdout")
    }
    @Test func optionsAndDefaultsAreIsolated() throws {
        let name = "com.signalbox.control.preview.fixture-tests"
        let defaultsBefore = UserDefaults.standard.dictionaryRepresentation()
        let options = try PreviewOptions.parse(["--fixture", "active", "--defaults-suite", name, "--capture", "/unused.png"])
        #expect(options.fixture == .active)
        #expect(options.capture?.path == "/unused.png")
        let defaults = options.isolatedDefaults()
        #expect(defaults.volatileDomain(forName: name)["fixture"] as? String == "active")
        #expect(defaults.persistentDomain(forName: name) == nil)
        #expect(NSDictionary(dictionary: defaultsBefore).isEqual(to: UserDefaults.standard.dictionaryRepresentation()))
        #expect(try PreviewOptions.parse([]).fixture == .unreadable)
        try NativeCapture.write(PreviewOptions.parse([]))
        for args in [["--fixture"], ["--fixture", "fake"], ["--capture", "relative.png"],
                     ["--defaults-suite", "NSGlobalDomain"], ["--unknown", "x"]] {
            #expect(throws: (any Error).self) { try PreviewOptions.parse(args) }
        }
    }
    @Test func catalogHasAllLocalesAndAccessibility() throws {
        #expect(Set(Bundle.main.localizations).isSuperset(of: ["en", "es", "de", "fr", "ja"]))
        let keys = ["Signalbox", "Fixture preview", "Overview", "Mac Studio", "Controller",
                    "Testing", "Idle", "Unknown", "Fixture verification job", "No jobs in this fixture",
                    "Observation unavailable. Last state is unknown.", "Studio fixture overview",
                    "Presentation data only. No live sources connected.",
                    "Fixture data is not gate or landing evidence."]
        for language in ["en", "es", "de", "fr", "ja"] {
            let bundle = PreviewStrings.bundle(language)
            for key in keys {
                #expect(bundle.localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING")
            }
        }
        let expected = ["en": ["0 jobs", "1 job", "2 jobs"], "es": ["0 tareas", "1 tarea", "2 tareas"],
                        "de": ["0 Aufträge", "1 Auftrag", "2 Aufträge"], "fr": ["0 tâche", "1 tâche", "2 tâches"],
                        "ja": ["0件のジョブ", "1件のジョブ", "2件のジョブ"]]
        for (language, forms) in expected {
            for count in 0...2 { #expect(PreviewStrings.jobs(count, language: language) == forms[count]) }
            #expect(!PreviewStrings.text("Studio fixture overview", language: language).isEmpty)
            #expect(try NativeCapture.png(FixturePresentation(.active), language: language).count > 10_000)
        }
    }

    // MARK: Appearance (S-24)

    @Test func anAppearanceIsLightOrDarkAndAnyOtherWordIsAUsageErrorNamingBoth() throws {
        #expect(try PreviewOptions.parse(["--capture", "/o.png", "--appearance", "dark"]).appearance == .dark)
        #expect(try PreviewOptions.parse(["--capture", "/o.png", "--appearance", "light"]).appearance == .light)
        // Like every other option, the last one given is the one taken.
        #expect(try PreviewOptions.parse(["--appearance", "dark", "--capture", "/o.png", "--appearance", "light"]).appearance == .light)
        // Not given, it is the stated default, which is dark (S-40).
        #expect(try PreviewOptions.parse(["--capture", "/o.png"]).appearance == CaptureAppearance.unspecified)
        #expect(CaptureAppearance.unspecified == .dark)
        for word in ["sepia", "Dark", "LIGHT", "auto", "system", "", "dark ", "--capture"] {
            #expect(throws: PreviewError.invalidAppearance, Comment(rawValue: word)) {
                try PreviewOptions.parse(["--capture", "/o.png", "--appearance", word])
            }
        }
        // The option with no word after it is the same mistake, not an unknown argument.
        #expect(throws: PreviewError.invalidAppearance) { try PreviewOptions.parse(["--capture", "/o.png", "--appearance"]) }
        #expect(CaptureAppearance.usage == "--appearance takes light or dark")
        #expect(CaptureAppearance.allCases.map(\.rawValue) == ["light", "dark"])
        // It says how a capture is drawn: with no capture nothing would read it.
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(["--appearance", "dark"]) }
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--appearance", "light"]) }
        // It goes beside any source that can be captured, and beside the JSON export, which draws nothing.
        for source in [["--fixture", "idle"], ["--pairing-replay", "/s.json"], ["--readiness-replay", "/s.json"], ["--partition-fixture", "plan"],
                       ["--observe-snapshot", "/s.json", "--destination", "overview"], ["--service", "live"]] {
            let options = try PreviewOptions.parse(source + ["--capture", "/o.png", "--appearance", "dark"])
            #expect(options.appearance == .dark, Comment(rawValue: source[0]))
        }
        let export = try PreviewOptions.parse(["--pairing-replay", "/s.json", "--capture", "/o.json", "--capture-format", "inspector-json",
                                               "--appearance", "dark"])
        #expect(export.captureFormat == .inspectorJSON && export.appearance == .dark)
    }
    @Test func aDarkCaptureHasADarkSurfaceAndALightCaptureALightOne() throws {
        let dark = try NativeCapture.png(FixturePresentation(.active), appearance: .dark)
        let light = try NativeCapture.png(FixturePresentation(.active), appearance: .light)
        #expect(dark != light)
        // Mid-grey is 0.5: every corner of the dark card is below it and every corner of the light one above.
        let darkCorners = try Pixels(dark).corners(), lightCorners = try Pixels(light).corners()
        #expect(darkCorners.allSatisfy { $0 < 0.5 }, Comment(rawValue: "\(darkCorners)"))
        #expect(lightCorners.allSatisfy { $0 > 0.5 }, Comment(rawValue: "\(lightCorners)"))
        // The appearance changes nothing about the image's size, and each is as repeatable as the other.
        for capture in [dark, light] {
            let bitmap = try #require(NSBitmapImageRep(data: capture))
            #expect(bitmap.pixelsWide == 1100 && bitmap.pixelsHigh == 760)
        }
        #expect(try Pixels.distance(NativeCapture.png(FixturePresentation(.active), appearance: .dark), dark).largest <= 1)
        #expect(try Pixels.distance(dark, light).pixels > 400_000)
        // Every fixture state follows the appearance, the one with no jobs to count included.
        for fixture in StudioFixture.allCases {
            #expect(try Pixels(NativeCapture.png(FixturePresentation(fixture), appearance: .dark)).corners().allSatisfy { $0 < 0.5 })
            #expect(try Pixels(NativeCapture.png(FixturePresentation(fixture), appearance: .light)).corners().allSatisfy { $0 > 0.5 })
        }
    }
    @Test func aTitleContrastsWithTheSurfaceBesideItInBothAppearances() throws {
        // The trap this guards: a surface drawn for one appearance under text drawn for the other.
        let dark = try Pixels(NativeCapture.png(FixturePresentation(.active), appearance: .dark))
        let darkSurface = try dark.surfaceBesideTitle(), darkTitle = try dark.titleExtremes()
        #expect(Pixels.contrast(darkTitle.lightest, darkSurface) >= 4.5, Comment(rawValue: "dark \(darkTitle) on \(darkSurface)"))
        // The title is the lighter of the two, and nothing in it is far darker than the surface it sits on.
        #expect(Pixels.contrast(darkTitle.darkest, darkSurface) < 1.5)
        let light = try Pixels(NativeCapture.png(FixturePresentation(.active), appearance: .light))
        let lightSurface = try light.surfaceBesideTitle(), lightTitle = try light.titleExtremes()
        #expect(Pixels.contrast(lightTitle.darkest, lightSurface) >= 4.5, Comment(rawValue: "light \(lightTitle) on \(lightSurface)"))
        #expect(Pixels.contrast(lightTitle.lightest, lightSurface) < 1.5)
        #expect(darkSurface < 0.2 && lightSurface > 0.8)
    }
    @Test func aCaptureWithNoAppearanceIsTheDarkOnePixelForPixel() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let plain = directory.appendingPathComponent("plain.png"), light = directory.appendingPathComponent("light.png")
        let dark = directory.appendingPathComponent("dark.png")
        try NativeCapture.write(PreviewOptions.parse(["--fixture", "active", "--capture", plain.path]))
        try NativeCapture.write(PreviewOptions.parse(["--fixture", "active", "--capture", light.path, "--appearance", "light"]))
        try NativeCapture.write(PreviewOptions.parse(["--fixture", "active", "--capture", dark.path, "--appearance", "dark"]))
        let untold = try Data(contentsOf: plain), asked = try Data(contentsOf: dark)
        let same = try Pixels.distance(untold, asked), other = try Pixels.distance(untold, Data(contentsOf: light))
        #expect(same.largest <= 1, Comment(rawValue: "\(same)"))
        #expect(other.pixels > 400_000 && other.largest > 100, Comment(rawValue: "\(other)"))
        #expect(try Pixels.distance(untold, NativeCapture.png(FixturePresentation(.active))).largest <= 1)
    }
    @Test func theAppearanceReachesReplayAndServiceCapturesNotOnlyTheFixture() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let pairingFile = fixtureFile("pairing-replay.json"), readinessFile = fixtureFile("readiness-replay.json")
        let journal = fixtureFile("freshness-stale.jsonl")
        let pairing = try PairingReplay.run(PairingReplay.load(pairingFile))
        let workers = try ReadinessReplay.run(ReadinessReplay.load(readinessFile))
        let freshness = try FreshnessReplay.run(journal)
        let partition = try PartitionReplay.run("plan")
        let writes: [(name: String, source: [String], write: (PreviewOptions) throws -> Void)] = [
            ("pairing", ["--pairing-replay", pairingFile.path], { try NativeCapture.write($0, pairing: pairing) }),
            ("readiness", ["--readiness-replay", readinessFile.path], { try NativeCapture.write($0, workers: workers) }),
            ("freshness", ["--freshness-replay", journal.path, "--destination", "overview"], { try NativeCapture.write($0, freshness: freshness) }),
            ("partition", ["--partition-fixture", "plan"], { try NativeCapture.write($0, partition: partition) }),
            ("service", ["--service", "live"], { try NativeCapture.write($0, service: .setup(.missingFromApp)) }),
            ("fixture", ["--fixture", "idle"], { try NativeCapture.write($0) }),
        ]
        for (name, source, write) in writes {
            var pictures: [Data] = []
            for appearance in CaptureAppearance.allCases {
                let out = directory.appendingPathComponent(name + "-" + appearance.rawValue + ".png")
                try write(PreviewOptions.parse(source + ["--capture", out.path, "--appearance", appearance.rawValue]))
                let corners = try Pixels(Data(contentsOf: out)).corners()
                #expect(corners.allSatisfy { appearance == .dark ? $0 < 0.5 : $0 > 0.5 }, Comment(rawValue: "\(name) \(appearance) \(corners)"))
                pictures.append(try Data(contentsOf: out))
            }
            // With no appearance each of them is now its dark capture (S-40).
            let plain = directory.appendingPathComponent(name + ".png")
            try write(PreviewOptions.parse(source + ["--capture", plain.path]))
            let same = try Pixels.distance(Data(contentsOf: plain), pictures[1])
            #expect(same.largest <= 1, Comment(rawValue: "\(name) \(same)"))
        }
        // The JSON export draws nothing, so an appearance beside it changes nothing.
        let told = directory.appendingPathComponent("told.json"), untold = directory.appendingPathComponent("untold.json")
        try NativeCapture.write(PreviewOptions.parse(["--pairing-replay", pairingFile.path, "--capture", told.path, "--capture-format", "inspector-json",
                                                      "--appearance", "dark"]), pairing: pairing)
        try NativeCapture.write(PreviewOptions.parse(["--pairing-replay", pairingFile.path, "--capture", untold.path,
                                                      "--capture-format", "inspector-json"]), pairing: pairing)
        #expect(try Data(contentsOf: told) == Data(contentsOf: untold))
    }
    @Test func aDarkCaptureKeepsTheLanguageItWasAskedFor() throws {
        // No wording belongs to an appearance: the same card in five languages is five dark pictures, each
        // different from its own light one.
        var darks: [Data] = []
        for language in ["en", "es", "de", "fr", "ja"] {
            let dark = try NativeCapture.png(FixturePresentation(.active), language: language, appearance: .dark)
            #expect(try Pixels(dark).corners().allSatisfy { $0 < 0.5 }, Comment(rawValue: language))
            #expect(try NativeCapture.png(FixturePresentation(.active), language: language, appearance: .light) != dark)
            darks.append(dark)
        }
        #expect(Set(darks).count == 5)
        // The diagnostic for a wrong word is the launcher's own, so the catalog gains no key for it.
        for language in ["en", "es", "de", "fr", "ja"] {
            #expect(PreviewStrings.bundle(language).localizedString(forKey: CaptureAppearance.usage, value: "MISSING", table: nil) == "MISSING")
        }
    }

    // MARK: The header in the toolbar (S-41)

    /// The overview replay's one read, as the launcher makes it: the four fixture reports, the pools in front.
    private func overviewReplay(pools: String = "pools-partial.json") async throws -> ConnectionState {
        let options = try PreviewOptions.parse(["--observe-snapshot", fixtureFile("studio-full.json").path,
                                                "--pools-snapshot", fixtureFile(pools).path,
                                                "--runner-snapshot", fixtureFile("lockkeeper/mixed.json").path,
                                                "--devices-snapshot", fixtureFile("devices-mixed.json").path, "--destination", "overview"])
        let host = try #require(options.observe).isolatedService()
        let state = await ServiceConnection(endpoint: host).fetch()
        await host.stopObserving()
        guard case .connected = state else { throw PreviewError.renderingFailed }
        return state
    }
    /// The first row of each run of drawn rows in these columns, top to bottom: drawn is anything not the bare surface.
    private func bandStarts(_ png: Data, columns: Range<Int>) throws -> [Int] {
        let capture = try Capture(png)
        let bare = try capture.matcher(try capture.colour(2, 2))
        let drawn = (0..<capture.height).map { y in columns.contains { !bare($0, y) } }
        return (0..<capture.height).filter { drawn[$0] && ($0 == 0 || !drawn[$0 - 1]) }
    }
    /// Where the first things under the header start since S-117 (measured on this replay's capture): the board's headline,
    /// 15 points below where the content starts (its section's 11 points and the numeral's own top), across the host column;
    /// and the row of places under it, across the whole width.
    static let headlineTop = 71, placesTop = 113
    /// The row the header's hairline is drawn on: the last of its 48 points (S-116).
    static let headerHairline = Int(BoardHeader.height) - 1
    @Test func inACaptureTheFirstPoolsTitleStartsJustBelowTheHeader() async throws {
        let content = CardContent.service(try await overviewReplay()).showing(.overview)
        let png = try NativeCapture.png(content, appearance: .dark)
        Attachment.record(Attachment(png, named: "header-board-dark.png"))
        // The right of the board, from 486: the header's Studio, connection and Compact, its hairline, then, since S-117, the row
        // of places, which leads the board under its headline. Nothing else stands between: this replay is not at capacity.
        let bands = try bandStarts(png, columns: 486..<1078)
        try #require(bands.count >= 3, Comment(rawValue: "\(bands)"))
        #expect(bands[0] > 4 && bands[0] < 24 && bands[1] == Self.headerHairline, Comment(rawValue: "\(bands)"))
        #expect(bands[2] == Self.placesTop, Comment(rawValue: "\(bands)"))
        // The content starts 56 points down, where the slim line put it, though the side margins are 22 (D-52).
        #expect(BoardHeader.contentTop == 56 && CardLayout.margin == 22, Comment(rawValue: "\(bands)"))
        // The left of the board: the mark and the name, the hairline, then the headline and the places under it.
        let host = try bandStarts(png, columns: 22..<462)
        #expect(host.count >= 4 && host[0] > 4 && host[0] < 24 && host[1] == Self.headerHairline
                && host[2] == Self.headlineTop && host[3] == Self.placesTop, Comment(rawValue: "\(host)"))
        #expect(Self.headlineTop - Int(BoardHeader.contentTop) == 15)
    }
    @Test func theHeaderNamesTheStudioAndCarriesTheFixtureOrReplayLabel() throws {
        // Three fixtures: each says it is one where the connection would be, after the name and the Studio. No view title.
        for fixture in StudioFixture.allCases {
            let card = StudioCard(presentation: FixturePresentation(fixture))
            #expect(card.header.words() == ["Signalbox", "Mac Studio", "Fixture preview"], Comment(rawValue: fixture.rawValue))
            #expect(card.header.connection == .label("Fixture preview") && !card.header.reportsProblem)
        }
        // A replay says so the same way, and whichever view is shown the header says the same: no repeated title.
        let freshness = try FreshnessReplay.run(fixtureFile("freshness-stale.jsonl"))
        let replay = CardContent.freshnessReplay(freshness)
        #expect(CardHeader(replay).words() == ["Signalbox", "Mac Studio", "Freshness replay"])
        var queues = replay
        queues.queues = QueuesContent.notObserved
        queues.destination = .queues
        #expect(CardHeader(queues) == CardHeader(replay) && !CardHeader(queues).words().contains("Queues") && !CardHeader(queues).words().contains("Overview"))
        #expect(CardHeader(queues).words(language: "de")[0] == PreviewStrings.text("Signalbox", language: "de"))
        // A render and a window draw the same header: the card that scrolls starts its content where the render does.
        let fixture = FixturePresentation(.active).content
        let render = try NativeCapture.png(fixture, appearance: .dark)
        let renderer = ImageRenderer(content: StudioCard(content: fixture, layout: CardLayout(scrolling: true))
            .frame(width: 1100, height: 760).environment(\.colorScheme, .dark))
        renderer.scale = 1
        var scrolled = Data()
        try NSAppearance(named: .darkAqua).map { appearance in
            var result: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
            appearance.performAsCurrentDrawingAppearance { result = Result { try NativeCapture.encode(renderer.nsImage) } }
            scrolled = try result.get()
        }
        let window = try bandStarts(scrolled, columns: 22..<462), picture = try bandStarts(render, columns: 22..<462)
        try #require(picture.count >= 3 && window.count >= 3, Comment(rawValue: "\(picture) \(window)"))
        #expect(Array(picture.prefix(3)) == Array(window.prefix(3)) && picture[1] == Self.headerHairline, Comment(rawValue: "\(picture) \(window)"))
    }
    @Test func aServiceThatCannotBeReachedSaysSoInTheHeaderInTheCautionRole() throws {
        for setup in SetupState.allCases {
            let header = CardHeader(CardContent.service(.setup(setup)))
            #expect(header.words() == ["Signalbox", "Mac Studio", "Setup needed"], Comment(rawValue: setup.rawValue))
            #expect(header.connection == .setup && header.reportsProblem && header.connectionRole == .caution)
        }
        // Connecting is not yet a problem, and a fixture never is. Neither draws the live dot.
        #expect(!CardHeader(CardContent.service(.connecting)).reportsProblem && CardHeader(CardContent.service(.connecting)).connection == .connecting)
        #expect(CardHeader(FixturePresentation(.unreadable).content).connectionRole == .secondaryText)
        // In the picture: the header holds the caution colour only while the service is unreachable (D-52's "#ffad71"), and
        // never the attention colour, which a failure keeps at its own section.
        func inHeader(_ role: Palette, _ content: CardContent) throws -> Int {
            let capture = try Capture(NativeCapture.png(content, appearance: .dark))
            let matches = try capture.matcher(try #require(role.value(in: .dark)))
            return (0..<Int(BoardHeader.height)).reduce(0) { sum, y in sum + (0..<1100).filter { matches($0, y) }.count }
        }
        #expect(try inHeader(.caution, CardContent.service(.setup(.unreachable))) > 20)
        #expect(try inHeader(.attention, CardContent.service(.setup(.unreachable))) == 0)
        #expect(try inHeader(.caution, CardContent.service(.connecting)) == 0)
        // The live dot is drawn only beside Live: a fixture and a service still connecting have none.
        let live = try #require(Palette.live.value(in: .dark))
        func dotInHeader(_ content: CardContent) throws -> Int {
            let capture = try Capture(NativeCapture.png(content, appearance: .dark))
            let matches = try capture.matcher(live)
            return (0..<Int(BoardHeader.height)).reduce(0) { sum, y in sum + (0..<1100).filter { matches($0, y) }.count }
        }
        #expect(try dotInHeader(CardContent.service(.connecting)) == 0 && dotInHeader(FixturePresentation(.active).content) == 0)
    }
    @Test func theWindowAndARenderSayTheSameHeaderFromOneFunction() async throws {
        let service = CardContent.service(try await overviewReplay())
        for picked in [nil, Destination.overview, .queues, .inspector] {
            let said = ServiceStudioView.header(service, requested: .overview, picked: picked)
            let shown = ServiceStudioView.shown(service, requested: .overview, picked: picked)
            #expect(said == StudioCard(content: shown).header, Comment(rawValue: "\(String(describing: picked))"))
            #expect(said == CardHeader(shown))
            // The header names no view: the same whichever is picked.
            #expect(said == ServiceStudioView.header(service, requested: .overview, picked: nil))
        }
        let live = ServiceStudioView.header(service, requested: .overview, picked: nil)
        #expect(live.connection == .live && live.words() == ["Signalbox", "Mac Studio", "Live"])
        // The live dot is drawn beside Live, in the header and nowhere under it.
        let dot = try #require(Palette.live.value(in: .dark))
        let capture = try Capture(NativeCapture.png(service.showing(.overview), appearance: .dark, size: CaptureSize(width: 1024, height: 768)))
        let matches = try capture.matcher(dot)
        let rows = (0..<capture.height).filter { y in (0..<capture.width).contains { matches($0, y) } }
        #expect(!rows.isEmpty && rows.allSatisfy { $0 < Int(BoardHeader.height) }, Comment(rawValue: "\(rows)"))
    }
    @Test func theHeaderFitsTheBoardInEveryLanguage() async throws {
        /// A view's own ideal width, nothing cut and nothing scaled: if that fits the room, nothing in it is truncated.
        func idealWidth(_ view: some View) throws -> CGFloat {
            let renderer = ImageRenderer(content: view.fixedSize())
            renderer.scale = 1
            return try #require(renderer.nsImage).size.width
        }
        // What the launcher's captures show: the overview replay, a replayed stale journal and a service that cannot be
        // reached, at the board's 1024 points; and the compact header at the meter's 480.
        let freshness = try FreshnessReplay.run(fixtureFile("freshness-stale.jsonl"))
        let contents = [CardContent.service(try await overviewReplay()).showing(.overview), CardContent.freshnessReplay(freshness),
                        CardContent.service(.setup(.unreachable)), CardContent.service(.connecting)]
        for language in ["en", "es", "de", "fr", "ja"] {
            for content in contents {
                let width = try idealWidth(BoardHeader(header: CardHeader(content), language: language))
                #expect(width > 200 && width <= 1024, Comment(rawValue: "\(language) \(content.headerKey) \(width)"))
                let compact = try idealWidth(BoardHeader(header: CardHeader(content), language: language, compact: true))
                #expect(compact < width && compact <= WindowLayout.meter.size.width, Comment(rawValue: "\(language) compact \(compact)"))
            }
        }
    }
    @Test func theHeadersWordsAndSpokenLabelsExistInEveryLanguage() throws {
        let keys = ["board.header.live", "board.header.offline", "board.header.connecting", "board.header.setup",
                    CardHeader.compactKey, CardHeader.expandKey]
        for language in ["en", "es", "de", "fr", "ja"] {
            let bundle = PreviewStrings.bundle(language)
            for key in keys + [CardHeader.nameKey, CardHeader.studioKey] {
                let value = bundle.localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && (value != key || key == CardHeader.nameKey || key == CardHeader.studioKey), Comment(rawValue: "\(language) \(key)"))
            }
            // The spoken count takes the language's plural, with the number in it.
            let one = ResourceText.count(CardHeader.sourcesKey, 1, language: language), two = ResourceText.count(CardHeader.sourcesKey, 2, language: language)
            #expect(one.contains("1") && two.contains("2") && one != CardHeader.sourcesKey, Comment(rawValue: "\(language) \(one) \(two)"))
            // Each connection is said in this language's words, and the spoken header starts with the drawn words.
            let setup = CardHeader(CardContent.service(.setup(.unreachable)))
            #expect(setup.words(language: language)[2] == PreviewStrings.text("board.header.setup", language: language))
            #expect(setup.spoken(language: language).hasPrefix(setup.words(language: language).joined(separator: ", ")))
        }
        #expect(ResourceText.count(CardHeader.sourcesKey, 1) == "1 source not current" && ResourceText.count(CardHeader.sourcesKey, 2) == "2 sources not current")
        #expect(PreviewStrings.text(CardHeader.compactKey) == "Compact" && PreviewStrings.text(CardHeader.expandKey) == "Expand")
        #expect(PreviewStrings.text("board.header.live") == "Live" && PreviewStrings.text("board.header.offline") == "Offline")
    }

    // MARK: The pools and the queue share one screen (S-65)

    /// The overview replay with every pool full, as the one screen shows it.
    private func oneScreen() async throws -> CardContent {
        CardContent.service(try await overviewReplay(pools: "pools-full.json")).showing(.overview)
    }
    /// The same card with other merge queues: its pools, their tickets and everything else unchanged.
    private func merging(_ content: CardContent, _ merge: [QueuesContent.MergeQueue]) throws -> CardContent {
        var changed = content, queues = try #require(content.queues)
        queues.merge = merge
        changed.queues = queues
        return changed
    }
    /// One queue as the fixture gives it, holding `count` queued branches.
    private func crowded(_ queue: QueuesContent.MergeQueue, _ count: Int) -> QueuesContent.MergeQueue {
        QueuesContent.MergeQueue(owner: queue.owner, state: queue.state, reason: queue.reason, runnerState: queue.runnerState,
                                 lastKnown: queue.lastKnown, ageSeconds: queue.ageSeconds, membershipComplete: queue.membershipComplete,
                                 memberCount: count, items: (1...count).map {
            QueuesContent.MergeItem(kind: "merge", branch: "slice/s\($0)-crowded", submittedCommit: nil, state: "queued", detail: nil, position: $0)
        }, ownerErrors: 0)
    }
    /// The rows on which two captures of one size differ by more than one step (B-08) somewhere in these columns.
    private func differingRows(_ one: Data, _ other: Data, columns: Range<Int>) throws -> [Int] {
        let a = try Pixels(one).bitmap, b = try Pixels(other).bitmap
        try #require(a.pixelsWide == b.pixelsWide && a.pixelsHigh == b.pixelsHigh && a.samplesPerPixel == b.samplesPerPixel
                     && a.bytesPerRow == b.bytesPerRow)
        let first = try #require(a.bitmapData), second = try #require(b.bitmapData)
        let samples = a.samplesPerPixel, row = a.bytesPerRow
        return (0..<a.pixelsHigh).filter { y in
            columns.contains { x in
                (0..<samples).contains { abs(Int(first[y * row + x * samples + $0]) - Int(second[y * row + x * samples + $0])) > 1 }
            }
        }
    }
    /// The rows on which a colour is drawn in these columns.
    private func rows(_ png: Data, _ colour: Palette, columns: Range<Int>) throws -> [Int] {
        let capture = try Capture(png)
        let matches = try capture.matcher(try #require(colour.value(in: .dark)))
        return (0..<capture.height).filter { y in columns.contains { matches($0, y) } }
    }
    /// The lowest row anything is drawn on in these columns: anything not the bare surface.
    private func lowestDrawnRow(_ png: Data, columns: Range<Int>) throws -> Int? {
        let capture = try Capture(png)
        let bare = try capture.matcher(try capture.colour(2, 2))
        return (0..<capture.height).last { y in columns.contains { !bare($0, y) } }
    }
    /// One view drawn dark on the surface, as a capture draws the card, in a frame of this size.
    private func dark(_ view: some View, width: CGFloat, height: CGFloat) throws -> Data {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height, alignment: .top)
            .foregroundStyle(Palette.text.color).typeStyle(.body).background(Palette.surface.color).environment(\.colorScheme, .dark))
        renderer.scale = 1
        var result: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        try #require(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance {
            result = Result { try NativeCapture.encode(renderer.nsImage) }
        }
        return try result.get()
    }
    @Test func theOneScreenHoldsEveryPoolEveryGhostAndEveryMergeQueue() async throws {
        let content = try await oneScreen()
        let resources = try #require(content.resources), queues = try #require(content.queues)
        // Every pool the report gives stands on the Studio's track, as a block or an allowance.
        let track = try #require(MachineTrack.tracks(content).first)
        #expect(resources.pools.count == 8)
        #expect(Set(track.blocks.map(\.id) + track.allowances.map(\.id)) == Set(resources.pools.map(\.id)))
        // Every ticket waiting for a pool of places stands behind it as a ghost, in the owner's order, the rest counted.
        let waits = try #require(ResourceRows.waits(content.queues))
        var standing = 0
        for pool in resources.pools where ResourceRows.standsBehind(pool, waits: waits) && pool.waitsRecorded {
            let tickets = waits.filter { $0.pool == pool.id }.map(\.id)
            let ghosts = ResourceRows.ghosts(pool, waits: waits)
            let named = ghosts.filter { $0.kind == .ticket }.map(\.id)
            #expect(named == Array(tickets.prefix(named.count)) && (named.count == tickets.count || ghosts.last?.kind == .more),
                    Comment(rawValue: "\(pool.id) \(named) of \(tickets)"))
            standing += tickets.count
        }
        #expect(standing > 0 && standing == waits.filter { wait in resources.pools.contains {
            $0.id == wait.pool && ResourceRows.standsBehind($0, waits: waits) && $0.waitsRecorded } }.count)
        // Only the named runner's merge queue has a section on the screen.
        #expect(queues.merge.map(\.owner) == ["lvla"])
        #expect(queues.merge.map { QueuesView.ownerName($0.owner) } == ["LVLA"])
        #expect(queues.mergeItemCount >= 4)
        // The picture is the pools beside the queues: next to the same card with no merge queue in it, only the host's
        // column changes, and the pools' column stays as it was, pixel for pixel.
        let png = try NativeCapture.png(content, appearance: .dark)
        Attachment.record(Attachment(png, named: "s65-one-screen-dark.png"))
        let noRunners = try merging(content, [])
        #expect(StudioCard.arrangement(noRunners, layout: CardLayout()) == nil)
        let none = try NativeCapture.png(noRunners, appearance: .dark)
        // Since S-120 the merge queues are the board's foot (STUDIO-BOARD.md § Work): the host's column stays as it was, pixel
        // for pixel, and what changes starts under it and runs across both columns. Nothing of it runs off the card.
        let hostEnd = try #require(try lowestDrawnRow(none, columns: 22..<462))
        let changed = try differingRows(png, none, columns: 22..<462)
        #expect(!changed.isEmpty && changed.min()! > hostEnd, Comment(rawValue: "from \(changed.min() ?? -1), host to \(hostEnd)"))
        #expect(try !differingRows(png, none, columns: 486..<1078).isEmpty)
        let lowest = try #require(try lowestDrawnRow(png, columns: 22..<1078))
        #expect(lowest > hostEnd && lowest < 760 - Int(CardLayout.margin), Comment(rawValue: "\(lowest)"))
        #expect(StudioCard(content: content).hostColumnHeight == 760 - BoardHeader.contentTop - CardLayout.margin - StudioCard.sectionSpacing)
        #expect(StudioCard(content: content).hostColumnHeight == CGFloat(760 - 56 - 22 - 24))
    }
    @Test func noWaitingTicketIsBothAGhostAndInTheQueueColumn() async throws {
        let content = try await oneScreen()
        let queues = try #require(content.queues)
        let waits = try #require(ResourceRows.waits(content.queues))
        try #require(!waits.isEmpty)
        // The column draws the merge queues and nothing else: no ticket's name is a branch or an owner in it.
        let column = MergeQueueColumn(content: queues)
        let drawn = Set(column.content.merge.flatMap { [$0.owner] + $0.items.map(\.branch) })
        #expect(drawn.isDisjoint(with: waits.map(\.id)), Comment(rawValue: "\(drawn)"))
        // A card whose tickets are gone draws the column exactly as before: the tickets were never in it.
        var noTickets = queues
        noTickets.waits = []
        let size = (width: CGFloat(440), height: CGFloat(500))
        #expect(try Pixels.distance(dark(MergeQueueColumn(content: queues), width: size.width, height: size.height),
                                    dark(MergeQueueColumn(content: noTickets), width: size.width, height: size.height)).largest <= 1)
        // The tickets stand behind their pools instead, and the resource-wait section is the queues region's alone.
        let ghosts = (content.resources?.pools ?? []).flatMap { ResourceRows.ghosts($0, waits: waits) }.filter { $0.kind == .ticket }
        #expect(!ghosts.isEmpty && Set(ghosts.map(\.id)).isSubset(of: Set(waits.map(\.id))))
    }
    @Test func theWideCardSetsThePoolsBesideTheQueuesAndTheCompactOneStacksThem() async throws {
        let content = try await oneScreen()
        // Compact and tall enough for both: at 760 by 900 every pool full leaves the queues no room (D-28).
        let compactSize = CaptureSize(width: 760, height: 1300)
        #expect(StudioCard.arrangement(content, layout: CardLayout()) == .sideBySide)
        #expect(StudioCard.arrangement(content, layout: CardLayout(size: compactSize.size)) == .stacked)
        #expect(StudioCard.arrangement(content.showing(.queues), layout: CardLayout()) == nil)
        // Against the same card whose runner publishes one of its branches as waiting, the runner's row is what differs: since
        // S-120 it counts "1 waiting" at its trailing edge. The branches themselves are behind the row, in its detail, and what
        // needs him is unchanged, so nothing above the row differs.
        let fewer = try merging(content, try #require(content.queues).merge.map { queue in
            var waiting = queue
            waiting.waiting = Array(queue.items.prefix(1).map(\.branch))
            return waiting
        })
        // Wide: the queues are the board's foot, under both columns (S-120): every changed row, in either column, is under the
        // other pools' meters, whose last held segment is the lowest of the held colour in the host's column.
        let wide = try NativeCapture.png(content, appearance: .dark), wideFewer = try NativeCapture.png(fewer, appearance: .dark)
        let besideRows = try differingRows(wide, wideFewer, columns: 22..<1078)
        let held = try rows(wide, .held, columns: 22..<462)
        try #require(!besideRows.isEmpty && !held.isEmpty)
        #expect(try !differingRows(wide, wideFewer, columns: 486..<1078).isEmpty)
        #expect(besideRows.min()! > held.max()!, Comment(rawValue: "queues from \(besideRows.min()!), meters to \(held.max()!)"))
        // Compact: the queues come after the pools, every changed row below the last tile.
        let compact = try NativeCapture.png(content, appearance: .dark, size: compactSize)
        Attachment.record(Attachment(compact, named: "s65-one-screen-compact-dark.png"))
        Attachment.record(Attachment(try NativeCapture.png(content, appearance: .dark, size: CaptureSize(width: 760, height: 1800)),
                                     named: "s65-one-screen-760x1800-dark.png"))
        // The Demonstrate step's captures: the overview replay, dark, at the default size and at 760 by 900.
        let demonstrate = CardContent.service(try await overviewReplay()).showing(.overview)
        Attachment.record(Attachment(try NativeCapture.png(demonstrate, appearance: .dark), named: "s65-demonstrate-1100x760-dark.png"))
        Attachment.record(Attachment(try NativeCapture.png(demonstrate, appearance: .dark, size: CaptureSize(width: 760, height: 900)),
                                     named: "s65-demonstrate-760x900-dark.png"))
        let compactFewer = try NativeCapture.png(fewer, appearance: .dark, size: compactSize)
        let underRows = try differingRows(compact, compactFewer, columns: 22..<738)
        let compactHeld = try rows(compact, .held, columns: 22..<738)
        try #require(!compactHeld.isEmpty)
        #expect(!underRows.isEmpty && underRows.min()! > compactHeld.max()!,
                Comment(rawValue: "queues \(underRows.min() ?? -1)…\(underRows.max() ?? -1), tiles to \(compactHeld.max()!)"))
    }
    @Test func theSwitchOffersTheOneScreenAndTheInspectorAndTheQueuesAreACaptureRegion() async throws {
        // The switch had two entries, neither a separate overview nor a separate queues; S-66 removed it.
        #expect(Destination.offered.isEmpty)
        #expect(Destination.captured == [.overview, .queues, .inspector, .machines])
        // The launcher still takes each capture region, and nothing else, whatever the window offers. Since S-115 that
        // includes the link's setup as Machines opens it.
        for word in ["overview", "queues", "inspector", "machines"] {
            #expect(try PreviewOptions.parse(["--service", "live", "--capture", "/o.png", "--destination", word]).destination?.rawValue == word)
        }
        for word in ["automatic", "Queues", "pools", ""] {
            #expect(throws: PreviewError.invalidArguments, Comment(rawValue: word)) {
                try PreviewOptions.parse(["--service", "live", "--capture", "/o.png", "--destination", word])
            }
        }
        // A window asked for the queues opens the one screen, which holds them.
        let state = try await overviewReplay(pools: "pools-full.json")
        let service = CardContent.service(state)
        #expect(Destination.queues.windowed == .overview && Destination.inspector.windowed == .inspector)
        #expect(ServiceStudioView.shown(service, requested: .queues, picked: nil).destination == .overview)
        // `--destination queues` still captures the queues alone, and its export is still the queues content.
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let picture = directory.appendingPathComponent("queues.png"), export = directory.appendingPathComponent("queues.json")
        try NativeCapture.write(PreviewOptions.parse(["--service", "live", "--destination", "queues", "--capture", picture.path]), service: state)
        try NativeCapture.write(PreviewOptions.parse(["--service", "live", "--destination", "queues", "--capture", export.path,
                                                      "--capture-format", "inspector-json"]), service: state)
        #expect(try Data(contentsOf: export) == (try #require(service.queues)).json())
        let alone = try Data(contentsOf: picture)
        #expect(try Pixels.distance(alone, NativeCapture.png(service.showing(.queues))).largest <= 1)
        #expect(try Pixels.distance(alone, NativeCapture.png(service.showing(.overview))).pixels > 10_000)
        // The header names no view (S-116): the same over the queues as over the board.
        #expect(CardHeader(service.showing(.queues)) == CardHeader(service.showing(.overview)))
    }
    @Test func aQueueWithMoreBranchesThanFitSaysHowManyAreBelowInEveryLanguage() async throws {
        let content = try await oneScreen()
        var merge = try #require(content.queues).merge
        let lvla = try #require(merge.firstIndex { $0.owner == "lvla" })
        merge[lvla] = crowded(merge[lvla], 40)
        let full = try merging(content, merge)
        // A render tries the queues region's limits first, then one branch fewer at a time, down to none.
        let candidates = MergeQueueColumn.candidates(merge)
        let rows = MergeQueueColumn.limits(merge)
        #expect(rows.first == QueuesView.itemLimits(merge) && rows.last == merge.map { _ in 0 })
        #expect(zip(rows, rows.dropFirst()).allSatisfy { $0.reduce(0, +) == $1.reduce(0, +) + 1 })
        // The same limits with each queue that lists no branch folded to one line, down to every queue one line, and last the
        // title alone, which says how many branches are below in all.
        #expect(candidates == rows.map(MergeQueueColumn.Candidate.rows) + rows.map(MergeQueueColumn.Candidate.folded) + [.title])
        // A queue folded to one line still says how many of its branches are below.
        #expect(MergeQueueColumn.summary(merge[lvla]) == "40 more branches below")
        // In a column too short for them all, the one drawn is one of those, with fewer branches than the queue has, so the
        // queue says how many are below it.
        let queues = try #require(full.queues)
        let column = try dark(MergeQueueColumn(content: queues, width: 440), width: 440, height: 420)
        let match = try candidates.firstIndex {
            try Pixels.distance(column, dark(MergeQueueColumn(content: queues, width: 440, drawn: $0), width: 440, height: 420)).largest <= 1
        }
        let drawn = try #require(match.map { candidates[$0] }, "no candidate matches the drawn column")
        switch drawn {
        case .rows(let limits), .folded(let limits): #expect(limits[lvla] < rows[0][lvla], Comment(rawValue: "\(drawn)"))
        case .title: break
        }
        #expect(drawn != candidates[0], Comment(rawValue: "\(drawn)"))
        // Nothing runs off the card: wide and compact, the drawn content ends inside the bottom margin. Wide, the crowded
        // queue fills the host's column down to the room's end. Since S-116 the pools column beside it ends at row 750 at the
        // default size, its devices' title in the bottom margin (WindowLayoutTests pins that, and a capture naming no size
        // grows), so wide it is the queues' own column that is read here.
        for size in [CaptureSize.standard, CaptureSize(width: 760, height: 1300)] {
            let png = try NativeCapture.png(full, appearance: .dark, size: size)
            Attachment.record(Attachment(png, named: "s65-crowded-\(size.width)x\(size.height)-dark.png"))
            let read = size == .standard ? 22..<462 : 22..<(size.width - 22)
            let lowest = try #require(try lowestDrawnRow(png, columns: read))
            #expect(lowest < size.height - Int(CardLayout.margin) / 2, Comment(rawValue: "\(size) \(lowest)"))
            if size == .standard {
                let column = try #require(try lowestDrawnRow(png, columns: 22..<462))
                #expect(column > 600, Comment(rawValue: "\(column)"))
            }
        }
        // The count is plural-correct in each of the five languages.
        let expected = ["en": ["1 more branch below", "2 more branches below"], "es": ["1 rama más debajo", "2 ramas más debajo"],
                        "de": ["1 weiterer Branch darunter", "2 weitere Branches darunter"],
                        "fr": ["1 autre branche plus bas", "2 autres branches plus bas"],
                        "ja": ["下にあと 1 件のブランチ", "下にあと 2 件のブランチ"]]
        for (language, forms) in expected {
            #expect([1, 2].map { MergeQueueColumn.more($0, language: language) } == forms, Comment(rawValue: language))
            #expect(MergeQueueColumn.more(26, language: language).contains("26"))
        }
    }

    // MARK: The board first (S-115)

    /// A running Worker link as the service reports it: listening, or in the state and with the requests given.
    private func link(state: String = "listening", error: String? = nil, requests: [String] = []) throws -> LinkPanelContent {
        let identity = LinkIdentityContent(.ready(LinkIdentity(
            fingerprint: try PublicKeyFingerprint(sha256: String(repeating: "ab", count: 32)),
            machine: MachineIdentity(installationID: try #require(UUID(uuidString: "5a1d0c0e-0000-4000-8000-000000000115"))),
            instanceID: try #require(UUID(uuidString: "5a1d0c0e-0000-4000-8000-000000001150")), startCounter: 1, certificate: Data())))
        var pairing = PairingContent(records: [], events: [], now: Date(timeIntervalSince1970: 42))
        pairing.workers = requests.map {
            PairingContent.Row(host: $0, state: "pending", hasCredentialReference: false, fingerprint: "abababababab", codeLapsesInSeconds: 90)
        }
        return LinkPanelContent(link: LinkSnapshot(state: state, port: 4433, startCounter: 1, error: error, identity: identity, pairing: pairing,
                                                   workers: WorkerContent(workers: [], capacity: CapacityGrouping(studioPlaces: nil, rows: []))))
    }
    /// A service reading with the link beside it, as the window holds it before anyone picks.
    private func linked(_ state: ConnectionState, _ panel: LinkPanelContent) -> CardContent {
        var content = CardContent.service(state)
        content.link = panel
        return content
    }
    /// The overview replay's read with every numbered place free: a fresh pool that holds nothing yet.
    private func emptyPools() async throws -> ConnectionState {
        var snapshot = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: fixtureFile("pools-full.json"))) as? [String: Any])
        var pools = try #require(snapshot["pools"] as? [[String: Any]])
        let numbered = try #require(pools.firstIndex { $0["id"] as? String == "numbered" })
        let slots = try #require(pools[numbered]["slots"] as? [[String: Any]])
        pools[numbered]["slots"] = slots.map { ["holder": NSNull(), "id": $0["id"] ?? "", "state": "idle"] }
        pools[numbered]["held"] = 0; pools[numbered]["free"] = slots.count
        snapshot["pools"] = pools
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("pools-empty.json")
        try JSONSerialization.data(withJSONObject: snapshot).write(to: file)
        let options = try PreviewOptions.parse(["--observe-snapshot", fixtureFile("studio-full.json").path, "--pools-snapshot", file.path])
        let host = try #require(options.observe).isolatedService()
        let state = await ServiceConnection(endpoint: host).fetch()
        await host.stopObserving()
        guard case .connected = state else { throw PreviewError.renderingFailed }
        return state
    }

    @Test func aLinkedLaunchOpensOnTheSixPlacesAndStaysThereAfterAReconnect() async throws {
        let state = try await overviewReplay(pools: "pools-full.json")
        let card = linked(state, try link())
        // The board, not the link panel: the six numbered places, every one of them read.
        let shown = ServiceStudioView.shown(card, requested: nil, picked: nil)
        #expect(Destination.initial(card, requested: nil) == .overview && shown.destination == .overview)
        let numbered = try #require(shown.resources?.pools.first { $0.id == "numbered" })
        #expect(ResourceRowsContent.places(numbered).count == 6 && shown.resources == CardContent.service(state).resources)
        #expect(shown.link == card.link)
        // A reconnect drops the reading and the link for a while: the window still shows the board, with nothing read.
        let reconnecting = ServiceStudioView.shown(CardContent.service(.connecting), requested: nil, picked: nil)
        #expect(reconnecting.destination == .overview && reconnecting.resources == .notObserved)
        // A Worker connection can arrive before the pools reading: the board stands, saying the places are not read.
        var early = CardContent.service(.connecting)
        early.link = try link(requests: ["a0000001"])
        #expect(ServiceStudioView.shown(early, requested: nil, picked: nil).destination == .overview)
        #expect(ServiceStudioView.shown(early, requested: nil, picked: nil).resources == .notObserved)
        // Read again, the board is still first.
        #expect(ServiceStudioView.shown(card, requested: nil, picked: nil) == shown)
        // A launch that names its view still gets it, as a replay does.
        #expect(ServiceStudioView.shown(card, requested: .inspector, picked: nil).destination == .inspector)
        #expect(ServiceStudioView.shown(card, requested: .queues, picked: nil).destination == .overview)
        #expect(ServiceStudioView.shown(card, requested: .machines, picked: nil).destination == .machines)
    }
    @Test func beforeAReadTheBoardSaysUnavailableAndAFreshEmptyPoolShowsFreePlaces() async throws {
        // Nothing read yet: the places are unread, drawn broken, never free.
        let unread = ServiceStudioView.shown(CardContent.service(.connecting), requested: nil, picked: nil)
        #expect(unread.destination == .overview && MachineTrack.broken(unread.resources))
        #expect(SourceState.pools(try #require(unread.resources))?.kind == .unread)
        #expect(MachineTrack.tracks(unread).first?.blocks.isEmpty == true)
        // A pool read now that holds nothing: every place is a free tile, and none is unknown.
        let empty = ServiceStudioView.shown(linked(try await emptyPools(), try link()), requested: nil, picked: nil)
        #expect(empty.destination == .overview && !MachineTrack.broken(empty.resources))
        let numbered = try #require(empty.resources?.pools.first { $0.id == "numbered" })
        let tiles = SlotTile.contents(numbered)
        #expect(tiles.count == 6 && tiles.allSatisfy { $0.state == .free }, Comment(rawValue: "\(tiles.map(\.state))"))
        // The two pictures differ: unavailable is not drawn as six free places.
        #expect(try Pixels.distance(NativeCapture.png(unread, appearance: .dark), NativeCapture.png(empty, appearance: .dark)).pixels > 10_000)
    }
    @Test func machinesOpensAPendingApprovalOrABindErrorAndReturnsToTheSameBoard() async throws {
        let state = try await overviewReplay(pools: "pools-full.json")
        // What the row in Machines says the link needs.
        let waiting = try link(requests: ["a0000001"]), unbound = try link(state: "setup", error: "credentialUnavailable"), quiet = try link()
        #expect(MachinesEntry.summary(waiting.link) == "1 request waiting for approval" && MachinesEntry.role(waiting.link) == .attention)
        #expect(MachinesEntry.summary(unbound.link) == "Setup needed" && MachinesEntry.role(unbound.link) == .attention)
        #expect(MachinesEntry.summary(quiet.link) == LinkPanel.listener(quiet.link) && !MachinesEntry.needsSetup(quiet.link))
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        for (name, panel) in [("pending", waiting), ("bind-error", unbound)] {
            let card = linked(state, panel)
            let board = ServiceStudioView.shown(card, requested: nil, picked: nil)
            // One selection opens the existing link panel beside the host, with the same link: nothing is closed.
            let setup = ServiceStudioView.shown(card, requested: nil, picked: .machines)
            #expect(setup.destination == .machines && setup.link == panel)
            // Back is the same board.
            #expect(ServiceStudioView.shown(card, requested: nil, picked: .overview) == board)
            let boardPNG = try NativeCapture.png(board, appearance: .dark), setupPNG = try NativeCapture.png(setup, appearance: .dark)
            #expect(try Pixels.distance(boardPNG, setupPNG).pixels > 10_000)
            #expect(try samePicture(NativeCapture.png(ServiceStudioView.shown(card, requested: nil, picked: .overview), appearance: .dark), boardPNG))
            // The board with a link draws Machines; the same board without one does not.
            #expect(try Pixels.distance(boardPNG, NativeCapture.png(CardContent.service(state).showing(.overview), appearance: .dark)).pixels > 0)
            Attachment.record(Attachment(boardPNG, named: "s115-board-\(name)-dark.png"))
            Attachment.record(Attachment(setupPNG, named: "s115-machines-\(name)-dark.png"))
            // A link-state capture is the window's route: the board unless it names the link's setup.
            let picture = directory.appendingPathComponent("\(name).png"), opened = directory.appendingPathComponent("\(name)-machines.png")
            try NativeCapture.write(try PreviewOptions.parse(["--link-state", "/s.json", "--capture", picture.path, "--capture-size", "1100x760"]),
                                    link: panel, studio: state)
            try NativeCapture.write(try PreviewOptions.parse(["--link-state", "/s.json", "--capture", opened.path, "--capture-size", "1100x760",
                                                              "--destination", "machines"]), link: panel, studio: state)
            let file = CardContent.linkState(panel, studio: state)
            #expect(try samePicture(Data(contentsOf: picture), NativeCapture.png(file.showing(.overview))))
            #expect(try samePicture(Data(contentsOf: opened), NativeCapture.png(file.showing(.machines))))
        }
        // Without a link there is no setup to open: the link's setup is the board.
        #expect(CardContent.service(state).showing(.machines).destination == .overview)
    }
    @Test func aLinkUpdateLeavesTheChosenViewTheSelectedPlaceAndTheServiceAsTheyWere() async throws {
        let state = try await overviewReplay(pools: "pools-full.json")
        let before = linked(state, try link()), after = linked(state, try link(requests: ["a0000001", "a0000002"]))
        // The view picked stays picked through a link update, and shows the link as it is now.
        #expect(ServiceStudioView.shown(after, requested: nil, picked: .machines).destination == .machines)
        #expect(ServiceStudioView.shown(after, requested: nil, picked: .machines).link == after.link)
        #expect(ServiceStudioView.shown(after, requested: nil, picked: .overview).destination == .overview)
        // A reconnect that drops the link shows the board for that reading, and the setup again once the link is read.
        #expect(ServiceStudioView.shown(CardContent.service(.connecting), requested: nil, picked: .machines).destination == .overview)
        #expect(ServiceStudioView.shown(before, requested: nil, picked: .machines).destination == .machines)
        // A place selected on the board stays selected with the same holder: the update changed the link alone.
        let key = SlotSelection.key(pool: "numbered", place: "slot-2")
        let selected = try #require(SlotSelection.select(key, in: ServiceStudioView.shown(before, requested: nil, picked: nil).resources))
        #expect(selected.following(ServiceStudioView.shown(after, requested: nil, picked: nil).resources) == selected)
        // The window's service stays attached: one loop, still running, whatever the window shows.
        let model = ServiceModel(connection: ServiceConnection(endpoint: try #require(try PreviewOptions.parse(
            ["--observe-snapshot", fixtureFile("studio-full.json").path, "--pools-snapshot", fixtureFile("pools-full.json").path]).observe).isolatedService()))
        ServiceStudioView.opened(model)
        ServiceStudioView.opened(model)
        ServiceStudioView.closed(model)
        #expect(model.isRunning && model.loopsStarted == 1)
        model.stop()
    }
    @Test func machinesSaysItsWordsAndSpokenLabelsInEveryLanguage() throws {
        let one = try link(requests: ["a0000001"]), two = try link(requests: ["a0000001", "a0000002"])
        let expected = ["en": ("Machines", "1 request waiting for approval", "2 requests waiting for approval"),
                        "es": ("Máquinas", "1 solicitud pendiente de aprobación", "2 solicitudes pendientes de aprobación"),
                        "de": ("Rechner", "1 Anfrage wartet auf Freigabe", "2 Anfragen warten auf Freigabe"),
                        "fr": ("Machines", "1 demande en attente d’approbation", "2 demandes en attente d’approbation"),
                        "ja": ("マシン", "承認待ちの要求 1 件", "承認待ちの要求 2 件")]
        for (language, words) in expected {
            #expect(PreviewStrings.text(MachinesEntry.titleKey, language: language) == words.0)
            #expect(MachinesEntry.summary(one.link, language: language) == words.1, Comment(rawValue: language))
            #expect(MachinesEntry.summary(two.link, language: language) == words.2, Comment(rawValue: language))
            // Every word is translated, none is its key, and the spoken label names the section, the link and what it needs.
            for key in [MachinesEntry.titleKey, MachinesEntry.linkKey, MachinesEntry.setupKey, MachinesEntry.openKey, MachinesEntry.backKey] {
                let word = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(word != "MISSING" && word != key, Comment(rawValue: "\(language) \(key)"))
            }
            let spoken = MachinesEntry.spoken(one.link, language: language)
            #expect(spoken == [words.0, PreviewStrings.text(MachinesEntry.linkKey, language: language), words.1].joined(separator: ", "))
        }
        #expect(MachinesEntry.spoken(one.link) == "Machines, Worker link, 1 request waiting for approval")
    }
    // MARK: The review matrix (S-133)

    @Test func aBlankCorruptShiftedOrClippedCaptureIsRejectedWhateverItsWriteReturned() throws {
        // A launcher can exit zero and leave an empty, truncated or clipped picture (STUDIO-BOARD.md § Review): the review reads
        // each capture's own bytes instead. A board's shape, drawn inside its margins, has no fault in either appearance.
        let size = CaptureSize(width: 1024, height: 768)
        let board: [(x: Int, y: Int, wide: Int, high: Int)] = [(22, 12, 21, 21), (66, 16, 120, 14), (22, 47, 980, 1), (22, 100, 156, 115),
                                                               (187, 100, 156, 115), (22, 260, 600, 13), (22, 700, 400, 13)]
        for dark in [true, false] {
            let picture = try #require(ReviewPicture(try painted(size, dark: dark, blocks: board)))
            #expect(picture.faults(size).isEmpty && picture.dark == dark && picture.left == 22 && picture.right == 1001 && picture.bands == 5)
        }
        // Nothing drawn, or next to nothing: blank.
        #expect(ReviewPicture.faults(try painted(size, blocks: []), size) == [.blank])
        #expect(ReviewPicture.faults(try painted(size, blocks: [(22, 12, 21, 21)]), size) == [.blank])
        // Not a whole picture: corrupt.
        let whole = try painted(size, blocks: board)
        for broken in [Data(), whole.prefix(whole.count / 2), Data("not a picture".utf8)] {
            #expect(ReviewPicture.faults(Data(broken), size) == [.corrupt])
        }
        // Another size than asked for, a board shifted off its margin, and ink past the trailing margin or at the foot.
        #expect(ReviewPicture.faults(whole, CaptureSize.standard) == [.wrongSize])
        #expect(ReviewPicture.faults(try painted(size, blocks: board.map { ($0.x - 12, $0.y, $0.wide, $0.high) }), size) == [.leftMargin])
        #expect(ReviewPicture.faults(try painted(size, blocks: board + [(990, 300, 30, 13)]), size) == [.rightEdge])
        let cut = try painted(size, blocks: board + [(22, 758, 400, 10)])
        #expect(ReviewPicture.faults(cut, size) == [.bottomEdge] && ReviewPicture.faults(cut, size, foot: false).isEmpty)
        #expect(ReviewPicture.faults(try painted(size, blocks: board + [(22, 750, 400, 9)]), size).isEmpty)

        // Through the launcher's own write: the file it leaves is read, and the same file cut short is refused though nothing failed.
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let out = directory.appendingPathComponent("active.png")
        try NativeCapture.write(PreviewOptions.parse(["--fixture", "active", "--capture", out.path, "--capture-size", "1024x768", "--appearance", "dark"]))
        let written = try Data(contentsOf: out)
        let faults = ReviewPicture.faults(written, size)
        #expect(!faults.contains(.corrupt) && !faults.contains(.blank) && !faults.contains(.wrongSize), Comment(rawValue: "\(faults)"))
        try written.prefix(written.count - 4_096).write(to: out)
        #expect(ReviewPicture.faults(try Data(contentsOf: out), size) == [.corrupt])
    }

    @Test func everyBoardWordAndSpokenLabelHasItsFiveLanguagesItsPluralFormsAndTheSameArguments() throws {
        // STUDIO-BOARD.md § Review: `board.*` wording and spoken labels in en/es/de/fr/ja with their plurals. Read from the catalogue the
        // app ships, so a key added in English alone, a plural with a form missing or a translation that drops its number fails here.
        let catalog = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: repositoryRoot.appendingPathComponent("Resources/Localizable.xcstrings")))
                                   as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        let keys = strings.keys.filter { $0.hasPrefix("board.") }.sorted()
        #expect(keys.count >= 150, Comment(rawValue: "\(keys.count) board keys"))
        let arguments = try NSRegularExpression(pattern: "%(?:[0-9]+\\$)?(?:lld|ld|lu|llu|d|u|@|s|f|\\.[0-9]+f)")
        func specifiers(_ text: String) -> [String] {
            arguments.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
                .map { String(text[$0]).split(separator: "$").last.map(String.init) ?? "" }.sorted()
        }
        var plurals = 0
        for key in keys {
            let entry = try #require(strings[key] as? [String: Any]), localizations = try #require(entry["localizations"] as? [String: Any], Comment(rawValue: key))
            var english: [String]?
            for language in ["en", "es", "de", "fr", "ja"] {
                let note = Comment(rawValue: "\(key) \(language)")
                let localization = try #require(localizations[language] as? [String: Any], note)
                let forms: [String]
                if let unit = localization["stringUnit"] as? [String: Any] {
                    #expect(unit["state"] as? String == "translated", note)
                    forms = [try #require(unit["value"] as? String, note)]
                } else {
                    let plural = try #require((localization["variations"] as? [String: Any])?["plural"] as? [String: Any], note)
                    // English, Spanish, German and French say one and more apart; Japanese has the one form.
                    #expect(Set(plural.keys).isSuperset(of: language == "ja" ? ["other"] : ["one", "other"]), note)
                    forms = plural.values.compactMap { (($0 as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String }
                    #expect(forms.count == plural.count, note)
                    if language == "en" { plurals += 1 }
                }
                #expect(forms.allSatisfy { !$0.isEmpty && $0 != key }, note)
                // Every form takes the arguments the English one does, so no language drops a count or a name.
                let taken = Set(forms.flatMap(specifiers))
                if let english { #expect(taken == Set(english), note) } else { english = Array(taken) }
                // And the app's own bundle for that language finds it.
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", note)
            }
        }
        #expect(plurals >= 15, Comment(rawValue: "\(plurals) plural board keys"))
        // The plural forms the review states draw read their number in every language.
        for language in ["en", "es", "de", "fr", "ja"] {
            for count in [1, 2, 5] {
                let request = ResourceText.count(MachinesEntry.requestsKey, count, language: language)
                #expect(request.contains(String(count)) && request != MachinesEntry.requestsKey, Comment(rawValue: "\(language) \(request)"))
            }
        }
    }
}
