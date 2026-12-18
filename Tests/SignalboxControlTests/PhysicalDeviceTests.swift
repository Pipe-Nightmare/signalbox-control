import AppKit
import CryptoKit
import Foundation
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxControl

// S-05: physical devices stay beneath their host. The device fixtures are the real adapter's own
// `--mode devices` output over a synthetic device-lease root, with an invented device list, invented
// UDIDs, aliases and names. Nothing here lists a real device, reads a real lease or asks devicectl.

// MARK: - Doubles

private struct Refused: Error {}
private final class Script: PresentationExecutor {
    var responses: [Result<Data, Error>]
    var calls: [[String]] = []
    init(_ responses: [Result<Data, Error>]) { self.responses = responses }
    func execute(_ arguments: [String]) async throws -> Data {
        calls.append(arguments)
        return try responses.removeFirst().get()
    }
}
private final class TickingClock: MonotonicClock, @unchecked Sendable {
    var now: UInt64 = 1_000_000_000_000
    func nowNanoseconds() -> UInt64 { now }
    func advance(seconds: UInt64) { now += seconds * 1_000_000_000 }
}
private struct FixedWall: PresentationClock { func now() -> Date { Date(timeIntervalSince1970: 1_800_000_000) } }
private struct IdleStudio: StudioObserving { func observe() async -> StudioState { .notObserved } }
private struct FixedResources: ResourceObserving {
    let reading: ResourceReading
    func observe() async -> ResourceReading { reading }
}
/// Gives each reading in turn, then the last one for ever, and counts how often it was asked.
private final class Sequenced: DeviceObserving, @unchecked Sendable {
    private let lock = NSLock()
    private let readings: [PhysicalDeviceContent]
    private var asked = 0
    init(_ readings: [PhysicalDeviceContent]) { self.readings = readings }
    var count: Int { lock.withLock { asked } }
    func observe() async -> PhysicalDeviceContent {
        lock.withLock { asked += 1; return readings[min(asked, readings.count) - 1] }
    }
}
/// Lets a number of refreshes through, then holds the next one for the rest of the test.
private actor Passes {
    private var left: Int
    init(_ count: Int) { left = count }
    func wait() async {
        if left > 0 { left -= 1; return }
        try? await Task.sleep(for: .seconds(3600))
    }
}

private let machineID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
private let bootID = UUID(uuidString: "99999999-2222-3333-4444-555555555555")!
private let fixtureHost = "5a1d0c0e-0000-4000-8000-000000000005"
private let languages = ["en", "es", "de", "fr", "ja"]
private let udids = (1...5).map { "00008FA1-000A0000C0DE000\($0)" }

// MARK: - Fixtures

