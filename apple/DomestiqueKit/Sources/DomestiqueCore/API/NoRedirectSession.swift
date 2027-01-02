import Foundation

/// A URLSession that never follows redirects. Outpost answers an
/// unauthenticated request with a redirect to an HTML sign-in page; with
/// redirects off, that shows up as a 3xx instead of a 200 full of HTML. It
/// also lets OAuth's start read the provider's address from the 302.
public enum NoRedirectSession {
    public static let shared: URLSession = make()

    /// A no-redirect session on `configuration`: ephemeral by default, so no
    /// cookie jar or cache outlives the app.
    public static func make(configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
        URLSession(configuration: configuration, delegate: Refuser(), delegateQueue: nil)
    }

    private final class Refuser: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
