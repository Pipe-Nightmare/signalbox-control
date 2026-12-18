import AppKit
import Foundation
import Testing
@testable import SignalboxControl
// The menu-bar meter (S-54): one segment per numbered place in slot order, an unread pool one unknown mark, each state
// its own shape; the app's one refresh loop outlives the window; a capture draws the meter on a light and a dark bar and
// makes no status item; and the menu and spoken label in every language.
// S-86: in the remote mode the meter follows the selected Studio's one session, through the S-83 transport seam. No test
// here reads a real Studio: each reply is a published invented pools fixture or a refusal, from a transport the test sets.
private typealias Pool = ResourceRowsContent.Pool
private typealias Claim = ResourceRowsContent.Claim
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func fixture(_ name: String) -> URL { repository.appendingPathComponent("Tests/Fixtures/" + name) }
private func pools(_ name: String) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(try Data(contentsOf: fixture(name))), failure: nil, ageSeconds: nil)
}
private func snapshot(_ resources: ResourceRowsContent, revision: UInt64 = 1) -> ServiceSnapshot {
    ServiceSnapshot(epoch: UUID(), revision: revision, admission: .open, clients: 1, work: [], studio: .notObserved,
                    resources: ResourceReading(resources: resources, queues: .notObserved))
}
private func claim(_ id: String, confirmed: Bool) -> Claim {
    Claim(id: id, lease: confirmed ? "occupied" : "unknown", label: "job " + id, liveness: confirmed ? "live" : "absent", ageSeconds: 60,
          workload: nil, reason: nil, exclusive: false, processID: 100, runnerPID: nil)
}
private func numbered(_ claims: [Claim], slots: [String], free: Int) -> ResourceRowsContent {
    ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: [
        Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: "build-lease", state: "available",
             capacity: slots.count, capacityOrigin: "configuration", held: claims.count, unknown: 0, free: free, claims: claims,
             slots: slots, members: [], waitsRecorded: true, waiting: 0),
    ])
}
private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("menubar-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
/// What the overview replay passes the launcher, less its capture: an observed source showing the pools.
private let replay = ["--observe-snapshot", "/studio.json", "--pools-snapshot", "/pools.json", "--destination", "overview"]
/// A service that hands out the same reading at every fetch and counts them.
private final class Steady: ServiceEndpoint, @unchecked Sendable {
    private let lock = NSLock()
    private let reading: ServiceSnapshot
    private var fetched = 0, detached = 0
    init(_ reading: ServiceSnapshot) { self.reading = reading }
    var fetches: Int { lock.withLock { fetched } }
    var detaches: Int { lock.withLock { detached } }
    func attach() async throws -> ServiceAttachment { lock.withLock { fetched += 1 }; return ServiceAttachment(client: UUID(), snapshot: reading) }
    func snapshot(_ client: UUID) async throws -> ServiceSnapshot { lock.withLock { fetched += 1 }; return reading }
    func detach(_ client: UUID) async { lock.withLock { detached += 1 } }
    func drain(_ client: UUID) async throws -> ServiceSnapshot { throw ServiceError.unavailable }
}
private func eventually(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<200 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}
/// One pixel of a capture as sRGB parts from 0 to 1, from the top-left corner.
private struct Pixels {
    let bitmap: NSBitmapImageRep
    init(_ png: Data) throws { bitmap = try #require(NSBitmapImageRep(data: png)) }
    func at(_ x: Int, _ y: Int) throws -> Palette.Value {
        let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        return Palette.Value(red: Double(color.redComponent), green: Double(color.greenComponent), blue: Double(color.blueComponent))
    }
    /// The pixel at a point of the meter on bar `bar`, counted from the top.
    func meter(_ point: NSPoint, bar: Int) throws -> Palette.Value {
        let scale = MenuBarMeter.captureScale
        let x = Int(((MenuBarMeter.captureMargin + point.x) * scale).rounded(.down))
        // The meter's points count up from the bar's foot; the bitmap's rows count down from the top.
        let y = Int(((CGFloat(bar + 1) * MenuBarMeter.barHeight - point.y) * scale).rounded(.down))
        return try at(x, y)
    }
}


// MARK: S-86 helpers

private let meterStudio = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0086-4000-8000-000000000001")!, name: "Meter Studio")
private let meterTrust = MonitorTestTrust(studio: meterStudio, viewer: UUID(uuidString: "5A1D0C0E-0086-4000-8000-000000000002")!,
                                          credential: "test-credential-0086-not-a-secret")
/// One reading as the Studio publishes it, from an invented pools fixture.
private func published(_ name: String, revision: UInt64) throws -> MonitorSnapshot {
    MonitorPublisher.snapshot(PublishedReading(generation: UUID(uuidString: "5A1D0C0E-0086-4000-8000-0000000000A1")!, revision: revision,
                                               resources: try pools(name)), studio: meterStudio)
}
/// Answers every exchange with whatever the test last set, a reply or a lost connection, and counts the exchanges.
private final class Switchable: MonitorTransport, @unchecked Sendable {
    enum Answer { case reply(Data), lost }
    private let lock = NSLock()
    private var answer: Answer
    private var count = 0
    init(_ answer: Answer) { self.answer = answer }
    var calls: Int { lock.withLock { count } }
    func set(_ next: Answer) { lock.withLock { answer = next } }
    func exchange(_ request: Data) async throws -> Data {
        let now = lock.withLock { () -> Answer in count += 1; return answer }
        switch now {
        case .reply(let data): return data
        case .lost: throw MonitorTransportError.unreachable
        }
    }
}
private func answer(_ snapshot: MonitorSnapshot) throws -> Switchable.Answer { .reply(try JSONEncoder().encode(MonitorReply(snapshot))) }
private func answer(_ refusal: MonitorRefusal) throws -> Switchable.Answer { .reply(try JSONEncoder().encode(MonitorReply(refusal))) }
/// A remote session over `transport` that waits `every` between reads, as the app's would but faster.
@MainActor private func remote(_ transport: Switchable, every: Duration = .milliseconds(10)) -> MonitorModel {
    MonitorModel(client: MonitorClient(trust: meterTrust, transport: transport), pause: { _ in try? await Task.sleep(for: every) })
}
private final class MemoryKeychain: MonitorCredentialKeychain, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UUID: String] = [:]
    func credential(studio: UUID) throws -> String? { lock.withLock { items[studio] } }
    func store(_ credential: String, studio: UUID) throws { lock.withLock { items[studio] = credential } }
    func remove(studio: UUID) throws { _ = lock.withLock { items.removeValue(forKey: studio) } }
}
private struct Responding: MonitorTransport {
    let responder: MonitorResponder
    func exchange(_ request: Data) async throws -> Data { await responder.answer(request) }
}
private struct FixedSource: MonitorReadingSource {
    let reading: PublishedReading
    func publishedReading() async -> PublishedReading { reading }
}