private func fixtureURL(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/" + name)
}
private func fixture(_ name: String) throws -> Data { try Data(contentsOf: fixtureURL(name)) }
private func report(_ name: String) throws -> DeviceReport { try DeviceReport.decode(try fixture(name)) }
private func shown(_ name: String) throws -> PhysicalDeviceContent { PhysicalDeviceContent(try report(name), failure: nil, ageSeconds: nil) }
/// One fixture with one change made to its JSON, as the report might next say it.
private func changed(_ name: String, _ change: (inout [String: Any]) throws -> Void) throws -> Data {
    var object = try #require(JSONSerialization.jsonObject(with: try fixture(name)) as? [String: Any])
    try change(&object)
    return try JSONSerialization.data(withJSONObject: object)
}
private func rows(_ object: [String: Any], _ key: String) throws -> [[String: Any]] { try #require(object[key] as? [[String: Any]]) }
private func client(_ script: Script, probes: Bool = true, root: URL? = nil, cache: DeviceInventoryCache? = nil,
                    clock: TickingClock = TickingClock()) -> DeviceObservationClient {
    DeviceObservationClient(config: DeviceObservationConfig(adapter: URL(fileURLWithPath: "/adapter.py"), deviceRoot: root),
                            executor: script, probes: probes, cache: cache, clock: FixedWall(), monotonic: clock)
}

// MARK: - Real-source helpers

private func fingerprint(_ root: URL) throws -> [String] {
    var records: [String] = []
    let manager = FileManager.default
    var paths = [root.path]
    if let walker = manager.enumerator(atPath: root.path) { paths += walker.compactMap { $0 as? String }.map { root.path + "/" + $0 } }
    for path in paths.sorted() {
        let attributes = try manager.attributesOfItem(atPath: path)
        var digest = "-"
        if (attributes[.type] as? FileAttributeType) == .typeRegular {
            digest = SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: path))).map { String(format: "%02x", $0) }.joined()
        }
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        records.append("\(path)|\(attributes[.size] ?? 0)|\(modified)|\(attributes[.posixPermissions] ?? 0)|\(digest)")
    }
    return records
}
/// This process's start as the device lease's owner records one: `ps lstart`, single-spaced.
private func ownStart() throws -> String {
    let process = Process(); let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/ps"); process.arguments = ["-axo", "pid=,lstart="]
    process.environment = ["LC_ALL": "C"]; process.standardOutput = pipe
    try process.run(); let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
    let pid = String(ProcessInfo.processInfo.processIdentifier)
    let line = try #require(String(decoding: data, as: UTF8.self).split(separator: "\n").first { $0.split(separator: " ").first.map(String.init) == pid })
    return line.split(separator: " ", omittingEmptySubsequences: true).dropFirst().joined(separator: " ")
}
private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("control-devices-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root.resolvingSymlinksInPath()
}
private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: false, encoding: .utf8)
}
private func json(_ object: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n" }

@Suite(.serialized) @MainActor struct PhysicalDeviceTests {
    // MARK: States beneath the host

    @Test func attachedLockedMissingAndUnconnectedDevicesShowDistinctHostScopedStates() throws {
        let mixed = try shown("devices-mixed.json")
        #expect(mixed.state == "observed" && mixed.reason == nil && !mixed.lastKnown && mixed.ageSeconds == nil)
        // Every row sits under the one host that observed it, in the device pool and no other.
        #expect(mixed.host == fixtureHost && mixed.devices.map(\.id) == udids && mixed.devices.allSatisfy { $0.pool == "physical_device" })
        #expect(mixed.devices.map(\.state) == ["attached", "locked", "missing", "unavailable", "attached"])
        #expect(mixed.devices.map(\.connection) == ["attached", "attached", "disconnected", "disconnected", "attached"])
        #expect(mixed.devices.map(\.readiness) == ["unknown", "locked", "unknown", "unknown", "developerModeDisabled"])
        #expect(mixed.devices.map(\.lock) == ["unlocked", "locked", "unknown", "unknown", "unknown"] && mixed.lockAsked)
        #expect(mixed.devices.map(\.configured) == [true, true, true, true, false])
        #expect(mixed.devices.map(\.aliases) == [["bench-ipad"], ["bench-phone", "pocket-phone"], ["spare-ipad"], ["old-phone"], []])
        #expect(mixed.inventory == "fresh" && mixed.inventoryAgeSeconds == 9 && mixed.claims == "available" && mixed.claimsSource == "available")
        // Aliases lead, then the device's own name and model; a device with neither alias nor name is its UDID.
        #expect(mixed.devices.map(PhysicalDeviceRows.title) == ["bench-ipad", "bench-phone, pocket-phone", "spare-ipad", "old-phone", "Visiting iPad"])
        #expect(mixed.devices.map(PhysicalDeviceRows.detail) == ["Bench iPad · iPad Pro 11-inch (M4)", "Bench iPhone · iPhone 16", nil,
                                                                 "Old iPhone · iPhone 13", "iPad mini (A17 Pro)"])
        #expect(mixed.devices.map { PhysicalDeviceRows.stateWord($0.state) } == ["Attached", "Locked", "Missing", "Not connected", "Attached"])
        // An unlocked device has no lock fact, and a locked one's state word already says it (S-48).
        #expect(mixed.devices.map { PhysicalDeviceRows.facts($0) } == [
            "", "", "lock state unknown", "lock state unknown · connection: disconnected",
            "lock state unknown · Developer Mode off · not in this Mac’s configuration"])
        #expect(PhysicalDeviceRows.statusLines(mixed) == [.init(text: "Device list read 9 s ago.", warning: false)])
        for language in languages {
            #expect(Set(PhysicalDeviceRows.states.map { PhysicalDeviceRows.stateWord($0, language: language) }).count == 5, Comment(rawValue: language))
        }

        // A list that never asked the lock state says not asked, for a device that may well be locked: never unlocked.
        let blocked = try shown("devices-blocked.json")
        #expect(!blocked.lockAsked && blocked.devices.map(\.lock) == Array(repeating: "not_asked", count: 4))
        #expect(blocked.devices.map(\.state) == ["attached", "attached", "missing", "unavailable"])
        #expect(blocked.devices.allSatisfy { PhysicalDeviceRows.facts($0).hasPrefix("lock state not asked") })
        // No source says a device is ready for a run, so no row ever reads ready.
        for content in [mixed, blocked, try shown("devices-stale.json"), try shown("devices-no-lease.json")] {
            #expect(content.devices.allSatisfy { $0.readiness != DeviceReadiness.ready.rawValue })
        }

        // What a newer report might say is shown as it said it, and is never taken for attached.
        let later = PhysicalDeviceContent(try DeviceReport.decode(try changed("devices-mixed.json") { object in
            var all = try rows(object, "devices")
            all[0]["state"] = "tethered"
            var described = try #require(all[1]["device"] as? [String: Any])
            described["lock_state"] = "half-open"; described["pairing_state"] = "unpaired"
            all[1]["device"] = described; all[1]["state"] = "attached"
            var nameless = try #require(all[4]["device"] as? [String: Any])
            nameless["name"] = NSNull(); nameless["model"] = NSNull()
            all[4]["device"] = nameless
            var configuration = try #require(object["configuration"] as? [String: Any])
            configuration["aliases"] = [[String: Any]]()
            object["configuration"] = configuration
            all[3]["configured"] = NSNull()
            object["devices"] = all
        }), failure: nil, ageSeconds: nil)
        #expect(PhysicalDeviceRows.stateWord(later.devices[0].state) == "tethered" && later.devices[0].connection == "unknown")
        #expect(PhysicalDeviceContent.tile(later.devices[0]) == nil)
        #expect(later.devices[1].lock == "unknown" && later.devices[1].readiness == "unpaired")
        #expect(PhysicalDeviceRows.facts(later.devices[1]) == "lock state unknown · not paired")
        #expect(PhysicalDeviceRows.facts(later.devices[3]).hasSuffix("configuration unreadable"))
        #expect(PhysicalDeviceRows.title(later.devices[4]) == udids[4] && PhysicalDeviceRows.detail(later.devices[4]) == nil)
    }

    @Test func claimHolderAndWaitersStaySeparateFromSimulatorAndBuildOccupancy() throws {
        let source = try #require(JSONSerialization.jsonObject(with: try fixture("devices-blocked.json")) as? [String: Any])
        let first = try rows(source, "devices")[0]
        let recorded = try #require(((first["claim"] as? [String: Any])?["holder"] as? [String: Any])?["identity"] as? [String: Any])
        let blocked = try shown("devices-blocked.json")
        let ipad = blocked.devices[0], phone = blocked.devices[1]
        // The blocked iPad: one run holds it, two more wait for it in the owner's order.
        #expect(ipad.claim == "held" && ipad.lease == "occupied" && PhysicalDeviceContent.tile(ipad) == "occupied")
        #expect(ipad.holder?.label == "verify-app.sh orchard-ios --device bench-ipad" && ipad.holder?.ageSeconds == 540)
        #expect(ipad.holder?.state == "held" && ipad.holder?.liveness == "live" && ipad.holder?.position == nil)
        #expect(ipad.holder?.processID == (recorded["pid"] as? NSNumber)?.int32Value && ipad.holder?.processID != nil)
        #expect(ipad.waitingState == "waiting" && ipad.waiting.map(\.position) == [1, 2] && ipad.waiting.map(\.order) == [7, 9])
        #expect(ipad.waiting.map(\.label) == ["verify-app.sh harbour-ios --device bench-ipad", "verify-app.sh lantern-ios --only LanternUITests"])
        #expect(ipad.waiting.map(\.ageSeconds) == [300, 45] && ipad.waiting.allSatisfy { $0.state == "waiting" })
        #expect(PhysicalDeviceRows.claimText(ipad) == "Held by: verify-app.sh orchard-ios --device bench-ipad")
        #expect(PhysicalDeviceRows.waitText(ipad) == "2 runs waiting")
        // A device's tickets are its own: the phone beside it has nobody waiting and a free lease.
        #expect(phone.claim == "idle" && phone.lease == "available" && phone.holder == nil && phone.waiting.isEmpty)
        #expect(PhysicalDeviceRows.claimText(phone) == "Nobody holds it" && PhysicalDeviceRows.waitText(phone) == "nobody waiting")
        #expect(PhysicalDeviceContent.tile(phone) == "available")
        // A free lease on a device that is missing or not connected offers no place at all.
        #expect(blocked.devices[2].lease == "available" && PhysicalDeviceContent.tile(blocked.devices[2]) == nil)
        #expect(blocked.devices[3].lease == "available" && PhysicalDeviceContent.tile(blocked.devices[3]) == nil)

        let mixed = try shown("devices-mixed.json")
        // Locked and held: the lease shows, and one of its two waiters is a process that is gone.
        #expect(mixed.devices[1].lease == "occupied" && PhysicalDeviceContent.tile(mixed.devices[1]) == "occupied")
        #expect(mixed.devices[1].waitingState == "unknown" && mixed.devices[1].waiting.map(\.state) == ["waiting", "unknown"])
        #expect(mixed.devices[1].waiting.map(\.liveness) == ["live", "absent"])
        #expect(PhysicalDeviceRows.waitText(mixed.devices[1]) == "2 runs waiting · waiter not confirmed")
        // Missing, with a run waiting for it all the same: the wait is real and the device is no place.
        #expect(mixed.devices[2].waiting.count == 1 && PhysicalDeviceRows.waitText(mixed.devices[2]) == "1 run waiting")
        #expect(PhysicalDeviceContent.tile(mixed.devices[2]) == nil)
        // A holder whose process is gone still holds its device: unknown, its record kept, never idle.
        let ghost = mixed.devices[4]
        #expect(ghost.claim == "unknown" && ghost.lease == "unknown" && ghost.holder?.state == "unknown" && ghost.holder?.liveness == "absent")
        #expect(PhysicalDeviceRows.claimText(ghost) == "Holder on record, not confirmed: xcodebuild test -destination id=(raw UDID)")
        #expect(PhysicalDeviceContent.tile(ghost) == "unknown")
        // Locked with a free lease is no place either; only attached and free draws an open tile.
        let lockedFree = PhysicalDeviceContent(try DeviceReport.decode(try changed("devices-mixed.json") { object in
            var all = try rows(object, "devices")
            all[1]["claim"] = ["state": "idle", "holder": NSNull()] as [String: Any]
            var holder = try #require((all[4]["claim"] as? [String: Any])?["holder"] as? [String: Any])
            holder["label"] = ""
            all[4]["claim"] = ["state": "unknown", "holder": holder] as [String: Any]
            object["devices"] = all
        }), failure: nil, ageSeconds: nil)
        #expect(lockedFree.devices[1].lease == "available" && PhysicalDeviceContent.tile(lockedFree.devices[1]) == nil)
        #expect(lockedFree.devices.compactMap(PhysicalDeviceContent.tile) == ["available", "unknown"])
        #expect(PhysicalDeviceRows.claimText(lockedFree.devices[4]) == "Holder on record, not confirmed: No label recorded")

        // No lease record yet: every claim and every wait is unknown, and nothing is free.
        let unread = try shown("devices-no-lease.json")
        #expect(unread.claims == "unknown" && unread.claimsSource == "missing" && unread.inventory == "not_supplied" && unread.devices.count == 4)
        #expect(unread.devices.allSatisfy { $0.claim == "unknown" && $0.lease == "unknown" && $0.holder == nil && $0.waitingState == "unknown" })
        #expect(unread.devices.allSatisfy { $0.state == "unknown" && $0.connection == "unknown" && PhysicalDeviceContent.tile($0) == "unknown" })
        #expect(unread.devices.allSatisfy { PhysicalDeviceRows.claimText($0) == "Claim unknown" && PhysicalDeviceRows.waitText($0) == "waiters unknown" })
        #expect(PhysicalDeviceRows.statusLines(unread) == [
            .init(text: "Device list not asked for. Connection is unknown.", warning: true),
            .init(text: "The device lease has no record yet. Claims are unknown, not idle.", warning: true)])
        let unreadable = PhysicalDeviceContent(try DeviceReport.decode(try changed("devices-no-lease.json") { object in
            var claims = try #require(object["claims"] as? [String: Any])
            claims["source"] = ["status": "partial", "reason": "malformed device lease state"]
            object["claims"] = claims
            var inventory = try #require(object["inventory"] as? [String: Any])
            inventory["source"] = ["status": "unavailable", "reason": "device list unavailable"]
            object["inventory"] = inventory
            object["devices"] = [[String: Any]]()
        }), failure: nil, ageSeconds: nil)
        #expect(PhysicalDeviceRows.statusLines(unreadable).map(\.text) == [
            "Device list could not be read. Connection is unknown.", "The device lease record could not be read. Claims are unknown.",
            "No physical device is configured or claimed here."])

        // A device is never simulator or build capacity: the pools are the same with and without the
        // devices beside them, no pool is the device pool, and a device adds no tile to any of them.
        let pools = ResourceRowsContent(try PoolReport.decode(try fixture("pools-full.json")), failure: nil, ageSeconds: nil)
        let reading = ResourceReading(resources: pools, queues: .notObserved)
        let with = ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved, resources: reading, devices: mixed)
        let card = CardContent.service(.connected(with)).showing(.overview)
        #expect(card.resources == pools && card.resources?.buildCap == 6 && card.resources?.pools.count == 8)
        #expect(pools.pools.allSatisfy { $0.id != "physical_device" } && !ResourceText.poolNames.contains("physical_device"))
        #expect(pools.pools.flatMap(\.claims).allSatisfy { claim in !mixed.devices.contains { $0.id == claim.id } })
        // A report that claims any authority is not the read-only kind this app shows.
        for flag in ["admission", "ready", "simulator_capacity", "automatic_destination"] {
            let granted = try DeviceReport.decode(try changed("devices-mixed.json") { object in
                var authority = try #require(object["authority"] as? [String: Any])
                authority[flag] = true
                object["authority"] = authority
            })
            #expect(!granted.isSupported, Comment(rawValue: flag))
            let silent = try DeviceReport.decode(try changed("devices-mixed.json") { object in
                var authority = try #require(object["authority"] as? [String: Any])
                authority[flag] = nil
                object["authority"] = authority
            })
            #expect(!silent.isSupported, Comment(rawValue: flag))
        }
        #expect(try report("devices-mixed.json").isSupported)
    }

    @Test func onlyTheIdleAttachedDeviceIsMarkedAndItsClaimsAndPoolFiguresStayTheSame() throws {
        let devices = try shown("devices-mixed.json")
        let waiting = try simulatorPools()
        let unrecorded = try simulatorPools { $0["capabilities"] = ["ui_gate_waiters": false] }
        let reading = ResourceReading(resources: waiting, queues: .notObserved)
        let decoded = try JSONDecoder().decode(ResourceReading.self, from: JSONEncoder().encode(reading))
        let count = StudioCard.simulatorWaitCount(decoded.resources, devices: devices)
        #expect(count == 1)
        #expect(waiting.pools == unrecorded.pools)
        #expect(waiting.headline == unrecorded.headline)
        #expect(waiting.pools.map(ResourceRowsContent.places) == unrecorded.pools.map(ResourceRowsContent.places))
        let marked = devices.devices.filter { PhysicalDeviceRows.wasteMark($0, simulatorWaitCount: count) != nil }
        #expect(marked.map(\.id) == [udids[0]])

        let idle = try #require(marked.first)
        let mark = try #require(PhysicalDeviceRows.wasteMark(idle, simulatorWaitCount: count))
        #expect(mark.symbol == "exclamationmark.square" && mark.role == .waste)
        #expect(PhysicalDeviceRows.accessibilityText(idle, waste: mark) == PhysicalDeviceRows.accessibilityText(idle) + ", " + mark.words)
        let without = StudioCard.simulatorWaitCount(unrecorded, devices: devices)
        #expect(devices.devices.map { PhysicalDeviceRows.wasteMark($0, simulatorWaitCount: without) }.allSatisfy { $0 == nil })
        #expect(try devices.json() == shown("devices-mixed.json").json())
        #expect(idle.claim == "idle" && idle.holder == nil && idle.waitingState == "idle" && idle.waiting.isEmpty)
    }

    @Test(arguments: ["legacy", "unrecorded", "fullWithoutWait", "unlisted", "wrongPool", "notWaiting", "absent", "reused", "pidPresent"])
    func onlyARecordedLiveSimulatorGateTicketCounts(_ variation: String) throws {
        let reading = try simulatorPools { object in
            switch variation {
            case "legacy":
                object["capabilities"] = nil
            case "unrecorded", "fullWithoutWait", "unlisted":
                var pools = try rows(object, "pools")
                let gate = try #require(pools.firstIndex { $0["id"] as? String == "ui-gate-ios" })
                if variation == "unrecorded" {
                    pools[gate]["waits"] = ["recorded": false]
                } else {
                    pools[gate]["waits"] = ["recorded": true, "tickets": [String]()]
                }
                object["pools"] = pools
                if variation == "fullWithoutWait" {
                    var waits = try #require(object["resource_waits"] as? [String: Any])
                    waits["tickets"] = [[String: Any]]()
                    object["resource_waits"] = waits
                }
            default:
                var waits = try #require(object["resource_waits"] as? [String: Any])
                var tickets = try rows(waits, "tickets")
                switch variation {
                case "wrongPool": tickets[0]["waits_for"] = "numbered"
                case "notWaiting": tickets[0]["state"] = "unknown"
                case "pidPresent": tickets[0]["liveness"] = "pid_present"
                default: tickets[0]["liveness"] = variation
                }
                waits["tickets"] = tickets
                object["resource_waits"] = waits
            }
        }
        #expect(reading.pools.first { $0.id == "ui-gate-ios" }?.free == 0)
        #expect(try StudioCard.simulatorWaitCount(reading, devices: shown("devices-mixed.json")) == nil)
    }

    @Test func simulatorAdviceClearsWhenEitherReportIsOldOrTheHostIsUnconfirmed() throws {
        let waiting = try simulatorPools()
        let devices = try shown("devices-mixed.json")
        #expect(StudioCard.simulatorWaitCount(waiting.lastKnown(reason: "adapterFailed", ageSeconds: 10), devices: devices) == nil)
        #expect(StudioCard.simulatorWaitCount(waiting, devices: devices.lastKnown(reason: "adapterFailed", ageSeconds: 10)) == nil)
        let unread = ResourceRowsContent(try PoolReport.decode(try fixture("pools-sim-waiting.json")), failure: "adapterFailed", ageSeconds: 10)
        #expect(StudioCard.simulatorWaitCount(unread, devices: devices) == nil)
        var otherHost = devices
        otherHost.host = "elsewhere"
        #expect(StudioCard.simulatorWaitCount(waiting, devices: otherHost) == nil)
        otherHost.host = nil
        #expect(StudioCard.simulatorWaitCount(waiting, devices: otherHost) == nil)
        let unknownHost = try simulatorPools { $0["machine"] = nil }
        #expect(StudioCard.simulatorWaitCount(unknownHost, devices: devices) == nil)
        var unknownClaims = devices
        unknownClaims.claims = "unknown"
        #expect(StudioCard.simulatorWaitCount(waiting, devices: unknownClaims) == nil)

        var older = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(waiting)) as? [String: Any])
        older.removeValue(forKey: "simulatorWait")
        let decoded = try JSONDecoder().decode(ResourceRowsContent.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(decoded.pools == waiting.pools)
        #expect(StudioCard.simulatorWaitCount(decoded, devices: devices) == nil)
    }

    @Test(arguments: ["locked", "missing", "unavailable", "unknown", "claimed", "waiting", "waitUnknown"])
    func onlyAConfirmedIdleAttachedDeviceCanTakeTheMark(_ variation: String) throws {
        let changedDevice = try DeviceReport.decode(try changed("devices-mixed.json") { object in
            var devices = try rows(object, "devices")
            switch variation {
            case "claimed":
                devices[0]["claim"] = devices[1]["claim"]
            case "waiting":
                devices[0]["waiting_state"] = "waiting"
                devices[0]["waiting"] = devices[2]["waiting"]
            case "waitUnknown":
                devices[0]["waiting_state"] = "unknown"
            default:
                devices[0]["state"] = variation
            }
            object["devices"] = devices
        })
        let devices = PhysicalDeviceContent(changedDevice, failure: nil, ageSeconds: nil)
        let first = try #require(devices.devices.first)
        #expect(first.id == udids[0])
        #expect(PhysicalDeviceRows.wasteMark(first, simulatorWaitCount: 1) == nil)
    }

    @Test func simulatorAdviceHasSingularAndPluralWordsInEveryLocale() throws {
        let device = try #require(shown("devices-mixed.json").devices.first)
        #expect(PhysicalDeviceRows.wasteMark(device, simulatorWaitCount: 0) == nil)
        let words = [
            ("en", "Idle · 1 waiting for a simulator", "Idle · 2 waiting for simulators"),
            ("es", "Sin uso · 1 espera un simulador", "Sin uso · 2 esperan simuladores"),
            ("de", "Ungenutzt · 1 wartet auf einen Simulator", "Ungenutzt · 2 warten auf Simulatoren"),
            ("fr", "Inutilisé · 1 attend un simulateur", "Inutilisé · 2 attendent des simulateurs"),
            ("ja", "未使用・シミュレータ待ち 1 件", "未使用・シミュレータ待ち 2 件"),
        ]
        for (language, one, two) in words {
            #expect(PhysicalDeviceRows.wasteMark(device, simulatorWaitCount: 1, language: language)?.words == one)
            #expect(PhysicalDeviceRows.wasteMark(device, simulatorWaitCount: 2, language: language)?.words == two)
        }
    }

    private func simulatorPools(_ change: (inout [String: Any]) throws -> Void = { _ in }) throws -> ResourceRowsContent {
        let report = try PoolReport.decode(try changed("pools-sim-waiting.json", change))
        return ResourceRowsContent(report, failure: nil, ageSeconds: nil)
    }

    @Test func aStaleOrFutureDeviceListIsLastKnownNeverCurrent() throws {
        let stale = try shown("devices-stale.json")
        #expect(stale.inventory == "stale" && stale.inventoryAgeSeconds == 300 && stale.state == "observed")
        // Attachment is unknown now; what the old list said is kept beside its age.
        #expect(stale.devices.map(\.state) == Array(repeating: "unknown", count: 4))
        #expect(stale.devices.map(\.lastKnownState) == ["attached", "attached", "missing", "unavailable"])
        #expect(stale.devices.allSatisfy { $0.lastKnownAgeSeconds == 300 && $0.connection == "unknown" && $0.connectionState == nil })
        #expect(PhysicalDeviceRows.facts(stale.devices[0]) == "lock state not asked · last known: Attached, 5 min ago")
        #expect(PhysicalDeviceRows.title(stale.devices[0]) == "bench-ipad" && PhysicalDeviceRows.detail(stale.devices[0]) == "Bench iPad · iPad Pro 11-inch (M4)")
        #expect(PhysicalDeviceRows.statusLines(stale) == [.init(text: "Device list is 5 min old. Connection states are last known, not current.", warning: true)])
        // The claims were read now, so the holder still shows; a free lease on a device of unknown attachment is no place.
        #expect(stale.devices[0].lease == "occupied" && stale.devices[0].waiting.count == 2)
        #expect(stale.devices[1].lease == "available" && PhysicalDeviceContent.tile(stale.devices[1]) == nil)
        let future = PhysicalDeviceContent(try DeviceReport.decode(try changed("devices-stale.json") { object in
            var inventory = try #require(object["inventory"] as? [String: Any])
            inventory["freshness"] = "future"; inventory["age_seconds"] = -40.0
            object["inventory"] = inventory
            object["devices"] = try rows(object, "devices").map { row in var copy = row; copy["last_known"] = NSNull(); return copy }
        }), failure: nil, ageSeconds: nil)
        #expect(future.inventory == "future" && future.inventoryAgeSeconds == nil && future.devices.allSatisfy { $0.lastKnownState == nil && $0.name == nil })
        #expect(PhysicalDeviceRows.statusLines(future) == [.init(text: "Device list is dated in the future. Connection is unknown.", warning: true)])
    }

    // MARK: The schedule

    @Test func aCachedDeviceListIsRefreshedOnItsDeclaredScheduleWithoutMutatingDeviceClaims() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let lease = root.appendingPathComponent("lease")
        try write("{\"next\": 0, \"holders\": {}, \"tickets\": []}\n", to: lease.appendingPathComponent("state.json"))
        let cache = DeviceInventoryCache(file: root.appendingPathComponent("cache/own/physical-device-inventory.json"))
        let blocked = try fixture("devices-blocked.json"), stale = try fixture("devices-stale.json"), unread = try fixture("devices-no-lease.json")
        let script = Script([.success(blocked), .success(blocked), .success(blocked), .success(blocked),
                             .failure(Refused()), .success(stale), .success(stale), .success(unread), .success(stale)])
        let clock = TickingClock()
        let reader = client(script, root: lease, cache: cache, clock: clock)
        let before = try fingerprint(lease)
        func probes(_ call: [String]) -> Bool { call.contains("--device-probe") }
        func cached(_ call: [String]) -> Bool { call.contains("--device-inventory") }

        // The first reading asks for the device list. Nothing is saved until a later reading needs it.
        let opening = await reader.observe()
        #expect(opening.inventory == "fresh")
        #expect(script.calls.count == 1 && probes(script.calls[0]) && !cached(script.calls[0]))
        #expect(!FileManager.default.fileExists(atPath: cache.file.path))
        // Inside 15 seconds the list is not asked for again: the saved answer is passed back.
        clock.advance(seconds: 5)
        _ = await reader.observe()
        #expect(script.calls.count == 2 && !probes(script.calls[1]))
        #expect(script.calls[1].contains("--device-inventory") && script.calls[1][script.calls[1].firstIndex(of: "--device-inventory")! + 1] == cache.file.path)
        let savedList = try Data(contentsOf: cache.file)
        let savedMode = try FileManager.default.attributesOfItem(atPath: cache.file.path)[.posixPermissions] as? NSNumber
        #expect(savedList == blocked && savedMode?.intValue == 0o600)
        clock.advance(seconds: 9)
        _ = await reader.observe()
        #expect(script.calls.count == 3 && !probes(script.calls[2]) && cached(script.calls[2]))
        // At 15 seconds it is asked for again, and not before.
        clock.advance(seconds: 1)
        _ = await reader.observe()
        #expect(script.calls.count == 4 && probes(script.calls[3]) && !cached(script.calls[3]))
        #expect(DeviceObservationClient.probeIntervalSeconds == 15)

        // A list that cannot be asked for keeps the earlier one, whose age grows, and is not asked for again early.
        clock.advance(seconds: 15)
        let kept = await reader.observe()
        #expect(script.calls.count == 6 && probes(script.calls[4]) && cached(script.calls[5]) && !probes(script.calls[5]))
        #expect(kept.state == "observed" && kept.inventory == "stale" && kept.devices[0].lastKnownState == "attached")
        clock.advance(seconds: 14)
        _ = await reader.observe()
        #expect(script.calls.count == 7 && !probes(script.calls[6]) && cached(script.calls[6]))
        // A probe that answers without a list does the same: the earlier list is passed back.
        clock.advance(seconds: 1)
        let afterEmpty = await reader.observe()
        #expect(script.calls.count == 9 && probes(script.calls[7]) && cached(script.calls[8]) && afterEmpty.inventory == "stale")

        // Nothing ever asked a device its lock state, named another report, or touched the lease.
        #expect(script.calls.allSatisfy { !$0.contains("--device-lock-probe") && $0[3] == "devices" })
        #expect(script.calls.allSatisfy { ProcessExecutor.permits($0, script: URL(fileURLWithPath: "/adapter.py")) })
        #expect(script.calls.allSatisfy { $0.contains("--device-root") && $0[$0.firstIndex(of: "--device-root")! + 1] == lease.path })
        #expect(try fingerprint(lease) == before)
        #expect(!cache.file.path.hasPrefix(lease.path + "/"))
        #expect(script.responses.isEmpty)

        // With nothing kept, a list that cannot be asked for still leaves the claims read, attachment unknown.
        let cold = Script([.failure(Refused()), .success(unread)])
        let first = await client(cold, cache: cache).observe()
        #expect(cold.calls.count == 2 && probes(cold.calls[0]) && !probes(cold.calls[1]) && !cached(cold.calls[1]))
        #expect(first.state == "observed" && first.inventory == "not_supplied")
        // A probe that answers without a list, with nothing kept, is itself the reading: one run.
        let bare = Script([.success(unread)])
        let unlisted = await client(bare, cache: cache).observe()
        #expect(unlisted.inventory == "not_supplied" && bare.calls.count == 1)
        // A replayed report file is never asked for a list and is never given one.
        let replay = Script([.success(blocked), .success(blocked)])
        let replayed = client(replay, probes: false, cache: cache)
        _ = await replayed.observe(); _ = await replayed.observe()
        #expect(replay.calls.count == 2 && replay.calls.allSatisfy { !probes($0) && !cached($0) })
        // A list that cannot be saved is not passed back: the claims are still read.
        try write("in the way\n", to: root.appendingPathComponent("blocked-cache"))
        let unsaved = Script([.success(blocked), .success(unread)])
        let unsavedClock = TickingClock()
        let noCache = client(unsaved, cache: DeviceInventoryCache(file: root.appendingPathComponent("blocked-cache/inventory.json")), clock: unsavedClock)
        _ = await noCache.observe(); unsavedClock.advance(seconds: 5); _ = await noCache.observe()
        #expect(unsaved.calls.count == 2 && !cached(unsaved.calls[1]) && !probes(unsaved.calls[1]))
        let cacheless = Script([.success(blocked), .success(unread)])
        let cachelessClock = TickingClock()
        let withoutCache = client(cacheless, clock: cachelessClock)
        _ = await withoutCache.observe(); cachelessClock.advance(seconds: 5); _ = await withoutCache.observe()
        #expect(cacheless.calls.count == 2 && !cached(cacheless.calls[1]))
        // The app's own cache is one file under its caches directory, nowhere near the lease.
        #expect(DeviceInventoryCache.standard.file.lastPathComponent == "physical-device-inventory.json")
        #expect(!DeviceInventoryCache.standard.file.path.hasPrefix("/private/tmp/claude-device-lease"))
    }

    @Test func aFailedReadKeepsTheLastReportAsLastKnownAndOffersNothing() async throws {
        let blocked = try fixture("devices-blocked.json")
        let script = Script([.success(blocked), .failure(Refused()), .success(try changed("devices-blocked.json") { $0["schema_version"] = 2 })])
        let clock = TickingClock()
        let reader = client(script, probes: false, clock: clock)
        let good = await reader.observe()
        let expected = try shown("devices-blocked.json")
        #expect(good == expected && good.devices[1].lease == "available")
        clock.advance(seconds: 90)
        let kept = await reader.observe()
        #expect(kept.state == "unknown" && kept.reason == "adapterFailed" && kept.lastKnown && kept.ageSeconds == 90 && kept.devices.count == 4)
        // The holder's record is kept; nothing is offered as free and no state is given as a connection.
        #expect(kept.devices[0].lease == "occupied" && kept.devices[0].holder == good.devices[0].holder)
        #expect(kept.devices.allSatisfy { $0.lease != "available" && PhysicalDeviceContent.tile($0) != "available" && $0.connection == "unknown" })
        #expect(PhysicalDeviceRows.statusLines(kept).first == .init(text: "Last read 90 s ago. Nothing shown here is current.", warning: true))
        clock.advance(seconds: 10)
        let unsupported = await reader.observe()
        #expect(unsupported.reason == "schemaUnsupported" && unsupported.lastKnown && unsupported.ageSeconds == 100)

        // Never read at all: unknown with its reason, no rows, and not last known.
        let never = await client(Script([.failure(Refused())]), probes: false).observe()
        #expect(never.state == "unknown" && never.reason == "adapterFailed" && !never.lastKnown && never.ageSeconds == nil && never.devices.isEmpty)
        #expect(PhysicalDeviceRows.statusLines(never) == [.init(text: "The device report could not be read.", warning: true)])
        // A probe whose answer is another version is refused at once: it is not asked a second way.
        let other = Script([.success(try changed("devices-blocked.json") { $0["api"] = "physical-device-snapshot-v2" })])
        let refused = await client(other).observe()
        #expect(refused.reason == "schemaUnsupported" && other.calls.count == 1)
        let garbled = await client(Script([.success(Data("not json".utf8))]), probes: false).observe()
        #expect(garbled.reason == "adapterFailed")
        #expect(PhysicalDeviceRows.statusLines(.notObserved) == [.init(text: "No device source is observed.", warning: true)])
        var odd = PhysicalDeviceContent.notObserved
        odd.reason = "something new"
        #expect(PhysicalDeviceRows.statusLines(odd) == [.init(text: "The device report could not be read.", warning: true)])
    }

    @Test func commandVectorsAreFixedReadOnlyAndPermitted() throws {
        let adapter = URL(fileURLWithPath: "/a/verification-fleet.py")
        let now = Date(timeIntervalSince1970: 5)
        var config = DeviceObservationConfig(adapter: adapter)
        let base = ["-B", adapter.path, "--mode", "devices", "--now", "5.000"]
        #expect(config.arguments(now: now, inventory: .none) == base)
        #expect(config.arguments(now: now, inventory: .probe) == base + ["--device-probe"])
        #expect(config.arguments(now: now, inventory: .cached(URL(fileURLWithPath: "/c/list.json"))) == base + ["--device-inventory", "/c/list.json"])
        config.deviceRoot = URL(fileURLWithPath: "/d"); config.config = URL(fileURLWithPath: "/c.conf"); config.machine = machineID; config.boot = bootID
        let identity = ["--machine-id", machineID.uuidString.lowercased(), "--boot-id", bootID.uuidString.lowercased()]
        let probe = config.arguments(now: now, inventory: .probe), cached = config.arguments(now: now, inventory: .cached(URL(fileURLWithPath: "/c/list.json")))
        #expect(probe == base + ["--device-root", "/d", "--config", "/c.conf"] + identity + ["--device-probe"])
        #expect(cached == base + ["--device-root", "/d", "--config", "/c.conf", "--device-inventory", "/c/list.json"] + identity)
        for vector in [base, probe, cached, config.arguments(now: now, inventory: .none)] {
            #expect(ProcessExecutor.permits(vector, script: adapter), Comment(rawValue: vector.joined(separator: " ")))
        }
        // The lock probe messages the device itself: it is never built and never permitted.
        #expect(!ProcessExecutor.permits(probe + ["--device-lock-probe"], script: adapter))
        #expect(!ProcessExecutor.permits(base + ["--device-lock-probe"], script: adapter))
        // The mode is named once; another report's flags, a flag without its value and a longer cache age are refused.
        #expect(!ProcessExecutor.permits(probe + ["--mode", "pools"], script: adapter))
        #expect(!ProcessExecutor.permits(base + ["--lease-root", "/l"], script: adapter))
        #expect(!ProcessExecutor.permits(base + ["--queue-owners", "/o.json"], script: adapter))
        #expect(!ProcessExecutor.permits(base + ["--device-inventory"], script: adapter))
        #expect(!ProcessExecutor.permits(base + ["--device-inventory-max-age", "3600"], script: adapter))
        #expect(!ProcessExecutor.permits(base + ["--include-devices", "1"], script: adapter))
        #expect(!ProcessExecutor.permits(probe, script: URL(fileURLWithPath: "/other.py")))
        // The registry list belongs to the device report alone.
        for mode in ["studio", "pools"] {
            #expect(ProcessExecutor.permits(["-B", adapter.path, "--mode", mode, "--now", "5.000"], script: adapter))
            #expect(!ProcessExecutor.permits(["-B", adapter.path, "--mode", mode, "--device-probe"], script: adapter), Comment(rawValue: mode))
            #expect(!ProcessExecutor.permits(["-B", adapter.path, "--mode", mode, "--device-root", "/d"], script: adapter), Comment(rawValue: mode))
        }
        for mode in ["queues", "worker", "device-status", "device-acquire", "device-release", "prune"] {
            #expect(!ProcessExecutor.permits(["-B", adapter.path, "--mode", mode], script: adapter), Comment(rawValue: mode))
        }
    }

    @Test func theRealReportReadsAnIsolatedDeviceLeaseWithoutChangingIt() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let lease = root.appendingPathComponent("device-lease"), conf = root.appendingPathComponent("build-lease.conf")
        let list = root.appendingPathComponent("device-list.json")
        let pid = ProcessInfo.processInfo.processIdentifier, start = try ownStart()
        let now = Date().timeIntervalSince1970
        try write("slots=3\nphysical_device=bench-ipad=\(udids[0])\nphysical_device=spare-ipad=\(udids[2])\n", to: conf)
        // The owner's own record: a live holder with its release token, a live waiter and one whose process cannot exist.
        try write(try json(["next": 4, "holders": [udids[0]: ["pid": pid, "start": start, "label": "S-05 live holder", "at": now - 120,
                                                              "token": "release-capability-never-shown"]],
                            "tickets": [["pid": pid, "start": start, "label": "S-05 live waiter", "at": now - 30, "udid": udids[0], "order": 2,
                                         "token": "release-capability-never-shown"],
                                        ["pid": 999_999, "start": "Mon Dec 7 09:00:00 2026", "label": "ghost", "at": now - 10, "udid": udids[0], "order": 3]]] as [String: Any]),
                  to: lease.appendingPathComponent("state.json"))
        try write(try json(["schema_version": 1, "kind": "physical_device_inventory", "api": "physical-device-inventory-v1", "observed_at": now - 3,
                            "provider": "test device list", "lock_probe": false, "list_source": ["status": "available"],
                            "devices": [udids[0]: ["udid": udids[0], "name": "Bench iPad", "model": "iPad Pro 11-inch (M4)", "os_version": "19.1",
                                                   "connection_state": "connected", "transport": "wired", "pairing_state": "paired",
                                                   "developer_mode": "enabled", "lock_state": "unknown"]]] as [String: Any]), to: list)
        let adapter = ObservationConfig.defaultAdapter
        let config = DeviceObservationConfig(adapter: adapter, deviceRoot: lease, config: conf, machine: machineID, boot: bootID)
        let before = try fingerprint(root)
        // The saved list passed back, as a cheap refresh does it. Nothing here lists a real device.
        let data = try await ProcessExecutor(script: adapter).execute(config.arguments(now: Date(), inventory: .cached(list)))
        #expect(try fingerprint(root) == before)
        let report = try DeviceReport.decode(data)
        #expect(report.isSupported && report.capabilities.inventory == true && report.capabilities.lockState == false)
        let content = PhysicalDeviceContent(report, failure: nil, ageSeconds: nil)
        #expect(content.host == machineID.uuidString.lowercased() && content.devices.map(\.id) == [udids[0], udids[2]])
        let ipad = content.devices[0]
        #expect(ipad.state == "attached" && ipad.lock == "not_asked" && ipad.aliases == ["bench-ipad"] && ipad.configured == true)
        #expect(ipad.lease == "occupied" && ipad.holder?.label == "S-05 live holder" && ipad.holder?.processID == pid)
        #expect(ipad.waiting.map(\.label) == ["S-05 live waiter", "ghost"] && ipad.waiting.map(\.position) == [1, 2] && ipad.waiting.map(\.order) == [2, 3])
        #expect(ipad.waiting.map(\.state) == ["waiting", "unknown"] && ipad.waitingState == "unknown")
        // The spare is configured and not in the list: missing, its lease free, and no place.
        #expect(content.devices[1].state == "missing" && content.devices[1].lease == "available" && PhysicalDeviceContent.tile(content.devices[1]) == nil)
        // The token that releases the lease reaches neither the report nor what this app exports.
        #expect(!String(decoding: data, as: UTF8.self).contains("release-capability-never-shown"))
        let exported = String(decoding: try content.json(), as: UTF8.self)
        #expect(!exported.contains("token") && exported.contains("S-05 live holder"))

        // With no list given the claims are still read and attachment is unknown, never attached.
        let reader = DeviceObservationClient(config: config, executor: ProcessExecutor(script: adapter), probes: false, cache: nil)
        let claimsOnly = await reader.observe()
        #expect(try fingerprint(root) == before)
        #expect(claimsOnly.state == "observed" && claimsOnly.inventory == "not_supplied" && claimsOnly.devices.map(\.state) == ["unknown", "unknown"])
        #expect(claimsOnly.devices[0].lease == "occupied" && PhysicalDeviceContent.tile(claimsOnly.devices[1]) == nil)

        // The owner's record is gone, as after a restart: unknown, never idle and never free.
        try FileManager.default.removeItem(at: lease)
        let afterRemoval = try fingerprint(root)
        let missing = await reader.observe()
        #expect(try fingerprint(root) == afterRemoval)
        #expect(missing.state == "observed" && missing.claims == "unknown" && missing.claimsSource == "missing")
        #expect(missing.devices.count == 2 && missing.devices.allSatisfy { $0.claim == "unknown" && $0.lease == "unknown" })
    }

    // MARK: Service, launcher and window

    @Test func theServiceCarriesTheDevicesBeneathTheHostAndStillReadsAnOlderSnapshot() async throws {
        let blocked = try shown("devices-blocked.json"), mixed = try shown("devices-mixed.json")
        let pools = ResourceRowsContent(try PoolReport.decode(try fixture("pools-full.json")), failure: nil, ageSeconds: nil)
        let reading = ResourceReading(resources: pools, queues: .notObserved)
        // Two readings the same, then a different one: only a change is a new revision.
        let observer = Sequenced([blocked, blocked, mixed])
        let passes = Passes(2)
        let host = ControlServiceHost(observer: IdleStudio(), pause: { await passes.wait() }, resources: FixedResources(reading: reading), devices: observer)
        let attachment = try await host.attach()
        #expect(attachment.snapshot.devices != nil && attachment.snapshot.resources == reading)
        var latest = attachment.snapshot
        for _ in 0..<500 where !(observer.count == 3 && latest.devices == mixed) {
            try await Task.sleep(for: .milliseconds(10))
            latest = try await host.snapshot(attachment.client)
        }
        #expect(observer.count == 3 && latest.devices == mixed)
        // Three refreshes of the Studio source, and the devices changed twice: first read, then once more.
        #expect(latest.revision == 5)
        await host.stopObserving()

        let card = CardContent.service(.connected(latest))
        #expect(card.devices == mixed && card.resources == pools && card.destination == .automatic)
        #expect(card.showing(.overview).devices == mixed && ServiceStudioView.shown(card, requested: nil, picked: nil).devices == mixed)
        // A service that observes no devices sends none; its overview then says so beneath the host, and nowhere else.
        let plain = ControlServiceHost(observer: IdleStudio(), pause: { try? await Task.sleep(for: .seconds(3600)) }, resources: FixedResources(reading: reading))
        guard case .connected(let without) = await ServiceConnection(endpoint: plain).fetch() else { Issue.record("not connected"); return }
        let plainCard = CardContent.service(.connected(without))
        #expect(without.devices == nil && plainCard.devices == nil)
        #expect(plainCard.showing(.overview).devices == .notObserved && plainCard.showing(.queues).devices == nil && plainCard.showing(nil).devices == nil)
        await plain.stopObserving()

        // The wire round-trips the devices and still reads what a service built before this slice sends.
        let coded = try JSONEncoder().encode(latest)
        #expect(try JSONDecoder().decode(ServiceSnapshot.self, from: coded) == latest)
        var older = try #require(JSONSerialization.jsonObject(with: coded) as? [String: Any])
        older["devices"] = nil
        let decoded = try JSONDecoder().decode(ServiceSnapshot.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(decoded.devices == nil && decoded.resources == reading && decoded.revision == latest.revision)
        #expect(try JSONDecoder().decode(PhysicalDeviceContent.self, from: PhysicalDeviceContent.notObserved.json()) == .notObserved)
    }

    @Test func launcherOptionsNameDeviceSourcesAndTheDeviceExport() async throws {
        let live = try PreviewOptions.parse(["--observe", "live", "--device-root", "/d", "--capture-format", "devices-json"])
        #expect(live.observe?.deviceRoot?.path == "/d" && live.captureFormat == .devicesJSON)
        // A live source reads the devices; it is built here and never run, so no real device is listed.
        #expect(live.observe?.deviceClient() != nil)
        #expect(try PreviewOptions.parse(["--service", "live", "--capture-format", "devices-json"]).captureFormat == .devicesJSON)
        // A Studio replay reads no devices unless their report is named beside it, and then runs nothing.
        #expect(try PreviewOptions.parse(["--observe-snapshot", "/s.json"]).observe?.deviceClient() == nil)
        #expect(try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--pools-snapshot", "/p.json"]).observe?.deviceClient() == nil)
        let replay = try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--devices-snapshot", fixtureURL("devices-blocked.json").path,
                                               "--destination", "overview"])
        #expect(replay.observe?.devicesSnapshot == fixtureURL("devices-blocked.json") && replay.destination == .overview)
        let replayed = await (try #require(replay.observe?.deviceClient())).observe()
        let blocked = try shown("devices-blocked.json")
        #expect(replayed == blocked)
        let beside = try PreviewOptions.parse(["--observe", "live", "--devices-snapshot", fixtureURL("devices-mixed.json").path])
        let besideLive = await (try #require(beside.observe?.deviceClient())).observe()
        #expect(besideLive.devices.count == 5)
        for bad in [["--capture-format", "devices-json"], ["--fixture", "active", "--capture-format", "devices-json"],
                    ["--observe", "live", "--device-root", "lease"], ["--observe-snapshot", "/s.json", "--devices-snapshot", "devices.json"],
                    ["--observe", "live", "--devices-snapshot", "/d.json", "--device-root", "/d"],
                    ["--observe", "live", "--link", "live", "--capture-format", "devices-json"],
                    ["--observe", "live", "--capture-format", "device-json"]] {
            #expect(throws: (any Error).self, Comment(rawValue: bad.joined(separator: " "))) { try PreviewOptions.parse(bad) }
        }
    }

    @Test func aCaptureExportsTheDeviceRowsTheOverviewShows() async throws {
        let devices = try shown("devices-blocked.json")
        let pools = ResourceRowsContent(try PoolReport.decode(try fixture("pools-full.json")), failure: nil, ageSeconds: nil)
        let reading = ResourceReading(resources: pools, queues: .notObserved)
        func state(_ devices: PhysicalDeviceContent?) -> ConnectionState {
            .connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved, resources: reading, devices: devices))
        }
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let out = root.appendingPathComponent("capture")
        func capture(_ arguments: [String], _ shown: PhysicalDeviceContent?) throws -> Data {
            try NativeCapture.write(try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--capture", out.path] + arguments), service: state(shown))
            return try Data(contentsOf: out)
        }
        let exported = try capture(["--destination", "overview", "--capture-format", "devices-json"], devices)
        let expected = try devices.json()
        #expect(exported == expected)
        #expect(try JSONDecoder().decode(PhysicalDeviceContent.self, from: exported) == devices)
        // Two exports of one state are byte-identical, whichever part of the window is in front.
        let fromQueues = try capture(["--destination", "queues", "--capture-format", "devices-json"], devices)
        let fromCard = try capture(["--capture-format", "devices-json"], devices)
        #expect(fromQueues == exported && fromCard == exported)
        // A source that observes no devices exports that, never an empty list that reads as none.
        let none = try capture(["--capture-format", "devices-json"], nil)
        #expect(try JSONDecoder().decode(PhysicalDeviceContent.self, from: none) == .notObserved)
        // The pools' export is the pools as before, with no device in it.
        let poolsJSON = try capture(["--destination", "overview", "--capture-format", "inspector-json"], devices)
        let poolsExpected = try pools.json()
        #expect(poolsJSON == poolsExpected && !String(decoding: poolsJSON, as: UTF8.self).contains("bench-ipad"))
        // The overview shows the devices beneath the host; a card without a destination is the card as it was.
        let withDevices = try capture(["--destination", "overview"], devices), unobserved = try capture(["--destination", "overview"], nil)
        #expect(withDevices != unobserved && withDevices.count > 10_000 && unobserved.count > 10_000)
        let plain = try capture([], devices), plainWithout = try capture([], nil)
        let queues = try capture(["--destination", "queues"], devices), queuesWithout = try capture(["--destination", "queues"], nil)
        #expect(plain == plainWithout && queues == queuesWithout)
    }

    @Test func deviceRowsRenderEveryStateInEveryLanguage() throws {
        let keys = ["devices.title", "devices.note", "devices.empty", "devices.inventory.fresh", "devices.inventory.stale", "devices.inventory.future",
                    "devices.inventory.not_supplied", "devices.inventory.unavailable", "devices.claims.missing", "devices.claims.unknown",
                    "devices.connection", "devices.developerMode.disabled", "devices.unpaired", "devices.unconfigured",
                    "devices.configuration.unknown", "devices.lastKnown", "devices.claim.held", "devices.claim.unconfirmed", "devices.claim.idle",
                    "devices.claim.unknown", "devices.waiting.none", "devices.waiting.unknown", "devices.ticket.unknown", "devices.count",
                    "devices.waiting"]
            + PhysicalDeviceRows.states.map { "devices.state." + $0 } + PhysicalDeviceRows.locks.map { "devices.lock." + $0 }
            + PhysicalDeviceRows.reasons.map { "devices.reason." + $0 }
        #expect(keys.count == 37 && Set(keys).count == 37)
        #expect(PhysicalDeviceRows.inventories.allSatisfy { keys.contains("devices.inventory." + $0) })
        let counts = ["en": ["1 device", "2 devices"], "es": ["1 dispositivo", "2 dispositivos"], "de": ["1 Gerät", "2 Geräte"],
                      "fr": ["1 appareil", "2 appareils"], "ja": ["デバイス 1 台", "デバイス 2 台"]]
        let blocked = try shown("devices-blocked.json"), mixed = try shown("devices-mixed.json")
        let pools = ResourceRowsContent(try PoolReport.decode(try fixture("pools-full.json")), failure: nil, ageSeconds: nil)
        var base = CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                                  resources: ResourceReading(resources: pools, queues: .notObserved), devices: blocked)))
        var renders: [Data] = []
        for language in languages {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            #expect((1...2).map { ResourceText.count("devices.count", $0, language: language) } == counts[language])
            let one = ResourceText.count("devices.waiting", 1, language: language), two = ResourceText.count("devices.waiting", 2, language: language)
            #expect(one.contains("1") && two.contains("2") && one != two, Comment(rawValue: language))
            // Source text stays verbatim in every language: an alias, a device's name, a run's label.
            let spoken = PhysicalDeviceRows.accessibilityText(blocked.devices[0], language: language)
            #expect(spoken.contains("bench-ipad") && spoken.contains("Bench iPad · iPad Pro 11-inch (M4)"), Comment(rawValue: language))
            #expect(spoken.contains("verify-app.sh orchard-ios --device bench-ipad") && spoken.contains(PhysicalDeviceRows.stateWord("attached", language: language)))
            #expect(spoken.contains(PhysicalDeviceRows.waitText(blocked.devices[0], language: language)) && spoken.contains("2"))
            #expect(PhysicalDeviceRows.facts(mixed.devices[3], language: language).contains("disconnected"))
            let png = try NativeCapture.png(base.showing(.overview), language: language)
            #expect(png.count > 10_000, Comment(rawValue: language))
            renders.append(png)
            Attachment.record(Attachment(png, named: "devices-blocked-\(language).png"))
        }
        #expect(Set(renders).count == 5)
        #expect(PhysicalDeviceRows.accessibilityText(blocked.devices[0]) == "bench-ipad, Bench iPad · iPad Pro 11-inch (M4), Attached, lock state not asked, "
                + "Held by: verify-app.sh orchard-ios --device bench-ipad, 2 runs waiting")
        #expect(ResourceText.count("devices.waiting", 1) == "1 run waiting")

        // Every state is a native state of its own, distinct from the others. Since S-49 the devices hang beneath the Studio's
        // track, under the full fixture's pools, so the capture is tall enough for their rows to be drawn there.
        func png(_ devices: PhysicalDeviceContent?, _ name: String) throws -> Data {
            base.devices = devices
            let data = try NativeCapture.png(base.showing(.overview), size: CaptureSize(width: 1100, height: 1400))
            Attachment.record(Attachment(data, named: name + ".png"))
            return data
        }
        let report = try report("devices-blocked.json")
        let crowded = PhysicalDeviceContent(try DeviceReport.decode(try changed("devices-blocked.json") { object in
            var all = try rows(object, "devices")
            let waiting = try rows(all[0], "waiting")
            all[0]["waiting"] = waiting + waiting.map { ticket in var copy = ticket; copy["label"] = NSNull(); copy["position"] = 9; return copy }
            object["devices"] = all + all.map { row in var copy = row; copy["udid"] = "\(row["udid"] ?? "")-B"; return copy }
        }), failure: nil, ageSeconds: nil)
        let states = [try png(blocked, "devices-blocked"), try png(mixed, "devices-mixed"), try png(try shown("devices-stale.json"), "devices-stale"),
                      try png(try shown("devices-no-lease.json"), "devices-no-lease"),
                      try png(PhysicalDeviceContent(report, failure: "adapterFailed", ageSeconds: 90), "devices-last-known"),
                      try png(.notObserved, "devices-not-observed"),
                      try png(PhysicalDeviceContent(nil, failure: "schemaUnsupported", ageSeconds: nil), "devices-unsupported"),
                      try png(crowded, "devices-capped")]
        #expect(Set(states).count == 8 && states.allSatisfy { $0.count > 10_000 })
        // A capture shows the devices that fit beneath the host card and says how many it left out; a taller
        // host card leaves less room, a card with any device shows the first, and the window's scrolling form shows every row.
        // Since S-36 a row is body text and taller: three of the blocked fixture's four rows fit above the bottom margin. Since S-37
        // the host has no card around it and the devices start 48 points higher, so all four fit again.
        let room = PhysicalDeviceRows.renderHeight(hostLines: 0)
        #expect(PhysicalDeviceRows.fitted(blocked, height: room) == 4 && PhysicalDeviceRows.fitted(mixed, height: room) == 3)
        // Larger text makes every row taller by body text's step, so fewer fit the same room.
        #expect(PhysicalDeviceRows.fitted(mixed, height: room, scale: TypeScale.step(.accessibility5)) == 1)
        #expect(crowded.devices.count == 8 && PhysicalDeviceRows.fitted(crowded, height: room) == 3)
        #expect(PhysicalDeviceRows.fitted(blocked, height: PhysicalDeviceRows.renderHeight(hostLines: 2)) == 3)
        #expect(PhysicalDeviceRows.fitted(blocked, height: PhysicalDeviceRows.renderHeight(hostLines: 6)) == 1)
        let unread = try shown("devices-no-lease.json")
        #expect(PhysicalDeviceRows.fitted(unread, height: room) == 4 && PhysicalDeviceRows.fitted(.notObserved, height: room) == 0)
        #expect(crowded.devices[0].waiting.count == 4 && crowded.devices[0].waiting.count > PhysicalDeviceRows.renderedTicketLimit)
        #expect(PhysicalDeviceRows.renderCost(crowded.devices[0]) > PhysicalDeviceRows.renderCost(blocked.devices[0]))
        // A busy host card (jobs, an age, a second note) is a taller card: the same devices, fewer rows, a different picture.
        var busy = base
        busy.devices = blocked; busy.jobCount = 3; busy.ageSeconds = 4; busy.serviceNotes += ["service.draining"]
        let busyPNG = try NativeCapture.png(busy.showing(.overview))
        Attachment.record(Attachment(busyPNG, named: "devices-busy-host.png"))
        #expect(busyPNG != states[0] && busyPNG.count > 10_000)
        base.devices = crowded
        let renderer = ImageRenderer(content: StudioCard(content: base.showing(.overview), scrolling: true).frame(width: 1100, height: 760))
        renderer.scale = 1
        #expect(try NativeCapture.encode(renderer.nsImage).count > 10_000)
        #expect(PhysicalDeviceRows.tint("attached") != PhysicalDeviceRows.tint("locked") && PhysicalDeviceRows.tint("missing") == PhysicalDeviceRows.tint("unknown"))
    }

    // MARK: A device is a glyph (S-48)

    @Test func eachDeviceStateHasItsOwnGlyphAndKeepsItsWord() throws {
        let mixed = try shown("devices-mixed.json")
        typealias Look = PhysicalDeviceRows.Glyph.Look
        let glyphs = mixed.devices.map(PhysicalDeviceRows.glyph)
        // Attached is lit, locked carries a lock, missing and not connected are dimmed: each with its own word beside it.
        #expect(glyphs.map(\.look) == [Look.lit, .locked, .dimmed, .dimmed, .lit])
        #expect(glyphs.map(\.symbol) == ["ipad", "iphone", "ipad.and.iphone", "iphone", "ipad"])
        #expect(glyphs.map(\.badge) == [nil, "lock.fill", nil, nil, nil])
        #expect(glyphs.map(\.opacity) == [1, 1, PhysicalDeviceRows.dimmedOpacity, PhysicalDeviceRows.dimmedOpacity, 1])
        // The locked phone is held by a confirmed run: its glyph is the held colour. The others are lit, dimmed or plain.
        #expect(glyphs.map(\.role) == [Palette.text, .held, .secondaryText, .secondaryText, .text])
        #expect(mixed.devices.map { PhysicalDeviceRows.stateWord($0.state) } == ["Attached", "Locked", "Missing", "Not connected", "Attached"])
        // Unknown: no lease record and no device list. The unknown symbol, never the dimmed look, which would read as absent but fine.
        let unread = try shown("devices-no-lease.json")
        for device in unread.devices {
            let glyph = PhysicalDeviceRows.glyph(device)
            #expect(glyph == PhysicalDeviceRows.Glyph(look: .unknown, symbol: "questionmark.circle", badge: nil, role: .text, opacity: 1))
            #expect(PhysicalDeviceRows.stateWord(device.state) == "Unknown")
        }
        // A stale list, a kept read and a word this app does not know are unknown too, never lit and never dimmed.
        let stale = try shown("devices-stale.json")
        let kept = PhysicalDeviceContent(try report("devices-mixed.json"), failure: "adapterFailed", ageSeconds: 90)
        let later = PhysicalDeviceContent(try DeviceReport.decode(try changed("devices-mixed.json") { object in
            var all = try rows(object, "devices")
            all[0]["state"] = "tethered"
            object["devices"] = all
        }), failure: nil, ageSeconds: nil)
        for device in stale.devices + kept.devices + [later.devices[0]] {
            let glyph = PhysicalDeviceRows.glyph(device)
            #expect(glyph.look == .unknown && glyph.symbol == PhysicalDeviceRows.unknownSymbol && glyph.opacity == 1 && glyph.role != .secondaryText,
                    Comment(rawValue: device.id + " " + device.state))
        }
        #expect(PhysicalDeviceRows.stateWord(later.devices[0].state) == "tethered")
        // Kept and held: what holds it now is not known, but its lease was read held, so the colour says held under the unknown symbol.
        #expect(kept.devices[1].lease == LeasePresentation.occupied.rawValue && PhysicalDeviceRows.glyph(kept.devices[1]).role == .held)
        // Every look is its own, and each symbol is a real one.
        let looks = Look.allCases.map { look in glyphs.first { $0.look == look } ?? PhysicalDeviceRows.glyph(unread.devices[0]) }
        #expect(Set(looks.map { [$0.look.rawValue, $0.symbol, $0.badge ?? "", "\($0.opacity)"] }).count == 4)
        for symbol in ["ipad", "iphone", "ipad.and.iphone", PhysicalDeviceRows.unknownSymbol, PhysicalDeviceRows.lockSymbol] {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, Comment(rawValue: symbol))
        }
    }

    @Test func aRowDrawsOnlyWhatIsTrueAndPositive() throws {
        let blocked = try shown("devices-blocked.json"), mixed = try shown("devices-mixed.json")
        // A claimed device shows its holder and running time, and its waiters.
        let ipad = blocked.devices[0]
        #expect(PhysicalDeviceRows.claimLine(ipad) == "Held by: verify-app.sh orchard-ios --device bench-ipad" && ipad.holder?.ageSeconds == 540)
        #expect(PhysicalDeviceRows.waitLine(ipad) == "2 runs waiting" && PhysicalDeviceRows.glyph(ipad).role == .held)
        // An unclaimed attached device has no "nobody holds it" and no "nobody waiting" on screen; its glyph is lit, not held.
        let phone = blocked.devices[1]
        #expect(phone.state == "attached" && phone.claim == "idle" && phone.waitingState == "idle")
        #expect(PhysicalDeviceRows.claimLine(phone) == nil && PhysicalDeviceRows.waitLine(phone) == nil)
        #expect(PhysicalDeviceRows.glyph(phone).look == .lit && PhysicalDeviceRows.glyph(phone).role == .text)
        // An unlocked device says nothing about its lock; a locked one says it once, in its word.
        #expect(PhysicalDeviceRows.facts(mixed.devices[0]).isEmpty && PhysicalDeviceRows.facts(mixed.devices[1]).isEmpty)
        // A blocked device keeps its blocker sentences: what is in its way is information.
        #expect(blocked.devices.map { PhysicalDeviceRows.facts($0) }.allSatisfy { $0.hasPrefix("lock state not asked") })
        #expect(PhysicalDeviceRows.facts(blocked.devices[3]).contains("connection: ") && PhysicalDeviceRows.facts(mixed.devices[4]).contains("Developer Mode off"))
        // A missing device with a run waiting for it keeps the wait; a holder nothing confirms keeps its sentence.
        #expect(PhysicalDeviceRows.waitLine(mixed.devices[2]) == "1 run waiting")
        #expect(PhysicalDeviceRows.claimLine(mixed.devices[4]) == "Holder on record, not confirmed: xcodebuild test -destination id=(raw UDID)")
        // No lease record: an unknown claim and unknown waiters, never free and never nobody.
        let unread = try shown("devices-no-lease.json")
        #expect(unread.devices.allSatisfy { PhysicalDeviceRows.claimLine($0) == "Claim unknown" && PhysicalDeviceRows.waitLine($0) == "waiters unknown" })
        #expect(unread.devices.allSatisfy { PhysicalDeviceRows.glyph($0).look == .unknown && PhysicalDeviceRows.glyph($0).role != .held })
        // VoiceOver names device, state and claim, the claim the row leaves out included.
        let spoken = PhysicalDeviceRows.accessibilityText(phone)
        #expect(spoken.hasPrefix(PhysicalDeviceRows.title(phone)) && spoken.contains("Attached") && spoken.contains("Nobody holds it")
                && spoken.contains("nobody waiting"))
        #expect(PhysicalDeviceRows.accessibilityText(mixed.devices[0]) == "bench-ipad, Bench iPad · iPad Pro 11-inch (M4), Attached, Nobody holds it, nobody waiting")
        #expect(PhysicalDeviceRows.accessibilityText(mixed.devices[1]).contains("Locked") && PhysicalDeviceRows.accessibilityText(mixed.devices[1]).contains("Held by: "))
    }

    @Test func theExportAndTheTileDoNotMoveAndTheStateWordsExistInEveryLanguage() throws {
        // `tile(_:)` keeps its values and the export carries no glyph: a picture's drawing is not data.
        let blocked = try shown("devices-blocked.json"), mixed = try shown("devices-mixed.json")
        #expect(blocked.devices.map(PhysicalDeviceContent.tile) == ["occupied", "available", nil, nil])
        #expect(mixed.devices.map(PhysicalDeviceContent.tile) == ["available", "occupied", nil, nil, "unknown"])
        for content in [blocked, mixed] {
            let export = String(decoding: try content.json(), as: UTF8.self)
            for word in ["glyph", "look", "dimmed", "opacity", "badge"] { #expect(!export.contains("\"\(word)\""), Comment(rawValue: word)) }
            let decoded = try JSONDecoder().decode(PhysicalDeviceContent.self, from: try content.json())
            #expect(decoded == content && decoded.devices.map(\.claim) == content.devices.map(\.claim) && decoded.devices.map(\.waiting) == content.devices.map(\.waiting))
        }
        // A device's claim and waiters are its own: no glyph adds to a pool or reads simulator capacity.
        #expect(mixed.devices.allSatisfy { $0.pool == "physical_device" })
        for language in languages {
            let words = PhysicalDeviceRows.states.sorted().map { PhysicalDeviceRows.stateWord($0, language: language) }
            #expect(Set(words).count == 5 && words.allSatisfy { !$0.hasPrefix("devices.") }, Comment(rawValue: language))
            for state in PhysicalDeviceRows.states {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: "devices.state." + state, value: "MISSING", table: nil) != "MISSING")
            }
            // The glyph adds no word: a look's name is the code's, and no catalog holds it.
            for look in PhysicalDeviceRows.Glyph.Look.allCases {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: look.rawValue, value: "MISSING", table: nil) == "MISSING")
            }
            let spoken = PhysicalDeviceRows.accessibilityText(mixed.devices[2], language: language)
            #expect(spoken.contains("spare-ipad") && spoken.contains(PhysicalDeviceRows.stateWord("missing", language: language)), Comment(rawValue: language))
        }
    }

    @Test func aClaimedDevicesGlyphIsDrawnInTheHeldColour() throws {
        // The overview with the blocked fixture's devices, its iPad held, and the same with nobody holding it. Only the glyph and the
        // pools draw the held colour, and the pools are the same in both, so the picture has more of it while the iPad is held.
        // Since S-49 the devices hang beneath the Studio's track, under the pools, in a capture tall enough for their rows.
        let pools = ResourceRowsContent(try PoolReport.decode(try fixture("pools-full.json")), failure: nil, ageSeconds: nil)
        let held = try shown("devices-blocked.json")
        let free = PhysicalDeviceContent(try DeviceReport.decode(try changed("devices-blocked.json") { object in
            var all = try rows(object, "devices")
            all[0]["claim"] = ["state": "idle", "holder": NSNull()] as [String: Any]
            object["devices"] = all
        }), failure: nil, ageSeconds: nil)
        #expect(PhysicalDeviceRows.glyph(free.devices[0]).role == .text)
        func heldPixels(_ devices: PhysicalDeviceContent, _ appearance: CaptureAppearance) throws -> Int {
            let card = CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                                      resources: ResourceReading(resources: pools, queues: .notObserved), devices: devices)))
            let png = try NativeCapture.png(card.showing(.overview), appearance: appearance, size: CaptureSize(width: 1100, height: 1400))
            Attachment.record(Attachment(png, named: "s48-devices-\(devices == held ? "held" : "free")-\(appearance.rawValue).png"))
            let capture = try Capture(png)
            let matches = try capture.matcher(try #require(Palette.held.value(in: appearance)))
            var count = 0
            for y in 0..<capture.height { for x in 0..<capture.width where matches(x, y) { count += 1 } }
            return count
        }
        for appearance in [CaptureAppearance.dark, .light] {
            let withHolder = try heldPixels(held, appearance), without = try heldPixels(free, appearance)
            #expect(withHolder > without, Comment(rawValue: "\(appearance) \(withHolder) \(without)"))
        }
    }

    // MARK: A device glyph moves when it connects (S-62)

    /// The mixed devices with the first one, attached there, in another state.
    private func firstDevice(_ state: String) throws -> Data {
        try changed("devices-mixed.json") { object in
            var all = try rows(object, "devices")
            all[0]["state"] = state
            object["devices"] = all
        }
    }

    @Test func aDeviceThatConnectsFiresOnceAndAttachedToAttachedDoesNot() throws {
        let now = try shown("devices-mixed.json")
        let away = PhysicalDeviceContent(try DeviceReport.decode(try firstDevice("missing")), failure: nil, ageSeconds: nil)
        #expect(now.devices[0].connection == DeviceConnection.attached.rawValue && away.devices[0].connection == DeviceConnection.disconnected.rawValue)
        // Not attached to attached fires once, for that device alone.
        #expect(SymbolMotion.connected(from: away, to: now) == [udids[0]])
        #expect(SymbolMotion.connects(from: away.devices[0], to: now.devices[0]))
        // Attached to attached does not, nor does leaving.
        #expect(SymbolMotion.connected(from: now, to: now).isEmpty && SymbolMotion.connected(from: now, to: away).isEmpty)
        // It fires again only once the device has left and come back.
        #expect(SymbolMotion.connected(from: away, to: now) == [udids[0]])
        // Unavailable is not attached either, and coming back from it fires the same.
        let unavailable = PhysicalDeviceContent(try DeviceReport.decode(try firstDevice("unavailable")), failure: nil, ageSeconds: nil)
        #expect(SymbolMotion.connected(from: unavailable, to: now) == [udids[0]])
        // As a card says it: the device, by its id, among the symbols the reading fires.
        var card = CardContent.service(.connecting)
        card.devices = now
        #expect(SymbolMotion.of(card, devicesBefore: away) == SymbolMotion(active: [], fired: ["device:" + udids[0]]))
    }

    @Test func theFirstReadingAndUnknownToAttachedFireNothing() throws {
        let now = try shown("devices-mixed.json")
        // The first reading after launch: nothing before it, so no change was observed.
        #expect(SymbolMotion.connected(from: nil, to: now).isEmpty)
        // A device whose attachment nothing said before: unknown to attached fires nothing.
        let unknown = PhysicalDeviceContent(try DeviceReport.decode(try firstDevice("unknown")), failure: nil, ageSeconds: nil)
        #expect(unknown.devices[0].connection == DeviceConnection.unknown.rawValue && SymbolMotion.connected(from: unknown, to: now).isEmpty)
        // An earlier read kept after a failed one says nothing current of any device.
        let kept = PhysicalDeviceContent(try report("devices-mixed.json"), failure: "adapterFailed", ageSeconds: 90)
        #expect(SymbolMotion.connected(from: kept, to: now).isEmpty)
        // A device new to the list fires nothing: it was not seen not attached.
        var fewer = now
        fewer.devices.removeFirst()
        #expect(SymbolMotion.connected(from: fewer, to: now).isEmpty)
    }

    @Test func aDevicesPairExportsTheConnectedGlyphWithSortedKeysAndItsStateWordBesideIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("s62-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = directory.appendingPathComponent("devices-before.json"), out = directory.appendingPathComponent("motion.json")
        try firstDevice("missing").write(to: before)
        let replay = ["--observe-snapshot", fixtureURL("studio-full.json").path, "--pools-snapshot", fixtureURL("pools-partial.json").path,
                      "--runner-snapshot", fixtureURL("lockkeeper/mixed.json").path, "--devices-snapshot", fixtureURL("devices-mixed.json").path,
                      "--destination", "overview"]
        let options = try PreviewOptions.parse(replay + ["--capture", out.path, "--capture-format", "motion-json",
                                                         "--motion-from", fixtureURL("pools-partial.json").path, "--devices-before", before.path])
        let host = try #require(options.observe).isolatedService()
        let state = await ServiceConnection(endpoint: host).fetch()
        await host.stopObserving()
        try NativeCapture.write(options, service: state)
        let data = try Data(contentsOf: out)
        Attachment.record(Attachment(data, named: "s62-devices-pair-motion.json"))
        let export = try JSONDecoder().decode(PoolMotion.Export.self, from: data)
        #expect(export.symbols == SymbolMotion(active: [], fired: ["device:" + udids[0]]))
        // Sorted keys, the symbols among them, so two exports of one pair are the same bytes.
        let text = try #require(String(data: data, encoding: .utf8))
        let keys = ["\"admissions\"", "\"drained\"", "\"filled\"", "\"frames\"", "\"point\"", "\"symbols\""].compactMap { text.range(of: $0)?.lowerBound }
        #expect(keys.count == 6 && keys == keys.sorted())
        let active = try #require(text.range(of: "\"active\"")), fired = try #require(text.range(of: "\"fired\""))
        #expect(active.lowerBound < fired.lowerBound)
        // Without a reading before, nothing fires.
        let alone = directory.appendingPathComponent("alone.json")
        try NativeCapture.write(try PreviewOptions.parse(replay + ["--capture", alone.path, "--capture-format", "motion-json",
                                                                   "--motion-from", fixtureURL("pools-partial.json").path]), service: state)
        #expect(try JSONDecoder().decode(PoolMotion.Export.self, from: Data(contentsOf: alone)).symbols == SymbolMotion())
        // The devices before are the motion export's alone.
        #expect(throws: PreviewError.invalidArguments) { try PreviewOptions.parse(replay + ["--capture", "/o.png", "--devices-before", before.path]) }
        // The device that fires stands beside its state word, which says attached.
        let now = try shown("devices-mixed.json")
        #expect(PhysicalDeviceRows.stateWord(now.devices[0].state, language: "en") == PreviewStrings.text("devices.state.attached"))
        // No string is added for the motion.
        for language in languages {
            for key in ["devices.connected", "devices.motion", "symbols.device"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: language + " " + key))
            }
        }
    }
}

