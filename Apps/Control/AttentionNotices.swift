import AppKit
import Combine
import SwiftUI
import UserNotifications

// Two things raise a notification (S-73): debris, a place whose holder's process is gone, and a branch entering a state
// on S-46's list (`QueuesContent.attentionStates`). Debris is a claim whose liveness word is `absent`, and nothing else:
// a half-written or unreadable claim is not known to be gone.
//
// `AttentionNotices.diff` is pure. An item is new when it is true now and was not at the reading before; it is said once,
// nothing is said while it stays true, and it is said again only after it has cleared and returned. Each pool and each
// merge queue is a scope of its own. A scope that is not read now, is kept from an earlier read or is stale says nothing
// and forgets nothing: unknown is not cleared. A scope read for the first time says every item that is true in it, once.
// More than three new items at once fold into one notice.
//
// A notice says what and where, and its one action opens the window. It never offers to prune, release or retry, and
// nothing here touches a lease or a queue. Permission is asked for only when the Settings toggle is turned on: never at
// launch, never from a launcher and never in a test. Until it is given, the same items mark the menu-bar item and the
// window's toolbar. What marks them is what is true in the scopes read now; a scope not read now marks nothing.
enum AttentionNotices {
    /// One thing that needs Greg: a place held by a gone process, or a branch in a state that needs him.
    struct Item: Codable, Hashable, Identifiable {
        enum Kind: String, Codable { case debris, branch }
        let kind: Kind
        /// The key it is told apart by: pool, place and process for debris; queue, branch and state for a branch.
        let id: String
        /// The pool or the merge queue's owner it belongs to: its scope.
        let scope: String
        /// Debris: the place and its holder's process and label, as the owner records them.
        var place: String? = nil
        var processID: Int32? = nil
        var label: String? = nil
        /// A branch: its name and the owner's word for its state, shown as itself.
        var branch: String? = nil
        var state: String? = nil
        static func == (one: Item, other: Item) -> Bool { one.id == other.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }
    /// What one reading says, scope by scope. A scope that is absent, or nil, is not current: it is not known.
    typealias Reading = [String: [Item]?]

    static func poolScope(_ pool: String) -> String { "pool:" + pool }
    static func queueScope(_ owner: String) -> String { "queue:" + owner }
    /// The liveness word an owner gives a holder whose process is gone. No other word is debris.
    static let goneLiveness = "absent"

    /// What a card's reading says. A pools source or a queues source that the freshness contract does not call current
    /// says nothing, whatever it carries.
    static func reading(_ content: CardContent) -> Reading {
        var reading = Reading()
        if current(content, SourceAge.pools), let resources = content.resources { reading.merge(debris(resources)) { $1 } }
        if current(content, SourceAge.queues), let queues = content.queues { reading.merge(branches(queues)) { $1 } }
        return reading
    }
    /// A source is current unless the card's ages say otherwise. A card with no ages (a capture's own read) is as read.
    static func current(_ content: CardContent, _ source: String) -> Bool {
        guard let age = content.freshness?.first(where: { $0.source == source }) else { return true }
        return age.state == SourceAge.current
    }
    /// Each pool read now: its places held by a process that is gone, in the owner's order. A read kept from before, an
    /// unread report and a pool its owner could not read say nothing.
    static func debris(_ resources: ResourceRowsContent) -> Reading {
        guard resources.state == "observed", !resources.lastKnown else { return [:] }
        var reading = Reading()
        for pool in resources.pools where pool.state == "available" {
            reading[poolScope(pool.id)] = pool.claims.filter { $0.liveness == goneLiveness }.map { claim in
                Item(kind: .debris, id: ["debris", pool.id, claim.id, claim.processID.map(String.init) ?? "-"].joined(separator: ":"),
                     scope: poolScope(pool.id), place: claim.id, processID: claim.processID, label: claim.label)
            }
        }
        return reading
    }
    /// Each merge queue read now: its branches in a state on S-46's list, in the owner's order. A queue showing its last
    /// word, or one not read, says nothing.
    static func branches(_ queues: QueuesContent) -> Reading {
        guard queues.mergeState == "observed" else { return [:] }
        var reading = Reading()
        for queue in queues.merge where queue.state == "observed" && !queue.lastKnown {
            reading[queueScope(queue.owner)] = queue.items.filter(\.needsAttention).map { item in
                Item(kind: .branch, id: ["branch", queue.owner, item.branch, item.state].joined(separator: ":"), scope: queueScope(queue.owner),
                     branch: item.branch, state: item.state)
            }
        }
        return reading
    }

