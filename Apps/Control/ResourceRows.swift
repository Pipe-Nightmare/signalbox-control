import SignalboxCore
import SwiftUI

// The configured pools beneath the Studio card (S-04): every numbered and reserved build, gate, UI,
// interactive and render pool this Mac's owners configure, with who holds each place or that it is
// unknown. `ResourceRowsContent` is what the view renders and what a capture exports, so a picture
// and its JSON cannot disagree.
//
// Capacity is read, never assumed. Only the numbered pool is the machine's build cap; a reserved
// pool is outside it and is never added to it, and an allowance is a limit over places already
// counted elsewhere. A pool whose source could not be read has no free place and no empty tile.

struct ResourceRowsContent: Codable, Equatable {
    struct Claim: Codable, Equatable, Identifiable {
        /// The owner's slot name.
        let id: String
        /// Core's lease vocabulary: `occupied` for a holder its owner's own test calls live, `unknown`
        /// for a dead, reused or half-written claim, which still occupies its place.
        let lease: String
        /// Display text from the source, shown verbatim and never executed.
        let label: String?
        let liveness: String?
        let ageSeconds: Int?
        let workload: String?
        let reason: String?
        let exclusive: Bool
        let processID: Int32?
        /// The merge-queue runner a landing-gate place is keyed by.
        let runnerPID: Int32?
    }
    struct Pool: Codable, Equatable, Identifiable {
        let id: String
        /// The owner's word: `numbered`, `reserved`, `allowance` or `shared` today.
        let poolClass: String
        /// Core's claim kind: `logicalReservation` for an allowance, else `physical`.
        let claimKind: String
        let owner: String?
        /// `available`, or `unknown` when its owner's records could not be read.
        let state: String
        let capacity: Int?
        let capacityOrigin: String
        let held: Int?
        let unknown: Int?
        /// Nil whenever a free place cannot honestly be offered.
        let free: Int?
        let claims: [Claim]
        /// For an allowance: the held places, counted in their own pools, that use it.
        let members: [String]
        /// False when this pool's owner keeps no waiter records at all: its waiters are then unknown, not none.
        let waitsRecorded: Bool
        /// Tickets waiting for this pool, or nil when none are recorded or the pool could not be read.
        /// An allowance counts tickets already counted under the pool they wait for.
        let waiting: Int?
    }
    /// `observed`, or `unknown` when the latest read gave no usable report.
    var state: String
    var reason: String?
    /// True when `pools` is an earlier read kept after a failed one. Nothing in it is current.
    var lastKnown: Bool
    var ageSeconds: Int?
    var pools: [Pool]

    static let notObserved = ResourceRowsContent(state: "unknown", reason: "notObserved", lastKnown: false, ageSeconds: nil, pools: [])

    init(state: String, reason: String?, lastKnown: Bool, ageSeconds: Int?, pools: [Pool]) {
        self.state = state; self.reason = reason; self.lastKnown = lastKnown; self.ageSeconds = ageSeconds; self.pools = pools
    }

    /// `report` is the latest good report; `failure` says the latest read was not it.
    init(_ report: PoolReport?, failure: String?, ageSeconds: Int?) {
        let kept = failure != nil
        state = kept ? "unknown" : "observed"
        reason = failure
        lastKnown = kept && report != nil
        self.ageSeconds = lastKnown ? ageSeconds : nil
        pools = (report?.pools ?? []).map { pool in
            let claims = (pool.slots ?? []).compactMap { slot -> Claim? in
                // An idle place is no claim. Anything else is kept, even without a readable holder.
                guard slot.state != "idle" else { return nil }
                let holder = slot.holder
                let live = slot.state == "held" && holder?.state == "held" && ["live", "pid_present"].contains(holder?.liveness ?? "")
                return Claim(id: slot.id, lease: (live ? LeasePresentation.occupied : .unknown).rawValue, label: holder?.label,
                             liveness: holder?.liveness, ageSeconds: holder?.ageSeconds.map { Int($0) }, workload: holder?.workload,
                             reason: holder?.reason, exclusive: holder?.exclusive ?? false, processID: holder?.identity?.pid,
                             runnerPID: slot.runnerPid)
            }
            let readable = pool.state == "available" && !kept
            return Pool(id: pool.id, poolClass: pool.poolClass,
                        claimKind: (pool.poolClass == "allowance" ? ResourceClaimKind.logicalReservation : .physical).rawValue,
                        owner: pool.owner, state: readable ? "available" : "unknown", capacity: pool.capacity.value,
                        capacityOrigin: pool.capacity.origin, held: pool.held, unknown: pool.unknown,
                        free: readable && pool.capacity.value != nil ? pool.free : nil, claims: claims,
                        members: pool.members ?? [], waitsRecorded: pool.waits.recorded,
                        waiting: pool.waits.recorded && readable ? (pool.waits.tickets ?? []).count : nil)
        }
    }

