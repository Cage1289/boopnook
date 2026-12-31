import CoreGraphics
import Foundation
import Observation
import RimCore

/// Decides what the island is doing. Views only draw it.
@MainActor @Observable
public final class IslandBrain {
    public enum Mode: Equatable, Sendable {
        /// Hugging the notch, with small wings when something is going on.
        case rest
        /// The pointer is close: eyes peek out.
        case curious
        /// A short announcement: a new track, a volume change.
        case peek
        /// The whole island, by hover, click or a file dragged onto it.
        case open
    }

    public enum Pointer: Equatable, Sendable { case away, near, over }

    public enum Tab: String, CaseIterable, Sendable {
        case home, today, jump, sound, shelf, clips
        /// The camera. Reached by asking for it, never by passing through.
        case mirror
        public static let pages: [Tab] = [.home, .today, .jump, .sound, .shelf, .clips]
    }

    /// Long enough for the eyes to say hello before the island opens.
    public static let openDelay: TimeInterval = 0.22
    public static let closeDelay: TimeInterval = 0.45
    public static let peekSeconds: TimeInterval = 2.4

    public private(set) var mode: Mode = .rest
    public private(set) var content: IslandContent = .idle
    public private(set) var companion: LiveActivity?
    public private(set) var isPinned = false
    public private(set) var pointer: Pointer = .away
    public var tab: Tab = .home
    /// Where a visit starts: Today while a meeting is close, otherwise Home.
    public var firstTab: Tab = .home {
        didSet { if firstTab != oldValue, mode != .open { tab = firstTab } }
    }

    @ObservationIgnored public var onModeChange: (@MainActor (Mode) -> Void)?
    @ObservationIgnored private let scheduler: Scheduling
    @ObservationIgnored private var hovered = false
    @ObservationIgnored private var peeking = false
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var openTimer: Lease?
    @ObservationIgnored private var closeTimer: Lease?
    @ObservationIgnored private var peekTimer: Lease?

    public init(scheduler: Scheduling) {
        self.scheduler = scheduler
    }

    public func show(_ new: IslandContent, beside: LiveActivity? = nil) {
        if companion != beside { companion = beside }
        let old = content
        guard new != old else { return }
        content = new
        if Self.announces(new, after: old) {
            peeking = true
            peekTimer?.cancel()
            peekTimer = scheduler.after(Self.seconds(for: new)) { [weak self] in
                self?.peeking = false
                self?.update()
            }
        } else if case .hud = old {
            endPeek()
        } else if new == .idle {
            endPeek()
        }
        update()
    }

    static func seconds(for content: IslandContent) -> TimeInterval {
        if case .hud(let hud) = content { return max(peekSeconds, hud.seconds) }
        return peekSeconds
    }

    /// Whether a change is news worth growing for. A timer ticking is not.
    static func announces(_ new: IslandContent, after old: IslandContent) -> Bool {
        switch new {
        case .idle:
            return false
        case .hud:
            return true
        case .media(let track):
            // Sound alone only grows the wings.
            if case .hud = old { return false }
            if track.isBare { return false }
            if case .media(let previous) = old { return track.title != previous.title }
            return track.isPlaying
        case .activity:
            switch old {
            case .activity, .hud: return false
            default: return true
            }
        }
    }

    /// The eyes come out when the island is free, or keeping a song company.
    private static func hasEyes(_ content: IslandContent) -> Bool {
        if case .media = content { return true }
        return content == .idle
    }

    public func pointerMoved(to place: Pointer) {
        guard place != pointer else { return }
        pointer = place
        if place == .over {
            closeTimer?.cancel()
            closeTimer = nil
            if !hovered, openTimer == nil {
                openTimer = scheduler.after(Self.openDelay) { [weak self] in
                    self?.openTimer = nil
                    self?.hovered = true
                    self?.update()
                }
            }
        } else {
            openTimer?.cancel()
            openTimer = nil
            closeSoon()
        }
        update()
    }

    /// A click keeps the island open until it is dismissed.
    public func click() {
        openTimer?.cancel()
        openTimer = nil
        closeTimer?.cancel()
        closeTimer = nil
        isPinned = true
        hovered = true
        update()
    }

    /// Escape, or a click somewhere else.
    public func dismiss() {
        cancelTimers()
        isPinned = false
        hovered = false
        peeking = false
        dragging = false
        update()
    }

    public func dragChanged(isOver: Bool) {
        guard isOver != dragging else { return }
        dragging = isOver
        if isOver {
            tab = .shelf
        } else {
            // Stay a moment, so a dropped file is seen landing.
            hovered = true
            closeSoon()
        }
        update()
    }

    public func invalidate() { cancelTimers() }

    private func closeSoon() {
        guard hovered, !isPinned, pointer != .over, closeTimer == nil else { return }
        closeTimer = scheduler.after(Self.closeDelay) { [weak self] in
            self?.closeTimer = nil
            self?.hovered = false
            self?.update()
        }
    }

    private func endPeek() {
        peekTimer?.cancel()
        peekTimer = nil
        peeking = false
    }

    private func cancelTimers() {
        for timer in [openTimer, closeTimer, peekTimer] { timer?.cancel() }
        openTimer = nil
        closeTimer = nil
        peekTimer = nil
    }

    private func update() {
        let next: Mode
        if isPinned || hovered || dragging {
            next = .open
        } else if peeking {
            next = .peek
        } else if pointer != .away, Self.hasEyes(content) {
            next = .curious
        } else {
            next = .rest
        }
        guard next != mode else { return }
        mode = next
        // Each visit starts on the first page.
        if next == .rest { tab = firstTab }
        onModeChange?(next)
    }
}

