import Foundation
import RimCore

public enum PlayerCommand: Equatable, Sendable {
    case previous, playPause, next
    /// Seconds into the track.
    case seek(Double)

    /// A jump of so many seconds from where the track is now.
    public static func skip(_ seconds: Double, in track: NowPlaying, at moment: Date) -> PlayerCommand? {
        guard let elapsed = track.elapsed(at: moment) else { return nil }
        return .seek(min(max(0, elapsed + seconds), track.duration ?? .greatestFiniteMagnitude))
    }
}

/// What a player says when asked.
public struct PlayerState: Equatable, Sendable {
    public var isPlaying: Bool
    public var title: String
    public var artist: String
    public var duration: Double?
    public var position: Double?
    public var artwork: Artwork?

    public init(isPlaying: Bool, title: String, artist: String, duration: Double? = nil,
                position: Double? = nil, artwork: Artwork? = nil) {
        self.isPlaying = isPlaying
        self.title = title
        self.artist = artist
        self.duration = duration
        self.position = position
        self.artwork = artwork
    }
}

@MainActor
public protocol PlayerEvents: AnyObject {
    /// Delivers each player's notice with its name and fields as text.
    func observe(_ handler: @escaping @MainActor (_ player: String, _ info: [String: String]) -> Void) -> Lease
    /// Asks a player to do something. macOS asks the user the first time.
    func send(_ command: PlayerCommand, to player: String)
    /// Asks what a player is playing. Answers nil for one that is not running,
    /// which it never launches, and when Boopnook has not been allowed to ask.
    func query(_ player: String, reply: @escaping @MainActor (PlayerState?) -> Void)
    func isRunning(_ player: String) -> Bool
    /// A browser's tabs on the sites in `BrowserMedia`. Nil when Boopnook may not ask.
    func tabs(of appID: String, reply: @escaping @MainActor ([BrowserTab]?) -> Void)
    /// Fetches a cover from one of those sites.
    func cover(at url: URL, reply: @escaping @MainActor (Artwork) -> Void)
    /// Presses the Mac's play, next or previous key, which reaches whatever
    /// macOS holds to be playing. Needs Accessibility.
    func press(_ command: PlayerCommand)
}

/// What is playing. The Mac's own now-playing service says, when it can be had.
///
/// Otherwise: Music and Spotify are asked about their tracks and told what to
/// do. Any other app is noticed from the sound it makes, named from its tabs if
/// it is a browser, and driven with the media keys.
public final class NowPlayingFeed: RimModule {
    public static let id = ModuleID("now-playing")
    public static let title = "Now Playing"
    public static let estimatedIdleCost = IdleCost.none
    public static let players = ["Music": "com.apple.Music", "Spotify": "com.spotify.client"]
    /// Long enough that a notification's ding is not taken for music.
    static let startDelay: TimeInterval = 0.8
    /// Long enough to ride over the gap between tracks. A web page's output
    /// stays open some seconds after a pause before this even starts.
    static let stopDelay: TimeInterval = 1.5
    /// A browser moves to the next song without telling anyone. Asking starts a
    /// process, so not too often; opening the island asks at once.
    static let tabInterval: TimeInterval = 10
    /// A site that stops naming a song has paused it. Sound that goes on longer
    /// than this is something else.
    static let nameGrace: TimeInterval = 15
    /// How long a paused track stays beside the notch.
    static let fadeAfter: TimeInterval = 8
    /// And how long a browser's stays ready to be resumed.
    static let forgetAfter: TimeInterval = 300
    /// The helper says it is ready at once, if it is going to.
    static let readyTimeout: TimeInterval = 3
    /// Sound this long with nothing from the service means it cannot see.
    static let blindAfter: TimeInterval = 15

