import Foundation
import Testing
import RimCore
import RimModules
import TestSupport

@MainActor
private final class Board: PasteboardAccess {
    var changeCount = 0
    var text = ""
    var written: [String] = []
    func copy(_ string: String) { changeCount += 1; text = string }
    func snapshot() -> PasteboardSnapshot? { PasteboardSnapshot(changeCount: changeCount, types: [], string: text) }
    func write(_ string: String) -> Int {
        written.append(string)
        copy(string)
        return changeCount
    }
}

@MainActor
private final class Surface: HistorySurface {
    var picker: ClipPicker?
    var copy: (@MainActor (UUID) -> Void)?
    var isShown: Bool { picker != nil }
    func show(_ picker: ClipPicker, copy: @escaping @MainActor (UUID) -> Void) {
        self.picker = picker
        self.copy = copy
    }
    func close() {
        picker = nil
        copy = nil
    }
}

private func picker(_ texts: [String]) -> ClipPicker {
    ClipPicker(items: texts.map { ClipPicker.Item(text: $0) })
}

@Suite struct ClipPickerTests {
    @Test func arrowsStopAtTheEndsAndTheListFollowsTheSelection() {
        var list = picker((1...20).map { "item \($0)" })
        _ = list.press(.up)
        #expect(list.selection == 0)
        for _ in 0..<12 { _ = list.press(.down) }
        #expect(list.visible.first?.text == "item 5" && list.visible.last?.text == "item 13")
        for _ in 0..<30 { _ = list.press(.down) }
        #expect(list.selection == 19 && list.visible.last?.text == "item 20")
        for _ in 0..<19 { _ = list.press(.up) }
        #expect(list.visible.first?.text == "item 1")
    }

    @Test func typingSearchesTheWholeTextAndEscapeClearsBeforeClosing() {
        let long = String(repeating: "x", count: 100) + " needle"
        var list = picker(["alpha", long])
        _ = list.press(.type("NEED"))
        #expect(list.matches.map(\.text) == [long])
        #expect(list.press(.escape) == .stay)
        #expect(list.query.isEmpty && list.matches.count == 2)
        #expect(list.press(.escape) == .close)
    }

    @Test func aNumberTakesThatRowOnlyWhenNotSearching() {
        var list = picker(["one", "two 2"])
        #expect(list.press(.type("2")) == .copy(list.items[1].id))
        #expect(list.press(.type("7")) == .stay)
        _ = list.press(.type("t"))
        #expect(list.press(.type("w")) == .stay)
        _ = list.press(.type(" "))
        #expect(list.press(.type("2")) == .stay && list.query == "tw 2")
        _ = list.press(.delete)
        #expect(list.query == "tw ")
    }

    @Test func returnWithNoMatchDoesNothing() {
        var list = picker(["a"])
        _ = list.press(.type("z"))
        #expect(list.press(.confirm) == .stay)
    }
}

@MainActor
@Suite struct HistoryShortcutTests {
    fileprivate func setUp() -> (Harness, Board, Surface) {
        let h = Harness()
        let board = Board()
        let surface = Surface()
        h.registry.register(ClipboardVault.self) {
            ClipboardVault(context: $0, pasteboard: board, history: { surface })
        }
        h.registry.setEnabled(ClipboardVault.id, true)
        for text in ["older", "newer"] {
            board.copy(text)
            h.scheduler.advance(by: ClipboardVault.pollInterval)
        }
        h.services.bus.publish(ClipPinToggled(h.services.store.clips[1].id))
        return (h, board, surface)
    }

    @Test func looksLessOftenWhileNobodyIsThereAndStillCatchesTheCopy() {
        let h = Harness()
        let board = Board()
        h.registry.register(ClipboardVault.self) {
            ClipboardVault(context: $0, pasteboard: board, idleSeconds: { 60 })
        }
        h.registry.setEnabled(ClipboardVault.id, true)
        board.copy("while away")
        h.scheduler.advance(by: ClipboardVault.pollInterval)
        #expect(h.services.store.clips.isEmpty)
        h.scheduler.advance(by: ClipboardVault.idleInterval)
        #expect(h.services.store.clips.map(\.text) == ["while away"])
        board.copy("and again")
        h.scheduler.advance(by: ClipboardVault.idleInterval)
        #expect(h.services.store.clips.first?.text == "and again", "it goes on looking")
    }

    @Test func theShortcutOpensTheHistoryAndClosesItAgain() {
        let (h, _, surface) = setUp()
        h.hotkeys.press(ClipboardVault.historyChord)
        #expect(surface.picker?.items.map(\.text) == ["older", "newer"], "pinned first")
        h.hotkeys.press(ClipboardVault.historyChord)
        #expect(!surface.isShown)
    }

    @Test func choosingCopiesAndMovesToTheTopWithoutRecordingItTwice() {
        let (h, board, surface) = setUp()
        h.hotkeys.press(ClipboardVault.historyChord)
        surface.copy?(surface.picker!.items[0].id)
        h.scheduler.advance(by: 2)
        #expect(board.written == ["older"])
        #expect(h.services.store.clips.map(\.text) == ["older", "newer"])
        #expect(h.services.store.pinnedClips == [h.services.store.clips[0].id])
    }

    @Test func nothingIsListedDuringAShareAndAnOpenListCloses() {
        let (h, _, surface) = setUp()
        h.hotkeys.press(ClipboardVault.historyChord)
        h.services.bus.publish(PrivacyChanged(true))
        #expect(!surface.isShown)
        h.hotkeys.press(ClipboardVault.historyChord)
        #expect(surface.picker?.isPrivate == true && surface.picker?.items.isEmpty == true)
    }

    @Test func switchingTheModuleOffClosesTheListAndFreesTheShortcut() {
        let (h, _, surface) = setUp()
        h.hotkeys.press(ClipboardVault.historyChord)
        h.registry.setEnabled(ClipboardVault.id, false)
        #expect(!surface.isShown)
        #expect(h.hotkeys.active[ClipboardVault.historyChord] == nil)
    }
}
