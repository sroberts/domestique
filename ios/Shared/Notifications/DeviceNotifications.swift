import DomestiqueCore
import Foundation
@preconcurrency import UserNotifications

/// This device's own notifications: rest over, bedtime and the day's call,
/// scheduled here rather than pushed, so they work with no connection. The
/// server's nudges reach browsers through Outpost and are separate.
/// Tapping one opens its screen through `DeepLinkInbox`.
@MainActor
final class DeviceNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = DeviceNotifications()

    enum Category: String {
        case rest, bedtime, call
    }

    /// userInfo keys: the screen a tap opens, and the one the action opens.
    nonisolated static let routeKey = "route"
    nonisolated static let actionRouteKey = "action_route"
    nonisolated static let openAction = "open"

    private var center: UNUserNotificationCenter { .current() }

    /// Before launch returns, so a tap that launched the app is handled.
    func start() {
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Category.rest.rawValue,
                actions: [UNNotificationAction(identifier: Self.openAction, title: "Open workout", options: [.foreground])],
                intentIdentifiers: []),
            UNNotificationCategory(
                identifier: Category.bedtime.rawValue,
                actions: [UNNotificationAction(identifier: Self.openAction, title: "Open Sleep", options: [.foreground])],
                intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.call.rawValue, actions: [], intentIdentifiers: []),
        ])
    }

    // MARK: - Permission

    func status() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// Asks the system, the first time a notification is turned on.
    func request() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    private func allowed() async -> Bool {
        switch await status() {
        case .authorized, .provisional: true
        default: false
        }
    }

    // MARK: - Sending

    /// Schedules `id` for `at` (now if nil), replacing any with that id.
    nonisolated static func post(
        id: String, category: Category, title: String, body: String, route: Route, actionRoute: Route? = nil, at: Date?
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category.rawValue
        content.threadIdentifier = category.rawValue
        content.userInfo = [routeKey: route.url.absoluteString, actionRouteKey: (actionRoute ?? route).url.absoluteString]
        let trigger = at.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false) }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// Takes back `id`, waiting or already on screen.
    nonisolated static func cancel(_ id: String) {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: [id])
        c.removeDeliveredNotifications(withIdentifiers: [id])
    }

    /// Takes back every waiting one whose id starts with `prefix`.
    nonisolated static func cancelPending(prefix: String) async {
        let c = UNUserNotificationCenter.current()
        let ids = await c.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        if !ids.isEmpty { c.removePendingNotificationRequests(withIdentifiers: ids) }
    }

    // MARK: - From Today

    /// Today loaded fresh: send the day's call if it's just been made, and
    /// set tonight's bedtime.
    func todayLoaded(_ today: Today, app: AppModel) async {
        guard await allowed() else { return }
        let now = Date()
        if DevicePrefs.isOn(.call), DeviceNotices.callDue(today, now: now, lastSent: DevicePrefs.callSent) {
            DevicePrefs.callSent = today.date
            let text = DeviceNotices.callText(today)
            await Self.post(
                id: DeviceNotices.callID(today.date), category: .call, title: text.title, body: text.body, route: .today, at: nil)
        }
        await scheduleBedtime(app, now: now)
    }

    /// Tonight's bedtime notice, from /v1/bedtime (or its last copy), or
    /// none when it's off or Bed by has passed.
    func scheduleBedtime(_ app: AppModel, now: Date = Date()) async {
        guard DevicePrefs.isOn(.bedtime) else {
            await Self.cancelPending(prefix: "bedtime.")
            return
        }
        guard await allowed() else { return }
        let evening = DeviceNotices.evening(now)
        guard let b = await app.load(Endpoints.bedtime(date: evening)).data ?? nil,
              let at = DeviceNotices.bedtimeAt(b, now: now)
        else { return }
        let text = DeviceNotices.bedtimeText(b)
        await Self.post(
            id: DeviceNotices.bedtimeID(b.date), category: .bedtime, title: text.title, body: text.body, route: .today,
            actionRoute: .sleep, at: at)
    }

    /// A Settings toggle changed: take back what's off, set up what's on.
    func prefChanged(_ kind: DevicePrefs.Kind, app: AppModel) async {
        switch kind {
        case .rest:
            // The live session schedules its own on the next step.
            if !DevicePrefs.isOn(.rest) { await Self.cancelPending(prefix: "rest.") }
        case .bedtime:
            await scheduleBedtime(app)
        case .call:
            break
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// With the app in front, the screen already says rest is over and
    /// shows the call; only bedtime still shows.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        notification.request.content.categoryIdentifier == Category.bedtime.rawValue ? [.banner, .list, .sound] : []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let key = response.actionIdentifier == Self.openAction ? Self.actionRouteKey : Self.routeKey
        guard let s = info[key] as? String, let url = URL(string: s), let route = Route(url: url) else { return }
        await MainActor.run { DeepLinkInbox.shared.send(route) }
    }
}

/// Schedules the rest-over notice as the live session moves, and takes it
/// back when the next set starts or the session ends.
actor RestNotifier: SessionObserver {
    private var tracker = DeviceNotices.RestTracker()

    func update(_ s: SessionLiveState) async {
        var state = s
        // Off in Settings: treated as lifting, so anything waiting goes.
        if !DevicePrefs.isOn(.rest) { state.phase = .working }
        guard let plan = tracker.next(state, now: Date()) else { return }
        switch plan {
        case .schedule(let id, let at, let title, let body):
            await DeviceNotifications.post(
                id: id, category: .rest, title: title, body: body, route: .session(id: s.sessionID), at: at)
        case .cancel(let id):
            DeviceNotifications.cancel(id)
        }
    }

    func ended(_ id: String) async {
        tracker.reset()
        DeviceNotifications.cancel(DeviceNotices.restID(id))
    }
}
