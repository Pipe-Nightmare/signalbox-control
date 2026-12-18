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
//
// A pool's tiles are its places (S-25): one per slot its owner lists, in the owner's order and keyed by
// the slot's own name, so a tile stays where it is when a lower slot is released.
//
// Each place is a `SlotTile` (S-27) that names its holder and its running time, so no list of claims
// stands beside the tiles and no count caps them. An allowance owns no place: it lists the places that
// use it, and with none it is one line.
//
// One large figure says how full the numbered build slots are (S-28): `ResourceRowsContent.headline`, the
// numbered pool's occupied places out of the build cap. It is that pool alone. Every other pool of places
// keeps a small meter of its own beside its name, from its own places, and nothing is summed across pools.
// Where no figure can honestly be given the headline is unknown, in words and a symbol, and never a zero.
//
// Work waiting for a pool stands behind its last place (S-32): one ghost tile per ticket waiting for that
// pool, in the owner's published order, and past `SlotTile.mostGhosts` one tile for the rest with their
// exact count. The overview hands the rows the tickets of the same read as the pools. A pool whose owner
// records no waiters says so where its ghosts would stand, because unknown is never none; a pool that was
// not read draws neither. Where ghosts stand, the pool's drawn sentence no longer counts its waiting.
// On the board (S-118) the tickets stand in the waiting line under the places instead (`WaitingLine`): rows under it draw
// no ticket and no fold behind any pool, and keep only the mark of a pool whose owner records no waiters.
//
// A free place while recorded work waits for its pool is waste (S-33), and it is marked: still hollow, but
// outlined and worded in the waste role, with its own symbol and words that say what was seen ("Free while 5
// wait"), never how long or whose fault. Where the owner records why a ticket is not admitted, that reason
// follows the words. Unknown is not waiting, so a pool whose waits are unrecorded, or that was not read now,
// marks nothing. The mark changes no count: the headline, meters and free counts are what they were.
//
// A pool that is read now, whose capacity is known and above zero, and whose every place is held by a confirmed
// holder is closed (S-35): the gaps between its tiles close and its row reads as one solid track in the held
// colour, and a small word and symbol beside its name say "full", so the state is not said by shape alone. A
// holder nothing confirms, a free or unread place, an unknown capacity, a kept read, an allowance and a pool of
// capacity zero each leave it open. Reserved pools close by the same rule on their own places. The headline is
// not affected, and nothing is celebrated.
//
// Resting the pointer on a tile shows its whole text (S-63, `SlotTile.help`). An unread tile gives the source's reason,
// `unreadReason`, and the export carries each place's `help` beside its state.
//
// Under each numbered and reserved place's tile is its last 24 hours as a strip (S-52, `HistoryStrip`), from the history
// the rows are handed. Each pool's strips are its own places', never another pool's. Rows handed no history draw none.
//
// Under the headline the numbered pool's day reads as three figures (S-53, `figures`): hours at full, peak and idle
// slot-minutes, from the same history, counted only where every numbered place was observed, with a line saying how much
// of the day that is whenever any of it is unknown. Rows handed no history say nothing of it.

