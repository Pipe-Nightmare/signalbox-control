import SwiftUI

// A remote job and the result the Studio recorded for it (S-87). The list names each job the Studio published, by the
// title and provenance its own inspector gives it (S-03), and says whether a result is recorded for it. Selecting one opens
// the detail: the job's identity drawn by the inspector's own row, then the result the Studio recorded for that exact run and
// candidate, named as the Studio's, with the Studio verifier's verdict apart from each host's share of the run.
//
// The four claims are the gate detail's (S-11): evidence that tests passed is the most a recorded result can show, and only
// when the verdict is complete and every share covered; a gate pass, a landing and an acceptance are never established here.
// A missing, mismatched or unknown result shows no claim at all, so no proof is ever read off a job it was not recorded for.
// Shared with the iPad (S-90): SwiftUI only, nothing of AppKit, the service or the Worker link.

/// What the detail of one published job says, in the order it is drawn. A capture's words are made from the same value.
struct MonitorJobDetailContent: Equatable {
    struct Claim: Equatable {
        let key: String
        let state: String
    }
    struct Share: Equatable {
        /// `monitor.share.studio` or `monitor.share.other`.
        let key: String
        /// `monitor.share.state.complete`, `.failed` or `.incomplete`.
        let stateKey: String
        let share: MonitorShare
    }
    let job: MonitorJob
    /// The inspector row the job's identity is drawn with (S-03).
    let row: JobInspectorContent.Row
    /// `monitor.result.<state>`, with `unjoined` for a job that has no run identity while results are published.
    let resultKey: String
    /// The Studio as this viewer was configured to read it: the result's provenance.
    let studioName: String
    let studioID: String
    let lastKnown: Bool
    /// The Studio verifier's verdict (`gate.verdict.*`), for a linked result only.
    let verdictKey: String?
    /// The gate detail's four claims, for a linked result only.
    let claims: [Claim]
    let shares: [Share]
    let notices: [MonitorNotice]

    /// Only a result recorded for this job's own run and candidate shows anything that could be read as proof.
    var showsProof: Bool { job.resultState == "linked" && job.result != nil }

    init(_ job: MonitorJob, studioName: String, studioID: String, resultsPublished: Bool, lastKnown: Bool) {
        self.job = job
        row = Self.row(job, lastKnown: lastKnown)
        switch job.resultState {
        case "linked", "missing", "mismatched": resultKey = "monitor.result." + job.resultState
        default: resultKey = resultsPublished ? "monitor.result.unjoined" : "monitor.result.unknown"
        }
        self.studioName = studioName; self.studioID = studioID; self.lastKnown = lastKnown
        guard job.resultState == "linked", let result = job.result else {
            verdictKey = nil; claims = []; shares = []; notices = []
            return
        }
        let verdict = ["complete", "failed", "unableToVerify"].contains(result.verdict) ? result.verdict : "unableToVerify"
        verdictKey = "gate.verdict." + verdict
        shares = result.shares.map {
            Share(key: "monitor.share." + ($0.host == "studio" ? "studio" : "other"),
                  stateKey: "monitor.share.state." + (["complete", "failed"].contains($0.state) ? $0.state : "incomplete"), share: $0)
        }
        // A partial return stays incomplete: tests passed only on a complete verdict with every share covered.
        let covered = !result.shares.isEmpty && result.shares.allSatisfy { $0.state == "complete" }
        let tests = verdict == "complete" && covered ? "yes" : verdict == "failed" ? "failed" : "unknown"
        claims = [Claim(key: "gate.claim.tests", state: tests), Claim(key: "gate.claim.gate", state: "notEstablished"),
                  Claim(key: "gate.claim.landed", state: "notEstablished"), Claim(key: "gate.claim.accepted", state: "notEstablished")]
        notices = result.notices
    }

