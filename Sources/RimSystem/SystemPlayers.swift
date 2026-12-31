import AppKit
import RimCore
import RimModules

/// Music and Spotify: their system-wide notices, and AppleScript to ask and to
/// drive them. Each script runs in its own process, so a permission prompt
/// cannot freeze the island.
@MainActor
public final class SystemPlayerEvents: PlayerEvents {
    private static let notices = [
        "Music": "com.apple.Music.playerInfo",
        "Spotify": "com.spotify.client.PlaybackStateChanged",
    ]
    private static let artworkHosts = ["scdn.co", "spotifycdn.com", "i.ytimg.com"]

    private var asking: Set<String> = []
    private var cover: Artwork?

    public init() {}

    public func observe(_ handler: @escaping @MainActor (String, [String: String]) -> Void) -> Lease {
        let center = DistributedNotificationCenter.default()
        let tokens = Self.notices.map { player, name in
            center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { note in
                var info: [String: String] = [:]
                for (key, value) in note.userInfo ?? [:] {
                    guard let key = key as? String else { continue }
                    if let text = value as? String { info[key] = text }
                    if let number = value as? NSNumber { info[key] = number.stringValue }
                }
                MainActor.assumeIsolated { handler(player, info) }
            }
        }
        return Lease { tokens.forEach(center.removeObserver) }
    }

