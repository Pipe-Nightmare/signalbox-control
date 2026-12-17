import SignalboxCore
import SwiftUI

// The Studio and its devices are one track with block sections (S-49), in the manner of a signal-box diagram: one
// horizontal track per machine, divided into blocks. A block is one of the machine's pools of places, and inside it
// stand that pool's tiles (S-27), the same `Place` ids as S-25's. The track is the thin line and the labels that join
// the blocks. It is not a second drawing of occupancy and carries no state of its own.
//
// The blocks stand in one stable order, whatever order a report lists its pools in: the numbered pool first, then the
// pools this app knows in the order it learnt of them, then any other pool by its id (D-20). An allowance owns no place,
// so it is a one-line note on the track and never a block. The devices hang beneath their host on a short branch, each
// as S-48's glyph, under the track at every width and never beside it, so that a device is not read as simulator
// capacity. A track whose pools could not be read is drawn broken, with the unknown symbol and words, and no free tile.
// Order and ids are the same from read to read: motion and selection depend on them. The Studio's track is the first;
// a linked Worker's (S-50) goes beneath it.
//
// Each paired Worker is a track under the Studio's (S-50), with one block per pool it reported. A Worker reports counts,
// not slots, so a block is the pool's name and how many places the Worker says it has, in words, with no tile and no
// holder: it is capacity the Worker claims, never a slot seen free, and it enters neither the headline nor any meter. The
// head of the track carries the Worker's readiness state with its symbol and word, and its reasons, as its card does. A
// dropped link turns the track stale and then unavailable while it keeps the last report and its age (S-43's rule, from
// the registry). A Worker whose pairing is pending, lapsed or revoked has no track: its request stays in the pairing view.

struct MachineTrack: Equatable, Identifiable {
    /// One block section: one pool of places, with its places in the owner's slot order.
    struct Block: Equatable, Identifiable {
        let pool: ResourceRowsContent.Pool
        /// The pool's id: a block is the same block from read to read.
        var id: String { pool.id }
        /// The places its tiles stand for: S-25's, ids and all.
        var places: [ResourceRowsContent.Place] { ResourceRowsContent.places(pool) }
        /// The tiles inside the block: S-27's.
        func tiles(waits: [QueuesContent.Wait]? = nil, language: String = "en") -> [SlotTile.Content] {
            SlotTile.contents(pool, waits: waits, language: language)
        }
        /// The block as it is spoken: "Build slots block".
        func spoken(language: String = "en") -> String {
            ResourceText.named("tracks.block", ResourceText.pool(pool.id, language: language), language: language)
        }
    }
    /// The short branch beneath a host: its devices, each one glyph, in the order its device list gives them.
    struct Branch: Equatable {
        let devices: PhysicalDeviceContent
        var ids: [String] { devices.devices.map(\.id) }
        var glyphs: [PhysicalDeviceRows.Glyph] { devices.devices.map(PhysicalDeviceRows.glyph) }
        /// The branch as it is spoken: "Devices on a branch under Mac Studio".
        func spoken(host: String, language: String = "en") -> String {
            ResourceText.named("tracks.branch", host, language: language)
        }
    }
    /// The machine's own id: `studio` for this Mac.
    let id: String
    /// The machine's name, a catalog key.
    let nameKey: String
    let symbol: String
    /// Nothing current or kept could be read for this machine's pools: the track is drawn broken.
    let broken: Bool
    /// The machine's pools of places, in the track's order.
    let blocks: [Block]
    /// The allowances on the track, in the same order: each one line, and none of them a block.
    let allowances: [ResourceRowsContent.Pool]
    /// The devices beneath the host. Nil where the card carries no device section.
    let branch: Branch?
    /// The pool read the track was made from, its state and age, so the blocks are drawn with the read's own marks.
    let source: ResourceRowsContent
    /// The Worker this track is, as its last report left it (S-50). Nil on the Studio's track.
    var worker: WorkerCardRow? = nil
    /// The Studio's day of holders, drawn as a strip under each of its tiles (S-52). Nil on a Worker's track and where the
    /// card carries no history.
    var history: HoldHistory.Export? = nil
    /// The board draws the numbered pool as its row of places above the track (S-117): the track then draws the other blocks.
    var numberedAbove = false
    /// The board draws every other pool of places as its meter under "Other resources" (S-119): the track then draws no block,
    /// only its head, its allowances and its devices.
    var metersElsewhere = false

