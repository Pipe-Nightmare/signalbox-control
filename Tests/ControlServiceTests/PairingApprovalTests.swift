import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl

// MARK: - Helpers

// Approval (S-21): a Worker is approved only by the code a person read from its screen and typed
// here. Every test uses the injected clock and store; none touches a Keychain, a listener or the network.

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let code = "0A1B2C3D"
private let languages = ["en", "es", "de", "fr", "ja"]

/// A Worker named `ab00000N`, so a typed name has letters whose case can differ. `twin` makes a second
/// installation that answers to the same eight characters.
private func worker(_ n: Int = 1, instance: Int = 1, twin: Int = 1) -> PresentedWorker {
    PresentedWorker(machine: MachineIdentity(installationID: UUID(uuidString: String(format: "AB00%04d-0000-4000-8000-%012d", n, twin))!),
                    instanceID: UUID(uuidString: String(format: "CD00%04d-0000-4000-8000-000000000001", instance))!,
                    fingerprint: try! PublicKeyFingerprint(sha256: String(repeating: "a", count: 64)))
}
private func stored(_ n: Int, _ state: PairingState = .pending, twin: Int = 1, request: PairingRequest? = nil) -> PairingRecord {
    let peer = worker(n, twin: twin)
    return PairingRecord(machine: peer.machine, instanceID: peer.instanceID, fingerprint: peer.fingerprint, state: state, request: request)
}
private func frame(_ request: Int = 1) throws -> Data {
    let id = UUID(uuidString: String(format: "30000000-0000-0000-0000-%012d", request))!
    return try ControlFrameCodec.encode(ControlFrame(version: ProtocolVersion(), requestID: id, operation: .heartbeat(sequence: UInt64(request))))
}
private func rejection(_ result: Result<ControlFrame, PairingRejection>) -> PairingRejection? {
    if case .failure(let reason) = result { return reason }
    return nil
}
private func row(_ endpoint: PairingEndpoint, _ peer: PresentedWorker) -> PairingContent.Row? {
    endpoint.content().workers.first { $0.host == peer.host }
}
/// A directory for one store file and the lock file beside it.
private func scratch() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("approval-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}
/// One record appended per turn, from many threads at once, through several store values on one file.
private func hammer(_ stores: [FilePairingStore], turns: Int) {
    DispatchQueue.concurrentPerform(iterations: turns) { index in
        _ = try? stores[index % stores.count].update { $0.append(stored(index + 1)) }
    }
}
/// A store with nothing but load and save, as one that a single endpoint writes is.
private final class PlainStore: PairingStore, @unchecked Sendable {
    var records: [PairingRecord] = []
    var unreadable = false, unwritable = false
    func load() throws -> [PairingRecord] {
        if unreadable { throw CocoaError(.fileReadCorruptFile) }
        return records
    }
    func save(_ records: [PairingRecord]) throws {
        if unwritable { throw CocoaError(.fileWriteUnknown) }
        self.records = records
    }
}

@Suite(.serialized) @MainActor struct PairingApprovalTests {
    // MARK: The typed code

    @Test func theMatchingCodeApprovesAndOnlyThenMayTheWorkerSpeak() throws {
        let store = MemoryPairingStore()
        let endpoint = PairingEndpoint(store: store, clock: SteppedClock(start))
        let peer = worker()
        let request = try endpoint.enroll(peer, code: code).get()
        #expect(request == PairingRequest(code: code, lapsesAt: start.addingTimeInterval(120), wrongCodes: 0))
        #expect(endpoint.establish(peer) == .pendingApproval)
        let waiting = try #require(row(endpoint, peer))
        #expect(waiting.state == "pending" && waiting.code == code && waiting.codeLapsesInSeconds == 120 && waiting.codeAttemptsLeft == 3)

        let approved = try endpoint.approve(peer.machine, code: code).get()
        // The pin is what was presented; the code is used up and not kept.
        #expect(approved == PairingRecord(machine: peer.machine, instanceID: peer.instanceID, fingerprint: peer.fingerprint, state: .approved))
        #expect(try store.load() == [approved])
        #expect(endpoint.establish(peer) == nil)
        #expect(rejection(endpoint.receive(try frame(), from: peer)) == nil)
        let paired = try #require(row(endpoint, peer))
        #expect(paired.state == "approved" && paired.code == nil && paired.codeLapsesInSeconds == nil && paired.codeAttemptsLeft == nil)
        // Approving is not a message from the Worker: it leaves nothing in the log but what the Worker did.
        #expect(endpoint.events.map(\.outcome) == ["pending", "accepted"])
    }

    @Test func aWrongEmptyLapsedOrUsedCodeApprovesNothingAndNamesWhy() throws {
        let clock = SteppedClock(start), store = MemoryPairingStore()
        let endpoint = PairingEndpoint(store: store, clock: clock)
        let peer = worker()
        _ = try endpoint.enroll(peer, code: code).get()
        // Nothing typed is not a guess: it is refused by name and no attempt is spent.
        for nothing in ["", "   ", "\n\t"] { #expect(endpoint.approve(peer.machine, code: nothing) == .failure(.codeMissing)) }
        #expect(row(endpoint, peer)?.codeAttemptsLeft == 3)
        // A wrong code, of any length, is counted and approves nothing.
        #expect(endpoint.approve(peer.machine, code: "0A1B2C3E") == .failure(.codeMismatch(attemptsLeft: 2)))
        #expect(endpoint.approve(worker: "ab000001", code: "0A1B2C3") == .failure(.codeMismatch(attemptsLeft: 1)))
        #expect(try store.load().map(\.state) == [.pending])
        #expect(try store.load().first?.request?.wrongCodes == 2)
        #expect(row(endpoint, peer)?.state == "pending" && row(endpoint, peer)?.codeAttemptsLeft == 1)
        #expect(endpoint.establish(peer) == .pendingApproval)
        // The right code after its window is too late, however right it is.
        clock.set(start.addingTimeInterval(120))
        #expect(endpoint.approve(peer.machine, code: code) == .failure(.requestLapsed))
        #expect(row(endpoint, peer)?.state == "lapsed" && endpoint.establish(peer) == .pendingApproval)
        // A new request has its own code: the old one is now just a wrong code.
        _ = try endpoint.enroll(peer, code: "11112222").get()
        #expect(endpoint.approve(peer.machine, code: code) == .failure(.codeMismatch(attemptsLeft: 2)))
        let approved = try endpoint.approve(peer.machine, code: "11112222").get()
        #expect(approved.state == .approved && approved.request == nil)
        // Used: the same code a second time approves nothing more and changes nothing.
        #expect(endpoint.approve(peer.machine, code: "11112222") == .failure(.alreadyApproved))
        #expect(try store.load() == [approved])
        // The approved Worker asks again: its screen shows a new code, which is for comparison only.
        let again = try endpoint.enroll(peer, code: "33334444").get()
        #expect(row(endpoint, peer)?.state == "approved" && row(endpoint, peer)?.code == again.code && row(endpoint, peer)?.codeAttemptsLeft == nil)
        #expect(endpoint.approve(peer.machine, code: "33334444") == .failure(.alreadyApproved))
        #expect(endpoint.establish(peer) == nil)

        // Nobody by that name, a record with no code behind it, and a revoked Worker each have their own reason.
        #expect(endpoint.approve(worker(2).machine, code: code) == .failure(.unknownWorker))
        #expect(endpoint.approve(worker: "ab000009", code: code) == .failure(.unknownWorker))
        try endpoint.requestApproval(worker(3))
        #expect(endpoint.approve(worker(3).machine, code: code) == .failure(.requestLapsed))
        #expect(endpoint.establish(worker(3)) == .pendingApproval)
        _ = try endpoint.revoke(peer.machine).get()
        #expect(endpoint.approve(peer.machine, code: "33334444") == .failure(.workerRevoked))
    }

    @Test func caseAndSpacingInTheTypedCodeAndNameDoNotMatter() throws {
        #expect(PairingEndpoint.normalized(code: " 0a1b 2c3d\n") == code && PairingEndpoint.normalized(code: "\t ").isEmpty)
        for typed in ["0a1b2c3d", "0A1B 2C3D", "  0a 1b 2c 3d  ", "0A1b2C3d\n"] {
            let endpoint = PairingEndpoint(store: MemoryPairingStore(), clock: SteppedClock(start))
            _ = try endpoint.enroll(worker(), code: code).get()
            #expect(try endpoint.approve(worker: " AB000001\n", code: typed).get().state == .approved, Comment(rawValue: typed))
        }
        let endpoint = PairingEndpoint(store: MemoryPairingStore(), clock: SteppedClock(start))
        _ = try endpoint.enroll(worker(), code: code).get()
        // Punctuation is not spacing: it makes a different code.
        #expect(endpoint.approve(worker().machine, code: "0A1B-2C3D") == .failure(.codeMismatch(attemptsLeft: 2)))
        // A name is the whole eight characters: part of one names nobody.
        #expect(endpoint.approve(worker: "ab0000", code: code) == .failure(.unknownWorker))
        #expect(endpoint.approve(worker: "", code: code) == .failure(.unknownWorker))
    }

    @Test func theThirdWrongCodeEndsTheRequest() throws {
        let clock = SteppedClock(start), store = MemoryPairingStore()
        let endpoint = PairingEndpoint(store: store, clock: clock, policy: PairingPolicy(pendingRequests: 1))
        let peer = worker()
        _ = try endpoint.enroll(peer, code: code).get()
        #expect(endpoint.approve(peer.machine, code: "00000001") == .failure(.codeMismatch(attemptsLeft: 2)))
        #expect(endpoint.approve(peer.machine, code: "00000002") == .failure(.codeMismatch(attemptsLeft: 1)))
        #expect(endpoint.approve(peer.machine, code: "00000003") == .failure(.requestEnded))
        // Ended: the right code is too late, and the row has no code left to compare.
        #expect(endpoint.approve(peer.machine, code: code) == .failure(.requestEnded))
        let ended = try #require(row(endpoint, peer))
        #expect(ended.state == "ended" && ended.code == nil && ended.codeLapsesInSeconds == nil && ended.codeAttemptsLeft == nil)
        #expect(endpoint.establish(peer) == .pendingApproval)
        #expect(try store.load().first?.request?.wrongCodes == 3)
        // Nobody can approve an ended request, so it makes room for the next caller where an open one does not.
        _ = try endpoint.enroll(worker(2), code: "11112222").get()
        #expect(try store.load().map(\.machine) == [worker(2).machine])
        #expect(endpoint.enroll(worker(3), code: "33334444") == .failure(.requestsFull))
        _ = try endpoint.approve(worker(2).machine, code: "11112222").get()
        // The Worker asks again: a new code, a new window and all its attempts.
        _ = try endpoint.enroll(peer, code: "55556666").get()
        #expect(row(endpoint, peer)?.state == "pending" && row(endpoint, peer)?.codeAttemptsLeft == 3)
        #expect(try endpoint.approve(peer.machine, code: "55556666").get().state == .approved)
        // Where one attempt is allowed, the first wrong code is the last.
        let strict = PairingEndpoint(store: MemoryPairingStore(), clock: clock, policy: PairingPolicy(codeAttempts: 1))
        _ = try strict.enroll(peer, code: code).get()
        #expect(strict.content().workers.first?.codeAttemptsLeft == 1)
        #expect(strict.approve(peer.machine, code: "00000001") == .failure(.requestEnded))
        #expect(strict.content().workers.map(\.state) == ["ended"])
    }

    // MARK: Lasting, and revoked

    @Test func anApprovedWorkerStaysPairedPastTheOldLimitAndARevokedOneNeverPairsAgain() throws {
        let clock = SteppedClock(start)
        let endpoint = PairingEndpoint(store: MemoryPairingStore(), clock: clock)
        let peer = worker()
        _ = try endpoint.enroll(peer, code: code).get()
        _ = try endpoint.approve(peer.machine, code: code).get()
        // 600 seconds used to end an approval. Nothing ends one now but revoking it.
        let later: [TimeInterval] = [0, 599, 600, 601, 86_400, 86_400 * 3_650]
        for (index, seconds) in later.enumerated() {
            clock.set(start.addingTimeInterval(seconds))
            #expect(endpoint.establish(peer) == nil, Comment(rawValue: "\(seconds)"))
            #expect(rejection(endpoint.receive(try frame(index + 1), from: peer)) == nil, Comment(rawValue: "\(seconds)"))
        }
        #expect(endpoint.content().workers.map(\.state) == ["approved"])

        // Revoked: at once, in the middle of a session, and for good.
        #expect(try endpoint.revoke(worker: " AB000001 ").get().state == .revoked)
        #expect(rejection(endpoint.receive(try frame(99), from: peer)) == .revoked)
        #expect(endpoint.establish(peer) == .revoked)
        #expect(endpoint.enroll(peer, code: "11112222") == .failure(.revoked))
        #expect(endpoint.approve(peer.machine, code: "11112222") == .failure(.workerRevoked))
        clock.set(start.addingTimeInterval(86_400 * 7_300))
        #expect(endpoint.establish(peer) == .revoked)
        // Revoking again changes nothing and is not a failure; a Worker nobody recorded cannot be revoked.
        #expect(try endpoint.revoke(peer.machine).get().state == .revoked)
        #expect(endpoint.revoke(worker: "ab000002") == .failure(.unknownWorker))
        #expect(endpoint.revoke(worker(2).machine) == .failure(.unknownWorker))
        #expect(endpoint.content().workers.map(\.state) == ["revoked"] && endpoint.content().workers.first?.code == nil)

        // A request still open when its Worker is revoked goes with it.
        let other = worker(2)
        _ = try endpoint.enroll(other, code: "33334444").get()
        _ = try endpoint.revoke(other.machine).get()
        #expect(row(endpoint, other)?.state == "revoked" && row(endpoint, other)?.code == nil)
        #expect(endpoint.approve(other.machine, code: "33334444") == .failure(.workerRevoked))
    }

    // MARK: Two processes, one store

    @Test func approveAndRevokeThroughASecondStoreInstanceReachTheFirstWithoutLosingARecordWrittenBetween() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pairing.json")
        let clock = SteppedClock(start)
        // Held as two processes hold them: each endpoint has its own store value on the one file.
        let listener = PairingEndpoint(store: FilePairingStore(url: url), clock: clock)
        let owner = PairingEndpoint(store: FilePairingStore(url: url), clock: clock)
        let first = worker(1), second = worker(2)
        _ = try listener.enroll(first, code: code).get()
        // The request, its code and its lapse time are in the file: the second instance shows them.
        let seen = try #require(owner.content().workers.first)
        #expect(seen.host == "ab000001" && seen.state == "pending" && seen.code == code && seen.codeLapsesInSeconds == 120 && seen.codeAttemptsLeft == 3)
        #expect(owner.approve(worker: "ab000001", code: "FFFFFFFF") == .failure(.codeMismatch(attemptsLeft: 2)))
        #expect(listener.content().workers.first?.codeAttemptsLeft == 2 && listener.establish(first) == .pendingApproval)
        _ = try owner.approve(worker: "ab000001", code: code).get()
        // The listener reads the store before it decides: no restart, and nothing told it.
        #expect(listener.establish(first) == nil)
        #expect(rejection(listener.receive(try frame(), from: first)) == nil)

        // A request the listener records between the owner's two commands is still there after the second.
        _ = try listener.enroll(second, code: "11112222").get()
        _ = try owner.revoke(worker: "ab000001").get()
        let saved = try FilePairingStore(url: url).load()
        #expect(saved.map(\.state) == [.revoked, .pending] && saved.map(\.request?.code) == [nil, "11112222"])
        #expect(rejection(listener.receive(try frame(2), from: first)) == .revoked)
        #expect(listener.establish(first) == .revoked && listener.content().workers.map(\.state) == ["revoked", "pending"])
        // And the other way: an approval the owner makes is not undone by the listener's next write.
        _ = try owner.approve(worker: "ab000002", code: "11112222").get()
        _ = try listener.enroll(worker(3), code: "33334444").get()
        #expect(try FilePairingStore(url: url).load().map(\.state) == [.revoked, .approved, .pending])
        #expect(listener.establish(second) == nil)
        #expect(FileManager.default.fileExists(atPath: url.path + ".lock"))
    }

    @Test func writersOnSeveralInstancesOfOneFileTakeTurnsAndLoseNothing() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pairing.json")
        hammer([FilePairingStore(url: url), FilePairingStore(url: url), FilePairingStore(url: url)], turns: 48)
        let saved = try FilePairingStore(url: url).load()
        #expect(saved.count == 48 && Set(saved.map(\.machine)).count == 48)
    }

    @Test func anOpenRequestAndAnApprovalBothSurviveARestart() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pairing.json")
        let clock = SteppedClock(start), peer = worker()
        var endpoint = PairingEndpoint(store: FilePairingStore(url: url), clock: clock)
        _ = try endpoint.enroll(peer, code: code).get()
        #expect(endpoint.approve(peer.machine, code: "FFFF0000") == .failure(.codeMismatch(attemptsLeft: 2)))
        // Restarted halfway through the window: the request is as it was left, wrong code counted.
        clock.set(start.addingTimeInterval(60))
        endpoint = PairingEndpoint(store: FilePairingStore(url: url), clock: clock)
        let waiting = try #require(endpoint.content().workers.first)
        #expect(waiting.state == "pending" && waiting.code == code && waiting.codeLapsesInSeconds == 60 && waiting.codeAttemptsLeft == 2)
        #expect(try endpoint.approve(worker: "AB000001", code: code).get().state == .approved)
        // Restarted ten years on: still paired, and the file keeps no code and no end date.
        clock.set(start.addingTimeInterval(86_400 * 3_650))
        endpoint = PairingEndpoint(store: FilePairingStore(url: url), clock: clock)
        #expect(endpoint.establish(peer) == nil && endpoint.content().workers.map(\.state) == ["approved"])
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("\"approved\"") && !text.contains(code) && !text.contains("expire") && !text.contains("lapsesAt"))
    }

    @Test func anUnreadableOrHalfWrittenStoreRefusesEveryPeerAndNeverReadsAsEmpty() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pairing.json")
        let clock = SteppedClock(start)
        let endpoint = PairingEndpoint(store: FilePairingStore(url: url), clock: clock)
        let paired = worker(1), waiting = worker(2)
        _ = try endpoint.enroll(paired, code: code).get()
        _ = try endpoint.approve(paired.machine, code: code).get()
        _ = try endpoint.enroll(waiting, code: "11112222").get()
        #expect(endpoint.establish(paired) == nil && !endpoint.storeUnreadable)
        let whole = try Data(contentsOf: url)

        // Cut in half, emptied, or not records at all: each is damage, and none of them is "no Workers".
        for damaged in [Data(whole.prefix(whole.count / 2)), Data(), Data("not records".utf8)] {
            try damaged.write(to: url)
            #expect(endpoint.establish(paired) == .unpaired && endpoint.establish(waiting) == .unpaired)
            #expect(rejection(endpoint.receive(try frame(), from: paired)) == .unpaired)
            #expect(endpoint.enroll(worker(3), code: "33334444") == .failure(.notRecorded))
            #expect(endpoint.approve(waiting.machine, code: "11112222") == .failure(.storeUnreadable))
            #expect(endpoint.approve(worker: "ab000002", code: "11112222") == .failure(.storeUnreadable))
            #expect(endpoint.revoke(paired.machine) == .failure(.storeUnreadable))
            #expect(throws: PairingRejection.unpaired) { try endpoint.requestApproval(worker(4)) }
            let content = endpoint.content()
            #expect(content.storeUnreadable && content.workers.isEmpty && endpoint.storeUnreadable)
            // A second process sees the same, and its command changes nothing.
            let ran = PairingCommand.run(.approve(worker: "ab000002", code: "11112222"), store: FilePairingStore(url: url), clock: clock)
            #expect(ran.report.outcome == "storeUnreadable" && !ran.report.succeeded && ran.report.messageKey == "pairing.store.unreadable")
            #expect(ran.content.storeUnreadable && ran.content.workers.isEmpty)
            // Nothing wrote over the damage: the file is byte for byte what it was.
            #expect(try Data(contentsOf: url) == damaged)
        }
        // Repaired, the same endpoint trusts the same Worker again, and what was waiting still waits.
        try whole.write(to: url)
        #expect(endpoint.establish(paired) == nil && !endpoint.storeUnreadable)
        #expect(endpoint.content().workers.map(\.state) == ["approved", "pending"] && !endpoint.content().storeUnreadable)

        // No file yet is a different thing: no pairing yet. A place the lock cannot be made saves nothing and says so.
        let nowhere = FilePairingStore(url: directory.appendingPathComponent("missing/pairing.json"))
        let stranded = PairingEndpoint(store: nowhere, clock: clock)
        #expect(!stranded.storeUnreadable && stranded.content().workers.isEmpty)
        #expect(stranded.enroll(paired, code: code) == .failure(.notRecorded))
        #expect(stranded.approve(worker: "ab000001", code: code) == .failure(.notRecorded))
        #expect(stranded.revoke(paired.machine) == .failure(.notRecorded))
    }

    @Test func aStoreSavesNothingWhenItCannotReadWhenTheChangeFailsOrWhenNothingChanged() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pairing.json")
        let store = FilePairingStore(url: url)
        // Nothing changed: no file is made, only the lock beside where it will be.
        try store.update { _ in }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        try store.update { $0.append(stored(1)) }
        let saved = try Data(contentsOf: url)
        // A change that fails saves nothing, and what it returns otherwise comes back to the caller.
        #expect(throws: CocoaError.self) {
            try store.update { (records: inout [PairingRecord]) -> Void in records.removeAll(); throw CocoaError(.userCancelled) }
        }
        #expect(try Data(contentsOf: url) == saved)
        #expect(try store.update({ $0.count }) == 1)

        // A store with only load and save takes the plain step, and says which half failed.
        let plain = PlainStore()
        try plain.update { $0.append(stored(1)) }
        #expect(plain.records == [stored(1)])
        plain.unreadable = true
        #expect(throws: PairingStoreFailure.unreadable) { try plain.update { $0.removeAll() } }
        plain.unreadable = false; plain.unwritable = true
        #expect(throws: PairingStoreFailure.notSaved) { try plain.update { $0.removeAll() } }
        #expect(plain.records == [stored(1)])
        // An endpoint over it refuses by the same names.
        let endpoint = PairingEndpoint(store: plain, clock: SteppedClock(start))
        #expect(endpoint.enroll(worker(2), code: code) == .failure(.notRecorded))
        #expect(endpoint.revoke(worker(1).machine) == .failure(.notRecorded))
        plain.unreadable = true
        #expect(endpoint.revoke(worker(1).machine) == .failure(.storeUnreadable) && endpoint.storeUnreadable)

        let memory = MemoryPairingStore([stored(1)], failing: true)
        #expect(throws: PairingStoreFailure.notSaved) { try memory.update { $0.removeAll() } }
        #expect(try memory.update({ $0.count }) == 1)
        #expect(throws: CocoaError.self) { try memory.save([]) }
        let kept = MemoryPairingStore()
        try kept.save([stored(2)])
        #expect(try kept.load() == [stored(2)])
        // A store whose lock file cannot be made changes nothing; a file naming one Worker twice keeps the later record.
        let nowhere = FilePairingStore(url: directory.appendingPathComponent("missing/pairing.json"))
        #expect(throws: PairingStoreFailure.notSaved) { try nowhere.update { $0.append(stored(1)) } }
        let twice = PairingEndpoint(store: MemoryPairingStore([stored(1), stored(1, .revoked)]), clock: SteppedClock(start))
        #expect(twice.content().workers.map(\.state) == ["revoked"])
        // A wrong code that cannot be counted is not quietly forgiven: the attempt is refused as unsaved.
        let open = PairingRequest(code: code, lapsesAt: start.addingTimeInterval(120))
        let stuck = PairingEndpoint(store: MemoryPairingStore([stored(1, request: open)], failing: true), clock: SteppedClock(start))
        #expect(stuck.approve(worker(1).machine, code: "FFFFFFFF") == .failure(.notRecorded))
        #expect(stuck.approve(worker(1).machine, code: code) == .failure(.notRecorded))
        #expect(stuck.content().workers.map(\.state) == ["pending"] && stuck.content().workers.first?.codeAttemptsLeft == 3)
    }

    // MARK: The owner's command

    @Test func theCommandNamesTheWorkerItApprovedAndNeverSaysWhatTheCodeWas() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pairing.json")
        let clock = SteppedClock(start)
        _ = try PairingEndpoint(store: FilePairingStore(url: url), clock: clock).enroll(worker(), code: code).get()
        func run(_ action: PairingAction) -> PairingCommand.Result { PairingCommand.run(action, store: FilePairingStore(url: url), clock: clock) }

        // A wrong code: refused, counted, and the request still waits. The right code appears nowhere in what is printed.
        let wrong = run(.approve(worker: "ab000001", code: "FFFFFFFF"))
        #expect(wrong.report == PairingCommandReport(action: "approve", worker: "ab000001", outcome: "codeMismatch", succeeded: false,
                                                     attemptsLeft: 2, messageKey: "pairing.approval.codeMismatch"))
        #expect(wrong.content.command == wrong.report && wrong.content.workers.map(\.state) == ["pending"])
        #expect(wrong.content.workers.first?.codeAttemptsLeft == 2)
        // Its panel still counts the window down, and shows no code to copy back.
        #expect(wrong.content.workers.first?.code == nil && wrong.content.workers.first?.codeLapsesInSeconds == 120)
        let panel = String(decoding: try JSONEncoder().encode(wrong.content), as: UTF8.self)
        #expect(!panel.contains(code) && panel.contains("codeMismatch"))
        let refused = String(decoding: try wrong.report.printed(), as: UTF8.self)
        #expect(refused.contains("\"codeMismatch\"") && refused.contains("\"attemptsLeft\" : 2") && refused.contains("\"succeeded\" : false"))
        #expect(!refused.contains(code) && !wrong.report.message().contains(code))
        #expect(run(.approve(worker: "ab000001", code: "")).report.outcome == "codeMissing")

        // The code from the Worker's screen, typed as a person types it: approved, and the Worker is named.
        let right = run(.approve(worker: " AB000001", code: "0a1b 2c3d"))
        #expect(right.report == PairingCommandReport(action: "approve", worker: "ab000001", outcome: "approved", succeeded: true,
                                                     messageKey: "pairing.approval.approved"))
        #expect(right.content.workers.map(\.state) == ["approved"] && right.content.workers.first?.code == nil)
        let printed = String(decoding: try right.report.printed(), as: UTF8.self)
        #expect(printed.contains("\"approved\"") && printed.contains("\"succeeded\" : true") && !printed.contains("attemptsLeft") && !printed.contains(code))
        for language in languages {
            let message = right.report.message(language: language)
            #expect(message.contains("ab000001") && !message.contains("%"), Comment(rawValue: language + " " + message))
            let mismatch = wrong.report.message(language: language)
            #expect(mismatch.contains("2") && !mismatch.contains("%"), Comment(rawValue: language + " " + mismatch))
        }
        #expect(Set(languages.map { right.report.message(language: $0) }).count == 5)
        // The card says where its rows came from.
        let card = CardContent.pairing(right.content)
        #expect(card.noteKey == "pairing.command.note" && card.footerKey == "pairing.command.footer" && card.pairing == right.content)

        // The same code again, a Worker nobody recorded, then revoking: each says what it did or why not.
        #expect(run(.approve(worker: "ab000001", code: code)).report.outcome == "alreadyApproved")
        let unknown = run(.revoke(worker: "Nobody00"))
        #expect(unknown.report.outcome == "unknownWorker" && !unknown.report.succeeded && unknown.report.worker == "nobody00")
        #expect(unknown.report.message().contains("nobody00"))
        let revoked = run(.revoke(worker: "ab000001"))
        #expect(revoked.report == PairingCommandReport(action: "revoke", worker: "ab000001", outcome: "revoked", succeeded: true,
                                                       messageKey: "pairing.approval.revoked"))
        #expect(revoked.content.workers.map(\.state) == ["revoked"] && revoked.report.message().contains("ab000001"))
        #expect(run(.approve(worker: "ab000001", code: code)).report.outcome == "workerRevoked")
        #expect(try FilePairingStore(url: url).load().map(\.state) == [.revoked])
    }

    @Test func twoWorkersAnsweringToOneNameAreNeverGuessedBetween() throws {
        let open = PairingRequest(code: code, lapsesAt: start.addingTimeInterval(120))
        let store = MemoryPairingStore([stored(1, twin: 1, request: open), stored(1, twin: 2, request: open)])
        let before = try store.load()
        let ran = PairingCommand.run(.approve(worker: "ab000001", code: code), store: store, clock: SteppedClock(start))
        #expect(ran.report.outcome == "ambiguousWorker" && !ran.report.succeeded && ran.report.message().contains("ab000001"))
        #expect(PairingCommand.run(.revoke(worker: "ab000001"), store: store, clock: SteppedClock(start)).report.outcome == "ambiguousWorker")
        #expect(try store.load() == before)
        // Named by the machine itself, either one can still be approved.
        let endpoint = PairingEndpoint(store: store, clock: SteppedClock(start))
        #expect(try endpoint.approve(worker(1, twin: 2).machine, code: code).get().state == .approved)
        #expect(try store.load().map(\.state) == [.pending, .approved])
    }

    @Test func everyRefusalHasATypedCodeAndAMessageInEveryLanguage() {
        let all: [ApprovalRefusal] = [.unknownWorker, .ambiguousWorker, .codeMissing, .codeMismatch(attemptsLeft: 2), .requestEnded, .requestLapsed,
                                      .alreadyApproved, .workerRevoked, .storeUnreadable, .notRecorded]
        #expect(Set(all.map(\.code)).count == all.count && Set(all.map(\.messageKey)).count == all.count)
        #expect(ApprovalRefusal.codeMismatch(attemptsLeft: 1).code == ApprovalRefusal.codeMismatch(attemptsLeft: 2).code)
        #expect(all.filter { $0 != .storeUnreadable }.allSatisfy { $0.messageKey == "pairing.approval." + $0.code })
        for language in languages {
            for refusal in all {
                var left: Int?
                if case .codeMismatch(let attemptsLeft) = refusal { left = attemptsLeft }
                let report = PairingCommandReport(action: "approve", worker: "ab000001", outcome: refusal.code, succeeded: false, attemptsLeft: left,
                                                  messageKey: refusal.messageKey)
                let message = report.message(language: language)
                #expect(message != refusal.messageKey && !message.contains("%") && !message.isEmpty, Comment(rawValue: language + " " + refusal.code))
            }
        }
    }

    // MARK: Launcher

    @Test func theLauncherTakesAnApprovalOnlyWithItsWorkerItsCodeAndItsStore() throws {
        let approve = try PreviewOptions.parse(["--pairing", "approve", "ab000001", "--code", "0A1B 2C3D", "--pairing-store", "/s/pairing.json"])
        #expect(approve.pairing == .approve(worker: "ab000001", code: "0A1B 2C3D") && approve.pairingStore?.path == "/s/pairing.json" && !approve.pairingHelp)
        let captured = try PreviewOptions.parse(["--pairing-store", "/s/pairing.json", "--capture", "/o.json", "--capture-format", "inspector-json",
                                                 "--code", "", "--pairing", "approve", "ab000001"])
        // An empty code reaches the endpoint, which refuses it by name; the order of the flags does not matter.
        #expect(captured.pairing == .approve(worker: "ab000001", code: "") && captured.captureFormat == .inspectorJSON && captured.capture?.path == "/o.json")
        let revoke = try PreviewOptions.parse(["--pairing", "revoke", "ab000001", "--pairing-store", "/s/pairing.json"])
        #expect(revoke.pairing == .revoke(worker: "ab000001"))
        let help = try PreviewOptions.parse(["--pairing", "help"])
        #expect(help.pairingHelp && help.pairing == nil && help.pairingStore == nil)
        #expect(try PreviewOptions.parse([]).pairing == nil && !PreviewOptions.parse([]).pairingHelp)
        // A link replay may record its request in a named store; it is still only a replay.
        let replay = try PreviewOptions.parse(["--link-replay", "loopback", "--pairing-store", "/s/pairing.json"])
        #expect(replay.linkReplay && replay.pairingStore?.path == "/s/pairing.json" && replay.pairing == nil)

        // Anything short of one whole command is answered with the usage, never with a guess.
        let store = ["--pairing-store", "/s/pairing.json"]
        let incomplete: [[String]] = [
            ["--pairing"], ["--pairing", "approve"], ["--pairing", "approve", "ab000001"] + store, ["--pairing", "approve", "ab000001", "--code", code],
            ["--pairing", "approve", "--code", code] + store, ["--pairing", "approve", " ", "--code", code] + store,
            ["--pairing", "approve", "ab000001", "--code"], ["--pairing", "revoke", "ab000001", "--code", code] + store,
            ["--pairing", "revoke", "ab000001"], ["--pairing", "trust", "ab000001"] + store, ["--pairing", "status"],
            ["--code", code], ["--code", code] + store, ["--pairing", "help", "--code", code], ["--pairing", "help"] + store,
            ["--pairing", "help", "--capture", "/o.png"], ["--pairing", "help", "--pairing", "help"],
            ["--pairing", "approve", "ab000001", "--code", code, "--code", code] + store,
            ["--pairing", "approve", "ab000001", "--pairing", "revoke", "ab000002", "--code", code] + store,
            ["--pairing", "approve", "ab000001", "--code", code, "--fixture", "active"] + store,
            ["--pairing", "approve", "ab000001", "--code", code, "--service", "live"] + store,
            ["--pairing", "approve", "ab000001", "--code", code, "--observe", "live"] + store,
            ["--pairing", "approve", "ab000001", "--code", code, "--pairing-replay", "/s.json"] + store,
            ["--pairing", "approve", "ab000001", "--code", code, "--link-identity", "status"] + store,
            ["--pairing", "revoke", "ab000001", "--link-replay", "loopback"] + store, ["--pairing", "help", "--link-replay", "loopback"],
        ]
        for arguments in incomplete {
            #expect(throws: PreviewError.invalidPairingCommand, Comment(rawValue: arguments.joined(separator: " "))) { try PreviewOptions.parse(arguments) }
        }
        // A store is named only for the command or the replay that uses it, and only by an absolute path that is a file's.
        for arguments in [store, store + ["--fixture", "active"], store + ["--link-identity", "status"], ["--pairing-store", "pairing.json", "--link-replay", "loopback"],
                          ["--pairing-store", "/", "--link-replay", "loopback"], ["--pairing-store", "/a/../b.json", "--link-replay", "loopback"]] {
            #expect(throws: PreviewError.invalidArguments, Comment(rawValue: arguments.joined(separator: " "))) { try PreviewOptions.parse(arguments) }
        }
    }

    // MARK: Rendering, catalog

    private func shown() -> PairingContent {
        func request(_ seconds: TimeInterval, wrong: Int = 0) -> PairingRequest {
            PairingRequest(code: code, lapsesAt: start.addingTimeInterval(seconds), wrongCodes: wrong)
        }
        return PairingContent(records: [stored(1, request: request(90)), stored(2, request: request(90, wrong: 2)), stored(3, request: request(90, wrong: 3)),
                                        stored(4, request: request(0)), stored(5, .approved, request: request(30)), stored(6, .approved),
                                        stored(7, .revoked, request: request(90)), stored(8)],
                              events: [], now: start)
    }

    @Test func aRowSaysWhetherACodeCanStillApproveItAndAnApprovalNamesNoEnd() throws {
        let content = shown()
        #expect(content.workers.map(\.host) == (1...8).map { "ab00000\($0)" })
        #expect(content.workers.map(\.state) == ["pending", "pending", "ended", "lapsed", "approved", "approved", "revoked", "pending"])
        // A code is shown while its request is open; attempts only while a typed code could still approve.
        #expect(content.workers.map(\.code) == [code, code, nil, nil, code, nil, nil, nil])
        #expect(content.workers.map(\.codeLapsesInSeconds) == [90, 90, nil, nil, 30, nil, nil, nil])
        #expect(content.workers.map(\.codeAttemptsLeft) == [3, 1, nil, nil, nil, nil, nil, nil])
        let exported = try content.json()
        #expect(try JSONDecoder.pairing.decode(PairingContent.self, from: exported) == content)
        let text = String(decoding: exported, as: UTF8.self)
        #expect(text.contains("\"codeAttemptsLeft\" : 1") && text.contains("\"ended\"") && !text.contains("expire") && !text.contains("command"))
        // Another policy's limit is the one the rows count down from.
        let strict = PairingContent(records: [stored(1, request: PairingRequest(code: code, lapsesAt: start.addingTimeInterval(90), wrongCodes: 1))],
                                    events: [], now: start, codeAttempts: 1)
        #expect(strict.workers.map(\.state) == ["ended"])
    }

    @Test func theCodeFieldApprovedMismatchLapseAndRevokeRenderInEveryLanguageAndTheCatalogCoversTheirKeys() throws {
        var content = shown()
        let approved = PairingCommandReport(action: "approve", worker: "ab000006", outcome: "approved", succeeded: true, messageKey: "pairing.approval.approved")
        content.command = approved
        let keys = ["pairing.code.field", "pairing.code.attempts", "pairing.approved.lasting", "pairing.state.ended", "pairing.state.lapsed",
                    "pairing.state.approved", "pairing.state.revoked", "pairing.command.note", "pairing.command.footer", "pairing.command.help",
                    "pairing.approval.approved", "pairing.approval.revoked", "pairing.approval.unknownWorker", "pairing.approval.ambiguousWorker",
                    "pairing.approval.codeMissing", "pairing.approval.codeMismatch", "pairing.approval.requestEnded", "pairing.approval.requestLapsed",
                    "pairing.approval.alreadyApproved", "pairing.approval.workerRevoked", "pairing.approval.notRecorded", "pairing.store.unreadable"]
        #expect(Set(keys).count == keys.count)
        var renders: [Data] = []
        for language in languages {
            for key in keys {
                let value = PreviewStrings.bundle(language).localizedString(forKey: key, value: "MISSING", table: nil)
                #expect(value != "MISSING" && value != key, Comment(rawValue: language + " " + key))
            }
            #expect(PreviewStrings.text("pairing.code.attempts", language: language).contains("%d"))
            #expect(PreviewStrings.text("pairing.approval.codeMismatch", language: language).contains("%d"))
            #expect(PreviewStrings.text("pairing.approval.approved", language: language).contains("%@"))
            #expect(PreviewStrings.text("pairing.approval.revoked", language: language).contains("%@"))
            // The usage gives both commands whole, in the flags as they are typed.
            let help = PreviewStrings.text("pairing.command.help", language: language)
            for flag in ["--pairing approve <", "--pairing revoke <", "--code <", "--pairing-store <"] {
                #expect(help.contains(flag), Comment(rawValue: language + " " + flag))
            }
            let png = try NativeCapture.png(CardContent.pairing(content), language: language)
            #expect(png.count > 10_000)
            renders.append(png)
        }
        #expect(Set(renders).count == 5)
        // In English the rule is said in the field's own words and in the usage: the code comes from the Worker's screen.
        #expect(PreviewStrings.text("pairing.code.field").contains("Worker’s screen") && PreviewStrings.text("pairing.code.field").contains("Never copy it from this Mac"))
        #expect(PreviewStrings.text("pairing.command.help").contains("never copy it from this Mac"))

        // Approved, refused, and no command at all are each a state of the panel; so are the rows a code can and cannot approve.
        var states: Set<Data> = [renders[0]]
        var refused = content
        refused.command = PairingCommandReport(action: "approve", worker: "ab000001", outcome: "codeMismatch", succeeded: false, attemptsLeft: 2,
                                               messageKey: "pairing.approval.codeMismatch")
        states.insert(try NativeCapture.png(CardContent.pairing(refused)))
        var plain = content; plain.command = nil
        states.insert(try NativeCapture.png(CardContent.pairing(plain)))
        var spent = plain
        spent.workers = spent.workers.map { var row = $0; row.codeAttemptsLeft = nil; return row }
        states.insert(try NativeCapture.png(CardContent.pairing(spent)))
        var unpaired = plain
        unpaired.workers = unpaired.workers.filter { $0.state != "approved" }
        states.insert(try NativeCapture.png(CardContent.pairing(unpaired)))
        // A command's panel has no code in its rows; a waiting row there still shows its window, its attempts and the rule.
        var typed = refused
        typed.workers = typed.workers.map { var row = $0; row.code = nil; return row }
        #expect(typed.workers.contains { $0.codeAttemptsLeft != nil } && typed != refused)
        states.insert(try NativeCapture.png(CardContent.pairing(typed)))
        var bare = typed
        bare.workers = bare.workers.map { var row = $0; row.codeLapsesInSeconds = nil; row.codeAttemptsLeft = nil; return row }
        states.insert(try NativeCapture.png(CardContent.pairing(bare)))
        #expect(states.count == 7)
        #expect(CardContent.pairing(plain).noteKey == "pairing.note" && CardContent.pairing(plain).footerKey == "Pairing replay is not gate or landing evidence.")
        // A command's panel exports the command with its rows, and never a code for the Worker it approved.
        let exported = String(decoding: try content.json(), as: UTF8.self)
        #expect(exported.contains("\"command\"") && exported.contains("\"pairing.approval.approved\""))
        #expect(try JSONDecoder.pairing.decode(PairingContent.self, from: content.json()) == content)
    }
}

