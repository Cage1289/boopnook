// The pet that lives at the notch. All drawn here.
import SwiftUI
import RimModules

/// Whoever lives at the notch: the eyes on their own, or a pet. Click a pet and
/// it is pleased about it.
struct Mascot: View {
    let pet: PetKind
    var mood = RimEyes.Mood.awake
    var gaze = CGPoint.zero
    var isBlinking = false
    /// The width of the head, or of one eye.
    var size: CGFloat = 24
    var headphones: Color?
    var isPettable = false

    @State private var pets = 0
    @State private var isPetted = false

    var body: some View {
        if pet == .eyes {
            RimEyes(gaze: gaze, isBlinking: isBlinking, mood: mood, size: size, headphones: headphones)
        } else {
            let face = PetPortrait(pet: pet, mood: isPetted ? .happy : mood, gaze: gaze, isBlinking: isBlinking,
                                   size: size, headphones: headphones)
            if isPettable {
                face
                    .overlay(alignment: .top) { hearts }
                    .contentShape(Rectangle())
                    .onTapGesture { pets += 1 }
                    .task(id: pets) {
                        guard pets > 0 else { return }
                        isPetted = true
                        try? await Task.sleep(for: .seconds(1.4))
                        isPetted = false
                    }
                    .accessibilityLabel("Stroke \(pet.name)")
            } else {
                face.accessibilityHidden(true)
            }
        }
    }

    private var hearts: some View { Hearts(size: size, trigger: pets) }
}

/// Three hearts that float up each time `trigger` changes.
struct Hearts: View {
    let size: CGFloat
    let trigger: Int

    var body: some View {
        HStack(spacing: size * 0.18) {
            ForEach(0..<3, id: \.self) { index in
                Image(systemName: "heart.fill")
                    .font(.system(size: size * (index == 1 ? 0.34 : 0.24)))
                    .foregroundStyle(Color(red: 1, green: 0.4, blue: 0.58))
                    .offset(y: index == 1 ? -size * 0.14 : 0)
            }
        }
        .phaseAnimator([0, 1, 2], trigger: trigger) { content, phase in
            content.opacity(phase == 1 ? 1 : 0).offset(y: phase == 0 ? 0 : phase == 1 ? -size * 0.2 : -size * 0.6)
        } animation: { phase in
            phase == 0 ? .linear(duration: 0.01) : .easeOut(duration: 0.55)
        }
        .allowsHitTesting(false)
    }
}

/// A head at the notch, with its headphones, doze and bop.
private struct PetPortrait: View {
    let pet: PetKind
    let mood: RimEyes.Mood
    let gaze: CGPoint
    let isBlinking: Bool
    let size: CGFloat
    let headphones: Color?

    var body: some View {
        PetHead(pet: pet, mood: mood, gaze: gaze, isBlinking: isBlinking, size: size)
            .overlay { if let headphones { PetHeadphones(colour: headphones, size: size) } }
            .overlay(alignment: .topTrailing) {
                if mood == .sleepy {
                    Text("z").font(.system(size: size * 0.38, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75)).offset(x: size * 0.16, y: size * 0.02)
                }
            }
            .modifier(Bop(isOn: headphones != nil, lift: 1.5, angle: 4))
            .animation(IslandMotion.pop, value: mood)
            .animation(.spring(response: 0.22, dampingFraction: 0.65), value: gaze)
            .animation(.easeInOut(duration: 0.09), value: isBlinking)
    }
}

/// The whole pet, alive, standing in the panel. Click it and it does something.
struct PetStand: View {
    let pet: PetKind
    @Environment(\.petDress) private var dress
    @Environment(\.islandIsStill) private var isStill

    var body: some View {
        if isStill {
            Mascot(pet: pet, mood: .happy, size: 50).padding(.bottom, 14)
        } else {
            Live(pet: pet, dress: dress).frame(width: PetRig.canvas.width, height: PetRig.canvas.height)
        }
    }

    private struct Live: NSViewRepresentable {
        let pet: PetKind
        let dress: PetDress
        func makeNSView(context: Context) -> StandView { StandView(pet: pet, dress: dress) }
        func updateNSView(_ view: StandView, context: Context) {
            view.rig.dress = dress
            view.become(pet)
        }
    }

    final class StandView: NSView {
        let rig: PetRig
        private var fidgets: Timer?
        private var rest: Timer?
        private var last = PetPose.sit

        init(pet: PetKind, dress: PetDress) {
            rig = PetRig(pet: pet)
            rig.dress = dress
            super.init(frame: NSRect(origin: .zero, size: PetRig.canvas))
            addSubview(rig)
        }

        required init?(coder: NSCoder) { nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

        func become(_ pet: PetKind) {
            guard pet != rig.pet else { return }
            rig.become(pet)
            act(.wave)
        }

        override func mouseDown(with event: NSEvent) {
            rig.pat()
            // Something else each time, its own trick more often than the rest.
            let all: [PetPose] = [.special, .wave, .dance, .roll, .groom, .stretch, .spin, .sing, .sip, .cuddle, .brush, .bathe, .special]
            act(all.filter { $0 != last }.randomElement() ?? .wave)
        }

        private func act(_ pose: PetPose) {
            last = pose
            rig.show(.sit, facing: 1)
            rig.show(pose, facing: 1)
            rest?.invalidate()
            rest = Timer.scheduledTimer(withTimeInterval: min(pose.seconds ?? 1, 4.8), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.rig.show(.sit, facing: 1) }
            }
        }

        /// Alive only while it is on show.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            fidgets?.invalidate()
            rest?.invalidate()
            guard window != nil else { return }
            fidgets = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.rig.fidget() }
            }
        }
    }
}
