import SignalboxCore
import SwiftUI

#if !os(macOS)
/// The iPad (S-131) runs no Worker link: where the Mac's machine rows take this Mac's link, the iPad's have none to give, so the
/// value never exists there and every row that would read one is the Mac's alone.
typealias LinkSnapshot = Never
#endif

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
        /// Each device's name as its own Studio named it, by its id (S-130): a viewer's branch takes the names the Studio sent, so a
        /// device is called what the Studio's board calls it. Nil on the Studio, which names its devices itself.
        var names: [String: String]? = nil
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
    var branch: Branch?
    /// The pool read the track was made from, its state and age, so the blocks are drawn with the read's own marks.
    let source: ResourceRowsContent
    /// The Worker this track is, as its last report left it (S-50). Nil on the Studio's track.
    var worker: WorkerCardRow? = nil
    /// What the Worker's own link carried for this Studio when the card was read (S-124): its share of a run, matched by host.
    /// Nil where none was carried, on the Studio's track, and from a source that sends none.
    var assignment: WorkerAssignment? = nil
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
                            branch: devices.map { Branch(devices: $0) }, source: resources)
    }
    #if os(macOS)
    /// The tracks a card draws, top to bottom: the Studio's, where its pools are shown, then each paired Worker's (S-50).
    static func tracks(_ content: CardContent) -> [MachineTrack] {
        guard let resources = content.resources else { return [] }
        var studio = studio(resources, devices: content.devices)
        studio.history = content.history
        return [studio] + workers(content)
    }
    #endif
    /// One Worker's track: its report at the head, and a block for each pool it reported. It has no pool read of the
    /// Studio's, no allowance and no branch, and it is never drawn broken: a Worker with no report says so in its state.
    static func worker(_ row: WorkerCardRow) -> MachineTrack {
        MachineTrack(id: workerPrefix + row.host, nameKey: row.host, symbol: workerSymbol, broken: false, blocks: [], allowances: [],
                     branch: nil, source: .notObserved, worker: row)
    }
    #if os(macOS)
    /// The Workers that have a track, by host, whatever order they were listed in. Where the pairing rows are known, a Worker
    /// with rows of which none is approved (pending, lapsed or revoked) has no track. A replay's Workers, which name no pairing,
    /// were all paired to report. Each track takes the assignment its own host's link carried, if any (S-124).
    static func workers(_ workers: WorkerContent?, pairing: PairingContent? = nil, assignments: [WorkerAssignment]? = nil) -> [MachineTrack] {
        guard let workers else { return [] }
        let rows = pairing?.workers ?? []
        let approved = Set(rows.filter { $0.state == "approved" }.map(\.host)), named = Set(rows.map(\.host))
        return workers.workers.filter { approved.contains($0.host) || !named.contains($0.host) }
            .sorted { $0.host < $1.host }.map { row in
                var track = worker(row)
                track.assignment = assignments?.first { $0.host == row.host }
                return track
            }
    }
    /// The Workers a card carries: the link's, where the service runs one, else a readiness replay's.
    static func workers(_ content: CardContent) -> [MachineTrack] {
        if let link = content.link { return workers(link.link.workers, pairing: link.link.pairing, assignments: link.link.assignments) }
        return workers(content.workers, pairing: content.pairing)
    }
    #endif
    /// The Worker's verified current assignment (S-124): carried by its own link, which reads linked now, on a card whose report is
    /// still current, in a phase this app knows that is current work. Capacity, readiness or a heartbeat alone never gives one,
    /// and neither does a stale or lost link, an old file or a completed attempt.
    var current: WorkerAssignment? {
        guard let assignment, let worker, worker.link == "linked", !Self.notCurrent.contains(worker.state),
              assignment.known?.isCurrent == true else { return nil }
        return assignment
    }
    /// A completed attempt the Worker's current link still carries: said, never drawn as work.
    var completed: WorkerAssignment? {
        guard let assignment, let worker, worker.link == "linked", !Self.notCurrent.contains(worker.state),
              assignment.known == .completed else { return nil }
        return assignment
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
            words.append(assignmentLine(language: language) ?? PreviewStrings.text(MachineRows.noneKey, language: language))
            return (words + capacity.map { Self.spoken($0, language: language) }).joined(separator: ", ")
        }
        return ([label(language: language)] + (broken ? [PreviewStrings.text(Self.brokenKey, language: language)] : [])
                + blocks.map { $0.spoken(language: language) }).joined(separator: ", ")
    }
    /// The Worker's assignment in one line (S-124): the project and its phase, the kind of work, and the assignment's age where it
    /// is current. Nil with no current or completed assignment.
    func assignmentLine(language: String = "en") -> String? {
        guard let assignment = current ?? completed, let phase = assignment.known else { return nil }
        let age = current == nil ? nil : assignment.ageSeconds.map {
            ResourceText.named(MachineRows.ageKey, ResourceText.running($0, language: language), language: language)
        }
        return ([MachineRows.work(assignment, phase, language: language), MachineRows.kind(assignment.kind, language: language), age] as [String?])
            .compactMap { $0 }.joined(separator: " · ")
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
                // Solid only for a verified current assignment (S-124): a Worker's readiness, capacity or heartbeat alone is a broken line.
                // Its dashes are drawn as bars inside the line's own frame: a stroked dash can end a pixel past its path.
                RailBars(dash: track.current == nil ? (6, 4) : nil)
                    .fill(track.current == nil ? WorkerCard.role(row.state).color : Palette.held.color)
                    .frame(height: Self.rail).accessibilityHidden(true)
            }
            if let line = track.assignmentLine(language: language) {
                Text(verbatim: line).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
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
/// A rail filled rather than stroked (S-124): one bar across the frame, or bars of `dash.on` points with `dash.off` between,
/// the last one cut at the frame's end, so nothing is drawn past it.
struct RailBars: Shape {
    var dash: (on: CGFloat, off: CGFloat)?
    func path(in rect: CGRect) -> Path {
        guard let dash, dash.on > 0 else { return Path(rect) }
        return Path { path in
            var x = rect.minX
            while x < rect.maxX {
                path.addRect(CGRect(x: x, y: rect.minY, width: min(dash.on, rect.maxX - x), height: rect.height))
                x += dash.on + dash.off
            }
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
            SectionHeading(title: text(ResourceMeters.titleKey)) {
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
    /// The iPad's board, which scrolls (S-131): where the row's one line does not fit, the pool's name goes whole above its meter and
    /// count. A Mac window never sets it.
    @Environment(\.boardGrows) private var grows
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Group {
                if grows {
                    ViewThatFits(in: .horizontal) {
                        line
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: row.name).typeStyle(.body).fixedSize(horizontal: false, vertical: true)
                            HStack(alignment: .center, spacing: ResourceMetersView.countGap) { figures }
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    line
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
    /// The row on one line, as every Mac window draws it: the name, cut at its end where the column is short, then the figures.
    private var line: some View {
        HStack(alignment: .center, spacing: ResourceMetersView.countGap) {
            Text(verbatim: row.name).typeStyle(.body).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            figures
        }
    }
    /// The meter and the count, or the words that stand for them.
    @ViewBuilder private var figures: some View {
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

// MARK: - Machines & devices (S-123)
// The board's machines (S-123, STUDIO-BOARD.md § Machines): a ruled "Machines & devices" section beside "Other resources", one row per
// machine, the Studio first, and each physical device once beneath it on a branch. A row is the machine's icon, its name, a rail and
// its state, with the claim's own age and a chevron that opens what the row stands for. The Studio's rail has one segment per numbered
// place, mirroring the numbered holds and nothing else; a device's rail is one segment for its one claim. Nothing a device shows is
// added to the numbered capacity, the waiting builds or the activity history: a device is never a slot.
//
// A device row says only what its own source says. Its claim names its holder's own label and that holder's age, never a Studio slot's
// work; a holder with no label leaves the work unnamed. Connection, inventory freshness, the lease and proof of test execution stay
// separate facts: a locked, detached or unknown device keeps its claim beside the thing in its way, an old device list never erases a
// current claim, and a claim never says that a test ran. An available device, a claim feed with no record and a holder nothing
// confirms each have their own segment and words. Two devices with one name keep that name and a short distinction drawn from their
// own UDIDs, so the same device is called the same whatever order the list gives. Since S-124 each linked Worker is a row at the
// Studio's level beneath the devices: its rail is solid only for the assignment its own link carries now, and broken otherwise.

struct MachineRows: Equatable {
    /// One segment of a rail.
    enum Mark: String, Equatable, CaseIterable {
        /// A confirmed hold: a numbered place held, or a device a live run holds.
        case active
        /// A holder on record that nothing confirms.
        case unconfirmed
        /// Read now and free.
        case empty
        /// Not read, or not known: never drawn as free.
        case unknown
    }
    struct Row: Equatable, Identifiable {
        /// A pairing request and a link that could not open are rows too (S-125): the setup the owner is asked for, on the board.
        enum Kind: Equatable { case studio, device, worker, request, link }
        /// `studio`, `device.` and the device's UDID, a Worker's track id, `request.` and the requesting Worker's name, or `link`:
        /// the same row from read to read, and never a name, so two machines with one name are never one row.
        let id: String
        let kind: Kind
        let symbol: String
        /// The lock of a locked device, drawn after its symbol.
        let badge: String?
        let symbolRole: Palette
        let symbolOpacity: Double
        let name: String
        let rail: [Mark]
        /// What stands in a device's way, said first, in the attention role: "Locked", "Missing".
        let blocker: String?
        let blockerRole: Palette
        /// The row's words at the trailing edge: "5 of 6 builds", the holder's own label, "Available".
        let state: String?
        let stateRole: Palette
        /// The symbol of the simulator-wait advice (S-34), where the state is that advice.
        let stateSymbol: String?
        /// The claim's own age, as its owner gives it.
        let elapsed: String?
        let spoken: String
    }
    let studio: Row
    let devices: [Row]
    /// What the device source says above nothing current: a list that is old, missing or from the future, and claims with no record.
    let notes: [PhysicalDeviceRows.Line]

    static let titleKey = "board.device.title"
    static let buildsKey = "board.device.builds"
    static let unreadKey = "board.device.unread"
    static let openKey = "board.device.open"
    static let availableKey = "board.device.available"
    static let unnamedKey = "board.device.unnamed"
    static let unconfirmedKey = "board.device.unconfirmed"
    static let claimUnknownKey = "board.device.claimUnknown"
    static let noClaimsKey = "board.device.noClaims"
    static let duplicateKey = "board.device.duplicate"
    static let spokenKey = "board.device.spoken"
    static let moreKey = "board.device.more"
    /// Every catalog key the section reads, and those of them whose entry is a plural.
    static let keys = [titleKey, buildsKey, unreadKey, openKey, availableKey, unnamedKey, unconfirmedKey, claimUnknownKey, noClaimsKey,
                       duplicateKey, spokenKey, moreKey]
    static let pluralKeys: Set<String> = [buildsKey, moreKey]
    static let studioSymbol = "desktopcomputer"
    /// A Worker's row (S-124): each phase's word, each kind of work's, the project with its phase, the age's spoken words, and
    /// what a row with no current assignment says.
    static let phasePrefix = "board.assignment.phase."
    static let kindPrefix = "board.assignment.kind."
    static let workKey = "board.assignment.work"
    static let ageKey = "board.assignment.age"
    static let noneKey = "board.assignment.none"
    static let assignmentKeys = WorkerAssignment.Phase.allCases.map { phasePrefix + $0.rawValue } + WorkKind.allCases.map { kindPrefix + $0.rawValue }
        + [workKey, ageKey, noneKey]

    init(resources: ResourceRowsContent, devices: PhysicalDeviceContent?, host: String, simulatorWaitCount: Int? = nil,
         names given: [String: String]? = nil, language: String = "en") {
        studio = Self.studio(resources, name: host, language: language)
        let names = given ?? Self.names(devices?.devices ?? [], language: language)
        self.devices = (devices?.devices ?? []).map { device in
            Self.device(device, name: names[device.id] ?? device.id, in: devices ?? .notObserved, host: host,
                        waste: PhysicalDeviceRows.wasteMark(device, simulatorWaitCount: simulatorWaitCount, language: language), language: language)
        }
        // A kept read is named once at the heading; the other warnings are the list's and the lease's own.
        notes = devices.map { content in
            Array(PhysicalDeviceRows.statusLines(content, language: language).filter(\.warning).dropFirst(content.lastKnown ? 1 : 0))
        } ?? []
    }
    /// The rows for a machine's track: the Studio's pools and the devices on its branch.
    init(_ track: MachineTrack, simulatorWaitCount: Int? = nil, language: String = "en") {
        self.init(resources: track.source, devices: track.branch?.devices, host: track.name(language: language),
                  simulatorWaitCount: simulatorWaitCount, names: track.branch?.names, language: language)
    }

    /// The Studio's row: one segment per numbered place in slot order, and how many of them are held over the numbered capacity.
    /// A pool that gives no figure draws every segment unknown, and one where there is no numbered pool at all.
    static func studio(_ resources: ResourceRowsContent, name: String, language: String = "en") -> Row {
        let text = { PreviewStrings.text($0, language: language) }
        let headline = resources.headline
        let places = resources.headlinePool.map(ResourceRowsContent.places) ?? []
        let figure = headline.occupied.flatMap { occupied in headline.capacity.map { (occupied, $0) } }
        let rail: [Mark] = figure == nil ? (places.isEmpty ? [.unknown] : places.map { _ in .unknown }) : places.map { place in
            switch place.state {
            case .held: .active
            case .unconfirmed: .unconfirmed
            case .free: .empty
            case .unread: .unknown
            }
        }
        let state = figure.map { String(format: text(buildsKey), locale: Locale(identifier: language), $0.0, $0.1) } ?? text(unreadKey)
        let spoken = ([name, state, resources.lastKnown && figure != nil ? text(ResourceMeters.lastKnownKey) : nil] as [String?]).compactMap { $0 }
        return Row(id: MachineTrack.studioID, kind: .studio, symbol: studioSymbol, badge: nil, symbolRole: .secondaryText, symbolOpacity: 1, name: name,
                   rail: rail, blocker: nil, blockerRole: .attention, state: state, stateRole: resources.lastKnown ? .stale : .secondaryText,
                   stateSymbol: nil, elapsed: nil, spoken: spoken.joined(separator: ", "))
    }

    /// The name a device is called by: its own name, else its first alias, else the end of its UDID. Where two devices share a name,
    /// each adds the shortest end of its own UDID that tells them apart, so a device keeps its name whatever order the list gives.
    static func names(_ devices: [PhysicalDeviceContent.Device], language: String = "en") -> [String: String] {
        func base(_ device: PhysicalDeviceContent.Device) -> String {
            device.name.flatMap { $0.isEmpty ? nil : $0 } ?? device.aliases.first ?? String(device.id.suffix(8))
        }
        var names: [String: String] = [:]
        for group in Dictionary(grouping: devices, by: { base($0).lowercased() }).values {
            guard group.count > 1 else { group.forEach { names[$0.id] = base($0) }; continue }
            let longest = group.map(\.id.count).max() ?? 0
            var length = min(4, longest)
            while length < longest, Set(group.map { $0.id.suffix(length) }).count < Set(group.map(\.id)).count { length += 1 }
            for device in group {
                names[device.id] = String(format: PreviewStrings.text(duplicateKey, language: language), locale: Locale(identifier: language),
                                          base(device), String(device.id.suffix(length)).uppercased())
            }
        }
        return names
    }

    /// The segment a device's one claim draws: held by a live run, a holder nothing confirms, free and read now, or not known.
    static func mark(_ device: PhysicalDeviceContent.Device) -> Mark {
        if device.lease == LeasePresentation.occupied.rawValue { return .active }
        if device.holder != nil { return .unconfirmed }
        return device.lease == LeasePresentation.available.rawValue ? .empty : .unknown
    }
    /// What stands in a device's way: its state where it is locked, missing or not connected, else Developer Mode off, else not
    /// paired. Nil for an attached device with nothing in its way, and for one whose connection nothing current says: its glyph is
    /// the unknown symbol, and the line under the devices says why, so the row keeps its room for the claim.
    static func blocker(_ device: PhysicalDeviceContent.Device, language: String = "en") -> (words: String, role: Palette)? {
        let text = { PreviewStrings.text($0, language: language) }
        if device.state == "unknown" { return nil }
        if device.state != "attached" { return (PhysicalDeviceRows.stateWord(device.state, language: language), .attention) }
        if device.developerMode == "disabled" { return (text("devices.developerMode.disabled"), .attention) }
        if device.readiness == DeviceReadiness.unpaired.rawValue { return (text("devices.unpaired"), .attention) }
        return nil
    }
    /// The device's row. Its claim is its holder's own label and age, never anything of the Studio's.
    static func device(_ device: PhysicalDeviceContent.Device, name: String, in content: PhysicalDeviceContent, host: String,
                       waste: PhysicalDeviceRows.WasteMark? = nil, language: String = "en") -> Row {
        let text = { PreviewStrings.text($0, language: language) }
        let mark = mark(device)
        let label = device.holder?.label.flatMap { $0.isEmpty ? nil : $0 }
        var state: String?, role = Palette.secondaryText, symbol: String?
        switch mark {
        case .active:
            state = label ?? text(unnamedKey)
            if label == nil { role = .attention }
        case .unconfirmed:
            state = ResourceText.named(unconfirmedKey, label ?? text(unnamedKey), language: language)
            role = .unconfirmed
        case .empty:
            if let waste { state = waste.words; role = waste.role; symbol = waste.symbol }
            else if device.state == "attached" { state = text(availableKey) }
        case .unknown:
            // No record to read at all is its own fact, apart from one device whose claim the record leaves unknown.
            state = text(content.claims == "available" ? claimUnknownKey : noClaimsKey)
            role = content.claims == "available" ? .secondaryText : .attention
        }
        let glyph = PhysicalDeviceRows.glyph(device)
        let blocker = blocker(device, language: language)
        let elapsed = device.holder?.ageSeconds.map { ResourceText.running($0, language: language) }
        let spoken = String(format: text(spokenKey), locale: Locale(identifier: language), name, host,
                            PhysicalDeviceRows.accessibilityText(device, waste: waste, language: language))
        return Row(id: "device." + device.id, kind: .device, symbol: glyph.symbol, badge: glyph.badge,
                   symbolRole: glyph.role == .text ? .secondaryText : glyph.role, symbolOpacity: glyph.opacity, name: name, rail: [mark],
                   blocker: blocker?.words, blockerRole: blocker?.role ?? .attention, state: state, stateRole: role, stateSymbol: symbol,
                   elapsed: elapsed, spoken: spoken)
    }
    /// A phase in words: "Admitted".
    static func phase(_ phase: WorkerAssignment.Phase, language: String = "en") -> String {
        PreviewStrings.text(phasePrefix + phase.rawValue, language: language)
    }
    /// A kind of work in words, "Unit tests", or as reported where this app has no word for it.
    static func kind(_ kind: String, language: String = "en") -> String {
        WorkKind(rawValue: kind) == nil ? kind : PreviewStrings.text(kindPrefix + kind, language: language)
    }
    /// The project and its phase: "moon-cola · Admitted".
    static func work(_ assignment: WorkerAssignment, _ phase: WorkerAssignment.Phase, language: String = "en") -> String {
        String(format: PreviewStrings.text(workKey, language: language), locale: Locale(identifier: language), assignment.project,
               Self.phase(phase, language: language))
    }
    /// What the row's state says, as the prototype's "Moon Cola · Unit tests": the project and the kind of work once the Worker
    /// admitted it, and the project and "Waiting" or "Completed" before and after. The phase itself is always spoken.
    static func shown(_ assignment: WorkerAssignment, _ phase: WorkerAssignment.Phase, language: String = "en") -> String {
        guard phase == .granted || phase == .returningEvidence else { return work(assignment, phase, language: language) }
        return String(format: PreviewStrings.text(workKey, language: language), locale: Locale(identifier: language), assignment.project,
                      kind(assignment.kind, language: language))
    }
    /// A linked Worker's row (S-124). Its rail is one solid segment only for a verified current assignment: the project with the
    /// kind of work (or "Waiting" before admission), the phase its dispatcher observed in the spoken label, and the age of the assignment from when Core assigned it, said as an assignment's age and
    /// never as running time. Without one the rail is broken, whatever the Worker reports: a ready, busy or setup-blocked Worker
    /// keeps its own word (setup trouble in the attention role), a Worker whose report is no longer current says what it last read,
    /// and a completed attempt says so with no age. Capacity, readiness and a heartbeat never fill the line.
    static func worker(_ track: MachineTrack, language: String = "en") -> Row {
        let text = { PreviewStrings.text($0, language: language) }
        let name = track.name(language: language)
        var rail: [Mark] = [.unknown], state: String?, role = Palette.secondaryText, elapsed: String?, words = [name]
        if let current = track.current, let phase = current.known {
            rail = [.active]
            state = shown(current, phase, language: language)
            elapsed = current.ageSeconds.map { ResourceText.running($0, language: language) }
            words += [Self.phase(phase, language: language), current.project, kind(current.kind, language: language)]
                + (current.ageSeconds.map { [ResourceText.named(ageKey, ResourceText.running($0, language: language), language: language)] } ?? [])
        } else {
            if let completed = track.completed {
                state = work(completed, .completed, language: language)
                words += [Self.phase(.completed, language: language), completed.project, kind(completed.kind, language: language)]
            } else if let last = track.lastKnown(language: language) {
                state = last
                role = .stale
                words.append(last)
            } else if let worker = track.worker {
                let word = text("worker.state." + worker.state), own = WorkerCard.role(worker.state)
                state = word
                role = own == .text ? .secondaryText : own
                words.append(word)
            }
            words.append(text(noneKey))
        }
        return Row(id: track.id, kind: .worker, symbol: track.symbol, badge: nil, symbolRole: .secondaryText, symbolOpacity: 1, name: name,
                   rail: rail, blocker: nil, blockerRole: .attention, state: state, stateRole: role, stateSymbol: nil, elapsed: elapsed,
                   spoken: words.joined(separator: ", "))
    }
    /// The line under the shown devices that says how many a render left out.
    static func more(_ count: Int, language: String = "en") -> String { ResourceText.count(moreKey, count, language: language) }

    /// A request row's id is this and the Worker's name; the link's own row is `link`.
    static let requestPrefix = "request."
    static let linkID = "link"
    /// The setup the owner is asked for, as rows under the machines (S-125): the link itself where it could not open a port, then
    /// each pairing request that is not approved or revoked, by name. A pending request waits for the owner's approval on this Mac; a
    /// lapsed or ended one waits for the Worker to ask again. Each is in the attention role, with a broken line: none is a machine
    /// that works here. Revoked is the owner's own decision and asks nothing more.
    static func setup(_ link: LinkSnapshot?, language: String = "en") -> [Row] {
        #if os(macOS)
        guard let link else { return [] }
        let requests = link.pairing.workers.filter { $0.state != "approved" && $0.state != "revoked" }.sorted { $0.host < $1.host }
        return (link.state == "setup" ? [Self.link(link, language: language)] : []) + requests.map { request($0, language: language) }
        #else
        return []
        #endif
    }
    #if os(macOS)
    /// A pairing request's row: the name the Worker shows on its own screen, and the request's state.
    static func request(_ row: PairingContent.Row, language: String = "en") -> Row {
        let text = { PreviewStrings.text($0, language: language) }
        let state = text("pairing.state." + row.state)
        return Row(id: requestPrefix + row.host, kind: .request, symbol: MachineTrack.workerSymbol, badge: nil, symbolRole: .secondaryText,
                   symbolOpacity: 1, name: row.host, rail: [.unknown], blocker: nil, blockerRole: .attention, state: state, stateRole: .attention,
                   stateSymbol: nil, elapsed: nil, spoken: [row.host, text(MachineDetail.tagRequestKey), state].joined(separator: ", "))
    }
    /// The link's own row where no port is open: "Worker link", "Setup needed".
    static func link(_ link: LinkSnapshot, language: String = "en") -> Row {
        let text = { PreviewStrings.text($0, language: language) }
        let name = text(MachineDetail.tagLinkKey), state = text(MachinesEntry.setupKey)
        return Row(id: linkID, kind: .link, symbol: SymbolMotion.antennaSymbol, badge: nil, symbolRole: .attention, symbolOpacity: 1, name: name,
                   rail: [.unknown], blocker: nil, blockerRole: .attention, state: state, stateRole: .attention, stateSymbol: nil, elapsed: nil,
                   spoken: [name, state, LinkPanel.listener(link, language: language)].joined(separator: ", "))
    }
    #endif
}

/// The section on the board (S-123): "Machines & devices", the devices source's state where it is not current, the Studio's row, its
/// devices on their branch, and what the device source says is not current. A render shows the device rows that fit and says how many
/// it left out; a window shows them all and scrolls them where they do not fit.
struct MachinesView: View {
    let track: MachineTrack
    var language = "en"
    var scrolling = false
    var simulatorWaitCount: Int? = nil
    /// Where a sidebar narrows the column (S-66): the Studio's row and how many devices, with no device row.
    var counted = false
    /// Each linked Worker's track, one row each under the Studio's devices, at the Studio's own level (S-124).
    var workers: [MachineTrack] = []
    /// The Worker link this Mac runs, where it runs one (S-125): its pairing requests and a link that could not open are rows under
    /// the Workers, and a Worker's or the Studio's detail names its trust and events in diagnostics.
    var link: LinkSnapshot? = nil
    /// A viewer's section (S-130): every row opens its detail to read, with no Diagnostics, no identifier and no way to this Mac's
    /// link, because none of that was sent and none of it is the viewer's.
    var readOnly = false
    @Environment(\.captureFitting) private var fitting
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.pickView) private var pick
    /// The row whose detail is open, and the row focus returns to when it closes (S-125).
    @State private var selection = MachineSelection()
    @FocusState private var focus: String?
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    /// The study's machine rows at 1024 × 768 (DESIGN-REFERENCE: machines & devices).
    static let rowHeight: CGFloat = 43
    static let gap: CGFloat = 9
    static let symbolWidth: CGFloat = 22
    static let nameWidth: CGFloat = 84
    static let railHeight: CGFloat = 7
    static let railCorner: CGFloat = 3
    static let railGap: CGFloat = 3
    static let railLeast: CGFloat = 36
    /// The study's 166 points is too narrow for a holder's own label beside a blocker: the board gives the state 210.
    static let stateWidth: CGFloat = 210
    static let timeWidth: CGFloat = 36
    /// The room a badge (the lock) takes beside a row's icon.
    static let badgeWidth: CGFloat = 12
    /// A device's branch: a one-point rule 8 points in, and its icon 12 points beyond it.
    static let branchMargin: CGFloat = 8
    static let branchInset: CGFloat = 12
    static let branchRule: CGFloat = 1

    /// The study gives every name the same 84 points, so the rails of one level start in one column. A device's name longer than
    /// that widens the column for every device on the branch, not its own alone: the widest name's width in the name style, at
    /// this type size. The Studio's row is its own level, so no device moves it.
    static func nameColumn(_ rows: [MachineRows.Row], size: DynamicTypeSize) -> CGFloat {
        #if os(macOS)
        let font = NSFont.systemFont(ofSize: TypeScale.scaled(15, size), weight: .semibold)
        #else
        let font = UIFont.systemFont(ofSize: TypeScale.scaled(15, size), weight: .semibold)
        #endif
        let widest = rows.map { NSAttributedString(string: $0.name, attributes: [.font: font]).size().width }.max() ?? 0
        return max(TypeScale.scaled(nameWidth, size), ceil(widest))
    }
    /// The icon's column on the branch, with room for a badge where any device has one, so a badge moves no name.
    static func symbolColumn(_ rows: [MachineRows.Row]) -> CGFloat {
        symbolWidth + (rows.contains { $0.badge != nil } ? badgeWidth : 0)
    }

    var body: some View {
        let rows = MachineRows(track, simulatorWaitCount: simulatorWaitCount, language: language)
        let devices = track.branch?.devices
        let columns = (symbol: Self.symbolColumn(rows.devices), name: Self.nameColumn(rows.devices, size: size))
        let peers = workers.map { ($0, MachineRows.worker($0, language: language)) }
        let setup = MachineRows.setup(link, language: language)
        // The Studio, the Workers and the setup rows are one level: their rails start in one column, apart from the devices'.
        let level = [rows.studio] + peers.map(\.1) + setup
        let ids = level.map(\.id) + rows.devices.map(\.id)
        VStack(alignment: .leading, spacing: 0) {
            SectionHeading(title: text(MachineRows.titleKey)) {
                // A devices source that is not current is named once, at this section (S-116).
                if let devices, let state = SourceState.devices(devices, language: language) {
                    SourceStateLabel(state: state, sectionKey: MachineRows.titleKey, language: language)
                }
                if counted, let devices, !devices.devices.isEmpty {
                    Text(ResourceText.count("devices.count", devices.devices.count, language: language)).typeStyle(.body)
                        .foregroundStyle(Palette.secondaryText.color).lineLimit(1).fixedSize()
                }
            }
            .padding(.top, ResourceMetersView.headingTop).padding(.bottom, ResourceMetersView.headingBottom)
            MachineRowView(row: rows.studio, open: opened(rows.studio.id), language: language, symbolColumn: Self.symbolColumn(level),
                           nameColumn: Self.nameColumn(level, size: size)) {
                Self.studioDetail(track, row: rows.studio, link: link, language: language, simulatorWaitCount: simulatorWaitCount,
                                  dismiss: close(rows.studio.id), open: follow, readOnly: readOnly)
            }
            .focused($focus, equals: rows.studio.id)
            .grayscale(1 - ResourceRows.saturation(track.source)).opacity(ResourceRows.emphasis(track.source))
            if !counted, let devices { branch(rows, devices, columns: columns) }
            ForEach(peers, id: \.1.id) { peer in
                MachineRowView(row: peer.1, open: opened(peer.1.id), language: language, symbolColumn: Self.symbolColumn(level),
                               nameColumn: Self.nameColumn(level, size: size)) {
                    Self.workerDetail(peer.0, row: peer.1, link: link, language: language, dismiss: close(peer.1.id), open: follow, readOnly: readOnly)
                }
                .focused($focus, equals: peer.1.id)
            }
            ForEach(setup) { row in
                MachineRowView(row: row, open: opened(row.id), language: language, symbolColumn: Self.symbolColumn(level),
                               nameColumn: Self.nameColumn(level, size: size)) {
                    #if os(macOS)
                    if let link { Self.setupDetail(row, link: link, language: language, dismiss: close(row.id), open: follow) }
                    #endif
                }
                .focused($focus, equals: row.id)
            }
        }
        // A machine that is gone takes its open detail with it; one that stays keeps it across reads (S-125).
        .onChange(of: ids) { _, now in selection = selection.resolved(now) }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text(MachineRows.titleKey))
    }
    /// The device rows, as many as the room allows: all of them in a window, which scrolls them where they do not fit, and in a
    /// render the most that fit, then the line that says how many were left out. A capture fitted to its pools (B-09) measures
    /// the branch at its smallest.
    @ViewBuilder private func branch(_ rows: MachineRows, _ devices: PhysicalDeviceContent, columns: (symbol: CGFloat, name: CGFloat)) -> some View {
        let all = rows.devices.count
        Group {
            if fitting {
                shown(rows, devices, count: 0, columns: columns)
            } else if scrolling {
                ViewThatFits(in: .vertical) {
                    shown(rows, devices, count: all, columns: columns)
                    ScrollView { shown(rows, devices, count: all, columns: columns) }
                }
            } else {
                ViewThatFits(in: .vertical) {
                    ForEach(Array((0...all).reversed()), id: \.self) { count in shown(rows, devices, count: count, columns: columns) }
                }
            }
        }
        // The devices lose their colour as their own source ages (S-60), apart from the pools'.
        .grayscale(1 - PhysicalDeviceRows.saturation(devices))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MachineTrack.Branch(devices: devices).spoken(host: track.name(language: language), language: language))
    }
    /// A row's detail is open while the selection names its id; closing it keeps the row as the one focus returns to.
    private func opened(_ id: String) -> Binding<Bool> {
        Binding(get: { selection.open == id }, set: { open in
            if open { selection.select(id) } else { selection.cancel(); focus = id }
        })
    }
    /// The detail's Close: the same as Escape or a click away, back to the row it was opened from.
    private func close(_ id: String) -> () -> Void { { selection.cancel(); focus = id } }
    /// The detail's way to the existing Worker link panel on this Mac (S-115's `machines` view), which only shows it.
    private func follow(_ path: MachineDetail.Path) {
        switch path {
        case .workerLink:
            let id = selection.open
            selection.cancel()
            focus = id
            pick?(.machines)
        }
    }

    /// What the Studio's row opens (S-125): its numbered places in the study's panel, and in diagnostics its track as it has always
    /// been drawn, its allowances and every device in full, and this Mac's own link identity.
    static func studioDetail(_ track: MachineTrack, row: MachineRows.Row, link: LinkSnapshot? = nil, language: String, simulatorWaitCount: Int?,
                             dismiss: (() -> Void)? = nil, open: ((MachineDetail.Path) -> Void)? = nil, diagnosticsShown: Bool = false,
                             readOnly: Bool = false) -> some View {
        MachineDetailView(detail: .studio(track, row: row, link: link, language: language).read(only: readOnly), language: language, dismiss: dismiss,
                          open: open, diagnosticsShown: diagnosticsShown, diagnosticsOffered: !readOnly) {
            MachineTrackView(track: track, language: language, scrolling: true, simulatorWaitCount: simulatorWaitCount)
            #if os(macOS)
            if let link { LinkIdentityRow(identity: link.identity, language: language) }
            #endif
        }
    }
    /// What a Worker's row opens (S-125): its work, capacity, activity and setup in the study's panel, and in diagnostics its name, the
    /// machine it reported, its pairing record and its events. Its card's one line would not fit the panel, and says nothing more.
    static func workerDetail(_ track: MachineTrack, row: MachineRows.Row, link: LinkSnapshot? = nil, language: String,
                             dismiss: (() -> Void)? = nil, open: ((MachineDetail.Path) -> Void)? = nil, diagnosticsShown: Bool = false,
                             readOnly: Bool = false) -> some View {
        MachineDetailView(detail: .worker(track, row: row, link: link, language: language).read(only: readOnly), language: language, dismiss: dismiss,
                          open: open, diagnosticsShown: diagnosticsShown, diagnosticsOffered: !readOnly) { EmptyView() }
    }
    /// What a device's row opens (S-125): its host, platform, connection, claim and waiters in the study's panel, and in diagnostics its
    /// full row as the device list has always drawn it.
    static func deviceDetail(_ device: PhysicalDeviceContent.Device, row: MachineRows.Row, of devices: PhysicalDeviceContent, host: String,
                             language: String, simulatorWaitCount: Int?, dismiss: (() -> Void)? = nil, diagnosticsShown: Bool = false,
                             readOnly: Bool = false) -> some View {
        MachineDetailView(detail: .device(device, row: row, host: host, language: language).read(only: readOnly), language: language, dismiss: dismiss,
                          diagnosticsShown: diagnosticsShown, diagnosticsOffered: !readOnly) {
            PhysicalDeviceRows(content: devices.only(device), language: language, simulatorWaitCount: simulatorWaitCount, scrolling: true)
        }
    }
    /// What a request's or the link's row opens (S-125): its state and how the owner answers it on this Mac, and the way to the existing
    /// Worker link panel. In diagnostics the request's own pairing row, or this Mac's link identity.
    #if os(macOS)
    @ViewBuilder static func setupDetail(_ row: MachineRows.Row, link: LinkSnapshot, language: String, dismiss: (() -> Void)? = nil,
                                         open: ((MachineDetail.Path) -> Void)? = nil, diagnosticsShown: Bool = false) -> some View {
        if row.kind == .link {
            MachineDetailView(detail: .link(link, language: language), language: language, dismiss: dismiss, open: open, diagnosticsShown: diagnosticsShown) {
                LinkIdentityRow(identity: link.identity, language: language)
            }
        } else if let request = link.pairing.workers.first(where: { MachineRows.requestPrefix + $0.host == row.id }) {
            MachineDetailView(detail: .request(request, link: link, language: language), language: language, dismiss: dismiss, open: open,
                              diagnosticsShown: diagnosticsShown) {
                WorkerPairingRow(worker: request, language: language)
            }
        }
    }
    #endif
    private func shown(_ rows: MachineRows, _ devices: PhysicalDeviceContent, count: Int, columns: (symbol: CGFloat, name: CGFloat)) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.devices.prefix(count))) { row in
                if let device = devices.devices.first(where: { "device." + $0.id == row.id }) {
                    MachineRowView(row: row, open: opened(row.id), nested: true, language: language, symbolColumn: columns.symbol,
                                   nameColumn: columns.name) {
                        Self.deviceDetail(device, row: row, of: devices, host: track.name(language: language), language: language,
                                          simulatorWaitCount: simulatorWaitCount, dismiss: close(row.id), readOnly: readOnly)
                    }
                    .focused($focus, equals: row.id)
                }
            }
            if rows.devices.count > count {
                Text(verbatim: MachineRows.more(rows.devices.count - count, language: language)).typeStyle(.body)
                    .foregroundStyle(Palette.secondaryText.color).lineLimit(1)
                    .padding(.leading, Self.branchMargin + Self.branchRule + Self.branchInset)
                    .frame(minHeight: TypeScale.scaled(ResourceMetersView.rowHeight, size), alignment: .leading)
            }
            ForEach(rows.notes, id: \.self) { line in
                Text(verbatim: line.text).typeStyle(.body).foregroundStyle((line.warning ? Palette.attention : .secondaryText).color)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
        }
    }
}

/// One machine's row: its icon, name, rail, state and time, and a chevron; a device's beneath its host on the branch. The row is a
/// button that opens what it stands for.
struct MachineRowView<Detail: View>: View {
    let row: MachineRows.Row
    /// Whether its detail is open: the section's selection, so a read that redraws the row keeps it open (S-125).
    @Binding var open: Bool
    var nested = false
    var language = "en"
    var symbolColumn = MachinesView.symbolWidth
    var nameColumn = MachinesView.nameWidth
    @ViewBuilder let detail: () -> Detail
    @Environment(\.dynamicTypeSize) private var size
    /// The iPad's board, which scrolls (S-131): where the row's one line does not fit, its rail and its state go under its name, the
    /// state whole. A Mac window never sets it.
    @Environment(\.boardGrows) private var grows

    var body: some View {
        Button { open = true } label: {
            Group {
                if grows {
                    ViewThatFits(in: .horizontal) { line; stacked }
                } else {
                    line
                }
            }
            .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(MachinesView.rowHeight, size), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(row.spoken)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityHint(PreviewStrings.text(MachineRows.openKey, language: language))
        .accessibilityAddTraits(.isButton)
        .popover(isPresented: $open, arrowEdge: .trailing) {
            ScrollView { detail() }.frame(maxHeight: RunnerDetailView.mostHeight)
        }
    }
    /// The row on one line, as every Mac window draws it.
    private var line: some View {
        HStack(alignment: .center, spacing: MachinesView.gap) {
            symbols(symbolColumn)
            // Device names and aliases are display data from the source, shown verbatim.
            Text(verbatim: row.name).typeStyle(.name).lineLimit(1).fixedSize()
                .frame(minWidth: nameColumn, alignment: .leading)
            MachineRail(marks: row.rail).frame(minWidth: MachinesView.railLeast, maxWidth: .infinity)
            state.lineLimit(1).truncationMode(.tail).frame(width: TypeScale.scaled(MachinesView.stateWidth, size), alignment: .trailing)
            elapsed
            chevron
        }
    }
    /// The row in a narrow window or at the largest text (S-131): the symbol, the name and the chevron, the name with the line to
    /// itself so it breaks only between words; the rail across the width under them; then the state and the running time, whole, on as
    /// many lines as they take.
    private var stacked: some View {
        // The symbol grows with the text, so its column does too.
        let column = max(symbolColumn, TypeScale.scaled(symbolColumn, size))
        let indent = column + (nested ? MachinesView.branchMargin + MachinesView.branchRule + MachinesView.branchInset : 0) + MachinesView.gap
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: MachinesView.gap) {
                symbols(column)
                // Device names and aliases are display data from the source, shown verbatim and whole.
                Text(verbatim: row.name).typeStyle(.name).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                Spacer(minLength: 0)
                chevron
            }
            MachineRail(marks: row.rail).frame(minWidth: MachinesView.railLeast, maxWidth: .infinity).padding(.leading, indent)
            HStack(alignment: .firstTextBaseline, spacing: MachinesView.gap) {
                state.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let time = row.elapsed {
                    Text(verbatim: time).typeStyle(.body).foregroundStyle(Palette.text.color).lineLimit(1).fixedSize()
                }
            }
            .padding(.leading, indent)
        }
        .padding(.vertical, 4)
    }
    /// The branch's rule where the row is a device, then the machine's symbol and its badge.
    private func symbols(_ column: CGFloat) -> some View {
        HStack(spacing: 0) {
            if nested {
                Rectangle().fill(Palette.freeEdge.color).frame(width: MachinesView.branchRule, height: TypeScale.scaled(20, size))
                    .padding(.leading, MachinesView.branchMargin).padding(.trailing, MachinesView.branchInset)
            }
            HStack(spacing: 1) {
                Image(systemName: row.symbol)
                if let badge = row.badge { Image(systemName: badge).imageScale(.small) }
            }
            .typeStyle(.body).imageScale(.large).foregroundStyle(row.symbolRole.color).opacity(row.symbolOpacity)
            .frame(width: column, alignment: .leading)
        }
        .accessibilityHidden(true)
    }
    private var elapsed: some View {
        Text(verbatim: row.elapsed ?? "").typeStyle(.body).foregroundStyle(Palette.text.color).lineLimit(1).fixedSize()
            .frame(minWidth: TypeScale.scaled(MachinesView.timeWidth, size), alignment: .trailing)
    }
    private var chevron: some View {
        Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
    }
    /// The blocker in its role, then the state in its own: the claim's holder, or what the row knows instead. The holder's label
    /// gives way at its end, so the start of the work it names stays.
    private var state: some View {
        var words = Text(verbatim: "")
        if let blocker = row.blocker {
            words = Text(verbatim: blocker).foregroundStyle(row.blockerRole.color)
            if row.state != nil { words = words + Text(verbatim: " · ").foregroundStyle(Palette.secondaryText.color) }
        }
        if let symbol = row.stateSymbol { words = words + Text(Image(systemName: symbol)).foregroundStyle(row.stateRole.color) + Text(verbatim: " ") }
        if let state = row.state { words = words + Text(verbatim: state).foregroundStyle(row.stateRole.color) }
        return words.typeStyle(.body)
    }
}

/// A row's rail: one segment per place for the Studio, 3 points apart, and one for a device's claim. Held in the held colour,
/// unconfirmed in its own, free in the free edge, and unknown a dashed outline, so it is never read as free.
struct MachineRail: View {
    let marks: [MachineRows.Mark]
    var body: some View {
        HStack(spacing: MachinesView.railGap) {
            ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                let shape = RoundedRectangle(cornerRadius: MachinesView.railCorner)
                Group {
                    switch mark {
                    case .active: shape.fill(Palette.held.color)
                    case .unconfirmed: shape.fill(Palette.unconfirmed.color)
                    case .empty: shape.fill(Palette.freeEdge.color)
                    case .unknown: shape.strokeBorder(Palette.capacityText.color, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    }
                }
                .frame(height: MachinesView.railHeight)
            }
        }
        .frame(height: MachinesView.railHeight)
        .accessibilityHidden(true)
    }
}

// MARK: - Machine detail (S-125)
// What a row in "Machines & devices" opens (S-125, STUDIO-BOARD.md § Machines), in the study's panel: a tag, the machine's name, what
// it is doing in one line, then label and value rows parted by hairlines. The Studio lists its numbered places; a device its host,
// platform, connection, claim and waiters; a linked Worker the capacity it reports, its test activity, the assignment's age, its
// connection, power and whether it takes new work. A Worker whose setup blocks it says "Setup needed" with the reason, as the study
// does. A pairing request and a link that could not open a port are rows on the board too, and each opens its state and how the owner
// answers it on this Mac, with the way to the existing Worker link panel, where approval and recovery already live. Nothing here
// approves, refuses, revokes or changes anything, and no viewer has any of it.
//
// A machine is named as its own source names it. A device by its name, alias or the end of its UDID, with a short distinction for a
// duplicate (S-123). A Worker by the eight characters its own screen shows: the link carries no other name for it, so none is made up.
// Raw local detail stays behind an explicit Diagnostics disclosure: identifiers, keys, trust, events and each row's full existing view.

struct MachineDetail: Equatable {
    /// One label and value row.
    struct Fact: Equatable {
        let label: String
        let value: String
        var role: Palette = .text
        /// An identifier, drawn in the identifier style as its source wrote it.
        var identifier = false
    }
    /// Where a detail leads on this Mac.
    enum Path: Equatable {
        /// The existing Worker link panel (S-115's `machines` view): the listener's state, the requests and the approval rule.
        case workerLink
    }
    let id: String
    let kind: MachineRows.Row.Kind
    let tag: String
    let title: String
    let subtitle: String?
    var subtitleRole: Palette = .secondaryText
    /// A sentence under the line: setup trouble, what is in the way, or how a request is answered.
    var message: String? = nil
    var messageRole: Palette = .caution
    let facts: [Fact]
    /// Raw local detail, shown only when diagnostics are asked for.
    var diagnostics: [Fact] = []
    var path: Path? = nil

    static let tagControllerKey = "board.machineDetail.tag.controller"
    static let tagDeviceKey = "board.machineDetail.tag.device"
    static let tagWorkerKey = "board.machineDetail.tag.worker"
    static let tagRequestKey = "board.machineDetail.tag.request"
    static let tagLinkKey = "board.machineDetail.tag.link"
    static let closeKey = "board.machineDetail.close"
    static let closeSpokenKey = "board.machineDetail.closeSpoken"
    static let studioKey = "board.machineDetail.studio"
    static let slotKey = "board.machineDetail.slot"
    static let hostKey = "board.machineDetail.host"
    static let platformKey = "board.machineDetail.platform"
    static let connectionKey = "board.machineDetail.connection"
    static let heldForKey = "board.machineDetail.heldFor"
    static let waitingKey = "board.machineDetail.waiting"
    static let waitersKey = "board.machineDetail.waiters"
    static let capacityKey = "board.machineDetail.capacity"
    static let activityKey = "board.machineDetail.activity"
    static let assignedKey = "board.machineDetail.assigned"
    static let powerKey = "board.machineDetail.power"
    static let newWorkKey = "board.machineDetail.newWork"
    static let acceptedKey = "board.machineDetail.newWork.accepted"
    static let blockedKey = "board.machineDetail.newWork.blocked"
    static let reportKey = "board.machineDetail.report"
    static let setupKey = "board.machineDetail.setup"
    static let lapsesKey = "board.machineDetail.lapses"
    static let attemptsKey = "board.machineDetail.attempts"
    static let approveKey = "board.machineDetail.approve"
    static let askAgainKey = "board.machineDetail.askAgain"
    static let openLinkKey = "board.machineDetail.openLink"
    static let openLinkNoteKey = "board.machineDetail.openLinkNote"
    static let diagnosticsKey = "board.machineDetail.diagnostics"
    static let deviceIDKey = "board.machineDetail.deviceID"
    static let processKey = "board.machineDetail.process"
    static let nameKey = "board.machineDetail.name"
    static let keyKey = "board.machineDetail.key"
    static let trustKey = "board.machineDetail.trust"
    static let eventKey = "board.machineDetail.event"
    static let machineKey = "board.machineDetail.machine"
    static let spokenKey = "board.machineDetail.spoken"
    /// Every catalog key the detail reads, and those of them whose entry is a plural.
    static let keys = [tagControllerKey, tagDeviceKey, tagWorkerKey, tagRequestKey, tagLinkKey, closeKey, closeSpokenKey, studioKey, slotKey,
                       hostKey, platformKey, connectionKey, heldForKey, waitingKey, waitersKey, capacityKey, activityKey, assignedKey, powerKey,
                       newWorkKey, acceptedKey, blockedKey, reportKey, setupKey, lapsesKey, attemptsKey, approveKey, askAgainKey,
                       openLinkKey, openLinkNoteKey, diagnosticsKey, deviceIDKey, processKey, nameKey, keyKey, trustKey, eventKey, machineKey,
                       spokenKey]
    static let pluralKeys: Set<String> = [waitersKey]

    private static func text(_ key: String, _ language: String) -> String { PreviewStrings.text(key, language: language) }

    /// The panel as it is spoken: "Mac Studio details", its tag, its line and its sentence, then each row as its label and value.
    func spoken(language: String = "en") -> String {
        ([ResourceText.named(Self.spokenKey, title, language: language), tag, subtitle, message] as [String?]).compactMap { $0 }
            .joined(separator: ", ")
    }
    /// One row as it is spoken: "Host, Mac Studio".
    static func spoken(_ fact: Fact) -> String { fact.label + ", " + fact.value }
    /// The detail as a viewer reads it (S-130): the same panel with no Diagnostics and no way to a link panel, neither of which a
    /// viewer was sent or may use. The Studio's own detail is unchanged.
    func read(only: Bool) -> MachineDetail {
        guard only else { return self }
        var copy = self
        copy.diagnostics = []; copy.path = nil
        return copy
    }

    /// The Studio's detail: its numbered places in slot order, each its holder's own label and what it is doing, or free, or not read.
    /// An allowance owns no place and is no row. The track as it has always been drawn is in diagnostics, with this Mac's identity.
    static func studio(_ track: MachineTrack, row: MachineRows.Row, link: LinkSnapshot? = nil, language: String = "en") -> MachineDetail {
        let tiles = track.source.headlinePool.map { SlotTile.contents($0, language: language) } ?? []
        let facts = tiles.enumerated().map { index, tile -> Fact in
            let label = ResourceText.named(slotKey, PlaceRow.number(index + 1), language: language)
            switch tile.state {
            case .held, .unconfirmed:
                let work = [tile.title, tile.activity].compactMap { $0 }.joined(separator: " · ")
                return Fact(label: label, value: work.isEmpty ? text(MachineRows.unnamedKey, language) : work,
                            role: tile.state == .held ? .text : .unconfirmed, identifier: tile.titleIsIdentifier && tile.activity == nil)
            case .free: return Fact(label: label, value: text("pools.tile.free", language), role: .secondaryText)
            case .unread: return Fact(label: label, value: text("pools.tile.unread", language), role: .secondaryText)
            }
        }
        let kept = track.source.lastKnown ? text(ResourceMeters.lastKnownKey, language) : nil
        return MachineDetail(id: row.id, kind: .studio, tag: text(tagControllerKey, language), title: row.name,
                             subtitle: facts.isEmpty ? row.state : text(studioKey, language), subtitleRole: row.stateRole,
                             message: kept, messageRole: .stale, facts: facts, diagnostics: identity(link, language: language))
    }

    /// A device's detail: the host it hangs from, its platform, its connection or what is in its way, its claim's holder and age, and
    /// how many runs wait for it. Its UDID and the holder's process are diagnostics.
    static func device(_ device: PhysicalDeviceContent.Device, row: MachineRows.Row, host: String, language: String = "en") -> MachineDetail {
        let platform = [device.model, device.osVersion].compactMap { $0.flatMap { $0.isEmpty ? nil : $0 } }.joined(separator: " · ")
        var facts = [Fact(label: text(hostKey, language), value: host)]
        if !platform.isEmpty { facts.append(Fact(label: text(platformKey, language), value: platform)) }
        facts.append(Fact(label: text(connectionKey, language), value: row.blocker ?? PhysicalDeviceRows.stateWord(device.state, language: language),
                          role: row.blocker == nil ? .text : row.blockerRole))
        if let age = device.holder?.ageSeconds {
            facts.append(Fact(label: text(heldForKey, language), value: ResourceText.running(age, language: language)))
        }
        if !device.waiting.isEmpty {
            facts.append(Fact(label: text(waitingKey, language), value: ResourceText.count(waitersKey, device.waiting.count, language: language)))
        }
        var diagnostics = [Fact(label: text(deviceIDKey, language), value: device.id, identifier: true)]
        if let process = device.holder?.processID {
            diagnostics.append(Fact(label: text(processKey, language), value: String(process), identifier: true))
        }
        // What is in its way is its connection row, in the attention role, beside the claim that stays its line.
        return MachineDetail(id: row.id, kind: .device, tag: text(tagDeviceKey, language), title: row.name, subtitle: row.state,
                             subtitleRole: row.stateRole, facts: facts, diagnostics: diagnostics)
    }

    /// A linked Worker's detail. Its line is the row's: the verified assignment, or the Worker's own word. Test activity is the observed
    /// phase of that assignment, else unknown: readiness, capacity or a heartbeat never says a test runs. The assignment's age is said
    /// as an age, never as running time. A Worker whose setup blocks it is "Setup needed" under its name, with the reason. Its name,
    /// key, trust, machine and events are diagnostics.
    static func worker(_ track: MachineTrack, row: MachineRows.Row, link: LinkSnapshot? = nil, language: String = "en") -> MachineDetail {
        guard let worker = track.worker else {
            return MachineDetail(id: row.id, kind: .worker, tag: text(tagWorkerKey, language), title: row.name, subtitle: row.state, facts: [])
        }
        let card = WorkerCard(row: worker, language: language)
        var facts: [Fact] = []
        if !track.capacity.isEmpty {
            facts.append(Fact(label: text(capacityKey, language), value: track.capacity.map {
                ResourceText.pool($0.pool, language: language) + " · " + MachineTrack.capacity($0, language: language)
            }.joined(separator: ", ")))
        }
        if let current = track.current, let phase = current.known {
            facts.append(Fact(label: text(activityKey, language), value: MachineRows.phase(phase, language: language)))
            if let age = current.ageSeconds { facts.append(Fact(label: text(assignedKey, language), value: ResourceText.running(age, language: language))) }
        } else if track.completed != nil {
            facts.append(Fact(label: text(activityKey, language), value: MachineRows.phase(.completed, language: language), role: .secondaryText))
        } else {
            facts.append(Fact(label: text(activityKey, language), value: text("worker.state.unknown", language), role: .secondaryText))
        }
        if let key = card.linkKey, let state = worker.link {
            facts.append(Fact(label: text(connectionKey, language), value: text(key, language), role: WorkerCard.linkRole(state)))
        }
        facts.append(Fact(label: text(powerKey, language), value: text("worker.power." + worker.power, language)))
        // A busy, paused or draining Worker takes no new work by its own choice; anything else that refuses it is blocked.
        let resting = ["busy", "paused", "draining"].contains(worker.state)
        facts.append(Fact(label: text(newWorkKey, language),
                          value: text(worker.acceptsNewWork ? acceptedKey : resting ? "worker.refuses" : blockedKey, language),
                          role: worker.acceptsNewWork ? .text : resting ? .secondaryText : .attention))
        if let age = worker.ageSeconds { facts.append(Fact(label: text(reportKey, language), value: PreviewStrings.age(age, language: language))) }
        // What is in the Worker's way, in its own words: this Mac's missing requirements first, then each reason it reported.
        let reasons = (card.requirementsKey.map { [$0] } ?? []) + card.reasons
        let sentence = reasons.isEmpty ? nil : reasons.map { text($0, language) }.joined(separator: " ")
        var diagnostics = [Fact(label: text(nameKey, language), value: worker.host, identifier: true)]
        if let machine = card.machine { diagnostics.append(Fact(label: text(machineKey, language), value: machine, identifier: true)) }
        diagnostics += trust(worker.host, link: link, language: language)
        let setup = worker.state == "setupBlocked" && track.current == nil
        if setup {
            // The study's setup panel: the Worker's name as the tag, "Setup needed" as the title, the reason under it.
            return MachineDetail(id: row.id, kind: .worker, tag: row.name, title: text(setupKey, language), subtitle: nil, message: sentence,
                                 facts: facts, diagnostics: diagnostics)
        }
        let last = track.lastKnown(language: language)
        return MachineDetail(id: row.id, kind: .worker, tag: text(tagWorkerKey, language), title: row.name, subtitle: row.state,
                             subtitleRole: row.stateRole, message: sentence ?? last, messageRole: sentence == nil ? .stale : .caution,
                             facts: facts, diagnostics: diagnostics)
    }

    #if os(macOS)
    /// A pairing request's detail: its state, how long its code is open and how many tries are left, and how the owner answers it,
    /// which is on this Mac with the code read from the Worker's own screen. It approves nothing; it leads to the Worker link panel.
    static func request(_ request: PairingContent.Row, link: LinkSnapshot? = nil, language: String = "en") -> MachineDetail {
        // Its state is the panel's line; the rows are what is left of its window and its tries.
        var facts: [Fact] = []
        if let lapse = request.codeLapsesInSeconds {
            facts.append(Fact(label: text(lapsesKey, language), value: ResourceText.running(lapse, language: language)))
        }
        if let attempts = request.codeAttemptsLeft {
            facts.append(Fact(label: text(attemptsKey, language), value: String(format: "%lld", locale: Locale(identifier: language), attempts)))
        }
        let open = request.state == "pending"
        return MachineDetail(id: MachineRows.requestPrefix + request.host, kind: .request, tag: text(tagRequestKey, language), title: request.host,
                             subtitle: text("pairing.state." + request.state, language), subtitleRole: .attention,
                             message: text(open ? approveKey : askAgainKey, language), messageRole: .secondaryText, facts: facts,
                             diagnostics: trust(request.host, link: link, language: language), path: .workerLink)
    }

    /// The link's own detail where it could not open a port: "Setup needed", the listener's words and why, and the way to its panel.
    static func link(_ link: LinkSnapshot, language: String = "en") -> MachineDetail {
        let words = ([LinkPanel.listener(link, language: language)] + (LinkPanel.errorKey(link).map { [text($0, language)] } ?? [])).joined(separator: " ")
        let waiting = MachinesEntry.waiting(link)
        let facts = waiting > 0 ? [Fact(label: text("link.live.requests", language), value: ResourceText.count(MachinesEntry.requestsKey, waiting, language: language),
                                        role: .attention)] : []
        return MachineDetail(id: MachineRows.linkID, kind: .link, tag: text(tagLinkKey, language), title: text(setupKey, language), subtitle: nil,
                             message: words, messageRole: .attention, facts: facts, diagnostics: identity(link, language: language), path: .workerLink)
    }

    /// This Mac's own link identity, as diagnostics: its key fingerprint and installation.
    static func identity(_ link: LinkSnapshot?, language: String) -> [Fact] {
        guard let identity = link?.identity else { return [] }
        return ([identity.fingerprint.map { Fact(label: text("identity.fingerprint", language), value: $0, identifier: true) },
                 identity.installation.map { Fact(label: text("identity.installation", language), value: $0, identifier: true) }] as [Fact?])
            .compactMap { $0 }
    }
    /// A Worker's pairing record and the link's events that name it, as diagnostics: its key, its trust and credential, each message.
    static func trust(_ host: String, link: LinkSnapshot?, language: String) -> [Fact] {
        guard let link else { return [] }
        var facts: [Fact] = []
        if let record = link.pairing.workers.first(where: { $0.host == host }) {
            facts.append(Fact(label: text(keyKey, language), value: record.fingerprint, identifier: true))
            let lasting = record.state == "approved" ? [text("pairing.approved.lasting", language)] : []
            facts.append(Fact(label: text(trustKey, language), value: ([text("pairing.state." + record.state, language)] + lasting
                + [text(record.hasCredentialReference ? "pairing.credential.stored" : "pairing.credential.none", language)]).joined(separator: " · ")))
        }
        facts += link.pairing.events.filter { $0.host == host }.suffix(PairingView.renderedRowLimit).map { event in
            Fact(label: text(eventKey, language), value: text(event.messageKey, language), role: PairingView.eventRole(event.outcome))
        }
        return facts
    }
    #else
    static func identity(_ link: LinkSnapshot?, language: String) -> [Fact] { [] }
    static func trust(_ host: String, link: LinkSnapshot?, language: String) -> [Fact] { [] }
    #endif
}

/// Which machine's detail is open, by its row's id, and which row focus returns to (S-125). An id is a device's UDID, a Worker's host or a
/// request's name, never a display name, so a second machine called by the same name never inherits the first's selection.
struct MachineSelection: Equatable {
    private(set) var open: String?
    private(set) var focused: String?
    /// Selecting a row opens its detail and puts focus on it.
    mutating func select(_ id: String) { open = id; focused = id }
    /// Close, Escape or a click away closes the detail and leaves focus on the row it was opened from.
    mutating func cancel() { open = nil }
    /// After a read: a row that is gone loses its open detail and its focus; one that stays keeps both.
    func resolved(_ ids: [String]) -> MachineSelection {
        var copy = self
        if let open, !ids.contains(open) { copy.open = nil }
        if let focused, !ids.contains(focused) { copy.focused = nil }
        return copy
    }
}

/// The study's machine panel (S-125): 375 points wide with 24 around it, the tag in the held colour and Close at its trailing edge, the
/// name, its line in secondary text and any sentence in its role, then 44-point label and value rows each above a hairline. The way to
/// the Worker link panel, where there is one, and a Diagnostics disclosure that is closed until asked for.
struct MachineDetailView<Raw: View>: View {
    let detail: MachineDetail
    var language = "en"
    /// What Close does. Nil where nothing is clicked, so the control is not drawn.
    var dismiss: (() -> Void)? = nil
    /// Where a path leads. Nil in a capture.
    var open: ((MachineDetail.Path) -> Void)? = nil
    @ViewBuilder let raw: () -> Raw
    /// Whether the panel has a Diagnostics disclosure at all: a viewer's has none (S-130).
    var diagnosticsOffered = true
    @State private var diagnosticsShown: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    /// The study's panel at 1024 × 768 (DESIGN-REFERENCE: inspector sheet).
    static var width: CGFloat { 375 }
    static var padding: CGFloat { 24 }
    static var factHeight: CGFloat { 44 }
    static var titleTop: CGFloat { 24 }
    static var titleBottom: CGFloat { 6 }
    static var factsTop: CGFloat { 14 }
    static var closeCorner: CGFloat { 7 }

    init(detail: MachineDetail, language: String = "en", dismiss: (() -> Void)? = nil, open: ((MachineDetail.Path) -> Void)? = nil,
         diagnosticsShown: Bool = false, diagnosticsOffered: Bool = true, @ViewBuilder raw: @escaping () -> Raw) {
        self.detail = detail; self.language = language; self.dismiss = dismiss; self.open = open; self.raw = raw
        self.diagnosticsOffered = diagnosticsOffered
        _diagnosticsShown = State(initialValue: diagnosticsShown)
    }
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                // The study's yellow tag on the dark panel; on the light one the held colour is too pale for words, so the tag is text.
                Text(verbatim: detail.tag).typeStyle(.body).fontWeight(.semibold).lineLimit(1)
                    .foregroundStyle((scheme == .dark ? Palette.held : Palette.text).color)
                Spacer(minLength: 8)
                if let dismiss {
                    Button(action: dismiss) {
                        Text(text(MachineDetail.closeKey)).typeStyle(.body).padding(.horizontal, 9).padding(.vertical, 6)
                            .background(Palette.hairline.color, in: RoundedRectangle(cornerRadius: Self.closeCorner))
                    }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    .accessibilityLabel(text(MachineDetail.closeSpokenKey))
                }
            }
            .frame(minHeight: TypeScale.scaled(28, size))
            // Names are their sources' own: a device's or a Worker's, shown as written.
            Text(verbatim: detail.title).typeStyle(.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .padding(.top, Self.titleTop).padding(.bottom, Self.titleBottom).accessibilityAddTraits(.isHeader)
            if let subtitle = detail.subtitle {
                Text(verbatim: subtitle).typeStyle(.body).foregroundStyle(detail.subtitleRole.color).fixedSize(horizontal: false, vertical: true)
            }
            if let message = detail.message {
                Text(verbatim: message).typeStyle(.body).foregroundStyle(detail.messageRole.color).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(detail.facts.enumerated()), id: \.offset) { _, fact in row(fact) }
            }
            .padding(.top, Self.factsTop)
            if let path = detail.path {
                Button { open?(path) } label: {
                    HStack(spacing: 6) {
                        Text(text(MachineDetail.openLinkKey))
                        Image(systemName: "chevron.right").imageScale(.small).accessibilityHidden(true)
                    }
                    .typeStyle(.body).frame(minHeight: TypeScale.scaled(Self.factHeight, size)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(text(MachineDetail.openLinkNoteKey))
            }
            // Identifiers, keys, trust and events stay closed until asked for, and a viewer has none of them (S-130).
            if diagnosticsOffered { diagnostics }
        }
        .padding(Self.padding)
        .frame(width: TypeScale.scaled(Self.width, size), alignment: .leading)
        .foregroundStyle(Palette.text.color)
        .background(Palette.surface.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(detail.spoken(language: language))
    }
    private var diagnostics: some View {
        DisclosureGroup(isExpanded: $diagnosticsShown) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(detail.diagnostics.enumerated()), id: \.offset) { _, fact in row(fact) }
                }
                raw()
            }
            .padding(.top, 6)
        } label: {
            Text(text(MachineDetail.diagnosticsKey)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
        }
        .padding(.top, 10)
    }
    /// One row: the label in secondary text at the leading edge, the value at the trailing edge in its role, a hairline under it.
    private func row(_ fact: MachineDetail.Fact) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: fact.label).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1).fixedSize()
                Spacer(minLength: 8)
                Text(verbatim: fact.value).typeStyle(fact.identifier ? .identifier : .body).fontWeight(fact.identifier ? nil : .medium)
                    .foregroundStyle(fact.role.color).lineLimit(2).multilineTextAlignment(.trailing).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(Self.factHeight, size))
            Hairline()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MachineDetail.spoken(fact))
    }
}