    private let context: ModuleContext
    private let events: PlayerEvents
    private let audio: AudioSystem?
    private let center: MediaCenter?
    private let now: () -> Date
    /// The service is not to be had, so the public ways are in use.
    private var usesFallback = false
    private var isFallbackStarted = false
    private var isCenterReady = false
    private var hasHeardCenter = false
    private var media: NowPlaying?
    private var cover: Artwork?
    private var blindness: Lease?
    /// What a player has told us.
    private var track: NowPlaying?
    /// What sound tells us, playing or paused.
    private var ambient: NowPlaying?
    /// Whether `ambient`'s app is making sound right now.
    private var isHeard = false
    /// Paused from the island, while the app still holds its output open.
    private var isHeld = false
    private var published: NowPlaying?
    private var pending: Lease?
    private var waiting: String?
    private var isStarted = false
    private var tabPoll: Lease?
    private var naming: Lease?
    private var forgetting: Lease?
    private var fading: Lease?
    private var fadingItem: String?
    private var fadedItem: String?
    /// Browsers Boopnook has been told not to ask.
    private var refused: Set<String> = []

    public init(context: ModuleContext, players: PlayerEvents, audio: AudioSystem? = nil,
                center: MediaCenter? = nil, now: @escaping () -> Date = Date.init) {
        self.context = context
        events = players
        self.audio = audio
        self.center = center
        self.now = now
    }

    public func start() throws {
        isStarted = true
        if let audio { context.scope.hold(audio.observeChanges { [weak self] in self?.soundChanged() }) }
        guard let center else { return useFallback() }
        context.scope.hold(center.observe({ [weak self] in self?.heard($0) },
                                          failed: { [weak self] in self?.useFallback() }))
        let lease = context.scheduler.after(Self.readyTimeout) { [weak self] in
            guard let self, !isCenterReady else { return }
            useFallback()
        }
        context.scope.hold(lease)
        soundChanged()
    }

    public func stop() {
        isStarted = false
        for lease in [pending, tabPoll, naming, forgetting, fading, blindness] { lease?.cancel() }
        (pending, tabPoll, naming, forgetting, fading, blindness) = (nil, nil, nil, nil, nil, nil)
        track = nil
        ambient = nil
        media = nil
        cover = nil
        isHeard = false
        isHeld = false
        published = nil
        context.bus.publish(NowPlayingChanged(nil))
    }

    // MARK: the service

    private func heard(_ message: MediaItem.Message) {
        guard isStarted, let center else { return }
        switch message {
        case .ready:
            isCenterReady = true
        case .nothing:
            media = nil
            if !usesFallback { publish() }
        case .item(let item):
            isCenterReady = true
            hasHeardCenter = true
            // It can see after all.
            if usesFallback { dropFallback() }
            blindness?.cancel()
            blindness = nil
            if let id = item.artworkID, let data = item.artwork { cover = Artwork(id: id, data: data) }
            let app = center.name(of: item.appID)
            var new = NowPlaying(title: item.title, artist: item.artist.isEmpty ? app : item.artist,
                                 isPlaying: item.isPlaying, source: app, appID: item.appID,
                                 duration: item.duration, position: item.position, measured: now())
            // The picture can follow the title by a moment.
            new.artwork = item.artworkID.flatMap { $0 == cover?.id ? cover : nil }
                ?? (media?.title == new.title && media?.appID == new.appID ? media?.artwork : nil)
            media = new
            publish()
        }
    }

    private func useFallback() {
        guard isStarted, !usesFallback else { return }
        usesFallback = true
        media = nil
        if !isFallbackStarted {
            isFallbackStarted = true
            context.scope.hold(events.observe { [weak self] in self?.received(player: $0, info: $1) })
        }
        soundChanged()
        // A player may already be half way through a song.
        for player in Self.players.keys.sorted() { ask(player) }
        publish()
    }

    private func dropFallback() {
        usesFallback = false
        for lease in [pending, tabPoll, naming, forgetting] { lease?.cancel() }
        (pending, tabPoll, naming, forgetting) = (nil, nil, nil, nil)
        track = nil
        ambient = nil
        isHeard = false
        isHeld = false
    }

    /// The service can answer and still be shut to us, so silence from it is not
    /// taken on trust while an app is plainly playing.
    private func watchForBlindness() {
        guard !hasHeardCenter else { return }
        guard bare() != nil else {
            blindness?.cancel()
            blindness = nil
            return
        }
        guard blindness == nil else { return }
        let lease = context.scheduler.after(Self.blindAfter) { [weak self] in
            guard let self else { return }
            blindness = nil
            if !hasHeardCenter, bare() != nil { useFallback() }
        }
        blindness = lease
        context.scope.hold(lease)
    }

