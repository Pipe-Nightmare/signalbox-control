import Foundation
import SignalboxCore

// Names one exact, already-sealed product and streams it, or refuses before anything is admitted.
//
// The producer is the Studio verifier (claude-config prepared-product contract, `verifier-prepared-product-v1`):
// it publishes `manifest.json`, `seal.json` and `payload/` once, at its own build boundary. Control never
// builds, exports or resolves anything. It consumes a package the local service was told about, with the
// manifest digest and the provenance (seal) digest taken from trusted local state, never from the package.
// Core owns the manifest, path/link rules and eligibility; this file only reads the bytes honestly (no
// symbolic link is followed, no member is trusted until it is hashed) and hands Core the observed inventory.
//
// What a successful send proves: the declared bytes left this service unchanged. It does not prove the
// receiver verified them, that the product can run elsewhere (relocation stays unverified), a compilation,
// a simulator claim, a full gate or a landing. The sender does not inspect code signatures; it preserves
// the producer's signature declarations bound by the provenance digest.

/// Local, trusted description of one published package. Peers never supply any of it.
struct TrustedProduct: Equatable, Sendable {
    /// Absolute canonical package directory (holds `manifest.json`, `seal.json`, `payload`).
    let root: URL
    let manifestDigest: ArtifactDigest
    let provenanceDigest: ArtifactDigest
}

/// A local send checks the product only. A paired offer also requires this Studio's
/// evidence bound to the exact manifest. Neither grants permission to execute.
struct ProductRequest: Equatable, Sendable {
    let manifestDigest: ArtifactDigest
    let candidateTree: String
    let plan: String
    let configuration: String
    let partition: ArtifactPartition
    let environment: ArtifactEnvironment
    func eligibility(_ evidence: ArtifactRemoteEvidence?) -> ArtifactEligibilityRequest {
        ArtifactEligibilityRequest(manifestDigest: manifestDigest, candidateTree: candidateTree, plan: plan,
                                   configuration: configuration, partition: partition, environment: environment,
                                   location: evidence == nil ? .local : .remote, remoteEvidence: evidence)
    }
}

struct SenderLimits: Equatable, Sendable {
    /// One product bound for both ends (B-23, with signalbox-worker B-18): 256 MiB holds a real app-hosted unit
    /// product (Moon Cola's `Testing` product is 107,139,188 bytes) with 2.5x headroom.
    var maximumBytes = 256 * 1024 * 1024
    var maximumEntries = 4096
    var maximumMetadataBytes = 4 * 1024 * 1024
    var chunkBytes = 32 * 1024
    /// Whether a package of `bytes`, manifest and seal included, is within the product bound.
    func holds(_ bytes: Int) -> Bool { (0...maximumBytes).contains(bytes) }
}

enum ProductRefusalReason: Equatable, Codable, Sendable {
    /// Core's concrete eligibility result (path, hash, environment, candidate, ...).
    case eligibility(ArtifactRejection)
    case unreadable, packageShape, provenance, signatureDeclaration, forbiddenMember, hardLinked
    case tooLarge, changedDuringSend, transportFailed
    /// The localizable family a person reads. One family may cover several Core rejections.
    var family: String {
        switch self {
        case .eligibility(let rejection):
            switch rejection {
            case .invalidDigest, .unsupportedManifestVersion, .invalidManifest, .manifestDigestMismatch: "manifest"
            case .candidateMismatch: "candidate"
            case .planMismatch: "plan"
            case .configurationMismatch: "configuration"
            case .partitionMismatch: "partition"
            case .unsafePath, .duplicateEntry, .invalidEntry, .undeclaredPath, .escapingLink, .linkCycle, .linkAncestor: "path"
            case .missingEntry: "missing"
            case .unverifiedEntry, .entryDigestMismatch, .entryMetadataMismatch: "content"
            case .unexpectedEntry: "unexpected"
            case .environmentMismatch, .architectureMismatch, .xcodeMismatch, .runtimeMismatch, .modelMismatch,
                 .verifierMismatch, .protocolMismatch: "environment"
            case .workKindNotAllowed, .noSimulatorCapacity: "capacity"
            case .remotePointerUI, .remotePhysicalDevice, .relocationUnverified, .simulatorUIUnverified,
                 .pathSensitivityUnverified, .hardwareUnverified, .proofDigestMismatch: "remote"
            }
        case .unreadable: "unreadable"
        case .packageShape: "shape"
        case .provenance: "provenance"
        case .signatureDeclaration: "signature"
        case .forbiddenMember: "forbidden"
        case .hardLinked: "hardlink"
        case .tooLarge: "toolarge"
        case .changedDuringSend: "changed"
        case .transportFailed: "transport"
        }
    }
}

