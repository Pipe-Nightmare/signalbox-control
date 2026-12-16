import AppKit
import SignalboxCore
import SwiftUI

// The Mac's remote window (S-83). It names the Studio this viewer was configured to read, by its name and the
// start of its identifier, says whether that Studio is connected or why not, and draws the Studio's published
// numbered slots with the local window's own tiles. Without a reading, or with a reading that publishes no
// numbered pool, the slots read as unknown, in words and a symbol; nothing is drawn as free or idle. The window
// is dark first, as every window of this app is, and lays out as the local window does: the tiles wrap from
// the window's minimum width, and a tile grows no wider than the local window lets one grow.
//
// The model (`MonitorModel`, with the client since S-89) has one refresh session, the remote client's, recovering through `MonitorRecovery` (S-85): after a lost
// connection it shows the last reading last known with its age, backs off, and takes a fresh whole snapshot on reconnect;
// a failure retrying cannot mend says that retrying has stopped and shows no reading. Under the slots the Studio's runners
// and resource waits stand apart, as the local window draws them (S-88, `MonitorQueueView`). The menu-bar meter reads the same session (S-86, `MenuBarFeed`),
// which the app starts, so closing this window leaves it reading. A viewer with its own trust storage (S-84) reaches its setup from the header, and a refusal says
// that the Studio's owner has not approved this viewer or has removed its access.
//
// Below the slots the window lists the Studio's published jobs (S-87, `MonitorJobDetail.swift`). Selecting one opens the
// result the Studio recorded for it beside the list; selecting it again closes it. A selected job the Studio no longer
// publishes says so, and nothing else is opened in its place.

struct MacMonitorView: View {
    let content: MonitorContent
    var language = "en"
    /// Opens the viewer's setup (S-84). Nil on the test-trust route, which has no setup to open.
    var onSetup: (() -> Void)? = nil
    /// Whether the header offers setup. A capture of a viewer with setup draws the control without an action.
    var offersSetup = false
    /// The published job whose result is open (S-87), by its key.
    var selectedJob: String? = nil
    var onSelectJob: ((String?) -> Void)? = nil
    /// A window scrolls its queues; a capture caps their rows.
    var scrolling = false
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            if content.stateKey == MonitorFailure.refused.key {
                Text(text("monitor.refused.detail")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if content.retryStopped {
                Text(text("monitor.retry.stopped")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(Palette.hairline.color)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(ResourceText.pool("numbered", language: language)).typeStyle(.title)
                    if let note = poolNote { Text(note).typeStyle(.body).foregroundStyle(Palette.secondaryText.color) }
                }
                if content.slotsUnknown { unknown } else { tiles }
            }
            Divider().overlay(Palette.hairline.color)
            jobs
            Divider().overlay(Palette.hairline.color)
            MonitorQueueView(queues: content.queues, truncated: content.queuesTruncated, language: language, scrolling: scrolling)
            Spacer(minLength: 0)
            Text(text("monitor.footer")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
        }
        .padding(CardLayout.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.surface.color)
        .foregroundStyle(Palette.text.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("monitor.accessibility"))
    }

    /// The Studio by the name and identifier this viewer was configured with, and the connection's state.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "desktopcomputer").accessibilityHidden(true)
            Text(text("monitor.title")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            Text(content.studioName).typeStyle(.title)
            Text(content.studioID).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
            Spacer(minLength: 16)
            Image(systemName: content.connected ? "checkmark.circle" : content.stateKey == "monitor.state.lastKnown" ? "clock.arrow.circlepath" : "exclamationmark.triangle")
                .foregroundStyle(content.connected ? Palette.text.color : Palette.attention.color).accessibilityHidden(true)
            Text(text(content.stateKey)).typeStyle(.body)
            if onSetup != nil || offersSetup {
                Button { onSetup?() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.plain)
                    .help(text("monitor.setup.open"))
                    .accessibilityLabel(text("monitor.setup.open"))
            }
        }
        .accessibilityElement(children: onSetup != nil || offersSetup ? .contain : .combine)
    }

