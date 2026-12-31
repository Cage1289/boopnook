import CoreGraphics
import Foundation
import Testing
import RimCore
import RimModules
import TestSupport

private let world = PetWorld(minX: 0, maxX: 1000, floor: 80, home: CGPoint(x: 500, y: 700))

/// Steps until the pet stops needing frames.
private func play(_ motion: inout PetMotion, seconds: Double = 30) {
    var passed = 0.0
    while motion.needsFrames, passed < seconds {
        motion.step(1.0 / 60)
        passed += 1.0 / 60
    }
}

/// A pet that has come out and settled on the floor.
private func landed(seed: UInt64 = 7) -> PetMotion {
    var motion = PetMotion(world: world, seed: seed)
    motion.comeOut()
    play(&motion)
    motion.decide()
    return motion
}

@Suite struct PetMotionTests {
    @Test func comesOutOfTheNotchAndLandsOnTheFloor() {
        var motion = PetMotion(world: world, seed: 1)
        #expect(motion.isHome && !motion.needsFrames)
        motion.comeOut()
        #expect(!motion.isHome && motion.pose == .fall)
        play(&motion)
        #expect(motion.pose == .land && motion.position.y == world.floor)
        motion.decide()
        #expect(motion.pose == .sit && motion.pause != nil && !motion.needsFrames)
    }

    @Test func walksToWhereItWasSentAndStops() {
        var motion = landed()
        let start = motion.position.x
        let goal = start < 500 ? start + 200 : start - 200
        motion.walk(to: goal)
        #expect(motion.pose == .walk && motion.facing == (goal > start ? 1 : -1))
        play(&motion)
        #expect(motion.position.x == goal && motion.pose == .sit)
    }

    @Test func neverLeavesTheScreenHoweverHardItIsThrown() {
        var motion = landed()
        motion.pickUp()
        motion.carry(to: CGPoint(x: 990, y: 600))
        motion.letGo(velocity: CGVector(dx: 100_000, dy: 100_000))
        var highest = motion.position.y
        while motion.needsFrames {
            motion.step(1.0 / 60)
            highest = max(highest, motion.position.y)
            #expect(motion.position.x >= world.minX && motion.position.x <= world.maxX)
            #expect(motion.position.y >= world.floor)
        }
        #expect(highest < 900 && motion.position.y == world.floor)
    }

    @Test func heldItStaysWhereItIsPut() {
        var motion = landed()
        motion.pickUp()
        #expect(!motion.needsFrames)
        motion.carry(to: CGPoint(x: 300, y: 400))
        motion.step(1)
        motion.decide()
        #expect(motion.position == CGPoint(x: 300, y: 400) && motion.pose == .held)
    }

    @Test func goesHomeToTheNotch() {
        var motion = landed()
        motion.goHome()
        play(&motion, seconds: 2)
        #expect(motion.isHome && motion.position == world.home)
    }

    @Test func standsStillWhileSomethingIsBeingSaid() {
        var motion = landed()
        motion.walk(to: 0)
        motion.attend()
        #expect(motion.pose == .sit && motion.pause == nil && !motion.needsFrames)
        motion.decide()
        #expect(motion.pose == .sit && motion.pause == nil)
        motion.relax()
        #expect(motion.pause != nil)
    }

    @Test func dozesWhileNobodyIsThereAndWakesAfter() {
        var motion = landed()
        motion.decide(isUserAway: true)
        #expect(motion.pose == .sleep && !motion.needsFrames)
        motion.decide()
        #expect(motion.pose == .sit)
    }

    @Test func aDayOfChoicesStaysOnTheFloorAndOnTheScreen() {
        var motion = landed(seed: 99)
        var poses: [PetPose] = []
        for _ in 0..<400 {
            motion.decide()
            poses.append(motion.pose)
            play(&motion)
            if motion.pose == .land { motion.decide() }
            #expect(motion.position.y == world.floor)
            #expect(motion.position.x >= world.minX && motion.position.x <= world.maxX)
        }
        for pose in [PetPose.sit, .walk, .run, .sleep, .wave, .fall, .groom, .stretch, .scratch, .roll, .dance, .yawn,
                     .spin, .flip, .sing, .special] {
            #expect(poses.contains(pose))
        }
    }

