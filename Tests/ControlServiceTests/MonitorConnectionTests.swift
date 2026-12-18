import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// S-83: the Mac's remote mode reads one Studio slot through the viewer-only monitor protocol. Every seam is
// injected: the published reading, the viewer's authorization, the Studio's identity and the transport.

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private func report(_ name: String) throws -> PoolReport {
    try PoolReport.decode(try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name)))
}
private func pools(_ name: String) throws -> ResourceRowsContent { ResourceRowsContent(try report(name), failure: nil, ageSeconds: nil) }

private let studio = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0083-4000-8000-000000000001")!, name: "Test Studio")
private let trust = MonitorTestTrust(studio: studio, viewer: UUID(uuidString: "5A1D0C0E-0083-4000-8000-000000000002")!,
                                     credential: "test-credential-0083-not-a-secret")

/// A published reading that counts how often it is read.
private final class Published: MonitorReadingSource, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    let reading: PublishedReading
    init(_ resources: ResourceRowsContent?) { reading = PublishedReading(generation: UUID(), revision: 7, resources: resources) }
    var reads: Int { lock.lock(); defer { lock.unlock() }; return count }
    func publishedReading() async -> PublishedReading { lock.withLock { count += 1 }; return reading }
}
/// Hands each request straight to a responder, as the listener would after framing.
private struct InProcess: MonitorTransport {
    let responder: MonitorResponder
    func exchange(_ request: Data) async throws -> Data { await responder.answer(request) }
}
/// A transport that never reaches anything, and counts the attempts.
private final class Unreachable: MonitorTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    func exchange(_ request: Data) async throws -> Data { lock.withLock { count += 1 }; throw MonitorTransportError.unreachable }
}
private func responder(_ source: any MonitorReadingSource, studio served: MonitorStudio = studio) -> MonitorResponder {
    MonitorResponder(studio: served, authorization: MonitorViewerGrant(trust), source: source)
}
private func request(version: Int = MonitorWire.version, kind: String = MonitorWire.read, studio id: UUID = studio.id,
                     viewer: UUID = trust.viewer, credential: String = trust.credential) throws -> Data {
    try JSONEncoder().encode(MonitorRequest(version: version, request: kind, studio: id, viewer: viewer, credential: credential))
}
/// Every key anywhere in a JSON document.
private func keys(_ value: Any) -> Set<String> {
    if let object = value as? [String: Any] { return object.reduce(into: Set(object.keys)) { $0.formUnion(keys($1.value)) } }
    if let array = value as? [Any] { return array.reduce(into: Set<String>()) { $0.formUnion(keys($1)) } }
    return []
}

// Doubles for the service host: a Studio observer and a pools source that count their reads, and a pause that holds.
private final class CountingStudio: StudioObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    func observe() async -> StudioState {
        lock.withLock { count += 1 }
        return StudioState(status: .idle, jobLabels: [], ageSeconds: 0, lastKnownJobCount: 0, availableCapacity: 1, degraded: nil)
    }
}
private final class CountingPools: ResourceObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    let reading: ResourceReading
    init(_ resources: ResourceRowsContent) { reading = ResourceReading(resources: resources, queues: .notObserved) }
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    func observe() async -> ResourceReading { lock.withLock { count += 1 }; return reading }
}

@MainActor struct MonitorConnectionTests {
    @Test func oneTrustedViewerReceivesOneLabelledSlotAndAMissingSlotStaysUnknown() async throws {
        let local = try pools("pools-one-slot.json")
        let source = Published(local)
        let client = MonitorClient(trust: trust, transport: InProcess(responder: responder(source)))
        let connection = await client.read()
        guard case .connected(let snapshot) = connection else { Issue.record("no reading: \(connection)"); return }
        #expect(snapshot.studio == studio && snapshot.revision == 7 && snapshot.numbered?.state == "current")
        #expect(snapshot.numbered?.slots == [MonitorSlot(id: "slot-1", state: "held", label: "verify-app.sh orchard-ios S-12", ageSeconds: 540)])
        // The remote tile says exactly what the local window's tile for the same place says.
        let content = MonitorContent(connection, studio: studio)
        let pool = try #require(local.pools.first { $0.poolClass == "numbered" })
        let expected = SlotTile.contents(pool)
        #expect(content.tiles.count == 1 && expected.count == 1)
        let tile = try #require(content.tiles.first), want = try #require(expected.first)
        #expect(tile.id == want.id && tile.state == .held && tile.title == want.title && tile.status == want.status && tile.spoken == want.spoken)
        #expect(tile.spoken.contains("verify-app.sh orchard-ios S-12"))
        // The Studio is named as this viewer was configured, with the start of its identifier.
        #expect(content.studioName == "Test Studio" && content.studioID == "5a1d0c0e" && content.connected)
        #expect(content.stateKey == "monitor.state.connected")

        // A Studio that has published no pools, or no numbered pool, sends none, and the slots read unknown, not free.
        for missing in [nil, ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: [])] {
            let read = await MonitorClient(trust: trust, transport: InProcess(responder: responder(Published(missing)))).read()
            guard case .connected(let empty) = read else { Issue.record("no reading"); continue }
            #expect(empty.numbered == nil)
            let shown = MonitorContent(read, studio: studio)
            #expect(shown.slotsUnknown && shown.poolState == nil && shown.connected)
        }
        // Nothing read at all is unknown as well, and is never connected.
        let none = MonitorContent(.unavailable(.unreachable), studio: studio)
        #expect(none.slotsUnknown && !none.connected && none.stateKey == "monitor.state.unreachable")
        #expect(MonitorContent(.connecting, studio: studio).slotsUnknown)

