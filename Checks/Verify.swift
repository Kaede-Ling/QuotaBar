import Foundation
import SwiftUI

@main @MainActor enum Verify {
    static var checks = 0
    static func check(_ condition: Bool, _ reason: String) {
        guard condition else { fatalError(reason) }
        checks += 1
    }

    static func checkSymbols() {
        for provider in Provider.allCases {
            for tint: NSColor? in [nil,.black] {
                let image = provider.symbol(monochrome:tint)
                let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:40,pixelsHigh:40,
                    bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                    colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
                image.draw(in:NSRect(x:0,y:0,width:40,height:40))
                NSGraphicsContext.restoreGraphicsState()
                var bounds = NSRect.null
                for y in 0..<40 {
                    for x in 0..<40 where (bitmap.colorAt(x:x,y:y)?.alphaComponent ?? 0) >= 0.25 {
                        bounds = bounds.union(NSRect(x:x,y:y,width:1,height:1))
                    }
                }
                check((35...37).contains(bounds.width) && (32...37).contains(bounds.height),
                      "\(provider) visible artwork size")
                check(abs(bounds.midX-20) <= 0.5 && abs(bounds.midY-20) <= 0.5,
                      "\(provider) centered artwork")
            }
        }
    }

    static func main() throws {
        checkSymbols()
        let now = try Date("2026-12-19T11:45:00Z", strategy:.iso8601)
        let end = now.addingTimeInterval(302400)
        let week: Object = ["usedPercent":77,"windowDurationMins":10080,"resetsAt":end.timeIntervalSince1970]
        let session: Object = ["usedPercent":32,"windowDurationMins":300]
        let raw: Object = ["primary":week,"secondary":NSNull(),"planType":"prolite"]
        let first = Parse.codex(account:["email":"one@example.invalid"],limits:["rateLimits":raw,"rateLimitsByLimitId":["codex":raw]])
        check(first.plan=="Pro Lite","plan naming")
        check(first.windows.count == 1 && first.summary?.period == "每周","weekly primary and no duplicates")
        check(first.summary?.value(.used) == "77%","left to right value")
        check(first.summary?.value(.remaining) == "23%" && first.summary?.percent(.remaining) == 23,"remaining percentage and bar")
        check(Window(minutes:60,used:0)?.value(.remaining) == "100%" && Window(minutes:60,used:100)?.value(.remaining) == "0%","remaining limits")
        check(Window(minutes:60,used:0.12)?.value(.remaining) == ">99%" && Window(minutes:60,used:99.6)?.value(.remaining) == "<1%","remaining near limits")
        check(Window(minutes:60,used:34.5)?.value(.remaining) == "65%","rounded values add to one hundred")
        let cycle = Window(minutes:300,used:77,reset:now.addingTimeInterval(5*3600))!
        let times = [0,75,150,225].map { now.addingTimeInterval(Double($0 * 60)) }
        check(times.map { cycle.timeFraction(.used,at:$0) } == [0,0.25,0.5,0.75],"elapsed marker moves right")
        check(times.map { cycle.timeFraction(.remaining,at:$0) } == [1,0.75,0.5,0.25],"remaining marker moves left")
        for mode in QuotaMode.allCases {
            check(first.summary?.timeFraction(mode,at:now) == 0.5,"weekly midpoint")
            check(first.summary?.timeFraction(mode,at:end) == nil && first.summary?.countdown(at:end) == "等待更新","crossing reset")
            check(cycle.timeFraction(mode,at:now.addingTimeInterval(-1)) == nil,"outside known cycle")
        }
        check(first.summary?.countdown(at:now) == "3 天 12 小时后重置","calendar units")
        let data: Object = ["primary":session,"secondary":week]
        let both = Parse.codex(account:["planType":"plus","email":"two@example.invalid"],limits:["rateLimits":data])
        check(both.plan == "Plus" && both.windows.map(\.minutes) == [300,10080],"plus with two periods")
        check(both.summary?.used == 77,"weekly menu priority")
        check(QuotaMode.allCases.allSatisfy { both.windows[0].timeFraction($0,at:now) == nil } && both.windows[0].countdown(at:now) == nil,"no reset")
        let more = Parse.codex(account:["planType":"plus"],limits:["rateLimits":raw,
            "rateLimitsByLimitId":["codex":data, "spark":["limitName":"Spark","primary":["usedPercent":55,"windowDurationMins":90]]]])
        check(more.windows.map(\.group) == ["","","Spark"],"provider-specific groups")
        check(more.windows.last?.period == "90 分钟","nonstandard period")
        let fresh = Parse.codex(account:["planType":"Business X"],limits:["rateLimits":["primary":["usedPercent":0,"resetsAt":end.timeIntervalSince1970]]])
        check(fresh.plan == "Business X" && QuotaMode.allCases.allSatisfy { fresh.windows.first?.timeFraction($0,at:now) == nil },"new plan and unspecified period")
        check(fresh.windows.first?.countdown(at:now) != nil, "known reset independent of duration")
        check(Parse.codex(account:[:],limits:[:]).issue == .badData,"empty data must not mean zero")
        check(planName("unknown") == nil && planName("pro_lite") == "Pro Lite","optional plan")
        check(planName("max") == "Max" && planName("ultra") == "Ultra","Claude naming")
        check(Window(minutes:60,used:101) == nil && Window(minutes:60,used:-1) == nil, "out of range")
        check(Window(minutes:60,used:0.12)?.value(.used) == "<1%" && Window(minutes:60,used:99.6)?.value(.used) == ">99%","near limits")
        let status = """
        Current session: 0% used
        Current week (all models): 99% used · resets Dec 19 at 9am (America/Chicago)
        Current week (Sonnet only): 51% used
          94%  Some unrelated statistic
        """
        let c = Parse.claude(auth:["subscriptionType":"max"],usage:status,now:now)
        check(c.windows.count == 3 && c.plan == "Max","Claude variants")
        check(c.windows.last?.group == "Sonnet only", "specific cap")
        check(c.windows[0].reset == nil && c.windows[1].reset?.timeIntervalSince(now) == 11700,"English month in Chinese locale")
        check(c.windows[1].countdown(at:now) == "3 小时 15 分钟后重置","Claude time zone")
        let dec = try Date("2026-12-31T23:55:00Z",strategy:.iso8601)
        check(Parse.claudeReset("Jan 1 at 12:05am (UTC)",now:dec,minutes:10080)?.timeIntervalSince(dec) == 600,"year boundary")
        check(Parse.claudeReset("12:15am (UTC)",now:dec,minutes:300)?.timeIntervalSince(dec) == 1200,"midnight")
        check(Parse.claudeReset("9am (UTC)",now:dec,minutes:300) == nil,"no fake countdown")
        let ag = try Parse.antigravity(Data(#"{"plan_tier":"Google AI Pro","quota":{"gemini-weekly":{"remaining_fraction":0.5,"reset_time":"2026-12-20T07:00:00Z"},"3p-5h":{"remaining_fraction":1},"other-daily":{"remaining_amount":16},"gemini-5h":{"remaining_fraction":0.75,"reset_time":"2026-12-19T14:44:20.031Z"},"hidden":{"disabled":true,"remaining_fraction":1}}}"#.utf8))
        check(ag.plan == "Google AI Pro" && ag.windows.count == 4,"Antigravity groups")
        check(ag.windows[0].value(.used) == "25%" && ag.windows[1].value(.used) == "50%", "remaining to used")
        check(ag.windows[0].reset != nil && ag.windows[1].reset != nil,"ISO time variants")
        check(ag.windows[2].group == "Claude / GPT" && ag.windows[2].reset == nil,"no invented timestamp")
        check(ag.windows[3].value(.used) == "16 次" && ag.windows[3].used == nil,"counts without denominators")
        check(ag.windows[3].value(.remaining) == "16 次" && ag.windows[3].percent(.remaining) == nil,"counts stay available")
        let free = try Parse.antigravity(Data(#"{"quota":{"gemini-weekly":{"remaining_fraction":0.1}}}"#.utf8))
        check(free.plan == nil && free.windows.count == 1,"avoid guessing a plan")
        let m = Monitor()
        m.accounts[.codex] = [0,1,2]
        m.accept(.init(.codex),first)
        m.accept(.init(.codex,1),both)
        m.accept(.init(.codex,2),fresh)
        check(m.slots.map { m.readings[$0]?.plan } == ["Pro Lite","Plus","Business X"], "mixed accounts")
        m.accept(.init(.codex,2),first)
        check(m.duplicate(.init(.codex,2)) && m.visibleWindows(.init(.codex,2)).isEmpty, "duplicate account")
        m.accept(.init(.codex),both)
        check(m.readings[.init(.codex)]?.plan == "Plus" && m.visibleWindows(.init(.codex)).count == 2, "plan change")
        m.accept(.init(.codex),.failed(.signedOut))
        check(m.readings[.init(.codex)]?.plan == nil && m.visibleWindows(.init(.codex)).isEmpty, "no stale identity")
        let profilesDomain = "QuotaBar.Test." + UUID().uuidString
        let settings = UserDefaults(suiteName:profilesDomain)!
        defer { settings.removePersistentDomain(forName:profilesDomain) }
        check(Clients.configured(.codex,settings).isEmpty && Clients.configured(.claude,settings) == [0], "unfinished logins omitted")
        settings.setPersistentDomain(["connectedAccounts":[1,3,1,2,4,0,-1,Int.max],"connectedAccounts.claude":[1,2,4],
                                    "connectedAccounts.agy":[1,2,3,4,5]],forName:profilesDomain)
        check(Clients.configured(.codex,settings) == [1,2,3,4], "all valid Codex accounts")
        check(Clients.configured(.claude,settings) == [0,1,2,4] && Clients.configured(.agy,settings).count == 6, "independent profiles")
        check(Set(Provider.allCases.compactMap { Clients.home($0,1) }).count == 3,"separate service directories")
        check(Provider.allCases.allSatisfy { Clients.home($0,0) == nil && Clients.home($0,1) != Clients.home($0,4) },"isolated extra accounts")
        let profiles = Monitor(defaults:settings)
        check(profiles.services == [.codex] && profiles.slots.first?.index == 1 && profiles.addIndex == 5, "first managed login is primary")
        profiles.accept(.init(.codex,1),both)
        profiles.accept(.init(.codex,2),first)
        let rings = MenuArtwork.layout(profiles.entries,profiles.preferences,at:now)
        check(rings.width == 114 && rings.parts.count == 5, "one numbered ring per account")
        if case let .account(n,values,_) = rings.parts[1].0 {
            check(n == 1 && values == [68,23], "remaining session and weekly arcs")
        } else { fatalError("missing numbered ring") }
        profiles.currentCodexIdentity = first.identity
        let emphasized = MenuArtwork.layout(profiles.entries,profiles.preferences,at:now)
        let activeNumbers = emphasized.parts.compactMap { part,_ -> Int? in
            if case let .account(n,_,true) = part { return n }
            return nil
        }
        check(activeNumbers == [2],"current login tracked independently of primary")
        for side in MenuPreferences.Side.allCases {
            check(side.clockwise(upper:true) != side.clockwise(upper:false),"arcs deplete on the same side")
        }
        var colors = MenuPreferences.Rings()
        let red = colors.color(remaining:0), green = colors.color(remaining:100)
        check(red.redComponent > 0.95 && green.greenComponent > 0.75 && green.redComponent < 0.1,"gradient endpoints")
        colors.palette = .bands
        colors.side = .left
        colors.medium = .purple
        check(colors.color(remaining:24.99) == .systemRed && colors.color(remaining:25) == .systemPurple &&
              colors.color(remaining:60) == .systemGreen,"custom bands and boundaries")
        profiles.preferences.rings = colors
        check(Monitor(defaults:settings).preferences.rings == colors,"color and direction persistence")
        profiles.makePrimary(.init(.codex,4))
        let reordered = Monitor(defaults:settings)
        check(reordered.indices(.codex) == [4,1,2,3] && reordered.addIndex == 5, "primary order survives restart and protects existing profiles")
        check(reordered.accountTitle(.init(.codex,4)) == "主账号" && reordered.accountTitle(.init(.codex,1)) == "账号 2", "renumber after promotion")
        profiles.hiddenServices.remove(.claude)
        check(Monitor(defaults:settings).services == [.codex,.claude], "service settings persist")
        profiles.selected = .claude
        profiles.hiddenServices.insert(.claude)
        check(profiles.selected == .codex && profiles.menuRows.allSatisfy { $0.slot.provider == .codex }, "hide selected service")
        profiles.hiddenServices = []
        profiles.selected = .claude
        check(profiles.addIndex == 3,"reuse unused directory")
        let address = "work@example.invalid"
        let auth = Parse.claude(auth:["email":address,"orgId":"one"],usage:status,now:now)
        let agEmail = Parse.antigravityEmail("Signed in as work@example.invalid (Google OAuth).")
        check(auth.email == address && agEmail == address && Parse.antigravityEmail("Signed out") == nil,"login identities")
        check(auth.identity != Parse.claude(auth:["email":address,"orgId":"two"],usage:status,now:now).identity,"Claude organizations")
        check(ag.identifying(.agy,email:address).identity != c.identifying(.claude,email:address).identity,"distinct identities by service")
        for service in Provider.allCases {
            profiles.selected = service
            profiles.accounts[service] = Array(0...9)
            for slot in profiles.slots {
                let sample = service == .agy ? ag : both
                profiles.accept(slot,sample.identifying(service,email:"test\(slot.index)@example.invalid"))
            }
            check(profiles.slots.last?.title == "账号 10" && profiles.addIndex == 10,"add accounts beyond ten for \(service)")
            check(PanelView(model:profiles).height == 614,"long lists scroll for \(service)")
            let last = Monitor.Slot(service,9)
            check(profiles.menuRows.contains { $0.slot == last && $0.title.contains("账号 10") },"menu distinguishes \(service) accounts")
            profiles.accept(last,profiles.readings[Monitor.Slot(service)]!)
            check(profiles.duplicate(last) && profiles.visibleWindows(last).isEmpty,"duplicate in \(service)")
            profiles.accept(last,.failed(.signedOut))
            check(!profiles.duplicate(last),"signed out clears duplicate in \(service)")
        }
        let menuDomain = "QuotaBar.MenuCheck." + UUID().uuidString
        let isolated = UserDefaults(suiteName:menuDomain)!
        defer { isolated.removePersistentDomain(forName:menuDomain) }
        let main = Monitor.Slot(.codex), other = Monitor.Slot(.codex,1)
        let names = Monitor(defaults:isolated)
        names.hiddenServices = []
        names.preferences.style = .both
        names.accounts[.codex] = [0,1]
        names.accept(main,first)
        names.accept(other,both)
        check(first.email == "one@example.invalid" && both.email == "two@example.invalid","account emails stay distinct")
        names.rename(main,to:"  个人  ")
        names.rename(other,to:"工作")
        check(names.nickname(main) == "个人" && names.nickname(other) == "工作","different account names")
        check(names.menuRows.first?.title == "Codex · 个人" && names.entries[1].source == "Codex 工作","names in settings and status bar")
        check(names.menuDetails(names.entries).joined().contains("工作") && !names.menuDetails(names.entries).joined().contains("@"),"email stays out of menu tooltips")
        let storedNames = isolated.dictionary(forKey:"accountNicknames") ?? [:]
        check(storedNames.count == 2 && !storedNames.keys.contains(where: { $0.contains("@") }),"preferences do not store email keys")
        let relaunched = Monitor(defaults:isolated)
        relaunched.accept(other,first)
        check(relaunched.nickname(other) == "个人","nickname follows account across slots and launches")
        relaunched.editingAccount = other
        relaunched.accept(other,both)
        check(relaunched.editingAccount == nil && relaunched.nickname(other) == "工作","switching accounts cancels pending edits")
        relaunched.accept(other,Parse.codex(account:["email":"two@example.invalid","workspaceName":"Studio"],limits:[:]))
        check(relaunched.nickname(other) == nil,"different workspaces do not share a nickname")
        relaunched.accept(other,Parse.codex(account:["email":" TWO@example.invalid "],limits:[:]))
        check(relaunched.nickname(other) == "工作","missing limits preserve the verified account")
        relaunched.accept(other,.failed(.signedOut))
        check(relaunched.nickname(other) == nil && relaunched.readings[other]?.email == nil,"logout clears the visible identity")
        names.rename(main,to:"  ")
        names.rename(other,to:"")
        check(names.nickname(main) == nil && names.nickname(other) == nil,"clear name to restore defaults")
        for provider in [Provider.claude,.agy] {
            let slot = Monitor.Slot(provider,3)
            names.accounts[provider] = [0,3]
            names.accept(slot,c.identifying(provider,email:address))
            names.rename(slot,to:provider.tool)
            names.togglePin(.init(c.windows[0]),for:slot)
            check(names.entries.last?.source.contains(provider.tool) == true,"nickname in \(provider) menu")
        }
        let restored = Monitor(defaults:isolated)
        for provider in [Provider.claude,.agy] {
            let slot = Monitor.Slot(provider,3)
            restored.accept(slot,c.identifying(provider,email:address))
            check(restored.nickname(slot) == provider.tool,"persist names independently across providers")
        }
        let saved = Data(#"{"style":"number","showUsed":false,"showNames":false,"forecast":true,"showTimer":false,"selected":{"claude.0":[]}}"#.utf8)
        isolated.removeObject(forKey:"numberedMenuPreferences")
        isolated.set(saved,forKey:"menuPreferences")
        let migrated = MenuPreferences.load(isolated)
        check(migrated == MenuPreferences(forecast:true,selected:["claude.0":[]]),"keep preferences from before quota mode")
        MenuPreferences().save(isolated)
        let bar = Monitor(defaults:isolated)
        bar.preferences = .init(style:.both,mode:.used)
        bar.accounts[.codex] = [0,1,2]
        bar.accept(.init(.codex),first)
        bar.accept(.init(.codex,1),both)
        bar.accept(.init(.codex,2),fresh)
        bar.accept(.init(.claude),c)
        bar.accept(.init(.agy),ag)
        check(bar.entries.map { $0.window?.used } == [77,77,0], "original menu defaults")
        check(bar.menuRows.count == 7, "per account, provider and quota group")
        let pinWeek = MenuPreferences.Pin(first.summary!)
        let pinSession = MenuPreferences.Pin(both.windows[0])
        bar.togglePin(pinWeek,for:.init(.codex,1))
        bar.togglePin(pinSession,for:.init(.codex,1))
        bar.togglePin(pinSession,for:.init(.claude))
        bar.togglePin(.init(ag.windows[1]),for:.init(.agy))
        check(bar.entries.map { $0.window?.used } == [77,32,0,0,50], "cross-provider selection")
        var mixed = bar.preferences
        mixed.style = .numbered
        let services = MenuArtwork.layout(bar.entries,mixed,at:now)
        let tags = services.parts.compactMap { part,_ -> Provider? in
            if case let .provider(provider) = part { return provider }
            return nil
        }
        check(tags == [.codex,.claude,.agy],"mixed numbered rings distinguish providers")
        bar.selected = .agy
        check(bar.entries.first?.period == "每周", "dashboard does not affect pins")
        bar.accept(.init(.claude),.failed(.timeout))
        check(bar.entries[3].window == nil, "unavailable entry does not report 0%")
        bar.accept(.init(.claude),c)
        check(bar.entries[3].window?.minutes == 300, "pin survives query interruption")
        bar.accept(.init(.codex,1),.init(plan:"Plus",windows:[first.summary!]))
        check(bar.entries[1].window == nil, "do not relabel a weekly quota as five hours")
        check(bar.choices(for:.init(.codex,1)).contains(pinSession),"allow removal of unavailable pin")
        bar.accept(.init(.codex,1),both)
        bar.preferences.showNames = true
        bar.preferences.showTimer = true
        bar.preferences.showLabel = false
        bar.preferences.style = .ring
        check(Monitor(defaults:isolated).preferences == bar.preferences, "preferences survive restart")
        check(bar.entries[0].timer(at:now) == "3d12h" && bar.entries[1].timer(at:now) == nil, "reset and unknown reset")
        let entries = bar.entries
        check(entries[0].detail(at:now,mode:.used).contains("主账号") && entries.last!.detail(at:now,mode:.used).contains("Gemini"),"full menu tooltip")
        let num = MenuArtwork.image([entries[1]],.init(style:.number),at:now)
        let ring = MenuArtwork.image([entries[1]],.init(style:.ring),at:now)
        let combined = MenuArtwork.image([entries[1]],.init(style:.both),at:now)
        check(ring.size.width < num.size.width && num.size.width < combined.size.width, "three menu styles")
        check(MenuArtwork.image([],bar.preferences,at:now).size.width > 0,"empty selection retains control")
        check(MenuArtwork.image(entries+entries,bar.preferences,at:now).size.width <= 322,"overflow stays bounded")
        check(MenuArtwork.image([entries[0]],.init(style:.both,showLabel:false),at:now).size.width < combined.size.width, "optional used label")
        let duo = Monitor(defaults:isolated)
        duo.accounts[.codex] = [0]
        duo.accept(.init(.codex),first)
        duo.accept(.init(.claude),c)
        duo.preferences = MenuPreferences(style:.both,showNames:true,showTimer:true)
        duo.togglePin(pinWeek,for:.init(.claude))
        let pair = MenuArtwork.image(duo.entries,duo.preferences,at:now)
        let lead = MenuArtwork.image([duo.entries[0]],duo.preferences,at:now)
        check(pair.size.width > lead.size.width + 90 && pair.size.width <= 322,"keep both named weekly readings with timers")
        check(duo.entries.last?.timer(at:now) == "3h15m", "compact short reset")
        func labels(_ layout:MenuArtwork.Layout) -> [String] {
            layout.parts.compactMap { part,_ in
                if case let .text(text,false,_,_) = part { return text }
                return nil
            }
        }
        let forecast = MenuForecast(text:"Codex 重置预计 12:00 起",brief:"预告 12:00")
        duo.preferences = .init(style:.both,mode:.used)
        check(labels(MenuArtwork.layout(duo.entries,duo.preferences,at:now)) == ["已用"],"single reading keeps minimal label")
        duo.preferences.mode = .remaining
        let left = MenuArtwork.layout(duo.entries,duo.preferences,at:now)
        check(labels(left) == ["剩余"] && left.parts.contains { if case .ring(23) = $0.0 { return true }; return false } &&
              left.parts.contains { if case .text("23%",true,_,_) = $0.0 { return true }; return false },"remaining label, ring and number agree")
        check(duo.menuDetails(duo.entries).first?.contains("剩余 23%") == true && Monitor(defaults:isolated).preferences.mode == .remaining,"menu tooltip and saved quota mode")
        duo.preferences.mode = .used
        check(labels(MenuArtwork.layout(duo.entries,.init(style:.both,showNames:true),at:now)).contains("Codex·周"),"optional single label")
        duo.togglePin(pinSession,for:.init(.claude))
        duo.togglePin(pinWeek,for:.init(.claude))
        for style in MenuPreferences.Style.allCases where style != .numbered {
            let layout = MenuArtwork.layout(duo.entries,.init(style:style),at:now,forecast:forecast)
            check(layout.width <= 322 && layout.visibleCount == 3,"keep three labeled readings with forecast in \(style)")
            check(labels(layout).suffix(3) == ["Codex 周","Claude 5h","周"],"distinguish sources and both Claude periods in \(style)")
        }
        duo.accept(.init(.claude),.failed(.timeout))
        check(duo.menuDetails(duo.entries).last?.contains("未读到额度") == true && duo.entries.last?.window == nil,"missing usage never implies remaining quota")
        check(labels(MenuArtwork.layout(duo.entries,duo.preferences,at:now,forecast:forecast)).contains("Claude 5h"),"missing readings retain their labels")
        duo.preferences = .init(style:.both,mode:.used)
        duo.accounts[.codex] = [0,1,2]
        for i in 0...2 { duo.accept(.init(.codex,i),Reading(plan:"Pro",windows:[Window(minutes:Window.week,used:Double(73+i))!])) }
        let accounts = MenuArtwork.layout(duo.entries,duo.preferences,at:now,forecast:forecast)
        check(labels(accounts).suffix(3) == ["Codex 周 #1","#2","#3"] && accounts.width <= 322,"three Codex accounts retain distinct numbers")
        bar.preferences = .init()
        check(MenuPreferences.load(isolated) == MenuPreferences() && bar.entries.count == 4, "restore defaults")
        bar.accept(.init(.codex,1),first)
        check(bar.entries.count == 2,"duplicate excluded")
        try checkResets()
        print("\(checks) checks passed")
    }
}
