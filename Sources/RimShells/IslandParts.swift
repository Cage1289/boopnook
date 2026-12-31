// The pieces the island is drawn from: its shape, the eyes, the equaliser and
// the motion it all shares.
import AppKit
import SwiftUI
import RimModules

enum IslandMotion {
    /// Opening overshoots a little; closing does not, so it settles crisply.
    static var grow: Animation { calm ?? .spring(response: 0.40, dampingFraction: 0.72) }
    static var shrink: Animation { calm ?? .spring(response: 0.38, dampingFraction: 0.86) }
    static var morph: Animation { calm ?? .spring(response: 0.34, dampingFraction: 0.82) }
    static var pop: Animation { calm ?? .spring(response: 0.28, dampingFraction: 0.62) }
    /// Slow enough to watch the bubble pull away.
    static var split: Animation { calm ?? .spring(response: 0.55, dampingFraction: 0.68) }

    /// With Reduce Motion on, things change place quickly and without a bounce.
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private static var calm: Animation? { isReduced ? .easeOut(duration: 0.16) : nil }
}

/// The outline of the island: a black shape hanging from the top of the screen,
/// with corners that ease into their sides the way Apple's hardware and icons do
/// rather than starting abruptly. `rect` includes the flare on both sides.
struct IslandShape: Shape {
    var flare: CGFloat
    var radius: CGFloat
    /// The rim is the same outline left open along the top.
    var isClosed = true
    /// Half a line's width, so a stroke stays inside the black.
    var inset: CGFloat = 0

    /// How far along its sides a corner starts to turn, in radii.
    static let ease: CGFloat = 1.528665

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, radius) }
        set { flare = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let left = rect.minX + flare + inset, right = rect.maxX - flare - inset
        let top = rect.minY + flare, bottom = rect.maxY - inset
        let corner = max(0, min(radius - inset, (right - left) / 2 / Self.ease, (bottom - top) / Self.ease))
        var path = Path()
        // The shoulders curve out into the edge of the screen.
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addCurve(to: CGPoint(x: left, y: top), control1: CGPoint(x: rect.minX + (left - rect.minX) * 0.6, y: rect.minY),
                      control2: CGPoint(x: left, y: rect.minY + flare * 0.4))
        path.addLine(to: CGPoint(x: left, y: bottom - corner * Self.ease))
        turn(&path, at: CGPoint(x: left, y: bottom), corner, from: CGVector(dx: 0, dy: -1), to: CGVector(dx: 1, dy: 0))
        path.addLine(to: CGPoint(x: right - corner * Self.ease, y: bottom))
        turn(&path, at: CGPoint(x: right, y: bottom), corner, from: CGVector(dx: -1, dy: 0), to: CGVector(dx: 0, dy: -1))
        path.addLine(to: CGPoint(x: right, y: top))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control1: CGPoint(x: right, y: rect.minY + flare * 0.4),
                      control2: CGPoint(x: rect.maxX - (rect.maxX - right) * 0.6, y: rect.minY))
        if isClosed { path.closeSubpath() }
        return path
    }

    /// A continuous corner: three curves whose bend builds up and dies away.
    private func turn(_ path: inout Path, at tip: CGPoint, _ size: CGFloat, from: CGVector, to: CGVector) {
        func point(_ back: CGFloat, _ on: CGFloat) -> CGPoint {
            CGPoint(x: tip.x + (from.dx * back + to.dx * on) * size, y: tip.y + (from.dy * back + to.dy * on) * size)
        }
        path.addCurve(to: point(0.631494, 0.074911), control1: point(1.088493, 0), control2: point(0.868407, 0))
        path.addCurve(to: point(0.074911, 0.631494), control1: point(0.372824, 0.169060), control2: point(0.169060, 0.372824))
        path.addCurve(to: point(0, Self.ease), control1: point(0, 0.868407), control2: point(0, 1.088493))
    }
}

/// Boopnook's own character: a pair of eyes that live under the notch.
struct RimEyes: View {
    enum Mood { case awake, happy, sleepy, surprised, wink }

    var gaze = CGPoint.zero
    var isBlinking = false
    var mood = Mood.awake
    var size: CGFloat = 10
    /// Worn, in this colour, while something plays.
    var headphones: Color?

