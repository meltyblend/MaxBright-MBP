import AppKit

/// Owns the boost settings and keeps every XDR display boosted while enabled.
@MainActor
final class BrightnessController: ObservableObject {
    static let shared = BrightnessController()

    nonisolated static let boostRange: ClosedRange<Double> = 1.0...2.0
    nonisolated static let lowBatteryThreshold = 20

    enum Status: Equatable {
        case off
        /// Waiting for the panel to ramp into EDR mode.
        case engaging
        /// Boosting at `effective`, which is below the requested boost when the display lacks headroom.
        case active(effective: Double)
        case paused(reason: String)
        case unsupported
    }

    enum HUDMode: Equatable {
        case boost
        case systemBrightness
    }

    enum CommandURLAction: Equatable {
        case quit
        case on
        case off
        case toggle
        case boost(Double)
    }

    static func sanitizeBoost(_ value: Double, fallback: Double = boostRange.lowerBound) -> Double {
        let raw = value.isFinite ? value : (fallback.isFinite ? fallback : boostRange.lowerBound)
        let clamped = min(max(raw, boostRange.lowerBound), boostRange.upperBound)
        return (clamped * 1000).rounded() / 1000
    }

    static func parseCommandURL(_ url: URL) -> CommandURLAction? {
        guard url.scheme?.lowercased() == "maxbright",
              let host = url.host?.lowercased() else { return nil }
        switch host {
        case "quit":
            return .quit
        case "on":
            return .on
        case "off":
            return .off
        case "toggle":
            return .toggle
        case "boost":
            guard url.pathComponents.count == 2,
                  let percent = Double(url.lastPathComponent),
                  percent.isFinite,
                  (0...100).contains(percent) else { return nil }
            return .boost(percent)
        default:
            return nil
        }
    }

    static func canInterceptBrightnessKey(
        brightness: Float,
        pauseReason: String?,
        hasXDRDisplay: Bool,
        isSupported: Bool = true
    ) -> Bool {
        brightness.isFinite && brightness >= 0.995 && pauseReason == nil && hasXDRDisplay && isSupported
    }

