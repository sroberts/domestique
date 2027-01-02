import CoreSpotlight
import DomestiqueCore
import Observation
import SwiftUI

/// Where an intent or a notification tap leaves the screen it opens, for
/// whichever window is up to take. Both can arrive before any window is:
/// the first `MainTabs` to appear (or the one in front) takes it.
@MainActor @Observable
final class DeepLinkInbox {
    static let shared = DeepLinkInbox()

    private(set) var pending: Route?
    /// Bumped on every send, so the same screen twice still opens twice.
    private(set) var serial = 0

    func send(_ route: Route) {
        pending = route
        serial += 1
    }

    func take() -> Route? {
        defer { pending = nil }
        return pending
    }
}

/// Opens what lands in the inbox, and the Spotlight results the app indexed
/// (their identifiers are `domestique://` links).
private struct ReceivesDeepLinks: ViewModifier {
    let nav: Navigator

    func body(content: Content) -> some View {
        content
            .onChange(of: DeepLinkInbox.shared.serial, initial: true) {
                if let r = DeepLinkInbox.shared.take() { nav.open(r) }
            }
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                guard let s = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String, let url = URL(string: s)
                else { return }
                nav.open(url: url)
            }
    }
}

extension View {
    /// On each window's `MainTabs`, with that window's navigator.
    func receivesDeepLinks(_ nav: Navigator) -> some View {
        modifier(ReceivesDeepLinks(nav: nav))
    }
}
