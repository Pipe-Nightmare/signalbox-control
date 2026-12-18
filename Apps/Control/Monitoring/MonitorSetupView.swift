#if os(macOS)
import AppKit
#endif
import SwiftUI
import UniformTypeIdentifiers

// The viewer's setup view (S-84). It says where setup stands and what to do next, shows the Studio an enrollment names
// by its name and the start of its identifier at the endpoint the viewer chose, and trusts it only when asked. A changed
// identity at a trusted endpoint is shown beside the one trusted before. The configured Studios are listed, the selected
// one marked, and choosing one restores it. Public values only: a credential is never drawn, spoken or summarised.
// The iPad (S-89) draws the same view over the same model; only the window size and the capture are the Mac's.

/// What the setup view draws, from the setup state and the configured Studios alone.
struct MonitorSetupContent: Equatable {
    struct Studio: Equatable, Identifiable {
        let id: UUID
        let name: String
        let shortID: String
        /// The endpoint as text, or nil when none is chosen yet.
        let endpoint: String?
        let selected: Bool
        let spoken: String
    }
    let stateName: String
    let stateKey: String
    let attention: Bool
    /// The Studio waiting for trust, as its enrollment names it.
    let offered: Studio?
    /// The Studio trusted at that endpoint before, when the identity changed.
    let previous: Studio?
    /// The action the state asks for, as its catalog key.
    let actionKey: String?
    let studios: [Studio]

    init(_ state: MonitorSetupState, configuration: MonitorViewerConfiguration, language: String = "en") {
        stateName = state.name
        stateKey = state.key
        attention = state.needsAttention
        func studio(_ studio: MonitorStudio, _ endpoint: MonitorEndpoint?, selected: Bool = false) -> Studio {
            let short = String(studio.id.uuidString.lowercased().prefix(8))
            let at = endpoint?.description ?? PreviewStrings.text("monitor.setup.endpoint.missing", language: language)
            var spoken = String(format: PreviewStrings.text("monitor.setup.studio.spoken", language: language), studio.name, short, at)
            if selected { spoken += ", " + PreviewStrings.text("monitor.setup.selected", language: language) }
            return Studio(id: studio.id, name: studio.name, shortID: short, endpoint: endpoint?.description, selected: selected, spoken: spoken)
        }
        switch state {
        case .needsEndpoint(let offered):
            self.offered = studio(offered, nil); previous = nil; actionKey = nil
        case .confirm(let offered, let endpoint):
            self.offered = studio(offered, endpoint); previous = nil; actionKey = "monitor.setup.confirm"
        case .identityChanged(let before, let presented, let endpoint):
            offered = studio(presented, endpoint); previous = studio(before, endpoint); actionKey = "monitor.setup.retrust"
        case .keychainDenied, .storeFailed:
            offered = nil; previous = nil; actionKey = "monitor.setup.retry"
        case .needsStudio, .enrollmentUnreadable, .credentialMissing, .ready:
            offered = nil; previous = nil; actionKey = nil
        }
        studios = configuration.studios.map { studio($0.studio, $0.endpoint, selected: $0.studio.id == configuration.selected) }
    }
}

/// What the setup view can ask of its model. A capture has none, and draws its controls inert.
struct MonitorSetupActions {
    var select: (UUID) -> Void
    var enrollment: (URL) -> Void
    var endpoint: (String) -> Void
    var act: () -> Void
    var done: (() -> Void)?
}

