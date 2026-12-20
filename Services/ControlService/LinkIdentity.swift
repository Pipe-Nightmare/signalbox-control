import CryptoKit
import Foundation
import Security
import SignalboxCore

// The Studio's own link identity (S-19): a P-256 key made in this Mac's login Keychain, one fixed-shape
// self-signed certificate over it, and the controller's identifiers kept in Application Support.
// Creating is an explicit request and never replaces anything: a replaced key would silently unpin
// every paired Worker. Only public values leave this file; nothing here can read a private key.

// MARK: - Certificate

/// DER, only as much as one fixed-shape certificate needs.
enum DER {
    static func element(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [tag]
        if content.count < 0x80 {
            out.append(UInt8(content.count))
        } else {
            var length = content.count, bytes: [UInt8] = []
            while length > 0 { bytes.insert(UInt8(length & 0xFF), at: 0); length >>= 8 }
            out.append(0x80 | UInt8(bytes.count)); out += bytes
        }
        return out + content
    }
    static func sequence(_ parts: [UInt8]...) -> [UInt8] { element(0x30, Array(parts.joined())) }
    static func set(_ parts: [UInt8]...) -> [UInt8] { element(0x31, Array(parts.joined())) }
    static func oid(_ encoded: [UInt8]) -> [UInt8] { element(0x06, encoded) }
    /// A small non-negative integer.
    static func integer(_ value: UInt8) -> [UInt8] { element(0x02, value < 0x80 ? [value] : [0, value]) }
    static func bitString(_ bytes: [UInt8]) -> [UInt8] { element(0x03, [0] + bytes) }
    static func utf8(_ text: String) -> [UInt8] { element(0x0C, Array(text.utf8)) }
    static func time(_ tag: UInt8, _ text: String) -> [UInt8] { element(tag, Array(text.utf8)) }
}

/// The one certificate shape this Mac presents: X.509 v3, no extensions, serial 1, the same name as
/// subject and issuer, ECDSA with SHA-256. Security.framework has no public call that makes a
/// certificate, so it is encoded here. A Worker checks it as its own anchor under the basic X.509
/// policy, which includes its dates, so the life is long and fixed rather than counted from today.
enum LinkCertificate {
    /// 1 January 2025, as UTCTime.
    static let notBefore = "250101000000Z"
    /// 1 January 2125, as GeneralizedTime (required from 2050 on).
    static let notAfter = "21250101000000Z"
    private static let algorithm = DER.sequence(DER.oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))

    /// A P-256 public key in the uncompressed X9.63 form `SecKeyCopyExternalRepresentation` returns.
    static func isP256(_ publicKey: Data) -> Bool {
        publicKey.count == 65 && publicKey.first == 0x04 && (try? P256.Signing.PublicKey(x963Representation: publicKey)) != nil
    }

    /// The part of the certificate the key signs, or nil when the key is not P-256.
    static func tbs(publicKey: Data, commonName: String) -> Data? {
        guard isP256(publicKey) else { return nil }
        let name = DER.sequence(DER.set(DER.sequence(DER.oid([0x55, 0x04, 0x03]), DER.utf8(commonName))))
        let key = DER.sequence(DER.sequence(DER.oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]),
                                            DER.oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07])),
                               DER.bitString(Array(publicKey)))
        return Data(DER.sequence(DER.element(0xA0, DER.integer(2)), DER.integer(1), algorithm, name,
                                 DER.sequence(DER.time(0x17, notBefore), DER.time(0x18, notAfter)), name, key))
    }

    static func certificate(tbs: Data, signature: Data) -> Data {
        Data(DER.sequence(Array(tbs), algorithm, DER.bitString(Array(signature))))
    }

    /// True when `signature` is the key's own X9.62 signature over `tbs`.
    static func isSelfSigned(tbs: Data, signature: Data, publicKey: Data) -> Bool {
        guard let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
              let parsed = try? P256.Signing.ECDSASignature(derRepresentation: signature) else { return false }
        return key.isValidSignature(parsed, for: tbs)
    }

    /// The certificate's P-256 public key, in the representation both Macs hash.
    static func publicKey(of certificate: Data) -> Data? {
        guard let parsed = SecCertificateCreateWithData(nil, certificate as CFData), let key = SecCertificateCopyKey(parsed),
              let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data?, isP256(bytes) else { return nil }
        return bytes
    }

    /// Lowercase hex SHA-256 of the public key's external representation: the value a Worker computes
    /// from the certificate it is shown, and the one both Macs compare.
    static func fingerprint(publicKey: Data) -> PublicKeyFingerprint? {
        try? PublicKeyFingerprint(sha256: SHA256.hash(data: publicKey).map { String(format: "%02x", $0) }.joined())
    }
}

