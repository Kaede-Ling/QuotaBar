import AppKit

struct MenuPreferences: Codable, Equatable {
    enum Style: String, Codable, CaseIterable {
        case numbered, both, number, ring
        var title: String {
            switch self {
            case .numbered: "编号环"
            case .both: "环和数字"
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

    enum Side: String, Codable, CaseIterable {
        case right, left
        var title: String { self == .right ? "从右扣" : "从左扣" }
        func clockwise(upper: Bool) -> Bool { upper == (self == .right) }
    }

    enum Palette: String, Codable, CaseIterable {
        case mono, gradient, bands
        var title: String {
            switch self {
            case .mono: "单色"
            case .gradient: "渐变"
            case .bands: "三档"
            }
        }
    }

    enum Tint: String, Codable, CaseIterable {
        case red, orange, yellow, green, cyan, blue, purple, pink
        var color: NSColor {
            switch self {
            case .red: .systemRed
            case .orange: .systemOrange
            case .yellow: .systemYellow
            case .green: .systemGreen
            case .cyan: .systemCyan
            case .blue: .systemBlue
            case .purple: .systemPurple
            case .pink: .systemPink
            }
        }
        var title: String {
            switch self {
            case .red: "红"
            case .orange: "橙"
            case .yellow: "黄"
            case .green: "绿"
            case .cyan: "青"
            case .blue: "蓝"
            case .purple: "紫"
            case .pink: "粉"
            }
        }
    }

    struct Rings: Codable, Equatable {
        var side: Side = .right
        var palette: Palette = .gradient
        var low: Tint = .red
        var medium: Tint = .orange
        var high: Tint = .green

        func color(remaining: Double) -> NSColor {
            switch palette {
            case .mono: return .black
            case .gradient:
                return NSColor(srgbRed: min(1, 2.05 - remaining/50),
                               green:min(0.82,0.12 + remaining/70),blue:0.08,alpha:1)
            case .bands:
                return (remaining < 25 ? low : remaining < 60 ? medium : high).color
            }
        }
    }

    var rings = Rings()
    var style: Style = .numbered
    var mode: QuotaMode = .remaining
    var showLabel = true
    var showNames = false
    var showTimer = false
    var forecast = false
    // Missing account keys follow the live plan. An empty selection explicitly hides that account.
    var selected: [String: Set<Pin>] = [:]

    enum CodingKeys: String, CodingKey {
        case rings, style, mode, showLabel = "showUsed", showNames, showTimer, forecast, selected
    }

    private static let key = "numberedMenuPreferences"
    static func load(_ defaults: UserDefaults) -> Self {
        if let data = defaults.data(forKey:key),
           let value = try? JSONDecoder().decode(Self.self,from:data) { return value }
        var initial = Self()
        if let data = defaults.data(forKey:"menuPreferences"),
           let legacy = try? JSONDecoder().decode(Self.self,from:data) {
            initial.selected = legacy.selected.filter { $0.key != "codex.0" }
            initial.forecast = legacy.forecast
        }
        return initial
    }
    func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data,forKey:Self.key) }
    }
}

extension MenuPreferences {
    init(from decoder:Decoder) throws {
        let fields = try decoder.container(keyedBy:CodingKeys.self)
        rings = try fields.decodeIfPresent(Rings.self,forKey:.rings) ?? Rings()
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

    var ordinal: Int = 1
    var active = false
    var name: String {
        let fallback = slot.provider == .codex ? (ordinal == 1 ? "主账号" : "账号 \(ordinal)") : nil
        return slot.name(group:group,compact:false,nickname:nickname ?? fallback)
    }
    var shortAccount: String {
        guard let nickname else { return "#\(ordinal)" }
        return nickname.count > 5 ? String(nickname.prefix(4)) + "…" : nickname
    }

    var unit: String {
        period == "每周" ? "周" : period.replacingOccurrences(of:" 小时",with:"h")
    }

    func detail(at now: Date, mode:QuotaMode) -> String {
        let amount = window.map { mode.title + " " + $0.value(mode) } ?? "未读到额度"
        let account = active ? name + "（当前）" : name
        return [account,period,amount,window?.countdown(at:now),window?.resetStamp(at:now)]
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
        services.flatMap { service in indices(service).map { Slot(service,$0) } }
    }

    private func menuAlias(_ slot:Slot) -> String? {
        if let name = nickname(slot) { return name }
        if slot.provider == .codex { return nil }
        return indices(slot.provider).count > 1 ? slot.title : nil
    }

    func pins(for slot: Slot) -> Set<MenuPreferences.Pin> {
        if let custom = preferences.selected[slot.preferenceKey] { return custom }
        if slot.provider == .codex && preferences.style == .numbered {
            let cycles = visibleWindows(slot).filter { $0.group.isEmpty && $0.used != nil }
            if !cycles.isEmpty { return Set(cycles.map(MenuPreferences.Pin.init)) }
        }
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
            let alias = menuAlias(slot) ?? (slot.provider == .codex ? accountTitle(slot) : nil)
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
                return [MenuEntry(slot:slot,group:"",source:slot.name(group:"",compact:true,nickname:alias),nickname:alias,period:"",window:nil,ordinal:number(slot),active:isCurrent(slot))]
            }
            return choices(for:slot).filter(selected.contains).map { pin in
                let window = visibleWindows(slot).first { $0.used != nil && MenuPreferences.Pin($0) == pin }
                let single = slot.provider == .codex && indices(.codex).count == 1 && pin.group.isEmpty && alias == nil
                let label = alias ?? (slot.provider == .codex ? "#\(number(slot))" : nil)
                let source = single ? "Codex" : slot.name(group:pin.group,compact:true,nickname:label)
                return MenuEntry(slot:slot,group:pin.group,source:source,nickname:alias,period:pin.period,window:window,ordinal:number(slot),active:isCurrent(slot))
            }
        }
    }
}

