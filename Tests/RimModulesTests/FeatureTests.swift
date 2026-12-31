import Foundation
import Testing
import RimCore
import RimModules
import TestSupport

@MainActor
private final class Power: PowerAssertions, PowerSource {
    var held = 0
    var state: BatteryState? = BatteryState(level: 0.8, isCharging: true, onPower: true)
    var changed: (@MainActor () -> Void)?
    func keepDisplayAwake(reason: String) -> Lease? {
        held += 1
        return Lease { [weak self] in self?.held -= 1 }
    }
    func battery() -> BatteryState? { state }
    func observe(_ handler: @escaping @MainActor () -> Void) -> Lease {
        changed = handler
        return Lease { [weak self] in self?.changed = nil }
    }
}

@MainActor
private final class Share: ScreenShareDetecting {
    func isScreenShared() -> Bool { false }
    func observe(_ handler: @escaping @MainActor () -> Void) -> Lease { Lease {} }
}

@MainActor
private final class Players: PlayerEvents {
    var handler: (@MainActor (String, [String: String]) -> Void)?
    func observe(_ handler: @escaping @MainActor (String, [String: String]) -> Void) -> Lease {
        self.handler = handler
        return Lease { [weak self] in self?.handler = nil }
    }
    var sent: [String] = []
    func send(_ command: PlayerCommand, to player: String) { sent.append("\(player) \(command)") }
    var answers: [String: PlayerState] = [:]
    var quit: Set<String> = []
    func query(_ player: String, reply: @escaping @MainActor (PlayerState?) -> Void) { reply(answers[player]) }
    func isRunning(_ player: String) -> Bool { !quit.contains(player) }
    var openTabs: [BrowserTab]? = []
    var asked = 0
    var covers: [URL] = []
    var pressed: [PlayerCommand] = []
    func press(_ command: PlayerCommand) { pressed.append(command) }
    func tabs(of appID: String, reply: @escaping @MainActor ([BrowserTab]?) -> Void) {
        asked += 1
        reply(openTabs)
    }
    func cover(at url: URL, reply: @escaping @MainActor (Artwork) -> Void) {
        covers.append(url)
        reply(Artwork(id: url.absoluteString, data: Data([2])))
    }
}

@MainActor
private final class Speakers: AudioSystem {
    let ownPID: Int32 = 1
    var running: [AudioProcess] = [] { didSet { changed?() } }
    var changed: (@MainActor () -> Void)?
    func defaultOutput() -> AudioOutputDevice? { nil }
    func processes() -> [AudioProcess] { running }
    func observeChanges(_ handler: @escaping @MainActor () -> Void) -> Lease {
        changed = handler
        return Lease { [weak self] in self?.changed = nil }
    }
    func observeSleep(_ handler: @escaping @MainActor () -> Void) -> Lease { Lease {} }
    func observeWake(_ handler: @escaping @MainActor () -> Void) -> Lease { Lease {} }
}

@MainActor
@Suite struct SceneTests {
    fileprivate func setUp(_ power: Power, now: @escaping @MainActor () -> Date) -> (Harness, SceneController) {
        let h = Harness()
        h.registry.register(SceneController.self) { SceneController(context: $0) }
        h.registry.register(FocusTimer.self) { FocusTimer(context: $0, now: now) }
        h.registry.register(KeepAwake.self) { KeepAwake(context: $0, power: power) }
        h.registry.register(ScreenShareGuard.self) { ScreenShareGuard(context: $0, detector: Share()) }
        for id in [SceneController.id, FocusTimer.id, KeepAwake.id, ScreenShareGuard.id] {
            h.registry.setEnabled(id, true)
        }
        return (h, h.registry.instance(of: SceneController.id) as! SceneController)
    }

    @Test func aSceneAppliesAndUndoesEverythingTogether() {
        let power = Power()
        let (h, scenes) = setUp(power) { Date(timeIntervalSince1970: 0) }
        scenes.toggle(.deepWork)
        #expect(power.held == 1)
        #expect(h.services.store.activities.first?.title == "Focus 25:00")
        scenes.toggle(.present)
        #expect(h.services.store.isScreenShared, "presenting hides content")
        #expect(h.services.store.activities.isEmpty, "the previous scene's timer ends")
        #expect(power.held == 1)
        scenes.toggle(.present)
        #expect(power.held == 0 && !h.services.store.isScreenShared && h.services.store.activeScene == nil)
    }