// MARK: - Keychain seam

enum LinkKeychainFailure: Error, Equatable {
    /// More than one item answers to the label, so none can be called this Mac's.
    case ambiguous
    case status(Int32)
}

/// The Keychain, as far as a link identity needs it. Nothing here returns a private key: it is made
/// in place, used in place for one signature, and never read.
protocol LinkKeychain: Sendable {
    /// DER of the certificate stored under `label`, or nil when there is none.
    func certificate(label: String) throws -> Data?
    /// The X9.63 public key of the pair stored under `label`, or nil when there is none.
    func publicKey(label: String) throws -> Data?
    /// Makes a permanent P-256 pair whose private key cannot be exported; returns the public key.
    func createKey(label: String) throws -> Data
    /// An ECDSA SHA-256 signature (X9.62 DER) by the private key stored under `label`.
    func sign(_ message: Data, label: String) throws -> Data
    func addCertificate(_ certificate: Data, label: String) throws
}

private protocol KeychainInteraction { static func deny() -> OSStatus }
private enum LegacyKeychainInteraction: KeychainInteraction {
    // The file Keychain has no other switch for this; the modern per-query one does not reach it.
    @available(macOS, deprecated: 10.10)
    static func deny() -> OSStatus { SecKeychainSetUserInteractionAllowed(false) }
}

/// The user's login Keychain. The certificate's subject is the label, because the file Keychain names
/// a certificate after its subject and ignores a label given when it is added; the key pair carries
/// the label directly. Lookups ask for certificates and public keys only.
struct SystemLinkKeychain: LinkKeychain, @unchecked Sendable {
    /// The one Keychain file every call reads and writes, or nil for the user's own search list and default
    /// Keychain, which is what the app uses. Only a test names one: a throwaway file it made and deletes (H-01).
    var target: SecKeychain? = nil
    /// Makes the file Keychain fail (`errSecInteractionNotAllowed`) where it would put up a password
    /// or approval window. A launch-argument request runs with nobody there to answer one.
    static func refusePrompts() { _ = (LegacyKeychainInteraction.self as any KeychainInteraction.Type).deny() }
    /// A lookup kept to the target, where there is one.
    func searching(_ query: [CFString: Any]) -> [CFString: Any] {
        guard let target else { return query }
        var query = query
        query[kSecMatchSearchList] = [target] as CFArray
        return query
    }
    /// An item made or added in the target, where there is one.
    private func storing(_ attributes: [CFString: Any]) -> [CFString: Any] {
        guard let target else { return attributes }
        var attributes = attributes
        attributes[kSecUseKeychain] = target
        return attributes
    }

