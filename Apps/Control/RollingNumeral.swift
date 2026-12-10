import SwiftUI

// A changed count rolls to its new value (S-58). Between two readings the old digit of a count rolls out and the
// new one rolls in, vertically: upward for an increase and downward for a decrease. Only digits that changed move,
// so "5 of 6" to "6 of 6" rolls the 5 and leaves the 6.
//
// The words round a number are a localised format with positional arguments, so the number may stand anywhere in
// the text ("6 中 5" in Japanese). Nothing here knows the format: the old and the new texts are each split into runs
// of digits and runs of anything else, and they roll only when their other runs are the same, run for run. Each
// pair of digit runs is one number, read where its language put it.
//
// `RollingNumeral` is a pure layout from the old text, the new text and S-29's progress to what each column shows,
// how far it is moved and how strongly it is drawn. A capture evaluates it at the point it names; the window drives
// the same function from an animation of its own. At progress 1 the text is exactly the plain new text. A count
// that is or was unknown has no old text to roll from, so it changes to its new words directly: rolling through
// digits would draw numbers nobody observed.

enum RollingNumeral {
    /// Which way a number's changed digits move: up for an increase, down for a decrease.
    enum Direction: Equatable { case up, down }
    /// One part of the text as it rolls: words and digits that stay, or one digit's column moving from one to another.
    enum Segment: Equatable {
        /// Text the same in both readings, drawn as it is.
        case still(String)
        /// One digit's place: what leaves it and what arrives in it, either of which may be nothing where a number
        /// gains or loses a digit.
        case roll(old: Character?, new: Character?, direction: Direction)
    }
    /// Where a rolling column's two digits are at a point, each moved by a fraction of one line's height (down is
    /// positive) and drawn at an opacity. At 0 the old digit is in place and the new one a line away; at 1 the reverse.
    struct Frame: Equatable {
        let oldOffset: Double
        let newOffset: Double
        let oldOpacity: Double
        let newOpacity: Double
    }

    /// The text's runs: digits together, and everything else together.
    static func runs(_ text: String) -> [(digits: Bool, text: String)] {
        var runs: [(digits: Bool, text: String)] = []
        for character in text {
            let digit = character.isASCII && character.isNumber
            if let last = runs.last, last.digits == digit { runs[runs.count - 1].text.append(character) }
            else { runs.append((digit, String(character))) }
        }
        return runs
    }
    /// How `old` becomes `new`, or nil when it does not roll: no old text (the count was unknown), the same text, or
    /// two texts whose words differ, which change directly. Each number's digits are set against the other's from
    /// the right, so a number that gains or loses a digit gains or loses it at its front.
    static func segments(from old: String?, to new: String) -> [Segment]? {
        guard let old, old != new else { return nil }
        let before = runs(old), after = runs(new)
        guard before.count == after.count, zip(before, after).allSatisfy({ $0.digits == $1.digits && ($0.digits || $0.text == $1.text) }) else {
            return nil
        }
        var segments: [Segment] = []
        func still(_ text: String) {
            if case .still(let earlier)? = segments.last { segments[segments.count - 1] = .still(earlier + text) } else { segments.append(.still(text)) }
        }
        for (was, now) in zip(before, after) {
            guard was.digits, was.text != now.text, let from = Int(was.text), let to = Int(now.text) else { still(now.text); continue }
            let direction: Direction = to > from ? .up : .down
            let width = max(was.text.count, now.text.count)
            let left = Array(repeating: nil, count: width - was.text.count) + was.text.map { Optional($0) }
            let right = Array(repeating: nil, count: width - now.text.count) + now.text.map { Optional($0) }
            for (one, other) in zip(left, right) {
                if one == other, let same = other { still(String(same)) } else { segments.append(.roll(old: one, new: other, direction: direction)) }
            }
        }
        return segments
    }
    /// The text a roll is laid out as: each still part as it is, and in each rolling place the digit that arrives (or,
    /// where a number loses a digit, the one that leaves), drawn in no colour. Where no digit is lost it is laid out
    /// exactly as the new text.
    static func base(_ segments: [Segment]) -> AttributedString {
        segments.reduce(into: AttributedString()) { text, segment in
            switch segment {
            case .still(let words): text += AttributedString(words)
            case .roll(let old, let new, _):
                var place = AttributedString(String(new ?? old ?? "0"))
                place.foregroundColor = .clear
                text += place
            }
        }
    }
    /// A rolling column at `progress`: the old digit leaves by one line's height in the direction of the change and
    /// the new one arrives from the other side, each fading as it goes. Outside 0 to 1 the progress is held to it.
    static func frame(_ direction: Direction, _ progress: Double) -> Frame {
        let done = min(1, max(0, progress)), away: Double = direction == .up ? -1 : 1
        return Frame(oldOffset: away * done, newOffset: -away * (1 - done), oldOpacity: 1 - done, newOpacity: done)
    }
}