    @Test func aSceneEndsWhenItsTimerDoes() {
        var now = Date(timeIntervalSince1970: 0)
        let power = Power()
        let (h, scenes) = setUp(power) { now }
        scenes.toggle(.deepWork)
        now = Date(timeIntervalSince1970: 25 * 60)
        h.scheduler.advance(by: 1)
        #expect(h.services.store.activeScene == nil)
        #expect(power.held == 0)
    }
}

@MainActor
@Suite struct PowerAndShelfTests {
    @Test func batteryIsAnnouncedOnChangeAndWarnsOnce() {
        let h = Harness()
        let power = Power()
        h.registry.register(PowerStatus.self) { PowerStatus(context: $0, source: power) }
        h.registry.setEnabled(PowerStatus.id, true)
        #expect(h.services.store.hud == nil, "nothing is announced at launch")
        power.state = BatteryState(level: 0.5, isCharging: false, onPower: false)
        power.changed?()
        #expect(h.services.store.hud?.text == "On battery 50%")
        power.state = BatteryState(level: 0.19, isCharging: false, onPower: false)
        power.changed?()
        #expect(h.services.store.hud?.text == "Battery low 19%")
        h.services.bus.publish(HUDRequested(nil))
        power.changed?()
        #expect(h.services.store.hud == nil, "warned only once")
    }

    @Test func shelfHoldsEachFileOnceAndEmptiesWhenSwitchedOff() {
        let h = Harness()
        h.registry.register(FileShelf.self) { FileShelf(context: $0) }
        h.registry.setEnabled(FileShelf.id, true)
        let shelf = h.registry.instance(of: FileShelf.id) as! FileShelf
        let file = URL(fileURLWithPath: "/tmp/a.txt")
        shelf.add([file, URL(string: "https://example.com")!])
        shelf.add([file])
        #expect(h.services.store.shelf.map(\.url) == [file])
        h.registry.setEnabled(FileShelf.id, false)
        #expect(h.services.store.shelf.isEmpty)
    }
}

@MainActor
@Suite struct NowPlayingTests {
    @Test func oneStoppedPlayerDoesNotClearAnother() {
        let h = Harness()
        let players = Players()
        h.registry.register(NowPlayingFeed.self) { NowPlayingFeed(context: $0, players: players) }
        h.registry.setEnabled(NowPlayingFeed.id, true)
        players.handler?("Music", ["Player State": "Playing", "Name": "One", "Artist": "A"])
        players.handler?("Spotify", ["Player State": "Stopped"])
        players.handler?("Spotify", ["Player State": "Paused", "Name": "Two"])
        #expect(h.services.store.nowPlaying?.title == "One")
        (h.registry.instance(of: NowPlayingFeed.id) as? NowPlayingFeed)?.control(.next)
        #expect(players.sent == ["Music next"], "the buttons drive the player being shown")
        players.handler?("Music", ["Player State": "Stopped"])
        #expect(h.services.store.nowPlaying == nil)
        h.registry.setEnabled(NowPlayingFeed.id, false)
        #expect(players.handler == nil)
    }
}

@MainActor
private final class Center: MediaCenter {
    var heard: (@MainActor (MediaItem.Message) -> Void)?
    var failed: (@MainActor () -> Void)?
    var sent: [PlayerCommand] = []
    func observe(_ heard: @escaping @MainActor (MediaItem.Message) -> Void,
                 failed: @escaping @MainActor () -> Void) -> Lease {
        self.heard = heard
        self.failed = failed
        return Lease { [weak self] in self?.heard = nil }
    }
    func send(_ command: PlayerCommand) { sent.append(command) }
    func name(of appID: String) -> String { appID == "com.apple.Safari" ? "Safari" : appID }
}

@MainActor
@Suite struct MediaCenterTests {
    private let song = MediaItem(appID: "com.apple.Safari", title: "Song", isPlaying: true, duration: 200, position: 10,
                                 artworkID: "a", artwork: Data([1]))