struct ProductRefusal: Error, Equatable, Codable, Sendable {
    let reason: ProductRefusalReason
    /// A declared package-relative path, never an absolute native path.
    let path: String?
    init(_ reason: ProductRefusalReason, path: String? = nil) { self.reason = reason; self.path = path }
    /// The reason's own name (Core's raw rejection for an eligibility result) and the declared path, if any:
    /// `tooLarge at Testing-iphonesimulator/MoonCola.app/...`.
    var detail: String {
        let name: String
        if case .eligibility(let rejection) = reason { name = rejection.rawValue } else { name = String(describing: reason) }
        return path.map { "\(name) at \($0)" } ?? name
    }
}

/// One regular file that crosses the wire. Directories, links and modes travel only in the manifest.
struct ProductMember: Equatable, Codable, Sendable {
    /// `manifest.json`, `seal.json` or `payload/<declared regular member>`.
    let path: String
    let size: Int
    let digest: ArtifactDigest
}

struct ProductPlan: Equatable, Sendable {
    let manifest: ArtifactManifest
    let manifestDigest: ArtifactDigest
    let provenanceDigest: ArtifactDigest
    /// Package-relative paths of every declared signature, preserved in the unchanged seal.
    let signedPaths: [String]
    let members: [ProductMember]
    var totalBytes: Int { members.reduce(0) { $0 + $1.size } }
}

struct ProductHeader: Equatable, Codable, Sendable {
    let manifestDigest: ArtifactDigest
    let provenanceDigest: ArtifactDigest
    let members: [ProductMember]
    let totalBytes: Int
}

/// The transport seam. Nothing reaches it before the whole package has verified.
protocol ProductSink: AnyObject {
    func begin(_ header: ProductHeader) throws
    func chunk(member: String, offset: Int, bytes: Data) throws
    func finish() throws
    func abort(_ refusal: ProductRefusal)
}

enum TransferStage: String, Codable, Equatable, Sendable { case verifying, sending, sent, refused }

/// Bounded progress: bytes the transport consumed. It carries no compilation, simulator or receiver claim.
struct TransferProgress: Equatable, Codable, Sendable {
    var stage: TransferStage
    var sentBytes: Int
    var totalBytes: Int
    var sentMembers: Int
    var members: Int
}

struct ArtifactSender: Sendable {
    var limits = SenderLimits()

    // MARK: Prepare

    /// Reads and verifies the whole package. Nothing is sent, admitted or written.
    func prepare(_ product: TrustedProduct, request: ProductRequest, capabilities: WorkerCapabilities) -> Result<ProductPlan, ProductRefusal> {
        do { return .success(try verify(product, request: request, capabilities: capabilities).plan) }
        catch let refusal as ProductRefusal { return .failure(refusal) }
        catch { return .failure(ProductRefusal(.unreadable)) }
    }

    private struct Verified { let plan: ProductPlan; let metadata: [String: Data] }
    private struct SealDeclaration: Decodable { let manifestDigest: ArtifactDigest; let signatures: [String: String] }

