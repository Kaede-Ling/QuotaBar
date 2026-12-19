import AppKit
import SwiftUI

struct PanelAppearance: Equatable {
    private static let defaultStrength = 65.0
    var strength: Double = Self.defaultStrength

    // Fade fine text early while keeping the last part of the slider adjustable.
    var blurAmount: Double {
        let position = strength / 100
        return 5 * position / (1 + 4 * position)
    }

    private static let key = "panelAppearance"
    static func load(_ defaults:UserDefaults) -> Self {
        if let strength = defaults.object(forKey:key) as? Double, (0...100).contains(strength) {
            return Self(strength:strength)
        }
        // Older builds stored blur and transparency separately.
        guard let data = defaults.data(forKey:key),
              let old = try? JSONDecoder().decode([String:Double].self,from:data),
              let blur = old["blur"] ?? old["transparency"], (0...100).contains(blur) else { return Self() }
        return Self(strength:blur.rounded())
    }
    func save(_ defaults:UserDefaults) {
        if self == Self() { defaults.removeObject(forKey:Self.key) }
        else { defaults.set(strength,forKey:Self.key) }
    }
}

@MainActor final class Monitor: ObservableObject {
    struct Slot: Hashable, Sendable {
        var provider: Provider
        var index: Int = 0
        init(_ provider: Provider, _ index: Int = 0) {
            self.provider = provider
            self.index = index
        }
        var title: String { ["主账号","账号 2","账号 3"][index] }
    }

    private let defaults: UserDefaults
    @Published var appearance: PanelAppearance {
        didSet { if appearance != oldValue { appearance.save(defaults) } }
    }
    @Published var preferences: MenuPreferences {
        didSet {
            guard preferences != oldValue else { return }
            preferences.save(defaults)
            changed?()
        }
    }
    @Published var showingSettings = false { didSet { editingAccount = nil; changed?() } }
    @Published var editingAccount: Slot?
    @Published private var nicknames: [String:String]

    func nickname(_ slot: Slot) -> String? {
        guard slot.provider == .codex, let key = readings[slot]?.identity else { return nil }
        return nicknames[key]
    }

    func rename(_ slot:Slot, to draft:String) {
        guard slot.provider == .codex, let key = readings[slot]?.identity else { return }
        let name = draft.split(whereSeparator: \.isWhitespace).joined(separator:" ")
        nicknames[key] = name.isEmpty ? nil : name
        defaults.set(nicknames,forKey:"codexNicknames")
        editingAccount = nil
        changed?()
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.nicknames = defaults.dictionary(forKey:"codexNicknames") as? [String:String] ?? [:]
        self.appearance = PanelAppearance.load(defaults)
        self.preferences = MenuPreferences.load(defaults)
        self.accounts = Clients.configured(defaults)
        notifications = defaults.bool(forKey:"aihotNotifications")
        for service in Provider.allCases {
            if let data = defaults.data(forKey:"aihot." + service.tool),
               let cache = try? JSONDecoder().decode(ResetCache.self,from:data) {
                resets[service] = cache
            }
        }
    }

    @Published var resets: [Provider:ResetCache] = [:]
    @Published private(set) var notifications: Bool
    @Published private(set) var permissionNeeded = false
    @Published private(set) var requestingPermission = false
    private var fetching = Set<Provider>()

    var notices: [ResetNotice] {
        Provider.allCases.flatMap { resets[$0]?.notices(for:$0,at:now) ?? [] }
    }
    var activeNotices: [ResetNotice] { notices.filter { $0.provider == selected } }
    var menuForecast: MenuForecast? {
        guard preferences.forecast else { return nil }
        return notices.compactMap { $0.forecast(at:now) }.first
    }

    func menuDetails(_ items:[MenuEntry]) -> [String] {
        let usage = items.map { $0.detail(at:now,mode:preferences.mode) }
        guard preferences.forecast else { return usage }
        return notices.map { "AIHOT · " + $0.provider.resetName + " " + $0.title + " · " + $0.event.timing($0.phase,now:now) } + usage
    }

    func setNotifications(_ enabled:Bool, request:Bool = true) {
        guard !requestingPermission else { return }
        permissionNeeded = false
        if !enabled {
            notifications = false
            defaults.set(false,forKey:"aihotNotifications")
            return
        }
        requestingPermission = true
        Task {
            let allowed = await ResetAlerts.permission(request:request)
            requestingPermission = false
            notifications = allowed
            permissionNeeded = !allowed
            defaults.set(allowed,forKey:"aihotNotifications")
            if allowed {
                for service in Provider.allCases { sendNotices(service) }
            }
            changed?()
        }
    }

    private func persist(_ service:Provider) {
        if let cache = resets[service], let data = try? JSONEncoder().encode(cache) {
            defaults.set(data,forKey:"aihot." + service.tool)
        }
    }

