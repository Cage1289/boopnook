// The things a pet does things with: a tub, a brush, a mug, a cushion, a
// cardboard box, a skateboard and more. Drawn as layers beside the pet's own, so
// that a bath costs no more than a yawn. Coordinates are the rig's: y downwards,
// the pet facing right.
import AppKit
import QuartzCore
import SwiftUI
import RimModules

@MainActor
struct PetProp {
    /// Something for the rig to set going.
    struct Move {
        let layer: CALayer
        let key: String
        let values: [CGFloat]
        let seconds: TimeInterval
        var times: [Double]?
        var phase = 0.0
        var fps: Float = 30
        var once = false
    }

    /// Behind the pet, among its parts, and in front of it.
    let behind = PetProp.board(), among = PetProp.board(), front = PetProp.board()
    /// Where `among` comes between the parts of the pet.
    private(set) var depth: CGFloat = 5.5
    private(set) var moves: [Move] = []

    private let tint: AccentTheme
    private let coat: PetCoat

    private static let ink = NSColor(PetCoat.ink)
    private static let pink = NSColor(PetCoat.pink)
    private static let water = NSColor(red: 0.62, green: 0.84, blue: 1, alpha: 1)

    private static func board() -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: PetRig.canvas)
        return layer
    }

    /// Nothing, for a pose that needs nothing.
    init?(_ pose: PetPose, pet: PetKind, tint: AccentTheme) {
        self.tint = tint
        coat = PetCoat(pet)
        switch pose {
        case .bathe: tub()
        case .shake: drops()
        case .brush: comb()
        case .sip: mug()
        case .cuddle: heart()
        case .nap: bed()
        case .box: carton()
        case .skate: skateboard()
        case .highFive: ring(at: CGPoint(x: 79, y: 58))
        case .sing: microphone()
        case .spin: sparkle([CGPoint(x: 18, y: 58), CGPoint(x: 90, y: 46), CGPoint(x: 86, y: 90)])
        case .peek: paws(30, 78, y: 69, in: front)
        case .special:
            switch pet {
            case .cat: cushion()
            case .dog: diggings()
            case .bunny: sparkle([CGPoint(x: 14, y: 60), CGPoint(x: 94, y: 52), CGPoint(x: 90, y: 88)])
            case .fox: snow()
            case .panda: sneeze()
            case .hamster: wheel()
            case .axolotl: blown()
            case .eyes: return nil
            }
        default: return nil
        }
    }

    // MARK: drawing

    /// A piece placed by its middle, its path measured from there.
    @discardableResult
    private func piece(_ path: CGPath, _ fill: NSColor?, edge: NSColor? = nil, width: CGFloat = 1, at point: CGPoint = .zero,
                       in parent: CALayer) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.path = path
        layer.fillColor = fill?.cgColor
        layer.strokeColor = edge?.cgColor
        layer.lineWidth = edge == nil ? 0 : width
        layer.lineCap = .round
        layer.lineJoin = .round
        layer.position = point
        parent.addSublayer(layer)
        return layer
    }

    private func oval(_ width: CGFloat, _ height: CGFloat? = nil) -> CGPath {
        let height = height ?? width
        return CGPath(ellipseIn: CGRect(x: -width / 2, y: -height / 2, width: width, height: height), transform: nil)
    }

    private func slab(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: min(radius, width / 2),
               cornerHeight: min(radius, height / 2), transform: nil)
    }

    private func line(_ points: [CGPoint], closed: Bool = false) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        if closed { path.closeSubpath() }
        return path
    }

    /// The top half of an oval standing on `y`, and a little below it.
    private func mound(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, below: CGFloat = 0) -> CGPath {
        let path = CGMutablePath(), half = width / 2
        path.move(to: CGPoint(x: x - half, y: y + below))
        path.addLine(to: CGPoint(x: x - half, y: y))
        path.addCurve(to: CGPoint(x: x + half, y: y), control1: CGPoint(x: x - half * 0.7, y: y - height * 1.33),
                      control2: CGPoint(x: x + half * 0.7, y: y - height * 1.33))
        path.addLine(to: CGPoint(x: x + half, y: y + below))
        path.closeSubpath()
        return path
    }

    /// Four points and a waist.
    static func twinkle(_ size: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -size))
        for quarter in 1...4 {
            let angle = CGFloat(quarter) * .pi / 2 - .pi / 2
            path.addQuadCurve(to: CGPoint(x: cos(angle) * size, y: sin(angle) * size), control: .zero)
        }
        path.closeSubpath()
        return path
    }

    private func paws(_ left: CGFloat, _ right: CGFloat, y: CGFloat, in parent: CALayer) {
        for x in [left, right] {
            piece(oval(12, 9.5), NSColor(coat.paw), edge: NSColor(coat.shade), at: CGPoint(x: x, y: y), in: parent)
        }
    }

    /// A clear ball with a glint.
    private func bubble(_ size: CGFloat, at point: CGPoint, in parent: CALayer) -> CALayer {
        let ball = piece(oval(size), NSColor.white.withAlphaComponent(0.28), edge: Self.water, width: 1, at: point, in: parent)
        piece(oval(size * 0.28), .white, at: CGPoint(x: -size * 0.19, y: -size * 0.19), in: ball)
        return ball
    }

    private mutating func move(_ layer: CALayer, _ key: String, _ values: [CGFloat], _ seconds: TimeInterval, at times: [Double]? = nil,
                               phase: Double = 0, fps: Float = 30, once: Bool = false) {
        moves.append(Move(layer: layer, key: key, values: values, seconds: seconds, times: times, phase: phase, fps: fps,
                          once: once))
    }

    /// Up and away, over and over.
    private mutating func rise(_ layer: CALayer, by height: CGFloat, aside: CGFloat = 4, _ seconds: TimeInterval, phase: Double) {
        layer.opacity = 0
        move(layer, "position.y", [0, -height], seconds, at: [0, 1], phase: phase)
        move(layer, "position.x", [0, aside, -aside * 0.4, aside], seconds, phase: phase)
        move(layer, "opacity", [0, 1, 1, 0], seconds, at: [0, 0.12, 0.75, 1], phase: phase)
        move(layer, "transform.scale", [-0.6, 0, 0], seconds, at: [0, 0.3, 1], phase: phase)
    }

    /// Thrown from where it is, falling again; hidden until `start`.
    private mutating func fling(_ layer: CALayer, _ way: CGVector, _ seconds: TimeInterval, phase: Double = 0, from start: Double = 0,
                                until end: Double = 1, once: Bool = false) {
        layer.opacity = 0
        let middle = start + (end - start) * 0.45, on = min(0.999, start + 0.001)
        move(layer, "position.x", [0, 0, way.dx, way.dx], seconds, at: [0, start, end, 1], phase: phase, fps: 60, once: once)
        move(layer, "position.y", [0, 0, way.dy, way.dy * 0.35, way.dy * 0.35], seconds, at: [0, start, middle, end, 1],
             phase: phase, fps: 60, once: once)
        move(layer, "opacity", [0, 0, 1, 1, 0, 0], seconds, at: [0, start, on, middle, end, 1], phase: phase, once: once)
    }

    private mutating func sparkle(_ points: [CGPoint]) {
        for (index, point) in points.enumerated() {
            let star = piece(Self.twinkle(7), NSColor(red: 1, green: 0.9, blue: 0.55, alpha: 1), at: point, in: front)
            star.opacity = 0
            let phase = Double(index) / Double(points.count)
            move(star, "opacity", [0, 1, 0, 0], 1.1, at: [0, 0.25, 0.55, 1], phase: phase)
            move(star, "transform.scale", [-0.7, 0.2, -0.7, -0.7], 1.1, at: [0, 0.25, 0.55, 1], phase: phase)
        }
    }

    /// Asks to be touched.
    private mutating func ring(at point: CGPoint) {
        let ring = piece(oval(24), nil, edge: .white, width: 2, at: point, in: front)
        move(ring, "transform.scale", [-0.25, 0.5], 1.3, at: [0, 1])
        move(ring, "opacity", [0, -1], 1.3, at: [0, 1])
    }

    // MARK: care

    private mutating func tub() {
        let enamel = NSColor(red: 0.98, green: 0.99, blue: 1, alpha: 1), edge = NSColor(red: 0.66, green: 0.75, blue: 0.88, alpha: 1)
        for x in [CGFloat(31), 77] { piece(oval(8, 7), NSColor(tint.lead), at: CGPoint(x: x, y: 105), in: front) }
        let body = CGMutablePath()
        body.move(to: CGPoint(x: 16, y: 80))
        body.addLine(to: CGPoint(x: 92, y: 80))
        body.addCurve(to: CGPoint(x: 74, y: 104), control1: CGPoint(x: 90, y: 97), control2: CGPoint(x: 84, y: 104))
        body.addLine(to: CGPoint(x: 34, y: 104))
        body.addCurve(to: CGPoint(x: 16, y: 80), control1: CGPoint(x: 24, y: 104), control2: CGPoint(x: 18, y: 97))
        piece(body, enamel, edge: edge, in: front)
        piece(slab(24, 92, 60, 4, 2), NSColor(tint.lead).withAlphaComponent(0.35), in: front)
        piece(slab(11, 76, 86, 7, 3.5), enamel, edge: edge, in: front)
        let suds = NSColor(red: 0.8, green: 0.89, blue: 1, alpha: 1)
        for (x, y, size) in [(CGFloat(20), CGFloat(75), CGFloat(12)), (88, 76, 11), (31, 74, 15), (76, 74, 15), (42, 76, 13), (65, 76, 13)] {
            piece(oval(size), .white, edge: suds, at: CGPoint(x: x, y: y), in: front)
        }
        // A hat of foam.
        let hat = CALayer()
        front.addSublayer(hat)
        for (x, y, size) in [(CGFloat(44), CGFloat(42), CGFloat(13)), (64, 42, 13), (54, 38, 17)] {
            piece(oval(size), .white, edge: suds, at: CGPoint(x: x, y: y), in: hat)
        }
        move(hat, "position.x", [-1.6, 1.6, -1.6], 0.5)
        // And company.
        let duck = CALayer(), yellow = NSColor(red: 1, green: 0.82, blue: 0.25, alpha: 1), line = NSColor(red: 0.88, green: 0.62, blue: 0.1, alpha: 1)
        front.addSublayer(duck)
        piece(oval(17, 10), yellow, edge: line, at: CGPoint(x: 86, y: 70), in: duck)
        piece(oval(9.5), yellow, edge: line, at: CGPoint(x: 90, y: 63), in: duck)
        piece(oval(5.4, 3), NSColor(red: 1, green: 0.5, blue: 0.2, alpha: 1), at: CGPoint(x: 95.6, y: 64), in: duck)
        piece(oval(1.7), Self.ink, at: CGPoint(x: 91.4, y: 62), in: duck)
        move(duck, "position.y", [0, -2.4, 0], 1.3)
        for (index, x) in [CGFloat(24), 38, 72, 60].enumerated() {
            rise(bubble(6 + CGFloat(index % 3) * 2, at: CGPoint(x: x, y: 66), in: front), by: 46, 2.4, phase: Double(index) / 4)
        }
    }

    private mutating func drops() {
        for index in 0..<12 {
            let angle = CGFloat(index) / 12 * 2 * .pi
            let drop = piece(oval(4.4, 4.4), Self.water, at: CGPoint(x: 54 + cos(angle) * 20, y: 68 + sin(angle) * 18), in: front)
            fling(drop, CGVector(dx: cos(angle) * 30, dy: sin(angle) * 24 - 12), 0.6, phase: Double(index % 4) / 4)
        }
    }

    private mutating func comb() {
        let brush = CALayer()
        brush.position = CGPoint(x: 66, y: 45)
        front.addSublayer(brush)
        for x in stride(from: CGFloat(-9), through: 9, by: 3) {
            piece(line([CGPoint(x: x, y: 2), CGPoint(x: x, y: 8.5)]), nil, edge: NSColor(white: 0.98, alpha: 1), width: 1.6, in: brush)
        }
        piece(slab(-13, -4, 26, 7.5, 3.7), NSColor(tint.lead), edge: Self.ink.withAlphaComponent(0.25), in: brush)
        piece(slab(12, -2.6, 19, 5, 2.5), NSColor(tint.lead), edge: Self.ink.withAlphaComponent(0.25), in: brush)
        move(brush, "position.x", [0, -14, -26, -34, -20, 0], 1.15, fps: 60)
        move(brush, "position.y", [0, -3, 3, 17, -4, 0], 1.15, fps: 60)
        move(brush, "transform.rotation.z", [0.2, -0.05, -0.5, -1.1, -0.4, 0.2], 1.15, fps: 60)
        sparkle([CGPoint(x: 20, y: 44), CGPoint(x: 92, y: 64), CGPoint(x: 30, y: 82)])
    }

    private mutating func mug() {
        let cup = CALayer()
        front.addSublayer(cup)
        let handle = CGMutablePath()
        handle.addArc(center: CGPoint(x: 64.5, y: 91), radius: 4.6, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        piece(handle, nil, edge: NSColor(tint.lead), width: 3, in: cup)
        piece(slab(44.5, 83, 20, 16, 5), NSColor(tint.lead), edge: Self.ink.withAlphaComponent(0.25), in: cup)
        piece(oval(18.5, 5), NSColor(red: 0.44, green: 0.27, blue: 0.2, alpha: 1), at: CGPoint(x: 54.5, y: 84), in: cup)
        piece(slab(50, 80.6, 5, 4, 1.4), .white, in: cup)
        piece(slab(55.4, 81.4, 4.6, 3.6, 1.4), NSColor(red: 1, green: 0.88, blue: 0.92, alpha: 1), in: cup)
        piece(PetRig.heart(in: CGRect(x: 51, y: 89, width: 7, height: 6.4)), .white, in: cup)
        paws(43, 66, y: 93, in: cup)
        // Two sips.
        move(cup, "position.y", [0, 0, -11, -11, 0, 0, -11, -11, 0, 0], 4.8, at: [0, 0.12, 0.22, 0.38, 0.46, 0.58, 0.66, 0.82, 0.9, 1], once: true)
        for (index, x) in [CGFloat(78), 86].enumerated() {
            let wisp = CGMutablePath()
            wisp.move(to: CGPoint(x: 0, y: 7))
            wisp.addCurve(to: CGPoint(x: 0, y: -7), control1: CGPoint(x: -6, y: 2), control2: CGPoint(x: 6, y: -2))
            rise(piece(wisp, nil, edge: NSColor.white.withAlphaComponent(0.85), width: 2.4, at: CGPoint(x: x, y: 82), in: front),
                 by: 22, aside: 2, 2, phase: Double(index) / 2)
        }
    }

    private mutating func heart() {
        let plush = CALayer()
        plush.position = CGPoint(x: 54, y: 93)
        front.addSublayer(plush)
        piece(PetRig.heart(in: CGRect(x: -18, y: -14, width: 36, height: 30)), Self.pink, edge: NSColor(red: 0.85, green: 0.25, blue: 0.42, alpha: 1), in: plush)
        piece(oval(6, 4), NSColor.white.withAlphaComponent(0.7), at: CGPoint(x: -9, y: -6), in: plush)
        paws(-15, 15, y: 1, in: plush)
        move(plush, "transform.scale", [0, 0.09, -0.02, 0], 0.9)
    }

    private mutating func bed() {
        piece(slab(6, 98, 96, 13, 6.5), NSColor(tint.lead), edge: Self.ink.withAlphaComponent(0.2), in: behind)
        piece(slab(12, 100, 84, 3.5, 1.7), NSColor.white.withAlphaComponent(0.35), in: behind)
        let cover = CGMutablePath()
        cover.move(to: CGPoint(x: 15, y: 109))
        cover.addCurve(to: CGPoint(x: 38, y: 80), control1: CGPoint(x: 13, y: 92), control2: CGPoint(x: 22, y: 80))
        cover.addCurve(to: CGPoint(x: 60, y: 109), control1: CGPoint(x: 54, y: 80), control2: CGPoint(x: 61, y: 92))
        cover.closeSubpath()
        let wool = NSColor(tint.colors[1])
        let blanket = CALayer()
        blanket.position = CGPoint(x: 0, y: 108)
        among.addSublayer(blanket)
        let shape = piece(cover, wool, edge: Self.ink.withAlphaComponent(0.2), at: CGPoint(x: 0, y: -108), in: blanket)
        for (x, y) in [(CGFloat(27), CGFloat(92)), (39, 88), (50, 95), (33, 102), (44, 103), (22, 103)] {
            piece(oval(4), NSColor.white.withAlphaComponent(0.65), at: CGPoint(x: x, y: y), in: shape)
        }
        move(blanket, "transform.scale.y", [0, 0.05, 0], 3.6, fps: 8)
    }

    // MARK: games

    private mutating func carton() {
        let board = NSColor(red: 0.87, green: 0.7, blue: 0.49, alpha: 1), dark = NSColor(red: 0.66, green: 0.49, blue: 0.31, alpha: 1)
        piece(slab(20, 70, 68, 14, 1), dark, in: behind)
        for side in [CGFloat(-1), 1] {
            let x = 54 + side * 36
            piece(line([CGPoint(x: x, y: 74), CGPoint(x: x + side * 13, y: 82), CGPoint(x: x + side * 10, y: 89), CGPoint(x: x, y: 82)],
                       closed: true), board, edge: dark, in: front)
        }
        piece(slab(18, 74, 72, 34, 2), board, edge: dark, in: front)
        piece(slab(48, 74, 12, 9, 0.5), NSColor.white.withAlphaComponent(0.4), in: front)
        // Its paw print on the side.
        let mark = dark.withAlphaComponent(0.7)
        piece(oval(9, 7.4), mark, at: CGPoint(x: 54, y: 98), in: front)
        for (x, y) in [(CGFloat(47.6), CGFloat(93.6)), (52, 90.6), (56.4, 90.6), (60.6, 93.6)] {
            piece(oval(3.4, 4.2), mark, at: CGPoint(x: x, y: y), in: front)
        }
        let grip = CALayer()
        front.addSublayer(grip)
        paws(35, 73, y: 74, in: grip)
        move(grip, "opacity", [-1, -1, 0, 0, -1, -1, 0, 0], PetProp.boxSeconds, at: [0, 0.13, 0.15, 0.35, 0.37, 0.48, 0.5, 1], once: true)
        // Something is in there.
        move(front, "transform.rotation.z", [0, 0.035, -0.035, 0.035, 0, 0, 0.035, -0.035, 0.035, 0, 0], PetProp.boxSeconds,
             at: [0, 0.03, 0.06, 0.09, 0.12, 0.38, 0.4, 0.42, 0.44, 0.47, 1], fps: 60, once: true)
        move(behind, "transform.rotation.z", [0, 0.035, -0.035, 0.035, 0, 0, 0.035, -0.035, 0.035, 0, 0], PetProp.boxSeconds,
             at: [0, 0.03, 0.06, 0.09, 0.12, 0.38, 0.4, 0.42, 0.44, 0.47, 1], fps: 60, once: true)
    }

    static let boxSeconds = PetPose.box.seconds ?? 7

    private mutating func skateboard() {
        let deck = CGMutablePath()
        deck.move(to: CGPoint(x: 18, y: 96))
        deck.addQuadCurve(to: CGPoint(x: 28, y: 101), control: CGPoint(x: 22, y: 101))
        deck.addLine(to: CGPoint(x: 80, y: 101))
        deck.addQuadCurve(to: CGPoint(x: 90, y: 96), control: CGPoint(x: 86, y: 101))
        for x in [CGFloat(34), 74] {
            piece(oval(8), Self.ink, at: CGPoint(x: x, y: 105), in: behind)
            piece(oval(3), .white, at: CGPoint(x: x, y: 105), in: behind)
        }
        piece(deck, nil, edge: Self.ink.withAlphaComponent(0.35), width: 6, in: behind)
        piece(deck, nil, edge: NSColor(tint.lead), width: 4.6, in: behind)
        for (index, y) in [CGFloat(58), 72, 86].enumerated() {
            let streak = piece(line([CGPoint(x: 0, y: 0), CGPoint(x: 13, y: 0)]), nil, edge: .white, width: 2, at: CGPoint(x: 10, y: y), in: behind)
            move(streak, "position.x", [8, -10], 0.34, at: [0, 1], phase: Double(index) / 3, fps: 60)
            move(streak, "opacity", [-0.4, -1], 0.34, at: [0, 1], phase: Double(index) / 3, fps: 60)
        }
    }

    private mutating func microphone() {
        let mike = CALayer()
        front.addSublayer(mike)
        piece(line([CGPoint(x: 69, y: 80), CGPoint(x: 77, y: 93)]), nil, edge: Self.ink, width: 5, in: mike)
        piece(oval(11), NSColor(white: 0.82, alpha: 1), edge: Self.ink.withAlphaComponent(0.6), at: CGPoint(x: 67, y: 78), in: mike)
        piece(oval(3), .white, at: CGPoint(x: 65.4, y: 76), in: mike)
        piece(oval(12, 11), NSColor(coat.paw), edge: NSColor(coat.shade), at: CGPoint(x: 74, y: 89), in: mike)
        move(mike, "position.y", [0, -2.5, 0], 0.62)
    }

    // MARK: a trick of its own

    /// Making biscuits.
    private mutating func cushion() {
        depth = 3.5
        let pad = CALayer()
        pad.position = CGPoint(x: 68, y: 108)
        among.addSublayer(pad)
        piece(slab(-27, -15, 54, 15, 7.5), NSColor(tint.lead), edge: Self.ink.withAlphaComponent(0.2), in: pad)
        piece(slab(-20, -12.5, 40, 3.4, 1.7), NSColor.white.withAlphaComponent(0.4), in: pad)
        move(pad, "transform.rotation.z", [0.05, -0.05, 0.05], 0.8)
    }

    private mutating func diggings() {
        let soil = NSColor(red: 0.55, green: 0.39, blue: 0.27, alpha: 1), dark = NSColor(red: 0.42, green: 0.29, blue: 0.2, alpha: 1)
        for index in 0..<8 {
            let bit = piece(oval(4 + CGFloat(index % 3) * 1.4), index % 2 == 0 ? soil : dark, at: CGPoint(x: 62, y: 100), in: behind)
            fling(bit, CGVector(dx: -26 - CGFloat(index * 17 % 26), dy: -52 - CGFloat(index * 11 % 30)), 0.62, phase: Double(index) / 8)
        }
        let heap = CALayer()
        heap.position = CGPoint(x: 20, y: 108)
        front.addSublayer(heap)
        piece(mound(0, 0, 34, 15), soil, edge: dark, in: heap)
        move(heap, "transform.scale", [-0.75, -0.3, 0, 0], 3.8, at: [0, 0.35, 0.85, 1], once: true)
        piece(mound(80, 109, 30, 7), dark, in: front)
    }

    /// Head first into it.
    private mutating func snow() {
        let white = NSColor(red: 0.98, green: 0.99, blue: 1, alpha: 1), edge = NSColor(red: 0.76, green: 0.86, blue: 0.97, alpha: 1)
        piece(mound(24, 110, 44, 15, below: 6), white, edge: edge, in: behind)
        piece(mound(86, 110, 40, 12, below: 6), white, edge: edge, in: behind)
        piece(mound(54, 110, 92, 25, below: 6), white, edge: edge, in: front)
        // What it throws up going in and coming out.
        for index in 0..<8 {
            let side: CGFloat = index % 2 == 0 ? 1 : -1
            let flake = piece(oval(5 + CGFloat(index % 3)), white, edge: edge, width: 0.6, at: CGPoint(x: 54 + side * 12, y: 88), in: front)
            let start = index < 4 ? 0.2 : 0.79
            fling(flake, CGVector(dx: side * (18 + CGFloat(index * 7 % 22)), dy: -30 - CGFloat(index * 5 % 20)), 3.8, from: start,
                  until: start + 0.16, once: true)
        }
        // And what it brings back.
        let cap = piece(mound(54, 52, 30, 11, below: 1), white, edge: edge, in: front)
        cap.opacity = 0
        move(cap, "opacity", [0, 0, 1, 1], 3.8, at: [0, 0.89, 0.9, 1], once: true)
    }

    private mutating func sneeze() {
        for index in 0..<7 {
            let puff = piece(oval(6 + CGFloat(index % 3) * 2.4), NSColor.white.withAlphaComponent(0.9), at: CGPoint(x: 72, y: 78), in: front)
            fling(puff, CGVector(dx: 16 + CGFloat(index * 9 % 20), dy: -14 + CGFloat(index) * 5), 3.8, from: 0.66, until: 0.84, once: true)
        }
    }

    private mutating func wheel() {
        let steel = NSColor(white: 0.93, alpha: 1), dark = Self.ink.withAlphaComponent(0.35)
        for x in [CGFloat(30), 78] {
            piece(line([CGPoint(x: 54, y: 58), CGPoint(x: x, y: 109)]), nil, edge: NSColor(tint.lead), width: 5, in: behind)
        }
        let turn = CALayer()
        turn.position = CGPoint(x: 54, y: 57)
        behind.addSublayer(turn)
        for spoke in 0..<4 {
            let angle = CGFloat(spoke) * .pi / 4
            piece(line([CGPoint(x: -cos(angle) * 46, y: -sin(angle) * 46), CGPoint(x: cos(angle) * 46, y: sin(angle) * 46)]), nil,
                  edge: steel.withAlphaComponent(0.55), width: 1.6, in: turn)
        }
        piece(oval(95), nil, edge: dark, width: 6.4, in: turn)
        piece(oval(95), nil, edge: steel, width: 4.6, in: turn)
        for rung in 0..<16 {
            let angle = CGFloat(rung) * .pi / 8
            piece(oval(3.4), NSColor(tint.lead), at: CGPoint(x: cos(angle) * 47.5, y: sin(angle) * 47.5), in: turn)
        }
        piece(oval(9), NSColor(tint.lead), edge: dark, at: CGPoint(x: 54, y: 57), in: behind)
        // Backwards underfoot.
        move(turn, "transform.rotation.z", [0, -2 * .pi], 1.5, at: [0, 1], fps: 60)
    }

    private mutating func blown() {
        for index in 0..<6 {
            let ball = bubble(8 + CGFloat(index * 5 % 9), at: CGPoint(x: 68, y: 74), in: front)
            let phase = Double(index) / 6
            ball.opacity = 0
            move(ball, "position.x", [0, 12 + CGFloat(index * 7 % 14), 16 + CGFloat(index * 5 % 16)], 2.4, phase: phase)
            move(ball, "position.y", [0, -16, -62], 2.4, at: [0, 0.3, 1], phase: phase)
            move(ball, "opacity", [0, 1, 1, 0], 2.4, at: [0, 0.08, 0.86, 1], phase: phase)
            move(ball, "transform.scale", [-0.85, 0, 0.1], 2.4, at: [0, 0.35, 1], phase: phase)
        }
    }
}
