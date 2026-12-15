import CryptoKit
import Foundation
import Security

// The Studio owner's viewers (S-84). A viewer is approved on the Studio, by its owner, apart from every Worker:
// approving mints the viewer's credential once and hands it to the owner in an enrollment file, and the Studio keeps
// only the credential's digest in its own viewer store. Revoking removes that grant. The authority reads the store
// for every request, so a revoked viewer's next read is refused, whether its window opened before or after.
//
// A viewer credential carries its role in its text, so nothing minted for another role (a Worker's pairing values,
// a fingerprint, a test trust's credential) is ever compared as one. An unreadable store refuses everyone: it is
// never taken as empty, and never replaced.

/// Whether a viewer's credential is one this Studio accepts.
protocol MonitorAuthorizing: Sendable {
    func authorizes(viewer: UUID, credential: String) -> Bool
}

/// The text of a viewer credential: the role, then 32 random bytes.
enum MonitorViewerCredential {
    static let prefix = "signalbox-viewer-v1."
    /// A fresh credential, or nil when the system has no randomness to give.
    static func mint() -> String? {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let body = Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return prefix + body
    }
    /// Whether this text is a viewer credential at all. Anything else is refused before it is compared.
    static func isViewer(_ credential: String) -> Bool {
        credential.hasPrefix(prefix) && credential.count >= prefix.count + 32 && credential.count <= 256
    }
    /// Lowercase hex SHA-256: the only form of a credential the Studio keeps.
    static func digest(_ credential: String) -> String {
        SHA256.hash(data: Data(credential.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    /// Equal digests, every byte compared whatever the first difference.
    static func same(_ left: String, _ right: String) -> Bool {
        let a = Array(left.utf8), b = Array(right.utf8)
        return a.count == b.count && zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// Where a Studio is reached. The viewer chooses it; an enrollment never carries one.
struct MonitorEndpoint: Codable, Hashable, Sendable, CustomStringConvertible {
    let host: String
    let port: UInt16

    init?(host: String, port: UInt16) {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-:")
        guard !host.isEmpty, host.count <= 253, port > 0, host.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        self.host = host; self.port = port
    }
    /// `host:port`, or `[address]:port` for an IPv6 address. Anything else is no endpoint.
    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let colon = trimmed.lastIndex(of: ":"), let port = UInt16(trimmed[trimmed.index(after: colon)...]) else { return nil }
        var host = String(trimmed[..<colon])
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        else if host.contains(":") { return nil }
        self.init(host: host, port: port)
    }
    var description: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }
}

/// What the owner hands a viewer: the Studio's identity, the viewer's identifier and its credential. It is the only
/// place the credential is written out, so it is written readable by its owner alone and never printed.
struct MonitorEnrollment: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    static let currentVersion = 1
    var version = MonitorEnrollment.currentVersion
    let studio: MonitorStudio
    let viewer: UUID
    let credential: String

    init(studio: MonitorStudio, viewer: UUID, credential: String) {
        self.studio = studio; self.viewer = viewer; self.credential = credential
    }
    var description: String { "MonitorEnrollment(studio: \(studio.id.uuidString.lowercased()), viewer: \(viewer.uuidString.lowercased()))" }
    var debugDescription: String { description }
    var trust: MonitorTestTrust { MonitorTestTrust(studio: studio, viewer: viewer, credential: credential) }

    enum Failure: Error, Equatable { case unreadable }
    /// Reads an enrollment file whole. Another version, a Studio with no name or a credential of no viewer role is no enrollment.
    static func read(_ url: URL) throws -> MonitorEnrollment {
        guard let data = try? Data(contentsOf: url), data.count <= MonitorWire.mostRequestBytes else { throw Failure.unreadable }
        return try decode(data)
    }
    static func decode(_ data: Data) throws -> MonitorEnrollment {
        guard let enrollment = try? JSONDecoder().decode(MonitorEnrollment.self, from: data),
              enrollment.version == currentVersion, !enrollment.studio.name.isEmpty,
              MonitorViewerCredential.isViewer(enrollment.credential) else { throw Failure.unreadable }
        return enrollment
    }
    func write(to url: URL) throws {
        let data = try JSONEncoder().encode(self)
        guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw Failure.unreadable
        }
    }
}

/// One approved viewer: its identifier, the name the owner gave it and its credential's digest. Never the credential.
struct MonitorViewerGrantRecord: Codable, Equatable, Sendable {
    let viewer: UUID
    let name: String
    let digest: String
    let approved: Date
}

/// The Studio's viewer store: this Studio's identity and the viewers its owner approved.
struct MonitorViewerRegistry: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version = MonitorViewerRegistry.currentVersion
    let studio: MonitorStudio
    var viewers: [MonitorViewerGrantRecord]
}

