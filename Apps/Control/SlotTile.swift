import SignalboxCore
import SwiftUI

// One place in a pool's row, drawn large enough to say what holds it (S-27): the holder's label as its
// source wrote it, and how long it has run. A place that is not held by a confirmed holder says which
// kind it is with a symbol and a word as well as its colour, so no state is told by colour alone.
//
// `SlotTile.Content` is what a tile says. The view draws exactly that and a test reads it, so the
// picture cannot say more or less than the words. A label too long for its tile is cut in the middle
// on screen and is whole in `spoken`, which is the tile's accessibility label.
//
// A running time is a duration in words. It is never a bar, a fraction or a percentage: nothing here
// knows how long a job should take.

struct SlotTile: View {
    typealias Place = ResourceRowsContent.Place

    struct Content: Equatable, Identifiable {
        /// The place's own id, so a tile is the same tile after another place is released.
        let id: String
        let state: Place.State
        /// The first line: the holder's label as written, or the slot's own name where there is no
        /// label to show. Nil for a free place its owner gives no name.
        let title: String?
        /// True when the first line is a slot's name: identifiers are the only monospaced text.
        let titleIsIdentifier: Bool
        /// Drawn before the second line. Nil for a held place, which its fill and its label already say.
        let symbol: String?
        /// The second line: a held place's running time, or the state's word.
        let status: String?
        /// The whole tile in words, as it is spoken. Nothing in it is cut short.
        let spoken: String
    }

    /// No tile is drawn narrower than this: a label cut shorter says nothing. A row wraps first.
    static let minimumWidth: CGFloat = 88
    /// Two lines of text and the room round them.
    static let height: CGFloat = 36
    static let spacing: CGFloat = 4
    static let corner: CGFloat = 5
    /// The most tiles ever put on one line, however wide the row.
    static let mostPerLine = 12

    /// The symbol a place that is not simply held carries beside its word.
    static func symbol(_ state: Place.State) -> String? {
        switch state {
        case .held: nil
        case .unconfirmed: "person.fill.questionmark"
        case .free: "square.dashed"
        case .unread: "questionmark.circle"
        }
    }
    /// The catalog key of the word a place that is not simply held carries beside its symbol.
    static func wordKey(_ state: Place.State) -> String? {
        switch state {
        case .held: nil
        case .unconfirmed: "pools.tile.unconfirmed"
        case .free: "pools.tile.free"
        case .unread: "pools.tile.unread"
        }
    }
    /// The palette role a tile's words are written in. Each is read against what the tile is filled with:
    /// the held colour takes its own dark text, a holder nothing confirms is filled in a colour the
    /// surface's own colour reads on in both appearances, and a hollow or tinted tile takes the row's text.
    static func textRole(_ state: Place.State) -> Palette {
        switch state {
        case .held: Palette.heldText
        case .unconfirmed: Palette.surface
        case .free: Palette.secondaryText
        case .unread: Palette.text
        }
    }

