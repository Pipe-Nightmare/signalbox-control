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
/// Since S-65 `overview` is the one screen: the pools, their waiting tickets and the merge queues together. Since S-115 it
/// is the Studio board every window opens on, and `machines` is the Worker link's setup: the link panel beside the host,
/// one selection away from the board's Machines entry and one back.
enum Destination: String, Equatable, CaseIterable {
    case automatic, overview, queues, inspector, machines
    /// The places a person can pick between in the window's view switch: none since S-66, where the inspector became the
    /// sidebar a selected place opens and the switch went. S-71's shortcuts reach the views without it.
    static let offered: [Destination] = []
    /// What `--destination` may name for a capture: every place offered, and the queues alone, which is a capture
    /// region and no longer a place in the app (S-65), and the link's setup as Machines opens it (S-115).
    static let captured: [Destination] = [.overview, .queues, .inspector, .machines]
    /// Where a window goes for a destination. The queues are no longer a place in the app, so a window asked for
    /// them opens the one screen, which holds them.
    var windowed: Destination { self == .queues ? .overview : self }
    var titleKey: String {
        switch self {
        case .queues: "queues.title"
        case .inspector: "inspector.title"
        default: "Overview"
        }
    }
    /// What a window shows before anyone picks: what the launch asked for, else the Studio board (S-115), whatever the
    /// reading holds. A Worker link, its pairing requests and a listener that could not bind never displace the board: their
    /// setup is one selection away in Machines. Before the first successful read, and after a reconnect, the board says its
    /// places are unavailable rather than showing another panel in their place.
    #if os(macOS)
    static func initial(_ content: CardContent, requested: Destination?) -> Destination {
        requested?.windowed ?? .overview
    }
    #endif
}

struct QueuesContent: Codable, Equatable {
    static let ownerNames = ["exodrive": "Exodrive", "lvla": "LVLA", "matter": "Matter", "moon-cola": "Moon Cola", "yield": "YIELD"]
    static let reasons: Set<String> = ["not_configured", "publication_missing", "publication_unreadable", "malformed", "unsupported_format",
                                       "identity_mismatch", "unsupported_code_revision", "expired", "from_future", "partial",
                                       "adapterFailed", "schemaUnsupported", "notReported", "notObserved",
                                       "stale", "unavailable", "clockBeforeReceipt"]
    static let lanes: Set<String> = ["q-short", "q-front", "q", "q-gate"]
    /// The runner state words that mean Greg must act on the branch (S-46). This is the only definition: the queues
    /// view and S-73's notices both read it, and no word joins it without a ruling. Every other word, one this app
    /// has never seen included, stays neutral and is shown as itself.
    static let attentionStates: Set<String> = ["needs-intervention", "conflict"]
    static func needsAttention(_ state: String) -> Bool { attentionStates.contains(state) }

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
        /// True when `state` is on `QueuesContent.attentionStates` (S-46). Always worked out from the state, never
        /// read back from an export, so an older snapshot without it still reads and the list stays the one definition.
        let needsAttention: Bool