protocol MonitorViewerStoring: Sendable {
    /// nil when no viewer was ever approved here; throws when a store is there and cannot be read.
    func load() throws -> MonitorViewerRegistry?
    func save(_ registry: MonitorViewerRegistry) throws
}

/// One small JSON file, readable by its owner alone. Present but unreadable, undecodable or of another version is an
/// error, never "no viewers", so a damaged store can neither admit anyone nor be quietly replaced.
struct FileMonitorViewerStore: MonitorViewerStoring {
    let url: URL
    enum Failure: Error, Equatable { case unreadable }
    func load() throws -> MonitorViewerRegistry? {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let registry = try decoder.decode(MonitorViewerRegistry.self, from: data)
        guard registry.version == MonitorViewerRegistry.currentVersion else { throw Failure.unreadable }
        return registry
    }
    func save(_ registry: MonitorViewerRegistry) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(registry).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// The Studio's answer to "may this viewer read?": a viewer credential whose digest this Studio's store holds for
/// that viewer, read afresh for every request. A store for another Studio admits nobody here.
struct MonitorViewerAuthority: MonitorAuthorizing {
    let store: any MonitorViewerStoring
    let studio: MonitorStudio
    func authorizes(viewer: UUID, credential: String) -> Bool {
        guard MonitorViewerCredential.isViewer(credential), let registry = try? store.load(),
              registry.studio.id == studio.id, let grant = registry.viewers.first(where: { $0.viewer == viewer }) else { return false }
        return MonitorViewerCredential.same(MonitorViewerCredential.digest(credential), grant.digest)
    }
}

enum MonitorViewerError: String, Error, Equatable, CaseIterable {
    case storeUnreadable, storeNotWritten, studioNotNamed, invalidName, unknownViewer, noRandomness, enrollmentNotWritten
}

/// The owner's own requests on this Studio: approve a viewer, revoke one, list them. Only the owner's launch runs these.
struct MonitorViewerOwner: Sendable {
    let store: any MonitorViewerStoring
    var now: @Sendable () -> Date = { Date() }
    var makeID: @Sendable () -> UUID = { UUID() }
    var mint: @Sendable () -> String? = { MonitorViewerCredential.mint() }

    private func load() throws -> MonitorViewerRegistry? {
        do { return try store.load() } catch { throw MonitorViewerError.storeUnreadable }
    }
    private func save(_ registry: MonitorViewerRegistry) throws {
        do { try store.save(registry) } catch { throw MonitorViewerError.storeNotWritten }
    }
    static func valid(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= MonitorWire.mostNameCharacters,
              !trimmed.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return trimmed
    }

    /// Approves one more viewer and returns its enrollment. The first approval names the Studio and makes its identity.
    func approve(name: String, studioName: String? = nil) throws -> MonitorEnrollment {
        guard let name = Self.valid(name) else { throw MonitorViewerError.invalidName }
        var registry: MonitorViewerRegistry
        if let existing = try load() {
            registry = existing
        } else {
            guard let studioName = studioName.flatMap(Self.valid) else { throw MonitorViewerError.studioNotNamed }
            registry = MonitorViewerRegistry(studio: MonitorStudio(id: makeID(), name: studioName), viewers: [])
        }
        guard let credential = mint(), MonitorViewerCredential.isViewer(credential) else { throw MonitorViewerError.noRandomness }
        let viewer = makeID()
        registry.viewers.append(MonitorViewerGrantRecord(viewer: viewer, name: name, digest: MonitorViewerCredential.digest(credential),
                                                         approved: Self.whole(now())))
        try save(registry)
        return MonitorEnrollment(studio: registry.studio, viewer: viewer, credential: credential)
    }

    /// Removes a viewer's grant. Its next read is refused; every other viewer reads on.
    @discardableResult func revoke(_ viewer: UUID) throws -> MonitorViewerGrantRecord {
        guard var registry = try load(), let index = registry.viewers.firstIndex(where: { $0.viewer == viewer }) else {
            throw MonitorViewerError.unknownViewer
        }
        let removed = registry.viewers.remove(at: index)
        try save(registry)
        return removed
    }

