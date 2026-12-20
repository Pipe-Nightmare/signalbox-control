import CryptoKit
import Foundation
import SignalboxCore
// Collects what each partition attempt sent back and asks the Studio verifier whether the whole gate is covered.
//
// Control validates and forwards inputs; it decides nothing about a pass. Two independent checks have to agree:
//   1. Core's `ResultCompletenessPolicy`, over the attempt authority and the receipts (owner, generation,
//      fencing, the recorded outcome). It reads no raw result.
//   2. The Studio verifier's own read-only completeness report (claude-config `scripts/verification-fleet.py
//      --mode aggregate`, `verifier-gate-aggregate-v1`), which reads every raw `.xcresult` and log itself
//      with the verifier's unchanged reader and never uses a Worker's flag, exit code or counts.
// Only when both are clean, and the report is bound to exactly the request this file wrote, does a candidate
// receipt exist. It is the verifier adapter's own object, handed back to the verifier through `VerifierReturn`.
//
// What a candidate receipt proves: the raw current evidence covered every required partition of this exact
// candidate, on the Studio. It is not a gate pass, a landing or an acceptance. The receiver stages raw evidence and StudioReturn publishes
// the handoff in private owner directories. Neither can stamp a pass.
// MARK: - Trusted inputs
/// Trusted Studio configuration for one gate. Peers never supply any of it.
struct GateDescription: Equatable, Sendable {
    let run: RunIdentity
    let repositoryKey: String
    var candidateCommit: String? = nil
    /// The exact Git tree the gate is for.
    let candidateTree: String
    let plan: String
    /// Every configuration the plan runs.
    let configurations: [String]
    /// The verifier's sealed bundle name to declared bundle path mapping (`verifier-unit-selection-v1`,
    /// `bundlePathsByName`). The raw result names bundles; Core names their paths. Nothing is guessed from a path.
    let bundlePathsByName: [String: String]
    /// The Studio installation that owns this gate. Never probed or generated here.
    let verifier: MachineIdentity
    /// The Studio-owned directory the raw results and logs were stored beneath.
    let evidenceRoot: URL
    /// A scoped selection. Anything but the whole plan can fail but can never be complete.
    var only: [String] = []
    var testConfiguration: String? = nil
    var isWholePlan: Bool { only.isEmpty && testConfiguration == nil }
}
/// One result as it arrived: the structured receipt and where the Studio stored that attempt's raw evidence.
struct ReceivedResult: Codable, Equatable, Sendable {
    let receipt: ResultReceipt
    /// Relative to the gate's evidence root.
    let resultBundle: String
    let log: String
}
extension ReceivedResult {
    /// The attempt's `delivery.json`: the outcome, journaled in its evidence folder before a final acknowledgement leaves.
    static func writeDelivery(_ bytes: Data, in directory: URL, durable: DurableFile = .system) throws {
        try durable.replace(directory.appendingPathComponent("delivery.json"), with: bytes)
    }
}
enum ReceiveOutcome: Equatable, Sendable {
    case recorded
    /// Kept in the history (a failure in it still counts) but unusable as evidence, so the gate cannot complete.
    case recordedUnusable
    case historyFull
}
/// One paired order, confined to the listener queue. Never interpret Worker names
/// as local paths. A private directory contains the exact offer and durable prefix.
/// Only a completed, journaled attempt can publish these paths to its collector.
final class EvidenceIntake {
    let request: Data
    private var exchange: EvidenceExchange
    private let directory: URL
    private let result: FileHandle
    private let log: FileHandle
    private(set) var published = false

