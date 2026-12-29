import SwiftUI
import UserNotifications

@main
@MainActor
enum FanForMac {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    private let model = Model()
    private let popover = NSPopover()
    private var item: NSStatusItem?
    private let pressureSource = DispatchSource.makeMemoryPressureSource(
        eventMask: [.normal, .warning, .critical], queue: .main)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        let button = item.button
        button?.image = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: "FanForMac")
        button?.imagePosition = .imageLeading
        button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button?.toolTip = "FanForMac"
        button?.target = self
        button?.action = #selector(toggle)
        button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.delegate = self
        model.onMenu = { [weak button] display in
            button?.image = display.image()
            button?.title = display.compact ? "" : display.text
            button?.imagePosition = display.compact || display.text.isEmpty ? .imageOnly : .imageLeading
            button?.toolTip = "FanForMac " + display.text
            button?.setAccessibilityLabel("FanForMac " + display.text)
        }
        UNUserNotificationCenter.current().delegate = self
        pressureSource.setEventHandler { [weak self] in
            guard let self else { return }
            let event = self.pressureSource.data
            let fallback: MemoryPressure = event.contains(.critical) ? .critical : event.contains(.warning) ? .warning : .normal
            self.model.updatePressure(MemoryPressure(rawValue: pressure_level()) ?? fallback)
        }
        pressureSource.activate()
        model.onFailure = { [weak self] text in
            guard let self else { return }
            self.show()
            self.model.alert = text
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        model.restart()
        if !UserDefaults.standard.bool(forKey: "didShowPanel") {
            UserDefaults.standard.set(true, forKey: "didShowPanel")
            DispatchQueue.main.async { self.show() }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil) } else { show() }
    }

    private func show() {
        guard let button = item?.button, !popover.isShown else { return }
        model.panel(true)
        let controller = NSHostingController(rootView: Dashboard(model: model))
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        model.panel(false)
        popover.contentViewController = nil
    }
    @objc private func sleep() { model.sleep(true) }
    @objc private func wake() { model.sleep(false) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { model.stop() }
}
