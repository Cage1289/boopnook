#if RIM_DEBUG_HOOKS
import AppKit
import RimCore
import RimModules
import RimSystem

/// Steps played one after another, each so long after the last.
@MainActor
private final class Script {
    private var left: [(TimeInterval, @MainActor () -> Void)]
    private var last: TimeInterval = 0

    init(_ steps: [(TimeInterval, @MainActor () -> Void)]) { left = steps }

    func play() {
        guard !left.isEmpty else { return }
        let (time, act) = left.removeFirst()
        DispatchQueue.main.asyncAfter(deadline: .now() + (time - last)) {
            MainActor.assumeIsolated {
                self.last = time
                act()
                self.play()
            }
        }
    }
}

/// Puts the real pet on this screen for a few seconds, handles it as a person
/// would, and writes down how it moved. Command line only.
@MainActor
public enum PetCheck {
    /// Whether a click here would reach `window`, but for windows that always lie
    /// over it: an open panel, the island, or the login window of a locked Mac.
    private static func reaches(_ window: NSWindow?, at point: NSPoint) -> Bool {
        guard let window else { return false }
        var number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        while number > 0, number != window.windowNumber, about(number).layer > window.level.rawValue {
            number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: number)
        }
        return number == window.windowNumber
    }

    private static func about(_ number: Int) -> (owner: String, layer: Int) {
        let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(max(0, number))) as? [[String: Any]]
        return (list?.first?[kCGWindowOwnerName as String] as? String ?? "?", list?.first?[kCGWindowLayer as String] as? Int ?? -1)
    }

    /// What might have got in the way of a check.
    private static var surroundings: String {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        return "display \(CGDisplayIsAsleep(CGMainDisplayID()) != 0 ? "asleep" : "awake"), "
            + "screen \(session["CGSSessionScreenIsLocked"] == nil ? "unlocked" : "locked")"
    }

    /// Games and climbing with the real pet on this screen. `sill` is a program
    /// that shows a window, prints its number, moves it and closes it.
    public static func games(into folder: String, sill: String, climbOnly: Bool = false, displays: ScreenProviding, scheduler: Scheduling,
                             finished: @escaping @MainActor () -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        @MainActor final class Log {
            var lines: [String] = []
            var failed = false
            var seen: Set<PetPose> = []
            var gaps: [Double] = []
            var last = 0.0
            var cpu = 0.0
            var sill: UInt32 = 0
            var toyStart = CGPoint.zero
            var reached = false
        }
        let log = Log()
        let began = CACurrentMediaTime()
        func note(_ text: String) {
            log.lines.append(String(format: "%5.1fs  %@", CACurrentMediaTime() - began, text))
        }
        func expect(_ holds: Bool, _ text: String) {
            note((holds ? "ok    " : "FAIL  ") + text)
            if !holds { log.failed = true }
        }
        func cpu() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
            return seconds(usage.ru_utime) + seconds(usage.ru_stime)
        }
        func keep(_ window: NSWindow?, _ name: String) {
            guard let window, window.isVisible, let image = IslandFilm.composite(window),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                return note("      (no picture of \(name))")
            }
            try? data.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
        }

        let pet = PetWindow(displays: displays, scheduler: scheduler, accent: { .aurora })
        pet.connect(menu: { PetBubble("What shall we do?", pages: [.init("Play", PetTrick.games)]) }, choose: { _ in })
        pet.window.sharingType = .readOnly
        pet.onFrame = { time in
            log.seen.insert(pet.pose)
            if log.last > 0, time - log.last < 0.5 { log.gaps.append(time - log.last) }
            log.last = time
        }
        var steps: [(TimeInterval, @MainActor () -> Void)] = []
        func at(_ time: TimeInterval, _ act: @escaping @MainActor () -> Void) { steps.append((time, act)) }
        func watch(_ from: TimeInterval, _ to: TimeInterval) {
            var time = from
            while time < to {
                at(time) {
                    log.seen.insert(pet.pose)
                    if let toy = pet.toyPosition, abs(toy.x - pet.position.x) < 40 { log.reached = true }
                }
                time += 0.1
            }
        }
        func begin(_ name: String) {
            log.seen = []
            log.reached = false
            log.gaps = []
            log.last = 0
            log.cpu = cpu()
            note("      -- \(name)")
        }
        func frames() -> String {
            let sorted = log.gaps.sorted()
            guard !sorted.isEmpty else { return "no frames" }
            return String(format: "%d frames, median %.1f ms, 99th %.1f ms", sorted.count,
                          sorted[sorted.count / 2] * 1000, sorted[sorted.count * 99 / 100] * 1000)
        }

        at(0.2) { note("      " + surroundings); pet.roam(.dog) }
        at(2.0) { begin("sitting still") }
        at(5.0) {
            note(String(format: "      3 s sitting and animated: %.3f s of CPU in Boopnook", cpu() - log.cpu))
            keep(pet.window, "sit")
            begin("ball")
            pet.play(.ball)
        }
        at(5.5) { keep(pet.toyWindow, "ball-toy") }
        watch(5.2, 17)
        at(17) {
            expect(log.reached, "it runs after the ball")
            expect(log.seen.contains(.bat), "it bats the ball")
            note("      \(frames()); \(String(format: "%.2f", cpu() - log.cpu)) s of CPU in 12 s; "
                 + "did: \(log.seen.map(\.rawValue).sorted().joined(separator: " "))")
            keep(pet.window, "after-ball")
            begin("treat")
            pet.play(.treat)
        }
        at(17.6) { keep(pet.toyWindow, "treat-toy") }
        watch(17.2, 27)
        at(21) { keep(pet.window, "eating") }
        at(27) {
            expect(log.seen.contains(.eat), "it goes to the treat and eats it")
            expect(!pet.isPlaying && pet.toyWindow == nil, "the treat is gone when eaten")
            begin("butterfly")
            pet.play(.butterfly)
        }
        at(28) { keep(pet.toyWindow, "butterfly-toy") }
        watch(27.2, 43)
        at(43) {
            expect(log.seen.contains(.pounce), "it pounces at the butterfly")
            expect(!pet.isPlaying && pet.toyWindow == nil, "the butterfly leaves")
            begin("follow")
            pet.play(.follow)
        }
        watch(43.2, 47)
        at(47) {
            let pointer = NSEvent.mouseLocation
            note(String(format: "      pointer x %.0f, pet x %.0f", pointer.x, pet.position.x))
            expect(log.seen.contains(.walk) || log.seen.contains(.run) || abs(pointer.x - pet.position.x) < 90,
                   "it goes to the pointer")
        }
        at(47.01) {
            begin("climb")
            // Left to itself it might be mid-trick, or soon hop down again.
            pet.staysPut = true
            pet.act(.sit)
            let window = Process()
            window.executableURL = URL(fileURLWithPath: sill)
            let output = Pipe()
            window.standardOutput = output
            try? window.run()
            let number = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            log.sill = UInt32(number.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        }
        @MainActor func top() -> PetPerch? {
            let screen = displays.screens().first { $0.safeAreaTop > 0 } ?? displays.screens().first
            guard let visible = screen?.visibleFrame else { return nil }
            return WindowSills.current(log.sill, in: PetWorld(minX: visible.minX + 44, maxX: visible.maxX - 44,
                                                              floor: visible.minY,
                                                              home: CGPoint(x: visible.midX, y: visible.maxY - 84)))
        }
        at(48.2) {
            guard let perch = top() else { return expect(false, "the test window could be seen") }
            pet.climb(onto: perch)
            note(String(format: "      jumping from x %.0f y %.0f to %.0f...%.0f at y %.0f, now \(pet.pose)",
                        pet.position.x, pet.position.y, perch.minX, perch.maxX, perch.y))
        }
        for step in 1...12 {
            at(48.2 + Double(step) * 0.2) {
                note(String(format: "      x %.0f y %.0f \(pet.pose), on a window \(pet.perch != nil), window \(top().map { "at \($0.y)" } ?? "not seen")",
                            pet.position.x, pet.position.y))
            }
        }
        at(49.6) {
            expect(pet.perch != nil && abs(pet.position.y - (top()?.y ?? 0)) < 1,
                   String(format: "it jumps onto the window (y %.0f)", pet.position.y))
            keep(pet.window, "perched")
        }
        // The window moves 6 s after it opens.
        at(54) {
            expect(pet.perch != nil && abs(pet.position.y - (top()?.y ?? 0)) < 1,
                   String(format: "it rides along when the window moves (y %.0f)", pet.position.y))
        }
        // And closes at 10 s.
        at(59.5) {
            expect(pet.perch == nil && pet.position.y < 120,
                   String(format: "it drops to the floor when the window closes (y %.0f)", pet.position.y))
        }
        at(60) {
            pet.close()
            note(log.failed ? "pet games FAILED" : "pet games passed")
            try? (log.lines.joined(separator: "\n") + "\n")
                .write(toFile: folder + "/report.txt", atomically: true, encoding: .utf8)
            finished()
        }
        // Without the games, 17 seconds.
        let wanted = !climbOnly ? steps : steps.compactMap { time, act in
            time < 2 ? (time, act) : time > 47 ? (time - 43, act) : nil
        }
        Script(wanted.sorted { $0.0 < $1.0 }).play()
    }

    /// The other games, some care and some tricks, with the real pet on this
    /// screen, clicked where a person would click.
    public static func tricks(into folder: String, displays: ScreenProviding, scheduler: Scheduling,
                              finished: @escaping @MainActor () -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        @MainActor final class Log {
            var lines: [String] = []
            var failed = false
            var seen: Set<PetPose> = []
            var from = CGPoint.zero
            var highest: CGFloat = 0
            var popped = 0
            var cpu = 0.0
        }
        let log = Log()
        let began = CACurrentMediaTime()
        func expect(_ holds: Bool, _ text: String) {
            log.lines.append(String(format: "%5.1fs  %@", CACurrentMediaTime() - began, (holds ? "ok    " : "FAIL  ") + text))
            if !holds { log.failed = true }
        }
        func cpu() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
            return seconds(usage.ru_utime) + seconds(usage.ru_stime)
        }
        func keep(_ window: NSWindow?, _ name: String) {
            guard let window, window.isVisible, let image = IslandFilm.composite(window),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
            try? data.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
        }

        let pet = PetWindow(displays: displays, scheduler: scheduler, accent: { .aurora })
        pet.connect(menu: { SnapshotRenderer.petMenu }, choose: { _ in })
        // Well before a picture is taken: until the window server hears of it, there is only white.
        pet.window.sharingType = .readOnly
        pet.bubbleWindow.sharingType = .readOnly
        pet.onFrame = { _ in
            log.seen.insert(pet.pose)
            log.highest = max(log.highest, pet.position.y)
        }
        var steps: [(TimeInterval, @MainActor () -> Void)] = []
        func at(_ time: TimeInterval, _ act: @escaping @MainActor () -> Void) { steps.append((time, act)) }
        /// Sat down first, so that it is not asked in mid-air.
        func ask(_ trick: PetTrick, _ time: TimeInterval) {
            at(time - 0.9) { pet.act(.sit) }
            at(time) {
                log.lines.append(String(format: "%5.1fs        asked to \(trick) while \(pet.pose), y %.0f, playing \(pet.isPlaying)",
                                        CACurrentMediaTime() - began, pet.position.y))
                log.seen = []
                log.from = pet.position
                log.highest = pet.position.y
                log.cpu = cpu()
                pet.play(trick)
            }
        }
        let floor = displays.screens().first { $0.safeAreaTop > 0 }?.visibleFrame.minY ?? displays.screens().first?.visibleFrame.minY ?? 0

        pet.neverClimbs = true
        at(0.1) {
            log.lines.append("       " + surroundings)
            pet.roam(.fox)
        }
        ask(.bubbles, 2.8)
        at(3) { pet.soapWindow?.sharingType = .readOnly }
        /// How long after the pointer gets somewhere a click there reaches the window.
        func timed(_ window: @escaping @MainActor () -> NSWindow?, _ what: String, tries: Int = 0, since: CFTimeInterval = CACurrentMediaTime(),
                   then act: @escaping @MainActor (CGPoint) -> Void) {
            guard let point = pet.pointer else { return }
            if reaches(window(), at: point) || tries > 60 {
                expect(tries <= 60, String(format: "%@ %.0f ms after the pointer gets there", what, (CACurrentMediaTime() - since) * 1000))
                return act(point)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) {
                MainActor.assumeIsolated { timed(window, what, tries: tries + 1, since: since, then: act) }
            }
        }
        at(4.6) {
            pet.pointer = pet.soapNow
            timed({ pet.soapWindow }, "a click on a bubble reaches it") { _ in
                keep(pet.soapWindow, "bubbles")
                guard let at = pet.soapNow else { return expect(false, "there are bubbles") }
                log.popped = pet.soapPopped
                (pet.soapWindow?.contentView as? PetHandle)?.pressed(at)
                expect(pet.soapPopped == log.popped + 1, "and pops it")
            }
        }
        at(6) { pet.pointer = CGPoint(x: pet.position.x, y: floor + 320) }
        at(6.6) { keep(pet.soapWindow, "bubbles-later") }
        at(7) {
            guard let pointer = pet.pointer else { return }
            expect(!reaches(pet.soapWindow, at: pointer), "a click between the bubbles goes through")
            pet.pointer = nil
        }
        at(18.6) {
            expect(!pet.isPlaying && pet.soapWindow == nil, "the bubbles end by themselves")
            expect(log.seen.contains(.fall), String(format: "it jumps for them (%.0f high); %.2f s of CPU in 16 s", log.highest - floor,
                                                    cpu() - log.cpu))
        }
        ask(.box, 19.6)
        at(21.8) { keep(pet.window, "box-peeking") }
        at(25.4) {
            expect(pet.pose == .box, String(format: "it gets into a box (\(pet.pose)); %.3f s of CPU in 6 s", cpu() - log.cpu))
            keep(pet.window, "box-up")
        }
        ask(.hide, 28.2)
        at(28.7) {
            expect(pet.pose == .hidden, "it goes out of sight (\(pet.pose))")
            keep(pet.window, "hidden")
        }
        at(30.2) {
            expect(pet.pose == .peek && abs(pet.position.x - log.from.x) > 150, "it looks out somewhere else")
            keep(pet.window, "peeking")
            pet.pointer = CGPoint(x: pet.position.x, y: pet.position.y + 18)
            pet.aim()
            timed({ pet.window }, "a click on what shows of it reaches it") { at in
                pet.pressed(at: at)
                pet.released()
                pet.pointer = nil
                expect(pet.pose == .fall && !pet.isMenuOpen, "found, it jumps out")
            }
        }
        at(30.9) { keep(pet.window, "found") }
        at(32.4) { expect(pet.pose == .dance && abs(pet.position.y - floor) < 1, "and dances") }
        ask(.skate, 34)
        at(34.8) { keep(pet.window, "skating") }
        at(40) {
            expect(abs(pet.position.x - log.from.x) > 400,
                   String(format: "it skates %.0f pt; %.3f s of CPU", abs(pet.position.x - log.from.x), cpu() - log.cpu))
        }
        ask(.highFive, 41.4)
        at(42) {
            keep(pet.window, "high-five")
            pet.pressed(at: CGPoint(x: pet.position.x, y: pet.position.y + 40))
            pet.released()
            expect(pet.pose == .spin && !pet.isMenuOpen, "its paw is met")
        }
        at(42.2) { keep(pet.window, "met") }
        ask(.flip, 44.2)
        at(44.5) { keep(pet.window, "flipping") }
        at(45.6) {
            expect(log.seen.contains(.flip) && log.highest - floor > 60 && abs(pet.position.y - floor) < 1,
                   String(format: "it turns over in the air (%.0f high)", log.highest - floor))
        }
        ask(.bath, 46.6)
        at(49.6) {
            expect(pet.pose == .bathe, String(format: "it has a bath; %.3f s of CPU in 3 s", cpu() - log.cpu))
            keep(pet.window, "bath")
        }
        at(52.6) { expect(pet.pose == .shake, "and shakes itself dry") }
        at(54) {
            pet.pressed(at: CGPoint(x: pet.position.x, y: pet.position.y + 30))
            pet.released()
        }
        at(54.5) {
            expect(pet.isMenuOpen && pet.bubbleWindow.isVisible, "a click brings up the menu again")
            keep(pet.bubbleWindow, "menu")
        }
        at(55) {
            log.lines.append("       " + surroundings)
            pet.close()
            log.lines.append(log.failed ? "pet tricks FAILED" : "pet tricks passed")
            try? (log.lines.joined(separator: "\n") + "\n").write(toFile: folder + "/report.txt", atomically: true, encoding: .utf8)
            finished()
        }
        Script(steps.sorted { $0.0 < $1.0 }).play()
    }

    /// Turns one sitting pet hidden, frozen and animated, over and over, and
    /// says what the window server spent on each. Other things on screen cost
    /// the same throughout, so the difference is the pet's.
    public static func compare(windowServer: String, displays: ScreenProviding, scheduler: Scheduling,
                               finished: @escaping @MainActor () -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        let pet = PetWindow(displays: displays, scheduler: scheduler, accent: { .aurora })
        pet.connect(menu: { PetBubble("") }, choose: { _ in })
        func spent() -> Double {
            let ps = Process()
            ps.executableURL = URL(fileURLWithPath: "/bin/ps")
            ps.arguments = ["-o", "time=", "-p", windowServer]
            let out = Pipe()
            ps.standardOutput = out
            try? ps.run()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
                .reduce(0) { $0 * 60 + (Double($1) ?? 0) }
        }
        let names = ["hidden", "frozen", "moving"]
        let rounds = 9, length = 2.4
        // A fresh order each round, so nothing periodic on screen lines up with one.
        let order = (0..<rounds).flatMap { _ in [0, 1, 2].shuffled() }
        @MainActor final class Totals { var used = [0.0, 0.0, 0.0]; var mark = 0.0 }
        let totals = Totals()
        var steps: [(TimeInterval, @MainActor () -> Void)] = [(0.1, { pet.roam(.cat) }), (2.0, { pet.staysPut = true })]
        for turn in 0..<rounds * 3 {
            let start = 3 + Double(turn) * length, state = order[turn]
            steps.append((start, {
                if state == 0 { pet.window.orderOut(nil) } else { pet.window.orderFrontRegardless() }
                pet.drawing.freeze(state != 2)
            }))
            steps.append((start + 0.7, { totals.mark = spent() }))
            steps.append((start + length - 0.05, { totals.used[state] += spent() - totals.mark }))
        }
        steps.append((3.5 + Double(rounds * 3) * length, {
            for (name, used) in zip(names, totals.used) {
                print(String(format: "%@: window server %.0f%% of a core", name,
                             used / (Double(rounds) * (length - 0.75)) * 100))
            }
            pet.close()
            finished()
        }))
        Script(steps.sorted { $0.0 < $1.0 }).play()
    }

    /// Only a long walk, then what it cost. For comparing one way of drawing with another.
    public static func walk(displays: ScreenProviding, scheduler: Scheduling,
                            finished: @escaping @MainActor () -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        let pet = PetWindow(displays: displays, scheduler: scheduler, accent: { .aurora })
        pet.connect(menu: { PetBubble("") }, choose: { _ in })
        func cpu() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
            return seconds(usage.ru_utime) + seconds(usage.ru_stime)
        }
        var start = 0.0
        Script([
            (0.1, { pet.roam(.cat) }),
            (2.0, {
                start = cpu()
                pet.stroll(to: pet.position.x > 700 ? pet.position.x - 600 : pet.position.x + 600)
            }),
            (8.0, {
                print(String(format: "walking: %.3f s of CPU in 6 s, %.1f%% of a core", cpu() - start,
                             (cpu() - start) / 6 * 100))
                pet.close()
                finished()
            }),
        ]).play()
    }

    public static func run(into folder: String, displays: ScreenProviding, scheduler: Scheduling,
                           finished: @escaping @MainActor () -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        @MainActor final class Log {
            var lines: [String] = []
            var frames: [CFTimeInterval] = []
            var chosen: [PetCommand] = []
            var arrived = false
            var failed = false
            var path: [CGPoint] = []
        }
        let log = Log()
        let began = CACurrentMediaTime()
        func note(_ text: String) {
            log.lines.append(String(format: "%5.2fs  %@", CACurrentMediaTime() - began, text))
        }
        func expect(_ holds: Bool, _ text: String) {
            note((holds ? "ok    " : "FAIL  ") + text)
            if !holds { log.failed = true }
        }
        func cpu() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
            return seconds(usage.ru_utime) + seconds(usage.ru_stime)
        }
        /// Who a click at this spot would go to.
        func whoIsAt(_ point: NSPoint) -> String {
            let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
            let (owner, layer) = about(number)
            return "\(owner) layer \(layer); pet \(pet.pose) at \(Int(pet.position.x)),\(Int(pet.position.y)), "
                + "window \(pet.window.frame), ignores \(pet.window.ignoresMouseEvents)"
        }
        func keep(_ window: NSWindow, _ name: String) {
            guard let image = IslandFilm.composite(window),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                return expect(false, "\(name) could be captured: window \(window.windowNumber) at \(window.frame)")
            }
            try? data.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
        }

        let pet = PetWindow(displays: displays, scheduler: scheduler, accent: { .aurora })
        pet.onFrame = { log.frames.append($0) }
        // Four presses are the check's own; any other is a real hand.
        pet.onPress = { note("      pressed at x \(Int($0.x)) y \(Int($0.y))") }
        // Hidden from screen capture otherwise, this one's included.
        pet.window.sharingType = .readOnly
        pet.bubbleWindow.sharingType = .readOnly
        pet.connect(menu: {
            PetBubble("What shall we do?", pages: [
                .init("Play", PetTrick.games), .init("Care", PetTrick.care), .init("Tricks", PetTrick.tricks),
                .init("Help", choices: [.init("Focus 25", "timer", .focus(25)), .init("Go home", "house.fill", .stayHome)]),
            ])
        }, choose: { log.chosen.append($0) })

        var floor: CGFloat = 0
        var walkFrom: CGFloat = 0
        var marked = 0.0
        var steps: [(TimeInterval, @MainActor () -> Void)] = []
        func at(_ time: TimeInterval, _ act: @escaping @MainActor () -> Void) { steps.append((time, act)) }

        at(0.2) { note("      " + surroundings); pet.roam(.cat); expect(pet.window.isVisible, "the pet is on screen") }
        at(0.45) { keep(pet.window, "falling") }
        at(2.0) {
            floor = pet.position.y
            let screen = displays.screens().first
            expect(screen.map { abs(floor - $0.visibleFrame.minY) < 1 } ?? false,
                   "it landed on the floor (y \(Int(floor)))")
            marked = cpu()
            log.frames = []
        }
        for half in 1...6 {
            at(2.0 + Double(half) * 0.5) {
                let now = cpu()
                note(String(format: "      resting (\(pet.pose)): %.3f s of CPU in 0.5 s, %d frames",
                            now - marked, log.frames.count))
                marked = now
                log.frames = []
            }
        }
        at(5.1) { pet.pressed(at: pet.position); pet.released() }
        at(5.9) {
            expect(pet.bubbleWindow.isVisible, "a click brings up what it can do")
            keep(pet.window, "clicked")
            keep(pet.bubbleWindow, "menu")
        }
        at(6.0) { pet.pressed(at: pet.position); pet.released() }
        at(6.2) { expect(!pet.bubbleWindow.isVisible, "a second click puts it away") }
        at(6.3) {
            let grab = CGPoint(x: pet.position.x, y: pet.position.y + 30)
            pet.pressed(at: grab)
            pet.dragged(to: CGPoint(x: grab.x + 20, y: grab.y + 120))
            pet.dragged(to: CGPoint(x: grab.x + 60, y: grab.y + 260))
        }
        at(6.8) {
            expect(pet.position.y > floor + 200, "picked up, it stays in the hand")
            keep(pet.window, "held")
            pet.released()
        }
        at(8.4) { expect(abs(pet.position.y - floor) < 1, "let go, it falls back to the floor") }
        // A flick: the hand is still moving when it lets go.
        var grab = CGPoint.zero
        var toward: CGFloat = 1
        at(8.6) {
            grab = CGPoint(x: pet.position.x, y: pet.position.y + 30)
            toward = pet.position.x > 700 ? -1 : 1
            pet.pressed(at: grab)
        }
        for step in 1...8 {
            at(8.6 + Double(step) * 0.016) {
                pet.dragged(to: CGPoint(x: grab.x + toward * CGFloat(step) * 20, y: grab.y + CGFloat(step) * 16))
            }
        }
        at(8.75) {
            log.path = []
            pet.onFrame = { time in
                log.frames.append(time)
                log.path.append(pet.position)
            }
            pet.released()
        }
        at(11.2) {
            pet.onFrame = { log.frames.append($0) }
            let screen = displays.screens().first { $0.safeAreaTop > 0 } ?? displays.screens().first
            let inside = log.path.allSatisfy {
                $0.x >= (screen?.visibleFrame.minX ?? 0) && $0.x <= (screen?.visibleFrame.maxX ?? 0)
                    && $0.y >= floor - 0.5
            }
            let highest = (log.path.map(\.y).max() ?? floor) - floor
            let across = (log.path.map(\.x).max() ?? 0) - (log.path.map(\.x).min() ?? 0)
            // Down to the floor and up off it again.
            let touched = log.path.firstIndex { $0.y - floor < 0.5 }
            let bounced = touched.map { log.path.dropFirst($0).contains { $0.y - floor > 8 } } ?? false
            expect(highest > 150 && across > 250, String(format: "flicked, it flies (%.0f up, %.0f across)", highest, across))
            expect(bounced, "it bounces where it lands")
            expect(inside && abs(pet.position.y - floor) < 1, "it stays on the screen and ends on the floor")
        }
        // Where a click would go, asked a moment after the pointer arrives, as a hand would.
        at(10.7) {
            pet.pointer = NSPoint(x: pet.position.x, y: pet.position.y + 22)
            pet.aim()
        }
        at(11.35) {
            guard let body = pet.pointer else { return }
            expect(reaches(pet.window, at: body),
                   "a click on the pet reaches it: \(whoIsAt(body))")
            pet.pointer = NSPoint(x: pet.window.frame.minX + 4, y: pet.window.frame.maxY - 4)
            pet.aim()
        }
        at(11.6) {
            guard let beside = pet.pointer else { return }
            expect(!reaches(pet.window, at: beside),
                   "a click in the empty corner of its window goes through")
            pet.pointer = nil
        }
        // A file, read from a private pasteboard as a drop would read it.
        at(11.6) {
            let handle = pet.window.contentView
            expect(handle?.registeredDraggedTypes.contains(.fileURL) == true
                   && handle?.subviews.allSatisfy { $0.registeredDraggedTypes.isEmpty } == true,
                   "the pet, not its drawing, is what takes a dragged file")
            let board = NSPasteboard(name: NSPasteboard.Name("dev.therim.petcheck"))
            board.clearContents()
            board.writeObjects([URL(fileURLWithPath: folder + "/notes.txt") as NSURL])
            let files = PetHandle.files(on: board)
            board.releaseGlobally()
            log.chosen = []
            expect(files.count == 1 && pet.dropped(files) && log.chosen == [.shelve(files)],
                   "a dropped file is passed on to the shelf")
        }
        at(12.1) { keep(pet.window, "carrying") }
        at(12.3) { expect(claudeWatchWorks(folder, note: note), "Claude's records are read as expected") }
        at(12.90) {
            walkFrom = pet.position.x
            log.frames = []
            marked = cpu()
            pet.stroll(to: walkFrom > 600 ? walkFrom - 400 : walkFrom + 400)
            note("      walking from x \(Int(walkFrom)), pose \(pet.pose)")
        }
        for half in 1...5 {
            at(13.50 + Double(half) * 0.5) {
                note("      x \(Int(pet.position.x)) y \(Int(pet.position.y)) \(pet.pose), "
                     + "\(log.frames.count) frames, bubble \(pet.bubbleWindow.isVisible)")
            }
        }
        // Mid-walk, the window covers the path: only the pet itself may take a click.
        at(13.3) {
            pet.pointer = NSPoint(x: pet.position.x, y: pet.position.y + 22)
            pet.aim()
        }
        at(14.0) {
            // Where the pet is now: it has walked on since the pointer arrived.
            let body = NSPoint(x: pet.position.x, y: pet.position.y + 22)
            expect(reaches(pet.window, at: body),
                   "a walking pet can be clicked: \(whoIsAt(body))")
            pet.pointer = NSPoint(x: pet.position.x + (walkFrom > 600 ? -150 : 150), y: pet.position.y + 22)
            pet.aim()
        }
        at(14.2) {
            guard let ahead = pet.pointer else { return }
            expect(!reaches(pet.window, at: ahead),
                   "clicks on its path go through")
            pet.pointer = nil
        }
        at(14.30) { keep(pet.window, "walk1") }
        at(14.45) { keep(pet.window, "walk2") }
        at(16.50) {
            let moved = abs(pet.position.x - walkFrom)
            expect(moved > 100, String(format: "it walked %.0f pt in 3 s", moved))
            let gaps = zip(log.frames.dropFirst(), log.frames).map { $0 - $1 }.sorted()
            if let median = gaps.dropFirst(gaps.count / 2).first, let worst = gaps.last {
                note(String(format: "      %d frames, median %.1f ms, 99th %.1f ms, worst %.1f ms",
                            gaps.count + 1, median * 1000, gaps[gaps.count * 99 / 100] * 1000, worst * 1000))
            }
            note(String(format: "      walking cost %.3f s of CPU in 3 s", cpu() - marked))
        }
        at(16.60) { pet.say(PetBubble("Claude finished in website!", [.init("Resume", "terminal.fill", .dismiss)])) }
        at(17.20) { keep(pet.bubbleWindow, "notice"); keep(pet.window, "attending") }
        at(17.40) {
            log.frames = []
            note("      sent home")
            pet.goHome {
                log.arrived = true
                note("      it arrived home after \(log.frames.count) frames")
            }
        }
        at(18.60) { expect(log.arrived && !pet.window.isVisible, "gone home, its window is put away") }
        at(18.80) {
            pet.close()
            note(log.failed ? "pet check FAILED" : "pet check passed")
            try? (log.lines.joined(separator: "\n") + "\n")
                .write(toFile: folder + "/report.txt", atomically: true, encoding: .utf8)
            finished()
        }
        // Each step waits for the one before, so a slow capture delays the rest
        // instead of bunching them. Exact timers, unlike the app's own.
        Script(steps.sorted { $0.0 < $1.0 }).play()
    }

    /// The real watcher, against this Mac's records (counts only) and then a
    /// made-up one that goes from busy to finished.
    private static func claudeWatchWorks(_ folder: String, note: (String) -> Void) -> Bool {
        let real = SystemAgentWatch().status()
        note("      Claude sessions written in the last 10 min: \(real.count), busy: \(real.filter(\.isWorking).count)")
        let home = URL(fileURLWithPath: folder + "/agent-home")
        defer { try? FileManager.default.removeItem(at: home) }
        let project = home.appendingPathComponent(".claude/projects/example")
        let record = project.appendingPathComponent("\(UUID().uuidString).jsonl")
        let busy = #"{"type":"user","cwd":"/work/example","message":{}}"# + "\n"
            + #"{"type":"assistant","message":{"stop_reason":"tool_use"}}"# + "\n"
        let done = busy + #"{"type":"assistant","message":{"stop_reason":"end_turn"}}"# + "\n"
            + #"{"type":"system"}"# + "\n"
        let watch = SystemAgentWatch(home: home)
        do {
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            try busy.write(to: record, atomically: false, encoding: .utf8)
            let before = watch.status()
            try done.write(to: record, atomically: false, encoding: .utf8)
            let after = watch.status()
            return before.map(\.isWorking) == [true] && after.map(\.isWorking) == [false]
                && after.first?.session.project == "example"
        } catch {
            note("      could not write the made-up record: \(error)")
            return false
        }
    }
}
#endif
