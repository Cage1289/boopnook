// Boopnook's looks. The island is always black where it meets the notch; everything
// else, the panel's paper, the landscape and what drifts through it, is the
// theme's. Progress is drawn round the edge of a shape, not in a bar inside it.
import AppKit
import SwiftUI
import RimModules

/// What floats through a theme's landscape.
enum Drift: Equatable { case nothing, stars, petals, leaves, bubbles, snow, hearts, sparks, clouds }

private func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color { Color(red: red, green: green, blue: blue) }

/// Everything a theme decides.
struct ThemeLook {
    /// The two accent colours.
    let colors: [Color]
    var isLight = false
    /// The panel, top to bottom.
    let paper: [Color]
    var ink = Color.white
    /// The landscape: sky from the top, then the far hill and the near one.
    let sky: [Color]
    let hills: [Color]
    /// The sun or moon, if it is out.
    var orb: Color?
    var isMoon = true
    /// The colour the open island warms to, below the notch.
    let night: Color
    let drift: Drift
}

extension AccentTheme {
    var look: ThemeLook {
        switch self {
        case .aurora:
            return ThemeLook(colors: [rgb(0.25, 0.90, 0.76), rgb(0.58, 0.46, 1)],
                             paper: [rgb(0.07, 0.08, 0.14), rgb(0.07, 0.11, 0.15)],
                             sky: [rgb(0.08, 0.08, 0.24), rgb(0.17, 0.25, 0.46), rgb(0.3, 0.6, 0.6)],
                             hills: [rgb(0.14, 0.34, 0.4), rgb(0.09, 0.21, 0.29)], orb: rgb(0.93, 0.98, 1),
                             night: rgb(0.06, 0.17, 0.24), drift: .stars)
        case .ember:
            return ThemeLook(colors: [rgb(1, 0.66, 0.26), rgb(1, 0.3, 0.56)],
                             paper: [rgb(0.14, 0.07, 0.12), rgb(0.12, 0.07, 0.09)],
                             sky: [rgb(0.27, 0.11, 0.32), rgb(0.82, 0.3, 0.4), rgb(1, 0.7, 0.42)],
                             hills: [rgb(0.5, 0.17, 0.3), rgb(0.3, 0.1, 0.22)], orb: rgb(1, 0.88, 0.6), isMoon: false,
                             night: rgb(0.28, 0.09, 0.14), drift: .sparks)
        case .lagoon:
            return ThemeLook(colors: [rgb(0.24, 0.64, 1), rgb(0.36, 0.94, 0.7)],
                             paper: [rgb(0.04, 0.09, 0.16), rgb(0.04, 0.13, 0.18)],
                             sky: [rgb(0.05, 0.2, 0.42), rgb(0.08, 0.42, 0.62), rgb(0.25, 0.72, 0.74)],
                             hills: [rgb(0.1, 0.46, 0.55), rgb(0.93, 0.82, 0.6)],
                             night: rgb(0.03, 0.2, 0.3), drift: .bubbles)
        case .graphite:
            return ThemeLook(colors: [Color(white: 0.97), rgb(0.56, 0.6, 0.68)],
                             paper: [rgb(0.08, 0.08, 0.1), rgb(0.07, 0.07, 0.09)],
                             sky: [rgb(0.15, 0.16, 0.19), rgb(0.24, 0.26, 0.31)],
                             hills: [rgb(0.19, 0.2, 0.24), rgb(0.13, 0.14, 0.17)], orb: Color(white: 0.85),
                             night: rgb(0.09, 0.09, 0.11), drift: .nothing)
        case .sakura:
            return ThemeLook(colors: [rgb(1, 0.5, 0.67), rgb(1, 0.72, 0.62)], isLight: true,
                             paper: [rgb(1, 0.955, 0.965), rgb(1, 0.91, 0.94)], ink: rgb(0.36, 0.16, 0.25),
                             sky: [rgb(1, 0.79, 0.87), rgb(1, 0.89, 0.92), rgb(1, 0.97, 0.94)],
                             hills: [rgb(1, 0.73, 0.82), rgb(0.7, 0.86, 0.66)], orb: rgb(1, 0.98, 0.93), isMoon: false,
                             night: rgb(0.33, 0.1, 0.21), drift: .petals)
        case .matcha:
            return ThemeLook(colors: [rgb(0.45, 0.76, 0.4), rgb(0.79, 0.86, 0.38)], isLight: true,
                             paper: [rgb(0.965, 0.985, 0.93), rgb(0.91, 0.95, 0.85)], ink: rgb(0.15, 0.26, 0.15),
                             sky: [rgb(0.78, 0.92, 0.78), rgb(0.94, 0.98, 0.86)],
                             hills: [rgb(0.6, 0.81, 0.53), rgb(0.43, 0.68, 0.39)], orb: rgb(1, 0.95, 0.68), isMoon: false,
                             night: rgb(0.08, 0.22, 0.1), drift: .leaves)
        case .honey:
            return ThemeLook(colors: [rgb(1, 0.74, 0.22), rgb(1, 0.54, 0.36)], isLight: true,
                             paper: [rgb(1, 0.98, 0.91), rgb(1, 0.945, 0.82)], ink: rgb(0.34, 0.21, 0.07),
                             sky: [rgb(1, 0.85, 0.5), rgb(1, 0.95, 0.76)],
                             hills: [rgb(1, 0.75, 0.36), rgb(0.94, 0.61, 0.25)], orb: rgb(1, 0.99, 0.88), isMoon: false,
                             night: rgb(0.28, 0.17, 0.04), drift: .hearts)
        case .candy:
            return ThemeLook(colors: [rgb(1, 0.55, 0.8), rgb(0.5, 0.71, 1)], isLight: true,
                             paper: [rgb(0.97, 0.955, 1), rgb(1, 0.93, 0.97)], ink: rgb(0.28, 0.19, 0.42),
                             sky: [rgb(0.7, 0.83, 1), rgb(0.91, 0.84, 1), rgb(1, 0.85, 0.93)],
                             hills: [rgb(0.83, 0.75, 1), rgb(1, 0.72, 0.86)], orb: rgb(1, 0.97, 0.8), isMoon: false,
                             night: rgb(0.21, 0.12, 0.33), drift: .clouds)
        case .lullaby:
            return ThemeLook(colors: [rgb(0.75, 0.67, 1), rgb(1, 0.71, 0.86)],
                             paper: [rgb(0.11, 0.09, 0.2), rgb(0.14, 0.1, 0.23)],
                             sky: [rgb(0.12, 0.09, 0.3), rgb(0.32, 0.24, 0.56), rgb(0.68, 0.5, 0.76)],
                             hills: [rgb(0.28, 0.21, 0.5), rgb(0.18, 0.13, 0.36)], orb: rgb(1, 0.95, 0.78),
                             night: rgb(0.17, 0.11, 0.35), drift: .stars)
        case .snowday:
            return ThemeLook(colors: [rgb(0.38, 0.68, 1), rgb(0.6, 0.86, 1)], isLight: true,
                             paper: [rgb(0.955, 0.98, 1), rgb(0.89, 0.945, 1)], ink: rgb(0.12, 0.22, 0.38),
                             sky: [rgb(0.62, 0.79, 0.97), rgb(0.86, 0.94, 1)],
                             hills: [rgb(0.8, 0.9, 0.99), .white], orb: rgb(1, 0.99, 0.92), isMoon: false,
                             night: rgb(0.07, 0.17, 0.31), drift: .snow)
        }
    }

