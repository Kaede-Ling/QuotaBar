import AppKit
import SwiftUI
import ScreenCaptureKit

// Capture only this test's panel and, for glass checks, its own background window.
@main @MainActor enum Corners {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            do {
                let domain = "QuotaBar.Optics." + UUID().uuidString
                let prefs = UserDefaults(suiteName:domain)!
                let model = Monitor(defaults:prefs)
                model.finishGuide()
                model.dismissTimeHint()
                for service in Provider.allCases { model.accounts[service] = [1] }
                model.accept(.init(.codex),Reading(plan:"Pro Lite",windows:[
                    Window(minutes:10080,used:76,reset:Date().addingTimeInterval(400000))!
                ]).identifying(.codex,email:"test1@example.invalid"))
                model.accept(.init(.claude),Reading(plan:"Pro",windows:[
                    Window(minutes:300,used:0)!, Window(minutes:10080,used:91,reset:Date().addingTimeInterval(18000))!
                ]).identifying(.claude,email:"test1@example.invalid"))
                model.accept(.init(.agy),Reading(plan:"Google AI Pro",windows:[
                    Window("Gemini",minutes:300,used:32,reset:Date().addingTimeInterval(12360))!,
                    Window("Gemini",minutes:10080,used:9,reset:Date().addingTimeInterval(510000))!,
                    Window("Claude / GPT",minutes:300,used:0)!, Window("Claude / GPT",minutes:10080,used:0)!
                ]).identifying(.agy,email:"test1@example.invalid"))
                let popup = Popup(model:model)
                popup.ignoresMouseEvents = true
                popup.level = .normal
                for dark in [false,true] {
                    popup.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
                    for provider: Provider? in [.codex,.agy,nil,.claude] {
                        model.showingSettings = provider == nil
                        if let provider { model.selected = provider }
                        let origin = NSPoint(x:180,y:560-popup.glassSize.height)
                        popup.placeGlass(at:origin)
                        if !popup.isVisible { popup.orderBack(nil) }
                        popup.contentView?.layoutSubtreeIfNeeded()
                        popup.displayIfNeeded()
                        let name = (provider?.tool ?? "settings")+(dark ? "-dark" : "-light")
                        try await verify(popup,origin:origin,name:name)
                    }
                }
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency &&
                   !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                    try await verifyGlass(popup,model:model)
                    try await verifyAccounts(popup,model:model)
                }
                popup.orderOut(nil)
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    try await verifyHandoff(popup,model:model)
                }
                prefs.removePersistentDomain(forName:domain)
                exit(0)
            } catch { print(error); exit(1) }
        }
        app.run()
    }
    static func verifyHandoff(_ popup:Popup,model:Monitor) async throws {
        model.selected = .codex
        model.showingSettings = false
        popup.placeGlass(at:NSPoint(x:120,y:90))
        popup.orderBack(nil)
        popup.dismiss()
        var opened:[Provider] = []
        popup.request(.claude) { opened.append(.claude) }
        guard opened.isEmpty && popup.isClosing else { throw ReadIssue.badData }
        popup.request(.agy) { opened.append(.agy) }
        try await Task.sleep(for:.milliseconds(420))
        guard opened == [.agy] && !popup.isVisible else { throw ReadIssue.badData }
        print("Changing services waits for the first icon to return")
    }
    // An isolated window capture cannot tell whether colors behind the panel
    // actually come through. Compare two patches from a second, known window.
    static func verifyGlass(_ popup:Popup,model:Monitor) async throws {
        popup.orderOut(nil)
        model.showingSettings = true
        let origin = NSPoint(x:125,y:90)
        popup.placeGlass(at:origin)
        let back = NSWindow(contentRect:popup.frame,styleMask:.borderless,backing:.buffered,defer:false)
        back.hasShadow = false
        back.ignoresMouseEvents = true
        back.contentView = NSHostingView(rootView:HStack(spacing:0) {
            Color(rgb:0xF7BBED)
            Color(rgb:0x5072D2)
        })
        back.orderBack(nil)
        popup.order(.above,relativeTo:back.windowNumber)
        defer { back.orderOut(nil) }
        popup.contentView?.layoutSubtreeIfNeeded()
        popup.displayIfNeeded()
        let list = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:false)
        let ours = list.windows.filter { $0.windowID == CGWindowID(back.windowNumber) || $0.windowID == CGWindowID(popup.windowNumber) }
        guard ours.count == 2, let display = list.displays.first(where:{$0.displayID == CGMainDisplayID()}),
              let backdrop = ours.first(where:{$0.windowID == CGWindowID(back.windowNumber)}) else { throw ReadIssue.unavailable }
        let filter = SCContentFilter(display:display,including:ours)
        let config = SCStreamConfiguration()
        config.sourceRect = backdrop.frame
        config.width = Int(backdrop.frame.width)*2
        config.height = Int(backdrop.frame.height)*2
        config.showsCursor = false
        for dark in [false,true] {
            popup.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            try await Task.sleep(for:.milliseconds(380))
            let shot = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
            let image = NSBitmapImageRep(cgImage:shot)
            let center = image.pixelsWide/2
            guard let left = image.colorAt(x:center-180,y:130),
                  let right = image.colorAt(x:center+180,y:130) else { throw ReadIssue.badData }
            let contrast = left.redComponent - right.redComponent
            print(dark ? "dark" : "light","fixed glass backdrop contrast",contrast)
            guard contrast > 0.025 else { throw ReadIssue.badData }
        }
    }
    // A nested list can reserve the right height but leave quota rows blank.
    // Count the blue bars in a vertical slice clear of text and time markers.
    static func verifyAccounts(_ popup:Popup,model:Monitor) async throws {
        popup.orderOut(nil)
        model.showingSettings = false
        popup.appearance = NSAppearance(named:.aqua)
        let now = Date()
        for service:Provider in [.codex,.claude] {
            model.selected = service
            model.accounts[service] = Array(1...(service == .codex ? 3 : 6))
            for slot in model.slots {
                var windows = [Window(minutes:10080,used:50,reset:now.addingTimeInterval(300000))!]
                if service == .claude { windows.insert(Window(minutes:300,used:50,reset:now.addingTimeInterval(9000))!,at:0) }
                model.accept(slot,Reading(plan:"Pro",windows:windows).identifying(service,email:"test\(slot.index)@example.invalid"))
            }
            popup.placeGlass(at:NSPoint(x:120,y:70))
            popup.orderBack(nil)
            let image = try await capture(popup)
            var count = 0, previous = false
            for y in 130..<(image.pixelsHigh-170) {
                guard let c = image.colorAt(x:180,y:y) else { throw ReadIssue.badData }
                let blue = c.blueComponent - c.redComponent > 0.55
                if blue && !previous { count += 1 }
                previous = blue
            }
            print(service.rawValue,"visible quota bars",count)
            guard count == (service == .codex ? 3 : 4) else { throw ReadIssue.badData }
        }
    }
    static func capture(_ popup:Popup) async throws -> NSBitmapImageRep {
        try await Task.sleep(for:.milliseconds(440))
        guard !popup.hasShadow, !popup.isOpaque else { throw ReadIssue.badData }
        let list = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:false)
        guard let own = list.windows.first(where:{$0.windowID == CGWindowID(popup.windowNumber)}) else {throw ReadIssue.unavailable}
        let config = SCStreamConfiguration()
        config.width = Int(popup.frame.width)*2
        config.height = Int(popup.frame.height)*2
        config.ignoreShadowsSingleWindow = false
        config.showsCursor = false
        let shot = try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:own),configuration:config)
        return NSBitmapImageRep(cgImage:shot)
    }
    static func verify(_ popup:Popup,origin:NSPoint,name:String) async throws {
        let image = try await capture(popup)
        // The window resizes from the previous page. Use its final coordinates.
        let face = popup.convertFromScreen(CGRect(origin:origin,size:popup.glassSize))
        guard face.minX == 26, face.minY == 32, popup.frame.height == face.height + 37 else {
            print(name,"unexpected final panel position",face,popup.frame)
            throw ReadIssue.badData
        }
        func alpha(_ x:CGFloat,_ y:CGFloat) -> CGFloat {
            image.colorAt(x:Int(x*2),y:image.pixelsHigh-1-Int(y*2))!.alphaComponent
        }
        let values = [face.minX,face.maxX-0.5].flatMap { x in [alpha(x,face.minY),alpha(x,face.maxY-0.5)] }
        print(name,"max corner opacity",values.max() ?? -1)
        let edges = [alpha(face.midX,0),alpha(face.midX,popup.frame.height-0.5),
                     alpha(0,face.midY),alpha(popup.frame.width-0.5,face.midY)]
        print("max edge opacity",edges.max() ?? -1)
        guard edges.allSatisfy({ $0 < 0.01 }), values.allSatisfy({ $0 < 0.09 }),
              alpha(face.midX,face.minY-3) > 0.01 else { throw ReadIssue.badData }
        if CommandLine.arguments.count == 2 {
            let dir = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
            try image.representation(using:.png,properties:[:])!.write(to:dir.appending(path:name+".png"))
        }
    }
}
