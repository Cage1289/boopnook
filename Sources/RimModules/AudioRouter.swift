import Foundation
import RimCore

public struct AudioOutputDevice: Equatable, Sendable {
    public var uid: String
    public var name: String
    /// Aggregate and virtual devices are other software's loopbacks.
    public var isVirtualOrAggregate: Bool
    public var isAirPlay: Bool
    public init(uid: String, name: String, isVirtualOrAggregate: Bool = false, isAirPlay: Bool = false) {
        self.uid = uid
        self.name = name
        self.isVirtualOrAggregate = isVirtualOrAggregate
        self.isAirPlay = isAirPlay
    }

    public var canBeTapped: Bool { !isVirtualOrAggregate && !isAirPlay }
}

public struct AudioProcess: Equatable, Sendable {
    public var objectID: UInt32
    public var pid: Int32
    public var bundleID: String
    /// The app this process belongs to; helpers share their app's.
    public var appID: String
    public var name: String
    public var isPlaying: Bool
    /// False for daemons and system sounds, which are not listed.
    public var isUserApp: Bool

    public init(objectID: UInt32, pid: Int32, bundleID: String, name: String? = nil,
                isPlaying: Bool = true, isUserApp: Bool = true) {
        self.objectID = objectID
        self.pid = pid
        self.bundleID = bundleID
        self.appID = Self.appID(for: bundleID)
        self.name = name ?? bundleID
        self.isPlaying = isPlaying
        self.isUserApp = isUserApp
    }

    /// Browsers and chat apps play from helper processes named after them.
    public static func appID(for bundleID: String) -> String {
        guard let helper = bundleID.range(of: ".helper", options: .caseInsensitive),
              helper.lowerBound > bundleID.startIndex else { return bundleID }
        return String(bundleID[..<helper.lowerBound])
    }
}

/// One app that needs a tap.
public struct TapSpec: Equatable, Sendable {
    public var bundleID: String
    public var processObjects: [UInt32]
    public var outputUID: String
    public var gain: Float

    public init(bundleID: String, processObjects: [UInt32], outputUID: String, gain: Float) {
        self.bundleID = bundleID
        self.processObjects = processObjects
        self.outputUID = outputUID
        self.gain = gain
    }
}

public enum AudioRoutingPlanner {
    /// Call apps (re-rendered audio can echo when sharing), pro audio and other routers.
    static let bypassPrefixes = [
        "us.zoom.", "com.hnc.discord", "com.microsoft.teams", "com.apple.facetime", "cisco-systems.spark",
        "com.cisco.webex", "com.tinyspeck.slackmacgap", "net.whatsapp.",
        "com.apple.logic", "com.ableton.", "com.avid.", "com.rogueamoeba.",
    ]

    public static func isBypassed(_ appID: String) -> Bool {
        let lowered = appID.lowercased()
        return bypassPrefixes.contains(where: lowered.hasPrefix)
    }

    /// Which taps should exist. Apps at 100% and silent apps get none.
    public static func plan(processes: [AudioProcess], volumes: [String: Double],
                            output: AudioOutputDevice?, ownPID: Int32) -> [TapSpec] {
        // Rendering into a loopback can feed the tap its own output.
        guard let output, output.canBeTapped else { return [] }
        let byApp = Dictionary(grouping: processes.filter { $0.pid != ownPID }, by: \.appID)
        return byApp.compactMap { appID, members -> TapSpec? in
            guard members.contains(where: \.isPlaying), !isBypassed(appID),
                  let volume = volumes[appID], volume.isFinite else { return nil }
            let gain = Float(min(2, max(0, volume)))
            guard abs(gain - 1) > 0.005 else { return nil }
            return TapSpec(bundleID: appID, processObjects: members.map(\.objectID).sorted(),
                           outputUID: output.uid, gain: gain)
        }.sorted { $0.bundleID < $1.bundleID }
    }
}

@MainActor
public protocol AudioSystem: AnyObject {
    var ownPID: Int32 { get }
    func defaultOutput() -> AudioOutputDevice?
    func processes() -> [AudioProcess]
    /// Device, default output, process list and playback changes.
    func observeChanges(_ handler: @escaping @MainActor () -> Void) -> Lease
    func observeSleep(_ handler: @escaping @MainActor () -> Void) -> Lease
    func observeWake(_ handler: @escaping @MainActor () -> Void) -> Lease
}

@MainActor
public protocol GainEngine: AnyObject {
    /// True once the app's audio has been heard and the new level is applied.
    var isApplying: Bool { get }
    /// The engine can no longer be trusted: format changed or device gone.
    var onInvalidated: (@MainActor () -> Void)? { get set }
    var onStateChange: (@MainActor () -> Void)? { get set }
    func setGain(_ gain: Float)
    /// Must restore the app's own output before returning.
    func stop()
}

