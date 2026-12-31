#if RIM_DEBUG_HOOKS
import AppKit
import SwiftUI
import RimCore
import RimModules
import RimSystem

/// Plays the real island through its states, saving frames of its own window
/// only, so its motion can be checked without watching the screen. While
/// filming, the window is parked off every display.
@MainActor
public enum IslandFilm {
    private static let framesPerSecond = 30.0

    /// The window as the window server composites it. Drawing the view into a
    /// bitmap instead loses blur and turns some symbols black. Reading our own
    /// window needs no permission. The call left the SDK, hence the lookup.
    static func composite(_ window: NSWindow) -> CGImage? {
        typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        // This window only, without its frame, at full resolution.
        return unsafeBitCast(symbol, to: Grab.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?
            .takeRetainedValue()
    }

    /// The height the second equaliser bar is being drawn at right now.
    private static func barHeight(in view: NSView) -> CGFloat? {
        if let bars = view as? Equalizer.BarsView, let layers = bars.layer?.sublayers, layers.count > 1 {
            return layers[1].presentation()?.bounds.height
        }
        return view.subviews.lazy.compactMap(barHeight).first
    }

    /// With `savesFrames` off it only times the main thread, which saving
    /// frames would distort.
    public static func run(into folder: String, scheduler: Scheduling, savesFrames: Bool,
                           finished: @escaping @MainActor () -> Void) {
        @MainActor final class Sample { var data = SnapshotRenderer.samplePanel }
        let sample = Sample()
        sample.data.scene = nil
        sample.data.focus = nil
        sample.data.keepingAwake = false
        sample.data.pet = .cat

        let window = IslandWindow(
            displays: SystemScreens(), scheduler: scheduler, pet: { sample.data.pet }, data: { sample.data },
            perform: { action in
                if case .scene(let scene) = action {
                    sample.data.scene = sample.data.scene == scene ? nil : scene
                }
            },
            tracksPointer: false, greets: false)
        window.setHidden(false)
        if savesFrames {
            window.window.sharingType = .readOnly
            window.window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        } else {
            // Timed on screen, where drawing costs what it really does.
            window.window.alphaValue = 0.01
        }
        let brain = window.brain, stage = window.stage

        let first = SnapshotRenderer.sampleTrack()
        let second = SnapshotRenderer.sampleTrack("Blue Morning", top: .systemTeal, bottom: .systemIndigo)
        sample.data.nowPlaying = first
        let song = IslandContent.media(first)
        let timer = SnapshotRenderer.focus
        let show = { (content: IslandContent, beside: LiveActivity?) in window.render(content, beside: beside) }
        let volume = { (level: Double) in IslandContent.hud(HUDState(kind: .volume, level: level, text: "Volume")) }
        let near = { brain.pointerMoved(to: .near) }
        let away = { brain.pointerMoved(to: .away) }
        let script: [(Double, @MainActor () -> Void)] = [
            (0.1, { show(.idle, nil) }),
            (0.5, { stage.isBlinking = true }),
            (0.63, { stage.isBlinking = false }),
            (0.9, { near(); stage.gaze = CGPoint(x: -0.9, y: 0.6) }),
            (1.5, { stage.gaze = CGPoint(x: 0.8, y: 0.3) }),
            (2.0, { away() }),
            (2.6, { show(song, nil) }),
            (5.2, { near(); stage.gaze = .zero }),
            (6.2, { brain.pointerMoved(to: .over) }),
            (7.6, { brain.tab = .jump }),
            (9.0, { brain.tab = .sound }),
            (9.8, { brain.tab = .home }),
            (10.6, { away() }),
            (11.6, { show(song, timer) }),
            (13.0, { show(volume(0.35), timer) }),
            (13.4, { show(volume(0.7), timer) }),
            (13.8, { show(volume(0.9), timer) }),
            (15.0, { show(song, timer) }),
            (15.8, { sample.data.nowPlaying = second; show(.media(second), timer) }),
            (18.8, { show(.idle, nil) }),
        ]
        // Time for the island to warm up first.
        let lead = 1.2
        for (time, step) in script {
            DispatchQueue.main.asyncAfter(deadline: .now() + time + lead) { MainActor.assumeIsolated { step() } }
        }

        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let writer = DispatchQueue(label: "rim.film")
        let start = CACurrentMediaTime() + lead
        var frame = 0
        var times: [Double] = []
        var ticking: Lease?
        var barHeights: [CGFloat] = []
        ticking = scheduler.repeating(every: savesFrames ? 1 / framesPerSecond : 1.0 / 120) {
            let elapsed = CACurrentMediaTime() - start
            guard elapsed >= 0 else { return }
            guard elapsed < 20.4 else {
                ticking?.cancel()
                writer.sync {}
                let list = times.map { String(format: "%.3f", $0) }.joined(separator: "\n")
                try? list.write(toFile: folder + "/times.txt", atomically: true, encoding: .utf8)
                if !savesFrames {
                    let seen = Set(barHeights.map { Int($0.rounded()) }).sorted()
                    print("equaliser bar heights seen: \(seen)")
                }
                window.close()
                finished()
                return
            }
            guard savesFrames else {
                times.append(elapsed)
                // While the song is showing, read what the screen is drawing.
                if (11.0...11.5).contains(elapsed), barHeights.count < 40,
                   let height = window.view.flatMap(barHeight) {
                    barHeights.append(height)
                }
                return
            }
            guard let image = composite(window.window) else { return }
            times.append(elapsed)
            let name = String(format: "%@/frame%04d.png", folder, frame)
            frame += 1
            writer.async {
                let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                try? data?.write(to: URL(fileURLWithPath: name))
            }
        }
    }
}
#endif