    static let studioID = "studio"
    /// A Worker's track is `worker.` and its host, so it is the same track from read to read.
    static let workerPrefix = "worker."
    static let workerSymbol = "laptopcomputer"
    /// How many places a Worker says one of its pools has: "1 place it reports".
    static let capacityKey = "tracks.worker.places"
    /// A Worker's states whose report is no longer current, after its link dropped: the track keeps the last report, says
    /// what it last read and how old it is, and its rail is dashed.
    static let notCurrent: Set<String> = ["stale", "unavailable"]
    static let brokenKey = "tracks.broken"
    /// The symbol a broken track carries beside its words: the app's unknown symbol.
    static let brokenSymbol = ResourceRows.unknownSymbol

    /// The pools this app has a name for, in the order it learnt of them. A pool is placed on the track by this list and
    /// never by where a report lists it, so a report that lists its pools in another order draws the same track.
    static let discovered = ["numbered", "gate", "ui", "interactive", "render", "gate-render", "ui-gate-macos", "ui-gate-ios"]
    /// The track's order: the numbered pool first, the one the headline counts (S-28), then the pools this app knows in the
    /// order it learnt of them, then any other by its id. Two pools a report gives one id keep the order it gave them.
    static func order(_ pools: [ResourceRowsContent.Pool]) -> [ResourceRowsContent.Pool] {
        let headline = pools.firstIndex { $0.poolClass == "numbered" }
        func rank(_ offset: Int, _ pool: ResourceRowsContent.Pool) -> (Int, Int, String) {
            (offset == headline ? 0 : 1, discovered.firstIndex(of: pool.id) ?? discovered.count, pool.id)
        }
        return pools.enumerated().sorted { one, other in
            let a = rank(one.offset, one.element), b = rank(other.offset, other.element)
            return a != b ? a < b : one.offset < other.offset
        }.map(\.element)
    }
    static func isAllowance(_ pool: ResourceRowsContent.Pool) -> Bool {
        pool.claimKind == ResourceClaimKind.logicalReservation.rawValue
    }
    /// Whether this machine's pools are unread: no source to read, or nothing current or kept in it (S-44's unread state).
    static func broken(_ resources: ResourceRowsContent?) -> Bool {
        guard let resources else { return true }
        return SourceState.pools(resources)?.kind == .unread
    }

    /// The Studio's track: its pools as blocks and allowances, and its devices on the branch beneath it.
    static func studio(_ resources: ResourceRowsContent, devices: PhysicalDeviceContent?) -> MachineTrack {
        let ordered = order(resources.pools)
        return MachineTrack(id: studioID, nameKey: "Mac Studio", symbol: "desktopcomputer", broken: broken(resources),
                            blocks: ordered.filter { !isAllowance($0) }.map(Block.init), allowances: ordered.filter(isAllowance),
                            branch: devices.map(Branch.init), source: resources)
    }
    /// The tracks a card draws, top to bottom: the Studio's, where its pools are shown, then each paired Worker's (S-50).
    static func tracks(_ content: CardContent) -> [MachineTrack] {
        guard let resources = content.resources else { return [] }
        var studio = studio(resources, devices: content.devices)
        studio.history = content.history
        return [studio] + workers(content)
    }
    /// One Worker's track: its report at the head, and a block for each pool it reported. It has no pool read of the
    /// Studio's, no allowance and no branch, and it is never drawn broken: a Worker with no report says so in its state.
    static func worker(_ row: WorkerCardRow) -> MachineTrack {
        MachineTrack(id: workerPrefix + row.host, nameKey: row.host, symbol: workerSymbol, broken: false, blocks: [], allowances: [],
                     branch: nil, source: .notObserved, worker: row)
    }
    /// The Workers that have a track, by host, whatever order they were listed in. Where the pairing rows are known, a Worker
    /// with rows of which none is approved (pending, lapsed or revoked) has no track. A replay's Workers, which name no pairing,
    /// were all paired to report.
    static func workers(_ workers: WorkerContent?, pairing: PairingContent? = nil) -> [MachineTrack] {
        guard let workers else { return [] }
        let rows = pairing?.workers ?? []
        let approved = Set(rows.filter { $0.state == "approved" }.map(\.host)), named = Set(rows.map(\.host))
        return workers.workers.filter { approved.contains($0.host) || !named.contains($0.host) }
            .sorted { $0.host < $1.host }.map(worker)
    }
    /// The Workers a card carries: the link's, where the service runs one, else a readiness replay's.
    static func workers(_ content: CardContent) -> [MachineTrack] {
        if let link = content.link { return workers(link.link.workers, pairing: link.link.pairing) }
        return workers(content.workers, pairing: content.pairing)
    }
    /// A Worker's blocks: each pool it reported and how many places, in one order whatever order the report gave them.
    var capacity: [WorkerCardRow.Place] {
        (worker?.places ?? []).sorted { ($0.pool, $0.count) < ($1.pool, $1.count) }
    }
    /// A Worker's block in words: "3 places it reports". Never a free count: no slot of a Worker's is seen.
    static func capacity(_ place: WorkerCardRow.Place, language: String = "en") -> String {
        ResourceText.count(capacityKey, place.count, language: language)
    }
    /// A Worker's block as it is spoken: "simulator block, 1 place it reports".
    static func spoken(_ place: WorkerCardRow.Place, language: String = "en") -> String {
        ResourceText.named("tracks.block", ResourceText.pool(place.pool, language: language), language: language) + ", "
            + capacity(place, language: language)
    }

