import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// DESIGN.md's tokens, as the native apps use them. The raw values live in
// `Palette` so tests can check contrast against the hex DESIGN.md commits to;
// `Color` and `ShapeStyle` statics resolve them per appearance. Dark is the
// default: an unspecified appearance gets the dark value, like the PWA.

/// One sRGB colour as DESIGN.md writes it.
public struct RGB: Sendable, Hashable {
    public let hex: UInt32
    public let alpha: Double

    public init(_ hex: UInt32, alpha: Double = 1) {
        self.hex = hex
        self.alpha = alpha
    }

    public var red: Double { Double((hex >> 16) & 0xFF) / 255 }
    public var green: Double { Double((hex >> 8) & 0xFF) / 255 }
    public var blue: Double { Double(hex & 0xFF) / 255 }

    /// WCAG 2.2 relative luminance (alpha ignored: pairs are checked opaque).
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(red) + 0.7152 * lin(green) + 0.0722 * lin(blue)
    }

    /// WCAG contrast ratio between two opaque colours, 1...21.
    public static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (hi, lo) = (max(a.luminance, b.luminance), min(a.luminance, b.luminance))
        return (hi + 0.05) / (lo + 0.05)
    }
}

/// A token's value in each theme.
public struct ColorToken: Sendable, Hashable {
    public let name: String
    public let dark: RGB
    public let light: RGB

    public init(_ name: String, dark: RGB, light: RGB) {
        self.name = name
        self.dark = dark
        self.light = light
    }

    init(_ name: String, _ dark: UInt32, _ light: UInt32) {
        self.init(name, dark: RGB(dark), light: RGB(light))
    }

    /// The same value in both themes.
    init(_ name: String, both: UInt32) {
        self.init(name, both, both)
    }

    public func value(dark isDark: Bool) -> RGB { isDark ? dark : light }
}

/// Every colour token in DESIGN.md and web/src/styles/tokens.css, dark then light.
public enum Palette {
    // Neutrals: the dash.
    public static let bg = ColorToken("bg", 0x16171A, 0xF4F1EA)
    public static let surface = ColorToken("surface", 0x1F2126, 0xFFFFFF)
    public static let surfaceRaised = ColorToken("surfaceRaised", 0x272A30, 0xFFFFFF)
    public static let line = ColorToken("line", 0x2E3138, 0xDDD8CC)
    public static let lineStrong = ColorToken("lineStrong", 0x6E7483, 0x958B6C)
    /// A sheet or menu floating over content, and its edge.
    public static let layer = ColorToken("layer", 0x1F2126, 0xFFFFFF)
    public static let layerEdge = ColorToken("layerEdge", 0x6E7483, 0x958B6C)
    /// Bone in dark, ink in light: all primary text.
    public static let ink = ColorToken("ink", 0xECE8DF, 0x1B1C1F)
    /// Dust in dark, muted in light: labels, units, metadata.
    public static let inkMuted = ColorToken("inkMuted", 0x949AA3, 0x63676E)
    /// Chart gridlines.
    public static let grid = ColorToken("grid", 0x2A2D33, 0xE7E2D6)
    /// Graphite in both themes: the dark ink on painted blocks.
    public static let graphite = ColorToken("graphite", both: 0x16171A)

    // Signal: the one action.
    public static let signalFill = ColorToken("signalFill", 0xF2C230, 0xE6AC00)
    public static let signalPress = ColorToken("signalPress", 0xD9AB1F, 0xCC9900)
    /// Signal as text or a thin line on the page.
    public static let signalInk = ColorToken("signalInk", 0xF2C230, 0x7F5F00)
    /// Signal as a small mark: a dot, the plate ring, the rest bar.
    public static let signalMark = ColorToken("signalMark", 0xF2C230, 0xB18400)
    public static let onSignal = ColorToken("onSignal", 0x16171A, 0x1B1C1F)
    public static let focus = ColorToken("focus", 0xF2C230, 0x8E6A00)
    /// Personal-best markers on the power curve.
    public static let pr = ColorToken("pr", 0xF2C230, 0xE6AC00)

    // Go and stop: the set buttons, and nothing else.
    public static let go = ColorToken("go", 0x4FC283, 0x1F7A49)
    public static let goPress = ColorToken("goPress", 0x3FAE73, 0x18663C)
    public static let onGo = ColorToken("onGo", 0x16171A, 0xFFFFFF)
    public static let stop = ColorToken("stop", 0xF0656A, 0xC8323A)
    public static let stopPress = ColorToken("stopPress", 0xE5484D, 0xB0262E)
    public static let onStop = ColorToken("onStop", 0x16171A, 0xFFFFFF)

