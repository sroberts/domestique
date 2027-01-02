import DomestiqueCore
import DomestiqueDesign
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Import: activity files and Strava archives. Files import at
/// once; an archive becomes a background job, polled every 2 s while it runs.
struct ImportSection: View {
    let model: SettingsModel
    @Environment(AppModel.self) private var app

    @State private var choosing = false
    @State private var uploading = false
    @State private var status: SettingsStatus?
    /// Bumped to start polling the jobs again.
    @State private var pollRun = 0

    private static var command: Text { Text(verbatim: "domestique import ~/Downloads/export_*.zip").font(.monoSmall) }
    private static var watchDirs: Text { Text(verbatim: "DOMESTIQUE_WATCH_DIRS").font(.monoSmall) }

    /// What the server reads: FIT (also gzipped), GPX, TCX, and Strava's zip.
    static let types: [UTType] = ["fit", "gpx", "tcx"].compactMap { UTType(filenameExtension: $0) } + [.gzip, .zip]

    var body: some View {
        Section {
            Button {
                choosing = true
            } label: {
                HStack {
                    Label(uploading ? "Uploading…" : "Choose files", systemImage: "square.and.arrow.down")
                    if uploading { Spacer(); ProgressView().controlSize(.small) }
                }
            }
            .disabled(uploading)
            .fileImporter(isPresented: $choosing, allowedContentTypes: Self.types, allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls) where !urls.isEmpty: Task { await upload(urls) }
                case .success: break
                case .failure(let e): status = .failed("Couldn't open the files: \(e.localizedDescription)")
                }
            }
            ForEach(model.jobs) { job in
                JobRow(job: job)
            }
        } header: {
            Text("Import")
        } footer: {
            VStack(alignment: .leading, spacing: Space.s2) {
                StatusLine(status: status)
                SettingsNote("FIT, GPX or TCX files, or your whole Strava archive (the zip from Strava's \"Download your account\"). Duplicates are recognised and merged, so importing twice is harmless.")
                SettingsNote(Text("Large archives import faster on the server itself: \(Self.command). Folders of FIT files (Wahoo's Dropbox folder, Zwift's Activities folder) are watched when listed in \(Self.watchDirs)."))
            }
        }
        .settingsRows()
        .task(id: pollRun) { await poll() }
    }

    /// Reads the jobs every 2 s until none is running.
    private func poll() async {
        while !Task.isCancelled {
            guard await model.loadJobs(app) else { return }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func upload(_ urls: [URL]) async {
        uploading = true
        status = nil
        // Files from the picker are only readable while this lasts.
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer {
            scoped.forEach { $0.stopAccessingSecurityScopedResource() }
            uploading = false
        }
        do {
            let r = try await app.api.upload(files: urls).results
            status = Self.summary(r)
            pollRun += 1
        } catch {
            status = .failed(SettingsText.failure(error, verb: "upload"))
        }
    }

    /// "2 imported · 1 already here · Strava archive importing in the background".
    static func summary(_ r: [UploadResult]) -> SettingsStatus {
        let bad = r.filter { $0.error != nil }
        let fresh = r.filter { $0.result.map { !$0.duplicate } ?? false }.count
        let dupes = r.filter { $0.result?.duplicate == true }.count
        let zips = r.filter { $0.result == nil && $0.error == nil }.count
        let parts = [
            fresh > 0 ? "\(fresh) imported" : "",
            dupes > 0 ? "\(dupes) already here" : "",
            zips > 0 ? "Strava archive importing in the background" : "",
            bad.isEmpty ? "" : "\(bad.count) couldn't be read (\(bad.map(\.file).joined(separator: ", ")))",
        ].filter { !$0.isEmpty }
        return SettingsStatus(ok: bad.isEmpty, text: parts.isEmpty ? "Nothing to import." : parts.joined(separator: " · "))
    }
}

/// One background import and how far it has got.
private struct JobRow: View {
    let job: ImportJob

    var body: some View {
        let p = job.progress
        VStack(alignment: .leading, spacing: Space.s2) {
            Text("\(Text(verbatim: job.name).font(.smallStrong)) · \(state)")
                .font(.smallText)
                .foregroundStyle(.ink)
            if p.total > 0 {
                ProgressView(value: Double(p.done), total: Double(p.total))
                    .tint(.ink)
                    .accessibilityLabel("Imported")
                    .accessibilityValue("\(p.done) of \(p.total)")
                Text("\(p.done) of \(p.total) · \(p.imported) new · \(p.merged) merged · \(p.duplicates) already here\(p.failed > 0 ? " · \(p.failed) unreadable" : "")")
                    .font(.monoSmall)
                    .foregroundStyle(.inkMuted)
            }
            if let err = job.error, !err.isEmpty {
                Text(verbatim: err).font(.monoSmall).foregroundStyle(.dangerInk)
            }
        }
        .padding(.vertical, Space.s1)
    }

    private var state: String {
        switch job.state {
        case .running: "importing"
        case .done: "done"
        case .failed: "failed"
        case .unknown(let s): s
        }
    }
}
