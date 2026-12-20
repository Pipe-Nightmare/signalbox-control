import Foundation
import SignalboxCore

// Read-only observation of this Mac's physical devices (S-05), through claude-config's pure report
// `verification-fleet.py --mode devices` (schema 1, kind `physical_device_observation`, api
// `physical-device-snapshot-v1`). The report takes no lock, calls no lease status, prune, acquire or
// release, and never boots, unlocks, wakes, installs on or launches anything on a device. This file
// runs nothing else.
//
// The device list is the expensive part, so it follows its owner's declared schedule: it is asked
// for (`--device-probe`, this Mac's own device registry, nothing sent to a device) no more often
// than every 15 seconds, and the cheaper refreshes between pass the saved answer back
// (`--device-inventory`) so the claims stay current while the list keeps its own age. The lock
// probe, which does message the device, is never asked for: lock state then reads as not asked.

// MARK: - Device report (decoded subset; unknown keys are ignored)

struct DeviceReport: Decodable, Equatable {
    static let kind = "physical_device_observation"
    static let api = "physical-device-snapshot-v1"
    struct Source: Decodable, Equatable { let status: String; let reason: String? }
    struct Machine: Decodable, Equatable { let installationId: String? }
    struct Capabilities: Decodable, Equatable { let inventory: Bool?; let lockState: Bool? }
    /// What the report may be used for. Every flag is false today, and this client reads no other kind.
    struct Authority: Decodable, Equatable {
        let admission: Bool?
        let ready: Bool?
        let simulatorCapacity: Bool?
        let automaticDestination: Bool?
        var grantsNothing: Bool { admission == false && ready == false && simulatorCapacity == false && automaticDestination == false }
    }
    struct Described: Decodable, Equatable {
        let name: String?
        let model: String?
        let osVersion: String?
        let connectionState: String?
        let transport: String?
        let pairingState: String?
        let developerMode: String?
        let lockState: String?
    }
    struct LastKnown: Decodable, Equatable { let state: String; let device: Described?; let ageSeconds: Double? }
    struct OwnerIdentity: Decodable, Equatable { let pid: Int32? }
    /// A holder, or a waiting ticket. The lease token is never in the report and never here.
    struct Owner: Decodable, Equatable {
        let state: String
        let liveness: String?
        let label: String?
        let ageSeconds: Double?
        let identity: OwnerIdentity?
        let order: Int?
        let position: Int?
    }
    struct Claim: Decodable, Equatable { let state: String; let holder: Owner? }
    struct Identity: Decodable, Equatable { let pool: String? }
    struct Device: Decodable, Equatable {
        let udid: String
        let aliases: [String]
        let configured: Bool?
        let identity: Identity?
        let state: String
        let device: Described?
        let lastKnown: LastKnown?
        let claim: Claim
        let waitingState: String
        let waiting: [Owner]
    }
    struct Claims: Decodable, Equatable { let source: Source; let state: String }
    struct Inventory: Decodable, Equatable { let source: Source; let ageSeconds: Double?; let freshness: String? }
    let schemaVersion: Int
    let kind: String
    let api: String
    let machine: Machine
    let capabilities: Capabilities
    let authority: Authority
    let claims: Claims
    let inventory: Inventory
    let devices: [Device]

    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: data)
    }
    /// A report that says a device is a simulator place, a destination to pick, ready or admitted
    /// is not the read-only kind this client shows, whatever its version says.
    var isSupported: Bool { schemaVersion == 1 && kind == Self.kind && api == Self.api && authority.grantsNothing }
}

// MARK: - Configuration and command vectors

struct DeviceObservationConfig: Equatable {
    /// How the device list reaches one report: not at all, asked for now, or the saved answer.
    enum Inventory: Equatable { case none, probe, cached(URL) }
    var adapter: URL
    /// Nil leaves the report on the lease owner's own default location.
    var deviceRoot: URL? = nil
    var config: URL? = nil
    var machine: UUID? = nil
    var boot: UUID? = nil

    /// The fixed, read-only argument vector. Values are paths and numbers; the one flag without a
    /// value is the registry list, and the lock probe is never among them.
    func arguments(now: Date, inventory: Inventory) -> [String] {
        var args = ["-B", adapter.path, "--mode", "devices", "--now", String(format: "%.3f", now.timeIntervalSince1970)]
        if let deviceRoot { args += ["--device-root", deviceRoot.path] }
        if let config { args += ["--config", config.path] }
        if case .cached(let file) = inventory { args += ["--device-inventory", file.path] }
        if let machine { args += ["--machine-id", machine.uuidString.lowercased()] }
        if let boot { args += ["--boot-id", boot.uuidString.lowercased()] }
        if inventory == .probe { args.append("--device-probe") }
        return args
    }
}

