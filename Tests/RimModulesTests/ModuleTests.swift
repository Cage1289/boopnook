import Foundation
import CoreGraphics
import Testing
import RimCore
import RimModules
import TestSupport

@MainActor
private final class FakePasteboard: PasteboardAccess {
    var changeCount = 5
    var text: String? = "copied before the module was on"
    var types: Set<String> = []
    var newerCopyArrivesAfterRead = false
    func snapshot() -> PasteboardSnapshot? {
        let result = PasteboardSnapshot(changeCount: changeCount, types: types, string: text)
        if newerCopyArrivesAfterRead { changeCount += 1 }
        return result
    }
    func copy(_ string: String, types: Set<String> = []) {
        changeCount += 1
        text = string
        self.types = types
    }
    func write(_ string: String) -> Int {
        copy(string)
        return changeCount
    }
}

@MainActor
private final class FakeEngine: GainEngine {
    var gain: Float
    var stopped = false
    var isApplying = false
    var onInvalidated: (@MainActor () -> Void)?
    var onStateChange: (@MainActor () -> Void)?
    init(_ gain: Float) { self.gain = gain }
    func setGain(_ gain: Float) { self.gain = gain }
    func stop() { stopped = true }
}

@MainActor
private final class FakeAudio: AudioSystem, GainEngineFactory {
    let ownPID: Int32 = 1
    var output: AudioOutputDevice? = AudioOutputDevice(uid: "speakers", name: "Speakers")
    var running = [AudioProcess(objectID: 10, pid: 2, bundleID: "com.example.player")]
    var made: [FakeEngine] = []
    var attempts = 0
    var failure: AudioRouterError?
    var changed: (@MainActor () -> Void)?
    var woke: (@MainActor () -> Void)?
    var slept: (@MainActor () -> Void)?
    func defaultOutput() -> AudioOutputDevice? { output }
    func processes() -> [AudioProcess] { running }
    func observeChanges(_ handler: @escaping @MainActor () -> Void) -> Lease {
        changed = handler
        return Lease { [weak self] in self?.changed = nil }
    }
    func observeSleep(_ handler: @escaping @MainActor () -> Void) -> Lease {
        slept = handler
        return Lease { [weak self] in self?.slept = nil }
    }
    func observeWake(_ handler: @escaping @MainActor () -> Void) -> Lease {
        woke = handler
        return Lease { [weak self] in self?.woke = nil }
    }
    func makeEngine(for spec: TapSpec) throws -> GainEngine {
        attempts += 1
        if let failure { throw failure }
        let engine = FakeEngine(spec.gain)
        made.append(engine)
        return engine
    }
}

@MainActor
private final class FakeWindows: WindowControlling, ScreenProviding {
    var frame: CGRect? = CGRect(x: 100, y: 100, width: 600, height: 400)
    var set: [CGRect] = []
    func focusedWindowFrame() -> CGRect? { frame }
    func setFocusedWindowFrame(_ frame: CGRect) -> Bool { set.append(frame); return true }
    func screens() -> [ScreenInfo] {
        [ScreenInfo(uuid: "main", frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                    visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 775), isPrimary: true)]
    }
}

@MainActor
private final class FakeSurface: IslandSurface {
    var celebrations = 0
    func celebrate() { celebrations += 1 }
    func open(_ tab: IslandBrain.Tab) {}
    var content = IslandContent.idle
    var hidden = false
    var closed = false
    func render(_ content: IslandContent, beside: LiveActivity?) { self.content = content }
    func setHidden(_ hidden: Bool) { self.hidden = hidden }
    func close() { closed = true }
}

@MainActor
private final class FakeShare: ScreenShareDetecting {
    var shared = false { didSet { changed?() } }
    var changed: (@MainActor () -> Void)?
    func isScreenShared() -> Bool { shared }
    func observe(_ handler: @escaping @MainActor () -> Void) -> Lease {
        changed = handler
        return Lease { [weak self] in self?.changed = nil }
    }
}

