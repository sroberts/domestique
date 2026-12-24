import Testing
@testable import DomestiqueDesign

/// WCAG 2.2 AA for every pairing DESIGN.md makes, in both themes, checked
/// against the raw hex in `Palette` (which mirrors DESIGN.md and tokens.css).
@Suite("Contrast")
struct ContrastTests {
    struct Pair: CustomTestStringConvertible, Sendable {
        let fg: ColorToken
        let bg: ColorToken
        var testDescription: String { "\(fg.name) on \(bg.name)" }
    }

    static func pairs(_ fgs: [ColorToken], on bgs: [ColorToken]) -> [Pair] {
        fgs.flatMap { fg in bgs.map { Pair(fg: fg, bg: $0) } }
    }

    static let pages = [Palette.bg, Palette.surface, Palette.surfaceRaised]

    /// Text at body and label sizes: 4.5:1.
    static let textPairs: [Pair] =
        // Ink and dust on every surface ("at least 5:1 on every surface" for dust).
        pairs([Palette.ink, Palette.inkMuted], on: pages)
        // Signal and danger as text on the page and sheets.
        + pairs([Palette.signalInk], on: [Palette.bg, Palette.surface])
        + pairs([Palette.dangerInk], on: pages + [Palette.layer])
        // The filled actions, at rest and pressed.
        + pairs([Palette.onSignal], on: [Palette.signalFill, Palette.signalPress])
        + pairs([Palette.onGo], on: [Palette.go, Palette.goPress])
        + pairs([Palette.onStop], on: [Palette.stop, Palette.stopPress])
        // The plate at rest; active it is onSignal on signalFill, above.
        + [Pair(fg: Palette.onPlate, bg: Palette.plate)]
        // A selected segment or range option: the page colour on ink.
        + [Pair(fg: Palette.bg, bg: Palette.ink)]
        // Recovery slabs and form tags (neutral form is zone 1).
        + pairs([Palette.onColor], on: [Palette.recoveryGreen, Palette.recoveryAmber, Palette.recoveryRed, Palette.zone1])
        // Sport blocks and tags.
        + pairs([Palette.onSport], on: [Palette.sportRide, Palette.sportStrength, Palette.sportOther])

    /// Marks and data drawn on the page: 3:1 (WCAG 1.4.11).
    static let graphicPairs: [Pair] = pairs(
        [Palette.focus, Palette.signalMark, Palette.zone1, Palette.zone2, Palette.zone3, Palette.zone4, Palette.zone5,
         Palette.sportRide, Palette.sportStrength, Palette.sportOther, Palette.fitness, Palette.fatigue, Palette.power,
         Palette.sleepAwake, Palette.sleepLight, Palette.sleepDeep, Palette.sleepREM, Palette.danger],
        on: [Palette.bg]
    )

    /// Pairs DESIGN.md's committed values miss, reported rather than changed.
    /// Each is a mark always shown with its word or number beside it.
    static let knownShortfalls: Set<String> = [
        "light signalMark on bg", // the light theme's yellow ring and dots: 1.81:1
        "light zone4 on bg",      // the light theme's Z4 amber: 2.99:1
    ]

    @Test("Text meets 4.5:1", arguments: textPairs)
    func text(_ pair: Pair) {
        for dark in [true, false] {
            let ratio = RGB.contrast(pair.fg.value(dark: dark), pair.bg.value(dark: dark))
            #expect(ratio >= 4.5, "\(dark ? "dark" : "light") \(pair.testDescription): \(ratio)")
        }
    }

    @Test("Marks meet 3:1", arguments: graphicPairs)
    func graphics(_ pair: Pair) {
        for dark in [true, false] {
            let key = "\(dark ? "dark" : "light") \(pair.testDescription)"
            let ratio = RGB.contrast(pair.fg.value(dark: dark), pair.bg.value(dark: dark))
            if Self.knownShortfalls.contains(key) {
                #expect(ratio < 3, "\(key) now passes: take it off knownShortfalls")
            } else {
                #expect(ratio >= 3, "\(key): \(ratio)")
            }
        }
    }

    @Test func contrastMatchesWCAG() {
        #expect(abs(RGB.contrast(RGB(0x000000), RGB(0xFFFFFF)) - 21) < 0.001)
        #expect(RGB.contrast(RGB(0x777777), RGB(0x777777)) == 1)
    }

    @Test func tokensKeepDesignValues() {
        // Spot checks against DESIGN.md's frontmatter, so a typo here fails loudly.
        #expect(Palette.bg.dark.hex == 0x16171A && Palette.bg.light.hex == 0xF4F1EA)
        #expect(Palette.ink.dark.hex == 0xECE8DF && Palette.ink.light.hex == 0x1B1C1F)
        #expect(Palette.signalFill.dark.hex == 0xF2C230 && Palette.signalFill.light.hex == 0xE6AC00)
        #expect(Palette.signalInk.light.hex == 0x7F5F00)
        #expect(Palette.go.light.hex == 0x1F7A49 && Palette.stop.light.hex == 0xC8323A)
        #expect(Set(Palette.all.map(\.name)).count == Palette.all.count)
    }

    @Test func cornersStayUnderSix() {
        #expect(Radius.m <= 6 && Radius.s <= 6)
        #expect(Tap.min >= 44 && Tap.workout >= 56 && Tap.action >= 64)
    }
}
