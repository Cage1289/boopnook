import Foundation

/// A handle on something that must be given back: a listener, timer, hotkey or tap.
@MainActor
public final class Lease {
    private var action: (@MainActor () -> Void)?

    public init(_ action: @escaping @MainActor () -> Void) { self.action = action }

    public var isCancelled: Bool { action == nil }

    public func cancel() {
        let action = self.action
        self.action = nil
        action?()
    }
}

/// Everything one running module holds. Torn down after `stop()`, so a module
/// that forgets to remove a listener still cannot leak it.
@MainActor
public final class ModuleScope {
    private var leases: [Lease] = []
    public private(set) var isTornDown = false

    public init() {}

    public var count: Int { leases.count }

    public func hold(_ lease: Lease) {
        // A lease taken after teardown (a late async callback) is returned at once.
        guard !isTornDown else { lease.cancel(); return }
        // Rescheduled timers would otherwise pile up for as long as the module runs.
        leases.removeAll { $0.isCancelled }
        leases.append(lease)
    }

    public func tearDown() {
        isTornDown = true
        let held = leases
        leases.removeAll()
        for lease in held.reversed() { lease.cancel() }
    }
}

/// Time-based work, injectable so tests never sleep.
@MainActor
public protocol Scheduling: AnyObject {
    func repeating(every interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Lease
    func after(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Lease
}
