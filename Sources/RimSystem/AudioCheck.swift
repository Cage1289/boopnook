#if RIM_DEBUG_HOOKS
import AppKit
import AVFoundation
import CoreAudio
import RimCore
import RimModules

/// Exercises the tap engine against this Mac's real audio hardware.
///
/// By default nothing is run and no permission is asked: the tap and aggregate
/// device are built around a silent test sound, checked and removed. With
/// `live` they are started, which makes macOS ask for System Audio Recording,
/// and a quiet tone is played so the change in level can be heard.
@MainActor
public enum AudioCheck {
    /// Time to answer the permission prompt.
    private static let promptSeconds: TimeInterval = 40

    public static func run(reportingTo path: String, live: Bool) -> Int32 {
        var lines: [String] = []
        var passed = true
        let began = Date()
        // Written as it goes, so a stuck step still leaves a report.
        func note(_ text: String) {
            lines.append(String(format: "%5.1fs  %@", Date().timeIntervalSince(began), text))
            print(lines.last!)
            try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        func finish() -> Int32 {
            note(passed ? "audio check passed" : "audio check FAILED")
            return passed ? 0 : 1
        }
        func fail(_ text: String) -> Int32 {
            passed = false
            note(text)
            return finish()
        }
        /// Keeps timers and listeners running while waiting.
        func wait(_ seconds: TimeInterval, until done: () -> Bool = { false }) -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end, !done() {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                Thread.sleep(forTimeInterval: 0.01)
            }
            return done()
        }

        guard #available(macOS 14.4, *) else { return fail("needs macOS 14.4") }
        if live { NSApplication.shared.setActivationPolicy(.accessory) }
        let system = CoreAudioSystem()
        guard let output = system.defaultOutput() else { return fail("no default output") }
        guard let device = HAL.device(uid: output.uid) else { return fail("could not look up the output by UID") }
        note("output streams: \(HAL.streams(device, kAudioObjectPropertyScopeOutput).count), "
             + "input streams: \(HAL.streams(device, kAudioObjectPropertyScopeInput).count), "
             + "can be tapped: \(output.canBeTapped)")
        note("processes using audio: \(system.processes().count)")

        // Now Playing depends on hearing of playback that starts after it does.
        let silence = AVAudioEngine()
        let source = silentSource()
        silence.attach(source)
        silence.connect(source, to: silence.mainMixerNode, format: nil)
        do { try silence.start() } catch { return fail("could not start a silent sound: \(error)") }
        _ = wait(1)
        var told = 0
        let watching = system.observeChanges { told += 1 }
        _ = wait(0.5)
        told = 0
        silence.stop()
        let heardStop = wait(4) { told > 0 }
        _ = wait(1)
        told = 0
        do { try silence.start() } catch { return fail("could not restart the silent sound: \(error)") }
        let heardStart = wait(4) { told > 0 }
        silence.stop()
        watching.cancel()
        note("told when a sound stopped: \(heardStop), and when it started again: \(heardStart)")
        if !heardStop || !heardStart { passed = false }

        guard output.canBeTapped else { return fail("switch to a physical, non-AirPlay output and run again") }

        let sound = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("rim-check.wav")
        defer { try? FileManager.default.removeItem(at: sound) }
        do {
            try wave(seconds: live ? 75 : 8, amplitude: live ? 0.05 : 0).write(to: sound)
        } catch {
            return fail("could not write the test sound: \(error)")
        }
        let player = Process()
        player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        player.arguments = [sound.path]
        do { try player.run() } catch { return fail("could not start afplay: \(error)") }
        defer { player.terminate() }

        // The player takes a moment to register with the audio server.
        var object: AudioObjectID?
        _ = wait(2) {
            object = HAL.processObject(pid: player.processIdentifier)
            return object != nil
        }
        guard let object else { return fail("the test player never appeared as an audio process") }

        let devices = { HAL.list(HAL.system, kAudioHardwarePropertyDevices).count }
        let devicesBefore = devices()
        let spec = TapSpec(bundleID: "check", processObjects: [object], outputUID: output.uid,
                           gain: live ? 0.2 : 0.5)
        do {
            let engine = try ProcessTapEngine(spec: spec, scheduler: TimerScheduler(), startIO: live)
            engine.onInvalidated = { note("the engine reported a device change") }
            note("built the tap, the aggregate device and the IO callback")
            if live {
                note("listening; click Allow if macOS asks")
                var heard = wait(promptSeconds) { engine.isApplying }
                if heard {
                    note("heard the tone through the first tap")
                } else {
                    // A grant might only reach a tap made after it.
                    try engine.rebuild(muted: false)
                    note("nothing through the first tap; trying a new one")
                    heard = wait(6) { engine.isApplying }
                    if heard { note("only a tap made later works: the first one stayed silent") }
                }
                if heard {
                    note("muted the player and re-rendering at 20%: the tone should be much quieter")
                    _ = wait(3)
                    note(String(format: "level reaching the muting tap: %.3f (the tone is 0.050)", engine.lastPeak))
                    if engine.lastPeak < 0.01 || !engine.isApplying { passed = false }
                    engine.stop()
                    note("released: the tone should be back to its first level")
                    _ = wait(2)
                } else {
                    passed = false
                    note("heard nothing: System Audio Recording was not allowed")
                }
            } else {
                let before = engine.muteBehavior
                try engine.rebuild(muted: true)
                let after = engine.muteBehavior
                try engine.rebuild(muted: false)
                let name: (CATapMuteBehavior?) -> String = {
                    switch $0 {
                    case .unmuted?: return "audible"
                    case .mutedWhenTapped?: return "muted while read"
                    case .muted?: return "muted"
                    default: return "unreadable"
                    }
                }
                note("listening tap is \(name(before)); replacement tap is \(name(after))")
                if before != .unmuted || after != .mutedWhenTapped { passed = false }
            }
            engine.stop()
            if !engine.drain() {
                passed = false
                note("teardown did not finish in time")
            }
            // The device list catches up a moment after a device is destroyed.
            let ours = {
                HAL.list(HAL.system, kAudioHardwarePropertyDevices)
                    .filter { HAL.string($0, kAudioObjectPropertyName) == "Boopnook volume" }.count
            }
            let destroyed = Date()
            if wait(3, until: { ours() == 0 }) {
                note(String(format: "removed everything (device list settled after %.2fs)",
                            Date().timeIntervalSince(destroyed)))
            } else {
                passed = false
                note("\(ours()) of Boopnook's temporary devices still present; \(devices() - devicesBefore) extra in all")
            }
        } catch {
            return fail("engine: \((error as? AudioRouterError)?.message ?? String(describing: error))")
        }
        return finish()
    }

    /// Made outside the main actor: it is called on the audio thread.
    private nonisolated static func silentSource() -> AVAudioSourceNode {
        AVAudioSourceNode { _, _, _, buffers in
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            return noErr
        }
    }

    /// A 16-bit mono WAV of a 440 Hz tone, or of silence at amplitude zero.
    private static func wave(seconds: Int, amplitude: Double) -> Data {
        let rate = 44_100
        let count = rate * seconds
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        put(UInt32(36 + count * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        put(UInt32(count * 2))
        for index in 0..<count {
            put(Int16(sin(Double(index) * 2 * .pi * 440 / Double(rate)) * amplitude * 32_767))
        }
        return data
    }
}
#endif
