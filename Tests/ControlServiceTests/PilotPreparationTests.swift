import Foundation
import ObjectiveC
import SignalboxCore
import Testing
@testable import SignalboxControl

// The owner's preparation of one pilot candidate (S-109). Every directory is a disposable private one under the
// temporary root; the checkout, identifier record and grant are the test's own. The verifier's side is files this
// test writes in the shapes claude-config's intake run publishes (`verification_fleet/intake.py`, S-110 and S-116):
// its registration and challenge from the staged metadata, the exported product, and the binding it links after
// the export. No test reads the live pilot directory, records file, checkout or verifier.

// MARK: - Helpers

private let commit = String(repeating: "b", count: 40)
private let tree = String(repeating: "a", count: 40)
private let rebased = String(repeating: "c", count: 40)
private let rebasedCommit = String(repeating: "d", count: 40)
private let studio = UUID(uuidString: "C0000001-0000-4000-8000-000000000001")!
private let instance = UUID(uuidString: "C0000001-0000-4000-8000-000000000002")!
private let worker = UUID(uuidString: "A0000001-0000-4000-8000-000000000001")!
private let boot = "B00715E5-5E55-4000-8000-000000000001"
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let carvedA = ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: "FixtureTests/CarvedTests/testA()")
private let carvedB = ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: "FixtureTests/CarvedTests/testB()")
private let kept = ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: "FixtureTests/KeptTests/testC()")

/// A directory under the temporary root with every link resolved, so the readers' no-link checks stay intact.
private func scratch(_ name: String, mode: Int = 0o700) throws -> URL {
    let parent = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
    defer { free(parent) }
    let url = URL(fileURLWithPath: String(cString: parent)).appendingPathComponent("sbx-s109-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: mode])
    return url
}
private func sha(_ data: Data) -> String { ResultCollector.sha256(data) }
private func json(_ url: URL) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
}
private func write(_ value: Any, _ url: URL) throws {
    try? FileManager.default.removeItem(at: url)
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

private final class Records: LinkIdentityRecordStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: LinkIdentityRecord?
    init(_ record: LinkIdentityRecord?) { stored = record }
    func load() throws -> LinkIdentityRecord? { lock.lock(); defer { lock.unlock() }; return stored }
    func save(_ record: LinkIdentityRecord) throws { lock.lock(); stored = record; lock.unlock() }
    func set(_ record: LinkIdentityRecord?) { lock.lock(); stored = record; lock.unlock() }
}
private final class Checkout: CandidateCheckout, @unchecked Sendable {
    private let lock = NSLock()
    private var current: CheckoutState?
    func set(_ state: CheckoutState?) { lock.lock(); current = state; lock.unlock() }
    func state(of repository: String) throws -> CheckoutState {
        lock.lock(); defer { lock.unlock() }
        guard let current else { throw PilotPreparationRefusal.changedTree }
        return current
    }
}

/// One Studio owner's directories and records, and the verifier's side of one run.
private final class Owner {
    let base: URL
    let fixture: PilotFixture
    let clock = SteppedClock(start)
    let records = Records(LinkIdentityRecord(installationID: studio, instanceID: instance, startCounter: 5))
    let checkout = Checkout()
    var metadata: URL
    var pilot: URL { fixture.source.directory }
    var repository: URL { base.appendingPathComponent("candidate") }
    var evidence: URL { base.appendingPathComponent("evidence") }
    var authority: URL { base.appendingPathComponent("authority") }
    var logs: URL { base.appendingPathComponent("logs") }
    var controller: ControllerIdentity { ControllerIdentity(machine: MachineIdentity(installationID: studio), instanceID: instance, epoch: 5) }
    let counter = Counter()

