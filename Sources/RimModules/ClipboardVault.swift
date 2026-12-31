import Foundation
import RimCore

@MainActor
public protocol PasteboardAccess: AnyObject {
    var changeCount: Int { get }
    /// Nil when the pasteboard changed during the read; ask again later.
    func snapshot() -> PasteboardSnapshot?
    /// Returns the change count the write produced.
    func write(_ string: String) -> Int
}

/// A read spanning two copies could pair one copy's (unmarked) types with the
/// next copy's password, so it is thrown away.
@MainActor
public func consistentRead(changeCount: () -> Int, read: (Int) -> PasteboardSnapshot) -> PasteboardSnapshot? {
    let before = changeCount()
    let snapshot = read(before)
    return changeCount() == before ? snapshot : nil
}

/// Which apps were in front lately. A password can be copied and the app left
/// again between two polls.
public struct FrontmostHistory: Sendable {
    private var current: String?
    private var left: [String: TimeInterval] = [:]

    public init(current: String? = nil) { self.current = current }

    public mutating func activated(_ bundleID: String?, at time: TimeInterval) {
        if let current { left[current] = time }
        current = bundleID
        left = left.filter { time - $0.value < 10 }
    }

    public func apps(within window: TimeInterval, at time: TimeInterval) -> Set<String> {
        var apps = Set(left.filter { time - $0.value <= window }.keys)
        if let current { apps.insert(current) }
        return apps
    }
}

public final class ClipboardVault: RimModule {
    public static let id = ModuleID("clipboard")
    public static let title = "Clipboard Vault"
    public static let estimatedIdleCost = IdleCost(wakeupsPerSecond: 2)
    public static let exclusiveResources: Set<ExclusiveResource> = [.pasteboard]
    public static let historyChord = Chord(Chord.v, [.control, .option, .command])
    public static let pollInterval: TimeInterval = 0.5
    /// With nobody typing or clicking there is nothing to be quick about. Still
    /// short enough for the app a copy came from to be known.
    public static let idleInterval: TimeInterval = 1
    static let idleAfter: TimeInterval = 10
    /// Rewriting replaces the whole pasteboard, so only plain copies qualify.
    static let plainTypes: Set<String> = [
        "public.utf8-plain-text", "public.url", "public.url-name", "NSStringPboardType", "NSURLPboardType",
    ]

    private let context: ModuleContext
    private let pasteboard: PasteboardAccess
    private let policy: ClipboardPolicy
    private let cleansLinks: @MainActor () -> Bool
    private var lastSeen = 0
    private let idleSeconds: () -> TimeInterval
    private var next: Lease?
    private let makeHistory: (@MainActor () -> HistorySurface)?
    private var history: HistorySurface?
    public private(set) var lastRejection: ClipboardPolicy.Rejection?

    public init(context: ModuleContext, pasteboard: PasteboardAccess,
                policy: ClipboardPolicy = ClipboardPolicy(),
                cleansLinks: @escaping @MainActor () -> Bool = { false },
                idleSeconds: @escaping () -> TimeInterval = { 0 },
                history: (@MainActor () -> HistorySurface)? = nil) {
        self.idleSeconds = idleSeconds
        self.context = context
        self.pasteboard = pasteboard
        self.policy = policy
        self.cleansLinks = cleansLinks
        makeHistory = history
    }

    public func start() throws {
        // Whatever was copied before the module was on is not ours to record.
        lastSeen = pasteboard.changeCount
        watch()
        context.bind(Self.historyChord, action: "Show clipboard history") { [weak self] in self?.toggleHistory() }
        // A list already on screen must not stay there once sharing starts.
        context.subscribe(PrivacyChanged.self) { [weak self] event in
            if event.isScreenShared { self?.history?.close() }
        }
    }

    private func watch() {
        next?.cancel()
        let gap = idleSeconds() >= Self.idleAfter ? Self.idleInterval : Self.pollInterval
        let lease = context.scheduler.after(gap) { [weak self] in
            self?.poll()
            self?.watch()
        }
        next = lease
        context.scope.hold(lease)
    }

    /// History lives only in memory and goes away with the module.
    public func stop() {
        next?.cancel()
        next = nil
        history?.close()
        history = nil
        context.bus.publish(ClipboardCleared())
    }

    public var isShowingHistory: Bool { history?.isShown == true }

    public func toggleHistory() {
        if let history, history.isShown {
            history.close()
            return
        }
        guard let surface = history ?? makeHistory?() else { return }
        history = surface
        let store = context.store
        let items = store.clipsPinnedFirst.map {
            ClipPicker.Item(id: $0.id, text: $0.text, isPinned: store.pinnedClips.contains($0.id))
        }
        surface.show(ClipPicker(items: items, isPrivate: store.isScreenShared)) { [weak self] in self?.copy($0) }
    }

    /// Puts an item back on the pasteboard and moves it to the top.
    public func copy(_ id: UUID) {
        guard let clip = context.store.clips.first(where: { $0.id == id }) else { return }
        // Our own write is not a new copy.
        lastSeen = pasteboard.write(clip.text)
        context.bus.publish(ClipCaptured(clip))
        context.bus.publish(HUDRequested(HUDState(kind: .message, text: "Copied. ⌘V to paste")))
    }

    public func poll() {
        guard pasteboard.changeCount != lastSeen else { return }
        guard var snapshot = pasteboard.snapshot() else { return }
        lastSeen = snapshot.changeCount
        var rewrite: String?
        if cleansLinks(), snapshot.types.isSubset(of: Self.plainTypes), let text = snapshot.string,
           let cleaned = URLSanitizer.clean(text), !cleaned.removed.isEmpty {
            snapshot.string = cleaned.url
            rewrite = cleaned.url
        }
        switch policy.evaluate(snapshot) {
        case .reject(let reason):
            lastRejection = reason
        case .admit(let clip):
            lastRejection = nil
            context.bus.publish(ClipCaptured(clip))
            // Never overwrite something copied since this was read.
            if let rewrite, pasteboard.changeCount == snapshot.changeCount {
                lastSeen = pasteboard.write(rewrite)
            }
        }
    }
}
