import Foundation

// Presentation-only cases, deliberately independent of the future Core wire schema.
enum StudioFixture: String, CaseIterable {
    case active, idle, unreadable
    var statusKey: String {
        switch self { case .active: "Testing"; case .idle: "Idle"; case .unreadable: "Unknown" }
    }
    var detailKey: String {
        switch self {
        case .active: "Fixture verification job"
        case .idle: "No jobs in this fixture"
        case .unreadable: "Observation unavailable. Last state is unknown."
        }
    }
    var symbol: String {
        switch self { case .active: "testtube.2"; case .idle: "pause.circle"; case .unreadable: "questionmark.circle" }
    }
    var jobCount: Int? { switch self { case .active: 1; case .idle: 0; case .unreadable: nil } }
}

// Permanent injection boundaries. Fixture rendering never invokes effectful capabilities.
struct ObservationRoots: Equatable { let leases: URL; let queues: URL }
protocol PresentationClock { func now() -> Date }
protocol ProcessInspecting { func processStart(_ pid: Int32) throws -> Date? }
protocol PresentationTransport { func request(_ data: Data) async throws -> Data }
protocol PresentationExecutor { func execute(_ arguments: [String]) async throws -> Data }
struct FixtureClock: PresentationClock { func now() -> Date { Date(timeIntervalSince1970: 1_800_000_000) } }
struct FixtureDependencies {
    let clock: any PresentationClock
    let roots: ObservationRoots
    let process: any ProcessInspecting
    let transport: any PresentationTransport
    let executor: any PresentationExecutor
}
struct FixturePresentation: Equatable {
    let fixture: StudioFixture
    let observedAt: Date
    init(_ fixture: StudioFixture, clock: any PresentationClock = FixtureClock()) {
        self.fixture = fixture
        observedAt = clock.now()
    }
    init(_ fixture: StudioFixture, dependencies: FixtureDependencies) {
        self.init(fixture, clock: dependencies.clock)
    }
}

enum PreviewError: Error { case invalidArguments, invalidDefaultsSuite, renderingFailed }
struct PreviewOptions: Equatable {
    let fixture: StudioFixture
    let capture: URL?
    let defaultsSuite: String
    static func parse(_ arguments: [String]) throws -> Self {
        var fixture = StudioFixture.unreadable
        var capture: URL?
        var suite = "com.signalbox.control.preview"
        var index = 0
        while index < arguments.count {
            let key = arguments[index]
            guard index + 1 < arguments.count else { throw PreviewError.invalidArguments }
            let value = arguments[index + 1]
            switch key {
            case "--fixture":
                guard let parsed = StudioFixture(rawValue: value) else { throw PreviewError.invalidArguments }
                fixture = parsed
            case "--capture":
                guard value == "-" || value.hasPrefix("/") else { throw PreviewError.invalidArguments }
                capture = URL(fileURLWithPath: value == "-" ? "/dev/stdout" : value)
            case "--defaults-suite":
                guard value.hasPrefix("com.signalbox.control.preview."), value.count > 30 else {
                    throw PreviewError.invalidDefaultsSuite
                }
                suite = value
            default: throw PreviewError.invalidArguments
            }
            index += 2
        }
        return Self(fixture: fixture, capture: capture, defaultsSuite: suite)
    }
    // Volatile settings cannot read or alter standard defaults or another session's preferences.
    func isolatedDefaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: defaultsSuite)!
        defaults.setVolatileDomain(["fixture": fixture.rawValue], forName: defaultsSuite)
        return defaults
    }
}

enum PreviewStrings {
    static func bundle(_ language: String) -> Bundle {
        Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }
    static func text(_ key: String, language: String = "en") -> String {
        bundle(language).localizedString(forKey: key, value: key, table: nil)
    }
    static func jobs(_ count: Int, language: String = "en") -> String {
        String(format: text("jobs.count", language: language), locale: Locale(identifier: language), arguments: [count])
    }
}
