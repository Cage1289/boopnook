import AppKit
import IOKit.ps
import IOKit.pwr_mgt
import RimCore
import RimModules

@MainActor
public final class SystemPowerAssertions: PowerAssertions {
    public init() {}

    public func keepDisplayAwake(reason: String) -> Lease? {
        var id = IOPMAssertionID(0)
        let status = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
        guard status == kIOReturnSuccess else { return nil }
        return Lease { IOPMAssertionRelease(id) }
    }
}

@MainActor
public final class SystemPowerSource: PowerSource {
    public init() {}

    public func battery() -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let entry = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  entry[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = entry[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = entry[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return BatteryState(level: Double(current) / Double(maximum),
                                isCharging: entry[kIOPSIsChargingKey] as? Bool ?? false,
                                onPower: entry[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    private final class Box {
        let handler: @MainActor () -> Void
        init(_ handler: @escaping @MainActor () -> Void) { self.handler = handler }
    }

    public func observe(_ handler: @escaping @MainActor () -> Void) -> Lease {
        let box = Box(handler)
        let context = Unmanaged.passUnretained(box).toOpaque()
        // The source runs on the main run loop, so the callback is on the main thread.
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let address = UInt(bitPattern: context)
            MainActor.assumeIsolated {
                guard let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
                Unmanaged<Box>.fromOpaque(pointer).takeUnretainedValue().handler()
            }
        }, context)?.takeRetainedValue() else { return Lease {} }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return Lease {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            // Keeps the box alive for as long as the source can call it.
            withExtendedLifetime(box) {}
        }
    }
}