    init(request: Data, order: JournaledOrder, assignment: AttemptAssignment,
         environment: ArtifactEnvironment, root: URL) throws {
        let transfer = try EvidenceExchange(request: request, orderID: order.requestID,
                                            order: order.value, environment: environment)
        guard transfer.offer.receipt.owner == assignment.owner,
              transfer.offer.receipt.attempt == assignment.identity else { throw EvidenceRejection.mismatch }
        self.request = request
        exchange = transfer
        directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try request.write(to: directory.appendingPathComponent("offer"), options: .withoutOverwriting)
            func openStream(_ file: URL) throws -> FileHandle {
                try Data().write(to: file, options: .withoutOverwriting)
                return try FileHandle(forWritingTo: file)
            }
            result = try openStream(directory.appendingPathComponent("test.xcresult"))
            log = try openStream(directory.appendingPathComponent("test.log"))
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    deinit {
        if !published { try? FileManager.default.removeItem(at: directory) }
    }

    func append(_ bytes: Data, session: ProductSession) throws {
        let raw = exchange.offset < exchange.offer.result.byteCount
        let path = raw ? exchange.offer.result.path : exchange.offer.log.path
        try exchange.append(path: path, at: exchange.offset, bytes: bytes, session: session)
        let file = raw ? result : log
        try file.write(contentsOf: bytes)
        try file.synchronize()
    }

    func checkpoint(session: ProductSession, run: UnitRun) throws -> EvidenceAcknowledgement {
        let checkpoint = try exchange.checkpoint(request: request, from: session, authority: run.dispatcher.snapshot())
        if let receipt = checkpoint.receipt {
            try result.close()
            try log.close()
            let name = directory.lastPathComponent
            let received = ReceivedResult(receipt: receipt, resultBundle: name + "/test.xcresult", log: name + "/test.log")
            guard ResultCollector.isUsable(received) else { throw EvidenceRejection.mismatch }
            // The journal records the outcome before a final acknowledgement can leave.
            try ReceivedResult.writeDelivery(JSONEncoder.pairing.encode(received), in: directory)
            _ = try run.dispatcher.collect(receipt).get()
            published = true
            guard run.collector.receive(received) == .recorded else { throw EvidenceRejection.fenced }
        }
        return checkpoint.reply
    }
}

// MARK: - Seams
/// The Studio verifier's read-only completeness report for one request file. Blocking: call it from the
/// service's own queue, never from a cooperative thread.
protocol GateAggregating: Sendable {
    func report(request: URL, candidateTree: String, machine: UUID) throws -> Data
}
/// Where a candidate receipt goes: back to the Studio verifier, which alone decides, stamps and proves.
protocol VerifierReturn: AnyObject {
    func accept(_ receipt: CandidateReceipt) throws
}
/// In-memory replay destination. It writes nothing.
final class HeldReceipts: VerifierReturn, @unchecked Sendable {
    private let lock = NSLock()
    private var held: [CandidateReceipt] = []
    var receipts: [CandidateReceipt] { lock.lock(); defer { lock.unlock() }; return held }
    func accept(_ receipt: CandidateReceipt) throws { lock.lock(); held.append(receipt); lock.unlock() }
}
enum GateAggregationError: Error, Equatable { case timedOut, failed(Int32), outputTooLarge }
/// Runs only the configured adapter script in aggregate mode with a fixed argument vector. Values are a path,
/// a tree and a UUID; no shell, no free text.
struct ProcessAggregator: GateAggregating {
    let script: URL
    var timeout: TimeInterval = 900
    var outputLimit = 16 * 1024 * 1024
    static func arguments(script: URL, request: URL, candidateTree: String, machine: UUID) -> [String] {
        ["-B", script.path, "--mode", "aggregate", "--aggregate-request", request.path,
         "--candidate-tree", candidateTree, "--machine-id", machine.uuidString.lowercased()]
    }
    func report(request: URL, candidateTree: String, machine: UUID) throws -> Data {
        try Self.invoke(Self.arguments(script: script, request: request, candidateTree: candidateTree, machine: machine),
                        timeout: timeout, outputLimit: outputLimit)
    }
    static func invoke(_ arguments: [String], timeout: TimeInterval, outputLimit: Int) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "LC_ALL": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        let reader = DispatchGroup()
        let output = OutputBox()
        reader.enter()
        DispatchQueue.global().async { output.data = pipe.fileHandleForReading.readDataToEndOfFile(); reader.leave() }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 2)
            throw GateAggregationError.timedOut
        }
        reader.wait()
        // Exit 0 only means a report was printed. The verdict is read from the report, never from the status.
        guard process.terminationStatus == 0 else { throw GateAggregationError.failed(process.terminationStatus) }
        guard output.data.count <= outputLimit else { throw GateAggregationError.outputTooLarge }
        return output.data
    }
    private final class OutputBox: @unchecked Sendable { var data = Data() }
}
// MARK: - What comes out
/// The verifier's three verdict codes, unchanged: 0 complete, 1 an actual failure, 2 unable to verify.
enum GateVerdict: Int, Codable, Sendable {
    case complete = 0, failed = 1, unableToVerify = 2
    var name: String {
        switch self { case .complete: "complete"; case .failed: "failed"; case .unableToVerify: "unableToVerify" }
    }
}
/// One reason the gate is not complete, with who found it: Core's structured check (`authority`), the Studio
/// verifier's raw reader (`verifier`) or this file's own handling (`control`).
struct GateIssue: Codable, Equatable, Sendable {
    let source: String
    let code: String
    let partition: String?
    let detail: String?
    /// The localizable family a person reads (`gate.issue.<family>`); the raw code is shown beside it.
    var family: String {
        switch code {
        case "test_failure", "testFailure": "failure"
        case "missing_partition", "missingPartition", "missing_results", "missingResults", "missing_bundle", "missingBundle",
             "missing_tests", "missingTests", "missing_log", "missing_final_marker": "missing"
        case "duplicate_partition", "duplicatePartition", "duplicateBundle", "duplicateTests": "duplicate"
        case "unexpected_partition", "unexpectedPartition", "unexpected_bundle", "unexpectedBundle", "unexpected_tests",
             "unexpectedTests", "unexpected_bundle_kind": "unexpected"
        case "candidate_mismatch", "candidateMismatch", "manifest_mismatch", "manifestMismatch", "plan_mismatch", "planMismatch",
             "configuration_mismatch", "configurationMismatch", "environment_mismatch", "environmentMismatch": "changed"
        case "stale_attempt", "staleAttempt", "unauthorizedAttempt", "ownerMismatch", "unsupportedReceiptVersion": "stale"
        case "unparseable_results", "unparseableResults", "unreadable_log", "malformed_result": "unreadable"
        case "zero_tests", "zeroTests", "all_skipped", "allSkipped": "empty"
        case "infrastructure_failure": "infrastructure"
        case "scoped_selection": "scoped"
        case "invalid_requirements", "invalidRequirements", "overlapping_requirements", "overlappingRequirements",
             "missing_residual", "residual_mismatch", "unsupported_partition_kind", "residual_excludes_unassigned": "requirements"
        case "bundle_unmapped": "mapping"
        case "evidence_disagrees", "outcomeMismatch": "disagreement"
        default: "verifier"
        }
    }
    static let families = ["failure", "missing", "duplicate", "unexpected", "changed", "stale", "unreadable", "empty",
                           "infrastructure", "scoped", "requirements", "mapping", "disagreement", "verifier"]
}
/// The verifier adapter's own receipt for a complete gate, with the exact report bytes it came in.
struct CandidateReceipt: Equatable, Sendable {
    struct Partition: Equatable, Sendable {
        let partition: String
        let configuration: String
        let generation: UInt64
        let manifestDigest: String
        let rawDigest: String
        let logDigest: String
        let executed: Int
        let skipped: Int
    }
    let api: String
    let run: String
    let candidateTree: String
    let plan: String
    let configurations: [String]
    let bundles: [String]
    let partitions: [Partition]
    let executedTests: Int
    let skippedTests: Int
    /// SHA-256 of the request this file wrote and the report names.
    let requestDigest: String
    /// SHA-256 of `document`, the report exactly as the verifier's adapter printed it.
    let reportDigest: String
    let document: Data
    // The receipt is evidence for the verifier. Neither value is ever true.
    var fullGateProof: Bool { false }
    var passStampWritten: Bool { false }
}
enum ReceiptHandoff: String, Codable, Sendable { case notOffered, returned, failed }
struct GatePartitionEvidence: Codable, Equatable, Sendable {
    let partition: String
    let configuration: String
    let residual: Bool
    let generation: UInt64
    let state: String
    let received: Int
    let read: Int
    let executed: Int
    let failed: Int
    let skipped: Int
    let rawDigest: String?
}
struct GateEvidence: Equatable, Sendable {
    let verdict: GateVerdict
    let issues: [GateIssue]
    let partitions: [GatePartitionEvidence]
    /// Non-nil only for a complete gate.
    let receipt: CandidateReceipt?
    let handoff: ReceiptHandoff
    let requestDigest: String?
    /// Core's structured assessment on its own, before any raw evidence was read.
    let structured: ResultVerdict
}
// MARK: - The verifier's report (decoded subset; unknown keys are ignored)
struct VerifierReport: Decodable {
    struct Machine: Decodable { let machineId: String? }
    struct Source: Decodable { let status: String?; let sha256: String? }
    struct Candidate: Decodable { let repositoryKey: String?; let tree: String? }
    struct Issue: Decodable { let issue: String; let partitionId: String?; let detail: String? }
    struct Read: Decodable {
        let read: Bool?
        let raw: Source?
        let executed: Int?
        let skipped: Int?
        let failed: Int?
    }
    struct Partition: Decodable {
        let partitionId: String
        let configuration: String
        let residual: Bool
        let generation: UInt64
        let manifestSha256: String
        let state: String
        let results: [Read]
    }
    struct Authority: Decodable {
        let proofOwner: String
        let fullGateProof: Bool
        let passStampWritten: Bool
        let landing: Bool
        let acceptance: Bool
    }
    struct Receipt: Decodable {
        struct Partition: Decodable {
            let partitionId: String
            let configuration: String
            let generation: UInt64
            let manifestSha256: String
            let rawSha256: String
            let logSha256: String
            let executed: Int
            let skipped: Int
        }
        let schemaVersion: Int
        let api: String
        let candidate: Candidate
        let runId: String
        let verifierMachineId: String
        let plan: String
        let configurations: [String]
        let bundles: [String]
        let partitions: [Partition]
        let executedTests: Int
        let skippedTests: Int
        let requestSha256: String?
        let fullGateProof: Bool
        let passStampWritten: Bool
    }
    let schemaVersion: Int
    let kind: String
    let api: String
    let machine: Machine
    let requestSource: Source?
    let candidate: Candidate?
    let runId: String?
    let verdict: String
    let verdictCode: Int
    let issues: [Issue]
    let partitions: [Partition]
    let candidateReceipt: Receipt?
    let authority: Authority
    static let api = "verifier-gate-aggregate-v1"
    static let receiptAPI = "verifier-gate-candidate-receipt-v1"
    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: data)
    }
}
// MARK: - Collector
/// One gate's received results and its assessment. The history is append-only: a retry never replaces an
/// earlier result, and a result the dispatcher refused is still a result that arrived.
final class ResultCollector: @unchecked Sendable {
    static let historyLimit = 256
    private struct Entry { let result: ReceivedResult; let usable: Bool }
    private let lock = NSLock()
    private let gate: GateDescription
    private let required: [RequiredResultPartition]
    private let aggregator: any GateAggregating
    private let verifier: any VerifierReturn
    private let requests: URL
    private var history: [Entry] = []
    private var overflowed = false
    private var returned: Set<String> = []
    init(gate: GateDescription, required: [RequiredResultPartition], aggregator: any GateAggregating,
         verifier: any VerifierReturn, requests: URL) {
        self.gate = gate; self.required = required; self.aggregator = aggregator; self.verifier = verifier; self.requests = requests
    }
    /// The delivery inbox remains scoped until UnitRun.combined binds the Studio residual.
    private struct PendingVerifier: GateAggregating {
        func report(request: URL, candidateTree: String, machine: UUID) throws -> Data {
            throw GateAggregationError.failed(2)
        }
    }
    convenience init(job: UnitJob, assignment: AttemptAssignment) {
        let remote = RequiredResultPartition(manifest: job.package.manifest,
            manifestDigest: job.package.evidence.manifestDigest, currentAttempt: assignment.identity,
            expectedTests: job.carvedTests)
        var scoped = job.gate
        scoped.only = job.carvedTests.map(\.testIdentifier)
        self.init(gate: scoped, required: [remote], aggregator: PendingVerifier(), verifier: HeldReceipts(),
                  requests: job.gate.evidenceRoot.appendingPathComponent("requests"))
    }
    var received: [ReceivedResult] { lock.lock(); defer { lock.unlock() }; return history.map(\.result) }
    // MARK: Receiving
    /// A Worker supplies these values, so they are checked before they can reach the verifier's request: one
    /// malformed field there would make the whole request unreadable and hide a real result elsewhere.
    static func isUsable(_ result: ReceivedResult) -> Bool {
        let receipt = result.receipt
        func bounded(_ value: String) -> Bool {
            !value.trimmingCharacters(in: .whitespaces).isEmpty && value.count <= 1024
                && !value.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
        }
        func path(_ value: String, _ suffix: String) -> Bool {
            value.count <= 4096 && value.hasSuffix(suffix) && ArtifactPathPolicy.isDeclaredRelativePath(value)
        }
        return bounded(receipt.attempt.partitionID) && bounded(receipt.candidateTree) && bounded(receipt.plan)
            && bounded(receipt.configuration) && path(result.resultBundle, ".xcresult") && path(result.log, ".log")
    }
    @discardableResult func receive(_ result: ReceivedResult) -> ReceiveOutcome {
        lock.lock(); defer { lock.unlock() }
        guard history.count < Self.historyLimit else { overflowed = true; return .historyFull }
        let usable = Self.isUsable(result)
        history.append(Entry(result: result, usable: usable))
        return usable ? .recorded : .recordedUnusable
    }
    // MARK: Building the verifier's request
    /// The request in the adapter's schema 1, or the control issues that make it impossible to express.
    func request() -> (data: Data?, issues: [GateIssue]) {
        let state = snapshot()
        return buildRequest(state.history, overflowed: state.overflowed)
    }
    private func snapshot() -> (history: [Entry], overflowed: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (history, overflowed)
    }
    private func buildRequest(_ history: [Entry], overflowed: Bool) -> (data: Data?, issues: [GateIssue]) {
        var issues: [GateIssue] = []
        func note(_ code: String, _ partition: String? = nil, _ detail: String? = nil) {
            let issue = GateIssue(source: "control", code: code, partition: partition, detail: detail)
            if !issues.contains(issue) { issues.append(issue) }
        }
        // Bundle names are the verifier's; a path with no name, or two names for one path, is never guessed.
        var nameByPath: [String: String] = [:]
        for (name, path) in gate.bundlePathsByName {
            if nameByPath.updateValue(name, forKey: path) != nil { note("bundle_unmapped", nil, path) }
        }
        func identity(_ test: ResultTestIdentity, _ partition: String) -> [String: String]? {
            guard let name = nameByPath[test.bundlePath] else { note("bundle_unmapped", partition, test.bundlePath); return nil }
            return ["bundle": name, "identifier": test.testIdentifier]
        }
        var entries: [[String: Any]] = []
        for item in required {
            let manifest = item.manifest, partition = manifest.partition, id = partition.identifier
            let names = partition.bundlePaths.compactMap { path -> String? in
                if nameByPath[path] == nil { note("bundle_unmapped", id, path) }
                return nameByPath[path]
            }
            let expected = item.expectedTests.compactMap { identity($0, id) }
            // A residual excludes exactly what the other partitions of its configuration were assigned. An
            // excluded test that nobody was assigned would run nowhere, so it is refused, never dropped.
            var excluded: [[String: String]] = []
            if partition.isResidual {
                let others = required.filter { $0.manifest.partition.identifier != id && $0.manifest.configuration == manifest.configuration }
                    .flatMap(\.expectedTests)
                for identifier in partition.excludedTestIdentifiers {
                    let owners = others.filter { $0.testIdentifier == identifier }
                    if owners.isEmpty { note("residual_excludes_unassigned", id, identifier) }
                    excluded += owners.filter { partition.bundlePaths.contains($0.bundlePath) }.compactMap { identity($0, id) }
                }
            }
            entries.append([
                "partition_id": id, "configuration": manifest.configuration,
                "kind": partition.kind == .simulatorUnit ? "unit" : partition.kind.rawValue, "residual": partition.isResidual,
                "generation": item.currentAttempt.generation, "manifest_sha256": item.manifestDigest.sha256,
                "environment": Self.object(manifest.environment), "bundles": names.sorted(),
                "expected_tests": expected, "excluded_tests": excluded,
            ])
        }
        var results: [[String: Any]] = []
        for entry in history {
            let receipt = entry.result.receipt
            guard entry.usable else { note("malformed_result", receipt.attempt.partitionID); continue }
            let failed = receipt.tests.filter { $0.outcome == .failed }.count
            let skipped = receipt.tests.filter { $0.outcome == .skipped }.count
            results.append([
                "partition_id": receipt.attempt.partitionID, "generation": receipt.attempt.generation,
                "manifest_sha256": receipt.manifestDigest.sha256, "candidate_tree": receipt.candidateTree, "plan": receipt.plan,
                "configuration": receipt.configuration, "environment": Self.object(receipt.environment),
                "result_bundle": entry.result.resultBundle, "log": entry.result.log,
                // Echoed by the verifier and never used by it: a Worker's own account decides nothing.
                "executor": ["machine": receipt.owner.machine.installationID.uuidString.lowercased(),
                             "process": Int(receipt.owner.processID)] as [String: Any],
                "claimed": ["parse_state": receipt.parseState.rawValue, "passed": receipt.tests.count - failed - skipped,
                            "failed": failed, "skipped": skipped] as [String: Any],
            ])
        }
        if overflowed { note("history_overflow") }
        guard !issues.contains(where: { $0.code == "bundle_unmapped" }) else { return (nil, issues) }
        var candidate: [String: Any] = ["repository_key": gate.repositoryKey, "tree": gate.candidateTree]
        candidate["commit"] = gate.candidateCommit.map { $0 as Any } ?? NSNull()
        let document: [String: Any] = [
            "schema_version": 1, "kind": "gate_aggregate_request",
            "verifier_machine_id": gate.verifier.installationID.uuidString.lowercased(),
            "run_id": gate.run.runID.uuidString.lowercased(), "candidate": candidate,
            "gate": ["plan": gate.plan, "scope": gate.isWholePlan ? "whole-plan" : "scoped", "only": gate.only,
                     "test_configuration": gate.testConfiguration.map { $0 as Any } ?? NSNull(), "configurations": gate.configurations,
                     "bundles": gate.bundlePathsByName.keys.sorted()] as [String: Any],
            "evidence_root": gate.evidenceRoot.path, "required": entries, "results": results,
        ]
        let data = try? JSONSerialization.data(withJSONObject: document, options: [.sortedKeys, .withoutEscapingSlashes])
        if data == nil { note("request_unwritable") }
        return (data, issues)
    }
    /// An opaque binding the verifier compares for equality on both sides of the request.
    private static func object(_ environment: ArtifactEnvironment) -> Any {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(environment))) ?? [String: Any]()
    }
    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    // MARK: Evaluating
    /// `authority` is Core's own reading of the attempts (the dispatcher's snapshot). Blocking, like the seam.
    func evaluate(authority: AttemptSnapshot) -> GateEvidence {
        // The history is copied first: reading raw evidence can take minutes and must not hold up a receive.
        let (history, overflowed) = snapshot()
        // 1. Core's structured check: attempt authority, owner, fencing and the recorded outcome.
        let structured = ResultCompletenessPolicy.evaluate(ResultGateRequest(
            run: gate.run, candidateTree: gate.candidateTree, plan: gate.plan, required: required, authority: authority,
            receipts: history.map(\.result.receipt)))
        var issues = structured.diagnostics.map {
            GateIssue(source: "authority", code: $0.issue.rawValue, partition: $0.partitionID, detail: nil)
        }
        func note(_ code: String, _ detail: String? = nil) {
            issues.append(GateIssue(source: "control", code: code, partition: nil, detail: detail))
        }
        // 2. The Studio verifier reads the raw evidence itself.
        let built = buildRequest(history, overflowed: overflowed)
        issues += built.issues
        var report: VerifierReport?
        var document = Data()
        var requestDigest: String?
        if let data = built.data {
            let digest = Self.sha256(data)
            requestDigest = digest
            let file = requests.appendingPathComponent("gate-request-\(digest.prefix(16)).json")
            var written = false
            do {
                try FileManager.default.createDirectory(at: requests, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try data.write(to: file, options: .atomic)
                written = true
            } catch { note("request_unwritable") }
            if written { do {
                document = try aggregator.report(request: file, candidateTree: gate.candidateTree, machine: gate.verifier.installationID)
                let decoded = try VerifierReport.decode(document)
                let doubts = Self.doubts(decoded, gate: gate, requestDigest: digest)
                if doubts.isEmpty { report = decoded } else { note("report_untrusted", doubts.joined(separator: ", ")) }
            } catch is DecodingError {
                note("report_untrusted", "unreadable report")
            } catch let error as GateAggregationError {
                note("verifier_unavailable", String(describing: error))
            } catch {
                note("verifier_unavailable", nil)
            } }
        }
        if let report {
            issues += report.issues.map { GateIssue(source: "verifier", code: $0.issue, partition: $0.partitionId, detail: $0.detail) }
        }
        // 3. The receipt exists only if the verifier issued one and it is bound to this gate and this request.
        var receipt: CandidateReceipt?
        if let report, let digest = requestDigest, report.verdict == "complete" {
            if let bound = bind(report, digest: digest, document: document) {
                if bound.executedTests != structured.executedTests || bound.skippedTests != structured.skippedTests {
                    note("evidence_disagrees", "raw \(bound.executedTests)/\(bound.skippedTests), receipts \(structured.executedTests)/\(structured.skippedTests)")
                } else { receipt = bound }
            } else { note("report_untrusted", "receipt not bound to this gate") }
        }
        let failed = structured.verdict == .failed || report?.verdict == "failed" || issues.contains { $0.family == "failure" }
        let verdict: GateVerdict = failed ? .failed : (issues.isEmpty && receipt != nil) ? .complete : .unableToVerify
        if verdict != .complete { receipt = nil }
        var handoff = ReceiptHandoff.notOffered
        if let receipt {
            // The same evidence is handed over once; a repeated evaluation does not offer it again.
            let key = receipt.requestDigest + receipt.partitions.map { $0.rawDigest + $0.logDigest }.joined()
            lock.lock(); let fresh = returned.insert(key).inserted; lock.unlock()
            if fresh {
                do { try verifier.accept(receipt) } catch {
                    handoff = .failed
                    lock.lock(); returned.remove(key); lock.unlock()
                }
            }
            if handoff != .failed { handoff = .returned }
        }
        return GateEvidence(verdict: verdict, issues: issues, partitions: partitions(report, history), receipt: receipt, handoff: handoff,
                            requestDigest: requestDigest, structured: structured.verdict)
    }
    /// Everything about a report that would make it something other than the answer to this request.
    static func doubts(_ report: VerifierReport, gate: GateDescription, requestDigest: String) -> [String] {
        var doubts: [String] = []
        if report.schemaVersion != 1 || report.kind != "gate_aggregate_observation" || report.api != VerifierReport.api { doubts.append("schema") }
        if report.machine.machineId?.lowercased() != gate.verifier.installationID.uuidString.lowercased() { doubts.append("machine") }
        if report.requestSource?.status != "available" || report.requestSource?.sha256 != requestDigest { doubts.append("request") }
        let codes = ["complete": 0, "failed": 1, "unable_to_verify": 2]
        if codes[report.verdict] != report.verdictCode { doubts.append("verdict") }
        // The adapter never claims proof. A report that does is not that adapter.
        let authority = report.authority
        if authority.proofOwner != "studio-verifier" || authority.fullGateProof || authority.passStampWritten
            || authority.landing || authority.acceptance { doubts.append("authority") }
        if (report.candidateReceipt != nil) != (report.verdict == "complete") { doubts.append("receipt") }
        // A request the adapter could read names its candidate and run; one it rejected names neither.
        if let candidate = report.candidate, candidate.tree != gate.candidateTree { doubts.append("candidate") }
        if let run = report.runId, run.lowercased() != gate.run.runID.uuidString.lowercased() { doubts.append("run") }
        return doubts
    }
    private func bind(_ report: VerifierReport, digest: String, document: Data) -> CandidateReceipt? {
        guard let value = report.candidateReceipt, value.schemaVersion == 1, value.api == VerifierReport.receiptAPI,
              !value.fullGateProof, !value.passStampWritten, value.requestSha256 == digest,
              value.candidate.tree == gate.candidateTree, value.candidate.repositoryKey == gate.repositoryKey,
              value.runId.lowercased() == gate.run.runID.uuidString.lowercased(),
              value.verifierMachineId.lowercased() == gate.verifier.installationID.uuidString.lowercased(),
              value.plan == gate.plan, Set(value.configurations) == Set(gate.configurations),
              Set(value.bundles) == Set(gate.bundlePathsByName.keys), value.partitions.count == required.count else { return nil }
        func isDigest(_ text: String) -> Bool { (try? ArtifactDigest(sha256: text)) != nil }
        var partitions: [CandidateReceipt.Partition] = []
        for item in required {
            let matches = value.partitions.filter { $0.partitionId == item.manifest.partition.identifier }
            guard matches.count == 1, let found = matches.first, found.generation == item.currentAttempt.generation,
                  found.manifestSha256 == item.manifestDigest.sha256, found.configuration == item.manifest.configuration,
                  isDigest(found.rawSha256), isDigest(found.logSha256) else { return nil }
            partitions.append(.init(partition: found.partitionId, configuration: found.configuration, generation: found.generation,
                manifestDigest: found.manifestSha256, rawDigest: found.rawSha256, logDigest: found.logSha256,
                executed: found.executed, skipped: found.skipped))
        }
        return CandidateReceipt(api: value.api, run: value.runId.lowercased(), candidateTree: gate.candidateTree, plan: value.plan,
            configurations: value.configurations, bundles: value.bundles, partitions: partitions, executedTests: value.executedTests,
            skippedTests: value.skippedTests, requestDigest: digest, reportDigest: Self.sha256(document), document: document)
    }
    private func partitions(_ report: VerifierReport?, _ history: [Entry]) -> [GatePartitionEvidence] {
        required.map { item in
            let partition = item.manifest.partition, id = partition.identifier
            let received = history.filter { $0.result.receipt.attempt.partitionID == id }.count
            guard let seen = report?.partitions.first(where: { $0.partitionId == id }) else {
                // Nothing was read for it, so nothing is claimed about it.
                return GatePartitionEvidence(partition: id, configuration: item.manifest.configuration, residual: partition.isResidual,
                    generation: item.currentAttempt.generation, state: GateVerdict.unableToVerify.name, received: received, read: 0,
                    executed: 0, failed: 0, skipped: 0, rawDigest: nil)
            }
            let read = seen.results.filter { $0.read == true }
            let state: GateVerdict = seen.state == "complete" ? .complete : seen.state == "failed" ? .failed : .unableToVerify
            return GatePartitionEvidence(partition: id, configuration: seen.configuration, residual: seen.residual, generation: seen.generation,
                state: state.name, received: received, read: read.count,
                executed: read.reduce(0) { $0 + ($1.executed ?? 0) }, failed: read.reduce(0) { $0 + ($1.failed ?? 0) },
                skipped: read.reduce(0) { $0 + ($1.skipped ?? 0) },
                rawDigest: read.count == 1 ? read[0].raw?.sha256.map { String($0.prefix(12)) } : nil)
        }
    }
}
// MARK: - Presentation values
/// What the gate detail shows and the JSON export carries. The four claims are separate words: evidence that
/// tests passed is not a gate pass, a gate pass is not a landing, and a landing is not an acceptance.
struct GateContent: Codable, Equatable {
    struct Notice: Codable, Equatable {
        let family: String
        let source: String
        let code: String
        let partition: String?
        let detail: String?
    }
    struct Receipt: Codable, Equatable {
        let api: String
        let requestDigest: String
        let reportDigest: String
        let partitions: Int
        let executed: Int
        let skipped: Int
    }
    var label = "replay fixture"
    let candidate: String
    let plan: String
    let run: String
    let verdict: String
    let verdictCode: Int
    let testsPassed: String
    var gatePassed = "notEstablished"
    var landed = "notEstablished"
    var accepted = "notEstablished"
    let partitions: [GatePartitionEvidence]
    let notices: [Notice]
    let receipt: Receipt?
    let handoff: String
    var fullGateProof = false
    var passStampWritten = false
    init(_ evidence: GateEvidence, gate: GateDescription) {
        candidate = String(gate.candidateTree.prefix(12)); plan = gate.plan
        run = String(gate.run.runID.uuidString.lowercased().prefix(8))
        verdict = evidence.verdict.name; verdictCode = evidence.verdict.rawValue
        // Evidence of passing tests is the most this slice can show. Only the Studio verifier's own stamp is a
        // gate pass, only the runner proves a landing, and only a person accepts.
        switch evidence.verdict {
        case .complete: testsPassed = "yes"
        case .failed: testsPassed = "failed"
        case .unableToVerify: testsPassed = "unknown"
        }
        partitions = evidence.partitions
        notices = evidence.issues.map { Notice(family: $0.family, source: $0.source, code: $0.code, partition: $0.partition, detail: $0.detail) }
        receipt = evidence.receipt.map {
            Receipt(api: $0.api, requestDigest: String($0.requestDigest.prefix(12)), reportDigest: String($0.reportDigest.prefix(12)),
                    partitions: $0.partitions.count, executed: $0.executedTests, skipped: $0.skippedTests)
        }
        handoff = evidence.handoff.rawValue
    }
    func json() throws -> Data { try JSONEncoder.pairing.encode(self) }
}