    private func matches(_ query: [CFString: Any]) throws -> [AnyObject] {
        var query = searching(query)
        query[kSecMatchLimit] = kSecMatchLimitAll
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw LinkKeychainFailure.status(status) }
        let items = found as? [AnyObject] ?? []
        guard items.count <= 1 else { throw LinkKeychainFailure.ambiguous }
        return items
    }
    private func key(_ keyClass: CFString, label: String) throws -> SecKey? {
        try matches([kSecClass: kSecClassKey, kSecAttrKeyClass: keyClass, kSecAttrLabel: label, kSecReturnRef: true])
            .first.map { $0 as! SecKey }
    }
    private static func code(_ error: Unmanaged<CFError>?) -> Int32 {
        error.map { Int32(truncatingIfNeeded: CFErrorGetCode($0.takeRetainedValue())) } ?? errSecInternalComponent
    }

    func certificate(label: String) throws -> Data? {
        try matches([kSecClass: kSecClassCertificate, kSecAttrLabel: label, kSecReturnData: true]).first as? Data
    }
    func publicKey(label: String) throws -> Data? {
        guard let key = try key(kSecAttrKeyClassPublic, label: label) else { return nil }
        var error: Unmanaged<CFError>?
        guard let bytes = SecKeyCopyExternalRepresentation(key, &error) as Data? else { throw LinkKeychainFailure.status(Self.code(error)) }
        return bytes
    }
    func createKey(label: String) throws -> Data {
        // Top-level attributes: inside `kSecPrivateKeyAttrs` the file Keychain ignores `IsExtractable`.
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256, kSecAttrLabel: label,
            kSecAttrIsPermanent: true, kSecAttrIsExtractable: false, kSecAttrIsSensitive: true,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(storing(attributes) as CFDictionary, &error) else { throw LinkKeychainFailure.status(Self.code(error)) }
        guard let publicKey = SecKeyCopyPublicKey(key), let bytes = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw LinkKeychainFailure.status(Self.code(error))
        }
        return bytes
    }
    func sign(_ message: Data, label: String) throws -> Data {
        guard let key = try key(kSecAttrKeyClassPrivate, label: label) else { throw LinkKeychainFailure.status(errSecItemNotFound) }
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, message as CFData, &error) as Data? else {
            throw LinkKeychainFailure.status(Self.code(error))
        }
        return signature
    }
    func addCertificate(_ certificate: Data, label: String) throws {
        guard let parsed = SecCertificateCreateWithData(nil, certificate as CFData) else { throw LinkKeychainFailure.status(errSecParam) }
        let status = SecItemAdd(storing([kSecClass: kSecClassCertificate, kSecValueRef: parsed]) as CFDictionary, nil)
        guard status == errSecSuccess else { throw LinkKeychainFailure.status(status) }
    }
}

// MARK: - Identifier record

/// The controller's identifiers, made once. `startCounter` is the controller epoch: it only rises.
struct LinkIdentityRecord: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version = LinkIdentityRecord.currentVersion
    let installationID: UUID
    let instanceID: UUID
    var startCounter: UInt64
}

protocol LinkIdentityRecordStore: Sendable {
    /// nil when no record was ever written; throws when one is there and cannot be read.
    func load() throws -> LinkIdentityRecord?
    func save(_ record: LinkIdentityRecord) throws
}

/// One small JSON file of public values. A file that is present but unreadable, undecodable or of
/// another version is an error, never "no record": treating it as new would mint new identifiers.
struct FileLinkIdentityRecordStore: LinkIdentityRecordStore {
    let url: URL
    var durable: DurableFile = .system
    static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.signalbox.control", isDirectory: true).appendingPathComponent("link-identity.json")
    }
    func load() throws -> LinkIdentityRecord? {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let record = try JSONDecoder().decode(LinkIdentityRecord.self, from: data)
        guard record.version == LinkIdentityRecord.currentVersion else { throw LinkIdentityError.recordUnreadable }
        return record
    }
    func save(_ record: LinkIdentityRecord) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try durable.replace(url, with: JSONEncoder.pairing.encode(record))
    }
}

// MARK: - Identity

/// Why there is no usable identity. Each is a concrete setup state with its own catalog message.
enum LinkIdentitySetup: String, Equatable, Sendable, CaseIterable {
    case notCreated, incomplete, recordUnreadable, keychainUnavailable, certificateUnusable
    var messageKey: String { "identity.setup." + rawValue }
}

enum LinkIdentityError: String, Error, Equatable, Sendable, CaseIterable {
    case recordUnreadable, recordNotWritten, keychainUnavailable, keychainRefused, certificateUnusable, notReady, counterExhausted
    var messageKey: String { "identity.error." + rawValue }
}

