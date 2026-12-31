import CoreGraphics
import Testing
import RimCore
import RimModules
import TestSupport

@MainActor
@Suite struct IslandBrainTests {
    private func make() -> (IslandBrain, ManualScheduler) {
        let scheduler = ManualScheduler()
        return (IslandBrain(scheduler: scheduler), scheduler)
    }

    private let song = IslandContent.media(NowPlaying(title: "One", artist: "A", isPlaying: true))

    @Test func aNearPointerBringsOutTheEyesAndHoveringOpens() {
        let (brain, clock) = make()
        brain.pointerMoved(to: .near)
        #expect(brain.mode == .curious)
        brain.pointerMoved(to: .over)
        #expect(brain.mode == .curious, "not yet")
        clock.advance(by: IslandBrain.openDelay)
        #expect(brain.mode == .open)
    }

    @Test func sweepingPastDoesNotOpenAndLeavingClosesAfterAMoment() {
        let (brain, clock) = make()
        brain.pointerMoved(to: .over)
        brain.pointerMoved(to: .away)
        clock.advance(by: 1)
        #expect(brain.mode == .rest)

        brain.pointerMoved(to: .over)
        clock.advance(by: IslandBrain.openDelay)
        brain.pointerMoved(to: .away)
        #expect(brain.mode == .open)
        brain.pointerMoved(to: .over)
        clock.advance(by: 1)
        #expect(brain.mode == .open, "coming back cancels the close")
        brain.pointerMoved(to: .away)
        clock.advance(by: IslandBrain.closeDelay)
        #expect(brain.mode == .rest && clock.activeCount == 0)
    }

    @Test func aClickPinsUntilDismissed() {
        let (brain, clock) = make()
        brain.click()
        brain.pointerMoved(to: .over)
        brain.pointerMoved(to: .away)
        clock.advance(by: 5)
        #expect(brain.mode == .open && brain.isPinned)
        brain.dismiss()
        #expect(brain.mode == .rest && !brain.isPinned)
    }

    @Test func newsPeeksButATickingTimerDoesNot() {
        let (brain, clock) = make()
        brain.show(song)
        #expect(brain.mode == .peek)
        clock.advance(by: IslandBrain.peekSeconds)
        #expect(brain.mode == .rest)

        brain.show(.hud(HUDState(kind: .volume, level: 0.4)))
        #expect(brain.mode == .peek)
        brain.show(song)
        #expect(brain.mode == .rest, "the volume leaving must not re-announce the song")

        brain.show(.activity(title: "Focus 25:00", progress: 0))
        clock.advance(by: IslandBrain.peekSeconds)
        brain.show(.activity(title: "Focus 24:59", progress: 0.001))
        #expect(brain.mode == .rest)
    }

    @Test func draggingAFileOpensTheShelfAndLingers() {
        let (brain, clock) = make()
        brain.dragChanged(isOver: true)
        #expect(brain.mode == .open && brain.tab == .shelf)
        brain.dragChanged(isOver: false)
        #expect(brain.mode == .open)
        clock.advance(by: IslandBrain.closeDelay)
        #expect(brain.mode == .rest && brain.tab == .home)
    }

    @Test func theRestingRimStandsProudOfTheNotchAndEverythingFitsTheWindow() {
        let notch: CGFloat = 179
        let rest = IslandLayout.make(mode: .rest, content: .idle, tab: .home, notchWidth: notch, barHeight: 32,
                                     contents: .init())
        #expect(rest.size.width > notch && rest.size.height > 32)
        let canvas = IslandLayout.canvas(barHeight: 32)
        for mode in [IslandBrain.Mode.rest, .curious, .peek, .open] {
            for tab in IslandBrain.Tab.allCases {
                let layout = IslandLayout.make(mode: mode, content: song, tab: tab, notchWidth: 220, barHeight: 32,
                                               contents: .init(apps: 12, files: 30, clips: 40))
                #expect(layout.size.width + 2 * layout.flare < canvas.width && layout.size.height < canvas.height)
            }
        }
    }

    @Test func onlyThePointersOwnDisplayCountsAndTheTopRowIsPartOfIt() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let rest = IslandLayout.make(mode: .rest, content: .idle, tab: .home, notchWidth: 179, barHeight: 32,
                                     contents: .init())
        func place(_ x: CGFloat, _ y: CGFloat) -> IslandBrain.Pointer {
            rest.pointer(at: CGPoint(x: x, y: y), screen: screen, centerX: 735)
        }
        #expect(place(735, 956) == .over, "a flick to the very top")
        #expect(place(735, 940) == .over)
        #expect(place(735, 880) == .near)
        #expect(place(735, 700) == .away && place(200, 950) == .away)
        #expect(place(735, 957) == .away, "a display stacked above")
    }

    @Test func soundAloneOnlyGrowsTheWingsAndTheEyesKeepASongCompany() {
        let (brain, scheduler) = make()
        brain.show(.media(NowPlaying(title: "Safari", artist: "Playing sound", isPlaying: true, isBare: true)))
        #expect(brain.mode == .rest, "there is no track to announce")
        brain.show(song)
        scheduler.advance(by: IslandBrain.peekSeconds + 0.1)
        brain.pointerMoved(to: .near)
        #expect(brain.mode == .curious, "the eyes come out beside the music")
    }

    @Test func theBubbleSitsBesideTheRestingIslandAndCanBeHovered() {
        func make(_ mode: IslandBrain.Mode) -> IslandLayout {
            IslandLayout.make(mode: mode, content: song, tab: .home, notchWidth: 179, barHeight: 32,
                              contents: .init(), hasCompanion: true)
        }
        let rest = make(.rest)
        #expect(rest.bubble == 30 && make(.open).bubble == nil && make(.peek).bubble == nil)
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let onBubble = CGPoint(x: 735 + rest.size.width / 2 + IslandLayout.bubbleGap + 15, y: 940)
        #expect(rest.pointer(at: onBubble, screen: screen, centerX: 735) == .over)
        #expect(onBubble.x < 735 + IslandLayout.canvas(barHeight: 32).width / 2, "and inside the window")
    }
}