// MARK: - Studio verifier intake v1
/// Trusted local inputs only. The initiating verifier supplies its seal, process identity
/// and private directories. The active-run callback must check current pairing, owner
/// liveness and the actual candidate independently of the returned result.
struct StudioIntake: Sendable {
    struct Owner: Codable, Equatable, Sendable {
        let machine_id: UUID
        let boot_session_id: String
        let pid: Int32
        let process_start: String
    }
    let logs: URL
    let authority: URL
    let owner: Owner
    let registrationSHA256: String
    let nonce: String
    let plan: Data
    let isCurrent: @Sendable (RunIdentity, String, String, MachineIdentity) -> Bool

    private struct Registration: Decodable {
        let status: String
        let registration_path: String
        let owner: Owner
        let envelope: RunEnvelope
    }
    private struct Challenge: Decodable {
        let api: String
        let owner: Owner
        let registration_sha256: String
        let nonce: String
    }
    static let api = "verifier-intake-v1"
    func validate(gate: GateDescription, worker: MachineIdentity, request: Data) throws -> Any {
        let root = gate.evidenceRoot.path
        let bytes = try Data(contentsOf: logs.appendingPathComponent("run-envelope.json"))
        let registration = try JSONDecoder().decode(Registration.self, from: bytes)
        let challenge = try JSONDecoder().decode(Challenge.self, from: Data(contentsOf: logs.appendingPathComponent("intake.json")))
        let run = registration.envelope
        guard ResultCollector.sha256(bytes) == registrationSHA256, registration.status == "available",
              registration.registration_path == logs.path, registration.owner == owner,
              owner.machine_id == gate.verifier.installationID, owner.pid > 0,
              !owner.boot_session_id.isEmpty, !owner.process_start.isEmpty,
              challenge.api == Self.api, challenge.owner == owner,
              challenge.registration_sha256 == registrationSHA256, challenge.nonce == nonce,
              (try? ArtifactDigest(sha256: nonce)) != nil,
              run.identity == gate.run, run.repository.key == gate.repositoryKey, run.plan == gate.plan,
              let commit = gate.candidateCommit, !commit.isEmpty, commit == run.candidateCommit,
              run.candidateTree == gate.candidateTree, gate.isWholePlan,
              gate.evidenceRoot.resolvingSymlinksInPath().path == root,
              authority.resolvingSymlinksInPath().path == authority.path,
              authority.path != root, !root.hasPrefix(authority.path + "/"), !authority.path.hasPrefix(root + "/"),
              let registrationObject = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let envelope = registrationObject["envelope"] as? [String: Any], let identity = envelope["identity"],
              var actual = try JSONSerialization.jsonObject(with: request) as? [String: Any],
              let contract = try JSONSerialization.jsonObject(with: plan) as? [String: Any],
              contract["api"] as? String == Self.api, contract["authority_root"] as? String == authority.path,
              let executors = contract["executors"] as? [String: String],
              let results = actual.removeValue(forKey: "results") as? [[String: Any]], results.count == 2,
              executors.count == 2, Self.scope(run, gate: gate, executors: executors),
              (actual as NSDictionary).isEqual(contract["request"]),
              isCurrent(run.identity, commit, gate.candidateTree, worker) else { throw EvidenceRejection.fenced }
        for result in results {
            guard let id = result["partition_id"] as? String,
                  let executor = result["executor"] as? [String: Any],
                  let machine = executor["machine"] as? String, executors[id] == machine,
                  machine == (id == PartitionPlanner.residualIdentifier ? owner.machine_id : worker.installationID).uuidString.lowercased(),
                  run.attemptGeneration == nil || id != run.partitionID
                    || (result["generation"] as? NSNumber)?.uint64Value == run.attemptGeneration
            else { throw EvidenceRejection.mismatch }
        }
        // Preserve the registration's exact UUID casing for the verifier.
        return identity
    }

