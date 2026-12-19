import AppKit

struct MenuPreferences: Codable, Equatable {
    enum Style: String, Codable, CaseIterable {
        case both, number, ring
        var title: String {
            switch self {
            case .both: "圆环和数字"
            case .number: "仅数字"
            case .ring: "仅圆环"
            }
        }
    }

    struct Pin: Hashable, Codable {
        init(group:String,period:String) {
            self.group = group
            self.period = period
        }
        let group: String
        let period: String
        init(_ window: Window) {
            group = window.group
            period = window.period
        }
    }

    var style: Style = .both
    var mode: QuotaMode = .used
    var showLabel = true
    var showNames = false
    var showTimer = false
    var forecast = false
    // Missing account keys follow the live plan. An empty selection explicitly hides that account.
    var selected: [String: Set<Pin>] = [:]

    enum CodingKeys: String, CodingKey {
        case style, mode, showLabel = "showUsed", showNames, showTimer, forecast, selected
    }

    private static let key = "menuPreferences"
    static func load(_ defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey:key),
              let value = try? JSONDecoder().decode(Self.self, from:data) else { return .init() }
        return value
    }
    func save(_ defaults: UserDefaults) {
        if self == Self() { defaults.removeObject(forKey:Self.key) }
        else if let data = try? JSONEncoder().encode(self) { defaults.set(data,forKey:Self.key) }
    }
}

extension MenuPreferences {
    init(from decoder:Decoder) throws {
        let fields = try decoder.container(keyedBy:CodingKeys.self)
        style = try fields.decode(Style.self,forKey:.style)
        mode = try fields.decodeIfPresent(QuotaMode.self,forKey:.mode) ?? .used
        showLabel = try fields.decode(Bool.self,forKey:.showLabel)
        showNames = try fields.decode(Bool.self,forKey:.showNames)
        showTimer = try fields.decode(Bool.self,forKey:.showTimer)
        forecast = try fields.decode(Bool.self,forKey:.forecast)
        selected = try fields.decode([String:Set<Pin>].self,forKey:.selected)
    }
}

struct MenuEntry {
    let slot: Monitor.Slot
    let group: String
    let source: String
    let nickname: String?
    let period: String
    let window: Window?

    var name: String { slot.name(group:group,compact:false,nickname:nickname) }
    var shortAccount: String {
        guard let nickname else { return "#\(slot.index+1)" }
        return nickname.count > 5 ? String(nickname.prefix(4)) + "…" : nickname
    }

    var unit: String {
        period == "每周" ? "周" : period.replacingOccurrences(of:" 小时",with:"h")
    }

    func detail(at now: Date, mode:QuotaMode) -> String {
        let amount = window.map { mode.title + " " + $0.value(mode) } ?? "未读到额度"
        return [name,period,amount,window?.countdown(at:now),window?.resetStamp(at:now)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator:" · ")
    }

    func timer(at now: Date) -> String? {
        guard let end = window?.reset, end > now else { return nil }
        let mins = Int(ceil(end.timeIntervalSince(now)/60))
        if mins >= 1440 {
            let hours = mins%1440/60
            return "\(mins/1440)d" + (hours > 0 ? "\(hours)h" : "")
        }
        if mins >= 60 {
            return "\(mins/60)h" + (mins%60 > 0 ? "\(mins%60)m" : "")
        }
        return "\(mins)m"
    }
}

extension Monitor.Slot {
    var preferenceKey: String { "\(provider.tool).\(index)" }

    func name(group: String, compact: Bool, nickname:String?) -> String {
        switch provider {
        case .codex:
            let account = compact ? "Codex " + (nickname ?? "#\(index+1)") : "Codex · " + (nickname ?? title)
            return group.isEmpty ? account : account + " " + group
        case .claude, .agy:
            let service = provider == .claude ? "Claude" : "AG"
            let account = nickname.map { compact ? " " + $0 : " · " + $0 } ?? ""
            if compact {
                let groupLabel = group.replacingOccurrences(of:" / ",with:"/")
                return service + account + (groupLabel.isEmpty ? "" : "·" + groupLabel)
            }
            return provider.rawValue + account + (group.isEmpty ? "" : " · " + group)
        }
    }
}

struct MenuRow: Identifiable {
    let slot: Monitor.Slot
    let nickname: String?
    let group: String
    let periods: [String]
    var id: String { slot.preferenceKey + ":" + group }
    var title: String { slot.name(group:group,compact:false,nickname:nickname) }
}

extension Monitor {
    var menuSlots: [Slot] {
        Provider.allCases.flatMap { service in indices(service).map { Slot(service,$0) } }
    }