    /// The player that can be told what to do, when the track shown is its own.
    public var player: String? {
        guard usesFallback else { return nil }
        return published.flatMap { !$0.isBare && Self.players[$0.source] != nil ? $0.source : nil }
    }

    /// The position shown can be moved.
    public var canSeek: Bool {
        published?.duration != nil && (!usesFallback || player != nil)
    }

    public func control(_ command: PlayerCommand) {
        if !usesFallback { return tellCenter(command) }
        guard let player, var current = track else { return pressKey(command) }
        events.send(command, to: player)
        // Show the change at once; the player's own notice confirms it.
        let moment = now()
        switch command {
        case .playPause:
            current.position = current.elapsed(at: moment)
            current.isPlaying.toggle()
        case .seek(let seconds):
            current.position = seconds
        case .previous, .next:
            return
        }
        current.measured = moment
        track = current
        publish()
    }

    private func tellCenter(_ command: PlayerCommand) {
        guard let center, var current = media else { return }
        center.send(command)
        // Show the change at once; the service confirms it.
        let moment = now()
        switch command {
        case .playPause:
            current.position = current.elapsed(at: moment)
            current.isPlaying.toggle()
        case .seek(let seconds):
            current.position = seconds
        case .previous, .next:
            return
        }
        current.measured = moment
        media = current
        publish()
    }

    /// Anything that is not a player is driven the way the keyboard drives it.
    private func pressKey(_ command: PlayerCommand) {
        guard let current = ambient, published?.appID == current.appID else { return }
        if case .seek = command { return }
        guard context.permissions.status(of: .accessibility) == .granted else {
            context.permissions.request(.accessibility)
            context.bus.publish(HUDRequested(HUDState(kind: .message,
                                                      text: "Allow Boopnook in Accessibility to control this")))
            return
        }
        events.press(command)
        guard case .playPause = command else {
            // The next name arrives with the next look.
            let lease = context.scheduler.after(1.2) { [weak self] in self?.askBrowserNow() }
            context.scope.hold(lease)
            return
        }
        isHeld = current.isPlaying
        ambient = changed(current, playing: !current.isPlaying)
        forgetting?.cancel()
        if current.isPlaying {
            forgetLater()
        } else if !isHeard {
            // Nothing came of it if no sound follows.
            let lease = context.scheduler.after(4) { [weak self] in
                guard let self, !isHeard, let item = ambient, item.isPlaying else { return }
                ambient = changed(item, playing: false)
                publish()
            }
            context.scope.hold(lease)
        }
        publish()
    }

    /// The island is about to be shown, so read again.
    public func refresh() {
        guard usesFallback else { return }
        if let player { ask(player) }
        askBrowserNow()
    }

    public static func parse(_ info: [String: String], at moment: Date = .distantPast) -> NowPlaying? {
        let state = info["Player State"]
        guard state == "Playing" || state == "Paused", let title = info["Name"], !title.isEmpty else { return nil }
        // Spotify says "Duration" and Music "Total Time", both in milliseconds.
        let duration = (info["Duration"] ?? info["Total Time"]).flatMap(Double.init).map { $0 / 1000 }
        return NowPlaying(title: title, artist: info["Artist"] ?? "", isPlaying: state == "Playing",
                          duration: duration, position: info["Playback Position"].flatMap(Double.init),
                          measured: moment)
    }

    /// The app heard, if any. Call and pro audio apps are not "now playing".
    static func audible(_ processes: [AudioProcess], ownPID: Int32) -> AudioProcess? {
        processes.filter {
            $0.isPlaying && $0.isUserApp && $0.pid != ownPID && !AudioRoutingPlanner.isBypassed($0.appID)
        }.min { $0.appID < $1.appID }
    }

    private func received(player: String, info: [String: String]) {
        guard usesFallback else { return }
        guard let new = Self.parse(info, at: now()) else {
            // One player quitting must not clear what another is playing.
            if track?.source == player {
                track = nil
                publish()
            }
            return
        }
        guard new.isPlaying || track == nil || track?.source == player else { return }
        adopt(new, from: player)
        ask(player)
    }