    /// What the pool's line says beside its name when its slots are not current.
    private var poolNote: String? {
        switch content.poolState {
        case "lastKnown":
            return content.poolAgeSeconds.map { String(format: text("pools.lastKnown"), ResourceText.age($0, language: language)) }
                ?? text("freshness.lastKnown.undated")
        case "unknown": return text("monitor.slots.notCurrent")
        default: return nil
        }
    }

    /// The published jobs and, beside them, the selected one's recorded result (S-87).
    private var jobs: some View {
        HStack(alignment: .top, spacing: 20) {
            MonitorJobList(content: content, selected: selectedJob, onSelect: onSelectJob, language: language)
                .frame(maxWidth: selectedJob == nil ? .infinity : 380, alignment: .topLeading)
            if let id = selectedJob {
                Divider().overlay(Palette.hairline.color)
                if let detail = Self.detail(content, job: id) {
                    MonitorJobDetail(content: detail, language: language)
                } else {
                    Text(text("monitor.job.gone")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    /// The detail of the selected job as this reading publishes it, or nil when it publishes no such job.
    static func detail(_ content: MonitorContent, job id: String?) -> MonitorJobDetailContent? {
        content.job(id).map {
            MonitorJobDetailContent($0, studioName: content.studioName, studioID: content.studioID,
                                    resultsPublished: content.resultsPublished, lastKnown: content.jobsLastKnown)
        }
    }

    private var unknown: some View {
        HStack(spacing: 8) {
            Image(systemName: "questionmark.circle").accessibilityHidden(true)
            Text(text("monitor.slots.unknown")).typeStyle(.body)
        }
        .foregroundStyle(Palette.secondaryText.color)
        .accessibilityElement(children: .combine)
    }

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: SlotTile.minimumWidth, maximum: SlotTile.maximumWidth), spacing: SlotTile.spacing)],
                  alignment: .leading, spacing: SlotTile.spacing) {
            ForEach(content.tiles) { tile in
                SlotTile(content: tile, help: tile.spoken, language: language).accessibilityLabel(tile.spoken)
            }
        }
    }
}

/// The remote window, refreshed by the app's one session.
struct MacMonitorWindow: View {
    @ObservedObject var model: MonitorModel
    var onSetup: (() -> Void)? = nil
    @State private var selectedJob: String?
    var body: some View {
        MacMonitorView(content: model.content, onSetup: onSetup, selectedJob: selectedJob, onSelectJob: { selectedJob = $0 }, scrolling: true)
            .frame(minWidth: WindowLayout.minimum.size.width, minHeight: WindowLayout.minimum.size.height)
            .navigationTitle(PreviewStrings.text("monitor.title"))
            .onAppear { model.start() }
    }
}

