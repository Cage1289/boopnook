import Foundation
import RimCore

/// Something the pet can be asked to do.
public enum PetCommand: Equatable, Sendable {
    case focus(Int), endFocus, toggleKeepAwake, showClips, stayHome
    case resume(CodingSession), openApp(String), shelve([URL]), dismiss
    case trick(PetTrick), join(URL)
}

/// What the pet says, and what can be chosen in answer.
public struct PetBubble: Equatable, Sendable {
    public struct Choice: Equatable, Sendable, Identifiable {
        public let title: String
        public let symbol: String
        public let command: PetCommand
        public var id: String { title }
        public init(_ title: String, _ symbol: String, _ command: PetCommand) {
            self.title = title
            self.symbol = symbol
            self.command = command
        }
    }
    /// Six or so things of one sort, a tab away from the others.
    public struct Page: Equatable, Sendable {
        public let title: String
        public let tricks: [PetTrick]
        public let choices: [Choice]
        public init(_ title: String, _ tricks: [PetTrick] = [], choices: [Choice] = []) {
            self.title = title
            self.tricks = tricks
            self.choices = choices
        }
    }
    public var text: String
    public var choices: [Choice]
    public var pages: [Page]
    public init(_ text: String, _ choices: [Choice] = [], pages: [Page] = []) {
        self.text = text
        self.choices = choices
        self.pages = pages
    }

    /// Whether it waits for an answer.
    public var asks: Bool { !choices.isEmpty || !pages.isEmpty }
}

/// What else is switched on, so the pet only offers what will work.
public struct PetAbilities: Equatable, Sendable {
    public var hasClipboard: Bool
    public var isKeepingAwake: Bool
    public var canResume: Bool
    public init(hasClipboard: Bool = false, isKeepingAwake: Bool = false, canResume: Bool = false) {
        self.hasClipboard = hasClipboard
        self.isKeepingAwake = isKeepingAwake
        self.canResume = canResume
    }
}

/// The pet on the screen.
@MainActor
public protocol PetSurface: AnyObject {
    /// `menu` is what a click on the pet offers; `choose` hears the answer.
    func connect(menu: @escaping @MainActor () -> PetBubble, choose: @escaping @MainActor (PetCommand) -> Void)
    func roam(_ pet: PetKind)
    /// Off the screen at once.
    func hide()
    /// Back up to the notch, then `arrived`.
    func goHome(then arrived: @escaping @MainActor () -> Void)
    func say(_ bubble: PetBubble)
    /// Starts a game or a trick.
    func play(_ trick: PetTrick)
    func setMusic(_ playing: Bool)
    /// Nobody is at the Mac.
    func setAway(_ away: Bool)
    func close()
}

/// Lets the pet out of the notch to wander, and has it help: it passes on
/// reminders, has a word when a focus session or the battery ends, takes files to
/// the shelf, and keeps the everyday switches a click away. Time spent with it
/// makes a friendship.
public final class PetCompanion: RimModule {
    public static let id = ModuleID("pet")
    public static let title = "Roaming Pet"
    public static let estimatedIdleCost = IdleCost(wakeupsPerSecond: 0.3)
    static let tick: TimeInterval = 30
    static let awayAfter: TimeInterval = 180
    static let lowBattery = 0.2
    /// Left to itself this long, it finds something to play with.
    static let funEvery: TimeInterval = 8 * 60

    private let context: ModuleContext
    private let kind: () -> PetKind
    private let idleSeconds: () -> TimeInterval
    private let abilities: () -> PetAbilities
    private let perform: (PetCommand) -> Void
    private let bond: () -> PetBond
    private let keep: (PetBond) -> Void
    private let now: @MainActor () -> Date
    private let makeSurface: @MainActor () -> PetSurface
    private var surface: PetSurface?
    private var isOut = false
    private var hasGreeted = false
    private var warnedBattery = false
    private var quiet: TimeInterval = 0
    private var whim = 0

