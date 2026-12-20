import Foundation
import CryptoKit

enum Provider: String, CaseIterable, Sendable {
    case codex = "Codex", claude = "Claude Code", agy = "Antigravity"

    var profileVariable: String {
        switch self {
        case .codex: "CODEX_HOME"
        case .claude: "CLAUDE_CONFIG_DIR"
        case .agy: "HOME"
        }
    }

    var accountsKey: String {
        self == .codex ? "connectedAccounts" : "connectedAccounts." + tool
    }

    var tool: String {
        switch self {
        case .codex: "codex"
        case .claude: "claude"
        case .agy: "agy"
        }
    }
}

enum ReadIssue: Error {
    case signedOut, unsupported, badData, unavailable, missing, timeout, wrongAccount, unidentified

    func message(for service: Provider) -> String {
        switch self {
        case .signedOut: return "更新已暂停"
        case .unidentified: return "无法确认账号身份"
        case .wrongAccount: return "请登录原账号"
        case .unsupported: return "当前登录方式不提供订阅额度"
        case .badData: return "未读到可用的额度数据"
        case .unavailable: return "暂时无法查询，请稍后刷新"
        case .missing: return "未找到 \(service.rawValue) 命令行工具"
        case .timeout: return "查询超时，请稍后刷新"
        }
    }
}

func planName(_ raw: String?) -> String? {
    guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
    let key = text.lowercased().filter { $0.isLetter || $0.isNumber }
    switch key {
    case "", "unknown", "none", "null": return nil
    case "prolite": return "Pro Lite"
    case "edu": return "Edu"
    case "free", "go", "plus", "pro", "business", "team", "enterprise", "max", "ultra", "education", "healthcare":
        return key.capitalized
    default: return text
    }
}

typealias Object = [String: Any]

enum QuotaMode: String, Codable, CaseIterable, Sendable {
    case used, remaining
    var title: String { self == .used ? "已用" : "剩余" }
}

struct Window: Sendable {
    static let week = 7 * 24 * 60
    let group: String
    let period: String
    let minutes: Int?
    let used: Double?
    let available: Int?
    let reset: Date?

    init?(_ group: String = "", minutes: Int?, label: String? = nil, used: Double?, available: Int? = nil, reset: Date? = nil) {
        guard used.map({ $0.isFinite && (0...100).contains($0) }) ?? false
                || (used == nil && (available ?? -1) >= 0) else { return nil }
        self.group = group
        self.minutes = minutes.flatMap { $0 > 0 ? $0 : nil }
        self.period = self.minutes.map(Self.periodName) ?? label ?? "额度"
        self.used = used
        self.available = available
        self.reset = reset
    }

    static func periodName(_ n: Int) -> String {
        if n == week { return "每周" }
        if n == 1440 { return "每天" }
        if n % 1440 == 0 { return "\(n / 1440) 天" }
        if n % 60 == 0 { return "\(n / 60) 小时" }
        return "\(n) 分钟"
    }

    func percent(_ mode:QuotaMode) -> Double? {
        used.map { mode == .used ? $0 : 100 - $0 }
    }

    func value(_ mode:QuotaMode) -> String {
        if let used {
            if used > 0 && used < 1 { return mode == .used ? "<1%" : ">99%" }
            if used > 99 && used < 100 { return mode == .used ? ">99%" : "<1%" }
            let rounded = Int(used.rounded())
            return "\(mode == .used ? rounded : 100 - rounded)%"
        }
        return "\(available ?? 0) 次"
    }

    func timeFraction(_ mode:QuotaMode, at now:Date) -> Double? {
        guard let minutes, let reset, reset > now else { return nil }
        let left = reset.timeIntervalSince(now)
        let length = Double(minutes) * 60
        guard left <= length else { return nil }
        let remaining = left / length
        return mode == .used ? 1 - remaining : remaining
    }

    func resetStamp(at now:Date, zone:TimeZone = .autoupdatingCurrent) -> String? {
        guard let reset, reset > now else { return nil }
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = zone
        let sameYear = calendar.isDate(reset,equalTo:now,toGranularity:.year)
        let year = sameYear ? "" : "\(calendar.component(.year,from:reset))年"
        return year + reset.formatted(.verbatim(
            "\(month:.defaultDigits)月\(day:.defaultDigits)日 \(weekday:.abbreviated) \(hour:.twoDigits(clock:.twentyFourHour,hourCycle:.zeroBased)):\(minute:.twoDigits)",
            locale:Locale(identifier:"zh_CN"),timeZone:zone,calendar:calendar))
    }

