import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SignalboxControl

@MainActor @Suite struct AppearanceTests {
    private func isolatedSuite() -> (name: String, defaults: UserDefaults) {
        let name = "com.signalbox.control.preview.appearance-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (name, defaults)
    }

    @Test func noStoredChoiceResolvesToDarkRegardlessOfSystemAppearance() throws {
        let (name, defaults) = isolatedSuite()
        defer { defaults.removePersistentDomain(forName: name) }

        // Even under a light system appearance, an empty defaults suite resolves to Dark.
        let lightSystem = try #require(NSAppearance(named: .aqua))
        let darkSystem = try #require(NSAppearance(named: .darkAqua))

        for system in [lightSystem, darkSystem] {
            var applied: NSAppearance?
            system.performAsCurrentDrawingAppearance {
                let store = AppearanceStore(defaults: defaults) { applied = $0 }
                store.apply()
                #expect(store.choice == .dark)
            }
            #expect(applied?.name == .darkAqua)
        }
    }

    @Test func eachStoredChoiceResolvesAsNamedAndFollowSystemLeavesNoOverride() {
        #expect(AppearanceChoice.dark.nsAppearance?.name == .darkAqua)
        #expect(AppearanceChoice.light.nsAppearance?.name == .aqua)
        #expect(AppearanceChoice.system.nsAppearance == nil)

        let (name, defaults) = isolatedSuite()
        defer { defaults.removePersistentDomain(forName: name) }

        for choice in AppearanceChoice.allCases {
            choice.write(to: defaults)
            var applied: NSAppearance? = NSAppearance(named: .vibrantDark)
            let store = AppearanceStore(defaults: defaults) { applied = $0 }
            store.apply()
            #expect(store.choice == choice)
            #expect(applied?.name == choice.nsAppearance?.name)
        }
    }

    @Test func choicePersistsAcrossInstancesAndUnreadableValueFallsBackToDark() {
        let (name, defaults) = isolatedSuite()
        defer { defaults.removePersistentDomain(forName: name) }

        var applied: [NSAppearance?] = []
        let first = AppearanceStore(defaults: defaults) { applied.append($0) }
        #expect(first.choice == .dark)

        first.choice = .light
        #expect(applied.last??.name == .aqua)

        let second = AppearanceStore(defaults: defaults) { _ in }
        #expect(second.choice == .light)

        second.choice = .system
        let third = AppearanceStore(defaults: defaults) { _ in }
        #expect(third.choice == .system)

        // Unreadable or non-string stored values fall back to Dark.
        defaults.set("sepia", forKey: AppearanceChoice.defaultsKey)
        #expect(AppearanceChoice.read(from: defaults) == .dark)

        defaults.set(["bad": 1], forKey: AppearanceChoice.defaultsKey)
        #expect(AppearanceChoice.read(from: defaults) == .dark)

        defaults.set(42, forKey: AppearanceChoice.defaultsKey)
        #expect(AppearanceChoice.read(from: defaults) == .dark)
    }

    @Test func captureDefaultsToDarkAndExplicitLightRemainsLight() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("appearance-s40-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let defaultOut = dir.appendingPathComponent("default.png")
        let lightOut = dir.appendingPathComponent("light.png")

        let defaultOptions = try PreviewOptions.parse(["--fixture", "active", "--capture", defaultOut.path])
        let lightOptions = try PreviewOptions.parse(["--fixture", "active", "--capture", lightOut.path, "--appearance", "light"])
        #expect(defaultOptions.appearance == .dark)
        #expect(lightOptions.appearance == .light)

        try NativeCapture.write(defaultOptions)
        try NativeCapture.write(lightOptions)

        let defaultCorners = try cornerBrightness(Data(contentsOf: defaultOut))
        let lightCorners = try cornerBrightness(Data(contentsOf: lightOut))
        #expect(defaultCorners.allSatisfy { $0 < 0.5 })
        #expect(lightCorners.allSatisfy { $0 > 0.5 })
    }

    private func cornerBrightness(_ data: Data) throws -> [Double] {
        let bitmap = try #require(NSBitmapImageRep(data: data))
        let points = [(2, 2), (bitmap.pixelsWide - 3, 2), (2, bitmap.pixelsHigh - 3), (bitmap.pixelsWide - 3, bitmap.pixelsHigh - 3)]
        return try points.map { x, y in
            let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            return 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
        }
    }

    @Test func suiteNeverTouchesStandardDefaultsDomain() throws {
        let standardBefore = UserDefaults.standard.dictionaryRepresentation()
        let (name, defaults) = isolatedSuite()
        defer { defaults.removePersistentDomain(forName: name) }

        let store = AppearanceStore(defaults: defaults) { _ in }
        store.choice = .light
        store.choice = .system
        store.choice = .dark

        let preview = try PreviewOptions.parse(["--defaults-suite", name])
        let appDefaults = SignalboxControlApp.appDefaults(for: preview, environment: [:])
        #expect(appDefaults.volatileDomain(forName: name)["fixture"] as? String == StudioFixture.unreadable.rawValue)

        let normalLaunch = try PreviewOptions.parse([])
        #expect(SignalboxControlApp.appDefaults(for: normalLaunch, environment: [:]) === UserDefaults.standard)
        #expect(SignalboxControlApp.appDefaults(for: normalLaunch, environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"]) !== UserDefaults.standard)

        #expect(NSDictionary(dictionary: standardBefore).isEqual(to: UserDefaults.standard.dictionaryRepresentation()))
    }

    @Test func settingsAndChoicesExistInAllFiveLocales() {
        let keys = ["settings.title", "settings.appearance", "appearance.dark", "appearance.light", "appearance.system"]
        for language in ["en", "es", "de", "fr", "ja"] {
            let bundle = PreviewStrings.bundle(language)
            for key in keys {
                let value = bundle.localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && !value.isEmpty, Comment(rawValue: "\(language) \(key)"))
            }
        }
    }

    @Test func settingsViewRendersInDarkAndLight() throws {
        let (name, defaults) = isolatedSuite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AppearanceStore(defaults: defaults) { _ in }
        for scheme in [ColorScheme.dark, .light] {
            let renderer = ImageRenderer(content: AppearanceSettingsView(store: store).environment(\.colorScheme, scheme))
            renderer.scale = 1
            let image = try #require(renderer.nsImage)
            #expect(image.size.width > 0 && image.size.height > 0)
        }
    }
}
