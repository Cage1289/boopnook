import Foundation
import Observation
import RimCore

/// A whole look: colours, a little landscape and whatever drifts through it.
public enum AccentTheme: String, CaseIterable, Sendable {
    case aurora, ember, lagoon, graphite
    case sakura, matcha, honey, candy, lullaby, snowday
    public var title: String {
        switch self {
        case .candy: return "Cotton Candy"
        case .snowday: return "Snow Day"
        default: return rawValue.capitalized
        }
    }
}

/// Something for a pet to wear.
public enum Outfit: String, CaseIterable, Sendable {
    case none, bow, flowers, crown, glasses, beanie, party, scarf
    public var title: String {
        switch self {
        case .none: return "Just fur"
        case .party: return "Party hat"
        default: return rawValue.capitalized
        }
    }
}

/// Who lives at the notch.
public enum PetKind: String, CaseIterable, Sendable {
    case eyes, cat, dog, bunny, fox, panda, hamster, axolotl
    public var title: String { self == .eyes ? "Just eyes" : name }
    public var name: String {
        switch self {
        case .eyes: return "Boop"
        case .cat: return "Mochi"
        case .dog: return "Biscuit"
        case .bunny: return "Pudding"
        case .fox: return "Maple"
        case .panda: return "Dumpling"
        case .hamster: return "Peanut"
        case .axolotl: return "Bubbles"
        }
    }
    /// What it says when it is pleased.
    public var sound: String {
        switch self {
        case .eyes: return "Hi!"
        case .cat: return "Mrrp!"
        case .dog: return "Boof!"
        case .bunny: return "Binky!"
        case .fox: return "Yip!"
        case .panda: return "Nom nom!"
        case .hamster: return "Squeak!"
        case .axolotl: return "Blub blub!"
        }
    }
}

@MainActor
public protocol PreferenceStore: AnyObject {
    func string(_ key: String) -> String?
    func set(_ value: String, for key: String)
}

@MainActor @Observable
public final class Preferences {
    @ObservationIgnored private let store: PreferenceStore
    public var accent: AccentTheme { didSet { store.set(accent.rawValue, for: "accent") } }
    public var cleansLinks: Bool { didSet { store.set(cleansLinks ? "yes" : "no", for: "cleansLinks") } }
    public var pet: PetKind { didSet { store.set(pet.rawValue, for: "pet") } }
    public var outfit: Outfit { didSet { store.set(outfit.rawValue, for: "outfit") } }
    /// The display the island lives on; empty lets Boopnook choose.
    public var display: String { didSet { store.set(display, for: "display") } }
    /// A file dragged off the shelf leaves it.
    public var emptiesShelf: Bool { didSet { store.set(emptiesShelf ? "yes" : "no", for: "emptiesShelf") } }
    public var bond: PetBond {
        didSet {
            if let data = try? JSONEncoder().encode(bond) { store.set(String(decoding: data, as: UTF8.self), for: "petBond") }
        }
    }
    public private(set) var nudges: [Nudge: Int]

    /// Minutes between reminders of this sort; 0 is off.
    public func minutes(_ nudge: Nudge) -> Int { nudges[nudge] ?? nudge.usual }
    public func set(_ nudge: Nudge, minutes: Int) {
        nudges[nudge] = minutes
        store.set(String(minutes), for: "nudge-\(nudge.rawValue)")
    }

    public init(store: PreferenceStore) {
        self.store = store
        accent = store.string("accent").flatMap(AccentTheme.init) ?? .aurora
        cleansLinks = store.string("cleansLinks") == "yes"
        pet = store.string("pet").flatMap(PetKind.init) ?? .cat
        outfit = store.string("outfit").flatMap(Outfit.init) ?? .none
        display = store.string("display") ?? ""
        emptiesShelf = store.string("emptiesShelf") != "no"
        bond = store.string("petBond").flatMap { try? JSONDecoder().decode(PetBond.self, from: Data($0.utf8)) } ?? PetBond()
        nudges = Dictionary(uniqueKeysWithValues: Nudge.allCases.compactMap { nudge in
            store.string("nudge-\(nudge.rawValue)").flatMap(Int.init).map { (nudge, max(0, $0)) }
        })
    }
}

public struct AppearanceChanged: RimEvent { public init() {} }

/// Everything the control panel draws. A section is nil when its module is off.
public struct PanelData: Equatable, Sendable {
    public struct Clip: Equatable, Sendable, Identifiable {
        public let id: UUID
        public let preview: String
        public let isPinned: Bool
        public init(id: UUID = UUID(), preview: String, isPinned: Bool = false) {
            self.id = id
            self.preview = preview
            self.isPinned = isPinned
        }
    }
    public struct File: Equatable, Sendable, Identifiable {
        public let id: UUID
        public let url: URL
        public init(id: UUID = UUID(), url: URL) {
            self.id = id
            self.url = url
        }
    }
    public struct Feature: Equatable, Sendable, Identifiable {
        public let id: ModuleID
        public let title: String
        public let isOn: Bool
        public let note: String?
        public let needs: [Permission]
        public init(id: ModuleID, title: String, isOn: Bool, note: String? = nil, needs: [Permission] = []) {
            self.id = id
            self.title = title
            self.isOn = isOn
            self.note = note
            self.needs = needs
        }
    }