    private func setUp(_ center: Center, _ players: Players, _ speakers: Speakers) -> (Harness, NowPlayingFeed) {
        let h = Harness()
        h.registry.register(NowPlayingFeed.self) {
            NowPlayingFeed(context: $0, players: players, audio: speakers, center: center,
                           now: { Date(timeIntervalSince1970: 100) })
        }
        h.registry.setEnabled(NowPlayingFeed.id, true)
        return (h, h.registry.instance(of: NowPlayingFeed.id) as! NowPlayingFeed)
    }

    private let safari = AudioProcess(objectID: 1, pid: 7, bundleID: "com.apple.WebKit.GPU")

    @Test func showsWhatTheServiceSaysAndNothingIsGuessed() {
        let center = Center()
        let players = Players()
        let speakers = Speakers()
        let (h, feed) = setUp(center, players, speakers)
        center.heard?(.ready)
        center.heard?(.item(song))
        speakers.running = [safari]
        h.scheduler.advance(by: 30)
        let shown = h.services.store.nowPlaying
        #expect(shown?.title == "Song" && shown?.artist == "Safari" && shown?.artwork?.id == "a")
        #expect(players.asked == 0 && players.sent.isEmpty, "no tabs are read, no player is scripted")
        #expect(feed.canSeek && feed.player == nil)
        var later = song
        later.artwork = nil
        later.isPlaying = false
        center.heard?(.item(later))
        #expect(h.services.store.nowPlaying?.artwork?.id == "a", "the picture is sent once")
    }

    @Test func controlsGoToTheServiceWithNoPermission() {
        let center = Center()
        let (h, feed) = setUp(center, Players(), Speakers())
        center.heard?(.item(song))
        feed.control(.playPause)
        #expect(h.services.store.nowPlaying?.isPlaying == false)
        feed.control(.seek(100))
        #expect(h.services.store.nowPlaying?.fraction(at: Date(timeIntervalSince1970: 100)) == 0.5)
        feed.control(.next)
        #expect(center.sent == [.playPause, .seek(100), .next] && h.probe.requested.isEmpty)
    }

    @Test func aPauseLeavesTheNotchAndNothingCurrentClearsIt() {
        let center = Center()
        let (h, _) = setUp(center, Players(), Speakers())
        var paused = song
        paused.isPlaying = false
        center.heard?(.item(paused))
        #expect(IslandContent.from(h.services.store) != .idle)
        h.scheduler.advance(by: 9)
        #expect(IslandContent.from(h.services.store) == .idle && h.services.store.nowPlaying != nil)
        center.heard?(.nothing)
        #expect(h.services.store.nowPlaying == nil)
    }

    @Test func fallsBackWhenTheHelperNeverAnswersOrDies() {
        for dies in [false, true] {
            let center = Center()
            let speakers = Speakers()
            let (h, _) = setUp(center, Players(), speakers)
            if dies { center.failed?() }
            speakers.running = [safari]
            h.scheduler.advance(by: 5)
            #expect(h.services.store.nowPlaying?.source == "Safari")
        }
    }

    @Test func fallsBackWhenTheServiceCannotSeeAndReturnsWhenItCan() {
        let center = Center()
        let speakers = Speakers()
        let (h, _) = setUp(center, Players(), speakers)
        center.heard?(.ready)
        center.heard?(.nothing)
        speakers.running = [safari]
        h.scheduler.advance(by: 14)
        #expect(h.services.store.nowPlaying == nil)
        h.scheduler.advance(by: 3)
        #expect(h.services.store.nowPlaying?.isBare == true)
        center.heard?(.item(song))
        #expect(h.services.store.nowPlaying?.title == "Song")
    }

    @Test func readsOnlyWhatTheHelperShouldSay() {
        func parse(_ text: String) -> MediaItem.Message? { MediaItem.parse(Data(text.utf8)) }
        #expect(parse(#"{"ready":true}"#) == .ready && parse(#"{"none":true}"#) == .nothing)
        #expect(parse(#"{"app":"x","title":"T","playing":false,"duration":60,"position":1.5,"artID":"i","art":"AQ=="}"#)
            == .item(MediaItem(appID: "x", title: "T", isPlaying: false, duration: 60, position: 1.5,
                               artworkID: "i", artwork: Data([1]))))
        #expect(parse(#"{"app":"x","title":"","playing":true}"#) == nil && parse("perl: oh no") == nil)
    }
}

