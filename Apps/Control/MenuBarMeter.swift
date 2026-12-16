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
//
// In the remote mode (S-86) the same meter follows the selected Studio instead: `MenuBarFeed` holds the one source it
// reads, the local service or the remote session the window also reads, and the app starts that session's loop, so closing
// the window leaves the meter reading and reopening it starts nothing new. A remote reading draws a segment per published
// slot of a pool the Studio read now; no reading, a kept (last known) reading or a refusal is the one unknown mark, and a
// refusal hides the old reading. It is spoken with the Studio's name, so the bar never passes a Studio's slots off as this
// Mac's. Choosing the local source again reads only the local service; nothing remote is carried over.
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
        return places.map(segment)
    }
    /// The selected Studio's numbered slots (S-86), from the remote session's connection: one segment per published slot of
    /// a pool the Studio read now. No reading, a kept reading, a reply from another Studio, a pool not current or a slot in a
    /// state this app does not know is the one unknown mark, as an unread local pool is.
    static func segments(_ connection: MonitorConnection, studio: MonitorStudio) -> [Segment] {
        guard case .connected(let snapshot) = connection, snapshot.studio.id == studio.id, let pool = snapshot.numbered,
              pool.isCurrent else { return [.unknown] }
        let places = pool.places
        guard !places.isEmpty, !places.contains(where: { $0.state == .unread }) else { return [.unknown] }
        return places.map(segment)
    }
    static func segment(_ place: ResourceRowsContent.Place) -> Segment {
        switch place.state {
        case .held: .held
        case .unconfirmed: .unconfirmed
        case .free: .free
        case .unread: .unknown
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
    /// A remote reading in words (S-86): the Studio by the name this viewer was configured with, marked remote, then the
    /// meter's words, then the connection's state whenever it is not connected, so a lost or refused Studio says why.
    static func spoken(_ connection: MonitorConnection, studio: MonitorStudio, language: String = "en") -> String {
        let meter = spoken(segments(connection, studio: studio), language: language)
        let words = String(format: PreviewStrings.text("menubar.remote.spoken", language: language), locale: Locale(identifier: language),
                           studio.name, meter)
        if case .connected = connection { return words }
        return words + ", " + PreviewStrings.text(MonitorContent(connection, studio: studio).stateKey, language: language)
    }
    /// The remote menu: the remote reading in words, Open Signalbox Control and Quit.
    static func menuItems(_ connection: MonitorConnection, studio: MonitorStudio, language: String = "en") -> [String] {
        [spoken(connection, studio: studio, language: language),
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

    /// What a meter capture drew, in words (S-86): whose reading it is, the segments left to right, the spoken label and the
    /// menu's first line, so a capture of the remote meter can be compared with what the Studio was given.
    static func summary(_ reading: MenuBarReading) throws -> Data {
        struct Drawn: Encodable { let source: String; let studio: String?; let studioID: String?; let state: String?; let segments: [String]; let spoken: String; let menu: String }
        var source = "local", studio: String? = nil, studioID: String? = nil, state: String? = nil
        switch reading {
        case .local: break
        case .unselected: source = "unselected"
        case .remote(let connection, let configured):
            let content = MonitorContent(connection, studio: configured)
            source = "remote"; studio = content.studioName; studioID = content.studioID; state = PreviewStrings.text(content.stateKey)
        }
        let drawn = Drawn(source: source, studio: studio, studioID: studioID, state: state, segments: reading.segments.map { "\($0)" },
                          spoken: reading.spoken(), menu: reading.menuItems()[0])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(drawn)
    }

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

/// What the meter reads now (S-86): the local service's pools (S-54), the selected Studio's connection, or nothing yet.
enum MenuBarReading: Equatable {
    case local(ResourceRowsContent?)
    case remote(MonitorConnection, studio: MonitorStudio)
    /// A viewer whose setup has no Studio ready: nothing to read, and nothing local in its place.
    case unselected

    var segments: [MenuBarMeter.Segment] {
        switch self {
        case .local(let resources): MenuBarMeter.segments(resources)
        case .remote(let connection, let studio): MenuBarMeter.segments(connection, studio: studio)
        case .unselected: [.unknown]
        }
    }
    /// What the item is spoken as. Only the local service's reading carries the notices' count (S-73).
    func spoken(attention: Int = 0, language: String = "en") -> String {
        switch self {
        case .local: MenuBarMeter.spoken(segments, attention: attention, language: language)
        case .remote(let connection, let studio): MenuBarMeter.spoken(connection, studio: studio, language: language)
        case .unselected: PreviewStrings.text("pools.headline.unknown", language: language) + ", " + PreviewStrings.text("monitor.setup.title", language: language)
        }
    }
    func menuItems(language: String = "en") -> [String] {
        switch self {
        case .local(let resources): MenuBarMeter.menuItems(resources, language: language)
        case .remote(let connection, let studio): MenuBarMeter.menuItems(connection, studio: studio, language: language)
        case .unselected: [spoken(language: language), PreviewStrings.text("menubar.open", language: language),
                           PreviewStrings.text("menubar.quit", language: language)]
        }
    }
}

/// The one source the meter follows (S-86): the local service's model (S-54), the remote session the remote window reads,
/// or a viewer's session, whose model changes with the Studio its setup selects. Selecting a source starts its loop unless
/// one runs, so the app starts it and no window does; selecting another ends a remote session the meter leaves, so a local
/// and a remote reading never run together and nothing of the old one is drawn.
@MainActor final class MenuBarFeed: ObservableObject {
    enum Source {
        case local(ServiceModel)
        case remote(MonitorModel)
        case viewer(MonitorViewerSession)
    }
    @Published private(set) var source: Source?
    init(_ source: Source? = nil) { select(source) }
    func select(_ next: Source?) {
        let leaving = remoteModel
        source = next
        if let leaving, leaving !== remoteModel { leaving.stop() }
        switch next {
        case .local(let model): model.start()
        case .remote(let model): model.start()
        // The session starts and ends its own model as its setup changes.
        case .viewer, nil: break
        }
    }
    /// The remote session the meter now reads, if it reads one.
    var remoteModel: MonitorModel? {
        switch source {
        case .remote(let model): model
        case .viewer(let session): session.model
        case .local, nil: nil
        }
    }
    /// What the meter draws now, from the selected source alone.
    var reading: MenuBarReading {
        switch source {
        case .local(let model): .local(model.content.resources)
        case .remote, .viewer: remoteModel.map { .remote($0.connection, studio: $0.client.trust.studio) } ?? .unselected
        case nil: .unselected
        }
    }
}

/// Redraws `content` whenever the source the feed follows changes, through each model the reading comes from.
struct MenuBarReadingView<Content: View>: View {
    @ObservedObject var feed: MenuBarFeed
    @ViewBuilder let content: (MenuBarReading) -> Content
    var body: some View {
        switch feed.source {
        case .local(let model)?: Observing(object: model) { content(.local($0.content.resources)) }
        case .remote(let model)?: Observing(object: model) { content(.remote($0.connection, studio: $0.client.trust.studio)) }
        case .viewer(let session)?:
            Observing(object: session) { session in
                if let model = session.model {
                    Observing(object: model) { content(.remote($0.connection, studio: $0.client.trust.studio)) }
                } else { content(.unselected) }
            }
        case nil: content(.unselected)
        }
    }
    private struct Observing<Object: ObservableObject, Inner: View>: View {
        @ObservedObject var object: Object
        @ViewBuilder let inner: (Object) -> Inner
        init(object: Object, @ViewBuilder _ inner: @escaping (Object) -> Inner) { self.object = object; self.inner = inner }
        var body: some View { inner(object) }
    }
}

/// The item in the menu bar: the meter, spoken as its count, and the attention mark while notices are not delivered.
struct MenuBarLabel: View {
    @ObservedObject var feed: MenuBarFeed
    @ObservedObject var attention: AttentionModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        MenuBarReadingView(feed: feed) { reading in
            let segments = reading.segments
            // Only the local service's reading raises notices (S-73).
            let marks: Int = if case .local = reading, attention.marked { attention.standing.count } else { 0 }
            Image(nsImage: MenuBarMeter.image(segments, attention: marks)).accessibilityLabel(reading.spoken(attention: marks))
        }
        // A notice's one action opens the window as the menu's item does (S-73).
        .onAppear { attention.openWindow = { MenuBarMenu.bringForward(openWindow) } }
    }
}

/// The item's menu: the reading in words, then Open Signalbox Control and Quit. Nothing here touches a lease.
struct MenuBarMenu: View {
    @ObservedObject var feed: MenuBarFeed
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        MenuBarReadingView(feed: feed) { reading in
            let items = reading.menuItems()
            Text(verbatim: items[0])
            Divider()
            Button(items[1]) { Self.bringForward(openWindow) }
            Button(items[2]) { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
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
