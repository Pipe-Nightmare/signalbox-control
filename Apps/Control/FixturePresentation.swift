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
// The Mac's fixture card and launch options below; the iPad (S-89) shares only the errors, appearance and strings.
#if os(macOS)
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
    var content: CardContent {
        CardContent(headerKey: "Fixture preview", headerSymbol: "photo", statusKey: fixture.statusKey,
                    detailKey: fixture.detailKey, noteKey: "Presentation data only. No live sources connected.",
                    footerKey: "Fixture data is not gate or landing evidence.",
                    accessibilityKey: "Studio fixture overview", symbol: fixture.symbol, jobCount: fixture.jobCount)
    }
}
#endif

enum PreviewError: Error, Equatable {
    case invalidArguments, invalidDefaultsSuite, renderingFailed
    /// `--pairing` was not one whole approve or revoke command; the launcher answers with its usage.
    case invalidPairingCommand
    /// `--appearance` was not followed by one of its accepted words; the launcher answers with `CaptureAppearance.usage`.
    case invalidAppearance
    case motionReadingUnreadable
    /// `--capture-size` was not followed by a width and a height; the launcher answers with `CaptureSize.usage`.
    case invalidCaptureSize
    /// `--select` did not name a place as `pool:slot`, or named one the pools read do not hold; the launcher answers with
    /// `SlotSelection.usage` (S-66).
    case invalidSelection
    case retiredOption(usage: String)
}
/// The appearance a capture is drawn in. The words are the ones the Worker launcher takes for the same option.
enum CaptureAppearance: String, CaseIterable, Equatable {
    case light, dark
    /// What a capture is drawn in when no `--appearance` is given.
    static let unspecified = CaptureAppearance.dark
    /// The launcher's answer to any other word. It is a diagnostic for the person at the terminal, not interface wording.
    static var usage: String { "--appearance takes " + allCases.map(\.rawValue).joined(separator: " or ") }
}
#if os(macOS)
/// Where a live observation reads from. `snapshot` injects one adapter output file.
struct ObserveOptions: Equatable {
    var snapshot: URL?
    var leaseRoot: URL?
    var adapter: URL?
    var config: URL?
    var queues: URL?
    var runMetadata: URL?
    var machine: UUID?
    var boot: UUID?
    /// Where the UI gate's records are, when not its owner's default.
    var uiGateRoot: URL?
    /// The caller's configured Lockkeeper runners. Nil leaves this source unconfigured.
    var runners: [RunnerConfiguration]?
    /// Injects one pool report file in place of running the report.
    var poolsSnapshot: URL?
    var runnerReplay: [RunnerObservation] = []
    /// Where the device lease's record is, when not its owner's default.
    var deviceRoot: URL?
    /// Injects one device report file in place of running that report.
    var devicesSnapshot: URL?
    /// Injects one recorded link reading in place of running a link (S-130): its Workers and the shares their links carry.
    var linkSnapshot: URL?

