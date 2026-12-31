// The little landscape in each theme, what drifts through it, and confetti.
import AppKit
import QuartzCore
import SwiftUI
import RimModules

/// Pictures of the things that drift, drawn once and kept.
@MainActor
enum DriftArt {
    private static var kept: [String: CGImage] = [:]

    /// The colours each kind comes in.
    static func colours(_ theme: AccentTheme) -> [Color] {
        let look = theme.look
        switch look.drift {
        case .nothing: return []
        case .stars: return [.white, Color(red: 1, green: 0.95, blue: 0.75)]
        case .petals: return [Color(red: 1, green: 0.68, blue: 0.8), Color(red: 1, green: 0.84, blue: 0.9)]
        case .leaves: return [Color(red: 0.5, green: 0.78, blue: 0.4), Color(red: 0.78, green: 0.86, blue: 0.45)]
        case .bubbles, .snow, .clouds: return [.white]
        case .hearts: return [Color(red: 1, green: 0.5, blue: 0.45), Color(red: 1, green: 0.78, blue: 0.35)]
        case .sparks: return [Color(red: 1, green: 0.8, blue: 0.4), Color(red: 1, green: 0.5, blue: 0.35)]
        }
    }

    static func path(_ drift: Drift, in box: CGRect) -> CGPath {
        let path = CGMutablePath()
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: box.minX + box.width * x, y: box.minY + box.height * y) }
        switch drift {
        case .nothing:
            break
        case .stars:
            // Four points, pinched in the middle.
            path.move(to: at(0.5, 0))
            for (corner, end) in [((0.56, 0.44), (1.0, 0.5)), ((0.56, 0.56), (0.5, 1.0)), ((0.44, 0.56), (0.0, 0.5)), ((0.44, 0.44), (0.5, 0.0))] {
                path.addQuadCurve(to: at(end.0, end.1), control: at(corner.0, corner.1))
            }
        case .petals:
            path.move(to: at(0.5, 1))
            path.addCurve(to: at(0.38, 0.06), control1: at(0, 0.75), control2: at(0.05, 0.15))
            path.addLine(to: at(0.5, 0.18))
            path.addLine(to: at(0.62, 0.06))
            path.addCurve(to: at(0.5, 1), control1: at(0.95, 0.15), control2: at(1, 0.75))
        case .leaves:
            path.move(to: at(0, 1))
            path.addQuadCurve(to: at(1, 0), control: at(0.02, 0.05))
            path.addQuadCurve(to: at(0, 1), control: at(0.98, 0.95))
        case .bubbles, .snow, .sparks:
            path.addEllipse(in: box)
        case .hearts:
            return PetRig.heart(in: box)
        case .clouds:
            path.addEllipse(in: CGRect(x: at(0, 0.45).x, y: at(0, 0.45).y, width: box.width * 0.45, height: box.height * 0.5))
            path.addEllipse(in: CGRect(x: at(0.22, 0.1).x, y: at(0.22, 0.1).y, width: box.width * 0.46, height: box.height * 0.75))
            path.addEllipse(in: CGRect(x: at(0.55, 0.38).x, y: at(0.55, 0.38).y, width: box.width * 0.45, height: box.height * 0.56))
            path.addRect(CGRect(x: at(0.2, 0.6).x, y: at(0.2, 0.6).y, width: box.width * 0.6, height: box.height * 0.35))
        }
        path.closeSubpath()
        return path
    }

    static func size(_ drift: Drift) -> CGSize {
        switch drift {
        case .clouds: return CGSize(width: 44, height: 22)
        case .bubbles: return CGSize(width: 10, height: 10)
        case .snow: return CGSize(width: 6, height: 6)
        case .sparks: return CGSize(width: 4, height: 4)
        case .stars: return CGSize(width: 9, height: 9)
        default: return CGSize(width: 11, height: 10)
        }
    }

    /// Twice the size it is shown at, for sharp screens.
    static func picture(_ drift: Drift, _ colour: Color) -> CGImage? {
        let key = "\(drift) \(colour)"
        if let image = kept[key] { return image }
        let size = size(drift)
        guard let context = CGContext(data: nil, width: Int(size.width * 2 + 4), height: Int(size.height * 2 + 4),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // The paths have y downwards.
        context.translateBy(x: 0, y: size.height * 2 + 4)
        context.scaleBy(x: 1, y: -1)
        context.addPath(path(drift, in: CGRect(x: 2, y: 2, width: size.width * 2, height: size.height * 2)))
        let paint = NSColor(colour)
        if drift == .bubbles {
            context.setStrokeColor(paint.withAlphaComponent(0.8).cgColor)
            context.setLineWidth(1.8)
            context.strokePath()
            context.setFillColor(paint.withAlphaComponent(0.8).cgColor)
            context.fillEllipse(in: CGRect(x: 6, y: 6, width: 5, height: 4))
        } else {
            context.setFillColor(paint.cgColor)
            context.fillPath()
        }
        let image = context.makeImage()
        kept[key] = image
        return image
    }
}

