import SwiftUI

// Worker pairing: one native row per Worker with its approval state, then the endpoint's recent
// outcomes as typed, translated messages. The exported view model (`PairingContent`) is what this
// renders, so a capture and its JSON cannot disagree. Public values only: never a credential.
struct PairingView: View {
    let content: PairingContent
    var language = "en"
    static let renderedRowLimit = 8
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text("pairing.title")).font(.headline)
            if content.storeUnreadable {
                Label(text("pairing.store.unreadable"), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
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
                        Text(verbatim: event.host).monospaced()
                        Text(text(event.messageKey)).lineLimit(2)
                        if let operation = event.operation { Text(verbatim: operation).monospaced().foregroundStyle(.secondary) }
                    }.font(.caption).accessibilityElement(children: .combine)
                }
            }
            Text(text("pairing.note")).font(.caption).foregroundStyle(.secondary)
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
                if let seconds = worker.expiresInSeconds {
                    Text(String(format: text("pairing.expires"), locale: Locale(identifier: language), seconds)).monospacedDigit()
                }
                Text(text(worker.hasCredentialReference ? "pairing.credential.stored" : "pairing.credential.none"))
            }.font(.caption2).lineLimit(1)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text("pairing.state." + worker.state) + ", " + worker.host)
    }
}

extension CardContent {
    /// The Studio card with the pairing panel beside it. Overview facts stay unknown: pairing claims
    /// nothing about the lease source.
    static func pairing(_ pairing: PairingContent) -> CardContent {
        var content = CardContent(headerKey: "Worker pairing", headerSymbol: "link", statusKey: "Unknown",
                                  detailKey: "pairing.overview", noteKey: "pairing.note",
                                  footerKey: "Pairing replay is not gate or landing evidence.",
                                  accessibilityKey: "pairing.title", symbol: "questionmark.circle", jobCount: nil)
        content.pairing = pairing
        return content
    }
}
