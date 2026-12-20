import AppKit
import SwiftUI

@MainActor final class Monitor: ObservableObject {
    struct Slot: Hashable, Sendable {
        var provider: Provider
        var index: Int
        init(_ provider: Provider, _ index: Int = 1) {
            self.provider = provider
            self.index = index
        }
        var title: String { "账号 \(index)" }
    }

    private let defaults: UserDefaults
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

    private var identities: [String:String]
    @Published private(set) var showUpgradeNotice: Bool
    @Published private(set) var showTimeHint: Bool

    func dismissUpgradeNotice() {
        showUpgradeNotice = false
        defaults.set(false,forKey:"showUpgradeNotice")
        changed?()
    }

    func dismissTimeHint() {
        showTimeHint = false
        defaults.set(true,forKey:"timeHintSeen")
        changed?()
    }

    func nickname(_ slot: Slot) -> String? {
        guard let key = readings[slot]?.identity ?? identities[slot.preferenceKey] else { return nil }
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
        self.identities = defaults.dictionary(forKey:"managedIdentities") as? [String:String] ?? [:]
        if defaults.object(forKey:"showUpgradeNotice") == nil {
            let upgrading = ["menuPreferences","accountNicknames","codexNicknames","aihotNotifications"].contains {
                defaults.object(forKey:$0) != nil
            } || Provider.allCases.contains { !Clients.configured($0,defaults).isEmpty || defaults.data(forKey:"aihot." + $0.tool) != nil }
            defaults.set(upgrading,forKey:"showUpgradeNotice")
        }
        self.showUpgradeNotice = defaults.bool(forKey:"showUpgradeNotice")
        self.showTimeHint = !defaults.bool(forKey:"timeHintSeen")
        self.preferences = MenuPreferences.load(defaults)
        self.accounts = Dictionary(uniqueKeysWithValues:Provider.allCases.map { ($0,Clients.configured($0,defaults)) })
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
        let numbered = numberedServices
        let usage = MenuArtwork.groups(items).flatMap { group in
            group.enumerated().map { index, item in
                let arc = group.count == 2 && preferences.style != .number ? (index == 0 ? "上弧" : "下弧") : nil
                let current = isCurrent(item.slot) ? " · 命令行当前账号" : ""
                return item.detail(at:now,mode:preferences.mode,numbered:numbered.contains(item.slot.provider),arc:arc) + current
            }
        }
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
    @Published var accounts: [Provider:[Int]]
    @Published var readings: [Slot: Reading] = [:]
    private var duplicates = Set<Slot>()
    @Published var updated: [Slot: Date] = [:]
    @Published var busy = Set<Slot>()
    @Published var login: Slot?
    @Published var loginMessage: (provider:Provider, text:String)?
    @Published var missingTool = Set<Provider>()
    private var refreshTasks: [Provider:Task<Void,Never>] = [:]
    var changed: (() -> Void)?
    private var timer: Timer?
    private var nextScan = Date.distantPast
    private var nextIdentityScan = Date.distantPast
    private var checkingIdentity = Set<Provider>()
    @Published private(set) var currentIdentities: [Provider:String] = [:]

    func isCurrent(_ slot:Slot) -> Bool {
        guard let id = currentIdentities[slot.provider], !duplicate(slot) else { return false }
        return readings[slot]?.identity == id
    }

    func setCurrentIdentity(_ id:String?, for provider:Provider) {
        guard currentIdentities[provider] != id else { return }
        currentIdentities[provider] = id
        changed?()
    }

    private func checkIdentity(_ provider:Provider) {
        guard timer != nil, !indices(provider).isEmpty, checkingIdentity.insert(provider).inserted else { return }
        Task {
            let id = await Task.detached(priority:.utility) { try? Clients.currentIdentity(provider) }.value
            checkingIdentity.remove(provider)
            setCurrentIdentity(id,for:provider)
        }
    }

    func indices(_ service: Provider) -> [Int] { accounts[service] ?? [] }
    var slots: [Slot] { indices(selected).map { Slot(selected,$0) } }
    var visibleSlots: [Slot] { slots.filter { !duplicate($0) } }
    var isBusy: Bool { slots.contains(where: busy.contains) }
    var addIndex: Int {
        let current = indices(selected)
        for (offset,index) in current.enumerated() where offset + 1 != index { return offset + 1 }
        return current.count + 1
    }
    func duplicate(_ slot: Slot) -> Bool { duplicates.contains(slot) }
    func visibleWindows(_ slot: Slot) -> [Window] {
        if duplicate(slot) { return [] }
        return readings[slot]?.windows ?? []
    }
    var timeLabel: String {
        if login?.provider == selected { return "等待浏览器登录" }
        if loginMessage?.provider == selected { return loginMessage?.text ?? "" }
        if isBusy { return "正在更新" }
        guard let d = slots.compactMap({ updated[$0] }).max() else { return "" }
        let minutes = Int(now.timeIntervalSince(d) / 60)
        return minutes < 1 ? "刚刚更新" : "\(minutes) 分钟前更新"
    }

    func start() {
        if notifications { setNotifications(true,request:false) }
        timer = Timer.scheduledTimer(withTimeInterval:10, repeats:true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }
    func tick() {
        let previous = now
        let oldNotices = notices.map(\.id)
        now = Date()
        updateResets()
        if preferences.showTimer || preferences.forecast || notices.map(\.id) != oldNotices { changed?() }
        if now >= nextScan {
            nextScan = now.addingTimeInterval(300)
            nextIdentityScan = now.addingTimeInterval(60)
            for service in Provider.allCases { refresh(service) }
        } else {
            if now >= nextIdentityScan {
                nextIdentityScan = now.addingTimeInterval(60)
                for service in Provider.allCases { checkIdentity(service) }
            }
            for (slot,r) in readings where r.windows.contains(where: {
                guard let end = $0.reset else { return false }
                return end > previous && end <= now
            }) { update(slot) }
        }
    }
    func refresh(_ service: Provider) {
        checkIdentity(service)
        if loginMessage?.provider == service { loginMessage = nil }
        for i in indices(service) { update(Slot(service,i)) }
    }
    private func update(_ slot: Slot) {
        guard slot.index > 0, indices(slot.provider).contains(slot.index), login != slot, busy.insert(slot).inserted else { return }
        // Only one quota query per service runs at a time, even on a manual refresh.
        let previous = refreshTasks[slot.provider]
        refreshTasks[slot.provider] = Task {
            await previous?.value
            let profile = Clients.profile(slot.provider,slot.index,defaults)
            let result = await Task.detached(priority:.utility) { Clients.load(slot.provider,index:slot.index,profile:profile) }.value
            accept(slot, result)
        }
    }
    func accept(_ slot: Slot, _ reading: Reading) {
        guard slot.index > 0, indices(slot.provider).contains(slot.index) else { return }
        var result = reading
        if let key = reading.identity {
            // A different login must not inherit this account's alias or menu selection.
            let saved = identities[slot.preferenceKey]
            if let saved, saved != key && saved != reading.legacyIdentity {
                result = .failed(.wrongAccount)
            } else if saved != key {
                // Move the old alias once. A later workspace with the same display
                // name cannot inherit it from the email-based nickname table.
                if let old = reading.legacyIdentity, let alias = nicknames.removeValue(forKey:old) {
                    if nicknames[key] == nil { nicknames[key] = alias }
                    defaults.set(nicknames,forKey:"accountNicknames")
                }
                identities[slot.preferenceKey] = key
                defaults.set(identities,forKey:"managedIdentities")
            }
        } else if reading.issue == nil || !reading.windows.isEmpty {
            result = .failed(.unidentified)
        }
        if reading.issue == .missing { missingTool.insert(slot.provider) }
        else { missingTool.remove(slot.provider) }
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

    func connect(_ index: Int) {
        let slot = Slot(selected,index)
        // Login writes to a new directory. Some clients also key credentials by path,
        // so adopt the verified directory in place instead of moving its contents.
        let attempt = UUID()
        guard login == nil, let home = Clients.home(slot.provider,index,profile:attempt), !busy.contains(slot),
              (index == addIndex || (indices(selected).contains(index) && readings[slot]?.issue != nil)) else { return }
        login = slot
        loginMessage = nil
        missingTool.remove(slot.provider)
        changed?()
        Task {
            let response = await Task.detached(priority:.userInitiated) { () -> Result<Reading, ReadIssue> in
                do {
                    return .success(try Clients.connect(slot.provider,at:home) { url in
                        Task { @MainActor in NSWorkspace.shared.open(url) }
                    })
                } catch { return .failure(error as? ReadIssue ?? .unavailable) }
            }.value
            // The first refresh after an upgrade may still be identifying older accounts.
            // Let it finish before judging whether this login is a duplicate.
            if case .success = response, busy.contains(where: {
                $0.provider == slot.provider && identities[$0.preferenceKey] == nil
            }) {
                await refreshTasks[slot.provider]?.value
            }
            if !finishLogin(slot,response,attempt:attempt) {
                // Only discard the new, unregistered attempt. Never touch a prior profile.
                try? FileManager.default.removeItem(at:home)
            }
        }
    }

    @discardableResult
    func finishLogin(_ slot: Slot, _ response: Result<Reading,ReadIssue>, attempt:UUID) -> Bool {
        guard login == slot else { return false }
        login = nil
        let service = slot.provider
        let existing = indices(service)
        func reject(_ message:String) -> Bool {
            loginMessage = (service,message)
            changed?()
            return false
        }
        switch response {
        case .success(let reading):
            guard let id = reading.identity else { return reject("无法确认账号身份") }
            let original = identities[slot.preferenceKey]
            if let original, original != id && original != reading.legacyIdentity { return reject("请登录原账号") }
            // Older versions allowed the same account in multiple slots.
            // A verified slot must still be able to renew its own authorization.
            if original == nil && existing.contains(where: { index in
                guard let saved = identities[Slot(service,index).preferenceKey] else { return false }
                return saved == id || saved == reading.legacyIdentity
            }) {
                return reject("账号已添加")
            }
            if existing.contains(slot.index) && original == nil {
                // A signed-out legacy profile has no verified identity to match against.
                preferences.selected[slot.preferenceKey] = []
            }
            defaults.set(attempt.uuidString,forKey:Clients.profileKey(service,slot.index))
            loginMessage = nil
            if !existing.contains(slot.index) {
                let connected = (existing + [slot.index]).sorted()
                accounts[service] = connected
                defaults.set(connected,forKey:service.accountsKey)
                if showUpgradeNotice { dismissUpgradeNotice() }
            }
            accept(slot,reading)
            checkIdentity(service)
            return true
        case .failure(.missing):
            missingTool.insert(service)
            changed?()
            return false
        case .failure:
            return reject("登录未完成")
        }
    }
}