    /// What a Worker's track last read, once its report is not current: "Last known: Ready".
    func lastKnown(language: String = "en") -> String? {
        guard let worker, Self.notCurrent.contains(worker.state), let last = worker.lastKnownState else { return nil }
        return String(format: PreviewStrings.text("worker.lastKnown", language: language),
                      PreviewStrings.text("worker.state." + last, language: language))
    }
    /// The read the blocks are drawn from: the same read, its blocks alone and in the track's order.
    var drawn: ResourceRowsContent {
        var content = source
        content.pools = blocks.map(\.pool).filter { !numberedAbove || $0.id != source.headlinePool?.id }
        return content
    }
    /// The machine's name: the Studio's in each language, a Worker's host as it reported itself.
    func name(language: String = "en") -> String { worker?.host ?? PreviewStrings.text(nameKey, language: language) }
    /// The track's own label: "Mac Studio track".
    func label(language: String = "en") -> String {
        ResourceText.named("tracks.track", name(language: language), language: language)
    }
    /// The track as it is spoken: its label, that it is not read where it is broken, then each block in order.
    /// A Worker's track says its card's words, what it last read and how old that is once it is not current, then each block
    /// it reported.
    func spoken(language: String = "en") -> String {
        if let worker {
            var words = [label(language: language), WorkerCard(row: worker, language: language).accessibilityText]
            if let last = lastKnown(language: language) { words.append(last) }
            if let age = worker.ageSeconds { words.append(PreviewStrings.age(age, language: language)) }
            return (words + capacity.map { Self.spoken($0, language: language) }).joined(separator: ", ")
        }
        return ([label(language: language)] + (broken ? [PreviewStrings.text(Self.brokenKey, language: language)] : [])
                + blocks.map { $0.spoken(language: language) }).joined(separator: ", ")
    }
    /// An allowance's one line: its name, its class, how much of it is used and the places that use it.
    static func note(_ pool: ResourceRowsContent.Pool, language: String = "en") -> String {
        ([ResourceText.pool(pool.id, language: language), ResourceText.poolClass(pool.poolClass, language: language),
          ResourceRows.summary(pool, language: language), ResourceRows.memberLine(pool)] as [String?]).compactMap { $0 }.joined(separator: " · ")
    }
}

/// One machine's track: the line with the machine's name at its head, the blocks, the allowances as notes, and the branch
/// of devices beneath. A render has no scroll view: the blocks take the height they need and the branch the rest, as many
/// device rows as fit it, and where not even one fits, its title and how many devices there are.
struct MachineTrackView: View {
    let track: MachineTrack
    var language = "en"
    var scrolling = false
    /// The tickets waiting for these pools, from the same read (S-32).
    var waits: [QueuesContent.Wait]? = nil
    var simulatorWaitCount: Int? = nil
    /// The heights a render tries for its device rows, most rows first (`CardLayout.deviceRooms`).
    var deviceRooms: [CGFloat] = []
    /// True while a capture measures the height its pools need (B-09).
    @Environment(\.captureFitting) private var fitting
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    /// The rail's thickness: thin, a line and not a fill.
    static let rail: CGFloat = 2
    static let branchIndent: CGFloat = 20
    /// Drawn by its head alone: the readiness panel's Studio track, which reads none of the Studio's pools (S-50).
    var headOnly = false

