import AppKit
import CryptoKit
import Foundation
import Security
import SignalboxCore
import Testing
@testable import SignalboxControl

// MARK: - Helpers

private let label = LinkIdentityManager.label

/// A Keychain that exists only in memory, for one test. Its key is made here and is never read from
/// or added to a real Keychain. It counts every write and records every value that crosses the seam.
private final class MemoryKeychain: LinkKeychain, @unchecked Sendable {
    enum Step: Hashable { case read, create, sign, add }
    var keys: [String: P256.Signing.PrivateKey] = [:]
    var certificates: [String: Data] = [:]
    var failing: Set<Step> = []
    var ambiguous = false
    var forgeSignatures = false
    /// A stored public key that is not this Keychain's own P-256 key.
    var foreignPublicKey: Data?
    private(set) var created = 0, signed = 0, added = 0, reads = 0
    private(set) var crossed: [Data] = []
    private(set) var lastSignature: Data?
    var writes: Int { created + added }

    private func out(_ data: Data) -> Data { crossed.append(data); return data }
    private func read() throws {
        reads += 1
        if ambiguous { throw LinkKeychainFailure.ambiguous }
        if failing.contains(.read) { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
    }
    func certificate(label: String) throws -> Data? {
        try read()
        return certificates[label].map(out)
    }
    func publicKey(label: String) throws -> Data? {
        try read()
        return (foreignPublicKey ?? keys[label]?.publicKey.x963Representation).map(out)
    }
    func createKey(label: String) throws -> Data {
        if failing.contains(.create) { throw LinkKeychainFailure.status(errSecInteractionNotAllowed) }
        let key = P256.Signing.PrivateKey()
        keys[label] = key; created += 1
        return out(key.publicKey.x963Representation)
    }
    func sign(_ message: Data, label: String) throws -> Data {
        guard !failing.contains(.sign), let key = keys[label] else { throw LinkKeychainFailure.status(errSecItemNotFound) }
        signed += 1
        let signature = try (forgeSignatures ? P256.Signing.PrivateKey() : key).signature(for: message).derRepresentation
        lastSignature = signature
        return out(signature)
    }
    func addCertificate(_ certificate: Data, label: String) throws {
        if failing.contains(.add) { throw LinkKeychainFailure.status(errSecDuplicateItem) }
        certificates[label] = certificate; added += 1
    }
}

private final class MemoryRecords: LinkIdentityRecordStore, @unchecked Sendable {
    var record: LinkIdentityRecord?
    var unreadable = false
    var failingSave = false
    private(set) var saves = 0
    func load() throws -> LinkIdentityRecord? {
        if unreadable { throw CocoaError(.fileReadCorruptFile) }
        return record
    }
    func save(_ record: LinkIdentityRecord) throws {
        if failingSave { throw CocoaError(.fileWriteUnknown) }
        self.record = record; saves += 1
    }
}

private final class IDs: @unchecked Sendable {
    private var count = 0
    func next() -> UUID { count += 1; return UUID(uuidString: String(format: "40000000-0000-0000-0000-%012d", count))! }
}
private func makeManager(_ keychain: MemoryKeychain = MemoryKeychain(), _ records: any LinkIdentityRecordStore = MemoryRecords(),
                     ids: IDs = IDs()) -> LinkIdentityManager {
    var result = LinkIdentityManager(keychain: keychain, records: records)
    result.makeID = { ids.next() }
    return result
}
private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
/// What a Worker's dialer does with the certificate it is shown: the basic X.509 policy, with the
/// certificate as its own and only anchor and no network fetch.
private func trusted(_ certificate: SecCertificate, at date: Date? = nil) -> Bool {
    var created: SecTrust?
    guard SecTrustCreateWithCertificates(certificate, SecPolicyCreateBasicX509(), &created) == errSecSuccess, let trust = created,
          SecTrustSetAnchorCertificates(trust, [certificate] as CFArray) == errSecSuccess,
          SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
          SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess else { return false }
    if let date, SecTrustSetVerifyDate(trust, date as CFDate) != errSecSuccess { return false }
    return SecTrustEvaluateWithError(trust, nil)
}
private func scratch() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("link-identity-\(UUID().uuidString)", isDirectory: true)
}
private func ready(_ state: LinkIdentityState) -> LinkIdentity? {
    if case .ready(let identity) = state { return identity }
    return nil
}
private func refusal(_ body: () throws -> LinkIdentity) -> LinkIdentityError? {
    do { _ = try body(); return nil } catch { return error as? LinkIdentityError }
}