/// Public values only: the fingerprint, the identifiers and the certificate a Worker is shown.
struct LinkIdentity: Equatable, Sendable {
    let fingerprint: PublicKeyFingerprint
    let machine: MachineIdentity
    let instanceID: UUID
    let startCounter: UInt64
    let certificate: Data
    var controller: ControllerIdentity { ControllerIdentity(machine: machine, instanceID: instanceID, epoch: startCounter) }
}

enum LinkIdentityState: Equatable, Sendable {
    case ready(LinkIdentity)
    case setupNeeded(LinkIdentitySetup)
}

struct LinkIdentityManager: Sendable {
    static let label = "com.signalbox.control.tls.identity"
    let keychain: any LinkKeychain
    let records: any LinkIdentityRecordStore
    var label = LinkIdentityManager.label
    var makeID: @Sendable () -> UUID = { UUID() }

    /// The login Keychain and this user's Application Support. Only a launch-argument request builds one.
    static func system() -> LinkIdentityManager {
        LinkIdentityManager(keychain: SystemLinkKeychain(), records: FileLinkIdentityRecordStore(url: FileLinkIdentityRecordStore.applicationSupport))
    }

    private struct Parts {
        var record: LinkIdentityRecord?
        var certificate: Data?
        /// The stored certificate's fingerprint; present exactly when the certificate is.
        var fingerprint: PublicKeyFingerprint?
        /// The public key of a pair that has no certificate yet.
        var orphanKey: Data?
    }
    private func parts() throws -> Parts {
        var parts = Parts()
        do { parts.record = try records.load() } catch { throw LinkIdentityError.recordUnreadable }
        do {
            parts.certificate = try keychain.certificate(label: label)
            if parts.certificate == nil { parts.orphanKey = try keychain.publicKey(label: label) }
        } catch LinkKeychainFailure.ambiguous {
            throw LinkIdentityError.certificateUnusable
        } catch {
            throw LinkIdentityError.keychainUnavailable
        }
        if let certificate = parts.certificate {
            guard let key = LinkCertificate.publicKey(of: certificate), let fingerprint = LinkCertificate.fingerprint(publicKey: key) else {
                throw LinkIdentityError.certificateUnusable
            }
            parts.fingerprint = fingerprint
        }
        return parts
    }
    private static func identity(_ record: LinkIdentityRecord, _ certificate: Data, _ fingerprint: PublicKeyFingerprint) -> LinkIdentity {
        LinkIdentity(fingerprint: fingerprint, machine: MachineIdentity(installationID: record.installationID),
                     instanceID: record.instanceID, startCounter: record.startCounter, certificate: certificate)
    }

    /// Reads what is there. It never writes, never makes anything and never uses the private key.
    func status() -> LinkIdentityState {
        let parts: Parts
        do { parts = try self.parts() }
        catch LinkIdentityError.recordUnreadable { return .setupNeeded(.recordUnreadable) }
        catch LinkIdentityError.certificateUnusable { return .setupNeeded(.certificateUnusable) }
        catch { return .setupNeeded(.keychainUnavailable) }
        guard let record = parts.record, let certificate = parts.certificate, let fingerprint = parts.fingerprint else {
            let nothing = parts.record == nil && parts.certificate == nil && parts.orphanKey == nil
            return .setupNeeded(nothing ? .notCreated : .incomplete)
        }
        return .ready(Self.identity(record, certificate, fingerprint))
    }

