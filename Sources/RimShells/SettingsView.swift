// Settings and the welcome. Both are ordinary Mac windows, made when asked for
// and let go when closed.
import AppKit
import SwiftUI
import RimCore
import RimModules
import RimSystem

/// What each switch is for, in a line.
@MainActor
public enum FeatureGuide {
    public static let lines: [ModuleID: (symbol: String, line: String)] = [
        ScreenShareGuard.id: ("eye.slash", "Hides Boopnook while your screen is shared or mirrored"),
        IslandHUD.id: ("rectangle.topthird.inset.filled", "The island at the notch"),
        FocusTimer.id: ("timer", "Counts down a session in the notch"),
        KeepAwake.id: ("cup.and.saucer", "Stops the display going to sleep"),
        NowPlayingFeed.id: ("music.note", "Shows and controls what is playing"),
        PowerStatus.id: ("battery.75percent", "Says when charging starts, ends or runs low"),
        SystemMonitor.id: ("cpu", "Processor load in the panel"),
        FileShelf.id: ("tray.full", "Parks files you drag to the notch"),
        ClipboardVault.id: ("doc.on.clipboard", "Remembers what you copy until you quit. Passwords are left out"),
        WindowSnapper.id: ("rectangle.split.2x1", "Moves windows with ⌃⌥ and the arrow keys"),
        AudioRouter.id: ("slider.horizontal.3", "A volume for each app"),
        JumpBack.id: ("arrow.uturn.left", "Recent apps, AI tools and coding sessions"),
        AgentAlerts.id: ("sparkles", "Says when a Claude session finishes"),
        PetCompanion.id: ("pawprint", "Lets your pet out onto the screen"),
        Agenda.id: ("calendar", "Counts down to your next meeting, with a Join button"),
        TodoList.id: ("checklist", "A short list and a note in the island"),
        OutputWatch.id: ("headphones", "Greets your headphones and switches outputs"),
        Reminders.id: ("drop", "Stretch, water and eye breaks"),
    ]
}

@MainActor @Observable
final class SettingsStage {
    var data = PanelData()
    var opensAtLogin = false
    var needsApproval = false
    var loginProblem: String?
}

