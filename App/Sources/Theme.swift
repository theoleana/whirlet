import AppKit
import ConverterCore

/// A set of colours for the wheel and the windows.
struct Theme: Equatable, Identifiable {
    let id: String, name: String
    /// Light and dark mode.
    let accent, top, bottom: NSColor
    /// Words and pictures on the accent.
    private(set) var letters = NSColor.white
    /// Laid thinly over the glass of the wheel.
    let glass: NSColor
    let windowWash, windowSolid: NSColor
    /// Behind pages, and plain buttons.
    let bodyShade, button: NSColor
    /// The colour the owner picked, for their own theme.
    private(set) var seed: String?

    static func == (a: Theme, b: Theme) -> Bool { (a.id, a.seed) == (b.id, b.seed) }

    static let indigo = Theme(id: "indigo", name: "Indigo", accent: rgb(0.31, 0.35, 0.96), top: rgb(0.47, 0.45, 1), bottom: rgb(0.27, 0.34, 1), glass: .windowBackgroundColor,
                              windowWash: pair(rgb(0.965, 0.97, 1, 0.72), rgb(0.13, 0.14, 0.23, 0.72)), windowSolid: pair(rgb(0.955, 0.96, 0.985), rgb(0.14, 0.15, 0.22)),
                              bodyShade: pair(rgb(0.35, 0.4, 0.66, 0.13), NSColor(white: 0, alpha: 0.24)), button: pair(.white, rgb(0.3, 0.32, 0.41)))
    static let ink = Theme(id: "ink", name: "Ink", light: (0.19, 0.20, 0.23), dark: (0.41, 0.43, 0.48), paper: (0.965, 0.965, 0.97), night: (0.125, 0.125, 0.135))
    static let moss = Theme(id: "moss", name: "Moss", light: (0.16, 0.42, 0.30), dark: (0.18, 0.48, 0.35), paper: (0.95, 0.965, 0.94), night: (0.10, 0.15, 0.125))
    static let ochre = Theme(id: "ochre", name: "Ochre", light: (0.60, 0.36, 0.08), dark: (0.63, 0.39, 0.11), paper: (0.985, 0.965, 0.93), night: (0.165, 0.14, 0.11))
    static let plum = Theme(id: "plum", name: "Plum", light: (0.50, 0.20, 0.42), dark: (0.60, 0.28, 0.52), paper: (0.98, 0.955, 0.97), night: (0.165, 0.115, 0.155))

    static let all = [indigo, ink, moss, ochre, plum]
    static let ownID = "own"
    static let firstOwnColor = "1F7A8C"

    /// What the owner chose, or the usual theme if that is missing or damaged.
    static func chosen(in settings: AppSettings) -> Theme {
        settings.theme == ownID ? own(settings.ownColor ?? firstOwnColor) : all.first { $0.id == settings.theme } ?? indigo
    }

    /// Made from any colour. A light one gets dark letters; one that is too close to its background, or suits neither kind of letters, is changed a little.
    static func own(_ hex: String) -> Theme {
        let picked = parts(hex) ?? parts(firstOwnColor)!, light = fitted(picked, lightLift, 0...0.45), dark = fitted(picked, darkLift, 0.12...0.6)
        let most = max(light.0, light.1, light.2), least = min(dark.0, dark.1, dark.2)
        func paper(_ c: CGFloat) -> CGFloat { 0.975 - 0.07 * (most - c) }
        func night(_ c: CGFloat) -> CGFloat { 0.115 + 0.09 * (c - least) }
        var theme = Theme(id: ownID, name: "My colour", light: light, dark: dark, paper: (paper(light.0), paper(light.1), paper(light.2)), night: (night(dark.0), night(dark.1), night(dark.2)))
        theme.seed = hex
        theme.letters = pair(takesDarkLetters(light) ? darkLetters : .white, takesDarkLetters(dark) ? darkLetters : .white)
        return theme
    }

