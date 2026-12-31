#if RIM_DEBUG_HOOKS
import AppKit
import RimCore
import RimModules
import RimShells
import RimSystem

/// Uses each feature on this Mac through the same wiring as the app and looks
/// at what the Mac did. Settings, to-dos and the clipboard are stand-ins, and
/// the volume, mute, brightness and output are put back. Command line only.
@MainActor
enum LiveCheck {
    private final class Scratch: EnablementStore, PreferenceStore {
        var enabled: Set<String>
        init(_ enabled: Set<String>) { self.enabled = enabled }
        func string(_ key: String) -> String? { nil }
        func set(_ value: String, for key: String) {}
    }

    private final class Findings {
        var lines: [String] = [], failed = false
        var huds: [HUDState] = [], privacy: [Bool] = [], opened: [IslandBrain.Tab] = [], finished: [String] = []
        func expect(_ holds: Bool, _ text: String) {
            lines.append((holds ? "ok    " : "FAIL  ") + text)
            if !holds { failed = true }
        }
        func note(_ text: String) { lines.append("      " + text) }
    }

    static func run(into folder: String) -> Bool {
        let files = FileManager.default, found = Findings()
        try? files.createDirectory(atPath: folder, withIntermediateDirectories: true)
        func wait(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
        }

        // Left out: what would ask for a permission or read the user's own
        // clipboard, and the pet, which has checks of its own.
        let on: [ModuleID] = [ScreenShareGuard.id, SceneController.id, IslandHUD.id, FocusTimer.id, KeepAwake.id,
                              PowerStatus.id, SystemMonitor.id, FileShelf.id, JumpBack.id, TodoList.id, OutputWatch.id,
                              Reminders.id]
        let scratch = Scratch(Set(on.map(\.rawValue))), services = Composition.services()
        let (registry, actions) = Composition.build(services: services, enablement: scratch,
                                                    preferences: Preferences(store: scratch), dayBook: NoDayBook())
        let store = services.store
        let ears = [
            services.bus.subscribe(HUDRequested.self) { if let hud = $0.hud { found.huds.append(hud) } },
            services.bus.subscribe(PrivacyChanged.self) { found.privacy.append($0.isScreenShared) },
            services.bus.subscribe(IslandOpenRequested.self) { found.opened.append($0.tab) },
            services.bus.subscribe(AgentFinished.self) { found.finished.append($0.session.project) },
        ]
        registry.reconcile()
        wait(2.5)
        for id in on { found.expect(registry.state(of: id) == .running, "\(id) runs") }

        sound(found, wait, registry)
        brightness(found, wait)

        // Keep awake, scenes, focus and privacy
        actions.perform(.toggleKeepAwake)
        found.expect(LiveTouch.isHoldingAwake(), "Keep Awake holds the display awake, says macOS")
        actions.perform(.toggleKeepAwake)
        found.expect(!LiveTouch.isHoldingAwake(), "and lets go")
        actions.perform(.scene(.deepWork))
        found.expect(LiveTouch.isHoldingAwake() && store.activities.contains { $0.id == FocusTimer.activityID },
                     "Deep Work keeps awake and starts the timer")
        actions.perform(.scene(.deepWork))
        found.expect(!LiveTouch.isHoldingAwake() && store.activities.isEmpty, "and ends both")
        let island = NSApp.windows.filter { $0.isVisible && $0.level.rawValue > NSWindow.Level.normal.rawValue }
        found.expect(!island.isEmpty, "the island is on screen")
        actions.perform(.scene(.present))
        wait(0.3)
        found.expect(store.isScreenShared && !island.contains(where: \.isVisible), "Present hides the island")
        actions.perform(.scene(.present))
        wait(0.3)
        found.expect(!store.isScreenShared && island.allSatisfy(\.isVisible), "and brings it back")
        found.expect(island.allSatisfy { $0.sharingType == .none }, "the island is left out of screen sharing")

        // Shortcuts, as macOS delivers them
        let bound = services.hotkeys.bindings.count
        found.expect(bound == 2 && services.hotkeys.unavailable.isEmpty, "\(bound) shortcuts are ours")
        (found.privacy, found.opened) = ([], [])
        for id in 1...UInt32(max(1, bound)) { LiveTouch.pressShortcut(id) }
        wait(0.3)
        found.expect(found.privacy.contains(true), "the privacy shortcut hides everything")
        for id in 1...UInt32(max(1, bound)) { LiveTouch.pressShortcut(id) }
        wait(0.3)
        found.expect(!store.isScreenShared && found.opened.contains(.today), "pressed again it shows it; the to-do one opens Today")

        links(found, wait, registry, actions)
        shelf(found, wait, store, actions, folder)
        clipboard(found, wait, services)
        jump(found, registry)
        agents(found, wait, services, folder)

        // Readings
        let power = SystemPowerSource().battery(), report = tool("/usr/bin/pmset", ["-g", "batt"])
        found.expect(power.map { report.contains("\(Int(($0.level * 100).rounded()))%") } ?? !report.contains("InternalBattery"),
                     "the battery level matches macOS's own")
        found.expect(power.map { $0.onPower == report.contains("AC Power") } ?? true, "and so does the plug")
        found.expect(actions.model.data().cpu.map { (0...1).contains($0) } == true, "the processor load reads")
        let book = DayBookFile(support: URL(fileURLWithPath: folder).appendingPathComponent("book"))
        book.save(DayBook(todos: [Todo("Tea")], note: "hello"))
        found.expect(book.load()?.todos.first?.text == "Tea" && book.load()?.note == "hello", "to-dos survive a restart")
        let probe = SystemPermissionProbe()
        for permission in [Permission.accessibility, .calendar] { found.note("\(permission.rawValue): \(probe.status(of: permission))") }

        ears.forEach { $0.cancel() }
        registry.stopAll()
        wait(0.3)
        found.expect(!island.contains(where: \.isVisible) && services.hotkeys.bindings.isEmpty, "everything stops cleanly")
        let text = found.lines.joined(separator: "\n") + "\n" + (found.failed ? "live check FAILED\n" : "live check passed\n")
        try? text.write(toFile: "\(folder)/report.txt", atomically: true, encoding: .utf8)
        return !found.failed
    }