        init(kind: String, branch: String, submittedCommit: String?, state: String, detail: String?, position: Int?) {
            self.kind = kind; self.branch = branch; self.submittedCommit = submittedCommit
            self.state = state; self.detail = detail; self.position = position
            needsAttention = QueuesContent.needsAttention(state)
        }
        private enum CodingKeys: String, CodingKey { case kind, branch, submittedCommit, state, detail, position, needsAttention }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.init(kind: try values.decode(String.self, forKey: .kind), branch: try values.decode(String.self, forKey: .branch),
                      submittedCommit: try values.decodeIfPresent(String.self, forKey: .submittedCommit),
                      state: try values.decode(String.self, forKey: .state), detail: try values.decodeIfPresent(String.self, forKey: .detail),
                      position: try values.decodeIfPresent(Int.self, forKey: .position))
        }
    }
    struct MergeRow {
        enum Group {
            case batch
            case waiting(Int)
            case held(String)
            case other

            var heading: String? {
                switch self {
                case .waiting: "queues.waiting.title"
                case .held: "queues.held.title"
                case .batch, .other: nil
                }
            }
        }

        let item: MergeItem
        let group: Group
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
        /// The process ID of the runner holding this queue's lock, from a publication read now (S-72). Nil for a queue shown
        /// from its last word or not read: an old runner's number names nobody now.
        var runnerPID: Int32? = nil
        var batch: RunnerPublication.Batch? = nil
        var runnerVersion: String? = nil
        var readError: String? = nil

        var waiting: [String]? = nil
        var held: [RunnerPublication.Held]? = nil
        var lastRed: RunnerPublication.LastRed? = nil
        var lastRedAgeSeconds: Int? = nil
        var proseLane: RunnerPublication.ProseLane? = nil
        /// Raw IDs of the build-lease places whose holder names this runner and batch (S-82).
        var heldPlaces: [String]? = nil

        var visibleProseLane: RunnerPublication.ProseLane? {
            guard let proseLane, proseLane.state != "idle" else { return nil }
            if let branch = proseLane.branch, batch?.members.contains(branch) == true,
               items.contains(where: { $0.branch == branch }) {
                return .init(state: proseLane.state, branch: nil)
            }
            return proseLane
        }

        var rows: (batch: [MergeRow], waiting: [MergeRow], held: [MergeRow], other: [MergeRow]) {
            var remaining = Dictionary(items.map { ($0.branch, $0) }, uniquingKeysWith: { first, _ in first })
            let batchRows = (batch?.members ?? []).compactMap { branch in
                remaining.removeValue(forKey: branch).map { MergeRow(item: $0, group: .batch) }
            }
            if let branch = visibleProseLane?.branch {
                remaining.removeValue(forKey: branch)
            }
            // The place comes from the published index, even if an earlier entry is skipped.
            let waitingRows = (waiting ?? []).enumerated().compactMap { index, branch in
                remaining.removeValue(forKey: branch).map { MergeRow(item: $0, group: .waiting(index + 1)) }
            }
            let heldRows = (held ?? []).compactMap { entry in
                remaining.removeValue(forKey: entry.branch).map { MergeRow(item: $0, group: .held(entry.behind)) }
            }
            let otherRows = items.compactMap { item in
                remaining.removeValue(forKey: item.branch).map { MergeRow(item: $0, group: .other) }
            }
            return (batchRows, waitingRows, heldRows, otherRows)
        }

        var renderedItemCount: Int {
            let rows = rows
            return min(rows.batch.count, QueuesView.renderedItemLimit) + rows.waiting.count + rows.held.count + rows.other.count
        }

        var branchCount: Int { Set(items.map(\.branch)).count }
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
        /// The waiting process and when it started, where the ticket's record names them (S-55). They tie the ticket
        /// to the place it is admitted to (`PoolMotion.admissions`) and are never shown.
        var processID: Int32? = nil
        var processStart: String? = nil
        /// The free text the waiting process gave its ticket, as the owner reported it, or nil where it gave none (B-39).
        /// Read as a holder's label is (`WorkLabel`); it titles the ticket on the board and never replaces its name.
        var label: String? = nil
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
                                           merge: [], mergeReason: "notObserved")

    init(pools: PoolReport?, poolFailure: String?, poolAgeSeconds: Int?, runners: [RunnerObservation]) {
        let merge = runners.map { reading in
            let current = reading.reason == nil
            let publication = reading.publication
            let items = (publication?.items ?? []).filter(\.member).map { item in
                MergeItem(kind: QueueKind.merge.rawValue, branch: item.branch, submittedCommit: item.submittedCommit,
                          state: item.state, detail: Self.firstLine(item.detail), position: item.position?.value.flatMap(Self.place))
            }
            return MergeQueue(owner: reading.owner, state: current ? "observed" : "unknown", reason: reading.reason,
                              runnerState: publication?.runner.state, lastKnown: !current && publication != nil,
                              ageSeconds: reading.ageSeconds, membershipComplete: publication?.membership.complete,
                              memberCount: publication?.membership.refs.count, items: items, ownerErrors: 0,
                              runnerPID: current ? publication?.authority.pid : nil, batch: publication?.batch,
                              runnerVersion: publication?.source.version, readError: reading.readError,
                              waiting: publication?.waiting, held: publication?.held, lastRed: publication?.lastRed,
                              lastRedAgeSeconds: reading.lastRedAgeSeconds, proseLane: publication?.proseLane)
        }
        self.init(pools: pools, poolFailure: poolFailure, poolAgeSeconds: poolAgeSeconds, merge: merge, mergeReason: nil)
    }

    private init(pools: PoolReport?, poolFailure: String?, poolAgeSeconds: Int?, merge: [MergeQueue], mergeReason: String?) {
        mergeState = mergeReason == nil ? "observed" : "unknown"
        self.mergeReason = mergeReason
        self.merge = merge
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
                 holders: holders[ticket.waitsFor] ?? [], processID: ticket.identity?.value?.pid,
                 processStart: ticket.identity?.value?.processStart?.value, label: ticket.label?.value)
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
    var mergeItemCount: Int { merge.reduce(0) { $0 + $1.branchCount } }

    /// Sorted keys so two exports of one state are byte-identical.
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }
}

// MARK: - The board's waiting line (S-118)

/// The resource tickets as the board's one line under its places (S-118, STUDIO-BOARD.md § Work): "6 waiting", then each
/// ticket in the owner's order with its observed wait age, a ticket for a reserved pool naming that pool. It is projected
/// from the resource waits alone: a branch queued to land is merge work and is never a wait here, nor counted in it.
///
/// What the line says of an empty list is what was read: "No builds waiting" only where the pool report was read now and
/// the numbered pool records its waiters. A pool report that could not be read, one kept from an earlier read, and an owner
/// that records no waiters for the numbered pool each say so in their own words, and none of them is "none".
///
/// Each entry keeps its owner's ticket name as its identity, so a ticket admitted to a place (D-26, `PoolMotion.admissions`)
/// leaves the line as exactly that one entry. A ticket whose waiting process labelled it is titled by that label's project,
/// as a tile is (B-39): "harbour-mac 30 s". Its full label and its ticket name stay in its spoken words, hover and full list. Its position and reason are the queue section's own words: a reason the owner
/// does not record is said to be not recorded, never guessed.
struct WaitingLine: Equatable {
    enum State: String, Equatable {
        /// Read now, with at least one ticket.
        case waiting
        /// Read now, no ticket, and the numbered pool records its waiters: the one honest "No builds waiting".
        case none
        /// Read now, no ticket, but the owner records no waiters for the numbered pool: unknown, not none.
        case unrecorded
        /// The pool report could not be read and nothing earlier was kept.
        case unread
        /// The tickets of an earlier read, kept after a failed read.
        case lastKnown
    }
    struct Entry: Equatable, Identifiable {
        /// The owner's ticket name: the entry's identity, and what an admission names.
        let id: String
        /// What the line shows for the ticket: its label's heading, the project where the label names one (B-39), or the
        /// ticket's own name where the waiting process gave no label.
        let title: String
        /// The ticket's label as its waiting process wrote it, or nil where it gave none.
        let label: String?
        /// The pool a ticket for a reserved pool waits for, by name. Nil for the numbered pool's tickets.
        let pool: String?
        /// The observed wait age, or nil where the owner gives none.
        let age: String?
        /// Its place in its lane and how many are served first, as the queue section says it.
        let place: String
        /// Why it waits, as the owner records it, or that the owner does not record it.
        let reason: String
        /// The owner cannot say this ticket is waiting (`state` is not `waiting`).
        let unsure: Bool
        /// The entry as it is heard: its name, its pool where it is reserved, and how long it has waited.
        let spoken: String
        /// What the full list shows under the entry: its position, then its reason.
        var detail: [String] { [place, reason] }
        /// What names the ticket beyond its title, for the hover and the full list: its whole label where that says more than
        /// the title, then its ticket name. Empty for a ticket titled by its own name.
        var names: [String] {
            guard title != id else { return [] }
            return ([label == title ? nil : label, id] as [String?]).compactMap { $0 }
        }
    }
    let state: State
    /// "6 waiting", "No builds waiting" and so on: the line's first words.
    let heading: String
    /// Every ticket, in the order the owner published them. The line draws as many as fit and folds the rest.
    let entries: [Entry]

