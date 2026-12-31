// What tells one pet from another, and what they wear. The face at the notch and
// the pet out on the screen are both built from these, so they always match.
// Everything is drawn in the head's own box, with y downwards.
import SwiftUI
import RimModules

/// A pet's colours.
struct PetCoat {
    var fur: Color
    var shade: Color
    var light: Color
    var ear: Color
    /// Arms and legs, and the paws on the end of them.
    var limb: Color
    var paw: Color
    /// Closed and smiling eyes, which have to show on the fur round them.
    var lid = PetCoat.ink
    var nose: Color? = PetCoat.pink

    static let ink = Color(red: 0.19, green: 0.11, blue: 0.14)
    static let pink = Color(red: 1, green: 0.55, blue: 0.66)

    private init(_ fur: Color, _ shade: Color, _ light: Color, ear: Color, limb: Color? = nil, paw: Color? = nil) {
        self.fur = fur
        self.shade = shade
        self.light = light
        self.ear = ear
        self.limb = limb ?? fur
        self.paw = paw ?? light
    }

    init(_ pet: PetKind) {
        switch pet {
        case .eyes, .cat:
            self.init(Color(red: 1, green: 0.72, blue: 0.42), Color(red: 0.94, green: 0.56, blue: 0.29),
                      Color(red: 1, green: 0.95, blue: 0.88), ear: Self.pink)
        case .dog:
            self.init(Color(red: 0.97, green: 0.8, blue: 0.55), Color(red: 0.86, green: 0.65, blue: 0.42),
                      Color(red: 1, green: 0.96, blue: 0.89), ear: Color(red: 0.67, green: 0.45, blue: 0.29))
            nose = Self.ink
        case .bunny:
            self.init(Color(red: 1, green: 0.98, blue: 0.98), Color(red: 0.87, green: 0.84, blue: 0.9), .white,
                      ear: Self.pink)
        case .fox:
            let sock = Color(red: 0.42, green: 0.24, blue: 0.2)
            self.init(Color(red: 1, green: 0.58, blue: 0.3), Color(red: 0.87, green: 0.41, blue: 0.19),
                      Color(red: 1, green: 0.96, blue: 0.91), ear: sock, paw: sock)
            nose = Self.ink
        case .panda:
            let dark = Color(red: 0.31, green: 0.28, blue: 0.35)
            self.init(Color(red: 1, green: 0.99, blue: 0.98), Color(red: 0.81, green: 0.8, blue: 0.86), .white,
                      ear: dark, limb: dark, paw: Color(red: 0.42, green: 0.38, blue: 0.46))
            lid = .white
            nose = Self.ink
        case .hamster:
            self.init(Color(red: 1, green: 0.83, blue: 0.6), Color(red: 0.89, green: 0.63, blue: 0.4),
                      Color(red: 1, green: 0.98, blue: 0.94), ear: Self.pink, paw: Color(red: 1, green: 0.78, blue: 0.78))
        case .axolotl:
            self.init(Color(red: 1, green: 0.79, blue: 0.85), Color(red: 0.95, green: 0.6, blue: 0.72),
                      Color(red: 1, green: 0.93, blue: 0.95), ear: Color(red: 0.97, green: 0.4, blue: 0.56))
            nose = nil
        }
    }
}

/// One filled or outlined shape.
struct Piece {
    let path: CGPath
    var fill: Color?
    var edge: Color?
    var width: CGFloat = 0.9
}

/// What a pet has on, in the theme's colours.
struct PetDress: Equatable {
    var outfit = Outfit.none
    var tint = AccentTheme.aurora
}

enum PetFeatures {
    static let box = CGSize(width: 55.2, height: 50.6)
    /// Between the eyes and the nose.
    static let face = CGPoint(x: 27.6, y: 29.9)
    static let skull = CGRect(x: 3.68, y: 11.04, width: 47.84, height: 37.72)
    static var head: CGPath { PetHead.Cheeks().path(in: skull).cgPath }

    /// An ear, or an axolotl's gills, turned about its root.
    struct Ear {
        let pieces: [Piece]
        let root: CGPoint
        let tilt: CGFloat
        let side: CGFloat
        var isInFront = false
    }

    // MARK: shapes

    static func oval(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, turned: CGFloat = 0) -> CGPath {
        var place = CGAffineTransform(translationX: x, y: y).rotated(by: turned)
        return CGPath(ellipseIn: CGRect(x: -width / 2, y: -height / 2, width: width, height: height), transform: &place)
    }

