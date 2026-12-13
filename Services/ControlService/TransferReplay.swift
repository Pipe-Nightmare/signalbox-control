import Foundation
import SignalboxCore

// A permanent fake product source and sink. It writes one deterministic, synthetic package in the
// producer's layout (`manifest.json`, `seal.json`, `payload/`) under a caller-owned scratch root, runs the
// real `ArtifactSender` against it and reports what the sender decided. It is labelled synthetic: it is not
// a package the Studio verifier produced, carries no native signature evidence, contacts no Worker and
// claims no receiver verification, remote eligibility, compilation, gate or landing.

/// Collects what a transport would receive. Optionally fails after a byte budget to model a dropped link.
final class CollectingSink: ProductSink {
    enum Event: Equatable { case begin, chunk(String, Int), finish, abort }
    private(set) var events: [Event] = []
    private(set) var header: ProductHeader?
    private(set) var members: [String: Data] = [:]
    private(set) var aborted: ProductRefusal?
    private let failAfterBytes: Int?
    private var received = 0
    struct Dropped: Error {}
    init(failAfterBytes: Int? = nil) { self.failAfterBytes = failAfterBytes }
    func begin(_ header: ProductHeader) throws { events.append(.begin); self.header = header }
    func chunk(member: String, offset: Int, bytes: Data) throws {
        if let failAfterBytes, received + bytes.count > failAfterBytes { throw Dropped() }
        guard offset == members[member, default: Data()].count else { throw Dropped() }
        members[member, default: Data()].append(bytes)
        received += bytes.count
        events.append(.chunk(member, offset))
    }
    func finish() throws { events.append(.finish) }
    func abort(_ refusal: ProductRefusal) { events.append(.abort); aborted = refusal }
}

struct TransferContent: Codable, Equatable {
    struct Row: Codable, Equatable { let path: String; let size: Int; let digest: String }
    var label = "synthetic fixture"
    var stage: String
    var candidate: String
    var plan: String
    var configuration: String
    var partition: String
    var manifestDigest: String
    var provenanceDigest: String
    var members: Int
    var sentMembers: Int
    var sentBytes: Int
    var totalBytes: Int
    var symbolicLinks: Int
    var executableFiles: Int
    var signedPaths: [String]
    var rows: [Row]
    /// A Core rejection's raw value, or the sender's own reason name.
    var refusal: String?
    var refusalFamily: String?
    var refusalPath: String?
    /// Always false here: a send proves bytes left this service, nothing more.
    var receiverVerified = false
    var remoteExecutionEligible = false
    var fullGateProof = false
    func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
}

enum TransferFixture {
    static let environment = ArtifactEnvironment(sdk: "iphonesimulator", architecture: "arm64", xcodeVersion: "27.2", xcodeBuild: "18C99",
        runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifier: "iPhone-17", verifierVersion: "fixture-verifier")
    static let capabilities = WorkerCapabilities(architecture: "arm64", operatingSystemVersion: "27.2", operatingSystemBuild: "24C101",
        xcodeVersion: "27.2", xcodeBuild: "18C99",
        simulators: [SimulatorCapability(runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifiers: ["iPhone-17"])],
        verifierVersion: "fixture-verifier", protocolVersion: ProtocolVersion(major: 1, minor: 1), availableStorageBytes: 1_000_000_000,
        capacities: [ResourceCapacity(poolKind: "simulator", count: 1)], allowedWorkKinds: [.simulatorUnit])
    static let partition = ArtifactPartition(identifier: "unit-residual", kind: .simulatorUnit, bundlePaths: ["Fixture.app"],
                                             testIdentifiers: [], excludedTestIdentifiers: [], isResidual: true)

    /// A package with one app, one declared dependency, an internal link, an executable and a declared signature.
    struct Package {
        let product: TrustedProduct
        let request: ProductRequest
        let manifest: ArtifactManifest
        let sealBytes: Data
        var payload: URL { product.root.appendingPathComponent("payload") }
    }

