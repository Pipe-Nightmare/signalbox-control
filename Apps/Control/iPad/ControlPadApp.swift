import SwiftUI

// The iPad's app (S-89): the Studio's dashboard, read through the shared monitor client. It has no local service, no
// observation and no Worker link; the only thing it reads is the Studio the viewer trusted, at the endpoint it chose.
//
// Launch arguments, each its own route:
// - none: setup restored from the app's own store and Keychain, then the selected Studio read;
// - `--monitor-fixture current|lastKnown|refused`: the dashboard over an in-process fixture Studio (PadDashboard.swift);
// - `--enrollment <file> [--endpoint <host:port>] [--confirm]`: setup offering that enrollment, as the Mac viewer's launch
//   does (S-84). A relative file is in the app's Documents folder. Only `--confirm` trusts it.

@main struct ControlPadApp: App {
    @StateObject private var session: PadMonitorSession
    @Environment(\.scenePhase) private var phase

    init() {
        let launch: PadLaunch
        do { launch = try PadLaunch.parse(ProcessInfo.processInfo.arguments) } catch {
            fputs("Usage: --monitor-fixture current|lastKnown|refused, or --enrollment <file> [--endpoint <host:port>] [--confirm]\n", stderr)
            exit(2)
        }
        _session = StateObject(wrappedValue: launch.session())
    }

    var body: some Scene {
        WindowGroup {
            PadRootView(session: session)
                .onChange(of: phase) { _, new in session.scene(new) }
        }
    }
}

/// What a launch asked for.
struct PadLaunch: Equatable {
    var fixture: PadFixture?
    var enrollment: URL?
    var endpoint: String?
    var confirm = false

    static func parse(_ arguments: [String], documents: URL = PadStore.documents) throws -> PadLaunch {
        if let fixture = try PadFixture.parse(arguments) {
            guard arguments.firstIndex(of: "--monitor-fixture") == arguments.count - 2,
                  !arguments.contains("--enrollment") else { throw PreviewError.invalidArguments }
            return PadLaunch(fixture: fixture)
        }
        var launch = PadLaunch()
        var index = arguments.firstIndex(of: "--enrollment") ?? arguments.count
        guard index < arguments.count else {
            // Nothing this app knows: the test runner's and the system's own arguments start with neither option.
            guard !arguments.contains("--endpoint"), !arguments.contains("--confirm") else { throw PreviewError.invalidArguments }
            return launch
        }
        while index < arguments.count {
            switch arguments[index] {
            case "--confirm":
                guard !launch.confirm else { throw PreviewError.invalidArguments }
                launch.confirm = true; index += 1
            case "--enrollment", "--endpoint":
                guard index + 1 < arguments.count else { throw PreviewError.invalidArguments }
                let value = arguments[index + 1]
                if arguments[index] == "--enrollment" {
                    guard launch.enrollment == nil, !value.isEmpty else { throw PreviewError.invalidArguments }
                    launch.enrollment = value.hasPrefix("/") ? URL(fileURLWithPath: value) : documents.appendingPathComponent(value)
                } else {
                    guard launch.endpoint == nil else { throw PreviewError.invalidArguments }
                    launch.endpoint = value
                }
                index += 2
            default: throw PreviewError.invalidArguments
            }
        }
        return launch
    }

    /// The session this launch reads with.
    @MainActor func session(store: any MonitorConfigurationStoring = FileMonitorConfigurationStore(url: PadStore.studios),
                            keychain: any MonitorCredentialKeychain = SystemMonitorKeychain()) -> PadMonitorSession {
        if let fixture {
            let model = MonitorModel(client: MonitorClient(trust: PadFixture.trust, transport: PadFixtureTransport(fixture)))
            let session = PadMonitorSession(fixture: model)
            model.resume()
            return session
        }
        let setup = MonitorSetupModel(store: store, keychain: keychain)
        setup.restore()
        if let enrollment {
            setup.offer(file: enrollment, endpoint: endpoint)
            if confirm { setup.confirm() }
        }
        let session = PadMonitorSession(setup: setup)
        session.rebuild()
        return session
    }
}

/// Where the iPad keeps its configured Studios: public values in a file in its own container. Credentials are in its
/// Keychain, never here.
enum PadStore {
    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var studios: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Monitor", isDirectory: true).appendingPathComponent("studios.json")
    }
}
