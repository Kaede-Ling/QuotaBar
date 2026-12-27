import Foundation
import UserNotifications

extension Provider {
    var resetSlug: String { self == .agy ? "antigravity" : tool }
    var resetPage: URL { URL(string:"https://aihot.news/\(resetSlug)-reset")! }
    var resetAPI: URL { URL(string:"https://aihot.news/api/v1/\(resetSlug)-resets/recent")! }
    var resetName: String { self == .claude ? "Claude" : rawValue }
}

// Public events have no account identity and never change a private quota window.
struct ResetFeed: Codable, Sendable {
    struct Health: Codable, Sendable { let status: String }
    let schemaVersion: Int
    let events: [ResetEvent]
    let monitor: Health?
    let checkedAt: Date?

    static func decode(_ data:Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(value,strategy:.iso8601.time(includingFractionalSeconds:true)) { return date }
            return try Date(value,strategy:.iso8601)
        }
        let result = try decoder.decode(Self.self,from:data)
        guard result.schemaVersion == 1 else { throw ReadIssue.badData }
        return result
    }
}

struct ResetEvent: Codable, Identifiable, Sendable {
    struct Presentation: Codable, Sendable {
        struct Receipt: Codable, Sendable {
            let day: String?
            let verifiedAt: Date?
        }
        let status: String
        let scopeLabel: String?
        let audienceZh: String?
        let scopeKnown: Bool?
        let expired: Bool?
        let reportedAt: Date?
        let startedAt: Date?
        let receipt: Receipt?
    }
    struct Span: Codable, Sendable {
        let from: Date?
        let through: Date?
        let precision: String?
    }
    let id: String
    let type: String
    let status: String
    let presentation: Presentation?
    let confirmationBasis: String?
    let schedule: Span?
    let estimate: Span?
    let occurredOn: String?
    let confirmedAt: Date?
    let createdAt: Date?

    enum Phase: String {
        case announced, window, progress, receipt, confirmed, unverified
    }
    var start: Date? { estimate?.from ?? schedule?.from }
    var end: Date? { estimate?.through ?? schedule?.through }
    var progressAt: Date? { presentation?.reportedAt ?? presentation?.startedAt }
    var confirmationDate: Date? {
        // AIHOT can edit months of history at once. updatedAt is not an event time.
        if let confirmedAt { return confirmedAt }
        let receipt = presentation?.receipt
        if let day = occurredOn ?? receipt?.day,
           let midnight = try? Date(day + "T00:00:00+08:00",strategy:.iso8601) {
            // A Beijing calendar day can be verified retrospectively.
            if let stamp = receipt?.verifiedAt, (0..<86400).contains(stamp.timeIntervalSince(midnight)) { return stamp }
            return midnight
        }
        return receipt?.verifiedAt ?? createdAt
    }

    func phase(at now:Date) -> Phase? {
        guard type == "direct_reset" || type == "reset_credit" else { return nil }
        func recent(_ stamp:Date?) -> Bool {
            guard let stamp else { return false }
            return (0...86400).contains(now.timeIntervalSince(stamp))
        }
        let state = presentation?.status ?? status
        if state == "confirmed" {
            guard recent(confirmationDate) else { return nil }
            return confirmationBasis == "receipt_review" ? .receipt : .confirmed
        }
        let unverified = state == "expired_unconfirmed" || state == "likely_completed"
        guard state == "announced" || state == "in_progress" || unverified else { return nil }
        // Polling may cross a deadline. Date actual progress by its report, not the estimate.
        if state == "in_progress" && recent(progressAt) { return .progress }
        if unverified || presentation?.expired == true || (end.map { $0 < now } ?? false) {
            guard let end, (0...6 * 3600).contains(now.timeIntervalSince(end)) else { return nil }
            return .unverified
        }
        if state == "in_progress" { return end != nil || recent(createdAt) ? .progress : nil }
        guard end != nil || (start.map { $0 > now } ?? false) || recent(start ?? createdAt) else { return nil }
        if let start = estimate?.from, let end, start <= now && now <= end { return .window }
        return .announced
    }
    var kind: String { type == "reset_credit" ? "重置卡发放" : "额度重置" }
    func title(_ phase:Phase) -> String {
        switch phase {
        case .announced: return kind + "预告"
        case .window: return kind + " · 预计时段内"
        case .progress: return kind + "进行中"
        case .receipt: return kind + " · 部分账号已收到"
        case .confirmed: return kind + " · 已有确认消息"
        case .unverified: return kind + " · 尚未确认"
        }
    }

