import Foundation
import RimCore

@MainActor
public final class FakeProbe: PermissionProbe {
    public var statuses: [Permission: PermissionStatus] = [:]
    public private(set) var requested: [Permission] = []
    public init() {}
    public func status(of permission: Permission) -> PermissionStatus { statuses[permission] ?? .denied }
    public func request(_ permission: Permission) { requested.append(permission) }
}

/// Time only moves when a test says so.
@MainActor
public final class ManualScheduler: Scheduling {
    private final class Job {
        var due: TimeInterval
        let interval: TimeInterval?
        let action: @MainActor () -> Void
        init(due: TimeInterval, interval: TimeInterval?, action: @escaping @MainActor () -> Void) {
            self.due = due
            self.interval = interval
            self.action = action
        }
    }
    private var jobs: [UUID: Job] = [:]
    public private(set) var time: TimeInterval = 0
    public init() {}

    public var activeCount: Int { jobs.count }

    public func repeating(every interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Lease {
        add(Job(due: time + interval, interval: interval, action: action))
    }

    public func after(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Lease {
        add(Job(due: time + delay, interval: nil, action: action))
    }

    private func add(_ job: Job) -> Lease {
        let key = UUID()
        jobs[key] = job
        return Lease { [weak self] in self?.jobs[key] = nil }
    }

    public func advance(by seconds: TimeInterval) {
        let end = time + seconds
        while let (key, job) = jobs.filter({ $0.value.due <= end }).min(by: { $0.value.due < $1.value.due }) {
            time = job.due
            if let interval = job.interval { job.due += interval } else { jobs[key] = nil }
            job.action()
        }
        time = end
    }
}

@MainActor
public final class FakeHotkeys: HotkeyBackend {
    public private(set) var active: [Chord: @MainActor () -> Void] = [:]
    public var refused: Set<Chord> = []
    public init() {}
    public func register(_ chord: Chord, handler: @escaping @MainActor () -> Void) -> Lease? {
        guard !refused.contains(chord) else { return nil }
        active[chord] = handler
        return Lease { [weak self] in self?.active[chord] = nil }
    }
    public func press(_ chord: Chord) { active[chord]?() }
}

public final class FakeTapBackend: EventTapBackend, @unchecked Sendable {
    public private(set) var installs: [(mask: UInt64, listenOnly: Bool)] = []
    public private(set) var removals = 0
    public private(set) var reenables = 0
    public var refuses = false
    private var onEvent: (@Sendable (TapEvent) -> TapDecision)?
    private var onDisabled: (@Sendable (TapDisableReason) -> Void)?
    public init() {}

    public var isLive: Bool { onEvent != nil }

    public func install(mask: UInt64, listenOnly: Bool,
                        onEvent: @escaping @Sendable (TapEvent) -> TapDecision,
                        onDisabled: @escaping @Sendable (TapDisableReason) -> Void) -> Bool {
        guard !refuses else { return false }
        installs.append((mask, listenOnly))
        self.onEvent = onEvent
        self.onDisabled = onDisabled
        return true
    }
    public func reenable() { reenables += 1 }
    public func remove() {
        removals += 1
        onEvent = nil
        onDisabled = nil
    }
    public func send(_ event: TapEvent) -> TapDecision { onEvent?(event) ?? .pass }
    public func disable(_ reason: TapDisableReason) { onDisabled?(reason) }
}

@MainActor
public final class MemoryEnablement: EnablementStore {
    public var enabled: Set<String> = []
    public init() {}
}

@MainActor
public struct Harness {
    public let probe = FakeProbe()
    public let hotkeys = FakeHotkeys()
    public let taps = FakeTapBackend()
    public let scheduler = ManualScheduler()
    public let enablement = MemoryEnablement()
    public let services: CoreServices
    public let registry: ModuleRegistry

    public init() {
        services = CoreServices(probe: probe, hotkeyBackend: hotkeys, tapBackend: taps, scheduler: scheduler)
        registry = ModuleRegistry(services: services, enablement: enablement)
    }
}