    private func sendNotices(_ service:Provider) {
        guard !requestingPermission, var state = resets[service], state.next > now else { return }
        let prior = state.delivered
        let messages = state.pending(for:service,at:now,enabled:notifications)
        if state.delivered != prior {
            resets[service] = state
            persist(service)
        }
        for message in messages {
            Task {
                do { try await ResetAlerts.send(message,at:now) }
                catch {
                    resets[service]?.delivered.remove(message.id)
                    persist(service)
                    notifications = false
                    defaults.set(false,forKey:"aihotNotifications")
                    permissionNeeded = true
                    changed?()
                }
            }
        }
    }

    private func updateResets() {
        for service in Provider.allCases {
            let cache = resets[service] ?? ResetCache()
            if cache.next > now {
                sendNotices(service)
                continue
            }
            guard fetching.insert(service).inserted else { continue }
            Task {
                let reply = await ResetClient.fetch(service,etag:cache.tag)
                fetching.remove(service)
                resets[service,default:ResetCache()].accept(reply,at:Date())
                persist(service)
                sendNotices(service)
                changed?()
            }
        }
    }

    @Published var selected = Provider.codex { didSet { editingAccount = nil; changed?() } }
    @Published var now = Date()
    @Published var accounts: [Int]
    @Published var readings: [Slot: Reading] = [:]
    @Published var updated: [Slot: Date] = [:]
    @Published var busy = Set<Slot>()
    @Published var login: Int?
    @Published var loginFailed = false
    var changed: (() -> Void)?
    private var timer: Timer?
    private var nextScan = Date.distantPast

    var slots: [Slot] {
        selected == .codex ? accounts.map { Slot(.codex,$0) } : [Slot(selected)]
    }
    var isBusy: Bool { slots.contains(where: busy.contains) }
    var addIndex: Int? { [1,2].first { !accounts.contains($0) } }
    func duplicate(_ slot: Slot) -> Bool {
        guard slot.provider == .codex, let key = readings[slot]?.identity else { return false }
        return accounts.contains { $0 < slot.index && readings[Slot(.codex,$0)]?.identity == key }
    }
    func visibleWindows(_ slot: Slot) -> [Window] {
        if duplicate(slot) { return [] }
        return readings[slot]?.windows ?? []
    }
    var timeLabel: String {
        if selected == .codex && login != nil { return "等待浏览器登录" }
        if selected == .codex && loginFailed { return "登录未完成" }
        if isBusy { return "正在更新" }
        guard let d = slots.compactMap({ updated[$0] }).max() else { return "" }
        let minutes = Int(now.timeIntervalSince(d) / 60)
        return minutes < 1 ? "刚刚更新" : "\(minutes) 分钟前更新"
    }

    func start() {
        if notifications { setNotifications(true,request:false) }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval:10, repeats:true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }
    func tick() {
        let previous = now
        let oldNotices = notices.map(\.id)
        now = Date()
        updateResets()
        if preferences.showTimer || preferences.forecast || notices.map(\.id) != oldNotices { changed?() }
        if now >= nextScan {
            nextScan = now.addingTimeInterval(300)
            for service in Provider.allCases { refresh(service) }
        } else {
            for (slot,r) in readings where r.windows.contains(where: {
                guard let end = $0.reset else { return false }
                return end > previous && end <= now
            }) { update(slot) }
        }
    }
    func refresh(_ service: Provider) {
        for i in (service == .codex ? accounts : [0]) { update(Slot(service,i)) }
    }
    private func update(_ slot: Slot) {
        if slot.provider == .codex && login == slot.index { return }
        guard busy.insert(slot).inserted else { return }
        Task {
            let result = await Task.detached(priority:.utility) { Clients.load(slot.provider,index:slot.index) }.value
            accept(slot, result)
        }
    }
    func accept(_ slot: Slot, _ result: Reading) {
        if editingAccount == slot && readings[slot]?.identity != result.identity { editingAccount = nil }
        readings[slot] = result
        now = Date()
        updated[slot] = result.issue == nil ? now : nil
        busy.remove(slot)
        changed?()
    }

    func connect(_ index: Int) {
        guard login == nil, let home = Clients.home(index), !busy.contains(Slot(.codex,index)) else { return }
        login = index
        loginFailed = false
        Task {
            let response: Reading? = await Task.detached(priority:.userInitiated) {
                do {
                    try FileManager.default.createDirectory(at:home, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
                    return try Clients.codex(at:home) { url in
                        Task { @MainActor in NSWorkspace.shared.open(url) }
                    }
                } catch { return nil }
            }.value
            login = nil
            if let response {
                if !accounts.contains(index) {
                    accounts.append(index)
                    accounts.sort()
                    defaults.set(accounts.filter { $0 > 0 },forKey:"connectedAccounts")
                }
                accept(Slot(.codex,index),response)
            } else {
                loginFailed = true
                if accounts.contains(index) { update(Slot(.codex,index)) }
            }
        }
    }
}
