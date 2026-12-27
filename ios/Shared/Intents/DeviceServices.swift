import AppIntents
import DomestiqueCore
import Foundation

/// What the app does on this device beyond its screens: notifications,
/// Siri and Shortcuts, Spotlight. Started once at launch, before any window.
@MainActor
enum DeviceServices {
    static func start(_ app: AppModel) {
        // Intents run in the app's process and find the model here.
        AppDependencyManager.shared.add(dependency: app)
        DeviceNotifications.shared.start()
        app.observers.register(RestNotifier())
    }

    /// Today loaded fresh from the server: the day's call, tonight's
    /// bedtime, and Spotlight's workouts and activities.
    static func todayLoaded(_ today: Today, app: AppModel) {
        Task {
            await DeviceNotifications.shared.todayLoaded(today, app: app)
            await SpotlightIndex.refresh(app)
        }
    }
}
