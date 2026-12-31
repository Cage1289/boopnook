// How the island shows what is playing, and the bubble for a second live thing.
import AppKit
import SwiftUI
import RimCore
import RimModules

/// App icons. Reading one takes long enough to drop frames, so it happens off
/// the main thread and the views fill in when it arrives.
@MainActor @Observable
final class IconStore {
    static let shared = IconStore()

    private var icons: [String: NSImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    func icon(_ appID: String) -> NSImage? {
        if let icon = icons[appID] { return icon }
        if asked.insert(appID).inserted {
            Task.detached(priority: .userInitiated) {
                let picture = IconStore.read(appID)
                await MainActor.run { IconStore.shared.keep(picture, for: appID) }
            }
        }
        return nil
    }

    /// For drawing a still picture, which cannot wait.
    func loadNow(_ appID: String) {
        asked.insert(appID)
        keep(Self.read(appID), for: appID)
    }

    private func keep(_ picture: CGImage?, for appID: String) {
        if let picture { icons[appID] = NSImage(cgImage: picture, size: NSSize(width: 64, height: 64)) }
    }

    /// Decoded at the size it is drawn, so nothing is left to do on screen.
    private nonisolated static func read(_ appID: String) -> CGImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) else { return nil }
        var bounds = CGRect(x: 0, y: 0, width: 128, height: 128)
        return NSWorkspace.shared.icon(forFile: url.path).cgImage(forProposedRect: &bounds, context: nil, hints: nil)
    }
}

/// Covers and their colours, so each is worked out once.
@MainActor
enum ArtCache {
    struct Look {
        let image: NSImage
        let colour: Color
    }

    private static var looks: [String: Look] = [:]

    static func look(_ artwork: Artwork) -> Look? {
        if let look = looks[artwork.id] { return look }
        guard let image = NSImage(data: artwork.data),
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let colour = ArtTint.pick(rgba: pixels).map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
        let look = Look(image: image, colour: colour ?? .white)
        // A handful is plenty; only the current cover is on show.
        if looks.count >= 12 { looks.removeAll() }
        looks[artwork.id] = look
        return look
    }

    /// The cover's colour, or the accent when there is no cover.
    static func tint(_ track: NowPlaying, accent: AccentTheme) -> Color {
        track.artwork.flatMap(look)?.colour ?? accent.lead
    }
}

/// The cover; failing that the app's icon, or a note in the accent colours.
struct ArtTile: View {
    let track: NowPlaying
    let accent: AccentTheme
    let size: CGFloat

    var body: some View {
        picture
            .frame(width: size, height: size)
            // A new track turns the tile over.
            .id(track.title)
            .transition(.asymmetric(insertion: .modifier(active: Flip(angle: -90), identity: Flip(angle: 0)),
                                    removal: .modifier(active: Flip(angle: 90), identity: Flip(angle: 0))))
    }

    @ViewBuilder private var picture: some View {
        let corner = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        if let look = track.artwork.flatMap(ArtCache.look) {
            Image(nsImage: look.image).resizable().interpolation(.high).scaledToFill()
                .frame(width: size, height: size).clipShape(corner)
        } else if track.isBare, let icon = track.appID.flatMap(IconStore.shared.icon) {
            // App icons carry their own margin.
            Image(nsImage: icon).resizable().interpolation(.high).scaleEffect(1.16)
        } else {
            corner
                .fill(LinearGradient(colors: accent.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Image(systemName: "music.note").font(.system(size: size * 0.48, weight: .bold))
                    .foregroundStyle(.black.opacity(0.75)))
        }
    }

    private struct Flip: ViewModifier {
        let angle: Double
        func body(content: Content) -> some View {
            content.rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0))
                .opacity(abs(angle) > 80 ? 0 : 1)
        }
    }
}

/// Where the song has got to. Drag it to move.
struct Scrubber: View {
    let track: NowPlaying
    let tint: Color
    let canSeek: Bool
    let seek: @MainActor (Double) -> Void

    @State private var dragged: Double?
    @State private var isHovered = false
    @Environment(\.ink) private var ink

    var body: some View {
        if let duration = track.duration, duration > 0 {
            TimelineView(.periodic(from: .now, by: track.isPlaying ? 0.5 : 60)) { context in
                let elapsed = dragged ?? track.elapsed(at: context.date) ?? 0
                HStack(spacing: 8) {
                    Text(clock(elapsed)).frame(width: 34, alignment: .leading)
                    bar(fraction: elapsed / duration, duration: duration)
                    Text("-" + clock(duration - elapsed)).frame(width: 38, alignment: .trailing)
                }
                .font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(ink.opacity(0.55))
            }
        }
    }

