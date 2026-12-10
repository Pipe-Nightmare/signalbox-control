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

    static let studioID = "studio"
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
    /// The tracks a card draws, top to bottom: the Studio's, where its pools are shown. Each linked Worker's goes beneath it (S-50).
    static func tracks(_ content: CardContent) -> [MachineTrack] {
        guard let resources = content.resources else { return [] }
        return [studio(resources, devices: content.devices)]
    }

    /// The read the blocks are drawn from: the same read, its blocks alone and in the track's order.
    var drawn: ResourceRowsContent {
        var content = source
        content.pools = blocks.map(\.pool)
        return content
    }
    func name(language: String = "en") -> String { PreviewStrings.text(nameKey, language: language) }
    /// The track's own label: "Mac Studio track".
    func label(language: String = "en") -> String {
        ResourceText.named("tracks.track", name(language: language), language: language)
    }
    /// The track as it is spoken: its label, that it is not read where it is broken, then each block in order.
    func spoken(language: String = "en") -> String {
        ([label(language: language)] + (broken ? [PreviewStrings.text(Self.brokenKey, language: language)] : [])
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
    /// The heights a render tries for its device rows, most rows first (`CardLayout.deviceRooms`).
    var deviceRooms: [CGFloat] = []
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    /// The rail's thickness: thin, a line and not a fill.
    static let rail: CGFloat = 2
    static let branchIndent: CGFloat = 20

    var body: some View {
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
            ResourceRows(content: track.drawn, language: language, scrolling: scrolling, waits: waits)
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
            PhysicalDeviceRows(content: devices, language: language, scrolling: true)
        } else {
            ViewThatFits(in: .vertical) {
                ForEach(deviceRooms, id: \.self) { room in
                    PhysicalDeviceRows(content: devices, language: language, renderHeight: room)
                }
                count(devices)
            }
        }
    }
    /// The branch at its smallest: its title and how many devices it holds, in the words its own first line uses.
    private func count(_ devices: PhysicalDeviceContent) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(text("devices.title"), systemImage: "ipad.and.iphone").typeStyle(.title)
            Spacer()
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
