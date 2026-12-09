import SwiftUI
// The product transfer detail: which exact product was named, how far it got, and, when the sender
// refused, the concrete reason before anything was sent. It renders `TransferContent`, the same value the
// JSON export carries, so a capture and its export cannot disagree. No compilation, simulator, receiver
// or gate claim appears: progress is bytes the transport consumed.
//
// Drawn like the overview (S-39): on the card's one surface with a hairline before the rows, words in the four type
// styles and colours from the palette's roles. The bar is drawn in roles too, and shows counted bytes, never time.
struct TransferPanel: View {
    let content: TransferContent
    var language = "en"
    static let renderedRowLimit = 6
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
    }
    var refused: Bool { content.stage == "refused" }
    /// Sent is plain, a refusal asks for attention, and a transfer under way is quiet.
    static func role(_ stage: String) -> Palette {
        switch stage {
        case "sent": .text
        case "refused": .attention
        default: .secondaryText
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
            Text(text("transfer.title")).typeStyle(.title)
            Hairline()
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label { Text(verbatim: content.partition).typeStyle(.title) } icon: {
                        Image(systemName: "shippingbox").accessibilityHidden(true)
                    }
                    Spacer()
                    Text(text("transfer.stage." + content.stage)).foregroundStyle(Self.role(content.stage).color)
                }
                Text(format("transfer.product", content.candidate, content.plan, content.configuration)).typeStyle(.identifier)
                Text(format("transfer.digests", content.manifestDigest, content.provenanceDigest)).typeStyle(.identifier)
                    .foregroundStyle(Palette.secondaryText.color)
                if !refused || content.sentBytes > 0 {
                    if content.totalBytes > 0 {
                        DrawnBar(fraction: Double(content.sentBytes) / Double(content.totalBytes), fill: Self.role(content.stage), height: 6)
                    }
                    Text(format("transfer.progress", content.sentMembers, content.members, content.sentBytes, content.totalBytes))
                        .foregroundStyle(Palette.secondaryText.color)
                }
                if !refused {
                    Text(format("transfer.declared", content.symbolicLinks, content.executableFiles, content.signedPaths.count))
                        .foregroundStyle(Palette.secondaryText.color)
                    ForEach(content.signedPaths, id: \.self) { path in
                        Label { Text(verbatim: path).typeStyle(.identifier) } icon: { Image(systemName: "checkmark.seal").accessibilityHidden(true) }
                            .foregroundStyle(Palette.secondaryText.color).lineLimit(1)
                    }
                }
                if let key = reasonKey {
                    Label(text(key), systemImage: "exclamationmark.octagon").foregroundStyle(Palette.attention.color)
                    if let path = content.refusalPath {
                        Text(verbatim: path).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
                    }
                    Text(text(content.sentBytes == 0 ? "transfer.nothing" : "transfer.partial")).foregroundStyle(Palette.secondaryText.color)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)
            if !content.rows.isEmpty { Hairline() }
            ForEach(Array(content.rows.prefix(Self.renderedRowLimit)), id: \.path) { row in
                HStack {
                    Text(verbatim: row.path).lineLimit(1)
                    Spacer()
                    Text(verbatim: row.digest).foregroundStyle(Palette.secondaryText.color)
                }.typeStyle(.identifier)
            }
            if content.rows.count > Self.renderedRowLimit {
                Text(format("transfer.more", content.rows.count - Self.renderedRowLimit))
                    .foregroundStyle(Palette.secondaryText.color)
            }
            Text(text("transfer.note")).foregroundStyle(Palette.secondaryText.color)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("transfer.title"))
    }
}

/// A bar of real counts, drawn because `ImageRenderer` cannot render a `ProgressView`: a track in the hairline role and
/// the counted part in the role it is given. It never stands for elapsed time. The partition rows draw the same bar.
struct DrawnBar: View {
    /// The counted part, from 0 to 1; anything beyond is drawn as full or empty.
    let fraction: Double
    let fill: Palette
    let height: CGFloat
    var body: some View {
        Capsule().fill(Palette.hairline.color).frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(fill.color).frame(width: proxy.size.width * min(1, max(0, fraction)))
                }
            }
            .accessibilityHidden(true)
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
