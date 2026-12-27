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
        static func current(_ provider:Provider) -> Slot { Slot(provider,0) }
        var isClient:Bool { index == 0 }
        var title: String { isClient ? "当前账号" : "账号 \(index)" }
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
    enum Guide { case services, display }
    @Published private(set) var guide: Guide?
    @Published private(set) var showTimeHint: Bool

    func chooseService(_ provider:Provider) {
        guard guide == .services else { return }
        selected = provider
        guide = .display
        changed?()
    }

    func previousStep() {
        guard guide == .display else { return }
        guide = .services
        changed?()
    }

    func finishGuide() {
        guard guide != nil else { return }
        defaults.set(true,forKey:"guideCompleted")
        guide = nil
        changed?()
    }

    func dismissTimeHint() {
        showTimeHint = false
        defaults.set(true,forKey:"timeHintSeen")
        changed?()
    }

    // An explicit managed selection wins. Otherwise keep using the same
    // identity's CLI selection, including an intentionally empty set.
    func selectionKey(_ slot:Slot,identity:String? = nil) -> String {
        let own = slot.preferenceKey
        if !slot.isClient && preferences.selected[own] != nil { return own }
        guard let id = identity ?? readings[slot]?.identity ?? identities[own] else { return own }
        let shared = Slot.current(slot.provider).preferenceKey + "." + id
        return slot.isClient || preferences.selected[shared] != nil ? shared : own
    }

    func nickname(_ slot: Slot) -> String? {
        guard let key = displayReading(slot)?.identity ?? identities[slot.preferenceKey] else { return nil }
        return nicknames[key]
    }

    func rename(_ slot:Slot, to draft:String) {
        guard let key = displayReading(slot)?.identity else { return }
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
        // Decide once, before the first refresh creates cache or preference keys.
        if defaults.object(forKey:"guideCompleted") == nil {
            let upgrading = ["showUpgradeNotice","menuPreferences","timeHintSeen","accountNicknames","codexNicknames","aihotNotifications"].contains {
                defaults.object(forKey:$0) != nil
            } || Provider.allCases.contains { !Clients.configured($0,defaults).isEmpty || defaults.data(forKey:"aihot." + $0.tool) != nil }
            defaults.set(upgrading,forKey:"guideCompleted")
        }
        guide = defaults.bool(forKey:"guideCompleted") ? nil : .services
        self.showTimeHint = !defaults.bool(forKey:"timeHintSeen")
        self.preferences = MenuPreferences.load(defaults)
        self.accounts = Dictionary(uniqueKeysWithValues:Provider.allCases.map { ($0,Clients.configured($0,defaults)) })
        notifications = defaults.bool(forKey:"aihotNotifications")
        for service in Provider.allCases {
            identifyDuplicates(service)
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
        Provider.allCases.compactMap { provider in
            resets[provider]?.notices(for:provider,at:now).min { $0.displayOrder < $1.displayOrder }
        }
    }
    var activeNotice: ResetNotice? { notices.first { $0.provider == selected } }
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
                let reply = await ResetClient.fetch(service,etag:cache.detailsETag)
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
    private var managedTasks: [Provider:Task<Void,Never>] = [:]
    var changed: (() -> Void)?
    private var timer: Timer?
    private var nextScan = Date.distantPast
    private var nextIdentityScan = Date.distantPast
    private var identityTasks: [Provider:Task<Void,Never>] = [:]
    private enum ClientChange { case observed(String), discard }
    private var pendingChange: [Provider:ClientChange] = [:]

    func isCurrent(_ slot:Slot) -> Bool {
        guard let id = readings[.current(slot.provider)]?.identity, !duplicate(slot) else { return false }
        return slot.isClient || identities[slot.preferenceKey] == id
    }

    // Older versions could register the same identity twice. The original
    // slot owns the number and pins even if a later login has a newer reading.
    private func identifyDuplicates(_ provider:Provider) {
        var seen = Set<String>()
        for index in indices(provider) {
            let slot = Slot(provider,index)
            if let id = identities[slot.preferenceKey], !seen.insert(id).inserted { duplicates.insert(slot) }
            else { duplicates.remove(slot) }
        }
    }

    func displayReading(_ slot:Slot) -> Reading? {
        guard !slot.isClient, !duplicate(slot), let id = identities[slot.preferenceKey] else { return readings[slot] }
        let current = Slot.current(slot.provider)
        var source = slot
        for candidate in [current] + duplicates where candidate.provider == slot.provider {
            guard let sample = readings[candidate], sample.identity == id, sample.issue == nil else { continue }
            if readings[source] == nil || readings[source]?.issue != nil ||
                (updated[candidate] ?? .distantPast) > (updated[source] ?? .distantPast) {
                source = candidate
            }
        }
        return readings[source]
    }

    func indices(_ service: Provider) -> [Int] { accounts[service] ?? [] }
    func slots(for service:Provider) -> [Slot] {
        let managed = indices(service).map { Slot(service,$0) }
        let client = Slot.current(service)
        if readings[client]?.identity == nil || managed.contains(where:isCurrent) { return managed }
        return [client] + managed
    }
    var slots: [Slot] { slots(for:selected) }
    var visibleSlots: [Slot] { slots.filter { !duplicate($0) } }
    // A manual CLI refresh is available even while managed accounts are updating.
    var isBusy: Bool { busy.contains(.current(selected)) }
    var addIndex: Int {
        let current = indices(selected)
        for (offset,index) in current.enumerated() where offset + 1 != index { return offset + 1 }
        return current.count + 1
    }
    func duplicate(_ slot: Slot) -> Bool { duplicates.contains(slot) }
    func visibleWindows(_ slot: Slot) -> [Window] {
        if duplicate(slot) { return [] }
        return displayReading(slot)?.windows ?? []
    }
    var timeLabel: String {
        if login?.provider == selected { return "等待浏览器登录" }
        if loginMessage?.provider == selected { return loginMessage?.text ?? "" }
        if busy.contains(where:{ $0.provider == selected }) { return "正在更新" }
        guard let d = (slots + [.current(selected)]).compactMap({ updated[$0] }).max() else { return "" }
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
        update(.current(service))
        if loginMessage?.provider == service { loginMessage = nil }
        for i in indices(service) { update(Slot(service,i)) }
    }
    // Identity checks never wait for slow managed quota requests. A newer
    // full reading cancels the pending probe before it can replace the result.
    func checkIdentity(_ service:Provider) {
        guard identityTasks[service] == nil else { return }
        let slot = Slot.current(service)
        identityTasks[service] = Task {
            let result = await Task.detached(priority:.utility) { try Clients.currentIdentity(service) }.result
            guard !Task.isCancelled else { return }
            identityTasks[service] = nil
            switch result {
            case .failure(let error):
                clearCurrent(service,issue:error as? ReadIssue ?? .unavailable)
            case .success(let id):
                guard let id else { clearCurrent(service,issue:.unidentified); return }
                // A switch back to the cached account also supersedes an in-flight query.
                if busy.contains(slot) { pendingChange[service] = .observed(id) }
                guard readings[slot]?.identity != id else { return }
                clearCurrent(service,issue:nil)
                update(slot)
            }
        }
    }

    private func clearCurrent(_ service:Provider,issue:ReadIssue?) {
        let slot = Slot.current(service)
        if busy.contains(slot), issue != nil { pendingChange[service] = .discard }
        readings[slot] = issue.map(Reading.failed)
        updated[slot] = nil
        endUnavailableEdit()
        if issue == .missing { missingTool.insert(service) }
        else { missingTool.remove(service) }
        changed?()
    }

    private func endUnavailableEdit() {
        guard let slot = editingAccount else { return }
        if displayReading(slot)?.identity == nil || !visibleSlots.contains(slot) { editingAccount = nil }
    }

    private func update(_ slot:Slot) {
        guard slot.isClient || indices(slot.provider).contains(slot.index), login != slot, busy.insert(slot).inserted else { return }
        // The current client must never queue behind an independent login.
        // Only managed profiles share a serial queue, one per service.
        if slot.isClient {
            let service = slot.provider
            identityTasks.removeValue(forKey:service)?.cancel()
            Task {
                let result = await Task.detached(priority:.utility) { Clients.loadCurrent(service) }.value
                // Respect any probe started after the full query, including logout.
                if let probe = identityTasks[service] { await probe.value }
                switch pendingChange.removeValue(forKey:service) {
                case .discard:
                    busy.remove(slot)
                    changed?()
                case .observed(let id) where result.identity != id:
                    busy.remove(slot)
                    update(slot)
                default:
                    accept(slot,result)
                }
            }
            return
        }
        let previous = managedTasks[slot.provider]
        managedTasks[slot.provider] = Task {
            await previous?.value
            let profile = Clients.profile(slot.provider,slot.index,defaults)
            let result = await Task.detached(priority:.utility) {
                Clients.load(slot.provider,index:slot.index,profile:profile)
            }.value
            accept(slot,result)
        }
    }

    func accept(_ slot: Slot, _ reading: Reading) {
        guard slot.isClient || indices(slot.provider).contains(slot.index) else { return }
        var result = reading
        if let key = reading.identity {
            // A different login must not inherit this account's alias or menu selection.
            let saved = identities[slot.preferenceKey]
            if !slot.isClient, let saved, saved != key && saved != reading.legacyIdentity {
                result = .failed(.wrongAccount)
            } else if saved != key {
                // Move the old alias once. A later workspace with the same display
                // name cannot inherit it from the email-based nickname table.
                if let old = reading.legacyIdentity, let alias = nicknames.removeValue(forKey:old) {
                    if nicknames[key] == nil { nicknames[key] = alias }
                    defaults.set(nicknames,forKey:"accountNicknames")
                }
                if !slot.isClient {
                    identities[slot.preferenceKey] = key
                    defaults.set(identities,forKey:"managedIdentities")
                } else {
                    let destination = selectionKey(slot,identity:key)
                    var migrated = preferences
                    var sources = [slot.preferenceKey]
                    if let old = reading.legacyIdentity { sources.insert(selectionKey(slot,identity:old),at:0) }
                    for source in sources where source != destination {
                        if let pins = migrated.selected.removeValue(forKey:source), migrated.selected[destination] == nil {
                            migrated.selected[destination] = pins
                        }
                    }
                    if migrated != preferences { preferences = migrated }
                }
            }
        } else if reading.issue == nil || !reading.windows.isEmpty {
            result = .failed(.unidentified)
        }
        if reading.issue == .missing { missingTool.insert(slot.provider) }
        else if slot.isClient || reading.identity != nil { missingTool.remove(slot.provider) }
        if editingAccount == slot && readings[slot]?.identity != result.identity { editingAccount = nil }
        readings[slot] = result
        identifyDuplicates(slot.provider)
        endUnavailableEdit()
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
                !$0.isClient && $0.provider == slot.provider && identities[$0.preferenceKey] == nil
            }) {
                await managedTasks[slot.provider]?.value
            }
            if !finishLogin(slot,response,attempt:attempt) {
                // Only discard the new, unregistered attempt. Never touch a prior profile.
                try? FileManager.default.removeItem(at:home)
            }
        }
    }

    @discardableResult
    func finishLogin(_ slot: Slot, _ response: Result<Reading,ReadIssue>, attempt:UUID) -> Bool {
        guard !slot.isClient, login == slot else { return false }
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
            }
            accept(slot,reading)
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
