// The calendar, the day book on disk, the display's brightness, and the few
// switches that belong to macOS.
import AppKit
import EventKit
import RimCore
import RimModules
import ServiceManagement

@MainActor
public final class SystemCalendar: CalendarReading {
    private let store = EKEventStore()

    public init() {}

    public func events(from: Date, to: Date) -> [CalendarEvent] {
        store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil)).compactMap { event in
            guard event.status != .canceled,
                  event.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) != true,
                  let start = event.startDate, let end = event.endDate else { return nil }
            return CalendarEvent(id: event.eventIdentifier ?? "\(start.timeIntervalSince1970)",
                                 title: event.title?.isEmpty == false ? event.title : "Untitled",
                                 start: start, end: end, isAllDay: event.isAllDay,
                                 call: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes]))
        }
    }

    public func observe(_ handler: @escaping @MainActor () -> Void) -> Lease {
        let center = NotificationCenter.default
        let changed = center.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }
        // Timers stand still while the Mac sleeps; the clock does not.
        let workspace = NSWorkspace.shared.notificationCenter
        let woke = workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }
        return Lease {
            center.removeObserver(changed)
            workspace.removeObserver(woke)
        }
    }
}

/// The to-dos and the note, in one file only this user can read.
@MainActor
public final class DayBookFile: DayBookStore {
    private let url: URL

    /// Brings along what was saved under the app's first name, unless there is newer.
    public init(support: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support", isDirectory: true)) {
        let folder = support.appendingPathComponent("Boopnook", isDirectory: true)
        let before = support.appendingPathComponent("Rim", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) { try? FileManager.default.moveItem(at: before, to: folder) }
        url = folder.appendingPathComponent("daybook.json")
    }

    public func load() -> DayBook? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let book = try? JSONDecoder().decode(DayBook.self, from: data) { return book }
        // Not ours to throw away: it is set aside, and a fresh one begun.
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent("daybook-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return nil
    }

    public func save(_ book: DayBook) {
        let files = FileManager.default, folder = url.deletingLastPathComponent()
        try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let coder = JSONEncoder()
        coder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? coder.encode(book), (try? data.write(to: url, options: .atomic)) != nil else {
            return NSLog("Boopnook could not save the to-dos")
        }
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// The built-in display's brightness. macOS has no public way to hear about it,
/// so this looks the calls up by name and does nothing if they are not there.
@MainActor
public final class SystemBrightness: BrightnessSource {
    private typealias Register = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?, CFNotificationCallback) -> Int32
    private typealias Unregister = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?) -> Int32
    private typealias Read = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

    /// The callback carries no context that can be trusted, so there is one ear.
    private static var handler: (@MainActor (Double) -> Void)?
    private static var display: CGDirectDisplayID = 0
    private static var read: Read?

    private let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    public init() {}

    private func call<T>(_ name: String, as type: T.Type) -> T? {
        library.flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: type) }
    }

    private static func builtIn() -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// The level now, or nil when it cannot be told.
    public func level() -> Double? {
        guard let display = Self.builtIn(), let read = call("DisplayServicesGetBrightness", as: Read.self) else { return nil }
        var value: Float = 0
        return read(display, &value) == 0 ? Double(value) : nil
    }

    public func observeBrightness(_ handler: @escaping @MainActor (Double) -> Void) -> Lease {
        guard let display = Self.builtIn(), let level = level(),
              let read = call("DisplayServicesGetBrightness", as: Read.self),
              let register = call("DisplayServicesRegisterForBrightnessChangeNotifications", as: Register.self),
              let unregister = call("DisplayServicesUnregisterForBrightnessChangeNotifications", as: Unregister.self)
        else { return Lease {} }
        Self.handler = handler
        Self.display = display
        Self.read = read
        let status = register(display, nil) { _, _, _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { SystemBrightness.changed() } }
        }
        guard status == 0 else {
            Self.handler = nil
            return Lease {}
        }
        // Where it stands, so the first key press has something to move from.
        handler(level)
        return Lease {
            Self.handler = nil
            _ = unregister(display, nil)
        }
    }

    private static func changed() {
        var value: Float = 0
        guard let handler, let read, read(display, &value) == 0 else { return }
        handler(Double(value))
    }
}

@MainActor
public enum LoginItem {
    public static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    /// macOS wants the user to agree in System Settings.
    public static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// Returns what went wrong, if anything did.
    public static func set(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

@MainActor
public enum SystemPanes {
    /// A page of Privacy & Security.
    public static func open(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") {
            NSWorkspace.shared.open(url)
        }
    }
}

extension SystemScreens {
    /// Display names, by the identifiers used elsewhere.
    public func names() -> [(id: String, name: String)] {
        zip(screens(), NSScreen.screens).map { ($0.uuid, $1.localizedName) }
    }
}