    var audience: String {
        let text = presentation?.audienceZh ?? presentation?.scopeLabel
        guard let text, !text.isEmpty else { return "适用范围未说明" }
        return String(text.prefix(120)).components(separatedBy:.newlines).joined(separator:" ")
    }

    func timing(_ phase:Phase, now:Date, zone:TimeZone = .current) -> String {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = zone
        func stamp(_ date:Date, timeOnly:Bool = false) -> String {
            let c = calendar.dateComponents([.year,.month,.day,.hour,.minute],from:date)
            let clock = String(format:"%02d:%02d",c.hour!,c.minute!)
            if timeOnly { return clock }
            if calendar.isDate(date,inSameDayAs:now) { return "今天 " + clock }
            if let next = calendar.date(byAdding:.day,value:1,to:now), calendar.isDate(date,inSameDayAs:next) { return "明天 " + clock }
            return "\(c.month!)/\(c.day!) " + clock
        }
        switch phase {
        case .receipt: return "请以你的账号用量为准"
        case .confirmed:
            return confirmedAt.map { "确认消息发布于" + stamp($0) } ?? "请以你的账号用量为准"
        case .progress: return "正在陆续发放，请查看账号用量"
        case .unverified: return "预计时段已过，到账情况待核实"
        case .announced,.window:
            if let a = estimate?.from, let b = estimate?.through, b > a {
                return "预计" + stamp(a) + "–" + stamp(b,timeOnly:calendar.isDate(a,inSameDayAs:b))
            }
            if let a = schedule?.from, let b = schedule?.through, schedule?.precision == "window", b > a {
                return "预告时段 " + stamp(a) + "–" + stamp(b,timeOnly:calendar.isDate(a,inSameDayAs:b))
            }
            if let time = schedule?.through, schedule?.precision == "deadline" {
                return "预计" + stamp(time) + " 前生效"
            }
            if let time = schedule?.from, schedule?.precision == "exact" || schedule?.precision == "approximate" {
                return "预计" + stamp(time)
            }
            if let time = estimate?.from { return "预计" + stamp(time) + " 起" }
            return "生效时间待公布"
        }
    }
}

struct MenuForecast {
    let text: String
    let brief: String
}

struct ResetNotice: Identifiable, Sendable {
    let provider: Provider
    let event: ResetEvent
    let phase: ResetEvent.Phase
    let delayed: Bool
    var id: String { provider.tool + "." + event.id + "." + phase.rawValue }
    var title: String { event.title(phase) }
    var detail: String { (delayed ? "数据可能延迟 · " : "") + event.audience }
    // Show current activity first, then the nearest forecast, then recent results.
    var displayOrder: (Int,TimeInterval,String) {
        switch phase {
        case .progress: (0,-(event.progressAt ?? event.start ?? event.createdAt ?? .distantPast).timeIntervalSinceReferenceDate,id)
        case .window: (1,-(event.start ?? .distantPast).timeIntervalSinceReferenceDate,id)
        case .announced: (2,(event.start ?? event.end ?? .distantFuture).timeIntervalSinceReferenceDate,id)
        case .confirmed,.receipt: (3,-(event.confirmationDate ?? .distantPast).timeIntervalSinceReferenceDate,id)
        case .unverified: (4,-(event.end ?? event.createdAt ?? .distantPast).timeIntervalSinceReferenceDate,id)
        }
    }
    func forecast(at now:Date) -> MenuForecast? {
        guard phase == .announced || phase == .window || phase == .progress else { return nil }
        let name = provider == .agy ? "AG" : provider.resetName
        let action = event.type == "reset_credit" ? "发卡" : "重置"
        guard phase == .announced, let time = event.estimate?.from else {
            let status = phase == .announced ? "预告" : phase == .window ? "预计时段" : "进行中"
            let text = name + " " + action + status
            return MenuForecast(text:text,brief:text)
        }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier:"en_US_POSIX")
        fmt.dateFormat = Calendar.current.isDate(time,inSameDayAs:now) ? "HH:mm" : "M/d HH:mm"
        let stamp = fmt.string(from:time)
        return MenuForecast(text:name + " " + action + "预计 " + stamp + " 起",
                            brief:(event.type == "reset_credit" ? "发卡预告 " : "预告 ") + stamp)
    }
    func notificationBody(at now:Date) -> String {
        [event.timing(phase,now:now),detail,"来源 AIHOT，以账号用量为准"].joined(separator:"。")
    }
}

