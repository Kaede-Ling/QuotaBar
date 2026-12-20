import SwiftUI

extension Color {
    init(rgb: Int) {
        self.init(.sRGB,red:Double(rgb>>16)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255,opacity:1)
    }
}

private struct TipBubble:Shape {
    var pointer:CGFloat
    func path(in r:CGRect) -> Path {
        let h=r.height-9
        let bubble=Path(roundedRect:CGRect(x:0,y:0,width:r.width,height:h),cornerRadius:13,style:.continuous)
        let x=pointer
        let base = max(17,min(r.width-17,x))
        var p=Path()
        p.move(to:.init(x:base-12,y:h-2))
        p.addCurve(to:.init(x:x-1.6,y:h+7),control1:.init(x:base-7,y:h-0.2),control2:.init(x:x-6,y:h+2.6))
        p.addQuadCurve(to:.init(x:x+1.6,y:h+7),control:.init(x:x,y:h+8.8))
        p.addCurve(to:.init(x:base+12,y:h-2),control1:.init(x:x+6,y:h+2.6),control2:.init(x:base+7,y:h-0.2))
        p.closeSubpath()
        return bubble.union(p)
    }
}

struct PanelView: View {
    @ObservedObject var model: Monitor
    var fillsWindow = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var forward = true
    @State private var hoveredNotice: String?
    @State private var hoveredAccount: Monitor.Slot?
    @State private var draftName = ""
    @FocusState private var editingName: Bool
    private static let headerHeight: CGFloat = 34
    static let transitionDuration = 0.23
    private var motion: Animation? { reduceMotion ? nil : .easeInOut(duration:Self.transitionDuration) }
    private var mode: QuotaMode { model.preferences.mode }
    private func pageTransition(from x:CGFloat) -> AnyTransition {
        if reduceMotion { return .identity }
        let fade = 0.065
        return .asymmetric(
            insertion:.offset(x:x).combined(with:.opacity)
                .animation(.easeOut(duration:Self.transitionDuration - fade).delay(fade)),
            removal:.opacity.animation(.easeOut(duration:fade)))
    }
    static let width: CGFloat = 366
    static let cornerRadius: CGFloat = 25
    private let outline = RoundedRectangle(cornerRadius:PanelView.cornerRadius,style:.continuous)
    var dark: Bool { scheme == .dark }
    var ink: Color { dark ? .white : Color(rgb:0x141526) }
    var muted: Color { ink.opacity(dark ? 0.94 : 0.87) }
    var line: Color { ink.opacity(dark ? 0.2 : 0.13) }
    var blue: Color { Color(rgb: dark ? 0x85E5FF : 0x0354C7) }
    func accent(_ value: Double) -> Color {
        value > 75 ? Color(rgb:dark ? 0xFFCE70 : 0xF88C1E) : blue
    }
    var widest: String {
        model.slots.flatMap(model.visibleWindows).filter { $0.used != nil }.map { $0.value(mode) }.max(by: { $0.count < $1.count }) ?? "0%"
    }
    private var hintTarget: (Monitor.Slot,Int)? {
        guard model.showTimeHint, !model.showUpgradeNotice else { return nil }
        for slot in model.visibleSlots {
            if let i = model.visibleWindows(slot).firstIndex(where:{
                $0.used != nil && $0.timeFraction(mode,at:model.now) != nil
            }) { return (slot,i) }
        }
        return nil
    }

