import AppKit
import RimCore
import RimModules

@MainActor
public final class SystemApps: AppDirectory {
    private let home = FileManager.default.homeDirectoryForCurrentUser

    public init() {}

    private static func ref(_ app: NSRunningApplication) -> AppRef? {
        guard app.activationPolicy == .regular, let bundleID = app.bundleIdentifier else { return nil }
        return AppRef(bundleID: bundleID, name: app.localizedName ?? bundleID)
    }

    public func running() -> [AppRef] {
        let all = NSWorkspace.shared.runningApplications
        return (all.filter(\.isActive) + all.filter { !$0.isActive }).compactMap(Self.ref)
    }

    public func observeActivations(_ handler: @escaping @MainActor (AppRef) -> Void) -> Lease {
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                       object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let pid = app?.processIdentifier else { return }
            MainActor.assumeIsolated {
                if let ref = NSRunningApplication(processIdentifier: pid).flatMap(Self.ref) { handler(ref) }
            }
        }
        return Lease { center.removeObserver(token) }
    }

    public func isInstalled(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    public func open(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    public func open(web: URL) {
        guard web.scheme == "https" else { return }
        NSWorkspace.shared.open(web)
    }

    // MARK: coding sessions

    public func sessions(limit: Int) -> [CodingSession] {
        let cli = claudeTool() != nil
        let claude = newest(in: ".claude/projects", depth: 2, limit: limit, oneEachFolder: true)
            .compactMap { file -> CodingSession? in
                let id = file.url.deletingPathExtension().lastPathComponent
                guard UUID(uuidString: id) != nil, let folder = folder(of: file.url) else { return nil }
                return CodingSession(id: id, agent: .claude, folder: folder, updated: file.updated, canResume: cli)
            }
        let codex = newest(in: ".codex/sessions", depth: 4, limit: limit, oneEachFolder: false)
            .compactMap { file -> CodingSession? in
                let id = String(file.url.deletingPathExtension().lastPathComponent.suffix(36))
                guard UUID(uuidString: id) != nil, let folder = folder(of: file.url) else { return nil }
                return CodingSession(id: id, agent: .codex, folder: folder, updated: file.updated)
            }
        var seen: Set<String> = []
        return (claude + codex).sorted { $0.updated > $1.updated }
            .filter { seen.insert($0.agent.rawValue + $0.folder).inserted }
            .prefix(limit).map { $0 }
    }

    /// Record files `depth` levels down, newest first. Looks at names and dates.
    private func newest(in path: String, depth: Int, limit: Int,
                        oneEachFolder: Bool) -> [(url: URL, updated: Date)] {
        let root = home.appendingPathComponent(path)
        guard let walk = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return [] }
        var found: [(url: URL, updated: Date)] = []
        for case let url as URL in walk {
            // Deeper files belong to a session's own helpers.
            if walk.level >= depth { walk.skipDescendants() }
            guard walk.level == depth, url.pathExtension == "jsonl",
                  let updated = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { continue }
            found.append((url, updated))
        }
        found.sort { $0.updated > $1.updated }
        if oneEachFolder {
            var folders: Set<String> = []
            found = found.filter { folders.insert($0.url.deletingLastPathComponent().path).inserted }
        }
        return Array(found.prefix(limit))
    }

    private func folder(of record: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: record) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 200_000) else { return nil }
        return CodingSession.folder(inHead: head)
    }

    private func claudeTool() -> String? {
        [home.appendingPathComponent(".local/bin/claude").path, "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Opens a terminal in the session's folder and resumes it there.
    public func resume(_ session: CodingSession) {
        var isFolder: ObjCBool = false
        guard session.agent == .claude, let tool = claudeTool(), let id = UUID(uuidString: session.id),
              FileManager.default.fileExists(atPath: session.folder, isDirectory: &isFolder), isFolder.boolValue
        else { return }
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = """
        #!/bin/zsh
        cd -- \(quoted(session.folder)) || exit 1
        exec \(quoted(tool)) --resume \(id.uuidString.lowercased())

        """
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("rim-resume.command")
        try? FileManager.default.removeItem(at: file)
        guard FileManager.default.createFile(atPath: file.path, contents: Data(script.utf8),
                                             attributes: [.posixPermissions: 0o700]) else { return }
        NSWorkspace.shared.open(file)
    }
}
