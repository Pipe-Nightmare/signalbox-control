import Combine
import Foundation
import Network
import SignalboxCore

// The Mac's remote client (S-83). It sends the one request the monitor protocol has, a `read` naming the
// configured Studio, this viewer and its credential, and accepts a reply only if it is this protocol's
// version and names the configured Studio. Everything else is a failure the window names. The client has
// a transport and nothing else: it holds no local service endpoint, so a Studio it cannot read is shown
// as unavailable and never replaced by this Mac's own readings.
//
// After a lost connection the session recovers through `MonitorRecovery` (S-85), with this client and its transport only.
//
// The transport is injected. The TCP transport dials the endpoint the viewer chose in setup (S-84); the loopback
// transport dials this Mac's own loopback address only, which is where the isolated demonstration service listens.

/// Carries one request to the Studio and brings back its reply.
protocol MonitorTransport: Sendable {
    func exchange(_ request: Data) async throws -> Data
}

enum MonitorTransportError: Error, Equatable { case unreachable, oversized, timedOut }

/// The client's framing, byte for byte the link's own that the Studio's listener answers in (`LinkWire`): a 4-byte
/// big-endian byte count, then that many bytes. It is here so the iPad (S-89), which has no link, frames the same way; a
/// Mac test holds the two equal.
enum MonitorFrame {
    static func framed(_ payload: Data) -> Data {
        let count = UInt32(payload.count)
        return Data([UInt8(count >> 24), UInt8((count >> 16) & 255), UInt8((count >> 8) & 255), UInt8(count & 255)]) + payload
    }
    static func count(header: Data) -> Int { header.reduce(0) { ($0 << 8) | Int($1) } }
}

/// Resumes a continuation once, whichever callback gets there first.
final class MonitorOnce<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    init(_ continuation: CheckedContinuation<Value, Error>) { self.continuation = continuation }
    func finish(_ result: Result<Value, Error>) {
        lock.lock(); let pending = continuation; continuation = nil; lock.unlock()
        pending?.resume(with: result)
    }
}

/// One framed request and one framed reply over TCP to this Mac's loopback address.
struct LoopbackMonitorTransport: MonitorTransport {
    let port: UInt16
    var timeout: Duration = .seconds(5)
    func exchange(_ request: Data) async throws -> Data {
        try await MonitorTCPTransport(host: .ipv4(.loopback), port: port, timeout: timeout).exchange(request)
    }
}

/// One framed request and one framed reply over TCP to the endpoint the viewer chose (S-84).
struct MonitorTCPTransport: MonitorTransport {
    let host: NWEndpoint.Host
    let port: UInt16
    var timeout: Duration = .seconds(5)
    init(host: NWEndpoint.Host, port: UInt16, timeout: Duration = .seconds(5)) { self.host = host; self.port = port; self.timeout = timeout }
    init(_ endpoint: MonitorEndpoint) { self.init(host: NWEndpoint.Host(endpoint.host), port: endpoint.port) }

    func exchange(_ request: Data) async throws -> Data {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { throw MonitorTransportError.unreachable }
        let connection = NWConnection(host: host, port: endpointPort, using: .tcp)
        let queue = DispatchQueue(label: "signalbox.monitor.client")
        defer { connection.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            let once = MonitorOnce(continuation)
            queue.asyncAfter(deadline: .now() + .milliseconds(Int(timeout.components.seconds * 1000))) {
                once.finish(.failure(MonitorTransportError.timedOut)); connection.cancel()
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: MonitorFrame.framed(request), completion: .contentProcessed { error in
                        if error != nil { once.finish(.failure(MonitorTransportError.unreachable)) }
                    })
                    Self.receive(connection, once)
                case .failed, .waiting, .cancelled: once.finish(.failure(MonitorTransportError.unreachable))
                default: break
                }
            }
            connection.start(queue: queue)
        }
    }
    private static func receive(_ connection: NWConnection, _ once: MonitorOnce<Data>) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { header, _, _, _ in
            guard let header, header.count == 4 else { once.finish(.failure(MonitorTransportError.unreachable)); return }
            let count = MonitorFrame.count(header: header)
            guard count > 0, count <= MonitorWire.mostReplyBytes else { once.finish(.failure(MonitorTransportError.oversized)); return }
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { payload, _, _, _ in
                guard let payload, payload.count == count else { once.finish(.failure(MonitorTransportError.unreachable)); return }
                once.finish(.success(payload))
            }
        }
    }
}