/// The file-Keychain calls a throwaway Keychain needs (H-01), deprecated and kept here. A test makes its file in a
/// scratch folder and deletes it; none of these reads or writes the login Keychain.
private protocol ThrowawayKeychainCalls {
    static func create(_ path: String) -> SecKeychain?
    static func delete(_ keychain: SecKeychain) -> OSStatus
    /// The paths of the user's Keychain search list, and of the default Keychain.
    static func searchList() -> [String]
    static func defaultPath() -> String?
}
private enum LegacyThrowawayKeychain: ThrowawayKeychainCalls {
    @available(macOS, deprecated: 10.10)
    static func create(_ path: String) -> SecKeychain? {
        let password = UUID().uuidString
        var made: SecKeychain?
        guard SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &made) == errSecSuccess else { return nil }
        return made
    }
    @available(macOS, deprecated: 10.10)
    static func delete(_ keychain: SecKeychain) -> OSStatus { SecKeychainDelete(keychain) }
    @available(macOS, deprecated: 10.10)
    static func searchList() -> [String] {
        var list: CFArray?
        guard SecKeychainCopySearchList(&list) == errSecSuccess, let keychains = list as? [SecKeychain] else { return [] }
        return keychains.compactMap(path)
    }
    @available(macOS, deprecated: 10.10)
    static func defaultPath() -> String? {
        var keychain: SecKeychain?
        guard SecKeychainCopyDefault(&keychain) == errSecSuccess, let keychain else { return nil }
        return path(keychain)
    }
    @available(macOS, deprecated: 10.10)
    private static func path(_ keychain: SecKeychain) -> String? {
        var length = UInt32(PATH_MAX)
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard SecKeychainGetPath(keychain, &length, &buffer) == errSecSuccess else { return nil }
        return String(cString: buffer)
    }
}
private let throwaway = LegacyThrowawayKeychain.self as any ThrowawayKeychainCalls.Type
@Suite(.serialized) @MainActor struct LinkIdentityTests {
    // MARK: The real Keychain code (H-01)
    @Test func theRealKeychainCodeMakesFindsAndSignsInAThrowawayKeychainFileAndNowhereElse() throws {
        // No window can appear: a step that would need one fails instead.
        SystemLinkKeychain.refusePrompts()
        let folder = scratch()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let listed = throwaway.searchList(), standard = throwaway.defaultPath()
        let keychain = try #require(throwaway.create(folder.appendingPathComponent("h01.keychain-db").path))
        defer { _ = throwaway.delete(keychain) }
        // A label of its own: never the production label.
        let label = "com.signalbox.control.tests.h01-" + UUID().uuidString.lowercased()
        #expect(label != LinkIdentityManager.label)
        let system = SystemLinkKeychain(target: keychain)
        // Nothing there yet.
        #expect(try system.certificate(label: label) == nil && system.publicKey(label: label) == nil && system.identity(label: label) == nil)
        #expect(throws: LinkKeychainFailure.status(errSecItemNotFound)) { try system.sign(Data("x".utf8), label: label) }
        // The manager's whole create over the real calls: the key made in place, one signature, the certificate added.
        var manager = LinkIdentityManager(keychain: system, records: MemoryRecords())
        manager.label = label
        #expect(ready(manager.status()) == nil)
        let identity = try manager.create()
        let publicKey = try #require(try system.publicKey(label: label))
        #expect(LinkCertificate.fingerprint(publicKey: publicKey) == identity.fingerprint)
        #expect(try system.certificate(label: label) == identity.certificate)
        #expect(ready(manager.status()) == identity)
        #expect(try manager.create() == identity)
        // The private key signs where it is, and the signature verifies under the stored public key.
        let message = Data("signalbox h-01".utf8)
        let signature = try system.sign(message, label: label)
        let verifier = try P256.Signing.PublicKey(x963Representation: publicKey)
        #expect(verifier.isValidSignature(try P256.Signing.ECDSASignature(derRepresentation: signature), for: message))
        // The listener's lookup pairs that certificate with its key.
        let found = try #require(try system.identity(label: label))
        var certificate: SecCertificate?
        #expect(SecIdentityCopyCertificate(found, &certificate) == errSecSuccess)
        #expect(SecCertificateCopyData(try #require(certificate)) as Data == identity.certificate)
        // The same certificate again is the Keychain's own refusal; bytes that are no certificate never reach it.
        #expect(throws: LinkKeychainFailure.status(errSecDuplicateItem)) { try system.addCertificate(identity.certificate, label: label) }
        #expect(throws: LinkKeychainFailure.status(errSecParam)) { try system.addCertificate(Data("not a certificate".utf8), label: label) }
        // A second pair under the label makes it ambiguous: no key is called this Mac's, for reading or signing.
        _ = try system.createKey(label: label)
        #expect(throws: LinkKeychainFailure.ambiguous) { try system.publicKey(label: label) }
        #expect(throws: LinkKeychainFailure.ambiguous) { try system.sign(message, label: label) }
        // The user's search list and default Keychain are as they were: nothing was added to either.
        #expect(throwaway.searchList() == listed && throwaway.defaultPath() == standard)
    }
    // MARK: Certificate

