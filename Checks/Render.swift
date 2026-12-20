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
        // Never access installed profiles or include personal data in published previews.
        var domains = [String]()
        let now = Calendar.current.date(from:DateComponents(year:2026,month:12,day:20,hour:3,minute:10))!
        func preview(_ service:Provider = .codex, guide:Bool = false, onboard:Bool = false) -> Monitor {
            let domain = "QuotaBar.Preview." + UUID().uuidString
            domains.append(domain)
            let prefs = UserDefaults(suiteName:domain)!
            prefs.set(!onboard,forKey:"guideCompleted")
            prefs.set(!guide,forKey:"timeHintSeen")
            let m = Monitor(defaults:prefs)
            if !onboard { m.preferences.mode = .remaining }
            m.selected = service
            return m
        }
        func quota(_ mins:Int,_ remaining:Double,_ reset:Int,group:String = "") -> Window {
            Window(group,minutes:mins,used:100-remaining,reset:now.addingTimeInterval(Double(reset)*60))!
        }
        func add(_ m:Monitor,_ provider:Provider,_ name:String,_ plan:String,_ windows:[Window]) {
            let n = m.indices(provider).count+1
            let slot = Monitor.Slot(provider,n)
            m.accounts[provider,default:[]].append(n)
            m.accept(slot,Reading(plan:plan,windows:windows).identifying(provider,email:"user\(n)@example.invalid"))
            m.rename(slot,to:name)
            m.updated[slot] = now
            m.now = now
        }
        let weekly = preview()
        for (i,name) in ["个人","工作","备用"].enumerated() {
            add(weekly,.codex,name,"Pro Lite",[quota(Window.week,[82,100,99][i],[9884,9909,9571][i])])
        }
        let guide = preview(guide:true), regular = preview(), settings = preview()
        for m in [guide,regular,settings] {
            add(m,.codex,"个人","Plus",[quota(300,18,93),quota(Window.week,83,6947)])
            add(m,.codex,"工作","Plus",[quota(300,100,298),quota(Window.week,96,9768)])
        }
        regular.accept(.current(.codex),regular.readings[.init(.codex,2)]!)
        regular.now = now
        let claude = preview(.claude), agy = preview(.agy)
        for m in [claude,settings] {
            add(m,.claude,"工作","Max",[quota(300,60,148),quota(Window.week,94,8789)])
        }
        for m in [agy,settings] {
            add(m,.agy,"个人","Google AI Pro",[
                quota(300,92,245,group:"Gemini"),quota(Window.week,82,8213,group:"Gemini"),
                quota(300,46,133,group:"Claude / GPT"),quota(Window.week,68,5657,group:"Claude / GPT")])
        }
        settings.showingSettings = true
        let welcome = preview(onboard:true), display = preview(onboard:true)
        let dashboard = preview(guide:true,onboard:true)
        for m in [welcome,display,dashboard] {
            m.accept(.current(.codex),Reading(plan:"Plus",windows:[quota(Window.week,82,9884)]).identifying(.codex,email:"demo@example.invalid"))
            m.accept(.current(.claude),Reading(plan:"Max",windows:[quota(300,60,148),quota(Window.week,79,8789)]).identifying(.claude,email:"demo@example.invalid"))
            m.accept(.current(.agy),.failed(.signedOut))
            m.now = now
            if m !== welcome { m.chooseService(.claude) }
        }
        dashboard.finishGuide()
        let fresh = preview(.claude), paused = preview(.claude)
        fresh.accept(.current(.claude),.failed(.signedOut))
        add(paused,.claude,"工作","Max",[quota(300,60,154)])
        paused.accept(.init(.claude),.failed(.signedOut))
        let migrated = preview()
        for (i,name) in ["个人","工作"].enumerated() {
            add(migrated,.codex,name,"Pro Lite",[quota(Window.week,[82,100][i],[9884,9909][i])])
        }
        migrated.preferences = .init(style:.both,mode:.remaining,selected:["codex.1":[],"codex.2":[]])
        let beginning = preview(guide:true), ending = preview(guide:true)
        for m in [beginning,ending] {
            add(m,.codex,"个人","Pro Lite",[quota(Window.week,99,10079)])
        }
        beginning.preferences.mode = .used
        let missing = preview(.agy)
        missing.missingTool.insert(.agy)
        let dest = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        Task { @MainActor in
            do {
                try await capture([guide,regular],themes:[.light],name:"Guide",to:dest)
                try await capture([regular,weekly],themes:[.light],name:"Accounts",to:dest)
                try await capture([regular],themes:[.light],name:"Menu",to:dest)
                try await capture([welcome,display,dashboard],themes:[.light],name:"Onboarding",to:dest)
                try await capture([welcome,display,dashboard],themes:[.dark],name:"Onboarding-Dark",to:dest)
                welcome.chooseService(.agy)
                try await capture([welcome,fresh],themes:[.light],name:"Add",to:dest)
                try await capture([migrated],themes:[.light],name:"Upgrade",to:dest)
                try await capture([beginning,ending],themes:[.light],name:"Edges",to:dest)
                try await capture([paused,missing],themes:[.light],name:"Login",to:dest)
                try await capture([claude,agy],themes:[.dark],name:"Services",to:dest)
                try await capture([settings],themes:[.light,.dark],name:"Menu-Settings",to:dest)
                guide.preferences.mode = .used
                try await capture([guide],themes:[.dark],name:"Used",to:dest)
                if CommandLine.arguments.count > 2 {
                    let dir = URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
                    for m in [regular,claude,agy] {
                        let url = dir.appending(path:m.selected.resetSlug + ".json")
                        let snapshot = try ResetFeed.decode(Data(contentsOf:url))
                        m.now = Date()
                        m.resets[m.selected] = ResetCache(feed:snapshot)
                    }
                    try await capture([regular,claude,agy],themes:[.light],name:"Reset-Preview",to:dest)
                }
            } catch { print(error); exit(1) }
            for domain in domains { UserDefaults.standard.removePersistentDomain(forName:domain) }
            exit(0)
        }
        app.run()
    }

    static func column(_ m:Monitor,theme:ColorScheme) -> some View {
        let layout = MenuArtwork.layout(m.entries,m.preferences,at:m.now,forecast:m.menuForecast)
        let raised = m.guide != nil || m.showingSettings ? nil : m.selected
        let image = layout.image(whiteIcons:true,lifted:raised)
        let room = (PanelView.width-layout.width)/2
        var offset:CGFloat = 0
        if let raised, let center = layout.iconCenter(raised) {
            offset = min(room,max(-room,PanelView.tabCenter(raised)-room-center))
        }
        return VStack(spacing:8) {
            Image(nsImage:image).renderingMode(image.isTemplate ? .template : .original).foregroundStyle(.white)
                .offset(x:offset).frame(maxWidth:.infinity).frame(height:28).background(Color.black.opacity(0.14))
            PanelView(model:m)
                .environment(\.colorScheme,theme)
                .shadow(color:.black.opacity(0.18),radius:9,y:3)
            Spacer(minLength:0)
        }
    }

    static func capture(_ models:[Monitor], themes:[ColorScheme],name:String,to dir:URL) async throws {
        let width = (PanelView.width+36)*CGFloat(models.count*themes.count)
        let height = models.map { PanelView(model:$0).height }.max()!+56
        let box = NSRect(x:0,y:0,width:width,height:height)
        let win = NSWindow(contentRect:box,styleMask:.borderless,backing:.buffered,defer:false)
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named:.aqua)
        let scene = HStack(alignment:.top,spacing:0) {
            ForEach(themes,id:\.self) { theme in
                ForEach(models.indices,id:\.self) { i in
                    column(models[i],theme:theme)
                }
            }
        }.frame(width:width,height:height).background(Wallpaper().overlay(Color(rgb:0x677fa0).opacity(0.73))).clipped()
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