/// A headless capture of the remote window: one read, one still, written where the launcher points it.
@MainActor enum MonitorCapture {
    /// A capture with the Studio's queues (S-88) is drawn taller than the standard still, so the slots, the jobs (S-87), the
    /// runners and the waits all fit whole; one without queues keeps the standard size.
    static let queuesSize = CaptureSize(width: 1100, height: 1240)
    static func png(_ content: MonitorContent, language: String = "en", appearance: CaptureAppearance = .unspecified,
                    size given: CaptureSize? = nil, offersSetup: Bool = false, selectedJob: String? = nil) throws -> Data {
        let size = given ?? (content.queues == nil ? .standard : queuesSize)
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let drawing = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)!
        let view = MacMonitorView(content: content, language: language, offersSetup: offersSetup, selectedJob: selectedJob)
            .frame(width: size.size.width, height: size.size.height)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        drawing.performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
        return try encoded.get()
    }
    /// Blocks the launching thread for one read, off the main actor, as the service capture does.
    static func readOnce(_ client: MonitorClient) -> MonitorConnection {
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached { box.connection = await client.read(); done.signal() }
        done.wait()
        return box.connection
    }
    private final class Box: @unchecked Sendable { var connection = MonitorConnection.connecting }
    /// What the picture shows, in words: the Studio as configured, the connection's state and each tile's own text, so a
    /// capture can be compared with what the service was given. A frame of a sequence (S-85) also names itself, the
    /// pool's age and whether the session is still retrying. The queues (S-88) are said per runner and per wait: identity,
    /// state, age and what each line of the picture says, spoken as VoiceOver speaks it.
    /// With jobs published (S-87) it lists each job's key, title and result, and a selected job's detail as drawn.
    static func summary(_ content: MonitorContent, frame: String? = nil, selectedJob: String? = nil) throws -> Data {
        struct Tile: Encodable { let id: String; let state: String; let title: String?; let status: String?; let spoken: String }
        struct Job: Encodable { let id: String; let title: String; let provenance: String; let run: String?; let candidateTree: String?; let result: String; let spoken: String }
        struct Claim: Encodable { let claim: String; let state: String }
        struct Share: Encodable { let host: String; let state: String; let partitions: Int; let complete: Int; let executed: Int; let failed: Int; let skipped: Int }
        struct Detail: Encodable {
            let job: String; let published: Bool; let result: String?; let resultText: String?; let recordedBy: String?; let run: String?
            let candidateTree: String?; let verdict: String?; let claims: [Claim]?; let shares: [Share]?; let notices: [String]?; let spoken: String
        }
        struct Runner: Encodable {
            let owner: String; let state: String; let runner: String?; let version: String?; let ageSeconds: Int?; let lastKnown: Bool
            let batch: String?; let gateSlots: [String]?; let waiting: [String]?; let held: [String]?; let lastRed: String?
            let prose: String?; let spoken: String
        }
        struct Wait: Encodable { let lane: String; let pool: String; let state: String; let ageSeconds: Int?; let spoken: String }
        struct Drawn: Encodable {
            let studio: String; let studioID: String; let state: String; let pool: String?; let slotsUnknown: Bool; let tiles: [Tile]
            let frame: String?; let poolAgeSeconds: Int?; let retrying: Bool?
            let jobsUnknown: Bool; let jobsLastKnown: Bool?; let jobs: [Job]?; let detail: Detail?
            let queuesUnknown: Bool; let runners: [Runner]?; let waits: [Wait]?; let waitsState: String?
        }
        let jobs = content.jobs?.map { job -> Job in
            let row = MonitorJobDetailContent.row(job)
            return Job(id: job.id, title: JobRowView.title(row), provenance: job.provenance, run: job.run, candidateTree: job.candidateTree,
                       result: MonitorJobDetailContent.resultKey(job, resultsPublished: content.resultsPublished),
                       spoken: MonitorJobList.spoken(job, resultsPublished: content.resultsPublished))
        }
        let detail = selectedJob.map { id -> Detail in
            guard let shown = MacMonitorView.detail(content, job: id) else {
                return Detail(job: id, published: false, result: nil, resultText: nil, recordedBy: nil, run: nil, candidateTree: nil, verdict: nil,
                              claims: nil, shares: nil, notices: nil, spoken: PreviewStrings.text("monitor.job.gone"))
            }
            let proof = shown.showsProof ? shown.job.result : nil
            return Detail(job: id, published: true, result: shown.resultKey, resultText: PreviewStrings.text(shown.resultKey),
                          recordedBy: proof.map { _ in String(format: PreviewStrings.text("monitor.result.recordedBy"), shown.studioName, shown.studioID) },
                          run: proof?.run, candidateTree: proof?.candidateTree, verdict: proof?.verdict,
                          claims: proof.map { _ in shown.claims.map { Claim(claim: $0.key, state: $0.state) } },
                          shares: proof.map { _ in shown.shares.map {
                              Share(host: $0.share.host, state: $0.share.state, partitions: $0.share.partitions, complete: $0.share.complete,
                                    executed: $0.share.executed, failed: $0.share.failed, skipped: $0.share.skipped)
                          } },
                          notices: proof.map { _ in shown.notices.map(\.code) }, spoken: shown.spoken())
        }
        let queues = content.queues
        let runners = queues?.merge.map { queue in
            Runner(owner: queue.owner, state: queue.state, runner: queue.runnerState, version: queue.runnerVersion, ageSeconds: queue.ageSeconds,
                   lastKnown: queue.lastKnown, batch: QueuesView.batchLine(queue), gateSlots: queue.heldPlaces,
                   waiting: queue.waiting, held: queue.held?.map { $0.branch + " < " + $0.behind },
                   lastRed: QueuesView.lastRedLines(queue)?.spoken.joined(separator: " · "), prose: QueuesView.proseLine(queue)?.text,
                   spoken: QueuesView.accessibilityText(queue))
        }
        let waits = queues?.waits.map { Wait(lane: $0.lane, pool: $0.pool, state: $0.state, ageSeconds: $0.ageSeconds, spoken: QueuesView.accessibilityText($0)) }
        let drawn = Drawn(studio: content.studioName, studioID: content.studioID, state: PreviewStrings.text(content.stateKey),
                          pool: content.poolState, slotsUnknown: content.slotsUnknown,
                          tiles: content.tiles.map { Tile(id: $0.id, state: $0.state.rawValue, title: $0.title, status: $0.status, spoken: $0.spoken) },
                          frame: frame, poolAgeSeconds: frame == nil ? nil : content.poolAgeSeconds, retrying: frame == nil ? nil : !content.retryStopped,
                          jobsUnknown: content.jobs == nil, jobsLastKnown: content.jobs == nil ? nil : content.jobsLastKnown, jobs: jobs, detail: detail,
                          queuesUnknown: queues == nil, runners: runners, waits: waits,
                          waitsState: queues.map { SourceState.waits($0)?.words() ?? $0.resourceState })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(drawn)
    }
    /// Writes the picture to the destination: standard output, one of the launcher's inherited descriptors, or a file.
    static func write(_ data: Data, to destination: URL) throws {
        if destination.path == "/dev/stdout" { try FileHandle.standardOutput.write(contentsOf: data) }
        else if destination.path.hasPrefix("/dev/fd/"), let descriptor = Int32(destination.lastPathComponent), descriptor >= 3 {
            try FileHandle(fileDescriptor: descriptor).write(contentsOf: data)
        }
        else { try data.write(to: destination, options: .atomic) }
    }
    /// `--capture-frames` (S-85): one recovering session drawn once per line read from `lines`, the line naming the frame.
    /// Each frame takes one read through recovery, or none once retry has stopped, then goes to the next descriptor from 3,
    /// and its words to standard output. Returns how many frames were drawn: fewer than asked when the lines ran out.
    static func frames(_ client: MonitorClient, count: Int, appearance: CaptureAppearance = .unspecified,
                       clock: any MonotonicClock = SystemMonotonicClock(), lines: () -> String? = { readLine() },
                       picture: (Int) -> URL = { URL(fileURLWithPath: "/dev/fd/\(3 + $0)") },
                       words: (Data) throws -> Void = { try FileHandle.standardOutput.write(contentsOf: $0) }) throws -> Int {
        var recovery = MonitorRecovery()
        for index in 0..<count {
            guard let name = lines() else { return index }
            if let ticket = recovery.begin() { recovery.receive(readOnce(client), ticket: ticket, at: clock.nowNanoseconds()) }
            let content = MonitorContent(recovery.connection(at: clock.nowNanoseconds()), studio: client.trust.studio)
            try write(try png(content, appearance: appearance), to: picture(index))
            try words(try summary(content, frame: name) + Data("\n".utf8))
        }
        return count
    }
}

