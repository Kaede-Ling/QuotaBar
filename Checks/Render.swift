import AppKit
import SwiftUI
import ScreenCaptureKit

struct Wallpaper: View {
    let shift: Double = 0.037
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x:x*w,y:y*h) }
            func sheet(_ path:Path,_ colors:[Int],_ a:CGPoint,_ b:CGPoint) {
                context.fill(path,with:.linearGradient(Gradient(colors:colors.map(Color.init(rgb:))),startPoint:a,endPoint:b))
            }
            func wave(_ a: CGFloat,_ b: CGFloat,_ c:CGFloat,_ d: CGFloat) -> Path {
                var p=Path()
                p.move(to: at(-0.1,a+shift))
                p.addCurve(to:at(1.1,d-shift),control1: at(0.22,b+shift*2.1),control2: at(0.76,c-shift*0.7))
                p.addLine(to:at(1.1,1.2));p.addLine(to:at(-0.1,1.2)); p.closeSubpath()
                return p
            }
            let field=Path(CGRect(origin:.zero,size:size))
            sheet(field,[0x8056D9,0x5F6CEF,0x3A42C9],at(0,0),at(1,0.30))
            context.fill(field,with:.radialGradient(Gradient(colors:[Color(rgb:0xF0A5EE).opacity(0.84),.clear]),center:at(0.13,0.4+shift),startRadius:0,endRadius:w*0.53))
            sheet(wave(0.06,0.42,0.10,0.55),[0xA670EC,0xFFD1F6,0xA17AF6,0x6179F7],at(0.12,0.18),at(0.88,0.69))
            sheet(wave(0.12,0.41,0.20,0.60),[0xE892D6,0xB580ED,0x716AED,0x3F59E9],at(0.02,0.19),at(0.56,0.83))
            sheet(wave(0.34,0.25,0.63,0.49),[0x8C77F1,0x646AF0,0x4943D8,0x3734BA],at(0.2,0.22),at(0.85,0.93))
            sheet(wave(0.42,0.23,0.87,0.52),[0xB3B9FF,0x7E99FB,0x564EDF,0x3424B7],at(0.16,0.36),at(0.63,0.90))
            sheet(wave(0.47,0.29,0.88,0.56),[0x676EEB,0x5255E1,0x3630B0],at(0.18,0.27),at(0.94,0.95))
            sheet(wave(0.70,0.47,0.83,0.88),[0x7670FC,0x3F47D9,0x302DAB],at(0.16,0.58),at(0.49,1.04))
            context.fill(field,with:.radialGradient(Gradient(colors:[Color(rgb:0x82C8FF).opacity(0.6),.clear]),center:at(-0.04,0.97+shift),startRadius:0,endRadius:w*0.52))
        }
    }
}
@main @MainActor enum Render {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let live = Provider.allCases.map { p -> Monitor in
            let m = Monitor()
            let reading = Clients.load(p)
            guard !reading.windows.isEmpty else { fatalError("查询失败 \(p)") }
            print(p.rawValue, reading.plan ?? "—",reading.windows.count)
            m.accounts[p] = [0]
            m.selected = p
            m.accept(.init(p),reading)
            return m
        }
        let example = Monitor()
        example.accounts[.codex] = [0,1,2]
        for (idx,item) in ["Pro Lite","Plus","Pro"].enumerated() {
            let data = Window(minutes:Window.week, used:[77,32,9][idx],reset:Date().addingTimeInterval([122,58,148][idx]*3600))!
            example.accept(.init(.codex,idx), Reading(plan:item,windows:[data]))
        }
        let settings = Monitor(defaults: UserDefaults(suiteName:"QuotaBar.Preview." + UUID().uuidString)!)
        for m in live {
            settings.accept(.init(m.selected),m.readings[.init(m.selected)]!)
        }
        settings.showingSettings = true
        if let window = settings.readings[.init(.claude)]?.windows.first(where:{ $0.minutes == Window.week }) {
            settings.togglePin(.init(window),for:.init(.claude))
        }
        settings.preferences.showNames = true
        settings.preferences.showLabel = false
        settings.preferences.showTimer = true
        if CommandLine.arguments.count > 2 {
            let dir = URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
            for m in live {
                let url = dir.appending(path:m.selected.resetSlug + ".json")
                let snapshot = try! ResetFeed.decode(Data(contentsOf:url))
                print(m.selected.rawValue,"events",snapshot.events.count)
                m.resets[m.selected] = ResetCache(feed:snapshot)
                settings.resets[m.selected] = ResetCache(feed:snapshot)
            }
        }
        let installed = Monitor(defaults:UserDefaults(suiteName:"local.kaede.QuotaBar")!)
        installed.showingSettings = true
        installed.accounts = [:]
        for m in live {
            installed.accept(.init(m.selected),m.readings[.init(m.selected)]!)
            if let state = installed.resets[m.selected] {
                m.resets[m.selected] = state
            }
        }
        let dest = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        Task { @MainActor in
            do {
                try await capture([settings],themes:[.light,.dark],name:"Menu-Settings",to:dest)
                try await capture([live[0],installed],themes:[.light],name:"Reset-Preview",to:dest)
                try await capture([live[0],installed],themes:[.dark],name:"Reset-Preview-Dark",to:dest)
                try await capture(live, themes:[.light],name:"Live",to:dest)
                try await capture(live, themes:[.dark],name:"Live-Dark",to:dest)
                try await capture([example],themes:[.light,.dark],name:"Mixed-Plans",to:dest)
            } catch { print(error); exit(1) }
            exit(0)
        }
        app.run()
    }

    static func capture(_ models:[Monitor], themes:[ColorScheme],name:String,to dir:URL) async throws {
        let width = (PanelView.width+36)*CGFloat(models.count*themes.count)
        let height = models.map { PanelView(model:$0).height }.max()!+48
        let box = NSRect(x:0,y:0,width:width,height:height)
        let win = NSWindow(contentRect:box,styleMask:.borderless,backing:.buffered,defer:false)
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named:.aqua)
        let scene = HStack(alignment:.center,spacing:0) {
            ForEach(themes,id:\.self) { theme in
                ForEach(models.indices,id:\.self) { i in
                    PanelView(model:models[i])
                        .environment(\.colorScheme,theme)
                        .padding(.horizontal,18)
                }
            }
        }.frame(width:width,height:height).background(Wallpaper()).clipped()
        let view = NSHostingView(rootView:scene)
        win.contentView = view
        win.center()
        win.orderBack(nil)
        defer { win.orderOut(nil) }
        view.layoutSubtreeIfNeeded()
        win.displayIfNeeded()
        try await Task.sleep(for:.milliseconds(650))
        let list = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:false)
        guard let own = list.windows.first(where:{$0.windowID==CGWindowID(win.windowNumber)}) else { throw ReadIssue.unavailable }
        let scope = SCContentFilter(desktopIndependentWindow:own)
        let cfg = SCStreamConfiguration()
        cfg.width = Int(width)*2
        cfg.height = Int(height)*2
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        let capture = try await SCScreenshotManager.captureImage(contentFilter:scope,configuration:cfg)
        let image = NSBitmapImageRep(cgImage:capture)
        try image.representation(using:.png,properties:[:])!.write(to:dir.appending(path:name+".png"))
    }
}
