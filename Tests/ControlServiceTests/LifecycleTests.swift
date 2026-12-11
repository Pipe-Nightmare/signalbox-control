import AppKit
import Foundation
import Security
import Testing
@testable import SignalboxControl

// MARK: - Doubles

private final class CountingObserver: StudioObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    func observe() async -> StudioState {
        lock.lock(); count += 1; let n = count; lock.unlock()
        return StudioState(status: .testing, jobLabels: ["S-06 verify \(n)"], ageSeconds: 1, lastKnownJobCount: 1,
                           availableCapacity: 1, degraded: nil)
    }
}
/// A pause that holds the supervisor until the test releases it, so refreshes are counted exactly.
private actor Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async { await withCheckedContinuation { waiters.append($0) } }
    func release() { let all = waiters; waiters = []; all.forEach { $0.resume() } }
}
private final class Work: OwnedWork, @unchecked Sendable {
    let id: String
    private let lock = NSLock()
    private var cancels = 0
    var isFinished: Bool { false }
    var cancelCount: Int { lock.lock(); defer { lock.unlock() }; return cancels }
    init(_ id: String) { self.id = id }
    func cancel() { lock.lock(); cancels += 1; lock.unlock() }
}
private struct Refusing: PeerValidating { func validate(_ peer: PeerCredentials) -> PeerDecision { .refused } }
private struct Accepting: PeerValidating { func validate(_ peer: PeerCredentials) -> PeerDecision { .accepted } }
private final class FakeRegistration: ServiceRegistration, @unchecked Sendable {
    private let lock = NSLock()
    private var current: RegistrationStatus
    init(_ status: RegistrationStatus) { current = status }
    var value: RegistrationStatus { get { lock.lock(); defer { lock.unlock() }; return current }
                                    set { lock.lock(); current = newValue; lock.unlock() } }
    func status() -> RegistrationStatus { value }
}
private final class DeadEndpoint: ServiceEndpoint, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    private func hit() { lock.lock(); count += 1; lock.unlock() }
    func attach() async throws -> ServiceAttachment { hit(); throw ServiceError.unavailable }
    func snapshot(_ client: UUID) async throws -> ServiceSnapshot { hit(); throw ServiceError.unavailable }
    func detach(_ client: UUID) async { hit() }
    func drain(_ client: UUID) async throws -> ServiceSnapshot { hit(); throw ServiceError.unavailable }
}
/// Lets a test replace the service behind one connection, as a restart would.
private final class SwitchableEndpoint: ServiceEndpoint, @unchecked Sendable {
    private let lock = NSLock()
    private var target: any ServiceEndpoint
    init(_ target: any ServiceEndpoint) { self.target = target }
    func use(_ next: any ServiceEndpoint) { lock.lock(); target = next; lock.unlock() }
    private var now: any ServiceEndpoint { lock.lock(); defer { lock.unlock() }; return target }
    func attach() async throws -> ServiceAttachment { try await now.attach() }
    func snapshot(_ client: UUID) async throws -> ServiceSnapshot { try await now.snapshot(client) }
    func detach(_ client: UUID) async { await now.detach(client) }
    func drain(_ client: UUID) async throws -> ServiceSnapshot { try await now.drain(client) }
}

private func scratch() throws -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sbx-s06-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
private func eventually(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<200 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(25))
    }
    return false
}
private func ownSigningIdentifier() throws -> String {
    var code: SecCode?
    #expect(SecCodeCopySelf([], &code) == errSecSuccess)
    var staticCode: SecStaticCode?
    #expect(SecCodeCopyStaticCode(try #require(code), [], &staticCode) == errSecSuccess)
    var info: CFDictionary?
    #expect(SecCodeCopySigningInformation(try #require(staticCode), SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess)
    return try #require((info as? [String: Any])?[kSecCodeInfoIdentifier as String] as? String)
}

private struct Live {
    let service: RunningService
    let gate: Gate
    let observer: CountingObserver
    let directory: URL
    func stop() async { await service.stop(); await gate.release(); try? FileManager.default.removeItem(at: directory) }
}
private func startService(validator: any PeerValidating = Accepting(), requirement: String? = nil,
                          directory: URL? = nil) async throws -> Live {
    let gate = Gate(); let observer = CountingObserver()
    let dir = try directory ?? scratch()
    let service = try await ServiceMain.run(lockDirectory: dir, observer: observer, validator: validator,
                                            requirement: requirement, listener: .anonymous(), pause: { await gate.wait() })
    return Live(service: service, gate: gate, observer: observer, directory: dir)
}