/// A viewer with its own trust storage (S-84): its setup and, while the selected Studio is ready, one refresh session reading
/// that Studio at the endpoint the viewer chose. A change of Studio ends the old session before the new one reads.
@MainActor final class MonitorViewerSession: ObservableObject {
    let setup: MonitorSetupModel
    @Published private(set) var model: MonitorModel?
    @Published var showingSetup = false
    private let transport: (MonitorEndpoint) -> any MonitorTransport
    init(setup: MonitorSetupModel, transport: @escaping (MonitorEndpoint) -> any MonitorTransport = { MonitorTCPTransport($0) }) {
        self.setup = setup; self.transport = transport
    }
    /// The client the selected Studio is read with, or nil while setup is not ready.
    var client: MonitorClient? {
        guard let trust = setup.trust, let endpoint = setup.selected?.endpoint else { return nil }
        return MonitorClient(trust: trust, transport: transport(endpoint))
    }
    /// Reads whatever setup now selects, and nothing while setup is not ready.
    func rebuild() {
        model?.stop()
        model = client.map { MonitorModel(client: $0) }
        model?.start()
        showingSetup = model == nil
    }

    /// `--monitor-viewer`: the setup restored from the store folder and its isolated Keychain, then the offered enrollment
    /// or the selection applied. With `--capture` it draws the setup, or one reading of the ready Studio, and exits.
    static func launch(_ launch: MonitorViewerLaunch) -> MonitorViewerSession {
        if launch.capture != nil { SystemLinkKeychain.refusePrompts() }
        guard let keychain = MonitorIsolatedKeychain.open(folder: launch.store) else {
            fputs("Monitor viewer store could not be opened\n", stderr); exit(2)
        }
        let setup = MonitorSetupModel(store: FileMonitorConfigurationStore(url: launch.store.appendingPathComponent("studios.json")),
                                      keychain: SystemMonitorKeychain(target: keychain))
        setup.restore()
        if let select = launch.select { setup.select(select) }
        if let enrollment = launch.enrollment {
            setup.offer(file: enrollment, endpoint: launch.endpoint)
            if launch.confirm { setup.confirm() }
        }
        let session = MonitorViewerSession(setup: setup)
        guard let destination = launch.capture else { session.rebuild(); return session }
        let picture: Data, drawn: Data
        do {
            // An offered enrollment shows the setup as it now stands; a ready Studio is read once; anything else is setup.
            if launch.enrollment == nil, let client = session.client {
                let content = MonitorContent(MonitorCapture.readOnce(client), studio: client.trust.studio)
                picture = try MonitorCapture.png(content, appearance: launch.appearance, offersSetup: true)
                drawn = try MonitorCapture.summary(content)
            } else {
                let content = MonitorSetupContent(setup.state, configuration: setup.configuration)
                picture = try MonitorSetupCapture.png(content, appearance: launch.appearance)
                drawn = try MonitorSetupCapture.summary(content)
            }
            try MonitorCapture.write(picture, to: destination)
            try (destination.path == "/dev/stdout" ? FileHandle.standardError : .standardOutput).write(contentsOf: drawn + Data("\n".utf8))
        } catch { fputs("Native capture failed\n", stderr); exit(1) }
        exit(0)
    }
}

/// The viewer's window: the remote window while a Studio is ready, with its setup a sheet away; the setup itself otherwise.
struct MonitorViewerWindow: View {
    @ObservedObject var session: MonitorViewerSession
    var body: some View {
        Group {
            if let model = session.model {
                MacMonitorWindow(model: model, onSetup: { session.showingSetup = true })
                    .sheet(isPresented: $session.showingSetup) {
                        MonitorSetupWindow(setup: session.setup, done: { session.showingSetup = false }, ready: session.rebuild)
                    }
            } else {
                MonitorSetupWindow(setup: session.setup, done: nil, ready: session.rebuild)
            }
        }
        .navigationTitle(PreviewStrings.text("monitor.title"))
    }
}
