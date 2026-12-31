import Foundation
import Testing
import RimCore
import RimModules
import TestSupport

@MainActor
private final class Diary: CalendarReading {
    var list: [CalendarEvent] = []
    var changed: (@MainActor () -> Void)?
    var reads = 0
    func events(from: Date, to: Date) -> [CalendarEvent] {
        reads += 1
        return list.filter { $0.end > from && $0.start < to }
    }
    func observe(_ handler: @escaping @MainActor () -> Void) -> Lease {
        changed = handler
        return Lease { [weak self] in self?.changed = nil }
    }
}

@MainActor
private final class Book: DayBookStore {
    var saved: DayBook?
    var saves = 0
    func load() -> DayBook? { saved }
    func save(_ book: DayBook) { saved = book; saves += 1 }
}

@MainActor
private final class Sockets: OutputControlling {
    var list = [SoundOutput(id: "in", name: "MacBook Air Speakers", kind: .builtIn, isCurrent: true),
                SoundOutput(id: "pods", name: "AirPods Pro", kind: .wireless)]
    var level: Double?
    var chosen: [String] = []
    var changed: (@MainActor () -> Void)?
    func outputs() -> [SoundOutput] { list }
    func choose(_ id: String) { chosen.append(id); use(id) }
    func use(_ id: String) {
        list = list.map { SoundOutput(id: $0.id, name: $0.name, kind: $0.kind, isCurrent: $0.id == id) }
        changed?()
    }
    func observeOutputs(_ handler: @escaping @MainActor () -> Void) -> Lease {
        changed = handler
        return Lease { [weak self] in self?.changed = nil }
    }
    func battery(of name: String, reply: @escaping @MainActor (Double?) -> Void) { reply(level) }
}

@MainActor
private final class Memory: PreferenceStore {
    var values: [String: String] = [:]
    func string(_ key: String) -> String? { values[key] }
    func set(_ value: String, for key: String) { values[key] = value }
}

@MainActor
private final class Island: IslandSurface, VolumeSource, BrightnessSource {
    var celebrations = 0, opened: [IslandBrain.Tab] = []
    var volume: (@MainActor (Double, Bool) -> Void)?
    var brightness: (@MainActor (Double) -> Void)?
    func render(_ content: IslandContent, beside: LiveActivity?) {}
    func setHidden(_ hidden: Bool) {}
    func celebrate() { celebrations += 1 }
    func open(_ tab: IslandBrain.Tab) { opened.append(tab) }
    func close() {}
    func observeVolume(_ handler: @escaping @MainActor (Double, Bool) -> Void) -> Lease {
        volume = handler
        return Lease { [weak self] in self?.volume = nil }
    }
    func observeBrightness(_ handler: @escaping @MainActor (Double) -> Void) -> Lease {
        brightness = handler
        return Lease { [weak self] in self?.brightness = nil }
    }
}

private let zoom = URL(string: "https://us02web.zoom.us/j/123?pwd=a")!

@MainActor
@Suite struct AgendaTests {
    fileprivate func setUp(_ diary: Diary, allowed: Bool = true) -> (Harness, start: Date) {
        let h = Harness(), start = Date(timeIntervalSince1970: 1_800_000_000)
        h.probe.statuses[.calendar] = allowed ? .granted : .notDetermined
        h.registry.register(Agenda.self) {
            Agenda(context: $0, source: diary, now: { start.addingTimeInterval(h.scheduler.time) })
        }
        return (h, start)
    }

    private func meeting(_ start: Date, in minutes: Double, title: String = "Standup", lasting: Double = 30,
                         call: URL? = nil, allDay: Bool = false) -> CalendarEvent {
        let begin = start.addingTimeInterval(minutes * 60)
        return CalendarEvent(id: title, title: title, start: begin, end: begin.addingTimeInterval(lasting * 60),
                             isAllDay: allDay, call: call)
    }

