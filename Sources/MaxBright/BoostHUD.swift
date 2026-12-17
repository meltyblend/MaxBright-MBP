import AppKit
import SwiftUI

/// A small on-screen indicator, like the system brightness HUD, shown when the boost changes from the keyboard.
@MainActor
final class BoostHUD {
    private static let cornerRadius: CGFloat = 16
    static let hudLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow)))
    static let activeSpaceBehavior: NSWindow.CollectionBehavior = [
        .moveToActiveSpace, .stationary, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllApplications,
    ]
    static let allSpacesBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllApplications,
    ]

    private let panel: NSPanel
    var configuredPanel: NSPanel { panel }
    private let host: NSHostingView<HUDView>
    private let readings = HUDReadings()
    private nonisolated(unsafe) var refreshTimer: Timer?
    private nonisolated(unsafe) var hideTask: Task<Void, Never>?

    private final class SendableTimer: @unchecked Sendable {
        let timer: Timer
        init(_ timer: Timer) { self.timer = timer }
    }

    init(controller: BrightnessController) {
        let host = NSHostingView(rootView: HUDView(controller: controller, readings: readings))
        self.host = host
        let size = host.fittingSize

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.roundedMask(radius: Self.cornerRadius)
        host.frame = background.bounds
        host.autoresizingMask = [.width, .height]
        background.addSubview(host)

        panel = NSPanel(contentRect: background.frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.worksWhenModal = true
        panel.canBecomeVisibleWithoutLogin = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.level = Self.hudLevel
        panel.collectionBehavior = Self.allSpacesBehavior
        panel.contentView = background
    }

    deinit {
        hideTask?.cancel()
        if let timer = refreshTimer {
            if Thread.isMainThread {
                timer.invalidate()
            } else {
                let box = SendableTimer(timer)
                DispatchQueue.main.async { box.timer.invalidate() }
            }
        }
    }

    func stop() {
        hideTask?.cancel()
        hideTask = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        panel.orderOut(nil)
    }

    func show(mode: BrightnessController.HUDMode = .boost, expectedBrightness: Double? = nil) {
        hideTask?.cancel()
        hideTask = nil

        let mouseLocation = NSEvent.mouseLocation
        let builtInScreen = NSScreen.screens.first(where: { $0.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false })
        let mouseScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) })
        let screen: NSScreen?
        switch mode {
        case .boost:
            let mouseXDR = mouseScreen.flatMap {
                $0.maximumPotentialExtendedDynamicRangeColorComponentValue > 1 ? $0 : nil
            }
            screen = mouseXDR ?? builtInScreen ?? mouseScreen ?? NSScreen.main ?? NSScreen.screens.first
        case .systemBrightness:
            screen = builtInScreen ?? mouseScreen ?? NSScreen.main ?? NSScreen.screens.first
        }
        guard let screen else { return }

        readings.mode = mode
        readings.update(expectedBrightness: expectedBrightness)
        host.layoutSubtreeIfNeeded()

        let fittingSize = host.fittingSize
        if fittingSize.width > 0, fittingSize.height > 0, panel.frame.size != fittingSize {
            panel.setContentSize(fittingSize)
        }

        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: screen.frame.midX - size.width / 2,
                                     y: screen.frame.minY + screen.frame.height * 0.12))
        // A new animation on alphaValue replaces a fade-out that is still running.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().alphaValue = 1
        }
        panel.alphaValue = 1
        panel.level = Self.hudLevel
        if !panel.isVisible || !panel.isOnActiveSpace {
            // Briefly move onto the active Space (including full-screen Spaces) before re-arming all-Spaces behavior.
            panel.collectionBehavior = Self.activeSpaceBehavior
            panel.orderFrontRegardless()
            panel.collectionBehavior = Self.allSpacesBehavior
        } else {
            panel.orderFrontRegardless()
        }

        // The brightness and nits change outside the app (the setting applies a moment after it is set, and the
        // panel ramps in and out of EDR mode), so keep reading them while the HUD is up.
        if refreshTimer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.readings.update()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            refreshTimer = timer
        }

        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled else { return }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.4
                    self.panel.animator().alphaValue = 0
                }, completionHandler: {
                    continuation.resume()
                })
            }
            guard !Task.isCancelled else { return }
            self.panel.orderOut(nil)
            self.refreshTimer?.invalidate()
            self.refreshTimer = nil
        }
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// The display values the HUD shows that the app doesn't own, refreshed explicitly so the view redraws when they
/// change. (A TimelineView in this never-key panel doesn't reliably tick.)
@MainActor
private final class HUDReadings: ObservableObject {
    @Published var mode: BrightnessController.HUDMode = .boost
    @Published private(set) var brightness: Double = 0
    @Published private(set) var standardNits: Double?

    func update(expectedBrightness: Double? = nil) {
        let brightness: Double
        if let expectedBrightness, expectedBrightness.isFinite {
            brightness = min(max(expectedBrightness, 0), 1)
        } else {
            let rawBrightness = PanelLuminance.userBrightness() ?? 0
            brightness = rawBrightness.isFinite ? Double(min(max(rawBrightness, 0), 1)) : 0
        }
        let rawNits = PanelLuminance.standardWhiteNits()
        let standardNits = (rawNits?.isFinite == true) ? rawNits : nil
        if brightness != self.brightness { self.brightness = brightness }
        if standardNits != self.standardNits { self.standardNits = standardNits }
    }
}

private struct HUDView: View {
    @ObservedObject var controller: BrightnessController
    @ObservedObject var readings: HUDReadings

    private var showsBoost: Bool {
        readings.mode == .boost && controller.isEnabled
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: (showsBoost && controller.isBoosting) ? "sun.max.fill" : "sun.max")
                .font(.system(size: 26))
                .foregroundStyle((showsBoost && controller.isBoosting) ? Color.orange : Color.secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(showsBoost ? "XDR boost" : "Brightness")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Text(detail)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                // Drawn by hand: a ProgressView in a window that never becomes key renders grey.
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule()
                            .fill(showsBoost ? Color.orange : Color.primary)
                            .frame(width: proxy.size.width * level)
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: 320)
    }

    /// The boost while it is on and in boost mode, otherwise the system brightness setting.
    private var level: Double {
        let raw: Double
        if showsBoost {
            let range = BrightnessController.boostRange
            raw = (controller.boost - range.lowerBound) / (range.upperBound - range.lowerBound)
        } else {
            raw = readings.brightness
        }
        guard raw.isFinite else { return 0 }
        return min(max(raw, 0), 1)
    }

    private var detail: String {
        if !showsBoost {
            let amount = "\(PanelLuminance.safeRoundedInt(level * 100))%"
            guard let nits = readings.standardNits, nits.isFinite else { return amount }
            return "\(amount) · \(PanelLuminance.safeRoundedInt(nits * controller.builtInAppliedBoost)) nits"
        }
        switch controller.status {
        case .paused(let reason):
            return "Paused · \(reason)"
        case .unsupported:
            return "No XDR display"
        case .off, .engaging, .active:
            let amount = "+\(PanelLuminance.safeRoundedInt((controller.boost - 1) * 100))%"
            guard let nits = readings.standardNits, nits.isFinite else { return amount }
            return "\(amount) · \(PanelLuminance.safeRoundedInt(nits * controller.builtInAppliedBoost)) nits"
        }
    }
}
