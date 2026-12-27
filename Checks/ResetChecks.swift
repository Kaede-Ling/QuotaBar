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
        check(cache.next == now.addingTimeInterval(600) && cache.detailsETag == "v1","public polling schedule")
        let display = cache.notices(for:.codex,at:now)
        check(display.count == 1 && display[0].delayed && display[0].detail.contains("未说明"),"delay, scope and old events")
        check(cache.pending(for:.codex,at:now,enabled:false).isEmpty,"opt-in notification")
        check(cache.pending(for:.codex,at:now,enabled:true).count == 1,"current announcement notified")
        let saved = try JSONEncoder().encode(cache)
        cache = try JSONDecoder().decode(ResetCache.self,from:saved)
        cache.accept(.unchanged,at:now.addingTimeInterval(600))
        check(cache.pending(for:.codex,at:now.addingTimeInterval(600),enabled:true).isEmpty && cache.detailsETag == "v1","304 and restart deduplication")
        check(cache.pending(for:.codex,at:now.addingTimeInterval(6*3600),enabled:true).first?.phase == .window,"window reminder")
        let landed = try ResetFeed.decode(Data("""
        {"schemaVersion":1,"events":[
         {"id":"preview","type":"direct_reset","status":"confirmed","confirmationBasis":"receipt_review",
          "createdAt":"2026-12-16T12:00:00Z","presentation":{"status":"confirmed","receipt":{"day":"2026-12-19","verifiedAt":"2026-12-19T12:00:00Z"}}},
         {"id":"card","type":"reset_credit","status":"confirmed","confirmationBasis":"source_post","confirmedAt":"2026-12-19T12:10:00Z"}]}
        """.utf8))
        cache.accept(.updated(landed,"v2"),at:now)
        let messages = cache.pending(for:.codex,at:now,enabled:true)
        check(messages.count == 2 && messages[0].phase == .receipt && messages[0].title.contains("部分账号"),"partial receipts distinct")
        check(messages[1].title.contains("重置卡") && messages[1].event.timing(.confirmed,now:now).contains("确认消息"), "credit grant is not account reset")
        check(cache.pending(for:.codex,at:now,enabled:true).isEmpty,"do not repeat confirmations")
        let legacy = """
        {"tag":"v2","next":\(now.timeIntervalSinceReferenceDate),"failures":0,"delivered":["codex.card.confirmed"],
         "feed":{"schemaVersion":1,"events":[{"id":"preview","type":"direct_reset","status":"confirmed",
           "confirmationBasis":"receipt_review","createdAt":\(now.addingTimeInterval(-3*86400).timeIntervalSinceReferenceDate)}]}}
        """
        var upgraded = try JSONDecoder().decode(ResetCache.self,from:Data(legacy.utf8))
        check(upgraded.detailsETag == nil && upgraded.next == now && upgraded.feed?.events.count == 1,
              "do not reuse a 1.3.0 validator for incomplete event details")
        upgraded.accept(.updated(landed,"v2"),at:now)
        check(upgraded.pending(for:.codex,at:now,enabled:true).map(\.id) == ["codex.preview.receipt"],
              "restore newly verified receipts after upgrade without replaying delivered alerts")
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
        check(model.activeNotice?.event.id == "preview" && model.visibleWindows(.init(.codex)).first?.used == 68 && model.visibleWindows(.init(.codex)).first?.reset == now.addingTimeInterval(212400),"public news separate from account")
        model.selected = .claude
        check(model.activeNotice == nil,"Codex notice only on its own page")
        let ad = MenuArtwork.image([],MenuPreferences(),at:now,forecast:display[0].forecast(at:now))
        check(ad.size.width > 20 && ad.size.width <= 322,"menu forecast independent of account selection")

        // An edit to old records can put the entire history ahead of today's forecast.
        let history = try ResetFeed.decode(Data("""
        {"schemaVersion":1,"events":[
         {"id":"old-card","type":"reset_credit","status":"confirmed","confirmationBasis":"receipt_review",
          "createdAt":"2026-06-12T00:11:11Z","updatedAt":"2026-12-19T12:00:00Z"},
         {"id":"review","type":"direct_reset","status":"confirmed","confirmationBasis":"receipt_review",
          "occurredOn":"2026-09-04","presentation":{"status":"confirmed","receipt":{"verifiedAt":"2026-12-19T12:00:00Z"}}},
         {"id":"edited","type":"reset_credit","status":"confirmed","updatedAt":"2026-12-19T12:00:00Z"},
         {"id":"past","type":"direct_reset","status":"announced","presentation":{"status":"in_progress"},
          "estimate":{"through":"2026-12-16T12:00:00Z"}},
         {"id":"expired","type":"direct_reset","status":"announced","presentation":{"status":"in_progress","expired":true},
          "createdAt":"2026-12-19T12:00:00Z"},
         {"id":"open","type":"reset_credit","status":"announced","presentation":{"status":"in_progress"},
          "createdAt":"2026-07-01T12:00:00Z","updatedAt":"2026-12-19T12:00:00Z"}]}
        """.utf8))
        var archive = ResetCache(feed:history)
        check(archive.notices(for:.agy,at:now).isEmpty && archive.pending(for:.agy,at:now,enabled:true).isEmpty,
              "edits and expired progress must not revive history or trigger system alerts")
        let current = try ResetFeed.decode(Data("""
        {"schemaVersion":1,"events":[
         {"id":"next","type":"direct_reset","status":"announced","estimate":{"from":"2026-12-19T15:00:00Z","through":"2026-12-19T16:00:00Z"}},
         {"id":"active","type":"direct_reset","status":"announced","estimate":{"from":"2026-12-19T12:00:00Z","through":"2026-12-19T13:00:00Z"}},
         {"id":"late","type":"reset_credit","status":"announced","schedule":{"through":"2026-12-19T10:00:00Z"},
          "presentation":{"status":"in_progress","expired":true,"reportedAt":"2026-12-19T12:15:00Z"}}]}
        """.utf8))
        let progress = current.events.last!
        check(progress.phase(at:now) == .progress && progress.phase(at:now.addingTimeInterval(86400)) == nil,
              "post-deadline progress is temporary")
        let crossed = try ResetFeed.decode(Data("""
        {"schemaVersion":1,"events":[
         {"id":"started","type":"direct_reset","status":"announced","estimate":{"through":"2026-12-19T12:27:00Z"},
          "presentation":{"status":"in_progress","expired":true,"startedAt":"2026-12-19T12:25:00Z"}},
         {"id":"uncertain","type":"reset_credit","status":"announced","estimate":{"through":"2026-12-19T12:27:00Z"},
          "presentation":{"status":"likely_completed","phase":"unverified","expired":true}}]}
        """.utf8))
        var polled = ResetCache(feed:crossed)
        check(polled.notices(for:.codex,at:now).map(\.phase) == [.progress,.unverified] &&
              polled.pending(for:.codex,at:now,enabled:true).map(\.id) == ["codex.started.progress"] &&
              polled.pending(for:.codex,at:now,enabled:true).isEmpty,"polling across the deadline preserves only the genuine progress alert")
        check(polled.notices(for:.codex,at:now.addingTimeInterval(6*3600)).map(\.phase) == [.progress] &&
              polled.notices(for:.codex,at:now.addingTimeInterval(86400)).isEmpty,"unverified and reported progress expire separately")
        model.selected = .codex
        model.preferences.forecast = true
        let mixed = history.events + landed.events + feed.events + current.events.dropLast()
        for events in [mixed,Array(mixed.reversed())] {
            model.resets[.codex] = ResetCache(feed:.init(schemaVersion:1,events:events,monitor:nil,checkedAt:now))
            model.now = now
            check(model.notices.count == 1 && model.activeNotice?.event.id == "active" && model.menuDetails([]).count == 1 &&
                  model.menuForecast?.text == "Codex 重置预计时段","panel and menu agree regardless of feed order")
            model.now = now.addingTimeInterval(3600)
            check(model.activeNotice?.event.id == "next","nearest upcoming forecast after active window")
        }
        model.now = now
        model.resets[.codex] = ResetCache(feed:landed)
        check(model.activeNotice?.event.id == "card" && model.menuForecast == nil,"newest confirmation wins without advertising a forecast")
    }
}
