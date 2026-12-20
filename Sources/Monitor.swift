import AppKit
import SwiftUI

@MainActor final class Monitor: ObservableObject {
    struct Slot: Hashable, Sendable {
        var provider: Provider
        var index: Int = 0
        init(_ provider: Provider, _ index: Int = 0) {
            self.provider = provider
            self.index = index
        }
        var title: String { index == 0 ? "主账号" : "账号 \(index + 1)" }
    }

    private let defaults: UserDefaults
    @Published var preferences: MenuPreferences {
        didSet {
            guard preferences != oldValue else { return }
            preferences.save(defaults)
            changed?()
        }
    }
    @Published var hiddenServices: Set<Provider> {
        didSet {
            if hiddenServices.contains(selected) { selected = .codex }
            defaults.set(hiddenServices.map(\.tool), forKey:"hiddenServices")
            for service in oldValue.subtracting(hiddenServices) where timer != nil { refresh(service) }
            changed?()
        }
    }
    var services: [Provider] { Provider.allCases.filter { !hiddenServices.contains($0) } }

    func number(_ slot: Slot) -> Int {
        (indices(slot.provider).firstIndex(of:slot.index) ?? slot.index) + 1
    }

    func accountTitle(_ slot: Slot) -> String {
        guard slot.provider == .codex else { return slot.title }
        let ordinal = number(slot)
        return ordinal == 1 ? "主账号" : "账号 \(ordinal)"
    }

    @Published var showingSettings = false { didSet { editingAccount = nil; changed?() } }
    @Published var editingAccount: Slot?
    @Published private var nicknames: [String:String]

    func nickname(_ slot: Slot) -> String? {
        guard let key = readings[slot]?.identity else { return nil }
        return nicknames[key]
    }

