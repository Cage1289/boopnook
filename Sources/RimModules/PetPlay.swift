import CoreGraphics
import Foundation

/// Something to ask the pet for.
public enum PetTrick: String, CaseIterable, Sendable {
    case ball, butterfly, bubbles, box, hide, skate
    case treat, cocoa, bath, brush, cuddle, nap
    case dance, spin, flip, highFive, sing, special
    case follow, climb

    public static let games: [PetTrick] = [.ball, .butterfly, .bubbles, .box, .hide, .skate]
    public static let care: [PetTrick] = [.treat, .cocoa, .bath, .brush, .cuddle, .nap]
    public static let tricks: [PetTrick] = [.dance, .spin, .flip, .highFive, .sing, .special]
    /// What it gets up to by itself now and then, in turn.
    static let whims: [PetTrick] = [.butterfly, .box, .bubbles, .skate, .cocoa]

    /// Each pet has a trick of its own.
    public func title(for pet: PetKind) -> String {
        switch self {
        case .hide: return "Hide & seek"
        case .highFive: return "High five"
        case .special:
            switch pet {
            case .cat, .eyes: return "Knead"
            case .dog: return "Dig"
            case .bunny: return "Binky"
            case .fox: return "Snow dive"
            case .panda: return "Sneeze"
            case .hamster: return "Wheel"
            case .axolotl: return "Blow bubbles"
            }
        default: return rawValue.capitalized
        }
    }
}

/// A thing that bounces and rolls, placed by its middle.
public struct ToyMotion: Equatable, Sendable {
    public var position: CGPoint
    public var velocity: CGVector
    public let radius: CGFloat
    /// How much of its speed it keeps off the floor.
    public let bounce: CGFloat
    /// Radians it has rolled.
    public private(set) var spin: CGFloat = 0
    public private(set) var isHeld = false

    public init(position: CGPoint, velocity: CGVector = .zero, radius: CGFloat = 12, bounce: CGFloat = 0.62) {
        self.position = position
        self.velocity = velocity
        self.radius = radius
        self.bounce = bounce
    }

    public func isResting(in world: PetWorld) -> Bool {
        !isHeld && position.y - radius <= world.floor + 0.5 && abs(velocity.dx) < 6 && abs(velocity.dy) < 6
    }

    public mutating func step(_ seconds: TimeInterval, in world: PetWorld) {
        guard !isHeld, seconds > 0 else { return }
        let time = CGFloat(min(seconds, 0.05))
        velocity.dy -= PetMotion.gravity * 0.75 * time
        position.x += velocity.dx * time
        position.y += velocity.dy * time
        spin += velocity.dx * time / radius
        if position.x - radius < world.minX - 30 {
            position.x = world.minX - 30 + radius
            velocity.dx = abs(velocity.dx) * 0.8
        } else if position.x + radius > world.maxX + 30 {
            position.x = world.maxX + 30 - radius
            velocity.dx = -abs(velocity.dx) * 0.8
        }
        guard position.y - radius <= world.floor else { return }
        position.y = world.floor + radius
        velocity.dy = abs(velocity.dy) > 90 ? abs(velocity.dy) * bounce : 0
        // Rolling to a stop.
        velocity.dx *= max(0, 1 - 1.5 * time)
        if abs(velocity.dx) < 6 { velocity.dx = 0 }
    }

    public mutating func pickUp() {
        isHeld = true
        velocity = .zero
    }

    public mutating func carry(to point: CGPoint) {
        guard isHeld else { return }
        position = point
    }

    public mutating func letGo(velocity thrown: CGVector) {
        guard isHeld else { return }
        isHeld = false
        velocity = CGVector(dx: min(1100, max(-1100, thrown.dx)), dy: min(1100, max(-1100, thrown.dy)))
    }
}

/// One soap bubble, on its way up.
public struct SoapBubble: Equatable, Sendable {
    public fileprivate(set) var position: CGPoint
    public let radius: CGFloat
    public fileprivate(set) var isPopped = false
    fileprivate let column: CGFloat
    fileprivate let speed: CGFloat
    fileprivate var age: TimeInterval = 0
}

/// A game: moves the toy and tells the pet what to do about it.
public struct PetPlay: Sendable {
    public enum Kind: Sendable, Equatable { case ball, treat, butterfly, bubbles, follow }

    /// Bats before the pet has had enough.
    public static let bats = 5
    static let ballSeconds: TimeInterval = 25
    static let followSeconds: TimeInterval = 15
    static let flutterSeconds: TimeInterval = 11
    /// Bubbles in one go, and how long each lasts if nobody gets it.
    static let soaps = 10
    static let soapSeconds: TimeInterval = 6.5
    /// How far to either side of where the pet stood they are blown.
    public static let soapReach: CGFloat = 170

