import Foundation
import SignalboxCore

/// The freshness limits, each as SPEC.md → Freshness states it. Reconciliation applies them; a tile's fade and the hold
/// history read them too, on the Mac and the iPad (S-89), which is why they stand apart from the reconciler. Core's
/// `SourceSnapshotReducer.snapshot` uses the same two age limits by default.
enum FreshnessContract {
    /// "Mark stale after 30 seconds without a successful observation".
    static let staleAfterNanoseconds: UInt64 = 30_000_000_000
    /// "and unavailable after 60, using monotonic receipt age".
    static let unavailableAfterNanoseconds: UInt64 = 60_000_000_000
    /// "reconcile a snapshot every 15 seconds".
    static let reconcileNanoseconds: UInt64 = 15_000_000_000
}

/// The clock every receipt age is counted on: this device's uptime, which no wall-clock change moves. Shared with the
/// iPad's monitor (S-89).
struct SystemMonotonicClock: MonotonicClock {
    func nowNanoseconds() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
}
