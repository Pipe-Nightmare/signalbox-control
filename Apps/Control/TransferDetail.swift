import SwiftUI
// The product transfer detail: which exact product was named, how far it got, and, when the sender
// refused, the concrete reason before anything was sent. It renders `TransferContent`, the same value the
// JSON export carries, so a capture and its export cannot disagree. No compilation, simulator, receiver
// or gate claim appears: progress is bytes the transport consumed.
struct TransferPanel: View {
    let content: TransferContent
    var language = "en"
    static let renderedRowLimit = 6
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
    }
    var refused: Bool { content.stage == "refused" }
    private var tint: Color {
        switch content.stage {
        case "sent": .green
        case "refused": .orange
        default: .blue
        }
    }
    /// The localization key for the concrete reason; never a generic "failed".
    var reasonKey: String? { content.refusalFamily.map { "transfer.reason." + $0 } }
    var accessibilityText: String {
        var parts = [text("transfer.stage." + content.stage), content.partition]
        if let key = reasonKey { parts.append(text(key)) }
        if let path = content.refusalPath { parts.append(path) }
        return parts.joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text("transfer.title")).font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label { Text(verbatim: content.partition).font(.callout.weight(.semibold)).monospaced() } icon: {
                        Image(systemName: "shippingbox").accessibilityHidden(true)
                    }
                    Spacer()
                    Text(text("transfer.stage." + content.stage)).font(.caption2.weight(.medium)).foregroundStyle(tint)
                }
                Text(format("transfer.product", content.candidate, content.plan, content.configuration)).font(.caption2).monospaced()
                Text(format("transfer.digests", content.manifestDigest, content.provenanceDigest)).font(.caption2).monospaced().foregroundStyle(.secondary)
                if !refused || content.sentBytes > 0 {
                    if content.totalBytes > 0 {
                        // A drawn bar: ImageRenderer cannot render a ProgressView.
                        Capsule().fill(Color.secondary.opacity(0.2)).frame(height: 6)
                            .overlay(alignment: .leading) {
                                GeometryReader { proxy in
                                    Capsule().fill(tint)
                                        .frame(width: proxy.size.width * min(1, Double(content.sentBytes) / Double(content.totalBytes)))
                                }
                            }
                            .accessibilityHidden(true)
                    }
                    Text(format("transfer.progress", content.sentMembers, content.members, content.sentBytes, content.totalBytes))
                        .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                }
                if !refused {
                    Text(format("transfer.declared", content.symbolicLinks, content.executableFiles, content.signedPaths.count))
                        .font(.caption2).foregroundStyle(.secondary)
                    ForEach(content.signedPaths, id: \.self) { path in
                        Label { Text(verbatim: path).monospaced() } icon: { Image(systemName: "checkmark.seal").accessibilityHidden(true) }
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if let key = reasonKey {
                    Label(text(key), systemImage: "exclamationmark.octagon").font(.caption).foregroundStyle(.orange)
                    if let path = content.refusalPath {
                        Text(verbatim: path).font(.caption2).monospaced().foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(text(content.sentBytes == 0 ? "transfer.nothing" : "transfer.partial")).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)
            ForEach(Array(content.rows.prefix(Self.renderedRowLimit)), id: \.path) { row in
                HStack {
                    Text(verbatim: row.path).monospaced().lineLimit(1)
                    Spacer()
                    Text(verbatim: row.digest).monospaced().foregroundStyle(.secondary)
                }.font(.caption2)
            }
            if content.rows.count > Self.renderedRowLimit {
                Text(format("transfer.more", content.rows.count - Self.renderedRowLimit))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Text(text("transfer.note")).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("transfer.title"))
    }
}
extension CardContent {
    /// The Studio card with the transfer detail beside it. The Studio overview stays unknown: a product
    /// transfer says nothing about the lease source, Studio capacity or any Worker's readiness.
    static func transfer(_ transfer: TransferContent) -> CardContent {
        var content = CardContent(headerKey: "Product transfer", headerSymbol: "shippingbox", statusKey: "Unknown",
                                  detailKey: "transfer.overview", noteKey: "transfer.note",
                                  footerKey: "Transfer fixture is not gate or landing evidence.",
                                  accessibilityKey: "transfer.title", symbol: "questionmark.circle", jobCount: nil)
        content.transfer = transfer
        return content
    }
}
