import SignalboxCore
import SwiftUI

// A touch opens Studio work and its result (S-90). On the iPad's dashboard a slot tile and a row of the Studio's published
// jobs are touch-sized controls. Touching one opens its native detail: a held slot opens the job whose held slots name it, a
// job row opens that job, and either shows the result the Studio recorded for it through the Mac's own detail (S-87), with
// the Studio verifier's verdict apart from each host's share and the Studio named as its provenance. A slot no job holds
// opens the place itself, saying whether it is free, unread or held with no job linked.
//
// The detail is opened by identity: the job's stable key, or the place's `pool:slot`. A new reading keeps it on that
// identity, and when the reading no longer has it the detail says so and opens nothing else in its place. The selection the
// person touched stays marked on the dashboard while the detail is open and after they go back, and VoiceOver returns to it.
//
// The same navigation is laid out by width. A regular window sets the detail beside the dashboard; a narrow one pushes it on
// the navigation stack. The state is the navigator's, not the layout's, so a window that changes width keeps what is open.
// A resource wait has no job identity on the wire (its ticket and process stay on the Studio), so it opens nothing.

/// What the person touched on the dashboard, which stays marked as the selection to return to.
enum PadSource: Hashable {
    /// A slot tile, by `pool:slot`.
    case slot(String)
    /// A row of the Studio's published jobs, by the job's stable key.
    case job(String)
}

/// The detail that is open.
enum PadRoute: Hashable {
    /// A published job and its recorded result, by the job's stable key.
    case job(String)
    /// A place no job held when it was touched, by `pool:slot`.
    case slot(String)
}

/// The iPad's navigation: what was touched and what it opened. A pure value, so a test reads it with no view.
struct PadNavigation: Equatable {
    /// The selection the person touched: kept while its detail is open and after they go back.
    private(set) var source: PadSource?
    /// The detail that is open, or nil on the dashboard.
    private(set) var route: PadRoute?

    /// The detail a touch opens in this reading: a held slot opens the first job, in the Studio's order, whose held slots name
    /// it; any other slot opens the place; a job row opens its job.
    static func route(for source: PadSource, in content: MonitorContent) -> PadRoute {
        switch source {
        case .job(let id): return .job(id)
        case .slot(let key):
            return content.jobs?.first { $0.heldSlots.contains(key) }.map { .job($0.id) } ?? .slot(key)
        }
    }
    /// Opens what a touch names, replacing whatever was open.
    mutating func open(_ source: PadSource, in content: MonitorContent) {
        self.source = source
        route = Self.route(for: source, in: content)
    }
    /// Closes the detail and returns to the dashboard, where the touched selection stays marked.
    mutating func back() { route = nil }

    /// The selected slot as the tiles ring it.
    var slotSelection: SlotSelection? {
        guard case .slot(let key) = source else { return nil }
        return SlotSelection(key: key, holder: nil)
    }
    /// The job row marked selected.
    var selectedJob: String? {
        guard case .job(let id) = source else { return nil }
        return id
    }
}

/// The navigation the iPad's window holds, and the width it is laid out at. A width change moves the open detail between
/// the stack and the split, never closes it.
@MainActor final class PadNavigator: ObservableObject {
    @Published private(set) var navigation: PadNavigation
    @Published var width: PadWidth
    init(_ navigation: PadNavigation = PadNavigation(), width: PadWidth = .regular) {
        self.navigation = navigation; self.width = width
    }
    func open(_ source: PadSource, in content: MonitorContent) { navigation.open(source, in: content) }
    func back() { navigation.back() }
    /// The narrow layout's stack: the open detail pushed on the dashboard. The regular layout pushes nothing; its detail
    /// stands beside the dashboard.
    var path: [PadRoute] { width == .narrow ? navigation.route.map { [$0] } ?? [] : [] }
    /// What the stack's own pop asks for. Only a narrow stack can pop, and a pop is a return to the dashboard.
    func setPath(_ path: [PadRoute]) {
        guard width == .narrow, path.isEmpty, navigation.route != nil else { return }
        back()
    }
}

