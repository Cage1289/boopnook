import Foundation
import CoreGraphics

/// A display in AppKit coordinates: origin at the bottom-left of the primary
/// screen, y increasing upwards.
public struct ScreenInfo: Equatable, Sendable {
    public var uuid: String
    public var frame: CGRect
    public var visibleFrame: CGRect
    public var safeAreaTop: CGFloat
    public var auxiliaryLeft: CGRect?
    public var auxiliaryRight: CGRect?
    public var isPrimary: Bool

    public init(uuid: String, frame: CGRect, visibleFrame: CGRect, safeAreaTop: CGFloat = 0,
                auxiliaryLeft: CGRect? = nil, auxiliaryRight: CGRect? = nil, isPrimary: Bool = false) {
        self.uuid = uuid
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaTop = safeAreaTop
        self.auxiliaryLeft = auxiliaryLeft
        self.auxiliaryRight = auxiliaryRight
        self.isPrimary = isPrimary
    }
}

public struct IslandPlacement: Equatable, Sendable {
    public var hasNotch: Bool
    public var notchWidth: CGFloat
    public var barHeight: CGFloat
    public var windowFrame: CGRect
}

public enum IslandGeometry {
    public static let virtualNotchWidth: CGFloat = 185

    /// Chosen display if still attached, else a notched one, else the primary.
    public static func choose(from screens: [ScreenInfo], preferredUUID: String?) -> ScreenInfo? {
        screens.first { $0.uuid == preferredUUID }
            ?? screens.first { $0.safeAreaTop > 0 }
            ?? screens.first { $0.isPrimary }
            ?? screens.first
    }

    public static func place(on screen: ScreenInfo, canvas: CGSize) -> IslandPlacement {
        let hasNotch = screen.safeAreaTop > 0 && screen.auxiliaryLeft != nil && screen.auxiliaryRight != nil
        let centerX: CGFloat
        let notchWidth: CGFloat
        let barHeight: CGFloat
        if hasNotch, let left = screen.auxiliaryLeft, let right = screen.auxiliaryRight {
            notchWidth = max(120, right.minX - left.maxX)
            barHeight = screen.safeAreaTop
            centerX = (left.maxX + right.minX) / 2
        } else {
            notchWidth = virtualNotchWidth
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            barHeight = (20...44).contains(menuBar) ? menuBar : 24
            centerX = screen.frame.midX
        }
        let width = min(canvas.width, screen.frame.width)
        let height = min(canvas.height, screen.frame.height)
        let x = min(max((centerX - width / 2).rounded(), screen.frame.minX), screen.frame.maxX - width)
        return IslandPlacement(hasNotch: hasNotch, notchWidth: notchWidth, barHeight: barHeight,
                               windowFrame: CGRect(x: x, y: screen.frame.maxY - height, width: width, height: height))
    }
}

/// Accessibility and Quartz use a top-left origin on the primary screen.
public enum Coordinates {
    /// Converts in either direction; the flip is its own inverse.
    public static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

public enum SnapZone: String, CaseIterable, Sendable {
    case leftHalf, rightHalf, maximize, center
    case leftThird, middleThird, rightThird
    case topLeft, topRight, bottomLeft, bottomRight

    public var title: String {
        switch self {
        case .leftHalf: return "Left half"
        case .rightHalf: return "Right half"
        case .maximize: return "Fill"
        case .center: return "Centre"
        case .leftThird: return "Left third"
        case .middleThird: return "Middle third"
        case .rightThird: return "Right third"
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }

    /// Where the zone sits in a unit square with a bottom-left origin.
    public var unitRect: CGRect {
        switch self {
        case .leftHalf: return CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .maximize: return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .center: return CGRect(x: 0.15, y: 0.15, width: 0.7, height: 0.7)
        case .leftThird: return CGRect(x: 0, y: 0, width: 1.0 / 3, height: 1)
        case .middleThird: return CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)
        case .rightThird: return CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)
        case .topLeft: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .topRight: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .bottomLeft: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .bottomRight: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        }
    }
}

public enum SnapGeometry {
    /// Edges are rounded individually, so neighbouring zones meet exactly.
    public static func target(for zone: SnapZone, in visible: CGRect) -> CGRect {
        let unit = zone.unitRect
        let left = (visible.minX + unit.minX * visible.width).rounded()
        let right = (visible.minX + unit.maxX * visible.width).rounded()
        let bottom = (visible.minY + unit.minY * visible.height).rounded()
        let top = (visible.minY + unit.maxY * visible.height).rounded()
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    /// The screen showing most of the window (both rects in AppKit coordinates).
    public static func screen(for window: CGRect, in screens: [ScreenInfo]) -> ScreenInfo? {
        func overlap(_ screen: ScreenInfo) -> CGFloat {
            let shared = screen.frame.intersection(window)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        let best = screens.max { overlap($0) < overlap($1) }
        if let best, overlap(best) > 0 { return best }
        return screens.first { $0.isPrimary } ?? screens.first
    }

    /// Edge zone for a pointer position, or nil. An edge shared with another
    /// display is not an edge: the pointer is only passing through.
    public static func zone(at point: CGPoint, screens: [ScreenInfo], margin: CGFloat = 4) -> (ScreenInfo, SnapZone)? {
        func contains(_ p: CGPoint) -> ScreenInfo? {
            // Flipped from a top-left origin, a display owns its maxY row, not its minY.
            screens.first { p.x >= $0.frame.minX && p.x < $0.frame.maxX && p.y > $0.frame.minY && p.y <= $0.frame.maxY }
        }
        guard let screen = contains(point) else { return nil }
        let others = screens.filter { $0.uuid != screen.uuid }
        func isOuter(_ probe: CGPoint) -> Bool { !others.contains { $0.frame.contains(probe) } }
        if point.y >= screen.frame.maxY - margin, isOuter(CGPoint(x: point.x, y: screen.frame.maxY + 1)) {
            return (screen, .maximize)
        }
        if point.x <= screen.frame.minX + margin, isOuter(CGPoint(x: screen.frame.minX - 1, y: point.y)) {
            return (screen, .leftHalf)
        }
        if point.x >= screen.frame.maxX - margin, isOuter(CGPoint(x: screen.frame.maxX + 1, y: point.y)) {
            return (screen, .rightHalf)
        }
        return nil
    }
}