    /// Makes whichever half is missing and keeps whatever exists. Over a complete identity it writes
    /// nothing and returns the same values. Anything unreadable or unusable is refused, never replaced.
    func create() throws -> LinkIdentity {
        let parts = try self.parts()
        let record: LinkIdentityRecord
        if let existing = parts.record {
            record = existing
        } else {
            // The record goes first: a record with no key is harmless, a key with no record is harder to see.
            record = LinkIdentityRecord(installationID: makeID(), instanceID: makeID(), startCounter: 0)
            do { try records.save(record) } catch { throw LinkIdentityError.recordNotWritten }
        }
        let certificate: Data, fingerprint: PublicKeyFingerprint
        if let existing = parts.certificate, let known = parts.fingerprint {
            certificate = existing; fingerprint = known
        } else {
            do {
                let publicKey = try parts.orphanKey ?? keychain.createKey(label: label)
                guard let tbs = LinkCertificate.tbs(publicKey: publicKey, commonName: label) else { throw LinkIdentityError.certificateUnusable }
                let signature = try keychain.sign(tbs, label: label)
                certificate = LinkCertificate.certificate(tbs: tbs, signature: signature)
                guard LinkCertificate.isSelfSigned(tbs: tbs, signature: signature, publicKey: publicKey),
                      LinkCertificate.publicKey(of: certificate) == publicKey,
                      let made = LinkCertificate.fingerprint(publicKey: publicKey) else { throw LinkIdentityError.certificateUnusable }
                fingerprint = made
                try keychain.addCertificate(certificate, label: label)
            } catch let error as LinkIdentityError {
                throw error
            } catch {
                throw LinkIdentityError.keychainRefused
            }
        }
        return Self.identity(record, certificate, fingerprint)
    }

    /// Counts one more start of the controller and returns the identity to present for it. The new
    /// count is saved before it is returned, so a count is never handed out twice and never falls.
    func beginStart() throws -> ControllerIdentity {
        guard case .ready(let identity) = status(), var record = try? records.load() else { throw LinkIdentityError.notReady }
        let (next, overflow) = record.startCounter.addingReportingOverflow(1)
        guard !overflow else { throw LinkIdentityError.counterExhausted }
        record.startCounter = next
        do { try records.save(record) } catch { throw LinkIdentityError.recordNotWritten }
        return ControllerIdentity(machine: identity.machine, instanceID: identity.instanceID, epoch: next)
    }
}

// MARK: - Presentation and the launch-argument request

/// What the identity row renders and what `--link-identity` prints. Public values only.
struct LinkIdentityContent: Codable, Equatable {
    /// `ready`, or the setup state's name.
    let state: String
    /// The whole public-key fingerprint: it is the value two Macs compare.
    let fingerprint: String?
    let installation: String?
    let instance: String?
    let startCounter: UInt64?
    /// Why a request made nothing, when it did.
    var error: String?

    init(_ state: LinkIdentityState, error: LinkIdentityError? = nil) {
        self.error = error?.rawValue
        switch state {
        case .ready(let identity):
            self.state = "ready"
            fingerprint = identity.fingerprint.sha256
            installation = identity.machine.installationID.uuidString.lowercased()
            instance = identity.instanceID.uuidString.lowercased()
            startCounter = identity.startCounter
        case .setupNeeded(let setup):
            self.state = setup.rawValue
            fingerprint = nil; installation = nil; instance = nil; startCounter = nil
        }
    }
    var isReady: Bool { state == "ready" }
    var messageKey: String? { isReady ? nil : "identity.setup." + state }
    var errorKey: String? { error.map { "identity.error." + $0 } }
    func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
}

extension PairingContent {
    /// The pairing panel with this Mac's own identity and no Worker rows.
    init(identity: LinkIdentityContent) {
        self.init(records: [], events: [], now: Date(timeIntervalSince1970: 0))
        self.identity = identity
    }
}

enum LinkIdentityAction: String, Equatable { case create, status }

enum LinkIdentityCommand {
    /// Runs one explicit request. `create` succeeds only when an identity is ready afterwards; a
    /// failed one reports the state it left and why.
    static func run(_ action: LinkIdentityAction, manager: LinkIdentityManager) -> (content: LinkIdentityContent, succeeded: Bool) {
        switch action {
        case .status:
            return (LinkIdentityContent(manager.status()), true)
        case .create:
            do { return (LinkIdentityContent(.ready(try manager.create())), true) }
            catch { return (LinkIdentityContent(manager.status(), error: error as? LinkIdentityError ?? .keychainRefused), false) }
        }
    }
}