    /// The job as the inspector's row, so its title, provenance and identifiers are drawn as the Studio draws them.
    static func row(_ job: MonitorJob, lastKnown: Bool = false) -> JobInspectorContent.Row {
        var members: [JobInspectorContent.Member] = []
        for item in job.items {
            let entry = JobInspectorContent.Item(repository: item.repository, kind: item.kind, id: item.id, title: item.title, sourceRevision: "")
            if let last = members.last, last.repository == item.repository {
                members[members.count - 1] = JobInspectorContent.Member(repository: last.repository, branch: nil, submittedCommit: nil,
                                                                         items: last.items + [entry])
            } else {
                members.append(JobInspectorContent.Member(repository: item.repository, branch: nil, submittedCommit: nil, items: [entry]))
            }
        }
        return JobInspectorContent.Row(id: job.id, host: job.host, provenance: job.provenance, provenanceDetail: job.detail,
                                       sourceRevision: nil, repository: job.repository, runID: job.run, branch: job.branch,
                                       submittedCommit: job.submittedCommit, candidateCommit: job.candidateCommit,
                                       candidateTree: job.candidateTree, stage: job.stage, leaseLabel: job.label,
                                       heldSlots: job.heldSlots, members: members, itemCount: job.itemCount, isLastKnown: lastKnown)
    }

    /// The result's words for the list: whether one is recorded for the job.
    static func resultKey(_ job: MonitorJob, resultsPublished: Bool) -> String {
        MonitorJobDetailContent(job, studioName: "", studioID: "", resultsPublished: resultsPublished, lastKnown: false).resultKey
    }

    /// What VoiceOver says for the detail: the job, whether a result is recorded for it and whose, the verdict, each claim
    /// and each share, as one sentence.
    func spoken(language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        var parts = [JobRowView.spoken(row, language: language), text(resultKey)]
        if lastKnown { parts.append(text("monitor.jobs.lastKnown")) }
        if showsProof {
            parts.append(String(format: text("monitor.result.recordedBy"), studioName, studioID))
            if let verdictKey { parts.append(text("monitor.result.verdict") + ": " + text(verdictKey)) }
            parts += claims.map { text($0.key) + ": " + text("gate.state." + $0.state) }
            parts += shares.map { text($0.key) + ": " + text($0.stateKey) }
        } else {
            parts.append(text("monitor.result.noProof"))
        }
        return parts.joined(separator: ", ")
    }
}

