import AppKit
import SwiftUI

@MainActor final class ControlAppDelegate: NSObject, NSApplicationDelegate {
    static var pendingAppearance: NSAppearance?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp?.appearance = Self.pendingAppearance
    }
}

@main struct SignalboxControlApp: App {
    @NSApplicationDelegateAdaptor(ControlAppDelegate.self) private var delegate
    @StateObject private var appearanceStore: AppearanceStore
    private let options: PreviewOptions
    private let model: ServiceModel?
    private let pairing: PairingContent?
    private let workers: WorkerContent?
    private let transfer: TransferContent?
    private let partition: PartitionContent?
    private let gate: GateContent?
    private let freshness: FreshnessReplay.Result?
    /// The remote mode's one refresh session (S-83). Nil on every local route: the two never run together.
    private let monitor: MonitorModel?
    /// A viewer with its own trust storage (S-84): its setup and its session. Nil on every other route.
    private let viewer: MonitorViewerSession?
    /// Whether the menu-bar meter is in the menu bar (S-54): only for a live source in a run that is not a capture or a test.
    private let showsMeter: Bool
    /// The one source the meter reads (S-86): the local service, or the selected Studio's session the remote window reads.
    private let meter: MenuBarFeed
    /// The notices (S-73), from the same model. Only a live run that is not a capture or a test has a notification centre.
    @StateObject private var attention: AttentionModel
    /// The window's scene identity, which the meter's Open Signalbox Control asks for.
    static let windowID = "studio"
    init() {
        // The app-hosted test runner owns launch arguments during testing.
        let args = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            ? Array(CommandLine.arguments.dropFirst()) : []
        // The owner's pilot preparation (S-109) runs on its own and exits; no window, service or link starts.
        if args.first == "--pilot" { PilotPreparationCommand.main(Array(args.dropFirst())) }
        let launch: ControlLaunch
        do { launch = try ControlLaunch.parse(args) }
        catch {
            fputs("Invalid preview arguments\n", stderr)
            if case PreviewError.invalidPairingCommand = error { fputs(PreviewStrings.text("pairing.command.help") + "\n", stderr) }
            if case PreviewError.invalidAppearance = error { fputs(CaptureAppearance.usage + "\n", stderr) }
            if case PreviewError.invalidCaptureSize = error { fputs(CaptureSize.usage + "\n", stderr) }
            if case PreviewError.invalidSelection = error { fputs(SlotSelection.usage + "\n", stderr) }
            if case PreviewError.retiredOption(let usage) = error { fputs(usage + "\n", stderr) }
            exit(2)
        }
        switch launch {
        case .serve(let serve): MonitorServe.run(serve)
        case .viewers(let command): MonitorViewersCommand.main(command)
        case .remote(let remote):
            // The remote mode reads the Studio and nothing else: no local option is parsed, so no local route is built.
            options = PreviewOptions.local
            monitor = Self.remote(remote)
            viewer = nil
        case .viewer(let launch):
            options = PreviewOptions.local
            monitor = nil
            viewer = MonitorViewerSession.launch(launch)
        case .local(let parsed):
            options = parsed
            monitor = nil
            viewer = nil
        }
        _ = options.isolatedDefaults()
        let store = AppearanceStore(defaults: Self.appDefaults(for: options))
        _appearanceStore = StateObject(wrappedValue: store)
        let attention = AttentionModel(defaults: Self.appDefaults(for: options), center: Self.notifies(options) ? SystemAttentionCenter() : nil)
        _attention = StateObject(wrappedValue: attention)
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, options.capture == nil {
            ControlAppDelegate.pendingAppearance = store.choice.nsAppearance
        }
        if options.pairingHelp { print(PreviewStrings.text("pairing.command.help")); exit(0) }
        if let action = options.pairing, let store = options.pairingStore { Self.pairing(action, store: store, options: options) }
        if let action = options.linkIdentity { Self.linkIdentity(action, options: options) }
        if options.linkReplay { Self.linkReplay(options) }
        if let file = options.linkState, !options.linkLive { Self.linkState(file, options: options) }
        if let replay = options.historyReplay, let file = options.historyFile { Self.historyReplay(replay, file: file, options: options) }
        pairing = Self.replay(options)
        workers = Self.readiness(options)
        transfer = Self.productTransfer(options)
        partition = Self.partitions(options) ?? Self.recovery(options)
        gate = Self.gateEvidence(options)
        freshness = Self.freshness(options)
        // The window never builds an observer: live data comes only from the service connection.
        model = Self.connection(for: options).map(ServiceModel.init)
        showsMeter = Self.showsMeter(launch)
        meter = MenuBarFeed()
        if options.capture != nil, let pairing {
            do { try NativeCapture.write(options, pairing: pairing); exit(0) }
            catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        }
        if options.capture != nil, let workers {
            do { try NativeCapture.write(options, workers: workers); exit(0) }
            catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        }
        if options.capture != nil, let transfer {
            do { try NativeCapture.write(options, transfer: transfer); exit(0) }
            catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        }
        if options.capture != nil, let partition {
            do { try NativeCapture.write(options, partition: partition); exit(0) }
            catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        }
        if options.capture != nil, let gate {
            do { try NativeCapture.write(options, gate: gate); exit(0) }
            catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        }
        if options.capture != nil, let freshness {
            do { try NativeCapture.write(options, freshness: freshness); exit(0) }
            catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        }
        if options.capture != nil {
            do {
                // One blocking read before the single render; the window path refreshes continuously.
                let live = model.map { ServiceCapture.fetchOnce($0.connection) }
                try NativeCapture.write(options, service: live)
                exit(0)
            }
            catch PreviewError.invalidSelection { fputs("Invalid preview arguments\n" + SlotSelection.usage + "\n", stderr); exit(2) }
            catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        }
        // The one refresh loop is the app's (S-54): the window and the menu-bar meter both read it, and no window stops it.
        // The notices read it too (S-73); asking at launch only whether permission is already given, never for it.
        if let model {
            attention.follow(model)
            Task { await attention.start() }
        }
        // The meter follows the source this launch selected and starts its loop (S-86): the remote session is the app's too,
        // so the remote window and the meter read one session, and closing the window stops neither.
        if let viewer { meter.select(.viewer(viewer)) }
        else if let monitor { meter.select(.remote(monitor)) }
        else if let model { meter.select(.local(model)) }
    }
    /// `--monitor-remote`: the remote mode's session over the loopback port (S-83). With `--capture` it reads once, writes the
    /// remote window's picture, prints what it drew and exits.
    private static func remote(_ remote: MonitorRemote) -> MonitorModel? {
        let trust: MonitorTestTrust
        do { trust = try MonitorTestTrust.read(remote.trust) }
        catch { fputs("Monitor trust file could not be read\n", stderr); exit(2) }
        let client = MonitorClient(trust: trust, transport: LoopbackMonitorTransport(port: remote.port))
        if let count = remote.frames {
            // S-85: the frames of one recovering session, each after the launcher's next line.
            do { exit(try MonitorCapture.frames(client, count: count, appearance: remote.appearance) == count ? 0 : 1) }
            catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        }
        guard let destination = remote.capture else { return MonitorModel(client: client) }
        let connection = MonitorCapture.readOnce(client)
        if remote.meter {
            // S-86: the meter from the same one read, and what it says in words.
            do {
                try MonitorCapture.write(try MenuBarMeter.capture(MenuBarMeter.segments(connection, studio: trust.studio)), to: destination)
                let drawn = try MenuBarMeter.summary(.remote(connection, studio: trust.studio))
                try (destination.path == "/dev/stdout" ? FileHandle.standardError : .standardOutput).write(contentsOf: drawn + Data("\n".utf8))
            } catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
            exit(0)
        }
        let content = MonitorContent(connection, studio: trust.studio)
        do {
            try MonitorCapture.write(try MonitorCapture.png(content, appearance: remote.appearance, selectedJob: remote.job), to: destination)
            // What was drawn, in words, for comparison with the service's input. A capture on standard output owns it.
            let drawn = try MonitorCapture.summary(content, selectedJob: remote.job)
            try (destination.path == "/dev/stdout" ? FileHandle.standardError : .standardOutput).write(contentsOf: drawn + Data("\n".utf8))
        } catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        exit(0)
    }
    /// Whether this run may post notifications (S-73): the same runs that install the menu-bar item. A capture, a launcher
    /// command and the app-hosted test run never make a notification centre, so none of them can ask or post.
    static func notifies(_ options: PreviewOptions, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        showsMeter(options, environment: environment)
    }
    /// Whether the menu-bar item is installed. A capture never installs one (ISSUES.md B-05: no launcher surfaces
    /// interface unasked on the Studio), the app-hosted test run never does, and a source with no service has nothing to show.
    static func showsMeter(_ options: PreviewOptions, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["XCTestConfigurationFilePath"] == nil && options.capture == nil && (options.linkLive || options.observe != nil || options.service)
    }
    /// The same for any launch (S-86): a remote or viewer run that opens its window has the item too, reading the selected
    /// Studio; their captures never do, and neither do the service and the owner's commands, which open no window.
    static func showsMeter(_ launch: ControlLaunch, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        let app = environment["XCTestConfigurationFilePath"] == nil
        switch launch {
        case .local(let options): return showsMeter(options, environment: environment)
        case .remote(let remote): return app && remote.capture == nil && remote.frames == nil
        case .viewer(let viewer): return app && viewer.capture == nil
        case .serve, .viewers: return false
        }
    }
    /// `--link-identity create|status` creates or reports this Mac's own identity, prints it and exits; with
    /// `--capture` it also renders the pairing panel that shows it. Nobody is there to answer a Keychain
    /// window, so one is refused rather than shown, and a refusal is a failed request.
    private static func linkIdentity(_ action: LinkIdentityAction, options: PreviewOptions) -> Never {
        SystemLinkKeychain.refusePrompts()
        let result = LinkIdentityCommand.run(action, manager: .system())
        do {
            // A capture sent to standard output owns it; the printed report then goes to standard error.
            let report = try result.content.json() + Data("\n".utf8)
            try (options.capture?.path == "/dev/stdout" ? FileHandle.standardError : .standardOutput).write(contentsOf: report)
            try NativeCapture.write(options, pairing: PairingContent(identity: result.content))
        } catch { fputs("Link identity report failed: \(error)\n", stderr); exit(1) }
        if let key = result.content.errorKey { fputs(PreviewStrings.text(key) + "\n", stderr) }
        exit(result.succeeded ? 0 : 1)
    }
    /// `--link-replay loopback` starts the real listener on this Mac's loopback address with its own identity,
    /// dials it as a stand-in Worker, prints the code the stand-in derived and exits; with `--capture` it also
    /// renders the pairing panel holding the pending row. The identity's key is used in place, so a Keychain
    /// window is refused rather than shown, and a refusal is a failed request.
    /// `--link-replay loopback-reports` goes on, in memory: the stand-in is approved with its own code, opens both
    /// lanes and reports twice; the stand-in's account is printed and `--capture` renders the Worker card.
    private static func linkReplay(_ options: PreviewOptions) -> Never {
        SystemLinkKeychain.refusePrompts()
        if options.linkReports { linkReports(options) }
        let done = DispatchSemaphore(value: 0)
        let box = ReplayBox()
        Task.detached {
            // With `--pairing-store` the request is recorded in that file, where `--pairing approve` finds it.
            let store: any PairingStore = options.pairingStore.map { FilePairingStore(url: $0) } ?? MemoryPairingStore()
            box.result = await LinkReplayCommand.run(manager: .system(), credentials: SystemLinkKeychain(), store: store)
            done.signal()
        }
        done.wait()
        guard let result = box.result else { exit(1) }
        do {
            // A capture sent to standard output owns it; the printed report then goes to standard error.
            try (options.capture?.path == "/dev/stdout" ? FileHandle.standardError : .standardOutput).write(contentsOf: result.report + Data("\n".utf8))
            try NativeCapture.write(options, pairing: result.content)
        } catch { fputs("Link replay report failed: \(error)\n", stderr); exit(1) }
        if let key = result.errorKey { fputs(PreviewStrings.text(key) + "\n", stderr) }
        exit(result.succeeded ? 0 : 1)
    }
    private final class ReplayBox: @unchecked Sendable { var result: LinkReplayCommand.Result? }
    private static func linkReports(_ options: PreviewOptions) -> Never {
        let done = DispatchSemaphore(value: 0)
        let box = ReportsBox()
        Task.detached {
            box.result = await LinkReplayCommand.runReports(manager: .system(), credentials: SystemLinkKeychain())
            done.signal()
        }
        done.wait()
        guard let result = box.result else { exit(1) }
        do {
            // A capture sent to standard output owns it; the printed report then goes to standard error.
            try (options.capture?.path == "/dev/stdout" ? FileHandle.standardError : .standardOutput).write(contentsOf: result.report + Data("\n".utf8))
            if let content = result.content { try NativeCapture.write(options, workers: content) }
        } catch { fputs("Link replay report failed: \(error)\n", stderr); exit(1) }
        if let key = result.errorKey { fputs(PreviewStrings.text(key) + "\n", stderr) }
        exit(result.succeeded ? 0 : 1)
    }
    private final class ReportsBox: @unchecked Sendable { var result: LinkReplayCommand.ReportsResult? }
    /// `--link-state <file> --capture <out>` without `--link live`: reads the state file a running link
    /// writes and renders it beside this process's own one read of the Studio source, saying how old
    /// the file is. An old file is rendered as stale, never as live. It opens no port and no window.
    private static func linkState(_ file: URL, options: PreviewOptions) -> Never {
        let export: LinkExport
        do { export = try LinkStateFile(url: file).read() }
        catch { fputs(PreviewStrings.text("link.export.unreadable") + "\n", stderr); exit(1) }
        let studio = ServiceCapture.fetchOnce(ServiceConnection(endpoint: (options.observe ?? ObserveOptions()).isolatedService()))
        do { try NativeCapture.write(options, link: export.presented(at: Date()), studio: studio); exit(0) }
        catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
    }
    /// `--history-replay <file> --history-file <abs> --capture-format history-json --capture <out>`: the replay's
    /// service starts from the day that file keeps and leaves its own day in it (S-74), then the export is written.
    /// Without `--history-file` the replay is written by `NativeCapture` as it was before.
    private static func historyReplay(_ replay: URL, file: URL, options: PreviewOptions) -> Never {
        guard let destination = options.capture else { exit(2) }
        do {
            let data = try HoldHistoryReplay.run(replay, store: FileHoldHistoryStore(file: file)).json()
            // As `NativeCapture` writes one: standard output, the launcher's inherited descriptor, or a file replaced whole.
            if destination.path == "/dev/stdout" { try FileHandle.standardOutput.write(contentsOf: data) }
            else if destination.path == "/dev/fd/3" { try FileHandle(fileDescriptor: 3).write(contentsOf: data) }
            else { try data.write(to: destination, options: .atomic) }
            exit(0)
        } catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
    }
    /// `--link live` runs the Worker link in this app's own service host until the app quits: the
    /// real listener with this Mac's identity, on `--link-port` (4433 when not given), where another
    /// Mac on the same network can dial it; the records file at `--pairing-store`, or
    /// `LiveLink.records`; the slot history kept in `--history-file`, or `LiveLink.history` (S-74);
    /// and the link state written to `--link-state` at every reading. The
    /// identity's key is used in place, so a Keychain window is refused rather than shown: a withheld
    /// key is a setup state on the card, never a prompt. `--link-standin loopback` adds this Mac's own
    /// stand-in Worker, which prints what a Worker's screen would show and then waits to be approved.
    /// An owner-only pilot request beside the S-98 authority records is carried to the paired Worker (S-108).
    private static func liveLink(_ options: PreviewOptions) -> ServiceConnection {
        SystemLinkKeychain.refusePrompts()
        let records = options.pairingStore ?? LiveLink.records
        try? FileManager.default.createDirectory(at: records.deletingLastPathComponent(), withIntermediateDirectories: true)
        let live = LiveLink(manager: .system(), credentials: SystemLinkKeychain(), store: FilePairingStore(url: records),
                            port: options.linkPort ?? LiveLink.defaultPort)
        // The slot history is kept beside the identity record, or in `--history-file` (S-74).
        let host = (options.observe ?? ObserveOptions()).isolatedService(link: live, linkFile: options.linkState.map { LinkStateFile(url: $0) },
                                                                         history: FileHoldHistoryStore(file: options.historyFile ?? LiveLink.history))
        let standIn = options.linkStandIn
        Task.detached {
            // The port is opened, or refused, before the first reading is written, so the file never says "starting" for long.
            let started = await live.start()
            await host.start()
            // The owner's pilot request, if there is one, is carried by this service (S-108). Nothing else submits work.
            Task.detached { await PilotRunner(host: host, live: live).watch() }
            // The owner's readiness request for one exported product, before any grant (S-114). It sends no product.
            Task.detached { await ReadinessRunner(live: live).watch() }
            guard standIn, let started else { return }
            await LiveStandIn.run(port: started.port, credential: started.credential, pin: started.fingerprint) { line in
                FileHandle.standardOutput.write(line + Data("\n".utf8))
            }
        }
        return ServiceConnection(endpoint: host)
    }
    /// `--pairing approve <worker name> --code <code>` or `--pairing revoke <worker name>`, with `--pairing-store`:
    /// changes that one Worker in the store file, prints what happened as JSON and exits 0 when it was done and
    /// 1 when it was refused; with `--capture` it also renders the pairing panel as the store then reads. The
    /// code is the one a person read from the Worker's screen. Nothing printed here says what the right code was.
    private static func pairing(_ action: PairingAction, store: URL, options: PreviewOptions) -> Never {
        let result = PairingCommand.run(action, store: FilePairingStore(url: store))
        do {
            // A capture sent to standard output owns it; the printed report then goes to standard error.
            try (options.capture?.path == "/dev/stdout" ? FileHandle.standardError : .standardOutput).write(contentsOf: result.report.printed() + Data("\n".utf8))
            try NativeCapture.write(options, pairing: result.content)
        } catch { fputs("Pairing command report failed: \(error)\n", stderr); exit(1) }
        exit(result.report.succeeded ? 0 : 1)
    }
    /// `--pairing-replay <scenario>` runs fake Worker peers through an in-process endpoint.
    private static func replay(_ options: PreviewOptions) -> PairingContent? {
        guard let url = options.pairingReplay else { return nil }
        do { return try PairingReplay.run(PairingReplay.load(url)) }
        catch { fputs("Pairing replay failed: \(error)\n", stderr); exit(1) }
    }
    /// `--readiness-replay <scenario>` runs fake Worker readiness reports through the in-process registry.
    private static func readiness(_ options: PreviewOptions) -> WorkerContent? {
        guard let url = options.readinessReplay else { return nil }
        do { return try ReadinessReplay.run(ReadinessReplay.load(url)) }
        catch { fputs("Readiness replay failed: \(error)\n", stderr); exit(1) }
    }
    /// `--transfer-fixture <scenario> --transfer-scratch <dir>` sends a synthetic package through the real sender.
    private static func productTransfer(_ options: PreviewOptions) -> TransferContent? {
        guard let name = options.transferFixture, let scratch = options.transferScratch else { return nil }
        do { return try TransferReplay.run(name, scratch: scratch) }
        catch { fputs("Transfer fixture failed: \(error)\n", stderr); exit(1) }
    }
    /// `--partition-fixture <scenario>` runs the real dispatcher over a synthetic plan and fake Worker.
    private static func partitions(_ options: PreviewOptions) -> PartitionContent? {
        guard let name = options.partitionFixture else { return nil }
        do { return try PartitionReplay.run(name) }
        catch { fputs("Partition fixture failed: \(error)\n", stderr); exit(1) }
    }
    /// `--recovery-fixture <scenario>` restarts a synthetic run's controller through the real journal and recovery.
    private static func recovery(_ options: PreviewOptions) -> PartitionContent? {
        guard let name = options.recoveryFixture else { return nil }
        do { return try RecoveryReplay.run(name) }
        catch { fputs("Recovery fixture failed: \(error)\n", stderr); exit(1) }
    }
    /// `--gate-fixture <scenario> --gate-evidence <dir>` replays one gate through the real collector and the
    /// Studio verifier's own read-only completeness adapter, over the raw evidence in that directory.
    private static func gateEvidence(_ options: PreviewOptions) -> GateContent? {
        guard let name = options.gateFixture, let evidence = options.gateEvidence else { return nil }
        do { return try GateReplay.run(name, evidence: evidence, aggregator: ProcessAggregator(script: ObservationConfig.defaultAdapter)) }
        catch { fputs("Gate fixture failed: \(error)\n", stderr); exit(1) }
    }
    /// `--freshness-replay <journal file>` reads a recorded journal through the real tail reader and reconciler,
    /// at the clock the file names. Nothing is run, observed or contacted.
    private static func freshness(_ options: PreviewOptions) -> FreshnessReplay.Result? {
        guard let url = options.freshnessReplay else { return nil }
        do { return try FreshnessReplay.run(url) }
        catch { fputs("Freshness replay failed: \(error)\n", stderr); exit(1) }
    }
    /// `--service live` is the production route (registered service over XPC). `--observe*` builds an
    /// isolated in-process service for fixtures and captures; the window still only talks to it
    /// through the same connection.
    private static func connection(for options: PreviewOptions) -> ServiceConnection? {
        if options.linkLive { return liveLink(options) }
        if let observe = options.observe {
            return ServiceConnection(endpoint: observe.isolatedService(history: options.historyFile.map { FileHoldHistoryStore(file: $0) }))
        }
        guard options.service else { return nil }
        let requirement = PeerRequirement.string(identifier: ServiceMain.machServiceName, team: nil)
        return ServiceConnection(endpoint: XPCEndpoint(serviceRequirement: requirement),
                                 registration: SMAppServiceRegistration())
    }
    static func appDefaults(for options: PreviewOptions,
                            environment: [String: String] = ProcessInfo.processInfo.environment) -> UserDefaults {
        if environment["XCTestConfigurationFilePath"] != nil || options.capture != nil || options.defaultsSuiteExplicit {
            return options.isolatedDefaults()
        }
        return .standard
    }

