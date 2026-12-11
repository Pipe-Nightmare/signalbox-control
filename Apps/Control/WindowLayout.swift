import SwiftUI

// The window and a capture draw one card but no longer share one frame (S-31). The card lays out in
// the space it is given, told by a `CardLayout`; whoever shows it supplies the frame. A capture's is
// `CaptureSize`: 1100×760 unless `--capture-size` names another. The window's is whatever the person sizes it to (S-68):
// from `WindowLayout.minimum` up, with no maximum, opening first at `WindowLayout.first`.

/// The size of one capture, in whole points: what `--capture-size <width>x<height>` names.
struct CaptureSize: Equatable {
    let width: Int
    let height: Int
    /// What a capture is drawn at when no size is named.
    static let standard = CaptureSize(width: 1100, height: 760)
    /// The points either side may be. A capture is one still, drawn whole: it has no use for a side of nothing.
    static let sides = 1...8000
    /// The launcher's answer to anything else. It is a diagnostic for the person at the terminal, not interface wording.
    static var usage: String {
        "--capture-size takes <width>x<height> in whole points, each from \(sides.lowerBound) to \(sides.upperBound)"
    }
    init(width: Int, height: Int) { self.width = width; self.height = height }
    /// Two whole numbers with one lowercase x between them and nothing else: no sign, no space, no fraction.
    init?(_ word: String) {
        let parts = word.split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let width = Self.side(parts[0]), let height = Self.side(parts[1]) else { return nil }
        self.init(width: width, height: height)
    }
    private static func side(_ digits: Substring) -> Int? {
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let points = Int(digits), sides.contains(points) else { return nil }
        return points
    }
    var size: CGSize { CGSize(width: width, height: height) }
}

/// How the card lays out in the space it is offered: in two columns or in one, and whether it can scroll.
struct CardLayout: Equatable {
    /// Wide sets the host and its devices beside the panel. Compact is one column: the pools, then the devices under them.
    enum SizeClass: Equatable { case wide, compact }
    /// A width under this is compact. At 1000 points the pools column is 531 wide; under it both columns are squeezed.
    static let compactBelow: CGFloat = 1000
    static func sizeClass(width: CGFloat) -> SizeClass { width < compactBelow ? .compact : .wide }
    /// The card's own margin, and the gap between its two columns.
    static let margin: CGFloat = 24
    static let gap: CGFloat = 24

    /// The space the card is offered.
    let size: CGSize
    /// A window scrolls its lists; a render has no scroll view, so it draws what fits and says what it left out.
    var scrolling: Bool
    var sizeClass: SizeClass { Self.sizeClass(width: size.width) }

    init(size: CGSize = CaptureSize.standard.size, scrolling: Bool = false) {
        self.size = size; self.scrolling = scrolling
    }
    /// The host column of the wide layout: the share of the card's width it has in the default capture, where it is 440.
    var hostColumn: CGFloat {
        let columns = max(0, size.width - 2 * Self.margin - Self.gap)
        let standard = CaptureSize.standard.size.width - 2 * Self.margin - Self.gap
        return (columns * 440 / standard).rounded()
    }
    /// The room a wide render has for device rows beneath a host card of `hostLines` further lines. It is what
    /// was measured on the default capture, and every point of height beyond that capture's is room for more rows.
    func deviceRoom(hostLines: Int) -> CGFloat {
        PhysicalDeviceRows.renderHeight(hostLines: hostLines) + size.height - CaptureSize.standard.size.height
    }
    /// The rooms a compact render tries for its device rows, most rows first: each is the first, counting down
    /// from the card's own height, at which a row fewer is shown. The last shows one device and how many it left out.
    static func deviceRooms(_ devices: PhysicalDeviceContent, within height: CGFloat, language: String = "en") -> [CGFloat] {
        var rooms: [CGFloat] = [], shown = -1
        for room in stride(from: max(0, height.rounded()), through: 0, by: -1) {
            let count = PhysicalDeviceRows.fitted(devices, height: room, language: language)
            if count != shown { rooms.append(room); shown = count }
        }
        return rooms
    }
}

enum WindowLayout {
    /// The window's size the first time it opens: the default capture's. After that the system restores the frame it had.
    static let first = CaptureSize.standard
    /// The smallest the window can be made (S-68): the least at which the numbered pool's headline and its first line of
    /// tiles are wholly in the window, under the host's lines, with nothing cut at the side. Compact, so the pools have the
    /// whole width.
    static let minimum = CaptureSize(width: 640, height: 600)
    /// The window has no greatest size: a wider window gives its tiles room up to `SlotTile.maximumWidth`, and the rest is bare.
    static let maximum: CaptureSize? = nil
    /// The card's layout in a window of this size: it scrolls what does not fit its height, and never sideways.
    static func card(_ size: CGSize) -> CardLayout { CardLayout(size: size, scrolling: true) }
}