@MainActor
@Suite struct PlayingElsewhereTests {
    private func setUp(_ players: Players, _ speakers: Speakers? = nil,
                       now: @escaping () -> Date = { Date(timeIntervalSince1970: 100) }) -> (Harness, NowPlayingFeed) {
        let h = Harness()
        h.registry.register(NowPlayingFeed.self) {
            NowPlayingFeed(context: $0, players: players, audio: speakers, now: now)
        }
        h.registry.setEnabled(NowPlayingFeed.id, true)
        return (h, h.registry.instance(of: NowPlayingFeed.id) as! NowPlayingFeed)
    }

    private let safari = AudioProcess(objectID: 1, pid: 7, bundleID: "com.apple.WebKit.GPU")

    @Test func aSongAlreadyPlayingAtLaunchIsAskedForAndItsCoverKept() {
        let players = Players()
        let cover = Artwork(id: "c", data: Data([1]))
        players.answers["Spotify"] = PlayerState(isPlaying: true, title: "Halfway", artist: "A", duration: 200,
                                                 position: 90, artwork: cover)
        let (h, feed) = setUp(players)
        #expect(h.services.store.nowPlaying?.title == "Halfway")
        #expect(h.services.store.nowPlaying?.appID == "com.spotify.client" && feed.player == "Spotify")
        players.answers = [:]
        players.handler?("Spotify", ["Player State": "Paused", "Name": "Halfway", "Artist": "A",
                                     "Playback Position": "95"])
        #expect(h.services.store.nowPlaying?.artwork == cover, "a notice carries no cover")
        #expect(h.services.store.nowPlaying?.duration == 200 && h.services.store.nowPlaying?.position == 95)
    }

    @Test func pausingAndSeekingShowBeforeThePlayerConfirms() {
        var moment = Date(timeIntervalSince1970: 100)
        let players = Players()
        players.answers["Music"] = PlayerState(isPlaying: true, title: "One", artist: "A", duration: 200, position: 10)
        let (h, feed) = setUp(players, now: { moment })
        moment += 5
        feed.control(.playPause)
        #expect(h.services.store.nowPlaying?.isPlaying == false)
        #expect(h.services.store.nowPlaying?.elapsed(at: moment + 60) == 15, "a paused song does not move")
        feed.control(.seek(150))
        #expect(h.services.store.nowPlaying?.fraction(at: moment) == 0.75)
        #expect(players.sent == ["Music playPause", "Music seek(150.0)"])
    }

    @Test func anyAppsSoundShowsAfterAMomentAndLeavesAfterAGap() {
        let speakers = Speakers()
        let (h, feed) = setUp(Players(), speakers)
        speakers.running = [safari,
                            AudioProcess(objectID: 2, pid: 8, bundleID: "us.zoom.xos"),
                            AudioProcess(objectID: 3, pid: 1, bundleID: "dev.therim.app")]
        #expect(h.services.store.nowPlaying == nil, "a ding is not music")
        h.scheduler.advance(by: 1)
        #expect(h.services.store.nowPlaying?.source == "Safari" && h.services.store.nowPlaying?.isBare == true)
        #expect(feed.player == nil, "there is nothing to drive")
        speakers.running = [AudioProcess(objectID: 1, pid: 7, bundleID: "com.apple.WebKit.GPU", isPlaying: false)]
        h.scheduler.advance(by: 1)
        #expect(h.services.store.nowPlaying != nil, "rides over the gap between tracks")
        h.scheduler.advance(by: 1)
        #expect(h.services.store.nowPlaying == nil)
    }

