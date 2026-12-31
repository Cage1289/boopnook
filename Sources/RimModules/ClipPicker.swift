import Foundation

/// The keys the history window acts on.
public enum PickerKey: Equatable, Sendable {
    case up, down, confirm, escape, delete
    case type(String)
}

/// The history window's state: what is listed, what is selected and what each
/// key does. It needs no window, so all of it is testable.
public struct ClipPicker: Equatable, Sendable {
    public struct Item: Equatable, Sendable, Identifiable {
        public let id: UUID
        public let text: String
        public let isPinned: Bool

        public init(id: UUID = UUID(), text: String, isPinned: Bool = false) {
            self.id = id
            self.text = text
            self.isPinned = isPinned
        }

        /// One line, for a row.
        public var preview: String {
            String(text.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(70))
        }
    }

    public enum Outcome: Equatable, Sendable { case stay, copy(UUID), close }

    public static let visibleRows = 9

    public let items: [Item]
    /// Nothing is listed while the screen is shared.
    public let isPrivate: Bool
    public private(set) var query = ""
    public private(set) var selection = 0
    private var first = 0

    public init(items: [Item], isPrivate: Bool = false) {
        self.items = isPrivate ? [] : items
        self.isPrivate = isPrivate
    }

    /// Searches the whole text, not only the part a row shows.
    public var matches: [Item] {
        query.isEmpty ? items : items.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    public var visible: [Item] { Array(matches.dropFirst(first).prefix(Self.visibleRows)) }

    public var selectedID: UUID? { matches.indices.contains(selection) ? matches[selection].id : nil }

    public mutating func press(_ key: PickerKey) -> Outcome {
        switch key {
        case .up:
            move(by: -1)
        case .down:
            move(by: 1)
        case .confirm:
            if let selectedID { return .copy(selectedID) }
        case .escape:
            guard !query.isEmpty else { return .close }
            search("")
        case .delete:
            if !query.isEmpty { search(String(query.dropLast())) }
        case .type(let text):
            // With nothing typed, 1 to 9 takes that row at once.
            if query.isEmpty, let number = Int(text), (1...Self.visibleRows).contains(number) {
                return visible.indices.contains(number - 1) ? .copy(visible[number - 1].id) : .stay
            }
            search(query + text)
        }
        return .stay
    }

    private mutating func move(by step: Int) {
        guard !matches.isEmpty else { return }
        selection = min(matches.count - 1, max(0, selection + step))
        // Scroll just enough to keep the selection in view.
        first = min(max(first, selection - Self.visibleRows + 1), selection)
    }

    private mutating func search(_ text: String) {
        query = text
        selection = 0
        first = 0
    }
}

@MainActor
public protocol HistorySurface: AnyObject {
    var isShown: Bool { get }
    /// Calls `copy` with the chosen item and closes itself.
    func show(_ picker: ClipPicker, copy: @escaping @MainActor (UUID) -> Void)
    func close()
}