/// A value a type carries beside what it is, joined from elsewhere: two values that differ only in it are equal (S-72).
@propertyWrapper struct NotCompared<Value>: Equatable {
    var wrappedValue: Value
    static func == (_: Self, _: Self) -> Bool { true }
}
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
        /// When the holder's process started, in the owner's own text, where its record says (S-55).
        var processStart: String? = nil
        /// The directory the slot's authority recorded when granting this claim (S-67).
        var workingDirectory: String? = nil
    }
    /// One place in a pool's row. A tile is drawn per place, in this order, and `id` is its identity.
    struct Place: Codable, Equatable, Identifiable {
        /// `held` by a holder its owner's own test calls live; `unconfirmed` for a claim that is not, which
        /// still occupies; `free` where the owner itself counts a place free; `unread` for a listed slot
        /// that nothing current says is free. Only `free` is ever an empty place.
        enum State: String, Codable { case held, unconfirmed, free, unread }
        /// The owner's slot name, or the pool and the place's position where the owner names no slot for a free place.
        let id: String
        let state: State
        /// True for a free place while at least one recorded ticket waits for this same pool (S-33): waste.
        /// Never true for a place that is not free, or in a pool not read now or whose waits are not recorded.
        var wasted = false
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
        /// Every slot the owner listed, in its order, idle ones included, less any idle slot past the owner's
        /// own free count. Nil only from a service built before places were keyed by slot.
        let slots: [String]?
        /// For an allowance: the held places, counted in their own pools, that use it.
        let members: [String]
        /// False when this pool's owner keeps no waiter records at all: its waiters are then unknown, not none.
        let waitsRecorded: Bool
        /// Tickets waiting for this pool, or nil when none are recorded or the pool could not be read.
        /// An allowance counts tickets already counted under the pool they wait for.
        let waiting: Int?
        /// The merge-queue runners read now, for a pool whose places are keyed by one (S-72, `SlotName`). Joined from the
        /// queues where a card shows both (`CardContent.showing`); nil where no queue source was read now or none was joined.
        /// It is the card's queues seen from here, not part of the pool: it is never compared, sent or exported.
        @NotCompared var runners: [SlotName.Runner]? = nil
        /// Landing-gate place IDs tied to current Lockkeeper runners by their key and batch labels (S-82).
        @NotCompared var lockkeeperGateOwners: [String: String]? = nil
        private enum CodingKeys: String, CodingKey {
            case id, poolClass, claimKind, owner, state, capacity, capacityOrigin, held, unknown, free, claims, slots, members, waitsRecorded, waiting
        }
    }
    /// How full the numbered build slots are: the one large figure of the overview.
    struct Headline: Codable, Equatable {
        /// `current` from the latest read; `lastKnown` from an earlier read kept after a failed one;
        /// `unknown` where no figure can honestly be given. Unknown is never a zero.
        enum State: String, Codable { case current, lastKnown, unknown }
        let state: State
        /// Places with a holder, confirmed or not: a holder nothing confirms still occupies. Nil when unknown.
        let occupied: Int?
        /// The build cap: the numbered pool's capacity and nothing added to it. Nil when unknown.
        let capacity: Int?
        /// How many of the occupied places have a holder nothing confirms. Nil when unknown.
        let unconfirmed: Int?
        /// How old a last-known figure is, where its read can be dated.
        let ageSeconds: Int?
        /// Why there is no figure: `noNumberedPool`, `unread` or `capacityUnknown`.
        let reason: String?
    }
    /// A pool's own small meter: its occupied places out of its own capacity.
    struct Meter: Codable, Equatable {
        let occupied: Int
        let capacity: Int
    }
    /// `observed`, or `unknown` when the latest read gave no usable report.
    var state: String
    var reason: String?
    /// True when `pools` is an earlier read kept after a failed one. Nothing in it is current.
    var lastKnown: Bool
    var ageSeconds: Int?
    var pools: [Pool]
    /// Positive evidence for the device branch. Older service snapshots carry none.
    struct SimulatorWait: Codable, Equatable {
        let host: String
        let count: Int
    }
    var simulatorWait: SimulatorWait?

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
        simulatorWait = kept ? nil : report?.simulatorWait
        let recordsWorkingDirectories = report?.capabilities?.holderWorkingDirectory?.value == true
        pools = (report?.pools ?? []).map { pool in
            let listed = pool.slots ?? []
            let claims = listed.compactMap { slot -> Claim? in
                // An idle place is no claim. Anything else is kept, even without a readable holder.
                guard slot.state != "idle" else { return nil }
                let holder = slot.holder
                let live = slot.state == "held" && holder?.state == "held" && ["live", "pid_present"].contains(holder?.liveness ?? "")
                return Claim(id: slot.id, lease: (live ? LeasePresentation.occupied : .unknown).rawValue, label: holder?.label,
                             liveness: holder?.liveness, ageSeconds: holder?.ageSeconds.map { Int($0) }, workload: holder?.workload,
                             reason: holder?.reason, exclusive: holder?.exclusive ?? false, processID: holder?.identity?.pid,
                             runnerPID: slot.runnerPid, processStart: holder?.identity?.processStart?.value,
                             workingDirectory: live && recordsWorkingDirectories ? holder?.workingDirectory?.value : nil)
            }
            // A listed idle slot keeps its position only while the owner's own count has room for it: a pool
            // holding more than its capacity lists idle slots it does not count free. With no count, all stay.
            var room = pool.capacity.value != nil ? pool.free : nil
            let slots = listed.filter { slot in
                guard slot.state == "idle", let left = room else { return true }
                room = left - 1
                return left > 0
            }.map(\.id)
            let readable = pool.state == "available" && !kept
            return Pool(id: pool.id, poolClass: pool.poolClass,
                        claimKind: (pool.poolClass == "allowance" ? ResourceClaimKind.logicalReservation : .physical).rawValue,
                        owner: pool.owner, state: readable ? "available" : "unknown", capacity: pool.capacity.value,
                        capacityOrigin: pool.capacity.origin, held: pool.held, unknown: pool.unknown,
                        free: readable && pool.capacity.value != nil ? pool.free : nil, claims: claims, slots: slots,
                        members: pool.members ?? [], waitsRecorded: pool.waits.recorded,
                        waiting: pool.waits.recorded && readable ? (pool.waits.tickets ?? []).count : nil)
        }
    }

    /// The machine's build cap: the numbered pool's capacity and nothing added to it.
    var buildCap: Int? { pools.first { $0.poolClass == "numbered" }?.capacity }

    /// One place per tile to draw, in the owner's slot order: a claim where it is held, and a listed idle
    /// slot as free only where the owner's own count offers a free place, else as unread. An owner that
    /// names no slot for a free place (a landing gate exists only while held) has its free places after
    /// its claims, named by pool and position. A pool without a known free count never has a free place,
    /// so missing capacity is never a tile. An allowance has no place of its own, held or free.
    static func places(_ pool: Pool) -> [Place] {
        guard pool.claimKind != ResourceClaimKind.logicalReservation.rawValue else { return [] }
        let leases = Dictionary(pool.claims.map { ($0.id, $0.lease) }, uniquingKeysWith: { first, _ in first })
        let waste = wastes(pool)
        // A slot is one place however often it is listed.
        var seen = Set<String>()
        var places = (pool.slots ?? pool.claims.map(\.id)).filter { seen.insert($0).inserted }.map { id -> Place in
            guard let lease = leases[id] else { return pool.free == nil ? Place(id: id, state: .unread) : Place(id: id, state: .free, wasted: waste) }
            return Place(id: id, state: lease == LeasePresentation.occupied.rawValue ? .held : .unconfirmed)
        }
        let unlisted = (pool.free ?? 0) - places.filter { $0.state == .free }.count
        for _ in 0..<max(0, unlisted) { places.append(Place(id: "\(pool.id)#\(places.count + 1)", state: .free, wasted: waste)) }
        return places
    }

    /// Whether a free place of this pool is waste (S-33): the pool was read now, its owner records its waiters,
    /// and at least one ticket waits for this pool itself. A recorded wait is the only evidence: a full pool, a
    /// guess, unrecorded waits or tickets for another pool never mark anything, and neither does a pool not read
    /// now, a kept read included, whose waiting is nil.
    static func wastes(_ pool: Pool) -> Bool {
        pool.claimKind != ResourceClaimKind.logicalReservation.rawValue && pool.state == "available" && pool.waitsRecorded
            && (pool.waiting ?? 0) > 0
    }

    /// Whether a pool is closed (S-35): read now, its capacity known and above zero, and every place of at least that
    /// many held by a holder its owner's own test calls live. A holder nothing confirms occupies its place without the
    /// pool being known to be fully used, so it leaves the pool open, as does any free or unread place, an unknown
    /// capacity, a read kept after a failed one (never read now), an allowance, which owns no place, and capacity zero.
    static func closed(_ pool: Pool) -> Bool {
        guard pool.claimKind != ResourceClaimKind.logicalReservation.rawValue, pool.state == "available", pool.held != nil,
              let capacity = pool.capacity, capacity > 0 else { return false }
        let places = places(pool)
        return places.count >= capacity && places.allSatisfy { $0.state == .held }
    }

    /// The pool the headline counts: the numbered one, and the first if an owner ever lists two.
    var headlinePool: Pool? { pools.first { $0.poolClass == "numbered" } }

    /// Occupied places out of the build cap, for the numbered pool alone. A read kept after a failed one
    /// gives its figure as last known, with its age. No report, an unread pool or an unknown capacity gives
    /// no figure at all: a zero would say the slots are free.
    var headline: Headline {
        func unknown(_ reason: String) -> Headline {
            Headline(state: .unknown, occupied: nil, capacity: nil, unconfirmed: nil, ageSeconds: nil, reason: reason)
        }
        guard let pool = headlinePool else { return unknown("noNumberedPool") }
        guard pool.state == "available" || lastKnown else { return unknown("unread") }
        guard let capacity = pool.capacity else { return unknown("capacityUnknown") }
        // `held` is the owner's own count. Without it the pool was not counted, in this read or the one kept.
        guard pool.held != nil else { return unknown("unread") }
        let places = Self.places(pool)
        let unconfirmed = places.filter { $0.state == .unconfirmed }.count
        return Headline(state: lastKnown ? .lastKnown : .current, occupied: places.filter { $0.state == .held }.count + unconfirmed,
                        capacity: capacity, unconfirmed: unconfirmed, ageSeconds: lastKnown ? ageSeconds : nil, reason: nil)
    }

    /// The small meter of a pool of places other than the numbered one, whose figure is the headline: the
    /// pool's own occupied places out of its own capacity. An allowance owns no place and has no meter, and
    /// a pool that is not read now, or has no known capacity, has none either: an unread meter would be drawn empty.
    static func meter(_ pool: Pool) -> Meter? {
        guard pool.claimKind != ResourceClaimKind.logicalReservation.rawValue, pool.poolClass != "numbered",
              pool.state == "available", pool.held != nil, let capacity = pool.capacity else { return nil }
        return Meter(occupied: places(pool).filter { $0.state == .held || $0.state == .unconfirmed }.count, capacity: capacity)
    }

    /// Sorted keys so two exports of one state are byte-identical. The export is this content as the
    /// service sends it, with the `headline`, and each pool's `places`, `meter` and `closed`, beside the fields they are drawn from.
    /// Each place carries its `help` (S-63), the text resting the pointer on its tile shows, in `language`.
    func json(language: String = "en") throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(Export(content: self, language: language))
    }
    private struct Export: Encodable {
        /// A place as it is exported: the place, keyed by its raw id, what resting on its tile shows, and its readable name
        /// beside the id (S-72).
        struct Shown: Encodable {
            enum Key: CodingKey { case help, name }
            let place: Place
            let help: String
            let name: String
            func encode(to encoder: Encoder) throws {
                try place.encode(to: encoder)
                var derived = encoder.container(keyedBy: Key.self)
                try derived.encode(help, forKey: .help)
                try derived.encode(name, forKey: .name)
            }
        }
        struct Row: Encodable {
            enum Key: CodingKey { case places, meter, closed }
            let pool: Pool
            let content: ResourceRowsContent
            let language: String
            func encode(to encoder: Encoder) throws {
                try pool.encode(to: encoder)
                var derived = encoder.container(keyedBy: Key.self)
                let reason = ResourceRows.unreadReason(content, pool, language: language)
                try derived.encode(ResourceRowsContent.places(pool).map {
                    Shown(place: $0, help: SlotTile.help($0, in: pool, reason: reason, language: language),
                          name: SlotName($0.id, in: pool, language: language).readable)
                }, forKey: .places)
                try derived.encodeIfPresent(ResourceRowsContent.meter(pool), forKey: .meter)
                try derived.encode(ResourceRowsContent.closed(pool), forKey: .closed)
            }
        }
        enum Key: CodingKey { case state, reason, lastKnown, ageSeconds, headline, pools }
        let content: ResourceRowsContent
        let language: String
        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: Key.self)
            try fields.encode(content.state, forKey: .state)
            try fields.encodeIfPresent(content.reason, forKey: .reason)
            try fields.encode(content.lastKnown, forKey: .lastKnown)
            try fields.encodeIfPresent(content.ageSeconds, forKey: .ageSeconds)
            try fields.encode(content.headline, forKey: .headline)
            try fields.encode(content.pools.map { Row(pool: $0, content: content, language: language) }, forKey: .pools)
        }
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
    /// How long a holder has run: as `age` under an hour, then in its two largest units, "1 h 1 min".
    /// It is whole units in words and never a fraction of anything.
    static func running(_ seconds: Int, language: String = "en") -> String {
        let value = max(0, seconds)
        guard value >= 3_600 else { return age(value, language: language) }
        let days = value >= 86_400
        let large = days ? format("age.days", language, [value / 86_400]) : format("age.hours", language, [value / 3_600])
        let rest = days ? value % 86_400 / 3_600 : value % 3_600 / 60
        guard rest > 0 else { return large }
        return large + " " + format(days ? "age.hours" : "age.minutes", language, [rest])
    }
    static func count(_ key: String, _ value: Int, language: String = "en") -> String { format(key, language, [value]) }
    static func named(_ key: String, _ value: String, language: String = "en") -> String { format(key, language, [value]) }
}

