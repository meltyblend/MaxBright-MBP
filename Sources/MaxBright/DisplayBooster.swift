import AppKit

/// Boosts one display: keeps it in EDR mode and scales its gamma table so SDR content is drawn above SDR white.
@MainActor
final class DisplayBooster {
    enum LUTOwnership: Equatable, Sendable {
        case ownedBoosted
        case ownedBaseline
        case untouched
        case foreign
    }

    private enum LUTState {
        case untouched
        /// The display's gamma table as read back after our last boost write, plus the baseline it scaled from.
        case boosted(applied: GammaTable, baseline: GammaTable)
        /// Our saved baseline after restoring SDR white (e.g. +0% or thermal clamp rollback).
        case restoredBaseline(baseline: GammaTable)
        /// Another process or system transition (wake, Night Shift, ColorSync) owns the current table.
        case foreign
    }

    let displayID: CGDirectDisplayID
    private let trigger: EDRTriggerWindow?
    private var lutState: LUTState = .untouched
    private(set) var appliedFactor: Float = 1
    private var isStopped = false

    var isAvailable: Bool { trigger != nil }

    init(displayID: CGDirectDisplayID, screen: NSScreen) {
        self.displayID = displayID
        trigger = EDRTriggerWindow(screen: screen)
        trigger?.orderFrontRegardless()
    }

    func follow(_ screen: NSScreen) {
        guard !isStopped else { return }
        trigger?.pin(to: screen)
    }

    @discardableResult
    func apply(factor: Float) -> Float {
        guard !isStopped, isAvailable else { return 1 }
        let safeFactor: Float = factor.isFinite ? max(factor, 1) : 1

        if safeFactor <= 1.001 {
            if case .boosted(let applied, let baseline) = lutState {
                if let current = GammaTable.read(from: displayID), current.isClose(to: applied) {
                    baseline.write(to: displayID)
                    lutState = .restoredBaseline(baseline: baseline)
                } else {
                    lutState = .foreign
                }
            }
            appliedFactor = 1
            return 1
        }

        guard let current = GammaTable.read(from: displayID) else {
            if case .boosted = lutState { return appliedFactor }
            return 1
        }

        let baseline: GammaTable
        if case .boosted(let applied, let savedBaseline) = lutState, current.isClose(to: applied) {
            guard abs(safeFactor - appliedFactor) > 0.001 else { return appliedFactor }
            baseline = savedBaseline
        } else {
            // First pass, or the system replaced our table (wake, display reconfiguration, Night Shift, ColorSync):
            // what is there now is the new baseline. Normalizing it means a boosted table is never adopted as
            // the baseline, so the boost can't compound.
            appliedFactor = 1
            guard current.peak > 0 else {
                lutState = .foreign
                return 1
            }
            baseline = current.normalized()
        }

        let target = baseline.scaled(by: safeFactor)
        guard target.write(to: displayID) else {
            if case .boosted = lutState { return appliedFactor }
            appliedFactor = 1
            return 1
        }

        if let readback = GammaTable.read(from: displayID), readback.isClose(to: target) {
            lutState = .boosted(applied: readback, baseline: baseline)
            appliedFactor = safeFactor
            return safeFactor
        } else {
            // The system clamps the table to SDR white until the panel is in EDR mode, which would flatten
            // highlights. Put the baseline back and try again on the next refresh.
            baseline.write(to: displayID)
            lutState = .restoredBaseline(baseline: baseline)
            appliedFactor = 1
            return 1
        }
    }

    func checkOwnership() -> LUTOwnership {
        switch lutState {
        case .untouched:
            return .untouched
        case .foreign:
            return .foreign
        case .boosted(let applied, _):
            guard let current = GammaTable.read(from: displayID), current.isClose(to: applied) else {
                return .foreign
            }
            return .ownedBoosted
        case .restoredBaseline(let baseline):
            guard let current = GammaTable.read(from: displayID), current.isClose(to: baseline) else {
                return .foreign
            }
            return .ownedBaseline
        }
    }

    @discardableResult
    func stop(restoreBaseline: Bool = true) -> LUTOwnership {
        guard !isStopped else { return .untouched }
        isStopped = true
        // Only put the baseline back if our table is still in place; otherwise someone else owns it now.
        let ownership = checkOwnership()
        if restoreBaseline, ownership == .ownedBoosted, case .boosted(_, let baseline) = lutState {
            baseline.write(to: displayID)
        }
        lutState = .untouched
        appliedFactor = 1
        trigger?.close()
        return ownership
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
