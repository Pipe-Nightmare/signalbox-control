import AppKit
import Foundation
import Testing
@testable import SignalboxControl
// The menu-bar meter (S-54): one segment per numbered place in slot order, an unread pool one unknown mark, each state
// its own shape; the app's one refresh loop outlives the window; a capture draws the meter on a light and a dark bar and
// makes no status item; and the menu and spoken label in every language.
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
}