public enum AudioRouterError: Error, Equatable, Sendable {
    /// Retrying will not help.
    case unsupported(String)
    /// Worth another try once the hardware settles.
    case transient(String)

    public var message: String {
        switch self {
        case .unsupported(let text), .transient(let text): return text
        }
    }
}

@MainActor
public protocol GainEngineFactory: AnyObject {
    func makeEngine(for spec: TapSpec) throws -> GainEngine
}

/// A row in the mixer.
public struct AudioApp: Equatable, Sendable, Identifiable {
    public enum Status: Equatable, Sendable {
        /// At 100%, or not playing.
        case untouched
        case adjusted
        /// Tapped but no audio heard yet: usually a missing permission.
        case listening
        /// A call or pro audio app Boopnook leaves alone.
        case leftAlone
    }
    public let id: String
    public let name: String
    public let volume: Double
    public let isPlaying: Bool
    public let status: Status

    public init(id: String, name: String, volume: Double, isPlaying: Bool, status: Status) {
        self.id = id
        self.name = name
        self.volume = volume
        self.isPlaying = isPlaying
        self.status = status
    }
}

public struct AudioAppsChanged: RimEvent { public init() {} }

public final class AudioRouter: RimModule {
    public static let id = ModuleID("audio-router")
    public static let title = "Per-app Volume"
    public static let requiredPermissions: Set<Permission> = [.audioCapture]
    public static let estimatedIdleCost = IdleCost.none
    public static let exclusiveResources: Set<ExclusiveResource> = [.perAppAudio]

    /// Device changes arrive in bursts while hardware settles.
    public static let settleDelay: TimeInterval = 0.3
    public static let wakeDelay: TimeInterval = 2
    /// Keeps a tap through a pause or a track change.
    public static let lingerDelay: TimeInterval = 4
    static let maximumRetries = 3
    /// Failures are forgotten after this long without another.
    static let forgetDelay: TimeInterval = 30

    private let context: ModuleContext
    private let system: AudioSystem
    private let factory: GainEngineFactory
    private let save: @MainActor ([String: Double]) -> Void
    private var engines: [String: (spec: TapSpec, engine: GainEngine)] = [:]
    private var lingering: [String: Lease] = [:]
    private var pending: Lease?
    private var suspended = false
    /// Failures per exact tap. Building a tap changes the device list, so a
    /// device change alone must not clear these, or a failing tap loops forever.
    private var strikes: [String: Int] = [:]
    private var forget: Lease?
    /// The processes as last reported, so drawing the mixer costs no HAL calls.
    private var seen: [AudioProcess] = []
    private var output: AudioOutputDevice?
    public private(set) var volumes: [String: Double]
    public private(set) var lastError: String?

    public init(context: ModuleContext, system: AudioSystem, factory: GainEngineFactory,
                volumes: [String: Double] = [:],
                save: @escaping @MainActor ([String: Double]) -> Void = { _ in }) {
        self.context = context
        self.system = system
        self.factory = factory
        self.volumes = volumes
        self.save = save
    }

    /// Why a slider is not doing anything, for the user.
    public var trouble: String? {
        if let lastError { return lastError }
        guard let output, !output.canBeTapped, !apps().isEmpty else { return nil }
        return "macOS can't set each app's volume on \(output.name)"
    }

    public var activeSpecs: [TapSpec] { engines.values.map(\.spec).sorted { $0.bundleID < $1.bundleID } }

    public func start() throws {
        context.scope.hold(system.observeChanges { [weak self] in self?.devicesChanged() })
        context.scope.hold(system.observeSleep { [weak self] in self?.sleep() })
        context.scope.hold(system.observeWake { [weak self] in self?.wake() })
        reconcile()
    }

    public func stop() {
        pending?.cancel()
        pending = nil
        tearDownEngines()
    }

    public func setVolume(_ volume: Double, for appID: String) {
        guard volume.isFinite else { return }
        let level = min(2, max(0, volume))
        volumes[appID] = abs(level - 1) <= 0.005 ? nil : level
        save(volumes)
        // Asking again is a reason to try again.
        strikes = strikes.filter { !$0.key.hasPrefix(appID + "|") }
        // A dragged slider only needs the gain changed.
        if let current = engines[appID], volumes[appID] != nil, lingering[appID] == nil {
            var spec = current.spec
            spec.gain = Float(level)
            current.engine.setGain(spec.gain)
            engines[appID] = (spec, current.engine)
            context.bus.publish(AudioAppsChanged())
            return
        }
        reconcile()
    }

    public func volume(for appID: String) -> Double { volumes[appID] ?? 1 }

