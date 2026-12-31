#if RIM_DEBUG_HOOKS
import AppKit
import SwiftUI
import RimCore
import RimModules
import RimSystem

/// Saves the pets and the island, on nothing, as pictures for the web page.
@MainActor
public enum SiteArt {
    private static let rate = 20.0
    /// What each pet is filmed doing, and for how long.
    private static let acts: [(PetPose, TimeInterval)] = [
        (.sit, 2.4), (.walk, 1.6), (.wave, 1.8), (.dance, 2.4), (.special, 3.6), (.fall, 0.4), (.nap, 2.4)]

    public static func write(into folder: String, finished: @escaping @MainActor () -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let saving = DispatchQueue(label: "saving", qos: .userInitiated, attributes: .concurrent), group = DispatchGroup()
        func save(_ window: NSWindow, _ name: String) {
            guard let image = IslandFilm.composite(window) else { return }
            saving.async(group: group) {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
            }
        }
        let pets = PetKind.allCases.filter { $0 != .eyes }.enumerated().map { index, kind in
            let rig = PetRig(pet: kind)
            let window = NSPanel(contentRect: CGRect(x: 60 + index * 130, y: 200, width: 108, height: 116),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = .statusBar
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.sharingType = .readOnly
            window.contentView = rig
            window.orderFrontRegardless()
            return (kind, rig, window)
        }
        let scheduler = TimerScheduler()
        var start = 1.5
        for (pose, seconds) in acts {
            let begins = start
            DispatchQueue.main.asyncAfter(deadline: .now() + begins) {
                MainActor.assumeIsolated { pets.forEach { $0.1.show(pose, facing: 1); if pose == .sit { $0.1.fidget() } } }
            }
            for frame in 0..<Int(seconds * rate) {
                // Into the pose first, for the ones that go round and round.
                let settle = [.walk, .dance, .nap].contains(pose) ? 0.5 : 0.05
                DispatchQueue.main.asyncAfter(deadline: .now() + begins + settle + Double(frame) / rate) {
                    MainActor.assumeIsolated {
                        for (kind, _, window) in pets { save(window, "\(kind.rawValue)-\(pose)-\(String(format: "%03d", frame))") }
                    }
                }
            }
            start += seconds + 0.6
            DispatchQueue.main.asyncAfter(deadline: .now() + start - 0.05) {
                MainActor.assumeIsolated { pets.forEach { $0.1.show(.sit, facing: 1) } }
            }
            start += 0.4
        }

        // The island, page by page.
        var data = Promo.day
        data.nowPlaying = Promo.first
        data.accent = .aurora
        let shown = data
        let island = IslandWindow(displays: SystemScreens(), scheduler: scheduler, accent: { .aurora }, pet: { .cat }, outfit: { .none },
                                  data: { shown }, perform: { _ in }, tracksPointer: false, greets: false)
        for app in SnapshotRenderer.sampleJump.recent.map(\.bundleID) + SnapshotRenderer.sampleJump.tools.compactMap(\.bundleID) + ["com.apple.Music"] {
            IconStore.shared.loadNow(app)
        }
        island.window.sharingType = .readOnly
        island.setHidden(false)
        let song = IslandContent.media(Promo.first), focus = LiveActivity(id: "focus", title: "Focus 24:58", progress: 0.04)
        let shots: [(String, @MainActor () -> Void)] = [
            ("music", { island.render(song, beside: focus) }),
            ("volume", { island.render(.hud(HUDState(kind: .volume, level: 0.65, text: "Volume")), beside: nil) }),
            ("home", { island.render(song, beside: nil); island.brain.pointerMoved(to: .near); island.brain.click(); island.brain.tab = .home }),
            ("today", { island.brain.tab = .today }), ("jump", { island.brain.tab = .jump }),
            ("sound", { island.brain.tab = .sound }), ("clips", { island.brain.tab = .clips }),
        ]
        for (index, shot) in shots.enumerated() {
            let time = 2 + Double(index) * 2.4
            DispatchQueue.main.asyncAfter(deadline: .now() + time) { MainActor.assumeIsolated { shot.1() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + time + 2.2) { MainActor.assumeIsolated { save(island.window, "island-\(shot.0)") } }
        }
        let end = max(start, 2 + Double(shots.count) * 2.4) + 0.5
        DispatchQueue.main.asyncAfter(deadline: .now() + end) {
            MainActor.assumeIsolated {
                pets.forEach { $0.2.close() }
                island.close()
                group.wait()
                finished()
            }
        }
    }
}
#endif