    // The race-number plate: painted bone at rest, inverted in light.
    public static let plate = ColorToken("plate", 0xECE8DF, 0x1B1C1F)
    public static let onPlate = ColorToken("onPlate", 0x16171A, 0xF4F1EA)

    // Danger: destructive actions and errors only.
    public static let danger = ColorToken("danger", 0xE5484D, 0xC8323A)
    /// Danger as text on any surface, sheets included.
    public static let dangerInk = ColorToken("dangerInk", 0xF0656A, 0xC8323A)

    // Heart-rate zones.
    public static let zone1 = ColorToken("zone1", 0x7D8590, 0x7D8590)
    public static let zone2 = ColorToken("zone2", 0x4F8FD9, 0x2F6FB9)
    public static let zone3 = ColorToken("zone3", 0x45B07A, 0x2A8A57)
    public static let zone4 = ColorToken("zone4", 0xF2A33A, 0xC67912)
    public static let zone5 = ColorToken("zone5", 0xE5484D, 0xC8323A)

    // Sport identity, and the ink on a solid sport block.
    public static let sportRide = ColorToken("sportRide", 0x4F8FD9, 0x2F6FB9)
    public static let sportStrength = ColorToken("sportStrength", 0xCF7A26, 0xA65B14)
    public static let sportOther = ColorToken("sportOther", 0x3FA88A, 0x0F7F5C)
    public static let onSport = ColorToken("onSport", 0x16171A, 0xFFFFFF)

    // Recovery (and form), painted as slabs with dark ink.
    public static let recoveryGreen = ColorToken("recoveryGreen", 0x4FC283, 0x399D68)
    public static let recoveryAmber = ColorToken("recoveryAmber", 0xF0973A, 0xD07316)
    public static let recoveryRed = ColorToken("recoveryRed", 0xF0656A, 0xE5575D)
    /// Ink on a recovery slab or a form tag.
    public static let onColor = ColorToken("onColor", 0x16171A, 0x1B1C1F)

    // Chart roles. Power shares fitness's violet; they never share a chart.
    public static let fitness = ColorToken("fitness", 0x8C78EC, 0x6A55D8)
    public static let fatigue = ColorToken("fatigue", 0xDE5A78, 0xC9476A)
    public static let power = ColorToken("power", 0x8C78EC, 0x6A55D8)

    // Sleep stages, in the order they stack. Deep is sleep's own colour.
    public static let sleepAwake = ColorToken("sleepAwake", 0xB08341, 0xA67628)
    public static let sleepLight = ColorToken("sleepLight", 0x4B99D7, 0x3284D0)
    public static let sleepDeep = ColorToken("sleepDeep", 0x6556C8, 0x503EAD)
    public static let sleepREM = ColorToken("sleepREM", 0x009B95, 0x009284)

    // Tints of the ink: pressed bands, sets on the HR trace, circuit rounds.
    public static let band = ColorToken("band", dark: RGB(0xECE8DF, alpha: 0.06), light: RGB(0x1B1C1F, alpha: 0.05))
    public static let bandActive = ColorToken("bandActive", dark: RGB(0xECE8DF, alpha: 0.14), light: RGB(0x1B1C1F, alpha: 0.12))
    public static let setBand = ColorToken("setBand", dark: RGB(0xECE8DF, alpha: 0.12), light: RGB(0x1B1C1F, alpha: 0.08))
    public static let setBandActive = ColorToken("setBandActive", dark: RGB(0xECE8DF, alpha: 0.24), light: RGB(0x1B1C1F, alpha: 0.18))
    public static let roundBand = ColorToken("roundBand", dark: RGB(0xECE8DF, alpha: 0.06), light: RGB(0x1B1C1F, alpha: 0.04))
    /// The scrim under a sheet.
    public static let scrim = ColorToken("scrim", dark: RGB(0x000000, alpha: 0.55), light: RGB(0x000000, alpha: 0.55))

    public static let all: [ColorToken] = [
        bg, surface, surfaceRaised, line, lineStrong, layer, layerEdge, ink, inkMuted, grid, graphite,
        signalFill, signalPress, signalInk, signalMark, onSignal, focus, pr,
        go, goPress, onGo, stop, stopPress, onStop, plate, onPlate, danger, dangerInk,
        zone1, zone2, zone3, zone4, zone5, sportRide, sportStrength, sportOther, onSport,
        recoveryGreen, recoveryAmber, recoveryRed, onColor, fitness, fatigue, power,
        sleepAwake, sleepLight, sleepDeep, sleepREM, band, bandActive, setBand, setBandActive, roundBand, scrim,
    ]
}