    /// Unscoped, or the one intake run that also exported the carved product (claude-config S-110): its envelope
    /// names the plan's one configuration and an explicit partition, never the residual.
    private static func scope(_ run: RunEnvelope, gate: GateDescription, executors: [String: String]) -> Bool {
        if run.configuration == nil && run.partitionID == nil && run.attemptGeneration == nil { return true }
        guard let partition = run.partitionID, partition != PartitionPlanner.residualIdentifier, executors[partition] != nil,
              let configuration = run.configuration, gate.configurations == [configuration] else { return false }
        return true
    }

    /// The authority owner calls this on revocation, including after a return.
    func revoke() throws {
        try Data(#"{"current":false}"#.utf8).write(to: authority.appendingPathComponent("current.json"), options: .atomic)
    }
}

struct StudioResidual: Sendable {
    let receipt: ResultReceipt
    let stream: URL
    let digest: ArtifactDigest
    let log: Data
}

/// Private, fresh output per partition. The canonical decoder validates every
/// member and the entire re-serialized tree against the original stream digest.
struct NativeResultAdapter: Sendable {
    let scripts: URL
    func aggregator() throws -> ProcessAggregator {
        let script = scripts.appendingPathComponent("verification-fleet.py")
        let module = scripts.appendingPathComponent("verification_fleet/aggregate.py")
        guard ResultCollector.sha256(try Data(contentsOf: script)) == "184576f7bb7a85f35c70866f67e10e9ac5d328fd0838fef4f558f1e8dd4439fd",
              ResultCollector.sha256(try Data(contentsOf: module)) == "1e27fab9de1aebcb077f3a02285b1a21b8c913aae81d3e75985bcd72e92c439c"
        else { throw EvidenceRejection.mismatch }
        return ProcessAggregator(script: script)
    }