    func countdown(at now: Date) -> String? {
        guard let reset else { return nil }
        let seconds = reset.timeIntervalSince(now)
        guard seconds > 0 else { return "等待更新" }
        let total = Int(ceil(seconds / 60))
        let days = total / 1440, hours = (total / 60) % 24, mins = total % 60
        let parts: [String]
        if days > 0 {
            parts = ["\(days) 天", hours > 0 ? "\(hours) 小时" : ""]
        } else if hours > 0 {
            parts = ["\(hours) 小时", mins > 0 ? "\(mins) 分钟" : ""]
        } else {
            parts = ["\(mins) 分钟"]
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " ") + "后重置"
    }
}

struct Reading: Sendable {
    let plan: String?
    let windows: [Window]
    var email: String? = nil
    var identity: String? = nil
    var legacyIdentity: String? = nil
    var issue: ReadIssue? = nil
    var summary: Window? {
        windows.first(where: { $0.minutes == Window.week && $0.used != nil }) ?? windows.first { $0.used != nil }
    }
    func identifying(_ service:Provider, email raw:String?, workspace:String? = nil) -> Reading {
        guard let email = raw?.trimmingCharacters(in:.whitespacesAndNewlines), !email.isEmpty else { return self }
        // Keep existing Codex keys and separate the other services' local aliases.
        let prefix = service == .codex ? "" : service.tool + "\u{0}"
        let key = prefix + email.lowercased() + "\u{0}" + (workspace ?? "")
        var result = self
        result.email = email
        result.identity = Data(SHA256.hash(data:Data(key.utf8))).base64EncodedString()
        return result
    }

    static func failed(_ issue: ReadIssue) -> Self { .init(plan: nil, windows: [], issue: issue) }
}

enum Parse {
    static func object(_ data: Data) throws -> Object {
        guard let map = try JSONSerialization.jsonObject(with: data) as? Object else { throw ReadIssue.badData }
        return map
    }

    static func number(_ value: Any?) -> Double? {
        guard let v = value as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID() else { return nil }
        return v.doubleValue
    }

    static func codex(response:Object,limits:Object) -> Reading {
        guard let account = response["account"] as? Object else { return .failed(.signedOut) }
        var result = codex(account:account,limits:limits)
        // Workspace names can change or collide. Older clients do not always
        // return the user/workspace pair; retain their existing key in that case.
        guard let user = response["userId"] as? String, !user.isEmpty,
              let route = response["workspaceRouting"] as? Object,
              let workspace = route["chatgptAccountId"] as? String, !workspace.isEmpty else { return result }
        result.legacyIdentity = result.identity
        let key = "codex\u{0}" + user + "\u{0}" + workspace
        result.identity = Data(SHA256.hash(data:Data(key.utf8))).base64EncodedString()
        return result
    }

