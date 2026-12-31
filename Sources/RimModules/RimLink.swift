import Foundation
import RimCore

/// What a `boopnook://` address asks for. Any web page can offer one, so there is
/// nothing here that opens, reads, sends or deletes.
public enum RimLink: Equatable, Sendable {
    case focus(minutes: Int), endFocus
    case scene(RimScene)
    case awake(Bool?)
    case todo(String)
    case pet(PetTrick)
    case open(IslandBrain.Tab)
    case settings

    /// The second is from before the app was renamed.
    static let schemes = ["boopnook", "rim"]

    public static func parse(_ url: URL) -> RimLink? {
        guard let scheme = url.scheme?.lowercased(), schemes.contains(scheme), let verb = url.host?.lowercased() else { return nil }
        let word = url.pathComponents.first { $0 != "/" }?.lowercased()
        switch verb {
        case "focus":
            if word == "stop" { return .endFocus }
            guard let word else { return .focus(minutes: 25) }
            guard let minutes = Int(word), (1...240).contains(minutes) else { return nil }
            return .focus(minutes: minutes)
        case "scene":
            return RimScene.all.first { $0.id == word }.map(RimLink.scene)
        case "awake":
            switch word {
            case nil, "toggle": return .awake(nil)
            case "on": return .awake(true)
            case "off": return .awake(false)
            default: return nil
            }
        case "todo":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            guard let text = items?.first(where: { $0.name == "text" })?.value,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return .todo(String(text.prefix(TodoList.textLimit)))
        case "pet":
            return PetTrick.allCases.first { $0.rawValue.lowercased() == word }.map(RimLink.pet)
        case "open":
            // The mirror would switch the camera on.
            return IslandBrain.Tab.pages.first { $0.rawValue == word }.map(RimLink.open)
        case "settings": return .settings
        default: return nil
        }
    }

    /// For the list in Settings.
    public static let examples: [(address: String, does: String)] = [
        ("boopnook://focus/25", "Start a focus session"), ("boopnook://focus/stop", "End it"),
        ("boopnook://scene/deep-work", "Start or end a scene: deep-work, present, breather"),
        ("boopnook://awake/on", "Keep the display awake: on, off or toggle"),
        ("boopnook://todo?text=Buy%20milk", "Add a to-do"),
        ("boopnook://pet/ball", "Play a game or do a trick"),
        ("boopnook://open/today", "Open a page: home, today, jump, sound, shelf, clips"),
    ]
}
