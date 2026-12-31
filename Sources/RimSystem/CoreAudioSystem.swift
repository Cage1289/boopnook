import AppKit
import CoreAudio
import RimCore
import RimModules

/// The Core Audio property reads used here.
enum HAL {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ element: UInt32 = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func value<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                          scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                          element: UInt32 = kAudioObjectPropertyElementMain,
                                          into initial: T) -> T? {
        var address = address(selector, scope, element)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var reference: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &reference) == noErr else { return nil }
        // The caller owns the returned string.
        return reference.map { $0.takeRetainedValue() as String }
    }

    static func list(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                     scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func streams(_ device: AudioObjectID, _ scope: AudioObjectPropertyScope) -> [AudioObjectID] {
        list(device, kAudioDevicePropertyStreams, scope: scope)
    }

    static func device(uid: String) -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyTranslateUIDToDevice)
        let string = uid as CFString
        var reference = Unmanaged.passUnretained(string)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = withExtendedLifetime(string) {
            AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<Unmanaged<CFString>>.size),
                                       &reference, &size, &device)
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    @available(macOS 14.4, *)
    static func processObject(pid: pid_t) -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<pid_t>.size),
                                                &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }
}

/// One Core Audio listener, registered with a C function pointer so that
/// removal matches. A block listener bridged from Swift does not reliably remove.
final class AudioListener: @unchecked Sendable {
    private let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private var handler: (@MainActor () -> Void)?

    private static let callback: AudioObjectPropertyListenerProc = { _, _, _, client in
        guard let client else { return noErr }
        let listener = Unmanaged<AudioListener>.fromOpaque(client).takeUnretainedValue()
        DispatchQueue.main.async { MainActor.assumeIsolated { listener.handler?() } }
        return noErr
    }

    @MainActor
    init?(object: AudioObjectID, address: AudioObjectPropertyAddress, handler: @escaping @MainActor () -> Void) {
        self.object = object
        self.address = address
        self.handler = handler
        let client = Unmanaged.passRetained(self)
        guard AudioObjectAddPropertyListener(object, &self.address, Self.callback, client.toOpaque()) == noErr else {
            client.release()
            return nil
        }
    }

    @MainActor
    func cancel() {
        guard handler != nil else { return }
        handler = nil
        let client = Unmanaged.passUnretained(self)
        AudioObjectRemovePropertyListener(object, &address, Self.callback, client.toOpaque())
        // Released late: a callback may already be on its way in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { client.release() }
    }
}

@MainActor
public final class CoreAudioSystem: AudioSystem, VolumeSource, OutputControlling {
    public init() {}

    public var ownPID: Int32 { ProcessInfo.processInfo.processIdentifier }

    private func defaultOutputID() -> AudioObjectID? {
        let id = HAL.value(HAL.system, kAudioHardwarePropertyDefaultOutputDevice, into: AudioObjectID(0))
        return id == 0 ? nil : id
    }

    public func defaultOutput() -> AudioOutputDevice? {
        guard let id = defaultOutputID(), let uid = HAL.string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let transport = HAL.value(id, kAudioDevicePropertyTransportType, into: UInt32(0)) ?? 0
        let loopback = [kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate,
                        kAudioDeviceTransportTypeVirtual].contains(transport)
        return AudioOutputDevice(uid: uid, name: HAL.string(id, kAudioObjectPropertyName) ?? "Output",
                                 isVirtualOrAggregate: loopback,
                                 isAirPlay: transport == kAudioDeviceTransportTypeAirPlay)
    }

    private func processObjects() -> [AudioObjectID] {
        guard #available(macOS 14.4, *) else { return [] }
        return HAL.list(HAL.system, kAudioHardwarePropertyProcessObjectList)
    }

    public func processes() -> [AudioProcess] {
        guard #available(macOS 14.4, *) else { return [] }
        return processObjects().compactMap { id -> AudioProcess? in
            guard let pid = HAL.value(id, kAudioProcessPropertyPID, into: pid_t(0)),
                  let bundleID = HAL.string(id, kAudioProcessPropertyBundleID), !bundleID.isEmpty else { return nil }
            let playing = (HAL.value(id, kAudioProcessPropertyIsRunningOutput, into: UInt32(0)) ?? 0) != 0
            // Safari and other web views play from a shared system process.
            if bundleID == "com.apple.WebKit.GPU" {
                return AudioProcess(objectID: id, pid: pid, bundleID: bundleID, name: "Safari and web views",
                                    isPlaying: playing)
            }
            let app = NSRunningApplication.runningApplications(
                withBundleIdentifier: AudioProcess.appID(for: bundleID)).first
                ?? NSRunningApplication(processIdentifier: pid)
            return AudioProcess(objectID: id, pid: pid, bundleID: bundleID, name: app?.localizedName,
                                isPlaying: playing,
                                isUserApp: app.map { $0.activationPolicy != .prohibited } ?? false)
        }
    }

    private func listen(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress,
                        _ handler: @escaping @MainActor () -> Void) -> AudioListener? {
        AudioListener(object: object, address: address, handler: handler)
    }