/// A control drawn by SwiftUI alone, so a headless capture draws it as a window does.
/// Setup's own buttons, which the stopped board's Viewer setup shares (S-135). `minHeight` makes a touch-sized control on the iPad.
struct SetupButtonStyle: ButtonStyle {
    var prominent = false
    var minHeight: CGFloat? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typeStyle(.body)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(minHeight: minHeight)
            .foregroundStyle(prominent ? Palette.surface.color : Palette.text.color)
            .background(RoundedRectangle(cornerRadius: 6).fill(prominent ? Palette.text.color : Palette.surface.color))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.hairline.color))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct MonitorSetupView: View {
    let content: MonitorSetupContent
    var language = "en"
    var actions: MonitorSetupActions? = nil
    /// The address field's text, while an enrollment is offered.
    @State private var endpoint = ""
    @State private var importing = false
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "lock.shield").accessibilityHidden(true)
                Text(text("monitor.setup.title")).typeStyle(.title)
                Spacer(minLength: 16)
                if let done = actions?.done {
                    Button(text("monitor.setup.done"), action: done).buttonStyle(SetupButtonStyle())
                }
            }
            Divider().overlay(Palette.hairline.color)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: content.attention ? "exclamationmark.triangle" : "info.circle")
                    .foregroundStyle(content.attention ? Palette.attention.color : Palette.secondaryText.color).accessibilityHidden(true)
                Text(text(content.stateKey)).typeStyle(.body).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if let previous = content.previous { studio(previous, heading: "monitor.setup.previous") }
            if let offered = content.offered {
                studio(offered, heading: content.previous == nil ? "monitor.setup.offered" : "monitor.setup.presented")
                address(offered)
            }
            HStack(spacing: 10) {
                if let key = content.actionKey {
                    Button(text(key)) { actions?.act() }.buttonStyle(SetupButtonStyle(prominent: true))
                }
                Button(text("monitor.setup.enrollment.choose")) { importing = true }.buttonStyle(SetupButtonStyle())
            }
            Divider().overlay(Palette.hairline.color)
            Text(text("monitor.setup.studios")).typeStyle(.title)
            if content.studios.isEmpty {
                Text(text("monitor.setup.studios.none")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            }
            ForEach(content.studios) { configured in
                Button { actions?.select(configured.id) } label: { row(configured) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(configured.spoken)
                    .accessibilityAddTraits(configured.selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
            Text(text("monitor.setup.footer")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
        }
        #if os(macOS)
        .padding(CardLayout.margin)
        #else
        .padding()
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.surface.color)
        .foregroundStyle(Palette.text.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("monitor.setup.accessibility"))
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            // A file the iPad's picker hands over is readable only inside its security scope; the Mac's is already open.
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            actions?.enrollment(url)
        }
        .onAppear { endpoint = content.offered?.endpoint ?? "" }
        .onChange(of: content.offered?.id) { endpoint = content.offered?.endpoint ?? endpoint }
    }

    /// One Studio as an enrollment or the configuration names it: name, the start of its identifier, and where it is.
    private func studio(_ studio: MonitorSetupContent.Studio, heading: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text(heading)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "desktopcomputer").accessibilityHidden(true)
                Text(studio.name).typeStyle(.title)
                Text(studio.shortID).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text(heading) + ": " + studio.spoken)
    }

    /// The endpoint: a field the viewer types into in a window, and the chosen text in a capture.
    @ViewBuilder private func address(_ offered: MonitorSetupContent.Studio) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(text("monitor.setup.endpoint")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            if let actions {
                TextField(text("monitor.setup.endpoint.prompt"), text: $endpoint)
                    .onSubmit { actions.endpoint(endpoint) }
                    .frame(maxWidth: 260)
                    .accessibilityLabel(text("monitor.setup.endpoint"))
            } else {
                Text(offered.endpoint ?? text("monitor.setup.endpoint.missing")).typeStyle(.identifier)
                    .foregroundStyle(offered.endpoint == nil ? Palette.attention.color : Palette.text.color)
            }
        }
        .accessibilityElement(children: actions == nil ? .combine : .contain)
    }

    private func row(_ configured: MonitorSetupContent.Studio) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: configured.selected ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
            Text(configured.name).typeStyle(.body)
            Text(configured.shortID).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
            Text(configured.endpoint ?? "").typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
            if configured.selected { Text(text("monitor.setup.selected")).typeStyle(.body) }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// The setup view over its model, in a window.
struct MonitorSetupWindow: View {
    @ObservedObject var setup: MonitorSetupModel
    var done: (() -> Void)?
    /// Called once the person has trusted or selected a Studio that is ready to read.
    var ready: () -> Void

    var body: some View {
        MonitorSetupView(content: MonitorSetupContent(setup.state, configuration: setup.configuration),
                         actions: MonitorSetupActions(select: { setup.select($0); finish() },
                                                      enrollment: { url in
                                                          let scoped = url.startAccessingSecurityScopedResource()
                                                          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                                                          setup.offer(file: url, endpoint: setup.offeredEndpointText)
                                                      },
                                                      endpoint: { setup.choose(endpoint: $0) },
                                                      act: { setup.retry(); finish() },
                                                      done: done))
            #if os(macOS)
            .frame(minWidth: WindowLayout.minimum.size.width, minHeight: WindowLayout.minimum.size.height)
            #endif
    }
    private func finish() { if setup.selected != nil { ready() } }
}

/// A headless capture of the setup view, and what it shows in words.
@MainActor enum MonitorSetupCapture {
    #if os(macOS)
    static func png(_ content: MonitorSetupContent, language: String = "en", appearance: CaptureAppearance = .unspecified,
                    size: CaptureSize = .standard) throws -> Data {
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let drawing = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)!
        let view = MonitorSetupView(content: content, language: language)
            .frame(width: size.size.width, height: size.size.height)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        drawing.performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
        return try encoded.get()
    }
    #endif
    /// The state, the offered and previous Studios and the configured ones, as drawn. Public values only.
    static func summary(_ content: MonitorSetupContent) throws -> Data {
        struct Studio: Encodable { let name: String; let id: String; let endpoint: String?; let selected: Bool }
        struct Drawn: Encodable {
            let setup: String; let state: String; let action: String?; let offered: Studio?; let previous: Studio?; let studios: [Studio]
        }
        func studio(_ s: MonitorSetupContent.Studio) -> Studio { Studio(name: s.name, id: s.shortID, endpoint: s.endpoint, selected: s.selected) }
        let drawn = Drawn(setup: content.stateName, state: PreviewStrings.text(content.stateKey), action: content.actionKey.map { PreviewStrings.text($0) },
                          offered: content.offered.map(studio), previous: content.previous.map(studio), studios: content.studios.map(studio))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(drawn)
    }
}