    init() throws {
        // Foundation's own canonical form (/var, not /private/var), as the service's readers compare paths.
        base = try scratch("owner").resolvingSymlinksInPath()
        fixture = try PilotFixture()
        metadata = base.appendingPathComponent("metadata")
        for url in [metadata, repository, evidence, authority, logs] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        checkout.set(CheckoutState(toplevel: repository.path, commit: commit, tree: tree, clean: true))
        try grant()
    }
    func remove() {
        try? TransferFixture.remove(logs.appendingPathComponent("prepared-v1"))
        try? FileManager.default.removeItem(at: base)
        fixture.remove()
    }
    func grant(_ candidate: String = tree) throws {
        try fixture.store(.current(worker: worker,
                                       pilot: PilotAuthorization(repositoryKey: "moon-cola", worker: worker, candidateTree: candidate)))
    }
    var preparation: PilotPreparation {
        let counter = self.counter
        return PilotPreparation(pilot: pilot, policy: fixture.source, identity: records, checkout: checkout, clock: clock,
                                boot: { boot }, makeID: { counter.next() })
    }
    /// A fresh private metadata directory for the next run.
    func next() throws {
        metadata = base.appendingPathComponent("metadata-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    func candidate(tree: String = tree, commit: String = commit, configurations: [String] = ["Debug"],
                   tests: [ResultTestIdentity] = [carvedA, carvedB, kept], carved: [String] = ["FixtureTests/CarvedTests"],
                   bundles: [String: String] = ["FixtureTests": "Fixture.app"], lifetime: Int64 = 3_600) -> PilotCandidate {
        PilotCandidate(api: PilotCandidate.api, repositoryKey: "moon-cola", repository: repository.path, candidateCommit: commit,
            candidateTree: tree, plan: "Unit", configurations: configurations, bundlePathsByName: bundles, tests: tests, carved: carved,
            worker: worker,
            workerOwner: QualifiedProcessIdentity(machine: MachineIdentity(installationID: worker), bootGeneration: instance, processID: 52, startNanoseconds: 10),
            resource: ResourceIdentity(machine: MachineIdentity(installationID: worker), poolKind: "simulator", localResourceID: "5E000001-0000-4000-8000-000000000001"),
            admissionSource: SourceIdentity(machine: MachineIdentity(installationID: worker), localSourceID: "admission"),
            environment: TransferFixture.environment,
            product: .init(roots: ["Fixture.app", "Dep.framework"], xctestrunPath: "Fixture.xctestrun", maximumBytes: 50_000_000,
                           maximumEntries: 2_000, nativeProfile: "xcode-simulator-unit-host-v1"),
            evidenceRoot: evidence.path, authorityRoot: authority.path, waitSeconds: 900, lifetimeSeconds: lifetime)
    }
    func describe(_ candidate: PilotCandidate) throws {
        let file = metadata.appendingPathComponent(PilotCandidate.filename)
        try? FileManager.default.removeItem(at: file)
        try JSONEncoder().encode(candidate).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    func stage(_ candidate: PilotCandidate? = nil) throws -> PilotPreparationReport {
        try describe(candidate ?? self.candidate())
        return try preparation.stage(metadata)
    }
    func publish() throws -> PilotPreparationReport { try preparation.publish(metadata, logs: logs.path) }
    var staging: PilotStaging {
        get throws { try JSONDecoder().decode(PilotStaging.self, from: Data(contentsOf: metadata.appendingPathComponent(PilotStaging.filename))) }
    }
    var request: PilotRequest {
        get throws { try JSONDecoder().decode(PilotRequest.self, from: Data(contentsOf: pilot.appendingPathComponent(PilotRequest.filename))) }
    }
    var outcome: PilotOutcome? {
        (try? Data(contentsOf: pilot.appendingPathComponent(PilotOutcome.filename))).flatMap { try? JSONDecoder().decode(PilotOutcome.self, from: $0) }
    }
    /// What the verifier's intake run publishes from the staged metadata, up to the binding it links after the export.
    func export(bound: Bool = true) throws {
        let manager = FileManager.default
        for name in try manager.contentsOfDirectory(atPath: logs.path) {
            let url = logs.appendingPathComponent(name)
            if name == "prepared-v1" { try TransferFixture.remove(url) } else { try manager.removeItem(at: url) }
        }
        let staged = try staging
        let source = try json(metadata.appendingPathComponent(PilotPreparation.metadataFile))
        let owner: [String: Any] = ["machine_id": try #require(source["machine_id"]), "boot_session_id": try #require(source["boot_session_id"]),
                                    "pid": Int(getpid()), "process_start": "fixture-start"]
        let registration: [String: Any] = ["registration_path": logs.path, "status": "available", "owner": owner,
            "envelope": try #require(source["envelope"]), "candidate_commit": staged.candidate.candidateCommit,
            "candidate_tree": staged.candidate.candidateTree]
        try write(registration, logs.appendingPathComponent("run-envelope.json"))
        let registered = sha(try Data(contentsOf: logs.appendingPathComponent("run-envelope.json")))
        let nonce = sha(Data("nonce".utf8))
        try write(["api": StudioIntake.api, "owner": owner, "registration_sha256": registered, "nonce": nonce],
                  logs.appendingPathComponent("intake.json"))
        let staging = try scratch("product")
        defer { try? manager.removeItem(at: staging) }
        let product = try TransferFixture.write(into: staging, partition: staged.carve, candidate: staged.candidate.candidateTree)
        try manager.moveItem(at: product.product.root, to: logs.appendingPathComponent("prepared-v1"))
        let reference: [String: Any] = ["version": 1, "api": PilotVerifierRun.referenceAPI,
            "manifestDigest": try PilotPreparation.object(product.product.manifestDigest), "manifest": try PilotPreparation.object(product.manifest),
            "provenanceDigest": try PilotPreparation.object(product.product.provenanceDigest), "fullGateProof": false]
        try write(reference, logs.appendingPathComponent("prepared-product-reference.json"))
        try write(try PilotPreparation.object(ArtifactRemoteEvidence(manifestDigest: product.product.manifestDigest, relocationVerified: true)),
                  logs.appendingPathComponent("prepared-remote-evidence.json"))
        exported = product.product.manifestDigest.sha256
        guard bound else { return }
        let plan = try Data(contentsOf: metadata.appendingPathComponent(PilotPreparation.planFile))
        try write(["api": StudioIntake.api, "kind": "export-binding", "nonce": nonce, "registration_sha256": registered,
                   "run_id": staged.run.uuidString.lowercased(), "plan_sha256": sha(plan), "partition_id": staged.carve.identifier,
                   "generation": 1, "manifest_sha256": product.product.manifestDigest.sha256,
                   "reference": "prepared-product-reference.json",
                   "reference_sha256": sha(try Data(contentsOf: logs.appendingPathComponent("prepared-product-reference.json")))],
                  logs.appendingPathComponent(PilotVerifierRun.bindingFile))
    }
    var exported = ""
    /// Stage, export and publish one run end to end.
    @discardableResult func prepare(_ candidate: PilotCandidate? = nil) throws -> PilotPreparationReport {
        _ = try stage(candidate)
        try export()
        return try publish()
    }
}
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> UUID {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return UUID(uuidString: String(format: "D0000000-0000-4000-8000-%012d", count))!
    }
}

private func refusal(_ body: () throws -> Any) -> PilotPreparationRefusal? {
    do { _ = try body(); return nil } catch { return error as? PilotPreparationRefusal }
}

// MARK: - Tests

@Suite(.serialized) struct PilotPreparationTests {
    @Test func oneValidPlanProducesMatchingMetadataDeclarationAndRequest() throws {
        let owner = try Owner()
        defer { owner.remove() }
        let staged = try owner.stage()
        #expect(staged.outcome == "staged" && staged.carvedTests == 2 && staged.keptTests == 1)
        #expect(staged.files == [PilotPreparation.declarationFile, PilotPreparation.planFile, PilotPreparation.metadataFile, PilotStaging.filename])
        let staging = try owner.staging
        #expect(staging.deadline == Int64(start.timeIntervalSince1970) + 3_600 && staged.deadline == staging.deadline)
        #expect(staging.controller == owner.controller)
        // The carve names its whole suite for the verifier's export and the Worker; the Studio share excludes its tests (B-19).
        #expect(staging.carve == ArtifactPartition(identifier: PilotPreparation.carveIdentifier, kind: .simulatorUnit, bundlePaths: ["Fixture.app"],
                                                   testIdentifiers: ["FixtureTests/CarvedTests"]))
        #expect(staging.residual.partition.isResidual && staging.residual.partition.excludedTestIdentifiers == [carvedA.testIdentifier, carvedB.testIdentifier])

