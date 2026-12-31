#if RIM_DEBUG_HOOKS
import AppKit
import SwiftUI
import RimCore
import RimModules

/// A clock that never fires, for drawing a single picture of a state.
@MainActor
private final class StoppedClock: Scheduling {
    func repeating(every interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Lease { Lease {} }
    func after(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Lease { Lease {} }
}

/// Draws island states, the panel and the history to a PNG with no window,
/// permissions or display. Command line only, and absent from release builds.
@MainActor
public enum SnapshotRenderer {
    private enum Pose { case rest, curious, peek, open(IslandBrain.Tab) }

    /// A made-up cover: a sun setting behind a hill.
    static func sampleArtwork(_ id: String, top: NSColor, bottom: NSColor) -> Artwork {
        let side = 240
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                             colors: [bottom.cgColor, top.cgColor] as CFArray, locations: nil)!
        context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: side), options: [])
        context.setFillColor(CGColor(red: 1, green: 0.93, blue: 0.75, alpha: 1))
        context.fillEllipse(in: CGRect(x: 70, y: 70, width: 100, height: 100))
        context.setFillColor(CGColor(red: 0.12, green: 0.08, blue: 0.2, alpha: 1))
        context.fillEllipse(in: CGRect(x: -80, y: -190, width: 400, height: 290))
        let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        return Artwork(id: id, data: data)
    }

    static func sampleTrack(_ title: String = "Golden Hour", top: NSColor = .systemOrange,
                            bottom: NSColor = .systemPink) -> NowPlaying {
        NowPlaying(title: title, artist: "Example Artist", isPlaying: true, source: "Spotify",
                   appID: "com.spotify.client", duration: 214, position: 71, measured: Date(),
                   artwork: sampleArtwork(title, top: top, bottom: bottom))
    }

    private static let song = IslandContent.media(sampleTrack())
    private static let browser = IslandContent.media(NowPlaying(
        title: "Safari", artist: "Playing sound", isPlaying: true, source: "Safari",
        appID: "com.apple.Safari", isBare: true))
    static let focus = LiveActivity(id: "focus", title: "Focus 17:42", progress: 0.29)

    private static let poses: [(String, IslandContent, Pose)] = [
        ("rest", .idle, .rest),
        ("music", song, .rest),
        ("focus", .activity(title: "Focus 17:42", progress: 0.29), .rest),
        ("curious", .idle, .curious),
        ("volume", .hud(HUDState(kind: .volume, level: 0.6, text: "Volume")), .peek),
        ("track", song, .peek),
        ("home", song, .open(.home)),
        ("sound", song, .open(.sound)),
        ("shelf", .idle, .open(.shelf)),
        ("clips", .idle, .open(.clips)),
        ("split", song, .rest),
        ("headphones", song, .curious),
        ("browser", browser, .open(.home)),
        ("charging", .hud(HUDState(kind: .charging, level: 0.8, text: "Charging 80%")), .peek),
        ("quiet", .idle, .open(.home)),
        ("jump", .idle, .open(.jump)),
        ("pet", .idle, .rest),
        ("peekaboo", .idle, .curious),
        ("dancing", song, .curious),
    ]

    /// What a click on the pet brings up.
    static let petMenu = PetBubble("What shall we do?", pages: [
        .init("Play", PetTrick.games), .init("Care", PetTrick.care), .init("Tricks", PetTrick.tricks),
        .init("Help", choices: [.init("Focus 25", "timer", .focus(25)), .init("Stay awake", "cup.and.saucer.fill", .toggleKeepAwake),
                                .init("Clipboard", "doc.on.clipboard", .showClips),
                                .init("Follow me", "cursorarrow.motionlines", .trick(.follow)),
                                .init("Climb up", "arrow.up.to.line", .trick(.climb)), .init("Go home", "house.fill", .stayHome)]),
    ])

    static var samplePanel: PanelData {
        var data = PanelData()
        data.scene = .deepWork
        data.nowPlaying = sampleTrack()
        data.pet = .cat
        data.outfit = .bow
        data.jump = sampleJump
        data.canControlPlayer = true
        data.cpu = 0.23
        data.battery = BatteryState(level: 0.8, isCharging: true, onPower: true)
        data.keepingAwake = true
        data.apps = [
            AudioApp(id: "a", name: "Music", volume: 0.45, isPlaying: true, status: .adjusted),
            AudioApp(id: "b", name: "Browser", volume: 1.4, isPlaying: true, status: .listening),
            AudioApp(id: "c", name: "Video Calls", volume: 1, isPlaying: true, status: .leftAlone),
        ]
        data.outputs = [SoundOutput(id: "a", name: "AirPods Pro", kind: .wireless, isCurrent: true),
                        SoundOutput(id: "b", name: "MacBook Air Speakers", kind: .builtIn)]
        data.canSnap = true
        data.canRestore = true
        data.hasFocusTimer = true
        data.focus = "Focus 17:42"
        data.clips = [PanelData.Clip(preview: "An address worth keeping", isPinned: true),
                      PanelData.Clip(preview: "https://example.com/article?id=42")]
        data.files = [PanelData.File(url: URL(fileURLWithPath: "/tmp/Quarterly report.pdf"))]
        data.features = [
            PanelData.Feature(id: ModuleID("a"), title: "Island HUD", isOn: true),
            PanelData.Feature(id: ModuleID("b"), title: "Window Snapper", isOn: true,
                              note: "Needs permission", needs: [.accessibility]),
            PanelData.Feature(id: ModuleID("c"), title: "Drop to Windows", isOn: false),
        ]
        return data
    }

    /// Today, with a full day of it.
    static var sampleDay: PanelData {
        var data = samplePanel
        func at(_ minutes: Double) -> Date { Date(timeIntervalSinceNow: minutes * 60) }
        data.events = [
            CalendarEvent(id: "1", title: "Design review", start: at(-8), end: at(22), call: URL(string: "https://meet.google.com/abc")),
            CalendarEvent(id: "2", title: "Lunch with a friend from the climbing gym", start: at(95), end: at(155)),
            CalendarEvent(id: "3", title: "Standup", start: at(240), end: at(255), call: URL(string: "https://zoom.us/j/1")),
            CalendarEvent(id: "4", title: "Dentist", start: at(400), end: at(430)),
        ]
        data.todos = [Todo("Send the invoice"), Todo("Book train tickets for the long weekend away"),
                      Todo("Water the plants", doneAt: Date()), Todo("Call home", doneAt: Date())]
        data.note = "Idea: a tiny door in the wall"
        data.bond = {
            var bond = PetBond()
            for day in 0..<6 { _ = bond.grow(by: 20, on: Date(timeIntervalSinceNow: Double(day - 6) * 86_400)) }
            return bond
        }()
        data.features = [PanelData.Feature(id: IslandHUD.id, title: IslandHUD.title, isOn: true),
                         PanelData.Feature(id: Agenda.id, title: Agenda.title, isOn: true, note: "Needs permission", needs: [.calendar]),
                         PanelData.Feature(id: Reminders.id, title: Reminders.title, isOn: true),
                         PanelData.Feature(id: ClipboardVault.id, title: ClipboardVault.title, isOn: false)]
        return data
    }

    static var sampleJump: JumpList {
        let claude = "com.anthropic.claudefordesktop"
        return JumpList(
            recent: [AppRef(bundleID: "com.apple.finder", name: "Finder"),
                     AppRef(bundleID: "com.apple.Safari", name: "Safari"),
                     AppRef(bundleID: "com.apple.Terminal", name: "Terminal"),
                     AppRef(bundleID: "com.apple.Notes", name: "Notes")],
            tools: [AITool(name: "Claude", bundleID: claude, isRunning: true),
                    AITool(name: "ChatGPT", bundleID: "com.openai.codex"),
                    AITool(name: "Grok", web: URL(string: "https://grok.com")),
                    AITool(name: "Gemini", web: URL(string: "https://gemini.google.com"))],
            sessions: [CodingSession(id: "1", agent: .claude, folder: "/Users/sample/website", updated: Date(),
                                     canResume: true),
                       CodingSession(id: "2", agent: .claude, folder: "/Users/sample/game",
                                     updated: Date(timeIntervalSinceNow: -5400), canResume: true),
                       CodingSession(id: "3", agent: .codex, folder: "/Users/sample/notes-app",
                                     updated: Date(timeIntervalSinceNow: -200_000))])
    }

    static var sampleHistory: ClipPicker {
        var picker = ClipPicker(items: [
            ClipPicker.Item(text: "An address worth keeping", isPinned: true),
            ClipPicker.Item(text: "https://example.com/article?id=42"),
            ClipPicker.Item(text: "Meeting moved to Thursday at 3"),
            ClipPicker.Item(text: "func greet(name: String) {\n    print(name)\n}"),
        ])
        _ = picker.press(.down)
        return picker
    }

    private static func island(_ content: IslandContent, _ pose: Pose, hasNotch: Bool,
                               accent: AccentTheme, beside: LiveActivity? = nil,
                               isQuiet: Bool = false) -> some View {
        let brain = IslandBrain(scheduler: StoppedClock())
        let stage = IslandStage()
        stage.data = samplePanel
        if case .media(let track) = content {
            stage.data.nowPlaying = track
            stage.data.canControlPlayer = !track.isBare
        }
        if isQuiet { stage.data.nowPlaying = nil }
        stage.pet = stage.data.pet
        stage.accent = accent
        stage.hasNotch = hasNotch
        stage.notchWidth = hasNotch ? 179 : IslandGeometry.virtualNotchWidth
        stage.barHeight = hasNotch ? 32 : 24
        brain.show(content, beside: beside)
        brain.dismiss()
        switch pose {
        case .rest: break
        case .curious: brain.pointerMoved(to: .near)
        case .peek:
            brain.show(.idle)
            brain.show(content, beside: beside)
        case .open(let tab):
            brain.click()
            brain.tab = tab
        }
        let layout = stage.layout(brain)
        return IslandRoot(brain: brain, stage: stage) { _ in }
            .environment(\.islandIsStill, true)
            .frame(width: IslandLayout.openWidth + 60, height: layout.size.height + 22)
    }

    /// The open island with this data, moving, for a real window.
    static func look(_ data: PanelData, tab: IslandBrain.Tab, plays: Bool) -> some View {
        let brain = IslandBrain(scheduler: StoppedClock()), stage = IslandStage()
        stage.data = data
        if !plays { stage.data.nowPlaying = nil }
        stage.pet = data.pet
        stage.outfit = data.outfit
        stage.accent = data.accent
        stage.notchWidth = 179
        brain.show(plays ? .media(sampleTrack()) : .idle)
        brain.click()
        brain.tab = tab
        return IslandRoot(brain: brain, stage: stage) { _ in }
            .frame(width: IslandLayout.openWidth + 60, height: stage.layout(brain).size.height + 22)
    }

    /// The island as it goes about its day.
    static func states() -> [AnyView] {
        func make(_ content: IslandContent, beside: LiveActivity? = nil, _ change: (IslandBrain) -> Void = { _ in }) -> AnyView {
            let clock = StoppedClock()
            let brain = IslandBrain(scheduler: clock), stage = IslandStage()
            stage.data = samplePanel
            stage.data.nowPlaying = nil
            stage.pet = .cat
            stage.notchWidth = 179
            brain.show(content, beside: beside)
            change(brain)
            return AnyView(IslandRoot(brain: brain, stage: stage) { _ in }
                .frame(width: 560, height: stage.layout(brain).size.height + 22))
        }
        let song = IslandContent.media(sampleTrack())
        return [
            make(.hud(HUDState(kind: .meeting, text: "Design review", link: URL(string: "https://zoom.us/j/1")))),
            make(.hud(HUDState(kind: .device, level: 0.8, text: "AirPods Pro", symbol: "airpodspro"))),
            make(.hud(HUDState(kind: .brightness, level: 0.6, text: "Brightness"))),
            make(.activity(title: "Standup in 5m", progress: 0.5)) { $0.dismiss() },
            make(.idle),
            make(.activity(title: "Focus 17:42", progress: 0.35)) { $0.dismiss() },
            make(song, beside: LiveActivity(id: "f", title: "Focus 17:42", progress: 0.35)) { $0.dismiss() },
            make(.idle) { $0.pointerMoved(to: .near) },
            make(song),
            make(.hud(HUDState(kind: .volume, level: 0.6, text: "Volume"))),
            make(.idle) { $0.click() },
        ]
    }

    /// The open island playing this track.
    public static func write(track: NowPlaying, to path: String) -> Bool {
        _ = NSApplication.shared
        if let appID = track.appID { IconStore.shared.loadNow(appID) }
        let renderer = ImageRenderer(content: island(.media(track), .open(.home), hasNotch: true, accent: .aurora))
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }

    /// `scene` is one island state, "all" island states, "panel" or "history".
    public static func write(to path: String, scene: String = "all", hasNotch: Bool = true,
                             accent: AccentTheme = .aurora) -> Bool {
        _ = NSApplication.shared
        let view: AnyView
        if scene == "history" {
            view = AnyView(HistoryView(picker: sampleHistory, accent: accent) { _ in })
        } else if scene == "panel" {
            var data = samplePanel
            data.accent = accent
            view = AnyView(PanelView(data: data) { _ in })
        } else {
            let chosen = scene == "all" ? poses : poses.filter { $0.0 == scene }
            guard !chosen.isEmpty else { return false }
            view = AnyView(VStack(spacing: 6) {
                ForEach(chosen, id: \.0) { name, content, pose in
                    ZStack(alignment: .bottomLeading) {
                        Color(red: 0.36, green: 0.52, blue: 0.66)
                        island(content, pose, hasNotch: hasNotch, accent: accent,
                               beside: name == "split" ? focus : nil, isQuiet: name == "quiet")
                        Text(name).font(.caption).foregroundStyle(.white).padding(4)
                    }
                    .fixedSize()
                }
            })
        }
        let jump = sampleJump
        for appID in jump.recent.map(\.bundleID) + jump.tools.compactMap(\.bundleID) + ["com.apple.Safari"] {
            IconStore.shared.loadNow(appID)
        }
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
}
#endif