    public func isRunning(_ player: String) -> Bool {
        guard let bundleID = NowPlayingFeed.players[player] else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    public func send(_ command: PlayerCommand, to player: String) {
        // Only the two names above ever reach a script.
        guard Self.notices[player] != nil else { return }
        let verb: String
        switch command {
        case .previous: verb = "previous track"
        case .playPause: verb = "playpause"
        case .next: verb = "next track"
        case .seek(let seconds):
            guard seconds.isFinite else { return }
            verb = "set player position to \(Int(max(0, seconds).rounded()))"
        }
        Self.run("tell application \"\(player)\" to \(verb)") { _, _ in }
    }

    public func press(_ command: PlayerCommand) {
        // NX_KEYTYPE_PLAY, NEXT and PREVIOUS from <IOKit/hidsystem/ev_keymap.h>.
        let key: Int
        switch command {
        case .playPause: key = 16
        case .next: key = 17
        case .previous: key = 18
        case .seek: return
        }
        // Down, then up, as a special system event, the way the keyboard sends them.
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero,
                               modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: key << 16 | state << 8, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }

    public func query(_ player: String, reply: @escaping @MainActor (PlayerState?) -> Void) {
        // Asking an app that is not running would launch it.
        guard Self.notices[player] != nil, isRunning(player), !asking.contains(player) else { return reply(nil) }
        asking.insert(player)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("rim-cover").path
        Self.run(Self.script(for: player, coverFile: file)) { [weak self] output, _ in
            guard let self else { return }
            asking.remove(player)
            let fields = output.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1F}")
            guard fields.count == 6 else { return reply(nil) }
            // AppleScript writes numbers the way the user's region does.
            func number(_ text: String) -> Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }
            var state = PlayerState(isPlaying: fields[0] == "playing", title: fields[1], artist: fields[2],
                                    duration: number(fields[3]), position: number(fields[4]))
            // Spotify counts the length in milliseconds.
            if player == "Spotify" { state.duration = state.duration.map { $0 / 1000 } }
            let id = "\(player)|\(state.title)|\(state.artist)"
            if cover?.id == id {
                state.artwork = cover
                reply(state)
            } else if player == "Music" {
                if fields[5] == "yes", let data = FileManager.default.contents(atPath: file) {
                    cover = Artwork(id: id, data: data)
                    state.artwork = cover
                }
                reply(state)
            } else {
                reply(state)
                if let url = URL(string: fields[5]) {
                    fetch(url, id: id) { artwork in
                        state.artwork = artwork
                        reply(state)
                    }
                }
            }
        }
    }

    public func tabs(of appID: String, reply: @escaping @MainActor ([BrowserTab]?) -> Void) {
        guard let name = BrowserMedia.browsers[appID],
              !NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty else { return reply([]) }
        // One question at a time, so a waiting permission prompt stays single.
        guard !asking.contains(appID) else { return }
        asking.insert(appID)
        Self.run(Self.tabScript(name)) { [weak self] output, succeeded in
            self?.asking.remove(appID)
            guard succeeded else { return reply(nil) }
            reply(output.components(separatedBy: "\u{1E}").compactMap { line in
                let fields = line.components(separatedBy: "\u{1F}")
                guard fields.count == 3 else { return nil }
                return BrowserTab(title: fields[1], url: fields[2], isFront: fields[0].hasSuffix("1"))
            })
        }
    }

    public func cover(at url: URL, reply: @escaping @MainActor (Artwork) -> Void) {
        fetch(url, id: url.absoluteString, done: reply)
    }

    /// A cover from the site's own picture server, with no cookies, and from
    /// nowhere else.
    private func fetch(_ url: URL, id: String, done: @escaping @MainActor (Artwork) -> Void) {
        if cover?.id == id, let cover { return done(cover) }
        guard url.scheme == "https", let host = url.host,
              Self.artworkHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return }
        Task { [weak self] in
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            guard let (data, _) = try? await session.data(from: url), data.count < 3_000_000 else { return }
            let artwork = Artwork(id: id, data: data)
            self?.cover = artwork
            done(artwork)
        }
    }

    /// Tabs on other sites are filtered out inside the browser.
    private static func tabScript(_ browser: String) -> String {
        let current = browser == "Safari" ? "current tab" : "active tab"
        let title = browser == "Safari" ? "name" : "title"
        let wanted = BrowserMedia.sites.map { "address contains \"\($0)\"" }.joined(separator: " or ")
        return """
        tell application "\(browser)"
            set found to ""
            set gap to character id 31
            set lineEnd to character id 30
            repeat with aWindow in windows
                set onTop to ""
                try
                    set onTop to URL of \(current) of aWindow
                end try
                repeat with aTab in tabs of aWindow
                    try
                        set address to URL of aTab
                        if \(wanted) then
                            set flag to "0"
                            if address is onTop then set flag to "1"
                            set found to found & flag & gap & (\(title) of aTab) & gap & address & lineEnd
                        end if
                    end try
                end repeat
            end repeat
            return found
        end tell
        """
    }

    private static func script(for player: String, coverFile: String) -> String {
        let artwork = player == "Music" ? """
                set art to "no"
                try
                    set coverData to raw data of artwork 1 of current track
                    set handle to open for access coverFile with write permission
                    set eof handle to 0
                    write coverData to handle
                    close access handle
                    set art to "yes"
                end try
            """ : """
                set art to artwork url of current track
            """
        return """
        set coverFile to POSIX file "\(coverFile)"
        tell application "\(player)"
            if player state is stopped then return ""
            set gap to character id 31
        \(artwork)
            return (player state as string) & gap & (name of current track) & gap & (artist of current track) ¬
                & gap & ((duration of current track) as string) & gap & (player position as string) & gap & art
        end tell
        """
    }

    private static func run(_ source: String, reply: @escaping @MainActor (String, Bool) -> Void) {
        let script = Process()
        let output = Pipe()
        script.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        script.arguments = ["-e", source]
        script.standardOutput = output
        script.standardError = FileHandle.nullDevice
        // Drained as it arrives, so a long answer cannot fill the pipe and stall.
        let answer = Task.detached { output.fileHandleForReading.readDataToEndOfFile() }
        script.terminationHandler = { finished in
            let succeeded = finished.terminationStatus == 0
            Task { @MainActor in
                reply(String(decoding: await answer.value, as: UTF8.self), succeeded)
            }
        }
        if (try? script.run()) == nil {
            try? output.fileHandleForWriting.close()
            reply("", false)
        }
    }
}