    var body: some View {
        HStack(spacing: size * 0.7) {
            eye(mood == .wink ? .happy : mood)
            eye(mood == .wink ? .awake : mood)
        }
        .background { if mood == .happy || mood == .wink { cheeks } }
        .overlay { if let headphones { Headphones(colour: headphones, size: size) } }
        .overlay(alignment: .topTrailing) {
            if mood == .sleepy {
                Text("z").font(.system(size: size * 0.8, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7)).offset(x: size * 0.75, y: -size * 0.7)
            }
        }
        .modifier(Bop(isOn: headphones != nil, lift: 1.8, angle: 3))
        .animation(.spring(response: 0.22, dampingFraction: 0.65), value: gaze)
        .animation(.easeInOut(duration: 0.09), value: isBlinking)
        .animation(IslandMotion.pop, value: mood)
        .accessibilityHidden(true)
    }

    private var cheeks: some View {
        let blush = Color(red: 1, green: 0.42, blue: 0.6).opacity(0.8)
        return HStack {
            Ellipse().fill(blush).frame(width: size * 0.62, height: size * 0.34).blur(radius: 0.6)
            Spacer()
            Ellipse().fill(blush).frame(width: size * 0.62, height: size * 0.34).blur(radius: 0.6)
        }
        .padding(.horizontal, -size * 0.62)
        .offset(y: size * 0.42)
    }

    @ViewBuilder private func eye(_ mood: Mood) -> some View {
        switch mood {
        case .awake, .wink:
            ZStack {
                Capsule().fill(.white)
                ZStack(alignment: .topTrailing) {
                    Circle().fill(.black).frame(width: size * 0.66, height: size * 0.66)
                    Circle().fill(.white).frame(width: size * 0.24, height: size * 0.24)
                        .offset(x: -size * 0.07, y: size * 0.07)
                }
                .offset(x: gaze.x * size * 0.17, y: gaze.y * size * 0.26)
            }
            .frame(width: size, height: size * 1.3)
            .scaleEffect(y: isBlinking ? 0.1 : 1)
        case .surprised:
            ZStack {
                Circle().fill(.white)
                Circle().fill(.black).frame(width: size * 0.42, height: size * 0.42)
            }
            .frame(width: size * 1.28, height: size * 1.28)
        case .happy:
            Arc(up: true).stroke(.white, style: StrokeStyle(lineWidth: size * 0.26, lineCap: .round))
                .frame(width: size, height: size * 0.55)
        case .sleepy:
            Arc(up: false).stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: size * 0.22, lineCap: .round))
                .frame(width: size, height: size * 0.35)
        }
    }

    private struct Arc: Shape {
        let up: Bool
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: up ? rect.maxY : rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: up ? rect.maxY : rect.minY),
                              control: CGPoint(x: rect.midX, y: up ? rect.minY - rect.height : rect.maxY + rect.height))
            return path
        }
    }

    private struct Headphones: View {
        let colour: Color
        let size: CGFloat

        var body: some View {
            GeometryReader { geometry in
                let width = geometry.size.width + size * 1.1
                ZStack {
                    Band().stroke(colour, style: StrokeStyle(lineWidth: size * 0.2, lineCap: .round))
                        .frame(width: width, height: size * 1.05)
                        .offset(y: -size * 0.62)
                    ForEach([-1.0, 1.0], id: \.self) { side in
                        Capsule().fill(colour).frame(width: size * 0.42, height: size * 0.85)
                            .offset(x: side * width / 2, y: size * 0.1)
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }

        private struct Band: Shape {
            func path(in rect: CGRect) -> Path {
                var path = Path()
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.addCurve(to: CGPoint(x: rect.maxX, y: rect.maxY),
                              control1: CGPoint(x: rect.minX, y: rect.minY - rect.height * 0.25),
                              control2: CGPoint(x: rect.maxX, y: rect.minY - rect.height * 0.25))
                return path
            }
        }
    }
}

/// A little bop to the music, and nothing at all without it: an animator left
/// with one pose would hold the head at a tilt.
struct Bop: ViewModifier {
    let isOn: Bool
    let lift: CGFloat
    let angle: Double

    func body(content: Content) -> some View {
        if isOn {
            content.phaseAnimator([false, true]) { view, isUp in
                view.offset(y: isUp ? -lift : 0.4).rotationEffect(.degrees(isUp ? angle : -angle), anchor: .bottom)
            } animation: { _ in .easeInOut(duration: 0.34) }
        } else {
            content
        }
    }
}

/// Dancing bars run by Core Animation, so they cost the app nothing while music plays.
struct Equalizer: View {
    let isPlaying: Bool
    let colour: Color
    @Environment(\.islandIsStill) private var isStill

    var body: some View {
        Group {
            if isStill {
                HStack(spacing: 2.5) {
                    ForEach([8.0, 14, 10, 12], id: \.self) { height in
                        Capsule().fill(colour).frame(width: 2.5, height: isPlaying ? height : 3)
                    }
                }
            } else {
                Bars(isPlaying: isPlaying, color: NSColor(colour))
            }
        }
        .frame(width: 18, height: 16)
    }

    private struct Bars: NSViewRepresentable {
        let isPlaying: Bool
        let color: NSColor

        func makeNSView(context: Context) -> BarsView { BarsView() }
        func updateNSView(_ view: BarsView, context: Context) { view.set(isPlaying: isPlaying, color: color) }
    }

    final class BarsView: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        private var isPlaying = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for (index, bar) in bars.enumerated() {
                bar.cornerRadius = 1.25
                bar.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                bar.bounds = CGRect(x: 0, y: 0, width: 2.5, height: 3)
                bar.position = CGPoint(x: 2 + CGFloat(index) * 4.6, y: 8)
                layer?.addSublayer(bar)
            }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

        func set(isPlaying playing: Bool, color: NSColor) {
            bars.forEach { $0.backgroundColor = color.cgColor }
            guard playing != isPlaying else { return }
            isPlaying = playing
            for (index, bar) in bars.enumerated() {
                bar.removeAllAnimations()
                guard playing else { continue }
                let bounce = CAKeyframeAnimation(keyPath: "bounds.size.height")
                // Different lengths, so the bars never fall into step.
                bounce.values = [4, 14, 7, 11, 5, 15, 4]
                bounce.duration = [1.05, 0.83, 1.21, 0.94][index]
                bounce.timeOffset = Double(index) * 0.27
                bounce.repeatCount = .infinity
                bounce.calculationMode = .cubic
                bar.add(bounce, forKey: "bounce")
            }
        }
    }
}

private struct IslandIsStillKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True when drawing a single picture: nothing should be waiting to animate in.
    var islandIsStill: Bool {
        get { self[IslandIsStillKey.self] }
        set { self[IslandIsStillKey.self] = newValue }
    }
}