@MainActor
private final class FakeTransport: DropTransport {
    let method: DropMethod
    let events: [DropEvent]
    let error: DropError?
    var calls = 0
    init(_ method: DropMethod, events: [DropEvent] = [], error: DropError? = nil) {
        self.method = method
        self.events = events
        self.error = error
    }
    func send(_ files: [URL], report: @escaping @MainActor (DropEvent) -> Void) async throws {
        calls += 1
        for event in events { report(event) }
        if let error { throw error }
    }
}

@MainActor
@Suite struct ClipboardVaultTests {
    @Test func recordsOnlyNewNonSecretCopiesAndForgetsOnDisable() {
        let h = Harness()
        let board = FakePasteboard()
        h.registry.register(ClipboardVault.self) { ClipboardVault(context: $0, pasteboard: board) }
        h.registry.setEnabled(ClipboardVault.id, true)
        h.scheduler.advance(by: 1)
        #expect(h.services.store.clips.isEmpty)

        board.copy("hello")
        h.scheduler.advance(by: 1)
        board.copy("hunter2", types: ["org.nspasteboard.ConcealedType"])
        h.scheduler.advance(by: 1)
        #expect(h.services.store.clips.map(\.text) == ["hello"])

        h.registry.setEnabled(ClipboardVault.id, false)
        #expect(h.services.store.clips.isEmpty)
    }
}

@MainActor
@Suite struct AudioRouterTests {
    @Test func plannerNeverTapsItselfUnityLoopbacksOrCallApps() {
        let speakers = AudioOutputDevice(uid: "s", name: "S")
        let processes = [AudioProcess(objectID: 1, pid: 1, bundleID: "dev.rim.app"),
                         AudioProcess(objectID: 2, pid: 2, bundleID: "us.zoom.xos"),
                         AudioProcess(objectID: 3, pid: 3, bundleID: "com.example.unity"),
                         AudioProcess(objectID: 4, pid: 4, bundleID: "com.example.quiet")]
        let volumes = ["dev.rim.app": 0.5, "us.zoom.xos": 0.5, "com.example.unity": 1.0, "com.example.quiet": 0.25]
        let plan = AudioRoutingPlanner.plan(processes: processes, volumes: volumes, output: speakers, ownPID: 1)
        #expect(plan.map(\.bundleID) == ["com.example.quiet"])
        let loopback = AudioOutputDevice(uid: "l", name: "L", isVirtualOrAggregate: true)
        #expect(AudioRoutingPlanner.plan(processes: processes, volumes: volumes, output: loopback, ownPID: 1).isEmpty)
    }

    @Test func hotPlugAndWakeRebuildAndDisableRestoresEverything() {
        let h = Harness()
        h.probe.statuses[.audioCapture] = .unknown
        let audio = FakeAudio()
        h.registry.register(AudioRouter.self) {
            AudioRouter(context: $0, system: audio, factory: audio, volumes: ["com.example.player": 0.5])
        }
        h.registry.setEnabled(AudioRouter.id, true)
        #expect(audio.made.count == 1)

        audio.output = AudioOutputDevice(uid: "headphones", name: "Headphones")
        audio.changed?()
        #expect(audio.made[0].stopped, "the stale tap goes at once")
        audio.changed?()
        audio.changed?()
        #expect(audio.made.count == 1, "nothing is built while devices settle")
        h.scheduler.advance(by: AudioRouter.settleDelay)
        #expect(audio.made.count == 2)

        audio.slept?()
        #expect(audio.made[1].stopped)
        audio.woke?()
        audio.changed?()
        h.scheduler.advance(by: AudioRouter.wakeDelay)
        #expect(audio.made.count == 3)

        h.registry.setEnabled(AudioRouter.id, false)
        let stillRunning = audio.made.filter { !$0.stopped }
        #expect(stillRunning.isEmpty)
        #expect(audio.changed == nil && audio.woke == nil)
    }

