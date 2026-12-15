import CryptoKit
import Foundation
import Security
import Testing
@testable import SignalboxControl

// S-84: a Studio owner approves a viewer, the viewer trusts that Studio in setup, and the owner can take the access away.
// One viewer and a separate Worker identity; every seam is injected: the stores, the Keychain and the transport.

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private func pools(_ name: String) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name))),
                        failure: nil, ageSeconds: nil)
}
private func scratch() throws -> URL {
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sbx-s84-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

/// A published reading that counts how often it is read.
private final class Published: MonitorReadingSource, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    let reading: PublishedReading
    init(_ resources: ResourceRowsContent?) { reading = PublishedReading(generation: UUID(), revision: 3, resources: resources) }
    var reads: Int { lock.withLock { count } }
    func publishedReading() async -> PublishedReading { lock.withLock { count += 1 }; return reading }
}
/// Hands each request straight to a responder, as the listener would after framing.
private struct InProcess: MonitorTransport {
    let responder: MonitorResponder
    func exchange(_ request: Data) async throws -> Data { await responder.answer(request) }
}
/// A Keychain in memory, which can be told to refuse every call with a status.
private final class MemoryKeychain: MonitorCredentialKeychain, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UUID: String] = [:]
    private var refusal: Int32?
    func refuse(_ status: Int32?) { lock.withLock { refusal = status } }
    var count: Int { lock.withLock { items.count } }
    private func check() throws { if let refusal = lock.withLock({ refusal }) { throw MonitorKeychainFailure.status(refusal) } }
    func credential(studio: UUID) throws -> String? { try check(); return lock.withLock { items[studio] } }
    func store(_ credential: String, studio: UUID) throws { try check(); lock.withLock { items[studio] = credential } }
    func remove(studio: UUID) throws { try check(); _ = lock.withLock { items.removeValue(forKey: studio) } }
}
/// A configuration store that can neither read nor write.
private struct BrokenConfiguration: MonitorConfigurationStoring {
    struct Broken: Error {}
    func load() throws -> MonitorViewerConfiguration? { throw Broken() }
    func save(_ configuration: MonitorViewerConfiguration) throws { throw Broken() }
}
private func owner(_ root: URL, _ name: String = "studio") -> MonitorViewerOwner {
    MonitorViewerOwner(store: FileMonitorViewerStore(url: root.appendingPathComponent(name).appendingPathComponent("viewers.json")))
}
/// Where an owner's viewer store is on disk.
private func url(_ owner: MonitorViewerOwner) -> URL { (owner.store as! FileMonitorViewerStore).url }
private func responder(_ owner: MonitorViewerOwner, _ studio: MonitorStudio, _ source: any MonitorReadingSource) -> MonitorResponder {
    MonitorResponder(studio: studio, authorization: MonitorViewerAuthority(store: owner.store, studio: studio), source: source)
}
private func request(_ studio: MonitorStudio, viewer: UUID, credential: String) throws -> Data {
    try JSONEncoder().encode(MonitorRequest(version: MonitorWire.version, request: MonitorWire.read, studio: studio.id, viewer: viewer,
                                            credential: credential))
}

@MainActor struct MonitorAuthorizationTests {
    @Test func selectingAConfiguredStudioRestoresItsTrustedIdentityAndKeychainCredentialOnRelaunch() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let studioOwner = owner(root), otherOwner = owner(root, "other")
        let enrollment = try studioOwner.approve(name: "MacBook", studioName: "Test Studio")
        let other = try otherOwner.approve(name: "MacBook", studioName: "Other Studio")
        let studio = enrollment.studio
        let endpoint = try #require(MonitorEndpoint("127.0.0.1:4555"))
        let keychain = MemoryKeychain()
        let configuration = FileMonitorConfigurationStore(url: root.appendingPathComponent("viewer/studios.json"))