extension Provider {
    private static let symbols: [String:NSImage] = {
        var images = [String:NSImage]()
        for name in ["codex","claude","antigravity","antigravity-mono"] {
            let url = Bundle.main.url(forResource:name,withExtension:"svg")
                ?? URL(fileURLWithPath:"Resources/\(name).svg")
            images[name] = NSImage(contentsOf:url)
        }
        return images
    }()

    // Normalize the visible artwork to 18 pt, preserving each SVG's native aspect ratio.
    func symbol(monochrome: NSColor? = nil) -> NSImage {
        let name: String
        let size: CGFloat
        switch self {
        case .codex:
            name = "codex"
            size = 22
        case .claude:
            name = "claude"
            size = 19
        case .agy:
            name = monochrome == nil ? "antigravity" : "antigravity-mono"
            size = 24
        }
        let mark = Self.symbols[name]
        let tint = monochrome ?? (self == .codex ? NSColor.systemBlue : nil)
        return NSImage(size:NSSize(width:20,height:20),flipped:false) { _ in
            guard let mark else { return false }
            let inset = (20 - size) / 2
            let bounds = NSRect(x:inset,y:inset,width:size,height:size)
            mark.draw(in:bounds)
            if let tint {
                tint.setFill()
                bounds.fill(using:.sourceAtop)
            }
            return true
        }
    }
}