    @Test func theCertificateParsesPassesTheBasicPolicyAsItsOwnAnchorAndYieldsTheKeysFingerprint() throws {
        let keychain = MemoryKeychain()
        let identity = try makeManager(keychain).create()
        let der = try #require(keychain.certificates[label])
        #expect(der == identity.certificate)
        let certificate = try #require(SecCertificateCreateWithData(nil, der as CFData))
        // The subject is the label, which is how the file Keychain files a certificate under it.
        #expect(SecCertificateCopySubjectSummary(certificate) as String? == label)
        let key = try #require(SecCertificateCopyKey(certificate))
        let bytes = try #require(SecKeyCopyExternalRepresentation(key, nil) as Data?)
        let own = try #require(keychain.keys[label]).publicKey.x963Representation
        #expect(bytes == own)
        // The fingerprint both Macs compare: lowercase hex SHA-256 of that external representation.
        #expect(identity.fingerprint.sha256 == hex(Data(SHA256.hash(data: bytes))))
        #expect(identity.fingerprint.sha256.count == 64)
        #expect(trusted(certificate))
        // Inside its dates on every later day: a long fixed life, not one counted from today.
        #expect(trusted(certificate, at: Date(timeIntervalSince1970: 4_102_444_800)))    // 2100
        #expect(trusted(certificate, at: Date(timeIntervalSince1970: 4_860_000_000)))    // 2124
        #expect(!trusted(certificate, at: Date(timeIntervalSince1970: 1_710_000_000)))   // 2024, before it starts
        #expect(!trusted(certificate, at: Date(timeIntervalSince1970: 4_930_000_000)))   // 2126, after it ends
        // It is really signed by its own key, over exactly the bytes the Keychain was asked to sign.
        let tbs = try #require(LinkCertificate.tbs(publicKey: own, commonName: label))
        let signature = try #require(keychain.lastSignature)
        #expect(der == LinkCertificate.certificate(tbs: tbs, signature: signature))
        #expect(LinkCertificate.isSelfSigned(tbs: tbs, signature: signature, publicKey: own))
        #expect(!LinkCertificate.isSelfSigned(tbs: tbs, signature: signature, publicKey: P256.Signing.PrivateKey().publicKey.x963Representation))
        #expect(!LinkCertificate.isSelfSigned(tbs: tbs + Data([0]), signature: signature, publicKey: own))
        #expect(!LinkCertificate.isSelfSigned(tbs: tbs, signature: Data([1, 2, 3]), publicKey: own))
        #expect(!LinkCertificate.isSelfSigned(tbs: tbs, signature: signature, publicKey: Data([4])))
    }

