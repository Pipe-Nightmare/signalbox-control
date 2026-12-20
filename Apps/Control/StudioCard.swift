#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

struct StudioCard: View {
    let content: CardContent
    var language = "en"
    /// The space the card is laid out for, and whether it scrolls: a window scrolls its inspector; a render
    /// has no scroll view and caps its rows. Whoever shows the card gives it the frame (S-31).
    var layout = CardLayout()
    /// True for one layer of a change of view (S-61): the card's parts alone, drawn by the card that holds it.
    private var layer = false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.motionPoint) private var point
    @Environment(\.viewFade) private var fade
    /// The selected place and how its details are closed (S-66, S-126).
    @Environment(\.slotSelection) private var selection
    @Environment(\.dismissSlotSelection) private var dismissSelection
    /// The window's focus, which closing the details hands back to the places (S-71, S-126). Nil in a capture.
    @Environment(\.focusRegion) private var focus
    /// True while `NativeCapture.fitted` measures the card's own height (B-09).
    @Environment(\.captureFitting) private var fitting
    /// True where the card stands in a scroll view that moves it (S-131, the iPad): it is as tall as what it draws.
    @Environment(\.boardGrows) private var grows
    /// True where whoever shows the board draws a place's details itself (S-131, the iPad): over its screen, or on its stack.
    @Environment(\.boardHostsDetails) private var hostsDetails
    /// The remote board's own parts (S-128): its header, its host and the sections it does not receive. Nil on the Studio.
    @Environment(\.boardViewer) private var viewer
    #if os(macOS)
    init(presentation: FixturePresentation, language: String = "en") {
        self.init(content: presentation.content, language: language)
    }
    #endif
    init(content: CardContent, language: String = "en", scrolling: Bool = false) {
        self.init(content: content, language: language, layout: CardLayout(scrolling: scrolling))
    }
    init(content: CardContent, language: String = "en", layout: CardLayout) {
        self.content = content; self.language = language; self.layout = layout
    }
    private init(layer content: CardContent, language: String, layout: CardLayout) {
        self.init(content: content, language: language, layout: layout)
        layer = true
    }
    private var scrolling: Bool { layout.scrolling }
    /// What the board's header says (S-116): the same in the window and in a render.
    var header: CardHeader { CardHeader(content) }
    /// Which standing notes this card draws in line: only those something shown calls for (S-42). No control lists the rest.
    var notes: InfoNotes { InfoNotes(content) }
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    var body: some View {
        if layer { VStack(alignment: .leading, spacing: Self.sectionSpacing) { sections } } else { card }
    }
    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            // One header for the window and a render (S-116). The window draws it under the native titlebar on the same surface.
            BoardHeader(header: viewer?.header ?? header, language: language)
            // A window's board scrolls as one under the header, which stays where it is (S-134, B-43); a render and every other
            // view keep their frame and scroll, if at all, in place.
            if boardScrolls { BoardScrollView(focus: focus?.wrappedValue) { parts } } else { parts }
        }
        // The card fills the frame it is given. Shown with none, it is the default capture's size. What does not
        // fit a render runs off the bottom: the header and the title above it stay in the picture.
        // A capture being fitted to its pools (B-09) asks for the card's own height instead.
        .frame(minWidth: 0, idealWidth: CaptureSize.standard.size.width, maxWidth: .infinity,
               minHeight: 0, idealHeight: fitting || grows ? nil : CaptureSize.standard.size.height, maxHeight: .infinity, alignment: .top)
        // The surface and the text written on it come from one palette, whichever panel the card shows. Text no style is
        // named for is body text (S-36). The surface runs on behind the window's transparent titlebar (S-116).
        // The selected place's details as a sheet (S-126): over the board, which stays laid out as it was, dimmed behind them.
        .overlay {
            if let shown = placeDetail, shown.presentation == .sheet {
                InspectorSheet(detail: shown.detail, language: language, scrolling: scrolling, dismiss: closeDetails)
            }
        }
        .foregroundStyle(Palette.text.color)
        .typeStyle(.body)
        .background { Palette.surface.color.ignoresSafeArea() }
        .accessibilityLabel(text(content.accessibilityKey))
    }
    /// The part of the window shown, or during a change of view in a compact card both parts, one fading out as the other fades
    /// in (S-61). Each layer is drawn from this card's own reading.
    private var parts: some View {
        ZStack(alignment: .topLeading) {
            ForEach(ViewFade.layers(content, fade: fade, progress: fade?.progress ?? point.progress, layout: layout)) { layer in
                StudioCard(layer: layer.content, language: language, layout: layout).opacity(layer.opacity)
            }
        }
        .padding(.top, BoardHeader.gap)
        .padding([.horizontal, .bottom], CardLayout.margin)
    }
    /// The board under a window's header scrolls as one (S-134): never in a render, a capture being fitted or the iPad's board,
    /// which its holder scrolls whole (S-131).
    private var boardScrolls: Bool { layout.scrollsBoard(content) && !fitting && !grows }
    /// The selected place's details and where they stand (S-126): on the board alone, a sidebar only where the board beside it
    /// still holds its numbered places on one line at full size, else a sheet. Nil with no selection or no such place.
    var placeDetail: (detail: PlaceDetail, presentation: InspectorPresentation)? {
        guard !hostsDetails, content.destination == .overview, let resources = content.resources, let selection,
              let detail = PlaceDetail.make(selection, resources: resources, inspector: content.inspector, waits: ResourceRows.waits(content.queues),
                                            history: content.history, language: language) else { return nil }
        let places = resources.headlinePool.map { ResourceRowsContent.places($0).count } ?? 0
        return (detail, InspectorPresentation.choose(layout, places: places, size: size))
    }
    /// Close, Escape and a click on the dimmed board: the selection clears and the places take focus again (S-126). Nil in a capture.
    private var closeDetails: (() -> Void)? {
        guard let dismissSelection else { return nil }
        let focus = focus
        return {
            dismissSelection()
            focus?.wrappedValue = InspectorPresentation.focusAfterClose
        }
    }
    /// The room between the card's part and whatever follows it: the footer, or the space left.
    static let sectionSpacing: CGFloat = 24
    /// The height a wide card's part has (S-65): the card less the header and the room under it, the bottom margin, and the
    /// room after the part. Since S-120 the merge queues are a section across the card's foot, not the rest of a column.
    var hostColumnHeight: CGFloat {
        max(0, layout.size.height - BoardHeader.contentTop - CardLayout.margin - Self.sectionSpacing)
    }
    /// What the card shows under its header: one part of the window, then the footer.
    @ViewBuilder private var sections: some View {
            if content.destination == .queues, let queues = content.queues {
                QueuesView(content: queues, language: language, scrolling: scrolling)
            } else if content.destination == .overview, let resources = content.resources {
                pools(resources)
            } else {
                panel
            }
            // The footer is drawn only where something shown calls for it, or where it is a replay's label (S-42).
            ForEach(notes.footerLines, id: \.self) { key in
                Text(text(key)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            }
            // The space left. A card being fitted (B-09) has none: its height ends at its last line and its margin. Nor has a
            // board that scrolls (S-134): its space left is the window's own, under the last line.
            if !fitting && !grows && !boardScrolls { Spacer() }
    }
    /// A panel beside the host, or the host alone. The iPad (S-131) has none of this Mac's link, pairing, Workers, transfer,
    /// partition or gate panels: a viewer reads none of them.
    #if os(macOS)
    @ViewBuilder private var panel: some View {
            if content.destination == .machines, let link = content.link {
                // The link's setup, opened from Machines on the board (S-115): the same link panel, with the way back.
                beside {
                    VStack(alignment: .leading, spacing: 10) {
                        MachinesEntry.Back(language: language)
                        LinkPanel(content: link, language: language)
                    }
                }
            } else if let link = content.link {
                beside { LinkPanel(content: link, language: language) }
            } else if let pairing = content.pairing {
                beside { PairingView(content: pairing, language: language) }
            } else if let workers = content.workers {
                beside { WorkersPanel(content: workers, language: language) }
            } else if let transfer = content.transfer {
                beside { TransferPanel(content: transfer, language: language) }
            } else if let partition = content.partition {
                beside { PartitionPanel(content: partition, language: language) }
            } else if let gate = content.gate {
                beside { GatePanel(content: gate, language: language) }
            } else if let inspector = content.inspector {
                beside { JobIdentityView(content: inspector, language: language, scrolling: scrolling) }
            } else {
                overview
            }
    }
    #else
    @ViewBuilder private var panel: some View {
            if let inspector = content.inspector {
                beside { JobIdentityView(content: inspector, language: language, scrolling: scrolling) }
            } else {
                overview
            }
    }
    #endif
    /// The host card with one panel: beside it where the card is wide, and under it where it is compact.
    @ViewBuilder private func beside<Panel: View>(@ViewBuilder _ panel: () -> Panel) -> some View {
        if layout.sizeClass == .compact {
            VStack(alignment: .leading, spacing: 12) { overview; panel() }
        } else {
            HStack(alignment: .top, spacing: CardLayout.gap) {
                overview.frame(width: layout.hostColumn, alignment: .top)
                panel()
            }
        }
    }
    /// The overview: the host, and beside it where the card is wide, under it where it is compact, the machine tracks
    /// (S-49). The Studio's track is its pools as block sections, with the tickets waiting for them (S-32), and its devices
    /// hang on a branch beneath that track at every width. Each further machine's track goes under the one before it.
    /// Since S-65 this is the one screen: the merge queues share it, in the host's column beside the pools where the card is
    /// wide, and under the pools where it is compact. The pools keep their width and place. A source that reads no queues
    /// draws no column.
    ///
    /// A selected place opens its details (S-66, S-126): a sheet over the board at landscape sizes and wherever the card is compact,
    /// which leaves the board laid out exactly as it was, or a sidebar beside the whole board where the board it leaves still holds
    /// its numbered places on one line at full size (`InspectorPresentation`). With no selection they take no width at all.
    ///
    /// Since S-117 the numbered places lead the board at every width: the headline and one row of numbered tiles across the
    /// card, and the host, the queues and the other pools below them, as they were. Since S-120 the merge queues are the
    /// board's foot at every width: one row per runner across the card, under everything else (`RunnerRowsView`).
    @ViewBuilder private func pools(_ resources: ResourceRowsContent) -> some View {
        // A remote board (S-128) also draws a runner source it could not read, so a Studio that sent none is said to be unread.
        let queues = content.queues.flatMap { $0.merge.isEmpty && (viewer == nil || SourceState.merge($0) == nil) ? nil : $0 }
        let board = BoardSlots(resources: resources, language: language, waits: ResourceRows.waits(content.queues), history: content.history,
                               line: WaitingLine.line(content.queues, numbered: resources.headlinePool, language: language))
        if layout.sizeClass == .compact {
            VStack(alignment: .leading, spacing: 12) {
                board
                if let history = content.history, ActivityChart.shows(history, pool: resources.headlinePool) {
                    Hairline()
                    ActivitySection(history: history, pool: resources.headlinePool, language: language)
                }
                Hairline()
                meters(resources)
                Hairline()
                host
                Hairline()
                tracks
                if let queues {
                    // One row per runner across the card under its own rule (S-120), each opening its detail.
                    RunnerRowsView(content: queues, language: language)
                }
            }
            // The arrow keys move the selection over the tiles in a window (S-70): the row's and the other pools' alike.
            .slotKeys(headline: resources.headlinePool?.id)
            .environment(\.dismissSlotSelection, closeDetails)
        } else if let shown = placeDetail, shown.presentation == .sidebar {
            // A sidebar beside the whole board (S-126), which is laid out for the width it leaves. Command-3 focuses it (S-71).
            HStack(alignment: .top, spacing: InspectorPresentation.gap) {
                widePools(resources, board: board, queues: queues, hostColumn: InspectorPresentation.boardLayout(layout, size: size).hostColumn)
                InspectorView(detail: shown.detail, language: language, presentation: .sidebar, scrolling: scrolling, dismiss: closeDetails)
                    .focusRegion(.sidebar)
            }
        } else {
            widePools(resources, board: board, queues: queues, hostColumn: layout.hostColumn)
        }
    }
    /// The wide board: the places, the activity, the two lower columns and the merge queues across its foot.
    private func widePools(_ resources: ResourceRowsContent, board: BoardSlots, queues: QueuesContent?, hostColumn: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                // Command-1 focuses the places (S-71).
                board.focusRegion(.pools)
                // The numbered pool's activity over time across the card (S-121), where there is a history to draw it from.
                if let history = content.history, ActivityChart.shows(history, pool: resources.headlinePool) {
                    Hairline()
                    ActivitySection(history: history, pool: resources.headlinePool, language: language)
                }
                Hairline()
                // The two columns side by side (S-123): the machines take the height the meters and the host leave them.
                LowerColumns(leading: hostColumn, spacing: CardLayout.gap, grows: boardScrolls) {
                    // The meters and the host, each at its own height (S-119). Since S-120 the merge queues are not in this column.
                    LowerColumnLayout(height: nil, spacing: 12) {
                        // The other pools of places, each its own meter at the top of the column (S-119), above the host.
                        meters(resources)
                        Hairline()
                        host
                    }
                    .frame(width: hostColumn, alignment: .top)
                    tracks
                }
            }
            if let queues {
                // The merge queues across the card's foot under their own rule (S-120), one row per runner, the study's
                // 8 points under the columns. Command-2 focuses them in a wide window (S-71); a capture has no focus.
                RunnerRowsView(content: queues, language: language).padding(.top, RunnerRowsView.ruleGap).focusRegion(.queue)
            }
        }
        .slotKeys(headline: resources.headlinePool?.id)
        .environment(\.dismissSlotSelection, closeDetails)
    }
    /// Every pool of places but the numbered one, each its own aligned meter that opens its places (S-119). The headline is not
    /// theirs: it stays the numbered pool's alone.
    @ViewBuilder private func meters(_ resources: ResourceRowsContent) -> some View {
        ResourceMetersView(content: resources, waits: ResourceRows.waits(content.queues), history: content.history, language: language)
        // What a remote board says of the pools it did not wholly receive (S-128), under their meters.
        if let note = viewer?.metersNote { note }
    }
    /// The host under the meters: this Mac's own, or on a remote board (S-128) the Studio it reads, its jobs and its setup.
    @ViewBuilder private var host: some View {
        if let viewer { viewer.host } else { overview; machines }
    }
    /// Machines on the board (S-115): where a running Worker link's setup is one selection away. A card with no link has none.
    /// Since S-133 it is the host's last row, with no rule or heading of its own: "Machines & devices" beside it is the section's
    /// heading, and the two lines a heading and its rule took ran a linked Studio's merge queues off the foot of a 1024 × 768 window.
    @ViewBuilder private var machines: some View {
        #if os(macOS)
        if let link = content.link {
            MachinesEntry(link: link, language: language)
        }
        #endif
    }
    /// How the one screen sets its two regions (S-65): the pools and the merge queues beside each other where the card is
    /// wide, the queues under the pools where it is compact. Nil where the card draws no merge queues.
    enum Arrangement: Equatable { case sideBySide, stacked }
    static func arrangement(_ content: CardContent, layout: CardLayout) -> Arrangement? {
        guard content.destination == .overview, content.resources != nil, content.queues?.merge.isEmpty == false else { return nil }
        return layout.sizeClass == .compact ? .stacked : .sideBySide
    }
    /// Every machine's track, the Studio's first, as the "Machines & devices" section (S-123). A render gives the device rows what
    /// height is left: as many rows as fit it and the line that says how many were left out, so the footer stays in the picture.
    /// Each paired Worker's track went under the Studio's, parted by a hairline (S-50).
    /// Since S-126 no sidebar narrows the track at 1024 or 1100 points: the details are a sheet there, and a sidebar opens only where
    /// the board beside it keeps its full width for the row, so the devices are always drawn as rows (B-40).
    /// Since S-124 each linked Worker is a row in the same section, under the Studio's devices, whose line is solid only for the
    /// assignment its own link carries.
    /// Since S-125 each row opens its machine's detail, and the link's pairing requests and a link that could not open a port are rows
    /// too, each leading to the link's existing panel on this Mac.
    @ViewBuilder private var tracks: some View {
        // A remote board (S-128) receives no machine tracks yet (S-130): its section says so instead.
        if let viewer { viewer.machines } else { localTracks }
    }
    @ViewBuilder private var localTracks: some View {
        #if os(macOS)
        let all = MachineTrack.tracks(content).map(Self.belowTheRow)
        // Since S-123 the Studio's track is the board's "Machines & devices": the Studio's row, its numbered places as
        // segments, and each device beneath it as a row of its own that names the device's own claim.
        if let track = all.first(where: { $0.worker == nil }) {
            MachinesView(track: track, language: language, scrolling: scrolling,
                         simulatorWaitCount: track.branch.flatMap { Self.simulatorWaitCount(content.resources, devices: $0.devices) },
                         workers: all.filter { $0.worker != nil }, link: content.link?.link)
        }
        #endif
    }
    /// The Studio's track under the board's places (S-117): its numbered pool is the row above, and since S-119 every other pool
    /// of places is its meter under "Other resources", so the track draws its head, its allowances and its devices.
    static func belowTheRow(_ track: MachineTrack) -> MachineTrack {
        var track = track
        track.numberedAbove = track.worker == nil
        track.metersElsewhere = track.worker == nil
        return track
    }
    /// Both branches must speak about the same current host to place a simulator wait by its devices.
    static func simulatorWaitCount(_ resources: ResourceRowsContent?, devices: PhysicalDeviceContent) -> Int? {
        guard let resources, resources.state == "observed", !resources.lastKnown, let wait = resources.simulatorWait,
              devices.state == "observed", !devices.lastKnown, devices.host == wait.host,
              devices.claims == "available" else { return nil }
        return wait.count
    }

    /// What the host's state row says: the Studio's jobs, or the whole when they cannot be read (S-44).
    private var title: HostTitle { HostTitle(content) }
    /// The host's state in words: what is known, and the notes under it. The read-only note is one of them only while
    /// something shown calls for it (S-42).
    private var hostWords: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text(title.detailKey)).typeStyle(.body)
            ForEach(notes.hostLines, id: \.self) { key in
                Text(text(key)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            }
        }
    }
    /// The least width the host's words keep beside its state at the default text size. It grows with the text.
    static let hostWordsRoom: CGFloat = 160
    /// The host: its name, its state and its notes, drawn straight on the surface.
    private var overview: some View {
            VStack(alignment: .leading, spacing: 18) {
                // The Studio's jobs, unread, say so on the host's name line, small, with their age (S-44). Where the line has
                // no room for it, the state goes under the name rather than cut any word short.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        Label(text("Mac Studio"), systemImage: "desktopcomputer").typeStyle(.title)
                        Spacer()
                        if let jobs = SourceState.studio(content, language: language) {
                            SourceStateLabel(state: jobs, sectionKey: "freshness.source.studio", language: language)
                        }
                        Text(text("Controller")).foregroundStyle(Palette.secondaryText.color)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Label(text("Mac Studio"), systemImage: "desktopcomputer").typeStyle(.title)
                            Spacer()
                            Text(text("Controller")).foregroundStyle(Palette.secondaryText.color)
                        }
                        if let jobs = SourceState.studio(content, language: language) {
                            SourceStateLabel(state: jobs, sectionKey: "freshness.source.studio", language: language)
                        }
                    }
                }
                Hairline()
                // The state beside its words; where the text is too large for the words to keep a readable width beside
                // it, the state goes under them (S-36).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        Image(systemName: title.symbol).typeStyle(.title).accessibilityHidden(true)
                        hostWords.frame(minWidth: 0, idealWidth: TypeScale.scaled(Self.hostWordsRoom, size), alignment: .leading)
                        Spacer()
                        Text(text(title.statusKey)).typeStyle(.body)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: title.symbol).typeStyle(.title).accessibilityHidden(true)
                            hostWords
                        }
                        Text(text(title.statusKey)).typeStyle(.body)
                    }
                }.frame(minHeight: 48).foregroundStyle(title.role.color).accessibilityElement(children: .combine)
                if let count = content.jobCount {
                    Text(PreviewStrings.jobs(count, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
                // Lease labels are display data from the source, shown verbatim and never executed.
                if content.inspector == nil {
                    ForEach(Array(content.jobLabels.prefix(8).enumerated()), id: \.offset) { _, label in
                        Text(verbatim: label).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
                    }
                }
                // A Studio source that is not current says its age in its small state, under the host's name.
                if let age = FreshnessStrip.hostAge(content), SourceState.studio(content) == nil {
                    Text(PreviewStrings.age(age, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
                ForEach(content.serviceNotes, id: \.self) { key in
                    Text(text(key)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
            }
            // On the surface itself, with no card around it: where it is above the tracks, what parts it from them is a hairline (S-37).
            // Its sentences keep every line they need: a card too tall for its frame runs off the bottom, and no line of
            // the host's is given up to make room (S-36).
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The board's numbered places (S-117, D-52): the headline, "6 / 6 Studio build slots" with "At capacity" trailing where the
/// numbered pool is full, then its places as one row across the board in slot order, then the pool's own sentence, its
/// unconfirmed holders and its day, in secondary text. The headline counts the numbered pool alone over its discovered
/// capacity and is never a zero for what could not be read. The row's tiles say the same as the small tiles did; the
/// waiting stands under the row in words, never beside the last place: since S-118 as the waiting line, every resource
/// ticket in the owner's order, and then the pool's own sentence without its waiting.
/// The wide board's lower-left column (S-119): its parts top down, each at its own height, `spacing` apart, leading. A part
/// marked `TakesWhatIsLeft` is given what `height` leaves after the others (the merge queues were, until S-120 moved them). Where the others need more than
/// `height`, the column is as tall as they need and that part gets its least, so nothing above it is cut. With no `height` every
/// part is its own height.
/// The wide board's lower columns (S-123): the meters and the host at `leading` wide, the machines in what is left, and a sidebar
/// `trailing` wide where one is open, `spacing` apart and top-aligned. The machines are offered at least the height the meters and
/// the host take, so the device rows fill the room beside them rather than the share a stack would give an inflexible row.
/// Where the board scrolls as one (`grows`, S-134) the machines are offered no height: they draw every row at their own height and
/// the board scrolls to them, so their rows never scroll in place inside it.
struct LowerColumns: Layout {
    var leading: CGFloat
    var spacing: CGFloat
    var trailing: CGFloat? = nil
    var grows = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? leading + spacing + 400
        let frames = frames(width: width, height: proposal.height, subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, (subview, frame)) in zip(subviews, frames(width: bounds.width, height: bounds.height, subviews)).enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: frame.width, height: index == 0 || grows ? nil : bounds.height))
        }
    }
    private func frames(width: CGFloat, height: CGFloat?, _ subviews: Subviews) -> [CGRect] {
        guard let first = subviews.first else { return [] }
        let left = first.sizeThatFits(ProposedViewSize(width: leading, height: nil))
        let side = subviews.count > 2 ? trailing ?? 0 : 0
        let middle = max(0, width - leading - spacing - (subviews.count > 2 ? spacing + side : 0))
        let room: CGFloat? = grows ? nil : max(height ?? 0, left.height)
        var frames = [CGRect(x: 0, y: 0, width: leading, height: left.height)]
        if subviews.count > 1 {
            let size = subviews[1].sizeThatFits(ProposedViewSize(width: middle, height: room))
            frames.append(CGRect(x: leading + spacing, y: 0, width: middle, height: size.height))
        }
        if subviews.count > 2 {
            let size = subviews[2].sizeThatFits(ProposedViewSize(width: side, height: room))
            frames.append(CGRect(x: width - side, y: 0, width: side, height: size.height))
        }
        return frames + subviews.dropFirst(3).map { _ in CGRect(x: width, y: 0, width: 0, height: 0) }
    }
}

struct LowerColumnLayout: Layout {
    var height: CGFloat?
    var spacing: CGFloat = 12
    struct TakesWhatIsLeft: LayoutValueKey { static let defaultValue = false }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(width: proposal.width, subviews)
        let used = frames.last?.maxY ?? 0
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: max(height ?? 0, used))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: frame.height))
        }
    }
    private func frames(width: CGFloat?, _ subviews: Subviews) -> [CGRect] {
        let own = subviews.map { $0[TakesWhatIsLeft.self] ? nil : $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        let gaps = spacing * CGFloat(max(0, subviews.count - 1))
        let left = height.map { max(0, $0 - own.compactMap { $0?.height }.reduce(0, +) - gaps) }
        var y: CGFloat = 0
        return subviews.indices.map { index in
            let size = own[index] ?? subviews[index].sizeThatFits(ProposedViewSize(width: width, height: left))
            defer { y += size.height + spacing }
            return CGRect(x: 0, y: y, width: size.width, height: size.height)
        }
    }
}

