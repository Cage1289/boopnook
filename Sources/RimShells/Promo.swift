#if RIM_DEBUG_HOOKS
import AppKit
import AVFoundation
import SwiftUI
import RimCore
import RimModules
import RimSystem

/// Acts out Boopnook over a landscape that covers the whole screen, and records it.
/// Only this process's own windows are ever asked for, so nothing else that is
/// open can be in the picture. Everything shown is made up.
@MainActor
public enum Promo {
    /// The screen, with a stage in the middle for the pet to keep to.
    private final class Set: ScreenProviding {
        let system = SystemScreens()
        static let floor: CGFloat = 96
        func screens() -> [ScreenInfo] {
            system.screens().filter { $0.safeAreaTop > 0 }.map { screen in
                var screen = screen
                screen.visibleFrame = CGRect(x: screen.frame.midX - 330, y: screen.frame.minY + Self.floor,
                                             width: 660, height: screen.frame.height - 40 - Self.floor)
                return screen
            }
        }
    }

    @Observable @MainActor final class Scenery { var theme = AccentTheme.aurora }

    private struct Backdrop: View {
        let scenery: Scenery
        var body: some View {
            GeometryReader { geometry in
                let size = geometry.size, look = scenery.theme.look
                ZStack {
                    LinearGradient(colors: look.sky, startPoint: .top, endPoint: .bottom)
                    if let orb = look.orb {
                        ZStack {
                            Circle().fill(orb.opacity(0.18)).frame(width: 190, height: 190)
                            if look.isMoon {
                                Circle().subtracting(Circle().offset(x: 34, y: -16).scale(0.92)).fill(orb)
                                    .frame(width: 104, height: 104).rotationEffect(.degrees(-12))
                            } else {
                                Circle().fill(orb).frame(width: 112, height: 112)
                            }
                        }.position(x: size.width * 0.72, y: size.height * 0.4)
                    }
                    Drifting(theme: scenery.theme)
                    Diorama.Hill(peak: 0.3, height: 0.4).fill(look.hills[0])
                    Diorama.Hill(peak: 0.7, height: 0.27).fill(look.hills[1])
                    Canvas { context, size in
                        for index in 0..<46 {
                            let x = size.width * (Double((index * 43 + 9) % 101) / 101), side = 4 + Double(index % 3) * 2
                            let y = size.height * (0.9 + Double((index * 7) % 10) * 0.0095)
                            let paint = index % 2 == 0 ? look.colors[0] : look.isLight ? Color.white : look.colors[1]
                            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: side, height: side)), with: .color(paint.opacity(0.6)))
                        }
                    }
                }
            }.ignoresSafeArea()
        }
    }

    /// Takes pictures and writes them to a film.
    private final class Camera: @unchecked Sendable {
        private let writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor
        private let bounds: CGRect, size: CGSize, me = ProcessInfo.processInfo.processIdentifier
        private var running = true
        private var start = 0.0
        private let developing = DispatchQueue(label: "developing", qos: .userInteractive)
        private(set) var frames = 0

        init(_ path: String, bounds: CGRect) throws {
            let url = URL(fileURLWithPath: path)
            try? FileManager.default.removeItem(at: url)
            (self.bounds, size) = (bounds, CGSize(width: bounds.width * 2, height: bounds.height * 2))
            writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
                AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 90_000_000]])
            input.expectsMediaDataInRealTime = true
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
            writer.add(input)
        }

        private func picture() -> CGImage? {
            typealias Grab = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return nil }
            let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
            // Front to back, and never anyone else's.
            var ids = list.filter { $0[kCGWindowOwnerPID as String] as? Int32 == me }
                .compactMap { ($0[kCGWindowNumber as String] as? UInt).flatMap { UnsafeRawPointer(bitPattern: $0) } }
                .map(Optional.some)
            guard !ids.isEmpty, let array = CFArrayCreate(nil, &ids, ids.count, nil) else { return nil }
            return unsafeBitCast(symbol, to: Grab.self)(bounds, array, 1 << 3)?.takeRetainedValue()
        }

        func roll() {
            writer.startWriting()
            writer.startSession(atSourceTime: .zero)
            start = CACurrentMediaTime()
        }

        /// Asked for on the main thread: from any other, a window that is moving
        /// and the picture wait half a second for each other.
        func shoot() {
            guard running, start > 0 else { return }
            let time = CACurrentMediaTime() - start
            guard let image = picture() else { return }
            developing.async { [self] in
                guard input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                guard let buffer else { return }
                CVPixelBufferLockBaseAddress(buffer, [])
                CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                          bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?
                    .draw(image, in: CGRect(origin: .zero, size: size))
                CVPixelBufferUnlockBaseAddress(buffer, [])
                if adaptor.append(buffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: 6000)) { frames += 1 }
            }
        }

        func cut() {
            running = false
            developing.sync {}
            input.markAsFinished()
            let closed = DispatchSemaphore(value: 0)
            writer.finishWriting { closed.signal() }
            closed.wait()
        }
    }

    static var first: NowPlaying { track("Paper Lanterns", "The Little Hours", .systemOrange, .systemPink) }

    private static func track(_ title: String, _ artist: String, _ top: NSColor, _ bottom: NSColor) -> NowPlaying {
        NowPlaying(title: title, artist: artist, isPlaying: true, source: "Music", appID: "com.apple.Music",
                   duration: 214, position: 71, measured: Date(),
                   artwork: SnapshotRenderer.sampleArtwork(title, top: top, bottom: bottom))
    }

    static var day: PanelData {
        var data = SnapshotRenderer.sampleDay
        data.canSnap = false
        data.canRestore = false
        data.scene = nil
        data.focus = nil
        data.keepingAwake = false
        data.features = data.features.map { PanelData.Feature(id: $0.id, title: $0.title, isOn: true) }
        data.clips = [PanelData.Clip(preview: "Flat white, oat milk", isPinned: true), PanelData.Clip(preview: "Meet at the station, 6:40")]
        data.apps = [AudioApp(id: "a", name: "Music", volume: 0.45, isPlaying: true, status: .adjusted),
                     AudioApp(id: "b", name: "Browser", volume: 1.4, isPlaying: true, status: .adjusted)]
        data.files = []
        data.note = "Idea: a tiny door in the wall"
        func at(_ minutes: Double) -> Date { Date(timeIntervalSinceNow: minutes * 60) }
        data.events = [CalendarEvent(id: "1", title: "Design review", start: at(50), end: at(80), call: URL(string: "https://meet.google.com/abc")),
                       CalendarEvent(id: "2", title: "Lunch with Sam", start: at(125), end: at(185)),
                       CalendarEvent(id: "3", title: "Standup", start: at(240), end: at(255), call: URL(string: "https://zoom.us/j/1"))]
        return data
    }

    /// `reel` is "island" or "pets".
    public static func film(_ reel: String, into folder: String, finished: @escaping @MainActor () -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let displays = Set(), scheduler = TimerScheduler(), scenery = Scenery()
        guard let screen = displays.screens().first else { print("needs the display with the notch"); return finished() }
        let backdrop = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backdrop.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 6)
        backdrop.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        backdrop.isReleasedWhenClosed = false
        backdrop.contentView = NSHostingView(rootView: Backdrop(scenery: scenery))
        backdrop.setFrame(screen.frame, display: true)
        backdrop.orderFrontRegardless()
        /// Asks for each window to be readable, as soon as there is one.
        let open = scheduler.repeating(every: 1.0 / 60) {
            for window in NSApp.windows where window.sharingType != .readOnly { window.sharingType = .readOnly }
        }
        var steps: [(TimeInterval, String, @MainActor () -> Void)] = []
        func at(_ time: TimeInterval, _ name: String = "", _ act: @escaping @MainActor () -> Void) { steps.append((time, name, act)) }

        @MainActor final class Props {
            var data = Promo.day
            var pet = PetKind.cat
            var outfit = Outfit.none
            var windows: [NSWindow] = []
            func clear() { windows.forEach { $0.close() }; windows = [] }
            func put(_ view: some View, _ size: CGSize, at origin: CGPoint) {
                let window = NSPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
                window.level = .statusBar
                window.isOpaque = false
                window.backgroundColor = .clear
                window.isReleasedWhenClosed = false
                let host = NSHostingView(rootView: view)
                host.sizingOptions = []
                window.contentView = host
                window.sharingType = .readOnly
                window.orderFrontRegardless()
                windows.append(window)
            }
        }
        let props = Props()
        let island = IslandWindow(displays: displays, scheduler: scheduler, accent: { scenery.theme }, pet: { props.pet },
                                  outfit: { props.outfit }, data: { props.data }, perform: { _ in }, tracksPointer: false, greets: false)
        island.setHidden(false)
        let brain = island.brain, stage = island.stage
        let show = { (content: IslandContent, beside: LiveActivity?) in island.render(content, beside: beside) }
        let first = Promo.first
        let second = track("Slow Tide", "The Little Hours", .systemTeal, .systemIndigo)
        let song = IslandContent.media(first)
        let focus = LiveActivity(id: "focus", title: "Focus 24:58", progress: 0.04)
        for app in SnapshotRenderer.sampleJump.recent.map(\.bundleID) + SnapshotRenderer.sampleJump.tools.compactMap(\.bundleID) + ["com.apple.Music"] {
            IconStore.shared.loadNow(app)
        }
        let end: TimeInterval
        let pet = PetWindow(displays: displays, scheduler: scheduler, accent: { scenery.theme }, outfit: { props.outfit })
        pet.connect(menu: { SnapshotRenderer.petMenu }, choose: { _ in })
        pet.neverClimbs = true

        if reel == "island" {
            at(0, "peek") { show(.idle, nil) }
            at(0.5) { stage.isBlinking = true }
            at(0.63) { stage.isBlinking = false }
            at(0.9) { brain.pointerMoved(to: .near); stage.gaze = CGPoint(x: -0.9, y: 0.6) }
            at(1.7) { stage.gaze = CGPoint(x: 0.9, y: 0.3) }
            at(2.5) { stage.gaze = CGPoint(x: 0, y: 0.8) }
            at(3.2) { brain.pointerMoved(to: .away) }
            at(4, "music") { props.data.nowPlaying = first; show(song, nil) }
            at(6.6, "player") { brain.pointerMoved(to: .near) }
            at(7.2) { brain.pointerMoved(to: .over) }
            for wait in stride(from: 7.25, to: 8.2, by: 0.05) { at(wait) { if brain.tab != .home { brain.tab = .home } } }
            at(10.4, "today") { brain.tab = .today }
            at(13.6, "jump") { brain.tab = .jump }
            at(16.6, "sound") { brain.tab = .sound }
            at(19.4) { brain.pointerMoved(to: .away) }
            at(20.6, "focus") { show(song, focus) }
            at(22.6, "volume") { show(.hud(HUDState(kind: .volume, level: 0.35, text: "Volume")), focus) }
            at(23) { show(.hud(HUDState(kind: .volume, level: 0.65, text: "Volume")), focus) }
            at(23.4) { show(.hud(HUDState(kind: .volume, level: 0.9, text: "Volume")), focus) }
            at(25) { show(song, focus) }
            at(25.6, "next") { props.data.nowPlaying = second; show(.media(second), focus) }
            at(28.4, "panel") {
                show(.idle, nil)
                brain.pointerMoved(to: .away)
                props.data.nowPlaying = first
                let size = NSHostingView(rootView: PanelView(data: props.data, opened: 0) { _ in }.fixedSize()).fittingSize
                props.put(PanelView(data: props.data, opened: 0) { _ in }.fixedSize()
                            .clipShape(RoundedRectangle(cornerRadius: 18)), size,
                          at: CGPoint(x: screen.frame.midX + 118, y: screen.frame.maxY - 42 - size.height))
            }
            let looks: [(AccentTheme, PetKind, Outfit)] = [
                (.sakura, .bunny, .flowers), (.matcha, .panda, .glasses), (.ember, .fox, .scarf), (.lagoon, .axolotl, .crown),
                (.candy, .hamster, .party), (.snowday, .dog, .beanie), (.honey, .cat, .bow)]
            for (index, look) in looks.enumerated() {
                at(31 + Double(index) * 0.8, index == 0 ? "themes" : "") {
                    (scenery.theme, props.pet, props.outfit) = look
                    (props.data.accent, props.data.pet, props.data.outfit) = look
                    props.clear()
                    let view = PanelView(data: props.data, opened: index + 1) { _ in }.fixedSize()
                    let size = NSHostingView(rootView: view).fittingSize
                    props.put(view.clipShape(RoundedRectangle(cornerRadius: 18)), size,
                              at: CGPoint(x: screen.frame.midX + 118, y: screen.frame.maxY - 42 - size.height))
                    show(.idle, nil)
                }
            }
            end = 37.4
        } else {
            func turn(_ time: TimeInterval, _ name: String, _ theme: AccentTheme, _ kind: PetKind, _ outfit: Outfit, _ trick: PetTrick) {
                at(time - 0.6) {
                    pet.act(.sit)
                    (scenery.theme, props.outfit, props.pet) = (theme, outfit, kind)
                    pet.roam(kind)
                }
                at(time, name) { pet.play(trick) }
            }
            props.pet = .eyes
            at(0) { show(.idle, nil) }
            at(0.6, "out") { pet.roam(.cat) }
            at(3.2) { pet.act(.wave) }
            at(5, "ball") { pet.play(.ball) }
            at(11, "butterfly") { pet.play(.butterfly) }
            turn(16, "bubbles", .lagoon, .axolotl, .none, .bubbles)
            turn(21.5, "flip", .snowday, .fox, .scarf, .flip)
            turn(24, "dive", .snowday, .fox, .scarf, .special)
            turn(28.6, "skate", .candy, .dog, .beanie, .skate)
            turn(33, "box", .matcha, .panda, .none, .box)
            turn(39.5, "wheel", .honey, .hamster, .none, .special)
            turn(44, "bath", .lullaby, .bunny, .none, .bath)
            turn(50, "dance", .ember, .cat, .glasses, .dance)
            at(54.6, "menu") { pet.act(.sit); pet.pressed(at: pet.position); pet.released() }
            at(58.6, "nap") { scenery.theme = .aurora; props.outfit = .none; pet.roam(.cat); pet.play(.nap) }
            at(62, "family") {
                pet.hide()
                scenery.theme = .sakura
                let kinds = PetKind.allCases.filter { $0 != .eyes }
                let outfits: [Outfit] = [.bow, .beanie, .flowers, .scarf, .glasses, .party, .crown]
                for (index, kind) in kinds.enumerated() {
                    let rig = PetRig(pet: kind)
                    rig.dress = PetDress(outfit: outfits[index], tint: .sakura)
                    let window = NSPanel(contentRect: CGRect(x: screen.frame.midX - 378 + CGFloat(index) * 108, y: Set.floor - PetWindow.footInset,
                                                             width: 108, height: 116),
                                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                    window.level = .statusBar
                    window.isOpaque = false
                    window.backgroundColor = .clear
                    window.isReleasedWhenClosed = false
                    window.contentView = rig
                    window.sharingType = .readOnly
                    window.orderFrontRegardless()
                    props.windows.append(window)
                    let poses: [PetPose] = [.wave, .dance, .sing, .wave, .sit, .dance, .wave]
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(index) * 0.12) {
                        MainActor.assumeIsolated { rig.show(poses[index], facing: index > 3 ? -1 : 1) }
                    }
                }
            }
            at(63.4) {
                Confetti.burst(from: NSPoint(x: screen.frame.midX, y: 640), theme: .sakura)?.sharingType = .readOnly
            }
            end = 67
        }

        let camera: Camera
        do { camera = try Camera(folder + "/\(reel).mov", bounds: CGRect(x: screen.frame.midX - 530, y: 0, width: 1060, height: screen.frame.height)) } catch {
            print("could not film: \(error)"); return finished()
        }
        /// Where the pet is, for a camera to follow: seconds, then points from the film's top left.
        @MainActor final class Trail { var lines: [String] = []; var from = 0.0 }
        let trail = Trail()
        let following = scheduler.repeating(every: 1.0 / 30) {
            guard trail.from > 0 else { return }
            camera.shoot()
            trail.lines.append(String(format: "%.3f %.1f %.1f", CACurrentMediaTime() - trail.from,
                                      pet.position.x - screen.frame.midX + 530, screen.frame.maxY - pet.position.y))
        }
        // Time for the island to warm up and the window server to hear of it all.
        let lead = 2.0
        DispatchQueue.main.asyncAfter(deadline: .now() + lead) { MainActor.assumeIsolated { camera.roll(); trail.from = CACurrentMediaTime() } }
        for (time, _, act) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + lead + time) { MainActor.assumeIsolated { act() } }
        }
        let cues = steps.filter { !$0.1.isEmpty }.map { "\($0.1) \($0.0)" }.joined(separator: "\n") + "\nend \(end)\n"
        try? cues.write(toFile: folder + "/\(reel).txt", atomically: true, encoding: .utf8)
        DispatchQueue.main.asyncAfter(deadline: .now() + lead + end) {
            MainActor.assumeIsolated {
                open.cancel()
                following.cancel()
                try? trail.lines.joined(separator: "\n").write(toFile: folder + "/\(reel)-trail.txt", atomically: true, encoding: .utf8)
                camera.cut()
                print("\(reel): \(camera.frames) frames in \(end) s")
                props.clear()
                pet.close()
                island.close()
                backdrop.close()
                finished()
            }
        }
    }
}
#endif