/// The least height of a touch control, in points, as the platform's guidelines give it.
enum PadTouch {
    static let minimum: CGFloat = 44
}

/// What the open detail says, made from the navigation and the reading alone.
struct PadDetailContent: Equatable {
    enum Body: Equatable {
        /// The job and the result the Studio recorded for it, as the Mac's detail reads it.
        case job(MonitorJobDetailContent)
        /// A place no job held: its tile, and what it says.
        case place(SlotTile.Content, note: String)
        /// The reading no longer has what was opened: this says so, and nothing else is opened in its place.
        case gone(key: String)
        /// The reading has no such source at all: no reading, or one that publishes no jobs or no slots.
        case unknown(key: String)
    }
    let route: PadRoute
    let source: PadSource
    let body: Body
    let language: String
    /// The connection's state when the reading is not current, so the detail is marked as the dashboard is. Nil when connected.
    let mark: String?
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    private func format(_ key: String, _ argument: String) -> String {
        String(format: text(key), locale: Locale(identifier: language), argument)
    }

    init(route: PadRoute, source: PadSource, reading: MonitorContent, language: String = "en") {
        self.route = route; self.source = source; self.language = language
        mark = reading.connected ? nil : PreviewStrings.text(reading.stateKey, language: language)
        switch route {
        case .job(let id):
            if reading.jobs == nil {
                body = .unknown(key: "monitor.jobs.unknown")
            } else if let job = reading.job(id) {
                body = .job(MonitorJobDetailContent(job, studioName: reading.studioName, studioID: reading.studioID,
                                                    resultsPublished: reading.resultsPublished, lastKnown: reading.jobsLastKnown || !reading.connected))
            } else {
                body = .gone(key: "monitor.job.gone")
            }
        case .slot(let key):
            if reading.slotsUnknown {
                body = .unknown(key: "monitor.slots.unknown")
            } else if let tile = reading.tiles.first(where: { SlotSelection.key(pool: $0.pool, place: $0.id) == key }) {
                let note: String
                switch tile.state {
                case .free: note = "pools.tile.free"
                case .unread: note = "pools.tile.unread"
                case .held, .unconfirmed: note = "inspector.selection.noJob"
                }
                body = .place(tile, note: note)
            } else {
                body = .gone(key: "pad.slot.gone")
            }
        }
    }

    /// Where the detail was opened from: the slot by its name, or the job list.
    var origin: String {
        switch source {
        case .slot(let key): format("pad.route.slot", Self.slotName(key))
        case .job: text("pad.route.jobs")
        }
    }
    /// The control that goes back, in words: the selection it returns to.
    var back: String {
        switch source {
        case .slot(let key): format("pad.back.slot", Self.slotName(key))
        case .job: text("pad.back.jobs")
        }
    }
    /// A slot's name in words: the place after the pool.
    static func slotName(_ key: String) -> String { SlotSelection.parts(key)?.place ?? key }

    /// What VoiceOver says for the detail: where it was opened from, whether the reading is current, then the detail itself.
    var spoken: String {
        var parts = [origin]
        if let mark { parts.append(mark) }
        switch body {
        case .job(let detail): parts.append(detail.spoken(language: language))
        case .place(let tile, let note): parts += [tile.spoken, text(note)]
        case .gone(let key), .unknown(let key): parts.append(text(key))
        }
        return parts.joined(separator: ", ")
    }
    /// Every catalog key the detail draws, so a test can hold each to its translations.
    var keys: [String] {
        var keys = [source.isSlot ? "pad.route.slot" : "pad.route.jobs", source.isSlot ? "pad.back.slot" : "pad.back.jobs"]
        switch body {
        case .job(let detail):
            keys += ["monitor.result.title", detail.resultKey]
            if let verdict = detail.verdictKey { keys.append(verdict) }
            keys += detail.claims.flatMap { [$0.key, "gate.state." + $0.state] } + detail.shares.flatMap { [$0.key, $0.stateKey] }
            keys += detail.showsProof ? ["monitor.result.recordedBy", "monitor.result.verdict", "monitor.share.partitions"] : ["monitor.result.noProof"]
        case .place(_, let note): keys.append(note)
        case .gone(let key), .unknown(let key): keys.append(key)
        }
        return keys
    }
}

