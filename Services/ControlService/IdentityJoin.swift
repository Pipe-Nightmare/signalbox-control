import Foundation
import SignalboxCore

// Exact job identity from claude-config's run-envelope adapter contract (schema 1). Metadata joins
// by the full qualified run/candidate identity, never by slice number, PID or branch alone. This
// file reads adapter output only: no lease method, Git command, tracker scrape or queue-log join.

// MARK: - Adapter schema additions (decoded subset)

/// Decodes a value or records that it could not be understood. One malformed envelope must not
/// make the whole observation unreadable, so the S-02 lease read stays usable beside it.
struct Lenient<Value: Decodable & Equatable>: Decodable, Equatable {
    let value: Value?
    init(from decoder: Decoder) throws {
        value = try? decoder.singleValueContainer().decode(Value.self)
    }
}
struct AdapterCorrelationSource: Decodable, Equatable {
    let method: String?
    let sourceRevision: String?
}
struct AdapterJobOwner: Decodable, Equatable {
    let pid: Int32?
    let processStart: String?
    let machineId: String?
    let bootSessionId: String?
}
struct AdapterLastKnown: Decodable, Equatable {
    let envelope: Lenient<RunEnvelope>?
    let sourceRevision: String?
}
/// One registered verifier run (`jobs[]`). `explicit` means supplied, validated metadata, not a
/// current queue entry, liveness or verdict.
struct AdapterJob: Decodable, Equatable {
    let name: String
    let status: String
    let correlation: String?
    let reason: String?
    let envelope: Lenient<RunEnvelope>?
    let owner: AdapterJobOwner?
    let candidateCommit: String?
    let candidateTree: String?
    let sourceRevision: String?
    let lastKnown: AdapterLastKnown?
}

// MARK: - Identity values

enum IdentityProvenance: Equatable {
    /// Run metadata supplied and validated by the verifier registration.
    case supplied(sourceRevision: String?)
    /// The adapter matched one legacy lease holder to exactly one registered run.
    case inferred(method: String, sourceRevision: String?)
    /// A held job with no usable run metadata. The lease label is display data only.
    case unlinked(label: String?)
    /// Metadata exists but cannot be used (conflict, unsupported, unreadable); never guessed around.
    case unavailable(reason: String)
}
struct WorkItemRow: Equatable {
    let repository: String
    let kind: String
    let id: String
    let title: String?
    /// Scopes the title: an old tracker title cannot silently name new work.
    let sourceRevision: String
}
struct BatchMemberRow: Equatable {
    let repository: String
    let branch: String?
    let submittedCommit: String?
    let items: [WorkItemRow]
}
struct JobIdentity: Equatable, Identifiable {
    /// Qualified: host, controller instance and epoch, run, repository, candidate and attempt.
    let id: String
    let host: MachineIdentity
    let provenance: IdentityProvenance
    /// `pool:slot` keys of the lease records this job holds on `host`; empty for a registered run.
    let heldSlots: [String]
    let leaseLabel: String?
    let envelope: RunEnvelope?
    let members: [BatchMemberRow]
    /// The registration writer's own observed candidate; kept apart from the supplied submission.
    let candidateCommit: String?
    let candidateTree: String?
    /// True when the latest read failed and this row is from the last good read.
    let isLastKnown: Bool
    var workItems: [WorkItemRow] { members.flatMap(\.items) }
    var isUnlinked: Bool { if case .unlinked = provenance { true } else { false } }
}

// MARK: - Pure join
// The join reads the adapter's observation, which only the Mac runs; the iPad (S-89) shares the rows it makes.
#if os(macOS)

enum IdentityJoin {
    /// The Core correlation a held lease record carries into the snapshot.
    static func correlation(for resource: AdapterResource) -> JobCorrelation {
        if let envelope = resource.envelope?.value {
            if resource.correlation == "inferred" { return .inferred(envelope) }
            if resource.correlation == "explicit" { return .explicit(envelope) }
        }
        return .unknown(knownLabel: resource.label ?? "")
    }
    /// Exact qualified run identity. Slice number, PID and branch alone are never keys.
    static func runKey(_ envelope: RunEnvelope, host: MachineIdentity) -> String {
        let controller = envelope.identity.controller
        let parts: [String] = [
            host.installationID.uuidString.lowercased(),
            controller.machine.installationID.uuidString.lowercased(),
            controller.instanceID.uuidString.lowercased(), String(controller.epoch),
            envelope.identity.runID.uuidString.lowercased(), envelope.repository.key,
            envelope.candidateCommit ?? "-", envelope.candidateTree ?? "-",
            envelope.attemptGeneration.map(String.init) ?? "-", envelope.partitionID ?? "-"]
        return "run|" + parts.joined(separator: "|")
    }
    static func expand(_ envelope: RunEnvelope) -> [BatchMemberRow] {
        envelope.batchMembers.map { member in
            BatchMemberRow(repository: member.repository.key, branch: member.branch,
                           submittedCommit: member.submittedCommit,
                           items: member.workItems.map {
                               WorkItemRow(repository: $0.identity.repository.key, kind: $0.identity.kind,
                                           id: $0.identity.id, title: $0.title,
                                           sourceRevision: $0.identity.sourceRevision)
                           })
        }
    }
}

/// Joins one adapter observation into job identity rows. Expansions of a registered envelope are
/// cached by the sidecar's source revision, so a changed revision recomputes and an absent
/// revision is never cached.
final class IdentityJoiner {
    private var expansions: [String: [BatchMemberRow]] = [:]
    private(set) var expansionCount = 0
    private let limit: Int
    init(cacheLimit: Int = 256) { limit = cacheLimit }