struct ResourceRows: View {
    @Environment(\.dynamicTypeSize) private var size
    /// What changed since the reading before (S-29): a headline whose count changed rolls from what it was (S-58).
    @Environment(\.poolChanges) private var changes
    let content: ResourceRowsContent
    var language = "en"
    /// A window scrolls; a render has no scroll view. Either way every place is drawn.
    var scrolling = false
    /// The tickets waiting for these pools, from the same read, in the owner's order. Nil where the rows are
    /// handed none: each pool then counts its waiting in its sentence, as before S-32.
    var waits: [QueuesContent.Wait]? = nil
    /// The day of holders, from the same service (S-52): a strip under each place it keeps. Nil draws no strip.
    var history: HoldHistory.Export? = nil
    /// The board draws the numbered pool and its headline above these rows (S-117), so the rows leave the headline's unknown
    /// words to it as well. Since S-118 the board's waiting line under its places reveals every resource ticket, so rows
    /// under it draw no ticket behind a pool and no fold of them, and count none in a sentence: only the mark of a pool
    /// whose owner records no waiters stays where its ghosts would stand, because unknown is never none.
    var headlineAbove = false
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    // MARK: Waiting work (S-32)

    /// The tickets the overview hands the pools: those of a pool report that was read now. A report kept from
    /// an earlier read has no pool that is read, and none at all has no tickets to stand anywhere.
    static func waits(_ queues: QueuesContent?) -> [QueuesContent.Wait]? {
        guard let queues, queues.resourceState == "observed" else { return nil }
        return queues.waits
    }
    /// Whether what waits for a pool is drawn behind its row, in place of a count in its sentence: for a pool of
    /// places that was read, when the rows were handed the tickets. An allowance owns no place to stand behind,
    /// and its tickets stand behind the pool they wait for, so it keeps its count.
    static func standsBehind(_ pool: ResourceRowsContent.Pool, waits: [QueuesContent.Wait]?) -> Bool {
        waits != nil && pool.claimKind != ResourceClaimKind.logicalReservation.rawValue && pool.state == "available"
    }
    /// What stands behind a pool's last place: a ghost for each ticket that waits for this pool and no other, in
    /// the order the owner published them, never re-sorted here; past the most that are drawn, one tile with the
    /// exact count of the rest. A pool whose owner records no waiters has its mark instead, and a pool that was
    /// not read has nothing, neither a ghost nor a word that says none.
    static func ghosts(_ pool: ResourceRowsContent.Pool, waits: [QueuesContent.Wait]?, language: String = "en") -> [SlotTile.Ghost] {
        guard standsBehind(pool, waits: waits) else { return [] }
        let text = { PreviewStrings.text($0, language: language) }
        // Resting on a ghost names its pool first (S-63): a ghost stands behind its pool, and the words alone do not say which.
        let name = ResourceText.pool(pool.id, language: language)
        func help(_ parts: [String?]) -> String { SlotTile.escaped(([name] + parts).compactMap { $0 }.joined(separator: SlotTile.helpSeparator)) }
        guard pool.waitsRecorded else {
            let words = text("pools.ghost.unrecorded")
            return [SlotTile.Ghost(kind: .unrecorded, id: pool.id + "#unrecorded", pool: pool.id, title: nil,
                                   symbol: SlotTile.ghostSymbol(.unrecorded), status: words, spoken: words, help: help([words]))]
        }
        let tickets = (waits ?? []).filter { $0.pool == pool.id }
        var ghosts = tickets.prefix(SlotTile.mostGhosts).map { wait -> SlotTile.Ghost in
            let age = wait.ageSeconds.map { ResourceText.age($0, language: language) }
            let waiting = wait.state == "waiting"
            let place = QueuesView.place(wait, language: language), unsure = waiting ? nil : text("queues.wait.unknown")
            // The ticket's name is the only label its owner gives it: shown as written and never executed.
            return SlotTile.Ghost(kind: .ticket, id: wait.id, pool: pool.id, title: wait.id,
                                  symbol: waiting ? SlotTile.ghostSymbol(.ticket) : SlotTile.unsureTicketSymbol, status: age,
                                  spoken: [wait.id, place, age, unsure].compactMap { $0 }.joined(separator: ", "),
                                  help: SlotTile.escaped([wait.id, name, place, age, unsure].compactMap { $0 }.joined(separator: SlotTile.helpSeparator)))
        }
        let rest = tickets.count - ghosts.count
        if rest > 0 {
            let words = ResourceText.count("pools.ghost.more", rest, language: language)
            ghosts.append(SlotTile.Ghost(kind: .more, id: pool.id + "#more", pool: pool.id, title: nil,
                                         symbol: SlotTile.ghostSymbol(.more), status: words, spoken: words, help: help([words])))
        }
        return ghosts
    }
    /// What a row draws behind a pool's last place: its ghosts, or under the board's waiting line (S-118), where every ticket
    /// stands in the line, only the mark of a pool whose owner records no waiters. No ticket and no fold stands behind it there.
    static func behind(_ pool: ResourceRowsContent.Pool, waits: [QueuesContent.Wait]?, lineAbove: Bool, language: String = "en") -> [SlotTile.Ghost] {
        ghosts(pool, waits: waits, language: language).filter { !lineAbove || $0.kind == .unrecorded }
    }
    /// How what waits behind a pool moves since the reading before (S-56): its ghosts then are drawn from the tickets that
    /// waited then, as `ghosts` draws them now, and each ticket admitted to one of its places travels as its own ghost,
    /// even where it was folded into "+N more". Nil where the rows were handed no tickets, the comparison holds none from
    /// before, or nothing behind the pool moves.
    static func ghostMotion(_ pool: ResourceRowsContent.Pool, tiles: [SlotTile.Content], ghosts: [SlotTile.Ghost], waits: [QueuesContent.Wait]?,
                            changes: PoolMotion.Changes, language: String = "en") -> SlotTile.GhostMotion? {
        guard let before = changes.waitedBefore, standsBehind(pool, waits: waits) else { return nil }
        let admissions = changes.admissions.filter { $0.pool == pool.id }
        let admitted = admissions.reduce(into: [String: SlotTile.Ghost]()) { found, admission in
            let ticket = before.filter { $0.id == admission.ticket && $0.pool == pool.id }.prefix(1)
            if let ghost = Self.ghosts(pool, waits: Array(ticket), language: language).first, ghost.kind == .ticket { found[admission.ticket] = ghost }
        }
        return SlotTile.ghostMotion(places: tiles, before: Self.ghosts(pool, waits: before, language: language), now: ghosts,
                                    admitted: admitted, admissions: admissions)
    }