/// Explicitly supplied test trust: the Studio's identity and the one viewer allowed to read it. Both sides
/// of the loopback demonstration read the same file. It is never a fixture: the launcher makes a fresh one. It lives with the
/// client (S-89) so that the iPad, which has no service, reads with the same type.
struct MonitorTestTrust: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let studio: MonitorStudio
    let viewer: UUID
    let credential: String

    /// What a log or a diagnostic may say about this trust: never the credential (S-84).
    var description: String { "MonitorTestTrust(studio: \(studio.id.uuidString.lowercased()), viewer: \(viewer.uuidString.lowercased()))" }
    var debugDescription: String { description }

    /// Reads a trust file. A credential shorter than 16 characters is refused as no credential at all.
    static func read(_ url: URL) throws -> MonitorTestTrust {
        let data = try Data(contentsOf: url)
        guard data.count <= MonitorWire.mostRequestBytes else { throw MonitorRefusal.oversized }
        let trust = try JSONDecoder().decode(Self.self, from: data)
        guard trust.credential.count >= 16, !trust.studio.name.isEmpty else { throw MonitorRefusal.malformed }
        return trust
    }
}

/// Reads the configured Studio through one transport.
final class MonitorClient: @unchecked Sendable {
    let trust: MonitorTestTrust
    private let transport: any MonitorTransport
    init(trust: MonitorTestTrust, transport: any MonitorTransport) { self.trust = trust; self.transport = transport }

    /// The request this viewer sends: always a read, always naming the configured Studio.
    var request: MonitorRequest {
        MonitorRequest(version: MonitorWire.version, request: MonitorWire.read, studio: trust.studio.id, viewer: trust.viewer,
                       credential: trust.credential)
    }

    func read() async -> MonitorConnection {
        let reply: Data
        do { reply = try await transport.exchange(try JSONEncoder().encode(request)) }
        catch { return .unavailable(.unreachable) }
        return Self.accept(reply, studio: trust.studio)
    }

    /// A reply as this viewer takes it: the version first, then a refusal, then the Studio's identity. Only a
    /// snapshot of this protocol's version from the configured Studio is a reading.
    static func accept(_ reply: Data, studio: MonitorStudio) -> MonitorConnection {
        struct Versioned: Decodable { let version: Int }
        guard reply.count <= MonitorWire.mostReplyBytes, let versioned = try? JSONDecoder().decode(Versioned.self, from: reply) else {
            return .unavailable(.unreadable)
        }
        guard versioned.version == MonitorWire.version else { return .unavailable(.incompatible) }
        guard let decoded = try? JSONDecoder().decode(MonitorReply.self, from: reply) else { return .unavailable(.unreadable) }
        if let refusal = decoded.refusal { return .unavailable(MonitorFailure(refusal)) }
        guard let snapshot = decoded.snapshot else { return .unavailable(.unreadable) }
        guard snapshot.version == MonitorWire.version else { return .unavailable(.incompatible) }
        guard snapshot.studio.id == studio.id else { return .unavailable(.wrongStudio) }
        return .connected(snapshot)
    }
}

/// How the viewer keeps reading through a lost connection (S-85). Every read takes a ticket; its reply is taken only if
/// no later ticket's reply has been, so a late reply never overwrites a newer one. A whole snapshot replaces what is held;
/// within one service life a lower revision is old news, and a new service life retires the old one, whose replies are
/// never taken again. A temporary failure keeps the held snapshot, shown last known with its age on the injected
/// monotonic clock, and backs off; with nothing held it is unavailable. A failure retrying cannot mend (a refusal, another
/// Studio identity, an incompatible protocol) stops reading and hides what was held, until the viewer is trusted again,
/// which is a new session and a new recovery. Nothing here reads anything: the session's transport is its only route.
struct MonitorRecovery {
    enum Outcome: Equatable {
        case applied
        /// A temporary failure; the next read waits longer.
        case failed
        /// A failure that stops retry. What was held is gone.
        case stopped
        /// Not taken: a late reply, old news, a retired service life, or anything after retry stopped.
        case ignored(String)
    }
    /// The refresh interval while the Studio answers, and the longest wait between retries.
    static let interval: Duration = .seconds(2)
    static let longestWait: Duration = .seconds(30)

    /// The last snapshot taken, and when on the monotonic clock.
    private(set) var held: MonitorSnapshot?
    private(set) var heldAt: UInt64?
    /// The failure since the last snapshot taken, if any.
    private(set) var failure: MonitorFailure?
    /// Temporary failures since the last snapshot taken.
    private(set) var failures = 0
    private(set) var stopped = false
    private var issued: UInt64 = 0
    private var answered: UInt64 = 0
    private var retired: Set<UUID> = []

