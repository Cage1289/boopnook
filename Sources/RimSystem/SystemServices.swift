import AppKit
import Carbon.HIToolbox
import CoreBluetooth
import EventKit
import RimCore
import RimModules

@MainActor
public final class TimerScheduler: Scheduling {
    public init() {}

    public func repeating(every interval: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Lease {
        make(interval, repeats: true, action)
    }

    public func after(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Lease {
        make(delay, repeats: false, action)
    }

    /// Lets a timer reach the lease that is made after it.
    @MainActor private final class Held { weak var lease: Lease? }

    private func make(_ interval: TimeInterval, repeats: Bool, _ action: @escaping @MainActor () -> Void) -> Lease {
        let held = Held()
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in
            MainActor.assumeIsolated {
                action()
                // A timer that has gone off is over; whoever holds it can drop it.
                if !repeats { held.lease?.cancel() }
            }
        }
        // Lets macOS batch wakeups.
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        let lease = Lease { timer.invalidate() }
        held.lease = lease
        return lease
    }
}

@MainActor
public final class SystemPermissionProbe: PermissionProbe {
    private var eventStore: EKEventStore?

    /// The answer to this process's own request.
    private var calendarAllowed = false

    public init() {}

    public func status(of permission: Permission) -> PermissionStatus {
        switch permission {
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .denied
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .denied
        case .calendar:
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess: return .granted
            // An app already running can go on being told this after the user has said yes.
            case .notDetermined: return calendarAllowed ? .granted : .notDetermined
            default: return .denied
            }
        case .bluetooth:
            switch CBManager.authorization {
            case .allowedAlways: return .granted
            case .notDetermined: return .notDetermined
            default: return .denied
            }
        case .audioCapture, .localNetwork:
            return .unknown
        }
    }

    public func request(_ permission: Permission) {
        switch permission {
        case .accessibility:
            // macOS lists an app when it shows this alert, and holds the alert back for
            // a while once it was dismissed. So the list is opened as well, and Boopnook is
            // shown in Finder to be dragged in.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            SystemPanes.open("Privacy_Accessibility")
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        case .calendar:
            // Asked once and refused, macOS never asks again; the switch is in Settings.
            guard status(of: .calendar) == .notDetermined else { return SystemPanes.open("Privacy_Calendars") }
            let store = eventStore ?? EKEventStore()
            eventStore = store
            store.requestFullAccessToEvents { [weak self] allowed, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.calendarAllowed = allowed } }
            }
        case .bluetooth, .audioCapture, .localNetwork:
            // macOS prompts when the resource is first used.
            break
        }
    }
}

@MainActor
public final class CarbonHotkeyBackend: HotkeyBackend {
    private var handlers: [UInt32: @MainActor () -> Void] = [:]
    private var nextID: UInt32 = 1
    private var installed = false

    public init() {}

