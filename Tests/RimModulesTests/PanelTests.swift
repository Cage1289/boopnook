import Foundation
import Testing
import RimCore
import RimModules
import TestSupport

@MainActor
private final class Memory: PreferenceStore {
    var values: [String: String] = [:]
    func string(_ key: String) -> String? { values[key] }
    func set(_ value: String, for key: String) { values[key] = value }
}

@MainActor
private final class Power: PowerAssertions {
    var held = 0
    func keepDisplayAwake(reason: String) -> Lease? {
        held += 1
        return Lease { [weak self] in self?.held -= 1 }
    }
}

@MainActor
@Suite struct PanelTests {
    fileprivate func panel(_ power: Power = Power()) -> (Harness, PanelModel) {
        let h = Harness()
        h.registry.register(SceneController.self) { SceneController(context: $0) }
        h.registry.register(FocusTimer.self) { FocusTimer(context: $0) }
        h.registry.register(KeepAwake.self) { KeepAwake(context: $0, power: power) }
        h.registry.register(FileShelf.self) { FileShelf(context: $0) }
        return (h, PanelModel(registry: h.registry, preferences: Preferences(store: Memory())))
    }

    @Test func aSceneSwitchesOnWhatItNeeds() {
        let power = Power()
        let (h, model) = panel(power)
        model.toggle(.deepWork)
        #expect([SceneController.id, FocusTimer.id, KeepAwake.id].allSatisfy(h.registry.isEnabled))
        #expect(power.held == 1)
        #expect(model.data().scene == .deepWork)
        #expect(model.data().focus?.hasPrefix("Focus 25:") == true)
    }

    @Test func switchedOffModulesHaveNoSection() {
        let (_, model) = panel()
        let data = model.data()
        #expect(data.files == nil && data.clips == nil && data.apps == nil)
        #expect(!data.canSnap && !data.hasFocusTimer && data.keepingAwake == nil)
        #expect(data.features.map(\.title) == ["Focus Timer", "Keep Awake", "File Shelf"])
    }

    @Test func nothingPrivateReachesThePanelDuringAShare() {
        let (h, model) = panel()
        h.registry.setEnabled(FileShelf.id, true)
        model.addFiles([URL(fileURLWithPath: "/tmp/payroll.pdf")])
        h.services.bus.publish(NowPlayingChanged(NowPlaying(title: "Private", artist: "A", isPlaying: true)))
        #expect(model.data().files?.count == 1)
        h.services.bus.publish(PrivacyChanged(true))
        let data = model.data()
        #expect(data.isPrivate && data.files == [] && data.nowPlaying == nil)
    }

    @Test func accentAndLinkCleaningArePersisted() {
        let store = Memory()
        let preferences = Preferences(store: store)
        preferences.accent = .ember
        preferences.cleansLinks = true
        let reloaded = Preferences(store: store)
        #expect(reloaded.accent == .ember && reloaded.cleansLinks)
    }
}
