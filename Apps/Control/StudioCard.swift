import AppKit
import SwiftUI

struct StudioCard: View {
    let content: CardContent
    var language = "en"
    init(presentation: FixturePresentation, language: String = "en") {
        self.init(content: presentation.content, language: language)
    }
    init(content: CardContent, language: String = "en") { self.content = content; self.language = language }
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
                Label(text(content.headerKey), systemImage: content.headerSymbol).foregroundStyle(.secondary)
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
                    Image(systemName: content.symbol).font(.title3).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(text(content.detailKey)).font(.system(size: 14, weight: .medium))
                        Text(text(content.noteKey)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(text(content.statusKey)).font(.callout.weight(.medium))
                }.frame(minHeight: 48).accessibilityElement(children: .combine)
                if let count = content.jobCount {
                    Text(PreviewStrings.jobs(count, language: language)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                // Lease labels are display data from the source, shown verbatim and never executed.
                ForEach(Array(content.jobLabels.prefix(8).enumerated()), id: \.offset) { _, label in
                    Text(verbatim: label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let age = content.ageSeconds {
                    Text(PreviewStrings.age(age, language: language)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.separator, lineWidth: 0.5))
            Text(text(content.footerKey)).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(24)
        .frame(width: 1100, height: 760)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityLabel(text(content.accessibilityKey))
    }
}

@MainActor enum NativeCapture {
    static func png(_ presentation: FixturePresentation, language: String = "en") throws -> Data {
        try png(presentation.content, language: language)
    }
    static func png(_ content: CardContent, language: String = "en") throws -> Data {
        let renderer = ImageRenderer(content: StudioCard(content: content, language: language))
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
    static func write(_ options: PreviewOptions, live: StudioState? = nil) throws {
        guard let destination = options.capture else { return }
        let data = try live.map { try png(CardContent.live($0)) } ?? png(FixturePresentation(options.fixture))
        if destination.path == "/dev/stdout" || destination.path == "/dev/fd/3" {
            let output = destination.path == "/dev/fd/3" ? FileHandle(fileDescriptor: 3) : .standardOutput
            try output.write(contentsOf: data)
        } else {
            try data.write(to: destination, options: .atomic)
        }
    }
}