public extension Color {
    /// A colour that follows the system appearance, dark unless told light.
    init(token: ColorToken) {
        #if canImport(UIKit)
        self.init(uiColor: UIColor { traits in
            UIColor(token.value(dark: traits.userInterfaceStyle != .light))
        })
        #elseif canImport(AppKit)
        self.init(nsColor: NSColor(name: NSColor.Name(token.name)) { appearance in
            let light = appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
            return NSColor(token.value(dark: !light))
        })
        #endif
    }

    /// One fixed value, the same in both themes.
    init(_ rgb: RGB) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: rgb.alpha)
    }

    static let bg = Color(token: Palette.bg)
    static let surface = Color(token: Palette.surface)
    static let surfaceRaised = Color(token: Palette.surfaceRaised)
    static let line = Color(token: Palette.line)
    static let lineStrong = Color(token: Palette.lineStrong)
    static let layer = Color(token: Palette.layer)
    static let layerEdge = Color(token: Palette.layerEdge)
    static let ink = Color(token: Palette.ink)
    static let inkMuted = Color(token: Palette.inkMuted)
    static let grid = Color(token: Palette.grid)
    /// Graphite in both themes: dark ink that stays dark on a signal fill.
    static let graphite = Color(token: Palette.graphite)

    static let signalFill = Color(token: Palette.signalFill)
    static let signalPress = Color(token: Palette.signalPress)
    static let signalInk = Color(token: Palette.signalInk)
    static let signalMark = Color(token: Palette.signalMark)
    static let onSignal = Color(token: Palette.onSignal)
    static let focus = Color(token: Palette.focus)
    static let pr = Color(token: Palette.pr)

    static let go = Color(token: Palette.go)
    static let goPress = Color(token: Palette.goPress)
    static let onGo = Color(token: Palette.onGo)
    static let stop = Color(token: Palette.stop)
    static let stopPress = Color(token: Palette.stopPress)
    static let onStop = Color(token: Palette.onStop)

    static let plate = Color(token: Palette.plate)
    static let onPlate = Color(token: Palette.onPlate)

    static let danger = Color(token: Palette.danger)
    static let dangerInk = Color(token: Palette.dangerInk)

    static let zone1 = Color(token: Palette.zone1)
    static let zone2 = Color(token: Palette.zone2)
    static let zone3 = Color(token: Palette.zone3)
    static let zone4 = Color(token: Palette.zone4)
    static let zone5 = Color(token: Palette.zone5)

    static let sportRide = Color(token: Palette.sportRide)
    static let sportStrength = Color(token: Palette.sportStrength)
    static let sportOther = Color(token: Palette.sportOther)
    static let onSport = Color(token: Palette.onSport)

    static let recoveryGreen = Color(token: Palette.recoveryGreen)
    static let recoveryAmber = Color(token: Palette.recoveryAmber)
    static let recoveryRed = Color(token: Palette.recoveryRed)
    static let onColor = Color(token: Palette.onColor)

    static let fitness = Color(token: Palette.fitness)
    static let fatigue = Color(token: Palette.fatigue)
    static let power = Color(token: Palette.power)

    static let sleepAwake = Color(token: Palette.sleepAwake)
    static let sleepLight = Color(token: Palette.sleepLight)
    static let sleepDeep = Color(token: Palette.sleepDeep)
    static let sleepREM = Color(token: Palette.sleepREM)

    static let band = Color(token: Palette.band)
    static let bandActive = Color(token: Palette.bandActive)
    static let setBand = Color(token: Palette.setBand)
    static let setBandActive = Color(token: Palette.setBandActive)
    static let roundBand = Color(token: Palette.roundBand)
    static let scrim = Color(token: Palette.scrim)

    /// A heart-rate zone's colour, 1...5; anything else is zone 1's slate.
    static func zone(_ n: Int) -> Color {
        switch n {
        case 2: .zone2
        case 3: .zone3
        case 4: .zone4
        case 5: .zone5
        default: .zone1
        }
    }
}