    private func bar(fraction: Double, duration: Double) -> some View {
        GeometryReader { geometry in
            let isActive = isHovered || dragged != nil
            let width = geometry.size.width
            let filled = max(6, width * min(1, max(0, fraction)))
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(0.16)).frame(height: isActive ? 8 : 5)
                Capsule().fill(tint).frame(width: filled, height: isActive ? 8 : 5)
                Circle().fill(.white).frame(width: 11, height: 11).offset(x: filled - 7)
                    .opacity(isActive ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard canSeek else { return }
                    dragged = duration * min(1, max(0, value.location.x / width))
                }
                .onEnded { _ in
                    if let dragged { seek(dragged) }
                    dragged = nil
                })
            .onHover { isHovered = $0 && canSeek }
            .animation(IslandMotion.pop, value: isActive)
        }
    }

    private func clock(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// The Home page while something plays.
struct PlayerCard: View {
    let track: NowPlaying
    let data: PanelData
    let accent: AccentTheme
    let space: Namespace.ID
    let perform: @MainActor (PanelAction) -> Void

    private var tint: Color { ArtCache.tint(track, accent: accent) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button { perform(.openSource) } label: {
                    ArtTile(track: track, accent: accent, size: 56)
                        .matchedGeometryEffect(id: "art", in: space)
                        .shadow(color: tint.opacity(0.55), radius: 12)
                }
                .help("Open \(track.source)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.system(size: 15, weight: .bold))
                    Text(track.artist).font(.system(size: 12, weight: .medium)).opacity(0.55)
                }
                .lineLimit(1)
                .contentTransition(.opacity)
                Spacer(minLength: 6)
                Equalizer(isPlaying: track.isPlaying, colour: tint).matchedGeometryEffect(id: "eq", in: space)
            }
            .frame(height: 56)
            .rise(0)
            if track.duration != nil, track.position != nil {
                Scrubber(track: track, tint: tint, canSeek: data.canControlPlayer) { perform(.playback(.seek($0))) }
                    .frame(height: 16)
                    .rise(1)
            }
            HStack(spacing: 8) {
                orb(.deepWork)
                orb(.present)
                Spacer(minLength: 0)
                transport
                Spacer(minLength: 0)
                orb(.breather)
                circle(data.keepingAwake == true ? "eye.fill" : "moon.zzz.fill", isOn: data.keepingAwake == true,
                       help: "Keep the display awake") { perform(.toggleKeepAwake) }
            }
            .frame(height: 40)
            .rise(2)
        }
    }

    private var transport: some View {
        HStack(spacing: canSkip ? 8 : 14) {
            if canSkip { skip(-10, "gobackward.10", "Back 10 seconds") }
            step("backward.fill", "Previous", .previous)
            Button { perform(.playback(.playPause)) } label: {
                Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.black)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(.white))
                    .contentShape(Circle())
            }
            .help(track.isPlaying ? "Pause" : "Play")
            step("forward.fill", "Next", .next)
            if canSkip { skip(10, "goforward.10", "Forward 10 seconds") }
        }
    }

    private var canSkip: Bool { data.canControlPlayer && track.position != nil }

    private func skip(_ seconds: Double, _ symbol: String, _ help: String) -> some View {
        Button {
            if let command = PlayerCommand.skip(seconds, in: track, at: Date()) { perform(.playback(command)) }
        } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).opacity(0.8)
                .frame(width: 30, height: 34).contentShape(Circle())
        }
        .help(help)
    }

    private func step(_ symbol: String, _ help: String, _ command: PlayerCommand) -> some View {
        Button { perform(.playback(command)) } label: {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .frame(width: 34, height: 34).contentShape(Circle())
        }
        .help(help)
    }

    private func orb(_ scene: RimScene) -> some View {
        circle(scene.symbol, isOn: data.scene == scene, help: scene.title) { perform(.scene(scene)) }
    }

    private func circle(_ symbol: String, isOn: Bool, help: String,
                        action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isOn ? .black : .white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 30)
                .background {
                    if isOn { Circle().fill(accent.gradient) } else { Circle().fill(.white.opacity(0.1)) }
                }
                .contentShape(Circle())
        }
        .help(help)
    }
}

/// The soft bridge the bubble pulls away from the island on: two shapes blurred
/// together and then cut back to a hard edge.
struct Goo: View, Animatable {
    /// From the island's edge to the bubble's centre; negative is inside.
    var separation: CGFloat
    let diameter: CGFloat

    nonisolated var animatableData: CGFloat {
        get { separation }
        set { separation = newValue }
    }

    /// Where the island's edge is within this view.
    static let edge: CGFloat = 40
    static let width: CGFloat = 100

    var body: some View {
        Canvas { context, size in
            context.addFilter(.alphaThreshold(min: 0.5, color: .black))
            context.addFilter(.blur(radius: 5))
            context.drawLayer { layer in
                let top = (size.height - diameter) / 2
                layer.fill(Path(roundedRect: CGRect(x: 0, y: top, width: Self.edge, height: diameter),
                                cornerRadius: 11), with: .color(.black))
                layer.fill(Path(ellipseIn: CGRect(x: Self.edge + separation - diameter / 2, y: top,
                                                  width: diameter, height: diameter)), with: .color(.black))
            }
        }
        .frame(width: Self.width, height: diameter + 10)
    }
}