/// A text whose numbers roll from `old` to `new` (S-58), or the plain new text at rest and wherever it does not roll.
/// `position` is what the window's animation moves; everything drawn comes from `SlotTile.progress` and `RollingNumeral`,
/// which a capture evaluates as well. It is spoken as its final text, once.
struct RollingText: View, Animatable {
    let old: String?
    let new: String
    /// The progress the environment names: a capture's point, and the end in the window.
    let given: Double
    let target: Int
    var position: Double
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let progress = SlotTile.progress(given: given, position: position, target: target)
        Group {
            if progress < 1, let segments = RollingNumeral.segments(from: old, to: new) {
                // The text is laid out once, whole, as it will be drawn at rest, with the rolling digits' ink left out, so
                // nothing after a number moves while it rolls. Over it, each rolling digit's place shows its two digits.
                Text(RollingNumeral.base(segments))
                    .overlay(alignment: .leading) {
                        HStack(spacing: 0) {
                            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                                switch segment {
                                case .still(let text): Text(verbatim: text).hidden()
                                case .roll(let old, let new, let direction): column(old, new, RollingNumeral.frame(direction, progress))
                                }
                            }
                        }
                    }
                    .accessibilityHidden(true)
            } else {
                Text(verbatim: new)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(new)
    }
    /// One digit's place, one line high: the digit leaving and the digit arriving, each cut off at the line's edges.
    private func column(_ old: Character?, _ new: Character?, _ frame: RollingNumeral.Frame) -> some View {
        // The place is as wide as a digit that is there: digits are drawn at one width, so either one gives it.
        Text(verbatim: String(new ?? old ?? "0")).hidden()
            .overlay {
                ZStack {
                    if let old { digit(old, offset: frame.oldOffset).opacity(frame.oldOpacity) }
                    if let new { digit(new, offset: frame.newOffset).opacity(frame.newOpacity) }
                }
            }
            .clipped()
    }
    private func digit(_ character: Character, offset: Double) -> some View {
        Text(verbatim: String(character)).visualEffect { content, geometry in content.offset(y: geometry.size.height * offset) }
    }
}

/// A count that changes between two readings and rolls: the text before and the text now, of one count.
struct RollingCount: View {
    let old: String?
    let new: String
    @Environment(\.motionPoint) private var point
    /// How many rolls this count has started. Each is one step of the animated position.
    @State private var runs = 0
    /// The text the roll in progress started from: the change that started it is gone at the next read.
    @State private var from: String?

    var body: some View {
        RollingText(old: from ?? old, new: new, given: point.progress, target: runs, position: Double(runs))
            .onChange(of: new) {
                // A read that changes the count, and says what it was, starts a roll in the window; a capture names its point.
                guard let old, RollingNumeral.segments(from: old, to: new) != nil else { return }
                from = old
                withAnimation(.linear(duration: SlotTile.travelSeconds)) { runs += 1 }
            }
    }
}