/// Where the last device list is kept between probes: one file of this app's own. It is never
/// under the device lease, the configuration or the adapter, so saving it changes no claim.
struct DeviceInventoryCache: Equatable {
    let file: URL
    var durable: DurableFile = .system
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.file == rhs.file }
    static var standard: Self {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return Self(file: caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.signalbox.control")
            .appendingPathComponent("physical-device-inventory.json"))
    }
    /// Replaces the file whole, readable by this user only. False when it could not be written.
    func save(_ data: Data) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try durable.replace(file, with: data)
            return true
        } catch { return false }
    }
}

protocol DeviceObserving: Sendable { func observe() async -> PhysicalDeviceContent }

/// Owns the schedule, the saved device list and the last good report. A failed read keeps that
/// report and says how old it is; it is then last known, never current. The host calls this from
/// one supervisor task, so it is never entered concurrently.
final class DeviceObservationClient: DeviceObserving, @unchecked Sendable {
    /// The owner's declared limit for the device list: no more often than every 15 seconds.
    static let probeIntervalSeconds: UInt64 = 15
    private let config: DeviceObservationConfig
    private let executor: any PresentationExecutor
    private let probes: Bool
    private let cache: DeviceInventoryCache?
    private let clock: any PresentationClock
    private let monotonic: any MonotonicClock
    private var lastAttempt: UInt64?
    /// The output of the last probe that carried a device list, and whether the cache file holds it.
    private var listed: Data?
    private var saved = false
    private var last: (report: DeviceReport, received: UInt64)?

    /// `probes` false never asks for the device list: an injected report file is read as it is.
    init(config: DeviceObservationConfig, executor: any PresentationExecutor, probes: Bool, cache: DeviceInventoryCache?,
         clock: any PresentationClock = SystemPresentationClock(), monotonic: any MonotonicClock = SystemMonotonicClock()) {
        self.config = config; self.executor = executor; self.probes = probes; self.cache = cache
        self.clock = clock; self.monotonic = monotonic
    }

    private enum Failure: Error { case unsupported }

    private func checked(_ data: Data) throws -> DeviceReport {
        let report = try DeviceReport.decode(data)
        guard report.isSupported else { throw Failure.unsupported }
        return report
    }

    /// True when a probe is allowed now: never asked before, or the interval has passed since the
    /// last attempt. A failed attempt counts, so a device list that cannot be read is not hammered.
    private func probeDue(_ received: UInt64) -> Bool {
        guard probes else { return false }
        guard let lastAttempt else { return true }
        return received >= lastAttempt && received - lastAttempt >= Self.probeIntervalSeconds * 1_000_000_000
    }

    /// The saved device list to pass back, written to the cache file the first time it is needed.
    private func kept() -> DeviceObservationConfig.Inventory {
        guard let listed, let cache else { return .none }
        if !saved { saved = cache.save(listed) }
        return saved ? .cached(cache.file) : .none
    }

    private func read(_ received: UInt64) async throws -> DeviceReport {
        if probeDue(received) {
            lastAttempt = received
            do {
                let data = try await executor.execute(config.arguments(now: clock.now(), inventory: .probe))
                let report = try checked(data)
                if report.capabilities.inventory == true { listed = data; saved = false; return report }
                // The list could not be read. With nothing older to fall back on this report is the
                // reading: its claims are current and it says itself that attachment is unknown.
                if listed == nil { return report }
            } catch Failure.unsupported { throw Failure.unsupported } catch {}
            // Otherwise the earlier list is kept and its age grows, as its owner asks.
        }
        return try checked(try await executor.execute(config.arguments(now: clock.now(), inventory: kept())))
    }

    func observe() async -> PhysicalDeviceContent {
        let received = monotonic.nowNanoseconds()
        var failure: String?
        do {
            last = (try await read(received), received)
        } catch Failure.unsupported { failure = "schemaUnsupported" } catch { failure = "adapterFailed" }
        let age = failure == nil ? nil : last.map { Int((received >= $0.received ? received - $0.received : 0) / 1_000_000_000) }
        return PhysicalDeviceContent(last?.report, failure: failure, ageSeconds: age)
    }
}

extension ObserveOptions {
    /// What reads the physical devices for these options, or nil when nothing does. A live
    /// observation asks the adapter, on the schedule above. An injected Studio snapshot is a
    /// replay, so the devices then come only from a report file named beside it and nothing is run.
    func deviceClient() -> DeviceObservationClient? {
        if snapshot != nil && devicesSnapshot == nil { return nil }
        let script = adapter ?? ObservationConfig.defaultAdapter
        let config = DeviceObservationConfig(adapter: script, deviceRoot: deviceRoot, config: config, machine: machine, boot: boot)
        if let devicesSnapshot {
            return DeviceObservationClient(config: config, executor: SnapshotFileExecutor(file: devicesSnapshot), probes: false, cache: nil)
        }
        // The registry list has 20 seconds of its own inside the adapter; this waits a little longer.
        return DeviceObservationClient(config: config, executor: ProcessExecutor(script: script, timeout: 30), probes: true, cache: .standard)
    }
}