@Suite(.serialized) @MainActor struct MenuBarMeterTests {
    // MARK: Segments

    @Test func theSegmentsAreTheNumberedPlacesInOrderAndReservedPoolsAreAbsent() throws {
        let partial = try pools("pools-partial.json"), full = try pools("pools-full.json")
        #expect(MenuBarMeter.segments(partial) == [.held, .held, .held, .held, .free, .held])
        #expect(MenuBarMeter.segments(full) == Array(repeating: .held, count: 6))
        for content in [partial, full] {
            let numbered = try #require(content.headlinePool)
            #expect(MenuBarMeter.segments(content).count == ResourceRowsContent.places(numbered).count)
            // The fixtures' reserved and shared pools hold places of their own; none of them is a segment.
            #expect(content.pools.filter { $0.poolClass != "numbered" }.contains { !ResourceRowsContent.places($0).isEmpty })
        }
        // Without its numbered pool the report has no segment to give, however many reserved places it holds.
        var reservedOnly = partial
        reservedOnly.pools.removeAll { $0.poolClass == "numbered" }
        #expect(MenuBarMeter.segments(reservedOnly) == [.unknown])
        // The order is the owner's slot order, not the order its claims arrive in.
        let ordered = numbered([claim("slot-3", confirmed: true), claim("slot-1", confirmed: true)], slots: ["slot-1", "slot-2", "slot-3"], free: 1)
        #expect(MenuBarMeter.segments(ordered) == [.held, .free, .held])
    }
    @Test func anUnreadPoolIsOneUnknownMarkAndNoHollowSegment() throws {
        let report = try PoolReport.decode(try Data(contentsOf: fixture("pools-partial.json")))
        let kept = ResourceRowsContent(report, failure: "adapterFailed", ageSeconds: 3)
        let unread = try pools("pools-unavailable.json")
        for content in [kept, unread, ResourceRowsContent.notObserved, nil] as [ResourceRowsContent?] {
            let segments = MenuBarMeter.segments(content)
            #expect(segments == [.unknown])
            #expect(!segments.contains(.free))
            #expect(MenuBarMeter.spoken(segments) == PreviewStrings.text("pools.headline.unknown"))
        }
        // With no service reading at all the item still says unknown, never a row of empty places.
        #expect(MenuBarMeter.segments(CardContent.service(.connecting).resources) == [.unknown])
        #expect(MenuBarMeter.segments(CardContent.service(.setup(.unreachable)).resources) == [.unknown])
    }
    @Test func unconfirmedDiffersFromHeldByShape() throws {
        let content = numbered([claim("slot-1", confirmed: true), claim("slot-2", confirmed: false)], slots: ["slot-1", "slot-2", "slot-3"], free: 1)
        let segments = MenuBarMeter.segments(content)
        #expect(segments == [.held, .unconfirmed, .free])
        #expect(Set([MenuBarMeter.Segment.held, .unconfirmed, .free, .unknown].map { "\(MenuBarMeter.shape($0))" }).count == 4)
        // Drawn: a held bar covers its frame's corner, the unconfirmed diamond leaves it as bare as a free place's middle.
        for bar in MenuBarMeter.captureBars.indices {
            let pixels = try Pixels(MenuBarMeter.capture(segments))
            let frames = MenuBarMeter.frames(segments)
            let background = try pixels.at(0, bar * Int(MenuBarMeter.barHeight * MenuBarMeter.captureScale) + 1)
            func corner(_ frame: NSRect) -> NSPoint { NSPoint(x: frame.minX + 0.75, y: frame.maxY - 1.5) }
            #expect(try pixels.meter(corner(frames[0]), bar: bar).distance(to: background) > 10)
            #expect(try pixels.meter(corner(frames[1]), bar: bar).distance(to: background) < 1)
            #expect(try pixels.meter(NSPoint(x: frames[1].midX, y: frames[1].midY), bar: bar).distance(to: background) > 10)
        }
    }

