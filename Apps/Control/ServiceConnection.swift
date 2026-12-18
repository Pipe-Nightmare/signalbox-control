import Combine
import Foundation
import SignalboxCore
// The app's only route to live observations: a client of the per-user service. The window owns
// nothing that matters. The app owns one model and its loop (S-54), which the window and the menu-bar
// meter share; the service keeps its own model, supervisor and work whatever the app does.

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
    private let monotonic: any MonotonicClock
    /// This UI's copy of the service: changes are applied in order, and anything lost is healed by a whole snapshot.
    private var reconciler = SnapshotReconciler()
    init(endpoint: any ServiceEndpoint, registration: (any ServiceRegistration)? = nil, monotonic: any MonotonicClock = SystemMonotonicClock()) {
        self.endpoint = endpoint; self.registration = registration; self.monotonic = monotonic
    }
    private func reconciled<T>(_ body: (inout SnapshotReconciler) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(&reconciler) }
    /// A whole snapshot, taken unless it is older than what this UI already holds: the model never goes backwards.
    private func accept(_ whole: ServiceSnapshot) -> ServiceSnapshot {
        let now = monotonic.nowNanoseconds()
        return reconciled { _ = $0.apply(whole, receivedAt: now); return $0.snapshot ?? whole }
    }
    /// The service as this UI now holds it: only what changed since the last fetch while nothing
    /// was lost, and a whole snapshot when something was, or every 15 seconds.
    private func latest(_ id: UUID) async throws -> ServiceSnapshot {
        let now = monotonic.nowNanoseconds()
        let (due, cursor) = reconciled { ($0.reconcileDue(now: now), $0.cursor) }
        if !due {
            do {
                let changes = try await endpoint.changes(id, after: cursor)
                let held: ServiceSnapshot? = reconciled { model in
                    if case .snapshotRequired = model.apply(changes) { return nil }
                    return model.snapshot
                }
                if let held { return held }
            } catch ServiceError.unknownClient {
                throw ServiceError.unknownClient
            } catch {}
        }
        return accept(try await endpoint.snapshot(id))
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
                do { return .connected(try await latest(id)) }
                catch ServiceError.unknownClient { currentClient = nil }
            }
            let attached = try await endpoint.attach()
            currentClient = attached.client
            return .connected(accept(attached.snapshot))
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
    /// Tells the service this UI is gone and nothing else. Closing the window no longer calls it (S-54): the
    /// menu-bar meter is still a UI of the same session.
    func close() async {
        guard let id = currentClient else { return }
        currentClient = nil
        await endpoint.detach(id)
    }
}

