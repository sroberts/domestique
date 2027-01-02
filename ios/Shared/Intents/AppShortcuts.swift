import AppIntents

/// The phrases Siri and Spotlight offer with no setup. Each names the app,
/// as App Shortcuts must.
struct DomestiqueShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartTodaysWorkoutIntent(),
            phrases: [
                "Start today's workout in \(.applicationName)",
                "Start my \(.applicationName) workout",
                "Start lifting with \(.applicationName)",
            ],
            shortTitle: "Start Today's Workout",
            systemImageName: "dumbbell")
        AppShortcut(
            intent: StartWorkoutIntent(),
            phrases: [
                "Start \(\.$workout) in \(.applicationName)",
                "Start a workout in \(.applicationName)",
            ],
            shortTitle: "Start Workout",
            systemImageName: "figure.strengthtraining.traditional")
        AppShortcut(
            intent: RecoveryIntent(),
            phrases: [
                "How's my recovery in \(.applicationName)",
                "Ask \(.applicationName) about my recovery",
                "What's today's call in \(.applicationName)",
            ],
            shortTitle: "Check Recovery",
            systemImageName: "heart")
        AppShortcut(
            intent: OpenScreenIntent(),
            phrases: [
                "Open \(\.$screen) in \(.applicationName)",
                "Show \(\.$screen) in \(.applicationName)",
                "Open \(.applicationName)",
            ],
            shortTitle: "Open Screen",
            systemImageName: "rectangle.stack")
    }
}