    public func observeChanges(_ handler: @escaping @MainActor () -> Void) -> Lease {
        final class Watch {
            var system: [AudioListener] = []
            var playback: [AudioListener] = []
        }
        let watch = Watch()
        // Each process reports for itself when its audio starts or stops. Only
        // `IsRunning` is announced: `IsRunningOutput` can be read but its
        // listeners are never called, so nothing that starts later is heard.
        let watchPlayback: @MainActor () -> Void = { [weak self] in
            for listener in watch.playback { listener.cancel() }
            guard let self, #available(macOS 14.4, *) else { return }
            watch.playback = processObjects().compactMap {
                listen($0, HAL.address(kAudioProcessPropertyIsRunning), handler)
            }
        }
        watch.system = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice]
            .compactMap { listen(HAL.system, HAL.address($0), handler) }
        if #available(macOS 14.4, *),
           let list = listen(HAL.system, HAL.address(kAudioHardwarePropertyProcessObjectList), {
               watchPlayback()
               handler()
           }) {
            watch.system.append(list)
        }
        watchPlayback()
        return Lease {
            for listener in watch.system + watch.playback { listener.cancel() }
            watch.system = []
            watch.playback = []
        }
    }

    public func observeSleep(_ handler: @escaping @MainActor () -> Void) -> Lease {
        observe(NSWorkspace.willSleepNotification, handler)
    }

    public func observeWake(_ handler: @escaping @MainActor () -> Void) -> Lease {
        observe(NSWorkspace.didWakeNotification, handler)
    }

    private func observe(_ name: Notification.Name, _ handler: @escaping @MainActor () -> Void) -> Lease {
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }
        return Lease { center.removeObserver(token) }
    }

    private func outputVolume() -> Double? {
        guard let id = defaultOutputID() else { return nil }
        // Element 0 is the master control; many devices only have channels 1 and 2.
        let level = [UInt32(0), 1, 2].lazy.compactMap {
            HAL.value(id, kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput,
                      element: $0, into: Float(0))
        }.first
        return level.map(Double.init)
    }

    private func isMuted() -> Bool {
        defaultOutputID().flatMap {
            HAL.value($0, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, into: UInt32(0))
        } == 1
    }

    public func observeVolume(_ handler: @escaping @MainActor (Double, Bool) -> Void) -> Lease {
        final class Watch {
            var device: [AudioListener] = []
            var defaults: AudioListener?
        }
        let watch = Watch()
        let report: @MainActor () -> Void = { [weak self] in
            guard let self, let level = outputVolume() else { return }
            handler(level, isMuted())
        }
        let attach: @MainActor () -> Void = { [weak self] in
            for listener in watch.device { listener.cancel() }
            guard let self, let id = defaultOutputID() else { watch.device = []; return }
            watch.device = [UInt32(0), 1, 2].compactMap {
                listen(id, HAL.address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeOutput, $0), report)
            } + [listen(id, HAL.address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput), report)].compactMap { $0 }
        }
        watch.defaults = listen(HAL.system, HAL.address(kAudioHardwarePropertyDefaultOutputDevice), attach)
        attach()
        return Lease {
            watch.defaults?.cancel()
            for listener in watch.device { listener.cancel() }
            watch.device = []
        }
    }

    // MARK: outputs

    private func isPrivateAggregate(_ id: AudioObjectID) -> Bool {
        var address = HAL.address(kAudioAggregateDevicePropertyComposition)
        var reference: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &reference) == noErr,
              let facts = reference?.takeRetainedValue() as? [String: Any] else { return true }
        return (facts[kAudioAggregateDeviceIsPrivateKey] as? NSNumber)?.boolValue ?? false
    }

    public func outputs() -> [SoundOutput] {
        let current = defaultOutputID()
        return HAL.list(HAL.system, kAudioHardwarePropertyDevices).compactMap { id in
            guard !HAL.streams(id, kAudioDevicePropertyScopeOutput).isEmpty,
                  (HAL.value(id, kAudioDevicePropertyIsHidden, into: UInt32(0)) ?? 0) == 0,
                  // Some apps add devices of their own that macOS will not send sound to.
                  HAL.value(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: kAudioDevicePropertyScopeOutput,
                            into: UInt32(0)) != 0,
                  let uid = HAL.string(id, kAudioDevicePropertyDeviceUID),
                  let name = HAL.string(id, kAudioObjectPropertyName) else { return nil }
            let kind: SoundOutput.Kind
            switch HAL.value(id, kAudioDevicePropertyTransportType, into: UInt32(0)) ?? 0 {
            // Made in Audio MIDI Setup, unless private: those are plumbing, Boopnook's own included.
            case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate:
                guard id == current || !isPrivateAggregate(id) else { return nil }
                kind = .other
            case kAudioDeviceTransportTypeBuiltIn: kind = .builtIn
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: kind = .wireless
            case kAudioDeviceTransportTypeAirPlay: kind = .airPlay
            case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: kind = .display
            default: kind = .other
            }
            return SoundOutput(id: uid, name: name, kind: kind, isCurrent: id == current)
        }
    }

    public func choose(_ id: String) {
        guard var device = HAL.device(uid: id) else { return }
        var address = HAL.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectSetPropertyData(HAL.system, &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &device)
    }

    public func observeOutputs(_ handler: @escaping @MainActor () -> Void) -> Lease {
        let listener = listen(HAL.system, HAL.address(kAudioHardwarePropertyDefaultOutputDevice), handler)
        return Lease { listener?.cancel() }
    }

    /// Asks macOS's own reporting tool, once, when something has just connected.
    public func battery(of name: String, reply: @escaping @MainActor (Double?) -> Void) {
        Task.detached(priority: .utility) {
            // The level arrives a moment after the sound does.
            try? await Task.sleep(for: .seconds(1))
            let level = Self.report().flatMap { AccessoryBattery.level(of: name, in: $0) }
            await reply(level)
        }
    }

    private nonisolated static func report() -> Data? {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["SPBluetoothDataType", "-json"]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if task.isRunning { task.terminate() } }
        return try? pipe.fileHandleForReading.readToEnd()
    }
}
