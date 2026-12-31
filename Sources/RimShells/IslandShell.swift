import AppKit
import SwiftUI
import RimCore
import RimModules
import RimSystem

/// Takes clicks without bringing Boopnook to the front.
private final class IslandPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// Lets the first click act, though Boopnook is never the active app.
private final class IslandHost: NSHostingView<IslandRoot> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The floating island. Owned by the Island HUD module and released with it.
@MainActor
public final class IslandWindow: IslandSurface {
    let brain: IslandBrain
    let stage = IslandStage()

    private let displays: ScreenProviding
    private let scheduler: Scheduling
    private let preferredDisplay: () -> String?
    private let accent: () -> AccentTheme
    private let pet: () -> PetKind
    private let outfit: () -> Outfit
    private let data: () -> PanelData
    private let perform: (PanelAction) -> Void
    private let panel: IslandPanel
    private var host: IslandHost?
    private var screen: ScreenInfo?
    private var centerX: CGFloat = 0
    private var display: String?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var monitors: [Any] = []
    private var refresh: Lease?
    private var blink: Lease?
    private var hasGreeted: Bool
    private var hasWarmedUp = false
    private var isWarming = false
    /// A slider being dragged past the edge must not close the island.
    private var isPressed = false
    private var tracks = false
    private var latest = IslandContent.idle
    private var latestBeside: LiveActivity?
    /// Stays off screen until the module has said whether the screen is shared.
    private var hidden = true

    var view: NSView? { host }
    var window: NSWindow { panel }

