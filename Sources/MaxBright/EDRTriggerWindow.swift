import AppKit
import MetalKit

/// A 1×1 point, fully transparent window whose Metal layer requests extended dynamic range.
///
/// While EDR content is on screen, macOS switches the XDR panel into EDR mode: the backlight is driven past
/// the SDR limit and headroom above SDR white becomes available. The window draws nothing visible.
@MainActor
final class EDRTriggerWindow: NSPanel {
    nonisolated static var isMetalAvailable: Bool {
        MTLCreateSystemDefaultDevice() != nil
    }

    private static let activeSpaceBehavior: NSWindow.CollectionBehavior = [
        .moveToActiveSpace, .stationary, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllApplications,
    ]
    private static let allSpacesBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllApplications,
    ]

    private let renderer: ClearRenderer
    private let metalView: MTKView

    init?(screen: NSScreen) {
        guard let device = MTLCreateSystemDefaultDevice(), let renderer = ClearRenderer(device: device) else { return nil }
        self.renderer = renderer
        let rect = Self.frame(on: screen)
        let view = MTKView(frame: NSRect(origin: .zero, size: rect.size), device: device)
        self.metalView = view
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

        isFloatingPanel = true
        hidesOnDeactivate = false
        worksWhenModal = true
        canBecomeVisibleWithoutLogin = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        level = .screenSaver
        collectionBehavior = Self.allSpacesBehavior
        sharingType = .none

        view.delegate = renderer
        view.colorPixelFormat = .rgba16Float
        view.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.preferredFramesPerSecond = 1
        view.layer?.isOpaque = false
        (view.layer as? CAMetalLayer)?.wantsExtendedDynamicRangeContent = true
        contentView = view
    }

    override func close() {
        metalView.isPaused = true
        metalView.delegate = nil
        super.close()
    }

    /// Keeps the window parked in the bottom-left corner of `screen` and on screen.
    func pin(to screen: NSScreen) {
        let target = Self.frame(on: screen)
        if frame != target { setFrame(target, display: true) }
        if !isVisible || !isOnActiveSpace {
            collectionBehavior = Self.activeSpaceBehavior
            orderFrontRegardless()
            collectionBehavior = Self.allSpacesBehavior
        }
    }

    private static func frame(on screen: NSScreen) -> NSRect {
        NSRect(x: screen.frame.minX, y: screen.frame.minY, width: 1, height: 1)
    }
}

@MainActor
private final class ClearRenderer: NSObject, MTKViewDelegate {
    private let queue: MTLCommandQueue

    init?(device: MTLDevice) {
        guard let queue = device.makeCommandQueue() else { return nil }
        self.queue = queue
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}
