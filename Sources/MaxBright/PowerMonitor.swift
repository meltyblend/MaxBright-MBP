import Foundation
import IOKit.ps

struct PowerState: Sendable {
    var onBattery = false
    var batteryLevel: Int?

    static func current() -> PowerState {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return PowerState() }
        var state = PowerState()
        state.onBattery = (IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?) == kIOPSBatteryPowerValue
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        for source in sources {
            // CoreFoundation Get Rule: IOPSGetPowerSourceDescription returns an unretained CFDictionary owned by `info`.
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let max = description[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            state.batteryLevel = current * 100 / max
            break
        }
        return state
    }
}

/// Tracks the power source and battery level, calling `onChange` whenever either changes.
@MainActor
final class PowerMonitor {
    private(set) var state = PowerState.current()
    private let onChange: @MainActor () -> Void
    private nonisolated(unsafe) var runLoopSource: CFRunLoopSource?

    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
                monitor.state = .current()
                monitor.onChange()
            }
        }, context)?.takeRetainedValue() else { return }
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    deinit {
        releaseRunLoopSource()
    }

    /// Re-reads the current power state without firing `onChange`.
    func refresh() {
        state = PowerState.current()
    }

    /// Detaches and invalidates the IOKit power-source notification source.
    func stop() {
        releaseRunLoopSource()
    }

    private nonisolated func releaseRunLoopSource() {
        guard let source = runLoopSource else { return }
        runLoopSource = nil
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFRunLoopSourceInvalidate(source)
    }
}
