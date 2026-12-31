// The head seen at the notch, built from the parts in PetFeatures.swift. The whole body that goes out
// walking is in PetRig.swift.
import SwiftUI
import RimModules

/// The head. Its frame is 1.2 by 1.1 times `size`, the width of the face.
struct PetHead: View {
    let pet: PetKind
    let mood: RimEyes.Mood
    let gaze: CGPoint
    let isBlinking: Bool
    let size: CGFloat

    @Environment(\.petDress) private var dress

    private var coat: PetCoat { PetCoat(pet) }
    private var scale: CGFloat { size / 46 }

    var body: some View {
        let worn = PetFeatures.outfit(dress)
        ZStack {
            ears(inFront: false)
            pieces(worn.behind)
            Cheeks().fill(coat.fur).overlay(Cheeks().stroke(coat.shade.opacity(0.9), lineWidth: max(0.5, scale * 0.9)))
                .overlay(shading)
                .frame(width: size * 1.04, height: size * 0.82).offset(y: size * 0.1)
            pieces(PetFeatures.marks(pet))
            ears(inFront: true)
            face.offset(y: size * 0.1)
            pieces(worn.front)
        }
        .frame(width: size * 1.2, height: size * 1.1)
    }

    /// The painted shade along the chin, as on the pet out on the screen.
    private var shading: some View {
        Cheeks().subtracting(Cheeks().offset(y: -size * 0.14)).fill(coat.shade.opacity(0.5))
    }

    private func pieces(_ all: [Piece]) -> some View {
        ZStack {
            ForEach(all.indices, id: \.self) { PieceView(piece: all[$0], scale: scale) }
        }
    }

    private func ears(inFront: Bool) -> some View {
        let all = PetFeatures.ears(pet).filter { $0.isInFront == inFront }
        return ZStack {
            ForEach(all.indices, id: \.self) { index in
                let ear = all[index]
                pieces(ear.pieces)
                    .rotationEffect(.radians(ear.tilt + PetFeatures.lean(pet, ear.side, mood)),
                                    anchor: UnitPoint(x: ear.root.x / PetFeatures.box.width,
                                                      y: ear.root.y / PetFeatures.box.height))
            }
        }
    }

    private var face: some View {
        ZStack {
            HStack(spacing: size * 0.26) { eye; eye }.offset(y: -size * 0.03)
            HStack(spacing: size * 0.47) {
                Ellipse().fill(PetCoat.pink).frame(width: size * 0.18, height: size * 0.11)
                Ellipse().fill(PetCoat.pink).frame(width: size * 0.18, height: size * 0.11)
            }
            .opacity(mood == .happy ? 0.95 : 0.6)
            .offset(y: size * 0.13)
            if let nose = coat.nose {
                let isBig = pet == .dog || pet == .panda
                Ellipse().fill(nose)
                    .frame(width: size * (isBig ? 0.13 : 0.1), height: size * (isBig ? 0.095 : 0.07))
                    .offset(y: size * 0.11)
            }
            if mood == .happy || mood == .surprised {
                Ellipse().fill(PetCoat.pink)
                    .frame(width: size * 0.12, height: size * (mood == .surprised ? 0.14 : 0.11))
                    .offset(y: size * 0.24)
            }
            Mouth().stroke(PetCoat.ink.opacity(0.8),
                           style: StrokeStyle(lineWidth: max(0.8, size * 0.032), lineCap: .round))
                .frame(width: size * 0.19, height: size * 0.06)
                .offset(y: size * 0.18)
            if PetFeatures.hasWhiskers(pet), size >= 23 { whiskers }
        }
    }

    private var whiskers: some View {
        ForEach([-1.0, 1.0], id: \.self) { side in
            VStack(spacing: size * 0.07) {
                Capsule().fill(.white.opacity(0.85)).frame(width: size * 0.2, height: max(0.6, size * 0.022))
                    .rotationEffect(.degrees(side * -9))
                Capsule().fill(.white.opacity(0.85)).frame(width: size * 0.2, height: max(0.6, size * 0.022))
                    .rotationEffect(.degrees(side * 9))
            }
            .offset(x: side * size * 0.52, y: size * 0.13)
        }
    }

    @ViewBuilder private var eye: some View {
        let width = size * 0.15
        switch mood {
        case .awake, .wink, .surprised:
            let grow: CGFloat = mood == .surprised ? 1.2 : 1
            ZStack {
                Ellipse().fill(PetCoat.ink)
                Circle().fill(.white).frame(width: width * 0.46, height: width * 0.46)
                    .offset(x: width * 0.17, y: -width * 0.27)
                Circle().fill(.white.opacity(0.85)).frame(width: width * 0.22, height: width * 0.22)
                    .offset(x: -width * 0.18, y: width * 0.3)
            }
            .frame(width: width * grow, height: width * 1.3 * grow)
            .scaleEffect(y: isBlinking ? 0.12 : 1)
            .offset(x: gaze.x * size * 0.035, y: gaze.y * size * 0.03)
        case .happy:
            Curve(up: true).stroke(coat.lid, style: StrokeStyle(lineWidth: size * 0.052, lineCap: .round))
                .frame(width: width * 1.15, height: width * 0.55)
        case .sleepy:
            Curve(up: false).stroke(coat.lid, style: StrokeStyle(lineWidth: size * 0.045, lineCap: .round))
                .frame(width: width * 1.1, height: width * 0.32)
        }
    }

    /// Narrow at the top, wide at the cheeks.
    struct Cheeks: Shape {
        func path(in rect: CGRect) -> Path {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
            }
            var path = Path()
            path.move(to: at(0.5, 0))
            path.addCurve(to: at(1, 0.63), control1: at(0.83, 0), control2: at(0.98, 0.28))
            path.addCurve(to: at(0.5, 1), control1: at(1.02, 0.95), control2: at(0.76, 1))
            path.addCurve(to: at(0, 0.63), control1: at(0.24, 1), control2: at(-0.02, 0.95))
            path.addCurve(to: at(0.5, 0), control1: at(0.02, 0.28), control2: at(0.17, 0))
            path.closeSubpath()
            return path
        }
    }

    struct Ear: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY),
                              control: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.12))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY),
                              control: CGPoint(x: rect.maxX - rect.width * 0.08, y: rect.minY + rect.height * 0.12))
            path.closeSubpath()
            return path
        }
    }

    struct Curve: Shape {
        let up: Bool
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: up ? rect.maxY : rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: up ? rect.maxY : rect.minY),
                              control: CGPoint(x: rect.midX, y: up ? rect.minY - rect.height : rect.maxY + rect.height))
            return path
        }
    }

    /// The little "w" under the nose.
    private struct Mouth: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY),
                              control: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.maxY + rect.height))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                              control: CGPoint(x: rect.maxX - rect.width * 0.25, y: rect.maxY + rect.height))
            return path
        }
    }
}

struct PetHeadphones: View {
    let colour: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().trim(from: 0.55, to: 0.95)
                .stroke(colour, style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round))
                .frame(width: size * 1.14, height: size * 1.14)
                .offset(y: size * 0.04)
            ForEach([-1.0, 1.0], id: \.self) { side in
                Capsule().fill(colour).frame(width: size * 0.2, height: size * 0.4)
                    .offset(x: side * size * 0.54, y: size * 0.1)
            }
        }
    }
}