    /// `files` are payload-relative; every parent directory is created. `declare` lets a test make the manifest lie.
    static func write(into scratch: URL, partition: ArtifactPartition = TransferFixture.partition,
                      candidate: String = "fixture-tree-0001", extraFiles: [String: Data] = [:], mutate: (inout [ArtifactEntry]) -> Void = { _ in }) throws -> Package {
        let manager = FileManager.default
        let root = scratch.resolvingSymlinksInPath().appendingPathComponent("package")
        try? remove(root)
        let payload = root.appendingPathComponent("payload")
        try manager.createDirectory(at: payload, withIntermediateDirectories: true)
        var files: [(String, Data, UInt16)] = [
            ("Fixture.xctestrun", Data("synthetic xctestrun\n".utf8), 0o444),
            ("Fixture.app/Fixture", Data("synthetic executable\n".utf8), 0o555),
            ("Fixture.app/Info.plist", Data("synthetic plist\n".utf8), 0o444),
            ("Dep.framework/Dep", Data("synthetic dependency\n".utf8), 0o555),
        ]
        files += extraFiles.sorted { $0.key < $1.key }.map { ($0.key, $0.value, 0o444) }
        var entries: [ArtifactEntry] = []
        var directories: Set<String> = []
        for (path, data, mode) in files {
            var parent = path.split(separator: "/").dropLast().map(String.init)
            var chain: [String] = []
            while !parent.isEmpty { chain.insert(parent.joined(separator: "/"), at: 0); parent.removeLast() }
            for directory in chain where directories.insert(directory).inserted {
                try manager.createDirectory(at: payload.appendingPathComponent(directory), withIntermediateDirectories: true)
                entries.append(ArtifactEntry(path: directory, kind: .directory, mode: 0o555))
            }
            let url = payload.appendingPathComponent(path)
            try data.write(to: url)
            try manager.setAttributes([.posixPermissions: Int(mode)], ofItemAtPath: url.path)
            entries.append(ArtifactEntry(path: path, kind: .file, digest: ArtifactDigest(content: data), mode: mode))
        }
        try manager.createSymbolicLink(atPath: payload.appendingPathComponent("Fixture.app/DepLink").path,
                                       withDestinationPath: "../Dep.framework")
        entries.append(ArtifactEntry(path: "Fixture.app/DepLink", kind: .symbolicLink, mode: 0o755, linkTarget: "../Dep.framework"))
        mutate(&entries)
        entries.sort { $0.path < $1.path }
        let manifest = ArtifactManifest(candidateTree: candidate, plan: "Unit", configuration: "Debug",
            environment: environment, xctestrunPath: "Fixture.xctestrun", requiredPaths: ["Fixture.app", "Dep.framework"],
            entries: entries, partition: partition)
        let digest = try manifest.digest()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let manifestBytes = try encoder.encode(manifest)
        // The producer encodes the digest as Core's `ArtifactDigest` object, not a bare string.
        var sealObject: [String: Any] = ["manifestDigest": ["sha256": digest.sha256], "registration": "synthetic-fixture",
                                         "candidateCommit": "synthetic", "verifierSHA256": "synthetic", "coreRevision": "synthetic"]
        sealObject["signatures"] = ["Fixture.app": "synthetic signature declaration, not native evidence"]
        let sealBytes = try JSONSerialization.data(withJSONObject: sealObject, options: [.sortedKeys, .withoutEscapingSlashes])
        try manifestBytes.write(to: root.appendingPathComponent("manifest.json"))
        try sealBytes.write(to: root.appendingPathComponent("seal.json"))
        // Seal like the producer: directories lose write bits so a stray write cannot change a sealed member.
        for directory in directories.sorted(by: { $0.count > $1.count }) {
            try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: payload.appendingPathComponent(directory).path)
        }
        let product = TrustedProduct(root: root, manifestDigest: digest, provenanceDigest: ArtifactDigest(content: sealBytes))
        let request = ProductRequest(manifestDigest: digest, candidateTree: manifest.candidateTree, plan: manifest.plan,
                                     configuration: manifest.configuration, partition: partition, environment: environment)
        return Package(product: product, request: request, manifest: manifest, sealBytes: sealBytes)
    }

    /// Removes a package whose directories were sealed read-only.
    static func remove(_ root: URL) throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return }
        if let walker = manager.enumerator(atPath: root.path) {
            for case let name as String in walker {
                let url = root.appendingPathComponent(name)
                var info = stat()
                if lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR { chmod(url.path, 0o755) }
            }
        }
        chmod(root.path, 0o755)
        try manager.removeItem(at: root)
    }
}

