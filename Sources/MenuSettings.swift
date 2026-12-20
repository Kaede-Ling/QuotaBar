import SwiftUI

struct MenuSettings: View {
    @ObservedObject var model: Monitor
    let ink: Color
    let muted: Color
    let line: Color
    let blue: Color

    @Environment(\.colorScheme) private var scheme

    private static let rowHeight: CGFloat = 34
    private static let listLimit: CGFloat = 204
    private static let modeHeight: CGFloat = 42

    private static func quotaHeight(_ row: MenuRow) -> CGFloat {
        rowHeight * CGFloat(max(1,(row.periods.count + 1) / 2))
    }

    static func height(for model: Monitor) -> CGFloat {
        let list = model.menuRows.reduce(CGFloat(0)) { $0 + quotaHeight($1) }
        return 322 + modeHeight + min(list,listLimit) + (model.permissionNeeded ? 26 : 0)
    }

    private var preview: some View {
        let entries = model.entries
        let labels = model.menuDetails(entries)
        let image = MenuArtwork.image(entries,model.preferences,at:model.now,forecast:model.menuForecast,whiteIcons:scheme == .dark)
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
                HStack(alignment:.firstTextBaseline,spacing:6) {
                    Text(verbatim:row.label.name)
                    if let number = row.label.number {
                        Text(verbatim:number).font(.system(size:11.5,weight:.medium))
                            .foregroundStyle(ink.opacity(0.65)).fixedSize()
                    }
                }
                if !row.group.isEmpty {
                    Text(verbatim:row.group).font(.system(size:11.5)).foregroundStyle(muted)
                }
            }.lineLimit(1).minimumScaleFactor(0.86).help(row.title)
            Spacer(minLength:0)
            if row.periods.isEmpty {
                Text(model.busy.contains(row.slot) ? "查询中" : "暂无读数")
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
                Segments(options:QuotaMode.allCases,value:$model.preferences.mode,title:\.title,ink:ink,muted:muted,blue:blue)
                    .frame(width:170)
            }.frame(height:Self.modeHeight,alignment:.top)
            Segments(options:MenuPreferences.Style.allCases,value:$model.preferences.style,title:\.title,ink:ink,muted:muted,blue:blue)
            HStack(spacing:0) {
                Toggle("显示“" + model.preferences.mode.title + "”",isOn:$model.preferences.showLabel)
                Spacer()
                Toggle("显示称呼",isOn:$model.preferences.showNames)
                    .help("在菜单栏的账号编号旁显示称呼。")
                Spacer()
                Toggle("重置倒计时",isOn:$model.preferences.showTimer)
            }.toggleStyle(.checkbox).frame(height:48)
            Rectangle().fill(line).frame(height:0.5)
            HStack {
                Text("菜单栏项目").font(.system(size:13,weight:.semibold))
                Spacer()
                Button("恢复默认") { model.preferences = MenuPreferences() }
                    .buttonStyle(.plain).foregroundStyle(blue)
                    .disabled(model.preferences == MenuPreferences())
            }.frame(height:40)
            if listHeight > Self.listLimit {
                ScrollView { LazyVStack(spacing:0) { list } }.frame(height:Self.listLimit)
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

struct Segments<T:Hashable>:View {
    let options:[T]
    @Binding var value:T
    let title:KeyPath<T,String>
    let ink, muted, blue:Color
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body:some View {
        GlassEffectContainer(spacing:0) {
            HStack(spacing:0) {
                ForEach(options,id:\.self) { option in
                    let selected = value == option
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration:0.22)) {
                            value = option
                        }
                    } label: {
                        Text(option[keyPath:title])
                            .fontWeight(selected ? .semibold : .regular)
                            .foregroundStyle(selected ? ink : muted)
                            .frame(maxWidth:.infinity).frame(height:26)
                            .glassEffect(selected ? .clear.tint(blue.opacity(0.12)).interactive() : .identity,
                                         in:.rect(cornerRadius:8))
                            .glassEffectID(selected ? "active" : nil,in:selection)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(3).background(ink.opacity(0.055),in:.rect(cornerRadius:10))
    }
}
