#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SignalboxCore
import SwiftUI

// The Mac's remote window (S-83). It names the Studio this viewer was configured to read, by its name and the
// start of its identifier, says whether that Studio is connected or why not, and draws the Studio's published
// numbered slots with the local window's own tiles. Without a reading, or with a reading that publishes no
// numbered pool, the slots read as unknown, in words and a symbol; nothing is drawn as free or idle. The window
// is dark first, as every window of this app is, and lays out as the local window does: the tiles wrap from
// the window's minimum width, and a tile grows no wider than the local window lets one grow.
//
// The model (`MonitorModel`, with the client since S-89) has one refresh session, the remote client's, recovering through `MonitorRecovery` (S-85): after a lost
// connection it shows the last reading last known with its age, backs off, and takes a fresh whole snapshot on reconnect;
// a failure retrying cannot mend says that retrying has stopped and shows no reading. Under the slots the Studio's runners
// and resource waits stand apart, as the local window draws them (S-88, `MonitorQueueView`). The menu-bar meter reads the same session (S-86, `MenuBarFeed`),
// which the app starts, so closing this window leaves it reading. A viewer with its own trust storage (S-84) reaches its setup from the header, and a refusal says
// that the Studio's owner has not approved this viewer or has removed its access.
//
// Below the slots the window lists the Studio's published jobs (S-87, `MonitorJobDetail.swift`). Selecting one opens the
// result the Studio recorded for it beside the list; selecting it again closes it. A selected job the Studio no longer
// publishes says so, and nothing else is opened in its place.
//
// Since S-128 the window is the Studio's own board (`StudioCard`), drawn from the reading alone (`CardContent.viewer`): the
// headline and numbered row, the waiting line, the "Other resources" meters and the merge queues, with the same selection, sheet
// and Compact / Expand command as the Studio's window. Where the Studio's board has this Mac's host, the remote board has the
// Studio it reads, the way to its jobs and their results (which open in place of the board, with a way back) and its setup. The
// sections it does not yet receive say so. Since S-129 its activity chart is the Studio's, from the history the Studio sent; a
// Studio that sent none has no chart, as a board with no history has none.
//
// Since S-130 its "Machines & devices" is the Studio's own section (`MonitorMachinesSection`), drawn by the same rows from the
// machines the Studio sent: the Studio's row, its devices beneath it on their branch, and each Worker's row with the share its link
// carries. Each row opens its detail to read, with no Diagnostics and no way to the Studio's link. A Studio from before S-130 still
// gets the line that says its machines are not sent, and one whose machines did not fit one reply says that instead.
//
// Since S-135 a failure that stops retry (a refusal, another Studio's identity, a protocol this app does not read) replaces every
// panel with one reason and Viewer setup (`MonitorStoppedBoard`): no places, meters, chart, machines, queues, jobs or sheet, here, in
// Compact or on the iPad. Only an authorized reading that lacks machines says the Studio does not send them; with no reading the
// section says it is not read, as the other sections do (B-42).