// MARK: - One track per physical device (S-123)

/// The board's numbered pool with these slots held, and every other slot of `capacity` free, read now.
private func numbered(held: [String] = [], capacity: Int = 3) -> ResourceRowsContent {
    let slots = (1...capacity).map { "slot-\($0)" }
    let claims = held.map { ResourceRowsContent.Claim(id: $0, lease: "occupied", label: "verify-app.sh studio-" + $0, liveness: "live", ageSeconds: 1_234,
                                                      workload: nil, reason: nil, exclusive: false, processID: nil, runnerPID: nil) }
    let pool = ResourceRowsContent.Pool(id: "numbered", poolClass: "numbered", claimKind: "physical", owner: "build-lease", state: "available",
                                        capacity: capacity, capacityOrigin: "configuration", held: held.count, unknown: 0,
                                        free: capacity - held.count, claims: claims, slots: slots, members: [], waitsRecorded: true, waiting: 0)
    return ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: [pool])
}
@MainActor private func board(_ resources: ResourceRowsContent, _ devices: PhysicalDeviceContent?) -> CardContent {
    CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                   resources: ResourceReading(resources: resources, queues: .notObserved), devices: devices))).showing(.overview)
}
private func machines(_ resources: ResourceRowsContent, _ devices: PhysicalDeviceContent?, waits: Int? = nil, language: String = "en") -> MachineRows {
    MachineRows(resources: resources, devices: devices, host: PreviewStrings.text("Mac Studio", language: language), simulatorWaitCount: waits, language: language)
}

