import SwiftUI

// The selected place's details (S-66, S-126). Since S-126 they are the study's panel, the same family as a machine's (S-125): a tag
// ("Slot 03") in the held colour with Close at its trailing edge, the project as the title with its kind beneath, any sentence
// in its role, then label and value rows each above a hairline, the place's history, the local Copy and Reveal actions where
// their values exist, and the job rows and raw key behind a closed Diagnostics disclosure.
//
// Where it stands is chosen by the width the board would have left (STUDIO-BOARD.md § Work): a sheet floating over the trailing
// side of a dimmed board at landscape sizes, which leaves the board laid out exactly as it was, and a sidebar beside the board only
// where the numbered places still fit on one line at their full size beside it.

/// Where the selected place's details stand (S-126).
enum InspectorPresentation: Equatable {
    /// Over the board's trailing side, the board dimmed behind it and laid out as it was.
    case sheet
    /// Beside the board, which then has the width the sidebar leaves.
    case sidebar
    /// A page of its own, pushed on a narrow iPad window's navigation (S-131): the whole width, on the surface, with the stack's own
    /// way back in place of Close.
    case page

    /// A place's tile at its full size (STUDIO-BOARD.md § Window: about 156 × 115 at 1024 × 768).
    static let fullTileWidth: CGFloat = 156
    /// The room between the board and a sidebar beside it.
    static var gap: CGFloat { CardLayout.gap }
    /// The sheet's distance from the card's trailing edge: the card's own margin, so it ends where the row of places does.
    static var sheetInset: CGFloat { CardLayout.margin }
    /// The region that has focus once the details close (S-71): the places they were opened from.
    static let focusAfterClose: ViewShortcut.Region = .pools

    /// The panel's width at a text size: the study's 375 points, as a machine's.
    static func panelWidth(_ size: DynamicTypeSize = .large) -> CGFloat { TypeScale.scaled(InspectorView.width, size) }
    /// The width a row of `places` needs at full size on one line, as many as one line holds.
    static func rowWidth(places: Int, size: DynamicTypeSize = .large) -> CGFloat {
        let count = CGFloat(max(1, min(places, SlotTile.mostPerLine)))
        return count * TypeScale.scaled(fullTileWidth, size) + (count - 1) * PlaceRow.gap
    }
    /// The board's layout beside a sidebar: the card less the sidebar and the gap before it.
    static func boardLayout(_ layout: CardLayout, size: DynamicTypeSize = .large) -> CardLayout {
        CardLayout(size: CGSize(width: max(0, layout.size.width - panelWidth(size) - gap), height: layout.size.height), scrolling: layout.scrolling)
    }
    /// A sidebar only where the board it leaves is still wide and holds the numbered places on one line at full size; a sheet
    /// everywhere else. No count of six is assumed: `places` is the numbered pool's own.
    static func choose(_ layout: CardLayout, places: Int, size: DynamicTypeSize = .large) -> InspectorPresentation {
        guard layout.sizeClass == .wide else { return .sheet }
        let board = boardLayout(layout, size: size)
        let row = board.size.width - 2 * CardLayout.margin
        return board.sizeClass == .wide && row >= rowWidth(places: places, size: size) ? .sidebar : .sheet
    }
}

/// What the details of a selected place say (S-126): a pure value, so a test reads exactly what the panel draws.
struct PlaceDetail: Equatable {
    struct Message: Equatable {
        let text: String
        let role: Palette
    }
    let key: String
    let kind: SlotSelection.Sidebar.Kind
    /// "Slot 03" for a numbered place; the pool's board name and the place's number for any other.
    let tag: String
    /// The project, as its label heads it; or the place's state where nothing holds it.
    let title: String
    /// The label's item and kind, or what a place nothing holds is doing.
    let subtitle: String?
    /// Sentences under the title, each in its role: the holder changed, last known, not confirmed, no job linked, waste.
    let messages: [Message]
    /// The label and value rows, the summary first.
    let facts: [MachineDetail.Fact]
    /// The place's own day (S-52), where a history was read.
    let history: HistoryStrip?
    /// The local actions whose value this place has: a process ID to copy, a recorded worktree to reveal.
    let actions: [TileMenu.Entry]
    /// Raw detail: the place's key and its resting words.
    let diagnostics: [MachineDetail.Fact]
    /// The jobs whose held slots name this place, drawn in diagnostics. Never another place's.
    let jobs: [JobInspectorContent.Row]