    @Test func countsDownTheLastTenMinutesAlertsOnceAndLetsGo() {
        let diary = Diary()
        let (h, start) = setUp(diary)
        diary.list = [meeting(start, in: 20, call: zoom)]
        var alerts: [CalendarEvent] = []
        let ear = h.services.bus.subscribe(MeetingSoon.self) { alerts.append($0.event) }
        h.registry.setEnabled(Agenda.id, true)
        #expect(h.services.store.activities.isEmpty, "twenty minutes off is not news")
        h.scheduler.advance(by: 10 * 60 + 1)
        #expect(h.services.store.activities.first?.title == "Standup in 10m")
        h.scheduler.advance(by: 5 * 60)
        #expect(h.services.store.activities.first?.title == "Standup in 5m")
        #expect(alerts.isEmpty)
        h.scheduler.advance(by: 4 * 60)
        #expect(alerts.count == 1 && h.services.store.hud?.kind == .meeting && h.services.store.hud?.link == zoom)
        h.scheduler.advance(by: 90)
        #expect(h.services.store.activities.first?.title == "Standup now")
        h.scheduler.advance(by: 3 * 60)
        #expect(h.services.store.activities.isEmpty && alerts.count == 1)
        let agenda = h.registry.instance(of: Agenda.id) as? Agenda
        #expect(agenda?.isInMeeting == true)
        h.scheduler.advance(by: 30 * 60)
        #expect(agenda?.isInMeeting == false && agenda?.upcoming.isEmpty == true)
        ear.cancel()
    }

    @Test func aMovedMeetingIsCountedAfreshAndAllDayOnesAreNot() {
        let diary = Diary()
        let (h, start) = setUp(diary)
        diary.list = [meeting(start, in: 5), meeting(start, in: -60, title: "Holiday", lasting: 1440, allDay: true)]
        h.registry.setEnabled(Agenda.id, true)
        #expect(h.services.store.activities.first?.title == "Standup in 5m")
        diary.list = [meeting(start, in: 90)]
        diary.changed?()
        #expect(h.services.store.activities.isEmpty)
        #expect((h.registry.instance(of: Agenda.id) as? Agenda)?.upcoming.count == 1)
    }

    @Test func anEmptyDayBarelyWakes() {
        let diary = Diary()
        let (h, _) = setUp(diary)
        h.registry.setEnabled(Agenda.id, true)
        diary.reads = 0
        h.scheduler.advance(by: 3600)
        #expect(diary.reads <= 4)
        h.registry.setEnabled(Agenda.id, false)
        #expect(h.scheduler.activeCount == 0 && diary.changed == nil)
    }

    @Test func nothingIsReadUntilTheCalendarIsAllowed() {
        let diary = Diary()
        let (h, _) = setUp(diary, allowed: false)
        h.registry.setEnabled(Agenda.id, true, userInitiated: true)
        #expect(diary.reads == 0 && h.probe.requested == [.calendar])
    }

    @Test func onlyKnownMeetingServicesAreOffered() {
        #expect(MeetingLink.find(in: [nil, "Room 4", "Join: \(zoom.absoluteString) or call"]) == zoom)
        #expect(MeetingLink.find(in: ["https://meet.google.com/abc-defg-hij"]) != nil)
        for bad in ["http://zoom.us/j/1", "https://zoom.us.evil.example/j/1", "https://evilzoom.us/j/1",
                    "https://zoom.us@evil.example/j/1", "https://user@zoom.us/j/1", "file:///etc/hosts", "https://zoom.us"] {
            #expect(MeetingLink.find(in: [bad]) == nil, "\(bad)")
        }
        #expect(MeetingLink.find(in: ["https://example.com/a then https://teams.microsoft.com/l/meetup-join/x"])?.host
                == "teams.microsoft.com")
    }
}

@MainActor
@Suite struct TodoTests {
    fileprivate func setUp(_ book: Book, now: @escaping @MainActor () -> Date = { Date() }) -> (Harness, TodoList) {
        let h = Harness()
        h.registry.register(TodoList.self) { TodoList(context: $0, store: book, now: now) }
        h.registry.setEnabled(TodoList.id, true)
        return (h, h.registry.instance(of: TodoList.id) as! TodoList)
    }

    @Test func addsFinishesAndSavesOncePerPause() {
        let book = Book()
        let (h, list) = setUp(book)
        var left: [Int] = []
        let ear = h.services.bus.subscribe(TodoFinished.self) { left.append($0.left) }
        list.add("  Buy\nmilk ")
        list.add("   ")
        list.add("Call home")
        #expect(list.visible.map(\.text) == ["Buy milk", "Call home"] && book.saves == 0)
        h.scheduler.advance(by: 2)
        #expect(book.saves == 1)
        list.toggle(list.visible[0].id)
        #expect(left == [1] && list.visible.map(\.text) == ["Call home", "Buy milk"], "finished things sink")
        list.toggle(list.visible[1].id)
        #expect(left == [1], "taking it back is not finishing")
        ear.cancel()
    }