    private func verify(_ product: TrustedProduct, request: ProductRequest, capabilities: WorkerCapabilities, evidence: ArtifactRemoteEvidence? = nil) throws -> Verified {
        let root = product.root
        guard root.path.hasPrefix("/"), root.standardizedFileURL.path == root.path, root.resolvingSymlinksInPath().path == root.path,
              let names = try? FileManager.default.contentsOfDirectory(atPath: root.path)
        else { throw ProductRefusal(.unreadable) }
        guard Set(names) == ["manifest.json", "seal.json", "payload"], names.count == 3 else { throw ProductRefusal(.packageShape) }
        let manifestBytes = try Self.readRegular(root.appendingPathComponent("manifest.json"), limit: limits.maximumMetadataBytes, as: "manifest.json").data
        let sealBytes = try Self.readRegular(root.appendingPathComponent("seal.json"), limit: limits.maximumMetadataBytes, as: "seal.json").data
        guard let manifest = try? JSONDecoder().decode(ArtifactManifest.self, from: manifestBytes),
              let digest = try? manifest.digest() else { throw ProductRefusal(.eligibility(.invalidManifest)) }
        // Trusted local state decides what the package must be; the package never vouches for itself.
        guard digest == product.manifestDigest, digest == request.manifestDigest else {
            throw ProductRefusal(.eligibility(.manifestDigestMismatch))
        }
        guard ArtifactDigest(content: sealBytes) == product.provenanceDigest,
              let seal = try? JSONDecoder().decode(SealDeclaration.self, from: sealBytes), seal.manifestDigest == digest
        else { throw ProductRefusal(.provenance) }
        guard manifest.entries.count <= limits.maximumEntries else { throw ProductRefusal(.tooLarge) }
        let declared = Dictionary(manifest.entries.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        for path in seal.signatures.keys.sorted() {
            guard let entry = declared[path], entry.kind != .symbolicLink, ArtifactPathPolicy.isDeclaredRelativePath(path)
            else { throw ProductRefusal(.signatureDeclaration, path: path) }
        }
        // Credentials, signing material and whole build folders never travel, even if a manifest declared them.
        for entry in manifest.entries where Self.isForbidden(entry.path) { throw ProductRefusal(.forbiddenMember, path: entry.path) }
        var scan = Scan(limits: limits)
        try scan.walk(root.appendingPathComponent("payload"), relative: "")
        guard scan.entries.count <= limits.maximumEntries else { throw ProductRefusal(.tooLarge) }
        let verdict: ArtifactEligibility
        do {
            verdict = try ArtifactEligibilityPolicy.evaluate(manifest: manifest, inventory: scan.entries,
                                                             request: request.eligibility(evidence), capabilities: capabilities)
        } catch { throw ProductRefusal(.eligibility(.invalidManifest)) }
        guard verdict.eligible else {
            throw ProductRefusal(.eligibility(verdict.rejection ?? .invalidManifest), path: verdict.path)
        }
        var members = [ProductMember(path: "manifest.json", size: manifestBytes.count, digest: ArtifactDigest(content: manifestBytes)),
                       ProductMember(path: "seal.json", size: sealBytes.count, digest: ArtifactDigest(content: sealBytes))]
        members += scan.files.sorted { $0.path < $1.path }
        let plan = ProductPlan(manifest: manifest, manifestDigest: digest, provenanceDigest: product.provenanceDigest,
                               signedPaths: seal.signatures.keys.sorted().map { "payload/" + $0 }, members: members)
        guard limits.holds(plan.totalBytes) else { throw ProductRefusal(.tooLarge) }
        return Verified(plan: plan, metadata: ["manifest.json": manifestBytes, "seal.json": sealBytes])
    }

    // MARK: Send

    /// Verifies, then streams. A refusal before `begin` means the sink was never touched. Every member is
    /// held, re-hashed against the verified plan, and only then offered in chunks, so bytes that changed
    /// after verification are never sent.
    func send(_ product: TrustedProduct, request: ProductRequest, capabilities: WorkerCapabilities, to sink: any ProductSink,
              evidence: ArtifactRemoteEvidence? = nil,
              progress: (TransferProgress) -> Void = { _ in }) -> Result<ProductPlan, ProductRefusal> {
        progress(TransferProgress(stage: .verifying, sentBytes: 0, totalBytes: 0, sentMembers: 0, members: 0))
        let verified: Verified
        do { verified = try verify(product, request: request, capabilities: capabilities, evidence: evidence) }
        catch let refusal as ProductRefusal {
            progress(TransferProgress(stage: .refused, sentBytes: 0, totalBytes: 0, sentMembers: 0, members: 0))
            return .failure(refusal)
        } catch {
            progress(TransferProgress(stage: .refused, sentBytes: 0, totalBytes: 0, sentMembers: 0, members: 0))
            return .failure(ProductRefusal(.unreadable))
        }
        let plan = verified.plan
        var state = TransferProgress(stage: .sending, sentBytes: 0, totalBytes: plan.totalBytes, sentMembers: 0, members: plan.members.count)
        func fail(_ refusal: ProductRefusal, started: Bool) -> Result<ProductPlan, ProductRefusal> {
            if started { sink.abort(refusal) }
            state.stage = .refused
            progress(state)
            return .failure(refusal)
        }
        do { try sink.begin(ProductHeader(manifestDigest: plan.manifestDigest, provenanceDigest: plan.provenanceDigest,
                                          members: plan.members, totalBytes: plan.totalBytes)) }
        catch let refusal as ProductRefusal { return fail(refusal, started: false) }
        catch { return fail(ProductRefusal(.transportFailed), started: false) }
        progress(state)
        for member in plan.members {
            let data: Data
            if let held = verified.metadata[member.path] { data = held }
            else {
                let relative = String(member.path.dropFirst("payload/".count))
                guard let read = try? Self.readRegular(product.root.appendingPathComponent(member.path), limit: limits.maximumBytes, as: relative)
                else { return fail(ProductRefusal(.changedDuringSend, path: relative), started: true) }
                data = read.data
            }
            guard data.count == member.size, ArtifactDigest(content: data) == member.digest else {
                return fail(ProductRefusal(.changedDuringSend, path: member.path), started: true)
            }
            var offset = 0
            repeat {
                let end = min(data.count, offset + limits.chunkBytes)
                do { try sink.chunk(member: member.path, offset: offset, bytes: data.subdata(in: offset..<end)) }
                catch { return fail(ProductRefusal(.transportFailed, path: member.path), started: true) }
                state.sentBytes += end - offset
                offset = end
                progress(state)
            } while offset < data.count
            state.sentMembers += 1
        }
        do { try sink.finish() } catch { return fail(ProductRefusal(.transportFailed), started: true) }
        state.stage = .sent
        progress(state)
        return .success(plan)
    }

    /// Capture one verified, bounded package off the listener queue. The offer must
    /// commit to its exact wire digest before the first byte can cross the link.
    func package(_ product: TrustedProduct, request: ProductRequest, capabilities: WorkerCapabilities,
                 evidence: ArtifactRemoteEvidence) throws -> PairedPackage {
        guard limits.chunkBytes > 0, limits.chunkBytes <= ProductTransfer.maximumChunkBytes else {
            throw ProductRefusal(.tooLarge)
        }
        let sink = PackageSink(headerLimit: limits.maximumMetadataBytes)
        let plan = try send(product, request: request, capabilities: capabilities, to: sink, evidence: evidence).get()
        return PairedPackage(manifest: plan.manifest, evidence: evidence, bytes: sink.bytes,
                             digest: ArtifactDigest(content: sink.bytes), chunkBytes: limits.chunkBytes)
    }

    // MARK: Reading without trust

    /// The producer's own exclusion list, applied again here so a package that was not made by it cannot widen it.
    static func isForbidden(_ path: String) -> Bool {
        let names: Set<String> = [".git", ".secrets", ".ssh", ".env", ".netrc", ".npmrc", ".pypirc", ".git-credentials", "credentials.json",
                                  "embedded.mobileprovision", "embedded.provisionprofile", "sourcepackages", "modulecache.noindex",
                                  "deriveddata", "intermediates.noindex", "id_rsa", "id_ed25519"]
        let extensions: Set<String> = ["p8", "p12", "pfx", "pem", "key", "mobileprovision", "provisionprofile", "keychain", "keychain-db"]
        for part in path.split(separator: "/").map({ $0.lowercased() }) {
            if names.contains(part) || part.hasPrefix(".env.") || part.hasPrefix("id_rsa") || part.hasPrefix("id_ed25519") { return true }
            if let dot = part.lastIndex(of: "."), extensions.contains(String(part[part.index(after: dot)...])) { return true }
        }
        return false
    }
    static func holdsPrivateKey(_ data: Data) -> Bool {
        data.range(of: Data("-----BEGIN PRIVATE KEY-----".utf8)) != nil || data.range(of: Data("-----BEGIN RSA PRIVATE KEY-----".utf8)) != nil
            || data.range(of: Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8)) != nil
    }

