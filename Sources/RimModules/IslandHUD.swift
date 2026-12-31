import Foundation
import RimCore

/// What the island shows. Derived from state, so it can be tested and rendered
/// without a window.
public enum IslandContent: Equatable, Sendable {
    case idle
    case media(NowPlaying)
    case activity(title: String, progress: Double?)
    case hud(HUDState)

    @MainActor
    public static func from(_ store: StateStore) -> IslandContent {
        if let hud = store.hud { return .hud(hud) }
        // Music takes the island; a timer running beside it gets its own bubble.
        if let media = store.nowPlaying, media.isPlaying { return .media(media) }
        if let activity = store.activities.first {
            return .activity(title: activity.title, progress: activity.progress)
        }
        // A pause shows for a while, then the notch is its own again.
        if let media = store.nowPlaying, !media.isFaded { return .media(media) }
        return .idle
    }

    /// The second live thing, shown in a bubble next to the island.
    @MainActor
    public static func beside(_ store: StateStore) -> LiveActivity? {
        store.nowPlaying?.isPlaying == true ? store.activities.first : nil
    }
}

@MainActor
public protocol IslandSurface: AnyObject {
    func render(_ content: IslandContent, beside: LiveActivity?)
    func setHidden(_ hidden: Bool)
    /// Something was finished.
    func celebrate()
    /// Comes out on this page and waits there.
    func open(_ tab: IslandBrain.Tab)
    func close()
}

@MainActor
public protocol VolumeSource: AnyObject {
    /// Reports the output volume, 0...1, and whether it is muted, each time
    /// either changes.
    func observeVolume(_ handler: @escaping @MainActor (Double, Bool) -> Void) -> Lease
}

public final class IslandHUD: RimModule {
    public static let id = ModuleID("island-hud")
    public static let title = "Island HUD"
    public static let estimatedIdleCost = IdleCost.none
    public static let exclusiveResources: Set<ExclusiveResource> = [.islandSurface]

    private let context: ModuleContext
    private let makeSurface: @MainActor () -> IslandSurface
    private let volume: VolumeSource?
    private let brightness: BrightnessSource?
    private var sense = BrightnessSense()
    private var surface: IslandSurface?
    private var dismiss: Lease?

    public init(context: ModuleContext, volume: VolumeSource?, brightness: BrightnessSource? = nil,
                makeSurface: @escaping @MainActor () -> IslandSurface) {
        self.context = context
        self.volume = volume
        self.brightness = brightness
        self.makeSurface = makeSurface
    }

    public func start() throws {
        surface = makeSurface()
        // StateStore subscribed to the bus first, so it is already up to date here.
        context.subscribe(HUDRequested.self) { [weak self] in self?.hudChanged($0.hud) }
        context.subscribe(NowPlayingChanged.self) { [weak self] _ in self?.refresh() }
        context.subscribe(ActivityUpdated.self) { [weak self] _ in self?.refresh() }
        context.subscribe(ActivityEnded.self) { [weak self] _ in self?.refresh() }
        context.subscribe(PrivacyChanged.self) { [weak self] _ in self?.refresh() }
        context.subscribe(AppearanceChanged.self) { [weak self] _ in self?.refresh() }
        context.subscribe(FocusFinished.self) { [weak self] _ in
            guard let self, !context.store.isScreenShared else { return }
            surface?.celebrate()
        }
        context.subscribe(TodoFinished.self) { [weak self] event in
            guard let self, event.left == 0, !context.store.isScreenShared else { return }
            surface?.celebrate()
        }
        context.subscribe(IslandOpenRequested.self) { [weak self] event in
            guard let self, !context.store.isScreenShared else { return }
            surface?.open(event.tab)
        }
        // The notch empties while the pet is out.
        context.subscribe(PetRoaming.self) { [weak self] _ in self?.refresh() }
        if let volume {
            context.scope.hold(volume.observeVolume { [context] level, isMuted in
                context.bus.publish(HUDRequested(HUDState(kind: .volume, level: isMuted ? 0 : level,
                                                          text: isMuted ? "Muted" : "Volume")))
            })
        }
        if let brightness {
            context.scope.hold(brightness.observeBrightness { [weak self] level in
                guard let self, sense.isKey(level, at: ProcessInfo.processInfo.systemUptime) else { return }
                context.bus.publish(HUDRequested(HUDState(kind: .brightness, level: level, text: "Brightness")))
            })
        }
        refresh()
    }

    public func stop() {
        dismiss?.cancel()
        dismiss = nil
        surface?.close()
        surface = nil
    }

    private func hudChanged(_ hud: HUDState?) {
        dismiss?.cancel()
        dismiss = nil
        if let hud {
            let lease = context.scheduler.after(hud.seconds) { [context] in
                context.bus.publish(HUDRequested(nil))
            }
            context.scope.hold(lease)
            dismiss = lease
        }
        refresh()
    }

    private func refresh() {
        guard let surface else { return }
        // Out of the way entirely while the screen is shared.
        surface.setHidden(context.store.isScreenShared)
        let shared = context.store.isScreenShared
        surface.render(shared ? .idle : IslandContent.from(context.store),
                       beside: shared ? nil : IslandContent.beside(context.store))
    }
}