    @Test func aBrowsersSongIsNamedFromItsTabAndFollowed() {
        let players = Players()
        let speakers = Speakers()
        players.openTabs = [BrowserTab(title: "(2) First Song - YouTube",
                                       url: "https://www.youtube.com/watch?v=abcdefghijk&t=3")]
        let (h, feed) = setUp(players, speakers)
        speakers.running = [safari]
        h.scheduler.advance(by: 1)
        #expect(h.services.store.nowPlaying?.title == "First Song")
        #expect(h.services.store.nowPlaying?.artwork != nil && feed.player == nil)
        #expect(players.covers.map(\.absoluteString) == ["https://i.ytimg.com/vi/abcdefghijk/mqdefault.jpg"])
        players.openTabs = [BrowserTab(title: "Next • Someone", url: "https://open.spotify.com/track/1")]
        h.scheduler.advance(by: 10)
        #expect(h.services.store.nowPlaying?.title == "Next" && h.services.store.nowPlaying?.artist == "Someone")
        speakers.running = []
        h.scheduler.advance(by: 3)
        let asked = players.asked
        h.scheduler.advance(by: 30)
        #expect(players.asked == asked, "a quiet browser is left alone")
    }

    private let video = BrowserTab(title: "Song - YouTube", url: "https://www.youtube.com/watch?v=abcdefghijk")
    private let quietSafari = AudioProcess(objectID: 1, pid: 7, bundleID: "com.apple.WebKit.GPU", isPlaying: false)

    /// Safari playing a named video.
    private func watching(_ players: Players, _ speakers: Speakers) -> (Harness, NowPlayingFeed) {
        players.openTabs = [video]
        let (h, feed) = setUp(players, speakers)
        speakers.running = [safari]
        h.scheduler.advance(by: 1)
        return (h, feed)
    }

    @Test func aStoppedSongShowsPausedThenLeavesTheNotchThenIsForgotten() {
        let speakers = Speakers()
        let (h, _) = watching(Players(), speakers)
        let store = h.services.store
        speakers.running = [quietSafari]
        h.scheduler.advance(by: 2)
        #expect(store.nowPlaying?.title == "Song" && store.nowPlaying?.isPlaying == false)
        #expect(IslandContent.from(store) != .idle)
        h.scheduler.advance(by: 8)
        #expect(store.nowPlaying?.isFaded == true && IslandContent.from(store) == .idle)
        h.scheduler.advance(by: 300)
        #expect(store.nowPlaying == nil)
    }

    @Test func aSiteThatStopsNamingTheSongHasPausedIt() {
        let players = Players()
        let speakers = Speakers()
        let (h, _) = watching(players, speakers)
        players.openTabs = [BrowserTab(title: "Spotify – Web Player", url: "https://open.spotify.com/")]
        h.scheduler.advance(by: 10)
        #expect(h.services.store.nowPlaying?.title == "Song" && h.services.store.nowPlaying?.isPlaying == false)
        h.scheduler.advance(by: 20)
        #expect(h.services.store.nowPlaying?.isBare == true, "sound that goes on is something else")
    }

    @Test func twoTabsThatCouldBeItDoNotPauseTheOneShown() {
        let players = Players()
        let speakers = Speakers()
        let (h, _) = watching(players, speakers)
        players.openTabs = [video, BrowserTab(title: "Other - YouTube",
                                              url: "https://www.youtube.com/watch?v=abcdefghij2")]
        h.scheduler.advance(by: 10)
        #expect(h.services.store.nowPlaying?.title == "Song" && h.services.store.nowPlaying?.isPlaying == true)
    }

    @Test func controllingABrowserAsksForAccessibilityFirst() {
        let players = Players()
        let speakers = Speakers()
        let (h, feed) = watching(players, speakers)
        feed.control(.playPause)
        #expect(h.probe.requested == [.accessibility] && players.pressed.isEmpty)
        #expect(h.services.store.nowPlaying?.isPlaying == true)
    }