    public let kind: Kind
    public private(set) var toy: ToyMotion
    public private(set) var isOver = false
    /// How much of a treat is left, 1 down to 0.
    public private(set) var left: CGFloat = 1
    public private(set) var time: TimeInterval = 0
    public private(set) var soap: [SoapBubble] = []

    private var swats = 0
    private var pounces = 0
    private var rest: TimeInterval = 0
    private var ending: TimeInterval?
    private var seed: UInt64
    /// Which way the butterfly is crossing.
    private let way: CGFloat
    public let origin: CGPoint

    public init(_ kind: Kind, beside pet: CGPoint, in world: PetWorld,
                seed: UInt64 = .random(in: .min ... .max)) {
        self.kind = kind
        self.seed = seed
        // Towards whichever side of the pet has more room.
        let way: CGFloat = pet.x > (world.minX + world.maxX) / 2 ? -1 : 1
        self.way = way
        var start = CGPoint(x: pet.x + way * 150, y: world.floor + 210)
        switch kind {
        case .ball: toy = ToyMotion(position: start, velocity: CGVector(dx: way * 60, dy: 0), radius: 13)
        case .treat: toy = ToyMotion(position: CGPoint(x: pet.x + way * 110, y: world.floor + 260), radius: 12, bounce: 0.3)
        case .butterfly:
            start = CGPoint(x: pet.x + way * 90, y: world.floor + 95)
            toy = ToyMotion(position: start, radius: 16)
        case .bubbles:
            // Kept on the screen, however near its edge the pet is.
            let room = max(0, (world.maxX - world.minX) / 2 - Self.soapReach)
            let middle = (world.minX + world.maxX) / 2
            start = CGPoint(x: min(middle + room, max(middle - room, pet.x)), y: world.floor)
            toy = ToyMotion(position: start, radius: 1)
        case .follow: toy = ToyMotion(position: pet, radius: 1)
        }
        origin = start
    }

    /// `pointer` is where the mouse is, for a game of following it.
    public mutating func step(_ seconds: TimeInterval, pet: inout PetMotion, pointer: CGPoint = .zero) {
        guard !isOver, seconds > 0 else { return }
        let elapsed = min(seconds, 0.05)
        time += elapsed
        rest = max(0, rest - elapsed)
        if let end = ending, time >= end {
            isOver = true
            return
        }
        switch kind {
        case .ball: ball(elapsed, &pet)
        case .treat: treat(elapsed, &pet)
        case .butterfly: butterfly(elapsed, &pet)
        case .bubbles: bubbles(elapsed, &pet)
        case .follow: follow(pointer, &pet)
        }
    }

    /// The person has the ball.
    public mutating func grab() {
        guard kind == .ball, !isOver else { return }
        toy.pickUp()
        ending = nil
        swats = 0
        time = 0
    }

    public mutating func carry(to point: CGPoint) { toy.carry(to: point) }
    public mutating func throwIt(_ velocity: CGVector) { toy.letGo(velocity: velocity) }

    private mutating func ball(_ elapsed: TimeInterval, _ pet: inout PetMotion) {
        toy.step(elapsed, in: pet.world)
        if toy.isHeld { return }
        if ending != nil { return }
        if time > Self.ballSeconds { return finish(after: 0) }
        guard pet.isFree, rest == 0 else { return }
        let across = toy.position.x - pet.position.x
        let side: CGFloat = across >= 0 ? 1 : -1
        let height = toy.position.y - pet.ground
        if abs(across) > 34 {
            // Not quite under it: a paw's length short.
            pet.go(to: toy.position.x - side * 26, running: true)
        } else if height < 52 {
            guard swats < Self.bats else {
                pet.perform(.roll)
                return finish(after: 1.8)
            }
            swats += 1
            pet.perform(.bat)
            let away = swats % 4 == 0 ? -side : side
            toy.velocity = CGVector(dx: away * pick(170...330), dy: pick(230...420))
            rest = 0.55
        } else {
            pet.perform(.sit)
        }
    }

    private mutating func treat(_ elapsed: TimeInterval, _ pet: inout PetMotion) {
        toy.step(elapsed, in: pet.world)
        if pet.pose == .eat {
            left = max(0, left - CGFloat(elapsed / 2.3))
            if left == 0 { finish(after: 0.3) }
            return
        }
        guard toy.isResting(in: pet.world), pet.isFree, pet.destination == nil, left > 0 else { return }
        let side: CGFloat = toy.position.x >= pet.position.x ? 1 : -1
        pet.go(to: toy.position.x - side * 27, running: true, then: .eat)
        if time > 12 { finish(after: 0) }
    }

