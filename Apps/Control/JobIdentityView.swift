import SwiftUI

// The job inspector: one native row per job identity, with provenance kept visible. The exported
// view model is what the view renders, so a capture and its JSON cannot disagree.

struct JobInspectorContent: Equatable, Codable {
    struct Item: Equatable, Codable {
        let repository: String, kind: String, id: String
        let title: String?
        let sourceRevision: String
    }
    struct Member: Equatable, Codable {
        let repository: String
        let branch: String?
        let submittedCommit: String?
        let items: [Item]
    }
    struct Row: Equatable, Codable, Identifiable {
        let id: String
        /// First eight characters of the installation UUID; never a mutable display name.
        let host: String
        /// `supplied`, `inferred`, `unlinked` or `unavailable`.
        let provenance: String
        let provenanceDetail: String?
        let sourceRevision: String?
        let repository: String?
        let runID: String?
        let branch: String?
        let submittedCommit: String?
        let candidateCommit: String?
        let candidateTree: String?
        let stage: String?
        let leaseLabel: String?
        let heldSlots: [String]
        let members: [Member]
        let itemCount: Int
        let isLastKnown: Bool
    }
    var rows: [Row]
    /// The latest read failed; every row is from the last good read.
    var lastKnown: Bool

    init(_ identities: [JobIdentity], lastKnown: Bool = false) {
        self.lastKnown = lastKnown
        rows = identities.map { job in
            let kind: String, detail: String?, revision: String?
            switch job.provenance {
            case .supplied(let value): kind = "supplied"; detail = nil; revision = value
            case .inferred(let method, let value): kind = "inferred"; detail = method; revision = value
            case .unlinked(let label): kind = "unlinked"; detail = label; revision = nil
            case .unavailable(let reason): kind = "unavailable"; detail = reason; revision = nil
            }
            let envelope = job.envelope
            return Row(
                id: job.id, host: String(job.host.installationID.uuidString.lowercased().prefix(8)),
                provenance: kind, provenanceDetail: detail, sourceRevision: revision,
                repository: envelope?.repository.key, runID: envelope?.identity.runID.uuidString.lowercased(),
                branch: envelope?.branch, submittedCommit: envelope?.submittedCommit,
                candidateCommit: job.candidateCommit ?? envelope?.candidateCommit,
                candidateTree: job.candidateTree ?? envelope?.candidateTree, stage: envelope?.stage,
                leaseLabel: job.leaseLabel, heldSlots: job.heldSlots,
                members: job.members.map { member in
                    Member(repository: member.repository, branch: member.branch,
                           submittedCommit: member.submittedCommit,
                           items: member.items.map {
                               Item(repository: $0.repository, kind: $0.kind, id: $0.id, title: $0.title,
                                    sourceRevision: $0.sourceRevision)
                           })
                },
                itemCount: job.workItems.count, isLastKnown: job.isLastKnown || lastKnown)
        }
    }
    /// Sorted keys so two exports of one state are byte-identical.
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }
}

// Drawn as the overview is (S-38): on the card's one surface, in the palette's roles and the four type styles, each job
// parted from the next by a hairline and never boxed. Each provenance keeps its own word and has its own symbol beside it;
// its role keeps what its colour said before: a supplied or an inferred link in the text role, an unlinked job quieter, and
// metadata that could not be used apart. Commits, trees, branches, slot keys and the host are identifiers.
struct JobIdentityView: View {
    let content: JobInspectorContent
    var language = "en"
    /// A window scrolls and lazily builds rows; a render has no scroll view, so it caps rows.
    var scrolling = true
    static let renderedRowLimit = 5
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(text("inspector.title"), systemImage: "list.bullet.rectangle").typeStyle(.title)
            if content.lastKnown {
                Text(text("inspector.lastKnown")).typeStyle(.body).foregroundStyle(Palette.stale.color)
            }
            if content.rows.isEmpty {
                Text(text("inspector.empty")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            } else if scrolling {
                ScrollView { LazyVStack(alignment: .leading, spacing: 0) { rows(content.rows) } }
            } else {
                VStack(alignment: .leading, spacing: 0) { rows(Array(content.rows.prefix(Self.renderedRowLimit))) }
                if content.rows.count > Self.renderedRowLimit {
                    Text(PreviewStrings.moreJobs(content.rows.count - Self.renderedRowLimit, language: language))
                        .typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("inspector.title"))
    }

    @ViewBuilder private func rows(_ rows: [JobInspectorContent.Row]) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { offset, row in
            if offset > 0 { Hairline().padding(.vertical, ResourceRows.poolGap) }
            JobRowView(row: row, language: language)
        }
    }
}

