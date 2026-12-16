import Darwin
import Foundation
import SignalboxCore

// The owner's preparation of one pilot candidate for both Macs (S-109, D-50).
//
// The Studio owner describes one candidate: the queue's clean checkout of it, the plan's one configuration, every
// expected test, the whole suites to carve for the paired Worker, and that Worker's identities as recorded at
// pairing. Preparation runs in two steps, because the product's fingerprint exists only after the verifier builds it:
//   - `stage`, before the build, writes the files the verifier locks at its start: the intake plan (the exported
//     partition's digest left null), the run metadata naming it, and the export declaration with no signatures. It
//     derives the run, the carve, the Studio's remainder and the deadline itself; the owner types none of them.
//   - `publish`, after the verifier has exported and bound its product, reads that run back with the service's own
//     reader (`PilotVerifierRun.read`), and only if it passes writes the owner request S-108 carries and the one
//     Worker permission (signalbox-worker S-45) the owner installs on the paired Mac for that exact product.
//
// What it proves: the files it wrote describe one granted, clean candidate, and the request names a run the
// verifier bound. It builds nothing, contacts no peer, installs nothing on the Worker, writes no grant, evidence or
// acceptance and never decides a gate. Only the Studio owner runs it, on the owner's private directories; no viewer
// or Worker route reaches it. What it prints names no path, credential or grant.

// MARK: - The owner's candidate

/// Everything the owner chooses for one run. Everything else is derived.
struct PilotCandidate: Codable, Equatable, Sendable {
    static let api = "signalbox-pilot-candidate-v1"
    static let filename = "candidate.json"
    /// Where the export puts the product, relative to the verifier's build products.
    struct Product: Codable, Equatable, Sendable {
        let roots: [String]
        let xctestrunPath: String
        let maximumBytes: UInt64
        let maximumEntries: Int
        let nativeProfile: String?
    }
    let api: String
    let repositoryKey: String
    /// The queue's checkout of the candidate: absolute, canonical, clean at exactly this commit and tree.
    let repository: String
    let candidateCommit: String
    let candidateTree: String
    let plan: String
    /// Must name exactly one.
    let configurations: [String]
    /// The verifier's bundle names to declared bundle paths.
    let bundlePathsByName: [String: String]
    /// Every expected test of the whole plan.
    let tests: [ResultTestIdentity]
    /// The whole `Bundle/Class` suites sent to the Worker.
    let carved: [String]
    let worker: UUID
    let workerOwner: QualifiedProcessIdentity
    let resource: ResourceIdentity
    /// The Worker's admission generation is not named: Control pins it from the attempt's first answered reply (B-17).
    let admissionSource: SourceIdentity
    let environment: ArtifactEnvironment
    let product: Product
    let evidenceRoot: String
    let authorityRoot: String
    /// How long the verifier waits for Control's hand-back (1 to 3,600 seconds).
    let waitSeconds: Int
    /// How long the request may be carried, from staging (60 seconds to 24 hours).
    let lifetimeSeconds: Int64
}

/// Why preparation stopped. Nothing was published; the code is all the report says.
enum PilotPreparationRefusal: Error, Equatable, Sendable {
    case usage, unsafeDirectory, candidateInvalid
    case duplicateTest, missingTest, overlappingTest, emptyShare, ambiguousConfiguration
    case changedTree, notGranted, identityUnavailable
    /// A request for this candidate is still waiting to be carried.
    case live
    /// The waiting request was already handed to the service; only revoking the grant stops it.
    case carrying
    case alreadyStaged, notStaged, stagedChanged, alreadyPublished, expired
    /// The service's own reader refused the verifier's run.
    case verifier(PilotRefusal)

    var code: String {
        switch self {
        case .verifier(let refusal): "verifier." + refusal.rawValue
        default: String(describing: self)
        }
    }
}

/// What the command prints: the outcome and counts, never a path, credential, identity or grant.
struct PilotPreparationReport: Codable, Equatable, Sendable {
    let action: String
    let outcome: String
    /// The first eight characters of the run.
    var run: String? = nil
    var candidateTree: String? = nil
    var carvedTests: Int? = nil
    var keptTests: Int? = nil
    var deadline: Int64? = nil
    /// Names of the files written, beside the directory the owner named.
    var files: [String] = []
    /// Earlier requests moved aside, their bytes kept.
    var retained: Int = 0
    var succeeded: Bool { outcome == "staged" || outcome == "published" }
    func printed() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data(#"{"outcome":"unprintable"}"#.utf8)
    }
}

