import Foundation
import RimCore

public struct Todo: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var text: String
    public var doneAt: Date?
    public var isDone: Bool { doneAt != nil }
    public init(_ text: String, id: UUID = UUID(), doneAt: Date? = nil) {
        self.id = id
        self.text = text
        self.doneAt = doneAt
    }
}

/// What the user has written down.
public struct DayBook: Codable, Equatable, Sendable {
    public var todos: [Todo]
    public var note: String
    public init(todos: [Todo] = [], note: String = "") {
        self.todos = todos
        self.note = note
    }
}

@MainActor
public protocol DayBookStore: AnyObject {
    func load() -> DayBook?
    func save(_ book: DayBook)
}

public struct TodoFinished: RimEvent {
    /// How many are still to do.
    public let left: Int
    public init(left: Int) { self.left = left }
}

/// Bring the island out on one of its pages.
public struct IslandOpenRequested: RimEvent {
    public let tab: IslandBrain.Tab
    public init(_ tab: IslandBrain.Tab) { self.tab = tab }
}

/// A short list and a scrap of paper, kept on this Mac.
public final class TodoList: RimModule {
    public static let id = ModuleID("todos")
    public static let title = "To-dos and Note"
    public static let estimatedIdleCost = IdleCost.none
    public static let chord = Chord(Chord.t, [.control, .option, .command])
    static let limit = 100
    nonisolated static let textLimit = 200
    static let noteLimit = 20_000
    /// Typing is saved once it pauses.
    static let saveDelay: TimeInterval = 1

    private let context: ModuleContext
    private let store: DayBookStore
    private let now: @MainActor () -> Date
    private var saving: Lease?
    public private(set) var book = DayBook()

    public init(context: ModuleContext, store: DayBookStore, now: @escaping @MainActor () -> Date = { Date() }) {
        self.context = context
        self.store = store
        self.now = now
    }

    public func start() throws {
        book = store.load() ?? DayBook()
        context.bind(Self.chord, action: "Open today") { [context] in
            context.bus.publish(IslandOpenRequested(.today))
        }
    }

    public func stop() { saveNow() }

    /// Still to do, then what was finished today.
    public var visible: [Todo] {
        let today = Calendar.current.startOfDay(for: now())
        return book.todos.filter { !$0.isDone } + book.todos.filter { ($0.doneAt ?? .distantPast) >= today }
    }

    public func add(_ text: String) {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, book.todos.count(where: { !$0.isDone }) < Self.limit else { return }
        book.todos.append(Todo(String(line.prefix(Self.textLimit))))
        changed()
    }

    public func toggle(_ id: UUID) {
        guard let index = book.todos.firstIndex(where: { $0.id == id }) else { return }
        let finished = !book.todos[index].isDone
        book.todos[index].doneAt = finished ? now() : nil
        changed()
        if finished { context.bus.publish(TodoFinished(left: book.todos.count { !$0.isDone })) }
    }

    public func remove(_ id: UUID) {
        book.todos.removeAll { $0.id == id }
        changed()
    }

    public func write(note: String) {
        let text = String(note.prefix(Self.noteLimit))
        guard text != book.note else { return }
        book.note = text
        changed()
    }

    private func changed() {
        // Yesterday's finished things are let go.
        let today = Calendar.current.startOfDay(for: now())
        book.todos.removeAll { $0.doneAt.map { $0 < today } ?? false }
        saving?.cancel()
        let lease = context.scheduler.after(Self.saveDelay) { [weak self] in self?.saveNow() }
        context.scope.hold(lease)
        saving = lease
    }

    private func saveNow() {
        guard let saving else { return }
        saving.cancel()
        self.saving = nil
        store.save(book)
    }
}