    public func register(_ chord: Chord, handler: @escaping @MainActor () -> Void) -> Lease? {
        installHandler()
        var modifiers = 0
        if chord.modifiers.contains(.control) { modifiers |= controlKey }
        if chord.modifiers.contains(.option) { modifiers |= optionKey }
        if chord.modifiers.contains(.shift) { modifiers |= shiftKey }
        if chord.modifiers.contains(.command) { modifiers |= cmdKey }
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(chord.keyCode, UInt32(modifiers), EventHotKeyID(signature: 0x52494D21, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        handlers[id] = handler
        return Lease { [weak self] in
            UnregisterEventHotKey(ref)
            self?.handlers[id] = nil
        }
    }

    private func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let userData else { return noErr }
            let address = UInt(bitPattern: userData)
            let number = id.id
            MainActor.assumeIsolated {
                guard let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
                Unmanaged<CarbonHotkeyBackend>.fromOpaque(pointer).takeUnretainedValue().handlers[number]?()
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }
}

/// A session event tap served by its own thread.
public final class CGEventTapBackend: EventTapBackend, @unchecked Sendable {
    private final class Session: @unchecked Sendable {
        let onEvent: @Sendable (TapEvent) -> TapDecision
        let onDisabled: @Sendable (TapDisableReason) -> Void
        var port: CFMachPort?
        var runLoop: CFRunLoop?

        init(onEvent: @escaping @Sendable (TapEvent) -> TapDecision,
             onDisabled: @escaping @Sendable (TapDisableReason) -> Void) {
            self.onEvent = onEvent
            self.onDisabled = onDisabled
        }
    }

    private let lock = NSLock()
    private var session: Session?

    public init() {}

    public func install(mask: UInt64, listenOnly: Bool,
                        onEvent: @escaping @Sendable (TapEvent) -> TapDecision,
                        onDisabled: @escaping @Sendable (TapDisableReason) -> Void) -> Bool {
        remove()
        let session = Session(onEvent: onEvent, onDisabled: onDisabled)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: listenOnly ? .listenOnly : .defaultTap, eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let session = Unmanaged<Session>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    session.onDisabled(type == .tapDisabledByTimeout ? .timeout : .userInput)
                    return Unmanaged.passUnretained(event)
                }
                let decision = session.onEvent(TapEvent(type: type.rawValue, x: event.location.x, y: event.location.y))
                return decision == .swallow ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(session).toOpaque()) else { return false }

        session.port = port
        let ready = DispatchSemaphore(value: 0)
        // The thread keeps the session alive for as long as callbacks can arrive.
        let thread = Thread {
            guard let port = session.port else { ready.signal(); return }
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            session.runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "rim.event-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        lock.withLock { self.session = session }
        return true
    }

    public func reenable() {
        if let port = lock.withLock({ session?.port }) { CGEvent.tapEnable(tap: port, enable: true) }
    }

    public func remove() {
        let old = lock.withLock { () -> Session? in
            defer { session = nil }
            return session
        }
        guard let old, let port = old.port else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        // Invalidating also removes the run loop source, so the thread exits.
        CFMachPortInvalidate(port)
        if let runLoop = old.runLoop { CFRunLoopStop(runLoop) }
    }
}

@MainActor
public final class SystemPasteboard: PasteboardAccess {
    private var history = FrontmostHistory(current: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    private var observer: NSObjectProtocol?
    private let board: NSPasteboard

    public init(board: NSPasteboard = .general) {
        self.board = board
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { self?.history.activated(app, at: ProcessInfo.processInfo.systemUptime) }
        }
    }

    isolated deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    public var changeCount: Int { board.changeCount }

    public func snapshot() -> PasteboardSnapshot? {
        let board = board
        return consistentRead(changeCount: { board.changeCount }) { count in
            PasteboardSnapshot(
                changeCount: count,
                types: Set((board.types ?? []).map(\.rawValue)),
                string: board.string(forType: .string),
                sourceBundleID: board.string(forType: NSPasteboard.PasteboardType("org.nspasteboard.source")),
                frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                recentBundleIDs: history.apps(within: ClipboardVault.pollInterval * 3,
                                              at: ProcessInfo.processInfo.systemUptime))
        }
    }

    public func write(_ string: String) -> Int {
        board.clearContents()
        board.setString(string, forType: .string)
        return board.changeCount
    }
}

@MainActor
public final class AXWindowController: WindowControlling {
    /// The app to act on when Boopnook's own panel is in front.
    private var lastOther = NSWorkspace.shared.frontmostApplication
    private var observer: NSObjectProtocol?

    public init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let pid = app?.processIdentifier, pid != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated { self?.lastOther = NSRunningApplication(processIdentifier: pid) }
        }
    }

    isolated deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    private func focusedWindow() -> AXUIElement? {
        let mine = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        guard let app = front?.processIdentifier == mine ? lastOther : front,
              app.processIdentifier != mine else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        // A hung app must not hang us.
        AXUIElementSetMessagingTimeout(element, 0.25)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func read<T: BitwiseCopyable>(_ window: AXUIElement, _ attribute: String, _ type: AXValueType, into initial: T) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var result = initial
        return AXValueGetValue(value as! AXValue, type, &result) ? result : nil
    }

    public func focusedWindowFrame() -> CGRect? {
        guard let window = focusedWindow(),
              let origin = read(window, kAXPositionAttribute, .cgPoint, into: CGPoint.zero),
              let size = read(window, kAXSizeAttribute, .cgSize, into: CGSize.zero) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    public func setFocusedWindowFrame(_ frame: CGRect) -> Bool {
        guard let window = focusedWindow() else { return false }
        var origin = frame.origin, size = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) else { return false }
        // Move, size, move: macOS clamps a size to the display the window is still on.
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        let sized = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        return sized == .success && moved == .success
    }
}

@MainActor
public final class SystemScreens: ScreenProviding {
    public init() {}

