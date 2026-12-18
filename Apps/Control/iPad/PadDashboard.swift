import SignalboxCore
import SwiftUI
import UIKit

// The iPad's board (S-89, S-131). It reads the Studio through the same client, recovery and reading as the Mac's remote window
// (S-83 to S-85), and since S-131 it draws the Studio's own board from that reading: the very board the Mac's viewer draws
// (`MacMonitorView` over `StudioCard`, S-128 to S-130), with its six places across, the waiting line apart from them, the Studio's
// activity, "Other resources", "Machines & devices" with the devices nested under the Studio, and the merge queues. It names the
// Studio by the name and identifier the viewer trusted, says whether that Studio answers, and never draws a place it was not sent
// as free or idle: a kept reading is last known, a refusal hides every place and job the Studio had sent.
//
// The board is laid out for the space it has, not the device. Where the window is a wide board's width (1024 points and up) at an
// ordinary text size it is the Mac window's two-column board, at least as tall as the screen. Narrower, or at an accessibility text
// size, it is the board's one compact column, each section wrapping its lines where they do not fit. Either way it stands in a
// scroll view and every line is drawn whole, so what is below the screen (the merge queues of a busy Studio) is a scroll away, never
// cut. The iPad has no Mac window buttons: no Compact, no Copy or Reveal, no Diagnostics, no local probe.
//
// One session reads. It is resumed, with a fresh read at once, each time the app returns to the foreground; it stops in the
// background; it keeps reading through a brief interruption. Resuming never starts a second loop, and a viewer the Studio refused
// stays refused until it is trusted again. Setup is the board's own row (the host block's "Viewer setup") over the S-84 model.
// Since S-135 a refusal, another Studio's identity or an incompatible protocol draws no panel at all: the header, the one reason
// and Viewer setup, and every place, job or result open on the stack is closed.
//
// What a touch opens is in PadJobInspector.swift: the same places, details and pages as the Mac's board, by the same selection.

/// How the details a touch opens are presented at a width.
enum PadWidth: String, Equatable, CaseIterable {
    /// A full or large split window: a place's details are the board's sheet, the jobs open in place of the board.
    case regular
    /// A slide-over or narrow split window: each detail is a page pushed on the stack.
    case narrow

    /// The narrowest width laid out as regular: a third of a 13-inch iPad's landscape width is narrow.
    static let regularFrom: CGFloat = 600
    init(_ width: CGFloat) { self = width >= Self.regularFrom ? .regular : .narrow }
}

/// How the board itself is laid out in the space it has.
enum PadBoardMode: Equatable {
    /// The Mac window's two-column board, at least as tall as the screen: a wide board at an ordinary text size.
    case window
    /// The board's compact column, or a wide board at an accessibility text size: as tall as what it draws.
    case stacked

    init(width: CGFloat, size: DynamicTypeSize) {
        self = CardLayout.sizeClass(width: width) == .wide && !size.isAccessibilitySize ? .window : .stacked
    }
}

/// What the board says, made from the reading alone.
struct PadDashboardContent: Equatable {
    let reading: MonitorContent
    let language: String
    /// Says the Studio is a fixture, never a live one (`--monitor-fixture`).
    let fixture: Bool

