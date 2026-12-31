import Foundation
import Observation

/// A track's cover picture, compared by where it came from.
public struct Artwork: Equatable, Sendable {
    public let id: String
    public let data: Data
    public init(id: String, data: Data) {
        self.id = id
        self.data = data
    }
    public static func == (a: Artwork, b: Artwork) -> Bool { a.id == b.id }
}

public struct NowPlaying: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var isPlaying: Bool
    /// The app it comes from.
    public var source: String
    public var appID: String?
    /// Seconds; nil when the app does not say.
    public var duration: Double?
    /// Seconds into the track when `measured` was taken.
    public var position: Double?
    public var measured: Date
    public var artwork: Artwork?
    /// Known only from the sound the app makes: there is no track to name.
    public var isBare: Bool
    /// Paused long enough to leave the notch, though it can still be resumed.
    public var isFaded = false

    public init(title: String, artist: String, isPlaying: Bool, source: String = "", appID: String? = nil,
                duration: Double? = nil, position: Double? = nil, measured: Date = .distantPast,
                artwork: Artwork? = nil, isBare: Bool = false) {
        self.title = title
        self.artist = artist
        self.isPlaying = isPlaying
        self.source = source
        self.appID = appID
        self.duration = duration
        self.position = position
        self.measured = measured
        self.artwork = artwork
        self.isBare = isBare
    }

    /// Seconds into the track at `moment`, carrying on from the last reading.
    public func elapsed(at moment: Date) -> Double? {
        guard let position else { return nil }
        let value = isPlaying ? position + moment.timeIntervalSince(measured) : position
        return min(max(0, value), duration ?? .greatestFiniteMagnitude)
    }

    /// How far through, 0...1, when both ends are known.
    public func fraction(at moment: Date) -> Double? {
        guard let duration, duration > 0, let elapsed = elapsed(at: moment) else { return nil }
        return elapsed / duration
    }
}

public struct ShelfItem: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let url: URL
    public init(url: URL, id: UUID = UUID()) {
        self.id = id
        self.url = url
    }
}

public struct HUDState: Equatable, Sendable {
    public enum Kind: Sendable, Equatable { case volume, brightness, charging, message, device, meeting }
    public var kind: Kind
    /// 0...1 for level HUDs.
    public var level: Double?
    public var text: String
    /// A picture of its own, by symbol name.
    public var symbol: String?
    /// Where a press on it leads.
    public var link: URL?
    /// Long enough to read, and to reach a button if it has one.
    public var seconds: TimeInterval { kind == .meeting ? 8 : kind == .device ? 3 : 1.6 }
    public init(kind: Kind, level: Double? = nil, text: String = "", symbol: String? = nil, link: URL? = nil) {
        self.symbol = symbol
        self.link = link
        self.kind = kind
        self.level = level.map { min(1, max(0, $0)) }
        self.text = text
    }
}

public struct LiveActivity: Equatable, Sendable, Identifiable {
    public let id: String
    public var title: String
    public var progress: Double?
    public init(id: String, title: String, progress: Double? = nil) {
        self.id = id
        self.title = title
        self.progress = progress
    }
}

public struct NowPlayingChanged: RimEvent { public let value: NowPlaying?; public init(_ value: NowPlaying?) { self.value = value } }
public struct ClipCaptured: RimEvent { public let clip: AdmittedClip; public init(_ clip: AdmittedClip) { self.clip = clip } }
public struct ClipboardCleared: RimEvent { public init() {} }
public struct ShelfAdded: RimEvent { public let items: [ShelfItem]; public init(_ items: [ShelfItem]) { self.items = items } }
public struct ShelfRemoved: RimEvent { public let ids: Set<UUID>; public init(_ ids: Set<UUID>) { self.ids = ids } }
public struct HUDRequested: RimEvent { public let hud: HUDState?; public init(_ hud: HUDState?) { self.hud = hud } }
public struct PrivacyChanged: RimEvent { public let isScreenShared: Bool; public init(_ shared: Bool) { isScreenShared = shared } }
public struct ActivityUpdated: RimEvent { public let activity: LiveActivity; public init(_ a: LiveActivity) { activity = a } }
public struct ActivityEnded: RimEvent { public let id: String; public init(_ id: String) { self.id = id } }
/// The pet left the notch, or came back.
public struct PetRoaming: RimEvent { public let isOut: Bool; public init(_ out: Bool) { isOut = out } }