struct BoardSlots: View {
    let resources: ResourceRowsContent
    var language = "en"
    var waits: [QueuesContent.Wait]? = nil
    var history: HoldHistory.Export? = nil
    /// The waiting line under the places (S-118). Nil draws none, as before S-118.
    var line: WaitingLine? = nil
    @Environment(\.poolChanges) private var changes
    @Environment(\.motionPoint) private var point
    /// The journey the window's own animation is showing, kept because the change that started it is gone at the next read, and
    /// how many it has started, each one step of the animated position, as a tile keeps its own travel (S-132).
    @State private var driven: BoardJourney?
    @State private var runs = 0
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    /// The room above and below the headline's line (STUDIO-BOARD.md: 11 points round each heading row).
    static let padding: CGFloat = 11
    static let titleKey = "board.slots.title"
    static let capacityKey = "board.slots.capacity"
    static let atCapacityKey = "board.slots.atCapacity"
    /// The headline's line height at the default text size: the numeral's line, less the room numerals leave empty.
    static let headlineHeight: CGFloat = 36
    /// The height the board's places take above the rest of the card, with the line of words under them: what a wide card's
    /// host column gives up (S-65's column ends where the window does).
    static func height(_ resources: ResourceRowsContent, width: CGFloat, size: DynamicTypeSize = .large) -> CGFloat {
        let count = resources.headlinePool.map { ResourceRowsContent.places($0).count } ?? 0
        let row = PlaceRow.rowHeight(count, width: width, size: size)
        return TypeScale.scaled(headlineHeight, size) + 2 * padding + row
            + (row > 0 ? WaitingLineView.height(size) + TypeScale.scaled(16, size) : 0)
    }

