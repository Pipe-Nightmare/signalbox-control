import Foundation
import Darwin
// The persistent service: it owns the observation supervisor and any admitted work, and it
// outlives every UI client. Closing or quitting the app is a `detach`, never a cancel.
// Everything effectful (observer, pause, lock directory, listener) is injected, so lifecycle
// logic is testable without a system permission. Actual SMAppService registration is S-18.

enum AdmissionState: String, Codable, Equatable { case open, draining }

enum ServiceError: Error, Equatable {
    case unknownClient, admissionClosed, unavailable, badReply, alreadyRunning
}

/// What the service tells a client about one observed Studio source. Codable for the XPC wire.
struct StudioWire: Codable, Equatable {
    var status: String
    var jobLabels: [String]
    var ageSeconds: Int?
    var lastKnownJobCount: Int?
    var availableCapacity: Int?
    var degraded: String?
    var inspector: JobInspectorContent
    static let notObserved = StudioWire(StudioState.notObserved)
    init(_ state: StudioState) {
        switch state.status { case .testing: status = "testing"; case .idle: status = "idle"; case .unknown: status = "unknown" }
        jobLabels = state.jobLabels; ageSeconds = state.ageSeconds; lastKnownJobCount = state.lastKnownJobCount
        availableCapacity = state.availableCapacity
        switch state.degraded {
        case nil: degraded = nil
        case .adapterFailed?: degraded = "adapterFailed"
        case .schemaUnsupported?: degraded = "schemaUnsupported"
        case .identityNotSupplied?: degraded = "identityNotSupplied"
        case .sourceIncomplete(let text)?: degraded = "sourceIncomplete:" + text
        }
        inspector = JobInspectorContent(state.identities, lastKnown: state.identitiesAreLastKnown)
    }
    /// The status an unrecognised wire value maps to is Unknown, never Idle.
    var studioState: StudioState {
        let mapped: StudioState.Status = status == "testing" ? .testing : status == "idle" ? .idle : .unknown
        return StudioState(status: mapped, jobLabels: jobLabels, ageSeconds: ageSeconds,
                           lastKnownJobCount: lastKnownJobCount, availableCapacity: availableCapacity, degraded: nil)
    }
}

struct OwnedWorkRecord: Codable, Equatable { let id: String; let finished: Bool }

/// One consistent view of the service. `epoch` names one service life; `revision` counts published
/// observations, so two clients reading the same pair are looking at the same service-owned state.
struct ServiceSnapshot: Codable, Equatable {
    var epoch: UUID
    var revision: UInt64
    var admission: AdmissionState
    var clients: Int
    var work: [OwnedWorkRecord]
    var studio: StudioWire
}

struct ServiceAttachment: Codable, Equatable { let client: UUID; let snapshot: ServiceSnapshot }

/// The five operations a UI client has. No operation here can run a command or take a lease.
protocol ServiceEndpoint: Sendable {
    func attach() async throws -> ServiceAttachment
    func snapshot(_ client: UUID) async throws -> ServiceSnapshot
    func detach(_ client: UUID) async
    func drain(_ client: UUID) async throws -> ServiceSnapshot
}

protocol StudioObserving: Sendable { func observe() async -> StudioState }

/// Wraps the S-02 pure adapter client. The host calls it from one supervisor task, so it is
/// never entered concurrently.
final class ObservationClientObserver: StudioObserving, @unchecked Sendable {
    private let client: ObservationClient
    init(_ client: ObservationClient) { self.client = client }
    func observe() async -> StudioState { await StudioState(client.observe()) }
}

/// Work the service owns. Only an explicit `cancel(workID:)` ever reaches `cancel()`.
protocol OwnedWork: Sendable {
    var id: String { get }
    var isFinished: Bool { get }
    func cancel()
}

