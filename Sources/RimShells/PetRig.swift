// The whole pet as Core Animation layers. Each part moves on its own, and the
// system runs every movement, so a lively pet costs the app next to nothing.
// Coordinates have y downwards; the pet faces right and is mirrored to turn.
import AppKit
import QuartzCore
import SwiftUI
import RimModules

final class PetRig: NSView {
    static let canvas = CGSize(width: 108, height: 116)
    /// Where the feet are.
    static let ground: CGFloat = 108

    private enum Eyes { case open, big, happy, shut }
    private enum Lips { case small, tongue, yawn, chew }

    private struct Place {
        var x, y: CGFloat
        var angle: CGFloat = 0
        var sx: CGFloat = 1
        var sy: CGFloat = 1
        var shown = true
        init(_ x: CGFloat, _ y: CGFloat, angle: CGFloat = 0, sx: CGFloat = 1, sy: CGFloat = 1,
             shown: Bool = true) {
            (self.x, self.y, self.angle, self.sx, self.sy, self.shown) = (x, y, angle, sx, sy, shown)
        }
    }

    /// Where every part is for one pose. The values here are sitting.
    private struct Posture {
        var torso = Place(54, 92)
        var belly = Place(54, 95)
        var head = Place(54, 83)
        var tail = Place(40, 103)
        /// Near front, far front, near back, far back; hung from the top.
        var legs = [Place(61, 93.5), Place(47, 93.5), Place(37, 93.5, shown: false), Place(46, 93.5, shown: false)]
        /// The haunches of a sitting pet.
        var feet = [Place(71, 104), Place(37, 104)]
        /// A raised paw, pointing up when not turned.
        var arm = Place(67, 92, shown: false)
        var eyes = Eyes.open
        var lips = Lips.small
        var frontLegsInFront = true
        var casts = true
        /// How far it is below the edge it hides behind.
        var sunk: CGFloat = 0
        /// Drawn smaller, and off the ground, to fit in something.
        var scale: CGFloat = 1
        var lift: CGFloat = 0
    }

    private let stage = CALayer()
    private let floorShadow = CAShapeLayer()
    /// Squashed by landings and bounced by dancing, about the feet.
    private let squash = CALayer()
    /// Turned over by rolls, about the middle.
    private let spinner = CALayer()
    /// Mirrored to face the other way.
    private let figure = CALayer()
    private var torso = CALayer()
    private var belly = CALayer()
    private var head = CALayer()
    private var tail = CALayer()
    private var legs: [CALayer] = []
    private var feet: [CALayer] = []
    private var arm = CALayer()
    private var ears: [CALayer] = []
    private var eyes = CALayer()
    private var openEyes: [CALayer] = []
    private var happyEyes: [CAShapeLayer] = []
    private var shutEyes: [CAShapeLayer] = []
    private var mouth = CAShapeLayer()
    private var tongue = CALayer()
    private var gape = CALayer()
    private var phones = CALayer()
    private var worn: [CALayer] = []
    private var paper = CALayer()
    private var floating: [CALayer] = []
    private var prop: PetProp?
    private var looping: [(CALayer, String)] = []

    private(set) var pet: PetKind
    private(set) var pose = PetPose.sit
    private(set) var facing: CGFloat = 1
    var headphones: NSColor? { didSet { if headphones != oldValue { dressHead(); restart() } } }
    var dress = PetDress() {
        didSet {
            guard dress != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            dressHead()
            CATransaction.commit()
        }
    }
    var isExcited = false { didSet { if isExcited != oldValue { show(eyes: posture(pose).eyes) } } }
    var isCarrying = false { didSet { paper.isHidden = !isCarrying } }

    init(pet: PetKind) {
        self.pet = pet
        super.init(frame: NSRect(origin: .zero, size: Self.canvas))
        wantsLayer = true
        build()
    }

    required init?(coder: NSCoder) { nil }

    func become(_ new: PetKind) {
        guard new != pet else { return }
        pet = new
        build()
    }