    private func ask(_ player: String) {
        events.query(player) { [weak self] state in
            guard let self, isStarted, usesFallback, let state,
                  // A paused player does not take over from another.
                  state.isPlaying || track == nil || track?.source == player else { return }
            adopt(NowPlaying(title: state.title, artist: state.artist, isPlaying: state.isPlaying,
                             duration: state.duration, position: state.position, measured: now(),
                             artwork: state.artwork), from: player)
        }
    }

    private func adopt(_ new: NowPlaying, from player: String) {
        var new = new
        new.source = player
        new.appID = Self.players[player]
        // A notice carries less than an answer did; keep what is still true.
        if let old = track, old.source == player, old.title == new.title, old.artist == new.artist {
            new.artwork = new.artwork ?? old.artwork
            new.duration = new.duration ?? old.duration
            new.position = new.position ?? old.elapsed(at: new.measured)
        }
        track = new
        publish()
    }

    // MARK: sound

    private func bare() -> NowPlaying? {
        guard let audio, let process = Self.audible(audio.processes(), ownPID: audio.ownPID) else { return nil }
        // Safari and web views play from a shared system process.
        let isWeb = process.bundleID == "com.apple.WebKit.GPU"
        let name = isWeb ? "Safari" : process.name
        return NowPlaying(title: name, artist: "Playing sound", isPlaying: true, source: name,
                          appID: isWeb ? "com.apple.Safari" : process.appID, measured: now(), isBare: true)
    }

    private func changed(_ item: NowPlaying, playing: Bool) -> NowPlaying {
        var item = item
        item.isPlaying = playing
        item.measured = now()
        if item.isBare { item.artist = playing ? "Playing sound" : "Paused" }
        return item
    }

    private func soundChanged() {
        guard usesFallback else { return watchForBlindness() }
        // A player that quit may not have said goodbye.
        if let source = track?.source, !events.isRunning(source) {
            track = nil
            publish()
        }
        let heard = bare()?.appID
        guard heard != (isHeard ? ambient?.appID : nil) else {
            pending?.cancel()
            pending = nil
            return
        }
        // Listeners fire often; do not restart a wait for the same thing.
        guard pending == nil || waiting != heard else { return }
        pending?.cancel()
        waiting = heard
        let lease = context.scheduler.after(heard == nil ? Self.stopDelay : Self.startDelay) { [weak self] in
            guard let self else { return }
            pending = nil
            if let found = bare() { began(found) } else { stopped() }
        }
        pending = lease
        context.scope.hold(lease)
    }

    private func began(_ found: NowPlaying) {
        forgetting?.cancel()
        naming?.cancel()
        isHeard = true
        isHeld = false
        // The same app again is most likely the same thing resumed.
        if let last = ambient, last.appID == found.appID, !last.isBare {
            ambient = changed(last, playing: true)
        } else {
            ambient = found
        }
        publish()
        followTabs()
    }

    private func stopped() {
        isHeard = false
        naming?.cancel()
        tabPoll?.cancel()
        tabPoll = nil
        if let last = ambient {
            // Unnamed sound that ends by itself is simply over. A named song, or
            // anything paused from the island, can be resumed.
            if last.isBare, !isHeld {
                ambient = nil
            } else {
                if last.isPlaying { ambient = changed(last, playing: false) }
                forgetLater()
            }
        }
        isHeld = false
        publish()
    }

    private func forgetLater() {
        forgetting?.cancel()
        let lease = context.scheduler.after(Self.forgetAfter) { [weak self] in
            guard let self, ambient?.isPlaying == false else { return }
            ambient = nil
            publish()
        }
        forgetting = lease
        context.scope.hold(lease)
    }

    // MARK: browsers

    /// While a browser is the one making sound, keep asking what it has open.
    private func followTabs() {
        tabPoll?.cancel()
        tabPoll = nil
        guard let appID = ambient?.appID, BrowserMedia.browsers[appID] != nil, !refused.contains(appID) else { return }
        let lease = context.scheduler.repeating(every: Self.tabInterval) { [weak self] in self?.askBrowser(appID) }
        tabPoll = lease
        context.scope.hold(lease)
        askBrowser(appID)
    }

