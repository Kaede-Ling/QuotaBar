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

    var style: Style = .ring
    var mode: QuotaMode = .used
    var showLabel = false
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
    let nickname: String?
    let period: String
    let window: Window?
    var current = false

    var shortAccount: String {
        guard let nickname else { return slot.isClient ? "当前" : "#\(slot.index)" }
        return nickname.count > 5 ? String(nickname.prefix(4)) + "…" : nickname
    }

    var unit: String {
        period == "每周" ? "周" : period.replacingOccurrences(of:" 小时",with:"h")
    }

    func detail(at now: Date, mode:QuotaMode, numbered:Bool, arc:String? = nil) -> String {
        let amount = window.map { mode.title + " " + $0.value(mode) } ?? "未读到额度"
        let label = slot.menuLabel(nickname,numbered:numbered)
        return [label.title,group,arc,period,amount,window?.countdown(at:now),window?.resetStamp(at:now)]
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

    func menuLabel(_ nickname:String?,numbered:Bool) -> MenuAccountLabel {
        let name = (nickname ?? (isClient && numbered ? title : nil)).map { provider.rawValue + " · " + $0 } ?? provider.rawValue
        return MenuAccountLabel(name:name,number:numbered && !isClient ? "#\(index)" : nil)
    }
}

struct MenuAccountLabel {
    let name: String
    let number: String?
    var title: String { [name,number].compactMap { $0 }.joined(separator:" ") }
}

struct MenuRow: Identifiable {
    let slot: Monitor.Slot
    let label: MenuAccountLabel
    let group: String
    let periods: [String]
    var id: String { slot.preferenceKey + ":" + group }
    var title: String { group.isEmpty ? label.title : label.title + " · " + group }
}

extension Monitor {
    private var menuSlots: [Slot] {
        Provider.allCases.flatMap { slots(for:$0) }.filter { !duplicate($0) }
    }

    // Count accounts before splitting them into model groups or quota periods.
    var numberedServices: Set<Provider> {
        Set(Dictionary(grouping:menuSlots,by:\.provider).filter { $0.value.count > 1 }.keys)
    }

    func pins(for slot: Slot) -> Set<MenuPreferences.Pin> {
        if let custom = preferences.selected[selectionKey(slot)] { return custom }
        if let reading = displayReading(slot), let first = reading.windows.first(where: { $0.used != nil }) {
            let pair = reading.windows.filter {
                $0.group == first.group && $0.used != nil && ($0.minutes == 300 || $0.minutes == Window.week)
            }
            return Set((pair.isEmpty ? [first] : pair).map(MenuPreferences.Pin.init))
        }
        return []
    }

