import Carbon.HIToolbox

/// System-wide keyboard shortcuts via Carbon hot keys, which need no Accessibility permission.
@MainActor
final class HotKeyCenter {
    nonisolated static let signature: OSType = 0x4D58_4252 // 'MXBR'

    nonisolated static func isMatchingSignature(_ signature: OSType) -> Bool {
        signature == Self.signature
    }

    private var actions: [UInt32: @MainActor () -> Void] = [:]
    private var nextID: UInt32 = 1
    private nonisolated(unsafe) var hotKeys: [EventHotKeyRef] = []
    private nonisolated(unsafe) var eventHandler: EventHandlerRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            guard HotKeyCenter.isMatchingSignature(hotKeyID.signature) else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
                return center.dispatchHotKey(hotKeyID)
            }
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        if status != noErr {
            NSLog("MaxBright: could not install hot key handler (OSStatus \(status))")
        }
    }

    deinit {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    @discardableResult
    func register(keyCode: Int, modifiers: Int, action: @escaping @MainActor () -> Void) -> Bool {
        guard eventHandler != nil,
              let rawKeyCode = UInt32(exactly: keyCode),
              let rawModifiers = UInt32(exactly: modifiers),
              let id = allocateID() else {
            return false
        }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        guard RegisterEventHotKey(rawKeyCode, rawModifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref) == noErr,
              let ref else {
            NSLog("MaxBright: could not register hot key \(keyCode); another app may be using it")
            return false
        }
        hotKeys.append(ref)
        actions[id] = action
        return true
    }

    func allocateID() -> UInt32? {
        for _ in 0..<1024 {
            let candidate = nextID == 0 ? 1 : nextID
            nextID = candidate &+ 1
            if nextID == 0 { nextID = 1 }
            if actions[candidate] == nil {
                return candidate
            }
        }
        return nil
    }

    func dispatchHotKey(_ hotKeyID: EventHotKeyID) -> OSStatus {
        guard Self.isMatchingSignature(hotKeyID.signature),
              let action = actions[hotKeyID.id] else {
            return OSStatus(eventNotHandledErr)
        }
        action()
        return noErr
    }
}
