import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// MARK: - Helpers

private let hexA = String(repeating: "a", count: 64)
private let hexB = String(repeating: "b", count: 64)
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func worker(_ n: Int = 1, instance: Int = 1, fingerprint: String = hexA) -> PresentedWorker {
    PresentedWorker(machine: MachineIdentity(installationID: UUID(uuidString: String(format: "10000%03d-0000-0000-0000-000000000001", n))!),
                    instanceID: UUID(uuidString: String(format: "20000%03d-0000-0000-0000-000000000001", instance))!,
                    fingerprint: try! PublicKeyFingerprint(sha256: fingerprint))
}
private func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "30000000-0000-0000-0000-%012d", n))! }
private func frame(_ operation: ControlOperation = .heartbeat(sequence: 1), request: Int = 1, version: ProtocolVersion = ProtocolVersion()) throws -> Data {
    try ControlFrameCodec.encode(ControlFrame(version: version, requestID: id(request), operation: operation))
}
private func endpoint(_ store: any PairingStore = MemoryPairingStore(), clock: SteppedClock = SteppedClock(start),
                      policy: PairingPolicy = .standard) -> PairingEndpoint {
    PairingEndpoint(store: store, clock: clock, policy: policy)
}
/// Pairs `peer` the only way there is: it asks with a code, and that code is typed back.
private func pair(_ peer: PresentedWorker, on endpoint: PairingEndpoint, code: String = "0A1B2C3D") throws {
    _ = try endpoint.enroll(peer, code: code).get()
    _ = try endpoint.approve(peer.machine, code: code).get()
}
/// An endpoint with one approved Worker whose session is already pinned.
private func approved(_ peer: PresentedWorker = worker(), clock: SteppedClock = SteppedClock(start),
                      policy: PairingPolicy = .standard) throws -> PairingEndpoint {
    let result = endpoint(clock: clock, policy: policy)
    try pair(peer, on: result)
    #expect(result.establish(peer) == nil)
    return result
}
private func rejection(_ result: Result<ControlFrame, PairingRejection>) -> PairingRejection? {
    if case .failure(let reason) = result { return reason }
    return nil
}
private func raw(_ operation: ControlOperation = .heartbeat(sequence: 1), edit: (String) -> String) throws -> Data {
    let payload = Data(try frame(operation).dropFirst(4))
    let changed = Data(edit(String(decoding: payload, as: UTF8.self)).utf8)
    let count = UInt32(changed.count)
    return Data([UInt8(count >> 24), UInt8((count >> 16) & 255), UInt8((count >> 8) & 255), UInt8(count & 255)]) + changed
}
private func attempt(_ peer: PresentedWorker) -> AttemptReference {
    let controller = ControllerIdentity(machine: peer.machine, instanceID: peer.instanceID, epoch: 1)
    return AttemptReference(run: RunIdentity(controller: controller, runID: id(9)), partitionID: "p", generation: 1)
}
private func temp(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("pairing-\(UUID().uuidString)-\(name)")
}

@Suite(.serialized) @MainActor struct PairingTests {
    // MARK: Trust

    @Test func approvedUnexpiredPeerEstablishesPinnedSessionAndSpeaks() throws {
        let peer = worker()
        let endpoint = try approved(peer)
        let accepted = try endpoint.receive(frame(), from: peer).get()
        #expect(accepted.operation.kind == .heartbeat)
        #expect(endpoint.events.last == PairingEvent(host: peer.host, outcome: "accepted", operation: "heartbeat", messageKey: "pairing.accepted"))
    }

    @Test func unknownPendingAndRevokedPeersFailWithTheirOwnReason() throws {
        let stranger = worker(1), waiting = worker(2), revoked = worker(3)
        let endpoint = endpoint()
        #expect(endpoint.establish(stranger) == .unpaired)
        try endpoint.requestApproval(waiting)
        #expect(endpoint.establish(waiting) == .pendingApproval)
        try pair(revoked, on: endpoint); _ = try endpoint.revoke(revoked.machine).get()
        #expect(endpoint.establish(revoked) == .revoked)
        for peer in [stranger, waiting, revoked] {
            #expect(rejection(endpoint.receive(try frame(), from: peer)) != nil)
        }
        #expect(endpoint.events.map(\.outcome) == ["unpaired", "pending", "revoked", "unpaired", "pending", "revoked"])
    }