    var body: some View {
        if let worker = track.worker {
            workerTrack(worker)
        } else if headOnly {
            head
        } else {
            machineTrack
        }
    }
    /// A Worker's track (S-50): the head with its host, its state's symbol and word, and the rail; under it what its card
    /// says of the link, power, age and reasons; then one line per pool it reported, its name and how many places it says it
    /// has. No tile is drawn: a Worker's place is capacity it reports, not a slot seen free.
    private func workerTrack(_ row: WorkerCardRow) -> some View {
        let card = WorkerCard(row: row, language: language)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Label { Text(verbatim: row.host).typeStyle(.identifier) } icon: { Image(systemName: track.symbol).accessibilityHidden(true) }
                    .foregroundStyle(Palette.secondaryText.color).lineLimit(1).fixedSize()
                Label(text("worker.state." + row.state), systemImage: WorkerCard.symbol(row.state)).typeStyle(.body)
                    .foregroundStyle(WorkerCard.role(row.state).color).lineLimit(1).fixedSize()
                RailLine().stroke(WorkerCard.role(row.state).color,
                                  style: StrokeStyle(lineWidth: Self.rail, dash: MachineTrack.notCurrent.contains(row.state) ? [6, 4] : []))
                    .frame(height: Self.rail).accessibilityHidden(true)
            }
            HStack(spacing: 10) {
                if let key = card.linkKey, let link = row.link { Text(text(key)).foregroundStyle(WorkerCard.linkRole(link).color) }
                Text(text(row.acceptsNewWork ? "worker.accepts" : "worker.refuses"))
                Text(text("worker.power." + row.power))
                if let age = row.ageSeconds { Text(PreviewStrings.age(age, language: language)) }
            }.typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
            if let last = track.lastKnown(language: language) {
                Text(last).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            }
            ForEach(card.reasons, id: \.self) { key in
                Label(text(key), systemImage: "exclamationmark.circle").typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
            }
            if let key = card.requirementsKey {
                Label(text(key), systemImage: "info.circle").typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(track.capacity, id: \.pool) { place in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: ResourceText.pool(place.pool, language: language)).typeStyle(.body)
                    Text(MachineTrack.capacity(place, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
                .padding(.leading, Self.branchIndent)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(MachineTrack.spoken(place, language: language))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(track.spoken(language: language))
    }
    private var machineTrack: some View {
        VStack(alignment: .leading, spacing: 12) {
            // A render draws every place, so the blocks take the height they need first; a window scrolls them.
            if scrolling { blocks } else { blocks.fixedSize(horizontal: false, vertical: true).layoutPriority(1) }
            if let branch = track.branch {
                Hairline()
                HStack(alignment: .top, spacing: 0) {
                    BranchLine().stroke(Palette.secondaryText.color, lineWidth: Self.rail)
                        .frame(width: Self.branchIndent, height: 14).accessibilityHidden(true)
                    devices(branch.devices)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(branch.spoken(host: track.name(language: language), language: language))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(track.label(language: language))
    }
    /// The head, the blocks with their tiles, then each allowance in one line.
    private var blocks: some View {
        VStack(alignment: .leading, spacing: 6) {
            head
            if !track.metersElsewhere {
                ResourceRows(content: track.drawn, language: language, scrolling: scrolling, waits: waits, history: track.history,
                             headlineAbove: track.numberedAbove)
            }
            ForEach(track.allowances) { pool in
                Text(verbatim: MachineTrack.note(pool, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                    .lineLimit(1).help(MachineTrack.note(pool, language: language))
                    .accessibilityLabel(ResourceRows.accessibilityText(pool, language: language))
            }
        }
    }
    /// The head of the track: the machine's name, then the line itself. A broken track's line is dashed in the attention
    /// role, with the unknown symbol and words, so that it is never read as an empty one.
    private var head: some View {
        HStack(alignment: .center, spacing: 8) {
            Label(track.name(language: language), systemImage: track.symbol).typeStyle(.body)
                .foregroundStyle(Palette.secondaryText.color).lineLimit(1).fixedSize()
            if track.broken {
                Label(text(MachineTrack.brokenKey), systemImage: MachineTrack.brokenSymbol).typeStyle(.body)
                    .foregroundStyle(Palette.attention.color).lineLimit(1).fixedSize()
            }
            RailLine().stroke(track.broken ? Palette.attention.color : Palette.secondaryText.color,
                              style: StrokeStyle(lineWidth: Self.rail, dash: track.broken ? [6, 4] : []))
                .frame(height: Self.rail)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(track.spoken(language: language))
    }
    @ViewBuilder private func devices(_ devices: PhysicalDeviceContent) -> some View {
        if scrolling {
            PhysicalDeviceRows(content: devices, language: language, simulatorWaitCount: simulatorWaitCount, scrolling: true)
        } else if fitting {
            // A capture grows to fit its pools, not its devices (B-09, D-46): it is measured with the branch at its smallest,
            // and drawn at that height the devices take what room the pools leave, as in any render.
            count(devices)
        } else {
            ViewThatFits(in: .vertical) {
                ForEach(deviceRooms, id: \.self) { room in
                    PhysicalDeviceRows(content: devices, language: language, simulatorWaitCount: simulatorWaitCount, renderHeight: room)
                }
                count(devices)
            }
        }
    }
    /// The branch at its smallest: its title and how many devices it holds, in the words its own first line uses. Since
    /// S-116 a devices source that is not current says so here too, as the full rows' title line does: the header no
    /// longer lists every source, so this is the one place the board names it.
    private func count(_ devices: PhysicalDeviceContent) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(text("devices.title"), systemImage: "ipad.and.iphone").typeStyle(.title)
            Spacer()
            if let state = SourceState.devices(devices, language: language) {
                SourceStateLabel(state: state, sectionKey: "devices.title", language: language)
            }
            if !devices.devices.isEmpty {
                Text(ResourceText.count("devices.count", devices.devices.count, language: language)).typeStyle(.body)
                    .foregroundStyle(Palette.secondaryText.color)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The rail: one horizontal line through the middle of the space it is given.
struct RailLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}
/// The short branch: down from the line above, then across to the first device.
struct BranchLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX + 1, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX + 1, y: rect.maxY - 1))
            path.addLine(to: CGPoint(x: rect.maxX - 4, y: rect.maxY - 1))
        }
    }
}

// MARK: - Other resources (S-119)
// The board's other resources (S-119, STUDIO-BOARD.md § Work): every pool of places but the numbered one, one row each in the
// track's stable order (`MachineTrack.order`, so a report that lists its pools in another order draws the same rows), its name at
// the margin, a small meter of one segment per place, held in the held colour and free in the free fill, in one column for every
// row, and its count right-aligned, "1 / 2". The headline is the numbered pool's alone, and nothing here is added to it. An
// allowance owns no place: it is no row and no segment, and stays a note on the track and in the detail of the pool its places
// are in. A pool that was not read now, or whose capacity is unknown, draws no free segment and says so in words where its count
// would be. A row opens its places: its tiles with their holders, what waits for it, its sentence and its allowances.

struct ResourceMeters: Equatable {
    /// One place in a meter, in the owner's slot order.
    struct Segment: Equatable, Identifiable {
        /// The place's id: S-25's.
        let id: String
        /// `pool:slot`, the place's selection key (S-66).
        let key: String
        let state: ResourceRowsContent.Place.State
        let wasted: Bool
    }
    /// One pool's row.
    struct Row: Equatable, Identifiable {
        let pool: ResourceRowsContent.Pool
        var id: String { pool.id }
        /// The pool's name on the board: "Landing checks", or the owner's own word for a pool this app does not know.
        let name: String
        /// One per place. None where no figure can honestly be given: no free place is drawn for what was not read.
        let segments: [Segment]
        /// "1 / 2", or the words that say why there is no figure.
        let count: String
        /// True where `count` is a figure.
        let counted: Bool
        /// Read now, its capacity known and every place held by a confirmed holder (S-35).
        let full: Bool
        /// The row as it is heard, and what resting on it shows: its name, its count, full, free and who waits.
        let spoken: String
    }
    /// One pool's places, as its row opens them.
    struct Detail: Equatable {
        let title: String
        let count: String
        /// The pool's sentence: how full it is, who waits where its tickets are not drawn, and where its capacity comes from.
        let sentence: String
        /// Its places, with their holders (S-27).
        let tiles: [SlotTile.Content]
        /// What waits for it, behind its last place, or the mark of a pool whose owner records no waiters (S-32).
        let ghosts: [SlotTile.Ghost]
        /// The allowances its places use, each in one line.
        let notes: [String]
    }
    let rows: [Row]
    /// What the block says where it has no row: no pool besides the numbered one, or nothing read.
    let empty: String?

    static let titleKey = "board.resources.title"
    static let countKey = "board.resources.count"
    static let inUseKey = "board.resources.inUse"
    static let freeKey = "board.resources.free"
    static let waitingKey = "board.resources.waiting"
    /// The keys whose entry is a plural: its forms are read with a count.
    static let pluralKeys: Set<String> = [freeKey, waitingKey]
    static let unrecordedKey = "board.resources.waits.unrecorded"
    static let fullKey = "board.resources.full"
    static let unreadKey = "board.resources.unread"
    static let capacityUnknownKey = "board.resources.capacityUnknown"
    static let lastKnownKey = "board.resources.lastKnown"
    static let noneKey = "board.resources.none"
    static let openKey = "board.resources.open"
    /// The pools the board names in its own words, as the study does: the rest read as `ResourceText.pool` names them.
    static let named = ["gate", "ui", "interactive", "ui-gate-macos", "ui-gate-ios"]
    /// Every catalog key the block reads.
    static let keys = [titleKey, countKey, inUseKey, freeKey, waitingKey, unrecordedKey, fullKey, unreadKey, capacityUnknownKey, lastKnownKey,
                       noneKey, openKey] + named.map { "board.resources.name." + $0 }

    /// The rows' pools: every pool of places but the one the headline counts, in the track's order. An allowance owns no place.
    static func pools(_ content: ResourceRowsContent) -> [ResourceRowsContent.Pool] {
        let headline = content.headlinePool?.id
        return MachineTrack.order(content.pools).filter { !MachineTrack.isAllowance($0) && $0.id != headline }
    }
    static func name(_ pool: String, language: String = "en") -> String {
        named.contains(pool) ? PreviewStrings.text("board.resources.name." + pool, language: language) : ResourceText.pool(pool, language: language)
    }
    /// A pool's occupied places out of its own capacity, where it can honestly be given: read now, or kept as last known, with
    /// its owner's count and its capacity known. A holder nothing confirms still occupies its place.
    static func figure(_ pool: ResourceRowsContent.Pool, in content: ResourceRowsContent) -> (occupied: Int, capacity: Int)? {
        guard !MachineTrack.isAllowance(pool), pool.state == "available" || content.lastKnown, pool.held != nil,
              let capacity = pool.capacity else { return nil }
        return (ResourceRowsContent.places(pool).filter { $0.state == .held || $0.state == .unconfirmed }.count, capacity)
    }

    init(_ content: ResourceRowsContent, language: String = "en") {
        let text = { PreviewStrings.text($0, language: language) }
        rows = Self.pools(content).map { pool in
            let figure = Self.figure(pool, in: content)
            let segments = figure == nil ? [] : ResourceRowsContent.places(pool).map {
                Segment(id: $0.id, key: SlotSelection.key(pool: pool.id, place: $0.id), state: $0.state, wasted: $0.wasted)
            }
            let words = pool.state != "available" && !content.lastKnown ? text(Self.unreadKey) : text(Self.capacityUnknownKey)
            let count = figure.map { String(format: text(Self.countKey), locale: Locale(identifier: language), $0.occupied, $0.capacity) } ?? words
            let full = ResourceRowsContent.closed(pool)
            var spoken = [Self.name(pool.id, language: language)]
            spoken.append(figure.map { String(format: text(Self.inUseKey), locale: Locale(identifier: language), $0.occupied, $0.capacity) } ?? words)
            if content.lastKnown, figure != nil { spoken.append(text(Self.lastKnownKey)) }
            if full { spoken.append(text(Self.fullKey)) }
            if pool.state == "available", let free = pool.free, free > 0 { spoken.append(ResourceText.count(Self.freeKey, free, language: language)) }
            if pool.state == "available" {
                if !pool.waitsRecorded { spoken.append(text(Self.unrecordedKey)) }
                else if let waiting = pool.waiting, waiting > 0 { spoken.append(ResourceText.count(Self.waitingKey, waiting, language: language)) }
            }
            return Row(pool: pool, name: Self.name(pool.id, language: language), segments: segments, count: count, counted: figure != nil,
                       full: full, spoken: spoken.joined(separator: ", "))
        }
        empty = rows.isEmpty ? text(content.state == "observed" || content.lastKnown ? Self.noneKey : Self.unreadKey) : nil
    }

    /// What a row opens (S-119): the pool's places with their holders, what waits for it in the owner's order, its sentence and
    /// the allowances its places use.
    static func detail(_ pool: ResourceRowsContent.Pool, in content: ResourceRowsContent, waits: [QueuesContent.Wait]?,
                       language: String = "en") -> Detail {
        let row = ResourceMeters(ResourceRowsContent(state: content.state, reason: content.reason, lastKnown: content.lastKnown,
                                                     ageSeconds: content.ageSeconds, pools: [pool]), language: language).rows.first
        let places = Set(ResourceRowsContent.places(pool).map(\.id))
        let notes = MachineTrack.order(content.pools).filter { MachineTrack.isAllowance($0) && !places.isDisjoint(with: $0.members) }
            .map { MachineTrack.note($0, language: language) }
        let sentence = ResourceRows.summary(pool, waits: !ResourceRows.standsBehind(pool, waits: waits), language: language) + " · "
            + ResourceText.origin(pool.capacityOrigin, language: language)
        return Detail(title: name(pool.id, language: language), count: row?.count ?? "", sentence: sentence,
                      tiles: SlotTile.contents(pool, waits: waits, language: language),
                      ghosts: ResourceRows.ghosts(pool, waits: waits, language: language), notes: notes)
    }

    // The study's meter at 1024 × 768 (DESIGN-REFERENCE: other resources).
    /// Every meter is this wide, so every row's first segment stands in one column and every count at one edge.
    static let width: CGFloat = 124
    static let segmentWidth: CGFloat = 17
    static let segmentHeight: CGFloat = 9
    static let segmentGap: CGFloat = 4
    static let segmentCorner: CGFloat = 2
    /// The gap between segments, and each segment's width, for a meter of this many places: the study's where they fit, and
    /// narrower with a narrower gap where they do not, so a pool of many places keeps to the column.
    static func segments(_ count: Int, width: CGFloat = width) -> (width: CGFloat, gap: CGFloat) {
        guard count > 0 else { return (segmentWidth, segmentGap) }
        let whole = CGFloat(count) * segmentWidth + CGFloat(count - 1) * segmentGap
        if whole <= width { return (segmentWidth, segmentGap) }
        let gap: CGFloat = 2
        return (max(1, (width - gap * CGFloat(count - 1)) / CGFloat(count)), gap)
    }
    /// The colours a segment is drawn in: held yellow, unconfirmed in its own role, free in the free fill (its outline the waste
    /// role where recorded work waits for it), and unread hollow in the unconfirmed tint, so it is never taken for free.
    static func look(_ segment: Segment) -> (fill: Palette?, edge: Palette?, tint: Double) {
        switch segment.state {
        case .held: (.held, nil, 1)
        case .unconfirmed: (.unconfirmed, nil, 1)
        case .free: (.freeEdge, segment.wasted ? .waste : nil, 1)
        case .unread: (.unconfirmed, .unconfirmed, 0.3)
        }
    }
}

/// The block on the board (S-119): "Other resources", a 17-point heading with the pools' source state where it is not current,
/// then one 26-point row per pool, the name in body text at the margin, the meter in one column and the count right-aligned in
/// secondary text. Each row is a button that opens its places.
struct ResourceMetersView: View {
    let content: ResourceRowsContent
    var waits: [QueuesContent.Wait]? = nil
    var history: HoldHistory.Export? = nil
    var language = "en"
    @Environment(\.dynamicTypeSize) private var size
    /// The room above and below the heading (the study's lower sections at 1024 × 768: 10 above, 6 below).
    static let headingTop: CGFloat = 10
    static let headingBottom: CGFloat = 6
    static let rowHeight: CGFloat = 26
    /// The room between the meter and the count.
    static let countGap: CGFloat = 8
    /// The count's own column, at the default text size: "6 / 6" in tabular figures with room to spare.
    static let countWidth: CGFloat = 40
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        let meters = ResourceMeters(content, language: language)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(text(ResourceMeters.titleKey)).tracking(-0.35).typeStyle(.title).lineLimit(1)
                Spacer(minLength: 8)
                // A pools source that is not current is named once, at this section (S-116).
                if let state = SourceState.pools(content, language: language) {
                    SourceStateLabel(state: state, sectionKey: ResourceMeters.titleKey, language: language)
                }
            }
            .padding(.top, Self.headingTop).padding(.bottom, Self.headingBottom)
            if let empty = meters.empty {
                Text(verbatim: empty).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                    .frame(minHeight: TypeScale.scaled(Self.rowHeight, size), alignment: .leading)
            }
            ForEach(meters.rows) { row in
                ResourceMeterRow(row: row, content: content, waits: waits, history: history, language: language)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text(ResourceMeters.titleKey))
    }
}

/// One pool's row: its name, its meter and its count. Clicking it opens its places beside it.
struct ResourceMeterRow: View {
    let row: ResourceMeters.Row
    let content: ResourceRowsContent
    var waits: [QueuesContent.Wait]? = nil
    var history: HoldHistory.Export? = nil
    var language = "en"
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.slotSelection) private var selection
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(alignment: .center, spacing: ResourceMetersView.countGap) {
                Text(verbatim: row.name).typeStyle(.body).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if row.counted {
                    meter.frame(width: ResourceMeters.width, alignment: .leading)
                        // A read kept as last known is muted at once and fades with its age, as the places are (S-60, S-116).
                        .grayscale(1 - ResourceRows.saturation(content)).opacity(ResourceRows.emphasis(content))
                    Text(verbatim: row.count).typeStyle(.body).foregroundStyle((content.lastKnown ? Palette.stale : Palette.secondaryText).color)
                        .lineLimit(1).fixedSize()
                        .frame(minWidth: TypeScale.scaled(ResourceMetersView.countWidth, size), alignment: .trailing)
                } else {
                    // No figure: the words stand where the meter and the count would, quietly, and no free segment is drawn. The
                    // heading's state says the source failed, once, in its own role.
                    Text(verbatim: row.count).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
                        .frame(minWidth: ResourceMeters.width + ResourceMetersView.countGap + TypeScale.scaled(ResourceMetersView.countWidth, size),
                               alignment: .trailing)
                }
            }
            .frame(minHeight: TypeScale.scaled(ResourceMetersView.rowHeight, size))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(row.spoken)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityHint(PreviewStrings.text(ResourceMeters.openKey, language: language))
        .accessibilityAddTraits(.isButton)
        .popover(isPresented: $open, arrowEdge: .trailing) {
            ResourceMeterDetailView(pool: row.pool, content: content, waits: waits, history: history, language: language)
        }
    }
    /// One segment per place, in slot order, each where the arrow keys find it (S-70) and ringed when it is selected (S-66).
    private var meter: some View {
        let shape = ResourceMeters.segments(row.segments.count)
        return HStack(spacing: shape.gap) {
            ForEach(row.segments) { segment in
                let look = ResourceMeters.look(segment)
                RoundedRectangle(cornerRadius: ResourceMeters.segmentCorner)
                    .fill((look.fill?.color ?? .clear).opacity(look.tint))
                    .overlay {
                        if let edge = look.edge {
                            RoundedRectangle(cornerRadius: ResourceMeters.segmentCorner).strokeBorder(edge.color, lineWidth: 1)
                        }
                    }
                    .frame(width: shape.width, height: ResourceMeters.segmentHeight)
                    .overlay {
                        if selection?.key == segment.key {
                            RoundedRectangle(cornerRadius: ResourceMeters.segmentCorner + SlotTile.ringGap)
                                .strokeBorder(Palette.text.color, lineWidth: SlotTile.ringWidth).padding(-SlotTile.ringGap)
                        }
                    }
                    .anchorPreference(key: SlotCells.self, value: .bounds) {
                        [SlotCells.Item(key: segment.key, pool: row.pool.id, anchor: $0)]
                    }
            }
        }
        .accessibilityHidden(true)
    }
}

