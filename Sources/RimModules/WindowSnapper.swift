import Foundation
import CoreGraphics
import RimCore

/// The focused window, in Accessibility coordinates (top-left origin).
@MainActor
public protocol WindowControlling: AnyObject {
    func focusedWindowFrame() -> CGRect?
    func setFocusedWindowFrame(_ frame: CGRect) -> Bool
}

@MainActor
public protocol ScreenProviding: AnyObject {
    func screens() -> [ScreenInfo]
}

public final class WindowSnapper: RimModule {
    public static let id = ModuleID("window-snapper")
    public static let title = "Window Snapper"
    public static let requiredPermissions: Set<Permission> = [.accessibility]
    public static let estimatedIdleCost = IdleCost(usesEventTap: true)
    public static let exclusiveResources: Set<ExclusiveResource> = [.windowControl]

    public static let chords: [(SnapZone, Chord)] = [
        (.leftHalf, Chord(Chord.leftArrow, [.control, .option])),
        (.rightHalf, Chord(Chord.rightArrow, [.control, .option])),
        (.maximize, Chord(Chord.returnKey, [.control, .option])),
        (.center, Chord(Chord.c, [.control, .option])),
    ]
    public static let restoreChord = Chord(Chord.downArrow, [.control, .option])

    // CGEventType raw values.
    private static let mouseUp: UInt32 = 2, mouseDragged: UInt32 = 6

    private let context: ModuleContext
    private let windows: WindowControlling
    private let displays: ScreenProviding
    private var dragStart: CGRect?
    private var dragging = false
    /// Where the window was before Boopnook moved it, and where Boopnook put it.
    private var previous: CGRect?
    private var placed: CGRect?

    public var canRestore: Bool { previous != nil }

    public init(context: ModuleContext, windows: WindowControlling, displays: ScreenProviding) {
        self.context = context
        self.windows = windows
        self.displays = displays
    }

    public func start() throws {
        for (zone, chord) in Self.chords {
            context.bind(chord, action: "Snap \(zone.rawValue)") { [weak self] in self?.snap(zone) }
        }
        context.bind(Self.restoreChord, action: "Restore window") { [weak self] in self?.restore() }
        // Listen only. The handler hops to the main actor and never delays input.
        context.tap(mask: EventTapHub.mask(Self.mouseUp, Self.mouseDragged)) { [weak self] event in
            // The main queue keeps drag and release in order.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.mouse(event) } }
            return .pass
        }
    }

    public func stop() {
        dragStart = nil
        dragging = false
        previous = nil
        placed = nil
    }

    @discardableResult
    public func restore() -> Bool {
        guard let previous, windows.setFocusedWindowFrame(previous) else { return false }
        self.previous = nil
        placed = nil
        return true
    }

    private func primaryHeight(_ screens: [ScreenInfo]) -> CGFloat? {
        (screens.first { $0.isPrimary } ?? screens.first)?.frame.height
    }

    @discardableResult
    public func snap(_ zone: SnapZone, on destination: ScreenInfo? = nil) -> Bool {
        let screens = displays.screens()
        guard let height = primaryHeight(screens), let frame = windows.focusedWindowFrame() else { return false }
        let appKit = Coordinates.flip(frame, primaryHeight: height)
        guard let screen = destination ?? SnapGeometry.screen(for: appKit, in: screens) else { return false }
        let target = Coordinates.flip(SnapGeometry.target(for: zone, in: screen.visibleFrame), primaryHeight: height)
        guard windows.setFocusedWindowFrame(target) else { return false }
        // Snapping twice in a row should still restore to the original place.
        if frame != placed { previous = frame }
        placed = target
        return true
    }

    /// Snaps only when a window actually moved during the drag, so dragging a
    /// file or a selection to the screen edge does nothing.
    public func mouse(_ event: TapEvent) {
        if event.type == Self.mouseDragged {
            if !dragging {
                dragging = true
                dragStart = windows.focusedWindowFrame()
            }
            return
        }
        defer { dragging = false; dragStart = nil }
        guard dragging, let start = dragStart, let end = windows.focusedWindowFrame(),
              start.origin != end.origin, start.size == end.size else { return }
        let screens = displays.screens()
        guard let height = primaryHeight(screens) else { return }
        let pointer = CGPoint(x: event.x, y: Double(height) - event.y)
        if let (screen, zone) = SnapGeometry.zone(at: pointer, screens: screens) {
            snap(zone, on: screen)
        }
    }
}
