import Foundation

extension Verify {
    static func checkResets() throws {
        let now = try Date("2026-12-19T12:30:00Z",strategy:.iso8601)
        let chicago = TimeZone(identifier:"America/Chicago")!
        let shanghai = TimeZone(identifier:"Asia/Shanghai")!
        let json = """
        {"schemaVersion":1,"monitor":{"status":"attention"},"checkedAt":"2026-12-19T16:22:00.054+08:00",
         "events":[{"id":"preview","type":"direct_reset","status":"announced",
         "presentation":{"status":"announced","scopeKnown":false},
         "estimate":{"from":"2026-12-20T02:00:00.000+08:00","through":"2026-12-20T08:00:00.000+08:00"},
         "schedule":{"precision":"deadline","through":"2026-12-20T08:00:00+08:00"}},
         {"id":"old","type":"direct_reset","status":"confirmed","confirmedAt":"2026-12-12T12:09:55.000+08:00"}]}
        """
        let feed = try ResetFeed.decode(Data(json.utf8))
        let event = feed.events[0]
        check(event.timing(.announced,now:now,zone:chicago) == "预计今天 12:00–18:00","Beijing to local clock")
        check(event.timing(.announced,now:now,zone:shanghai) == "预计明天 02:00–08:00","source clock")
        check(event.phase(at:now) == .announced && event.phase(at:now.addingTimeInterval(6*3600)) == .window,"start is an estimate")
        check(event.phase(at:now.addingTimeInterval(12*3600)) == .unverified,"no assumed completion")
        check(event.phase(at:now.addingTimeInterval(22*3600)) == nil,"expired estimate hidden")
        var cache = ResetCache()
        cache.accept(.updated(feed,"v1"),at:now)
        check(cache.next == now.addingTimeInterval(600) && cache.tag == "v1","public polling schedule")
        let display = cache.notices(for:.codex,at:now)
        check(display.count == 1 && display[0].delayed && display[0].detail.contains("未说明"),"delay, scope and old events")
        check(cache.pending(for:.codex,at:now,enabled:false).isEmpty,"opt-in notification")
        check(cache.pending(for:.codex,at:now,enabled:true).count == 1,"current announcement notified")
        let saved = try JSONEncoder().encode(cache)
        cache = try JSONDecoder().decode(ResetCache.self,from:saved)
        cache.accept(.unchanged,at:now.addingTimeInterval(600))
        check(cache.pending(for:.codex,at:now.addingTimeInterval(600),enabled:true).isEmpty && cache.tag == "v1","304 and restart deduplication")
        check(cache.pending(for:.codex,at:now.addingTimeInterval(6*3600),enabled:true).first?.phase == .window,"window reminder")
        let landed = try ResetFeed.decode(Data(#"{"schemaVersion":1,"events":[{"id":"preview","type":"direct_reset","status":"confirmed","confirmationBasis":"receipt_review","updatedAt":"2026-12-19T12:00:00Z"},{"id":"card","type":"reset_credit","status":"confirmed","confirmationBasis":"source_post","confirmedAt":"2026-12-19T12:10:00Z"}]}"#.utf8))
        cache.accept(.updated(landed,"v2"),at:now)
        let messages = cache.pending(for:.codex,at:now,enabled:true)
        check(messages.count == 2 && messages[0].phase == .receipt && messages[0].title.contains("部分账号"),"partial receipts distinct")
        check(messages[1].title.contains("重置卡") && messages[1].event.timing(.confirmed,now:now).contains("确认消息"), "credit grant is not account reset")
        check(cache.pending(for:.codex,at:now,enabled:true).isEmpty,"do not repeat confirmations")
        cache.accept(.failed(3600),at:now)
        check(cache.next == now.addingTimeInterval(3600) && cache.feed != nil,"rate limit and retain cache")
        cache.accept(.updated(.init(schemaVersion:1,events:[],monitor:nil,checkedAt:now),"v3"),at:now)
        check(cache.notices(for:.codex,at:now).isEmpty,"withdrawn event disappears")
        let suite = "QuotaBar.ResetTests." + UUID().uuidString
        let settings = UserDefaults(suiteName:suite)!
        defer { settings.removePersistentDomain(forName:suite) }
        let model = Monitor(defaults:settings)
        model.accounts[.codex] = [1]
        model.resets = [.codex:ResetCache(feed:feed)]
        model.now = now
        model.accept(.init(.codex),Reading(plan:"Pro",windows:[Window(minutes:Window.week,used:68,reset:now.addingTimeInterval(212400))!]).identifying(.codex,email:"test@example.invalid"))
        model.now = now
        check(model.activeNotices.count == 1 && model.visibleWindows(.init(.codex)).first?.used == 68 && model.visibleWindows(.init(.codex)).first?.reset == now.addingTimeInterval(212400),"public news separate from account")
        model.selected = .claude
        check(model.activeNotices.isEmpty,"Codex notice only on its own page")
        let ad = MenuArtwork.image([],MenuPreferences(),at:now,forecast:display[0].forecast(at:now))
        check(ad.size.width > 20 && ad.size.width <= 322,"menu forecast independent of account selection")
    }
}
