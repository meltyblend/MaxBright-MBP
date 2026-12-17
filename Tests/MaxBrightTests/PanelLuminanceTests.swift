import Testing
@testable import MaxBright

@Suite("PanelLuminance")
struct PanelLuminanceTests {
    @Test("standardWhiteNits handles zero, negative, and non-finite headroom safely")
    func zeroHeadroomAndValidation() {
        #expect(PanelLuminance.standardWhiteNits(backlight: 500, headroom: 0) == nil)
        #expect(PanelLuminance.standardWhiteNits(backlight: 500, headroom: -1.5) == nil)
        #expect(PanelLuminance.standardWhiteNits(backlight: 500, headroom: .nan) == nil)
        #expect(PanelLuminance.standardWhiteNits(backlight: 500, headroom: .infinity) == nil)

        #expect(PanelLuminance.standardWhiteNits(backlight: -10, headroom: 1.0) == nil)
        #expect(PanelLuminance.standardWhiteNits(backlight: .nan, headroom: 1.0) == nil)
        #expect(PanelLuminance.standardWhiteNits(backlight: .infinity, headroom: 1.0) == nil)
        #expect(PanelLuminance.standardWhiteNits(backlight: .greatestFiniteMagnitude, headroom: 0.5) == nil)
        #expect(PanelLuminance.standardWhiteNits(
            backlight: Double(bitPattern: 0x50085c5eed358a2b),
            headroom: Double(bitPattern: 0x0fd00f69180aafc1)
        ) == nil)

        #expect(PanelLuminance.standardWhiteNits(backlight: 0, headroom: 1.0) == 0)
        #expect(PanelLuminance.standardWhiteNits(backlight: 500, headroom: 1.0) == 500)
        #expect(PanelLuminance.standardWhiteNits(backlight: 1000, headroom: 2.0) == 500)
    }

    @Test("safeRoundedInt formats finite values and guards non-finite or overflowing values")
    func finiteIntFormatting() {
        #expect(PanelLuminance.safeRoundedInt(0) == 0)
        #expect(PanelLuminance.safeRoundedInt(59.4) == 59)
        #expect(PanelLuminance.safeRoundedInt(59.6) == 60)
        #expect(PanelLuminance.safeRoundedInt(-12.6) == -13)
        #expect(PanelLuminance.safeRoundedInt(1000.0) == 1000)

        #expect(PanelLuminance.safeRoundedInt(.nan) == 0)
        #expect(PanelLuminance.safeRoundedInt(.infinity) == 0)
        #expect(PanelLuminance.safeRoundedInt(-.infinity) == 0)
        #expect(PanelLuminance.safeRoundedInt(.greatestFiniteMagnitude) == 0)
        #expect(PanelLuminance.safeRoundedInt(-.greatestFiniteMagnitude) == 0)
    }

    @Test("targetBrightness steps along 1/16 and 1/64 grids and clamps to 0...1")
    func targetBrightnessStepping() {
        #expect(abs(PanelLuminance.targetBrightness(from: 1.0, up: false, fine: false) - (15.0 / 16.0)) < 0.0001)
        #expect(abs(PanelLuminance.targetBrightness(from: 15.0 / 16.0, up: true, fine: false) - 1.0) < 0.0001)
        #expect(abs(PanelLuminance.targetBrightness(from: 1.0, up: false, fine: true) - (63.0 / 64.0)) < 0.0001)
        #expect(PanelLuminance.targetBrightness(from: 1.0, up: true, fine: false) == 1.0)
        #expect(PanelLuminance.targetBrightness(from: 0.0, up: false, fine: false) == 0.0)
        #expect(abs(PanelLuminance.targetBrightness(from: .nan, up: true, fine: false) - (1.0 / 16.0)) < 0.0001)
    }
}
