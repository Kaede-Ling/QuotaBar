import SwiftUI

// Both windows advance on the same display clock. The flying icon can cross
// the menu bar without extending the popup's hit area into the status item.
struct PopupPose:Equatable {
    var scale:CGFloat = 1
    var opacity:Double = 1
    var rows:Double = 1
    var collapse:CGFloat = 0
    var glyph:CGFloat = 1
    var landing:Double = 1

    static func frame(_ fraction:Double, closing:Bool, from interrupted:Self? = nil) -> Self {
        func smooth(_ x:Double) -> Double {
            let t = min(1,max(0,x))
            return t*t*(3-2*t)
        }
        func settle(_ speed:Double) -> Double {
            let t = speed*fraction
            return (1-(1+t)*exp(-t))/(1-(1+speed)*exp(-speed))
        }
        if let start = interrupted {
            // Reverse from the frame on screen, including the partially collapsed list.
            let end = Self.frame(1,closing:closing)
            let t = smooth(fraction)
            func mix(_ a:Double,_ b:Double) -> Double { a*(1-t)+b*t }
            return Self(scale:mix(start.scale,end.scale),opacity:mix(start.opacity,end.opacity),
                        rows:mix(start.rows,end.rows),collapse:mix(start.collapse,end.collapse),
                        glyph:mix(start.glyph,end.glyph),landing:mix(start.landing,end.landing))
        }
        let progress = closing ? 1-smooth(fraction) : settle(7.4)
        return Self(scale:0.135+0.865*progress,
                    opacity:closing ? progress : min(1,progress*1.25),
                    rows:closing ? 1-smooth(fraction*5) : 1,
                    collapse:closing ? smooth(fraction*2.8) : 0,
                    glyph:closing ? 1-smooth(fraction) : settle(6.5),
                    landing:closing ? 1-smooth(fraction*2) : smooth((fraction-0.32)/0.36))
    }
}

private final class Motion:ObservableObject {
    @Published var pose = PopupPose()
    var flying:Provider?
}

private struct Surface:View {
    let model:Monitor
    @ObservedObject var motion:Motion
    var body:some View {
        let pose = motion.pose
        let anchor = motion.flying.map { PanelView.tabCenter($0)/PanelView.width } ?? 0.5
        GeometryReader { box in
            PanelView(model:model,fillsWindow:true,flying:motion.flying,landing:pose.landing,rowOpacity:pose.rows)
                .frame(height:box.size.height - max(0,box.size.height-112)*pose.collapse,alignment:.top)
                .scaleEffect(pose.scale,anchor:UnitPoint(x:anchor,y:0))
                .opacity(pose.opacity)
        }
    }
}

private struct MovingIcon:View {
    let provider:Provider
    let white:Bool
    let from, to:CGPoint
    @ObservedObject var motion:Motion
    @Environment(\.colorScheme) private var scheme

    var body:some View {
        let p = motion.pose.glyph
        let size = PanelView.iconSize(provider) - 1 + p + 5.7*sin(p * .pi)
        let icon = Image(nsImage:ServiceIcons.image(provider,dark:scheme == .dark))
        icon.renderingMode(.original).resizable()
            .overlay {
                icon.renderingMode(.template).resizable()
                    .foregroundStyle(white ? Color.white : .black)
                    .opacity(min(1,max(0,(0.85-p)/0.6)))
            }
            .frame(width:size,height:size)
            .shadow(color:.black.opacity(0.16*sin(Double(p) * Double.pi)),radius:2,y:1)
            .position(x:from.x+(to.x-from.x)*p,y:from.y+(to.y-from.y)*p)
    }
}

private final class IconWindow:NSPanel {
    override var canBecomeKey:Bool { false }
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?) -> NSRect { frameRect }
    init(provider:Provider,white:Bool,from:NSPoint,to:NSPoint,motion:Motion) {
        let rect = NSRect(x:min(from.x,to.x)-19,y:min(from.y,to.y)-19,
                          width:abs(from.x-to.x)+38,height:abs(from.y-to.y)+38).integral
        super.init(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue:NSWindow.Level.popUpMenu.rawValue+1)
        collectionBehavior = [.transient,.moveToActiveSpace,.fullScreenAuxiliary]
        func local(_ p:NSPoint) -> CGPoint { CGPoint(x:p.x-rect.minX,y:rect.maxY-p.y) }
        let view = NSHostingView(rootView:MovingIcon(provider:provider,white:white,from:local(from),to:local(to),motion:motion))
        view.sizingOptions = []
        contentView = view
    }
}