    static let tagKey = "board.selection.tag"
    static let closeKey = "board.selection.close"
    static let closeSpokenKey = "board.selection.closeSpoken"
    static let spokenKey = "board.selection.spoken"
    static let heldForKey = "board.selection.heldFor"
    static let machineKey = "board.selection.machine"
    static let branchKey = "board.selection.branch"
    static let activityKey = "board.selection.activity"
    static let processKey = "board.selection.process"
    static let waitingKey = "board.selection.waiting"
    static let waitersKey = "board.selection.waiters"
    static let historyKey = "board.selection.history"
    static let freeKey = "board.selection.free"
    static let selectedHolderKey = "board.selection.selectedHolder"
    static let noHolderKey = "board.selection.noHolder"
    static let lastKnownKey = "board.selection.lastKnown"
    static let diagnosticsKey = "board.selection.diagnostics"
    static let placeKey = "board.selection.place"
    static let recordedKey = "board.selection.recorded"
    static let noJobKey = "inspector.selection.noJob"
    static let holderChangedKey = "inspector.selection.holderChanged"
    /// Every `board.selection.*` key the details read, and those whose entry is a plural.
    static let keys = [tagKey, closeKey, closeSpokenKey, spokenKey, heldForKey, machineKey, branchKey, activityKey, processKey, waitingKey,
                       waitersKey, historyKey, freeKey, selectedHolderKey, noHolderKey, lastKnownKey, diagnosticsKey, placeKey, recordedKey]
    static let pluralKeys: Set<String> = [waitersKey]

    /// The details as they are spoken: "Slot 03 details", the title, its line and its sentences.
    func spoken(language: String = "en") -> String {
        ([ResourceText.named(Self.spokenKey, tag, language: language), title] + [subtitle].compactMap { $0 } + messages.map(\.text))
            .joined(separator: ", ")
    }

