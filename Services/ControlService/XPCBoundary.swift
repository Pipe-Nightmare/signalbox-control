import Foundation
import Security
import ServiceManagement
// The identity-checked XPC edge and the registration seam. A peer is accepted only when its code
// signature satisfies the expected requirement; nothing here installs, registers or approves.

/// What the UI can see of the service's login-item registration. Mirrors SMAppService.Status.
enum RegistrationStatus: Equatable { case notRegistered, enabled, requiresApproval, notFound }

protocol ServiceRegistration: Sendable { func status() -> RegistrationStatus }

/// Reads (never changes) the per-user LaunchAgent registration.
struct SMAppServiceRegistration: ServiceRegistration {
    let plistName: String
    init(plistName: String = ServiceMain.launchAgentPlist) { self.plistName = plistName }
    func status() -> RegistrationStatus {
        switch SMAppService.agent(plistName: plistName).status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        default: .notRegistered
        }
    }
}

/// Concrete setup states the UI names instead of an empty or idle overview.
enum SetupState: String, Equatable, CaseIterable {
    case notRegistered, approvalNeeded, approvalRevoked, missingFromApp, unreachable
    var detailKey: String {
        switch self {
        case .notRegistered: "service.setup.notRegistered"
        case .approvalNeeded: "service.setup.approvalNeeded"
        case .approvalRevoked: "service.setup.approvalRevoked"
        case .missingFromApp: "service.setup.missing"
        case .unreachable: "service.setup.unreachable"
        }
    }
    /// `wasEnabled` separates a permission the user withdrew from one never granted.
    static func from(_ status: RegistrationStatus, wasEnabled: Bool) -> SetupState? {
        switch status {
        case .enabled: nil
        case .notRegistered: .notRegistered
        case .requiresApproval: wasEnabled ? .approvalRevoked : .approvalNeeded
        case .notFound: .missingFromApp
        }
    }
}

// MARK: - Peer identity

struct PeerCredentials: Equatable {
    let processID: Int32
}

enum PeerDecision: Equatable { case accepted, refused }

protocol PeerValidating: Sendable { func validate(_ peer: PeerCredentials) -> PeerDecision }