struct MacMonitorView: View {
    let content: MonitorContent
    var language = "en"
    /// Opens the viewer's setup (S-84). Nil on the test-trust route, which has no setup to open.
    var onSetup: (() -> Void)? = nil
    /// Whether the board offers setup. A capture of a viewer with setup draws the control without an action.
    var offersSetup = false
    /// The published job whose result is open (S-87), by its key.
    var selectedJob: String? = nil
    var onSelectJob: ((String?) -> Void)? = nil
    /// Whether the Studio's jobs and results are open in place of the board (S-128), and how they are opened and closed.
    var jobsShown = false
    var onShowJobs: ((Bool) -> Void)? = nil
    /// A window scrolls what does not fit; a capture runs off the bottom.
    var scrolling = false
    /// The space the board is laid out for (S-128): the window's own size, or a capture's.
    var size: CGSize = CaptureSize.standard.size
    /// The compact meter in place of the board (S-128), as the Studio's own window draws it.
    var compact = false
    /// The compact meter's mark whose details were last closed, ringed until another is chosen.
    var rested: String? = nil
    /// What the header says in place of the connection where the reading is not a live Studio's: the iPad's fixture (S-131).
    var label: String? = nil
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        let card = CardContent.viewer(content)
        Group {
            if let failure = content.stopped {
                MonitorStoppedBoard(failure: failure, header: Self.header(content, language: language, label: label), language: language,
                                    offersSetup: onSetup != nil || offersSetup, onSetup: onSetup, size: size, compact: compact)
            } else if compact {
                #if os(macOS)
                CompactMeter(content: card, language: language, scrolling: scrolling, size: size, rested: rested)
                #endif
            } else if jobsShown || selectedJob != nil {
                jobsPage
            } else {
                StudioCard(content: card, language: language, layout: CardLayout(size: size, scrolling: scrolling))
            }
        }
        .environment(\.boardViewer, viewer)
    }

    /// The remote board's own parts (S-128): the header naming the configured Studio, the host block, the machines it does not
    /// receive, and what it says of pools it did not wholly receive.
    var viewer: BoardViewer {
        BoardViewer(header: Self.header(content, language: language, label: label),
                    host: AnyView(MonitorHostBlock(content: content, language: language, offersSetup: onSetup != nil || offersSetup,
                                                   onSetup: onSetup, onShowJobs: onShowJobs)),
                    machines: AnyView(MonitorMachinesSection(content: content, language: language, scrolling: scrolling)),
                    metersNote: MonitorHostBlock.poolsNote(content).map { key in
                        AnyView(Text(text(key)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true))
                    })
    }

    /// The board's header for a remote reading (S-128): the configured Studio's name, live while it answers, offline while
    /// only a kept reading or none can be shown, and setup needed where only trusting it again can help.
    static func header(_ content: MonitorContent, language: String = "en", label: String? = nil) -> CardHeader {
        let connection: CardHeader.Connection
        switch content.stateKey {
        // A fixture's reading is never called live (S-116): it says what it is where "Live" would be.
        case "monitor.state.connected": connection = label.map { .label($0) } ?? .live
        case "monitor.state.connecting": connection = .connecting
        default: connection = content.retryStopped ? .setup : .offline
        }
        return CardHeader(connection: connection, failing: SourceState.failing(CardContent.viewer(content), language: language).count,
                          studio: content.studioName)
    }

    /// The Studio's published jobs and, beside them, the selected one's recorded result (S-87), opened from the board (S-128).
    private var jobsPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            BoardHeader(header: Self.header(content, language: language, label: label), language: language)
            VStack(alignment: .leading, spacing: 16) {
                Button { onSelectJob?(nil); onShowJobs?(false) } label: {
                    Label(text(MonitorHostBlock.backKey), systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.secondaryText.color)
                .keyboardShortcut(.cancelAction)
                jobs
                if !scrolling { Spacer(minLength: 0) }
            }
            .padding(.top, BoardHeader.gap)
            .padding([.horizontal, .bottom], CardLayout.margin)
        }
        .frame(minWidth: 0, idealWidth: size.width, maxWidth: .infinity, minHeight: 0, idealHeight: size.height, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Palette.text.color)
        .typeStyle(.body)
        .background { Palette.surface.color.ignoresSafeArea() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("monitor.accessibility"))
    }

    /// The published jobs and, beside them, the selected one's recorded result (S-87).
    private var jobs: some View {
        HStack(alignment: .top, spacing: 20) {
            MonitorJobList(content: content, selected: selectedJob, onSelect: onSelectJob, language: language)
                .frame(maxWidth: selectedJob == nil ? .infinity : 380, alignment: .topLeading)
            if let id = selectedJob {
                Divider().overlay(Palette.hairline.color)
                if let detail = Self.detail(content, job: id) {
                    MonitorJobDetail(content: detail, language: language)
                } else {
                    Text(text("monitor.job.gone")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    /// The detail of the selected job as this reading publishes it, or nil when it publishes no such job.
    static func detail(_ content: MonitorContent, job id: String?) -> MonitorJobDetailContent? {
        content.job(id).map {
            MonitorJobDetailContent($0, studioName: content.studioName, studioID: content.studioID,
                                    resultsPublished: content.resultsPublished, lastKnown: content.jobsLastKnown)
        }
    }
}

extension PoolMotion {
    /// What a viewer's two readings show to have changed (S-132): the places that filled and drained, compared as the Studio's own
    /// window compares its pools, for the board's own fills and drains to draw. A viewer is sent no holder's process and no ticket's
    /// name (its tickets are numbered by their position on the Studio), so it names no admission and keeps no tickets before: two
    /// anonymous entries are never joined, by label or by position. A kept reading on either side compares nothing.
    static func viewer(from before: MonitorContent?, to now: MonitorContent?) -> Changes {
        changes(from: before.flatMap { CardContent.viewer($0).resources }, to: now.flatMap { CardContent.viewer($0).resources })
    }
}

extension CardContent {
    /// The Studio's board as a remote reading draws it (S-128): its pools, its waits and runners and the jobs its places link
    /// to, rebuilt from what the Studio sent alone. No reading is the board's unknown state; a Studio that sent no runners is
    /// unread there. Nothing of this Mac's own enters it: no devices, link, history or local service state. The activity chart
    /// (S-129) is drawn from the history the Studio sent, as its own board draws it; with none sent there is no chart.
    static func viewer(_ content: MonitorContent) -> CardContent {
        var card = CardContent(headerKey: "monitor.title", headerSymbol: "desktopcomputer", statusKey: content.stateKey, detailKey: content.stateKey,
                               noteKey: "", footerKey: "monitor.footer", accessibilityKey: "monitor.accessibility", symbol: "desktopcomputer")
        card.resources = content.resources ?? .notObserved
        card.queues = content.queues ?? .notObserved
        card.inspector = content.linkedJobs
        card.history = content.history
        card.destination = .overview
        return card
    }
}

/// The remote board's host block (S-128), under the meters where the Studio's own board has its host: the Studio this viewer
/// was configured to read, by name and the start of its identifier, and its connection; why there is no reading where there is
/// none; the way to the Studio's jobs and the results it recorded; and the viewer's setup where it has one.
struct MonitorHostBlock: View {
    let content: MonitorContent
    var language = "en"
    var offersSetup = false
    var onSetup: (() -> Void)? = nil
    var onShowJobs: ((Bool) -> Void)? = nil
    /// The iPad's board, which scrolls (S-131): a row whose words do not fit one line puts what it says at its end under its title,
    /// each whole. A Mac window never sets it.
    @Environment(\.boardGrows) private var grows
    static let jobsKey = "board.viewer.jobs"
    static let jobsCountKey = "board.viewer.jobs.count"
    static let jobsOpenKey = "board.viewer.jobs.open"
    static let setupKey = "board.viewer.setup"
    static let backKey = "board.viewer.back"
    static let poolsPartialKey = "board.viewer.pools.partial"
    static let poolsUnknownKey = "board.viewer.pools.unknown"
    static let machinesKey = "board.viewer.machines"
    static let machinesWithheldKey = "board.viewer.machines.withheld"
    static let machinesPartialKey = "board.viewer.machines.partial"
    /// The machines of no reading (S-135, B-42): not read, as the board's other sections say, never the older Studio's line.
    static let machinesUnreadKey = "board.viewer.machines.unread"
    /// Every `board.viewer.*` key, and those whose entry is a plural.
    static let keys = [jobsKey, jobsCountKey, jobsOpenKey, setupKey, backKey, poolsPartialKey, poolsUnknownKey, machinesKey, machinesWithheldKey,
                       machinesPartialKey, machinesUnreadKey] + MonitorStoppedBoard.keys
    static let pluralKeys: Set<String> = [jobsCountKey]
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    /// What the board says under the meters of pools it did not wholly receive: a reading whose other pools were cut says it is
    /// partial, and one that sent none, or withheld them to fit one reply, says they are unknown. Nil with no reading at all,
    /// where the meters already say they were not read.
    static func poolsNote(_ content: MonitorContent) -> String? {
        guard content.resources != nil else { return nil }
        switch content.otherPools {
        case .complete: return nil
        case .partial: return poolsPartialKey
        case .unknown: return poolsUnknownKey
        }
    }
    /// What the jobs row says at its trailing edge: how many jobs the Studio publishes, or that they are unknown.
    static func jobsSummary(_ content: MonitorContent, language: String = "en") -> String {
        guard let jobs = content.jobs else { return PreviewStrings.text("monitor.jobs.unknown", language: language) }
        return ResourceText.count(jobsCountKey, jobs.count, language: language)
    }
    /// The connection's words in their role: secondary while it answers, the stale role for a kept reading, caution otherwise.
    static func stateRole(_ content: MonitorContent) -> Palette {
        content.connected ? .secondaryText : content.stateKey == "monitor.state.lastKnown" ? .stale : .caution
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The Studio and its state on one line where both fit whole, else the state under it: never cut (S-126).
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    studio
                    Spacer(minLength: 8)
                    state.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    studio
                    state.fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            row(text(Self.jobsKey), trailing: Self.jobsSummary(content, language: language), hint: text(Self.jobsOpenKey)) { onShowJobs?(true) }
            if offersSetup {
                row(text(Self.setupKey), trailing: nil, hint: nil) { onSetup?() }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    private var studio: some View {
        // The identifier under the name where both do not fit one line: the iPad's narrow window at the largest text (S-131).
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) { studioName; studioID }
            VStack(alignment: .leading, spacing: 2) { studioName; studioID }
        }
    }
    private var studioName: some View {
        Label(content.studioName, systemImage: "desktopcomputer").typeStyle(.title).fixedSize()
    }
    private var studioID: some View {
        Text(verbatim: content.studioID).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color).fixedSize()
    }
    private var state: some View {
        Text(PreviewStrings.text(content.stateKey, language: language)).typeStyle(.body).foregroundStyle(Self.stateRole(content).color)
    }
    /// One plain row that opens something: its words, what it says at its trailing edge and a chevron.
    private func row(_ title: String, trailing: String?, hint: String?, action: @escaping () -> Void) -> some View {
        let line = HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title).lineLimit(1)
            Spacer(minLength: 8)
            if let trailing { Text(verbatim: trailing).foregroundStyle(Palette.secondaryText.color).lineLimit(1) }
            Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
        }
        return Button(action: action) {
            Group {
                if grows {
                    ViewThatFits(in: .horizontal) {
                        line
                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: title).fixedSize(horizontal: false, vertical: true)
                                if let trailing { Text(verbatim: trailing).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true) }
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    line
                }
            }
            .typeStyle(.body)
            .frame(minHeight: ResourceMetersView.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([title, trailing].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(hint ?? "")
    }
}

/// The machines section of a remote board (S-130): the Studio's own section drawn from the machines it sent, its Studio row, its devices
/// beneath it and each Worker's row, read only. With no reading, from a Studio that sends no machines, or where they did not fit one
/// reply, the section says so rather than draw an empty or idle track.
struct MonitorMachinesSection: View {
    let content: MonitorContent
    var language = "en"
    var scrolling = false
    /// What the section draws for this reading: the Studio's track with its devices and the Workers' tracks, or the line said instead.
    enum Shown: Equatable {
        case tracks(studio: MachineTrack, workers: [MachineTrack], partial: Bool)
        case note(String)
    }
    static func shown(_ content: MonitorContent) -> Shown {
        // No authorized reading of this Studio: not read. Only a reading that came without machines is a Studio that does not send them.
        guard let resources = content.resources else { return .note(MonitorHostBlock.machinesUnreadKey) }
        guard let machines = content.machines else { return .note(MonitorHostBlock.machinesKey) }
        if machines.withheld { return .note(MonitorHostBlock.machinesWithheldKey) }
        var studio = machines.studio(resources)
        studio.history = content.history
        return .tracks(studio: studio, workers: machines.tracks, partial: machines.truncated)
    }
    var body: some View {
        switch Self.shown(content) {
        case .tracks(let studio, let workers, let partial):
            VStack(alignment: .leading, spacing: 0) {
                MachinesView(track: studio, language: language, scrolling: scrolling, workers: workers, readOnly: true)
                if partial {
                    Text(PreviewStrings.text(MonitorHostBlock.machinesPartialKey, language: language)).typeStyle(.body)
                        .foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
            }
        case .note(let key):
            MonitorMachinesNote(language: language, key: key)
        }
    }
}

extension MonitorMachinesSection {
    /// The section's rows as they are spoken, in the order drawn: the Studio, its devices, then each Worker; or the line it says instead.
    static func spoken(_ content: MonitorContent, language: String = "en") -> [String] {
        switch shown(content) {
        case .tracks(let studio, let workers, let partial):
            let rows = MachineRows(studio, language: language)
            return [rows.studio.spoken] + rows.devices.map(\.spoken) + workers.map { MachineRows.worker($0, language: language).spoken }
                + (partial ? [PreviewStrings.text(MonitorHostBlock.machinesPartialKey, language: language)] : [])
        case .note(let key): return [PreviewStrings.text(key, language: language)]
        }
    }
}

extension MonitorMachines {
    /// The Studio's track as its own board draws it under the row (S-123): its pools from the reading, and on its branch the devices it
    /// sent beneath it, each by its key and called by the name the Studio gave it. Devices hung from anything else are not drawn.
    func studio(_ resources: ResourceRowsContent) -> MachineTrack {
        var track = StudioCard.belowTheRow(MachineTrack.studio(resources, devices: deviceContent))
        track.branch?.names = Dictionary(deviceRows.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
        return track
    }
    /// The devices the Studio hung from itself, in its order.
    var deviceRows: [MonitorDevice] { (devices?.rows ?? []).filter { $0.host == Self.studioKey } }
    /// The Studio's device source rebuilt from what was sent alone, each device under its key: no UDID, process or ticket, because none
    /// was sent. A Studio that observes no devices is the board's unread source, as on the Studio.
    var deviceContent: PhysicalDeviceContent {
        guard let devices else { return .notObserved }
        return PhysicalDeviceContent(state: devices.state, reason: devices.cause, lastKnown: devices.lastKnown, ageSeconds: devices.ageSeconds, host: nil,
                                     claims: devices.claims, claimsSource: devices.claimsSource, inventory: devices.inventory,
                                     inventoryAgeSeconds: devices.inventoryAgeSeconds, lockAsked: devices.lockAsked, devices: deviceRows.map { row in
            let holder = row.holder.map {
                PhysicalDeviceContent.Owner(state: $0.state, label: $0.label, liveness: $0.liveness, ageSeconds: $0.ageSeconds, processID: nil,
                                            order: nil, position: nil)
            }
            let waiter = PhysicalDeviceContent.Owner(state: "waiting", label: nil, liveness: nil, ageSeconds: nil, processID: nil, order: nil, position: nil)
            return PhysicalDeviceContent.Device(id: row.key, aliases: row.aliases, configured: row.configured, pool: "physical_device", state: row.state,
                                                connection: row.connection, readiness: row.readiness, lock: row.lock, name: row.deviceName,
                                                model: row.model, osVersion: row.osVersion, connectionState: row.connectionState, transport: nil,
                                                developerMode: row.developerMode, lastKnownState: row.lastKnownState,
                                                lastKnownAgeSeconds: row.lastKnownAgeSeconds, claim: row.claim, lease: row.lease, holder: holder,
                                                waitingState: row.waitingState, waiting: Array(repeating: waiter, count: max(0, min(row.waiting, 99))))
        })
    }
    /// Each Worker's track as the Studio's board draws it (S-124), in the Studio's order and keyed by the Worker's key, never its name,
    /// with the share sent beneath that key and nothing else: a Worker with none has no share, whatever its readiness says.
    var tracks: [MachineTrack] {
        let shares = self.shares
        return (workers ?? []).map { worker in
            let row = WorkerCardRow(host: worker.name, state: worker.state, acceptsNewWork: worker.acceptsNewWork, blockers: worker.blockers,
                                    lease: worker.lease, requirementsMismatched: worker.requirementsMismatched, lastKnownState: worker.lastKnownState,
                                    ageSeconds: worker.ageSeconds, power: worker.power, places: worker.places.map { .init(pool: $0.pool, count: $0.count) },
                                    capabilities: nil, link: worker.link, requirementsSent: worker.requirementsSent)
            // A share names only what a viewer was sent: the run, partition and generation stay on the Studio.
            let assignment = shares[worker.key].map {
                WorkerAssignment(host: worker.name, run: "", partition: "", generation: 0, phase: $0.phase, project: $0.project, kind: $0.kind,
                                 ageSeconds: $0.ageSeconds)
            }
            return MachineTrack(id: MachineTrack.workerPrefix + worker.key, nameKey: worker.name, symbol: MachineTrack.workerSymbol, broken: false,
                                blocks: [], allowances: [], branch: nil, source: .notObserved, worker: row, assignment: assignment)
        }
    }
}

/// The line a remote board's machines section says in place of its rows: a Studio from before S-130 does not send them, one whose
/// machines would not fit one reply withheld them, and with no reading they are not read. Never an empty or idle track.
struct MonitorMachinesNote: View {
    var language = "en"
    var key = MonitorHostBlock.machinesKey
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(PreviewStrings.text(MachineRows.titleKey, language: language)).tracking(-0.35).typeStyle(.title).lineLimit(1)
                .padding(.top, ResourceMetersView.headingTop).padding(.bottom, ResourceMetersView.headingBottom)
                .accessibilityAddTraits(.isHeader)
            Label(PreviewStrings.text(key, language: language), systemImage: "questionmark.circle")
                .typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// A remote board once retry has stopped (S-135): the header naming the configured Studio, then, in place of every panel, the one
/// reason retry stopped and the way to Viewer setup. Nothing the Studio sent before is drawn, and nothing is drawn unknown, free or
/// idle in its place: there is no reading to describe. The same on the Mac, in Compact and on the iPad.
struct MonitorStoppedBoard: View {
    let failure: MonitorFailure
    let header: CardHeader
    var language = "en"
    /// Whether setup is offered: a capture of a viewer with setup draws the control without an action.
    var offersSetup = false
    var onSetup: (() -> Void)? = nil
    var size: CGSize = CaptureSize.standard.size
    /// The compact window's header (S-128): the Studio and Expand, with no wordmark, so it fits the meter's narrow window.
    var compact = false
    static let wrongStudioKey = "board.viewer.stopped.wrongStudio"
    static let incompatibleKey = "board.viewer.stopped.incompatible"
    static let setupOpenKey = "board.viewer.setup.open"
    static let keys = [wrongStudioKey, incompatibleKey, setupOpenKey]
    /// The widest the reason runs, so a wide window still reads it as one short paragraph.
    static let width: CGFloat = 520
    /// The one sentence that says why, and what to do in setup.
    static func reasonKey(_ failure: MonitorFailure) -> String {
        switch failure {
        case .wrongStudio: wrongStudioKey
        case .incompatible: incompatibleKey
        case .refused, .unreachable, .unreadable: "monitor.refused.detail"
        }
    }
    static func symbol(_ failure: MonitorFailure) -> String {
        failure == .incompatible ? "exclamationmark.triangle" : "lock.slash"
    }
    /// What the board says below its header, in order: the state, the reason, and Viewer setup where it is offered.
    static func words(_ failure: MonitorFailure, offersSetup: Bool, language: String = "en") -> [String] {
        [failure.key, reasonKey(failure)].map { PreviewStrings.text($0, language: language) }
            + (offersSetup ? [PreviewStrings.text(MonitorHostBlock.setupKey, language: language)] : [])
    }
    @Environment(\.boardGrows) private var grows
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BoardHeader(header: header, language: language, compact: compact)
            VStack(alignment: .leading, spacing: 16) {
                // The state and its reason are one element, spoken together; Viewer setup is the one control.
                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        Text(text(failure.key)).typeStyle(.title).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: Self.symbol(failure)).foregroundStyle(Palette.caution.color)
                    }
                    Text(text(Self.reasonKey(failure))).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                if offersSetup {
                    Button(text(MonitorHostBlock.setupKey)) { onSetup?() }
                        .buttonStyle(SetupButtonStyle(prominent: true, minHeight: grows ? 44 : nil))
                        .accessibilityHint(text(Self.setupOpenKey))
                }
            }
            .frame(maxWidth: Self.width, alignment: .leading)
            .padding(.top, BoardHeader.gap + 16)
            .padding([.horizontal, .bottom], CardLayout.margin)
        }
        .frame(minWidth: 0, idealWidth: size.width, maxWidth: .infinity, minHeight: 0, idealHeight: size.height, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Palette.text.color)
        .typeStyle(.body)
        .background { Palette.surface.color.ignoresSafeArea() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("monitor.accessibility"))
    }
}

// The Mac's window, its capture and its launch. The iPad (S-131) draws the same board in its own navigation (PadDashboard.swift).
#if os(macOS)
/// The remote window, refreshed by the app's one session (S-83), laid out as the Studio's own board for the window's size, with
/// its Compact / Expand command (S-128): the header's and the View menu's run one value, as on the Studio. A selected place opens
/// its details as the board's sheet; the selection follows each new reading and clears when its place is gone, so a refusal or
/// another Studio clears it. Closing the window stops nothing: the menu-bar meter reads the same session.
struct MacMonitorWindow: View {
    @ObservedObject var model: MonitorModel
    var onSetup: (() -> Void)? = nil
    var size: CGSize = WindowLayout.first.size
    var compact: CompactMode? = nil
    var compacted = false
    @State private var selectedJob: String?
    @State private var jobsShown = false
    @State private var selection: SlotSelection?
    @State private var rested: String?
    /// What the last reading changed against the one before (S-132): the board's fills and drains travel from it.
    @State private var changes = PoolMotion.Changes.none
    @FocusState private var region: ViewShortcut.Region?
    private var command: CompactCommand? { compact.map { CompactCommand(mode: $0, on: compacted) } }
    /// The selection a new reading leaves: the same place while the reading still has it, else none.
    static func kept(_ selection: SlotSelection?, after content: MonitorContent) -> SlotSelection? {
        selection?.following(CardContent.viewer(content).resources)
    }
    /// The jobs page and result a new reading leaves open (S-135): as they were, unless retry has stopped, which closes both, so
    /// nothing the Studio sent before stays on screen.
    static func jobs(shown: Bool, selected: String?, after content: MonitorContent) -> (shown: Bool, selected: String?) {
        content.retryStopped ? (false, nil) : (shown, selected)
    }
    var body: some View {
        MacMonitorView(content: model.content, onSetup: onSetup, selectedJob: selectedJob, onSelectJob: { selectedJob = $0 },
                       jobsShown: jobsShown, onShowJobs: { jobsShown = $0 }, scrolling: true, size: size, compact: compacted, rested: rested)
            .environment(\.slotSelection, selection)
            .environment(\.selectSlot, { key in selection = SlotSelection.select(key, in: CardContent.viewer(model.content).resources); rested = nil })
            .environment(\.dismissSlotSelection, {
                if compacted { rested = CompactMeter.resting(after: selection) }
                selection = nil
            })
            .onChange(of: model.content) { old, new in
                selection = Self.kept(selection, after: new)
                (jobsShown, selectedJob) = Self.jobs(shown: jobsShown, selected: selectedJob, after: new)
                changes = PoolMotion.viewer(from: old, to: new)
            }
            .environment(\.poolChanges, changes)
            .environment(\.focusRegion, $region)
            .environment(\.compactToggle, command?.toggle)
            .focusedSceneValue(\.compactCommand, command)
            .navigationTitle(PreviewStrings.text("monitor.title"))
            .onAppear { model.start() }
    }
}

/// A headless capture of the remote window: one read, one still, written where the launcher points it.
@MainActor enum MonitorCapture {
    /// Since S-128 a capture is the board at the local capture's size, or the size given, so a remote still and a local one of
    /// the same reading compare region for region. `compact` draws the compact meter; `select` opens a place's details.
    static func png(_ content: MonitorContent, language: String = "en", appearance: CaptureAppearance = .unspecified,
                    size given: CaptureSize? = nil, offersSetup: Bool = false, selectedJob: String? = nil, compact: Bool = false,
                    select: String? = nil) throws -> Data {
        let size = given ?? (compact ? WindowLayout.meter : .standard)
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let drawing = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)!
        let selection = try select.map { key in
            guard let selected = SlotSelection.select(key, in: CardContent.viewer(content).resources) else { throw PreviewError.invalidSelection }
            return selected
        }
        let view = MacMonitorView(content: content, language: language, offersSetup: offersSetup, selectedJob: selectedJob,
                                  size: size.size, compact: compact)
            .environment(\.slotSelection, selection)
            .frame(width: size.size.width, height: size.size.height)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        drawing.performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(renderer.nsImage) } }
        return try encoded.get()
    }
    /// Blocks the launching thread for one read, off the main actor, as the service capture does.
    static func readOnce(_ client: MonitorClient) -> MonitorConnection {
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached { box.connection = await client.read(); done.signal() }
        done.wait()
        return box.connection
    }
    private final class Box: @unchecked Sendable { var connection = MonitorConnection.connecting }
    /// What the picture shows, in words: the Studio as configured, the connection's state and each tile's own text, so a
    /// capture can be compared with what the service was given. A frame of a sequence (S-85) also names itself, the
    /// pool's age and whether the session is still retrying. The queues (S-88) are said per runner and per wait: identity,
    /// state, age and what each line of the picture says, spoken as VoiceOver speaks it.
    /// With jobs published (S-87) it lists each job's key, title and result, and a selected job's detail as drawn.
    static func summary(_ content: MonitorContent, frame: String? = nil, selectedJob: String? = nil) throws -> Data {
        struct Tile: Encodable { let id: String; let state: String; let title: String?; let status: String?; let spoken: String }
        struct Job: Encodable { let id: String; let title: String; let provenance: String; let run: String?; let candidateTree: String?; let result: String; let spoken: String }
        struct Claim: Encodable { let claim: String; let state: String }
        struct Share: Encodable { let host: String; let state: String; let partitions: Int; let complete: Int; let executed: Int; let failed: Int; let skipped: Int }
        struct Detail: Encodable {
            let job: String; let published: Bool; let result: String?; let resultText: String?; let recordedBy: String?; let run: String?
            let candidateTree: String?; let verdict: String?; let claims: [Claim]?; let shares: [Share]?; let notices: [String]?; let spoken: String
        }
        struct Runner: Encodable {
            let owner: String; let state: String; let runner: String?; let version: String?; let ageSeconds: Int?; let lastKnown: Bool
            let batch: String?; let gateSlots: [String]?; let waiting: [String]?; let held: [String]?; let lastRed: String?
            let prose: String?; let spoken: String
        }
        struct Wait: Encodable { let lane: String; let pool: String; let state: String; let ageSeconds: Int?; let spoken: String }
        struct Drawn: Encodable {
            let studio: String; let studioID: String; let state: String; let pool: String?; let slotsUnknown: Bool; let tiles: [Tile]
            let frame: String?; let poolAgeSeconds: Int?; let retrying: Bool?
            let jobsUnknown: Bool; let jobsLastKnown: Bool?; let jobs: [Job]?; let detail: Detail?
            let queuesUnknown: Bool; let runners: [Runner]?; let waits: [Wait]?; let waitsState: String?
            let board: Board
            /// What the board says in place of its panels once retry has stopped (S-135): the state, the reason and Viewer setup.
            let stopped: [String]?
        }
        /// The board as drawn (S-128): its header, headline, waiting line, meters, runner rows, which places link to a job, and
        /// how much of the other pools the reading carried.
        struct Meter: Encodable { let name: String; let count: String; let segments: [String] }
        struct Board: Encodable {
            let header: [String]; let headline: String; let waiting: String; let meters: [Meter]; let metersNote: String?
            let runners: [String]; let links: [String: String]; let otherPools: String
            /// Each machine row as it is spoken, the Studio's first and each device under it, then each Worker (S-130); or the line said instead.
            let machines: [String]
        }
        let card = CardContent.viewer(content)
        let resources = card.resources ?? .notObserved
        let board = Board(header: MacMonitorView.header(content).words(),
                          headline: ResourceRows.headline(resources).spoken,
                          waiting: WaitingLine.line(card.queues, numbered: resources.headlinePool).spoken(showing: Int.max),
                          meters: ResourceMeters(resources).rows.map { Meter(name: $0.name, count: $0.count, segments: $0.segments.map(\.state.rawValue)) },
                          metersNote: MonitorHostBlock.poolsNote(content).map { PreviewStrings.text($0) },
                          runners: RunnerSummary.summaries(card.queues ?? .notObserved).map(\.spoken), links: content.links,
                          otherPools: content.otherPools.rawValue, machines: MonitorMachinesSection.spoken(content))
        let jobs = content.jobs?.map { job -> Job in
            let row = MonitorJobDetailContent.row(job)
            return Job(id: job.id, title: JobRowView.title(row), provenance: job.provenance, run: job.run, candidateTree: job.candidateTree,
                       result: MonitorJobDetailContent.resultKey(job, resultsPublished: content.resultsPublished),
                       spoken: MonitorJobList.spoken(job, resultsPublished: content.resultsPublished))
        }
        let detail = selectedJob.map { id -> Detail in
            guard let shown = MacMonitorView.detail(content, job: id) else {
                return Detail(job: id, published: false, result: nil, resultText: nil, recordedBy: nil, run: nil, candidateTree: nil, verdict: nil,
                              claims: nil, shares: nil, notices: nil, spoken: PreviewStrings.text("monitor.job.gone"))
            }
            let proof = shown.showsProof ? shown.job.result : nil
            return Detail(job: id, published: true, result: shown.resultKey, resultText: PreviewStrings.text(shown.resultKey),
                          recordedBy: proof.map { _ in String(format: PreviewStrings.text("monitor.result.recordedBy"), shown.studioName, shown.studioID) },
                          run: proof?.run, candidateTree: proof?.candidateTree, verdict: proof?.verdict,
                          claims: proof.map { _ in shown.claims.map { Claim(claim: $0.key, state: $0.state) } },
                          shares: proof.map { _ in shown.shares.map {
                              Share(host: $0.share.host, state: $0.share.state, partitions: $0.share.partitions, complete: $0.share.complete,
                                    executed: $0.share.executed, failed: $0.share.failed, skipped: $0.share.skipped)
                          } },
                          notices: proof.map { _ in shown.notices.map(\.code) }, spoken: shown.spoken())
        }
        let queues = content.queues
        let runners = queues?.merge.map { queue in
            Runner(owner: queue.owner, state: queue.state, runner: queue.runnerState, version: queue.runnerVersion, ageSeconds: queue.ageSeconds,
                   lastKnown: queue.lastKnown, batch: QueuesView.batchLine(queue), gateSlots: queue.heldPlaces,
                   waiting: queue.waiting, held: queue.held?.map { $0.branch + " < " + $0.behind },
                   lastRed: QueuesView.lastRedLines(queue)?.spoken.joined(separator: " · "), prose: QueuesView.proseLine(queue)?.text,
                   spoken: QueuesView.accessibilityText(queue))
        }
        let waits = queues?.waits.map { Wait(lane: $0.lane, pool: $0.pool, state: $0.state, ageSeconds: $0.ageSeconds, spoken: QueuesView.accessibilityText($0)) }
        let drawn = Drawn(studio: content.studioName, studioID: content.studioID, state: PreviewStrings.text(content.stateKey),
                          pool: content.poolState, slotsUnknown: content.slotsUnknown,
                          tiles: content.tiles.map { Tile(id: $0.id, state: $0.state.rawValue, title: $0.title, status: $0.status, spoken: $0.spoken) },
                          frame: frame, poolAgeSeconds: frame == nil ? nil : content.poolAgeSeconds, retrying: frame == nil ? nil : !content.retryStopped,
                          jobsUnknown: content.jobs == nil, jobsLastKnown: content.jobs == nil ? nil : content.jobsLastKnown, jobs: jobs, detail: detail,
                          queuesUnknown: queues == nil, runners: runners, waits: waits,
                          waitsState: queues.map { SourceState.waits($0)?.words() ?? $0.resourceState }, board: board,
                          stopped: content.stopped.map { MonitorStoppedBoard.words($0, offersSetup: true) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(drawn)
    }
    /// Writes the picture to the destination: standard output, one of the launcher's inherited descriptors, or a file.
    static func write(_ data: Data, to destination: URL) throws {
        if destination.path == "/dev/stdout" { try FileHandle.standardOutput.write(contentsOf: data) }
        else if destination.path.hasPrefix("/dev/fd/"), let descriptor = Int32(destination.lastPathComponent), descriptor >= 3 {
            try FileHandle(fileDescriptor: descriptor).write(contentsOf: data)
        }
        else { try data.write(to: destination, options: .atomic) }
    }
    /// `--capture-frames` (S-85): one recovering session drawn once per line read from `lines`, the line naming the frame.
    /// Each frame takes one read through recovery, or none once retry has stopped, then goes to the next descriptor from 3,
    /// and its words to standard output. Returns how many frames were drawn: fewer than asked when the lines ran out.
    static func frames(_ client: MonitorClient, count: Int, appearance: CaptureAppearance = .unspecified,
                       clock: any MonotonicClock = SystemMonotonicClock(), lines: () -> String? = { readLine() },
                       picture: (Int) -> URL = { URL(fileURLWithPath: "/dev/fd/\(3 + $0)") },
                       words: (Data) throws -> Void = { try FileHandle.standardOutput.write(contentsOf: $0) }) throws -> Int {
        var recovery = MonitorRecovery()
        for index in 0..<count {
            guard let name = lines() else { return index }
            if let ticket = recovery.begin() { recovery.receive(readOnce(client), ticket: ticket, at: clock.nowNanoseconds()) }
            let content = MonitorContent(recovery.connection(at: clock.nowNanoseconds()), studio: client.trust.studio)
            try write(try png(content, appearance: appearance), to: picture(index))
            try words(try summary(content, frame: name) + Data("\n".utf8))
        }
        return count
    }
}

/// A viewer with its own trust storage (S-84): its setup and, while the selected Studio is ready, one refresh session reading
/// that Studio at the endpoint the viewer chose. A change of Studio ends the old session before the new one reads.
@MainActor final class MonitorViewerSession: ObservableObject {
    let setup: MonitorSetupModel
    @Published private(set) var model: MonitorModel?
    @Published var showingSetup = false
    private let transport: (MonitorEndpoint) -> any MonitorTransport
    init(setup: MonitorSetupModel, transport: @escaping (MonitorEndpoint) -> any MonitorTransport = { MonitorTCPTransport($0) }) {
        self.setup = setup; self.transport = transport
    }
    /// The client the selected Studio is read with, or nil while setup is not ready.
    var client: MonitorClient? {
        guard let trust = setup.trust, let endpoint = setup.selected?.endpoint else { return nil }
        return MonitorClient(trust: trust, transport: transport(endpoint))
    }
    /// Reads whatever setup now selects, and nothing while setup is not ready.
    func rebuild() {
        model?.stop()
        model = client.map { MonitorModel(client: $0) }
        model?.start()
        showingSetup = model == nil
    }

    /// `--monitor-viewer`: the setup restored from the store folder and its isolated Keychain, then the offered enrollment
    /// or the selection applied. With `--capture` it draws the setup, or one reading of the ready Studio, and exits.
    static func launch(_ launch: MonitorViewerLaunch) -> MonitorViewerSession {
        if launch.capture != nil { SystemLinkKeychain.refusePrompts() }
        guard let keychain = MonitorIsolatedKeychain.open(folder: launch.store) else {
            fputs("Monitor viewer store could not be opened\n", stderr); exit(2)
        }
        let setup = MonitorSetupModel(store: FileMonitorConfigurationStore(url: launch.store.appendingPathComponent("studios.json")),
                                      keychain: SystemMonitorKeychain(target: keychain))
        setup.restore()
        if let select = launch.select { setup.select(select) }
        if let enrollment = launch.enrollment {
            setup.offer(file: enrollment, endpoint: launch.endpoint)
            if launch.confirm { setup.confirm() }
        }
        let session = MonitorViewerSession(setup: setup)
        guard let destination = launch.capture else { session.rebuild(); return session }
        let picture: Data, drawn: Data
        do {
            // An offered enrollment shows the setup as it now stands; a ready Studio is read once; anything else is setup.
            if launch.enrollment == nil, let client = session.client {
                let content = MonitorContent(MonitorCapture.readOnce(client), studio: client.trust.studio)
                picture = try MonitorCapture.png(content, appearance: launch.appearance, offersSetup: true)
                drawn = try MonitorCapture.summary(content)
            } else {
                let content = MonitorSetupContent(setup.state, configuration: setup.configuration)
                picture = try MonitorSetupCapture.png(content, appearance: launch.appearance)
                drawn = try MonitorSetupCapture.summary(content)
            }
            try MonitorCapture.write(picture, to: destination)
            try (destination.path == "/dev/stdout" ? FileHandle.standardError : .standardOutput).write(contentsOf: drawn + Data("\n".utf8))
        } catch { fputs("Native capture failed\n", stderr); exit(1) }
        exit(0)
    }
}

/// The viewer's window: the remote window while a Studio is ready, with its setup a sheet away; the setup itself otherwise.
struct MonitorViewerWindow: View {
    @ObservedObject var session: MonitorViewerSession
    /// The window's size and compact mode (S-128), which the board takes.
    var size: CGSize = WindowLayout.first.size
    var compact: CompactMode? = nil
    var compacted = false
    var body: some View {
        Group {
            if let model = session.model {
                // A change of Studio is a new session: the window starts afresh, with no place or job selected (S-128).
                MacMonitorWindow(model: model, onSetup: { session.showingSetup = true }, size: size, compact: compact, compacted: compacted)
                    .id(ObjectIdentifier(model))
                    .sheet(isPresented: $session.showingSetup) {
                        MonitorSetupWindow(setup: session.setup, done: { session.showingSetup = false }, ready: session.rebuild)
                    }
            } else {
                MonitorSetupWindow(setup: session.setup, done: nil, ready: session.rebuild)
            }
        }
        .navigationTitle(PreviewStrings.text("monitor.title"))
    }
}
#endif
