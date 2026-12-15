import Foundation
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxControlPad

// S-89: an iPad reads the Studio in a native dashboard. These run hosted in the iPad app, so every type here is the iPad
// target's own compile of the shared client, reading and tiles. Every reply comes from a scripted or fixture transport,
// every time from an injected clock, and the loop's wait is a pause the test controls: nothing reads a real Studio and
// no test sleeps for the interval.
//
// `SIGNALBOX_PAD_CAPTURES` (passed to the runner as `TEST_RUNNER_SIGNALBOX_PAD_CAPTURES`) names a folder for the
// regular and narrow captures; without it they are drawn and checked but not written.

private let languages = ["en", "es", "de", "fr", "ja"]
private let studio = PadFixture.studio
private let second: UInt64 = 1_000_000_000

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

@MainActor struct PadDashboardTests {
    @Test func theAuthenticatedStudioDrawsItsSlotsAtRegularAndNarrowWidthsWithSpokenLabels() async throws {
        let model = await PadFixture.current.model(clock: StepClock())
        let content = PadDashboardContent(model.content, language: "en")
        #expect(model.connection == .connected(PadFixture.snapshot))
        #expect(content.reading.tiles.map(\.id) == ["1", "2", "3", "4"])
        // The header says which Studio, by the name and identifier the viewer trusted, and that it is connected.
        #expect(content.spokenStudio.hasPrefix("Remote Studio, Fixture Studio, 5a1d0c0e, "))
        #expect(content.spokenStudio.hasSuffix(PreviewStrings.text("monitor.state.connected")))
        // Each slot is spoken by its number and what holds it; a free one says it is free.
        let held = try #require(content.reading.tiles.first)
        #expect(held.spoken.contains("1") && held.spoken.contains("fixture build"))
        #expect(content.reading.tiles.dropFirst().allSatisfy { !$0.spoken.isEmpty && !$0.spoken.contains("fixture build") })
        #expect(content.notes.isEmpty && content.poolNote == nil)

        #expect(PadWidth(1024) == .regular && PadWidth(PadWidth.regularFrom) == .regular)
        #expect(PadWidth(375) == .narrow && PadWidth(PadWidth.regularFrom - 1) == .narrow)
        let regular = try PadCapture.png(content, width: 1024, appearance: .light)
        let narrow = try PadCapture.png(content, width: 375, appearance: .light)
        // The narrow layout stacks the header and wraps the tiles into more rows: it is taller, and neither is empty.
        #expect(regular.height > 100 && narrow.height > regular.height)
        try capture("pad-regular-light.png", regular.data)
        try capture("pad-narrow-light.png", narrow.data)
        let regularDark = try PadCapture.png(content, width: 1024, appearance: .dark)
        let narrowDark = try PadCapture.png(content, width: 375, appearance: .dark)
        // Each appearance draws in its own catalogue colours.
        #expect(regularDark.data != regular.data && narrowDark.data != narrow.data)
        try capture("pad-regular-dark.png", regularDark.data)
        try capture("pad-narrow-dark.png", narrowDark.data)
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

    @Test func aRefusedViewerStaysRefusedThroughEveryReturnToTheForeground() async throws {
        let transport = Counting()
        let model = MonitorModel(client: MonitorClient(trust: PadFixture.trust, transport: transport), clock: StepClock(), pause: parked)
        model.resume()
        try await settle(transport, reads: 1)
        transport.refuse()
        model.resume()
        try await settle(transport, reads: 2)
        #expect(model.connection == .unavailable(.refused))
        let refused = PadDashboardContent(model.content, language: "en")
        #expect(refused.reading.stateKey == MonitorFailure.refused.key && refused.reading.slotsUnknown && refused.reading.retryStopped)
        #expect(refused.notes.contains(PreviewStrings.text("monitor.refused.detail")))
        // Returning to the foreground reads nothing more and shows no slot the Studio refused to give.
        for _ in 0..<3 {
            model.resume()
            for _ in 0..<10 { await Task.yield() }
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(transport.reads == 2 && model.connection == .unavailable(.refused) && model.content.slotsUnknown)

        // The fixture route's refused Studio says the same.
        let fixture = await PadFixture.refused.model(clock: StepClock())
        #expect(fixture.content.stateKey == MonitorFailure.refused.key && fixture.content.slotsUnknown)
        let lastKnown = await PadFixture.lastKnown.model(clock: StepClock())
        #expect(lastKnown.content.stateKey == "monitor.state.lastKnown" && lastKnown.content.tiles.count == 4)
        #expect(PadDashboardContent(lastKnown.content).poolNote != nil)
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

    @Test func largerTextKeepsEveryLabelAndWrapsRatherThanCutting() throws {
        let content = PadDashboardContent(PadFixture.snapshotContent, language: "en")
        let large = try PadCapture.png(content, width: 375)
        let largest = try PadCapture.png(content, width: 375, size: .accessibility3)
        // The same words at the largest size take more height: nothing is dropped to fit the width.
        #expect(largest.height > large.height)
        try capture("pad-narrow-accessibility3.png", largest.data)
        let regularLargest = try PadCapture.png(content, width: 1024, size: .accessibility3)
        #expect(regularLargest.height > (try PadCapture.png(content, width: 1024)).height)
        try capture("pad-regular-accessibility3.png", regularLargest.data)
        // What VoiceOver says does not depend on the text size.
        #expect(!content.spokenStudio.isEmpty && content.reading.tiles.allSatisfy { !$0.spoken.isEmpty })
    }

    @Test func everyWordTheDashboardDrawsIsTranslated() async throws {
        let connected = PadFixture.snapshotContent
        let refused = await PadFixture.refused.model(clock: StepClock()).content
        let lastKnown = await PadFixture.lastKnown.model(clock: StepClock()).content
        let connecting = MonitorContent(.connecting, studio: studio)
        var keys = Set<String>()
        for reading in [connected, refused, lastKnown, connecting] { keys.formUnion(PadDashboardContent(reading).keys) }
        keys.formUnion(["monitor.slots.notCurrent", "freshness.lastKnown.undated", "pools.lastKnown"])
        #expect(keys.contains("monitor.state.connecting") && keys.contains("monitor.slots.unknown") && keys.contains("monitor.refused.detail"))
        for key in keys.sorted() {
            let english = PreviewStrings.text(key, language: "en")
            #expect(english != key, "\(key) has no English text in the iPad app")
            for language in languages.dropFirst() {
                let translated = PreviewStrings.text(key, language: language)
                #expect(translated != key && !translated.isEmpty, "\(key) has no \(language) text in the iPad app")
            }
        }
        // The header is spoken in each language, with the Studio's own name untranslated.
        for language in languages {
            let spoken = PadDashboardContent(connected, language: language).spokenStudio
            #expect(spoken.contains("Fixture Studio") && spoken.contains("5a1d0c0e"))
        }
    }
}

extension PadFixture {
    /// The connected fixture as the dashboard reads it, without a session.
    static var snapshotContent: MonitorContent { MonitorContent(.connected(snapshot), studio: studio) }
}
