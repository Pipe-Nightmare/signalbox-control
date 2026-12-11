import SignalboxCore
import SwiftUI

// The standing disclaimers (S-42): that the view is read-only, and that nothing shown is gate or landing evidence.
// Both are true of every view and both stay reachable: the window's info control lists them all. Each is drawn in
// line only while something on screen invites the mistake it guards against. The read-only note sits beside an
// unconfirmed holder or a branch on S-46's list, the moments a person looks for a button that is not there; the
// not-evidence note sits beside a gate result, which is where "tests passed" is shown, the moment a row could be read
// as proof. A capture has no info control, so it draws the triggered notes and no others. A fixture or replay label is
// not a disclaimer and is never hidden: a panel replay's footer is the one thing on its face that says it is a replay
// ([D-13](DECISIONS.md)), so that card keeps it ([D-17](DECISIONS.md)). State notes such as "The link ends when
// Control quits" are the card's own and are left as they are.
struct InfoNotes: Equatable {
    enum Note: String, CaseIterable, Equatable, Hashable {
        case readOnly, notEvidence
    }
    /// One note and the sentence that says it for this card.
    struct Entry: Equatable, Hashable {
        let note: Note
        let key: String
    }
    /// The read-only sentence. Every view of Control is read-only, whatever the card's own note says.
    static let readOnlyKey = "Read-only observation of the Studio lease source."
    /// The toolbar control's label, and the title of the popover it opens.
    static let controlKey = "info.control", titleKey = "info.title"
    static let symbol = "info.circle"
    /// Every note, triggered or not, in the order the info control lists them.
    let all: [Entry]
    /// The notes something on screen calls for.
    let triggered: Set<Note>
    /// The card's own note under the host's state: a state note or a fixture or replay label. Never the read-only note.
    let hostNote: String?
    /// The host's state is drawn: every view but the queues.
    let showsHost: Bool
    /// The card is a panel replay, whose footer is its replay label and is always drawn.
    let footerIsLabel: Bool
    private let footerKey: String

    init(_ content: CardContent) {
        all = [Entry(note: .readOnly, key: Self.readOnlyKey), Entry(note: .notEvidence, key: content.footerKey)]
        triggered = Set(Note.allCases.filter { Self.calls(for: $0, content) })
        hostNote = content.noteKey == Self.readOnlyKey ? nil : content.noteKey
        showsHost = !(content.destination == .queues && content.queues != nil)
        footerIsLabel = Self.isPanelReplay(content)
        footerKey = content.footerKey
    }
    func shows(_ note: Note) -> Bool { triggered.contains(note) }
    /// The sentences under the host's state, in order: its own note, then the read-only note where it is called for.
    var hostLines: [String] {
        guard showsHost else { return [] }
        return [hostNote].compactMap { $0 } + (shows(.readOnly) ? [Self.readOnlyKey] : [])
    }
    /// The sentences after the content, where the footer always was: the read-only note when no host is drawn to carry
    /// it, then the not-evidence note where it is called for or where it is the card's replay label.
    var footerLines: [String] {
        (shows(.readOnly) && !showsHost ? [Self.readOnlyKey] : []) + (shows(.notEvidence) || footerIsLabel ? [footerKey] : [])
    }
    /// Every sentence the card draws in line, in the order it draws them. A capture draws these and no other note.
    var inline: [String] { hostLines + footerLines }

    /// Whether what this card draws calls for `note`.
    static func calls(for note: Note, _ content: CardContent) -> Bool {
        switch note {
        case .readOnly: unconfirmedHolder(content) || branchNeedsHim(content)
        case .notEvidence: content.gate != nil
        }
    }
    /// A place or a device held by a claim nothing current confirms, in the overview, which is where they are drawn.
    static func unconfirmedHolder(_ content: CardContent) -> Bool {
        guard content.destination == .overview else { return false }
        let pools = content.resources?.pools.contains { ResourceRowsContent.places($0).contains { $0.state == .unconfirmed } } ?? false
        // A device's holder is unconfirmed where its lease is not the occupied one, as its row says (`devices.claim.unconfirmed`).
        let devices = content.devices?.devices.contains { $0.holder != nil && $0.lease != LeasePresentation.occupied.rawValue } ?? false
        return pools || devices
    }
    /// A branch whose owner's word is on S-46's list, where it is drawn: the queues, and since S-65 the one screen.
    static func branchNeedsHim(_ content: CardContent) -> Bool {
        guard content.destination == .queues || content.destination == .overview, let queues = content.queues else { return false }
        return queues.merge.contains { $0.items.contains(where: \.needsAttention) }
    }
    /// A card that shows a replayed panel beside the host: pairing, readiness, transfer, partition or recovery, or gate.
    static func isPanelReplay(_ content: CardContent) -> Bool {
        content.pairing != nil || content.workers != nil || content.transfer != nil || content.partition != nil || content.gate != nil
    }
}

/// The window's info control (S-42): one button in the toolbar that opens a popover listing every note.
struct InfoControl: View {
    let notes: InfoNotes
    var language = "en"
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            Label(PreviewStrings.text(InfoNotes.controlKey, language: language), systemImage: InfoNotes.symbol)
        }
        .help(PreviewStrings.text(InfoNotes.controlKey, language: language))
        .popover(isPresented: $open, arrowEdge: .bottom) { InfoPopover(notes: notes, language: language) }
    }
}

/// What the info control opens: its title, then every note, triggered or not.
struct InfoPopover: View {
    let notes: InfoNotes
    var language = "en"
    static let width: CGFloat = 320
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PreviewStrings.text(InfoNotes.titleKey, language: language)).typeStyle(.title)
            ForEach(notes.all, id: \.self) { entry in
                Text(PreviewStrings.text(entry.key, language: language)).typeStyle(.body)
                    .foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PreviewStrings.text(InfoNotes.titleKey, language: language))
    }
}
