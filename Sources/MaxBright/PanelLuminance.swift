import AppKit
import IOKit

/// Reads the built-in panel's live luminance from the display driver.
///
/// Uses `DisplayServices` and `IOMobileFramebufferShim`, which only apply to built-in panels;
/// external displays (including in clamshell mode or on desktop Macs) return `nil`.
@MainActor
enum PanelLuminance {
    /// Nits of unboosted SDR white on the built-in display, or nil if the driver doesn't report it.
    static func standardWhiteNits() -> Double? {
        guard let backlight = backlightNits(), let screen = builtInScreen() else { return nil }
        let headroom = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
        return standardWhiteNits(backlight: backlight, headroom: headroom)
    }

    nonisolated static func standardWhiteNits(backlight: Double, headroom: Double) -> Double? {
        guard backlight.isFinite, backlight >= 0, headroom.isFinite, headroom > 0 else { return nil }
        // In EDR mode the backlight runs `headroom` times brighter than SDR white, so dividing it back out gives
        // SDR white whether or not EDR is engaged.
        let nits = backlight / headroom
        guard nits.isFinite else { return nil }
        return nits
    }

    nonisolated static func safeRoundedInt(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        let rounded = value.rounded()
        guard rounded >= Double(Int.min), rounded < 9223372036854775808.0 else { return 0 }
        return Int(rounded)
    }

    /// Display ID of the built-in panel, or nil when closed (clamshell) or on a desktop Mac.
    static func builtInDisplayID() -> CGDirectDisplayID? {
        builtInScreen()?.displayID
    }

    /// The built-in display's brightness setting from 0 to 1, as set by the brightness keys and Control Center.
    static func userBrightness() -> Float? {
        guard let getBrightness, let id = builtInDisplayID() else { return nil }
        var brightness: Float = 0
        return getBrightness(id, &brightness) == 0 ? brightness : nil
    }

    nonisolated static func targetBrightness(from current: Float, up: Bool, fine: Bool) -> Float {
        let clamped = current.isFinite ? min(max(current, 0), 1) : 0
        let steps: Float = fine ? 64 : 16
        let position = clamped * steps
        let target = (up ? (position + 0.01).rounded(.down) + 1 : (position - 0.01).rounded(.up) - 1) / steps
        return min(max(target, 0), 1)
    }

    /// Moves the brightness setting one step the way the brightness keys do: sixteenths, or sixty-fourths for
    /// fine steps, snapped to that grid. Returns the resulting target brightness, or nil if unavailable.
    static func stepUserBrightness(from current: Float? = nil, up: Bool, fine: Bool) -> Float? {
        guard let setBrightness,
              let id = builtInDisplayID(),
              let current = current ?? userBrightness() else { return nil }
        let target = targetBrightness(from: current, up: up, fine: fine)
        return setBrightness(id, target) == 0 ? target : nil
    }

    /// Whether the built-in panel is in EDR mode, which includes the several seconds it takes to leave it after
    /// EDR content goes away.
    static var isInEDRMode: Bool {
        (builtInScreen()?.maximumExtendedDynamicRangeColorComponentValue ?? 1) > 1.001
    }

    private static func builtInScreen() -> NSScreen? {
        NSScreen.screens.first { $0.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false }
    }

    // DisplayServicesGetBrightness and DisplayServicesSetBrightness from the private DisplayServices framework;
    // there is no public equivalent.
    private static let displayServicesHandle = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
        RTLD_LAZY
    )
    private static let getBrightness = displayServices("DisplayServicesGetBrightness",
                                                       as: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self)
    private static let setBrightness = displayServices("DisplayServicesSetBrightness",
                                                       as: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self)

    private static func displayServices<Function>(_ name: String, as type: Function.Type) -> Function? {
        guard let displayServicesHandle,
              let symbol = dlsym(displayServicesHandle, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    /// The backlight's current output: IOMFBBrightnessLevel on the built-in framebuffer, in 16.16 fixed-point nits.
    private static func backlightNits() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebufferShim"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        var builtInNits: Double?
        var fallbackNits: Double?
        var service = IOIteratorNext(iterator)
        while service != 0 {
            let rawExternal = property("external", of: service)
            let isExternal = rawExternal as? Bool
            if isExternal == false {
                if builtInNits == nil,
                   let level = property("IOMFBBrightnessLevel", of: service) as? Int {
                    builtInNits = Double(level) / 65536
                }
            } else if rawExternal == nil, fallbackNits == nil,
                      let level = property("IOMFBBrightnessLevel", of: service) as? Int {
                fallbackNits = Double(level) / 65536
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return builtInNits ?? fallbackNits
    }

    private static func property(_ key: String, of service: io_service_t) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
