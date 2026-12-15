import Foundation
import Security

// What a viewer Mac keeps about the Studios it reads (S-84). The public half, each Studio's identity, the endpoint the
// viewer chose and its viewer identifier, is a small file; the credential the Studio's owner issued goes only into the
// platform Keychain, under that Studio's identifier. Setup is explicit: an enrollment is offered at an endpoint, its
// Studio is shown, and nothing is saved until the person trusts it. An endpoint that now presents a different Studio is
// shown as a changed identity and is trusted again only the same way. Reading never changes what is trusted.

/// A Studio this Mac is set up to read. Public values only.
struct MonitorConfiguredStudio: Codable, Equatable, Sendable {
    let studio: MonitorStudio
    let endpoint: MonitorEndpoint
    let viewer: UUID
    let trusted: Date
}

/// Every Studio this Mac is set up to read, and the one selected.
struct MonitorViewerConfiguration: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version = MonitorViewerConfiguration.currentVersion
    var studios: [MonitorConfiguredStudio] = []
    var selected: UUID?
}

protocol MonitorConfigurationStoring: Sendable {
    /// nil when nothing was ever set up; throws when a file is there and cannot be read.
    func load() throws -> MonitorViewerConfiguration?
    func save(_ configuration: MonitorViewerConfiguration) throws
}

struct FileMonitorConfigurationStore: MonitorConfigurationStoring {
    let url: URL
    enum Failure: Error, Equatable { case unreadable }
    func load() throws -> MonitorViewerConfiguration? {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let configuration = try decoder.decode(MonitorViewerConfiguration.self, from: data)
        guard configuration.version == MonitorViewerConfiguration.currentVersion else { throw Failure.unreadable }
        return configuration
    }
    func save(_ configuration: MonitorViewerConfiguration) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(configuration).write(to: url, options: .atomic)
    }
}

// MARK: - Keychain

enum MonitorKeychainFailure: Error, Equatable { case status(Int32) }

/// The Keychain, as far as a viewer credential needs it: one generic password per Studio.
protocol MonitorCredentialKeychain: Sendable {
    /// The credential kept for this Studio, or nil when there is none.
    func credential(studio: UUID) throws -> String?
    func store(_ credential: String, studio: UUID) throws
    func remove(studio: UUID) throws
}

/// The platform Keychain. With no target it is the user's own; a target is one Keychain file, which is how an isolated
/// store and a test keep every item out of the login Keychain. An iPad has only its app's own Keychain items (S-89): the
/// same item, with no target to name.
struct SystemMonitorKeychain: MonitorCredentialKeychain, @unchecked Sendable {
    static let service = "com.signalbox.control.monitor.viewer"
    #if os(macOS)
    var target: SecKeychain? = nil
    #endif

    private func item(_ studio: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: studio.uuidString.lowercased()]
    }
    private func searching(_ query: [CFString: Any]) -> [CFString: Any] {
        #if os(macOS)
        guard let target else { return query }
        var query = query
        query[kSecMatchSearchList] = [target] as CFArray
        return query
        #else
        return query
        #endif
    }

    func credential(studio: UUID) throws -> String? {
        var query = searching(item(studio))
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data, let text = String(data: data, encoding: .utf8) else {
            throw MonitorKeychainFailure.status(status == errSecSuccess ? errSecDecode : status)
        }
        return text
    }
    /// Replaces the credential in place where there is one, so a failed write never leaves a Studio with none.
    func store(_ credential: String, studio: UUID) throws {
        let value = [kSecValueData: Data(credential.utf8)] as CFDictionary
        let updated = SecItemUpdate(searching(item(studio)) as CFDictionary, value)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw MonitorKeychainFailure.status(updated) }
        var attributes = item(studio)
        attributes[kSecValueData] = Data(credential.utf8)
        attributes[kSecAttrLabel] = "Signalbox Control viewer"
        #if os(macOS)
        if let target { attributes[kSecUseKeychain] = target }
        #endif
        let added = SecItemAdd(attributes as CFDictionary, nil)
        guard added == errSecSuccess else { throw MonitorKeychainFailure.status(added) }
    }
    func remove(studio: UUID) throws {
        let status = SecItemDelete(searching(item(studio)) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw MonitorKeychainFailure.status(status) }
    }
}