    public var accent = AccentTheme.aurora
    public var scene: RimScene?
    public var nowPlaying: NowPlaying?
    /// The position in the track can be moved.
    public var canControlPlayer = false
    public var cpu: Double?
    public var battery: BatteryState?
    public var keepingAwake: Bool?
    public var apps: [AudioApp]?
    public var mixerNote: String?
    public var canSnap = false
    public var canRestore = false
    public var hasFocusTimer = false
    public var focus: String?
    public var clips: [Clip]?
    public var files: [File]?
    /// Titles, copies and file names are withheld while the screen is shared.
    public var isPrivate = false
    public var cleansLinks = false
    public var features: [Feature] = []
    public var pet = PetKind.eyes
    public var outfit = Outfit.none
    /// The pet is let out onto the screen.
    public var petRoams = false
    public var jump: JumpList?
    /// Meetings on now and to come, or nil while the calendar is off.
    public var events: [CalendarEvent]?
    /// The calendar is on and waiting to be allowed.
    public var needsCalendar = false
    public var todos: [Todo]?
    public var note = ""
    public var outputs: [SoundOutput]?
    public var bond = PetBond()
    public var emptiesShelf = true

    /// The next meeting, once it is close enough to matter.
    public func meetingSoon(at moment: Date) -> CalendarEvent? {
        events?.first { $0.start.timeIntervalSince(moment) <= 600 && $0.end > moment && moment.timeIntervalSince($0.start) < 600 }
    }

    public init() {}
}

/// Turns module state into what the panel shows, and panel taps into module calls.
@MainActor
public final class PanelModel {
    public static let clipLimit = 6
    /// Scenes have no switch of their own.
    public static let unlisted: Set<ModuleID> = [SceneController.id]

    public let registry: ModuleRegistry
    public let preferences: Preferences

    public init(registry: ModuleRegistry, preferences: Preferences) {
        self.registry = registry
        self.preferences = preferences
    }

    private func module<M: RimModule>(_ type: M.Type) -> M? { registry.instance(of: M.id) as? M }

    public func data() -> PanelData {
        let store = registry.services.store
        var data = PanelData()
        data.accent = preferences.accent
        data.cleansLinks = preferences.cleansLinks
        data.pet = preferences.pet
        data.outfit = preferences.outfit
        data.petRoams = registry.isEnabled(PetCompanion.id)
        data.jump = module(JumpBack.self)?.list()
        data.isPrivate = store.isScreenShared
        data.scene = store.activeScene
        data.battery = store.battery
        data.cpu = module(SystemMonitor.self)?.sample()
        data.keepingAwake = module(KeepAwake.self)?.isHolding
        if let mixer = module(AudioRouter.self) {
            data.apps = mixer.apps()
            data.mixerNote = mixer.trouble
        }
        if let snapper = module(WindowSnapper.self) {
            data.canSnap = true
            data.canRestore = snapper.canRestore
        }
        data.bond = preferences.bond
        data.emptiesShelf = preferences.emptiesShelf
        data.events = module(Agenda.self).map { data.isPrivate ? [] : $0.upcoming }
        if case .blocked = registry.state(of: Agenda.id) { data.needsCalendar = true }
        if let list = module(TodoList.self) {
            data.todos = data.isPrivate ? [] : list.visible
            data.note = data.isPrivate ? "" : list.book.note
        }
        data.outputs = module(OutputWatch.self)?.outputs
        data.hasFocusTimer = module(FocusTimer.self) != nil
        data.focus = store.activities.first { $0.id == FocusTimer.activityID }?.title
        data.nowPlaying = data.isPrivate ? nil : store.nowPlaying
        data.canControlPlayer = data.nowPlaying != nil && module(NowPlayingFeed.self)?.canSeek == true
        if module(ClipboardVault.self) != nil {
            data.clips = data.isPrivate ? [] : store.clipsPinnedFirst.prefix(Self.clipLimit).map {
                let line = $0.text.split(whereSeparator: \.isNewline).joined(separator: " ")
                return PanelData.Clip(id: $0.id, preview: String(line.prefix(60)),
                                      isPinned: store.pinnedClips.contains($0.id))
            }
        }
        if module(FileShelf.self) != nil {
            data.files = data.isPrivate ? [] : store.shelf.map { PanelData.File(id: $0.id, url: $0.url) }
        }
        data.features = registry.modules.filter { !Self.unlisted.contains($0.id) }.map(feature)
        return data
    }

    /// An entry left by an older build looks switched on in System Settings and does nothing.
    static func ask(_ permission: Permission) -> String {
        switch permission {
        case .accessibility: return "Needs Accessibility. If Boopnook is missing from the list, drag it in from Finder. If it is on already, remove it with − first"
        case .calendar: return "Needs your calendar"
        default: return "Needs permission"
        }
    }