    var colors: [Color] { look.colors }
    var lead: Color { colors[0] }
    var gradient: LinearGradient { LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing) }
    /// Writing on the accent colours.
    var onAccent: Color { look.isLight ? look.ink : .black }
}

private struct InkKey: EnvironmentKey { static let defaultValue = Color.white }

extension EnvironmentValues {
    /// The colour of writing here: white on the island, the theme's on its paper.
    var ink: Color {
        get { self[InkKey.self] }
        set { self[InkKey.self] = newValue }
    }
}

enum RimIcon {
    /// A template image for the menu bar: the island's outline and its rim.
    static func menuBar() -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 15), flipped: true) { _ in
            NSColor.black.set()
            let rim = NSBezierPath()
            rim.lineWidth = 1.8
            rim.lineCapStyle = .round
            rim.move(to: NSPoint(x: 2, y: 3))
            rim.curve(to: NSPoint(x: 10, y: 13), controlPoint1: NSPoint(x: 2, y: 11),
                      controlPoint2: NSPoint(x: 4, y: 13))
            rim.curve(to: NSPoint(x: 18, y: 3), controlPoint1: NSPoint(x: 16, y: 13),
                      controlPoint2: NSPoint(x: 18, y: 11))
            rim.stroke()
            NSBezierPath(roundedRect: NSRect(x: 6.5, y: 2, width: 7, height: 4.5), xRadius: 2, yRadius: 2).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Boopnook"
        return image
    }
}