    @Test func aSmallerScreenBringsItBackInside() {
        var motion = landed()
        motion.walk(to: 1000)
        play(&motion)
        motion.move(to: PetWorld(minX: 0, maxX: 400, floor: 20, home: CGPoint(x: 200, y: 300)))
        #expect(motion.position == CGPoint(x: 400, y: 20))
    }

    @Test func aGrowingDockLeavesItOnItsWindow() {
        var motion = landed()
        let old = motion.world, sill = PetPerch(id: 7, minX: old.minX, maxX: old.maxX, y: old.floor + 200)
        motion.leap(onto: sill)
        // Once in the air, once sitting there.
        for floor in [old.floor + 3, old.floor] {
            motion.move(to: PetWorld(minX: old.minX, maxX: old.maxX, floor: floor, home: old.home))
            for _ in 0..<180 { motion.step(1.0 / 60) }
            #expect(motion.perch == sill && motion.position.y == sill.y)
        }
    }
}

/// Lets time pass as the window does: frames while it moves, a thought when a
/// trick's time is up.
private func live(_ motion: inout PetMotion, seconds: Double, seen: inout Set<PetPose>,
                  game: inout PetPlay?, pointer: CGPoint = .zero) {
    var time = 0.0
    var since = 0.0
    var pose = motion.pose
    while time < seconds {
        let step = 1.0 / 60
        motion.step(step)
        game?.step(step, pet: &motion, pointer: pointer)
        if motion.pose != pose {
            pose = motion.pose
            since = 0
        }
        since += step
        if pose.seconds != nil, let pause = motion.pause, since >= pause {
            motion.decide()
            since = 0
        }
        seen.insert(motion.pose)
        time += step
    }
}

@Suite struct PetTrickTests {
    @Test func aTrickLastsItsTimeThenItSits() {
        var motion = landed()
        motion.perform(.groom)
        #expect(motion.pose == .groom && motion.pause == 3.2 && !motion.needsFrames)
        motion.decide()
        #expect(motion.pose == .sit)
    }

    @Test func runsSomewhereAndThenDoesSomething() {
        var motion = landed()
        let goal = motion.position.x < 500 ? motion.position.x + 300 : motion.position.x - 300
        motion.go(to: goal, running: true, then: .eat)
        #expect(motion.pose == .run && motion.speed > PetMotion.walkSpeed * 3)
        play(&motion)
        #expect(motion.pose == .eat && motion.position.x == goal)
    }

    @Test func aPickFromTheMenuCutsATrickShort() {
        var motion = landed()
        motion.perform(.roll)
        motion.perform(.dance)
        #expect(motion.pose == .roll)
        motion.interrupt()
        motion.perform(.dance)
        #expect(motion.pose == .dance)
    }

    @Test func nothingIsAskedOfAPetInTheHand() {
        var motion = landed()
        motion.pickUp()
        motion.perform(.dance)
        motion.go(to: 0, running: true)
        motion.pounce(at: .zero)
        #expect(motion.pose == .held)
    }

    @Test func jumpsOntoAWindowAndStaysOnIt() {
        var motion = landed()
        let sill = PetPerch(id: 1, minX: motion.position.x - 100, maxX: motion.position.x + 150, y: 500)
        motion.leap(onto: sill)
        play(&motion)
        motion.decide()
        #expect(motion.perch == sill && motion.position.y == 500 && motion.pose == .sit)
        motion.walk(to: 5000)
        play(&motion)
        #expect(motion.position.x == sill.maxX && motion.position.y == 500)
    }

    @Test func ridesAWindowThatMovesAndDropsFromOneThatCloses() {
        var motion = landed()
        let x = motion.position.x
        motion.leap(onto: PetPerch(id: 1, minX: x - 100, maxX: x + 200, y: 450))
        play(&motion)
        motion.decide()
        let before = motion.position.x
        motion.perchChanged(to: PetPerch(id: 1, minX: x - 60, maxX: x + 240, y: 520))
        #expect(motion.position == CGPoint(x: before + 40, y: 520))
        motion.perchChanged(to: nil)
        #expect(motion.pose == .fall && motion.perch == nil)
        play(&motion)
        #expect(motion.position.y == world.floor)
    }

