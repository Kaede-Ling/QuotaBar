import Foundation
import SwiftUI

@main @MainActor enum Verify {
    static var checks = 0
    static func check(_ condition: Bool, _ reason: String) {
        guard condition else { fatalError(reason) }
        checks += 1
    }

    static func checkCodexIcon() {
        // The outline has half-turn symmetry. Exclude the terminal prompt in the center.
        for dark in [false,true] {
            let icon = ServiceIcons.image(.codex,dark:dark)
            let pixels = NSBitmapImageRep(data:icon.tiffRepresentation!)!
            let n = pixels.pixelsWide, center = CGFloat(n-1)/2
            var area:CGFloat = 0, difference:CGFloat = 0
            for x in 0..<n {
                for y in 0..<n where hypot(CGFloat(x)-center,CGFloat(y)-center) > CGFloat(n)*0.26 {
                    let alpha = pixels.colorAt(x:x,y:y)!.alphaComponent
                    area += alpha
                    difference += abs(alpha - pixels.colorAt(x:n-1-x,y:n-1-y)!.alphaComponent)
                }
            }
            check(area > 0 && difference < area * 0.05,"centered Codex outline")
        }
    }

    static func main() async throws {
        checkCodexIcon()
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
        let profilesDomain = "QuotaBar.Test." + UUID().uuidString
        let settings = UserDefaults(suiteName:profilesDomain)!
        defer { settings.removePersistentDomain(forName:profilesDomain) }
        let empty = Monitor(defaults:settings)
        for service in Provider.allCases {
            empty.selected = service
            check(empty.slots.isEmpty && empty.addIndex == 1 && empty.busy.isEmpty && empty.entries.isEmpty,"no implicit profile for \(service)")
            check(Clients.load(service,index:0,profile:nil).issue == .signedOut && Clients.home(service,Int.max) == nil,"managed credentials cannot resolve to the default profile")
            check(Clients.home(service,1)?.lastPathComponent == "2","preserve existing directory")
        }
        check(empty.guide == .services && empty.showTimeHint,"first launch opens the service list")
        empty.chooseService(.claude)
        check(empty.guide == .display && empty.selected == .claude,"preview the chosen service")
        empty.previousStep()
        empty.preferences.mode = .remaining
        check(empty.guide == .services && Monitor(defaults:settings).guide == .services,"incomplete guide survives relaunch")
        empty.chooseService(.agy)
        empty.finishGuide()
        let afterGuide = Monitor(defaults:settings)
        check(afterGuide.guide == nil && afterGuide.preferences.mode == .remaining,"remember completion and quota mode")
        empty.login = .init(.agy)
        empty.finishLogin(.init(.agy),.failure(.missing),attempt:UUID())
        check(empty.missingTool == [.agy] && empty.slots.isEmpty,"no phantom account after missing tool")
        empty.login = .init(.agy)
        empty.finishLogin(.init(.agy),.failure(.signedOut),attempt:UUID())
        check(empty.slots.isEmpty && empty.timeLabel == "登录未完成","cancellation does not register account")
        empty.login = .init(.agy)
        empty.finishLogin(.init(.agy),.success(ag),attempt:UUID())
        check(empty.slots.isEmpty && empty.timeLabel == "无法确认账号身份","no anonymous logins")
        settings.setPersistentDomain(["connectedAccounts":[1,3,1,2,4,0,-1,Int.max],"connectedAccounts.claude":[1,2,4],
                                    "connectedAccounts.agy":[1,2,3,4,5]],forName:profilesDomain)
        check(Clients.configured(.codex,settings) == [1,2,3,4], "all valid Codex accounts")
        check(Clients.configured(.claude,settings) == [1,2,4] && Clients.configured(.agy,settings).count == 5, "independent profiles")
        check(Set(Provider.allCases.compactMap { Clients.home($0,1) }).count == 3,"separate service directories")
        check(Provider.allCases.allSatisfy { Clients.home($0,0) == nil && Clients.home($0,1) != Clients.home($0,4) },"isolated extra accounts")
        let profiles = Monitor(defaults:settings)
        check(profiles.guide == nil,"upgrading with managed profiles skips setup")
        profiles.preferences.selected["codex.1"] = [.init(first.summary!)]
        profiles.accept(.init(.codex),.failed(.signedOut))
        profiles.login = .init(.codex)
        profiles.finishLogin(.init(.codex),.success(first),attempt:UUID())
        check(profiles.pins(for:.init(.codex)).isEmpty,"unverified legacy profile does not transfer pinned usage")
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
            profiles.accounts[service] = Array(1...10)
            for slot in profiles.slots {
                let sample = service == .agy ? ag : both
                profiles.accept(slot,slot == .init(.codex) ? first : sample.identifying(service,email:"test\(slot.index)@example.invalid"))
            }
            check(profiles.slots.last?.title == "账号 10" && profiles.addIndex == 11,"add accounts beyond ten for \(service)")
            check(PanelView(model:profiles).height == 614,"long lists scroll for \(service)")
            let last = Monitor.Slot(service,10)
            check(profiles.menuRows.contains { $0.slot == last && $0.label.title == service.rawValue + " #10" },"menu distinguishes \(service) accounts")
            profiles.accounts[service]?.append(11)
            let duplicate = Monitor.Slot(service,11)
            profiles.accept(duplicate,profiles.readings[Monitor.Slot(service)]!)
            check(profiles.duplicate(duplicate) && profiles.visibleWindows(duplicate).isEmpty && profiles.visibleSlots.count == 10,"duplicate in \(service)")
            profiles.accept(duplicate,.failed(.signedOut))
            check(profiles.duplicate(duplicate),"expired copy of a verified account stays hidden in \(service)")
        }
        let menuDomain = "QuotaBar.MenuCheck." + UUID().uuidString
        let isolated = UserDefaults(suiteName:menuDomain)!
        defer { isolated.removePersistentDomain(forName:menuDomain) }
        let main = Monitor.Slot(.codex), other = Monitor.Slot(.codex,2)
        let names = Monitor(defaults:isolated)
        names.finishGuide()
        names.login = main
        names.selected = .agy
        names.finishLogin(main,.success(first),attempt:UUID())
        check(names.slots.isEmpty && names.indices(.codex) == [1],"callback respects the service that started login")
        names.selected = .codex
        names.login = other
        names.finishLogin(other,.success(first),attempt:UUID())
        check(names.indices(.codex) == [1] && names.timeLabel == "账号已添加","same account cannot be added twice")
        names.login = other
        names.finishLogin(other,.success(both),attempt:UUID())
        check(names.slots == [main,other] && names.slots.map { names.readings[$0]?.plan } == ["Pro Lite","Plus"],"separate logins")
        names.connect(1)
        check(names.login == nil,"healthy login cannot be overwritten")
        names.now = now
        let guideHeight = PanelView(model:names).height
        names.dismissTimeHint()
        check(guideHeight == PanelView(model:names).height + 49 && !Monitor(defaults:isolated).showTimeHint,"one hint per installation")
        names.togglePin(.init(both.windows[0]),for:other)
        check(first.email == "one@example.invalid" && both.email == "two@example.invalid","account emails stay distinct")
        names.rename(main,to:"  个人  ")
        names.rename(other,to:"工作")
        check(names.nickname(main) == "个人" && names.nickname(other) == "工作","different account names")
        check(names.menuRows.map(\.title) == ["Codex · 个人 #1","Codex · 工作 #2"] && names.entries[1].nickname == "工作","names in settings and status bar")
        check(names.menuDetails(names.entries).joined().contains("工作") && !names.menuDetails(names.entries).joined().contains("@"),"email stays out of menu tooltips")
        let storedNames = isolated.dictionary(forKey:"accountNicknames") ?? [:]
        check(storedNames.count == 2 && !storedNames.keys.contains(where: { $0.contains("@") }),"preferences do not store email keys")
        let relaunched = Monitor(defaults:isolated)
        check(relaunched.slots == [main,other] && relaunched.nickname(other) == "工作","restore accounts and nicknames before first refresh")
        relaunched.accept(other,both)
        relaunched.editingAccount = other
        relaunched.accept(other,.failed(.signedOut))
        check(relaunched.editingAccount == nil && relaunched.nickname(other) == "工作" && relaunched.readings[other]?.email == nil,"no stale email, retain nickname on expiry")
        let originalDirectory = Clients.profile(.codex,2,isolated)
        relaunched.login = other
        relaunched.finishLogin(other,.success(first),attempt:UUID())
        check(relaunched.timeLabel == "请登录原账号" && originalDirectory != nil && Clients.profile(.codex,2,isolated) == originalDirectory && relaunched.visibleWindows(other).isEmpty && relaunched.nickname(other) == "工作","wrong login never takes over")
        relaunched.accept(other,Parse.codex(account:["email":"two@example.invalid","workspaceName":"Studio"],limits:[:]))
        check(relaunched.readings[other]?.issue == .wrongAccount,"different workspace cannot take over")
        relaunched.accept(other,fresh)
        check(relaunched.visibleWindows(other).isEmpty,"do not attach anonymous readings to a bound profile")
        relaunched.accept(other,Parse.codex(account:["email":" TWO@example.invalid "],limits:[:]))
        check(relaunched.nickname(other) == "工作" && relaunched.readings[other]?.issue == .badData,"missing limits preserve the verified account")
        relaunched.login = other
        relaunched.finishLogin(other,.success(both),attempt:UUID())
        check(relaunched.pins(for:other) == [.init(first.summary!)] && relaunched.visibleWindows(other).count == 2,"relogin restores readings and keeps pins")
        relaunched.accept(other,Parse.codex(account:["email":"two@example.invalid","planType":"Pro"],limits:["rateLimits":data]))
        check(relaunched.readings[other]?.plan == "Pro","same account can upgrade")
        names.rename(main,to:"  ")
        names.rename(other,to:"")
        check(names.nickname(main) == nil && names.nickname(other) == nil,"clear name to restore defaults")
        for provider in [Provider.claude,.agy] {
            let slot = Monitor.Slot(provider,3)
            names.accounts[provider] = [3]
            isolated.set([3],forKey:provider.accountsKey)
            names.accept(slot,c.identifying(provider,email:address))
            names.rename(slot,to:provider.tool)
            names.togglePin(.init(c.windows[0]),for:slot)
            check(names.entries.last?.nickname == provider.tool,"nickname in \(provider) menu")
        }
        let restored = Monitor(defaults:isolated)
        for provider in [Provider.claude,.agy] {
            let slot = Monitor.Slot(provider,3)
            restored.accept(slot,c.identifying(provider,email:address))
            check(restored.nickname(slot) == provider.tool,"persist names independently across providers")
        }
        let saved = Data(#"{"style":"number","showUsed":false,"showNames":false,"forecast":true,"showTimer":false,"selected":{"claude.0":[]}}"#.utf8)
        isolated.set(saved,forKey:"menuPreferences")
        let migrated = MenuPreferences.load(isolated)
        check(migrated == MenuPreferences(style:.number,showLabel:false,forecast:true,selected:["claude.0":[]]),"keep preferences from before quota mode")
        let hidden = Monitor(defaults:isolated)
        hidden.preferences.selected = ["codex.0":[.init(first.summary!)],"codex.1":[],"codex.2":[]]
        hidden.accept(main,first)
        hidden.accept(other,both)
        check(hidden.entries.isEmpty && hidden.slots == [main,other],"old auto pin cannot override hidden accounts")
        let testSuite = "QuotaBar.Bar." + UUID().uuidString
        let menu = UserDefaults(suiteName:testSuite)!
        defer { menu.removePersistentDomain(forName:testSuite) }
        let bar = Monitor(defaults:menu)
        bar.accounts = [.codex:[1,2,3],.claude:[1],.agy:[1]]
        bar.accept(main,first)
        bar.accept(other,both)
        bar.accept(.init(.codex,3),fresh.identifying(.codex,email:"three@example.invalid"))
        bar.accept(.init(.claude),c.identifying(.claude,email:address))
        bar.accept(.init(.agy),ag.identifying(.agy,email:address))
        check(bar.entries.map { $0.window?.minutes } == [10080,300,10080,nil,300,10080,300,10080],"default periods for each provider")
        check(bar.menuRows.count == 7,"per account, provider and quota group")
        bar.rename(.init(.agy),to:"个人")
        check(bar.menuRows.filter { $0.slot.provider == .agy }.map(\.label.title) == ["Antigravity · 个人","Antigravity · 个人"],"two groups are still one account")
        check(bar.menuRows.filter { $0.slot.provider == .claude }.allSatisfy { $0.label.title == "Claude Code" },"single unnamed account needs no number")
        check(bar.menuDetails(bar.entries).filter { !$0.hasPrefix("Codex") }.allSatisfy { !$0.contains("#") },"single account tooltips omit the number")
        let pinWeek = MenuPreferences.Pin(first.summary!)
        let pinSession = MenuPreferences.Pin(both.windows[0])
        bar.togglePin(pinWeek,for:other)
        bar.togglePin(pinWeek,for:.init(.claude))
        bar.togglePin(.init(ag.windows[0]),for:.init(.agy))
        check(bar.entries.map { $0.window?.used } == [77,32,0,0,50],"cross-provider selection")
        bar.selected = .agy
        check(bar.entries.first?.period == "每周","dashboard does not affect pins")
        bar.accept(.init(.claude),.failed(.timeout))
        check(bar.entries[3].window == nil && bar.menuDetails(bar.entries)[3].contains("未读到额度"),"unavailable entry does not report 0%")
        bar.accept(.init(.claude),c.identifying(.claude,email:address))
        check(bar.entries[3].window?.minutes == 300,"pin survives query interruption")
        bar.accept(other,Reading(plan:"Plus",windows:[first.summary!]).identifying(.codex,email:both.email))
        check(bar.entries[1].window == nil && bar.choices(for:other).contains(pinSession),"unavailable five-hour period stays removable")
        bar.togglePin(pinWeek,for:other)
        let partial = MenuArtwork.layout(bar.entries,bar.preferences,at:now)
        check(partial.parts.contains { if case .split(2,nil,77) = $0.0 { return true }; return false },"missing upper arc and available lower arc")
        bar.accept(other,both)
        bar.togglePin(pinWeek,for:other)
        bar.preferences.showNames = true
        bar.preferences.showTimer = true
        check(Monitor(defaults:menu).preferences == bar.preferences,"preferences survive restart")
        let entries = bar.entries
        check(entries[0].timer(at:now) == "3d12h" && entries[1].timer(at:now) == nil,"reset and unknown reset")
        check(bar.menuDetails(entries)[0].contains("Codex #1") && bar.menuDetails(entries).last!.contains("Gemini"),"full menu tooltip")
        let num = MenuArtwork.image([entries[1]],.init(style:.number),at:now)
        let ring = MenuArtwork.image([entries[1]],.init(style:.ring),at:now)
        let combined = MenuArtwork.image([entries[1]],.init(style:.both),at:now)
        check(ring.size.width < num.size.width && num.size.width < combined.size.width,"three menu styles")
        check(MenuArtwork.image([],bar.preferences,at:now).size.width > 0,"empty selection retains control")
        check(MenuArtwork.image(entries+entries,bar.preferences,at:now).size.width <= 322,"overflow stays bounded")
        check(MenuArtwork.image([entries[0]],.init(showLabel:true),at:now).size.width > ring.size.width,"optional used label")
        bar.preferences = .init()
        check(MenuPreferences.load(menu) == MenuPreferences() && bar.entries.count == 8,"restore defaults")
        let duo = Monitor(defaults:menu)
        duo.accounts = [.codex:[1],.claude:[1]]
        duo.accept(main,first)
        duo.accept(.init(.claude),c.identifying(.claude,email:address))
        duo.preferences = MenuPreferences(showNames:true,showTimer:true)
        duo.togglePin(pinSession,for:.init(.claude))
        let pair = MenuArtwork.image(duo.entries,duo.preferences,at:now)
        let lead = MenuArtwork.image([duo.entries[0]],duo.preferences,at:now)
        check(pair.size.width > lead.size.width + 60 && pair.size.width <= 322,"keep weekly readings with timers")
        check(duo.entries.last?.timer(at:now) == "3h15m","compact short reset")
        let forecast = MenuForecast(text:"Codex 重置预计 12:00 起",brief:"预告 12:00")
        duo.preferences = .init(style:.both,mode:.remaining,showLabel:true)
        let left = MenuArtwork.layout(duo.entries,duo.preferences,at:now)
        check(left.parts.contains { if case .text("剩余",false,_,_) = $0.0 { return true }; return false } &&
              left.parts.contains { if case .ring(1,23) = $0.0 { return true }; return false } &&
              left.parts.contains { if case .text("23%",true,_,_) = $0.0 { return true }; return false },"remaining label, ring and number agree")
        check(duo.menuDetails(duo.entries).first?.contains("剩余 23%") == true && Monitor(defaults:menu).preferences.mode == .remaining,"menu tooltip and saved quota mode")
        for style in MenuPreferences.Style.allCases {
            let layout = MenuArtwork.layout(duo.entries,.init(style:style),at:now,forecast:forecast)
            check(layout.width <= 322 && layout.visibleCount == 3,"keep three readings with forecast in \(style)")
            check(layout.parts.filter { if case .icon = $0.0 { return true }; return false }.count == 2,"two distinct service icons")
        }
        let sample = Array(bar.entries[1...2].reversed())
        let split = MenuArtwork.layout(sample,.init(mode:.remaining),at:now)
        check(split.parts.contains { if case .split(2,68,23) = $0.0 { return true }; return false },"5h above week in either input order")
        check(bar.menuDetails(sample)[0].contains("上弧 · 5 小时") && bar.menuDetails(sample)[1].contains("下弧 · 每周"),"hover labels explain both arcs")
        check(split.width < ring.size.width,"two periods take one ring without text")
        let different = [bar.entries[0],bar.entries[1],bar.entries[6],bar.entries[5]]
        let separate = MenuArtwork.layout(different,.init(),at:now)
        check(!separate.parts.contains { if case .split = $0.0 { return true }; return false },"never pair different accounts or providers")
        duo.accounts = [.agy:[1]]
        duo.accept(.init(.agy),Reading(plan:nil,windows:[ag.windows[1],ag.windows[2]]).identifying(.agy,email:address))
        duo.togglePin(.init(ag.windows[2]),for:.init(.agy))
        let models = MenuArtwork.layout(duo.entries,.init(),at:now)
        check(models.parts.filter { if case .ring = $0.0 { return true }; return false }.count == 2,"never pair model groups")
        duo.accounts = [.codex:[1,2,4]]
        duo.accept(.init(.codex,4),first)
        check(duo.entries.count == 1,"duplicate excluded")
        duo.accept(other,both)
        let accounts = MenuArtwork.layout(duo.entries,.init(),at:now,forecast:forecast)
        check(accounts.parts.contains { if case .split(2,32,77) = $0.0 { return true }; return false } &&
              accounts.parts.filter { if case .icon = $0.0 { return true }; return false }.count == 1,"one service icon and distinct account numbers")
        duo.accounts = [.codex:[1,4]]
        check(duo.menuRows.count == 1 && duo.menuRows.first?.title == "Codex","hidden duplicates do not introduce a number")
        let sameNames = [1,2,100].map { MenuEntry(slot:.init(.codex,$0),group:"",nickname:"工作",period:"每周",window:first.summary) }
        for style in MenuPreferences.Style.allCases {
            let layout = MenuArtwork.layout(sameNames,.init(style:style,showNames:true),at:now)
            let labels = layout.parts.compactMap { part,_ -> String? in
                if case .text(let label,false,_,_) = part { return label }
                return nil
            }
            check(labels.contains("#100") && (style != .number || (labels.contains("#1") && labels.contains("#2"))),"explicit numbers for same names and three-digit accounts")
        }
        // A duplicate created before 1.2 can expire in both directories.
        for slot in [main,Monitor.Slot(.codex,4)] { duo.accept(slot,.failed(.signedOut)) }
        duo.login = main
        check(duo.finishLogin(main,.success(first),attempt:UUID()),"renew an existing identity even when another legacy copy expired")
        let newSlot = Monitor.Slot(.codex,duo.addIndex)
        duo.login = newSlot
        check(!duo.finishLogin(newSlot,.success(first),attempt:UUID()),"reject new duplicates after legacy renewal")
        checkClient(first,both)
        checkWorkspaceIdentity()
        checkCurrentAccount(bar,now:now)
        try await checkLogin()
        try checkResets()
        print("\(checks) checks passed")
    }