extension PhysicalDeviceTests {
    @Test func aClaimedTabletNamesItsOwnWorkBelowItsHostWhenNoStudioSlotIsHeld() throws {
        let blocked = try shown("devices-blocked.json"), idle = numbered()
        let section = machines(idle, blocked)
        // The Studio's row: one segment per numbered place, none of them held.
        #expect(section.studio.rail == [.empty, .empty, .empty] && section.studio.state == "0 of 3 builds" && section.studio.kind == .studio)
        // The held iPad, beneath its host: its own holder's label and that holder's age, and a held segment of its own.
        let ipad = try #require(section.devices.first)
        #expect(ipad.kind == .device && ipad.id == "device." + udids[0] && ipad.name == "Bench iPad")
        #expect(ipad.state == "verify-app.sh orchard-ios --device bench-ipad" && ipad.elapsed == ResourceText.running(540) && ipad.elapsed == "9 min")
        #expect(ipad.rail == [.active] && ipad.blocker == nil && ipad.symbolRole == .held && ipad.stateRole == .secondaryText)
        #expect(ipad.spoken.hasPrefix("Bench iPad, under Mac Studio: ") && ipad.spoken.contains("verify-app.sh orchard-ios --device bench-ipad"))
        // With a Studio slot held, the iPad still says only its own work and its own age, never the slot's.
        let busy = machines(numbered(held: ["slot-1"]), blocked)
        #expect(busy.devices.first?.state == ipad.state && busy.devices.first?.elapsed == ipad.elapsed && busy.studio.rail == [.active, .empty, .empty])
        #expect(!busy.devices.contains { ($0.state ?? "").contains("studio-slot") || $0.elapsed == ResourceText.running(1_234) })
        // The other devices carry no work and no age: none of them is held.
        #expect(section.devices.dropFirst().allSatisfy { $0.elapsed == nil && $0.rail != [.active] })
        // A holder with no label leaves the work unnamed: the claim stands, and nothing is borrowed to name it.
        let unlabelled = PhysicalDeviceContent(try DeviceReport.decode(try changed("devices-blocked.json") { object in
            var all = try rows(object, "devices")
            var claim = try #require(all[0]["claim"] as? [String: Any]), holder = try #require(claim["holder"] as? [String: Any])
            holder["label"] = NSNull(); claim["holder"] = holder; all[0]["claim"] = claim
            object["devices"] = all
        }), failure: nil, ageSeconds: nil)
        let unnamed = try #require(machines(numbered(held: ["slot-1"]), unlabelled).devices.first)
        #expect(unnamed.state == "Work not named" && unnamed.rail == [.active] && unnamed.elapsed == "9 min" && unnamed.name == "Bench iPad")
        // In the picture: no held tile above, and the iPad's held rail in the machines column, below the places.
        for appearance in [CaptureAppearance.dark, .light] {
            let png = try NativeCapture.png(board(idle, blocked), appearance: appearance, size: CaptureSize(width: 1024, height: 768))
            Attachment.record(Attachment(png, named: "s123-claimed-tablet-no-slot-\(appearance.rawValue).png"))
            let capture = try Capture(png), held = try #require(Palette.held.value(in: appearance))
            #expect(try capture.tiles(held).isEmpty, Comment(rawValue: "\(appearance): no numbered place is held"))
            let column = Int(CardLayout.margin + CardLayout(size: CaptureSize(width: 1024, height: 768).size).hostColumn + CardLayout.gap)
            let rails = try capture.patches(held).filter { (5...9).contains($0.high) && $0.wide > 60 && $0.left > column }
            #expect(rails.count == 1, Comment(rawValue: "\(appearance): \(rails.map { "\($0.left),\($0.top) \($0.wide)x\($0.high)" })"))
        }
    }