struct JobRowView: View {
    let row: JobInspectorContent.Row
    let language: String
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private func short(_ hash: String) -> String { String(hash.prefix(12)) }
    private var provenanceKey: String { "provenance." + row.provenance }
    private var title: String { Self.title(row, language: language) }
    /// The label an unlinked job is known by: its lease's, or the one its provenance carries.
    static func label(_ row: JobInspectorContent.Row) -> String? {
        guard row.provenance == "unlinked" else { return nil }
        return [row.leaseLabel, row.provenanceDetail].compactMap { $0 }.first { !$0.isEmpty }
    }
    /// A row's title. An unlinked job is titled by its parsed label (S-47), or the label whole where it does not parse, and
    /// only one with no label is "Unlinked job"; its provenance still says unlinked. Supplied and inferred identity is titled
    /// by its repository as before, and a parsed label never becomes identity.
    static func title(_ row: JobInspectorContent.Row, language: String = "en") -> String {
        if row.provenance == "unlinked" {
            return label(row).map { WorkLabel($0).title } ?? PreviewStrings.text("job.unlinked", language: language)
        }
        return row.repository ?? PreviewStrings.text("job.unlinked", language: language)
    }
    /// The label as written, under a title that does not already say it whole.
    static func rawLine(_ row: JobInspectorContent.Row, language: String = "en") -> String? {
        guard let label = row.leaseLabel, row.provenance == "unlinked" || row.repository == nil else { return nil }
        return label == title(row, language: language) ? nil : label
    }
    /// What VoiceOver says for the row: provenance, title and, where the title is parsed, the label as written.
    static func spoken(_ row: JobInspectorContent.Row, language: String = "en") -> String {
        let title = title(row, language: language)
        let raw = label(row).flatMap { $0 == title ? nil : $0 }
        return ([PreviewStrings.text("provenance." + row.provenance, language: language), title] + [raw].compactMap { $0 })
            .joined(separator: ", ")
    }
    /// The four provenances, in the order the view model names them.
    static let provenances = ["supplied", "inferred", "unlinked", "unavailable"]
    /// The role a provenance's word and symbol are drawn in.
    static func role(_ provenance: String) -> Palette {
        switch provenance {
        case "supplied", "inferred": .text
        case "unavailable": .attention
        default: .secondaryText
        }
    }
    /// The symbol beside a provenance's word: one of its own for each.
    static func symbol(_ provenance: String) -> String {
        switch provenance {
        case "supplied": "checkmark.seal"
        case "inferred": "magnifyingglass"
        case "unavailable": "exclamationmark.triangle"
        default: "minus.circle"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title).typeStyle(.title).lineLimit(1)
                Spacer()
                // A symbol drawn as text keeps the line its words set (S-36).
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Image(systemName: Self.symbol(row.provenance))).accessibilityHidden(true)
                    Text(text(provenanceKey))
                }.typeStyle(.body).foregroundStyle(Self.role(row.provenance).color)
            }
            if row.provenance == "unavailable", let reason = row.provenanceDetail {
                Text(verbatim: reason).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(2)
            }
            // Lease labels and titles are display data from sources, shown verbatim, never executed.
            if let label = Self.rawLine(row, language: language) {
                Text(verbatim: label).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
            }
            HStack(spacing: 8) {
                if row.itemCount > 0 {
                    Text(PreviewStrings.items(row.itemCount, language: language))
                }
                if row.provenance == "inferred", let method = row.provenanceDetail { Text(verbatim: method).lineLimit(1) }
            }.typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            ForEach(Array(row.members.enumerated()), id: \.offset) { _, member in
                ForEach(Array(member.items.enumerated()), id: \.offset) { _, item in
                    Text(verbatim: [member.repository, item.kind + " " + item.id, item.title].compactMap { $0 }
                        .joined(separator: " · "))
                        .typeStyle(.body).lineLimit(1)
                }
            }
            HStack(spacing: 12) {
                if let branch = row.branch { field("field.branch", branch) }
                if let submitted = row.submittedCommit { field("field.submitted", short(submitted)) }
            }
            HStack(spacing: 12) {
                if let commit = row.candidateCommit { field("field.candidate", short(commit)) }
                if let tree = row.candidateTree { field("field.tree", short(tree)) }
            }
            HStack(spacing: 12) {
                if !row.heldSlots.isEmpty { field("field.held", row.heldSlots.joined(separator: ", ")) }
                field("field.host", row.host)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spoken(row, language: language))
    }
    private func field(_ key: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(text(key)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            Text(verbatim: value).typeStyle(.identifier)
        }.lineLimit(1)
    }
}