        // A kept read is last known with its age, and a slot its owner counted free is unread there, never free.
        let kept = ResourceRowsContent(try report("pools-partial.json"), failure: "adapterFailed", ageSeconds: 40)
        let keptPool = try #require(MonitorPublisher.numbered(kept))
        #expect(keptPool.state == "lastKnown" && keptPool.ageSeconds == 40)
        #expect(!keptPool.slots.contains { $0.state == "free" })
        let keptTiles = keptPool.tiles()
        #expect(!keptTiles.isEmpty && !keptTiles.contains { $0.state == .free })
        // The same pool read now offers its free place; an unknown word on the wire is unread, not free.
        let fresh = try #require(MonitorPublisher.numbered(try pools("pools-partial.json")))
        #expect(fresh.state == "current" && fresh.slots.contains { $0.id == "slot-5" && $0.state == "free" })
        let odd = MonitorPool(id: "numbered", state: "current", ageSeconds: nil, capacity: 1,
                              slots: [MonitorSlot(id: "slot-1", state: "vacant", label: nil, ageSeconds: nil)], truncated: false)
        #expect(odd.places.map(\.state) == [.unread])
        let stale = MonitorPool(id: "numbered", state: "unknown", ageSeconds: nil, capacity: 1,
                                slots: [MonitorSlot(id: "slot-1", state: "free", label: nil, ageSeconds: nil)], truncated: false)
        #expect(stale.places.map(\.state) == [.unread] && stale.rows.free == nil)
    }

    @Test func aWrongStudioUnknownViewerUnsupportedVersionOrNonReadRequestGetsNoReading() async throws {
        let source = Published(try pools("pools-one-slot.json"))
        let served = responder(source)
        let other = UUID(uuidString: "5A1D0C0E-0083-4000-8000-0000000000FF")!
        let refused: [(Data, MonitorRefusal)] = [
            (try request(studio: other), .wrongStudio),
            (try request(viewer: other), .unauthorized),
            (try request(credential: "test-credential-0083-not-the-one"), .unauthorized),
            (try request(credential: ""), .unauthorized),
            (try request(version: 2), .unsupportedVersion),
            (try request(kind: "drain"), .unsupportedRequest),
            (try request(kind: "attach"), .unsupportedRequest),
            (Data("{\"version\":1,\"request\":\"read\"}".utf8), .malformed),
            (Data("not json".utf8), .malformed),
            (Data(count: MonitorWire.mostRequestBytes + 1), .oversized),
        ]
        for (bytes, refusal) in refused {
            let reply = await served.reply(bytes)
            #expect(reply.refusal == refusal && reply.snapshot == nil)
        }
        // Nothing refused ever read the published reading.
        #expect(source.reads == 0)
        _ = await served.reply(try request())
        #expect(source.reads == 1)

        // The viewer shows each refusal as a state, with no reading.
        let wrongTrust = MonitorTestTrust(studio: MonitorStudio(id: other, name: "Elsewhere"), viewer: trust.viewer, credential: trust.credential)
        let wrongRead = await MonitorClient(trust: wrongTrust, transport: InProcess(responder: served)).read()
        #expect(wrongRead == .unavailable(.wrongStudio))
        let stranger = MonitorTestTrust(studio: studio, viewer: other, credential: trust.credential)
        let strangerRead = await MonitorClient(trust: stranger, transport: InProcess(responder: served)).read()
        #expect(strangerRead == .unavailable(.refused))
        // A service that is a different Studio but answers anyway is still not the configured Studio.
        let impostor = responder(source, studio: MonitorStudio(id: other, name: "Test Studio"))
        let answered = await impostor.answer(try JSONEncoder().encode(MonitorRequest(version: 1, request: "read", studio: other,
                                                                                    viewer: trust.viewer, credential: trust.credential)))
        #expect(MonitorClient.accept(answered, studio: studio) == .unavailable(.wrongStudio))
        #expect(MonitorContent(MonitorClient.accept(answered, studio: studio), studio: studio).slotsUnknown)
        // A snapshot for another Studio handed to the window is not drawn either.
        let foreign = try #require(try JSONDecoder().decode(MonitorReply.self, from: answered).snapshot)
        #expect(MonitorContent(.connected(foreign), studio: studio).slotsUnknown)
        // A reply of another version, or one that cannot be read, is no reading.
        #expect(MonitorClient.accept(Data("{\"version\":2,\"snapshot\":{}}".utf8), studio: studio) == .unavailable(.incompatible))
        #expect(MonitorClient.accept(Data("{}".utf8), studio: studio) == .unavailable(.unreadable))
        #expect(MonitorClient.accept(Data("{\"version\":1}".utf8), studio: studio) == .unavailable(.unreadable))
        #expect(MonitorClient.accept(Data(count: MonitorWire.mostReplyBytes + 1), studio: studio) == .unavailable(.unreadable))
        #expect(MonitorFailure(.unsupportedVersion) == .incompatible && MonitorFailure(.oversized) == .unreadable)
        // The request a viewer sends is always a read of the configured Studio.
        let sent = MonitorClient(trust: trust, transport: Unreachable()).request
        #expect(sent.request == "read" && sent.studio == studio.id && sent.version == 1)
    }

    @Test func theWireCarriesOnlyAllowlistedFieldsAndReadingChangesNothing() async throws {
        // The full fixture holds process IDs, process starts, owners, reasons, waits and source paths: none crosses.
        let full = try pools("pools-full.json")
        let reply = MonitorReply(MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 3, resources: full), studio: studio))
        let data = try JSONEncoder().encode(reply)
        let object = try JSONSerialization.jsonObject(with: data)
        // S-128 adds the other pools' summaries, each pool's own count, capacity origin and waiters, and no more.
        let allowed: Set<String> = ["version", "snapshot", "studio", "id", "name", "generation", "revision", "numbered", "state",
                                    "ageSeconds", "capacity", "slots", "truncated", "label", "pools", "rows", "withheld", "poolClass",
                                    "held", "origin", "waiting", "waitersRecorded"]
        #expect(keys(object).isSubset(of: allowed))
        let text = String(decoding: data, as: UTF8.self)
        for forbidden in ["86587", "pid", "processStart", "/fixture", "build-lease.sh", "workingDirectory", "owner", "reason", "waits"] {
            #expect(!text.contains(forbidden), "\(forbidden) crossed the wire")
        }
        #expect(reply.snapshot?.numbered?.slots.count == 6)
        // A label naming a path is withheld whole; control characters go; length is bounded.
        #expect(MonitorPublisher.label("build /Users/someone/repo") == nil && MonitorPublisher.label("~/work verify") == nil)
        #expect(MonitorPublisher.label("canary:slice/s07-tide-table") == "canary:slice/s07-tide-table")
        #expect(MonitorPublisher.label("a\u{7}b\nc") == "abc" && MonitorPublisher.label("") == nil && MonitorPublisher.label(nil) == nil)
        #expect(MonitorPublisher.label(String(repeating: "x", count: 500))?.count == MonitorWire.mostLabelCharacters)
        // A pool with more places than the bound sends the bound and says it was cut.
        let many = ResourceRowsContent.Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: nil, state: "available",
                                            capacity: 40, capacityOrigin: "configuration", held: 0, unknown: 0, free: 40, claims: [],
                                            slots: (1...40).map { "slot-\($0)" }, members: [], waitsRecorded: true, waiting: 0)
        let bounded = try #require(MonitorPublisher.numbered(ResourceRowsContent(state: "observed", reason: nil, lastKnown: false,
                                                                                 ageSeconds: nil, pools: [many])))
        #expect(bounded.slots.count == MonitorWire.mostSlots && bounded.truncated)

        // Reading through the monitor attaches no client, starts nothing and reads no source again.
        let studioReads = CountingStudio(), poolReads = CountingPools(try pools("pools-one-slot.json"))
        let held = AsyncStream<Void>.makeStream()
        let host = ControlServiceHost(observer: studioReads, pause: { for await _ in held.stream {} }, resources: poolReads)
        let served = MonitorResponder(studio: studio, authorization: MonitorViewerGrant(trust), source: host)
        let before = await served.reply(try request())
        #expect(before.snapshot?.numbered == nil) // nothing published yet: unknown, not free
        let clientsBefore = await host.snapshotClientCount()
        #expect(studioReads.calls == 0 && poolReads.calls == 0 && clientsBefore == 0)
        await host.startObserving()
        let (studioAfterStart, poolsAfterStart) = (studioReads.calls, poolReads.calls)
        let revision = (await host.publishedReading()).revision
        for _ in 0..<3 { _ = await served.reply(try request()) }
        _ = await served.reply(try request(kind: "drain"))
        let after = await served.reply(try request())
        #expect(after.snapshot?.numbered?.slots.map(\.id) == ["slot-1"] && after.snapshot?.revision == revision)
        #expect(studioReads.calls == studioAfterStart && poolReads.calls == poolsAfterStart)
        let clientsAfter = await host.snapshotClientCount()
        #expect(clientsAfter == 0)
        // The drain request changed no admission: a UI that attaches now finds it open.
        let attached = try await host.attach()
        #expect(attached.snapshot.admission == .open)
        await host.stopObserving()
        held.continuation.finish()

        // The listener is off unless configured, and a configured one answers on loopback with the same reading.
        await #expect(throws: MonitorListener.StartFailure.disabled) { try await MonitorListener(responder: served).start() }
        let listener = MonitorListener(configuration: .init(enabled: true), responder: responder(Published(try pools("pools-one-slot.json"))))
        let port = try await listener.start()
        #expect(port > 0)
        let remote = await MonitorClient(trust: trust, transport: LoopbackMonitorTransport(port: port)).read()
        guard case .connected(let overLoopback) = remote else { Issue.record("no loopback reading: \(remote)"); return }
        #expect(overLoopback.numbered?.slots.first?.label == "verify-app.sh orchard-ios S-12")
        // An oversized frame is refused without being read.
        let refusedOversize = await MonitorClient(trust: MonitorTestTrust(studio: studio, viewer: trust.viewer,
                                                                          credential: String(repeating: "c", count: MonitorWire.mostRequestBytes)),
                                                  transport: LoopbackMonitorTransport(port: port)).read()
        #expect(refusedOversize == .unavailable(.unreadable))
        listener.stop()
    }

    @Test func theLocalWindowStillUsesItsServiceAndARemoteFailureNeverFallsBack() async throws {
        // The local routes are parsed as before: the registered service is still the XPC route.
        guard case .local(let local) = try ControlLaunch.parse(["--service", "live"]) else { Issue.record("not local"); return }
        #expect(local.service && local.observe == nil)
        #expect(try ControlLaunch.parse([]) == .local(try PreviewOptions.parse([])))
        // The remote mode is its own route and runs with no local route at all.
        let remote = try ControlLaunch.parse(["--monitor-remote", "/trust.json", "--monitor-port", "4555"])
        #expect(remote == .remote(MonitorRemote(trust: URL(fileURLWithPath: "/trust.json"), port: 4555, capture: nil, appearance: .dark)))
        #expect(!PreviewOptions.local.service && PreviewOptions.local.observe == nil && !PreviewOptions.local.linkLive)
        for args in [["--monitor-remote", "/trust.json", "--monitor-port", "4555", "--service", "live"],
                     ["--service", "live", "--monitor-remote", "/trust.json", "--monitor-port", "4555"],
                     ["--monitor-remote", "/trust.json", "--monitor-port", "4555", "--observe", "live"],
                     ["--monitor-remote", "trust.json", "--monitor-port", "4555"],
                     ["--monitor-remote", "/trust.json"],
                     ["--monitor-remote", "/trust.json", "--monitor-port", "0"],
                     ["--monitor-remote", "/trust.json", "--monitor-port", "4555", "--appearance", "dark"],
                     ["--monitor-serve", "/trust.json", "--pools-snapshot", "/pools.json"],
                     ["--monitor-serve", "/trust.json", "--observe-snapshot", "/s.json", "--pools-snapshot", "/p.json", "--service", "live"]] {
            #expect(throws: (any Error).self) { try ControlLaunch.parse(args) }
        }
        let captured = try ControlLaunch.parse(["--monitor-remote", "/t.json", "--monitor-port", "1", "--capture", "-", "--appearance", "light"])
        #expect(captured == .remote(MonitorRemote(trust: URL(fileURLWithPath: "/t.json"), port: 1, capture: URL(fileURLWithPath: "/dev/stdout"),
                                                  appearance: .light)))
        let serve = try ControlLaunch.parse(["--monitor-serve", "/t.json", "--observe-snapshot", "/s.json", "--pools-snapshot", "/p.json"])
        #expect(serve == .serve(MonitorServe.Options(viewers: URL(fileURLWithPath: "/t.json"), studioSnapshot: URL(fileURLWithPath: "/s.json"),
                                                     poolsSnapshot: URL(fileURLWithPath: "/p.json"), port: 0)))
        // A Studio that cannot be reached is shown as unreachable with its slots unknown; only the monitor transport was tried.
        let transport = Unreachable()
        let model = MonitorModel(client: MonitorClient(trust: trust, transport: transport))
        #expect(model.connection == .connecting && model.content.slotsUnknown)
        await model.refresh()
        #expect(model.connection == .unavailable(.unreachable) && transport.calls == 1)
        #expect(model.content.slotsUnknown && !model.content.connected && model.content.stateKey == "monitor.state.unreachable")
        // A refused port on loopback is unreachable too.
        let refusedPort = await MonitorClient(trust: trust, transport: LoopbackMonitorTransport(port: 1, timeout: .seconds(2))).read()
        #expect(refusedPort == .unavailable(.unreachable))

        // The trust file is read whole, and a short credential is no credential.
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sbx-s83-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("trust.json")
        try JSONEncoder().encode(trust).write(to: file)
        #expect(try MonitorTestTrust.read(file) == trust)
        try JSONEncoder().encode(MonitorTestTrust(studio: studio, viewer: trust.viewer, credential: "short")).write(to: file)
        #expect(throws: (any Error).self) { try MonitorTestTrust.read(file) }

        // Every word the remote window draws is in all five languages, and each language draws.
        let shown = MonitorContent(.connected(MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 1,
                                                                                         resources: try pools("pools-one-slot.json")),
                                                                        studio: studio)), studio: studio)
        var keys: Set<String> = ["monitor.title", "monitor.accessibility", "monitor.footer", "monitor.state.connecting",
                                 "monitor.state.connected", "monitor.slots.unknown", "monitor.slots.notCurrent"]
        MonitorFailure.allCases.forEach { keys.insert($0.key) }
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", "\(language) \(key)")
            }
            let connected = try MonitorCapture.png(shown, language: language)
            let unknown = try MonitorCapture.png(MonitorContent(.unavailable(.refused), studio: studio), language: language)
            #expect(connected.count > 10_000 && unknown.count > 10_000 && connected != unknown)
        }
        let drawn = try #require(JSONSerialization.jsonObject(with: MonitorCapture.summary(shown)) as? [String: Any])
        #expect(drawn["studio"] as? String == "Test Studio" && drawn["state"] as? String == "Connected")
    }
}

