import SignalboxCore
import SwiftUI

// The physical devices beneath their host (S-05): every device this Mac's configuration names or
// its device lease records, with whether it is attached, locked, missing or not connected, who
// holds its lease and who waits for it. `PhysicalDeviceContent` is what the view renders and what
// a capture exports, so a picture and its JSON cannot disagree.
//
// A device sits under the host that observed it and nowhere else. It is never a simulator place,
// never a build place and never a destination a run may pick by itself: nothing here adds to a
// pool, and a device that is locked, missing or not connected offers no place at all. Attached
// means its Mac reports it connected and nothing more. What the owners do not record is shown as
// not recorded: a lock state nobody asked for reads not asked, never unlocked, and a lease with no
// record reads unknown, never idle.
//
// A device is drawn as one object (S-48): a glyph that is lit when it is attached, carries a lock when it is locked and is
// dimmed when it is not connected or missing. A device whose attachment is unknown is drawn with the unknown symbol and is
// never dimmed, which would read as absent but fine. Its state word always stands beside the glyph, and beside them only
// what is true and positive: a blocker, its claim with holder and running time, and its waiters. A sentence that only says
// nothing is wrong (unlocked, nobody holds it, nobody waiting) is not drawn; it is still spoken, so VoiceOver always names
// the device, its state and its claim. A claimed device's glyph is drawn in the held colour.

struct PhysicalDeviceContent: Codable, Equatable {
    /// A run that holds a device, or one that waits for it.
    struct Owner: Codable, Equatable {
        /// The owner's word: `held` or `waiting` for a process its own test calls live, else `unknown`.
        let state: String
        /// Display text from the source, shown verbatim and never executed.
        let label: String?
        let liveness: String?
        /// Since the run asked for the device, which is the time its owner calls held-for and waited.
        let ageSeconds: Int?
        let processID: Int32?
        /// A ticket's number in the owner's own sequence, and its 1-based place among this device's tickets.
        let order: Int?
        let position: Int?
    }
    struct Device: Codable, Equatable, Identifiable {
        /// The device's UDID as its owner records it.
        let id: String
        let aliases: [String]
        /// Nil when the configuration could not be read; false for a device claimed without an alias.
        let configured: Bool?
        /// Always the owner's `physical_device`: never a simulator, build or UI pool.
        let pool: String
        /// The owner's word: `attached`, `locked`, `unavailable`, `missing` or `unknown`.
        let state: String
        /// Core's connection word for that state.
        let connection: String
        /// Core's readiness word. Never `ready`: no source says a device is ready for a run.
        let readiness: String
        /// `locked`, `unlocked` or `unknown` from a list that asked, else `not_asked`.
        let lock: String
        let name: String?
        let model: String?
        let osVersion: String?
        /// The device list's own word for a device that is listed but not connected.
        let connectionState: String?
        let transport: String?
        let developerMode: String?
        /// What an out-of-date device list last said, and how old that list is. Never current.
        let lastKnownState: String?
        let lastKnownAgeSeconds: Int?
        /// The owner's word for the lease: `held`, `idle` or `unknown`.
        let claim: String
        /// Core's lease word. `available` only for a lease read whole, now, that names no holder.
        let lease: String
        /// The holder record, kept even when its process is gone: only the owner drops it.
        let holder: Owner?
        /// `waiting`, `idle` or `unknown`. Unknown is not nobody.
        let waitingState: String
        let waiting: [Owner]
    }
    /// `observed`, or `unknown` when the latest read gave no usable report.
    var state: String
    var reason: String?
    /// True when `devices` is an earlier read kept after a failed one. Nothing in it is current.
    var lastKnown: Bool
    var ageSeconds: Int?
    /// The installation the rows sit under, when the source was given one.
    var host: String?
    /// `available`, or `unknown` when the lease record is missing or could not be read whole.
    var claims: String
    var claimsSource: String
    /// `fresh`, `stale` or `future` for a device list that was read, else why there is none.
    var inventory: String
    var inventoryAgeSeconds: Int?
    var lockAsked: Bool
    var devices: [Device]

