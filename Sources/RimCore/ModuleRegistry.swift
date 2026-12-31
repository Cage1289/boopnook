import Foundation

/// What a module is given. Anything taken through it is released when the
/// module stops.
@MainActor
public struct ModuleContext {
    public let id: ModuleID
    public let scope: ModuleScope
    public let bus: EventBus
    public let store: StateStore
    public let permissions: PermissionBroker
    public let scheduler: Scheduling
    private let hotkeys: HotkeyArbiter
    private let taps: EventTapHub

    init(id: ModuleID, scope: ModuleScope, services: CoreServices) {
        self.id = id
        self.scope = scope
        bus = services.bus
        store = services.store
        permissions = services.permissions
        scheduler = services.scheduler
        hotkeys = services.hotkeys
        taps = services.taps
    }

    public func subscribe<Event: RimEvent>(_ type: Event.Type, _ handler: @escaping @MainActor (Event) -> Void) {
        scope.hold(bus.subscribe(type, handler))
    }

    public func every(_ interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Lease {
        let lease = scheduler.repeating(every: interval, action)
        scope.hold(lease)
        return lease
    }

    /// Returns the reason when the chord could not be bound. A taken shortcut
    /// should not stop a module from running.
    @discardableResult
    public func bind(_ chord: Chord, action: String, _ handler: @escaping @MainActor () -> Void) -> HotkeyError? {
        do {
            scope.hold(try hotkeys.register(chord, owner: id, action: action, handler: handler))
            return nil
        } catch {
            hotkeys.noteUnavailable(chord, for: id)
            return error
        }
    }

    @discardableResult
    public func tap(mask: UInt64, mayModify: Bool = false, _ handler: @escaping EventTapHub.Handler) -> Bool {
        guard let lease = taps.subscribe(mask: mask, mayModify: mayModify, handler: handler) else { return false }
        scope.hold(lease)
        return true
    }
}

@MainActor
public struct CoreServices {
    public let bus: EventBus
    public let store: StateStore
    public let permissions: PermissionBroker
    public let hotkeys: HotkeyArbiter
    public let taps: EventTapHub
    public let scheduler: Scheduling

    public init(probe: PermissionProbe, hotkeyBackend: HotkeyBackend,
                tapBackend: EventTapBackend, scheduler: Scheduling) {
        bus = EventBus()
        store = StateStore(bus: bus)
        let broker = PermissionBroker(probe: probe, scheduler: scheduler)
        permissions = broker
        hotkeys = HotkeyArbiter(backend: hotkeyBackend)
        taps = EventTapHub(backend: tapBackend, scheduler: scheduler,
                           isPermitted: { broker.status(of: .accessibility) != .denied },
                           onPermissionLost: { broker.refresh() })
        self.scheduler = scheduler
    }
}

/// Remembers which modules the user switched on.
@MainActor
public protocol EnablementStore: AnyObject {
    var enabled: Set<String> { get set }
}

public enum ModuleState: Equatable, Sendable {
    case disabled
    case blocked(missing: Set<Permission>)
    case conflicted(with: ModuleID)
    case running
    case failed(String)
}

public struct ModuleInfo {
    public let id: ModuleID
    public let title: String
    public let requiredPermissions: Set<Permission>
    public let estimatedIdleCost: IdleCost
    public let exclusiveResources: Set<ExclusiveResource>
}

@MainActor
public final class ModuleRegistry {
    private struct Entry {
        let info: ModuleInfo
        let make: @MainActor (ModuleContext) -> any RimModule
    }
    private struct Running {
        let module: any RimModule
        let scope: ModuleScope
    }

    public let services: CoreServices
    private let enablement: EnablementStore
    private var order: [ModuleID] = []
    private var entries: [ModuleID: Entry] = [:]
    private var running: [ModuleID: Running] = [:]
    private var states: [ModuleID: ModuleState] = [:]
    private var permissionWatch: Lease?
    private var reconciling = false
    private var reconcileAgain = false
    public var onChange: (@MainActor () -> Void)?

