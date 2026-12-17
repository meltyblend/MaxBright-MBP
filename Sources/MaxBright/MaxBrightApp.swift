import AppKit
import Carbon.HIToolbox
import SwiftUI

@main
struct MaxBrightApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var controller = BrightnessController.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView(controller: controller)
        } label: {
            Image(systemName: controller.isBoosting ? "sun.max.fill" : "sun.max")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var hotKeys: HotKeyCenter?
    private var hud: BoostHUD?
    private var hasFinishedLaunching = false
    private var pendingURLs: [URL] = []

    nonisolated func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            if CommandLine.arguments.contains("--unregister-login-item") {
                LoginItem.unregisterForUninstall()
                NSApp.terminate(nil)
                return
            }

            // Ensure accessory activation policy before creating windows so HUD/EDR panels join full-screen Spaces.
            NSApp.setActivationPolicy(.accessory)

            let controller = BrightnessController.shared
            let hud = BoostHUD(controller: controller)
            controller.onBrightnessKey = { mode, expectedBrightness in
                hud.show(mode: mode, expectedBrightness: expectedBrightness)
            }
            controller.onBrightnessKeyPassThrough = {
                hud.stop()
            }
            controller.start()

            let modifiers = controlKey | optionKey | cmdKey
            let hotKeys = HotKeyCenter()
            hotKeys.register(keyCode: kVK_ANSI_B, modifiers: modifiers) {
                controller.isEnabled.toggle()
                hud.show(mode: .boost)
            }
            hotKeys.register(keyCode: kVK_ANSI_Equal, modifiers: modifiers) {
                controller.stepBoost(up: true)
                hud.show(mode: .boost)
            }
            hotKeys.register(keyCode: kVK_ANSI_Minus, modifiers: modifiers) {
                controller.stepBoost(up: false)
                hud.show(mode: .boost)
            }
            self.hotKeys = hotKeys
            self.hud = hud
            hasFinishedLaunching = true

            if !pendingURLs.isEmpty {
                let urls = pendingURLs
                pendingURLs.removeAll()
                handleURLs(urls)
            }
        }
    }

    /// Handles the links the `maxbright` command sends: maxbright://on, maxbright://off, maxbright://toggle,
    /// maxbright://boost/60 (percent above the standard maximum) and maxbright://quit. Shortcuts and launchers can
    /// use them too.
    nonisolated func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            if !hasFinishedLaunching {
                pendingURLs.append(contentsOf: urls)
                return
            }
            handleURLs(urls)
        }
    }

    nonisolated func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            hud?.stop()
            BrightnessController.shared.shutdown()
        }
    }

    private func handleURLs(_ urls: [URL]) {
        let controller = BrightnessController.shared
        for url in urls {
            guard let action = BrightnessController.parseCommandURL(url) else { continue }
            if case .quit = action {
                NSApp.terminate(nil)
                return
            }
            controller.applyCommandURLAction(action)
            hud?.show(mode: .boost)
        }
    }
}