// MARK: The board's request detail (S-125)

extension PairingApprovalTests {
    @Test func aRequestsDetailNamesItsWindowAndTriesAndOpeningItApprovesNothing() throws {
        let clock = SteppedClock(start), store = MemoryPairingStore()
        let endpoint = PairingEndpoint(store: store, clock: clock)
        let peer = worker()
        _ = try endpoint.enroll(peer, code: code).get()
        // One wrong code typed and 30 seconds gone: two tries and a minute and a half left.
        #expect(endpoint.approve(peer.machine, code: "0A1B2C3E") == .failure(.codeMismatch(attemptsLeft: 2)))
        clock.set(start.addingTimeInterval(30))
        let before = try store.load()
        let content = endpoint.content()
        let row = try #require(content.workers.first { $0.host == peer.host })
        let identity = LinkIdentityContent(.setupNeeded(.notCreated))
        let link = LinkSnapshot(state: "listening", port: 4433, startCounter: 1, error: nil, identity: identity, pairing: content,
                                workers: WorkerContent(workers: [], capacity: CapacityGrouping(studioPlaces: nil, rows: [])))
        let rows = MachineRows.setup(link)
        #expect(rows.map(\.id) == ["request." + peer.host] && rows[0].state == "Waiting for approval")
        let detail = MachineDetail.request(row, link: link)
        #expect(detail.subtitle == "Waiting for approval" && detail.facts.map(\.label) == ["Lapses in", "Attempts left"], Comment(rawValue: "\(detail.facts)"))
        #expect(detail.facts.map(\.value) == ["90 s", "2"], Comment(rawValue: "\(detail.facts.map(\.value))"))
        #expect(detail.path == .workerLink && detail.message?.contains("Opening it here approves nothing") == true)
        // The code is never on the panel or in its diagnostics: it is read from the Worker's own screen.
        #expect(!(detail.facts + detail.diagnostics).contains { $0.value.contains(code) })
        // The key and the credential are diagnostics only.
        #expect(detail.diagnostics.map(\.label) == ["Key", "Trust"] && detail.diagnostics[0].identifier)
        // Reading and drawing the request changed nothing: the record is as it was and the Worker still waits.
        for language in languages {
            _ = MachineDetail.request(row, link: link, language: language).spoken(language: language)
        }
        #expect(try store.load() == before && endpoint.establish(peer) == .pendingApproval)
        // Only the existing approval, with the Worker's own code, approves it.
        _ = try endpoint.approve(peer.machine, code: code).get()
        #expect(try #require(endpoint.content().workers.first { $0.host == peer.host }).state == "approved")
        #expect(MachineRows.setup(LinkSnapshot(state: "listening", port: 4433, startCounter: 1, error: nil, identity: identity,
                                               pairing: endpoint.content(), workers: link.workers)).isEmpty)
    }
}
