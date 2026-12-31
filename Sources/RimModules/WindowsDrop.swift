import Foundation
import RimCore

public enum DropPhase: Equatable, Sendable {
    case preparing, connecting, waiting, sending, done, declined, cancelled
    case failed(String)

    public var isFinished: Bool {
        switch self {
        case .done, .declined, .cancelled, .failed: return true
        default: return false
        }
    }

    /// The person at the PC has seen the request.
    public var reachedPeer: Bool { self == .waiting || self == .sending }
}

public enum DropEvent: Equatable, Sendable {
    case prepared, connected, accepted, completed, declined, cancel
    case failure(String)
}

public enum DropStateMachine {
    /// Events that do not apply to a phase are ignored, so a late callback
    /// cannot revive a finished transfer.
    public static func next(_ phase: DropPhase, _ event: DropEvent) -> DropPhase {
        guard !phase.isFinished else { return phase }
        switch (phase, event) {
        case (_, .cancel): return .cancelled
        case (_, .failure(let message)): return .failed(message)
        case (.preparing, .prepared): return .connecting
        case (.connecting, .connected): return .waiting
        case (.waiting, .accepted): return .sending
        case (.waiting, .declined): return .declined
        case (.sending, .completed): return .done
        default: return phase
        }
    }
}

public enum DropMethod: String, Sendable { case wifi, bluetooth, link }

public enum DropError: Error, Equatable { case notImplemented, unreachable }

@MainActor
public protocol DropTransport: AnyObject {
    var method: DropMethod { get }
    /// Reports `.connected`, `.accepted`, `.completed` or `.declined`; throws on failure.
    func send(_ files: [URL], report: @escaping @MainActor (DropEvent) -> Void) async throws
}

/// Placeholder until the protocol files are vendored (see the report, section 9).
public final class StubDropTransport: DropTransport {
    public let method: DropMethod
    public init(_ method: DropMethod) { self.method = method }
    public func send(_ files: [URL], report: @escaping @MainActor (DropEvent) -> Void) async throws {
        throw DropError.notImplemented
    }
}

public struct DropPhaseChanged: RimEvent {
    public let id: UUID
    public let phase: DropPhase
}

public final class WindowsDrop: RimModule {
    public static let id = ModuleID("windows-drop")
    public static let title = "Drop to Windows"
    public static let requiredPermissions: Set<Permission> = [.localNetwork]
    public static let estimatedIdleCost = IdleCost.none

    private let context: ModuleContext
    private let transports: [DropTransport]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    public private(set) var phases: [UUID: DropPhase] = [:]

    public init(context: ModuleContext, transports: [DropTransport]) {
        self.context = context
        self.transports = transports
    }

    /// Nothing runs until the user sends something: no discovery, no sockets.
    public func start() throws {}

    public func stop() {
        for id in tasks.keys { apply(.cancel, to: id) }
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }

    @discardableResult
    public func send(_ files: [URL]) -> UUID {
        let id = UUID()
        phases[id] = .preparing
        tasks[id] = Task { [weak self] in await self?.run(id, files: files) }
        return id
    }

    public func wait(for id: UUID) async { await tasks[id]?.value }

    public func cancel(_ id: UUID) {
        apply(.cancel, to: id)
        tasks[id]?.cancel()
    }

    private func apply(_ event: DropEvent, to id: UUID) {
        guard let phase = phases[id] else { return }
        let next = DropStateMachine.next(phase, event)
        guard next != phase else { return }
        phases[id] = next
        context.bus.publish(DropPhaseChanged(id: id, phase: next))
        announce(next, id: id)
    }

    private func announce(_ phase: DropPhase, id: UUID) {
        let activity = "drop-\(id.uuidString)"
        let title: String
        switch phase {
        case .preparing: title = "Preparing files"
        case .connecting: title = "Looking for the PC"
        case .waiting: title = "Accept on the PC"
        case .sending: title = "Sending"
        case .done, .declined, .cancelled, .failed:
            context.bus.publish(ActivityEnded(activity))
            let text: String
            switch phase {
            case .done: text = "Sent to PC"
            case .declined: text = "Declined on the PC"
            case .cancelled: text = "Transfer cancelled"
            default: text = "Transfer failed"
            }
            context.bus.publish(HUDRequested(HUDState(kind: .message, text: text)))
            return
        }
        context.bus.publish(ActivityUpdated(LiveActivity(id: activity, title: title)))
    }

    private func run(_ id: UUID, files: [URL]) async {
        apply(.prepared, to: id)
        var failure = "No way to reach the PC."
        for transport in transports {
            guard let phase = phases[id], !phase.isFinished else { return }
            do {
                try await transport.send(files) { [weak self] in self?.apply($0, to: id) }
                return
            } catch {
                failure = String(describing: error)
                // Never ask the same person twice: no fallback once they have seen it.
                if phases[id]?.reachedPeer == true { break }
            }
        }
        apply(.failure(failure), to: id)
    }
}