    public init(displays: ScreenProviding, scheduler: Scheduling,
                preferredDisplay: @escaping () -> String? = { nil },
                accent: @escaping () -> AccentTheme = { .aurora },
                pet: @escaping () -> PetKind = { .eyes },
                outfit: @escaping () -> Outfit = { .none },
                data: @escaping () -> PanelData = { PanelData() },
                perform: @escaping (PanelAction) -> Void = { _ in },
                tracksPointer: Bool = true, greets: Bool = true) {
        self.displays = displays
        self.scheduler = scheduler
        self.preferredDisplay = preferredDisplay
        self.accent = accent
        self.pet = pet
        self.outfit = outfit
        self.data = data
        self.perform = perform
        hasGreeted = !greets
        brain = IslandBrain(scheduler: scheduler)
        panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Clicks pass through until the pointer is on the island itself.
        panel.ignoresMouseEvents = true
        // A second line of defence only: newer capture APIs may ignore it.
        panel.sharingType = .none
        panel.onEscape = { [weak self] in self?.brain.dismiss() }
        brain.onModeChange = { [weak self] in self?.modeChanged(to: $0) }

        let root = IslandRoot(brain: brain, stage: stage) { [weak self] in self?.handle($0) }
        let host = IslandHost(rootView: root)
        // The window keeps one size; only what is drawn inside it moves.
        host.sizingOptions = []
        panel.contentView = host
        self.host = host

        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { $0.layout() }
        // Displays can come back rearranged without a parameters notice.
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { $0.layout() }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification) {
            $0.brain.dismiss()
        }
        tracks = tracksPointer
        if tracksPointer { trackPointer() }
        layout()
    }

    // MARK: IslandSurface

    public func render(_ content: IslandContent, beside: LiveActivity?) {
        latest = content
        latestBeside = beside
        stage.accent = accent()
        stage.pet = pet()
        stage.outfit = outfit()
        if preferredDisplay() != display { layout() }
        brain.show(content, beside: beside)
        if brain.mode == .open { reload() }
        keepBlinking()
    }

    public func setHidden(_ hidden: Bool) {
        self.hidden = hidden
        if hidden {
            brain.dismiss()
            panel.orderOut(nil)
        } else {
            stage.accent = accent()
            stage.pet = pet()
            stage.outfit = outfit()
            panel.orderFrontRegardless()
            keepBlinking()
            warmUp()
            greet()
        }
    }

    public func open(_ tab: IslandBrain.Tab) {
        guard !hidden else { return }
        reload()
        brain.click()
        brain.tab = tab
        guard tab == .today else { return }
        // There to write something down.
        panel.makeKey()
        _ = scheduler.after(0.3) { NotificationCenter.default.post(name: .islandWantsTyping, object: nil) }
    }

    /// Confetti from under the notch.
    public func celebrate() {
        guard !hidden, let screen else { return }
        Confetti.burst(from: NSPoint(x: centerX, y: screen.frame.maxY - stage.barHeight), theme: accent())
    }

    public func close() {
        brain.invalidate()
        refresh?.cancel()
        blink?.cancel()
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        panel.contentView = nil
        host = nil
        panel.close()
    }

    // MARK: behaviour

    /// Opens and shuts once while invisible. Otherwise the first real opening
    /// stops mid-animation to load fonts, symbols and controls.
    private func warmUp() {
        guard !hasWarmedUp else { return }
        hasWarmedUp = true
        _ = scheduler.after(0.05) { [weak self] in
            guard let self, brain.mode == .rest else { return }
            let alpha = panel.alphaValue
            panel.alphaValue = 0
            isWarming = true
            brain.click()
            // Each page once, a few frames apart.
            for (index, tab) in IslandBrain.Tab.pages.enumerated() {
                _ = scheduler.after(0.07 * Double(index + 1)) { [weak self] in self?.brain.tab = tab }
            }
            _ = scheduler.after(0.07 * Double(IslandBrain.Tab.pages.count + 2)) { [weak self] in
                self?.brain.dismiss()
                _ = self?.scheduler.after(0.4) { [weak self] in
                    self?.isWarming = false
                    self?.panel.alphaValue = alpha
                }
            }
        }
    }

    /// A small hello the first time the island appears.
    private func greet() {
        guard !hasGreeted else { return }
        hasGreeted = true
        _ = scheduler.after(0.9) { [weak self] in
            self?.brain.show(.hud(HUDState(kind: .message, text: "Hi, I'm Boop. Hover over me")))
            _ = self?.scheduler.after(2.2) { [weak self] in
                guard let self else { return }
                brain.show(latest, beside: latestBeside)
            }
        }
    }

    private func handle(_ action: PanelAction) {
        switch action {
        case .copy(let id):
            stage.copied = id
            _ = scheduler.after(1.2) { [weak self] in self?.stage.copied = nil }
        case .openPanel, .addFiles, .openSource, .jumpTo, .openWeb, .resume, .join, .airDrop, .openSettings:
            // Something else is about to take the stage.
            brain.dismiss()
        default:
            break
        }
        perform(action)
        reload()
    }

    private func reload() {
        var next = data()
        next.accent = accent()
        stage.accent = next.accent
        // Fetched before the page is turned to.
        if let jump = next.jump {
            let wanted = jump.recent.map(\.bundleID) + jump.tools.compactMap(\.bundleID)
            for appID in wanted { _ = IconStore.shared.icon(appID) }
        }
        if next != stage.data { stage.data = next }
        brain.firstTab = next.meetingSoon(at: Date()) == nil ? .home : .today
    }

    private func modeChanged(to mode: IslandBrain.Mode) {
        refresh?.cancel()
        refresh = nil
        // The island changed size under a pointer that may not have moved; the
        // window must not go on swallowing clicks around it.
        if tracks { DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.pointerMoved() } } }
        if mode == .rest {
            Housekeeping.tidySoon()
            // Typing goes back to whatever it was going to before.
            if panel.isKeyWindow, !hidden {
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
        }
        if mode == .open || mode == .curious { reload() }
        // With a meeting close, that is what the visit is about.
        if mode == .open, brain.tab == .home, !isWarming { brain.tab = brain.firstTab }
        if mode == .open {
            // The song may have been moved along in the player itself.
            if !isWarming { perform(.refreshPlayback) }
            // Only an open island needs to keep its figures fresh.
            refresh = scheduler.repeating(every: 1) { [weak self] in self?.reload() }
            if !isWarming {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        keepBlinking()
    }

    /// Eyes blink while they are on show, a pet at rest included.
    private func keepBlinking() {
        let isOnShow = !hidden && (brain.mode == .open || brain.mode == .curious
            || (brain.mode == .rest && brain.content == .idle && stage.pet != .eyes))
        if isOnShow {
            if blink == nil { scheduleBlink() }
        } else {
            blink?.cancel()
            blink = nil
            stage.isBlinking = false
        }
    }

    private func scheduleBlink() {
        blink?.cancel()
        // A pet left alone blinks lazily; each blink is a redraw.
        let wait = brain.mode == .rest ? Double.random(in: 5...11) : Double.random(in: 1.6...3.8)
        blink = scheduler.after(wait) { [weak self] in
            guard let self else { return }
            stage.isBlinking = true
            blink = scheduler.after(0.13) { [weak self] in
                self?.stage.isBlinking = false
                self?.scheduleBlink()
            }
        }
    }

    // MARK: pointer

    private func trackPointer() {
        // Watching the pointer move and click needs no permission.
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        let moved: () -> Void = { [weak self] in self?.pointerMoved() }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { _ in
            MainActor.assumeIsolated { moved() }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { event in
            MainActor.assumeIsolated { moved() }
            return event
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.window === self.panel else { return }
                self.isPressed = event.type == .leftMouseDown
                if !self.isPressed { self.pointerMoved() }
            }
            return event
        }) { monitors.append(monitor) }
        // A click in another app closes a pinned island.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.brain.pointer != .over else { return }
                self.brain.dismiss()
            }
        }) { monitors.append(monitor) }
    }

    private func pointerMoved() {
        guard !hidden, !isPressed, let screen else { return }
        let point = NSEvent.mouseLocation
        let top = screen.frame.maxY
        // Every move of the mouse comes here; most are nowhere near the notch.
        if brain.mode == .rest, brain.pointer == .away, point.y < top - 320 { return }
        let place = stage.layout(brain).pointer(at: point, screen: screen.frame, centerX: centerX)
        brain.pointerMoved(to: place)
        panel.ignoresMouseEvents = place != .over

        if brain.mode == .curious || (brain.mode == .open && stage.data.nowPlaying == nil) {
            let gaze = CGPoint(x: max(-1, min(1, (point.x - centerX) / 70)),
                               y: max(-1, min(1, (top - stage.barHeight - 14 - point.y) / 45)))
            if abs(gaze.x - stage.gaze.x) + abs(gaze.y - stage.gaze.y) > 0.08 { stage.gaze = gaze }
        }
    }

    // MARK: placement

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ run: @escaping @MainActor (IslandWindow) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { run(self) }
            }
        }
        observers.append((center, token))
    }

    private func layout() {
        let screens = displays.screens()
        display = preferredDisplay()
        // No displays during some reconfigurations; keep the last frame.
        guard let chosen = IslandGeometry.choose(from: screens, preferredUUID: preferredDisplay()) else { return }
        let bar = IslandGeometry.place(on: chosen, canvas: .zero).barHeight
        let placement = IslandGeometry.place(on: chosen, canvas: IslandLayout.canvas(barHeight: bar))
        screen = chosen
        centerX = placement.windowFrame.midX
        stage.hasNotch = placement.hasNotch
        stage.notchWidth = placement.notchWidth
        stage.barHeight = placement.barHeight
        panel.setFrame(placement.windowFrame, display: true)
    }
}