    @Test func wigglesThenPounces() {
        var motion = landed()
        let goal = CGPoint(x: motion.position.x < 500 ? motion.position.x + 90 : motion.position.x - 90,
                           y: world.floor)
        motion.pounce(at: goal)
        #expect(motion.pose == .pounce && !motion.needsFrames)
        motion.decide()
        #expect(motion.pose == .fall)
        play(&motion)
        #expect(abs(motion.position.x - goal.x) < 12 && motion.position.y == world.floor)
    }
}

@Suite struct PetAskedTests {
    /// The same, but without a game.
    private func live(_ motion: inout PetMotion, seconds: Double) -> [PetPose] {
        var seen: [PetPose] = [motion.pose], passed = 0.0, since = 0.0
        while passed < seconds {
            motion.step(1.0 / 60)
            since += 1.0 / 60
            passed += 1.0 / 60
            if let pause = motion.pause, since >= pause, motion.pose != .sit { motion.decide() }
            if motion.pose != seen.last {
                seen.append(motion.pose)
                since = 0
            }
        }
        return seen
    }

    @Test func turnsHeadOverHeelsAndLandsWhereItWas() {
        var motion = landed()
        let x = motion.position.x
        motion.flip()
        #expect(motion.pose == .flip && motion.needsFrames && !motion.isFree)
        play(&motion)
        #expect(motion.pose == .land && motion.position == CGPoint(x: x, y: world.floor))
        // And on a window, back onto the window.
        let sill = PetPerch(id: 1, minX: x - 100, maxX: x + 150, y: 500)
        motion.decide()
        motion.leap(onto: sill)
        play(&motion)
        motion.decide()
        motion.flip()
        play(&motion)
        #expect(motion.perch == sill && motion.position.y == 500)
    }

    @Test func skatesToTheFarEndAndTwirls() {
        var motion = landed()
        let end = motion.position.x > 500 ? world.minX : world.maxX
        motion.skate()
        #expect(motion.pose == .skate && motion.speed > PetMotion.runSpeed && motion.destination == end)
        play(&motion)
        #expect(motion.position.x == end && motion.pose == .spin)
    }

    @Test func aBathEndsInAShake() {
        var motion = landed()
        motion.perform(.bathe, then: .shake)
        #expect(live(&motion, seconds: 9) == [.bathe, .shake, .sit])
    }

    @Test func napsForAGoodWhileUntilItIsWanted() {
        var motion = landed()
        motion.perform(.nap)
        #expect((motion.pause ?? 0) >= 40 && !motion.needsFrames)
        motion.interrupt()
        #expect(motion.pose == .sit)
    }

    @Test func holdsUpAPawAndIsPleasedWhenItIsMet() {
        var motion = landed()
        motion.clap()
        #expect(motion.pose == .sit)
        motion.perform(.highFive)
        motion.clap()
        #expect(motion.pose == .spin)
    }

    @Test func hidesInOnePlaceAfterAnotherAndThenGivesItselfUp() {
        var motion = landed()
        motion.hide()
        var places: [CGFloat] = [motion.position.x]
        while motion.pose == .hidden {
            motion.decide()
            #expect(motion.pose == .peek && motion.position.y == world.floor)
            #expect(motion.position.x >= world.minX && motion.position.x <= world.maxX)
            #expect(abs(motion.position.x - places[places.count - 1]) >= 160)
            places.append(motion.position.x)
            motion.decide()
        }
        #expect(places.count == 5 && motion.pose == .fall)
        play(&motion)
        motion.decide()
        #expect(motion.pose == .dance)
    }

    @Test func isFoundTheFirstTimeAndHidesNoMore() {
        var motion = landed()
        motion.hide()
        motion.comeOutOfHiding()
        #expect(motion.pose == .hidden)
        motion.decide()
        motion.comeOutOfHiding()
        #expect(motion.pose == .fall)
        play(&motion)
        motion.decide()
        #expect(motion.pose == .dance && motion.position.y == world.floor)
        motion.decide()
        #expect(motion.pose == .sit)
    }

    @Test func hopsDownFromAWindowToHide() {
        var motion = landed()
        let x = motion.position.x
        motion.leap(onto: PetPerch(id: 1, minX: x - 100, maxX: x + 200, y: 450))
        play(&motion)
        motion.decide()
        motion.hide()
        play(&motion)
        motion.decide()
        #expect(motion.pose == .hidden && motion.position.y == world.floor && motion.perch == nil)
    }