    private typealias Wait = (TimeInterval, () -> Bool) -> Void

    private static func sound(_ found: Findings, _ wait: Wait, _ registry: ModuleRegistry) {
        let audio = CoreAudioSystem(), before = LiveTouch.volumes(), muted = LiveTouch.isMuted()
        found.huds = []
        let level = before.values.first ?? 0, target = level > 0.5 ? level - 0.06 : level + 0.06
        if LiveTouch.set(volumes: before.mapValues { _ in target }) {
            wait(1.5) { found.huds.contains { $0.kind == .volume } }
            let shown = found.huds.last { $0.kind == .volume }?.level ?? -1
            found.expect(abs(shown - Double(target)) < 0.03 || muted == true, String(format: "the volume shows: %.2f for %.2f", shown, target))
            LiveTouch.set(volumes: before)
        } else {
            found.note("this output has no volume control")
        }
        wait(0.4) { false }
        guard !audio.processes().contains(where: { $0.isPlaying && $0.pid != audio.ownPID }) else {
            return found.note("something is playing, so mute and outputs were left alone")
        }
        if let muted {
            found.huds = []
            LiveTouch.set(muted: !muted)
            wait(1.5) { !found.huds.isEmpty }
            found.expect(found.huds.last?.text == (muted ? "Volume" : "Muted"), "mute shows: \(found.huds.last?.text ?? "nothing")")
            LiveTouch.set(muted: muted)
            wait(0.4) { false }
        }
        guard let watch = registry.instance(of: OutputWatch.id) as? OutputWatch,
              let home = watch.outputs.first(where: \.isCurrent) else { return found.expect(false, "no current output") }
        for output in watch.outputs where !output.isCurrent {
            found.huds = []
            watch.choose(output.id)
            wait(2) { found.huds.contains { $0.kind == .device } }
            found.expect(audio.defaultOutput()?.uid == output.id, "sound can move to \(output.name)")
            found.expect(found.huds.contains { $0.kind == .device && $0.text == output.name }, "and the island says so")
            watch.choose(home.id)
            wait(1.5) { audio.defaultOutput()?.uid == home.id }
        }
        found.expect(audio.defaultOutput()?.uid == home.id, "sound is back where it was")
        found.expect(LiveTouch.volumes() == before && LiveTouch.isMuted() == muted, "so are volume and mute")
    }