// S-128: the viewer's board. The snapshot gains the other pools and verified place-to-job links, each optional, so a Studio and a
// viewer from before it keep reading each other's base fields; a missing or oversized addition reads unknown or partial.
/// What a viewer from before S-128 decodes: the base fields alone, as it was built to read them.
private struct BaseSnapshot: Decodable, Equatable {
    struct Slot: Decodable, Equatable { let id: String; let state: String; let label: String?; let ageSeconds: Int? }
    struct Pool: Decodable, Equatable { let id: String; let state: String; let ageSeconds: Int?; let capacity: Int?; let slots: [Slot]; let truncated: Bool }
    let version: Int
    let studio: MonitorStudio
    let generation: UUID
    let revision: UInt64
    let numbered: Pool?
}
private struct BaseReply: Decodable { let version: Int; let snapshot: BaseSnapshot? }
/// The snapshot's JSON with every S-128 and S-129 key taken out, as a Studio from before S-128 sends it.
private func withoutAdditions(_ data: Data) throws -> Data {
    func strip(_ value: Any) -> Any {
        if var object = value as? [String: Any] {
            for key in ["pools", "job", "poolClass", "held", "origin", "waiting", "waitersRecorded", "history"] { object.removeValue(forKey: key) }
            return object.mapValues(strip)
        }
        if let array = value as? [Any] { return array.map(strip) }
        return value
    }
    return try JSONSerialization.data(withJSONObject: strip(try JSONSerialization.jsonObject(with: data)))
}

