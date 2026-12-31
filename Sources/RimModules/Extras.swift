import Foundation
import RimCore

public final class SceneController: RimModule {
    public static let id = ModuleID("scenes")
    public static let title = "Scenes"
    public static let estimatedIdleCost = IdleCost.none

    private let context: ModuleContext

    public init(context: ModuleContext) { self.context = context }

    public func start() throws {
        context.subscribe(FocusFinished.self) { [weak self] _ in
            guard let self, context.store.activeScene?.focusMinutes != nil else { return }
            end()
        }
    }

    public func stop() { end() }

    /// Choosing the active scene again ends it.
    public func toggle(_ scene: RimScene) {
        context.bus.publish(SceneChanged(context.store.activeScene == scene ? nil : scene))
    }

    public func end() {
        guard context.store.activeScene != nil else { return }
        context.bus.publish(SceneChanged(nil))
    }
}

@MainActor
public protocol PowerAssertions: AnyObject {
    /// Holds the display awake until the lease is cancelled. Nil if refused.
    func keepDisplayAwake(reason: String) -> Lease?
}

public final class KeepAwake: RimModule {
    public static let id = ModuleID("keep-awake")
    public static let title = "Keep Awake"
    public static let estimatedIdleCost = IdleCost.none
    public static let exclusiveResources: Set<ExclusiveResource> = [.powerAssertions]

    private let context: ModuleContext
    private let power: PowerAssertions
    private var held: Lease?
    private var manual = false

    public init(context: ModuleContext, power: PowerAssertions) {
        self.context = context
        self.power = power
    }

    public var isHolding: Bool { held != nil }

    public func start() throws {
        context.subscribe(SceneChanged.self) { [weak self] _ in self?.update() }
        update()
    }

    public func stop() {
        manual = false
        held?.cancel()
        held = nil
    }

    public func toggle() {
        manual.toggle()
        update()
    }

    private func update() {
        let wanted = manual || context.store.activeScene?.keepsAwake == true
        if wanted, held == nil {
            held = power.keepDisplayAwake(reason: "Boopnook is keeping the display awake")
            if let held { context.scope.hold(held) }
        } else if !wanted {
            held?.cancel()
            held = nil
        }
    }
}

@MainActor
public protocol PowerSource: AnyObject {
    /// Nil on a Mac with no battery.
    func battery() -> BatteryState?
    func observe(_ handler: @escaping @MainActor () -> Void) -> Lease
}

public final class PowerStatus: RimModule {
    public static let id = ModuleID("power")
    public static let title = "Battery Alerts"
    public static let estimatedIdleCost = IdleCost.none
    static let lowLevel = 0.2

    private let context: ModuleContext
    private let source: PowerSource
    private var last: BatteryState?
    private var warned = false

    public init(context: ModuleContext, source: PowerSource) {
        self.context = context
        self.source = source
    }

    public func start() throws {
        context.scope.hold(source.observe { [weak self] in self?.update() })
        update()
    }

    public func stop() { context.bus.publish(BatteryChanged(nil)) }

    private func update() {
        let now = source.battery()
        defer { last = now }
        context.bus.publish(BatteryChanged(now))
        guard let now else { return }
        let percent = Int((now.level * 100).rounded())
        // Nothing is announced for the state found at launch.
        if let last, last.onPower != now.onPower {
            say(now.onPower ? "Charging \(percent)%" : "On battery \(percent)%", level: now.level)
        }
        if now.onPower {
            warned = false
        } else if now.level <= Self.lowLevel, !warned {
            warned = true
            say("Battery low \(percent)%", level: now.level)
        }
    }

    private func say(_ text: String, level: Double) {
        context.bus.publish(HUDRequested(HUDState(kind: .charging, level: level, text: text)))
    }
}

/// Files parked for later. Only references are held; nothing is moved or copied.
public final class FileShelf: RimModule {
    public static let id = ModuleID("shelf")
    public static let title = "File Shelf"
    public static let estimatedIdleCost = IdleCost.none

    private let context: ModuleContext

    public init(context: ModuleContext) { self.context = context }

    public func start() throws {}

    public func stop() { clear() }

    public func add(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        context.bus.publish(ShelfAdded(files.map { ShelfItem(url: $0) }))
        let text = files.count == 1 ? "Shelved \(files[0].lastPathComponent)" : "Shelved \(files.count) files"
        context.bus.publish(HUDRequested(HUDState(kind: .message, text: text)))
    }

    public func remove(_ id: UUID) { context.bus.publish(ShelfRemoved([id])) }

    public func clear() { context.bus.publish(ShelfRemoved(Set(context.store.shelf.map(\.id)))) }
}
