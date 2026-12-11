import AppKit
import SwiftUI
// The menu-bar meter (S-54): the numbered build slots as small segments in the menu bar, there with the window shut.
//
// It is fed by the app's one `ServiceModel`, whose refresh loop the app starts and no window owns, so closing the
// window leaves it reading and opening one starts nothing new. It draws one segment per numbered place in slot order:
// a held place a filled bar, a holder nothing confirms a filled diamond, a free place a hollow bar. A numbered pool that
// is not read now, or a read kept after a failed one, is one unknown mark and never a row of empty segments.
//
// The image is not a template on purpose. The system tints a template to the bar's own colour, and the held place is the
// palette's yellow; so each colour is a palette role resolved when the bar draws, in the bar's own appearance, and each
// state also has its own shape, which still reads where a colour does not.
//
// Its menu says the headline in words and offers Open Signalbox Control and Quit. Nothing in it touches a lease or a queue.
//
// While notices are not delivered, the items that would raise one (S-73) add one mark after the segments: an
// exclamation mark in the attention role, spoken as how many items need action.
enum MenuBarMeter {
    /// One numbered place as the meter draws it, or the single mark that stands for a pool not read now.
    enum Segment: Equatable { case held, unconfirmed, free, unknown }
    /// How a segment is drawn. Each state has its own, so state never rests on colour alone.
    enum Shape: Equatable { case bar, diamond, outline, mark }
    static func shape(_ segment: Segment) -> Shape {
        switch segment {
        case .held: .bar
        case .unconfirmed: .diamond
        case .free: .outline
        case .unknown: .mark
        }
    }
    /// The palette role a segment is drawn in.
    static func role(_ segment: Segment) -> Palette {
        switch segment {
        case .held: .held
        case .unconfirmed: .unconfirmed
        case .free: .freeOutline
        case .unknown: .text
        }
    }
    /// The numbered pool's places, in slot order. Reserved, allowance and shared pools are never in it.
    static func segments(_ resources: ResourceRowsContent?) -> [Segment] {
        guard let resources, !resources.lastKnown, let pool = resources.headlinePool, pool.state == "available",
              pool.held != nil, pool.capacity != nil else { return [.unknown] }
        let places = ResourceRowsContent.places(pool)
        // A place nothing current vouches for makes the whole pool unknown: one mark, and no hollow segment.
        guard !places.isEmpty, !places.contains(where: { $0.state == .unread }) else { return [.unknown] }
        return places.map { place in
            switch place.state {
            case .held: .held
            case .unconfirmed: .unconfirmed
            case .free: .free
            case .unread: .unknown
            }
        }
    }

    // MARK: Words

    /// What the item is spoken as: "5 of 6 build slots held", then any holders nothing confirms, then how many items need
    /// action where the attention mark is drawn (S-73).
    static func spoken(_ segments: [Segment], attention: Int, language: String = "en") -> String {
        let meter = spoken(segments, language: language)
        return attention > 0 ? meter + ", " + AttentionNotices.count(attention, language: language) : meter
    }
    static func spoken(_ segments: [Segment], language: String = "en") -> String {
        guard !segments.contains(.unknown) else { return PreviewStrings.text("pools.headline.unknown", language: language) }
        let held = segments.filter { $0 == .held }.count, unconfirmed = segments.filter { $0 == .unconfirmed }.count
        let locale = Locale(identifier: language)
        let count = String(format: PreviewStrings.text("menubar.spoken", language: language), locale: locale, held, segments.count)
        guard unconfirmed > 0 else { return count }
        return count + ", " + ResourceText.count("pools.headline.unconfirmed", unconfirmed, language: language)
    }
    /// The menu, top to bottom: the headline in words, Open Signalbox Control and Quit.
    static func menuItems(_ resources: ResourceRowsContent?, language: String = "en") -> [String] {
        [ResourceRows.headline(resources ?? .notObserved, language: language).spoken,
         PreviewStrings.text("menubar.open", language: language), PreviewStrings.text("menubar.quit", language: language)]
    }

    // MARK: Drawing

