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
                model.accounts = [0]
                model.accept(.init(.codex),Reading(plan:"Pro Lite",windows:[
                    Window(minutes:10080,used:76,reset:Date().addingTimeInterval(400000))!
                ]))
                model.accept(.init(.claude),Reading(plan:"Pro",windows:[
                    Window(minutes:300,used:0)!, Window(minutes:10080,used:91,reset:Date().addingTimeInterval(18000))!
                ]))
                model.accept(.init(.agy),Reading(plan:"Google AI Pro",windows:[
                    Window("Gemini",minutes:300,used:32,reset:Date().addingTimeInterval(12360))!,
                    Window("Gemini",minutes:10080,used:9,reset:Date().addingTimeInterval(510000))!,
                    Window("Claude / GPT",minutes:300,used:0)!, Window("Claude / GPT",minutes:10080,used:0)!
                ]))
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
                }
                popup.orderOut(nil)
                prefs.removePersistentDomain(forName:domain)
                exit(0)
            } catch { print(error); exit(1) }
        }
        app.run()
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
            var last:CGFloat = .infinity
            var clearSharpness:CGFloat = 0
            for strength:Double in [0,25,48,75,100] {
                model.appearance.strength = strength
                try await Task.sleep(for:.milliseconds(380))
                let shot = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                let image = NSBitmapImageRep(cgImage:shot)
                // Compare the edge with the two flat regions. A uniform tint
                // reduces both contrasts equally and would fail this test.
                func contrast(_ distance:Int) throws -> CGFloat {
                    let center = image.pixelsWide/2
                    guard let left = image.colorAt(x:center-distance,y:130),
                          let right = image.colorAt(x:center+distance,y:130) else { throw ReadIssue.badData }
                    return left.redComponent - right.redComponent
                }
                let edge = try contrast(24)
                let colors = try contrast(180)
                guard colors > 0.1, edge < last else { throw ReadIssue.badData }
                last = edge
                let sharpness = edge / colors
                print(dark ? "dark" : "light","blur",strength,"edge",edge,"relative sharpness",sharpness)
                if strength == 100 {
                    guard sharpness < clearSharpness * 0.8 else { throw ReadIssue.badData }
                    try await verify(popup,origin:origin,name:dark ? "blur-dark" : "blur-light")
                }
                if strength == 0 {
                    clearSharpness = sharpness
                    // Compare the same backdrop against a bare AppKit surface. The
                    // material itself changes both color and the boundary between patches.
                    let host = popup.contentView!
                    let root = NSView(frame:host.frame)
                    let reference = NSGlassEffectView(frame:popup.convertFromScreen(NSRect(origin:origin,size:popup.glassSize)))
                    reference.style = .clear
                    reference.cornerRadius = PanelView.cornerRadius
                    root.addSubview(reference)
                    popup.contentView = root
                    try await Task.sleep(for:.milliseconds(380))
                    let baseline = try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                    popup.contentView = host
                    let original = NSBitmapImageRep(cgImage:baseline)
                    var difference:CGFloat = 0
                    for x in (image.pixelsWide/4)...(3*image.pixelsWide/4) {
                        guard let a = image.colorAt(x:x,y:130),let b = original.colorAt(x:x,y:130) else { throw ReadIssue.badData }
                        difference = max(difference,abs(a.redComponent-b.redComponent),
                                         abs(a.greenComponent-b.greenComponent),abs(a.blueComponent-b.blueComponent))
                    }
                    print("native glass max channel difference",difference)
                    guard difference <= 3.0/255 else { throw ReadIssue.badData }
                    try await verify(popup,origin:origin,name:dark ? "clear-dark" : "clear-light")
                }
            }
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
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            func surface(_ view:NSView) -> NSGlassEffectView? {
                if let glass = view as? NSGlassEffectView, glass.convert(glass.bounds,to:nil) == face { return glass }
                for subview in view.subviews {
                    if let glass = surface(subview) { return glass }
                }
                return nil
            }
            guard let glass = surface(popup.contentView!), glass.style == .clear,
                  glass.cornerRadius == PanelView.cornerRadius, glass.tintColor == nil,
                  glass.alphaValue == 1, !glass.isHiddenOrHasHiddenAncestor, glass.layer?.mask == nil else {
                print(name,"missing full-size clear glass")
                throw ReadIssue.badData
            }
        }
        if CommandLine.arguments.count == 2 {
            let dir = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
            try image.representation(using:.png,properties:[:])!.write(to:dir.appending(path:name+".png"))
        }
    }
}
