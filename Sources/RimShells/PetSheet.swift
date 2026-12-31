#if RIM_DEBUG_HOOKS
import AppKit
import SwiftUI
import RimModules

/// Every pet in every pose, drawn by a real window off screen and saved. Command
/// line only.
@MainActor
public enum PetSheet {
    public static func write(into folder: String, only: [String] = [], finished: @escaping @MainActor () -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let poses = PetPose.allCases.filter { only.isEmpty || only.contains($0.rawValue) || (only.first == "toys" && $0 == .sit) }
        let wearing = only.compactMap(Outfit.init).filter { $0 != .none }
        let named = only.compactMap(PetKind.init)
        let pets = named.isEmpty ? [PetKind.cat, .dog, .bunny] : named
        let columns = min(9, poses.count)
        let rows = (poses.count + columns - 1) / columns
        let cell = CGSize(width: PetRig.canvas.width, height: PetRig.canvas.height + 14)
        let size = only.first == "toys" ? CGSize(width: 400, height: cell.height * 3)
            : CGSize(width: cell.width * CGFloat(columns), height: cell.height * CGFloat(rows * pets.count))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: CGRect(origin: .zero, size: size))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(red: 0.36, green: 0.52, blue: 0.66, alpha: 1).cgColor
        window.contentView = content
        var rigs: [(PetRig, PetPose)] = []
        for (p, pet) in pets.enumerated() {
            for (index, pose) in poses.enumerated() {
                let x = CGFloat(index % columns) * cell.width
                let y = size.height - CGFloat(p * rows + index / columns + 1) * cell.height
                let rig = PetRig(pet: pet)
                if !wearing.isEmpty {
                    rig.dress = PetDress(outfit: wearing[(p + index) % wearing.count],
                                         tint: AccentTheme.allCases[(p + index) % AccentTheme.allCases.count])
                }
                // Cut off where the pet's own window would cut it off.
                let pane = NSView(frame: CGRect(origin: CGPoint(x: x, y: y + 14), size: PetRig.canvas))
                pane.wantsLayer = true
                pane.layer?.masksToBounds = true
                pane.addSubview(rig)
                content.addSubview(pane)
                let label = NSTextField(labelWithString: pose.rawValue)
                label.font = .systemFont(ofSize: 10)
                label.textColor = .white
                label.frame = CGRect(x: x + 4, y: y, width: cell.width - 8, height: 14)
                content.addSubview(label)
                rigs.append((rig, pose))
            }
        }
        // The toys, along the bottom of the sheet's last cell row.
        var toys: [ToyWindow] = []
        let kinds: [(PetPlay.Kind, PetKind)] = [(.ball, .dog), (.ball, .cat), (.treat, .fox), (.treat, .panda),
                                                (.treat, .hamster), (.butterfly, .cat)]
        if only.first == "toys" {
            for (index, (kind, pet)) in kinds.enumerated() {
                let toy = ToyWindow(kind, pet: pet, accent: .aurora)
                if let view = toy.window.contentView {
                    view.setFrameOrigin(CGPoint(x: CGFloat(index) * 64 + 10, y: 10))
                    content.addSubview(view)
                }
                toys.append(toy)
            }
        }
        window.orderFrontRegardless()
        @MainActor func keep(_ name: String) {
            guard let image = IslandFilm.composite(window),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                return print("could not capture \(name)")
            }
            try? data.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
        }
        @MainActor func after(_ seconds: TimeInterval, _ act: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { act() } }
        }
        after(0.4) {
            for (rig, pose) in rigs { rig.show(pose, facing: 1, animated: false) }
            // Some of them are little stories: a picture at each turn.
            for (name, time) in [("start", 0.2), ("a", 0.4), ("b", 0.75), ("c", 1.3), ("d", 2.1), ("e", 3), ("f", 3.6)] { after(time) { keep(name) } }
            after(3.8) {
                // Turned the other way.
                for (rig, pose) in rigs { rig.show(pose, facing: -1, animated: false) }
                after(0.4) {
                    keep("left")
                    window.close()
                    finished()
                }
            }
        }
    }
}

/// The panel and the open island in every theme, drawn by real windows off
/// screen. Command line only.
@MainActor
public enum LookSheet {
    private final class Forgetful: PreferenceStore {
        func string(_ key: String) -> String? { nil }
        func set(_ value: String, for key: String) {}
    }