    @Test func theCertificateHasOneFixedShapeAndOnlyTakesAP256Key() throws {
        let key = P256.Signing.PrivateKey().publicKey.x963Representation
        let tbs = try #require(LinkCertificate.tbs(publicKey: key, commonName: label))
        #expect(tbs == LinkCertificate.tbs(publicKey: key, commonName: label))
        #expect(tbs != LinkCertificate.tbs(publicKey: P256.Signing.PrivateKey().publicKey.x963Representation, commonName: label))
        #expect(String(decoding: tbs, as: UTF8.self).contains(LinkCertificate.notBefore))
        #expect(String(decoding: tbs, as: UTF8.self).contains(LinkCertificate.notAfter))
        // Too short, compressed, and a point that is not on the curve.
        #expect(LinkCertificate.tbs(publicKey: key.dropLast(), commonName: label) == nil)
        #expect(LinkCertificate.tbs(publicKey: Data([0x02]) + key.dropFirst(), commonName: label) == nil)
        #expect(LinkCertificate.tbs(publicKey: Data([0x04]) + Data(repeating: 0, count: 64), commonName: label) == nil)
        #expect(LinkCertificate.publicKey(of: Data("not a certificate".utf8)) == nil)
        #expect(LinkCertificate.fingerprint(publicKey: key)?.sha256 == hex(Data(SHA256.hash(data: key))))
        // Lengths: short form below 128, long form with the fewest bytes above it.
        #expect(DER.element(0x04, [1, 2, 3]) == [0x04, 0x03, 1, 2, 3])
        #expect(Array(DER.element(0x04, [UInt8](repeating: 0, count: 200)).prefix(3)) == [0x04, 0x81, 0xC8])
        #expect(Array(DER.element(0x04, [UInt8](repeating: 0, count: 300)).prefix(4)) == [0x04, 0x82, 0x01, 0x2C])
        #expect(DER.integer(2) == [0x02, 0x01, 0x02] && DER.integer(0x80) == [0x02, 0x02, 0x00, 0x80])
    }

    // MARK: Create and status

    @Test func createMakesTheKeyTheCertificateAndTheIdentifiersOnce() throws {
        let keychain = MemoryKeychain(), records = MemoryRecords()
        let identity = try makeManager(keychain, records).create()
        #expect(keychain.created == 1 && keychain.signed == 1 && keychain.added == 1 && records.saves == 1)
        #expect(identity.machine.installationID.uuidString == "40000000-0000-0000-0000-000000000001")
        #expect(identity.instanceID.uuidString == "40000000-0000-0000-0000-000000000002")
        #expect(identity.startCounter == 0)
        #expect(identity.controller == ControllerIdentity(machine: identity.machine, instanceID: identity.instanceID, epoch: 0))
        #expect(records.record == LinkIdentityRecord(installationID: identity.machine.installationID, instanceID: identity.instanceID, startCounter: 0))
        #expect(LinkIdentityManager.label == "com.signalbox.control.tls.identity")
    }

    @Test func aSecondCreateReportsTheSameFingerprintAndIdentifiersAndWritesNothing() throws {
        let keychain = MemoryKeychain(), records = MemoryRecords()
        let manager = makeManager(keychain, records)
        let first = try manager.create()
        let second = try manager.create()
        #expect(second == first)
        #expect(second.fingerprint == first.fingerprint && second.machine == first.machine && second.instanceID == first.instanceID)
        // Nothing was made, signed or saved the second time.
        #expect(keychain.created == 1 && keychain.signed == 1 && keychain.added == 1 && records.saves == 1)
        // The same holds for the request an operator makes, and for a third.
        let third = LinkIdentityCommand.run(.create, manager: manager)
        #expect(third.succeeded && third.content == LinkIdentityContent(.ready(first)) && third.content.fingerprint == first.fingerprint.sha256)
        #expect(keychain.writes == 2 && keychain.signed == 1 && records.saves == 1)
    }

    @Test func statusWithNoIdentityIsAConcreteSetupStateNeverAPlaceholder() throws {
        let keychain = MemoryKeychain(), records = MemoryRecords()
        let manager = makeManager(keychain, records)
        #expect(manager.status() == .setupNeeded(.notCreated))
        let report = LinkIdentityCommand.run(.status, manager: manager)
        #expect(report.succeeded && report.content.state == "notCreated" && !report.content.isReady)
        #expect(report.content.fingerprint == nil && report.content.installation == nil && report.content.instance == nil)
        #expect(report.content.startCounter == nil && report.content.error == nil && report.content.errorKey == nil)
        #expect(report.content.messageKey == "identity.setup.notCreated")
        // Nothing stands in for a fingerprint or an identifier in what is printed.
        let printed = String(decoding: try report.content.json(), as: UTF8.self)
        #expect(!printed.contains("fingerprint") && !printed.contains("installation") && !printed.contains("instance") && !printed.contains("0000"))
        // Asking never makes or saves anything.
        #expect(keychain.writes == 0 && keychain.signed == 0 && records.saves == 0 && records.record == nil)
    }

