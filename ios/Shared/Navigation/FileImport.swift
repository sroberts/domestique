import DomestiqueCore
import DomestiqueDesign
import SwiftUI
import UniformTypeIdentifiers

/// A window takes activity files: File › Import… opens the picker, and FIT,
/// GPX, TCX or a Strava zip dropped anywhere on it uploads the same way as
/// Settings › Import, with the same summary.
struct FileImportTarget: ViewModifier {
    @Bindable var nav: Navigator
    @Environment(AppModel.self) private var app
    @State private var targeted = false
    @State private var uploading = false
    @State private var result: SettingsStatus?

    func body(content: Content) -> some View {
        content
            // On a child of its own, so it doesn't clash with Settings' picker.
            .background {
                Color.clear.fileImporter(
                    isPresented: $nav.importRequested,
                    allowedContentTypes: ImportSection.types,
                    allowsMultipleSelection: true
                ) { r in
                    switch r {
                    case .success(let urls) where !urls.isEmpty: Task { await upload(urls) }
                    case .success: break
                    case .failure(let e): result = .failed("Couldn't open the files: \(e.localizedDescription)")
                    }
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(Self.importable)
                guard !files.isEmpty, !uploading else { return false }
                Task { await upload(files) }
                return true
            } isTargeted: { targeted = $0 }
            .overlay {
                if targeted { DropHint() }
            }
            .overlay(alignment: .bottom) {
                if uploading { UploadingLine() }
            }
            .alert(
                result?.ok == true ? "Imported" : "Couldn't import everything",
                isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } }),
                presenting: result
            ) { _ in
                Button("OK") { result = nil }
            } message: { r in
                Text(verbatim: r.text)
            }
    }

    /// What the server reads, by name: Finder drops anything.
    static func importable(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return ["fit", "gpx", "tcx", "zip", "gz"].contains(url.pathExtension.lowercased())
    }

    private func upload(_ urls: [URL]) async {
        uploading = true
        // Picked and dropped files are only readable while this lasts.
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer {
            scoped.forEach { $0.stopAccessingSecurityScopedResource() }
            uploading = false
        }
        do {
            result = ImportSection.summary(try await app.api.upload(files: urls).results)
        } catch {
            result = .failed(SettingsText.failure(error, verb: "upload"))
        }
    }
}

/// Over the window while files are dragged across it.
private struct DropHint: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.bg.opacity(0.85))
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(.ink, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .padding(Space.s4)
            VStack(spacing: Space.s2) {
                Image(systemName: "square.and.arrow.down").font(.title)
                Text("Drop to import").font(.smallStrong)
                Text("FIT, GPX or TCX files, or a Strava archive").font(.smallText).foregroundStyle(.inkMuted)
            }
            .foregroundStyle(.ink)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// While an import is on its way to the server.
private struct UploadingLine: View {
    var body: some View {
        HStack(spacing: Space.s2) {
            ProgressView().controlSize(.small)
            Text("Uploading…").font(.smallText)
        }
        .foregroundStyle(.ink)
        .padding(.horizontal, Space.s3)
        .padding(.vertical, Space.s2)
        .background(.surfaceRaised, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.line))
        .padding(.bottom, Space.s4)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Takes File › Import… and dropped activity files for this window.
    func fileImportTarget(_ nav: Navigator) -> some View {
        modifier(FileImportTarget(nav: nav))
    }
}