    public init(services: CoreServices, enablement: EnablementStore) {
        self.services = services
        self.enablement = enablement
        permissionWatch = services.permissions.observe { [weak self] _ in self?.reconcile() }
    }

    /// Stores the type's facts and a factory. Nothing is created here.
    public func register<M: RimModule>(_ type: M.Type, make: @escaping @MainActor (ModuleContext) -> M) {
        precondition(entries[M.id] == nil, "duplicate module id \(M.id)")
        order.append(M.id)
        entries[M.id] = Entry(info: ModuleInfo(id: M.id, title: M.title,
                                               requiredPermissions: M.requiredPermissions,
                                               estimatedIdleCost: M.estimatedIdleCost,
                                               exclusiveResources: M.exclusiveResources), make: make)
        states[M.id] = .disabled
    }

    public var modules: [ModuleInfo] { order.compactMap { entries[$0]?.info } }
    public func state(of id: ModuleID) -> ModuleState { states[id] ?? .disabled }
    public func isEnabled(_ id: ModuleID) -> Bool { enablement.enabled.contains(id.rawValue) }
    public func instance(of id: ModuleID) -> (any RimModule)? { running[id]?.module }

    /// `userInitiated` is what allows a system permission prompt.
    public func setEnabled(_ id: ModuleID, _ on: Bool, userInitiated: Bool = false) {
        guard let entry = entries[id] else { return }
        if on {
            enablement.enabled.insert(id.rawValue)
            // Retry a failed start when the user switches it on again.
            if case .failed = state(of: id) { states[id] = .disabled }
            if userInitiated {
                for permission in entry.info.requiredPermissions
                where services.permissions.status(of: permission).blocksStart {
                    services.permissions.request(permission)
                }
            }
        } else {
            enablement.enabled.remove(id.rawValue)
        }
        reconcile()
    }

    /// Brings what is running into line with what is enabled and permitted.
    public func reconcile() {
        if reconciling { reconcileAgain = true; return }
        reconciling = true
        repeat {
            reconcileAgain = false
            // Stop first, so resources are free for whoever starts next.
            for id in order where !isEnabled(id) {
                stop(id)
                services.permissions.release(id)
                states[id] = .disabled
            }
            for id in order where isEnabled(id) { bringUp(id) }
        } while reconcileAgain
        reconciling = false
        onChange?()
    }

    public func stopAll() {
        for id in order.reversed() {
            stop(id)
            services.permissions.release(id)
            states[id] = .disabled
        }
        onChange?()
    }

    private func bringUp(_ id: ModuleID) {
        guard let entry = entries[id] else { return }
        // Claimed while blocked too, so a grant is noticed.
        services.permissions.claim(entry.info.requiredPermissions, for: id)
        let missing = entry.info.requiredPermissions.filter { services.permissions.status(of: $0).blocksStart }
        guard missing.isEmpty else {
            stop(id)
            states[id] = .blocked(missing: missing)
            return
        }
        if running[id] != nil { return }
        if case .failed = state(of: id) { return }
        if let owner = order.first(where: { other in
            other != id && running[other] != nil
                && !entry.info.exclusiveResources.isDisjoint(with: entries[other]?.info.exclusiveResources ?? [])
        }) {
            states[id] = .conflicted(with: owner)
            return
        }
        let scope = ModuleScope()
        let module = entry.make(ModuleContext(id: id, scope: scope, services: services))
        do {
            try module.start()
            running[id] = Running(module: module, scope: scope)
            states[id] = .running
        } catch {
            module.stop()
            scope.tearDown()
            states[id] = .failed(String(describing: error))
        }
    }

    private func stop(_ id: ModuleID) {
        services.hotkeys.forget(id)
        guard let current = running.removeValue(forKey: id) else { return }
        current.module.stop()
        current.scope.tearDown()
    }
}
