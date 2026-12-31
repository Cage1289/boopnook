import CoreGraphics
import Foundation

/// What the pet is doing with its body.
public enum PetPose: String, CaseIterable, Sendable {
    case sit, walk, run, sleep, wave, held, fall, land
    /// Little things it does by itself.
    case groom, stretch, yawn, scratch, dance, roll
    /// Things it does to toys.
    case pounce, bat, eat
    /// Tricks it is asked for.
    case spin, flip, highFive, sing, special
    /// Things that come with something: a tub, a brush, a mug, a heart, a
    /// cushion, a cardboard box and a skateboard.
    case bathe, shake, brush, sip, cuddle, nap, box, skate
    /// Hide and seek: out of sight, and looking over the edge.
    case hidden, peek

    /// How long a trick takes. The others last until something changes.
    public var seconds: TimeInterval? {
        switch self {
        case .wave: return 1.8
        case .groom: return 3.2
        case .stretch: return 1.9
        case .yawn: return 1.7
        case .scratch: return 1.6
        case .dance: return 4.2
        case .roll: return 0.9
        case .pounce: return 0.75
        case .bat: return 0.45
        case .eat: return 2.6
        case .land: return 0.2
        case .spin: return 1.4
        case .highFive: return 7
        case .sing: return 3.8
        case .special: return 3.8
        case .bathe: return 5.4
        case .shake: return 1.2
        case .brush: return 3.8
        case .sip: return 4.8
        case .cuddle: return 3.6
        case .box: return 7.6
        case .hidden: return 1.3
        case .peek: return 3.4
        default: return nil
        }
    }
}

/// Where the pet may go. The floor is the top of the Dock.
public struct PetWorld: Equatable, Sendable {
    public var minX: CGFloat
    public var maxX: CGFloat
    public var floor: CGFloat
    /// Under the notch: where it comes out and goes back in.
    public var home: CGPoint

    public init(minX: CGFloat, maxX: CGFloat, floor: CGFloat, home: CGPoint) {
        self.minX = minX
        self.maxX = max(minX, maxX)
        self.floor = floor
        self.home = home
    }
}

/// The top edge of a window, somewhere to sit.
public struct PetPerch: Equatable, Sendable {
    /// Which window.
    public var id: UInt32
    public var minX: CGFloat
    public var maxX: CGFloat
    public var y: CGFloat

    public init(id: UInt32, minX: CGFloat, maxX: CGFloat, y: CGFloat) {
        self.id = id
        self.minX = minX
        self.maxX = max(minX, maxX)
        self.y = y
    }
}

/// How the pet moves and what it does next. It has no window and no clock: it is
/// stepped while it moves, and asked to decide when a pause is over.
public struct PetMotion: Sendable {
    public static let gravity: CGFloat = 1800
    public static let walkSpeed: CGFloat = 46
    public static let runSpeed: CGFloat = 170
    public static let skateSpeed: CGFloat = 250
    /// Places it hides in before it gives itself up.
    static let hidingPlaces = 4
    static let returnSeconds: TimeInterval = 0.6
    /// A landing harder than this bounces.
    static let bounceSpeed: CGFloat = 520

    public private(set) var world: PetWorld
    /// The pet's feet, in screen coordinates with y upwards.
    public private(set) var position: CGPoint
    public private(set) var pose = PetPose.sit
    /// 1 to the right, -1 to the left.
    public private(set) var facing: CGFloat = 1
    public private(set) var isHome = true
    /// The window it is sitting on, if any.
    public private(set) var perch: PetPerch?
    /// Seconds until the pet thinks of something else. Nil while it moves or waits.
    public private(set) var pause: TimeInterval?

    private var velocity = CGVector.zero
    private var goal: CGFloat = 0
    /// What it does when it gets where it is going, or after what it is doing.
    private var next: PetPose?
    private var target: PetPerch?
    private var leapAt = CGPoint.zero
    private var returningFrom: CGPoint?
    private var returningFor: TimeInterval = 0
    private var isAttending = false
    private var hidingLeft = 0
    private var seed: UInt64

    public init(world: PetWorld, seed: UInt64 = .random(in: .min ... .max)) {
        self.world = world
        self.seed = seed
        position = world.home
    }

    /// What it is standing on.
    public var ground: CGFloat { perch?.y ?? world.floor }
    private var leftEdge: CGFloat { perch?.minX ?? world.minX }
    private var rightEdge: CGFloat { perch?.maxX ?? world.maxX }

    public var speed: CGFloat {
        switch pose {
        case .run: return Self.runSpeed
        case .skate: return Self.skateSpeed
        default: return Self.walkSpeed
        }
    }

