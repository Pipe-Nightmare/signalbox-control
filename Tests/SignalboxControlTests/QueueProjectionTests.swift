import AppKit
import CryptoKit
import Foundation
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxControl

// S-04: every configured pool and wait has an owner. The pool and Studio fixtures are the real
// adapter's own output over a synthetic lease root; the queue fixture is written to the queue-owner
// contract with invented repositories. Nothing here reads a real lease, gate or queue.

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
private struct BatchClock: PresentationClock {
    let seconds: Double
    func now() -> Date { Date(timeIntervalSince1970: seconds) }
}
private struct IdleStudio: StudioObserving { func observe() async -> StudioState { .notObserved } }
private struct FixedResources: ResourceObserving {
    let reading: ResourceReading
    func observe() async -> ResourceReading { reading }
}

private let machineID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
private let bootID = UUID(uuidString: "99999999-2222-3333-4444-555555555555")!
private let languages = ["en", "es", "de", "fr", "ja"]

// MARK: - Fixtures

private func fixtureURL(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/" + name)
}
private func fixture(_ name: String) throws -> Data { try Data(contentsOf: fixtureURL(name)) }
private func pools(_ name: String = "pools-full.json") throws -> PoolReport { try PoolReport.decode(try fixture(name)) }
private func runner() -> RunnerObservation { RunnerObservation.read(fixtureURL("lockkeeper/mixed.json")) }
/// One fixture with one change made to its JSON, as the report might next say it.
private func changed(_ name: String, _ change: (inout [String: Any]) throws -> Void) throws -> Data {
    var object = try #require(JSONSerialization.jsonObject(with: try fixture(name)) as? [String: Any])
    try change(&object)
    return try JSONSerialization.data(withJSONObject: object)
}
private func rows(_ object: [String: Any], _ key: String) throws -> [[String: Any]] { try #require(object[key] as? [[String: Any]]) }
private func content(_ report: PoolReport) -> ResourceRowsContent { ResourceRowsContent(report, failure: nil, ageSeconds: nil) }
/// A pool's tiles, as the words of their states and as the ids they are keyed by.
private func states(_ pool: ResourceRowsContent.Pool) -> [String] { ResourceRowsContent.places(pool).map(\.state.rawValue) }
private func placeIDs(_ pool: ResourceRowsContent.Pool) -> [String] { ResourceRowsContent.places(pool).map(\.id) }
private let buildSlots = (1...6).map { "slot-\($0)" }
private func queues(_ pools: PoolReport?, _ report: RunnerObservation?) -> QueuesContent {
    QueuesContent(pools: pools, poolFailure: pools == nil ? "notObserved" : nil, poolAgeSeconds: nil,
                  runners: report.map { [$0] } ?? [])
}
private func client(pools: Script?, clock: TickingClock = TickingClock()) -> ResourceObservationClient {
    let config = ResourceObservationConfig(adapter: URL(fileURLWithPath: "/adapter.py"))
    return ResourceObservationClient(config: config, pools: pools, clock: FixedWall(), monotonic: clock)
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
private func ownStart() throws -> String {
    let process = Process(); let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/ps"); process.arguments = ["-axo", "pid=,lstart="]
    process.environment = ["LC_ALL": "C"]; process.standardOutput = pipe
    try process.run(); let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
    let pid = String(ProcessInfo.processInfo.processIdentifier)
    let line = try #require(String(decoding: data, as: UTF8.self).split(separator: "\n").first { $0.split(separator: " ").first.map(String.init) == pid })
    return line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)
}
private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("control-pools-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root.resolvingSymlinksInPath()
}
private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: false, encoding: .utf8)
}

// MARK: - Matching the overview (S-38)

/// What the overview replay passes the launcher, less its capture, with another destination in front.
private func replayArguments(_ destination: String) -> [String] {
    ["--observe-snapshot", fixtureURL("studio-full.json").path, "--pools-snapshot", fixtureURL("pools-full.json").path,
     "--runner-snapshot", fixtureURL("lockkeeper/mixed.json").path, "--devices-snapshot", fixtureURL("devices-mixed.json").path,
     "--destination", destination]
}
/// The card the launcher captures of that replay, read through the isolated service it builds.
@MainActor private func replayedCard(_ destination: String) async throws -> CardContent {
    let options = try PreviewOptions.parse(replayArguments(destination))
    let host = try #require(options.observe).isolatedService()
    let state = await ServiceConnection(endpoint: host).fetch()
    await host.stopObserving()
    guard case .connected = state else { throw PreviewError.renderingFailed }
    return CardContent.service(state).showing(options.destination)
}
/// The system orange, green and blue as an appearance draws them: the colours the two views wrote in before S-38.
private func systemColours(_ appearance: CaptureAppearance) throws -> [String: Palette.Value] {
    var found: [String: Palette.Value] = [:]
    try #require(NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance {
        for (name, colour) in [("orange", NSColor.systemOrange), ("green", NSColor.systemGreen), ("blue", NSColor.systemBlue)] {
            if let srgb = colour.usingColorSpace(.sRGB) {
                found[name] = Palette.Value(red: Double(srgb.redComponent), green: Double(srgb.greenComponent), blue: Double(srgb.blueComponent))
            }
        }
    }
    try #require(found.count == 3)
    return found
}
/// How many pixels of a capture are each system colour, within one step: none is the answer wanted.
private func systemPixels(_ capture: Capture, _ appearance: CaptureAppearance) throws -> [String: Int] {
    var counts: [String: Int] = [:]
    for (name, colour) in try systemColours(appearance) {
        let matches = try capture.matcher(colour)
        var count = 0
        for y in 0..<capture.height { for x in 0..<capture.width where matches(x, y) { count += 1 } }
        if count > 0 { counts[name] = count }
    }
    return counts
}

@Suite(.serialized) @MainActor struct QueueProjectionTests {
    // MARK: Configured pools

