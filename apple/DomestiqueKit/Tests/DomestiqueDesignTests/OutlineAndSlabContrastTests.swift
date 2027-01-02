import Testing
@testable import DomestiqueDesign

/// The outline and slab values raised to WCAG's 3:1 for marks and edges
/// (1.4.11), and the ink on the slabs kept at 4.5:1, in both themes.
@Suite("Outline and slab contrast")
struct OutlineAndSlabContrastTests {
    static let surfaces = [Palette.bg, Palette.surface, Palette.surfaceRaised]
    static let slabs = [Palette.recoveryGreen, Palette.recoveryAmber]

    private func ratio(_ a: ColorToken, _ b: ColorToken, dark: Bool) -> Double {
        RGB.contrast(a.value(dark: dark), b.value(dark: dark))
    }

    @Test("A strong line and a layer's edge show on every surface", arguments: [Palette.lineStrong, Palette.layerEdge])
    func strongLine(_ line: ColorToken) {
        for dark in [true, false] {
            for s in Self.surfaces {
                let r = ratio(line, s, dark: dark)
                #expect(r >= 3, "\(dark ? "dark" : "light") \(line.name) on \(s.name): \(r)")
            }
        }
    }

    @Test("A layer's edge matches the strong line")
    func layerEdgeFollowsStrongLine() {
        #expect(Palette.layerEdge.dark == Palette.lineStrong.dark)
        #expect(Palette.layerEdge.light == Palette.lineStrong.light)
    }

    @Test("A slab stands off the page", arguments: slabs)
    func slabOnPage(_ slab: ColorToken) {
        for dark in [true, false] {
            let r = ratio(slab, Palette.bg, dark: dark)
            #expect(r >= 3, "\(dark ? "dark" : "light") \(slab.name) on bg: \(r)")
        }
    }

    @Test("Ink reads on a slab", arguments: slabs)
    func inkOnSlab(_ slab: ColorToken) {
        for dark in [true, false] {
            let r = ratio(Palette.onColor, slab, dark: dark)
            #expect(r >= 4.5, "\(dark ? "dark" : "light") onColor on \(slab.name): \(r)")
        }
    }

    @Test func newValuesMatchDesign() {
        #expect(Palette.lineStrong.dark.hex == 0x6E7483 && Palette.lineStrong.light.hex == 0x958B6C)
        #expect(Palette.signalMark.light.hex == 0xB18400 && Palette.zone4.light.hex == 0xC67912)
        #expect(Palette.recoveryGreen.light.hex == 0x399D68 && Palette.recoveryAmber.light.hex == 0xD07316)
    }
}
