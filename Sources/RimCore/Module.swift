import Foundation

public struct ModuleID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }
}

/// A thing only one module may own at a time.
public enum ExclusiveResource: String, Hashable, Sendable {
    case pasteboard, islandSurface, windowControl, perAppAudio, powerAssertions
}

/// A declared estimate of what a module costs while enabled and idle.
/// These are design budgets, not measurements.
public struct IdleCost: Equatable, Sendable, CustomStringConvertible {
    public var wakeupsPerSecond: Double
    public var helperProcesses: Int
    public var usesEventTap: Bool

    public init(wakeupsPerSecond: Double = 0, helperProcesses: Int = 0, usesEventTap: Bool = false) {
        self.wakeupsPerSecond = wakeupsPerSecond
        self.helperProcesses = helperProcesses
        self.usesEventTap = usesEventTap
    }

    public static let none = IdleCost()

    public var description: String {
        var parts = [String(format: "%.1f wakeups/s", wakeupsPerSecond)]
        if usesEventTap { parts.append("event tap") }
        if helperProcesses > 0 { parts.append("\(helperProcesses) helper") }
        return parts.joined(separator: ", ")
    }
}

/// The plugin contract. Identity, permissions and cost are static so the
/// registry can reason about a module without ever creating it.
@MainActor
public protocol RimModule: AnyObject {
    static var id: ModuleID { get }
    static var title: String { get }
    static var requiredPermissions: Set<Permission> { get }
    static var estimatedIdleCost: IdleCost { get }
    static var exclusiveResources: Set<ExclusiveResource> { get }

    /// Acquire resources through the context so they are released with the module.
    func start() throws
    /// Release anything not held by the context. Must be safe to call once after `start`,
    /// including after `start` threw part of the way through.
    func stop()
}

public extension RimModule {
    static var exclusiveResources: Set<ExclusiveResource> { [] }
    static var requiredPermissions: Set<Permission> { [] }
}