    // MARK: Waste (S-33)

    /// The symbol a wasted place carries beside its words, in place of the free place's own.
    static let wasteSymbol = "exclamationmark.square"
    /// What a wasted place says on its second line: that it is free while this many recorded tickets wait for its
    /// pool, then each different reason the owner records for not admitting them, in the owner's order. Nil for a
    /// pool whose free places could not be waste (`ResourceRowsContent.wastes`); only a wasted place shows it. The
    /// reasons are the owner's text, shown as written and never executed.
    static func waste(_ pool: ResourceRowsContent.Pool, waits: [QueuesContent.Wait]?, language: String = "en") -> (words: String, reasons: [String])? {
        guard ResourceRowsContent.wastes(pool), let waiting = pool.waiting else { return nil }
        var seen = Set<String>()
        let reasons = (waits ?? []).filter { $0.pool == pool.id }.compactMap { wait -> String? in
            guard let reason = wait.reason, !reason.isEmpty, seen.insert(reason).inserted else { return nil }
            return reason
        }
        return (ResourceText.count("pools.tile.wasted", waiting, language: language), reasons)
    }

    // MARK: Closed (S-35)

    /// The symbol beside a closed pool's name, before its word.
    static let fullSymbol = "checkmark.circle.fill"
    /// The word beside a closed pool's name, so a full pool is said in words and not by the shape of its row alone.
    /// Nil for a pool that is not closed.
    static func full(_ pool: ResourceRowsContent.Pool, language: String = "en") -> String? {
        ResourceRowsContent.closed(pool) ? PreviewStrings.text("pools.full", language: language) : nil
    }