// MARK: - What the stage leaves for the publish

/// Written last at staging; the publish reads it and checks every staged file is still exactly as written.
struct PilotStaging: Codable, Equatable, Sendable {
    static let api = "signalbox-pilot-staging-v1"
    static let filename = "pilot-staging.json"
    let api: String
    let run: UUID
    let controller: ControllerIdentity
    let candidate: PilotCandidate
    let carve: ArtifactPartition
    let residual: ArtifactManifest
    let deadline: Int64
    /// SHA-256 of each staged file, by name.
    let files: [String: String]
}

/// The Worker's own permission request (signalbox-worker S-45, `--service permit`), for this run's bound product only.
struct WorkerUnitPermission: Codable, Equatable, Sendable {
    static let api = "signalbox-worker-unit-permission-v1"
    let api: String
    let grant: UUID
    let installation: UUID
    let kind: String
    let manifestDigest: String
    let envelope: RunEnvelope
    let notAfter: String
}

// MARK: - The candidate's checkout

struct CheckoutState: Equatable, Sendable {
    let toplevel: String
    let commit: String
    let tree: String
    let clean: Bool
}
protocol CandidateCheckout: Sendable {
    func state(of repository: String) throws -> CheckoutState
}
/// Git, read-only: no fetch, no index refresh written back.
struct GitCheckout: CandidateCheckout {
    var git = GitCheckout.locate()

    /// The developer directory's own git. `/usr/bin/git` is the xcrun shim: with a cold lookup cache it asks
    /// xcodebuild to find git, which failed inside the CI runner's test host (exit 72, "unable to find utility").
    /// Order: `DEVELOPER_DIR`, the `xcode-select` choice, the default Xcode, the command line tools, then the shim.
    static func locate(environment: [String: String] = ProcessInfo.processInfo.environment,
                       selected: String? = try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"),
                       isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> URL {
        let roots = [environment["DEVELOPER_DIR"], selected, "/Applications/Xcode.app/Contents/Developer",
                     "/Library/Developer/CommandLineTools"].compactMap { $0 }.filter { !$0.isEmpty }
        for root in roots {
            let candidate = URL(fileURLWithPath: root).appendingPathComponent("usr/bin/git").path
            if isExecutable(candidate) { return URL(fileURLWithPath: candidate) }
        }
        return URL(fileURLWithPath: "/usr/bin/git")
    }
    func state(of repository: String) throws -> CheckoutState {
        func run(_ arguments: String...) throws -> String {
            let process = Process()
            process.executableURL = git
            process.arguments = ["-C", repository] + arguments
            var environment = ProcessInfo.processInfo.environment
            environment["LC_ALL"] = "C"; environment["GIT_OPTIONAL_LOCKS"] = "0"
            process.environment = environment
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw PilotPreparationRefusal.changedTree }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return CheckoutState(toplevel: try run("rev-parse", "--show-toplevel"), commit: try run("rev-parse", "--verify", "HEAD"),
                             tree: try run("rev-parse", "--verify", "HEAD^{tree}"),
                             clean: try run("status", "--porcelain", "--untracked-files=all").isEmpty)
    }
}

// MARK: - Preparation

struct PilotPreparation: Sendable {
    static let planFile = "intake-plan.json"
    static let metadataFile = "run-metadata.json"
    static let declarationFile = "export-declaration.json"
    static let permissionFile = "worker-permission.json"
    static let retainedDirectory = "retained"
    /// The one carved partition's name. The Studio's share is `PartitionPlanner.residualIdentifier`.
    static let carveIdentifier = "unit-remote"
    static let maximumLifetime: Int64 = 86_400
    static let selector = try! NSRegularExpression(pattern: "^[A-Za-z_][A-Za-z0-9_]*/[A-Za-z_][A-Za-z0-9_]*$")