    // S-21 changed this rule on purpose: the request is short-lived, the approval is not.
    @Test func anApprovalHasNoExpiryAndAnAlreadyPinnedSessionKeepsWorking() throws {
        let clock = SteppedClock(start)
        let peer = worker()
        let endpoint = try approved(peer, clock: clock)
        #expect(rejection(endpoint.receive(try frame(), from: peer)) == nil)
        clock.set(start.addingTimeInterval(599))
        #expect(rejection(endpoint.receive(try frame(request: 2), from: peer)) == nil)
        clock.set(start.addingTimeInterval(600))
        #expect(rejection(endpoint.receive(try frame(request: 3), from: peer)) == nil)
        #expect(endpoint.establish(peer) == nil)
    }

    @Test func aSwappedKeyOrAnotherInstallationIsNotTheApprovedPeer() throws {
        let peer = worker()
        let endpoint = try approved(peer)
        let swapped = worker(fingerprint: hexB)
        #expect(endpoint.establish(swapped) == .pinMismatch)
        #expect(rejection(endpoint.receive(try frame(), from: swapped)) == .pinMismatch)
        let reinstalled = worker(instance: 2)
        #expect(endpoint.establish(reinstalled) == .identityMismatch)
        // The genuine peer still has to establish again because a failed check drops the session.
        #expect(rejection(endpoint.receive(try frame(), from: peer)) == .noSession)
    }

    @Test func aFrameNeedsAnEstablishedSessionAndRevocationEndsItMidStream() throws {
        let peer = worker()
        let endpoint = endpoint()
        try pair(peer, on: endpoint)
        #expect(rejection(endpoint.receive(try frame(), from: peer)) == .noSession)
        #expect(endpoint.establish(peer) == nil)
        #expect(rejection(endpoint.receive(try frame(), from: peer)) == nil)
        _ = try endpoint.revoke(peer.machine).get()
        #expect(rejection(endpoint.receive(try frame(request: 2), from: peer)) == .revoked)
        // A revoked Worker cannot be approved again by the same call; it must pair afresh.
        #expect(endpoint.approve(peer.machine, code: "0A1B2C3D") == .failure(.workerRevoked))
    }

    @Test func approvalOwnerCallsOnUnknownPeersFailAndRequestsNeverApprove() throws {
        let peer = worker()
        let endpoint = endpoint()
        #expect(endpoint.approve(peer.machine, code: "0A1B2C3D") == .failure(.unknownWorker))
        #expect(endpoint.revoke(peer.machine) == .failure(.unknownWorker))
        let first = try endpoint.requestApproval(peer)
        #expect(first.state == .pending && first.request == nil)
        // Asking again, even with another key, returns the same pending record and approves nothing.
        #expect(try endpoint.requestApproval(worker(fingerprint: hexB)) == first)
        #expect(endpoint.establish(peer) == .pendingApproval)
    }

    @Test func aFingerprintThatIsNotPublicSha256HexIsRefusedBeforeAnyPeerExists() {
        for bad in ["", "abc", String(repeating: "A", count: 64), String(repeating: "g", count: 64), String(repeating: "a", count: 65)] {
            #expect(throws: TrustRejection.invalidFingerprint) { try PublicKeyFingerprint(sha256: bad) }
        }
    }

    // MARK: Frames