    var body: some View {
        let words = ResourceRows.headline(resources, language: language)
        let pool = resources.headlinePool
        // Only a line drawn shows a journey: without one, an admitted place fills on its own.
        let journey = line == nil ? nil : BoardJourney.make(changes, pool: pool, language: language)
        let moving = driven ?? journey
        VStack(alignment: .leading, spacing: 0) {
            SlotsHeadline(resources: resources, words: words, language: language).padding(.vertical, Self.padding)
            if let pool {
                let tiles = SlotTile.contents(pool, waits: waits, language: language)
                // No strip under a tile: the activity chart's By slot draws each place's day on one time axis (S-122).
                PlaceRowView(tiles: tiles,
                             helps: SlotTile.helps(pool, reason: ResourceRows.unreadReason(resources, pool, language: language), language: language),
                             language: language)
                    // The places lose their colour as their source ages (S-60), as every pool's do.
                    .grayscale(1 - ResourceRows.saturation(resources)).opacity(ResourceRows.emphasis(resources))
                // Directly under the places, every ticket that waits (S-118); the pool's own sentence follows it. While an admitted
                // ticket travels to its place it is the line before, with that ticket's room empty (S-132).
                if let line {
                    BoardWaitingLine(now: line, journey: moving, given: point.progress, target: runs, position: Double(runs), language: language)
                }
                details(pool, words).padding(.top, line == nil ? Self.padding : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The admitted tickets on their way, over the places and the line, from where each entry stood to its place (S-132).
        .overlayPreferenceValue(BoardCells.self) { anchors in
            GeometryReader { proxy in
                BoardTravel(journey: moving, cells: anchors.mapValues { proxy[$0] }, given: point.progress, target: runs,
                            position: Double(runs), language: language)
            }
        }
        .onChange(of: journey) { old, new in
            // As a tile's travel: it starts when a new journey appears, never when it goes or a reading is delivered again.
            guard let new, new != old else { return }
            driven = new
            withAnimation(.linear(duration: SlotTile.travelSeconds)) { runs += 1 }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text(Self.titleKey))
    }
    /// Under the row, in secondary text: who waits and where the capacity comes from and the holders nothing confirms, each as
    /// the pool's own line said them. Under the waiting line (S-118) who waits is that line's. Then the pool's day (S-53), until
    /// the history covers some of it: from then the activity chart under the board states the figures over its range (S-121).
    private func details(_ pool: ResourceRowsContent.Pool, _ words: ResourceRows.HeadlineWords) -> some View {
        let line = ([ResourceRows.headlineLine(pool, ResourceRows.HeadlineWords(figure: words.figure, unknown: nil, lastKnown: nil,
                                                                                unconfirmed: nil, spoken: words.spoken),
                                               waits: self.line == nil, language: language)]
                    + [words.unconfirmed]
                    + (ActivityChart.shows(history, pool: pool) ? [] : ResourceRows.figures(history, pool: pool, language: language)?.lines ?? []))
            .compactMap { $0 }.filter { !$0.isEmpty }
        return Text(verbatim: line.joined(separator: " · ")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The numbered pool's headline (S-117): "6 / 6  Studio build slots ... At capacity". A figure kept from an earlier read is drawn
/// in the stale role with its mark; with no figure the unknown words stand where it was, in body text with their symbol. The
/// compact meter (S-127) draws the same line under its own shorter title.
struct SlotsHeadline: View {
    let resources: ResourceRowsContent
    let words: ResourceRows.HeadlineWords
    var language = "en"
    /// The title after the figure: the board's "Studio build slots", or the compact meter's "Build slots".
    var titleKey = BoardSlots.titleKey
    @Environment(\.poolChanges) private var changes
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    /// The iPad's board, which scrolls (S-131): where the headline's one line does not fit a narrow window or the largest text, its
    /// parts go one under another, each whole. A Mac window never sets it.
    @Environment(\.boardGrows) private var grows
    var body: some View {
        Group {
            if grows {
                ViewThatFits(in: .horizontal) {
                    line
                    VStack(alignment: .leading, spacing: 6) {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 12) { figure; title }
                            VStack(alignment: .leading, spacing: 6) { figure; wrappingTitle }
                        }
                        if let unknown = words.unknown {
                            Label(unknown, systemImage: ResourceRows.unknownSymbol).typeStyle(.body).foregroundStyle(ResourceRows.unreadRole(resources).color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let lastKnown = words.lastKnown {
                            Label(lastKnown, systemImage: ResourceRows.lastKnownSymbol).typeStyle(.body).foregroundStyle(Palette.stale.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if ResourceRows.atCapacity(resources) {
                            Text(text(BoardSlots.atCapacityKey)).typeStyle(.name).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                line
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([words.spoken] + (ResourceRows.atCapacity(resources) ? [text(BoardSlots.atCapacityKey)] : [])).joined(separator: ", "))
    }
    /// The headline on one line, as every Mac window draws it.
    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            figure
            title
            if let unknown = words.unknown {
                Label(unknown, systemImage: ResourceRows.unknownSymbol).typeStyle(.body).foregroundStyle(ResourceRows.unreadRole(resources).color)
                    .lineLimit(1)
            }
            if let lastKnown = words.lastKnown {
                Label(lastKnown, systemImage: ResourceRows.lastKnownSymbol).typeStyle(.body).foregroundStyle(Palette.stale.color).lineLimit(1)
            }
            Spacer(minLength: 12)
            CapacityWord(text: text(BoardSlots.atCapacityKey), now: ResourceRows.atCapacity(resources),
                         before: ResourceRows.wasAtCapacity(resources, changes: changes))
        }
    }
    /// "4 / 6": the places held, then the capacity, where the figure is known.
    @ViewBuilder private var figure: some View {
        let headline = resources.headline
        if words.figure != nil, let occupied = headline.occupied, let capacity = headline.capacity {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                RollingCount(old: ResourceRows.previousOccupied(resources, changes: changes).map { String($0) }, new: String(occupied))
                    .tracking(-2).typeStyle(.numeral).lineLimit(1).fixedSize()
                    .foregroundStyle((resources.lastKnown ? Palette.stale : Palette.text).color)
                Text(String(format: text(BoardSlots.capacityKey), locale: Locale(identifier: language), capacity))
                    .fontWeight(.regular).tracking(-2).typeStyle(.numeral).lineLimit(1).fixedSize()
                    .foregroundStyle(Palette.capacityText.color)
            }
            // Numerals leave the top and bottom of a line of this size empty: the row takes back four points of each.
            .padding(.vertical, -4)
        }
    }
    private var title: some View {
        Text(text(titleKey)).tracking(-0.35).typeStyle(.title).lineLimit(1).fixedSize()
    }
    /// The title on as many lines as it takes: the iPad's narrow window at the largest text.
    private var wrappingTitle: some View {
        Text(text(titleKey)).tracking(-0.35).typeStyle(.title).fixedSize(horizontal: false, vertical: true)
    }
}

/// "At capacity" beside the headline (S-117), which comes and goes with the count it says (S-132): where the count rolls across the
/// capacity, the word fades in as the new count rolls in, or out as the old one rolls away, so no frame says "At capacity" beside a
/// count that is not. With no roll it is there or not, as read.
struct CapacityWord: View {
    let text: String
    let now: Bool
    /// Whether the reading before was at capacity, where the count changed between the two; nil where it did not.
    let before: Bool?
    @Environment(\.motionPoint) private var point
    @State private var runs = 0
    @State private var from: Bool?
    var body: some View {
        CapacityWordFace(text: text, now: now, before: from ?? before, given: point.progress, target: runs, position: Double(runs))
            .onChange(of: now) {
                guard let before, before != now else { return }
                from = before
                withAnimation(.linear(duration: SlotTile.travelSeconds)) { runs += 1 }
            }
    }
    /// How strongly the word is drawn at a point of the count's roll: as the new count's digits are (`RollingNumeral.frame`).
    static func opacity(now: Bool, before: Bool?, progress: Double) -> Double {
        let done = min(1, max(0, progress))
        guard let before, before != now else { return now ? 1 : 0 }
        return now ? done : 1 - done
    }
}
struct CapacityWordFace: View, Animatable {
    let text: String
    let now: Bool
    let before: Bool?
    let given: Double
    let target: Int
    var position: Double
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }
    var body: some View {
        let shown = CapacityWord.opacity(now: now, before: before, progress: SlotTile.progress(given: given, position: position, target: target))
        if shown > 0 {
            Text(text).typeStyle(.name).lineLimit(1).fixedSize().opacity(shown)
        }
    }
}

/// The board's waiting line (S-118, STUDIO-BOARD.md § Work): directly under the places, on one line, "6 waiting" in the
/// text role and semibold, then each ticket's title (its label's project, B-39, or its name) in the text role with its pool where it is reserved and its wait age in
/// the secondary role, 12 points apart. As many entries as the width holds are drawn, in the owner's order, and the rest
/// fold into "+2 more", which opens the full list with each ticket's position and reason. An empty, unrecorded, unread or
/// kept line is its heading alone, in its own words and role.
struct WaitingLineView: View {
    let line: WaitingLine
    var language = "en"
    /// The entries whose room is left empty while they travel to their places (S-132). They are still spoken.
    var hidden: Set<String> = []
    @Environment(\.dynamicTypeSize) private var size
    @State private var listShown = false
    /// The line's least height at the default text size, its words centred in it (the study's 40-point waiting line).
    static let minimumHeight: CGFloat = 40
    /// The room between the heading and each entry, and between entries.
    static let spacing: CGFloat = 12
    /// The room between a ticket's name and what follows it.
    static let ageGap: CGFloat = 6
    /// The most entries the line tries to draw before it folds the rest, however wide the window.
    static let mostEntries = 12
    /// The line's height at a text size: what the board gives it under the places.
    static func height(_ size: DynamicTypeSize = .large) -> CGFloat { TypeScale.scaled(minimumHeight, size) }
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        // The most entries that fit on the line: every one first, then one fewer each time, down to the heading and the fold.
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: min(line.entries.count, Self.mostEntries), through: 0, by: -1)), id: \.self) { shown in
                words(shown)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.height(size), alignment: .leading)
        .popover(isPresented: $listShown, arrowEdge: .bottom) {
            ScrollView { WaitingListView(line: line, language: language) }.frame(width: WaitingListView.width).frame(maxHeight: WaitingListView.mostHeight)
        }
    }
    private func words(_ shown: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
            Text(verbatim: line.heading).fontWeight(line.state == .waiting ? .semibold : .regular).typeStyle(.body)
                .foregroundStyle(line.headingRole.color)
            ForEach(line.entries.prefix(shown)) { entry in
                WaitingEntryWords(entry: entry, lastKnown: line.state == .lastKnown, language: language)
                    .opacity(hidden.contains(entry.id) ? 0 : 1)
                    // Where it stands, for its journey to the place it was admitted to (S-132).
                    .anchorPreference(key: BoardCells.self, value: .bounds) { [BoardCells.ticket(entry.id): $0] }
                // Resting on a ticket shows its position and reason, as the full list does.
                .help(([entry.title] + entry.names + entry.detail).joined(separator: "\n"))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(entry.spoken)
                .accessibilityHint(entry.detail.joined(separator: ", "))
            }
            if let more = line.more(showing: shown, language: language) {
                Button { listShown = true } label: {
                    Text(verbatim: more).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
                .buttonStyle(.plain)
                .anchorPreference(key: BoardCells.self, value: .bounds) { [BoardCells.fold: $0] }
                .accessibilityLabel(line.moreSpoken(language: language))
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// One ticket's words on the waiting line (S-118): the unsure mark where its owner cannot say it waits, its title in the text role
/// (stale where the line is kept), then its reserved pool and its age in the secondary role. What travels to a place is these words.
struct WaitingEntryWords: View {
    let entry: WaitingLine.Entry
    var lastKnown = false
    var language = "en"
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: WaitingLineView.ageGap) {
            if entry.unsure { Image(systemName: SlotTile.unsureTicketSymbol).accessibilityHidden(true) }
            Text(verbatim: entry.title).foregroundStyle((lastKnown ? Palette.stale : Palette.text).color)
            ForEach([entry.pool, entry.age].compactMap { $0 }, id: \.self) { part in
                Text(verbatim: part).foregroundStyle(Palette.secondaryText.color)
            }
        }
        .typeStyle(.body)
    }
}

/// Every ticket on the waiting line (S-118), as its fold opens it: each in the owner's order with its pool and wait age,
/// then its position and its reason, a reason the owner does not record said to be not recorded. The popover scrolls it.
struct WaitingListView: View {
    let line: WaitingLine
    var language = "en"
    static let width: CGFloat = 360
    /// The tallest the popover grows before it scrolls.
    static let mostHeight: CGFloat = 420
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: PreviewStrings.text(WaitingLine.listTitleKey, language: language)).typeStyle(.name)
            Text(verbatim: line.heading).typeStyle(.body).foregroundStyle(line.headingRole.color)
            ForEach(line.entries) { entry in
                Hairline()
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: ([entry.title] + [entry.pool, entry.age].compactMap { $0 }).joined(separator: " · ")).typeStyle(.body)
                    // A labelled ticket's whole label and its ticket name, which the line itself leaves out (B-39).
                    if !entry.names.isEmpty {
                        Text(verbatim: entry.names.joined(separator: " · ")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                    }
                    ForEach(entry.detail, id: \.self) { part in
                        Text(verbatim: part).typeStyle(.body)
                            .foregroundStyle((entry.unsure && part == entry.reason ? Palette.attention : Palette.secondaryText).color)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .frame(width: Self.width, alignment: .leading)
    }
}

// MARK: - Runner summaries below the board (S-120)

/// One Lockkeeper runner as a single row at the foot of the board (S-120, STUDIO-BOARD.md § Work): its name, what its batch is
/// doing in the runner's own words, the gate's observed elapsed time, the numbered slot the gate holds, and how many members
/// wait and are held. A runner whose last batch went red has a second row of its own, naming that batch, so a previous failure
/// is never read as the current batch. Both rows open the runner's whole detail: its batch, waiting and held members, what
/// needs action, its prose lane and the last red batch's failing tests.
///
/// Each fact is shown only where the runner supplied it: no stage without a batch, no elapsed time without a gate, no slot the
/// pools did not tie to this runner's batch (S-82). Nothing is worked out from a branch or a project name. A runner that could
/// not be read says why, in the attention role, and counts nothing. The stage is the runner's word, so a gate running or a
/// check passing never reads as landed. A resource ticket is a build waiting for a place, never a member, and is not counted.
struct RunnerSummary: Equatable, Identifiable {
    struct Failure: Equatable {
        /// "Last check failed".
        let words: String
        /// The failed batch and how long ago, "batch-0 · 5 min ago".
        let detail: String
        let spoken: String
    }
    /// The runner's configured key.
    let id: String
    let name: String
    /// The batch's stage in the runner's own word, else what is known of the runner: never empty.
    let phase: String
    let phaseRole: Palette
    let elapsed: String?
    /// The numbered places the gate holds, "Slot 03".
    let slot: String?
    /// How many members need action, in the attention role.
    let attention: String?
    /// "2 waiting · 1 held", nil where none wait and none are held or the runner published neither.
    let members: String?
    /// The stale mark of a runner shown from its last word.
    let stale: String?
    let failure: Failure?
    let spoken: String

    static let runningKey = "board.runners.running"
    static let idleKey = "board.runners.idle"
    static let noBatchKey = "board.runners.noBatch"
    static let lastKnownKey = "board.runners.lastKnown"
    static let slotKey = "board.runners.slot"
    static let waitingKey = "board.runners.waiting"
    static let heldKey = "board.runners.held"
    static let failedKey = "board.runners.failed"
    static let seeFailureKey = "board.runners.seeFailure"
    static let openKey = "board.runners.open"
    static let pluralKeys: Set<String> = [runningKey, waitingKey, heldKey]
    /// Every catalog key the rows read of their own. The section's title and the words the detail shares are the queues'.
    static let keys = [runningKey, idleKey, noBatchKey, lastKnownKey, slotKey, waitingKey, heldKey, failedKey, seeFailureKey, openKey]

    init(_ queue: QueuesContent.MergeQueue, language: String = "en") {
        let text = { PreviewStrings.text($0, language: language) }
        id = queue.owner
        name = QueuesView.ownerName(queue.owner)
        let read = queue.state == "observed" || queue.lastKnown
        var elapsed: String?
        var slot: String?
        if !read {
            phase = QueuesView.reason(queue.reason ?? "adapterFailed", language: language)
            phaseRole = .attention
        } else if let batch = queue.batch {
            phaseRole = queue.lastKnown ? .stale : .text
            if let gate = batch.gate {
                phase = gate.stage
                elapsed = ResourceText.running(gate.seconds(publicationAge: queue.lastKnown ? nil : queue.ageSeconds), language: language)
                let numbers = (queue.heldPlaces ?? []).compactMap(SlotName.ordinal).map(PlaceRow.number)
                if !numbers.isEmpty { slot = ResourceText.named(Self.slotKey, numbers.joined(separator: ", "), language: language) }
            } else {
                phase = text("queues.batch.notGating")
            }
        } else if let word = queue.runnerState {
            phaseRole = queue.lastKnown ? .stale : word == "running" ? .text : .secondaryText
            // A running runner with no batch: idle where it lists no member, else members and no batch. Any other word is its own.
            phase = word != "running" ? word : text(queue.items.isEmpty ? Self.idleKey : Self.noBatchKey)
        } else {
            phase = text("queues.runner.unknown")
            phaseRole = .secondaryText
        }
        self.elapsed = elapsed
        self.slot = slot
        attention = read ? QueuesView.attentionCount(queue, language: language) : nil
        let rows = queue.rows
        var counts: [String] = []
        if read, queue.waiting != nil, !rows.waiting.isEmpty { counts.append(ResourceText.count(Self.waitingKey, rows.waiting.count, language: language)) }
        if read, queue.held != nil, !rows.held.isEmpty { counts.append(ResourceText.count(Self.heldKey, rows.held.count, language: language)) }
        members = counts.isEmpty ? nil : counts.joined(separator: " · ")
        stale = QueuesView.staleMark(queue, language: language)
        failure = read ? queue.lastRed.map { red in
            let age = queue.lastRedAgeSeconds.map { ResourceText.named("queues.red.age", ResourceText.age($0, language: language), language: language) }
            let lines = QueuesView.lastRedLines(queue, language: language)
            return Failure(words: text(Self.failedKey), detail: ([red.batch] + [age].compactMap { $0 }).joined(separator: " · "),
                           spoken: ([QueuesView.ownerName(queue.owner), text(Self.failedKey)] + (lines?.spoken ?? [])).joined(separator: ", "))
        } : nil
        spoken = ([name] + [stale, phase, elapsed, slot, attention, members].compactMap { $0 }).joined(separator: ", ")
    }

    /// Every runner, in the order the queues are configured.
    static func summaries(_ content: QueuesContent, language: String = "en") -> [RunnerSummary] {
        content.merge.map { RunnerSummary($0, language: language) }
    }
    /// What the section's heading says at its trailing edge where the queue source was read: how many gates are running, else
    /// "Idle", or "Last known" where every runner shown is its last word. Nil where no runner could be read now or kept.
    static func heading(_ content: QueuesContent, language: String = "en") -> (text: String, role: Palette)? {
        let current = content.merge.filter { $0.state == "observed" && !$0.lastKnown }
        guard !current.isEmpty else {
            return content.merge.contains(where: \.lastKnown) ? (PreviewStrings.text(lastKnownKey, language: language), .stale) : nil
        }
        let gating = current.filter { $0.batch?.gate != nil }.count
        return gating > 0 ? (ResourceText.count(runningKey, gating, language: language), .secondaryText)
                          : (PreviewStrings.text(idleKey, language: language), .secondaryText)
    }
}

/// The merge queues at the foot of the board (S-120): a ruled section across the card's whole width, "Merge queues" with how
/// many gates run at its trailing edge, then one 26-point row per runner in configured order and, under a runner whose last
/// batch went red, that failure's own row. The pools' columns stand above it; it takes no column of theirs.
struct RunnerRowsView: View {
    let content: QueuesContent
    var language = "en"
    /// Whether the section draws its own rule above its heading, as it does on the board.
    var ruled = true
    @Environment(\.dynamicTypeSize) private var size
    /// The study's spacing at 1024 × 768: 8 points from the columns to the rule, 11 from the rule to the heading, 10 under the
    /// heading (the study's 11 less the point its 17-point line is taller than ours), and rows 26 tall.
    static let ruleGap: CGFloat = 8
    static let headingTop: CGFloat = 11
    static let headingBottom: CGFloat = 10
    static let rowHeight: CGFloat = 26
    /// The study's columns: the runner's name, then its phase, each at least this wide, 24 points apart.
    static let nameWidth: CGFloat = 145
    static let phaseWidth: CGFloat = 155
    static let gap: CGFloat = 24
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if ruled {
                Hairline().padding(.bottom, TypeScale.scaled(Self.headingTop, size))
            }
            SectionHeading(title: text(MergeQueueColumn.titleKey), fixedTitle: true) {
                // The source that could not be read is named once, here (S-44); else how many gates run.
                if let state = SourceState.merge(content, language: language) {
                    SourceStateLabel(state: state, sectionKey: MergeQueueColumn.titleKey, language: language)
                } else if let heading = RunnerSummary.heading(content, language: language) {
                    Text(verbatim: heading.text).typeStyle(.body).foregroundStyle(heading.role.color).lineLimit(1)
                }
            }
            .padding(.bottom, TypeScale.scaled(Self.headingBottom, size))
            ForEach(content.merge) { queue in
                let summary = RunnerSummary(queue, language: language)
                RunnerRow(summary: summary, queue: queue, language: language)
                if summary.failure != nil {
                    RunnerRow(summary: summary, queue: queue, language: language, failureRow: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text(MergeQueueColumn.titleKey))
    }
}

/// A runner's row, or the row of its last failure: a button that opens the runner's detail beside it. Where the width cannot
/// hold the study's one line, the facts after the phase go to a second line; none is dropped.
struct RunnerRow: View {
    let summary: RunnerSummary
    let queue: QueuesContent.MergeQueue
    var language = "en"
    var failureRow = false
    @Environment(\.dynamicTypeSize) private var size
    @State private var open = false
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        Button { open = true } label: {
            // The study's one line where it fits; else the name, phase and trailing facts above the rest; else every fact on a
            // line of its own, each cut to the width rather than any dropped.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: RunnerRowsView.gap) {
                    lead
                    ForEach(facts, id: \.self) { fact in Text(verbatim: fact).foregroundStyle(Palette.secondaryText.color) }
                    Spacer(minLength: 8)
                    HStack(alignment: .firstTextBaseline, spacing: 8) { trail; chevron }.fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        lead
                        Spacer(minLength: 8)
                        HStack(alignment: .firstTextBaseline, spacing: 8) { trail; chevron }.fixedSize()
                    }
                    if !facts.isEmpty { Text(verbatim: facts.joined(separator: " · ")).foregroundStyle(Palette.secondaryText.color) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { name; Spacer(minLength: 8); chevron }
                    phase
                    if !facts.isEmpty { Text(verbatim: facts.joined(separator: " · ")).foregroundStyle(Palette.secondaryText.color) }
                    trail
                }
            }
            .typeStyle(.body)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(RunnerRowsView.rowHeight, size), alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(spoken)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint(text(RunnerSummary.openKey))
        .accessibilityAddTraits(.isButton)
        .popover(isPresented: $open, arrowEdge: .top) {
            ScrollView { RunnerDetailView(queue: queue, language: language) }.frame(maxHeight: RunnerDetailView.mostHeight)
        }
    }
    private var spoken: String { failureRow ? summary.failure?.spoken ?? summary.spoken : summary.spoken }
    private var name: some View {
        Text(verbatim: summary.name).fontWeight(.semibold).foregroundStyle((failureRow ? Palette.attention : Palette.text).color)
    }
    private var phase: some View {
        Text(verbatim: failureRow ? summary.failure?.words ?? "" : summary.phase)
            .foregroundStyle((failureRow ? Palette.attention : summary.phaseRole).color)
    }
    /// The name and the phase, each in its column.
    private var lead: some View {
        HStack(alignment: .firstTextBaseline, spacing: RunnerRowsView.gap) {
            name.frame(minWidth: TypeScale.scaled(RunnerRowsView.nameWidth, size), alignment: .leading)
            phase.frame(minWidth: TypeScale.scaled(RunnerRowsView.phaseWidth, size), alignment: .leading)
        }
        .fixedSize()
    }
    /// What follows the phase in the secondary role: the elapsed time and the slot, or the failed batch and its age.
    private var facts: [String] {
        failureRow ? [summary.failure?.detail].compactMap { $0 } : [summary.elapsed, summary.slot].compactMap { $0 }
    }
    /// The trailing facts: the stale mark, what needs action and the members, or the way to the failure.
    @ViewBuilder private var trail: some View {
        if failureRow {
            Text(verbatim: text(RunnerSummary.seeFailureKey)).foregroundStyle(Palette.attention.color)
        } else {
            if let stale = summary.stale {
                Label(stale, systemImage: QueuesView.staleSymbol).foregroundStyle(Palette.stale.color)
            }
            if let attention = summary.attention {
                Label(attention, systemImage: QueuesView.attentionSymbol).foregroundStyle(Palette.attention.color)
            }
            if let members = summary.members { Text(verbatim: members) }
        }
    }
    private var chevron: some View {
        Image(systemName: "chevron.right").imageScale(.small)
            .foregroundStyle((failureRow ? Palette.attention : Palette.secondaryText).color).accessibilityHidden(true)
    }
}

/// What a runner's row opens (S-120): the runner's whole detail as the queues have always drawn it, its state, batch, gate and
/// slots, prose lane, last red batch with its failing tests and the member it rejected, and every member, the waiting in their
/// published places and the held with what each is held behind.
struct RunnerDetailView: View {
    let queue: QueuesContent.MergeQueue
    var language = "en"
    static let width: CGFloat = 440
    /// The tallest the popover grows before it scrolls.
    static let mostHeight: CGFloat = 520
    var body: some View {
        MergeQueueRows(queues: [queue], language: language, scrolling: true, limits: [queue.branchCount], moreKey: MergeQueueColumn.moreKey)
            .padding(16)
            .frame(width: Self.width, alignment: .leading)
            .foregroundStyle(Palette.text.color)
            .background(Palette.surface.color)
    }
}

/// The board's header (S-116, D-52): the mark and the name, the one Studio the window shows, its connection and Compact.
/// The window and a render draw it from this one value, so they cannot disagree. It names no view and carries no source's
/// age: a source that fails says so once, at its own section (`SourceState`). A fixture or a replay says it is one where the
/// connection would be ("Fixture preview", "Freshness replay"), so nothing that is not live is ever called live.
struct CardHeader: Equatable {
    static let nameKey = "Signalbox"
    /// The Studio the window shows: this Mac, by its catalog name.
    static let studioKey = "Mac Studio"
    static let compactKey = "board.header.compact", expandKey = "board.header.expand"
    static let sourcesKey = "board.header.sources"
    /// What the header says of the connection.
    enum Connection: Equatable {
        /// The service answers and at least one source is current: a dot and "Live".
        case live
        /// The service answers and no source is current: the Studio is offline.
        case offline
        /// The first answer has not come yet.
        case connecting
        /// The service could not be reached or set up.
        case setup
        /// Not a live service at all: the fixture's or replay's own label, said as it always was.
        case label(String)
        var key: String {
            switch self {
            case .live: "board.header.live"
            case .offline: "board.header.offline"
            case .connecting: "board.header.connecting"
            case .setup: "board.header.setup"
            case .label(let key): key
            }
        }
    }
    let connection: Connection
    /// The sources the service says are not current. Each is named at its own section; the header only counts them, and
    /// only aloud.
    let failing: Int
    /// The Studio a remote board reads (S-128), by the name its viewer was configured with. Nil for this Mac's own board.
    var studio: String? = nil
    init(_ content: CardContent) {
        connection = Self.connection(content)
        failing = SourceState.failing(content).count
    }
    /// A remote board's header (S-128): the configured Studio and its connection as the viewer's one session left it.
    init(connection: Connection, failing: Int, studio: String) {
        self.connection = connection; self.failing = failing; self.studio = studio
    }
    /// The Studio's name as it is drawn: the configured one on a remote board, else this Mac's catalog name.
    func studioName(language: String = "en") -> String { studio ?? PreviewStrings.text(Self.studioKey, language: language) }
    static func connection(_ content: CardContent) -> Connection {
        guard content.headerKey == ServiceHeader.key else { return .label(content.headerKey) }
        if content.statusKey == "Setup needed" { return .setup }
        if content.detailKey == "service.connecting" { return .connecting }
        if let ages = content.freshness, !ages.isEmpty, ages.allSatisfy({ $0.state != SourceAge.current }) { return .offline }
        return .live
    }
    var connectionKey: String { connection.key }
    /// The service could not be reached, or nothing it reads is current: the words are in the caution role (D-52). A failure
    /// at a section keeps the attention role there.
    var reportsProblem: Bool { connection == .setup || connection == .offline }
    var connectionRole: Palette { reportsProblem ? .caution : .secondaryText }
    /// The name, the Studio and the connection, in the order they are drawn.
    func words(language: String = "en") -> [String] {
        [PreviewStrings.text(Self.nameKey, language: language), studioName(language: language), PreviewStrings.text(connectionKey, language: language)]
    }
    /// The header as it is heard: "Signalbox, Mac Studio, Live", and how many sources are not current where any are not.
    func spoken(language: String = "en") -> String {
        (words(language: language) + (failing > 0 ? [ResourceText.count(Self.sourcesKey, failing, language: language)] : []))
            .joined(separator: ", ")
    }
    /// The yellow mark (D-52): three rails, each with its knob, drawn in the held role on the surface.
    struct Mark: View {
        static let side: CGFloat = 21
        var body: some View {
            Canvas { context, area in
                let unit = area.width / 24
                for (row, knob) in [(5.0, 16.0), (12.0, 8.0), (19.0, 16.0)] {
                    var rail = Path()
                    rail.move(to: CGPoint(x: 3 * unit, y: row * unit)); rail.addLine(to: CGPoint(x: 21 * unit, y: row * unit))
                    context.stroke(rail, with: .color(Palette.held.color), style: StrokeStyle(lineWidth: 3 * unit, lineCap: .round))
                    let circle = Path(ellipseIn: CGRect(x: (knob - 3) * unit, y: (row - 3) * unit, width: 6 * unit, height: 6 * unit))
                    context.fill(circle, with: .color(Palette.held.color))
                    context.stroke(circle, with: .color(Palette.surface.color), lineWidth: unit)
                }
            }
            .frame(width: Self.side, height: Self.side)
            .accessibilityHidden(true)
        }
    }
}
/// The service's own header label, which the board header reads as a live connection rather than a label to repeat.
enum ServiceHeader { static let key = "Background service" }

/// The board's one header row (S-116): the mark and the name leading; the Studio, its connection and Compact trailing; a
/// hairline under it. The window draws it under the native titlebar's traffic lights, on the same surface, and a render
/// draws it at its top. Compact draws the mark, the Studio and Expand. No gear, view title, notes control or tick strip.
struct BoardHeader: View {
    let header: CardHeader
    var language = "en"
    /// The compact window's header: no wordmark and no connection, and Expand in place of Compact.
    var compact = false
    /// The row's height and the room under it before the card's content.
    static let height: CGFloat = 48, gap: CGFloat = 8
    /// Where the card's content starts below the top: unchanged from the slim line it replaces.
    static var contentTop: CGFloat { height + gap }
    /// The room between the mark and the name, and between the trailing items (D-52's 12-point header gap).
    static let markGap: CGFloat = 12, spacing: CGFloat = 12
    /// The Compact button's own room round its label, as the board's other plain buttons have.
    static let buttonPadding = EdgeInsets(top: 6, leading: 9, bottom: 6, trailing: 9)
    @Environment(\.compactToggle) private var toggle
    #if os(macOS)
    @Environment(\.boardAttention) private var attention
    #endif
    /// The iPad's board, which scrolls (S-131): where the header's one line does not fit a narrow window or the largest text, the
    /// Studio and its connection go under the wordmark, each whole. A Mac window never sets it, so its header is the one line.
    @Environment(\.boardGrows) private var grows
    @Environment(\.dynamicTypeSize) private var size
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    var body: some View {
        if grows {
            ViewThatFits(in: .horizontal) {
                line
                VStack(alignment: .leading, spacing: 6) {
                    wordmark
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: Self.spacing) { studio; if !compact { connection } }
                        VStack(alignment: .leading, spacing: 4) { studio; if !compact { connection } }
                    }
                }
                .padding(.horizontal, CardLayout.margin).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(Self.height, size), alignment: .leading)
                .overlay(alignment: .bottom) { Hairline().padding(.horizontal, CardLayout.margin) }
                .typeStyle(.body)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(header.spoken(language: language))
            }
        } else {
            line
        }
    }
    /// The mark and the wordmark.
    private var wordmark: some View {
        HStack(spacing: Self.markGap) {
            CardHeader.Mark()
            // The wordmark: the title style, bold and drawn tight, as the board's study has it.
            if !compact { Text(text(CardHeader.nameKey)).fontWeight(.bold).tracking(-0.5).typeStyle(.title).lineLimit(1).fixedSize() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text(CardHeader.nameKey))
    }
    /// The Studio's name in the names' 15-point semibold tier (S-117).
    private var studio: some View {
        Text(verbatim: header.studioName(language: language)).typeStyle(.name).lineLimit(1).fixedSize()
    }
    /// The header's one line, as every Mac window draws it.
    private var line: some View {
        HStack(alignment: .center, spacing: Self.spacing) {
            wordmark
            Spacer(minLength: 12)
            #if os(macOS)
            // While notices are not delivered, what needs action marks the header too (S-73).
            if let attention { AttentionMark(model: attention).typeStyle(.body).lineLimit(1).fixedSize() }
            #endif
            // The Studio's name, between the wordmark and the secondary words.
            studio
            if !compact { connection }
            // Compact is a Mac window's (S-69). The iPad's board has no window buttons (S-131): it draws none.
            #if os(macOS)
            Button { toggle?() } label: {
                Label(text(compact ? CardHeader.expandKey : CardHeader.compactKey), systemImage: compact ? CompactCommand.expandSymbol : CompactCommand.symbol)
                    .lineLimit(1).fixedSize()
                    .padding(Self.buttonPadding)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.text.color)
            .help(text(compact ? CardHeader.expandKey : CardHeader.compactKey))
            #endif
        }
        .typeStyle(.body)
        .padding(.horizontal, CardLayout.margin)
        .frame(height: Self.height)
        .overlay(alignment: .bottom) { Hairline().padding(.horizontal, CardLayout.margin) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(header.spoken(language: language))
    }
    /// "● Live", or the connection's words in their role, with no dot where nothing is live.
    @ViewBuilder private var connection: some View {
        HStack(spacing: 6) {
            if header.connection == .live { Circle().fill(Palette.live.color).frame(width: 7, height: 7).accessibilityHidden(true) }
            Text(text(header.connectionKey)).foregroundStyle(header.connectionRole.color).lineLimit(1).fixedSize()
        }
    }
}
/// What a remote board draws in place of this Mac's own parts (S-128): the header naming the Studio it reads, the host block
/// under the meters (the Studio, its jobs and results, the viewer's setup), the machines section it does not yet receive, and a
/// note under the meters where the other pools were not wholly sent. The rest of the board is the Studio's own sections.
struct BoardViewer {
    let header: CardHeader
    let host: AnyView
    let machines: AnyView
    var metersNote: AnyView? = nil
}
private struct BoardViewerKey: EnvironmentKey { static let defaultValue: BoardViewer? = nil }
extension EnvironmentValues {
    /// The remote board's parts (S-128). Nil on the Studio's own board.
    var boardViewer: BoardViewer? {
        get { self[BoardViewerKey.self] }
        set { self[BoardViewerKey.self] = newValue }
    }
}
private struct CompactToggleKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues {
    /// What the header's Compact / Expand button does: the window's compact mode. A render sets none, so it is drawn and
    /// does nothing.
    var compactToggle: (() -> Void)? {
        get { self[CompactToggleKey.self] }
        set { self[CompactToggleKey.self] = newValue }
    }
}
#if os(macOS)
private struct BoardAttentionKey: EnvironmentKey { static let defaultValue: AttentionModel? = nil }
extension EnvironmentValues {
    /// The notices whose mark the header carries while they are not delivered (S-73). Nil in a render.
    var boardAttention: AttentionModel? {
        get { self[BoardAttentionKey.self] }
        set { self[BoardAttentionKey.self] = newValue }
    }
}
#endif

// Each observed source's own state and age in words (S-15): one short label a source. Only `current` reads as current; a
// source gone unread says so and says for how long, and one whose age cannot be told shows no age rather than a made-up
// one. A current source is said by its name and state alone (S-43): its age appears once it is stale or unavailable, and
// last-known data always keeps its age, however young. Since S-116 no strip of these is drawn in the header: a source that
// fails says so once, at its own section (`SourceState`), and these words serve the exports and what is spoken.
enum FreshnessStrip {
    static let sources: Set<String> = [SourceAge.studio, SourceAge.pools, SourceAge.queues, SourceAge.devices]
    static let states: Set<String> = [SourceAge.current, SourceAge.stale, SourceAge.unavailable, SourceAge.unknown]

    /// The read age a source's label carries (S-43): none while it is current, its age in every other state.
    /// The state is the service's, from monotonic receipt age; no threshold is applied here.
    static func shownAge(_ age: SourceAge) -> Int? { age.state == SourceAge.current ? nil : age.ageSeconds }
    /// The host card's "observed … ago" is the Studio source's read age, so it follows the same rule
    /// ([D-14](DECISIONS.md)): hidden while the service says that source is current. A card that carries
    /// no source ages, such as a fixture's, keeps its age as before.
    static func hostAge(_ content: CardContent) -> Int? {
        guard let studio = content.freshness?.first(where: { $0.source == SourceAge.studio }) else { return content.ageSeconds }
        return studio.state == SourceAge.current ? nil : content.ageSeconds
    }
    /// A source or state this app has a word for reads by that word; any other is shown as itself.
    static func label(_ age: SourceAge, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        let source = sources.contains(age.source) ? text("freshness.source." + age.source) : age.source
        let state = states.contains(age.state) ? text("freshness.state." + age.state) : age.state
        guard let seconds = shownAge(age) else {
            return String(format: text("freshness.label"), locale: Locale(identifier: language), source, state)
        }
        return String(format: text("freshness.label.aged"), locale: Locale(identifier: language), source, state, ResourceText.age(seconds, language: language))
    }
    /// The same label in full, as it is spoken: "last read 40 s ago" where the strip has room only for "40 s ago".
    /// A current source is spoken by its name and state alone, never "zero seconds ago".
    static func spoken(_ age: SourceAge, language: String = "en") -> String {
        guard let seconds = shownAge(age), sources.contains(age.source), states.contains(age.state) else { return label(age, language: language) }
        return String(format: PreviewStrings.text("freshness.label.spoken", language: language), locale: Locale(identifier: language),
                      PreviewStrings.text("freshness.source." + age.source, language: language),
                      PreviewStrings.text("freshness.state." + age.state, language: language), ResourceText.age(seconds, language: language))
    }
    /// The whole strip in words: how many sources, then each one in full.
    static func summary(_ ages: [SourceAge], language: String = "en") -> String {
        ([ResourceText.count("freshness.sources", ages.count, language: language)] + ages.map { spoken($0, language: language) }).joined(separator: ", ")
    }
    static func symbol(_ state: String) -> String {
        switch state {
        case SourceAge.current: "checkmark.circle"
        case SourceAge.stale: "clock.badge.exclamationmark"
        case SourceAge.unavailable: "exclamationmark.triangle"
        default: "questionmark.circle"
        }
    }
    /// The palette role a source's state is drawn in: current is quiet, stale is the stale role, and a source
    /// that could not be read, or whose state is not one of ours, asks for attention.
    static func role(_ state: String) -> Palette {
        switch state {
        case SourceAge.current: .secondaryText
        case SourceAge.stale: .stale
        default: .attention
        }
    }
}

// One source's failure stays a small state on its own section (S-44). The title position speaks only for the whole:
// the service connection, or every source unread at once. A source that could not be read says so in its own
// section's header: a symbol, two or three words and its age under S-43's rule, in body text, never larger than the
// section's title. The owner's reason is in its spoken form, and the section's export keeps its reason field. The
// section keeps its last-known content, marked, and draws no free place. A failure keeps its role colour, symbol and
// words; it only stops being the biggest thing on screen ([D-15](DECISIONS.md)).
struct SourceState: Equatable {
    enum Kind: String, Equatable {
        /// An earlier good read is kept and shown, marked.
        case lastKnown
        /// Nothing current or kept can be shown for it.
        case unread
    }
    let kind: Kind
    /// Seconds since the last good read. A failed source is never current, so it shows its age wherever one can be told.
    let ageSeconds: Int?
    /// The owner's reason, in words: spoken, never drawn.
    let reason: String
    /// The style the state is drawn in: body text, never larger than a section title.
    static let style: TypeStyle = .body
    var symbol: String { kind == .lastKnown ? ResourceRows.lastKnownSymbol : "exclamationmark.triangle" }
    var role: Palette { kind == .lastKnown ? .stale : .attention }
    /// What is drawn: "Last known, 40 s ago", or "Not read".
    func words(language: String = "en") -> String {
        let state = PreviewStrings.text("source.state." + kind.rawValue, language: language)
        guard let seconds = ageSeconds else { return state }
        return String(format: PreviewStrings.text("source.state.aged", language: language), locale: Locale(identifier: language),
                      state, ResourceText.age(seconds, language: language))
    }
    /// What is heard: the section, what is drawn, then the owner's reason.
    func spoken(_ sectionKey: String, language: String = "en") -> String {
        [PreviewStrings.text(sectionKey, language: language), words(language: language), reason].joined(separator: ", ")
    }
    /// A source's reason code in words: the section's own sentence where it has one, the freshness words for an
    /// unread age, and the code itself where this app has no words for it.
    static func reason(_ code: String?, sentences prefix: String, language: String = "en") -> String {
        let code = code ?? "adapterFailed"
        if PhysicalDeviceRows.reasons.contains(code) { return PreviewStrings.text(prefix + code, language: language) }
        return QueuesView.reason(code, language: language)
    }
    static func pools(_ content: ResourceRowsContent, language: String = "en") -> SourceState? {
        if content.lastKnown {
            return SourceState(kind: .lastKnown, ageSeconds: content.ageSeconds, reason: reason(content.reason, sentences: "pools.reason.", language: language))
        }
        if content.state != "observed" {
            return SourceState(kind: .unread, ageSeconds: nil, reason: reason(content.reason, sentences: "pools.reason.", language: language))
        }
        // A report that was read but in which no pool could be: its owner's records were unreadable.
        if !content.pools.isEmpty, content.pools.allSatisfy({ $0.state != "available" }) {
            return SourceState(kind: .unread, ageSeconds: nil,
                               reason: ResourceRows.headline(content, language: language).unknown ?? PreviewStrings.text("pools.headline.unknown", language: language))
        }
        return nil
    }
    static func devices(_ content: PhysicalDeviceContent, language: String = "en") -> SourceState? {
        if content.lastKnown {
            return SourceState(kind: .lastKnown, ageSeconds: content.ageSeconds, reason: reason(content.reason, sentences: "devices.reason.", language: language))
        }
        guard content.state != "observed" else { return nil }
        return SourceState(kind: .unread, ageSeconds: nil, reason: reason(content.reason, sentences: "devices.reason.", language: language))
    }
    /// The merge queues' source. Its age is each queue's own, said under each queue's name (S-45).
    static func merge(_ content: QueuesContent, language: String = "en") -> SourceState? {
        guard content.mergeState != "observed" else { return nil }
        return SourceState(kind: content.merge.contains(where: \.lastKnown) ? .lastKnown : .unread, ageSeconds: nil,
                           reason: QueuesView.reason(content.mergeReason ?? "adapterFailed", language: language))
    }
    /// The resource waits, which come from the pool report.
    static func waits(_ content: QueuesContent, language: String = "en") -> SourceState? {
        guard content.resourceState != "observed" else { return nil }
        return SourceState(kind: content.resourceLastKnown ? .lastKnown : .unread, ageSeconds: content.resourceLastKnown ? content.resourceAgeSeconds : nil,
                           reason: reason(content.resourceReason, sentences: "pools.reason.", language: language))
    }
    /// One source that is not current, and the section that names it (S-116): its only mention on the board. The header
    /// draws none of them; it counts them only aloud.
    struct Failure: Equatable {
        let source: String
        let sectionKey: String
        let state: SourceState
    }
    /// Every section whose source is not current, in the board's order: the Studio's jobs, the pools, the merge queues and
    /// the devices. Each source is here once whatever else it feeds: the waits come from the pool report and are the pools'.
    static func failing(_ content: CardContent, language: String = "en") -> [Failure] {
        var failures: [Failure] = []
        if let state = studio(content, language: language) {
            failures.append(Failure(source: SourceAge.studio, sectionKey: "freshness.source.studio", state: state))
        }
        if let resources = content.resources, let state = pools(resources, language: language) {
            failures.append(Failure(source: SourceAge.pools, sectionKey: "pools.title", state: state))
        }
        if let queues = content.queues, let state = merge(queues, language: language) {
            failures.append(Failure(source: SourceAge.queues, sectionKey: MergeQueueColumn.titleKey, state: state))
        }
        if let devices = content.devices, let state = self.devices(devices, language: language) {
            failures.append(Failure(source: SourceAge.devices, sectionKey: "devices.title", state: state))
        }
        return failures
    }
    /// The Studio's jobs, where the service says that source is not current and the card can say nothing current of them.
    /// A partial read whose jobs are still shown, and a card with no source ages, say nothing here.
    static func studio(_ content: CardContent, language: String = "en") -> SourceState? {
        guard HostTitle.jobsUnread(content), let studio = content.freshness?.first(where: { $0.source == SourceAge.studio }) else { return nil }
        let reason = studio.reason.flatMap { QueuesContent.reasons.contains($0) ? QueuesView.reason($0, language: language) : nil }
            ?? PreviewStrings.text(content.detailKey, language: language)
        return SourceState(kind: studio.ageSeconds != nil ? .lastKnown : .unread, ageSeconds: studio.ageSeconds, reason: reason)
    }
}
/// A section's small state, drawn on its header line.
struct SourceStateLabel: View {
    let state: SourceState
    let sectionKey: String
    var language = "en"
    var body: some View {
        Label(state.words(language: language), systemImage: state.symbol)
            .typeStyle(SourceState.style).foregroundStyle(state.role.color).lineLimit(1).fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state.spoken(sectionKey, language: language))
    }
}
/// What the host card's state row, the title position, says (S-44). It speaks for the Studio's own jobs while that
/// source is current or when the card carries no source ages. Once the service says the Studio's source is not current,
/// it says the service is connected and the jobs say their own failure, small, under the host's name; when no source
/// is current at all, it says that, because that is the whole.
struct HostTitle: Equatable {
    let symbol: String
    let detailKey: String
    let statusKey: String
    let role: Palette
    static let connectedKey = "service.connected", connectedStatus = "Connected"
    static let unreadKey = "sources.unread.detail", unreadStatus = "sources.unread.title"
    init(symbol: String, detailKey: String, statusKey: String, role: Palette) {
        self.symbol = symbol; self.detailKey = detailKey; self.statusKey = statusKey; self.role = role
    }
    /// The service says the Studio's source is not current, and the card's state for it is unknown (it counts no jobs).
    static func jobsUnread(_ content: CardContent) -> Bool {
        content.jobCount == nil && content.freshness?.contains(where: { $0.source == SourceAge.studio && $0.state != SourceAge.current }) == true
    }
    init(_ content: CardContent) {
        guard Self.jobsUnread(content), let ages = content.freshness else {
            self.init(symbol: content.symbol, detailKey: content.detailKey, statusKey: content.statusKey, role: .text); return
        }
        if ages.allSatisfy({ $0.state != SourceAge.current }) {
            self.init(symbol: "exclamationmark.triangle", detailKey: Self.unreadKey, statusKey: Self.unreadStatus, role: .attention)
        } else {
            self.init(symbol: content.headerSymbol, detailKey: Self.connectedKey, statusKey: Self.connectedStatus, role: .text)
        }
    }
}

#if os(macOS)
/// Machines on the board (S-115): where the Worker link's setup is reached from while the board stays the window's first view.
/// One row for the link, with what it needs at the trailing edge: the pairing requests waiting for the owner's approval, or a
/// listener that could not bind, else the listener's own words. Selecting the row opens the existing link panel beside the host
/// in the window's `machines` view, without touching the link; its Back, or Escape, returns to the same board.
/// Since S-125 each machine, pairing request and a link that could not open is its own row under "Machines & devices", whose
/// detail leads to the same panel; this row stays the link's own way in. Since S-133 it draws no heading of its own (the section
/// beside it is "Machines & devices"); it is still spoken as "Machines, Worker link, …".
struct MachinesEntry: View {
    static let titleKey = "board.machines"
    static let linkKey = "board.machines.link"
    static let setupKey = "board.machines.setup"
    static let requestsKey = "board.machines.requests"
    static let openKey = "board.machines.open"
    static let backKey = "board.machines.back"
    let link: LinkPanelContent
    var language = "en"
    @Environment(\.pickView) private var pick
    private static func text(_ key: String, _ language: String) -> String { PreviewStrings.text(key, language: language) }
    /// The pairing requests still waiting for the owner's approval. A lapsed, refused or revoked one needs nothing of him.
    static func waiting(_ link: LinkSnapshot) -> Int { link.pairing.workers.filter { $0.state == "pending" }.count }
    /// Whether the link needs the owner: a request to approve, or a listener that could not bind (`setup`).
    static func needsSetup(_ link: LinkSnapshot) -> Bool { waiting(link) > 0 || link.state == "setup" }
    /// What the row says the link needs, or the listener's own words when it needs nothing.
    static func summary(_ link: LinkSnapshot, language: String = "en") -> String {
        let waiting = waiting(link)
        if waiting > 0 { return ResourceText.count(requestsKey, waiting, language: language) }
        if link.state == "setup" { return text(setupKey, language) }
        return LinkPanel.listener(link, language: language)
    }
    static func role(_ link: LinkSnapshot) -> Palette { needsSetup(link) ? .attention : LinkPanel.listenerRole(link) }
    /// The row as it is spoken: "Machines, Worker link, 1 request waiting for approval".
    static func spoken(_ link: LinkSnapshot, language: String = "en") -> String {
        [text(titleKey, language), text(linkKey, language), summary(link, language: language)].joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { pick?(.machines) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(Self.text(Self.linkKey, language), systemImage: SymbolMotion.antennaSymbol).lineLimit(1).fixedSize()
                    Spacer(minLength: 8)
                    Text(Self.summary(link.link, language: language)).foregroundStyle(Self.role(link.link).color).lineLimit(1)
                    Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Self.spoken(link.link, language: language))
            .accessibilityHint(Self.text(Self.openKey, language))
        }
    }
    /// The way back from the link's setup to the board it was opened from: a button, and Escape.
    struct Back: View {
        var language = "en"
        @Environment(\.pickView) private var pick
        var body: some View {
            Button { pick?(.overview) } label: {
                Label(PreviewStrings.text(MachinesEntry.backKey, language: language), systemImage: "chevron.left")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.secondaryText.color)
            .keyboardShortcut(.cancelAction)
        }
    }
}
#endif

private struct PickViewKey: EnvironmentKey { static let defaultValue: ((Destination) -> Void)? = nil }
extension EnvironmentValues {
    /// How a window changes its view (S-115): Machines opens the link's setup and its Back returns to the board. A render
    /// sets none, so its buttons are drawn and do nothing.
    var pickView: ((Destination) -> Void)? {
        get { self[PickViewKey.self] }
        set { self[PickViewKey.self] = newValue }
    }
}

#if os(macOS)
// The Worker link beside the Studio card (S-23): whether this Mac is listening and on which port,
// its own identity, one machine card per paired Worker and one row per pairing request. It renders
// `LinkPanelContent`, which is also what a state-file capture exports, so a picture and its JSON
// cannot disagree. Read from a state file, it says how old the file is and never shows an old one as live.
// Drawn like the overview (S-39): one surface parted by hairlines, the four type styles, the palette's roles.
struct LinkPanel: View {
    let content: LinkPanelContent
    var language = "en"
    static let renderedRowLimit = 3
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private var link: LinkSnapshot { content.link }
    /// Requests and refusals: every pairing row that is not an approved Worker, which has a card instead.
    var requests: [PairingContent.Row] { link.pairing.workers.filter { $0.state != "approved" } }

    static func listenerKey(_ link: LinkSnapshot) -> String {
        switch link.state {
        case "listening": "link.live.listening"
        case "starting": "link.live.starting"
        case "restarting": "link.live.restarting"
        case "stopped": "link.live.stopped"
        case "stale": "link.export.stale"
        default: link.error == "notListening" ? "link.live.error.notListening" : "link.live.setup"
        }
    }
    /// Where the listener is, or that there is none. A port is a name, not a quantity: its digits are never grouped.
    static func listener(_ link: LinkSnapshot, language: String = "en") -> String {
        String(format: PreviewStrings.text(listenerKey(link), language: language), String(link.port))
    }
    /// Why no port is open, when the listener line does not already say: the start failure's own message.
    static func errorKey(_ link: LinkSnapshot) -> String? {
        guard link.state == "setup", let error = link.error, error != "notListening" else { return nil }
        return "link.error." + error
    }
    static func age(_ seconds: Int, language: String = "en") -> String {
        String(format: PreviewStrings.text("link.export.age", language: language), locale: Locale(identifier: language), seconds)
    }
    /// A listener that is listening is quiet; one starting, restarting, stopped, stale or in setup asks for attention.
    static func listenerRole(_ link: LinkSnapshot) -> Palette { link.state == "listening" ? .secondaryText : .attention }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text("link.live.title")).typeStyle(.title)
            // The antenna pulses while the link listens, and is still otherwise (S-62); the words say which.
            Label {
                Text(Self.listener(link, language: language))
            } icon: {
                Image(systemName: link.state == "listening" ? SymbolMotion.antennaSymbol : "exclamationmark.triangle")
                    .symbolEffect(.variableColor.iterative, isActive: SymbolMotion.antennaMoves(link))
            }
                .foregroundStyle(Self.listenerRole(link).color)
                .fixedSize(horizontal: false, vertical: true)
            if let key = Self.errorKey(link) {
                Text(text(key)).foregroundStyle(Palette.attention.color).fixedSize(horizontal: false, vertical: true)
            }
            if let age = content.exportAgeSeconds {
                Text(Self.age(age, language: language)).foregroundStyle(Palette.secondaryText.color)
            }
            Hairline()
            LinkIdentityRow(identity: link.identity, language: language)
            if link.pairing.storeUnreadable {
                Label(text("pairing.store.unreadable"), systemImage: "exclamationmark.triangle").foregroundStyle(Palette.attention.color)
            }
            Hairline()
            Text(text("worker.title")).typeStyle(.title)
            if link.workers.workers.isEmpty { Text(text("link.live.workers.empty")).foregroundStyle(Palette.secondaryText.color) }
            ForEach(Array(Array(link.workers.workers.prefix(Self.renderedRowLimit)).enumerated()), id: \.element.id) { index, row in
                if index > 0 { Hairline() }
                WorkerCard(row: row, language: language)
            }
            if !requests.isEmpty {
                Hairline()
                Text(text("link.live.requests")).typeStyle(.title)
                ForEach(Array(Array(requests.prefix(Self.renderedRowLimit)).enumerated()), id: \.element.id) { index, worker in
                    if index > 0 { Hairline() }
                    WorkerPairingRow(worker: worker, language: language)
                }
            }
            if !link.pairing.events.isEmpty { Hairline() }
            ForEach(Array(link.pairing.events.suffix(Self.renderedRowLimit).enumerated()), id: \.offset) { _, event in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: PairingView.eventSymbol(event.outcome))
                        .foregroundStyle(PairingView.eventRole(event.outcome).color).accessibilityHidden(true)
                    // A caller refused before it named a Worker has no name to show.
                    if !event.host.isEmpty { Text(verbatim: event.host).typeStyle(.identifier) }
                    Text(text(event.messageKey)).lineLimit(1)
                }.accessibilityElement(children: .combine)
            }
            Text(text("link.live.note")).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("link.live.title"))
    }
}