    private func menuAlias(_ slot:Slot) -> String? {
        nickname(slot) ?? (slot.provider != .codex && indices(slot.provider).count > 1 ? slot.title : nil)
    }

    func pins(for slot: Slot) -> Set<MenuPreferences.Pin> {
        if let custom = preferences.selected[slot.preferenceKey] { return custom }
        if slot.provider == .codex, let window = readings[slot]?.summary { return [.init(window)] }
        return []
    }

    func togglePin(_ pin: MenuPreferences.Pin, for slot: Slot) {
        var set = pins(for:slot)
        if !set.insert(pin).inserted { set.remove(pin) }
        preferences.selected[slot.preferenceKey] = set
    }

    func choices(for slot: Slot) -> [MenuPreferences.Pin] {
        var result = [MenuPreferences.Pin]()
        for w in visibleWindows(slot) where w.used != nil {
            let pin = MenuPreferences.Pin(w)
            if !result.contains(pin) { result.append(pin) }
        }
        // Keep unavailable selections removable. Never silently substitute another period.
        let missing = pins(for:slot).subtracting(result).sorted { ($0.group,$0.period) < ($1.group,$1.period) }
        return result + missing
    }

    var menuRows: [MenuRow] {
        menuSlots.flatMap { slot -> [MenuRow] in
            let options = choices(for:slot)
            let names = options.reduce(into:[String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
            let alias = menuAlias(slot)
            if names.isEmpty { return [MenuRow(slot:slot,nickname:alias,group:"",periods:[])] }
            return names.map { group in
                MenuRow(slot:slot,nickname:alias,group:group,periods:options.filter { $0.group == group }.map(\.period))
            }
        }
    }

    var entries: [MenuEntry] {
        menuSlots.flatMap { slot -> [MenuEntry] in
            guard !duplicate(slot) else { return [] }
            let selected = pins(for:slot)
            let alias = menuAlias(slot)
            if slot.provider == .codex && preferences.selected[slot.preferenceKey] == nil && selected.isEmpty {
                return [MenuEntry(slot:slot,group:"",source:slot.name(group:"",compact:true,nickname:alias),nickname:alias,period:"",window:nil)]
            }
            return choices(for:slot).filter(selected.contains).map { pin in
                let window = visibleWindows(slot).first { $0.used != nil && MenuPreferences.Pin($0) == pin }
                let single = slot.provider == .codex && indices(.codex).count == 1 && pin.group.isEmpty && alias == nil
                let source = single ? "Codex" : slot.name(group:pin.group,compact:true,nickname:alias)
                return MenuEntry(slot:slot,group:pin.group,source:source,nickname:alias,period:pin.period,window:window)
            }
        }
    }
}

@MainActor enum MenuArtwork {
    enum Part {
        case text(String, bold: Bool, size: CGFloat = 11.5, narrow:Bool = false)
        case ring(Double)
        case divider

        var attributed: NSAttributedString {
            guard case let .text(label,bold,size,narrow) = self else { return NSAttributedString(string:"") }
            let font: NSFont
            if narrow { font = .systemFont(ofSize:size,weight:bold ? .semibold : .medium,width:.condensed) }
            else if bold { font = .monospacedDigitSystemFont(ofSize:size,weight:.semibold) }
            else { font = .systemFont(ofSize:size,weight:.medium) }
            return NSAttributedString(string:label,attributes:[.font:font,.foregroundColor:NSColor.black])
        }
        var width: CGFloat {
            if case .ring = self { return 13 }
            if case .divider = self { return 1 }
            return ceil(attributed.size().width)
        }
        func draw(at x: CGFloat) {
            switch self {
            case .text:
                let text = attributed
                text.draw(at:NSPoint(x:x,y:round((20-text.size().height)/2)))
            case .divider:
                NSColor.black.withAlphaComponent(0.28).setFill()
                NSRect(x:x,y:4,width:1,height:12).fill()
            case .ring(let percent):
                NSColor.black.withAlphaComponent(0.30).setStroke()
                let track = NSBezierPath(ovalIn:NSRect(x:x+1,y:4.5,width:11,height:11))
                track.lineWidth = 2
                track.stroke()
                if percent > 0 {
                    NSColor.black.setStroke()
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter:NSPoint(x:x+6.5,y:10),radius:5.5,startAngle:90,endAngle:90-3.6*percent,clockwise:true)
                    arc.lineWidth = 2
                    arc.lineCapStyle = .round
                    arc.stroke()
                }
            }
        }
    }

    struct Layout {
        let parts: [(Part,CGFloat)]
        let width: CGFloat
        let visibleCount: Int
    }

    static func layout(_ entries:[MenuEntry], _ prefs:MenuPreferences, at now:Date, forecast:MenuForecast? = nil) -> Layout {
        let regular = arrange(entries,prefs,at:now,forecast:forecast?.text,compact:false)
        guard regular.visibleCount < entries.count else { return regular }
        let compact = arrange(entries,prefs,at:now,forecast:forecast?.brief,compact:true)
        return compact.visibleCount > regular.visibleCount ? compact : regular
    }

    // Keep the account label and cycle next to the reading.
    private static func label(_ entry:MenuEntry, after previous:MenuEntry?, compact:Bool) -> String {
        if compact && previous?.slot == entry.slot && previous?.group == entry.group && !entry.unit.isEmpty {
            return entry.unit
        }
        let suffix = entry.unit.isEmpty ? "" : (compact ? " " : "·") + entry.unit
        let shareCodex = compact && entry.slot.provider == .codex && previous?.slot.provider == .codex && entry.group.isEmpty
        let source = shareCodex ? entry.shortAccount : entry.source
        var name = String(source.prefix(22))
        while !name.isEmpty && Part.text(name + "…" + suffix,bold:false,narrow:compact).width > 116 {
            name.removeLast()
        }
        return name + (source == name ? "" : "…") + suffix
    }

    private static func arrange(_ entries:[MenuEntry], _ prefs:MenuPreferences, at now:Date,
                                forecast:String?, compact:Bool) -> Layout {
        let labels = prefs.showNames || entries.count > 1
        let sharedCycle = compact && entries.count > 1 && entries.allSatisfy {
            $0.slot.provider == .codex && $0.group.isEmpty && !$0.unit.isEmpty && $0.unit == entries.first?.unit
        }
        var items = [(Part,CGFloat)]()
        var x: CGFloat = 0
        var visible = 0
        func add(_ p:Part, gap:CGFloat) {
            if !items.isEmpty { x += gap }
            items.append((p,x))
            x += p.width
        }
        if let forecast { add(.text(forecast,bold:false,narrow:compact),gap:0) }
        if prefs.showLabel && !entries.isEmpty {
            add(.text(prefs.mode.title,bold:false,narrow:compact),gap:compact ? 7 : 10)
        }
        for (index,entry) in entries.enumerated() {
            let start = x, n = items.count
            var gap: CGFloat = index == 0 ? (compact ? 5 : 7) : 10
            if labels {
                let previous = index > 0 ? entries[index-1] : nil
                let text: String
                if sharedCycle {
                    text = (index == 0 ? "Codex " + entry.unit + " " : "") + entry.shortAccount
                } else {
                    text = label(entry,after:previous,compact:compact)
                }
                if compact, let previous {
                    if previous.slot == entry.slot && previous.group == entry.group { gap = 7 }
                    else { add(.divider,gap:5); gap = 5 }
                }
                add(.text(text,bold:false,narrow:compact),gap:gap)
                gap = compact ? 3 : 4
            }
            if prefs.style != .number, let percent = entry.window?.percent(prefs.mode) {
                add(.ring(percent),gap:gap)
                gap = compact ? 2 : (prefs.showTimer ? 3 : 4)
            }
            if prefs.style != .ring || entry.window == nil {
                add(.text(entry.window?.value(prefs.mode) ?? "—",bold:true,size:compact ? 11.5 : 12,narrow:compact),gap:gap)
            }
            if prefs.showTimer, let timer = entry.timer(at:now) {
                add(.text(timer,bold:false,size:10.5),gap:4)
            }
            let remaining = entries.count - index
            let suffix: Part = .text("+\(remaining - 1)",bold:true)
            let reserve: CGFloat = remaining > 1 ? suffix.width + 8 : 0
            if x + reserve > 322 {
                items.removeLast(items.count-n)
                x = start
                add(.text("+\(remaining)",bold:true),gap:8)
                break
            }
            visible += 1
        }
        return Layout(parts:items,width:x,visibleCount:visible)
    }

    static func image(_ entries:[MenuEntry], _ prefs:MenuPreferences, at now:Date, forecast:MenuForecast? = nil) -> NSImage {
        if entries.isEmpty && forecast == nil {
            return NSImage(systemSymbolName:"gauge.with.dots.needle.50percent",accessibilityDescription:"QuotaBar")!
        }
        let result = layout(entries,prefs,at:now,forecast:forecast)
        let parts = result.parts
        let image = NSImage(size:NSSize(width:result.width,height:20),flipped:false) { _ in
            for (part,offset) in parts { part.draw(at:offset) }
            return true
        }
        image.isTemplate = true
        return image
    }
}