    @Test func twoDevicesWithOneNameKeepDistinctStableShortLabelsInAnyOrder() throws {
        func renamed(reversed: Bool) throws -> PhysicalDeviceContent {
            PhysicalDeviceContent(try DeviceReport.decode(try changed("devices-mixed.json") { object in
                var all = try rows(object, "devices")
                var described = try #require(all[4]["device"] as? [String: Any])
                described["name"] = "Bench iPad"; all[4]["device"] = described
                object["devices"] = reversed ? Array(all.reversed()) : all
            }), failure: nil, ageSeconds: nil)
        }
        let listed = try renamed(reversed: false), backwards = try renamed(reversed: true)
        let names = MachineRows.names(listed.devices), again = MachineRows.names(backwards.devices)
        #expect(names[udids[0]] == "Bench iPad · 0001" && names[udids[4]] == "Bench iPad · 0005", Comment(rawValue: "\(names)"))
        // The same device is called the same whatever order the list gives; a name nobody shares stays as it is.
        #expect(names == again && names[udids[1]] == "Bench iPhone" && names[udids[2]] == "spare-ipad" && names[udids[3]] == "Old iPhone")
        #expect(Set(names.values).count == listed.devices.count)
        // The rows follow the list's order and keep their names and ids.
        let listedRows = machines(numbered(), listed).devices, back = machines(numbered(), backwards).devices
        #expect(listedRows.map(\.name) == listed.devices.compactMap { names[$0.id] } && back.reversed().map(\.id) == listedRows.map(\.id))
        #expect(back.reversed().map(\.name) == listedRows.map(\.name))
        // Two UDIDs that end alike are told apart by as much of their ends as it takes.
        let twins = [listed.devices[0], listed.devices[4]].enumerated().map { index, device in
            PhysicalDeviceContent.Device(id: ["AAAA-1234", "BBBB-1234"][index], aliases: [], configured: true, pool: device.pool, state: device.state,
                                         connection: device.connection, readiness: device.readiness, lock: device.lock, name: "Tablet", model: nil,
                                         osVersion: nil, connectionState: nil, transport: nil, developerMode: nil, lastKnownState: nil,
                                         lastKnownAgeSeconds: nil, claim: device.claim, lease: device.lease, holder: nil, waitingState: "idle", waiting: [])
        }
        let told = MachineRows.names(twins)
        #expect(told["AAAA-1234"] == "Tablet · A-1234" && told["BBBB-1234"] == "Tablet · B-1234", Comment(rawValue: "\(told)"))
        for appearance in [CaptureAppearance.dark, .light] {
            let png = try NativeCapture.png(board(numbered(held: ["slot-2"]), listed), appearance: appearance, size: CaptureSize(width: 1024, height: 768))
            Attachment.record(Attachment(png, named: "s123-same-name-\(appearance.rawValue).png"))
            #expect(png.count > 10_000)
        }
    }

