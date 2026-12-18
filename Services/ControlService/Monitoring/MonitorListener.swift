import CryptoKit
import Foundation
import Network

// Who may read the monitor projection, and the listener that answers them (S-83).
//
// The listener is off unless it is explicitly configured, and it listens on this Mac's loopback address
// only: the private route to another Mac is configured by the owner, never by this listener. Being able to
// reach the port grants nothing. Every request names the protocol version, the Studio it
// means to read, the viewer and that viewer's credential; the service answers only a `read` from a
// viewer its authorization accepts, for the Studio it is. Each connection carries one framed request
// and one framed reply and is then closed.
//
// The responder reads the published reading and nothing else. It holds no `ServiceEndpoint`, so no
// request can attach, drain, dispatch, take a lease or run a report, whatever it says.
//
// Who is allowed is `MonitorViewerAuthority` (S-84): the viewers the owner approved, read from the Studio's
// viewer store for every request, so a revocation refuses the next read without a restart. Test trust, one
// viewer and its credential in a file the caller owns, remains the seam tests inject. Either way the service
// keeps only a credential's digest and compares digests in constant time.

/// One viewer's grant, held as the digest of its credential.
struct MonitorViewerGrant: MonitorAuthorizing {
    let viewer: UUID
    private let digest: Data
    init(viewer: UUID, credential: String) {
        self.viewer = viewer; digest = Self.digest(credential)
    }
    init(_ trust: MonitorTestTrust) { self.init(viewer: trust.viewer, credential: trust.credential) }
    static func digest(_ credential: String) -> Data { Data(SHA256.hash(data: Data(credential.utf8))) }
    func authorizes(viewer: UUID, credential: String) -> Bool {
        let presented = Self.digest(credential)
        // Every byte is compared whatever the first difference, and the viewer is checked after.
        let same = zip(presented, digest).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0 && presented.count == digest.count
        return same && viewer == self.viewer
    }
}

/// Answers one request from its bytes. It is the whole of what a viewer can ask.
final class MonitorResponder: @unchecked Sendable {
    private let studio: MonitorStudio
    private let authorization: any MonitorAuthorizing
    private let source: any MonitorReadingSource
    init(studio: MonitorStudio, authorization: any MonitorAuthorizing, source: any MonitorReadingSource) {
        self.studio = studio; self.authorization = authorization; self.source = source
    }

    /// The reply to one request. The version is judged first, so a later version's different shape is
    /// refused as its version and not as damage; the published reading is read only for an accepted read.
    func reply(_ request: Data) async -> MonitorReply {
        guard request.count <= MonitorWire.mostRequestBytes else { return MonitorReply(.oversized) }
        struct Versioned: Decodable { let version: Int }
        guard let versioned = try? JSONDecoder().decode(Versioned.self, from: request) else { return MonitorReply(.malformed) }
        guard versioned.version == MonitorWire.version else { return MonitorReply(.unsupportedVersion) }
        guard let decoded = try? JSONDecoder().decode(MonitorRequest.self, from: request) else { return MonitorReply(.malformed) }
        guard decoded.request == MonitorWire.read else { return MonitorReply(.unsupportedRequest) }
        // Route access grants nothing: an unknown viewer learns only that it is not authorized.
        guard authorization.authorizes(viewer: decoded.viewer, credential: decoded.credential) else { return MonitorReply(.unauthorized) }
        guard decoded.studio == studio.id else { return MonitorReply(.wrongStudio) }
        return MonitorReply(MonitorPublisher.snapshot(await source.publishedReading(), studio: studio))
    }

    /// The reply as sent.
    func answer(_ request: Data) async -> Data {
        (try? JSONEncoder().encode(await reply(request))) ?? Data()
    }
}

/// The monitor's listener. Disabled by default; loopback only.
final class MonitorListener: @unchecked Sendable {
    struct Configuration: Equatable, Sendable {
        /// Nothing listens unless this is true.
        var enabled = false
        /// Zero asks the system for a free port.
        var port: UInt16 = 0
        static let disabled = Configuration()
    }
    enum StartFailure: Error, Equatable { case disabled, notListening }

    private let configuration: Configuration
    private let responder: MonitorResponder
    private let queue = DispatchQueue(label: "signalbox.monitor.listener")
    private var listener: NWListener?

    init(configuration: Configuration = .disabled, responder: MonitorResponder) {
        self.configuration = configuration; self.responder = responder
    }
    deinit { listener?.cancel() }