/// What a row opens (S-119): the pool's name and count, its sentence, its places as tiles with their holders and what waits
/// behind them, each place's last day under its tile, and the allowances its places use.
struct ResourceMeterDetailView: View {
    let pool: ResourceRowsContent.Pool
    let content: ResourceRowsContent
    var waits: [QueuesContent.Wait]? = nil
    var history: HoldHistory.Export? = nil
    var language = "en"
    static let width: CGFloat = 380

    var body: some View {
        let detail = ResourceMeters.detail(pool, in: content, waits: waits, language: language)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: detail.title).typeStyle(.title).lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: detail.count).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1).fixedSize()
            }
            Text(verbatim: detail.sentence).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
            if !detail.tiles.isEmpty || !detail.ghosts.isEmpty {
                SlotTileRows(tiles: detail.tiles, ghosts: detail.ghosts, closed: ResourceRowsContent.closed(pool),
                             helps: SlotTile.helps(pool, reason: ResourceRows.unreadReason(content, pool, language: language), language: language),
                             strips: HistoryStrip.strips(pool, history: history) ?? [:], language: language)
                    .grayscale(1 - ResourceRows.saturation(content)).opacity(ResourceRows.emphasis(content))
            }
            ForEach(detail.notes, id: \.self) { note in
                Text(verbatim: note).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: Self.width, alignment: .leading)
        .foregroundStyle(Palette.text.color)
        .background(Palette.surface.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(detail.title)
    }
}
