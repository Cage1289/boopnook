#if RIM_DEBUG_HOOKS
import AppKit
import CoreAudio
import Carbon.HIToolbox
import IOKit.pwr_mgt
import RimModules

/// Turns this Mac's own controls for a check, the way its keys would. Whoever
/// calls these puts things back.
@MainActor
public enum LiveTouch {
    private static func output() -> AudioObjectID? {
        CoreAudioSystem().defaultOutput().flatMap { HAL.device(uid: $0.uid) }
    }

    private static func write<T: BitwiseCopyable>(_ value: T, _ selector: AudioObjectPropertySelector, element: UInt32 = 0) -> Bool {
        guard let device = output() else { return false }
        var address = HAL.address(selector, kAudioDevicePropertyScopeOutput, element), value = value
        guard AudioObjectHasProperty(device, &address) else { return false }
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    /// The level of each control the device has: the master, or both channels.
    public static func volumes() -> [UInt32: Float] {
        guard let device = output() else { return [:] }
        var found: [UInt32: Float] = [:]
        for element in [UInt32(0), 1, 2] {
            found[element] = HAL.value(device, kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput,
                                       element: element, into: Float(0))
        }
        return found
    }

    @discardableResult
    public static func set(volumes: [UInt32: Float]) -> Bool {
        volumes.reduce(false) { write($1.value, kAudioDevicePropertyVolumeScalar, element: $1.key) || $0 }
    }

    public static func isMuted() -> Bool? {
        output().flatMap {
            HAL.value($0, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput, into: UInt32(0))
        }.map { $0 != 0 }
    }

    @discardableResult
    public static func set(muted: Bool) -> Bool { write(UInt32(muted ? 1 : 0), kAudioDevicePropertyMute) }

    @discardableResult
    public static func set(brightness: Double) -> Bool {
        typealias Write = @convention(c) (CGDirectDisplayID, Float) -> Int32
        guard let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let symbol = dlsym(library, "DisplayServicesSetBrightness") else { return false }
        return unsafeBitCast(symbol, to: Write.self)(CGMainDisplayID(), Float(brightness)) == 0
    }

    /// Whether this process is holding the display awake, as macOS sees it.
    public static func isHoldingAwake() -> Bool {
        var all: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess,
              let table = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return (table[NSNumber(value: ProcessInfo.processInfo.processIdentifier)] ?? [])
            .contains { $0[kIOPMAssertionTypeKey] as? String == kIOPMAssertionTypePreventUserIdleDisplaySleep }
    }

    /// What macOS does when a registered shortcut is pressed.
    public static func pressShortcut(_ id: UInt32) {
        var event: EventRef?
        guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0,
                          EventAttributes(kEventAttributeNone), &event) == noErr, let event else { return }
        var name = EventHotKeyID(signature: 0x52494D21, id: id)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &name)
        SendEventToEventTarget(event, GetApplicationEventTarget())
        ReleaseEvent(event)
    }
}
#endif
