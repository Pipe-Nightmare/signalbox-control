import AppKit
import Foundation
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
/// A rendered capture, read a pixel at a time. Positions are in the default 1100×760 card: 24 of padding,
/// the 32-point mark, 10 of spacing, then the title.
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
    func surfaceBesideTitle() throws -> Double { try luminance(61, 40) }
    /// The darkest and the lightest luminance among the title's own pixels.
    func titleExtremes() throws -> (darkest: Double, lightest: Double) {
        var darkest = 1.0, lightest = 0.0
        for y in 22..<58 { for x in 66..<170 { let value = try luminance(x, y); darkest = min(darkest, value); lightest = max(lightest, value) } }
        return (darkest, lightest)
    }
    static func contrast(_ one: Double, _ other: Double) -> Double { (max(one, other) + 0.05) / (min(one, other) + 0.05) }
    /// How far apart two captures are: how many pixels differ at all, and the largest step in any channel, in 255ths.
    /// The renderer does not repeat itself to the last bit within one process: its first pictures of a card can sit
    /// one step away from its later ones in a few hundred scattered pixels (B-08). So "the same picture" is a largest
    /// step of at most one, and a different appearance is hundreds of thousands of pixels and many steps away.
    static func distance(_ one: Data, _ other: Data) throws -> (pixels: Int, largest: Int) {
        let a = try Pixels(one).bitmap, b = try Pixels(other).bitmap
        try #require(a.pixelsWide == b.pixelsWide && a.pixelsHigh == b.pixelsHigh && a.samplesPerPixel == b.samplesPerPixel)
        let first = try #require(a.bitmapData), second = try #require(b.bitmapData)
        var pixels = 0, largest = 0
        for y in 0..<a.pixelsHigh {
            for x in 0..<a.pixelsWide {
                var step = 0
                for sample in 0..<a.samplesPerPixel {
                    let offset = x * a.samplesPerPixel + sample
                    step = max(step, abs(Int(first[y * a.bytesPerRow + offset]) - Int(second[y * b.bytesPerRow + offset])))
                }
                if step > 0 { pixels += 1; largest = max(largest, step) }
            }
        }
        return (pixels, largest)
    }
}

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
            #expect(first == second)
            let bitmap = try #require(NSBitmapImageRep(data: first))
            #expect(bitmap.pixelsWide == 1100)
            #expect(bitmap.pixelsHigh == 760)
            captures.append(first)
        }
        #expect(Set(captures).count == 3)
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
        // Not given, it is the stated default, which is light.
        #expect(try PreviewOptions.parse(["--capture", "/o.png"]).appearance == CaptureAppearance.unspecified)
        #expect(CaptureAppearance.unspecified == .light)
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
    @Test func aCaptureWithNoAppearanceIsTheLightOnePixelForPixel() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let plain = directory.appendingPathComponent("plain.png"), light = directory.appendingPathComponent("light.png")
        let dark = directory.appendingPathComponent("dark.png")
        try NativeCapture.write(PreviewOptions.parse(["--fixture", "active", "--capture", plain.path]))
        try NativeCapture.write(PreviewOptions.parse(["--fixture", "active", "--capture", light.path, "--appearance", "light"]))
        try NativeCapture.write(PreviewOptions.parse(["--fixture", "active", "--capture", dark.path, "--appearance", "dark"]))
        let untold = try Data(contentsOf: plain), asked = try Data(contentsOf: light)
        let same = try Pixels.distance(untold, asked), other = try Pixels.distance(untold, Data(contentsOf: dark))
        #expect(same.largest <= 1, Comment(rawValue: "\(same)"))
        #expect(other.pixels > 400_000 && other.largest > 100, Comment(rawValue: "\(other)"))
        #expect(try Pixels.distance(untold, NativeCapture.png(FixturePresentation(.active))).largest <= 1)
        // The light capture is also the one this renderer drew before it could be told: the card with nothing named.
        let before = ImageRenderer(content: StudioCard(presentation: FixturePresentation(.active)))
        before.scale = 1
        let unchanged = try Pixels.distance(NativeCapture.encode(before.nsImage), asked)
        #expect(unchanged.largest <= 1, Comment(rawValue: "\(unchanged)"))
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
            // With no appearance each of them is still its light capture.
            let plain = directory.appendingPathComponent(name + ".png")
            try write(PreviewOptions.parse(source + ["--capture", plain.path]))
            let same = try Pixels.distance(Data(contentsOf: plain), pictures[0])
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
}