    /// Opens without following a final link, requires a regular file with one name, and reads at most `limit` bytes.
    static func readRegular(_ url: URL, limit: Int, as name: String) throws -> (data: Data, mode: UInt16) {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw ProductRefusal(.unreadable, path: name) }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw ProductRefusal(.unreadable, path: name) }
        guard info.st_nlink == 1 else { throw ProductRefusal(.hardLinked, path: name) }
        guard info.st_size <= limit else { throw ProductRefusal(.tooLarge, path: name) }
        var data = Data(capacity: Int(info.st_size))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 { throw ProductRefusal(.unreadable, path: name) }
            if count == 0 { break }
            guard data.count + count <= limit else { throw ProductRefusal(.tooLarge, path: name) }
            data.append(contentsOf: buffer[0..<count])
        }
        return (data, UInt16(info.st_mode & 0o777))
    }

    /// Walks the payload with `lstat`; a link is recorded, never followed.
    private struct Scan {
        let limits: SenderLimits
        var entries: [ArtifactEntry] = []
        var files: [ProductMember] = []
        var bytes = 0
        mutating func walk(_ directory: URL, relative: String) throws {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
                throw ProductRefusal(.unreadable, path: relative.isEmpty ? "payload" : relative)
            }
            for name in names.sorted() {
                guard entries.count < limits.maximumEntries else { throw ProductRefusal(.tooLarge) }
                let path = relative.isEmpty ? name : relative + "/" + name
                let url = directory.appendingPathComponent(name)
                var info = stat()
                guard lstat(url.path, &info) == 0 else { throw ProductRefusal(.unreadable, path: path) }
                let mode = UInt16(info.st_mode & 0o777)
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    entries.append(ArtifactEntry(path: path, kind: .directory, mode: mode))
                    try walk(url, relative: path)
                case S_IFLNK:
                    guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) else {
                        throw ProductRefusal(.unreadable, path: path)
                    }
                    entries.append(ArtifactEntry(path: path, kind: .symbolicLink, mode: mode, linkTarget: target))
                case S_IFREG:
                    guard info.st_mode & 0o7000 == 0 else { throw ProductRefusal(.unreadable, path: path) }
                    let read = try ArtifactSender.readRegular(url, limit: limits.maximumBytes - bytes, as: path)
                    guard !ArtifactSender.holdsPrivateKey(read.data) else { throw ProductRefusal(.forbiddenMember, path: path) }
                    bytes += read.data.count
                    let digest = ArtifactDigest(content: read.data)
                    entries.append(ArtifactEntry(path: path, kind: .file, digest: digest, mode: read.mode))
                    files.append(ProductMember(path: "payload/" + path, size: read.data.count, digest: digest))
                default:
                    throw ProductRefusal(.unreadable, path: path)
                }
            }
        }
    }
}