    @Test func quittingMidSentenceLosesNothing() {
        let book = Book()
        let (h, list) = setUp(book)
        list.write(note: "Half a thou")
        h.registry.stopAll()
        #expect(book.saved?.note == "Half a thou" && h.scheduler.activeCount == 0)
        let (_, again) = setUp(book)
        #expect(again.book.note == "Half a thou")
    }

    @Test func finishedThingsAreGoneTheNextDay() {
        let book = Book()
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let (_, list) = setUp(book) { now }
        list.add("Old")
        list.toggle(list.visible[0].id)
        #expect(list.visible.count == 1)
        now = now.addingTimeInterval(26 * 3600)
        #expect(list.visible.isEmpty)
        list.add("New")
        #expect(list.book.todos.map(\.text) == ["New"])
    }

    @Test func theShortcutOpensToday() {
        let (h, _) = setUp(Book())
        var asked: [IslandBrain.Tab] = []
        let ear = h.services.bus.subscribe(IslandOpenRequested.self) { asked.append($0.tab) }
        h.hotkeys.press(TodoList.chord)
        #expect(asked == [.today])
        ear.cancel()
    }

    @Test func nothingWrittenShowsDuringAShareAndTheNoteSurvivesIt() {
        let book = Book()
        let (h, list) = setUp(book)
        list.add("Secret")
        list.write(note: "Private")
        let panel = PanelModel(registry: h.registry, preferences: Preferences(store: Memory()))
        h.services.bus.publish(PrivacyChanged(true))
        #expect(panel.data().todos == [] && panel.data().note.isEmpty)
        h.services.bus.publish(PrivacyChanged(false))
        #expect(panel.data().todos?.count == 1 && panel.data().note == "Private")
    }
}

@MainActor
@Suite struct ReminderTests {
    @MainActor fileprivate final class Desk {
        let h = Harness()
        var idle: TimeInterval = 0, busy = false
        var every: [Nudge: Int] = [.stretch: 50]
        var said: [Nudge] = []
        var ear: Lease?
        init() {
            h.registry.register(Reminders.self) { [unowned self] in
                Reminders(context: $0, idleSeconds: { self.idle }, every: { self.every[$0] ?? 0 }, isBusy: { self.busy })
            }
            h.registry.setEnabled(Reminders.id, true)
            ear = h.services.bus.subscribe(NudgeDue.self) { [unowned self] in said.append($0.nudge) }
        }
        func pass(_ minutes: Double) { h.scheduler.advance(by: minutes * 60) }
    }

    @Test func eachKeepsItsOwnTimeAndNeverTwoAtOnce() {
        let desk = Desk()
        desk.every = [.stretch: 60, .water: 60, .eyes: 20]
        desk.pass(59)
        #expect(desk.said == [.eyes, .eyes])
        desk.pass(1)
        #expect(desk.said.count == 3)
        desk.pass(7)
        #expect(desk.said.count == 5 && Set(desk.said.suffix(3)) == Set(Nudge.allCases))
    }

    @Test func offMeansOff() {
        let desk = Desk()
        desk.every = [:]
        desk.pass(600)
        #expect(desk.said.isEmpty)
    }

    @Test func waitsForACallToEndAndSpeaksFromTheIslandWithoutAPet() {
        let desk = Desk()
        desk.busy = true
        desk.pass(70)
        #expect(desk.said.isEmpty)
        desk.busy = false
        desk.pass(1)
        #expect(desk.said == [.stretch] && desk.h.services.store.hud?.text == "Time for a stretch")
    }

    @Test func aRestCountsForTheBackButNotForThirst() {
        let desk = Desk()
        desk.every = [.stretch: 50, .water: 60]
        desk.pass(40)
        desk.idle = 400
        desk.pass(1)
        desk.idle = 0
        desk.pass(21)
        #expect(desk.said == [.water])
    }
}