    private var missing: Bool { model.missingTool.contains(model.selected) }
    private var hasAccounts: Bool { !model.slots.isEmpty }
    private static let hintHeight: CGFloat = 49
    private static let upgradeHeight: CGFloat = 48
    var rowsHeight: CGFloat {
        let header = CGFloat(model.activeNotices.count) * Self.noticeHeight
            + (model.showUpgradeNotice ? Self.upgradeHeight : 0)
        if missing || !hasAccounts { return header + 134 }
        return header + (hintTarget == nil ? 0 : Self.hintHeight) + model.visibleSlots.map { slot in
            let windows = model.visibleWindows(slot)
            if windows.isEmpty { return CGFloat(82) }
            return windows.reduce(slot.provider == .codex ? 0 : Self.headerHeight) { $0 + Self.rowHeight($1) }
        }.reduce(0,+)
    }
    static func rowHeight(_ w: Window) -> CGFloat {
        if w.used == nil { return w.reset == nil ? 48 : 65 }
        return w.reset == nil ? 66 : 95
    }
    var height: CGFloat { model.showingSettings ? MenuSettings.height(for:model) : min(rowsHeight, 510) + 104 }
    private var tabs:some View {
        HStack {
            Text(model.selected.rawValue)
                .font(.system(size:18,weight:.bold))
            Spacer()
            HStack(spacing:2) {
                ForEach(Provider.allCases,id:\.self) { item in
                    let active = item == model.selected
                    let size:CGFloat = item == .codex ? 23:18
                    Button {
                        guard !active else { return }
                        forward = Provider.allCases.prefix(while:{ $0 != item }).contains(model.selected)
                        model.selected = item
                    } label: {
                        Image(nsImage:ServiceIcons.image(item,dark:dark))
                            .resizable().scaledToFit().frame(width:size,height:size)
                            .frame(width:43,height:28)
                            .background {
                                if active {
                                    RoundedRectangle(cornerRadius:10,style:.continuous)
                                        .fill(dark ? Color.white.opacity(0.20):Color.white.opacity(0.88))
                                        .shadow(color:.black.opacity(0.15),radius:2,y:1)
                                }
                            }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(item.rawValue)
                        .accessibilityLabel(Text(verbatim:item.rawValue))
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
            }.padding(3)
             .background(ink.opacity(dark ? 0.1:0.09),in:RoundedRectangle(cornerRadius:14,style:.continuous))
        }.frame(height:54)
    }

    private func value(_ w: Window, widest:String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:4) {
            if let used = w.used {
                Text(mode.title).font(.system(size:13,weight:.medium)).foregroundStyle(muted)
                    .overlay(alignment:.leading) {
                        Circle().fill(accent(used)).frame(width:6,height:6).offset(x:-11)
                    }.padding(.leading,11)
                Text(widest).hidden().overlay(alignment:.trailing) { Text(w.value(mode)) }
                    .font(.system(size:15,weight:.bold,design:.rounded)).monospacedDigit()
            } else {
                Text("可用").font(.system(size:13,weight:.medium)).foregroundStyle(muted)
                Text(w.value(mode)).font(.system(size:15,weight:.bold)).monospacedDigit()
            }
        }.fixedSize()
    }

    @ViewBuilder private func resetLine(_ w:Window) -> some View {
        if let countdown = w.countdown(at:model.now) {
            HStack(alignment:.firstTextBaseline,spacing:6) {
                Text(countdown)
                Spacer(minLength:0)
                if let stamp = w.resetStamp(at:model.now) {
                    Text(verbatim:stamp).accessibilityLabel("重置时间 " + stamp)
                }
            }
            .font(.system(size:12,weight:.medium)).monospacedDigit().foregroundStyle(muted)
            .lineLimit(1).minimumScaleFactor(0.85)
            .accessibilityElement(children:.combine)
        }
    }

    private func timeExplanation(_ w:Window) -> String? {
        guard let fraction = w.timeFraction(mode,at:model.now) else { return nil }
        let period = w.minutes == Window.week ? "本周" : "本周期"
        let value = fraction*100
        let percent = value > 0 && value < 1 ? "<1%" : value > 99 && value < 100 ? ">99%" : "\(Int(value.rounded()))%"
        return "竖线表示时间进度，" + period + (mode == .remaining ? "还剩 " : "已过 ") + percent
    }

    private func hint(_ w: Window) -> some View {
        GeometryReader { geo in
            if let fraction = w.timeFraction(mode,at:model.now), let text = timeExplanation(w) {
                let width = geo.size.width
                let box = min(width, 284)
                let x = width * fraction
                let start = max(-11,min(width-box+11,x-box/2))
                HStack(spacing:6) {
                    Image(systemName:"clock").foregroundStyle(blue)
                    Text(text).lineLimit(1).minimumScaleFactor(0.88)
                    Spacer(minLength:0)
                    Button { model.dismissTimeHint() } label: {
                        Image(systemName:"xmark").font(.system(size:10,weight:.semibold))
                            .frame(width:24,height:30).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("关闭时间提示")
                }.font(.system(size:12.5,weight:.medium))
                    .padding(.leading,11).padding(.trailing,4).frame(width:box,height:34).padding(.bottom,9)
                    .background(TipBubble(pointer:x-start).fill(dark ? Color(rgb:0x3d4050) : .white)
                        .shadow(color:.black.opacity(dark ? 0.38:0.16),radius:5,y:1))
                    .offset(x:start)
            }
        }.frame(height:Self.hintHeight-5)
    }

    private func bar(_ w: Window, percent:Double, color:Color) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            VStack(spacing:4) {
                Capsule().fill(ink.opacity(dark ? 0.22 : 0.105)).frame(width:width,height:6)
                    .overlay(alignment:.leading) {
                        Capsule().fill(color).frame(width:width * CGFloat(percent) / 100)
                    }
                    .overlay(alignment:.leading) {
                        if let fraction = w.timeFraction(mode,at:model.now) {
                            let x = max(1,min(width-1,(width * CGFloat(fraction) * 2).rounded(.down)/2+0.25))
                            Capsule().fill(dark ? .white : Color(rgb:0x333651)).frame(width:1.5,height:18)
                                .offset(x:x - 0.75)
                        }
                    }.frame(height:18)
                resetLine(w)
            }
        }.frame(height:w.reset == nil ? 18 : 43)
        .help([timeExplanation(w),w.resetStamp(at:model.now).map { "重置时间 " + $0 }]
            .compactMap { $0 }.joined(separator:"\n"))
        .accessibilityLabel(Text(timeExplanation(w) ?? w.period))
    }