    @Test func aBrowserPausedFromTheIslandStaysPausedAndResumes() {
        let players = Players()
        let speakers = Speakers()
        let (h, feed) = watching(players, speakers)
        h.probe.statuses[.accessibility] = .granted
        feed.control(.playPause)
        #expect(players.pressed == [.playPause] && h.services.store.nowPlaying?.isPlaying == false)
        h.scheduler.advance(by: 10)
        #expect(h.services.store.nowPlaying?.isPlaying == false, "the output is still open, the song is not")
        speakers.running = [quietSafari]
        h.scheduler.advance(by: 2)
        feed.control(.playPause)
        #expect(h.services.store.nowPlaying?.isPlaying == true)
        speakers.running = [safari]
        h.scheduler.advance(by: 5)
        #expect(h.services.store.nowPlaying?.isPlaying == true && h.services.store.nowPlaying?.title == "Song")
        feed.control(.next)
        let asked = players.asked
        h.scheduler.advance(by: 2)
        #expect(players.pressed.last == .next && players.asked > asked)
    }

    @Test func aRefusedBrowserIsNotAskedAgain() {
        let players = Players()
        players.openTabs = nil
        let speakers = Speakers()
        let (h, _) = setUp(players, speakers)
        speakers.running = [safari]
        h.scheduler.advance(by: 30)
        #expect(players.asked == 1 && h.services.store.nowPlaying?.title == "Safari")
    }

    @Test func aWrongTitleIsWorseThanNone() {
        let video = BrowserTab(title: "One - YouTube", url: "https://www.youtube.com/watch?v=abcdefghijk")
        var other = BrowserTab(title: "Two - YouTube", url: "https://www.youtube.com/watch?v=abcdefghij2")
        #expect(BrowserMedia.pick([video, other]) == nil, "either could be the one")
        other.isFront = true
        #expect(BrowserMedia.pick([video, other])?.title == "Two")
        #expect(BrowserMedia.pick([BrowserTab(title: "YouTube", url: "https://www.youtube.com/")]) == nil)
        #expect(BrowserMedia.pick([BrowserTab(title: "Spotify – Web Player", url: "https://open.spotify.com/")]) == nil)
        #expect(BrowserMedia.pick([BrowserTab(title: "Stream Rain by Ana | Listen online",
                                              url: "https://soundcloud.com/ana/rain")])?.artist == "Ana")
        #expect(BrowserMedia.pick([BrowserTab(title: "x - YouTube",
                                              url: "https://youtube.com.example.net/watch?v=abcdefghijk")]) == nil)
    }

    @Test func aPausedSongGivesWayToSoundAndAQuitPlayerLeaves() {
        let players = Players()
        players.answers["Spotify"] = PlayerState(isPlaying: false, title: "Parked", artist: "A")
        let speakers = Speakers()
        let (h, _) = setUp(players, speakers)
        #expect(h.services.store.nowPlaying?.title == "Parked")
        speakers.running = [safari]
        h.scheduler.advance(by: 1)
        #expect(h.services.store.nowPlaying?.source == "Safari")
        speakers.running = []
        h.scheduler.advance(by: 3)
        #expect(h.services.store.nowPlaying?.title == "Parked")
        players.quit = ["Spotify"]
        speakers.running = []
        #expect(h.services.store.nowPlaying == nil)
    }

    @Test func musicTakesTheIslandAndTheTimerMovesBesideIt() {
        let h = Harness()
        let store = h.services.store
        h.services.bus.publish(ActivityUpdated(LiveActivity(id: "f", title: "Focus 24:00", progress: 0.1)))
        #expect(IslandContent.beside(store) == nil)
        h.services.bus.publish(NowPlayingChanged(NowPlaying(title: "One", artist: "A", isPlaying: true)))
        #expect(IslandContent.from(store) == .media(NowPlaying(title: "One", artist: "A", isPlaying: true)))
        #expect(IslandContent.beside(store)?.title == "Focus 24:00")
        h.services.bus.publish(NowPlayingChanged(NowPlaying(title: "One", artist: "A", isPlaying: false)))
        #expect(IslandContent.from(store) == .activity(title: "Focus 24:00", progress: 0.1))
        #expect(IslandContent.beside(store) == nil)
    }

    @Test func aCoversColourIsItsVividPartMadeReadable() {
        let red: [UInt8] = [120, 10, 10, 255], black: [UInt8] = [0, 0, 0, 255]
        let tint = ArtTint.pick(rgba: red + black + black)
        #expect(tint.map { $0.red > 0.8 && $0.green < 0.2 && $0.blue < 0.2 } == true)
        #expect(ArtTint.pick(rgba: black)?.red == 0.85, "a black cover still shows")
        #expect(ArtTint.pick(rgba: []) == nil)
    }
}