    /// What the tile for one place says. The place's claim, where it has one, is the pool's claim of the same id.
    static func content(_ place: Place, in pool: ResourceRowsContent.Pool, language: String = "en") -> Content {
        let text = { PreviewStrings.text($0, language: language) }
        let claim = pool.claims.first { $0.id == place.id }
        // Labels are display data from the source, shown verbatim and never executed.
        let label = claim?.label.flatMap { $0.isEmpty ? nil : $0 }
        let time = claim?.ageSeconds.map { ResourceText.running($0, language: language) }
        let exclusive = claim?.exclusive == true ? text("pools.claim.exclusive") : nil
        let word = wordKey(place.state).map(text)
        switch place.state {
        case .held:
            let title = label ?? text("pools.claim.unlabelled")
            let facts = [time, exclusive].compactMap { $0 }
            return Content(id: place.id, state: .held, title: title, titleIsIdentifier: false, symbol: nil,
                           status: facts.isEmpty ? nil : facts.joined(separator: " · "),
                           spoken: ([place.id, title] + facts).joined(separator: ", "))
        case .unconfirmed:
            // The tile has room for a short word; the sentence it stands for is spoken in full.
            return Content(id: place.id, state: .unconfirmed, title: label ?? place.id, titleIsIdentifier: label == nil,
                           symbol: symbol(.unconfirmed), status: word,
                           spoken: [place.id, text("pools.claim.unknown"), label, time, exclusive].compactMap { $0 }.joined(separator: ", "))
        case .free:
            // An owner that names no slot for a free place has no name to show: the id is then this app's own key.
            let name = (pool.slots ?? []).contains(place.id) ? place.id : nil
            return Content(id: place.id, state: .free, title: name, titleIsIdentifier: true, symbol: symbol(.free), status: word,
                           spoken: [name, word].compactMap { $0 }.joined(separator: ", "))
        case .unread:
            // A slot nothing current vouches for has a name and no holder to label it with.
            return Content(id: place.id, state: .unread, title: place.id, titleIsIdentifier: true, symbol: symbol(.unread), status: word,
                           spoken: [place.id, word].compactMap { $0 }.joined(separator: ", "))
        }
    }
    /// One tile per place of the pool, in the owner's slot order. Every place is drawn: no count caps them.
    static func contents(_ pool: ResourceRowsContent.Pool, language: String = "en") -> [Content] {
        ResourceRowsContent.places(pool).map { content($0, in: pool, language: language) }
    }
    /// The tiles as the lines they are drawn in, a fixed number to a line and the rest on the last.
    static func lines<Tile>(_ tiles: [Tile], perLine: Int) -> [[Tile]] {
        let width = max(1, perLine)
        return stride(from: 0, to: tiles.count, by: width).map { Array(tiles[$0..<min($0 + width, tiles.count)]) }
    }

    let content: Content

    var body: some View {
        let look = ResourceRows.tile(content.state)
        VStack(alignment: .leading, spacing: 1) {
            if let title = content.title {
                // The middle gives way: a label's start names the tool and its end names the job.
                Text(verbatim: title).font(content.titleIsIdentifier ? .caption.monospaced() : .caption.weight(.medium))
                    .lineLimit(1).truncationMode(.middle)
            }
            if let status = content.status {
                HStack(spacing: 3) {
                    if let symbol = content.symbol { Image(systemName: symbol).accessibilityHidden(true) }
                    // A state's word is never the part cut short: it shrinks a little first.
                    Text(verbatim: status).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }.font(.caption2)
            }
        }
        .foregroundStyle(Self.textRole(content.state).color)
        .padding(.horizontal, 6)
        .frame(minWidth: Self.minimumWidth, idealWidth: Self.minimumWidth, maxWidth: .infinity,
               minHeight: Self.height, maxHeight: Self.height, alignment: .leading)
        .background(look.fill, in: RoundedRectangle(cornerRadius: Self.corner))
        .overlay(RoundedRectangle(cornerRadius: Self.corner).strokeBorder(look.edge, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.spoken)
    }
}

/// A pool's tiles, equal in width and filling their row, in as few lines as leave each tile its least
/// width: a pool of two is two wide tiles, and a pool too large for one line wraps before a tile is
/// narrower than a label can be read in. A capture has no lazy container to draw with, so the lines are
/// plain stacks: the arrangement with the most tiles to a line that fits is chosen from them, and a short
/// last line is padded so its tiles are as wide as every other.
struct SlotTileRows: View {
    let tiles: [SlotTile.Content]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: max(1, min(tiles.count, SlotTile.mostPerLine)), through: 1, by: -1)), id: \.self) { perLine in
                lines(perLine)
            }
        }
    }
    private func lines(_ perLine: Int) -> some View {
        VStack(alignment: .leading, spacing: SlotTile.spacing) {
            ForEach(Array(SlotTile.lines(tiles, perLine: perLine).enumerated()), id: \.offset) { _, line in
                HStack(spacing: SlotTile.spacing) {
                    // Keyed by the slot: a tile is the same tile after another place is released.
                    ForEach(line) { SlotTile(content: $0) }
                    ForEach(Array(0..<(perLine - line.count)), id: \.self) { _ in
                        Color.clear.frame(minWidth: SlotTile.minimumWidth, idealWidth: SlotTile.minimumWidth, maxWidth: .infinity, maxHeight: 0)
                    }
                }
            }
        }
    }
}