    /// The details of a selection in a card's reading, or nil where its place is no longer in the pools. A place's facts are its
    /// own claim's and the jobs joined by its key alone: a free, unread or unlinked place never borrows another's job.
    static func make(_ selection: SlotSelection, resources: ResourceRowsContent?, inspector: JobInspectorContent?,
                     waits: [QueuesContent.Wait]? = nil, history: HoldHistory.Export? = nil, language: String = "en",
                     worktrees: WorktreeLocations = .local) -> PlaceDetail? {
        guard let resources, let sidebar = selection.sidebar(resources: resources, inspector: inspector, language: language),
              let found = SlotSelection.place(selection.key, in: resources) else { return nil }
        let text = { PreviewStrings.text($0, language: language) }
        let pool = found.pool, place = found.place
        let claim = pool.claims.first { $0.id == place.id }
        let tile = SlotTile.content(place, in: pool, waits: waits, language: language, worktrees: worktrees)
        let position = (ResourceRowsContent.places(pool).firstIndex { $0.id == place.id } ?? 0) + 1
        let number = PlaceRow.number(position)
        let tag = pool.id == resources.headlinePool?.id ? ResourceText.named(tagKey, number, language: language)
            : ResourceMeters.name(pool.id, language: language) + SlotTile.helpSeparator + number

        var messages: [Message] = []
        if sidebar.holderChanged { messages.append(Message(text: text(holderChangedKey), role: .attention)) }
        if sidebar.lastKnown { messages.append(Message(text: text(lastKnownKey), role: .stale)) }

        let title: String, subtitle: String?
        var facts: [MachineDetail.Fact] = []
        let job = sidebar.jobs.first
        switch sidebar.kind {
        case .job, .noJob:
            title = tile.title ?? place.id
            subtitle = tile.activity
            if place.state == .unconfirmed, let word = tile.status { messages.append(Message(text: word, role: .caution)) }
            if sidebar.kind == .noJob { messages.append(Message(text: text(noJobKey), role: .secondaryText)) }
            if let age = claim?.ageSeconds { facts.append(MachineDetail.Fact(label: text(heldForKey), value: ResourceText.running(age, language: language))) }
        case .free:
            title = text("pools.tile.free")
            subtitle = text(freeKey)
            if place.wasted, let waste = ResourceRows.waste(pool, waits: waits, language: language) {
                messages.append(Message(text: ([waste.words] + waste.reasons).joined(separator: SlotTile.helpSeparator), role: .waste))
            }
        case .unread:
            title = text("pools.tile.unread")
            subtitle = ResourceRows.unreadReason(resources, pool, language: language)
        }
        facts.append(MachineDetail.Fact(label: text(machineKey), value: text("Mac Studio")))
        // Branch, stage and process are the place's own: its joined job's and its claim's, never another place's.
        if let branch = job?.branch { facts.append(MachineDetail.Fact(label: text(branchKey), value: branch, identifier: true)) }
        if let stage = job?.stage { facts.append(MachineDetail.Fact(label: text(activityKey), value: stage)) }
        if sidebar.kind == .job || sidebar.kind == .noJob, let process = claim?.processID {
            facts.append(MachineDetail.Fact(label: text(processKey), value: String(process), identifier: true))
        }
        if let waits {
            let waiting = waits.filter { $0.pool == pool.id }.count
            if waiting > 0 { facts.append(MachineDetail.Fact(label: text(waitingKey), value: ResourceText.count(waitersKey, waiting, language: language))) }
        }
        // The holder that was selected, told apart from the one there now.
        if sidebar.holderChanged {
            let selected = selection.selected.map { $0.label.flatMap { $0.isEmpty ? nil : $0 } ?? text("pools.claim.unlabelled") } ?? text(noHolderKey)
            facts.append(MachineDetail.Fact(label: text(selectedHolderKey), value: selected))
        }

        let diagnostics = [MachineDetail.Fact(label: text(placeKey), value: SlotTile.escaped(selection.key), identifier: true)]
            + (sidebar.facts.map { [MachineDetail.Fact(label: text(recordedKey), value: $0)] } ?? [])
        return PlaceDetail(key: selection.key, kind: sidebar.kind, tag: tag, title: title, subtitle: subtitle, messages: messages, facts: facts,
                           history: HistoryStrip.strips(pool, history: history)?[place.id],
                           actions: sidebar.kind == .job || sidebar.kind == .noJob ? tile.menu.filter(\.enabled) : [],
                           diagnostics: diagnostics, jobs: sidebar.jobs)
    }
}