    static func checkWorkspaceIdentity() {
        let name = "QuotaBar.Workspace." + UUID().uuidString
        let prefs = UserDefaults(suiteName:name)!
        defer { prefs.removePersistentDomain(forName:name) }
        let account:Object = ["email":"member@example.invalid","workspaceName":"Studio"]
        let legacy = Parse.codex(account:account,limits:[:])
        func sample(_ user:String,_ workspace:String,_ display:String) -> Reading {
            var fields = account
            fields["workspaceName"] = display
            return Parse.codex(response:["account":fields,"userId":user,
                "workspaceRouting":["chatgptAccountId":workspace]],limits:[:])
        }
        let initial = sample("alice","one","Studio")
        let renamed = sample("alice","one","Renamed")
        let other = sample("alice","two","Studio")
        check(initial.identity == renamed.identity && initial.identity != other.identity &&
              initial.identity != sample("bob","one","Studio").identity,"distinct users and workspaces, independent of display names")
        check(Parse.codex(response:["account":account,"userId":"alice"],limits:[:]).identity == legacy.identity,
              "missing workspace ID preserves old client compatibility")
        let slot = Monitor.Slot(.codex)
        let model = Monitor(defaults:prefs)
        let current = Monitor.Slot.current(.codex)
        model.accept(current,legacy)
        model.preferences.selected[model.selectionKey(current)] = []
        model.accept(current,initial)
        check(model.preferences.selected[model.selectionKey(current)] == [],"stable Codex identity adopts previously hidden CLI periods")
        model.accounts[.codex] = [1,2]
        model.accept(slot,legacy)
        model.rename(slot,to:"工作")
        model.accept(slot,initial)
        model.accept(slot,renamed)
        model.accept(.init(.codex,2),other)
        model.accept(.current(.codex),renamed)
        check(model.nickname(slot) == "工作" && model.isCurrent(slot) && !model.isCurrent(.init(.codex,2)) &&
              model.nickname(.init(.codex,2)) == nil && model.visibleSlots.count == 2,"migrate alias and match only the stable ID")
        model.login = slot
        check(!model.finishLogin(slot,.success(other),attempt:UUID()),"same display name cannot replace a known workspace")
        model.login = slot
        check(model.finishLogin(slot,.success(renamed),attempt:UUID()),"renew after a workspace rename")
    }