enum PeerRequirement {
    /// A code-signing requirement for one identifier, and for one team when given. Anything that
    /// is not a plain identifier or team id is refused, so no value can add clauses.
    static func string(identifier: String, team: String?) -> String? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        func plain(_ value: String) -> Bool {
            !value.isEmpty && value.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
        guard plain(identifier) else { return nil }
        guard let team else { return "identifier \"\(identifier)\"" }
        guard plain(team) else { return nil }
        return "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }
}

/// Accepts a peer only if its running code satisfies `requirement`. An unreadable peer, an
/// unsigned one, or an invalid requirement is a refusal.
struct CodeSignaturePeerValidator: PeerValidating {
    let requirement: String
    func validate(_ peer: PeerCredentials) -> PeerDecision {
        var guest: SecCode?
        let attributes = [kSecGuestAttributePid: Int(peer.processID)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess, let guest else { return .refused }
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess, let compiled else { return .refused }
        return SecCodeCheckValidity(guest, [], compiled) == errSecSuccess ? .accepted : .refused
    }
}

// MARK: - Wire

@objc protocol ControlServiceXPC {
    func attach(reply: @escaping (Data?, String?) -> Void)
    func snapshot(client: String, reply: @escaping (Data?, String?) -> Void)
    func changes(client: String, after: UInt64, reply: @escaping (Data?, String?) -> Void)
    func detach(client: String, reply: @escaping () -> Void)
    func drain(client: String, reply: @escaping (Data?, String?) -> Void)
}

private func failure(_ error: Error) -> String { (error as? ServiceError) == .unknownClient ? "unknownClient" : "unavailable" }

final class XPCServiceAdapter: NSObject, ControlServiceXPC, @unchecked Sendable {
    private let host: ControlServiceHost
    init(_ host: ControlServiceHost) { self.host = host }
    private func encode<T: Encodable>(_ value: T, _ reply: (Data?, String?) -> Void) {
        do { reply(try JSONEncoder().encode(value), nil) } catch { reply(nil, "unavailable") }
    }
    func attach(reply: @escaping (Data?, String?) -> Void) {
        Task {
            do { encode(try await host.attach(), reply) } catch { reply(nil, failure(error)) }
        }
    }
    func snapshot(client: String, reply: @escaping (Data?, String?) -> Void) {
        Task {
            guard let id = UUID(uuidString: client) else { return reply(nil, "unknownClient") }
            do { encode(try await host.snapshot(id), reply) } catch { reply(nil, failure(error)) }
        }
    }
    func changes(client: String, after: UInt64, reply: @escaping (Data?, String?) -> Void) {
        Task {
            guard let id = UUID(uuidString: client) else { return reply(nil, "unknownClient") }
            do { encode(try await host.changes(id, after: after), reply) } catch { reply(nil, failure(error)) }
        }
    }
    func detach(client: String, reply: @escaping () -> Void) {
        Task {
            if let id = UUID(uuidString: client) { await host.detach(id) }
            reply()
        }
    }
    func drain(client: String, reply: @escaping (Data?, String?) -> Void) {
        Task {
            guard let id = UUID(uuidString: client) else { return reply(nil, "unknownClient") }
            do { encode(try await host.drain(id), reply) } catch { reply(nil, failure(error)) }
        }
    }
}

/// Refuses every peer the validator refuses, before any object is exported to it. The
/// requirement, when given, is also enforced by the system on the connection itself, which is
/// bound to the peer's audit token and so cannot be defeated by pid reuse.
final class ServiceListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let host: ControlServiceHost
    private let validator: any PeerValidating
    private let requirement: String?
    private(set) var refusedCount = 0
    init(host: ControlServiceHost, validator: any PeerValidating, requirement: String?) {
        self.host = host; self.validator = validator; self.requirement = requirement
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard validator.validate(PeerCredentials(processID: connection.processIdentifier)) == .accepted else {
            refusedCount += 1
            return false
        }
        if let requirement { connection.setCodeSigningRequirement(requirement) }
        connection.exportedInterface = NSXPCInterface(with: ControlServiceXPC.self)
        connection.exportedObject = XPCServiceAdapter(host)
        connection.resume()
        return true
    }
}

/// The UI side of the wire. A refused or dead connection surfaces as `unavailable`.
final class XPCEndpoint: ServiceEndpoint, @unchecked Sendable {
    private let connection: NSXPCConnection
    init(endpoint: NSXPCListenerEndpoint, serviceRequirement: String? = nil) {
        connection = NSXPCConnection(listenerEndpoint: endpoint)
        configure(serviceRequirement)
    }
    init(machService: String = ServiceMain.machServiceName, serviceRequirement: String? = nil) {
        connection = NSXPCConnection(machServiceName: machService)
        configure(serviceRequirement)
    }
    private func configure(_ requirement: String?) {
        connection.remoteObjectInterface = NSXPCInterface(with: ControlServiceXPC.self)
        if let requirement { connection.setCodeSigningRequirement(requirement) }
        connection.resume()
    }
    func close() { connection.invalidate() }

    private final class Once<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?
        init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }
        func finish(_ result: Result<T, Error>) {
            lock.lock(); let taken = continuation; continuation = nil; lock.unlock()
            taken?.resume(with: result)
        }
    }
    private func call<T: Decodable>(_ type: T.Type,
                                    _ body: @escaping (ControlServiceXPC, @escaping (Data?, String?) -> Void) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            let once = Once(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in once.finish(.failure(ServiceError.unavailable)) }
            guard let service = proxy as? ControlServiceXPC else { return once.finish(.failure(ServiceError.unavailable)) }
            body(service) { data, reason in
                if let reason { return once.finish(.failure(reason == "unknownClient" ? ServiceError.unknownClient : ServiceError.unavailable)) }
                guard let data, let value = try? JSONDecoder().decode(T.self, from: data) else {
                    return once.finish(.failure(ServiceError.badReply))
                }
                once.finish(.success(value))
            }
        }
    }
    func attach() async throws -> ServiceAttachment {
        try await call(ServiceAttachment.self) { $0.attach(reply: $1) }
    }
    func snapshot(_ client: UUID) async throws -> ServiceSnapshot {
        try await call(ServiceSnapshot.self) { $0.snapshot(client: client.uuidString, reply: $1) }
    }
    func changes(_ client: UUID, after cursor: UInt64) async throws -> ServiceChanges {
        try await call(ServiceChanges.self) { $0.changes(client: client.uuidString, after: cursor, reply: $1) }
    }
    func drain(_ client: UUID) async throws -> ServiceSnapshot {
        try await call(ServiceSnapshot.self) { $0.drain(client: client.uuidString, reply: $1) }
    }
    func detach(_ client: UUID) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let box = DoneOnce(done)
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in box.finish() }
            guard let service = proxy as? ControlServiceXPC else { return box.finish() }
            service.detach(client: client.uuidString) { box.finish() }
        }
    }
    private final class DoneOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Never>?
        init(_ continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }
        func finish() { lock.lock(); let taken = continuation; continuation = nil; lock.unlock(); taken?.resume() }
    }
}
