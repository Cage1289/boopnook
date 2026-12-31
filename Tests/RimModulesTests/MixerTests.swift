import CoreAudio
import Testing
import RimCore
import RimModules
import RimRealtime
import TestSupport

/// Runs one real IO cycle of the C renderer over hand-built buffers.
private func render(_ engine: OpaquePointer, inputs: [[Float]], frames: Int) -> [Float] {
    let input = AudioBufferList.allocate(maximumBuffers: inputs.count)
    let storage = inputs.map { samples -> UnsafeMutableBufferPointer<Float> in
        let buffer = UnsafeMutableBufferPointer<Float>.allocate(capacity: samples.count)
        _ = buffer.initialize(from: samples)
        return buffer
    }
    for (index, buffer) in storage.enumerated() {
        input[index] = AudioBuffer(mNumberChannels: UInt32(buffer.count / frames),
                                   mDataByteSize: UInt32(buffer.count * MemoryLayout<Float>.size),
                                   mData: UnsafeMutableRawPointer(buffer.baseAddress))
    }
    let out = UnsafeMutableBufferPointer<Float>.allocate(capacity: frames * 2)
    out.initialize(repeating: 9)
    let output = AudioBufferList.allocate(maximumBuffers: 1)
    output[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(out.count * MemoryLayout<Float>.size),
                            mData: UnsafeMutableRawPointer(out.baseAddress))
    defer {
        storage.forEach { $0.deallocate() }
        out.deallocate()
        free(input.unsafeMutablePointer)
        free(output.unsafeMutablePointer)
    }
    rim_render_process(engine, input.unsafePointer, output.unsafeMutablePointer)
    return Array(out)
}

@Suite struct RendererTests {
    private let microphone = [Float](repeating: 0.8, count: 8)
    private let music = [Float](repeating: 0.5, count: 8)

    @Test func inactiveOutputIsSilentButTheTapIsStillMeasured() {
        let engine = rim_render_create(1)!
        defer { rim_render_destroy(engine) }
        #expect(render(engine, inputs: [microphone, music], frames: 4) == [Float](repeating: 0, count: 8))
        #expect(rim_render_take_peak(engine) == 0.5, "the microphone stream is not measured")
        #expect(rim_render_take_peak(engine) == 0)
    }

    @Test func gainRampsFromUnityAndNeverUsesTheMicrophoneStream() {
        let engine = rim_render_create(1)!
        defer { rim_render_destroy(engine) }
        rim_render_set_gain(engine, 0.5)
        rim_render_set_active(engine, true)
        let first = render(engine, inputs: [microphone, music], frames: 4)
        #expect(first[0] < 0.5 && first[0] > 0.25)
        #expect(first[6] == 0.25)
        #expect(render(engine, inputs: [microphone, music], frames: 4) == [Float](repeating: 0.25, count: 8))
    }

    @Test func boostNeverExceedsFullScaleAndUnityIsBitExact() {
        let engine = rim_render_create(0)!
        defer { rim_render_destroy(engine) }
        rim_render_set_active(engine, true)
        let loud: [Float] = [0.99, -0.99, 0.95, -0.95, 0.1, -0.1, 1, -1]
        #expect(render(engine, inputs: [loud], frames: 4) == loud)
        rim_render_set_gain(engine, 2)
        _ = render(engine, inputs: [loud], frames: 4)
        let boosted = render(engine, inputs: [loud], frames: 4)
        #expect(boosted.allSatisfy { abs($0) <= 1 })
        #expect(boosted[0] > 0.99 && boosted[1] < -0.99 && boosted[4] == 0.2)
    }

    @Test func aMissingTapStreamProducesSilence() {
        let engine = rim_render_create(3)!
        defer { rim_render_destroy(engine) }
        rim_render_set_active(engine, true)
        #expect(render(engine, inputs: [microphone], frames: 4) == [Float](repeating: 0, count: 8))
    }
}

