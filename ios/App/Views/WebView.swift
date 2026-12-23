import SwiftUI
import UIKit
import WebKit

/// The PWA in a web view. Shares the default website data store, so the
/// Outpost sign-in sticks. No token is ever injected.
///
/// When the server is an app-bound host (`AppBound`), the view keeps to
/// app-bound hosts. That is what lets WebKit run the PWA's service worker,
/// so the PWA opens offline, and keeps the user script working. A
/// configuration is fixed once made, so give each server its own view
/// (`.id`).
struct WebView: UIViewRepresentable {
    let url: URL
    /// Bumped to force a reload of the same URL.
    var reloadToken = 0
    /// Called with the failure when a page fails to load, nil when one loads.
    var onFailure: (WebFailure?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.applicationNameForUserAgent = "Domestique-iOS"
        let bound = AppBound.contains(url)
        config.limitsNavigationsToAppBoundDomains = bound
        // Tells the PWA it is inside the app, so its headers leave room for
        // the band plate (web/src/styles/base.css). Once the app has any
        // app-bound hosts, WebKit runs user scripts only on them.
        if bound || AppBound.hosts.isEmpty {
            config.userContentController.addUserScript(WKUserScript(
                source: "document.documentElement.dataset.shell = \"ios\";",
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
        }
        let view = WKWebView(frame: .zero, configuration: config)
        view.scrollView.contentInsetAdjustmentBehavior = .never
        // The PWA is built for standalone: a swipe back could leave a live
        // session, and a pull to refresh could reload one.
        view.allowsBackForwardNavigationGestures = false
        view.isOpaque = false
        view.backgroundColor = UIColor(Color.bg)
        view.scrollView.backgroundColor = UIColor(Color.bg)
        #if DEBUG
        view.isInspectable = true
        #endif
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        context.coordinator.parent = self
        context.coordinator.bound = bound
        context.coordinator.load(url, in: view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.loaded != url || c.reloadToken != reloadToken {
            c.reloadToken = reloadToken
            c.load(url, in: view)
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        var parent: WebView?
        var loaded: URL?
        var reloadToken = 0
        /// The view keeps to app-bound hosts.
        var bound = false
        /// Where each running download is writing.
        private var destinations: [ObjectIdentifier: URL] = [:]
        private weak var webView: WKWebView?

        func load(_ url: URL, in view: WKWebView) {
            loaded = url
            webView = view
            view.load(URLRequest(url: url))
        }

        // MARK: Load state

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent?.onFailure(nil)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let e = error as NSError
            // A cancelled load, or one a download or a policy decision took
            // over, isn't a failure.
            if e.domain == NSURLErrorDomain, e.code == NSURLErrorCancelled { return }
            if e.domain == "WebKitErrorDomain", e.code == 102 { return }
            if e.domain == WKError.errorDomain, e.code == WKError.Code.navigationAppBoundDomain.rawValue {
                let url = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL
                parent?.onFailure(.blocked(host: url?.host() ?? "another host"))
                return
            }
            parent?.onFailure(.unreachable)
        }

        // MARK: Where links go

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            if navigationAction.shouldPerformDownload { return .download }
            guard let url = navigationAction.request.url else { return .cancel }
            let scheme = url.scheme?.lowercased() ?? ""
            switch scheme {
            case "about", "blob", "data":
                return .allow
            case "http", "https":
                if url.host()?.lowercased() == loaded?.host()?.lowercased() { return .allow }
                // Another host. A redirect (the Outpost sign-in) or a frame
                // stays in the app; a link the user tapped goes to Safari.
                let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
                if mainFrame, navigationAction.navigationType == .linkActivated {
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    return .cancel
                }
                // Kept to app-bound hosts, WebKit would fail this anyway:
                // say which host, so it can be added.
                if bound, mainFrame, !AppBound.contains(url) {
                    parent?.onFailure(.blocked(host: url.host() ?? "another host"))
                    return .cancel
                }
                return .allow
            default:
                // mailto:, tel:, and the like.
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                return .cancel
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if let http = navigationResponse.response as? HTTPURLResponse,
               http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true {
                return .download
            }
            return navigationResponse.canShowMIMEType ? .allow : .download
        }

        /// Links that want a new window open in Safari.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url,
               ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
            return nil
        }

        // MARK: Downloads (the export menu's `<a download>`)

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        func download(
            _ download: WKDownload,
            decideDestinationUsing response: URLResponse,
            suggestedFilename: String,
            completionHandler: @escaping @MainActor @Sendable (URL?) -> Void
        ) {
            let name = (suggestedFilename as NSString).lastPathComponent
            let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                completionHandler(nil)
                return
            }
            let file = dir.appending(path: name.isEmpty ? "download" : name)
            destinations[ObjectIdentifier(download)] = file
            completionHandler(file)
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let file = destinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
            share(file)
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            if let file = destinations.removeValue(forKey: ObjectIdentifier(download)) {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            }
        }

        /// The share sheet, so the file can go to Files, Mail or anywhere.
        private func share(_ file: URL) {
            guard var top = webView?.window?.rootViewController else { return }
            while let next = top.presentedViewController { top = next }
            let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            sheet.completionWithItemsHandler = { _, _, _, _ in
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            }
            sheet.popoverPresentationController?.sourceView = webView
            if let webView {
                sheet.popoverPresentationController?.sourceRect = CGRect(x: webView.bounds.midX, y: webView.bounds.midY, width: 0, height: 0)
            }
            top.present(sheet, animated: true)
        }
    }
}
