import Foundation

public protocol RimEvent: Sendable {}

/// Typed publish/subscribe on the main actor.
@MainActor
public final class EventBus {
    private struct Subscriber {
        let key: UUID
        let receive: @MainActor (any RimEvent) -> Void
    }
    private var subscribers: [ObjectIdentifier: [Subscriber]] = [:]

    public init() {}

    public func subscribe<Event: RimEvent>(_ type: Event.Type,
                                           _ handler: @escaping @MainActor (Event) -> Void) -> Lease {
        let topic = ObjectIdentifier(type)
        let key = UUID()
        subscribers[topic, default: []].append(Subscriber(key: key) { event in
            if let event = event as? Event { handler(event) }
        })
        return Lease { [weak self] in self?.subscribers[topic]?.removeAll { $0.key == key } }
    }

    public func publish<Event: RimEvent>(_ event: Event) {
        for subscriber in subscribers[ObjectIdentifier(Event.self)] ?? [] { subscriber.receive(event) }
    }

    public var subscriberCount: Int { subscribers.values.reduce(0) { $0 + $1.count } }
}
