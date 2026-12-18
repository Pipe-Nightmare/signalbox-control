import Foundation
import SignalboxCore
import SwiftUI
import Testing
import UIKit
@testable import SignalboxControlPad

// S-89, S-131: an iPad reads the Studio and draws the Studio's own board. These run hosted in the iPad app, so every type here is
// the iPad target's own compile of the shared client, reading and board. Every reply comes from a scripted or fixture transport,
// every time from an injected clock, and the loop's wait is a pause the test controls: nothing reads a real Studio and no test
// sleeps for the interval.
//
// `SIGNALBOX_PAD_CAPTURES` (passed to the runner as `TEST_RUNNER_SIGNALBOX_PAD_CAPTURES`) names a folder for the board's
// captures: landscape, narrow, the largest text, last known and refused, each dark and light. Without it they are drawn and
// checked but not written.

private let languages = ["en", "es", "de", "fr", "ja"]
private let studio = PadFixture.studio
private let second: UInt64 = 1_000_000_000
private let landscape = CGSize(width: 1024, height: 768)
private let narrow = CGSize(width: 375, height: 812)
private let utc = TimeZone(identifier: "UTC") ?? .current

private final class StepClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock()
    private var now: UInt64 = 7_000 * second
    func nowNanoseconds() -> UInt64 { lock.withLock { now } }
    func advance(seconds: UInt64) { lock.withLock { now += seconds * second } }
}
/// Answers every read with the fixture snapshot, or a refusal once told to, and counts the reads.
private final class Counting: MonitorTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var refusing = false
    var reads: Int { lock.withLock { count } }
    func refuse() { lock.withLock { refusing = true } }
    func exchange(_ request: Data) async throws -> Data {
        let refuse = lock.withLock { count += 1; return refusing }
        return try JSONEncoder().encode(refuse ? MonitorReply(MonitorRefusal.unauthorized) : MonitorReply(PadFixture.snapshot))
    }
}
/// Answers each read from a script, in order: a snapshot, or nil for a Studio that does not answer; unreachable once it runs out.
private final class Scripted: MonitorTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [MonitorSnapshot?]
    init(_ replies: [MonitorSnapshot?]) { self.replies = replies }
    func exchange(_ request: Data) async throws -> Data {
        let next: MonitorSnapshot?? = lock.withLock { replies.isEmpty ? .none : .some(replies.removeFirst()) }
        guard case .some(.some(let snapshot)) = next else { throw MonitorTransportError.unreachable }
        return try JSONEncoder().encode(MonitorReply(snapshot))
    }
}
private final class MemoryKeychain: MonitorCredentialKeychain, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UUID: String] = [:]
    func credential(studio: UUID) throws -> String? { lock.withLock { items[studio] } }
    func store(_ credential: String, studio: UUID) throws { lock.withLock { items[studio] = credential } }
    func remove(studio: UUID) throws { _ = lock.withLock { items.removeValue(forKey: studio) } }
}
private final class MemoryStore: MonitorConfigurationStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: MonitorViewerConfiguration?
    func load() throws -> MonitorViewerConfiguration? { lock.withLock { kept } }
    func save(_ configuration: MonitorViewerConfiguration) throws { lock.withLock { kept = configuration } }
}
/// A pause that never ends on its own: each loop reads once and then waits here until it is cancelled.
private let parked: @Sendable (Duration) async -> Void = { _ in
    while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
}
/// Waits, by yielding, until the transport has been read `count` times. Fails rather than hangs.
@MainActor private func settle(_ transport: Counting, reads count: Int) async throws {
    for _ in 0..<500 where transport.reads < count { try await Task.sleep(for: .milliseconds(2)) }
    try #require(transport.reads == count)
    // The reply is applied on the main actor after the read: let it land.
    for _ in 0..<10 { await Task.yield() }
}
private func enrollment() -> MonitorEnrollment {
    MonitorEnrollment(studio: studio, viewer: PadFixture.trust.viewer, credential: PadFixture.trust.credential)
}
private func capture(_ name: String, _ data: Data) throws {
    guard let folder = ProcessInfo.processInfo.environment["SIGNALBOX_PAD_CAPTURES"], !folder.isEmpty else { return }
    let url = URL(fileURLWithPath: folder, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try data.write(to: url.appendingPathComponent(name))
}
/// The board at a size in both appearances, written as `<name>-<appearance>.png`. Returns the dark one's height.
@MainActor @discardableResult private func both(_ name: String, _ content: PadDashboardContent, size: CGSize, textSize: DynamicTypeSize = .large,
                                                navigation: PadNavigation = PadNavigation(), whole: Bool = false) throws -> CGFloat {
    let dark = try PadCapture.board(content, size: size, appearance: .dark, textSize: textSize, navigation: navigation, whole: whole)
    let light = try PadCapture.board(content, size: size, appearance: .light, textSize: textSize, navigation: navigation, whole: whole)
    // Each appearance draws in its own catalogue colours.
    #expect(dark.data != light.data && dark.height == light.height)
    try capture(name + "-dark.png", dark.data)
    try capture(name + "-light.png", light.data)
    return dark.height
}
/// The height a view takes at a width, as UIKit lays it out.
@MainActor private func height<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize = .large) -> CGFloat {
    UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
}
private func reading(_ snapshot: MonitorSnapshot = PadFixture.snapshot) -> MonitorContent { MonitorContent(.connected(snapshot), studio: studio) }

/// A picture's RGBA bytes, drawn as decoded.
private func pixels(_ data: Data) throws -> (width: Int, height: Int, bytes: [UInt8]) {
    let image = try #require(UIImage(data: data)?.cgImage)
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let width = image.width, height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    try #require(drawn)
    return (width, height, bytes)
}
/// How many pixels of two pictures of one size are more than one step apart in any channel (B-08: one step is the same picture).
private func pixelsApart(_ one: Data, _ other: Data) throws -> Int {
    let first = try pixels(one), second = try pixels(other)
    try #require(first.width == second.width && first.height == second.height)
    var apart = 0
    for index in stride(from: 0, to: first.bytes.count, by: 4)
    where (0..<4).contains(where: { abs(Int(first.bytes[index + $0]) - Int(second.bytes[index + $0])) > 1 }) { apart += 1 }
    return apart
}