    @Published var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: Key.enabled)
            scheduleRefreshIfNeeded()
        }
    }
    @Published var boost: Double {
        didSet {
            guard !isNormalizingBoost else { return }
            let normalized = Self.sanitizeBoost(boost, fallback: oldValue)
            if boost != normalized {
                isNormalizingBoost = true
                boost = normalized
                isNormalizingBoost = false
            }
            guard normalized != oldValue else { return }
            defaults.set(normalized, forKey: Key.boost)
            scheduleRefreshIfNeeded()
        }
    }
    @Published var pauseOnBattery: Bool {
        didSet {
            guard pauseOnBattery != oldValue else { return }
            defaults.set(pauseOnBattery, forKey: Key.pauseOnBattery)
            refresh()
        }
    }
    @Published var pauseOnLowBattery: Bool {
        didSet {
            guard pauseOnLowBattery != oldValue else { return }
            defaults.set(pauseOnLowBattery, forKey: Key.pauseOnLowBattery)
            refresh()
        }
    }
    @Published var useBrightnessKeys: Bool {
        didSet {
            guard useBrightnessKeys != oldValue else { return }
            defaults.set(useBrightnessKeys, forKey: Key.useBrightnessKeys)
            updateKeyTap()
            if brightnessKeysNeedAccess { requestBrightnessKeyAccess() }
        }
    }
    @Published private(set) var brightnessKeysNeedAccess = false
    @Published private(set) var status: Status = .off
    @Published private(set) var builtInAppliedBoost: Double = 1

    /// Called after a brightness key changed the boost or system brightness, e.g. to show the HUD.
    var onBrightnessKey: ((HUDMode, Double?) -> Void)?
    /// Called when a brightness key is passed through to macOS so any visible MaxBright HUD hides immediately.
    var onBrightnessKeyPassThrough: (() -> Void)?

    var isBoosting: Bool {
        switch status {
        case .engaging: return true
        case .active(let effective): return effective > 1.001
        case .off, .paused, .unsupported: return false
        }
    }

    /// The boost actually on screen right now, which is 1 while off or still engaging.
    var appliedBoost: Double {
        if case .active(let effective) = status { return effective }
        return 1
    }

    nonisolated static func shouldRestoreNativeColorSync(for ownerships: [DisplayBooster.LUTOwnership]) -> Bool {
        ownerships.contains { $0 == .ownedBoosted || $0 == .ownedBaseline }
            && !ownerships.contains(.foreign)
    }

    var canBoostNow: Bool {
        pauseReason(refreshPower: false) == nil
            && !Self.xdrScreens().isEmpty
            && status != .unsupported
            && (!applyHardwareRefresh || EDRTriggerWindow.isMetalAvailable)
    }

    private enum Key {
        static let enabled = "enabled"
        static let boost = "boost"
        static let pauseOnBattery = "pauseOnBattery"
        static let pauseOnLowBattery = "pauseOnLowBattery"
        static let useBrightnessKeys = "useBrightnessKeys"
        static let runtimeStatus = "runtimeStatus"
        static let effectiveBoost = "effectiveBoost"
    }

    private let defaults: UserDefaults
    private let applyHardwareRefresh: Bool
    private var boosters: [CGDirectDisplayID: DisplayBooster] = [:]
    private var appliedFactors: [CGDirectDisplayID: Double] = [:]
    private var timer: Timer?
    private var powerMonitor: PowerMonitor?
    private lazy var keyTap = BrightnessKeyTap { [weak self] key, fine in
        self?.handleBrightnessKey(key, fine: fine) ?? false
    }
    private var accessTimer: Timer?
    private var isStarted = false
    private var deferRefresh = false
    private var needsDeferredRefresh = false
    private var isNormalizingBoost = false
    private var hasPersistedRuntimeStatus = false
    private(set) var refreshCount = 0
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(defaults: UserDefaults = .standard, applyHardwareRefresh: Bool = true) {
        self.defaults = defaults
        self.applyHardwareRefresh = applyHardwareRefresh
        defaults.register(defaults: [
            Key.enabled: true,
            Key.boost: 1.6,
            Key.pauseOnBattery: false,
            Key.pauseOnLowBattery: true,
            Key.useBrightnessKeys: true,
        ])
        isEnabled = defaults.bool(forKey: Key.enabled)
        let rawBoost = defaults.object(forKey: Key.boost) != nil ? defaults.double(forKey: Key.boost) : 1.6
        let initialBoost = Self.sanitizeBoost(rawBoost.isFinite && rawBoost > 0 ? rawBoost : 1.6, fallback: 1.6)
        boost = initialBoost
        if defaults.object(forKey: Key.boost) != nil && (!rawBoost.isFinite || rawBoost != initialBoost) {
            defaults.set(initialBoost, forKey: Key.boost)
        }
        pauseOnBattery = defaults.bool(forKey: Key.pauseOnBattery)
        pauseOnLowBattery = defaults.bool(forKey: Key.pauseOnLowBattery)
        useBrightnessKeys = defaults.bool(forKey: Key.useBrightnessKeys)
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true

        let appCenter = NotificationCenter.default
        observers.append((appCenter, appCenter.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }))

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append((workspace, workspace.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.powerMonitor?.refresh()
                    self.recheckAccessibility()
                    self.refresh()
                }
            }))
        }
        observers.append((workspace, workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }))

        keyTap.onAccessRevoked = { [weak self] in
            self?.handleAccessRevoked()
        }
        powerMonitor = PowerMonitor { [weak self] in
            self?.refresh()
        }
        refresh()
        updateKeyTap()
        if brightnessKeysNeedAccess { requestBrightnessKeyAccess() }
    }

    /// Restores every display without changing the saved settings.
    func shutdown() {
        for (center, token) in observers {
            center.removeObserver(token)
        }
        observers.removeAll()
        accessTimer?.invalidate()
        accessTimer = nil
        powerMonitor?.stop()
        powerMonitor = nil
        keyTap.stop()
        stopBoosting()
        timer?.invalidate()
        timer = nil
        isStarted = false
        hasPersistedRuntimeStatus = false
        defaults.set("off", forKey: Key.runtimeStatus)
        defaults.removeObject(forKey: Key.effectiveBoost)
    }

    /// Moves the boost one step along a fixed grid, so presses always land on round values. Stepping up while off
    /// resumes the last boost; stepping down past the bottom turns the boost off but keeps the last step for next
    /// time. Returns false when the boost is already off and there is nothing to lower.
    @discardableResult
    func stepBoost(up: Bool, fine: Bool = false) -> Bool {
        let step = fine ? 0.025 : 0.1
        let lower = Self.boostRange.lowerBound
        let currentBoost = Self.sanitizeBoost(boost)
        let position = (currentBoost - lower) / step
        if up {
            batchUpdates {
                if isEnabled || currentBoost <= lower + 0.001 {
                    boost = Self.sanitizeBoost(lower + ((position + 0.001).rounded(.down) + 1) * step)
                }
                isEnabled = true
            }
            return true
        }
        guard isEnabled else { return false }
        let lowered = lower + ((position - 0.001).rounded(.up) - 1) * step
        if lowered > lower + 0.001 {
            boost = Self.sanitizeBoost(lowered)
        } else {
            isEnabled = false
        }
        return true
    }

    /// Applies a parsed `maxbright://` command URL action in a single batched refresh.
    func applyCommandURLAction(_ action: CommandURLAction) {
        batchUpdates {
            switch action {
            case .quit:
                break
            case .on:
                isEnabled = true
            case .off:
                isEnabled = false
            case .toggle:
                isEnabled.toggle()
            case .boost(let percent):
                if percent == 0 {
                    boost = 1.0
                    isEnabled = false
                } else {
                    boost = 1 + percent / 100
                    isEnabled = true
                }
            }
        }
    }

    /// The brightness keys carry on past the top of the system range. At full system brightness, brightness-up
    /// raises the boost and brightness-down lowers it a step at a time; once the boost is off, brightness-down
    /// dims the display directly using the unified MaxBright HUD so macOS's native HUD never pops up on top.
    /// Returns whether the key press was used.
    func handleBrightnessKey(_ key: BrightnessKeyTap.Key, fine: Bool) -> Bool {
        guard let brightness = PanelLuminance.userBrightness(), brightness.isFinite else {
            DispatchQueue.main.async { [weak self] in
                self?.onBrightnessKeyPassThrough?()
            }
            return false
        }
        let canBoost = Self.canInterceptBrightnessKey(
            brightness: brightness,
            pauseReason: pauseReason(refreshPower: false),
            hasXDRDisplay: !Self.xdrScreens().isEmpty,
            isSupported: status != .unsupported && (!applyHardwareRefresh || EDRTriggerWindow.isMetalAvailable)
        )
        if canBoost {
            deferRefresh = true
            needsDeferredRefresh = false
            let handled = stepBoost(up: key == .up, fine: fine)
            let shouldRefresh = needsDeferredRefresh
            deferRefresh = false
            needsDeferredRefresh = false
            if handled {
                DispatchQueue.main.async { [weak self] in
                    if shouldRefresh { self?.refresh() }
                    self?.onBrightnessKey?(.boost, nil)
                }
                return true
            }
        }
        // Step system brightness directly across the full 0...1 range (both inside and outside EDR mode) so
        // transitions across 100% or out of EDR never trigger macOS's native HUD over MaxBright's HUD.
        guard let newBrightness = PanelLuminance.stepUserBrightness(from: brightness, up: key == .up, fine: fine) else {
            DispatchQueue.main.async { [weak self] in
                self?.onBrightnessKeyPassThrough?()
            }
            return false
        }
        DispatchQueue.main.async { [weak self] in
            self?.onBrightnessKey?(.systemBrightness, Double(newBrightness))
        }
        return true
    }

    /// Asks macOS for the Accessibility permission the brightness keys need.
    func requestBrightnessKeyAccess() {
        // Use the documented string value of kAXTrustedCheckOptionPrompt to avoid Swift 6 shared-var warnings on the C global.
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Re-checks Accessibility permission (e.g. when opening the menu or waking from sleep).
    func recheckAccessibility() {
        guard useBrightnessKeys else {
            updateKeyTap()
            return
        }
        if !brightnessKeysNeedAccess && !AXIsProcessTrusted() {
            keyTap.stop()
        }
        updateKeyTap()
    }

    private func handleAccessRevoked() {
        updateKeyTap()
    }

    private func batchUpdates(_ updates: () -> Void) {
        let wasDeferring = deferRefresh
        deferRefresh = true
        if !wasDeferring {
            needsDeferredRefresh = false
        }
        updates()
        if !wasDeferring {
            deferRefresh = false
            if needsDeferredRefresh {
                needsDeferredRefresh = false
                refresh()
            }
        }
    }

    private func scheduleRefreshIfNeeded() {
        if deferRefresh {
            needsDeferredRefresh = true
            return
        }
        refresh()
    }

    private func updateKeyTap() {
        accessTimer?.invalidate()
        accessTimer = nil
        guard useBrightnessKeys else {
            keyTap.stop()
            brightnessKeysNeedAccess = false
            return
        }
        brightnessKeysNeedAccess = !keyTap.start()
        guard brightnessKeysNeedAccess else { return }
        // Start the moment access is granted in System Settings.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                if AXIsProcessTrusted() { self?.updateKeyTap() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        accessTimer = timer
    }

    func refresh() {
        refreshCount += 1
        guard isEnabled else { return idle(.off) }
        if let reason = pauseReason() { return idle(.paused(reason: reason)) }
        guard applyHardwareRefresh else {
            setStatus(boost <= Self.boostRange.lowerBound + 0.001 ? .active(effective: 1.0) : .engaging)
            return
        }

        let screens = Self.xdrScreens()
        guard !screens.isEmpty, EDRTriggerWindow.isMetalAvailable else { return idle(.unsupported) }

        if boost <= Self.boostRange.lowerBound + 0.001 {
            stopBoosting()
            timer?.invalidate()
            timer = nil
            setStatus(.active(effective: 1.0))
            return
        }

        var present = Set<CGDirectDisplayID>()
        var anyAvailable = false
        var anyEngaged = false
        var engagedFactors: [Double] = []

        for screen in screens {
            guard let id = screen.displayID else { continue }
            present.insert(id)
            let booster = boosters[id] ?? DisplayBooster(displayID: id, screen: screen)
            boosters[id] = booster
            booster.follow(screen)

            guard booster.isAvailable else { continue }
            anyAvailable = true

            // Headroom is how far above SDR white the panel can go right now. It ramps up once EDR engages and
            // shrinks as system brightness rises or the panel heats up. Boosting past it would clip highlights.
            let headroom = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
            let safeHeadroom = headroom.isFinite ? max(headroom, Self.boostRange.lowerBound) : Self.boostRange.lowerBound
            let factor = min(max(boost, Self.boostRange.lowerBound), safeHeadroom)
            let actual = Double(booster.apply(factor: Float(factor)))
            appliedFactors[id] = actual

            if safeHeadroom > 1.001 && actual > 1.001 {
                anyEngaged = true
                engagedFactors.append(actual)
            }
        }
        for (id, booster) in boosters where !present.contains(id) {
            booster.stop(restoreBaseline: true)
            boosters[id] = nil
            appliedFactors[id] = nil
        }

        guard anyAvailable else { return idle(.unsupported) }

        let effective = engagedFactors.min() ?? 1.0
        let roundedEffective = (effective * 100).rounded() / 100
        let newStatus: Status = anyEngaged ? .active(effective: roundedEffective) : .engaging

        if let builtInID = PanelLuminance.builtInDisplayID(),
           let builtInFactor = appliedFactors[builtInID] {
            builtInAppliedBoost = builtInFactor
        } else {
            builtInAppliedBoost = anyEngaged ? roundedEffective : 1
        }

        startTimer()
        setStatus(newStatus)
    }

    private static func xdrScreens() -> [NSScreen] {
        NSScreen.screens.filter { $0.maximumPotentialExtendedDynamicRangeColorComponentValue > 1 }
    }

    private func pauseReason(refreshPower: Bool = true) -> String? {
        if refreshPower { powerMonitor?.refresh() }
        guard let power = powerMonitor?.state, power.onBattery else { return nil }
        if pauseOnBattery { return "on battery power" }
        if pauseOnLowBattery, let level = power.batteryLevel, level < Self.lowBatteryThreshold {
            return "battery below \(Self.lowBatteryThreshold)%"
        }
        return nil
    }

    private func idle(_ status: Status) {
        stopBoosting()
        timer?.invalidate()
        timer = nil
        setStatus(status)
    }

    private func stopBoosting() {
        guard applyHardwareRefresh else {
            boosters.removeAll()
            appliedFactors.removeAll()
            builtInAppliedBoost = 1
            return
        }
        let ownerships = boosters.values.map { $0.checkOwnership() }
        let restoreNative = Self.shouldRestoreNativeColorSync(for: ownerships)
        for booster in boosters.values {
            _ = booster.stop(restoreBaseline: !restoreNative)
        }
        if restoreNative {
            CGDisplayRestoreColorSyncSettings()
        }
        boosters.removeAll()
        appliedFactors.removeAll()
        builtInAppliedBoost = 1
    }

    /// Re-checks headroom and our gamma tables twice a second while boosting.
    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func setStatus(_ newStatus: Status) {
        let changed = status != newStatus
        if changed { status = newStatus }
        if changed || !hasPersistedRuntimeStatus {
            persistRuntimeStatus(newStatus)
            hasPersistedRuntimeStatus = true
        }
    }

    private func persistRuntimeStatus(_ status: Status) {
        switch status {
        case .off:
            defaults.set("off", forKey: Key.runtimeStatus)
            defaults.removeObject(forKey: Key.effectiveBoost)
        case .engaging:
            defaults.set("engaging", forKey: Key.runtimeStatus)
            defaults.removeObject(forKey: Key.effectiveBoost)
        case .active(let effective):
            defaults.set("active", forKey: Key.runtimeStatus)
            defaults.set(effective, forKey: Key.effectiveBoost)
        case .paused(let reason):
            defaults.set("paused: \(reason)", forKey: Key.runtimeStatus)
            defaults.removeObject(forKey: Key.effectiveBoost)
        case .unsupported:
            defaults.set("unsupported", forKey: Key.runtimeStatus)
            defaults.removeObject(forKey: Key.effectiveBoost)
        }
    }
}