@MainActor enum MenuArtwork {
    enum Part {
        case text(String, bold: Bool, size: CGFloat = 11.5, narrow:Bool = false)
        case ring(Double)
        case provider(Provider)
        case account(Int, [Double?], Bool)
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
            if case .provider = self { return 18 }
            if case .account = self { return 21 }
            if case .ring = self { return 13 }
            if case .divider = self { return 1 }
            return ceil(attributed.size().width)
        }
        func draw(at x: CGFloat, preferences: MenuPreferences, amount: Double?) {
            let settings = preferences.rings
            let ink: NSColor = settings.palette == .mono ? .black : .labelColor
            switch self {
            case .text:
                let text = NSMutableAttributedString(attributedString:attributed)
                text.addAttribute(.foregroundColor,value:amount.map(settings.color) ?? ink,range:NSRange(location:0,length:text.length))
                text.draw(at:NSPoint(x:x,y:round((20-text.size().height)/2)))
            case .provider(let service):
                service.symbol(monochrome:ink).draw(in:NSRect(x:x,y:1,width:18,height:18))
            case .divider:
                ink.withAlphaComponent(0.28).setFill()
                NSRect(x:x,y:4,width:1,height:12).fill()
            case let .account(number, values, active):
                let opacity: CGFloat = active ? 1 : 0.68
                let center = NSPoint(x:x+10.5,y:10)
                // A short upper arc and a longer lower arc share the same center.
                let gap: CGFloat = values.count == 2 ? 32 : min(20,90/CGFloat(values.count))
                let spans: [CGFloat] = values.count == 2 ? [104,192] :
                    Array(repeating:360 / CGFloat(values.count) - gap,count:values.count)
                var angle: CGFloat = 90 + spans[0]/2
                for (index, pair) in zip(spans,values).enumerated() {
                    let (span,value) = pair
                    let clockwise = settings.side.clockwise(upper:index == 0)
                    let start = clockwise ? angle : angle - span
                    let tint = value.map { settings.color(remaining:preferences.mode == .remaining ? $0 : 100 - $0) } ?? ink
                    func stroke(_ length: CGFloat, alpha: CGFloat) {
                        let arc = NSBezierPath()
                        arc.appendArc(withCenter:center,radius:8.55,startAngle:start,
                                      endAngle:start + (clockwise ? -length : length),clockwise:clockwise)
                        arc.lineWidth = active ? 2.45 : 1.55
                        arc.lineCapStyle = .round
                        tint.withAlphaComponent(alpha * opacity).setStroke()
                        arc.stroke()
                    }
                    stroke(span,alpha:value == nil ? 0.15 : settings.palette == .mono ? 0.24 : 0.42)
                    if let value, value > 0 { stroke(span*value/100,alpha:1) }
                    angle -= span + gap
                }
                let digits = String(number)
                let font = NSFont.monospacedDigitSystemFont(ofSize:min(11,19/CGFloat(digits.count)),weight:.bold)
                let label = NSAttributedString(string:digits,attributes:[.font:font,.foregroundColor:ink.withAlphaComponent(opacity)])
                label.draw(at:NSPoint(x:center.x-label.size().width/2,y:center.y-label.size().height/2))
            case .ring(let percent):
                let tint = amount.map(settings.color) ?? ink
                tint.withAlphaComponent(settings.palette == .mono ? 0.30 : 0.42).setStroke()
                let track = NSBezierPath(ovalIn:NSRect(x:x+1,y:4.5,width:11,height:11))
                track.lineWidth = 2
                track.stroke()
                if percent > 0 {
                    tint.setStroke()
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
        var remainingByPart: [Int:Double] = [:]
    }

    static func layout(_ entries:[MenuEntry], _ prefs:MenuPreferences, at now:Date, forecast:MenuForecast? = nil) -> Layout {
        if prefs.style == .numbered {
            var parts = [(Part,CGFloat)]()
            var width: CGFloat = 0
            var visible = 0
            func append(_ part: Part, gap: CGFloat) {
                if !parts.isEmpty { width += gap }
                parts.append((part,width))
                width += part.width
            }
            if let forecast { append(.text(forecast.brief,bold:false),gap:0) }
            var previous: Provider?
            var seen = Set<String>()
            for entry in entries {
                let service = entry.slot.provider
                let key = entry.slot.preferenceKey + ":" + entry.group
                guard seen.insert(key).inserted else { continue }
                let cycles = entries.filter { $0.slot == entry.slot && $0.group == entry.group }.sorted {
                    ($0.window?.minutes ?? Int.max) < ($1.window?.minutes ?? Int.max)
                }
                let showProvider = service != previous
                let symbol = Part.provider(service)
                let group = service == .agy && entry.group == "Gemini" ? "" : entry.group
                let label = Part.text(group == "Claude / GPT" ? "C/G" : String(group.prefix(5)),bold:true,size:9)
                let extra = (showProvider ? symbol.width + 8 : 0) + (group.isEmpty ? 0 : label.width + 3)
                guard width + extra + 24 <= 290 else { break }
                if showProvider { append(symbol,gap:8) }
                if !group.isEmpty { append(label,gap:3) }
                append(.account(entry.ordinal,cycles.map { $0.window?.percent(prefs.mode) },entry.active),gap:3)
                visible += cycles.count
                previous = service
            }
            if visible < entries.count {
                let more = Part.text("+\(entries.count-visible)",bold:true)
                parts.append((more,width+3))
                width += more.width+3
            }
            return Layout(parts:parts,width:width,visibleCount:visible)
        }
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
        var amounts = [Int:Double]()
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
                amounts[items.count] = entry.window?.percent(.remaining)
                add(.ring(percent),gap:gap)
                gap = compact ? 2 : (prefs.showTimer ? 3 : 4)
            }
            if prefs.style != .ring || entry.window == nil {
                amounts[items.count] = entry.window?.percent(.remaining)
                add(.text(entry.window?.value(prefs.mode) ?? "—",bold:true,size:compact ? 11.5 : 12,narrow:compact),gap:gap)
            }
            if prefs.showTimer, let timer = entry.timer(at:now) {
                add(.text(timer,bold:false,size:10.5),gap:4)
            }
            let remaining = entries.count - index
            let suffix: Part = .text("+\(remaining - 1)",bold:true)
            let reserve: CGFloat = remaining > 1 ? suffix.width + 8 : 0
            if x + reserve > 322 {
                amounts[n] = nil
                items.removeLast(items.count-n)
                x = start
                add(.text("+\(remaining)",bold:true),gap:8)
                break
            }
            visible += 1
        }
        return Layout(parts:items,width:x,visibleCount:visible,remainingByPart:amounts)
    }

    static func image(_ entries:[MenuEntry], _ prefs:MenuPreferences, at now:Date, forecast:MenuForecast? = nil) -> NSImage {
        if entries.isEmpty && forecast == nil {
            return NSImage(systemSymbolName:"gauge.with.dots.needle.50percent",accessibilityDescription:"QuotaBar")!
        }
        let result = layout(entries,prefs,at:now,forecast:forecast)
        let parts = result.parts
        let image = NSImage(size:NSSize(width:result.width,height:20),flipped:false) { _ in
            for (i,pair) in parts.enumerated() {
                pair.0.draw(at:pair.1,preferences:prefs,amount:result.remainingByPart[i])
            }
            return true
        }
        image.isTemplate = prefs.rings.palette == .mono
        return image
    }
}
