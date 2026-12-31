#if RIM_DEBUG_HOOKS
import AppKit
import RimCore
import RimModules
import RimSystem

/// Uses what needs a permission, where it has been given. Open it with
/// `open -n`, or macOS asks about the terminal instead of Boopnook. Command line only.
@MainActor
enum GrantCheck {
    private final class Scratch: EnablementStore { var enabled: Set<String> = [] }

    /// `window` is a program that shows one resizable window and comes to the front.
    static func run(into folder: String, window: String, asking: [Permission]) -> Bool {
        var lines: [String] = [], failed = false
        func save() {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? (lines.joined(separator: "\n") + "\n").write(toFile: "\(folder)/report.txt", atomically: true, encoding: .utf8)
        }
        func expect(_ holds: Bool, _ text: String) {
            lines.append((holds ? "ok    " : "FAIL  ") + text)
            if !holds { failed = true }
            save()
        }
        func wait(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
        }
        let services = Composition.services(), registry = ModuleRegistry(services: services, enablement: Scratch())
        let probe = SystemPermissionProbe()
        // Only whoever is at the Mac can answer.
        for permission in asking where probe.status(of: permission) != .granted {
            probe.request(permission)
            wait(28) { probe.status(of: permission) == .granted }
        }
        for permission in [Permission.accessibility, .calendar] {
            lines.append("      \(permission.rawValue): \(probe.status(of: permission))")
        }
        save()

        if probe.status(of: .calendar) == .granted {
            registry.register(Agenda.self) { Agenda(context: $0, source: SystemCalendar()) }
            registry.setEnabled(Agenda.id, true)
            // How many, and never which.
            let count = (registry.instance(of: Agenda.id) as? Agenda)?.upcoming.count
            expect(registry.state(of: Agenda.id) == .running && count != nil, "the calendar reads: \(count ?? -1) in the next day")
        }

        volume(services, registry, expect, wait)

        if probe.status(of: .accessibility) == .granted {
            let screens = SystemScreens(), controller = AXWindowController()
            registry.register(WindowSnapper.self) { WindowSnapper(context: $0, windows: controller, displays: screens) }
            registry.setEnabled(WindowSnapper.id, true)
            expect(registry.state(of: WindowSnapper.id) == .running, "Window Snapper runs")
            let task = Process()
            task.executableURL = URL(fileURLWithPath: window)
            try? task.run()
            /// Nothing is moved unless it is the test window that would move.
            func isOurs() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == task.processIdentifier }
            wait(4) { isOurs() && controller.focusedWindowFrame() != nil }
            if let snapper = registry.instance(of: WindowSnapper.id) as? WindowSnapper, isOurs(),
               let before = controller.focusedWindowFrame(), let screen = screens.screens().first(where: \.isPrimary) {
                for zone in SnapZone.allCases {
                    guard isOurs() else { expect(false, "stopped: another app came to the front"); break }
                    let target = Coordinates.flip(SnapGeometry.target(for: zone, in: screen.visibleFrame),
                                                  primaryHeight: screen.frame.height)
                    let moved = snapper.snap(zone)
                    wait(0.25)
                    let now = controller.focusedWindowFrame() ?? .zero
                    let off = [now.minX - target.minX, now.minY - target.minY, now.width - target.width, now.height - target.height]
                        .map(abs).max() ?? 0
                    expect(moved && off <= 2, "\(zone.title)\(off <= 2 ? "" : ": \(now) for \(target)")")
                }
                if isOurs() {
                    let restored = snapper.restore()
                    wait(0.25)
                    expect(restored && controller.focusedWindowFrame() == before, "put back where it was")
                }
            } else {
                expect(false, "the test window did not come to the front")
            }
            if task.isRunning { task.terminate() }
        }
        registry.stopAll()
        lines.append(failed ? "grant check FAILED" : "grant check passed, for what is granted")
        save()
        return !failed
    }

    /// Turns down the test player and nothing else.
    private static func volume(_ services: CoreServices, _ registry: ModuleRegistry, _ expect: (Bool, String) -> Void,
                               _ wait: (TimeInterval, () -> Bool) -> Void) {
        let id = "dev.therim.testplayer", audio = CoreAudioSystem()
        guard audio.processes().contains(where: { $0.appID == id && $0.isPlaying }) else { return }
        registry.register(AudioRouter.self) {
            AudioRouter(context: $0, system: audio, factory: ProcessTapEngineFactory(scheduler: $0.scheduler))
        }
        registry.setEnabled(AudioRouter.id, true)
        guard let router = registry.instance(of: AudioRouter.id) as? AudioRouter else { return expect(false, "Per-app Volume runs") }
        func status() -> AudioApp.Status? { router.apps().first { $0.id == id }?.status }
        expect(status() == .untouched, "a playing app is listed, untouched")
        router.setVolume(0.4, for: id)
        wait(10) { status() == .adjusted }
        expect(status() == .adjusted, "its level is applied (\(status().map { "\($0)" } ?? "gone"))")
        router.setVolume(1, for: id)
        wait(6) { router.activeSpecs.isEmpty }
        expect(router.activeSpecs.isEmpty, "back at 100% it is let go")
    }
}
#endif