/// What drifts, run by Core Animation. It is only ever inside something that is
/// open, and never moves for someone who has asked for less motion.
struct Drifting: View {
    let theme: AccentTheme
    var strength: Double = 1
    @Environment(\.islandIsStill) private var isStill
    @Environment(\.accessibilityReduceMotion) private var wantsCalm

    var body: some View {
        if isStill || wantsCalm { scattered } else { Emitter(theme: theme).opacity(strength).allowsHitTesting(false) }
    }

    /// The same things holding still.
    private var scattered: some View {
        Canvas { context, size in
            let drift = theme.look.drift, colours = DriftArt.colours(theme)
            guard !colours.isEmpty else { return }
            for index in 0..<(drift == .clouds ? 3 : 14) {
                let across = Double((index * 61 + 17) % 100) / 100, down = Double((index * 37 + 11) % 90) / 100
                let shape = DriftArt.size(drift), scale = 0.6 + Double(index % 4) * 0.18
                let box = CGRect(x: across * size.width, y: down * size.height, width: shape.width * scale, height: shape.height * scale)
                let path = Path(DriftArt.path(drift, in: box)), paint = colours[index % colours.count].opacity(0.75)
                if drift == .bubbles { context.stroke(path, with: .color(paint), lineWidth: 1) } else { context.fill(path, with: .color(paint)) }
            }
        }
        .opacity(strength)
        .allowsHitTesting(false)
    }

    private struct Emitter: NSViewRepresentable {
        let theme: AccentTheme
        func makeNSView(context: Context) -> DriftView { DriftView() }
        func updateNSView(_ view: DriftView, context: Context) { view.theme = theme }
    }

    final class DriftView: NSView {
        /// A line gives off its cells square to itself, so angles start from there.
        static let down: CGFloat = 0
        private let emitter = CAEmitterLayer()
        var theme: AccentTheme? { didSet { if theme != oldValue { fill() } } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.addSublayer(emitter)
        }

        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            emitter.frame = bounds
            place()
            CATransaction.commit()
        }

        private func place() {
            guard let drift = theme?.look.drift else { return }
            emitter.emitterShape = .line
            switch drift {
            case .bubbles, .hearts, .sparks:
                emitter.emitterPosition = CGPoint(x: bounds.midX, y: -8)
                emitter.emitterSize = CGSize(width: bounds.width, height: 1)
            case .stars:
                emitter.emitterShape = .rectangle
                emitter.emitterPosition = CGPoint(x: bounds.midX, y: bounds.midY * 1.15)
                emitter.emitterSize = CGSize(width: bounds.width, height: bounds.height * 0.85)
            case .clouds:
                emitter.emitterShape = .rectangle
                emitter.emitterPosition = CGPoint(x: -34, y: bounds.height * 0.72)
                emitter.emitterSize = CGSize(width: 1, height: bounds.height * 0.4)
            default:
                emitter.emitterPosition = CGPoint(x: bounds.midX, y: bounds.height + 8)
                emitter.emitterSize = CGSize(width: bounds.width * 1.2, height: 1)
            }
        }

        private func fill() {
            guard let theme else { return }
            let drift = theme.look.drift
            emitter.emitterCells = DriftArt.colours(theme).map { colour in
                let cell = CAEmitterCell()
                cell.contents = DriftArt.picture(drift, colour)
                cell.contentsScale = 2
                cell.scale = 0.8
                cell.scaleRange = 0.35
                switch drift {
                case .stars:
                    // Twinkles where it stands.
                    cell.birthRate = 2.4
                    cell.lifetime = 2.6
                    cell.scale = 0.1
                    cell.scaleSpeed = 0.35
                    cell.alphaSpeed = -0.4
                case .petals, .leaves, .snow:
                    cell.birthRate = drift == .snow ? 5 : 1.3
                    cell.lifetime = 14
                    cell.velocity = drift == .snow ? 22 : 17
                    cell.velocityRange = 8
                    cell.emissionLongitude = Self.down
                    cell.emissionRange = 0.7
                    cell.xAcceleration = drift == .snow ? 0 : 2
                    cell.spin = drift == .snow ? 0 : 0.8
                    cell.spinRange = 1.4
                case .bubbles, .hearts, .sparks:
                    cell.birthRate = drift == .sparks ? 5 : 1.8
                    cell.lifetime = drift == .sparks ? 5 : 9
                    cell.velocity = 20
                    cell.velocityRange = 10
                    cell.emissionLongitude = Self.down + .pi
                    cell.emissionRange = 0.5
                    cell.alphaSpeed = drift == .sparks ? -0.2 : -0.09
                case .clouds:
                    cell.birthRate = 0.13
                    cell.lifetime = 60
                    cell.velocity = 8
                    cell.velocityRange = 4
                    cell.scale = 1
                    cell.color = CGColor(red: 1, green: 1, blue: 1, alpha: 0.85)
                case .nothing:
                    cell.birthRate = 0
                }
                return cell
            }
            // Already under way when it is first seen.
            emitter.beginTime = CACurrentMediaTime() - (drift == .clouds ? 45 : 9)
            place()
        }
    }
}