/// The island's size in each state: one source for drawing and for hit testing.
public struct IslandLayout: Equatable, Sendable {
    /// The body, without the flared shoulders.
    public var size: CGSize
    public var flare: CGFloat
    public var radius: CGFloat
    /// The diameter of the bubble beside the island, when there is one.
    public var bubble: CGFloat?

    public static let bubbleGap: CGFloat = 8
    public static let openWidth: CGFloat = 520
    public static let maximumRows = 4
    public static let petWing: CGFloat = 34

    public struct Contents: Equatable, Sendable {
        public var apps: Int?
        public var files: Int
        public var clips: Int?
        /// The sound page has a line of explanation under its rows.
        public var hasSoundNote: Bool
        /// Something is playing, so Home is a player.
        public var hasTrack: Bool
        /// The track's length and position are known.
        public var hasScrubber: Bool
        /// A pet lives here, so the island keeps a wing for it.
        public var hasPet: Bool
        /// Coding sessions listed, or nil while Jump Back In is off.
        public var sessions: Int?
        /// There is more than one place for sound to go.
        public var hasOutputs: Bool
        public init(apps: Int? = nil, files: Int = 0, clips: Int? = nil, hasSoundNote: Bool = false,
                    hasTrack: Bool = false, hasScrubber: Bool = false, hasPet: Bool = false,
                    sessions: Int? = nil, hasOutputs: Bool = false) {
            self.hasOutputs = hasOutputs
            self.hasPet = hasPet
            self.sessions = sessions
            self.apps = apps
            self.files = files
            self.clips = clips
            self.hasSoundNote = hasSoundNote
            self.hasTrack = hasTrack
            self.hasScrubber = hasScrubber
        }
    }

    public static func wingWidth(for content: IslandContent) -> CGFloat {
        switch content {
        case .idle: return 0
        case .media, .hud: return 44
        case .activity: return 62
        }
    }

    public static func make(mode: IslandBrain.Mode, content: IslandContent, tab: IslandBrain.Tab,
                            notchWidth: CGFloat, barHeight: CGFloat, contents: Contents,
                            hasCompanion: Bool = false) -> IslandLayout {
        var layout = body(mode: mode, content: content, tab: tab, notchWidth: notchWidth,
                          barHeight: barHeight, contents: contents)
        // The bubble tucks away while the island is busy growing.
        if hasCompanion, mode == .rest || mode == .curious { layout.bubble = barHeight - 2 }
        return layout
    }

    private static func body(mode: IslandBrain.Mode, content: IslandContent, tab: IslandBrain.Tab,
                             notchWidth: CGFloat, barHeight: CGFloat, contents: Contents) -> IslandLayout {
        switch mode {
        case .rest:
            // A hair proud of the notch, so that its own edge is the one seen.
            let idle = contents.hasPet ? notchWidth + 2 * petWing : notchWidth + 2
            let width = content == .idle ? idle : notchWidth + 2 * wingWidth(for: content)
            return IslandLayout(size: CGSize(width: width, height: barHeight + 1), flare: 5, radius: 10)
        case .curious:
            let wing = content == .idle && contents.hasPet ? petWing : wingWidth(for: content)
            return IslandLayout(size: CGSize(width: max(notchWidth + 40, notchWidth + 2 * wing),
                                             height: barHeight + (contents.hasPet ? 38 : 30)), flare: 7, radius: 20)
        case .peek:
            return IslandLayout(size: CGSize(width: max(notchWidth + 170, 350), height: barHeight + 48),
                                flare: 8, radius: 26)
        case .open:
            return IslandLayout(size: CGSize(width: openWidth, height: barHeight + pageHeight(tab, contents)),
                                flare: 10, radius: 34)
        }
    }

    static func pageHeight(_ tab: IslandBrain.Tab, _ contents: Contents) -> CGFloat {
        func rows(_ count: Int) -> CGFloat { CGFloat(min(max(count, 1), maximumRows)) }
        switch tab {
        case .home: return !contents.hasTrack ? 164 : contents.hasScrubber ? 160 : 132
        case .sound:
            return (contents.apps.map { 28 + rows($0) * 32 + (contents.hasSoundNote ? 24 : 0) } ?? 86)
                + (contents.hasOutputs ? 36 : 0)
        case .today: return 196
        case .mirror: return 226
        case .shelf: return 112
        case .clips: return contents.clips.map { 22 + rows($0) * 30 } ?? 86
        case .jump: return contents.sessions.map { 152 + CGFloat(min($0, 3)) * 30 } ?? 86
        }
    }

    /// Where a pointer is relative to this island hanging from the top of
    /// `screen`. Only that display counts: one stacked above must not wake it.
    public func pointer(at point: CGPoint, screen: CGRect, centerX: CGFloat) -> IslandBrain.Pointer {
        let top = screen.maxY
        guard point.x >= screen.minX, point.x < screen.maxX, point.y > screen.minY, point.y <= top else { return .away }
        let width = size.width + 2 * flare
        let body = CGRect(x: centerX - width / 2, y: top - size.height, width: width, height: size.height)
        // The very top pixel row counts, so a flick to the edge finds it.
        let probe = CGPoint(x: point.x, y: min(point.y, top - 1))
        if body.insetBy(dx: -4, dy: -5).contains(probe) { return .over }
        if let bubble {
            let circle = CGRect(x: centerX + size.width / 2 + Self.bubbleGap, y: top - bubble, width: bubble,
                                height: bubble)
            if circle.insetBy(dx: -6, dy: -5).contains(probe) { return .over }
        }
        return body.insetBy(dx: -70, dy: -55).contains(probe) ? .near : .away
    }

    /// The window never resizes; this holds the largest island.
    public static func canvas(barHeight: CGFloat) -> CGSize {
        CGSize(width: openWidth + 80, height: barHeight + 250)
    }
}