extension MonitorConnectionTests {
    @Test func oldAndNewPeersKeepTheirBaseFieldsInBothDirections() throws {
        let full = try pools("pools-full.json")
        let snapshot = MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 9, resources: full), studio: studio)
        let data = try JSONEncoder().encode(MonitorReply(snapshot))
        // The new Studio sends the other pools: every pool of places but the numbered one and the allowances, in the owner's order.
        let others = try #require(snapshot.pools)
        #expect(others.rows.map(\.id) == ["gate", "ui", "interactive", "ui-gate-macos", "ui-gate-ios"] && !others.truncated && !others.withheld)
        #expect(others.rows.allSatisfy { $0.state == "current" && $0.held != nil && $0.poolClass != nil })
        #expect(snapshot.numbered?.held == 6 && snapshot.numbered?.origin == "configuration" && snapshot.numbered?.waitersRecorded == true)

        // A viewer from before S-128 reads the new Studio's base fields exactly as it read them before.
        let old = try #require(try JSONDecoder().decode(BaseReply.self, from: data).snapshot)
        #expect(old.revision == 9 && old.studio == studio && old.numbered?.slots.map(\.id) == snapshot.numbered?.slots.map(\.id))
        #expect(old.numbered?.slots.map(\.label) == snapshot.numbered?.slots.map(\.label) && old.numbered?.state == "current")

        // A new viewer reads a Studio from before S-128: the same places, its headline counted from the places it sent, and the
        // other pools unknown, never none.
        let older = MonitorContent(MonitorClient.accept(try withoutAdditions(data), studio: studio), studio: studio)
        let newer = MonitorContent(MonitorClient.accept(data, studio: studio), studio: studio)
        #expect(older.connected && older.tiles == newer.tiles && older.links.isEmpty)
        #expect(older.otherPools == .unknown && newer.otherPools == .complete)
        #expect(MonitorHostBlock.poolsNote(older) == MonitorHostBlock.poolsUnknownKey)
        #expect(MonitorHostBlock.poolsNote(newer) == nil)
        let olderBoard = try #require(older.resources), newerBoard = try #require(newer.resources)
        #expect(olderBoard.headline.occupied == 6 && olderBoard.headline.capacity == 6 && newerBoard.headline == olderBoard.headline)
        #expect(olderBoard.pools.map(\.id) == ["numbered"] && newerBoard.pools.count == 6)
        // The local board's own pools say the same of every meter the remote board draws.
        let local = ResourceMeters(full).rows, remote = ResourceMeters(newerBoard).rows
        #expect(remote.map(\.name) == local.map(\.name) && remote.map(\.count) == local.map(\.count))
        #expect(remote.map { $0.segments.map(\.state) } == local.map { $0.segments.map(\.state) })
        #expect(ResourceMeters(olderBoard).rows.isEmpty)
    }

    @Test func aMissingOrOversizedAdditionReadsUnknownOrPartialAndTheBaseStays() throws {
        // No pools read: none are sent, and the viewer's board says its pools are unknown.
        let none = MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 1, resources: nil), studio: studio)
        #expect(none.pools == nil && none.numbered == nil)
        let unread = MonitorContent(.connected(none), studio: studio)
        #expect(unread.otherPools == .unknown && unread.resources?.headline.state == .unknown)

        // More pools than one snapshot carries: the bound is sent and the rest are said to be cut, so the board reads partial.
        let many = (1...(MonitorWire.mostPools + 2)).map { index in
            ResourceRowsContent.Pool(id: "pool-\(index)", poolClass: "reserved", claimKind: "physical", owner: "someone", state: "available",
                                     capacity: 1, capacityOrigin: "configuration", held: 0, unknown: 0, free: 1, claims: [],
                                     slots: ["p\(index)-1"], members: [], waitsRecorded: true, waiting: 0)
        }
        let cut = try #require(MonitorPublisher.others(ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil,
                                                                           pools: many)))
        #expect(cut.rows.count == MonitorWire.mostPools && cut.truncated)
        var snapshot = MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 2, resources: try pools("pools-full.json")), studio: studio)
        snapshot.pools = cut
        #expect(MonitorContent(.connected(snapshot), studio: studio).otherPools == .partial)
        #expect(MonitorHostBlock.poolsNote(MonitorContent(.connected(snapshot), studio: studio)) == MonitorHostBlock.poolsPartialKey)

        // Additions that would pass the reply limit are withheld whole: the pools say so and every place keeps only its base fields.
        let base = snapshot.numbered
        let fitted = MonitorPublisher.fitted(snapshot: &snapshot, limit: 1_000)
        #expect(fitted.pools?.withheld == true && fitted.pools?.rows.isEmpty == true && fitted.numbered?.slots.allSatisfy { $0.job == nil } == true)
        #expect(fitted.numbered?.slots.map(\.id) == base?.slots.map(\.id) && fitted.numbered?.slots.map(\.label) == base?.slots.map(\.label))
        let withheld = MonitorContent(.connected(fitted), studio: studio)
        #expect(withheld.otherPools == .unknown && withheld.resources?.pools.map(\.id) == ["numbered"])
        // A reply that fits is left as it is.
        var small = none
        #expect(MonitorPublisher.fitted(snapshot: &small) == none)
        // Over the real limit the listener's reply still fits once the additions are withheld.
        let wide = (1...MonitorWire.mostPools).map { index in
            ResourceRowsContent.Pool(id: "pool-\(index)", poolClass: "reserved", claimKind: "physical", owner: nil, state: "available",
                                     capacity: MonitorWire.mostSlots, capacityOrigin: "configuration", held: MonitorWire.mostSlots, unknown: 0, free: 0,
                                     claims: (1...MonitorWire.mostSlots).map { place in
                                         ResourceRowsContent.Claim(id: "p\(index)-\(place)", lease: "occupied", label: String(repeating: "w", count: 500),
                                                                   liveness: nil, ageSeconds: 1, workload: nil, reason: nil, exclusive: false,
                                                                   processID: nil, runnerPID: nil)
                                     },
                                     slots: (1...MonitorWire.mostSlots).map { "p\(index)-\($0)" }, members: [], waitsRecorded: true, waiting: 0)
        }
        var big = MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 3, resources: ResourceRowsContent(
            state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: wide)), studio: studio)
        #expect(try JSONEncoder().encode(MonitorReply(big)).count <= MonitorWire.mostReplyBytes)
        let rows = big.pools?.rows ?? []
        big.pools?.rows = Array(repeating: rows, count: 8).flatMap { $0 }
        #expect(try JSONEncoder().encode(MonitorReply(big)).count > MonitorWire.mostReplyBytes)
        let trimmed = MonitorPublisher.fitted(snapshot: &big)
        let trimmedBytes = try JSONEncoder().encode(MonitorReply(trimmed)).count
        #expect(trimmed.pools?.withheld == true && trimmedBytes <= MonitorWire.mostReplyBytes)
    }
}