    static func pill(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, corner: CGFloat? = nil,
                     turned: CGFloat = 0) -> CGPath {
        var place = CGAffineTransform(translationX: x, y: y).rotated(by: turned)
        let radius = corner ?? min(width, height) / 2
        return CGPath(roundedRect: CGRect(x: -width / 2, y: -height / 2, width: width, height: height),
                      cornerWidth: radius, cornerHeight: radius, transform: &place)
    }

    private static func polygon(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }

    // MARK: ears

    static func ears(_ pet: PetKind) -> [Ear] {
        let coat = PetCoat(pet), mid = face.x, edge = coat.shade.opacity(0.9)
        return [CGFloat(-1), 1].compactMap { side -> Ear? in
            switch pet {
            case .eyes:
                return nil
            case .cat, .fox:
                let size = pet == .fox ? CGSize(width: 21, height: 24) : CGSize(width: 20.7, height: 19.3)
                let root = CGPoint(x: mid + side * 14.3, y: 21)
                let box = CGRect(x: root.x - size.width / 2, y: root.y - size.height, width: size.width, height: size.height)
                let outer = PetHead.Ear().path(in: box).cgPath
                var pieces = [Piece(path: outer, fill: coat.fur, edge: edge)]
                if pet == .fox {
                    let tip = CGPath(rect: CGRect(x: box.minX, y: box.minY - 2, width: size.width, height: size.height * 0.45), transform: nil)
                    pieces.append(Piece(path: outer.intersection(tip), fill: coat.ear))
                }
                let inner = box.insetBy(dx: 4.8, dy: size.height * 0.22).offsetBy(dx: 0, dy: size.height * 0.15)
                pieces.append(Piece(path: PetHead.Ear().path(in: inner).cgPath,
                                    fill: pet == .fox ? coat.light.opacity(0.9) : coat.ear.opacity(0.9)))
                return Ear(pieces: pieces, root: root, tilt: side * 0.35, side: side)
            case .bunny:
                let root = CGPoint(x: mid + side * 9.2, y: 26)
                return Ear(pieces: [Piece(path: pill(root.x, root.y - 14.7, 12.4, 29.4), fill: coat.fur, edge: edge),
                                    Piece(path: pill(root.x, root.y - 14.4, 5.6, 21), fill: coat.ear.opacity(0.75))],
                           root: root, tilt: side < 0 ? -0.17 : 0.2, side: side)
            case .dog:
                let root = CGPoint(x: mid + side * 19, y: 15.9)
                return Ear(pieces: [Piece(path: pill(root.x, root.y + 10.4, 13.8, 26), fill: coat.ear,
                                          edge: PetCoat.ink.opacity(0.22))],
                           root: root, tilt: -side * 0.42, side: side, isInFront: true)
            case .panda, .hamster:
                let width: CGFloat = pet == .panda ? 17 : 14.5
                let root = CGPoint(x: mid + side * 14.5, y: 20)
                let at = CGPoint(x: root.x + side * 2.2, y: 12.5)
                var pieces = [Piece(path: oval(at.x, at.y, width, width), fill: pet == .panda ? coat.ear : coat.fur,
                                    edge: pet == .panda ? Color(red: 0.58, green: 0.54, blue: 0.64) : edge)]
                if pet == .hamster { pieces.append(Piece(path: oval(at.x, at.y + 0.6, 8, 8), fill: coat.ear.opacity(0.85))) }
                return Ear(pieces: pieces, root: root, tilt: 0, side: side)
            case .axolotl:
                let root = CGPoint(x: mid + side * 19, y: 25)
                // Three feathery fronds, fanned out and up.
                let pieces = [(CGFloat(0.55), CGFloat(18)), (1.15, 19), (1.75, 15)].flatMap { lean, length -> [Piece] in
                    let way = CGPoint(x: side * sin(lean), y: -cos(lean))
                    let middle = CGPoint(x: root.x + way.x * length / 2, y: root.y + way.y * length / 2)
                    return [Piece(path: pill(middle.x, middle.y, 6.4, length, turned: side * lean), fill: coat.ear),
                            Piece(path: oval(root.x + way.x * (length - 2.4), root.y + way.y * (length - 2.4), 3, 3),
                                  fill: .white.opacity(0.55))]
                }
                return Ear(pieces: pieces, root: root, tilt: 0, side: side)
            }
        }
    }

    /// How an ear leans with a mood, on top of its usual tilt.
    static func lean(_ pet: PetKind, _ side: CGFloat, _ mood: RimEyes.Mood) -> CGFloat {
        switch pet {
        case .cat, .fox: return mood == .sleepy ? side * 0.28 : 0
        // One ear flops when the bunny is pleased or dozing.
        case .bunny: return side > 0 && (mood == .happy || mood == .sleepy) ? 0.6 : 0
        case .dog: return mood == .surprised ? -side * 0.4 : 0
        case .axolotl: return mood == .happy ? -side * 0.14 : mood == .sleepy ? side * 0.2 : 0
        default: return 0
        }
    }