    @Test func replayedOversizedMalformedUnsupportedAndCommandFramesAreRejected() throws {
        let peer = worker()
        let endpoint = try approved(peer)
        let good = try frame()
        #expect(rejection(endpoint.receive(good, from: peer)) == nil)
        #expect(rejection(endpoint.receive(good, from: peer)) == .replayed)
        #expect(rejection(endpoint.receive(Data([0, 0x41, 0, 1]) + Data(repeating: 32, count: 8), from: peer)) == .frame(.oversized))
        #expect(rejection(endpoint.receive(Data([0, 0, 0]), from: peer)) == .frame(.truncatedHeader))
        #expect(rejection(endpoint.receive(Data([0, 0, 0, 0]), from: peer)) == .frame(.emptyPayload))
        #expect(rejection(endpoint.receive(Data([0, 0, 0, 9, 1]), from: peer)) == .frame(.lengthMismatch))
        #expect(rejection(endpoint.receive(Data([0, 0, 0, 2]) + Data("{}".utf8), from: peer)) == .frame(.malformed))
        let major = try raw { $0.replacingOccurrences(of: "\"major\":1", with: "\"major\":2") }
        #expect(rejection(endpoint.receive(major, from: peer)) == .frame(.unsupportedMajor))
        let command = try raw { $0.replacingOccurrences(of: "{\"operation\"", with: "{\"command\":\"rm -rf /\",\"operation\"") }
        #expect(rejection(endpoint.receive(command, from: peer)) == .frame(.malformed))
    }