    private mutating func butterfly(_ elapsed: TimeInterval, _ pet: inout PetMotion) {
        let world = pet.world
        if time > Self.flutterSeconds || pounces >= 3 {
            // Up and away.
            toy.position.x += way * 70 * CGFloat(elapsed)
            toy.position.y += 230 * CGFloat(elapsed)
            if ending == nil {
                finish(after: 2.2)
                pet.perform(.sit)
            }
            return
        }
        // Wanders about, always a little ahead.
        let t = CGFloat(time)
        let x = origin.x + way * (26 * t) + 90 * sin(t * 1.3)
        toy.position = CGPoint(x: min(world.maxX, max(world.minX, x)),
                               y: world.floor + 82 + 34 * sin(t * 2.6) + 12 * sin(t * 6.1))
        guard pet.isFree, rest == 0, time > 0.6 else { return }
        let across = toy.position.x - pet.position.x
        if abs(across) < 70, toy.position.y - pet.ground < 105 {
            pounces += 1
            pet.pounce(at: CGPoint(x: toy.position.x, y: pet.ground))
            rest = 1.9
        } else if abs(across) > 40 {
            pet.go(to: toy.position.x, running: abs(across) > 110)
        }
    }

    /// Pops the bubble at `point`, if there is one.
    @discardableResult
    public mutating func pop(at point: CGPoint) -> Bool {
        guard let hit = soap.firstIndex(where: {
            !$0.isPopped && hypot($0.position.x - point.x, $0.position.y - point.y) <= $0.radius + 9
        }) else { return false }
        soap[hit].isPopped = true
        return true
    }

    private mutating func bubbles(_ elapsed: TimeInterval, _ pet: inout PetMotion) {
        if soap.count < Self.soaps, time > 0.25 + 0.85 * Double(soap.count) {
            let x = origin.x + pick(-Self.soapReach + 30...Self.soapReach - 30)
            soap.append(SoapBubble(position: CGPoint(x: x, y: origin.y + 34), radius: pick(12...20), column: x,
                                   speed: pick(26...42)))
        }
        for index in soap.indices where !soap[index].isPopped {
            soap[index].age += elapsed
            let age = soap[index].age
            soap[index].position.y += soap[index].speed * CGFloat(elapsed)
            soap[index].position.x = soap[index].column + 11 * CGFloat(sin(age * 1.9 + Double(index)))
            if age > Self.soapSeconds { soap[index].isPopped = true }
        }
        // Its nose, going up.
        if pet.pose == .fall {
            pop(at: CGPoint(x: pet.position.x, y: pet.position.y + 62))
            pop(at: CGPoint(x: pet.position.x + pet.facing * 14, y: pet.position.y + 40))
        }
        let floating = soap.filter { !$0.isPopped }
        if soap.count == Self.soaps, floating.isEmpty {
            guard ending == nil, pet.isFree else { return }
            pet.perform(.spin)
            return finish(after: 1.4)
        }
        guard ending == nil, pet.isFree, rest == 0 else { return }
        // The nearest one it could reach.
        let within = floating.filter { (50...170).contains($0.position.y - pet.ground) }
        guard let next = within.min(by: { abs($0.position.x - pet.position.x) < abs($1.position.x - pet.position.x) }) else {
            if pet.pose != .sit { pet.perform(.sit) }
            return
        }
        let across = next.position.x - pet.position.x
        if abs(across) > 24 {
            pet.go(to: next.position.x, running: abs(across) > 80)
        } else {
            pet.spring(at: next.position)
            rest = 0.8
        }
    }

    private mutating func follow(_ pointer: CGPoint, _ pet: inout PetMotion) {
        if time > Self.followSeconds {
            pet.perform(.wave)
            return finish(after: 0)
        }
        guard pet.isFree, rest == 0 else { return }
        let across = pointer.x - pet.position.x
        if abs(across) > 44 {
            pet.go(to: pointer.x - (across > 0 ? 30 : -30), running: abs(across) > 150)
        } else if pointer.y - pet.ground > 90 {
            pet.hop()
            rest = 1.2
        } else {
            pet.perform(.sit)
        }
    }

    private mutating func finish(after seconds: TimeInterval) {
        ending = time + seconds
        if seconds == 0 { isOver = true }
    }

    private mutating func pick(_ range: ClosedRange<CGFloat>) -> CGFloat {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return range.lowerBound + (range.upperBound - range.lowerBound) * CGFloat(seed >> 40) / CGFloat(1 << 24)
    }
}
