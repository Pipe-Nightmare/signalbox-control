import SwiftUI

// Worker pairing: one native row per Worker with its approval state, then the endpoint's recent
// outcomes as typed, translated messages. The exported view model (`PairingContent`) is what this
// renders, so a capture and its JSON cannot disagree. Public values only: never a credential.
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
            Text(text("pairing.title")).font(.headline)
            if let identity = content.identity { LinkIdentityRow(identity: identity, language: language) }
            if let link = content.link {
                Label(Self.listening(link, language: language),
                      systemImage: "antenna.radiowaves.left.and.right").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            if content.storeUnreadable {
                Label(text("pairing.store.unreadable"), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            // What the owner's command just did, in its own words: it names the Worker or the reason.
            if let command = content.command {
                Label(command.message(language: language), systemImage: command.succeeded ? "checkmark.seal" : "xmark.octagon")
                    .font(.callout).foregroundStyle(command.succeeded ? .green : .orange).fixedSize(horizontal: false, vertical: true)
            }
            if content.workers.isEmpty {
                Text(text("pairing.empty")).foregroundStyle(.secondary)
            }
            ForEach(Array(content.workers.prefix(Self.renderedRowLimit))) { worker in
                WorkerPairingRow(worker: worker, language: language)
            }
            if !content.events.isEmpty {
                Text(text("pairing.events")).font(.subheadline.weight(.semibold))
                ForEach(Array(content.events.suffix(Self.renderedRowLimit).enumerated()), id: \.offset) { _, event in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: event.outcome == "accepted" ? "checkmark.circle" : "xmark.octagon")
                            .foregroundStyle(event.outcome == "accepted" ? .green : .red).accessibilityHidden(true)
                        // A caller refused before it named a Worker has no name to show.
                        if !event.host.isEmpty { Text(verbatim: event.host).monospaced() }
                        Text(text(event.messageKey)).lineLimit(2)
                        if let operation = event.operation { Text(verbatim: operation).monospaced().foregroundStyle(.secondary) }
                    }.font(.caption).accessibilityElement(children: .combine)
                }
            }
            // Fixture peers are a replay's claim; a panel showing this Mac's real identity, a listener or the records file makes its own.
            Text(text(content.link.map { "link." + $0.source + ".note" }
                      ?? (content.command != nil ? "pairing.command.note" : content.identity == nil ? "pairing.note" : "identity.note")))
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("pairing.title"))
    }
}

struct WorkerPairingRow: View {
    let worker: PairingContent.Row
    let language: String
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private var tint: Color {
        switch worker.state { case "approved": .green; case "pending": .blue; default: .orange }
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
                Text(verbatim: worker.host).font(.callout.weight(.semibold)).monospaced()
                Spacer()
                Text(text("pairing.state." + worker.state)).font(.caption2.weight(.medium)).foregroundStyle(tint)
            }
            HStack(spacing: 10) {
                Text(text("pairing.fingerprint")).foregroundStyle(.secondary)
                Text(verbatim: worker.fingerprint).monospaced()
                // An approval has no end date: only the request before it was short-lived.
                if worker.state == "approved" { Text(text("pairing.approved.lasting")) }
                Text(text(worker.hasCredentialReference ? "pairing.credential.stored" : "pairing.credential.none"))
            }.font(.caption2).lineLimit(1)
            // The code the Worker shows for the same request. It is compared, never trusted by itself.
            // A command's panel leaves the code out and still says how long and how many tries remain.
            if !open.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if let code = worker.code {
                        Text(text("pairing.code")).font(.caption2).foregroundStyle(.secondary)
                        Text(verbatim: code).font(.title3.weight(.semibold)).monospaced()
                    }
                    if let lapse { Text(lapse).font(.caption2).monospacedDigit().foregroundStyle(.secondary) }
                    if let attempts { Text(attempts).font(.caption2).monospacedDigit().foregroundStyle(.secondary) }
                }
                if let field { Text(field).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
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
    private func line(_ key: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Text(text(key)).foregroundStyle(.secondary)
            Text(verbatim: value).monospaced()
        }.font(.caption2).lineLimit(1)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(text("identity.title")).font(.callout.weight(.semibold))
                Spacer()
                Text(text(stateKey)).font(.caption2.weight(.medium)).foregroundStyle(identity.isReady ? .green : .orange)
            }
            if let fingerprint = identity.fingerprint {
                Text(text("identity.fingerprint")).font(.caption2).foregroundStyle(.secondary)
                Text(verbatim: fingerprint).font(.caption2).monospaced().lineLimit(1).minimumScaleFactor(0.6)
            }
            if let installation = identity.installation { line("identity.installation", installation) }
            if let instance = identity.instance { line("identity.instance", instance) }
            if let key = identity.messageKey {
                Text(text(key)).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            if let key = identity.errorKey {
                Label(text(key), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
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
