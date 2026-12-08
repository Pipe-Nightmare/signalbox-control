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
                Label(text(content.headerKey), systemImage: content.headerSymbol).foregroundStyle(.secondary)
            }
            Text(text("Overview")).font(.headline)
            if let pairing = content.pairing {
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
            Text(text(content.footerKey)).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
        .frame(width: 1100, height: 760)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityLabel(text(content.accessibilityKey))
    }
    private var overview: some View {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Label(text("Mac Studio"), systemImage: "desktopcomputer").font(.title3.weight(.semibold))
                    Spacer()
                    Text(text("Controller")).foregroundStyle(.secondary)
                }
                Divider()
                HStack(spacing: 12) {
                    Image(systemName: content.symbol).font(.title3).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(text(content.detailKey)).font(.system(size: 14, weight: .medium))
                        Text(text(content.noteKey)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(text(content.statusKey)).font(.callout.weight(.medium))
                }.frame(minHeight: 48).accessibilityElement(children: .combine)
                if let count = content.jobCount {
                    Text(PreviewStrings.jobs(count, language: language)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                // Lease labels are display data from the source, shown verbatim and never executed.
                if content.inspector == nil {
                    ForEach(Array(content.jobLabels.prefix(8).enumerated()), id: \.offset) { _, label in
                        Text(verbatim: label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if let age = content.ageSeconds {
                    Text(PreviewStrings.age(age, language: language)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                ForEach(content.serviceNotes, id: \.self) { key in
                    Text(text(key)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.separator, lineWidth: 0.5))
    }
}

@MainActor enum NativeCapture {
    static func png(_ presentation: FixturePresentation, language: String = "en") throws -> Data {
        try png(presentation.content, language: language)
    }
    static func png(_ content: CardContent, language: String = "en") throws -> Data {
        let renderer = ImageRenderer(content: StudioCard(content: content, language: language))
        renderer.scale = 1
        return try encode(renderer.nsImage)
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
    static func write(_ options: PreviewOptions, service state: ConnectionState?) throws {
        guard let destination = options.capture, let state else { return }
        let content = CardContent.service(state)
        let data: Data
        if options.captureFormat == .inspectorJSON {
            guard let inspector = content.inspector else { throw PreviewError.invalidArguments }
            data = try inspector.json()
        } else {
            data = try png(content)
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
    /// A capture of a pairing replay: the card with the pairing panel, or the panel's JSON.
    static func write(_ options: PreviewOptions, pairing: PairingContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try pairing.json() : try png(CardContent.pairing(pairing))
        try emit(data, to: destination)
    }
    /// A capture of a readiness replay: the card with the Worker machine cards, or their JSON.
    static func write(_ options: PreviewOptions, workers: WorkerContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try workers.json() : try png(CardContent.workers(workers))
        try emit(data, to: destination)
    }
    /// A capture of a transfer fixture: the card with the transfer detail, or its JSON.
    static func write(_ options: PreviewOptions, transfer: TransferContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try transfer.json() : try png(CardContent.transfer(transfer))
        try emit(data, to: destination)
    }
    /// A capture of a partition fixture: the card with the partition rows, or their JSON.
    static func write(_ options: PreviewOptions, partition: PartitionContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try partition.json() : try png(CardContent.partition(partition))
        try emit(data, to: destination)
    }
    /// A capture of a gate replay: the card with the gate detail, or its JSON.
    static func write(_ options: PreviewOptions, gate: GateContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try gate.json() : try png(CardContent.gate(gate))
        try emit(data, to: destination)
    }
    static func write(_ options: PreviewOptions, live: StudioState? = nil) throws {
        guard let destination = options.capture else { return }
        let data: Data
        if options.captureFormat == .inspectorJSON {
            guard let live else { throw PreviewError.invalidArguments }
            data = try JobInspectorContent(live.identities, lastKnown: live.identitiesAreLastKnown).json()
        } else {
            data = try live.map { try png(CardContent.live($0)) } ?? png(FixturePresentation(options.fixture))
        }
        try emit(data, to: destination)
    }
}