struct SettingsView: View {
    enum Page: String, CaseIterable {
        case general = "General", features = "Features", friend = "Friend", more = "Shortcuts"
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .features: return "switch.2"
            case .friend: return "pawprint"
            case .more: return "command"
            }
        }
    }

    let stage: SettingsStage
    @Bindable var preferences: Preferences
    let displays: [(id: String, name: String)]
    let shortcuts: [(does: String, keys: String)]
    let version: String
    @State var page = Page.general
    let send: @MainActor (PanelAction) -> Void
    let setLogin: @MainActor (Bool) -> Void
    let setDisplay: @MainActor (String) -> Void

    var body: some View {
        TabView(selection: $page) {
            ForEach(Page.allCases, id: \.self) { page in
                Form { sections(page) }.formStyle(.grouped)
                    .tabItem { Label(page.rawValue, systemImage: page.symbol) }.tag(page)
            }
        }
        .frame(width: 520, height: 560)
        .tint(preferences.accent.lead)
    }

    @ViewBuilder private func sections(_ page: Page) -> some View {
        switch page {
        case .general: general
        case .features: features
        case .friend: friend
        case .more: more
        }
    }

    // MARK: general

    @ViewBuilder private var general: some View {
        Section {
            Toggle("Open Boopnook at login", isOn: Binding(get: { stage.opensAtLogin }, set: { setLogin($0) }))
            if stage.needsApproval {
                LabeledContent("macOS is waiting for your OK") { Button("Open Login Items…") { LoginItem.openSettings() } }
            }
            if let problem = stage.loginProblem { Text(problem).font(.callout).foregroundStyle(.orange) }
        }
        Section("Look") {
            Picker("Theme", selection: Binding(get: { preferences.accent }, set: { send(.setAccent($0)) })) {
                ForEach(AccentTheme.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Island on", selection: Binding(get: { preferences.display }, set: { setDisplay($0) })) {
                Text("The display with the notch").tag("")
                ForEach(displays, id: \.id) { Text($0.name).tag($0.id) }
                if !preferences.display.isEmpty, !displays.contains(where: { $0.id == preferences.display }) {
                    Text("A display that is not connected").tag(preferences.display)
                }
            }
        }
        Section {
            Toggle(isOn: $preferences.emptiesShelf) {
                Text("Take files off the shelf once dropped somewhere")
                Text("The file itself is copied, never moved").font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Remove trackers from links you copy", isOn: $preferences.cleansLinks)
        }
        Section { LabeledContent("Version", value: version) }
    }

    // MARK: features

    private var features: some View {
        Section {
            ForEach(stage.data.features) { feature in
                let guide = FeatureGuide.lines[feature.id]
                HStack(spacing: 11) {
                    Image(systemName: guide?.symbol ?? "circle").font(.system(size: 14, weight: .medium))
                        .foregroundStyle(feature.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).frame(width: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(feature.title)
                        Text(feature.note ?? guide?.line ?? "").font(.caption)
                            .foregroundStyle(feature.note == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    ForEach(feature.needs, id: \.self) { permission in
                        Button("Allow…") { send(.grant(permission)) }.controlSize(.small)
                    }
                    Toggle(feature.title, isOn: Binding(get: { feature.isOn }, set: { _ in send(.toggle(feature.id)) }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
        }
    }

    // MARK: friend

    @ViewBuilder private var friend: some View {
        let pet = preferences.pet
        Section {
            HStack(spacing: 16) {
                Mascot(pet: pet, mood: .happy, size: pet == .eyes ? 18 : 54, isPettable: true)
                    .environment(\.petDress, PetDress(outfit: preferences.outfit, tint: preferences.accent))
                    .padding(pet == .eyes ? 14 : 0)
                    .background { if pet == .eyes { Capsule().fill(.black) } }
                    .frame(width: 84)
                VStack(alignment: .leading, spacing: 5) {
                    Text(pet.name).font(.title3.bold())
                    if pet != .eyes {
                        Text(preferences.bond.level.title
                             + (preferences.bond.streak > 1 ? " · \(preferences.bond.streak) days together" : ""))
                            .foregroundStyle(.secondary)
                        ProgressView(value: preferences.bond.progress)
                        Text("Play, care and finished to-dos bring you closer. Days off cost nothing.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
            Picker("Friend", selection: Binding(get: { pet }, set: { send(.setPet($0)) })) {
                ForEach(PetKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Wearing", selection: Binding(get: { preferences.outfit }, set: { send(.setOutfit($0)) })) {
                ForEach(Outfit.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(pet == .eyes)
            Toggle("Roams around the screen", isOn: Binding(get: { stage.data.petRoams },
                                                            set: { _ in send(.toggle(PetCompanion.id)) }))
                .disabled(pet == .eyes)
        }
        Section("Reminders") {
            ForEach(Nudge.allCases, id: \.self) { nudge in
                Picker(nudge.title, selection: Binding(get: { preferences.minutes(nudge) },
                                                       set: { preferences.set(nudge, minutes: $0) })) {
                    ForEach(nudge.choices, id: \.self) { Text($0 == 0 ? "Off" : "Every \($0) minutes").tag($0) }
                }
            }
            Text("Counted only while you are at the Mac, and held back during focus sessions and calls.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .disabled(!stage.data.features.contains { $0.id == Reminders.id && $0.isOn })
    }

    // MARK: shortcuts

    @ViewBuilder private var more: some View {
        Section("Keyboard") {
            ForEach(shortcuts, id: \.does) { shortcut in
                LabeledContent(shortcut.does) { Text(shortcut.keys).font(.system(size: 13, weight: .medium)).kerning(2) }
            }
        }
        Section {
            ForEach(RimLink.examples, id: \.address) { example in
                LabeledContent {
                    Text(example.address).monospaced().font(.callout).textSelection(.enabled)
                } label: { Text(example.does).font(.callout) }
            }
        } header: {
            Text("Links")
        } footer: {
            Text("Use these with Open URLs in Shortcuts, or the open command in Terminal.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The first hello.
struct WelcomeView: View {
    let stage: SettingsStage
    @Bindable var preferences: Preferences
    let send: @MainActor (PanelAction) -> Void
    let setLogin: @MainActor (Bool) -> Void
    let done: @MainActor () -> Void

    /// Worth asking about: each either reads something or needs a permission.
    static let offers: [(id: ModuleID, title: String, line: String)] = [
        (Agenda.id, "Your next meeting", "macOS will ask to share your calendar"),
        (ClipboardVault.id, "Clipboard history", "Forgotten when you quit. Passwords are left out"),
        (JumpBack.id, "Jump back in", "Reads which apps and coding sessions were recent"),
        (WindowSnapper.id, "Window snapping", "macOS will ask for Accessibility"),
    ]

    var body: some View {
        let look = preferences.accent.look
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Diorama(theme: preferences.accent)
                if preferences.pet == .eyes {
                    Mascot(pet: .eyes, mood: .happy, size: 22).padding(.horizontal, 20).padding(.vertical, 9)
                        .background(Capsule().fill(.black)).padding(.bottom, 24)
                } else {
                    PetStand(pet: preferences.pet)
                }
            }
            .frame(height: 172)
            VStack(spacing: 16) {
                VStack(spacing: 4) {
                    Text("Hi, I'm \(preferences.pet.name)")
                        .font(.system(size: 24, weight: .heavy))
                    Text("Boopnook lives at your notch. Hover there to open it.").font(.system(size: 13, weight: .medium)).opacity(0.65)
                }
                HStack(spacing: 6) {
                    ForEach(PetKind.allCases, id: \.self) { pet in
                        let isOn = preferences.pet == pet
                        Button { send(.setPet(pet)) } label: {
                            Mascot(pet: pet, mood: isOn ? .happy : .awake, size: pet == .eyes ? 8 : 26)
                                .padding(.horizontal, pet == .eyes ? 6 : 0).padding(.vertical, pet == .eyes ? 4 : 0)
                                .background { if pet == .eyes { Capsule().fill(.black) } }
                                .frame(width: 46, height: 46)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(look.ink.opacity(isOn ? 0.12 : 0.05)))
                                .overlay {
                                    if isOn {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(preferences.accent.gradient, lineWidth: 2)
                                    }
                                }
                        }
                        .help(pet.title)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Self.offers, id: \.id) { offer in
                        row(offer.title, offer.line, isOn: stage.data.features.first { $0.id == offer.id }?.isOn ?? false) {
                            send(.toggle(offer.id))
                        }
                    }
                    row("Open at login", stage.loginProblem ?? "So it is there when you are", isOn: stage.opensAtLogin) {
                        setLogin(!stage.opensAtLogin)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(look.isLight ? 0.72 : 0.06)))
                Button(action: done) {
                    Text("Let's go").font(.system(size: 14, weight: .bold)).foregroundStyle(preferences.accent.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background(Capsule().fill(preferences.accent.gradient)).contentShape(Capsule())
                }
                .keyboardShortcut(.defaultAction)
                Text("All of this is in Settings too.").font(.system(size: 11)).opacity(0.5)
            }
            .padding(22)
        }
        .frame(width: 440)
        .background(LinearGradient(colors: look.paper, startPoint: .top, endPoint: .bottom))
        .foregroundStyle(look.ink)
        .fontDesign(.rounded)
        .buttonStyle(SquishButtonStyle())
        .environment(\.ink, look.ink)
        .environment(\.petDress, PetDress(outfit: preferences.outfit, tint: preferences.accent))
        .environment(\.colorScheme, look.isLight ? .light : .dark)
    }

    private func row(_ title: String, _ line: String, isOn: Bool, toggle: @escaping @MainActor () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(line).font(.system(size: 11)).opacity(0.6)
            }
            Spacer()
            RimSwitch(isOn: isOn, accent: preferences.accent, toggle: toggle).accessibilityLabel(title)
        }
        .frame(height: 44)
    }
}

/// Owns both windows.
@MainActor
public final class SettingsWindows: NSObject, NSWindowDelegate {
    private let actions: PanelActions
    private let displays: SystemScreens
    private let shortcuts: [(does: String, keys: String)]
    private let stage = SettingsStage()
    private var settings: NSWindow?
    private var welcome: NSWindow?
    private var refreshing: Lease?

    private var model: PanelModel { actions.model }

    public init(actions: PanelActions, displays: SystemScreens, shortcuts: [(does: String, keys: String)]) {
        self.actions = actions
        self.displays = displays
        self.shortcuts = shortcuts
        super.init()
        actions.openSettings = { [weak self] in self?.showSettings() }
    }

    public func showSettings() {
        refresh()
        if settings == nil {
            let view = SettingsView(
                stage: stage, preferences: model.preferences, displays: displays.names(), shortcuts: shortcuts,
                version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development",
                send: { [weak self] in self?.send($0) }, setLogin: { [weak self] in self?.setLogin($0) },
                setDisplay: { [weak self] in self?.model.setDisplay($0) })
            settings = window(view, title: "Boopnook Settings")
        }
        show(settings)
    }

    public func showWelcome() {
        refresh()
        if welcome == nil {
            let view = WelcomeView(stage: stage, preferences: model.preferences, send: { [weak self] in self?.send($0) },
                                   setLogin: { [weak self] in self?.setLogin($0) }, done: { [weak self] in self?.welcome?.close() })
            let made = window(view, title: "Welcome to Boopnook")
            made.titlebarAppearsTransparent = true
            made.titleVisibility = .hidden
            made.styleMask.insert(.fullSizeContentView)
            made.isMovableByWindowBackground = true
            welcome = made
        }
        show(welcome)
    }

    private func window(_ view: some View, title: String) -> NSWindow {
        let host = NSHostingController(rootView: view.ignoresSafeArea(edges: title.hasPrefix("Welcome") ? .top : []))
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
        // Otherwise it can still be a point wide here, and grow from the middle.
        window.setContentSize(host.view.fittingSize)
        window.center()
        return window
    }

    private func show(_ window: NSWindow?) {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        // Permissions are granted elsewhere, so look again while one is open.
        if refreshing == nil {
            refreshing = model.registry.services.scheduler.repeating(every: 1) { [weak self] in self?.refresh() }
        }
    }

    private func send(_ action: PanelAction) {
        actions.perform(action)
        refresh()
    }

    private func setLogin(_ on: Bool) {
        stage.loginProblem = LoginItem.set(on)
        refresh()
    }

    private func refresh() {
        let data = model.data()
        if data != stage.data { stage.data = data }
        let isOn = LoginItem.isOn, waits = LoginItem.needsApproval
        if stage.opensAtLogin != isOn { stage.opensAtLogin = isOn }
        if stage.needsApproval != waits { stage.needsApproval = waits }
    }

    public func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        if closing === settings { settings = nil }
        if closing === welcome { welcome = nil }
        if settings == nil, welcome == nil {
            refreshing?.cancel()
            refreshing = nil
            Housekeeping.tidySoon()
        }
    }

    #if RIM_DEBUG_HOOKS
    /// For the launch check: what opened, then shuts it.
    public func smokeTest() -> String {
        var report = ""
        func describe(_ window: NSWindow?) -> String {
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            guard let window, let screen = window.screen else { return "nowhere" }
            let off = window.frame.midX - screen.visibleFrame.midX
            return "\(window.isVisible), \(Int(window.frame.width))x\(Int(window.frame.height)), \(Int(abs(off))) off centre"
        }
        showSettings()
        report += "settings shown: \(describe(settings))\n"
        settings?.close()
        showWelcome()
        report += "welcome shown: \(describe(welcome))\n"
        welcome?.close()
        return report + "both let go: \(settings == nil && welcome == nil && refreshing == nil)\n"
    }
    #endif
}