// S-129: the numbered pool's activity crosses as each place's observed spans against the snapshot's one anchor, with no holder,
// process or path; bounded in spans and bytes; optional both ways; and read without touching retention or any collector.
private let dayMs = 86_400_000
/// A pools fixture's numbered pool id and a history export of its places with these spans, holder and process on each.
private func export(_ pool: String, _ places: [[(String, Int, Int)]], holder: String? = "verify /Users/someone/repo", pid: Int32? = 86587) -> HoldHistory.Export {
    HoldHistory.Export(clockNanoseconds: 0, windowSeconds: dayMs / 1000, places: places.enumerated().map { index, spans in
        HoldHistory.Export.Place(pool: pool, poolClass: "numbered", place: index + 1, slot: "slot-\(index + 1)", from: -Double(dayMs / 1000),
                                 spans: spans.map { HoldHistory.Export.Span(state: $0.0, holder: $0.0 == "idle" ? nil : holder, processID: $0.0 == "idle" ? nil : pid,
                                                                            from: Double($0.1) / 1000, to: Double($0.2) / 1000) })
    })
}
private struct Fixed: MonitorReadingSource {
    let reading: PublishedReading
    init(_ reading: PublishedReading) { self.reading = reading }
    func publishedReading() async -> PublishedReading { reading }
}
private final class FixedClock: MonotonicClock, @unchecked Sendable { func nowNanoseconds() -> UInt64 { 9_000 * 1_000_000_000 } }

