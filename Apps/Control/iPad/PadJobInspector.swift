import SignalboxCore
import SwiftUI

// What a touch opens on the iPad's board (S-90, S-131). Since S-131 the board is the Studio's own (PadDashboard.swift), so a touch
// opens what a click opens on the Mac's: a place opens its details (S-126's panel), a machine or a device its own (S-125, read only),
// a runner its detail, the chart's instant its reading, and "Studio jobs" the Studio's published jobs, each of which opens the
// result the Studio recorded for it (S-87). VoiceOver's activate and a keyboard's are the same actions as a touch: each control
// answers one selection seam.
//
// The same navigation is laid out by width. A regular window keeps the board in place and draws a place's details as the board's
// sheet and the jobs where the board was, as the Mac does. A narrow window uses the native stack: the place's details, the jobs list
// and a job's result are each pushed as a page of their own, with the stack's own way back. The state is the navigator's, not the
// layout's, so a window that changes width keeps what is open. Closing a place's details, by Close, a tap on the dimmed board or the
// stack's back, returns VoiceOver to that place.
//
// The detail is kept by identity: the place's `pool:slot`, which follows each new reading and closes when the place is gone, and the
// job's stable key, whose page says so when the reading no longer has it and opens nothing else in its place. A resource wait has no
// job identity on the wire (its ticket and process stay on the Studio), so it opens nothing but its line's list.

/// What the person touched on the board, which VoiceOver returns to when its detail closes.
enum PadSource: Hashable {
    /// A place, by `pool:slot`.
    case slot(String)
    /// A row of the Studio's published jobs, by the job's stable key.
    case job(String)
}

/// A page pushed on a narrow window's stack.
enum PadRoute: Hashable {
    /// A place's details, by `pool:slot`.
    case place(String)
    /// The Studio's published jobs.
    case jobs
    /// A published job and its recorded result, by the job's stable key.
    case job(String)
}

/// The iPad's navigation: what is open and what to return to. A pure value, so a test reads it with no view.
struct PadNavigation: Equatable {
    /// The selected place, kept by its key through each reading (S-66): the board's sheet where the window is regular, a pushed page
    /// where it is narrow.
    private(set) var selection: SlotSelection?
    /// The Studio's jobs are open: in place of the board where the window is regular, pushed where it is narrow.
    private(set) var jobsShown = false
    /// The job whose result is open, beside the list where the window is regular, pushed over it where it is narrow.
    private(set) var job: String?
    /// What was touched last: where VoiceOver goes back to when its detail closes.
    private(set) var source: PadSource?

    /// Selects a place in a board's reading, closing whatever else was open. A key the reading has no place for selects nothing.
    mutating func select(_ key: String, in card: CardContent) {
        guard let selected = SlotSelection.select(key, in: card.resources) else { return }
        selection = selected; jobsShown = false; job = nil; source = .slot(key)
    }
    /// Close, a tap on the dimmed board or the stack's back: the details close and the place is the one to return to.
    mutating func closePlace() { selection = nil }
    /// The Studio's jobs, opened from the board's host block, or closed by their way back with any open result.
    mutating func showJobs(_ shown: Bool) {
        jobsShown = shown
        if shown { selection = nil } else { job = nil }
    }
    /// A job's result opened from the jobs list, or closed with nil.
    mutating func open(job id: String?) {
        job = id
        guard let id else { return }
        jobsShown = true; selection = nil; source = .job(id)
    }
    /// A new reading: the selected place stays selected while the reading has it, says so once its holder has changed, and closes
    /// once it is gone, so a refusal or another Studio closes it.
    mutating func follow(_ card: CardContent) { selection = selection?.following(card.resources) }

    /// The narrow stack's pages, in the order they were pushed. A regular window pushes nothing.
    func path(_ width: PadWidth) -> [PadRoute] {
        guard width == .narrow else { return [] }
        if let selection { return [.place(selection.key)] }
        return jobsShown ? [.jobs] + (job.map { [.job($0)] } ?? []) : []
    }
    /// What the stack's own back leaves: every page it no longer holds is closed. Only a narrow stack can pop.
    mutating func pop(to path: [PadRoute], width: PadWidth) {
        guard width == .narrow, path.count < self.path(width).count else { return }
        if !path.contains(where: { if case .place = $0 { true } else { false } }) { selection = nil }
        if !path.contains(.jobs) { jobsShown = false; job = nil }
        if !path.contains(where: { if case .job = $0 { true } else { false } }) { job = nil }
    }
}

