import Foundation
import SignalboxCore
import Testing
@testable import SignalboxControl
// The disclaimers (S-42): the read-only note and the not-evidence note are drawn in line only while something shown calls
// for one, and a capture keeps its fixture or replay label. Since S-116 (D-52) no notes control or popover lists them: a
// note nothing calls for is not drawn anywhere. Read on the composed text the card draws, not on pixels.
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let languages = ["en", "es", "de", "fr", "ja"]
private func fixture(_ name: String) throws -> Data { try Data(contentsOf: repository.appendingPathComponent("Tests/Fixtures/" + name)) }
private func pools(_ name: String) throws -> ResourceRowsContent {
    ResourceRowsContent(try PoolReport.decode(try fixture(name)), failure: nil, ageSeconds: nil)
}
private func unconfirmed(_ pool: ResourceRowsContent.Pool) -> Int {
    ResourceRowsContent.places(pool).filter { $0.state == .unconfirmed }.count
}
/// The full fixture's pools with only these of them: `confirmed` keeps the pools whose every holder is confirmed.
private func pools(confirmed: Bool) throws -> ResourceRowsContent {
    var full = try pools("pools-full.json")
    full.pools = full.pools.filter { (unconfirmed($0) == 0) == confirmed }
    return full
}
/// The overview as the service route draws it, with these pools, queues and devices.
@MainActor private func service(_ resources: ResourceRowsContent?, queues: QueuesContent? = nil, devices: PhysicalDeviceContent? = nil,
                                 showing destination: Destination = .overview) -> CardContent {
    var content = CardContent.service(.connected(ServiceSnapshot(epoch: UUID(), revision: 1, admission: .open, clients: 1, work: [], studio: .notObserved,
                                                               resources: resources.map { ResourceReading(resources: $0, queues: queues ?? .notObserved) })))
    content.devices = devices
    if resources == nil { content.queues = queues }
    return content.showing(destination)
}
/// One queue whose only branch is in this state, as its owner wrote it.
private func queues(_ state: String) -> QueuesContent {
    var queues = QueuesContent.notObserved
    queues.mergeState = "observed"
    queues.merge = [QueuesContent.MergeQueue(owner: "lvla", state: "observed", reason: nil, runnerState: "running", lastKnown: false, ageSeconds: 4,
                                             membershipComplete: true, memberCount: 1,
                                             items: [QueuesContent.MergeItem(kind: "merge", branch: "feature/s-1", submittedCommit: nil, state: state, detail: nil, position: 1)],
                                             ownerErrors: 0)]
    return queues
}
/// A gate result whose tests passed, as a gate replay concludes one.
private func gate() throws -> GateContent {
    let object: [String: Any] = ["label": "replay fixture", "candidate": "0123456789ab", "plan": "plan", "run": "1a2b3c4d", "verdict": "complete",
                                 "verdictCode": 0, "testsPassed": "yes", "gatePassed": "notEstablished", "landed": "notEstablished",
                                 "accepted": "notEstablished", "partitions": [], "notices": [], "handoff": "none", "fullGateProof": false,
                                 "passStampWritten": false]
    return try JSONDecoder.pairing.decode(GateContent.self, from: try JSONSerialization.data(withJSONObject: object))
}
private let readOnly = InfoNotes.readOnlyKey
@Suite @MainActor struct InfoNotesTests {
    @Test func anOverviewWithOnlyConfirmedHoldersTriggersNoNote() throws {
        let resources = try pools(confirmed: true)
        // The fixture still has holders: every one of them is confirmed.
        #expect(resources.pools.contains { ResourceRowsContent.places($0).contains { $0.state == .held } })
        let content = service(resources)
        let notes = InfoNotes(content)
        #expect(notes.triggered.isEmpty)
        #expect(!notes.inline.contains(readOnly) && !notes.inline.contains(content.footerKey), Comment(rawValue: "\(notes.inline)"))
        // The card's own state notes are not disclaimers, and are left as they are.
        #expect(content.serviceNotes == ["service.quit.note"] && StudioCard(content: content).notes == notes)
    }
    @Test func oneUnconfirmedHolderTriggersTheReadOnlyNoteOnceHoweverManyThereAre() throws {
        let full = try pools("pools-full.json")
        let devices = PhysicalDeviceContent(try DeviceReport.decode(try fixture("devices-mixed.json")), failure: nil, ageSeconds: nil)
        // The full fixture's one unconfirmed place, and beneath the host every device held by a claim nothing confirms.
        let many = full.pools.map(unconfirmed).reduce(0, +) + devices.devices.filter { $0.holder != nil && $0.lease != LeasePresentation.occupied.rawValue }.count
        #expect(many > 1, Comment(rawValue: "\(many) unconfirmed holders"))
        for content in [service(full), service(full, devices: devices)] {
            let notes = InfoNotes(content)
            #expect(notes.triggered == [.readOnly])
            #expect(notes.inline.filter { $0 == readOnly }.count == 1, Comment(rawValue: "\(notes.inline)"))
            // In line beside the host's state, where the pools are drawn beside it.
            #expect(notes.hostLines == [readOnly] && notes.footerLines.isEmpty)
        }
    }
    @Test func aDeviceHeldByAClaimNothingConfirmsTriggersTheReadOnlyNote() throws {
        let devices = PhysicalDeviceContent(try DeviceReport.decode(try fixture("devices-mixed.json")), failure: nil, ageSeconds: nil)
        let held = devices.devices.filter { $0.holder != nil }
        #expect(held.contains { $0.lease != LeasePresentation.occupied.rawValue } && held.contains { $0.lease == LeasePresentation.occupied.rawValue })
        #expect(InfoNotes(service(try pools(confirmed: true), devices: devices)).triggered == [.readOnly])
        var confirmed = devices
        confirmed.devices = devices.devices.filter { $0.holder == nil || $0.lease == LeasePresentation.occupied.rawValue }
        #expect(InfoNotes(service(try pools(confirmed: true), devices: confirmed)).triggered.isEmpty)
    }
    @Test func aBranchThatNeedsHimTriggersTheReadOnlyNoteInTheQueuesView() throws {
        for state in QueuesContent.attentionStates {
            let notes = InfoNotes(service(try pools(confirmed: true), queues: queues(state), showing: .queues))
            #expect(notes.triggered == [.readOnly])
            // The queues view draws no host, so the note takes the footer's place.
            #expect(!notes.showsHost && notes.hostLines.isEmpty && notes.footerLines == [readOnly])
        }
        // A queued branch, or one in a word this app has never seen, calls for nothing.
        for state in ["queued", "Conflict", "needs_intervention"] {
            #expect(InfoNotes(service(try pools(confirmed: true), queues: queues(state), showing: .queues)).triggered.isEmpty)
        }
        // Since S-65 the overview is the one screen and draws the merge queues too, so a branch that needs him calls for it
        // there as well, under the host's state.
        let overview = InfoNotes(service(try pools(confirmed: true), queues: queues("conflict")))
        #expect(overview.triggered == [.readOnly] && overview.showsHost && overview.hostLines.contains(readOnly) && overview.footerLines.isEmpty)
    }
    @Test func aGateResultTriggersTheNotEvidenceNoteAndBothNotesCanShowTogether() throws {
        let card = CardContent.gate(try gate())
        let notes = InfoNotes(card)
        #expect(notes.triggered == [.notEvidence] && notes.footerLines == [card.footerKey])
        #expect(notes.inline.filter { $0 == card.footerKey }.count == 1)
        // A gate result beside an unconfirmed holder.
        var both = service(try pools("pools-full.json"))
        both.gate = try gate()
        let together = InfoNotes(both)
        #expect(together.triggered == [.readOnly, .notEvidence])
        #expect(together.inline == [readOnly, both.footerKey], Comment(rawValue: "\(together.inline)"))
    }
    @Test func noNoteIsListedBeyondWhatTheCardDrawsInLine() throws {
        // S-116: no notes control. What a card says of its notes is what it draws, and a note nothing calls for is nowhere.
        let cards = [service(try pools(confirmed: true)), service(try pools("pools-full.json")), CardContent.gate(try gate()),
                     service(try pools(confirmed: true), queues: queues("conflict"), showing: .queues),
                     FixturePresentation(.active).content, FixturePresentation(.unreadable).content, CardContent.service(.connecting)]
        for card in cards {
            let notes = InfoNotes(card)
            #expect(notes.inline == notes.hostLines + notes.footerLines)
            if !notes.shows(.readOnly) { #expect(!notes.inline.contains(readOnly), Comment(rawValue: "\(notes.inline)")) }
            if !notes.shows(.notEvidence) && !notes.footerIsLabel { #expect(!notes.inline.contains(card.footerKey), Comment(rawValue: "\(notes.inline)")) }
        }
    }
    @Test func aCaptureWithNoTriggerContainsNeitherSentenceAndStillCarriesItsFixtureLabel() throws {
        for fixture in StudioFixture.allCases {
            let content = FixturePresentation(fixture).content
            let notes = InfoNotes(content)
            #expect(notes.triggered.isEmpty)
            #expect(!notes.inline.contains(readOnly) && !notes.inline.contains(content.footerKey), Comment(rawValue: "\(notes.inline)"))
            // What says it is a fixture stays on its face: the connection label in the header, and its own note.
            #expect(CardHeader(content).connectionKey == "Fixture preview")
            #expect(notes.hostLines == ["Presentation data only. No live sources connected."])
        }
        // A panel replay's footer is the one thing on its face that says it is a replay: it stays.
        let gate = CardContent.gate(try gate())
        #expect(InfoNotes(gate).footerIsLabel && InfoNotes(gate).footerLines == [gate.footerKey])
    }
    @Test func theNotesControlsWordsAreGoneAndEachNotesSentenceRemainsInEveryLanguage() throws {
        for language in languages {
            let bundle = PreviewStrings.bundle(language)
            // The notes control and its popover are gone (S-116), and their words with them.
            for key in ["info.control", "info.title"] {
                #expect(bundle.localizedString(forKey: key, value: "MISSING", table: nil) == "MISSING", Comment(rawValue: "\(language) \(key)"))
            }
            // Each note's sentence is the existing one, said in this language.
            for key in [readOnly, "Live observation is not gate or landing evidence."] {
                #expect(bundle.localizedString(forKey: key, value: "MISSING", table: nil) != "MISSING", Comment(rawValue: "\(language) \(key)"))
            }
        }
    }
}
