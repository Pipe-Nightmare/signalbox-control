import SwiftUI

// The inspector sidebar (S-66): the selected place's job, beside the pools where the card is wide and over the tiles where it
// is compact. It hosts the job inspector's own rows (`JobRowView`) for the job whose held slots name the place. A held place
// with no joined job shows the place's own facts and says no job is linked, a free place says free and an unread one unread,
// so the sidebar is never empty. S-16 extends this file with filters, attempts and evidence links.

struct InspectorView: View {
    let sidebar: SlotSelection.Sidebar
    var language = "en"
    /// A window scrolls the jobs; a render has no scroll view and lists what fits.
    var scrolling = false
    /// What the close control does. Nil in a capture, where nothing is clicked, so the control is not drawn.
    var dismiss: (() -> Void)? = nil
    /// How wide the sidebar is beside the pools, at the default text size.
    static let width: CGFloat = 300
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    /// The lines the sidebar writes under its title, in order, for a place with no job rows: the place's words, its state.
    static func lines(_ sidebar: SlotSelection.Sidebar, language: String = "en") -> [String] {
        var lines: [String] = []
        if sidebar.holderChanged { lines.append(PreviewStrings.text("inspector.selection.holderChanged", language: language)) }
        switch sidebar.kind {
        case .job: break
        case .noJob: lines.append(PreviewStrings.text("inspector.selection.noJob", language: language))
        case .free: lines.append(PreviewStrings.text("pools.tile.free", language: language))
        case .unread: lines.append(PreviewStrings.text("pools.tile.unread", language: language))
        }
        if sidebar.kind != .job, let facts = sidebar.facts { lines.append(facts) }
        return lines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(text("inspector.title"), systemImage: "sidebar.trailing").typeStyle(.title)
                Spacer(minLength: 8)
                if let dismiss {
                    Button(action: dismiss) { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).keyboardShortcut(.cancelAction)
                        .accessibilityLabel(text("inspector.selection.close"))
                }
            }
            // The place's key is an identifier, written as the source wrote it.
            Text(verbatim: SlotTile.escaped(sidebar.key)).typeStyle(.identifier).foregroundStyle(Palette.secondaryText.color).lineLimit(1)
            if sidebar.lastKnown {
                Text(text("inspector.lastKnown")).typeStyle(.body).foregroundStyle(Palette.stale.color).fixedSize(horizontal: false, vertical: true)
            }
            if sidebar.holderChanged {
                Label(text("inspector.selection.holderChanged"), systemImage: "arrow.triangle.2.circlepath").typeStyle(.body)
                    .foregroundStyle(Palette.attention.color).fixedSize(horizontal: false, vertical: true)
            }
            switch sidebar.kind {
            case .job:
                if scrolling { ScrollView { jobs } } else { jobs }
            case .noJob:
                Text(text("inspector.selection.noJob")).typeStyle(.body).fixedSize(horizontal: false, vertical: true)
                facts
            case .free, .unread:
                Label(text(sidebar.kind == .free ? "pools.tile.free" : "pools.tile.unread"),
                      systemImage: SlotTile.symbol(sidebar.state) ?? "square.dashed").typeStyle(.body)
                facts
            }
        }
        .padding(.leading, 12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline.color).frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text("inspector.title"))
    }
    private var jobs: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sidebar.jobs.enumerated()), id: \.element.id) { offset, row in
                if offset > 0 { Hairline().padding(.vertical, ResourceRows.poolGap) }
                JobRowView(row: row, language: language)
            }
        }
    }
    @ViewBuilder private var facts: some View {
        if let facts = sidebar.facts {
            Text(verbatim: facts).typeStyle(.body).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
        }
    }
}