actor ControlServiceHost: ServiceEndpoint {
    nonisolated let epoch = UUID()
    private let observer: any StudioObserving
    private let pause: @Sendable () async -> Void
    private var studio = StudioWire.notObserved
    private var revision: UInt64 = 0
    private var admission = AdmissionState.open
    private var clients = Set<UUID>()
    private var work: [String: any OwnedWork] = [:]
    private var order: [String] = []
    private var supervisor: Task<Void, Never>?
    private var firstRead: Task<Void, Never>?
    private(set) var supervisorStarts = 0

    init(observer: any StudioObserving,
         pause: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(5)) }) {
        self.observer = observer; self.pause = pause
    }

    /// Idempotent: a second client, or a reconnect, never starts a second supervisor.
    func start() {
        guard supervisor == nil else { return }
        supervisorStarts += 1
        let first = Task { await self.refresh() }
        firstRead = first
        supervisor = Task {
            await first.value
            while !Task.isCancelled {
                await self.pause()
                if Task.isCancelled { break }
                await self.refresh()
            }
        }
    }
    /// Ends observation only. Admitted work is untouched; this exists for service teardown and tests.
    func stopObserving() { supervisor?.cancel(); supervisor = nil }
    private func refresh() async {
        let state = await observer.observe()
        studio = StudioWire(state); revision += 1
    }
    private func current() -> ServiceSnapshot {
        ServiceSnapshot(epoch: epoch, revision: revision, admission: admission, clients: clients.count,
                        work: order.compactMap { id in work[id].map { OwnedWorkRecord(id: id, finished: $0.isFinished) } },
                        studio: studio)
    }
    /// Attached UI count; a refused peer never adds to it.
    func snapshotClientCount() -> Int { clients.count }
    func attach() async throws -> ServiceAttachment {
        start()
        await firstRead?.value
        let id = UUID()
        clients.insert(id)
        return ServiceAttachment(client: id, snapshot: current())
    }
    func snapshot(_ client: UUID) async throws -> ServiceSnapshot {
        guard clients.contains(client) else { throw ServiceError.unknownClient }
        return current()
    }
    /// A UI going away. Observation and owned work carry on.
    func detach(_ client: UUID) async { clients.remove(client) }
    /// Stops new admissions only. Work already admitted and observation continue.
    func drain(_ client: UUID) async throws -> ServiceSnapshot {
        guard clients.contains(client) else { throw ServiceError.unknownClient }
        admission = .draining
        return current()
    }
    func admit(_ item: any OwnedWork) throws {
        guard admission == .open else { throw ServiceError.admissionClosed }
        if work[item.id] == nil { order.append(item.id) }
        work[item.id] = item
    }
    /// The only path that cancels admitted work: an explicit, named request.
    func cancel(workID: String) -> Bool {
        guard let item = work[workID] else { return false }
        item.cancel(); return true
    }
}

/// One service per lock directory. A second process on the same directory is refused, which is
/// what stops two service supervisors from observing and dispatching side by side.
final class InstanceLock {
    private let descriptor: Int32
    init(directory: URL, name: String = "control-service.lock") throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(directory.appendingPathComponent(name).path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw ServiceError.unavailable }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw ServiceError.alreadyRunning }
        descriptor = fd
    }
    deinit { flock(descriptor, LOCK_UN); close(descriptor) }
}

/// A service life: the lock, the host and the listener that serves it.
final class RunningService {
    let host: ControlServiceHost
    let listener: NSXPCListener
    private let delegate: ServiceListenerDelegate
    private let lock: InstanceLock
    fileprivate init(host: ControlServiceHost, listener: NSXPCListener, delegate: ServiceListenerDelegate, lock: InstanceLock) {
        self.host = host; self.listener = listener; self.delegate = delegate; self.lock = lock
    }
    func stop() async { listener.invalidate(); await host.stopObserving() }
}

enum ServiceMain {
    static let machServiceName = "com.signalbox.control.service"
    static let launchAgentPlist = "com.signalbox.control.service.plist"
    /// Composition for the service process (and for isolated fixtures): lock, host, listener.
    /// `listener` is a mach-service listener in production and an anonymous one in tests.
    static func run(lockDirectory: URL, observer: any StudioObserving, validator: any PeerValidating,
                    requirement: String?, listener: NSXPCListener,
                    pause: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(5)) }) async throws -> RunningService {
        let lock = try InstanceLock(directory: lockDirectory)
        let host = ControlServiceHost(observer: observer, pause: pause)
        await host.start()
        let delegate = ServiceListenerDelegate(host: host, validator: validator, requirement: requirement)
        listener.delegate = delegate
        listener.resume()
        return RunningService(host: host, listener: listener, delegate: delegate, lock: lock)
    }
}

extension ObserveOptions {
    /// An isolated in-process service over the configured source, for fixtures and captures.
    /// It is the same host the service process runs; it is not the production route.
    func isolatedService() -> ControlServiceHost {
        ControlServiceHost(observer: ObservationClientObserver(ObservationClient(config: configuration(), executor: executor())))
    }
}
