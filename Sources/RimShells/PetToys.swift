// The things the pet plays with, and the window tops it can climb onto.
import AppKit
import QuartzCore
import SwiftUI
import RimModules

/// One toy in a small window of its own.
@MainActor
final class ToyWindow {
    static let size = CGSize(width: 56, height: 56)

    private let panel = PetPanel()
    private let art = CALayer()

    /// Where the toy's window is, for the check.
    var window: NSWindow { panel }

    /// `pressed`, `dragged` and `released` are for a ball, which can be thrown.
    init(_ kind: PetPlay.Kind, pet: PetKind, accent: AccentTheme,
         pressed: @escaping (NSPoint) -> Void = { _ in }, dragged: @escaping (NSPoint) -> Void = { _ in },
         released: @escaping () -> Void = {}) {
        let handle = PetHandle(frame: NSRect(origin: .zero, size: Self.size))
        handle.wantsLayer = true
        handle.pressed = pressed
        handle.dragged = dragged
        handle.released = released
        handle.unregisterDraggedTypes()
        art.bounds = CGRect(origin: .zero, size: Self.size)
        art.position = CGPoint(x: Self.size.width / 2, y: Self.size.height / 2)
        art.shadowOpacity = 0.3
        art.shadowRadius = 1.6
        art.shadowOffset = CGSize(width: 0, height: -0.6)
        handle.layer?.addSublayer(art)
        panel.setContentSize(Self.size)
        panel.contentView = handle
        // Only a ball is for picking up; nothing else should catch a click. Said
        // outright, as drawn layers alone are not reliably seen as solid.
        panel.ignoresMouseEvents = kind != .ball
        switch kind {
        case .ball: pet == .cat ? yarn(accent) : ball(accent)
        case .treat: treat(for: pet)
        case .butterfly: butterfly(accent)
        case .follow, .bubbles: break
        }
    }