    func togglePin(_ pin: MenuPreferences.Pin, for slot: Slot) {
        var set = pins(for:slot)
        if !set.insert(pin).inserted { set.remove(pin) }
        preferences.selected[selectionKey(slot)] = set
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
        let numbered = numberedServices
        return menuSlots.flatMap { slot -> [MenuRow] in
            let options = choices(for:slot)
            let names = options.reduce(into:[String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
            let label = slot.menuLabel(nickname(slot),numbered:numbered.contains(slot.provider))
            if names.isEmpty { return [MenuRow(slot:slot,label:label,group:"",periods:[])] }
            return names.map { group in
                MenuRow(slot:slot,label:label,group:group,periods:options.filter { $0.group == group }.map(\.period))
            }
        }
    }

    var entries: [MenuEntry] {
        menuSlots.flatMap { slot -> [MenuEntry] in
            let selected = pins(for:slot)
            let alias = nickname(slot)
            if preferences.selected[selectionKey(slot)] == nil && selected.isEmpty && displayReading(slot)?.issue != nil {
                return [MenuEntry(slot:slot,group:"",nickname:alias,period:"",window:nil,current:isCurrent(slot))]
            }
            return choices(for:slot).filter(selected.contains).map { pin in
                let window = visibleWindows(slot).first { $0.used != nil && MenuPreferences.Pin($0) == pin }
                return MenuEntry(slot:slot,group:pin.group,nickname:alias,period:pin.period,window:window,current:isCurrent(slot))
            }
        }
    }
}

@MainActor enum MenuArtwork {
    enum Part {
        case text(String, bold: Bool, size: CGFloat = 11.5, narrow:Bool = false)
        case icon(Provider, NSImage)
        case ring(Int,Double?)
        case split(Int,Double?,Double?)

        var attributed: NSAttributedString {
            guard case let .text(label,bold,size,narrow) = self else { return NSAttributedString(string:"") }
            let font: NSFont
            if narrow { font = .systemFont(ofSize:size,weight:bold ? .semibold : .medium,width:.condensed) }
            else if bold { font = .monospacedDigitSystemFont(ofSize:size,weight:.semibold) }
            else { font = .systemFont(ofSize:size,weight:.medium) }
            return NSAttributedString(string:label,attributes:[.font:font,.foregroundColor:NSColor.black])
        }
        var width: CGFloat {
            if case .icon(let p,_) = self { return p == .codex ? 22 : 17 }
            if case .ring = self { return 20 }
            if case .split = self { return 20 }
            return ceil(attributed.size().width)
        }
        func draw(at x: CGFloat) {
            switch self {
            case .text:
                let text = attributed
                text.draw(at:NSPoint(x:x,y:round((20-text.size().height)/2)))
            case .icon(_,let image):
                image.draw(in:NSRect(x:x,y:(20-width)/2,width:width,height:width))
            case .ring(let number,let percent):
                arc(x,start:90,length:360,percent:percent)
                drawAccount(number,x:x)
            case .split(let number,let short,let week):
                arc(x,start:142,length:104,percent:short)
                arc(x,start:8,length:196,percent:week)
                drawAccount(number,x:x)
            }
        }

        private func arc(_ x:CGFloat,start:CGFloat,length:CGFloat,percent:Double?) {
            func stroke(_ size:CGFloat,opacity:CGFloat,dashed:Bool = false) {
                guard size > 0 else { return }
                NSColor.black.withAlphaComponent(opacity).setStroke()
                let path = NSBezierPath()
                path.appendArc(withCenter:NSPoint(x:x+10,y:10),radius:9,startAngle:start,endAngle:start-size,clockwise:true)
                path.lineWidth = 1.8
                path.lineCapStyle = .round
                if dashed { path.setLineDash([0.8,3],count:2,phase:0) }
                path.stroke()
            }
            stroke(length,opacity:percent == nil ? 0.55 : 0.25,dashed:percent == nil)
            if let percent { stroke(length * percent/100,opacity:1) }
        }

        private func drawAccount(_ number:Int,x:CGFloat) {
            if number == 0 {
                NSColor.black.setFill()
                NSBezierPath(ovalIn:NSRect(x:x+7.5,y:7.5,width:5,height:5)).fill()
                return
            }
            guard number < 100 else { return }
            let size:CGFloat = number < 10 ? 11.5 : 9
            let font = NSFont.monospacedDigitSystemFont(ofSize:size,weight:.semibold)
            let text = NSAttributedString(string:String(number),attributes:[.font:font,.foregroundColor:NSColor.black])
            text.draw(at:NSPoint(x:x+10-text.size().width/2,y:10-text.size().height/2))
        }
    }

    struct Layout {
        let parts: [(Part,CGFloat)]
        let width: CGFloat
        let visibleCount: Int
        let accents: Set<CGFloat>

        func iconCenter(_ service:Provider) -> CGFloat? {
            for (part,x) in parts {
                if case .icon(let item,_) = part, item == service { return x + part.width/2 }
            }
            return nil
        }

        func service(at x:CGFloat) -> Provider? {
            for (part,start) in parts.reversed() where x >= start {
                if case .text(let text,true,_,_) = part, text.hasPrefix("+") { return nil }
                if case .icon(let service,_) = part { return service }
            }
            return nil
        }

        func image(whiteIcons:Bool, lifted:Provider? = nil) -> NSImage {
            guard !parts.isEmpty else {
                return NSImage(systemSymbolName:"gauge.with.dots.needle.50percent",accessibilityDescription:"QuotaBar")!
            }
            let template = accents.isEmpty
            let image = NSImage(size:NSSize(width:width,height:20),flipped:false) { _ in
                let ctx = NSGraphicsContext.current!.cgContext
                for (part,x) in parts {
                    let accent = accents.contains(x)
                    let rect = NSRect(x:x,y:-1,width:part.width,height:22)
                    ctx.beginTransparencyLayer(auxiliaryInfo:nil)
                    if case .icon(let service,_) = part, service == lifted {
                        let path = NSBezierPath()
                        path.move(to:.init(x:rect.midX-4.5,y:8))
                        path.line(to:.init(x:rect.midX,y:12.5))
                        path.line(to:.init(x:rect.midX+4.5,y:8))
                        path.lineCapStyle = .round
                        path.lineJoinStyle = .round
                        path.lineWidth = 1.6
                        NSColor.black.setStroke()
                        path.stroke()
                    } else {
                        part.draw(at:x)
                    }
                    if accent && whiteIcons {
                        ctx.saveGState()
                        ctx.setBlendMode(.sourceIn)
                        let gradient = CGGradient(colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!,
                            colorComponents:[228/255,245/255,1,1, 128/255,179/255,1,1],locations:nil,count:2)!
                        ctx.drawLinearGradient(gradient,start:.init(x:x+rect.width*0.25,y:15.5),
                            end:.init(x:x+rect.width*0.7,y:5.5),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
                        ctx.restoreGState()
                    } else if !template {
                        let blue = NSColor(srgbRed:25/255,green:85/255,blue:203/255,alpha:1)
                        (accent ? blue : whiteIcons ? NSColor.white : NSColor.black).setFill()
                        rect.fill(using:.sourceAtop)
                    }
                    ctx.endTransparencyLayer()
                }
                return true
            }
            image.isTemplate = template
            return image
        }
    }

    static func layout(_ entries:[MenuEntry], _ prefs:MenuPreferences, at now:Date, forecast:MenuForecast? = nil) -> Layout {
        let regular = arrange(entries,prefs,at:now,forecast:forecast?.text,compact:false)
        guard regular.visibleCount < entries.count else { return regular }
        let compact = arrange(entries,prefs,at:now,forecast:forecast?.brief,compact:true)
        return compact.visibleCount > regular.visibleCount ? compact : regular
    }

    // Only a five-hour and a weekly reading for the same account and model share a ring.
    static func groups(_ entries:[MenuEntry]) -> [[MenuEntry]] {
        var result = [[MenuEntry]]()
        var consumed = Set<Int>()
        for (i,a) in entries.enumerated() where !consumed.contains(i) {
            if (a.period == "5 小时" || a.period == "每周"),
               let j = entries.indices.dropFirst(i+1).first(where: { j in
                   let b = entries[j]
                   return !consumed.contains(j) && a.slot == b.slot && a.group == b.group &&
                       b.period == (a.period == "5 小时" ? "每周" : "5 小时")
               }) {
                consumed.insert(j)
                result.append(a.period == "5 小时" ? [a,entries[j]] : [entries[j],a])
            } else { result.append([a]) }
        }
        return result
    }

    private static func arrange(_ entries:[MenuEntry], _ prefs:MenuPreferences, at now:Date,
                                forecast:String?, compact:Bool) -> Layout {
        let groups = groups(entries)
        var items = [(Part,CGFloat)]()
        var x: CGFloat = 0
        var visible = 0
        var accents = Set<CGFloat>()
        func add(_ p:Part, gap:CGFloat,accent:Bool = false) {
            if !items.isEmpty { x += gap }
            if accent { accents.insert(x) }
            items.append((p,x))
            x += p.width
        }
        func label(_ text:String,gap:CGFloat,accent:Bool = false) {
            if !text.isEmpty { add(.text(text,bold:false,narrow:compact),gap:gap,accent:accent) }
        }
        if let forecast { label(forecast,gap:0) }
        if prefs.showLabel && !entries.isEmpty { label(prefs.mode.title,gap:7) }
        for (i,set) in groups.enumerated() {
            let start = x, n = items.count
            let entry = set[0], slot = entry.slot
            let previous = i == 0 ? nil : groups[i-1]
            let sameProvider = previous?.first?.slot.provider == slot.provider
            let sameGroup = sameProvider && previous?.first?.group == entry.group
            let showRing = prefs.style != .number
            let showValue = prefs.style != .ring
            if !sameProvider {
                add(.icon(slot.provider,ServiceIcons.image(slot.provider)),gap:compact ? 6 : 12)
            }
            if !sameGroup && !entry.group.isEmpty {
                let group = entry.group.replacingOccurrences(of:" / ",with:"/")
                label(String(group.prefix(compact ? 6 : 14)) + (group.count > (compact ? 6 : 14) ? "…" : ""),gap:4)
            }
            if !showRing || slot.index >= 100 { label(slot.isClient ? "当前" : "#\(slot.index)",gap:5,accent:entry.current) }
            if prefs.showNames && entry.nickname != nil && !compact { label(entry.shortAccount,gap:5) }
            if set.count == 1 && (!sameGroup || previous?.count != 1 || previous?.first?.unit != entry.unit) {
                label(entry.unit,gap:4)
            }
            if showRing {
                let value = entry.window?.percent(prefs.mode)
                if set.count == 2 {
                    add(.split(slot.index,value,set[1].window?.percent(prefs.mode)),gap:compact ? 3:5,accent:entry.current)
                } else {
                    add(.ring(slot.index,value),gap:compact ? 3:5,accent:entry.current)
                }
            }
            for item in set {
                let timer = prefs.showTimer ? item.timer(at:now) : nil
                if set.count == 2 && (showValue || timer != nil) { label(item.unit,gap:4) }
                if showValue {
                    add(.text(item.window?.value(prefs.mode) ?? "—",bold:true,size:compact ? 11.5:12,narrow:compact),gap:3,accent:entry.current && !showRing)
                }
                if let timer { add(.text(timer,bold:false,size:10.5),gap:3) }
            }
            let remaining = entries.count - visible - set.count
            let reserve: CGFloat = remaining > 0 ? Part.text("+\(remaining)",bold:true).width + 8 : 0
            if x + reserve > 322 {
                accents = accents.filter { $0 < start }
                items.removeLast(items.count-n)
                x = start
                add(.text("+\(entries.count-visible)",bold:true),gap:8)
                break
            }
            visible += set.count
        }
        return Layout(parts:items,width:x,visibleCount:visible,accents:accents)
    }

    static func image(_ entries:[MenuEntry], _ prefs:MenuPreferences, at now:Date, forecast:MenuForecast? = nil,
                      whiteIcons:Bool = false) -> NSImage {
        layout(entries,prefs,at:now,forecast:forecast).image(whiteIcons:whiteIcons)
    }
}