    public init(context: ModuleContext, kind: @escaping () -> PetKind,
                idleSeconds: @escaping () -> TimeInterval,
                abilities: @escaping () -> PetAbilities = { PetAbilities() },
                bond: @escaping () -> PetBond = { PetBond() }, keep: @escaping (PetBond) -> Void = { _ in },
                now: @escaping @MainActor () -> Date = { Date() },
                perform: @escaping (PetCommand) -> Void,
                makeSurface: @escaping @MainActor () -> PetSurface) {
        self.context = context
        self.kind = kind
        self.idleSeconds = idleSeconds
        self.abilities = abilities
        self.bond = bond
        self.keep = keep
        self.now = now
        self.perform = perform
        self.makeSurface = makeSurface
    }

    public func start() throws {
        let surface = makeSurface()
        self.surface = surface
        surface.connect(menu: { [weak self] in self?.menu() ?? PetBubble("") },
                        choose: { [weak self] in self?.chose($0) })
        context.subscribe(PrivacyChanged.self) { [weak self] _ in self?.appear() }
        context.subscribe(AppearanceChanged.self) { [weak self] _ in self?.appear() }
        context.subscribe(NowPlayingChanged.self) { [weak self] in
            self?.surface?.setMusic($0.value?.isPlaying == true)
        }
        context.subscribe(FocusFinished.self) { [weak self] _ in
            self?.say(PetBubble("Focus done. I'm proud of us! Stretch?",
                                [.init("5 min break", "figure.walk", .focus(5)),
                                 .init("Again", "timer", .focus(25))]))
            self?.closer(by: 4)
        }
        context.subscribe(TodoFinished.self) { [weak self] in self?.finished(left: $0.left) }
        context.subscribe(NudgeDue.self) { [weak self] in self?.nudge($0) }
        context.subscribe(MeetingSoon.self) { [weak self] in self?.meeting($0.event) }
        context.subscribe(BatteryChanged.self) { [weak self] in self?.batteryChanged($0.battery) }
        context.subscribe(AgentFinished.self) { [weak self] in self?.agentFinished($0.session) }
        _ = context.every(Self.tick) { [weak self] in self?.minute() }
        appear()
    }

    public func stop() {
        surface?.close()
        surface = nil
        setOut(false)
    }

    private func appear() {
        guard let surface else { return }
        let pet = kind()
        // Nothing of the pet's belongs on a shared screen.
        guard !context.store.isScreenShared, pet != .eyes else {
            surface.hide()
            return setOut(false)
        }
        surface.roam(pet)
        surface.setMusic(context.store.nowPlaying?.isPlaying == true)
        setOut(true)
        if !hasGreeted {
            hasGreeted = true
            say(PetBubble("\(pet.sound) I'm \(pet.name)! Click me if you want a hand."))
        }
    }

    private func setOut(_ out: Bool) {
        guard out != isOut else { return }
        isOut = out
        context.bus.publish(PetRoaming(out))
    }

    private func say(_ bubble: PetBubble) {
        guard isOut else { return }
        surface?.say(bubble)
    }

    func menu() -> PetBubble {
        let can = abilities()
        var choices: [PetBubble.Choice] = []
        if context.store.activities.contains(where: { $0.id == FocusTimer.activityID }) {
            choices.append(.init("Stop focus", "stop.fill", .endFocus))
        } else {
            choices.append(.init("Focus 25", "timer", .focus(25)))
        }
        choices.append(can.isKeepingAwake
            ? .init("Let it sleep", "moon.zzz.fill", .toggleKeepAwake)
            : .init("Stay awake", "cup.and.saucer.fill", .toggleKeepAwake))
        if can.hasClipboard { choices.append(.init("Clipboard", "doc.on.clipboard", .showClips)) }
        choices.append(.init("Follow me", "cursorarrow.motionlines", .trick(.follow)))
        choices.append(.init("Climb up", "arrow.up.to.line", .trick(.climb)))
        choices.append(.init("Go home", "house.fill", .stayHome))
        let bond = bond()
        let title = bond.points == 0 ? "What shall we do?"
            : "\(bond.level.title)\(bond.streak > 1 ? ", \(bond.streak) days together" : "")"
        return PetBubble(title, pages: [
            .init("Play", PetTrick.games), .init("Care", PetTrick.care), .init("Tricks", PetTrick.tricks),
            .init("Help", choices: choices),
        ])
    }