        // The plan: the carve's digest null, the Studio share's named, both executors, the carved suites.
        let planBytes = try Data(contentsOf: owner.metadata.appendingPathComponent(PilotPreparation.planFile))
        let plan = try #require(try JSONSerialization.jsonObject(with: planBytes) as? [String: Any])
        #expect(plan["carved"] as? [String] == ["FixtureTests/CarvedTests"] && plan["wait_seconds"] as? Int == 900)
        #expect(plan["executors"] as? [String: String] == [PilotPreparation.carveIdentifier: worker.uuidString.lowercased(),
                                                           PartitionPlanner.residualIdentifier: studio.uuidString.lowercased()])
        #expect(plan["authority_root"] as? String == owner.authority.path)
        let body = try #require(plan["request"] as? [String: Any])
        #expect(body["results"] == nil && body["evidence_root"] as? String == owner.evidence.path)
        let required = try #require(body["required"] as? [[String: Any]])
        let carvedItem = try #require(required.first { $0["partition_id"] as? String == PilotPreparation.carveIdentifier })
        let keptItem = try #require(required.first { $0["partition_id"] as? String == PartitionPlanner.residualIdentifier })
        #expect(carvedItem["manifest_sha256"] is NSNull && carvedItem["generation"] as? Int == 1)
        #expect((carvedItem["expected_tests"] as? [[String: String]])?.map { $0["identifier"] } == [carvedA.testIdentifier, carvedB.testIdentifier])
        #expect(keptItem["manifest_sha256"] as? String == (try staging.residual.digest()).sha256)
        #expect((keptItem["expected_tests"] as? [[String: String]])?.map { $0["identifier"] } == [kept.testIdentifier])

        // The run metadata locks exactly that plan and scopes the run to the carve it exports.
        let metadata = try json(owner.metadata.appendingPathComponent(PilotPreparation.metadataFile))
        #expect(metadata["intake_sha256"] as? String == sha(planBytes) && metadata["schema_version"] as? Int == 1)
        #expect(metadata["machine_id"] as? String == studio.uuidString.lowercased() && metadata["boot_session_id"] as? String == boot)
        #expect(metadata["repository_path"] as? String == owner.repository.path)
        let envelope = try JSONDecoder().decode(RunEnvelope.self, from: JSONSerialization.data(withJSONObject: try #require(metadata["envelope"])))
        #expect(envelope == RunEnvelope(identity: RunIdentity(controller: owner.controller, runID: staging.run), repository: RepositoryIdentity(key: "moon-cola"),
            candidateCommit: commit, candidateTree: tree, plan: "Unit", configuration: "Debug", partitionID: PilotPreparation.carveIdentifier))

        // The declaration names the carve and leaves every signature to the verifier's own build.
        let declaration = try json(owner.metadata.appendingPathComponent(PilotPreparation.declarationFile))
        #expect((declaration["signatures"] as? [String: String])?.isEmpty == true)
        #expect(try JSONDecoder().decode(ArtifactPartition.self, from: JSONSerialization.data(withJSONObject: try #require(declaration["partition"]))) == staging.carve)
        #expect(declaration["requiredPaths"] as? [String] == ["Fixture.app"] && declaration["candidateTree"] as? String == tree)
        #expect(declaration["configuration"] as? String == "Debug" && declaration["xctestrunPath"] as? String == "Fixture.xctestrun")

        // After the export the request is published, and the service's own reader accepts it.
        try owner.export()
        let published = try owner.publish()
        #expect(published.outcome == "published" && published.files == [PilotPreparation.permissionFile, PilotRequest.filename])
        let request = try owner.request
        #expect(request.run == staging.run && request.deadline == staging.deadline && request.universe == [carvedA, carvedB, kept])
        #expect(request.carve == staging.carve && request.residual == staging.residual && request.verifierLogs == owner.logs.path)
        let read = try PilotVerifierRun.read(request, studio: owner.controller.machine, controller: owner.controller)
        #expect(read.productRequest.manifestDigest.sha256 == owner.exported)
        let bound = try #require(try JSONSerialization.jsonObject(with: read.boundPlan) as? [String: Any])
        let filled = try #require((bound["request"] as? [String: Any])?["required"] as? [[String: Any]])
        #expect(filled.first { $0["partition_id"] as? String == PilotPreparation.carveIdentifier }?["manifest_sha256"] as? String == owner.exported)

        // The Worker's permission matches the bound product, the run and the one attempt, and expires with the request.
        let permission = try JSONDecoder().decode(WorkerUnitPermission.self,
                                                  from: Data(contentsOf: owner.metadata.appendingPathComponent(PilotPreparation.permissionFile)))
        #expect(permission.api == WorkerUnitPermission.api && permission.installation == worker && permission.kind == "simulatorUnit")
        #expect(permission.manifestDigest == owner.exported && permission.notAfter == "2027-01-15T09:00:00Z")
        #expect(permission.envelope == RunEnvelope(identity: RunIdentity(controller: owner.controller, runID: staging.run),
            repository: RepositoryIdentity(key: "moon-cola"), candidateCommit: commit, candidateTree: tree, plan: "Unit",
            configuration: "Debug", partitionID: PilotPreparation.carveIdentifier, attemptGeneration: 1))
        let keys = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: owner.metadata.appendingPathComponent(PilotPreparation.permissionFile))) as? [String: Any])
        #expect(Set(keys.keys) == ["api", "grant", "installation", "kind", "manifestDigest", "envelope", "notAfter"])
        // The service's grant check passes for this request; S-108 carries it from here.
        #expect(PilotRunner.grant(request, policy: owner.fixture.source) == nil)
    }

    /// B-18: the verifier names each test by Xcode's `nodeIdentifierURL`, whose `test://` scheme leaves an empty
    /// component. Only the class and the test need be nonempty, as `PilotVerifierRun.suites` reads them.
    @Test func theVerifiersOwnTestURLsStageAndCarveTheirBundleAndClass() throws {
        let owner = try Owner()
        defer { owner.remove() }
        func url(_ name: String) -> ResultTestIdentity {
            ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: "test://com.apple.xcode/Fixture/FixtureTests/" + name)
        }
        let tests = [url("CarvedTests/testA()"), url("CarvedTests/testB()"), url("KeptTests/testC()")]
        let staged = try owner.stage(owner.candidate(tests: tests))
        #expect(staged.outcome == "staged" && staged.carvedTests == 2 && staged.keptTests == 1)
        let staging = try owner.staging
        #expect(staging.carve.testIdentifiers == ["FixtureTests/CarvedTests"])
        #expect(staging.residual.partition.excludedTestIdentifiers == [tests[0].testIdentifier, tests[1].testIdentifier])
        let plan = try json(owner.metadata.appendingPathComponent(PilotPreparation.planFile))
        #expect(plan["carved"] as? [String] == ["FixtureTests/CarvedTests"])
    }

    @Test(arguments: [59, 86_401] as [Int64]) func theDeadlineIsBounded(lifetime: Int64) throws {
        let owner = try Owner()
        defer { owner.remove() }
        #expect(refusal { try owner.stage(owner.candidate(lifetime: lifetime)) } == .candidateInvalid)
        #expect(try FileManager.default.contentsOfDirectory(atPath: owner.metadata.path) == [PilotCandidate.filename])
    }

    @Test func publishingAfterTheDeadlineIsRefused() throws {
        let owner = try Owner()
        defer { owner.remove() }
        _ = try owner.stage(owner.candidate(lifetime: 60))
        try owner.export()
        owner.clock.set(start.addingTimeInterval(60))
        #expect(refusal { try owner.publish() } == .expired)
        #expect(!FileManager.default.fileExists(atPath: owner.pilot.appendingPathComponent(PilotRequest.filename).path))
    }

    @Test(arguments: ["duplicate", "sameIdentifier", "carvedTwice", "carvedNothing", "unnamedBundle", "bundleUntested", "unaddressable",
                      "emptyClass", "emptyName", "everything", "bundleCarved", "noConfiguration", "twoConfigurations", "selector", "changedTree", "dirty",
                      "otherCommit", "otherToplevel", "noCheckout", "notGranted", "otherWorkerGrant", "noIdentity", "nested", "badResource"])
    func aCandidateThatIsNotExactlyOnePlanIsRefused(_ name: String) throws {
        let owner = try Owner()
        defer { owner.remove() }
        let other = ResultTestIdentity(bundlePath: "Other.app", testIdentifier: "OtherTests/OnlyTests/testD()")
        let two = ["FixtureTests": "Fixture.app", "OtherTests": "Other.app"]
        var candidate = owner.candidate()
        let expected: PilotPreparationRefusal
        switch name {
        case "duplicate": (candidate, expected) = (owner.candidate(tests: [carvedA, carvedB, kept, kept]), .duplicateTest)
        case "sameIdentifier":
            (candidate, expected) = (owner.candidate(tests: [carvedA, carvedB, kept,
                ResultTestIdentity(bundlePath: "Other.app", testIdentifier: kept.testIdentifier)], bundles: two), .overlappingTest)
        case "carvedTwice": (candidate, expected) = (owner.candidate(carved: ["FixtureTests/CarvedTests", "FixtureTests/CarvedTests"]), .overlappingTest)
        case "carvedNothing": (candidate, expected) = (owner.candidate(carved: ["FixtureTests/CarvedTests", "FixtureTests/GoneTests"]), .missingTest)
        case "unnamedBundle": (candidate, expected) = (owner.candidate(tests: [carvedA, carvedB, kept, other]), .missingTest)
        case "bundleUntested": (candidate, expected) = (owner.candidate(bundles: two), .missingTest)
        case "unaddressable":
            (candidate, expected) = (owner.candidate(tests: [carvedA, carvedB, ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: "testC")]), .missingTest)
        case "emptyClass":
            (candidate, expected) = (owner.candidate(tests: [carvedA, carvedB,
                ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: "test://com.apple.xcode/Fixture/FixtureTests//testC()")]), .missingTest)
        case "emptyName":
            (candidate, expected) = (owner.candidate(tests: [carvedA, carvedB,
                ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: "test://com.apple.xcode/Fixture/FixtureTests/KeptTests/")]), .missingTest)
        case "everything": (candidate, expected) = (owner.candidate(carved: ["FixtureTests/CarvedTests", "FixtureTests/KeptTests"]), .emptyShare)
        case "bundleCarved": (candidate, expected) = (owner.candidate(tests: [carvedA, carvedB, kept, other], carved: ["OtherTests/OnlyTests"], bundles: two), .emptyShare)
        case "noConfiguration": (candidate, expected) = (owner.candidate(configurations: []), .ambiguousConfiguration)
        case "twoConfigurations": (candidate, expected) = (owner.candidate(configurations: ["Debug", "Release"]), .ambiguousConfiguration)
        case "selector": (candidate, expected) = (owner.candidate(carved: ["FixtureTests/Carved Tests"]), .candidateInvalid)
        case "changedTree":
            owner.checkout.set(CheckoutState(toplevel: owner.repository.path, commit: commit, tree: rebased, clean: true)); expected = .changedTree
        case "dirty":
            owner.checkout.set(CheckoutState(toplevel: owner.repository.path, commit: commit, tree: tree, clean: false)); expected = .changedTree
        case "otherCommit":
            owner.checkout.set(CheckoutState(toplevel: owner.repository.path, commit: rebasedCommit, tree: tree, clean: true)); expected = .changedTree
        case "otherToplevel":
            owner.checkout.set(CheckoutState(toplevel: owner.base.path, commit: commit, tree: tree, clean: true)); expected = .changedTree
        case "noCheckout": owner.checkout.set(nil); expected = .changedTree
        case "notGranted": try owner.grant(rebased); expected = .notGranted
        case "otherWorkerGrant":
            try owner.fixture.store(.current(worker: worker,
                pilot: PilotAuthorization(repositoryKey: "moon-cola", worker: studio, candidateTree: tree))); expected = .notGranted
        case "noIdentity": owner.records.set(nil); expected = .identityUnavailable
        case "nested":
            candidate = PilotCandidate(api: candidate.api, repositoryKey: candidate.repositoryKey, repository: candidate.repository,
                candidateCommit: commit, candidateTree: tree, plan: "Unit", configurations: ["Debug"], bundlePathsByName: candidate.bundlePathsByName,
                tests: candidate.tests, carved: candidate.carved, worker: worker, workerOwner: candidate.workerOwner, resource: candidate.resource,
                admissionSource: candidate.admissionSource, environment: candidate.environment,
                product: candidate.product, evidenceRoot: owner.evidence.path, authorityRoot: owner.evidence.appendingPathComponent("authority").path,
                waitSeconds: 900, lifetimeSeconds: 3_600)
            expected = .candidateInvalid
        default:
            candidate = PilotCandidate(api: candidate.api, repositoryKey: candidate.repositoryKey, repository: candidate.repository,
                candidateCommit: commit, candidateTree: tree, plan: "Unit", configurations: ["Debug"], bundlePathsByName: candidate.bundlePathsByName,
                tests: candidate.tests, carved: candidate.carved, worker: worker, workerOwner: candidate.workerOwner,
                resource: ResourceIdentity(machine: MachineIdentity(installationID: studio), poolKind: "simulator", localResourceID: candidate.resource.localResourceID),
                admissionSource: candidate.admissionSource, environment: candidate.environment,
                product: candidate.product, evidenceRoot: owner.evidence.path, authorityRoot: owner.authority.path, waitSeconds: 900, lifetimeSeconds: 3_600)
            expected = .candidateInvalid
        }
        #expect(refusal { try owner.stage(candidate) } == expected, Comment(rawValue: name))
        // Nothing was staged and nothing reached the service.
        #expect(try FileManager.default.contentsOfDirectory(atPath: owner.metadata.path) == [PilotCandidate.filename])
        #expect(!FileManager.default.fileExists(atPath: owner.pilot.appendingPathComponent(PilotRequest.filename).path))
    }

    @Test(arguments: ["unbound", "rebased", "plan", "metadata", "again", "restarted", "unstaged", "restaged", "logs"])
    func publishingRequiresTheStagedRunTheVerifierBound(_ name: String) throws {
        let owner = try Owner()
        defer { owner.remove() }
        _ = try owner.stage()
        try owner.export()
        let expected: PilotPreparationRefusal
        switch name {
        case "unbound": try owner.export(bound: false); expected = .verifier(.verifierUnreadable)
        case "rebased":
            owner.checkout.set(CheckoutState(toplevel: owner.repository.path, commit: rebasedCommit, tree: rebased, clean: true)); expected = .changedTree
        case "plan":
            let url = owner.metadata.appendingPathComponent(PilotPreparation.planFile)
            var plan = try json(url)
            plan["wait_seconds"] = 1
            try write(plan, url)
            expected = .stagedChanged
        case "metadata": try write(["schema_version": 1], owner.metadata.appendingPathComponent(PilotPreparation.metadataFile)); expected = .stagedChanged
        case "again": _ = try owner.publish(); expected = .alreadyPublished
        case "restarted":
            owner.records.set(LinkIdentityRecord(installationID: studio, instanceID: instance, startCounter: 6)); expected = .verifier(.registrationMismatch)
        case "unstaged": try owner.next(); expected = .notStaged
        case "restaged": try owner.describe(owner.candidate()); expected = .alreadyStaged
        default: expected = .verifier(.verifierUnreadable)
        }
        let attempt = { () throws -> Any in
            switch name {
            case "restaged": return try owner.preparation.stage(owner.metadata)
            case "logs": return try owner.preparation.publish(owner.metadata, logs: owner.base.appendingPathComponent("absent").path)
            default: return try owner.publish()
            }
        }
        #expect(refusal(attempt) == expected, Comment(rawValue: name))
        if name != "again" {
            #expect(!FileManager.default.fileExists(atPath: owner.pilot.appendingPathComponent(PilotRequest.filename).path))
        }
    }

    @Test func aSecondRequestCannotReplaceALiveOne() throws {
        let owner = try Owner()
        defer { owner.remove() }
        try owner.prepare()
        let live = try Data(contentsOf: owner.pilot.appendingPathComponent(PilotRequest.filename))
        try owner.next()
        #expect(refusal { try owner.stage() } == .live)
        #expect(try Data(contentsOf: owner.pilot.appendingPathComponent(PilotRequest.filename)) == live && owner.outcome == nil)
    }

    @Test func aRunStagedBeforeAnotherWasPublishedCannotReplaceIt() throws {
        let owner = try Owner()
        defer { owner.remove() }
        _ = try owner.stage()
        let first = owner.metadata
        try owner.next()
        _ = try owner.stage()
        let second = owner.metadata
        owner.metadata = first
        try owner.export()
        _ = try owner.publish()
        let live = try Data(contentsOf: owner.pilot.appendingPathComponent(PilotRequest.filename))
        owner.metadata = second
        try owner.export()
        #expect(refusal { try owner.publish() } == .live)
        #expect(try Data(contentsOf: owner.pilot.appendingPathComponent(PilotRequest.filename)) == live)
        #expect(!FileManager.default.fileExists(atPath: second.appendingPathComponent(PilotPreparation.permissionFile).path))
    }

    @Test func aRebaseRevokesTheStaleRequestAndKeepsItsEvidence() throws {
        let owner = try Owner()
        defer { owner.remove() }
        try owner.prepare()
        let stale = try Data(contentsOf: owner.pilot.appendingPathComponent(PilotRequest.filename))
        let first = try owner.request
        // The queue rebased the candidate and the owner granted the new tree.
        owner.checkout.set(CheckoutState(toplevel: owner.repository.path, commit: rebasedCommit, tree: rebased, clean: true))
        try owner.grant(rebased)
        try owner.next()
        let staged = try owner.stage(owner.candidate(tree: rebased, commit: rebasedCommit))
        #expect(staged.retained == 1)
        // Revoked: its outcome names it, so the service never carries it.
        let outcome = try #require(owner.outcome)
        #expect(outcome.request == sha(stale) && outcome.state == .refused && outcome.reason == .revoked)
        #expect(outcome.candidateTree == tree && outcome.run == first.run.uuidString.lowercased())
        let kept = owner.pilot.appendingPathComponent(PilotPreparation.retainedDirectory)
        #expect(try Data(contentsOf: kept.appendingPathComponent("request-\(sha(stale)).json")) == stale)
        #expect(try JSONDecoder().decode(PilotOutcome.self, from: Data(contentsOf: kept.appendingPathComponent("result-\(sha(stale)).json"))) == outcome)
        try owner.export()
        let published = try owner.publish()
        let replaced = try owner.request
        #expect(published.retained == 1 && replaced.candidateTree == rebased)
        #expect(try Data(contentsOf: kept.appendingPathComponent("request-\(sha(stale)).json")) == stale)
        #expect(try FileManager.default.contentsOfDirectory(atPath: kept.path).count == 2)
    }

    @Test(arguments: ["carrying", "expired", "finished", "unreadable"])
    func anEarlierRequestIsSettledBeforeAnother(_ name: String) throws {
        let owner = try Owner()
        defer { owner.remove() }
        try owner.prepare()
        let earlier = try Data(contentsOf: owner.pilot.appendingPathComponent(PilotRequest.filename))
        let run = try owner.request.run
        let finished = PilotOutcome(state: .returned, reason: nil, request: sha(earlier), run: run.uuidString.lowercased(), candidateTree: tree,
                                    verdict: "complete", handoff: "returned", issues: [], recovery: nil)
        switch name {
        case "carrying":
            // Taken by the service already: only the grant stops it, so preparation refuses even after a rebase.
            try Data().write(to: owner.pilot.appendingPathComponent(PilotPreparation.journal(run)))
            owner.checkout.set(CheckoutState(toplevel: owner.repository.path, commit: rebasedCommit, tree: rebased, clean: true))
            try owner.grant(rebased)
        case "expired": owner.clock.set(start.addingTimeInterval(3_600))
        case "finished": try OwnerOnlyFiles.write(try JSONEncoder().encode(finished), to: owner.pilot, PilotOutcome.filename)
        default: try OwnerOnlyFiles.write(Data("{".utf8), to: owner.pilot, PilotRequest.filename)
        }
        try owner.next()
        if name == "carrying" {
            #expect(refusal { try owner.stage(owner.candidate(tree: rebased, commit: rebasedCommit)) } == .carrying)
            #expect(owner.outcome == nil)
            return
        }
        let staged = try owner.stage()
        #expect(staged.retained == 1)
        let current = try Data(contentsOf: owner.pilot.appendingPathComponent(PilotRequest.filename))
        let outcome = try #require(owner.outcome)
        #expect(outcome.request == sha(current))
        if name == "finished" { #expect(outcome == finished) } else { #expect(outcome.reason == .revoked) }
        let kept = owner.pilot.appendingPathComponent(PilotPreparation.retainedDirectory)
        #expect(try Data(contentsOf: kept.appendingPathComponent("request-\(sha(current)).json")) == current)
    }

    @Test func aViewerCannotPrepareARun() throws {
        // The viewer's only routes are the service's XPC surface and the monitor's `read`: neither stages or publishes.
        var count: UInt32 = 0
        let methods = try #require(protocol_copyMethodDescriptionList(ControlServiceXPC.self, true, true, &count))
        defer { free(methods) }
        let names = Set((0..<Int(count)).map { NSStringFromSelector(methods[$0].name!) })
        #expect(names == ["attachWithReply:", "snapshotWithClient:reply:", "changesWithClient:after:reply:", "detachWithClient:reply:",
                          "drainWithClient:reply:"])
        // Preparation reads and writes only directories private to the owner.
        let owner = try Owner()
        defer { owner.remove() }
        try owner.describe(owner.candidate())
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: owner.metadata.path)
        #expect(refusal { try owner.preparation.stage(owner.metadata) } == .unsafeDirectory)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: owner.metadata.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: owner.metadata.appendingPathComponent(PilotCandidate.filename).path)
        #expect(refusal { try owner.preparation.stage(owner.metadata) } == .unsafeDirectory)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: owner.metadata.appendingPathComponent(PilotCandidate.filename).path)
        _ = try owner.preparation.stage(owner.metadata)
        try owner.export()
        try FileManager.default.setAttributes([.posixPermissions: 0o750], ofItemAtPath: owner.pilot.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: owner.pilot.path) }
        #expect(refusal { try owner.publish() } == .unsafeDirectory)
    }

    @Test func publicOutputNamesNoPathCredentialOrGrant() throws {
        let owner = try Owner()
        defer { owner.remove() }
        try owner.describe(owner.candidate())
        let staged = PilotPreparationCommand.run(["stage", "--metadata", owner.metadata.path], preparation: owner.preparation)
        try owner.export()
        let published = PilotPreparationCommand.run(["publish", "--metadata", owner.metadata.path, "--logs", owner.logs.path], preparation: owner.preparation)
        let refused = PilotPreparationCommand.run(["publish", "--metadata", owner.metadata.path, "--logs", owner.logs.path], preparation: owner.preparation)
        #expect(staged.status == 0 && published.status == 0 && refused.status == 1 && refused.report.outcome == "alreadyPublished")
        let permission = try json(owner.metadata.appendingPathComponent(PilotPreparation.permissionFile))
        let secrets = [owner.base.path, owner.metadata.path, owner.pilot.path, owner.logs.path, owner.evidence.path, owner.authority.path,
                       owner.repository.path, NSTemporaryDirectory(), worker.uuidString, worker.uuidString.lowercased(), studio.uuidString,
                       studio.uuidString.lowercased(), instance.uuidString.lowercased(), boot, try #require(permission["grant"] as? String),
                       sha(Data("nonce".utf8)), "5E000001", "admission", owner.exported, try owner.request.run.uuidString.lowercased()]
        for result in [staged, published, refused] {
            let text = String(decoding: result.report.printed(), as: UTF8.self)
            for secret in secrets { #expect(!text.contains(secret), Comment(rawValue: "\(result.report.action) names \(secret)")) }
        }
        #expect(published.report.run == String(try owner.request.run.uuidString.lowercased().prefix(8)))
    }

    @Test(arguments: [[], ["stage"], ["stage", "--metadata"], ["stage", "--metadata", "/x", "--logs", "/y"], ["publish", "--metadata", "/x"],
                      ["remove", "--metadata", "/x"], ["stage", "--metadata", "/x", "--metadata", "/y"], ["stage", "--metadata", "/x", "extra"]])
    func aMalformedCommandDoesNothing(_ arguments: [String]) throws {
        let owner = try Owner()
        defer { owner.remove() }
        let result = PilotPreparationCommand.run(arguments, preparation: owner.preparation)
        #expect(result.status == 2 && result.report.outcome == "usage" && !result.report.succeeded)
        let missing = PilotPreparationCommand.run(["stage", "--metadata", owner.base.appendingPathComponent("absent").path], preparation: owner.preparation)
        #expect(missing.status == 1 && missing.report.outcome == "unsafeDirectory")
    }

    @Test func gitReadsTheCheckoutWithoutChangingIt() throws {
        let owner = try Owner()
        defer { owner.remove() }
        let repo = owner.repository.path
        func git(_ arguments: String...) throws -> String {
            let process = Process()
            process.executableURL = GitCheckout().git
            process.arguments = ["-C", repo, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid"] + arguments
            let pipe = Pipe(), errors = Pipe()
            process.standardOutput = pipe; process.standardError = errors
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let failure = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0, "\(process.executableURL?.path ?? "") \(arguments): \(String(decoding: failure, as: UTF8.self))")
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        #expect(throws: PilotPreparationRefusal.changedTree) { try GitCheckout().state(of: repo) }
        _ = try git("init", "-q")
        try Data("one\n".utf8).write(to: owner.repository.appendingPathComponent("file.txt"))
        _ = try git("add", "file.txt")
        _ = try git("commit", "-q", "-m", "fixture")
        let state = try GitCheckout().state(of: repo)
        #expect(state == CheckoutState(toplevel: try #require(PilotPreparation.physical(repo)).real.path, commit: try git("rev-parse", "HEAD"), tree: try git("rev-parse", "HEAD^{tree}"), clean: true))
        try Data("two\n".utf8).write(to: owner.repository.appendingPathComponent("untracked.txt"))
        #expect(try GitCheckout().state(of: repo).clean == false)
        let boot = try #require(PilotPreparation.bootSession())
        #expect(UUID(uuidString: boot) != nil)
    }

    @Test func gitRunsTheDeveloperDirectorysOwnBinaryBeforeTheShim() {
        let present: Set<String> = ["/dev/env/usr/bin/git", "/selected/usr/bin/git", "/Applications/Xcode.app/Contents/Developer/usr/bin/git"]
        let has = { (path: String) in present.contains(path) }
        #expect(GitCheckout.locate(environment: ["DEVELOPER_DIR": "/dev/env"], selected: "/selected", isExecutable: has).path == "/dev/env/usr/bin/git")
        #expect(GitCheckout.locate(environment: ["DEVELOPER_DIR": ""], selected: "/selected", isExecutable: has).path == "/selected/usr/bin/git")
        #expect(GitCheckout.locate(environment: ["DEVELOPER_DIR": "/missing"], selected: nil, isExecutable: has).path
                == "/Applications/Xcode.app/Contents/Developer/usr/bin/git")
        #expect(GitCheckout.locate(environment: [:], selected: nil, isExecutable: { $0 == "/Library/Developer/CommandLineTools/usr/bin/git" }).path
                == "/Library/Developer/CommandLineTools/usr/bin/git")
        #expect(GitCheckout.locate(environment: [:], selected: nil, isExecutable: { _ in false }).path == "/usr/bin/git")
        #expect(FileManager.default.isExecutableFile(atPath: GitCheckout().git.path))
    }

    /// The demonstration: one request from an isolated candidate through the owner entry point, read back by the
    /// production readers, and refused for a different candidate. Prints the staged plan and metadata for the
    /// verifier's own checks.
    @Test func demonstrateOneRequestThroughTheOwnerEntryPoint() throws {
        let owner = try Owner()
        defer { owner.remove() }
        try owner.describe(owner.candidate())
        let staged = PilotPreparationCommand.run(["stage", "--metadata", owner.metadata.path], preparation: owner.preparation)
        print("S109 stage", staged.status, String(decoding: staged.report.printed(), as: UTF8.self))
        for name in [PilotPreparation.planFile, PilotPreparation.metadataFile, PilotPreparation.declarationFile] {
            print("S109-FILE \(name) " + (try Data(contentsOf: owner.metadata.appendingPathComponent(name))).base64EncodedString())
        }
        try owner.export()
        let published = PilotPreparationCommand.run(["publish", "--metadata", owner.metadata.path, "--logs", owner.logs.path],
                                                    preparation: owner.preparation)
        print("S109 publish", published.status, String(decoding: published.report.printed(), as: UTF8.self))
        let bytes = try #require(try OwnerOnlyFiles.read(owner.pilot, PilotRequest.filename, limit: PilotRequest.limit))
        let request = try JSONDecoder().decode(PilotRequest.self, from: bytes)
        let read = try PilotVerifierRun.read(request, studio: owner.controller.machine, controller: owner.controller)
        print("S109 read run", String(request.run.uuidString.lowercased().prefix(8)), "tree", request.candidateTree.prefix(12),
              "carve", read.carvedSuites, "product", read.productRequest.manifestDigest.sha256.prefix(12),
              "granted", String(describing: PilotRunner.grant(request, policy: owner.fixture.source)))
        // A different candidate: the owner's grant moved on, and the same request is no longer granted.
        try owner.grant(rebased)
        print("S109 other candidate granted", String(describing: PilotRunner.grant(request, policy: owner.fixture.source)))
        #expect(PilotRunner.grant(request, policy: owner.fixture.source) == .otherCandidate)
        // A different candidate's checkout cannot publish into this staged run.
        try owner.grant()
        owner.checkout.set(CheckoutState(toplevel: owner.repository.path, commit: rebasedCommit, tree: rebased, clean: true))
        let other = PilotPreparationCommand.run(["publish", "--metadata", owner.metadata.path, "--logs", owner.logs.path], preparation: owner.preparation)
        print("S109 other candidate publish", other.status, other.report.outcome)
        #expect(staged.status == 0 && published.status == 0 && other.status == 1 && other.report.outcome == "changedTree")
    }
}
