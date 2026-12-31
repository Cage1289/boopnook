import AppKit
import RimCore
import RimModules

/// Runs Boopnook's helper inside /usr/bin/perl, which macOS lets use its private
/// now-playing service. See `Helpers/rim_media.m`.
@MainActor
public final class SystemMediaCenter: MediaCenter {
    private static let loader = """
    my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die;
    my $entry = DynaLoader::dl_find_symbol($lib, "rim_media_run") or die;
    DynaLoader::dl_install_xsub("main::run", $entry);
    &main::run();
    """
    /// A line holds one small picture at most.
    private static let longestLine = 2_000_000

    private let helper: URL
    private var process: Process?
    private var commands: FileHandle?
    private var buffer = Data()

    /// Nil without the helper, as when not running from the built app.
    public init?(helper: URL? = Bundle.main.privateFrameworksURL?.appendingPathComponent("librimmedia.dylib")) {
        guard let helper, FileManager.default.fileExists(atPath: helper.path) else { return nil }
        self.helper = helper
    }

    public func observe(_ heard: @escaping @MainActor (MediaItem.Message) -> Void,
                        failed: @escaping @MainActor () -> Void) -> Lease {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-MDynaLoader", "-e", Self.loader, helper.path]
        // Nothing inherited can change what perl loads.
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // Writing to a helper that has gone must not take Boopnook with it.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.read(data, heard) } }
        }
        process.terminationHandler = { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { failed() } }
        }
        do {
            try process.run()
        } catch {
            DispatchQueue.main.async { MainActor.assumeIsolated { failed() } }
        }
        self.process = process
        commands = input.fileHandleForWriting
        buffer = Data()
        return Lease { [weak self] in
            process.terminationHandler = nil
            output.fileHandleForReading.readabilityHandler = nil
            // The helper ends when its input does.
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
            self?.process = nil
            self?.commands = nil
        }
    }

    private func read(_ data: Data, _ heard: (MediaItem.Message) -> Void) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<end]
            if let message = MediaItem.parse(Data(line)) { heard(message) }
            buffer.removeSubrange(buffer.startIndex...end)
        }
        if buffer.count > Self.longestLine { buffer = Data() }
    }

    public func send(_ command: PlayerCommand) {
        let line: String
        switch command {
        case .playPause: line = "toggle"
        case .next: line = "next"
        case .previous: line = "previous"
        case .seek(let seconds):
            guard seconds.isFinite else { return }
            line = "seek \(max(0, seconds))"
        }
        guard process?.isRunning == true else { return }
        try? commands?.write(contentsOf: Data((line + "\n").utf8))
    }

    public func name(of appID: String) -> String {
        if let name = NSRunningApplication.runningApplications(withBundleIdentifier: appID).first?.localizedName {
            return name
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
            ?? appID
    }
}
