import CryptoKit
import Darwin
import Foundation
import SignalboxCore

// The running service's caller for the pilot (S-108): one owner-only request in, one combined hand-back out.
//
// The Studio owner prepares one request (S-109 writes it) in the same private directory as the S-98 authority
// records. The service reads it under the same owner, mode and link checks, and refuses unless the pilot grant
// there names exactly this candidate and this Worker. It then reads the files the Studio verifier published for
// that run (D-49, claude-config S-110): its registration and challenge, the exported product and its remote
// evidence, and, once the verifier's own stage is over, the Studio's share. It carries the product to the paired
// Worker through `dispatchUnit`, waits for the Worker's raw evidence, and returns both halves to the verifier's
// intake challenge through `returnUnit`. A restarted service takes the same request to `recoverUnit` first and
// never dispatches it a second time.
//
// What it proves: the request named one granted candidate and the files bound to that run. It runs no test, takes
// no lease, writes no pass stamp, evidence record or acceptance, and never decides a gate: the verifier reads the
// raw results and issues the verdict. Dispatch and return stay trusted in-process calls; no viewer or Worker can
// submit, name or change a request. The outcome goes to a private result file for the owner only.

// MARK: - The request

/// Everything the owner prepared for one run. A Worker or viewer supplies none of it.
struct PilotRequest: Codable, Equatable, Sendable {
    static let api = "signalbox-pilot-request-v1"
    static let filename = "request.json"
    static let limit = 4 * 1_048_576
    let api: String
    /// The verifier's run, as its registration names it.
    let run: UUID
    let repositoryKey: String
    let candidateCommit: String
    let candidateTree: String
    /// The paired Worker's installation, which the pilot grant must name.
    let worker: UUID
    let plan: String
    /// The plan's one configuration: the export and the Studio's share both run it.
    let configuration: String
    /// The verifier's sealed bundle names to declared bundle paths (`verifier-unit-selection-v1`).
    let bundlePathsByName: [String: String]
    /// Every expected test of the whole plan.
    let universe: [ResultTestIdentity]
    /// The whole suites sent to the Worker.
    let carve: ArtifactPartition
    /// The Studio's share as the intake plan names it: the residual of `universe` after `carve`.
    let residual: ArtifactManifest
    /// The Worker's execution owner, simulator place and admission source, as the owner recorded them at pairing.
    let workerOwner: QualifiedProcessIdentity
    let resource: ResourceIdentity
    /// The Worker's admission generation is pinned from the attempt's first answered reply, never carried (B-17).
    let admissionSource: SourceIdentity
    /// The verifier's log directory: its registration, challenge, exported product and hand-back.
    let verifierLogs: String
    /// The owner's private metadata directory, holding `intake-plan.json`.
    let verifierMetadata: String
    /// The Studio-owned directory the raw results are kept beneath.
    let evidenceRoot: String
    /// Unix seconds. Nothing is carried or returned at or after it.
    let deadline: Int64
}

/// Why a request went no further. The raw value is what the result file says.
enum PilotRefusal: String, Error, Codable, Equatable, Sendable {
    case requestUnreadable, requestInvalid
    case notGranted, otherCandidate, otherWorker
    case verifierUnreadable, challengeMismatch, registrationMismatch, productMismatch, planMismatch, bindingMismatch
    case linkNotListening, workerNotLinked, workerNotReady, productRefused, dispatchRefused
    case evidenceAbsent, residualMismatch, recoveryRefused
    case expired, revoked
}

/// What the owner reads afterwards. It names the run and what happened, never a pass.
struct PilotOutcome: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        /// Nothing reached a Worker, or nothing more was carried.
        case refused
        /// Complete evidence went back to the verifier's intake.
        case returned
        /// A genuine failure went back to the verifier's intake as a failure.
        case failed
        /// Something was carried, nothing complete went back.
        case incomplete
        /// A restart found this request's journal and held it for recovery.
        case recovered
    }
    let state: State
    let reason: PilotRefusal?
    /// SHA-256 of the exact request file this outcome is for.
    let request: String
    let run: String?
    let candidateTree: String?
    let verdict: String?
    let handoff: String?
    var issues: [String]
    let recovery: RecoveryContent?
    static let filename = "result.json"

    static func refused(_ reason: PilotRefusal, request: String, _ value: PilotRequest? = nil, carried: Bool = false) -> PilotOutcome {
        PilotOutcome(state: carried ? .incomplete : .refused, reason: reason, request: request, run: value?.run.uuidString.lowercased(),
                     candidateTree: value?.candidateTree, verdict: nil, handoff: nil, issues: [], recovery: nil)
    }
}

/// The host's or the sender's own refusal, kept word for word so the owner can see why nothing was carried.
struct PilotDispatchRefusal: Error {
    var reason = PilotRefusal.dispatchRefused
    let detail: String
}

// MARK: - Owner-only files