    /// The ticket for the next read, or nil once retry has stopped: then nothing is read at all.
    mutating func begin() -> UInt64? {
        guard !stopped else { return nil }
        issued += 1
        return issued
    }

    /// Takes the reply to the read `ticket` named, received at `now` on the monotonic clock.
    @discardableResult mutating func receive(_ result: MonitorConnection, ticket: UInt64, at now: UInt64) -> Outcome {
        guard !stopped else { return .ignored("stopped") }
        guard ticket > answered, ticket <= issued else { return .ignored("late") }
        switch result {
        case .connected(let snapshot):
            answered = ticket
            if retired.contains(snapshot.generation) { return .ignored("retiredGeneration") }
            if let held {
                if held.generation != snapshot.generation { retired.insert(held.generation) }
                else if snapshot.revision < held.revision { return .ignored("outOfOrder") }
            }
            held = snapshot; heldAt = now; failure = nil; failures = 0
            return .applied
        case .unavailable(let reason):
            answered = ticket
            failure = reason
            guard !reason.stopsRetry else { stopped = true; held = nil; heldAt = nil; failures = 0; return .stopped }
            failures += 1
            return .failed
        case .connecting, .lastKnown:
            // A client reply is a snapshot or a failure; anything else carries nothing to take.
            return .ignored("noReply")
        }
    }

    /// What the window shows at `now`: the held snapshot while it is current, the same snapshot last known and aged
    /// after a temporary failure, and the failure alone with nothing held or once retry has stopped.
    func connection(at now: UInt64) -> MonitorConnection {
        guard let failure else { return held.map(MonitorConnection.connected) ?? .connecting }
        guard !stopped, let held, let heldAt else { return .unavailable(failure) }
        let elapsed = now >= heldAt ? Int((now - heldAt) / 1_000_000_000) : 0
        return .lastKnown(held.lastKnown(after: elapsed), failure)
    }

    /// How long to wait before the next read: the interval while the Studio answers, doubling from it with each temporary
    /// failure up to the longest wait, and nil once retry has stopped.
    var nextWait: Duration? {
        guard !stopped else { return nil }
        guard failures > 0 else { return Self.interval }
        return min(Self.interval * (1 << min(failures, 5)), Self.longestWait)
    }
}

extension MonitorSnapshot {
    /// This snapshot as it stands `seconds` after it was received with no newer one: its numbered pool last known, aged
    /// from what the Studio said of it then. A pool the Studio could not read stays unknown, with no age to give.
    /// Its jobs (S-87) are kept, marked last known, and its queues (S-88) are aged as the pool is.
    /// Since S-128 the other pools age with it, and no place keeps its job link: the Studio no longer vouches for the join.
    /// Its history (S-129) moves back by the time since, which no span covers. Its machines (S-130) are last known, each row
    /// growing older from its own age, and no Worker's share is current.
    func lastKnown(after seconds: Int) -> MonitorSnapshot {
        var aged = self
        aged.jobs = jobs.map { MonitorJobs(lastKnown: true, resultsPublished: $0.resultsPublished, rows: $0.rows, truncated: $0.truncated) }
        aged.numbered = numbered?.lastKnown(after: seconds)
        aged.pools = pools.map { var pools = $0; pools.rows = $0.rows.map { $0.lastKnown(after: seconds) }; return pools }
        aged.queues = queues?.lastKnown(after: seconds)
        aged.history = history?.lastKnown(after: seconds)
        aged.machines = machines?.lastKnown(after: seconds)
        return aged
    }
}