    /// Apps to show: playing now, or running with a saved level.
    public func apps() -> [AudioApp] {
        let processes = seen.filter { $0.pid != system.ownPID }
        return Dictionary(grouping: processes, by: \.appID).compactMap { appID, members -> AudioApp? in
            let playing = members.contains(where: \.isPlaying)
            let saved = volumes[appID] != nil
            guard saved || (playing && members.contains(where: \.isUserApp)) else { return nil }
            let status: AudioApp.Status
            if AudioRoutingPlanner.isBypassed(appID) {
                status = .leftAlone
            } else if let current = engines[appID] {
                status = current.engine.isApplying ? .adjusted : .listening
            } else {
                status = .untouched
            }
            let name = members.first { $0.name != $0.bundleID }?.name ?? members[0].name
            return AudioApp(id: appID, name: name, volume: volume(for: appID), isPlaying: playing, status: status)
        }.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    private func devicesChanged() {
        // Asleep or just woken: the wake timer reconciles, and must not be replaced.
        guard !suspended else { return }
        // Release stale taps now: a muted app with a vanished output stays silent.
        seen = system.processes()
        output = system.defaultOutput()
        dropStale(processes: seen, output: output)
        schedule(Self.settleDelay)
        context.bus.publish(AudioAppsChanged())
    }

    /// Engines do not survive sleep reliably; hand audio back before it.
    private func sleep() {
        suspended = true
        pending?.cancel()
        tearDownEngines()
    }

    private func wake() {
        strikes = [:]
        suspended = true
        tearDownEngines()
        schedule(Self.wakeDelay) { [weak self] in self?.suspended = false }
    }

    private func schedule(_ delay: TimeInterval, before: @escaping @MainActor () -> Void = {}) {
        pending?.cancel()
        let lease = context.scheduler.after(delay) { [weak self] in
            before()
            self?.reconcile()
        }
        context.scope.hold(lease)
        pending = lease
    }

    private func dropStale(processes: [AudioProcess], output: AudioOutputDevice?) {
        for (appID, current) in engines {
            let members = processes.filter { $0.appID == appID }.map(\.objectID).sorted()
            if output?.uid != current.spec.outputUID || output?.canBeTapped != true
                || members != current.spec.processObjects {
                drop(appID)
            }
        }
    }

    private func drop(_ appID: String) {
        lingering.removeValue(forKey: appID)?.cancel()
        engines.removeValue(forKey: appID)?.engine.stop()
    }

    /// Not wanted any more, but cheap to keep for a moment.
    private func linger(_ appID: String) {
        engines[appID]?.engine.setGain(Float(volume(for: appID)))
        guard lingering[appID] == nil else { return }
        let lease = context.scheduler.after(Self.lingerDelay) { [weak self] in
            self?.drop(appID)
            self?.context.bus.publish(AudioAppsChanged())
        }
        context.scope.hold(lease)
        lingering[appID] = lease
    }

    public func reconcile() {
        guard !suspended else { return }
        let processes = system.processes()
        seen = processes
        output = system.defaultOutput()
        dropStale(processes: processes, output: output)
        let wanted = AudioRoutingPlanner.plan(processes: processes, volumes: volumes,
                                              output: output, ownPID: system.ownPID)
        for appID in engines.keys where !wanted.contains(where: { $0.bundleID == appID }) { linger(appID) }
        for spec in wanted {
            lingering.removeValue(forKey: spec.bundleID)?.cancel()
            if let current = engines[spec.bundleID] {
                current.engine.setGain(spec.gain)
                engines[spec.bundleID] = (spec, current.engine)
            } else {
                make(spec)
            }
        }
        context.bus.publish(AudioAppsChanged())
    }

    private func key(_ spec: TapSpec) -> String {
        "\(spec.bundleID)|\(spec.outputUID)|\(spec.processObjects)"
    }

    @discardableResult
    private func strike(_ spec: TapSpec, _ count: Int = 1) -> Int {
        let total = strikes[key(spec), default: 0] + count
        strikes[key(spec)] = total
        forget?.cancel()
        let lease = context.scheduler.after(Self.forgetDelay) { [weak self] in self?.strikes = [:] }
        context.scope.hold(lease)
        forget = lease
        return total
    }

    private func make(_ spec: TapSpec) {
        guard strikes[key(spec), default: 0] <= Self.maximumRetries else { return }
        do {
            let engine = try factory.makeEngine(for: spec)
            engine.onInvalidated = { [weak self] in
                guard let self else { return }
                drop(spec.bundleID)
                let count = strike(spec)
                schedule(Self.settleDelay * Double(count))
            }
            engine.onStateChange = { [context] in context.bus.publish(AudioAppsChanged()) }
            engines[spec.bundleID] = (spec, engine)
            lastError = nil
        } catch {
            let failure = error as? AudioRouterError ?? .unsupported(String(describing: error))
            lastError = failure.message
            // A device can refuse a tap while it renegotiates its format.
            if case .transient = failure {
                let count = strike(spec)
                if count <= Self.maximumRetries { schedule(0.5 * Double(count)) }
            } else {
                strike(spec, Self.maximumRetries + 1)
            }
        }
    }

    private func tearDownEngines() {
        for appID in Array(engines.keys) { drop(appID) }
    }
}
