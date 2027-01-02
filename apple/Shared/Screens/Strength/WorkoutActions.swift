import DomestiqueCore
import Foundation
import SwiftUI

/// What the workout list, the editor and the log screen share: starting a
/// workout (through `SessionModel.begin`), deleting one, and the words for a failed write.
@MainActor
enum WorkoutActions {
    /// Starts `t` now with today's prescription (progression from history,
    /// held or trimmed by recovery), as Today does for the planned one. With
    /// no answer in 4 s: today's cached plan if it's this workout, else the
    /// workout as saved. The session is on the device before this returns.
    static func start(_ t: Template, app: AppModel) async throws -> LocalSession {
        let date = localDate()
        var plan = await prescribed(t.id, date: date, api: app.api) ?? t
        if plan.id != t.id { plan = t }
        if plan == t, let today = try? await app.store.cachedToday(date: date)?.value.plan, today.id == t.id {
            plan = today
        }
        let id = try await SessionModel.begin(plan, app: app)
        guard let s = try await app.store.session(id: id) else { throw StartError.notKept }
        return s
    }

    /// The session was saved but couldn't be read back.
    enum StartError: Error { case notKept }

    /// The server's prescription for today, or nil if it doesn't answer in 4 s.
    private static func prescribed(_ id: String, date: String, api: APIClient) async -> Template? {
        await withTaskGroup(of: Template?.self) { g in
            g.addTask { try? await api.prescribed(templateID: id, date: date).plan }
            g.addTask {
                try? await Task.sleep(for: .seconds(4))
                return nil
            }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
    }

    /// Deletes a workout. The reason, when the server refuses because it's
    /// planned for today or later and `clearPlans` wasn't given.
    static func delete(_ id: String, clearPlans: Bool, api: APIClient) async throws -> String? {
        do {
            try await api.deleteTemplate(id: id, date: localDate(), clearPlans: clearPlans)
            return nil
        } catch APIError.http(409, let message, _) {
            return Templates.plannedText(message)
        }
    }

    /// A write that failed, in the editor's words.
    static func failText(_ error: any Error) -> String {
        switch error as? APIError {
        case .offline: "Couldn't reach the server. Your edits are still here; try again when you're connected."
        case .auth, .notConfigured: "Your Outpost sign-in has expired. Sign in again, then save."
        case .http(_, let message, _): message
        default: "Something went wrong."
        }
    }

    /// Today's plan didn't change, in words.
    static func planFailText(_ error: any Error) -> String {
        switch error as? APIError {
        case .offline: "Couldn't reach the server. Today's plan hasn't changed."
        case .auth, .notConfigured: "Your Outpost sign-in has expired. Sign in again in Settings."
        default: failText(error)
        }
    }

    /// "Last done today", "Last done Tue 3 Nov", "Not done yet".
    static func lastDoneText(_ at: Int64?) -> String {
        guard let at, at > 0 else { return "Not done yet" }
        let d = Format.relDay(at)
        return "Last done \(d == "Today" || d == "Yesterday" ? d.lowercased() : d)"
    }

    /// Says `message` to VoiceOver: the PWA's live region.
    static func say(_ message: String?) {
        guard let message, !message.isEmpty else { return }
        AccessibilityNotification.Announcement(message).post()
    }
}

/// A line the editor leaves for the list ("Deleted Push."), the PWA's
/// sessionStorage flash.
@MainActor
enum WorkoutsFlash {
    static var message: String?

    static func take() -> String? {
        defer { message = nil }
        return message
    }
}

/// A workout to copy into a new one, in a sheet.
struct DuplicateRequest: Identifiable, Hashable {
    let id: String
}