/// A four-byte length and JSON member header, then each member's bytes in header order.
/// The header has its own bound, independent of the existing total member limit: the metadata bound, never the control
/// frame's (B-24, with signalbox-worker B-19). A real unit product's header (695 members) is about 167 KB.
final class PackageSink: ProductSink {
    let headerLimit: Int
    private(set) var bytes = Data()
    init(headerLimit: Int) { self.headerLimit = headerLimit }
    func begin(_ header: ProductHeader) throws {
        let metadata = try JSONEncoder().encode(header)
        guard metadata.count <= headerLimit else { throw ProductRefusal(.tooLarge, path: "header") }
        bytes = LinkWire.framed(metadata)
    }
    func chunk(member: String, offset: Int, bytes: Data) { self.bytes.append(bytes) }
    func finish() {}
    func abort(_ refusal: ProductRefusal) { bytes = Data() }
}

struct PairedPackage: Sendable {
    fileprivate init(manifest: ArtifactManifest, evidence: ArtifactRemoteEvidence, bytes: Data, digest: ArtifactDigest, chunkBytes: Int) {
        self.manifest = manifest; self.evidence = evidence; self.bytes = bytes; self.digest = digest; self.chunkBytes = chunkBytes
    }

    let manifest: ArtifactManifest
    let evidence: ArtifactRemoteEvidence
    let bytes: Data
    let digest: ArtifactDigest
    let chunkBytes: Int

    func offer(on session: ProductSession) throws -> Data {
        let offer = ProductOffer(session: session, manifest: manifest, evidence: evidence,
                                 byteCount: UInt64(bytes.count), packageDigest: digest)
        return try ControlFrameCodec.encode(ControlFrame(version: ProtocolVersion(minor: 4),
            requestID: UUID(), operation: .productOffer(offer)))
    }
}