    /// The machine's build cap: the numbered pool's capacity and nothing added to it.
    var buildCap: Int? { pools.first { $0.poolClass == "numbered" }?.capacity }

    /// One lease word per tile to draw: every real claim, then one `available` per free place. A
    /// pool without a known free count draws its claims only, so missing capacity is never a tile.
    /// An allowance has no place of its own, held or free, so it draws nothing.
    static func tiles(_ pool: Pool) -> [String] {
        guard pool.claimKind != ResourceClaimKind.logicalReservation.rawValue else { return [] }
        return pool.claims.map(\.lease) + Array(repeating: LeasePresentation.available.rawValue, count: max(0, pool.free ?? 0))
    }

    /// Sorted keys so two exports of one state are byte-identical.
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }
}

/// Words shared by the pool rows and the queue sections.
enum ResourceText {
    static let poolNames: Set<String> = ["numbered", "gate", "ui", "interactive", "render", "gate-render", "ui-gate-macos", "ui-gate-ios"]
    static let poolClasses: Set<String> = ["numbered", "reserved", "allowance", "shared"]
    static let origins: Set<String> = ["configuration", "environment", "owner_default", "owner_fixed", "follows_build_lease", "unknown"]
    private static func text(_ key: String, _ language: String) -> String { PreviewStrings.text(key, language: language) }
    private static func format(_ key: String, _ language: String, _ arguments: [CVarArg]) -> String {
        String(format: text(key, language), locale: Locale(identifier: language), arguments: arguments)
    }
    /// A pool this app has a name for reads by that name; any other is shown as its owner named it.
    static func pool(_ id: String, language: String = "en") -> String {
        poolNames.contains(id) ? text("pools.name." + id, language) : id
    }
    static func poolClass(_ word: String, language: String = "en") -> String {
        poolClasses.contains(word) ? text("pools.class." + word, language) : word
    }
    static func origin(_ word: String, language: String = "en") -> String {
        origins.contains(word) ? text("pools.origin." + word, language) : word
    }
    /// An age in the largest unit that keeps it short: seconds under two minutes, then minutes, hours, days.
    static func age(_ seconds: Int, language: String = "en") -> String {
        let value = max(0, seconds)
        if value < 120 { return format("age.seconds", language, [value]) }
        if value < 7_200 { return format("age.minutes", language, [value / 60]) }
        if value < 172_800 { return format("age.hours", language, [value / 3_600]) }
        return format("age.days", language, [value / 86_400])
    }
    static func count(_ key: String, _ value: Int, language: String = "en") -> String { format(key, language, [value]) }
    static func named(_ key: String, _ value: String, language: String = "en") -> String { format(key, language, [value]) }
}

