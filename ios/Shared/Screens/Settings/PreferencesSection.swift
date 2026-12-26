import DomestiqueCore
import DomestiqueDesign
import SwiftUI

/// This device's own choices, kept in the App Group's defaults so the
/// widgets and the Live Activity can follow them too.
enum AppPreferences {
    static let themeKey = "theme"
    /// Read by the live session before it plays the rest-over chime.
    static let restSoundKey = "restSound"

    /// Safe off the main actor, for whatever plays the chime.
    static var restSoundOn: Bool {
        AppGroup.defaults.object(forKey: restSoundKey) as? Bool ?? true
    }
}

/// Light, dark, or whatever the device is set to.
enum ThemeChoice: String, CaseIterable, Sendable {
    case system, light, dark

    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Applies the theme picked in Settings to a window's content.
private struct AppTheme: ViewModifier {
    @AppStorage(AppPreferences.themeKey, store: AppGroup.defaults) private var theme: ThemeChoice = .system

    func body(content: Content) -> some View {
        content.preferredColorScheme(theme.scheme)
    }
}

extension View {
    /// The theme from Settings › Preferences. On every window's root (and the
    /// Mac's Settings window), since each scene takes its own scheme.
    func appTheme() -> some View {
        modifier(AppTheme())
    }
}

/// Settings › Preferences: the rest chime and the theme.
struct PreferencesSection: View {
    @AppStorage(AppPreferences.restSoundKey, store: AppGroup.defaults) private var restSound = true
    @AppStorage(AppPreferences.themeKey, store: AppGroup.defaults) private var theme: ThemeChoice = .system

    var body: some View {
        Section {
            Toggle(isOn: $restSound) {
                Text("Rest timer chime")
                SettingsNote("Plays when rest is over, so the cue reaches a phone on the bench.")
            }
            Picker("Theme", selection: $theme) {
                ForEach(ThemeChoice.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            #if os(iOS)
            .pickerStyle(.menu)
            #endif
        } header: {
            Text("Preferences")
        } footer: {
            SettingsNote("System follows this device's light or dark setting.")
        }
        .settingsRows()
    }
}
