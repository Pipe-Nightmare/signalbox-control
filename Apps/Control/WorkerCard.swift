import SwiftUI

// Worker machine cards: one native card per Worker host with its eligibility, the concrete reasons it
// cannot take new work, and the places it reports. The exported view model (`WorkerContent`) is what
// this renders, so a capture and its JSON cannot disagree. Public values only.
struct WorkersPanel: View {
    let content: WorkerContent
    var language = "en"
    static let renderedRowLimit = 6
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text("worker.title")).font(.headline)
            if content.workers.isEmpty { Text(text("worker.empty")).foregroundStyle(.secondary) }
            ForEach(Array(content.workers.prefix(Self.renderedRowLimit))) { row in
                WorkerCard(row: row, language: language)
            }
            Text(String(format: PreviewStrings.text("worker.places", language: language),
                        locale: Locale(identifier: language), content.capacity.workerPlaces))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            Text(text("worker.note")).font(.caption).foregroundStyle(.secondary)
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
    var accessibilityText: String {
        ([text("worker.state." + row.state), row.host] + reasons.map(text)).joined(separator: ", ")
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
                Text(text(row.acceptsNewWork ? "worker.accepts" : "worker.refuses"))
                Text(text("worker.power." + row.power))
                if let age = row.ageSeconds { Text(PreviewStrings.age(age, language: language)).monospacedDigit() }
                ForEach(row.places, id: \.pool) { place in
                    Text(verbatim: place.pool + " ×\(place.count)").monospaced()
                }
            }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            if row.state == "stale", let last = row.lastKnownState {
                Text(String(format: text("worker.lastKnown"), text("worker.state." + last))).font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(reasons, id: \.self) { key in
                Label(text(key), systemImage: "exclamationmark.circle").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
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
        content.workers = workers
        return content
    }
}