    /// Opens the loopback port and returns it, or says why not.
    func start() async throws -> UInt16 {
        guard configuration.enabled else { throw StartFailure.disabled }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: configuration.port) ?? .any)
        guard let listener = try? NWListener(using: parameters) else { throw StartFailure.notListening }
        let queue = self.queue
        return try await withCheckedThrowingContinuation { continuation in
            let once = LinkOnce(continuation)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: once.finish(.success(listener.port?.rawValue ?? 0))
                case .failed, .waiting: listener.cancel(); once.finish(.failure(StartFailure.notListening))
                case .cancelled: once.finish(.failure(StartFailure.notListening))
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                self.serve(connection)
            }
            queue.async { self.listener = listener }
            listener.start(queue: queue)
        }
    }
    func stop() { queue.async { self.listener?.cancel(); self.listener = nil } }

    /// One framed request, one framed reply, then the connection is closed.
    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [responder] header, _, _, _ in
            guard let header, header.count == 4 else { connection.cancel(); return }
            let count = LinkWire.count(header: header)
            guard count > 0, count <= MonitorWire.mostRequestBytes else {
                Self.send(MonitorReply(.oversized), on: connection); return
            }
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { payload, _, _, _ in
                guard let payload, payload.count == count else { connection.cancel(); return }
                Task {
                    let reply = await responder.answer(payload)
                    connection.send(content: LinkWire.framed(reply), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
    }
    private static func send(_ reply: MonitorReply, on connection: NWConnection) {
        let data = (try? JSONEncoder().encode(reply)) ?? Data()
        connection.send(content: LinkWire.framed(data), completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// `--monitor-serve <viewer store> --observe-snapshot <abs> --pools-snapshot <abs> [--results-snapshot <abs>]
/// [--runner-snapshot <abs>]... [--history-replay <abs .jsonl>]`: an isolated service over those replay files, with the monitor listener enabled on
/// loopback, until the process is ended. It answers the viewers the store's owner approved, as the Studio the store
/// names, and reads the store for every request (S-84). A results file (S-87) is a JSON list of `RecordedResult`s
/// published as this Studio's recorded results in place of the gates the isolated service returned, which are none.
/// Each runner snapshot is one Lockkeeper publication replayed as its runner's queue (S-88). A history replay (S-129) is read
/// as the local `--history-replay` capture reads it, once: its day is published as this Studio's slot history, and its last
/// pools reading as the Studio's pools with no queues beside them, as the local replay reads none, so the remote board and the
/// local replay draw one day. It prints one JSON line
/// naming its port and nothing else. Nothing live is read: every source is a file the caller names.
enum MonitorServe {
    struct Options: Equatable {
        let viewers: URL
        let studioSnapshot: URL
        let poolsSnapshot: URL
        let port: UInt16
        var resultsSnapshot: URL? = nil
        var runnerSnapshots: [URL] = []
        var historyReplay: URL? = nil
        /// The device report and the recorded link reading the service publishes as its machines (S-130).
        var devicesSnapshot: URL? = nil
        var linkSnapshot: URL? = nil
    }
    /// The isolated service's published reading with a history replay's day and last pools reading in place of its own (S-129).
    /// The service's queues were read beside its own pools, not the replay's, so with the replay's pools none are published.
    struct ReplayedHistory: MonitorReadingSource {
        let host: any MonitorReadingSource
        let history: HoldHistory.Export
        let pools: ResourceRowsContent?
        func publishedReading() async -> PublishedReading {
            let reading = await host.publishedReading()
            return PublishedReading(generation: reading.generation, revision: reading.revision, resources: pools ?? reading.resources,
                                    jobs: reading.jobs, results: reading.results, queues: pools == nil ? reading.queues : nil, history: history)
        }
    }
    /// The isolated service's published reading with the results file's records as its recorded results.
    struct RecordedReading: MonitorReadingSource {
        let host: any MonitorReadingSource
        let results: [RecordedResult]
        func publishedReading() async -> PublishedReading {
            var reading = await host.publishedReading()
            reading.results = results
            return reading
        }
    }
    /// At most this many runner publications are replayed.
    static let mostRunnerSnapshots = 8
    static func parse(_ arguments: [String]) throws -> Options? {
        guard arguments.first == "--monitor-serve" else { return nil }
        var values: [String: String] = [:]
        var runners: [URL] = []
        var index = 0
        while index < arguments.count {
            guard index + 1 < arguments.count else { throw PreviewError.invalidArguments }
            if arguments[index] == "--runner-snapshot" {
                let file = arguments[index + 1]
                guard file.hasPrefix("/"), runners.count < mostRunnerSnapshots else { throw PreviewError.invalidArguments }
                runners.append(URL(fileURLWithPath: file)); index += 2; continue
            }
            guard values[arguments[index]] == nil else { throw PreviewError.invalidArguments }
            values[arguments[index]] = arguments[index + 1]
            index += 2
        }
        let allowed: Set<String> = ["--monitor-serve", "--observe-snapshot", "--pools-snapshot", "--monitor-port", "--results-snapshot",
                                    "--history-replay", "--devices-snapshot", "--link-snapshot"]
        guard Set(values.keys).isSubset(of: allowed), let viewers = values["--monitor-serve"], let studio = values["--observe-snapshot"],
              let pools = values["--pools-snapshot"], [viewers, studio, pools].allSatisfy({ $0.hasPrefix("/") }),
              ["--results-snapshot", "--history-replay", "--devices-snapshot", "--link-snapshot"].allSatisfy({ values[$0]?.hasPrefix("/") ?? true }) else {
            throw PreviewError.invalidArguments
        }
        var port: UInt16 = 0
        if let given = values["--monitor-port"] {
            guard let parsed = UInt16(given) else { throw PreviewError.invalidArguments }
            port = parsed
        }
        return Options(viewers: URL(fileURLWithPath: viewers), studioSnapshot: URL(fileURLWithPath: studio),
                       poolsSnapshot: URL(fileURLWithPath: pools), port: port,
                       resultsSnapshot: values["--results-snapshot"].map { URL(fileURLWithPath: $0) }, runnerSnapshots: runners,
                       historyReplay: values["--history-replay"].map { URL(fileURLWithPath: $0) },
                       devicesSnapshot: values["--devices-snapshot"].map { URL(fileURLWithPath: $0) },
                       linkSnapshot: values["--link-snapshot"].map { URL(fileURLWithPath: $0) })
    }
    /// The service host, its responder and its listener for these options. The host is not started here.
    static func compose(_ options: Options, studio: MonitorStudio, authorization: any MonitorAuthorizing,
                        results: [RecordedResult]? = nil,
                        replay: (export: HoldHistory.Export, pools: ResourceRowsContent?)? = nil) -> (host: ControlServiceHost, listener: MonitorListener) {
        var observe = ObserveOptions()
        observe.snapshot = options.studioSnapshot
        observe.poolsSnapshot = options.poolsSnapshot
        observe.devicesSnapshot = options.devicesSnapshot
        observe.linkSnapshot = options.linkSnapshot
        // Each publication is read once, at its own observation time, as the local replay reads it.
        observe.runnerReplay = options.runnerSnapshots.map { RunnerObservation.read($0) }
        let host = observe.isolatedService()
        var source: any MonitorReadingSource = results.map { RecordedReading(host: host, results: $0) } ?? host
        if let replay { source = ReplayedHistory(host: source, history: replay.export, pools: replay.pools) }
        let responder = MonitorResponder(studio: studio, authorization: authorization, source: source)
        return (host, MonitorListener(configuration: .init(enabled: true, port: options.port), responder: responder))
    }
    static func run(_ options: Options) -> Never {
        // The Studio is the one the store names; a store that is missing or unreadable serves nobody.
        let store = FileMonitorViewerStore(url: options.viewers)
        guard let registry = try? store.load() else { fputs("Monitor viewer store could not be read\n", stderr); exit(2) }
        var results: [RecordedResult]?
        if let file = options.resultsSnapshot {
            guard let data = try? Data(contentsOf: file), let decoded = try? JSONDecoder().decode([RecordedResult].self, from: data) else {
                fputs("Recorded results could not be read\n", stderr); exit(2)
            }
            results = decoded
        }
        var replay: (export: HoldHistory.Export, pools: ResourceRowsContent?)?
        if let file = options.historyReplay {
            guard let replayed = try? HoldHistoryReplay.replay(file) else { fputs("History replay could not be read\n", stderr); exit(2) }
            replay = replayed
        }
        let (host, listener) = compose(options, studio: registry.studio, authorization: MonitorViewerAuthority(store: store, studio: registry.studio),
                                       results: results, replay: replay)
        Task.detached {
            // The port is announced only once the first whole reading is in, so no viewer reads an empty service.
            await host.startObserving()
            do {
                let port = try await listener.start()
                FileHandle.standardOutput.write(Data("{\"port\":\(port)}\n".utf8))
            } catch { fputs("Monitor listener did not start\n", stderr); exit(1) }
        }
        // The listener lives as long as this process; the launcher ends it.
        withExtendedLifetime((host, listener)) { dispatchMain() }
    }
}
