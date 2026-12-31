import Testing
import RimCore
import RimModules
import TestSupport

@Suite struct CallAppTests {
    /// Re-rendering a call app's audio can echo to the other side when sharing audio.
    @Test(arguments: ["com.hnc.Discord", "com.microsoft.teams2", "com.apple.FaceTime",
                      "Cisco-Systems.Spark", "com.rogueamoeba.audiohijack"])
    func callAndRoutingAppsAreNeverTappedByDefault(bundleID: String) {
        let plan = AudioRoutingPlanner.plan(
            processes: [AudioProcess(objectID: 1, pid: 2, bundleID: bundleID)], volumes: [bundleID: 0.5],
            output: AudioOutputDevice(uid: "s", name: "S"), ownPID: 1)
        #expect(plan.isEmpty)
    }
}

@MainActor
private final class Board: PasteboardAccess {
    var changeCount = 0
    var text = ""
    var types: Set<String> = ["public.utf8-plain-text"]
    var written: [String] = []
    var newerCopyArrivesAfterRead = false
    func copy(_ string: String) { changeCount += 1; text = string }
    func snapshot() -> PasteboardSnapshot? {
        let result = PasteboardSnapshot(changeCount: changeCount, types: types, string: text)
        if newerCopyArrivesAfterRead { changeCount += 1 }
        return result
    }
    func write(_ string: String) -> Int {
        written.append(string)
        copy(string)
        return changeCount
    }
}

@MainActor
@Suite struct ClipboardRaceTests {
    @Test func aReadSpanningTwoCopiesIsDiscarded() {
        var count = 1
        let torn = consistentRead(changeCount: { count }) { seen in
            count += 1
            return PasteboardSnapshot(changeCount: seen, types: [], string: "hunter2")
        }
        #expect(torn == nil)
    }

    @Test func leavingThePasswordManagerBeforeThePollDoesNotHideIt() {
        var history = FrontmostHistory(current: "com.1password.1password")
        history.activated("com.example.editor", at: 10)
        #expect(history.apps(within: 1.5, at: 10.4).contains("com.1password.1password"))
        #expect(!history.apps(within: 1.5, at: 20).contains("com.1password.1password"))
        let snapshot = PasteboardSnapshot(changeCount: 1, types: [], string: "hunter2",
                                          frontmostBundleID: "com.example.editor",
                                          recentBundleIDs: history.apps(within: 1.5, at: 10.4))
        #expect(ClipboardPolicy().evaluate(snapshot) == .reject(.excludedApp))
    }

    fileprivate func vault(_ board: Board) -> Harness {
        let h = Harness()
        h.registry.register(ClipboardVault.self) { ClipboardVault(context: $0, pasteboard: board, cleansLinks: { true }) }
        h.registry.setEnabled(ClipboardVault.id, true)
        return h
    }

    @Test func aPlainTrackedLinkIsCleanedOnceAndStoredClean() {
        let board = Board()
        let h = vault(board)
        board.copy("https://example.com/a?utm_source=x&id=1")
        h.scheduler.advance(by: 2)
        #expect(board.written == ["https://example.com/a?id=1"])
        #expect(h.services.store.clips.map(\.text) == ["https://example.com/a?id=1"])
    }

    @Test func cleaningNeverOverwritesANewerCopyOrFormattedContent() {
        let newer = Board()
        newer.newerCopyArrivesAfterRead = true
        let h = vault(newer)
        newer.copy("https://example.com/a?utm_source=x")
        h.scheduler.advance(by: 0.5)
        #expect(newer.written.isEmpty)

        let formatted = Board()
        formatted.types.insert("public.html")
        let other = vault(formatted)
        formatted.copy("https://example.com/a?utm_source=x")
        other.scheduler.advance(by: 0.5)
        #expect(formatted.written.isEmpty)
    }
}

@MainActor
@Suite struct PrivacyStartupTests {
    private final class Surface: IslandSurface {
        var celebrations = 0
        func open(_ tab: IslandBrain.Tab) {}
        func celebrate() { celebrations += 1 }
        var everShown = false
        func render(_ content: IslandContent, beside: LiveActivity?) {}
        func setHidden(_ hidden: Bool) { if !hidden { everShown = true } }
        func close() {}
    }
    private final class Sharing: ScreenShareDetecting {
        func isScreenShared() -> Bool { true }
        func observe(_ handler: @escaping @MainActor () -> Void) -> Lease { Lease {} }
    }

    @Test func anIslandStartedDuringAShareIsNeverShown() {
        let h = Harness()
        let surface = Surface()
        h.registry.register(ScreenShareGuard.self) { ScreenShareGuard(context: $0, detector: Sharing()) }
        h.registry.register(IslandHUD.self) { IslandHUD(context: $0, volume: nil, makeSurface: { surface }) }
        h.enablement.enabled = [ScreenShareGuard.id.rawValue, IslandHUD.id.rawValue]
        h.registry.reconcile()
        #expect(!surface.everShown)
        #expect(h.scheduler.activeCount == 0, "privacy detection is event driven, not polled")
    }
}