    @Test func aLockedDetachedOrOldListedHeldDeviceKeepsItsClaimAndBlocker() throws {
        // Locked and held: the lock is said first, and the holder's own label and age stay.
        let mixed = try shown("devices-mixed.json")
        let phone = machines(numbered(), mixed).devices[1]
        #expect(phone.blocker == "Locked" && phone.blockerRole == .attention && phone.badge == PhysicalDeviceRows.lockSymbol)
        #expect(phone.state == "verify-app.sh tidepool --device bench-phone" && phone.rail == [.active] && phone.elapsed == "95 s")
        // Detached and held: missing, or not connected, keeps the claim beside the word.
        for (state, word) in [("missing", "Missing"), ("unavailable", "Not connected")] {
            let detached = PhysicalDeviceContent(try DeviceReport.decode(try changed("devices-blocked.json") { object in
                var all = try rows(object, "devices")
                all[0]["state"] = state
                object["devices"] = all
            }), failure: nil, ageSeconds: nil)
            let row = machines(numbered(), detached).devices[0]
            #expect(row.blocker == word && row.state == "verify-app.sh orchard-ios --device bench-ipad" && row.rail == [.active] && row.elapsed == "9 min",
                    Comment(rawValue: state))
            #expect(row.symbolOpacity == PhysicalDeviceRows.dimmedOpacity && row.symbolRole == .held, Comment(rawValue: state))
        }
        // An old device list never erases a current claim: the connection is unknown, and the claim, its label and age stand.
        let stale = try shown("devices-stale.json")
        let old = machines(numbered(), stale)
        #expect(stale.inventory == "stale" && stale.devices[0].state == "unknown")
        #expect(old.devices[0].state == "verify-app.sh orchard-ios --device bench-ipad" && old.devices[0].rail == [.active] && old.devices[0].elapsed == "9 min")
        #expect(old.devices[0].blocker == nil && old.devices[0].symbol == PhysicalDeviceRows.unknownSymbol)
        // The old list is said once, under the devices, in the attention role; the idle devices are not "Available", which only a current list says.
        #expect(old.notes.map(\.text) == [ResourceText.named("devices.inventory.stale", ResourceText.age(300), language: "en")] && old.notes.allSatisfy(\.warning))
        #expect(old.devices.dropFirst().allSatisfy { $0.state == nil && $0.rail == [.empty] })
        // A claim never says a test ran: no row of any fixture reads as passed, tested or landed.
        for row in old.devices + machines(numbered(), mixed).devices {
            for word in ["pass", "test ran", "landed", "verified"] { #expect(!(row.state ?? "").lowercased().contains(word) && !row.spoken.lowercased().contains(word)) }
        }
        for appearance in [CaptureAppearance.dark, .light] {
            for (name, devices) in [("locked", mixed), ("stale", stale)] {
                let png = try NativeCapture.png(board(numbered(), devices), appearance: appearance, size: CaptureSize(width: 1024, height: 768))
                Attachment.record(Attachment(png, named: "s123-\(name)-held-\(appearance.rawValue).png"))
                #expect(png.count > 10_000)
            }
        }
    }