    static let notObserved = PhysicalDeviceContent(state: "unknown", reason: "notObserved", lastKnown: false, ageSeconds: nil, host: nil,
                                                   claims: "unknown", claimsSource: "unknown", inventory: "not_supplied",
                                                   inventoryAgeSeconds: nil, lockAsked: false, devices: [])

    init(state: String, reason: String?, lastKnown: Bool, ageSeconds: Int?, host: String?, claims: String, claimsSource: String,
         inventory: String, inventoryAgeSeconds: Int?, lockAsked: Bool, devices: [Device]) {
        self.state = state; self.reason = reason; self.lastKnown = lastKnown; self.ageSeconds = ageSeconds; self.host = host
        self.claims = claims; self.claimsSource = claimsSource; self.inventory = inventory
        self.inventoryAgeSeconds = inventoryAgeSeconds; self.lockAsked = lockAsked; self.devices = devices
    }

    // The service reads the report; the iPad (S-131) only draws what a viewer was sent.
    #if os(macOS)
    /// `report` is the latest good report; `failure` says the latest read was not it.
    init(_ report: DeviceReport?, failure: String?, ageSeconds: Int?) {
        let kept = failure != nil
        state = kept ? "unknown" : "observed"
        reason = failure
        lastKnown = kept && report != nil
        self.ageSeconds = lastKnown ? ageSeconds : nil
        host = report?.machine.installationId
        claims = report?.claims.state ?? "unknown"
        claimsSource = report?.claims.source.status ?? "unknown"
        inventory = report.map { $0.inventory.freshness ?? $0.inventory.source.status } ?? "not_supplied"
        inventoryAgeSeconds = report?.inventory.ageSeconds.flatMap { $0 >= 0 ? Int($0) : nil }
        let asked = report?.capabilities.lockState == true
        lockAsked = asked
        func owner(_ record: DeviceReport.Owner) -> Owner {
            Owner(state: record.state, label: record.label, liveness: record.liveness,
                  ageSeconds: record.ageSeconds.flatMap { $0 >= 0 ? Int($0) : nil }, processID: record.identity?.pid,
                  order: record.order, position: record.position)
        }
        devices = (report?.devices ?? []).map { row in
            let described = row.device
            let connection: DeviceConnection = kept ? .unknown
                : ["attached", "locked"].contains(row.state) ? .attached
                : ["unavailable", "missing"].contains(row.state) ? .disconnected : .unknown
            // A list that never asked says nothing about the lock: that is not asked, never unlocked.
            let said = described?.lockState ?? "unknown"
            let lock = !asked ? "not_asked" : said == "locked" || said == "unlocked" ? said : "unknown"
            let readiness: DeviceReadiness = kept ? .unknown
                : lock == "locked" ? .locked
                : described?.developerMode == "disabled" ? .developerModeDisabled
                : described?.pairingState == "unpaired" ? .unpaired : .unknown
            // Only a lease read whole, now, with no holder is free. A holder whose process is gone
            // still holds its device until the owner drops it, and an old read frees nothing.
            let lease: LeasePresentation = row.claim.state == "held" && row.claim.holder?.state == "held" ? .occupied
                : row.claim.state == "idle" && row.claim.holder == nil && !kept ? .available : .unknown
            return Device(id: row.udid, aliases: row.aliases, configured: row.configured, pool: row.identity?.pool ?? "physical_device",
                          state: row.state, connection: connection.rawValue, readiness: readiness.rawValue, lock: lock,
                          name: described?.name ?? row.lastKnown?.device?.name, model: described?.model ?? row.lastKnown?.device?.model,
                          osVersion: described?.osVersion, connectionState: described?.connectionState, transport: described?.transport,
                          developerMode: described?.developerMode, lastKnownState: row.lastKnown?.state,
                          lastKnownAgeSeconds: row.lastKnown?.ageSeconds.flatMap { $0 >= 0 ? Int($0) : nil },
                          claim: row.claim.state, lease: lease.rawValue, holder: row.claim.holder.map(owner),
                          waitingState: row.waitingState, waiting: row.waiting.map(owner))
        }
    }
    #endif

