import Foundation
import RimCore

/// What the Mac's now-playing service holds to be current.
public struct MediaItem: Equatable, Sendable {
    public var appID: String
    public var title: String
    public var artist: String
    public var isPlaying: Bool
    public var duration: Double?
    public var position: Double?
    public var artworkID: String?
    /// The picture itself, sent the first time only.
    public var artwork: Data?

    public init(appID: String, title: String, artist: String = "", isPlaying: Bool, duration: Double? = nil,
                position: Double? = nil, artworkID: String? = nil, artwork: Data? = nil) {
        self.appID = appID
        self.title = title
        self.artist = artist
        self.isPlaying = isPlaying
        self.duration = duration
        self.position = position
        self.artworkID = artworkID
        self.artwork = artwork
    }

    public enum Message: Equatable, Sendable {
        case ready, nothing
        case item(MediaItem)
    }

    /// One line from the helper. Nil for anything it should not have said.
    public static func parse(_ line: Data) -> Message? {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return nil }
        if object["ready"] as? Bool == true { return .ready }
        if object["none"] as? Bool == true { return .nothing }
        guard let app = object["app"] as? String, let title = object["title"] as? String, !title.isEmpty,
              let isPlaying = object["playing"] as? Bool else { return nil }
        return .item(MediaItem(appID: app, title: title, artist: object["artist"] as? String ?? "",
                               isPlaying: isPlaying, duration: object["duration"] as? Double,
                               position: object["position"] as? Double, artworkID: object["artID"] as? String,
                               artwork: (object["art"] as? String).flatMap { Data(base64Encoded: $0) }))
    }
}

@MainActor
public protocol MediaCenter: AnyObject {
    /// Passes on each message as it comes. `failed` if the service cannot be had.
    func observe(_ heard: @escaping @MainActor (MediaItem.Message) -> Void,
                 failed: @escaping @MainActor () -> Void) -> Lease
    func send(_ command: PlayerCommand)
    /// What to call an app.
    func name(of appID: String) -> String
}