    /// Where a walk, a run or a ride is heading.
    public var destination: CGFloat? {
        !isHome && returningFrom == nil && [.walk, .run, .skate].contains(pose) ? goal : nil
    }

    private var isInTheAir: Bool { pose == .fall || pose == .flip }

    /// Ready to be told to do something: on its feet and not being handled.
    public var isFree: Bool {
        !isHome && !isAttending && returningFrom == nil
            && ![.held, .fall, .flip, .land, .pounce, .bat, .eat, .roll, .spin, .hidden, .peek].contains(pose)
    }

    /// Brings a walk up to date after `seconds` in which it was not stepped.
    public mutating func walked(_ seconds: TimeInterval) {
        var left = seconds
        while left > 0, destination != nil {
            step(min(left, 0.05))
            left -= 0.05
        }
    }

    /// Only a moving pet costs a frame.
    public var needsFrames: Bool { !isHome && (returningFrom != nil || destination != nil || isInTheAir) }

    // MARK: coming and going

    public mutating func comeOut() {
        guard isHome else { return }
        isHome = false
        returningFrom = nil
        isAttending = false
        perch = nil
        target = nil
        next = nil
        position = world.home
        velocity = CGVector(dx: pick(-90...90), dy: 0)
        facing = velocity.dx < 0 ? -1 : 1
        pose = .fall
        pause = nil
    }

    public mutating func goHome() {
        guard !isHome, returningFrom == nil else { return }
        perch = nil
        target = nil
        next = nil
        returningFrom = position
        returningFor = 0
        facing = world.home.x < position.x ? -1 : 1
        pose = .fall
        pause = nil
    }

    // MARK: movement

    public mutating func step(_ seconds: TimeInterval) {
        guard !isHome, seconds > 0 else { return }
        // A stalled frame must not throw the pet across the screen.
        let time = CGFloat(min(seconds, 0.05))
        if let start = returningFrom {
            returningFor += Double(time)
            let part = CGFloat(min(1, returningFor / Self.returnSeconds))
            let eased = part * part * (3 - 2 * part)
            position = CGPoint(x: start.x + (world.home.x - start.x) * eased,
                               y: start.y + (world.home.y - start.y) * eased + 70 * sin(.pi * part))
            if part >= 1 {
                returningFrom = nil
                isHome = true
                pose = .sit
            }
            return
        }
        switch pose {
        case .walk, .run, .skate:
            let move = speed * time
            guard abs(goal - position.x) <= move else {
                position.x += facing * move
                return
            }
            position.x = goal
            if let trick = next {
                next = nil
                begin(trick)
            } else {
                settle()
            }
        case .fall, .flip:
            velocity.dy -= Self.gravity * time
            let before = position.y
            position.x += velocity.dx * time
            position.y += velocity.dy * time
            if position.x < world.minX {
                position.x = world.minX
                velocity.dx = abs(velocity.dx) * 0.5
                facing = 1
            } else if position.x > world.maxX {
                position.x = world.maxX
                velocity.dx = -abs(velocity.dx) * 0.5
                facing = -1
            }
            // Coming down onto the window it jumped for.
            if let sill = target, velocity.dy < 0, before >= sill.y, position.y <= sill.y,
               position.x >= sill.minX, position.x <= sill.maxX {
                perch = sill
                target = nil
                touchDown()
                return
            }
            guard position.y <= world.floor else { return }
            position.y = world.floor
            target = nil
            if velocity.dy < -Self.bounceSpeed {
                velocity = CGVector(dx: velocity.dx * 0.6, dy: -velocity.dy * 0.26)
            } else {
                touchDown()
            }
        default:
            break
        }
    }

    private mutating func touchDown() {
        position.y = ground
        velocity = .zero
        pose = .land
        pause = PetPose.land.seconds
    }

    // MARK: choosing

    /// Something new to do, once a pause is over. `isUserAway` sends it to sleep.
    public mutating func decide(isUserAway: Bool = false) {
        guard !isHome, returningFrom == nil, pose != .held, !isInTheAir else { return }
        // The wiggle is over: jump.
        if pose == .pounce { return jump(to: leapAt) }
        if pose == .hidden, !isUserAway { return peek() }
        if pose == .peek, !isUserAway { return hidingLeft > 0 ? begin(.hidden) : comeOutOfHiding() }
        if isAttending {
            pose = .sit
            pause = nil
            return
        }
        if isUserAway {
            pose = .sleep
            pause = 40
            return
        }
        if let trick = next, destination == nil {
            next = nil
            return begin(trick)
        }
        // Anything else ends in a sit, so it never does two tricks in a row.
        if pose != .sit { return settle() }
        if perch != nil { return decidePerched() }
        switch pick(0...1) {
        case ..<0.24: walk(to: anywhere())
        case ..<0.30: go(to: anywhere(), running: true)
        case ..<0.38: begin(.groom)
        case ..<0.44: begin(.stretch)
        case ..<0.49: begin(.scratch)
        case ..<0.55: begin(.wave)
        case ..<0.60: begin(.roll)
        case ..<0.65: begin(.dance)
        case ..<0.70: hop()
        case ..<0.74: begin(.spin)
        case ..<0.77: flip()
        case ..<0.81: begin(.sing)
        case ..<0.86: begin(.special)
        case ..<0.92:
            begin(.yawn)
            next = .sleep
        case ..<0.96: begin(.sleep)
        default:
            facing = -facing
            settle()
        }
    }

