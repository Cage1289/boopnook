import Foundation
import Testing
import RimCore
import TestSupport

@MainActor
@Suite struct HotkeyTests {
    let chord = Chord(Chord.space, [.control, .option])

    @Test func secondOwnerIsRefusedAndToldWhoHoldsIt() throws {
        let h = Harness()
        let lease = try h.services.hotkeys.register(chord, owner: ModuleID("window"), action: "directional") {}
        #expect(throws: HotkeyError.taken(by: ModuleID("window"), action: "directional")) {
            _ = try h.services.hotkeys.register(chord, owner: ModuleID("island"), action: "toggle") {}
        }
        lease.cancel()
        _ = try h.services.hotkeys.register(chord, owner: ModuleID("island"), action: "toggle") {}
    }

    @Test func systemAndBareKeysAreRefused() {
        let h = Harness()
        #expect(throws: HotkeyError.reserved) {
            _ = try h.services.hotkeys.register(Chord(Chord.tab, .command), owner: ModuleID("x"), action: "") {}
        }
        #expect(throws: HotkeyError.unmodified) {
            _ = try h.services.hotkeys.register(Chord(Chord.v, .shift), owner: ModuleID("x"), action: "") {}
        }
    }

    @Test func anotherAppHoldingTheKeyIsReported() {
        let h = Harness()
        h.hotkeys.refused = [chord]
        #expect(throws: HotkeyError.refused) {
            _ = try h.services.hotkeys.register(chord, owner: ModuleID("x"), action: "") {}
        }
        #expect(h.services.hotkeys.bindings.isEmpty)
    }

    @Test func oneModifierApartIsALookAlike() throws {
        let h = Harness()
        _ = try h.services.hotkeys.register(Chord(Chord.v, [.control, .option]), owner: ModuleID("a"), action: "") {}
        #expect(h.services.hotkeys.lookAlikes(of: Chord(Chord.v, [.control, .option, .command])).count == 1)
        #expect(h.services.hotkeys.lookAlikes(of: Chord(Chord.p, [.control, .option])).isEmpty)
    }
}

@MainActor
@Suite struct EventTapHubTests {
    @Test func oneSystemTapWithTheUnionOfMasks() {
        let h = Harness()
        let first = h.services.taps.subscribe(mask: EventTapHub.mask(1)) { _ in .pass }
        let second = h.services.taps.subscribe(mask: EventTapHub.mask(1)) { _ in .pass }
        #expect(h.taps.installs.count == 1)
        let third = h.services.taps.subscribe(mask: EventTapHub.mask(2), mayModify: true) { _ in .pass }
        #expect(h.taps.installs.last?.mask == EventTapHub.mask(1, 2))
        #expect(h.taps.installs.last?.listenOnly == false)
        third?.cancel()
        #expect(h.taps.installs.last?.listenOnly == true)
        first?.cancel()
        second?.cancel()
        #expect(!h.taps.isLive)
    }

    @Test func listenersCannotSwallow() {
        let h = Harness()
        let lease = h.services.taps.subscribe(mask: EventTapHub.mask(1)) { _ in .swallow }
        #expect(h.taps.send(TapEvent(type: 1)) == .pass)
        lease?.cancel()
        let modifier = h.services.taps.subscribe(mask: EventTapHub.mask(1), mayModify: true) { _ in .swallow }
        #expect(h.taps.send(TapEvent(type: 1)) == .swallow)
        modifier?.cancel()
    }

    @Test func refusedTapLeavesNoSubscriber() {
        let h = Harness()
        h.taps.refuses = true
        #expect(h.services.taps.subscribe(mask: EventTapHub.mask(1)) { _ in .pass } == nil)
        #expect(h.services.taps.subscriberCount == 0)
    }
}

@Suite struct ClipboardPolicyTests {
    let policy = ClipboardPolicy()

    func snapshot(_ text: String, types: Set<String> = [], source: String? = nil, front: String? = nil) -> PasteboardSnapshot {
        PasteboardSnapshot(changeCount: 1, types: types, string: text, sourceBundleID: source, frontmostBundleID: front)
    }

    func rejection(_ snapshot: PasteboardSnapshot) -> ClipboardPolicy.Rejection? {
        if case .reject(let reason) = policy.evaluate(snapshot) { return reason }
        return nil
    }

    @Test func passwordManagerMarksAndAppsAreExcluded() {
        #expect(rejection(snapshot("hunter2", types: ["org.nspasteboard.ConcealedType"])) == .concealed)
        #expect(rejection(snapshot("hunter2", source: "com.apple.Passwords")) == .excludedApp)
        #expect(rejection(snapshot("hunter2", front: "com.1password.1password")) == .excludedApp)
    }

