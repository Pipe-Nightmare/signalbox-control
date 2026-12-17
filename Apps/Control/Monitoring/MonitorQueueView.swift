#if os(macOS)
import SignalboxCore
import SwiftUI

// The remote window's queues (S-88). The Studio's Lockkeeper runners and the waits for its own resources are drawn as the
// local window draws them, apart and never mixed: since S-120 each runner is the board's one row (`RunnerRowsView`), its
// phase, elapsed time, linked slot and members, opening its state, batch, waiting and held members, last red, prose lane and
// the places its gate holds; and under them the resource tickets, each with its lane, its place and who holds what it waits for. A Studio that published no queues says so in words and a
// symbol; nothing is drawn as an empty queue. A list the Studio cut to fit one snapshot says that it was cut.

struct MonitorQueueView: View {
    let queues: QueuesContent?
    var truncated = false
    var language = "en"
    /// A window scrolls and lists every branch; a capture caps its rows as the local capture does.
    var scrolling = false
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let queues {
                if !queues.merge.isEmpty || SourceState.merge(queues, language: language) != nil {
                    RunnerRowsView(content: queues, language: language, ruled: false)
                    Hairline()
                }
                QueuesView(content: queues, language: language, scrolling: scrolling, resourceSubtitle: "monitor.queues.resource.subtitle",
                           showsMerge: false)
                if truncated {
                    Text(text("monitor.queues.truncated")).typeStyle(.body).foregroundStyle(Palette.secondaryText.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.circle").accessibilityHidden(true)
                    Text(text("monitor.queues.unknown")).typeStyle(.body)
                }
                .foregroundStyle(Palette.secondaryText.color)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
#endif
