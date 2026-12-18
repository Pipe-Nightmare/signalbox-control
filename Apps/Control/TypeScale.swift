#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

// The overview's text in five named styles and no others (S-36): one large numeral, titles, names, body text, and
// monospace for identifiers. Lesser information is said in the secondary text role (S-26), never in smaller type.
//
// On the Mac each style starts from the Studio board's reference size (D-52, STUDIO-BOARD.md § Window): a 36-point
// numeral, 17-point titles, 15-point names and 13-point body text and identifiers at the default text size, the board's
// section headings, project and Studio names, and secondary text (S-117 adds the names, Greg 2026-12-17). Since S-131 the
// iPad draws the same board at the same sizes, as the approved prototype at 1024 × 768 does: it kept the system's text styles
// (S-89) only until its board was the Studio's. Both follow the text size the environment names. SwiftUI on the Mac draws a fixed size whatever
// `dynamicTypeSize` says, so the scale is applied here: each style's default size, times the step the larger or
// smaller text size takes its text style to. The steps are those of the system's own table for each style on iOS, so
// a large numeral grows less than body text does. The five reference sizes are the only sizes named here.
//
// Counts and durations change while they are watched, so every style draws digits at one width: a changing number
// never moves what stands beside it, and a running time that ticks keeps its place (S-57, S-58).
//
// The room text is drawn in grows with it: `TypeScale.scaled` is a length at the default size made the length the
// same text needs at another, by the body text's step.

/// One of the five styles. Nothing on the overview is drawn in any other.
enum TypeStyle: String, CaseIterable {
    /// The headline figure ("5 of 6"), and nothing else at that size.
    case numeral
    /// Pool, machine and section names.
    case title
    /// A project's name on a place's tile and the selected Studio's name in the header (S-117): proportional and semibold,
    /// between a heading and body text.
    case name
    /// Job labels, sentences, state words, counts and durations.
    case body
    /// Slot ids, process ids, commits and fingerprints, in monospace. Never prose.
    case identifier

    /// The system text style the style is built on.
    var textStyle: Font.TextStyle {
        switch self {
        case .numeral: .largeTitle
        case .title, .name: .headline
        case .body, .identifier: .body
        }
    }
    /// The weight the style draws in, where it is not its text style's own.
    var weight: Font.Weight? {
        switch self {
        // The board's headings are semibold (D-52), where the headline text style is bold.
        case .numeral, .name, .title: .semibold
        case .body, .identifier: nil
        }
    }
    /// The style's size at the default text size: the board's reference dimensions (D-52), on the Mac and the iPad alike.
    /// Secondary text is body text in the secondary role, so body text and identifiers share its size.
    var reference: CGFloat {
        switch self {
        case .numeral: 36
        case .title: 17
        case .name: 15
        case .body, .identifier: 13
        }
    }
    var design: Font.Design { self == .identifier ? .monospaced : .default }
}

enum TypeScale {
    /// The step a text size takes a text style to from the default, as the system's own table for that style does:
    /// the large title's steps for the large title, and the body's for everything else.
    static func step(_ size: DynamicTypeSize, for style: Font.TextStyle = .body) -> CGFloat {
        // The system's point sizes on iOS, from extra small to the fifth accessibility size. The default is "large".
        let sizes: [CGFloat] = style == .largeTitle ? [31, 32, 33, 34, 36, 38, 40, 44, 48, 52, 56, 60]
                                                     : [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53]
        let index = DynamicTypeSize.allCases.firstIndex(of: size) ?? 3
        return sizes[min(index, sizes.count - 1)] / sizes[3]
    }
    /// The size a style is drawn at by default: the board's reference (D-52, S-116, and on the iPad since S-131).
    static func defaultSize(_ style: TypeStyle) -> CGFloat { style.reference }
    /// The size a style is drawn at, at a text size.
    static func pointSize(_ style: TypeStyle, _ size: DynamicTypeSize = .large) -> CGFloat {
        defaultSize(style) * step(size, for: style.textStyle)
    }
    /// The font of a style at a text size: its reference size scaled by the text size's step, on both platforms.
    static func font(_ style: TypeStyle, _ size: DynamicTypeSize = .large) -> Font {
        Font.system(size: pointSize(style, size), weight: style.weight ?? .regular, design: style.design).monospacedDigit()
    }
    /// A length at the default text size, made the length the same text needs at another.
    static func scaled(_ length: CGFloat, _ size: DynamicTypeSize) -> CGFloat { length * step(size) }
}

/// Draws its text in one of the four styles, at the text size the environment names.
struct TypeStyled: ViewModifier {
    let style: TypeStyle
    @Environment(\.dynamicTypeSize) private var size
    func body(content: Content) -> some View { content.font(TypeScale.font(style, size)) }
}

extension View {
    /// The overview's only way to choose a font.
    func typeStyle(_ style: TypeStyle) -> some View { modifier(TypeStyled(style: style)) }
}
