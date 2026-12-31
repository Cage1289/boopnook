import Foundation

/// How well you and the pet know each other. It only ever grows: a day off
/// costs nothing, and nothing is locked behind it.
public struct PetBond: Codable, Equatable, Sendable {
    public enum Level: Int, CaseIterable, Sendable {
        case newFriends, pals, goodFriends, bestFriends, inseparable
        public var title: String {
            switch self {
            case .newFriends: return "New friends"
            case .pals: return "Pals"
            case .goodFriends: return "Good friends"
            case .bestFriends: return "Best friends"
            case .inseparable: return "Inseparable"
            }
        }
        public var needs: Int { [0, 25, 80, 200, 500][rawValue] }
    }

    /// Enough for one day, so there is no reason to click all afternoon.
    static let dailyLimit = 20

    public private(set) var points = 0
    /// Days together; one missed day in between is forgiven.
    public private(set) var streak = 0
    private var lastDay: Date?
    private var today = 0

    public init() {}

    public var level: Level { Level.allCases.last { points >= $0.needs } ?? .newFriends }
    /// How far to the next level, 0...1.
    public var progress: Double {
        guard let next = Level(rawValue: level.rawValue + 1) else { return 1 }
        return Double(points - level.needs) / Double(next.needs - level.needs)
    }

    /// Returns the level when this was the moment it was reached.
    public mutating func grow(by amount: Int, on date: Date, calendar: Calendar = .current) -> Level? {
        let day = calendar.startOfDay(for: date), before = level
        if let lastDay {
            let gap = calendar.dateComponents([.day], from: lastDay, to: day).day ?? 0
            // A clock set back changes nothing.
            if gap > 0 {
                streak = gap <= 2 ? streak + 1 : 1
                today = 0
                self.lastDay = day
            }
        } else {
            lastDay = day
            streak = 1
        }
        let added = min(max(0, amount), Self.dailyLimit - today)
        today += added
        points += added
        return level == before ? nil : level
    }
}