    @Test func statusReportsACreatedIdentityWithoutUsingThePrivateKeyOrWriting() throws {
        let keychain = MemoryKeychain(), records = MemoryRecords()
        let manager = makeManager(keychain, records)
        let created = try manager.create()
        #expect(manager.status() == .ready(created))
        let content = LinkIdentityContent(manager.status())
        #expect(content.isReady && content.state == "ready" && content.messageKey == nil)
        #expect(content.fingerprint == created.fingerprint.sha256)
        #expect(content.installation == "40000000-0000-0000-0000-000000000001" && content.instance == "40000000-0000-0000-0000-000000000002")
        #expect(content.startCounter == 0)
        #expect(try JSONDecoder.pairing.decode(LinkIdentityContent.self, from: content.json()) == content)
        #expect(keychain.signed == 1 && keychain.writes == 2 && records.saves == 1)
    }

    // MARK: Identifiers and the start counter

    @Test func identifiersSurviveAReloadAndTheStartCounterNeverFalls() throws {
        let directory = scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        // The store makes the directory it needs.
        let url = directory.appendingPathComponent("nested/link-identity.json")
        let keychain = MemoryKeychain()
        #expect(try FileLinkIdentityRecordStore(url: url).load() == nil)
        let first = makeManager(keychain, FileLinkIdentityRecordStore(url: url))
        let created = try first.create()
        #expect(try first.beginStart() == ControllerIdentity(machine: created.machine, instanceID: created.instanceID, epoch: 1))
        #expect(try first.beginStart().epoch == 2)
        // A later launch: a new manager over the same file and the same Keychain.
        let second = makeManager(keychain, FileLinkIdentityRecordStore(url: url))
        let reloaded = try #require(ready(second.status()))
        #expect(reloaded.machine == created.machine && reloaded.instanceID == created.instanceID && reloaded.fingerprint == created.fingerprint)
        #expect(reloaded.startCounter == 2)
        let third = try second.beginStart()
        #expect(third.epoch == 3 && third.machine == created.machine && third.instanceID == created.instanceID)
        // A create request leaves the count where it is.
        #expect(try second.create().startCounter == 3)
        #expect(try FileLinkIdentityRecordStore(url: url).load()?.startCounter == 3)
        #expect(FileLinkIdentityRecordStore.applicationSupport.path.hasSuffix("Application Support/com.signalbox.control/link-identity.json"))
    }

    @Test func aStartIsCountedOnlyWhenItIsSavedAndNeverWrapsOrStartsWithoutAnIdentity() throws {
        let keychain = MemoryKeychain(), records = MemoryRecords()
        let manager = makeManager(keychain, records)
        #expect(throws: LinkIdentityError.notReady) { try manager.beginStart() }
        _ = try manager.create()
        records.failingSave = true
        #expect(throws: LinkIdentityError.recordNotWritten) { try manager.beginStart() }
        #expect(records.record?.startCounter == 0)
        records.failingSave = false
        #expect(try manager.beginStart().epoch == 1)
        records.record?.startCounter = .max
        #expect(throws: LinkIdentityError.counterExhausted) { try manager.beginStart() }
        #expect(records.record?.startCounter == .max)
        records.unreadable = true
        #expect(throws: LinkIdentityError.notReady) { try manager.beginStart() }
    }

    @Test func anUnreadableRecordIsSetupNeededNotANewIdentity() throws {
        let directory = scratch()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: directory.appendingPathComponent("link-identity.json").path)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("link-identity.json")
        let future = Data(#"{"version":2,"installationID":"40000000-0000-0000-0000-000000000009","instanceID":"40000000-0000-0000-0000-000000000008","startCounter":7}"#.utf8)
        for damaged in [Data("not json".utf8), Data(), future] {
            try damaged.write(to: url)
            let keychain = MemoryKeychain()
            let manager = makeManager(keychain, FileLinkIdentityRecordStore(url: url))
            #expect(manager.status() == .setupNeeded(.recordUnreadable))
            #expect(refusal(manager.create) == .recordUnreadable)
            let report = LinkIdentityCommand.run(.create, manager: manager)
            #expect(!report.succeeded && report.content.state == "recordUnreadable" && report.content.error == "recordUnreadable")
            #expect(report.content.errorKey == "identity.error.recordUnreadable" && report.content.fingerprint == nil)
            // The file is exactly as it was, and no key was made for identifiers that may still exist.
            #expect(try Data(contentsOf: url) == damaged)
            #expect(keychain.writes == 0 && keychain.reads == 0)
        }
        // A good record that this user may not read is unreadable too, not absent.
        try FileLinkIdentityRecordStore(url: url).save(LinkIdentityRecord(installationID: UUID(), instanceID: UUID(), startCounter: 4))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        let manager = makeManager(MemoryKeychain(), FileLinkIdentityRecordStore(url: url))
        #expect(manager.status() == .setupNeeded(.recordUnreadable))
        #expect(refusal(manager.create) == .recordUnreadable)
    }

