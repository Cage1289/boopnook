import Foundation

/// One open browser tab.
public struct BrowserTab: Equatable, Sendable {
    public var title: String
    public var url: String
    /// On top in its window.
    public var isFront: Bool
    public init(title: String, url: String, isFront: Bool = false) {
        self.title = title
        self.url = url
        self.isFront = isFront
    }
}

/// Names what a browser is playing from its tabs, for a short list of sites.
public enum BrowserMedia {
    public static let browsers = ["com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome"]
    /// Only addresses containing one of these ever leave the browser.
    public static let sites = ["youtube.com/", "open.spotify.com/", "soundcloud.com/"]

    public struct Found: Equatable, Sendable {
        public var title: String
        public var artist: String
        public var cover: URL?
    }

    /// The one tab that can be what is heard. None when it could be either of
    /// two, since a wrong title is worse than none.
    public static func pick(_ tabs: [BrowserTab]) -> Found? {
        let playable = tabs.compactMap { tab in read(tab).map { (isFront: tab.isFront, found: $0) } }
        if playable.count == 1 { return playable[0].found }
        let front = playable.filter(\.isFront)
        return front.count == 1 ? front[0].found : nil
    }

    /// What one tab says it holds, if it is a player at all.
    static func read(_ tab: BrowserTab) -> Found? {
        guard let url = URL(string: tab.url), let host = url.host?.lowercased() else { return nil }
        var title = tab.title
        // Sites put an unread count first.
        if let count = title.range(of: #"^\(\d+\+?\) "#, options: .regularExpression) { title.removeSubrange(count) }
        func without(_ suffix: String) -> String? {
            title.hasSuffix(suffix) && title.count > suffix.count ? String(title.dropLast(suffix.count)) : nil
        }
        let video = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
        switch host {
        case "www.youtube.com", "youtube.com", "m.youtube.com":
            let isShort = url.path.hasPrefix("/shorts/") || url.path.hasPrefix("/live/")
            guard url.path == "/watch" || isShort, let name = without(" - YouTube") else { return nil }
            return Found(title: name, artist: "YouTube", cover: thumbnail(video ?? url.lastPathComponent))
        case "music.youtube.com":
            guard url.path == "/watch",
                  let name = without(" - YouTube Music") ?? without(" | YouTube Music") else { return nil }
            return Found(title: name, artist: "YouTube Music", cover: thumbnail(video))
        case "open.spotify.com":
            // "Song • Artist" only while a song is loaded.
            let parts = title.components(separatedBy: " • ")
            return parts.count == 2 ? Found(title: parts[0], artist: parts[1]) : nil
        case "soundcloud.com":
            // "Stream Song by Artist | Listen online …"
            guard let head = title.components(separatedBy: " | ").first,
                  let by = head.range(of: " by ", options: .backwards) else { return nil }
            var name = String(head[..<by.lowerBound])
            if name.hasPrefix("Stream ") { name.removeFirst(7) }
            return Found(title: name, artist: String(head[by.upperBound...]))
        default:
            return nil
        }
    }

    private static func thumbnail(_ video: String?) -> URL? {
        guard let video, video.count == 11,
              video.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(video)/mqdefault.jpg")
    }
}