    @Test func everyConfiguredPoolAppearsWithItsOwnerOrUnknown() throws {
        let shown = content(try pools())
        #expect(shown.state == "observed" && shown.reason == nil && !shown.lastKnown && shown.ageSeconds == nil)
        #expect(shown.pools.map(\.id) == ["numbered", "gate", "ui", "interactive", "render", "gate-render", "ui-gate-macos", "ui-gate-ios"])
        #expect(shown.pools.map(\.poolClass) == ["numbered", "reserved", "reserved", "reserved", "allowance", "allowance", "reserved", "shared"])
        #expect(shown.pools.map { $0.owner ?? "unknown" } == Array(repeating: "build-lease.sh", count: 6) + ["ui-test-gate.sh", "ui-test-gate.sh"])
        // Capacity is what each owner's configuration says, with where it came from.
        #expect(shown.pools.map(\.capacity) == [6, 2, 1, 1, 1, 1, 1, 6])
        #expect(shown.pools.map(\.capacityOrigin) == ["configuration", "configuration", "owner_fixed", "owner_fixed", "owner_default",
                                                      "owner_default", "owner_fixed", "follows_build_lease"])
        // The build cap is the numbered pool alone: the reserved places beside it are never added.
        #expect(shown.buildCap == 6)
        #expect(shown.pools.filter { $0.claimKind == "physical" && $0.poolClass != "numbered" }.compactMap(\.capacity).reduce(0, +) == 11)
        #expect(ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: []).buildCap == nil)

        // Every place a full pool holds names its holder, verbatim, and no place is drawn free.
        let numbered = shown.pools[0]
        #expect(numbered.claims.map(\.id) == (1...6).map { "slot-\($0)" })
        #expect(numbered.claims.map(\.label) == ["verify-app.sh orchard-ios S-12", "S-140", "verify-app.sh lantern-mac (render)",
                                                 "canary:slice/s07-tide-table", "verify-app.sh harbour-ios (simulator reserved)", "coverage sweep"])
        #expect(numbered.claims.allSatisfy { $0.lease == "occupied" && $0.liveness == "live" && $0.processID != nil && $0.ageSeconds != nil })
        #expect(numbered.claims[2].workload == "render" && numbered.claims[5].reason == "coverage")
        #expect(numbered.held == 6 && numbered.free == 0 && numbered.waiting == 5 && numbered.waitsRecorded)
        #expect(states(numbered) == Array(repeating: "held", count: 6) && placeIDs(numbered) == buildSlots)
        #expect(ResourceRows.summary(numbered) == "6 of 6 held · 0 free · 5 waiting")
        // Every claim is a tile, once, in the owner's order (S-27), headed by its label's project or the label whole (S-47): no
        // list of claims stands beside them.
        #expect(SlotTile.contents(numbered).map(\.id) == numbered.claims.map(\.id)
                && SlotTile.contents(numbered).map(\.title) == numbered.claims.map { $0.label.map { WorkLabel($0).heading } })
        let gate = shown.pools[1]
        #expect(gate.claims.map(\.label) == ["verify-app.sh orchard-merge-queue-runner", "verify-app.sh lantern-merge-queue-runner"])
        #expect(gate.claims.allSatisfy { $0.runnerPID != nil && $0.id == "slot-gate-\($0.runnerPID ?? 0)" })
        #expect(ResourceRows.summary(gate) == "2 of 2 held · 0 free · 1 waiting")
        #expect(shown.pools[2].claims.map(\.label) == ["verify-app.sh harbour-ios --ui"])
        #expect(shown.pools[3].claims.map(\.label) == ["Signalbox preview"])
        // A pool whose owner keeps no waiter records says so: its waiters are unknown, not none.
        #expect(shown.pools[2].waiting == nil && !shown.pools[2].waitsRecorded)
        #expect(ResourceRows.summary(shown.pools[2]) == "1 of 1 held · 0 free · waiters not recorded")

        // An allowance is a limit over places already counted elsewhere: members, never claims or tiles.
        let render = shown.pools[4], gateRender = shown.pools[5]
        #expect(render.claimKind == "logicalReservation" && gateRender.claimKind == "logicalReservation")
        #expect(render.claims.isEmpty && render.members == ["slot-3"] && ResourceRowsContent.places(render).isEmpty)
        #expect(gateRender.members == [gate.claims[1].id] && gateRender.claims.isEmpty)
        #expect(ResourceRows.summary(render) == "1 of 1 in use · 1 waiting")
        #expect(ResourceRows.summary(gateRender) == "1 of 1 in use · waiters not recorded")
        #expect(shown.pools.filter { $0.claimKind == "physical" }.map(\.id) == ["numbered", "gate", "ui", "interactive", "ui-gate-macos", "ui-gate-ios"])

        // The UI gate: one exclusive desktop claim, and a simulator claim whose process is gone is
        // unknown and still holds its place. It is never idle and never free.
        #expect(shown.pools[6].claims.map(\.label) == ["Signalbox fixture capture"] && shown.pools[6].claims[0].lease == "occupied")
        let simulators = shown.pools[7]
        #expect(simulators.claims.map(\.lease) == Array(repeating: "occupied", count: 5) + ["unknown"])
        #expect(simulators.claims[5].label == "verify-app.sh ghost" && simulators.claims[5].liveness == "absent")
        #expect(simulators.held == 5 && simulators.unknown == 1 && simulators.free == 0)
        #expect(states(simulators) == Array(repeating: "held", count: 5) + ["unconfirmed"])
        #expect(ResourceRows.summary(simulators) == "5 of 6 held · 0 free · 1 claim unknown · waiters not recorded")
        #expect(ResourceRows.accessibilityText(simulators).hasPrefix("Simulator UI gate, Shared, 5 of 6 held"))
        #expect(ResourceRows.statusLine(shown) == nil)

        // The numbered pool agrees with the Studio observation of the same root: same cap, same holders.
        let studio = try #require(JSONSerialization.jsonObject(with: try fixture("studio-full.json")) as? [String: Any])
        let lease = try #require(studio["build_lease"] as? [String: Any])
        let held = try rows(lease, "resources").filter { $0["pool"] as? String == "numbered" && $0["state"] as? String == "held" }
        #expect(lease["configured_capacity"] as? Int == shown.buildCap)
        #expect(held.compactMap { $0["label"] as? String } == numbered.claims.compactMap(\.label))

        // An idle place is no claim, and a free place is drawn only from the owner's own count.
        let roomy = content(try PoolReport.decode(try changed("pools-partial.json") { object in
            var all = try rows(object, "pools")
            all[4]["members"] = [String](); all[4]["held"] = 0; all[4]["free"] = 1
            object["pools"] = all
        }))
        // An allowance nobody uses still has no place of its own to draw as free.
        #expect(roomy.pools[4].free == 1 && ResourceRowsContent.places(roomy.pools[4]).isEmpty)
        #expect(ResourceRows.summary(roomy.pools[4]) == "None of 1 in use · 1 waiting")
        #expect(roomy.pools[0].claims.map(\.id) == ["slot-1", "slot-2", "slot-3", "slot-4", "slot-6"])
        #expect(states(roomy.pools[0]).filter { $0 == "free" }.count == roomy.pools[0].free)
        #expect(ResourceRows.summary(roomy.pools[0]) == "5 of 6 held · 1 free · 5 waiting")
        // A pool or a word this app has no name for is shown as its owner wrote it.
        #expect(ResourceText.pool("numbered") == "Build slots" && ResourceText.pool("slot-farm") == "slot-farm")
        #expect(ResourceText.poolClass("reserved") == "Reserved" && ResourceText.poolClass("borrowed") == "borrowed")
        #expect(ResourceText.origin("environment") == "from an override" && ResourceText.origin("guessed") == "guessed")
        #expect([0, 119, 120, 7_199, 7_200, 172_799, 172_800, -5].map { ResourceText.age($0) } ==
                ["0 s", "119 s", "2 min", "119 min", "2 h", "47 h", "2 d", "0 s"])
    }

    @Test func anUnavailableSourceHasNoFreeTiles() async throws {
        // The owner's records could not be read: every pool is unknown and offers nothing.
        let unreadable = content(try pools("pools-unavailable.json"))
        #expect(unreadable.pools.count == 8 && unreadable.pools.allSatisfy { $0.state == "unknown" && $0.free == nil && $0.waiting == nil })
        #expect(unreadable.pools.allSatisfy { ResourceRowsContent.places($0).isEmpty })
        #expect(unreadable.buildCap == nil && unreadable.pools[0].capacityOrigin == "unknown")
        #expect(ResourceRows.summary(unreadable.pools[0]) == "Unknown. No free place is shown.")
        // An unread allowance states no use either.
        #expect(ResourceRows.summary(unreadable.pools[4]) == "Unknown. No free place is shown.")
        #expect(ResourceRows.summary(unreadable.pools[5]) == "Unknown. No free place is shown. · waiters not recorded")

        // Nothing was ever read: no pools at all, and the reason is said.
        let failing = client(pools: Script([.failure(Refused())]))
        let never = await failing.observe().resources
        #expect(never.state == "unknown" && never.reason == "adapterFailed" && !never.lastKnown && never.pools.isEmpty)
        #expect(ResourceRows.statusLine(never) == "The pool report could not be read.")
        #expect(ResourceRows.statusLine(.notObserved) == "No pool source is observed.")
        let unobserved = await client(pools: nil).observe()
        #expect(unobserved.resources == .notObserved && unobserved.queues.resourceReason == "notObserved")

        // A good read, then a failed one: the last report is kept as last known, never as current,
        // so every free place and every empty tile goes with it.
        let roomy = try fixture("pools-partial.json")
        let wrongKind = try changed("pools-full.json") { $0["kind"] = "studio_observation" }
        let wrongVersion = try changed("pools-full.json") { $0["schema_version"] = 2 }
        let wrongAPI = try changed("pools-full.json") { $0["api"] = "configured-pool-snapshot-v2" }
        let clock = TickingClock()
        let script = Script([.success(roomy), .failure(Refused()), .success(wrongKind), .success(wrongVersion), .success(wrongAPI),
                             .success(Data("not json".utf8)), .success(roomy)])
        let reader = client(pools: script, clock: clock)
        let first = await reader.observe().resources
        #expect(first.state == "observed" && first.pools[0].free == 1 && states(first.pools[0]) == ["held", "held", "held", "held", "free", "held"])
        clock.advance(seconds: 90)
        let kept = await reader.observe()
        #expect(kept.resources.state == "unknown" && kept.resources.reason == "adapterFailed" && kept.resources.lastKnown)
        #expect(kept.resources.ageSeconds == 90 && kept.resources.pools.count == 8)
        #expect(kept.resources.pools.allSatisfy { $0.state == "unknown" && $0.free == nil && $0.waiting == nil })
        #expect(kept.resources.pools.allSatisfy { !states($0).contains("free") })
        // The released slot keeps its position, unread: what was free a read ago is not free now.
        #expect(states(kept.resources.pools[0]) == ["held", "held", "held", "held", "unread", "held"] && placeIDs(kept.resources.pools[0]) == buildSlots)
        #expect(ResourceRows.statusLine(kept.resources) == "Last read 90 s ago. Nothing shown here is current.")
        #expect(kept.queues.resourceState == "unknown" && kept.queues.resourceLastKnown && kept.queues.resourceAgeSeconds == 90)
        // A waiting ticket kept from the last read is that much older, and still not current.
        #expect(kept.queues.waits.count == 6 && kept.queues.waits[0].ageSeconds == 30 + 90)
        clock.advance(seconds: 30)
        for _ in 0..<3 {
            let unsupported = await reader.observe().resources
            #expect(unsupported.reason == "schemaUnsupported" && unsupported.lastKnown && unsupported.ageSeconds == 120)
            #expect(ResourceRows.statusLine(unsupported) == "Last read 2 min ago. Nothing shown here is current.")
        }
        #expect(await reader.observe().resources.reason == "adapterFailed")
        // The next good read is current again.
        let healed = await reader.observe().resources
        #expect(healed.state == "observed" && !healed.lastKnown && healed.ageSeconds == nil && healed.pools[0].free == 1)
        #expect(script.calls.count == 7 && script.responses.isEmpty)
        // An unsupported report with nothing before it has a reason and no pools.
        let onlyUnsupported = await client(pools: Script([.success(wrongKind)])).observe().resources
        #expect(onlyUnsupported.reason == "schemaUnsupported" && onlyUnsupported.pools.isEmpty && !onlyUnsupported.lastKnown)
        #expect(ResourceRows.statusLine(onlyUnsupported) == "The pool report is a version this app does not read.")

        // A readable pool whose capacity is not known offers no free place even if a count is sent.
        let uncapped = content(try PoolReport.decode(try changed("pools-full.json") { object in
            var all = try rows(object, "pools")
            var capacity = try #require(all[0]["capacity"] as? [String: Any])
            capacity["value"] = NSNull(); capacity["origin"] = "unknown"
            all[0]["capacity"] = capacity; all[0]["free"] = 3; all[4]["capacity"] = capacity
            object["pools"] = all
        }))
        #expect(uncapped.pools[0].state == "available" && uncapped.pools[0].free == nil && uncapped.buildCap == nil)
        #expect(states(uncapped.pools[0]) == Array(repeating: "held", count: 6))
        #expect(ResourceRows.summary(uncapped.pools[0]) == "Capacity unknown · 5 waiting")
        #expect(ResourceRows.summary(uncapped.pools[4]) == "Capacity unknown · 1 waiting")
        // A slot with no readable holder is still a claim, shown as unknown.
        let holderless = content(try PoolReport.decode(try changed("pools-full.json") { object in
            var all = try rows(object, "pools")
            var slots = try rows(all[0], "slots")
            slots[0]["state"] = "unknown"; slots[0]["holder"] = NSNull()
            all[0]["slots"] = slots
            object["pools"] = all
        }))
        #expect(holderless.pools[0].claims[0].lease == "unknown" && holderless.pools[0].claims[0].label == nil)
        #expect(holderless.pools[0].claims[0].exclusive == false && holderless.pools[0].claims.count == 6)
    }

    // MARK: Headline (S-28)

    @Test func oneLargeFigureSaysHowFullTheBuildSlotsAre() async throws {
        typealias Headline = ResourceRowsContent.Headline
        typealias Words = ResourceRows.HeadlineWords
        func figure(_ occupied: Int, _ capacity: Int, unconfirmed: Int = 0) -> Headline {
            Headline(state: .current, occupied: occupied, capacity: capacity, unconfirmed: unconfirmed, ageSeconds: nil, reason: nil)
        }
        func unknown(_ reason: String) -> Headline {
            Headline(state: .unknown, occupied: nil, capacity: nil, unconfirmed: nil, ageSeconds: nil, reason: reason)
        }
        /// The numbered pool of a fixture, changed, with the other pools as they were.
        func numbered(_ name: String, _ change: (inout [String: Any]) throws -> Void) throws -> ResourceRowsContent {
            content(try PoolReport.decode(try changed(name) { object in
                var all = try rows(object, "pools")
                try change(&all[0])
                object["pools"] = all
            }))
        }
        /// A fixture with nothing held in any pool but the numbered one, and no allowance in use.
        func reservedEmptied(_ name: String) throws -> ResourceRowsContent {
            content(try PoolReport.decode(try changed(name) { object in
                var all = try rows(object, "pools")
                for index in [1, 2, 3, 6, 7] {
                    let capacity = try #require((all[index]["capacity"] as? [String: Any])?["value"] as? Int)
                    all[index]["slots"] = [[String: Any]](); all[index]["held"] = 0; all[index]["unknown"] = 0; all[index]["free"] = capacity
                }
                for index in [4, 5] { all[index]["members"] = [String](); all[index]["held"] = 0 }
                object["pools"] = all
            }))
        }
        /// A fixture whose numbered holders at these positions are ones nothing confirms.
        func unconfirmed(_ name: String, _ indexes: [Int]) throws -> ResourceRowsContent {
            try numbered(name) { pool in
                var slots = try rows(pool, "slots")
                for index in indexes {
                    var holder = try #require(slots[index]["holder"] as? [String: Any])
                    holder["liveness"] = "absent"
                    slots[index]["holder"] = holder
                }
                pool["slots"] = slots; pool["held"] = (pool["held"] as? Int ?? 0) - indexes.count; pool["unknown"] = indexes.count
            }
        }
        let configured = ResourceText.origin("configuration")

        // One free of six reads 5 of 6, and a full pool 6 of 6: occupied places out of the build cap.
        let full = content(try pools()), partial = content(try pools("pools-partial.json"))
        #expect(partial.headline == figure(5, 6) && full.headline == figure(6, 6))
        #expect(partial.headline.capacity == partial.buildCap && partial.headlinePool?.id == "numbered")
        #expect(ResourceRows.headline(partial) == Words(figure: "5 of 6", unknown: nil, lastKnown: nil, unconfirmed: nil, spoken: "5 of 6 build slots in use"))
        #expect(ResourceRows.headline(full) == Words(figure: "6 of 6", unknown: nil, lastKnown: nil, unconfirmed: nil, spoken: "6 of 6 build slots in use"))
        // The figure replaces the numbered pool's count sentence. Who waits stays on its line.
        #expect(ResourceRows.headlineLine(partial.pools[0], ResourceRows.headline(partial)) == "5 waiting · " + configured)
        #expect(ResourceRows.accessibilityText(partial.pools[0], ResourceRows.headline(partial)) == "Build slots, Numbered, 5 of 6 build slots in use, 5 waiting")
        // It is the numbered pool alone: neither figure moves when every reserved pool empties, and the
        // eleven reserved places beside the six are never in it.
        let quiet = try reservedEmptied("pools-partial.json"), quietFull = try reservedEmptied("pools-full.json")
        #expect(quiet.pools[1].claims.isEmpty && quiet.pools[7].claims.isEmpty && quiet.pools[4].members.isEmpty)
        #expect(quiet.headline == partial.headline && quietFull.headline == full.headline)
        #expect(ResourceRows.headline(quiet) == ResourceRows.headline(partial) && ResourceRows.headline(quietFull) == ResourceRows.headline(full))
        // More holders than the cap is said as the owner's records have it, not trimmed to look full.
        let over = try numbered("pools-full.json") { pool in
            var limit = try #require(pool["capacity"] as? [String: Any])
            limit["value"] = 4
            pool["capacity"] = limit
        }
        #expect(over.headline == figure(6, 4) && ResourceRows.headline(over).figure == "6 of 4")

        // A holder nothing confirms still occupies its place: it is in the figure, and a small line counts it.
        let doubted = try unconfirmed("pools-full.json", [1]), twice = try unconfirmed("pools-partial.json", [0, 2])
        #expect(states(doubted.pools[0]) == ["held", "unconfirmed", "held", "held", "held", "held"])
        #expect(doubted.headline == figure(6, 6, unconfirmed: 1) && twice.headline == figure(5, 6, unconfirmed: 2))
        #expect(ResourceRows.headline(doubted) == Words(figure: "6 of 6", unknown: nil, lastKnown: nil, unconfirmed: "1 holder not confirmed",
                                                        spoken: "6 of 6 build slots in use, 1 holder not confirmed"))
        #expect(ResourceRows.headline(twice).figure == "5 of 6" && ResourceRows.headline(twice).unconfirmed == "2 holders not confirmed")
        // The small line counts them once: the numbered pool's own line does not count them again.
        #expect(ResourceRows.summary(doubted.pools[0]).contains("1 claim unknown"))
        #expect(ResourceRows.headlineLine(doubted.pools[0], ResourceRows.headline(doubted)) == "5 waiting · " + configured)
        // A slot with no readable holder at all occupies too.
        let holderless = try numbered("pools-full.json") { pool in
            var slots = try rows(pool, "slots")
            slots[0]["state"] = "unknown"; slots[0]["holder"] = NSNull()
            pool["slots"] = slots
        }
        #expect(holderless.headline == figure(6, 6, unconfirmed: 1))

        // Nothing readable: the unknown state in words, and never a number.
        let unreadable = content(try pools("pools-unavailable.json"))
        #expect(unreadable.headline == unknown("unread"))
        #expect(ResourceRows.headline(unreadable) == Words(figure: nil, unknown: "Unknown. No free place is shown.", lastKnown: nil, unconfirmed: nil,
                                                           spoken: "Unknown. No free place is shown."))
        #expect(ResourceRows.headlineLine(unreadable.pools[0], ResourceRows.headline(unreadable)) == "Unknown. No free place is shown. · " + ResourceText.origin("unknown"))
        #expect(ResourceRows.accessibilityText(unreadable.pools[0], ResourceRows.headline(unreadable)) == "Build slots, Numbered, Unknown. No free place is shown.")
        // No report at all has no numbered row to stand above, and still says so.
        let never = await client(pools: Script([.failure(Refused())])).observe().resources
        for none in [ResourceRowsContent.notObserved, never] {
            #expect(none.headline == unknown("noNumberedPool") && none.headlinePool == nil)
            #expect(ResourceRows.headline(none) == Words(figure: nil, unknown: "Build slots in use: unknown", lastKnown: nil, unconfirmed: nil,
                                                         spoken: "Build slots in use: unknown"))
        }
        // The cap is unknown although six are held: no "of" figure is made from a guess.
        let uncapped = try numbered("pools-full.json") { pool in
            var limit = try #require(pool["capacity"] as? [String: Any])
            limit["value"] = NSNull(); limit["origin"] = "unknown"
            pool["capacity"] = limit
        }
        #expect(uncapped.pools[0].held == 6 && uncapped.headline == unknown("capacityUnknown"))
        #expect(ResourceRows.headline(uncapped).figure == nil && ResourceRows.headline(uncapped).unknown == "Capacity unknown")
        #expect(ResourceRows.headlineLine(uncapped.pools[0], ResourceRows.headline(uncapped)) == "Capacity unknown · 5 waiting · " + ResourceText.origin("unknown"))
        // A cap that is known beside records that are not: the owner counted nothing, so nothing is "0 of 6".
        let uncounted = try numbered("pools-unavailable.json") { pool in
            var limit = try #require(pool["capacity"] as? [String: Any])
            limit["value"] = 6; limit["origin"] = "configuration"
            pool["capacity"] = limit
        }
        #expect(uncounted.buildCap == 6 && uncounted.pools[0].held == nil && uncounted.headline == unknown("unread"))
        #expect(uncounted.lastKnown(reason: "stale", ageSeconds: 70).headline == unknown("unread"))
        for words in [unreadable, .notObserved, uncapped, uncounted, uncounted.lastKnown(reason: "stale", ageSeconds: 70)].map({ ResourceRows.headline($0) }) {
            #expect(words.figure == nil && words.lastKnown == nil && !(words.unknown ?? "0").contains(where: \.isNumber) && !words.spoken.contains(where: \.isNumber))
        }

        // A failed read after a good one keeps the last figure, marked last known, with its age.
        let kept = ResourceRowsContent(try pools("pools-partial.json"), failure: "adapterFailed", ageSeconds: 90)
        #expect(kept.headline == Headline(state: .lastKnown, occupied: 5, capacity: 6, unconfirmed: 0, ageSeconds: 90, reason: nil))
        #expect(ResourceRows.headline(kept) == Words(figure: "5 of 6", unknown: nil, lastKnown: "Last known, read 90 s ago", unconfirmed: nil,
                                                     spoken: "5 of 6 build slots in use, Last known, read 90 s ago"))
        // The mark is on the figure's own line, with a symbol, where the count sentence was.
        #expect(ResourceRows.headlineLine(kept.pools[0], ResourceRows.headline(kept)) == "Last known, read 90 s ago · " + configured)
        #expect(ResourceRows.headlineSymbol(ResourceRows.headline(kept)) == "clock.arrow.circlepath" && ResourceRows.headlineSymbol(ResourceRows.headline(partial)) == nil)
        #expect(ResourceRows.headlineSymbol(ResourceRows.headline(unreadable)) == "questionmark.circle")
        // The service keeps a reading the same way, and the figure follows the read it came from.
        #expect(partial.lastKnown(reason: "stale", ageSeconds: 90).headline == kept.headline)
        let clock = TickingClock()
        let reader = client(pools: Script([.success(try fixture("pools-partial.json")), .failure(Refused()), .success(try fixture("pools-full.json"))]), clock: clock)
        #expect(await reader.observe().resources.headline == figure(5, 6))
        clock.advance(seconds: 150)
        let later = await reader.observe().resources
        #expect(later.headline.state == .lastKnown && ResourceRows.headline(later).lastKnown == "Last known, read 2 min ago" && ResourceRows.headline(later).figure == "5 of 6")
        #expect(await reader.observe().resources.headline == figure(6, 6))
        // A read that cannot be dated is marked last known and given no age.
        let undated = ResourceRowsContent(try pools("pools-partial.json"), failure: "clockBeforeReceipt", ageSeconds: nil)
        #expect(undated.headline.state == .lastKnown && undated.headline.ageSeconds == nil)
        #expect(ResourceRows.headline(undated).lastKnown == "Last known" && ResourceRows.headline(undated).spoken == "5 of 6 build slots in use, Last known")

        // One format carries both numbers in each language, in that language's order, and the spoken
        // sentence names what is counted, with the plural of a cap of one.
        let single = try numbered("pools-full.json") { pool in
            var limit = try #require(pool["capacity"] as? [String: Any])
            limit["value"] = 1
            pool["capacity"] = limit; pool["slots"] = Array(try rows(pool, "slots").prefix(1)); pool["held"] = 1
        }
        let idle = try numbered("pools-full.json") { pool in
            var limit = try #require(pool["capacity"] as? [String: Any])
            limit["value"] = 1
            pool["capacity"] = limit; pool["slots"] = [["id": "slot-1", "state": "idle", "holder": NSNull()]]; pool["held"] = 0; pool["free"] = 1
        }
        #expect(single.headline == figure(1, 1) && idle.headline == figure(0, 1))
        // A readable pool with nobody in it is a real nought: its one place is drawn free.
        #expect(states(idle.pools[0]) == ["free"] && ResourceRows.headline(idle).figure == "0 of 1")
        let figures = ["en": "5 of 6", "es": "5 de 6", "de": "5 von 6", "fr": "5 sur 6", "ja": "6 中 5"]
        let spoken = ["en": ["5 of 6 build slots in use", "1 of 1 build slot in use", "0 of 1 build slot in use"],
                      "es": ["5 de 6 puestos de compilación en uso", "1 de 1 puesto de compilación en uso", "0 de 1 puesto de compilación en uso"],
                      "de": ["5 von 6 Build-Plätzen in Gebrauch", "1 von 1 Build-Platz in Gebrauch", "0 von 1 Build-Platz in Gebrauch"],
                      "fr": ["5 sur 6 emplacements de build en cours d’utilisation", "1 sur 1 emplacement de build en cours d’utilisation",
                             "0 sur 1 emplacement de build en cours d’utilisation"],
                      "ja": ["ビルドスロット 6 個中 5 個を使用中", "ビルドスロット 1 個中 1 個を使用中", "ビルドスロット 1 個中 0 個を使用中"]]
        let keys = ["pools.headline", "pools.headline.spoken", "pools.headline.unknown", "pools.headline.lastKnown",
                    "pools.headline.lastKnown.undated", "pools.headline.unconfirmed"]
        for language in languages {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            let note = Comment(rawValue: language)
            #expect(ResourceRows.headline(partial, language: language).figure == figures[language], note)
            #expect([partial, single, idle].map { ResourceRows.headline($0, language: language).spoken } == spoken[language], note)
            #expect(ResourceRows.headline(single, language: language).figure?.filter(\.isNumber) == "11", note)
            // Each small line takes its number or its age in every language.
            let small = ResourceRows.headline(twice, language: language), old = ResourceRows.headline(kept, language: language)
            #expect(small.unconfirmed?.contains("2") == true && small.unconfirmed != ResourceRows.headline(doubted, language: language).unconfirmed, note)
            #expect(old.lastKnown?.contains(ResourceText.age(90, language: language)) == true, note)
            #expect(old.lastKnown != ResourceRows.headline(undated, language: language).lastKnown, note)
            #expect(old.spoken.hasPrefix(spoken[language]?[0] ?? "MISSING"), note)
        }

        // The overview export carries the headline beside the pools it is counted from.
        let exported = try #require(JSONSerialization.jsonObject(with: try partial.json()) as? [String: Any])
        let said = try #require(exported["headline"] as? [String: Any])
        #expect(said["state"] as? String == "current" && said["occupied"] as? Int == 5 && said["capacity"] as? Int == 6 && said["unconfirmed"] as? Int == 0)
        #expect(said["reason"] == nil && said["ageSeconds"] == nil)
        let unsaid = try #require((JSONSerialization.jsonObject(with: try unreadable.json()) as? [String: Any])?["headline"] as? [String: Any])
        #expect(unsaid["state"] as? String == "unknown" && unsaid["reason"] as? String == "unread" && unsaid["occupied"] == nil && unsaid["capacity"] == nil)
        let keptSaid = try #require((JSONSerialization.jsonObject(with: try kept.json()) as? [String: Any])?["headline"] as? [String: Any])
        #expect(keptSaid["state"] as? String == "lastKnown" && keptSaid["occupied"] as? Int == 5 && keptSaid["ageSeconds"] as? Int == 90)
        // The export still reads back as the content it was made from.
        let readBack = try JSONDecoder().decode(ResourceRowsContent.self, from: try partial.json())
        #expect(readBack == partial)

        // Drawn: the figure is large, so the numbered row with one is taller than the same row without;
        // the unknown state is small, and each small line under the figure is a line of small text.
        /// The pools column drawn with one pool of a reading and nothing else.
        func height(_ reading: ResourceRowsContent, pool index: Int = 0, width: CGFloat = 588) throws -> CGFloat {
            var one = reading
            one.pools = [reading.pools[index]]
            let renderer = ImageRenderer(content: ResourceRows(content: one).frame(width: width))
            renderer.scale = 1
            return try #require(renderer.nsImage).size.height
        }
        let withFigure = try height(full), withoutFigure = try height(uncapped)
        let withLine = try height(doubted)
        // Marking the figure last known adds no line of its own: the mark is beside it, so the kept
        // reading is taller than the current one only by the one line that says nothing here is current.
        let keptHeight = try height(kept), currentHeight = try height(partial)
        #expect((10...22).contains(keptHeight - currentHeight), Comment(rawValue: "\(keptHeight) \(currentHeight)"))
        #expect((6...26).contains(withFigure - withoutFigure), Comment(rawValue: "\(withFigure) \(withoutFigure)"))
        #expect((8...18).contains(withLine - withFigure), Comment(rawValue: "\(withFigure) \(withLine)"))
        // A meter is beside its pool's name and adds no line: a reserved pool's row is as tall with places held as with none.
        // Drawn wide enough that neither pool's words wrap. Since S-37 a row has the column's whole width, and at 588 the two
        // rows then differed by 22 points, a line of words less than the line of tiles: which sentence wraps is not the meter.
        let meterless = try height(content(try pools("pools-unavailable.json")), pool: 2, width: 900)
        let metered = try height(full, pool: 2, width: 900)
        #expect((SlotTile.height...(SlotTile.height + 6)).contains(metered - meterless), Comment(rawValue: "\(metered) \(meterless)"))
        for (name, shown) in [("partial", partial), ("full", full), ("unconfirmed", twice), ("last-known", kept), ("unavailable", unreadable),
                              ("uncapped", uncapped), ("not-observed", ResourceRowsContent.notObserved)] {
            for appearance in [CaptureAppearance.dark, .light] {
                let card = CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                                          resources: ResourceReading(resources: shown, queues: .notObserved))))
                let png = try NativeCapture.png(card.showing(.overview), appearance: appearance)
                #expect(png.count > 10_000, Comment(rawValue: name))
                Attachment.record(Attachment(png, named: "headline-\(name)-\(appearance.rawValue).png"))
            }
        }
    }

    @Test func eachReservedPoolKeepsItsOwnSmallMeter() throws {
        typealias Meter = ResourceRowsContent.Meter
        func occupied(_ pool: ResourceRowsContent.Pool) -> Int { states(pool).filter { $0 == "held" || $0 == "unconfirmed" }.count }
        let full = content(try pools()), partial = content(try pools("pools-partial.json"))
        // The numbered pool's figure is the headline and an allowance owns no place: neither has a meter.
        // Every other pool has its own, and a holder nothing confirms occupies there as well.
        #expect(full.pools.map(ResourceRowsContent.meter) == [nil, Meter(occupied: 2, capacity: 2), Meter(occupied: 1, capacity: 1), Meter(occupied: 1, capacity: 1),
                                                              nil, nil, Meter(occupied: 1, capacity: 1), Meter(occupied: 6, capacity: 6)])
        #expect(partial.pools.map(ResourceRowsContent.meter) == full.pools.map(ResourceRowsContent.meter))
        for pool in full.pools {
            guard let meter = ResourceRowsContent.meter(pool) else {
                #expect(pool.poolClass == "numbered" || pool.claimKind == "logicalReservation", Comment(rawValue: pool.id))
                continue
            }
            // Each meter is its own pool's occupied places and its own capacity, and nothing else's.
            #expect(meter.occupied == occupied(pool) && meter.capacity == pool.capacity, Comment(rawValue: pool.id))
        }
        // One landing gate released: that pool's meter alone moves, and the headline does not.
        let released = content(try PoolReport.decode(try changed("pools-partial.json") { object in
            var all = try rows(object, "pools")
            all[1]["slots"] = Array(try rows(all[1], "slots").prefix(1)); all[1]["held"] = 1; all[1]["free"] = 1
            object["pools"] = all
        }))
        #expect(states(released.pools[1]) == ["held", "free"] && ResourceRowsContent.meter(released.pools[1]) == Meter(occupied: 1, capacity: 2))
        #expect(released.pools.indices.filter { $0 != 1 }.allSatisfy { ResourceRowsContent.meter(released.pools[$0]) == ResourceRowsContent.meter(partial.pools[$0]) })
        #expect(released.headline == partial.headline)
        // Nothing sums: no meter and no headline holds the seventeen places there are in all.
        let capacities = full.pools.compactMap { ResourceRowsContent.meter($0)?.capacity } + [full.headline.capacity ?? 0]
        #expect(capacities.reduce(0, +) == 17 && capacities.max() == 6)
        // A pool that is not read now has no meter: an unread one would be drawn empty.
        let unreadable = content(try pools("pools-unavailable.json")), kept = ResourceRowsContent(try pools(), failure: "adapterFailed", ageSeconds: 90)
        #expect(unreadable.pools.allSatisfy { ResourceRowsContent.meter($0) == nil } && kept.pools.allSatisfy { ResourceRowsContent.meter($0) == nil })
        // Nor has a readable pool whose capacity is not known.
        let uncapped = content(try PoolReport.decode(try changed("pools-full.json") { object in
            var all = try rows(object, "pools")
            var capacity = try #require(all[1]["capacity"] as? [String: Any])
            capacity["value"] = NSNull(); capacity["origin"] = "unknown"
            all[1]["capacity"] = capacity
            object["pools"] = all
        }))
        #expect(uncapped.pools[1].state == "available" && ResourceRowsContent.meter(uncapped.pools[1]) == nil && ResourceRowsContent.meter(uncapped.pools[2]) != nil)
        // The export carries each meter beside its pool's places, and none where there is none.
        let exported = try rows(try #require(JSONSerialization.jsonObject(with: try released.json()) as? [String: Any]), "pools")
        #expect(exported.map { $0["meter"] as? [String: Int] } == [nil, ["occupied": 1, "capacity": 2], ["occupied": 1, "capacity": 1], ["occupied": 1, "capacity": 1],
                                                                   nil, nil, ["occupied": 1, "capacity": 1], ["occupied": 6, "capacity": 6]])
    }

    // MARK: Places (S-25)

    @Test func everyTileSitsInItsSlotsOwnPosition() async throws {
        typealias Place = ResourceRowsContent.Place
        let full = content(try pools()), partial = content(try pools("pools-partial.json"))
        // With slot-5 free the fifth tile is the empty one and the sixth is still slot-6's. Five tickets wait for
        // the pool, so the free place is also waste (S-33).
        #expect(ResourceRowsContent.places(partial.pools[0]) == [Place(id: "slot-1", state: .held), Place(id: "slot-2", state: .held),
                                                                 Place(id: "slot-3", state: .held), Place(id: "slot-4", state: .held),
                                                                 Place(id: "slot-5", state: .free, wasted: true), Place(id: "slot-6", state: .held)])
        #expect(partial.pools[0].claims.map(\.id) == ["slot-1", "slot-2", "slot-3", "slot-4", "slot-6"])
        #expect(partial.pools[0].held == 5 && partial.pools[0].free == 1 && partial.pools[0].slots == buildSlots)
        // A slot keeps its id and its position across two reads in which a lower slot is released.
        #expect(placeIDs(full.pools[0]) == placeIDs(partial.pools[0]))
        let before = ResourceRowsContent.places(full.pools[0]), after = ResourceRowsContent.places(partial.pools[0])
        #expect(before[5] == after[5] && before[5].id == "slot-6" && before[4].state == .held && after[4].state == .free)
        #expect(zip(before, after).filter { $0.0 != $0.1 }.map { $0.0.id } == ["slot-5"])
        // Nothing but slot-5 and the counts changed between the two fixtures, so no other pool's places moved.
        #expect(full.pools.dropFirst().map(placeIDs) == partial.pools.dropFirst().map(placeIDs))
        let derived = try changed("pools-full.json") { object in
            var all = try rows(object, "pools")
            var slots = try rows(all[0], "slots")
            #expect(slots[4]["id"] as? String == "slot-5")
            slots[4] = ["id": "slot-5", "state": "idle", "holder": NSNull()]
            all[0]["slots"] = slots; all[0]["held"] = 5; all[0]["free"] = 1
            object["pools"] = all
            // A released slot has no directory, so its owner's listing no longer names it.
            var sources = try #require(object["sources"] as? [String: Any]), lease = try #require(sources["build_lease"] as? [String: Any])
            lease["entries"] = (try #require(lease["entries"] as? [String])).filter { $0 != "slot-5" }
            sources["build_lease"] = lease; object["sources"] = sources
        }
        let committed = try JSONSerialization.jsonObject(with: try fixture("pools-partial.json")) as? NSDictionary
        #expect(try #require(JSONSerialization.jsonObject(with: derived) as? NSDictionary) == committed)

        // An unconfirmed holder is a place in its own position. It occupies, and is never free.
        let simulators = ResourceRowsContent.places(full.pools[7])
        #expect(simulators.map(\.id) == (1...6).map { "ios-\($0)" } && simulators[5] == Place(id: "ios-6", state: .unconfirmed))
        #expect(full.pools.allSatisfy { !states($0).contains("free") && !states($0).contains("unread") })
        // Every pool's tiles are keyed apart, and a pool that names its slots is keyed by those names alone.
        for shown in [full, partial] {
            #expect(shown.pools.allSatisfy { Set(placeIDs($0)).count == placeIDs($0).count })
            #expect(shown.pools.map { placeIDs($0).count } == [6, 2, 1, 1, 0, 0, 1, 6])
            #expect(shown.pools.flatMap(placeIDs).allSatisfy { !$0.contains("#") })
        }

        // An unread source and a last-known read have no free place: a listed idle slot there is unread, in its position.
        let unreadable = content(try pools("pools-unavailable.json"))
        #expect(unreadable.pools.allSatisfy { ResourceRowsContent.places($0).isEmpty && $0.slots == [] })
        let kept = ResourceRowsContent(try pools("pools-partial.json"), failure: "adapterFailed", ageSeconds: 90)
        #expect(states(kept.pools[0]) == ["held", "held", "held", "held", "unread", "held"] && placeIDs(kept.pools[0]) == buildSlots)
        #expect(states(kept.pools[7]) == Array(repeating: "held", count: 5) + ["unconfirmed"])
        #expect(kept.pools.allSatisfy { !states($0).contains("free") })
        // The service ages a good read into the same last-known form: every listed slot keeps its place, none free.
        let aged = partial.lastKnown(reason: "adapterFailed", ageSeconds: 90)
        #expect(aged == kept && aged.pools.map(placeIDs) == partial.pools.map(placeIDs))
        let idleInAnUnreadPool = content(try PoolReport.decode(try changed("pools-partial.json") { object in
            var all = try rows(object, "pools")
            all[0]["state"] = "unknown"
            object["pools"] = all
        }))
        #expect(idleInAnUnreadPool.pools[0].state == "unknown" && states(idleInAnUnreadPool.pools[0])[4] == "unread")

        // Unknown capacity draws claims only: no free place is made up, and a listed idle slot is unread.
        func uncapped(_ name: String) throws -> ResourceRowsContent.Pool {
            content(try PoolReport.decode(try changed(name) { object in
                var all = try rows(object, "pools")
                var capacity = try #require(all[0]["capacity"] as? [String: Any])
                capacity["value"] = NSNull(); capacity["origin"] = "unknown"
                all[0]["capacity"] = capacity; all[0]["free"] = 3
                object["pools"] = all
            })).pools[0]
        }
        #expect(states(try uncapped("pools-full.json")) == Array(repeating: "held", count: 6))
        #expect(states(try uncapped("pools-partial.json")) == ["held", "held", "held", "held", "unread", "held"])
        // An allowance draws none, used or not.
        #expect(full.pools.filter { $0.claimKind == "logicalReservation" }.map(placeIDs) == [[], []])

        // A landing gate exists only while held, so its owner lists no idle gate: its free places stand after
        // its claims, named by pool and position, and one that stays free keeps its name from read to read.
        func gates(_ kept: Int) throws -> ResourceRowsContent.Pool {
            content(try PoolReport.decode(try changed("pools-full.json") { object in
                var all = try rows(object, "pools")
                all[1]["slots"] = Array(try rows(all[1], "slots").suffix(kept)); all[1]["held"] = kept; all[1]["free"] = 2 - kept
                object["pools"] = all
            })).pools[1]
        }
        // A ticket waits for the gate in this fixture, so its free places are waste too (S-33).
        let oneGate = try gates(1), noGate = try gates(0)
        #expect(ResourceRowsContent.places(oneGate) == [Place(id: full.pools[1].claims[1].id, state: .held), Place(id: "gate#2", state: .free, wasted: true)])
        #expect(ResourceRowsContent.places(noGate) == [Place(id: "gate#1", state: .free, wasted: true), Place(id: "gate#2", state: .free, wasted: true)])
        #expect(ResourceRowsContent.places(oneGate)[1] == ResourceRowsContent.places(noGate)[1] && oneGate.slots == [oneGate.claims[0].id])
        #expect(placeIDs(try gates(2)) == full.pools[1].claims.map(\.id))
        // Kept after a failed read, the gate offers nothing: its claim, and no place made up beside it.
        let gateKept = ResourceRowsContent(state: "observed", reason: nil, lastKnown: false, ageSeconds: nil, pools: [oneGate])
            .lastKnown(reason: "stale", ageSeconds: 70).pools[0]
        #expect(placeIDs(gateKept) == [oneGate.claims[0].id] && states(gateKept) == ["held"])

        // A free place is drawn only from the owner's own count. A pool holding more than its capacity lists
        // idle slots it does not count free: none of those is a place, and the lowest ones are once it has room.
        func crowded(capacity: Int, free: Int) throws -> ResourceRowsContent {
            content(try PoolReport.decode(try changed("pools-full.json") { object in
                var all = try rows(object, "pools")
                var slots = try rows(all[0], "slots")
                for index in 1...3 { slots[index] = ["id": "slot-\(index + 1)", "state": "idle", "holder": NSNull()] }
                var limit = try #require(all[0]["capacity"] as? [String: Any])
                limit["value"] = capacity
                all[0]["slots"] = slots; all[0]["capacity"] = limit; all[0]["held"] = 3; all[0]["free"] = free
                object["pools"] = all
            }))
        }
        let over = try crowded(capacity: 3, free: 0), room = try crowded(capacity: 4, free: 1)
        #expect(placeIDs(over.pools[0]) == ["slot-1", "slot-5", "slot-6"] && states(over.pools[0]) == ["held", "held", "held"])
        #expect(placeIDs(room.pools[0]) == ["slot-1", "slot-2", "slot-5", "slot-6"] && states(room.pools[0]) == ["held", "free", "held", "held"])
        #expect(ResourceRows.summary(over.pools[0]) == "3 of 3 held · 0 free · 5 waiting")
        // Going last known changes no position there either.
        #expect(placeIDs(room.lastKnown(reason: "stale", ageSeconds: 70).pools[0]) == placeIDs(room.pools[0]))
        #expect(states(room.lastKnown(reason: "stale", ageSeconds: 70).pools[0]) == ["held", "unread", "held", "held"])
        // A slot is one place however often a report lists it.
        let twice = content(try PoolReport.decode(try changed("pools-partial.json") { object in
            var all = try rows(object, "pools")
            let slots = try rows(all[0], "slots")
            all[0]["slots"] = slots + [slots[0], slots[4]]
            object["pools"] = all
        }))
        #expect(placeIDs(twice.pools[0]) == buildSlots && states(twice.pools[0]) == states(partial.pools[0]))

        // The export lists each pool's places in order, beside the claims and counts it had before.
        let exported = try partial.json()
        let object = try #require(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        let rowsOut = try rows(object, "pools")
        let listed = try rows(rowsOut[0], "places")
        #expect(listed.map { $0["id"] as? String } == buildSlots)
        #expect(listed.map { $0["state"] as? String } == ["held", "held", "held", "held", "free", "held"])
        #expect(rowsOut.map { ($0["places"] as? [[String: Any]])?.count } == [6, 2, 1, 1, 0, 0, 1, 6])
        #expect(rowsOut[0]["held"] as? Int == 5 && rowsOut[0]["free"] as? Int == 1 && (rowsOut[0]["claims"] as? [[String: Any]])?.count == 5)
        #expect(try JSONDecoder().decode(ResourceRowsContent.self, from: exported) == partial && exported == (try partial.json()))
        #expect(try JSONDecoder().decode(ResourceRowsContent.self, from: try full.json()) == full && (try full.json()) != exported)
        // What the service sends carries the slots and not the places drawn from them.
        let wire = try JSONEncoder().encode(partial)
        let sent = try rows(try #require(JSONSerialization.jsonObject(with: wire) as? [String: Any]), "pools")
        #expect(sent[0]["slots"] as? [String] == buildSlots && sent.allSatisfy { $0["places"] == nil })
        #expect(try JSONDecoder().decode(ResourceRowsContent.self, from: wire) == partial)
        // A service built before this slice sends no slots: its pools still read, claims first and then the free count.
        var older = try #require(JSONSerialization.jsonObject(with: wire) as? [String: Any])
        older["pools"] = sent.map { pool in var copy = pool; copy["slots"] = nil; return copy }
        let earlier = try JSONDecoder().decode(ResourceRowsContent.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(earlier.pools.allSatisfy { $0.slots == nil } && earlier.pools.map(\.claims) == partial.pools.map(\.claims))
        #expect(placeIDs(earlier.pools[0]) == ["slot-1", "slot-2", "slot-3", "slot-4", "slot-6", "numbered#6"])
        #expect(states(earlier.pools[0]) == ["held", "held", "held", "held", "held", "free"])

        // Drawn: only a free place is hollow, and the four states are four different tiles.
        let looks = [Place.State.held, .unconfirmed, .free, .unread].map { ResourceRows.tile($0) }
        #expect(looks.map { $0.fill }.filter { $0 == Color.clear }.count == 1 && looks[2].fill == Color.clear)
        #expect(Set(looks.map { [$0.fill, $0.edge] }).count == 4 && looks[3].fill != looks[1].fill && looks[3].edge == looks[1].edge)
        func overview(_ resources: ResourceRowsContent, _ name: String) throws -> Data {
            var card = CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [],
                                                                      studio: .notObserved, resources: ResourceReading(resources: resources, queues: .notObserved))))
            card = card.showing(.overview)
            let png = try NativeCapture.png(card)
            Attachment.record(Attachment(png, named: name + ".png"))
            return png
        }
        let pictures = [try overview(full, "places-full"), try overview(partial, "places-partial"), try overview(kept, "places-partial-last-known"),
                        try overview(over, "places-over-capacity")]
        #expect(Set(pictures).count == 4 && pictures.allSatisfy { $0.count > 10_000 })
        // No string is added: the row's words are the counts it already said.
        #expect(ResourceRows.accessibilityText(partial.pools[0]).hasSuffix("5 of 6 held · 1 free · 5 waiting"))
    }

    // MARK: Waste (S-33)

    @Test func aFreeSlotIsMarkedOnlyWhileRecordedWorkWaitsForItsOwnPool() throws {
        typealias Place = ResourceRowsContent.Place
        /// The partial fixture with its numbered pool changed, the other pools as they were.
        func numbered(_ change: (inout [String: Any]) throws -> Void) throws -> ResourceRowsContent {
            content(try PoolReport.decode(try changed("pools-partial.json") { object in
                var all = try rows(object, "pools")
                try change(&all[0])
                object["pools"] = all
            }))
        }
        /// Every wasted place of a reading, by pool and place.
        func wasted(_ shown: ResourceRowsContent) -> [String] {
            shown.pools.flatMap { pool in ResourceRowsContent.places(pool).filter(\.wasted).map { pool.id + "/" + $0.id } }
        }
        func tickets(_ count: Int) throws -> ResourceRowsContent {
            try numbered { pool in
                var waits = try #require(pool["waits"] as? [String: Any])
                waits["tickets"] = Array(try #require(waits["tickets"] as? [String]).prefix(count))
                pool["waits"] = waits
            }
        }

        // slot-5 free while five recorded tickets wait for the numbered pool: it is the one wasted place.
        let partial = content(try pools("pools-partial.json")), full = content(try pools())
        #expect(partial.pools[0].waiting == 5 && partial.pools[0].free == 1)
        #expect(wasted(partial) == ["numbered/slot-5"])
        #expect(ResourceRowsContent.places(partial.pools[0])[4] == Place(id: "slot-5", state: .free, wasted: true))
        // A full pool has no free place to waste, however many wait.
        #expect(full.pools[0].waiting == 5 && wasted(full).isEmpty)

        // With its tickets removed nothing is marked: a free place with nothing waiting is plain hollow.
        let none = try tickets(0)
        #expect(wasted(none).isEmpty && states(none.pools[0])[4] == "free" && ResourceRows.waste(none.pools[0], waits: nil) == nil)
        // That reading still has a ticket waiting for the gate, whose places are all held: a wait for another pool
        // marks nothing on the numbered row.
        #expect(none.pools[1].waiting == 1 && none.pools[1].free == 0 && !ResourceRowsContent.places(none.pools[0]).contains { $0.wasted })
        // Waits not recorded are unknown, not waiting.
        let unrecorded = try numbered { $0["waits"] = ["recorded": false, "reason": "the owner records no waiters for this pool"] }
        #expect(unrecorded.pools[0].waiting == nil && states(unrecorded.pools[0])[4] == "free" && wasted(unrecorded).isEmpty)
        // An unreadable pool, a whole source unread, and a last-known read mark nothing and have no waste to word.
        let unread = try numbered { $0["state"] = "unknown" }
        let kept = ResourceRowsContent(try pools("pools-partial.json"), failure: "adapterFailed", ageSeconds: 90)
        for shown in [unread, kept, partial.lastKnown(reason: "stale", ageSeconds: 70), content(try pools("pools-unavailable.json"))] {
            #expect(wasted(shown).isEmpty && ResourceRows.waste(shown.pools[0], waits: nil) == nil)
        }
        // An allowance owns no place, so it has none to waste, even with a ticket waiting for it.
        #expect(partial.pools[4].poolClass == "allowance" && partial.pools[4].waiting == 1 && !ResourceRowsContent.wastes(partial.pools[4]))

        // The mark is a symbol and words as well as a colour. With nothing waiting the same tile is the plain free one.
        let tile = SlotTile.contents(partial.pools[0])[4], plain = SlotTile.contents(none.pools[0])[4]
        #expect(tile == SlotTile.Content(id: "slot-5", pool: "numbered", state: .free, title: "slot-5", titleIsIdentifier: true,
                                         symbol: ResourceRows.wasteSymbol, status: "Free while 5 wait", spoken: "slot-5, Free while 5 wait", wasted: true))
        #expect(plain == SlotTile.Content(id: "slot-5", pool: "numbered", state: .free, title: "slot-5", titleIsIdentifier: true,
                                          symbol: "square.dashed", status: "Free", spoken: "slot-5, Free"))
        #expect(ResourceRows.wasteSymbol != SlotTile.symbol(.free) && NSImage(systemSymbolName: ResourceRows.wasteSymbol, accessibilityDescription: nil) != nil)
        let marked = ResourceRows.tile(.free, wasted: true)
        #expect(marked.fill == Color.clear && marked.edge == Palette.waste.color && ResourceRows.tile(.free).edge == Palette.freeOutline.color)
        #expect(SlotTile.textRole(.free, wasted: true) == .waste && SlotTile.textRole(.free) == .secondaryText)
        // Only a free place is ever drawn as waste.
        for state in [Place.State.held, .unconfirmed, .unread] {
            #expect(ResourceRows.tile(state, wasted: true) == ResourceRows.tile(state) && SlotTile.textRole(state, wasted: true) == SlotTile.textRole(state))
        }

        // A reason the owner records for not admitting a ticket follows the words, and the mark stays.
        let blocked = try PoolReport.decode(try changed("pools-partial.json") { object in
            var waits = try #require(object["resource_waits"] as? [String: Any])
            var listed = try rows(waits, "tickets")
            for index in [0, 1] { listed[index]["blocker"] = "arena busy"; listed[index]["blocker_source"] = "owner" }
            listed[2]["blocker"] = "needs a simulator"
            waits["tickets"] = listed
            object["resource_waits"] = waits
        })
        let reasoned = SlotTile.contents(content(blocked).pools[0], waits: ResourceRows.waits(queues(blocked, nil)))[4]
        #expect(reasoned.wasted && reasoned.symbol == ResourceRows.wasteSymbol)
        #expect(reasoned.status == "Free while 5 wait · arena busy · needs a simulator")
        #expect(reasoned.spoken == "slot-5, Free while 5 wait, arena busy, needs a simulator")
        // With no reason recorded, as in every fixture today, the tile says only what was seen.
        #expect(SlotTile.contents(partial.pools[0], waits: ResourceRows.waits(queues(try pools("pools-partial.json"), nil)))[4] == tile)

        // The export's place carries `wasted`, and the mark changes no count: the headline still reads 5 of 6.
        let exported = try #require(JSONSerialization.jsonObject(with: try partial.json()) as? [String: Any])
        let listed = try rows(try rows(exported, "pools")[0], "places")
        #expect(listed.map { $0["wasted"] as? Bool } == [false, false, false, false, true, false])
        #expect(try rows(exported, "pools").flatMap { ($0["places"] as? [[String: Any]]) ?? [] }.filter { $0["wasted"] as? Bool == true }.count == 1)
        let headline = try #require(exported["headline"] as? [String: Any])
        #expect(headline["occupied"] as? Int == 5 && headline["capacity"] as? Int == 6 && ResourceRows.headline(partial).figure == "5 of 6")
        #expect(partial.headline == none.headline && partial.pools.map(ResourceRowsContent.meter) == none.pools.map(ResourceRowsContent.meter))
        #expect(ResourceRows.summary(partial.pools[0]) == "5 of 6 held · 1 free · 5 waiting")

        // The words are plural-correct for one and for five waiting, in every language.
        let words = ["en": ["Free while 1 waits", "Free while 5 wait"], "es": ["Libre, 1 espera", "Libre, 5 esperan"],
                     "de": ["Frei, 1 wartet", "Frei, 5 warten"], "fr": ["Libre, 1 attend", "Libre, 5 attendent"], "ja": ["空き・1 件待機", "空き・5 件待機"]]
        let one = try tickets(1)
        #expect(one.pools[0].waiting == 1 && wasted(one) == ["numbered/slot-5"])
        for language in languages {
            let shown = [one, partial].map { SlotTile.contents($0.pools[0], language: language)[4] }
            #expect(shown.map { $0.status ?? "" } == words[language], Comment(rawValue: language))
            #expect(shown.allSatisfy { $0.spoken == "slot-5, " + ($0.status ?? "") && $0.wasted }, Comment(rawValue: language))
        }

        // Drawn: the waste colour is in the picture only inside slot-5's tile, between slot-4's and slot-6's, and is
        // nowhere when nothing waits.
        func overview(_ resources: ResourceRowsContent) -> CardContent {
            CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                           resources: ResourceReading(resources: resources, queues: .notObserved)))).showing(.overview)
        }
        for appearance in CaptureAppearance.allCases {
            let waste = try #require(Palette.waste.value(in: appearance)), held = try #require(Palette.held.value(in: appearance))
            let png = try NativeCapture.png(overview(partial), appearance: appearance)
            Attachment.record(Attachment(png, named: "waste-partial-\(appearance.rawValue).png"))
            let capture = try Capture(png)
            let patches = try capture.patches(waste)
            let note = Comment(rawValue: "\(appearance) \(patches)")
            #expect(patches.map(\.pixels).reduce(0, +) >= 40, note)
            let top = try capture.tiles(held).sorted { ($0.top, $0.left) < ($1.top, $1.left) }
            let line = top.filter { abs($0.top - (top.first?.top ?? 0)) <= 2 }
            try #require(line.count == 5, note)
            #expect(patches.allSatisfy { $0.left > line[3].right && $0.right < line[4].left && $0.top >= line[3].top - 2 && $0.bottom <= line[3].bottom + 2 }, note)
            let quiet = try Capture(NativeCapture.png(overview(none), appearance: appearance))
            #expect(try quiet.patches(waste).isEmpty, Comment(rawValue: "\(appearance) nothing waits"))
        }
        // The words in every language, for a look: they are the longest a tile carries, so a cut one shows here.
        for language in languages {
            Attachment.record(Attachment(try NativeCapture.png(overview(partial), language: language, appearance: .dark), named: "waste-partial-dark-\(language).png"))
        }
    }

    // MARK: Merge queues

    @Test func proseLaneShowsItsExactStateAndOptionalBranch() throws {
        let reading = RunnerObservation.read(fixtureURL("lockkeeper/prose-landing.json"))
        var queue = try #require(queues(nil, reading).merge.first)
        #expect(QueuesView.proseLine(queue)?.text == "Prose lane: landing · slice/notes")
        #expect(MergeQueueColumn.summary(queue).contains("run · Prose lane: landing · slice/notes"))
        #expect(occurrences("slice/notes", in: QueuesView.accessibilityText(queue)) == 1)
        #expect(QueuesView.accessibilityText(queue).contains("run · 10 s, Prose lane: landing"))

        queue.proseLane = .init(state: "checking", branch: "slice/notes")
        #expect(QueuesView.proseLine(queue)?.text == "Prose lane: checking · slice/notes")
        queue.proseLane = .init(state: "resting", branch: nil)
        #expect(QueuesView.proseLine(queue)?.text == "Prose lane: resting")
        #expect(QueuesView.proseLine(queue)?.role == .secondaryText)

        queue.proseLane = .init(state: "idle", branch: "slice/notes")
        #expect(QueuesView.proseLine(queue) == nil)
        #expect(queue.rows.waiting.map(\.item.branch) == ["slice/notes"])
        queue.proseLane = nil
        #expect(QueuesView.proseLine(queue) == nil)
    }

    @Test func proseLaneTakesItsBranchAfterTheBatchAndBeforeOtherRows() throws {
        let reading = RunnerObservation.read(fixtureURL("lockkeeper/prose-landing.json"))
        var queue = try #require(queues(nil, reading).merge.first)
        #expect(queue.rows.batch.map(\.item.branch) == ["slice/first"])
        #expect(queue.rows.waiting.isEmpty)
        #expect(queue.rows.held.map(\.item.branch) == ["slice/second"])
        #expect(queue.rows.other.isEmpty)
        #expect(queue.items.map(\.branch) == ["slice/first", "slice/second", "slice/notes"])
        #expect(queue.branchCount == 3 && queue.renderedItemCount == 2)

        queue.waiting = ["slice/notes", "slice/second"]
        let next = try #require(queue.rows.waiting.first)
        #expect(next.item.branch == "slice/second")
        #expect(QueuesView.rowDetail(next, in: queue) == "place 2")

        queue.proseLane = .init(state: "landing", branch: "slice/first")
        #expect(queue.rows.batch.map(\.item.branch) == ["slice/first"])
        #expect(QueuesView.proseLine(queue)?.text == "Prose lane: landing")
    }

    @Test func proseLaneLabelUsesFiveLanguagesAndAddsOneNativeLine() throws {
        let reading = RunnerObservation.read(fixtureURL("lockkeeper/prose-landing.json"))
        let content = queues(nil, reading)
        let queue = try #require(content.merge.first)
        let expected = ["Prose lane: landing", "Carril de documentación: landing", "Textspur: landing",
                        "Voie documentaire : landing", "文書レーン：landing"]
        for (language, label) in zip(languages, expected) {
            #expect(QueuesView.proseLine(queue, language: language)?.text == label + " · slice/notes")
        }

        var branchless = content
        branchless.merge[0].proseLane = .init(state: "checking", branch: nil)
        var idle = branchless
        idle.merge[0].proseLane = .init(state: "idle", branch: nil)
        func height(_ shown: QueuesContent) throws -> CGFloat {
            let renderer = ImageRenderer(content: MergeQueueRows(queues: shown.merge, limits: [0]).frame(width: 650))
            return try #require(renderer.nsImage).size.height
        }
        let line = ImageRenderer(content: Text(verbatim: "Prose lane: checking").typeStyle(.body))
        let lineHeight = try #require(line.nsImage).size.height
        let added = try height(branchless) - height(idle)
        #expect(abs(added - lineHeight - QueuesView.spacing) <= 1)
    }

    @Test func proseLaneSurvivesExportsAndLastKnownReconciliation() throws {
        let reading = RunnerObservation.read(fixtureURL("lockkeeper/prose-landing.json"))
        let content = queues(nil, reading)
        let export = try content.json()
        #expect(try JSONDecoder().decode(QueuesContent.self, from: export) == content)

        var object = try #require(JSONSerialization.jsonObject(with: export) as? [String: Any])
        var merge = try rows(object, "merge")
        let lane = try #require(merge[0].removeValue(forKey: "proseLane") as? [String: String])
        #expect(lane == ["state": "landing", "branch": "slice/notes"])
        object["merge"] = merge
        let older = try JSONDecoder().decode(QueuesContent.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(older.merge.first?.proseLane == nil)

        let stale = try #require(content.mergeLastKnown(reason: "stale", ageSeconds: 10).merge.first)
        #expect(stale.lastKnown && QueuesView.proseLine(stale)?.text == "Prose lane: landing · slice/notes")
    }

    @Test func theCurrentGatingBatchNamesBothBuildLeasePlacesAndExportsTheirIDs() throws {
        let report = try pools("pools-lockkeeper.json")
        let runner = RunnerObservation.read(fixtureURL("lockkeeper/gating.json"))
        var card = CardContent.service(.connecting)
        card.resources = content(report)
        card.queues = queues(report, runner)
        let shown = try #require(card.showing(.overview).queues)
        let queue = try #require(shown.merge.first)
        #expect(queue.heldPlaces == ["slot-3", "slot-gate-86593"])
        let slots = "Slots: Build slots · 3, Gate · example"
        #expect(QueuesView.batchLine(queue)?.hasSuffix(slots) == true)
        #expect(QueuesView.accessibilityText(queue).contains(slots))
        for language in languages {
            let localized = PreviewStrings.bundle(language).localizedString(forKey: "queues.batch.slots", value: "MISSING", table: nil)
            #expect(localized.contains("%@"), Comment(rawValue: language))
            let line = try #require(QueuesView.batchLine(queue, language: language))
            #expect(line.contains(SlotName.held("slot-3", owner: "example", language: language)))
            #expect(line.contains(SlotName.held("slot-gate-86593", owner: "example", language: language)))
        }
        let export = try shown.json()
        #expect(try JSONDecoder().decode(QueuesContent.self, from: export) == shown)
        let object = try #require(JSONSerialization.jsonObject(with: export) as? [String: Any])
        #expect(try rows(object, "merge")[0]["heldPlaces"] as? [String] == ["slot-3", "slot-gate-86593"])
    }

    @Test func staleOrAmbiguousSourcesAndOtherBatchesNameNoPlaces() throws {
        let report = try pools("pools-lockkeeper.json")
        let runner = RunnerObservation.read(fixtureURL("lockkeeper/gating.json"))
        let differentBatch = RunnerObservation.decode(try changed("lockkeeper/gating.json") {
            var batch = try #require($0["batch"] as? [String: Any])
            batch["id"] = "batch-2"
            $0["batch"] = batch
        }, fallbackOwner: "example")
        let noGate = RunnerObservation.decode(try changed("lockkeeper/gating.json") {
            var batch = try #require($0["batch"] as? [String: Any])
            batch["gate"] = NSNull()
            $0["batch"] = batch
        }, fallbackOwner: "example")
        let otherKey = RunnerObservation.decode(try changed("lockkeeper/gating.json") {
            var source = try #require($0["source"] as? [String: Any])
            source["key"] = "example-other"
            $0["source"] = source
        }, fallbackOwner: "example")
        let pidFallback = RunnerObservation.decode(try changed("lockkeeper/gating.json") {
            var batch = try #require($0["batch"] as? [String: Any])
            batch["id"] = "batch-2"
            $0["batch"] = batch
            var authority = try #require($0["authority"] as? [String: Any])
            authority["pid"] = 86593
            $0["authority"] = authority
        }, fallbackOwner: "example")
        var card = CardContent.service(.connecting)
        card.resources = content(report)
        let stale = queues(report, runner).mergeLastKnown(reason: "stale", ageSeconds: 10)
        let duplicate = QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: [runner, differentBatch])
        for projection in [queues(report, differentBatch), queues(report, otherKey), queues(report, noGate), stale, duplicate] {
            card.queues = projection
            let shown = card.showing(.overview)
            #expect(shown.queues?.merge.allSatisfy { $0.heldPlaces == nil } == true)
            let gate = try #require(shown.resources?.pools.first { $0.id == "gate" })
            #expect(SlotName("slot-gate-86593", in: gate).source == .pool)
        }
        card.queues = queues(report, pidFallback)
        let fallback = card.showing(.overview)
        #expect(fallback.queues?.merge.first?.heldPlaces == nil)
        let gate = try #require(fallback.resources?.pools.first { $0.id == "gate" })
        #expect(SlotName("slot-gate-86593", in: gate).source == .queue)

        card.queues = queues(report, runner)
        var shown = card.showing(.overview)
        shown.resources?.lastKnown = true
        shown = shown.showing(.overview)
        #expect(shown.queues?.merge.first?.heldPlaces == nil)
        let staleGate = try #require(shown.resources?.pools.first { $0.id == "gate" })
        #expect(staleGate.lockkeeperGateOwners == nil)
    }

    @Test func lastRedShowsTheFailedBatchTestsAndRejectedBranchEvenWhenLastKnown() throws {
        let reading = RunnerObservation.read(fixtureURL("lockkeeper/after-red.json"))
        let content = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [reading])
        let queue = try #require(content.merge.first)
        let lines = try #require(QueuesView.lastRedLines(queue))
        #expect(lines.heading == "Last failed batch batch-1 · 10 s ago")
        #expect(Array(lines.testIDs) == ["Tests/first", "Tests/second"])
        #expect(lines.more == nil && lines.rejection == "Rejected slice/first")
        #expect(queue.items.isEmpty && QueuesView.attentionCount(queue) == nil)
        #expect(QueuesView.accessibilityText(queue).contains(lines.spoken.joined(separator: ", ")))

        let stale = try #require(content.mergeLastKnown(reason: "stale", ageSeconds: 31).merge.first)
        #expect(QueuesView.staleMark(stale) != nil)
        #expect(stale.lastRed == queue.lastRed && stale.lastRedAgeSeconds == 41)
        #expect(QueuesView.lastRedLines(stale)?.heading == "Last failed batch batch-1 · 41 s ago")

        let idle = RunnerObservation.read(fixtureURL("lockkeeper/idle.json"))
        let idleContent = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [idle])
        #expect(QueuesView.lastRedLines(try #require(idleContent.merge.first)) == nil)
    }

    @Test func lastRedRendersThreeVerbatimIDsAndExportsTheWholeList() throws {
        let longID = "Tests/" + String(repeating: "LongTestId", count: 20)
        let ids = ["Tests/first", longID, "Tests/third", "Tests/fourth", "Tests/fifth"]
        let data = try changed("lockkeeper/after-red.json") { object in
            var lastRed = try #require(object["last_red"] as? [String: Any])
            lastRed["failing_tests"] = ids
            lastRed["rejected"] = NSNull()
            object["last_red"] = lastRed
        }
        let runner = RunnerObservation.decode(data, fallbackOwner: "fixture")
        let content = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [runner])
        let queue = try #require(content.merge.first)
        let lines = try #require(QueuesView.lastRedLines(queue))
        #expect(Array(lines.testIDs) == Array(ids.prefix(3)))
        #expect(lines.more == "2 more" && lines.rejection == "No branch rejected")
        let speech = QueuesView.accessibilityText(queue)
        #expect(speech.contains(longID) && !speech.contains("Tests/fourth"))

        let export = try content.json()
        let decoded = try JSONDecoder().decode(QueuesContent.self, from: export)
        #expect(decoded == content)
        var object = try #require(JSONSerialization.jsonObject(with: export) as? [String: Any])
        var merge = try rows(object, "merge")
        let lastRed = try #require(merge[0].removeValue(forKey: "lastRed") as? [String: Any])
        #expect(lastRed["failingTests"] as? [String] == ids)
        #expect(Set(lastRed.keys) == ["at", "batch", "failingTests"])
        merge[0].removeValue(forKey: "lastRedAgeSeconds")
        object["merge"] = merge
        let prior = try JSONDecoder().decode(QueuesContent.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(prior.merge.first?.lastRed == nil)
    }

    @Test func lastRedLabelsAndRemainderUseEachLanguage() throws {
        let runner = RunnerObservation.read(fixtureURL("lockkeeper/after-red.json"))
        let content = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [runner])
        let queue = try #require(content.merge.first)
        let expectedCounts = [("1 more", "2 more"), ("1 más", "2 más"), ("1 weiterer Test", "2 weitere Tests"),
                              ("1 autre test", "2 autres tests"), ("ほか 1 件", "ほか 2 件")]
        for (language, count) in zip(languages, expectedCounts) {
            for key in ["queues.red.batch", "queues.red.age", "queues.red.rejected", "queues.red.noneRejected"] {
                #expect(PreviewStrings.text(key, language: language) != key)
            }
            let lines = try #require(QueuesView.lastRedLines(queue, language: language))
            #expect(lines.heading.contains("batch-1") && lines.rejection.contains("slice/first"))
            #expect(Array(lines.testIDs) == ["Tests/first", "Tests/second"])
            #expect(ResourceText.count("queues.more", 1, language: language) == count.0)
            #expect(ResourceText.count("queues.more", 2, language: language) == count.1)
        }
    }

    @Test func batchElapsedUsesPublicationAgeOnlyWhileCurrent() throws {
        let file = fixtureURL("lockkeeper/gating.json")
        func reading(_ at: Double) -> QueuesContent {
            QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil,
                          runners: [RunnerObservation.read(file, clock: BatchClock(seconds: at))])
        }
        let current = try #require(reading(1130).merge.first)
        #expect(QueuesView.batchLine(current) == "Batch batch-1 · full · 1 member · run · 40 s")
        #expect(QueuesView.staleMark(current) == nil)

        let expired = try #require(reading(1220).merge.first)
        let later = try #require(reading(1250).merge.first)
        let stale = try #require(reading(1130).mergeLastKnown(reason: "stale", ageSeconds: 130).merge.first)
        for queue in [expired, later, stale] {
            #expect(QueuesView.batchLine(queue) == "Batch batch-1 · full · 1 member · run · 10 s")
            #expect(QueuesView.staleMark(queue) != nil)
            #expect(QueuesView.accessibilityText(queue).contains("Batch batch-1 · full · 1 member · run · 10 s"))
        }
        let large = RunnerPublication.Batch.Gate(stage: "run", startedAt: 1090, elapsedSeconds: Double(Int.max))
        #expect(large.seconds(publicationAge: 30) == Int.max)
    }

    @Test func batchMembersKeepProducerOrderAndOnlyAppearOnce() throws {
        let data = try changed("lockkeeper/gating.json") { object in
            var batch = try #require(object["batch"] as? [String: Any])
            batch["members"] = ["slice/fourth", "slice/first", "slice/absent", "slice/third", "slice/fifth", "slice/first"]
            batch["gate"] = NSNull()
            object["batch"] = batch
            var items = try #require(object["items"] as? [[String: Any]])
            for branch in ["slice/third", "slice/fourth", "slice/fifth"] {
                var member = items[0]
                member["branch"] = branch
                items.append(member)
            }
            object["items"] = items
        }
        let reading = RunnerObservation.decode(data, fallbackOwner: "fixture")
        let shown = QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: [reading])
        let queue = try #require(shown.merge.first)
        #expect(queue.rows.batch.map(\.item.branch) == ["slice/fourth", "slice/first", "slice/third", "slice/fifth"])
        #expect(queue.rows.batch.map(\.item.state) == ["gating", "gating", "gating", "gating"])
        #expect(queue.rows.held.map(\.item.branch) == ["slice/second"])
        #expect(queue.renderedItemCount == QueuesView.renderedItemLimit + 1)
        #expect(QueuesView.itemLimits([queue]) == [4])
        #expect(queue.branchCount == 5)
        #expect(QueuesView.batchLine(queue) == "Batch batch-1 · full · 4 members · Gate not running")
        #expect(MergeQueueColumn.summary(queue).contains("full · Gate not running · 5 more branches below"))
    }

    @Test func runnerRowsFollowPublishedPrecedenceAndKeepExactWaitingPlaces() throws {
        let data = try changed("lockkeeper/gating.json") { object in
            var items = try #require(object["items"] as? [[String: Any]])
            for branch in ["slice/third", "slice/fourth", "slice/other", "slice/non-member"] {
                var item = items[0]
                item["branch"] = branch
                item["state"] = "queued"
                item["position"] = 99
                item["member"] = branch != "slice/non-member"
                items.append(item)
            }
            object["items"] = items
            object["waiting"] = ["slice/fourth", "slice/first", "slice/non-member", "slice/fourth", "slice/third"]
            object["held"] = [
                ["branch": "slice/third", "behind": "slice/first"],
                ["branch": "slice/missing", "behind": "slice/first"],
                ["branch": "slice/second", "behind": "topic/not-a-member"],
                ["branch": "slice/second", "behind": "ignored"],
            ]
        }
        let runner = RunnerObservation.decode(data, fallbackOwner: "fixture")
        let content = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [runner])
        let queue = try #require(content.merge.first)
        let rows = queue.rows
        #expect(rows.batch.map(\.item.branch) == ["slice/first"])
        #expect(rows.waiting.map(\.item.branch) == ["slice/fourth", "slice/third"])
        #expect(rows.held.map(\.item.branch) == ["slice/second"])
        #expect(rows.other.map(\.item.branch) == ["slice/other"])
        #expect(queue.branchCount == 5)
        #expect(QueuesView.itemLimits([queue]) == [5])
        #expect(rows.waiting.map { QueuesView.rowDetail($0, in: queue) } == ["place 1", "place 5"])
        let held = try #require(rows.held.first)
        #expect(QueuesView.rowDetail(held, in: queue) == "Held behind topic/not-a-member")
        #expect(QueuesView.accessibilityText(held, in: queue).contains("Held behind topic/not-a-member"))
        let waiting = try #require(rows.waiting.first)
        #expect(QueuesView.accessibilityText(waiting, in: queue).contains("place 1"))
        #expect((rows.batch + rows.other).allSatisfy { QueuesView.rowDetail($0, in: queue) == nil })
        #expect(QueuesView.orderLine(queue) == nil)

        let stale = try #require(content.mergeLastKnown(reason: "stale", ageSeconds: 1).merge.first)
        #expect(stale.waiting == queue.waiting && stale.held == queue.held)
        #expect(stale.lastKnown)
    }

    @Test func anEmptyWaitingListStillPublishesOrderAndOldExportsKeepTheirFallback() throws {
        let data = try changed("lockkeeper/gating.json") { object in
            var items = try #require(object["items"] as? [[String: Any]])
            for index in items.indices { items[index]["position"] = NSNull() }
            object["items"] = items
        }
        let runner = RunnerObservation.decode(data, fallbackOwner: "fixture")
        let content = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [runner])
        let queue = try #require(content.merge.first)
        #expect(queue.waiting == [] && queue.rows.waiting.isEmpty)
        #expect(QueuesView.orderLine(queue) == nil)
        #expect(QueuesView.accessibilityText(queue).contains("order not published") == false)
        #expect(try JSONDecoder().decode(QueuesContent.self, from: content.json()) == content)

        var object = try #require(JSONSerialization.jsonObject(with: content.json()) as? [String: Any])
        var oldRows = try rows(object, "merge")
        oldRows[0].removeValue(forKey: "waiting")
        oldRows[0].removeValue(forKey: "held")
        object["merge"] = oldRows
        let old = try JSONDecoder().decode(QueuesContent.self, from: JSONSerialization.data(withJSONObject: object))
        let oldQueue = try #require(old.merge.first)
        #expect(oldQueue.waiting == nil && oldQueue.held == nil)
        #expect(QueuesView.orderLine(oldQueue) == "order not published")
    }

    @Test func waitingAndHeldLabelsUseAllFiveLanguagesAndKeepBehindName() throws {
        let runner = RunnerObservation.read(fixtureURL("lockkeeper/gating.json"))
        let content = QueuesContent(pools: nil, poolFailure: nil, poolAgeSeconds: nil, runners: [runner])
        let queue = try #require(content.merge.first)
        let held = try #require(queue.rows.held.first)
        let waiting = QueuesContent.MergeRow(item: held.item, group: .waiting(2))
        for language in languages {
            for key in ["queues.waiting.title", "queues.held.title", "queues.held.behind"] {
                #expect(PreviewStrings.text(key, language: language) != key)
            }
            let speech = QueuesView.accessibilityText(held, in: queue, language: language)
            #expect(speech.contains("slice/first"))
            #expect(QueuesView.rowDetail(waiting, in: queue, language: language) == ResourceText.count("queues.position", 2, language: language))
        }
    }

    @Test func batchesRoundTripAndPreviousExportsWithoutBatchStillRead() throws {
        let runner = RunnerObservation.read(fixtureURL("lockkeeper/gating.json"))
        let source = QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: [runner])
        let data = try source.json()
        #expect(try JSONDecoder().decode(QueuesContent.self, from: data) == source)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var oldRows = try rows(object, "merge")
        let batch = try #require(oldRows[0].removeValue(forKey: "batch") as? [String: Any])
        #expect(batch["base"] as? String == String(repeating: "c", count: 40))
        #expect(batch["tip"] as? String == String(repeating: "d", count: 40))
        object["merge"] = oldRows
        let previous = try JSONDecoder().decode(QueuesContent.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(previous.merge.first?.batch == nil)
        #expect(previous.merge.first?.items == source.merge.first?.items)
    }

    @Test func queueFitMeasuresTheBatchLineAndKeepsTierAndStageWhenFolded() throws {
        let runner = RunnerObservation.read(fixtureURL("lockkeeper/gating.json"))
        let batch = QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: [runner])
        let queue = try #require(batch.merge.first)
        var plain = batch
        // Use the same fully visible branch population, so only the batch header changes height.
        plain.merge[0].batch = nil
        func height(_ content: QueuesContent, drawn: MergeQueueColumn.Candidate) throws -> CGFloat {
            let renderer = ImageRenderer(content: MergeQueueColumn(content: content, width: 650, drawn: drawn).frame(width: 650))
            return try #require(renderer.nsImage).size.height
        }
        let expanded = try #require(MergeQueueColumn.candidates(batch.merge).first)
        let line = ImageRenderer(content: Text("Batch").typeStyle(.body))
        let lineHeight = try #require(line.nsImage).size.height
        let added = try height(batch, drawn: expanded) - height(plain, drawn: expanded)
        #expect(abs(added - lineHeight - QueuesView.spacing) <= 1)
        #expect(try height(batch, drawn: .folded([0])) == height(plain, drawn: .folded([0])))
        #expect(MergeQueueColumn.summary(queue).contains("runner: running · 0.1.0 · published 0 s ago · full · run"))
    }

    @Test func batchLabelsHaveFiveTranslationsAndKeepTierAndStageVerbatim() throws {
        let runner = RunnerObservation.read(fixtureURL("lockkeeper/gating.json"))
        let shown = QueuesContent(pools: nil, poolFailure: "notObserved", poolAgeSeconds: nil, runners: [runner])
        let queue = try #require(shown.merge.first)
        for language in languages {
            for key in ["queues.batch.id", "queues.batch.members", "queues.batch.notGating"] {
                #expect(PreviewStrings.text(key, language: language) != key)
            }
            let line = try #require(QueuesView.batchLine(queue, language: language))
            #expect(line.components(separatedBy: " · ").dropFirst().first == "full")
            #expect(line.components(separatedBy: " · ").dropLast().last == "run")
        }
    }

    @Test func onlyNamedRunnersKeepTheirOwnStates() throws {
        let shown = queues(nil, runner())
        #expect(shown.mergeState == "observed" && shown.mergeReason == nil)
        #expect(shown.merge.map(\.owner) == ["lvla"])
        let lvla = try #require(shown.merge.first)
        #expect(QueuesView.ownerName(lvla.owner) == "LVLA")
        #expect(lvla.state == "observed" && lvla.reason == nil && !lvla.lastKnown)
        #expect(lvla.runnerState == "running" && lvla.ageSeconds == 0)
        #expect(lvla.memberCount == 6 && lvla.membershipComplete == true && lvla.ownerErrors == 0)
        #expect(lvla.items.map(\.state) == ["gating", "needs-intervention", "held", "queued", "conflict", "unknown"])
        #expect(lvla.items[4].detail == "Packages/Scenes/Kettle/NOTES.md")
        #expect(lvla.items[0].submittedCommit == String(repeating: "01", count: 20))
        #expect(lvla.items.allSatisfy { $0.position == nil && QueuesView.position($0) == "order not published" })
        #expect(QueuesView.membership(lvla) == "6 branches in queue")
        #expect(QueuesView.itemLimits(shown.merge) == [6])

        let altered = queues(nil, RunnerObservation.decode(try changed("lockkeeper/mixed.json") { object in
            var source = try #require(object["source"] as? [String: Any])
            source["key"] = "tidepool"; object["source"] = source
            var items = try rows(object, "items")
            items[0]["member"] = false
            items[1]["position"] = 2; items[2]["position"] = "soon"; items[3]["position"] = 0; items[3]["detail"] = "\n"
            items[5]["state"] = "defrosting"
            object["items"] = items
        }, fallbackOwner: "tidepool"))
        let other = try #require(altered.merge.first)
        #expect(altered.merge.map(\.owner) == ["tidepool"] && QueuesView.ownerName(other.owner) == "tidepool")
        #expect(other.items.map(\.branch) == Array(lvla.items.dropFirst()).map(\.branch))
        #expect(other.items.map(\.position) == [2, nil, nil, nil, nil] && other.items[2].detail == nil)
        #expect(QueuesView.position(other.items[0]) == "place 2" && other.items.last?.state == "defrosting")
    }

    @Test func withoutRunnersTheExportListsOnlyResourceWaits() async throws {
        let bare = await client(pools: Script([.success(try fixture("pools-full.json"))])).observe().queues
        #expect(bare.merge.isEmpty && bare.mergeItemCount == 0)
        #expect(bare.resourceState == "observed" && bare.waits.count == 6)
        let exported = try JSONDecoder().decode(QueuesContent.self, from: bare.json())
        #expect(exported.merge.isEmpty && exported.waits == bare.waits)
        #expect(QueuesContent.notObserved.merge.isEmpty && QueuesContent.notObserved.resourceReason == "notObserved")
    }

    // MARK: A queue says what is not published once (S-45)
    /// How many times `part` is in `text`.
    private func occurrences(_ part: String, in text: String) -> Int { text.components(separatedBy: part).count - 1 }
    private func runnerWithoutWaitingOrder() throws -> RunnerObservation {
        RunnerObservation.decode(try changed("lockkeeper/mixed.json") { $0["waiting"] = nil }, fallbackOwner: "lvla")
    }
    @Test func aQueueWithNoPositionsSaysSoOnceAndNoBranchRepeatsIt() throws {
        let withWaiting = try #require(queues(nil, runner()).merge.first)
        #expect(QueuesView.orderLine(withWaiting) == nil)
        let shown = queues(nil, try runnerWithoutWaitingOrder())
        let lvla = try #require(shown.merge.first)
        let stale = try #require(shown.mergeLastKnown(reason: "stale", ageSeconds: 20).merge.first)
        #expect(lvla.items.count == 6 && lvla.items.allSatisfy { $0.position == nil })
        for queue in [lvla, stale] {
            #expect(QueuesView.orderLine(queue) == "order not published", Comment(rawValue: queue.owner))
            #expect(queue.items.allSatisfy { QueuesView.position($0, in: queue) == nil }, Comment(rawValue: queue.owner))
            #expect(occurrences("order not published", in: QueuesView.accessibilityText(queue)) == 1, Comment(rawValue: queue.owner))
        }
        let idle = queues(nil, RunnerObservation.read(fixtureURL("lockkeeper/idle.json")))
        let empty = try #require(idle.merge.first)
        #expect(empty.state == "observed" && empty.items.isEmpty && QueuesView.orderLine(empty) == nil)
        // The capture the Demonstrate step names: Queues, dark, each queue saying it once under its name.
        var card = FixturePresentation(.active).content
        card.queues = shown
        let png = try NativeCapture.png(card.showing(.queues), appearance: .dark)
        Attachment.record(Attachment(png, named: "queues-order-once-dark.png"))
        #expect(png.count > 10_000)
    }
    @Test func aQueueWithPositionsOnSomeBranchesKeepsTheMarkerOnTheOthersOnly() throws {
        let mixed = queues(nil, RunnerObservation.decode(try changed("lockkeeper/mixed.json") { object in
            var items = try rows(object, "items")
            items[1]["position"] = 2
            object["items"] = items
            object["waiting"] = nil
        }, fallbackOwner: "lvla"))
        let lvla = try #require(mixed.merge.first)
        #expect(lvla.items.map(\.position) == [nil, 2, nil, nil, nil, nil])
        #expect(QueuesView.orderLine(lvla) == nil)
        #expect(lvla.items.map { QueuesView.position($0, in: lvla) } == ["order not published", "place 2", "order not published", "order not published", "order not published", "order not published"])
        #expect(QueuesView.accessibilityText(lvla.items[1], in: lvla) == "slice/s38-quay-lights, needs-intervention, needs action, place 2")
        #expect(!QueuesView.accessibilityText(lvla).contains("order not published"))
    }

    @Test func aStaleQueueHasOneStaleMarkOnItsHeaderAndNoneOnItsItems() throws {
        // The queue report kept as last known after a read 40 seconds ago: every queue shows its last word.
        let stale = queues(nil, runner()).mergeLastKnown(reason: "stale", ageSeconds: 40)
        let lvla = stale.merge[0]
        #expect(lvla.state == "unknown" && lvla.lastKnown && lvla.reason == "stale" && lvla.ageSeconds == 40)
        // The mark is the symbol, the word and the age; the status line no longer repeats the whole sentence.
        #expect(QueuesView.staleMark(lvla) == "Stale, 40 s old" && QueuesView.staleSymbol == FreshnessStrip.symbol(SourceAge.stale))
        #expect(QueuesView.status(lvla) == "runner: running · 0.1.0")
        let header = QueuesView.accessibilityText(lvla)
        #expect(occurrences("Stale", in: header) == 1 && occurrences("40 s", in: header) == 1, Comment(rawValue: header))
        for queue in stale.merge where !queue.items.isEmpty {
            for item in queue.items {
                let row = QueuesView.accessibilityText(item, in: queue)
                #expect(!row.contains("Stale") && !row.contains("last known") && !row.contains("40 s"), Comment(rawValue: row))
                #expect(QueuesView.position(item, in: queue) == nil)
            }
        }
        // A current queue has no mark; one with no last word reads unknown and has none either; an undated one says the word alone.
        let shown = queues(nil, runner())
        #expect(QueuesView.staleMark(shown.merge[0]) == nil)
        let undated = QueuesContent.MergeQueue(owner: "lvla", state: "unknown", reason: "stale", runnerState: nil, lastKnown: true, ageSeconds: nil,
                                               membershipComplete: nil, memberCount: nil, items: [], ownerErrors: 0)
        #expect(QueuesView.staleMark(undated) == "Stale" && QueuesView.status(undated) == "runner state not published")
    }
    @Test func anUnreadableQueueSourceReadsUnknownNotUnpublished() throws {
        let failed = RunnerObservation(owner: "lvla", publication: nil, reason: "publication_unreadable", ageSeconds: nil)
        let unread = queues(nil, failed)
        let queue = try #require(unread.merge.first)
        #expect(queue.state == "unknown" && !queue.lastKnown && queue.items.isEmpty)
        #expect(QueuesView.orderLine(queue) == nil && QueuesView.staleMark(queue) == nil)
        #expect(QueuesView.status(queue).hasPrefix("Unknown · "))
        #expect(!QueuesView.accessibilityText(queue).contains("order"))
    }
    @Test func aBranchsSpokenTextLeavesOutTheQueueWideSentenceAndTheExportDoesNotMove() throws {
        let shown = queues(nil, runner())
        let stale = queues(nil, runner()).mergeLastKnown(reason: "stale", ageSeconds: 40)
        for content in [shown, stale] {
            for queue in content.merge {
                for item in queue.items {
                    let row = QueuesView.accessibilityText(item, in: queue)
                    #expect(row.hasPrefix(item.branch + ", " + item.state), Comment(rawValue: row))
                    for sentence in [QueuesView.orderLine(queue), QueuesView.staleMark(queue), QueuesView.status(queue)].compactMap({ $0 }) {
                        #expect(!row.contains(sentence), Comment(rawValue: "\(row) / \(sentence)"))
                    }
                }
            }
        }
        // Spoken text stays out of the export. The stored runner and item facts read back as themselves.
        let data = try shown.json()
        #expect(try JSONDecoder().decode(QueuesContent.self, from: data) == shown)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let merge = try rows(object, "merge")
        let queueKeys: Set<String> = ["owner", "state", "reason", "runnerState", "lastKnown", "ageSeconds", "membershipComplete", "memberCount", "items", "ownerErrors",
                                     "runnerPID", "runnerVersion", "waiting", "held", "proseLane"]
        #expect(merge.allSatisfy { Set($0.keys).isSubset(of: queueKeys) })
        let itemKeys: Set<String> = ["kind", "branch", "submittedCommit", "state", "detail", "position", "needsAttention"]
        #expect(try merge.flatMap { try rows($0, "items") }.allSatisfy { Set($0.keys).isSubset(of: itemKeys) })
        #expect(!String(decoding: data, as: UTF8.self).contains("order not published"))
    }
    @Test func theHeaderLineAndTheStaleMarkExistInFiveLanguages() throws {
        let shown = queues(nil, try runnerWithoutWaitingOrder()).mergeLastKnown(reason: "expired", ageSeconds: 20_884), lastKnown = shown.merge[0]
        for language in languages {
            let bundle = PreviewStrings.bundle(language)
            for key in ["queues.position.unpublished", "queues.stale", "queues.stale.undated"] {
                #expect(bundle.localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: "\(language) \(key)"))
            }
            #expect(QueuesView.orderLine(lastKnown, language: language) == PreviewStrings.text("queues.position.unpublished", language: language))
            let mark = try #require(QueuesView.staleMark(lastKnown, language: language))
            #expect(mark.contains(ResourceText.age(20_884, language: language)) && !mark.contains("%"), Comment(rawValue: "\(language) \(mark)"))
            if language != "en" { #expect(mark != QueuesView.staleMark(lastKnown), Comment(rawValue: language)) }
        }
    }
    // MARK: A branch that needs him no longer looks queued (S-46)
    /// A queue of `states`, one branch each, as the owner lists them.
    private func queue(_ states: [String]) -> QueuesContent.MergeQueue {
        QueuesContent.MergeQueue(owner: "lvla", state: "observed", reason: nil, runnerState: "running", lastKnown: false, ageSeconds: 12,
                                 membershipComplete: true, memberCount: states.count,
                                 items: states.enumerated().map { index, state in
                                     QueuesContent.MergeItem(kind: "merge", branch: "slice/s\(index)", submittedCommit: nil, state: state, detail: nil, position: nil)
                                 }, ownerErrors: 0)
    }
    @Test func theBranchesThatNeedHimCarryTheRoleSymbolAndGlossAndTheRestDoNot() throws {
        #expect(QueuesContent.attentionStates == ["needs-intervention", "conflict"])
        let shown = queues(nil, runner())
        let items = shown.merge.flatMap(\.items)
        let marked = items.filter(\.needsAttention).map(\.state)
        #expect(marked == ["needs-intervention", "conflict"])
        for item in items {
            let needs = ["needs-intervention", "conflict"].contains(item.state)
            #expect(item.needsAttention == needs && QueuesView.stateRole(item) == (needs ? .attention : .text), Comment(rawValue: item.state))
            let mark = QueuesView.attentionMark(item)
            #expect((mark != nil) == needs, Comment(rawValue: item.state))
            if let mark { #expect(mark.symbol == QueuesView.attentionSymbol && mark.text == "needs action") }
        }
        for word in ["queued", "gating", "held"] {
            let item = try #require(items.first { $0.state == word })
            #expect(!item.needsAttention && QueuesView.attentionMark(item) == nil && QueuesView.stateRole(item) == .text, Comment(rawValue: word))
        }
        #expect(NSImage(systemSymbolName: QueuesView.attentionSymbol, accessibilityDescription: nil) != nil)
        #expect(QueuesView.attentionSymbol != QueuesView.staleSymbol)
    }
    @Test func anInventedStateWordIsShownVerbatimAndNeutral() throws {
        // A word Control has never seen, and near misses of the two on the list, are neither alarming nor hidden.
        let odd = queue(["rebasing-again", "Conflict", "needs_intervention", "needs-intervention-soon", ""])
        for item in odd.items {
            #expect(!item.needsAttention && QueuesView.stateRole(item) == .text && QueuesView.attentionMark(item) == nil, Comment(rawValue: item.state))
            #expect(QueuesView.stateWord(item) == item.state)
            #expect(QueuesView.accessibilityText(item, in: odd).hasPrefix(item.branch + ", " + item.state))
        }
        #expect(QueuesView.attentionCount(odd) == nil)
    }
    @Test func attentionReordersNoBranch() throws {
        let shown = queues(nil, runner())
        // The same report with every state made ordinary: the branches stand in the same order in every queue.
        let calm = queues(nil, try RunnerObservation.decode(try changed("lockkeeper/mixed.json") { object in
            let text = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
                .replacingOccurrences(of: "\"needs-intervention\"", with: "\"queued\"").replacingOccurrences(of: "\"conflict\"", with: "\"queued\"")
            object = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }, fallbackOwner: "lvla"))
        #expect(calm.merge.flatMap(\.items).allSatisfy { !$0.needsAttention })
        #expect(shown.merge.map { $0.items.map(\.branch) } == calm.merge.map { $0.items.map(\.branch) })
        #expect(shown.merge.map(\.owner) == calm.merge.map(\.owner))
        // A queue whose first branch is ordinary and last needs him keeps that order.
        #expect(queue(["queued", "held", "conflict"]).items.map(\.state) == ["queued", "held", "conflict"])
    }
    @Test func theGlossStandsBesideTheOwnersWordAndTheExportCarriesNeedsAttention() throws {
        let shown = queues(nil, runner())
        let lvla = shown.merge[0], item = lvla.items[1]
        #expect(item.state == "needs-intervention")
        for language in languages {
            let gloss = PreviewStrings.text("queues.attention.gloss", language: language)
            #expect(QueuesView.stateWord(item) == "needs-intervention" && QueuesView.attentionMark(item, language: language)?.text == gloss)
            #expect(QueuesView.accessibilityText(item, in: lvla, language: language) == "slice/s38-quay-lights, needs-intervention, " + gloss,
                    Comment(rawValue: language))
            if language != "en" { #expect(gloss != "needs action" && !gloss.contains("needs-intervention"), Comment(rawValue: language)) }
        }
        let data = try shown.json()
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let exported = try rows(object, "merge").flatMap { try rows($0, "items") }
        #expect(exported.count == shown.mergeItemCount && exported.allSatisfy { $0["needsAttention"] is Bool })
        #expect(exported.filter { $0["needsAttention"] as? Bool == true }.compactMap { $0["state"] as? String } == ["needs-intervention", "conflict"])
        #expect(try JSONDecoder().decode(QueuesContent.self, from: data) == shown)
        // An export written before S-46 has no `needsAttention`; it still reads, and the list decides, not the file.
        var older = object
        older["merge"] = try rows(object, "merge").map { queue in
            var queue = queue
            queue["items"] = try rows(queue, "items").map { var item = $0; item["needsAttention"] = nil; return item }
            return queue
        }
        let reread = try JSONDecoder().decode(QueuesContent.self, from: try JSONSerialization.data(withJSONObject: older))
        #expect(reread == shown)
        var lying = object
        lying["merge"] = try rows(object, "merge").map { queue in
            var queue = queue
            queue["items"] = try rows(queue, "items").map { var item = $0; item["needsAttention"] = true; return item }
            return queue
        }
        #expect(try JSONDecoder().decode(QueuesContent.self, from: try JSONSerialization.data(withJSONObject: lying)) == shown)
    }
    @Test func theComposedLabelSaysAttentionInSymbolAndTextWithColourRemoved() throws {
        // Take the colour away and what is left on the row is the symbol and the gloss; on an ordinary row there is neither.
        let shown = queues(nil, runner())
        let lvla = shown.merge[0]
        for item in lvla.items {
            let mark = QueuesView.attentionMark(item)
            let spoken = QueuesView.accessibilityText(item, in: lvla)
            if item.needsAttention {
                let mark = try #require(mark)
                #expect(!mark.symbol.isEmpty && spoken.contains(mark.text), Comment(rawValue: spoken))
            } else {
                #expect(mark == nil && !spoken.contains("needs action"), Comment(rawValue: spoken))
            }
        }
        #expect(QueuesView.accessibilityText(lvla).contains("2 branches need action"))
        // The view draws both as a label in the attention role, beside the owner's word.
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: repository.appendingPathComponent("Apps/Control/QueuesView.swift"), encoding: .utf8)
        #expect(source.contains("Label(mark.text, systemImage: mark.symbol).typeStyle(.body).foregroundStyle(Palette.attention.color)"))
        #expect(source.contains("Label(count, systemImage: Self.attentionSymbol).typeStyle(.body).foregroundStyle(Palette.attention.color)"))
        // The capture the Demonstrate step names: Queues, dark, the two branches that need him standing out.
        var card = FixturePresentation(.active).content
        card.queues = shown
        let png = try NativeCapture.png(card.showing(.queues), appearance: .dark)
        Attachment.record(Attachment(png, named: "queues-attention-dark.png"))
        #expect(png.count > 10_000)
    }
    @Test func theHeaderCountIsAbsentAtNoneAndPluralCorrectAtOneAndThree() throws {
        let none = queue(["queued", "gating", "held"]), one = queue(["queued", "conflict", "held"])
        let three = queue(["needs-intervention", "queued", "conflict", "needs-intervention"])
        let expected: [String: (one: String, three: String)] = [
            "en": ("1 branch needs action", "3 branches need action"),
            "es": ("1 rama requiere acción", "3 ramas requieren acción"),
            "de": ("1 Branch braucht einen Eingriff", "3 Branches brauchen einen Eingriff"),
            "fr": ("1 branche demande une action", "3 branches demandent une action"),
            "ja": ("対応が必要なブランチ 1 件", "対応が必要なブランチ 3 件"),
        ]
        for language in languages {
            let bundle = PreviewStrings.bundle(language)
            for key in ["queues.attention.gloss", "queues.attention.count"] {
                #expect(bundle.localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: "\(language) \(key)"))
            }
            let words = try #require(expected[language])
            #expect(QueuesView.attentionCount(none, language: language) == nil)
            #expect(QueuesView.attentionCount(one, language: language) == words.one, Comment(rawValue: language))
            #expect(QueuesView.attentionCount(three, language: language) == words.three, Comment(rawValue: language))
            #expect(occurrences(words.three, in: QueuesView.accessibilityText(three, language: language)) == 1)
            #expect(!QueuesView.accessibilityText(none, language: language).contains(words.one))
        }
        // The count is of every branch the queue lists, not only those a capture has room for.
        let long = queue(Array(repeating: "queued", count: 20) + ["conflict"])
        #expect(QueuesView.attentionCount(long) == "1 branch needs action")
    }
    // MARK: Merge work and resource waits stay apart

    @Test func mergeWorkAndResourceWaitsKeepSeparatePositionsReasonsAndHolders() throws {
        let report = try pools()
        let shown = queues(report, runner())
        // Two kinds, in Core's words, that never share a row.
        #expect(Set(shown.merge.flatMap(\.items).map(\.kind)) == [QueueKind.merge.rawValue])
        #expect(Set(shown.waits.map(\.kind)) == [QueueKind.resource.rawValue])
        #expect(shown.mergeItemCount == 6 && shown.waits.count == 6)
        #expect(Set(shown.waits.map(\.id)).isDisjoint(with: Set(shown.merge.flatMap(\.items).map(\.branch))))

        // A waiting ticket has a place in its own lane and a count served first; a queued branch has neither.
        #expect(shown.waits.map(\.lane) == ["q-short", "q-front", "q", "q", "q", "q-gate"])
        #expect(shown.waits.map(\.lanePosition) == [1, 1, 1, 2, 3, 1])
        #expect(shown.waits.map(\.ahead) == [0, 1, 1, 2, 4, nil])
        #expect(shown.waits.map(\.pool) == ["numbered", "numbered", "numbered", "numbered", "numbered", "gate"])
        #expect(shown.merge.flatMap(\.items).allSatisfy { $0.position == nil })
        #expect(QueuesView.place(shown.waits[0]) == "Short lane · place 1 in its lane · 0 tickets served first")
        #expect(QueuesView.place(shown.waits[1]) == "Front lane · place 1 in its lane · 1 ticket served first")
        #expect(QueuesView.place(shown.waits[4]) == "Main lane · place 3 in its lane · 4 tickets served first")
        // A landing gate keeps no order between its waiters, so none is shown.
        #expect(QueuesView.place(shown.waits[5]) == "Landing-gate lane · place 1 in its lane · no order recorded")
        #expect(QueuesView.lane("q-express") == "q-express")

        // Holders: who holds the pool the ticket waits for, by label.
        #expect(shown.waits[0].holders == content(report).pools[0].claims.compactMap(\.label))
        #expect(shown.waits[5].holders == ["verify-app.sh orchard-merge-queue-runner", "verify-app.sh lantern-merge-queue-runner"])
        #expect(QueuesView.holders(shown.waits[5]) == "Landing gates held by: verify-app.sh orchard-merge-queue-runner, verify-app.sh lantern-merge-queue-runner")
        #expect(QueuesView.holders(shown.waits[0]) == "Build slots held by: verify-app.sh orchard-ios S-12, S-140, verify-app.sh lantern-mac (render) +3")

        // Reasons: the build lease does not record why a ticket still waits. It is shown as not
        // recorded, never inferred from the holders beside it.
        #expect(shown.waits.allSatisfy { $0.reason == nil && $0.reasonSource == "not_recorded" })
        #expect(shown.waits.allSatisfy { QueuesView.waitReason($0) == "Reason not recorded by the build lease" })
        #expect(QueuesView.accessibilityText(shown.waits[5]).hasSuffix(", Reason not recorded by the build lease"))
        #expect(shown.waits[2].workload == "render" && shown.waits[2].alsoNeeds == "render" && shown.waits[3].admission == "exclusive")
        // A ticket whose process is gone is unknown and still counted in its lane.
        #expect(shown.waits[4].state == "unknown" && shown.waits[4].liveness == "absent" && shown.waits[4].lanePosition == 3)
        #expect(shown.waits.map(\.ageSeconds) == [30, 200, 1_200, 650, 10, 50])

        // Nothing is counted twice: the tickets are the lanes' tickets and the physical pools'
        // waiters, once each. The render allowance's waiter is a numbered waiter already.
        #expect(shown.lanes.map(\.id) == ["q-short", "q-front", "q", "q-gate"])
        #expect(shown.lanes.compactMap(\.count).reduce(0, +) == shown.waits.count)
        let rowsShown = content(report)
        #expect(rowsShown.pools.filter { $0.claimKind == "physical" }.compactMap(\.waiting).reduce(0, +) == shown.waits.count)
        let renderTickets = try #require(report.pools[4].waits.tickets), numberedTickets = try #require(report.pools[0].waits.tickets)
        #expect(renderTickets.count == 1 && numberedTickets.contains(renderTickets[0]) && renderTickets[0] == shown.waits[2].id)
        #expect(shown.waits.count + shown.mergeItemCount == 12)
        // UI-gate waiters are not recorded by their owner: named as unrecorded, never as none.
        #expect(shown.unrecordedPools == ["ui", "interactive", "gate-render", "ui-gate-macos", "ui-gate-ios"])

        // If an owner ever records a reason it is shown in the owner's words; anything else is nothing.
        let worded = queues(try PoolReport.decode(try changed("pools-full.json") { object in
            var waits = try #require(object["resource_waits"] as? [String: Any])
            var tickets = try rows(waits, "tickets")
            tickets[0]["blocker"] = "slot"; tickets[0]["blocker_source"] = "ticket"
            tickets[1]["blocker"] = 7; tickets[1]["blocker_source"] = NSNull(); tickets[1]["lane_position"] = 0
            waits["tickets"] = tickets
            var all = try rows(object, "pools")
            all[1]["slots"] = [[String: Any]]()
            var slots = try rows(all[0], "slots")
            var holder = try #require(slots[0]["holder"] as? [String: Any])
            holder["label"] = NSNull(); slots[0]["holder"] = holder
            all[0]["slots"] = slots
            object["pools"] = all; object["resource_waits"] = waits
        }), nil)
        #expect(worded.waits[0].reason == "slot" && worded.waits[0].reasonSource == "ticket")
        #expect(QueuesView.waitReason(worded.waits[0]) == "Reason: slot")
        #expect(worded.waits[1].reason == nil && worded.waits[1].reasonSource == "not_recorded")
        // Only a positive place its source gave is a place, for a ticket as for a branch.
        #expect(worded.waits[1].lanePosition == nil && QueuesView.place(worded.waits[1]) == "Front lane · 1 ticket served first")
        // A holder with no label is named by its slot; a pool with no claim has no holder to name.
        #expect(worded.waits[0].holders.first == "slot-1")
        #expect(worded.waits[5].holders.isEmpty && QueuesView.holders(worded.waits[5]) == "Landing gates: no holder recorded")
    }

    // MARK: Commands and sources

    @Test func commandVectorsAreFixedReadOnlyAndPermitted() throws {
        let adapter = URL(fileURLWithPath: "/a/verification-fleet.py")
        let now = Date(timeIntervalSince1970: 5)
        var config = ResourceObservationConfig(adapter: adapter)
        #expect(config.poolArguments(now: now) == ["-B", adapter.path, "--mode", "pools", "--now", "5.000"])
        // No descriptors, no queue command: the queue report is never asked for.
        config.leaseRoot = URL(fileURLWithPath: "/l"); config.uiGateRoot = URL(fileURLWithPath: "/g")
        config.config = URL(fileURLWithPath: "/c.conf")
        config.machine = machineID; config.boot = bootID
        let poolArguments = config.poolArguments(now: now)
        #expect(poolArguments == ["-B", adapter.path, "--mode", "pools", "--now", "5.000", "--lease-root", "/l", "--ui-gate-root", "/g",
                                  "--config", "/c.conf", "--machine-id", machineID.uuidString.lowercased(), "--boot-id", bootID.uuidString.lowercased()])
        #expect(ProcessExecutor.permits(poolArguments, script: adapter))
        for flag in ["--queue-owners", "--queue-history", "--queue-items"] {
            for mode in ["pools", "studio", "devices"] {
                #expect(!ProcessExecutor.permits(["-B", adapter.path, "--mode", mode, flag, "/q"], script: adapter))
            }
        }
        #expect(!ProcessExecutor.permits(poolArguments + ["--mode", "worker"], script: adapter))
        for mode in ["queues", "worker", "status", "prune", "acquire", "release"] {
            #expect(!ProcessExecutor.permits(["-B", adapter.path, "--mode", mode], script: adapter), Comment(rawValue: mode))
        }
        #expect(!ProcessExecutor.permits(poolArguments, script: URL(fileURLWithPath: "/other.py")))
        #expect(ProcessExecutor.permits(["-B", adapter.path, "--mode", "studio", "--now", "5.000", "--lease-root", "/l", "--queues", "/q"], script: adapter))
        #expect(!ProcessExecutor.permits(["-B", adapter.path, "--mode", "studio", "--ui-gate-root", "/g"], script: adapter))
    }

    @Test func theRealReportsReadAnIsolatedRootWithoutChangingIt() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let lease = root.appendingPathComponent("lease"), gate = root.appendingPathComponent("ui-gate")
        let pid = ProcessInfo.processInfo.processIdentifier, start = try ownStart()
        try write("slots=3\ngate_slots=1\n", to: root.appendingPathComponent("build-lease.conf"))
        try write("\(pid)\nS-04 live label\n\(start)\n", to: lease.appendingPathComponent("slot-1/owner"))
        try write("1796000000\n", to: lease.appendingPathComponent("slot-1/at"))
        try write("verify\n", to: lease.appendingPathComponent("slot-1/reason"))
        try write("build\n", to: lease.appendingPathComponent("slot-1/workload"))
        // slot-2 names a process that cannot exist: it still holds its place.
        try write("999999\nghost\nMon Dec  7 09:00:00 2026\n", to: lease.appendingPathComponent("slot-2/owner"))
        for lane in ["q", "q-front", "q-short", "q-gate"] {
            try FileManager.default.createDirectory(at: lease.appendingPathComponent(lane), withIntermediateDirectories: true)
        }
        try write("\(pid)\n\(start)\nbuild\n", to: lease.appendingPathComponent("q/1796000000-" + String(format: "%07d", pid)))
        try write("\(pid)\nS-04 capture\n", to: gate.appendingPathComponent("excl/owner"))
        let adapter = ObservationConfig.defaultAdapter
        let config = ResourceObservationConfig(adapter: adapter, leaseRoot: lease, uiGateRoot: gate, config: root.appendingPathComponent("build-lease.conf"),
                                               machine: machineID, boot: bootID)
        let reader = ResourceObservationClient(config: config, pools: ProcessExecutor(script: adapter))
        let before = try fingerprint(root)
        let reading = await reader.observe()
        #expect(try fingerprint(root) == before)

        let shown = reading.resources
        #expect(shown.state == "observed" && shown.pools.map(\.id) == ["numbered", "gate", "ui", "interactive", "render", "gate-render", "ui-gate-macos", "ui-gate-ios"])
        let numbered = try #require(shown.pools.first)
        #expect(numbered.capacity == 3 && numbered.capacityOrigin == "configuration" && shown.buildCap == 3)
        #expect(numbered.claims.map(\.id) == ["slot-1", "slot-2"] && numbered.claims.map(\.lease) == ["occupied", "unknown"])
        #expect(numbered.claims[0].label == "S-04 live label" && numbered.claims[0].processID == pid)
        // The dead claim still occupies its place: one free of three, never two.
        #expect(numbered.free == 1 && states(numbered) == ["held", "unconfirmed", "free"] && placeIDs(numbered) == ["slot-1", "slot-2", "slot-3"])
        // The owner lists an idle slot by its own name wherever it names its slots; a landing gate has none until held.
        #expect(shown.pools.map(placeIDs) == [["slot-1", "slot-2", "slot-3"], ["gate#1"], ["slot-ui"], ["slot-interactive"], [], [], ["excl"],
                                              ["ios-1", "ios-2", "ios-3"]])
        #expect(shown.pools.map(states) == [["held", "unconfirmed", "free"], ["free"], ["free"], ["free"], [], [], ["held"], ["free", "free", "free"]])
        #expect(numbered.waiting == 1)
        #expect(shown.pools[1].capacity == 1 && shown.pools[1].claims.isEmpty && shown.pools[1].free == 1)
        #expect(shown.pools[6].claims.map(\.label) == ["S-04 capture"])
        #expect(shown.pools[7].capacity == 3 && shown.pools[7].capacityOrigin == "follows_build_lease")
        #expect(reading.queues.waits.count == 1 && reading.queues.waits[0].lane == "q" && reading.queues.waits[0].lanePosition == 1)
        #expect(reading.queues.waits[0].holders == ["S-04 live label", "ghost"] && reading.queues.waits[0].reason == nil)
        #expect(reading.queues.mergeState == "observed" && reading.queues.merge.isEmpty)

        // The owners' records are gone: every pool unknown, no free place, no tile. Not idle.
        try FileManager.default.removeItem(at: lease); try FileManager.default.removeItem(at: gate)
        let afterRemoval = try fingerprint(root)
        let missing = await ResourceObservationClient(config: config, pools: ProcessExecutor(script: adapter)).observe()
        #expect(try fingerprint(root) == afterRemoval)
        #expect(missing.resources.state == "observed" && missing.resources.pools.count == 8)
        #expect(missing.resources.pools.allSatisfy { $0.state == "unknown" && $0.free == nil && ResourceRowsContent.places($0).isEmpty })
        #expect(missing.queues.merge.isEmpty)
    }

    // MARK: Service, launcher and window

    @Test func theServiceCarriesPoolsAndQueuesAndStillReadsAnOlderSnapshot() async throws {
        let reading = ResourceReading(resources: content(try pools()), queues: queues(try pools(), runner()))
        let host = ControlServiceHost(observer: IdleStudio(), pause: { try? await Task.sleep(for: .seconds(3600)) },
                                      resources: FixedResources(reading: reading))
        guard case .connected(let snapshot) = await ServiceConnection(endpoint: host).fetch() else { Issue.record("not connected"); return }
        #expect(snapshot.resources == reading)
        let card = CardContent.service(.connected(snapshot))
        #expect(card.resources == reading.resources && card.queues == reading.queues && card.destination == .automatic)
        // The window opens on the pools when they are observed, on what the launch asked for when it
        // asked, and on what was picked once someone picks.
        #expect(ServiceStudioView.shown(card, requested: nil, picked: nil) == card.showing(.overview))
        // Since S-65 the queues are a capture region, not a place: a window asked for them opens the one screen.
        #expect(ServiceStudioView.shown(card, requested: .queues, picked: nil) == card.showing(.overview))
        #expect(ServiceStudioView.shown(card, requested: .queues, picked: .inspector).destination == .inspector)
        let model = ServiceModel(connection: ServiceConnection(endpoint: host))
        await model.refresh()
        #expect(model.content.resources == reading.resources)
        let renderer = ImageRenderer(content: ServiceStudioView(model: model, requested: .queues))
        renderer.scale = 1
        #expect(try NativeCapture.encode(renderer.nsImage).count > 10_000)
        await host.stopObserving()
        // A service that observes neither sends neither, and its card is the card as it was.
        let plain = ControlServiceHost(observer: IdleStudio(), pause: { try? await Task.sleep(for: .seconds(3600)) })
        guard case .connected(let without) = await ServiceConnection(endpoint: plain).fetch() else { Issue.record("not connected"); return }
        let plainCard = CardContent.service(.connected(without))
        #expect(without.resources == nil && plainCard.resources == nil && plainCard.queues == nil)
        // Since S-115 its window still opens on the board, which says the places are not observed.
        #expect(plainCard.showing(nil) == plainCard && Destination.initial(plainCard, requested: nil) == .overview)
        #expect(ServiceStudioView.shown(plainCard, requested: nil, picked: nil).resources == .notObserved)
        await plain.stopObserving()

        // The wire round-trips the reading and still reads what a service built before this slice sends.
        let coded = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(ServiceSnapshot.self, from: coded) == snapshot)
        var older = try #require(JSONSerialization.jsonObject(with: coded) as? [String: Any])
        older["resources"] = nil
        let decoded = try JSONDecoder().decode(ServiceSnapshot.self, from: JSONSerialization.data(withJSONObject: older))
        #expect(decoded.resources == nil && decoded.revision == snapshot.revision && decoded.studio == snapshot.studio)
        #expect(try JSONDecoder().decode(ResourceReading.self, from: JSONEncoder().encode(ResourceReading.notObserved)) == .notObserved)

        // Which part the window shows first: what was asked for, else the pools when they are observed.
        #expect(Destination.initial(card, requested: nil) == .overview && Destination.initial(card, requested: .queues) == .overview)
        #expect(Destination.initial(plainCard, requested: .inspector) == .inspector)
        // A window that runs the Worker link opens on the board too (S-115): the link's setup is one selection away in Machines.
        var linked = card
        let identity = LinkIdentityContent(.ready(LinkIdentity(fingerprint: try PublicKeyFingerprint(sha256: String(repeating: "ab", count: 32)),
                                                               machine: MachineIdentity(installationID: machineID), instanceID: bootID,
                                                               startCounter: 1, certificate: Data())))
        linked.link = LinkPanelContent(link: LinkSnapshot(state: "stopped", port: 0, startCounter: nil, error: nil, identity: identity,
                                                          pairing: PairingContent(records: [], events: [], now: Date(timeIntervalSince1970: 0)),
                                                          workers: WorkerContent(workers: [], capacity: CapacityGrouping(studioPlaces: nil, rows: []))))
        #expect(Destination.initial(linked, requested: nil) == .overview && Destination.initial(linked, requested: .overview) == .overview)
        #expect(ServiceStudioView.shown(linked, requested: nil, picked: nil) == linked.showing(.overview))
        #expect(ServiceStudioView.shown(linked, requested: nil, picked: .overview).destination == .overview)
        // Since S-66 the window offers no switch: the inspector is the sidebar a selected place opens.
        #expect(Destination.offered.isEmpty)
        #expect(Destination.allCases.map(\.titleKey) == ["Overview", "Overview", "queues.title", "inspector.title", "Overview"])
        // Asking for a part the source does not observe shows an honest unknown, never another panel.
        #expect(plainCard.showing(.queues).queues == .notObserved && plainCard.showing(.overview).resources == .notObserved)
        #expect(plainCard.showing(.inspector).queues == nil && card.showing(.queues).queues == reading.queues)
    }

    @Test func launcherOptionsNameResourceSourcesAndDestinations() async throws {
        let live = try PreviewOptions.parse(["--observe", "live", "--lease-root", "/l", "--ui-gate-root", "/g",
                                             "--destination", "queues"])
        #expect(live.observe?.uiGateRoot?.path == "/g" && live.destination == .queues)
        #expect(live.observe?.resourceClient() != nil)
        #expect(try PreviewOptions.parse(["--observe", "live"]).destination == nil)
        #expect(try PreviewOptions.parse(["--service", "live", "--destination", "overview"]).destination == .overview)
        // A Studio replay reads no pools or queues unless each report is named beside it.
        #expect(try PreviewOptions.parse(["--observe-snapshot", "/s.json"]).observe?.resourceClient() == nil)
        let replay = try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--pools-snapshot", fixtureURL("pools-full.json").path,
                                               "--destination", "overview"])
        let pooled = try #require(replay.observe?.resourceClient())
        let onlyPools = await pooled.observe()
        #expect(onlyPools.resources.pools.count == 8 && onlyPools.queues.merge.isEmpty && onlyPools.queues.waits.count == 6)
        let both = try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--pools-snapshot", fixtureURL("pools-full.json").path,
                                             "--runner-snapshot", fixtureURL("lockkeeper/mixed.json").path])
        let replayed = await (try #require(both.observe?.resourceClient())).observe()
        #expect(replayed.queues.mergeState == "observed" && replayed.queues.mergeItemCount == 6 && replayed.resources.buildCap == 6)
        let onlyQueues = try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--runner-snapshot", fixtureURL("lockkeeper/mixed.json").path])
        let queued = await (try #require(onlyQueues.observe?.resourceClient())).observe()
        #expect(queued.resources == .notObserved && queued.queues.mergeItemCount == 6 && queued.queues.resourceReason == "notObserved")
        for bad in [["--observe", "live", "--destination", "automatic"], ["--observe", "live", "--destination", "builds"],
                    ["--destination", "queues"], ["--fixture", "active", "--destination", "overview"],
                    ["--observe", "live", "--ui-gate-root", "gate"],
                    ["--observe-snapshot", "/s.json", "--pools-snapshot", "pools.json"]] {
            #expect(throws: (any Error).self, Comment(rawValue: bad.joined(separator: " "))) { try PreviewOptions.parse(bad) }
        }
    }

    @Test func aCaptureExportsTheViewModelOfTheDestinationItShows() async throws {
        let reading = ResourceReading(resources: content(try pools()), queues: queues(try pools(), runner()))
        let state = ConnectionState.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [],
                                                              studio: .notObserved, resources: reading))
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let out = root.appendingPathComponent("capture")
        func capture(_ arguments: [String]) throws -> Data {
            try NativeCapture.write(try PreviewOptions.parse(["--observe-snapshot", "/s.json", "--capture", out.path] + arguments), service: state)
            return try Data(contentsOf: out)
        }
        let queuesJSON = try capture(["--destination", "queues", "--capture-format", "inspector-json"])
        #expect(queuesJSON == (try reading.queues.json()))
        #expect(try JSONDecoder().decode(QueuesContent.self, from: queuesJSON) == reading.queues)
        let poolsJSON = try capture(["--destination", "overview", "--capture-format", "inspector-json"])
        #expect(poolsJSON == (try reading.resources.json()))
        #expect(try JSONDecoder().decode(ResourceRowsContent.self, from: poolsJSON) == reading.resources)
        // Two exports of one state are byte-identical, and neither holds the other's records.
        #expect(try capture(["--destination", "queues", "--capture-format", "inspector-json"]) == queuesJSON)
        #expect(!String(decoding: poolsJSON, as: UTF8.self).contains("slice/s41-ferry-timetable"))
        #expect(String(decoding: queuesJSON, as: UTF8.self).contains("\"reasonSource\" : \"not_recorded\""))
        // Without a destination, and for the inspector, the export is the inspector as before.
        let inspector = try capture(["--capture-format", "inspector-json"])
        #expect(inspector == (try capture(["--destination", "inspector", "--capture-format", "inspector-json"])))
        #expect(inspector != queuesJSON && inspector != poolsJSON)
        // The pictures of the two destinations differ from each other and from the card before S-04.
        let overviewPNG = try capture(["--destination", "overview"]), queuesPNG = try capture(["--destination", "queues"])
        let plainPNG = try capture([])
        #expect(Set([overviewPNG, queuesPNG, plainPNG]).count == 3 && overviewPNG.count > 10_000 && queuesPNG.count > 10_000)
    }

    @Test func overviewAndQueuesRenderEveryStateInEveryLanguage() throws {
        let keys = ["pools.title", "pools.note", "pools.lastKnown", "pools.reason.notObserved", "pools.reason.adapterFailed",
                    "pools.reason.schemaUnsupported", "age.seconds", "age.minutes", "age.hours", "age.days", "pools.allowance",
                    "pools.capacity.unknown", "pools.state.unknown", "pools.occupancy", "pools.waiting.unrecorded", "pools.claim.unlabelled",
                    "pools.claim.unknown", "pools.claim.exclusive", "pools.free", "pools.unknownClaims", "pools.waiting",
                    "queues.title", "queues.accessibility", "queues.merge.title", "queues.merge.subtitle", "queues.resource.title",
                    "queues.resource.subtitle", "queues.resource.empty", "queues.resource.unrecorded", "queues.state.observed",
                    "queues.state.unknown", "queues.runner", "queues.runner.unknown", "queues.lastKnown", "queues.published",
                    "queues.members.unknown", "queues.members.incomplete", "queues.position", "queues.position.unpublished",
                    "queues.wait.position", "queues.wait.ahead.unrecorded", "queues.wait.heldBy", "queues.wait.heldBy.none",
                    "queues.wait.reason", "queues.wait.reason.unrecorded", "queues.wait.exclusive", "queues.wait.alsoNeeds",
                    "queues.wait.unknown", "queues.note", "queues.members", "queues.errors", "queues.wait.ahead", "queues.lane.count",
                    "destination.picker"]
            + ResourceText.poolNames.map { "pools.name." + $0 } + ResourceText.poolClasses.map { "pools.class." + $0 }
            + ResourceText.origins.map { "pools.origin." + $0 } + QueuesContent.reasons.map { "queues.reason." + $0 }
            + QueuesContent.lanes.map { "queues.lane." + $0 }
        // 93 since S-15: a queue report gone unread is `stale`, `unavailable` or undatable, each with its own words.
        #expect(keys.count == 93 && Set(keys).count == 93)
        let free = ["en": ["1 free", "2 free"], "es": ["1 libre", "2 libres"], "de": ["1 frei", "2 frei"],
                    "fr": ["1 libre", "2 libres"], "ja": ["空き 1", "空き 2"]]
        let report = try pools()
        let reading = ResourceReading(resources: content(report), queues: queues(report, runner()))
        var base = CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [],
                                                                  studio: .notObserved, resources: reading)))
        var renders: [Data] = []
        for language in languages {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            #expect((1...2).map { ResourceText.count("pools.free", $0, language: language) } == free[language])
            // Every plural string takes its number in every language.
            for key in ["pools.unknownClaims", "pools.waiting", "queues.members", "queues.errors", "queues.wait.ahead", "queues.lane.count"] {
                let one = ResourceText.count(key, 1, language: language), two = ResourceText.count(key, 2, language: language)
                #expect(one.contains("1") && two.contains("2") && one != two, Comment(rawValue: language + " " + key))
            }
            // Source text stays verbatim in every language: a label, a branch, a runner's word.
            #expect(QueuesView.holders(reading.queues.waits[5], language: language).contains("verify-app.sh orchard-merge-queue-runner"))
            #expect(QueuesView.status(reading.queues.merge[0], language: language).contains("running"))
            #expect(ResourceRows.summary(reading.resources.pools[7], language: language).contains("5") )
            for destination in [Destination.overview, .queues] {
                let png = try NativeCapture.png(base.showing(destination), language: language)
                #expect(png.count > 10_000, Comment(rawValue: language + " " + destination.rawValue))
                renders.append(png)
                Attachment.record(Attachment(png, named: "\(destination.rawValue)-full-\(language).png"))
            }
        }
        #expect(Set(renders).count == 10)
        #expect(ResourceText.count("queues.members", 1) == "1 branch in queue" && ResourceText.count("queues.wait.ahead", 2) == "2 tickets served first")

        // Unknown and last-known states are native states too, each distinct from the current one.
        func png(_ resources: ResourceRowsContent, _ queuesShown: QueuesContent, _ destination: Destination, _ name: String) throws -> Data {
            base.resources = resources; base.queues = queuesShown
            let data = try NativeCapture.png(base.showing(destination))
            Attachment.record(Attachment(data, named: name + ".png"))
            return data
        }
        let unreadable = try pools("pools-unavailable.json")
        let kept = ResourceRowsContent(report, failure: "adapterFailed", ageSeconds: 90)
        let keptQueues = QueuesContent(pools: report, poolFailure: "adapterFailed", poolAgeSeconds: 90,
                                       runners: [runner()]).mergeLastKnown(reason: "adapterFailed", ageSeconds: 90)
        let states = [try png(reading.resources, reading.queues, .overview, "overview-full"),
                      try png(content(unreadable), queues(unreadable, nil), .overview, "overview-unavailable"),
                      try png(kept, keptQueues, .overview, "overview-last-known"),
                      try png(.notObserved, .notObserved, .overview, "overview-not-observed"),
                      try png(reading.resources, reading.queues, .queues, "queues-runner-mixed"),
                      try png(content(unreadable), queues(unreadable, nil), .queues, "queues-not-configured"),
                      try png(kept, keptQueues, .queues, "queues-last-known"),
                      try png(.notObserved, .notObserved, .queues, "queues-not-observed")]
        #expect(Set(states).count == 8 && states.allSatisfy { $0.count > 10_000 })
        // An observed source with nobody waiting says so; that is not the unknown state.
        let quiet = queues(try PoolReport.decode(try changed("pools-full.json") { object in
            var waits = try #require(object["resource_waits"] as? [String: Any])
            waits["tickets"] = [[String: Any]]()
            object["resource_waits"] = waits
        }), runner())
        #expect(quiet.waits.isEmpty && quiet.resourceState == "observed")
        #expect(try png(reading.resources, quiet, .queues, "queues-no-waits") != states[4])
        // The window's scrolling form shows every row; the capture caps long queue lists and says how many it left out.
        // A pool's places are never capped: each is a tile.
        let crowded = try PoolReport.decode(try changed("pools-full.json") { object in
            var waits = try #require(object["resource_waits"] as? [String: Any])
            let tickets = try rows(waits, "tickets")
            waits["tickets"] = tickets + tickets.map { ticket in var copy = ticket; copy["ticket"] = "\(ticket["ticket"] ?? "")-b"; return copy }
            var all = try rows(object, "pools")
            let slots = try rows(all[7], "slots")
            all[7]["slots"] = slots + slots.map { slot in var copy = slot; copy["id"] = "\(slot["id"] ?? "")-b"; return copy }
            // Five claims, one exclusive and one with no label: an odd last line and both markers.
            var numbered = Array(try rows(all[0], "slots").prefix(5))
            var first = try #require(numbered[0]["holder"] as? [String: Any]), second = try #require(numbered[1]["holder"] as? [String: Any])
            first["exclusive"] = true; second["label"] = NSNull()
            numbered[0]["holder"] = first; numbered[1]["holder"] = second
            all[0]["slots"] = numbered
            object["pools"] = all; object["resource_waits"] = waits
        })
        let busy = RunnerObservation.decode(try changed("lockkeeper/mixed.json") { object in
            let items = try rows(object, "items")
            object["items"] = (0..<3).flatMap { round in
                items.map { item in var copy = item; copy["branch"] = "\(item["branch"] ?? "")-\(round)"; return copy }
            }
        }, fallbackOwner: "lvla")
        let many = queues(crowded, busy), manyRows = content(crowded)
        #expect(many.merge.map(\.items.count) == [18])
        #expect(QueuesView.itemLimits(many.merge) == [QueuesView.renderedItemBudget])
        #expect(manyRows.pools[7].claims.count == 12 && SlotTile.contents(manyRows.pools[7]).count == 12)
        #expect(manyRows.pools[0].claims.count == 5 && manyRows.pools[0].claims[0].exclusive && manyRows.pools[0].claims[1].label == nil)
        #expect(try png(manyRows, many, .overview, "overview-capped") != states[0])
        #expect(many.waits.count == 12 && many.waits.count > QueuesView.renderedWaitLimit)
        #expect(try png(manyRows, many, .queues, "queues-capped") != states[4])
        base.resources = manyRows; base.queues = many
        for destination in [Destination.overview, .queues] {
            let renderer = ImageRenderer(content: StudioCard(content: base.showing(destination), scrolling: true).frame(width: 1100, height: 760))
            renderer.scale = 1
            #expect(try NativeCapture.encode(renderer.nsImage).count > 10_000)
        }
        // The title follows the destination, and a card with neither is the card as it was.
        base.resources = nil; base.queues = nil
        #expect(try samePicture(NativeCapture.png(base), NativeCapture.png(base.showing(.inspector))))
        #expect(ResourceRows.tint("occupied") != ResourceRows.tint("unknown") && ResourceRows.tint("available") != ResourceRows.tint("occupied"))
    }

    // MARK: Queues match the overview (S-38)

    @Test func queuesCapturesDrawTheOverviewsSurfaceAndNoSystemOrangeGreenOrBlue() async throws {
        let card = try await replayedCard("queues")
        #expect(card.destination == .queues && card.queues?.mergeItemCount == 6)
        for appearance in [CaptureAppearance.dark, .light] {
            let surface = try #require(Palette.surface.value(in: appearance))
            let png = try NativeCapture.png(card, appearance: appearance)
            Attachment.record(Attachment(png, named: "s38-queues-replay-\(appearance.rawValue).png"))
            let capture = try Capture(png)
            for corner in try capture.corners() { #expect(Capture.steps(corner, surface) <= 1, Comment(rawValue: "\(appearance) \(corner.hex)")) }
            let found = try systemPixels(capture, appearance)
            #expect(found.isEmpty, Comment(rawValue: "\(appearance) \(found)"))
            // Every state that wrote in orange before: a queue gone unread with and without its last word, a resource read
            // that failed beside its last good one and with none, and a ticket the owner cannot say is waiting.
            let report = try pools()
            let kept = QueuesContent(pools: report, poolFailure: "adapterFailed", poolAgeSeconds: 90,
                                     runners: [runner()]).mergeLastKnown(reason: "adapterFailed", ageSeconds: 90)
            for (name, shown) in [("last-known", kept), ("not-configured", queues(try pools("pools-unavailable.json"), nil)),
                                  ("not-observed", QueuesContent.notObserved)] {
                var other = card; other.queues = shown
                let drawn = try NativeCapture.png(other, appearance: appearance)
                Attachment.record(Attachment(drawn, named: "s38-queues-\(name)-\(appearance.rawValue).png"))
                let picture = try Capture(drawn)
                let seen = try systemPixels(picture, appearance)
                #expect(seen.isEmpty, Comment(rawValue: "\(name) \(appearance) \(seen)"))
                for corner in try picture.corners() { #expect(Capture.steps(corner, surface) <= 1, Comment(rawValue: name)) }
            }
            #expect(card.queues?.waits.contains { $0.state != "waiting" } == true)
        }
        // The check sees what it is for: words in the system orange on the surface are found.
        let probe = ImageRenderer(content: Text(verbatim: "Unknown · last known").typeStyle(.body).foregroundStyle(Color.orange)
            .padding(8).background(Palette.surface.color).environment(\.colorScheme, .dark))
        probe.scale = 1
        var encoded: Result<Data, any Error> = .failure(PreviewError.renderingFailed)
        try #require(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance { encoded = Result { try NativeCapture.encode(probe.nsImage) } }
        #expect(try systemPixels(try Capture(try encoded.get()), .dark)["orange", default: 0] > 0)
    }

    @Test func aQueueIsATitledSectionWithAHairlineBetweenItsBranchesAndTheWaitsAreParted() async throws {
        let card = try await replayedCard("queues")
        let shown = try #require(card.queues)
        let limits = QueuesView.itemLimits(shown.merge), waits = min(shown.waits.count, QueuesView.renderedWaitLimit)
        #expect(limits == [6] && waits == 6)
        for appearance in [CaptureAppearance.dark, .light] {
            let capture = try Capture(try NativeCapture.png(card, appearance: appearance))
            let hairline = try #require(Palette.hairline.value(in: appearance))
            // The merge column runs from the left margin to the resource column's 24-point gap; the waits are 430 wide at the right.
            // Since S-116 the header's own hairline, above where the card begins, crosses both columns; it parts no branch or wait.
            let card = Int(BoardHeader.contentTop)
            let merge = try capture.lines(hairline, across: 30..<616).filter { $0 >= card }
            let resource = try capture.lines(hairline, across: 652..<1070).filter { $0 >= card }
            // One hairline between each two branches a queue lists, none between queues or above a queue's first branch.
            #expect(merge.count == limits.reduce(0) { $0 + max(0, $1 - 1) }, Comment(rawValue: "\(appearance) merge \(merge)"))
            #expect(resource.count == waits - 1, Comment(rawValue: "\(appearance) waits \(resource)"))
            // A hairline is one pixel thick at a capture's scale, and nothing else in either column is the hairline colour edge to edge.
            #expect(Set(merge.map { $0 - 1 }).isDisjoint(with: merge) && Set(resource.map { $0 - 1 }).isDisjoint(with: resource))
        }
        // The window's scrolling form parts every branch and every ticket the same way.
        var crowded = card; crowded.queues = shown
        let renderer = ImageRenderer(content: StudioCard(content: crowded, scrolling: true).frame(width: 1100, height: 760)
            .environment(\.colorScheme, .dark))
        renderer.scale = 1
        #expect(try NativeCapture.encode(renderer.nsImage).count > 10_000)
    }

    @Test func eachOwnerStateKeepsItsOwnWordAndTheRolesKeepWhatTheColoursSaid() throws {
        let report = try pools()
        let shown = queues(report, runner())
        let words = shown.merge.flatMap(\.items).map(\.state)
        #expect(words == ["gating", "needs-intervention", "held", "queued", "conflict", "unknown"])
        // Each runner's word is the view's word, verbatim, in every language; none is translated, and only the words that
        // need him are tinted apart from the rest (S-46).
        for item in shown.merge.flatMap(\.items) {
            #expect(QueuesView.stateWord(item) == item.state)
            #expect(QueuesView.stateRole(item) == (["needs-intervention", "conflict"].contains(item.state) ? .attention : .text))
        }
        #expect(Set(shown.merge.flatMap(\.items).map(QueuesView.stateWord)).count == Set(words).count)
        // A current queue is said quietly; one showing its last word is stale; one with no word at all needs attention.
        #expect(shown.merge.map(QueuesView.statusRole) == [.secondaryText])
        let stale = shown.mergeLastKnown(reason: "stale", ageSeconds: 40)
        #expect(stale.merge.map(QueuesView.statusRole) == [.stale])
        let unread = queues(report, RunnerObservation(owner: "lvla", publication: nil, reason: "publication_unreadable", ageSeconds: nil))
        #expect(unread.merge.map(QueuesView.statusRole) == [.attention])
        // The resource waits: stale beside the last good read, attention with none; a ticket not waiting is set apart.
        let kept = QueuesContent(pools: report, poolFailure: "adapterFailed", poolAgeSeconds: 90, runners: [])
        #expect(QueuesView.unreadRole(kept) == .stale && QueuesView.unreadRole(.notObserved) == .attention)
        #expect(shown.waits.map(QueuesView.waitRole) == shown.waits.map { $0.state == "waiting" ? Palette.secondaryText : .attention })
        #expect(Set(shown.waits.map(QueuesView.waitRole)) == [.secondaryText, .attention])
        // No role is a word on the screen: the status lines read as they did.
        #expect(QueuesView.status(shown.merge[0]) == "Observed · runner: running · 0.1.0 · published 0 s ago")
    }

    @Test func theQueuesViewNamesNoInlineColourNoFontSizeAndNoBox() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: repository.appendingPathComponent("Apps/Control/QueuesView.swift"), encoding: .utf8)
        let rules = Self.overviewRules
        for (name, rule) in rules {
            let found = source.matches(of: rule).map { String(source[$0.range]) }
            #expect(found.isEmpty, Comment(rawValue: "\(name) \(found)"))
        }
        #expect(source.contains(".typeStyle(.title)") && source.contains(".typeStyle(.body)") && source.contains(".typeStyle(.identifier)"))
        #expect(source.contains("Palette.") && source.contains("Hairline()"))
        // The scan sees what it is for: each way the view wrote before S-38, and not the roles and styles it writes in now.
        for line in [".foregroundStyle(queue.state == \"observed\" ? Color.secondary : Color.orange)", ".font(.caption2).foregroundStyle(.secondary)",
                     "Text(verbatim: item.branch).monospaced()", "Text(verbatim: item.state).fontWeight(.medium)", ".font(.system(size: 11))",
                     ".background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))",
                     ".overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))", ".foregroundStyle(.orange)"] {
            #expect(rules.contains { line.contains($0.rule) }, Comment(rawValue: line))
        }
        for line in [".typeStyle(.body).foregroundStyle(Palette.secondaryText.color)", "Hairline().padding(.vertical, Self.gap)",
                     "parts.joined(separator: \" · \")", "Text(verbatim: item.branch).typeStyle(.identifier)"] {
            #expect(!rules.contains { line.contains($0.rule) }, Comment(rawValue: line))
        }
    }
    /// What a converted view may not write: a system or inline colour, a font that is not one of the four styles, or a box.
    static var overviewRules: [(name: String, rule: Regex<AnyRegexOutput>)] { [
        ("colour", try! Regex(#"\.(orange|green|blue|accentColor|red|yellow|purple|pink|separator|tertiary)\b|Color\.(primary|secondary)\b|\.foregroundStyle\(\.(primary|secondary)\)|windowBackgroundColor|Color\(nsColor:"#)),
        ("type", try! Regex(#"\.font\(|\.caption2?\b|\.fontWeight\(|\.monospaced\(\)|\.monospacedDigit\(\)|\.bold\(\)|size:\s*[0-9]"#)),
        ("box", try! Regex(#"controlBackgroundColor|in:\s*RoundedRectangle|\.background\(\s*RoundedRectangle|\.(stroke|strokeBorder)\(|Divider\(\)"#)),
    ] }

    @Test func queuesUseOnlyTheirCatalogKeysAndSymbols() throws {
        // The keys the view looks up are the ones it looked up before S-38; the dotted names it adds are symbols, not words.
        // S-45 adds the stale mark's two keys, and its status line no longer looks up `queues.lastKnown`. S-46 adds the attention gloss and count.
        // S-65 adds the count of branches below. S-78 adds the batch ID, member count and inactive gate.
        // S-118 adds the board's waiting line (`WaitingLine.keys`).
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: repository.appendingPathComponent("Apps/Control/QueuesView.swift"), encoding: .utf8)
        let literals = Set(source.matches(of: try Regex(#""([a-z][A-Za-z]*\.[A-Za-z.]*)""#)).map { String(source[$0.range]).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) })
        let keys = literals.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        #expect(keys.subtracting(WaitingLine.keys) == ["gate.more", "inspector.title", "pools.lastKnown", "queues.accessibility", "queues.attention.count", "queues.attention.gloss",
                         "queues.batch.id", "queues.batch.members", "queues.batch.notGating", "queues.batch.slots", "queues.branches.more", "queues.errors", "queues.held.behind", "queues.held.title",
                         "queues.lane.", "queues.lane.count",
                         "queues.members", "queues.members.incomplete", "queues.members.unknown", "queues.merge.subtitle",
                         "queues.merge.title", "queues.more", "queues.note", "queues.position", "queues.position.unpublished", "queues.prose.state", "queues.published", "queues.reason.",
                         "queues.red.age", "queues.red.batch", "queues.red.noneRejected", "queues.red.rejected",
                         "queues.resource.empty", "queues.resource.subtitle", "queues.resource.title", "queues.resource.unrecorded", "queues.runner",
                         "queues.runner.unknown", "queues.stale", "queues.stale.undated", "queues.state.", "queues.state.unknown", "queues.title", "queues.wait.ahead",
                         "queues.wait.ahead.unrecorded", "queues.wait.alsoNeeds", "queues.wait.exclusive", "queues.wait.heldBy",
                         "queues.wait.heldBy.none", "queues.wait.position", "queues.wait.reason", "queues.wait.reason.unrecorded", "queues.wait.unknown", "queues.waiting.title"],
                Comment(rawValue: "\(keys.sorted())"))
        #expect(keys.isSuperset(of: WaitingLine.keys))
        #expect(literals.subtracting(keys) == ["arrow.triangle.merge", "exclamationmark.circle", "questionmark.circle", "xmark.circle"])
        // No word is written as a literal the catalog would be asked for.
        let literalWord = try Regex(#"(Text|Label)\(\s*""#)
        #expect(source.firstMatch(of: literalWord) == nil && "Text(\"Unknown\")".contains(literalWord))
        for language in languages {
            for role in ["statusRole", "unreadRole", "waitRole", "stateRole", "stateWord", "queueGap", "attentionStates", "needsAttention"] {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: role, value: "MISSING", table: nil) == "MISSING")
            }
        }
    }
    // MARK: The day's use reads as three figures (S-53)
    /// A history export of `pool`'s places, each with these spans in seconds before the clock.
    private func history(_ pool: String, _ places: [[(String, Double, Double)]]) throws -> HoldHistory.Export {
        let object: [String: Any] = ["version": 1, "clockNanoseconds": 0, "windowSeconds": 86_400, "places": places.enumerated().map { index, spans in
            ["pool": pool, "poolClass": "numbered", "place": index + 1, "slot": "slot-\(index + 1)", "from": -86_400.0,
             "spans": spans.map { ["state": $0.0, "from": $0.1, "to": $0.2] }] as [String: Any]
        }]
        return try JSONDecoder().decode(HoldHistory.Export.self, from: try JSONSerialization.data(withJSONObject: object))
    }
    @Test func theDaysThreeFiguresAreWordedWithTheirUnitsAndACoverageLineOnlyWhenPartIsUnknown() throws {
        let shown = content(try pools())
        let numbered = try #require(shown.headlinePool)
        // One slot held for 23 hours, then idle a minute, then nothing read for 59 minutes.
        let partial = try history(numbered.id, [[("held", -86_400, -3_600), ("idle", -3_600, -3_540)]])
        let words = try #require(ResourceRows.figures(partial, pool: numbered))
        #expect(words == ResourceRows.FigureWords(figures: "Last 24 hours: 23 hours at full · peak 1 of 1 slot · 1 idle slot-minute", none: nil,
                                                  coverage: "These figures cover 23 hours 1 minute of the last 24 hours"))
        #expect(words.lines.count == 2)
        // Two slots seen all day: no coverage line, and the plural units.
        let whole = try history(numbered.id, [[("held", -86_400, -600), ("idle", -600, 0)], [("held", -86_400, 0)]])
        #expect(ResourceRows.figures(whole, pool: numbered) == ResourceRows.FigureWords(
            figures: "Last 24 hours: 23 hours 50 minutes at full · peak 2 of 2 slots · 10 idle slot-minutes", none: nil, coverage: nil))
        // Never at full is no minutes, not less than one.
        let never = try history(numbered.id, [[("idle", -86_400, 0)], [("held", -86_400, 0)]])
        #expect(ResourceRows.figures(never, pool: numbered)?.figures == "Last 24 hours: 0 minutes at full · peak 1 of 2 slots · 1,440 idle slot-minutes")
        // Nothing observed yet: the words say there is no history, and no zero is shown.
        let empty = HoldHistory.Export(clockNanoseconds: 0, windowSeconds: 86_400, places: [])
        let blind = try history(numbered.id, [[("unknown", -86_400, 0)]])
        for nothing in [empty, blind] {
            let none = try #require(ResourceRows.figures(nothing, pool: numbered))
            #expect(none == ResourceRows.FigureWords(figures: nil, none: "No history yet", coverage: nil) && !none.lines.joined().contains("0"))
        }
        // Rows handed no history say nothing of it, and only the numbered pool has figures.
        #expect(ResourceRows.figures(nil, pool: numbered) == nil && ResourceRows.figures(partial, pool: nil) == nil)
        for pool in shown.pools where pool.poolClass != "numbered" { #expect(ResourceRows.figures(partial, pool: pool) == nil, Comment(rawValue: pool.id)) }
    }
    @Test func eachFiguresWordingIsPluralCorrectInFiveLanguages() throws {
        let numbered = try #require(content(try pools()).headlinePool)
        let forms: [String: (slot: [String], idle: [String])] = [
            "en": (["1 slot", "2 slots"], ["1 idle slot-minute", "2 idle slot-minutes"]),
            "es": (["1 plaza", "2 plazas"], ["1 minuto-plaza libre", "2 minutos-plaza libres"]),
            "de": (["1 Platz", "2 Plätzen"], ["1 freie Platzminute", "2 freie Platzminuten"]),
            "fr": (["1 place", "2 places"], ["1 minute-place libre", "2 minutes-places libres"]),
            "ja": (["1 枠", "2 枠"], ["空き 1 枠・分", "空き 2 枠・分"]),
        ]
        let partial = try history(numbered.id, [[("held", -86_400, -3_600), ("idle", -3_600, -3_540)]])
        let whole = try history(numbered.id, [[("held", -86_400, -120), ("idle", -120, 0)], [("held", -86_400, 0)]])
        for language in languages {
            let expected = try #require(forms[language])
            #expect([1, 2].map { ResourceText.count("history.figures.slots", $0, language: language) } == expected.slot, Comment(rawValue: language))
            #expect([1, 2].map { ResourceText.count("history.figures.idle", $0, language: language) } == expected.idle, Comment(rawValue: language))
            let one = try #require(ResourceRows.figures(partial, pool: numbered, language: language))
            let two = try #require(ResourceRows.figures(whole, pool: numbered, language: language))
            let none = try #require(ResourceRows.figures(HoldHistory.Export(clockNanoseconds: 0, windowSeconds: 86_400, places: []), pool: numbered,
                                                         language: language))
            let first = try #require(one.figures), second = try #require(two.figures), covered = try #require(one.coverage)
            #expect(first.contains(expected.slot[0]) && first.contains(expected.idle[0]), Comment(rawValue: "\(language): \(first)"))
            #expect(second.contains(expected.slot[1]) && second.contains(expected.idle[1]), Comment(rawValue: "\(language): \(second)"))
            // Each duration is the strip's own wording, and the coverage line only where part of the day is unknown.
            #expect(first.contains(HistoryStrip.duration(23 * 60, language: language)), Comment(rawValue: language))
            #expect(covered.contains(HistoryStrip.duration(23 * 60 + 1, language: language)) && two.coverage == nil, Comment(rawValue: language))
            for line in one.lines + two.lines + none.lines {
                #expect(!line.contains("history.") && !line.contains("%"), Comment(rawValue: "\(language): \(line)"))
            }
            if language != "en" {
                #expect(one != ResourceRows.figures(partial, pool: numbered) && none != ResourceRows.figures(HoldHistory.Export(
                    clockNanoseconds: 0, windowSeconds: 86_400, places: []), pool: numbered), Comment(rawValue: language))
            }
        }
    }

    // MARK: The board's waiting line (S-118)

    /// The line of one reading of a pools fixture and a runner, as the board draws it.
    private func waitingLine(_ report: PoolReport?, runner: RunnerObservation? = nil, failure: String? = nil, age: Int? = nil,
                             language: String = "en") -> WaitingLine {
        let queues = QueuesContent(pools: report, poolFailure: failure, poolAgeSeconds: age, runners: runner.map { [$0] } ?? [])
        return WaitingLine.line(queues, numbered: report.flatMap { content($0).headlinePool }, language: language)
    }
    /// The full pools fixture with its tickets cut to the first `count`.
    private func ticketsCut(to count: Int) throws -> PoolReport {
        try PoolReport.decode(try changed("pools-full.json") { object in
            var waits = try #require(object["resource_waits"] as? [String: Any])
            waits["tickets"] = Array(try rows(waits, "tickets").prefix(count))
            object["resource_waits"] = waits
        })
    }
    @Test func oneWaitingBranchAndOneWaitingBuildAreOneWaitingBuild() throws {
        let report = try ticketsCut(to: 1)
        let landing = RunnerObservation.read(fixtureURL("lockkeeper/prose-landing.json"))
        let queues = QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: [landing])
        // The runner has one branch waiting to land, and the pool report one ticket waiting for a build place.
        #expect(queues.merge.first?.waiting == ["slice/notes"] && queues.waits.count == 1)
        let line = waitingLine(report, runner: landing)
        #expect(line.state == .waiting && line.heading == "1 waiting")
        #expect(line.entries.map(\.id) == ["1796760798-0086606"])
        // No branch is a wait, in what is drawn or heard.
        #expect(!line.spoken(showing: 1).contains("slice/") && !line.entries.contains { $0.title.contains("slice/") })
        // Without the runner the line is the same: merge work never changes it.
        #expect(waitingLine(report) == line)
    }
    @Test func theLineShowsEveryTicketWithItsAgeInOwnerOrderAndAReservedWaitKeepsItsPool() throws {
        let report = try pools()
        let line = waitingLine(report)
        // Every ticket, the numbered pool's and the landing gate's, in the order the owner published them.
        #expect(line.entries.map(\.id) == report.resourceWaits.tickets.map(\.ticket) && line.entries.count == 6)
        #expect(line.heading == "6 waiting")
        #expect(line.entries.map(\.age) == ["30 s", "3 min", "20 min", "10 min", "10 s", "50 s"])
        // A numbered ticket names no pool; the reserved one names its own, and says it aloud.
        let gate = try #require(line.entries.last)
        #expect(line.entries.dropLast().allSatisfy { $0.pool == nil })
        #expect(gate.pool == ResourceText.pool("gate") && gate.pool == "Landing gates")
        #expect(gate.spoken == "harbour-merge-queue-runner, 1796760778-0086611, Landing gates, waited 50 s")
        #expect(line.entries[0].spoken == "harbour-mac, 1796760798-0086606, waited 30 s")
        // The tickets of a pool's ghosts are the same tickets, so the line and the compact meter cannot disagree.
        let numbered = try #require(content(report).headlinePool)
        let ghostIDs = ResourceRows.ghosts(numbered, waits: QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: []).waits)
            .filter { $0.kind == .ticket }.map(\.id)
        #expect(Array(line.entries.map(\.id).prefix(ghostIDs.count)) == ghostIDs)
    }
    @Test func theFoldCountsTheRestAndOpensEachTicketsPositionAndReasonEvenAnUnknownOne() throws {
        let report = try PoolReport.decode(try changed("pools-full.json") { object in
            var waits = try #require(object["resource_waits"] as? [String: Any])
            var tickets = try rows(waits, "tickets")
            tickets[5]["blocker"] = "waits for a simulator"
            tickets[5]["blocker_source"] = "owner"
            tickets[4]["state"] = "unreadable"
            waits["tickets"] = tickets
            object["resource_waits"] = waits
        })
        let line = waitingLine(report)
        // Four drawn, two folded; all six drawn, nothing folded.
        #expect(line.more(showing: 4) == "+2 more" && line.more(showing: 6) == nil && line.more(showing: 0) == "+6 more")
        #expect(line.moreSpoken() == "Show all 6 waiting builds")
        #expect(line.spoken(showing: 4) == (["6 waiting"] + line.entries.prefix(4).map(\.spoken) + ["+2 more"]).joined(separator: ", "))
        // An entry behind the fold opens to its place in its lane and its reason: the owner's where it records one,
        // "not recorded" where it does not.
        let waits = QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: []).waits
        let folded = try #require(line.entries.last)
        #expect(folded.detail == [QueuesView.place(waits[5]), "Reason: waits for a simulator"])
        let unknown = line.entries[3]
        #expect(unknown.detail == [QueuesView.place(waits[3]), "Reason not recorded by the build lease"])
        #expect(unknown.place.contains(QueuesView.lane(waits[3].lane)))
        // A ticket the owner cannot say is waiting keeps its place in the line, marked unsure; the others are not.
        #expect(line.entries.map(\.unsure) == [false, false, false, false, true, false])
    }
    @Test func anEmptyListIsNoneButAnUnreadUnrecordedOrKeptReadIsNot() throws {
        // Read now, the numbered pool records its waiters, and none wait: the one honest "No builds waiting".
        let empty = waitingLine(try pools("pools-one-slot.json"))
        #expect(empty.state == .none && empty.heading == "No builds waiting" && empty.entries.isEmpty && empty.headingRole == .secondaryText)
        // The owner records no waiters for the numbered pool: unknown, not none.
        let unrecorded = waitingLine(try PoolReport.decode(try changed("pools-one-slot.json") { object in
            var pools = try rows(object, "pools")
            pools[0]["waits"] = ["recorded": false, "reason": "the owner records no waiters for this pool"]
            object["pools"] = pools
        }))
        #expect(unrecorded.state == .unrecorded && unrecorded.heading == "Waits not recorded" && unrecorded.entries.isEmpty)
        // No pool report at all, or none read and nothing kept: unread, in the attention role.
        let absent = WaitingLine.line(nil, numbered: nil)
        let failed = waitingLine(nil, failure: "notObserved")
        #expect(absent.state == .unread && failed == absent && absent.heading == "Waiting builds not read" && absent.headingRole == .attention)
        // A read that failed after a good one keeps that one's tickets, said to be last known, in the stale role.
        let kept = waitingLine(try pools(), failure: "stale", age: 40)
        #expect(kept.state == .lastKnown && kept.heading == "6 waiting, last known" && kept.entries.count == 6 && kept.headingRole == .stale)
        // Four different lines: none of the others is "No builds waiting".
        #expect(Set([empty.heading, unrecorded.heading, absent.heading, kept.heading]).count == 4)
        #expect(waitingLine(try pools()).headingRole == .text)
    }
    @Test func aMatchingAdmissionTakesExactlyOneTicketOffTheLine() throws {
        func reading(_ name: String) throws -> ResourceReading {
            let report = try pools(name)
            return ResourceReading(resources: content(report), queues: QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: []))
        }
        let before = try reading("pools-partial.json"), after = try reading("pools-admitted.json")
        let admissions = PoolMotion.changes(from: before, to: after).admissions
        let admitted = try #require(admissions.first)
        #expect(admissions.count == 1 && admitted.place == "slot-5")
        let then = WaitingLine.line(before.queues, numbered: before.resources.headlinePool)
        let now = WaitingLine.line(after.queues, numbered: after.resources.headlinePool)
        // The line keeps the owner's ticket names, so the admitted ticket is the one that left, and only it.
        #expect(then.entries.map(\.id).filter { $0 != admitted.ticket } == now.entries.map(\.id))
        #expect(then.entries.count - now.entries.count == 1 && then.heading == "6 waiting" && now.heading == "5 waiting")
        // Every other entry keeps its name and pool in the same order; only its age and its place in the lane move on.
        #expect(then.entries.filter { $0.id != admitted.ticket }.map { [$0.title, $0.pool ?? "-"] } == now.entries.map { [$0.title, $0.pool ?? "-"] })
    }
    // MARK: A waiting ticket's label (B-39)

    /// The full pools fixture with its first ticket's `label` set to `value`, or taken out where `value` is nil.
    private func firstTicket(label value: Any?) throws -> PoolReport {
        try PoolReport.decode(try changed("pools-full.json") { object in
            var waits = try #require(object["resource_waits"] as? [String: Any])
            var tickets = try rows(waits, "tickets")
            if let value { tickets[0]["label"] = value } else { tickets[0].removeValue(forKey: "label") }
            waits["tickets"] = tickets
            object["resource_waits"] = waits
        })
    }
    @Test func aTicketsLabelIsDecodedWhenTextAndIsNothingWhenNullAbsentOrNotText() throws {
        let present = try firstTicket(label: "verify-app.sh orchard-ios S-12")
        #expect(present.resourceWaits.tickets[0].label?.value == "verify-app.sh orchard-ios S-12")
        // Null, absent and a number each decode, as nothing, and the rest of the ticket and report decode as before.
        for value in [NSNull(), nil, 42] as [Any?] {
            let report = try firstTicket(label: value)
            #expect(report.resourceWaits.tickets[0].label?.value == nil, Comment(rawValue: String(describing: value)))
            #expect(report.resourceWaits.tickets.map(\.ticket) == present.resourceWaits.tickets.map(\.ticket))
            #expect(QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: []).waits[0].label == nil)
        }
        // The queues carry each ticket's label to the line beside its ticket name.
        let waits = QueuesContent(pools: present, poolFailure: nil, poolAgeSeconds: nil, runners: []).waits
        #expect(waits[0].id == "1796760798-0086606" && waits[0].label == "verify-app.sh orchard-ios S-12")
        #expect(waits.map(\.label) == present.resourceWaits.tickets.map { $0.label?.value })
    }
    @Test func aLabelledTicketIsTitledByItsProjectAndAnUnlabelledOneByItsName() throws {
        func first(_ value: Any?) throws -> WaitingLine.Entry { try #require(waitingLine(try firstTicket(label: value)).entries.first) }
        // A label naming a project titles the ticket with that project, as a tile's heading does.
        let project = try first("verify-app.sh orchard-ios S-12")
        #expect(project.title == "orchard-ios" && project.title == WorkLabel("verify-app.sh orchard-ios S-12").heading)
        #expect(project.names == ["verify-app.sh orchard-ios S-12", "1796760798-0086606"])
        // A label of no known shape is its own title, whole, and its ticket name still stands beside it.
        let whole = try first("coverage sweep")
        #expect(whole.title == "coverage sweep" && whole.label == "coverage sweep" && whole.names == ["1796760798-0086606"])
        // A ticket with no label, a null one, one that is not text or one that is only spaces is titled by its own name.
        for value in [nil, NSNull(), 42, "", "  "] as [Any?] {
            let entry = try first(value)
            #expect(entry.title == "1796760798-0086606" && entry.label == nil && entry.names.isEmpty, Comment(rawValue: String(describing: value)))
        }
        // The fixture's own tickets read like the study: a project and an age, in the owner's order.
        let report = try pools()
        let line = waitingLine(report)
        #expect(line.entries.map(\.title) == ["harbour-mac", "coast-ios", "tidepool-mac", "orchard-mac", "coast-mac", "harbour-merge-queue-runner"])
        #expect(line.entries.map(\.id) == report.resourceWaits.tickets.map(\.ticket))
    }
    @Test func aLabelledTicketIsStillHeardAndKnownByItsTicketName() throws {
        let line = waitingLine(try firstTicket(label: "verify-app.sh orchard-ios S-12"))
        let entry = try #require(line.entries.first)
        // Its identity is the owner's ticket name, never the project another ticket may share (D-26).
        #expect(entry.id == "1796760798-0086606")
        #expect(entry.spoken == "orchard-ios, 1796760798-0086606, waited 30 s")
        #expect(line.spoken(showing: 1).contains("1796760798-0086606"))
        // An unlabelled ticket is heard by its name once, as before.
        let unlabelled = try #require(waitingLine(try firstTicket(label: NSNull())).entries.first)
        #expect(unlabelled.spoken == "1796760798-0086606, waited 30 s")
        // Two tickets of one project stay two entries, each known by its own name.
        let shared = try PoolReport.decode(try changed("pools-full.json") { object in
            var waits = try #require(object["resource_waits"] as? [String: Any])
            var tickets = try rows(waits, "tickets")
            for index in tickets.indices { tickets[index]["label"] = "verify-app.sh orchard-ios" }
            waits["tickets"] = tickets
            object["resource_waits"] = waits
        })
        let same = waitingLine(shared)
        #expect(Set(same.entries.map(\.title)) == ["orchard-ios"] && Set(same.entries.map(\.id)).count == same.entries.count)
        #expect(Set(same.entries.map(\.spoken)).count == same.entries.count)
        // The admission that takes a labelled ticket off the line still names it by its ticket (S-55 fixtures, now labelled).
        func reading(_ name: String) throws -> ResourceReading {
            let report = try pools(name)
            return ResourceReading(resources: content(report), queues: QueuesContent(pools: report, poolFailure: nil, poolAgeSeconds: nil, runners: []))
        }
        let admitted = try #require(PoolMotion.changes(from: try reading("pools-partial.json"), to: try reading("pools-admitted.json")).admissions.first)
        #expect(admitted.ticket == "1796760798-0086606")
    }
    @Test func theWaitingLinesWordsArePluralCorrectAndSpokenInFiveLanguages() throws {
        let forms: [String: (count: [String], more: [String], spoken: [String], none: String)] = [
            "en": (["1 waiting", "2 waiting"], ["+1 more", "+2 more"], ["Show the 1 waiting build", "Show all 2 waiting builds"], "No builds waiting"),
            "es": (["1 en espera", "2 en espera"], ["+1 más", "+2 más"], ["Mostrar la 1 compilación en espera", "Mostrar las 2 compilaciones en espera"],
                   "No hay compilaciones en espera"),
            "de": (["1 wartet", "2 warten"], ["+1 weiterer", "+2 weitere"], ["Den 1 wartenden Build zeigen", "Alle 2 wartenden Builds zeigen"],
                   "Keine Builds warten"),
            "fr": (["1 en attente", "2 en attente"], ["+1 autre", "+2 autres"], ["Afficher le 1 build en attente", "Afficher les 2 builds en attente"],
                   "Aucun build en attente"),
            "ja": (["待機 1 件", "待機 2 件"], ["ほか 1 件", "ほか 2 件"], ["待機中の 1 件をすべて表示", "待機中の 2 件をすべて表示"], "待機中のビルドはありません"),
        ]
        let english = waitingLine(try pools())
        for language in languages {
            let expected = try #require(forms[language])
            #expect([1, 2].map { ResourceText.count(WaitingLine.countKey, $0, language: language) } == expected.count, Comment(rawValue: language))
            #expect([1, 2].map { ResourceText.count(WaitingLine.moreKey, $0, language: language) } == expected.more, Comment(rawValue: language))
            #expect([1, 2].map { ResourceText.count(WaitingLine.moreSpokenKey, $0, language: language) } == expected.spoken, Comment(rawValue: language))
            #expect(waitingLine(try pools("pools-one-slot.json"), language: language).heading == expected.none, Comment(rawValue: language))
            // Every line and every spoken label is in the language, with no key or format left in it.
            let full = waitingLine(try pools(), language: language)
            let lines = [full, waitingLine(try pools(), failure: "stale", age: 40, language: language), WaitingLine.line(nil, numbered: nil, language: language),
                         waitingLine(try ticketsCut(to: 1), language: language)]
            let words = lines.flatMap { [$0.heading, $0.spoken(showing: 2, language: language), $0.moreSpoken(language: language)] }
                + full.entries.flatMap { [$0.spoken] + $0.detail } + [PreviewStrings.text(WaitingLine.listTitleKey, language: language)]
            for word in words { #expect(!word.contains("board.") && !word.contains("%") && !word.contains("queues."), Comment(rawValue: "\(language): \(word)")) }
            for key in WaitingLine.keys {
                #expect(PreviewStrings.text(key, language: language) != key, Comment(rawValue: "\(language): \(key)"))
            }
            if language != "en" {
                #expect(full.heading != english.heading || language == "ja" && full.heading == "待機 6 件", Comment(rawValue: language))
                #expect(full.entries.last?.spoken != english.entries.last?.spoken, Comment(rawValue: language))
                #expect(PreviewStrings.text(WaitingLine.unreadKey, language: language) != PreviewStrings.text(WaitingLine.unreadKey), Comment(rawValue: language))
            }
        }
    }
}
