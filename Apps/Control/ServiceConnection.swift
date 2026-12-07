import Combine
import Foundation
// The app's only route to live observations: a client of the per-user service. The window owns
// nothing that matters. Closing it detaches; the service keeps its model, supervisor and work.

enum ConnectionState: Equatable {
    case connecting
    case connected(ServiceSnapshot)
    case setup(SetupState)
}

/// One UI's session with the service. `fetch` attaches on first use and reattaches after a loss.
final class ServiceConnection: @unchecked Sendable {
    private let endpoint: any ServiceEndpoint
    private let registration: (any ServiceRegistration)?
    private let lock = NSLock()
    private var client: UUID?
    private var wasEnabled = false
    init(endpoint: any ServiceEndpoint, registration: (any ServiceRegistration)? = nil) {
        self.endpoint = endpoint; self.registration = registration
    }
    private var currentClient: UUID? {
        get { lock.lock(); defer { lock.unlock() }; return client }
        set { lock.lock(); client = newValue; lock.unlock() }
    }
    func fetch() async -> ConnectionState {
        if let registration {
            let status = registration.status()
            lock.lock(); if status == .enabled { wasEnabled = true }; let was = wasEnabled; lock.unlock()
            if let setup = SetupState.from(status, wasEnabled: was) { currentClient = nil; return .setup(setup) }
        }
        do {
            if let id = currentClient {
                do { return .connected(try await endpoint.snapshot(id)) }
                catch ServiceError.unknownClient { currentClient = nil }
            }
            let attached = try await endpoint.attach()
            currentClient = attached.client
            return .connected(attached.snapshot)
        } catch {
            currentClient = nil
            return .setup(.unreachable)
        }
    }
    /// Stops new admissions on the service. Nothing already admitted is touched.
    func drain() async -> ServiceSnapshot? {
        guard let id = currentClient else { return nil }
        return try? await endpoint.drain(id)
    }
    /// What closing the window does: tell the service this UI is gone and nothing else.
    func close() async {
        guard let id = currentClient else { return }
        currentClient = nil
        await endpoint.detach(id)
    }
}

@MainActor final class ServiceModel: ObservableObject {
    @Published private(set) var state = ConnectionState.connecting
    nonisolated let connection: ServiceConnection
    init(connection: ServiceConnection) { self.connection = connection }
    var content: CardContent { CardContent.service(state) }
    func refresh() async { state = await connection.fetch() }
    func run(every interval: Duration = .seconds(2)) async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: interval)
        }
    }
}

enum ServiceCapture {
    /// Blocks the launching thread for one fetch, like `LiveCapture`; the fetch runs off the main actor.
    static func fetchOnce(_ connection: ServiceConnection) -> ConnectionState {
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached { box.state = await connection.fetch(); done.signal() }
        done.wait()
        return box.state
    }
    private final class Box: @unchecked Sendable { var state = ConnectionState.connecting }
}

extension CardContent {
    static func service(_ state: ConnectionState) -> CardContent {
        let quit = "service.quit.note"
        switch state {
        case .connecting:
            return CardContent(headerKey: "Background service", headerSymbol: "gearshape.2", statusKey: "Unknown",
                               detailKey: "service.connecting", noteKey: "service.setup.note",
                               footerKey: "Live observation is not gate or landing evidence.",
                               accessibilityKey: "Studio service overview", symbol: "questionmark.circle",
                               jobCount: nil, serviceNotes: [quit])
        case .setup(let setup):
            return CardContent(headerKey: "Background service", headerSymbol: "gearshape.2", statusKey: "Setup needed",
                               detailKey: setup.detailKey, noteKey: "service.setup.note",
                               footerKey: "Live observation is not gate or landing evidence.",
                               accessibilityKey: "Studio service overview", symbol: "exclamationmark.triangle",
                               jobCount: nil, serviceNotes: [quit])
        case .connected(let snapshot):
            var content = CardContent.live(snapshot.studio.studioState)
            content.headerKey = "Background service"; content.headerSymbol = "gearshape.2"
            content.accessibilityKey = "Studio service overview"
            content.inspector = snapshot.studio.inspector
            content.serviceNotes = [quit] + (snapshot.admission == .draining ? ["service.draining"] : [])
            return content
        }
    }
}
