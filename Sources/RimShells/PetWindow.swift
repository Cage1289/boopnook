// The pet on the screen: a small window for the pet, one for what it says and
// one for a toy. They move only while something does; a sitting pet is left to
// Core Animation and costs the app nothing.
import AppKit
import QuartzCore
import SwiftUI
import RimCore
import RimModules

extension PetTrick {
    var symbol: String {
        switch self {
        case .ball: return "tennisball.fill"
        case .butterfly: return "sparkles"
        case .bubbles: return "bubbles.and.sparkles.fill"
        case .box: return "shippingbox.fill"
        case .hide: return "eyes"
        case .skate: return "skateboard.fill"
        case .treat: return "fork.knife"
        case .cocoa: return "mug.fill"
        case .bath: return "bathtub.fill"
        case .brush: return "comb.fill"
        case .cuddle: return "heart.fill"
        case .nap: return "moon.zzz.fill"
        case .dance: return "music.note"
        case .spin: return "arrow.triangle.2.circlepath"
        case .flip: return "arrow.counterclockwise"
        case .highFive: return "hand.raised.fill"
        case .sing: return "music.mic"
        case .special: return "star.fill"
        case .climb: return "arrow.up.to.line"
        case .follow: return "cursorarrow.motionlines"
        }
    }

    /// One of six, so that no two on a page are the same.
    var colour: Color {
        let colours = [Color(red: 1, green: 0.45, blue: 0.43), Color(red: 1, green: 0.62, blue: 0.22),
                       Color(red: 0.28, green: 0.66, blue: 0.95), Color(red: 0.3, green: 0.74, blue: 0.55),
                       Color(red: 0.98, green: 0.46, blue: 0.68), Color(red: 0.58, green: 0.48, blue: 0.98)]
        for page in [Self.games, Self.care, Self.tricks] {
            if let place = page.firstIndex(of: self) { return colours[place % colours.count] }
        }
        return colours[2]
    }
}

struct PetBubbleView: View {
    static let width: CGFloat = 244
    /// Two rows of round buttons, or three of long ones, so that a tab does not
    /// move from under the pointer that chose it.
    private static let pageHeight: CGFloat = 112

    let bubble: PetBubble
    let accent: AccentTheme
    var pet = PetKind.cat
    /// Where the tail points, from the middle.
    var tail: CGFloat = 0
    /// The page it opens at, and who hears of another being turned to.
    var opened = 0
    var turned: (Int) -> Void = { _ in }
    var choose: (PetCommand) -> Void = { _ in }
    @State private var page: Int?

    /// The theme's paper if it is light, cream if it is not.
    private var paper: Color { accent.look.isLight ? accent.look.paper[0] : Color(red: 1, green: 0.98, blue: 0.96) }
    private var ink: Color { accent.look.isLight ? accent.look.ink : PetCoat.ink }
    private var shown: Int { min(page ?? opened, bubble.pages.count - 1) }