/// Sky, sun or moon, two hills and the weather.
struct Diorama: View {
    let theme: AccentTheme

    var body: some View {
        let look = theme.look
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                LinearGradient(colors: look.sky, startPoint: .top, endPoint: .bottom)
                if let orb = look.orb {
                    ZStack {
                        Circle().fill(orb.opacity(0.22)).frame(width: 58, height: 58)
                        if look.isMoon {
                            Circle().subtracting(Circle().offset(x: 11, y: -5).scale(0.92)).fill(orb).frame(width: 34, height: 34)
                                .rotationEffect(.degrees(-12))
                        } else {
                            Circle().fill(orb).frame(width: 36, height: 36)
                        }
                    }
                    .position(x: size.width * 0.8, y: size.height * 0.3)
                }
                Drifting(theme: theme)
                Hill(peak: 0.3, height: 0.36).fill(look.hills[0])
                Hill(peak: 0.68, height: 0.25).fill(look.hills[1])
                tufts(size, look)
            }
        }
        .clipped()
    }

    /// Dots of colour on the near hill: flowers, pebbles or shells.
    private func tufts(_ size: CGSize, _ look: ThemeLook) -> some View {
        Canvas { context, size in
            for index in 0..<9 {
                let x = size.width * (Double((index * 43 + 9) % 100) / 100)
                let y = size.height * (0.88 + Double(index % 3) * 0.04)
                let paint = index % 2 == 0 ? look.colors[0] : look.isLight ? Color.white : look.colors[1]
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 4, height: 4)), with: .color(paint.opacity(0.75)))
            }
        }
    }

    /// One swell of ground, across the whole width.
    struct Hill: Shape {
        /// Where the top is, from the left, and how high, both 0 to 1.
        let peak: CGFloat
        let height: CGFloat

        func path(in rect: CGRect) -> Path {
            let top = rect.maxY - rect.height * height, low = rect.maxY - rect.height * height * 0.45
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: low))
            path.addCurve(to: CGPoint(x: rect.minX + rect.width * peak, y: top),
                          control1: CGPoint(x: rect.minX + rect.width * peak * 0.4, y: low),
                          control2: CGPoint(x: rect.minX + rect.width * peak * 0.55, y: top))
            path.addCurve(to: CGPoint(x: rect.maxX, y: low),
                          control1: CGPoint(x: rect.minX + rect.width * (peak + (1 - peak) * 0.45), y: top),
                          control2: CGPoint(x: rect.minX + rect.width * (peak + (1 - peak) * 0.6), y: low))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
            return path
        }
    }
}

/// A burst of paper from a point on the screen, gone in three seconds.
@MainActor
enum Confetti {
    static let seconds: TimeInterval = 3.2

    @discardableResult
    static func burst(from point: NSPoint, theme: AccentTheme) -> NSWindow? {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return nil }
        let size = CGSize(width: 560, height: 460)
        let panel = NSPanel(contentRect: NSRect(x: point.x - size.width / 2, y: point.y - size.height, width: size.width,
                                                height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        panel.contentView = view
        let emitter = CAEmitterLayer()
        emitter.frame = view.bounds
        emitter.emitterPosition = CGPoint(x: size.width / 2, y: size.height - 6)
        emitter.emitterSize = CGSize(width: 120, height: 1)
        emitter.emitterShape = .line
        let shapes: [Drift] = [.hearts, .stars, .petals, .snow]
        let paints = theme.colors + [Color(red: 1, green: 0.85, blue: 0.35), PetCoat.pink]
        emitter.emitterCells = shapes.enumerated().flatMap { index, shape in
            [paints[index % paints.count], paints[(index + 1) % paints.count]].map { colour in
                let cell = CAEmitterCell()
                cell.contents = DriftArt.picture(shape, colour)
                cell.contentsScale = 2
                cell.birthRate = 26
                cell.lifetime = 3
                cell.velocity = 190
                cell.velocityRange = 130
                cell.emissionLongitude = Drifting.DriftView.down
                cell.emissionRange = 1.25
                cell.yAcceleration = -210
                cell.spin = 2
                cell.spinRange = 5
                cell.scale = 0.95
                cell.scaleRange = 0.4
                cell.alphaSpeed = -0.3
                return cell
            }
        }
        view.layer?.addSublayer(emitter)
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { MainActor.assumeIsolated { emitter.birthRate = 0 } }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { panel.close() } }
        return panel
    }
}
