import AppKit
import Testing
@testable import MaxBright

@Suite("BrightnessKeyTap")
@MainActor
struct BrightnessKeyTapTests {
    private static func makeSystemDefinedEvent(keyCode: Int, keyState: Int, modifiers: NSEvent.ModifierFlags) -> CGEvent? {
        let data1 = (keyCode << 16) | (keyState << 8)
        let nsEvent = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        )
        return nsEvent?.cgEvent
    }

    @Test("stepMode maps bare keys to coarse, option+shift to fine, and other modifiers to nil")
    func modifierFiltering() {
        #expect(BrightnessKeyTap.stepMode(for: []) == false)
        #expect(BrightnessKeyTap.stepMode(for: [.function]) == false)
        #expect(BrightnessKeyTap.stepMode(for: [.option, .shift]) == true)
        #expect(BrightnessKeyTap.stepMode(for: [.option, .shift, .function]) == true)

        #expect(BrightnessKeyTap.stepMode(for: [.option]) == nil)
        #expect(BrightnessKeyTap.stepMode(for: [.shift]) == nil)
        #expect(BrightnessKeyTap.stepMode(for: [.command]) == nil)
        #expect(BrightnessKeyTap.stepMode(for: [.control]) == nil)
        #expect(BrightnessKeyTap.stepMode(for: [.command, .option, .shift]) == nil)
        #expect(BrightnessKeyTap.stepMode(for: [.control, .option]) == nil)
    }

    @Test("decodedKeyEvent decodes brightness up/down and key-down/up states")
    func keyDecoding() {
        let upDown = BrightnessKeyTap.decodedKeyEvent(data1: (2 << 16) | (0xA << 8))
        #expect(upDown?.key == .up)
        #expect(upDown?.isKeyDown == true)

        let upUp = BrightnessKeyTap.decodedKeyEvent(data1: (2 << 16) | (0xB << 8))
        #expect(upUp?.key == .up)
        #expect(upUp?.isKeyDown == false)

        let downDown = BrightnessKeyTap.decodedKeyEvent(data1: (3 << 16) | (0xA << 8))
        #expect(downDown?.key == .down)
        #expect(downDown?.isKeyDown == true)

        let otherKey = BrightnessKeyTap.decodedKeyEvent(data1: (0 << 16) | (0xA << 8))
        #expect(otherKey == nil)
    }

    @Test("shouldSwallow pairs swallowed key-down with key-up and ignores disallowed modifiers")
    func syntheticEventSwallowing() throws {
        var received: [(BrightnessKeyTap.Key, Bool)] = []
        let tap = BrightnessKeyTap { key, fine in
            received.append((key, fine))
            return true
        }
        let sysType = try #require(CGEventType(rawValue: 14))

        // Bare brightness-up down & up -> swallowed coarse.
        let upDown = try #require(Self.makeSystemDefinedEvent(keyCode: 2, keyState: 0xA, modifiers: []))
        let upUp = try #require(Self.makeSystemDefinedEvent(keyCode: 2, keyState: 0xB, modifiers: []))
        #expect(tap.shouldSwallow(sysType, upDown))
        #expect(tap.shouldSwallow(sysType, upUp))
        #expect(!tap.shouldSwallow(sysType, upUp))

        // Option+Shift brightness-down down & up -> swallowed fine.
        let fineDown = try #require(Self.makeSystemDefinedEvent(keyCode: 3, keyState: 0xA, modifiers: [.option, .shift]))
        let fineUp = try #require(Self.makeSystemDefinedEvent(keyCode: 3, keyState: 0xB, modifiers: [.option, .shift]))
        #expect(tap.shouldSwallow(sysType, fineDown))
        #expect(tap.shouldSwallow(sysType, fineUp))

        // Option-alone / Command / Control -> passed through without calling handler.
        let optDown = try #require(Self.makeSystemDefinedEvent(keyCode: 2, keyState: 0xA, modifiers: [.option]))
        let cmdDown = try #require(Self.makeSystemDefinedEvent(keyCode: 2, keyState: 0xA, modifiers: [.command]))
        let ctrlDown = try #require(Self.makeSystemDefinedEvent(keyCode: 3, keyState: 0xA, modifiers: [.control]))
        #expect(!tap.shouldSwallow(sysType, optDown))
        #expect(!tap.shouldSwallow(sysType, cmdDown))
        #expect(!tap.shouldSwallow(sysType, ctrlDown))

        #expect(received.count == 2)
        #expect(received[0].0 == .up && received[0].1 == false)
        #expect(received[1].0 == .down && received[1].1 == true)
    }
}