    /// The S-98 private directory the service reads its request from.
    var pilot: URL = ShippedOptInSource().directory
    var policy: any RemoteOptInSource = ShippedOptInSource()
    /// The service's own identifier record: its controller identity is what the verifier's run must name.
    var identity: any LinkIdentityRecordStore = FileLinkIdentityRecordStore(url: FileLinkIdentityRecordStore.applicationSupport)
    var checkout: any CandidateCheckout = GitCheckout()
    var clock: any PresentationClock = SystemPresentationClock()
    var boot: @Sendable () -> String? = PilotPreparation.bootSession
    var makeID: @Sendable () -> UUID = { UUID() }

    static func bootSession() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private var now: Int64 { Int64(clock.now().timeIntervalSince1970) }

    // MARK: Stage

    /// Before the build. Reads `candidate.json` from the owner's private metadata directory and writes, once each,
    /// the plan, the run metadata, the export declaration and the staging record beside it.
    func stage(_ metadata: URL) throws -> PilotPreparationReport {
        let pilot = try privateDirectory(self.pilot).real
        let metadata = try privateDirectory(metadata).real
        guard let bytes = try owned(metadata, PilotCandidate.filename, limit: PilotRequest.limit),
              let candidate = try? JSONDecoder().decode(PilotCandidate.self, from: bytes), candidate.api == PilotCandidate.api
        else { throw PilotPreparationRefusal.candidateInvalid }
        let selection = try Self.validate(candidate)
        try confirm(candidate)
        let controller = try currentController()
        guard let boot = boot(), !boot.isEmpty else { throw PilotPreparationRefusal.identityUnavailable }
        for name in [Self.planFile, Self.metadataFile, Self.declarationFile, PilotStaging.filename] {
            guard try owned(metadata, name, limit: PilotRequest.limit) == nil else { throw PilotPreparationRefusal.alreadyStaged }
        }
        let retained = try settle(candidate.candidateTree, in: pilot)

        let run = makeID()
        let deadline = now + candidate.lifetimeSeconds
        let carved = selection.carved[0], kept = selection.residual!
        let residual = Self.residualManifest(candidate, kept.partition)
        let plan = try Self.plan(candidate, run: RunIdentity(controller: controller, runID: run), carved: carved, kept: kept, residual: residual)
        let envelope = RunEnvelope(identity: RunIdentity(controller: controller, runID: run), repository: RepositoryIdentity(key: candidate.repositoryKey),
            candidateCommit: candidate.candidateCommit, candidateTree: candidate.candidateTree, plan: candidate.plan,
            configuration: candidate.configurations[0], partitionID: carved.partition.identifier)
        let record: [String: Any] = ["schema_version": 1, "repository_path": candidate.repository,
            "machine_id": controller.machine.installationID.uuidString.lowercased(), "boot_session_id": boot,
            "envelope": try Self.object(envelope), "intake_sha256": ResultCollector.sha256(plan)]
        let runMetadata = try Self.json(record)
        let declaration = try Self.json([
            "version": 1, "candidateTree": candidate.candidateTree, "plan": candidate.plan, "configuration": candidate.configurations[0],
            "environment": try Self.object(candidate.environment), "partition": try Self.object(carved.partition),
            "roots": candidate.product.roots, "requiredPaths": carved.partition.bundlePaths, "xctestrunPath": candidate.product.xctestrunPath,
            "maximumBytes": candidate.product.maximumBytes, "maximumEntries": candidate.product.maximumEntries,
            // The verifier fills these from its own build (D-50); an intake run's declaration names none.
            "signatures": [String: String](), "nativeProfile": candidate.product.nativeProfile.map { $0 as Any } ?? NSNull(),
        ])
        let staged = [Self.planFile: plan, Self.metadataFile: runMetadata, Self.declarationFile: declaration]
        let staging = PilotStaging(api: PilotStaging.api, run: run, controller: controller, candidate: candidate, carve: carved.partition,
                                   residual: residual, deadline: deadline, files: staged.mapValues(ResultCollector.sha256))
        for name in staged.keys.sorted() { try Self.create(staged[name]!, in: metadata, name) }
        try Self.create(try JSONEncoder.sorted.encode(staging), in: metadata, PilotStaging.filename)
        return PilotPreparationReport(action: "stage", outcome: "staged", run: String(run.uuidString.lowercased().prefix(8)),
            candidateTree: candidate.candidateTree, carvedTests: carved.expectedTests.count, keptTests: kept.expectedTests.count,
            deadline: deadline, files: staged.keys.sorted() + [PilotStaging.filename], retained: retained)
    }

