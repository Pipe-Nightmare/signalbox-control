import Foundation
import SignalboxCore

// A permanent fake peer. A scenario names Workers (with their approval state) and the frames each
// sends; the replay runs them through a real `PairingEndpoint` with a stepped clock and an in-memory
// store, so a capture shows exactly what the endpoint decided. It claims no network trust, no TLS
// result and no installation result: those are S-18.
struct PairingScenario: Codable, Equatable {
    struct Worker: Codable, Equatable {
        let name: String
        let installation: UUID
        let instance: UUID
        let fingerprint: String
        /// `unpaired`, `pending`, `approved` or `revoked`.
        let state: String
        /// Approval lifetime for an approved Worker; the policy default when omitted.
        let approvalSeconds: Double?
        /// Present a different fingerprint than the one pinned (a swapped key).
        let presentedFingerprint: String?
        let credential: String?
    }
    struct Step: Codable, Equatable {
        let worker: String
        /// `heartbeat`, `again` (resend the last frame), `pause`, `executePartition`, `oversized`,
        /// `unsupportedMajor`, `arbitraryCommand` or `truncated`.
        let frame: String
        /// Seconds after the scenario start at which the frame arrives; omitted keeps the previous time.
        let atSeconds: Double?
    }
    let version: Int
    let workers: [Worker]
    let steps: [Step]
}

enum PairingReplayError: Error, Equatable { case unsupportedVersion, unknownFrame(String), badWorker(String) }

final class SteppedClock: PresentationClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date) { current = start }
    func now() -> Date { lock.lock(); defer { lock.unlock() }; return current }
    func set(_ date: Date) { lock.lock(); current = date; lock.unlock() }
}

enum PairingReplay {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func load(_ url: URL) throws -> PairingScenario {
        try JSONDecoder().decode(PairingScenario.self, from: Data(contentsOf: url))
    }

    static func run(_ scenario: PairingScenario) throws -> PairingContent {
        guard scenario.version == 1 else { throw PairingReplayError.unsupportedVersion }
        let clock = SteppedClock(start)
        let endpoint = PairingEndpoint(store: MemoryPairingStore(), clock: clock)
        var peers: [String: (pinned: PresentedWorker, presented: PresentedWorker)] = [:]
        for worker in scenario.workers {
            let machine = MachineIdentity(installationID: worker.installation)
            guard let pinned = try? PublicKeyFingerprint(sha256: worker.fingerprint),
                  let presented = try? PublicKeyFingerprint(sha256: worker.presentedFingerprint ?? worker.fingerprint)
            else { throw PairingReplayError.badWorker(worker.name) }
            let credential = try worker.credential.map {
                guard let reference = CredentialReference(label: $0) else { throw PairingReplayError.badWorker(worker.name) }
                return reference
            }
            let peer = PresentedWorker(machine: machine, instanceID: worker.instance, fingerprint: pinned)
            peers[worker.name] = (peer, PresentedWorker(machine: machine, instanceID: worker.instance, fingerprint: presented))
            switch worker.state {
            case "unpaired": break
            case "pending": try endpoint.requestApproval(peer, credential: credential)
            case "approved":
                try endpoint.requestApproval(peer, credential: credential)
                try endpoint.approve(machine, lifetime: worker.approvalSeconds)
            case "revoked":
                try endpoint.requestApproval(peer, credential: credential)
                try endpoint.approve(machine); try endpoint.revoke(machine)
            default: throw PairingReplayError.badWorker(worker.name)
            }
        }
        var last: [String: Data] = [:]
        for (index, step) in scenario.steps.enumerated() {
            if let at = step.atSeconds { clock.set(start.addingTimeInterval(at)) }
            guard let peer = peers[step.worker]?.presented else { throw PairingReplayError.badWorker(step.worker) }
            let bytes = step.frame == "again" ? (last[step.worker] ?? Data())
                                              : try frame(step.frame, index: index, peer: peer)
            last[step.worker] = bytes
            // A Worker connects (pinning a session) and then speaks; a refused connect is the outcome.
            if endpoint.establish(peer) != nil { continue }
            _ = endpoint.receive(bytes, from: peer)
        }
        return endpoint.content()
    }

    /// Deterministic frames, so a replay is reproducible.
    static func frame(_ kind: String, index: Int, peer: PresentedWorker) throws -> Data {
        let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index + 1))!
        func encoded(_ operation: ControlOperation) throws -> Data {
            try ControlFrameCodec.encode(ControlFrame(requestID: id, operation: operation))
        }
        func rebuilt(_ transform: (String) -> String) throws -> Data {
            let payload = Data(try encoded(.heartbeat(sequence: UInt64(index))).dropFirst(4))
            let changed = Data(transform(String(decoding: payload, as: UTF8.self)).utf8)
            let count = UInt32(changed.count)
            return Data([UInt8(count >> 24), UInt8((count >> 16) & 255), UInt8((count >> 8) & 255), UInt8(count & 255)]) + changed
        }
        switch kind {
        case "heartbeat": return try encoded(.heartbeat(sequence: UInt64(index)))
        case "pause": return try encoded(.pause)
        case "executePartition":
            let controller = ControllerIdentity(machine: peer.machine, instanceID: peer.instanceID, epoch: 1)
            let attempt = AttemptReference(run: RunIdentity(controller: controller, runID: id), partitionID: "p", generation: 1)
            return try encoded(.executePartition(PartitionCommand(attempt: attempt, artifactID: "artifact")))
        case "oversized":
            return Data([0, 1, 0, 1]) + Data(repeating: 0x20, count: 16)
        case "unsupportedMajor":
            return try rebuilt { $0.replacingOccurrences(of: "\"major\":1", with: "\"major\":2") }
        case "arbitraryCommand":
            return try rebuilt { $0.replacingOccurrences(of: "{\"operation\"", with: "{\"command\":\"rm -rf /\",\"operation\"") }
        case "truncated": return Data([0, 0, 0])
        default: throw PairingReplayError.unknownFrame(kind)
        }
    }
}
