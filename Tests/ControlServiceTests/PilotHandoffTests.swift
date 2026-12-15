import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// The Moon Cola queue's handoff of one pilot candidate (S-110), at the join between its three owners. Control stages
// the run (S-109); the queue's gate makes one verifier call naming the staged files; the verifier registers that run,
// exports its carve and binds it; Control publishes the request only if the service's own reader accepts that run.
//
// The queue side is the call Moon Cola's gate makes, as recorded from `Tools/verify-queue.sh` at ccecf3f (H-25) on a
// disposable candidate: `VERIFY_SIGNALBOX_INTAKE=1 VERIFY_RUN_METADATA=<m> VERIFY_PREPARED_DECLARATION=<d>
// verify-app.sh --repo <top> --no-coverage --test-configuration <c>`. The verifier is a stand-in that keeps
// claude-config's rules at ec2cb5f (`verify-app.sh`'s intake preflight, `verification_fleet/envelope.register`,
// `intake.scope` and `bind`) and writes the files they write, so the readers that run here are the real ones. Every
// directory is a disposable private one; no test reads the live pilot directory, records file, checkout or verifier.

// MARK: - Helpers

private let commit = String(repeating: "b", count: 40)
private let tree = String(repeating: "a", count: 40)
private let studio = UUID(uuidString: "C0000001-0000-4000-8000-000000000001")!
private let instance = UUID(uuidString: "C0000001-0000-4000-8000-000000000002")!
private let worker = UUID(uuidString: "A0000001-0000-4000-8000-000000000001")!
private let boot = "B00715E5-5E55-4000-8000-000000000001"
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let tests = [ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: "FixtureTests/CarvedTests/testA()"),
                     ResultTestIdentity(bundlePath: "Fixture.app", testIdentifier: "FixtureTests/KeptTests/testB()")]