    /// The one lease word to draw beside a device, or nil when there is nothing to offer: a held or
    /// unconfirmed lease always shows, and a free one shows only for a device that is attached now.
    /// A locked, missing, unconnected or unknown device with a free lease is no place.
    static func tile(_ device: Device) -> String? {
        if device.lease != LeasePresentation.available.rawValue { return device.lease }
        return device.state == "attached" ? device.lease : nil
    }

    /// The same reading with this device alone: what the device's row on the board opens (S-123).
    func only(_ device: Device) -> PhysicalDeviceContent {
        var copy = self
        copy.devices = [device]
        return copy
    }

    /// Sorted keys so two exports of one state are byte-identical.
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }
}

struct PhysicalDeviceRows: View {
    let content: PhysicalDeviceContent
    var language = "en"
    var simulatorWaitCount: Int? = nil
    /// A window scrolls; a render has no scroll view and a card of fixed height, so it shows the
    /// devices that fit beneath the host card, caps each one's tickets, and says how many it left out.
    var scrolling = false
    /// The height a render has for its device rows before the lines above them are taken off.
    var renderHeight = PhysicalDeviceRows.renderHeight(hostLines: 0)
    static let renderedTicketLimit = 2
    @Environment(\.dynamicTypeSize) private var size
    /// How many times each device has connected while this view was shown, by id (S-62): its glyph's one-shot effect plays
    /// each time the count rises. A device already attached when the view first appears has connected no time.
    @State private var connections: [String: Int] = [:]
    /// Measured on the 1100 by 760 card in body text (S-36): what is left beneath the shortest host card, so that the
    /// footer stays inside the bottom margin, and what each further line of that card takes away. Since S-37 the host is on
    /// the surface with no card around it, which starts the devices 48 points higher (measured: row 345 to row 297).
    static func renderHeight(hostLines: Int) -> CGFloat { 320 - 36 * CGFloat(hostLines) }
    /// A row's height in a render at the default text size: its three lines, then one line a ticket and one for those left out.
    /// Since S-48 a row draws a line only when it has something true to say, so this is the most a row takes.
    static func renderCost(_ device: PhysicalDeviceContent.Device) -> CGFloat {
        63 + 18 * CGFloat(min(device.waiting.count, renderedTicketLimit) + (device.waiting.count > renderedTicketLimit ? 1 : 0))
    }
    /// One line of body text and the spacing after it: a status line above the rows, or the line that says how many were
    /// left out. A warning wraps to two.
    static let lineCost: CGFloat = 21
    static let warningCost: CGFloat = 37
    /// How many devices a render shows: all of them when they fit, else as many as fit above the
    /// line that says how many were left out. A card with any device always shows the first. Text larger than the
    /// default (`scale`, the body text's step) makes every line, and so every row, taller by that step.
    static func fitted(_ content: PhysicalDeviceContent, height: CGFloat, language: String = "en", scale: CGFloat = 1) -> Int {
        let costs = content.devices.map { renderCost($0) * scale }
        guard !costs.isEmpty else { return 0 }
        let room = height - statusLines(content, language: language).reduce(0) { $0 + ($1.warning ? warningCost : lineCost) * scale }
        if costs.reduce(0, +) <= room + lineCost * scale { return costs.count }
        var used: CGFloat = 0, count = 0
        for cost in costs {
            if used + cost > room { break }
            used += cost; count += 1
        }
        return max(1, count)
    }
    static let states: Set<String> = ["attached", "locked", "unavailable", "missing", "unknown"]
    static let locks: Set<String> = ["locked", "unlocked", "unknown", "not_asked"]
    static let inventories: Set<String> = ["fresh", "stale", "future", "not_supplied", "unavailable"]
    static let reasons: Set<String> = ["notObserved", "adapterFailed", "schemaUnsupported"]
    struct Line: Equatable, Hashable { let text: String; let warning: Bool }
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    /// A state this app has a word for reads by that word; any other is shown as its owner said it.
    static func stateWord(_ state: String, language: String = "en") -> String {
        states.contains(state) ? PreviewStrings.text("devices.state." + state, language: language) : state
    }
    /// What the section says above its rows: why nothing is current, how old the device list is,
    /// and that a lease with no readable record is unknown.
    static func statusLines(_ content: PhysicalDeviceContent, language: String = "en") -> [Line] {
        let text = { PreviewStrings.text($0, language: language) }
        if content.state != "observed" && !content.lastKnown {
            return [Line(text: text("devices.reason." + (reasons.contains(content.reason ?? "") ? content.reason ?? "" : "adapterFailed")), warning: true)]
        }
        var lines: [Line] = []
        if content.lastKnown, content.ageSeconds == nil, content.reason == "clockBeforeReceipt" {
            // Last known with no age: the read cannot be dated, and no age is made up for it.
            lines.append(Line(text: text("freshness.lastKnown.undated"), warning: true))
        } else if content.lastKnown {
            lines.append(Line(text: ResourceText.named("pools.lastKnown", ResourceText.age(content.ageSeconds ?? 0, language: language), language: language), warning: true))
        }
        let age = ResourceText.age(content.inventoryAgeSeconds ?? 0, language: language)
        switch content.inventory {
        case "fresh": lines.append(Line(text: ResourceText.named("devices.inventory.fresh", age, language: language), warning: false))
        case "stale": lines.append(Line(text: ResourceText.named("devices.inventory.stale", age, language: language), warning: true))
        case "future": lines.append(Line(text: text("devices.inventory.future"), warning: true))
        case "not_supplied": lines.append(Line(text: text("devices.inventory.not_supplied"), warning: true))
        default: lines.append(Line(text: text("devices.inventory.unavailable"), warning: true))
        }
        if content.claims != "available" {
            lines.append(Line(text: text(content.claimsSource == "missing" ? "devices.claims.missing" : "devices.claims.unknown"), warning: true))
        }
        if content.devices.isEmpty { lines.append(Line(text: text("devices.empty"), warning: false)) }
        return lines
    }
    /// The name a row leads with: its aliases, else the device's own name, else its UDID.
    static func title(_ device: PhysicalDeviceContent.Device) -> String {
        device.aliases.isEmpty ? device.name ?? device.id : device.aliases.joined(separator: ", ")
    }
    /// The device's own name and model beside its aliases; source text, shown verbatim.
    static func detail(_ device: PhysicalDeviceContent.Device) -> String? {
        let parts = [device.aliases.isEmpty ? nil : device.name, device.model].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    /// Lock, connection and configuration, each only as far as a source said it, and only where it says something: an unlocked
    /// device, or a locked one whose state word already says locked, has no lock fact (S-48). Empty when there is none.
    static func facts(_ device: PhysicalDeviceContent.Device, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        let lock = locks.contains(device.lock) ? device.lock : "unknown"
        var parts: [String] = []
        if lock != "unlocked" && !(lock == "locked" && device.state == "locked") { parts.append(text("devices.lock." + lock)) }
        if device.state == "unavailable", let raw = device.connectionState { parts.append(ResourceText.named("devices.connection", raw, language: language)) }
        if device.developerMode == "disabled" { parts.append(text("devices.developerMode.disabled")) }
        if device.readiness == DeviceReadiness.unpaired.rawValue { parts.append(text("devices.unpaired")) }
        if let was = device.lastKnownState {
            parts.append(String(format: text("devices.lastKnown"), locale: Locale(identifier: language),
                                stateWord(was, language: language), ResourceText.age(device.lastKnownAgeSeconds ?? 0, language: language)))
        }
        if device.configured == false { parts.append(text("devices.unconfigured")) }
        if device.configured == nil { parts.append(text("devices.configuration.unknown")) }
        return parts.joined(separator: " · ")
    }
    /// Who holds the lease, in the owner's terms: a live holder, a record whose process is gone, nobody, or unknown.
    static func claimText(_ device: PhysicalDeviceContent.Device, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        if let holder = device.holder {
            let label = holder.label.flatMap { $0.isEmpty ? nil : $0 } ?? text("pools.claim.unlabelled")
            return ResourceText.named(device.lease == LeasePresentation.occupied.rawValue ? "devices.claim.held" : "devices.claim.unconfirmed", label, language: language)
        }
        return text(device.claim == "idle" ? "devices.claim.idle" : "devices.claim.unknown")
    }
    /// How many runs wait for this device. Unknown is said as unknown, never as nobody.
    static func waitText(_ device: PhysicalDeviceContent.Device, language: String = "en") -> String {
        let text = { PreviewStrings.text($0, language: language) }
        if device.waiting.isEmpty { return text(device.waitingState == "idle" ? "devices.waiting.none" : "devices.waiting.unknown") }
        let count = ResourceText.count("devices.waiting", device.waiting.count, language: language)
        return device.waitingState == "unknown" ? count + " · " + text("devices.ticket.unknown") : count
    }
    /// The claim as the row draws it: nil for a lease read idle with no holder, which only says nothing is wrong (S-48).
    static func claimLine(_ device: PhysicalDeviceContent.Device, language: String = "en") -> String? {
        device.holder == nil && device.claim == "idle" ? nil : claimText(device, language: language)
    }
    /// The waiters as the row draws them: nil when the owner says nobody waits (S-48). Unknown is drawn as unknown.
    static func waitLine(_ device: PhysicalDeviceContent.Device, language: String = "en") -> String? {
        device.waiting.isEmpty && device.waitingState == "idle" ? nil : waitText(device, language: language)
    }
    struct WasteMark: Equatable {
        let words: String
        let symbol = ResourceRows.wasteSymbol
        let role = Palette.waste
    }
    /// An attached device with a confirmed idle lease and no wait of its own can carry the advice.
    static func wasteMark(_ device: PhysicalDeviceContent.Device, simulatorWaitCount: Int?, language: String = "en") -> WasteMark? {
        guard let count = simulatorWaitCount, count > 0,
              device.state == "attached", device.connection == DeviceConnection.attached.rawValue, device.lock != "locked",
              device.claim == "idle", device.lease == LeasePresentation.available.rawValue, device.holder == nil,
              device.waitingState == "idle", device.waiting.isEmpty else { return nil }
        return WasteMark(words: ResourceText.count("devices.wasted", count, language: language))
    }
    /// Spoken in full: device, its state, what is in its way, its claim, its waiters and the waste advice.
    static func accessibilityText(_ device: PhysicalDeviceContent.Device, waste: WasteMark? = nil, language: String = "en") -> String {
        let facts = facts(device, language: language)
        return ([title(device), detail(device), stateWord(device.state, language: language), facts.isEmpty ? nil : facts,
                 claimText(device, language: language), waitText(device, language: language), waste?.words] as [String?]).compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: The device as a glyph (S-48)

    /// How one device is drawn: its symbol, a lock where it is locked, the role it is drawn in and how strongly.
    struct Glyph: Equatable {
        enum Look: String, CaseIterable { case lit, locked, dimmed, unknown }
        let look: Look
        let symbol: String
        /// Drawn after the symbol: the lock of a locked device, else nothing.
        let badge: String?
        let role: Palette
        let opacity: Double
    }
    /// How strongly a device that is not connected or missing is drawn.
    static let dimmedOpacity = 0.45
    /// The symbol of a device whose attachment nothing current says: the app's unknown symbol, as an unread place has.
    static let unknownSymbol = "questionmark.circle"
    static let lockSymbol = "lock.fill"
    /// The device's own symbol, from what its list says it is. A device it cannot tell is drawn as a device of either kind.
    static func deviceSymbol(_ device: PhysicalDeviceContent.Device) -> String {
        let said = [device.model, device.name].compactMap { $0 }
        if said.contains(where: { $0.hasPrefix("iPad") }) { return "ipad" }
        if said.contains(where: { $0.hasPrefix("iPhone") }) { return "iphone" }
        return "ipad.and.iphone"
    }
    /// The glyph for a device, from its connection as Core words it: lit when attached, with a lock when its state is locked,
    /// dimmed when disconnected, and the unknown symbol, never dimmed, for anything else, an old read and an unfamiliar
    /// word included. A device a confirmed run holds is drawn in the held colour, dimmed or not.
    static func glyph(_ device: PhysicalDeviceContent.Device) -> Glyph {
        let look: Glyph.Look = device.connection == DeviceConnection.attached.rawValue ? (device.state == "locked" ? .locked : .lit)
            : device.connection == DeviceConnection.disconnected.rawValue ? .dimmed : .unknown
        let held = device.lease == LeasePresentation.occupied.rawValue
        return Glyph(look: look, symbol: look == .unknown ? unknownSymbol : deviceSymbol(device), badge: look == .locked ? lockSymbol : nil,
                     role: held ? .held : look == .dimmed ? .secondaryText : .text, opacity: look == .dimmed ? dimmedOpacity : 1)
    }
    /// Attached is plain, because attached is not ready; every other state is a thing in the way.
    static func role(_ state: String) -> Palette { state == "attached" ? .secondaryText : .attention }
    static func tint(_ state: String) -> Color { role(state).color }
    /// How much colour the device rows keep: the devices source's own age, when what is shown is kept as last known (S-60).
    static func saturation(_ content: PhysicalDeviceContent) -> Double { SlotTile.saturation(lastKnown: content.lastKnown, ageSeconds: content.ageSeconds) }

    var body: some View {
        let shown = scrolling ? content.devices
            : Array(content.devices.prefix(Self.fitted(content, height: renderHeight, language: language, scale: TypeScale.step(size))))
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Label(text("devices.title"), systemImage: "ipad.and.iphone").typeStyle(.title)
                Spacer()
                if let state = SourceState.devices(content, language: language) {
                    SourceStateLabel(state: state, sectionKey: "devices.title", language: language)
                }
                if !content.devices.isEmpty {
                    Text(ResourceText.count("devices.count", content.devices.count, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                }
            }
            ForEach(Self.statusLines(content, language: language), id: \.self) { line in
                Text(verbatim: line.text).typeStyle(.body).foregroundStyle((line.warning ? Palette.attention : .secondaryText).color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The devices lose their colour as their own source ages (S-60), apart from the pools'; the stale mark keeps its.
            Group { if scrolling { ScrollView { rows(shown) } } else { rows(shown) } }.grayscale(1 - Self.saturation(content))
            if content.devices.count > shown.count {
                Text(ResourceText.count("gate.more", content.devices.count - shown.count, language: language)).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
            }
            Text(text("devices.note")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("devices.title"))
        #if os(macOS)
        // A device that connects pulses its symbol (S-62). The iPad draws a viewer's devices, which say no attachment change.
        .onChange(of: content) { old, new in
            for id in SymbolMotion.connected(from: old, to: new) { connections[id, default: 0] += 1 }
        }
        #endif
    }
    /// The space either side of the hairline between two devices, as between two pools: a device's own lines are 2 apart (S-37).
    static let rowGap: CGFloat = ResourceRows.poolGap
    private func rows(_ devices: [PhysicalDeviceContent.Device]) -> some View {
        // The devices on the surface, one after another, a hairline between each two and none around any.
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                if index > 0 { Hairline().padding(.vertical, Self.rowGap) }
                row(device)
            }
        }
    }
    private func row(_ device: PhysicalDeviceContent.Device) -> some View {
        let tickets = scrolling ? device.waiting : Array(device.waiting.prefix(Self.renderedTicketLimit))
        let waste = Self.wasteMark(device, simulatorWaitCount: simulatorWaitCount, language: language)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // The device as one glyph (S-48), set in the title style beside its words (S-36). It plays one short effect in
                // the reading where the device connects (S-62): a symbol effect takes an image, not a symbol inside a text.
                let glyph = Self.glyph(device)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Image(systemName: glyph.symbol)
                    if let badge = glyph.badge { Image(systemName: badge) }
                }
                .typeStyle(.title).foregroundStyle(glyph.role.color).opacity(glyph.opacity).accessibilityHidden(true)
                .symbolEffect(.bounce, value: connections[device.id] ?? 0)
                // Aliases and device names are display data from the source, shown verbatim.
                Text(verbatim: Self.title(device)).typeStyle(.title).lineLimit(1)
                if let detail = Self.detail(device) { Text(verbatim: detail).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1) }
                Spacer(minLength: 4)
                Text(verbatim: Self.stateWord(device.state, language: language)).typeStyle(.body)
                    .foregroundStyle(Self.tint(device.state)).fixedSize()
            }
            let facts = Self.facts(device, language: language)
            if !facts.isEmpty {
                Text(verbatim: facts).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
            }
            let claim = Self.claimLine(device, language: language), wait = Self.waitLine(device, language: language)
            // The advice takes the line a claim or a device wait would have occupied.
            if let waste {
                Label { Text(verbatim: waste.words) } icon: { Image(systemName: waste.symbol) }
                    .typeStyle(.body).foregroundStyle(waste.role.color).lineLimit(1)
            } else if claim != nil || wait != nil {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    // The label gives way first: who waits is never the part cut short.
                    if let claim {
                        Text(verbatim: claim).lineLimit(1)
                            .foregroundStyle((device.lease == LeasePresentation.unknown.rawValue ? Palette.unconfirmed : .text).color)
                    }
                    if let age = device.holder?.ageSeconds { Text(verbatim: ResourceText.age(age, language: language)).foregroundStyle(Palette.secondaryText.color).fixedSize() }
                    Spacer(minLength: 4)
                    if let wait {
                        Text(verbatim: wait)
                            .foregroundStyle((device.waitingState == "unknown" ? Palette.attention : .secondaryText).color).fixedSize()
                    }
                }.typeStyle(.body)
            }
            ForEach(Array(tickets.enumerated()), id: \.offset) { _, ticket in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let position = ticket.position { Text(verbatim: String(position)).foregroundStyle(Palette.secondaryText.color).fixedSize() }
                    Text(verbatim: ticket.label.flatMap { $0.isEmpty ? nil : $0 } ?? text("pools.claim.unlabelled")).lineLimit(1)
                    if ticket.state != "waiting" { Text(text("devices.ticket.unknown")).foregroundStyle(Palette.attention.color).fixedSize() }
                    Spacer(minLength: 4)
                    if let age = ticket.ageSeconds { Text(verbatim: ResourceText.age(age, language: language)).foregroundStyle(Palette.secondaryText.color).fixedSize() }
                }.typeStyle(.body).padding(.leading, 12)
            }
            if device.waiting.count > tickets.count {
                Text(ResourceText.count("gate.more", device.waiting.count - tickets.count, language: language)).typeStyle(.body)
                    .foregroundStyle(Palette.secondaryText.color).padding(.leading, 12)
            }
        }
        // Straight on the surface, the column's whole width: no box, no inset (S-37).
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.accessibilityText(device, waste: waste, language: language))
    }
}