struct ResourceRows: View {
    let content: ResourceRowsContent
    var language = "en"
    /// A window scrolls; a render has no scroll view, so it caps each pool's claim lines.
    var scrolling = false
    static let renderedClaimLimit = 8
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    /// Why nothing current is shown, or nil when the pools are current.
    static func statusLine(_ content: ResourceRowsContent, language: String = "en") -> String? {
        // Last known with no age: the read cannot be dated, and no age is made up for it.
        if content.lastKnown, content.ageSeconds == nil, content.reason == "clockBeforeReceipt" { return PreviewStrings.text("freshness.lastKnown.undated", language: language) }
        if content.lastKnown { return ResourceText.named("pools.lastKnown", ResourceText.age(content.ageSeconds ?? 0, language: language), language: language) }
        guard content.state != "observed" else { return nil }
        return PreviewStrings.text("pools.reason." + (content.reason ?? "adapterFailed"), language: language)
    }
    /// How full a pool is, in words: never a free place for a pool that could not be read.
    static func summary(_ pool: ResourceRowsContent.Pool, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        func format(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
        }
        var parts: [String] = []
        if pool.state != "available" {
            // Unread is unread for an allowance too: no use is stated for it.
            parts.append(text("pools.state.unknown"))
        } else if pool.claimKind == ResourceClaimKind.logicalReservation.rawValue {
            if let capacity = pool.capacity { parts.append(format("pools.allowance", pool.members.count, capacity)) }
            else { parts.append(text("pools.capacity.unknown")) }
        } else {
            if let capacity = pool.capacity, let held = pool.held { parts.append(format("pools.occupancy", held, capacity)) }
            else { parts.append(text("pools.capacity.unknown")) }
            if let free = pool.free { parts.append(ResourceText.count("pools.free", free, language: language)) }
        }
        if let unknown = pool.unknown, unknown > 0 { parts.append(ResourceText.count("pools.unknownClaims", unknown, language: language)) }
        if !pool.waitsRecorded { parts.append(text("pools.waiting.unrecorded")) }
        else if let waiting = pool.waiting, waiting > 0 { parts.append(ResourceText.count("pools.waiting", waiting, language: language)) }
        return parts.joined(separator: " · ")
    }
    static func accessibilityText(_ pool: ResourceRowsContent.Pool, language: String = "en") -> String {
        [ResourceText.pool(pool.id, language: language), ResourceText.poolClass(pool.poolClass, language: language),
         summary(pool, language: language)].joined(separator: ", ")
    }
    /// The claims as the lines that list them: one to a line, or two to a line past three claims.
    static func lines(_ claims: [ResourceRowsContent.Claim]) -> [[ResourceRowsContent.Claim]] {
        let width = claims.count > 3 ? 2 : 1
        return stride(from: 0, to: claims.count, by: width).map { Array(claims[$0..<min($0 + width, claims.count)]) }
    }
    static func tint(_ lease: String) -> Color {
        switch lease {
        case LeasePresentation.occupied.rawValue: .accentColor
        case LeasePresentation.available.rawValue: .secondary
        default: .orange
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(text("pools.title"), systemImage: "square.grid.3x2").font(.headline)
            if let status = Self.statusLine(content, language: language) {
                Label(status, systemImage: "questionmark.circle").font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if scrolling { ScrollView { rows } } else { rows }
            Text(text("pools.note")).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("pools.title"))
    }
    private var rows: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(content.pools) { pool in row(pool) }
        }
    }
    private func row(_ pool: ResourceRowsContent.Pool) -> some View {
        let claims = scrolling ? pool.claims : Array(pool.claims.prefix(Self.renderedClaimLimit))
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: ResourceText.pool(pool.id, language: language)).font(.caption.weight(.semibold)).lineLimit(1)
                Text(verbatim: ResourceText.poolClass(pool.poolClass, language: language)).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 2) {
                    ForEach(Array(ResourceRowsContent.tiles(pool).enumerated()), id: \.offset) { _, lease in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(lease == LeasePresentation.available.rawValue ? Color.clear : Self.tint(lease))
                            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Self.tint(lease), lineWidth: 1))
                            .frame(width: 9, height: 9)
                    }
                }.accessibilityHidden(true)
            }
            Text(verbatim: Self.summary(pool, language: language) + " · " + ResourceText.origin(pool.capacityOrigin, language: language))
                .font(.caption2).monospacedDigit().foregroundStyle(pool.state == "available" ? Color.secondary : Color.orange).lineLimit(1)
            // A pool with more than three claims lists them two to a line, so a full pool still fits a capture.
            ForEach(Array(Self.lines(claims).enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    ForEach(line) { claim in claimLine(claim).frame(maxWidth: .infinity, alignment: .leading) }
                    if line.count == 1 && claims.count > 3 { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
            }
            if pool.claims.count > claims.count {
                Text(ResourceText.count("gate.more", pool.claims.count - claims.count, language: language)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.accessibilityText(pool, language: language))
    }
    private func claimLine(_ claim: ResourceRowsContent.Claim) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: claim.id).monospaced().foregroundStyle(Self.tint(claim.lease)).fixedSize()
            // Labels are display data from the source, shown verbatim and never executed.
            Text(verbatim: claim.label ?? text("pools.claim.unlabelled")).lineLimit(1)
            // The label gives way first: that a holder is not confirmed is never the part cut short.
            if claim.lease != LeasePresentation.occupied.rawValue { Text(text("pools.claim.unknown")).foregroundStyle(.orange).fixedSize() }
            if claim.exclusive { Text(text("pools.claim.exclusive")).foregroundStyle(.secondary).fixedSize() }
            Spacer(minLength: 4)
            if let age = claim.ageSeconds { Text(verbatim: ResourceText.age(age, language: language)).monospacedDigit().foregroundStyle(.secondary).fixedSize() }
        }.font(.caption2)
    }
}