    // MARK: markings

    /// Drawn on the head, under the eyes and mouth.
    static func marks(_ pet: PetKind) -> [Piece] {
        let coat = PetCoat(pet), x = face.x, y = face.y
        var pieces: [Piece] = []
        switch pet {
        case .cat:
            for (index, height) in [CGFloat(5.5), 7.8, 5.5].enumerated() {
                pieces.append(Piece(path: pill(x + CGFloat(index - 1) * 4.6, y - 14, 2.5, height), fill: coat.shade))
            }
        case .dog:
            pieces.append(Piece(path: oval(x - 10, y - 4, 15.6, 14.7, turned: -0.25), fill: coat.ear.opacity(0.85)))
        case .fox:
            for side in [CGFloat(-1), 1] {
                pieces.append(Piece(path: head.intersection(oval(x + side * 19, y + 12, 27, 23, turned: side * 0.5)),
                                    fill: coat.light))
            }
        case .panda:
            for side in [CGFloat(-1), 1] {
                pieces.append(Piece(path: oval(x + side * 10.6, y - 0.4, 14, 16.5, turned: side * 0.5), fill: coat.ear))
            }
        case .hamster:
            for side in [CGFloat(-1), 1] {
                pieces.append(Piece(path: head.intersection(oval(x + side * 13, y + 10, 27, 23)), fill: coat.light))
            }
            pieces.append(Piece(path: head.intersection(oval(x, y - 18, 13, 17)), fill: coat.shade.opacity(0.75)))
        case .axolotl:
            for side in [CGFloat(-1), 1] {
                for (dx, dy) in [(CGFloat(14), CGFloat(-9)), (17.5, -5.5), (11, -12)] {
                    pieces.append(Piece(path: oval(x + side * dx, y + dy, 1.7, 1.7), fill: coat.shade.opacity(0.75)))
                }
            }
        case .bunny, .eyes:
            break
        }
        if [.cat, .dog, .fox, .panda].contains(pet) {
            pieces.append(Piece(path: oval(x, y + 8.3, 22, 13.8), fill: coat.light.opacity(0.92)))
        }
        return pieces
    }

    static func hasWhiskers(_ pet: PetKind) -> Bool { pet == .cat || pet == .hamster }

    // MARK: things to wear