@MainActor
private final class Apps: AppDirectory {
    var open: [AppRef] = []
    var activated: (@MainActor (AppRef) -> Void)?
    var installed: Set<String> = []
    var opened: [String] = []
    var reads = 0
    func running() -> [AppRef] { open }
    func observeActivations(_ handler: @escaping @MainActor (AppRef) -> Void) -> Lease {
        activated = handler
        return Lease { [weak self] in self?.activated = nil }
    }
    func isInstalled(_ bundleID: String) -> Bool { installed.contains(bundleID) }
    func open(_ bundleID: String) { opened.append(bundleID) }
    func open(web: URL) { opened.append(web.absoluteString) }
    func sessions(limit: Int) -> [CodingSession] {
        reads += 1
        return [CodingSession(id: "s", agent: .claude, folder: "/a/game", updated: .distantPast)]
    }
    func resume(_ session: CodingSession) { opened.append("resume " + session.project) }
}

@MainActor
@Suite struct JumpBackTests {
    private func ref(_ name: String) -> AppRef { AppRef(bundleID: name, name: name) }

    @Test func recentAppsAreNewestFirstWithoutTheOneInFrontOrRimItself() {
        let apps = Apps()
        apps.open = [ref("mail"), ref("dev.therim.app"), ref("notes")]
        let h = Harness()
        h.registry.register(JumpBack.self) { JumpBack(context: $0, apps: apps) }
        h.registry.setEnabled(JumpBack.id, true)
        let jump = h.registry.instance(of: JumpBack.id) as! JumpBack
        apps.activated?(ref("editor"))
        apps.activated?(ref("notes"))
        apps.activated?(ref("dev.therim.app"))
        #expect(jump.list().recent.map(\.bundleID) == ["editor", "mail"], "notes is in front")
        h.registry.setEnabled(JumpBack.id, false)
        #expect(apps.activated == nil)
    }

    @Test func installedToolsAreListedWithWebOnesBesideAndSessionsAreNotReReadEverySecond() {
        var moment = Date(timeIntervalSince1970: 0)
        let apps = Apps()
        apps.installed = ["com.anthropic.claudefordesktop", "com.openai.codex"]
        apps.open = [ref("com.openai.codex")]
        let h = Harness()
        h.registry.register(JumpBack.self) { JumpBack(context: $0, apps: apps, now: { moment }) }
        h.registry.setEnabled(JumpBack.id, true)
        let jump = h.registry.instance(of: JumpBack.id) as! JumpBack
        let tools = jump.list().tools
        #expect(tools.map(\.name) == ["Claude", "ChatGPT", "Grok", "Gemini"])
        #expect(tools[1].isRunning && !tools[0].isRunning && tools[2].bundleID == nil)
        apps.installed.insert("com.google.GeminiMacOS")
        #expect(jump.list().tools.last?.bundleID == "com.google.GeminiMacOS", "the app, not the website, once it is here")
        moment += 5
        _ = jump.list()
        #expect(apps.reads == 1)
        moment += 6
        #expect(jump.list().sessions.first?.project == "game" && apps.reads == 2)
    }

    @Test func onlyTheFolderIsReadFromASessionRecord() {
        let claude = #"{"type":"summary"}"# + "\n" + #"{"cwd":"/Users/a/My \"Game\"","message":"private"}"#
        #expect(CodingSession.folder(inHead: Data(claude.utf8)) == "/Users/a/My \"Game\"")
        let codex = #"{"type":"session_meta","payload":{"id":"x","cwd": "/tmp/notes"}}"#
        #expect(CodingSession.folder(inHead: Data(codex.utf8)) == "/tmp/notes")
        #expect(CodingSession.folder(inHead: Data("{}".utf8)) == nil)
    }