    @Test func beingSpokenToEndsTheHiding() {
        var motion = landed()
        motion.hide()
        motion.attend()
        #expect(motion.pose == .sit)
        motion.relax()
        #expect(motion.isFree)
    }

    @Test func everyPetHasATrickOfItsOwn() {
        let titles = PetKind.allCases.filter { $0 != .eyes }.map { PetTrick.special.title(for: $0) }
        #expect(Set(titles).count == titles.count)
        #expect(Set(PetTrick.allCases.map { $0.title(for: .dog) }).count == PetTrick.allCases.count)
    }
}

@Suite struct PetPlayTests {
    @Test(arguments: [2, 8, 21] as [UInt64])
    func jumpsForBubblesUntilTheyAreGone(seed: UInt64) {
        var motion = landed(seed: seed)
        var game: PetPlay? = PetPlay(.bubbles, beside: motion.position, in: world, seed: seed)
        var seen: Set<PetPose> = []
        live(&motion, seconds: 5, seen: &seen, game: &game)
        #expect(seen.contains(.fall) && game?.soap.isEmpty == false)
        live(&motion, seconds: 20, seen: &seen, game: &game)
        #expect(game?.isOver == true && game?.soap.count == 10 && game?.soap.allSatisfy(\.isPopped) == true)
        #expect(motion.position.y == world.floor)
    }

    @Test func aBubblePopsWhenItIsTouchedAndNotOtherwise() throws {
        var motion = PetMotion(world: world, seed: 1)
        var game = PetPlay(.bubbles, beside: CGPoint(x: 20, y: 80), in: world, seed: 4)
        for _ in 0..<60 { game.step(1.0 / 60, pet: &motion) }
        let bubble = try #require(game.soap.first)
        #expect(bubble.position.x >= world.minX && !bubble.isPopped)
        let missed = game.pop(at: CGPoint(x: bubble.position.x + 60, y: bubble.position.y))
        let hit = game.pop(at: bubble.position)
        let again = game.pop(at: bubble.position)
        #expect(!missed && hit && !again && game.soap[0].isPopped)
    }

    @Test func aBallBouncesAndComesToRestOnTheFloor() {
        var ball = ToyMotion(position: CGPoint(x: 500, y: 600), velocity: CGVector(dx: 900, dy: 500))
        for _ in 0..<900 {
            ball.step(1.0 / 60, in: world)
            #expect(ball.position.x >= world.minX - 30 && ball.position.x <= world.maxX + 30)
            #expect(ball.position.y >= world.floor + ball.radius - 0.001)
        }
        #expect(ball.isResting(in: world))
        ball.pickUp()
        ball.step(1, in: world)
        #expect(!ball.isResting(in: world) && ball.velocity == .zero)
    }

    @Test(arguments: [3, 11, 29] as [UInt64])
    func chasesABallAndBatsItUntilItHasHadEnough(seed: UInt64) {
        var motion = landed(seed: seed)
        var game: PetPlay? = PetPlay(.ball, beside: motion.position, in: world, seed: seed)
        var seen: Set<PetPose> = []
        live(&motion, seconds: 30, seen: &seen, game: &game)
        #expect(seen.contains(.run) && seen.contains(.bat) && game?.isOver == true)
        #expect(motion.position.y == world.floor)
    }

    @Test func goesToATreatAndEatsItAll() {
        var motion = landed()
        var game: PetPlay? = PetPlay(.treat, beside: motion.position, in: world, seed: 5)
        var seen: Set<PetPose> = []
        live(&motion, seconds: 15, seen: &seen, game: &game)
        #expect(seen.contains(.eat) && game?.left == 0 && game?.isOver == true)
    }

    @Test func pouncesAtAButterflyWhichGetsAway() {
        var motion = landed()
        var game: PetPlay? = PetPlay(.butterfly, beside: motion.position, in: world, seed: 9)
        var seen: Set<PetPose> = []
        live(&motion, seconds: 20, seen: &seen, game: &game)
        #expect(seen.contains(.pounce) && game?.isOver == true)
        #expect((game?.toy.position.y ?? 0) > world.floor + 250)
    }

