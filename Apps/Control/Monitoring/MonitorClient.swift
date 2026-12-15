import Foundation
import Network

// The Mac's remote client (S-83). It sends the one request the monitor protocol has, a `read` naming the
// configured Studio, this viewer and its credential, and accepts a reply only if it is this protocol's
// version and names the configured Studio. Everything else is a failure the window names. The client has
// a transport and nothing else: it holds no local service endpoint, so a Studio it cannot read is shown
// as unavailable and never replaced by this Mac's own readings.
//
// The transport is injected. The loopback transport dials this Mac's own loopback address only, which is
// where the isolated demonstration service listens; the private route to another Mac is S-84's.

/// Carries one request to the Studio and brings back its reply.
protocol MonitorTransport: Sendable {
    func exchange(_ request: Data) async throws -> Data
}

enum MonitorTransportError: Error, Equatable { case unreachable, oversized, timedOut }

/// One framed request and one framed reply over TCP to this Mac's loopback address.
struct LoopbackMonitorTransport: MonitorTransport {
    let port: UInt16
    var timeout: Duration = .seconds(5)

    func exchange(_ request: Data) async throws -> Data {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { throw MonitorTransportError.unreachable }
        let connection = NWConnection(host: .ipv4(.loopback), port: endpointPort, using: .tcp)
        let queue = DispatchQueue(label: "signalbox.monitor.client")
        defer { connection.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            let once = LinkOnce(continuation)
            queue.asyncAfter(deadline: .now() + .milliseconds(Int(timeout.components.seconds * 1000))) {
                once.finish(.failure(MonitorTransportError.timedOut)); connection.cancel()
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: LinkWire.framed(request), completion: .contentProcessed { error in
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
    private static func receive(_ connection: NWConnection, _ once: LinkOnce<Data>) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { header, _, _, _ in
            guard let header, header.count == 4 else { once.finish(.failure(MonitorTransportError.unreachable)); return }
            let count = LinkWire.count(header: header)
            guard count > 0, count <= MonitorWire.mostReplyBytes else { once.finish(.failure(MonitorTransportError.oversized)); return }
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { payload, _, _, _ in
                guard let payload, payload.count == count else { once.finish(.failure(MonitorTransportError.unreachable)); return }
                once.finish(.success(payload))
            }
        }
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

/// `--monitor-remote <trust file> --monitor-port <port> [--capture <abs>|- [--appearance light|dark]]`: the Mac's remote
/// mode, reading the Studio the trust file names through the loopback port. It is its own route: no option of the local
/// window is taken beside it, so no local service, observation or fixture is ever read in its place.
struct MonitorRemote: Equatable {
    let trust: URL
    let port: UInt16
    let capture: URL?
    let appearance: CaptureAppearance

    static func parse(_ arguments: [String]) throws -> MonitorRemote? {
        guard arguments.first == "--monitor-remote" else { return nil }
        var values: [String: String] = [:]
        var index = 0
        while index < arguments.count {
            guard index + 1 < arguments.count, values[arguments[index]] == nil else { throw PreviewError.invalidArguments }
            values[arguments[index]] = arguments[index + 1]
            index += 2
        }
        let allowed: Set<String> = ["--monitor-remote", "--monitor-port", "--capture", "--appearance"]
        guard Set(values.keys).isSubset(of: allowed), let trust = values["--monitor-remote"], trust.hasPrefix("/"),
              let portText = values["--monitor-port"], let port = UInt16(portText), port > 0 else {
            throw PreviewError.invalidArguments
        }
        let capture = try values["--capture"].map { value -> URL in
            guard value == "-" || value.hasPrefix("/") else { throw PreviewError.invalidArguments }
            return URL(fileURLWithPath: value == "-" ? "/dev/stdout" : value)
        }
        var appearance = CaptureAppearance.unspecified
        if let word = values["--appearance"] {
            // An appearance is how a capture is drawn: with no capture nothing would read it.
            guard capture != nil, let parsed = CaptureAppearance(rawValue: word) else { throw PreviewError.invalidAppearance }
            appearance = parsed
        }
        return MonitorRemote(trust: URL(fileURLWithPath: trust), port: port, capture: capture, appearance: appearance)
    }
}