    @Test func aPetKeepsAWingAtRestAndTheChoiceIsRemembered() {
        func width(_ hasPet: Bool) -> CGFloat {
            IslandLayout.make(mode: .rest, content: .idle, tab: .home, notchWidth: 180, barHeight: 32,
                              contents: .init(hasPet: hasPet)).size.width
        }
        #expect(width(false) == 182 && width(true) == 248)
        final class Store: PreferenceStore {
            var values: [String: String] = [:]
            func string(_ key: String) -> String? { values[key] }
            func set(_ value: String, for key: String) { values[key] = value }
        }
        let store = Store()
        #expect(Preferences(store: store).pet == .cat)
        Preferences(store: store).pet = .bunny
        #expect(Preferences(store: store).pet == .bunny)
        Preferences(store: store).outfit = .crown
        #expect(Preferences(store: store).outfit == .crown)
        #expect(Set(PetKind.allCases.map(\.name)).count == PetKind.allCases.count)
        #expect(Set(AccentTheme.allCases.map(\.title)).count == 10)
    }
}

@MainActor
private final class Windows: WindowControlling, ScreenProviding {
    var frame = CGRect(x: 40, y: 60, width: 600, height: 400)
    func focusedWindowFrame() -> CGRect? { frame }
    func setFocusedWindowFrame(_ new: CGRect) -> Bool { frame = new; return true }
    func screens() -> [ScreenInfo] {
        [ScreenInfo(uuid: "m", frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                    visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 775), isPrimary: true)]
    }
}

@MainActor
@Suite struct SnapExtrasTests {
    @Test func restoreReturnsToTheOriginalPlaceAfterSeveralSnaps() {
        let h = Harness()
        h.probe.statuses[.accessibility] = .granted
        let windows = Windows()
        h.registry.register(WindowSnapper.self) { WindowSnapper(context: $0, windows: windows, displays: windows) }
        h.registry.setEnabled(WindowSnapper.id, true)
        let snapper = h.registry.instance(of: WindowSnapper.id) as! WindowSnapper
        let original = windows.frame
        snapper.snap(.leftThird)
        snapper.snap(.topRight)
        h.hotkeys.press(WindowSnapper.restoreChord)
        #expect(windows.frame == original)
        #expect(!snapper.canRestore)
    }

    @Test func thirdsMeetWithoutGapsOnAnAwkwardWidth() {
        let screen = CGRect(x: -1001, y: 0, width: 1001, height: 700)
        let parts = [SnapZone.leftThird, .middleThird, .rightThird].map { SnapGeometry.target(for: $0, in: screen) }
        #expect(parts[0].maxX == parts[1].minX && parts[1].maxX == parts[2].minX)
        #expect(parts[0].minX == screen.minX && parts[2].maxX == screen.maxX)
    }

    @Test func aTakenShortcutIsRemembered() {
        let h = Harness()
        h.probe.statuses[.accessibility] = .granted
        h.hotkeys.refused = [WindowSnapper.restoreChord]
        let windows = Windows()
        h.registry.register(WindowSnapper.self) { WindowSnapper(context: $0, windows: windows, displays: windows) }
        h.registry.setEnabled(WindowSnapper.id, true)
        #expect(h.registry.state(of: WindowSnapper.id) == .running)
        #expect(h.services.hotkeys.unavailable[WindowSnapper.id] == [WindowSnapper.restoreChord])
        h.registry.setEnabled(WindowSnapper.id, false)
        #expect(h.services.hotkeys.unavailable.isEmpty)
    }

    @Test func pinnedClipsSurviveEvictionAndRecopying() {
        let h = Harness()
        let copy: (String) -> Void = { text in
            let snapshot = PasteboardSnapshot(changeCount: 1, types: [], string: text)
            if case .admit(let clip) = ClipboardPolicy().evaluate(snapshot) {
                h.services.bus.publish(ClipCaptured(clip))
            }
        }
        copy("keep me")
        h.services.bus.publish(ClipPinToggled(h.services.store.clips[0].id))
        for number in 0..<StateStore.clipLimit + 5 { copy("item \(number)") }
        #expect(h.services.store.clips.count == StateStore.clipLimit)
        #expect(h.services.store.clips.contains { $0.text == "keep me" })
        copy("keep me")
        #expect(h.services.store.pinnedClips == [h.services.store.clips[0].id])
    }
}