    @Test func anAvailableDeviceAMissingClaimFeedAndAnUnconfirmedOwnerLookDifferent() throws {
        let mixed = machines(numbered(), try shown("devices-mixed.json"))
        let available = mixed.devices[0], unconfirmed = mixed.devices[4]
        let missing = machines(numbered(), try shown("devices-no-lease.json")).devices[0]
        #expect(available.rail == [.empty] && available.state == "Available" && available.stateRole == .secondaryText)
        #expect(missing.rail == [.unknown] && missing.state == "No claim record" && missing.stateRole == .attention && missing.elapsed == nil)
        #expect(unconfirmed.rail == [.unconfirmed] && unconfirmed.state == "xcodebuild test -destination id=(raw UDID) · not confirmed"
                && unconfirmed.stateRole == .unconfirmed && unconfirmed.elapsed == ResourceText.running(4_000))
        // Each of the three by its segment, its words and its role.
        for one in [available, missing, unconfirmed] {
            for other in [available, missing, unconfirmed] where one.id != other.id || one.state != other.state {
                #expect(one.rail != other.rail && one.state != other.state && one.stateRole != other.stateRole)
            }
        }
        // A claim the record leaves unknown for one device is not the feed's absence.
        let kept = machines(numbered(), PhysicalDeviceContent(try report("devices-mixed.json"), failure: "adapterFailed", ageSeconds: 90))
        #expect(kept.devices[0].rail == [.unknown] && kept.devices[0].state == "Claim unknown" && kept.devices[0].stateRole == .secondaryText)
        // The held phone of a kept read stays held, drawn fading as its source ages, and the heading names it last known.
        #expect(kept.devices[1].rail == [.active] && kept.notes.isEmpty)
        // S-34's advice still takes the place of "Available" on the one idle attached device, with its symbol, and nowhere else.
        let advised = machines(numbered(), try shown("devices-mixed.json"), waits: 2)
        let mark = try #require(PhysicalDeviceRows.wasteMark(try shown("devices-mixed.json").devices[0], simulatorWaitCount: 2))
        #expect(advised.devices[0].state == mark.words && advised.devices[0].stateRole == .waste && advised.devices[0].stateSymbol == ResourceRows.wasteSymbol)
        #expect(advised.devices.dropFirst().allSatisfy { $0.stateSymbol == nil } && mixed.devices.allSatisfy { $0.stateSymbol == nil })
        #expect(advised.devices[0].spoken.contains(mark.words))
        for appearance in [CaptureAppearance.dark, .light] {
            for (name, devices) in [("no-lease", try shown("devices-no-lease.json")), ("mixed", try shown("devices-mixed.json"))] {
                let png = try NativeCapture.png(board(numbered(held: ["slot-1"]), devices), appearance: appearance, size: CaptureSize(width: 1024, height: 768))
                Attachment.record(Attachment(png, named: "s123-\(name)-\(appearance.rawValue).png"))
                #expect(png.count > 10_000)
            }
        }
    }

    @Test func theBoardsDeviceWordsAndSpokenLabelsExistInEveryLanguage() throws {
        let blocked = try shown("devices-blocked.json")
        var seen: [String: Set<String>] = [:]
        for language in languages {
            for key in MachineRows.keys {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key && key.hasPrefix("board.device."), Comment(rawValue: "\(language) \(key)"))
                seen[key, default: []].insert(value)
            }
            // The plural forms: a different sentence for one and for two, each with its figure.
            let one = MachineRows.more(1, language: language), two = MachineRows.more(2, language: language)
            #expect(one.contains("1") && two.contains("2") && one != two, Comment(rawValue: language))
            let section = machines(numbered(held: ["slot-1"], capacity: 1), blocked, language: language)
            let host = PreviewStrings.text("Mac Studio", language: language)
            #expect(section.studio.state?.contains("1") == true && section.studio.spoken.hasPrefix(host), Comment(rawValue: language))
            // A device is spoken by its name, under its host, then in full: its state, its claim and its waiters.
            let ipad = section.devices[0]
            #expect(ipad.spoken.contains("Bench iPad") && ipad.spoken.contains(host)
                    && ipad.spoken.contains(PhysicalDeviceRows.accessibilityText(blocked.devices[0], language: language)), Comment(rawValue: language))
            #expect(ipad.spoken.contains(PhysicalDeviceRows.waitText(blocked.devices[0], language: language)), Comment(rawValue: language))
        }
        // Words are translated; the two formats that hold only source text and figures may read alike.
        for key in MachineRows.keys where key != MachineRows.duplicateKey && !MachineRows.pluralKeys.contains(key) {
            #expect((seen[key]?.count ?? 0) > 1, Comment(rawValue: key))
        }
        #expect(MachineRows.pluralKeys.isSubset(of: Set(MachineRows.keys)))
        let builds = { (language: String, held: Int, capacity: Int) in
            String(format: PreviewStrings.text(MachineRows.buildsKey, language: language), locale: Locale(identifier: language), held, capacity)
        }
        #expect(builds("en", 1, 1) == "1 of 1 build" && builds("en", 2, 6) == "2 of 6 builds")
        #expect(builds("es", 1, 1) == "1 de 1 compilación" && builds("de", 2, 6) == "2 von 6 Builds" && builds("fr", 0, 1) == "0 sur 1 build")
        #expect(builds("ja", 2, 6) == "6 件中 2 件のビルド")
        #expect(MachineRows.more(1) == "1 more device not shown" && MachineRows.more(3) == "3 more devices not shown")
    }
}