    init(_ reading: MonitorContent, language: String = "en", fixture: Bool = false) {
        self.reading = reading; self.language = language; self.fixture = fixture
    }
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    /// The Studio's board as this reading draws it, as the Mac's viewer draws it.
    var card: CardContent { CardContent.viewer(reading) }
    /// What the header says in place of "Live" for the fixture Studio, which is never a live one.
    static let fixtureLabel = "Fixture preview"
    var headerLabel: String? { fixture ? Self.fixtureLabel : nil }
    /// The board's header as drawn.
    var header: CardHeader { MacMonitorView.header(reading, language: language, label: headerLabel) }
    /// The connection's state in words.
    var state: String { text(reading.stateKey) }
    /// What VoiceOver says for the Studio's own block: the Studio as the viewer trusted it, then the connection's state.
    var spokenStudio: String { [text("monitor.title"), reading.studioName, reading.studioID, state].joined(separator: ", ") }
    /// The board's places as they are spoken, in order: each by its number and what holds it. None where the Studio sent none.
    var spokenPlaces: [String] {
        guard let pool = card.resources?.headlinePool else { return [] }
        return SlotTile.contents(pool, waits: ResourceRows.waits(card.queues), language: language).map(\.spoken)
    }
    /// Every catalog key the iPad's own parts of the board draw in this state, so a test can hold each to its translations. The
    /// board's shared sections are held to theirs by the Mac's tests of the same views.
    var keys: [String] {
        // Once retry has stopped the board is its header, one reason and Viewer setup (S-135): nothing else is drawn.
        if let failure = reading.stopped {
            return ["monitor.title", reading.stateKey, PadText.titleKey, header.connection.key, MonitorStoppedBoard.reasonKey(failure),
                    MonitorHostBlock.setupKey, MonitorStoppedBoard.setupOpenKey] + (fixture ? [Self.fixtureLabel] : [])
        }
        var keys = ["monitor.title", reading.stateKey, PadText.titleKey, PadText.placeKey, MonitorHostBlock.jobsKey, MonitorHostBlock.jobsCountKey,
                    MonitorHostBlock.jobsOpenKey, MonitorHostBlock.backKey, header.connection.key, PlaceDetail.closeKey, PlaceDetail.closeSpokenKey]
        if fixture { keys.append(Self.fixtureLabel) }
        if let note = MonitorHostBlock.poolsNote(reading) { keys.append(note) }
        if case .note(let key) = MonitorMachinesSection.shown(reading) { keys.append(key) }
        if let jobs = reading.jobs {
            keys.append(jobs.isEmpty ? "monitor.jobs.none" : "monitor.job.open")
            if reading.jobsLastKnown { keys.append("monitor.jobs.lastKnown") }
            if reading.jobsTruncated { keys.append("monitor.jobs.truncated") }
            keys += jobs.map { MonitorJobDetailContent.resultKey($0, resultsPublished: reading.resultsPublished) }
        } else {
            keys.append("monitor.jobs.unknown")
        }
        return keys
    }
}

/// The iPad's own words (`board.pad.*`).
enum PadText {
    /// The board's title on the stack, which a pushed page's way back says.
    static let titleKey = "board.pad.title"
    /// A place's page, pushed in a narrow window: its title on the stack.
    static let placeKey = "board.pad.place"
    static let keys = [titleKey, placeKey]
}

/// What a touch, VoiceOver's activate and a keyboard do on the board: the navigator's, or nothing in a capture.
struct PadActions {
    var select: (String) -> Void
    var close: () -> Void
    var showJobs: (Bool) -> Void
    var openJob: (String?) -> Void

    @MainActor init(_ navigator: PadNavigator, card: @escaping () -> CardContent) {
        select = { navigator.select($0, in: card()) }
        close = { navigator.closePlace() }
        showJobs = { navigator.showJobs($0) }
        openJob = { navigator.open(job: $0) }
    }
}