struct ResetCache: Codable, Sendable {
    var feed: ResetFeed?
    // The 1.3.0 "tag" validated a snapshot without progress and receipt dates.
    // Keep the polling schedule and delivered IDs, but fetch full details once.
    var detailsETag: String?
    var next = Date.distantPast
    var failures = 0
    var delivered: Set<String> = []

    mutating func accept(_ result: ResetClient.Result, at now:Date) {
        switch result {
        case let .updated(value,etag):
            feed = value
            detailsETag = etag
            failures = 0
            next = now.addingTimeInterval(600)
        case .unchanged:
            failures = 0
            next = now.addingTimeInterval(600)
        case .failed(let delay):
            failures = min(4,failures+1)
            next = now.addingTimeInterval(max(600 * pow(2.0,Double(failures-1)),delay ?? 0))
        }
    }

    func notices(for provider:Provider, at now:Date) -> [ResetNotice] {
        guard let feed else { return [] }
        let stale = failures > 0 || feed.monitor?.status != "healthy" ||
            (feed.checkedAt.map { now.timeIntervalSince($0) > 3600 } ?? true)
        return feed.events.compactMap { event in
            guard let phase = event.phase(at:now) else { return nil }
            return ResetNotice(provider:provider,event:event,phase:phase,delayed:stale)
        }
    }

    mutating func pending(for provider:Provider, at now:Date, enabled:Bool) -> [ResetNotice] {
        guard failures == 0, let feed else { return [] }
        let ids = Set(feed.events.map { provider.tool + "." + $0.id })
        delivered = delivered.filter { key in
            guard let dot = key.lastIndex(of:".") else { return false }
            return ids.contains(String(key[..<dot]))
        }
        var output = [ResetNotice]()
        for item in notices(for:provider,at:now) where item.phase != .unverified {
            let past = item.phase == .confirmed || item.phase == .receipt
            if past && !enabled { delivered.insert(item.id) }
            guard enabled, !delivered.contains(item.id) else { continue }
            delivered.insert(item.id)
            output.append(item)
        }
        return output
    }
}

enum ResetClient {
    enum Result: Sendable {
        case updated(ResetFeed,String?), unchanged, failed(TimeInterval?)
    }

    static func fetch(_ provider:Provider, etag:String?) async -> Result {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let client = URLSession(configuration:config)
        defer { client.finishTasksAndInvalidate() }
        var request = URLRequest(url:provider.resetAPI,timeoutInterval:18)
        request.setValue("gzip",forHTTPHeaderField:"Accept-Encoding")
        request.setValue("QuotaBar/" + Clients.appVersion,forHTTPHeaderField:"User-Agent")
        request.setValue(etag,forHTTPHeaderField:"If-None-Match")
        do {
            let (data,response) = try await client.data(for:request)
            guard let http = response as? HTTPURLResponse else { return .failed(nil) }
            if http.statusCode == 304 && etag != nil { return .unchanged }
            guard http.statusCode == 200 else {
                guard let value = http.value(forHTTPHeaderField:"Retry-After") else { return .failed(nil) }
                if let seconds = Double(value), seconds.isFinite { return .failed(seconds) }
                let stamp = DateFormatter()
                stamp.locale = Locale(identifier:"en_US_POSIX")
                stamp.timeZone = TimeZone(secondsFromGMT:0)
                stamp.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                return .failed(stamp.date(from:value)?.timeIntervalSinceNow)
            }
            return .updated(try ResetFeed.decode(data),http.value(forHTTPHeaderField:"ETag"))
        } catch { return .failed(nil) }
    }
}

enum ResetAlerts {
    static func permission(request: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let state = await center.notificationSettings()
        switch state.authorizationStatus {
        case .authorized,.provisional: return true
        case .notDetermined where request: return (try? await center.requestAuthorization(options:[.alert])) == true
        default: return false
        }
    }

    static func send(_ notice:ResetNotice, at date:Date) async throws {
        let content = UNMutableNotificationContent()
        content.title = notice.provider.resetName + " · " + notice.title
        content.body = notice.notificationBody(at:date)
        let request = UNNotificationRequest(identifier:notice.id,content:content,trigger:nil)
        try await UNUserNotificationCenter.current().add(request)
    }
}