    static let countKey = "board.waits.count", noneKey = "board.waits.none", unrecordedKey = "board.waits.unrecorded"
    static let unreadKey = "board.waits.unread", lastKnownKey = "board.waits.lastKnown", waitedKey = "board.waits.waited"
    static let moreKey = "board.waits.more", moreSpokenKey = "board.waits.more.spoken", listTitleKey = "board.waits.list.title"
    /// Every catalog key the line reads.
    static let keys = [countKey, noneKey, unrecordedKey, unreadKey, lastKnownKey, waitedKey, moreKey, moreSpokenKey, listTitleKey]

    /// The line for one reading: the queues' resource waits and the numbered pool of the same read. Nil queues are no read.
    static func line(_ queues: QueuesContent?, numbered: ResourceRowsContent.Pool?, language: String = "en") -> WaitingLine {
        let text = { PreviewStrings.text($0, language: language) }
        guard let queues else { return WaitingLine(state: .unread, heading: text(unreadKey), entries: []) }
        let entries = queues.waits.map { entry($0, numbered: numbered?.id, language: language) }
        if queues.resourceState != "observed" {
            guard queues.resourceLastKnown else { return WaitingLine(state: .unread, heading: text(unreadKey), entries: []) }
            return WaitingLine(state: .lastKnown, heading: ResourceText.count(lastKnownKey, entries.count, language: language), entries: entries)
        }
        guard entries.isEmpty else {
            return WaitingLine(state: .waiting, heading: ResourceText.count(countKey, entries.count, language: language), entries: entries)
        }
        let recorded = numbered.map { $0.waitsRecorded && !queues.unrecordedPools.contains($0.id) } ?? false
        return recorded ? WaitingLine(state: .none, heading: text(noneKey), entries: [])
            : WaitingLine(state: .unrecorded, heading: text(unrecordedKey), entries: [])
    }
    static func entry(_ wait: QueuesContent.Wait, numbered: String?, language: String = "en") -> Entry {
        let pool = wait.pool == numbered ? nil : ResourceText.pool(wait.pool, language: language)
        let age = wait.ageSeconds.map { ResourceText.age($0, language: language) }
        let label = wait.label.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let title = label.map { WorkLabel($0).heading } ?? wait.id
        // A labelled ticket is heard by its title and then its ticket name, so it is never known only by its project.
        let spoken = ([title, title == wait.id ? nil : wait.id, pool, age.map { ResourceText.named(waitedKey, $0, language: language) }]
                      as [String?]).compactMap { $0 }
        return Entry(id: wait.id, title: title, label: label, pool: pool, age: age, place: QueuesView.place(wait, language: language),
                     reason: QueuesView.waitReason(wait, language: language), unsure: wait.state != "waiting",
                     spoken: spoken.joined(separator: ", "))
    }
    /// The fold after the first `shown` entries: "+2 more", or nil where every entry is shown.
    func more(showing shown: Int, language: String = "en") -> String? {
        entries.count > shown ? ResourceText.count(Self.moreKey, entries.count - shown, language: language) : nil
    }
    /// The fold as it is heard, where it opens the full list: "Show all 6 waiting".
    func moreSpoken(language: String = "en") -> String { ResourceText.count(Self.moreSpokenKey, entries.count, language: language) }
    /// The line as it is heard with the first `shown` entries drawn: its heading, those entries, then the fold.
    func spoken(showing shown: Int, language: String = "en") -> String {
        ([heading] + entries.prefix(shown).map(\.spoken) + [more(showing: shown, language: language)].compactMap { $0 }).joined(separator: ", ")
    }
    /// The role the heading is drawn in: text while tickets are read now, the secondary text of an empty or unrecorded line,
    /// stale for a kept read and attention for none at all.
    var headingRole: Palette {
        switch state {
        case .waiting: .text
        case .none, .unrecorded: .secondaryText
        case .unread: .attention
        case .lastKnown: .stale
        }
    }
}