private extension CaptureAppearance {
    var colorScheme: ColorScheme { self == .dark ? .dark : .light }
    var drawing: NSAppearance { NSAppearance(named: self == .dark ? .darkAqua : .aqua)! }
}

@MainActor enum NativeCapture {
    static func png(_ presentation: FixturePresentation, language: String = "en",
                    appearance: CaptureAppearance = .unspecified) throws -> Data {
        try png(presentation.content, language: language, appearance: appearance)
    }
    /// SwiftUI styles follow the colour scheme in the environment. An AppKit colour or a catalog image may follow
    /// the current drawing appearance instead, which is this Mac's own setting unless it is named. A capture names
    /// both, for the render and for the encoding, so a surface can never be drawn for one and its text for the other.
    ///
    /// A capture is one still: `point` and `changes` say which still of a motion it is (S-29). Left out, it is the
    /// final frame, which is what a view that reads neither draws in any case.
    ///
    /// A capture supplies the card's frame (S-31): `size`, which is 1100×760 unless one is named.
    ///
    /// `from` is the view a change of view left (`--motion-from-view`, S-61): the card is drawn that far through the crossfade.
    ///
    /// `layout` `.compact` draws the compact meter at `size` instead (S-69, S-127, `--capture-layout compact`). `.track` draws the
    /// Studio's track alone: since S-117 the pools' rows of small tiles, with what waits behind them, are drawn for the numbered
    /// pool there and not on the board.
    static func png(_ content: CardContent, language: String = "en", appearance: CaptureAppearance = .unspecified,
                    point: MotionPoint = .rest, changes: PoolMotion.Changes = .none, size: CaptureSize = .standard,
                    from: Destination? = nil, selection: SlotSelection? = nil, layout: CaptureLayout? = nil) throws -> Data {
        try render(card(content, language: language, size: size, from: from, selection: selection, layout: layout).environment(\.motionPoint, point)
                    .environment(\.poolChanges, changes), appearance: appearance)
    }
    /// The card as a capture draws it: laid out for the capture's size, never scrolling, in a frame of exactly that size.
    /// `selection` is the place `--select` names (S-66): ringed, with its details in a sheet or a sidebar (S-126).
    @ViewBuilder private static func card(_ content: CardContent, language: String, size: CaptureSize, from: Destination? = nil,
                                          selection: SlotSelection? = nil, layout: CaptureLayout? = nil) -> some View {
        if layout == .compact {
            CompactMeter(content: content, language: language, size: size.size).frame(width: size.size.width, height: size.size.height)
                .environment(\.slotSelection, selection)
        } else if layout == .track {
            TrackCapture(content: content, language: language, size: size.size).frame(width: size.size.width, height: size.size.height)
                .environment(\.slotSelection, selection)
        } else {
            StudioCard(content: content, language: language, layout: CardLayout(size: size.size))
                .frame(width: size.size.width, height: size.size.height)
                .environment(\.viewFade, from.map { ViewFade(from: $0) })
                .environment(\.slotSelection, selection)
        }
    }
    /// The card drawn once at each of `points`, side by side in that order, each frame labelled with its point
    /// in a band above it. Every frame is the whole card: the strip is as many cards wide as it has points.
    static func strip(_ content: CardContent, language: String = "en", appearance: CaptureAppearance = .unspecified,
                      points: [MotionPoint], changes: PoolMotion.Changes = .none, size: CaptureSize = .standard,
                      from: Destination? = nil, selection: SlotSelection? = nil, layout: CaptureLayout? = nil) throws -> Data {
        try render(MotionStrip(points: points, changes: changes) {
            card(content, language: language, size: size, from: from, selection: selection, layout: layout)
        }, appearance: appearance)
    }
    private static func render(_ view: some View, appearance: CaptureAppearance) throws -> Data {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, appearance.colorScheme))
        renderer.scale = 1
        var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        appearance.drawing.performAsCurrentDrawingAppearance { encoded = Result { try encode(renderer.nsImage) } }
        return try encoded.get()
    }
    /// The picture every `write` below makes: no capture leaves the appearance or the size it was asked for out, nor
    /// the point of a motion it was asked for. With `--motion-strip` it is that many frames, the last at the point.
    private static func picture(_ content: CardContent, for options: PreviewOptions, changes: PoolMotion.Changes = .none,
                                selection: SlotSelection? = nil) throws -> Data {
        // The meter is drawn only from a service reading (S-54); no other route draws a card in its place.
        guard options.captureFormat != .menubarPNG else { throw PreviewError.invalidArguments }
        // The compact meter (S-69, S-127), or the Studio's track alone: that layout, at the capture's size. A capture raises no window.
        if let layout = options.captureLayout {
            let size = options.captureSize
            return try render(card(content, language: "en", size: size, selection: selection, layout: layout)
                                .environment(\.motionPoint, options.motionPoint).environment(\.poolChanges, changes), appearance: options.appearance)
        }
        // A capture that names no size grows to fit its pools (B-09); a strip's frames all take the height its point needs.
        let size = options.captureFits ? fitted(content, point: options.motionPoint, changes: changes, from: options.motionFromView,
                                                selection: selection) : options.captureSize
        guard let frames = options.motionStrip else {
            return try png(content, appearance: options.appearance, point: options.motionPoint, changes: changes, size: size,
                           from: options.motionFromView, selection: selection)
        }
        return try strip(content, appearance: options.appearance, points: PoolMotion.points(to: options.motionPoint, frames: frames),
                         changes: changes, size: size, from: options.motionFromView, selection: selection)
    }
    /// The size a capture that names none is drawn at (B-09, D-45, D-46): the default width, and the default height or the
    /// card's own height at that width, whichever is taller, up to the largest side a capture may have. Only the overview,
    /// which draws the pools, grows; every other view is the default size. The card is measured laid out for the default
    /// size, where every place of every pool is drawn, with each device branch at its smallest, and then drawn at the
    /// height found, where the devices take what room the pools leave, as in any render.
    static func fitted(_ content: CardContent, language: String = "en", point: MotionPoint = .rest, changes: PoolMotion.Changes = .none,
                       from: Destination? = nil, selection: SlotSelection? = nil) -> CaptureSize {
        let standard = CaptureSize.standard
        guard content.destination == .overview, content.resources != nil else { return standard }
        let measured = StudioCard(content: content, language: language, layout: CardLayout(size: standard.size))
            .frame(width: standard.size.width)
            .environment(\.captureFitting, true)
            .environment(\.viewFade, from.map { ViewFade(from: $0) })
            .environment(\.slotSelection, selection)
            .environment(\.motionPoint, point)
            .environment(\.poolChanges, changes)
        let renderer = ImageRenderer(content: measured)
        renderer.proposedSize = ProposedViewSize(width: standard.size.width, height: nil)
        renderer.scale = 1
        guard let height = renderer.cgImage.map({ CGFloat($0.height) }) else { return standard }
        return CaptureSize(width: standard.width, height: min(CaptureSize.sides.upperBound, max(standard.height, Int(height.rounded(.up)))))
    }
    static func encode(_ image: NSImage?) throws -> Data {
        guard let image,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            throw PreviewError.renderingFailed
        }
        return data
    }
    /// A capture of the service route: the card exactly as the window renders it, or its inspector JSON.
    /// With `--motion-elapsed` it is the service as that many seconds later would find it. With `--motion-from`
    /// the pools it shows are compared with that earlier report, for the picture and for `motion-json`.
    static func write(_ options: PreviewOptions, service read: ConnectionState?) throws {
        // A history replay has no service to read: its export is the day the file's own readings make (S-51), and its
        // picture is the overview of its last reading with that day under each tile (S-52).
        if let replay = options.historyReplay, let destination = options.capture {
            let result = try HoldHistoryReplay.replay(replay)
            try emit(options.captureFormat == .historyJSON ? try result.export.json()
                     : try picture(CardContent.historyReplay(result.export, pools: result.pools), for: options), to: destination)
            return
        }
        guard let destination = options.capture, let read else { return }
        let state = PoolMotion.elapsed(read, seconds: options.motionPoint.elapsed)
        let content = CardContent.service(state).showing(options.destination)
        let now = content.resources.map { ResourceReading(resources: $0, queues: content.queues ?? .notObserved) }
        let changes = try options.motionFrom.map { PoolMotion.changes(from: try PoolMotion.resourceReading($0), to: now) } ?? .none
        // A place `--select` names must be in the pools read: anything else is a usage error that states the form (S-66).
        let selection = try options.select.map { key in
            guard let selected = SlotSelection.select(key, in: content.resources) else { throw PreviewError.invalidSelection }
            return selected
        }
        let data: Data
        if options.captureFormat == .menubarPNG {
            // The menu-bar meter as the item draws it, on a light and a dark bar (S-54). It makes no status item.
            data = try MenuBarMeter.capture(MenuBarMeter.segments(content.resources))
        } else if options.captureFormat == .attentionJSON {
            // The notices this reading raises against the reading before, if one is named, and what is true now (S-73).
            data = try AttentionNotices.export(from: try AttentionNotices.before(pools: options.motionFrom, runners: options.runnersBefore),
                                               to: AttentionNotices.reading(content)).json()
        } else if options.captureFormat == .motionJSON {
            // With the symbols that move in this reading, against the devices of the one before if they are named (S-62).
            let devicesBefore = try options.devicesBefore.map(PoolMotion.devices)
            data = try PoolMotion.Export(changes, point: options.motionPoint, frames: options.motionStrip,
                                         symbols: SymbolMotion.of(content, devicesBefore: devicesBefore)).json()
        } else if options.captureFormat == .historyJSON {
            // The day of holders the service keeps. A service that does not observe the pools has none to give.
            guard case .connected(let snapshot) = state, let history = snapshot.history else { throw PreviewError.invalidArguments }
            data = try history.json()
        } else if options.captureFormat == .devicesJSON {
            // The physical devices as the overview shows them beneath the host, whichever part is in front.
            data = try (content.devices ?? .notObserved).json()
        } else if options.captureFormat == .inspectorJSON {
            // The export is the view model of the destination the picture would show.
            if content.destination == .queues, let queues = content.queues {
                data = try queues.json()
            } else if content.destination == .overview, let resources = content.resources {
                data = try resources.json()
            } else {
                guard let inspector = content.inspector else { throw PreviewError.invalidArguments }
                data = try inspector.json()
            }
        } else {
            data = try picture(content, for: options, changes: changes, selection: selection)
        }
        try emit(data, to: destination)
    }
    /// The motion export of a card that reads no pools (S-62): nothing filled or drained, and the symbols that move in it.
    private static func symbols(_ content: CardContent) throws -> Data {
        try PoolMotion.Export(.none, point: .rest, frames: nil, symbols: SymbolMotion.of(content)).json()
    }
    private static func emit(_ data: Data, to destination: URL) throws {
        if destination.path == "/dev/stdout" || destination.path == "/dev/fd/3" {
            let output = destination.path == "/dev/fd/3" ? FileHandle(fileDescriptor: 3) : .standardOutput
            try output.write(contentsOf: data)
        } else {
            try data.write(to: destination, options: .atomic)
        }
    }
    /// A capture of a link state file: the Studio card this process read beside the link panel the
    /// file backs, or that panel's JSON with the file's age and whether it is too old to be live.
    static func write(_ options: PreviewOptions, link panel: LinkPanelContent, studio: ConnectionState) throws {
        guard let destination = options.capture else { return }
        // The card the window would open on (S-115): the board, or the part `--destination` names, such as the link's setup.
        let card = ServiceStudioView.shown(CardContent.linkState(panel, studio: studio), requested: options.destination, picked: nil)
        let data = options.captureFormat == .inspectorJSON ? try panel.json()
            : options.captureFormat == .motionJSON ? try symbols(card) : try picture(card, for: options)
        try emit(data, to: destination)
    }
    /// A capture of a freshness replay: the service card as the journal's own clock finds it, or the
    /// replay's report with each source's state and age and what became of every line.
    static func write(_ options: PreviewOptions, freshness: FreshnessReplay.Result) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try freshness.report.json() : try picture(CardContent.freshnessReplay(freshness).showing(options.destination), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a pairing replay: the card with the pairing panel, or the panel's JSON.
    static func write(_ options: PreviewOptions, pairing: PairingContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON ? try pairing.json()
            : options.captureFormat == .motionJSON ? try symbols(CardContent.pairing(pairing)) : try picture(CardContent.pairing(pairing), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a readiness replay: the card with the Worker machine cards, or their JSON.
    static func write(_ options: PreviewOptions, workers: WorkerContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON ? try workers.json()
            : options.captureFormat == .motionJSON ? try symbols(CardContent.workers(workers)) : try picture(CardContent.workers(workers), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a transfer fixture: the card with the transfer detail, or its JSON.
    static func write(_ options: PreviewOptions, transfer: TransferContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try transfer.json() : try picture(CardContent.transfer(transfer), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a partition fixture: the card with the partition rows, or their JSON.
    static func write(_ options: PreviewOptions, partition: PartitionContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try partition.json() : try picture(CardContent.partition(partition), for: options)
        try emit(data, to: destination)
    }
    /// A capture of a gate replay: the card with the gate detail, or its JSON.
    static func write(_ options: PreviewOptions, gate: GateContent) throws {
        guard let destination = options.capture else { return }
        let data = options.captureFormat == .inspectorJSON
            ? try gate.json() : try picture(CardContent.gate(gate), for: options)
        try emit(data, to: destination)
    }
    static func write(_ options: PreviewOptions, live: StudioState? = nil) throws {
        guard let destination = options.capture else { return }
        let data: Data
        if options.captureFormat == .inspectorJSON {
            guard let live else { throw PreviewError.invalidArguments }
            data = try JobInspectorContent(live.identities, lastKnown: live.identitiesAreLastKnown).json()
        } else {
            data = try picture(live.map(CardContent.live) ?? FixturePresentation(options.fixture).content, for: options)
        }
        try emit(data, to: destination)
    }
}

#endif

/// A change of view (S-61, D-10). In a compact card, where the three views are shown one at a time, the outgoing view's
/// opacity falls as the incoming one's rises over S-29's progress, with no slide, so nothing seems to move to a place it does
/// not hold. In a wide card nothing is replaced, so nothing fades. Both layers are drawn from the reading the card holds now,
/// each time it is drawn: the outgoing view keeps no copy of its own, so a reading that arrives mid-fade is in both.
struct ViewFade: Equatable {
    /// The view the change left.
    let from: Destination
    /// How far through the change, 0 to 1, where a window drives it. Nil follows the capture's motion point.
    var progress: Double? = nil
    /// One part of the window as the card draws it during the change, and how opaque.
    struct Layer: Equatable, Identifiable {
        let content: CardContent
        let opacity: Double
        var id: Destination { content.destination }
    }
    /// The layers a card draws, the outgoing view first: the card alone where nothing fades, at the end of a change, in a
    /// wide card, or where the change names the view already shown.
    static func layers(_ content: CardContent, fade: ViewFade?, progress: Double, layout: CardLayout) -> [Layer] {
        guard let fade, layout.sizeClass == .compact, fade.from != content.destination, progress < 1 else {
            return [Layer(content: content, opacity: 1)]
        }
        let incoming = max(0, progress)
        return [Layer(content: content.showing(fade.from), opacity: 1 - incoming), Layer(content: content, opacity: incoming)]
    }
    /// How long a window's change of view takes: as long as a place takes to fill (S-30).
    static let seconds = SlotTile.travelSeconds
}
private struct ViewFadeKey: EnvironmentKey { static let defaultValue: ViewFade? = nil }
extension EnvironmentValues {
    /// The change of view a card is drawn in, if one: set by a capture's `--motion-from-view` or by the window's switch.
    var viewFade: ViewFade? {
        get { self[ViewFadeKey.self] }
        set { self[ViewFadeKey.self] = newValue }
    }
}
/// A board section's heading (S-131): its 17-point title and what it says at its trailing edge, on one line as every Mac window draws
/// it. On the iPad's board, where the line does not fit a narrow window or the largest text, the trailing words go under the title
/// and each is drawn whole.
struct SectionHeading<Trailing: View>: View {
    let title: String
    /// Whether the title keeps its whole width on the line, as the merge queues' does, where the others' may be cut.
    var fixedTitle = false
    @ViewBuilder let trailing: Trailing
    @Environment(\.boardGrows) private var grows
    var body: some View {
        if grows {
            ViewThatFits(in: .horizontal) {
                line
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: title).tracking(-0.35).typeStyle(.title).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    HStack(alignment: .firstTextBaseline, spacing: 8) { trailing }
                }
            }
        } else {
            line
        }
    }
    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title).tracking(-0.35).typeStyle(.title).lineLimit(1).fixedSize(horizontal: fixedTitle, vertical: fixedTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
    }
}

private struct BoardGrowsKey: EnvironmentKey { static let defaultValue = false }
private struct BoardHostsDetailsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True where the board's holder draws a selected place's details (S-131): the iPad, whose board scrolls under a sheet that
    /// must not, and whose narrow window pushes them as a page. The card then draws neither sheet nor sidebar; the selection, its
    /// ring and every way to select are the card's as ever.
    var boardHostsDetails: Bool {
        get { self[BoardHostsDetailsKey.self] }
        set { self[BoardHostsDetailsKey.self] = newValue }
    }
    /// True where the board is drawn in a scroll view that moves it (S-131): the iPad's, whose narrow window and largest text make it
    /// taller than the screen. The card then asks for no default height and leaves no space after its last line, and every section
    /// draws all its rows, as a window does. A Mac window, which scrolls its parts instead, never sets it.
    var boardGrows: Bool {
        get { self[BoardGrowsKey.self] }
        set { self[BoardGrowsKey.self] = newValue }
    }
}
private struct CaptureFittingKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True while a capture measures the card's own height to grow to it (B-09): the card then asks for no default height
    /// and leaves no space after its last line. A window and a capture of a named size never set it.
    var captureFitting: Bool {
        get { self[CaptureFittingKey.self] }
        set { self[CaptureFittingKey.self] = newValue }
    }
}
