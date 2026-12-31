// Per-app volume with Core Audio process taps, written from CoreAudio's headers
// (CATapDescription.h, AudioHardware.h) and Apple's "Capturing system audio
// with Core Audio taps". No virtual driver is installed.
//
//   app ──► tap (this output device only) ──► private aggregate device ──► IOProc ──► same output
//
// The engine first listens through a tap that leaves the app audible. Once it
// has heard the app, it builds a second tap that mutes while read and renders
// the audio itself. macOS refuses to change a live tap's mute setting without
// permission (error '!hog'), so the two are built separately.
import CoreAudio
import Foundation
import RimCore
import RimModules
import RimRealtime

@MainActor
public final class ProcessTapEngineFactory: GainEngineFactory {
    private let scheduler: Scheduling

    public init(scheduler: Scheduling) { self.scheduler = scheduler }

    public func makeEngine(for spec: TapSpec) throws -> GainEngine {
        guard #available(macOS 14.4, *) else {
            throw AudioRouterError.unsupported("Per-app volume needs macOS 14.4 or later")
        }
        return try ProcessTapEngine(spec: spec, scheduler: scheduler)
    }
}

/// One tap, the aggregate device that reads it, and the IO callback.
@available(macOS 14.4, *)
private struct TapPipeline: @unchecked Sendable {
    private(set) var tap = AudioObjectID(kAudioObjectUnknown)
    private(set) var aggregate = AudioObjectID(kAudioObjectUnknown)
    private(set) var ioProc: AudioDeviceIOProcID?
    private(set) var render: OpaquePointer?

    /// Builds everything but runs nothing, which needs no permission.
    @MainActor
    init(spec: TapSpec, muted: Bool) throws {
        do {
            try build(spec, muted: muted)
        } catch {
            dismantle()
            throw error
        }
    }

    @MainActor
    private mutating func build(_ spec: TapSpec, muted: Bool) throws {
        guard let device = HAL.device(uid: spec.outputUID) else {
            throw AudioRouterError.transient("The output device went away")
        }
        guard HAL.streams(device, kAudioObjectPropertyScopeOutput).count == 1 else {
            throw AudioRouterError.unsupported("Outputs with several streams are not supported")
        }
        // A headset or interface may also be a microphone. Its streams come
        // before the tap's in the aggregate and must never be played back.
        let microphones = HAL.streams(device, kAudioObjectPropertyScopeInput).count

        // Only what goes to this device is captured and muted; an app playing
        // elsewhere is left where it is.
        let description = CATapDescription(processes: spec.processObjects, deviceUID: spec.outputUID, stream: 0)
        description.name = "Boopnook volume"
        description.isPrivate = true
        description.muteBehavior = muted ? .mutedWhenTapped : .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap), "create the tap")

        guard let format = HAL.value(tap, kAudioTapPropertyFormat, into: AudioStreamBasicDescription()),
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0,
              format.mBitsPerChannel == 32 else {
            throw AudioRouterError.unsupported("This output's sample format is not supported")
        }

        let composition: [String: Any] = [
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceNameKey: "Boopnook volume",
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceMainSubDeviceKey: spec.outputUID,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: spec.outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                               kAudioSubTapDriftCompensationKey: 1]],
        ]
        try check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregate),
                  "create the aggregate device")

        // If the tap's stream is not where we expect it, stop before anything is muted.
        let inputs = HAL.streams(aggregate, kAudioObjectPropertyScopeInput)
        guard inputs.count == microphones + 1 else {
            throw AudioRouterError.transient("Unexpected stream layout (\(inputs.count) inputs)")
        }

        guard let render = rim_render_create(UInt32(microphones)) else {
            throw AudioRouterError.transient("Out of memory")
        }
        self.render = render
        rim_render_set_gain(render, spec.gain)
        try check(AudioDeviceCreateIOProcID(aggregate, rim_render_io, UnsafeMutableRawPointer(render), &ioProc),
                  "add the IO callback")
        if microphones > 0 { try turnOffInputs(microphones, of: inputs.count) }
    }

    /// Without this the microphone would be opened, and its indicator lit.
    private func turnOffInputs(_ count: Int, of total: Int) throws {
        guard let ioProc else { return }
        let size = MemoryLayout<AudioHardwareIOProcStreamUsage>.size + (total - 1) * MemoryLayout<UInt32>.size
        let usage = UnsafeMutableRawPointer.allocate(
            byteCount: size, alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { usage.deallocate() }
        let countOffset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mNumberStreams)!
        let flagsOffset = countOffset + MemoryLayout<UInt32>.size
        usage.storeBytes(of: unsafeBitCast(ioProc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        usage.storeBytes(of: UInt32(total), toByteOffset: countOffset, as: UInt32.self)
        for index in 0..<total {
            usage.storeBytes(of: index < count ? 0 : 1,
                             toByteOffset: flagsOffset + index * MemoryLayout<UInt32>.size, as: UInt32.self)
        }
        var address = HAL.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        try check(AudioObjectSetPropertyData(aggregate, &address, 0, nil, UInt32(size), usage),
                  "turn off the microphone streams")
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        guard status == noErr else { throw AudioRouterError.transient("Could not \(step) (\(status))") }
    }

    var muteBehavior: CATapMuteBehavior? {
        var address = HAL.address(kAudioTapPropertyDescription)
        var reference: Unmanaged<CATapDescription>?
        var size = UInt32(MemoryLayout<Unmanaged<CATapDescription>?>.size)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &reference) == noErr else { return nil }
        return reference?.takeRetainedValue().muteBehavior
    }

    /// Stops and frees everything. May block if the audio server is wedged.
    func dismantle() {
        if let ioProc {
            AudioDeviceStop(aggregate, ioProc)
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
        }
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        if let render { rim_render_destroy(render) }
    }
}