    @Test func labelledSecretsAreExcludedButProseIsKept() {
        #expect(rejection(snapshot("export API_KEY=abcd1234efgh")) == .looksSecret)
        #expect(rejection(snapshot("Authorization: Bearer abc.def.ghi")) == .looksSecret)
        #expect(rejection(snapshot("the token count went up")) == nil)
    }
}

@Suite struct URLSanitizerTests {
    @Test func removesTrackersAndKeepsEveryOtherByte() {
        let input = "https://example.com/list?q=a%2Bb%3D&utm_source=mail&filter=x%2Fy+z#frag"
        #expect(URLSanitizer.clean(input)?.url == "https://example.com/list?q=a%2Bb%3D&filter=x%2Fy+z#frag")
    }

    @Test func leavesOrdinaryLinksAndNonLinksAlone() {
        let input = "https://example.com/?q=a%20b&t=10"
        #expect(URLSanitizer.clean(input)?.url == input)
        #expect(URLSanitizer.clean(input)?.removed == [])
        #expect(URLSanitizer.clean("see https://example.com/?utm_source=x now") == nil)
        #expect(URLSanitizer.clean("mailto:a@example.com?utm_source=x") == nil)
    }
}

@Suite struct GeometryTests {
    let laptop = ScreenInfo(uuid: "built-in", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 945), safeAreaTop: 37,
                            auxiliaryLeft: CGRect(x: 0, y: 945, width: 663, height: 37),
                            auxiliaryRight: CGRect(x: 849, y: 945, width: 663, height: 37), isPrimary: true)
    // To the left of and below the laptop, so both origins are negative.
    let monitor = ScreenInfo(uuid: "external", frame: CGRect(x: -2560, y: -200, width: 2560, height: 1440),
                             visibleFrame: CGRect(x: -2560, y: -200, width: 2560, height: 1415))

    @Test func notchPlacementUsesTheGapBetweenAuxiliaryAreas() {
        let placement = IslandGeometry.place(on: laptop, canvas: CGSize(width: 520, height: 160))
        #expect(placement.hasNotch)
        #expect(placement.notchWidth == 186)
        #expect(placement.windowFrame == CGRect(x: 496, y: 822, width: 520, height: 160))
    }

    @Test func externalMonitorGetsAVirtualNotchOnItself() {
        let placement = IslandGeometry.place(on: monitor, canvas: CGSize(width: 520, height: 160))
        #expect(!placement.hasNotch)
        #expect(placement.barHeight == 25)
        #expect(placement.windowFrame.midX == monitor.frame.midX)
        #expect(placement.windowFrame.maxY == monitor.frame.maxY)
    }

    @Test func unpluggedPreferredDisplayFallsBackToTheNotch() {
        #expect(IslandGeometry.choose(from: [monitor, laptop], preferredUUID: "gone")?.uuid == "built-in")
        #expect(IslandGeometry.choose(from: [monitor, laptop], preferredUUID: "external")?.uuid == "external")
        #expect(IslandGeometry.choose(from: [], preferredUUID: nil) == nil)
    }

    @Test func accessibilityFlipRoundTripsOnASecondaryScreen() {
        let window = CGRect(x: -2000, y: -100, width: 800, height: 600)
        let ax = Coordinates.flip(window, primaryHeight: 982)
        #expect(ax == CGRect(x: -2000, y: 482, width: 800, height: 600))
        #expect(Coordinates.flip(ax, primaryHeight: 982) == window)
    }

    @Test func halvesStayInsideTheOwningScreen() {
        let window = CGRect(x: -2000, y: 0, width: 800, height: 600)
        let screen = SnapGeometry.screen(for: window, in: [laptop, monitor])
        #expect(screen?.uuid == "external")
        #expect(SnapGeometry.target(for: .rightHalf, in: monitor.visibleFrame)
                == CGRect(x: -1280, y: -200, width: 1280, height: 1415))
    }

    @Test func edgeBetweenTwoDisplaysDoesNotSnap() {
        let screens = [laptop, monitor]
        #expect(SnapGeometry.zone(at: CGPoint(x: 1, y: 400), screens: screens) == nil)
        #expect(SnapGeometry.zone(at: CGPoint(x: -2559, y: 400), screens: screens)?.1 == .leftHalf)
        #expect(SnapGeometry.zone(at: CGPoint(x: 1511, y: 400), screens: screens)?.1 == .rightHalf)
    }
}
