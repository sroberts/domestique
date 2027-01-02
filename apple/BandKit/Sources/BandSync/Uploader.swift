import BandKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where uploads go: Domestique's address through Outpost (with any path
/// prefix) and a personal access token.
public struct UploadConfig: Sendable, Equatable {
    public var server: URL
    public var token: String

    public init(server: URL, token: String) {
        self.server = server
        self.token = token
    }

    /// `POST /v1/band/frames` under the server's address.
    public var endpoint: URL { server.appending(path: "v1/band/frames") }
}

/// Sends one request. URLSession in the app, a fake in tests.
public protocol Transport: Sendable {
    func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: Transport {
    public let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    public func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (d, resp) = try await session.data(for: r)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (d, http)
    }
}

/// Why a run stopped early.
public enum UploadFailure: Error, Sendable, Equatable {
    /// No server or token yet; nothing was sent.
    case notConfigured
    /// Anything but 200.
    case status(Int)
    /// The request never got an answer.
    case network(String)
    /// A 200 that isn't an upload tally: Outpost's sign-in page, say, after a
    /// redirect for a missing or stale token.
    case badBody
    /// The upload was accepted but the batch couldn't be moved to sent/. It
    /// goes again next run, which is harmless.
    case store(String)

    /// Outpost refused the token: a 401, or a redirect on its way to the
    /// sign-in page (the app's transport doesn't follow them). Sending again
    /// with the same token gets the same answer.
    public var isAuth: Bool {
        if case let .status(code) = self { return code == 401 || (300..<400).contains(code) }
        return false
    }
}

/// What one run did.
public struct UploadReport: Sendable, Equatable {
    /// Batches confirmed and moved to sent/.
    public var batches = 0
    /// Bodies the server accepted.
    public var bodies = 0
    /// The server's tallies, added up.
    public var result = UploadResult()
    /// Why it stopped early, or nil if everything pending went.
    public var failure: UploadFailure?
    /// Pending files that don't read back. Left in place.
    public var corrupt: [BatchID] = []
    /// Sent batches deleted for being older than 7 days.
    public var pruned = 0

    public init() {}
}

/// Uploads what's pending, oldest first, and marks each batch only once
/// Domestique has confirmed it.
///
/// Runs never overlap. A call while one is running waits for exactly one
/// follow-up run, shared by every call that arrives meanwhile, so frames
/// saved mid-run go out without anything being sent twice in a run.
public actor Uploader {
    let store: FrameStore
    let config: @Sendable () -> UploadConfig?
    let transport: any Transport
    let now: @Sendable () -> Date
    private var running: Task<UploadReport, Never>?
    private var queued: Task<UploadReport, Never>?
    /// The server and token Outpost last refused, and how. Nothing is sent
    /// while they stay the same; what's pending waits on the phone.
    private var refused: (config: UploadConfig, failure: UploadFailure)?

    public init(store: FrameStore, config: @escaping @Sendable () -> UploadConfig?,
                transport: any Transport = URLSessionTransport(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.config = config
        self.transport = transport
        self.now = now
    }

    public func run() async -> UploadReport {
        if let queued { return await queued.value }
        if let prev = running {
            let t = Task {
                _ = await prev.value
                promote()
                let r = await pass()
                running = nil
                return r
            }
            queued = t
            return await t.value
        }
        let t = Task {
            let r = await pass()
            running = nil
            return r
        }
        running = t
        return await t.value
    }

    private func promote() {
        running = queued
        queued = nil
    }

    private func pass() async -> UploadReport {
        var report = UploadReport()
        await upload(&report)
        report.pruned = store.prune(now: now())
        return report
    }

    private func upload(_ report: inout UploadReport) async {
        let (batches, corrupt) = store.loadPending()
        report.corrupt = corrupt
        guard let cfg = config() else {
            report.failure = .notConfigured
            return
        }
        if let refused, refused.config == cfg {
            report.failure = refused.failure
            return
        }
        refused = nil
        for req in UploadPlan.make(batches) {
            var r = URLRequest(url: cfg.endpoint)
            r.httpMethod = "POST"
            r.setValue("Bearer \(cfg.token)", forHTTPHeaderField: "Authorization")
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONEncoder().encode(req.body)
            let data: Data, resp: HTTPURLResponse
            do { (data, resp) = try await transport.send(r) } catch {
                report.failure = .network(error.localizedDescription)
                return
            }
            guard resp.statusCode == 200 else {
                let failure = UploadFailure.status(resp.statusCode)
                if failure.isAuth { refused = (cfg, failure) }
                report.failure = failure
                return
            }
            guard let res = try? JSONDecoder().decode(UploadResult.self, from: data) else {
                report.failure = .badBody
                return
            }
            report.bodies += 1
            report.result = report.result + res
            for id in req.completes {
                do { try store.markUploaded(id, at: now()) } catch {
                    report.failure = .store(error.localizedDescription)
                    return
                }
                report.batches += 1
            }
        }
    }
}