/// The board in the space it has (S-131): the Studio's own, with a selected place's details as its sheet where the window is
/// regular. On the screen it scrolls where it is stacked and closing a place's details returns VoiceOver and the keyboard to that
/// place; in a capture nothing is touched and it is drawn whole.
struct PadBoard: View {
    let content: PadDashboardContent
    /// The space the board has: the screen's safe area, or a capture's size.
    let size: CGSize
    var navigation = PadNavigation()
    /// False in a capture: no scroll view, no focus, nothing touched.
    var screen = true
    /// A capture of the whole board as the screen scrolls it, not only the screen's first view of it.
    var whole = false
    var offersSetup = false
    var onSetup: (() -> Void)? = nil
    var actions: PadActions? = nil
    @Environment(\.dynamicTypeSize) private var textSize
    @AccessibilityFocusState private var placeFocus: String?
    @FocusState private var region: ViewShortcut.Region?
    private var width: PadWidth { PadWidth(size.width) }
    private var mode: PadBoardMode { PadBoardMode(width: size.width, size: textSize) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if screen { ScrollView { board } } else { board }
            // The selected place's details over the board where the window is regular (S-126's sheet), over the screen rather than
            // the board's scroll, so they stay where they were opened. A narrow window pushes them as a page instead.
            if width == .regular, let detail = PadBoard.detail(content, navigation: navigation) {
                InspectorSheet(detail: detail, language: content.language, scrolling: screen, dismiss: actions == nil ? nil : close)
            }
        }
        .frame(width: size.width, alignment: .topLeading)
        .background { Palette.surface.color.ignoresSafeArea() }
        .onChange(of: navigation.selection?.key) { old, new in
            // Closed by Close, a tap on the dimmed board, Escape or the stack's back: VoiceOver and the keyboard return to the place.
            guard screen, new == nil, let old else { return }
            region = InspectorPresentation.focusAfterClose
            DispatchQueue.main.async { placeFocus = old }
        }
    }

    /// True where the board is as tall as what it draws: on the screen, in a capture of the whole board, and wherever it is stacked.
    /// Only a capture of the screen's first view of a wide board is cut at the screen's height.
    private var grows: Bool { screen || whole || mode == .stacked }

    private var board: some View {
        let regular = width == .regular
        // Its lists never scroll in place: the whole board scrolls, so each list draws every row.
        return MacMonitorView(content: content.reading, language: content.language, onSetup: onSetup, offersSetup: offersSetup,
                              selectedJob: regular ? navigation.job : nil, onSelectJob: actions.map { actions in { actions.openJob($0) } },
                              jobsShown: regular && navigation.jobsShown, onShowJobs: actions.map { actions in { actions.showJobs($0) } },
                              scrolling: false, size: size, label: content.headerLabel)
            .frame(width: size.width, height: grows ? nil : size.height, alignment: .topLeading)
            .frame(minHeight: grows && mode == .window ? size.height : nil, alignment: .top)
            .environment(\.boardHostsDetails, true)
            .environment(\.boardGrows, grows)
            .environment(\.slotSelection, navigation.selection)
            .environment(\.selectSlot, actions.map { actions in { actions.select($0) } })
            .environment(\.dismissSlotSelection, actions == nil ? nil : close)
            .environment(\.focusRegion, screen ? $region : nil)
            .environment(\.placeFocus, screen ? $placeFocus : nil)
    }

    private func close() { actions?.close() }

    /// The selected place's details as the board's sheet shows them, or nil with none selected or no such place.
    static func detail(_ content: PadDashboardContent, navigation: PadNavigation) -> PlaceDetail? {
        guard let selection = navigation.selection else { return nil }
        let card = content.card
        return PlaceDetail.make(selection, resources: card.resources, inspector: card.inspector, waits: ResourceRows.waits(card.queues),
                                history: card.history, language: content.language)
    }
}

/// A page a narrow window pushes (S-131): a place's details, the Studio's jobs, or a job's recorded result.
struct PadPage: View {
    let route: PadRoute
    let content: PadDashboardContent
    var navigation = PadNavigation()
    var openJob: ((String) -> Void)? = nil
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: content.language) }

    var body: some View {
        Group {
            switch route {
            case .place:
                if let detail = PadBoard.detail(content, navigation: navigation) {
                    InspectorView(detail: detail, language: content.language, presentation: .page)
                }
            case .jobs:
                PadJobsList(reading: content.reading, language: content.language, selected: navigation.job, open: openJob)
            case .job(let id):
                PadJobInspector(content: PadDetailContent(job: id, reading: content.reading, language: content.language))
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Palette.surface.color)
        .foregroundStyle(Palette.text.color)
    }
    /// The page's title on the stack.
    var title: String {
        switch route {
        case .place: PadBoard.detail(content, navigation: navigation)?.tag ?? text(PadText.placeKey)
        case .jobs: text(MonitorHostBlock.jobsKey)
        case .job: text("monitor.result.title")
        }
    }
}

/// The iPad's one reading session, over its setup: a board while the selected Studio is ready, setup otherwise.
@MainActor final class PadMonitorSession: ObservableObject {
    /// Nil on the fixture route, which reads an in-process fixture and has nothing to set up.
    let setup: MonitorSetupModel?
    @Published private(set) var model: MonitorModel?
    @Published var showingSetup = false
    let fixture: Bool
    private let transport: (MonitorEndpoint) -> any MonitorTransport
    private let makeModel: @MainActor (MonitorClient) -> MonitorModel