    /// What is known of each scope so far: the items true at its last current reading.
    struct Memory: Equatable {
        private(set) var scopes: [String: Set<Item>] = [:]
        /// Takes a reading and says what in it is new, in the reading's order: pools before queues, each by its scope.
        mutating func take(_ reading: Reading) -> [Item] {
            let new = AttentionNotices.diff(self, reading)
            for (scope, items) in reading { if let items { scopes[scope] = Set(items) } }
            return new
        }
    }
    /// Everything true in the scopes a reading calls current, in the reading's order.
    static func standing(_ reading: Reading) -> [Item] {
        reading.keys.sorted().flatMap { (reading[$0] ?? nil) ?? [] }
    }
    /// The items of `reading` that are new against `memory`: true now and not true at their scope's last current reading.
    /// A scope never read before says everything true in it; a scope not current now says nothing.
    static func diff(_ memory: Memory, _ reading: Reading) -> [Item] {
        reading.keys.sorted().flatMap { scope -> [Item] in
            guard let items = reading[scope] ?? nil else { return [] }
            guard let before = memory.scopes[scope] else { return items }
            return items.filter { !before.contains($0) }
        }
    }
    /// The new items between two readings, the second taken after the first.
    static func diff(from before: Reading?, to now: Reading) -> [Item] {
        var memory = Memory()
        if let before { _ = memory.take(before) }
        return diff(memory, now)
    }

    // MARK: Notices

    /// One notification: what and where, and the one thing it offers, opening the window.
    struct Notice: Codable, Equatable {
        enum Action: String, Codable, CaseIterable { case open }
        let title: String
        let body: String
        /// The items it tells of, by id.
        let items: [String]
        let folded: Bool
        var actions: [Action] = [.open]
    }
    /// More new items than this at once are one notice.
    static let mostSeparate = 3
    static func notices(_ new: [Item], language: String = "en") -> [Notice] {
        guard new.count > mostSeparate else { return new.map { notice($0, language: language) } }
        return [folded(new, language: language)]
    }
    static func notice(_ item: Item, language: String = "en") -> Notice {
        let text = { PreviewStrings.text($0, language: language) }
        let locale = Locale(identifier: language)
        switch item.kind {
        case .debris:
            let pool = ResourceText.pool(String(item.scope.dropFirst("pool:".count)), language: language)
            let place = item.place ?? ""
            let holder = item.label ?? item.processID.map(String.init) ?? place
            return Notice(title: text("attention.debris.title"),
                          body: String(format: text("attention.debris.body"), locale: locale, place, pool, holder),
                          items: [item.id], folded: false)
        case .branch:
            let owner = QueuesView.ownerName(String(item.scope.dropFirst("queue:".count)))
            return Notice(title: text("attention.branch.title"),
                          body: String(format: text("attention.branch.body"), locale: locale, item.branch ?? "", owner, item.state ?? ""),
                          items: [item.id], folded: false)
        }
    }
    /// Several items as one notice: how many, then how many of each kind.
    static func folded(_ items: [Item], language: String = "en") -> Notice {
        let debris = items.filter { $0.kind == .debris }.count, branches = items.count - debris
        let parts = [debris > 0 ? ResourceText.count("attention.folded.debris", debris, language: language) : nil,
                     branches > 0 ? ResourceText.count("queues.attention.count", branches, language: language) : nil].compactMap { $0 }
        return Notice(title: count(items.count, language: language), body: parts.joined(separator: ", "), items: items.map(\.id), folded: true)
    }
    /// "4 items need action": the folded title, and what the menu-bar item and the window's mark say.
    static func count(_ items: Int, language: String = "en") -> String { ResourceText.count("attention.count", items, language: language) }
    static let symbol = "exclamationmark.triangle"

    // MARK: Export

    /// `--capture-format attention-json`: what the reading now raises against the reading before, and what is true now.
    struct Export: Codable, Equatable {
        let notices: [Notice]
        let standing: [Item]
        func json() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            return try encoder.encode(self)
        }
    }
    /// The reading before, from the files a capture names: the pools of `--motion-from` and the merge queues of
    /// `--queues-before`. Neither named is no reading before, as at launch. A file that is not a supported report is an
    /// error: the capture fails and writes nothing.
    static func before(pools: URL?, queues: URL?) throws -> Reading? {
        guard pools != nil || queues != nil else { return nil }
        var reading = Reading()
        if let pools { reading.merge(debris(try PoolMotion.resourceReading(pools).resources)) { $1 } }
        if let queues {
            guard let data = try? Data(contentsOf: queues), let report = try? QueueOwnerReport.decode(data), report.isSupported else {
                throw PreviewError.motionReadingUnreadable
            }
            reading.merge(branches(QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil,
                                                 queues: report, queueFailure: nil, queueAgeSeconds: nil))) { $1 }
        }
        return reading
    }
    static func export(from before: Reading?, to now: Reading) -> Export {
        var memory = Memory()
        if let before { _ = memory.take(before) }
        let new = memory.take(now)
        return Export(notices: notices(new), standing: standing(now))
    }
}

/// Where notices go. The app's is the system's; a test's records what it was asked.
@MainActor protocol AttentionCenter: AnyObject {
    /// Asks the system for permission, which shows its prompt. Only the Settings toggle calls it.
    func requestPermission() async -> Bool
    /// Whether permission is given now, asking nothing.
    func permitted() async -> Bool
    func post(_ notice: AttentionNotices.Notice) async
}