    // MARK: Half-made identities

    @Test func createFinishesAMissingHalfAndKeepsTheOtherHalf() throws {
        // The key and certificate exist, the record does not: the key is kept.
        do {
            let keychain = MemoryKeychain(), records = MemoryRecords()
            let manager = makeManager(keychain, records)
            let first = try manager.create()
            records.record = nil
            #expect(manager.status() == .setupNeeded(.incomplete))
            let second = try manager.create()
            #expect(second.fingerprint == first.fingerprint && second.certificate == first.certificate)
            #expect(keychain.created == 1 && keychain.signed == 1 && keychain.added == 1 && records.saves == 2)
        }
        // The record exists, the key does not: the identifiers are kept.
        do {
            let keychain = MemoryKeychain(), records = MemoryRecords()
            let manager = makeManager(keychain, records)
            let first = try manager.create()
            keychain.keys = [:]; keychain.certificates = [:]
            #expect(manager.status() == .setupNeeded(.incomplete))
            let second = try manager.create()
            #expect(second.machine == first.machine && second.instanceID == first.instanceID && second.fingerprint != first.fingerprint)
            #expect(records.saves == 1 && keychain.created == 2)
        }
        // A key with no certificate is finished with that same key, never a second one.
        do {
            let keychain = MemoryKeychain(), records = MemoryRecords()
            let manager = makeManager(keychain, records)
            keychain.failing = [.sign]
            #expect(refusal(manager.create) == .keychainRefused)
            #expect(manager.status() == .setupNeeded(.incomplete) && keychain.created == 1 && keychain.added == 0)
            let report = LinkIdentityCommand.run(.create, manager: manager)
            #expect(!report.succeeded && report.content.state == "incomplete" && report.content.error == "keychainRefused")
            keychain.failing = []
            let identity = try manager.create()
            #expect(keychain.created == 1 && keychain.added == 1 && records.saves == 1)
            let own = try #require(keychain.keys[label]).publicKey.x963Representation
            #expect(identity.fingerprint == LinkCertificate.fingerprint(publicKey: own))
        }
    }

    @Test func aRefusedStepLeavesWhatExistsAndTheNextCreateCarriesOn() throws {
        // The record cannot be saved: no key is made for identifiers that were not kept.
        do {
            let keychain = MemoryKeychain(), records = MemoryRecords()
            records.failingSave = true
            let manager = makeManager(keychain, records)
            #expect(refusal(manager.create) == .recordNotWritten)
            #expect(keychain.writes == 0 && manager.status() == .setupNeeded(.notCreated))
        }
        // The Keychain will not make a key, then will not store the certificate.
        for step in [MemoryKeychain.Step.create, .add] {
            let keychain = MemoryKeychain(), records = MemoryRecords()
            let manager = makeManager(keychain, records)
            keychain.failing = [step]
            #expect(refusal(manager.create) == .keychainRefused)
            #expect(manager.status() == .setupNeeded(.incomplete) && keychain.certificates.isEmpty && records.saves == 1)
            let kept = try #require(records.record)
            keychain.failing = []
            let identity = try manager.create()
            #expect(identity.machine.installationID == kept.installationID && identity.instanceID == kept.instanceID)
            #expect(records.saves == 1 && keychain.created == 1 && keychain.added == 1)
        }
    }