    func rename(_ slot:Slot, to draft:String) {
        guard let key = readings[slot]?.identity else { return }
        let name = draft.split(whereSeparator: \.isWhitespace).joined(separator:" ")
        nicknames[key] = name.isEmpty ? nil : name
        defaults.set(nicknames,forKey:"accountNicknames")
        editingAccount = nil
        changed?()
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.nicknames = (defaults.dictionary(forKey:"accountNicknames") ?? defaults.dictionary(forKey:"codexNicknames")) as? [String:String] ?? [:]
        let hidden = defaults.stringArray(forKey:"hiddenServices") ?? ["claude","agy"]
        self.hiddenServices = Set(Provider.allCases.filter { $0 != .codex && hidden.contains($0.tool) })
        self.preferences = MenuPreferences.load(defaults)
        self.accounts = Dictionary(uniqueKeysWithValues:Provider.allCases.map { ($0,Clients.configured($0,defaults)) })
        notifications = defaults.bool(forKey:"aihotNotifications")
        let primary = defaults.integer(forKey:"primaryCodexProfile")
        if let profiles = accounts[.codex], profiles.contains(primary) {
            accounts[.codex] = [primary] + profiles.filter { $0 != primary }
        }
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
        services.flatMap { resets[$0]?.notices(for:$0,at:now) ?? [] }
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
                for service in services { sendNotices(service) }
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
        guard services.contains(service), !requestingPermission, var state = resets[service], state.next > now else { return }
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
        for service in services {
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
    @Published var accounts: [Provider:[Int]]
    @Published var readings: [Slot: Reading] = [:]
    private var duplicates = Set<Slot>()
    @Published var updated: [Slot: Date] = [:]
    @Published var busy = Set<Slot>()
    @Published var login: Slot?
    @Published var loginFailed: Provider?
    private var refreshTasks: [Provider:Task<Void,Never>] = [:]
    var changed: (() -> Void)?
    private var timer: Timer?
    @Published var currentCodexIdentity: String? { didSet { changed?() } }
    private var identifying = false
    private var nextIdentityCheck = Date.distantPast

    func isCurrent(_ slot: Slot) -> Bool {
        if slot.provider != .codex { return slot.index == 0 }
        guard let currentCodexIdentity else { return false }
        return readings[slot]?.identity == currentCodexIdentity
    }

    private func identifyCurrentAccount() {
        guard !identifying, !indices(.codex).isEmpty else { return }
        identifying = true
        nextIdentityCheck = now.addingTimeInterval(60)
        Task {
            let identity = await Task.detached(priority:.utility) {
                try? Clients.codex(at:nil,identityOnly:true).identity
            }.value
            identifying = false
            currentCodexIdentity = identity
        }
    }

    private var nextScan = Date.distantPast

    func indices(_ service: Provider) -> [Int] { accounts[service] ?? [0] }
    var slots: [Slot] { indices(selected).map { Slot(selected,$0) } }
    var isBusy: Bool { slots.contains(where: busy.contains) }
    var addIndex: Int {
        let current = indices(selected)
        if selected == .codex { return (current.max() ?? 0) + 1 }
        for (candidate,index) in current.enumerated() where candidate != index { return candidate }
        return current.count
    }
    func duplicate(_ slot: Slot) -> Bool { duplicates.contains(slot) }
    func visibleWindows(_ slot: Slot) -> [Window] {
        if duplicate(slot) { return [] }
        return readings[slot]?.windows ?? []
    }
    var timeLabel: String {
        if login?.provider == selected { return "等待浏览器登录" }
        if loginFailed == selected { return "登录未完成" }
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
        if now >= nextIdentityCheck { identifyCurrentAccount() }
        if preferences.showTimer || preferences.forecast || notices.map(\.id) != oldNotices { changed?() }
        if now >= nextScan {
            nextScan = now.addingTimeInterval(300)
            for service in services { refresh(service) }
        } else {
            for (slot,r) in readings where r.windows.contains(where: {
                guard let end = $0.reset else { return false }
                return end > previous && end <= now
            }) { update(slot) }
        }
    }
    func refresh(_ service: Provider) {
        if service == .codex { identifyCurrentAccount() }
        for i in indices(service) { update(Slot(service,i)) }
    }
    private func update(_ slot: Slot) {
        guard services.contains(slot.provider), login != slot, busy.insert(slot).inserted else { return }
        // Only one quota query per service runs at a time, even on a manual refresh.
        let previous = refreshTasks[slot.provider]
        refreshTasks[slot.provider] = Task {
            await previous?.value
            let result = await Task.detached(priority:.utility) { Clients.load(slot.provider,index:slot.index) }.value
            accept(slot, result)
        }
    }
    func accept(_ slot: Slot, _ result: Reading) {
        if editingAccount == slot && readings[slot]?.identity != result.identity { editingAccount = nil }
        readings[slot] = result
        var seen = Set<String>()
        for index in indices(slot.provider) {
            let entry = Slot(slot.provider,index)
            if let key = readings[entry]?.identity, !seen.insert(key).inserted { duplicates.insert(entry) }
            else { duplicates.remove(entry) }
        }
        now = Date()
        updated[slot] = result.issue == nil ? now : nil
        busy.remove(slot)
        changed?()
    }

    func makePrimary(_ slot: Slot) {
        let profiles = indices(.codex)
        guard slot.provider == .codex, profiles.contains(slot.index), !duplicate(slot) else { return }
        accounts[.codex] = [slot.index] + profiles.filter { $0 != slot.index }.sorted()
        defaults.set(slot.index,forKey:"primaryCodexProfile")
        changed?()
    }

    func connect(_ index: Int) {
        let slot = Slot(selected,index)
        guard login == nil, let home = Clients.home(slot.provider,index), !busy.contains(slot) else { return }
        login = slot
        loginFailed = nil
        Task {
            let response = await Task.detached(priority:.userInitiated) {
                try? Clients.connect(slot.provider,at:home) { url in
                    Task { @MainActor in NSWorkspace.shared.open(url) }
                }
            }.value
            login = nil
            let existing = indices(slot.provider)
            if let response {
                if !existing.contains(index) {
                    let connected = slot.provider == .codex ? existing + [index] : (existing + [index]).sorted()
                    accounts[slot.provider] = connected
                    defaults.set(connected.filter { $0 > 0 },forKey:slot.provider.accountsKey)
                }
                accept(slot,response)
            } else {
                loginFailed = slot.provider
                if existing.contains(index) { update(slot) }
            }
        }
    }
}