    var body: some Scene {
        WindowGroup("Signalbox Control", id: Self.windowID) {
            // The window resizes with its content (S-68): the card is laid out for the window's own size, from the stated
            // minimum up, with no maximum, and what does not fit its height scrolls. A service window can be made compact (S-69).
            CompactWindow { size, compact in
                Group {
                    if let viewer { MonitorViewerWindow(session: viewer) }
                    else if let monitor { MacMonitorWindow(model: monitor) }
                    else if let pairing { StudioCard(content: CardContent.pairing(pairing), layout: CardLayout(size: size)) }
                    else if let workers { StudioCard(content: CardContent.workers(workers), layout: CardLayout(size: size)) }
                    else if let transfer { StudioCard(content: CardContent.transfer(transfer), layout: CardLayout(size: size)) }
                    else if let partition { StudioCard(content: CardContent.partition(partition), layout: CardLayout(size: size)) }
                    else if let gate { StudioCard(content: CardContent.gate(gate), layout: CardLayout(size: size)) }
                    else if let freshness {
                        let content = CardContent.freshnessReplay(freshness).showing(options.destination?.windowed)
                        StudioCard(content: content, layout: WindowLayout.card(size)).headerToolbar(CardHeader(content)).infoToolbar(InfoNotes(content))
                    }
                    else if let model { ServiceStudioView(model: model, requested: options.destination, attention: attention, size: size, compact: compact, compacted: compact.on) }
                    else { StudioCard(content: FixturePresentation(options.fixture).content, layout: CardLayout(size: size)) }
                }
            }
            .onAppear {
                if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                    appearanceStore.apply()
                }
            }
        }
        .defaultSize(width: WindowLayout.first.size.width, height: WindowLayout.first.size.height)
        .windowResizability(.contentMinSize)
        // Command-1 to Command-3 in the View menu (S-71).
        .commands { ViewShortcutCommands(); CompactCommands() }
        Settings {
            VStack(alignment: .leading, spacing: 0) {
                AppearanceSettingsView(store: appearanceStore)
                // The notices' toggle (S-73), for a live source; it is the only thing that asks for permission.
                if model != nil {
                    AttentionSettingsView(model: attention).padding([.horizontal, .bottom], 20).frame(width: 360, alignment: .leading)
                }
            }
            .background(Palette.surface.color).foregroundStyle(Palette.text.color).typeStyle(.body)
        }
        // The numbered build slots with the window shut (S-54), from the same source as the window: the local service, or the
        // selected Studio's one session in the remote mode (S-86).
        MenuBarExtra(isInserted: .constant(showsMeter)) {
            MenuBarMenu(feed: meter)
        } label: {
            MenuBarLabel(feed: meter, attention: attention)
        }
    }
}
struct ServiceStudioView: View {
    @ObservedObject var model: ServiceModel
    /// The destination the launch asked for, if it asked.
    var requested: Destination? = nil
    /// The notices (S-73): while they are not delivered, the window's toolbar carries their mark.
    var attention: AttentionModel? = nil
    /// The window's size, which the card is laid out for (S-68).
    var size: CGSize = WindowLayout.first.size
    /// The window's compact mode (S-69). Nil where nothing can make the view compact, as in a render.
    var compact: CompactMode? = nil
    /// Whether the window is compact now: the meter instead of the card.
    var compacted = false
    @State private var picked: Destination?
    /// The change of view in progress (S-61): the view it left and how far through it is. A wide card ignores it.
    @State private var fade: ViewFade?
    /// The selected place (S-66): kept by its key through every new reading, and cleared when its place is gone or the
    /// sidebar is closed.
    @State private var selection: SlotSelection?
    /// The region of a wide card that has keyboard focus, which a view shortcut moves (S-71).
    @FocusState private var region: ViewShortcut.Region?
    /// The card this window shows: what was picked, else what the launch asked for, else its opening view, the board (S-115).
    static func shown(_ content: CardContent, requested: Destination?, picked: Destination?) -> CardContent {
        content.showing(picked ?? Destination.initial(content, requested: requested))
    }
    /// What the toolbar says: the header of the card shown, as a render's slim line would say it (S-41).
    static func header(_ content: CardContent, requested: Destination?, picked: Destination?) -> CardHeader {
        CardHeader(shown(content, requested: requested, picked: picked))
    }
    var body: some View {
        let content = model.content
        Group {
            // Compact (S-69): the headline and the tile rows alone, scrolling what does not fit.
            if compacted { CompactMeter(content: content, scrolling: true, size: size) }
            else { StudioCard(content: Self.shown(content, requested: requested, picked: picked), layout: WindowLayout.card(size)) }
        }
            // What changed since the reading before (S-29). The point stays at rest until a view animates it.
            .environment(\.poolChanges, model.changes)
            // A change of view crossfades where the card is compact (S-61); the card reads the model's content for both views.
            .environment(\.viewFade, fade)
            // A click on a tile selects its place and opens its job in the sidebar; closing the sidebar clears it (S-66).
            .environment(\.slotSelection, selection)
            .environment(\.selectSlot, { key in selection = SlotSelection.select(key, in: model.content.resources) })
            .environment(\.dismissSlotSelection, { selection = nil })
            // A link update moves nothing the person chose: the place stays selected while it is read, and the view picked stays.
            .onChange(of: model.content) { _, new in selection = selection?.following(new.resources) }
            // Machines on the board opens the link's setup and its Back returns to the same board (S-115). Neither touches the
            // service: the model, its one loop and the link carry on as they were.
            .environment(\.pickView, { destination in
                pick(destination, leaving: Self.shown(model.content, requested: requested, picked: picked).destination)
            })
            // Command-1 to Command-3 (S-71): a wide card's regions take focus, and the View menu acts on this window.
            .environment(\.focusRegion, $region)
            .focusedSceneValue(\.viewShortcut, choose)
            // The mark, name, connection label, view title and ages, from the card's own header (S-41).
            .headerToolbar(Self.header(content, requested: requested, picked: picked))
            // Every standing note behind one control; the card draws in line only those something shown calls for (S-42).
            .infoToolbar(InfoNotes(Self.shown(content, requested: requested, picked: picked)))
            // While notices are not delivered, what needs action marks the window too (S-73).
            .toolbar { if let attention { ToolbarItem(placement: .status) { AttentionMark(model: attention) } } }
            // Compact, in the toolbar and the View menu (S-69). Choosing it again gives back the frame, the layout and the level.
            .toolbar {
                if let compact {
                    ToolbarItem(placement: .primaryAction) {
                        Button { compact.toggle() } label: {
                            Label(PreviewStrings.text(CompactCommand.buttonKey), systemImage: CompactCommand.symbol)
                        }
                        .help(PreviewStrings.text(CompactCommand.buttonKey))
                    }
                }
            }
            .focusedSceneValue(\.compactCommand, CompactCommand(on: compacted, toggle: { compact?.toggle() }))
            // No view switch (S-66): the inspector is the sidebar a selected place opens. S-71's shortcuts pick views by `pick`.
            .onAppear { Self.opened(model) }
            .onDisappear { Self.closed(model) }
    }
    /// A view shortcut (S-71). Compact, it brings up its view, crossfading as a pick does; wide, it brings up the one screen
    /// if another view is shown and moves focus to its region. Command-3 with nothing selected first selects the first
    /// numbered place.
    private func choose(_ shortcut: ViewShortcut) {
        let shown = Self.shown(model.content, requested: requested, picked: picked).destination
        selection = shortcut.selection(after: selection, in: model.content.resources)
        switch shortcut.target(in: WindowLayout.card(size)) {
        case .view(let destination):
            pick(destination, leaving: shown)
        case .focus(let focused):
            if shown != .overview { picked = .overview }
            // The region may appear only with this change (the sidebar with its selection), so focus it once it is drawn.
            DispatchQueue.main.async { region = focused }
        }
    }
    /// A pick of a view: the card shows it at once, and the view it left fades out over `ViewFade.seconds` (S-61).
    private func pick(_ destination: Destination, leaving shown: Destination) {
        picked = destination
        guard destination != shown else { return }
        fade = ViewFade(from: shown, progress: 0)
        withAnimation(.linear(duration: ViewFade.seconds)) { fade = ViewFade(from: shown, progress: 1) } completion: {
            // A later pick has its own fade; this one ends only its own.
            if fade == ViewFade(from: shown, progress: 1) { fade = nil }
        }
    }
    /// Opening a window starts the app's refresh loop only if nothing has yet (S-54); one already running is left alone.
    static func opened(_ model: ServiceModel) { model.start() }
    /// Closing a window stops nothing and detaches nothing (S-54): the menu-bar meter still reads the same model and session.
    static func closed(_ model: ServiceModel) {}
}
/// How this launch runs (S-83): the local window and its routes, the Mac's remote mode, or the isolated monitor service
/// the launcher starts. The remote mode and the service each take only their own options, so neither can be combined with
/// a local route, and a remote Studio that cannot be read never falls back to this Mac's own service.
enum ControlLaunch: Equatable {
    case local(PreviewOptions)
    case remote(MonitorRemote)
    case serve(MonitorServe.Options)
    /// The viewer with its own trust storage, and the Studio owner's viewer requests (S-84).
    case viewer(MonitorViewerLaunch)
    case viewers(MonitorViewersCommand)
    static func parse(_ arguments: [String]) throws -> ControlLaunch {
        if let serve = try MonitorServe.parse(arguments) { return .serve(serve) }
        if let command = try MonitorViewersCommand.parse(arguments) { return .viewers(command) }
        if let viewer = try MonitorViewerLaunch.parse(arguments) { return .viewer(viewer) }
        if let remote = try MonitorRemote.parse(arguments) { return .remote(remote) }
        return .local(try PreviewOptions.parse(arguments))
    }
}
extension PreviewOptions {
    /// The options of a launch that names none: no service, observation, replay or capture.
    static var local: PreviewOptions { try! PreviewOptions.parse([]) }
}
extension View {
    /// The card's header in the window's toolbar (S-41): the mark and the name leading, the connection label beside them,
    /// the view title as the window's title and each source's age. A render has no toolbar and draws `SlimLine` instead.
    func headerToolbar(_ header: CardHeader) -> some View {
        navigationTitle(PreviewStrings.text(header.titleKey))
            .toolbar {
                ToolbarItem(placement: .navigation) { CardHeader.Mark() }
                ToolbarItem(placement: .navigation) { CardHeader.Connection(header: header) }
                if !header.freshness.isEmpty {
                    ToolbarItem(placement: .status) { FreshnessStrip(ages: header.freshness) }
                }
            }
    }
    /// The info control in the window's toolbar (S-42): a popover listing every standing note, triggered or not.
    /// A render has no toolbar and draws only the notes its content calls for.
    func infoToolbar(_ notes: InfoNotes) -> some View {
        toolbar { ToolbarItem(placement: .primaryAction) { InfoControl(notes: notes) } }
    }
}
enum LiveCapture {
    /// Blocks the launching thread until one read finishes; the read itself runs off the main actor.
    @MainActor static func observeOnce(_ model: StudioModel) -> StudioState {
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached {
            box.state = await model.observeOnceOffMain()
            done.signal()
        }
        done.wait()
        return box.state
    }
    private final class Box: @unchecked Sendable { var state = StudioState.notObserved }
}