    init(setup: MonitorSetupModel, transport: @escaping (MonitorEndpoint) -> any MonitorTransport = { MonitorTCPTransport($0) },
         makeModel: @escaping @MainActor (MonitorClient) -> MonitorModel = { MonitorModel(client: $0) }) {
        self.setup = setup; self.transport = transport; self.makeModel = makeModel; fixture = false
    }
    /// The fixture route: one model that has read the in-process fixture, and no setup.
    init(fixture model: MonitorModel) {
        setup = nil; transport = { _ in PadFixtureTransport(.current) }; makeModel = { MonitorModel(client: $0) }
        self.model = model; fixture = true
    }

    /// The client the selected Studio is read with, or nil while setup is not ready.
    var client: MonitorClient? {
        guard let setup, let trust = setup.trust, let endpoint = setup.selected?.endpoint else { return nil }
        return MonitorClient(trust: trust, transport: transport(endpoint))
    }
    /// Reads whatever setup now selects, and nothing while setup is not ready. The old session ends before the new reads.
    func rebuild() {
        guard setup != nil else { return }
        model?.stop()
        model = client.map { makeModel($0) }
        model?.resume()
        showingSetup = model == nil
    }
    /// The scene's phase. Active resumes the one loop with a fresh read; background stops it; inactive, a brief
    /// interruption, leaves it as it is.
    func scene(_ phase: ScenePhase) {
        switch phase {
        case .active: model?.resume()
        case .background: model?.stop()
        default: break
        }
    }
    var content: PadDashboardContent? {
        model.map { PadDashboardContent($0.content, language: PadLanguage.current, fixture: fixture) }
    }
}

/// The language the app's own catalog is shown in: the first of the iPad's preferred languages the app has.
enum PadLanguage {
    static let supported = ["en", "es", "de", "fr", "ja"]
    static var current: String {
        Bundle.main.preferredLocalizations.first.flatMap { supported.contains($0) ? $0 : nil } ?? "en"
    }
}

/// The board over its session, in the iPad's own navigation, with setup a sheet away. The board stands alone at the root, with no
/// bar over it; a narrow window pushes each detail on this stack, with the stack's own way back to the board.
struct PadRootView: View {
    @ObservedObject var session: PadMonitorSession
    @StateObject private var navigator = PadNavigator()
    var body: some View {
        NavigationStack(path: Binding(get: { navigator.path }, set: { navigator.setPath($0) })) {
            Group {
                if let model = session.model {
                    PadDashboardScreen(model: model, navigator: navigator, fixture: session.fixture,
                                       onSetup: session.setup == nil ? nil : { session.showingSetup = true })
                } else if let setup = session.setup {
                    MonitorSetupWindow(setup: setup, done: nil, ready: session.rebuild)
                }
            }
            .navigationTitle(PreviewStrings.text(PadText.titleKey, language: PadLanguage.current))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: PadRoute.self) { route in
                if let model = session.model {
                    PadPageScreen(model: model, navigator: navigator, route: route, fixture: session.fixture)
                }
            }
        }
        .sheet(isPresented: $session.showingSetup) {
            if let setup = session.setup {
                MonitorSetupWindow(setup: setup, done: { session.showingSetup = false }, ready: session.rebuild)
            }
        }
    }
}

