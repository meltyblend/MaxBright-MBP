import Testing
@testable import MaxBright

@Suite("PowerState")
struct PowerStateTests {
    @Test("current() repeatedly reads power state without CF over-release")
    func repeatedCurrentReads() {
        for _ in 0..<20 {
            let state = PowerState.current()
            if let level = state.batteryLevel {
                #expect((0...100).contains(level))
            }
        }
    }
}
