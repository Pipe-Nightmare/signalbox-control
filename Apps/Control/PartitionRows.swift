import SwiftUI
// The unit partition rows: one current attempt per partition, the stage it honestly reached, where it
// holds (or does not hold) a Studio simulator place, and the identities its collected result is bound to.
// It renders `PartitionContent`, the same value the JSON export carries, so a capture and its export cannot
// disagree. A stage never claims more than the attempt reported; none of it is a gate or a landing.
struct PartitionPanel: View {
    let content: PartitionContent
    var language = "en"
    static let renderedRowLimit = 5
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
    }
    static func tint(_ stage: String) -> Color {
        switch PartitionStage(rawValue: stage) {
        case .executed?: .green
        case .running?, .admitted?, .transferring?, .waitingAdmission?, .assigned?: .blue
        default: .orange
        }
    }
    static func accessibilityText(_ row: PartitionRow, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        var parts = [row.partition, text("partition.stage." + row.stage)]
        if row.location != "none" { parts.append(text("partition.location." + row.location)) }
        if let notice = row.notice { parts.append(text("partition.refusal." + notice.family)) }
        return parts.joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text("partition.title")).font(.headline)
            Text(format("partition.held", content.studioSimulatorsHeld)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            ForEach(Array(content.rows.prefix(Self.renderedRowLimit))) { row in
                card(row)
            }
            if content.rows.count > Self.renderedRowLimit {
                Text(format("partition.more", content.rows.count - Self.renderedRowLimit)).font(.caption2).foregroundStyle(.secondary)
            }
            Text(text("partition.note")).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("partition.title"))
    }
    private func card(_ row: PartitionRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label { Text(verbatim: row.partition).font(.callout.weight(.semibold)).monospaced() } icon: {
                    Image(systemName: row.location == "remote" ? "network" : "desktopcomputer").accessibilityHidden(true)
                }
                Text(text("partition.location." + row.location)).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(text("partition.stage." + row.stage)).font(.caption2.weight(.medium)).foregroundStyle(Self.tint(row.stage))
            }
            Text(format("partition.product", row.candidate, row.plan, row.configuration)).font(.caption2).monospaced()
            if row.generation > 0 {
                Text(format("partition.generation", Int(row.generation), row.manifestDigest)).font(.caption2).monospaced().foregroundStyle(.secondary)
                if !row.earlierGenerations.isEmpty {
                    Text(format("partition.earlier", row.earlierGenerations.map(String.init).joined(separator: ", ")))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let sent = row.transferSent, let total = row.transferTotal, total > 0 {
                // A drawn bar: ImageRenderer cannot render a ProgressView.
                Capsule().fill(Color.secondary.opacity(0.2)).frame(height: 5)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(Self.tint(row.stage)).frame(width: proxy.size.width * min(1, Double(sent) / Double(total)))
                        }
                    }
                    .accessibilityHidden(true)
                Text(format("partition.transfer", sent, total)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
            if let admission = row.admission {
                if admission == "waiting", let position = row.admissionPosition, let order = row.admissionOrder {
                    Text(format("partition.queue", Int(position), Int(order))).font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text(text("partition.admission." + admission)).font(.caption2).foregroundStyle(.secondary)
                }
            }
            if row.generation > 0 {
                Text(text(row.holdsStudioSimulator ? "partition.holds" : "partition.noHold")).font(.caption2).foregroundStyle(.secondary)
            }
            if let passed = row.passed, let failed = row.failed, let skipped = row.skipped {
                Text(format("partition.counts", passed, failed, skipped)).font(.caption2).monospacedDigit()
            }
            if let evidence = row.evidence {
                Label { Text(format("partition.evidence", evidence.reference, evidence.manifestDigest, evidence.owner)).monospaced() }
                    icon: { Image(systemName: "link").accessibilityHidden(true) }
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            if row.generation > 0 {
                Text(text("partition.cleanup." + row.cleanup)).font(.caption2).foregroundStyle(.secondary)
            }
            if let notice = row.notice {
                Label(text("partition.refusal." + notice.family), systemImage: "exclamationmark.octagon").font(.caption).foregroundStyle(.orange)
                Text(verbatim: notice.detail).font(.caption2).monospaced().foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.accessibilityText(row, language: language))
    }
}
extension CardContent {
    /// The Studio card with the partition rows beside it. The Studio overview stays unknown: a fixture plan
    /// says nothing about the lease source, real Studio capacity or any Worker's real readiness.
    static func partition(_ partition: PartitionContent) -> CardContent {
        var content = CardContent(headerKey: "Unit partitions", headerSymbol: "square.split.2x1", statusKey: "Unknown",
                                  detailKey: "partition.overview", noteKey: "partition.note",
                                  footerKey: "Partition fixture is not gate or landing evidence.",
                                  accessibilityKey: "partition.title", symbol: "questionmark.circle", jobCount: nil)
        content.partition = partition
        return content
    }
}
