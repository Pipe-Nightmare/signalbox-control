import Combine
import Foundation
import SignalboxCore

// The iPad (S-131) draws the board from a viewer's reading alone: it compiles the card's content, not the Mac's observation.
#if os(macOS)
/// What the native Studio row shows. `unknown` is never idle and never offers capacity.
struct StudioState: Equatable {
    enum Status: Equatable { case testing, idle, unknown }
    var status: Status
    var jobLabels: [String]
    /// Whole seconds since the last successful read, in the controller's monotonic clock.
    var ageSeconds: Int?
    /// Jobs of the last good read, kept while the current read is unknown.
    var lastKnownJobCount: Int?
    var availableCapacity: Int?
    var degraded: DegradedReason?
    /// Job identities for the inspector (S-03). They never change the status above.
    var identities: [JobIdentity] = []
    var identitiesAreLastKnown = false

    static let notObserved = StudioState(status: .unknown, jobLabels: [], ageSeconds: nil,
                                         lastKnownJobCount: nil, availableCapacity: nil, degraded: nil)

    init(status: Status, jobLabels: [String], ageSeconds: Int?, lastKnownJobCount: Int?,
         availableCapacity: Int?, degraded: DegradedReason?, identities: [JobIdentity] = [],
         identitiesAreLastKnown: Bool = false) {
        self.status = status; self.jobLabels = jobLabels; self.ageSeconds = ageSeconds
        self.lastKnownJobCount = lastKnownJobCount; self.availableCapacity = availableCapacity
        self.degraded = degraded; self.identities = identities
        self.identitiesAreLastKnown = identitiesAreLastKnown
    }

    init(_ result: ObservationResult) {
        degraded = result.degraded
        identities = result.identities; identitiesAreLastKnown = result.identitiesAreLastKnown
        guard let snapshot = result.snapshot else {
            self = StudioState(status: .unknown, jobLabels: [], ageSeconds: nil, lastKnownJobCount: nil,
                               availableCapacity: nil, degraded: result.degraded, identities: result.identities,
                               identitiesAreLastKnown: result.identitiesAreLastKnown)
            return
        }
        ageSeconds = snapshot.ageNanoseconds.map { Int($0 / 1_000_000_000) }
        let labels = snapshot.values.jobs.sorted { $0.key < $1.key }.map { _, link -> String in
            switch link {
            case .unknown(let label): return label
            case .explicit(let run), .inferred(let run): return run.repository.key
            }
        }
        switch snapshot.status {
        case .current:
            status = .testing; jobLabels = labels; lastKnownJobCount = labels.count
            availableCapacity = result.availableCapacity
        case .empty:
            status = .idle; jobLabels = []; lastKnownJobCount = 0
            availableCapacity = result.availableCapacity
        case .partial, .stale, .unavailable, .unknown:
            status = .unknown; jobLabels = []; availableCapacity = nil
            lastKnownJobCount = snapshot.receivedAtNanoseconds == nil ? nil : labels.count
        }
    }
}

#endif

/// Everything the card renders, shared by fixtures and live observation.
struct CardContent: Equatable {
    var headerKey: String
    var headerSymbol: String
    var statusKey: String
    var detailKey: String
    var noteKey: String
    var footerKey: String
    var accessibilityKey: String
    var symbol: String
    var jobCount: Int?
    var jobLabels: [String] = []
    var ageSeconds: Int?
    var inspector: JobInspectorContent? = nil
    /// Copy keys for service facts shown under the overview (quit and drain behaviour).
    var serviceNotes: [String] = []
    #if os(macOS)
    /// Worker pairing state replayed through the controller endpoint (fixture peers only).
    var pairing: PairingContent? = nil
    /// Worker readiness replayed through the pairing endpoint and registry (fixture peers only).
    var workers: WorkerContent? = nil
    /// A product transfer decided by the real sender over a synthetic package (fixture only).
    var transfer: TransferContent? = nil
    /// Unit partition attempts decided by the real dispatcher over a synthetic plan and Worker (fixture only).
    var partition: PartitionContent? = nil
    /// Gate evidence concluded by the real collector over a replayed plan (replay only).
    var gate: GateContent? = nil
    /// The Worker link as the service holds it, or as a state file said it was (S-23).
    var link: LinkPanelContent? = nil
    #endif
    /// This Mac's configured pools and who holds them, when the source observes them (S-04).
    var resources: ResourceRowsContent? = nil
    /// The merge queues and the resource waits, kept apart, when the source observes them (S-04).
    var queues: QueuesContent? = nil
    /// This Mac's physical devices, shown beneath its card in the overview, when the source observes them (S-05).
    var devices: PhysicalDeviceContent? = nil
    /// Each observed source's own state and age, when the service says them (S-15).
    var freshness: [SourceAge]? = nil
    /// Who held each numbered and reserved place over the last day, drawn as a strip under each tile (S-52). Nil where
    /// the source keeps no history: then no strip is drawn.
    var history: HoldHistory.Export? = nil
    /// Which part of the window the card shows. `automatic` is the card as it was before S-04.
    var destination: Destination = .automatic

    #if os(macOS)
    static func live(_ state: StudioState) -> CardContent {
        let status: String, detail: String, symbol: String
        switch state.status {
        case .testing: status = "Testing"; detail = "Verification job in progress"; symbol = "testtube.2"
        case .idle: status = "Idle"; detail = "No jobs held in the observed source"; symbol = "pause.circle"
        case .unknown:
            status = "Unknown"; symbol = "questionmark.circle"
            detail = state.ageSeconds == nil ? "Observation unavailable. Last state is unknown."
                                             : "Source could not be read. Last state is unknown."
        }
        return CardContent(headerKey: "Live observation", headerSymbol: "eye", statusKey: status,
                           detailKey: detail, noteKey: "Read-only observation of the Studio lease source.",
                           footerKey: "Live observation is not gate or landing evidence.",
                           accessibilityKey: "Studio live overview", symbol: symbol,
                           jobCount: state.status == .unknown ? nil : state.jobLabels.count,
                           jobLabels: state.jobLabels, ageSeconds: state.ageSeconds,
                           inspector: JobInspectorContent(state.identities, lastKnown: state.identitiesAreLastKnown))
    }
    #endif
}

#if os(macOS)
@MainActor final class StudioModel: ObservableObject {
    @Published private(set) var state = StudioState.notObserved
    nonisolated private let client: ObservationClient
    init(client: ObservationClient) { self.client = client }

    nonisolated func observeOnceOffMain() async -> StudioState { await StudioState(client.observe()) }

    func refresh() async { state = StudioState(await client.observe()) }

    /// Re-reads every `interval` seconds until the surrounding task is cancelled.
    func run(every interval: Duration = .seconds(5)) async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: interval)
        }
    }
}
#endif
