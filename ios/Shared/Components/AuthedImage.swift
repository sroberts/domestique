import DomestiqueCore
import DomestiqueDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// An image behind the API's bearer token, which `AsyncImage` can't send: a
/// Zwift world's map (`Endpoints.worldMapPath(slug:)`). Loaded through
/// `APIClient.data` and kept in memory, so going back to a ride doesn't fetch
/// its world again. While it loads, a plain surface; if it fails, the
/// surface says so with Try again.
///
/// `content` gets the image and its size in pixels, for drawing over it in
/// the image's own coordinates (a route projected from `map_corners`).
struct AuthedImage<Content: View>: View {
    private let path: String
    private let api: APIClient
    private let failure: String
    private let content: (Image, CGSize) -> Content

    @State private var phase: Phase = .loading

    private enum Phase {
        case loading
        case loaded(Image, CGSize)
        case failed

        var isLoading: Bool {
            if case .loading = self { return true }
            return false
        }
    }

    /// - Parameters:
    ///   - path: a /v1 path answering with image bytes.
    ///   - failure: what the failed state says, e.g. "Couldn't load the map."
    init(
        _ path: String, api: APIClient, failure: String = "Couldn't load the image.",
        @ViewBuilder content: @escaping (Image, CGSize) -> Content
    ) {
        self.path = path
        self.api = api
        self.failure = failure
        self.content = content
        if let cached = ImageCache.shared.image(for: path) {
            _phase = State(initialValue: .loaded(cached.image, cached.size))
        }
    }

    var body: some View {
        Group {
            switch phase {
            case .loading:
                placeholder
                    .overlay { ProgressView().controlSize(.small) }
                    .accessibilityLabel("Loading")
            case .loaded(let image, let size):
                content(image, size)
            case .failed:
                placeholder
                    .overlay {
                        VStack(spacing: Space.s2) {
                            Text(failure)
                                .font(.smallText)
                                .foregroundStyle(.inkMuted)
                                .multilineTextAlignment(.center)
                            Button("Try again") { phase = .loading }
                                .buttonStyle(.standard)
                        }
                        .padding(Space.s4)
                    }
            }
        }
        .onChange(of: path) { _, new in
            // A new image: what was shown (or failed) belongs to the old path.
            if let cached = ImageCache.shared.image(for: new) {
                phase = .loaded(cached.image, cached.size)
            } else {
                phase = .loading
            }
        }
        .task(id: TaskKey(path: path, loading: phase.isLoading)) {
            guard phase.isLoading else { return }
            await load()
        }
    }

    private var placeholder: some View {
        Rectangle()
            .fill(.surface)
            .frame(minHeight: 160)
            .clipShape(.rect(cornerRadius: Radius.m))
    }

    private func load() async {
        if let cached = ImageCache.shared.image(for: path) {
            phase = .loaded(cached.image, cached.size)
            return
        }
        do {
            let data = try await api.data(path)
            guard let decoded = ImageCache.Entry(data: data) else {
                phase = .failed
                return
            }
            ImageCache.shared.insert(decoded, for: path, cost: data.count)
            phase = .loaded(decoded.image, decoded.size)
        } catch is CancellationError {
            // The view went away or the path changed; the next task loads.
        } catch {
            phase = .failed
        }
    }

    /// Reruns the load when the path changes or Try again resets the phase.
    private struct TaskKey: Equatable {
        let path: String
        let loading: Bool
    }
}

extension AuthedImage where Content == FittedImage {
    /// The image fitted to the space it's given, described for VoiceOver.
    init(_ path: String, api: APIClient, label: String, failure: String = "Couldn't load the image.") {
        self.init(path, api: api, failure: failure) { image, _ in
            FittedImage(image: image, label: label)
        }
    }
}

/// An `AuthedImage`'s default content: scaled to fit, with a label.
struct FittedImage: View {
    let image: Image
    let label: String

    var body: some View {
        image.resizable().scaledToFit().accessibilityLabel(label)
    }
}

// MARK: - Cache

/// Decoded images by path. NSCache is thread-safe and drops entries under
/// memory pressure; it is only touched from the main actor anyway.
@MainActor
final class ImageCache {
    static let shared = ImageCache()

    struct Entry {
        let image: Image
        /// Pixels, not points: the image's own coordinate space.
        let size: CGSize

        init?(data: Data) {
            #if canImport(UIKit)
            guard let ui = UIImage(data: data), let cg = ui.cgImage else { return nil }
            image = Image(uiImage: ui)
            size = CGSize(width: cg.width, height: cg.height)
            #elseif canImport(AppKit)
            guard let ns = NSImage(data: data), let rep = ns.representations.first, rep.pixelsWide > 0 else { return nil }
            image = Image(nsImage: ns)
            size = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
            #endif
        }
    }

    private final class Box {
        let entry: Entry
        init(_ entry: Entry) { self.entry = entry }
    }

    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.totalCostLimit = 64 << 20
        return c
    }()

    func image(for path: String) -> Entry? {
        cache.object(forKey: path as NSString)?.entry
    }

    func insert(_ entry: Entry, for path: String, cost: Int) {
        cache.setObject(Box(entry), forKey: path as NSString, cost: cost)
    }
}

#Preview("Authed image, failing") {
    // No server configured: the failed state.
    AuthedImage(Endpoints.worldMapPath(slug: "watopia"), api: APIClient(config: { nil }), label: "Map of Watopia", failure: "Couldn't load the map.")
        .frame(height: 220)
        .padding(Space.gutter)
        .background(.bg)
}