/// The board for one model, laid out for the space the screen gives it. Its own header names the Studio, so the stack's bar is hidden.
struct PadDashboardScreen: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var navigator: PadNavigator
    let fixture: Bool
    var onSetup: (() -> Void)?
    /// What the last reading changed against the one before (S-132), as the Mac's viewer keeps it.
    @State private var changes = PoolMotion.Changes.none
    var body: some View {
        GeometryReader { proxy in
            let content = PadDashboardContent(model.content, language: PadLanguage.current, fixture: fixture)
            PadBoard(content: content, size: proxy.size, navigation: navigator.navigation, offersSetup: onSetup != nil, onSetup: onSetup,
                     actions: PadActions(navigator) { [model] in CardContent.viewer(model.content) })
                .onAppear { navigator.width = PadWidth(proxy.size.width) }
                .onChange(of: PadWidth(proxy.size.width)) { _, new in navigator.width = new }
        }
        .environment(\.poolChanges, changes)
        // Each new reading keeps the selected place while it has it, and closes it once it is gone or the Studio refused. The board's
        // places fill and drain from what it changed (S-132), and nothing else is compared.
        .onChange(of: model.content) { old, new in
            Self.follow(navigator, to: new)
            changes = PoolMotion.viewer(from: old, to: new)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
    /// What a new reading leaves open: the selected place while the reading has it, and nothing once retry has stopped (S-135), which
    /// closes the jobs and any result pushed on the stack as it closes a place.
    static func follow(_ navigator: PadNavigator, to content: MonitorContent) {
        navigator.follow(CardContent.viewer(content))
        if content.retryStopped { navigator.showJobs(false) }
    }
}

/// A page pushed on a narrow window's stack, under the stack's bar and its way back.
struct PadPageScreen: View {
    @ObservedObject var model: MonitorModel
    @ObservedObject var navigator: PadNavigator
    let route: PadRoute
    let fixture: Bool
    var body: some View {
        let page = PadPage(route: route, content: PadDashboardContent(model.content, language: PadLanguage.current, fixture: fixture),
                           navigation: navigator.navigation, openJob: { navigator.open(job: $0) })
        ScrollView { page }
            .background { Palette.surface.color.ignoresSafeArea() }
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
    }
}

// MARK: - Fixture route

/// `--monitor-fixture current|lastKnown|refused`: the board over an in-process Studio that answers as the fixture says. It is the
/// app-hosted route a simulator capture and a first look use: nothing leaves the process, and the board's header says it is a
/// fixture preview. The Studio, its places, machines and work are invented, shaped as the approved prototype's busy board.
enum PadFixture: String, CaseIterable {
    /// Connected: four of six places held, one of them by a job with a partial result the Studio recorded for it; the other pools,
    /// six hours of activity with a stretch nobody observed, the Studio's iPad beneath it and one Worker at work, and one runner.
    case current
    /// The same reading, last known after the Studio stopped answering.
    case lastKnown
    /// The Studio's owner removed this viewer.
    case refused

    static let studio = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0089-4000-8000-000000000001")!, name: "Fixture Studio")
    static let trust = MonitorTestTrust(studio: studio, viewer: UUID(uuidString: "5A1D0C0E-0089-4000-8000-000000000002")!,
                                        credential: "signalbox-viewer-v1.fixture-0089-not-a-secret-fixture-0089")
    static let life = UUID(uuidString: "5A1D0C0E-0089-4000-8000-0000000000A1")!
    /// The numbered pool's id, and its places'.
    static let pool = "numbered"
    static func place(_ number: Int) -> String { "slot-\(number)" }
    static func key(_ number: Int) -> String { SlotSelection.key(pool: pool, place: place(number)) }
    /// The Studio's activity: the window it covers, and the stretch in it nobody observed (seconds before the reading).
    static let window = 6 * 3_600
    static let unobserved = (from: -14_400, to: -13_500)

    /// The reading the fixture Studio publishes.
    static var snapshot: MonitorSnapshot {
        let held = [(1, "verify-app.sh moon-cola (unit tests)", 272), (2, "verify-app.sh anteroom (build)", 77),
                    (3, "verify-app.sh glass-darkly (merge checks)", 526), (4, "verify-app.sh yield (coverage)", 166)]
        var slots = held.map { MonitorSlot(id: place($0.0), state: "held", label: $0.1, ageSeconds: $0.2) }
        slots[0].job = job.id
        slots[2].job = mergeJob.id
        slots += [5, 6].map { MonitorSlot(id: place($0), state: "free", label: nil, ageSeconds: nil) }
        return MonitorSnapshot(version: MonitorWire.version, studio: studio, generation: life, revision: 1,
                               numbered: MonitorPool(id: pool, state: "current", ageSeconds: nil, capacity: 6, slots: slots, truncated: false,
                                                     held: 4, origin: "configuration", waiting: 0, waitersRecorded: true),
                               jobs: MonitorJobs(lastKnown: false, resultsPublished: true, rows: [job, mergeJob], truncated: false), queues: queues,
                               pools: others, history: history, machines: machines)
    }

    /// The job holding place 1: the Studio recorded a result for its run and candidate in which its own share is complete and the
    /// other Mac's is not, so the verdict cannot say tests passed.
    static var job: MonitorJob {
        let run = "5a1d0c0e-0090-4000-8000-0000000000b1", tree = String(repeating: "9c", count: 20), commit = String(repeating: "9a", count: 20)
        let result = MonitorResult(run: run, candidateTree: tree, plan: "full", verdict: "unableToVerify",
                                   shares: [MonitorShare(host: "studio", partitions: 3, complete: 3, state: "complete", executed: 412, failed: 0, skipped: 0),
                                            MonitorShare(host: "other", partitions: 2, complete: 1, state: "incomplete", executed: 160, failed: 0, skipped: 4)],
                                   notices: [MonitorNotice(family: "missing", source: "verifier", code: "partition-missing", partition: "remote-2")],
                                   reportDigest: nil)
        return MonitorJob(id: "5a1d0c0e0090f1x7", host: "5a1d0c0e", provenance: "supplied", detail: nil, repository: "moon-cola",
                          run: run, branch: "slice/90-fixture", submittedCommit: commit, candidateCommit: commit, candidateTree: tree,
                          stage: "testing", label: "verify-app.sh moon-cola (unit tests)", heldSlots: [key(1)],
                          items: [MonitorWorkItem(repository: "moon-cola", kind: "slice", id: "S-90", title: "Fixture slice")],
                          itemCount: 1, resultState: "linked", result: result)
    }
    /// The job holding place 3: the merge queue's checks, with no result recorded yet.
    static var mergeJob: MonitorJob {
        MonitorJob(id: "5a1d0c0e0131m3q1", host: "5a1d0c0e", provenance: "supplied", detail: nil, repository: "glass-darkly", run: nil,
                   branch: "slice/12-tide-table", submittedCommit: nil, candidateCommit: nil, candidateTree: nil, stage: "testing",
                   label: "verify-app.sh glass-darkly (merge checks)", heldSlots: [key(3)], items: [], itemCount: 0, resultState: "unknown", result: nil)
    }

    /// "Other resources": the landing checks, the UI builds, the interactive build, the macOS UI gate and the simulators.
    static var others: MonitorOtherPools {
        func pool(_ id: String, _ poolClass: String, _ states: [String], origin: String) -> MonitorPool {
            let slots = states.enumerated().map { index, state in
                MonitorSlot(id: "\(id)-\(index + 1)", state: state, label: state == "held" ? "verify-app.sh orchard-ios (ui)" : nil,
                            ageSeconds: state == "held" ? 140 + 60 * index : nil)
            }
            return MonitorPool(id: id, state: "current", ageSeconds: nil, capacity: states.count, slots: slots, truncated: false, poolClass: poolClass,
                               held: states.filter { $0 == "held" }.count, origin: origin, waiting: 0, waitersRecorded: true)
        }
        return MonitorOtherPools(rows: [pool("gate", "reserved", ["held", "free"], origin: "configuration"),
                                        pool("ui", "reserved", ["free"], origin: "owner_fixed"),
                                        pool("interactive", "reserved", ["held"], origin: "owner_fixed"),
                                        pool("ui-gate-macos", "reserved", ["free"], origin: "owner_fixed"),
                                        pool("ui-gate-ios", "shared", ["held", "held", "free", "free", "free", "free"], origin: "follows_build_lease")],
                                 truncated: false)
    }

    /// Six hours of the numbered places' activity, the same every time: each place held and idle by turns, a stretch of fifteen
    /// minutes nobody observed, and each place's last span the state its tile shows now.
    static var history: MonitorHistory {
        let now = [272, 77, 526, 166, 900, 1_200]
        let places = (1...6).map { number -> MonitorHistory.Place in
            var spans: [MonitorHistory.Span] = []
            func add(_ state: String, _ from: Int, _ to: Int) {
                // Nothing is said of the stretch nobody observed: it is unknown, never idle.
                for (start, end) in [(from, min(to, unobserved.from)), (max(from, unobserved.to), to)] where end > start {
                    spans.append(MonitorHistory.Span(state: state, from: start * 1_000, to: end * 1_000))
                }
            }
            var seed = UInt64(number) &* 2_654_435_761, at = -window, held = number % 2 == 0
            let last = -now[number - 1]
            while at < last {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let length = 240 + Int(seed >> 33) % (number <= 4 ? 1_500 : 2_100)
                let to = min(last, at + length)
                add(held ? "held" : "idle", at, to)
                at = to; held.toggle()
            }
            add(number <= 4 ? "held" : "idle", last, 0)
            return MonitorHistory.Place(place: number, spans: spans)
        }
        return MonitorHistory(windowSeconds: window, places: places, truncated: false)
    }

    /// The Studio's machines: its iPad beneath it, available, and one Worker running its share of the job in place 1.
    static var machines: MonitorMachines {
        let device = MonitorDevice(key: "device-5a1d0c0e0131", host: MonitorMachines.studioKey, name: "Studio iPad", deviceName: "Studio iPad",
                                   aliases: ["studio-ipad"], configured: true, model: "iPad Pro 11-inch (M4)", osVersion: "19.1", state: "attached",
                                   connection: "attached", readiness: "unknown", lock: "not_asked", connectionState: "connected",
                                   developerMode: "enabled", lastKnownState: nil, lastKnownAgeSeconds: nil, claim: "idle", lease: "available",
                                   holder: nil, waitingState: "idle", waiting: 0)
        let devices = MonitorDevices(state: "observed", cause: nil, lastKnown: false, ageSeconds: nil, claims: "available", claimsSource: "available",
                                     inventory: "fresh", inventoryAgeSeconds: 4, lockAsked: false, rows: [device])
        let worker = MonitorWorker(key: "worker-5a1d0c0e0131", name: "MacBook", state: "busy", acceptsNewWork: false, blockers: [], lease: "occupied",
                                   requirementsMismatched: false, lastKnownState: nil, ageSeconds: 4, power: "external",
                                   places: [.init(pool: "simulator", count: 1)], link: "linked", requirementsSent: true)
        let share = MonitorAssignment(worker: worker.key, phase: "granted", project: "moon-cola", kind: "simulatorUnit", ageSeconds: 221)
        return MonitorMachines(devices: devices, workers: [worker], assignments: [share], truncated: false)
    }

    /// The queues: one runner testing the batch in place 3 with two branches waiting behind it, and nothing waiting for a place.
    static var queues: MonitorQueues {
        queues(waits: [])
    }
    static func queues(waits tickets: [MonitorWait]) -> MonitorQueues {
        let batch = RunnerPublication.Batch(id: "batch-12", tier: "full", members: ["slice/12-tide-table"], base: String(repeating: "c", count: 40),
                                            tip: String(repeating: "d", count: 40),
                                            gate: .init(stage: "run", startedAt: 1_100, elapsedSeconds: 526))
        let runner = MonitorRunner(owner: "glass-darkly", state: "observed", reason: nil, lastKnown: false, ageSeconds: 3, runnerState: "running",
                                   runnerVersion: "2", membershipComplete: true, memberCount: 3,
                                   items: [MonitorMergeItem(branch: "slice/12-tide-table", state: "gating", position: 1),
                                           MonitorMergeItem(branch: "slice/13-harbour", state: "waiting", position: 2),
                                           MonitorMergeItem(branch: "slice/14-lantern", state: "waiting", position: 3)],
                                   batch: batch, waiting: ["slice/13-harbour", "slice/14-lantern"], held: [], lastRed: nil, lastRedAgeSeconds: nil,
                                   proseLane: .init(state: "idle", branch: nil), heldPlaces: [place(3)], truncated: false)
        return MonitorQueues(runnersState: "observed", runnersReason: nil, runners: [runner], runnersTruncated: false,
                             waits: MonitorWaits(state: "observed", reason: nil, lastKnown: false, ageSeconds: 4, lanes: [],
                                                 tickets: tickets, unrecordedPools: [], truncated: false))
    }

    static func parse(_ arguments: [String]) throws -> PadFixture? {
        guard let index = arguments.firstIndex(of: "--monitor-fixture") else { return nil }
        guard arguments.count == index + 2, let fixture = PadFixture(rawValue: arguments[index + 1]) else { throw PreviewError.invalidArguments }
        return fixture
    }

    /// The fixture's session: a model that has read the fixture Studio as the fixture says, and reads nothing more.
    @MainActor func model(clock: any MonotonicClock = SystemMonotonicClock()) async -> MonitorModel {
        let transport = PadFixtureTransport(self)
        let model = MonitorModel(client: MonitorClient(trust: Self.trust, transport: transport), clock: clock)
        for _ in 0..<transport.replies { await model.refresh() }
        return model
    }
}

/// Answers as a fixture says: the snapshot, then for `lastKnown` an unreachable Studio, or a refusal for `refused`.
struct PadFixtureTransport: MonitorTransport {
    let fixture: PadFixture
    init(_ fixture: PadFixture) { self.fixture = fixture }
    /// How many reads bring a session to the fixture's state.
    var replies: Int { fixture == .current ? 1 : 2 }
    private final class Count: @unchecked Sendable {
        let lock = NSLock()
        var value = 0
        func next() -> Int { lock.withLock { value += 1; return value } }
    }
    private let count = Count()
    func exchange(_ request: Data) async throws -> Data {
        let n = count.next()
        switch (fixture, n) {
        case (.current, _), (_, 1): return try JSONEncoder().encode(MonitorReply(PadFixture.snapshot))
        case (.refused, _): return try JSONEncoder().encode(MonitorReply(MonitorRefusal.unauthorized))
        case (.lastKnown, _): throw MonitorTransportError.unreachable
        }
    }
}

// MARK: - Capture

/// A still of the board or a pushed page, drawn by SwiftUI as the screen draws it: a window-mode board at its size (the screen's first
/// view of it), or `whole` as tall as the screen scrolls it; a stacked board or a page as tall as what it draws. The chart's right edge is a fixed instant in UTC, so its labels never move.
@MainActor enum PadCapture {
    /// The chart's "Now" in every capture: 2026-12-17 09:00 UTC.
    static let now = Date(timeIntervalSince1970: 1_797_498_000)

    /// `changes` and `point` draw one frame of a transition from the reading before (S-132); the defaults are the board at rest.
    static func board(_ content: PadDashboardContent, size: CGSize, appearance: CaptureAppearance = .unspecified,
                      textSize: DynamicTypeSize = .large, navigation: PadNavigation = PadNavigation(), whole: Bool = false,
                      changes: PoolMotion.Changes = .none, point: MotionPoint = .rest) throws -> (data: Data, height: CGFloat) {
        let grows = whole || PadBoardMode(width: size.width, size: textSize) == .stacked
        return try draw(PadBoard(content: content, size: size, navigation: navigation, screen: false, whole: whole, offersSetup: !content.fixture)
                            .environment(\.poolChanges, changes).environment(\.motionPoint, point),
                        width: size.width, height: grows ? nil : size.height, appearance: appearance, size: textSize)
    }
    /// A page as a narrow window pushes it.
    static func page(_ route: PadRoute, content: PadDashboardContent, navigation: PadNavigation = PadNavigation(), width: CGFloat,
                     appearance: CaptureAppearance = .unspecified, textSize: DynamicTypeSize = .large) throws -> (data: Data, height: CGFloat) {
        try draw(PadPage(route: route, content: content, navigation: navigation), width: width, height: nil, appearance: appearance, size: textSize)
    }
    /// Any part of the board on its surface, as tall as it draws: a machine's detail, the chart at an inspected instant.
    static func part<V: View>(_ view: V, width: CGFloat, appearance: CaptureAppearance = .unspecified,
                              textSize: DynamicTypeSize = .large) throws -> (data: Data, height: CGFloat) {
        try draw(view.padding(CardLayout.margin).background(Palette.surface.color), width: width, height: nil, appearance: appearance, size: textSize)
    }
    private static func draw<V: View>(_ drawn: V, width: CGFloat, height: CGFloat?, appearance: CaptureAppearance,
                                      size: DynamicTypeSize) throws -> (data: Data, height: CGFloat) {
        let view = drawn
            .frame(width: width, height: height, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: height == nil)
            // A picture as tall as what it draws is rounded up to a whole point, and that last part row was left unpainted, a black
            // line across the foot of every stacked capture (S-133): the surface runs one point on under it.
            .background(alignment: .top) { Palette.surface.color.padding(.bottom, -1) }
            .environment(\.colorScheme, appearance == .dark ? .dark : .light)
            .environment(\.dynamicTypeSize, size)
            .environment(\.activityNow, now)
            .environment(\.timeZone, TimeZone(identifier: "UTC") ?? .current)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: width, height: height)
        renderer.scale = 1
        // Catalogue colours resolve in the current traits, not the view's colour scheme: draw in the one asked for.
        var image: UIImage?
        UITraitCollection(userInterfaceStyle: appearance == .dark ? .dark : .light).performAsCurrent { image = renderer.uiImage }
        guard let image, let data = image.pngData() else { throw PreviewError.renderingFailed }
        return (data, image.size.height)
    }
}
