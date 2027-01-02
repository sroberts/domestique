import AuthenticationServices
import DomestiqueCore
import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Connecting Whoop or Wahoo: the provider's sign-in in a system web
/// session, which shares Safari's cookies so the gateway already knows
/// this browser. The provider sends the browser back to the server, never
/// to the app, so the callback scheme never fires: Settings polls
/// /v1/connections and closes the session once the provider shows connected.
@MainActor
final class ProviderSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// Opens `url`. `ended` runs once, when the person closes the session
    /// or `finish()` does.
    func start(_ url: URL, ended: @escaping @MainActor () -> Void) -> Bool {
        cancel()
        let s = ASWebAuthenticationSession(url: url, callback: .customScheme("domestique")) { _, _ in
            Task { @MainActor in ended() }
        }
        s.presentationContextProvider = self
        s.prefersEphemeralWebBrowserSession = false
        session = s
        return s.start()
    }

    /// Closes the session, if it's still up.
    func cancel() {
        session?.cancel()
        session = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            #if canImport(UIKit)
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
            #else
            return NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
            #endif
        }
    }
}
