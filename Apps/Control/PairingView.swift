import AppKit
import SwiftUI

// Worker pairing: one native row per Worker with its approval state, then the endpoint's recent
// outcomes as typed, translated messages. The exported view model (`PairingContent`) is what this
// renders, so a capture and its JSON cannot disagree. Public values only: never a credential.
//
// Drawn like the overview (S-39): on the card's one surface, rows parted by a hairline and not boxed, words in
// the four type styles and colours from the palette's roles. A state keeps its word; a refusal keeps its symbol.
struct PairingView: View {
    let content: PairingContent
    var language = "en"
    static let renderedRowLimit = 8
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    /// Where the listener is. A port is a name, not a quantity: its digits are never grouped.
    static func listening(_ link: LinkContent, language: String = "en") -> String {
        String(format: PreviewStrings.text("link." + link.source + ".listening", language: language), String(link.port))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text("pairing.title")).typeStyle(.title)
            if let identity = content.identity { Hairline(); LinkIdentityRow(identity: identity, language: language) }
            if let link = content.link {
                // A replay's listener is shown only while it listens, so its antenna pulses wherever it is shown (S-62).
                Label {
                    Text(Self.listening(link, language: language))
                } icon: {
                    Image(systemName: SymbolMotion.antennaSymbol).symbolEffect(.variableColor.iterative, isActive: SymbolMotion.antennaMoves(link))
                }
                .foregroundStyle(Palette.secondaryText.color)
            }
            if content.storeUnreadable {
                Label(text("pairing.store.unreadable"), systemImage: "exclamationmark.triangle").foregroundStyle(Palette.attention.color)
            }
            // What the owner's command just did, in its own words: it names the Worker or the reason.
            if let command = content.command {
                Label(command.message(language: language), systemImage: command.succeeded ? "checkmark.seal" : "xmark.octagon")
                    .foregroundStyle(Self.commandRole(command.succeeded).color).fixedSize(horizontal: false, vertical: true)
            }
            if content.workers.isEmpty {
                Text(text("pairing.empty")).foregroundStyle(Palette.secondaryText.color)
            }
            ForEach(Array(content.workers.prefix(Self.renderedRowLimit))) { worker in
                Hairline()
                WorkerPairingRow(worker: worker, language: language)
            }
            if !content.events.isEmpty {
                Hairline()
                Text(text("pairing.events")).typeStyle(.title)
                ForEach(Array(content.events.suffix(Self.renderedRowLimit).enumerated()), id: \.offset) { _, event in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: Self.eventSymbol(event.outcome))
                            .foregroundStyle(Self.eventRole(event.outcome).color).accessibilityHidden(true)
                        // A caller refused before it named a Worker has no name to show.
                        if !event.host.isEmpty { Text(verbatim: event.host).typeStyle(.identifier) }
                        Text(text(event.messageKey)).lineLimit(2)
                        if let operation = event.operation { Text(verbatim: operation).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color) }
                    }.accessibilityElement(children: .combine)
                }
            }
            // Fixture peers are a replay's claim; a panel showing this Mac's real identity, a listener or the records file makes its own.
            Text(text(content.link.map { "link." + $0.source + ".note" }
                      ?? (content.command != nil ? "pairing.command.note" : content.identity == nil ? "pairing.note" : "identity.note")))
                .foregroundStyle(Palette.secondaryText.color)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("pairing.title"))
    }
    /// An endpoint event's symbol: accepted, or refused with the refusal's own octagon.
    static func eventSymbol(_ outcome: String) -> String { outcome == "accepted" ? "checkmark.circle" : "xmark.octagon" }
    /// An accepted caller is plain; a refused one asks for attention.
    static func eventRole(_ outcome: String) -> Palette { outcome == "accepted" ? .text : .attention }
    /// What the owner's command did: done is plain, refused asks for attention.
    static func commandRole(_ succeeded: Bool) -> Palette { succeeded ? .text : .attention }
}

