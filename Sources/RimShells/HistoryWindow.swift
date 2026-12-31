import AppKit
import SwiftUI
import RimModules

/// The clipboard list, drawn from a `ClipPicker`.
struct HistoryView: View {
    static let width: CGFloat = 460

    let picker: ClipPicker
    let accent: AccentTheme
    let pick: @MainActor (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.clipboard").foregroundStyle(accent.lead)
                Text(picker.query.isEmpty ? "Clipboard: type to search" : picker.query)
                    .font(.system(size: 14, weight: .semibold))
                    .opacity(picker.query.isEmpty ? 0.6 : 1)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            if picker.isPrivate {
                message("Hidden while your screen is shared")
            } else if picker.visible.isEmpty {
                message(picker.query.isEmpty ? "Nothing copied yet" : "No matches")
            }
            ForEach(Array(picker.visible.enumerated()), id: \.element.id) { index, item in
                row(index, item)
            }

            Text("↩ copy    ↑↓ move    1–9 take a row    esc close")
                .font(.system(size: 10))
                .opacity(0.4)
                .padding(.horizontal, 10)
                .padding(.top, 5)
        }
        .padding(10)
        .frame(width: Self.width)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LinearGradient(colors: accent.look.paper, startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(accent.look.ink.opacity(0.12), lineWidth: 1)
            }
        }
        .foregroundStyle(accent.look.ink)
        .fontDesign(.rounded)
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).opacity(0.55).padding(.horizontal, 10).frame(height: 30)
    }

    private func row(_ index: Int, _ item: ClipPicker.Item) -> some View {
        Button { pick(item.id) } label: {
            HStack(spacing: 10) {
                Text(picker.query.isEmpty ? "\(index + 1)" : "")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .opacity(0.4)
                    .frame(width: 12)
                Text(item.preview).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 6)
                if item.isPinned {
                    Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(accent.lead)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background {
                if item.id == picker.selectedID { RoundedRectangle(cornerRadius: 8).fill(accent.lead.opacity(0.22)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Takes the keyboard without bringing Boopnook to the front, so the app you were in
/// is still there to paste into.
private final class KeyPanel: NSPanel {
    var onKey: ((PickerKey) -> Void)?
    var onResign: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let key = Self.key(for: event) {
            onKey?(key)
            return
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }

    private static func key(for event: NSEvent) -> PickerKey? {
        // Shortcuts pass through, including the one that opened the window.
        guard event.modifierFlags.intersection([.command, .control]).isEmpty else { return nil }
        switch event.keyCode {
        case 126: return .up
        case 125: return .down
        case 36, 76: return .confirm
        case 53: return .escape
        case 51: return .delete
        default:
            // Function and navigation keys arrive as private-use characters.
            guard let text = event.characters, !text.isEmpty, text.unicodeScalars.allSatisfy({
                !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value)
            }) else { return nil }
            return .type(text)
        }
    }
}

@MainActor
public final class HistoryWindow: HistorySurface {
    private let accent: () -> AccentTheme
    private var panel: KeyPanel?
    private var picker = ClipPicker(items: [])
    private var copy: (@MainActor (UUID) -> Void)?
    /// The window grows downwards from here as the list changes.
    private var top = NSPoint.zero

    public init(accent: @escaping () -> AccentTheme = { .aurora }) {
        self.accent = accent
    }

    public var isShown: Bool { panel != nil }

    public func show(_ picker: ClipPicker, copy: @escaping @MainActor (UUID) -> Void) {
        close()
        self.picker = picker
        self.copy = copy

        let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none
        panel.onKey = { [weak self] in self?.press($0) }
        panel.onResign = { [weak self] in self?.close() }
        self.panel = panel

        // On the display being used, which is the one with the pointer.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            top = NSPoint(x: (visible.midX - HistoryView.width / 2).rounded(),
                          y: (visible.maxY - visible.height * 0.16).rounded())
        }
        draw()
        panel.makeKeyAndOrderFront(nil)
    }

    public func close() {
        guard let panel else { return }
        self.panel = nil
        copy = nil
        panel.onResign = nil
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }

    private func press(_ key: PickerKey) {
        switch picker.press(key) {
        case .stay: draw()
        case .copy(let id): choose(id)
        case .close: close()
        }
    }

    private func choose(_ id: UUID) {
        let copy = copy
        close()
        copy?(id)
    }

    private func draw() {
        guard let panel else { return }
        let view = HistoryView(picker: picker, accent: accent()) { [weak self] in self?.choose($0) }
        let host: NSHostingView<HistoryView>
        if let existing = panel.contentView as? NSHostingView<HistoryView> {
            existing.rootView = view
            host = existing
        } else {
            host = NSHostingView(rootView: view)
            host.sizingOptions = []
            panel.contentView = host
        }
        let size = NSHostingView(rootView: view).fittingSize
        panel.setFrame(NSRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height), display: true)
    }
}
