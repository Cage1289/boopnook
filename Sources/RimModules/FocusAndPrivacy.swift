import Foundation
import RimCore

public final class FocusTimer: RimModule {
    public static let id = ModuleID("focus-timer")
    public static let title = "Focus Timer"
    public static let estimatedIdleCost = IdleCost.none
    public static let activityID = "focus"

    private let context: ModuleContext
    private let now: @MainActor () -> Date
    private var tick: Lease?
    private var startedByScene = false
    private var total: TimeInterval = 0
    private var deadline = Date.distantPast

    public init(context: ModuleContext, now: @escaping @MainActor () -> Date = { Date() }) {
        self.context = context
        self.now = now
    }

    public var isRunning: Bool { tick != nil }

    public func start() throws {
        context.subscribe(SceneChanged.self) { [weak self] event in
            guard let self else { return }
            if let minutes = event.scene?.focusMinutes {
                begin(minutes: minutes)
                startedByScene = true
            } else if startedByScene {
                end()
            }
        }
    }

    public func stop() { end() }

    public func begin(minutes: Int) {
        end()
        startedByScene = false
        total = TimeInterval(max(1, minutes) * 60)
        deadline = now().addingTimeInterval(total)
        // A timer exists only while a session is running.
        tick = context.every(1) { [weak self] in self?.update() }
        update()
    }

    public func end() {
        guard let tick else { return }
        tick.cancel()
        self.tick = nil
        context.bus.publish(ActivityEnded(Self.activityID))
    }

    /// Measured against the clock, so time spent asleep still counts.
    public func update() {
        guard tick != nil else { return }
        let remaining = deadline.timeIntervalSince(now())
        guard remaining > 0 else {
            end()
            context.bus.publish(HUDRequested(HUDState(kind: .message, text: "Focus session done")))
            context.bus.publish(FocusFinished())
            return
        }
        let seconds = Int(remaining.rounded(.up))
        context.bus.publish(ActivityUpdated(LiveActivity(
            id: Self.activityID, title: String(format: "Focus %d:%02d", seconds / 60, seconds % 60),
            progress: 1 - remaining / total)))
    }
}

@MainActor
public protocol ScreenShareDetecting: AnyObject {
    func isScreenShared() -> Bool
    /// Calls back when the answer may have changed.
    func observe(_ handler: @escaping @MainActor () -> Void) -> Lease
}

public final class ScreenShareGuard: RimModule {
    public static let id = ModuleID("screen-share-guard")
    public static let title = "Hide While Sharing"
    public static let estimatedIdleCost = IdleCost.none
    public static let privacyChord = Chord(Chord.p, [.control, .option, .command])

    private let context: ModuleContext
    private let detector: ScreenShareDetecting
    private var manual = false
    private var published = false

    public init(context: ModuleContext, detector: ScreenShareDetecting) {
        self.context = context
        self.detector = detector
    }

    public func start() throws {
        context.scope.hold(detector.observe { [weak self] in self?.evaluate() })
        context.subscribe(SceneChanged.self) { [weak self] _ in self?.evaluate() }
        context.bind(Self.privacyChord, action: "Toggle privacy") { [weak self] in self?.toggle() }
        evaluate()
    }

    public func stop() {
        if published { context.bus.publish(PrivacyChanged(false)) }
        published = false
        manual = false
    }

    public func toggle() {
        manual.toggle()
        evaluate()
    }

    public func evaluate() {
        let shared = manual || context.store.activeScene?.hidesContent == true || detector.isScreenShared()
        guard shared != published else { return }
        published = shared
        context.bus.publish(PrivacyChanged(shared))
    }
}