#if os(macOS)
/// The file-Keychain calls an isolated store needs, deprecated and kept here. A Mac's only: an iPad has no file Keychain.
private protocol IsolatedKeychainCalls {
    static func open(_ path: String) -> SecKeychain?
    static func delete(_ keychain: SecKeychain) -> OSStatus
}
private enum LegacyIsolatedKeychain: IsolatedKeychainCalls {
    /// Not a secret: the file holds only what an isolated run put there, and every run must reopen it unattended.
    private static let isolationKey = "signalbox-isolated-viewer-store"
    @available(macOS, deprecated: 10.10)
    static func open(_ path: String) -> SecKeychain? {
        let length = UInt32(isolationKey.utf8.count)
        var keychain: SecKeychain?
        if FileManager.default.fileExists(atPath: path) {
            guard SecKeychainOpen(path, &keychain) == errSecSuccess, let keychain,
                  SecKeychainUnlock(keychain, length, isolationKey, true) == errSecSuccess else { return nil }
            return keychain
        }
        guard SecKeychainCreate(path, length, isolationKey, false, nil, &keychain) == errSecSuccess else { return nil }
        return keychain
    }
    @available(macOS, deprecated: 10.10)
    static func delete(_ keychain: SecKeychain) -> OSStatus { SecKeychainDelete(keychain) }
}

/// An isolated store's own Keychain file, made on first use inside the store folder and never added to the user's
/// search list. Only an isolated launch and the tests open one.
enum MonitorIsolatedKeychain {
    static let fileName = "viewer.keychain-db"
    private static let calls = LegacyIsolatedKeychain.self as any IsolatedKeychainCalls.Type
    static func open(folder: URL) -> SecKeychain? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return calls.open(folder.appendingPathComponent(fileName).path)
    }
    @discardableResult static func delete(_ keychain: SecKeychain) -> OSStatus { calls.delete(keychain) }
}
#endif

// MARK: - Setup

/// Where setup stands. Every state but `ready` is shown in the setup view with what to do next; none is ever a reading.
enum MonitorSetupState: Equatable, Sendable {
    /// No Studio is set up or selected.
    case needsStudio
    /// The file offered is not a viewer enrollment.
    case enrollmentUnreadable
    /// An enrollment was offered with no usable endpoint: setup stays open until one is chosen.
    case needsEndpoint(MonitorStudio)
    /// An enrollment's Studio at a chosen endpoint, waiting for the person to trust it.
    case confirm(MonitorStudio, MonitorEndpoint)
    /// The endpoint was trusted as another Studio: trusting this one replaces that one, and only on request.
    case identityChanged(previous: MonitorStudio, presented: MonitorStudio, endpoint: MonitorEndpoint)
    /// The Keychain refused to read or keep the credential.
    case keychainDenied
    /// The selected Studio's credential is not in the Keychain.
    case credentialMissing(MonitorStudio)
    /// The Studio settings could not be read or saved. Nothing was changed.
    case storeFailed
    case ready(MonitorConfiguredStudio)

    var name: String {
        switch self {
        case .needsStudio: "needsStudio"
        case .enrollmentUnreadable: "enrollmentUnreadable"
        case .needsEndpoint: "needsEndpoint"
        case .confirm: "confirm"
        case .identityChanged: "identityChanged"
        case .keychainDenied: "keychainDenied"
        case .credentialMissing: "credentialMissing"
        case .storeFailed: "storeFailed"
        case .ready: "ready"
        }
    }
    static let names = ["needsStudio", "enrollmentUnreadable", "needsEndpoint", "confirm", "identityChanged", "keychainDenied",
                        "credentialMissing", "storeFailed", "ready"]
    var key: String { "monitor.setup.state." + name }
    /// A state that stops reading and wants the person to act.
    var needsAttention: Bool {
        switch self {
        case .enrollmentUnreadable, .identityChanged, .keychainDenied, .credentialMissing, .storeFailed: true
        default: false
        }
    }
}

/// The viewer's setup: the configured Studios, the selected one with its credential, and an offered enrollment.
@MainActor final class MonitorSetupModel: ObservableObject {
    @Published private(set) var state = MonitorSetupState.needsStudio
    @Published private(set) var configuration = MonitorViewerConfiguration()
    private let store: any MonitorConfigurationStoring
    private let keychain: any MonitorCredentialKeychain
    private let now: () -> Date
    /// The selected Studio's credential, held only while it is ready.
    private var credential: String?
    private var offered: MonitorEnrollment?
    private var offeredEndpoint: MonitorEndpoint?

    init(store: any MonitorConfigurationStoring, keychain: any MonitorCredentialKeychain, now: @escaping () -> Date = { Date() }) {
        self.store = store; self.keychain = keychain; self.now = now
    }