    static func codex(account: Object, limits: Object) -> Reading {
        let base = limits["rateLimits"] as? Object ?? [:]
        let primaryKey = base["limitId"] as? String ?? "codex"
        var pool = limits["rateLimitsByLimitId"] as? [String: Object] ?? [:]
        if pool.isEmpty && !base.isEmpty { pool[primaryKey] = base }
        let ordered = pool.keys.sorted { ($0 == "codex" ? 0 : 1, $0) < ($1 == "codex" ? 0 : 1, $1) }
        let plan = planName(pool["codex"]?["planType"] as? String) ?? planName(base["planType"] as? String)
            ?? planName(account["planType"] as? String)
        var windows: [Window] = []
        for id in ordered {
            guard let group = pool[id] else { continue }
            let title = id == "codex" ? "" : group["limitName"] as? String ?? id
            for k in ["primary","secondary"] {
                guard let data = group[k] as? Object else { continue }
                let reset = number(data["resetsAt"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
                if let w = Window(title, minutes: data["windowDurationMins"] as? Int,
                                  used: number(data["usedPercent"]), reset: reset) { windows.append(w) }
            }
        }
        return Reading(plan:plan,windows:windows,issue:windows.isEmpty ? .badData : nil)
            .identifying(.codex,email:account["email"] as? String,workspace:account["workspaceName"] as? String)
    }

    static func antigravityEmail(_ status:String) -> String? {
        status.split(whereSeparator: \.isWhitespace).first { $0.contains("@") }.map(String.init)
    }

    static func antigravity(_ data: Data) throws -> Reading {
        let obj = try object(data)
        guard let groups = obj["quota"] as? [String: Object] else { throw ReadIssue.badData }
        var windows: [Window] = []
        for (id, entry) in groups where entry["disabled"] as? Bool != true {
            let components = id.split(separator: "-")
            let unit = String(components.last ?? "")
            let minutes: Int?
            switch unit {
            case "weekly": minutes = Window.week
            case "daily": minutes = 1440
            default:
                if let n = Int(unit.dropLast()), (1...10000).contains(n), let suffix = unit.last,
                   let factor = ["h": 60, "m": 1, "d": 1440][String(suffix)] {
                    minutes = n * factor
                } else { minutes = nil }
            }
            let name = components.dropLast().joined(separator: "-")
            let group = ["gemini": "Gemini", "3p": "Claude / GPT"][name] ?? name
            let fraction = number(entry["remaining_fraction"])
            var date: Date?
            if let time = entry["reset_time"] as? String {
                date = try? Date(time, strategy: .iso8601)
                if date == nil { date = try? Date(time, strategy: .iso8601.time(includingFractionalSeconds: true)) }
            }
            if let w = Window(group, minutes: minutes, label: unit, used: fraction.map { (1 - $0) * 100 },
                              available: entry["remaining_amount"] as? Int, reset: date) { windows.append(w) }
        }
        windows.sort {
            func order(_ w: Window) -> (Int, String, Int, String) {
                (w.group == "Gemini" ? 0 : 1, w.group, w.minutes ?? Int.max, w.period)
            }
            return order($0) < order($1)
        }
        return Reading(plan: planName(obj["plan_tier"] as? String), windows: windows, issue: windows.isEmpty ? .badData : nil)
    }

    static func claude(auth: Object, usage: String, now: Date) -> Reading {
        var windows: [Window] = []
        for line in usage.components(separatedBy: .newlines) {
            guard let m = line.firstMatch(of: /^\s*Current (session|week)(?: \(([^)]+)\))?:\s*([0-9.]+)% used(?:.*?resets (.*))?\s*$/),
                  let used = Double(m.3) else { continue }
            let label = m.2.map(String.init) ?? ""
            let group = label.lowercased() == "all models" ? "" : label
            let minutes = m.1 == "session" ? 300 : Window.week
            let reset = m.4.flatMap { claudeReset(String($0), now: now, minutes: minutes) }
            if let w = Window(group, minutes: minutes, used: used, reset: reset) { windows.append(w) }
        }
        return Reading(plan: planName(auth["subscriptionType"] as? String), windows: windows, issue: windows.isEmpty ? .badData : nil)
            .identifying(.claude,email:auth["email"] as? String,workspace:auth["orgId"] as? String)
    }

    // Claude prints a local clock time without a year. Resolve the next occurrence in its own time zone.
    static func claudeReset(_ raw: String, now: Date, minutes: Int) -> Date? {
        let text = raw.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = text.firstMatch(of: /^(?:(\w+) (\d{1,2}) (?:at )?)?(\d{1,2})(?::(\d{2}))?\s*([ap]m)?(?: \(([^)]+)\))?$/) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        if let tz = parts.6 {
            guard let zone = TimeZone(identifier: String(tz)) else { return nil }
            cal.timeZone = zone
        }
        var c = DateComponents()
        if let mon = parts.1, let day = parts.2 {
            guard let month = cal.shortMonthSymbols.firstIndex(where: { $0.lowercased() == mon.lowercased() }) else { return nil }
            c.month = month + 1
            c.day = Int(day)
        }
        guard var hour = Int(parts.3) else { return nil }
        if let marker = parts.5 {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (marker == "pm" ? 12 : 0)
        }
        c.hour = hour
        c.minute = parts.4.flatMap { Int($0) } ?? 0
        c.second = 0
        guard let next = cal.nextDate(after: now, matching: c, matchingPolicy: .strict),
              next.timeIntervalSince(now) <= Double(minutes + 60) * 60 else { return nil }
        return next
    }
}
