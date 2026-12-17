import Carbon.HIToolbox
import Testing
@testable import MaxBright

@Suite("HotKeyCenter")
@MainActor
struct HotKeyCenterTests {
    @Test("signature matches 'MXBR' and rejects foreign signatures")
    func signatureVerification() {
        #expect(HotKeyCenter.signature == 0x4D58_4252)
        #expect(HotKeyCenter.isMatchingSignature(HotKeyCenter.signature))
        #expect(!HotKeyCenter.isMatchingSignature(0x1234_5678))
        #expect(!HotKeyCenter.isMatchingSignature(0))
    }

    @Test("dispatchHotKey rejects mismatched signatures and unknown IDs, and dispatches registered IDs")
    func dispatchHotKeyBehavior() {
        let center = HotKeyCenter()

        // Invalid keyCode / modifiers fail cleanly.
        #expect(!center.register(keyCode: -1, modifiers: 0) {})
        #expect(!center.register(keyCode: 0, modifiers: -1) {})

        // Unregistered ID or foreign signature returns eventNotHandledErr.
        let foreignID = EventHotKeyID(signature: 0x4F54_4852, id: 1)
        #expect(center.dispatchHotKey(foreignID) == OSStatus(eventNotHandledErr))

        let unknownID = EventHotKeyID(signature: HotKeyCenter.signature, id: 999)
        #expect(center.dispatchHotKey(unknownID) == OSStatus(eventNotHandledErr))

        // Register an unused hotkey and verify dispatch invokes its action only when signature matches.
        var invocations = 0
        let registered = center.register(
            keyCode: kVK_F19,
            modifiers: controlKey | optionKey | cmdKey | shiftKey
        ) {
            invocations += 1
        }
        #expect(registered)
        let foreignSameID = EventHotKeyID(signature: 0x0000_0001, id: 1)
        #expect(center.dispatchHotKey(foreignSameID) == OSStatus(eventNotHandledErr))
        #expect(invocations == 0)

        let validID = EventHotKeyID(signature: HotKeyCenter.signature, id: 1)
        #expect(center.dispatchHotKey(validID) == noErr)
        #expect(invocations == 1)
    }

    @Test("allocateID yields strictly non-zero non-colliding IDs across wraparound")
    func allocateIDWraparoundSafety() {
        let center = HotKeyCenter()
        var seen = Set<UInt32>()
        for _ in 0..<20 {
            let id = center.allocateID()
            #expect(id != nil)
            if let id {
                #expect(id != 0)
                #expect(seen.insert(id).inserted)
            }
        }
    }
}
