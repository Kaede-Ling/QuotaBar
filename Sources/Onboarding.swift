import SwiftUI

extension Provider {
    var installationGuide:URL {
        switch self {
        case .claude: URL(string:"https://code.claude.com/docs/en/setup")!
        case .codex: URL(string:"https://developers.openai.com/codex/cli/")!
        case .agy: URL(string:"https://antigravity.google/docs/cli/getting-started/")!
        }
    }

    var loginCommand:String {
        switch self {
        case .claude: "claude auth login"
        case .codex: "codex login"
        case .agy: "agy login"
        }
    }
}

// Shared by the first launch and the dashboard after the CLI signs out.
struct ClientHelp:View {
    @ObservedObject var model:Monitor
    var body:some View {
        let service = model.selected
        let issue = model.readings[.current(service)]?.issue
        VStack(spacing:8) {
            if model.isBusy {
                ProgressView().controlSize(.small)
                Text("正在读取当前账号…")
            } else if model.missingTool.contains(service) {
                Text("未找到 " + service.rawValue + " 命令行工具")
                Link("查看安装指南",destination:service.installationGuide)
            } else if issue == .signedOut {
                Text("在终端运行以下命令，登录后刷新额度。")
                Text(verbatim:service.loginCommand).font(.system(size:13,design:.monospaced))
                    .textSelection(.enabled).padding(.horizontal,12).padding(.vertical,5)
                    .background(.primary.opacity(0.07),in:.rect(cornerRadius:7))
            } else {
                Text((issue ?? .unavailable).message(for:service))
            }
        }.multilineTextAlignment(.center)
    }
}

struct Onboarding:View {
    @ObservedObject var model:Monitor
    let ink, blue:Color
    static let height:CGFloat = 354
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered:Provider?
    let step:Monitor.Guide
    private var first:Bool { step == .services }
    private var dark:Bool { scheme == .dark }
    private var motion:Animation? { reduceMotion ? nil : .smooth(duration:0.32) }

    private func page(from x:CGFloat) -> AnyTransition {
        if reduceMotion { return .identity }
        return .asymmetric(
            insertion:.offset(x:x).combined(with:.opacity).animation(.easeOut(duration:0.24).delay(0.09)),
            removal:.offset(x:x/3).combined(with:.opacity).animation(.easeIn(duration:0.10)))
    }

    private func status(_ service:Provider) -> String {
        guard let reading = model.readings[.current(service)] else { return "检测中…" }
        switch reading.issue {
        case .missing: return "未安装"
        case .signedOut: return "未登录"
        case .unsupported: return "不支持此登录方式"
        case nil: return "已登录"
        default: return reading.identity == nil ? "检测失败" : "未读到额度"
        }
    }

    private var services:some View {
        VStack(spacing:0) {
            Image(nsImage:NSImage(named:"QuotaBar") ?? NSApp.applicationIconImage)
                .resizable().scaledToFit().frame(width:74,height:74)
                .clipShape(.rect(cornerRadius:17)).shadow(color:.black.opacity(0.14),radius:5,y:3)
            Text("欢迎使用 QuotaBar").font(.system(size:22,weight:.bold)).padding(.top,7)
            Text("已在终端登录的账号，可以直接查看额度。")
                .foregroundStyle(ink.opacity(0.8)).padding(.top,6)
            VStack(spacing:0) {
                ForEach(Provider.allCases,id:\.self) { service in
                    if service != Provider.allCases.first {
                        Divider().padding(.leading,48).padding(.trailing,14)
                    }
                    Button { model.chooseService(service) } label: {
                        HStack(spacing:10) {
                            let size = PanelView.iconSize(service)+3
                            Image(nsImage:ServiceIcons.image(service,dark:dark))
                                .resizable().frame(width:size,height:size).frame(width:26)
                            Text(service.rawValue).font(.system(size:14,weight:.semibold))
                            Spacer()
                            Text(status(service)).foregroundStyle(ink.opacity(0.73)).font(.system(size:12))
                            Image(systemName:"chevron.right").font(.system(size:11,weight:.semibold))
                                .foregroundStyle(ink.opacity(0.54))
                        }.padding(.horizontal,13).frame(height:46)
                            .background(ink.opacity(hovered == service ? 0.07 : 0))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).onHover { over in
                        if over { hovered = service } else if hovered == service { hovered = nil }
                    }
                }
            }.background(.white.opacity(dark ? 0.10 : 0.38))
                .clipShape(.rect(cornerRadius:16)).padding(.top,21)
        }
    }

