import SignalboxCore
import SwiftUI

// The Queues destination (S-04): two sections that never mix. Merge queues are work waiting to
// land, one block per queue owner, in that runner's own words. Resource waits are tickets waiting
// for a build place on this Mac, with their place in the lane and who holds what they wait for.
// A queued branch is never given a build position and a waiting ticket is never shown as queue
// work. `QueuesContent` is what the view renders and what a capture exports.
//
// Not recorded by the owners, shown as not recorded and never worked out: why a ticket is still
// waiting, a merge item's place in its queue, and who waits for the UI gate.

/// Which part of the window a card shows. `automatic` is the card as it was before S-04.
enum Destination: String, Equatable, CaseIterable {
    case automatic, overview, queues, inspector
    /// The destinations a person can pick between.
    static let offered: [Destination] = [.overview, .queues, .inspector]
    var titleKey: String {
        switch self {
        case .queues: "queues.title"
        case .inspector: "inspector.title"
        default: "Overview"
        }
    }
    /// What a window shows before anyone picks: what the launch asked for, else the pools when they
    /// are observed. A window that runs the Worker link keeps its link panel in front, as before.
    static func initial(_ content: CardContent, requested: Destination?) -> Destination {
        if let requested { return requested }
        return content.link == nil && content.resources != nil ? .overview : .automatic
    }
}

struct QueuesContent: Codable, Equatable {
    /// The five queue owners, in the report's own order. Every one always has a row.
    static let owners = ["exodrive", "lvla", "matter", "moon-cola", "yield"]
    static let ownerNames = ["exodrive": "Exodrive", "lvla": "LVLA", "matter": "Matter", "moon-cola": "Moon Cola", "yield": "YIELD"]
    static let notConfigured = "not_configured"
    static let reasons: Set<String> = ["not_configured", "publication_missing", "publication_unreadable", "malformed", "unsupported_format",
                                       "identity_mismatch", "unsupported_code_revision", "expired", "from_future", "partial",
                                       "adapterFailed", "schemaUnsupported", "notReported", "notObserved",
                                       "stale", "unavailable", "clockBeforeReceipt"]
    static let lanes: Set<String> = ["q-short", "q-front", "q", "q-gate"]

    struct MergeItem: Codable, Equatable {
        /// Core's queue kind: always `merge` here.
        let kind: String
        let branch: String
        let submittedCommit: String?
        /// The runner's own word for this branch, shown as itself. `unknown` here is that owner's word.
        let state: String
        /// The first line of the owner's detail, display text only.
        let detail: String?
        /// Nil while the owner publishes no order, or publishes one that is not a positive number. Never worked out here.
        let position: Int?
    }
    struct MergeQueue: Codable, Equatable, Identifiable {
        var id: String { owner }
        let owner: String
        /// `observed` or `unknown`, nothing else. Unknown is never empty and never healthy.
        let state: String
        let reason: String?
        /// The runner's own word (`running`, `stopped`, ...), or nil when it published none.
        let runnerState: String?
        /// True when the rows below are the owner's last word from an earlier publication.
        let lastKnown: Bool
        let ageSeconds: Int?
        let membershipComplete: Bool?
        let memberCount: Int?
        let items: [MergeItem]
        let ownerErrors: Int
    }
    struct Wait: Codable, Equatable, Identifiable {
        /// The owner's ticket name.
        let id: String
        /// Core's queue kind: always `resource` here.
        let kind: String
        let lane: String
        /// The pool the ticket waits for (`numbered` or `gate`).
        let pool: String
        /// 1-based place within its own lane, as the owner orders it.
        let lanePosition: Int?
        /// Tickets the owner serves first, or nil where the owner keeps no order (a landing gate).
        let ahead: Int?
        let ageSeconds: Int?
        let workload: String?
        let alsoNeeds: String?
        let admission: String?
        let state: String
        let liveness: String?
        /// The owner's wait cause. Nil today: it lives only in the waiting process's memory.
        let reason: String?
        /// Where the reason came from, in the owner's word: `not_recorded` today.
        let reasonSource: String
        /// Who holds the pool it waits for: each claim's label, or its slot name when it has none.
        let holders: [String]
    }
    struct Lane: Codable, Equatable, Identifiable {
        let id: String
        let state: String
        let count: Int?
        let truncated: Bool
    }
    /// `observed` when the queue report was read, else `unknown` with why.
    var mergeState: String
    var mergeReason: String?
    var merge: [MergeQueue]
    /// `observed` when the pool report was read, else `unknown` with why.
    var resourceState: String
    var resourceReason: String?
    var resourceLastKnown: Bool
    var resourceAgeSeconds: Int?
    var lanes: [Lane]
    var waits: [Wait]
    /// Pools whose owner keeps no waiter records at all: their waiters are unknown, not absent.
    var unrecordedPools: [String]