/// The S-98 rules for the private pilot directory: owned by this user, no group or other access, no extended ACL,
/// no link anywhere on the path, one hard link. Absent is not an error; anything else wrong is.
enum OwnerOnlyFiles {
    private static func check(_ fd: Int32, type: mode_t) throws -> stat {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == type,
              info.st_mode & 0o077 == 0, info.st_mode & 0o400 != 0 else { throw PilotRefusal.requestUnreadable }
        if let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) {
            acl_free(UnsafeMutableRawPointer(acl))
            throw PilotRefusal.requestUnreadable
        }
        guard errno == ENOENT else { throw PilotRefusal.requestUnreadable }
        return info
    }
    /// An open descriptor on the private directory, nil when it is absent. The caller closes it.
    static func directory(_ url: URL) throws -> Int32? {
        let root = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        if root < 0 && errno == ENOENT { return nil }
        guard root >= 0 else { throw PilotRefusal.requestUnreadable }
        do { _ = try check(root, type: S_IFDIR) } catch { close(root); throw error }
        return root
    }
    static func read(_ directory: URL, _ name: String, limit: Int) throws -> Data? {
        guard let root = try Self.directory(directory) else { return nil }
        defer { close(root) }
        let fd = openat(root, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw PilotRefusal.requestUnreadable }
        defer { close(fd) }
        let info = try check(fd, type: S_IFREG)
        guard info.st_nlink == 1, info.st_size > 0, info.st_size <= limit else { throw PilotRefusal.requestUnreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size else {
            throw PilotRefusal.requestUnreadable
        }
        return data
    }
    /// Replaced whole and atomically, private to this user. Never written through a link.
    static func write(_ data: Data, to directory: URL, _ name: String) throws {
        guard let root = try Self.directory(directory) else { throw PilotRefusal.requestUnreadable }
        defer { close(root) }
        let temporary = ".\(name).\(UUID().uuidString)"
        let fd = openat(root, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw PilotRefusal.requestUnreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do { try handle.write(contentsOf: data); try handle.synchronize() }
        catch { unlinkat(root, temporary, 0); throw PilotRefusal.requestUnreadable }
        guard renameat(root, temporary, root, name) == 0 else { unlinkat(root, temporary, 0); throw PilotRefusal.requestUnreadable }
    }
}

/// A file the verifier published, beneath a directory the request named canonically: owned by this user, a
/// regular file that is not itself a link, one hard link (a hand-back still being linked into place reads as
/// absent), bounded. Its mode is the verifier's to choose.
enum VerifierFiles {
    static func read(_ url: URL, limit: Int) throws -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw PilotRefusal.verifierUnreadable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= 0, info.st_size <= limit else { throw PilotRefusal.verifierUnreadable }
        if info.st_nlink != 1 { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? handle.readToEnd() ?? Data(), data.count == info.st_size else { throw PilotRefusal.verifierUnreadable }
        return data
    }
    static func require(_ url: URL, limit: Int, else refusal: PilotRefusal = .verifierUnreadable) throws -> Data {
        guard let data = try read(url, limit: limit) else { throw refusal }
        return data
    }
    /// Absolute and canonical as Foundation resolves it, which is how `StudioIntake` and the sender check theirs.
    static func canonical(_ path: String) -> URL? {
        guard path.hasPrefix("/"), !path.hasSuffix("/") || path == "/" else { return nil }
        let url = URL(fileURLWithPath: path)
        guard url.standardizedFileURL.path == path, url.resolvingSymlinksInPath().path == path else { return nil }
        return url
    }
}

// MARK: - What the verifier published for this run

/// The verifier's files for one run, read and bound to the request before anything leaves this Mac.
struct PilotVerifierRun {
    struct Registration: Decodable {
        let status: String
        let registration_path: String
        let owner: StudioIntake.Owner
        let envelope: RunEnvelope
    }
    struct Challenge: Decodable {
        let api: String
        let owner: StudioIntake.Owner
        let registration_sha256: String
        let nonce: String
    }
    /// `verifier-prepared-product-v1`, the read-only reference beside the package.
    struct Reference: Decodable {
        let version: Int
        let api: String
        let manifestDigest: ArtifactDigest
        let manifest: ArtifactManifest
        let provenanceDigest: ArtifactDigest
        let fullGateProof: Bool
    }
    static let referenceAPI = "verifier-prepared-product-v1"
    static let metadataLimit = 16 * 1_048_576
    /// The verifier's post-export binding (D-50, claude-config S-116), linked once beside `intake.json`.
    static let bindingFile = "intake-binding.json"
    static let bindingKeys: Set<String> = ["api", "kind", "nonce", "registration_sha256", "run_id", "plan_sha256", "partition_id",
                                           "generation", "manifest_sha256", "reference", "reference_sha256"]

    let logs: URL
    let metadata: URL
    let evidenceRoot: URL
    let authority: URL
    let registration: Registration
    let registrationSHA256: String
    let challenge: Challenge
    /// `intake-plan.json` exactly as read: the plan the verifier locked before its build.
    let plan: Data
    /// The same plan with the exported digest bound in place of its null: what the verifier compares the returned
    /// request with (claude-config S-116 `requirement`).
    let boundPlan: Data
    let product: TrustedProduct
    let productRequest: ProductRequest
    let remoteEvidence: ArtifactRemoteEvidence
    let selection: PartitionSelection
    /// `Target/Class` for every carved test, as the verifier skips them.
    let carvedSuites: [String]

    /// The bundle name plus the test's class, as the verifier's carve names a suite.
    static func suites(_ tests: [ResultTestIdentity], names: [String: String]) -> [String]? {
        let byPath = Dictionary(names.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var found = Set<String>()
        for test in tests {
            guard let suite = PartitionPlanner.suite(of: test, byPath: byPath) else { return nil }
            found.insert(suite)
        }
        return found.sorted()
    }

    /// A JSON whole number. `JSONSerialization` gives booleans as `NSNumber` too; they are not generations.
    static func whole(_ value: Any?) -> UInt64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return UInt64(exactly: number)
    }

    /// Reads and checks every file the run's verifier published before transfer. `controller` is this service's
    /// listener; nil skips the run-identity check, which only a recovery may do.
    static func read(_ request: PilotRequest, studio: MachineIdentity, controller: ControllerIdentity?) throws -> PilotVerifierRun {
        guard let logs = VerifierFiles.canonical(request.verifierLogs), let metadata = VerifierFiles.canonical(request.verifierMetadata),
              let evidence = VerifierFiles.canonical(request.evidenceRoot) else { throw PilotRefusal.requestInvalid }
        // The plan and carve the owner named: one carved partition and a nonempty Studio share.
        let selected = PartitionPlanner.select(universe: request.universe, identifier: request.carve.identifier,
                                               suites: request.carve.testIdentifiers, names: request.bundlePathsByName)
        guard case .success(let selection) = selected, selection.carved.first?.partition == request.carve,
              let kept = selection.residual, kept.partition == request.residual.partition,
              request.residual.candidateTree == request.candidateTree, request.residual.plan == request.plan,
              request.residual.configuration == request.configuration,
              let carved = suites(selection.carved[0].expectedTests, names: request.bundlePathsByName)
        else { throw PilotRefusal.requestInvalid }

        // The registration and the challenge the verifier wrote at its start.
        let envelopeBytes = try VerifierFiles.require(logs.appendingPathComponent("run-envelope.json"), limit: 65_536)
        let challengeBytes = try VerifierFiles.require(logs.appendingPathComponent("intake.json"), limit: 65_536)
        guard let registration = try? JSONDecoder().decode(Registration.self, from: envelopeBytes),
              let challenge = try? JSONDecoder().decode(Challenge.self, from: challengeBytes) else { throw PilotRefusal.verifierUnreadable }
        let registered = ResultCollector.sha256(envelopeBytes)
        guard challenge.api == StudioIntake.api, challenge.registration_sha256 == registered, challenge.owner == registration.owner,
              (try? ArtifactDigest(sha256: challenge.nonce)) != nil else { throw PilotRefusal.challengeMismatch }
        let run = registration.envelope
        // Only the run scoped to the plan's one configuration and the carve exports, and so binds, a product (D-50).
        let exportScope = run.configuration == request.configuration && run.partitionID == request.carve.identifier
        guard registration.status == "available", registration.registration_path == logs.path,
              registration.owner.machine_id == studio.installationID, registration.owner.pid > 0,
              run.identity.runID == request.run, run.identity.controller.machine == studio,
              controller.map({ run.identity.controller == $0 }) ?? true,
              run.repository.key == request.repositoryKey, run.candidateCommit == request.candidateCommit,
              run.candidateTree == request.candidateTree, run.plan == request.plan, exportScope
        else { throw PilotRefusal.registrationMismatch }

        // The product the verifier exported for this carve, and its evidence for Core's offer.
        let referenceBytes = try VerifierFiles.require(logs.appendingPathComponent("prepared-product-reference.json"), limit: metadataLimit)
        let evidenceBytes = try VerifierFiles.require(logs.appendingPathComponent("prepared-remote-evidence.json"), limit: 65_536)
        guard let reference = try? JSONDecoder().decode(Reference.self, from: referenceBytes),
              let remote = try? JSONDecoder().decode(ArtifactRemoteEvidence.self, from: evidenceBytes),
              let digest = try? reference.manifest.digest(), reference.version == 1, reference.api == referenceAPI,
              digest == reference.manifestDigest, !reference.fullGateProof, remote.manifestDigest == digest,
              reference.manifest.candidateTree == request.candidateTree, reference.manifest.plan == request.plan,
              reference.manifest.configuration == request.configuration, reference.manifest.partition == request.carve
        else { throw PilotRefusal.productMismatch }
        let package = logs.appendingPathComponent("prepared-v1")

        // The owner's intake plan: the same run, both partitions, both executors and a private authority root. It is
        // fixed before the build, so it names the Studio share's digest and leaves the carve's null (D-50).
        let plan = try VerifierFiles.require(metadata.appendingPathComponent("intake-plan.json"), limit: metadataLimit)
        guard let contract = try? JSONSerialization.jsonObject(with: plan) as? [String: Any],
              contract["api"] as? String == StudioIntake.api,
              let root = contract["authority_root"] as? String, let authority = VerifierFiles.canonical(root),
              authority.path != evidence.path, !authority.path.hasPrefix(evidence.path + "/"), !evidence.path.hasPrefix(authority.path + "/"),
              let executors = contract["executors"] as? [String: String], executors.count == 2,
              executors[request.carve.identifier] == request.worker.uuidString.lowercased(),
              executors[PartitionPlanner.residualIdentifier] == studio.installationID.uuidString.lowercased(),
              let named = contract["carved"] as? [String], named.sorted() == carved,
              let body = contract["request"] as? [String: Any], body["run_id"] as? String == request.run.uuidString.lowercased(),
              body["evidence_root"] as? String == evidence.path,
              let candidate = body["candidate"] as? [String: Any], candidate["tree"] as? String == request.candidateTree,
              let required = body["required"] as? [[String: Any]], required.count == 2,
              let residualDigest = try? request.residual.digest(),
              let carvedIndex = required.firstIndex(where: { $0["partition_id"] as? String == request.carve.identifier }),
              required[carvedIndex]["manifest_sha256"] is NSNull,
              let carvedGeneration = whole(required[carvedIndex]["generation"]),
              required.contains(where: { $0["partition_id"] as? String == PartitionPlanner.residualIdentifier
                  && $0["manifest_sha256"] as? String == residualDigest.sha256 })
        else { throw PilotRefusal.planMismatch }

        // The verifier's binding of its export to that plan, written after the reference: absent means the export is
        // not finished. Every field it lists is checked against the files read above, and nothing else may be in it.
        let bindingBytes = try VerifierFiles.require(logs.appendingPathComponent(bindingFile), limit: 65_536)
        guard let binding = try? JSONSerialization.jsonObject(with: bindingBytes) as? [String: Any],
              Set(binding.keys) == bindingKeys,
              binding["api"] as? String == StudioIntake.api, binding["kind"] as? String == "export-binding",
              binding["nonce"] as? String == challenge.nonce, binding["registration_sha256"] as? String == registered,
              binding["run_id"] as? String == request.run.uuidString.lowercased(),
              binding["plan_sha256"] as? String == ResultCollector.sha256(plan),
              binding["partition_id"] as? String == request.carve.identifier,
              whole(binding["generation"]) == carvedGeneration,
              binding["manifest_sha256"] as? String == digest.sha256,
              binding["reference"] as? String == "prepared-product-reference.json",
              binding["reference_sha256"] as? String == ResultCollector.sha256(referenceBytes)
        else { throw PilotRefusal.bindingMismatch }
        var filled = required, bound = body, boundContract = contract
        filled[carvedIndex]["manifest_sha256"] = digest.sha256
        bound["required"] = filled
        boundContract["request"] = bound
        guard let boundPlan = try? JSONSerialization.data(withJSONObject: boundContract) else { throw PilotRefusal.planMismatch }

        let manifest = reference.manifest
        return PilotVerifierRun(logs: logs, metadata: metadata, evidenceRoot: evidence, authority: authority,
            registration: registration, registrationSHA256: registered, challenge: challenge, plan: plan, boundPlan: boundPlan,
            product: TrustedProduct(root: package, manifestDigest: digest, provenanceDigest: reference.provenanceDigest),
            productRequest: ProductRequest(manifestDigest: digest, candidateTree: manifest.candidateTree, plan: manifest.plan,
                configuration: manifest.configuration, partition: manifest.partition, environment: manifest.environment),
            remoteEvidence: remote, selection: selection, carvedSuites: carved)
    }
}

// MARK: - The Studio's share, as the verifier handed it back

/// `intake-residual.json` and the two files it names. Read only once it was linked into place.
struct PilotHandBack {
    struct Document: Decodable {
        struct Candidate: Decodable { let commit: String; let tree: String }
        struct Executor: Decodable { let machine: String; let process: Int32 }
        let api: String
        let kind: String
        let nonce: String
        let registration_sha256: String
        let run_id: String
        let partition_id: String
        let generation: UInt64
        let manifest_sha256: String
        let plan: String
        let configuration: String
        let candidate: Candidate
        let skipped_suites: [String]
        let executor: Executor
        let stream: String
        let stream_sha256: String
        let log: String
        let log_sha256: String
        let outcome: String
    }
    static let filename = "intake-residual.json"
    static let stream = "intake-residual.sbxr"
    static let log = "intake-residual.log"
    static let logLimit = 256 * 1024
    static let streamLimit = 4 * 1024 * 1024 * 1024

    let document: Document
    let streamURL: URL
    let logBytes: Data

    /// nil while the verifier has not finished publishing. Every field is checked against the run the request and
    /// the verifier's registration name, and both digests against the bytes on disk.
    static func read(_ request: PilotRequest, _ run: PilotVerifierRun, generation: UInt64) throws -> PilotHandBack? {
        let logs = run.logs
        guard let bytes = try VerifierFiles.read(logs.appendingPathComponent(filename), limit: 65_536) else { return nil }
        guard let document = try? JSONDecoder().decode(Document.self, from: bytes),
              let residualDigest = try? request.residual.digest() else { throw PilotRefusal.residualMismatch }
        guard document.api == StudioIntake.api, document.kind == "studio-residual",
              document.nonce == run.challenge.nonce, document.registration_sha256 == run.registrationSHA256,
              document.run_id == request.run.uuidString.lowercased(), document.partition_id == PartitionPlanner.residualIdentifier,
              document.generation == generation, document.manifest_sha256 == residualDigest.sha256,
              document.plan == request.plan, document.configuration == request.configuration,
              document.candidate.commit == request.candidateCommit, document.candidate.tree == request.candidateTree,
              document.skipped_suites == run.carvedSuites,
              document.executor.machine == run.registration.owner.machine_id.uuidString.lowercased(),
              document.executor.process == run.registration.owner.pid,
              document.stream == stream, document.log == log,
              ["passed", "failed", "inconclusive"].contains(document.outcome) else { throw PilotRefusal.residualMismatch }
        // Both files exist before the document is linked; one missing now is a partial hand-back.
        let streamURL = logs.appendingPathComponent(stream)
        guard let logBytes = try VerifierFiles.read(logs.appendingPathComponent(log), limit: logLimit),
              let streamDigest = try digest(streamURL),
              ResultCollector.sha256(logBytes) == document.log_sha256, streamDigest == document.stream_sha256
        else { throw PilotRefusal.residualMismatch }
        return PilotHandBack(document: document, streamURL: streamURL, logBytes: logBytes)
    }

    /// The SHA-256 of a regular file read without a link, streamed in blocks; nil when absent.
    private static func digest(_ url: URL) throws -> String? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw PilotRefusal.residualMismatch }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size > 0, info.st_size <= streamLimit else { throw PilotRefusal.residualMismatch }
        var hasher = SHA256()
        while let block = try handle.read(upToCount: 1_048_576), !block.isEmpty { hasher.update(data: block) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The Studio's share as the verifier ran it, entered under the same run as a local attempt that is already
    /// over. Nothing runs here. The verifier's stage verdict is applied to its expected tests; those claimed
    /// counts are echoed by the verifier and never used by it, since it reads the raw result itself.
    /// `boot` is the verifier's boot session from its registration.
    func record(in run: UnitRun, job: UnitJob, request: PilotRequest, boot session: String) throws -> StudioResidual {
        let studio = job.gate.verifier
        let manifest = request.residual
        guard let boot = UUID(uuidString: session) else { throw PilotRefusal.residualMismatch }
        let owner = QualifiedProcessIdentity(machine: studio, bootGeneration: boot, processID: document.executor.process, startNanoseconds: 0)
        let planned = PlannedPartition(manifest: manifest, digest: try manifest.digest())
        let target = WorkerTarget(machine: studio, state: .ready, capabilities: Self.capabilities(manifest.environment),
                                  owner: owner, location: .local, remoteEvidence: nil)
        let dispatcher = run.dispatcher
        dispatcher.contact(studio)
        guard case .success(let placed) = dispatcher.dispatch(planned, to: target, via: VerifierResidualEndpoint()),
              placed.assignment.identity.generation == document.generation else { throw PilotRefusal.residualMismatch }
        let id = placed.assignment.identity
        try dispatcher.observe(.admission(PartitionAdmission(state: .admitted, ticket: UUID(), order: 1)), attempt: id, from: owner).get()
        try dispatcher.observe(.started, attempt: id, from: owner).get()
        let tests: [ResultTest]
        let parse: ResultParseState
        switch document.outcome {
        case "passed": parse = .parsed; tests = run.residual.expectedTests.map { ResultTest(identity: $0, outcome: .passed) }
        case "failed": parse = .parsed; tests = run.residual.expectedTests.map { ResultTest(identity: $0, outcome: .failed) }
        default: parse = .unparseable; tests = []
        }
        let receipt = ResultReceipt(attempt: id, owner: owner, manifestDigest: planned.manifestDigest, candidateTree: manifest.candidateTree,
            plan: manifest.plan, configuration: manifest.configuration, environment: manifest.environment, parseState: parse,
            bundlePaths: manifest.partition.bundlePaths, tests: tests)
        guard case .success = dispatcher.collect(receipt) else { throw PilotRefusal.residualMismatch }
        try dispatcher.observe(.cleanup(confirmed: true), attempt: id, from: owner).get()
        return StudioResidual(receipt: receipt, stream: streamURL, digest: try ArtifactDigest(sha256: document.stream_sha256), log: logBytes)
    }
    /// The verifier already ran this share on this Studio, so its placement can only describe that run.
    static func capabilities(_ environment: ArtifactEnvironment) -> WorkerCapabilities {
        let simulators = environment.runtimeIdentifier.map {
            [SimulatorCapability(runtimeIdentifier: $0, runtimeBuild: environment.runtimeBuild ?? "", modelIdentifiers: environment.modelIdentifier.map { [$0] } ?? [])]
        } ?? []
        return WorkerCapabilities(architecture: environment.architecture, operatingSystemVersion: "", operatingSystemBuild: "",
            xcodeVersion: environment.xcodeVersion, xcodeBuild: environment.xcodeBuild, simulators: simulators,
            verifierVersion: environment.verifierVersion, protocolVersion: ProtocolVersion(major: environment.protocolMajor, minor: 0),
            availableStorageBytes: 0, capacities: [ResourceCapacity(poolKind: "simulator", count: 1)], allowedWorkKinds: [.simulatorUnit])
    }
}

/// The route for the Studio's share. The verifier ran it before this attempt was entered: nothing is journaled
/// for a Worker and nothing is delivered.
final class VerifierResidualEndpoint: PartitionEndpoint {
    func journal(_ assignment: AttemptAssignment) throws {}
    func deliver(_ assignment: AttemptAssignment, partition: PlannedPartition, location: ArtifactExecutionLocation) throws {
        guard location == .local else { throw DispatchRefusal.deliveryFailed }
    }
}

// MARK: - The caller

/// Polls the owner's request and carries it. One request at a time; an outcome is written once per exact request,
/// so the same file is never carried twice and a changed one is a new request.
final class PilotRunner: @unchecked Sendable {
    let host: ControlServiceHost
    let live: LiveLink
    let policy: any RemoteOptInSource
    let directory: URL
    private let clock: any PresentationClock
    private let pause: @Sendable () async -> Void
    private let scripts: URL
    private let aggregator: (any GateAggregating)?
    private let unpack: (@Sendable (URL, URL, String) throws -> Void)?
    private let verifierAlive: @Sendable (Int32) -> Bool
    private let sender = ArtifactSender()

    /// `directory` is the S-98 private directory unless a test names another. `aggregator` and `unpack` replace
    /// the pinned verifier scripts in tests only.
    init(host: ControlServiceHost, live: LiveLink, policy: any RemoteOptInSource = ShippedOptInSource(),
         directory: URL? = nil, clock: any PresentationClock = SystemPresentationClock(),
         pause: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(1)) },
         scripts: URL = ObservationConfig.defaultAdapter.deletingLastPathComponent(),
         aggregator: (any GateAggregating)? = nil, unpack: (@Sendable (URL, URL, String) throws -> Void)? = nil,
         verifierAlive: @escaping @Sendable (Int32) -> Bool = { kill($0, 0) == 0 }) {
        self.host = host; self.live = live; self.policy = policy
        self.directory = directory ?? ShippedOptInSource().directory
        self.clock = clock; self.pause = pause; self.scripts = scripts
        self.aggregator = aggregator; self.unpack = unpack; self.verifierAlive = verifierAlive
    }

    /// Runs until cancelled: each pass looks for a request that has no outcome yet.
    func watch(every interval: Duration = .seconds(5)) async {
        while !Task.isCancelled {
            _ = await poll()
            try? await Task.sleep(for: interval)
        }
    }

    /// One pass. nil when there is no request, it already has its outcome, or the pass was cancelled.
    func poll() async -> PilotOutcome? {
        let data: Data
        do {
            guard let read = try OwnerOnlyFiles.read(directory, PilotRequest.filename, limit: PilotRequest.limit) else { return nil }
            data = read
        } catch {
            // Said once, until the file is fixed or replaced.
            if earlier()?.request == Self.unreadable { return nil }
            return record(.refused(.requestUnreadable, request: Self.unreadable))
        }
        let digest = ResultCollector.sha256(data)
        if earlier()?.request == digest { return nil }
        guard let outcome = await carry(data, digest: digest) else { return nil }
        return record(outcome)
    }

    private static let unreadable = "unreadable"
    private func earlier() -> PilotOutcome? {
        guard let data = try? OwnerOnlyFiles.read(directory, PilotOutcome.filename, limit: 1_048_576) else { return nil }
        return try? JSONDecoder().decode(PilotOutcome.self, from: data)
    }

    @discardableResult private func record(_ outcome: PilotOutcome) -> PilotOutcome {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let bytes = try? encoder.encode(outcome) {
            do { try OwnerOnlyFiles.write(bytes, to: directory, PilotOutcome.filename) }
            catch { fputs("Pilot result file could not be written\n", stderr) }
        }
        return outcome
    }

    /// The grant read again now: it must name exactly this repository, Worker and candidate.
    func grant(_ request: PilotRequest) -> PilotRefusal? { Self.grant(request, policy: policy) }
    static func grant(_ request: PilotRequest, policy: any RemoteOptInSource) -> PilotRefusal? {
        guard let inputs = try? policy.inputs(), let pilot = inputs.pilot, pilot.repositoryKey == request.repositoryKey else { return .notGranted }
        guard pilot.worker == request.worker else { return .otherWorker }
        guard pilot.candidateTree == request.candidateTree else { return .otherCandidate }
        return nil
    }
    private var now: Int64 { Int64(clock.now().timeIntervalSince1970) }
    /// This run's attempt journal, private beside the request. Present means something was assigned.
    private func journal(_ request: PilotRequest) -> FileJournalStore {
        FileJournalStore(file: directory.appendingPathComponent("attempts-\(request.run.uuidString.lowercased()).jsonl"))
    }

    private func carry(_ data: Data, digest: String) async -> PilotOutcome? {
        guard let request = try? JSONDecoder().decode(PilotRequest.self, from: data), request.api == PilotRequest.api,
              [40, 64].contains(request.candidateTree.utf8.count), request.candidateTree.allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
              !request.candidateCommit.isEmpty, request.workerOwner.machine.installationID == request.worker,
              // The Worker's simulator place and admission source are its own, in the form an admission binding takes.
              request.resource.machine.installationID == request.worker, request.resource.poolKind == "simulator",
              UUID(uuidString: request.resource.localResourceID)?.uuidString == request.resource.localResourceID,
              request.admissionSource.machine.installationID == request.worker
        else { return .refused(.requestInvalid, request: digest) }
        if let refusal = grant(request) { return .refused(refusal, request: digest, request) }
        guard let controller = live.currentController else { return .refused(.linkNotListening, request: digest, request) }
        let store = journal(request)
        let journal = AttemptJournal(store: store)
        switch Result(catching: { try store.read() }) {
        case .success(let stored?) where !stored.isEmpty:
            return await recover(request, journal: journal, controller: controller, digest: digest)
        case .failure: return .refused(.recoveryRefused, request: digest, request)
        default: break
        }
        guard now < request.deadline else { return .refused(.expired, request: digest, request) }
        let verifier: PilotVerifierRun
        do { verifier = try PilotVerifierRun.read(request, studio: controller.machine, controller: controller) }
        catch { return .refused(error as? PilotRefusal ?? .verifierUnreadable, request: digest, request) }
        do {
            return try await dispatch(request, verifier, journal: journal, controller: controller, digest: digest)
        } catch is CancellationError {
            return nil
        } catch let refused as PilotDispatchRefusal {
            var outcome = PilotOutcome.refused(refused.reason, request: digest, request)
            outcome.issues = [refused.detail]
            return outcome
        } catch {
            return .refused(error as? PilotRefusal ?? .dispatchRefused, request: digest, request)
        }
    }

    private func unitJob(_ request: PilotRequest, _ verifier: PilotVerifierRun, package: PairedPackage, journal: AttemptJournal,
                     controller: ControllerIdentity) -> UnitJob {
        let gate = GateDescription(run: RunIdentity(controller: controller, runID: request.run), repositoryKey: request.repositoryKey,
            candidateCommit: request.candidateCommit, candidateTree: request.candidateTree, plan: request.plan,
            configurations: [request.configuration], bundlePathsByName: request.bundlePathsByName,
            verifier: controller.machine, evidenceRoot: verifier.evidenceRoot)
        return UnitJob(gate: gate, universe: request.universe, carve: request.carve, package: package, owner: request.workerOwner,
            resource: request.resource, admissionSource: request.admissionSource, journal: journal)
    }

    /// Waits for `ready`, rechecking the grant and the deadline on every pass. A revoked grant or an expiry ends it.
    private func wait<T>(_ request: PilotRequest, until ready: () throws -> T?) async throws -> T {
        while true {
            try Task.checkCancellation()
            if grant(request) != nil { throw PilotRefusal.revoked }
            guard now < request.deadline else { throw PilotRefusal.expired }
            if let value = try ready() { return value }
            await pause()
        }
    }

    private func dispatch(_ request: PilotRequest, _ verifier: PilotVerifierRun, journal: AttemptJournal,
                          controller: ControllerIdentity, digest: String) async throws -> PilotOutcome {
        let worker = MachineIdentity(installationID: request.worker)
        // The Worker's own report says what it is; the product is checked against that before it is offered.
        let capabilities = try await wait(request) { live.readiness(of: worker).capabilities }
        let plan: ProductPlan
        switch sender.prepare(verifier.product, request: verifier.productRequest, capabilities: capabilities) {
        case .success(let value): plan = value
        case .failure(let refusal): throw PilotDispatchRefusal(reason: .productRefused, detail: refusal.detail)
        }
        live.setPreparedProduct(plan)
        _ = try await wait(request) { () -> Bool? in
            live.isPrepared(plan.manifestDigest) && live.readiness(of: worker).state.acceptsNewWork ? true : nil
        }
        let package: PairedPackage
        do {
            package = try sender.package(verifier.product, request: verifier.productRequest, capabilities: capabilities,
                                         evidence: verifier.remoteEvidence)
        } catch {
            throw PilotDispatchRefusal(reason: .productRefused, detail: (error as? ProductRefusal)?.detail ?? String(describing: error))
        }
        let job = unitJob(request, verifier, package: package, journal: journal, controller: controller)
        let run: UnitRun
        do { run = try await host.dispatchUnit(job) } catch {
            throw PilotDispatchRefusal(detail: String(describing: error))
        }

        // From here something was carried: any end short of a return is incomplete, never a success.
        func incomplete(_ reason: PilotRefusal) -> PilotOutcome {
            if reason == .revoked {
                _ = run.dispatcher.setAdmission(.draining)
                try? FileManager.default.createDirectory(at: verifier.authority, withIntermediateDirectories: false)
                try? Data(#"{"current":false}"#.utf8).write(to: verifier.authority.appendingPathComponent("current.json"), options: .atomic)
            }
            return .refused(reason, request: digest, request, carried: true)
        }
        // However the owner is done with the run, short of a stop kept for recovery, its link lets the unit go (B-34).
        func carried() async throws -> PilotOutcome {
            do {
                _ = try await wait(request) { () -> Bool? in
                    if !run.collector.received.isEmpty { return true }
                    // An attempt that ended without evidence will never deliver any. One whose receipt was collected
                    // ended with evidence that the intake hands to the collector just after the collection (B-59).
                    let attempt = run.dispatcher.snapshot().attempts.first { $0.assignment.identity == run.assignment.identity }
                    if attempt?.isActive == false, run.dispatcher.receipt(for: run.assignment.identity) == nil {
                        throw PilotRefusal.evidenceAbsent
                    }
                    return nil
                }
                let generation = (run.dispatcher.snapshot().attempts.filter {
                    $0.assignment.identity.partitionID == PartitionPlanner.residualIdentifier
                }.map(\.assignment.identity.generation).max() ?? 0) + 1
                let handBack = try await wait(request) { try PilotHandBack.read(request, verifier, generation: generation) }
                let residual = try handBack.record(in: run, job: job, request: request, boot: verifier.registration.owner.boot_session_id)
                let intake = studioIntake(request, verifier)
                guard now < request.deadline else { throw PilotRefusal.expired }
                let evidence = await host.returnUnit(run, job: job, residual: residual, to: intake, scripts: scripts,
                                                     aggregator: aggregator, unpack: unpack)
                let state: PilotOutcome.State = evidence.verdict == .complete && evidence.handoff == .returned ? .returned
                    : evidence.verdict == .failed && evidence.handoff != .failed ? .failed : .incomplete
                return PilotOutcome(state: state, reason: nil, request: digest, run: request.run.uuidString.lowercased(),
                                    candidateTree: request.candidateTree, verdict: evidence.verdict.name, handoff: evidence.handoff.rawValue,
                                    issues: evidence.issues.map(\.code), recovery: nil)
            } catch let reason as PilotRefusal {
                return incomplete(reason)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // The dispatcher refused to enter the Studio's share as handed back.
                return incomplete(.residualMismatch)
            }
        }
        let outcome = try await carried()
        await host.endUnit(run)
        return outcome
    }

    /// The verifier's challenge, with a check of the run that holds until the hand-back is published.
    private func studioIntake(_ request: PilotRequest, _ verifier: PilotVerifierRun) -> StudioIntake {
        let pid = verifier.registration.owner.pid, alive = verifierAlive, deadline = request.deadline, clock = clock
        let stillGranted: @Sendable () -> Bool = { [policy] in
            guard let pilot = try? policy.inputs().pilot else { return false }
            return pilot.repositoryKey == request.repositoryKey && pilot.worker == request.worker && pilot.candidateTree == request.candidateTree
        }
        return StudioIntake(logs: verifier.logs, authority: verifier.authority, owner: verifier.registration.owner,
            registrationSHA256: verifier.registrationSHA256, nonce: verifier.challenge.nonce, plan: verifier.boundPlan,
            isCurrent: { identity, commit, tree, worker in
                identity.runID == request.run && commit == request.candidateCommit && tree == request.candidateTree
                    && worker.installationID == request.worker && stillGranted() && alive(pid)
                    && Int64(clock.now().timeIntervalSince1970) < deadline
            })
    }

    /// A restart with this request's journal on disk. The journal is the only record of what was assigned, so it
    /// is read through `recoverUnit` and held there; nothing is dispatched again from here.
    private func recover(_ request: PilotRequest, journal: AttemptJournal, controller: ControllerIdentity, digest: String) async -> PilotOutcome {
        do {
            let verifier = try PilotVerifierRun.read(request, studio: controller.machine, controller: nil)
            // The same bytes as before: the package is rebuilt from the product, not from the Worker's report.
            let capabilities = PilotHandBack.capabilities(verifier.productRequest.environment)
            let package = try sender.package(verifier.product, request: verifier.productRequest, capabilities: capabilities,
                                             evidence: verifier.remoteEvidence)
            let job = unitJob(request, verifier, package: package, journal: journal, controller: controller)
            let summary = try await host.recoverUnit(job)
            return PilotOutcome(state: .recovered, reason: nil, request: digest, run: request.run.uuidString.lowercased(),
                                candidateTree: request.candidateTree, verdict: nil, handoff: nil, issues: [], recovery: summary)
        } catch {
            return .refused(error as? PilotRefusal ?? .recoveryRefused, request: digest, request)
        }
    }
}