    private var display:some View {
        let service = model.selected
        let reading = model.readings[.current(service)]
        let entries = MenuArtwork.groups(model.entries.filter { $0.slot.provider == service }).first ?? []
        let windows = entries.compactMap(\.window)
        let ready = reading?.windows.isEmpty == false
        return VStack(spacing:0) {
            HStack(spacing:8) {
                let size = PanelView.iconSize(service)+7
                Image(nsImage:ServiceIcons.image(service,dark:dark)).resizable().frame(width:size,height:size)
                Text(service.rawValue).font(.system(size:21,weight:.bold))
            }.frame(height:36)
            if ready && !windows.isEmpty {
                Text("点菜单栏的圆环，随时查看额度。")
                    .foregroundStyle(ink.opacity(0.8)).padding(.top,6)
                HStack(spacing:24) {
                    GuideRing(windows:windows,mode:model.preferences.mode,blue:blue)
                    VStack(alignment:.leading,spacing:9) {
                        if let group = windows.first?.group, !group.isEmpty {
                            Text(group).foregroundStyle(.secondary)
                        }
                        ForEach(windows.indices,id:\.self) { i in
                            HStack(spacing:6) {
                                if windows.count == 2 { Text(i == 0 ? "上弧" : "下弧").foregroundStyle(.secondary) }
                                Text(windows[i].period)
                                Spacer(minLength:0)
                                Text(windows[i].value(model.preferences.mode))
                                    .font(.system(size:17,weight:.bold,design:.rounded))
                                    .contentTransition(reduceMotion ? .identity : .numericText())
                            }.lineLimit(1)
                        }
                    }.frame(width:158)
                }.frame(maxWidth:.infinity).frame(height:106)
                    .background(.white.opacity(dark ? 0.10 : 0.38),in:.rect(cornerRadius:16))
                    .padding(.top,17)
                Segments(options:QuotaMode.allCases,value:$model.preferences.mode,title:\.title,
                         ink:ink,muted:ink.opacity(0.8),blue:blue)
                    .frame(width:210).padding(.top,15)
            } else if ready {
                Spacer()
                if let count = reading?.windows.first {
                    Text(count.period + "可用 " + count.value(model.preferences.mode))
                }
            } else {
                Spacer()
                ClientHelp(model:model)
                if !model.isBusy {
                    Button(model.missingTool.contains(service) ? "重新检测" : "刷新额度") { model.refresh(service) }
                        .buttonStyle(.bordered).padding(.top,15)
                }
            }
            Spacer()
            Button { model.finishGuide() } label: {
                Text(ready ? "查看额度" : "稍后设置")
                    .font(.system(size:14,weight:.semibold)).frame(maxWidth:.infinity).frame(height:36)
                    .foregroundStyle(dark ? Color(rgb:0x102D58) : .white)
                    .background(blue,in:.capsule).contentShape(.capsule)
            }.buttonStyle(.plain)
        }.padding(.top,5).animation(motion,value:model.preferences.mode)
    }

    var body:some View {
        VStack(spacing:0) {
            ZStack {
                HStack(spacing:5) {
                    ForEach([true,false],id:\.self) { step in
                        Capsule().fill(step == first ? blue : ink.opacity(0.2))
                            .frame(width:step == first ? 18 : 6,height:6)
                    }
                }.accessibilityElement(children:.ignore).accessibilityLabel(first ? "第 1 步，共 2 步" : "第 2 步，共 2 步")
                HStack {
                    if !first {
                        Button { model.previousStep() } label: { Label("返回",systemImage:"chevron.left") }
                    }
                    Spacer()
                    if first { Button("跳过") { model.finishGuide() } }
                }.buttonStyle(.plain).foregroundStyle(blue)
            }.frame(height:43)
            ZStack(alignment:.top) {
                if first {
                    services.transition(page(from:-40))
                } else {
                    display.transition(page(from:40))
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        }.padding(.bottom,20).frame(height:Self.height,alignment:.top)
            .animation(motion,value:first)
    }
}

private struct GuideRing:View {
    let windows:[Window]
    let mode:QuotaMode
    let blue:Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body:some View {
        ZStack {
            ForEach(windows.indices,id:\.self) { i in
                let pair = windows.count == 2
                let start = pair ? (i == 0 ? -142.0 : -8.0) : -90.0
                let length = pair ? (i == 0 ? 104.0 : 196.0)/360 : 1
                let fraction = (windows[i].percent(mode) ?? 0)/100
                let stroke = StrokeStyle(lineWidth:6,lineCap:.round)
                ZStack {
                    Circle().trim(from:0,to:length).stroke(blue.opacity(0.18),style:stroke)
                    Circle().trim(from:0,to:length * (drawn || reduceMotion ? fraction : 0)).stroke(blue,style:stroke)
                }.rotationEffect(.degrees(start))
            }
            Circle().fill(blue).frame(width:11,height:11)
        }.frame(width:66,height:66).accessibilityHidden(true)
            .onAppear { withAnimation(reduceMotion ? nil : .smooth(duration:0.55)) { drawn = true } }
    }
}