    static func checkClient(_ first:Reading,_ other:Reading) {
        let name = "QuotaBar.Follow." + UUID().uuidString
        let prefs = UserDefaults(suiteName:name)!
        defer { prefs.removePersistentDomain(forName:name) }
        prefs.set(false,forKey:"showUpgradeNotice")
        let model = Monitor(defaults:prefs)
        check(model.guide == nil,"an empty 1.2 installation has already launched")
        let slot = Monitor.Slot.current(.codex)
        model.accept(slot,first)
        check(model.visibleSlots == [slot] && model.entries.count == 1 && model.entries[0].current,"show CLI quota without a managed login")
        model.rename(slot,to:"家")
        model.togglePin(.init(first.summary!),for:slot)
        model.editingAccount = slot
        model.accept(slot,other)
        check(model.editingAccount == nil && model.nickname(slot) == nil && model.entries.count == 2,"new identity cannot inherit the old name or pins")
        check(model.menuRows.allSatisfy { !$0.title.contains("#0") } && slot.title == "当前账号","CLI is never account zero")
        model.accept(slot,first)
        check(model.entries.isEmpty && model.nickname(slot) == "家","restore original pins and alias after switching back")
        model.connect(0)
        check(model.login == nil && prefs.object(forKey:"managedIdentities") == nil && Clients.configured(.codex,prefs).isEmpty,"no CLI login or profile saved")
        check(Monitor(defaults:prefs).slots.isEmpty,"never restore stale CLI data on launch")
        model.accept(slot,.failed(.signedOut))
        check(model.visibleSlots.isEmpty && model.menuRows.isEmpty && model.nickname(slot) == nil,"no stale reading on logout")
        let managed = Monitor.Slot(.codex)
        model.accept(slot,other)
        model.togglePin(.init(other.windows[0]),for:slot)
        model.login = managed
        check(model.finishLogin(managed,.success(other),attempt:UUID()),"save active CLI identity independently")
        check(model.entries.count == 1 && model.pins(for:managed) == model.pins(for:slot),"new managed login keeps existing CLI selections")
        model.togglePin(.init(other.windows[0]),for:managed)
        model.accept(slot,other)
        check(model.visibleSlots == [managed] && model.entries.count == 2 && model.isCurrent(managed),"matching CLI and managed login share one row")
        model.togglePin(.init(other.windows[0]),for:managed)
        model.accept(managed,.failed(.signedOut))
        check(model.visibleSlots == [managed] && model.visibleWindows(managed).count == 2 && model.entries.count == 1 && model.entries[0].window != nil,"active CLI supplies an expired managed account without losing its pins")
        model.editingAccount = managed
        model.accept(slot,first)
        check(model.editingAccount == nil,"end editing when an expired managed account loses its CLI identity")
        check(model.visibleSlots == [slot,managed] && model.visibleWindows(managed).isEmpty && !model.isCurrent(managed),"expired account cannot keep using a different CLI session")
        model.accept(slot,.failed(.unavailable))
        check(model.visibleSlots == [managed] && model.entries.allSatisfy { $0.window == nil },"CLI failure leaves isolated profiles in place")
        model.accept(slot,Reading(plan:"Plus",windows:first.windows))
        check(model.readings[slot]?.issue == .unidentified && model.visibleWindows(slot).isEmpty,"unidentified CLI usage stays hidden")
        model.preferences.selected = [slot.preferenceKey:[]]
        model.accept(slot,first)
        check(model.pins(for:slot).isEmpty && model.preferences.selected[slot.preferenceKey] == nil,"migrate a 1.1 hidden selection to the first identified CLI account")
        model.accept(slot,other)
        check(model.pins(for:slot).count == 2,"a new client identity does not inherit the hidden selection")
        model.preferences.selected = [slot.preferenceKey:[]]
        model.accept(slot,other)
        check(model.visibleSlots == [managed] && model.entries.isEmpty,"existing independent account honors a hidden CLI selection after upgrade")
        model.preferences.selected[managed.preferenceKey] = [.init(other.windows[0])]
        check(model.entries.count == 1,"an explicit independent choice takes priority over the old CLI selection")
        model.preferences.selected = [:]
        let second = Monitor.Slot(.codex,2)
        model.accounts[.codex] = [1,2]
        model.accept(second,other)
        check(model.visibleSlots == [managed] && model.isCurrent(managed) && model.entries.count == 2,"retain the original slot with duplicate logins and an active CLI")
        model.accept(second,.failed(.signedOut))
        check(model.visibleSlots == [managed] && model.visibleWindows(managed).count == 2,"expired copies share only one CLI reading")
        model.accept(second,other)
        model.accept(slot,.failed(.signedOut))
        check(model.visibleSlots == [managed] && model.visibleWindows(managed).count == 2,"after CLI logout borrow a working copy without renumbering")
        model.accept(managed,other)
        model.preferences.selected[managed.preferenceKey] = []
        var failed = Reading.failed(.unavailable)
        failed.identity = other.identity
        model.accept(managed,failed)
        check(model.visibleSlots == [managed] && model.entries.isEmpty && model.visibleWindows(managed).count == 2,
              "a failed primary reading does not substitute the duplicate profile's pins")
        model.accept(managed,.failed(.signedOut))
        check(model.visibleSlots == [managed] && model.entries.isEmpty && model.visibleWindows(managed).count == 2,
              "a signed-out primary keeps hidden pins while borrowing verified quota")
    }

