import SwiftUI

// Worker machine cards: one native card per Worker host with its eligibility, the concrete reasons it
// cannot take new work, and the places it reports. The exported view model (`WorkerContent`) is what
// this renders, so a capture and its JSON cannot disagree. Public values only. A Worker whose reports
// came over the link listener (S-22) also says whether its link is up, what machine it reported, and
// that this Mac has sent it no requirements, which is why it cannot be ready yet.
//
// Since S-50 the readiness panel draws each Worker as a track under the Studio's (`MachineTrack.worker`), its state, symbol
// and reasons at the head as this card gives them, and the overview draws the link's Workers the same way. The link panel
// keeps a card per Worker beside its pairing requests. Since S-131 the iPad compiles the card's words for a viewer's Worker rows;
// the readiness panel and its card stay the Mac's.
//
// Drawn like the overview (S-39): cards sit on the card's one surface parted by hairlines, words are in the four
// type styles, and colours are the palette's roles. A state is told apart by its own symbol and word, never by colour alone.
#if os(macOS)
struct WorkersPanel: View {
    let content: WorkerContent
    var language = "en"
    static let renderedRowLimit = 6
    static func noteKey(_ content: WorkerContent) -> String { content.link.map { "link." + $0.source + ".reports.note" } ?? "worker.note" }
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text("worker.title")).typeStyle(.title)
            if let link = content.link {
                // A replay's listener is shown only while it listens, so its antenna pulses wherever it is shown (S-62).
                Label {
                    Text(PairingView.listening(link, language: language))
                } icon: {
                    Image(systemName: SymbolMotion.antennaSymbol).symbolEffect(.variableColor.iterative, isActive: SymbolMotion.antennaMoves(link))
                }
                .foregroundStyle(Palette.secondaryText.color)
            }
            // The Studio's track first, by its head: a readiness replay reads none of the Studio's pools, so it is drawn
            // broken. Each paired Worker's track goes under it (S-50).
            MachineTrackView(track: MachineTrack.studio(.notObserved, devices: nil), language: language, headOnly: true)
            if content.workers.isEmpty { Text(text("worker.empty")).foregroundStyle(Palette.secondaryText.color) }
            ForEach(Array(MachineTrack.workers(content).prefix(Self.renderedRowLimit))) { track in
                Hairline()
                MachineTrackView(track: track, language: language)
            }
            Hairline()
            Text(String(format: PreviewStrings.text("worker.places", language: language),
                        locale: Locale(identifier: language), content.capacity.workerPlaces))
                .foregroundStyle(Palette.secondaryText.color)
            // Fixture Workers are a replay's claim; cards that came through a listener say which one.
            Text(text(WorkersPanel.noteKey(content))).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("worker.title"))
    }
}
#endif

struct WorkerCard: View {
    let row: WorkerCardRow
    let language: String
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    /// The role a state's word is drawn in. Ready and busy are plain, paused and draining quiet, stale the stale role, an
    /// unread report unconfirmed, and a Worker in the way of work asks for attention. Two states may share a role; no two
    /// share a symbol or a word.
    static func role(_ state: String) -> Palette {
        switch state {
        case "ready", "busy": .text
        case "paused", "draining": .secondaryText
        case "stale": .stale
        case "unknown": .unconfirmed
        default: .attention
        }
    }
    /// Each state's own symbol, beside its word. A state this app has no word for is shown as unknown.
    static func symbol(_ state: String) -> String {
        switch state {
        case "ready": "checkmark.circle"
        case "busy": "gearshape.2"
        case "paused": "pause.circle"
        case "draining": "hourglass"
        case "stale": "clock.badge.exclamationmark"
        case "unavailable": "exclamationmark.triangle"
        case "setupBlocked": "wrench.and.screwdriver"
        default: "questionmark.circle"
        }
    }
    /// A link that answers is plain; one lost, stale or not connected asks for attention.
    static func linkRole(_ link: String) -> Palette { link == "linked" ? .text : .attention }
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
                Label { Text(verbatim: row.host).typeStyle(.identifier) } icon: {
                    Image(systemName: "laptopcomputer").accessibilityHidden(true)
                }
                Spacer()
                Label(text("worker.state." + row.state), systemImage: Self.symbol(row.state)).foregroundStyle(Self.role(row.state).color)
            }
            HStack(spacing: 10) {
                if let linkKey, let link = row.link { Text(text(linkKey)).foregroundStyle(Self.linkRole(link).color) }
                Text(text(row.acceptsNewWork ? "worker.accepts" : "worker.refuses"))
                Text(text("worker.power." + row.power))
                if let age = row.ageSeconds { Text(PreviewStrings.age(age, language: language)) }
                ForEach(row.places, id: \.pool) { place in
                    Text(verbatim: place.pool + " ×\(place.count)").typeStyle(.identifier)
                }
            }.foregroundStyle(Palette.secondaryText.color).lineLimit(1)
            if let machine { Text(verbatim: machine).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color).lineLimit(1) }
            if row.state == "stale" || row.state == "unavailable", let last = row.lastKnownState {
                Text(String(format: text("worker.lastKnown"), text("worker.state." + last))).foregroundStyle(Palette.secondaryText.color)
            }
            ForEach(reasons, id: \.self) { key in
                Label(text(key), systemImage: "exclamationmark.circle").foregroundStyle(Palette.secondaryText.color).lineLimit(1)
            }
            if let requirementsKey {
                Label(text(requirementsKey), systemImage: "info.circle").foregroundStyle(Palette.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }
}

#if os(macOS)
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
#endif
