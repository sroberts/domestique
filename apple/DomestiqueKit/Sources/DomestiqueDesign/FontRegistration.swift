import CoreText
import Foundation

/// The bundled faces, by PostScript name: only the weights DESIGN.md and the
/// PWA's CSS use. Public Sans ships upstream as a variable font; these are
/// static instances cut from it at 400, 600 and 700, so each weight has a
/// plain name CoreText and `Font.custom` can find.
public enum FontFace: String, CaseIterable, Sendable {
    case numeralSemibold = "BarlowCondensed-SemiBold"
    case numeralBold = "BarlowCondensed-Bold"
    case sansRegular = "PublicSans-Regular"
    case sansSemibold = "PublicSans-SemiBold"
    case sansBold = "PublicSans-Bold"
    case monoRegular = "IBMPlexMono-Regular"

    /// The typographic family the face belongs to.
    public var family: String {
        switch self {
        case .numeralSemibold, .numeralBold: "Barlow Condensed"
        case .sansRegular, .sansSemibold, .sansBold: "Public Sans"
        case .monoRegular: "IBM Plex Mono"
        }
    }
}

/// Registers the bundled fonts with CoreText for this process. Safe to call
/// from anywhere, any number of times: the work runs once. Every app and
/// extension process calls it at launch; the `Font` helpers call it too, so
/// a preview or widget that forgets still gets the right faces.
@discardableResult
public func registerFonts() -> Bool {
    FontRegistry.registered
}

enum FontRegistry {
    /// Swift runs a static's initializer once, thread-safely.
    static let registered: Bool = register()

    /// The bundled Fonts folder: the faces and their licences.
    static var directory: URL? { Bundle.module.url(forResource: "Fonts", withExtension: nil) }

    /// The font files in the bundle, for tests and diagnostics.
    static var urls: [URL] {
        guard let dir = directory,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [] }
        return files
            .filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func register() -> Bool {
        let files = urls
        guard !files.isEmpty else { return false }
        var ok = true
        for url in files {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                // Already registered (a host app and its tests, say) is fine.
                let code = error.map { CFErrorGetCode($0.takeRetainedValue()) }
                if code != CTFontManagerError.alreadyRegistered.rawValue { ok = false }
            }
        }
        return ok
    }
}