    @Test func sliderThatCannotWorkSaysWhy() throws {
        let h = Harness()
        h.probe.statuses[.audioCapture] = .unknown
        let audio = FakeAudio()
        audio.output = AudioOutputDevice(uid: "both", name: "Multi-Output Device", isVirtualOrAggregate: true)
        h.registry.register(AudioRouter.self) { AudioRouter(context: $0, system: audio, factory: audio) }
        h.registry.setEnabled(AudioRouter.id, true)
        let router = try #require(h.registry.instance(of: AudioRouter.id) as? AudioRouter)
        router.setVolume(0.5, for: "com.example.player")
        #expect(audio.made.isEmpty)
        #expect(router.trouble?.contains("Multi-Output Device") == true)
        audio.output = AudioOutputDevice(uid: "speakers", name: "Speakers")
        audio.changed?()
        #expect(router.trouble == nil)
        h.scheduler.advance(by: AudioRouter.settleDelay)
        #expect(audio.made.count == 1, "the level set meanwhile applies")
    }

    @Test(arguments: [(AudioRouterError.unsupported("no"), 1), (AudioRouterError.transient("busy"), 4)])
    func onlyTransientFailuresAreRetried(failure: AudioRouterError, attempts: Int) {
        let h = Harness()
        h.probe.statuses[.audioCapture] = .unknown
        let audio = FakeAudio()
        audio.failure = failure
        h.registry.register(AudioRouter.self) {
            AudioRouter(context: $0, system: audio, factory: audio, volumes: ["com.example.player": 0.5])
        }
        h.registry.setEnabled(AudioRouter.id, true)
        h.scheduler.advance(by: 30)
        #expect(audio.attempts == attempts)
        let router = h.registry.instance(of: AudioRouter.id) as? AudioRouter
        #expect(router?.lastError == failure.message)
        #expect(router?.activeSpecs.isEmpty == true)
    }
}

@MainActor
@Suite struct WindowSnapperTests {
    fileprivate func harness(_ windows: FakeWindows) -> (Harness, WindowSnapper) {
        let h = Harness()
        h.probe.statuses[.accessibility] = .granted
        h.registry.register(WindowSnapper.self) { WindowSnapper(context: $0, windows: windows, displays: windows) }
        h.registry.setEnabled(WindowSnapper.id, true)
        return (h, h.registry.instance(of: WindowSnapper.id) as! WindowSnapper)
    }

    @Test func draggingAFileToTheEdgeDoesNotMoveTheWindow() {
        let windows = FakeWindows()
        let (_, snapper) = harness(windows)
        snapper.mouse(TapEvent(type: 6, x: 500, y: 400))
        snapper.mouse(TapEvent(type: 2, x: 0, y: 400))
        #expect(windows.set.isEmpty)
    }

    @Test func draggingAWindowToTheEdgeSnapsIt() {
        let windows = FakeWindows()
        let (_, snapper) = harness(windows)
        snapper.mouse(TapEvent(type: 6, x: 500, y: 400))
        windows.frame = CGRect(x: 0, y: 120, width: 600, height: 400)
        snapper.mouse(TapEvent(type: 2, x: 0, y: 400))
        #expect(windows.set == [CGRect(x: 0, y: 25, width: 500, height: 775)])
    }

    @Test func shortcutSnaps() {
        let windows = FakeWindows()
        let (h, _) = harness(windows)
        h.hotkeys.press(WindowSnapper.chords[1].1)
        #expect(windows.set == [CGRect(x: 500, y: 25, width: 500, height: 775)])
    }
}

@MainActor
@Suite struct IslandAndPrivacyTests {
    @Test func islandHidesWhileSharingAndClosesWhenDisabled() {
        let h = Harness()
        let surface = FakeSurface()
        let share = FakeShare()
        h.registry.register(IslandHUD.self) { IslandHUD(context: $0, volume: nil, makeSurface: { surface }) }
        h.registry.register(ScreenShareGuard.self) { ScreenShareGuard(context: $0, detector: share) }
        h.registry.setEnabled(IslandHUD.id, true)
        h.registry.setEnabled(ScreenShareGuard.id, true)

        h.services.bus.publish(NowPlayingChanged(NowPlaying(title: "Private title", artist: "A", isPlaying: true)))
        #expect(surface.content == .media(NowPlaying(title: "Private title", artist: "A", isPlaying: true)))

        h.services.bus.publish(FocusFinished())
        #expect(surface.celebrations == 1)
        share.shared = true
        #expect(surface.hidden && surface.content == .idle)
        h.services.bus.publish(FocusFinished())
        #expect(surface.celebrations == 1, "no confetti on a shared screen")

        share.shared = false
        #expect(!surface.hidden)

        h.registry.setEnabled(IslandHUD.id, false)
        #expect(surface.closed)
    }

