import Foundation
import RimCore

/// A small kindness to yourself.
public enum Nudge: String, CaseIterable, Sendable {
    case stretch, water, eyes

    public var title: String {
        switch self {
        case .stretch: return "Stretch"
        case .water: return "Drink water"
        case .eyes: return "Rest your eyes"
        }
    }
    /// Minutes between reminders; 0 is off. Only the stretch is on to begin with.
    public var usual: Int { self == .stretch ? 50 : 0 }
    public var choices: [Int] {
        switch self {
        case .stretch: return [0, 25, 50, 90]
        case .water: return [0, 30, 60, 90]
        case .eyes: return [0, 20, 40, 60]
        }
    }
    /// Getting up from the desk has already done it.
    var isMetByRest: Bool { self != .water }
}

public struct NudgeDue: RimEvent {
    public let nudge: Nudge
    /// Minutes since the last one.
    public let after: Int
    public init(_ nudge: Nudge, after: Int) {
        self.nudge = nudge
        self.after = after
    }
}

/// Counts time actually spent at the Mac and speaks up now and then. The pet
/// says it when it is out; otherwise the island does.
public final class Reminders: RimModule {
    public static let id = ModuleID("reminders")
    public static let title = "Gentle Reminders"
    public static let estimatedIdleCost = IdleCost(wakeupsPerSecond: 0.04)
    static let tick: TimeInterval = 30
    /// Away this long counts as having had the break.
    static let restedAfter: TimeInterval = 300
    /// Never two in a row.
    static let gap: TimeInterval = 180

    private let context: ModuleContext
    private let idleSeconds: () -> TimeInterval
    private let every: (Nudge) -> Int
    private let isBusy: () -> Bool
    private var spent: [Nudge: TimeInterval] = [:]
    private var sinceLast: TimeInterval = .infinity

    public init(context: ModuleContext, idleSeconds: @escaping () -> TimeInterval,
                every: @escaping (Nudge) -> Int = { $0.usual }, isBusy: @escaping () -> Bool = { false }) {
        self.context = context
        self.idleSeconds = idleSeconds
        self.every = every
        self.isBusy = isBusy
    }

    public func start() throws {
        _ = context.every(Self.tick) { [weak self] in self?.update() }
    }

    public func stop() { spent = [:] }

    private func update() {
        if idleSeconds() >= Self.restedAfter {
            for nudge in Nudge.allCases where nudge.isMetByRest { spent[nudge] = 0 }
            return
        }
        sinceLast += Self.tick
        for nudge in Nudge.allCases { spent[nudge, default: 0] += Self.tick }
        // A focus session, a call or a shared screen is not the moment. It keeps.
        guard sinceLast >= Self.gap, !context.store.isScreenShared, !isBusy(),
              !context.store.activities.contains(where: { $0.id == FocusTimer.activityID }) else { return }
        guard let due = Nudge.allCases.first(where: {
            let minutes = every($0)
            return minutes > 0 && spent[$0, default: 0] >= Double(minutes) * 60
        }) else { return }
        spent[due] = 0
        sinceLast = 0
        if !context.store.isPetOut {
            context.bus.publish(HUDRequested(HUDState(kind: .message, text: Self.line(due))))
        }
        context.bus.publish(NudgeDue(due, after: every(due)))
    }

    static func line(_ nudge: Nudge) -> String {
        switch nudge {
        case .stretch: return "Time for a stretch"
        case .water: return "Have a sip of water"
        case .eyes: return "Look far away for 20 seconds"
        }
    }
}
