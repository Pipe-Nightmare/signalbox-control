import SignalboxCore
import SwiftUI
import UIKit

// The iPad's dashboard (S-89). It reads the Studio through the same client, recovery and reading as the Mac's remote
// window (S-83 to S-85), and draws the Studio's published numbered slots with the same tiles. It names the Studio by the
// name and the start of the identifier the viewer trusted, says whether that Studio is connected or why not, and never
// draws a slot it was not sent as free or idle.
//
// The layout follows the width it is given, not the device: a regular width sets the Studio and its state on one line and
// lets the tiles spread; a narrow one (a slide-over or split window) stacks them and keeps the tiles at least a tile wide.
// Every word is a style from `TypeScale`, so it grows with the iPad's text size and wraps rather than being cut.
//
// One session reads. It is resumed, with a fresh read at once, each time the app returns to the foreground; it stops in
// the background; it keeps reading through a brief interruption. Resuming never starts a second loop, and a viewer the
// Studio refused stays refused until it is trusted again. Setup is the Mac's own setup view over the S-84 model: the
// enrollment's Studio at the endpoint the viewer chose, trusted only when asked, its credential in the iPad's Keychain.

/// How the dashboard lays out at a width.
enum PadWidth: String, Equatable, CaseIterable {
    /// A full or large split iPad window.
    case regular
    /// A slide-over or narrow split window.
    case narrow

    /// The narrowest width laid out as regular: a third of a 13-inch iPad's landscape width is narrow.
    static let regularFrom: CGFloat = 600
    init(_ width: CGFloat) { self = width >= Self.regularFrom ? .regular : .narrow }
    /// The space around the dashboard's content.
    var margin: CGFloat { self == .regular ? 24 : 16 }
}

/// What the dashboard says, made from the reading alone.
struct PadDashboardContent: Equatable {
    let reading: MonitorContent
    let language: String
    /// Says the Studio is a fixture, never a live one (`--monitor-fixture`).
    let fixture: Bool

    init(_ reading: MonitorContent, language: String = "en", fixture: Bool = false) {
        self.reading = reading; self.language = language; self.fixture = fixture
    }
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    /// The connection's state in words.
    var state: String { text(reading.stateKey) }
    /// What VoiceOver says for the header: the Studio as the viewer trusted it, then the connection's state.
    var spokenStudio: String { [text("monitor.title"), reading.studioName, reading.studioID, state].joined(separator: ", ") }
    /// The line beside the pool's name when its slots are not current, as the Mac's window says it.
    var poolNote: String? {
        switch reading.poolState {
        case "lastKnown":
            return reading.poolAgeSeconds.map { String(format: text("pools.lastKnown"), ResourceText.age($0, language: language)) }
                ?? text("freshness.lastKnown.undated")
        case "unknown": return text("monitor.slots.notCurrent")
        default: return nil
        }
    }
    /// The sentences under the header: why reading stopped, when it did.
    var notes: [String] {
        var notes: [String] = []
        if reading.stateKey == MonitorFailure.refused.key { notes.append(text("monitor.refused.detail")) }
        if reading.retryStopped { notes.append(text("monitor.retry.stopped")) }
        if fixture { notes.append(text("Presentation data only. No live sources connected.")) }
        return notes
    }
    /// Every catalog key the dashboard draws in this state, so a test can hold each to its translations.
    var keys: [String] {
        var keys = ["monitor.title", reading.stateKey, "monitor.footer", "monitor.setup.open", "monitor.accessibility"]
        if reading.slotsUnknown { keys.append("monitor.slots.unknown") }
        if reading.stateKey == MonitorFailure.refused.key { keys.append("monitor.refused.detail") }
        if reading.retryStopped { keys.append("monitor.retry.stopped") }
        if reading.poolState == "unknown" { keys.append("monitor.slots.notCurrent") }
        return keys
    }
}

struct PadDashboard: View {
    let content: PadDashboardContent
    let width: PadWidth
    /// A screen scrolls; a capture draws the whole height at once.
    var scrolls = true
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: content.language) }
    private var reading: MonitorContent { content.reading }
    @Environment(\.dynamicTypeSize) private var textSize
    /// Narrow, or text at an accessibility size: the identifier gets its own line and each tile the whole width, so a
    /// label wraps or shortens in a tile of its own rather than under its neighbour.
    private var stacked: Bool { width == .narrow || textSize.isAccessibilitySize }
    private var columns: [GridItem] {
        if textSize.isAccessibilitySize { return [GridItem(.flexible(), spacing: SlotTile.spacing)] }
        return [GridItem(.adaptive(minimum: SlotTile.minimumWidth * (width == .regular ? 2 : 1.5), maximum: SlotTile.maximumWidth),
                         spacing: SlotTile.spacing)]
    }

    var body: some View {
        Group {
            if scrolls { ScrollView { page } } else { page }
        }
        .background(Palette.surface.color)
        .foregroundStyle(Palette.text.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("monitor.accessibility"))
    }

    private var page: some View {
            VStack(alignment: .leading, spacing: 16) {
                header
                ForEach(content.notes, id: \.self) { note in
                    Text(note).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
                }
                Hairline()
                pool
                Text(text("monitor.footer")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(width.margin)
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// The Studio, by the name and identifier the viewer trusted, and the connection's state: one line when regular, two
    /// when narrow. One element for VoiceOver either way.
    @ViewBuilder private var header: some View {
        let name = HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "desktopcomputer").accessibilityHidden(true)
            Text(reading.studioName).typeStyle(.title).fixedSize(horizontal: false, vertical: true)
        }
        let identifier = Text(reading.studioID).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
        let studio = Group {
            if stacked {
                VStack(alignment: .leading, spacing: 2) { name; identifier }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) { name; identifier }
            }
        }
        let state = HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(reading.connected ? Palette.text.color : Palette.attention.color)
                .accessibilityHidden(true)
            Text(content.state).typeStyle(.body).fixedSize(horizontal: false, vertical: true)
        }
        Group {
            if !stacked {
                HStack(alignment: .firstTextBaseline, spacing: 16) { studio; Spacer(minLength: 16); state }
            } else {
                VStack(alignment: .leading, spacing: 6) { studio; state }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.spokenStudio)
    }
    private var symbol: String {
        reading.connected ? "checkmark.circle" : reading.stateKey == "monitor.state.lastKnown" ? "clock.arrow.circlepath" : "exclamationmark.triangle"
    }

    private var pool: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ResourceText.pool("numbered", language: content.language)).typeStyle(.title)
                if let note = content.poolNote {
                    Text(note).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            if reading.slotsUnknown {
                Label(text("monitor.slots.unknown"), systemImage: "questionmark.circle").typeStyle(.body)
                    .foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: SlotTile.spacing) {
                    ForEach(reading.tiles) { tile in
                        SlotTile(content: tile, help: tile.spoken, language: content.language).accessibilityLabel(tile.spoken)
                    }
                }
            }
        }
    }
}