    private static func brightness(_ found: Findings, _ wait: Wait) {
        guard let before = SystemBrightness().level() else { return found.note("no built-in display") }
        found.huds = []
        let target = before > 0.5 ? before - 0.0625 : before + 0.0625
        guard LiveTouch.set(brightness: target) else { return found.note("brightness cannot be set") }
        wait(1.5) { found.huds.contains { $0.kind == .brightness } }
        let shown = found.huds.last { $0.kind == .brightness }?.level ?? -1
        found.expect(abs(shown - target) < 0.04, String(format: "the brightness shows: %.2f for %.2f", shown, target))
        LiveTouch.set(brightness: before)
        wait(1) { false }
        found.expect(abs((SystemBrightness().level() ?? -1) - before) < 0.02, "and is put back")
    }

    private static func links(_ found: Findings, _ wait: Wait, _ registry: ModuleRegistry, _ actions: PanelActions) {
        var asked = 0
        actions.openSettings = { asked += 1 }
        func follow(_ address: String) { if let url = URL(string: address) { actions.open(url) } }
        let store = registry.services.store
        follow("boopnook://awake/on")
        found.expect(LiveTouch.isHoldingAwake(), "boopnook://awake/on")
        follow("boopnook://awake/off")
        found.expect(!LiveTouch.isHoldingAwake(), "boopnook://awake/off")
        follow("boopnook://focus/25")
        found.expect(store.activities.first?.title.hasPrefix("Focus 2") == true, "boopnook://focus/25")
        follow("boopnook://focus/stop")
        found.expect(store.activities.isEmpty, "boopnook://focus/stop")
        follow("boopnook://todo?text=Buy%20milk")
        found.expect((registry.instance(of: TodoList.id) as? TodoList)?.visible.first?.text == "Buy milk", "boopnook://todo")
        for tab in IslandBrain.Tab.pages {
            found.opened = []
            follow("boopnook://open/\(tab.rawValue)")
            wait(0.35) { false }
            found.expect(found.opened == [tab], "boopnook://open/\(tab.rawValue)")
        }
        follow("boopnook://settings")
        found.expect(asked == 1, "boopnook://settings")
    }