    @Test func controllerCommandsFromAWorkerAreNeverAccepted() throws {
        let peer = worker()
        let endpoint = try approved(peer)
        let operations: [ControlOperation] = [
            .pause, .drain, .cancelAttempt(attempt(peer)),
            .executePartition(PartitionCommand(attempt: attempt(peer), artifactID: "artifact")),
            .requestSnapshot(SourceIdentity(machine: peer.machine, localSourceID: "x"))]
        for (index, operation) in operations.enumerated() {
            let result = endpoint.receive(try frame(operation, request: index + 1), from: peer)
            #expect(rejection(result) == .notWorkerOperation(operation.kind), Comment(rawValue: operation.kind.rawValue))
        }
        #expect(Set(PairingEndpoint.workerOperations) == [.capabilities, .heartbeat, .readinessSnapshot, .admissionResponse, .productAcknowledgement, .evidenceOffer,
                                                          .attemptRefused])
    }
    /// B-27: on 2026-12-16 the MacBook's `attemptRefused` was turned away here as not a Worker operation, so the link never
    /// saw it and Control renewed the refused attempt 41 times. A Worker's report reaches the link; it is still its own frame.
    @Test func aWorkersRefusedAttemptReportReachesTheLink() throws {
        let peer = worker()
        let endpoint = try approved(peer)
        let controller = ControllerIdentity(machine: MachineIdentity(installationID: id(7)), instanceID: id(8), epoch: 1)
        let report = AttemptRefusalReport(orderID: id(5), attempt: AttemptIdentity(run: RunIdentity(controller: controller, runID: id(9)),
            partitionID: "unit-remote", generation: 1), refusal: "adapter", adapterRefusal: "adapter", detail: nil, cleanupConfirmed: true)
        let accepted = try endpoint.receive(frame(.attemptRefused(report), request: 2, version: ProtocolVersion(minor: 7)), from: peer).get()
        #expect(accepted.operation == .attemptRefused(report))
    }

    @Test func aRejectedFrameDoesNotUseUpItsRequestID() throws {
        let peer = worker()
        let endpoint = try approved(peer)
        #expect(rejection(endpoint.receive(try frame(.pause, request: 1), from: peer)) == .notWorkerOperation(.pause))
        #expect(rejection(endpoint.receive(try frame(.heartbeat(sequence: 1), request: 1), from: peer)) == nil)
        #expect(rejection(endpoint.receive(try frame(.heartbeat(sequence: 1), request: 1), from: peer)) == .replayed)
    }

    /// B-03. A Worker reports at least every ten seconds, so three days linked is 25 920 frames.
    @Test func aWorkerLinkedForDaysKeepsHavingItsFramesAcceptedAndARecentFrameIsStillAReplay() throws {
        let peer = worker()
        let endpoint = try approved(peer)
        let frames = 3 * 24 * 60 * 6, remembered = PairingPolicy.standard.rememberedRequests
        var refused: [String] = []
        for n in 1...frames where refused.isEmpty {
            if let reason = rejection(endpoint.receive(try frame(.heartbeat(sequence: UInt64(n)), request: n), from: peer)) {
                refused.append("frame \(n): \(reason.code)")
            }
        }
        #expect(refused == [])
        // Each of the most recent frames is still refused when it is sent again, also after the Worker dials again.
        #expect(endpoint.establish(peer) == nil)
        let passed = try ((frames - remembered + 1)...frames).filter {
            rejection(endpoint.receive(try frame(.heartbeat(sequence: UInt64($0)), request: $0), from: peer)) != .replayed
        }
        #expect(passed == [])
        // The refused repeats used up nothing: the next new frame is taken and all of those are still remembered but the oldest.
        #expect(rejection(endpoint.receive(try frame(request: frames + 1), from: peer)) == nil)
        #expect(rejection(endpoint.receive(try frame(request: frames - remembered + 2), from: peer)) == .replayed)
    }

    /// What is remembered is exactly the most recent accepted frames, and only the oldest is let go of.
    @Test func replayMemoryHoldsTheMostRecentRequestIDsAndLetsGoOfTheOldestFirst() throws {
        let peer = worker()
        let endpoint = try approved(peer, policy: PairingPolicy(rememberedRequests: 3))
        for n in 1...5 { #expect(rejection(endpoint.receive(try frame(request: n), from: peer)) == nil) }
        for n in [5, 4, 3, 3] { #expect(rejection(endpoint.receive(try frame(request: n), from: peer)) == .replayed, Comment(rawValue: "\(n)")) }
        // 1 and 2 left when 4 and 5 arrived. Taking 2 again remembers it and lets go of 3, the oldest held.
        #expect(rejection(endpoint.receive(try frame(request: 2), from: peer)) == nil)
        for n in [2, 5, 4] { #expect(rejection(endpoint.receive(try frame(request: n), from: peer)) == .replayed, Comment(rawValue: "\(n)")) }
        #expect(rejection(endpoint.receive(try frame(request: 3), from: peer)) == nil)
    }

    /// The memory's size is its limit, however many frames a Worker has sent.
    @Test func theReplayMemoryNeverHoldsMoreThanItsLimit() {
        var memory = RecentRequests()
        for n in 1...10_000 { memory.remember(id(n), limit: 4096) }
        #expect(memory.count == 4096)
        #expect(memory.contains(id(10_000)) && memory.contains(id(5905)) && !memory.contains(id(5904)) && !memory.contains(id(1)))
        // An ID already held is not taken twice, so it pushes nothing out.
        memory.remember(id(10_000), limit: 4096)
        #expect(memory.count == 4096 && memory.contains(id(5905)))
    }

    @Test func dialingAgainOrLosingThePinDoesNotForgetWhatWasSeen() throws {
        let peer = worker()
        let endpoint = try approved(peer)
        #expect(rejection(endpoint.receive(try frame(), from: peer)) == nil)
        // A new `control` lane pins the session again; the memory is the Worker's, not the lane's.
        #expect(endpoint.establish(peer) == nil)
        #expect(rejection(endpoint.receive(try frame(), from: peer)) == .replayed)
        // A caller with another key takes the pin away. Pinned again, the frame is still a replay.
        #expect(endpoint.establish(worker(fingerprint: hexB)) == .pinMismatch)
        #expect(rejection(endpoint.receive(try frame(), from: peer)) == .noSession)
        #expect(endpoint.establish(peer) == nil)
        #expect(rejection(endpoint.receive(try frame(), from: peer)) == .replayed)
    }

    @Test func aPolicyThatRemembersNothingStillRefusesTheFrameJustTaken() throws {
        let peer = worker()
        let endpoint = try approved(peer, policy: PairingPolicy(rememberedRequests: 0))
        #expect(rejection(endpoint.receive(try frame(request: 1), from: peer)) == nil)
        #expect(rejection(endpoint.receive(try frame(request: 1), from: peer)) == .replayed)
        #expect(rejection(endpoint.receive(try frame(request: 2), from: peer)) == nil)
    }

    @Test func twoWorkersKeepSeparateReplayMemory() throws {
        let a = worker(1), b = worker(2)
        let endpoint = endpoint()
        for peer in [a, b] { try pair(peer, on: endpoint); _ = endpoint.establish(peer) }
        #expect(rejection(endpoint.receive(try frame(), from: a)) == nil)
        #expect(rejection(endpoint.receive(try frame(), from: b)) == nil)
        #expect(rejection(endpoint.receive(try frame(), from: a)) == .replayed)
    }

    @Test func everyRejectionHasATypedCodeAndATranslatedMessage() {
        let all: [PairingRejection] = [.unpaired, .pendingApproval, .revoked, .identityMismatch, .pinMismatch,
            .noSession, .replayed, .notWorkerOperation(.pause),
            .frame(.oversized), .frame(.unsupportedMajor), .frame(.unsupportedMinor), .frame(.malformed),
            .frame(.truncatedHeader), .frame(.emptyPayload), .frame(.lengthMismatch)]
        #expect(Set(all.map(\.code)).count == all.count)
        #expect(PairingRejection.frame(.oversized).messageKey == "pairing.reject.oversized")
        #expect(PairingRejection.frame(.unsupportedMinor).messageKey == "pairing.reject.version")
        #expect(PairingRejection.frame(.lengthMismatch).messageKey == "pairing.reject.malformed")
        for language in ["en", "es", "de", "fr", "ja"] {
            for reason in all {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: reason.messageKey, value: "MISSING", table: nil) != "MISSING",
                        Comment(rawValue: language + " " + reason.messageKey))
            }
        }
    }

    // MARK: Credentials and persistence

    @Test func onlyAKeychainReferenceIsAcceptedAsACredential() throws {
        #expect(CredentialReference(label: "keychain:signalbox.worker-1")?.label == "keychain:signalbox.worker-1")
        for bad in ["", "keychain:", "hunter2", "-----BEGIN PRIVATE KEY-----", "keychain:has space", "keychain:" + String(repeating: "a", count: 49),
                    "keychain:a/b"] {
            #expect(CredentialReference(label: bad) == nil, Comment(rawValue: bad))
        }
        #expect(throws: (any Error).self) { try JSONDecoder().decode(CredentialReference.self, from: Data("\"secret-token\"".utf8)) }
        let reference = CredentialReference(label: "keychain:signalbox.worker-1")!
        #expect(!"\(reference)".contains("worker-1") && !String(reflecting: reference).contains("secret"))
    }

    @Test func recordsPersistWithoutAnySecretAndSurviveARestart() throws {
        let url = temp("records.json")
        defer { try? FileManager.default.removeItem(at: url) }
        let peer = worker()
        let first = endpoint(FilePairingStore(url: url))
        defer { try? FileManager.default.removeItem(atPath: url.path + ".lock") }
        // One Worker waits with a credential reference beside it; another is paired with its code.
        try first.requestApproval(worker(2), credential: CredentialReference(label: "keychain:signalbox.worker-1"))
        try pair(peer, on: first)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("keychain:signalbox.worker-1") && text.contains(hexA))
        #expect(!text.contains("PRIVATE") && !text.contains("password") && !text.contains("secret"))
        let restarted = endpoint(FilePairingStore(url: url))
        #expect(restarted.establish(peer) == nil)
        #expect(rejection(restarted.receive(try frame(), from: peer)) == nil)
        #expect(restarted.content().workers.map(\.hasCredentialReference) == [false, true])
        // The code that approved is used up: the file keeps no code for the approved Worker.
        #expect(!text.contains("0A1B2C3D") && !text.contains("expiresAt"))
    }

    @Test func anUnreadableStoreTrustsNobodyAndCannotApprove() throws {
        let url = temp("broken.json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        let peer = worker()
        let broken = endpoint(FilePairingStore(url: url))
        #expect(broken.storeUnreadable)
        #expect(broken.establish(peer) == .unpaired)
        #expect(throws: PairingRejection.unpaired) { try broken.requestApproval(peer) }
        #expect(broken.content().storeUnreadable)
        #expect(try FilePairingStore(url: temp("absent.json")).load().isEmpty)
    }

    @Test func aFailedSaveLeavesTheApprovalUnchanged() throws {
        let peer = worker()
        let store = MemoryPairingStore(failing: true)
        let endpoint = endpoint(store)
        #expect(throws: (any Error).self) { try endpoint.requestApproval(peer) }
        #expect(endpoint.content().workers.isEmpty)
        #expect(endpoint.establish(peer) == .unpaired)
    }

    @Test func contentAndEventsNeverCarryTheFullKeyRequestIDOrCredential() throws {
        let peer = worker()
        let endpoint = endpoint()
        try endpoint.requestApproval(worker(2), credential: CredentialReference(label: "keychain:signalbox.worker-1"))
        try pair(peer, on: endpoint)
        _ = endpoint.establish(peer)
        _ = endpoint.receive(try frame(request: 77), from: peer)
        let json = String(decoding: try endpoint.content().json(), as: UTF8.self)
        #expect(!json.contains(hexA) && json.contains(String(hexA.prefix(12))))
        #expect(!json.contains(id(77).uuidString) && !json.contains("keychain") && !json.contains(peer.machine.installationID.uuidString.lowercased()))
        #expect(json.contains(peer.host))
    }

    @Test func contentOrdersWorkersByHostAndAnApprovedRowNamesNoExpiry() throws {
        let clock = SteppedClock(start)
        let a = worker(2), b = worker(1)
        let endpoint = endpoint(clock: clock)
        try endpoint.requestApproval(b)
        try pair(a, on: endpoint)
        var content = endpoint.content()
        #expect(content.workers.map(\.host) == [b.host, a.host])
        #expect(content.workers.map(\.state) == ["pending", "approved"])
        clock.set(start.addingTimeInterval(86_400 * 365))
        content = endpoint.content()
        #expect(content.workers.map(\.state) == ["pending", "approved"])
        let json = String(decoding: try content.json(), as: UTF8.self)
        #expect(!json.contains("expire") && !json.contains("code"))
    }

    @Test func theEventLogIsBounded() throws {
        let endpoint = endpoint()
        for _ in 0..<(PairingEndpoint.eventLimit + 10) { _ = endpoint.establish(worker()) }
        #expect(endpoint.events.count == PairingEndpoint.eventLimit)
    }

    // MARK: Replay (the permanent fake peer)

    private func scenario(_ steps: [PairingScenario.Step], workers: [PairingScenario.Worker]? = nil) -> PairingScenario {
        func entry(_ name: String, _ n: Int, _ state: String, presented: String? = nil,
                   credential: String? = nil) -> PairingScenario.Worker {
            PairingScenario.Worker(name: name, installation: UUID(uuidString: String(format: "10000%03d-0000-0000-0000-000000000001", n))!,
                                   instance: UUID(uuidString: String(format: "20000%03d-0000-0000-0000-000000000001", n))!,
                                   fingerprint: hexA, state: state, presentedFingerprint: presented, credential: credential)
        }
        return PairingScenario(version: 1, workers: workers ?? [
            entry("ok", 1, "approved", credential: "keychain:signalbox.ok"), entry("wait", 2, "pending"),
            entry("gone", 3, "revoked"), entry("long", 4, "approved"), entry("swap", 5, "approved", presented: hexB),
            entry("none", 6, "unpaired")], steps: steps)
    }
    private func step(_ worker: String, _ frame: String, at: Double? = nil) -> PairingScenario.Step {
        PairingScenario.Step(worker: worker, frame: frame, atSeconds: at)
    }

    @Test func replayRunsAcceptedAndRejectedFakePeersThroughTheEndpoint() throws {
        let steps = [step("ok", "heartbeat"), step("ok", "again"), step("ok", "pause"), step("ok", "executePartition"),
                     step("ok", "oversized"), step("ok", "unsupportedMajor"), step("ok", "arbitraryCommand"), step("ok", "truncated"),
                     step("wait", "heartbeat"), step("gone", "heartbeat"), step("long", "heartbeat", at: 86_400),
                     step("swap", "heartbeat"), step("none", "heartbeat")]
        let content = try PairingReplay.run(scenario(steps))
        // A day on, the approved Worker is still accepted: an approval does not run out.
        #expect(content.events.map(\.outcome) == ["accepted", "replayed", "operation", "operation", "frame.oversized",
                                                  "frame.unsupportedMajor", "frame.malformed", "frame.truncatedHeader",
                                                  "pending", "revoked", "accepted", "pinMismatch", "unpaired"])
        #expect(content.events[0].operation == "heartbeat" && content.events[1].operation == nil)
        let states = Dictionary(uniqueKeysWithValues: content.workers.map { ($0.host, $0.state) })
        #expect(states["10000001"] == "approved" && states["10000002"] == "pending")
        #expect(Set(content.workers.map(\.state)) == ["approved", "pending", "revoked"])
        #expect(content.workers.filter(\.hasCredentialReference).count == 1)
    }

    @Test func replayRefusesBadScenariosInsteadOfGuessing() throws {
        #expect(throws: PairingReplayError.unsupportedVersion) {
            try PairingReplay.run(PairingScenario(version: 2, workers: [], steps: []))
        }
        #expect(throws: PairingReplayError.unknownFrame("run")) { try PairingReplay.run(scenario([step("ok", "run")])) }
        #expect(throws: PairingReplayError.badWorker("ghost")) { try PairingReplay.run(scenario([step("ghost", "heartbeat")])) }
        let template = scenario([]).workers[0]
        func variant(name: String = "w", state: String = "approved", fingerprint: String? = nil, presented: String? = nil,
                     credential: String? = nil) -> PairingScenario.Worker {
            PairingScenario.Worker(name: name, installation: template.installation, instance: template.instance,
                                   fingerprint: fingerprint ?? hexA, state: state,
                                   presentedFingerprint: presented, credential: credential)
        }
        for bad in [variant(state: "mystery"), variant(fingerprint: "xyz"), variant(presented: "xyz"), variant(credential: "plaintext-secret")] {
            #expect(throws: PairingReplayError.badWorker("w")) { try PairingReplay.run(scenario([], workers: [bad])) }
        }
        // `again` before any frame was sent is an empty, rejected frame and not a crash.
        let content = try PairingReplay.run(scenario([step("ok", "again")]))
        #expect(content.events.map(\.outcome) == ["frame.truncatedHeader"])
    }

    @Test func aScenarioFileRoundTripsAndReplaysDeterministically() throws {
        let url = temp("scenario.json")
        defer { try? FileManager.default.removeItem(at: url) }
        let built = scenario([step("ok", "heartbeat"), step("none", "heartbeat")])
        try JSONEncoder().encode(built).write(to: url)
        #expect(try PairingReplay.load(url) == built)
        #expect(try PairingReplay.run(PairingReplay.load(url)) == PairingReplay.run(built))
        #expect(throws: (any Error).self) { try PairingReplay.load(temp("absent.json")) }
    }

    // MARK: Launcher, rendering, catalog

    @Test func theLauncherAcceptsAPairingReplayOnlyOnItsOwn() throws {
        let options = try PreviewOptions.parse(["--pairing-replay", "/s.json", "--capture", "/o.json", "--capture-format", "inspector-json"])
        #expect(options.pairingReplay?.path == "/s.json" && options.captureFormat == .inspectorJSON)
        for args in [["--pairing-replay", "relative.json"], ["--pairing-replay", "/s.json", "--fixture", "active"],
                     ["--pairing-replay", "/s.json", "--service", "live"], ["--pairing-replay", "/s.json", "--observe", "live"]] {
            #expect(throws: (any Error).self) { try PreviewOptions.parse(args) }
        }
        // The JSON export still needs a source that has something to export.
        #expect(throws: (any Error).self) { try PreviewOptions.parse(["--capture-format", "inspector-json"]) }
    }

    @Test func aCaptureWritesTheCardOrTheJSONItIsBuiltFrom() throws {
        let content = try PairingReplay.run(scenario([step("ok", "heartbeat"), step("wait", "heartbeat"), step("ok", "pause")]))
        let png = temp("pairing.png"), json = temp("pairing.json")
        defer { try? FileManager.default.removeItem(at: png); try? FileManager.default.removeItem(at: json) }
        try NativeCapture.write(PreviewOptions.parse(["--pairing-replay", "/s.json", "--capture", png.path]), pairing: content)
        try NativeCapture.write(PreviewOptions.parse(["--pairing-replay", "/s.json", "--capture", json.path,
                                                      "--capture-format", "inspector-json"]), pairing: content)
        #expect(try Data(contentsOf: png).count > 10_000)
        #expect(try JSONDecoder.pairing.decode(PairingContent.self, from: Data(contentsOf: json)) == content)
        // No destination means nothing is written.
        try NativeCapture.write(PreviewOptions.parse(["--pairing-replay", "/s.json"]), pairing: content)
    }

    @Test func pairingRendersInEveryLanguageAndTheCatalogCoversItsKeys() throws {
        let content = try PairingReplay.run(scenario([step("ok", "heartbeat"), step("wait", "heartbeat"), step("gone", "heartbeat"),
                                                       step("long", "heartbeat", at: 10)]))
        let keys = ["Worker pairing", "Pairing replay is not gate or landing evidence.", "pairing.title", "pairing.overview",
                    "pairing.empty", "pairing.events", "pairing.note", "pairing.store.unreadable", "pairing.fingerprint",
                    "pairing.approved.lasting", "pairing.credential.stored", "pairing.credential.none", "pairing.state.pending",
                    "pairing.state.approved", "pairing.state.revoked", "pairing.accepted"]
        var renders: [Data] = []
        for language in ["en", "es", "de", "fr", "ja"] {
            for key in keys {
                #expect(PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING",
                        Comment(rawValue: language + " " + key))
            }
            let png = try NativeCapture.png(CardContent.pairing(content), language: language)
            #expect(png.count > 10_000)
            renders.append(png)
        }
        #expect(Set(renders).count == 5)
        // The wording for an approval that ran out is gone with the rule, and so is the wording for a
        // Worker refused for having sent too many frames (B-03).
        for gone in ["pairing.expires", "pairing.state.expired", "pairing.reject.expired", "pairing.reject.budget"] {
            #expect(PreviewStrings.bundle("en").localizedString(forKey: gone, value: "MISSING", table: nil) == "MISSING")
        }
        // Empty, unreadable-store and capped states are native states too.
        let empty = PairingContent(records: [], events: [], now: start)
        let unreadable = PairingContent(records: [], events: [], now: start, storeUnreadable: true)
        #expect(try NativeCapture.png(CardContent.pairing(empty)) != NativeCapture.png(CardContent.pairing(unreadable)))
        let many = PairingContent(records: (1...12).map { PairingRecord(machine: worker($0).machine, instanceID: id($0), fingerprint: worker($0).fingerprint,
                                                                        state: .pending) },
                                  events: [], now: start)
        #expect(many.workers.count == 12 && PairingView.renderedRowLimit == 8)
        #expect(try NativeCapture.png(CardContent.pairing(many)).count > 10_000)
        #expect(CardContent.pairing(empty).pairing == empty && FixturePresentation(.active).content.pairing == nil)
    }
}