    /// `behind` goes between the ears and the head, `front` over everything.
    static func outfit(_ dress: PetDress) -> (behind: [Piece], front: [Piece]) {
        let main = dress.tint.colors[0], other = dress.tint.colors[1], x = face.x
        let line = PetCoat.ink.opacity(0.35)
        switch dress.outfit {
        case .none:
            return ([], [])
        case .bow:
            let at = CGPoint(x: x + 14, y: 12)
            func loop(_ side: CGFloat) -> CGPath {
                let path = CGMutablePath()
                var place = CGAffineTransform(translationX: at.x, y: at.y).rotated(by: 0.32)
                if side < 0 { place = place.scaledBy(x: -1, y: 1) }
                path.move(to: .zero, transform: place)
                path.addCurve(to: CGPoint(x: 12, y: -5), control1: CGPoint(x: 3, y: -4), control2: CGPoint(x: 9, y: -9), transform: place)
                path.addCurve(to: CGPoint(x: 12, y: 5), control1: CGPoint(x: 13.6, y: -2), control2: CGPoint(x: 13.6, y: 2), transform: place)
                path.addCurve(to: .zero, control1: CGPoint(x: 9, y: 9), control2: CGPoint(x: 3, y: 4), transform: place)
                path.closeSubpath()
                return path
            }
            return ([], [Piece(path: loop(-1), fill: main, edge: line), Piece(path: loop(1), fill: main, edge: line),
                         Piece(path: oval(at.x, at.y, 6, 6.6), fill: other, edge: line)])
        case .flowers:
            let spots: [(CGFloat, CGFloat, Color)] = [(-17, 17.5, other), (-9, 13, .white), (0, 11.2, main),
                                                     (9, 13, .white), (17, 17.5, other)]
            return ([], spots.flatMap { dx, y, colour -> [Piece] in
                (0..<5).map { petal -> Piece in
                    let angle = CGFloat(petal) * 2 * .pi / 5 - .pi / 2
                    return Piece(path: oval(x + dx + cos(angle) * 2.7, y + sin(angle) * 2.7, 4.5, 4.5), fill: colour,
                                 edge: line.opacity(0.5), width: 0.5)
                } + [Piece(path: oval(x + dx, y, 3.6, 3.6), fill: Color(red: 1, green: 0.8, blue: 0.3))]
            })
        case .crown:
            let gold = Color(red: 1, green: 0.8, blue: 0.28), rim = Color(red: 0.86, green: 0.58, blue: 0.12)
            let top: CGFloat = -1
            let shape = polygon([CGPoint(x: x - 12, y: 13), CGPoint(x: x - 13.5, y: top + 2), CGPoint(x: x - 6, y: 7),
                                 CGPoint(x: x, y: top - 1), CGPoint(x: x + 6, y: 7), CGPoint(x: x + 13.5, y: top + 2),
                                 CGPoint(x: x + 12, y: 13)])
            return ([], [Piece(path: shape, fill: gold, edge: rim, width: 1)]
                + [(-13.5, top + 2), (0, top - 1), (13.5, top + 2)].map { Piece(path: oval(x + $0.0, $0.1, 3.6, 3.6), fill: other, edge: rim, width: 0.6) }
                + [Piece(path: oval(x, 9.4, 4, 4), fill: main, edge: rim, width: 0.6)])
        case .glasses:
            let bridge = CGMutablePath()
            bridge.move(to: CGPoint(x: x - 2.6, y: face.y - 2.4))
            bridge.addQuadCurve(to: CGPoint(x: x + 2.6, y: face.y - 2.4), control: CGPoint(x: x, y: face.y - 4.6))
            return ([], [CGFloat(-1), 1].map { side in
                Piece(path: oval(x + side * 9.6, face.y - 1.4, 15, 15), fill: .white.opacity(0.2), edge: main, width: 1.9)
            } + [Piece(path: bridge, edge: main, width: 1.9)])
        case .beanie:
            let dome = CGMutablePath()
            dome.move(to: CGPoint(x: x - 19.5, y: 18))
            dome.addCurve(to: CGPoint(x: x, y: -1), control1: CGPoint(x: x - 19, y: 4), control2: CGPoint(x: x - 11, y: -1))
            dome.addCurve(to: CGPoint(x: x + 19.5, y: 18), control1: CGPoint(x: x + 11, y: -1), control2: CGPoint(x: x + 19, y: 4))
            dome.closeSubpath()
            return ([], [Piece(path: oval(x, -2.5, 9.5, 9.5), fill: .white, edge: line),
                         Piece(path: dome, fill: main, edge: line),
                         Piece(path: pill(x, 17, 42, 7.4), fill: other, edge: line)]
                + [-12, -4, 4, 12].map { Piece(path: pill(x + $0, 17, 1.1, 4.6), fill: line.opacity(0.6)) })
        case .party:
            let cone = polygon([CGPoint(x: x + 4, y: -15), CGPoint(x: x - 8.5, y: 12.5), CGPoint(x: x + 11, y: 12.5)])
            let band = polygon([CGPoint(x: x - 3.7, y: 2), CGPoint(x: x + 7.4, y: -1.6), CGPoint(x: x + 8.7, y: 3.4),
                                CGPoint(x: x - 6, y: 7.4)])
            return ([], [Piece(path: cone, fill: main, edge: line), Piece(path: cone.intersection(band), fill: other),
                         Piece(path: oval(x + 4, -15, 7.4, 7.4), fill: Color(red: 1, green: 0.86, blue: 0.36), edge: line)])
        case .scarf:
            return ([Piece(path: pill(x + 10, 57, 8, 15, corner: 3, turned: -0.12), fill: main, edge: line),
                     Piece(path: pill(x + 10.6, 60.5, 7.4, 2.4, corner: 1, turned: -0.12), fill: other),
                     Piece(path: pill(x, 48.8, 36, 9.4), fill: main, edge: line),
                     Piece(path: pill(x - 7, 49.6, 3, 7, corner: 1), fill: other)], [])
        }
    }
}

/// A piece at another size, for SwiftUI.
struct PieceView: View {
    let piece: Piece
    let scale: CGFloat

    var body: some View {
        let shape = Path(piece.path).applying(CGAffineTransform(scaleX: scale, y: scale))
        ZStack {
            if let fill = piece.fill { shape.fill(fill) }
            if let edge = piece.edge {
                shape.stroke(edge, style: StrokeStyle(lineWidth: max(0.5, piece.width * scale), lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct PetDressKey: EnvironmentKey { static let defaultValue = PetDress() }

extension EnvironmentValues {
    /// What the pets in this part of the screen have on.
    var petDress: PetDress {
        get { self[PetDressKey.self] }
        set { self[PetDressKey.self] = newValue }
    }
}
