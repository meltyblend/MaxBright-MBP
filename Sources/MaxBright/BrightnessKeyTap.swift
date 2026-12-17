import AppKit

/// Intercepts the brightness keys (F1/F2 on MacBooks) with an event tap, which needs Accessibility permission.
@MainActor
final class BrightnessKeyTap {
    enum Key { case up, down }

    private final class TapHandle: @unchecked Sendable {
        let tap: CFMachPort
        let source: CFRunLoopSource
        private var invalidated = false

        init(tap: CFMachPort, source: CFRunLoopSource) {
            self.tap = tap
            self.source = source
        }

        func invalidate() {
            guard !invalidated else { return }
            invalidated = true
            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFMachPortInvalidate(tap)
        }

        deinit {
            invalidate()
        }
    }

    /// Called when macOS disables the tap because Accessibility permission was revoked.
    var onAccessRevoked: (@MainActor () -> Void)?

    /// Returns whether the key press was used, in which case macOS never sees it.
    private let handler: @MainActor (_ key: Key, _ fine: Bool) -> Bool
    private var handle: TapHandle?
    /// Keys whose key-down was swallowed, so the matching key-up is swallowed too.
    private var swallowed: Set<Key> = []

    init(handler: @escaping @MainActor (_ key: Key, _ fine: Bool) -> Bool) {
        self.handler = handler
    }

    /// Starts listening; returns false when Accessibility permission hasn't been granted.
    func start() -> Bool {
        if handle != nil {
            guard AXIsProcessTrusted() else {
                stop()
                return false
            }
            return true
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << Self.systemDefinedEvent,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let swallow = MainActor.assumeIsolated {
                    let keyTap = Unmanaged<BrightnessKeyTap>.fromOpaque(context).takeUnretainedValue()
                    return keyTap.shouldSwallow(type, event)
                }
                return swallow ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        handle = TapHandle(tap: tap, source: source)
        return true
    }

    func stop() {
        guard let handle else { return }
        self.handle = nil
        handle.invalidate()
        swallowed.removeAll()
    }

    // Media keys arrive as NX_SYSDEFINED events of subtype NX_SUBTYPE_AUX_CONTROL_BUTTONS, with the key type in
    // the high 16 bits of data1 and the key state (0xA down, 0xB up) in the next byte.
    private static let systemDefinedEvent: UInt32 = 14
    private static let auxControlButtons: Int16 = 8
    private nonisolated static let brightnessUpKey = 2
    private nonisolated static let brightnessDownKey = 3
    private nonisolated static let keyDownState = 0xA

    nonisolated static func decodedKeyEvent(data1: Int) -> (key: Key, isKeyDown: Bool)? {
        let key: Key
        switch (data1 & 0xFFFF_0000) >> 16 {
        case brightnessUpKey: key = .up
        case brightnessDownKey: key = .down
        default: return nil
        }
        return (key, (data1 & 0xFF00) >> 8 == keyDownState)
    }

    /// Returns `false` for coarse step, `true` for fine step (⌥⇧), or `nil` when modifiers should pass through.
    nonisolated static func stepMode(for modifierFlags: NSEvent.ModifierFlags) -> Bool? {
        let relevantModifiers = modifierFlags.intersection([.command, .option, .control, .shift])
        if relevantModifiers.isEmpty { return false }
        if relevantModifiers == [.option, .shift] { return true }
        return nil
    }

    func shouldSwallow(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            swallowed.removeAll()
            if type == .tapDisabledByUserInput && !AXIsProcessTrusted() {
                // Defer teardown out of the CFMachPort callback itself.
                Task { @MainActor [weak self] in
                    guard let self, self.handle != nil else { return }
                    self.stop()
                    self.onAccessRevoked?()
                }
                return false
            }
            if let handle { CGEvent.tapEnable(tap: handle.tap, enable: true) }
            return false
        }
        guard type.rawValue == Self.systemDefinedEvent,
              let nsEvent = NSEvent(cgEvent: event),
              nsEvent.subtype.rawValue == Self.auxControlButtons else { return false }

        guard let (key, isKeyDown) = Self.decodedKeyEvent(data1: nsEvent.data1) else { return false }
        guard isKeyDown else {
            return swallowed.remove(key) != nil
        }

        // Only intercept bare brightness keys or ⌥⇧ (quarter-step); let ⌥F1/⌥F2 (Displays Settings) and other
        // modified shortcuts pass through to macOS.
        guard let fine = Self.stepMode(for: nsEvent.modifierFlags) else {
            return false
        }

        if handler(key, fine) {
            swallowed.insert(key)
            return true
        }
        swallowed.remove(key)
        return false
    }
}
