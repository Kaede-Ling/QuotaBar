import AppKit
import SwiftUI
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private let model = Monitor()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private lazy var popup = Popup(model:model)
    private var appearanceObservation:NSKeyValueObservation?
    private var menuLayout:MenuArtwork.Layout?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let b = item.button else { return }
        b.target = self
        b.action = #selector(toggle)
        b.sendAction(on:[.leftMouseUp,.rightMouseUp])
        b.setAccessibilityLabel("QuotaBar 用量")
        popup.delegate = self
        popup.didHide = { [weak self] in self?.update() }
        appearanceObservation = b.observe(\.effectiveAppearance) { [weak self] _,_ in
            Task { @MainActor in self?.update() }
        }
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
                self.show(page:provider)
            }
        }
        completionHandler()
    }

    @objc private func woke() { model.tick() }

    private func update(opening:Bool = false) {
        guard let b = item.button else { return }
        let entries = model.entries
        let labels = model.menuDetails(entries)
        b.toolTip = labels.isEmpty ? "QuotaBar · 右键设置菜单栏" : labels.joined(separator:"\n")
        b.setAccessibilityValue(labels.joined(separator:"，"))
        let shown = opening || popup.isVisible
        let layout = MenuArtwork.layout(entries,model.preferences,at:model.now,forecast:model.menuForecast)
        menuLayout = layout
        let white = b.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
        let lifted = shown && model.guide == nil && !model.showingSettings ? model.selected : nil
        b.image = layout.image(whiteIcons:white,lifted:lifted)
        b.highlight(shown)
        guard shown, let bar = b.window, let screen = bar.screen else { return }
        let frame = bar.convertToScreen(b.convert(b.bounds,to:nil))
        let size = popup.glassSize
        let bounds = screen.visibleFrame
        var x = frame.midX-size.width/2
        popup.source = nil
        if let lifted, let offset = layout.iconCenter(lifted) {
            let icon = NSPoint(x:frame.midX-layout.width/2+offset,y:frame.midY)
            popup.source = Popup.Source(provider:lifted,point:icon,white:white)
            x = icon.x-PanelView.tabCenter(lifted)
        }
        // Keep the panel still when changing tabs. At a screen edge the glyph
        // travels to the actual tab, even if it cannot land directly below.
        if !opening { x = popup.frame.midX-size.width/2 }
        x = min(bounds.maxX-size.width-7,max(bounds.minX+7,round(x)))
        let y = min(bar.frame.minY,bounds.maxY) - size.height - 5
        popup.placeGlass(at:NSPoint(x:x,y:y))
    }

    @objc private func toggle() {
        if model.guide != nil {
            if popup.isVisible && !popup.isClosing { popup.dismiss() } else { show() }
            return
        }
        let event = NSApp.currentEvent
        let settings = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        var selected = model.selected
        if !settings, let b = item.button, let event, event.window === b.window, let layout = menuLayout {
            let x = b.convert(event.locationInWindow,from:nil).x-b.bounds.midX+layout.width/2
            if let provider = layout.service(at:max(0,x)) { selected = provider }
        }
        if !settings && popup.isVisible && !popup.isClosing {
            popup.dismiss()
            if selected == model.selected || model.showingSettings { return }
        }
        show(page:settings ? nil : selected)
    }

    private func show() {
        show(page:model.showingSettings ? nil : model.selected)
    }

    private func show(page:Provider?) {
        popup.request(page) { [weak self] in
            guard let self else { return }
            if let page, page != model.selected { model.selected = page }
            model.showingSettings = page == nil
            model.tick()
            update(opening:!popup.isVisible)
            popup.present()
        }
    }
    func windowDidResignKey(_ notification: Notification) {
        if let b = item.button, let bar = b.window,
           bar.convertToScreen(b.convert(b.bounds,to:nil)).contains(NSEvent.mouseLocation) { return }
        popup.dismiss()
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