    func list() throws -> MonitorViewerRegistry? { try load() }
    /// A time to the second, as the store keeps it, so what was saved reads back equal.
    static func whole(_ date: Date) -> Date { Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)) }
}

/// `--monitor-viewers <abs store> approve <name> --enrollment <abs> [--studio-name <name>]`, `… revoke <viewer>` or `… list`:
/// the owner's requests on this Studio's viewer store. Each prints one JSON summary of public values: never a credential
/// or its digest.
enum MonitorViewersCommand: Equatable {
    case approve(store: URL, name: String, studioName: String?, enrollment: URL)
    case revoke(store: URL, viewer: UUID)
    case list(store: URL)

    static func parse(_ arguments: [String]) throws -> MonitorViewersCommand? {
        guard arguments.first == "--monitor-viewers" else { return nil }
        guard arguments.count >= 3, arguments[1].hasPrefix("/") else { throw PreviewError.invalidArguments }
        let store = URL(fileURLWithPath: arguments[1])
        let rest = Array(arguments.dropFirst(3))
        switch arguments[2] {
        case "list" where rest.isEmpty:
            return .list(store: store)
        case "revoke" where rest.count == 1:
            guard let viewer = UUID(uuidString: rest[0]) else { throw PreviewError.invalidArguments }
            return .revoke(store: store, viewer: viewer)
        case "approve" where rest.count == 3 || rest.count == 5:
            var values: [String: String] = [:]
            var index = 1
            while index + 1 < rest.count {
                guard ["--enrollment", "--studio-name"].contains(rest[index]), values[rest[index]] == nil else { throw PreviewError.invalidArguments }
                values[rest[index]] = rest[index + 1]
                index += 2
            }
            guard let enrollment = values["--enrollment"], enrollment.hasPrefix("/") else { throw PreviewError.invalidArguments }
            return .approve(store: store, name: rest[0], studioName: values["--studio-name"], enrollment: URL(fileURLWithPath: enrollment))
        default:
            throw PreviewError.invalidArguments
        }
    }

    struct Summary: Codable, Equatable {
        struct Viewer: Codable, Equatable { let viewer: String; let name: String; let approved: Date }
        let action: String
        let studio: MonitorStudio?
        /// The viewer this request approved or revoked.
        let viewer: String?
        let viewers: [Viewer]
        let error: String?
    }

    /// Runs one owner request. An approval writes the enrollment only after the grant is saved, and takes the grant back
    /// if the enrollment cannot be written, so no grant is left that nobody holds.
    static func run(_ command: MonitorViewersCommand, owner: MonitorViewerOwner) -> (summary: Summary, succeeded: Bool) {
        func summary(_ action: String, viewer: UUID? = nil, error: MonitorViewerError? = nil) -> Summary {
            let registry = try? owner.list()
            return Summary(action: action, studio: registry?.studio, viewer: viewer?.uuidString.lowercased(),
                           viewers: (registry?.viewers ?? []).map { Summary.Viewer(viewer: $0.viewer.uuidString.lowercased(), name: $0.name,
                                                                                     approved: $0.approved) },
                           error: error?.rawValue)
        }
        do {
            switch command {
            case .list:
                _ = try owner.list()
                return (summary("list"), true)
            case .revoke(_, let viewer):
                try owner.revoke(viewer)
                return (summary("revoke", viewer: viewer), true)
            case .approve(_, let name, let studioName, let destination):
                let enrollment = try owner.approve(name: name, studioName: studioName)
                do { try enrollment.write(to: destination) }
                catch {
                    _ = try? owner.revoke(enrollment.viewer)
                    throw MonitorViewerError.enrollmentNotWritten
                }
                return (summary("approve", viewer: enrollment.viewer), true)
            }
        } catch {
            let action = switch command { case .approve: "approve"; case .revoke: "revoke"; case .list: "list" }
            return (summary(action, error: error as? MonitorViewerError ?? .storeNotWritten), false)
        }
    }

    static func main(_ command: MonitorViewersCommand) -> Never {
        let url = switch command { case .approve(let store, _, _, _), .revoke(let store, _), .list(let store): store }
        let (summary, succeeded) = run(command, owner: MonitorViewerOwner(store: FileMonitorViewerStore(url: url)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(summary) { FileHandle.standardOutput.write(data + Data("\n".utf8)) }
        exit(succeeded ? 0 : 1)
    }
}
