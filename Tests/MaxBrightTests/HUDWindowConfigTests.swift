import AppKit
import Testing
@testable import MaxBright

@Suite("HUDWindowConfig")
@MainActor
struct HUDWindowConfigTests {
    @Test("BoostHUD panel uses non-activating floating config across all Spaces and full-screen apps")
    func boostHUDPanelConfiguration() {
        let suite = "io.github.maxbright.hudtest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = BrightnessController(defaults: defaults, applyHardwareRefresh: false)
        let hud = BoostHUD(controller: controller)
        let panel = hud.configuredPanel

        #expect(panel.isFloatingPanel)
        #expect(!panel.hidesOnDeactivate)
        #expect(panel.worksWhenModal)
        #expect(panel.canBecomeVisibleWithoutLogin)
        #expect(panel.ignoresMouseEvents)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.level.rawValue >= Int(CGWindowLevelForKey(.assistiveTechHighWindow)))
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.collectionBehavior.contains(.canJoinAllApplications))
        #expect(panel.collectionBehavior.contains(.ignoresCycle))
        #expect(BoostHUD.activeSpaceBehavior.contains(.moveToActiveSpace))
        #expect(BoostHUD.activeSpaceBehavior.contains(.fullScreenAuxiliary))
        #expect(BoostHUD.activeSpaceBehavior.contains(.canJoinAllApplications))

        hud.stop()
    }
}