    public func screens() -> [ScreenInfo] {
        NSScreen.screens.enumerated().map { index, screen in
            let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            // Display ids can be reassigned on reconnect; the UUID follows the panel.
            let uuid = CGDisplayCreateUUIDFromDisplayID(number)
                .map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "display-\(number)"
            return ScreenInfo(uuid: uuid, frame: screen.frame, visibleFrame: screen.visibleFrame,
                              safeAreaTop: screen.safeAreaInsets.top,
                              auxiliaryLeft: screen.auxiliaryTopLeftArea,
                              auxiliaryRight: screen.auxiliaryTopRightArea,
                              isPrimary: index == 0)
        }
    }
}

/// Detects mirroring and the helper processes some meeting apps run while
/// sharing. It cannot see a browser-based share; the privacy shortcut covers that.
@MainActor
public final class SystemShareDetector: ScreenShareDetecting {
    static let helpers: Set<String> = [
        "us.zoom.CptHost", "us.zoom.caphost", "com.cisco.webexmeetingsapp.sharing", "com.microsoft.teams2.sharing",
    ]

    public init() {}

    public func observe(_ handler: @escaping @MainActor () -> Void) -> Lease {
        // Key-value observing, because launch notifications skip background
        // helpers, which is what the sharing helpers may be.
        let processes = NSWorkspace.shared.observe(\.runningApplications) { _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { handler() } }
        }
        let center = NotificationCenter.default
        let displays = center.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                          object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }
        return Lease {
            processes.invalidate()
            center.removeObserver(displays)
        }
    }

    public func isScreenShared() -> Bool {
        if NSWorkspace.shared.runningApplications.contains(where: { Self.helpers.contains($0.bundleIdentifier ?? "") }) {
            return true
        }
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 1 else { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return false }
        return ids.contains { CGDisplayIsInMirrorSet($0) != 0 }
    }
}

@MainActor
public final class MachLoadReader: LoadReading {
    private let host = mach_host_self()
    private var previous: (busy: UInt64, total: UInt64)?

    public init() {}

    public func cpuLoad() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        let busy = UInt64(ticks.0) + UInt64(ticks.1) + UInt64(ticks.3)
        let total = busy + UInt64(ticks.2)
        defer { previous = (busy, total) }
        guard let previous, total > previous.total, busy >= previous.busy else { return nil }
        return Double(busy - previous.busy) / Double(total - previous.total)
    }
}

@MainActor
public final class DefaultsPreferences: PreferenceStore {
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func string(_ key: String) -> String? { defaults.string(forKey: key) }
    public func set(_ value: String, for key: String) { defaults.set(value, forKey: key) }
}

/// Moments when cached state about the system may be wrong.
@MainActor
public enum SystemEvents {
    public static func observe(wake: @escaping @MainActor () -> Void,
                               accessibilityChanged: @escaping @MainActor () -> Void) -> Lease {
        let workspace = NSWorkspace.shared.notificationCenter
        let woke = workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { wake() }
        }
        // Posted when any app's Accessibility grant changes. The new value can
        // lag the notice, so read it a moment later.
        let distributed = DistributedNotificationCenter.default()
        let changed = distributed.addObserver(forName: Notification.Name("com.apple.accessibility.api"),
                                              object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { accessibilityChanged() }
            }
        }
        return Lease {
            workspace.removeObserver(woke)
            distributed.removeObserver(changed)
        }
    }
}

@MainActor
public final class DefaultsEnablement: EnablementStore {
    private let defaults: UserDefaults
    private let key = "enabledModules"
    private let firstLaunch: Set<String>

    public init(defaults: UserDefaults = .standard,
                firstLaunch: Set<String> = [
                    // Nothing here needs a permission or records anything.
                    IslandHUD.id.rawValue, ScreenShareGuard.id.rawValue, SceneController.id.rawValue,
                    FocusTimer.id.rawValue, KeepAwake.id.rawValue, PowerStatus.id.rawValue,
                    NowPlayingFeed.id.rawValue, FileShelf.id.rawValue, SystemMonitor.id.rawValue,
                    PetCompanion.id.rawValue, TodoList.id.rawValue, OutputWatch.id.rawValue, Reminders.id.rawValue,
                ]) {
        self.defaults = defaults
        self.firstLaunch = firstLaunch
    }

    public var enabled: Set<String> {
        get { defaults.stringArray(forKey: key).map(Set.init) ?? firstLaunch }
        set { defaults.set(newValue.sorted(), forKey: key) }
    }
}