/// The rows with any ink in them: a pixel more than six steps from the top-left corner's colour in any channel.
private func inkRows(_ picture: (width: Int, height: Int, bytes: [UInt8])) throws -> [Int] {
    let bytes = picture.bytes, corner = (2 * picture.width + 2) * 4
    return (0..<picture.height).filter { y in
        (0..<picture.width).contains { x in
            let index = (y * picture.width + x) * 4
            return (0..<3).contains { abs(Int(bytes[index + $0]) - Int(bytes[corner + $0])) > 6 }
        }
    }
}

/// What is wrong with a board's capture as S-133's review reads it, from its own bytes: not the width (or height) asked for, next to
/// nothing drawn, its first ink off the side margin, ink in the trailing margin, or (`foot`) ink in its last rows.
private func faults(_ data: Data, width: Int, height: Int? = nil, foot: Bool = false) throws -> [String] {
    let picture = try pixels(data)
    let bytes = picture.bytes, wide = picture.width, high = picture.height, corner = (2 * wide + 2) * 4
    var columns = [Bool](repeating: false, count: wide), rows = [Bool](repeating: false, count: high), ink = 0
    for y in 0..<high {
        for x in 0..<wide {
            let index = (y * wide + x) * 4
            if (0..<3).contains(where: { abs(Int(bytes[index + $0]) - Int(bytes[corner + $0])) > 6 }) { columns[x] = true; rows[y] = true; ink += 1 }
        }
    }
    let margin = Int(CardLayout.margin)
    var found: [String] = []
    if wide != width || (height.map { $0 != high } ?? false) { found.append("size \(wide)x\(high)") }
    guard Double(ink) / Double(wide * high) >= 0.005 else { return found + ["blank"] }
    let left = columns.firstIndex(of: true) ?? -1, right = columns.lastIndex(of: true) ?? -1, bottom = rows.lastIndex(of: true) ?? -1
    // A symbol's anti-aliased edge can reach one pixel into the margin (the last-known mark at accessibility3): a board shifted or
    // pushed wider than its column starts well before it.
    if abs(left - margin) > 1 { found.append("left \(left)") }
    if right > wide - margin - 1 { found.append("right \(right)") }
    if foot && bottom > high - 9 { found.append("foot \(bottom) of \(high)") }
    return found
}

@MainActor struct PadDashboardTests {
    @Test func theLandscapeBoardDrawsSixPlacesTheWaitsTheChartMetersNestedTracksAndRunners() async throws {
        let model = await PadFixture.current.model(clock: StepClock())
        #expect(model.connection == .connected(PadFixture.snapshot))
        let content = PadDashboardContent(model.content, language: "en", fixture: true)
        let card = content.card
        let resources = try #require(card.resources)
        // Six numbered places across in one row, four held, two free; each spoken by its number and what holds it.
        let pool = try #require(resources.headlinePool)
        #expect(pool.id == PadFixture.pool && ResourceRowsContent.places(pool).count == 6 && pool.held == 4 && pool.free == 2)
        #expect(content.spokenPlaces.count == 6 && content.spokenPlaces[0].contains("moon-cola") && content.spokenPlaces[3].contains("yield"))
        #expect(SlotTile.contents(pool).map(\.state) == [.held, .held, .held, .held, .free, .free])
        // The waiting line stands apart from the places and the runners: no build waits, and the Studio records its waiters.
        let line = WaitingLine.line(card.queues, numbered: pool)
        #expect(line.state == .none && line.entries.isEmpty)
        // The Studio's activity over six hours, from the history it sent.
        #expect(ActivityChart.shows(card.history, pool: pool))
        // "Other resources": each other pool its own meter, by the board's name.
        let meters = ResourceMeters(resources).rows
        #expect(meters.count == 5 && meters.map(\.pool.id).sorted() == ["gate", "interactive", "ui", "ui-gate-ios", "ui-gate-macos"])
        // "Machines & devices": the Studio's row, its iPad nested beneath it, and the Worker at work on its share.
        guard case .tracks(let studioTrack, let workers, let partial) = MonitorMachinesSection.shown(content.reading) else {
            Issue.record("the machines were not drawn"); return
        }
        let rows = MachineRows(studioTrack)
        #expect(!partial && rows.devices.map(\.name) == ["Studio iPad"] && rows.studio.spoken.contains("4"))
        #expect(workers.count == 1 && workers[0].current?.project == "moon-cola")
        #expect(MachineRows.worker(workers[0]).spoken.contains("MacBook"))
        // "Merge queues": the runner's row, testing the batch in place 3, two branches waiting behind it.
        let queues = try #require(card.queues)
        #expect(queues.merge.map(\.owner) == ["glass-darkly"] && queues.merge[0].waiting == ["slice/13-harbour", "slice/14-lantern"])
        // A fixture says so where a live Studio says "Live"; a Studio's reading says "Live".
        #expect(content.header.connection == .label(PadDashboardContent.fixtureLabel))
        #expect(PadDashboardContent(model.content).header.connection == .live)

        // 1024 × 768 fills the screen as the Mac's window does; the board is a window's at an ordinary text size.
        #expect(PadBoardMode(width: 1024, size: .large) == .window && PadBoardMode(width: 1024, size: .xxxLarge) == .window)
        #expect(PadBoardMode(width: 1024, size: .accessibility1) == .stacked && PadBoardMode(width: 999, size: .large) == .stacked)
        #expect(PadWidth(1024) == .regular && PadWidth(PadWidth.regularFrom) == .regular && PadWidth(375) == .narrow)
        #expect(try both("board-1024x768", content, size: landscape) == landscape.height)
        // The screen scrolls the whole board: what is under its first view, a busy Studio's merge queues among it, is a scroll away.
        #expect(try both("board-1024x768-whole", content, size: landscape, whole: true) > landscape.height)
        try both("board-1366x1024", content, size: CGSize(width: 1366, height: 1024))
        // A Studio from before S-128, S-129 and S-130: the sections it does not send say so, and none is drawn idle or empty.
        var old = PadFixture.snapshot
        old.pools = nil; old.history = nil; old.machines = nil
        let peer = PadDashboardContent(reading(old), fixture: true)
        #expect(MonitorMachinesSection.shown(peer.reading) == .note(MonitorHostBlock.machinesKey))
        #expect(MonitorHostBlock.poolsNote(peer.reading) == MonitorHostBlock.poolsUnknownKey)
        #expect(!ActivityChart.shows(peer.card.history, pool: peer.card.resources?.headlinePool))
        #expect(peer.keys.contains(MonitorHostBlock.machinesKey) && peer.keys.contains(MonitorHostBlock.poolsUnknownKey))
        try both("board-older-studio-1024x768", peer, size: landscape)
    }