    @Test func hudDismissesItself() {
        let h = Harness()
        let surface = FakeSurface()
        h.registry.register(IslandHUD.self) { IslandHUD(context: $0, volume: nil, makeSurface: { surface }) }
        h.registry.setEnabled(IslandHUD.id, true)
        h.services.bus.publish(HUDRequested(HUDState(kind: .volume, level: 0.5)))
        #expect(surface.content == .hud(HUDState(kind: .volume, level: 0.5)))
        h.scheduler.advance(by: HUDState(kind: .volume).seconds)
        #expect(surface.content == .idle)
    }

    @Test func focusTimerCountsTimeSpentAsleepAndThenHasNoTimer() {
        let h = Harness()
        var now = Date(timeIntervalSince1970: 0)
        h.registry.register(FocusTimer.self) { FocusTimer(context: $0, now: { now }) }
        h.registry.setEnabled(FocusTimer.id, true)
        #expect(h.scheduler.activeCount == 0)
        let timer = h.registry.instance(of: FocusTimer.id) as! FocusTimer
        timer.begin(minutes: 25)
        now = Date(timeIntervalSince1970: 26 * 60)
        timer.update()
        #expect(!timer.isRunning)
        #expect(h.services.store.activities.isEmpty)
        #expect(h.scheduler.activeCount == 0)
    }
}

@MainActor
@Suite struct DropTests {
    @Test func finishedTransfersIgnoreLateEvents() {
        #expect(DropStateMachine.next(.cancelled, .completed) == .cancelled)
        #expect(DropStateMachine.next(.connecting, .completed) == .connecting)
    }

    fileprivate func run(_ transports: [FakeTransport]) async -> DropPhase? {
        let h = Harness()
        h.probe.statuses[.localNetwork] = .unknown
        h.registry.register(WindowsDrop.self) { WindowsDrop(context: $0, transports: transports) }
        h.registry.setEnabled(WindowsDrop.id, true)
        let drop = h.registry.instance(of: WindowsDrop.id) as! WindowsDrop
        let id = drop.send([URL(fileURLWithPath: "/tmp/file")])
        await drop.wait(for: id)
        return drop.phases[id]
    }

    @Test func fallsBackWhenThePCWasNeverAsked() async {
        let wifi = FakeTransport(.wifi, error: .unreachable)
        let bluetooth = FakeTransport(.bluetooth, events: [.connected, .accepted, .completed])
        #expect(await run([wifi, bluetooth]) == .done)
        #expect(bluetooth.calls == 1)
    }

    @Test func neverAsksTheSamePersonTwice() async {
        let wifi = FakeTransport(.wifi, events: [.connected], error: .unreachable)
        let bluetooth = FakeTransport(.bluetooth, events: [.connected, .accepted, .completed])
        #expect(await run([wifi, bluetooth]) == .failed("unreachable"))
        #expect(bluetooth.calls == 0)
    }
}

@MainActor
@Suite struct MaintenanceTests {
    let hooks = MaintenanceHooks(home: URL(fileURLWithPath: "/Users/example"), fileExists: { _ in true })

    @Test func packageNamesCannotSmuggleOptionsOrPaths() throws {
        let upgrade = try hooks.command(.upgrade, package: "wget")
        #expect(upgrade == ["/opt/homebrew/bin/brew", "upgrade", "wget"])
        for bad in ["--force", "a; rm -rf ~", "../x", ""] {
            #expect(throws: MaintenanceHooks.CommandError.invalidName) { _ = try hooks.command(.uninstall, package: bad) }
        }
    }

    @Test func shortBundleIdentifiersMatchNothing() {
        #expect(hooks.leftovers(bundleID: "com.apple").isEmpty)
        #expect(!hooks.leftovers(bundleID: "com.example.app").isEmpty)
    }
}
