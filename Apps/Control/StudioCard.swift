import AppKit
import SwiftUI

struct StudioCard: View {
    let content: CardContent
    var language = "en"
    /// A window scrolls its inspector; a render has no scroll view and caps its rows.
    var scrolling = false
    init(presentation: FixturePresentation, language: String = "en") {
        self.init(content: presentation.content, language: language)
    }
    init(content: CardContent, language: String = "en", scrolling: Bool = false) {
        self.content = content; self.language = language; self.scrolling = scrolling
    }
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                HStack(spacing: 10) {
                    Image("SignalboxLogo").resizable().scaledToFit()
                        .frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                    Text(text("Signalbox")).font(.title2.weight(.semibold))
                }
                Spacer()
                Label(text(content.headerKey), systemImage: content.headerSymbol).foregroundStyle(Palette.secondaryText.color)
            }
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(text(content.destination == .queues && content.queues != nil ? "queues.title" : "Overview")).font(.headline)
                Spacer()
                // Each source's own state and age, beside the headline so the card below keeps all its room.
                if let ages = content.freshness, !ages.isEmpty { FreshnessStrip(ages: ages, language: language) }
            }
            if content.destination == .queues, let queues = content.queues {
                QueuesView(content: queues, language: language, scrolling: scrolling)
            } else if content.destination == .overview, let resources = content.resources {
                HStack(alignment: .top, spacing: 24) {
                    // A physical device sits beneath the host that observed it, apart from the pools beside it.
                    if let devices = content.devices {
                        VStack(alignment: .leading, spacing: 12) {
                            overview
                            PhysicalDeviceRows(content: devices, language: language, scrolling: scrolling,
                                               renderHeight: PhysicalDeviceRows.renderHeight(hostLines: hostLines))
                        }.frame(width: 440, alignment: .top)
                    } else {
                        overview.frame(width: 440, alignment: .top)
                    }
                    ResourceRows(content: resources, language: language, scrolling: scrolling)
                }
            } else if let link = content.link {
                HStack(alignment: .top, spacing: 24) {
                    overview.frame(width: 440, alignment: .top)
                    LinkPanel(content: link, language: language)
                }
            } else if let pairing = content.pairing {
                HStack(alignment: .top, spacing: 24) {
                    overview.frame(width: 440, alignment: .top)
                    PairingView(content: pairing, language: language)
                }
            } else if let workers = content.workers {
                HStack(alignment: .top, spacing: 24) {
                    overview.frame(width: 440, alignment: .top)
                    WorkersPanel(content: workers, language: language)
                }
            } else if let transfer = content.transfer {
                HStack(alignment: .top, spacing: 24) {
                    overview.frame(width: 440, alignment: .top)
                    TransferPanel(content: transfer, language: language)
                }
            } else if let partition = content.partition {
                HStack(alignment: .top, spacing: 24) {
                    overview.frame(width: 440, alignment: .top)
                    PartitionPanel(content: partition, language: language)
                }
            } else if let gate = content.gate {
                HStack(alignment: .top, spacing: 24) {
                    overview.frame(width: 440, alignment: .top)
                    GatePanel(content: gate, language: language)
                }
            } else if let inspector = content.inspector {
                HStack(alignment: .top, spacing: 24) {
                    overview.frame(width: 440, alignment: .top)
                    JobIdentityView(content: inspector, language: language, scrolling: scrolling)
                }
            } else {
                overview
            }
            Text(text(content.footerKey)).font(.caption).foregroundStyle(Palette.secondaryText.color)
            Spacer()
        }
        .padding(24)
        .frame(width: 1100, height: 760)
        // The surface and the text written on it come from one palette, whichever panel the card shows.
        .foregroundStyle(Palette.text.color)
        .background(Palette.surface.color)
        .accessibilityLabel(text(content.accessibilityKey))
    }
    /// The lines the host card shows beyond its shortest form. In a render the devices beneath it have that much less room.
    private var hostLines: Int {
        (content.jobCount != nil ? 1 : 0) + (content.ageSeconds != nil ? 1 : 0) + max(0, content.serviceNotes.count - 1)
            + (content.inspector == nil ? min(8, content.jobLabels.count) : 0)
    }
    private var overview: some View {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Label(text("Mac Studio"), systemImage: "desktopcomputer").font(.title3.weight(.semibold))
                    Spacer()
                    Text(text("Controller")).foregroundStyle(Palette.secondaryText.color)
                }
                Divider()
                HStack(spacing: 12) {
                    Image(systemName: content.symbol).font(.title3).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(text(content.detailKey)).font(.system(size: 14, weight: .medium))
                        Text(text(content.noteKey)).font(.caption).foregroundStyle(Palette.secondaryText.color)
                    }
                    Spacer()
                    Text(text(content.statusKey)).font(.callout.weight(.medium))
                }.frame(minHeight: 48).accessibilityElement(children: .combine)
                if let count = content.jobCount {
                    Text(PreviewStrings.jobs(count, language: language)).font(.caption).monospacedDigit().foregroundStyle(Palette.secondaryText.color)
                }
                // Lease labels are display data from the source, shown verbatim and never executed.
                if content.inspector == nil {
                    ForEach(Array(content.jobLabels.prefix(8).enumerated()), id: \.offset) { _, label in
                        Text(verbatim: label).font(.caption).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
                    }
                }
                if let age = content.ageSeconds {
                    Text(PreviewStrings.age(age, language: language)).font(.caption).monospacedDigit().foregroundStyle(Palette.secondaryText.color)
                }
                ForEach(content.serviceNotes, id: \.self) { key in
                    Text(text(key)).font(.caption).foregroundStyle(Palette.secondaryText.color)
                }
            }
            .padding(20)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.hairline.color, lineWidth: 0.5))
    }
}