/// The navigation the iPad's window holds, and the width it is laid out at. A width change moves what is open between the board and
/// the stack, never closes it.
@MainActor final class PadNavigator: ObservableObject {
    @Published private(set) var navigation: PadNavigation
    @Published var width: PadWidth
    init(_ navigation: PadNavigation = PadNavigation(), width: PadWidth = .regular) {
        self.navigation = navigation; self.width = width
    }
    func select(_ key: String, in card: CardContent) { navigation.select(key, in: card) }
    func closePlace() { navigation.closePlace() }
    func showJobs(_ shown: Bool) { navigation.showJobs(shown) }
    func open(job id: String?) { navigation.open(job: id) }
    func follow(_ card: CardContent) { navigation.follow(card) }
    var path: [PadRoute] { navigation.path(width) }
    func setPath(_ path: [PadRoute]) { navigation.pop(to: path, width: width) }
}

/// The least height of a touch control, in points, as the platform's guidelines give it.
enum PadTouch {
    static let minimum: CGFloat = 44
}

/// What a job's page says, made from the reading alone.
struct PadDetailContent: Equatable {
    enum Body: Equatable {
        /// The job and the result the Studio recorded for it, as the Mac's detail reads it.
        case job(MonitorJobDetailContent)
        /// The reading no longer has what was opened: this says so, and nothing else is opened in its place.
        case gone(key: String)
        /// The reading has no such source at all: no reading, or one that publishes no jobs.
        case unknown(key: String)
    }
    let id: String
    let body: Body
    let language: String
    /// The connection's state when the reading is not current, so the page is marked as the board is. Nil when connected.
    let mark: String?
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    init(job id: String, reading: MonitorContent, language: String = "en") {
        self.id = id; self.language = language
        mark = reading.connected ? nil : PreviewStrings.text(reading.stateKey, language: language)
        if reading.jobs == nil {
            body = .unknown(key: "monitor.jobs.unknown")
        } else if let job = reading.job(id) {
            body = .job(MonitorJobDetailContent(job, studioName: reading.studioName, studioID: reading.studioID,
                                                resultsPublished: reading.resultsPublished, lastKnown: reading.jobsLastKnown || !reading.connected))
        } else {
            body = .gone(key: "monitor.job.gone")
        }
    }

    /// What VoiceOver says for the page: whether the reading is current, then the detail itself.
    var spoken: String {
        var parts: [String] = []
        if let mark { parts.append(mark) }
        switch body {
        case .job(let detail): parts.append(detail.spoken(language: language))
        case .gone(let key), .unknown(let key): parts.append(text(key))
        }
        return parts.joined(separator: ", ")
    }
    /// Every catalog key the page draws, so a test can hold each to its translations.
    var keys: [String] {
        switch body {
        case .job(let detail):
            var keys = ["monitor.result.title", detail.resultKey]
            if let verdict = detail.verdictKey { keys.append(verdict) }
            keys += detail.claims.flatMap { [$0.key, "gate.state." + $0.state] } + detail.shares.flatMap { [$0.key, $0.stateKey] }
            keys += detail.showsProof ? ["monitor.result.recordedBy", "monitor.result.verdict", "monitor.share.partitions"] : ["monitor.result.noProof"]
            return keys
        case .gone(let key), .unknown(let key): return [key]
        }
    }
}

/// A job's page: the reading's state when it is not current, then the job's recorded result, or why there is none. The stack's own
/// back returns to the jobs list.
struct PadJobInspector: View {
    let content: PadDetailContent
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: content.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let mark = content.mark {
                Label(mark, systemImage: "clock.arrow.circlepath").typeStyle(.body).foregroundStyle(Palette.stale.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            detail
        }
        .padding(CardLayout.margin)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Palette.surface.color)
        .foregroundStyle(Palette.text.color)
    }

    @ViewBuilder private var detail: some View {
        switch content.body {
        case .job(let job):
            MonitorJobDetail(content: job, language: content.language)
                .accessibilityLabel(content.spoken)
        case .gone(let key), .unknown(let key):
            Label(text(key), systemImage: "questionmark.circle").typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(content.spoken)
        }
    }
}

/// The Studio's published jobs as a narrow window pushes them: each a touch-sized row that opens its result, or why there are none.
struct PadJobsList: View {
    let reading: MonitorContent
    var language = "en"
    var selected: String? = nil
    var open: ((String) -> Void)? = nil
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if reading.jobsLastKnown {
                Text(text("monitor.jobs.lastKnown")).typeStyle(.body).foregroundStyle(Palette.stale.color)
            }
            if let jobs = reading.jobs {
                if jobs.isEmpty {
                    Text(text("monitor.jobs.none")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
                ForEach(jobs, id: \.id) { job in
                    PadJobRow(job: job, resultsPublished: reading.resultsPublished, selected: selected == job.id, language: language,
                              open: open.map { open in { open(job.id) } })
                }
                if reading.jobsTruncated {
                    Text(text("monitor.jobs.truncated")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Label(text("monitor.jobs.unknown"), systemImage: "questionmark.circle").typeStyle(.body)
                    .foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(CardLayout.margin)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Palette.surface.color)
        .foregroundStyle(Palette.text.color)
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
