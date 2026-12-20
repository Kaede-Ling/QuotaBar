import AppKit
import SwiftUI
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private let model = Monitor()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private lazy var popup = Popup(model:model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let b = item.button else { return }
        b.target = self
        b.action = #selector(toggle)
        b.sendAction(on:[.leftMouseUp,.rightMouseUp])
        b.setAccessibilityLabel("QuotaBar 用量")
        popup.delegate = self
        UNUserNotificationCenter.current().delegate = self
        model.changed = { [weak self] in self?.update() }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector:#selector(woke),name:NSWorkspace.didWakeNotification,object:nil)
        update()
        model.start()
        DispatchQueue.main.async { [weak self] in self?.show() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner,.list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        if let provider = Provider.allCases.first(where:{ id.hasPrefix($0.tool + ".") }) {
            Task { @MainActor in
                self.model.showingSettings = false
                self.model.selected = self.model.services.contains(provider) ? provider : .codex
                self.show()
            }
        }
        completionHandler()
    }

    @objc private func woke() { model.tick() }

    private func update() {
        guard let b = item.button else { return }
        let entries = model.entries
        let labels = model.menuDetails(entries)
        b.toolTip = labels.isEmpty ? "QuotaBar · 右键设置菜单栏" : labels.joined(separator:"\n")
        b.setAccessibilityValue(labels.joined(separator:"，"))
        b.image = MenuArtwork.image(entries,model.preferences,at:model.now,forecast:model.menuForecast)
        if popup.isVisible { position() }
    }

    private func position() {
        guard let b = item.button, let bar = b.window, let screen = bar.screen else { return }
        let frame = bar.convertToScreen(b.convert(b.bounds,to:nil))
        let size = popup.glassSize
        let bounds = screen.visibleFrame
        let center = popup.isVisible && model.showingSettings ? popup.frame.midX : frame.midX
        let x = min(bounds.maxX-size.width-7,max(bounds.minX+7,round(center-size.width/2)))
        let y = min(frame.minY,bounds.maxY) - size.height - 5
        popup.placeGlass(at:NSPoint(x:x,y:y))
    }

    @objc private func toggle() {
        let event = NSApp.currentEvent
        let settings = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if !settings && popup.isVisible { popup.orderOut(nil); return }
        model.showingSettings = settings
        show()
    }
    private func show() {
        model.tick()
        position()
        popup.makeKeyAndOrderFront(nil)
    }
    func windowDidResignKey(_ notification: Notification) {
        if let b = item.button, let bar = b.window,
           bar.convertToScreen(b.convert(b.bounds,to:nil)).contains(NSEvent.mouseLocation) { return }
        popup.orderOut(nil)
    }
}

@main enum QuotaBar {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
