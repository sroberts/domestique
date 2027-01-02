import DomestiqueCore
import DomestiqueDesign
import SwiftUI
import UserNotifications
#if os(iOS)
import UIKit
#endif

/// Settings › Notifications › This device: the notifications this device
/// sends itself. Turning the first one on is when the system asks; once
/// it's been refused, the switches wait on System Settings.
struct DeviceNotificationsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase

    @AppStorage(DevicePrefs.Kind.rest.key, store: AppGroup.defaults) private var rest = false
    @AppStorage(DevicePrefs.Kind.bedtime.key, store: AppGroup.defaults) private var bedtime = false
    @AppStorage(DevicePrefs.Kind.call.key, store: AppGroup.defaults) private var call = false

    @State private var status: UNAuthorizationStatus?
    @State private var asking = false

    private var denied: Bool { status == .denied }

    var body: some View {
        Section {
            ForEach(DevicePrefs.Kind.allCases) { kind in
                Toggle(isOn: binding(kind)) {
                    Text(kind.label)
                    SettingsNote(kind.note)
                }
                .disabled(denied || asking || status == nil)
            }
            if denied {
                VStack(alignment: .leading, spacing: Space.s2) {
                    SettingsNote("Notifications are off for Domestique in \(Self.systemSettings). Allow them there to turn these on.")
                    Button("Open \(Self.systemSettings)") {
                        if let url = Self.settingsURL { openURL(url) }
                    }
                    .buttonStyle(.borderless)
                }
            }
        } header: {
            Text("This \(Self.device)")
        } footer: {
            SettingsNote("Sent by this \(Self.device) itself, so they work with no connection. Browser notifications, below, come from the server and are separate.")
        }
        .settingsRows()
        .task { status = await DeviceNotifications.shared.status() }
        // Back from System Settings, maybe with notifications now allowed.
        .onChange(of: phase) { _, p in
            guard p == .active else { return }
            Task { status = await DeviceNotifications.shared.status() }
        }
    }

    private func binding(_ kind: DevicePrefs.Kind) -> Binding<Bool> {
        let value: Binding<Bool> = switch kind {
        case .rest: $rest
        case .bedtime: $bedtime
        case .call: $call
        }
        return Binding(get: { value.wrappedValue && !denied }, set: { on in
            Task { await set(kind, on, value) }
        })
    }

    /// Asks the system first if it never has; a refusal leaves the switch off.
    private func set(_ kind: DevicePrefs.Kind, _ on: Bool, _ value: Binding<Bool>) async {
        if on, status == .notDetermined {
            asking = true
            let granted = await DeviceNotifications.shared.request()
            status = await DeviceNotifications.shared.status()
            asking = false
            guard granted else { return }
        }
        value.wrappedValue = on
        await DeviceNotifications.shared.prefChanged(kind, app: app)
    }

    #if os(iOS)
    private static var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
    private static let systemSettings = "Settings"
    private static var settingsURL: URL? { URL(string: UIApplication.openNotificationSettingsURLString) }
    #else
    private static let device = "Mac"
    private static let systemSettings = "System Settings"
    private static var settingsURL: URL? { URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") }
    #endif
}