struct WorkerPairingRow: View {
    let worker: PairingContent.Row
    let language: String
    @Environment(\.dynamicTypeSize) private var size
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    /// Approved is plain, a request still open is quiet, and an ended, lapsed or revoked one asks for attention.
    static func role(_ state: String) -> Palette {
        switch state { case "approved": .text; case "pending": .secondaryText; default: .attention }
    }
    /// The code's size: the system's third title, as it has always been, because a person reads it aloud. It is the
    /// identifier style's monospace at that size, and it follows the text size as the four styles do.
    static func codePointSize(_ size: DynamicTypeSize = .large) -> CGFloat {
        NSFont.preferredFont(forTextStyle: .title3).pointSize * TypeScale.step(size)
    }
    static func codeFont(_ size: DynamicTypeSize = .large) -> Font {
        let font: Font = size == .large ? .system(.title3, design: TypeStyle.identifier.design, weight: .semibold)
                                        : .system(size: codePointSize(size), weight: .semibold, design: TypeStyle.identifier.design)
        return font.monospacedDigit()
    }
    private var lapse: String? {
        worker.codeLapsesInSeconds.map { String(format: text("pairing.code.lapses"), locale: Locale(identifier: language), $0) }
    }
    private var attempts: String? {
        worker.codeAttemptsLeft.map { String(format: text("pairing.code.attempts"), locale: Locale(identifier: language), $0) }
    }
    /// Said wherever a code can still approve: it is read from the Worker's screen, never from this one.
    private var field: String? { worker.codeAttemptsLeft == nil ? nil : text("pairing.code.field") }
    /// The open request in words: its code where the panel shows one, its window, its attempts, the rule.
    private var open: [String] {
        [worker.code.map { text("pairing.code") + " " + $0 }, lapse, attempts, field].compactMap { $0 }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(verbatim: worker.host).typeStyle(.identifier)
                Spacer()
                Text(text("pairing.state." + worker.state)).foregroundStyle(Self.role(worker.state).color)
            }
            HStack(spacing: 10) {
                Text(text("pairing.fingerprint")).foregroundStyle(Palette.secondaryText.color)
                Text(verbatim: worker.fingerprint).typeStyle(.identifier)
                // An approval has no end date: only the request before it was short-lived.
                if worker.state == "approved" { Text(text("pairing.approved.lasting")) }
                Text(text(worker.hasCredentialReference ? "pairing.credential.stored" : "pairing.credential.none"))
            }.lineLimit(1)
            // The code the Worker shows for the same request. It is compared, never trusted by itself.
            // A command's panel leaves the code out and still says how long and how many tries remain.
            if !open.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if let code = worker.code {
                        Text(text("pairing.code")).foregroundStyle(Palette.secondaryText.color)
                        Text(verbatim: code).font(Self.codeFont(size))
                    }
                    if let lapse { Text(lapse).foregroundStyle(Palette.secondaryText.color) }
                    if let attempts { Text(attempts).foregroundStyle(Palette.secondaryText.color) }
                }
                if let field { Text(field).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text("pairing.state." + worker.state) + ", " + worker.host)
        .accessibilityValue(Text(verbatim: open.isEmpty ? (worker.state == "approved" ? text("pairing.approved.lasting") : "")
                                 : open.joined(separator: ", ")))
    }
}

/// This Mac's own link identity: the whole public-key fingerprint two Macs compare, the controller's
/// identifiers, or the concrete setup state when there is no usable identity. Never a placeholder.
struct LinkIdentityRow: View {
    let identity: LinkIdentityContent
    let language: String
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private var stateKey: String { identity.isReady ? "identity.state.ready" : "identity.state.setup" }
    /// A usable identity is plain; one still being set up asks for attention.
    static func role(ready: Bool) -> Palette { ready ? .text : .attention }
    private func line(_ key: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Text(text(key)).foregroundStyle(Palette.secondaryText.color)
            Text(verbatim: value).typeStyle(.identifier)
        }.lineLimit(1)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(text("identity.title")).typeStyle(.title)
                Spacer()
                Text(text(stateKey)).foregroundStyle(Self.role(ready: identity.isReady).color)
            }
            if let fingerprint = identity.fingerprint {
                Text(text("identity.fingerprint")).foregroundStyle(Palette.secondaryText.color)
                Text(verbatim: fingerprint).typeStyle(.identifier).lineLimit(1).minimumScaleFactor(0.6)
            }
            if let installation = identity.installation { line("identity.installation", installation) }
            if let instance = identity.instance { line("identity.instance", instance) }
            if let key = identity.messageKey {
                Text(text(key)).fixedSize(horizontal: false, vertical: true)
            }
            if let key = identity.errorKey {
                Label(text(key), systemImage: "exclamationmark.triangle").foregroundStyle(Palette.attention.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text("identity.title") + ", " + text(stateKey))
        .accessibilityValue(Text(verbatim: identity.fingerprint ?? identity.messageKey.map(text) ?? ""))
    }
}

extension CardContent {
    /// The Studio card with the pairing panel beside it. Overview facts stay unknown: pairing claims
    /// nothing about the lease source.
    static func pairing(_ pairing: PairingContent) -> CardContent {
        let own = pairing.identity != nil
        var content = CardContent(headerKey: "Worker pairing", headerSymbol: "link", statusKey: "Unknown",
                                  detailKey: own ? "identity.overview" : "pairing.overview", noteKey: own ? "identity.note" : "pairing.note",
                                  footerKey: own ? "identity.footer" : "Pairing replay is not gate or landing evidence.",
                                  accessibilityKey: "pairing.title", symbol: "questionmark.circle", jobCount: nil)
        // Rows read back after the owner's command say they came from the records file.
        if pairing.command != nil {
            content.noteKey = "pairing.command.note"
            content.footerKey = "pairing.command.footer"
        }
        // Rows that came through a listener say which one, ahead of either wording above.
        if let link = pairing.link {
            content.detailKey = "link." + link.source + ".overview"
            content.noteKey = "link." + link.source + ".note"
            content.footerKey = "link." + link.source + ".footer"
        }
        content.pairing = pairing
        return content
    }
}