extension PadSource {
    var isSlot: Bool { if case .slot = self { true } else { false } }
}

/// The open detail: a touch-sized control back to the selection, where it was opened from, the reading's state when it is
/// not current, then the job's recorded result or the place.
struct PadJobInspector: View {
    let content: PadDetailContent
    /// Goes back to the dashboard. Nil in a capture, where nothing is touched; the control is still drawn.
    var back: (() -> Void)?
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: content.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { back?() } label: {
                Label(content.back, systemImage: "chevron.backward").typeStyle(.body)
                    .frame(minHeight: PadTouch.minimum, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Palette.text.color)
            .accessibilityLabel(content.back)
            VStack(alignment: .leading, spacing: 4) {
                Text(content.origin).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
                if let mark = content.mark {
                    Label(mark, systemImage: "clock.arrow.circlepath").typeStyle(.body).foregroundStyle(Palette.stale.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            detail
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Palette.surface.color)
        .foregroundStyle(Palette.text.color)
    }

    @ViewBuilder private var detail: some View {
        switch content.body {
        case .job(let job):
            MonitorJobDetail(content: job, language: content.language)
                .accessibilityLabel(content.spoken)
        case .place(let tile, let note):
            VStack(alignment: .leading, spacing: 8) {
                Text(String(format: text("pad.slot.title"), locale: Locale(identifier: content.language), tile.id))
                    .typeStyle(.title)
                SlotTile(content: tile, help: tile.spoken, language: content.language).frame(maxWidth: SlotTile.maximumWidth)
                Text(text(note)).typeStyle(.body).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(content.spoken)
        case .gone(let key), .unknown(let key):
            Label(text(key), systemImage: "questionmark.circle").typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(content.spoken)
        }
    }
}

/// One published job as a touch-sized row: its provenance symbol, its title as the inspector gives it, its host and whether
/// a result is recorded for it. Touching it opens the job.
struct PadJobRow: View {
    let job: MonitorJob
    let resultsPublished: Bool
    let selected: Bool
    var language = "en"
    var open: (() -> Void)?
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        let row = MonitorJobDetailContent.row(job)
        Button { open?() } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Image(systemName: JobRowView.symbol(job.provenance))).foregroundStyle(JobRowView.role(job.provenance).color)
                        .accessibilityHidden(true)
                    Text(verbatim: JobRowView.title(row, language: language)).typeStyle(.title).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Text(verbatim: job.host).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color)
                    Image(systemName: "chevron.forward").foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
                }
                Text(text(MonitorJobDetailContent.resultKey(job, resultsPublished: resultsPublished)))
                    .typeStyle(.body).foregroundStyle(job.resultState == "linked" ? Palette.text.color : Palette.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6).padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: PadTouch.minimum, alignment: .leading)
            .background(selected ? Palette.hairline.color : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MonitorJobList.spoken(job, resultsPublished: resultsPublished, language: language))
        .accessibilityHint(text("monitor.job.open"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// One slot tile as a touch-sized control: the tile itself, given at least a touch's height, ringed when it is the selection.
struct PadSlotCell: View {
    let tile: SlotTile.Content
    var language = "en"
    var open: (() -> Void)?
    var body: some View {
        SlotTile(content: tile, help: tile.spoken, language: language)
            // The tile answers a touch on itself through the selection seam (S-66); the cell answers the rest of its height.
            .environment(\.selectSlot, open.map { open in { _ in open() } })
            .frame(minHeight: PadTouch.minimum)
            .contentShape(Rectangle())
            .onTapGesture { open?() }
            .accessibilityLabel(tile.spoken)
            .accessibilityHint(PreviewStrings.text("pad.slot.open", language: language))
    }
}
