import Foundation

/// A URLSession that never follows redirects. Outpost answers an
/// unauthenticated request with a redirect to an HTML sign-in page; with
/// redirects off, that shows up as a 3xx instead of a 200 full of HTML.
enum NoRedirectSession {
    static let shared: URLSession = {
        URLSession(configuration: .ephemeral, delegate: Refuser(), delegateQueue: nil)
    }()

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