    private func members(of envelope: RunEnvelope, revision: String?) -> [BatchMemberRow] {
        guard let revision else { expansionCount += 1; return IdentityJoin.expand(envelope) }
        let key = revision + "|" + envelope.repository.key
        if let hit = expansions[key] { return hit }
        expansionCount += 1
        if expansions.count >= limit { expansions.removeAll() }
        let value = IdentityJoin.expand(envelope)
        expansions[key] = value
        return value
    }

    /// Rows for several hosts in a stable order: host, then run rows before unlinked ones, then id.
    func join(_ hosts: [(host: MachineIdentity, observation: AdapterObservation)]) -> [JobIdentity] {
        hosts.flatMap { join($0.observation, host: $0.host) }.sorted { lhs, rhs in
            let (l, r) = (lhs.host.installationID.uuidString, rhs.host.installationID.uuidString)
            return l != r ? l < r : lhs.id < rhs.id
        }
    }

    func join(_ observation: AdapterObservation, host: MachineIdentity) -> [JobIdentity] {
        var order: [String] = []
        var rows: [String: JobIdentity] = [:]
        func put(_ row: JobIdentity) {
            if let existing = rows[row.id] {
                // The same run held in two places: one row naming both, and the weaker claim wins.
                let slots = existing.heldSlots + row.heldSlots.filter { !existing.heldSlots.contains($0) }
                let provenance: IdentityProvenance
                if case .inferred = existing.provenance { provenance = existing.provenance } else { provenance = row.provenance }
                rows[row.id] = JobIdentity(
                    id: row.id, host: host, provenance: provenance, heldSlots: slots.sorted(),
                    leaseLabel: existing.leaseLabel ?? row.leaseLabel, envelope: existing.envelope ?? row.envelope,
                    members: existing.members, candidateCommit: existing.candidateCommit ?? row.candidateCommit,
                    candidateTree: existing.candidateTree ?? row.candidateTree, isLastKnown: false)
            } else {
                rows[row.id] = row; order.append(row.id)
            }
        }
        // 1. Registered runs: supplied metadata, or an unusable registration with its reason.
        for job in observation.jobs ?? [] {
            if job.status == "available", let envelope = job.envelope?.value {
                put(JobIdentity(id: IdentityJoin.runKey(envelope, host: host), host: host,
                                provenance: job.correlation == "explicit"
                                    ? .supplied(sourceRevision: job.sourceRevision)
                                    : .unavailable(reason: "unsupported correlation"),
                                heldSlots: [], leaseLabel: nil, envelope: envelope,
                                members: members(of: envelope, revision: job.sourceRevision),
                                candidateCommit: job.candidateCommit, candidateTree: job.candidateTree,
                                isLastKnown: false))
            } else {
                let reason = job.status == "available" ? "metadata could not be understood"
                    : (job.reason ?? "registration " + job.status)
                let previous = job.lastKnown?.envelope?.value
                put(JobIdentity(id: "registration|" + host.installationID.uuidString.lowercased() + "|" + job.name,
                                host: host, provenance: .unavailable(reason: reason), heldSlots: [],
                                leaseLabel: nil, envelope: previous,
                                members: previous.map { members(of: $0, revision: job.lastKnown?.sourceRevision) } ?? [],
                                candidateCommit: nil, candidateTree: nil, isLastKnown: previous != nil))
            }
        }
        // 2. Held lease records. Only an adapter association joins them to a run.
        for resource in observation.buildLease.resources where resource.state == "held" {
            let slot = resource.pool + ":" + resource.id
            if let envelope = resource.envelope?.value,
               resource.correlation == "inferred" || resource.correlation == "explicit" {
                let revision = resource.correlationSource?.sourceRevision
                let id = IdentityJoin.runKey(envelope, host: host)
                let registered = rows[id]
                put(JobIdentity(
                    id: id, host: host,
                    provenance: resource.correlation == "inferred"
                        ? .inferred(method: resource.correlationSource?.method ?? "unknown", sourceRevision: revision)
                        : .supplied(sourceRevision: revision),
                    heldSlots: [slot], leaseLabel: resource.label, envelope: envelope,
                    members: registered?.members ?? members(of: envelope, revision: revision),
                    candidateCommit: registered?.candidateCommit, candidateTree: registered?.candidateTree,
                    isLastKnown: false))
            } else if resource.envelope != nil, resource.envelope?.value == nil {
                put(JobIdentity(id: unlinkedID(host, slot, resource), host: host,
                                provenance: .unavailable(reason: "metadata could not be understood"),
                                heldSlots: [slot], leaseLabel: resource.label, envelope: nil, members: [],
                                candidateCommit: nil, candidateTree: nil, isLastKnown: false))
            } else {
                put(JobIdentity(id: unlinkedID(host, slot, resource), host: host,
                                provenance: .unlinked(label: resource.label),
                                heldSlots: [slot], leaseLabel: resource.label, envelope: nil, members: [],
                                candidateCommit: nil, candidateTree: nil, isLastKnown: false))
            }
        }
        return order.map { rows[$0]! }.sorted { lhs, rhs in
            func rank(_ row: JobIdentity) -> Int { row.envelope != nil ? 0 : row.isUnlinked ? 2 : 1 }
            return rank(lhs) != rank(rhs) ? rank(lhs) < rank(rhs) : lhs.id < rhs.id
        }
    }

    private func unlinkedID(_ host: MachineIdentity, _ slot: String, _ resource: AdapterResource) -> String {
        ["unlinked", host.installationID.uuidString.lowercased(), slot,
         resource.identity?.pid.map(String.init) ?? "-", resource.identity?.processStart ?? "-"].joined(separator: "|")
    }
}
#endif