    static func checkCurrentAccount(_ model:Monitor,now:Date) {
        let original = model.accounts
        for service in Provider.allCases {
            let slot = Monitor.Slot(service)
            model.accept(.current(service),model.readings[slot]!)
            check(model.entries.contains { $0.slot == slot && $0.current },"match current \(service) account")
            model.accept(.current(service),.failed(.signedOut))
            check(!model.entries.contains(where:\.current),"unmanaged identity never highlights another account")
        }
        let slot = Monitor.Slot(.codex,2)
        let entries = model.entries.filter { $0.slot == slot }
        model.accept(.current(.codex),model.readings[slot]!)
        let current = model.entries.filter { $0.slot == slot }
        check(current.count == 2 && current.allSatisfy(\.current),"both periods follow the active account")
        check(model.menuDetails(current).allSatisfy { $0.contains("命令行当前账号") },"accessible active marker")
        for style in MenuPreferences.Style.allCases {
            let prefs = MenuPreferences(style:style)
            let layout = MenuArtwork.layout(current,prefs,at:now)
            check(!layout.accents.isEmpty && layout.width == MenuArtwork.layout(entries,prefs,at:now).width,"highlight does not reflow \(style)")
            check(layout.service(at:layout.width-1) == .codex && layout.iconCenter(.codex) == 11,"quota opens its service")
        }
        let layout = MenuArtwork.layout(current,.init(),at:now)
        check(layout.accents.count == 1,"one colored ring per pair")
        for white in [false,true] {
            let image = layout.image(whiteIcons:white)
            let ctx = CGContext(data:nil,width:Int(layout.width)*2,height:40,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx,flipped:false)
            ctx.scaleBy(x:2,y:2)
            image.draw(at:.zero,from:.zero,operation:.sourceOver,fraction:1)
            NSGraphicsContext.restoreGraphicsState()
            var reds = [Int]()
            for y in 0..<40 {
                for x in Int(layout.accents.first!*2)..<ctx.width {
                    let px = ctx.data!.advanced(by:ctx.bytesPerRow*y+x*4).assumingMemoryBound(to:UInt8.self)
                    if px[3] > 250 && px[2] > 195 { reds.append(Int(px[0])) }
                }
            }
            check(!image.isTemplate && !reds.isEmpty,"preserve the menu accent")
            if white { check(reds.min()! < 145 && reds.max()! > 207,"white neighbors require a silver-blue gradient") }
            else { check(reds.allSatisfy { abs($0-25)<4 },"black neighbors require dark cobalt") }
        }
        model.accept(.current(.codex),.failed(.signedOut))
        check(model.accounts == original && !model.entries.contains(where:\.current),"sign out clears the color, not the accounts")
        let start = PopupPose.frame(0,closing:false), open = PopupPose.frame(1,closing:false)
        let middle = PopupPose.frame(0.5,closing:false), end = PopupPose.frame(1,closing:true)
        check(start.glyph == 0 && middle.glyph > 0 && middle.glyph < 1 && open.glyph == 1,"icon flies from the status item into the tab")
        check(PopupPose.frame(0,closing:true,from:middle) == middle,"closing mid-flight starts at the visible frame")
        let returning = PopupPose.frame(0.4,closing:true)
        check(PopupPose.frame(0,closing:false,from:returning) == returning &&
              PopupPose.frame(1,closing:false,from:returning) == open,"reopen without resetting icon or rows")
        check(open.scale == 1 && end.glyph == 0 && end.opacity == 0,"close returns the icon and hides the panel")
    }
}