    /// Moves into a pose, smoothly, and starts whatever goes on moving in it.
    func show(_ new: PetPose, facing way: CGFloat, animated: Bool = true) {
        guard new != pose || way != facing else { return }
        let changed = new != pose
        pose = new
        facing = way
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.2 : 0)
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        arrange()
        CATransaction.commit()
        if changed { restart() } else { placeFloating() }
    }

    func look(_ gaze: CGPoint) {
        eyes.position = CGPoint(x: 27.6 + gaze.x * 1.8, y: 28.5 + gaze.y * 1.4)
    }

    /// Hearts float up.
    func pat() {
        for (index, x) in [CGFloat(36), 54, 72].enumerated() {
            let heart = CAShapeLayer()
            heart.bounds = CGRect(x: 0, y: 0, width: 12, height: 11)
            heart.path = Self.heart(in: heart.bounds)
            heart.fillColor = NSColor(PetCoat.pink).cgColor
            heart.position = CGPoint(x: x, y: index == 1 ? 26 : 34)
            heart.opacity = 0
            heart.contentsScale = 2
            stage.addSublayer(heart)
            let rise = CABasicAnimation(keyPath: "position.y")
            rise.fromValue = heart.position.y + 12
            rise.toValue = heart.position.y - 14
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.15, 0.6, 1]
            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [0.2, 1.25, 1, 1]
            pop.keyTimes = [0, 0.25, 0.45, 1]
            let both = CAAnimationGroup()
            both.animations = [rise, fade, pop]
            both.duration = 1.1
            both.beginTime = CACurrentMediaTime() + Double(index) * 0.08
            both.fillMode = .backwards
            CATransaction.begin()
            CATransaction.setCompletionBlock { heart.removeFromSuperlayer() }
            heart.add(both, forKey: "up")
            CATransaction.commit()
        }
    }

    enum Thought: String, CaseIterable { case love = "♥", song = "♪", wonder = "?", wow = "!", star = "★" }

    /// A little bubble beside the head with one thing on its mind.
    func think(_ thought: Thought) {
        let bubble = CALayer()
        bubble.bounds = CGRect(x: 0, y: 0, width: 24, height: 26)
        let white = CGColor(red: 1, green: 0.99, blue: 0.97, alpha: 1), edge = colour(PetCoat.ink.opacity(0.22))
        for (x, y, width) in [(CGFloat(12), CGFloat(11), CGFloat(21)), (5, 22.5, 4.6), (1.6, 26, 2.6)] {
            add(oval(width, width, white, edge: edge), to: bubble, at: CGPoint(x: facing > 0 ? x : 24 - x, y: y))
        }
        let text = CATextLayer()
        let tint = thought == .love ? PetCoat.pink : thought == .star ? Color(red: 1, green: 0.76, blue: 0.2) : PetCoat.ink
        text.string = NSAttributedString(string: thought.rawValue, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .heavy), .foregroundColor: NSColor(tint)])
        text.alignmentMode = .center
        text.bounds = CGRect(x: 0, y: 0, width: 21, height: 17)
        add(text, to: bubble, at: CGPoint(x: 12, y: 11.4))
        add(bubble, to: stage, at: CGPoint(x: facing > 0 ? 92 : 16, y: 22))
        sharpen(bubble)
        bubble.opacity = 0
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.2, 1.15, 1, 1, 0.6]
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 1, 0]
        let both = CAAnimationGroup()
        pop.keyTimes = [0, 0.1, 0.16, 0.88, 1]
        fade.keyTimes = pop.keyTimes
        both.animations = [pop, fade]
        both.duration = 2
        both.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        CATransaction.begin()
        CATransaction.setCompletionBlock { bubble.removeFromSuperlayer() }
        bubble.add(both, forKey: "think")
        CATransaction.commit()
    }

    /// Stars fly out of a point: a paw met, a hiding place found, a job done.
    func burst(at point: CGPoint = CGPoint(x: 54, y: 58)) {
        let point = CGPoint(x: facing > 0 ? point.x : 108 - point.x, y: point.y)
        let colours = [Color(red: 1, green: 0.84, blue: 0.35), PetCoat.pink, Color(red: 0.5, green: 0.8, blue: 1), .white]
        for index in 0..<12 {
            let star = CAShapeLayer(), angle = CGFloat(index) / 12 * 2 * .pi, reach: CGFloat = index % 2 == 0 ? 46 : 30
            star.path = PetProp.twinkle(index % 2 == 0 ? 7 : 5)
            star.fillColor = colour(colours[index % colours.count])
            star.position = point
            star.opacity = 0
            star.contentsScale = 2
            star.zPosition = 20
            stage.addSublayer(star)
            let fly = CABasicAnimation(keyPath: "position")
            fly.fromValue = CGPoint(x: point.x + cos(angle) * 8, y: point.y + sin(angle) * 8)
            fly.toValue = CGPoint(x: point.x + cos(angle) * reach, y: point.y + sin(angle) * reach)
            fly.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.toValue = Double.pi / 2
            let all = CAAnimationGroup()
            all.animations = [fly, fade, turn]
            all.duration = 0.75
            CATransaction.begin()
            CATransaction.setCompletionBlock { star.removeFromSuperlayer() }
            star.add(all, forKey: "burst")
            CATransaction.commit()
        }
    }

    // MARK: building

    private var coat: PetCoat { PetCoat(pet) }
    private var pawEdge: CGColor {
        colour(pet == .panda || pet == .fox ? PetCoat.ink.opacity(0.45) : coat.shade)
    }
    private func colour(_ colour: Color) -> CGColor { NSColor(colour).cgColor }

    private func oval(_ width: CGFloat, _ height: CGFloat, _ fill: CGColor, edge: CGColor? = nil) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        layer.path = CGPath(ellipseIn: layer.bounds, transform: nil)
        layer.fillColor = fill
        layer.strokeColor = edge
        layer.lineWidth = edge == nil ? 0 : 1
        return layer
    }

    private func pill(_ width: CGFloat, _ height: CGFloat, _ fill: CGColor) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let radius = min(width, height) / 2
        layer.path = CGPath(roundedRect: layer.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        layer.fillColor = fill
        return layer
    }

    private func line(_ path: CGPath, size: CGSize, _ colour: CGColor, width: CGFloat) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.path = path
        layer.fillColor = nil
        layer.strokeColor = colour
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
        return layer
    }

    /// A shape lit from above: its colour, a shade painted along the bottom
    /// and a fine edge. No gradient behind a mask and no shadow under the pet:
    /// either makes the window server redraw off screen for every frame.
    private func lit(_ path: CGPath, size: CGSize) -> CALayer {
        let shape = CAShapeLayer()
        shape.bounds = CGRect(origin: .zero, size: size)
        shape.path = path
        shape.fillColor = colour(coat.fur)
        shape.strokeColor = colour(coat.shade.opacity(0.9))
        shape.lineWidth = 0.9
        var up = CGAffineTransform(translationX: 0, y: -size.height * 0.17)
        if let raised = path.copy(using: &up) {
            let shade = CAShapeLayer()
            shade.frame = shape.bounds
            shade.path = path.subtracting(raised)
            shade.fillColor = colour(coat.shade.opacity(0.55))
            shape.addSublayer(shade)
        }
        return shape
    }

    /// Picks a part out from whatever is behind it.
    private func edged(_ layer: CAShapeLayer) -> CAShapeLayer {
        layer.strokeColor = colour(coat.shade.opacity(0.9))
        layer.lineWidth = 0.9
        return layer
    }

    private func add(_ child: CALayer, to parent: CALayer, at point: CGPoint,
                     anchor: CGPoint = CGPoint(x: 0.5, y: 0.5), turned: CGFloat = 0, z: CGFloat = 0) {
        child.anchorPoint = anchor
        child.position = point
        child.zPosition = z
        if turned != 0 { child.transform = CATransform3DMakeRotation(turned, 0, 0, 1) }
        parent.addSublayer(child)
    }

    private func build() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer?.sublayers = nil
        looping = []
        floating = []
        prop = nil
        for container in [stage, squash, spinner, figure] {
            container.sublayers = nil
            container.bounds = CGRect(origin: .zero, size: Self.canvas)
        }
        stage.isGeometryFlipped = true
        stage.anchorPoint = .zero
        stage.position = .zero
        layer?.addSublayer(stage)

        floorShadow.bounds = CGRect(x: 0, y: 0, width: 48, height: 8)
        floorShadow.path = CGPath(ellipseIn: floorShadow.bounds, transform: nil)
        floorShadow.fillColor = NSColor.black.withAlphaComponent(0.2).cgColor
        add(floorShadow, to: stage, at: CGPoint(x: 54, y: Self.ground))

        add(squash, to: stage, at: CGPoint(x: 54, y: Self.ground),
            anchor: CGPoint(x: 0.5, y: Self.ground / Self.canvas.height))
        add(spinner, to: squash, at: CGPoint(x: 54, y: 80), anchor: CGPoint(x: 0.5, y: 80 / Self.canvas.height))
        add(figure, to: spinner, at: CGPoint(x: 54, y: 58))
        buildTail()
        torso = lit(CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 36, height: 32), transform: nil),
                    size: CGSize(width: 36, height: 32))
        add(torso, to: figure, at: .zero, z: 2)
        belly = oval(21, 21, colour(coat.light))
        add(belly, to: figure, at: .zero, z: 3)
        legs = (0..<4).map { index in
            let leg = edged(pill(9, 17, colour(coat.limb)))
            let paw = oval(10, 8, colour(coat.paw), edge: pawEdge)
            add(paw, to: leg, at: CGPoint(x: 4.5, y: 14))
            add(leg, to: figure, at: .zero, anchor: CGPoint(x: 0.5, y: 0.15), z: index % 2 == 0 ? 4 : 1)
            return leg
        }
        feet = (0..<2).map { _ in
            let foot = oval(14, 9, colour(coat.paw), edge: pawEdge)
            add(foot, to: figure, at: .zero, z: 5)
            return foot
        }
        buildHead()

        let limb = pill(10, 25, colour(coat.limb))
        limb.strokeColor = pawEdge
        limb.lineWidth = 1
        arm = limb
        let paw = oval(14, 13, colour(coat.paw), edge: pawEdge)
        add(paw, to: arm, at: CGPoint(x: 5, y: 2))
        add(arm, to: figure, at: .zero, anchor: CGPoint(x: 0.5, y: 0.86), z: 8)

        let sheet = pill(17, 21, NSColor.white.cgColor)
        sheet.path = CGPath(roundedRect: sheet.bounds, cornerWidth: 3, cornerHeight: 3, transform: nil)
        sheet.strokeColor = colour(PetCoat.ink.opacity(0.4))
        sheet.lineWidth = 1
        paper = sheet
        for row in 0..<3 {
            add(pill(10, 1.6, colour(PetCoat.ink.opacity(0.35))), to: paper,
                at: CGPoint(x: 8.5, y: 6 + CGFloat(row) * 4.4))
        }
        add(paper, to: stage, at: CGPoint(x: 54, y: 97))
        paper.isHidden = !isCarrying

        sharpen(stage)
        arrange()
        restart()
    }

    private func sharpen(_ layer: CALayer) {
        layer.contentsScale = 2
        layer.mask?.contentsScale = 2
        layer.sublayers?.forEach(sharpen)
    }

    /// A round stub rather than a tail.
    private var hasPuff: Bool { [.bunny, .panda, .hamster].contains(pet) }

    private func buildTail() {
        if hasPuff {
            let width: CGFloat = pet == .bunny ? 15 : pet == .panda ? 12 : 8.5
            tail = oval(width, width, colour(pet == .hamster ? coat.paw : .white), edge: colour(coat.shade))
            add(tail, to: figure, at: .zero, anchor: CGPoint(x: 0.85, y: 0.75), z: 0)
            return
        }
        // Rooted at the bottom right of its box, curling up and to the left.
        let isDog = pet == .dog
        let size = CGSize(width: 24, height: isDog ? 20 : 31)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: size.width - 4, y: size.height - 4))
        if isDog {
            path.addCurve(to: CGPoint(x: 6, y: 4), control1: CGPoint(x: 6, y: 18), control2: CGPoint(x: 2, y: 11))
        } else {
            path.addCurve(to: CGPoint(x: 11, y: 4), control1: CGPoint(x: 0, y: 28), control2: CGPoint(x: -1, y: 14))
        }
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        let tip = CGMutablePath()
        switch pet {
        case .fox:
            // A great brush of a tail, dipped in cream.
            tail = line(path, size: size, colour(coat.shade), width: 15.5)
            add(line(path, size: size, colour(coat.fur), width: 13.6), to: tail, at: middle)
            tip.move(to: CGPoint(x: 6.5, y: 9))
            tip.addLine(to: CGPoint(x: 10.6, y: 4.4))
            add(line(tip, size: size, colour(coat.light), width: 12.4), to: tail, at: middle)
        case .axolotl:
            // A fin with a spine down the middle.
            tail = line(path, size: size, colour(coat.shade), width: 12.4)
            add(line(path, size: size, colour(coat.light), width: 10.6), to: tail, at: middle)
            add(line(path, size: size, colour(coat.fur), width: 4.5), to: tail, at: middle)
        case .dog:
            tail = line(path, size: size, colour(coat.ear), width: 8)
        default:
            tail = line(path, size: size, colour(coat.shade), width: 7.5)
            tip.move(to: CGPoint(x: 8, y: 6))
            tip.addLine(to: CGPoint(x: 11, y: 4))
            add(line(tip, size: size, colour(coat.light), width: 6.5), to: tail, at: middle)
        }
        add(tail, to: figure, at: .zero,
            anchor: CGPoint(x: (size.width - 4) / size.width, y: (size.height - 4) / size.height), z: 0)
    }

    /// One of the parts shared with the head at the notch.
    private func part(_ piece: Piece) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.bounds = CGRect(origin: .zero, size: PetFeatures.box)
        layer.path = piece.path
        layer.fillColor = piece.fill.map(colour)
        layer.strokeColor = piece.edge.map(colour)
        layer.lineWidth = piece.edge == nil ? 0 : piece.width
        layer.lineCap = .round
        layer.lineJoin = .round
        return layer
    }

    private func buildHead() {
        head = CALayer()
        head.bounds = CGRect(origin: .zero, size: PetFeatures.box)
        let box = PetFeatures.box, middle = CGPoint(x: box.width / 2, y: box.height / 2)
        add(head, to: figure, at: .zero, anchor: CGPoint(x: 0.5, y: 0.92), z: 6)
        ears = PetFeatures.ears(pet).map { ear in
            let layer = CALayer()
            layer.bounds = head.bounds
            for piece in ear.pieces { add(part(piece), to: layer, at: middle) }
            add(layer, to: head, at: ear.root, anchor: CGPoint(x: ear.root.x / box.width, y: ear.root.y / box.height),
                turned: ear.tilt, z: ear.isInFront ? 7 : 0)
            return layer
        }
        let skull = PetFeatures.skull
        add(lit(PetHead.Cheeks().path(in: CGRect(origin: .zero, size: skull.size)).cgPath, size: skull.size),
            to: head, at: CGPoint(x: skull.midX, y: skull.midY), z: 1)
        for piece in PetFeatures.marks(pet) { add(part(piece), to: head, at: middle, z: 2) }
        buildFace(PetFeatures.face)
        dressHead()
    }

    private func buildFace(_ face: CGPoint) {
        for side in [CGFloat(-1), 1] {
            add(oval(9, 5.6, colour(PetCoat.pink.opacity(0.62))), to: head,
                at: CGPoint(x: face.x + side * 15.5, y: face.y + 6), z: 3)
        }
        eyes = CALayer()
        eyes.bounds = CGRect(x: 0, y: 0, width: 40, height: 14)
        add(eyes, to: head, at: CGPoint(x: face.x, y: face.y - 1.4), z: 4)
        openEyes = []
        happyEyes = []
        shutEyes = []
        for side in [CGFloat(-1), 1] {
            let at = CGPoint(x: 20 + side * 9.6, y: 7)
            let eye = oval(7.4, 9.6, colour(PetCoat.ink))
            add(oval(3.5, 3.5, NSColor.white.cgColor), to: eye, at: CGPoint(x: 4.9, y: 2.8))
            add(oval(1.7, 1.7, NSColor.white.withAlphaComponent(0.85).cgColor), to: eye, at: CGPoint(x: 2.4, y: 6.9))
            add(eye, to: eyes, at: at)
            openEyes.append(eye)

            let box = CGRect(x: 0, y: 0, width: 8.4, height: 4)
            let happy = line(PetHead.Curve(up: true).path(in: box.offsetBy(dx: 0, dy: 0.5)).cgPath,
                             size: box.size, colour(coat.lid), width: 2.3)
            add(happy, to: eyes, at: at)
            happyEyes.append(happy)
            let shut = line(PetHead.Curve(up: false).path(in: CGRect(x: 0, y: 0.5, width: 8.4, height: 2.4)).cgPath,
                            size: box.size, colour(coat.lid), width: 2)
            add(shut, to: eyes, at: at)
            shutEyes.append(shut)
        }
        if let nose = coat.nose {
            let isBig = pet == .dog || pet == .panda
            add(oval(isBig ? 6.2 : 4.6, isBig ? 4.4 : 3.2, colour(nose)), to: head,
                at: CGPoint(x: face.x, y: face.y + 5.2), z: 4)
        }
        tongue = oval(5.6, 6, colour(PetCoat.pink))
        add(tongue, to: head, at: CGPoint(x: face.x, y: face.y + 11.4), z: 4)
        gape = oval(10, 11, colour(Color(red: 0.45, green: 0.16, blue: 0.22)))
        add(oval(6, 4, colour(PetCoat.pink)), to: gape, at: CGPoint(x: 5, y: 8))
        add(gape, to: head, at: CGPoint(x: face.x, y: face.y + 11), z: 5)
        let box = CGRect(x: 0, y: 0, width: 8.8, height: 2.8)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addQuadCurve(to: CGPoint(x: box.midX, y: 0), control: CGPoint(x: 2.2, y: 5.6))
        path.addQuadCurve(to: CGPoint(x: box.maxX, y: 0), control: CGPoint(x: 6.6, y: 5.6))
        mouth = line(path, size: box.size, colour(PetCoat.ink.opacity(0.85)), width: 1.5)
        add(mouth, to: head, at: CGPoint(x: face.x, y: face.y + 8.4), z: 6)
        if PetFeatures.hasWhiskers(pet) {
            for side in [CGFloat(-1), 1] {
                for row in [CGFloat(-1), 1] {
                    add(pill(10, 1.1, NSColor.white.withAlphaComponent(0.9).cgColor), to: head,
                        at: CGPoint(x: face.x + side * 24, y: face.y + 6 + row * 2.4),
                        turned: side * row * 0.16, z: 6)
                }
            }
        }
    }

    private func dressHead() {
        worn.forEach { $0.removeFromSuperlayer() }
        let outfit = PetFeatures.outfit(dress)
        let middle = CGPoint(x: PetFeatures.box.width / 2, y: PetFeatures.box.height / 2)
        worn = outfit.behind.map { piece in
            let layer = part(piece)
            add(layer, to: head, at: middle, z: 0.5)
            return layer
        } + outfit.front.map { piece in
            let layer = part(piece)
            add(layer, to: head, at: middle, z: 8)
            return layer
        }
        worn.forEach(sharpen)
        phones.removeFromSuperlayer()
        guard let headphones else { return }
        phones = CALayer()
        phones.bounds = head.bounds
        let band = CGMutablePath()
        band.addArc(center: CGPoint(x: 27.6, y: 28), radius: 26, startAngle: .pi * 1.08, endAngle: .pi * 1.92,
                    clockwise: false)
        add(line(band, size: head.bounds.size, headphones.cgColor, width: 4.2), to: phones,
            at: CGPoint(x: head.bounds.midX, y: head.bounds.midY))
        for side in [CGFloat(-1), 1] {
            add(pill(9.2, 18.4, headphones.cgColor), to: phones, at: CGPoint(x: 27.6 + side * 24.8, y: 30))
        }
        add(phones, to: head, at: CGPoint(x: head.bounds.midX, y: head.bounds.midY), z: 9)
        sharpen(phones)
    }

    // MARK: poses

    private func posture(_ pose: PetPose) -> Posture {
        var p = Posture()
        let standing = [Place(60, 93.5), Place(68, 93.5), Place(39, 93.5), Place(47, 93.5)]
        let hidden = [Place(71, 104, shown: false), Place(37, 104, shown: false)]
        switch pose {
        case .sit:
            break
        case .walk, .run:
            let running = pose == .run
            p.torso = Place(running ? 52 : 51, 87.5, sx: running ? 1.34 : 1.26, sy: running ? 0.74 : 0.78)
            p.belly = Place(52, 93, sx: 1.2, sy: 0.55)
            p.head = Place(running ? 70 : 66, 87, sx: 0.94, sy: 0.94)
            p.tail = Place(35, running ? 89 : 94, angle: running ? -0.9 : -0.15)
            p.legs = standing
            p.feet = hidden
            p.frontLegsInFront = false
        case .sleep:
            p.torso = Place(48, 95.5, sx: 1.55, sy: 0.82)
            p.belly.shown = false
            p.head = Place(66, 104, angle: 0.18, sx: 0.9, sy: 0.9)
            p.tail = Place(32, 96, angle: -0.55)
            p.legs = standing.map { Place($0.x, $0.y, shown: false) }
            p.feet = [Place(72, 105), Place(60, 106)]
            p.eyes = .shut
        case .wave:
            p.legs[0].shown = false
            p.arm = Place(74, 93, angle: 0.95)
            p.eyes = .happy
            p.lips = .tongue
        case .groom:
            p.head = Place(56, 88, angle: -0.2)
            p.legs[0].shown = false
            p.arm = Place(66, 99, angle: -0.5)
            p.eyes = .happy
            p.lips = .tongue
        case .stretch:
            p.torso = Place(49, 95, angle: 0.24, sx: 1.4, sy: 0.7)
            p.belly.shown = false
            p.head = Place(75, 100, angle: 0.1, sx: 0.93, sy: 0.93)
            p.tail = Place(31, 87, angle: 0.2)
            p.legs = [Place(70, 101, angle: -1.45), Place(64, 104, angle: -1.45), Place(36, 93.5), Place(45, 93.5)]
            p.feet = hidden
            p.eyes = .shut
            p.lips = .tongue
            p.frontLegsInFront = false
        case .yawn:
            p.torso = Place(54, 91, sx: 0.96, sy: 1.08)
            p.head = Place(53, 81, angle: -0.16)
            p.eyes = .shut
            p.lips = .yawn
        case .scratch:
            p.head = Place(58, 87, angle: 0.3)
            p.legs[2] = Place(73, 98, angle: -2.6)
            p.feet[0].shown = false
            p.eyes = .happy
            p.frontLegsInFront = false
        case .dance:
            p.torso = Place(54, 87, sx: 0.92, sy: 1.04)
            p.belly = Place(54, 89, sx: 0.95, sy: 1.05)
            p.head = Place(54, 76)
            p.tail = Place(40, 98, angle: -0.35)
            p.legs = [Place(72, 88, angle: -1.85), Place(36, 88, angle: 1.85), Place(62, 93.5), Place(46, 93.5)]
            p.feet = hidden
            p.eyes = .happy
            p.lips = .tongue
        case .roll:
            p.eyes = .happy
            p.lips = .tongue
        case .pounce:
            p.torso = Place(48, 97, sx: 1.22, sy: 0.72)
            p.belly.shown = false
            p.head = Place(68, 100, sx: 0.95, sy: 0.95)
            p.tail = Place(33, 92, angle: -0.6)
            p.legs = [Place(66, 99, angle: -0.75, sy: 0.8), Place(59, 99, angle: -0.6, sy: 0.8),
                      Place(36, 97, angle: 0.45, sy: 0.75), Place(45, 97, angle: 0.45, sy: 0.75)]
            p.feet = hidden
            p.eyes = .big
        case .bat:
            p.head = Place(55, 85, angle: 0.08)
            p.legs[0].shown = false
            p.arm = Place(66, 95, angle: 1.5)
            p.eyes = .big
            p.lips = .tongue
        case .eat:
            p.torso = Place(49, 93, sx: 1.12, sy: 0.9)
            p.belly = Place(51, 96, sx: 1, sy: 0.85)
            p.head = Place(68, 101, angle: 0.3, sx: 0.95, sy: 0.95)
            p.tail = Place(36, 99, angle: -0.1)
            p.legs = [Place(64, 93.5), Place(57, 93.5), Place(37, 93.5, shown: false), Place(46, 93.5, shown: false)]
            p.feet = [Place(36, 104), Place(44, 105)]
            p.eyes = .happy
            p.lips = .chew
            p.frontLegsInFront = false
        case .held, .fall:
            let falling = pose == .fall
            p.torso = Place(54, 80, sx: 0.86, sy: 1.1)
            p.belly = Place(54, 83, sx: 0.86, sy: 1.1)
            p.head = Place(54, 70)
            // Streaming up behind a fall, and within the window either way.
            p.tail = falling ? Place(42, 92, angle: -0.35) : Place(43, 88, angle: -1.25)
            p.legs = [Place(66, 74, angle: falling ? -2.3 : -0.65), Place(42, 74, angle: falling ? 2.3 : 0.65),
                      Place(61, 92, angle: falling ? -0.6 : -0.12), Place(47, 92, angle: falling ? 0.6 : 0.12)]
            p.feet = hidden
            p.eyes = falling ? .happy : .big
            p.lips = .tongue
            p.casts = false
        case .land:
            p.eyes = .happy
            p.lips = .tongue
        case .spin:
            p = posture(.dance)
            p.legs[0] = Place(71, 89, angle: -1.25)
            p.legs[1] = Place(37, 89, angle: 1.25)
        case .flip:
            // Tucked up.
            p.torso = Place(54, 86, sx: 0.98, sy: 0.96)
            p.belly = Place(54, 88)
            p.head = Place(56, 82, angle: 0.12)
            p.tail = Place(40, 96, angle: 0.5)
            p.legs = [Place(66, 84, angle: -0.9), Place(44, 84, angle: 0.9), Place(63, 94, angle: -1), Place(47, 94, angle: 1)]
            p.feet = hidden
            p.eyes = .happy
            p.lips = .tongue
            p.casts = false
        case .highFive:
            p.legs[0].shown = false
            p.arm = Place(73, 78, angle: 0.32)
            p.head = Place(52, 83, angle: -0.06)
            p.eyes = .big
            p.lips = .tongue
        case .sing:
            p.head = Place(53, 82, angle: -0.13)
            p.legs[0].shown = false
            p.eyes = .happy
            p.lips = .yawn
        case .bathe:
            p.torso.shown = false
            p.belly.shown = false
            p.head = Place(54, 77)
            p.tail.shown = false
            p.legs = standing.map { Place($0.x, $0.y, shown: false) }
            p.feet = hidden
            p.eyes = .happy
        case .shake:
            p.eyes = .shut
            p.legs = [Place(64, 93.5, angle: -0.2), Place(44, 93.5, angle: 0.2), p.legs[2], p.legs[3]]
        case .brush:
            p.head = Place(55, 84, angle: 0.08)
            p.eyes = .happy
        case .sip:
            p.legs[0].shown = false
            p.legs[1].shown = false
            p.eyes = .happy
        case .cuddle:
            p.head = Place(54, 81, angle: 0.08)
            p.legs[0].shown = false
            p.legs[1].shown = false
            p.eyes = .happy
        case .nap:
            p = posture(.sleep)
            p.head = Place(68, 100, angle: 0.14, sx: 0.9, sy: 0.9)
            p.torso.y = 92
            p.feet = hidden
            p.casts = false
        case .box:
            p.torso = Place(54, 91, sy: 0.9)
            p.belly.shown = false
            p.head = Place(54, 78)
            p.tail.shown = false
            p.legs = standing.map { Place($0.x, $0.y, shown: false) }
            p.feet = hidden
            p.eyes = .big
            p.casts = false
        case .skate:
            p.torso = Place(52, 79, sx: 1.12, sy: 0.88)
            p.belly = Place(54, 82, sx: 1.05, sy: 0.75)
            p.head = Place(60, 72, angle: -0.05, sx: 0.97, sy: 0.97)
            p.tail = Place(37, 86, angle: -0.85)
            p.legs = [Place(66, 78, angle: -1.75), Place(68, 84, angle: -0.4), Place(42, 84, angle: 0.4), Place(38, 78, angle: 1.5)]
            p.feet = hidden
            p.eyes = .big
            p.lips = .tongue
            p.frontLegsInFront = false
        case .hidden:
            p.sunk = 118
            p.casts = false
        case .peek:
            p.sunk = 45
            p.casts = false
            p.tail.shown = false
            p.legs[0].shown = false
            p.legs[1].shown = false
            p.eyes = .big
        case .special:
            p = special()
        }
        // A bunny's puff sits lower and closer.
        if hasPuff, p.tail.x < 45 { p.tail = Place(p.tail.x + 2, p.tail.y) }
        return p
    }

    /// The one trick nobody else does.
    private func special() -> Posture {
        var p = Posture()
        let gone = [Place(71, 104, shown: false), Place(37, 104, shown: false)]
        switch pet {
        case .cat, .eyes:
            p.torso = Place(45, 92, sx: 1.2, sy: 0.9)
            p.belly.shown = false
            p.head = Place(61, 86, angle: 0.06)
            p.tail = Place(31, 101, angle: -0.2)
            p.legs = [Place(74, 86, angle: -0.25), Place(60, 87, angle: -0.15), Place(37, 93.5, shown: false), Place(46, 93.5, shown: false)]
            p.feet = [Place(32, 104), Place(42, 105)]
            p.eyes = .happy
        case .dog:
            p.torso = Place(46, 90, angle: 0.3, sx: 1.26, sy: 0.78)
            p.belly.shown = false
            p.head = Place(70, 99, angle: 0.16, sx: 0.95, sy: 0.95)
            p.tail = Place(32, 80, angle: 0.15)
            p.legs = [Place(70, 96), Place(62, 96), Place(34, 91), Place(43, 91)]
            p.feet = gone
            p.eyes = .happy
            p.lips = .tongue
            p.frontLegsInFront = false
        case .bunny:
            p.torso = Place(54, 87, sx: 0.96, sy: 1.02)
            p.belly = Place(54, 90)
            p.head = Place(54, 79)
            p.tail = Place(40, 98)
            p.legs = [Place(70, 86, angle: -1.2), Place(38, 86, angle: 1.2), Place(64, 93, angle: -0.5), Place(44, 93, angle: 0.5)]
            p.feet = gone
            p.eyes = .happy
            p.lips = .tongue
        case .fox:
            p.eyes = .big
            p.casts = false
        case .panda:
            p.eyes = .shut
        case .hamster:
            p = posture(.run)
            p.eyes = .big
            p.scale = 0.68
            p.lift = 5
            p.casts = false
        case .axolotl:
            p.head = Place(53, 82, angle: -0.08)
            p.lips = .yawn
        }
        return p
    }

    private func put(_ layer: CALayer, _ place: Place) {
        layer.position = CGPoint(x: place.x, y: place.y)
        layer.transform = CATransform3DScale(CATransform3DMakeRotation(place.angle, 0, 0, 1), place.sx, place.sy, 1)
        layer.opacity = place.shown ? 1 : 0
    }

    private func arrange() {
        let p = posture(pose)
        put(torso, p.torso)
        put(belly, p.belly)
        put(head, p.head)
        put(tail, p.tail)
        put(arm, p.arm)
        for (layer, place) in zip(legs, p.legs) { put(layer, place) }
        for (layer, place) in zip(feet, p.feet) { put(layer, place) }
        legs[1].zPosition = p.frontLegsInFront ? 4 : 1
        legs[3].zPosition = 1
        // The leg that scratches comes up in front of the head.
        legs[2].zPosition = pose == .scratch ? 7 : 4
        // Paws thrown in the air are in front of everything.
        if [.dance, .spin, .skate].contains(pose) || (pose == .special && pet == .bunny) { (legs[0].zPosition, legs[1].zPosition) = (8, 8) } else { legs[0].zPosition = 4 }
        if pose == .skate { legs[1].zPosition = 4 }
        figure.transform = CATransform3DMakeScale(facing, 1, 1)
        for board in [prop?.behind, prop?.front] { board?.transform = figure.transform }
        squash.transform = CATransform3DMakeScale(p.scale, p.scale, 1)
        squash.position = CGPoint(x: 54, y: Self.ground - p.lift)
        // Its own layer has y upwards.
        stage.position = CGPoint(x: 0, y: -p.sunk)
        // Nothing shows under the edge it hides behind, or under the snow.
        layer?.masksToBounds = p.sunk > 0 || (pose == .special && pet == .fox)
        floorShadow.opacity = p.casts ? 1 : 0
        show(eyes: p.eyes)
        mouth.opacity = p.lips == .yawn ? 0 : 1
        tongue.opacity = p.lips == .tongue || p.lips == .chew ? 1 : 0
        gape.opacity = p.lips == .yawn ? 1 : 0
    }

    private func show(eyes style: Eyes) {
        let style = isExcited ? .big : style
        for eye in openEyes {
            eye.opacity = style == .open || style == .big ? 1 : 0
            eye.transform = style == .big ? CATransform3DMakeScale(1.22, 1.22, 1) : CATransform3DIdentity
        }
        happyEyes.forEach { $0.opacity = style == .happy ? 1 : 0 }
        shutEyes.forEach { $0.opacity = style == .shut ? 1 : 0 }
    }

    // MARK: movement

    /// Adds to a part's posture, over and over, or `once`.
    private func move(_ layer: CALayer, _ key: String, _ values: [CGFloat], every seconds: TimeInterval,
                      at times: [Double]? = nil, phase: Double = 0, fps: Float = 20, once: Bool = false) {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values
        animation.keyTimes = times?.map { NSNumber(value: $0) }
        animation.duration = seconds
        animation.isAdditive = true
        animation.repeatCount = once ? 1 : .infinity
        animation.timeOffset = phase * seconds
        animation.calculationMode = times == nil ? .cubic : .linear
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: min(fps, 10), maximum: fps, preferred: fps)
        // A one-off takes itself away when it ends.
        guard !once else { return layer.add(animation, forKey: "once \(key)") }
        let name = "move \(key) \(looping.count)"
        layer.add(animation, forKey: name)
        looping.append((layer, name))
    }

    private func blink() {
        for eye in openEyes {
            move(eye, "transform.scale.y", [0, 0, -0.9, 0, 0], every: 4.3, at: [0, 0.9, 0.925, 0.95, 1])
        }
    }

    private func breathe(_ depth: CGFloat = 0.045, every seconds: TimeInterval = 2.6) {
        move(torso, "transform.scale.y", [0, depth, 0], every: seconds)
        move(head, "position.y", [0, -depth * 22, 0], every: seconds)
    }

    private func wag(_ reach: CGFloat, every seconds: TimeInterval) {
        move(tail, "transform.rotation.z", [0, reach, 0, -reach * 0.45, 0], every: seconds)
    }

    private func idleTail() { pet == .dog ? wag(0.42, every: 0.62) : wag(0.3, every: 2.4) }

    private func restart() {
        for (layer, name) in looping { layer.removeAnimation(forKey: name) }
        looping = []
        floating.forEach { $0.removeFromSuperlayer() }
        floating = []
        bring()
        switch pose {
        case .sit:
            // Still, but for a little something now and then: see `fidget`.
            if headphones != nil {
                move(squash, "position.y", [0, -3.5, 0], every: 0.62, fps: 60)
                move(head, "transform.rotation.z", [-0.09, 0.09, -0.09], every: 1.24, fps: 60)
            }
        case .walk, .run:
            let running = pose == .run
            let period = running ? 0.3 : 0.56
            let reach: CGFloat = running ? 0.85 : 0.46
            // Walking pairs the legs corner to corner; a gallop pairs front with back.
            let phases = running ? [0, 0.12, 0.5, 0.62] : [0, 0.5, 0.5, 0]
            for (leg, phase) in zip(legs, phases) {
                move(leg, "transform.rotation.z", [reach, 0, -reach, 0, reach], every: period, phase: phase, fps: 60)
                move(leg, "position.y", [0, 0, 0, -3.5, 0], every: period, phase: phase, fps: 60)
            }
            let bob: CGFloat = running ? -4 : -1.7
            for part in [torso, belly, head, tail] {
                move(part, "position.y", [0, bob, 0, bob, 0], every: period, fps: 60)
            }
            if running { move(torso, "transform.rotation.z", [-0.07, 0.07, -0.07], every: period, fps: 60) }
            wag(running ? 0.18 : 0.24, every: running ? 0.3 : 1.12)
            blink()
        case .sleep:
            move(torso, "transform.scale.y", [0, 0.075, 0], every: 3.6, fps: 8)
            move(head, "position.y", [0, -1.6, 0], every: 3.6, fps: 8)
            float(["z", "Z", "z"], size: [11, 16, 13], every: 3.2)
        case .wave:
            breathe()
            idleTail()
            move(arm, "transform.rotation.z", [-0.35, 0.4, -0.35], every: 0.42, fps: 60)
            move(head, "transform.rotation.z", [0, 0.09, 0], every: 0.84)
        case .groom:
            breathe()
            wag(0.2, every: 2)
            move(arm, "transform.rotation.z", [-0.1, 0.14, -0.1], every: 0.46)
            move(head, "position.y", [0, 2.4, 0], every: 0.46)
            move(head, "transform.rotation.z", [0, -0.08, 0], every: 0.46)
            move(tongue, "transform.scale.y", [-0.4, 0.3, -0.4], every: 0.46)
        case .stretch:
            move(torso, "transform.scale.x", [-0.18, 0.06, 0.1, 0.06, 0], every: 1.9, once: true)
            move(tail, "transform.rotation.z", [0, 0.3, -0.2, 0.3, 0], every: 1.2)
            move(head, "position.y", [-6, 0, 1, 0, -2], every: 1.9, once: true)
        case .yawn:
            for axis in ["transform.scale.x", "transform.scale.y"] {
                move(gape, axis, [-0.85, 0.15, 0.15, -0.85], every: 1.7, at: [0, 0.3, 0.72, 1], once: true)
            }
            move(head, "transform.rotation.z", [0.16, -0.06, -0.06, 0.16], every: 1.7, once: true)
            for ear in ears { move(ear, "transform.rotation.z", [0, 0.3, 0.3, 0], every: 1.7, once: true) }
        case .scratch:
            move(legs[2], "transform.rotation.z", [-0.28, 0.28, -0.28], every: 0.14, fps: 60)
            move(head, "transform.rotation.z", [0, 0.07, 0], every: 0.14, fps: 60)
            for ear in ears { move(ear, "transform.rotation.z", [-0.2, 0.25, -0.2], every: 0.14, fps: 60) }
            wag(0.3, every: 0.5)
        case .dance:
            move(squash, "position.y", [0, -9, 0], every: 0.42, fps: 60)
            move(squash, "transform.rotation.z", [-0.14, 0.14, -0.14], every: 0.84, fps: 60)
            move(squash, "transform.scale.y", [-0.07, 0.04, -0.07], every: 0.42, fps: 60)
            move(legs[0], "transform.rotation.z", [-0.5, 0.5, -0.5], every: 0.84, fps: 60)
            move(legs[1], "transform.rotation.z", [-0.5, 0.5, -0.5], every: 0.84, fps: 60)
            for (index, leg) in legs.suffix(2).enumerated() {
                move(leg, "position.y", [0, -5, 0, 0, 0], every: 0.84, phase: Double(index) * 0.5, fps: 60)
            }
            wag(0.45, every: 0.42)
            float(["♪", "♫"], size: [15, 17], every: 1.6)
        case .roll:
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = 2 * Double.pi * Double(facing)
            turn.duration = 0.82
            turn.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            spinner.add(turn, forKey: "turn")
            looping.append((spinner, "turn"))
            move(spinner, "position.y", [0, -24, -26, 0], every: 0.82, once: true)
        case .pounce:
            move(torso, "transform.rotation.z", [-0.12, 0.12, -0.12], every: 0.17, fps: 60)
            move(head, "position.x", [-1.6, 1.6, -1.6], every: 0.17, fps: 60)
            wag(0.55, every: 0.22)
        case .bat:
            move(arm, "transform.rotation.z", [-1.2, 0.35, -0.1], every: 0.42, fps: 60, once: true)
            move(head, "transform.rotation.z", [-0.1, 0.12, 0], every: 0.42, once: true)
            wag(0.4, every: 0.4)
        case .eat:
            move(head, "position.y", [0, 3.5, 0], every: 0.34)
            move(head, "transform.rotation.z", [0, 0.08, 0], every: 0.34)
            move(tongue, "transform.scale.y", [-0.6, 0.1, -0.6], every: 0.34)
            wag(0.42, every: 0.5)
        case .held:
            for (index, leg) in legs.enumerated() {
                move(leg, "transform.rotation.z", [-0.22, 0.22, -0.22], every: 0.9, phase: Double(index) * 0.17)
            }
            wag(0.3, every: 1)
            move(squash, "transform.rotation.z", [-0.05, 0.05, -0.05], every: 1.3)
            blink()
        case .fall:
            for (index, leg) in legs.enumerated() {
                move(leg, "transform.rotation.z", [-0.35, 0.35, -0.35], every: 0.22, phase: Double(index) * 0.25, fps: 60)
            }
            for ear in ears { move(ear, "transform.rotation.z", [0.1, -0.15, 0.1], every: 0.2, fps: 60) }
            wag(0.5, every: 0.25)
        case .land:
            move(squash, "transform.scale.y", [-0.22, 0.1, -0.04, 0], every: 0.36, fps: 60, once: true)
            move(squash, "transform.scale.x", [0.2, -0.07, 0.03, 0], every: 0.36, fps: 60, once: true)
        case .spin:
            let turns = PetPose.spin.seconds ?? 1.4
            move(spinner, "transform.scale.x", [0, -1, -2, -1, 0, -1, -2, -1, 0, -1, -2, -1, 0], every: turns, fps: 60, once: true)
            move(squash, "position.y", [0, -8, 0, -8, 0, -8, 0], every: turns, fps: 60, once: true)
            for ear in ears { move(ear, "transform.rotation.z", [0, 0.2, 0], every: turns / 3, fps: 60) }
        case .flip:
            let over = CABasicAnimation(keyPath: "transform.rotation.z")
            over.fromValue = 0
            over.toValue = -2 * Double.pi * Double(facing)
            over.duration = PetMotion.flipSeconds
            spinner.add(over, forKey: "turn")
            looping.append((spinner, "turn"))
            // Upside down its ears would reach below the window.
            move(spinner, "position.y", [0, -16, -16, 0], every: PetMotion.flipSeconds, at: [0, 0.3, 0.7, 1], fps: 60, once: true)
        case .highFive:
            breathe()
            idleTail()
            move(arm, "transform.rotation.z", [0, 0.1, 0], every: 1.3)
            blink()
        case .sing:
            for axis in ["transform.scale.x", "transform.scale.y"] {
                move(gape, axis, [-0.7, 0.1, -0.55, 0.2, -0.7], every: 1.24)
            }
            move(head, "transform.rotation.z", [-0.08, 0.1, -0.08], every: 1.24)
            move(squash, "position.y", [0, -3, 0], every: 0.62, fps: 30)
            wag(0.3, every: 1.24)
            float(["♪", "♫", "♪"], size: [15, 18, 13], every: 1.9)
        case .bathe:
            move(head, "transform.rotation.z", [-0.07, 0.07, -0.07], every: 1)
            move(head, "position.x", [-1.6, 1.6, -1.6], every: 0.5)
            for ear in ears { move(ear, "transform.rotation.z", [0, 0.16, 0], every: 0.5) }
        case .shake:
            move(head, "transform.rotation.z", [-0.24, 0.24, -0.24], every: 0.12, fps: 60)
            move(torso, "transform.rotation.z", [0.1, -0.1, 0.1], every: 0.12, fps: 60)
            for ear in ears { move(ear, "transform.rotation.z", [-0.4, 0.4, -0.4], every: 0.12, fps: 60) }
            wag(0.6, every: 0.14)
        case .brush:
            breathe()
            wag(0.24, every: 1.6)
            move(head, "transform.rotation.z", [0, 0.07, 0], every: 1.15)
            for ear in ears { move(ear, "transform.rotation.z", [0, -0.24, 0], every: 1.15) }
        case .sip:
            breathe()
            wag(0.2, every: 2)
        case .cuddle:
            move(head, "transform.rotation.z", [-0.1, 0.06, -0.1], every: 1.8)
            move(squash, "transform.scale.y", [0, -0.03, 0], every: 0.9)
            wag(0.36, every: 0.7)
            float(["♥", "♥", "♥"], size: [14, 18, 12], every: 1.8, NSColor(PetCoat.pink))
        case .nap:
            move(torso, "transform.scale.y", [0, 0.075, 0], every: 3.6, fps: 8)
            move(head, "position.y", [0, -1.6, 0], every: 3.6, fps: 8)
            float(["z", "Z", "z"], size: [11, 16, 13], every: 3.2)
        case .box:
            // Down inside, a look round, down again, and up for good.
            let all = PetProp.boxSeconds, times = [0, 0.13, 0.17, 0.35, 0.38, 0.48, 0.52, 0.56, 1]
            move(head, "position.y", [21, 21, 9, 9, 21, 21, -7, 0, 0], every: all, at: times, fps: 60, once: true)
            move(head, "transform.scale.y", [-0.5, -0.5, 0, 0, -0.5, -0.5, 0.08, 0, 0], every: all, at: times, fps: 60, once: true)
            move(eyes, "position.x", [0, 0, -2.4, -2.4, 2.4, 2.4, 0, 0], every: all, at: [0, 0.17, 0.19, 0.25, 0.27, 0.33, 0.35, 1],
                 once: true)
            move(head, "transform.rotation.z", [0, 0, 0.12, -0.12, 0.12, -0.12, 0], every: all,
                 at: [0, 0.56, 0.64, 0.72, 0.8, 0.88, 1], once: true)
        case .skate:
            move(squash, "position.y", [0, -1.4, 0], every: 0.3, fps: 60)
            move(head, "transform.rotation.z", [0, -0.05, 0], every: 0.7)
            for ear in ears { move(ear, "transform.rotation.z", [-0.22, -0.34, -0.22], every: 0.24, fps: 60) }
            for index in [0, 3] { move(legs[index], "transform.rotation.z", [-0.12, 0.12, -0.12], every: 0.5, fps: 30) }
            wag(0.2, every: 0.3)
        case .hidden:
            break
        case .peek:
            // Up a little further, a look each way.
            move(stage, "position.y", [0, 0, 7, 7, 0, 0], every: 2.4, at: [0, 0.1, 0.2, 0.7, 0.8, 1])
            move(eyes, "position.x", [0, -2.4, -2.4, 2.4, 2.4, 0], every: 2.4, at: [0, 0.14, 0.4, 0.46, 0.76, 0.9])
            blink()
        case .special:
            moveSpecially()
        }
        placeFloating()
    }

    /// Fetches whatever the pose needs, and puts away what the last one did.
    private func bring() {
        for old in [prop?.behind, prop?.among, prop?.front].compactMap({ $0 }) {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.16)
            CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
            old.opacity = 0
            CATransaction.commit()
        }
        prop = PetProp(pose, pet: pet, tint: dress.tint)
        guard let prop else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let foot = CGPoint(x: 0.5, y: Self.ground / Self.canvas.height)
        add(prop.behind, to: stage, at: CGPoint(x: 54, y: Self.ground), anchor: foot, z: -1)
        add(prop.among, to: figure, at: CGPoint(x: 54, y: 58), z: prop.depth)
        add(prop.front, to: stage, at: CGPoint(x: 54, y: Self.ground), anchor: foot, z: 5)
        for board in [prop.behind, prop.front] { board.transform = CATransform3DMakeScale(facing, 1, 1) }
        for layer in [prop.behind, prop.among, prop.front] { sharpen(layer) }
        CATransaction.commit()
        for one in prop.moves {
            move(one.layer, one.key, one.values, every: one.seconds, at: one.times, phase: one.phase, fps: one.fps, once: one.once)
        }
        // It arrives with a bounce. The edge it peeks over was always there.
        guard pose != .peek else { return }
        for layer in [prop.behind, prop.among, prop.front] {
            move(layer, "transform.scale.y", [-0.8, 0.1, -0.03, 0], every: 0.36, fps: 60, once: true)
        }
    }

    private func moveSpecially() {
        let all = PetPose.special.seconds ?? 3.8
        switch pet {
        case .cat, .eyes:
            breathe()
            wag(0.3, every: 1.6)
            for (index, leg) in legs.prefix(2).enumerated() {
                move(leg, "position.y", [0, -6, 0, 0, 0], every: 0.8, phase: Double(index) * 0.5, fps: 30)
            }
            move(head, "transform.rotation.z", [-0.05, 0.05, -0.05], every: 0.8)
            float(["♥", "♥"], size: [13, 16], every: 2, NSColor(PetCoat.pink))
        case .dog:
            for (index, leg) in legs.prefix(2).enumerated() {
                move(leg, "transform.rotation.z", [-0.9, 0.7, -0.9], every: 0.2, phase: Double(index) * 0.5, fps: 60)
            }
            move(head, "position.y", [0, 2.5, 0], every: 0.2, fps: 60)
            move(torso, "transform.rotation.z", [-0.04, 0.04, -0.04], every: 0.2, fps: 60)
            wag(0.6, every: 0.26)
        case .bunny:
            // Three leaps, twisting in the air.
            let leaps = [0.0, 0.16, 0.3, 0.33, 0.5, 0.63, 0.66, 0.83, 0.97, 1]
            move(squash, "position.y", [0, -20, 0, 0, -20, 0, 0, -20, 0, 0], every: all, at: leaps, fps: 60, once: true)
            move(squash, "transform.scale.y", [-0.12, 0.08, -0.14, -0.1, 0.08, -0.14, -0.1, 0.08, -0.14, 0], every: all, at: leaps,
                 fps: 60, once: true)
            move(spinner, "transform.rotation.z", [0, 0.5, 0, 0, -0.5, 0, 0, 0.6, 0, 0], every: all, at: leaps, fps: 60, once: true)
            for (index, ear) in ears.enumerated() {
                let way: CGFloat = index == 0 ? -1 : 1
                move(ear, "transform.rotation.z", [0, 0.4 * way, -0.1 * way, 0], every: all / 3, fps: 60)
            }
        case .fox:
            // Crouch, up, over, in; a kick or two; out the other side.
            let way = facing
            move(spinner, "transform.rotation.z", [0, 0, 2.2, 3.14, 3.14, 5.2, 6.28, 6.28].map { $0 * way }, every: all,
                 at: [0, 0.07, 0.16, 0.21, 0.78, 0.85, 0.9, 1], fps: 60, once: true)
            move(squash, "position.y", [0, 5, -26, 2, 2, -24, 0, 0], every: all, at: [0, 0.06, 0.14, 0.21, 0.78, 0.84, 0.9, 1],
                 fps: 60, once: true)
            move(spinner, "position.x", [0, 0, 1.6, -1.6, 1.6, -1.6, 1.6, -1.6, 0, 0], every: all,
                 at: [0, 0.3, 0.36, 0.42, 0.48, 0.54, 0.6, 0.66, 0.72, 1], fps: 60, once: true)
            for (index, foot) in feet.enumerated() {
                move(foot, "position.y", [0, -6, 0, 4, 0], every: 0.36, phase: Double(index) * 0.5, fps: 60)
            }
            wag(0.7, every: 0.4)
        case .panda:
            // Ah. Ah. Choo.
            let times = [0, 0.14, 0.2, 0.36, 0.42, 0.62, 0.66, 0.74, 0.84, 1]
            move(head, "transform.rotation.z", [0, -0.14, -0.06, -0.26, -0.16, -0.4, 0.46, 0.3, 0, 0], every: all, at: times, fps: 60,
                 once: true)
            move(head, "position.y", [0, -1, 0, -2, -1, -4, 7, 4, 0, 0], every: all, at: times, fps: 60, once: true)
            move(gape, "opacity", [0, 0.9, 0.2, 1, 0.3, 1, 1, 0, 0, 0], every: all, at: times, once: true)
            move(mouth, "opacity", [0, -1, 0, -1, -0.6, -1, -1, 0, 0, 0], every: all, at: times, once: true)
            move(squash, "position.x", [0, 0, 0, 0, 0, 0, -9, -9, 0, 0].map { $0 * facing }, every: all, at: times, fps: 60, once: true)
            // Quite a surprise.
            let wide = [0, 0.66, 0.67, 1.0]
            for eye in shutEyes { move(eye, "opacity", [0, 0, -1, -1], every: all, at: wide, once: true) }
            for eye in openEyes {
                move(eye, "opacity", [0, 0, 1, 1], every: all, at: wide, once: true)
                move(eye, "transform.scale", [0.3, 0.3], every: all, at: [0, 1], once: true)
            }
            for ear in ears { move(ear, "transform.rotation.z", [0, 0, 0.4, -0.2, 0], every: all, at: [0, 0.64, 0.7, 0.8, 1], once: true) }
        case .hamster:
            let phases = [0, 0.12, 0.5, 0.62]
            for (leg, phase) in zip(legs, phases) {
                move(leg, "transform.rotation.z", [0.85, 0, -0.85, 0, 0.85], every: 0.24, phase: phase, fps: 60)
            }
            for part in [torso, belly, head, tail] { move(part, "position.y", [0, -3, 0, -3, 0], every: 0.24, fps: 60) }
            for ear in ears { move(ear, "transform.rotation.z", [-0.2, -0.32, -0.2], every: 0.24, fps: 60) }
        case .axolotl:
            breathe()
            for axis in ["transform.scale.x", "transform.scale.y"] { move(gape, axis, [-0.62, -0.42, -0.62], every: 0.8) }
            for (index, ear) in ears.enumerated() {
                move(ear, "transform.rotation.z", [0, 0.14, 0, -0.1, 0], every: 1.1, phase: Double(index % 3) / 3)
            }
            wag(0.3, every: 1.4)
            blink()
        }
    }

    /// One small sign of life for a sitting pet. A movement that never stops
    /// keeps the window server drawing; a short one now and then does not.
    func fidget() {
        guard pose == .sit, headphones == nil else { return }
        switch Int.random(in: 0..<11) {
        case 9:
            think(Thought.allCases.randomElement() ?? .love)
        case 0, 1: blinkOnce([0, -0.9, 0], over: 0.22)
        case 2: blinkOnce([0, -0.9, 0, -0.9, 0], over: 0.46)
        case 3, 4:
            if pet == .dog {
                move(tail, "transform.rotation.z", [0, 0.45, -0.2, 0.45, -0.2, 0.4, 0], every: 1.3, once: true)
            } else {
                move(tail, "transform.rotation.z", [0, 0.34, -0.16, 0.2, 0], every: 1.3, once: true)
            }
        case 5:
            guard let ear = ears.randomElement() else { return blinkOnce([0, -0.9, 0], over: 0.22) }
            move(ear, "transform.rotation.z", [0, 0.34, -0.14, 0.1, 0], every: 0.5, once: true)
        case 6:
            let way: CGFloat = Bool.random() ? 1 : -1
            move(head, "transform.rotation.z", [0, 0.12 * way, 0.12 * way, 0], every: 1.5, at: [0, 0.2, 0.8, 1],
                 once: true)
        default:
            move(torso, "transform.scale.y", [0, 0.055, 0], every: 1.3, once: true)
            move(head, "position.y", [0, -1.3, 0], every: 1.3, once: true)
        }
    }

    private func blinkOnce(_ values: [CGFloat], over seconds: TimeInterval) {
        for eye in openEyes { move(eye, "transform.scale.y", values, every: seconds, fps: 30, once: true) }
    }

    /// Holds every movement still, for when nobody is there to see it.
    func freeze(_ frozen: Bool) {
        guard let layer, frozen != (layer.speed == 0) else { return }
        if frozen {
            let now = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            layer.timeOffset = now
        } else {
            let held = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - held
        }
    }

    /// Letters that drift up: sleep and music.
    private func float(_ letters: [String], size: [CGFloat], every seconds: TimeInterval, _ colour: NSColor = .white) {
        for (index, letter) in letters.enumerated() {
            let text = CATextLayer()
            text.string = NSAttributedString(string: letter, attributes: [
                .font: NSFont.systemFont(ofSize: size[index], weight: .heavy),
                .foregroundColor: colour])
            text.bounds = CGRect(x: 0, y: 0, width: size[index] + 2, height: size[index] * 1.4)
            text.zPosition = 6
            text.shadowOpacity = 0.55
            text.shadowRadius = 1.5
            text.shadowOffset = .zero
            text.opacity = 0
            text.contentsScale = 2
            stage.addSublayer(text)
            floating.append(text)
            let phase = Double(index) / Double(letters.count)
            move(text, "position.y", [10, -16], every: seconds, at: [0, 1], phase: phase)
            move(text, "position.x", [-2, 3, -1], every: seconds, phase: phase)
            move(text, "opacity", [0, 1, 1, 0], every: seconds, at: [0, 0.2, 0.7, 1], phase: phase)
        }
    }

    /// Beside the head, on whichever side it faces.
    private func placeFloating() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, letter) in floating.enumerated() {
            let x = 74 + CGFloat(index % 2) * 16 + (index == 2 ? 5 : 0)
            let y: CGFloat = pose == .dance ? 40 - CGFloat(index) * 9 : 66 - CGFloat(index) * 10
            let isLeftOfHead = pose == .dance && index % 2 == 1
            let across = isLeftOfHead ? 108 - x : x
            letter.position = CGPoint(x: facing > 0 ? across : 108 - across, y: y)
        }
        CATransaction.commit()
    }

    static func heart(in box: CGRect) -> CGPath {
        let path = CGMutablePath()
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: box.minX + box.width * x, y: box.minY + box.height * y) }
        path.move(to: at(0.5, 1))
        path.addCurve(to: at(0, 0.32), control1: at(0.3, 0.82), control2: at(0, 0.62))
        path.addCurve(to: at(0.5, 0.2), control1: at(0, -0.08), control2: at(0.4, -0.08))
        path.addCurve(to: at(1, 0.32), control1: at(0.6, -0.08), control2: at(1, -0.08))
        path.addCurve(to: at(0.5, 1), control1: at(1, 0.62), control2: at(0.7, 0.82))
        path.closeSubpath()
        return path
    }
}