    static func color(_ hex: String) -> NSColor {
        let c = parts(hex) ?? parts(firstOwnColor)!
        return rgb(c.0, c.1, c.2)
    }

    static func hex(_ color: NSColor) -> String? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    /// How well one colour shows on another, from 1 to 21. Small text needs 4.5.
    static func contrast(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> CGFloat {
        let (a, b) = (brightness(a), brightness(b))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private static let darkLetters = rgb(0.08, 0.08, 0.09)
    private static func takesDarkLetters(_ c: Parts) -> Bool { brightness(c) >= 0.3 }

    private static func brightness(_ c: Parts) -> CGFloat {
        func linear(_ x: CGFloat) -> CGFloat { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.0) + 0.7152 * linear(c.1) + 0.0722 * linear(c.2)
    }

    private static func parts(_ hex: String) -> Parts? {
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let n = Int(hex, radix: 16) else { return nil }
        return (CGFloat(n >> 16) / 255, CGFloat(n >> 8 & 255) / 255, CGFloat(n & 255) / 255)
    }

    /// The upper end of a gradient is this much lighter than the accent, and has letters on it too.
    private static let lightLift: CGFloat = 0.04, darkLift: CGFloat = 0.02

    private static func lift(_ c: Parts, _ by: CGFloat) -> Parts {
        func one(_ x: CGFloat) -> CGFloat { min(max(x + by, 0), 1) }
        return (one(c.0), one(c.1), one(c.2))
    }

    private static func fitted(_ c: Parts, _ by: CGFloat, _ range: ClosedRange<CGFloat>) -> Parts {
        var c = c
        while brightness(c) > range.upperBound { c = (c.0 * 0.98, c.1 * 0.98, c.2 * 0.98) }
        while !takesDarkLetters(c), contrast(lift(c, by), (1, 1, 1)) < 4.6 { c = (c.0 * 0.98, c.1 * 0.98, c.2 * 0.98) }
        while brightness(c) < range.lowerBound { c = (c.0 + (1 - c.0) * 0.02, c.1 + (1 - c.1) * 0.02, c.2 + (1 - c.2) * 0.02) }
        return c
    }

    private typealias Parts = (CGFloat, CGFloat, CGFloat)

    private init(id: String, name: String, accent: NSColor, top: NSColor, bottom: NSColor, glass: NSColor, windowWash: NSColor, windowSolid: NSColor, bodyShade: NSColor, button: NSColor) {
        (self.id, self.name, self.accent, self.top, self.bottom, self.glass, self.windowWash, self.windowSolid, self.bodyShade, self.button) = (id, name, accent, top, bottom, glass, windowWash, windowSolid, bodyShade, button)
    }

    private init(id: String, name: String, light: Parts, dark: Parts, paper: Parts, night: Parts) {
        func shade(_ c: Parts, _ by: CGFloat) -> NSColor { let c = Self.lift(c, by); return Self.rgb(c.0, c.1, c.2) }
        self.init(id: id, name: name, accent: Self.pair(shade(light, 0), shade(dark, 0)), top: Self.pair(shade(light, Self.lightLift), shade(dark, Self.darkLift)), bottom: Self.pair(shade(light, -0.03), shade(dark, -0.05)),
                  glass: Self.pair(shade(paper, -0.02), shade(night, 0.03)),
                  windowWash: Self.pair(Self.rgb(paper.0, paper.1, paper.2, 0.76), Self.rgb(night.0, night.1, night.2, 0.76)), windowSolid: Self.pair(shade(paper, -0.01), shade(night, 0.01)),
                  bodyShade: Self.pair(NSColor(white: 0, alpha: 0.08), NSColor(white: 0, alpha: 0.24)), button: Self.pair(.white, shade(night, 0.2)))
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    static func pair(_ light: NSColor, _ dark: NSColor) -> NSColor { NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light } }
}