    @Test func anUnreadableKeychainOrAnUnusableCertificateIsRefusedAndNothingIsReplaced() throws {
        // The Keychain cannot be read without a person: nothing is made, not even the record.
        do {
            let keychain = MemoryKeychain(), records = MemoryRecords()
            keychain.failing = [.read]
            let manager = makeManager(keychain, records)
            #expect(manager.status() == .setupNeeded(.keychainUnavailable))
            #expect(refusal(manager.create) == .keychainUnavailable)
            #expect(keychain.writes == 0 && records.saves == 0)
        }
        // Two items answer to the label: neither is this Mac's.
        do {
            let keychain = MemoryKeychain(), records = MemoryRecords()
            let manager = makeManager(keychain, records)
            _ = try manager.create()
            keychain.ambiguous = true
            #expect(manager.status() == .setupNeeded(.certificateUnusable))
            #expect(refusal(manager.create) == .certificateUnusable)
            #expect(keychain.writes == 2 && records.saves == 1)
        }
        // Something that is not a usable certificate is stored under the label: it stays.
        do {
            let keychain = MemoryKeychain(), records = MemoryRecords()
            let junk = Data("not a certificate".utf8)
            keychain.certificates[label] = junk
            let manager = makeManager(keychain, records)
            #expect(manager.status() == .setupNeeded(.certificateUnusable))
            #expect(refusal(manager.create) == .certificateUnusable)
            #expect(keychain.certificates[label] == junk && keychain.writes == 0 && records.saves == 0)
        }
        // A signature that is not the key's own is never stored as this Mac's certificate.
        do {
            let keychain = MemoryKeychain(), records = MemoryRecords()
            keychain.forgeSignatures = true
            let manager = makeManager(keychain, records)
            #expect(refusal(manager.create) == .certificateUnusable)
            #expect(keychain.certificates.isEmpty && keychain.added == 0)
        }
        // A key under the label that is not P-256 gets no certificate.
        do {
            let keychain = MemoryKeychain(), records = MemoryRecords()
            keychain.foreignPublicKey = Data(repeating: 7, count: 91)
            let manager = makeManager(keychain, records)
            #expect(manager.status() == .setupNeeded(.incomplete))
            #expect(refusal(manager.create) == .certificateUnusable)
            #expect(keychain.created == 0 && keychain.signed == 0 && keychain.added == 0)
        }
    }

    // MARK: Key material

