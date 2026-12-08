import SwiftUI
// The unit partition rows: one current attempt per partition, the stage it honestly reached, where it
// holds (or does not hold) a Studio simulator place, and the identities its collected result is bound to.
// It renders `PartitionContent`, the same value the JSON export carries, so a capture and its export cannot
// disagree. A stage never claims more than the attempt reported; none of it is a gate or a landing.
struct PartitionPanel: View {
    let content: PartitionContent
    var language = "en"
    static let renderedRowLimit = 5
    /// With the recovery account above them, fewer partition rows fit in a render.
    static let renderedRowLimitAfterRecovery = 1
    static let renderedAttemptLimit = 5
    static let renderedWorkerLimit = 3
    private var rowLimit: Int { content.recovery == nil ? Self.renderedRowLimit : Self.renderedRowLimitAfterRecovery }
    /// The rows a render has room for. After a restart a partition whose late result was just refused comes
    /// first: that refusal is what the account above cannot say, and one row is all that fits beneath it.
    static func shownRows(_ content: PartitionContent) -> [PartitionRow] {
        guard content.recovery != nil else { return Array(content.rows.prefix(renderedRowLimit)) }
        let refused = content.rows.filter { $0.notice?.family == "stale" }, rest = content.rows.filter { $0.notice?.family != "stale" }
        return Array((refused + rest).prefix(renderedRowLimitAfterRecovery))
    }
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
        VStack(alignment: .leading, spacing: content.recovery == nil ? 10 : 6) {
            if let recovery = content.recovery {
                Text(text("recovery.title")).font(.headline)
                account(recovery)
            } else {
                Text(text("partition.title")).font(.headline)
            }
            Text(format("partition.held", content.studioSimulatorsHeld)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            ForEach(Self.shownRows(content)) { row in
                card(row)
            }
            if content.rows.count > rowLimit {
                Text(format("partition.more", content.rows.count - rowLimit)).font(.caption2).foregroundStyle(.secondary)
            }
            Text(text(content.recovery == nil ? "partition.note" : "recovery.note")).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text(content.recovery == nil ? "partition.title" : "recovery.title"))
    }
    // MARK: Recovery after a restart
    static func recoveryTint(_ state: String) -> Color {
        switch state {
        case "reconciled", "kept", "released", "current": .green
        case "refused", "keptFailure": .red
        default: .orange
        }
    }
    /// The whole account in one sentence: its state, what still blocks new work and every uncertain claim.
    static func accessibilityText(_ recovery: RecoveryContent, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        var parts = [text("recovery.state." + recovery.state)]
        if let refusal = recovery.refusal { parts.append(text("recovery.refusal." + refusal)) }
        else if recovery.candidate == "confirmed" {
            parts.append(String(format: text("recovery.candidate.confirmed"), locale: Locale(identifier: language), arguments: [recovery.candidateTree ?? ""]))
        } else { parts.append(text("recovery.candidate." + recovery.candidate)) }
        let claims = recovery.workers.flatMap(\.retainedClaims)
        if !claims.isEmpty {
            parts.append(String(format: text("recovery.claims"), locale: Locale(identifier: language), arguments: [claims.joined(separator: ", ")]))
        }
        return parts.joined(separator: ", ")
    }
    static func accessibilityText(_ attempt: RecoveryContent.Attempt, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        return ([attempt.reference, text("partition.stage." + attempt.stage), text("recovery.disposition." + attempt.disposition),
                 text("recovery.claim." + attempt.claim)] + (attempt.evidence.map { [$0] } ?? [])).joined(separator: ", ")
    }
    private func account(_ recovery: RecoveryContent) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text("recovery.state." + recovery.state)).font(.callout.weight(.semibold)).foregroundStyle(Self.recoveryTint(recovery.state))
                if let refusal = recovery.refusal {
                    Label(text("recovery.refusal." + refusal), systemImage: "exclamationmark.octagon").font(.caption).foregroundStyle(.red)
                    if let detail = recovery.refusalDetail {
                        Text(verbatim: detail).font(.caption2).monospaced().foregroundStyle(.secondary)
                    }
                    Text(format("recovery.epoch.refused", Int(recovery.epoch))).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Text(format("recovery.epoch", Int(recovery.epoch), Int(recovery.previousEpoch ?? 0), recovery.records))
                        .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    if recovery.tornTail { Text(text("recovery.torn")).font(.caption2).foregroundStyle(.secondary) }
                    if recovery.candidate == "confirmed", let tree = recovery.candidateTree {
                        Text(format("recovery.candidate.confirmed", tree)).font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text(text("recovery.candidate." + recovery.candidate)).font(.caption2).foregroundStyle(.orange)
                    }
                    if recovery.admission != "accepting" {
                        Text(text("recovery.admission." + recovery.admission)).font(.caption2).foregroundStyle(.orange)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Self.accessibilityText(recovery, language: language))
            ForEach(Array(recovery.attempts.prefix(Self.renderedAttemptLimit))) { attempt in
                VStack(alignment: .leading, spacing: 1) {
                    HStack {
                        Text(format("recovery.attempt", attempt.reference, Int(attempt.epoch), attempt.host)).font(.caption2.weight(.semibold)).monospaced()
                        Spacer()
                        Text(text("partition.stage." + attempt.stage)).font(.caption2).foregroundStyle(Self.tint(attempt.stage))
                    }
                    HStack(spacing: 6) {
                        Text(text("recovery.disposition." + attempt.disposition)).foregroundStyle(Self.recoveryTint(attempt.disposition))
                        Text(text("recovery.claim." + attempt.claim)).foregroundStyle(Self.recoveryTint(attempt.claim))
                        if let passed = attempt.passed, let failed = attempt.failed, let skipped = attempt.skipped {
                            Text(format("partition.counts", passed, failed, skipped)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }.font(.caption2).lineLimit(1)
                    if let evidence = attempt.evidence {
                        Label { Text(verbatim: evidence).monospaced() } icon: { Image(systemName: "link").accessibilityHidden(true) }
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Self.accessibilityText(attempt, language: language))
            }
            if recovery.attempts.count > Self.renderedAttemptLimit {
                Text(format("recovery.more", recovery.attempts.count - Self.renderedAttemptLimit)).font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(Array(recovery.workers.prefix(Self.renderedWorkerLimit))) { worker in
                VStack(alignment: .leading, spacing: 1) {
                    HStack {
                        Label { Text(format("recovery.worker", worker.host)).monospaced() } icon: { Image(systemName: "desktopcomputer").accessibilityHidden(true) }
                        Spacer()
                        Text(text("recovery.worker." + worker.state)).foregroundStyle(Self.recoveryTint(worker.state))
                    }.font(.caption2)
                    if !worker.retainedClaims.isEmpty {
                        Text(format("recovery.claims", worker.retainedClaims.joined(separator: ", "))).font(.caption2).foregroundStyle(.orange).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if recovery.workers.count > Self.renderedWorkerLimit {
                Text(format("recovery.more", recovery.workers.count - Self.renderedWorkerLimit)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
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
        if partition.recovery != nil {
            // A recovery replay is the same rows with the restart's account above them; it proves no real restart.
            content.headerKey = "Recovery"; content.headerSymbol = "arrow.clockwise"
            content.detailKey = "recovery.overview"; content.noteKey = "recovery.note"
            content.footerKey = "Recovery replay is not gate or landing evidence."; content.accessibilityKey = "recovery.title"
        }
        content.partition = partition
        return content
    }
}
