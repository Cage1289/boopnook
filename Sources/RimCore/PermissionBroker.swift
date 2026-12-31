import Foundation

public enum Permission: String, CaseIterable, Sendable {
    case accessibility, screenRecording, calendar, audioCapture, bluetooth, localNetwork
}

public enum PermissionStatus: Sendable, Equatable {
    case granted
    case denied
    case notDetermined
    /// macOS offers no way to ask (system audio capture, local network).
    /// The module may start and find out by trying.
    case unknown

    public var blocksStart: Bool { self == .denied || self == .notDetermined }
}

@MainActor
public protocol PermissionProbe: AnyObject {
    func status(of permission: Permission) -> PermissionStatus
    /// May show a system prompt. Only call in response to a user action.
    func request(_ permission: Permission)
}

/// The only place permissions are polled. Modules claim what they need; the
/// broker runs at most one timer, and none when nothing is claimed.
@MainActor
public final class PermissionBroker {
    public static let pendingInterval: TimeInterval = 2
    public static let settledInterval: TimeInterval = 60
    /// How many times to look closely before taking a permission as refused.
    /// macOS says when Accessibility changes, and asking again starts over.
    public static let patience = 60

    private let probe: PermissionProbe
    private let scheduler: Scheduling
    private var claims: [ModuleID: Set<Permission>] = [:]
    private var known: [Permission: PermissionStatus] = [:]
    private var observers: [UUID: @MainActor (Set<Permission>) -> Void] = [:]
    private var timer: Lease?
    private var looks = 0
    public private(set) var pollingInterval: TimeInterval?

    public init(probe: PermissionProbe, scheduler: Scheduling) {
        self.probe = probe
        self.scheduler = scheduler
    }

    public var claimed: Set<Permission> { claims.values.reduce(into: []) { $0.formUnion($1) } }

    public func status(of permission: Permission) -> PermissionStatus {
        let status = probe.status(of: permission)
        known[permission] = status
        return status
    }

    public func request(_ permission: Permission) {
        probe.request(permission)
        looks = 0
        reschedule()
    }

    public func claim(_ permissions: Set<Permission>, for owner: ModuleID) {
        guard !permissions.isEmpty else { release(owner); return }
        claims[owner] = permissions
        looks = 0
        for permission in permissions { _ = status(of: permission) }
        reschedule()
    }

    public func release(_ owner: ModuleID) {
        claims[owner] = nil
        reschedule()
    }

    public func observe(_ observer: @escaping @MainActor (Set<Permission>) -> Void) -> Lease {
        let key = UUID()
        observers[key] = observer
        return Lease { [weak self] in self?.observers[key] = nil }
    }

    /// Re-reads every claimed permission and reports the ones that changed.
    public func refresh() {
        var changed: Set<Permission> = []
        for permission in claimed {
            let before = known[permission]
            if status(of: permission) != before { changed.insert(permission) }
        }
        reschedule()
        guard !changed.isEmpty else { return }
        for observer in observers.values { observer(changed) }
    }

    private func reschedule() {
        let claimed = self.claimed
        let wanted: TimeInterval?
        if claimed.isEmpty {
            wanted = nil
        } else if looks < Self.patience, claimed.contains(where: { (known[$0] ?? .notDetermined).blocksStart }) {
            wanted = Self.pendingInterval
        } else {
            wanted = Self.settledInterval
        }
        guard wanted != pollingInterval else { return }
        timer?.cancel()
        timer = nil
        pollingInterval = wanted
        if let wanted {
            timer = scheduler.repeating(every: wanted) { [weak self] in
                self?.looks += 1
                self?.refresh()
            }
        }
    }
}