    /// Asked for from outside, by a link.
    public func play(_ trick: PetTrick) {
        guard isOut else { return }
        chose(.trick(trick))
    }

    private func chose(_ command: PetCommand) {
        switch command {
        case .dismiss:
            break
        case .trick(let trick):
            quiet = 0
            surface?.play(trick)
            closer(by: PetTrick.care.contains(trick) ? 3 : 1)
        case .stayHome:
            surface?.goHome { [weak self] in
                guard let self else { return }
                setOut(false)
                perform(.stayHome)
            }
        case .shelve(let files):
            perform(command)
            say(PetBubble(files.count == 1 ? "Got it! It's on the shelf."
                          : "Got all \(files.count)! They're on the shelf."))
        default:
            perform(command)
        }
    }

    private func minute() {
        let idle = idleSeconds()
        surface?.setAway(idle >= Self.awayAfter)
        quiet += Self.tick
        // Only while someone is there to see it.
        if quiet >= Self.funEvery, idle < Self.tick, isOut {
            quiet = 0
            surface?.play(PetTrick.whims[whim % PetTrick.whims.count])
            whim += 1
        }
    }

    private func nudge(_ due: NudgeDue) {
        switch due.nudge {
        case .stretch:
            say(PetBubble("We've been at this for \(due.after) minutes. Stretch with me?",
                          [.init("5 min break", "figure.walk", .focus(5)), .init("Later", "clock", .dismiss)]))
        case .water:
            say(PetBubble("Sip of water? I'll have one too.",
                          [.init("Cheers", "drop.fill", .trick(.cocoa)), .init("Later", "clock", .dismiss)]))
        case .eyes:
            say(PetBubble("Rest your eyes with me. Look at something far away for 20 seconds."))
        }
    }

    private func finished(left: Int) {
        guard isOut else { return }
        if left == 0 {
            surface?.play(.dance)
            say(PetBubble("Everything's done! You're amazing."))
        } else {
            say(PetBubble(left == 1 ? "Nice one! Just one more to go." : "Nice one! \(left) to go."))
        }
        closer(by: 2)
    }

    private func meeting(_ event: CalendarEvent) {
        say(PetBubble("\(event.title.prefix(60)) is about to start!",
                      event.call.map { [.init("Join", "video.fill", .join($0))] } ?? []))
    }

    /// Time spent together adds up.
    private func closer(by points: Int) {
        guard isOut else { return }
        var bond = bond()
        let reached = bond.grow(by: points, on: now())
        keep(bond)
        if let reached { say(PetBubble("\(kind().sound) We're \(reached.title.lowercased()) now!")) }
    }

    private func batteryChanged(_ battery: BatteryState?) {
        guard let battery else { return }
        if battery.onPower {
            warnedBattery = false
        } else if battery.level <= Self.lowBattery, !warnedBattery, isOut {
            warnedBattery = true
            say(PetBubble("Only \(Int((battery.level * 100).rounded()))% left. I'm getting sleepy, plug us in?"))
        }
    }

    private func agentFinished(_ session: CodingSession) {
        var choices: [PetBubble.Choice] = []
        if session.canResume, abilities().canResume {
            choices.append(.init("Resume", "terminal.fill", .resume(session)))
        }
        choices.append(.init("Open Claude", "arrow.up.forward.app",
                             .openApp("com.anthropic.claudefordesktop")))
        say(PetBubble("Claude finished in \(session.project)!", choices))
    }
}
