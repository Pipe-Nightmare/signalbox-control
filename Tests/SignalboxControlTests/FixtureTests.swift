import AppKit
import Foundation
import Testing
@testable import SignalboxControl

private final class ForbiddenEffects: ProcessInspecting, PresentationTransport, PresentationExecutor {
    var calls = 0
    func processStart(_ pid: Int32) throws -> Date? { calls += 1; return nil }
    func request(_ data: Data) async throws -> Data { calls += 1; return Data() }
    func execute(_ arguments: [String]) async throws -> Data { calls += 1; return Data() }
}
private struct FixedClock: PresentationClock { func now() -> Date { Date(timeIntervalSince1970: 42) } }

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
}