// Each observed source's own state and age (S-15): one short label a source, in the service's own
// order. Only `current` reads as current; a source gone unread says so and says for how long, and
// one whose age cannot be told shows no age rather than a made-up one.
struct FreshnessStrip: View {
    let ages: [SourceAge]
    var language = "en"
    static let sources: Set<String> = [SourceAge.studio, SourceAge.pools, SourceAge.queues, SourceAge.devices]
    static let states: Set<String> = [SourceAge.current, SourceAge.stale, SourceAge.unavailable, SourceAge.unknown]

    /// A source or state this app has a word for reads by that word; any other is shown as itself.
    static func label(_ age: SourceAge, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        let source = sources.contains(age.source) ? text("freshness.source." + age.source) : age.source
        let state = states.contains(age.state) ? text("freshness.state." + age.state) : age.state
        guard let seconds = age.ageSeconds else {
            return String(format: text("freshness.label"), locale: Locale(identifier: language), source, state)
        }
        return String(format: text("freshness.label.aged"), locale: Locale(identifier: language), source, state, ResourceText.age(seconds, language: language))
    }
    /// The same label in full, as it is spoken: "last read 40 s ago" where the strip has room only for "40 s ago".
    static func spoken(_ age: SourceAge, language: String = "en") -> String {
        guard let seconds = age.ageSeconds, sources.contains(age.source), states.contains(age.state) else { return label(age, language: language) }
        return String(format: PreviewStrings.text("freshness.label.spoken", language: language), locale: Locale(identifier: language),
                      PreviewStrings.text("freshness.source." + age.source, language: language),
                      PreviewStrings.text("freshness.state." + age.state, language: language), ResourceText.age(seconds, language: language))
    }
    /// The whole strip in words: how many sources, then each one in full.
    static func summary(_ ages: [SourceAge], language: String = "en") -> String {
        ([ResourceText.count("freshness.sources", ages.count, language: language)] + ages.map { spoken($0, language: language) }).joined(separator: ", ")
    }
    static func symbol(_ state: String) -> String {
        switch state {
        case SourceAge.current: "checkmark.circle"
        case SourceAge.stale: "clock.badge.exclamationmark"
        case SourceAge.unavailable: "exclamationmark.triangle"
        default: "questionmark.circle"
        }
    }
    /// The palette role a source's state is drawn in: current is quiet, stale is the stale role, and a source
    /// that could not be read, or whose state is not one of ours, asks for attention.
    static func role(_ state: String) -> Palette {
        switch state {
        case SourceAge.current: .secondaryText
        case SourceAge.stale: .stale
        default: .attention
        }
    }
    var body: some View {
        HStack(spacing: 14) {
            ForEach(ages) { age in
                Label(Self.label(age, language: language), systemImage: Self.symbol(age.state))
                    // A long language shrinks a little before any age is cut short.
                    .font(.caption2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(Self.role(age.state).color)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.summary(ages, language: language))
    }
}

// The Worker link beside the Studio card (S-23): whether this Mac is listening and on which port,
// its own identity, one machine card per paired Worker and one row per pairing request. It renders
// `LinkPanelContent`, which is also what a state-file capture exports, so a picture and its JSON
// cannot disagree. Read from a state file, it says how old the file is and never shows an old one as live.
struct LinkPanel: View {
    let content: LinkPanelContent
    var language = "en"
    static let renderedRowLimit = 3
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private var link: LinkSnapshot { content.link }
    /// Requests and refusals: every pairing row that is not an approved Worker, which has a card instead.
    var requests: [PairingContent.Row] { link.pairing.workers.filter { $0.state != "approved" } }

    static func listenerKey(_ link: LinkSnapshot) -> String {
        switch link.state {
        case "listening": "link.live.listening"
        case "starting": "link.live.starting"
        case "stopped": "link.live.stopped"
        case "stale": "link.export.stale"
        default: link.error == "notListening" ? "link.live.error.notListening" : "link.live.setup"
        }
    }
    /// Where the listener is, or that there is none. A port is a name, not a quantity: its digits are never grouped.
    static func listener(_ link: LinkSnapshot, language: String = "en") -> String {
        String(format: PreviewStrings.text(listenerKey(link), language: language), String(link.port))
    }
    /// Why no port is open, when the listener line does not already say: the start failure's own message.
    static func errorKey(_ link: LinkSnapshot) -> String? {
        guard link.state == "setup", let error = link.error, error != "notListening" else { return nil }
        return "link.error." + error
    }
    static func age(_ seconds: Int, language: String = "en") -> String {
        String(format: PreviewStrings.text("link.export.age", language: language), locale: Locale(identifier: language), seconds)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text("link.live.title")).font(.headline)
            Label(Self.listener(link, language: language),
                  systemImage: link.state == "listening" ? "antenna.radiowaves.left.and.right" : "exclamationmark.triangle")
                .font(.caption).monospacedDigit().foregroundStyle(link.state == "listening" ? Color.secondary : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            if let key = Self.errorKey(link) {
                Text(text(key)).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let age = content.exportAgeSeconds {
                Text(Self.age(age, language: language)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            LinkIdentityRow(identity: link.identity, language: language)
            if link.pairing.storeUnreadable {
                Label(text("pairing.store.unreadable"), systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
            Text(text("worker.title")).font(.subheadline.weight(.semibold))
            if link.workers.workers.isEmpty { Text(text("link.live.workers.empty")).font(.caption).foregroundStyle(.secondary) }
            ForEach(Array(link.workers.workers.prefix(Self.renderedRowLimit))) { row in
                WorkerCard(row: row, language: language)
            }
            if !requests.isEmpty {
                Text(text("link.live.requests")).font(.subheadline.weight(.semibold))
                ForEach(Array(requests.prefix(Self.renderedRowLimit))) { worker in
                    WorkerPairingRow(worker: worker, language: language)
                }
            }
            ForEach(Array(link.pairing.events.suffix(Self.renderedRowLimit).enumerated()), id: \.offset) { _, event in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: event.outcome == "accepted" ? "checkmark.circle" : "xmark.octagon")
                        .foregroundStyle(event.outcome == "accepted" ? .green : .red).accessibilityHidden(true)
                    // A caller refused before it named a Worker has no name to show.
                    if !event.host.isEmpty { Text(verbatim: event.host).monospaced() }
                    Text(text(event.messageKey)).lineLimit(1)
                }.font(.caption2).accessibilityElement(children: .combine)
            }
            Text(text("link.live.note")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("link.live.title"))
    }
}

private extension CaptureAppearance {
    var colorScheme: ColorScheme { self == .dark ? .dark : .light }
    var drawing: NSAppearance { NSAppearance(named: self == .dark ? .darkAqua : .aqua)! }
}

@MainActor enum NativeCapture {
    static func png(_ presentation: FixturePresentation, language: String = "en",
                    appearance: CaptureAppearance = .unspecified) throws -> Data {
        try png(presentation.content, language: language, appearance: appearance)
    }
    /// SwiftUI styles follow the colour scheme in the environment. An AppKit colour or a catalog image may follow
    /// the current drawing appearance instead, which is this Mac's own setting unless it is named. A capture names
    /// both, for the render and for the encoding, so a surface can never be drawn for one and its text for the other.
    ///
    /// A capture is one still: `point` and `changes` say which still of a motion it is (S-29). Left out, it is the
    /// final frame, which is what a view that reads neither draws in any case.
    static func png(_ content: CardContent, language: String = "en", appearance: CaptureAppearance = .unspecified,
                    point: MotionPoint = .rest, changes: PoolMotion.Changes = .none) throws -> Data {
        try render(StudioCard(content: content, language: language).environment(\.motionPoint, point).environment(\.poolChanges, changes),
                   appearance: appearance)
    }
    /// The card drawn once at each of `points`, side by side in that order, each frame labelled with its point
    /// in a band above it. Every frame is the whole card: the strip is as many cards wide as it has points.
    static func strip(_ content: CardContent, language: String = "en", appearance: CaptureAppearance = .unspecified,
                      points: [MotionPoint], changes: PoolMotion.Changes = .none) throws -> Data {
        try render(MotionStrip(points: points, changes: changes) { StudioCard(content: content, language: language) }, appearance: appearance)
    }
    private static func render(_ view: some View, appearance: CaptureAppearance) throws -> Data {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, appearance.colorScheme))
        renderer.scale = 1
        var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        appearance.drawing.performAsCurrentDrawingAppearance { encoded = Result { try encode(renderer.nsImage) } }
        return try encoded.get()
    }
    /// The picture every `write` below makes: no capture leaves the appearance it was asked for out, nor the
    /// point of a motion it was asked for. With `--motion-strip` it is that many frames, the last at the point.
    private static func picture(_ content: CardContent, for options: PreviewOptions, changes: PoolMotion.Changes = .none) throws -> Data {
        guard let frames = options.motionStrip else {
            return try png(content, appearance: options.appearance, point: options.motionPoint, changes: changes)
        }
        return try strip(content, appearance: options.appearance, points: PoolMotion.points(to: options.motionPoint, frames: frames), changes: changes)
    }
    static func encode(_ image: NSImage?) throws -> Data {
        guard let image,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            throw PreviewError.renderingFailed
        }
        return data
    }
    /// A capture of the service route: the card exactly as the window renders it, or its inspector JSON.
    /// With `--motion-elapsed` it is the service as that many seconds later would find it. With `--motion-from`
    /// the pools it shows are compared with that earlier report, for the picture and for `motion-json`.
    static func write(_ options: PreviewOptions, service read: ConnectionState?) throws {
        guard let destination = options.capture, let read else { return }
        let state = PoolMotion.elapsed(read, seconds: options.motionPoint.elapsed)
        let content = CardContent.service(state).showing(options.destination)
        let changes = try options.motionFrom.map { PoolMotion.changes(from: try PoolMotion.reading($0), to: content.resources) } ?? .none
        let data: Data
        if options.captureFormat == .motionJSON {
            data = try PoolMotion.Export(changes, point: options.motionPoint, frames: options.motionStrip).json()
        } else if options.captureFormat == .devicesJSON {
            // The physical devices as the overview shows them beneath the host, whichever part is in front.
            data = try (content.devices ?? .notObserved).json()
        } else if options.captureFormat == .inspectorJSON {
            // The export is the view model of the destination the picture would show.
            if content.destination == .queues, let queues = content.queues {
                data = try queues.json()
            } else if content.destination == .overview, let resources = content.resources {
                data = try resources.json()
            } else {
                guard let inspector = content.inspector else { throw PreviewError.invalidArguments }
                data = try inspector.json()
            }
        } else {
            data = try picture(content, for: options, changes: changes)
        }
        try emit(data, to: destination)
    }
    private static func emit(_ data: Data, to destination: URL) throws {
        if destination.path == "/dev/stdout" || destination.path == "/dev/fd/3" {
            let output = destination.path == "/dev/fd/3" ? FileHandle(fileDescriptor: 3) : .standardOutput
            try output.write(contentsOf: data)
        } else {
            try data.write(to: destination, options: .atomic)
        }
    }
    /// A capture of a link state file: the Studio card this process read beside the link panel the
    /// file backs, or that panel's JSON with the file's age and whether it is too old to be live.
    static func write(_ options: PreviewOptions, link panel: LinkPanelContent, studio: ConnectionState) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try panel.json() : try picture(CardContent.linkState(panel, studio: studio), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a freshness replay: the service card as the journal's own clock finds it, or the
    /// replay's report with each source's state and age and what became of every line.
    static func write(_ options: PreviewOptions, freshness: FreshnessReplay.Result) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try freshness.report.json() : try picture(CardContent.freshnessReplay(freshness).showing(options.destination), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a pairing replay: the card with the pairing panel, or the panel's JSON.
    static func write(_ options: PreviewOptions, pairing: PairingContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try pairing.json() : try picture(CardContent.pairing(pairing), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a readiness replay: the card with the Worker machine cards, or their JSON.
    static func write(_ options: PreviewOptions, workers: WorkerContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try workers.json() : try picture(CardContent.workers(workers), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a transfer fixture: the card with the transfer detail, or its JSON.
    static func write(_ options: PreviewOptions, transfer: TransferContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try transfer.json() : try picture(CardContent.transfer(transfer), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a partition fixture: the card with the partition rows, or their JSON.
    static func write(_ options: PreviewOptions, partition: PartitionContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try partition.json() : try picture(CardContent.partition(partition), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a gate replay: the card with the gate detail, or its JSON.
    static func write(_ options: PreviewOptions, gate: GateContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try gate.json() : try picture(CardContent.gate(gate), for: options)
        try emit(data, to: destination)
    }
    static func write(_ options: PreviewOptions, live: StudioState? = nil) throws {
        guard let destination = options.capture else { return }
        let data: Data
        if options.captureFormat == .inspectorJSON {
            guard let live else { throw PreviewError.invalidArguments }
            data = try JobInspectorContent(live.identities, lastKnown: live.identitiesAreLastKnown).json()
        } else {
            data = try picture(live.map(CardContent.live) ?? FixturePresentation(options.fixture).content, for: options)
        }
        try emit(data, to: destination)
    }
}
