import AppKit
import SwiftUI

struct StudioCard: View {
    let presentation: FixturePresentation
    var language = "en"
    private func text(_ key: String) -> String { PreviewStrings.text(key, language: language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                HStack(spacing: 10) {
                    Image("SignalboxLogo").resizable().scaledToFit()
                        .frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                    Text(text("Signalbox")).font(.title2.weight(.semibold))
                }
                Spacer()
                Label(text("Fixture preview"), systemImage: "photo").foregroundStyle(.secondary)
            }
            Text(text("Overview")).font(.headline)
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Label(text("Mac Studio"), systemImage: "desktopcomputer").font(.title3.weight(.semibold))
                    Spacer()
                    Text(text("Controller")).foregroundStyle(.secondary)
                }
                Divider()
                HStack(spacing: 12) {
                    Image(systemName: presentation.fixture.symbol).font(.title3).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(text(presentation.fixture.detailKey)).font(.system(size: 14, weight: .medium))
                        Text(text("Presentation data only. No live sources connected.")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(text(presentation.fixture.statusKey)).font(.callout.weight(.medium))
                }.frame(minHeight: 48).accessibilityElement(children: .combine)
                if let count = presentation.fixture.jobCount {
                    Text(PreviewStrings.jobs(count, language: language)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.separator, lineWidth: 0.5))
            Text(text("Fixture data is not gate or landing evidence.")).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
        .frame(width: 1100, height: 760)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityLabel(text("Studio fixture overview"))
    }
}

@MainActor enum NativeCapture {
    static func png(_ presentation: FixturePresentation, language: String = "en") throws -> Data {
        let renderer = ImageRenderer(content: StudioCard(presentation: presentation, language: language))
        renderer.scale = 1
        return try encode(renderer.nsImage)
    }
    static func encode(_ image: NSImage?) throws -> Data {
        guard let image,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            throw PreviewError.renderingFailed
        }
        return data
    }
    static func write(_ options: PreviewOptions) throws {
        guard let destination = options.capture else { return }
        let data = try png(FixturePresentation(options.fixture))
        if destination.path == "/dev/stdout" || destination.path == "/dev/fd/3" {
            let output = destination.path == "/dev/fd/3" ? FileHandle(fileDescriptor: 3) : .standardOutput
            try output.write(contentsOf: data)
        } else {
            try data.write(to: destination, options: .atomic)
        }
    }
}
