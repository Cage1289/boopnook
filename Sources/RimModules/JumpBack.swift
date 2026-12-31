import Foundation
import RimCore

public struct AppRef: Equatable, Sendable, Identifiable {
    public let bundleID: String
    public let name: String
    public var id: String { bundleID }
    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// A conversation with a coding agent, known by the folder it ran in.
public struct CodingSession: Equatable, Sendable, Identifiable {
    public enum Agent: String, Sendable { case claude, codex }
    public let id: String
    public let agent: Agent
    public let folder: String
    public let updated: Date
    /// The agent's command line tool is here to pick it up again.
    public var canResume: Bool

    public init(id: String, agent: Agent, folder: String, updated: Date, canResume: Bool = false) {
        self.id = id
        self.agent = agent
        self.folder = folder
        self.updated = updated
        self.canResume = canResume
    }

    public var project: String { (folder as NSString).lastPathComponent }

    /// The working folder named near the start of a session's record. Nothing
    /// else in it is looked at.
    public static func folder(inHead head: Data) -> String? {
        let text = String(decoding: head, as: UTF8.self)
        guard let match = text.range(of: #""cwd"\s*:\s*"(\\.|[^"\\])*""#, options: .regularExpression),
              let quote = text[match].dropFirst(5).firstIndex(of: "\"") else { return nil }
        let quoted = Data(text[quote..<match.upperBound].utf8)
        return try? JSONDecoder().decode(String.self, from: quoted)
    }
}

/// An assistant that can be opened from the island.
public struct AITool: Equatable, Sendable, Identifiable {
    public let name: String
    /// The installed app, if there is one.
    public let bundleID: String?
    public let web: URL?
    public var isRunning: Bool
    public var id: String { name }

    public init(name: String, bundleID: String? = nil, web: URL? = nil, isRunning: Bool = false) {
        self.name = name
        self.bundleID = bundleID
        self.web = web
        self.isRunning = isRunning
    }

    struct Known {
        let name: String
        let bundleIDs: [String]
        /// Offered in the browser when no app is installed.
        let web: String?
    }

    static let known = [
        Known(name: "Claude", bundleIDs: ["com.anthropic.claudefordesktop"], web: nil),
        Known(name: "ChatGPT", bundleIDs: ["com.openai.chat", "com.openai.codex"], web: nil),
        Known(name: "Cursor", bundleIDs: ["com.todesktop.230313mzl4w4u92"], web: nil),
        Known(name: "Wispr Flow", bundleIDs: ["com.electron.wispr-flow"], web: nil),
        Known(name: "Perplexity", bundleIDs: ["ai.perplexity.mac"], web: nil),
        Known(name: "Ollama", bundleIDs: ["com.electron.ollama"], web: nil),
        Known(name: "LM Studio", bundleIDs: ["ai.elementlabs.lmstudio"], web: nil),
        Known(name: "Grok", bundleIDs: [], web: "https://grok.com"),
        Known(name: "Gemini", bundleIDs: ["com.google.GeminiMacOS"], web: "https://gemini.google.com"),
    ]
}

/// What the Jump page shows.
public struct JumpList: Equatable, Sendable {
    public var recent: [AppRef]
    public var tools: [AITool]
    public var sessions: [CodingSession]
    public init(recent: [AppRef] = [], tools: [AITool] = [], sessions: [CodingSession] = []) {
        self.recent = recent
        self.tools = tools
        self.sessions = sessions
    }
}

@MainActor
public protocol AppDirectory: AnyObject {
    /// Ordinary apps now running, the one in front first.
    func running() -> [AppRef]
    func observeActivations(_ handler: @escaping @MainActor (AppRef) -> Void) -> Lease
    func isInstalled(_ bundleID: String) -> Bool
    func open(_ bundleID: String)
    func open(web: URL)
    /// The newest coding sessions, one for each folder.
    func sessions(limit: Int) -> [CodingSession]
    /// Picks a session up again in the terminal.
    func resume(_ session: CodingSession)
}

/// The way back to whatever you were doing: apps lately in front, the AI tools
/// installed, and recent coding sessions. Nothing is written down.
public final class JumpBack: RimModule {
    public static let id = ModuleID("jump-back")
    public static let title = "Jump Back In"
    public static let estimatedIdleCost = IdleCost.none
    public static let appLimit = 7
    public static let sessionLimit = 3
    /// Reading the session folders is not worth doing every second.
    static let sessionLifetime: TimeInterval = 10

    private let context: ModuleContext
    private let apps: AppDirectory
    private let ownBundleID: String
    private let now: () -> Date
    private var recent: [AppRef] = []
    private var sessions: (read: Date, list: [CodingSession])?

    public init(context: ModuleContext, apps: AppDirectory, ownBundleID: String = "dev.therim.app",
                now: @escaping () -> Date = Date.init) {
        self.context = context
        self.apps = apps
        self.ownBundleID = ownBundleID
        self.now = now
    }

    public func start() throws {
        recent = apps.running().filter { $0.bundleID != ownBundleID }
        context.scope.hold(apps.observeActivations { [weak self] app in self?.activated(app) })
    }

    public func stop() {
        recent = []
        sessions = nil
    }

    private func activated(_ app: AppRef) {
        guard app.bundleID != ownBundleID else { return }
        recent.removeAll { $0.bundleID == app.bundleID }
        recent.insert(app, at: 0)
        if recent.count > 20 { recent.removeLast(recent.count - 20) }
    }

    public func list() -> JumpList {
        let running = Set(apps.running().map(\.bundleID))
        let tools = AITool.known.compactMap { known -> AITool? in
            if let bundleID = known.bundleIDs.first(where: apps.isInstalled) {
                return AITool(name: known.name, bundleID: bundleID, isRunning: running.contains(bundleID))
            }
            return known.web.flatMap(URL.init).map { AITool(name: known.name, web: $0) }
        }
        if sessions.map({ now().timeIntervalSince($0.read) >= Self.sessionLifetime }) ?? true {
            sessions = (now(), apps.sessions(limit: Self.sessionLimit))
        }
        // The one in front now is where you are, not where to jump back to.
        let back = recent.count > 1 ? Array(recent.dropFirst().prefix(Self.appLimit)) : recent
        return JumpList(recent: back, tools: tools, sessions: sessions?.list ?? [])
    }

    public func open(_ bundleID: String) { apps.open(bundleID) }
    public func open(web: URL) { apps.open(web: web) }
    public func resume(_ session: CodingSession) { apps.resume(session) }
}