    @Test func touchVoiceOverAndTheKeyboardShareOneSelectionAndClosingReturnsToThePlace() throws {
        let content = PadDashboardContent(reading(), fixture: true)
        let navigator = PadNavigator(width: .regular)
        // A touch, VoiceOver's activate and a keyboard's arrows all call the board's one selection seam: the place opens its details.
        let actions = PadActions(navigator) { content.card }
        actions.select(PadFixture.key(1))
        #expect(navigator.navigation.selection?.key == PadFixture.key(1) && navigator.navigation.source == .slot(PadFixture.key(1)))
        let detail = try #require(PadBoard.detail(content, navigation: navigator.navigation))
        #expect(detail.tag == ResourceText.named(PlaceDetail.tagKey, PlaceRow.number(1)) && detail.title == "moon-cola")
        #expect(detail.jobs.map(\.id) == [PadFixture.job.id])
        // A regular window draws them as the board's sheet: nothing is pushed.
        #expect(navigator.path.isEmpty)
        // The keyboard's keys are the same four arrows and Escape the Mac's window answers.
        #expect(SlotKey(KeyEquivalent.leftArrow) == .left && SlotKey(KeyEquivalent.downArrow) == .down && SlotKey(KeyEquivalent.escape) == .escape)
        #expect(SlotKey(KeyEquivalent("a")) == nil)
        // A key with no place selects nothing.
        actions.select("numbered:slot-9")
        #expect(navigator.navigation.selection?.key == PadFixture.key(1))
        let sheet = try PadCapture.board(content, size: landscape, appearance: .dark, navigation: navigator.navigation)
        try capture("inspect-place-sheet-1024x768-dark.png", sheet.data)
        // Close, a tap on the dimmed board or Escape: the details close and the place is the one to return to.
        actions.close()
        #expect(navigator.navigation.selection == nil && navigator.navigation.source == .slot(PadFixture.key(1)))

        // A narrow window pushes the same details as a page, and the stack's back returns to the place.
        navigator.width = .narrow
        actions.select(PadFixture.key(3))
        #expect(navigator.path == [.place(PadFixture.key(3))])
        let page = PadPage(route: .place(PadFixture.key(3)), content: content, navigation: navigator.navigation)
        #expect(page.title == ResourceText.named(PlaceDetail.tagKey, PlaceRow.number(3)))
        let pushed = try PadCapture.page(.place(PadFixture.key(3)), content: content, navigation: navigator.navigation, width: narrow.width,
                                         appearance: .dark)
        try capture("inspect-place-page-375-dark.png", pushed.data)
        // A width change keeps it open: beside the board as its sheet again, then pushed again.
        navigator.width = .regular
        navigator.setPath([])
        #expect(navigator.path.isEmpty && navigator.navigation.selection?.key == PadFixture.key(3))
        navigator.width = .narrow
        navigator.setPath([])
        #expect(navigator.navigation.selection == nil && navigator.navigation.source == .slot(PadFixture.key(3)))

        // A gap in the chart is inspected as the Mac's chart is: an instant nobody observed is said to be, never idle.
        let pool = try #require(content.card.resources?.headlinePool)
        let chart = ActivityChart(try #require(content.card.history), pool: pool.id)
        let gap = (PadFixture.unobserved.from + 300) * 1_000, busy = -60 * 1_000
        #expect(chart.reading(at: gap, now: PadCapture.now, timeZone: utc).hasSuffix("Not observed"))
        #expect(chart.spokenReading(at: gap, now: PadCapture.now, timeZone: utc).hasSuffix("not observed"))
        #expect(chart.reading(at: busy, now: PadCapture.now, timeZone: utc).hasSuffix("4 of 6"))
        let instant = PadCapture.now.addingTimeInterval(Double(gap) / 1_000)
        let inspected = try PadCapture.part(ActivitySection(history: try #require(content.card.history), pool: pool, selected: instant),
                                            width: landscape.width, appearance: .dark)
        try capture("inspect-chart-gap-1024-dark.png", inspected.data)

        // A device and a Worker open their details to read: no Diagnostics, no Mac command.
        guard case .tracks(let studioTrack, let workers, _) = MonitorMachinesSection.shown(content.reading) else {
            Issue.record("the machines were not drawn"); return
        }
        let rows = MachineRows(studioTrack)
        let devices = try #require(studioTrack.branch?.devices)
        let device = MachineDetail.device(devices.devices[0], row: rows.devices[0], host: studioTrack.name(language: "en")).read(only: true)
        #expect(device.title == "Studio iPad" && device.diagnostics.isEmpty && device.path == nil && !device.facts.isEmpty)
        let workerRow = MachineRows.worker(workers[0])
        let worker = MachineDetail.worker(workers[0], row: workerRow).read(only: true)
        #expect(worker.title == "MacBook" && worker.diagnostics.isEmpty && worker.path == nil)
        // Its share is current work: the detail says how long ago it was assigned, which only a current share has.
        #expect(worker.facts.contains { $0.label == PreviewStrings.text(MachineDetail.assignedKey) })
        try capture("inspect-device-dark.png", try PadCapture.part(
            MachinesView.deviceDetail(devices.devices[0], row: rows.devices[0], of: devices, host: studioTrack.name(language: "en"), language: "en",
                                      simulatorWaitCount: nil, readOnly: true), width: InspectorView.width + 2 * CardLayout.margin, appearance: .dark).data)
        try capture("inspect-worker-dark.png", try PadCapture.part(
            MachinesView.workerDetail(workers[0], row: workerRow, language: "en", readOnly: true),
            width: InspectorView.width + 2 * CardLayout.margin, appearance: .dark).data)

        // A job opens from "Jobs and results": in place of the board where the window is regular, pushed where it is narrow.
        let jobs = PadNavigator(width: .narrow)
        let opens = PadActions(jobs) { content.card }
        opens.showJobs(true)
        opens.openJob(PadFixture.job.id)
        #expect(jobs.path == [.jobs, .job(PadFixture.job.id)] && jobs.navigation.source == .job(PadFixture.job.id))
        jobs.width = .regular
        #expect(jobs.path.isEmpty && jobs.navigation.jobsShown && jobs.navigation.job == PadFixture.job.id)
        let regularJobs = try PadCapture.board(content, size: landscape, appearance: .dark, navigation: jobs.navigation)
        try capture("inspect-job-1024x768-dark.png", regularJobs.data)
        jobs.width = .narrow
        // The stack's back from the result returns to the list, then to the board.
        jobs.setPath([.jobs])
        #expect(jobs.navigation.jobsShown && jobs.navigation.job == nil)
        jobs.setPath([])
        #expect(!jobs.navigation.jobsShown && jobs.path.isEmpty)
        // Selecting a place closes the jobs: one detail is open at a time.
        opens.showJobs(true)
        opens.select(PadFixture.key(2))
        #expect(jobs.path == [.place(PadFixture.key(2))] && !jobs.navigation.jobsShown)
    }

    @Test func aNarrowWindowAtTheLargestTextStacksNativelyWithFullLabelsAndTouchTargets() throws {
        let content = PadDashboardContent(reading(), fixture: true)
        // Narrow at every size, and wide at an accessibility size, the board is one column in a scroll view: as tall as it draws.
        #expect(PadBoardMode(width: narrow.width, size: .large) == .stacked && PadBoardMode(width: narrow.width, size: .accessibility3) == .stacked)
        // Every section of the board fits the narrow window's column at the default and the largest text: each falls back to its
        // stacked form rather than run past the window's edge (a section wider than the column would push the whole board off it).
        let card = content.card
        let resources = try #require(card.resources), queues = try #require(card.queues), history = try #require(card.history)
        let column = narrow.width - 2 * CardLayout.margin
        for size in [DynamicTypeSize.large, .accessibility3] {
            func width<V: View>(_ view: V) -> CGFloat {
                UIHostingController(rootView: view.environment(\.dynamicTypeSize, size).environment(\.boardGrows, true))
                    .sizeThatFits(in: CGSize(width: column, height: CGFloat.greatestFiniteMagnitude)).width
            }
            let sections: [(String, CGFloat)] = [
                ("header", width(BoardHeader(header: content.header))),
                ("places", width(BoardSlots(resources: resources, waits: ResourceRows.waits(card.queues), history: card.history,
                                            line: WaitingLine.line(card.queues, numbered: resources.headlinePool)))),
                ("activity", width(ActivitySection(history: history, pool: resources.headlinePool))),
                ("meters", width(ResourceMetersView(content: resources, waits: ResourceRows.waits(card.queues), history: card.history))),
                ("host", width(MonitorHostBlock(content: content.reading, offersSetup: true))),
                ("machines", width(MonitorMachinesSection(content: content.reading))),
                ("runners", width(RunnerRowsView(content: queues)))]
            for (name, drawn) in sections {
                #expect(drawn <= column + 0.5, "\(name) is \(drawn) wide at \(size), past the \(column)-point column")
            }
        }
        let large = try both("board-375", content, size: narrow)
        let largest = try both("board-375-accessibility3", content, size: narrow, textSize: .accessibility3)
        // The same words at the largest size take more height: nothing is dropped to fit the width.
        #expect(large > narrow.height && largest > large)
        try both("board-1024-accessibility3", content, size: landscape, textSize: .accessibility3)
        // The pushed pages at the largest size: a place's details, the jobs list and a job's result, each whole.
        var navigation = PadNavigation()
        navigation.select(PadFixture.key(1), in: content.card)
        for (route, name) in [(PadRoute.place(PadFixture.key(1)), "place"), (.jobs, "jobs"), (.job(PadFixture.job.id), "job")] {
            let page = try PadCapture.page(route, content: content, navigation: navigation, width: narrow.width, appearance: .dark,
                                           textSize: .accessibility3)
            let regular = try PadCapture.page(route, content: content, navigation: navigation, width: narrow.width, appearance: .dark)
            #expect(page.height > regular.height, "\(name) did not grow with the text")
            try capture("page-\(name)-375-accessibility3-dark.png", page.data)
        }
        // The controls a narrow window adds are at least a touch high, at every size.
        #expect(PadTouch.minimum >= 44)
        for size in [DynamicTypeSize.large, .accessibility3] {
            #expect(height(PadJobRow(job: PadFixture.job, resultsPublished: true, selected: false), width: narrow.width, size: size) >= PadTouch.minimum)
        }
        // B-15 is checked apart, not fixed here: the job detail at the largest size, drawn for a look at its word breaks.
        let b15 = try PadCapture.page(.job(PadFixture.job.id), content: content, width: narrow.width, appearance: .light, textSize: .accessibility3)
        try capture("b15-job-detail-375-accessibility3-light.png", b15.data)
        // What VoiceOver says does not depend on the text size.
        #expect(!content.spokenStudio.isEmpty && content.spokenPlaces.allSatisfy { !$0.isEmpty })
    }

    @Test func aReturnToTheForegroundReadsAtOnceAndNeverStartsASecondSession() async throws {
        let transport = Counting()
        let keychain = MemoryKeychain(), store = MemoryStore()
        let setup = MonitorSetupModel(store: store, keychain: keychain)
        setup.offer(enrollment(), endpoint: "192.168.0.10:4555")
        setup.confirm()
        var made = 0
        let session = PadMonitorSession(setup: setup, transport: { _ in transport }) { client in
            made += 1
            return MonitorModel(client: client, clock: StepClock(), pause: parked)
        }
        session.rebuild()
        let model = try #require(session.model)
        try await settle(transport, reads: 1)
        #expect(model.isReading && model.started == 1 && model.connection == .connected(PadFixture.snapshot))

        // A brief interruption (a notification, the app switcher) leaves the one loop as it is.
        session.scene(.inactive)
        #expect(model.isReading && model.started == 1 && transport.reads == 1)
        // The background stops it; nothing reads while it is away.
        session.scene(.background)
        #expect(!model.isReading)
        try await Task.sleep(for: .milliseconds(50))
        #expect(transport.reads == 1)
        // Back in front: one fresh read at once, by the same model and its only loop.
        session.scene(.active)
        try await settle(transport, reads: 2)
        #expect(session.model === model && model.isReading && model.started == 2)
        // Active again without leaving, as a scene reconnecting does: the old loop ends before the new one starts.
        session.scene(.active)
        try await settle(transport, reads: 3)
        try await Task.sleep(for: .milliseconds(50))
        #expect(transport.reads == 3 && model.started == 3 && made == 1)
        session.scene(.background)
        #expect(!model.isReading)
    }

    @Test func aRefusalHidesEveryPriorStudioWorkAndALastKnownBoardIsNeverDrawnCurrent() async throws {
        let transport = Counting()
        let model = MonitorModel(client: MonitorClient(trust: PadFixture.trust, transport: transport), clock: StepClock(), pause: parked)
        model.resume()
        try await settle(transport, reads: 1)
        // A place is open when the Studio refuses: the refusal closes it. So it closes the jobs and a result pushed on the stack (S-135).
        let navigator = PadNavigator(width: .narrow)
        navigator.select(PadFixture.key(1), in: CardContent.viewer(model.content))
        #expect(navigator.path == [.place(PadFixture.key(1))])
        let jobs = PadNavigator(width: .narrow)
        jobs.open(job: PadFixture.job.id)
        PadDashboardScreen.follow(jobs, to: model.content)
        #expect(jobs.path == [.jobs, .job(PadFixture.job.id)])
        transport.refuse()
        model.resume()
        try await settle(transport, reads: 2)
        #expect(model.connection == .unavailable(.refused))
        PadDashboardScreen.follow(navigator, to: model.content)
        PadDashboardScreen.follow(jobs, to: model.content)
        #expect(navigator.path.isEmpty && navigator.navigation.selection == nil && jobs.path.isEmpty && jobs.navigation.job == nil)
        let refused = PadDashboardContent(model.content, language: "en")
        // Every place, job, pool, history and machine the Studio had sent is gone: an honest empty board, never an idle one.
        #expect(refused.reading.stateKey == MonitorFailure.refused.key && refused.reading.retryStopped)
        #expect(refused.spokenPlaces.isEmpty && refused.reading.jobs == nil && refused.reading.machines == nil && refused.card.history == nil)
        #expect(refused.card.resources?.pools.isEmpty == true && refused.card.resources?.state == "unknown")
        #expect(refused.header.connection == .setup && refused.reading.stopped == .refused)
        // Its words are the header's, one reason and Viewer setup (S-135): no section, jobs row or older Studio's line is drawn.
        #expect(refused.keys.contains("monitor.refused.detail") && refused.keys.contains(MonitorHostBlock.setupKey))
        #expect(!refused.keys.contains { $0.hasPrefix("monitor.jobs") || $0 == MonitorHostBlock.jobsKey || $0.hasPrefix("board.viewer.machines") })
        #expect(!refused.keys.contains("monitor.retry.stopped"))
        // Returning to the foreground reads nothing more and shows nothing the Studio refused to give.
        for _ in 0..<3 {
            model.resume()
            for _ in 0..<10 { await Task.yield() }
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(transport.reads == 2 && model.connection == .unavailable(.refused) && model.content.slotsUnknown)

        // The fixture route's refused Studio says the same, and its last-known one keeps its places as last known, never free.
        let fixture = await PadFixture.refused.model(clock: StepClock())
        #expect(fixture.content.stateKey == MonitorFailure.refused.key && fixture.content.slotsUnknown)
        try both("board-refused-1024x768", PadDashboardContent(fixture.content), size: landscape)
        try both("board-refused-375", PadDashboardContent(fixture.content), size: narrow)
        // Drawn, it is the header and one panel with nothing beneath: in landscape, and at 375 points with the largest text, where the
        // reason wraps whole and Viewer setup is a touch-sized control.
        for appearance in [CaptureAppearance.dark, .light] {
            let wide = try inkRows(try pixels(try PadCapture.board(PadDashboardContent(fixture.content), size: landscape, appearance: appearance).data))
            #expect((wide.last ?? 999) < 300 && !wide.isEmpty, "landscape \(appearance) ink to \(wide.last ?? -1)")
            let tall = try PadCapture.board(PadDashboardContent(fixture.content), size: narrow, appearance: appearance, textSize: .accessibility3)
            let found = try faults(tall.data, width: 375, foot: true)
            #expect(found.isEmpty, "375 ax3 \(appearance) \(found)")
            let tallInk = try inkRows(try pixels(tall.data))
            #expect((tallInk.last ?? 999) < 700, "375 ax3 \(appearance) ink to \(tallInk.last ?? -1)")
        }
        // Viewer setup on the iPad is a touch-sized control.
        #expect(height(Button("Viewer setup") {}.buttonStyle(SetupButtonStyle(prominent: true, minHeight: PadTouch.minimum)), width: 375) >= PadTouch.minimum)
        let lastKnown = PadDashboardContent(await PadFixture.lastKnown.model(clock: StepClock()).content)
        #expect(lastKnown.reading.stateKey == "monitor.state.lastKnown" && lastKnown.header.connection == .offline)
        let kept = try #require(lastKnown.card.resources?.headlinePool)
        #expect(lastKnown.card.resources?.lastKnown == true && kept.free == nil)
        #expect(SlotTile.contents(kept).allSatisfy { $0.state != .free })
        try both("board-lastknown-1024x768", lastKnown, size: landscape)
        try both("board-lastknown-375", lastKnown, size: narrow)
    }

    @Test func theIPadOffersNoMacCommandOrLocalProbe() throws {
        let content = PadDashboardContent(reading(), fixture: true)
        let resources = try #require(content.card.resources)
        // No Copy a process number, no Reveal a worktree: not on a tile's menu, not in a place's details.
        for pool in resources.pools {
            #expect(SlotTile.contents(pool).allSatisfy { $0.menu.isEmpty }, "\(pool.id) offers a Mac command")
        }
        var navigation = PadNavigation()
        for number in 1...6 {
            navigation.select(PadFixture.key(number), in: content.card)
            #expect(PadBoard.detail(content, navigation: navigation)?.actions.isEmpty == true)
        }
        // An iPad holds none of the Studio's folders.
        #expect(WorktreeLocations.local.roots.isEmpty)
        // Its words are a viewer's: no Compact, no Diagnostics, no setup of the Studio's link.
        let keys = Set(content.keys)
        #expect(!keys.contains { $0.hasPrefix("board.compact") || $0.contains("diagnostics") || $0.hasPrefix("link.") })
    }

    @Test func nativeSetupSelectsAndTrustsTheStudioThroughTheCredentialSeam() throws {
        let keychain = MemoryKeychain(), store = MemoryStore()
        let setup = MonitorSetupModel(store: store, keychain: keychain)
        setup.restore()
        let session = PadMonitorSession(setup: setup, transport: { _ in Counting() }) {
            MonitorModel(client: $0, clock: StepClock(), pause: parked)
        }
        session.rebuild()
        // Nothing is set up: setup shows and nothing reads.
        #expect(session.model == nil && session.showingSetup && session.client == nil)

        // An enrollment offered is not trusted until the person says so; the endpoint is the one they chose.
        let endpoint = try #require(MonitorEndpoint("192.168.0.10:4555"))
        setup.offer(enrollment(), endpoint: "192.168.0.10:4555")
        #expect(setup.state == .confirm(studio, endpoint) && setup.trust == nil && session.client == nil)
        #expect(try store.load() == nil && (try keychain.credential(studio: studio.id)) == nil)
        setup.confirm()
        session.rebuild()
        #expect(setup.selected?.endpoint == endpoint && setup.trust == PadFixture.trust)
        #expect(try keychain.credential(studio: studio.id) == PadFixture.trust.credential)
        #expect(session.model != nil && !session.showingSetup)
        session.model?.stop()

        // Relaunch: the selected Studio comes back from the store and the Keychain, and reads without asking again.
        let relaunched = PadLaunch()
        let again = relaunched.session(store: store, keychain: keychain)
        #expect(again.setup?.trust == PadFixture.trust && again.model != nil && !again.showingSetup)
        again.model?.stop()

        // An enrollment file in the app's Documents is offered by a launch, and trusted only with `--confirm`.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pad-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try JSONEncoder().encode(enrollment()).write(to: folder.appendingPathComponent("studio.json"))
        let offered = try PadLaunch.parse(["app", "--enrollment", "studio.json", "--endpoint", "192.168.0.10:4555"], documents: folder)
        #expect(offered.enrollment == folder.appendingPathComponent("studio.json") && !offered.confirm)
        let fresh = MemoryKeychain()
        let pending = offered.session(store: MemoryStore(), keychain: fresh)
        #expect(pending.setup?.state == .confirm(studio, endpoint) && pending.model == nil && pending.showingSetup)
        #expect(try fresh.credential(studio: studio.id) == nil)
    }

    @Test func launchArgumentsChooseOneRouteAndRefuseTheRest() throws {
        #expect(try PadLaunch.parse(["app"]) == PadLaunch())
        #expect(try PadLaunch.parse(["app", "--monitor-fixture", "lastKnown"]).fixture == .lastKnown)
        let confirmed = try PadLaunch.parse(["app", "--enrollment", "/abs/studio.json", "--confirm"])
        #expect(confirmed.enrollment == URL(fileURLWithPath: "/abs/studio.json") && confirmed.confirm && confirmed.endpoint == nil)
        for bad in [["app", "--monitor-fixture"], ["app", "--monitor-fixture", "live"], ["app", "--monitor-fixture", "current", "--confirm"],
                    ["app", "--endpoint", "192.168.0.10:4555"], ["app", "--confirm"], ["app", "--enrollment"],
                    ["app", "--enrollment", "a.json", "--enrollment", "b.json"], ["app", "--enrollment", "a.json", "--confirm", "--confirm"],
                    ["app", "--enrollment", "a.json", "--other"]] {
            #expect(throws: PreviewError.self) { try PadLaunch.parse(bad) }
        }
        // The fixture route reads the in-process Studio and has no setup to show.
        let fixture = try PadLaunch.parse(["app", "--monitor-fixture", "current"]).session()
        #expect(fixture.fixture && fixture.setup == nil && fixture.model != nil && fixture.client == nil)
        fixture.model?.stop()
    }

    @Test func everyBoardPadWordAndSpokenLabelIsTranslatedWithItsPlurals() async throws {
        let connected = reading()
        let refused = await PadFixture.refused.model(clock: StepClock()).content
        let lastKnown = await PadFixture.lastKnown.model(clock: StepClock()).content
        let connecting = MonitorContent(.connecting, studio: studio)
        var keys = Set(PadText.keys)
        for reading in [connected, refused, lastKnown, connecting] {
            keys.formUnion(PadDashboardContent(reading).keys)
            keys.formUnion(PadDashboardContent(reading, fixture: true).keys)
        }
        #expect(keys.isSuperset(of: ["board.pad.title", "board.pad.place", "monitor.state.connecting", "monitor.refused.detail", "Fixture preview",
                                     MonitorHostBlock.setupKey, MonitorStoppedBoard.setupOpenKey, MonitorHostBlock.machinesUnreadKey]))
        for key in keys.sorted() where key != MonitorHostBlock.jobsCountKey {
            let english = PreviewStrings.text(key, language: "en")
            // The fixture's label is a catalog key written as its own English, as the Mac's fixtures' are.
            #expect(english != key || key == PadDashboardContent.fixtureLabel, "\(key) has no English text in the iPad app")
            for language in languages.dropFirst() {
                let translated = PreviewStrings.text(key, language: language)
                #expect(translated != key && !translated.isEmpty, "\(key) has no \(language) text in the iPad app")
            }
        }
        for language in languages {
            // The Studio's block is spoken in each language, with the Studio's own name untranslated.
            let spoken = PadDashboardContent(connected, language: language).spokenStudio
            #expect(spoken.contains("Fixture Studio") && spoken.contains("5a1d0c0e"))
            // The places are spoken in each language, each by its number and what holds it, the holder's label as sent.
            let places = PadDashboardContent(connected, language: language).spokenPlaces
            #expect(places.count == 6 && places[0].contains("moon-cola") && places.allSatisfy { !$0.contains("%") })
            // The jobs row's count is a plural in every language: one job and two jobs are each whole, with no format left.
            let one = MonitorHostBlock.jobsSummary(reading(oneJob), language: language)
            let two = MonitorHostBlock.jobsSummary(connected, language: language)
            #expect(one.contains("1") && two.contains("2") && !one.contains("%") && !two.contains("%"))
            #expect(one.replacingOccurrences(of: "1", with: "") != two.replacingOccurrences(of: "2", with: "") || language == "ja",
                    "\(language) has one form for one job and two")
            // The pushed pages are titled in each language.
            let content = PadDashboardContent(connected, language: language)
            #expect(PadPage(route: .jobs, content: content).title == PreviewStrings.text(MonitorHostBlock.jobsKey, language: language))
            #expect(PadPage(route: .place("numbered:slot-9"), content: content).title == PreviewStrings.text(PadText.placeKey, language: language))
        }
    }

    @Test func aViewerReadingMovesOnlyThePlacesItSawChangeAndJoinsNoAnonymousEntries() async throws {
        // S-132: a viewer compares two of the Studio's readings as the Studio's own window compares its pools.
        let before = reading()
        var taken = PadFixture.snapshot
        var slots = try #require(taken.numbered).slots
        slots[4] = MonitorSlot(id: PadFixture.place(5), state: "held", label: "verify-app.sh lantern (build)", ageSeconds: 3)
        taken.numbered?.slots = slots
        taken.numbered?.held = 5
        let after = reading(taken)
        let changes = PoolMotion.viewer(from: before, to: after)
        let place = PoolMotion.Place(pool: PadFixture.pool, place: PadFixture.place(5))
        #expect(changes.filled == [place] && changes.drained.isEmpty)
        // It is sent no process and no ticket's name: no admission and no line before, so no ticket travels, and no holder is said
        // to be another reading's by its label or its place.
        let pool = try #require(PadDashboardContent(after, fixture: true).card.resources?.headlinePool)
        #expect(changes.admissions.isEmpty && changes.waitedBefore == nil && BoardJourney.make(changes, pool: pool) == nil)
        let running = SlotTile.contents(pool).compactMap(\.running)
        #expect(running.count == 5 && running.allSatisfy { $0.holder == nil })
        // A release drains; the same reading again, a first reading, a muted disconnect and its recovery move nothing.
        #expect(PoolMotion.viewer(from: after, to: before) == PoolMotion.Changes(filled: [], drained: [place]))
        let lastKnown = await PadFixture.lastKnown.model(clock: StepClock()).content
        let still: [(String, MonitorContent?, MonitorContent?)] = [("again", after, after), ("first", nil, after), ("disconnect", after, lastKnown),
                                                                   ("recovery", lastKnown, before)]
        for (name, one, other) in still { #expect(PoolMotion.viewer(from: one, to: other) == .none, Comment(rawValue: name)) }
        // The transition: place 5 fills and the count rolls in the first and middle frames; the last is the plain board.
        let content = PadDashboardContent(after, language: "en", fixture: true)
        for appearance in [CaptureAppearance.dark, .light] {
            let plain = try PadCapture.board(content, size: landscape, appearance: appearance)
            let frames = try [0.0, 0.5, 1].map {
                try PadCapture.board(content, size: landscape, appearance: appearance, changes: changes, point: MotionPoint(progress: $0, elapsed: 0))
            }
            for (index, frame) in frames.enumerated() { try capture("board-transition-\(index)-\(appearance.rawValue).png", frame.data) }
            try capture("board-transition-plain-\(appearance.rawValue).png", plain.data)
            #expect(frames.allSatisfy { $0.height == plain.height }, Comment(rawValue: appearance.rawValue))
            #expect(try pixelsApart(frames[2].data, plain.data) == 0, Comment(rawValue: appearance.rawValue))
            #expect(try pixelsApart(frames[0].data, plain.data) > 0 && pixelsApart(frames[1].data, plain.data) > 0, Comment(rawValue: appearance.rawValue))
        }
    }

    @Test func everyReviewStateDrawsWholeInLandscapeAndAtTheNarrowLargestTextInBothAppearances() async throws {
        // STUDIO-BOARD.md § Review on the iPad: idle, full, one free, long labels, a stale and an unread pools report, viewer setup, the
        // Studio lost and then recovered, and refused; each in landscape (the screen's first view, and dark the whole board as it scrolls)
        // and at 375 points with accessibility3, dark and light. A blocked device and a failed check are the Mac's review (S-133).
        func pool(_ held: Set<Int>, label: (Int) -> String = { "verify-app.sh place-\($0) (build)" }, state: String = "current",
                  age: Int? = nil) -> MonitorPool {
            let slots = (1...6).map { number in
                held.contains(number) ? MonitorSlot(id: PadFixture.place(number), state: "held", label: label(number), ageSeconds: 60 * number)
                                      : MonitorSlot(id: PadFixture.place(number), state: "free", label: nil, ageSeconds: nil)
            }
            return MonitorPool(id: PadFixture.pool, state: state, ageSeconds: age, capacity: 6, slots: slots, truncated: false, held: held.count,
                               origin: "configuration", waiting: 0, waitersRecorded: true)
        }
        func board(_ numbered: MonitorPool?) -> PadDashboardContent {
            var snapshot = PadFixture.snapshot
            snapshot.numbered = numbered
            return PadDashboardContent(reading(snapshot), fixture: true)
        }
        let long = { (place: Int) in "verify-app.sh croisquessein-companion-extended-edition-\(place) S-1234 (unit tests and coverage)" }
        // Lost, then answering again: the one session keeps the reading as last known, then shows the fresh one as current.
        let script = Scripted([PadFixture.snapshot, nil, PadFixture.snapshot])
        let session = MonitorModel(client: MonitorClient(trust: PadFixture.trust, transport: script), clock: StepClock())
        await session.refresh(); await session.refresh()
        let lost = PadDashboardContent(session.content, fixture: true)
        #expect(lost.reading.stateKey == "monitor.state.lastKnown" && lost.header.connection == .offline && lost.card.resources?.lastKnown == true)
        await session.refresh()
        let recovered = PadDashboardContent(session.content, fixture: true)
        #expect(session.connection == .connected(PadFixture.snapshot) && recovered.card.resources?.lastKnown == false)
        #expect(recovered.header.connection == .label(PadDashboardContent.fixtureLabel) && recovered.spokenPlaces == board(PadFixture.snapshot.numbered).spokenPlaces)
        let refused = PadDashboardContent(await PadFixture.refused.model(clock: StepClock()).content)
        let states: [(name: String, content: PadDashboardContent, held: Int?)] = [
            ("idle", board(pool([])), 0), ("full", board(pool(Set(1...6))), 6), ("onefree", board(pool(Set(1...5))), 5),
            ("long", board(pool(Set(1...6), label: long)), 6), ("stale", board(pool(Set(1...4), state: "stale", age: 40)), 4),
            ("unavailable", board(nil), nil), ("setup", PadDashboardContent(reading(), fixture: false), 4),
            ("lost", lost, 4), ("recovered", recovered, 4), ("refused", refused, nil)]
        for (name, content, held) in states {
            // The state says itself: as many places as the Studio sent, in their order, each spoken by its id first, so VoiceOver and the
            // keyboard meet them 1 to 6; a held count where the reading is current; none drawn free where the reading is not.
            if let held {
                let tiles = try #require(content.card.resources?.headlinePool.map { SlotTile.contents($0) }, Comment(rawValue: name))
                #expect(content.spokenPlaces.count == 6, Comment(rawValue: name))
                for (index, spoken) in content.spokenPlaces.enumerated() { #expect(spoken.hasPrefix(PadFixture.place(index + 1)), Comment(rawValue: "\(name) \(spoken)")) }
                if name == "lost" {
                    #expect(content.card.resources?.lastKnown == true && tiles.allSatisfy { $0.state != .free }, Comment(rawValue: name))
                } else if name != "stale" {
                    #expect(tiles.filter { $0.state == .held }.count == held && tiles.filter { $0.state == .free }.count == 6 - held, Comment(rawValue: name))
                }
            } else {
                #expect(content.spokenPlaces.isEmpty, Comment(rawValue: name))
            }
            for appearance in [CaptureAppearance.dark, .light] {
                let first = try PadCapture.board(content, size: landscape, appearance: appearance)
                try capture("review-\(name)-1024x768-\(appearance.rawValue).png", first.data)
                let firstFaults = try faults(first.data, width: 1024, height: 768)
                #expect(firstFaults.isEmpty, Comment(rawValue: "\(name) 1024x768 \(appearance.rawValue) \(firstFaults)"))
                let narrowest = try PadCapture.board(content, size: narrow, appearance: appearance, textSize: .accessibility3)
                try capture("review-\(name)-375-accessibility3-\(appearance.rawValue).png", narrowest.data)
                let narrowFaults = try faults(narrowest.data, width: 375, foot: true)
                #expect(narrowFaults.isEmpty, Comment(rawValue: "\(name) 375 ax3 \(appearance.rawValue) \(narrowFaults)"))
                if appearance == .dark {
                    let whole = try PadCapture.board(content, size: landscape, appearance: appearance, whole: true)
                    try capture("review-\(name)-1024x768-whole-dark.png", whole.data)
                    let wholeFaults = try faults(whole.data, width: 1024, foot: true)
                    #expect(whole.height >= landscape.height && wholeFaults.isEmpty, Comment(rawValue: "\(name) whole \(whole.height) \(wholeFaults)"))
                }
            }
        }
        // The places are spoken in the same order in every language: each language's labels start with the place's id.
        for language in languages {
            let spoken = PadDashboardContent(reading(), language: language, fixture: true).spokenPlaces
            #expect(spoken.count == 6 && spoken.enumerated().allSatisfy { $0.element.hasPrefix(PadFixture.place($0.offset + 1)) }, Comment(rawValue: language))
        }
    }
}

/// The fixture with one published job, for the plural's "one".
private var oneJob: MonitorSnapshot {
    var snapshot = PadFixture.snapshot
    snapshot.jobs = MonitorJobs(lastKnown: false, resultsPublished: true, rows: [PadFixture.job], truncated: false)
    return snapshot
}
