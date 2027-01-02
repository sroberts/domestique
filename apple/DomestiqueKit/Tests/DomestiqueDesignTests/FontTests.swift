import CoreText
import Foundation
import Testing
@testable import DomestiqueDesign

@Suite("Fonts")
struct FontTests {
    @Test func bundleHoldsEveryFaceAndItsLicence() throws {
        let names = Set(FontRegistry.urls.map { $0.deletingPathExtension().lastPathComponent })
        #expect(names == Set(FontFace.allCases.map(\.rawValue)))
        let dir = try #require(FontRegistry.directory)
        for family in ["BarlowCondensed", "PublicSans", "IBMPlexMono"] {
            let licence = dir.appendingPathComponent("OFL-\(family).txt")
            let text = try String(contentsOf: licence, encoding: .utf8)
            #expect(text.contains("SIL Open Font License"), "\(family)")
        }
    }

    @Test func registersOnceAndIdempotently() async {
        #expect(registerFonts())
        // From many tasks at once: the registration runs once and keeps its answer.
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<16 { group.addTask { registerFonts() } }
            for await ok in group { #expect(ok) }
        }
    }

    @Test("Every face resolves by PostScript name", arguments: FontFace.allCases)
    func faceResolves(_ face: FontFace) {
        registerFonts()
        let font = CTFontCreateWithName(face.rawValue as CFString, 17, nil)
        #expect(CTFontCopyPostScriptName(font) as String == face.rawValue)
        #expect(CTFontCopyFamilyName(font) as String == face.family)
    }

    @Test func everyFamilyIsAvailable() {
        registerFonts()
        let families = Set(CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? [])
        for family in Set(FontFace.allCases.map(\.family)) {
            // A static SemiBold may register under "<family> SemiBold" too; either finds it.
            #expect(families.contains { $0.hasPrefix(family) }, "\(family)")
        }
    }

    @Test func numeralsHaveTabularFigures() {
        registerFonts()
        // Same advance for "1" and "8" once tnum is on, so numbers don't jitter.
        for face in [FontFace.numeralSemibold, .numeralBold, .monoRegular] {
            let base = CTFontCreateWithName(face.rawValue as CFString, 32, nil)
            let tnum = [kCTFontFeatureTypeIdentifierKey: kNumberSpacingType, kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector] as CFDictionary
            let attrs = [kCTFontFeatureSettingsAttribute: [tnum]] as CFDictionary
            let font = CTFontCreateCopyWithAttributes(base, 32, nil, CTFontDescriptorCreateWithAttributes(attrs))
            #expect(abs(advance(font, "1") - advance(font, "8")) < 0.01, "\(face.rawValue)")
        }
    }

    private func advance(_ font: CTFont, _ s: String) -> Double {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }
}