    private mutating func decidePerched() {
        switch pick(0...1) {
        case ..<0.32: walk(to: anywhere())
        case ..<0.46: begin(.groom)
        case ..<0.51: begin(.wave)
        case ..<0.57: begin(.special)
        case ..<0.62: begin(.yawn)
        case ..<0.70: begin(.sleep)
        case ..<0.86: hopDown()
        default:
            facing = -facing
            settle()
        }
    }

    private mutating func anywhere() -> CGFloat { CGFloat(pick(Double(leftEdge)...Double(rightEdge))) }

    private mutating func settle() {
        pose = .sit
        pause = isAttending ? nil : pick(2.5...7)
    }

    private mutating func begin(_ trick: PetPose) {
        pose = trick
        pause = trick == .sleep ? pick(14...40) : trick == .nap ? pick(40...70) : trick.seconds ?? pick(2.5...7)
    }

    /// Does a trick where it stands, and then perhaps another.
    public mutating func perform(_ trick: PetPose, then after: PetPose? = nil) {
        guard isFree, trick.seconds != nil || [.sleep, .nap, .sit].contains(trick) else { return }
        next = after
        if trick == .sit { return settle() }
        begin(trick)
    }

    /// Somebody met its paw.
    public mutating func clap() {
        guard pose == .highFive else { return }
        next = nil
        begin(.spin)
    }

    /// Drops whatever trick is under way, to take up something asked for.
    public mutating func interrupt() {
        guard !isHome, returningFrom == nil, ![.held, .fall, .flip, .land].contains(pose),
              pose.seconds != nil || pose == .nap || pose == .sleep else { return }
        next = nil
        settle()
    }

    // MARK: going places

    public mutating func walk(to x: CGFloat) { go(to: x, running: false) }

    /// Walks or runs to `x`, and does `trick` on arriving. Calling again while on
    /// the way changes where it is heading.
    public mutating func go(to x: CGFloat, running: Bool, then trick: PetPose? = nil) {
        head(for: x, as: running ? .run : .walk, then: trick)
    }

    /// Rides a skateboard to whichever end is further, and twirls.
    public mutating func skate() {
        head(for: position.x > (leftEdge + rightEdge) / 2 ? leftEdge : rightEdge, as: .skate, then: .spin)
    }

    private mutating func head(for x: CGFloat, as way: PetPose, then trick: PetPose?) {
        guard isFree || destination != nil else { return }
        goal = min(rightEdge, max(leftEdge, x))
        guard abs(goal - position.x) > 6 else {
            next = nil
            if let trick { return begin(trick) }
            return settle()
        }
        facing = goal > position.x ? 1 : -1
        pose = way
        pause = nil
        next = trick
    }

    /// A small jump on the spot, or a little way ahead.
    public mutating func hop() {
        guard isFree else { return }
        jump(to: CGPoint(x: position.x + facing * 40, y: ground), height: 44)
    }

    /// Head over heels, back to where it stood.
    public mutating func flip() {
        guard isFree else { return }
        let sill = perch
        jump(to: CGPoint(x: position.x, y: ground), height: Self.flipHeight)
        target = sill
        pose = .flip
    }

    static let flipHeight: CGFloat = 74
    /// How long it is off the ground.
    public static let flipSeconds: TimeInterval = 2 * Double((2 * flipHeight / gravity).squareRoot())

    /// Straight up, to touch something with its nose.
    public mutating func spring(at point: CGPoint) {
        guard isFree else { return }
        jump(to: CGPoint(x: point.x, y: ground), height: min(130, max(24, point.y - ground - 56)))
    }

    /// Goes out of sight and looks out from one place after another until it is
    /// found, or has had enough of waiting.
    public mutating func hide() {
        guard isFree else { return }
        hidingLeft = Self.hidingPlaces
        guard perch != nil else { return begin(.hidden) }
        hopDown()
        next = .hidden
    }