/// The selected place's panel (S-126): the study's inspector, 375 points wide with 24 around it, drawn on the board's raised fill
/// with a 16-point corner and its edge. A sheet adds the study's soft shadow; a sidebar stands flat.
struct InspectorView: View {
    let detail: PlaceDetail
    var language = "en"
    var presentation: InspectorPresentation = .sheet
    /// A window scrolls a panel taller than it; a render draws what fits.
    var scrolling = false
    /// What Close does. Nil in a capture, where nothing is clicked.
    var dismiss: (() -> Void)? = nil
    var diagnosticsShown = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    /// The study's panel at 1024 × 768, as a machine's (S-125).
    static let width: CGFloat = 375
    static let padding: CGFloat = 24
    static let corner: CGFloat = 16
    static let factHeight: CGFloat = 44
    static let titleTop: CGFloat = 24
    static let titleBottom: CGFloat = 6
    static let factsTop: CGFloat = 14
    static let closeCorner: CGFloat = 7
    /// The history strip's width in its row.
    static let stripWidth: CGFloat = 160
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        Group {
            if scrolling {
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView(.vertical) { content }
                }
            } else {
                content
            }
        }
        .frame(width: presentation == .page ? nil : InspectorPresentation.panelWidth(size), alignment: .topLeading)
        .frame(maxWidth: presentation == .page ? .infinity : nil, alignment: .topLeading)
        .foregroundStyle(Palette.text.color)
        .background((presentation == .page ? Palette.surface : Palette.freeFill).color, in: RoundedRectangle(cornerRadius: presentation == .page ? 0 : Self.corner))
        .overlay { if presentation != .page { RoundedRectangle(cornerRadius: Self.corner).strokeBorder(Palette.freeEdge.color, lineWidth: 1) } }
        .shadow(color: presentation == .sheet ? .black.opacity(scheme == .dark ? 0.4 : 0.16) : .clear, radius: 35, x: 0, y: 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(detail.spoken(language: language))
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                // The study's yellow tag on the dark panel; on the light one the held colour is too pale for words (S-125).
                Text(verbatim: detail.tag).typeStyle(.body).fontWeight(.semibold).lineLimit(1)
                    .foregroundStyle((scheme == .dark ? Palette.held : Palette.text).color)
                Spacer(minLength: 8)
                // Drawn in a capture too, as the window shows it; there nothing is clicked. A page has the stack's own way back.
                if presentation != .page {
                    Button { dismiss?() } label: {
                        Text(text(PlaceDetail.closeKey)).typeStyle(.body).padding(.horizontal, 9).padding(.vertical, 6)
                            .background(Palette.hairline.color, in: RoundedRectangle(cornerRadius: Self.closeCorner))
                    }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    .accessibilityLabel(text(PlaceDetail.closeSpokenKey))
                }
            }
            .frame(minHeight: TypeScale.scaled(28, size))
            // Labels are display data from the source, shown verbatim and never executed.
            Text(verbatim: detail.title).typeStyle(.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .padding(.top, Self.titleTop).padding(.bottom, Self.titleBottom).accessibilityAddTraits(.isHeader)
            if let subtitle = detail.subtitle {
                Text(verbatim: subtitle).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(detail.messages.enumerated()), id: \.offset) { _, message in
                Text(verbatim: message.text).typeStyle(.body).foregroundStyle(message.role.color).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(detail.facts.enumerated()), id: \.offset) { _, fact in Self.row(fact, size: size, wraps: presentation == .page) }
                if let history = detail.history { historyRow(history) }
            }
            .padding(.top, Self.factsTop)
            if !detail.actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(detail.actions) { entry in PlaceAction(entry: entry, language: language) }
                }
                .padding(.top, 12)
            }
            // The key, the resting words and the joined jobs stay closed until asked for.
            PlaceDiagnostics(detail: detail, language: language, shown: diagnosticsShown)
                .padding(.top, 10)
        }
        .padding(Self.padding)
    }
    /// The place's day: its label at the leading edge, the strip at the trailing edge, spoken as its summary.
    private func historyRow(_ history: HistoryStrip) -> some View {
        let line = HStack(spacing: 12) {
            Text(text(PlaceDetail.historyKey)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            HistoryStripView(strip: history, language: language).frame(width: TypeScale.scaled(Self.stripWidth, size))
        }
        return VStack(spacing: 0) {
            Group {
                // A page in a narrow window (S-131) puts the strip under its label, across the width, where both do not fit one line.
                if presentation == .page {
                    ViewThatFits(in: .horizontal) {
                        line
                        VStack(alignment: .leading, spacing: 6) {
                            Text(text(PlaceDetail.historyKey)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                                .fixedSize(horizontal: false, vertical: true)
                            HistoryStripView(strip: history, language: language).frame(maxWidth: .infinity)
                        }
                        .padding(.vertical, 6)
                    }
                } else {
                    line
                }
            }
            .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(Self.factHeight, size))
            Hairline()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text(PlaceDetail.historyKey) + ", " + history.summary(language: language))
    }
    /// One row: the label in secondary text at the leading edge, the value at the trailing edge in its role, a hairline under it. A row
    /// that `wraps` (a page in a narrow window, S-131) puts the value whole under its label where both do not fit one line.
    static func row(_ fact: MachineDetail.Fact, size: DynamicTypeSize, wraps: Bool = false) -> some View {
        let value = Text(verbatim: fact.value).typeStyle(fact.identifier ? .identifier : .body).fontWeight(fact.identifier ? nil : .medium)
            .foregroundStyle(fact.role.color)
        let line = HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: fact.label).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            value.lineLimit(2).multilineTextAlignment(.trailing).truncationMode(.middle)
        }
        return VStack(spacing: 0) {
            Group {
                if wraps {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(verbatim: fact.label).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1).fixedSize()
                            Spacer(minLength: 8)
                            value.lineLimit(1).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: fact.label).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
                            value.fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 6)
                    }
                } else {
                    line
                }
            }
            .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(factHeight, size), alignment: .leading)
            Hairline()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MachineDetail.spoken(fact))
    }
}

