import BandKit
import Foundation

/// The phone's copy of what it drained, as plain files under `root`: tmp/
/// while writing, pending/ until Domestique confirms, sent/ for 7 days after.
/// Each batch is one immutable file, so the store needs no locks and is safe
/// to use from anywhere.
public struct FrameStore: Sendable {
    public let root: URL

    public init(root: URL) { self.root = root }

    var tmp: URL { root.appending(path: "tmp", directoryHint: .isDirectory) }
    var pendingDir: URL { root.appending(path: "pending", directoryHint: .isDirectory) }
    var sentDir: URL { root.appending(path: "sent", directoryHint: .isDirectory) }

    /// Writes a batch and returns once it's on disk: written to tmp/, synced,
    /// then renamed into pending/. Only then may the band be acknowledged.
    /// An empty batch writes nothing and returns nil.
    @discardableResult
    public func save(gen: Gen, device: String, frames: [Data], now: Date) throws -> BatchID? {
        guard !frames.isEmpty else { return nil }
        try prepare()
        let id = BatchID(savedAt: now)
        let t = tmp.appending(path: id.name)
        guard FileManager.default.createFile(atPath: t.path, contents: nil, attributes: Self.protection) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: t.path])
        }
        let h = try FileHandle(forWritingTo: t)
        do {
            try h.write(contentsOf: BatchFile.encode(gen: gen, device: device, frames: frames))
            try h.synchronize()
            try h.close()
        } catch {
            try? h.close()
            throw error
        }
        try FileManager.default.moveItem(at: t, to: pendingDir.appending(path: id.name))
        Self.sync(pendingDir)
        return id
    }

    /// Batches waiting to upload, oldest first. Leftovers in tmp/ are ignored.
    public func pending() -> [BatchID] { ids(in: pendingDir).sorted() }

    public func read(_ id: BatchID) throws -> Batch {
        let d = try Data(contentsOf: pendingDir.appending(path: id.name))
        guard let (gen, device, frames) = BatchFile.decode(d) else { throw StoreError.corrupt(id) }
        return Batch(id: id, gen: gen, device: device, frames: frames)
    }

    /// Every pending batch that reads back, oldest first, and those that
    /// don't. Unreadable files stay where they are, for a person to look at.
    public func loadPending() -> (batches: [Batch], corrupt: [BatchID]) {
        var batches: [Batch] = []
        var corrupt: [BatchID] = []
        for id in pending() {
            if let b = try? read(id) { batches.append(b) } else { corrupt.append(id) }
        }
        return (batches, corrupt)
    }

    /// Moves a confirmed batch into sent/ as `<uploadedAtMillis>_<name>`.
    public func markUploaded(_ id: BatchID, at: Date) throws {
        try prepare()
        try FileManager.default.moveItem(at: pendingDir.appending(path: id.name),
                                         to: sentDir.appending(path: "\(millis(at))_\(id.name)"))
    }

    /// Deletes sent batches uploaded more than `keep` ago, and returns how
    /// many. Never touches pending/.
    @discardableResult
    public func prune(now: Date, keep: TimeInterval = 7 * 86400) -> Int {
        let cutoff = millis(now.addingTimeInterval(-keep))
        var n = 0
        for name in names(in: sentDir) {
            guard let us = name.firstIndex(of: "_"), let at = Int64(name[..<us]), at < cutoff else { continue }
            if (try? FileManager.default.removeItem(at: sentDir.appending(path: name))) != nil { n += 1 }
        }
        return n
    }

    public struct Counts: Sendable, Equatable {
        public var pending: Int
        public var sent: Int
    }

    public func counts() -> Counts { Counts(pending: pending().count, sent: names(in: sentDir).filter { $0.hasSuffix(".batch") }.count) }

    private func prepare() throws {
        for dir in [tmp, pendingDir, sentDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: Self.protection)
        }
    }

    private func names(in dir: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    }

    private func ids(in dir: URL) -> [BatchID] { names(in: dir).compactMap(BatchID.init(name:)) }

    /// Readable once the phone has been unlocked after a restart, so a band
    /// that wakes the app in the night can still be saved.
    private static var protection: [FileAttributeKey: Any]? {
        #if os(iOS)
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        #else
        nil
        #endif
    }

    /// Syncs a folder, so the rename into it survives a power cut too.
    private static func sync(_ dir: URL) {
        guard let h = try? FileHandle(forReadingFrom: dir) else { return }
        try? h.synchronize()
        try? h.close()
    }
}

public enum StoreError: Error, Equatable {
    case corrupt(BatchID)
}