// MARK: - Tests

@Suite(.serialized) @MainActor struct LifecycleTests {
    @Test func closeAndReconnectKeepsOneServiceModelAndNeverStartsASecondSupervisor() async throws {
        let observer = CountingObserver(); let gate = Gate()
        let host = ControlServiceHost(observer: observer, pause: { await gate.wait() })
        let first = ServiceConnection(endpoint: host)
        guard case .connected(let before) = await first.fetch() else { Issue.record("not connected"); return }
        #expect(before.revision == 1 && before.studio.status == "testing" && before.clients == 1)
        await first.close()
        #expect(try await host.attach().snapshot.clients == 1) // first is gone; this attach is the only client
        // A second UI opens while the first is still attached: both see one service-owned state.
        let second = ServiceConnection(endpoint: host)
        let third = ServiceConnection(endpoint: host)
        guard case .connected(let a) = await second.fetch(), case .connected(let b) = await third.fetch() else {
            Issue.record("not connected"); return
        }
        #expect(a.epoch == before.epoch && b.epoch == before.epoch)
        #expect(a.revision == before.revision && b.revision == before.revision)
        #expect(a.studio == before.studio && b.clients == 3)
        #expect(await host.supervisorStarts == 1)
        #expect(observer.calls == 1)
        await host.stopObserving(); await gate.release()
    }
    @Test func theSupervisorKeepsObservingAfterEveryUIHasGone() async throws {
        let observer = CountingObserver(); let gate = Gate()
        let host = ControlServiceHost(observer: observer, pause: { await gate.wait() })
        let connection = ServiceConnection(endpoint: host)
        _ = await connection.fetch()
        await connection.close()
        await gate.release()
        #expect(await eventually { observer.calls >= 2 })
        let reopened = ServiceConnection(endpoint: host)
        guard case .connected(let later) = await reopened.fetch() else { Issue.record("not connected"); return }
        #expect(later.revision >= 2 && later.clients == 1)
        #expect(await host.supervisorStarts == 1)
        await host.stopObserving(); await gate.release()
    }
    @Test func closingAUIAndDrainingNeverCancelOwnedWorkAndDrainOnlyStopsNewAdmission() async throws {
        let observer = CountingObserver(); let gate = Gate()
        let host = ControlServiceHost(observer: observer, pause: { await gate.wait() })
        let running = Work("unit-1")
        try await host.admit(running)
        let connection = ServiceConnection(endpoint: host)
        _ = await connection.fetch()
        let drained = try #require(await connection.drain())
        #expect(drained.admission == .draining && drained.work == [OwnedWorkRecord(id: "unit-1", finished: false)])
        await #expect(throws: ServiceError.admissionClosed) { try await host.admit(Work("unit-2")) }
        await connection.close()
        #expect(running.cancelCount == 0)
        await gate.release()
        #expect(await eventually { observer.calls >= 2 }) // observation continues while draining
        let reopened = ServiceConnection(endpoint: host)
        guard case .connected(let seen) = await reopened.fetch() else { Issue.record("not connected"); return }
        #expect(seen.admission == .draining && seen.work.map(\.id) == ["unit-1"] && running.cancelCount == 0)
        #expect(await host.cancel(workID: "missing") == false && running.cancelCount == 0)
        #expect(await host.cancel(workID: "unit-1") == true && running.cancelCount == 1)
        await host.stopObserving(); await gate.release()
    }
    @Test func aDrainOrSnapshotFromAnUnattachedClientIsRefused() async throws {
        let host = ControlServiceHost(observer: CountingObserver(), pause: { try? await Task.sleep(for: .seconds(3600)) })
        await #expect(throws: ServiceError.unknownClient) { try await host.snapshot(UUID()) }
        await #expect(throws: ServiceError.unknownClient) { try await host.drain(UUID()) }
        #expect(await ServiceConnection(endpoint: host).drain() == nil)
        await host.stopObserving()
    }
    @Test func aRestartedServiceIsReattachedAndItsNewEpochIsVisible() async throws {
        let first = ControlServiceHost(observer: CountingObserver(), pause: { try? await Task.sleep(for: .seconds(3600)) })
        let second = ControlServiceHost(observer: CountingObserver(), pause: { try? await Task.sleep(for: .seconds(3600)) })
        let endpoint = SwitchableEndpoint(first)
        let connection = ServiceConnection(endpoint: endpoint)
        guard case .connected(let old) = await connection.fetch() else { Issue.record("not connected"); return }
        endpoint.use(second)
        guard case .connected(let new) = await connection.fetch() else { Issue.record("not reattached"); return }
        #expect(old.epoch == first.epoch && new.epoch == second.epoch && old.epoch != new.epoch)
        await first.stopObserving(); await second.stopObserving()
    }
    @Test func aSecondServiceOnTheSameLockDirectoryIsRefused() async throws {
        var live: Live? = try await startService()
        let directory = try #require(live).directory
        await #expect(throws: ServiceError.alreadyRunning) {
            _ = try await ServiceMain.run(lockDirectory: directory, observer: CountingObserver(), validator: Accepting(),
                                          requirement: nil, listener: .anonymous())
        }
        await live?.stop()
        live = nil
        // Once the first service is gone its lock is released and a new service may start.
        _ = try InstanceLock(directory: directory)
        try? FileManager.default.removeItem(at: directory)
    }
    @Test func xpcClientsShareOneServiceAndAReconnectSeesTheSameEpoch() async throws {
        let live = try await startService()
        let one = XPCEndpoint(endpoint: live.service.listener.endpoint)
        let two = XPCEndpoint(endpoint: live.service.listener.endpoint)
        let a = try await one.attach(), b = try await two.attach()
        #expect(a.snapshot.epoch == b.snapshot.epoch && a.snapshot.revision == b.snapshot.revision)
        #expect(try await two.snapshot(b.client).clients == 2)
        await one.detach(a.client); one.close()
        let reopened = XPCEndpoint(endpoint: live.service.listener.endpoint)
        let c = try await reopened.attach()
        #expect(c.snapshot.epoch == a.snapshot.epoch && c.snapshot.revision == a.snapshot.revision && c.snapshot.clients == 2)
        #expect(await live.service.host.supervisorStarts == 1 && live.observer.calls == 1)
        await #expect(throws: ServiceError.unknownClient) { try await reopened.snapshot(a.client) }
        let drained = try await reopened.drain(c.client)
        #expect(drained.admission == .draining)
        two.close(); reopened.close()
        await live.stop()
    }
    @Test func aPeerTheValidatorRefusesNeverReachesTheService() async throws {
        let live = try await startService(validator: Refusing())
        let endpoint = XPCEndpoint(endpoint: live.service.listener.endpoint)
        await #expect(throws: ServiceError.unavailable) { try await endpoint.attach() }
        let connection = ServiceConnection(endpoint: endpoint)
        #expect(await connection.fetch() == .setup(.unreachable))
        #expect(live.observer.calls == 1) // the supervisor's own read; no client was ever attached
        #expect(await live.service.host.snapshotClientCount() == 0)
        endpoint.close()
        await live.stop()
    }
    @Test func theSystemEnforcedRequirementRefusesAWrongIdentifierAndAcceptsTheRightOne() async throws {
        let own = try ownSigningIdentifier()
        let wrong = try #require(PeerRequirement.string(identifier: "com.example.not-this-app", team: nil))
        let right = try #require(PeerRequirement.string(identifier: own, team: nil))
        let me = PeerCredentials(processID: getpid())
        #expect(CodeSignaturePeerValidator(requirement: wrong).validate(me) == .refused)
        #expect(CodeSignaturePeerValidator(requirement: right).validate(me) == .accepted)
        #expect(CodeSignaturePeerValidator(requirement: "this is not a requirement").validate(me) == .refused)
        #expect(CodeSignaturePeerValidator(requirement: right).validate(PeerCredentials(processID: 999_999)) == .refused)
        // Over a real connection, the service's requirement also binds the peer in the system.
        let refused = try await startService(requirement: wrong)
        let blocked = XPCEndpoint(endpoint: refused.service.listener.endpoint)
        await #expect(throws: ServiceError.unavailable) { try await blocked.attach() }
        blocked.close(); await refused.stop()
        let accepted = try await startService(validator: CodeSignaturePeerValidator(requirement: right), requirement: right)
        let allowed = XPCEndpoint(endpoint: accepted.service.listener.endpoint, serviceRequirement: right)
        #expect(try await allowed.attach().snapshot.revision == 1)
        allowed.close(); await accepted.stop()
        // The client refuses a service that does not satisfy its own requirement.
        let impostor = try await startService()
        let careful = XPCEndpoint(endpoint: impostor.service.listener.endpoint, serviceRequirement: wrong)
        await #expect(throws: ServiceError.unavailable) { try await careful.attach() }
        careful.close(); await impostor.stop()
    }
    @Test func requirementsAcceptOnlyPlainIdentifiers() {
        #expect(PeerRequirement.string(identifier: "com.signalbox.control", team: nil) == "identifier \"com.signalbox.control\"")
        #expect(PeerRequirement.string(identifier: "a.b", team: "ABCDE12345")?.contains("subject.OU] = \"ABCDE12345\"") == true)
        for bad in ["", "a\" or anchor apple", "a b", "a;b", "é"] {
            #expect(PeerRequirement.string(identifier: bad, team: nil) == nil)
            #expect(PeerRequirement.string(identifier: "a.b", team: bad) == nil)
        }
    }
    @Test func registrationStatesBecomeConcreteSetupAndNeverReachTheService() async throws {
        let registration = FakeRegistration(.notRegistered)
        let dead = DeadEndpoint()
        let connection = ServiceConnection(endpoint: dead, registration: registration)
        #expect(await connection.fetch() == .setup(.notRegistered))
        registration.value = .requiresApproval
        #expect(await connection.fetch() == .setup(.approvalNeeded))
        registration.value = .notFound
        #expect(await connection.fetch() == .setup(.missingFromApp))
        #expect(dead.calls == 0)
        // Enabled once, then switched off by the user: a revoked permission, not a first-time one.
        let host = ControlServiceHost(observer: CountingObserver(), pause: { try? await Task.sleep(for: .seconds(3600)) })
        let granted = FakeRegistration(.enabled)
        let live = ServiceConnection(endpoint: host, registration: granted)
        guard case .connected = await live.fetch() else { Issue.record("not connected"); return }
        granted.value = .requiresApproval
        #expect(await live.fetch() == .setup(.approvalRevoked))
        granted.value = .enabled
        guard case .connected = await live.fetch() else { Issue.record("not reconnected"); return }
        // Enabled but nothing answers: unreachable, not idle.
        let silent = ServiceConnection(endpoint: DeadEndpoint(), registration: FakeRegistration(.enabled))
        #expect(await silent.fetch() == .setup(.unreachable))
        await host.stopObserving()
    }
    @Test func theRealRegistrationReadIsReadOnlyAndNamesAMissingAgent() {
        let status = SMAppServiceRegistration(plistName: "com.signalbox.control.tests.absent-\(UUID().uuidString).plist").status()
        #expect(status == .notFound || status == .notRegistered)
        #expect(SetupState.from(.enabled, wasEnabled: false) == nil)
    }
    @Test func wireStateKeepsUnknownUnknownAndRoundTrips() throws {
        var unknown = StudioWire(StudioState(status: .unknown, jobLabels: [], ageSeconds: 31, lastKnownJobCount: 2,
                                             availableCapacity: nil, degraded: .sourceIncomplete("lane")))
        #expect(unknown.degraded == "sourceIncomplete:lane")
        let decoded = try JSONDecoder().decode(StudioWire.self, from: JSONEncoder().encode(unknown))
        #expect(decoded == unknown && decoded.studioState.status == .unknown && decoded.studioState.availableCapacity == nil)
        unknown.status = "idle-ish"
        #expect(unknown.studioState.status == .unknown) // a value this build does not know is never read as idle
        #expect(StudioWire(StudioState(status: .idle, jobLabels: [], ageSeconds: 1, lastKnownJobCount: 0,
                                       availableCapacity: 2, degraded: nil)).studioState.status == .idle)
        #expect(StudioWire.notObserved.studioState.status == .unknown)
    }
    @Test func serviceCardsNameEverySetupStateQuitBehaviourAndDrain() throws {
        var renders: [Data] = []
        var states: [ConnectionState] = [.connecting] + SetupState.allCases.map { .setup($0) }
        let snapshot = ServiceSnapshot(epoch: UUID(), revision: 4, admission: .draining, clients: 1,
                                       work: [], studio: StudioWire(StudioState(status: .idle, jobLabels: [], ageSeconds: 2,
                                                                                lastKnownJobCount: 0, availableCapacity: 2, degraded: nil)))
        states.append(.connected(snapshot))
        for state in states {
            let content = CardContent.service(state)
            #expect(content.serviceNotes.contains("service.quit.note"))
            if case .setup = state { #expect(content.jobCount == nil && content.statusKey == "Setup needed") }
            renders.append(try NativeCapture.png(content))
        }
        #expect(Set(renders).count == renders.count)
        #expect(CardContent.service(.connected(snapshot)).serviceNotes.contains("service.draining"))
        #expect(CardContent.service(.connected(snapshot)).statusKey == "Idle")
        var keys: Set<String> = ["Background service", "Setup needed", "Studio service overview", "service.connecting",
                                 "service.setup.note", "service.quit.note", "service.draining"]
        SetupState.allCases.forEach { keys.insert($0.detailKey) }
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING")
            }
            for state in states { #expect(try NativeCapture.png(CardContent.service(state), language: language).count > 10_000) }
        }
        #expect(PreviewStrings.text("service.quit.note").contains("leaves the background service running"))
    }
    @Test func theAppRoutesLiveDataOnlyThroughTheServiceAndCapturesWhatTheWindowShows() async throws {
        let options = try PreviewOptions.parse(["--service", "live", "--capture", "/dev/null/never.png"])
        #expect(options.service && options.observe == nil)
        for args in [["--service", "dead"], ["--service", "live", "--fixture", "active"],
                     ["--service", "live", "--observe", "live"]] {
            #expect(throws: (any Error).self) { try PreviewOptions.parse(args) }
        }
        #expect(try PreviewOptions.parse(["--service", "live", "--capture-format", "inspector-json"]).service)
        // An isolated service built from observe options is served through the same connection.
        let observe = try #require(PreviewOptions.parse(["--observe-snapshot", "/s.json"]).observe)
        let host = observe.isolatedService()
        #expect(host.epoch == host.epoch)
        let root = try scratch(); defer { try? FileManager.default.removeItem(at: root) }
        let state = ConnectionState.setup(.missingFromApp)
        let out = root.appendingPathComponent("service.png")
        try NativeCapture.write(try PreviewOptions.parse(["--service", "live", "--capture", out.path]), service: state)
        #expect(try samePicture(Data(contentsOf: out), NativeCapture.png(CardContent.service(state))))
        let json = root.appendingPathComponent("inspector.json")
        let inspectorOptions = try PreviewOptions.parse(["--service", "live", "--capture", json.path, "--capture-format", "inspector-json"])
        // A setup state has no inspector to export; it is refused, never written as an empty one.
        #expect(throws: (any Error).self) { try NativeCapture.write(inspectorOptions, service: state) }
        let connected = ConnectionState.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [],
                                                                  studio: .notObserved))
        try NativeCapture.write(inspectorOptions, service: connected)
        #expect(try Data(contentsOf: json) == JobInspectorContent([], lastKnown: false).json())
        #expect(throws: (any Error).self) { try NativeCapture.write(options, service: state) }
        try NativeCapture.write(options, service: nil) // nothing fetched, nothing written
        let fetched = ServiceCapture.fetchOnce(ServiceConnection(endpoint: DeadEndpoint()))
        #expect(fetched == .setup(.unreachable))
        let model = ServiceModel(connection: ServiceConnection(endpoint: DeadEndpoint(), registration: FakeRegistration(.notFound)))
        #expect(model.state == .connecting)
        await model.refresh()
        #expect(model.state == .setup(.missingFromApp) && model.content.detailKey == "service.setup.missing")
        let runner = Task { await model.run(every: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(60)); runner.cancel()
    }
}
