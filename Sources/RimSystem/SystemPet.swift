import AppKit
import CoreGraphics
import RimCore
import RimModules

public enum UserActivity {
    /// Seconds since the last key, click, scroll or pointer move. Reading how
    /// long ago needs no permission and says nothing about what was typed.
    public static func idleSeconds() -> TimeInterval {
        [CGEventType.keyDown, .leftMouseDown, .mouseMoved, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? 0
    }
}

/// Watches the newest Claude session records for one that has just finished.
@MainActor
public final class SystemAgentWatch: AgentWatching {
    private static let recent: TimeInterval = 600
    private let root: URL
    private let canResume: () -> Bool
    /// Read once for each record, and again only when it grows.
    private var folders: [String: String] = [:]
    private var seen: [String: (updated: Date, working: Bool)] = [:]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                canResume: @escaping () -> Bool = { false }) {
        root = home.appendingPathComponent(".claude/projects")
        self.canResume = canResume
    }

    public func status() -> [AgentStatus] {
        let files = FileManager.default
        let cutoff = Date().addingTimeInterval(-Self.recent)
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let projects = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return projects.flatMap { project -> [AgentStatus] in
            let records = (try? files.contentsOfDirectory(at: project, includingPropertiesForKeys: keys)) ?? []
            return records.compactMap { record -> AgentStatus? in
                let id = record.deletingPathExtension().lastPathComponent
                guard record.pathExtension == "jsonl", UUID(uuidString: id) != nil,
                      let updated = try? record.resourceValues(forKeys: Set(keys)).contentModificationDate,
                      updated > cutoff else { return nil }
                return status(of: record, id: id, updated: updated)
            }
        }
    }

    private func status(of record: URL, id: String, updated: Date) -> AgentStatus? {
        guard let handle = try? FileHandle(forReadingFrom: record) else { return nil }
        defer { try? handle.close() }
        if folders[id] == nil, let head = try? handle.read(upToCount: 200_000) {
            folders[id] = CodingSession.folder(inHead: head)
        }
        guard let folder = folders[id] else { return nil }
        if seen[id]?.updated != updated {
            let end = (try? handle.seekToEnd()) ?? 0
            try? handle.seek(toOffset: end > 131_072 ? end - 131_072 : 0)
            let tail = (try? handle.readToEnd()) ?? Data()
            seen[id] = (updated, AgentStatus.isWorking(tail: tail) ?? seen[id]?.working ?? true)
        }
        return AgentStatus(session: CodingSession(id: id, agent: .claude, folder: folder, updated: updated,
                                                  canResume: canResume()),
                           isWorking: seen[id]?.working ?? true)
    }
}
