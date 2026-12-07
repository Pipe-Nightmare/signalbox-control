import AppKit
import SwiftUI

@main struct SignalboxControlApp: App {
    private let options: PreviewOptions
    private let model: StudioModel?
    init() {
        // The app-hosted test runner owns launch arguments during testing.
        let args = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            ? Array(CommandLine.arguments.dropFirst()) : []
        do { options = try PreviewOptions.parse(args) }
        catch { fputs("Invalid preview arguments\n", stderr); exit(2) }
        _ = options.isolatedDefaults()
        model = options.observe.map { observe in
            StudioModel(client: ObservationClient(config: observe.configuration(), executor: observe.executor()))
        }
        if options.capture != nil {
            do {
                // One blocking read before the single render; the window path refreshes continuously.
                let live = model.map { LiveCapture.observeOnce($0) }
                try NativeCapture.write(options, live: live)
                exit(0)
            }
            catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        }
    }
    var body: some Scene {
        WindowGroup("Signalbox Control") {
            if let model { LiveStudioView(model: model) }
            else { StudioCard(presentation: FixturePresentation(options.fixture)) }
        }.defaultSize(width: 1100, height: 760)
    }
}
struct LiveStudioView: View {
    @ObservedObject var model: StudioModel
    var body: some View {
        StudioCard(content: .live(model.state), scrolling: true).task { await model.run() }
    }
}
enum LiveCapture {
    /// Blocks the launching thread until one read finishes; the read itself runs off the main actor.
    @MainActor static func observeOnce(_ model: StudioModel) -> StudioState {
        let done = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached {
            box.state = await model.observeOnceOffMain()
            done.signal()
        }
        done.wait()
        return box.state
    }
    private final class Box: @unchecked Sendable { var state = StudioState.notObserved }
}