    private func accountName(_ slot:Monitor.Slot) -> some View {
        let title = model.nickname(slot) ?? slot.title
        let editable = model.readings[slot]?.identity != nil
        return Button {
            draftName = model.nickname(slot) ?? ""
            model.editingAccount = slot
        } label: {
            HStack(spacing:5) {
                Text(verbatim:title).font(.system(size:15,weight:.semibold)).lineLimit(1)
                if editable {
                    Image(systemName:"pencil").font(.system(size:12,weight:.medium))
                        .foregroundStyle(hoveredAccount == slot ? blue : ink.opacity(dark ? 0.6 : 0.46))
                }
            }.frame(height:21).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!editable)
            .onHover { inside in
                if inside { hoveredAccount = slot }
                else if hoveredAccount == slot { hoveredAccount = nil }
            }
            .accessibilityLabel(Text(verbatim:editable ? "编辑称呼，" + title : title))
            .help(Text(verbatim:model.readings[slot]?.email ?? title))
    }

    private func nameEditor(_ slot:Monitor.Slot) -> some View {
        HStack(spacing:6) {
            TextField(slot.title,text:$draftName)
                .textFieldStyle(.roundedBorder).controlSize(.small).padding(.horizontal,3)
                .frame(height:21)
                .accessibilityLabel("账号称呼")
                .focused($editingName)
                .onAppear { editingName = true }
                .onSubmit { model.rename(slot,to:draftName) }
                .onExitCommand { model.editingAccount = nil }
            Button { model.editingAccount = nil } label: {
                Image(systemName:"xmark").frame(width:20,height:22)
            }.accessibilityLabel("取消").help("取消")
            Button { model.rename(slot,to:draftName) } label: {
                Image(systemName:"checkmark").foregroundStyle(blue).frame(width:20,height:22)
            }.accessibilityLabel("保存称呼").help("保存称呼")
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func accountHeader(_ slot:Monitor.Slot) -> some View {
        if model.editingAccount == slot {
            nameEditor(slot)
        } else {
            accountName(slot)
            if let plan = model.readings[slot]?.plan {
                Text(plan).lineLimit(1).foregroundStyle(muted).help(plan)
            }
            Spacer(minLength:0)
        }
    }

    private func row(_ w: Window, slot: Monitor.Slot, first: Bool, showHint:Bool, widest:String) -> some View {
        let codex = slot.provider == .codex
        let editing = codex && first && model.editingAccount == slot
        return VStack(spacing:5) {
            HStack(alignment:.firstTextBaseline,spacing:6) {
                if editing {
                    nameEditor(slot)
                } else if codex {
                    if first { accountName(slot) }
                    let extra = [first ? model.readings[slot]?.plan : nil, w.group.isEmpty ? nil : w.group, w.period]
                        .compactMap { $0 }.joined(separator:" · ")
                    Text(extra).font(.system(size:13)).foregroundStyle(ink.opacity(dark ? 0.82 : 0.72))
                        .help(extra).layoutPriority(1)
                } else {
                    Text(w.group.isEmpty ? w.period : w.group).font(.system(size:15,weight:.semibold))
                    if !w.group.isEmpty { Text(w.period).foregroundStyle(muted).fixedSize() }
                }
                Spacer(minLength:3)
                value(w,widest:widest)
            }.lineLimit(1).minimumScaleFactor(0.88).frame(height:21)
            if showHint { hint(w) }
            if let used = w.used, let percent = w.percent(mode) { bar(w,percent:percent,color:accent(used)) }
            else { resetLine(w) }
        }.frame(height:Self.rowHeight(w) + (showHint ? Self.hintHeight : 0))
            .accessibilityElement(children:codex && first ? .contain : .combine)
    }

    private static let noticeHeight: CGFloat = 76
    private static let noticeGap: CGFloat = 11

    private func resetCard(_ item: ResetNotice) -> some View {
        let shape = RoundedRectangle(cornerRadius:15,style:.continuous)
        let credit = item.event.type == "reset_credit"
        let hovered = hoveredNotice == item.id
        let tint = credit ? (dark ? Color(rgb:0xD1BFFF) : Color(rgb:0x7445CA)) : blue
        return Button {
            NSWorkspace.shared.open(item.provider.resetPage)
        } label: {
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:5) {
                    Image(systemName:credit ? "ticket.fill" : "bell.badge.fill")
                        .font(.system(size:13,weight:.semibold))
                        .foregroundStyle(tint)
                    Text(item.title).font(.system(size:12.5,weight:.semibold))
                    Spacer(minLength:3)
                    HStack(spacing:3) {
                        if (model.resets[item.provider]?.failures ?? 0) > 0 { Text("更新失败 ·") }
                        Text("AIHOT")
                        Image(systemName:"arrow.up.right").font(.system(size:10,weight:.semibold))
                    }.font(.system(size:11,weight:.medium)).foregroundStyle(hovered ? tint : muted)
                }
                HStack(alignment:.firstTextBaseline,spacing:5) {
                    Text(item.event.timing(item.phase,now:model.now))
                        .font(.system(size:15,weight:.semibold)).monospacedDigit()
                    Spacer(minLength:0)
                    if item.phase == .announced, let start = item.event.estimate?.from, start > model.now {
                        let minutes = Int(ceil(start.timeIntervalSince(model.now)/60))
                        let hours = minutes/60
                        let left = hours > 0 ? "\(hours) 小时" + (minutes%60 == 0 ? "" : " \(minutes%60) 分") : "\(minutes) 分钟"
                        Text(left + "后开始").font(.system(size:11.5)).foregroundStyle(muted)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
                .lineLimit(1).minimumScaleFactor(0.86)
                .padding(.horizontal,13)
                .frame(height:Self.noticeHeight - Self.noticeGap)
                .contentShape(shape)
                // Keep the notice distinct without refracting the same backdrop twice.
                .background(tint.mix(with:dark ? .black : .white,by:dark ? 0.58 : 0.82)
                    .opacity(hovered ? 0.56 : 0.4),in:shape)
        }.buttonStyle(.plain)
            .onHover { inside in
                if inside { hoveredNotice = item.id }
                else if hovered { hoveredNotice = nil }
            }
            .accessibilityHint(Text(item.detail + "。打开 AIHOT 原文"))
            .padding(.top,Self.noticeGap)
            .help(item.notificationBody(at:model.now) + "。查看 AIHOT 原文")
    }

    private var emptyState: some View {
        VStack(spacing:11) {
            if missing {
                Text("未找到 " + model.selected.rawValue + " 命令行工具").font(.system(size:14,weight:.semibold))
                Text("请先安装官方命令行工具，再重试。").foregroundStyle(muted)
            } else {
                Image(systemName:"person.2").font(.system(size:22)).foregroundStyle(muted)
            }
            Button {
                if missing && hasAccounts { model.refresh(model.selected) }
                else { model.connect(model.addIndex) }
            } label: {
                if missing { Text(hasAccounts ? "重新检测" : "重试") }
                else { Label("添加账号",systemImage:"person.badge.plus") }
            }.buttonStyle(.borderedProminent).disabled(model.login != nil || model.isBusy)
        }.frame(maxWidth:.infinity).frame(height:134)
    }

    @ViewBuilder private var rows: some View {
        let widthLabel = widest
        let target = hintTarget
        if model.showUpgradeNotice {
            HStack(spacing:6) {
                Text("原来自动显示的账号需手动添加一次。")
                    .font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                Button { model.dismissUpgradeNotice() } label: {
                    Image(systemName:"xmark").frame(width:22,height:24)
                }.buttonStyle(.plain).accessibilityLabel("关闭更新提示")
            }.padding(.horizontal,10).frame(height:38)
                .background(blue.opacity(0.08),in:.rect(cornerRadius:11))
                .frame(height:Self.upgradeHeight,alignment:.bottom)
        }
        ForEach(model.activeNotices) { resetCard($0) }
        if missing || !hasAccounts {
            emptyState
        } else {
            ForEach(model.visibleSlots,id:\.self) { slot in
                VStack(spacing:0) {
                    let windows = model.visibleWindows(slot)
                    if windows.isEmpty {
                        let issue = model.readings[slot]?.issue
                        HStack(spacing:7) {
                            if model.editingAccount == slot { nameEditor(slot) }
                            else {
                                accountName(slot)
                                Spacer(minLength:0)
                                if let issue { Text(issue.message(for:slot.provider)).foregroundStyle(muted) }
                                else { Text("正在查询额度…") }
                                if issue == .signedOut || issue == .wrongAccount {
                                    Button("重新登录") { model.connect(slot.index) }
                                        .buttonStyle(.plain).foregroundStyle(blue)
                                        .disabled(model.login != nil || model.busy.contains(slot))
                                }
                            }
                        }.lineLimit(1).frame(height:82)
                    } else {
                        if slot.provider != .codex {
                            HStack(alignment:.firstTextBaseline,spacing:6) { accountHeader(slot) }
                                .frame(height:Self.headerHeight,alignment:.bottom)
                        }
                        ForEach(windows.indices,id:\.self) { j in
                            row(windows[j],slot:slot,first:j == 0,showHint:target?.0 == slot && target?.1 == j,widest:widthLabel)
                        }
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing:12) {
            if hasAccounts && !missing {
                Menu {
                    Button("添加账号") { model.connect(model.addIndex) }
                    ForEach(model.visibleSlots.filter { model.readings[$0]?.issue != nil },id:\.self) { slot in
                        Button("重新登录 · " + (model.nickname(slot) ?? slot.title)) { model.connect(slot.index) }
                            .disabled(model.busy.contains(slot))
                    }
                } label: { Label("管理账号",systemImage:"person.2") }
                    .menuStyle(.borderlessButton).fixedSize().disabled(model.login != nil)
            }
            Spacer(minLength:2)
            Text(model.timeLabel).font(.system(size:12)).foregroundStyle(muted).fixedSize()
            if hasAccounts && !missing {
                Button { model.refresh(model.selected) } label: {
                    Image(systemName:"arrow.clockwise").frame(width:20,height:26)
                }.disabled(model.isBusy).help("刷新额度").accessibilityLabel("刷新额度")
            }
            Button { model.showingSettings = true } label: {
                Image(systemName:"gearshape").frame(width:20,height:26)
            }.help("菜单栏设置").accessibilityLabel("菜单栏设置")
            Button { NSApp.terminate(nil) } label: {
                Image(systemName:"power").frame(width:20,height:26)
            }.help("退出 QuotaBar").accessibilityLabel("退出 QuotaBar")
        }.buttonStyle(.plain).frame(height:49)
    }

    private var dashboard: some View {
        VStack(spacing:0) {
            tabs
            Rectangle().fill(model.activeNotices.isEmpty ? line : .clear).frame(height:0.5)
            ZStack(alignment:.top) {
                Group {
                    if rowsHeight > 510 {
                        ScrollView { LazyVStack(spacing:0) { rows } }.scrollClipDisabled().frame(height:510)
                    } else { VStack(spacing:0) { rows } }
                }
                .id(model.selected)
                .transition(pageTransition(from:forward ? 32 : -32))
            }
            .frame(maxWidth:.infinity,minHeight:0,maxHeight:.infinity,alignment:.top)
            .padding(.horizontal,18).clipped().padding(.horizontal,-18)
            .animation(motion,value:model.selected)
            Rectangle().fill(line).frame(height:0.5)
            footer.animation(motion,value:model.selected)
        }
    }

    var body: some View {
        ZStack(alignment:.top) {
            if model.showingSettings {
                MenuSettings(model:model,ink:ink,muted:muted,line:line,blue:blue)
                    .frame(height:MenuSettings.height(for:model))
                    .transition(pageTransition(from:32))
            } else {
                dashboard
                    .transition(pageTransition(from:-24))
            }
        }.font(.system(size:13,weight:.medium)).foregroundStyle(ink)
            .animation(motion,value:model.showingSettings)
            .padding(.horizontal,19).frame(width:Self.width,height:fillsWindow ? nil : height,alignment:.top)
            .frame(minHeight:0,maxHeight:fillsWindow ? .infinity : nil,alignment:.top)
            .background {
                if reduceTransparency { outline.fill(Color(nsColor:.windowBackgroundColor)) }
            }
            .background((dark ? Color(rgb:0x17152D).opacity(0.4) : .white.opacity(0.43)), in:outline)
            .glassEffect(reduceTransparency ? .identity : (dark ? .clear : .regular),in:outline)
            .overlay {
                outline.strokeBorder(
                    LinearGradient(colors:[.white.opacity(0.94),.white.opacity(0.45),.white.opacity(0.04),.white.opacity(0.1),.white.opacity(0.64)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1)
                    .allowsHitTesting(false)
            }
            .clipShape(outline)
            .shadow(color:.black.opacity(0.17),radius:8,x:0,y:8)
    }
}

// Keep the native window rectangular and transparent. Only the glass casts a shadow.
final class Popup: NSPanel {
    private let model: Monitor
    private var page: Provider?
    private static let side: CGFloat = 26, top: CGFloat = 5, bottom: CGFloat = 32
    var glassSize: NSSize { NSSize(width:PanelView.width,height:PanelView(model:model).height) }

    init(model: Monitor) {
        self.model = model
        super.init(contentRect:.zero,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.transient,.moveToActiveSpace,.fullScreenAuxiliary]
        hidesOnDeactivate = false
        animationBehavior = .none
        let host = NSHostingView(rootView:PanelView(model:model,fillsWindow:true)
            .padding(.horizontal,Self.side).padding(.top,Self.top).padding(.bottom,Self.bottom))
        host.sizingOptions = []
        contentView = host
    }

    func placeGlass(at origin: NSPoint) {
        let size = glassSize
        let target = NSRect(x:origin.x-Self.side,y:origin.y-Self.bottom,
                            width:size.width+Self.side*2,height:size.height+Self.top+Self.bottom)
        let next = model.showingSettings ? nil : model.selected
        let switching = page != next
        page = next
        if isVisible && switching && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = PanelView.transitionDuration
                context.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
                animator().setFrame(target,display:true)
            }
        } else {
            setFrame(target,display:true)
        }
    }

    override var canBecomeKey: Bool { true }
    override func orderOut(_ sender: Any?) {
        model.editingAccount = nil
        super.orderOut(sender)
    }
    override func cancelOperation(_ sender: Any?) {
        if model.editingAccount != nil { model.editingAccount = nil }
        else if model.showingSettings { model.showingSettings = false }
        else { orderOut(nil) }
    }
    override func sendEvent(_ event:NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            let face = NSRect(origin:NSPoint(x:Self.side,y:Self.bottom),size:glassSize)
            if !face.contains(event.locationInWindow) { orderOut(nil); return }
        }
        super.sendEvent(event)
    }
}