    static let notObserved = QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil,
                                           queues: nil, queueFailure: "notObserved", queueAgeSeconds: nil)

    /// Each report is the latest good one; its failure says the latest read was not it, and its age
    /// is then how long ago that good read was.
    init(pools: PoolReport?, poolFailure: String?, poolAgeSeconds: Int?,
         queues: QueueOwnerReport?, queueFailure: String?, queueAgeSeconds: Int?) {
        mergeState = queueFailure == nil ? "observed" : "unknown"
        mergeReason = queueFailure
        let reported = Dictionary((queues?.queues ?? []).map { ($0.owner, $0) }, uniquingKeysWith: { first, _ in first })
        let extra = (queues?.queues ?? []).map(\.owner).filter { !Self.owners.contains($0) }
        merge = (Self.owners + extra).map { owner in
            guard let row = reported[owner] else {
                return MergeQueue(owner: owner, state: "unknown", reason: queueFailure ?? "notReported", runnerState: nil, lastKnown: false,
                                  ageSeconds: nil, membershipComplete: nil, memberCount: nil, items: [], ownerErrors: 0)
            }
            // Only a row the report calls observed, in a report that was itself just read, is current.
            let current = queueFailure == nil && row.state == "observed" && row.current != nil
            let publication = row.current ?? row.lastKnown
            let items = (publication?.items ?? []).filter { $0.member ?? false }.map { item in
                MergeItem(kind: QueueKind.merge.rawValue, branch: item.branch, submittedCommit: item.submittedCommit,
                          state: item.state ?? "", detail: item.detail.flatMap(Self.firstLine), position: item.position?.value.flatMap(Self.place))
            }
            return MergeQueue(owner: owner, state: current ? "observed" : "unknown",
                              reason: current ? nil : queueFailure ?? row.reason ?? "notReported",
                              runnerState: publication?.runner?.state, lastKnown: !current && publication != nil,
                              ageSeconds: publication?.ageSeconds.map { Int($0) + (queueAgeSeconds ?? 0) },
                              membershipComplete: publication?.membership?.complete, memberCount: publication?.membership?.refs?.count,
                              items: items, ownerErrors: publication?.errors?.count ?? 0)
        }
        resourceState = poolFailure == nil ? "observed" : "unknown"
        resourceReason = poolFailure
        resourceLastKnown = poolFailure != nil && pools != nil
        resourceAgeSeconds = resourceLastKnown ? poolAgeSeconds : nil
        lanes = (pools?.resourceWaits.lanes ?? []).map { Lane(id: $0.id, state: $0.state, count: $0.count, truncated: $0.truncated ?? false) }
        let holders = Dictionary((pools?.pools ?? []).map { pool in
            (pool.id, (pool.slots ?? []).filter { $0.state != "idle" }.map { $0.holder?.label ?? $0.id })
        }, uniquingKeysWith: { first, _ in first })
        waits = (pools?.resourceWaits.tickets ?? []).map { ticket in
            Wait(id: ticket.ticket, kind: QueueKind.resource.rawValue, lane: ticket.lane, pool: ticket.waitsFor,
                 lanePosition: ticket.lanePosition.flatMap(Self.place), ahead: ticket.ahead, ageSeconds: ticket.ageSeconds.map { Int($0) + (poolAgeSeconds ?? 0) },
                 workload: ticket.workload, alsoNeeds: ticket.alsoNeeds, admission: ticket.admission, state: ticket.state,
                 liveness: ticket.liveness, reason: ticket.blocker?.value, reasonSource: ticket.blockerSource ?? "not_recorded",
                 holders: holders[ticket.waitsFor] ?? [])
        }
        unrecordedPools = (pools?.pools ?? []).filter { !$0.waits.recorded }.map(\.id)
    }

    /// Core's rule for a queue position: only a positive number its source gave is a place.
    private static func place(_ position: Int) -> Int? { position > 0 ? position : nil }
    private static func firstLine(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.isEmpty ? nil : String(line.prefix(160))
    }
    /// Branches queued to land, across every owner. Never added to `waits.count`.
    var mergeItemCount: Int { merge.reduce(0) { $0 + $1.items.count } }

    /// Sorted keys so two exports of one state are byte-identical.
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }
}