/// So `.foregroundStyle(.ink)` and `.background(.surface)` read like the CSS.
public extension ShapeStyle where Self == Color {
    static var bg: Color { .bg }
    static var surface: Color { .surface }
    static var surfaceRaised: Color { .surfaceRaised }
    static var line: Color { .line }
    static var lineStrong: Color { .lineStrong }
    static var layer: Color { .layer }
    static var layerEdge: Color { .layerEdge }
    static var ink: Color { .ink }
    static var inkMuted: Color { .inkMuted }
    static var grid: Color { .grid }
    static var graphite: Color { .graphite }
    static var signalFill: Color { .signalFill }
    static var signalPress: Color { .signalPress }
    static var signalInk: Color { .signalInk }
    static var signalMark: Color { .signalMark }
    static var onSignal: Color { .onSignal }
    static var focus: Color { .focus }
    static var pr: Color { .pr }
    static var go: Color { .go }
    static var goPress: Color { .goPress }
    static var onGo: Color { .onGo }
    static var stop: Color { .stop }
    static var stopPress: Color { .stopPress }
    static var onStop: Color { .onStop }
    static var plate: Color { .plate }
    static var onPlate: Color { .onPlate }
    static var danger: Color { .danger }
    static var dangerInk: Color { .dangerInk }
    static var zone1: Color { .zone1 }
    static var zone2: Color { .zone2 }
    static var zone3: Color { .zone3 }
    static var zone4: Color { .zone4 }
    static var zone5: Color { .zone5 }
    static var sportRide: Color { .sportRide }
    static var sportStrength: Color { .sportStrength }
    static var sportOther: Color { .sportOther }
    static var onSport: Color { .onSport }
    static var recoveryGreen: Color { .recoveryGreen }
    static var recoveryAmber: Color { .recoveryAmber }
    static var recoveryRed: Color { .recoveryRed }
    static var onColor: Color { .onColor }
    static var fitness: Color { .fitness }
    static var fatigue: Color { .fatigue }
    static var power: Color { .power }
    static var sleepAwake: Color { .sleepAwake }
    static var sleepLight: Color { .sleepLight }
    static var sleepDeep: Color { .sleepDeep }
    static var sleepREM: Color { .sleepREM }
    static var band: Color { .band }
    static var bandActive: Color { .bandActive }
    static var setBand: Color { .setBand }
    static var setBandActive: Color { .setBandActive }
    static var roundBand: Color { .roundBand }
    static var scrim: Color { .scrim }
}

#if canImport(UIKit)
private extension UIColor {
    convenience init(_ rgb: RGB) {
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: rgb.alpha)
    }
}
#elseif canImport(AppKit)
private extension NSColor {
    convenience init(_ rgb: RGB) {
        self.init(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: rgb.alpha)
    }
}
#endif

// MARK: - Layout

/// The 4/8 spacing scale (DESIGN.md `spacing`).
public enum Space {
    public static let s1: CGFloat = 4
    public static let s2: CGFloat = 8
    public static let s3: CGFloat = 12
    public static let s4: CGFloat = 16
    public static let s5: CGFloat = 24
    public static let s6: CGFloat = 32
    public static let s7: CGFloat = 48
    public static let s8: CGFloat = 64
    /// The page's side margin.
    public static let gutter: CGFloat = 16
}

/// Corners: tape and painted plates. Nothing rounds past 6 pt.
public enum Radius {
    /// Small things: tags, the plate, sport blocks.
    public static let s: CGFloat = 3
    /// Buttons, fields, slabs, strips.
    public static let m: CGFloat = 6
}

/// Rules and edges.
public enum RuleWidth {
    /// A tape line between rows and sections, and a control's outline.
    public static let hairline: CGFloat = 1
    /// Gap and width of the active plate's ring.
    public static let ringGap: CGFloat = 3
    public static let ring: CGFloat = 2
}

/// Tap targets. Workout actions are bigger, for sweaty hands.
public enum Tap {
    /// Every everyday control.
    public static let min: CGFloat = 44
    /// Workout actions, steppers, segments.
    public static let workout: CGFloat = 56
    /// The one primary action, full width at the bottom.
    public static let action: CGFloat = 64
}

/// Column widths: phone in the gym, lists, analysis on iPad or Mac.
public enum PageWidth {
    public static let narrow: CGFloat = 560
    public static let list: CGFloat = 640
    public static let wide: CGFloat = 960
}

/// Motion only marks a change of state, and disappears under Reduce Motion.
public enum Motion {
    public static let state = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.15)
    public static let enter = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.2)

    /// The state animation, or none when the person asked for reduced motion.
    public static func state(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : state
    }
}

private struct StateAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: V

    func body(content: Content) -> some View {
        content.animation(Motion.state(reduceMotion: reduceMotion), value: value)
    }
}

public extension View {
    /// Animates a change of `value` in 150 ms, or instantly under Reduce Motion.
    func stateAnimation<V: Equatable>(value: V) -> some View {
        modifier(StateAnimation(value: value))
    }
}