    private static func shelf(_ found: Findings, _ wait: Wait, _ store: StateStore, _ actions: PanelActions, _ folder: String) {
        let file = URL(fileURLWithPath: folder).appendingPathComponent("parked.txt")
        try? Data("x".utf8).write(to: file)
        actions.perform(.dropFiles([file]))
        found.expect(store.shelf.map(\.url) == [file], "a file parks on the shelf")
        found.expect(NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: [file]) == true, "AirDrop will take it")
        if let id = store.shelf.first?.id { actions.perform(.removeFile(id)) }
        found.expect(store.shelf.isEmpty && FileManager.default.fileExists(atPath: file.path), "leaving the shelf leaves the file")
    }

    /// On a board of its own; the user's is not looked at.
    private static func clipboard(_ found: Findings, _ wait: Wait, _ services: CoreServices) {
        let board = NSPasteboard(name: NSPasteboard.Name("dev.therim.check"))
        defer { board.releaseGlobally() }
        board.clearContents()
        let registry = ModuleRegistry(services: services, enablement: Scratch([]))
        registry.register(ClipboardVault.self) {
            ClipboardVault(context: $0, pasteboard: SystemPasteboard(board: board), cleansLinks: { true })
        }
        registry.setEnabled(ClipboardVault.id, true)
        func copy(_ text: String, marked: String? = nil) {
            board.clearContents()
            board.setString(text, forType: .string)
            if let marked { board.setString("", forType: NSPasteboard.PasteboardType(marked)) }
            wait(1.5) { false }
        }
        let store = services.store
        copy("hello")
        found.expect(store.clips.map(\.text) == ["hello"], "a copy is kept")
        copy("hunter2", marked: "org.nspasteboard.ConcealedType")
        found.expect(store.clips.map(\.text) == ["hello"], "a password is not")
        copy("https://example.com/a?id=1&utm_source=x")
        found.expect(board.string(forType: .string) == "https://example.com/a?id=1", "a link is cleaned")
        if let first = store.clips.last { (registry.instance(of: ClipboardVault.id) as? ClipboardVault)?.copy(first.id) }
        found.expect(board.string(forType: .string) == "hello", "an old one comes back")
        registry.stopAll()
    }

    /// Counts and tool names only: no app the user was in, no project.
    private static func jump(_ found: Findings, _ registry: ModuleRegistry) {
        guard let list = (registry.instance(of: JumpBack.id) as? JumpBack)?.list() else { return found.expect(false, "no jump list") }
        found.expect(!list.recent.isEmpty, "\(list.recent.count) recent apps")
        found.expect(list.tools.allSatisfy { $0.bundleID != nil || $0.web != nil }, "each tool leads somewhere")
        found.note(list.tools.map { "\($0.name): \($0.bundleID == nil ? "web" : "app")" }.joined(separator: ", "))
        var isFolder: ObjCBool = false
        found.expect(list.sessions.allSatisfy { FileManager.default.fileExists(atPath: $0.folder, isDirectory: &isFolder) },
                     "\(list.sessions.count) sessions, each in a folder that exists")
        found.note("\(list.sessions.filter(\.canResume).count) can be resumed")
    }

    /// A made-up session, in a home folder of its own.
    private static func agents(_ found: Findings, _ wait: Wait, _ services: CoreServices, _ folder: String) {
        let home = URL(fileURLWithPath: folder).appendingPathComponent("home")
        try? FileManager.default.removeItem(at: home)
        let project = home.appendingPathComponent(".claude/projects/-tmp-tea")
        try? FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let record = project.appendingPathComponent(UUID().uuidString.lowercased() + ".jsonl")
        let asked = #"{"type":"user","cwd":"/tmp/tea","message":{"role":"user"}}"# + "\n"
        let answered = #"{"type":"assistant","cwd":"/tmp/tea","message":{"stop_reason":"end_turn"}}"# + "\n"
        try? Data(asked.utf8).write(to: record)
        var ahead: TimeInterval = 0
        let registry = ModuleRegistry(services: services, enablement: Scratch([]))
        registry.register(AgentAlerts.self) {
            AgentAlerts(context: $0, watcher: SystemAgentWatch(home: home), now: { Date().addingTimeInterval(ahead) })
        }
        registry.setEnabled(AgentAlerts.id, true)
        found.huds = []
        ahead = 60
        try? Data((asked + answered).utf8).write(to: record)
        wait(7) { !found.finished.isEmpty }
        found.expect(found.finished == ["tea"] && found.huds.contains { $0.text == "Claude finished in tea" },
                     "a Claude session that ends is announced")
        registry.stopAll()
        found.note("\(SystemAgentWatch().status().filter(\.isWorking).count) real sessions at work now")
    }

    private static func tool(_ path: String, _ arguments: [String]) -> String {
        let task = Process(), pipe = Pipe()
        (task.executableURL, task.arguments, task.standardOutput) = (URL(fileURLWithPath: path), arguments, pipe)
        guard (try? task.run()) != nil else { return "" }
        return String(decoding: (try? pipe.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
    }
}
#endif
