import AppIntents
import CoreSpotlight
import DomestiqueCore
import Foundation
import UniformTypeIdentifiers

/// The workouts and recent activities in Spotlight. Each item's identifier
/// is its `domestique://` link, so a result opens the screen it names
/// (`receivesDeepLinks`). Rebuilt after Today loads, only when what's
/// listed changed.
@MainActor
enum SpotlightIndex {
    private static let workoutsDomain = "workouts"
    private static let activitiesDomain = "activities"
    /// How many activities are kept: the recent ones people look for.
    private static let activityCount = 40

    private static var indexed: [String: Int] = [:]

    /// Loads the workouts and the newest activities (or their last copies)
    /// and indexes them.
    static func refresh(_ app: AppModel) async {
        if let rows = await app.load(Endpoints.templates()).data {
            await replace(workoutsDomain, rows.map(item(template:)), hash: rows.map { [$0.id, $0.name] })
            // The "Start <workout>" phrases list these names.
            DomestiqueShortcuts.updateAppShortcutParameters()
        }
        if let page = await app.load(Endpoints.activities(limit: activityCount)).data {
            await replace(activitiesDomain, page.activities.map(item(activity:)), hash: page.activities.map { [$0.id, $0.name] })
        }
    }

    /// Signed out, or the server changed: nothing from the old one stays.
    static func clear() async {
        indexed = [:]
        try? await CSSearchableIndex.default().deleteAllSearchableItems()
    }

    private static func replace(_ domain: String, _ items: [CSSearchableItem], hash: [[String]]) async {
        let h = hash.hashValue
        guard indexed[domain] != h else { return }
        let index = CSSearchableIndex.default()
        do {
            try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
            try await index.indexSearchableItems(items)
            indexed[domain] = h
        } catch {
            // Spotlight is a convenience: the next load tries again.
        }
    }

    private static func item(template t: TemplateRow) -> CSSearchableItem {
        let a = CSSearchableItemAttributeSet(contentType: .content)
        a.title = t.name
        let n = t.template.exercises.count
        a.contentDescription = n == 1 ? "Workout · 1 exercise" : "Workout · \(n) exercises"
        a.keywords = ["workout", "strength"] + t.template.exercises.map(\.name)
        return CSSearchableItem(
            uniqueIdentifier: Route.workout(id: t.id).url.absoluteString, domainIdentifier: workoutsDomain, attributeSet: a)
    }

    private static func item(activity r: ActivityRow) -> CSSearchableItem {
        let a = CSSearchableItemAttributeSet(contentType: .content)
        let sport = Format.sportLabel[r.sport.rawValue] ?? "Workout"
        a.title = r.name.isEmpty ? sport : r.name
        a.contentDescription = [sport, Format.day(r.startAt), Format.duration(r.elapsedS)].joined(separator: " · ")
        a.contentCreationDate = Date(timeIntervalSince1970: Double(r.startAt) / 1000)
        a.keywords = [sport]
        let route: Route = if let sid = r.sessionID { .summary(id: sid) } else { .activity(id: r.id) }
        return CSSearchableItem(uniqueIdentifier: route.url.absoluteString, domainIdentifier: activitiesDomain, attributeSet: a)
    }
}
