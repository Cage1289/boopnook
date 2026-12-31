#if RIM_DEBUG_HOOKS
import AppKit
import RimCore
import RimModules
import RimSystem

/// Opens the real island on this screen and uses its Today page as a person
/// would, on a list that is kept nowhere. Command line only.
@MainActor
public enum IslandCheck {
    @MainActor private final class Desk {
        var todos: [Todo] = []
        var note = ""
        var lines: [String] = []
        var failed = false
        func expect(_ holds: Bool, _ text: String) {
            lines.append((holds ? "ok    " : "FAIL  ") + text)
            if !holds { failed = true }
        }
    }

    public static func run(into folder: String, displays: ScreenProviding, scheduler: Scheduling,
                           finished: @escaping @MainActor (Bool) -> Void) {
        NSApplication.shared.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let desk = Desk(), front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        // The pointer is left out of it: someone may be using the Mac.
        let island = IslandWindow(displays: displays, scheduler: scheduler, pet: { .cat }, data: {
            var data = PanelData()
            (data.pet, data.todos, data.note) = (.cat, desk.todos, desk.note)
            return data
        }, perform: { action in
            switch action {
            case .addTodo(let text): desk.todos.append(Todo(text))
            case .toggleTodo(let id):
                guard let index = desk.todos.firstIndex(where: { $0.id == id }) else { return }
                desk.todos[index].doneAt = desk.todos[index].isDone ? nil : Date()
            case .writeNote(let text): desk.note = text
            default: break
            }
        }, tracksPointer: false, greets: false)
        let window = island.window
        window.sharingType = .readOnly
        island.setHidden(false)

        func press(_ characters: String, code: UInt16 = 0xFF) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
                window.sendEvent(event)
            }
        }
        func type(_ text: String) { for letter in text { press(String(letter)) } }
        /// Measured from the open island's top left corner.
        func click(_ x: CGFloat, _ y: CGFloat) {
            let left = (window.frame.width - IslandLayout.openWidth) / 2
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: left + x, y: window.frame.height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
        }
        func picture(_ name: String) {
            guard let image = IslandFilm.composite(window) else { return }
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            try? data?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }

        let steps: [(TimeInterval, @MainActor () -> Void)] = [
            (2.0, { island.open(.today) }),
            (0.9, {
                desk.expect(window.isKeyWindow, "the shortcut's page takes the keyboard")
                desk.expect(window.firstResponder is NSTextView, "ready to type at once")
                type("Buy milk")
                press("\r", code: 36)
            }),
            (0.4, {
                desk.expect(desk.todos.map(\.text) == ["Buy milk"], "Return adds it: \(desk.todos.map(\.text))")
                type("Tea")
                press("\r", code: 36)
            }),
            (0.5, {
                desk.expect(desk.todos.count == 2, "and is ready for the next")
                picture("todos")
                click(265, 115)
            }),
            (0.5, {
                desk.expect(desk.todos.first?.isDone == true, "a click ticks it off")
                click(339, 53)
            }),
            (0.5, { click(377, 140) }),
            (0.4, { type("a tiny door") }),
            (1.3, {
                desk.expect(desk.note == "a tiny door", "the note takes typing, across a refresh: \(desk.note)")
                desk.expect(island.brain.mode == .open, "typing keeps it open")
                picture("note")
                press("\u{1b}", code: 53)
            }),
            (0.6, {
                desk.expect(island.brain.mode == .rest, "Escape shuts it")
                desk.expect(!window.isKeyWindow, "and gives the keyboard back")
                desk.expect(window.isVisible, "the island is still there")
                desk.expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "the app in front never changed")
                picture("after")
                island.open(.today)
            }),
            (0.9, { press("\u{1b}", code: 53) }),
            (0.6, {
                desk.expect(island.brain.mode == .rest, "Escape works from the to-do field too")
                desk.expect(!window.isKeyWindow, "keyboard given back again")
                island.close()
                let report = desk.lines.joined(separator: "\n") + "\n"
                try? report.write(toFile: "\(folder)/report.txt", atomically: true, encoding: .utf8)
                print(report)
                finished(!desk.failed)
            }),
        ]
        var due = DispatchTime.now()
        for (wait, act) in steps {
            due = due + wait
            DispatchQueue.main.asyncAfter(deadline: due) { MainActor.assumeIsolated { act() } }
        }
    }
}
#endif