/// The published jobs, one line each, any of them selectable.
struct MonitorJobList: View {
    let content: MonitorContent
    var selected: String? = nil
    /// Selects a job, or clears the selection when given the selected one. Nil for a capture, which selects nothing.
    var onSelect: ((String?) -> Void)? = nil
    var language = "en"
    /// A capture has no scroll view, so it caps lines.
    static let renderedRowLimit = 6
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(text("monitor.jobs.title")).typeStyle(.title)
                if content.jobsLastKnown {
                    Text(text("monitor.jobs.lastKnown")).typeStyle(.body).foregroundStyle(Palette.stale.color)
                }
            }
            if let jobs = content.jobs {
                if jobs.isEmpty {
                    Text(text("monitor.jobs.none")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
                ForEach(jobs.prefix(Self.renderedRowLimit), id: \.id) { job in line(job) }
                if jobs.count > Self.renderedRowLimit || content.jobsTruncated {
                    Text(text("monitor.jobs.truncated")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.circle").accessibilityHidden(true)
                    Text(text("monitor.jobs.unknown")).typeStyle(.body)
                }
                .foregroundStyle(Palette.secondaryText.color)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// What VoiceOver says for one line: the job as the inspector says it, and whether a result is recorded for it.
    static func spoken(_ job: MonitorJob, resultsPublished: Bool, language: String = "en") -> String {
        [JobRowView.spoken(MonitorJobDetailContent.row(job), language: language),
         PreviewStrings.text(MonitorJobDetailContent.resultKey(job, resultsPublished: resultsPublished), language: language)]
            .joined(separator: ", ")
    }

    private func line(_ job: MonitorJob) -> some View {
        let row = MonitorJobDetailContent.row(job)
        let isSelected = job.id == selected
        return Button { onSelect?(isSelected ? nil : job.id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Image(systemName: JobRowView.symbol(job.provenance))).foregroundStyle(JobRowView.role(job.provenance).color)
                        .accessibilityHidden(true)
                    Text(verbatim: JobRowView.title(row, language: language)).typeStyle(.title).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(verbatim: job.host).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
                }
                Text(text(MonitorJobDetailContent.resultKey(job, resultsPublished: content.resultsPublished)))
                    .typeStyle(.body).foregroundStyle(job.resultState == "linked" ? Palette.text.color : Palette.secondaryText.color)
                    .lineLimit(1)
            }
            .padding(.vertical, 4).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Palette.hairline.color : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(job, resultsPublished: content.resultsPublished, language: language))
        .accessibilityHint(text("monitor.job.open"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// One published job opened: its identity, then the result the Studio recorded for it, or why there is none.
struct MonitorJobDetail: View {
    let content: MonitorJobDetailContent
    var language = "en"
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
    }
    /// Each claim's own symbol, as the gate detail draws it.
    static func symbol(_ claim: String) -> String {
        switch claim {
        case "gate.claim.tests": "checklist"
        case "gate.claim.gate": "checkmark.seal"
        case "gate.claim.landed": "arrow.triangle.merge"
        default: "person.crop.circle.badge.checkmark"
        }
    }
    /// Established is plain, a failure asks for attention, and anything not established here is unconfirmed.
    static func role(_ state: String) -> Palette {
        switch state {
        case "yes", "complete": .text
        case "failed": .attention
        default: .unconfirmed
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text("monitor.result.title")).typeStyle(.title)
            JobRowView(row: content.row, language: language)
            Hairline()
            Label(text(content.resultKey), systemImage: content.showsProof ? "doc.text.magnifyingglass" : "questionmark.circle")
                .typeStyle(.body)
                .foregroundStyle(content.showsProof ? Palette.text.color : Palette.secondaryText.color)
            if content.showsProof, let result = content.job.result { proof(result) }
            else {
                Text(text("monitor.result.noProof")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(content.spoken(language: language))
    }

    @ViewBuilder private func proof(_ result: MonitorResult) -> some View {
        Text(format("monitor.result.recordedBy", content.studioName, content.studioID))
            .typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
        Text(verbatim: [String(result.run.prefix(8)), String(result.candidateTree.prefix(12)), result.plan].joined(separator: " · "))
            .typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
        if let verdictKey = content.verdictKey {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(text("monitor.result.verdict")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                Text(text(verdictKey)).typeStyle(.title).foregroundStyle(Self.role(result.verdict).color)
            }
        }
        ForEach(Array(content.claims.enumerated()), id: \.offset) { _, claim in
            HStack {
                Label(text(claim.key), systemImage: Self.symbol(claim.key))
                Spacer()
                Text(text("gate.state." + claim.state)).foregroundStyle(Self.role(claim.state).color)
            }.typeStyle(.body)
        }
        if !content.shares.isEmpty { Hairline() }
        ForEach(Array(content.shares.enumerated()), id: \.offset) { _, share in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(text(share.key)).typeStyle(.title)
                    Spacer()
                    Text(text(share.stateKey)).typeStyle(.body).foregroundStyle(Self.role(share.share.state).color)
                }
                Text(format("monitor.share.partitions", share.share.complete, share.share.partitions))
                    .typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                Text(format("gate.counts", share.share.executed, share.share.failed, share.share.skipped)).typeStyle(.body)
            }
        }
        ForEach(Array(content.notices.enumerated()), id: \.offset) { _, notice in
            Text(verbatim: ([text("gate.issue." + notice.family), notice.code] + [notice.partition].compactMap { $0 }).joined(separator: " · "))
                .typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
        }
    }
}