    func unpack(_ input: URL, into output: URL, digest: String) throws {
        let script = scripts.appendingPathComponent("verification_fleet/native_result.py")
        guard ResultCollector.sha256(try Data(contentsOf: script)) == "d976a125832be7ff9896ca9f176b79ceb742d63cac14710c3cd251b224f454da"
        else { throw EvidenceRejection.mismatch }
        let bytes = try ProcessAggregator.invoke(["-I", "-B", script.path, "unpack", input.path, output.path, digest],
                                                 timeout: 900, outputLimit: 128)
        guard bytes == Data((digest + "\n").utf8) else { throw EvidenceRejection.mismatch }
    }
}

final class StudioReturn: VerifierReturn {
    struct Binding {
        let stream: String
        let log: String
        let outcome: String
    }
    let intake: StudioIntake
    let gate: GateDescription
    let worker: MachineIdentity
    let bindings: [String: Binding]
    let checkJournal: () throws -> Void

    init(intake: StudioIntake, gate: GateDescription, worker: MachineIdentity,
         bindings: [String: Binding], checkJournal: @escaping () throws -> Void) {
        self.intake = intake
        self.gate = gate
        self.worker = worker
        self.bindings = bindings
        self.checkJournal = checkJournal
    }

    func accept(_ receipt: CandidateReceipt) throws {
        guard receipt.candidateTree == gate.candidateTree, receipt.run == gate.run.runID.uuidString.lowercased(),
              receipt.partitions.count == bindings.count,
              receipt.partitions.allSatisfy({ bindings[$0.partition]?.outcome == "passed" })
        else { throw EvidenceRejection.mismatch }
        try publish(digest: receipt.requestDigest, report: receipt.document)
    }