    var body: some View {
        VStack(spacing: 9) {
            Text(bubble.text)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !bubble.pages.isEmpty {
                tabs
                leaf(bubble.pages[shown])
                    .frame(height: Self.pageHeight)
                    .id(shown)
                    .transition(.opacity)
            }
            rows(bubble.choices, highlightsFirst: true)
        }
        .padding(12)
        .frame(width: Self.width)
        .foregroundStyle(ink)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(paper))
        .background(alignment: .bottom) {
            Rectangle().fill(paper).frame(width: 12, height: 12).rotationEffect(.degrees(45))
                .offset(x: max(-90, min(90, tail)), y: 5)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.26), radius: 8, y: 3)
        .padding(12)
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(Array(bubble.pages.enumerated()), id: \.offset) { index, page in
                let isShown = index == shown
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { self.page = index }
                    turned(index)
                } label: {
                    Text(page.title)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .frame(maxWidth: .infinity, minHeight: 22)
                        .background(Capsule().fill(isShown ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(.clear)))
                        .foregroundStyle(isShown ? accent.onAccent : ink.opacity(0.65))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isShown ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(ink.opacity(0.07)))
    }

    @ViewBuilder private func leaf(_ page: PetBubble.Page) -> some View {
        if page.tricks.isEmpty {
            VStack(spacing: 6) { rows(page.choices, highlightsFirst: true) }
        } else {
            VStack(spacing: 8) {
                ForEach(Array(stride(from: 0, to: page.tricks.count, by: 3)), id: \.self) { start in
                    HStack(spacing: 0) {
                        ForEach(page.tricks[start..<min(start + 3, page.tricks.count)], id: \.self) { trick in
                            game(trick).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    private func rows(_ choices: [PetBubble.Choice], highlightsFirst: Bool) -> some View {
        ForEach(Array(stride(from: 0, to: choices.count, by: 2)), id: \.self) { start in
            HStack(spacing: 6) {
                ForEach(choices[start..<min(start + 2, choices.count)]) { choice in
                    button(choice, isFirst: highlightsFirst && choice == choices.first)
                }
            }
        }
    }

    private func game(_ trick: PetTrick) -> some View {
        Button { choose(.trick(trick)) } label: {
            VStack(spacing: 3) {
                Image(systemName: trick.symbol)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(trick.colour.gradient))
                Text(trick.title(for: pet)).font(.system(size: 10, weight: .bold, design: .rounded)).lineLimit(1)
                    .minimumScaleFactor(0.8).opacity(0.75)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishButtonStyle())
    }

    private func button(_ choice: PetBubble.Choice, isFirst: Bool) -> some View {
        Button { choose(choice.command) } label: {
            Label(choice.title, systemImage: choice.symbol)
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Capsule().fill(isFirst ? AnyShapeStyle(accent.gradient)
                                           : AnyShapeStyle(ink.opacity(0.08))))
                .foregroundStyle(isFirst ? accent.onAccent : ink)
                .contentShape(Capsule())
        }
        .buttonStyle(SquishButtonStyle())
    }
}

final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// It comes out from under the menu bar, where windows are not usually let.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    convenience init() {
        self.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                  defer: false)
        // Over the Dock it stands on, under the island it goes home to.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        sharingType = .none
    }
}

/// Takes the pet's mouse events itself, so it can be picked up and thrown.
final class PetHandle: NSView {
    var pressed: (NSPoint) -> Void = { _ in }
    var dragged: (NSPoint) -> Void = { _ in }
    var released: () -> Void = {}
    var hovering: (Bool) -> Void = { _ in }
    var dropped: ([URL]) -> Bool = { _ in false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressed(NSEvent.mouseLocation) }
    override func mouseDragged(with event: NSEvent) { dragged(NSEvent.mouseLocation) }
    override func mouseUp(with event: NSEvent) { released() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        hovering(true)
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { hovering(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropped(Self.files(on: sender.draggingPasteboard))
    }

    static func files(on pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}

private final class BubbleHost: NSHostingView<PetBubbleView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Says when a walk has run its course, to the frame.
private final class Arrival: NSObject, CAAnimationDelegate, @unchecked Sendable {
    private let done: @MainActor @Sendable () -> Void
    init(_ done: @escaping @MainActor @Sendable () -> Void) { self.done = done }
    func animationDidStop(_ animation: CAAnimation, finished: Bool) {
        guard finished else { return }
        DispatchQueue.main.async { [done] in MainActor.assumeIsolated { done() } }
    }
}

/// Owned by the Roaming Pet module and released with it.
@MainActor
public final class PetWindow: NSObject, PetSurface {
    static let size = PetRig.canvas
    static let footInset = PetRig.canvas.height - PetRig.ground
    /// How often a window being sat on is looked at.
    private static let sillSeconds: TimeInterval = 0.4
    /// How often a sitting pet takes a fancy to the window above.
    private static let climbChance = 0.16

    private struct Grip {
        var offset: CGSize
        var start: CGPoint
        var last: CGPoint
        var time: TimeInterval
        var velocity = CGVector.zero
        var isCarried = false

        /// Follows the hand, keeping its speed for a throw.
        mutating func moved(to point: CGPoint) {
            let now = CACurrentMediaTime()
            guard now - time > 0.004 else { return }
            let seconds = CGFloat(now - time)
            velocity = CGVector(dx: (point.x - last.x) / seconds, dy: (point.y - last.y) / seconds)
            last = point
            time = now
        }

        /// Nothing, if the hand had stopped before letting go.
        var thrown: CGVector { CACurrentMediaTime() - time > 0.12 ? .zero : velocity }
    }

    private struct Walk {
        var from: CGFloat
        var speed: CGFloat
        var began: CFTimeInterval
        var seconds: TimeInterval
    }

    private let displays: ScreenProviding
    private let scheduler: Scheduling
    private let accent: () -> AccentTheme
    private let outfit: () -> Outfit
    private let rig = PetRig(pet: .cat)
    private var motion = PetMotion(world: PetWorld(minX: 0, maxX: 800, floor: 0, home: CGPoint(x: 400, y: 500)))
    private let panel = PetPanel()
    private let speech = PetPanel()
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval?
    /// A walk under way: the window stands still and Core Animation slides the pet.
    private var walk: Walk?
    private var planned: Lease?
    private var fidgeting: Lease?
    private var plannedPose: PetPose?
    private var hush: Lease?
    private var putDown: Lease?
    private var sill: Lease?
    private var game: PetPlay?
    private var toy: ToyWindow?
    private var toyGrip: Grip?
    private var soap: SoapWindow?
    /// The page of its menu last looked at.
    private var page = 0
    private var menu: (@MainActor () -> PetBubble)?
    private var choose: (@MainActor (PetCommand) -> Void)?
    private var arrived: (@MainActor () -> Void)?
    private var bubble: PetBubble?
    private var isAway = false
    private var isOut = false
    private var grip: Grip?
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    #if RIM_DEBUG_HOOKS
    var window: NSWindow { panel }
    var bubbleWindow: NSWindow { speech }
    var toyWindow: NSWindow? { toy?.window }
    var position: CGPoint { seen }
    var pose: PetPose { motion.pose }
    var perch: PetPerch? { motion.perch }
    var toyPosition: CGPoint? { game?.toy.position }
    var soapWindow: NSWindow? { soap?.window }
    /// A bubble that is still up, half way there or more.
    var soapNow: CGPoint? { game?.soap.first { !$0.isPopped }?.position }
    var soapPopped: Int { game?.soap.filter(\.isPopped).count ?? 0 }
    var isMenuOpen: Bool { bubble?.pages.isEmpty == false }
    var isPlaying: Bool { game != nil }
    var onFrame: ((CFTimeInterval) -> Void)?
    var onPress: ((CGPoint) -> Void)?
    /// Takes no notions of its own, so it can be measured.
    var staysPut = false
    /// Keeps to the floor, whatever windows are open.
    var neverClimbs = false
    var drawing: PetRig { rig }
    /// Stands in for the mouse, for the check.
    var pointer: NSPoint?

    func stroll(to x: CGFloat) {
        endWalk()
        motion.relax()
        motion.interrupt()
        motion.walk(to: x)
        run()
    }

    func act(_ trick: PetPose) {
        endWalk()
        endGame()
        motion.relax()
        motion.perform(trick)
        run()
    }

    func climb(onto perch: PetPerch) {
        endWalk()
        motion.relax()
        motion.leap(onto: perch)
        run()
    }
    #endif

    public init(displays: ScreenProviding, scheduler: Scheduling, accent: @escaping () -> AccentTheme,
                outfit: @escaping () -> Outfit = { .none }) {
        self.outfit = outfit
        self.displays = displays
        self.scheduler = scheduler
        self.accent = accent
        super.init()
        let handle = PetHandle(frame: NSRect(origin: .zero, size: Self.size))
        rig.frame = handle.bounds
        handle.addSubview(rig)
        handle.pressed = { [weak self] in self?.pressed(at: $0) }
        handle.dragged = { [weak self] in self?.dragged(to: $0) }
        handle.released = { [weak self] in self?.released() }
        handle.hovering = { [weak self] in self?.rig.isExcited = $0 }
        handle.dropped = { [weak self] in self?.dropped($0) ?? false }
        panel.setContentSize(Self.size)
        panel.contentView = handle
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
    }

    // MARK: PetSurface

    public func connect(menu: @escaping @MainActor () -> PetBubble,
                        choose: @escaping @MainActor (PetCommand) -> Void) {
        self.menu = menu
        self.choose = choose
    }

    public func roam(_ pet: PetKind) {
        rig.dress = PetDress(outfit: outfit(), tint: accent())
        rig.become(pet)
        if rig.headphones != nil { rig.headphones = NSColor(accent().lead) }
        guard !isOut else { return }
        isOut = true
        measure()
        motion.comeOut()
        apply()
        panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        watchPointer()
        run()
    }

    public func hide() {
        guard isOut else { return }
        endWalk()
        endGame()
        isOut = false
        arrived = nil
        grip = nil
        stopFrames()
        planned?.cancel()
        planned = nil
        fidgeting?.cancel()
        fidgeting = nil
        sill?.cancel()
        sill = nil
        putDown?.cancel()
        rig.isCarrying = false
        rig.isExcited = false
        shut()
        panel.orderOut(nil)
        motion = PetMotion(world: motion.world)
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
    }

    public func goHome(then done: @escaping @MainActor () -> Void) {
        guard isOut else { return done() }
        endWalk()
        endGame()
        arrived = done
        grip = nil
        shut()
        motion.goHome()
        run()
    }

    public func say(_ bubble: PetBubble) {
        guard isOut, grip == nil, arrived == nil else { return }
        endWalk()
        motion.attend()
        self.bubble = bubble
        present()
        linger()
        run()
    }

    /// Goes away by itself, later if it has asked something.
    private func linger() {
        guard let bubble else { return }
        hush?.cancel()
        hush = scheduler.after(bubble.asks ? 14 : 5) { [weak self] in self?.shut() }
    }

    public func play(_ trick: PetTrick) {
        guard isOut, grip == nil, arrived == nil else { return }
        endWalk()
        shut()
        endGame()
        motion.relax()
        // Whatever it was amusing itself with can wait.
        motion.interrupt()
        switch trick {
        case .ball: start(.ball)
        case .treat: start(.treat)
        case .butterfly: start(.butterfly)
        case .bubbles: start(.bubbles)
        case .follow: start(.follow)
        case .hide: motion.hide()
        case .skate: motion.skate()
        case .flip: motion.flip()
        case .bath: motion.perform(.bathe, then: .shake)
        case .cocoa: motion.perform(.sip)
        case .brush: motion.perform(.brush)
        case .box: motion.perform(.box)
        case .cuddle: motion.perform(.cuddle)
        case .nap: motion.perform(.nap)
        case .dance: motion.perform(.dance)
        case .spin: motion.perform(.spin)
        case .highFive: motion.perform(.highFive)
        case .sing: motion.perform(.sing)
        case .special: motion.perform(.special)
        case .climb:
            if motion.perch != nil {
                motion.hopDown()
            } else if let sill = WindowSills.best(in: motion.world) {
                motion.perform(.sit)
                motion.leap(onto: sill)
            } else {
                return say(PetBubble("I can't find a window I can reach."))
            }
        }
        run()
    }

    public func setMusic(_ playing: Bool) {
        rig.headphones = playing ? NSColor(accent().lead) : nil
    }

    public func setAway(_ away: Bool) {
        guard away != isAway else { return }
        isAway = away
        if !away { rig.freeze(false) }
        guard isOut, grip == nil, bubble == nil, game == nil, walk == nil, !motion.needsFrames else { return }
        motion.decide(isUserAway: away)
        planned?.cancel()
        planned = nil
        run()
    }

    public func close() {
        hide()
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        panel.contentView = nil
        speech.contentView = nil
        panel.close()
        speech.close()
    }

    // MARK: moving

    /// Puts the window where the pet is, and arranges what happens next.
    private func run() {
        guard isOut else { return }
        // Mid-walk there is nothing to place: the pet is where the animation has it.
        guard walk == nil else { return }
        apply()
        if motion.isHome {
            let done = arrived
            hide()
            done?()
            return
        }
        plan()
        fidget()
        aim()
        watchSill()
        // Asleep with nobody there: nothing needs to move.
        rig.freeze(isAway && motion.pose == .sleep)
        // A game moves everything frame by frame.
        if game != nil, grip == nil { return startFrames() }
        if motion.destination != nil, grip == nil {
            stopFrames()
            return startWalk()
        }
        if motion.needsFrames { return startFrames() }
        stopFrames()
    }

    /// Keeps a sitting pet looking alive, a moment at a time.
    private func fidget() {
        guard motion.pose == .sit, !isAway else {
            fidgeting?.cancel()
            fidgeting = nil
            return
        }
        guard fidgeting == nil else { return }
        fidgeting = scheduler.after(.random(in: 1.4...3.2)) { [weak self] in
            guard let self else { return }
            fidgeting = nil
            rig.fidget()
            fidget()
        }
    }

    /// Sets the time at which the pet thinks of something else.
    private func plan() {
        guard let pause = motion.pause else {
            planned?.cancel()
            planned = nil
            return
        }
        if planned != nil, plannedPose == motion.pose { return }
        planned?.cancel()
        plannedPose = motion.pose
        planned = scheduler.after(pause) { [weak self] in
            self?.planned = nil
            self?.think()
        }
    }

    private func think() {
        #if RIM_DEBUG_HOOKS
        if staysPut { return }
        let climbChance = neverClimbs ? 0 : Self.climbChance
        #else
        let climbChance = Self.climbChance
        #endif
        // During a game only a finished trick needs a thought.
        guard game == nil || motion.pose.seconds != nil else { return }
        if !isAway, game == nil, motion.pose == .sit, motion.perch == nil, Double.random(in: 0..<1) < climbChance,
           let sill = WindowSills.best(in: motion.world) {
            motion.leap(onto: sill)
        } else {
            motion.decide(isUserAway: isAway)
        }
        run()
    }

    private func apply() {
        let origin = origin()
        if panel.frame.origin != origin {
            panel.setFrameOrigin(origin)
            placeBubble()
        }
        rig.show(motion.pose, facing: motion.facing)
    }

    private func startFrames() {
        guard link == nil, let view = panel.contentView else { return }
        lastFrame = nil
        let link = view.displayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stopFrames() {
        link?.invalidate()
        link = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        let step = lastFrame.map { link.timestamp - $0 } ?? link.duration
        lastFrame = link.timestamp
        #if RIM_DEBUG_HOOKS
        onFrame?(link.timestamp)
        #endif
        motion.step(step)
        if var playing = game {
            playing.step(step, pet: &motion, pointer: NSEvent.mouseLocation)
            game = playing
            toy?.show(playing.toy, left: playing.left)
            soap?.show(playing.soap, pointer: mouse)
            if playing.isOver { return endGame(celebrating: playing.kind == .treat) }
        }
        run()
    }

    // MARK: games

    private func start(_ kind: PetPlay.Kind) {
        // Games are played on the floor.
        if motion.perch != nil { motion.hopDown() }
        let playing = PetPlay(kind, beside: motion.position, in: motion.world)
        game = playing
        if kind == .bubbles {
            soap = SoapWindow(at: playing.origin) { [weak self] in self?.game?.pop(at: $0) }
            return
        }
        guard kind != .follow else { return }
        let toy = ToyWindow(kind, pet: rig.pet, accent: accent(),
                            pressed: { [weak self] in self?.toyPressed(at: $0) },
                            dragged: { [weak self] in self?.toyDragged(to: $0) },
                            released: { [weak self] in self?.toyReleased() })
        toy.show(playing.toy, left: 1)
        self.toy = toy
    }

    private func endGame(celebrating: Bool = false) {
        guard game != nil else { return }
        game = nil
        toyGrip = nil
        toy?.close()
        toy = nil
        soap?.close()
        soap = nil
        stopFrames()
        if celebrating {
            rig.pat()
            motion.perform(.roll)
        } else if motion.destination != nil {
            motion.perform(.sit)
        }
        run()
    }

    private func toyPressed(at point: CGPoint) {
        guard let game else { return }
        let offset = CGSize(width: point.x - game.toy.position.x, height: point.y - game.toy.position.y)
        toyGrip = Grip(offset: offset, start: point, last: point, time: CACurrentMediaTime())
        self.game?.grab()
    }

    private func toyDragged(to point: CGPoint) {
        guard var held = toyGrip else { return }
        held.moved(to: point)
        toyGrip = held
        game?.carry(to: CGPoint(x: point.x - held.offset.width, y: point.y - held.offset.height))
    }

    private func toyReleased() {
        guard let held = toyGrip else { return }
        toyGrip = nil
        game?.throwIt(held.thrown)
    }

    // MARK: walking

    /// Covers the whole walk with the window and slides only the drawing, so a
    /// walking pet costs the app nothing until it gets there.
    private func startWalk() {
        guard walk == nil, let goal = motion.destination else { return }
        planned?.cancel()
        planned = nil
        let from = motion.position.x
        let distance = goal - from
        let speed = motion.speed
        let seconds = TimeInterval(abs(distance) / speed)
        let left = min(from, goal) - Self.size.width / 2
        panel.disableScreenUpdatesUntilFlush()
        panel.setFrame(NSRect(x: left, y: motion.position.y - Self.footInset,
                              width: abs(distance) + Self.size.width, height: Self.size.height), display: false)
        rig.setFrameOrigin(NSPoint(x: from - Self.size.width / 2 - left, y: 0))
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = 0
        slide.toValue = distance
        slide.duration = seconds
        slide.fillMode = .forwards
        slide.isRemovedOnCompletion = false
        slide.delegate = Arrival { [weak self] in
            self?.endWalk()
            self?.run()
        }
        walk = Walk(from: from, speed: speed, began: CACurrentMediaTime(), seconds: seconds)
        rig.layer?.add(slide, forKey: "walk")
        leavePrints(from: from - left, distance: distance, speed: speed)
        aim()
        watchSill()
    }

    /// Paw prints that show as the pet passes and fade behind it.
    private func leavePrints(from start: CGFloat, distance: CGFloat, speed: CGFloat) {
        // Wheels leave none.
        guard motion.pose != .skate, let ground = panel.contentView?.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let stride: CGFloat = 19, fade: TimeInterval = 1.3, way: CGFloat = distance < 0 ? -1 : 1
        // The last ones would still be there when the window closes round the pet.
        let count = Int((abs(distance) - speed * CGFloat(fade)) / stride)
        guard count > 0 else { return }
        let paint = NSColor(accent().lead).cgColor, now = CACurrentMediaTime()
        for step in 0..<min(count, 60) {
            let print = CAShapeLayer(), along = CGFloat(step) * stride
            print.path = Self.pawPrint
            print.fillColor = paint
            print.opacity = 0
            print.contentsScale = 2
            print.position = CGPoint(x: start + way * (along - 14), y: step % 2 == 0 ? 1 : 4)
            print.transform = CATransform3DMakeRotation(-way * .pi / 2, 0, 0, 1)
            let show = CAKeyframeAnimation(keyPath: "opacity")
            show.values = [0, 0.75, 0.5, 0]
            show.keyTimes = [0, 0.12, 0.5, 1]
            show.duration = fade
            show.beginTime = now + TimeInterval(along / speed)
            show.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 20, preferred: 15)
            ground.insertSublayer(print, at: 0)
            print.add(show, forKey: "show")
            prints.append(print)
        }
    }

    /// Pointing up, about seven points across.
    private static let pawPrint: CGPath = {
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: -2.4, y: -2.6, width: 4.8, height: 3.8))
        for (x, y) in [(CGFloat(-3), CGFloat(1.4)), (0, 2.6), (3, 1.4)] {
            path.addEllipse(in: CGRect(x: x - 1.05, y: y - 0.4, width: 2.1, height: 2.6))
        }
        return path
    }()

    /// Brings the pet's own account up to where it is seen, and the window back
    /// around it.
    private func endWalk() {
        guard let done = walk else { return }
        walk = nil
        motion.walked(min(CACurrentMediaTime() - done.began + 0.001, done.seconds + 0.05))
        panel.disableScreenUpdatesUntilFlush()
        rig.layer?.removeAnimation(forKey: "walk")
        prints.forEach { $0.removeFromSuperlayer() }
        prints = []
        rig.setFrameOrigin(.zero)
        panel.setFrame(NSRect(origin: origin(), size: Self.size), display: false)
        rig.show(motion.pose, facing: motion.facing)
    }

    /// Where the pet is on screen, part way through a walk included.
    private var seen: CGPoint {
        guard let walk else { return motion.position }
        let elapsed = min(CACurrentMediaTime() - walk.began, walk.seconds)
        return CGPoint(x: walk.from + motion.facing * CGFloat(elapsed) * walk.speed, y: motion.position.y)
    }

    private func origin() -> NSPoint {
        // Whole screen pixels, so a slow movement does not shimmer.
        NSPoint(x: ((motion.position.x - Self.size.width / 2) * 2).rounded() / 2,
                y: ((motion.position.y - Self.footInset) * 2).rounded() / 2)
    }

    // MARK: windows to sit on

    private func watchSill() {
        guard motion.perch != nil else {
            sill?.cancel()
            sill = nil
            return
        }
        guard sill == nil else { return }
        sill = scheduler.repeating(every: Self.sillSeconds) { [weak self] in self?.checkSill() }
    }

    private func checkSill() {
        guard let perch = motion.perch else { return watchSill() }
        let now = WindowSills.current(perch.id, in: motion.world)
        guard now != perch else { return }
        endWalk()
        motion.perchChanged(to: now)
        run()
    }

    // MARK: the bubble

    private func present() {
        guard let bubble else { return }
        let host = BubbleHost(rootView: view(bubble, tail: 0))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        speech.setContentSize(size)
        speech.contentView = host
        speech.ignoresMouseEvents = false
        placeBubble()
        speech.orderFrontRegardless()
    }

    private func view(_ bubble: PetBubble, tail: CGFloat) -> PetBubbleView {
        PetBubbleView(bubble: bubble, accent: accent(), pet: rig.pet, tail: tail, opened: page,
                      turned: { [weak self] in
                          self?.page = $0
                          self?.linger()
                      }, choose: { [weak self] command in
                          self?.shut()
                          self?.choose?(command)
                      })
    }

    /// Above the pet, kept on the screen.
    private func placeBubble() {
        guard let bubble, let host = speech.contentView as? BubbleHost else { return }
        let size = host.frame.size
        let world = motion.world
        let x = min(max(motion.position.x - size.width / 2, world.minX - 44), world.maxX + 44 - size.width)
        // Above the pet, or below it when it is up near the menu bar.
        var y = motion.position.y + 74
        if y + size.height > world.home.y + 110 { y = motion.position.y - size.height + 6 }
        speech.setFrameOrigin(NSPoint(x: x.rounded(), y: max(world.floor, y).rounded()))
        let tail = motion.position.x - (x + size.width / 2)
        if abs(host.rootView.tail - tail) > 2 { host.rootView = view(bubble, tail: tail) }
    }

    private func shut() {
        hush?.cancel()
        hush = nil
        guard bubble != nil else { return }
        bubble = nil
        speech.orderOut(nil)
        speech.contentView = nil
        motion.relax()
        planned?.cancel()
        planned = nil
        run()
    }

    // MARK: handling

    func pressed(at point: CGPoint) {
        guard isOut else { return }
        endWalk()
        #if RIM_DEBUG_HOOKS
        onPress?(point)
        #endif
        let offset = CGSize(width: point.x - motion.position.x, height: point.y - motion.position.y)
        grip = Grip(offset: offset, start: point, last: point, time: CACurrentMediaTime())
    }

    func dragged(to point: CGPoint) {
        guard var held = grip else { return }
        if !held.isCarried {
            guard hypot(point.x - held.start.x, point.y - held.start.y) > 4 else { return }
            held.isCarried = true
            grip = held
            shut()
            endGame()
            motion.pickUp()
        }
        held.moved(to: point)
        grip = held
        motion.carry(to: CGPoint(x: point.x - held.offset.width, y: point.y - held.offset.height))
        run()
    }

    func released() {
        guard let held = grip else { return }
        grip = nil
        guard held.isCarried else { return clicked() }
        motion.letGo(velocity: held.thrown)
        run()
    }

    private func clicked() {
        switch motion.pose {
        case .highFive:
            rig.burst(at: CGPoint(x: 79, y: 58))
            motion.clap()
            return run()
        case .peek:
            // Found!
            motion.comeOutOfHiding()
            run()
            return rig.burst()
        default: break
        }
        rig.pat()
        if bubble != nil {
            shut()
        } else if let menu {
            say(menu())
        }
    }

    func dropped(_ files: [URL]) -> Bool {
        rig.isExcited = false
        guard !files.isEmpty else { return false }
        rig.isCarrying = true
        putDown?.cancel()
        putDown = scheduler.after(3) { [weak self] in self?.rig.isCarrying = false }
        choose?(.shelve(files))
        return true
    }

    // MARK: surroundings

    /// Its eyes follow a pointer that comes close, and it takes the mouse when
    /// the pointer is on it.
    private func watchPointer() {
        guard monitors.isEmpty else { return }
        // A file being dragged towards it moves with the button down.
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        let moved: @MainActor () -> Void = { [weak self] in
            self?.aim()
            self?.look()
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { _ in
            MainActor.assumeIsolated { moved() }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { event in
            MainActor.assumeIsolated { moved() }
            return event
        }) { monitors.append(monitor) }
    }

    private var mouse: NSPoint {
        #if RIM_DEBUG_HOOKS
        if let pointer { return pointer }
        #endif
        return NSEvent.mouseLocation
    }

    /// Only the pet itself takes clicks; the rest of its window lets them by.
    /// Set from where the pointer is, because the window server cannot be
    /// counted on to tell the drawn pet from the empty space around it.
    func aim() {
        guard isOut, grip == nil else { return }
        let at = seen
        let pointer = mouse
        // Less of it to click while it looks over the edge, and none out of sight.
        let height: CGFloat = motion.pose == .hidden ? -10 : motion.pose == .peek ? 44 : 78
        let isOnPet = abs(pointer.x - at.x) <= 40 && pointer.y >= at.y - 4 && pointer.y <= at.y + height
        if panel.ignoresMouseEvents == isOnPet { panel.ignoresMouseEvents = !isOnPet }
    }

    private var gaze = CGPoint.zero
    private var prints: [CALayer] = []

    private func look() {
        let pointer = mouse
        let across = pointer.x - seen.x
        let up = pointer.y - seen.y - 45
        let isNear = across * across + up * up < 260 * 260
        // Mirrored with the pet, so it still looks the right way when it turns.
        let new = isNear ? CGPoint(x: max(-1, min(1, across / 70)) * motion.facing, y: max(-1, min(1, -up / 60))) : .zero
        guard abs(new.x - gaze.x) + abs(new.y - gaze.y) > 0.25 else { return }
        gaze = new
        rig.look(new)
    }

    private func measure() {
        let screens = displays.screens()
        // No displays during some reconfigurations; keep the last world.
        guard let screen = IslandGeometry.choose(from: screens, preferredUUID: nil) else { return }
        let notch = IslandGeometry.place(on: screen, canvas: .zero)
        let visible = screen.visibleFrame
        motion.move(to: PetWorld(
            minX: visible.minX + 44, maxX: visible.maxX - 44, floor: visible.minY,
            home: CGPoint(x: notch.windowFrame.midX, y: screen.frame.maxY - notch.barHeight - 84)))
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isOut else { return }
                self.endWalk()
                self.measure()
                self.run()
            }
        }
        observers.append((center, token))
    }
}
