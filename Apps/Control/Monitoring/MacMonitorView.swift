import AppKit
import SwiftUI

// The Mac's remote window (S-83). It names the Studio this viewer was configured to read, by its name and the
// start of its identifier, says whether that Studio is connected or why not, and draws the Studio's published
// numbered slots with the local window's own tiles. Without a reading, or with a reading that publishes no
// numbered pool, the slots read as unknown, in words and a symbol; nothing is drawn as free or idle. The window
// is dark first, as every window of this app is, and lays out as the local window does: the tiles wrap from
// the window's minimum width, and a tile grows no wider than the local window lets one grow.
//
// The model has one refresh session, the remote client's; reconnect, last-known marking (S-85) and the menu bar
// (S-86) come later.

/// The remote mode's one refresh session.
@MainActor final class MonitorModel: ObservableObject {
    @Published private(set) var connection = MonitorConnection.connecting
    nonisolated let client: MonitorClient
    private var loop: Task<Void, Never>?
    init(client: MonitorClient) { self.client = client }
    var content: MonitorContent { MonitorContent(connection, studio: client.trust.studio) }
    func refresh() async { connection = await client.read() }
    /// Starts the loop once; a second call leaves the first running.
    func start(every interval: Duration = .seconds(2)) {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: interval)
            }
        }
    }
}

struct MacMonitorView: View {
    let content: MonitorContent
    var language = "en"
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            Divider().overlay(Palette.hairline.color)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(ResourceText.pool("numbered", language: language)).typeStyle(.title)
                    if let note = poolNote { Text(note).typeStyle(.body).foregroundStyle(Palette.secondaryText.color) }
                }
                if content.slotsUnknown { unknown } else { tiles }
            }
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
            Image(systemName: content.connected ? "checkmark.circle" : "exclamationmark.triangle")
                .foregroundStyle(content.connected ? Palette.text.color : Palette.attention.color).accessibilityHidden(true)
            Text(text(content.stateKey)).typeStyle(.body)
        }
        .accessibilityElement(children: .combine)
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
    var body: some View {
        MacMonitorView(content: model.content)
            .frame(minWidth: WindowLayout.minimum.size.width, minHeight: WindowLayout.minimum.size.height)
            .navigationTitle(PreviewStrings.text("monitor.title"))
            .onAppear { model.start() }
    }
}

/// A headless capture of the remote window: one read, one still, written where the launcher points it.
@MainActor enum MonitorCapture {
    static func png(_ content: MonitorContent, language: String = "en", appearance: CaptureAppearance = .unspecified,
                    size: CaptureSize = .standard) throws -> Data {
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let drawing = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)!
        let view = MacMonitorView(content: content, language: language)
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
    /// capture can be compared with what the service was given.
    static func summary(_ content: MonitorContent) throws -> Data {
        struct Tile: Encodable { let id: String; let state: String; let title: String?; let status: String?; let spoken: String }
        struct Drawn: Encodable {
            let studio: String; let studioID: String; let state: String; let pool: String?; let slotsUnknown: Bool; let tiles: [Tile]
        }
        let drawn = Drawn(studio: content.studioName, studioID: content.studioID, state: PreviewStrings.text(content.stateKey),
                          pool: content.poolState, slotsUnknown: content.slotsUnknown,
                          tiles: content.tiles.map { Tile(id: $0.id, state: $0.state.rawValue, title: $0.title, status: $0.status, spoken: $0.spoken) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(drawn)
    }
    /// Writes the picture to the destination: standard output, the launcher's inherited descriptor, or a file.
    static func write(_ data: Data, to destination: URL) throws {
        if destination.path == "/dev/stdout" { try FileHandle.standardOutput.write(contentsOf: data) }
        else if destination.path == "/dev/fd/3" { try FileHandle(fileDescriptor: 3).write(contentsOf: data) }
        else { try data.write(to: destination, options: .atomic) }
    }
}
