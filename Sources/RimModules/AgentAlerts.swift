import Foundation
import RimCore

/// Whether a coding agent is still busy in one of its sessions.
public struct AgentStatus: Equatable, Sendable {
    public var session: CodingSession
    public var isWorking: Bool
    public init(session: CodingSession, isWorking: Bool) {
        self.session = session
        self.isWorking = isWorking
    }

    /// Reads the end of a Claude session's record. Only who spoke last and why
    /// they stopped are looked at. Nil when the end does not say.
    public static func isWorking(tail: Data) -> Bool? {
        for line in tail.split(separator: 0x0A).reversed() {
            guard let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let type = entry["type"] as? String, type == "assistant" || type == "user",
                  entry["isSidechain"] as? Bool != true, entry["isMeta"] as? Bool != true else { continue }
            if type == "user" { return true }
            let reason = (entry["message"] as? [String: Any])?["stop_reason"] as? String
            return reason != "end_turn" && reason != "stop_sequence"
        }
        return nil
    }
}

@MainActor
public protocol AgentWatching: AnyObject {
    /// Sessions written to in the last few minutes.
    func status() -> [AgentStatus]
}

/// Says when a coding agent that had been busy for a while is done.
public final class AgentAlerts: RimModule {
    public static let id = ModuleID("agent-alerts")
    public static let title = "Tell Me When Claude's Done"
    public static let estimatedIdleCost = IdleCost(wakeupsPerSecond: 0.2)
    static let interval: TimeInterval = 5
    /// Shorter turns are over before anyone has looked away.
    static let worthSaying: TimeInterval = 20

    private let context: ModuleContext
    private let watcher: AgentWatching
    private let now: () -> Date
    private var since: [String: Date] = [:]

    public init(context: ModuleContext, watcher: AgentWatching, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.watcher = watcher
        self.now = now
    }

    public func start() throws {
        _ = context.every(Self.interval) { [weak self] in self?.check() }
        check()
    }

    public func stop() { since = [:] }

    private func check() {
        let all = watcher.status()
        // A session that fell silent long ago is forgotten, not announced.
        since = since.filter { id, _ in all.contains { $0.session.id == id } }
        for status in all {
            let id = status.session.id
            if status.isWorking {
                if since[id] == nil { since[id] = now() }
            } else if let began = since.removeValue(forKey: id),
                      now().timeIntervalSince(began) >= Self.worthSaying {
                context.bus.publish(HUDRequested(HUDState(kind: .message,
                                                          text: "Claude finished in \(status.session.project)")))
                context.bus.publish(AgentFinished(status.session))
            }
        }
    }
}

public struct AgentFinished: RimEvent {
    public let session: CodingSession
    public init(_ session: CodingSession) { self.session = session }
}