    func show(_ toy: ToyMotion, left: CGFloat) {
        panel.setFrameOrigin(NSPoint(x: ((toy.position.x - Self.size.width / 2) * 2).rounded() / 2,
                                     y: ((toy.position.y - Self.size.height / 2) * 2).rounded() / 2))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let size = max(0.05, left)
        art.transform = CATransform3DScale(CATransform3DMakeRotation(-toy.spin, 0, 0, 1), size, size, 1)
        CATransaction.commit()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func close() {
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }

    // MARK: drawing (y upwards)

    private func shape(_ path: CGPath, fill: NSColor? = nil, stroke: NSColor? = nil, width: CGFloat = 0,
                       in parent: CALayer? = nil) {
        let layer = CAShapeLayer()
        layer.path = path
        layer.fillColor = fill?.cgColor
        layer.strokeColor = stroke?.cgColor
        layer.lineWidth = width
        layer.lineCap = .round
        layer.contentsScale = 2
        (parent ?? art).addSublayer(layer)
    }

    private func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2), transform: nil)
    }

    private func ball(_ accent: AccentTheme) {
        shape(circle(28, 28, 13), fill: NSColor(accent.colors[0]), stroke: NSColor(PetCoat.ink.opacity(0.25)), width: 0.8)
        let stripe = CGMutablePath()
        stripe.move(to: CGPoint(x: 17, y: 34))
        stripe.addCurve(to: CGPoint(x: 39, y: 22), control1: CGPoint(x: 30, y: 36), control2: CGPoint(x: 27, y: 20))
        shape(stripe, stroke: .white, width: 4)
        shape(circle(23, 34, 3), fill: NSColor.white.withAlphaComponent(0.75))
    }

    private func yarn(_ accent: AccentTheme) {
        let wool = NSColor(accent.colors[1])
        let pale = NSColor.white.withAlphaComponent(0.65)
        shape(circle(28, 28, 13), fill: wool)
        for (from, to, bend) in [(CGPoint(x: 16, y: 32), CGPoint(x: 38, y: 36), CGPoint(x: 27, y: 24)),
                                 (CGPoint(x: 17, y: 23), CGPoint(x: 41, y: 29), CGPoint(x: 27, y: 37)),
                                 (CGPoint(x: 21, y: 18), CGPoint(x: 36, y: 17), CGPoint(x: 30, y: 30))] {
            let strand = CGMutablePath()
            strand.move(to: from)
            strand.addQuadCurve(to: to, control: bend)
            shape(strand, stroke: pale, width: 1.6)
        }
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 38, y: 20))
        tail.addCurve(to: CGPoint(x: 52, y: 17), control1: CGPoint(x: 45, y: 12), control2: CGPoint(x: 46, y: 24))
        shape(tail, stroke: wool, width: 2)
    }

    private func treat(for pet: PetKind) {
        switch pet {
        case .dog:
            let bone = NSColor(Color(red: 1, green: 0.96, blue: 0.88))
            shape(CGPath(roundedRect: CGRect(x: 18, y: 25, width: 20, height: 7), cornerWidth: 3, cornerHeight: 3,
                         transform: nil), fill: bone)
            for x in [CGFloat(18), 38] {
                for y in [CGFloat(25), 32] { shape(circle(x, y, 4.6), fill: bone) }
            }
        case .fox:
            // A strawberry.
            let berry = CGMutablePath()
            berry.move(to: CGPoint(x: 28, y: 14))
            berry.addCurve(to: CGPoint(x: 28, y: 37), control1: CGPoint(x: 46, y: 22), control2: CGPoint(x: 42, y: 42))
            berry.addCurve(to: CGPoint(x: 28, y: 14), control1: CGPoint(x: 14, y: 42), control2: CGPoint(x: 10, y: 22))
            shape(berry, fill: NSColor(Color(red: 1, green: 0.32, blue: 0.4)))
            for (x, y) in [(CGFloat(22), CGFloat(31)), (30, 30), (26, 24), (34, 25), (29, 19)] {
                shape(circle(x, y, 0.9), fill: NSColor(Color(red: 1, green: 0.88, blue: 0.6)))
            }
            for turn in [CGFloat(-0.7), 0, 0.7] {
                let leaf = CGMutablePath()
                leaf.move(to: CGPoint(x: 28, y: 36))
                leaf.addLine(to: CGPoint(x: 28 + sin(turn) * 9, y: 36 + cos(turn) * 6))
                shape(leaf, stroke: NSColor(Color(red: 0.36, green: 0.76, blue: 0.34)), width: 4)
            }
        case .panda:
            // A stick of bamboo.
            let green = NSColor(Color(red: 0.5, green: 0.8, blue: 0.36)), dark = NSColor(Color(red: 0.32, green: 0.6, blue: 0.24))
            for x in [CGFloat(10), 22, 34] {
                shape(CGPath(roundedRect: CGRect(x: x, y: 24, width: 11.4, height: 9), cornerWidth: 2.5, cornerHeight: 2.5,
                             transform: nil), fill: green, stroke: dark, width: 1)
            }
            let leaf = CGMutablePath()
            leaf.move(to: CGPoint(x: 33, y: 33))
            leaf.addQuadCurve(to: CGPoint(x: 46, y: 43), control: CGPoint(x: 36, y: 43))
            leaf.addQuadCurve(to: CGPoint(x: 33, y: 33), control: CGPoint(x: 44, y: 34))
            shape(leaf, fill: green)
        case .hamster:
            // A sunflower seed.
            let seed = CGMutablePath()
            seed.move(to: CGPoint(x: 28, y: 41))
            seed.addCurve(to: CGPoint(x: 28, y: 15), control1: CGPoint(x: 40, y: 28), control2: CGPoint(x: 38, y: 15))
            seed.addCurve(to: CGPoint(x: 28, y: 41), control1: CGPoint(x: 18, y: 15), control2: CGPoint(x: 16, y: 28))
            shape(seed, fill: NSColor(Color(red: 0.33, green: 0.28, blue: 0.3)))
            for x in [CGFloat(-3.4), 0, 3.4] {
                let stripe = CGMutablePath()
                stripe.move(to: CGPoint(x: 28 + x * 0.4, y: 35))
                stripe.addLine(to: CGPoint(x: 28 + x, y: 19))
                shape(stripe, stroke: NSColor(white: 0.93, alpha: 1), width: 1.5)
            }
        case .bunny:
            let root = CGMutablePath()
            root.move(to: CGPoint(x: 13, y: 21))
            root.addQuadCurve(to: CGPoint(x: 35, y: 38), control: CGPoint(x: 27, y: 37))
            root.addQuadCurve(to: CGPoint(x: 13, y: 21), control: CGPoint(x: 37, y: 24))
            shape(root, fill: NSColor(Color(red: 1, green: 0.56, blue: 0.2)))
            for end in [CGPoint(x: 45, y: 42), CGPoint(x: 41, y: 48), CGPoint(x: 47, y: 34)] {
                let leaf = CGMutablePath()
                leaf.move(to: CGPoint(x: 34, y: 34))
                leaf.addLine(to: end)
                shape(leaf, stroke: NSColor(Color(red: 0.36, green: 0.76, blue: 0.34)), width: 4)
            }
        default:
            let skin = NSColor(Color(red: 0.45, green: 0.74, blue: 0.96))
            shape(CGPath(ellipseIn: CGRect(x: 15, y: 21, width: 25, height: 15), transform: nil), fill: skin)
            let fin = CGMutablePath()
            fin.move(to: CGPoint(x: 37, y: 28.5))
            fin.addLine(to: CGPoint(x: 49, y: 37))
            fin.addLine(to: CGPoint(x: 49, y: 20))
            fin.closeSubpath()
            shape(fin, fill: skin)
            shape(circle(22, 30.5, 2.2), fill: NSColor(PetCoat.ink))
        }
    }

    private func butterfly(_ accent: AccentTheme) {
        let wings = NSColor(Color(red: 1, green: 0.62, blue: 0.78))
        let edge = NSColor(Color(red: 1, green: 0.85, blue: 0.4))
        for side in [CGFloat(-1), 1] {
            let wing = CALayer()
            wing.bounds = art.bounds
            wing.position = CGPoint(x: 28, y: 28)
            art.addSublayer(wing)
            shape(CGPath(ellipseIn: CGRect(x: side < 0 ? 12 : 28, y: 27, width: 16, height: 15), transform: nil),
                  fill: wings, in: wing)
            shape(CGPath(ellipseIn: CGRect(x: side < 0 ? 17 : 28, y: 18, width: 11, height: 11), transform: nil),
                  fill: edge, in: wing)
            shape(circle(28 + side * 9, 35, 2.6), fill: .white, in: wing)
            let flap = CABasicAnimation(keyPath: "transform.scale.x")
            flap.fromValue = 1
            flap.toValue = 0.25
            flap.duration = 0.11
            flap.autoreverses = true
            flap.repeatCount = .infinity
            wing.add(flap, forKey: "flap")
        }
        shape(CGPath(roundedRect: CGRect(x: 26.4, y: 21, width: 3.2, height: 18), cornerWidth: 1.6,
                     cornerHeight: 1.6, transform: nil), fill: NSColor(PetCoat.ink))
    }
}

