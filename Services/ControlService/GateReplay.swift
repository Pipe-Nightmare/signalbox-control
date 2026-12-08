import Foundation
import SignalboxCore
// A permanent replay of one gate. It reads a plan and raw evidence from a caller-owned directory, runs the real
// `PartitionDispatcher`, the real Core attempt authority and the real `ResultCollector` over scripted attempts,
// and reports what the collector concluded. The launcher gives it the Studio verifier's real completeness
// adapter, so the raw results in the directory are read by the verifier's own reader; tests inject a double.
//
// It is labelled a replay: the manifests, attempts, owners and receipts are synthetic, no product was built or
// run by it, and no Worker was contacted. A complete replay is not a gate pass, a landing or an acceptance,
// and a real local-plus-remote gate on paired hosts is S-12.
//
// Directory layout: `gate-replay.json` (the plan), then `<partition>/test.xcresult` and `<partition>/test.log`
// for each partition. Requests are written under `control-requests/`. Nothing else is written.
enum GateReplay {
    static let scenarios = ["exact", "missing", "duplicated", "changed", "failed"]
    static let planFile = "gate-replay.json"
    static let requestsDirectory = "control-requests"
    /// Another candidate's tree, for the `changed` scenario.
    static let otherTree = String(repeating: "0", count: 40)
    struct Plan: Codable, Equatable {
        struct Test: Codable, Equatable { let bundle: String; let identifier: String }
        struct Carve: Codable, Equatable { let identifier: String; let tests: [String] }
        var version = 1
        let repositoryKey: String
        let candidateTree: String
        /// Bundle name, as the raw result names it, to its declared bundle path.
        let bundles: [String: String]
        /// Every test of the whole plan, in the raw reader's own case key, under its bundle name.
        let tests: [Test]
        var carve: [Carve] = []
    }
    static func load(_ evidence: URL) throws -> Plan {
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: evidence.appendingPathComponent(planFile)))
        guard plan.version == 1 else { throw PreviewError.invalidArguments }
        return plan
    }
    static func run(_ name: String, evidence: URL, aggregator: any GateAggregating) throws -> GateContent {
        guard scenarios.contains(name), evidence.path.hasPrefix("/"), evidence.path != "/",
              evidence.standardizedFileURL.path == evidence.path else { throw PreviewError.invalidArguments }
        let rig = try GateRig(plan: load(evidence), evidence: evidence, aggregator: aggregator)
        let last = rig.planned.count - 1
        for index in 0..<last { try rig.finish(index, outcomes: name == "failed" && index == 0 ? rig.oneFailure(index) : nil) }
        switch name {
        case "exact":
            try rig.finish(last)
        case "missing":
            // The last partition is still running: nothing came back for it.
            try rig.start(last)
        case "duplicated":
            // The same result arrives twice. The dispatcher refuses the second; the history keeps both.
            let attempt = try rig.finish(last)
            rig.deliver(rig.receipt(attempt, last))
        case "changed":
            // The result names another candidate. Its attempt keeps running and its evidence is never read.
            let attempt = try rig.start(last)
            rig.deliver(rig.receipt(attempt, last, tree: otherTree))
        default:
            // A genuine failure, recorded by the attempt authority, stays failed whatever arrives later.
            try rig.finish(last, outcomes: last == 0 ? rig.oneFailure(0) : nil)
        }
        return rig.content()
    }
}
/// The dispatcher, the collector and a stepped clock, wired as the service would wire them.
final class GateRig {
    let clock = SteppedMonotonicClock()
    let endpoint = RecordingEndpoint()
    let held: HeldReceipts
    let dispatcher: PartitionDispatcher
    let collector: ResultCollector
    let gate: GateDescription
    let planned: [PlannedPartition]
    private let expected: [[ResultTestIdentity]]
    init(plan: GateReplay.Plan, evidence: URL, aggregator: any GateAggregating, verifier: (any VerifierReturn)? = nil,
         only: [String] = []) throws {
        var universe: [ResultTestIdentity] = []
        for test in plan.tests {
            guard let path = plan.bundles[test.bundle] else { throw PreviewError.invalidArguments }
            universe.append(ResultTestIdentity(bundlePath: path, testIdentifier: test.identifier))
        }
        guard case .success(let selection) = PartitionPlanner.select(universe: universe, carve: plan.carve.map { ($0.identifier, $0.tests) })
        else { throw PreviewError.invalidArguments }
        let selected = selection.carved + (selection.residual.map { [$0] } ?? [])
        let products = selected.map { PartitionFixture.planned($0.partition, candidate: plan.candidateTree) }
        let run = PartitionFixture.run
        let description = GateDescription(run: run, repositoryKey: plan.repositoryKey, candidateTree: plan.candidateTree,
            plan: products.first?.manifest.plan ?? "Unit", configurations: Array(Set(products.map(\.manifest.configuration))).sorted(),
            bundlePathsByName: plan.bundles, verifier: PartitionFixture.studio, evidenceRoot: evidence, only: only)
        let assigner = try PartitionDispatcher(run: run, enrollment: RepositoryEnrollment(key: plan.repositoryKey, enabled: true, proven: true),
                                               clock: clock, endpoint: endpoint)
        // The current attempt of each partition is generation 1 here: every partition is assigned exactly once.
        let required = zip(products, selected).map { product, selection in
            RequiredResultPartition(manifest: product.manifest, manifestDigest: product.manifestDigest,
                currentAttempt: AttemptIdentity(run: run, partitionID: product.identifier, generation: 1), expectedTests: selection.expectedTests)
        }
        let holder = HeldReceipts()
        let chosen: any VerifierReturn = verifier ?? holder
        planned = products; expected = selected.map(\.expectedTests); gate = description; dispatcher = assigner; held = holder
        collector = ResultCollector(gate: description, required: required, aggregator: aggregator, verifier: chosen,
                                    requests: evidence.appendingPathComponent(GateReplay.requestsDirectory))
        assigner.contact(PartitionFixture.studio); assigner.contact(PartitionFixture.worker)
    }
    /// With carved partitions the residual runs on the Worker; a whole-plan residual runs on the Studio.
    private func isRemote(_ index: Int) -> Bool { planned[index].manifest.partition.isResidual && planned.count > 1 }
    private func owner(_ index: Int) -> QualifiedProcessIdentity { isRemote(index) ? PartitionFixture.workerOwner : PartitionFixture.studioOwner }
    @discardableResult func start(_ index: Int) throws -> AttemptIdentity {
        let plan = planned[index]
        let target = isRemote(index) ? PartitionFixture.remote(plan) : PartitionFixture.local()
        let attempt = try dispatcher.dispatch(plan, to: target).get().assignment.identity
        if isRemote(index) { try dispatcher.observe(.transfer(sent: 6, total: 6), attempt: attempt, from: owner(index)).get() }
        try dispatcher.observe(.admission(PartitionAdmission(state: .admitted, ticket: UUID(), order: 1)), attempt: attempt, from: owner(index)).get()
        try dispatcher.observe(.started, attempt: attempt, from: owner(index)).get()
        return attempt
    }
    func oneFailure(_ index: Int) -> [ResultTestOutcome] {
        [.failed] + Array(repeating: .passed, count: max(0, expected[index].count - 1))
    }
    func receipt(_ attempt: AttemptIdentity, _ index: Int, outcomes: [ResultTestOutcome]? = nil, tree: String? = nil,
                 parse: ResultParseState = .parsed) -> ResultReceipt {
        let manifest = planned[index].manifest
        let tests = zip(expected[index], outcomes ?? Array(repeating: .passed, count: expected[index].count)).map { ResultTest(identity: $0, outcome: $1) }
        return ResultReceipt(attempt: attempt, owner: owner(index), manifestDigest: planned[index].manifestDigest,
            candidateTree: tree ?? manifest.candidateTree, plan: manifest.plan, configuration: manifest.configuration,
            environment: manifest.environment, parseState: parse, bundlePaths: manifest.partition.bundlePaths, tests: tests)
    }
    /// A result arrived. The dispatcher binds it to its attempt (and may refuse it); the collector keeps it either way.
    @discardableResult func deliver(_ receipt: ResultReceipt) -> ReceiveOutcome {
        _ = dispatcher.collect(receipt)
        let id = receipt.attempt.partitionID
        return collector.receive(ReceivedResult(receipt: receipt, resultBundle: id + "/test.xcresult", log: id + "/test.log"))
    }
    @discardableResult func finish(_ index: Int, outcomes: [ResultTestOutcome]? = nil) throws -> AttemptIdentity {
        let attempt = try start(index)
        deliver(receipt(attempt, index, outcomes: outcomes))
        // Core keeps a machine busy until its last attempt's cleanup is confirmed.
        try dispatcher.observe(.cleanup(confirmed: true), attempt: attempt, from: owner(index)).get()
        return attempt
    }
    func evaluate() -> GateEvidence { collector.evaluate(authority: dispatcher.snapshot()) }
    func content() -> GateContent { GateContent(evaluate(), gate: gate) }
}