enum TransferReplay {
    static let scenarios = ["sent", "progress", "corrupt", "mismatch"]

    /// Runs one named scenario through the real sender. `scratch` must be an absolute, caller-owned directory.
    static func run(_ name: String, scratch: URL) throws -> TransferContent {
        guard scenarios.contains(name), scratch.path.hasPrefix("/"), scratch.path != "/", scratch.standardizedFileURL.path == scratch.path else { throw PreviewError.invalidArguments }
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let package = try TransferFixture.write(into: scratch)
        defer { try? TransferFixture.remove(package.product.root) }
        var request = package.request
        if name == "corrupt" {
            // One member changes after the producer sealed it. The producer's own tamper step is a chmod + write.
            let member = package.payload.appendingPathComponent("Dep.framework/Dep")
            chmod(member.path, 0o644)
            try Data("tampered dependency\n".utf8).write(to: member)
            chmod(member.path, 0o555)
        }
        if name == "mismatch" {
            request = ProductRequest(manifestDigest: request.manifestDigest, candidateTree: "another-tree-0002", plan: request.plan,
                                     configuration: request.configuration, partition: request.partition, environment: request.environment)
        }
        let sink = CollectingSink()
        var snapshots: [TransferProgress] = []
        let result = ArtifactSender().send(package.product, request: request, capabilities: TransferFixture.capabilities, to: sink) {
            snapshots.append($0)
        }
        let progress = snapshots.last ?? TransferProgress(stage: .refused, sentBytes: 0, totalBytes: 0, sentMembers: 0, members: 0)
        // `progress` shows an actual intermediate state of the same send, not a made-up bar.
        let shown = name == "progress" ? (snapshots.first { $0.stage == .sending && $0.sentMembers >= 3 && $0.sentMembers < $0.members } ?? progress) : progress
        return content(package: package, result: result, progress: shown)
    }

    static func content(package: TransferFixture.Package, result: Result<ProductPlan, ProductRefusal>, progress: TransferProgress) -> TransferContent {
        let manifest = package.manifest
        var content = TransferContent(stage: progress.stage.rawValue, candidate: manifest.candidateTree, plan: manifest.plan,
            configuration: manifest.configuration, partition: manifest.partition.identifier,
            manifestDigest: String(package.product.manifestDigest.sha256.prefix(12)),
            provenanceDigest: String(package.product.provenanceDigest.sha256.prefix(12)),
            members: progress.members, sentMembers: progress.sentMembers, sentBytes: progress.sentBytes, totalBytes: progress.totalBytes,
            symbolicLinks: manifest.entries.filter { $0.kind == .symbolicLink }.count,
            executableFiles: manifest.entries.filter { $0.kind == .file && $0.mode & 0o111 != 0 }.count,
            signedPaths: [], rows: [])
        switch result {
        case .success(let plan):
            content.signedPaths = plan.signedPaths
            content.rows = plan.members.map { .init(path: $0.path, size: $0.size, digest: String($0.digest.sha256.prefix(12))) }
        case .failure(let refusal):
            content.refusalFamily = refusal.reason.family
            if case .eligibility(let rejection) = refusal.reason { content.refusal = rejection.rawValue }
            else { content.refusal = String(describing: refusal.reason) }
            content.refusalPath = refusal.path
        }
        return content
    }
}