    /// Why nothing current is shown, or nil when the pools are current. Since S-44 the header also carries the short form,
    /// a small state (`SourceState.pools`); this sentence stays under it, in body text, as the reason.
    static func statusLine(_ content: ResourceRowsContent, language: String = "en") -> String? {
        // Last known with no age: the read cannot be dated, and no age is made up for it.
        if content.lastKnown, content.ageSeconds == nil, content.reason == "clockBeforeReceipt" { return PreviewStrings.text("freshness.lastKnown.undated", language: language) }
        if content.lastKnown { return ResourceText.named("pools.lastKnown", ResourceText.age(content.ageSeconds ?? 0, language: language), language: language) }
        guard content.state != "observed" else { return nil }
        return PreviewStrings.text("pools.reason." + (content.reason ?? "adapterFailed"), language: language)
    }
    /// Why a pool's places are not read, as its unread tiles give it when the pointer rests on them (S-63): the pools' own
    /// sentence where the whole read is not current, else that this pool was not read or its capacity is not known.
    static func unreadReason(_ content: ResourceRowsContent, _ pool: ResourceRowsContent.Pool, language: String = "en") -> String? {
        if let line = statusLine(content, language: language) { return line }
        if pool.state != "available" { return PreviewStrings.text("pools.state.unknown", language: language) }
        return pool.capacity == nil ? PreviewStrings.text("pools.capacity.unknown", language: language) : nil
    }
    /// How full a pool is, in words: never a free place for a pool that could not be read. `waits` false leaves
    /// out who waits, for a pool whose waiting stands behind its row.
    static func summary(_ pool: ResourceRowsContent.Pool, waits: Bool = true, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        func format(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
        }
        var parts: [String] = []
        if pool.state != "available" {
            // Unread is unread for an allowance too: no use is stated for it.
            parts.append(text("pools.state.unknown"))
        } else if pool.claimKind == ResourceClaimKind.logicalReservation.rawValue {
            // An allowance nothing uses says so in words, with its limit, where a used one counts its members.
            if let capacity = pool.capacity { parts.append(pool.members.isEmpty ? format("pools.allowance.empty", capacity) : format("pools.allowance", pool.members.count, capacity)) }
            else { parts.append(text("pools.capacity.unknown")) }
        } else {
            if let capacity = pool.capacity, let held = pool.held { parts.append(format("pools.occupancy", held, capacity)) }
            else { parts.append(text("pools.capacity.unknown")) }
            if let free = pool.free { parts.append(ResourceText.count("pools.free", free, language: language)) }
        }
        return (parts + after(pool, waits: waits, language: language)).joined(separator: " · ")
    }
    /// What follows a pool's count in its sentence: claims nothing confirms, then who waits. The numbered
    /// pool's unconfirmed holders are counted under the headline instead, so its line leaves them out. Where the
    /// waiting stands behind the row as ghosts, or as the mark that says it is not recorded, `waits` is false.
    static func after(_ pool: ResourceRowsContent.Pool, unknownClaims: Bool = true, waits: Bool = true, language: String = "en") -> [String] {
        var parts: [String] = []
        if unknownClaims, let unknown = pool.unknown, unknown > 0 { parts.append(ResourceText.count("pools.unknownClaims", unknown, language: language)) }
        guard waits else { return parts }
        if !pool.waitsRecorded { parts.append(PreviewStrings.text("pools.waiting.unrecorded", language: language)) }
        else if let waiting = pool.waiting, waiting > 0 { parts.append(ResourceText.count("pools.waiting", waiting, language: language)) }
        return parts
    }

