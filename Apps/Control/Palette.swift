#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

// The named palette (S-26). Every colour a view draws in is a role, and every role is a colour set in the
// asset catalogue with a dark and a light value. Dark is designed first: the surface is near-black and a
// held place is the brand's hazard yellow.
//
// A role with no colour set has no value: `value(in:)` is nil for it and a test fails, because SwiftUI itself
// would draw a missing colour as nothing and say so only in a log.
//
// `heldText` is what is written on the held colour. No single text colour can serve there and on the
// surface in dark: text light enough for near-black cannot be read on yellow.
enum Palette: String, CaseIterable {
    case surface, hairline, text, secondaryText, held, heldText, freeOutline, unconfirmed, waste, attention, stale
    /// The header's dot beside "Live" (S-116): drawn only while the service answers and a source is current. Never words.
    case live
    /// The header's words while the service cannot be reached or nothing it reads is current (D-52: "Offline", "Setup
    /// needed"): a caution, softer than the attention role a failure keeps.
    case caution
    /// A free place on the board's row (S-117): filled a step off the surface and edged a step further, as the board's study
    /// draws it (Greg, 2026-12-17: "Preserve the design's ... colours"). The hollow mark and the word say free; these do not.
    case freeFill, freeEdge
    /// The headline's capacity beside its count ("/ 6", S-117): words, quieter than secondary text, as the study has them.
    case capacityText

    /// The least distance, as `Value.distance(to:)` measures it, between two roles that must never be taken
    /// for one another: unconfirmed from held, and unconfirmed from waste.
    static let minimumDistance = 40.0
    /// The least contrast ratio between a role that colours words and what it is written on.
    static let minimumContrast = 4.5

    /// The role's colour set in the asset catalogue.
    var assetName: String { "Palette" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// The role as a view draws it: it follows the colour scheme it is drawn in.
    var color: Color { Color(assetName, bundle: .main) }
    /// The role's value in one appearance, or nil when the catalogue holds no colour set for it.
    func value(in appearance: CaptureAppearance) -> Value? { Self.value(named: assetName, in: appearance) }

    static func value(named name: String, in appearance: CaptureAppearance) -> Value? {
        #if os(macOS)
        guard let catalogued = NSColor(named: name, bundle: .main),
              let drawing = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua) else { return nil }
        var value: Value?
        // A catalogue colour is read in the current drawing appearance, which is this Mac's own unless it is named.
        drawing.performAsCurrentDrawingAppearance {
            value = catalogued.usingColorSpace(.sRGB).map { Value(red: Double($0.redComponent), green: Double($0.greenComponent), blue: Double($0.blueComponent)) }
        }
        return value
        #else
        // The iPad reads the same catalogue (S-89), resolved in the named interface style rather than the device's own.
        let traits = UITraitCollection(userInterfaceStyle: appearance == .dark ? .dark : .light)
        guard let catalogued = UIColor(named: name, in: .main, compatibleWith: traits) else { return nil }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard catalogued.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        return Value(red: Double(red), green: Double(green), blue: Double(blue))
        #endif
    }

    /// One colour in sRGB, each part from 0 to 1, with the two measures the palette is held to.
    struct Value: Equatable {
        let red, green, blue: Double

        /// As it is written in the catalogue and the spec: `#FFD400`.
        var hex: String { String(format: "#%02X%02X%02X", Self.step(red), Self.step(green), Self.step(blue)) }
        private static func step(_ part: Double) -> Int { Int((min(1, max(0, part)) * 255).rounded()) }
        /// Each part with the display's curve taken off, as light adds up.
        var linear: (red: Double, green: Double, blue: Double) {
            func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
            return (linear(red), linear(green), linear(blue))
        }
        /// Relative luminance: 0 for black, 1 for white.
        var luminance: Double { 0.2126 * linear.red + 0.7152 * linear.green + 0.0722 * linear.blue }
        /// The contrast ratio between two colours, from 1 for the same colour to 21 for black on white.
        func contrast(with other: Value) -> Double {
            (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05)
        }
        /// The colour in CIE L*a*b* under D65, where equal distances look about equally different.
        var lab: (lightness: Double, a: Double, b: Double) {
            let (red, green, blue) = linear
            func curve(_ part: Double) -> Double { part > 216.0 / 24389.0 ? cbrt(part) : (24389.0 / 27.0 * part + 16) / 116 }
            let x = curve((0.4124564 * red + 0.3575761 * green + 0.1804375 * blue) / 0.95047)
            let y = curve(0.2126729 * red + 0.7151522 * green + 0.0721750 * blue)
            let z = curve((0.0193339 * red + 0.1191920 * green + 0.9503041 * blue) / 1.08883)
            return (116 * y - 16, 500 * (x - y), 200 * (y - z))
        }
        /// How different two colours look: 0 for the same colour, 100 from black to white.
        func distance(to other: Value) -> Double {
            let one = lab, two = other.lab
            return ((one.lightness - two.lightness) * (one.lightness - two.lightness) + (one.a - two.a) * (one.a - two.a)
                    + (one.b - two.b) * (one.b - two.b)).squareRoot()
        }
    }
}

/// One line in the hairline role, the width it is given: what parts the overview's sections and rows, where each
/// used to sit in a bordered box (S-37). Shared with the iPad (S-89). One point thick, so a capture draws it as one row of pixels in that colour.
struct Hairline: View {
    static let thickness: CGFloat = 1
    var body: some View {
        Rectangle().fill(Palette.hairline.color).frame(maxWidth: .infinity, minHeight: Self.thickness, maxHeight: Self.thickness)
            .accessibilityHidden(true)
    }
}