/// One local action of the place's menu (S-64, S-67) as a button in its panel: the tile menu's own entry, chosen as the menu
/// chooses it.
private struct PlaceAction: View {
    let entry: TileMenu.Entry
    let language: String
    @State private var worktreeUnavailable = false
    var body: some View {
        Button {
            if TileMenu.choose(entry, on: GeneralTilePasteboard(), revealer: FinderWorktreeRevealer()) == .worktreeUnavailable { worktreeUnavailable = true }
        } label: {
            Text(verbatim: entry.title).typeStyle(.body).padding(.horizontal, 9).padding(.vertical, 6)
                .background(Palette.hairline.color, in: RoundedRectangle(cornerRadius: InspectorView.closeCorner))
        }
        .buttonStyle(.plain)
        .alert(PreviewStrings.text(TileMenu.worktreeUnavailableKey, language: language), isPresented: $worktreeUnavailable) {
            Button("OK", role: .cancel) {}
        }
    }
}

/// The panel's Diagnostics disclosure: the place's key and resting words, then each joined job's own rows.
private struct PlaceDiagnostics: View {
    let detail: PlaceDetail
    let language: String
    @State private var shown: Bool
    @Environment(\.dynamicTypeSize) private var size
    init(detail: PlaceDetail, language: String, shown: Bool) {
        self.detail = detail; self.language = language
        _shown = State(initialValue: shown)
    }
    var body: some View {
        DisclosureGroup(isExpanded: $shown) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(detail.diagnostics.enumerated()), id: \.offset) { _, fact in InspectorView.row(fact, size: size) }
                }
                ForEach(Array(detail.jobs.enumerated()), id: \.element.id) { offset, row in
                    if offset > 0 { Hairline() }
                    JobRowView(row: row, language: language)
                }
            }
            .padding(.top, 6)
        } label: {
            Text(PreviewStrings.text(PlaceDetail.diagnosticsKey, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
        }
    }
}

/// The sheet (S-126): the board dimmed behind it, the panel at the card's trailing margin, centred in the card's height. A click on
/// the dimmed board closes it, as Close and Escape do; a capture has nothing to click.
struct InspectorSheet: View {
    let detail: PlaceDetail
    var language = "en"
    var scrolling = false
    var dismiss: (() -> Void)? = nil
    @Environment(\.colorScheme) private var scheme
    /// The study's backdrop over the dark board, `#05070866`; half as deep over the light one.
    static func dim(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.4 : 0.2 }
    var body: some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(Self.dim(scheme)).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { dismiss?() }
                .accessibilityHidden(true)
            InspectorView(detail: detail, language: language, presentation: .sheet, scrolling: scrolling, dismiss: dismiss)
                .padding(.trailing, InspectorPresentation.sheetInset)
                .padding(.vertical, CardLayout.margin)
                .focusRegion(.sidebar)
        }
    }
}
