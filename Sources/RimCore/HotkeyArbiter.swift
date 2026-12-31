import Foundation

public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let control = KeyModifiers(rawValue: 1)
    public static let option = KeyModifiers(rawValue: 2)
    public static let shift = KeyModifiers(rawValue: 4)
    public static let command = KeyModifiers(rawValue: 8)
}

/// A global shortcut, by virtual key code.
public struct Chord: Hashable, Sendable, CustomStringConvertible {
    public static let leftArrow: UInt32 = 123, rightArrow: UInt32 = 124, returnKey: UInt32 = 36
    public static let tab: UInt32 = 48, space: UInt32 = 49, downArrow: UInt32 = 125
    public static let i: UInt32 = 34, p: UInt32 = 35, v: UInt32 = 9, c: UInt32 = 8, t: UInt32 = 17

    public let keyCode: UInt32
    public let modifiers: KeyModifiers

    public init(_ keyCode: UInt32, _ modifiers: KeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var description: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        let names: [UInt32: String] = [123: "←", 124: "→", 125: "↓", 36: "↩", 48: "⇥", 49: "Space",
                                       34: "I", 35: "P", 9: "V", 8: "C", 17: "T"]
        return text + (names[keyCode] ?? "key\(keyCode)")
    }
}

public enum HotkeyError: Error, Equatable {
    case taken(by: ModuleID, action: String)
    /// Belongs to macOS; grabbing it would break the system.
    case reserved
    /// Needs at least one of control, option or command.
    case unmodified
    /// The system refused, usually because another app holds it.
    case refused
}

@MainActor
public protocol HotkeyBackend: AnyObject {
    func register(_ chord: Chord, handler: @escaping @MainActor () -> Void) -> Lease?
}

/// One owner per chord, across every module.
@MainActor
public final class HotkeyArbiter {
    public struct Binding: Equatable {
        public let chord: Chord
        public let owner: ModuleID
        public let action: String
    }

    static let reserved: Set<Chord> = [
        Chord(Chord.tab, .command), Chord(Chord.space, .command),
        Chord(Chord.space, [.command, .option]),
    ]

    private let backend: HotkeyBackend
    private var table: [Chord: Binding] = [:]
    /// Shortcuts a running module asked for and did not get.
    public private(set) var unavailable: [ModuleID: [Chord]] = [:]

    public func noteUnavailable(_ chord: Chord, for owner: ModuleID) { unavailable[owner, default: []].append(chord) }
    public func forget(_ owner: ModuleID) { unavailable[owner] = nil }

    public init(backend: HotkeyBackend) { self.backend = backend }

    public var bindings: [Binding] { Array(table.values) }

    /// Chords on the same key that differ by one modifier: easy to mix up.
    public func lookAlikes(of chord: Chord) -> [Binding] {
        table.values.filter {
            $0.chord.keyCode == chord.keyCode
                && $0.chord.modifiers.symmetricDifference(chord.modifiers).rawValue.nonzeroBitCount == 1
        }
    }

    public func register(_ chord: Chord, owner: ModuleID, action: String,
                         handler: @escaping @MainActor () -> Void) throws(HotkeyError) -> Lease {
        guard !Self.reserved.contains(chord) else { throw .reserved }
        guard !chord.modifiers.intersection([.control, .option, .command]).isEmpty else { throw .unmodified }
        if let existing = table[chord] { throw .taken(by: existing.owner, action: existing.action) }
        guard let system = backend.register(chord, handler: handler) else { throw .refused }
        table[chord] = Binding(chord: chord, owner: owner, action: action)
        return Lease { [weak self] in
            self?.table[chord] = nil
            system.cancel()
        }
    }
}