@Suite struct TapGateTests {
    @Test func withoutPermissionTheAppIsNeverMuted() {
        var gate = TapGate()
        for _ in 0..<1000 { #expect(gate.observe(peak: 0, elapsed: 0.05) == .none) }
        #expect(!gate.isMuting)
    }

    @Test func mutesOnFirstSoundAndReleasesAfterLongSilence() {
        var gate = TapGate()
        #expect(gate.observe(peak: 0.2, elapsed: 0.05) == .mute)
        #expect(gate.observe(peak: 0.2, elapsed: 0.5) == .none)
        #expect(gate.observe(peak: 0, elapsed: TapGate.silenceLimit - 1) == .none)
        #expect(gate.observe(peak: 0.1, elapsed: 0.5) == .none, "sound resets the count")
        #expect(gate.observe(peak: 0, elapsed: TapGate.silenceLimit) == .release)
        #expect(!gate.isMuting)
    }
}

@MainActor
private final class Engine: GainEngine {
    var isApplying = false
    var onInvalidated: (@MainActor () -> Void)?
    var onStateChange: (@MainActor () -> Void)?
    var gain: Float = 0
    var stopped = false
    func setGain(_ gain: Float) { self.gain = gain }
    func stop() { stopped = true }
}

@MainActor
private final class Mixer: AudioSystem, GainEngineFactory {
    let ownPID: Int32 = 1
    var running: [AudioProcess] = []
    var changed: (@MainActor () -> Void)?
    var made: [Engine] = []
    /// Building a tap creates a device, which the system reports like any other.
    var failsAndReportsADeviceChange = false
    var attempts = 0
    func defaultOutput() -> AudioOutputDevice? { AudioOutputDevice(uid: "s", name: "S") }
    func processes() -> [AudioProcess] { running }
    func observeChanges(_ handler: @escaping @MainActor () -> Void) -> Lease { changed = handler; return Lease {} }
    func observeSleep(_ handler: @escaping @MainActor () -> Void) -> Lease { Lease {} }
    func observeWake(_ handler: @escaping @MainActor () -> Void) -> Lease { Lease {} }
    func makeEngine(for spec: TapSpec) throws -> GainEngine {
        attempts += 1
        if failsAndReportsADeviceChange {
            changed?()
            throw AudioRouterError.transient("refused")
        }
        let engine = Engine()
        engine.gain = spec.gain
        made.append(engine)
        return engine
    }
}

@MainActor
@Suite struct MixerRouterTests {
    fileprivate func router(_ mixer: Mixer, saved: @escaping @MainActor ([String: Double]) -> Void = { _ in })
        -> (Harness, AudioRouter) {
        let h = Harness()
        h.probe.statuses[.audioCapture] = .unknown
        h.registry.register(AudioRouter.self) {
            AudioRouter(context: $0, system: mixer, factory: mixer, save: saved)
        }
        h.registry.setEnabled(AudioRouter.id, true)
        return (h, h.registry.instance(of: AudioRouter.id) as! AudioRouter)
    }

    private func browser(playing: Bool) -> AudioProcess {
        AudioProcess(objectID: 7, pid: 9, bundleID: "com.google.Chrome.helper", name: "Chrome", isPlaying: playing)
    }

    @Test func helpersAreListedAndSetUnderTheirApp() {
        let mixer = Mixer()
        mixer.running = [browser(playing: true)]
        var saved: [String: Double] = [:]
        let (_, router) = router(mixer) { saved = $0 }
        #expect(router.apps().map(\.id) == ["com.google.Chrome"])
        router.setVolume(0.3, for: "com.google.Chrome")
        #expect(saved == ["com.google.Chrome": 0.3])
        #expect(mixer.made.map(\.gain) == [0.3])
        #expect(router.apps().first?.status == .listening)
        mixer.made[0].isApplying = true
        #expect(router.apps().first?.status == .adjusted)
    }

    @Test func aPausedAppKeepsItsTapBrieflyThenLosesIt() {
        let mixer = Mixer()
        mixer.running = [browser(playing: true)]
        let (h, router) = router(mixer)
        router.setVolume(0.3, for: "com.google.Chrome")
        mixer.running = [browser(playing: false)]
        mixer.changed?()
        h.scheduler.advance(by: AudioRouter.settleDelay)
        #expect(!mixer.made[0].stopped)
        mixer.running = [browser(playing: true)]
        mixer.changed?()
        h.scheduler.advance(by: AudioRouter.lingerDelay + 1)
        #expect(mixer.made.count == 1 && !mixer.made[0].stopped, "resuming reuses the tap")
        mixer.running = [browser(playing: false)]
        mixer.changed?()
        h.scheduler.advance(by: AudioRouter.settleDelay + AudioRouter.lingerDelay)
        #expect(mixer.made[0].stopped)
    }

    @Test func ourOwnDeviceChangesDoNotRestartTheRetries() {
        let mixer = Mixer()
        mixer.running = [browser(playing: true)]
        let (h, router) = router(mixer)
        mixer.failsAndReportsADeviceChange = true
        router.setVolume(0.3, for: "com.google.Chrome")
        h.scheduler.advance(by: 25)
        #expect(mixer.attempts <= 4, "a tap that keeps failing must not be rebuilt forever")
    }

    @Test func aTapThatKeepsBeingInvalidatedIsGivenUp() {
        let mixer = Mixer()
        mixer.running = [browser(playing: true)]
        let (h, router) = router(mixer)
        router.setVolume(0.3, for: "com.google.Chrome")
        for _ in 0..<20 {
            mixer.made.last?.onInvalidated?()
            h.scheduler.advance(by: 3)
        }
        #expect(mixer.made.count <= 4)
        router.setVolume(0.4, for: "com.google.Chrome")
        #expect(mixer.made.count <= 5 && mixer.made.last?.stopped == false, "asking again tries again")
    }

    @Test func aDeviceFormatChangeRebuildsTheTap() {
        let mixer = Mixer()
        mixer.running = [browser(playing: true)]
        let (h, router) = router(mixer)
        router.setVolume(1.5, for: "com.google.Chrome")
        mixer.made[0].onInvalidated?()
        #expect(mixer.made[0].stopped)
        h.scheduler.advance(by: AudioRouter.settleDelay)
        #expect(mixer.made.count == 2)
        router.setVolume(1, for: "com.google.Chrome")
        #expect(router.volumes.isEmpty)
    }
}
