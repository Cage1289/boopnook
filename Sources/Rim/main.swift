import AppKit
import RimCore
import RimModules
import RimShells
import RimSystem

/// Keeps nothing, for checks.
@MainActor
final class NoDayBook: DayBookStore {
    func load() -> DayBook? { nil }
    func save(_ book: DayBook) {}
}

/// Checks the composition without enabling anything, prompting or showing UI.
@MainActor
func selfTest() -> Int32 {
    final class Nothing: EnablementStore, PreferenceStore {
        var enabled: Set<String> = []
        func string(_ key: String) -> String? { nil }
        func set(_ value: String, for key: String) {}
    }
    let registry = Composition.build(services: Composition.services(), enablement: Nothing(),
                                     preferences: Preferences(store: Nothing()), dayBook: NoDayBook()).registry
    registry.reconcile()
    var failures: [String] = []
    for module in registry.modules {
        let needs = module.requiredPermissions.map(\.rawValue).sorted().joined(separator: ",")
        print("\(module.id.rawValue): needs [\(needs)] idle: \(module.estimatedIdleCost)")
        if registry.instance(of: module.id) != nil { failures.append("\(module.id) was created while disabled") }
    }
    let chords = Composition.defaultChords.map(\.1)
    if Set(chords).count != chords.count { failures.append("two default shortcuts collide") }
    for module in registry.modules where FeatureGuide.lines[module.id] == nil && !PanelModel.unlisted.contains(module.id) {
        failures.append("\(module.id) is not explained in Settings")
    }
    if registry.services.permissions.pollingInterval != nil { failures.append("polling with nothing enabled") }
    // To-dos saved under the app's first name come along, and never replace newer ones.
    let support = FileManager.default.temporaryDirectory.appendingPathComponent("rename-\(UUID().uuidString)")
    let before = support.appendingPathComponent("Rim")
    func leave(_ text: String) {
        try? FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        try? JSONEncoder().encode(DayBook(todos: [Todo(text)], note: "")).write(to: before.appendingPathComponent("daybook.json"))
    }
    leave("Tea")
    if DayBookFile(support: support).load()?.todos.first?.text != "Tea" { failures.append("to-dos were lost in the rename") }
    leave("Old")
    if DayBookFile(support: support).load()?.todos.first?.text != "Tea" { failures.append("older to-dos replaced newer ones") }
    try? FileManager.default.removeItem(at: support)
    for failure in failures { print("FAIL: \(failure)") }
    print(failures.isEmpty ? "selftest passed" : "selftest failed")
    return failures.isEmpty ? 0 : 1
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var registry: ModuleRegistry?
    private var menuBar: MenuBarShell?
    private var windows: SettingsWindows?
    private var actions: PanelActions?
    /// Links that arrive before the app has finished starting.
    private var waiting: [URL] = []
    private var systemEvents: Lease?

    /// Set by `--smoke`: open the panel once, write what happened, quit.
    var smokeReport: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        var preferences = Preferences(store: DefaultsPreferences())
        var enablement: EnablementStore = DefaultsEnablement()
        var dayBook: DayBookStore = DayBookFile()
        #if RIM_DEBUG_HOOKS
        if smokeReport != nil {
            // Nothing saved is read or changed. The clipboard module starts empty
            // and records nothing that was copied before it.
            final class Scratch: EnablementStore, PreferenceStore {
                var enabled = DefaultsEnablement(defaults: UserDefaults(suiteName: "dev.therim.smoke")!).enabled
                    .union(["audio-router", "window-snapper", "clipboard", "jump-back", "pet", "agent-alerts"])
                func string(_ key: String) -> String? { nil }
                func set(_ value: String, for key: String) {}
            }
            let scratch = Scratch()
            preferences = Preferences(store: scratch)
            enablement = scratch
            dayBook = NoDayBook()
        }
        #endif
        if smokeReport == nil { offerNewFeatures(to: enablement) }
        let (registry, actions) = Composition.build(services: Composition.services(), enablement: enablement,
                                                    preferences: preferences, dayBook: dayBook)
        self.registry = registry
        self.actions = actions
        let windows = SettingsWindows(actions: actions, displays: SystemScreens(), shortcuts: Composition.shortcuts)
        self.windows = windows
        menuBar = MenuBarShell(actions: actions)
        menuBar?.onWelcome = { [weak windows] in windows?.showWelcome() }
        let services = registry.services
        systemEvents = SystemEvents.observe(
            wake: {
                services.permissions.refresh()
                // A tap can be left dead by sleep without saying so.
                services.taps.reinstall()
            },
            accessibilityChanged: { services.permissions.refresh() })
        registry.reconcile()
        for url in waiting { actions.open(url) }
        waiting = []
        if smokeReport == nil, !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            windows.showWelcome()
        }
        #if RIM_DEBUG_HOOKS
        if let smokeReport {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                MainActor.assumeIsolated {
                    var report = self?.menuBar?.smokeTest() ?? "no menu bar\n"
                    report += self?.windows?.smokeTest() ?? "no windows\n"
                    report += Self.historyCheck(registry)
                    report += Self.jumpCheck(registry)
                    for module in registry.modules where registry.isEnabled(module.id) {
                        report += "\(module.id): \(registry.state(of: module.id))\n"
                    }
                    try? report.write(toFile: smokeReport, atomically: true, encoding: .utf8)
                    NSApp.terminate(nil)
                }
            }
        }
        #endif
    }

    /// Things that need no permission and record nothing by themselves are
    /// switched on once for someone who was here before they existed.
    private func offerNewFeatures(to enablement: EnablementStore) {
        let defaults = UserDefaults.standard
        var offered = Set(defaults.stringArray(forKey: "offeredFeatures") ?? [])
        if defaults.bool(forKey: "offeredRoamingPet") { offered.insert(PetCompanion.id.rawValue) }
        let new = Set([PetCompanion.id, TodoList.id, OutputWatch.id, Reminders.id].map(\.rawValue)).subtracting(offered)
        guard !new.isEmpty else { return }
        enablement.enabled.formUnion(new)
        defaults.set(offered.union(new).sorted(), forKey: "offeredFeatures")
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let actions else { return waiting += urls }
        for url in urls { actions.open(url) }
    }

    #if RIM_DEBUG_HOOKS
    /// Counts only: the report names no app you were in and no project.
    private static func jumpCheck(_ registry: ModuleRegistry) -> String {
        guard let jump = registry.instance(of: JumpBack.id) as? JumpBack else { return "jump: not running\n" }
        let start = Date()
        let list = jump.list()
        let took = Int(Date().timeIntervalSince(start) * 1000)
        return "jump: \(list.recent.count) recent apps, tools \(list.tools.map(\.name)), "
            + "\(list.sessions.count) sessions, \(list.sessions.filter(\.canResume).count) resumable, \(took) ms\n"
    }

    /// Opens the history as the shortcut does, then presses escape in it.
    private static func historyCheck(_ registry: ModuleRegistry) -> String {
        guard let vault = registry.instance(of: ClipboardVault.id) as? ClipboardVault else {
            return "history: clipboard module not running\n"
        }
        let bound = registry.services.hotkeys.bindings.contains { $0.chord == ClipboardVault.historyChord }
        vault.toggleHistory()
        let window = NSApp.windows.first { $0.isKeyWindow }
        var report = "history shortcut registered: \(bound)\n"
            + "history shown: \(vault.isShowingHistory), takes the keyboard: \(window != nil)\n"
        if let window, let escape = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) {
            window.sendEvent(escape)
            report += "escape closes it: \(!vault.isShowingHistory)\n"
        }
        if vault.isShowingHistory { vault.toggleHistory() }
        return report
    }
    #endif

    func applicationWillTerminate(_ notification: Notification) {
        registry?.stopAll()
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
func value(after flag: String) -> String? {
    arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
}

if arguments.contains("--selftest") {
    exit(selfTest())
}
#if RIM_DEBUG_HOOKS
/// Reads and drives the test player through the real helper, never anything else.
@MainActor
func mediaCheck(helper: String, picture: String) {
    final class Scratch: EnablementStore { var enabled: Set<String> = [] }
    let services = Composition.services()
    let registry = ModuleRegistry(services: services, enablement: Scratch())
    registry.register(NowPlayingFeed.self) {
        NowPlayingFeed(context: $0, players: SystemPlayerEvents(), audio: CoreAudioSystem(),
                       center: SystemMediaCenter(helper: URL(fileURLWithPath: helper)))
    }
    registry.setEnabled(NowPlayingFeed.id, true)
    let store = services.store
    var failed = false
    func expect(_ holds: Bool, _ text: String) {
        print((holds ? "ok    " : "FAIL  ") + text)
        if !holds { failed = true }
    }
    func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    wait(3)
    guard let feed = registry.instance(of: NowPlayingFeed.id) as? NowPlayingFeed,
          let first = store.nowPlaying, first.title.hasPrefix("Boopnook test") else {
        print("FAIL  the test player is not what is current, so nothing was sent")
        exit(1)
    }
    print("      \(first.title) by \(first.artist), \(first.source) (\(first.appID ?? "-")), "
          + "\(first.duration ?? 0) s, cover \(first.artwork?.data.count ?? 0) bytes")
    expect(first.isPlaying && first.artwork != nil && feed.canSeek, "playing, with its cover, and can be moved")
    expect(SnapshotRenderer.write(track: first, to: picture), "the island draws it")
    feed.control(.playPause)
    wait(1.5)
    expect(store.nowPlaying?.isPlaying == false, "paused, and stays paused")
    feed.control(.playPause)
    wait(1.5)
    expect(store.nowPlaying?.isPlaying == true, "resumed")
    feed.control(.seek(40))
    wait(1.5)
    let at = store.nowPlaying?.elapsed(at: Date()) ?? 0
    expect(at > 40 && at < 44, String(format: "moved to 40 s (now %.1f)", at))
    feed.control(.next)
    wait(1.5)
    expect(store.nowPlaying?.title == "Boopnook test tone 2", "skipped to the next")
    registry.stopAll()
    exit(failed ? 1 : 0)
}
if let helper = value(after: "--media-check"), let picture = value(after: "--picture") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    mediaCheck(helper: helper, picture: picture)
}
if let path = value(after: "--snapshot") {
    let ok = SnapshotRenderer.write(to: path, scene: value(after: "--scene") ?? "all",
                                    hasNotch: !arguments.contains("--no-notch"),
                                    accent: value(after: "--accent").flatMap(AccentTheme.init) ?? .aurora)
    exit(ok ? 0 : 1)
}
if let folder = value(after: "--film") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    IslandFilm.run(into: folder, scheduler: TimerScheduler(),
                   savesFrames: !arguments.contains("--time-only")) { exit(0) }
    application.run()
}
if let folder = value(after: "--site-art") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    SiteArt.write(into: folder) { exit(0) }
    application.run()
}
if let reel = value(after: "--promo"), let folder = value(after: "--into") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    Promo.film(reel, into: folder) { exit(0) }
    application.run()
}
if let folder = value(after: "--look-sheet") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    LookSheet.write(into: folder) { exit(0) }
    application.run()
}
if let folder = value(after: "--pet-sheet") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    PetSheet.write(into: folder, only: value(after: "--only")?.split(separator: ",").map(String.init) ?? []) { exit(0) }
    application.run()
}
if let folder = value(after: "--pet-games"), let sill = value(after: "--sill") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    PetCheck.games(into: folder, sill: sill, climbOnly: arguments.contains("--climb-only"),
                   displays: SystemScreens(), scheduler: TimerScheduler()) { exit(0) }
    application.run()
}
if let folder = value(after: "--pet-tricks") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    PetCheck.tricks(into: folder, displays: SystemScreens(), scheduler: TimerScheduler()) { exit(0) }
    application.run()
}
if let pid = value(after: "--pet-compare") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    PetCheck.compare(windowServer: pid, displays: SystemScreens(), scheduler: TimerScheduler()) { exit(0) }
    application.run()
}
if arguments.contains("--pet-walk") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    PetCheck.walk(displays: SystemScreens(), scheduler: TimerScheduler()) { exit(0) }
    application.run()
}
if let folder = value(after: "--today-check") {
    let application = NSApplication.shared
    IslandCheck.run(into: folder, displays: SystemScreens(), scheduler: TimerScheduler()) { exit($0 ? 0 : 1) }
    application.run()
}
if let folder = value(after: "--live-check") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    exit(LiveCheck.run(into: folder) ? 0 : 1)
}
if let folder = value(after: "--grant-check"), let window = value(after: "--window") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    exit(GrantCheck.run(into: folder, window: window, asking: (value(after: "--ask") ?? "").split(separator: ",").compactMap { Permission(rawValue: String($0)) }) ? 0 : 1)
}
if let folder = value(after: "--pet-check") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    PetCheck.run(into: folder, displays: SystemScreens(), scheduler: TimerScheduler()) { exit(0) }
    application.run()
}
if let path = value(after: "--audio-check") {
    exit(AudioCheck.run(reportingTo: path, live: arguments.contains("--live")))
}
#else
if arguments.contains("--snapshot") || arguments.contains("--audio-check") || arguments.contains("--film") {
    print("--snapshot and --audio-check are only in debug builds")
    exit(2)
}
#endif

#if RIM_DEBUG_HOOKS
let smokeReport = value(after: "--smoke")
#else
let smokeReport: String? = nil
#endif

// Two copies would register every shortcut and draw every island twice. The
// launch check is exempt: it quits by itself after a couple of seconds.
if smokeReport == nil, let bundleID = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
       .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
    print("Boopnook is already running")
    exit(0)
}

let application = NSApplication.shared
let delegate = AppDelegate()
delegate.smokeReport = smokeReport
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