        let first = MonitorSetupModel(store: configuration, keychain: keychain)
        first.restore()
        #expect(first.state == .needsStudio && first.trust == nil)
        first.offer(enrollment, endpoint: "127.0.0.1:4555")
        #expect(first.state == .confirm(studio, endpoint) && first.offeredStudio == studio && first.offeredEndpointText == "127.0.0.1:4555")
        // Nothing is kept, and nothing can be read, before the person trusts it.
        #expect(try configuration.load() == nil && keychain.count == 0 && first.trust == nil)
        first.confirm()
        let configured = try #require(first.selected)
        #expect(configured.studio == studio && configured.viewer == enrollment.viewer && configured.endpoint == endpoint)
        #expect(try keychain.credential(studio: studio.id) == enrollment.credential && first.trust == enrollment.trust)
        // A second Studio is set up beside it and becomes the selection; choosing the first again restores it.
        first.offer(other, endpoint: "127.0.0.1:4556")
        first.confirm()
        #expect(first.selected?.studio == other.studio && first.configuration.studios.count == 2)
        first.select(studio.id)
        #expect(first.selected == configured && first.trust == enrollment.trust)
        first.select(UUID()) // not configured: nothing changes
        #expect(first.selected == configured)

        // Relaunch: the selection, the Studio's identity and its Keychain credential come back as they were trusted.
        let relaunched = MonitorSetupModel(store: configuration, keychain: keychain)
        relaunched.restore()
        #expect(relaunched.state == .ready(configured) && relaunched.trust == enrollment.trust)
        #expect(relaunched.configuration.studios.map(\.studio) == [studio, other.studio])
        // The restored trust reads the Studio that approved it.
        let source = Published(try pools("pools-one-slot.json"))
        let session = MonitorViewerSession(setup: relaunched) { _ in InProcess(responder: responder(studioOwner, studio, source)) }
        let client = try #require(session.client)
        guard case .connected(let snapshot) = await client.read() else { Issue.record("no reading"); return }
        #expect(snapshot.studio == studio && snapshot.numbered?.slots.map(\.id) == ["slot-1"])
        session.rebuild()
        #expect(session.model != nil && !session.showingSetup)
        session.model?.stop()