@MainActor final class ServiceModel: ObservableObject {
    @Published private(set) var state = ConnectionState.connecting
    /// The reading before `state`: what the last refresh replaced. Nil until there has been one. With `state`
    /// it is the pair a motion is drawn between (S-29), and it is replaced at every refresh, so the same
    /// reading delivered twice is a pair with no change in it.
    private(set) var before: ConnectionState?
    nonisolated let connection: ServiceConnection
    init(connection: ServiceConnection) { self.connection = connection }
    var content: CardContent { CardContent.service(state) }
    /// What the pools show to have changed between the reading before and this one, each as the window shows it, with
    /// the admissions the waits of both show (S-56), as a capture compares them.
    var changes: PoolMotion.Changes {
        func reading(_ content: CardContent) -> ResourceReading? {
            content.resources.map { ResourceReading(resources: $0, queues: content.queues ?? .notObserved) }
        }
        return PoolMotion.changes(from: before.flatMap { reading(CardContent.service($0)) }, to: reading(content))
    }
    func refresh() async {
        let next = await connection.fetch()
        // The earlier reading is set first: whoever is told of the new state finds the pair whole.
        before = state
        state = next
    }
    func run(every interval: Duration = .seconds(2)) async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: interval)
        }
    }
    /// The app's one refresh loop (S-54). The app starts it, not a window: the window and the menu-bar meter both read
    /// this model, so closing the window must not stop it and opening one must not start a second.
    private var loop: Task<Void, Never>?
    /// How many loops this model has started in its life: one once started, however often it is asked.
    private(set) var loopsStarted = 0
    var isRunning: Bool { loop.map { !$0.isCancelled } ?? false }
    /// Starts the loop unless one is running. Asking again while it runs changes nothing.
    func start(every interval: Duration = .seconds(2)) {
        guard loop == nil else { return }
        loopsStarted += 1
        loop = Task { [weak self] in await self?.run(every: interval) }
    }
    /// Ends the loop. Only a test ends one: the app's runs until the app quits.
    func stop() { loop?.cancel(); loop = nil }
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
        case .connected(let read):
            // Each source is shown as its own age finds it: one gone unread keeps its last values as last known.
            let snapshot = read.presented
            var content = CardContent.live(snapshot.studio.studioState)
            content.freshness = snapshot.freshness
            // The card's own "observed … ago" is the lease's receipt age: the card and the strip say one age.
            if content.ageSeconds != nil, let age = snapshot.freshness?.first(where: { $0.source == SourceAge.studio })?.ageSeconds {
                content.ageSeconds = age
            }
            content.headerKey = "Background service"; content.headerSymbol = "gearshape.2"
            content.accessibilityKey = "Studio service overview"
            content.inspector = snapshot.studio.inspector
            content.serviceNotes = [quit] + (snapshot.admission == .draining ? ["service.draining"] : [])
            content.resources = snapshot.resources?.resources
            content.queues = snapshot.resources?.queues
            content.devices = snapshot.devices
            // The day of holders, beside the pools it is about (S-52). An older service sends none, and draws no strip.
            content.history = snapshot.history
            if let link = snapshot.link {
                // A service that runs the link is this app's own for now (S-18 installs the real one),
                // so quitting ends it: the card says that instead of promising a service that stays.
                content.link = LinkPanelContent(link: link)
                content.serviceNotes = ["link.live.quit.note"] + (snapshot.admission == .draining ? ["service.draining"] : [])
            }
            return content
        }
    }
    /// The Studio card as this process read it once, beside the link as a state file said it was.
    static func linkState(_ panel: LinkPanelContent, studio: ConnectionState) -> CardContent {
        var content = CardContent.service(studio)
        content.headerKey = "link.export.header"; content.headerSymbol = "doc.text"
        content.link = panel
        content.serviceNotes = ["link.live.quit.note"]
        return content
    }
}

/// What the link panel renders and what a state-file capture exports as JSON. Public values only.
struct LinkPanelContent: Codable, Equatable {
    var link: LinkSnapshot
    /// How old the state file was when it was read. Absent in the running app, which reads no file.
    var exportAgeSeconds: Int? = nil
    /// True when the file is too old to have come from a running link: nothing in it is shown as live.
    var stale = false
    func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
}

extension LinkExport {
    /// Control rewrites the file every second while it runs. One this old was left by a link that ended.
    static let staleAfterSeconds = 10
    /// What a reader may show at `now`. A fresh file reads as written, with each open request's
    /// remaining time brought up to date. An old one reads stale: the listener is no longer said to
    /// be listening, no Worker is said to be linked, each card keeps its last state only as last
    /// known, and no request is said to be open.
    func presented(at now: Date) -> LinkPanelContent {
        let age = Int(now.timeIntervalSince(writtenAt).rounded(.down))
        // A file from the future is no fresher than an old one: this clock and the writer's disagree.
        let stale = age >= Self.staleAfterSeconds || age < -2
        let elapsed = max(0, age)
        var link = self.link
        link.pairing.workers = link.pairing.workers.map { row in
            guard let left = row.codeLapsesInSeconds else { return row }
            guard !stale, left > elapsed else {
                return PairingContent.Row(host: row.host, state: row.state == "pending" && left <= elapsed ? "lapsed" : row.state,
                                          hasCredentialReference: row.hasCredentialReference, fingerprint: row.fingerprint)
            }
            var open = row
            open.codeLapsesInSeconds = left - elapsed
            return open
        }
        guard stale else { return LinkPanelContent(link: link, exportAgeSeconds: elapsed, stale: false) }
        link.state = "stale"
        // An old file's assignments are not current work (S-124): no Worker is said to be doing anything.
        link.assignments = nil
        link.workers.workers = link.workers.workers.map { row in
            WorkerCardRow(host: row.host, state: WorkerEligibility.unavailable.rawValue, acceptsNewWork: false, blockers: row.blockers,
                          lease: row.lease, requirementsMismatched: row.requirementsMismatched, lastKnownState: row.lastKnownState ?? row.state,
                          ageSeconds: row.ageSeconds.map { $0 + elapsed }, power: row.power, places: row.places, capabilities: row.capabilities,
                          link: "stale", requirementsSent: row.requirementsSent)
        }
        return LinkPanelContent(link: link, exportAgeSeconds: elapsed, stale: true)
    }
}