/// The iPad's one reading session, over its setup: a dashboard while the selected Studio is ready, setup otherwise.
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

/// The dashboard over its session, in the iPad's navigation, with setup a sheet away.
struct PadRootView: View {
    @ObservedObject var session: PadMonitorSession
    var body: some View {
        NavigationStack {
            Group {
                if let model = session.model {
                    PadDashboardScreen(model: model, fixture: session.fixture,
                                       onSetup: session.setup == nil ? nil : { session.showingSetup = true })
                } else if let setup = session.setup {
                    MonitorSetupWindow(setup: setup, done: nil, ready: session.rebuild)
                }
            }
            .navigationTitle(PreviewStrings.text("monitor.title", language: PadLanguage.current))
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $session.showingSetup) {
            if let setup = session.setup {
                MonitorSetupWindow(setup: setup, done: { session.showingSetup = false }, ready: session.rebuild)
            }
        }
    }
}

/// The dashboard for one model, laid out by the width it is given.
struct PadDashboardScreen: View {
    @ObservedObject var model: MonitorModel
    let fixture: Bool
    var onSetup: (() -> Void)?
    var body: some View {
        GeometryReader { proxy in
            PadDashboard(content: PadDashboardContent(model.content, language: PadLanguage.current, fixture: fixture),
                         width: PadWidth(proxy.size.width))
        }
        .toolbar {
            if let onSetup {
                Button(action: onSetup) { Image(systemName: "gearshape") }
                    .accessibilityLabel(PreviewStrings.text("monitor.setup.open", language: PadLanguage.current))
            }
        }
    }
}

// MARK: - Fixture route

/// `--monitor-fixture current|lastKnown|refused`: the dashboard over an in-process Studio that answers as the fixture says.
/// It is the app-hosted route a simulator capture and a first look use: nothing leaves the process, and the dashboard says
/// it is presentation data. The Studio and its slots are invented.
enum PadFixture: String, CaseIterable {
    /// Connected: one slot held by a labelled build, three free.
    case current
    /// The same reading, last known after the Studio stopped answering.
    case lastKnown
    /// The Studio's owner removed this viewer.
    case refused

    static let studio = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0089-4000-8000-000000000001")!, name: "Fixture Studio")
    static let trust = MonitorTestTrust(studio: studio, viewer: UUID(uuidString: "5A1D0C0E-0089-4000-8000-000000000002")!,
                                        credential: "signalbox-viewer-v1.fixture-0089-not-a-secret-fixture-0089")
    static let life = UUID(uuidString: "5A1D0C0E-0089-4000-8000-0000000000A1")!

    /// The reading the fixture Studio publishes.
    static var snapshot: MonitorSnapshot {
        let slots = [MonitorSlot(id: "1", state: "held", label: "fixture build", ageSeconds: 312),
                     MonitorSlot(id: "2", state: "free", label: nil, ageSeconds: nil),
                     MonitorSlot(id: "3", state: "free", label: nil, ageSeconds: nil),
                     MonitorSlot(id: "4", state: "free", label: nil, ageSeconds: nil)]
        return MonitorSnapshot(version: MonitorWire.version, studio: studio, generation: life, revision: 1,
                               numbered: MonitorPool(id: "build", state: "current", ageSeconds: nil, capacity: 4, slots: slots, truncated: false))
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

/// A still of the dashboard at one width, drawn by SwiftUI as the screen draws it. The height is what the content takes.
@MainActor enum PadCapture {
    static func png(_ content: PadDashboardContent, width: CGFloat, appearance: CaptureAppearance = .unspecified,
                    size: DynamicTypeSize = .large) throws -> (data: Data, height: CGFloat) {
        let view = PadDashboard(content: content, width: PadWidth(width), scrolls: false)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.colorScheme, appearance == .dark ? .dark : .light)
            .environment(\.dynamicTypeSize, size)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        renderer.scale = 1
        // Catalogue colours resolve in the current traits, not the view's colour scheme: draw in the one asked for.
        var drawn: UIImage?
        UITraitCollection(userInterfaceStyle: appearance == .dark ? .dark : .light).performAsCurrent { drawn = renderer.uiImage }
        guard let image = drawn, let data = image.pngData() else { throw PreviewError.renderingFailed }
        return (data, image.size.height)
    }
}
