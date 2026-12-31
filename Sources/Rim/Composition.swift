import AppKit
import RimCore
import RimModules
import RimSystem
import RimShells

/// The one place that knows which real adapters each module gets.
@MainActor
enum Composition {
    static func services() -> CoreServices {
        CoreServices(probe: SystemPermissionProbe(), hotkeyBackend: CarbonHotkeyBackend(),
                     tapBackend: CGEventTapBackend(), scheduler: TimerScheduler())
    }

    static func build(services: CoreServices, enablement: EnablementStore,
                      preferences: Preferences, dayBook: DayBookStore) -> (registry: ModuleRegistry, actions: PanelActions) {
        let registry = ModuleRegistry(services: services, enablement: enablement)
        let actions = PanelActions(model: PanelModel(registry: registry, preferences: preferences))
        let screens = SystemScreens()
        let audio = CoreAudioSystem()

        // First, so privacy is known before anything that could show content.
        registry.register(ScreenShareGuard.self) { ScreenShareGuard(context: $0, detector: SystemShareDetector()) }
        registry.register(SceneController.self) { SceneController(context: $0) }
        registry.register(IslandHUD.self) { context in
            IslandHUD(context: context, volume: audio, brightness: SystemBrightness(), makeSurface: {
                IslandWindow(displays: screens, scheduler: context.scheduler,
                             preferredDisplay: { preferences.display.isEmpty ? nil : preferences.display },
                             accent: { preferences.accent },
                             // Nobody is home while the pet is out.
                             pet: { context.store.isPetOut ? .eyes : preferences.pet },
                             outfit: { preferences.outfit },
                             data: { actions.model.data() }, perform: { actions.perform($0) })
            })
        }
        registry.register(FocusTimer.self) { FocusTimer(context: $0) }
        registry.register(KeepAwake.self) { KeepAwake(context: $0, power: SystemPowerAssertions()) }
        registry.register(NowPlayingFeed.self) {
            NowPlayingFeed(context: $0, players: SystemPlayerEvents(), audio: audio, center: SystemMediaCenter())
        }
        registry.register(PowerStatus.self) { PowerStatus(context: $0, source: SystemPowerSource()) }
        registry.register(SystemMonitor.self) { _ in SystemMonitor(reader: MachLoadReader()) }
        registry.register(FileShelf.self) { FileShelf(context: $0) }
        registry.register(ClipboardVault.self) {
            ClipboardVault(context: $0, pasteboard: SystemPasteboard(), cleansLinks: { preferences.cleansLinks },
                           idleSeconds: UserActivity.idleSeconds,
                           history: { HistoryWindow(accent: { preferences.accent }) })
        }
        registry.register(WindowSnapper.self) {
            WindowSnapper(context: $0, windows: AXWindowController(), displays: screens)
        }
        registry.register(AudioRouter.self) {
            AudioRouter(context: $0, system: audio, factory: ProcessTapEngineFactory(scheduler: $0.scheduler),
                        volumes: UserDefaults.standard.dictionary(forKey: "appVolumes") as? [String: Double] ?? [:],
                        save: { UserDefaults.standard.set($0, forKey: "appVolumes") })
        }
        registry.register(JumpBack.self) { JumpBack(context: $0, apps: SystemApps()) }
        registry.register(AgentAlerts.self) {
            AgentAlerts(context: $0, watcher: SystemAgentWatch(canResume: { registry.isEnabled(JumpBack.id) }))
        }
        registry.register(Agenda.self) { Agenda(context: $0, source: SystemCalendar()) }
        registry.register(TodoList.self) { TodoList(context: $0, store: dayBook) }
        registry.register(OutputWatch.self) { OutputWatch(context: $0, control: audio) }
        registry.register(Reminders.self) {
            Reminders(context: $0, idleSeconds: UserActivity.idleSeconds, every: { preferences.minutes($0) },
                      isBusy: { (registry.instance(of: Agenda.id) as? Agenda)?.isInMeeting ?? false })
        }
        registry.register(PetCompanion.self) { context in
            PetCompanion(
                context: context, kind: { preferences.pet }, idleSeconds: UserActivity.idleSeconds,
                abilities: {
                    PetAbilities(hasClipboard: registry.isEnabled(ClipboardVault.id),
                                 isKeepingAwake: (registry.instance(of: KeepAwake.id) as? KeepAwake)?.isHolding ?? false,
                                 canResume: registry.isEnabled(JumpBack.id))
                },
                bond: { preferences.bond }, keep: { preferences.bond = $0 },
                perform: { actions.perform(pet: $0) },
                makeSurface: {
                    PetWindow(displays: screens, scheduler: context.scheduler, accent: { preferences.accent },
                              outfit: { preferences.outfit })
                })
        }
        // `WindowsDrop` and `MaintenanceHooks` are not finished, so nobody can switch them on.
        return (registry, actions)
    }

    /// For the list in Settings.
    static var shortcuts: [(does: String, keys: String)] {
        [("Write a to-do", TodoList.chord.description), ("Clipboard history", ClipboardVault.historyChord.description),
         ("Hide everything", ScreenShareGuard.privacyChord.description),
         ("Put a window back", WindowSnapper.restoreChord.description)]
            + WindowSnapper.chords.map { ("Window: \($0.0.title.lowercased())", $0.1.description) }
    }

    static var defaultChords: [(String, Chord)] {
        [("clipboard history", ClipboardVault.historyChord), ("privacy", ScreenShareGuard.privacyChord), ("today", TodoList.chord),
         ("restore window", WindowSnapper.restoreChord)]
            + WindowSnapper.chords.map { ("snap \($0.0.rawValue)", $0.1) }
    }
}