        // The platform Keychain, in a throwaway file: what one launch stores the next reads, and nothing else sees it.
        let folder = root.appendingPathComponent("isolated")
        let file = try #require(MonitorIsolatedKeychain.open(folder: folder))
        defer { MonitorIsolatedKeychain.delete(file) }
        let system = SystemMonitorKeychain(target: file)
        #expect(try system.credential(studio: studio.id) == nil)
        let platform = MonitorSetupModel(store: FileMonitorConfigurationStore(url: folder.appendingPathComponent("studios.json")), keychain: system)
        platform.restore()
        platform.offer(enrollment, endpoint: "127.0.0.1:4555")
        platform.confirm()
        #expect(platform.trust == enrollment.trust)
        try system.store(enrollment.credential, studio: studio.id) // replaced in place, never doubled
        let reopened = try #require(MonitorIsolatedKeychain.open(folder: folder))
        let again = MonitorSetupModel(store: FileMonitorConfigurationStore(url: folder.appendingPathComponent("studios.json")),
                                      keychain: SystemMonitorKeychain(target: reopened))
        again.restore()
        #expect(again.trust == enrollment.trust)
        try system.remove(studio: studio.id)
        try system.remove(studio: studio.id)
        #expect(try system.credential(studio: studio.id) == nil)
    }

    @Test func anUnknownOrWorkerCredentialFailsAndAMissingEndpointStaysInSetup() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let studioOwner = owner(root)
        let enrollment = try studioOwner.approve(name: "MacBook", studioName: "Test Studio")
        let studio = enrollment.studio
        let source = Published(try pools("pools-one-slot.json"))
        let served = responder(studioOwner, studio, source)

        // A Worker's own values: its machine identifier and its pinned public-key fingerprint.
        let workerMachine = UUID()
        let workerKey = P256.Signing.PrivateKey().publicKey.x963Representation
        let workerCredential = try #require(LinkCertificate.fingerprint(publicKey: workerKey)).sha256
        let stranger = try #require(MonitorViewerCredential.mint())
        let refused: [(UUID, String)] = [
            (UUID(), stranger),                                  // a well-formed viewer credential nobody approved
            (enrollment.viewer, stranger),                       // the approved viewer with someone else's credential
            (UUID(), enrollment.credential),                     // the approved credential under another viewer
            (workerMachine, workerCredential),                   // a Worker identity
            (enrollment.viewer, workerCredential),
            (enrollment.viewer, "test-credential-0083-not-a-secret"), // S-83 test trust is not a viewer credential
            (enrollment.viewer, ""),
        ]
        for (viewer, credential) in refused {
            let reply = await served.reply(try request(studio, viewer: viewer, credential: credential))
            #expect(reply.refusal == .unauthorized && reply.snapshot == nil)
        }
        #expect(source.reads == 0)
        let allowed = await served.reply(try request(studio, viewer: enrollment.viewer, credential: enrollment.credential))
        #expect(allowed.snapshot?.studio == studio && source.reads == 1)

        // A Worker credential is refused for its role, even from a store that somehow holds its digest.
        var registry = try #require(try studioOwner.list())
        registry.viewers.append(MonitorViewerGrantRecord(viewer: workerMachine, name: "Worker", digest: MonitorViewerCredential.digest(workerCredential),
                                                         approved: Date()))
        try studioOwner.store.save(registry)
        #expect(!MonitorViewerAuthority(store: studioOwner.store, studio: studio).authorizes(viewer: workerMachine, credential: workerCredential))
        // No store, a damaged store, or a store for another Studio admits nobody; a damaged store is never replaced.
        #expect(!MonitorViewerAuthority(store: owner(root, "none").store, studio: studio).authorizes(viewer: enrollment.viewer, credential: enrollment.credential))
        #expect(!MonitorViewerAuthority(store: studioOwner.store, studio: MonitorStudio(id: UUID(), name: "Test Studio"))
            .authorizes(viewer: enrollment.viewer, credential: enrollment.credential))
        let damaged = owner(root, "damaged")
        try FileManager.default.createDirectory(at: url(damaged).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url(damaged))
        #expect(!MonitorViewerAuthority(store: damaged.store, studio: studio).authorizes(viewer: enrollment.viewer, credential: enrollment.credential))
        #expect(throws: MonitorViewerError.storeUnreadable) { try damaged.approve(name: "MacBook", studioName: "Test Studio") }
        #expect(try Data(contentsOf: url(damaged)) == Data("not json".utf8))
        // The owner's other refusals.
        #expect(throws: MonitorViewerError.studioNotNamed) { try owner(root, "unnamed").approve(name: "MacBook") }
        #expect(throws: MonitorViewerError.invalidName) { try studioOwner.approve(name: "  ") }
        #expect(throws: MonitorViewerError.invalidName) { try studioOwner.approve(name: "a\u{7}b") }
        var dry = studioOwner
        dry.mint = { nil }
        #expect(throws: MonitorViewerError.noRandomness) { try dry.approve(name: "iPad") }
        #expect(throws: MonitorViewerError.unknownViewer) { try owner(root, "none").revoke(enrollment.viewer) }

        // A missing or unusable endpoint keeps the viewer in setup, and confirming there saves nothing.
        let keychain = MemoryKeychain()
        let store = FileMonitorConfigurationStore(url: root.appendingPathComponent("viewer/studios.json"))
        let setup = MonitorSetupModel(store: store, keychain: keychain)
        setup.restore()
        for text in [nil, "", "studio.local", "studio.local:0", "studio.local:70000", "bad host:1", "::1:80", "a/b:1"] as [String?] {
            setup.offer(enrollment, endpoint: text)
            #expect(setup.state == .needsEndpoint(studio), "\(text ?? "nil")")
            setup.confirm()
            #expect(setup.state == .needsEndpoint(studio) && setup.trust == nil)
        }
        #expect(try store.load() == nil && keychain.count == 0)
        setup.choose(endpoint: "[::1]:4555")
        let v6 = try #require(MonitorEndpoint("[::1]:4555"))
        #expect(setup.state == .confirm(studio, v6) && v6.host == "::1" && v6.description == "[::1]:4555")
        // A file that is not an enrollment: S-83's test trust, nonsense, or nothing at all.
        let trustFile = root.appendingPathComponent("trust.json")
        try JSONEncoder().encode(MonitorTestTrust(studio: studio, viewer: enrollment.viewer, credential: "test-credential-0083-not-a-secret"))
            .write(to: trustFile)
        for file in [trustFile, root.appendingPathComponent("absent.json")] {
            setup.offer(file: file, endpoint: "127.0.0.1:4555")
            #expect(setup.state == .enrollmentUnreadable && setup.state.needsAttention)
        }
        setup.choose(endpoint: "127.0.0.1:4555") // nothing offered: nothing happens
        #expect(setup.state == .enrollmentUnreadable)
        // A configuration that selects a Studio it does not hold restores to setup; one that cannot be read says so.
        try store.save(MonitorViewerConfiguration(studios: [], selected: studio.id))
        setup.restore()
        #expect(setup.state == .needsStudio)
        let broken = MonitorSetupModel(store: BrokenConfiguration(), keychain: keychain)
        broken.restore()
        #expect(broken.state == .storeFailed)

        // The owner's launch requests and the viewer's route parse whole, or not at all.
        let approve = ["--monitor-viewers", "/s/viewers.json", "approve", "MacBook", "--enrollment", "/e.json", "--studio-name", "Studio"]
        #expect(try ControlLaunch.parse(approve) == .viewers(.approve(store: URL(fileURLWithPath: "/s/viewers.json"), name: "MacBook",
                                                                       studioName: "Studio", enrollment: URL(fileURLWithPath: "/e.json"))))
        #expect(try ControlLaunch.parse(["--monitor-viewers", "/s.json", "list"]) == .viewers(.list(store: URL(fileURLWithPath: "/s.json"))))
        let id = UUID()
        #expect(try ControlLaunch.parse(["--monitor-viewers", "/s.json", "revoke", id.uuidString]) ==
                .viewers(.revoke(store: URL(fileURLWithPath: "/s.json"), viewer: id)))
        let viewer = try ControlLaunch.parse(["--monitor-viewer", "/v", "--enrollment", "/e.json", "--endpoint", "127.0.0.1:1", "--confirm",
                                              "--capture", "-", "--appearance", "light"])
        #expect(viewer == .viewer(MonitorViewerLaunch(store: URL(fileURLWithPath: "/v"), enrollment: URL(fileURLWithPath: "/e.json"),
                                                      endpoint: "127.0.0.1:1", confirm: true, select: nil,
                                                      capture: URL(fileURLWithPath: "/dev/stdout"), appearance: .light)))
        #expect(try ControlLaunch.parse(["--monitor-viewer", "/v", "--select", id.uuidString]) ==
                .viewer(MonitorViewerLaunch(store: URL(fileURLWithPath: "/v"), enrollment: nil, endpoint: nil, confirm: false, select: id,
                                            capture: nil, appearance: .dark)))
        for args in [["--monitor-viewers", "s.json", "list"], ["--monitor-viewers", "/s.json"], ["--monitor-viewers", "/s.json", "list", "x"],
                     ["--monitor-viewers", "/s.json", "revoke", "nope"], ["--monitor-viewers", "/s.json", "approve", "M"],
                     ["--monitor-viewers", "/s.json", "approve", "M", "--enrollment", "e.json"],
                     ["--monitor-viewers", "/s.json", "approve", "M", "--studio-name", "S", "--studio-name", "S"],
                     ["--monitor-viewers", "/s.json", "drain"],
                     ["--monitor-viewer", "v"], ["--monitor-viewer", "/v", "--confirm"], ["--monitor-viewer", "/v", "--endpoint", "h:1"],
                     ["--monitor-viewer", "/v", "--enrollment", "e.json"], ["--monitor-viewer", "/v", "--select", "nope"],
                     ["--monitor-viewer", "/v", "--enrollment", "/e.json", "--select", id.uuidString],
                     ["--monitor-viewer", "/v", "--enrollment", "/e.json", "--confirm", "--confirm"],
                     ["--monitor-viewer", "/v", "--appearance", "dark"], ["--monitor-viewer", "/v", "--capture", "out.png"],
                     ["--monitor-viewer", "/v", "--service", "live"]] {
            #expect(throws: (any Error).self, "\(args)") { try ControlLaunch.parse(args) }
        }
    }

    @Test func revocationRefusesTheNextReadOnAnOpenSessionAndARotatedStudioNeedsExplicitReTrust() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let studioOwner = owner(root)
        let macBook = try studioOwner.approve(name: "MacBook", studioName: "Test Studio")
        let iPad = try studioOwner.approve(name: "iPad")
        let studio = macBook.studio
        #expect(iPad.studio == studio && iPad.viewer != macBook.viewer && iPad.credential != macBook.credential)
        let listener = MonitorListener(configuration: .init(enabled: true),
                                       responder: responder(studioOwner, studio, Published(try pools("pools-one-slot.json"))))
        let port = try await listener.start()
        defer { listener.stop() }

        // The MacBook trusts the Studio at that port in setup, and its open session reads the slot over the route.
        let setup = MonitorSetupModel(store: FileMonitorConfigurationStore(url: root.appendingPathComponent("macbook/studios.json")),
                                      keychain: MemoryKeychain())
        setup.restore()
        setup.offer(macBook, endpoint: "127.0.0.1:\(port)")
        setup.confirm()
        let model = MonitorModel(client: try #require(MonitorViewerSession(setup: setup).client))
        await model.refresh()
        guard case .connected(let reading) = model.connection else { Issue.record("no reading: \(model.connection)"); return }
        #expect(reading.numbered?.slots.first?.label == "verify-app.sh orchard-ios S-12" && model.content.connected)
        let iPadClient = MonitorClient(trust: iPad.trust, transport: LoopbackMonitorTransport(port: port))
        if case .connected = await iPadClient.read() {} else { Issue.record("the iPad could not read") }

        // The owner revokes the MacBook while its window is open: the next read is refused and nothing of the Studio shows.
        let removed = try studioOwner.revoke(macBook.viewer)
        #expect(removed.viewer == macBook.viewer && removed.name == "MacBook")
        await model.refresh()
        #expect(model.connection == .unavailable(.refused) && model.content.slotsUnknown && !model.content.connected)
        #expect(model.content.stateKey == "monitor.state.refused")
        // Only that viewer: the iPad reads on.
        if case .connected = await iPadClient.read() {} else { Issue.record("revoking the MacBook stopped the iPad") }
        // The grant is gone, not hidden: revoking again is refused, and a new approval is a new viewer the old credential is not.
        #expect(throws: MonitorViewerError.unknownViewer) { try studioOwner.revoke(macBook.viewer) }
        let reapproved = try studioOwner.approve(name: "MacBook")
        #expect(reapproved.viewer != macBook.viewer && reapproved.credential != macBook.credential)
        await model.refresh()
        #expect(model.connection == .unavailable(.refused))

        // The owner replaces the Studio's identity and keeps its viewers. The old identity now admits nobody.
        let kept = try #require(try studioOwner.list())
        let rotated = MonitorStudio(id: UUID(), name: kept.studio.name)
        try studioOwner.store.save(MonitorViewerRegistry(studio: rotated, viewers: kept.viewers))
        #expect(await iPadClient.read() == .unavailable(.refused))
        let rotatedListener = MonitorListener(configuration: .init(enabled: true),
                                              responder: responder(studioOwner, rotated, Published(try pools("pools-one-slot.json"))))
        let rotatedPort = try await rotatedListener.start()
        defer { rotatedListener.stop() }
        let address = "127.0.0.1:\(rotatedPort)"
        let keychain = MemoryKeychain()
        let iPadStore = FileMonitorConfigurationStore(url: root.appendingPathComponent("ipad/studios.json"))
        let iPadSetup = MonitorSetupModel(store: iPadStore, keychain: keychain)
        iPadSetup.restore()
        iPadSetup.offer(iPad, endpoint: address)
        iPadSetup.confirm()
        // Reading the endpoint that now presents another identity is no reading, however often, and never re-trusts it.
        let stale = MonitorModel(client: try #require(MonitorViewerSession(setup: iPadSetup).client))
        for _ in 0..<2 {
            await stale.refresh()
            #expect(stale.connection == .unavailable(.wrongStudio) && stale.content.slotsUnknown)
        }
        #expect(try iPadStore.load()?.studios.map(\.studio) == [studio])
        // The owner's new enrollment names the new identity. At the trusted endpoint it is a changed identity, shown beside
        // the old one, and nothing changes until the person trusts it again.
        let reissued = try studioOwner.approve(name: "iPad again")
        #expect(reissued.studio == rotated)
        let endpoint = try #require(MonitorEndpoint(address))
        iPadSetup.offer(reissued, endpoint: address)
        #expect(iPadSetup.state == .identityChanged(previous: studio, presented: rotated, endpoint: endpoint) && iPadSetup.state.needsAttention)
        #expect(try iPadSetup.trust == nil && iPadStore.load()?.studios.map(\.studio) == [studio])
        let changed = MonitorSetupContent(iPadSetup.state, configuration: iPadSetup.configuration)
        #expect(changed.previous?.id == studio.id && changed.offered?.id == rotated.id && changed.actionKey == "monitor.setup.retrust")
        iPadSetup.confirm()
        #expect(iPadSetup.selected?.studio == rotated && iPadSetup.configuration.studios.count == 1)
        // The replaced identity's credential left the Keychain with it.
        #expect(try keychain.credential(studio: studio.id) == nil && (try keychain.credential(studio: rotated.id)) == reissued.credential)
        let retrusted = MonitorModel(client: try #require(MonitorViewerSession(setup: iPadSetup).client))
        await retrusted.refresh()
        guard case .connected(let fresh) = retrusted.connection else { Issue.record("no reading after re-trust"); return }
        #expect(fresh.studio == rotated)
        // The same identity offered again at the same endpoint is an ordinary confirmation.
        iPadSetup.offer(reissued, endpoint: address)
        #expect(iPadSetup.state == .confirm(rotated, endpoint))
        // A session whose setup is not ready reads nothing and opens setup.
        let waiting = MonitorViewerSession(setup: iPadSetup)
        waiting.rebuild()
        #expect(waiting.model == nil && waiting.showingSetup && waiting.client == nil)
    }

    @Test func aDeniedKeychainGivesAnActionableStateAndNoDiagnosticCarriesACredential() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let studioOwner = owner(root)
        let enrollment = try studioOwner.approve(name: "MacBook", studioName: "Test Studio")
        let studio = enrollment.studio
        let keychain = MemoryKeychain()
        let store = FileMonitorConfigurationStore(url: root.appendingPathComponent("viewer/studios.json"))
        let setup = MonitorSetupModel(store: store, keychain: keychain)
        var said: [String] = []
        func note(_ model: MonitorSetupModel) {
            said += [model.diagnostics, String(describing: model.state), String(reflecting: model.state)]
            if let trust = model.trust { said += [String(describing: trust), String(reflecting: trust), "\(trust)"] }
        }
        setup.restore()
        note(setup)

        // Denied while trusting: an actionable state, nothing configured, nothing to read.
        keychain.refuse(errSecInteractionNotAllowed)
        setup.offer(enrollment, endpoint: "127.0.0.1:4555")
        note(setup)
        setup.confirm()
        note(setup)
        #expect(try setup.state == .keychainDenied && setup.state.needsAttention && setup.trust == nil && store.load() == nil)
        let denied = MonitorSetupContent(setup.state, configuration: setup.configuration)
        #expect(denied.actionKey == "monitor.setup.retry" && denied.attention)
        // Allowed, the same offer goes through on retry.
        keychain.refuse(nil)
        setup.retry()
        note(setup)
        #expect(setup.trust == enrollment.trust)
        // Denied on relaunch: the same actionable state, and trying again while still denied changes nothing.
        keychain.refuse(errSecAuthFailed)
        let relaunched = MonitorSetupModel(store: store, keychain: keychain)
        relaunched.restore()
        note(relaunched)
        #expect(relaunched.state == .keychainDenied && relaunched.trust == nil)
        relaunched.retry()
        #expect(relaunched.state == .keychainDenied)
        keychain.refuse(nil)
        relaunched.retry()
        #expect(relaunched.trust == enrollment.trust)
        // A configured Studio whose credential is gone from the Keychain asks for a new enrollment.
        try keychain.remove(studio: studio.id)
        relaunched.restore()
        note(relaunched)
        #expect(relaunched.state == .credentialMissing(studio) && relaunched.state.needsAttention && relaunched.trust == nil)
        // A store that cannot save leaves the trust unmade and says so.
        let unsaved = MonitorSetupModel(store: BrokenConfiguration(), keychain: MemoryKeychain())
        unsaved.offer(enrollment, endpoint: "127.0.0.1:4555")
        unsaved.confirm()
        note(unsaved)
        #expect(unsaved.state == .storeFailed && unsaved.trust == nil)
        #expect(MonitorSetupContent(unsaved.state, configuration: unsaved.configuration).actionKey == "monitor.setup.retry")

        // The enrollment is written for its owner alone and read back whole; the Studio keeps only a digest.
        let file = root.appendingPathComponent("enrollment.json")
        let (summary, approved) = MonitorViewersCommand.run(.approve(store: url(studioOwner), name: "iPad", studioName: nil, enrollment: file),
                                                            owner: studioOwner)
        #expect(approved && summary.action == "approve" && summary.viewers.count == 2 && summary.studio == studio)
        let handed = try MonitorEnrollment.read(file)
        #expect(handed.studio == studio && summary.viewer == handed.viewer.uuidString.lowercased())
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try FileManager.default.attributesOfItem(atPath: url(studioOwner).path)[.posixPermissions] as? Int == 0o600)
        let registryText = try String(contentsOf: url(studioOwner), encoding: .utf8)
        #expect(registryText.contains(MonitorViewerCredential.digest(handed.credential)))
        // An enrollment that cannot be written takes its grant back, so no grant is left that nobody holds.
        let (failedSummary, written) = MonitorViewersCommand.run(.approve(store: url(studioOwner), name: "Lost", studioName: nil,
                                                                          enrollment: root.appendingPathComponent("absent/enrollment.json")),
                                                                 owner: studioOwner)
        #expect(!written && failedSummary.error == "enrollmentNotWritten" && failedSummary.viewers.count == 2)
        let (listed, _) = MonitorViewersCommand.run(.list(store: url(studioOwner)), owner: studioOwner)
        let (revoked, revokedOK) = MonitorViewersCommand.run(.revoke(store: url(studioOwner), viewer: handed.viewer), owner: studioOwner)
        #expect(revokedOK && revoked.viewers.count == 1 && listed.viewers.count == 2)
        let (missing, missingOK) = MonitorViewersCommand.run(.revoke(store: url(studioOwner), viewer: handed.viewer), owner: studioOwner)
        #expect(!missingOK && missing.error == "unknownViewer")

        // No stored or logged diagnostic carries credential material.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        said += [String(describing: enrollment), String(reflecting: enrollment), String(describing: handed), String(describing: enrollment.trust)]
        said += [try String(contentsOf: store.url, encoding: .utf8), registryText]
        for summary in [summary, failedSummary, listed, revoked, missing] { said.append(String(decoding: try encoder.encode(summary), as: UTF8.self)) }
        said.append(String(decoding: try MonitorSetupCapture.summary(denied), as: UTF8.self))
        said.append(String(decoding: try MonitorSetupCapture.summary(MonitorSetupContent(setup.state, configuration: setup.configuration)), as: UTF8.self))
        said.append(String(decoding: try MonitorCapture.summary(MonitorContent(.unavailable(.refused), studio: studio)), as: UTF8.self))
        for credential in [enrollment.credential, handed.credential] {
            let body = String(credential.dropFirst(MonitorViewerCredential.prefix.count))
            for text in said {
                #expect(!text.contains(body), "credential material in: \(text.prefix(80))")
            }
        }
        #expect(said.contains { $0.contains(studio.id.uuidString.lowercased()) }) // the diagnostics do name the Studio
    }

    @Test func setupAndRefusalTextIsInEveryLanguageWithSpokenLabels() async throws {
        let studio = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0084-4000-8000-000000000001")!, name: "Test Studio")
        let rotated = MonitorStudio(id: UUID(uuidString: "5A1D0C0E-0084-4000-8000-000000000002")!, name: "Test Studio")
        let endpoint = try #require(MonitorEndpoint("127.0.0.1:4555"))
        let configured = MonitorConfiguredStudio(studio: studio, endpoint: endpoint, viewer: UUID(), trusted: Date(timeIntervalSince1970: 0))
        let configuration = MonitorViewerConfiguration(studios: [configured], selected: studio.id)
        let states: [MonitorSetupState] = [.needsStudio, .enrollmentUnreadable, .needsEndpoint(studio), .confirm(studio, endpoint),
                                           .identityChanged(previous: studio, presented: rotated, endpoint: endpoint), .keychainDenied,
                                           .credentialMissing(studio), .storeFailed, .ready(configured)]
        #expect(Set(states.map(\.name)) == Set(MonitorSetupState.names))
        var keys: Set<String> = ["monitor.refused.detail", "monitor.state.refused", "monitor.setup.open", "monitor.setup.title",
                                 "monitor.setup.accessibility", "monitor.setup.done", "monitor.setup.footer", "monitor.setup.studio.spoken",
                                 "monitor.setup.selected", "monitor.setup.endpoint", "monitor.setup.endpoint.prompt",
                                 "monitor.setup.endpoint.missing", "monitor.setup.offered", "monitor.setup.previous", "monitor.setup.presented",
                                 "monitor.setup.confirm", "monitor.setup.retrust", "monitor.setup.retry", "monitor.setup.enrollment.choose",
                                 "monitor.setup.studios", "monitor.setup.studios.none"]
        states.forEach { keys.insert($0.key) }
        var english: [String: String] = [:]
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", "\(language) \(key)")
            }
            // Each configured Studio is spoken by name, the start of its identifier, where it is, and whether it is selected.
            let ready = MonitorSetupContent(.ready(configured), configuration: configuration, language: language)
            let row = try #require(ready.studios.first)
            #expect(row.spoken.contains("Test Studio") && row.spoken.contains("5a1d0c0e") && row.spoken.contains("127.0.0.1:4555"))
            #expect(row.spoken.hasSuffix(PreviewStrings.text("monitor.setup.selected", language: language)) && row.selected)
            let waiting = MonitorSetupContent(.needsEndpoint(studio), configuration: MonitorViewerConfiguration(), language: language)
            #expect(waiting.offered?.endpoint == nil && waiting.offered?.spoken.contains(PreviewStrings.text("monitor.setup.endpoint.missing",
                                                                                                             language: language)) == true)
            if language == "en" { english["spoken"] = row.spoken } else { #expect(row.spoken != english["spoken"]) }
            // Every setup state draws, and differs from the others; a refusal draws with its explanation and the setup control.
            var drawn: Set<Data> = []
            for state in states {
                let picture = try MonitorSetupCapture.png(MonitorSetupContent(state, configuration: configuration, language: language), language: language)
                #expect(picture.count > 10_000)
                drawn.insert(picture)
            }
            #expect(drawn.count == states.count)
            let refused = MonitorContent(.unavailable(.refused), studio: studio, language: language)
            let withSetup = try MonitorCapture.png(refused, language: language, offersSetup: true)
            let plain = try MonitorCapture.png(refused, language: language)
            #expect(withSetup.count > 10_000 && withSetup != plain)
        }
        let summary = try #require(JSONSerialization.jsonObject(with: MonitorSetupCapture.summary(
            MonitorSetupContent(.identityChanged(previous: studio, presented: rotated, endpoint: endpoint), configuration: configuration))) as? [String: Any])
        #expect(summary["setup"] as? String == "identityChanged" && summary["action"] as? String == "Trust the New Identity")
        #expect((summary["previous"] as? [String: Any])?["id"] as? String == "5a1d0c0e")
    }
}