    /// The headline as it is written and spoken. The view draws exactly this and a test reads it.
    struct HeadlineWords: Equatable {
        /// "5 of 6", the one large text. Nil where no figure can honestly be given.
        let figure: String?
        /// With no figure: the unknown state in words. It is body text, with a symbol, and is never a number.
        let unknown: String?
        /// The mark on a figure kept from an earlier read: that it is last known, and its age where it can be dated.
        /// It is body text, with a symbol, on the figure's own line.
        let lastKnown: String?
        /// The line under a figure counting holders nothing confirms. Nil when there is none.
        let unconfirmed: String?
        /// All of it in words, as it is spoken: the figure with what it counts, then each small line.
        let spoken: String
    }
    static let unknownSymbol = "questionmark.circle"
    static let lastKnownSymbol = "clock.arrow.circlepath"
    static func headline(_ content: ResourceRowsContent, language: String = "en") -> HeadlineWords {
        let text = { PreviewStrings.text($0, language: language) }
        func format(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
        }
        let headline = content.headline
        guard let occupied = headline.occupied, let capacity = headline.capacity else {
            // Each unknown has its own words: a pool that is there but unread or uncapped says which.
            let words = switch headline.reason {
            case "unread": text("pools.state.unknown")
            case "capacityUnknown": text("pools.capacity.unknown")
            default: text("pools.headline.unknown")
            }
            return HeadlineWords(figure: nil, unknown: words, lastKnown: nil, unconfirmed: nil, spoken: words)
        }
        // A last-known figure with no age is not given one: its read cannot be dated.
        let lastKnown: String? = headline.state != .lastKnown ? nil
            : headline.ageSeconds.map { ResourceText.named("pools.headline.lastKnown", ResourceText.age($0, language: language), language: language) }
                ?? text("pools.headline.lastKnown.undated")
        let unconfirmed = headline.unconfirmed.flatMap { $0 > 0 ? ResourceText.count("pools.headline.unconfirmed", $0, language: language) : nil }
        return HeadlineWords(figure: format("pools.headline", occupied, capacity), unknown: nil, lastKnown: lastKnown, unconfirmed: unconfirmed,
                             spoken: ([format("pools.headline.spoken", occupied, capacity), lastKnown, unconfirmed] as [String?]).compactMap { $0 }.joined(separator: ", "))
    }
    /// The headline's figure as the reading before drew it, where the two readings show its count changed (S-58), and
    /// nil where it did not roll: no figure now, a figure kept from an earlier read, or no change in the numbered pool.
    /// The reading before is known here only by what changed in it, which is exact for the count: a place filled was
    /// not occupied before and one drained was, and a place listed in one reading only is a fill or a drain of it. A
    /// change in capacity is not in it, so the capacity is the one read now and never rolls.
    static func previousFigure(_ content: ResourceRowsContent, changes: PoolMotion.Changes, language: String = "en") -> String? {
        guard let before = previousOccupied(content, changes: changes), let capacity = content.headline.capacity else { return nil }
        return String(format: PreviewStrings.text("pools.headline", language: language), locale: Locale(identifier: language), before, capacity)
    }
    /// The headline's occupied count as the reading before had it, where it changed (S-58): what the board's count rolls from (S-117).
    static func previousOccupied(_ content: ResourceRowsContent, changes: PoolMotion.Changes) -> Int? {
        let headline = content.headline
        guard headline.state == .current, let pool = content.headlinePool, let occupied = headline.occupied, let capacity = headline.capacity else { return nil }
        let filled = changes.filled.filter { $0.pool == pool.id }.count, drained = changes.drained.filter { $0.pool == pool.id }.count
        let before = occupied - filled + drained
        guard before != occupied, (0...capacity).contains(before) else { return nil }
        return before
    }
    /// Whether the reading before was at capacity, where the headline's count changed between the two (S-132): nil otherwise.
    static func wasAtCapacity(_ content: ResourceRowsContent, changes: PoolMotion.Changes) -> Bool? {
        guard let before = previousOccupied(content, changes: changes), let capacity = content.headline.capacity, capacity > 0 else { return nil }
        return before >= capacity
    }
    /// Whether the board says "At capacity" (S-117): the numbered pool alone, read now, with every place of its discovered
    /// capacity occupied. A holder nothing confirms still occupies its place, so it counts. Another pool's fullness, a figure
    /// kept from an earlier read and an unknown figure never do.
    static func atCapacity(_ content: ResourceRowsContent) -> Bool {
        let headline = content.headline
        guard headline.state == .current, let occupied = headline.occupied, let capacity = headline.capacity, capacity > 0 else { return false }
        return occupied >= capacity
    }
    /// The numbered pool's line beside the headline. The figure replaces its count, so with a figure only
    /// who waits is left, after the mark of a figure that is last known; with none, the unknown words stand
    /// where the count was.
    static func headlineLine(_ pool: ResourceRowsContent.Pool, _ words: HeadlineWords, waits: Bool = true, language: String = "en") -> String {
        (([words.unknown, words.lastKnown] as [String?]).compactMap { $0 } + after(pool, unknownClaims: words.figure == nil, waits: waits, language: language)
         + [ResourceText.origin(pool.capacityOrigin, language: language)]).joined(separator: " · ")
    }
    /// The numbered pool's day in words, under the headline (S-53): the three figures on one line and, where part of the
    /// window is unknown, how much of it they cover on the next. With nothing observed yet they say there is no history,
    /// and no zero is shown. Rows handed no history say nothing of it.
    struct FigureWords: Equatable {
        /// "Last 24 hours: 3 hours 20 minutes at full · peak 3 of 3 slots · 1,240 idle slot-minutes", parted as the row's
        /// own sentences are. Nil with no history yet.
        let figures: String?
        /// "No history yet", in place of the figures.
        let none: String?
        /// "These figures cover 22 hours 30 minutes of the last 24 hours". Nil when the whole window was observed.
        let coverage: String?
        var lines: [String] { ([figures ?? none, coverage] as [String?]).compactMap { $0 } }
    }
    static func figures(_ history: HoldHistory.Export?, pool: ResourceRowsContent.Pool?, language: String = "en") -> FigureWords? {
        guard let history, let pool, pool.poolClass == "numbered" else { return nil }
        let text = { PreviewStrings.text($0, language: language) }
        func format(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: text(key), locale: Locale(identifier: language), arguments: arguments)
        }
        guard let summary = history.summary(pool: pool.id), summary.coveredMilliseconds > 0 else {
            return FigureWords(figures: nil, none: text("history.figures.none"), coverage: nil)
        }
        let minute = 60_000
        // Exactly no time at full is said as no minutes, not as "less than 1 minute".
        let full = summary.fullMilliseconds == 0 ? ResourceText.count("history.minutes", 0, language: language)
            : HistoryStrip.duration(summary.fullMilliseconds / minute, language: language)
        let parts = [format("history.figures.full", full),
                     format("history.figures.peak", summary.peak, ResourceText.count("history.figures.slots", summary.places, language: language)),
                     ResourceText.count("history.figures.idle", summary.idleSlotMinutes, language: language)]
        let coverage = summary.hasUnknown
            ? format("history.figures.coverage", HistoryStrip.duration(summary.coveredMilliseconds / minute, language: language)) : nil
        return FigureWords(figures: format("history.summary", parts.joined(separator: " · ")), none: nil, coverage: coverage)
    }
    /// The symbol before that line: for a headline that is unknown or last known, never for a current figure.
    static func headlineSymbol(_ words: HeadlineWords) -> String? {
        words.figure == nil ? unknownSymbol : words.lastKnown != nil ? lastKnownSymbol : nil
    }
    /// A pool's line as it is spoken: its name, its class, "full" where it is closed, then how full it is.
    static func accessibilityText(_ pool: ResourceRowsContent.Pool, language: String = "en") -> String {
        ([ResourceText.pool(pool.id, language: language), ResourceText.poolClass(pool.poolClass, language: language), full(pool, language: language),
          summary(pool, language: language)] as [String?]).compactMap { $0 }.joined(separator: ", ")
    }
    /// The numbered pool's line as it is spoken: its name, "full" where it is closed, the headline in words, then who waits.
    static func accessibilityText(_ pool: ResourceRowsContent.Pool, _ words: HeadlineWords, language: String = "en") -> String {
        (([ResourceText.pool(pool.id, language: language), ResourceText.poolClass(pool.poolClass, language: language), full(pool, language: language),
           words.spoken] as [String?]).compactMap { $0 }
         + after(pool, unknownClaims: words.figure == nil, language: language)).joined(separator: ", ")
    }
    /// The places that use an allowance, by their own slot names, or nil where there is none to list:
    /// an allowance with no member is its one line and nothing beneath it.
    static func memberLine(_ pool: ResourceRowsContent.Pool) -> String? {
        guard pool.claimKind == ResourceClaimKind.logicalReservation.rawValue, !pool.members.isEmpty else { return nil }
        return pool.members.joined(separator: " · ")
    }
    /// The palette role a lease is drawn in: held, the outline of a free place, or a holder nothing confirms.
    static func role(_ lease: String) -> Palette {
        switch lease {
        case LeasePresentation.occupied.rawValue: .held
        case LeasePresentation.available.rawValue: .freeOutline
        default: .unconfirmed
        }
    }
    static func tint(_ lease: String) -> Color { role(lease).color }
    /// What a line saying the pools are not current is drawn in: stale for an earlier read that was kept,
    /// attention for one that could not be read at all.
    static func unreadRole(_ content: ResourceRowsContent) -> Palette { content.lastKnown ? .stale : .attention }
    /// How much colour the pools keep: their source's own age, when what is shown is kept as last known (S-60).
    static func saturation(_ content: ResourceRowsContent) -> Double { SlotTile.saturation(lastKnown: content.lastKnown, ageSeconds: content.ageSeconds) }
    /// How strongly the pools are drawn (S-116): a reading kept as last known is muted at once, on the first failure, so
    /// yesterday's yellow is never shown as live. Its colour then fades with its age as before (S-60).
    static func emphasis(_ content: ResourceRowsContent) -> Double { content.lastKnown ? retainedEmphasis : 1 }
    static let retainedEmphasis = 0.58

    /// How a place is drawn: only a free place is hollow. An unread one is tinted through in the colour
    /// of the unconfirmed, so a place nothing current vouches for is never taken for an empty one. A wasted
    /// place is still free and still hollow; its outline is the waste role. Only a free place can be wasted.
    static func tile(_ state: ResourceRowsContent.Place.State, wasted: Bool = false) -> (fill: Color, edge: Color) {
        switch state {
        case .held: (tint(LeasePresentation.occupied.rawValue), tint(LeasePresentation.occupied.rawValue))
        case .unconfirmed: (tint(LeasePresentation.unknown.rawValue), tint(LeasePresentation.unknown.rawValue))
        case .free: (.clear, wasted ? Palette.waste.color : tint(LeasePresentation.available.rawValue))
        case .unread: (tint(LeasePresentation.unknown.rawValue).opacity(0.3), tint(LeasePresentation.unknown.rawValue))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // A pool source that could not be read says so on this line, small, with its age (S-44).
            HStack(alignment: .firstTextBaseline) {
                Label(text("pools.title"), systemImage: "square.grid.3x2").typeStyle(.title)
                Spacer(minLength: 8)
                // The section's state label is the Mac card's (StudioCard). The iPad (S-89) draws the Studio's slots in its
                // own dashboard and never draws these rows.
                #if os(macOS)
                if let state = SourceState.pools(content, language: language) {
                    SourceStateLabel(state: state, sectionKey: "pools.title", language: language)
                }
                #endif
            }
            if let status = Self.statusLine(content, language: language) {
                Label(status, systemImage: "questionmark.circle").typeStyle(.body).foregroundStyle(Self.unreadRole(content).color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The pools lose their colour as their source ages (S-60); the title's stale mark and the status line keep theirs.
            Group { if scrolling { ScrollView { rows } } else { rows } }.grayscale(1 - Self.saturation(content)).opacity(Self.emphasis(content))
            Text(text("pools.note")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("pools.title"))
    }
    /// The space either side of the hairline between two pools. A pool's own lines are `poolSpacing` apart, so its name,
    /// meter and tiles sit closer to each other than to the next pool, with no box to hold them together (S-37).
    static let poolGap: CGFloat = 4
    static let poolSpacing: CGFloat = 2
    private var rows: some View {
        let words = Self.headline(content, language: language)
        return VStack(alignment: .leading, spacing: 4) {
            // With no numbered pool to stand above, the headline still says that it is unknown.
            if !headlineAbove, content.headlinePool == nil, let unknown = words.unknown {
                Label(unknown, systemImage: Self.unknownSymbol).typeStyle(.body).foregroundStyle(Self.unreadRole(content).color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The pools on the surface, one after another, a hairline between each two and none around any.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(content.pools.enumerated()), id: \.element.id) { index, pool in
                    if index > 0 { Hairline().padding(.vertical, Self.poolGap) }
                    row(pool, headline: pool.id == content.headlinePool?.id ? words : nil)
                }
            }
        }
    }
    /// Every meter is this wide, whatever its pool holds, so a pool's name line keeps its room for words.
    static let meterWidth: CGFloat = 14
    /// A pool's small meter: a mark for each of its places, in their order and coloured as their tiles are.
    private func meter(_ pool: ResourceRowsContent.Pool) -> some View {
        let places = ResourceRowsContent.places(pool)
        let gap: CGFloat = places.count > 6 ? 0.5 : 1
        let wide = max(1, (Self.meterWidth - gap * CGFloat(places.count - 1)) / CGFloat(max(1, places.count)))
        return HStack(spacing: gap) {
            ForEach(places) { place in
                let look = Self.tile(place.state, wasted: place.wasted)
                RoundedRectangle(cornerRadius: 1).fill(look.fill).overlay(RoundedRectangle(cornerRadius: 1).strokeBorder(look.edge, lineWidth: 0.5))
                    .frame(width: wide, height: 8)
            }
        }
    }
    private func row(_ pool: ResourceRowsContent.Pool, headline: HeadlineWords?) -> some View {
        let tiles = SlotTile.contents(pool, waits: waits, language: language)
        let ghosts = Self.behind(pool, waits: waits, lineAbove: headlineAbove, language: language)
        // Where the waiting stands behind the row it is not counted again in the sentence. What is spoken keeps it.
        let counted = !Self.standsBehind(pool, waits: waits)
        let unread = pool.state == "available" ? Palette.secondaryText : Self.unreadRole(content)
        return VStack(alignment: .leading, spacing: Self.poolSpacing) {
            // One line: the pool, its class and how full it is. The sentence wraps before any of it is cut. Where the text is
            // too large for even that, the line breaks after the name, and then after the figure, so nothing is cut (S-36).
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    named(pool, headline: headline)
                    marks(pool)
                    sentence(pool, headline: headline, counted: counted, unread: unread)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) { named(pool, headline: headline) }
                    HStack(alignment: .firstTextBaseline, spacing: 6) { marks(pool); sentence(pool, headline: headline, counted: counted, unread: unread) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    figure(headline)
                    name(pool)
                    HStack(alignment: .firstTextBaseline, spacing: 6) { marks(pool) }
                    sentence(pool, headline: headline, counted: counted, unread: unread)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(headline.map { Self.accessibilityText(pool, $0, language: language) } ?? Self.accessibilityText(pool, language: language))
            // Under the figure, in body text: how many of its holders nothing confirms.
            if let unconfirmed = headline?.unconfirmed, let symbol = SlotTile.symbol(.unconfirmed) {
                Label(unconfirmed, systemImage: symbol).typeStyle(.body).foregroundStyle(Palette.unconfirmed.color)
                    .fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
            }
            // Under the headline, in body text: the numbered pool's day in three figures, and how much of it they cover.
            if headline != nil, let figures = Self.figures(history, pool: pool, language: language) {
                ForEach(figures.lines, id: \.self) { line in
                    Text(verbatim: line).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
                }
            }
            // An allowance owns no place. Its members are places drawn in their own pools, listed here by name.
            if let members = Self.memberLine(pool) {
                Text(verbatim: members).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            }
            // Behind the last place, what waits for the pool: in the same lines as the places, never among them.
            // A closed pool's places are one track; what waits behind it is never joined to it.
            if !tiles.isEmpty || !ghosts.isEmpty {
                SlotTileRows(tiles: tiles, ghosts: ghosts, closed: ResourceRowsContent.closed(pool),
                             helps: SlotTile.helps(pool, reason: Self.unreadReason(content, pool, language: language), language: language),
                             strips: HistoryStrip.strips(pool, history: history) ?? [:], language: language,
                             motion: headlineAbove ? nil : Self.ghostMotion(pool, tiles: tiles, ghosts: ghosts, waits: waits, changes: changes, language: language))
            }
        }
        // Straight on the surface, the column's whole width: no box, no inset (S-37).
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
    /// The numbered pool leads with the headline: the one large text, and the only text in the numeral style. A count
    /// that changed since the reading before rolls to its new value (S-58).
    @ViewBuilder private func figure(_ headline: HeadlineWords?) -> some View {
        if let figure = headline?.figure {
            // Numerals leave the top and bottom of a line of this size empty: the row takes back four points of each.
            RollingCount(old: Self.previousFigure(content, changes: changes, language: language), new: figure).typeStyle(.numeral).lineLimit(1).fixedSize()
                .foregroundStyle((content.lastKnown ? Palette.stale : Palette.text).color).padding(.vertical, -4)
        }
    }
    private func name(_ pool: ResourceRowsContent.Pool) -> some View {
        Text(verbatim: ResourceText.pool(pool.id, language: language)).typeStyle(.title).lineLimit(1).fixedSize()
    }
    /// The figure, where there is one, and the pool's name.
    @ViewBuilder private func named(_ pool: ResourceRowsContent.Pool, headline: HeadlineWords?) -> some View {
        figure(headline)
        name(pool)
    }
    /// The meter, the word of a closed pool, and the pool's class.
    @ViewBuilder private func marks(_ pool: ResourceRowsContent.Pool) -> some View {
        // Half the line's own spacing either side, so the meter costs the words beside it little room.
        if ResourceRowsContent.meter(pool) != nil { meter(pool).padding(.horizontal, -3) }
        // A closed pool says so beside its name, quietly: body text like its class, in the row's text.
        if let full = Self.full(pool, language: language) {
            HStack(spacing: 2) {
                // Set as text, the symbol keeps to the words' line: an image would reach below it, and a pool that closes would
                // grow its row by part of a point and move every row under it.
                Text(Image(systemName: Self.fullSymbol)).accessibilityHidden(true)
                Text(verbatim: full).lineLimit(1)
            }
            .typeStyle(.body).foregroundStyle(Palette.text.color).fixedSize()
        }
        Text(verbatim: ResourceText.poolClass(pool.poolClass, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize()
    }
    /// How full the pool is, in words: it takes what room the line has left and wraps in it. It asks for little, so a
    /// line that has room for the rest keeps it on one line.
    private func sentence(_ pool: ResourceRowsContent.Pool, headline: HeadlineWords?, counted: Bool, unread: Palette) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            // An unknown headline is body text, with a symbol: it is never the largest text here.
            if let symbol = headline.flatMap(Self.headlineSymbol) { Image(systemName: symbol) }
            Text(verbatim: headline.map { Self.headlineLine(pool, $0, waits: counted, language: language) }
                 ?? Self.summary(pool, waits: counted, language: language) + " · " + ResourceText.origin(pool.capacityOrigin, language: language))
                .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        }
        .typeStyle(.body).foregroundStyle(unread.color)
        .frame(minWidth: TypeScale.scaled(Self.sentenceRoom, size), idealWidth: TypeScale.scaled(Self.sentenceRoom, size), maxWidth: .infinity,
               alignment: .trailing)
    }
    /// The least the sentence asks of a line before the line breaks, at the default text size. It grows with the text.
    static let sentenceRoom: CGFloat = 60
}