/// The viewer's one refresh session. Its client, with that client's transport, is all it reads. The Mac's remote window
/// (S-83) and the iPad's dashboard (S-89) both hold one.
@MainActor final class MonitorModel: ObservableObject {
    @Published private(set) var connection = MonitorConnection.connecting
    nonisolated let client: MonitorClient
    private let clock: any MonotonicClock
    /// How the loop waits between reads: a sleep, which a test replaces.
    private let pause: @Sendable (Duration) async -> Void
    private(set) var recovery = MonitorRecovery()
    private var loop: Task<Void, Never>?
    /// How many loops this model has started. Never more than one runs at a time.
    private(set) var started = 0
    init(client: MonitorClient, clock: any MonotonicClock = SystemMonotonicClock(),
         pause: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.client = client; self.clock = clock; self.pause = pause
    }
    var content: MonitorContent { MonitorContent(connection, studio: client.trust.studio) }
    /// Whether the loop is running.
    var isReading: Bool { loop != nil }
    /// One read through recovery. Returns how long to wait before the next, or nil once retry has stopped, when it reads
    /// nothing at all.
    @discardableResult func refresh() async -> Duration? {
        if let ticket = recovery.begin() {
            let result = await client.read()
            recovery.receive(result, ticket: ticket, at: clock.nowNanoseconds())
        }
        connection = recovery.connection(at: clock.nowNanoseconds())
        return recovery.nextWait
    }
    /// Starts the loop once; a second call leaves the first running. It waits as recovery says and ends once retry stops.
    func start() {
        guard loop == nil else { return }
        started += 1
        let pause = pause
        loop = Task { [weak self] in
            while !Task.isCancelled, let wait = await self?.refresh() {
                await pause(wait)
            }
        }
    }
    /// Ends the loop, as a viewer whose setup changed does before reading another Studio.
    func stop() { loop?.cancel(); loop = nil }
    /// A return to the foreground (S-89): the loop starts again with a read at once, and it is still the only loop. Once
    /// retry has stopped it reads nothing, so a refused viewer stays refused.
    func resume() { stop(); start() }
}

/// `--monitor-remote <trust file> --monitor-port <port> [--capture <abs>|- | --capture-frames <n>] [--appearance light|dark]`:
/// the Mac's remote mode, reading the Studio the trust file names through the loopback port. It is its own route: no
/// option of the local window is taken beside it, so no local service, observation or fixture is ever read in its place.
/// `--capture-frames` (S-85) draws `n` frames from one recovering session, one per line on standard input, each to the
/// next inherited descriptor from 3, so a launcher can change the service between frames. `--select-job <job>` (S-87)
/// draws a single capture with that published job selected and its result's detail open. `--capture-format menubar-png`
/// (S-86) draws the menu-bar meter from the same one read instead, on a light and a dark bar, as the local route does.
struct MonitorRemote: Equatable {
    let trust: URL
    let port: UInt16
    let capture: URL?
    let appearance: CaptureAppearance
    var frames: Int? = nil
    var job: String? = nil
    var meter = false
    /// The board as a capture draws it (S-128): `--capture-size WxH`, `--capture-layout compact` and `--select pool:place`, each
    /// as given; the Mac reads them when it draws, since the iPad, which builds this file too, draws no capture.
    var size: String? = nil
    var layout: String? = nil
    var place: String? = nil
    static let mostFrames = 8

    static func parse(_ arguments: [String]) throws -> MonitorRemote? {
        guard arguments.first == "--monitor-remote" else { return nil }
        var values: [String: String] = [:]
        var index = 0
        while index < arguments.count {
            guard index + 1 < arguments.count, values[arguments[index]] == nil else { throw PreviewError.invalidArguments }
            values[arguments[index]] = arguments[index + 1]
            index += 2
        }
        let allowed: Set<String> = ["--monitor-remote", "--monitor-port", "--capture", "--capture-frames", "--appearance", "--select-job",
                                    "--capture-format", "--capture-size", "--capture-layout", "--select"]
        guard Set(values.keys).isSubset(of: allowed), let trust = values["--monitor-remote"], trust.hasPrefix("/"),
              let portText = values["--monitor-port"], let port = UInt16(portText), port > 0 else {
            throw PreviewError.invalidArguments
        }
        let capture = try values["--capture"].map { value -> URL in
            guard value == "-" || value.hasPrefix("/") else { throw PreviewError.invalidArguments }
            return URL(fileURLWithPath: value == "-" ? "/dev/stdout" : value)
        }
        let frames = try values["--capture-frames"].map { value -> Int in
            // Frames are their own capture: one picture per descriptor, never beside a single capture.
            guard capture == nil, let count = Int(value), (1...mostFrames).contains(count) else { throw PreviewError.invalidArguments }
            return count
        }
        var appearance = CaptureAppearance.unspecified
        if let word = values["--appearance"] {
            // An appearance is how a capture is drawn: with no capture nothing would read it.
            guard capture != nil || frames != nil, let parsed = CaptureAppearance(rawValue: word) else { throw PreviewError.invalidAppearance }
            appearance = parsed
        }
        // A selection is what one capture draws open; the window itself starts with none.
        let job = try values["--select-job"].map { value -> String in
            guard capture != nil, !value.isEmpty, value.count <= MonitorWire.mostIDCharacters else { throw PreviewError.invalidArguments }
            return value
        }
        // The meter is one capture of its own: both bars, so no appearance, and no job is selected in it.
        let meter = try values["--capture-format"].map { value -> Bool in
            guard drawsMeter(value), capture != nil, job == nil, values["--appearance"] == nil
            else { throw PreviewError.invalidArguments }
            return true
        } ?? false
        // How the board is drawn is a single capture's: nothing else would read it (S-128).
        for key in ["--capture-size", "--capture-layout", "--select"] where values[key] != nil {
            guard capture != nil, !meter, let value = values[key], !value.isEmpty, value.count <= 2 * MonitorWire.mostIDCharacters
            else { throw PreviewError.invalidArguments }
        }
        if let layout = values["--capture-layout"], layout != "compact" { throw PreviewError.invalidArguments }
        return MonitorRemote(trust: URL(fileURLWithPath: trust), port: port, capture: capture, appearance: appearance, frames: frames, job: job,
                             meter: meter, size: values["--capture-size"], layout: values["--capture-layout"], place: values["--select"])
    }