    // MARK: The loop belongs to the app

    @Test func closingTheWindowLeavesTheOneLoopRunningAndOpeningItTwiceLeavesExactlyOne() async throws {
        let service = Steady(snapshot(try pools("pools-partial.json")))
        let model = ServiceModel(connection: ServiceConnection(endpoint: service))
        defer { model.stop() }
        // The app starts the loop; the window opens twice.
        model.start(every: .milliseconds(10))
        ServiceStudioView.opened(model)
        ServiceStudioView.opened(model)
        #expect(model.loopsStarted == 1 && model.isRunning)
        #expect(await eventually { service.fetches >= 2 })
        // The window closes: the same loop goes on reading, and nothing told the service this UI left.
        ServiceStudioView.closed(model)
        let atClose = service.fetches
        #expect(await eventually { service.fetches >= atClose + 2 })
        #expect(model.isRunning && model.loopsStarted == 1 && service.detaches == 0)
        #expect(MenuBarMeter.segments(model.content.resources) == [.held, .held, .held, .held, .free, .held])
        // Reopened, still the one.
        ServiceStudioView.opened(model)
        #expect(model.loopsStarted == 1)
        model.stop()
        #expect(!model.isRunning)
    }

    // MARK: The compact window beside the meter (S-127)

    @Test func aLostFeedMutesTheCompactMeterAndNeverShowsIdleWhileTheMenuBarKeepsItsUnknownMark() throws {
        let report = try PoolReport.decode(try Data(contentsOf: fixture("pools-partial.json")))
        let live = ResourceRowsContent(report, failure: nil, ageSeconds: nil)
        let kept = ResourceRowsContent(report, failure: "adapterFailed", ageSeconds: 3)
        func card(_ resources: ResourceRowsContent) -> CardContent { CardContent.service(.connected(snapshot(resources))).showing(.overview) }
        let now = CompactMeter.Reading(card(live)), lost = CompactMeter.Reading(card(kept))
        // Read now: drawn at full strength, its free place free.
        #expect(now.current && now.emphasis == 1 && now.marks.map(\.state) == [.held, .held, .held, .held, .free, .held])
        // The feed lost and the reading kept: muted at once, every place it held still there, and none free.
        #expect(!lost.current && lost.emphasis == ResourceRows.retainedEmphasis && lost.emphasis < 1)
        #expect(lost.marks.map(\.id) == now.marks.map(\.id) && !lost.marks.contains { $0.state == .free })
        for (before, after) in zip(now.marks, lost.marks) {
            if before.state == .free { #expect(after.state == .unread && after.symbol != nil) } else { #expect(after.state == before.state) }
        }
        // D-24: the window shows the kept figure, muted; the menu bar shows the one unknown mark, never last-known segments.
        #expect(MenuBarMeter.segments(kept) == [.unknown] && MenuBarMeter.segments(live) == now.marks.map { $0.state == .free ? .free : .held })
        // Drawn: five yellow marks read now; muted after the loss, so no mark is the held colour or the free fill at full strength.
        let held = try #require(Palette.held.value(in: .dark)), free = try #require(Palette.freeFill.value(in: .dark))
        let nowPng = try NativeCapture.png(card(live), appearance: .dark, size: WindowLayout.meter, layout: .compact)
        Attachment.record(Attachment(nowPng, named: "s127-compact-now-dark.png"))
        let lostPng = try NativeCapture.png(card(kept), appearance: .dark, size: WindowLayout.meter, layout: .compact)
        Attachment.record(Attachment(lostPng, named: "s127-compact-lost-dark.png"))
        let nowPicture = try Capture(nowPng), lostPicture = try Capture(lostPng)
        let nowHeld = try nowPicture.tiles(held).filter { $0.high >= 40 }, lostHeld = try lostPicture.tiles(held)
        #expect(nowHeld.count == 5, Comment(rawValue: "\(nowHeld.map { ($0.left, $0.top, $0.wide, $0.high) })"))
        #expect(lostHeld.isEmpty, Comment(rawValue: "\(lostHeld.count)"))
        // The fifth place, between the fourth and sixth held marks: drawn free read now, in the free fill a step off the surface;
        // after the loss it is no longer the free fill, so nothing on the meter says a place stands idle.
        let fourth = try #require(nowHeld.count == 5 ? nowHeld[3] : nil)
        let inside = (x: fourth.right + Int(CompactMeter.markGap) + 4, y: fourth.top + 4)
        let surface = try #require(Palette.surface.value(in: .dark))
        let nowFree = try nowPicture.colour(inside.x, inside.y), lostFree = try lostPicture.colour(inside.x, inside.y)
        #expect(Capture.steps(nowFree, free) < Capture.steps(nowFree, surface) && Capture.steps(nowFree, surface) > 2, Comment(rawValue: nowFree.hex))
        #expect(Capture.steps(lostFree, nowFree) > 2, Comment(rawValue: nowFree.hex + " " + lostFree.hex))
        // With no reading at all, nothing is drawn as a place and nothing says none are waiting.
        for state in [ConnectionState.connecting, .setup(.unreachable)] {
            let reading = CompactMeter.Reading(CardContent.service(state))
            #expect(reading.marks.isEmpty && !reading.current && reading.waiting.state != .none, Comment(rawValue: "\(state)"))
        }
        // A Studio the service cannot reach says so where the alert stands.
        #expect(CompactMeter.Reading(CardContent.service(.setup(.unreachable))).connection == PreviewStrings.text(CardHeader.Connection.setup.key))
    }
    @Test func closingTheCompactWindowLeavesOneFeedReadingTheSameModel() throws {
        let service = Steady(snapshot(try pools("pools-partial.json")))
        let model = ServiceModel(connection: ServiceConnection(endpoint: service))
        defer { model.stop() }
        // The app's one feed starts the one loop; the window opens, is made compact, and closes.
        let feed = MenuBarFeed(.local(model))
        let mode = CompactMode()
        ServiceStudioView.opened(model)
        CompactCommand(mode: mode).toggle()
        #expect(mode.on)
        mode.closed()
        ServiceStudioView.closed(model)
        // The meter still reads the same model through the same feed, and nothing started a second loop or a remote session.
        #expect(!mode.on && model.isRunning && model.loopsStarted == 1)
        guard case .local(let reading)? = feed.source else { Issue.record("the feed lost its source"); return }
        #expect(reading === model && feed.remoteModel == nil)
        #expect(feed.reading == .local(model.content.resources))
    }

    // MARK: Capture

    @Test func menubarPNGDrawsTheMeterOnALightAndADarkBar() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let out = directory.appendingPathComponent("menubar.png")
        let options = try PreviewOptions.parse(replay + ["--capture", out.path, "--capture-format", "menubar-png"])
        try NativeCapture.write(options, service: .connected(snapshot(try pools("pools-partial.json"))))
        let data = try Data(contentsOf: out)
        Attachment.record(Attachment(data, named: "menubar-partial.png"))
        let pixels = try Pixels(data)
        let segments: [MenuBarMeter.Segment] = [.held, .held, .held, .held, .free, .held]
        let width = MenuBarMeter.size(segments).width + 2 * MenuBarMeter.captureMargin
        #expect(pixels.bitmap.pixelsWide == Int(width * MenuBarMeter.captureScale))
        #expect(pixels.bitmap.pixelsHigh == Int(2 * MenuBarMeter.barHeight * MenuBarMeter.captureScale))
        let frames = MenuBarMeter.frames(segments)
        for (bar, appearance) in MenuBarMeter.captureBars.enumerated() {
            let surface = try #require(Palette.surface.value(in: appearance))
            let background = try pixels.at(1, bar * Int(MenuBarMeter.barHeight * MenuBarMeter.captureScale) + 1)
            #expect(background.distance(to: surface) < 2, Comment(rawValue: appearance.rawValue))
            for (index, frame) in frames.enumerated() {
                let middle = try pixels.meter(NSPoint(x: frame.midX, y: frame.midY), bar: bar)
                if index == 4 {
                    // The fifth is hollow: its middle is the bar, its edge is the free outline.
                    #expect(middle.distance(to: background) < 2, Comment(rawValue: appearance.rawValue))
                    let edge = try pixels.meter(NSPoint(x: frame.minX + 0.5, y: frame.midY), bar: bar)
                    #expect(edge.distance(to: background) > 10, Comment(rawValue: appearance.rawValue))
                } else {
                    let held = try #require(Palette.held.value(in: appearance))
                    #expect(middle.distance(to: held) < 3, Comment(rawValue: "\(appearance.rawValue) \(index)"))
                }
            }
        }
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(try Data(contentsOf: out) == MenuBarMeter.capture(segments))
    }
    @Test func anUnreadCaptureIsOneMarkOnEachBar() throws {
        let data = try MenuBarMeter.capture(MenuBarMeter.segments(try pools("pools-unavailable.json")))
        let pixels = try Pixels(data)
        #expect(pixels.bitmap.pixelsWide == Int((MenuBarMeter.markWidth + 2 * MenuBarMeter.captureMargin) * MenuBarMeter.captureScale))
        for bar in MenuBarMeter.captureBars.indices {
            let background = try pixels.at(1, bar * Int(MenuBarMeter.barHeight * MenuBarMeter.captureScale) + 1)
            let top = bar * Int(MenuBarMeter.barHeight * MenuBarMeter.captureScale)
            var marked = 0
            for y in top..<(top + Int(MenuBarMeter.barHeight * MenuBarMeter.captureScale)) {
                for x in 0..<pixels.bitmap.pixelsWide where try pixels.at(x, y).distance(to: background) > 20 { marked += 1 }
            }
            #expect(marked > 10)
        }
    }
    @Test func aCaptureRunInstallsNoStatusItem() throws {
        let directory = try scratch(); defer { try? FileManager.default.removeItem(at: directory) }
        let out = directory.appendingPathComponent("menubar.png").path
        let none: [String: String] = [:]
        // A capture of any kind, from any source, never puts the item in the menu bar: the meter's only way in is this gate.
        for arguments in [replay + ["--capture", out, "--capture-format", "menubar-png"], replay + ["--capture", out],
                          ["--service", "live", "--capture", out, "--capture-format", "menubar-png"], ["--capture", out]] {
            #expect(!SignalboxControlApp.showsMeter(try PreviewOptions.parse(arguments), environment: none), Comment(rawValue: arguments.joined(separator: " ")))
        }
        // The app-hosted test run is no place for one either.
        #expect(!SignalboxControlApp.showsMeter(try PreviewOptions.parse(["--service", "live"]), environment: ["XCTestConfigurationFilePath": "/x"]))
        #expect(!SignalboxControlApp.showsMeter(try PreviewOptions.parse(replay), environment: ["XCTestConfigurationFilePath": "/x"]))
        // A fixture has no service to show.
        #expect(!SignalboxControlApp.showsMeter(try PreviewOptions.parse([]), environment: none))
        // Only a live source, run as the app, has the item.
        #expect(SignalboxControlApp.showsMeter(try PreviewOptions.parse(["--service", "live"]), environment: none))
        #expect(SignalboxControlApp.showsMeter(try PreviewOptions.parse(replay), environment: none))
        // This test run itself installed none.
        #expect(!SignalboxControlApp.showsMeter(try PreviewOptions.parse([])))
    }
    @Test func menubarPNGIsOnlyForTheServiceRoute() throws {
        let out = "/tmp/never-written.png"
        for arguments in [["--capture", out, "--capture-format", "menubar-png"], replay + ["--capture-format", "menubar-png"],
                          replay + ["--capture", out, "--capture-format", "menubar-png", "--motion-at", "0.5"]] {
            #expect(throws: PreviewError.self, Comment(rawValue: arguments.joined(separator: " "))) { try PreviewOptions.parse(arguments) }
        }
    }

