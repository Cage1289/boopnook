// The island's Today page: what is next, what is left to do, and a scrap of
// paper. Beside it, the mirror.
import AppKit
import SwiftUI
import RimCore
import RimModules
import RimSystem

struct TodayPage: View {
    let data: PanelData
    let accent: AccentTheme
    let perform: @MainActor (PanelAction) -> Void

    private enum Sheet { case todos, note }
    @State private var sheet = Sheet.todos

    var body: some View {
        if data.isPrivate {
            hint("Hidden while you share").frame(maxWidth: .infinity, minHeight: 60)
        } else {
            HStack(alignment: .top, spacing: 16) {
                meetings.frame(width: 206, alignment: .topLeading).rise(0)
                Rectangle().fill(.white.opacity(0.1)).frame(width: 1).padding(.vertical, 2)
                paper.frame(maxWidth: .infinity, alignment: .topLeading).rise(1)
            }
            .frame(height: 176, alignment: .top)
        }
    }

    // MARK: next

    private var meetings: some View {
        VStack(alignment: .leading, spacing: 6) {
            title("Up next").frame(height: 22)
            if let events = data.events {
                if events.isEmpty {
                    hint("Nothing in the next day.\nEnjoy the quiet.").padding(.top, 4)
                }
                ForEach(events.prefix(3)) { event in row(event) }
                if events.count > 3 { hint("and \(events.count - 3) more") }
            } else if data.needsCalendar {
                hint("Boopnook needs your OK to read the calendar. It stays on this Mac.")
                chip("Allow calendar…") { perform(.grant(.calendar)) }
            } else {
                hint("See your next meeting here, and join its call with one click.")
                chip("Turn on Calendar") { perform(.enable(Agenda.id)) }
            }
        }
    }

    private func row(_ event: CalendarEvent) -> some View {
        let isNow = event.start <= Date()
        return HStack(spacing: 8) {
            Capsule().fill(isNow ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(.white.opacity(0.25)))
                .frame(width: 3, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(isNow ? "Now, until \(clock(event.end))" : "\(clock(event.start)) – \(clock(event.end))")
                    .font(.system(size: 10.5, weight: .medium)).opacity(0.55).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let call = event.call {
                JoinButton(accent: accent) { perform(.join(call)) }
            }
        }
        .frame(height: 36)
    }

    private func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    // MARK: paper

    @ViewBuilder private var paper: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                tab("To-dos", .todos)
                tab("Note", .note)
                Spacer(minLength: 0)
                if sheet == .todos, let todos = data.todos, !todos.isEmpty {
                    Text("\(todos.count(where: \.isDone)) of \(todos.count)")
                        .font(.system(size: 10.5, weight: .semibold)).monospacedDigit().opacity(0.5)
                }
            }
            .frame(height: 22)
            if let todos = data.todos {
                switch sheet {
                case .todos: list(todos)
                case .note: NoteEditor(text: data.note, accent: accent) { perform(.writeNote($0)) }
                }
            } else {
                hint("A short list and a note, kept on this Mac.")
                chip("Turn on To-dos") { perform(.enable(TodoList.id)) }
            }
        }
    }

    private func list(_ todos: [Todo]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            AddField(accent: accent) { perform(.addTodo($0)) }
            ScrollableRows(isLong: todos.count > 4) {
                VStack(alignment: .leading, spacing: 1) {
                    if todos.isEmpty { hint("What would make today good?").padding(.top, 4) }
                    ForEach(todos) { todo in
                        TodoRow(todo: todo, accent: accent, toggle: { perform(.toggleTodo(todo.id)) },
                                remove: { perform(.removeTodo(todo.id)) })
                    }
                }
                .animation(IslandMotion.morph, value: todos)
            }
        }
    }

    private func tab(_ name: String, _ which: Sheet) -> some View {
        Button { sheet = which } label: {
            Text(name).font(.system(size: 11, weight: .bold)).opacity(sheet == which ? 1 : 0.45)
                .padding(.horizontal, 9).frame(height: 21)
                .background { if sheet == which { Capsule().fill(.white.opacity(0.14)) } }
                .contentShape(Capsule())
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .bold)).opacity(0.55)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).opacity(0.5).fixedSize(horizontal: false, vertical: true)
    }

    private func chip(_ title: String, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 12).frame(height: 26)
                .background(Capsule().fill(.white.opacity(0.12)))
        }
    }
}

struct JoinButton: View {
    let accent: AccentTheme
    let action: @MainActor () -> Void
    var body: some View {
        Button(action: action) {
            Label("Join", systemImage: "video.fill").labelStyle(.titleAndIcon)
                .font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                .padding(.horizontal, 10).frame(height: 24)
                .background(Capsule().fill(accent.gradient))
                .contentShape(Capsule())
        }
        .fixedSize()
        .help("Join the call")
    }
}

/// Scrolls only when it has to; a still picture cannot draw a scroll view.
private struct ScrollableRows<Rows: View>: View {
    let isLong: Bool
    @ViewBuilder let rows: Rows
    @Environment(\.islandIsStill) private var isStill
    var body: some View {
        if isLong, !isStill {
            ScrollView(showsIndicators: false) { rows }
        } else {
            rows
        }
    }
}

private struct TodoRow: View {
    let todo: Todo
    let accent: AccentTheme
    let toggle: @MainActor () -> Void
    let remove: @MainActor () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 7) {
            Button(action: toggle) {
                HStack(spacing: 7) {
                    Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(todo.isDone ? accent.lead : .white.opacity(0.45))
                        .contentTransition(.symbolEffect(.replace))
                    Text(todo.text).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .strikethrough(todo.isDone).opacity(todo.isDone ? 0.45 : 1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel(todo.text)
            .accessibilityValue(todo.isDone ? "Done" : "To do")
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).opacity(isHovered ? 0.6 : 0)
                    .frame(width: 16, height: 22).contentShape(Rectangle())
            }
            .help("Remove")
        }
        .frame(height: 25)
        .onHover { isHovered = $0 }
        .help(todo.text)
    }
}