struct QueuesView: View {
    let content: QueuesContent
    var language = "en"
    /// A window scrolls; a render has no scroll view, so it caps its rows.
    var scrolling = false
    static let renderedItemLimit = 3
    /// Branch lines one capture has room for, across every queue.
    static let renderedItemBudget = 14
    static let renderedWaitLimit = 6
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    /// How many branches each queue lists in a capture: up to three each, then the room that is left, in order.
    static func itemLimits(_ queues: [QueuesContent.MergeQueue]) -> [Int] {
        var limits = queues.map { min($0.items.count, renderedItemLimit) }
        var spare = max(0, renderedItemBudget - limits.reduce(0, +))
        for index in queues.indices where spare > 0 {
            let more = min(queues[index].items.count - limits[index], spare)
            limits[index] += more; spare -= more
        }
        return limits
    }
    static func ownerName(_ owner: String) -> String { QueuesContent.ownerNames[owner] ?? owner }
    /// Why a queue or a section is unknown. A reason this app has no words for is shown as itself.
    static func reason(_ word: String, language: String = "en") -> String {
        QueuesContent.reasons.contains(word) ? PreviewStrings.text("queues.reason." + word, language: language) : word
    }
    static func lane(_ id: String, language: String = "en") -> String {
        QueuesContent.lanes.contains(id) ? PreviewStrings.text("queues.lane." + id, language: language) : id
    }
    /// One line saying what is known about a queue: its state, its runner's own word and its age.
    static func status(_ queue: QueuesContent.MergeQueue, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        var parts = [text("queues.state." + (queue.state == "observed" ? "observed" : "unknown"))]
        if let word = queue.reason { parts.append(Self.reason(word, language: language)) }
        parts.append(queue.runnerState.map { ResourceText.named("queues.runner", $0, language: language) } ?? text("queues.runner.unknown"))
        if let age = queue.ageSeconds {
            parts.append(ResourceText.named(queue.lastKnown ? "queues.lastKnown" : "queues.published", ResourceText.age(age, language: language), language: language))
        }
        return parts.joined(separator: " · ")
    }
    /// How many branches the runner read from the remote, or that it is not known.
    static func membership(_ queue: QueuesContent.MergeQueue, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        guard let count = queue.memberCount else { return text("queues.members.unknown") }
        var parts = [ResourceText.count("queues.members", count, language: language)]
        if queue.membershipComplete == false { parts.append(text("queues.members.incomplete")) }
        if queue.ownerErrors > 0 { parts.append(ResourceText.count("queues.errors", queue.ownerErrors, language: language)) }
        return parts.joined(separator: " · ")
    }
    static func position(_ item: QueuesContent.MergeItem, language: String = "en") -> String {
        item.position.map { ResourceText.count("queues.position", $0, language: language) }
            ?? PreviewStrings.text("queues.position.unpublished", language: language)
    }
    /// A ticket's place: its place in its lane and how many the owner serves first, where recorded.
    static func place(_ wait: QueuesContent.Wait, language: String = "en") -> String {
        var parts = [lane(wait.lane, language: language)]
        if let position = wait.lanePosition { parts.append(ResourceText.count("queues.wait.position", position, language: language)) }
        parts.append(wait.ahead.map { ResourceText.count("queues.wait.ahead", $0, language: language) }
            ?? PreviewStrings.text("queues.wait.ahead.unrecorded", language: language))
        return parts.joined(separator: " · ")
    }
    static func holders(_ wait: QueuesContent.Wait, language: String = "en") -> String {
        let pool = ResourceText.pool(wait.pool, language: language)
        guard !wait.holders.isEmpty else { return ResourceText.named("queues.wait.heldBy.none", pool, language: language) }
        let shown = wait.holders.prefix(3).joined(separator: ", ") + (wait.holders.count > 3 ? " +\(wait.holders.count - 3)" : "")
        return String(format: PreviewStrings.text("queues.wait.heldBy", language: language), locale: Locale(identifier: language), pool, shown)
    }
    static func waitReason(_ wait: QueuesContent.Wait, language: String = "en") -> String {
        wait.reason.map { ResourceText.named("queues.wait.reason", $0, language: language) }
            ?? PreviewStrings.text("queues.wait.reason.unrecorded", language: language)
    }
    static func accessibilityText(_ queue: QueuesContent.MergeQueue, language: String = "en") -> String {
        [ownerName(queue.owner), status(queue, language: language), membership(queue, language: language)].joined(separator: ", ")
    }
    static func accessibilityText(_ wait: QueuesContent.Wait, language: String = "en") -> String {
        [place(wait, language: language), holders(wait, language: language), waitReason(wait, language: language)].joined(separator: ", ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            section("queues.merge.title", "queues.merge.subtitle", symbol: "arrow.triangle.merge") { mergeRows }
            section("queues.resource.title", "queues.resource.subtitle", symbol: "hourglass") { resourceRows }
                .frame(width: 430)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("queues.accessibility"))
    }
    private func section<Rows: View>(_ title: String, _ subtitle: String, symbol: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(text(title), systemImage: symbol).font(.headline)
            Text(text(subtitle)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if scrolling { ScrollView { rows() } } else { rows() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text(title))
    }
    private var mergeRows: some View {
        let limits = Self.itemLimits(content.merge)
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(content.merge.enumerated()), id: \.element.id) { index, queue in
                let items = scrolling ? queue.items : Array(queue.items.prefix(limits[index]))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: Self.ownerName(queue.owner)).font(.caption.weight(.semibold))
                    Text(verbatim: Self.status(queue, language: language)).font(.caption2).monospacedDigit()
                        .foregroundStyle(queue.state == "observed" ? Color.secondary : Color.orange).lineLimit(2)
                    Text(verbatim: Self.membership(queue, language: language)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            // Branch names and runner states are display data from the source, shown verbatim.
                            Text(verbatim: item.branch).monospaced().lineLimit(1)
                            Text(verbatim: item.state).fontWeight(.medium)
                            Spacer()
                            Text(verbatim: Self.position(item, language: language)).foregroundStyle(.secondary).lineLimit(1)
                        }.font(.caption2)
                    }
                    if queue.items.count > items.count {
                        Text(ResourceText.count("gate.more", queue.items.count - items.count, language: language)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Self.accessibilityText(queue, language: language))
            }
        }
    }
    private var resourceRows: some View {
        let waits = scrolling ? content.waits : Array(content.waits.prefix(Self.renderedWaitLimit))
        return VStack(alignment: .leading, spacing: 5) {
            if content.resourceState != "observed" {
                Label(Self.reason(content.resourceReason ?? "adapterFailed", language: language), systemImage: "questionmark.circle")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if content.resourceLastKnown, let age = content.resourceAgeSeconds {
                Text(ResourceText.named("pools.lastKnown", ResourceText.age(age, language: language), language: language)).font(.caption2).foregroundStyle(.orange)
            }
            if !content.lanes.isEmpty {
                Text(verbatim: content.lanes.map { lane in
                    Self.lane(lane.id, language: language) + ": " + (lane.count.map { ResourceText.count("queues.lane.count", $0, language: language) }
                        ?? text("queues.state.unknown"))
                }.joined(separator: " · ")).font(.caption2).monospacedDigit().foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if content.resourceState == "observed" && content.waits.isEmpty {
                Text(text("queues.resource.empty")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(waits) { wait in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: Self.place(wait, language: language)).font(.caption2.weight(.medium)).monospacedDigit().lineLimit(1)
                        Spacer()
                        if let age = wait.ageSeconds { Text(verbatim: ResourceText.age(age, language: language)).font(.caption2).monospacedDigit().foregroundStyle(.secondary) }
                    }
                    Text(verbatim: Self.holders(wait, language: language)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Text(verbatim: ([Self.waitReason(wait, language: language)]
                        + (wait.admission == "exclusive" ? [text("queues.wait.exclusive")] : [])
                        + (wait.alsoNeeds == "render" ? [text("queues.wait.alsoNeeds")] : [])
                        + (wait.state == "waiting" ? [] : [text("queues.wait.unknown")])).joined(separator: " · "))
                        .font(.caption2).foregroundStyle(wait.state == "waiting" ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Self.accessibilityText(wait, language: language))
            }
            if content.waits.count > waits.count {
                Text(ResourceText.count("gate.more", content.waits.count - waits.count, language: language)).font(.caption2).foregroundStyle(.secondary)
            }
            if !content.unrecordedPools.isEmpty {
                Text(ResourceText.named("queues.resource.unrecorded", content.unrecordedPools.map { ResourceText.pool($0, language: language) }.joined(separator: ", "),
                                        language: language)).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text(text("queues.note")).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension CardContent {
    /// The card as one destination shows it. Asking for the pools or the queues of a source that
    /// observes neither shows an honest unknown, never another panel in their place.
    func showing(_ destination: Destination?) -> CardContent {
        var content = self
        content.destination = destination ?? .automatic
        if content.destination == .overview && content.resources == nil { content.resources = .notObserved }
        if content.destination == .overview && content.devices == nil { content.devices = .notObserved }
        if content.destination == .queues && content.queues == nil { content.queues = .notObserved }
        return content
    }
}