    @Test func followsThePointerForAWhile() {
        var motion = landed()
        let pointer = CGPoint(x: motion.position.x < 500 ? 900 : 100, y: 100)
        var game: PetPlay? = PetPlay(.follow, beside: motion.position, in: world)
        var seen: Set<PetPose> = []
        live(&motion, seconds: 8, seen: &seen, game: &game, pointer: pointer)
        #expect(abs(motion.position.x - pointer.x) < 60 && game?.isOver == false)
        live(&motion, seconds: 9, seen: &seen, game: &game, pointer: pointer)
        #expect(game?.isOver == true)
    }
}

@MainActor
private final class Stage: PetSurface {
    var menu: (@MainActor () -> PetBubble)?
    var choose: (@MainActor (PetCommand) -> Void)?
    var roaming: PetKind?
    var said: [PetBubble] = []
    var away = false
    var music = false
    var closed = false
    var goingHome: (@MainActor () -> Void)?

    func connect(menu: @escaping @MainActor () -> PetBubble,
                 choose: @escaping @MainActor (PetCommand) -> Void) {
        self.menu = menu
        self.choose = choose
    }
    func roam(_ pet: PetKind) { roaming = pet }
    func hide() { roaming = nil }
    func goHome(then arrived: @escaping @MainActor () -> Void) { goingHome = arrived }
    func say(_ bubble: PetBubble) { said.append(bubble) }
    var played: [PetTrick] = []
    func play(_ trick: PetTrick) { played.append(trick) }
    func setMusic(_ playing: Bool) { music = playing }
    func setAway(_ away: Bool) { self.away = away }
    func close() {
        closed = true
        roaming = nil
    }
}

@MainActor
private final class Day {
    let harness = Harness()
    let stage = Stage()
    var pet = PetKind.cat
    var idle: TimeInterval = 0
    var abilities = PetAbilities()
    var asked: [PetCommand] = []
    var bond = PetBond()
    var now = Date(timeIntervalSince1970: 1_800_000_000)

    init() {
        harness.registry.register(Reminders.self) { [unowned self] in
            Reminders(context: $0, idleSeconds: { self.idle })
        }
        harness.registry.register(PetCompanion.self) { [unowned self] context in
            PetCompanion(context: context, kind: { self.pet }, idleSeconds: { self.idle },
                         abilities: { self.abilities }, bond: { self.bond }, keep: { self.bond = $0 },
                         now: { self.now }, perform: { self.asked.append($0) },
                         makeSurface: { self.stage })
        }
        harness.registry.setEnabled(PetCompanion.id, true)
        harness.registry.setEnabled(Reminders.id, true)
    }

    var bus: EventBus { harness.services.bus }
    var store: StateStore { harness.services.store }
    var last: String { stage.said.last?.text ?? "" }
    var help: [String]? { stage.menu?().pages.last?.choices.map(\.title) }
    func pass(minutes: Int) { harness.scheduler.advance(by: Double(minutes) * 60) }
}

@MainActor
@Suite struct PetCompanionTests {
    @Test func comesOutSaysHelloAndLeavesTheNotchEmpty() {
        let day = Day()
        #expect(day.stage.roaming == .cat && day.store.isPetOut)
        #expect(day.last.contains("Mochi"))
        day.harness.registry.setEnabled(PetCompanion.id, false)
        day.harness.registry.setEnabled(Reminders.id, false)
        #expect(day.stage.closed && !day.store.isPetOut)
        #expect(day.harness.scheduler.activeCount == 0)
    }

    @Test func goesOutOfSightWhileTheScreenIsShared() {
        let day = Day()
        day.bus.publish(PrivacyChanged(true))
        #expect(day.stage.roaming == nil && !day.store.isPetOut)
        let before = day.stage.said.count
        day.bus.publish(FocusFinished())
        #expect(day.stage.said.count == before)
        day.bus.publish(PrivacyChanged(false))
        #expect(day.stage.roaming == .cat && day.store.isPetOut)
    }

    @Test func plainEyesStayAtTheNotch() {
        let day = Day()
        day.pet = .eyes
        day.bus.publish(AppearanceChanged())
        #expect(day.stage.roaming == nil && !day.store.isPetOut)
        day.pet = .dog
        day.bus.publish(AppearanceChanged())
        #expect(day.stage.roaming == .dog && day.store.isPetOut)
    }

    @Test func offersOnlyWhatWillWork() {
        let day = Day()
        #expect(day.help == ["Focus 25", "Stay awake", "Follow me", "Climb up", "Go home"])
        day.abilities = PetAbilities(hasClipboard: true, isKeepingAwake: true)
        day.bus.publish(ActivityUpdated(LiveActivity(id: FocusTimer.activityID, title: "Focus 24:00")))
        #expect(day.help == ["Stop focus", "Let it sleep", "Clipboard", "Follow me", "Climb up", "Go home"])
    }