    static let segmentWidth: CGFloat = 6
    static let segmentHeight: CGFloat = 14
    static let gap: CGFloat = 3
    /// The unknown mark is one glyph this wide.
    static let markWidth: CGFloat = 10
    /// The menu bar's height, in points.
    static let barHeight: CGFloat = 22
    static func size(_ segments: [Segment]) -> NSSize {
        guard segments != [.unknown] else { return NSSize(width: markWidth, height: barHeight) }
        return NSSize(width: CGFloat(segments.count) * segmentWidth + CGFloat(max(0, segments.count - 1)) * gap, height: barHeight)
    }
    /// The meter with the attention mark after it, where one is drawn.
    static func size(_ segments: [Segment], attention: Bool) -> NSSize {
        let meter = size(segments)
        return attention ? NSSize(width: meter.width + gap + markWidth, height: barHeight) : meter
    }
    /// The attention mark's frame: after the segments, a gap away.
    static func attentionFrame(_ segments: [Segment]) -> NSRect {
        NSRect(x: size(segments).width + gap, y: (barHeight - segmentHeight) / 2, width: markWidth, height: segmentHeight)
    }
    /// Each segment's frame inside the meter, left to right, centred on the bar's height.
    static func frames(_ segments: [Segment]) -> [NSRect] {
        guard segments != [.unknown] else { return [NSRect(x: 0, y: (barHeight - segmentHeight) / 2, width: markWidth, height: segmentHeight)] }
        return segments.indices.map {
            NSRect(x: CGFloat($0) * (segmentWidth + gap), y: (barHeight - segmentHeight) / 2, width: segmentWidth, height: segmentHeight)
        }
    }
    /// The item's image. Its colours are resolved each time it is drawn, so it follows the bar it is drawn on.
    static func image(_ segments: [Segment], attention: Int = 0, language: String = "en") -> NSImage {
        let image = NSImage(size: size(segments, attention: attention > 0), flipped: false) { _ in
            draw(segments, at: .zero); if attention > 0 { drawAttention(segments, at: .zero) }; return true
        }
        image.isTemplate = false
        image.accessibilityDescription = spoken(segments, attention: attention, language: language)
        return image
    }
    /// The attention mark: one exclamation mark in the attention role, after the segments (S-73).
    static func drawAttention(_ segments: [Segment], at origin: NSPoint) {
        let rect = attentionFrame(segments).offsetBy(dx: origin.x, dy: origin.y)
        let color = NSColor(named: Palette.attention.assetName, bundle: .main) ?? .clear
        let words = NSAttributedString(string: "!", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .heavy), .foregroundColor: color])
        let measured = words.size()
        words.draw(at: NSPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2))
    }
    /// Draws the meter with its lower-left corner at `origin`, in the current drawing appearance.
    static func draw(_ segments: [Segment], at origin: NSPoint) {
        for (segment, frame) in zip(segments, frames(segments)) {
            let rect = frame.offsetBy(dx: origin.x, dy: origin.y)
            let color = NSColor(named: role(segment).assetName, bundle: .main) ?? .clear
            switch shape(segment) {
            case .bar:
                color.setFill(); NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
            case .diamond:
                let path = NSBezierPath()
                path.move(to: NSPoint(x: rect.midX, y: rect.maxY)); path.line(to: NSPoint(x: rect.maxX, y: rect.midY))
                path.line(to: NSPoint(x: rect.midX, y: rect.minY)); path.line(to: NSPoint(x: rect.minX, y: rect.midY)); path.close()
                color.setFill(); path.fill()
            case .outline:
                let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), xRadius: 1.5, yRadius: 1.5)
                path.lineWidth = 1.5; color.setStroke(); path.stroke()
            case .mark:
                let words = NSAttributedString(string: "?", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold), .foregroundColor: color])
                let measured = words.size()
                words.draw(at: NSPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2))
            }
        }
    }

    // MARK: Capture

    /// Space either side of the meter on a captured bar.
    static let captureMargin: CGFloat = 8
    /// Pixels per point in a capture: a Retina menu bar's.
    static let captureScale: CGFloat = 2
    /// The bars a capture draws, top to bottom.
    static let captureBars: [CaptureAppearance] = [.light, .dark]
    /// `--capture-format menubar-png`: the meter on a light bar above the same meter on a dark one, each bar the palette's
    /// surface in that appearance. It draws into a bitmap and nothing else: no status item is made.
    static func capture(_ segments: [Segment], attention: Int = 0) throws -> Data {
        let meter = size(segments, attention: attention > 0)
        let bar = NSSize(width: meter.width + 2 * captureMargin, height: barHeight)
        let total = NSSize(width: bar.width, height: bar.height * CGFloat(captureBars.count))
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(total.width * captureScale),
                                            pixelsHigh: Int(total.height * captureScale), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw PreviewError.renderingFailed }
        // Points, so the context draws at the capture's scale: set before the context is made from it.
        bitmap.size = total
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw PreviewError.renderingFailed }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        for (index, appearance) in captureBars.enumerated() {
            // The first bar is the top one; drawing starts from the bottom.
            let y = total.height - bar.height * CGFloat(index + 1)
            NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                (NSColor(named: Palette.surface.assetName, bundle: .main) ?? .clear).setFill()
                NSRect(x: 0, y: y, width: bar.width, height: bar.height).fill()
                draw(segments, at: NSPoint(x: captureMargin, y: y))
                if attention > 0 { drawAttention(segments, at: NSPoint(x: captureMargin, y: y)) }
            }
        }
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw PreviewError.renderingFailed }
        return data
    }
}

/// The item in the menu bar: the meter, spoken as its count, and the attention mark while notices are not delivered.
struct MenuBarLabel: View {
    @ObservedObject var model: ServiceModel
    @ObservedObject var attention: AttentionModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        let segments = MenuBarMeter.segments(model.content.resources)
        let marks = attention.marked ? attention.standing.count : 0
        Image(nsImage: MenuBarMeter.image(segments, attention: marks)).accessibilityLabel(MenuBarMeter.spoken(segments, attention: marks))
            // A notice's one action opens the window as the menu's item does (S-73).
            .onAppear { attention.openWindow = { MenuBarMenu.bringForward(openWindow) } }
    }
}

/// The item's menu: the headline in words, then Open Signalbox Control and Quit. Nothing here touches a lease.
struct MenuBarMenu: View {
    @ObservedObject var model: ServiceModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        let items = MenuBarMeter.menuItems(model.content.resources)
        Text(verbatim: items[0])
        Divider()
        Button(items[1]) { Self.bringForward(openWindow) }
        Button(items[2]) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
    /// An open Studio window is brought forward; only with none open is one opened.
    static func bringForward(_ openWindow: OpenWindowAction) {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.hasPrefix(SignalboxControlApp.windowID) == true }) {
            window.makeKeyAndOrderFront(nil)
        }
        else { openWindow(id: SignalboxControlApp.windowID) }
    }
}