    @Test func noKeyBytesReachWhatIsPrintedExportedSavedOrCrossesTheSeam() throws {
        let directory = scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("link-identity.json")
        let keychain = MemoryKeychain()
        let manager = makeManager(keychain, FileLinkIdentityRecordStore(url: url))
        let report = LinkIdentityCommand.run(.create, manager: manager)
        #expect(report.succeeded)
        let key = try #require(keychain.keys[label])
        let secret = key.rawRepresentation, shown = key.publicKey.x963Representation
        #expect(secret.count == 32)
        let panel = PairingContent(identity: report.content)
        let outputs: [Data] = try [report.content.json(), panel.json(), Data(contentsOf: url),
                                   Data(String(reflecting: report.content).utf8), Data(String(reflecting: manager.status()).utf8),
                                   Data(String(reflecting: manager.create()).utf8)]
        for output in outputs {
            for bytes in [secret, shown] {
                for form in [bytes, Data(hex(bytes).utf8), Data(hex(bytes).uppercased().utf8), Data(bytes.base64EncodedString().utf8)] {
                    #expect(output.range(of: form) == nil)
                }
            }
        }
        // The fingerprint and identifiers are what is exported, and they are public.
        let printed = String(decoding: outputs[0], as: UTF8.self)
        #expect(printed.contains(hex(Data(SHA256.hash(data: shown)))))
        // Nothing the Keychain seam handed back holds the private key.
        #expect(keychain.crossed.count >= 3)
        for value in keychain.crossed { #expect(value.range(of: secret) == nil) }
    }

    // MARK: Launcher, rendering, catalog

    @Test func theLauncherTakesALinkIdentityRequestOnlyOnItsOwn() throws {
        let create = try PreviewOptions.parse(["--link-identity", "create"])
        #expect(create.linkIdentity == .create && create.capture == nil)
        let status = try PreviewOptions.parse(["--link-identity", "status", "--capture", "/o.json", "--capture-format", "inspector-json"])
        #expect(status.linkIdentity == .status && status.captureFormat == .inspectorJSON && status.capture?.path == "/o.json")
        #expect(try PreviewOptions.parse([]).linkIdentity == nil)
        let transfer = try #require(TransferReplay.scenarios.first), partition = try #require(PartitionReplay.scenarios.first)
        let recovery = try #require(RecoveryReplay.scenarios.first), gate = try #require(GateReplay.scenarios.first)
        // There is no request that replaces or removes an identity, and it never rides on another source.
        for extra in [["replace"], ["rotate"], ["delete"], [], ["create", "--fixture", "active"], ["status", "--service", "live"],
                      ["status", "--observe", "live"], ["status", "--pairing-replay", "/s.json"], ["status", "--readiness-replay", "/s.json"],
                      ["create", "--transfer-fixture", transfer, "--transfer-scratch", "/t"], ["create", "--partition-fixture", partition],
                      ["create", "--recovery-fixture", recovery], ["create", "--gate-fixture", gate, "--gate-evidence", "/e"]] {
            #expect(throws: (any Error).self, Comment(rawValue: extra.joined(separator: " "))) { try PreviewOptions.parse(["--link-identity"] + extra) }
        }
    }

    @Test func aCaptureWritesThePairingPanelOrTheJSONItIsBuiltFrom() throws {
        let identity = try makeManager().create()
        let content = PairingContent(identity: LinkIdentityContent(.ready(identity)))
        #expect(content.workers.isEmpty && content.events.isEmpty && !content.storeUnreadable)
        let directory = scratch()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = directory.appendingPathComponent("identity.png"), json = directory.appendingPathComponent("identity.json")
        try NativeCapture.write(PreviewOptions.parse(["--link-identity", "status", "--capture", png.path]), pairing: content)
        try NativeCapture.write(PreviewOptions.parse(["--link-identity", "status", "--capture", json.path, "--capture-format", "inspector-json"]),
                                pairing: content)
        #expect(try Data(contentsOf: png).count > 10_000)
        let exported = try Data(contentsOf: json)
        #expect(try JSONDecoder.pairing.decode(PairingContent.self, from: exported) == content)
        // The export carries the whole fingerprint, not a shortened one.
        #expect(String(decoding: exported, as: UTF8.self).contains(identity.fingerprint.sha256))
    }

    @Test func theIdentityRowRendersInEveryLanguageAndTheCatalogCoversItsKeys() throws {
        let identity = try makeManager().create()
        let ready = PairingContent(identity: LinkIdentityContent(.ready(identity)))
        var keys = ["identity.title", "identity.state.ready", "identity.state.setup", "identity.fingerprint", "identity.installation",
                    "identity.instance", "identity.note", "identity.overview", "identity.footer"]
        keys += LinkIdentitySetup.allCases.map(\.messageKey) + LinkIdentityError.allCases.map(\.messageKey)
        #expect(keys.count == 21 && Set(keys).count == 21)
        var renders: [Data] = []
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING",
                        Comment(rawValue: language + " " + key))
            }
            let png = try NativeCapture.png(CardContent.pairing(ready), language: language)
            #expect(png.count > 10_000)
            renders.append(png)
        }
        #expect(Set(renders).count == 5)
        // Every setup state, and a request that made nothing, is a native state of its own.
        var states: Set<Data> = [renders[0]]
        for setup in LinkIdentitySetup.allCases {
            let content = LinkIdentityContent(.setupNeeded(setup))
            #expect(content.messageKey == setup.messageKey && content.state == setup.rawValue)
            states.insert(try NativeCapture.png(CardContent.pairing(PairingContent(identity: content))))
        }
        let failed = LinkIdentityContent(.setupNeeded(.incomplete), error: .keychainRefused)
        #expect(failed.errorKey == LinkIdentityError.keychainRefused.messageKey)
        states.insert(try NativeCapture.png(CardContent.pairing(PairingContent(identity: failed))))
        #expect(states.count == 2 + LinkIdentitySetup.allCases.count)
        // The card says what an identity is, not what a replay is; a replay's card and export are unchanged.
        let card = CardContent.pairing(ready)
        #expect(card.detailKey == "identity.overview" && card.noteKey == "identity.note" && card.footerKey == "identity.footer")
        #expect(card.pairing == ready)
        let replay = PairingContent(records: [], events: [], now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(replay.identity == nil && CardContent.pairing(replay).footerKey == "Pairing replay is not gate or landing evidence.")
        #expect(CardContent.pairing(replay).noteKey == "pairing.note")
        #expect(!String(decoding: try replay.json(), as: UTF8.self).contains("identity"))
        #expect(try NativeCapture.png(CardContent.pairing(replay)) != renders[0])
    }
}
