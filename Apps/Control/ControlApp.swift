import AppKit
import SwiftUI

@main struct SignalboxControlApp: App {
    private let options: PreviewOptions
    init() {
        // The app-hosted test runner owns launch arguments during testing.
        let args = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            ? Array(CommandLine.arguments.dropFirst()) : []
        do { options = try PreviewOptions.parse(args) }
        catch { fputs("Invalid preview arguments\n", stderr); exit(2) }
        _ = options.isolatedDefaults()
        if options.capture != nil {
            do { try NativeCapture.write(options); exit(0) }
            catch { fputs("Native capture failed: \(error)\n", stderr); exit(1) }
        }
    }
    var body: some Scene {
        WindowGroup("Signalbox Control") {
            StudioCard(presentation: FixturePresentation(options.fixture))
        }.defaultSize(width: 1100, height: 760)
    }
}
