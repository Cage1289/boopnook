import Foundation

/// One click that sets up several things at once, and undoes them together.
///
/// A scene only says what it wants. Each module decides how to respond, so a
/// scene never needs to know which modules exist.
public struct RimScene: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let symbol: String
    public let focusMinutes: Int?
    public let keepsAwake: Bool
    public let hidesContent: Bool

    public static let deepWork = RimScene(id: "deep-work", title: "Deep Work", symbol: "brain.head.profile",
                                          focusMinutes: 25, keepsAwake: true, hidesContent: false)
    public static let present = RimScene(id: "present", title: "Present", symbol: "play.rectangle",
                                         focusMinutes: nil, keepsAwake: true, hidesContent: true)
    public static let breather = RimScene(id: "breather", title: "Breather", symbol: "cup.and.saucer",
                                          focusMinutes: 5, keepsAwake: false, hidesContent: false)
    public static let all = [deepWork, present, breather]
}

public struct BatteryState: Equatable, Sendable {
    /// 0...1
    public var level: Double
    public var isCharging: Bool
    public var onPower: Bool
    public init(level: Double, isCharging: Bool, onPower: Bool) {
        self.level = min(1, max(0, level))
        self.isCharging = isCharging
        self.onPower = onPower
    }
}

public struct SceneChanged: RimEvent { public let scene: RimScene?; public init(_ scene: RimScene?) { self.scene = scene } }
public struct FocusFinished: RimEvent { public init() {} }
public struct BatteryChanged: RimEvent { public let battery: BatteryState?; public init(_ b: BatteryState?) { battery = b } }
public struct ClipPinToggled: RimEvent { public let id: UUID; public init(_ id: UUID) { self.id = id } }
public struct ClipRemoved: RimEvent { public let id: UUID; public init(_ id: UUID) { self.id = id } }