@Suite struct BondTests {
    private let calendar = Calendar(identifier: .gregorian)
    private func day(_ number: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(number) * 86_400) }

    @Test func aMissedDayIsForgivenAndTwoOnlyRestartTheCount() {
        var bond = PetBond()
        for number in [0, 1, 3] { _ = bond.grow(by: 5, on: day(number), calendar: calendar) }
        #expect(bond.streak == 3 && bond.points == 15)
        _ = bond.grow(by: 5, on: day(6), calendar: calendar)
        #expect(bond.streak == 1 && bond.points == 20, "the friendship itself is never lost")
        _ = bond.grow(by: 5, on: day(2), calendar: calendar)
        #expect(bond.streak == 1, "a clock set back changes nothing")
    }

    @Test func oneDayOnlyGoesSoFarAndLevelsAreAnnouncedOnce() {
        var bond = PetBond()
        for _ in 0..<50 { _ = bond.grow(by: 3, on: day(0), calendar: calendar) }
        #expect(bond.points == 20 && bond.level == .newFriends)
        let first = bond.grow(by: 10, on: day(1), calendar: calendar)
        let second = bond.grow(by: 1, on: day(1), calendar: calendar)
        #expect(first == .pals && second == nil && bond.progress < 0.2)
    }

    @MainActor @Test func isRememberedAndSurvivesNonsense() {
        let store = Memory()
        let preferences = Preferences(store: store)
        var bond = preferences.bond
        _ = bond.grow(by: 7, on: day(0), calendar: calendar)
        preferences.bond = bond
        preferences.set(.water, minutes: 60)
        #expect(Preferences(store: store).bond.points == 7 && Preferences(store: store).minutes(.water) == 60)
        store.values["petBond"] = "{"
        store.values["nudge-water"] = "-4"
        #expect(Preferences(store: store).bond.points == 0 && Preferences(store: store).minutes(.water) == 0)
    }
}

@MainActor
@Suite struct OutputAndLevelTests {
    @Test func headphonesAreNotCrowdedOutByVirtualOutputs() throws {
        let h = Harness(), sockets = Sockets()
        sockets.list = [SoundOutput(id: "a", name: "BlackHole 2ch", kind: .other),
                        SoundOutput(id: "b", name: "Multi-Output Device", kind: .other),
                        SoundOutput(id: "in", name: "MacBook Air Speakers", kind: .builtIn, isCurrent: true),
                        SoundOutput(id: "pods", name: "AirPods Pro", kind: .wireless)]
        h.registry.register(OutputWatch.self) { OutputWatch(context: $0, control: sockets) }
        h.registry.setEnabled(OutputWatch.id, true)
        let watch = try #require(h.registry.instance(of: OutputWatch.id) as? OutputWatch)
        #expect(watch.outputs.map(\.id) == ["in", "pods", "a", "b"], "the island shows the first three")
    }

    @Test func headphonesAreGreetedWithTheirBatteryButNotAtLaunch() {
        let h = Harness(), sockets = Sockets()
        h.registry.register(OutputWatch.self) { OutputWatch(context: $0, control: sockets) }
        h.registry.setEnabled(OutputWatch.id, true)
        #expect(h.services.store.hud == nil)
        sockets.level = 0.8
        sockets.use("pods")
        #expect(h.services.store.hud?.kind == .device && h.services.store.hud?.level == 0.8)
        #expect(h.services.store.hud?.symbol == "airpodspro")
        h.services.bus.publish(HUDRequested(nil))
        sockets.changed?()
        #expect(h.services.store.hud == nil, "the same output again is not news")
        let watch = h.registry.instance(of: OutputWatch.id) as! OutputWatch
        watch.choose("pods")
        watch.choose("gone")
        #expect(sockets.chosen.isEmpty)
        watch.choose("in")
        #expect(sockets.chosen == ["in"] && h.services.store.hud?.text == "MacBook Air Speakers")
    }