    func configuration() -> ObservationConfig {
        var result = ObservationConfig(adapter: adapter ?? ObservationConfig.defaultAdapter,
                                       roots: ObservationConfig.defaultRoots)
        if let leaseRoot { result.roots = ObservationRoots(leases: leaseRoot, queues: result.roots.queues) }
        result.config = config; result.queues = queues; result.runMetadata = runMetadata; result.machine = machine; result.boot = boot
        return result
    }
    func executor() -> any PresentationExecutor {
        if let snapshot { return SnapshotFileExecutor(file: snapshot) }
        return ProcessExecutor(script: adapter ?? ObservationConfig.defaultAdapter)
    }
}
struct PreviewOptions: Equatable {
    let fixture: StudioFixture
    let capture: URL?
    let defaultsSuite: String
    var defaultsSuiteExplicit: Bool = false
    var observe: ObserveOptions? = nil
    /// Connect to the registered background service over XPC (the production route).
    var service = false
    /// Replays a scenario of fake Worker peers through the controller pairing endpoint.
    var pairingReplay: URL? = nil
    /// Replays fake Worker readiness reports through the pairing endpoint and the Worker registry.
    var readinessReplay: URL? = nil
    /// Sends a synthetic package through the real sender; `transferScratch` is the owned directory it is written under.
    var transferFixture: String? = nil
    var transferScratch: URL? = nil
    /// Runs the real dispatcher over a synthetic plan and fake Worker; nothing is written or contacted.
    var partitionFixture: String? = nil
    /// Restarts a synthetic run's controller through the real journal and recovery; nothing is written or contacted.
    var recoveryFixture: String? = nil
    /// Replays one gate through the real collector; `gateEvidence` is the owned directory holding its plan and raw evidence.
    var gateFixture: String? = nil
    var gateEvidence: URL? = nil
    /// Creates, or reports, this Mac's own link identity; it prints the result and opens no window.
    var linkIdentity: LinkIdentityAction? = nil
    /// Starts the real listener on loopback and dials it as a stand-in Worker; it prints the stand-in's
    /// code and opens no window.
    var linkReplay = false
    /// `--link-replay loopback-reports`: the replay goes on to approve its stand-in with the stand-in's own
    /// code, open both lanes and send two reports, all in memory, and shows the Worker card they back.
    var linkReports = false
    /// `png` renders the card; `inspector-json` writes the inspector view model that card shows.
    var captureFormat: CaptureFormat = .png
    /// `motion-json` writes what changed between `--motion-from` and the current reading.
    /// `history-json` writes who held each place over the last day (S-51).
    /// `menubar-png` draws the menu-bar meter on a light and a dark bar (S-54), for the service route only.
    /// `attention-json` writes the notices the reading raises against the reading before, and what is true now (S-73).
    enum CaptureFormat: String, Equatable {
        case png, inspectorJSON = "inspector-json", devicesJSON = "devices-json", motionJSON = "motion-json", historyJSON = "history-json"
        case menubarPNG = "menubar-png", attentionJSON = "attention-json"
    }
    /// `--pairing approve <worker name> --code <code>` or `--pairing revoke <worker name>`: changes one
    /// Worker in the pairing store file, prints the outcome and opens no window. The code is what a
    /// person read from the Worker's screen; it is never taken from this Mac.
    var pairing: PairingAction? = nil
    /// The pairing records file a `--pairing` command changes, or a link replay records its request in.
    var pairingStore: URL? = nil
    /// `--pairing help` prints the command's usage and does nothing else.
    var pairingHelp = false
    /// `--link live`: runs the Worker link in this app's own service host, listening where another Mac
    /// on the same network can dial it, until the app quits. Its records are `--pairing-store`, or
    /// `LiveLink.records` when none is named.
    var linkLive = false
    /// The port the live link listens on; 4433 when not given.
    var linkPort: UInt16? = nil
    /// With `--link live`, the file the link state is written to at every reading. Without it, a
    /// state file to read and render with `--capture`, beside this process's own read of the Studio.
    var linkState: URL? = nil
    /// `--link-standin loopback`: this Mac's own stand-in Worker dials the live link over loopback.
    /// It needs a records file of its own, never the real one.
    var linkStandIn = false
    /// Replays a recorded journal through the tail reader and the reconciler, at the clock the file
    /// names. It reads that one file and nothing else.
    var freshnessReplay: URL? = nil
    /// `--history-replay <absolute .jsonl>`: timed pools readings fed through `HoldHistory` on the file's own clock, for
    /// a `history-json` capture (S-51). It reads that one file and nothing else.
    var historyReplay: URL? = nil
    /// `--history-file <absolute>`: where the slot history is kept across a restart (S-74), for a history replay, an
    /// observed source or the live link, which keeps it beside its identity record when this is not given. Nothing
    /// else reads or writes one.
    var historyFile: URL? = nil
    /// `--destination overview|queues|inspector|machines`: which part of the window a live source shows first,
    /// and which a capture renders or exports. Without it a capture is the card as it was before S-04. Since S-65
    /// `overview` is the one screen, pools and merge queues together, and `queues` is a capture region only: a window
    /// asked for it opens the one screen. Since S-115 `machines` is the Worker link's setup as Machines opens it, and a
    /// `--link-state` capture takes a destination too: without one it is the board the window opens on.
    var destination: Destination? = nil
    /// `--appearance light|dark`: the appearance a `--capture` picture is drawn in. Without it a capture is
    /// `CaptureAppearance.unspecified`. It is a capture option only: it does not choose the window's appearance.
    var appearance = CaptureAppearance.unspecified
    /// `--capture-size <width>x<height>`: the size a `--capture` picture is drawn at, in points. Without it a capture
    /// is `CaptureSize.standard`, and an overview grows from it to fit its pools (`captureFits`, B-09). It is a capture
    /// option only: it does not size the window.
    var captureSize = CaptureSize.standard
    /// `--motion-from <absolute pools report>`: the reading before the one this capture reads. The two are
    /// compared, and the places that filled and drained are given to the picture and to `motion-json`.
    var motionFrom: URL? = nil
    /// `--motion-at <0…1>`: how far through the change the picture is drawn. Without it a capture is the final frame.
    var motionAt: Double? = nil
    /// `--motion-elapsed <seconds>`: how long after the reading the picture is drawn. It is also added to every source's age.
    var motionElapsed: Double? = nil
    /// `--motion-strip <n>`: the picture is n frames side by side, from the start of the change to the point
    /// named, each labelled with its point. At most `MotionStripMetrics.mostFrames`.
    var motionStrip: Int? = nil
    /// Repeatable `--runners-before <absolute file>` supplies the previous runner publications for attention-json.
    var runnersBefore: [URL] = []
    /// `--motion-from-view overview|queues|inspector`: the view a change of view left, for a capture of the `--destination` it
    /// went to, drawn as far through the crossfade as the motion's point (S-61). A compact `--capture-size` fades; a wide one
    /// replaces nothing, so nothing fades.
    var motionFromView: Destination? = nil
    /// `--select <pool:slot>`: the place a capture of the one screen draws selected, ringed, with its job in the sidebar
    /// (S-66). A place the pools read do not hold is a usage error, as is any other form.
    var select: String? = nil
    /// `--capture-layout compact`: a capture of the compact meter (S-69), at the meter's size unless `--capture-size` names
    /// another. It only renders the layout: nothing a launcher or a capture is given raises a window above others.
    var captureLayout: CaptureLayout? = nil
    /// `--devices-before <absolute devices report>`: the devices of the reading before, for `motion-json`'s `symbols` (S-62):
    /// a device not attached there and attached now fires its glyph's one-shot effect.
    var devicesBefore: URL? = nil
    /// True when a capture names no `--capture-size` and no compact layout (B-09, D-45): the overview is then drawn at the
    /// default width and at the default height or the card's own, whichever is taller, so its pools are drawn whole
    /// (`NativeCapture.fitted`). A size that is named is drawn exactly. False unless `parse` finds no size named.
    var captureFits = false
    /// The point a capture is drawn at: rest unless an option names another.
    var motionPoint: MotionPoint { MotionPoint(progress: motionAt ?? MotionPoint.rest.progress, elapsed: motionElapsed ?? MotionPoint.rest.elapsed) }
    static func parse(_ arguments: [String]) throws -> Self {
        var fixture = StudioFixture.unreadable
        var capture: URL?
        var suite = "com.signalbox.control.preview"
        var suiteExplicit = false
        var observe: ObserveOptions?
        var service = false
        var pairingReplay: URL?
        var readinessReplay: URL?
        var transferFixture: String?
        var transferScratch: URL?
        var partitionFixture: String?
        var recoveryFixture: String?
        var gateFixture: String?
        var gateEvidence: URL?
        var linkIdentity: LinkIdentityAction?
        var linkReplay = false
        var linkReports = false
        var pairingVerb: String?
        var pairingWorker = ""
        var pairingCode: String?
        var pairingStore: URL?
        var pairingHelp = false
        var linkLive = false
        var linkPort: UInt16?
        var linkState: URL?
        var linkStandIn = false
        var destination: Destination?
        var freshnessReplay: URL?
        var historyReplay: URL?
        var historyFile: URL?
        var format = CaptureFormat.png
        var appearance: CaptureAppearance?
        var captureSize: CaptureSize?
        var motionFrom: URL?
        var motionAt: Double?
        var motionElapsed: Double?
        var motionStrip: Int?
        var runnersBefore: [URL] = []
        var motionFromView: Destination?
        var select: String?
        var captureLayout: CaptureLayout?
        var devicesBefore: URL?
        var fixtureGiven = false
        var runnerSnapshots: [URL] = []
        var runnerConfig: URL?
        func absolute(_ value: String) throws -> URL {
            guard value.hasPrefix("/") else { throw PreviewError.invalidArguments }
            return URL(fileURLWithPath: value)
        }
        func uuid(_ value: String) throws -> UUID {
            guard let id = UUID(uuidString: value) else { throw PreviewError.invalidArguments }
            return id
        }
        /// A plain decimal number, zero or more: digits with at most one point, and nothing a person would not type.
        func decimal(_ value: String) throws -> Double {
            guard value.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), let number = Double(value), number.isFinite else {
                throw PreviewError.invalidArguments
            }
            return number
        }
        var index = 0
        while index < arguments.count {
            let key = arguments[index]
            switch key {
            case "--queue-owners": throw PreviewError.retiredOption(usage: "Use --runner-config <absolute file> in place of \(key).")
            case "--queues-snapshot": throw PreviewError.retiredOption(usage: "Use --runner-snapshot <absolute file> in place of \(key).")
            case "--queues-before": throw PreviewError.retiredOption(usage: "Use --runners-before <absolute file> in place of \(key).")
            default: break
            }
            guard index + 1 < arguments.count else {
                if key == "--appearance" { throw PreviewError.invalidAppearance }
                if key == "--capture-size" { throw PreviewError.invalidCaptureSize }
                if key == "--select" { throw PreviewError.invalidSelection }
                throw key == "--pairing" || key == "--code" ? PreviewError.invalidPairingCommand : PreviewError.invalidArguments
            }
            let value = arguments[index + 1]
            switch key {
            case "--fixture":
                guard let parsed = StudioFixture(rawValue: value) else { throw PreviewError.invalidArguments }
                fixture = parsed; fixtureGiven = true
            case "--capture":
                guard value == "-" || value.hasPrefix("/") else { throw PreviewError.invalidArguments }
                capture = URL(fileURLWithPath: value == "-" ? "/dev/stdout" : value)
            case "--defaults-suite":
                guard value.hasPrefix("com.signalbox.control.preview."), value.count > 30 else {
                    throw PreviewError.invalidDefaultsSuite
                }
                suite = value
                suiteExplicit = true
            case "--observe":
                guard value == "live" else { throw PreviewError.invalidArguments }
                observe = observe ?? ObserveOptions()
            case "--service":
                guard value == "live" else { throw PreviewError.invalidArguments }
                service = true
            case "--pairing-replay":
                pairingReplay = try absolute(value)
            case "--readiness-replay":
                readinessReplay = try absolute(value)
            case "--freshness-replay":
                freshnessReplay = try absolute(value)
            case "--history-replay":
                historyReplay = try absolute(value)
            case "--history-file":
                historyFile = try absolute(value)
            case "--transfer-fixture":
                guard TransferReplay.scenarios.contains(value) else { throw PreviewError.invalidArguments }
                transferFixture = value
            case "--partition-fixture":
                guard PartitionReplay.scenarios.contains(value) else { throw PreviewError.invalidArguments }
                partitionFixture = value
            case "--recovery-fixture":
                guard RecoveryReplay.scenarios.contains(value) else { throw PreviewError.invalidArguments }
                recoveryFixture = value
            case "--gate-fixture":
                guard GateReplay.scenarios.contains(value) else { throw PreviewError.invalidArguments }
                gateFixture = value
            case "--gate-evidence":
                let url = try absolute(value)
                guard url.standardizedFileURL.path == url.path, url.path != "/" else { throw PreviewError.invalidArguments }
                gateEvidence = url
            case "--link-identity":
                guard let parsed = LinkIdentityAction(rawValue: value) else { throw PreviewError.invalidArguments }
                linkIdentity = parsed
            case "--link-replay":
                // Loopback is the only place a replay may listen or dial. The longer replay says how far it goes.
                guard value == "loopback" || value == "loopback-reports" else { throw PreviewError.invalidArguments }
                linkReplay = true; linkReports = value == "loopback-reports"
            case "--link":
                // The one live link there is. A replay is `--link-replay`.
                guard value == "live" else { throw PreviewError.invalidArguments }
                linkLive = true
            case "--link-port":
                guard let parsed = UInt16(value), parsed > 0 else { throw PreviewError.invalidArguments }
                linkPort = parsed
            case "--link-state":
                let url = try absolute(value)
                guard url.standardizedFileURL.path == url.path, url.path != "/" else { throw PreviewError.invalidArguments }
                linkState = url
            case "--link-standin":
                // The stand-in dials this Mac's loopback address and nowhere else.
                guard value == "loopback" else { throw PreviewError.invalidArguments }
                linkStandIn = true
            case "--pairing":
                guard pairingVerb == nil, !pairingHelp else { throw PreviewError.invalidPairingCommand }
                if value == "help" { pairingHelp = true; break }
                // The verb is followed by the Worker's name: the eight characters its own screen shows.
                guard value == "approve" || value == "revoke", index + 2 < arguments.count else { throw PreviewError.invalidPairingCommand }
                let name = arguments[index + 2].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !name.hasPrefix("--") else { throw PreviewError.invalidPairingCommand }
                pairingVerb = value; pairingWorker = name
                index += 1
            case "--code":
                guard pairingCode == nil else { throw PreviewError.invalidPairingCommand }
                pairingCode = value
            case "--pairing-store":
                let url = try absolute(value)
                guard url.standardizedFileURL.path == url.path, url.path != "/" else { throw PreviewError.invalidArguments }
                pairingStore = url
            case "--transfer-scratch":
                let url = try absolute(value)
                guard url.standardizedFileURL.path == url.path, url.path != "/" else { throw PreviewError.invalidArguments }
                transferScratch = url
            case "--observe-snapshot":
                observe = observe ?? ObserveOptions(); observe?.snapshot = try absolute(value)
            case "--lease-root":
                observe = observe ?? ObserveOptions(); observe?.leaseRoot = try absolute(value)
            case "--adapter":
                observe = observe ?? ObserveOptions(); observe?.adapter = try absolute(value)
            case "--lease-config":
                observe = observe ?? ObserveOptions(); observe?.config = try absolute(value)
            case "--queues":
                observe = observe ?? ObserveOptions(); observe?.queues = try absolute(value)
            case "--run-metadata":
                observe = observe ?? ObserveOptions(); observe?.runMetadata = try absolute(value)
            case "--ui-gate-root":
                observe = observe ?? ObserveOptions(); observe?.uiGateRoot = try absolute(value)
            case "--runner-config":
                guard runnerConfig == nil, !value.utf8.contains(0) else { throw PreviewError.invalidArguments }
                observe = observe ?? ObserveOptions()
                runnerConfig = try absolute(value)
            case "--pools-snapshot":
                observe = observe ?? ObserveOptions(); observe?.poolsSnapshot = try absolute(value)
            case "--runner-snapshot":
                observe = observe ?? ObserveOptions()
                runnerSnapshots.append(try absolute(value))
            case "--device-root":
                observe = observe ?? ObserveOptions(); observe?.deviceRoot = try absolute(value)
            case "--devices-snapshot":
                observe = observe ?? ObserveOptions(); observe?.devicesSnapshot = try absolute(value)
            case "--link-snapshot":
                observe = observe ?? ObserveOptions(); observe?.linkSnapshot = try absolute(value)
            case "--destination":
                // Checked against what a capture may name, not what the window offers: the queues alone are a capture region (S-65).
                guard let parsed = Destination(rawValue: value), Destination.captured.contains(parsed) else { throw PreviewError.invalidArguments }
                destination = parsed
            case "--capture-format":
                guard let parsed = CaptureFormat(rawValue: value) else { throw PreviewError.invalidArguments }
                format = parsed
            case "--appearance":
                guard let parsed = CaptureAppearance(rawValue: value) else { throw PreviewError.invalidAppearance }
                appearance = parsed
            case "--capture-size":
                guard let parsed = CaptureSize(value) else { throw PreviewError.invalidCaptureSize }
                captureSize = parsed
            case "--motion-from":
                motionFrom = try absolute(value)
            case "--runners-before":
                runnersBefore.append(try absolute(value))
            case "--select":
                guard SlotSelection.parts(value) != nil else { throw PreviewError.invalidSelection }
                select = value
            case "--devices-before":
                devicesBefore = try absolute(value)
            case "--capture-layout":
                guard let parsed = CaptureLayout(rawValue: value) else { throw PreviewError.invalidArguments }
                captureLayout = parsed
            case "--motion-from-view":
                // The views a capture may name (S-65), so a change can leave the queues region as well as the one screen.
                guard let parsed = Destination(rawValue: value), Destination.captured.contains(parsed) else { throw PreviewError.invalidArguments }
                motionFromView = parsed
            case "--motion-at":
                let point = try decimal(value)
                guard point <= 1 else { throw PreviewError.invalidArguments }
                motionAt = point
            case "--motion-elapsed":
                motionElapsed = try decimal(value)
            case "--motion-strip":
                guard value.allSatisfy({ $0.isASCII && $0.isNumber }), let frames = Int(value), (1...MotionStripMetrics.mostFrames).contains(frames) else {
                    throw PreviewError.invalidArguments
                }
                motionStrip = frames
            case "--machine-id":
                observe = observe ?? ObserveOptions(); observe?.machine = try uuid(value)
            case "--boot-id":
                observe = observe ?? ObserveOptions(); observe?.boot = try uuid(value)
            default: throw PreviewError.invalidArguments
            }
            index += 2
        }
        // An appearance is how a capture is drawn: with no capture it would be read by nothing.
        if appearance != nil && capture == nil { throw PreviewError.invalidArguments }
        // A size is likewise the size of a capture: the window's is not this option's to choose.
        if captureSize != nil && capture == nil { throw PreviewError.invalidArguments }
        // A layout is how a capture's picture is drawn (S-69): with no picture it would be read by nothing.
        if captureLayout != nil && (capture == nil || format != .png || motionStrip != nil) { throw PreviewError.invalidArguments }
        // A motion is a change between two readings of an observed source or the service, drawn by a capture:
        // with no capture nothing would read it, and no other source has a reading of the pools to compare.
        let motion = motionFrom != nil || motionAt != nil || motionElapsed != nil || motionStrip != nil || format == .motionJSON || motionFromView != nil
        // A source that shows the link's antenna and reads no pools may export its moving symbols alone (S-62), with no
        // reading before and no other motion option: the antenna moves by the state it is in, not by a change.
        let linkSymbols = format == .motionJSON && capture != nil && (linkState != nil || linkReplay || pairingReplay != nil || readinessReplay != nil)
            && motionFrom == nil && motionAt == nil && motionElapsed == nil && motionStrip == nil && motionFromView == nil && devicesBefore == nil
        if motion && !linkSymbols && (capture == nil || (observe == nil && !service) || linkState != nil) { throw PreviewError.invalidArguments }
        // The devices before are compared in the motion export only.
        if devicesBefore != nil && (format != .motionJSON || linkSymbols) { throw PreviewError.invalidArguments }
        // A selection is drawn on the one screen of a capture, from the pools an observed source or the service reads.
        if select != nil && (capture == nil || (observe == nil && !service) || destination != .overview || linkState != nil) {
            throw PreviewError.invalidArguments
        }
        // A change of view goes to the view the capture shows: without a destination there is none to go to.
        if motionFromView != nil && destination == nil { throw PreviewError.invalidArguments }
        // The motion export says what changed since the reading before: without one there is nothing to say.
        if format == .motionJSON && motionFrom == nil && !linkSymbols { throw PreviewError.invalidArguments }
        // A fixture and a live source are different claims; never combine them.
        if observe != nil && fixtureGiven { throw PreviewError.invalidArguments }
        // A destination is a part of the live window: it needs an observed source, the service, a replayed journal or the
        // link's state file, which is drawn as the window would draw it (S-115).
        if destination != nil && observe == nil && !service && freshnessReplay == nil && linkState == nil { throw PreviewError.invalidArguments }
        // A replayed journal is its own source, with its own clock: nothing else is read beside it.
        if freshnessReplay != nil && (observe != nil || service || fixtureGiven || pairingReplay != nil || readinessReplay != nil
                                      || transferFixture != nil || partitionFixture != nil || recoveryFixture != nil || gateFixture != nil
                                      || linkIdentity != nil || linkReplay || linkLive || linkState != nil || pairingVerb != nil || pairingHelp
                                      || pairingStore != nil || format == .devicesJSON) {
            throw PreviewError.invalidArguments
        }
        // A history replay is its own source with its own clock, and is only ever captured, as its export or as a picture
        // of its day (S-52): nothing else is read beside it. A history file keeps the export's day alone.
        if historyReplay != nil && (capture == nil || (format != .historyJSON && format != .png) || (historyFile != nil && format != .historyJSON)
                                    || observe != nil || service || fixtureGiven || pairingReplay != nil
                                    || readinessReplay != nil || transferFixture != nil || partitionFixture != nil || recoveryFixture != nil
                                    || gateFixture != nil || linkIdentity != nil || linkReplay || linkLive || linkState != nil || pairingVerb != nil
                                    || pairingHelp || pairingStore != nil || freshnessReplay != nil) {
            throw PreviewError.invalidArguments
        }
        // The history export is the service's day of holders: a history replay, an observed source or the service, captured.
        if format == .historyJSON && (capture == nil || (historyReplay == nil && observe == nil && !service) || linkState != nil || linkLive) {
            throw PreviewError.invalidArguments
        }
        // A history file is kept by a service that observes the pools in this process: a replay's, an observed one's or the live link's.
        if historyFile != nil && historyReplay == nil && observe == nil && !linkLive { throw PreviewError.invalidArguments }
        if runnerConfig != nil && (!runnerSnapshots.isEmpty || observe?.snapshot != nil) {
            throw PreviewError.invalidArguments
        }
        // An injected device report stands in for the device report: a lease root beside it would never be read.
        if observe?.devicesSnapshot != nil && observe?.deviceRoot != nil { throw PreviewError.invalidArguments }
        // The device export is the live window's device rows: it needs an observed source or the service, and no link state file.
        if format == .devicesJSON && ((observe == nil && !service) || linkState != nil || linkLive) { throw PreviewError.invalidArguments }
        // The menu-bar meter is drawn from the pools an observed source or the service reads, captured, still (S-54).
        if format == .menubarPNG && (capture == nil || (observe == nil && !service) || linkState != nil || motion) {
            throw PreviewError.invalidArguments
        }
        // The notices are raised from the pools and queues an observed source or the service reads, captured (S-73). The
        // queues before are read by that export alone.
        if format == .attentionJSON && (capture == nil || (observe == nil && !service) || linkState != nil || linkLive) {
            throw PreviewError.invalidArguments
        }
        if !runnersBefore.isEmpty && format != .attentionJSON { throw PreviewError.invalidArguments }
        // A registered service and an isolated one are different sources; never combine them.
        if service && (observe != nil || fixtureGiven) { throw PreviewError.invalidArguments }
        // The inspector only exists for a live source; a fixture has no job identities to export.
        // A pairing replay is its own source: never a fixture, a live read or the service.
        if pairingReplay != nil && (observe != nil || service || fixtureGiven) { throw PreviewError.invalidArguments }
        // A readiness replay is likewise its own source.
        if readinessReplay != nil && (observe != nil || service || fixtureGiven || pairingReplay != nil) { throw PreviewError.invalidArguments }
        // A transfer fixture is its own source too, and needs the scratch root it writes under (and only that).
        if (transferFixture == nil) != (transferScratch == nil) { throw PreviewError.invalidArguments }
        if transferFixture != nil && (observe != nil || service || fixtureGiven || pairingReplay != nil || readinessReplay != nil) {
            throw PreviewError.invalidArguments
        }
        // A partition fixture is its own source as well.
        if partitionFixture != nil && (observe != nil || service || fixtureGiven || pairingReplay != nil || readinessReplay != nil || transferFixture != nil) {
            throw PreviewError.invalidArguments
        }
        // A recovery replay is its own source as well.
        if recoveryFixture != nil && (observe != nil || service || fixtureGiven || pairingReplay != nil || readinessReplay != nil
                                      || transferFixture != nil || partitionFixture != nil || gateFixture != nil) {
            throw PreviewError.invalidArguments
        }
        // A gate replay is its own source too, and needs the evidence directory it reads (and only that).
        if (gateFixture == nil) != (gateEvidence == nil) { throw PreviewError.invalidArguments }
        if gateFixture != nil && (observe != nil || service || fixtureGiven || pairingReplay != nil || readinessReplay != nil
                                  || transferFixture != nil || partitionFixture != nil) {
            throw PreviewError.invalidArguments
        }
        // This Mac's identity is real state, never a fixture, a replay or an observed source.
        if linkIdentity != nil && (observe != nil || service || fixtureGiven || pairingReplay != nil || readinessReplay != nil
                                   || transferFixture != nil || partitionFixture != nil || recoveryFixture != nil || gateFixture != nil) {
            throw PreviewError.invalidArguments
        }
        // A link replay uses this Mac's real identity on loopback: its own source, never combined.
        if linkReplay && (observe != nil || service || fixtureGiven || pairingReplay != nil || readinessReplay != nil || transferFixture != nil
                          || partitionFixture != nil || recoveryFixture != nil || gateFixture != nil || linkIdentity != nil) {
            throw PreviewError.invalidArguments
        }
        // An approval is the verb, the Worker, the typed code and the store, all four; a revocation takes no code.
        var pairing: PairingAction?
        switch (pairingVerb, pairingCode) {
        case ("approve", let code?): pairing = .approve(worker: pairingWorker, code: code)
        case ("revoke", nil): pairing = .revoke(worker: pairingWorker)
        case (nil, nil): break
        default: throw PreviewError.invalidPairingCommand
        }
        if pairing != nil && pairingStore == nil { throw PreviewError.invalidPairingCommand }
        // The command changes real records: its own source, never a fixture, a replay or an observed one.
        let otherSource = observe != nil || service || fixtureGiven || pairingReplay != nil || readinessReplay != nil || transferFixture != nil
            || partitionFixture != nil || recoveryFixture != nil || gateFixture != nil || linkIdentity != nil
        if (pairing != nil || pairingHelp) && (otherSource || linkReplay || linkLive || linkState != nil) { throw PreviewError.invalidPairingCommand }
        if pairingHelp && (pairingStore != nil || capture != nil) { throw PreviewError.invalidPairingCommand }
        // A store file is named only for the command that changes it, the link replay that records into it or the live link that owns it.
        if pairingStore != nil && pairing == nil && !linkReplay && !linkLive { throw PreviewError.invalidArguments }
        // The live link is real state on this Mac. An observed Studio source may sit beside it; a fixture,
        // a replay or the registered service may not, and it is never a one-shot capture.
        let staged = fixtureGiven || service || pairingReplay != nil || readinessReplay != nil || transferFixture != nil || partitionFixture != nil
            || recoveryFixture != nil || gateFixture != nil || linkIdentity != nil || linkReplay
        if linkLive && (staged || capture != nil || format != .png) { throw PreviewError.invalidArguments }
        if (linkPort != nil || linkStandIn) && !linkLive { throw PreviewError.invalidArguments }
        // The stand-in is approved the way a Worker is, so it is never given the real records file.
        if linkStandIn && (pairingStore == nil || pairingStore == LiveLink.records) { throw PreviewError.invalidArguments }
        // Without `--link live` a state file is one to read and render, and nothing else is a source beside it.
        if linkState != nil && !linkLive && (capture == nil || staged) { throw PreviewError.invalidArguments }
        // The longer replay approves its stand-in, so it keeps its records in memory: never in a file a real link could read.
        if linkReports && pairingStore != nil { throw PreviewError.invalidArguments }
        if format == .inspectorJSON && observe == nil && !service && pairingReplay == nil && readinessReplay == nil && transferFixture == nil
            && partitionFixture == nil && gateFixture == nil && recoveryFixture == nil && linkIdentity == nil && !linkReplay && pairing == nil
            && linkState == nil && freshnessReplay == nil {
            throw PreviewError.invalidArguments
        }
        if let runnerConfig {
            guard let runners = try? RunnerConfiguration.load(runnerConfig) else { throw PreviewError.invalidArguments }
            observe?.runners = runners
        }
        if !runnerSnapshots.isEmpty {
            let runners = runnerSnapshots.map { RunnerObservation.read($0) }
            guard Set(runners.map(\.owner)).count == runners.count else { throw PreviewError.invalidArguments }
            observe?.runnerReplay = runners
        }
        return Self(fixture: fixture, capture: capture, defaultsSuite: suite, defaultsSuiteExplicit: suiteExplicit, observe: observe, service: service,
                    pairingReplay: pairingReplay, readinessReplay: readinessReplay, transferFixture: transferFixture,
                    transferScratch: transferScratch, partitionFixture: partitionFixture, recoveryFixture: recoveryFixture, gateFixture: gateFixture,
                    gateEvidence: gateEvidence, linkIdentity: linkIdentity, linkReplay: linkReplay, linkReports: linkReports, captureFormat: format,
                    pairing: pairing, pairingStore: pairingStore, pairingHelp: pairingHelp,
                    linkLive: linkLive, linkPort: linkPort, linkState: linkState, linkStandIn: linkStandIn,
                    freshnessReplay: freshnessReplay, historyReplay: historyReplay, historyFile: historyFile, destination: destination, appearance: appearance ?? .unspecified,
                    captureSize: captureSize ?? (captureLayout == .compact ? WindowLayout.meter : .standard),
                    motionFrom: motionFrom, motionAt: motionAt, motionElapsed: motionElapsed, motionStrip: motionStrip,
                    runnersBefore: runnersBefore, motionFromView: motionFromView, select: select, captureLayout: captureLayout, devicesBefore: devicesBefore,
                    captureFits: capture != nil && captureSize == nil && captureLayout != .compact)
    }
    // Volatile settings cannot read or alter standard defaults or another session's preferences.
    func isolatedDefaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: defaultsSuite)!
        defaults.setVolatileDomain(["fixture": fixture.rawValue], forName: defaultsSuite)
        return defaults
    }
}
#endif

enum PreviewStrings {
    static func bundle(_ language: String) -> Bundle {
        Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }
    static func text(_ key: String, language: String = "en") -> String {
        bundle(language).localizedString(forKey: key, value: key, table: nil)
    }
    static func age(_ seconds: Int, language: String = "en") -> String {
        String(format: text("observed.age", language: language), locale: Locale(identifier: language), seconds)
    }
    static func items(_ count: Int, language: String = "en") -> String {
        String(format: text("items.count", language: language), locale: Locale(identifier: language), arguments: [count])
    }
    static func moreJobs(_ count: Int, language: String = "en") -> String {
        String(format: text("inspector.more", language: language), locale: Locale(identifier: language), arguments: [count])
    }
    static func jobs(_ count: Int, language: String = "en") -> String {
        String(format: text("jobs.count", language: language), locale: Locale(identifier: language), arguments: [count])
    }
}
