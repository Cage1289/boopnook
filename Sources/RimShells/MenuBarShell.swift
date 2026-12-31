import AppKit
import SwiftUI
import RimCore
import RimModules
import RimSystem

@MainActor @Observable
private final class PanelStage {
    var data = PanelData()
}

/// One view for the life of the popover, so updates animate instead of redrawing.
private struct PanelHost: View {
    let stage: PanelStage
    let send: @MainActor (PanelAction) -> Void

    var body: some View {
        ScrollView { PanelView(data: stage.data, send: send) }
            .animation(IslandMotion.morph, value: stage.data.features)
    }
}

/// The status item and the full control panel. The panel exists only while
/// open, so a closed one costs nothing.
@MainActor
public final class MenuBarShell: NSObject, NSPopoverDelegate {
    private let actions: PanelActions
    private var model: PanelModel { actions.model }
    private let item: NSStatusItem
    private let popover = NSPopover()
    private let stage = PanelStage()
    private var refreshing: [Lease] = []
    /// What decides the panel's height.
    private var shape: [Int] = []
    private var closedAt = Date.distantPast

    public init(actions: PanelActions) {
        self.actions = actions
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        actions.openPanel = { [weak self] in self?.showPanel() }
        actions.dismissPanel = { [weak self] in self?.popover.performClose(nil) }
        guard let button = item.button else { return }
        button.image = RimIcon.menuBar()
        let catcher = StatusCatcher(frame: button.bounds)
        catcher.autoresizingMask = [.width, .height]
        catcher.onClick = { [weak self] secondary in secondary ? self?.showMenu() : self?.togglePanel() }
        catcher.onDrop = { [weak self] urls in
            self?.model.shelve(urls)
            self?.refresh()
        }
        button.addSubview(catcher)
    }

    #if RIM_DEBUG_HOOKS
    /// Opens the panel as a click would and reports what appeared.
    public func smokeTest() -> String {
        togglePanel()
        let button = item.button?.bounds.size ?? .zero
        let target = item.button?.subviews.first { $0 is StatusCatcher }?.frame.size ?? .zero
        let report = "click target \(Int(target.width))x\(Int(target.height)) of \(Int(button.width))x\(Int(button.height))\n"
            + "panel shown: \(popover.isShown), size \(Int(popover.contentSize.width))x\(Int(popover.contentSize.height))\n"
        popover.performClose(nil)
        return report
    }
    #endif

    private func send(_ action: PanelAction) {
        actions.perform(action)
        refresh()
    }

    private func togglePanel() {
        if popover.isShown { popover.performClose(nil); return }
        showPanel()
    }

    private func showPanel() {
        // The same click that dismissed the panel must not bring it back.
        guard !popover.isShown, let button = item.button, Date().timeIntervalSince(closedAt) > 0.2 else { return }
        model.registry.services.permissions.refresh()
        stage.data = model.data()
        matchTheme()
        popover.contentViewController = NSHostingController(rootView: PanelHost(stage: stage) { [weak self] in
            self?.send($0)
        })
        resize()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate()
        let services = model.registry.services
        refreshing = [
            services.scheduler.repeating(every: 1) { [weak self] in self?.refresh() },
            services.bus.subscribe(AudioAppsChanged.self) { [weak self] _ in self?.refresh() },
        ]
    }

    private func refresh() {
        guard popover.isShown else { return }
        let data = model.data()
        if data != stage.data { stage.data = data }
        matchTheme()
        resize()
    }

    /// The popover's own edge and arrow, light or dark with the panel.
    private func matchTheme() {
        let name = stage.data.accent.look.isLight ? NSAppearance.Name.aqua : .darkAqua
        if popover.appearance?.name != name { popover.appearance = NSAppearance(named: name) }
    }

    /// Measures only when something that changes the height has changed.
    private func resize() {
        let data = stage.data
        let next = [data.apps?.count ?? -1, data.clips?.count ?? -1, data.files?.count ?? -1, data.features.count { $0.note != nil },
                    data.canSnap ? 1 : 0, data.hasFocusTimer ? 1 : 0,
                    data.nowPlaying == nil ? 0 : 1, data.pet == .eyes ? 0 : 1, data.cpu == nil ? 0 : 1, data.mixerNote == nil ? 0 : 1]
        guard next != shape else { return }
        shape = next
        let fitting = NSHostingView(rootView: PanelView(data: data) { _ in }).fittingSize.height
        let available = (item.button?.window?.screen?.visibleFrame.height ?? 700) - 20
        popover.contentSize = NSSize(width: PanelView.width, height: min(fitting, available))
    }

    public func popoverDidClose(_ notification: Notification) {
        refreshing.forEach { $0.cancel() }
        refreshing = []
        popover.contentViewController = nil
        shape = []
        closedAt = Date()
        Housekeeping.tidySoon()
    }

    /// Set by the app, which owns the windows.
    public var onWelcome: () -> Void = {}
    @objc private func openSettings() { actions.perform(.openSettings) }
    @objc private func openWelcome() { onWelcome() }

    private func showMenu() {
        let menu = NSMenu()
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        let welcome = NSMenuItem(title: "Welcome to Boopnook", action: #selector(openWelcome), keyEquivalent: "")
        for entry in [settings, welcome] {
            entry.target = self
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Boopnook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }
}

/// Sits over the status button to take clicks and dropped files.
private final class StatusCatcher: NSView {
    var onClick: ((_ secondary: Bool) -> Void)?
    var onDrop: (([URL]) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseDown(with event: NSEvent) {
        onClick?(event.modifierFlags.contains(.control))
    }

    override func rightMouseDown(with event: NSEvent) { onClick?(true) }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        files(sender).isEmpty ? [] : .link
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = files(sender)
        guard !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }

    private func files(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}