    @Test func asksForABreakAfterFiftyMinutesAtTheDesk() {
        let day = Day()
        let before = day.stage.said.count
        day.pass(minutes: 49)
        #expect(day.stage.said.count == before)
        day.pass(minutes: 1)
        #expect(day.stage.said.count == before + 1 && day.last.contains("50 minutes"))
    }

    @Test func timeAwayCountsAsTheBreak() {
        let day = Day()
        let before = day.stage.said.count
        day.pass(minutes: 40)
        day.idle = 400
        day.pass(minutes: 1)
        #expect(day.stage.away)
        day.idle = 0
        day.pass(minutes: 40)
        #expect(!day.stage.away && day.stage.said.count == before)
    }

    @Test func doesNotInterruptAFocusSession() {
        let day = Day()
        let before = day.stage.said.count
        day.bus.publish(ActivityUpdated(LiveActivity(id: FocusTimer.activityID, title: "Focus 25:00")))
        day.pass(minutes: 60)
        #expect(day.stage.said.count == before)
    }

    @Test func timeTogetherMakesAFriendship() {
        let day = Day()
        #expect(day.stage.menu?().text == "What shall we do?")
        day.stage.choose?(.trick(.treat))
        #expect(day.bond.points == 3 && day.stage.menu?().text == "New friends")
        day.bus.publish(FocusFinished())
        day.bus.publish(TodoFinished(left: 2))
        #expect(day.bond.points == 9 && day.last.contains("2 to go"))
        day.now = day.now.addingTimeInterval(86_400)
        for _ in 0..<5 { day.stage.choose?(.trick(.bath)) }
        #expect(day.last.contains("best") == false)
        day.now = day.now.addingTimeInterval(86_400)
        day.stage.choose?(.trick(.bath))
        #expect(day.bond.level == .pals && day.last.contains("pals"))
        #expect(day.stage.menu?().text == "Pals, 3 days together")
    }

    @Test func offersToJoinAMeetingAndCheersAnEmptyList() {
        let day = Day(), call = URL(string: "https://meet.google.com/abc")!
        day.bus.publish(MeetingSoon(CalendarEvent(id: "1", title: "Standup", start: day.now, end: day.now, call: call)))
        #expect(day.stage.said.last?.choices.first?.command == .join(call))
        day.bus.publish(TodoFinished(left: 0))
        #expect(day.stage.played.last == .dance && day.last.contains("done"))
    }

    @Test func warnsOfALowBatteryOnce() {
        let day = Day()
        let low = BatteryState(level: 0.15, isCharging: false, onPower: false)
        day.bus.publish(BatteryChanged(low))
        day.bus.publish(BatteryChanged(low))
        #expect(day.stage.said.filter { $0.text.contains("15%") }.count == 1)
    }

    @Test func offersGamesAndStartsTheOneChosen() {
        let day = Day()
        let pages = day.stage.menu?().pages ?? []
        #expect(pages.map(\.title) == ["Play", "Care", "Tricks", "Help"])
        // Everything it can do is on one page or another, once.
        let offered = pages.flatMap(\.tricks) + pages.flatMap(\.choices).compactMap {
            if case .trick(let trick) = $0.command { return trick } else { return nil }
        }
        #expect(offered.count == PetTrick.allCases.count && Set(offered) == Set(PetTrick.allCases))
        day.stage.choose?(.trick(.ball))
        #expect(day.stage.played == [.ball] && day.asked.isEmpty)
    }

    @Test func findsItselfSomethingToPlayWithNowAndThenWhileSomeoneIsThere() {
        let day = Day()
        day.pass(minutes: 7)
        #expect(day.stage.played.isEmpty)
        day.pass(minutes: 1)
        #expect(day.stage.played == [.butterfly])
        // Something else each time.
        day.pass(minutes: 32)
        #expect(Set(day.stage.played).count == 5 && day.stage.played.count == 5)
        day.idle = 400
        day.pass(minutes: 30)
        #expect(day.stage.played.count == 5)
    }