extension MonitorConnectionTests {
    @Test func theHistoryCarriesOnlyEachSpansStateWithinItsBoundsAndOmittedOrWithheldHistoryStaysUnknown() throws {
        let full = try pools("pools-full.json")
        let pool = try #require(full.pools.first { $0.poolClass == "numbered" }).id
        // Two holders back to back on place 1 are one held span once their holders stay on the Studio; the unknown between
        // place 2's two observed spans is a gap, never idle. A reserved pool's place is not sent.
        var history = export(pool, [[("unknown", -dayMs, -7_200_000), ("held", -7_200_000, -3_600_000), ("held", -3_600_000, 0)],
                                    [("idle", -7_200_000, -5_400_000), ("unknown", -5_400_000, -1_800_000), ("unconfirmed", -1_800_000, 0)]])
        history.places.append(HoldHistory.Export.Place(pool: "gate", poolClass: "reserved", place: 1, slot: "slot-gate-86587", from: -86_400,
                                                       spans: [HoldHistory.Export.Span(state: "held", holder: "gate", processID: 86587, from: -60, to: 0)]))
        let snapshot = MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 4, resources: full, history: history), studio: studio)
        let sent = try #require(snapshot.history)
        #expect(sent.windowSeconds == 86_400 && !sent.truncated && !sent.withheld)
        #expect(sent.places.map(\.place) == [1, 2])
        #expect(sent.places[0].spans == [.init(state: "held", from: -7_200_000, to: 0)])
        #expect(sent.places[1].spans == [.init(state: "idle", from: -7_200_000, to: -5_400_000), .init(state: "unconfirmed", from: -1_800_000, to: 0)])
        let data = try JSONEncoder().encode(MonitorReply(snapshot))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let historyKeys = keys(try #require((object["snapshot"] as? [String: Any])?["history"]))
        #expect(historyKeys == ["windowSeconds", "places", "place", "spans", "state", "from", "to", "truncated", "withheld"])
        let text = String(decoding: try JSONEncoder().encode(sent), as: UTF8.self)
        for forbidden in ["86587", "holder", "processID", "pid", "/Users", "verify", "slot-", "gate", "unknown", "clock"] {
            #expect(!text.contains(forbidden), "\(forbidden) crossed the wire")
        }
        // The viewer draws the Studio's figures and lanes from it: two hours held on place 1, place 2 unknown for an hour.
        let shown = try #require(MonitorContent(MonitorClient.accept(data, studio: studio), studio: studio).history)
        #expect(shown.activity(seconds: 3 * 3600) == history.activity(seconds: 3 * 3600))
        #expect(CardContent.viewer(MonitorContent(.connected(snapshot), studio: studio)).history == shown)

        // Spans are bounded: a place with more than its share sends its latest, says so, and leaves the older time unknown.
        let flips = (0..<2_000).map { index in (index % 2 == 0 ? "held" : "idle", -(2_000 - index) * 10_000, -(1_999 - index) * 10_000) }
        let many = try #require(MonitorPublisher.history(export(pool, [flips]), resources: full))
        #expect(many.truncated && many.places[0].spans.count == MonitorWire.mostHistorySpans)
        #expect(many.places[0].spans.last?.to == 0 && many.places[0].spans.first?.from == -MonitorWire.mostHistorySpans * 10_000)
        let six = try #require(MonitorPublisher.history(export(pool, Array(repeating: flips, count: 6)), resources: full))
        #expect(six.places.count == 6 && six.places.allSatisfy { $0.spans.count == MonitorWire.mostHistorySpans / 6 })
        // At the bound, every place full, the history is under a third of the reply limit, so it fits beside a full snapshot.
        let most = try #require(MonitorPublisher.history(export(pool, Array(repeating: flips, count: MonitorWire.mostSlots + 4)), resources: full))
        #expect(most.places.count == MonitorWire.mostSlots && most.truncated)
        #expect(most.places.reduce(0) { $0 + $1.spans.count } <= MonitorWire.mostHistorySpans)
        #expect(try JSONEncoder().encode(most).count < MonitorWire.mostReplyBytes / 3)
        // A truncated place's older time is unknown on the viewer, never idle: it covers only what was sent.
        let numbered = try #require(snapshot.numbered)
        let kept = try #require(many.export(pool: numbered))
        #expect(kept.activity()?.summary.coveredMilliseconds == MonitorWire.mostHistorySpans * 10_000)

        // A reply that would still pass the limit once the S-128 additions go withholds the history too, and says so.
        var tight = snapshot
        let base = try JSONEncoder().encode(MonitorReply({ var bare = snapshot; bare.pools = nil; bare.history = nil; return bare }())).count
        let fitted = MonitorPublisher.fitted(snapshot: &tight, limit: base + 40)
        #expect(fitted.history?.withheld == true && fitted.history?.places.isEmpty == true && fitted.pools?.withheld == true)
        let withheld = MonitorContent(.connected(fitted), studio: studio)
        #expect(withheld.history == nil && !ActivityChart.shows(CardContent.viewer(withheld).history, pool: withheld.resources?.headlinePool))
        // A limit the history fits within keeps it whole.
        var roomy = snapshot
        #expect(MonitorPublisher.fitted(snapshot: &roomy, limit: try JSONEncoder().encode(MonitorReply(snapshot)).count - 1).history == sent)

        // No history kept, or no numbered pool: nothing is sent, and the viewer draws no chart and no idle line.
        let none = MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 5, resources: full), studio: studio)
        #expect(none.history == nil && MonitorContent(.connected(none), studio: studio).history == nil)
        #expect(MonitorPublisher.history(history, resources: nil) == nil)
        let card = CardContent.viewer(MonitorContent(.connected(none), studio: studio))
        #expect(card.history == nil && ResourceRows.figures(card.history, pool: card.resources?.headlinePool) == nil)
    }

    @Test func oldAndNewPeersReadEachOthersSnapshotsWithAndWithoutHistory() throws {
        let full = try pools("pools-full.json")
        let pool = try #require(full.pools.first { $0.poolClass == "numbered" }).id
        let history = export(pool, [[("held", -3_600_000, 0)], [("idle", -3_600_000, 0)]])
        let snapshot = MonitorPublisher.snapshot(PublishedReading(generation: UUID(), revision: 6, resources: full, history: history), studio: studio)
        let data = try JSONEncoder().encode(MonitorReply(snapshot))
        // A viewer from before S-129 reads the base fields and ignores the history.
        let old = try #require(try JSONDecoder().decode(BaseReply.self, from: data).snapshot)
        #expect(old.revision == 6 && old.numbered?.slots.map(\.id) == snapshot.numbered?.slots.map(\.id))
        // A viewer from S-128 reads every field it knows and ignores the history.
        #expect(try JSONDecoder().decode(MonitorReply.self, from: data).snapshot?.history == snapshot.history)
        // A new viewer reads a Studio from before S-129: the same board, no history, no chart.
        let older = MonitorContent(MonitorClient.accept(try withoutAdditions(data), studio: studio), studio: studio)
        let newer = MonitorContent(MonitorClient.accept(data, studio: studio), studio: studio)
        #expect(older.connected && older.tiles == newer.tiles && older.history == nil && newer.history != nil)
        #expect(!ActivityChart.shows(older.history, pool: older.resources?.headlinePool))
        #expect(ActivityChart.shows(newer.history, pool: newer.resources?.headlinePool))
        // A history whose numbered pool did not come is not drawn: there is no row for its places.
        var poolless = snapshot
        poolless.numbered = nil
        #expect(MonitorContent(.connected(poolless), studio: studio).history == nil)
    }

    @Test func aReadLeavesTheHistorysRetentionAndEveryCollectorsCountUnchanged() async throws {
        let store = MemoryHoldHistoryStore(), poolReads = CountingPools(try pools("pools-one-slot.json")), studioReads = CountingStudio()
        let held = AsyncStream<Void>.makeStream()
        let host = ControlServiceHost(observer: studioReads, pause: { for await _ in held.stream {} }, resources: poolReads,
                                      monotonic: FixedClock(), history: store)
        let served = MonitorResponder(studio: studio, authorization: MonitorViewerGrant(trust), source: host)
        await host.startObserving()
        let kept = store.data, counts = (studioReads.calls, poolReads.calls)
        let published = await host.publishedReading()
        let before = try #require(published.history)
        #expect(kept != nil && counts.1 == 1)
        var replies: [MonitorHistory?] = []
        for _ in 0..<3 { replies.append(await served.reply(try request()).snapshot?.history) }
        let republished = await host.publishedReading()
        let after = try #require(republished.history)
        // The same day, exported at the same instant; nothing written, read or recorded by the reads.
        #expect(after == before && store.data == kept && studioReads.calls == counts.0 && poolReads.calls == counts.1)
        let expected = MonitorPublisher.history(before, resources: try pools("pools-one-slot.json"))
        #expect(replies.count == 3 && expected != nil && replies.allSatisfy { $0 == expected })
        let clients = await host.snapshotClientCount()
        #expect(clients == 0)
        await host.stopObserving()
        held.continuation.finish()
        // The loopback launcher's service (S-129): a history replay is parsed as an absolute file, and its day and last pools
        // reading are published in place of the service's own, with no queues beside pools they were not read with.
        let base = ["--monitor-serve", "/t.json", "--observe-snapshot", "/s.json", "--pools-snapshot", "/p.json"]
        #expect(try MonitorServe.parse(base + ["--history-replay", "/h.jsonl"])?.historyReplay == URL(fileURLWithPath: "/h.jsonl"))
        #expect(try MonitorServe.parse(base)?.historyReplay == nil)
        #expect(throws: PreviewError.self) { try MonitorServe.parse(base + ["--history-replay", "h.jsonl"]) }
        let full = try pools("pools-full.json"), id = try #require(full.pools.first { $0.poolClass == "numbered" }).id
        let day = export(id, [[("held", -60_000, 0)]])
        var queued = PublishedReading(generation: UUID(), revision: 2, resources: try pools("pools-one-slot.json"))
        queued.queues = .notObserved
        let replayed = await MonitorServe.ReplayedHistory(host: Fixed(queued), history: day, pools: full).publishedReading()
        #expect(replayed.history == day && replayed.resources == full && replayed.queues == nil && replayed.revision == 2)
        let unpooled = await MonitorServe.ReplayedHistory(host: Fixed(queued), history: day, pools: nil).publishedReading()
        #expect(unpooled.history == day && unpooled.resources == queued.resources && unpooled.queues == .notObserved)

        // A service with no pools client keeps no history, and sends none.
        let bare = ControlServiceHost(observer: CountingStudio(), pause: { for await _ in held.stream {} })
        let unkept = await bare.publishedReading()
        #expect(unkept.history == nil)
    }
}