    /// This file is also built into the iPad app, which has no menu bar and no capture formats, so it refuses every format.
    private static func drawsMeter(_ format: String) -> Bool {
        #if os(macOS)
        format == PreviewOptions.CaptureFormat.menubarPNG.rawValue
        #else
        false
        #endif
    }
}

/// `--monitor-viewer <abs store> [--enrollment <abs> --endpoint <host:port> [--confirm]] [--select <studio>]
/// [--capture <abs>|- [--appearance light|dark]]`: the Mac's viewer with its own trust storage (S-84). The store folder holds
/// the configured Studios and an isolated Keychain, so nothing reaches the login Keychain. With an enrollment the setup
/// view offers that Studio at that endpoint, and only `--confirm` trusts it; without one the selected Studio is restored
/// and read. Like the remote mode it is its own route, and nothing local is read in its place.
struct MonitorViewerLaunch: Equatable {
    let store: URL
    let enrollment: URL?
    let endpoint: String?
    let confirm: Bool
    let select: UUID?
    let capture: URL?
    let appearance: CaptureAppearance

    static func parse(_ arguments: [String]) throws -> MonitorViewerLaunch? {
        guard arguments.first == "--monitor-viewer" else { return nil }
        var values: [String: String] = [:]
        var confirm = false
        var index = 0
        while index < arguments.count {
            if arguments[index] == "--confirm" {
                guard !confirm else { throw PreviewError.invalidArguments }
                confirm = true; index += 1; continue
            }
            guard index + 1 < arguments.count, values[arguments[index]] == nil else { throw PreviewError.invalidArguments }
            values[arguments[index]] = arguments[index + 1]
            index += 2
        }
        let allowed: Set<String> = ["--monitor-viewer", "--enrollment", "--endpoint", "--select", "--capture", "--appearance"]
        guard Set(values.keys).isSubset(of: allowed), let store = values["--monitor-viewer"], store.hasPrefix("/") else {
            throw PreviewError.invalidArguments
        }
        let enrollment = try values["--enrollment"].map { value -> URL in
            guard value.hasPrefix("/") else { throw PreviewError.invalidArguments }
            return URL(fileURLWithPath: value)
        }
        // An endpoint or a confirmation belongs to an offered enrollment; a selection to a restored Studio.
        guard enrollment != nil || (values["--endpoint"] == nil && !confirm),
              enrollment == nil || values["--select"] == nil else { throw PreviewError.invalidArguments }
        let select = try values["--select"].map { value -> UUID in
            guard let id = UUID(uuidString: value) else { throw PreviewError.invalidArguments }
            return id
        }
        let capture = try values["--capture"].map { value -> URL in
            guard value == "-" || value.hasPrefix("/") else { throw PreviewError.invalidArguments }
            return URL(fileURLWithPath: value == "-" ? "/dev/stdout" : value)
        }
        var appearance = CaptureAppearance.unspecified
        if let word = values["--appearance"] {
            guard capture != nil, let parsed = CaptureAppearance(rawValue: word) else { throw PreviewError.invalidAppearance }
            appearance = parsed
        }
        return MonitorViewerLaunch(store: URL(fileURLWithPath: store), enrollment: enrollment, endpoint: values["--endpoint"],
                                   confirm: confirm, select: select, capture: capture, appearance: appearance)
    }
}