/// Soap bubbles over the floor, all in one window. It lets clicks through but for
/// where a bubble is.
@MainActor
final class SoapWindow {
    private static let height: CGFloat = 330
    private let panel = PetPanel()
    private let corner: CGPoint
    private var drawn: [CALayer] = []

    var window: NSWindow { panel }

    init(at middle: CGPoint, pressed: @escaping (NSPoint) -> Void) {
        let width = PetPlay.soapReach * 2 + 40
        corner = CGPoint(x: middle.x - width / 2, y: middle.y)
        let handle = PetHandle(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        handle.wantsLayer = true
        handle.pressed = pressed
        handle.unregisterDraggedTypes()
        panel.setFrame(NSRect(origin: corner, size: handle.frame.size), display: false)
        panel.contentView = handle
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
    }

    func show(_ soap: [SoapBubble], pointer: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, bubble) in soap.enumerated() {
            if index == drawn.count { blow(bubble) }
            guard index < drawn.count, !drawn[index].isHidden else { continue }
            let at = CGPoint(x: bubble.position.x - corner.x, y: bubble.position.y - corner.y)
            drawn[index].position = at
            if bubble.isPopped {
                drawn[index].isHidden = true
                splash(at, bubble.radius)
            }
        }
        CATransaction.commit()
        // A little before the pointer gets there: the bubble moves, and the window
        // server takes a moment to hear of it.
        let isOnOne = soap.contains {
            !$0.isPopped && hypot($0.position.x - pointer.x, $0.position.y - pointer.y) <= $0.radius + 24
        }
        if panel.ignoresMouseEvents == isOnOne { panel.ignoresMouseEvents = !isOnOne }
    }