    /// What a launch does first: the configured Studios, and the selected one restored with its Keychain credential.
    func restore() {
        offered = nil; offeredEndpoint = nil; credential = nil
        do { configuration = try store.load() ?? MonitorViewerConfiguration() }
        catch { state = .storeFailed; return }
        guard let id = configuration.selected, let selected = configuration.studios.first(where: { $0.studio.id == id }) else {
            state = .needsStudio; return
        }
        resume(selected)
    }
    private func resume(_ configured: MonitorConfiguredStudio) {
        do {
            guard let stored = try keychain.credential(studio: configured.studio.id), MonitorViewerCredential.isViewer(stored) else {
                state = .credentialMissing(configured.studio); return
            }
            credential = stored
            state = .ready(configured)
        } catch { state = .keychainDenied }
    }

    /// Selects one of the configured Studios and restores its credential. The selection is saved first.
    func select(_ id: UUID) {
        guard let chosen = configuration.studios.first(where: { $0.studio.id == id }) else { return }
        offered = nil; offeredEndpoint = nil; credential = nil
        var next = configuration
        next.selected = id
        do { try store.save(next) } catch { state = .storeFailed; return }
        configuration = next
        resume(chosen)
    }

    /// Offers an enrollment at the endpoint the viewer chose. Nothing is saved or read until `confirm()`.
    func offer(_ enrollment: MonitorEnrollment, endpoint text: String?) {
        offered = enrollment; credential = nil
        guard let endpoint = text.flatMap(MonitorEndpoint.init) else {
            offeredEndpoint = nil; state = .needsEndpoint(enrollment.studio); return
        }
        offeredEndpoint = endpoint
        if let previous = configuration.studios.first(where: { $0.endpoint == endpoint && $0.studio.id != enrollment.studio.id }) {
            state = .identityChanged(previous: previous.studio, presented: enrollment.studio, endpoint: endpoint)
        } else {
            state = .confirm(enrollment.studio, endpoint)
        }
    }
    func offer(file url: URL, endpoint: String?) {
        do { offer(try MonitorEnrollment.read(url), endpoint: endpoint) }
        catch { offered = nil; offeredEndpoint = nil; credential = nil; state = .enrollmentUnreadable }
    }
    /// The address field of an offered enrollment.
    func choose(endpoint: String) {
        guard let offered else { return }
        offer(offered, endpoint: endpoint)
    }
    /// The endpoint text the setup view starts from.
    var offeredEndpointText: String? { offeredEndpoint?.description }

    /// The person's explicit trust of the offered Studio: the credential goes into the Keychain first, then the Studio is
    /// configured and selected. A Studio this replaces, at the same endpoint or with the same identity, leaves with its
    /// credential. A refusal at either step changes nothing that was configured.
    func confirm() {
        guard let enrollment = offered, let endpoint = offeredEndpoint else { return }
        switch state {
        case .confirm, .identityChanged, .keychainDenied, .storeFailed: break
        default: return
        }
        let replaced = configuration.studios.filter { $0.endpoint == endpoint || $0.studio.id == enrollment.studio.id }
        let configured = MonitorConfiguredStudio(studio: enrollment.studio, endpoint: endpoint, viewer: enrollment.viewer,
                                                 trusted: MonitorViewerOwner.whole(now()))
        do { try keychain.store(enrollment.credential, studio: enrollment.studio.id) } catch { state = .keychainDenied; return }
        var next = configuration
        next.studios.removeAll { replaced.contains($0) }
        next.studios.append(configured)
        next.selected = configured.studio.id
        do { try store.save(next) } catch { state = .storeFailed; return }
        for old in replaced where old.studio.id != configured.studio.id { try? keychain.remove(studio: old.studio.id) }
        configuration = next
        offered = nil; offeredEndpoint = nil
        credential = enrollment.credential
        state = .ready(configured)
    }

    /// Try again after the Keychain or the store refused: the offered trust if there is one, else the selected Studio.
    func retry() {
        if offered != nil, offeredEndpoint != nil { confirm() } else { restore() }
    }

    /// The selected Studio, while it is ready.
    var selected: MonitorConfiguredStudio? {
        if case .ready(let configured) = state { configured } else { nil }
    }
    /// What the client reads with, while the selected Studio is ready.
    var trust: MonitorTestTrust? {
        guard let selected, let credential else { return nil }
        return MonitorTestTrust(studio: selected.studio, viewer: selected.viewer, credential: credential)
    }
    /// The Studio an offered enrollment names, while one is offered.
    var offeredStudio: MonitorStudio? { offered?.studio }

    /// One line a log may carry: the state and the Studio's identifier. Never a credential.
    var diagnostics: String {
        let studio = selected?.studio.id ?? offered?.studio.id ?? configuration.selected
        return "monitor setup " + state.name + (studio.map { " studio " + $0.uuidString.lowercased() } ?? "")
    }
}