    private func askBrowserNow() {
        guard tabPoll != nil, let appID = ambient?.appID else { return }
        askBrowser(appID)
    }

    private func askBrowser(_ appID: String) {
        events.tabs(of: appID) { [weak self] tabs in
            guard let self, isStarted, isHeard, ambient?.appID == appID else { return }
            guard let tabs else {
                refused.insert(appID)
                tabPoll?.cancel()
                tabPoll = nil
                return
            }
            name(tabs, in: appID)
        }
    }

    private func name(_ tabs: [BrowserTab], in appID: String) {
        guard let found = BrowserMedia.pick(tabs) else {
            // Two that could be it: stay with what is shown.
            guard !tabs.contains(where: { BrowserMedia.read($0) != nil }),
                  let named = ambient, !named.isBare, named.isPlaying else { return }
            // No tab holds a song any more, so it has been paused or closed.
            ambient = changed(named, playing: false)
            publish()
            let lease = context.scheduler.after(Self.nameGrace) { [weak self] in
                guard let self, isHeard, ambient?.isPlaying == false, let other = bare() else { return }
                ambient = other
                publish()
            }
            naming = lease
            context.scope.hold(lease)
            return
        }
        naming?.cancel()
        var named = NowPlaying(title: found.title, artist: found.artist, isPlaying: !isHeld,
                               source: appID == "com.apple.Safari" ? "Safari" : "Chrome", appID: appID,
                               measured: now())
        if let old = ambient, old.title == named.title {
            named.artwork = old.artwork
            // Unchanged news is not a new reading.
            if old.isPlaying == named.isPlaying { named.measured = old.measured }
        }
        ambient = named
        publish()
        guard named.artwork == nil, let url = found.cover else { return }
        events.cover(at: url) { [weak self] artwork in
            guard let self, isStarted, ambient?.title == named.title else { return }
            ambient?.artwork = artwork
            publish()
        }
    }

    // MARK: what is shown

    private func publish() {
        // A playing track beats everything; then whatever else is playing; then
        // whichever was paused last.
        var shown = usesFallback ? track : media
        if usesFallback, track?.isPlaying != true, let ambient, ambient.appID != track?.appID,
           ambient.isPlaying || track.map({ !ambient.isBare && ambient.measured >= $0.measured }) ?? true {
            shown = ambient
        }
        if let item = shown, !item.isPlaying {
            let key = "\(item.appID ?? item.source)|\(item.title)"
            if key != fadedItem, key != fadingItem { fadeLater(key) }
            shown?.isFaded = key == fadedItem
        } else {
            fading?.cancel()
            (fading, fadingItem, fadedItem) = (nil, nil, nil)
        }
        guard shown != published else { return }
        published = shown
        context.bus.publish(NowPlayingChanged(shown))
    }

    private func fadeLater(_ key: String) {
        fading?.cancel()
        fadingItem = key
        let lease = context.scheduler.after(Self.fadeAfter) { [weak self] in
            guard let self else { return }
            fadingItem = nil
            fadedItem = key
            publish()
        }
        fading = lease
        context.scope.hold(lease)
    }
}

/// The colour a cover is remembered by.
public enum ArtTint {
    public struct Colour: Equatable, Sendable {
        public var red, green, blue: Double
    }

    /// Averages the pixels, letting vivid ones speak loudest, then brightens the
    /// result enough to read against black. `rgba` is four bytes a pixel.
    public static func pick(rgba: [UInt8]) -> Colour? {
        var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
        for start in stride(from: 0, to: rgba.count - 3, by: 4) {
            let r = Double(rgba[start]) / 255, g = Double(rgba[start + 1]) / 255, b = Double(rgba[start + 2]) / 255
            let high = max(r, g, b)
            let saturation = high > 0 ? (high - min(r, g, b)) / high : 0
            let weight = saturation * saturation * high + 0.005
            red += r * weight
            green += g * weight
            blue += b * weight
            total += weight
        }
        guard total > 0 else { return nil }
        let peak = max(red, green, blue) / total
        guard peak > 0 else { return Colour(red: 0.85, green: 0.85, blue: 0.85) }
        let lift = max(1, 0.9 / peak) / total
        return Colour(red: red * lift, green: green * lift, blue: blue * lift)
    }
}