    private func feature(_ info: ModuleInfo) -> PanelData.Feature {
        var note: String?
        var needs: [Permission] = []
        switch registry.state(of: info.id) {
        case .blocked(let missing):
            needs = missing.sorted { $0.rawValue < $1.rawValue }
            note = needs.map(Self.ask).joined(separator: ". ")
        case .conflicted(let other): note = "Conflicts with \(other)"
        case .failed(let message): note = "Failed: \(message)"
        case .running:
            if let taken = registry.services.hotkeys.unavailable[info.id] {
                note = "Shortcut taken: " + taken.map(\.description).joined(separator: " ")
            }
        case .disabled: break
        }
        return PanelData.Feature(id: info.id, title: info.title, isOn: registry.isEnabled(info.id),
                                 note: note, needs: needs)
    }

    public func toggle(_ id: ModuleID) {
        registry.setEnabled(id, !registry.isEnabled(id), userInitiated: true)
    }

    /// Starting a scene switches on whatever it needs; none of it needs a permission.
    public func toggle(_ scene: RimScene) {
        var needed = [SceneController.id]
        if scene.focusMinutes != nil { needed.append(FocusTimer.id) }
        if scene.keepsAwake { needed.append(KeepAwake.id) }
        if scene.hidesContent { needed.append(ScreenShareGuard.id) }
        for id in needed where !registry.isEnabled(id) { registry.setEnabled(id, true) }
        module(SceneController.self)?.toggle(scene)
    }

    public func enable(_ id: ModuleID) {
        guard !registry.isEnabled(id) else { return }
        registry.setEnabled(id, true, userInitiated: true)
    }
    public func playback(_ command: PlayerCommand) { module(NowPlayingFeed.self)?.control(command) }
    public func refreshPlayback() { module(NowPlayingFeed.self)?.refresh() }
    /// Dropping files switches the shelf on if it was off.
    public func shelve(_ urls: [URL]) {
        enable(FileShelf.id)
        addFiles(urls)
    }
    public func setVolume(_ volume: Double, for appID: String) {
        module(AudioRouter.self)?.setVolume(volume, for: appID)
    }
    public func snap(_ zone: SnapZone) { module(WindowSnapper.self)?.snap(zone) }
    public func restoreWindow() { module(WindowSnapper.self)?.restore() }
    public func startFocus(minutes: Int) { module(FocusTimer.self)?.begin(minutes: minutes) }
    public func endFocus() { module(FocusTimer.self)?.end() }
    public func toggleKeepAwake() {
        if module(KeepAwake.self) == nil { registry.setEnabled(KeepAwake.id, true) }
        module(KeepAwake.self)?.toggle()
    }
    public func addFiles(_ urls: [URL]) { module(FileShelf.self)?.add(urls) }
    public func removeFile(_ id: UUID) { module(FileShelf.self)?.remove(id) }
    public func pin(_ id: UUID) { registry.services.bus.publish(ClipPinToggled(id)) }
    public func removeClip(_ id: UUID) { registry.services.bus.publish(ClipRemoved(id)) }
    public func clipText(_ id: UUID) -> String? { registry.services.store.clips.first { $0.id == id }?.text }
    public func setAccent(_ accent: AccentTheme) {
        preferences.accent = accent
        registry.services.bus.publish(AppearanceChanged())
    }
    public func toggleCleansLinks() { preferences.cleansLinks.toggle() }
    public func setPet(_ pet: PetKind) {
        preferences.pet = pet
        registry.services.bus.publish(AppearanceChanged())
    }
    public func setOutfit(_ outfit: Outfit) {
        preferences.outfit = outfit
        registry.services.bus.publish(AppearanceChanged())
    }
    public func addTodo(_ text: String) {
        enable(TodoList.id)
        module(TodoList.self)?.add(text)
    }
    public func toggleTodo(_ id: UUID) { module(TodoList.self)?.toggle(id) }
    public func removeTodo(_ id: UUID) { module(TodoList.self)?.remove(id) }
    public func write(note: String) { module(TodoList.self)?.write(note: note) }
    public func choose(output: String) { module(OutputWatch.self)?.choose(output) }
    public func setDisplay(_ id: String) {
        preferences.display = id
        registry.services.bus.publish(AppearanceChanged())
    }
    public func play(_ trick: PetTrick) {
        enable(PetCompanion.id)
        module(PetCompanion.self)?.play(trick)
    }

    public func follow(_ link: RimLink) {
        switch link {
        case .focus(let minutes):
            enable(FocusTimer.id)
            startFocus(minutes: minutes)
        case .endFocus: endFocus()
        case .scene(let scene): toggle(scene)
        case .awake(let wanted):
            if wanted == nil || wanted != (module(KeepAwake.self)?.isHolding ?? false) { toggleKeepAwake() }
        case .todo(let text): addTodo(text)
        case .pet(let trick): play(trick)
        case .open(let tab): registry.services.bus.publish(IslandOpenRequested(tab))
        // The shell's own.
        case .settings: break
        }
    }

    public func jump(to bundleID: String) { module(JumpBack.self)?.open(bundleID) }
    public func open(web: URL) { module(JumpBack.self)?.open(web: web) }
    public func resume(_ session: CodingSession) { module(JumpBack.self)?.resume(session) }
}
