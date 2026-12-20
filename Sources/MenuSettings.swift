import SwiftUI

struct MenuSettings: View {
    @ObservedObject var model: Monitor
    let ink: Color
    let muted: Color
    let line: Color
    let blue: Color

    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rowHeight: CGFloat = 34
    private static func listLimit(_ model: Monitor) -> CGFloat {
        model.preferences.style == .numbered ? 112 : 146
    }
    private static let modeHeight: CGFloat = 42

    private static func quotaHeight(_ row: MenuRow) -> CGFloat {
        rowHeight * CGFloat(max(1,(row.periods.count + 1) / 2))
    }

    static func height(for model: Monitor) -> CGFloat {
        let list = model.menuRows.reduce(CGFloat(0)) { $0 + quotaHeight($1) }
        let extra: CGFloat = (model.preferences.style == .numbered ? 76 : 38) + (model.preferences.rings.palette == .bands ? 38 : 0)
        return 362 + extra + modeHeight + min(list,listLimit(model)) + (model.permissionNeeded ? 26 : 0)
    }

    private func segments<T:Hashable>(_ options:[T],value:Binding<T>,title:KeyPath<T,String>,id:String) -> some View {
        GlassEffectContainer(spacing:0) {
            HStack(spacing:0) {
                ForEach(options,id:\.self) { option in
                    let selected = value.wrappedValue == option
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration:0.22)) {
                            value.wrappedValue = option
                        }
                    } label: {
                        Text(option[keyPath:title])
                            .fontWeight(selected ? .semibold : .regular)
                            .foregroundStyle(selected ? ink : muted)
                            .frame(maxWidth:.infinity).frame(height:26)
                            .glassEffect(selected ? .clear.tint(blue.opacity(0.12)).interactive() : .identity,
                                         in:.rect(cornerRadius:8))
                            .glassEffectID(selected ? id : nil,in:selection)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(3).background(ink.opacity(0.055),in:.rect(cornerRadius:10))
    }

    private var preview: some View {
        let entries = model.entries
        let labels = model.menuDetails(entries)
        let image = MenuArtwork.image(entries,model.preferences,at:model.now,forecast:model.menuForecast)
        return Image(nsImage:image).renderingMode(image.isTemplate ? .template : .original)
            .frame(maxWidth:.infinity).frame(height:48)
            .accessibilityLabel("菜单栏预览")
            .accessibilityValue(labels.joined(separator:"，"))
            .help(labels.isEmpty ? "仅显示 QuotaBar 图标" : labels.joined(separator:"\n"))
    }

    private func check(_ row: MenuRow, _ period: String) -> some View {
        let pin = MenuPreferences.Pin(group:row.group,period:period)
        let isOn = model.pins(for:row.slot).contains(pin)
        let w = model.visibleWindows(row.slot).first { $0.used != nil && MenuPreferences.Pin($0) == pin }
        let title = "\(row.title) · \(period)"
        return Toggle(period,isOn:Binding(get:{ isOn },set:{ value in
            if value != model.pins(for:row.slot).contains(pin) { model.togglePin(pin,for:row.slot) }
        }))
        .toggleStyle(.checkbox)
        .accessibilityLabel(title)
        .help(title + (w.map { " " + model.preferences.mode.title + " " + $0.value(model.preferences.mode) } ?? " 暂无读数"))
        .frame(width:68,alignment:.leading)
    }

    private func source(_ row: MenuRow) -> some View {
        HStack(spacing:4) {
            VStack(alignment:.leading,spacing:0) {
                if row.nickname != nil && !row.group.isEmpty {
                    Text(row.slot.name(group:"",compact:false,nickname:row.nickname))
                    Text(row.group).font(.system(size:11.5)).foregroundStyle(muted)
                } else { Text(row.title) }
            }.lineLimit(1).minimumScaleFactor(0.86).help(row.title)
            Spacer(minLength:0)
            if row.periods.isEmpty {
                Text(model.duplicate(row.slot) ? "账号重复" : model.busy.contains(row.slot) ? "查询中" : "暂无读数")
                    .font(.system(size:12)).foregroundStyle(muted)
            } else {
                VStack(alignment:.trailing,spacing:0) {
                    ForEach(0..<(row.periods.count+1)/2,id:\.self) { i in
                        let periods = Array(row.periods.dropFirst(i*2).prefix(2))
                        HStack(spacing:3) {
                            if periods == ["每周"] { Color.clear.frame(width:68) }
                            ForEach(periods,id:\.self) { period in check(row,period) }
                        }.frame(width:139,height:Self.rowHeight,alignment:.leading)
                    }
                }
            }
        }.frame(height:Self.quotaHeight(row))
    }

    private func tintMenu(_ range: String, _ value: Binding<MenuPreferences.Tint>) -> some View {
        HStack(spacing:3) {
            Circle().fill(Color(nsColor:value.wrappedValue.color)).frame(width:10,height:10)
            Menu {
                ForEach(MenuPreferences.Tint.allCases,id:\.self) { tint in
                    Button(tint.title + (tint == value.wrappedValue ? " ✓" : "")) { value.wrappedValue = tint }
                }
            } label: {
                Text(range + " " + value.wrappedValue.title).font(.system(size:11))
            }.menuStyle(.borderlessButton).fixedSize()
        }
    }

    private var ringSettings: some View {
        VStack(spacing:0) {
            if model.preferences.style == .numbered {
                HStack {
                    Text("扣减方向")
                    Spacer()
                    segments(MenuPreferences.Side.allCases,value:$model.preferences.rings.side,title:\.title,id:"side")
                        .frame(width:190)
                }.frame(height:38)
            }
            HStack {
                Text("剩余额度配色")
                Spacer()
                segments(MenuPreferences.Palette.allCases,value:$model.preferences.rings.palette,title:\.title,id:"palette")
                    .frame(width:190)
            }.frame(height:38)
            if model.preferences.rings.palette == .bands {
                HStack {
                    tintMenu("<25%",$model.preferences.rings.low)
                    tintMenu("25–59%",$model.preferences.rings.medium)
                    tintMenu("≥60%",$model.preferences.rings.high)
                }.frame(height:38)
            }
            if model.preferences.style == .numbered {
                VStack(spacing:3) {
                    Text("上弧为短周期，下弧为周额度 · 粗环为当前账号")
                    HStack(spacing:14) {
                        ForEach(Provider.allCases,id:\.self) { service in
                            HStack(spacing:4) {
                                Image(nsImage:service.symbol()).resizable().frame(width:14,height:14)
                                Text(service.rawValue)
                            }
                        }
                    }
                }.font(.system(size:11)).foregroundStyle(muted).frame(height:48)
            }
        }
    }

    var body: some View {
        let rows = model.menuRows
        let listHeight = rows.reduce(CGFloat(0)) { $0 + Self.quotaHeight($1) }
        let list = ForEach(rows) { source($0) }
        VStack(spacing:0) {
            HStack {
                Text("菜单栏设置").font(.system(size:16,weight:.bold))
                Spacer()
                Button("完成") { model.showingSettings = false }
                    .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(blue)
            }.frame(height:52)
            Rectangle().fill(line).frame(height:0.5)
            preview
            HStack {
                Text("额度显示").fontWeight(.semibold)
                Spacer()
                segments(QuotaMode.allCases,value:$model.preferences.mode,title:\.title,id:"mode")
                    .frame(width:170)
            }.frame(height:Self.modeHeight,alignment:.top)
            segments(MenuPreferences.Style.allCases,value:$model.preferences.style,title:\.title,id:"style")
            ringSettings
            if model.preferences.style != .numbered {
                HStack(spacing:0) {
                    Toggle("显示“" + model.preferences.mode.title + "”",isOn:$model.preferences.showLabel)
                    Spacer()
                    Toggle("单项也标注",isOn:$model.preferences.showNames)
                        .help("多项额度自动标注来源和周期。勾选后，只有一项时也显示标签。")
                    Spacer()
                    Toggle("重置倒计时",isOn:$model.preferences.showTimer)
                }.toggleStyle(.checkbox).frame(height:48)
            }
            HStack {
                Text("显示服务").fontWeight(.semibold)
                Spacer()
                ForEach([Provider.claude, .agy],id:\.self) { service in
                    Toggle(service.rawValue,isOn:Binding(get:{ !model.hiddenServices.contains(service) },set:{ enabled in
                        if enabled { model.hiddenServices.remove(service) }
                        else { model.hiddenServices.insert(service) }
                    }))
                }
            }.toggleStyle(.checkbox).frame(height:40)
            Rectangle().fill(line).frame(height:0.5)
            HStack {
                Text("菜单栏项目").font(.system(size:13,weight:.semibold))
                Spacer()
                Button("恢复默认") { model.preferences = MenuPreferences() }
                    .buttonStyle(.plain).foregroundStyle(blue)
                    .disabled(model.preferences == MenuPreferences())
            }.frame(height:40)
            if listHeight > Self.listLimit(model) {
                ScrollView { LazyVStack(spacing:0) { list } }.frame(height:Self.listLimit(model))
            } else { VStack(spacing:0) { list } }
            Color.clear.frame(height:12)
            Rectangle().fill(line).frame(height:1)
            HStack {
                Text("AIHOT 重置动态").fontWeight(.semibold)
                Spacer()
                Link("来源",destination:model.selected.resetPage)
                    .font(.system(size:12)).foregroundStyle(muted)
            }.frame(height:36)
            HStack {
                Toggle("菜单栏显示预告",isOn:$model.preferences.forecast)
                Spacer()
                Toggle("系统通知",isOn:Binding(get:{ model.notifications },set:{ model.setNotifications($0) }))
                    .disabled(model.requestingPermission)
                    .help("接收重置和发卡预告、预计时段开始及确认消息")
            }.toggleStyle(.checkbox).frame(height:30)
            if model.permissionNeeded {
                Text("请在系统设置的“通知”中允许 QuotaBar 发送通知")
                    .font(.system(size:12)).foregroundStyle(muted).frame(height:26)
            }
            Color.clear.frame(height:22)
        }
    }
}