    public static func write(into folder: String, finished: @escaping @MainActor () -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let pets = PetKind.allCases.filter { $0 != .eyes }, outfits = Outfit.allCases
        func data(_ index: Int, _ theme: AccentTheme) -> PanelData {
            var data = SnapshotRenderer.samplePanel
            data.accent = theme
            data.pet = pets[index % pets.count]
            data.outfit = outfits[(index + 1) % outfits.count]
            data.scene = nil
            return data
        }
        var windows: [(String, NSWindow)] = []
        func show(_ name: String, _ view: some View, _ size: CGSize) {
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .topLeading))
            host.sizingOptions = []
            window.contentView = host
            window.orderFrontRegardless()
            windows.append((name, window))
        }
        let themes = Array(AccentTheme.allCases.enumerated())
        for half in 0..<2 {
            show("panels\(half + 1)", HStack(alignment: .top, spacing: 12) {
                ForEach(themes[half * 5..<half * 5 + 5], id: \.element) { index, theme in
                    PanelView(data: data(index, theme), opened: index) { _ in }.fixedSize()
                }
            }.padding(12).background(Color(white: 0.5)), CGSize(width: 372 * 5 + 12, height: 700))
        }
        show("islands", LazyVGrid(columns: [GridItem(.fixed(560)), GridItem(.fixed(560))], spacing: 8) {
            ForEach(themes, id: \.element) { index, theme in
                SnapshotRenderer.look(data(index, theme), tab: index % 2 == 0 ? .home : .jump, plays: index % 4 == 1)
            }
        }.padding(10).background(Color(red: 0.55, green: 0.62, blue: 0.7)), CGSize(width: 1140, height: 1330))
        show("states", HStack(spacing: 0) {
            ForEach([Color(red: 0.93, green: 0.95, blue: 0.98), Color(red: 0.2, green: 0.24, blue: 0.34)], id: \.self) { wall in
                VStack(spacing: 14) {
                    ForEach(Array(SnapshotRenderer.states().enumerated()), id: \.offset) { _, view in view }
                }
                .padding(.bottom, 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(wall)
            }
        }, CGSize(width: 1160, height: 1240))
        var off = SnapshotRenderer.sampleDay, asking = SnapshotRenderer.sampleDay, empty = SnapshotRenderer.sampleDay
        (off.events, off.todos) = (nil, nil)
        (asking.events, asking.needsCalendar, asking.accent) = (nil, true, .sakura)
        (empty.events, empty.todos, empty.accent) = ([], [], .candy)
        let day = SnapshotRenderer.sampleDay
        let pages: [(PanelData, IslandBrain.Tab, Bool)] = [
            (day, .today, false), (off, .today, false), (asking, .today, false), (empty, .today, false),
            (day, .sound, false), (day, .home, true), (day, .shelf, false), (day, .home, false), (day, .mirror, false),
        ]
        show("day", LazyVGrid(columns: [GridItem(.fixed(590)), GridItem(.fixed(590))], spacing: 8) {
            ForEach(Array(pages.enumerated()), id: \.offset) { _, page in
                SnapshotRenderer.look(page.0, tab: page.1, plays: page.2)
            }
        }.padding(10).background(Color(red: 0.55, green: 0.62, blue: 0.7)), CGSize(width: 1200, height: 1330))
        let desk = SettingsStage(), choices = Preferences(store: Forgetful())
        desk.data = SnapshotRenderer.sampleDay
        choices.bond = desk.data.bond
        choices.outfit = .bow
        for page in SettingsView.Page.allCases {
            show("settings-\(page.rawValue.lowercased())", SettingsView(
                stage: desk, preferences: choices, displays: [("a", "Built-in Retina Display")],
                shortcuts: [("Write a to-do", "⌃⌥⌘T"), ("Clipboard history", "⌃⌥⌘V")], version: "0.1.0", page: page,
                send: { _ in }, setLogin: { _ in }, setDisplay: { _ in }), CGSize(width: 520, height: 560))
        }
        let sweet = Preferences(store: Forgetful())
        sweet.accent = .sakura
        sweet.pet = .bunny
        show("welcome", HStack(alignment: .top, spacing: 20) {
            WelcomeView(stage: desk, preferences: choices, send: { _ in }, setLogin: { _ in }, done: {})
            WelcomeView(stage: desk, preferences: sweet, send: { _ in }, setLogin: { _ in }, done: {})
        }, CGSize(width: 900, height: 700))
        show("menu", VStack(spacing: 0) {
            ForEach([AccentTheme.aurora, .sakura], id: \.self) { theme in
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { page in
                        PetBubbleView(bubble: SnapshotRenderer.petMenu, accent: theme, pet: pets[page + (theme == .sakura ? 3 : 0)], opened: page)
                    }
                }
            }
        }.background(Color(red: 0.36, green: 0.52, blue: 0.66)), CGSize(width: 268 * 4, height: 440))
        let burst = Confetti.burst(from: NSPoint(x: -9000, y: -8000), theme: .candy)
        burst?.sharingType = .readOnly
        burst?.backgroundColor = NSColor(white: 0.25, alpha: 1)
        let thinkers = NSWindow(contentRect: CGRect(x: -9000, y: -9000, width: 540, height: 116), styleMask: .borderless,
                                backing: .buffered, defer: false)
        thinkers.isReleasedWhenClosed = false
        thinkers.backgroundColor = NSColor(red: 0.36, green: 0.52, blue: 0.66, alpha: 1)
        for (index, thought) in PetRig.Thought.allCases.enumerated() {
            let rig = PetRig(pet: pets[index + 2])
            rig.setFrameOrigin(NSPoint(x: CGFloat(index) * 108, y: 0))
            thinkers.contentView?.addSubview(rig)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { rig.think(thought) } }
        }
        thinkers.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
            MainActor.assumeIsolated {
                for (name, window) in [("confetti", burst), ("thoughts", thinkers)] {
                    guard let window, let image = IslandFilm.composite(window) else { continue }
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: folder + "/\(name).png"))
                }
                thinkers.close()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated {
                for (name, window) in windows {
                    if let image = IslandFilm.composite(window),
                       let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
                    }
                    window.close()
                }
                finished()
            }
        }
    }
}
#endif