    // MARK: Words

    @Test func theMenuAndSpokenLabelArePluralCorrectInEveryLanguage() throws {
        let partial = try pools("pools-partial.json")
        #expect(MenuBarMeter.spoken(MenuBarMeter.segments(partial)) == "5 of 6 build slots held")
        #expect(MenuBarMeter.spoken([.held]) == "1 of 1 build slot held")
        #expect(MenuBarMeter.spoken([.held, .unconfirmed, .free]) == "1 of 3 build slots held, 1 holder not confirmed")
        #expect(MenuBarMeter.menuItems(partial) == [ResourceRows.headline(partial).spoken, "Open Signalbox Control", "Quit Signalbox Control"])
        #expect(MenuBarMeter.image(MenuBarMeter.segments(partial)).accessibilityDescription == "5 of 6 build slots held")
        #expect(MenuBarMeter.image([.held]).isTemplate == false)
        for language in languages {
            let one = MenuBarMeter.spoken([.held], language: language)
            let many = MenuBarMeter.spoken(MenuBarMeter.segments(partial), language: language)
            for words in [one, many] {
                #expect(!words.contains("%") && !words.contains("menubar."), Comment(rawValue: language + ": " + words))
            }
            #expect(one.contains("1") && many.contains("5") && many.contains("6"), Comment(rawValue: language))
            let items = MenuBarMeter.menuItems(partial, language: language)
            #expect(items.count == 3 && Set(items).count == 3, Comment(rawValue: language))
            #expect(items[1] != "menubar.open" && items[2] != "menubar.quit", Comment(rawValue: language))
            #expect(items[0] == ResourceRows.headline(partial, language: language).spoken, Comment(rawValue: language))
            if language != "en" {
                #expect(items[1] != "Open Signalbox Control" && items[2] != "Quit Signalbox Control", Comment(rawValue: language))
                #expect(many != "5 of 6 build slots held", Comment(rawValue: language))
            }
        }
        let expected = ["es": ("1 de 1 puesto de compilación ocupado", "5 de 6 puestos de compilación ocupados"),
                        "de": ("1 von 1 Build-Platz belegt", "5 von 6 Build-Plätzen belegt"),
                        "fr": ("1 sur 1 emplacement de build occupé", "5 sur 6 emplacements de build occupés"),
                        "ja": ("ビルドスロット 1 個中 1 個を保持中", "ビルドスロット 6 個中 5 個を保持中")]
        for (language, (one, many)) in expected {
            #expect(MenuBarMeter.spoken([.held], language: language) == one, Comment(rawValue: language))
            #expect(MenuBarMeter.spoken(MenuBarMeter.segments(partial), language: language) == many, Comment(rawValue: language))
        }
    }