    // MARK: Publish

    /// After the export. Binds the staged run to the verifier's published files with the service's own reader, then
    /// writes the Worker's permission beside the staged files and the request into the pilot directory.
    func publish(_ metadata: URL, logs: String) throws -> PilotPreparationReport {
        let pilot = try privateDirectory(self.pilot).real
        let (metadata, named) = try privateDirectory(metadata)
        // The verifier registers its log directory by its physical path, so the request names that one.
        let logs = Self.physical(logs)?.canonical.path ?? logs
        guard let bytes = try owned(metadata, PilotStaging.filename, limit: PilotRequest.limit) else { throw PilotPreparationRefusal.notStaged }
        guard let staging = try? JSONDecoder().decode(PilotStaging.self, from: bytes), staging.api == PilotStaging.api,
              Set(staging.files.keys) == [Self.planFile, Self.metadataFile, Self.declarationFile] else { throw PilotPreparationRefusal.stagedChanged }
        for (name, digest) in staging.files {
            guard let file = try owned(metadata, name, limit: PilotVerifierRun.metadataLimit), ResultCollector.sha256(file) == digest
            else { throw PilotPreparationRefusal.stagedChanged }
        }
        let candidate = staging.candidate
        guard now < staging.deadline else { throw PilotPreparationRefusal.expired }
        try confirm(candidate)
        let controller = try currentController()
        guard try owned(metadata, Self.permissionFile, limit: 65_536) == nil else { throw PilotPreparationRefusal.alreadyPublished }

        let request = PilotRequest(api: PilotRequest.api, run: staging.run, repositoryKey: candidate.repositoryKey,
            candidateCommit: candidate.candidateCommit, candidateTree: candidate.candidateTree, worker: candidate.worker, plan: candidate.plan,
            configuration: candidate.configurations[0], bundlePathsByName: candidate.bundlePathsByName, universe: candidate.tests,
            carve: staging.carve, residual: staging.residual, workerOwner: candidate.workerOwner, resource: candidate.resource,
            admissionSource: candidate.admissionSource,
            verifierLogs: logs, verifierMetadata: named.path, evidenceRoot: candidate.evidenceRoot, deadline: staging.deadline)
        let verified: PilotVerifierRun
        do { verified = try PilotVerifierRun.read(request, studio: controller.machine, controller: controller) }
        catch { throw PilotPreparationRefusal.verifier(error as? PilotRefusal ?? .verifierUnreadable) }

        // The Worker's own permission, for this product and attempt only. It is never sent: the owner installs it.
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let permission = WorkerUnitPermission(api: WorkerUnitPermission.api, grant: makeID(), installation: candidate.worker,
            kind: WorkKind.simulatorUnit.rawValue, manifestDigest: verified.productRequest.manifestDigest.sha256,
            envelope: RunEnvelope(identity: RunIdentity(controller: staging.controller, runID: staging.run),
                repository: RepositoryIdentity(key: candidate.repositoryKey), candidateCommit: candidate.candidateCommit,
                candidateTree: candidate.candidateTree, plan: candidate.plan, configuration: candidate.configurations[0],
                partitionID: staging.carve.identifier, attemptGeneration: 1),
            notAfter: formatter.string(from: Date(timeIntervalSince1970: TimeInterval(staging.deadline))))
        let retained = try settle(candidate.candidateTree, in: pilot)
        try Self.create(try JSONEncoder.sorted.encode(permission), in: metadata, Self.permissionFile)
        do { try OwnerOnlyFiles.write(try JSONEncoder.sorted.encode(request), to: pilot, PilotRequest.filename) }
        catch { throw PilotPreparationRefusal.unsafeDirectory }
        return PilotPreparationReport(action: "publish", outcome: "published", run: String(staging.run.uuidString.lowercased().prefix(8)),
            candidateTree: candidate.candidateTree, carvedTests: staging.residual.partition.excludedTestIdentifiers.count,
            keptTests: candidate.tests.count - staging.residual.partition.excludedTestIdentifiers.count, deadline: staging.deadline,
            files: [Self.permissionFile, PilotRequest.filename], retained: retained)
    }

    // MARK: Checks

