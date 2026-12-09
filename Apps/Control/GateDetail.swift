import SwiftUI
// The gate detail: what the collected evidence amounts to for one candidate. It renders `GateContent`, the same
// value the JSON export carries, so a capture and its export cannot disagree.
//
// Four claims are shown as four separate lines and none stands in for another: evidence that tests passed, a
// gate pass (only the Studio verifier's own stamp), a landing (only the runner) and an acceptance (only a
// person). This view can show the first; the other three always read as not established here.
//
// Drawn like the overview (S-39): on the card's one surface parted by hairlines, words in the four type styles and
// colours from the palette's roles. Each claim has its own symbol beside its own word, so no two claims can be taken
// for one another, whatever state they share; the state's role says only what the state is.
struct GatePanel: View {
    let content: GateContent
    var language = "en"
    static let renderedRowLimit = 4
    static let renderedNoticeLimit = 5
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
    }
    /// The four claims in order, each with the state shown beside it.
    static func claims(_ content: GateContent) -> [(key: String, state: String)] {
        [("gate.claim.tests", content.testsPassed), ("gate.claim.gate", content.gatePassed),
         ("gate.claim.landed", content.landed), ("gate.claim.accepted", content.accepted)]
    }
    /// Each claim's own symbol, in the order of `claims`: tests passed, gate passed, landed, accepted.
    static func symbol(_ claim: String) -> String {
        switch claim {
        case "gate.claim.tests": "checklist"
        case "gate.claim.gate": "checkmark.seal"
        case "gate.claim.landed": "arrow.triangle.merge"
        default: "person.crop.circle.badge.checkmark"
        }
    }
    /// Established is plain, a failure asks for attention, and anything not established here is unconfirmed: the three
    /// stay apart as the green, red and orange they replace did.
    static func role(_ state: String) -> Palette {
        switch state {
        case "yes", "complete": .text
        case "failed": .attention
        default: .unconfirmed
        }
    }
    static func tint(_ state: String) -> Color { role(state).color }
    static func accessibilityText(_ content: GateContent, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        var parts = [text("gate.verdict." + content.verdict)]
        parts += claims(content).map { text($0.key) + ": " + text("gate.state." + $0.state) }
        parts.append(text("gate.handoff." + content.handoff))
        return parts.joined(separator: ", ")
    }
    static func accessibilityText(_ notice: GateContent.Notice, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        return ([text("gate.issue." + notice.family), text("gate.source." + notice.source)] + [notice.partition].compactMap { $0 })
            .joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text("gate.title")).typeStyle(.title)
            Text(format("gate.product", content.candidate, content.plan, content.run)).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
            Hairline()
            summary
            ForEach(Array(content.partitions.prefix(Self.renderedRowLimit)), id: \.partition) { row in Hairline(); partition(row) }
            if content.partitions.count > Self.renderedRowLimit {
                Text(format("gate.more", content.partitions.count - Self.renderedRowLimit)).foregroundStyle(Palette.secondaryText.color)
            }
            if !content.notices.isEmpty { Hairline() }
            ForEach(Array(content.notices.prefix(Self.renderedNoticeLimit).enumerated()), id: \.offset) { _, notice in
                VStack(alignment: .leading, spacing: 1) {
                    Label(text("gate.issue." + notice.family), systemImage: "exclamationmark.octagon")
                        .foregroundStyle(Self.tint(notice.family == "failure" ? "failed" : "unknown"))
                    Text(verbatim: ([text("gate.source." + notice.source), notice.code] + [notice.partition, notice.detail].compactMap { $0 })
                        .joined(separator: " · ")).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Self.accessibilityText(notice, language: language))
            }
            if content.notices.count > Self.renderedNoticeLimit {
                Text(format("gate.more", content.notices.count - Self.renderedNoticeLimit)).foregroundStyle(Palette.secondaryText.color)
            }
            Text(text("gate.stamp")).foregroundStyle(Palette.secondaryText.color)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("gate.title"))
    }
    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text("gate.verdict." + content.verdict)).typeStyle(.title).foregroundStyle(Self.tint(content.verdict))
            ForEach(Array(Self.claims(content).enumerated()), id: \.offset) { _, claim in
                HStack {
                    Label(text(claim.key), systemImage: Self.symbol(claim.key))
                    Spacer()
                    Text(text("gate.state." + claim.state)).foregroundStyle(Self.tint(claim.state))
                }
            }
            if let receipt = content.receipt {
                Label { Text(format("gate.receipt", receipt.reportDigest, receipt.requestDigest, receipt.partitions)).typeStyle(.identifier) }
                    icon: { Image(systemName: "doc.text").accessibilityHidden(true) }
                    .lineLimit(1)
                Text(format("gate.receipt.counts", receipt.executed, receipt.skipped)).foregroundStyle(Palette.secondaryText.color)
            } else {
                Text(text("gate.receipt.none")).foregroundStyle(Palette.secondaryText.color)
            }
            Text(text("gate.handoff." + content.handoff)).foregroundStyle(Palette.secondaryText.color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.accessibilityText(content, language: language))
    }
    private func partition(_ row: GatePartitionEvidence) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: row.partition).typeStyle(.title)
                Spacer()
                Text(text("gate.partition.state." + row.state)).foregroundStyle(Self.tint(row.state))
            }
            Text(format("gate.partition", Int(row.generation), row.read, row.received)).foregroundStyle(Palette.secondaryText.color)
            if row.read > 0 {
                Text(format("gate.counts", row.executed, row.failed, row.skipped))
            }
            if let raw = row.rawDigest {
                Text(format("gate.partition.raw", raw)).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.partition + ", " + text("gate.partition.state." + row.state))
    }
}
extension CardContent {
    /// The Studio card with the gate detail beside it. The Studio overview stays unknown: a replay says nothing
    /// about the lease source, a real Worker or a real gate.
    static func gate(_ gate: GateContent) -> CardContent {
        var content = CardContent(headerKey: "Gate evidence", headerSymbol: "checkmark.seal", statusKey: "Unknown",
                                  detailKey: "gate.overview", noteKey: "gate.note",
                                  footerKey: "Gate replay is not a gate pass, a landing or an acceptance.",
                                  accessibilityKey: "gate.title", symbol: "questionmark.circle", jobCount: nil)
        content.gate = gate
        return content
    }
}
