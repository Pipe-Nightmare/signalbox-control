#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

// The overview's text in four named styles and no others (S-36): one large numeral, titles, body text, and
// monospace for identifiers. Lesser information is said in the secondary text role (S-26), never in smaller type.
//
// On the Mac each style starts from the Studio board's reference size (D-52, STUDIO-BOARD.md § Window): a 36-point
// numeral, 17-point titles and 13-point body text and identifiers at the default text size, the board's section
// headings and secondary text. The iPad keeps the system's text style for each (S-89) until its own slices restyle it.
// Either follows the text size the environment names. SwiftUI on the Mac draws a fixed size whatever
// `dynamicTypeSize` says, so the scale is applied here: each style's default size, times the step the larger or
// smaller text size takes its text style to. The steps are those of the system's own table for each style on iOS, so
// a large numeral grows less than body text does. The four reference sizes are the only sizes named here.
//
// Counts and durations change while they are watched, so every style draws digits at one width: a changing number
// never moves what stands beside it, and a running time that ticks keeps its place (S-57, S-58).
//
// The room text is drawn in grows with it: `TypeScale.scaled` is a length at the default size made the length the
// same text needs at another, by the body text's step.

/// One of the four styles. Nothing on the overview is drawn in any other.
enum TypeStyle: String, CaseIterable {
    /// The headline figure ("5 of 6"), and nothing else at that size.
    case numeral
    /// Pool, machine and section names.
    case title
    /// Job labels, sentences, state words, counts and durations.
    case body
    /// Slot ids, process ids, commits and fingerprints, in monospace. Never prose.
    case identifier

    /// The system text style the style is built on.
    var textStyle: Font.TextStyle {
        switch self {
        case .numeral: .largeTitle
        case .title: .headline
        case .body, .identifier: .body
        }
    }
    /// The weight the style draws in, where it is not its text style's own.
    var weight: Font.Weight? {
        switch self {
        case .numeral: .semibold
        #if os(macOS)
        // The board's headings are semibold (D-52), where the Mac's headline text style is bold.
        case .title: .semibold
        #else
        case .title: nil
        #endif
        case .body, .identifier: nil
        }
    }
    #if os(macOS)
    /// The style's size at the default text size on the Mac: the board's reference dimensions (D-52). Secondary text is
    /// body text in the secondary role, so body text and identifiers share its size.
    var reference: CGFloat {
        switch self {
        case .numeral: 36
        case .title: 17
        case .body, .identifier: 13
        }
    }
    #endif
    var design: Font.Design { self == .identifier ? .monospaced : .default }
}

enum TypeScale {
    #if os(macOS)
    /// The AppKit text style a style's text style is, for the size the system gives it.
    static func systemStyle(_ style: Font.TextStyle) -> NSFont.TextStyle {
        switch style {
        case .largeTitle: .largeTitle
        case .headline: .headline
        default: .body
        }
    }
    /// The size the system gives a text style at the default text size.
    static func systemSize(_ style: Font.TextStyle) -> CGFloat { NSFont.preferredFont(forTextStyle: systemStyle(style)).pointSize }
    #else
    /// The UIKit text style a style's text style is, for the size the system gives it (S-89).
    static func systemStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: .largeTitle
        case .headline: .headline
        default: .body
        }
    }
    /// The size the system gives a text style at the default text size, whatever size the iPad is set to now.
    static func systemSize(_ style: Font.TextStyle) -> CGFloat {
        UIFont.preferredFont(forTextStyle: systemStyle(style), compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
    }
    #endif

    /// The step a text size takes a text style to from the default, as the system's own table for that style does:
    /// the large title's steps for the large title, and the body's for everything else.
    static func step(_ size: DynamicTypeSize, for style: Font.TextStyle = .body) -> CGFloat {
        // The system's point sizes on iOS, from extra small to the fifth accessibility size. The default is "large".
        let sizes: [CGFloat] = style == .largeTitle ? [31, 32, 33, 34, 36, 38, 40, 44, 48, 52, 56, 60]
                                                     : [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53]
        let index = DynamicTypeSize.allCases.firstIndex(of: size) ?? 3
        return sizes[min(index, sizes.count - 1)] / sizes[3]
    }
    /// The size a style is drawn at by default: the board's reference on the Mac, the system text style's on the iPad.
    static func defaultSize(_ style: TypeStyle) -> CGFloat {
        #if os(macOS)
        style.reference
        #else
        systemSize(style.textStyle)
        #endif
    }
    /// The size a style is drawn at, at a text size.
    static func pointSize(_ style: TypeStyle, _ size: DynamicTypeSize = .large) -> CGFloat {
        defaultSize(style) * step(size, for: style.textStyle)
    }
    /// The font of a style at a text size. On the iPad at the default it is the system text style itself.
    static func font(_ style: TypeStyle, _ size: DynamicTypeSize = .large) -> Font {
        #if os(macOS)
        let font: Font = .system(size: pointSize(style, size), weight: style.weight ?? .regular, design: style.design)
        #else
        let font: Font = size == .large ? .system(style.textStyle, design: style.design, weight: style.weight)
                                        : .system(size: pointSize(style, size), weight: style.weight ?? (style == .title ? .bold : .regular), design: style.design)
        #endif
        return font.monospacedDigit()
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