    // MARK: The selected Studio (S-86)

    @Test func oneChangedSlotUpdatesTheRemoteMeterWithTheWindowClosedAndReopeningStartsNoSecondLoop() async throws {
        let before = try published("pools-partial.json", revision: 1), after = try published("pools-full.json", revision: 2)
        let transport = Switchable(try answer(before))
        let model = remote(transport)
        let feed = MenuBarFeed()
        defer { feed.select(nil); model.stop() }
        // The app selects the remote session for the meter, which starts its one loop; the window then opens and asks again.
        feed.select(.remote(model))
        #expect(model.started == 1 && model.isReading)
        model.start() // what the remote window does when it appears
        #expect(model.started == 1)
        let first: [MenuBarMeter.Segment] = [.held, .held, .held, .held, .free, .held]
        #expect(await eventually { feed.reading.segments == first })
        #expect(feed.reading == .remote(model.connection, studio: meterStudio))

        // The window closes: nothing is called. The Studio's fifth slot is taken, and the meter follows from the same session.
        transport.set(try answer(after))
        let atClose = transport.calls
        #expect(await eventually { feed.reading.segments == Array(repeating: .held, count: 6) })
        #expect(transport.calls > atClose && model.isReading && model.started == 1)
        let changed = zip(first, feed.reading.segments).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
        #expect(changed == [4])
        Attachment.record(Attachment(try MenuBarMeter.capture(first), named: "remote-before.png"))
        Attachment.record(Attachment(try MenuBarMeter.capture(feed.reading.segments), named: "remote-after.png"))

        // Reopened: still the one loop, and the meter reads the same session the window does.
        model.start()
        #expect(model.started == 1 && feed.remoteModel === model)
        #expect(MenuBarMeter.segments(model.connection, studio: meterStudio) == feed.reading.segments)
    }

