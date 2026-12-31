import Foundation
import RimCore

@MainActor
public protocol BrightnessSource: AnyObject {
    /// Reports 0...1 whenever it changes, for whatever reason.
    func observeBrightness(_ handler: @escaping @MainActor (Double) -> Void) -> Lease
}

/// Tells a brightness key from the room getting darker. A key moves the level
/// a visible step at once; the light sensor creeps.
public struct BrightnessSense: Sendable {
    static let step = 0.03
    static let window: TimeInterval = 0.5
    static let follow: TimeInterval = 1.2

    private var samples: [(at: TimeInterval, level: Double)] = []
    private var until: TimeInterval = -.infinity

    public init() {}

    /// Whether this change is one the user made.
    public mutating func isKey(_ level: Double, at time: TimeInterval) -> Bool {
        // Where the level stood when the window began.
        if let start = samples.lastIndex(where: { $0.at <= time - Self.window }) { samples.removeFirst(start) }
        samples.append((time, level))
        if let from = samples.first, abs(level - from.level) >= Self.step { until = time + Self.follow }
        return time <= until
    }
}
