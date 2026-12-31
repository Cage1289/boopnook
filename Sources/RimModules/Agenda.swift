import Foundation
import RimCore

/// Something in the calendar.
public struct CalendarEvent: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    /// The video call, when the invitation has one.
    public let call: URL?

    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, call: URL? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.call = call
    }
}

/// Finds the video call in an invitation. Invitations are written by other
/// people, so only known meeting services over https are ever offered.
public enum MeetingLink {
    static let hosts = ["zoom.us", "zoomgov.com", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                        "webex.com", "whereby.com", "facetime.apple.com", "meet.jit.si", "around.co",
                        "gotomeeting.com", "chime.aws", "bluejeans.com", "discord.gg"]

    public static func isCall(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(), url.path.count > 1 else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    public static func find(in texts: [String?]) -> URL? {
        for text in texts.compactMap({ $0 }) {
            // An invitation can be long; a call is never far down.
            let part = String(text.prefix(20_000))
            guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { continue }
            let found = detector.matches(in: part, range: NSRange(part.startIndex..., in: part)).compactMap(\.url)
            if let call = found.first(where: isCall) { return call }
        }
        return nil
    }
}

@MainActor
public protocol CalendarReading: AnyObject {
    func events(from: Date, to: Date) -> [CalendarEvent]
    func observe(_ handler: @escaping @MainActor () -> Void) -> Lease
}

/// A meeting is about to begin.
public struct MeetingSoon: RimEvent {
    public let event: CalendarEvent
    public init(_ event: CalendarEvent) { self.event = event }
}

/// The next meeting, counted down in the notch. Reads the calendar when it
/// changes or at the next moment that matters, never on a steady clock.
public final class Agenda: RimModule {
    public static let id = ModuleID("agenda")
    public static let title = "Calendar"
    public static let requiredPermissions: Set<Permission> = [.calendar]
    public static let estimatedIdleCost = IdleCost.none
    public static let activityID = "agenda"
    /// The notch starts counting this long before.
    static let soon: TimeInterval = 10 * 60
    static let alertBefore: TimeInterval = 60
    /// How long "now" stays up once a meeting has begun.
    static let linger: TimeInterval = 120
    static let horizon: TimeInterval = 24 * 3600
    static let longestWait: TimeInterval = 15 * 60

    private let context: ModuleContext
    private let source: CalendarReading
    private let now: @MainActor () -> Date
    private var all: [CalendarEvent] = []
    private var alerted: Set<String> = []
    private var isCounting = false
    private var next: Lease?

    public init(context: ModuleContext, source: CalendarReading, now: @escaping @MainActor () -> Date = { Date() }) {
        self.context = context
        self.source = source
        self.now = now
    }

    public func start() throws {
        context.scope.hold(source.observe { [weak self] in self?.reload() })
        reload()
    }

    public func stop() {
        next?.cancel()
        next = nil
        endCount()
    }

    /// What is on now and still to come today, soonest first.
    public var upcoming: [CalendarEvent] { all.filter { $0.end > now() } }

    /// In a meeting that has a call: not the moment for a nudge.
    public var isInMeeting: Bool {
        let moment = now()
        return all.contains { $0.call != nil && $0.start <= moment && $0.end > moment }
    }

    public func reload() {
        let moment = now()
        all = source.events(from: moment, to: moment.addingTimeInterval(Self.horizon))
            .filter { !$0.isAllDay && $0.end > moment }
            .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
        update()
    }

    private func update() {
        let moment = now()
        let near = all.first { $0.start.timeIntervalSince(moment) <= Self.soon
            && moment.timeIntervalSince($0.start) < Self.linger && $0.end > moment }
        if let near {
            let left = near.start.timeIntervalSince(moment)
            let minutes = Int((left / 60).rounded(.up))
            isCounting = true
            context.bus.publish(ActivityUpdated(LiveActivity(
                id: Self.activityID, title: "\(near.title.prefix(40)) \(minutes > 0 ? "in \(minutes)m" : "now")",
                progress: min(1, max(0, 1 - left / Self.soon)))))
            let key = "\(near.id) \(near.start.timeIntervalSince1970)"
            if left <= Self.alertBefore, alerted.insert(key).inserted {
                context.bus.publish(HUDRequested(HUDState(kind: .meeting, text: near.title, link: near.call)))
                context.bus.publish(MeetingSoon(near))
            }
        } else {
            endCount()
        }
        schedule(after: moment)
    }

    private func endCount() {
        guard isCounting else { return }
        isCounting = false
        context.bus.publish(ActivityEnded(Self.activityID))
    }

    /// Wakes for the next thing to say and not before.
    private func schedule(after moment: Date) {
        var waits: [TimeInterval] = []
        for event in all {
            let left = event.start.timeIntervalSince(moment)
            if left > Self.soon {
                waits.append(left - Self.soon)
            } else if left > 0 {
                // The next whole minute, which is when the count changes.
                let part = left.truncatingRemainder(dividingBy: 60)
                waits.append(part < 0.5 ? 60 : part)
            } else if left > -Self.linger {
                waits.append(Self.linger + left)
            }
        }
        let wait = min(max(0.5, waits.min() ?? Self.longestWait), Self.longestWait)
        next?.cancel()
        let lease = context.scheduler.after(wait) { [weak self] in
            guard let self else { return }
            // Far from anything, the day may have moved on.
            if wait >= Self.longestWait { reload() } else { update() }
        }
        context.scope.hold(lease)
        next = lease
    }
}