    @Test func takesAFileToTheShelfAndSaysSo() {
        let day = Day()
        let file = URL(fileURLWithPath: "/tmp/notes.txt")
        day.stage.choose?(.shelve([file]))
        #expect(day.asked == [.shelve([file])] && day.last.contains("shelf"))
    }

    @Test func isSwitchedOffOnlyOnceItHasArrivedHome() {
        let day = Day()
        day.stage.choose?(.stayHome)
        #expect(day.asked.isEmpty && day.store.isPetOut)
        day.stage.goingHome?()
        #expect(day.asked == [.stayHome] && !day.store.isPetOut)
    }

    @Test func dancesToMusic() {
        let day = Day()
        day.bus.publish(NowPlayingChanged(NowPlaying(title: "Song", artist: "", isPlaying: true)))
        #expect(day.stage.music)
        day.bus.publish(NowPlayingChanged(nil))
        #expect(!day.stage.music)
    }

    @Test func tellsThatClaudeHasFinishedAndOffersToResume() {
        let day = Day()
        day.abilities = PetAbilities(canResume: true)
        let session = CodingSession(id: "a", agent: .claude, folder: "/work/rim", updated: .distantPast,
                                    canResume: true)
        day.bus.publish(AgentFinished(session))
        #expect(day.last == "Claude finished in rim!")
        #expect(day.stage.said.last?.choices.map(\.command).first == .resume(session))
    }
}

@MainActor
private final class Agents: AgentWatching {
    var now: [AgentStatus] = []
    func status() -> [AgentStatus] { now }
    func set(working: Bool?) {
        let session = CodingSession(id: "a", agent: .claude, folder: "/work/rim", updated: .distantPast)
        now = working.map { [AgentStatus(session: session, isWorking: $0)] } ?? []
    }
}

@MainActor
@Suite struct AgentAlertTests {
    private final class Clock { var now = Date(timeIntervalSince1970: 0) }

    private func run() -> (Harness, Agents, Clock, () -> Int) {
        let harness = Harness()
        let agents = Agents()
        let clock = Clock()
        var finished = 0
        let lease = harness.services.bus.subscribe(AgentFinished.self) { _ in finished += 1 }
        harness.registry.register(AgentAlerts.self) {
            AgentAlerts(context: $0, watcher: agents, now: { clock.now })
        }
        harness.registry.setEnabled(AgentAlerts.id, true)
        return (harness, agents, clock, { withExtendedLifetime(lease) { finished } })
    }

    private func after(_ seconds: TimeInterval, _ harness: Harness, _ clock: Clock) {
        clock.now += seconds
        harness.scheduler.advance(by: 5)
    }

    @Test func saysSoWhenALongTurnEnds() {
        let (harness, agents, clock, finished) = run()
        agents.set(working: true)
        after(5, harness, clock)
        agents.set(working: false)
        after(30, harness, clock)
        #expect(finished() == 1 && harness.services.store.hud?.text == "Claude finished in rim")
        after(5, harness, clock)
        #expect(finished() == 1)
    }

    @Test func keepsQuietAboutAShortTurnAndAnAbandonedOne() {
        let (harness, agents, clock, finished) = run()
        agents.set(working: true)
        after(5, harness, clock)
        agents.set(working: false)
        after(5, harness, clock)
        #expect(finished() == 0)
        agents.set(working: true)
        after(5, harness, clock)
        agents.set(working: nil)
        after(900, harness, clock)
        agents.set(working: false)
        after(5, harness, clock)
        #expect(finished() == 0)
    }

    @Test func readsOnlyWhoSpokeLastAndWhyTheyStopped() {
        func tail(_ lines: String...) -> Bool? { AgentStatus.isWorking(tail: Data(lines.joined(separator: "\n").utf8)) }
        let done = #"{"type":"assistant","message":{"stop_reason":"end_turn"}}"#
        let tool = #"{"type":"assistant","message":{"stop_reason":"tool_use"}}"#
        let asked = #"{"type":"user","message":{"content":"hi"}}"#
        let noise = #"{"type":"last-prompt"}"#
        let helper = #"{"type":"assistant","isSidechain":true,"message":{"stop_reason":"end_turn"}}"#
        #expect(tail(asked, done, noise) == false)
        #expect(tail(done, asked) == true)
        #expect(tail(asked, tool, helper) == true)
        #expect(tail(#"cut off half a li"#, noise) == nil)
    }
}