final class Popup: NSPanel {
    struct Source: Equatable {
        let provider:Provider
        let point:NSPoint
        let white:Bool
    }
    private let model: Monitor
    private var page: Provider?
    private static let side: CGFloat = 26, top: CGFloat = 5, bottom: CGFloat = 32
    private let motion = Motion()
    private var iconWindow:IconWindow?
    private var link:CADisplayLink?
    private var started:CFTimeInterval = 0
    private var interrupted:PopupPose?
    private(set) var isClosing = false
    var didHide:(() -> Void)?
    private var pendingOpen:(() -> Void)?
    var source:Source?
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
        let host = NSHostingView(rootView:Surface(model:model,motion:motion)
            .padding(.horizontal,Self.side).padding(.top,Self.top).padding(.bottom,Self.bottom))
        host.sizingOptions = []
        contentView = host
    }

    func placeGlass(at origin: NSPoint) {
        let size = glassSize
        let target = NSRect(x:origin.x-Self.side,y:origin.y-Self.bottom,
                            width:size.width+Self.side*2,height:size.height+Self.top+Self.bottom)
        let next = model.guide != nil || model.showingSettings ? nil : model.selected
        let switching = page != next
        page = next
        if switching && !isClosing { stopMotion() }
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

    // A different service has a different origin and destination. Finish the
    // returning icon's path before changing either the page or the menu image.
    func request(_ service:Provider?, open:@escaping () -> Void) {
        if isClosing && page != service {
            pendingOpen = open
            return
        }
        pendingOpen = nil
        open()
    }

    func present() {
        if isVisible && !isClosing { makeKeyAndOrderFront(nil); return }
        animate(closing:false)
        makeKeyAndOrderFront(nil)
        iconWindow?.orderFrontRegardless()
    }

    func dismiss() {
        guard isVisible && !isClosing else { return }
        animate(closing:true)
    }

    private func animate(closing:Bool) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            stopMotion()
            if closing { orderOut(nil) }
            return
        }
        if motion.flying != source?.provider { stopMotion() }
        interrupted = link == nil ? nil : motion.pose
        isClosing = closing
        motion.flying = source?.provider
        motion.pose = .frame(0,closing:closing,from:interrupted)
        if iconWindow == nil, let source {
            let target = NSPoint(x:frame.minX+Self.side+PanelView.tabCenter(source.provider),
                                 y:frame.maxY-Self.top-PanelView.titleHeight/2)
            let icon = IconWindow(provider:source.provider,white:source.white,from:source.point,to:target,motion:motion)
            icon.appearance = appearance
            iconWindow = icon
            if closing { icon.orderFrontRegardless() }
        }
        started = CACurrentMediaTime()
        if link == nil {
            link = displayLink(target:self,selector:#selector(advance))
            link?.add(to:.main,forMode:.common)
        }
    }

    @objc private func advance() {
        let elapsed = CACurrentMediaTime()-started
        let progress = elapsed / (isClosing || interrupted != nil ? 0.20 : 0.37)
        if progress < 1 {
            motion.pose = .frame(progress,closing:isClosing,from:interrupted)
        } else if isClosing {
            orderOut(nil)
        } else {
            stopMotion()
        }
    }

    private func stopMotion() {
        guard link != nil else { return }
        link?.invalidate()
        link = nil
        interrupted = nil
        iconWindow?.orderOut(nil)
        iconWindow = nil
        motion.flying = nil
        motion.pose = PopupPose()
        isClosing = false
    }

    override var canBecomeKey: Bool { true }
    override func orderOut(_ sender: Any?) {
        model.editingAccount = nil
        super.orderOut(sender)
        stopMotion()
        let next = pendingOpen
        pendingOpen = nil
        didHide?()
        next?()
    }
    override func cancelOperation(_ sender: Any?) {
        if model.editingAccount != nil { model.editingAccount = nil }
        else if model.guide == .display { model.previousStep() }
        else if model.showingSettings { model.showingSettings = false }
        else { dismiss() }
    }
    override func sendEvent(_ event:NSEvent) {
        if isClosing { return }
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            let face = NSRect(origin:NSPoint(x:Self.side,y:Self.bottom),size:glassSize)
            if !face.contains(event.locationInWindow) { dismiss(); return }
        }
        super.sendEvent(event)
    }
}
