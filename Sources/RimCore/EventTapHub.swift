import Foundation

public struct TapEvent: Sendable {
    /// `CGEventType` raw value.
    public let type: UInt32
    public let x: Double
    public let y: Double
    public init(type: UInt32, x: Double = 0, y: Double = 0) {
        self.type = type
        self.x = x
        self.y = y
    }
}

public enum TapDecision: Sendable { case pass, swallow }

public enum TapDisableReason: Sendable { case timeout, userInput }

/// The installed system tap. `RimSystem` provides the real one.
public protocol EventTapBackend: AnyObject, Sendable {
    /// Returns false if the system refuses (no Accessibility grant).
    func install(mask: UInt64, listenOnly: Bool,
                 onEvent: @escaping @Sendable (TapEvent) -> TapDecision,
                 onDisabled: @escaping @Sendable (TapDisableReason) -> Void) -> Bool
    func reenable()
    func remove()
}

/// One event tap shared by every module.
///
/// Handlers run on the tap's own thread, never the main thread, so a busy UI
/// cannot hold up the user's input. They must decide quickly from state they
/// protect themselves.
public final class EventTapHub: @unchecked Sendable {
    public typealias Handler = @Sendable (TapEvent) -> TapDecision

    private struct Subscriber {
        let key: UUID
        let mask: UInt64
        let mayModify: Bool
        let handler: Handler
    }

    /// A tap disabled again within this time is part of the same burst.
    static let quietPeriod: TimeInterval = 60
    static let maximumDelay: TimeInterval = 30

    private let backend: EventTapBackend
    private let scheduler: Scheduling
    private let isPermitted: @MainActor () -> Bool
    private let onPermissionLost: @MainActor () -> Void
    private let now: @MainActor () -> TimeInterval
    @MainActor private var strikes = 0
    @MainActor private var lastDisable: TimeInterval = 0
    @MainActor private var pending: Lease?
    private let lock = NSLock()
    private var subscribers: [Subscriber] = []
    private var installed: (mask: UInt64, listenOnly: Bool)?

    @MainActor
    public init(backend: EventTapBackend, scheduler: Scheduling,
                isPermitted: @escaping @MainActor () -> Bool,
                onPermissionLost: @escaping @MainActor () -> Void,
                now: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.backend = backend
        self.scheduler = scheduler
        self.isPermitted = isPermitted
        self.onPermissionLost = onPermissionLost
        self.now = now
    }

    public static func mask(_ types: UInt32...) -> UInt64 {
        types.reduce(0) { $0 | (UInt64(1) << UInt64($1)) }
    }

    public var subscriberCount: Int { lock.withLock { subscribers.count } }
    public var isInstalled: Bool { lock.withLock { installed != nil } }

    @MainActor
    public func subscribe(mask: UInt64, mayModify: Bool = false, handler: @escaping Handler) -> Lease? {
        let key = UUID()
        lock.withLock { subscribers.append(Subscriber(key: key, mask: mask, mayModify: mayModify, handler: handler)) }
        guard reconcile() else {
            remove(key)
            return nil
        }
        return Lease { [weak self] in self?.remove(key) }
    }

    @MainActor
    private func remove(_ key: UUID) {
        lock.withLock { subscribers.removeAll { $0.key == key } }
        _ = reconcile()
    }

    /// Reinstalls only when the union of what subscribers need has changed.
    @MainActor
    @discardableResult
    public func reconcile() -> Bool {
        let (mask, listenOnly) = lock.withLock {
            (subscribers.reduce(UInt64(0)) { $0 | $1.mask }, !subscribers.contains { $0.mayModify })
        }
        let current = lock.withLock { installed }
        if mask == 0 {
            if current != nil {
                backend.remove()
                lock.withLock { installed = nil }
            }
            return true
        }
        if let current, current.mask == mask, current.listenOnly == listenOnly { return true }
        if current != nil {
            backend.remove()
            lock.withLock { installed = nil }
        }
        let ok = backend.install(
            mask: mask, listenOnly: listenOnly,
            onEvent: { [weak self] in self?.dispatch($0) ?? .pass },
            onDisabled: { [weak self] in self?.disabled($0) })
        if ok { lock.withLock { installed = (mask, listenOnly) } }
        return ok
    }

    /// Drops the system tap and makes a new one, for use after wake.
    @MainActor
    public func reinstall() {
        pending?.cancel()
        pending = nil
        strikes = 0
        if lock.withLock({ installed != nil }) {
            backend.remove()
            lock.withLock { installed = nil }
        }
        _ = reconcile()
    }

    func dispatch(_ event: TapEvent) -> TapDecision {
        let bit = UInt64(1) << UInt64(event.type)
        let targets = lock.withLock { subscribers.filter { $0.mask & bit != 0 } }
        for target in targets where target.handler(event) == .swallow && target.mayModify {
            return .swallow
        }
        return .pass
    }

    private func disabled(_ reason: TapDisableReason) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { recover() }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { self.recover() } }
        }
    }

    /// A disabled tap passes input through, so waiting is always safe. Re-arming
    /// in a tight loop, or after the grant was withdrawn, is what freezes input.
    @MainActor
    private func recover() {
        guard isInstalled else { return }
        pending?.cancel()
        pending = nil
        guard isPermitted() else {
            backend.remove()
            lock.withLock { installed = nil }
            onPermissionLost()
            return
        }
        let time = now()
        if time - lastDisable > Self.quietPeriod { strikes = 0 }
        lastDisable = time
        let delay = strikes == 0 ? 0 : min(Self.maximumDelay, 0.5 * pow(2, Double(strikes - 1)))
        strikes += 1
        guard delay > 0 else { backend.reenable(); return }
        pending = scheduler.after(delay) { [weak self] in
            guard let self, isInstalled, isPermitted() else { return }
            pending = nil
            backend.reenable()
        }
    }
}
