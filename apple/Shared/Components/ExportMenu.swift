import DomestiqueCore
import DomestiqueDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Export for an activity or a session (ExportMenu.svelte): a menu of the
/// files on offer, from `ExportItems`. The server builds a file on request,
/// so a choice downloads it first, then hands it on the platform's way: the
/// share sheet on iPhone and iPad (Save to Files, AirDrop, Mail), a save
/// panel on the Mac. Nothing shows when there's nothing to export.
///
/// Unstyled, so a toolbar draws it as its own item; in content, give it
/// `.menuStyle(.button)` and `.buttonStyle(.quiet)`.
struct ExportMenu: View {
    private let items: [ExportItem]
    private let api: APIClient

    @State private var downloading: ExportItem?
    @State private var task: Task<Void, Never>?
    @State private var problem: String?
    #if os(iOS)
    @State private var shared: SharedFile?
    /// The file the share sheet had, removed once the sheet has gone.
    @State private var sharedFile: URL?
    #endif

    init(_ items: [ExportItem], api: APIClient) {
        self.items = items
        self.api = api
    }

    var body: some View {
        if !items.isEmpty {
            menu
                .disabled(downloading != nil)
                .alert("Couldn't export", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(problem ?? "")
                }
                #if os(iOS)
                .sheet(item: $shared, onDismiss: discardShared) { file in
                    ShareSheet(file: file.url) { shared = nil }
                        .presentationDetents([.medium, .large])
                        .ignoresSafeArea()
                }
                #endif
                .onDisappear { task?.cancel() }
        }
    }

    private var menu: some View {
        Menu {
            ForEach(items, id: \.href) { item in
                Button {
                    export(item)
                } label: {
                    // Title and subtitle: the menu shows the hint under the name.
                    Text(Self.title(item.label))
                    Text(item.hint)
                }
                .accessibilityLabel("\(item.label), \(item.hint)")
            }
        } label: {
            if downloading != nil {
                Label {
                    Text("Exporting…")
                } icon: {
                    ProgressView().controlSize(.small)
                }
            } else {
                Label("Export", systemImage: "square.and.arrow.up")
            }
        }
        .help("Export")
    }

    /// The Mac's items open a save panel, so they end in an ellipsis.
    private static func title(_ label: String) -> String {
        #if os(macOS)
        "\(label)…"
        #else
        label
        #endif
    }

    private func export(_ item: ExportItem) {
        downloading = item
        task = Task {
            defer { downloading = nil }
            do {
                let file = try await api.download(item.href)
                try Task.checkCancellation()
                await hand(file)
            } catch is CancellationError {
                // Left the screen mid-download.
            } catch {
                problem = Self.message(error)
            }
        }
    }

    /// Passes the downloaded file to the platform's sharing or saving.
    private func hand(_ file: URL) async {
        #if os(iOS)
        sharedFile = file
        shared = SharedFile(url: file)
        #elseif os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.lastPathComponent
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let answer: NSApplication.ModalResponse
        if let window = NSApp.keyWindow {
            answer = await panel.beginSheetModal(for: window)
        } else {
            answer = await panel.begin()
        }
        defer { Self.discard(file) }
        guard answer == .OK, let dest = panel.url else { return }
        do {
            // The panel has already asked about replacing a file of that name.
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: file, to: dest)
        } catch {
            problem = "Couldn't save \(dest.lastPathComponent): \(error.localizedDescription)"
        }
        #endif
    }

    #if os(iOS)
    private func discardShared() {
        if let sharedFile { Self.discard(sharedFile) }
        sharedFile = nil
    }
    #endif

    /// The download's own folder goes with it.
    private static func discard(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private static func message(_ error: any Error) -> String {
        switch error as? APIError {
        case .offline: "No connection to the server. Try again when it's reachable."
        case .auth: "The server wants a sign-in. Check the token in Settings."
        case .notConfigured: "No server set. Add one in Settings."
        case .some(let e): e.localizedDescription
        case nil: error.localizedDescription
        }
    }
}

#if os(iOS)
/// A downloaded file waiting for the share sheet.
private struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// UIKit's share sheet: SwiftUI's `ShareLink` needs its file before the
/// tap, and these files only exist after a download.
private struct ShareSheet: UIViewControllerRepresentable {
    let file: URL
    let done: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        vc.completionWithItemsHandler = { _, _, _, _ in done() }
        return vc
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
#endif

#Preview("Export menu") {
    // No server configured: choosing an item shows the error.
    let items = [
        ExportItem(href: "/v1/activities/a1/export?format=fit", label: "FIT file", hint: "Merged from every recording"),
        ExportItem(href: "/v1/activities/a1/export?format=csv", label: "CSV", hint: "One row per second"),
        ExportItem(href: "/v1/sources/s1/raw", label: "Original from Wahoo", hint: "FIT, as imported"),
    ]
    VStack(alignment: .leading, spacing: Space.s4) {
        ExportMenu(items, api: APIClient(config: { nil }))
            .menuStyle(.button)
            .buttonStyle(.quiet)
        ExportMenu([], api: APIClient(config: { nil }))
    }
    .padding(Space.gutter)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(.bg)
}
