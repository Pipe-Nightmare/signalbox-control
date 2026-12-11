import SwiftUI
// The unit partition rows: one current attempt per partition, the stage it honestly reached, where it
// holds (or does not hold) a Studio simulator place, and the identities its collected result is bound to.
// It renders `PartitionContent`, the same value the JSON export carries, so a capture and its export cannot
// disagree. A stage never claims more than the attempt reported; none of it is a gate or a landing.
//
// Drawn like the overview (S-39): rows on the card's one surface parted by hairlines, words in the four type styles,
// colours from the palette's roles. A refusal keeps its octagon and its words.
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
    /// Executed is plain, a stage still under way is quiet, and every other end asks for attention.
    static func role(_ stage: String) -> Palette {
        switch PartitionStage(rawValue: stage) {
        case .executed?: .text
        case .running?, .admitted?, .transferring?, .waitingAdmission?, .assigned?: .secondaryText
        default: .attention
        }
    }
    static func tint(_ stage: String) -> Color { role(stage).color }
    /// What the row says of the Studio's simulator place: held, not known to be free after an ended attempt whose
    /// cleanup is unconfirmed (B-02), or none.
    static func holdKey(_ row: PartitionRow) -> String {
        row.holdsStudioSimulator ? "partition.holds" : row.holdUnconfirmed ? "partition.holdUnconfirmed" : "partition.noHold"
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
                Text(text("recovery.title")).typeStyle(.title)
                Hairline()
                account(recovery)
            } else {
                Text(text("partition.title")).typeStyle(.title)
            }
            Text(format("partition.held", content.studioSimulatorsHeld)).foregroundStyle(Palette.secondaryText.color)
            ForEach(Self.shownRows(content)) { row in
                Hairline()
                card(row)
            }
            if content.rows.count > rowLimit {
                Text(format("partition.more", content.rows.count - rowLimit)).foregroundStyle(Palette.secondaryText.color)
            }
            Text(text(content.recovery == nil ? "partition.note" : "recovery.note")).foregroundStyle(Palette.secondaryText.color)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text(content.recovery == nil ? "partition.title" : "recovery.title"))
    }
    // MARK: Recovery after a restart
    /// Settled is plain, a refusal or a kept failure asks for attention, and anything still uncertain is unconfirmed:
    /// the three stay apart as the green, red and orange they replace did.
    static func recoveryRole(_ state: String) -> Palette {
        switch state {
        case "reconciled", "kept", "released", "current": .text
        case "refused", "keptFailure": .attention
        default: .unconfirmed
        }
    }
    static func recoveryTint(_ state: String) -> Color { recoveryRole(state).color }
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
                Text(text("recovery.state." + recovery.state)).typeStyle(.title).foregroundStyle(Self.recoveryTint(recovery.state))
                if let refusal = recovery.refusal {
                    Label(text("recovery.refusal." + refusal), systemImage: "exclamationmark.octagon").foregroundStyle(Palette.attention.color)
                    if let detail = recovery.refusalDetail {
                        Text(verbatim: detail).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
                    }
                    Text(format("recovery.epoch.refused", Int(recovery.epoch))).foregroundStyle(Palette.secondaryText.color)
                } else {
                    Text(format("recovery.epoch", Int(recovery.epoch), Int(recovery.previousEpoch ?? 0), recovery.records))
                        .foregroundStyle(Palette.secondaryText.color)
                    if recovery.tornTail { Text(text("recovery.torn")).foregroundStyle(Palette.secondaryText.color) }
                    if recovery.candidate == "confirmed", let tree = recovery.candidateTree {
                        Text(format("recovery.candidate.confirmed", tree)).foregroundStyle(Palette.secondaryText.color)
                    } else {
                        Text(text("recovery.candidate." + recovery.candidate)).foregroundStyle(Palette.unconfirmed.color)
                    }
                    if recovery.admission != "accepting" {
                        Text(text("recovery.admission." + recovery.admission)).foregroundStyle(Palette.unconfirmed.color)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Self.accessibilityText(recovery, language: language))
            ForEach(Array(recovery.attempts.prefix(Self.renderedAttemptLimit))) { attempt in
                VStack(alignment: .leading, spacing: 1) {
                    HStack {
                        Text(format("recovery.attempt", attempt.reference, Int(attempt.epoch), attempt.host)).typeStyle(.identifier)
                        Spacer()
                        Text(text("partition.stage." + attempt.stage)).foregroundStyle(Self.tint(attempt.stage))
                    }
                    HStack(spacing: 6) {
                        Text(text("recovery.disposition." + attempt.disposition)).foregroundStyle(Self.recoveryTint(attempt.disposition))
                        Text(text("recovery.claim." + attempt.claim)).foregroundStyle(Self.recoveryTint(attempt.claim))
                        if let passed = attempt.passed, let failed = attempt.failed, let skipped = attempt.skipped {
                            Text(format("partition.counts", passed, failed, skipped)).foregroundStyle(Palette.secondaryText.color)
                        }
                    }.lineLimit(1)
                    if let evidence = attempt.evidence {
                        Label { Text(verbatim: evidence).typeStyle(.identifier) } icon: { Image(systemName: "link").accessibilityHidden(true) }
                            .foregroundStyle(Palette.secondaryText.color).lineLimit(1).truncationMode(.middle)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Self.accessibilityText(attempt, language: language))
            }
            if recovery.attempts.count > Self.renderedAttemptLimit {
                Text(format("recovery.more", recovery.attempts.count - Self.renderedAttemptLimit)).foregroundStyle(Palette.secondaryText.color)
            }
            ForEach(Array(recovery.workers.prefix(Self.renderedWorkerLimit))) { worker in
                VStack(alignment: .leading, spacing: 1) {
                    HStack {
                        Label { Text(format("recovery.worker", worker.host)).typeStyle(.identifier) } icon: { Image(systemName: "desktopcomputer").accessibilityHidden(true) }
                        Spacer()
                        Text(text("recovery.worker." + worker.state)).foregroundStyle(Self.recoveryTint(worker.state))
                    }
                    if !worker.retainedClaims.isEmpty {
                        Text(format("recovery.claims", worker.retainedClaims.joined(separator: ", "))).foregroundStyle(Palette.unconfirmed.color).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if recovery.workers.count > Self.renderedWorkerLimit {
                Text(format("recovery.more", recovery.workers.count - Self.renderedWorkerLimit)).foregroundStyle(Palette.secondaryText.color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func card(_ row: PartitionRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label { Text(verbatim: row.partition).typeStyle(.title) } icon: {
                    Image(systemName: row.location == "remote" ? "network" : "desktopcomputer").accessibilityHidden(true)
                }
                Text(text("partition.location." + row.location)).foregroundStyle(Palette.secondaryText.color)
                Spacer()
                Text(text("partition.stage." + row.stage)).foregroundStyle(Self.tint(row.stage))
            }
            Text(format("partition.product", row.candidate, row.plan, row.configuration)).typeStyle(.identifier)
            if row.generation > 0 {
                Text(format("partition.generation", Int(row.generation), row.manifestDigest)).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
                if !row.earlierGenerations.isEmpty {
                    Text(format("partition.earlier", row.earlierGenerations.map(String.init).joined(separator: ", ")))
                        .foregroundStyle(Palette.secondaryText.color)
                }
            }
            if let sent = row.transferSent, let total = row.transferTotal, total > 0 {
                DrawnBar(fraction: Double(sent) / Double(total), fill: Self.role(row.stage), height: 5)
                Text(format("partition.transfer", sent, total)).foregroundStyle(Palette.secondaryText.color)
            }
            if let admission = row.admission {
                if admission == "waiting", let position = row.admissionPosition, let order = row.admissionOrder {
                    Text(format("partition.queue", Int(position), Int(order))).foregroundStyle(Palette.secondaryText.color)
                } else {
                    Text(text("partition.admission." + admission)).foregroundStyle(Palette.secondaryText.color)
                }
            }
            if row.generation > 0 {
                Text(text(Self.holdKey(row))).foregroundStyle(Palette.secondaryText.color)
            }
            if let passed = row.passed, let failed = row.failed, let skipped = row.skipped {
                Text(format("partition.counts", passed, failed, skipped))
            }
            if let evidence = row.evidence {
                Label { Text(format("partition.evidence", evidence.reference, evidence.manifestDigest, evidence.owner)).typeStyle(.identifier) }
                    icon: { Image(systemName: "link").accessibilityHidden(true) }
                    .foregroundStyle(Palette.secondaryText.color).lineLimit(1)
            }
            if row.generation > 0 {
                Text(text("partition.cleanup." + row.cleanup)).foregroundStyle(Palette.secondaryText.color)
            }
            if let notice = row.notice {
                Label(text("partition.refusal." + notice.family), systemImage: "exclamationmark.octagon").foregroundStyle(Palette.attention.color)
                Text(verbatim: notice.detail).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
