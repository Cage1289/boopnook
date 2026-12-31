import AppKit
import RimCore
import RimModules

/// What a tap in the panel or the island does.
@MainActor
public final class PanelActions {
    public let model: PanelModel
    /// Set by the menu bar, which owns the full panel.
    var openPanel: () -> Void = {}
    public var openSettings: () -> Void = {}
    /// The panel closes itself before a file chooser or after a copy.
    var dismissPanel: () -> Void = {}

    public init(model: PanelModel) {
        self.model = model
    }

    /// What the pet was asked for.
    public func perform(pet command: PetCommand) {
        switch command {
        case .focus(let minutes):
            model.enable(FocusTimer.id)
            perform(.startFocus(minutes))
        case .endFocus: perform(.endFocus)
        case .toggleKeepAwake: perform(.toggleKeepAwake)
        case .showClips: (model.registry.instance(of: ClipboardVault.id) as? ClipboardVault)?.toggleHistory()
        case .stayHome: model.registry.setEnabled(PetCompanion.id, false)
        case .resume(let session): perform(.resume(session))
        case .openApp(let bundleID):
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        case .shelve(let files): perform(.dropFiles(files))
        case .join(let call): perform(.join(call))
        // The pet does its own tricks.
        case .trick, .dismiss: break
        }
    }

    public func perform(_ action: PanelAction) {
        switch action {
        case .toggle(let id): model.toggle(id)
        case .enable(let id): model.enable(id)
        case .grant(let permission): model.registry.services.permissions.request(permission)
        case .scene(let scene): model.toggle(scene)
        case .setVolume(let app, let volume): model.setVolume(volume, for: app)
        case .snap(let zone): model.snap(zone)
        case .restoreWindow: model.restoreWindow()
        case .startFocus(let minutes): model.startFocus(minutes: minutes)
        case .endFocus: model.endFocus()
        case .toggleKeepAwake: model.toggleKeepAwake()
        case .playback(let command): model.playback(command)
        case .refreshPlayback: model.refreshPlayback()
        case .setPet(let pet): model.setPet(pet)
        case .setOutfit(let outfit): model.setOutfit(outfit)
        case .jumpTo(let bundleID):
            model.jump(to: bundleID)
            dismissPanel()
        case .openWeb(let url):
            model.open(web: url)
            dismissPanel()
        case .resume(let session):
            model.resume(session)
            dismissPanel()
        case .openSource:
            if let appID = model.registry.services.store.nowPlaying?.appID,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                dismissPanel()
            }
        case .copy(let id):
            if let text = model.clipText(id) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                dismissPanel()
            }
        case .pin(let id): model.pin(id)
        case .removeClip(let id): model.removeClip(id)
        case .removeFile(let id): model.removeFile(id)
        case .revealFile(let id):
            if let file = model.registry.services.store.shelf.first(where: { $0.id == id }) {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            }
        case .dropFiles(let urls): model.shelve(urls)
        case .addTodo(let text): model.addTodo(text)
        case .toggleTodo(let id): model.toggleTodo(id)
        case .removeTodo(let id): model.removeTodo(id)
        case .writeNote(let text): model.write(note: text)
        case .chooseOutput(let id): model.choose(output: id)
        case .join(let call):
            // From someone else's invitation, so checked again at the door.
            if MeetingLink.isCall(call) { NSWorkspace.shared.open(call) }
        case .airDrop(let ids):
            let files = model.registry.services.store.shelf.filter { ids.contains($0.id) }.map(\.url)
            NSApp.activate()
            NSSharingService(named: .sendViaAirDrop)?.perform(withItems: files)
        case .openSettings:
            dismissPanel()
            openSettings()
        case .addFiles: choose { [model] in model.shelve($0) }
        case .openPanel: openPanel()
        case .setAccent(let accent): model.setAccent(accent)
        case .toggleCleansLinks: model.toggleCleansLinks()
        case .quit: NSApp.terminate(nil)
        }
    }

    /// A `rim://` address, from Shortcuts, a script or a web page.
    public func open(_ url: URL) {
        guard let link = RimLink.parse(url) else { return }
        if link == .settings { openSettings() } else { model.follow(link) }
    }

    private func choose(_ use: @escaping @MainActor ([URL]) -> Void) {
        dismissPanel()
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        NSApp.activate()
        if panel.runModal() == .OK { use(panel.urls) }
    }
}
