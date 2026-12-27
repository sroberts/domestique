import AppIntents
import DomestiqueCore
import DomestiqueDesign
import SwiftUI

// Siri, Shortcuts and Spotlight's actions. Each one that shows a screen
// leaves it in `DeepLinkInbox`, so it lands the way a link does; sessions
// start only through `SessionModel.begin`, as on Today.

/// A saved workout, for "Start Lower A".
struct WorkoutEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Workout"
    static let defaultQuery = WorkoutQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ t: Template) {
        id = t.id
        name = t.name
    }
}

/// The workouts, from the server or their last copy, so Siri can offer
/// them with no connection.
struct WorkoutQuery: EntityStringQuery {
    @Dependency private var app: AppModel

    @MainActor private func templates() async -> [Template] {
        (await app.load(Endpoints.templates()).data ?? []).map(\.template)
    }

    func entities(for identifiers: [String]) async throws -> [WorkoutEntity] {
        let all = await templates()
        return identifiers.compactMap { id in all.first { $0.id == id }.map(WorkoutEntity.init) }
    }

    func entities(matching string: String) async throws -> [WorkoutEntity] {
        await templates().filter { $0.name.localizedStandardContains(string) }.map(WorkoutEntity.init)
    }

    func suggestedEntities() async throws -> [WorkoutEntity] {
        await templates().map(WorkoutEntity.init)
    }
}

/// The screens an intent can open.
enum AppScreen: String, AppEnum {
    case today, workouts, activities, sleep, trends, gear

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
    static let caseDisplayRepresentations: [AppScreen: DisplayRepresentation] = [
        .today: DisplayRepresentation(title: "Today", image: .init(systemName: "calendar")),
        .workouts: DisplayRepresentation(title: "Workouts", image: .init(systemName: "dumbbell")),
        .activities: DisplayRepresentation(title: "Activities", image: .init(systemName: "list.bullet")),
        .sleep: DisplayRepresentation(title: "Sleep", image: .init(systemName: "bed.double")),
        .trends: DisplayRepresentation(title: "Trends", image: .init(systemName: "chart.line.uptrend.xyaxis")),
        .gear: DisplayRepresentation(title: "Gear", image: .init(systemName: "bicycle")),
    ]

    var route: Route {
        switch self {
        case .today: .today
        case .workouts: .workouts
        case .activities: .activities
        case .sleep: .sleep
        case .trends: .trends
        case .gear: .gear
        }
    }
}

struct OpenScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Screen"
    static let description = IntentDescription("Opens a screen in Domestique.")
    static let openAppWhenRun = true

    @Parameter(title: "Screen", default: .today)
    var screen: AppScreen

    init() {}

    init(_ screen: AppScreen) {
        self.screen = screen
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$screen)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkInbox.shared.send(screen.route)
        return .result()
    }
}

/// Starts (or goes back to) today's planned workout.
struct StartTodaysWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Today's Workout"
    static let description = IntentDescription("Starts the workout planned for today, or goes back to the one under way.")
    static let openAppWhenRun = true

    @Dependency private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if let live = try? await app.store.activeSession() {
            DeepLinkInbox.shared.send(.session(id: live.id))
            return .result(dialog: "Back to \(live.session.name).")
        }
        let today = await app.refreshToday().data
        guard let today, let plan = today.plan else {
            DeepLinkInbox.shared.send(.today)
            return .result(dialog: "No workout planned for today.")
        }
        // Done already, as Today shows it: its summary, not a second session.
        if let done = TodayModel.done(today, date: localDate()) {
            DeepLinkInbox.shared.send(.summary(id: done.id))
            return .result(dialog: "\(plan.name) is done for today.")
        }
        return .result(dialog: await StartWorkoutIntent.begin(plan, app: app))
    }
}

/// Starts a saved workout by name.
struct StartWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Workout"
    static let description = IntentDescription("Starts a saved workout.")
    static let openAppWhenRun = true

    @Parameter(title: "Workout")
    var workout: WorkoutEntity

    @Dependency private var app: AppModel

    init() {}

    init(_ workout: WorkoutEntity) {
        self.workout = workout
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Start \(\.$workout)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if let live = try? await app.store.activeSession() {
            DeepLinkInbox.shared.send(.session(id: live.id))
            return .result(dialog: "\(live.session.name) is still under way. Finish it first.")
        }
        let rows = await app.load(Endpoints.templates()).data ?? []
        guard let t = rows.first(where: { $0.id == workout.id })?.template else {
            DeepLinkInbox.shared.send(.workouts)
            return .result(dialog: "That workout isn't on this device. Open Workouts once it can reach the server.")
        }
        return .result(dialog: await Self.begin(t, app: app))
    }

    /// Saved on the device before the screen opens, so it starts offline too.
    @MainActor
    static func begin(_ t: Template, app: AppModel) async -> IntentDialog {
        do {
            let id = try await SessionModel.begin(t, app: app)
            DeepLinkInbox.shared.send(.session(id: id))
            return "Starting \(t.name)."
        } catch {
            return "Couldn't start the session on this device. Try again."
        }
    }
}

/// "How's my recovery?": the day's numbers and call, from what Today last
/// loaded, without opening the app.
struct RecoveryIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Recovery"
    static let description = IntentDescription("Says today's recovery, HRV, resting heart rate and the call for the day.")

    @Dependency private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let day = localDate()
        var snap = WidgetSnapshot.read()
        if snap?.date != day {
            // Nothing for today yet: one try at the server, which also
            // writes the copy the widgets read.
            _ = await app.refreshToday()
            snap = WidgetSnapshot.read()
        }
        let line = DeviceNotices.recoveryLine(snap, today: day)
        let fresh = snap?.date == day ? snap : nil
        return .result(dialog: IntentDialog(stringLiteral: line), view: RecoverySnippet(snapshot: fresh))
    }
}

/// The snippet under Siri's answer: the score large, the call under it.
private struct RecoverySnippet: View {
    let snapshot: WidgetSnapshot?

    var body: some View {
        if let s = snapshot {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("RECOVERY").font(.label).foregroundStyle(.inkMuted)
                    Text(s.recoveryScore.map { "\($0)%" } ?? "–")
                        .font(.stat)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.readinessTitle).font(.bodyStrong)
                    Text(details(s)).font(.smallText).foregroundStyle(.inkMuted)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.ink)
            .padding()
            .accessibilityElement(children: .combine)
        }
    }

    private func details(_ s: WidgetSnapshot) -> String {
        var parts: [String] = []
        if let h = s.hrvMs { parts.append("HRV \(Int(h.rounded())) ms") }
        if let r = s.restingHR { parts.append("RHR \(r)") }
        return parts.joined(separator: " · ")
    }
}