/// The app's notices, from the service model's readings (S-73). One per app; the window and the menu-bar item read it.
@MainActor final class AttentionModel: ObservableObject {
    static let defaultsKey = "attention.notify"
    /// The Settings toggle. Off unless Greg turned it on.
    @Published private(set) var enabled: Bool
    /// The system's answer, once asked or checked.
    @Published private(set) var permitted = false
    /// Turned on and asked, and refused.
    @Published private(set) var refused = false
    /// What is true now, scope by scope as last read.
    @Published private(set) var standing: [AttentionNotices.Item] = []
    private var memory = AttentionNotices.Memory()
    private let defaults: UserDefaults
    private let center: AttentionCenter?
    private var following: AnyCancellable?
    /// What a notice's one action does: opens the window, as the menu-bar item's Open does.
    var openWindow: (() -> Void)? { didSet { (center as? SystemAttentionCenter)?.open = openWindow } }
    init(defaults: UserDefaults, center: AttentionCenter?) {
        self.defaults = defaults; self.center = center
        enabled = defaults.bool(forKey: Self.defaultsKey)
    }
    /// Takes each reading the app's one model makes, whether or not a window is open.
    func follow(_ model: ServiceModel) {
        following = model.$state.dropFirst().sink { [weak self] state in
            Task { @MainActor in self?.observe(CardContent.service(state)) }
        }
    }
    /// Notices are posted only when the toggle is on and the system allows them.
    var delivering: Bool { enabled && permitted }
    /// The menu-bar item and the window mark what is true while notices are not delivered.
    var marked: Bool { !standing.isEmpty && !delivering }
    /// At launch: whether permission is already given, asking nothing.
    func start() async {
        guard enabled, let center else { return }
        permitted = await center.permitted()
    }
    /// The Settings toggle. Turning it on asks for permission; turning it off asks nothing.
    func setEnabled(_ on: Bool) async {
        enabled = on
        defaults.set(on, forKey: Self.defaultsKey)
        guard on, let center else { refused = false; return }
        permitted = await center.requestPermission()
        refused = !permitted
    }
    /// Takes a reading: remembers it, hands what is new to the centre when notices are delivered, and returns it. Readings
    /// are taken in the order they come; only the posting waits.
    @discardableResult func observe(_ content: CardContent) -> [AttentionNotices.Notice] {
        let reading = AttentionNotices.reading(content)
        let new = memory.take(reading)
        standing = AttentionNotices.standing(reading)
        let notices = AttentionNotices.notices(new)
        if delivering, let center, !notices.isEmpty {
            posting = Task { [previous = posting] in
                await previous?.value
                for notice in notices { await center.post(notice) }
            }
        }
        return notices
    }
    /// The posts handed to the centre so far, in order; a test waits on it.
    private(set) var posting: Task<Void, Never>?
}

/// The system's notification centre. Made only by the app for a live source, never in a test or a capture.
@MainActor final class SystemAttentionCenter: NSObject, AttentionCenter, UNUserNotificationCenterDelegate {
    nonisolated static let category = "signalbox.attention"
    private let center = UNUserNotificationCenter.current()
    /// What the one action does: opens the window.
    var open: (() -> Void)?
    override init() {
        super.init()
        center.delegate = self
        center.setNotificationCategories([Self.notificationCategory()])
    }
    /// Every notice's category: its one action opens the window, and nothing else is offered.
    nonisolated static func notificationCategory(language: String = "en") -> UNNotificationCategory {
        let actions = AttentionNotices.Notice.Action.allCases.map { action in
            switch action {
            case .open: UNNotificationAction(identifier: action.rawValue, title: PreviewStrings.text("menubar.open", language: language), options: [.foreground])
            }
        }
        return UNNotificationCategory(identifier: category, actions: actions, intentIdentifiers: [])
    }
    func requestPermission() async -> Bool { (try? await center.requestAuthorization(options: [.alert])) ?? false }
    func permitted() async -> Bool { await center.notificationSettings().authorizationStatus == .authorized }
    func post(_ notice: AttentionNotices.Notice) async {
        let content = UNMutableNotificationContent()
        content.title = notice.title; content.body = notice.body; content.categoryIdentifier = Self.category
        try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
    /// A notice is shown even while the app is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list] }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        // Opening the notice or its one action opens the window; dismissing it does nothing.
        guard response.actionIdentifier != UNNotificationDismissActionIdentifier else { return }
        await MainActor.run { self.open?() }
    }
}

/// The Settings control (S-73): the toggle that asks for permission, what it means, and a refusal when there was one.
struct AttentionSettingsView: View {
    @ObservedObject var model: AttentionModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(PreviewStrings.text("settings.attention"), isOn: Binding(get: { model.enabled }, set: { on in Task { await model.setEnabled(on) } }))
            Text(PreviewStrings.text("settings.attention.note")).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            if model.refused {
                Label(PreviewStrings.text("settings.attention.refused"), systemImage: AttentionNotices.symbol)
                    .foregroundStyle(Palette.attention.color).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The window's mark (S-73): how many items need action, while notices are not delivered.
struct AttentionMark: View {
    @ObservedObject var model: AttentionModel
    var body: some View {
        if model.marked {
            Label(AttentionNotices.count(model.standing.count), systemImage: AttentionNotices.symbol)
                .foregroundStyle(Palette.attention.color)
        }
    }
}