    /// For a genuine failure the verifier needs the current binding and raw inputs,
    /// even though there is no complete candidate receipt.
    func publish(digest: String, report: Data?) throws {
        let root = gate.evidenceRoot
        let request = try Data(contentsOf: root.appendingPathComponent("requests/gate-request-\(digest.prefix(16)).json"))
        guard ResultCollector.sha256(request) == digest else { throw EvidenceRejection.mismatch }
        let final = intake.authority.appendingPathComponent("current.json")
        guard !FileManager.default.fileExists(atPath: final.path) else { throw EvidenceRejection.fenced }
        let identity = try intake.validate(gate: gate, worker: worker, request: request)
        try checkJournal()
        let current: [String: Any] = [
            "api": StudioIntake.api, "current": true, "issued_at": Int(Date().timeIntervalSince1970),
            "identity": identity, "registration_sha256": intake.registrationSHA256,
            "nonce": intake.nonce, "request_sha256": digest,
            "partitions": bindings.mapValues { ["stream_sha256": $0.stream, "log_sha256": $0.log, "outcome": $0.outcome] }
        ]
        let bytes = try JSONSerialization.data(withJSONObject: current)
        // One handoff only. An existing or revoked run cannot be overwritten.
        try request.write(to: root.appendingPathComponent("request.json"), options: .withoutOverwriting)
        if let report { try report.write(to: root.appendingPathComponent("report.json"), options: .withoutOverwriting) }
        let temp = intake.authority.appendingPathComponent(UUID().uuidString)
        try bytes.write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.linkItem(at: temp, to: final)
    }
}

extension UnitRun {
    /// Called off the service actor. Only the two journaled current attempts
    /// are eligible. Keep the remote-only collector intact for recovery.
    func combined(job: UnitJob, local: StudioResidual, intake: StudioIntake,
                  aggregator: any GateAggregating,
                  unpack: (URL, URL, String) throws -> Void) throws -> GateEvidence {
        let root = job.gate.evidenceRoot
        let received = collector.received
        guard try job.validate() == residual, received.count == 1, let remote = received.first,
              remote.receipt.attempt == assignment.identity, remote.receipt.owner == job.owner,
              local.receipt.owner.machine == job.gate.verifier,
              local.receipt.attempt.partitionID == residual.partition.identifier,
              local.receipt.attempt.run == job.gate.run else { throw EvidenceRejection.mismatch }
        let journal = try job.journal.read().get()
        let order = try journal.pendingOrder(for: job)
        let name = String(remote.resultBundle.prefix(while: { $0 != "/" }))
        guard UUID(uuidString: name) != nil, remote.resultBundle == name + "/test.xcresult", remote.log == name + "/test.log",
              order.value.binding.attempt == assignment.identity,
              case .evidenceOffer(let offer) = try ControlFrameCodec.decode(
                Data(contentsOf: root.appendingPathComponent(name + "/offer"))).operation,
              offer.orderID == order.requestID, offer.receipt == remote.receipt,
              let placement = journal.entries.compactMap({ entry -> JournaledPlacement? in
                  guard case .assigned(let event, let placement) = entry,
                        case .assign(let assignment) = event.action,
                        assignment.identity == local.receipt.attempt else { return nil }
                  return placement
              }).first, placement.location == .local, placement.manifest.partition == residual.partition,
              placement.manifestDigest == local.receipt.manifestDigest else { throw EvidenceRejection.mismatch }
        let required = [
            RequiredResultPartition(manifest: job.package.manifest, manifestDigest: job.package.evidence.manifestDigest,
                currentAttempt: assignment.identity, expectedTests: job.carvedTests),
            RequiredResultPartition(manifest: placement.manifest, manifestDigest: placement.manifestDigest,
                currentAttempt: local.receipt.attempt, expectedTests: residual.expectedTests)
        ]
        let receipts = [remote.receipt, local.receipt]
        func check() throws {
            let current = try job.journal.read().get()
            guard !current.tornTail, try current.pendingOrder(for: job) == order, collector.received == received
            else { throw EvidenceRejection.fenced }
            for receipt in receipts {
                guard dispatcher.currentAttempt(of: receipt.attempt.partitionID) == receipt.attempt,
                      dispatcher.receipt(for: receipt.attempt) == receipt,
                      current.entries.contains(where: {
                          if case .collected(_, _, let recorded) = $0 { return recorded == receipt }
                          return false
                      }) else { throw EvidenceRejection.fenced }
            }
        }
        try check()
        let snapshot = dispatcher.snapshot()
        var bindings: [String: StudioReturn.Binding] = [:]
        var staged: [ReceivedResult] = []
        for receipt in receipts {
            let isLocal = receipt == local.receipt
            let stream = isLocal ? local.stream : root.appendingPathComponent(remote.resultBundle)
            let digest = isLocal ? local.digest.sha256 : offer.result.digest.sha256
            let log = try isLocal ? local.log : Data(contentsOf: root.appendingPathComponent(remote.log))
            let hash = ResultCollector.sha256(log)
            guard log.count <= 256 * 1024, isLocal || hash == offer.log.digest.sha256,
                  let record = snapshot.attempts.first(where: { $0.assignment.identity == receipt.attempt }),
                  record.assignment.owner == receipt.owner else { throw EvidenceRejection.mismatch }
            let outcome = record.outcome == .succeeded ? "passed" : record.outcome == .testFailed ? "failed" : "inconclusive"
            bindings[receipt.attempt.partitionID] = .init(stream: digest, log: hash, outcome: outcome)
            let folder = UUID().uuidString
            let directory = root.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try unpack(stream, directory.appendingPathComponent("test.xcresult"), digest)
            try log.write(to: directory.appendingPathComponent("test.log"), options: .withoutOverwriting)
            staged.append(ReceivedResult(receipt: receipt, resultBundle: folder + "/test.xcresult", log: folder + "/test.log"))
        }
        let destination = StudioReturn(intake: intake, gate: job.gate, worker: job.owner.machine,
                                       bindings: bindings, checkJournal: check)
        let whole = ResultCollector(gate: job.gate, required: required, aggregator: aggregator, verifier: destination,
                                    requests: root.appendingPathComponent("requests"))
        for result in staged { whole.receive(result) }
        let evidence = whole.evaluate(authority: snapshot)
        if evidence.handoff == .failed {
            return GateEvidence(verdict: .unableToVerify,
                issues: [GateIssue(source: "control", code: "intake_refused", partition: nil, detail: nil)],
                partitions: evidence.partitions, receipt: nil, handoff: .failed,
                requestDigest: evidence.requestDigest, structured: evidence.structured)
        }
        if evidence.verdict == .failed, let digest = evidence.requestDigest {
            do { try destination.publish(digest: digest, report: nil) }
            catch {
                return GateEvidence(verdict: .failed, issues: evidence.issues, partitions: evidence.partitions,
                                    receipt: nil, handoff: .failed, requestDigest: digest, structured: evidence.structured)
            }
        }
        return evidence
    }
}

extension UnitRun {
    func refusal() -> GateEvidence {
        let failed = dispatcher.snapshot().attempts.contains { $0.outcome == .testFailed }
        return GateEvidence(verdict: failed ? .failed : .unableToVerify,
            issues: [GateIssue(source: "control", code: "intake_refused", partition: nil, detail: nil)],
            partitions: [], receipt: nil, handoff: .failed, requestDigest: nil, structured: failed ? .failed : .unableToVerify)
    }
}