    func close() {
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }

    private func blow(_ bubble: SoapBubble) {
        let size = bubble.radius * 2, ball = CAShapeLayer()
        ball.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        ball.path = CGPath(ellipseIn: ball.bounds, transform: nil)
        ball.fillColor = NSColor(red: 0.8, green: 0.92, blue: 1, alpha: 0.24).cgColor
        ball.strokeColor = NSColor(red: 0.55, green: 0.78, blue: 1, alpha: 0.9).cgColor
        ball.lineWidth = 1.2
        // Pink where the light comes through, white where it glances off.
        for (from, to, colour, width) in [(CGFloat.pi * 1.55, CGFloat.pi * 1.95, NSColor(PetCoat.pink), CGFloat(2)),
                                          (.pi * 0.6, .pi * 0.95, .white, 2.6)] {
            let arc = CAShapeLayer(), path = CGMutablePath()
            path.addArc(center: CGPoint(x: bubble.radius, y: bubble.radius), radius: bubble.radius * 0.76, startAngle: from,
                        endAngle: to, clockwise: false)
            arc.path = path
            arc.fillColor = nil
            arc.strokeColor = colour.withAlphaComponent(0.85).cgColor
            arc.lineWidth = width
            arc.lineCap = .round
            arc.contentsScale = 2
            ball.addSublayer(arc)
        }
        ball.contentsScale = 2
        panel.contentView?.layer?.addSublayer(ball)
        let grow = CAKeyframeAnimation(keyPath: "transform.scale")
        grow.values = [0.1, 1.12, 0.96, 1]
        grow.duration = 0.5
        ball.add(grow, forKey: "grow")
        drawn.append(ball)
    }

    private func splash(_ point: CGPoint, _ radius: CGFloat) {
        for index in 0..<7 {
            let angle = CGFloat(index) / 7 * 2 * .pi, drop = CAShapeLayer()
            drop.path = CGPath(ellipseIn: CGRect(x: -1.8, y: -1.8, width: 3.6, height: 3.6), transform: nil)
            drop.fillColor = NSColor(red: 0.62, green: 0.84, blue: 1, alpha: 1).cgColor
            drop.position = CGPoint(x: point.x + cos(angle) * (radius + 9), y: point.y + sin(angle) * (radius + 9))
            drop.opacity = 0
            drop.contentsScale = 2
            panel.contentView?.layer?.addSublayer(drop)
            let fly = CABasicAnimation(keyPath: "position")
            fly.fromValue = CGPoint(x: point.x + cos(angle) * radius * 0.8, y: point.y + sin(angle) * radius * 0.8)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            let both = CAAnimationGroup()
            both.animations = [fly, fade]
            both.duration = 0.34
            drop.add(both, forKey: "fly")
        }
    }
}

/// The top edges of other apps' windows. Reading where windows are needs no
/// permission; their names, which would, are not read.
@MainActor
enum WindowSills {
    private static func perch(_ info: [String: Any], in world: PetWorld) -> PetPerch? {
        guard info[kCGWindowLayer as String] as? Int == 0,
              info[kCGWindowOwnerPID as String] as? Int32 != ProcessInfo.processInfo.processIdentifier,
              info[kCGWindowIsOnscreen as String] as? Bool == true,
              (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.5,
              let id = info[kCGWindowNumber as String] as? UInt32,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds),
              frame.width >= 260, frame.height >= 120,
              let primary = NSScreen.screens.first?.frame.height else { return nil }
        // Window frames are measured from the top of the main display.
        let top = primary - frame.minY
        let minX = max(frame.minX + 34, world.minX)
        let maxX = min(frame.maxX - 34, world.maxX)
        // Room for the pet between the window and the menu bar.
        guard top > world.floor + 110, top < world.home.y + 4, maxX - minX >= 90 else { return nil }
        return PetPerch(id: id, minX: minX, maxX: maxX, y: top)
    }

    /// The frontmost window whose top the pet could sit on.
    static func best(in world: PetWorld) -> PetPerch? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.lazy.compactMap { perch($0, in: world) }.first
    }

    /// The same window now, or nil if it can no longer be sat on.
    static func current(_ id: UInt32, in world: PetWorld) -> PetPerch? {
        let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]] ?? []
        return list.first.flatMap { perch($0, in: world) }
    }
}