/// The single reducer. Modules publish events; shells read state.
@MainActor @Observable
public final class StateStore {
    public static let clipLimit = 100
    public static let shelfLimit = 50

    public private(set) var nowPlaying: NowPlaying?
    public private(set) var clips: [AdmittedClip] = []
    public private(set) var shelf: [ShelfItem] = []
    public private(set) var hud: HUDState?
    public private(set) var activities: [LiveActivity] = []
    public private(set) var isScreenShared = false
    public private(set) var isPetOut = false
    public private(set) var activeScene: RimScene?
    public private(set) var battery: BatteryState?
    public private(set) var pinnedClips: Set<UUID> = []

    @ObservationIgnored private var leases: [Lease] = []

    /// Pinned items, then the rest, each most recent first.
    public var clipsPinnedFirst: [AdmittedClip] {
        clips.filter { pinnedClips.contains($0.id) } + clips.filter { !pinnedClips.contains($0.id) }
    }

    public init(bus: EventBus) {
        leases = [
            bus.subscribe(NowPlayingChanged.self) { [weak self] in self?.nowPlaying = $0.value },
            bus.subscribe(ClipCaptured.self) { [weak self] in self?.insert($0.clip) },
            bus.subscribe(ClipboardCleared.self) { [weak self] _ in
                self?.clips = []
                self?.pinnedClips = []
            },
            bus.subscribe(ClipPinToggled.self) { [weak self] in self?.togglePin($0.id) },
            bus.subscribe(ClipRemoved.self) { [weak self] event in
                self?.clips.removeAll { $0.id == event.id }
                self?.pinnedClips.remove(event.id)
            },
            bus.subscribe(SceneChanged.self) { [weak self] in self?.activeScene = $0.scene },
            bus.subscribe(BatteryChanged.self) { [weak self] in self?.battery = $0.battery },
            bus.subscribe(ShelfAdded.self) { [weak self] in self?.add($0.items) },
            bus.subscribe(ShelfRemoved.self) { [weak self] event in
                self?.shelf.removeAll { event.ids.contains($0.id) }
            },
            bus.subscribe(HUDRequested.self) { [weak self] in self?.hud = $0.hud },
            bus.subscribe(PrivacyChanged.self) { [weak self] in self?.isScreenShared = $0.isScreenShared },
            bus.subscribe(PetRoaming.self) { [weak self] in self?.isPetOut = $0.isOut },
            bus.subscribe(ActivityUpdated.self) { [weak self] in self?.upsert($0.activity) },
            bus.subscribe(ActivityEnded.self) { [weak self] event in
                self?.activities.removeAll { $0.id == event.id }
            },
        ]
    }

    private func togglePin(_ id: UUID) {
        guard clips.contains(where: { $0.id == id }) else { return }
        if pinnedClips.remove(id) == nil { pinnedClips.insert(id) }
    }

    private func insert(_ clip: AdmittedClip) {
        // Copying a pinned item again keeps it pinned.
        for old in clips where old.text == clip.text {
            if pinnedClips.remove(old.id) != nil { pinnedClips.insert(clip.id) }
        }
        clips.removeAll { $0.text == clip.text }
        clips.insert(clip, at: 0)
        while clips.count > Self.clipLimit, let oldest = clips.lastIndex(where: { !pinnedClips.contains($0.id) }) {
            clips.remove(at: oldest)
        }
    }

    private func add(_ items: [ShelfItem]) {
        for item in items where !shelf.contains(where: { $0.url.standardizedFileURL == item.url.standardizedFileURL }) {
            shelf.append(item)
        }
        if shelf.count > Self.shelfLimit { shelf.removeFirst(shelf.count - Self.shelfLimit) }
    }

    private func upsert(_ activity: LiveActivity) {
        if let index = activities.firstIndex(where: { $0.id == activity.id }) {
            activities[index] = activity
        } else {
            activities.insert(activity, at: 0)
        }
    }
}