private func scratch(_ name: String) throws -> URL {
    let parent = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
    defer { free(parent) }
    let url = URL(fileURLWithPath: String(cString: parent)).appendingPathComponent("sbx-s110-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    // Foundation's own canonical form (/var, not /private/var), as the service's readers compare paths.
    return url.resolvingSymlinksInPath()
}
private func json(_ url: URL) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
}
private func write(_ value: Any, _ url: URL) throws {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

private final class Records: LinkIdentityRecordStore, @unchecked Sendable {
    func load() throws -> LinkIdentityRecord? { LinkIdentityRecord(installationID: studio, instanceID: instance, startCounter: 5) }
    func save(_ record: LinkIdentityRecord) throws {}
}
/// The queue's checkout of the candidate, which the owner, the gate and the verifier all read.
private final class Checkout: CandidateCheckout, @unchecked Sendable {
    private let lock = NSLock()
    private var current: CheckoutState
    init(_ state: CheckoutState) { current = state }
    var view: CheckoutState { lock.lock(); defer { lock.unlock() }; return current }
    func set(_ state: CheckoutState) { lock.lock(); current = state; lock.unlock() }
    func state(of repository: String) throws -> CheckoutState { view }
}

/// One verifier call as the queue's gate makes it: its arguments and the three intake settings it was given.
private struct Invocation {
    var arguments: [String]
    var environment: [String: String]
    /// Moon Cola `Tools/verify-queue.sh` at ccecf3f (H-25): the pilot candidate's one intake-and-export call.
    static func queue(top: String, metadata: URL, declaration: URL, configuration: String) -> Invocation {
        Invocation(arguments: ["--repo", top, "--no-coverage", "--test-configuration", configuration],
                   environment: ["VERIFY_SIGNALBOX_INTAKE": "1", "VERIFY_RUN_METADATA": metadata.path,
                                 "VERIFY_PREPARED_DECLARATION": declaration.path])
    }
    /// The same gate's ordinary call for any other batch (S-360 parts on the S-366 standing simulator): no intake.
    static func ordinary(top: String) -> Invocation {
        Invocation(arguments: ["--repo", top, "--no-coverage", "--device", "5E000001-0000-4000-8000-000000000001", "--shards", "4"],
                   environment: [:])
    }
    func value(after flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}

/// The Studio verifier as each call reaches it. Every call gets its own log directory, as `verify-app.sh` gives it.
private final class Verifier {
    let root: URL
    let checkout: Checkout
    private(set) var calls: [(invocation: Invocation, logs: URL)] = []
    init(root: URL, checkout: Checkout) { self.root = root; self.checkout = checkout }

    /// The verifier's exit. Only an intake call registers a run, and only one that also exports binds a product.
    func run(_ invocation: Invocation) throws -> Int32 {
        let logs = root.appendingPathComponent("run-\(calls.count + 1)")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        calls.append((invocation, logs))
        let environment = invocation.environment
        let state = checkout.view
        guard let intake = environment["VERIFY_SIGNALBOX_INTAKE"], !intake.isEmpty else {
            // Without the intake, a declaration exports a product no run registered or challenged (claude-config S-106).
            if let declared = environment["VERIFY_PREPARED_DECLARATION"] {
                try export(json(URL(fileURLWithPath: declared)), into: logs, tree: state.tree)
            }
            return 0
        }
        // `verify-app.sh`'s intake preflight: a whole simulator unit gate, no parts, filters, device or skipped stage.
        let refused: Set = ["--shards", "--only", "--device", "--skip-package", "--build-only", "--ui"]
        guard intake == "1", let named = environment["VERIFY_RUN_METADATA"], !named.isEmpty,
              invocation.arguments.allSatisfy({ !refused.contains($0) }), let top = invocation.value(after: "--repo")
        else { return 2 }
        // `envelope.register`: the supplied run, available only for the clean checkout at its commit and tree.
        let metadata = URL(fileURLWithPath: named)
        let source = try json(metadata)
        let envelope = try #require(source["envelope"] as? [String: Any])
        let available = source["repository_path"] as? String == top && state.clean
            && envelope["candidateCommit"] as? String == state.commit && envelope["candidateTree"] as? String == state.tree
        let owner: [String: Any] = ["machine_id": try #require(source["machine_id"]), "boot_session_id": try #require(source["boot_session_id"]),
                                    "pid": Int(getpid()), "process_start": "stand-in start"]
        try write(["schema_version": 1, "kind": "verifier_run_registration", "registration_path": logs.path,
                   "status": available ? "available" : "unavailable", "owner": owner, "envelope": available ? envelope as Any : NSNull(),
                   "candidate_commit": state.commit, "candidate_tree": state.tree], logs.appendingPathComponent("run-envelope.json"))
        // `intake.begin` refuses a registration that is not this clean candidate's.
        guard available else { return 2 }
        let registered = ResultCollector.sha256(try Data(contentsOf: logs.appendingPathComponent("run-envelope.json")))
        let nonce = ResultCollector.sha256(Data(logs.path.utf8))
        try write(["api": StudioIntake.api, "owner": owner, "registration_sha256": registered, "nonce": nonce],
                  logs.appendingPathComponent("intake.json"))
        // An exporting run (D-50) needs the declaration and the one configuration the envelope is scoped to.
        guard let declared = environment["VERIFY_PREPARED_DECLARATION"], let configuration = invocation.value(after: "--test-configuration"),
              let declaration = try? json(URL(fileURLWithPath: declared)), declaration["signatures"] as? [String: String] == [:],
              envelope["configuration"] as? String == configuration, declaration["configuration"] as? String == configuration,
              (declaration["partition"] as? [String: Any])?["identifier"] as? String == envelope["partitionID"] as? String
        else { return 2 }
        let digest = try export(declaration, into: logs, tree: state.tree)
        // `intake.bind`, once, after the reference.
        let plan = try Data(contentsOf: metadata.deletingLastPathComponent().appendingPathComponent(PilotPreparation.planFile))
        let identity = try #require(envelope["identity"] as? [String: Any])
        try write(["api": StudioIntake.api, "kind": "export-binding", "nonce": nonce, "registration_sha256": registered,
                   "run_id": try #require(identity["runID"] as? String).lowercased(), "plan_sha256": ResultCollector.sha256(plan),
                   "partition_id": try #require(envelope["partitionID"]), "generation": 1, "manifest_sha256": digest,
                   "reference": "prepared-product-reference.json",
                   "reference_sha256": ResultCollector.sha256(try Data(contentsOf: logs.appendingPathComponent("prepared-product-reference.json")))],
                  logs.appendingPathComponent(PilotVerifierRun.bindingFile))
        return 0
    }

    /// The declared partition's product, its reference and its remote evidence. Returns the manifest digest.
    @discardableResult private func export(_ declaration: [String: Any], into logs: URL, tree: String) throws -> String {
        let partition = try JSONDecoder().decode(ArtifactPartition.self,
                                                 from: JSONSerialization.data(withJSONObject: try #require(declaration["partition"])))
        let staging = try scratch("product")
        defer { try? FileManager.default.removeItem(at: staging) }
        let product = try TransferFixture.write(into: staging, partition: partition, candidate: tree)
        try FileManager.default.moveItem(at: product.product.root, to: logs.appendingPathComponent("prepared-v1"))
        try write(["version": 1, "api": PilotVerifierRun.referenceAPI, "fullGateProof": false,
                   "manifestDigest": try PilotPreparation.object(product.product.manifestDigest),
                   "manifest": try PilotPreparation.object(product.manifest),
                   "provenanceDigest": try PilotPreparation.object(product.product.provenanceDigest)],
                  logs.appendingPathComponent("prepared-product-reference.json"))
        try write(try PilotPreparation.object(ArtifactRemoteEvidence(manifestDigest: product.product.manifestDigest, relocationVerified: true)),
                  logs.appendingPathComponent("prepared-remote-evidence.json"))
        return product.product.manifestDigest.sha256
    }
    func remove() {
        for call in calls { try? TransferFixture.remove(call.logs.appendingPathComponent("prepared-v1")) }
        try? FileManager.default.removeItem(at: root)
    }
}

/// One Studio owner, the queue's checkout of one candidate, and the verifier the queue calls.
private final class Handoff {
    let base: URL
    let fixture: PilotFixture
    let checkout = Checkout(CheckoutState(toplevel: "", commit: commit, tree: tree, clean: true))
    let verifier: Verifier
    let metadata: URL
    var repository: URL { base.appendingPathComponent("candidate") }
    var controller: ControllerIdentity { ControllerIdentity(machine: MachineIdentity(installationID: studio), instanceID: instance, epoch: 5) }
    var pilot: URL { fixture.source.directory }

    init() throws {
        base = try scratch("handoff")
        fixture = try PilotFixture()
        metadata = base.appendingPathComponent("metadata")
        for name in ["metadata", "candidate", "evidence", "authority", "logs"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(name), withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        }
        verifier = Verifier(root: base.appendingPathComponent("logs"), checkout: checkout)
        checkout.set(CheckoutState(toplevel: repository.path, commit: commit, tree: tree, clean: true))
        try fixture.store(PilotRecords(worker: worker, observed: .resolved,
                                       pilot: PilotAuthorization(repositoryKey: "moon-cola", worker: worker, candidateTree: tree)))
    }
    func remove() {
        verifier.remove()
        try? FileManager.default.removeItem(at: base)
        fixture.remove()
    }
    var preparation: PilotPreparation {
        PilotPreparation(pilot: pilot, policy: fixture.source, identity: Records(), checkout: checkout, clock: SteppedClock(start),
                         boot: { boot }, makeID: { UUID(uuidString: "D0000000-0000-4000-8000-000000000110")! })
    }
    /// Stages the candidate as the owner describes it: Moon Cola, one configuration, one carved suite.
    func stage() throws -> PilotStaging {
        let candidate = PilotCandidate(api: PilotCandidate.api, repositoryKey: "moon-cola", repository: repository.path,
            candidateCommit: commit, candidateTree: tree, plan: "Unit", configurations: ["Debug"], bundlePathsByName: ["FixtureTests": "Fixture.app"],
            tests: tests, carved: ["FixtureTests/CarvedTests"], worker: worker,
            workerOwner: QualifiedProcessIdentity(machine: MachineIdentity(installationID: worker), bootGeneration: instance, processID: 52, startNanoseconds: 10),
            resource: ResourceIdentity(machine: MachineIdentity(installationID: worker), poolKind: "simulator", localResourceID: "5E000001-0000-4000-8000-000000000001"),
            admissionSource: SourceIdentity(machine: MachineIdentity(installationID: worker), localSourceID: "admission"),
            admissionGeneration: UUID(uuidString: "77777777-7777-4777-8777-777777777777")!, environment: TransferFixture.environment,
            product: .init(roots: ["Fixture.app", "Dep.framework"], xctestrunPath: "Fixture.xctestrun", maximumBytes: 50_000_000,
                           maximumEntries: 2_000, nativeProfile: "xcode-simulator-unit-host-v1"),
            evidenceRoot: base.appendingPathComponent("evidence").path, authorityRoot: base.appendingPathComponent("authority").path,
            waitSeconds: 900, lifetimeSeconds: 3_600)
        let file = metadata.appendingPathComponent(PilotCandidate.filename)
        try JSONEncoder().encode(candidate).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        _ = try preparation.stage(metadata)
        return try JSONDecoder().decode(PilotStaging.self, from: Data(contentsOf: metadata.appendingPathComponent(PilotStaging.filename)))
    }
    /// The queue's intake call, with config.json's `signalbox_intake` naming exactly the staged files.
    func queue(configuration: String = "Debug") -> Invocation {
        .queue(top: repository.path, metadata: metadata.appendingPathComponent(PilotPreparation.metadataFile),
               declaration: metadata.appendingPathComponent(PilotPreparation.declarationFile), configuration: configuration)
    }
    /// The owner's publish against one call's log directory, as the code it was refused with, or nil when published.
    func publish(_ logs: URL) -> PilotPreparationRefusal? {
        do { _ = try preparation.publish(metadata, logs: logs.path); return nil }
        catch { return error as? PilotPreparationRefusal }
    }
    var published: Bool { FileManager.default.fileExists(atPath: pilot.appendingPathComponent(PilotRequest.filename).path) }
}

// MARK: - Tests

@Suite(.serialized) struct PilotHandoffTests {
    @Test func theQueuesOneCallCarriesTheStagedRunToTheServicesReader() throws {
        let handoff = try Handoff()
        defer { handoff.remove() }
        let staging = try handoff.stage()
        let call = handoff.queue()
        // The one call is both the intake (the staged run) and the export (its declaration and configuration).
        #expect(call.arguments == ["--repo", handoff.repository.path, "--no-coverage", "--test-configuration", "Debug"])
        for (key, name) in [("VERIFY_RUN_METADATA", PilotPreparation.metadataFile), ("VERIFY_PREPARED_DECLARATION", PilotPreparation.declarationFile)] {
            let bytes = try Data(contentsOf: URL(fileURLWithPath: try #require(call.environment[key])))
            #expect(ResultCollector.sha256(bytes) == staging.files[name])
        }
        #expect(try handoff.verifier.run(call) == 0)
        let logs = try #require(handoff.verifier.calls.first?.logs)

        // The verifier registered, challenged and bound one run: the staged one.
        let run = staging.run.uuidString.lowercased()
        let registration = try json(logs.appendingPathComponent("run-envelope.json"))
        let envelope = try #require(registration["envelope"] as? [String: Any])
        #expect((envelope["identity"] as? [String: Any])?["runID"] as? String == staging.run.uuidString)
        #expect(envelope["configuration"] as? String == call.value(after: "--test-configuration") && envelope["partitionID"] as? String == staging.carve.identifier)
        #expect(try json(logs.appendingPathComponent(PilotVerifierRun.bindingFile))["run_id"] as? String == run)

        // Control publishes it, and the service's own reader takes the same run, configuration and carve from those files.
        #expect(handoff.publish(logs) == nil)
        let request = try JSONDecoder().decode(PilotRequest.self, from: Data(contentsOf: handoff.pilot.appendingPathComponent(PilotRequest.filename)))
        #expect(request.run == staging.run && request.verifierLogs == logs.path && request.candidateCommit == commit)
        let read = try PilotVerifierRun.read(request, studio: handoff.controller.machine, controller: handoff.controller)
        #expect(read.registration.envelope.identity.runID == staging.run && read.registration.envelope.identity.controller == handoff.controller)
        #expect(read.productRequest.configuration == "Debug" && read.productRequest.partition == staging.carve)
        #expect(read.challenge.registration_sha256 == read.registrationSHA256)
        #expect(PilotRunner.grant(request, policy: handoff.fixture.source) == nil)
    }

    /// Anything but one intake call that also exports the staged run leaves nothing the service would carry.
    @Test(arguments: ["missingDeclaration", "otherConfiguration", "split", "sharded", "ordinary", "drifted", "driftedElsewhere"])
    func aCallThatIsNotTheOneExportingIntakeIsNeverPublished(_ scenario: String) throws {
        let handoff = try Handoff()
        defer { handoff.remove() }
        let staging = try handoff.stage()
        var call = handoff.queue()
        var expected = PilotPreparationRefusal.verifier(.verifierUnreadable)
        var exit: Int32 = 2
        switch scenario {
        case "missingDeclaration":
            // The draft route (Moon Cola h24) set only the intake and the metadata: it registers, but never exports.
            call.environment["VERIFY_PREPARED_DECLARATION"] = nil
        case "otherConfiguration":
            // config.json names a configuration the staged run is not scoped to.
            call = handoff.queue(configuration: "Release")
        case "split":
            // The intake in one process and the export in another: neither log directory holds both.
            var intake = call
            intake.environment["VERIFY_PREPARED_DECLARATION"] = nil
            call.environment["VERIFY_SIGNALBOX_INTAKE"] = nil
            call.environment["VERIFY_RUN_METADATA"] = nil
            #expect(try handoff.verifier.run(intake) == 2)
            #expect(handoff.publish(handoff.verifier.calls[0].logs) == expected)
            exit = 0
        case "sharded":
            call.arguments += ["--shards", "4"]
        case "ordinary":
            // Any other batch: the gate's ordinary call, which carries none of the intake settings.
            call = .ordinary(top: handoff.repository.path)
            exit = 0
        case "drifted":
            // The queue's checkout moved (a rebase) after staging: the owner's check sees it before any verifier file.
            handoff.checkout.set(CheckoutState(toplevel: handoff.repository.path, commit: String(repeating: "d", count: 40),
                                               tree: String(repeating: "c", count: 40), clean: true))
            expected = .changedTree
        default:
            // The verifier gated another commit while the owner's own view still shows the staged one.
            handoff.checkout.set(CheckoutState(toplevel: handoff.repository.path, commit: String(repeating: "d", count: 40),
                                               tree: tree, clean: true))
        }
        #expect(try handoff.verifier.run(call) == exit)
        if scenario == "driftedElsewhere" {
            handoff.checkout.set(CheckoutState(toplevel: handoff.repository.path, commit: commit, tree: tree, clean: true))
        }
        #expect(handoff.publish(try #require(handoff.verifier.calls.last?.logs)) == expected)
        #expect(!handoff.published)
        // The staged files are untouched, so the owner can stage a fresh run rather than repair this one.
        for (name, digest) in staging.files {
            #expect(ResultCollector.sha256(try Data(contentsOf: handoff.metadata.appendingPathComponent(name))) == digest)
        }
    }

    /// A product exported by another run, even of the same candidate, is not this run's and is never bound to it.
    @Test func anExportFromAnotherRunIsNotThisRunsProduct() throws {
        let handoff = try Handoff()
        defer { handoff.remove() }
        _ = try handoff.stage()
        #expect(try handoff.verifier.run(handoff.queue()) == 0)
        let first = handoff.verifier.calls[0].logs
        // A second run of the same call writes its own registration and challenge; its binding names its own nonce.
        #expect(try handoff.verifier.run(handoff.queue()) == 0)
        let second = handoff.verifier.calls[1].logs
        try FileManager.default.removeItem(at: first.appendingPathComponent(PilotVerifierRun.bindingFile))
        try FileManager.default.copyItem(at: second.appendingPathComponent(PilotVerifierRun.bindingFile),
                                         to: first.appendingPathComponent(PilotVerifierRun.bindingFile))
        #expect(handoff.publish(first) == .verifier(.bindingMismatch))
        #expect(!handoff.published)
    }

    /// Control's files name a run and a product, never an outcome: the verifier alone issues the verdict.
    @Test func noParticipantButTheVerifierWritesAVerdict() throws {
        let handoff = try Handoff()
        defer { handoff.remove() }
        _ = try handoff.stage()
        #expect(try handoff.verifier.run(handoff.queue()) == 0)
        #expect(handoff.publish(handoff.verifier.calls[0].logs) == nil)
        let written = try FileManager.default.contentsOfDirectory(atPath: handoff.metadata.path).map { handoff.metadata.appendingPathComponent($0) }
            + [handoff.pilot.appendingPathComponent(PilotRequest.filename)]
        for file in written {
            let text = try String(contentsOf: file, encoding: .utf8).lowercased()
            for word in ["verdict", "\"passed\"", "\"outcome\"", "pass_stamp", "fullgateproof\":true"] {
                #expect(!text.contains(word), "\(file.lastPathComponent) names \(word)")
            }
        }
        #expect(!FileManager.default.fileExists(atPath: handoff.pilot.appendingPathComponent(PilotOutcome.filename).path))
    }
}
