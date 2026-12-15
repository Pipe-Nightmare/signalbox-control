import AppKit
import CryptoKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl
// MARK: - Helpers
private typealias F = PartitionFixture
private let tree = "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"
private let journalID = "unit-journal"
private let residualID = PartitionPlanner.residualIdentifier
/// The whole plan: two bundles, seven tests, two of them carved out. The residual keeps both bundles.
private func standardPlan(carve: Bool = true) -> GateReplay.Plan {
    GateReplay.Plan(repositoryKey: "fixture-repository", candidateTree: tree,
        bundles: ["ServiceTests": "ServiceTests.xctest", "ParserTests": "ParserTests.xctest"],
        tests: F.universe.map { .init(bundle: String($0.bundlePath.dropLast(7)), identifier: $0.testIdentifier) },
        carve: carve ? [.init(identifier: journalID, tests: ["ServiceTests/JournalTests/testReplay", "ServiceTests/JournalTests/testFence"])] : [])
}
private func sha(_ text: String) -> String { ResultCollector.sha256(Data(text.utf8)) }
/// Stands in for the Studio verifier's completeness adapter. It reads the request file Control wrote and answers
/// in the adapter's report schema, from the raw results it is told exist. Unless told otherwise, the raw result
/// of a partition is exactly its expected tests, all passed. A Worker's `claimed` values are never looked at.
final class VerifierDouble: GateAggregating, @unchecked Sendable {
    enum Raw { case cases([String: [String: String]]), unparseable, missing }
    var raw: [String: Raw] = [:]
    var tamper: ((inout [String: Any]) -> Void)?
    var failure: Error?
    var garbage = false
    private(set) var calls = 0
    private(set) var lastRequest = Data()
    private(set) var lastFile: URL?
    func report(request: URL, candidateTree: String, machine: UUID) throws -> Data {
        calls += 1
        if let failure { throw failure }
        if garbage { return Data("not a report".utf8) }
        let data = try Data(contentsOf: request)
        lastRequest = data; lastFile = request
        guard let document = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CocoaError(.coderInvalidValue) }
        let gate = document["gate"] as! [String: Any], candidate = document["candidate"] as! [String: Any]
        let required = document["required"] as! [[String: Any]], results = document["results"] as! [[String: Any]]
        var issues: [[String: Any]] = [], partitions: [[String: Any]] = []
        var executedTotal = 0, skippedTotal = 0, failedTotal = 0
        func note(_ issue: String, _ partition: String? = nil) {
            issues.append(["issue": issue, "partition_id": partition as Any? ?? NSNull(), "detail": NSNull()])
        }
        if machine.uuidString.lowercased() != document["verifier_machine_id"] as! String { note("not_studio_verifier") }
        else if candidateTree != candidate["tree"] as! String { note("candidate_mismatch") }
        else {
            if gate["scope"] as! String != "whole-plan" { note("scoped_selection") }
            let known = Set(required.map { $0["partition_id"] as! String })
            for entry in results where !known.contains(entry["partition_id"] as! String) { note("unexpected_partition", entry["partition_id"] as? String) }
            for item in required {
                let id = item["partition_id"] as! String
                let entries = results.filter { $0["partition_id"] as! String == id }
                var own: [String] = [], reads: [[String: Any]] = []
                func mark(_ issue: String) { if !own.contains(issue) { own.append(issue); note(issue, id) } }
                if entries.isEmpty { mark("missing_partition") }
                if entries.count > 1 { mark("duplicate_partition") }
                let expected = (item["expected_tests"] as! [[String: String]]).map { ($0["bundle"]!, $0["identifier"]!) }
                for entry in entries {
                    var mismatch: [String] = []
                    if (entry["generation"] as! NSNumber) != (item["generation"] as! NSNumber) { mismatch.append("stale_attempt") }
                    if entry["manifest_sha256"] as! String != item["manifest_sha256"] as! String { mismatch.append("manifest_mismatch") }
                    if entry["configuration"] as! String != item["configuration"] as! String { mismatch.append("configuration_mismatch") }
                    if !(entry["environment"] as! NSDictionary).isEqual(item["environment"]) { mismatch.append("environment_mismatch") }
                    if entry["candidate_tree"] as! String != candidateTree { mismatch.append("candidate_mismatch") }
                    if entry["plan"] as! String != gate["plan"] as! String { mismatch.append("plan_mismatch") }
                    guard mismatch.isEmpty else {
                        mismatch.forEach(mark)
                        reads.append(["read": false, "raw": NSNull(), "log_source": NSNull()])
                        continue
                    }
                    let path = entry["result_bundle"] as! String
                    var passing: [String: [String: String]] = [:]
                    for (bundle, identifier) in expected { passing[bundle, default: [:]][identifier] = "passed" }
                    var executed = 0, skipped = 0, failed = 0, status = "available"
                    switch raw[path] ?? .cases(passing) {
                    case .missing: mark("missing_results"); status = "missing"
                    case .unparseable: mark("unparseable_results"); status = "unparseable"
                    case .cases(let cases):
                        let actual = Set(cases.flatMap { bundle, tests in tests.keys.map { bundle + "|" + $0 } })
                        let wanted = Set(expected.map { $0.0 + "|" + $0.1 })
                        let outcomes = cases.values.flatMap(\.values)
                        failed = outcomes.filter { $0 == "failed" }.count
                        skipped = outcomes.filter { $0 == "skipped" }.count
                        executed = outcomes.count - skipped
                        if !wanted.isSubset(of: actual) { mark("missing_tests") }
                        if !actual.isSubset(of: wanted) { mark("unexpected_tests") }
                        if actual.isEmpty { mark("zero_tests") }
                        for tests in cases.values where !tests.isEmpty && tests.values.allSatisfy({ $0 == "skipped" }) { mark("all_skipped") }
                        if failed > 0 { mark("test_failure") }
                    }
                    reads.append(["read": true, "raw": ["status": status, "sha256": status == "available" ? sha("raw " + path) : NSNull()] as [String: Any],
                                  "log_source": ["status": "available", "sha256": sha("log " + path)], "executed": executed, "skipped": skipped, "failed": failed])
                    executedTotal += executed; skippedTotal += skipped; failedTotal += failed
                }
                partitions.append(["partition_id": id, "configuration": item["configuration"]!, "residual": item["residual"]!,
                    "generation": item["generation"]!, "manifest_sha256": item["manifest_sha256"]!,
                    "state": own.contains("test_failure") ? "failed" : own.isEmpty ? "complete" : "unable_to_verify", "issues": own, "results": reads])
            }
        }
        let verdict = issues.contains { $0["issue"] as? String == "test_failure" } ? "failed" : issues.isEmpty ? "complete" : "unable_to_verify"
        let digest = ResultCollector.sha256(data)
        var report: [String: Any] = [
            "schema_version": 1, "kind": "gate_aggregate_observation", "api": VerifierReport.api, "observed_at": 1_800_000_000,
            "machine": ["machine_id": machine.uuidString.lowercased()],
            "request_source": ["path": request.path, "status": "available", "sha256": digest],
            "candidate": candidate, "run_id": document["run_id"]!, "gate": gate,
            "verdict": verdict, "verdict_code": ["complete": 0, "failed": 1, "unable_to_verify": 2][verdict]!,
            "issues": issues, "partitions": partitions,
            "totals": ["required_partitions": required.count, "results": results.count, "executed_tests": executedTotal,
                       "skipped_tests": skippedTotal, "failed_tests": failedTotal],
            "candidate_receipt": NSNull(),
            "authority": ["proof_owner": "studio-verifier", "full_gate_proof": false, "pass_stamp_written": false,
                          "landing": false, "acceptance": false] as [String: Any],
        ]
        if verdict == "complete" {
            report["candidate_receipt"] = [
                "schema_version": 1, "api": VerifierReport.receiptAPI, "candidate": candidate, "run_id": document["run_id"]!,
                "verifier_machine_id": machine.uuidString.lowercased(), "plan": gate["plan"]!,
                "configurations": gate["configurations"]!, "bundles": gate["bundles"]!,
                "partitions": partitions.map { partition -> [String: Any] in
                    let read = (partition["results"] as! [[String: Any]])[0]
                    return ["partition_id": partition["partition_id"]!, "configuration": partition["configuration"]!,
                            "generation": partition["generation"]!, "manifest_sha256": partition["manifest_sha256"]!,
                            "raw_sha256": (read["raw"] as! [String: Any])["sha256"]!, "log_sha256": (read["log_source"] as! [String: Any])["sha256"]!,
                            "executed": read["executed"]!, "skipped": read["skipped"]!]
                },
                "executed_tests": executedTotal, "skipped_tests": skippedTotal, "request_sha256": digest,
                "observed_at": 1_800_000_000, "full_gate_proof": false, "pass_stamp_written": false,
            ] as [String: Any]
        }
        tamper?(&report)
        return try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
    }
}
private final class RefusingVerifier: VerifierReturn {
    struct Busy: Error {}
    var refuses = true
    private(set) var accepted: [CandidateReceipt] = []
    func accept(_ receipt: CandidateReceipt) throws { if refuses { throw Busy() }; accepted.append(receipt) }
}
/// One gate in an owned temporary directory: the plan file, the rig and the verifier double.
private final class Bench {
    let root: URL
    let evidence: URL
    let double = VerifierDouble()
    let rig: GateRig
    init(_ plan: GateReplay.Plan = standardPlan(), verifier: (any VerifierReturn)? = nil, only: [String] = [], aggregator: (any GateAggregating)? = nil) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("control-gate-" + UUID().uuidString).resolvingSymlinksInPath()
        evidence = root.appendingPathComponent("evidence")
        try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: true)
        try JSONEncoder().encode(plan).write(to: evidence.appendingPathComponent(GateReplay.planFile))
        rig = try GateRig(plan: plan, evidence: evidence, aggregator: aggregator ?? double, verifier: verifier, only: only)
    }
    deinit { try? FileManager.default.removeItem(at: root) }
    /// Every partition assigned, run, reported and collected, all passing.
    @discardableResult func finishAll() throws -> Bench {
        for index in rig.planned.indices { try rig.finish(index) }
        return self
    }
    func codes(_ evidence: GateEvidence, _ source: String) -> Set<String> { Set(evidence.issues.filter { $0.source == source }.map(\.code)) }
    func path(_ partition: String) -> String { partition + "/test.xcresult" }
}
private func altered(_ receipt: ResultReceipt, digest: ArtifactDigest? = nil, environment: ArtifactEnvironment? = nil, plan: String? = nil,
                     partition: String? = nil, tests: [ResultTest]? = nil) -> ResultReceipt {
    ResultReceipt(attempt: partition.map { AttemptIdentity(run: receipt.attempt.run, partitionID: $0, generation: receipt.attempt.generation) } ?? receipt.attempt,
        owner: receipt.owner, manifestDigest: digest ?? receipt.manifestDigest, candidateTree: receipt.candidateTree, plan: plan ?? receipt.plan,
        configuration: receipt.configuration, environment: environment ?? receipt.environment, parseState: receipt.parseState,
        bundlePaths: receipt.bundlePaths, tests: tests ?? receipt.tests)
}
private func fingerprint(_ root: URL) throws -> [String: String] {
    var records: [String: String] = [:]
    let manager = FileManager.default
    for relative in (manager.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []).sorted() {
        let path = root.path + "/" + relative
        let attributes = try manager.attributesOfItem(atPath: path)
        var digest = "-"
        if (attributes[.type] as? FileAttributeType) == .typeRegular { digest = ResultCollector.sha256(try Data(contentsOf: URL(fileURLWithPath: path))) }
        records[relative] = "\(attributes[.size] ?? 0)|\((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(digest)"
    }
    return records
}
private func object(_ data: Data?) throws -> [String: Any] {
    guard let data, let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CocoaError(.coderInvalidValue) }
    return value
}
func fixtureIntake(gate: GateDescription, request: Data, authority: URL, worker: MachineIdentity,
                   scenario: String) throws -> StudioIntake {
    let logs = authority.appendingPathComponent("logs")
    try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
    let owner = StudioIntake.Owner(machine_id: gate.verifier.installationID, boot_session_id: "fixture",
                                   pid: 42, process_start: "fixture-start")
    let ownerJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(owner))
    // The exporting intake run (claude-config S-110) is scoped to the plan's one configuration and the carve (S-108).
    let carved = try #require((try object(request)["required"] as? [[String: Any]])?
        .first { $0["residual"] as? Bool != true }?["partition_id"] as? String)
    let scope: (configuration: String?, partition: String?, generation: UInt64?) = switch scenario {
    case "scoped": (gate.configurations.first, carved, nil)
    case "scopedResidual": (gate.configurations.first, PartitionPlanner.residualIdentifier, nil)
    case "scopedConfiguration": ("Other", carved, nil)
    case "scopedGeneration": (gate.configurations.first, carved, 99)
    default: (nil, nil, nil)
    }
    let run = RunEnvelope(identity: gate.run, repository: RepositoryIdentity(key: gate.repositoryKey),
        candidateCommit: gate.candidateCommit, candidateTree: scenario == "changed" ? GateReplay.otherTree : gate.candidateTree,
        plan: gate.plan, configuration: scope.configuration, partitionID: scope.partition, attemptGeneration: scope.generation)
    let registration = try JSONSerialization.data(withJSONObject: [
        "registration_path": logs.path, "status": "available", "owner": ownerJSON,
        "envelope": try JSONSerialization.jsonObject(with: JSONEncoder().encode(run))
    ])
    let hash = ResultCollector.sha256(registration)
    try registration.write(to: logs.appendingPathComponent("run-envelope.json"))
    let nonce = sha("nonce")
    let challenge: [String: Any] = ["api": StudioIntake.api, "owner": ownerJSON, "registration_sha256": hash,
                                    "nonce": scenario == "replaced" ? sha("next") : nonce]
    try JSONSerialization.data(withJSONObject: challenge).write(to: logs.appendingPathComponent("intake.json"))
    var plan = try object(request)
    plan.removeValue(forKey: "results")
    if scenario == "plan" { plan.removeValue(forKey: "gate") }
    let required = try #require(plan["required"] as? [[String: Any]])
    var executors = [String: String]()
    for item in required {
        let machine = item["residual"] as? Bool == true ? gate.verifier : worker
        executors[try #require(item["partition_id"] as? String)] = machine.installationID.uuidString.lowercased()
    }
    let contract: [String: Any] = ["api": StudioIntake.api, "request": plan, "executors": executors, "authority_root": authority.path]
    return StudioIntake(logs: logs, authority: authority,
        owner: scenario == "foreign" ? .init(machine_id: owner.machine_id, boot_session_id: "fixture", pid: 41, process_start: "other") : owner,
        registrationSHA256: hash, nonce: nonce, plan: try JSONSerialization.data(withJSONObject: contract),
        isCurrent: { _, _, _, _ in scenario != "inactive" })
}

