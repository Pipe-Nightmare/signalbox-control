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

struct JobIdentityView: View {
    let content: JobInspectorContent
    var language = "en"
    /// A window scrolls and lazily builds rows; a render has no scroll view, so it caps rows.
    var scrolling = true
    static let renderedRowLimit = 5
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(text("inspector.title"), systemImage: "list.bullet.rectangle").font(.headline)
            if content.lastKnown {
                Text(text("inspector.lastKnown")).font(.caption).foregroundStyle(.orange)
            }
            if content.rows.isEmpty {
                Text(text("inspector.empty")).font(.caption).foregroundStyle(.secondary)
            } else if scrolling {
                ScrollView { LazyVStack(alignment: .leading, spacing: 10) { rows(content.rows) } }
            } else {
                VStack(alignment: .leading, spacing: 10) { rows(Array(content.rows.prefix(Self.renderedRowLimit))) }
                if content.rows.count > Self.renderedRowLimit {
                    Text(PreviewStrings.moreJobs(content.rows.count - Self.renderedRowLimit, language: language))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("inspector.title"))
    }

    @ViewBuilder private func rows(_ rows: [JobInspectorContent.Row]) -> some View {
        ForEach(rows) { row in JobRowView(row: row, language: language) }
    }
}

struct JobRowView: View {
    let row: JobInspectorContent.Row
    let language: String
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private func short(_ hash: String) -> String { String(hash.prefix(12)) }
    private var provenanceKey: String { "provenance." + row.provenance }
    private var title: String {
        row.provenance == "unlinked" ? text("job.unlinked")
            : row.repository ?? text("job.unlinked")
    }
    private var tint: Color {
        switch row.provenance {
        case "supplied": .green
        case "inferred": .blue
        case "unavailable": .orange
        default: .secondary
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title).font(.callout.weight(.semibold)).lineLimit(1)
                Spacer()
                Text(text(provenanceKey)).font(.caption2.weight(.medium)).foregroundStyle(tint)
            }
            if row.provenance == "unavailable", let reason = row.provenanceDetail {
                Text(verbatim: reason).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            // Lease labels and titles are display data from sources, shown verbatim, never executed.
            if let label = row.leaseLabel, row.provenance == "unlinked" || row.repository == nil {
                Text(verbatim: label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 8) {
                if row.itemCount > 0 {
                    Text(PreviewStrings.items(row.itemCount, language: language)).monospacedDigit()
                }
                if row.provenance == "inferred", let method = row.provenanceDetail { Text(verbatim: method).lineLimit(1) }
            }.font(.caption2).foregroundStyle(.secondary)
            ForEach(Array(row.members.enumerated()), id: \.offset) { _, member in
                ForEach(Array(member.items.enumerated()), id: \.offset) { _, item in
                    Text(verbatim: [member.repository, item.kind + " " + item.id, item.title].compactMap { $0 }
                        .joined(separator: " · "))
                        .font(.caption).lineLimit(1)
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
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text(provenanceKey) + ", " + title)
    }
    private func field(_ key: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(text(key)).foregroundStyle(.secondary)
            Text(verbatim: value).monospaced()
        }.font(.caption2).lineLimit(1)
    }
}