private struct Materialize: ViewModifier {
    let isHidden: Bool
    func body(content: Content) -> some View {
        content
            .opacity(isHidden ? 0 : 1)
            .blur(radius: isHidden ? 7 : 0)
            .scaleEffect(isHidden ? 0.9 : 1, anchor: .top)
            .offset(y: isHidden ? -5 : 0)
    }
}

extension AnyTransition {
    /// New content starts arriving while the old is still leaving, so the island
    /// is never empty in between.
    static var materialize: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: Materialize(isHidden: true), identity: Materialize(isHidden: false))
                .animation(IslandMotion.morph.delay(0.03)),
            removal: .opacity.animation(.easeOut(duration: 0.14)))
    }
}

/// Rows of a page arrive one after another.
private struct Rise: ViewModifier {
    let index: Int
    @State private var isShown = false
    @Environment(\.islandIsStill) private var isStill

    func body(content: Content) -> some View {
        content
            .opacity(isShown || isStill ? 1 : 0)
            .offset(y: isShown || isStill ? 0 : 9)
            .onAppear { withAnimation(IslandMotion.morph.delay(0.05 + Double(index) * 0.045)) { isShown = true } }
    }
}

extension View {
    func rise(_ index: Int) -> some View { modifier(Rise(index: index)) }
}

/// Buttons lift under the pointer and give when pressed.
struct SquishButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Squish(configuration: configuration) }

    private struct Squish: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .brightness(isHovered ? 0.08 : 0)
                .scaleEffect(configuration.isPressed ? 0.86 : isHovered ? 1.07 : 1)
                .animation(IslandMotion.pop, value: configuration.isPressed)
                .animation(IslandMotion.pop, value: isHovered)
                .onHover { isHovered = $0 }
        }
    }
}