    @Test func aLostStudioIsTheUnknownMarkAndARefusalClearsTheOldReading() async throws {
        let transport = Switchable(try answer(try published("pools-partial.json", revision: 1)))
        let model = remote(transport)
        let feed = MenuBarFeed(.remote(model))
        model.stop() // each read below is one step the test takes
        await model.refresh()
        #expect(feed.reading.segments == [.held, .held, .held, .held, .free, .held])
        #expect(feed.reading.spoken() == "Meter Studio (remote Studio): 5 of 6 build slots held")

        // Lost: the kept reading is last known, so the meter is the one unknown mark and says why, never the old count.
        transport.set(.lost)
        await model.refresh()
        guard case .lastKnown = model.connection else { Issue.record("not last known: \(model.connection)"); return }
        #expect(feed.reading.segments == [.unknown])
        let lost = feed.reading.spoken()
        #expect(lost.hasPrefix("Meter Studio (remote Studio): ") && lost.hasSuffix(PreviewStrings.text("monitor.state.lastKnown")))
        #expect(lost.contains(PreviewStrings.text("pools.headline.unknown")) && !lost.contains("5 of 6"))
        #expect(feed.reading.menuItems()[0] == lost)

        // Refused: the old reading is gone with it, and a reply after that reads nothing, because retry has stopped.
        transport.set(try answer(.unauthorized))
        await model.refresh()
        #expect(model.connection == .unavailable(.refused) && feed.reading.segments == [.unknown])
        #expect(feed.reading.spoken().hasSuffix(PreviewStrings.text("monitor.state.refused")))
        transport.set(try answer(try published("pools-full.json", revision: 9)))
        let calls = transport.calls
        await model.refresh()
        #expect(transport.calls == calls && model.connection == .unavailable(.refused) && feed.reading.segments == [.unknown])
        // The image is the mark, never a row of hollow places.
        #expect(MenuBarMeter.image(feed.reading.segments).size == MenuBarMeter.size([.unknown]))

        // A reply about another Studio is never drawn as this one's.
        let other = MonitorStudio(id: UUID(), name: "Other Studio")
        let foreign = MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 1, resources: try pools("pools-full.json")), studio: other)
        #expect(MenuBarMeter.segments(.connected(foreign), studio: meterStudio) == [.unknown])
        // Nor is a pool the Studio did not read now, or one it published with no slots.
        let notCurrent = try published("pools-partial.json", revision: 1).lastKnown(after: 5)
        #expect(MenuBarMeter.segments(.connected(notCurrent), studio: meterStudio) == [.unknown])
        let none = MonitorSnapshot(version: MonitorWire.version, studio: meterStudio, generation: UUID(), revision: 1, numbered: nil)
        #expect(MenuBarMeter.segments(.connected(none), studio: meterStudio) == [.unknown])
        let empty = MonitorSnapshot(version: MonitorWire.version, studio: meterStudio, generation: UUID(), revision: 1,
                                    numbered: MonitorPool(id: "numbered", state: "current", ageSeconds: nil, capacity: 0, slots: [], truncated: false))
        #expect(MenuBarMeter.segments(.connected(empty), studio: meterStudio) == [.unknown])
        let strange = MonitorSnapshot(version: MonitorWire.version, studio: meterStudio, generation: UUID(), revision: 1,
                                      numbered: MonitorPool(id: "numbered", state: "current", ageSeconds: nil, capacity: 2, slots: [
                                          MonitorSlot(id: "slot-1", state: "held", label: nil, ageSeconds: nil),
                                          MonitorSlot(id: "slot-2", state: "borrowed", label: nil, ageSeconds: nil)], truncated: false))
        #expect(MenuBarMeter.segments(.connected(strange), studio: meterStudio) == [.unknown])
        #expect(MenuBarMeter.segments(.connecting, studio: meterStudio) == [.unknown])
    }

    @Test func selectingTheLocalSourceRestoresTheServiceRouteWithNothingRemote() async throws {
        let transport = Switchable(try answer(try published("pools-full.json", revision: 1)))
        let model = remote(transport)
        let feed = MenuBarFeed(.remote(model))
        defer { feed.select(nil); model.stop() }
        #expect(await eventually { feed.reading.segments == Array(repeating: .held, count: 6) })
        // Selecting the same session again changes nothing.
        feed.select(.remote(model))
        #expect(model.isReading && model.started == 1)

        let service = Steady(snapshot(try pools("pools-partial.json")))
        let local = ServiceModel(connection: ServiceConnection(endpoint: service))
        defer { local.stop() }
        feed.select(.local(local))
        // At once: the local route and nothing of the Studio's, so no held count is carried over, and the remote loop is over.
        if case .local = feed.reading {} else { Issue.record("not local: \(feed.reading)") }
        #expect(!model.isReading && feed.remoteModel == nil && local.loopsStarted == 1 && local.isRunning)
        if local.content.resources == nil { #expect(feed.reading.segments == [.unknown]) }
        #expect(!feed.reading.spoken().contains("Meter Studio") && !feed.reading.menuItems()[0].contains("Meter Studio"))
        // Then the S-54 meter exactly, in its own words.
        #expect(await eventually { feed.reading.segments == [.held, .held, .held, .held, .free, .held] })
        #expect(feed.reading.spoken() == "5 of 6 build slots held")
        #expect(feed.reading.menuItems() == MenuBarMeter.menuItems(local.content.resources))
        // The Studio is not read again.
        let calls = transport.calls
        try await Task.sleep(for: .milliseconds(50))
        #expect(transport.calls == calls)
        // Nothing selected at all is the unknown mark.
        feed.select(nil)
        #expect(feed.reading == .unselected && feed.reading.segments == [.unknown])
    }

    @Test func aViewerSessionsMeterFollowsTheStudioItsSetupSelects() async throws {
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let owner = MonitorViewerOwner(store: FileMonitorViewerStore(url: root.appendingPathComponent("studio/viewers.json")))
        let enrollment = try owner.approve(name: "MacBook", studioName: "Viewer Studio")
        let studio = enrollment.studio
        let setup = MonitorSetupModel(store: FileMonitorConfigurationStore(url: root.appendingPathComponent("viewer/studios.json")),
                                      keychain: MemoryKeychain())
        setup.restore()
        let source = FixedSource(reading: PublishedReading(generation: UUID(), revision: 1, resources: try pools("pools-partial.json")))
        let responder = MonitorResponder(studio: studio, authorization: MonitorViewerAuthority(store: owner.store, studio: studio), source: source)
        let session = MonitorViewerSession(setup: setup) { _ in Responding(responder: responder) }
        let feed = MenuBarFeed(.viewer(session))
        defer { feed.select(nil) }
        // Setup has no Studio ready: nothing to read, and nothing local in its place.
        session.rebuild()
        #expect(session.model == nil && feed.remoteModel == nil && feed.reading == .unselected && feed.reading.segments == [.unknown])
        #expect(feed.reading.spoken().contains(PreviewStrings.text("monitor.setup.title")))
        // Trusted: the session reads the Studio, and the meter reads that session.
        setup.offer(enrollment, endpoint: "127.0.0.1:4555")
        setup.confirm()
        session.rebuild()
        let first = try #require(session.model)
        #expect(feed.remoteModel === first)
        #expect(await eventually { feed.reading.segments == [.held, .held, .held, .held, .free, .held] })
        #expect(feed.reading.spoken().hasPrefix("Viewer Studio (remote Studio): "))
        // The setup changes and the session rebuilds: the meter follows the new session, and the old one has stopped.
        session.rebuild()
        let second = try #require(session.model)
        #expect(second !== first && !first.isReading && feed.remoteModel === second)
        // Leaving the viewer for nothing ends the session the meter read.
        feed.select(nil)
        #expect(!second.isReading)
    }

    @Test func theSpokenStateNamesTheSelectedStudioInEveryLanguage() throws {
        let reading = try published("pools-partial.json", revision: 1)
        let segments = MenuBarMeter.segments(.connected(reading), studio: meterStudio)
        #expect(MenuBarMeter.spoken(.connected(reading), studio: meterStudio) == "Meter Studio (remote Studio): 5 of 6 build slots held")
        for language in languages {
            let local = MenuBarMeter.spoken(segments, language: language)
            let remote = MenuBarMeter.spoken(.connected(reading), studio: meterStudio, language: language)
            let lost = MenuBarMeter.spoken(.lastKnown(reading, .unreachable), studio: meterStudio, language: language)
            let refused = MenuBarMeter.spoken(.unavailable(.refused), studio: meterStudio, language: language)
            // The Studio is named and the local words are kept inside; local data is never spoken with a Studio's name.
            #expect(remote != local && remote.contains("Meter Studio") && remote.contains(local), Comment(rawValue: language + ": " + remote))
            #expect(!local.contains("Meter Studio"), Comment(rawValue: language))
            for words in [remote, lost, refused] {
                #expect(!words.contains("%") && !words.contains("menubar.") && !words.contains("monitor."), Comment(rawValue: language + ": " + words))
            }
            #expect(lost.contains("Meter Studio") && lost.hasSuffix(PreviewStrings.text("monitor.state.lastKnown", language: language)), Comment(rawValue: language))
            #expect(refused.hasSuffix(PreviewStrings.text("monitor.state.refused", language: language)), Comment(rawValue: language))
            let items = MenuBarMeter.menuItems(.connected(reading), studio: meterStudio, language: language)
            #expect(items == [remote, PreviewStrings.text("menubar.open", language: language), PreviewStrings.text("menubar.quit", language: language)])
            #expect(MenuBarReading.unselected.menuItems(language: language).count == 3, Comment(rawValue: language))
            if language != "en" { #expect(!remote.contains("remote Studio"), Comment(rawValue: language)) }
        }
        let marked = ["es": "Studio remoto", "de": "entferntes Studio", "fr": "Studio distant", "ja": "リモート Studio"]
        for (language, words) in marked {
            #expect(MenuBarMeter.spoken(.connected(reading), studio: meterStudio, language: language).contains(words), Comment(rawValue: language))
        }
        // The notices' count is the local service's alone.
        #expect(MenuBarReading.remote(.connected(reading), studio: meterStudio).spoken(attention: 2) == MenuBarMeter.spoken(.connected(reading), studio: meterStudio))
    }

    @Test func aRemoteRunHasTheItemOnlyAsTheAppAndItsMeterCaptureIsTheServiceOne() throws {
        let none: [String: String] = [:]
        let window = try ControlLaunch.parse(["--monitor-remote", "/t.json", "--monitor-port", "7"])
        #expect(SignalboxControlApp.showsMeter(window, environment: none))
        #expect(!SignalboxControlApp.showsMeter(window, environment: ["XCTestConfigurationFilePath": "/x"]))
        for arguments in [["--capture", "/o.png"], ["--capture-frames", "2"], ["--capture", "/o.png", "--capture-format", "menubar-png"]] {
            let launch = try ControlLaunch.parse(["--monitor-remote", "/t.json", "--monitor-port", "7"] + arguments)
            #expect(!SignalboxControlApp.showsMeter(launch, environment: none), Comment(rawValue: arguments.joined(separator: " ")))
        }
        #expect(SignalboxControlApp.showsMeter(try ControlLaunch.parse(["--monitor-viewer", "/store"]), environment: none))
        #expect(!SignalboxControlApp.showsMeter(try ControlLaunch.parse(["--monitor-viewer", "/store", "--capture", "/o.png"]), environment: none))
        #expect(!SignalboxControlApp.showsMeter(try ControlLaunch.parse(["--monitor-serve", "/viewers.json", "--observe-snapshot", "/s.json", "--pools-snapshot", "/p.json"]), environment: none))
        #expect(SignalboxControlApp.showsMeter(try ControlLaunch.parse(["--service", "live"]), environment: none))
        #expect(!SignalboxControlApp.showsMeter(try ControlLaunch.parse([]), environment: none))

        // `--capture-format menubar-png` on the remote route: one capture, both bars, nothing selected.
        let meter = try ControlLaunch.parse(["--monitor-remote", "/t.json", "--monitor-port", "7", "--capture", "/o.png", "--capture-format", "menubar-png"])
        #expect(meter == .remote(MonitorRemote(trust: URL(fileURLWithPath: "/t.json"), port: 7, capture: URL(fileURLWithPath: "/o.png"),
                                               appearance: .unspecified, meter: true)))
        let base = ["--monitor-remote", "/t.json", "--monitor-port", "7"]
        for arguments in [["--capture-format", "menubar-png"], ["--capture", "/o.png", "--capture-format", "png"],
                          ["--capture-frames", "2", "--capture-format", "menubar-png"],
                          ["--capture", "/o.png", "--capture-format", "menubar-png", "--appearance", "dark"],
                          ["--capture", "/o.png", "--capture-format", "menubar-png", "--select-job", "job-1"]] {
            #expect(throws: PreviewError.self, Comment(rawValue: arguments.joined(separator: " "))) { try ControlLaunch.parse(base + arguments) }
        }
        // Its words: the Studio as configured, the state, the segments and what is spoken.
        let reading = try published("pools-partial.json", revision: 1)
        let drawn = try JSONSerialization.jsonObject(with: MenuBarMeter.summary(.remote(.connected(reading), studio: meterStudio))) as? [String: Any]
        #expect(drawn?["source"] as? String == "remote" && drawn?["studio"] as? String == "Meter Studio" && drawn?["studioID"] as? String == "5a1d0c0e")
        #expect(drawn?["state"] as? String == "Connected" && drawn?["segments"] as? [String] == ["held", "held", "held", "held", "free", "held"])
        #expect(drawn?["spoken"] as? String == "Meter Studio (remote Studio): 5 of 6 build slots held")
        let local = try JSONSerialization.jsonObject(with: MenuBarMeter.summary(.local(try pools("pools-partial.json")))) as? [String: Any]
        #expect(local?["source"] as? String == "local" && local?["studio"] == nil && local?["spoken"] as? String == "5 of 6 build slots held")
        let unselected = try JSONSerialization.jsonObject(with: MenuBarMeter.summary(.unselected)) as? [String: Any]
        #expect(unselected?["source"] as? String == "unselected" && unselected?["segments"] as? [String] == ["unknown"])
    }
}
