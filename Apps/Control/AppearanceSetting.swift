import AppKit
import SwiftUI

/// The user's choice for the Studio window and Settings appearance (D-07 item 36, S-40).
enum AppearanceChoice: String, CaseIterable, Equatable, Sendable {
    case dark
    case light
    case system

    /// The app opens dark unless told otherwise.
    static let defaultChoice = AppearanceChoice.dark
    static let defaultsKey = "appearance"

    var titleKey: String {
        switch self {
        case .dark: "appearance.dark"
        case .light: "appearance.light"
        case .system: "appearance.system"
        }
    }

    /// The AppKit appearance applied to `NSApp.appearance` (`nil` lets AppKit follow the system).
    var nsAppearance: NSAppearance? {
        switch self {
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        case .system: nil
        }
    }

    /// Reads the stored choice from `defaults`, falling back to `.dark` when absent or unreadable.
    static func read(from defaults: UserDefaults) -> AppearanceChoice {
        guard let raw = defaults.string(forKey: defaultsKey),
              let choice = AppearanceChoice(rawValue: raw) else {
            return defaultChoice
        }
        return choice
    }

    /// Persists the choice to `defaults`.
    func write(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }

    /// Applies the choice to `application.appearance`.
    @MainActor func apply(to application: NSApplication?) {
        application?.appearance = nsAppearance
    }
}

/// Holds and persists the active `AppearanceChoice` and applies it to `NSApp.appearance`.
@MainActor final class AppearanceStore: ObservableObject {
    @Published var choice: AppearanceChoice {
        didSet {
            guard choice != oldValue else { return }
            choice.write(to: defaults)
            applyAppearance(choice.nsAppearance)
        }
    }

    private let defaults: UserDefaults
    private let applyAppearance: @MainActor (NSAppearance?) -> Void

    init(defaults: UserDefaults, applyAppearance: (@MainActor (NSAppearance?) -> Void)? = nil) {
        self.defaults = defaults
        self.applyAppearance = applyAppearance ?? { NSApp?.appearance = $0 }
        self.choice = AppearanceChoice.read(from: defaults)
    }

    /// Applies the current choice without rewriting defaults.
    func apply() {
        applyAppearance(choice.nsAppearance)
    }
}

/// The Settings scene's appearance control (D-07 item 36, S-40).
struct AppearanceSettingsView: View {
    @ObservedObject var store: AppearanceStore

    var body: some View {
        Form {
            Picker(PreviewStrings.text("settings.appearance"), selection: $store.choice) {
                ForEach(AppearanceChoice.allCases, id: \.self) { choice in
                    Text(PreviewStrings.text(choice.titleKey)).tag(choice)
                }
            }
            .pickerStyle(.radioGroup)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Palette.surface.color)
        .foregroundStyle(Palette.text.color)
        .typeStyle(.body)
        .padding(20)
        .frame(width: 360)
        .navigationTitle(PreviewStrings.text("settings.title"))
    }
}