@available(macOS 14.4, *)
@MainActor
final class ProcessTapEngine: GainEngine {
    private static let probeInterval: TimeInterval = 0.05
    private static let watchInterval: TimeInterval = 0.5

    var onInvalidated: (@MainActor () -> Void)?
    var onStateChange: (@MainActor () -> Void)?
    var isApplying: Bool { gate.isMuting }
    /// Loudest input the current tap delivered in its last interval.
    private(set) var lastPeak: Float = 0

    private var spec: TapSpec
    private let scheduler: Scheduling
    private var pipeline: TapPipeline?
    private var gate = TapGate()
    private var timer: Lease?
    private var listeners: [AudioListener] = []
    private var lastTick: TimeInterval = 0
    private let running: Bool
    /// Device start, stop and teardown, in order and off the main thread,
    /// because a wedged audio server can block any of them.
    private let queue = DispatchQueue(label: "rim.audio-engine")

    /// With `startIO` false nothing is ever run, so no permission is needed;
    /// the hardware check uses this.
    init(spec: TapSpec, scheduler: Scheduling, startIO: Bool = true) throws {
        self.spec = spec
        self.scheduler = scheduler
        running = startIO
        pipeline = try TapPipeline(spec: spec, muted: false)
        watchDevice()
        if startIO {
            start()
            watch(every: Self.probeInterval)
        }
    }

    var muteBehavior: CATapMuteBehavior? { pipeline?.muteBehavior }

    private func watchDevice() {
        guard let device = HAL.device(uid: spec.outputUID),
              let stream = HAL.streams(device, kAudioObjectPropertyScopeOutput).first else { return }
        let changes = [
            (device, HAL.address(kAudioDevicePropertyNominalSampleRate)),
            (device, HAL.address(kAudioDevicePropertyDeviceIsAlive)),
            (stream, HAL.address(kAudioStreamPropertyVirtualFormat)),
        ]
        listeners = changes.compactMap { object, address in
            AudioListener(object: object, address: address) { [weak self] in self?.onInvalidated?() }
        }
    }

    private func start() {
        guard let pipeline else { return }
        lastTick = ProcessInfo.processInfo.systemUptime
        queue.async { [weak self] in
            if AudioDeviceStart(pipeline.aggregate, pipeline.ioProc) != noErr {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.onInvalidated?() } }
            }
        }
    }

    /// Replaces the pipeline with a muting or an audible one. The new one is
    /// built first, so a failure leaves the old one in place.
    func rebuild(muted: Bool) throws {
        let next = try TapPipeline(spec: spec, muted: muted)
        retire()
        pipeline = next
        lastPeak = 0
        if muted, let render = next.render { rim_render_set_active(render, true) }
        if running { start() }
    }

    private func retire() {
        guard let old = pipeline else { return }
        pipeline = nil
        if let render = old.render { rim_render_set_active(render, false) }
        queue.async { old.dismantle() }
    }

    private func watch(every interval: TimeInterval) {
        timer?.cancel()
        timer = scheduler.repeating(every: interval) { [weak self] in self?.tick() }
    }

    private func tick() {
        guard let render = pipeline?.render else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lastPeak = rim_render_take_peak(render)
        let action = gate.observe(peak: lastPeak, elapsed: now - lastTick)
        lastTick = now
        switch action {
        case .none:
            return
        case .mute:
            do {
                try rebuild(muted: true)
            } catch {
                gate.muteFailed()
                onInvalidated?()
                return
            }
            watch(every: Self.watchInterval)
        case .release:
            // Silencing the muting pipeline comes first: if the audible one
            // cannot be built, the app must still get its output back.
            do {
                try rebuild(muted: false)
            } catch {
                retire()
                onInvalidated?()
                return
            }
            watch(every: Self.probeInterval)
        }
        onStateChange?()
    }

    func setGain(_ gain: Float) {
        spec.gain = gain
        if let render = pipeline?.render { rim_render_set_gain(render, gain) }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        for listener in listeners { listener.cancel() }
        listeners = []
        gate = TapGate()
        retire()
    }

    /// Waits for queued teardown, so a command-line check can exit cleanly.
    /// False if the audio server has not finished in time.
    func drain(timeout: TimeInterval = 5) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }
}
