import Foundation
import RimCore

@MainActor
public protocol LoadReading: AnyObject {
    /// 0...1 across all cores since the previous call; nil on the first.
    func cpuLoad() -> Double?
}

/// No timer: the panel asks while it is open.
public final class SystemMonitor: RimModule {
    public static let id = ModuleID("system-monitor")
    public static let title = "System Monitor"
    public static let estimatedIdleCost = IdleCost.none

    private let reader: LoadReading
    private var last: Double?

    public init(reader: LoadReading) { self.reader = reader }

    public func start() throws { _ = reader.cpuLoad() }
    public func stop() { last = nil }

    public func sample() -> Double? {
        if let load = reader.cpuLoad() { last = load }
        return last
    }
}

/// Builds Homebrew commands and lists an app's leftovers. It runs and deletes
/// nothing; a shell must show the command or file list and ask first.
public final class MaintenanceHooks: RimModule {
    public static let id = ModuleID("maintenance")
    public static let title = "Homebrew and Uninstaller"
    public static let estimatedIdleCost = IdleCost.none

    public static let brewCandidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    public enum Action: String, Sendable { case upgrade, uninstall, install }
    public enum CommandError: Error, Equatable { case brewNotFound, invalidName }

    private let fileExists: @MainActor (String) -> Bool
    private let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                fileExists: @escaping @MainActor (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        self.home = home
        self.fileExists = fileExists
    }

    public func start() throws {}
    public func stop() {}

    public var brewPath: String? { Self.brewCandidates.first(where: fileExists) }

    /// Argument vector for `Process`; never a shell string.
    public func command(_ action: Action, package: String) throws(CommandError) -> [String] {
        guard let brew = brewPath else { throw .brewNotFound }
        // A leading dash would be read by brew as an option.
        let valid = #"^[A-Za-z0-9][A-Za-z0-9@+._/-]*$"#
        guard package.range(of: valid, options: .regularExpression) != nil,
              !package.contains("..") else { throw .invalidName }
        return [brew, action.rawValue, package]
    }

    /// Per-user files that belong to a bundle identifier.
    public func leftovers(bundleID: String) -> [URL] {
        // A short or path-like identifier would match far too much.
        guard bundleID.split(separator: ".").count >= 3, !bundleID.contains("/"), !bundleID.contains("..") else { return [] }
        let library = home.appendingPathComponent("Library")
        return ["Application Support/\(bundleID)", "Caches/\(bundleID)", "Preferences/\(bundleID).plist",
                "Saved Application State/\(bundleID).savedState", "Logs/\(bundleID)"]
            .map { library.appendingPathComponent($0) }
            .filter { fileExists($0.path) }
    }
}