private struct AddField: View {
    let accent: AccentTheme
    let add: @MainActor (String) -> Void
    @State private var text = ""
    @FocusState private var isTyping: Bool
    @Environment(\.islandIsStill) private var isStill
    @Environment(\.islandKeepOpen) private var keepOpen

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus").font(.system(size: 10, weight: .heavy)).foregroundStyle(accent.lead)
            if isStill {
                Text("Add a to-do").opacity(0.4)
                Spacer(minLength: 0)
            } else {
                TextField("", text: $text, prompt: Text("Add a to-do").foregroundStyle(.white.opacity(0.4)))
                    .textFieldStyle(.plain)
                    .focused($isTyping)
                    .onSubmit {
                        add(text)
                        text = ""
                        // Ready for the next one.
                        isTyping = true
                    }
                    .onChange(of: isTyping) { _, typing in if typing { keepOpen() } }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 9)
        .frame(height: 27)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.09)))
        .onReceive(NotificationCenter.default.publisher(for: .islandWantsTyping)) { _ in isTyping = true }
    }
}

/// Keeps its own copy while open, so a refresh never fights the typing.
private struct NoteEditor: View {
    let accent: AccentTheme
    let save: @MainActor (String) -> Void
    @State private var text: String
    @FocusState private var isTyping: Bool
    @Environment(\.islandIsStill) private var isStill
    @Environment(\.islandKeepOpen) private var keepOpen

    init(text: String, accent: AccentTheme, save: @escaping @MainActor (String) -> Void) {
        self.accent = accent
        self.save = save
        _text = State(initialValue: text)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text("Jot something down…").opacity(0.4).padding(.leading, 5).allowsHitTesting(false)
            }
            if isStill {
                Text(text)
            } else {
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .focused($isTyping)
                    .onChange(of: text) { _, new in save(new) }
                    .onChange(of: isTyping) { _, typing in if typing { keepOpen() } }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(0.09)))
    }
}

extension Notification.Name {
    /// The shortcut asked for Today, to write something down.
    static let islandWantsTyping = Notification.Name("rim.islandWantsTyping")
}

private struct KeepOpenKey: EnvironmentKey { static let defaultValue: @MainActor () -> Void = {} }

extension EnvironmentValues {
    /// Typing holds the island open though the pointer has gone.
    var islandKeepOpen: @MainActor () -> Void {
        get { self[KeepOpenKey.self] }
        set { self[KeepOpenKey.self] = newValue }
    }
}

// MARK: the mirror

struct MirrorPage: View {
    let accent: AccentTheme
    let pet: PetKind
    @State private var status = CameraFeed.Status.unasked
    @Environment(\.islandIsStill) private var isStill

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.07))
            if status == .ready, !isStill {
                CameraPreview().clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .transition(.opacity)
            } else {
                VStack(spacing: 9) {
                    Mascot(pet: pet, mood: .happy, size: pet == .eyes ? 14 : 40)
                    Text(line).font(.system(size: 12, weight: .medium)).opacity(0.7)
                    if status == .unasked || status == .refused {
                        Button { CameraFeed.ask { status = CameraFeed.status() } } label: {
                            Text(status == .refused ? "Open Settings…" : "Use the camera…")
                                .font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                                .padding(.horizontal, 14).frame(height: 28)
                                .background(Capsule().fill(accent.gradient))
                        }
                    }
                }
            }
        }
        .frame(height: 202)
        .onAppear { if !isStill { status = CameraFeed.status() } }
    }

    private var line: String {
        switch status {
        case .ready: return "Looking good"
        case .unasked: return "Check your hair before a call. Nothing is recorded."
        case .refused: return "Allow Boopnook under Privacy & Security › Camera"
        case .missing: return "No camera to be found"
        }
    }
}

private struct CameraPreview: NSViewRepresentable {
    func makeNSView(context: Context) -> CameraView { CameraView(frame: .zero) }
    func updateNSView(_ view: CameraView, context: Context) {}
    static func dismantleNSView(_ view: CameraView, coordinator: ()) { view.stop() }
}

// MARK: taking a file off the shelf

/// SwiftUI's own dragging never says how a drag ended, and a file should leave
/// the shelf only once it has landed somewhere.
struct ShelfDrag: NSViewRepresentable {
    let url: URL
    let click: @MainActor () -> Void
    let landed: @MainActor () -> Void

    func makeNSView(context: Context) -> Source { Source() }
    func updateNSView(_ view: Source, context: Context) {
        view.url = url
        view.click = click
        view.landed = landed
        view.toolTip = url.lastPathComponent
    }

    final class Source: NSView, NSDraggingSource {
        var url: URL?
        var click: @MainActor () -> Void = {}
        var landed: @MainActor () -> Void = {}
        private var isDragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { isDragging = false }
        override func mouseUp(with event: NSEvent) { if !isDragging { click() } }

        override func mouseDragged(with event: NSEvent) {
            guard !isDragging, let url else { return }
            isDragging = true
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let point = convert(event.locationInWindow, from: nil)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            item.setDraggingFrame(NSRect(x: point.x - 24, y: point.y - 24, width: 48, height: 48), contents: icon)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            // A copy: the shelf only borrows files. Back on the island it stays put.
            context == .outsideApplication ? .copy : []
        }

        func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
            isDragging = false
            if !operation.isEmpty { landed() }
        }
    }
}
