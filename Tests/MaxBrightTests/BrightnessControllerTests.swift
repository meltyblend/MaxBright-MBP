import Foundation
import Testing
@testable import MaxBright

@Suite("BrightnessController")
@MainActor
struct BrightnessControllerTests {
    private func makeIsolatedController() -> (controller: BrightnessController, suiteName: String, defaults: UserDefaults) {
        let suiteName = "MaxBrightTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let controller = BrightnessController(defaults: defaults, applyHardwareRefresh: false)
        return (controller, suiteName, defaults)
    }

    private func cleanupDefaults(suiteName: String, defaults: UserDefaults) {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - sanitizeBoost

    @Test("sanitizeBoost handles non-finite values using safe fallback")
    func sanitizeBoostNonFinite() {
        #expect(BrightnessController.sanitizeBoost(.nan) == 1.0)
        #expect(BrightnessController.sanitizeBoost(.infinity) == 1.0)
        #expect(BrightnessController.sanitizeBoost(-.infinity) == 1.0)

        #expect(BrightnessController.sanitizeBoost(.nan, fallback: 1.6) == 1.6)
        #expect(BrightnessController.sanitizeBoost(.infinity, fallback: 1.4) == 1.4)
        #expect(BrightnessController.sanitizeBoost(-.infinity, fallback: 2.5) == 2.0)
        #expect(BrightnessController.sanitizeBoost(.nan, fallback: 0.2) == 1.0)
        #expect(BrightnessController.sanitizeBoost(.nan, fallback: .nan) == 1.0)
        #expect(BrightnessController.sanitizeBoost(.infinity, fallback: .infinity) == 1.0)
    }

    @Test("sanitizeBoost clamps to 1.0...2.0 and rounds to 3 decimal places")
    func sanitizeBoostClampingAndRounding() {
        #expect(BrightnessController.sanitizeBoost(-50.0) == 1.0)
        #expect(BrightnessController.sanitizeBoost(0.0) == 1.0)
        #expect(BrightnessController.sanitizeBoost(0.5) == 1.0)
        #expect(BrightnessController.sanitizeBoost(1.0) == 1.0)
        #expect(BrightnessController.sanitizeBoost(1.6) == 1.6)
        #expect(BrightnessController.sanitizeBoost(2.0) == 2.0)
        #expect(BrightnessController.sanitizeBoost(10.0) == 2.0)

        #expect(BrightnessController.sanitizeBoost(1.2344) == 1.234)
        #expect(BrightnessController.sanitizeBoost(1.2346) == 1.235)
        #expect(BrightnessController.sanitizeBoost(1.025) == 1.025)
    }

    @Test("sanitizeBoost is idempotent across finite and non-finite inputs")
    func sanitizeBoostIdempotent() {
        let samples: [Double] = [
            .nan, .infinity, -.infinity, -50.0, 0.0, 0.5, 1.0,
            1.025, 1.23456, 1.6, 1.9999, 2.0, 10.0,
        ]
        let fallbacks: [Double] = [
            .nan, .infinity, 1.0, Double(bitPattern: 0x3ff04ac083120004), Double(bitPattern: 0x3ff0116872b02148), 1.6, 2.5,
        ]
        for value in samples {
            for fallback in fallbacks {
                let once = BrightnessController.sanitizeBoost(value, fallback: fallback)
                let twice = BrightnessController.sanitizeBoost(once, fallback: value)
                #expect(twice == once)
                #expect(once.isFinite)
                #expect(BrightnessController.boostRange.contains(once))
            }
        }
        #expect(BrightnessController.sanitizeBoost(.infinity, fallback: Double(bitPattern: 0x3ff04ac083120004)) == 1.018)
    }

    // MARK: - stepBoost

    @Test("stepBoost coarse (0.1) steps up, clamps at 2.0, and steps down to off")
    func stepBoostCoarse() {
        let (controller, suiteName, defaults) = makeIsolatedController()
        defer { cleanupDefaults(suiteName: suiteName, defaults: defaults) }

        controller.isEnabled = true
        controller.boost = 1.0

        #expect(controller.stepBoost(up: true, fine: false))
        #expect(controller.boost == 1.1)

        #expect(controller.stepBoost(up: true, fine: false))
        #expect(controller.boost == 1.2)

        // Off-grid value snaps onto the 0.1 grid when stepping up and down.
        controller.boost = 1.63
        #expect(controller.stepBoost(up: true, fine: false))
        #expect(controller.boost == 1.7)
        #expect(controller.stepBoost(up: false, fine: false))
        #expect(controller.boost == 1.6)

        controller.boost = 1.63
        #expect(controller.stepBoost(up: false, fine: false))
        #expect(controller.boost == 1.6)

        // Upper clamping at 2.0.
        controller.boost = 1.95
        #expect(controller.stepBoost(up: true, fine: false))
        #expect(controller.boost == 2.0)
        #expect(controller.stepBoost(up: true, fine: false))
        #expect(controller.boost == 2.0)
        #expect(controller.isEnabled)

        // Stepping down past 1.0 turns boost off while preserving the last step.
        controller.boost = 1.1
        #expect(controller.stepBoost(up: false, fine: false))
        #expect(!controller.isEnabled)
        #expect(controller.boost == 1.1)

        // Stepping down while already off returns false.
        #expect(!controller.stepBoost(up: false, fine: false))
        #expect(!controller.isEnabled)
        #expect(controller.boost == 1.1)
    }

    @Test("stepBoost fine (0.025) snaps to quarter-step grid")
    func stepBoostFine() {
        let (controller, suiteName, defaults) = makeIsolatedController()
        defer { cleanupDefaults(suiteName: suiteName, defaults: defaults) }

        controller.isEnabled = true
        controller.boost = 1.0

        #expect(controller.stepBoost(up: true, fine: true))
        #expect(controller.boost == 1.025)
        #expect(controller.stepBoost(up: true, fine: true))
        #expect(controller.boost == 1.05)

        // Off-grid value snaps onto the 0.025 grid.
        controller.boost = 1.61
        #expect(controller.stepBoost(up: true, fine: true))
        #expect(controller.boost == 1.625)

        controller.boost = 1.61
        #expect(controller.stepBoost(up: false, fine: true))
        #expect(controller.boost == 1.6)

        // Fine step down to off from 1.025.
        controller.boost = 1.025
        #expect(controller.stepBoost(up: false, fine: true))
        #expect(!controller.isEnabled)
        #expect(controller.boost == 1.025)
    }

    @Test("stepBoost up from off resumes saved boost or steps from 1.0")
    func stepBoostUpFromOff() {
        let (controller, suiteName, defaults) = makeIsolatedController()
        defer { cleanupDefaults(suiteName: suiteName, defaults: defaults) }

        // When off with a saved boost > 1.0, stepping up turns boost on at that saved level.
        controller.boost = 1.6
        controller.isEnabled = false
        #expect(controller.stepBoost(up: true, fine: false))
        #expect(controller.isEnabled)
        #expect(controller.boost == 1.6)

        // When off at 1.0, stepping up enables and advances one step.
        controller.boost = 1.0
        controller.isEnabled = false
        #expect(controller.stepBoost(up: true, fine: false))
        #expect(controller.isEnabled)
        #expect(controller.boost == 1.1)
    }

    // MARK: - parseCommandURL

    @Test("parseCommandURL parses valid commands and rejects invalid URLs")
    func parseCommandURLCases() {
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://on")!) == .on)
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://off")!) == .off)
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://toggle")!) == .toggle)
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://quit")!) == .quit)
        #expect(BrightnessController.parseCommandURL(URL(string: "MAXBRIGHT://ON")!) == .on)

        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://boost/60")!) == .boost(60))
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://boost/0")!) == .boost(0))
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://boost/100")!) == .boost(100))
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://boost/37.5")!) == .boost(37.5))

        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://boost/nan")!) == nil)
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://boost/inf")!) == nil)
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://boost/-10")!) == nil)
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://boost/101")!) == nil)
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://boost")!) == nil)
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://boost/60/extra")!) == nil)
        #expect(BrightnessController.parseCommandURL(URL(string: "maxbright://unknown")!) == nil)
        #expect(BrightnessController.parseCommandURL(URL(string: "https://on")!) == nil)
    }

    // MARK: - canInterceptBrightnessKey

    @Test("canInterceptBrightnessKey requires full finite brightness, unpaused state, and XDR display")
    func brightnessKeyEligibility() {
        #expect(BrightnessController.canInterceptBrightnessKey(brightness: 1.0, pauseReason: nil, hasXDRDisplay: true))
        #expect(BrightnessController.canInterceptBrightnessKey(brightness: 0.995, pauseReason: nil, hasXDRDisplay: true))

        #expect(!BrightnessController.canInterceptBrightnessKey(brightness: 0.994, pauseReason: nil, hasXDRDisplay: true))
        #expect(!BrightnessController.canInterceptBrightnessKey(brightness: 0.5, pauseReason: nil, hasXDRDisplay: true))
        #expect(!BrightnessController.canInterceptBrightnessKey(brightness: .nan, pauseReason: nil, hasXDRDisplay: true))
        #expect(!BrightnessController.canInterceptBrightnessKey(brightness: .infinity, pauseReason: nil, hasXDRDisplay: true))
        #expect(!BrightnessController.canInterceptBrightnessKey(brightness: -.infinity, pauseReason: nil, hasXDRDisplay: true))

        #expect(!BrightnessController.canInterceptBrightnessKey(brightness: 1.0, pauseReason: "on battery power", hasXDRDisplay: true))
        #expect(!BrightnessController.canInterceptBrightnessKey(brightness: 1.0, pauseReason: "battery below 20%", hasXDRDisplay: true))
        #expect(!BrightnessController.canInterceptBrightnessKey(brightness: 1.0, pauseReason: nil, hasXDRDisplay: false))
        #expect(!BrightnessController.canInterceptBrightnessKey(brightness: 0.995, pauseReason: nil, hasXDRDisplay: true, isSupported: false))
    }

    // MARK: - boost.didSet & applyCommandURLAction

    @Test("boost.didSet skips persistence and refresh when sanitized value is unchanged")
    func boostDidSetNoOpOnEquivalentValue() {
        let (controller, suiteName, defaults) = makeIsolatedController()
        defer { cleanupDefaults(suiteName: suiteName, defaults: defaults) }

        controller.boost = 1.0
        defaults.removeObject(forKey: "boost")
        let baselineRefreshes = controller.refreshCount

        controller.boost = 1.0004
        #expect(controller.boost == 1.0)
        #expect(controller.refreshCount == baselineRefreshes)
        #expect(defaults.persistentDomain(forName: suiteName)?["boost"] == nil)

        controller.boost = 1.14
        let after114Refreshes = controller.refreshCount
        defaults.removeObject(forKey: "boost")
        controller.boost = 1.0 + 14.0 / 100.0
        #expect(controller.boost == 1.14)
        #expect(controller.refreshCount == after114Refreshes)
        #expect(defaults.persistentDomain(forName: suiteName)?["boost"] == nil)

        controller.boost = 2.0
        let after200Refreshes = controller.refreshCount
        defaults.removeObject(forKey: "boost")
        controller.boost = 2.5
        controller.boost = .nan
        #expect(controller.boost == 2.0)
        #expect(controller.refreshCount == after200Refreshes)
        #expect(defaults.persistentDomain(forName: suiteName)?["boost"] == nil)

        controller.boost = 1.8004
        #expect(controller.boost == 1.8)
        #expect(controller.refreshCount == after200Refreshes + 1)
        #expect(defaults.double(forKey: "boost") == 1.8)
    }

    @Test("applyCommandURLAction batches boost and isEnabled into at most one refresh")
    func commandURLBatching() {
        let (controller, suiteName, defaults) = makeIsolatedController()
        defer { cleanupDefaults(suiteName: suiteName, defaults: defaults) }

        controller.isEnabled = false
        controller.boost = 1.2
        let beforeEnable = controller.refreshCount

        controller.applyCommandURLAction(.boost(60))
        #expect(controller.isEnabled)
        #expect(controller.boost == 1.6)
        #expect(controller.refreshCount == beforeEnable + 1)

        // No-op across all 1..100 integer percents when already enabled at that level.
        for percent in 1...100 {
            controller.applyCommandURLAction(.boost(Double(percent)))
            let afterFirst = controller.refreshCount
            controller.applyCommandURLAction(.boost(Double(percent)))
            #expect(controller.refreshCount == afterFirst)
        }

        let beforeDisable = controller.refreshCount
        controller.applyCommandURLAction(.boost(0))
        #expect(!controller.isEnabled)
        #expect(controller.boost == 1.0)
        #expect(controller.refreshCount == beforeDisable + 1)
    }

    @Test("shouldRestoreNativeColorSync restores only when owned and no foreign display exists")
    func nativeColorSyncPolicy() {
        #expect(!BrightnessController.shouldRestoreNativeColorSync(for: []))
        #expect(!BrightnessController.shouldRestoreNativeColorSync(for: [.untouched]))
        #expect(!BrightnessController.shouldRestoreNativeColorSync(for: [.foreign]))
        #expect(!BrightnessController.shouldRestoreNativeColorSync(for: [.ownedBoosted, .foreign]))
        #expect(!BrightnessController.shouldRestoreNativeColorSync(for: [.ownedBaseline, .foreign]))

        #expect(BrightnessController.shouldRestoreNativeColorSync(for: [.ownedBoosted]))
        #expect(BrightnessController.shouldRestoreNativeColorSync(for: [.ownedBaseline]))
        #expect(BrightnessController.shouldRestoreNativeColorSync(for: [.ownedBoosted, .untouched]))
        #expect(BrightnessController.shouldRestoreNativeColorSync(for: [.ownedBaseline, .ownedBoosted]))
    }

    @Test("stepBoost at maximum does not change refreshCount on no-op up press")
    func stepBoostMaxNoOpDoesNotRefresh() {
        let (controller, suiteName, defaults) = makeIsolatedController()
        defer { cleanupDefaults(suiteName: suiteName, defaults: defaults) }

        controller.isEnabled = true
        controller.boost = 2.0
        let countAtMax = controller.refreshCount

        #expect(controller.stepBoost(up: true))
        #expect(controller.boost == 2.0)
        #expect(controller.refreshCount == countAtMax)
    }
}