    private mutating func peek() {
        hidingLeft -= 1
        // Never where it was just seen.
        let was = position.x, room = world.maxX - world.minX
        position.x = CGFloat(pick(Double(world.minX)...Double(world.maxX)))
        if abs(position.x - was) < 160, room > 400 { position.x = was + (was > world.minX + room / 2 ? -1 : 1) * CGFloat(pick(170...200)) }
        facing = position.x > world.minX + room / 2 ? -1 : 1
        begin(.peek)
    }

    /// Found, or tired of waiting: up over the edge.
    public mutating func comeOutOfHiding() {
        guard pose == .peek else { return }
        hidingLeft = 0
        pose = .sit
        jump(to: CGPoint(x: position.x, y: ground), height: 60)
        next = .dance
    }

    /// Wiggles, then springs at a point.
    public mutating func pounce(at point: CGPoint) {
        guard isFree else { return }
        leapAt = point
        if abs(point.x - position.x) > 1 { facing = point.x > position.x ? 1 : -1 }
        begin(.pounce)
    }

    private mutating func jump(to point: CGPoint, height: CGFloat = 36) {
        // High enough to clear the point, then down onto it.
        let rise = max(0, point.y - position.y) + height
        let up = (2 * Self.gravity * rise).squareRoot()
        let down = (2 * Self.gravity * max(1, position.y + rise - point.y)).squareRoot()
        let flight = (up + down) / Self.gravity
        velocity = CGVector(dx: min(700, max(-700, (point.x - position.x) / flight)), dy: up)
        if abs(velocity.dx) > 1 { facing = velocity.dx > 0 ? 1 : -1 }
        perch = nil
        pose = .fall
        pause = nil
        next = nil
    }

    /// Jumps up onto a window's top edge.
    public mutating func leap(onto sill: PetPerch) {
        guard isFree, perch == nil else { return }
        let x = min(sill.maxX, max(sill.minX, position.x + facing * 60))
        jump(to: CGPoint(x: x, y: sill.y))
        target = sill
    }

    public mutating func hopDown() {
        guard perch != nil, isFree else { return }
        let way: CGFloat = position.x > (world.minX + world.maxX) / 2 ? -1 : 1
        perch = nil
        jump(to: CGPoint(x: position.x + way * 90, y: world.floor), height: 26)
    }

    /// The window it is on moved, or (nil) is gone.
    public mutating func perchChanged(to new: PetPerch?) {
        guard let old = perch, returningFrom == nil, pose != .held else { return }
        guard let new else {
            perch = nil
            velocity = .zero
            pose = .fall
            pause = nil
            next = nil
            return
        }
        perch = new
        // It rides along.
        position.x = min(new.maxX, max(new.minX, position.x + new.minX - old.minX))
        position.y = new.y
        if destination != nil { goal = min(new.maxX, max(new.minX, goal + new.minX - old.minX)) }
    }

    // MARK: being handled

    public mutating func pickUp() {
        guard !isHome else { return }
        returningFrom = nil
        perch = nil
        target = nil
        next = nil
        pose = .held
        pause = nil
    }

    public mutating func carry(to point: CGPoint) {
        guard pose == .held else { return }
        if abs(point.x - position.x) > 1 { facing = point.x > position.x ? 1 : -1 }
        position = point
    }

    public mutating func letGo(velocity thrown: CGVector) {
        guard pose == .held else { return }
        func limit(_ value: CGFloat) -> CGFloat { min(900, max(-900, value)) }
        velocity = CGVector(dx: limit(thrown.dx), dy: limit(thrown.dy))
        position.x = min(world.maxX, max(world.minX, position.x))
        position.y = max(world.floor, position.y)
        pose = .fall
    }

    /// Stop and face the person, while there is something to say.
    public mutating func attend() {
        isAttending = true
        next = nil
        guard ![.held, .fall, .flip, .land].contains(pose), returningFrom == nil else { return }
        pose = .sit
        pause = nil
    }

    public mutating func relax() {
        guard isAttending else { return }
        isAttending = false
        if !isHome, pose == .sit { pause = pick(2...5) }
    }

    /// The screen or the Dock changed.
    public mutating func move(to new: PetWorld) {
        world = new
        if isHome {
            position = new.home
            return
        }
        position.x = min(new.maxX, max(new.minX, position.x))
        switch pose {
        case .held: break
        case .fall, .flip: position.y = max(new.floor, position.y)
        default: position.y = ground
        }
        goal = min(rightEdge, max(leftEdge, goal))
    }

    // MARK: chance

    /// SplitMix64, so a test can repeat a pet's day.
    private mutating func pick(_ range: ClosedRange<Double>) -> Double {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var value = seed
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return range.lowerBound + (range.upperBound - range.lowerBound) * (Double(value >> 11) / 0x1p53)
    }
}
