import SwiftUI

extension Color {
    init(rgb: Int) {
        self.init(.sRGB,red:Double(rgb>>16)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255,opacity:1)
    }
}

struct PanelView: View {
    @ObservedObject var model: Monitor
    var fillsWindow = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabMarker
    @State private var forward = true
    @State private var hoveredNotice: String?
    @State private var hoveredAccount: Monitor.Slot?
    @State private var draftName = ""
    @FocusState private var editingName: Bool
    private static let emailHeight: CGFloat = 20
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
    var rowsHeight: CGFloat {
        CGFloat(model.activeNotices.count) * Self.noticeHeight + model.slots.map { slot in
            let windows = model.visibleWindows(slot)
            if windows.isEmpty { return CGFloat(82) }
            return windows.reduce(emailHeight(slot)) { $0 + Self.rowHeight($1) }
        }.reduce(0,+)
    }
    static func rowHeight(_ w: Window) -> CGFloat {
        if w.used == nil { return w.reset == nil ? 48 : 65 }
        return w.reset == nil ? 66 : 95
    }
    var height: CGFloat { model.showingSettings ? MenuSettings.height(for:model) : min(rowsHeight, 510) + 104 }
    private var tabs: some View {
        HStack(spacing:0) {
            ForEach(Provider.allCases,id:\.self) { p in
                let active = p == model.selected
                Button {
                    guard !active else { return }
                    forward = Provider.allCases.prefix(while:{ $0 != p }).contains(model.selected)
                    model.selected = p
                } label: {
                    Text(p.rawValue)
                        .font(.system(size:14, weight:active ? .bold : .medium))
                        .foregroundStyle(active ? ink : muted)
                        .frame(maxWidth:.infinity).frame(height:54)
                        .overlay(alignment:.bottom) {
                            if active {
                                Capsule().fill(blue).frame(width:25,height:3)
                                    .matchedGeometryEffect(id:"selected",in:tabMarker)
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }.frame(height:54).padding(.horizontal,-9)
            .animation(motion,value:model.selected)
    }

    private func value(_ w: Window) -> some View {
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

    private func bar(_ w: Window, percent:Double, color:Color) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            let elapsed = w.elapsed(at:model.now)
            let x = max(1,min(width-1,((width * CGFloat(elapsed ?? 0))*2).rounded(.down)/2+0.25))
            let center = elapsed != nil ? max(68,min(width-68,x)) : width/2
            ZStack(alignment:.topLeading) {
                Capsule().fill(ink.opacity(dark ? 0.22 : 0.105)).frame(width:width,height:6)
                    .overlay(alignment:.leading) {
                        Capsule().fill(color).frame(width:width * CGFloat(percent) / 100)
                    }
                    .overlay(alignment:.leading) {
                        if elapsed != nil {
                            Capsule().fill(dark ? .white : Color(rgb:0x333651)).frame(width:1.5,height:18)
                                .offset(x:x - 0.75)
                        }
                    }.offset(y:6)
                if let text = w.countdown(at:model.now) {
                    Text(text).font(.system(size:12,weight:.medium)).foregroundStyle(muted)
                        .monospacedDigit().fixedSize().position(x:center,y:32)
                }
            }
        }.frame(height:w.reset == nil ? 18 : 43)
        .help(w.reset.map { "重置时间 " + $0.formatted(date:.abbreviated,time:.shortened) } ?? w.period)
    }

    private func emailHeight(_ slot:Monitor.Slot) -> CGFloat {
        slot.provider == .codex && model.readings[slot]?.email != nil ? Self.emailHeight : 0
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
                if slot.index == 0 {
                    Image(systemName:"checkmark.circle.fill").font(.system(size:11)).foregroundStyle(blue)
                        .accessibilityLabel("当前账号")
                }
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
            .help(editable ? "编辑称呼 · " + title : title)
            .accessibilityLabel(title + (slot.index == 0 ? "，当前账号" : ""))
            .accessibilityHint(editable ? "编辑称呼" : "")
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

    @ViewBuilder private func emailLine(_ slot:Monitor.Slot) -> some View {
        if slot.provider == .codex, let address = model.readings[slot]?.email {
            HStack(spacing:0) {
                if let at = address.lastIndex(of:"@") {
                    Text(verbatim:String(address[..<at])).truncationMode(.middle)
                    Text(verbatim:String(address[at...])).layoutPriority(1)
                } else { Text(verbatim:address) }
            }.font(.system(size:12)).foregroundStyle(ink.opacity(dark ? 0.8 : 0.69))
                .lineLimit(1).help(address)
                .accessibilityElement(children:.ignore).accessibilityLabel(Text(verbatim:address))
                .frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    private func row(_ w: Window, slot: Monitor.Slot, first: Bool) -> some View {
        let codex = slot.provider == .codex
        let editing = first && model.editingAccount == slot
        return VStack(spacing:5) {
            VStack(alignment:.leading,spacing:editing ? 5 : 2) {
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
                    value(w)
                }.lineLimit(1).minimumScaleFactor(0.88).frame(height:21)
                if first { emailLine(slot) }
            }
            if let used = w.used, let percent = w.percent(mode) { bar(w,percent:percent,color:accent(used)) }
            else if let label = w.countdown(at:model.now) { Text(label).foregroundStyle(muted) }
        }.frame(height:Self.rowHeight(w) + (first ? emailHeight(slot) : 0))
            .accessibilityElement(children:codex && first ? .contain : .combine)
    }

    private static let noticeHeight: CGFloat = 96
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
                Text(item.detail).font(.system(size:11.5)).foregroundStyle(muted)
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
            .accessibilityHint("打开 AIHOT 原文")
            .padding(.top,Self.noticeGap)
            .help(item.notificationBody(at:model.now) + "。查看 AIHOT 原文")
    }

    private var rows: some View {
        VStack(spacing:0) {
            ForEach(model.activeNotices) { resetCard($0) }
            ForEach(model.slots,id:\.self) { slot in
                let windows = model.visibleWindows(slot)
                if windows.isEmpty {
                    let issue = model.readings[slot]?.issue
                    VStack(alignment:.leading,spacing:3) {
                        HStack(spacing:7) {
                            if slot.provider == .codex {
                                if model.readings[slot]?.identity == nil { Text(slot.title).fontWeight(.semibold) }
                                else if model.editingAccount == slot { nameEditor(slot) }
                                else { accountName(slot) }
                            } else if let plan = model.readings[slot]?.plan { Text(plan).foregroundStyle(muted) }
                            Spacer()
                            if model.duplicate(slot) { Text("账号重复，请切换账号") }
                            else if let issue { Text(issue.message(for:slot.provider)) }
                            else { Text("正在查询额度…") }
                            if slot.index > 0 && (model.duplicate(slot) || issue == .signedOut) {
                                Button("登录") { model.connect(slot.index) }.disabled(model.login != nil)
                            }
                        }
                        emailLine(slot)
                    }.frame(height:82)
                } else {
                    ForEach(windows.indices,id:\.self) { j in
                        row(windows[j],slot:slot,first:j == 0)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing:12) {
            if model.selected == .codex {
                if model.accounts.count == 1, let next = model.addIndex {
                    Button { model.connect(next) } label: {
                        Label("添加账号",systemImage:"person.badge.plus")
                    }.disabled(model.login != nil)
                } else {
                    Menu {
                        if let next = model.addIndex {
                            Button("添加账号") { model.connect(next) }
                        }
                        ForEach(model.accounts.filter { $0 > 0 },id:\.self) { i in
                            let label = model.nickname(.init(.codex,i)) ?? Monitor.Slot(.codex,i).title
                            Button("重新登录 · " + label) { model.connect(i) }
                        }
                    } label: { Label("管理账号",systemImage:"person.2") }
                        .menuStyle(.borderlessButton).fixedSize().disabled(model.login != nil)
                }
            } else if let plan = model.readings[model.slots[0]]?.plan {
                Text(plan).help(plan).lineLimit(1)
            }
            Spacer(minLength:2)
            Text(model.timeLabel).font(.system(size:12)).foregroundStyle(muted).fixedSize()
            Button { model.refresh(model.selected) } label: {
                Image(systemName:"arrow.clockwise").frame(width:20,height:26)
            }.disabled(model.isBusy).help("刷新额度").accessibilityLabel("刷新额度")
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
                        ScrollView { rows }.frame(height:510)
                    } else { rows }
                }
                .id(model.selected)
                .transition(pageTransition(from:forward ? 32 : -32))
            }
            .frame(maxWidth:.infinity,minHeight:0,maxHeight:.infinity,alignment:.top)
            .clipped()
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
            .clipShape(outline)
            .background {
                if reduceTransparency {
                    outline.fill(Color(nsColor:.windowBackgroundColor))
                        .shadow(color:.black.opacity(0.17),radius:8,x:0,y:8)
                } else {
                    PanelGlass()
                        .background {
                            outline.fill(.ultraThinMaterial)
                                .opacity(model.appearance.blurAmount)
                        }
                        .allowsHitTesting(false)
                }
            }
    }
}

// Leave the complete surface, including its edges, to AppKit.
private struct PanelGlass: NSViewRepresentable {
    func makeNSView(context:Context) -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.style = .clear
        glass.cornerRadius = PanelView.cornerRadius
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width:0,height:-8)
        shadow.shadowBlurRadius = 7
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.15)
        glass.shadow = shadow
        return glass
    }
    func updateNSView(_ glass:NSGlassEffectView,context:Context) {}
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