    @Test func readsTheEmptierBudFromMacOSsReport() {
        let report = Data(#"{"SPBluetoothDataType":[{"device_connected":[{"Mouse":{"device_batteryLevelMain":"41%"}},{"Pods":{"device_batteryLevelLeft":"90%","device_batteryLevelRight":"72%","device_batteryLevelCase":"10%"}},{"Lamp":{}}]}]}"#.utf8)
        #expect(AccessoryBattery.level(of: "Mouse", in: report) == 0.41)
        #expect(AccessoryBattery.level(of: "Pods", in: report) == 0.72)
        #expect(AccessoryBattery.level(of: "Lamp", in: report) == nil && AccessoryBattery.level(of: "?", in: Data("x".utf8)) == nil)
    }

    @Test func aBrightnessKeyShowsAndADarkeningRoomDoesNot() {
        var sense = BrightnessSense()
        let first = sense.isKey(0.5, at: 0)
        #expect(!first)
        var crept = false
        for step in 1...40 {
            if sense.isKey(0.5 - Double(step) * 0.005, at: Double(step) * 0.4) { crept = true }
        }
        #expect(!crept, "the light sensor creeps")
        let key = sense.isKey(0.3 + 0.0625, at: 60)
        #expect(key)
        let quiet = sense.isKey(0.363, at: 70)
        #expect(!quiet)
    }

    @Test func aKeyThatRampsInSmallStepsStillCounts() {
        var sense = BrightnessSense()
        _ = sense.isKey(0.5, at: 0)
        var seen = false
        for step in 1...10 where sense.isKey(0.5 + Double(step) * 0.00625, at: 10 + Double(step) * 0.02) { seen = true }
        #expect(seen)
    }

    @Test func muteBrightnessLinksAndFinishedListsReachTheIsland() {
        let h = Harness(), island = Island()
        h.registry.register(IslandHUD.self) {
            IslandHUD(context: $0, volume: island, brightness: island, makeSurface: { island })
        }
        h.registry.setEnabled(IslandHUD.id, true)
        island.volume?(0.6, true)
        #expect(h.services.store.hud?.text == "Muted" && h.services.store.hud?.level == 0)
        island.brightness?(0.5)
        island.brightness?(0.6)
        #expect(h.services.store.hud?.kind == .brightness)
        h.services.bus.publish(TodoFinished(left: 1))
        h.services.bus.publish(TodoFinished(left: 0))
        #expect(island.celebrations == 1)
        h.services.bus.publish(IslandOpenRequested(.clips))
        h.services.bus.publish(PrivacyChanged(true))
        h.services.bus.publish(IslandOpenRequested(.today))
        #expect(island.opened == [.clips], "a link cannot open it on a shared screen")
        h.registry.setEnabled(IslandHUD.id, false)
        #expect(island.volume == nil && island.brightness == nil)
    }

    @Test func aMeetingStaysUpLongEnoughToPressJoin() {
        let clock = ManualScheduler(), brain = IslandBrain(scheduler: clock)
        brain.show(.hud(HUDState(kind: .meeting, text: "Standup", link: zoom)))
        clock.advance(by: 6)
        #expect(brain.mode == .peek)
        clock.advance(by: 3)
        #expect(brain.mode == .rest)
        brain.firstTab = .today
        brain.click()
        #expect(brain.tab == .today)
    }

    @Test func skippingStaysInsideTheTrack() {
        let track = NowPlaying(title: "A", artist: "B", isPlaying: false, duration: 100, position: 95)
        #expect(PlayerCommand.skip(10, in: track, at: Date()) == .seek(100))
        #expect(PlayerCommand.skip(-10, in: track, at: Date()) == .seek(85))
        #expect(PlayerCommand.skip(10, in: NowPlaying(title: "A", artist: "B", isPlaying: true), at: Date()) == nil)
    }
}

@MainActor
@Suite struct LinkTests {
    private func link(_ text: String) -> RimLink? { URL(string: text).flatMap(RimLink.parse) }

    @Test func everyExampleInSettingsWorks() {
        for example in RimLink.examples { #expect(link(example.address) != nil, "\(example.address)") }
        #expect(link("boopnook://todo?text=Buy%20milk") == .todo("Buy milk"))
        #expect(link("boopnook://pet/highfive") == .pet(.highFive) && link("boopnook://focus") == .focus(minutes: 25))
        #expect(link("rim://focus") == .focus(minutes: 25), "links made before the rename")
    }

    @Test func nothingElseDoes() {
        for bad in ["https://focus/25", "boopnook://focus/0", "boopnook://focus/99999", "boopnook://todo", "boopnook://todo?text=%20",
                    "boopnook://open/mirror", "boopnook://open/file", "boopnook://shelf?path=/etc/hosts", "boopnook://quit", "boopnook://"] {
            #expect(link(bad) == nil, "\(bad)")
        }
        let long = link("boopnook://todo?text=" + String(repeating: "a", count: 5000))
        #expect(long == .todo(String(repeating: "a", count: 200)))
    }

    @Test func aLinkDoesWhatItSays() {
        let h = Harness(), book = Book()
        h.registry.register(FocusTimer.self) { FocusTimer(context: $0) }
        h.registry.register(TodoList.self) { TodoList(context: $0, store: book) }
        let panel = PanelModel(registry: h.registry, preferences: Preferences(store: Memory()))
        panel.follow(.focus(minutes: 10))
        #expect(h.services.store.activities.first?.title == "Focus 10:00")
        panel.follow(.endFocus)
        panel.follow(.todo("Water the plants"))
        #expect(h.services.store.activities.isEmpty && panel.data().todos?.map(\.text) == ["Water the plants"])
    }
}
