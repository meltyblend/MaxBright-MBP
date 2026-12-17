import CoreGraphics
import Testing
@testable import MaxBright

@Suite("GammaTable")
struct GammaTableTests {
    @Test("peak returns the maximum sample across all RGB channels")
    func peakComputation() {
        let table = GammaTable(
            red: [0.0, 0.5, 1.2],
            green: [0.0, 0.8, 1.6],
            blue: [0.0, 0.4, 1.1]
        )
        #expect(table.peak == 1.6)

        let empty = GammaTable(red: [], green: [], blue: [])
        #expect(empty.peak == 0)
    }

    @Test("scaled multiplies every channel and ignores non-finite factors")
    func scaledBehavior() {
        let table = GammaTable(
            red: [0.25, 0.5, 1.0],
            green: [0.1, 0.5, 0.8],
            blue: [0.0, 0.2, 0.4]
        )

        let boosted = table.scaled(by: 1.5)
        #expect(boosted.isClose(to: GammaTable(
            red: [0.375, 0.75, 1.5],
            green: [0.15, 0.75, 1.2],
            blue: [0.0, 0.3, 0.6]
        ), tolerance: 0.0001))

        let nanScaled = table.scaled(by: .nan)
        #expect(nanScaled.isClose(to: table, tolerance: 0))

        let infScaled = table.scaled(by: .infinity)
        #expect(infScaled.isClose(to: table, tolerance: 0))
    }

    @Test("normalized rescales tables with peak > 1 and leaves peak <= 1 unchanged")
    func normalizedBehavior() {
        let boosted = GammaTable(
            red: [0.0, 0.8, 1.6],
            green: [0.0, 0.4, 0.8],
            blue: [0.0, 0.2, 0.4]
        )
        let normBoosted = boosted.normalized()
        #expect(abs(normBoosted.peak - 1.0) <= 0.0001)
        #expect(normBoosted.isClose(to: GammaTable(
            red: [0.0, 0.5, 1.0],
            green: [0.0, 0.25, 0.5],
            blue: [0.0, 0.125, 0.25]
        ), tolerance: 0.0001))

        let standard = GammaTable(
            red: [0.0, 0.5, 1.0],
            green: [0.0, 0.5, 0.9],
            blue: [0.0, 0.25, 0.8]
        )
        let normStandard = standard.normalized()
        #expect(normStandard.isClose(to: standard, tolerance: 0))

        let dim = GammaTable(
            red: [0.0, 0.3, 0.6],
            green: [0.0, 0.3, 0.6],
            blue: [0.0, 0.3, 0.6]
        )
        #expect(dim.normalized().isClose(to: dim, tolerance: 0))
    }

    @Test("isClose checks within tolerance, outside tolerance, and mismatched lengths")
    func isCloseChecks() {
        let base = GammaTable(
            red: [0.0, 0.5, 1.0],
            green: [0.0, 0.5, 1.0],
            blue: [0.0, 0.5, 1.0]
        )
        let withinDefault = GammaTable(
            red: [0.001, 0.5015, 0.999],
            green: [0.0, 0.499, 1.001],
            blue: [0.002, 0.5, 1.0]
        )
        let outsideDefault = GammaTable(
            red: [0.0, 0.5, 1.003],
            green: [0.0, 0.5, 1.0],
            blue: [0.0, 0.5, 1.0]
        )
        let differentLength = GammaTable(
            red: [0.0, 0.5],
            green: [0.0, 0.5, 1.0],
            blue: [0.0, 0.5, 1.0]
        )

        #expect(base.isClose(to: withinDefault))
        #expect(!base.isClose(to: outsideDefault))
        #expect(base.isClose(to: outsideDefault, tolerance: 0.005))
        #expect(!base.isClose(to: differentLength))
    }
}