// The queue reading's words are shared with the iPad (S-89); the window's view of them is the Mac's (below).
struct QueuesView {
    let content: QueuesContent
    var language = "en"
    /// A window scrolls; a render has no scroll view, so it caps its rows.
    var scrolling = false
    static let renderedItemLimit = 3
    /// Branch lines one capture has room for, across every queue.
    static let renderedItemBudget = 14
    static let renderedWaitLimit = 6
    /// What the resource waits' section says under its title: this Mac's waits, or the Studio's in the remote window (S-88).
    var resourceSubtitle = "queues.resource.subtitle"
    /// Whether the merge queues' section is drawn beside the waits. The remote window draws its runners as the board's rows
    /// (S-120) above the waits instead.
    var showsMerge = true
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    /// How many branches each queue lists in a capture: up to three each, then the room that is left, in order.
    static func itemLimits(_ queues: [QueuesContent.MergeQueue]) -> [Int] {
        var limits = queues.map { min($0.renderedItemCount, renderedItemLimit) }
        var spare = max(0, renderedItemBudget - limits.reduce(0, +))
        for index in queues.indices where spare > 0 {
            let more = min(queues[index].renderedItemCount - limits[index], spare)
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
    /// One line saying what is known about a queue: its state, its runner's own word and its age. A queue showing its
    /// last word says that once, in its stale mark (S-45), so this line keeps only why and its runner's word.
    static func status(_ queue: QueuesContent.MergeQueue, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        var parts = queue.lastKnown ? [] : [text("queues.state." + (queue.state == "observed" ? "observed" : "unknown"))]
        // "Stale" is the mark's own word; any other reason is why the queue's last word is all there is.
        if let word = queue.reason, !(queue.lastKnown && word == "stale") { parts.append(Self.reason(word, language: language)) }
        if let readError = queue.readError { parts.append(readError) }
        parts.append(queue.runnerState.map { ResourceText.named("queues.runner", $0, language: language) } ?? text("queues.runner.unknown"))
        if let version = queue.runnerVersion { parts.append(version) }
        if let age = queue.ageSeconds, !queue.lastKnown {
            parts.append(ResourceText.named("queues.published", ResourceText.age(age, language: language), language: language))
        }
        return parts.joined(separator: " · ")
    }
    static func batchLine(_ queue: QueuesContent.MergeQueue, language: String = "en") -> String? {
        guard let batch = queue.batch else { return nil }
        var parts = [ResourceText.named("queues.batch.id", batch.id, language: language), batch.tier,
                     ResourceText.count("queues.batch.members", queue.rows.batch.count, language: language)]
        if let gate = batch.gate {
            parts.append(gate.stage)
            parts.append(ResourceText.running(gate.seconds(publicationAge: queue.lastKnown ? nil : queue.ageSeconds), language: language))
            if let places = queue.heldPlaces, !places.isEmpty {
                let names = places.map { SlotName.held($0, owner: queue.owner, language: language) }
                parts.append(ResourceText.named("queues.batch.slots", names.joined(separator: ", "), language: language))
            }
        } else {
            parts.append(PreviewStrings.text("queues.batch.notGating", language: language))
        }
        return parts.joined(separator: " · ")
    }

    struct LastRedLines {
        let heading: String
        let testIDs: ArraySlice<String>
        let more: String?
        let rejection: String

        var spoken: [String] { [heading] + testIDs + [more, rejection].compactMap { $0 } }
    }

    static func lastRedLines(_ queue: QueuesContent.MergeQueue, language: String = "en") -> LastRedLines? {
        guard let red = queue.lastRed else { return nil }
        let batch = ResourceText.named("queues.red.batch", red.batch, language: language)
        let age = queue.lastRedAgeSeconds.map {
            ResourceText.named("queues.red.age", ResourceText.age($0, language: language), language: language)
        }
        let shown = red.failingTests.prefix(3)
        let rest = red.failingTests.count - shown.count
        let more = rest > 0 ? ResourceText.count("queues.more", rest, language: language) : nil
        let rejection = red.rejected.map { ResourceText.named("queues.red.rejected", $0, language: language) }
            ?? PreviewStrings.text("queues.red.noneRejected", language: language)
        return LastRedLines(heading: [batch, age].compactMap { $0 }.joined(separator: " · "), testIDs: shown,
                            more: more, rejection: rejection)
    }
    /// The one stale mark a queue showing its last word carries on its header (S-45): its symbol, the word and the age.
    /// None while the queue is current, and none on a queue with no last word, which reads unknown instead.
    static func staleMark(_ queue: QueuesContent.MergeQueue, language: String = "en") -> String? {
        guard queue.lastKnown else { return nil }
        guard let age = queue.ageSeconds else { return PreviewStrings.text("queues.stale.undated", language: language) }
        return ResourceText.named("queues.stale", ResourceText.age(age, language: language), language: language)
    }
    static let staleSymbol = FreshnessStrip.symbol(SourceAge.stale)
    /// The line under a queue's name when its owner publishes no order for any branch it lists (S-45). A queue with no
    /// branches, or one that could not be read, has none: there it would claim what is not known.
    static func orderLine(_ queue: QueuesContent.MergeQueue, language: String = "en") -> String? {
        guard queue.waiting == nil, !queue.items.isEmpty, queue.items.allSatisfy({ $0.position == nil }) else { return nil }
        return PreviewStrings.text("queues.position.unpublished", language: language)
    }
    /// The symbol an item that needs him carries beside its owner's word, and its queue's count beside its name (S-46).
    static let attentionSymbol = "exclamationmark.circle"
    /// What a branch that needs him carries beside its owner's word: the symbol and a short gloss, never in its place.
    /// Nil for every other branch, which stays neutral.
    static func attentionMark(_ item: QueuesContent.MergeItem, language: String = "en") -> (symbol: String, text: String)? {
        item.needsAttention ? (attentionSymbol, PreviewStrings.text("queues.attention.gloss", language: language)) : nil
    }
    /// How many of a queue's branches need him, said under its name so a long queue still tells. None at none.
    static func attentionCount(_ queue: QueuesContent.MergeQueue, language: String = "en") -> String? {
        let count = queue.items.filter(\.needsAttention).count
        return count == 0 ? nil : ResourceText.count("queues.attention.count", count, language: language)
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
    /// What a branch's row says of its place in `queue`: its place, or that it has none where others do. Where no branch
    /// has one, the queue's header says so once and the row says nothing (S-45).
    static func position(_ item: QueuesContent.MergeItem, in queue: QueuesContent.MergeQueue, language: String = "en") -> String? {
        guard queue.waiting == nil, orderLine(queue) == nil else { return nil }
        return position(item, language: language)
    }
    static func rowDetail(_ row: QueuesContent.MergeRow, in queue: QueuesContent.MergeQueue, language: String = "en") -> String? {
        switch row.group {
        case .waiting(let place):
            ResourceText.count("queues.position", place, language: language)
        case .held(let behind):
            ResourceText.named("queues.held.behind", behind, language: language)
        case .batch, .other:
            position(row.item, in: queue, language: language)
        }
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
    static func proseLine(_ queue: QueuesContent.MergeQueue, language: String = "en") -> (text: String, role: Palette)? {
        guard let lane = queue.visibleProseLane else { return nil }
        let state = ResourceText.named("queues.prose.state", lane.state, language: language)
        let parts = [state, lane.branch].compactMap { $0 }
        return (parts.joined(separator: " · "), .secondaryText)
    }

    /// A queue's header as it is spoken: the queue-wide facts, each once.
    static func accessibilityText(_ queue: QueuesContent.MergeQueue, language: String = "en") -> String {
        ([ownerName(queue.owner)] + [staleMark(queue, language: language), attentionCount(queue, language: language)].compactMap { $0 }
            + [status(queue, language: language)]
            + [batchLine(queue, language: language), proseLine(queue, language: language)?.text,
               orderLine(queue, language: language)].compactMap { $0 }
            + (lastRedLines(queue, language: language)?.spoken ?? [])
            + [membership(queue, language: language)]).joined(separator: ", ")
    }
    /// A branch's row as it is spoken: only what is its own, never the queue-wide sentence its header says.
    static func accessibilityText(_ item: QueuesContent.MergeItem, in queue: QueuesContent.MergeQueue, language: String = "en") -> String {
        accessibilityText(.init(item: item, group: .other), in: queue, language: language)
    }
    static func accessibilityText(_ row: QueuesContent.MergeRow, in queue: QueuesContent.MergeQueue, language: String = "en") -> String {
        let item = row.item
        return ([item.branch, stateWord(item)] + [attentionMark(item, language: language)?.text, rowDetail(row, in: queue, language: language)].compactMap { $0 })
            .joined(separator: ", ")
    }
    static func accessibilityText(_ wait: QueuesContent.Wait, language: String = "en") -> String {
        [place(wait, language: language), holders(wait, language: language), waitReason(wait, language: language)].joined(separator: ", ")
    }

    // Drawn as the overview is (S-38): on the card's one surface, in the palette's roles and the four type styles. A queue is
    // a titled section, its branches parted by hairlines; the resource waits are one section, its tickets parted the same way.
    // No box is drawn behind or around any row. What each colour meant before is kept by a role: a queue that is not current
    // is stale when it shows its last word and needs attention when it shows none, as the overview's pools are; a ticket whose
    // state is not `waiting` keeps its look apart; ordinary waiting stays neutral, and so does every runner's state word except
    // those on `QueuesContent.attentionStates`, which take the attention role with a symbol and a gloss (S-46).

    /// The role a queue's status line is written in.
    static func statusRole(_ queue: QueuesContent.MergeQueue) -> Palette {
        queue.state == "observed" ? .secondaryText : queue.lastKnown ? .stale : .attention
    }
    /// The role of the line saying the resource waits could not be read: stale beside the last good read, else attention.
    static func unreadRole(_ content: QueuesContent) -> Palette { content.resourceLastKnown ? .stale : .attention }
    /// How much colour the resource waits keep: the pool source's own age, as the pools' (S-60). The merge queues carry no
    /// age of their own source, only each publication's, so they keep theirs ([D-30](DECISIONS.md)).
    static func waitSaturation(_ content: QueuesContent) -> Double {
        SlotTile.saturation(lastKnown: content.resourceLastKnown, ageSeconds: content.resourceAgeSeconds)
    }
    /// The role of a ticket's reason line: neutral while it is waiting, apart when the owner cannot say it is.
    static func waitRole(_ wait: QueuesContent.Wait) -> Palette { wait.state == "waiting" ? .secondaryText : .attention }
    /// The role a branch's state word is written in: attention for a word on the list, the same neutral role for every other.
    static func stateRole(_ item: QueuesContent.MergeItem) -> Palette { item.needsAttention ? .attention : .text }
    /// A branch's state word as the view writes it: the runner's own word, whatever the language.
    static func stateWord(_ item: QueuesContent.MergeItem) -> String { item.state }
}

/// The queues as the Mac's window draws them, with the card's source states and hairlines. Since S-131 the iPad's board draws
/// its runners' detail with the same rows.
extension QueuesView: View {
    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            if showsMerge {
                section("queues.merge.title", "queues.merge.subtitle", symbol: "arrow.triangle.merge",
                        state: SourceState.merge(content, language: language)) { mergeRows }
            }
            section("queues.resource.title", resourceSubtitle, symbol: "hourglass",
                    state: SourceState.waits(content, language: language)) { resourceRows }
                .frame(width: 430)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("queues.accessibility"))
    }
    private func section<Rows: View>(_ title: String, _ subtitle: String, symbol: String, state: SourceState?,
                                     @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // A source that could not be read says so on the section's title line, small (S-44).
            HStack(alignment: .firstTextBaseline) {
                Label(text(title), systemImage: symbol).typeStyle(.title)
                Spacer(minLength: 8)
                if let state { SourceStateLabel(state: state, sectionKey: title, language: language) }
            }
            Text(text(subtitle)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            if scrolling { ScrollView { rows() } } else { rows() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text(title))
    }
    /// Lines that belong to one thing, apart from the hairline that parts it from the next.
    static let spacing = ResourceRows.poolSpacing
    /// Between a hairline and the line on either side of it, as between two pools.
    static let gap = ResourceRows.poolGap
    /// Between one queue's section and the next.
    static let queueGap: CGFloat = 12
    private var mergeRows: some View {
        MergeQueueRows(queues: content.merge, language: language, scrolling: scrolling, limits: Self.itemLimits(content.merge))
    }
    private var resourceRows: some View {
        let waits = scrolling ? content.waits : Array(content.waits.prefix(Self.renderedWaitLimit))
        return VStack(alignment: .leading, spacing: 6) {
            if content.resourceState != "observed" {
                Label(Self.reason(content.resourceReason ?? "adapterFailed", language: language), systemImage: "questionmark.circle")
                    .typeStyle(.body).foregroundStyle(Self.unreadRole(content).color).fixedSize(horizontal: false, vertical: true)
            }
            if content.resourceLastKnown, let age = content.resourceAgeSeconds {
                Text(ResourceText.named("pools.lastKnown", ResourceText.age(age, language: language), language: language)).typeStyle(.body)
                    .foregroundStyle(Palette.stale.color)
            }
            if !content.lanes.isEmpty {
                Text(verbatim: content.lanes.map { lane in
                    Self.lane(lane.id, language: language) + ": " + (lane.count.map { ResourceText.count("queues.lane.count", $0, language: language) }
                        ?? text("queues.state.unknown"))
                }.joined(separator: " · ")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            }
            if content.resourceState == "observed" && content.waits.isEmpty {
                Text(text("queues.resource.empty")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            }
            if !waits.isEmpty {
                // The waits come from the pool report, so they lose their colour with the pools (S-60); the lines above keep theirs.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(waits.enumerated()), id: \.element.id) { offset, wait in
                        if offset > 0 { Hairline().padding(.vertical, Self.gap) }
                        ticket(wait)
                    }
                }
                .grayscale(1 - Self.waitSaturation(content))
            }
            if content.waits.count > waits.count {
                Text(ResourceText.count("gate.more", content.waits.count - waits.count, language: language)).typeStyle(.body)
                    .foregroundStyle(Palette.secondaryText.color)
            }
            if !content.unrecordedPools.isEmpty {
                Text(ResourceText.named("queues.resource.unrecorded", content.unrecordedPools.map { ResourceText.pool($0, language: language) }.joined(separator: ", "),
                                        language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            }
            Text(text("queues.note")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func ticket(_ wait: QueuesContent.Wait) -> some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: Self.place(wait, language: language)).typeStyle(.body).lineLimit(1)
                Spacer()
                if let age = wait.ageSeconds {
                    Text(verbatim: ResourceText.age(age, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
            }
            Text(verbatim: Self.holders(wait, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
            Text(verbatim: ([Self.waitReason(wait, language: language)]
                + (wait.admission == "exclusive" ? [text("queues.wait.exclusive")] : [])
                + (wait.alsoNeeds == "render" ? [text("queues.wait.alsoNeeds")] : [])
                + (wait.state == "waiting" ? [] : [text("queues.wait.unknown")])).joined(separator: " · "))
                .typeStyle(.body).foregroundStyle(Self.waitRole(wait).color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.accessibilityText(wait, language: language))
    }
}

/// The merge queues' rows: each queue's facts under its name, then its branches parted by hairlines. The queues
/// region draws them beside the resource waits, and the one screen in a column beside the pools (S-65).
struct MergeQueueRows: View {
    let queues: [QueuesContent.MergeQueue]
    var language = "en"
    /// A window scrolls and lists every branch; a render lists `limits[i]` of the i-th queue's.
    var scrolling = false
    let limits: [Int]
    /// The line under a queue that lists fewer branches than it has, which says how many it left out.
    var moreKey = "gate.more"
    /// A queue that lists no branch is drawn as its one line (`MergeQueueLine`), in a render that has no room for more.
    var folded = false
    static let attentionSymbol = QueuesView.attentionSymbol
    var body: some View {
        VStack(alignment: .leading, spacing: QueuesView.queueGap) {
            ForEach(Array(queues.enumerated()), id: \.element.id) { index, queue in
                let rows = queue.rows
                let batch = rows.batch
                let other = rows.waiting + rows.held + rows.other
                let shownBatch = scrolling ? batch.count : min(batch.count, QueuesView.renderedItemLimit, limits[index])
                let shownOther = scrolling ? other.count : min(other.count, limits[index] - shownBatch)
                if folded && !scrolling && shownBatch + shownOther == 0 {
                    MergeQueueLine(queue: queue, language: language)
                } else {
                    VStack(alignment: .leading, spacing: QueuesView.spacing) {
                        VStack(alignment: .leading, spacing: QueuesView.spacing) {
                            Text(verbatim: QueuesView.ownerName(queue.owner)).typeStyle(.title)
                            if let mark = QueuesView.staleMark(queue, language: language) {
                                Label(mark, systemImage: QueuesView.staleSymbol).typeStyle(.body)
                                    .foregroundStyle(Palette.stale.color).lineLimit(1)
                            }
                            if let count = QueuesView.attentionCount(queue, language: language) {
                                Label(count, systemImage: Self.attentionSymbol).typeStyle(.body).foregroundStyle(Palette.attention.color)
                                    .lineLimit(1)
                            }
                            if queue.batch != nil { membership(queue) }
                            Text(verbatim: QueuesView.status(queue, language: language)).typeStyle(.body)
                                .foregroundStyle((queue.lastKnown ? Palette.secondaryText : QueuesView.statusRole(queue)).color).lineLimit(2)
                            if let line = QueuesView.batchLine(queue, language: language) {
                                Text(verbatim: line).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                                    .lineLimit(queue.heldPlaces == nil ? 1 : nil)
                            } else {
                                membership(queue)
                            }
                            if let prose = QueuesView.proseLine(queue, language: language) {
                                Text(verbatim: prose.text).typeStyle(.body).foregroundStyle(prose.role.color).lineLimit(1)
                            }
                            if let red = QueuesView.lastRedLines(queue, language: language) {
                                lastRed(red)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(QueuesView.accessibilityText(queue, language: language))
                        let items = Array(batch.prefix(shownBatch)) + Array(other.prefix(shownOther))
                        branchRows(items, in: queue, shownBatch: shownBatch, hiddenBatch: batch.count - shownBatch)
                        if other.count > shownOther {
                            Text(ResourceText.count(moreKey, other.count - shownOther, language: language)).typeStyle(.body)
                                .foregroundStyle(Palette.secondaryText.color)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .contain)
                }
            }
        }
    }

    @ViewBuilder private func membership(_ queue: QueuesContent.MergeQueue) -> some View {
        if let order = QueuesView.orderLine(queue, language: language) {
            Text(verbatim: order).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
        }
        Text(verbatim: QueuesView.membership(queue, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
    }

    private func lastRed(_ lines: QueuesView.LastRedLines) -> some View {
        VStack(alignment: .leading, spacing: QueuesView.spacing) {
            Label(lines.heading, systemImage: "xmark.circle").typeStyle(.body).lineLimit(1)
            ForEach(lines.testIDs.indices, id: \.self) { index in
                let id = lines.testIDs[index]
                Text(verbatim: id).typeStyle(.identifier).lineLimit(1).truncationMode(.tail)
                    .help(Text(verbatim: id))
            }
            if let more = lines.more {
                Text(verbatim: more).typeStyle(.body)
            }
            Text(verbatim: lines.rejection).typeStyle(.body).lineLimit(1)
        }
        .foregroundStyle(Palette.secondaryText.color)
    }

    private func branchRows(_ rows: [QueuesContent.MergeRow], in queue: QueuesContent.MergeQueue,
                            shownBatch: Int, hiddenBatch: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { offset, row in
                let item = row.item
                if offset == shownBatch && hiddenBatch > 0 { moreBatch(hiddenBatch) }
                if offset > 0 { Hairline().padding(.vertical, QueuesView.gap) }
                if let heading = row.group.heading, offset == 0 || rows[offset - 1].group.heading != heading {
                    Text(verbatim: PreviewStrings.text(heading, language: language)).typeStyle(.title)
                        .foregroundStyle(Palette.secondaryText.color)
                        .accessibilityAddTraits(.isHeader)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: item.branch).typeStyle(.identifier).lineLimit(1)
                    if !item.state.isEmpty {
                        Text(verbatim: QueuesView.stateWord(item)).typeStyle(.body).foregroundStyle(QueuesView.stateRole(item).color)
                    }
                    if let mark = QueuesView.attentionMark(item, language: language) {
                        Label(mark.text, systemImage: mark.symbol).typeStyle(.body).foregroundStyle(Palette.attention.color).lineLimit(1)
                    }
                    Spacer()
                    if let place = QueuesView.rowDetail(row, in: queue, language: language) {
                        Text(verbatim: place).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(QueuesView.accessibilityText(row, in: queue, language: language))
            }
            if shownBatch == rows.count && hiddenBatch > 0 { moreBatch(hiddenBatch) }
        }
    }

    private func moreBatch(_ count: Int) -> some View {
        Text(verbatim: MergeQueueColumn.more(count, language: language)).typeStyle(.body)
            .foregroundStyle(Palette.secondaryText.color)
    }
}

/// A queue in one line (S-65): its owner's name, how many of its branches need him, and its stale mark with how many
/// branches it has below, or where it lists none, its status line. Spoken as the queue's header is.
struct MergeQueueLine: View {
    let queue: QueuesContent.MergeQueue
    var language = "en"
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: QueuesView.ownerName(queue.owner)).typeStyle(.title).lineLimit(1).fixedSize()
            // A queue with a branch that needs him still says so, in the attention role (S-46).
            if let count = QueuesView.attentionCount(queue, language: language) {
                Label(count, systemImage: QueuesView.attentionSymbol).typeStyle(.body).foregroundStyle(Palette.attention.color)
                    .lineLimit(1).fixedSize()
            }
            Text(verbatim: MergeQueueColumn.summary(queue, language: language)).typeStyle(.body)
                .foregroundStyle((queue.lastKnown ? Palette.stale : QueuesView.statusRole(queue)).color).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(QueuesView.accessibilityText(queue, language: language))
    }
}

/// The merge queues as the one screen shows them (S-65): one titled section, in the column beside the pools where the
/// card is wide and under them where it is compact. The resource waits are not here: they stand behind their pools as
/// ghosts (S-32), so no ticket is shown twice. A window scrolls the column and lists every branch. A render draws the
/// first of its candidates that fits the room it is given: every branch it can, then fewer, each queue saying how many
/// of its branches are below; then the same with each queue that lists no branch folded to one line; and last the title
/// line alone saying how many branches are below, so nothing is cut silently.
struct MergeQueueColumn: View {
    /// What a render draws under its title: the queues' facts and `limits[i]` of the i-th queue's branches; the same with
    /// each queue that lists none folded to its one line; or nothing, the title line then saying how many branches are below.
    enum Candidate: Equatable {
        case rows([Int])
        case folded([Int])
        case title
    }
    let content: QueuesContent
    var language = "en"
    var scrolling = false
    /// The width the column is drawn at, so that each candidate is measured with its lines wrapped as they will be.
    var width: CGFloat? = nil
    /// The candidate a render draws in place of the first that fits: for a test to name the one it expects.
    var drawn: Candidate? = nil
    static let titleKey = "queues.merge.title"
    static let symbol = "arrow.triangle.merge"
    /// The line under a queue that a render lists only part of.
    static let moreKey = "queues.branches.more"
    static func more(_ count: Int, language: String = "en") -> String { ResourceText.count(moreKey, count, language: language) }
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    /// The branch limits a render tries, most first: the queues region's own (`QueuesView.itemLimits`), then one branch
    /// fewer at a time, taken from the queue listing the most, the later queue first on a tie, down to none at all.
    static func limits(_ queues: [QueuesContent.MergeQueue]) -> [[Int]] {
        var limits = QueuesView.itemLimits(queues)
        var tried = [limits]
        while let index = limits.indices.max(by: { limits[$0] < limits[$1] || (limits[$0] == limits[$1] && $0 < $1) }), limits[index] > 0 {
            limits[index] -= 1
            tried.append(limits)
        }
        return tried
    }
    /// The candidates a render tries, in order: every queue's facts with each of `limits`, then the same limits with each
    /// queue that lists no branch folded to one line, down to every queue one line, and last the title alone.
    static func candidates(_ queues: [QueuesContent.MergeQueue]) -> [Candidate] {
        let tried = limits(queues)
        return tried.map(Candidate.rows) + tried.map(Candidate.folded) + [.title]
    }
    /// A queue's one line once folded (`MergeQueueLine`), after its name: its stale mark where it shows its last word, then how many
    /// branches it has below, or where it lists none, its status line.
    static func summary(_ queue: QueuesContent.MergeQueue, language: String = "en") -> String {
        var parts = [QueuesView.staleMark(queue, language: language)].compactMap { $0 }
        if let batch = queue.batch {
            parts += [QueuesView.status(queue, language: language), batch.tier,
                      batch.gate?.stage ?? PreviewStrings.text("queues.batch.notGating", language: language)]
        }
        let rows = queue.rows
        let branchesBelow = rows.batch.count + rows.waiting.count + rows.held.count + rows.other.count
        if queue.batch == nil && branchesBelow == 0 {
            parts.append(QueuesView.status(queue, language: language))
        }
        if let prose = QueuesView.proseLine(queue, language: language) {
            parts.append(prose.text)
        }
        if branchesBelow > 0 {
            parts.append(more(branchesBelow, language: language))
        }
        return parts.joined(separator: " · ")
    }
    var body: some View {
        Group {
            if scrolling {
                VStack(alignment: .leading, spacing: 6) {
                    title(alone: false)
                    ScrollView {
                        MergeQueueRows(queues: content.merge, language: language, scrolling: true, limits: content.merge.map(\.branchCount),
                                       moreKey: Self.moreKey)
                    }
                }
            } else if let drawn {
                titled(drawn)
            } else {
                // The first that fits the room, measured at the width it is drawn at.
                ViewThatFits(in: .vertical) {
                    ForEach(Array(Self.candidates(content.merge).enumerated()), id: \.offset) { _, candidate in
                        titled(candidate).frame(width: width, alignment: .topLeading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text(Self.titleKey))
    }
    /// The title line: the section's name and its source's small state (S-44). Alone, with nothing drawn under it, it also
    /// says how many branches are below and, where any does, how many need him.
    private func title(alone: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(text(Self.titleKey), systemImage: Self.symbol).typeStyle(.title).lineLimit(1).fixedSize()
            if alone {
                let attention = content.merge.reduce(0) { $0 + $1.items.filter(\.needsAttention).count }
                if attention > 0 {
                    Label(ResourceText.count("queues.attention.count", attention, language: language), systemImage: QueuesView.attentionSymbol)
                        .typeStyle(.body).foregroundStyle(Palette.attention.color).lineLimit(1)
                }
                if content.mergeItemCount > 0 {
                    Text(verbatim: Self.more(content.mergeItemCount, language: language)).typeStyle(.body)
                        .foregroundStyle(Palette.secondaryText.color).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let state = SourceState.merge(content, language: language) {
                SourceStateLabel(state: state, sectionKey: Self.titleKey, language: language)
            }
        }
    }
    private func titled(_ candidate: Candidate) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title(alone: candidate == .title)
            self.candidate(candidate)
        }
    }
    @ViewBuilder private func candidate(_ candidate: Candidate) -> some View {
        switch candidate {
        case .title:
            EmptyView()
        case .rows(let limits):
            MergeQueueRows(queues: content.merge, language: language, limits: limits, moreKey: Self.moreKey)
        case .folded(let limits):
            MergeQueueRows(queues: content.merge, language: language, limits: limits, moreKey: Self.moreKey, folded: true)
        }
    }
}

extension CardContent {
    /// The card as one destination shows it. Asking for the pools or the queues of a source that
    /// observes neither shows an honest unknown, never another panel in their place.
    func showing(_ destination: Destination?) -> CardContent {
        var content = self
        content.destination = destination ?? .automatic
        // The link's setup with no link to show is the board (S-115): a reconnect that drops the link for a reading keeps
        // the window's choice, and the board stands in until the link is read again.
        #if os(macOS)
        if content.destination == .machines && content.link == nil { content.destination = .overview }
        #else
        if content.destination == .machines { content.destination = .overview }
        #endif
        if content.destination == .overview && content.resources == nil { content.resources = .notObserved }
        if content.destination == .overview && content.devices == nil { content.devices = .notObserved }
        if content.destination == .queues && content.queues == nil { content.queues = .notObserved }
        // A pool whose places are keyed by a queue runner learns the runners read now, so a place reads as the gate of the
        // project whose runner holds it (S-72). A card's pools and queues are joined here, the one place both are shown.
        if var resources = content.resources {
            let runners = SlotName.runners(content.queues)
            resources.pools = resources.pools.map { pool in
                var pool = pool
                pool.runners = pool.claims.contains { $0.runnerPID != nil } ? runners : nil
                return pool
            }
            content.resources = resources
        }
        content.joinLockkeeperPlaces()
        return content
    }

    private mutating func joinLockkeeperPlaces() {
        // Recompute the join on every presentation, including when either source stops being current.
        guard var queues else { return }
        var resources = self.resources
        QueuesContent.joinLockkeeperPlaces(&queues, &resources)
        self.queues = queues
        self.resources = resources
    }
}


extension QueuesContent {
    /// The build-lease places each current runner's gate holds (S-82), joined from the pools read now: a place whose holder
    /// is labelled `lockkeeper <runner key> <batch id>` with a batch that is gating. The window joins on every presentation;
    /// the viewer monitor (S-88) joins once, as it publishes, so a viewer is sent the link and never works it out itself.
    /// Either source not current joins nothing, and every earlier join is cleared first.
    static func joinLockkeeperPlaces(_ queues: inout QueuesContent, _ resources: inout ResourceRowsContent?) {
        for index in queues.merge.indices {
            queues.merge[index].heldPlaces = nil
        }
        guard var pools = resources else { return }
        defer { resources = pools }
        for index in pools.pools.indices {
            pools.pools[index].lockkeeperGateOwners = nil
        }
        guard queues.mergeState == "observed", pools.state == "observed", !pools.lastKnown else { return }
        let runnersByKey = Dictionary(grouping: queues.merge.indices, by: { queues.merge[$0].owner })
        for index in pools.pools.indices {
            var pool = pools.pools[index]
            guard pool.state == "available", pool.id == "gate" || pool.id == "numbered" else { continue }
            for claim in pool.claims where claim.lease == "occupied" {
                let isGate = pool.id == "gate" && SlotName.isGate(claim.id)
                let isNumbered = pool.id == "numbered" && pool.poolClass == "numbered" && SlotName.ordinal(claim.id) != nil
                guard isGate || isNumbered, let raw = claim.label else { continue }
                let label = WorkLabel(raw)
                guard label.isLockkeeper, let key = label.project,
                      let matches = runnersByKey[key], matches.count == 1, let match = matches.first else { continue }
                let runner = queues.merge[match]
                guard runner.state == "observed", !runner.lastKnown, let batch = runner.batch,
                      batch.gate != nil, let item = label.item, batch.id.utf8.elementsEqual(item.utf8) else { continue }
                queues.merge[match].heldPlaces = (runner.heldPlaces ?? []) + [claim.id]
                if isGate {
                    if pool.lockkeeperGateOwners == nil { pool.lockkeeperGateOwners = [:] }
                    pool.lockkeeperGateOwners?[claim.id] = runner.owner
                }
            }
            pools.pools[index] = pool
        }
    }
}
