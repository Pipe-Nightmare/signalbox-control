import SwiftUI

// Worker machine cards: one native card per Worker host with its eligibility, the concrete reasons it
// cannot take new work, and the places it reports. The exported view model (`WorkerContent`) is what
// this renders, so a capture and its JSON cannot disagree. Public values only. A Worker whose reports
// came over the link listener (S-22) also says whether its link is up, what machine it reported, and
// that this Mac has sent it no requirements, which is why it cannot be ready yet.
struct WorkersPanel: View {
    let content: WorkerContent
    var language = "en"
    static let renderedRowLimit = 6
    static func noteKey(_ content: WorkerContent) -> String { content.link.map { "link." + $0.source + ".reports.note" } ?? "worker.note" }
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text("worker.title")).font(.headline)
            if let link = content.link {
                Label(PairingView.listening(link, language: language),
                      systemImage: "antenna.radiowaves.left.and.right").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            if content.workers.isEmpty { Text(text("worker.empty")).foregroundStyle(.secondary) }
            ForEach(Array(content.workers.prefix(Self.renderedRowLimit))) { row in
                WorkerCard(row: row, language: language)
            }
            Text(String(format: PreviewStrings.text("worker.places", language: language),
                        locale: Locale(identifier: language), content.capacity.workerPlaces))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            // Fixture Workers are a replay's claim; cards that came through a listener say which one.
            Text(text(WorkersPanel.noteKey(content))).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("worker.title"))
    }
}

struct WorkerCard: View {
    let row: WorkerCardRow
    let language: String
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private var tint: Color {
        switch row.state {
        case "ready": .green
        case "busy": .blue
        case "paused", "draining": .yellow
        default: .orange
        }
    }
    /// Concrete reasons, in the order the Worker reported them; never a generic "not ready".
    var reasons: [String] {
        var keys = row.blockers.map { "readiness.blocker." + $0 }
        if row.requirementsMismatched { keys.append("readiness.requirements.mismatched") }
        if row.state == "busy", let lease = row.lease, lease != "available" { keys.append("readiness.lease." + lease) }
        if row.state == "unknown", row.blockers.isEmpty { keys.append(row.lease.map { "readiness.lease." + $0 } ?? "readiness.noreport") }
        if row.state == "setupBlocked", keys.isEmpty { keys.append("worker.reason.none") }
        return keys
    }
    /// `worker.link.linked` or `worker.link.lost`; nil for a Worker no listener answered.
    var linkKey: String? { row.link.map { "worker.link." + $0 } }
    /// Said on a linked Worker's card while this Mac has no requirements to send: the Worker cannot
    /// know what the work needs, so it cannot be ready, and that is this Mac's side of it.
    var requirementsKey: String? { row.link != nil && row.requirementsSent == false ? "worker.requirements.notSent" : nil }
    /// The machine as it reported itself. Product names and versions, shown as sent.
    var machine: String? {
        guard row.link != nil, let reported = row.capabilities else { return nil }
        return [reported.architecture, "macOS " + reported.operatingSystem, "Xcode " + reported.xcode].joined(separator: " · ")
    }
    var accessibilityText: String {
        ([text("worker.state." + row.state), row.host] + (linkKey.map { [text($0)] } ?? []) + reasons.map(text)
            + (requirementsKey.map { [text($0)] } ?? [])).joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Label { Text(verbatim: row.host).font(.callout.weight(.semibold)).monospaced() } icon: {
                    Image(systemName: "laptopcomputer").accessibilityHidden(true)
                }
                Spacer()
                Text(text("worker.state." + row.state)).font(.caption2.weight(.medium)).foregroundStyle(tint)
            }
            HStack(spacing: 10) {
                if let linkKey { Text(text(linkKey)).foregroundStyle(row.link == "linked" ? .green : .orange) }
                Text(text(row.acceptsNewWork ? "worker.accepts" : "worker.refuses"))
                Text(text("worker.power." + row.power))
                if let age = row.ageSeconds { Text(PreviewStrings.age(age, language: language)).monospacedDigit() }
                ForEach(row.places, id: \.pool) { place in
                    Text(verbatim: place.pool + " ×\(place.count)").monospaced()
                }
            }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            if let machine { Text(verbatim: machine).font(.caption2).monospaced().foregroundStyle(.secondary).lineLimit(1) }
            if row.state == "stale" || row.state == "unavailable", let last = row.lastKnownState {
                Text(String(format: text("worker.lastKnown"), text("worker.state." + last))).font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(reasons, id: \.self) { key in
                Label(text(key), systemImage: "exclamationmark.circle").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            if let requirementsKey {
                Label(text(requirementsKey), systemImage: "info.circle").font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }
}

extension CardContent {
    /// The Studio card with the Worker machine cards beside it. The Studio overview stays unknown:
    /// Worker readiness claims nothing about the lease source or the Studio's capacity.
    static func workers(_ workers: WorkerContent) -> CardContent {
        var content = CardContent(headerKey: "Worker readiness", headerSymbol: "laptopcomputer", statusKey: "Unknown",
                                  detailKey: "worker.overview", noteKey: "worker.note",
                                  footerKey: "Readiness replay is not gate or landing evidence.",
                                  accessibilityKey: "worker.title", symbol: "questionmark.circle", jobCount: nil)
        // Cards that came through a listener say which one, ahead of the fixture wording above.
        if let link = workers.link {
            content.detailKey = "link." + link.source + ".overview"
            content.noteKey = WorkersPanel.noteKey(workers)
            content.footerKey = "link." + link.source + ".footer"
        }
        content.workers = workers
        return content
    }
}