    /// The candidate's own consistency: one configuration, an exact test plan, one nonempty carve and a Studio
    /// remainder that keeps a test in every bundle (the verifier's residual covers the whole plan).
    static func validate(_ candidate: PilotCandidate) throws -> PartitionSelection {
        guard candidate.configurations.count == 1 else { throw PilotPreparationRefusal.ambiguousConfiguration }
        func revision(_ value: String) -> Bool {
            [40, 64].contains(value.utf8.count) && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
        }
        func declared(_ path: String) -> Bool { ArtifactPathPolicy.isDeclaredRelativePath(path) }
        let worker = MachineIdentity(installationID: candidate.worker)
        let product = candidate.product
        guard !candidate.repositoryKey.isEmpty, !candidate.plan.isEmpty, !candidate.configurations[0].isEmpty,
              revision(candidate.candidateCommit), revision(candidate.candidateTree),
              VerifierFiles.canonical(candidate.repository) != nil,
              candidate.workerOwner.machine == worker, candidate.resource.machine == worker, candidate.resource.poolKind == "simulator",
              UUID(uuidString: candidate.resource.localResourceID)?.uuidString == candidate.resource.localResourceID,
              candidate.admissionSource.machine == worker, candidate.environment.protocolMajor == 1,
              !product.roots.isEmpty, product.roots.allSatisfy(declared), declared(product.xctestrunPath),
              product.maximumBytes > 0, product.maximumEntries > 0,
              (1...3_600).contains(candidate.waitSeconds), (60...maximumLifetime).contains(candidate.lifetimeSeconds),
              let evidence = VerifierFiles.canonical(candidate.evidenceRoot), let authority = VerifierFiles.canonical(candidate.authorityRoot),
              evidence.path != authority.path, !evidence.path.hasPrefix(authority.path + "/"), !authority.path.hasPrefix(evidence.path + "/"),
              !candidate.bundlePathsByName.isEmpty, candidate.bundlePathsByName.values.allSatisfy(declared),
              Set(candidate.bundlePathsByName.values).count == candidate.bundlePathsByName.count,
              !candidate.carved.isEmpty, candidate.carved.count <= 128, candidate.carved.reduce(0, { $0 + $1.count }) <= 8_192,
              candidate.carved.allSatisfy({ selector.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil })
        else { throw PilotPreparationRefusal.candidateInvalid }

        // The test plan: each test once, in one bundle the plan names, addressable by its suite.
        guard Set(candidate.carved).count == candidate.carved.count else { throw PilotPreparationRefusal.overlappingTest }
        guard Set(candidate.tests).count == candidate.tests.count else { throw PilotPreparationRefusal.duplicateTest }
        guard Set(candidate.tests.map(\.testIdentifier)).count == candidate.tests.count else { throw PilotPreparationRefusal.overlappingTest }
        let names = Dictionary(candidate.bundlePathsByName.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var suiteOf: [ResultTestIdentity: String] = [:], tested: Set<String> = []
        for test in candidate.tests {
            // The verifier's own names are Xcode's `test://` URLs, whose scheme leaves an empty component; only the
            // class and the test must be named, as `PilotVerifierRun.suites` and the intake's suite rule read them (B-18).
            let parts = test.testIdentifier.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count >= 2, !parts[parts.count - 2].isEmpty, !parts[parts.count - 1].isEmpty,
                  let name = names[test.bundlePath] else {
                throw PilotPreparationRefusal.missingTest
            }
            suiteOf[test] = name + "/" + parts[parts.count - 2]
            tested.insert(name)
        }
        // Every named bundle and every carved suite has a test to run.
        guard tested == Set(candidate.bundlePathsByName.keys),
              Set(candidate.carved).isSubset(of: Set(suiteOf.values)) else { throw PilotPreparationRefusal.missingTest }

        // The carve names whole suites, as the verifier's export and the Worker take it (B-19).
        let selected = PartitionPlanner.select(universe: candidate.tests, identifier: carveIdentifier, suites: candidate.carved,
                                               names: candidate.bundlePathsByName)
        let selection: PartitionSelection
        switch selected {
        case .success(let value): selection = value
        case .failure(.duplicateTest): throw PilotPreparationRefusal.duplicateTest
        case .failure(.overlappingTest): throw PilotPreparationRefusal.overlappingTest
        case .failure(.emptyCarve), .failure(.emptyUniverse): throw PilotPreparationRefusal.emptyShare
        case .failure: throw PilotPreparationRefusal.missingTest
        }
        guard let kept = selection.residual, selection.carved.count == 1,
              Set(kept.partition.bundlePaths) == Set(candidate.bundlePathsByName.values) else { throw PilotPreparationRefusal.emptyShare }
        return selection
    }

    /// The owner's grant names exactly this candidate and Worker, and the queue's checkout is clean at it.
    private func confirm(_ candidate: PilotCandidate) throws {
        guard let inputs = try? policy.inputs(), let pilot = inputs.pilot, pilot.repositoryKey == candidate.repositoryKey,
              pilot.worker == candidate.worker, pilot.candidateTree == candidate.candidateTree else { throw PilotPreparationRefusal.notGranted }
        // Git names the checkout by its physical path, as the verifier compares it (claude-config B-103).
        guard let state = try? checkout.state(of: candidate.repository),
              [candidate.repository, Self.physical(candidate.repository)?.real.path].contains(state.toplevel),
              state.commit == candidate.candidateCommit, state.tree == candidate.candidateTree, state.clean
        else { throw PilotPreparationRefusal.changedTree }
    }

    /// The running service's controller as its identifier record names it: each start raises the epoch, so a run
    /// staged before a restart no longer matches the listener and the service refuses it.
    private func currentController() throws -> ControllerIdentity {
        guard let record = try? identity.load() else { throw PilotPreparationRefusal.identityUnavailable }
        return ControllerIdentity(machine: MachineIdentity(installationID: record.installationID), instanceID: record.instanceID,
                                  epoch: record.startCounter)
    }

    /// One request at a time. A request still waiting for this same candidate is live and is never replaced. A
    /// waiting request for another candidate (a rebase) or past its deadline is stale: its outcome is recorded as
    /// revoked, so the service never carries it, unless the service already took it. Every earlier request and its
    /// outcome are kept, byte for byte, under `retained/`. Returns how many were kept.
    private func settle(_ tree: String, in pilot: URL) throws -> Int {
        guard let existing = try owned(pilot, PilotRequest.filename, limit: PilotRequest.limit) else { return 0 }
        let digest = ResultCollector.sha256(existing)
        var outcomeBytes = try? owned(pilot, PilotOutcome.filename, limit: 1_048_576)
        let finished = outcomeBytes.flatMap { try? JSONDecoder().decode(PilotOutcome.self, from: $0) }?.request == digest
        if !finished {
            let waiting = try? JSONDecoder().decode(PilotRequest.self, from: existing)
            if let waiting, waiting.candidateTree == tree, now < waiting.deadline { throw PilotPreparationRefusal.live }
            if let waiting, FileManager.default.fileExists(atPath: pilot.appendingPathComponent(Self.journal(waiting.run)).path) {
                throw PilotPreparationRefusal.carrying
            }
            let revoked = PilotOutcome(state: .refused, reason: .revoked, request: digest, run: waiting?.run.uuidString.lowercased(),
                                       candidateTree: waiting?.candidateTree, verdict: nil, handoff: nil, issues: [], recovery: nil)
            let bytes = try JSONEncoder.sorted.encode(revoked)
            do { try OwnerOnlyFiles.write(bytes, to: pilot, PilotOutcome.filename) } catch { throw PilotPreparationRefusal.unsafeDirectory }
            outcomeBytes = bytes
        }
        let kept = pilot.appendingPathComponent(Self.retainedDirectory)
        if mkdir(kept.path, 0o700) != 0 && errno != EEXIST { throw PilotPreparationRefusal.unsafeDirectory }
        _ = try privateDirectory(kept)
        try Self.keep(existing, in: kept, "request-\(digest).json")
        if let outcomeBytes { try Self.keep(outcomeBytes, in: kept, "result-\(digest).json") }
        return 1
    }

    /// The service's journal for a run, beside the request (`PilotRunner`): present means something was assigned.
    static func journal(_ run: UUID) -> String { "attempts-\(run.uuidString.lowercased()).jsonl" }

    // MARK: What is written

    /// The intake plan: the aggregate request Control will build for this run, without its results and without the
    /// carved partition's digest, which only the verifier's export can supply (D-50, claude-config S-116).
    static func plan(_ candidate: PilotCandidate, run: RunIdentity, carved: SelectedPartition, kept: SelectedPartition,
                     residual: ArtifactManifest) throws -> Data {
        let configuration = candidate.configurations[0]
        let gate = GateDescription(run: run, repositoryKey: candidate.repositoryKey, candidateCommit: candidate.candidateCommit,
            candidateTree: candidate.candidateTree, plan: candidate.plan, configurations: [configuration],
            bundlePathsByName: candidate.bundlePathsByName, verifier: run.controller.machine,
            evidenceRoot: URL(fileURLWithPath: candidate.evidenceRoot))
        // The export's manifest repeats these fields from the declaration; its entries, and so its digest, are unknown.
        let unexported = ArtifactManifest(candidateTree: candidate.candidateTree, plan: candidate.plan, configuration: configuration,
            environment: candidate.environment, xctestrunPath: candidate.product.xctestrunPath, requiredPaths: carved.partition.bundlePaths,
            entries: [], partition: carved.partition)
        let required = [
            RequiredResultPartition(manifest: unexported, manifestDigest: try unexported.digest(),
                currentAttempt: AttemptIdentity(run: run, partitionID: carved.partition.identifier, generation: 1), expectedTests: carved.expectedTests),
            RequiredResultPartition(manifest: residual, manifestDigest: try residual.digest(),
                currentAttempt: AttemptIdentity(run: run, partitionID: PartitionPlanner.residualIdentifier, generation: 1),
                expectedTests: kept.expectedTests),
        ]
        let collector = ResultCollector(gate: gate, required: required, aggregator: Unaggregated(), verifier: HeldReceipts(),
                                        requests: URL(fileURLWithPath: candidate.evidenceRoot).appendingPathComponent("requests"))
        let built = collector.request()
        guard built.issues.isEmpty, let data = built.data, var body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = body["required"] as? [[String: Any]],
              let suites = PilotVerifierRun.suites(carved.expectedTests, names: candidate.bundlePathsByName)
        else { throw PilotPreparationRefusal.candidateInvalid }
        body.removeValue(forKey: "results")
        body["required"] = entries.map { entry -> [String: Any] in
            var entry = entry
            if entry["partition_id"] as? String == carved.partition.identifier { entry["manifest_sha256"] = NSNull() }
            return entry
        }
        return try json([
            "api": StudioIntake.api, "request": body, "authority_root": candidate.authorityRoot, "carved": suites,
            "executors": [carved.partition.identifier: candidate.worker.uuidString.lowercased(),
                          PartitionPlanner.residualIdentifier: run.controller.machine.installationID.uuidString.lowercased()],
            "wait_seconds": candidate.waitSeconds,
        ])
    }

    /// The Studio's share, described: the verifier runs it in place and it is never transferred or inventoried. Core's
    /// manifest shape still declares the xctestrun as a file with a digest, so this one names the SHA-256 of the
    /// description line below, which no reader compares with any file.
    static func residualManifest(_ candidate: PilotCandidate, _ partition: ArtifactPartition) -> ArtifactManifest {
        let configuration = candidate.configurations[0], xctestrun = candidate.product.xctestrunPath
        let described = ArtifactDigest(content: Data("signalbox-pilot-residual-v1\n\(candidate.candidateTree)\n\(candidate.plan)\n\(configuration)\n\(xctestrun)\n".utf8))
        let entries = ([ArtifactEntry(path: xctestrun, kind: .file, digest: described, mode: 0o444)]
            + partition.bundlePaths.map { ArtifactEntry(path: $0, kind: .directory, mode: 0o555) }).sorted { $0.path < $1.path }
        return ArtifactManifest(candidateTree: candidate.candidateTree, plan: candidate.plan, configuration: configuration,
            environment: candidate.environment, xctestrunPath: xctestrun, requiredPaths: partition.bundlePaths, entries: entries,
            partition: partition)
    }

    private struct Unaggregated: GateAggregating {
        func report(request: URL, candidateTree: String, machine: UUID) throws -> Data { throw GateAggregationError.failed(2) }
    }

    static func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder.sorted.encode(value)) }
    static func json(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    // MARK: Private files

    /// A path's physical form (`real`, no link anywhere on it) and the same directory as Foundation names it
    /// (`canonical`, which abbreviates `/private/var` to `/var`), as the service's readers compare it.
    static func physical(_ path: String) -> (real: URL, canonical: URL)? {
        guard path.hasPrefix("/"), let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        let real = URL(fileURLWithPath: String(cString: resolved))
        guard let canonical = VerifierFiles.canonical(real.resolvingSymlinksInPath().path) else { return nil }
        return (real, canonical)
    }

    /// A directory the owner alone can read, named without a link (Foundation's own `/var` aside): mode 0700 or
    /// narrower, owned by this user, no extended ACL. Files are opened through its physical path.
    private func privateDirectory(_ url: URL) throws -> (real: URL, canonical: URL) {
        guard let found = Self.physical(url.path), [found.real.path, found.canonical.path].contains(url.path),
              let fd = try? OwnerOnlyFiles.directory(found.real) else { throw PilotPreparationRefusal.unsafeDirectory }
        close(fd)
        return found
    }
    private func owned(_ directory: URL, _ name: String, limit: Int) throws -> Data? {
        do { return try OwnerOnlyFiles.read(directory, name, limit: limit) }
        catch { throw PilotPreparationRefusal.unsafeDirectory }
    }

    /// Written whole and private, and never over an earlier file: linked into place from a fresh temporary.
    static func create(_ data: Data, in directory: URL, _ name: String) throws {
        guard let root = try? OwnerOnlyFiles.directory(directory) else { throw PilotPreparationRefusal.unsafeDirectory }
        defer { close(root) }
        let temporary = ".\(name).\(UUID().uuidString)"
        let fd = openat(root, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw PilotPreparationRefusal.unsafeDirectory }
        defer { unlinkat(root, temporary, 0) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do { try handle.write(contentsOf: data); try handle.synchronize() } catch { throw PilotPreparationRefusal.unsafeDirectory }
        guard linkat(root, temporary, root, name, 0) == 0 else {
            throw errno == EEXIST ? PilotPreparationRefusal.alreadyStaged : PilotPreparationRefusal.unsafeDirectory
        }
    }
    /// Kept once: a copy already kept under the same digest is the same bytes.
    private static func keep(_ data: Data, in directory: URL, _ name: String) throws {
        do { try create(data, in: directory, name) } catch PilotPreparationRefusal.alreadyStaged {}
    }
}

private extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

// MARK: - The owner entry point

/// `--pilot stage --metadata <dir>` before the build, `--pilot publish --metadata <dir> --logs <dir>` after the
/// verifier's export. The owner runs it on the Studio; the service and every viewer route have no way to call it.
/// Prints the report as JSON; exits 0 when done, 1 when refused, 2 on a malformed command.
enum PilotPreparationCommand {
    static func run(_ arguments: [String], preparation: PilotPreparation = PilotPreparation()) -> (status: Int32, report: PilotPreparationReport) {
        var options: [String: String] = [:]
        var rest = arguments.dropFirst()
        while let key = rest.first, ["--metadata", "--logs"].contains(key), rest.count >= 2, options[key] == nil {
            options[key] = rest.dropFirst().first
            rest = rest.dropFirst(2)
        }
        let action = arguments.first ?? ""
        func refused(_ refusal: PilotPreparationRefusal) -> (Int32, PilotPreparationReport) {
            (refusal == .usage ? 2 : 1, PilotPreparationReport(action: action, outcome: refusal.code))
        }
        guard rest.isEmpty, let metadata = options["--metadata"] else { return refused(.usage) }
        let directory = URL(fileURLWithPath: metadata)
        do {
            switch action {
            case "stage" where options["--logs"] == nil: return (0, try preparation.stage(directory))
            case "publish":
                guard let logs = options["--logs"] else { return refused(.usage) }
                return (0, try preparation.publish(directory, logs: logs))
            default: return refused(.usage)
            }
        } catch let refusal as PilotPreparationRefusal {
            return refused(refusal)
        } catch {
            return refused(.unsafeDirectory)
        }
    }

    static func main(_ arguments: [String]) -> Never {
        let result = run(arguments)
        FileHandle.standardOutput.write(result.report.printed() + Data("\n".utf8))
        exit(result.status)
    }
}