@Suite(.serialized) @MainActor struct GateEvidenceTests {
    @Test(arguments: ["valid", "foreign", "changed", "replaced", "plan", "inactive", "revoked",
                      "scoped", "scopedResidual", "scopedConfiguration", "scopedGeneration"])
    func onlyTheRegisteredVerifierCanReceiveTheExactRequestAndReport(_ scenario: String) throws {
        let bench = try Bench().finishAll()
        let gate = bench.rig.gate
        let commit = String(repeating: "b", count: 40)
        let registered = GateDescription(run: gate.run, repositoryKey: gate.repositoryKey, candidateCommit: commit,
            candidateTree: tree, plan: gate.plan, configurations: gate.configurations, bundlePathsByName: gate.bundlePathsByName,
            verifier: gate.verifier, evidenceRoot: bench.evidence)
        // GateRig exercises the reverse placement. Build the verifier packet for
        // an explicit Worker carve and Studio residual instead.
        var document = try object(bench.rig.collector.request().data)
        var results = try #require(document["results"] as? [[String: Any]])
        for index in results.indices {
            let machine = index == 0 ? F.worker : F.studio
            results[index]["executor"] = ["machine": machine.installationID.uuidString.lowercased(), "process": 42] as [String: Any]
        }
        document["results"] = results
        document["candidate"] = ["tree": tree, "commit": commit, "repository_key": gate.repositoryKey]
        let request = try JSONSerialization.data(withJSONObject: document)
        let folder = bench.evidence.appendingPathComponent("requests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let digest = ResultCollector.sha256(request)
        let file = folder.appendingPathComponent("gate-request-\(digest.prefix(16)).json")
        try request.write(to: file)
        let intake = try fixtureIntake(gate: registered, request: request, authority: bench.root.appendingPathComponent("authority"),
                                       worker: F.worker, scenario: scenario)
        if scenario == "revoked" { try intake.revoke() }
        let report = try bench.double.report(request: file, candidateTree: tree, machine: F.studio.installationID)
        let partitionIDs = [journalID, residualID]
        let bindings = Dictionary(uniqueKeysWithValues: partitionIDs.map {
            ($0, StudioReturn.Binding(stream: sha("stream"), log: sha("log"), outcome: "passed"))
        })
        let destination = StudioReturn(intake: intake, gate: registered, worker: F.worker,
                                       bindings: bindings, checkJournal: {})
        let current = intake.authority.appendingPathComponent("current.json")
        let returned = bench.evidence.appendingPathComponent("report.json")
        if scenario == "valid" || scenario == "scoped" {
            try destination.publish(digest: digest, report: report)
            #expect(try Data(contentsOf: returned) == report)
            #expect(try Data(contentsOf: bench.evidence.appendingPathComponent("request.json")) == request)
            let snapshot = try object(Data(contentsOf: current))
            #expect(snapshot["request_sha256"] as? String == digest)
            #expect(snapshot["nonce"] as? String == intake.nonce)
            #expect(snapshot["current"] as? Bool == true)
            #expect(throws: (any Error).self) { try destination.publish(digest: digest, report: report) }
            try intake.revoke()
            let revoked = try object(Data(contentsOf: current))
            #expect(revoked["current"] as? Bool == false)
        } else {
            #expect(throws: (any Error).self) { try destination.publish(digest: digest, report: report) }
            #expect(!FileManager.default.fileExists(atPath: returned.path))
        }
        #expect(!FileManager.default.fileExists(atPath: bench.root.appendingPathComponent("pass-stamp").path))
    }

    @Test func pairedEvidenceChecksOrderOwnerManifestAndCurrentAuthorityBeforePublication() throws {
        let bench = try Bench(), rig = bench.rig
        let id = try rig.start(0)
        let receipt = rig.receipt(id, 0)
        let assignment = AttemptAssignment(identity: id, owner: receipt.owner)
        let run = UnitRun(dispatcher: rig.dispatcher,
            residual: SelectedPartition(partition: rig.planned[1].manifest.partition, expectedTests: []),
            collector: rig.collector, assignment: assignment)
        let session = ProductSession(controller: id.run.controller, presentationID: UUID(), worker: receipt.owner.machine)
        let resource = ResourceIdentity(machine: receipt.owner.machine, poolKind: "simulator", localResourceID: UUID().uuidString)
        let product = ProductOffer(session: session, manifest: rig.planned[0].manifest,
            evidence: F.evidence(for: rig.planned[0]), byteCount: 1, packageDigest: ArtifactDigest(content: Data([123])))
        let frame = ControlFrame(version: ProtocolVersion(minor: 4), requestID: UUID(), operation: .productOffer(product))
        let transfer = try ProductTransfer(request: ControlFrameCodec.encode(frame), session: session)
        let order = JournaledOrder(requestID: UUID(), value: UnitOrder(
            binding: AdmissionBinding(attempt: id, backendAttemptID: UUID(), resource: resource),
            acknowledgement: try transfer.acknowledgement(for: receipt.manifestDigest, source: .cacheHit),
            candidateTree: receipt.candidateTree, plan: receipt.plan, configuration: receipt.configuration,
            partition: rig.planned[0].manifest.partition))
        let raw = Data([123])
        func start(_ value: ResultReceipt, assigned: AttemptAssignment, path: String = "a.xcresult",
                   size: UInt64 = 1) throws -> EvidenceIntake {
            let offer = EvidenceOffer(orderID: order.requestID, receipt: value,
                result: EvidenceStream(path: path, byteCount: size, digest: ArtifactDigest(content: raw)),
                log: EvidenceStream(path: "empty.log", byteCount: 0, digest: ArtifactDigest(content: Data())))
            let bytes = try ControlFrameCodec.encode(ControlFrame(version: ProtocolVersion(minor: 6),
                requestID: UUID(), operation: .evidenceOffer(offer)))
            return try EvidenceIntake(request: bytes, order: order, assignment: assigned,
                                      environment: receipt.environment, root: bench.evidence)
        }
        let before = try fingerprint(bench.evidence)
        #expect(throws: EvidenceRejection.mismatch) {
            try start(altered(receipt, digest: ArtifactDigest(content: raw)), assigned: assignment)
        }
        #expect(throws: EvidenceRejection.mismatch) {
            try start(receipt, assigned: AttemptAssignment(identity: id, owner: F.workerOwner))
        }
        #expect(throws: FrameRejection.malformed) { try start(receipt, assigned: assignment, path: "../a.xcresult") }
        #expect(throws: FrameRejection.malformed) { try start(receipt, assigned: assignment, size: (4 << 30) + 1) }
        #expect(try fingerprint(bench.evidence) == before)
        let intake = try start(receipt, assigned: assignment)
        try intake.append(raw, session: session)
        _ = rig.dispatcher.lost(receipt.owner.machine)
        #expect(throws: EvidenceRejection.fenced) { try intake.checkpoint(session: session, run: run) }
        #expect(!intake.published && rig.collector.received.isEmpty)
    }

    // MARK: A complete gate
    @Test func completeNonoverlappingCurrentEvidenceYieldsTheVerifiersReceiptAndReturnsItOnce() throws {
        let bench = try Bench().finishAll()
        let evidence = bench.rig.evaluate()
        #expect(evidence.verdict == .complete && evidence.verdict.rawValue == 0 && evidence.issues.isEmpty && evidence.structured == .passed)
        let receipt = try #require(evidence.receipt)
        #expect(receipt.api == "verifier-gate-candidate-receipt-v1" && receipt.candidateTree == tree && receipt.plan == "Unit")
        #expect(receipt.run == F.run.runID.uuidString.lowercased() && receipt.configurations == ["Debug"] && receipt.bundles == ["ParserTests", "ServiceTests"])
        #expect(receipt.partitions.map(\.partition) == [journalID, residualID] && receipt.partitions.allSatisfy { $0.generation == 1 })
        #expect(receipt.partitions.map(\.manifestDigest) == bench.rig.planned.map(\.manifestDigest.sha256))
        #expect(receipt.executedTests == 7 && receipt.skippedTests == 0 && receipt.partitions.map(\.executed) == [2, 5])
        // The receipt is the verifier's own bytes, bound to exactly the request Control wrote.
        #expect(receipt.requestDigest == ResultCollector.sha256(bench.double.lastRequest) && evidence.requestDigest == receipt.requestDigest)
        #expect(receipt.reportDigest == ResultCollector.sha256(receipt.document) && !receipt.fullGateProof && !receipt.passStampWritten)
        #expect(try object(receipt.document)["verdict"] as? String == "complete")
        #expect(evidence.handoff == .returned && bench.rig.held.receipts == [receipt])
        #expect(evidence.partitions.map(\.state) == ["complete", "complete"] && evidence.partitions.map(\.read) == [1, 1])
        #expect(evidence.partitions[1].residual && evidence.partitions[0].rawDigest == String(sha("raw " + bench.path(journalID)).prefix(12)))
        // Asking again changes nothing and hands the same evidence over only once.
        let again = bench.rig.evaluate()
        #expect(again.verdict == .complete && again.handoff == .returned && bench.rig.held.receipts.count == 1 && bench.double.calls == 2)
        let content = GateContent(evidence, gate: bench.rig.gate)
        #expect(content.testsPassed == "yes" && content.verdict == "complete" && content.verdictCode == 0 && content.handoff == "returned")
        #expect(content.gatePassed == "notEstablished" && content.landed == "notEstablished" && content.accepted == "notEstablished")
        #expect(!content.fullGateProof && !content.passStampWritten && content.receipt?.partitions == 2 && content.receipt?.executed == 7)
        #expect(content.candidate == "a1b2c3d4e5f6" && content.run == "44444444" && content.notices.isEmpty)
    }
    @Test func theRequestNamesBundlesAsTheRawResultDoesAndTheResidualExcludesExactlyWhatWasCarved() throws {
        let bench = try Bench().finishAll()
        let built = bench.rig.collector.request()
        #expect(built.issues.isEmpty && built.data == bench.rig.collector.request().data)
        let request = try object(built.data)
        #expect(request["schema_version"] as? Int == 1 && request["kind"] as? String == "gate_aggregate_request")
        #expect(request["verifier_machine_id"] as? String == "11111111-1111-1111-1111-111111111111")
        #expect(request["run_id"] as? String == "44444444-4444-4444-4444-444444444444" && request["evidence_root"] as? String == bench.evidence.path)
        let candidate = try #require(request["candidate"] as? [String: Any])
        #expect(candidate["tree"] as? String == tree && candidate["repository_key"] as? String == "fixture-repository" && candidate["commit"] is NSNull)
        let gate = try #require(request["gate"] as? [String: Any])
        #expect(gate["scope"] as? String == "whole-plan" && gate["plan"] as? String == "Unit" && gate["test_configuration"] is NSNull)
        #expect(gate["bundles"] as? [String] == ["ParserTests", "ServiceTests"] && gate["configurations"] as? [String] == ["Debug"] && (gate["only"] as? [String])?.isEmpty == true)
        let required = try #require(request["required"] as? [[String: Any]])
        #expect(required.map { $0["partition_id"] as? String } == [journalID, residualID] && required.allSatisfy { $0["kind"] as? String == "unit" })
        let carved = [["bundle": "ServiceTests", "identifier": "ServiceTests/JournalTests/testReplay"], ["bundle": "ServiceTests", "identifier": "ServiceTests/JournalTests/testFence"]]
        #expect(required[0]["expected_tests"] as? [[String: String]] == carved && required[0]["residual"] as? Bool == false)
        #expect((required[0]["excluded_tests"] as? [[String: String]])?.isEmpty == true && required[0]["bundles"] as? [String] == ["ServiceTests"])
        // The residual covers both bundles and excludes exactly the carved tests, as bundle and identifier.
        #expect(required[1]["residual"] as? Bool == true && required[1]["bundles"] as? [String] == ["ParserTests", "ServiceTests"])
        #expect(Set((required[1]["excluded_tests"] as? [[String: String]]) ?? []) == Set(carved) && (required[1]["expected_tests"] as? [[String: String]])?.count == 5)
        #expect(required[1]["generation"] as? Int == 1 && required[1]["manifest_sha256"] as? String == bench.rig.planned[1].manifestDigest.sha256)
        #expect((required[1]["environment"] as? [String: Any])?["xcodeBuild"] as? String == "18C99")
        let results = try #require(request["results"] as? [[String: Any]])
        #expect(results.count == 2 && results[1]["result_bundle"] as? String == "unit-residual/test.xcresult" && results[1]["log"] as? String == "unit-residual/test.log")
        #expect(results[1]["candidate_tree"] as? String == tree && results[1]["generation"] as? Int == 1)
        #expect((results[1]["environment"] as? NSDictionary)?.isEqual(required[1]["environment"]) == true)
        // A Worker's own account travels only as an echo.
        #expect((results[1]["claimed"] as? [String: Any])?["passed"] as? Int == 5 && (results[1]["executor"] as? [String: Any])?["process"] as? Int == 5200)
        // Every other work kind keeps its own name, which the verifier refuses.
        let ui = F.planned(ArtifactPartition(identifier: "ui", kind: .simulatorUI, bundlePaths: ["ServiceTests.xctest"], testIdentifiers: ["t"]), candidate: tree)
        let odd = ResultCollector(gate: bench.rig.gate, required: [RequiredResultPartition(manifest: ui.manifest, manifestDigest: ui.manifestDigest,
            currentAttempt: AttemptIdentity(run: F.run, partitionID: "ui", generation: 1),
            expectedTests: [ResultTestIdentity(bundlePath: "ServiceTests.xctest", testIdentifier: "t")])], aggregator: bench.double, verifier: HeldReceipts(), requests: bench.root)
        #expect(((try object(odd.request().data)["required"] as? [[String: Any]])?[0])?["kind"] as? String == "simulatorUI")
    }
    // MARK: Unable to verify
    @Test func aMissingPartitionOrAMissingRawResultIsUnableToVerifyAndReturnsNothing() throws {
        let absent = try Bench()
        try absent.rig.finish(0); try absent.rig.start(1)
        let first = absent.rig.evaluate()
        #expect(first.verdict == .unableToVerify && first.verdict.rawValue == 2 && first.receipt == nil && first.handoff == .notOffered)
        #expect(absent.codes(first, "authority") == ["missingPartition"] && absent.codes(first, "verifier") == ["missing_partition"])
        #expect(first.issues.allSatisfy { $0.partition == residualID && $0.family == "missing" } && absent.rig.held.receipts.isEmpty)
        #expect(first.partitions.map(\.state) == ["complete", "unableToVerify"] && first.partitions[1].received == 0)
        // Every receipt arrived and reads as passed, but one raw result is not there. Counts cannot stand in for it.
        let unread = try Bench().finishAll()
        unread.double.raw[unread.path(residualID)] = .missing
        let second = unread.rig.evaluate()
        #expect(second.structured == .passed && second.verdict == .unableToVerify && second.receipt == nil && unread.rig.held.receipts.isEmpty)
        #expect(unread.codes(second, "verifier") == ["missing_results"] && unread.codes(second, "authority").isEmpty)
        #expect(second.partitions[1].rawDigest == nil && second.partitions[1].executed == 0)
        #expect(GateContent(second, gate: unread.rig.gate).testsPassed == "unknown")
    }
    @Test func aParseFailureAnAbsentVerifierOrAnUnreadableReportIsUnableToVerify() throws {
        let unparseable = try Bench().finishAll()
        unparseable.double.raw[unparseable.path(journalID)] = .unparseable
        let raw = unparseable.rig.evaluate()
        #expect(raw.verdict == .unableToVerify && unparseable.codes(raw, "verifier") == ["unparseable_results"] && raw.issues[0].family == "unreadable")
        // The Worker's own parse failure is inconclusive to Core and leaves nothing to trust.
        let claimed = try Bench()
        let attempt = try claimed.rig.start(0)
        claimed.rig.deliver(claimed.rig.receipt(attempt, 0, parse: .unparseable)); try claimed.rig.finish(1)
        let worker = claimed.rig.evaluate()
        #expect(worker.verdict == .unableToVerify && worker.receipt == nil && !claimed.codes(worker, "authority").isEmpty)
        let failures: [Error] = [GateAggregationError.timedOut, GateAggregationError.failed(2), GateAggregationError.outputTooLarge, CocoaError(.fileNoSuchFile)]
        for failure in failures {
            let bench = try Bench().finishAll()
            bench.double.failure = failure
            let evidence = bench.rig.evaluate()
            #expect(evidence.verdict == .unableToVerify && evidence.receipt == nil && bench.codes(evidence, "control") == ["verifier_unavailable"])
            #expect(evidence.issues[0].family == "verifier" && evidence.partitions.allSatisfy { $0.state == "unableToVerify" && $0.read == 0 })
            #expect(evidence.requestDigest != nil && bench.rig.held.receipts.isEmpty)
        }
        let garbled = try Bench().finishAll()
        garbled.double.garbage = true
        let unreadable = garbled.rig.evaluate()
        #expect(unreadable.verdict == .unableToVerify && garbled.codes(unreadable, "control") == ["report_untrusted"] && unreadable.receipt == nil)
    }
    @Test func aChangedCandidateProductOrEnvironmentIsNeverReadAndNeverCompletes() throws {
        let other = ArtifactDigest(content: Data("another product".utf8))
        let environment = ArtifactEnvironment(sdk: "iphonesimulator", architecture: "arm64", xcodeVersion: "27.3", xcodeBuild: "18D01", verifierVersion: "fixture-verifier")
        let cases: [(String, String, (GateRig, AttemptIdentity) -> ResultReceipt)] = [
            ("candidate_mismatch", "candidateMismatch", { $0.receipt($1, 1, tree: GateReplay.otherTree) }),
            ("manifest_mismatch", "manifestMismatch", { altered($0.receipt($1, 1), digest: other) }),
            ("environment_mismatch", "environmentMismatch", { altered($0.receipt($1, 1), environment: environment) }),
            ("plan_mismatch", "planMismatch", { altered($0.receipt($1, 1), plan: "Smoke") }),
        ]
        for (verifier, authority, make) in cases {
            let bench = try Bench()
            try bench.rig.finish(0)
            let attempt = try bench.rig.start(1)
            #expect(bench.rig.deliver(make(bench.rig, attempt)) == .recorded)
            let evidence = bench.rig.evaluate()
            #expect(evidence.verdict == .unableToVerify && evidence.receipt == nil && bench.rig.held.receipts.isEmpty, Comment(rawValue: verifier))
            #expect(bench.codes(evidence, "verifier") == [verifier] && bench.codes(evidence, "authority") == [authority])
            #expect(evidence.issues.allSatisfy { $0.family == "changed" })
            // Evidence bound to something else is not read: neither its pass nor its failure counts here.
            #expect(evidence.partitions[1].received == 1 && evidence.partitions[1].read == 0 && evidence.partitions[1].rawDigest == nil)
        }
        // A result from a replaced generation is stale to both checks.
        let stale = try Bench().finishAll()
        let old = stale.rig.collector.received[1].receipt
        let moved = ResultCollector(gate: stale.rig.gate, required: stale.rig.planned.map { planned in
            RequiredResultPartition(manifest: planned.manifest, manifestDigest: planned.manifestDigest,
                currentAttempt: AttemptIdentity(run: F.run, partitionID: planned.identifier, generation: planned.identifier == residualID ? 2 : 1),
                expectedTests: old.attempt.partitionID == planned.identifier ? old.tests.map(\.identity) : stale.rig.collector.received[0].receipt.tests.map(\.identity))
        }, aggregator: stale.double, verifier: stale.rig.held, requests: stale.root)
        stale.rig.collector.received.forEach { moved.receive($0) }
        let late = moved.evaluate(authority: stale.rig.dispatcher.snapshot())
        #expect(late.verdict == .unableToVerify && late.issues.contains { $0.code == "stale_attempt" && $0.family == "stale" } && stale.rig.held.receipts.isEmpty)
    }
    @Test func duplicateUnexpectedZeroAndAllSkippedCoverageKeepTheVerifiersOwnSemantics() throws {
        // A retry never replaces what already arrived: two results for one partition are both read and neither wins.
        let twice = try Bench()
        try twice.rig.finish(0)
        let attempt = try twice.rig.finish(1)
        twice.rig.deliver(twice.rig.receipt(attempt, 1))
        let duplicate = twice.rig.evaluate()
        #expect(duplicate.verdict == .unableToVerify && duplicate.receipt == nil && twice.codes(duplicate, "verifier") == ["duplicate_partition"])
        #expect(twice.codes(duplicate, "authority") == ["duplicatePartition"] && duplicate.partitions[1].received == 2 && duplicate.partitions[1].read == 2)
        #expect(duplicate.partitions[1].rawDigest == nil && duplicate.issues.allSatisfy { $0.family == "duplicate" })
        // A result nobody asked for.
        let extra = try Bench().finishAll()
        extra.rig.collector.receive(ReceivedResult(receipt: altered(extra.rig.collector.received[0].receipt, partition: "unit-stray"),
                                                   resultBundle: "unit-stray/test.xcresult", log: "unit-stray/test.log"))
        let unexpected = extra.rig.evaluate()
        #expect(unexpected.verdict == .unableToVerify && extra.codes(unexpected, "verifier") == ["unexpected_partition"] && extra.codes(unexpected, "authority") == ["unexpectedPartition"])
        #expect(unexpected.issues.allSatisfy { $0.partition == "unit-stray" && $0.family == "unexpected" })
        // Raw results that ran nothing, skipped everything, or ran a test nobody expected.
        let shapes: [(VerifierDouble.Raw, Set<String>)] = [
            (.cases([:]), ["missing_tests", "zero_tests"]),
            (.cases(["ServiceTests": ["ServiceTests/JournalTests/testReplay": "skipped", "ServiceTests/JournalTests/testFence": "skipped"]]), ["all_skipped"]),
            (.cases(["ServiceTests": ["ServiceTests/JournalTests/testReplay": "passed", "ServiceTests/JournalTests/testFence": "passed", "ServiceTests/New/testAdded": "passed"]]), ["unexpected_tests"]),
            (.cases(["ServiceTests": ["ServiceTests/JournalTests/testReplay": "passed"]]), ["missing_tests"]),
        ]
        for (raw, codes) in shapes {
            let bench = try Bench().finishAll()
            bench.double.raw[bench.path(journalID)] = raw
            let evidence = bench.rig.evaluate()
            #expect(evidence.verdict == .unableToVerify && evidence.receipt == nil && bench.rig.held.receipts.isEmpty)
            #expect(bench.codes(evidence, "verifier") == codes, Comment(rawValue: codes.sorted().joined(separator: ",")))
        }
    }
    @Test func aWorkersOwnCountsNeverStandInForTheRawEvidence() throws {
        // The Worker says every test passed. The raw result shows one of them was skipped: complete on its own
        // terms, but not what was reported, so nothing is returned.
        let bench = try Bench().finishAll()
        bench.double.raw[bench.path(journalID)] = .cases(["ServiceTests": ["ServiceTests/JournalTests/testReplay": "passed", "ServiceTests/JournalTests/testFence": "skipped"]])
        let evidence = bench.rig.evaluate()
        #expect(evidence.structured == .passed && evidence.verdict == .unableToVerify && evidence.receipt == nil && bench.rig.held.receipts.isEmpty)
        #expect(bench.codes(evidence, "control") == ["evidence_disagrees"] && evidence.issues[0].family == "disagreement")
        #expect(evidence.issues[0].detail == "raw 6/1, receipts 7/0")
        // The claim is in the request only as an echo; the same request with honest raw evidence is complete.
        #expect((try object(bench.double.lastRequest)["results"] as? [[String: Any]])?.allSatisfy { $0["claimed"] != nil } == true)
    }
    // MARK: An actual failure
    @Test func anActualFailureStaysFailedWhateverElseIsMissingOrClaimed() throws {
        let failing: VerifierDouble.Raw = .cases(["ServiceTests": ["ServiceTests/JournalTests/testReplay": "failed", "ServiceTests/JournalTests/testFence": "passed"]])
        // Reported failed and failed in the raw result.
        let honest = try Bench()
        try honest.rig.finish(0, outcomes: honest.rig.oneFailure(0)); try honest.rig.finish(1)
        honest.double.raw[honest.path(journalID)] = failing
        let both = honest.rig.evaluate()
        #expect(both.verdict == .failed && both.verdict.rawValue == 1 && both.receipt == nil && both.handoff == .notOffered && honest.rig.held.receipts.isEmpty)
        #expect(honest.codes(both, "verifier") == ["test_failure"] && honest.codes(both, "authority") == ["testFailure"] && both.structured == .failed)
        #expect(both.partitions.map(\.state) == ["failed", "complete"] && both.partitions[0].failed == 1)
        #expect(GateContent(both, gate: honest.rig.gate).testsPassed == "failed")
        // The Worker says passed; the raw result has a failure. The Worker's word does not turn it green.
        let lying = try Bench().finishAll()
        lying.double.raw[lying.path(journalID)] = failing
        let raw = lying.rig.evaluate()
        #expect(raw.structured == .passed && raw.verdict == .failed && raw.receipt == nil && lying.rig.held.receipts.isEmpty)
        // A failure the attempt authority recorded is never turned green by evidence that looks clean.
        let recorded = try Bench()
        try recorded.rig.finish(0, outcomes: recorded.rig.oneFailure(0)); try recorded.rig.finish(1)
        let kept = recorded.rig.evaluate()
        #expect(kept.verdict == .failed && kept.receipt == nil && recorded.codes(kept, "verifier").isEmpty && recorded.rig.held.receipts.isEmpty)
        // A failure beside missing coverage is still a failure, not merely unable to verify.
        let partial = try Bench()
        try partial.rig.finish(0, outcomes: partial.rig.oneFailure(0)); try partial.rig.start(1)
        partial.double.raw[partial.path(journalID)] = failing
        let narrowed = partial.rig.evaluate()
        #expect(narrowed.verdict == .failed && partial.codes(narrowed, "verifier") == ["test_failure", "missing_partition"])
        // Even when the verifier cannot be reached at all.
        partial.double.failure = GateAggregationError.timedOut
        #expect(partial.rig.evaluate().verdict == .failed)
    }
    // MARK: Trusting the report
    @Test func aReportThatIsNotTheAnswerToThisRequestOrClaimsProofIsRefused() throws {
        func receipt(_ report: inout [String: Any], _ change: (inout [String: Any]) -> Void) {
            var value = report["candidate_receipt"] as! [String: Any]; change(&value); report["candidate_receipt"] = value
        }
        func authority(_ key: String) -> (inout [String: Any]) -> Void {
            { report in var value = report["authority"] as! [String: Any]; value[key] = true; report["authority"] = value }
        }
        let tampers: [(String, (inout [String: Any]) -> Void)] = [
            ("authority", authority("full_gate_proof")), ("authority", authority("pass_stamp_written")),
            ("authority", authority("landing")), ("authority", authority("acceptance")),
            ("authority", { report in var value = report["authority"] as! [String: Any]; value["proof_owner"] = "control"; report["authority"] = value }),
            ("schema", { $0["schema_version"] = 2 }), ("schema", { $0["kind"] = "studio_observation" }), ("schema", { $0["api"] = "verifier-gate-aggregate-v2" }),
            ("machine", { $0["machine"] = ["machine_id": "22222222-2222-2222-2222-222222222222"] }),
            ("request", { $0["request_source"] = ["status": "available", "sha256": String(repeating: "0", count: 64)] }),
            ("request", { $0["request_source"] = ["status": "unavailable", "sha256": NSNull()] as [String: Any] }),
            ("verdict", { $0["verdict_code"] = 2 }), ("verdict", { $0["verdict"] = "passed" }),
            ("receipt", { $0["candidate_receipt"] = NSNull() }), ("receipt", { $0["verdict"] = "failed"; $0["verdict_code"] = 1 }),
            ("candidate", { $0["candidate"] = ["repository_key": "fixture-repository", "tree": GateReplay.otherTree] }),
            ("run", { $0["run_id"] = "55555555-5555-5555-5555-555555555555" }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["full_gate_proof"] = true } }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["pass_stamp_written"] = true } }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["request_sha256"] = String(repeating: "0", count: 64) } }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["api"] = "something-else" } }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["run_id"] = "55555555-5555-5555-5555-555555555555" } }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["verifier_machine_id"] = "22222222-2222-2222-2222-222222222222" } }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["plan"] = "Smoke" } }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["bundles"] = ["ServiceTests"] } }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["configurations"] = ["Release"] } }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["candidate"] = ["repository_key": "another", "tree": tree] } }),
            ("receipt not bound to this gate", { receipt(&$0) { $0["partitions"] = Array(($0["partitions"] as! [[String: Any]]).prefix(1)) } }),
            ("receipt not bound to this gate", { receipt(&$0) { value in
                var partitions = value["partitions"] as! [[String: Any]]; partitions[1]["generation"] = 2; value["partitions"] = partitions } }),
            ("receipt not bound to this gate", { receipt(&$0) { value in
                var partitions = value["partitions"] as! [[String: Any]]; partitions[0]["raw_sha256"] = "unread"; value["partitions"] = partitions } }),
            ("receipt not bound to this gate", { receipt(&$0) { value in
                var partitions = value["partitions"] as! [[String: Any]]; partitions[1] = partitions[0]; value["partitions"] = partitions } }),
        ]
        for (doubt, tamper) in tampers {
            let bench = try Bench().finishAll()
            bench.double.tamper = tamper
            let evidence = bench.rig.evaluate()
            #expect(evidence.receipt == nil && evidence.handoff == .notOffered && bench.rig.held.receipts.isEmpty, Comment(rawValue: doubt))
            #expect(evidence.verdict == .unableToVerify && bench.codes(evidence, "control") == ["report_untrusted"], Comment(rawValue: doubt))
            #expect(evidence.issues.first { $0.code == "report_untrusted" }?.detail?.contains(doubt) == true, Comment(rawValue: doubt))
        }
        // A report missing a required key is not a report.
        let partial = try Bench().finishAll()
        partial.double.tamper = { $0["authority"] = nil }
        #expect(partial.rig.evaluate().issues.map(\.detail) == ["unreadable report"])
    }
    @Test func aScopedSelectionCanFailButNeverCompletes() throws {
        let bench = try Bench(only: ["ServiceTests/JournalTests"]).finishAll()
        let evidence = bench.rig.evaluate()
        #expect((try object(bench.double.lastRequest)["gate"] as? [String: Any])?["scope"] as? String == "scoped")
        #expect(evidence.verdict == .unableToVerify && evidence.receipt == nil && bench.codes(evidence, "verifier") == ["scoped_selection"])
        #expect(evidence.issues[0].family == "scoped" && bench.rig.held.receipts.isEmpty && !bench.rig.gate.isWholePlan)
        var configured = bench.rig.gate
        configured.only = []; configured.testConfiguration = "Debug"
        #expect(!configured.isWholePlan)
    }
    @Test func aBundleWithoutAVerifiedNameIsNeverGuessedAndAnUnassignedExclusionIsRefused() throws {
        let bench = try Bench().finishAll()
        var unnamed = bench.rig.gate
        unnamed = GateDescription(run: unnamed.run, repositoryKey: unnamed.repositoryKey, candidateTree: tree, plan: "Unit", configurations: ["Debug"],
                                  bundlePathsByName: ["ServiceTests": "ServiceTests.xctest"], verifier: unnamed.verifier, evidenceRoot: bench.evidence)
        let required = bench.rig.planned.enumerated().map { index, planned in
            RequiredResultPartition(manifest: planned.manifest, manifestDigest: planned.manifestDigest,
                currentAttempt: AttemptIdentity(run: F.run, partitionID: planned.identifier, generation: 1),
                expectedTests: bench.rig.collector.received[index].receipt.tests.map(\.identity))
        }
        let collector = ResultCollector(gate: unnamed, required: required, aggregator: bench.double, verifier: bench.rig.held, requests: bench.root)
        bench.rig.collector.received.forEach { collector.receive($0) }
        let evidence = collector.evaluate(authority: bench.rig.dispatcher.snapshot())
        // Nothing is sent to the verifier: the request cannot be written without guessing a name.
        #expect(collector.request().data == nil && bench.double.calls == 0 && evidence.requestDigest == nil)
        #expect(evidence.verdict == .unableToVerify && evidence.receipt == nil && Set(evidence.issues.map(\.code)) == ["bundle_unmapped"])
        #expect(evidence.issues.allSatisfy { $0.family == "mapping" && $0.detail == "ParserTests.xctest" })
        // Two names for one path are as bad as none.
        let doubled = GateDescription(run: F.run, repositoryKey: "r", candidateTree: tree, plan: "Unit", configurations: ["Debug"],
            bundlePathsByName: ["ServiceTests": "ServiceTests.xctest", "Alias": "ServiceTests.xctest", "ParserTests": "ParserTests.xctest"],
            verifier: F.studio, evidenceRoot: bench.evidence)
        #expect(ResultCollector(gate: doubled, required: required, aggregator: bench.double, verifier: bench.rig.held, requests: bench.root).request().data == nil)
        // A residual that excludes a test no other partition was assigned would let that test run nowhere.
        let orphan = F.planned(ArtifactPartition(identifier: residualID, kind: .simulatorUnit, bundlePaths: ["ParserTests.xctest", "ServiceTests.xctest"],
            testIdentifiers: [], excludedTestIdentifiers: ["ServiceTests/JournalTests/testReplay", "ServiceTests/JournalTests/testFence", "ServiceTests/Gone/testLost"],
            isResidual: true), candidate: tree)
        let lost = ResultCollector(gate: bench.rig.gate, required: [required[0], RequiredResultPartition(manifest: orphan.manifest, manifestDigest: orphan.manifestDigest,
            currentAttempt: required[1].currentAttempt, expectedTests: required[1].expectedTests)], aggregator: bench.double, verifier: bench.rig.held, requests: bench.root)
        let refused = lost.evaluate(authority: bench.rig.dispatcher.snapshot())
        #expect(refused.verdict == .unableToVerify && refused.receipt == nil && refused.issues.contains { $0.code == "residual_excludes_unassigned" && $0.detail == "ServiceTests/Gone/testLost" && $0.family == "requirements" })
        #expect(bench.rig.held.receipts.isEmpty)
    }
    @Test func malformedWorkerFieldsStayOutOfTheRequestButStillCountAndTheHistoryIsBounded() throws {
        let good = try Bench().finishAll().rig.collector.received[0]
        #expect(ResultCollector.isUsable(good))
        for (bundle, log) in [("../escape/test.xcresult", "a/test.log"), ("a/test.result", "a/test.log"), ("a/test.xcresult", "a/test.txt"),
                              ("/abs/test.xcresult", "a/test.log"), ("a/./test.xcresult", "a/test.log"), ("a/test.xcresult", "a\u{7}/test.log"),
                              (String(repeating: "a", count: 4090) + ".xcresult", "a/test.log")] {
            #expect(!ResultCollector.isUsable(ReceivedResult(receipt: good.receipt, resultBundle: bundle, log: log)), Comment(rawValue: bundle + " " + log))
        }
        for receipt in [altered(good.receipt, plan: " "), altered(good.receipt, plan: String(repeating: "p", count: 1025)), altered(good.receipt, plan: "a\nb"),
                        altered(good.receipt, partition: "")] {
            #expect(!ResultCollector.isUsable(ReceivedResult(receipt: receipt, resultBundle: good.resultBundle, log: good.log)))
        }
        // A failing result whose evidence path is malformed is left out of the request, and its failure still counts.
        let bench = try Bench()
        let attempt = try bench.rig.start(0)
        let failing = bench.rig.receipt(attempt, 0, outcomes: bench.rig.oneFailure(0))
        _ = bench.rig.dispatcher.collect(failing)
        #expect(bench.rig.collector.receive(ReceivedResult(receipt: failing, resultBundle: "../escape/test.xcresult", log: "unit-journal/test.log")) == .recordedUnusable)
        try bench.rig.finish(1)
        let evidence = bench.rig.evaluate()
        #expect((try object(bench.double.lastRequest)["results"] as? [[String: Any]])?.map { $0["partition_id"] as? String } == [residualID])
        #expect(evidence.verdict == .failed && bench.codes(evidence, "control") == ["malformed_result"] && bench.codes(evidence, "verifier") == ["missing_partition"])
        #expect(evidence.issues.first { $0.code == "malformed_result" }?.family == "unreadable")
        // The history holds what the verifier's request can carry and no more; an overflow can never complete.
        let full = try Bench().finishAll()
        for _ in 0..<(ResultCollector.historyLimit - 2) { #expect(full.rig.collector.receive(good) == .recorded) }
        #expect(full.rig.collector.receive(good) == .historyFull && full.rig.collector.received.count == ResultCollector.historyLimit)
        #expect(full.rig.collector.request().issues.map(\.code) == ["history_overflow"])
        #expect(full.rig.evaluate().verdict == .unableToVerify)
    }
    // MARK: Handing the receipt back
    @Test func aReceiptTheVerifierDidNotTakeIsNotReportedAsReturnedAndIsOfferedAgain() throws {
        let verifier = RefusingVerifier()
        let bench = try Bench(verifier: verifier).finishAll()
        let first = bench.rig.evaluate()
        #expect(first.verdict == .complete && first.receipt != nil && first.handoff == .failed && verifier.accepted.isEmpty)
        #expect(GateContent(first, gate: bench.rig.gate).handoff == "failed")
        verifier.refuses = false
        let second = bench.rig.evaluate()
        #expect(second.handoff == .returned && verifier.accepted.count == 1 && verifier.accepted[0].requestDigest == first.receipt?.requestDigest)
        #expect(bench.rig.evaluate().handoff == .returned && verifier.accepted.count == 1)
        let held = HeldReceipts()
        try held.accept(try #require(first.receipt))
        #expect(held.receipts.count == 1)
    }
    @Test func controlWritesOnlyItsOwnRequestAndNeverAPassStampOrEvidence() throws {
        let bench = try Bench()
        // A stand-in pass-stamp directory and raw evidence beside the gate: neither may change.
        let stamps = bench.root.appendingPathComponent("verify-pass")
        try FileManager.default.createDirectory(at: stamps, withIntermediateDirectories: true)
        for id in [journalID, residualID] {
            try FileManager.default.createDirectory(at: bench.evidence.appendingPathComponent(id + "/test.xcresult"), withIntermediateDirectories: true)
            try Data("** TEST EXECUTE SUCCEEDED **\n".utf8).write(to: bench.evidence.appendingPathComponent(id + "/test.log"))
        }
        let before = try fingerprint(bench.root)
        try bench.finishAll()
        let evidence = bench.rig.evaluate()
        _ = bench.rig.evaluate()
        #expect(evidence.verdict == .complete && evidence.handoff == .returned)
        let after = try fingerprint(bench.root)
        let added = Set(after.keys).subtracting(before.keys)
        let request = "evidence/control-requests/gate-request-\(try #require(evidence.requestDigest).prefix(16)).json"
        #expect(added == ["evidence/control-requests", request], Comment(rawValue: added.sorted().joined(separator: ",")))
        // Only the new directory's own entry changes its parent; every file that was there is byte-identical.
        #expect(before.filter { $0.key != "evidence" }.allSatisfy { after[$0.key] == $0.value })
        #expect(try FileManager.default.contentsOfDirectory(atPath: stamps.path).isEmpty)
        #expect(try Data(contentsOf: bench.root.appendingPathComponent(request)) == bench.double.lastRequest && bench.double.lastFile?.path == bench.root.appendingPathComponent(request).path)
        // An unwritable request directory is unable to verify, never a guess.
        let blocked = ResultCollector(gate: bench.rig.gate, required: [], aggregator: bench.double, verifier: bench.rig.held,
                                      requests: bench.evidence.appendingPathComponent(GateReplay.planFile).appendingPathComponent("under-a-file"))
        let refused = blocked.evaluate(authority: bench.rig.dispatcher.snapshot())
        #expect(refused.verdict == .unableToVerify && refused.issues.contains { $0.code == "request_unwritable" } && refused.issues.contains { $0.code == "invalidRequirements" })
        #expect(bench.double.calls == 2)
    }
    // MARK: The real Studio verifier adapter
    @Test func theRealVerifierAdapterAcceptsTheRequestAndRefusesToCompleteWithoutRawEvidence() throws {
        let real = ProcessAggregator(script: ObservationConfig.defaultAdapter)
        // Every receipt reads as passed and no raw result exists: the real reader settles nothing in our favour.
        let bench = try Bench(aggregator: real).finishAll()
        let before = try fingerprint(bench.evidence)
        let evidence = bench.rig.evaluate()
        #expect(evidence.structured == .passed && evidence.verdict == .unableToVerify && evidence.receipt == nil && bench.rig.held.receipts.isEmpty)
        // The request passed the adapter's own schema, requirement and residual rules, and the report is bound to it.
        #expect(bench.codes(evidence, "control").isEmpty && bench.codes(evidence, "verifier") == ["missing_results", "missing_log"],
                Comment(rawValue: evidence.issues.map { "\($0.source):\($0.code):\($0.detail ?? "")" }.joined(separator: " ")))
        #expect(evidence.partitions.map(\.received) == [1, 1] && evidence.partitions.allSatisfy { $0.state == "unableToVerify" && $0.rawDigest == nil })
        let after = try fingerprint(bench.evidence)
        #expect(Set(after.keys).subtracting(before.keys).allSatisfy { $0.hasPrefix("control-requests") } && before.filter { $0.key != "control-requests" }.allSatisfy { after[$0.key] == $0.value })
        // A result for another candidate is not read by the real adapter either, and a duplicate is a duplicate.
        let changed = try Bench(aggregator: real)
        try changed.rig.finish(0)
        changed.rig.deliver(changed.rig.receipt(try changed.rig.start(1), 1, tree: GateReplay.otherTree))
        let other = changed.rig.evaluate()
        #expect(other.verdict == .unableToVerify && other.issues.contains { $0.source == "verifier" && $0.code == "candidate_mismatch" && $0.partition == residualID })
        #expect(other.partitions[1].read == 0 && changed.codes(other, "control").isEmpty)
        let twice = try Bench(aggregator: real)
        try twice.rig.finish(0)
        twice.rig.deliver(twice.rig.receipt(try twice.rig.finish(1), 1))
        #expect(twice.rig.evaluate().issues.contains { $0.source == "verifier" && $0.code == "duplicate_partition" })
        // A scoped selection, and a gate another machine claims, are refused by the adapter itself.
        let scoped = try Bench(only: ["ServiceTests"], aggregator: real).finishAll()
        #expect(scoped.rig.evaluate().issues.contains { $0.source == "verifier" && $0.code == "scoped_selection" })
        #expect(ProcessAggregator.arguments(script: URL(fileURLWithPath: "/a.py"), request: URL(fileURLWithPath: "/r.json"), candidateTree: tree, machine: F.studio.installationID)
                == ["-B", "/a.py", "--mode", "aggregate", "--aggregate-request", "/r.json", "--candidate-tree", tree, "--machine-id", "11111111-1111-1111-1111-111111111111"])
    }
    @Test func theProcessSeamFailsClosedOnAMissingSlowOrOversizedAdapter() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("control-gate-seam-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let request = root.appendingPathComponent("request.json")
        try Data("{}".utf8).write(to: request)
        func run(_ source: String, timeout: TimeInterval = 30, limit: Int = 1024) -> Result<Data, Error> {
            let script = root.appendingPathComponent(UUID().uuidString + ".py")
            try? Data(source.utf8).write(to: script)
            return Result { try ProcessAggregator(script: script, timeout: timeout, outputLimit: limit).report(request: request, candidateTree: tree, machine: F.studio.installationID) }
        }
        #expect(try run("import sys\nprint(' '.join(sys.argv[1:4]))\n").get() == Data("--mode aggregate --aggregate-request\n".utf8))
        #expect(throws: GateAggregationError.failed(3)) { try run("import sys\nsys.exit(3)\n").get() }
        #expect(throws: GateAggregationError.outputTooLarge) { try run("print('x' * 4096)\n").get() }
        #expect(throws: GateAggregationError.timedOut) { try run("import time\ntime.sleep(30)\n", timeout: 0.5).get() }
        #expect(throws: GateAggregationError.failed(2)) {
            try ProcessAggregator(script: root.appendingPathComponent("absent.py")).report(request: request, candidateTree: tree, machine: F.studio.installationID)
        }
    }
    // MARK: Replay and launcher
    @Test func everyReplayScenarioRunsTheRealCollectorAndIsDeterministic() throws {
        let bench = try Bench()
        let verdicts = ["exact": "complete", "missing": "unableToVerify", "duplicated": "unableToVerify", "changed": "unableToVerify", "failed": "failed"]
        #expect(Set(GateReplay.scenarios) == Set(verdicts.keys))
        for name in GateReplay.scenarios {
            let content = try GateReplay.run(name, evidence: bench.evidence, aggregator: VerifierDouble())
            let again = try GateReplay.run(name, evidence: bench.evidence, aggregator: VerifierDouble())
            #expect(content.verdict == verdicts[name] && content == again, Comment(rawValue: name))
            #expect((content.receipt != nil) == (name == "exact") && content.handoff == (name == "exact" ? "returned" : "notOffered"))
            #expect(content.gatePassed == "notEstablished" && content.landed == "notEstablished" && content.accepted == "notEstablished" && !content.fullGateProof && !content.passStampWritten)
            #expect(try content.label == "replay fixture" && (object(content.json())["testsPassed"] as? String) == content.testsPassed)
        }
        #expect(try GateReplay.run("missing", evidence: bench.evidence, aggregator: VerifierDouble()).notices.map(\.code) == ["missingPartition", "missing_partition"])
        #expect(try GateReplay.run("changed", evidence: bench.evidence, aggregator: VerifierDouble()).partitions[1].read == 0)
        #expect(try GateReplay.run("duplicated", evidence: bench.evidence, aggregator: VerifierDouble()).partitions[1].received == 2)
        // The whole plan as one residual on the Studio, which is the only profile the real producer has today.
        try JSONEncoder().encode(standardPlan(carve: false)).write(to: bench.evidence.appendingPathComponent(GateReplay.planFile))
        let whole = try GateReplay.run("exact", evidence: bench.evidence, aggregator: VerifierDouble())
        #expect(whole.verdict == "complete" && whole.partitions.map(\.partition) == [residualID] && whole.receipt?.executed == 7)
        #expect(try GateReplay.run("failed", evidence: bench.evidence, aggregator: VerifierDouble()).verdict == "failed")
        #expect(throws: PreviewError.self) { try GateReplay.run("bogus", evidence: bench.evidence, aggregator: VerifierDouble()) }
        #expect(throws: PreviewError.self) { try GateReplay.run("exact", evidence: URL(string: "relative")!, aggregator: VerifierDouble()) }
        #expect(throws: (any Error).self) { try GateReplay.run("exact", evidence: bench.root, aggregator: VerifierDouble()) }
        var unsupported = standardPlan(); unsupported.version = 2
        try JSONEncoder().encode(unsupported).write(to: bench.evidence.appendingPathComponent(GateReplay.planFile))
        #expect(throws: PreviewError.self) { try GateReplay.run("exact", evidence: bench.evidence, aggregator: VerifierDouble()) }
        let unnamed = GateReplay.Plan(repositoryKey: "r", candidateTree: tree, bundles: [:], tests: [.init(bundle: "Ghost", identifier: "t")])
        #expect(throws: PreviewError.self) { try GateRig(plan: unnamed, evidence: bench.evidence, aggregator: VerifierDouble()) }
        let overlapping = GateReplay.Plan(repositoryKey: "r", candidateTree: tree, bundles: ["A": "A.xctest"], tests: [.init(bundle: "A", identifier: "t")],
                                          carve: [.init(identifier: "x", tests: ["missing"])])
        #expect(throws: PreviewError.self) { try GateRig(plan: overlapping, evidence: bench.evidence, aggregator: VerifierDouble()) }
    }
    @Test func theLauncherAcceptsOneGateFixtureWithItsEvidenceAndNeverCombinesItWithAnotherSource() throws {
        let options = try PreviewOptions.parse(["--gate-fixture", "changed", "--gate-evidence", "/owned/evidence", "--capture", "/o.json", "--capture-format", "inspector-json"])
        #expect(options.gateFixture == "changed" && options.gateEvidence?.path == "/owned/evidence" && options.captureFormat == .inspectorJSON)
        for args in [["--gate-fixture", "exact"], ["--gate-evidence", "/owned"], ["--gate-fixture", "bogus", "--gate-evidence", "/o"],
                     ["--gate-fixture", "exact", "--gate-evidence", "relative"], ["--gate-fixture", "exact", "--gate-evidence", "/"],
                     ["--gate-fixture", "exact", "--gate-evidence", "/a/../b"],
                     ["--gate-fixture", "exact", "--gate-evidence", "/o", "--fixture", "active"],
                     ["--gate-fixture", "exact", "--gate-evidence", "/o", "--service", "live"],
                     ["--gate-fixture", "exact", "--gate-evidence", "/o", "--observe", "live"],
                     ["--gate-fixture", "exact", "--gate-evidence", "/o", "--pairing-replay", "/p.json"],
                     ["--gate-fixture", "exact", "--gate-evidence", "/o", "--readiness-replay", "/p.json"],
                     ["--gate-fixture", "exact", "--gate-evidence", "/o", "--partition-fixture", "plan"],
                     ["--gate-fixture", "exact", "--gate-evidence", "/o", "--transfer-fixture", "sent", "--transfer-scratch", "/s"]] {
            #expect(throws: PreviewError.self) { try PreviewOptions.parse(args) }
        }
        let bench = try Bench()
        let content = try GateReplay.run("exact", evidence: bench.evidence, aggregator: VerifierDouble())
        let png = bench.root.appendingPathComponent("gate.png"), json = bench.root.appendingPathComponent("gate.json")
        try NativeCapture.write(PreviewOptions.parse(["--gate-fixture", "exact", "--gate-evidence", "/o", "--capture", png.path]), gate: content)
        try NativeCapture.write(PreviewOptions.parse(["--gate-fixture", "exact", "--gate-evidence", "/o", "--capture", json.path, "--capture-format", "inspector-json"]), gate: content)
        let exported = try JSONDecoder().decode(GateContent.self, from: Data(contentsOf: json))
        #expect(try Data(contentsOf: png).count > 10_000 && exported == content)
        try NativeCapture.write(PreviewOptions.parse(["--gate-fixture", "exact", "--gate-evidence", "/o"]), gate: content)
        let wrapped = CardContent.gate(content)
        #expect(wrapped.gate == content && wrapped.jobCount == nil && wrapped.statusKey == "Unknown" && wrapped.partition == nil)
    }
    // MARK: Presentation
    @Test func testsPassedGatePassedLandedAndAcceptedStayDistinctAndEveryLabelResolvesInFiveLocales() throws {
        let bench = try Bench()
        let scenarios = try GateReplay.scenarios.map { try GateReplay.run($0, evidence: bench.evidence, aggregator: VerifierDouble()) }
        let claims = ["gate.claim.tests", "gate.claim.gate", "gate.claim.landed", "gate.claim.accepted"]
        let states = ["yes", "failed", "unknown", "notEstablished"].map { "gate.state." + $0 }
        var keys = claims + states + ["Gate evidence", "Gate replay is not a gate pass, a landing or an acceptance.", "gate.title", "gate.overview", "gate.note",
            "gate.product", "gate.receipt", "gate.receipt.counts", "gate.receipt.none", "gate.partition", "gate.partition.raw", "gate.counts", "gate.more", "gate.stamp"]
        keys += ["complete", "failed", "unableToVerify"].flatMap { ["gate.verdict." + $0, "gate.partition.state." + $0] }
        keys += ["returned", "notOffered", "failed"].map { "gate.handoff." + $0 } + ["authority", "verifier", "control"].map { "gate.source." + $0 }
        keys += GateIssue.families.map { "gate.issue." + $0 }
        var renders: [Data] = []
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: language + " " + key))
            }
            // Four separate claims and four separate states: no two read alike, and none is the English left in place.
            for group in [claims, states] {
                let labels = group.map { PreviewStrings.text($0, language: language) }
                #expect(Set(labels).count == 4 && zip(labels, group).allSatisfy { $0 != $1 }, Comment(rawValue: language))
                #expect(language == "en" || zip(labels, group.map { PreviewStrings.text($0) }).allSatisfy { $0 != $1 }, Comment(rawValue: language))
            }
            for scenario in scenarios { #expect(try NativeCapture.png(CardContent.gate(scenario), language: language).count > 10_000) }
            renders.append(try NativeCapture.png(CardContent.gate(scenarios[0]), language: language))
        }
        #expect(Set(renders).count == 5)
        #expect(claims.map { PreviewStrings.text($0) } == ["Tests passed", "Gate passed", "Landed", "Accepted"])
        #expect(PreviewStrings.text("gate.claim.gate", language: "de") == "Gate bestanden" && PreviewStrings.text("gate.counts", language: "ja").contains("%1$lld"))
        // A complete gate claims only its evidence. The other three never read as done here, in any scenario.
        #expect(GatePanel.claims(scenarios[0]).map(\.state) == ["yes", "notEstablished", "notEstablished", "notEstablished"])
        #expect(scenarios.allSatisfy { GatePanel.claims($0).dropFirst().allSatisfy { $0.state == "notEstablished" } })
        let positive = PreviewStrings.text("gate.state.yes")
        #expect(positive == "Yes, by the raw evidence" && !PreviewStrings.text("gate.state.notEstablished").localizedCaseInsensitiveContains("passed"))
        #expect(PreviewStrings.text("gate.stamp").contains("Only the Studio verifier can finish the gate"))
    }
    @Test func everyIssueCoreTheVerifierOrControlCanRaiseHasAFamilyWithALabel() {
        let core: [ResultIssue] = [.invalidRequirements, .overlappingRequirements, .missingPartition, .unexpectedPartition, .duplicatePartition,
            .unsupportedReceiptVersion, .staleAttempt, .unauthorizedAttempt, .ownerMismatch, .outcomeMismatch, .manifestMismatch, .candidateMismatch,
            .planMismatch, .configurationMismatch, .environmentMismatch, .missingResults, .unparseableResults, .missingBundle, .unexpectedBundle,
            .duplicateBundle, .zeroTests, .allSkipped, .missingTests, .unexpectedTests, .duplicateTests, .testFailure]
        let verifier = ["invalid_requirements", "unsupported_partition_kind", "overlapping_requirements", "missing_residual", "residual_mismatch", "scoped_selection",
            "missing_partition", "duplicate_partition", "unexpected_partition", "stale_attempt", "manifest_mismatch", "candidate_mismatch", "plan_mismatch",
            "configuration_mismatch", "environment_mismatch", "missing_results", "unparseable_results", "unexpected_bundle_kind", "missing_bundle",
            "unexpected_bundle", "missing_tests", "unexpected_tests", "zero_tests", "all_skipped", "missing_log", "unreadable_log", "infrastructure_failure",
            "missing_final_marker", "test_failure", "reader_unavailable", "invalid_request", "evidence_unavailable", "not_studio_verifier"]
        let control = ["bundle_unmapped", "residual_excludes_unassigned", "malformed_result", "history_overflow", "request_unwritable", "verifier_unavailable",
                       "report_untrusted", "evidence_disagrees"]
        var used: Set<String> = []
        for (source, codes) in [("authority", core.map(\.rawValue)), ("verifier", verifier), ("control", control)] {
            for code in codes {
                let family = GateIssue(source: source, code: code, partition: nil, detail: nil).family
                #expect(GateIssue.families.contains(family), Comment(rawValue: code))
                used.insert(family)
            }
        }
        #expect(used == Set(GateIssue.families))
        // Only a failed test is ever a failure; nothing unknown or new can read as one, or as nothing.
        #expect(core.map(\.rawValue).filter { GateIssue(source: "authority", code: $0, partition: nil, detail: nil).family == "failure" } == ["testFailure"])
        #expect(verifier.filter { GateIssue(source: "verifier", code: $0, partition: nil, detail: nil).family == "failure" } == ["test_failure"])
        #expect(GateIssue(source: "verifier", code: "a_code_from_a_newer_adapter", partition: nil, detail: nil).family == "verifier")
        #expect([GateVerdict.complete, .failed, .unableToVerify].map(\.rawValue) == [0, 1, 2] && ReceiptHandoff.notOffered.rawValue == "notOffered")
    }
    @Test func theGateDetailAnnouncesTheVerdictEachClaimAndEachReasonForAssistiveTechnologyAndTruncates() throws {
        let bench = try Bench()
        let exact = try GateReplay.run("exact", evidence: bench.evidence, aggregator: VerifierDouble())
        #expect(GatePanel.accessibilityText(exact) == "Evidence covers every required partition, Tests passed: Yes, by the raw evidence, Gate passed: Not established here, "
                + "Landed: Not established here, Accepted: Not established here, Returned to the Studio verifier")
        let failed = try GateReplay.run("failed", evidence: bench.evidence, aggregator: VerifierDouble())
        #expect(GatePanel.accessibilityText(failed).hasPrefix("A test failed, Tests passed: No: a test failed, Gate passed: Not established here"))
        #expect(GatePanel.accessibilityText(failed, language: "de").hasPrefix("Ein Test ist fehlgeschlagen, Tests bestanden: Nein"))
        #expect(GatePanel.accessibilityText(try #require(failed.notices.first)) == "A test failed, attempt record, unit-journal")
        let changed = try GateReplay.run("changed", evidence: bench.evidence, aggregator: VerifierDouble())
        #expect(changed.notices.map { GatePanel.accessibilityText($0, language: "fr") }.contains("Les preuves concernent un autre candidat ou produit, preuves brutes, unit-residual"))
        // S-39: the colours are palette roles; the green, red and orange they replace stay three apart.
        #expect(GatePanel.role("yes") == .text && GatePanel.role("complete") == .text && GatePanel.role("failed") == .attention && GatePanel.role("notEstablished") == .unconfirmed)
        // More partitions and reasons than fit are counted, not dropped silently.
        let rows = (0..<9).map { GatePartitionEvidence(partition: "p\($0)", configuration: "Debug", residual: false, generation: 1, state: "unableToVerify",
                                                      received: 2, read: 1, executed: 3, failed: 1, skipped: 1, rawDigest: "abc") }
        let wide = try JSONDecoder().decode(GateContent.self, from: JSONSerialization.data(withJSONObject: {
            var value = try object(changed.json())
            value["partitions"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rows))
            value["notices"] = (0..<9).map { ["family": "missing", "source": "verifier", "code": "missing_results", "partition": "p\($0)"] }
            return value
        }()))
        #expect(wide.partitions.count == 9 && wide.notices.count == 9 && GatePanel.renderedRowLimit < 9 && GatePanel.renderedNoticeLimit < 9)
        #expect(try NativeCapture.png(CardContent.gate(wide)).count > 10_000)
    }
}
