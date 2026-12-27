import Foundation

private final class Child {
    let task = Process()
    private let timeout: DispatchWorkItem
    private let input = Pipe()
    private let output = Pipe()
    private var pending = Data()

    init(_ provider: Provider, args: [String], home: URL?, seconds: Int = 30, terminal: FileHandle? = nil, expectedEmail:String? = nil, directory:URL? = nil) throws {
        let fm = FileManager.default
        let user = fm.homeDirectoryForCurrentUser.path
        let paths = [user + "/.local/bin","/opt/homebrew/bin","/usr/local/bin","/usr/bin","/bin","/usr/sbin","/sbin"]
        guard let path = paths.map({ $0 + "/" + provider.tool }).first(where: fm.isExecutableFile) else { throw ReadIssue.missing }
        let task = self.task
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        let inherited = ProcessInfo.processInfo.environment
        var env = inherited.filter { ["HOME","USER","LOGNAME","TMPDIR","SHELL","LANG","HTTPS_PROXY","HTTP_PROXY","NO_PROXY","SSL_CERT_FILE"].contains($0.key) }
        env["PATH"] = paths.joined(separator: ":")
        env["LANG"] = "en_US.UTF-8"
        env["TERM"] = terminal == nil ? "dumb" : "xterm-256color"
        // Follow the caller's CLI configuration only for its current account.
        // Managed logins always override it with their own directory.
        let key = provider.profileVariable
        env[key] = home?.path ?? inherited[key]
        if let expectedEmail { env["QUOTABAR_EXPECTED_EMAIL"] = expectedEmail }
        task.environment = env
        task.currentDirectoryURL = directory ?? fm.temporaryDirectory
        task.standardError = terminal ?? .nullDevice
        if let terminal {
            task.standardInput = terminal
            task.standardOutput = terminal
        } else {
            task.standardInput = input
            task.standardOutput = output
        }
        timeout = DispatchWorkItem { [weak task] in
            if let task, task.isRunning { task.terminate() }
        }
        try task.run()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline:.now() + .seconds(seconds), execute:timeout)
    }

    func stop() {
        timeout.cancel()
        try? input.fileHandleForWriting.close()
        if task.isRunning { task.terminate() }
    }

    func finish() throws -> Data {
        defer { stop() }
        try input.fileHandleForWriting.close()
        let result = try output.fileHandleForReading.readToEnd() ?? Data()
        task.waitUntilExit()
        if task.terminationReason == .uncaughtSignal { throw ReadIssue.timeout }
        return result
    }

    static func call(_ provider: Provider, _ args: [String], at home:URL?) throws -> Data {
        let result = try Child(provider,args:args,home:home).finish()
        guard !result.isEmpty else { throw ReadIssue.unavailable }
        return result
    }

    func send(_ request: Object) throws {
        var data = try JSONSerialization.data(withJSONObject: request)
        data.append(10)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    private func message() throws -> Object {
        while true {
            if let index = pending.firstIndex(of: 10) {
                let line = pending.prefix(upTo: index)
                pending.removeSubrange(...index)
                if line.isEmpty { continue }
                return try Parse.object(line)
            }
            let data = output.fileHandleForReading.availableData
            guard !data.isEmpty else { throw ReadIssue.unavailable }
            pending.append(data)
        }
    }
    func request(_ id: Int, _ method: String, params: Object = [:]) throws -> Object {
        try send(["id":id, "method":method, "params":params])
        while true {
            let obj = try message()
            guard obj["id"] as? Int == id else { continue }
            guard let result = obj["result"] as? Object else { throw ReadIssue.unavailable }
            return result
        }
    }

    func awaitLogin(_ id: String) throws {
        while true {
            let obj = try message()
            guard obj["method"] as? String == "account/login/completed",
                  let params = obj["params"] as? Object, params["loginId"] as? String == id else { continue }
            guard params["success"] as? Bool == true else { throw ReadIssue.signedOut }
            return
        }
    }
}

enum Clients {
    static let appVersion = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.3.1"

    static func home(_ provider: Provider, _ index: Int, profile:UUID? = nil) -> URL? {
        // Existing managed directories start at 2. Keep the path and preference keys unchanged.
        guard index > 0, index < Int.max else { return nil }
        let name = profile?.uuidString ?? String(index+1)
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appending(path:"QuotaBar/\(provider.rawValue)/\(name)",directoryHint:.isDirectory)
    }

    static func profileKey(_ provider:Provider,_ index:Int) -> String { "profile.\(provider.tool).\(index)" }

    static func profile(_ provider:Provider,_ index:Int,_ settings:UserDefaults) -> UUID? {
        settings.string(forKey:profileKey(provider,index)).flatMap(UUID.init(uuidString:))
    }

    static func configured(_ service:Provider, _ settings:UserDefaults = .standard) -> [Int] {
        let connected = settings.array(forKey:service.accountsKey) as? [Int] ?? []
        return Set(connected.filter { $0 > 0 && $0 < Int.max }).sorted()
    }

    static func connect(_ provider:Provider, at home:URL, open:@escaping @Sendable (URL) -> Void) throws -> Reading {
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        if provider == .codex { return try codex(at:home,login:open) }
        let args = provider == .claude ? ["auth","login","--claudeai"] : ["login"]
        let login = try Child(provider,args:args,home:home,seconds:300)
        _ = try login.finish()
        guard login.task.terminationStatus == 0 else { throw ReadIssue.signedOut }
        return try provider == .claude ? claude(at:home) : antigravity(at:home)
    }

    // The minute check skips quota requests when the login has not changed.
    static func currentIdentity(_ provider:Provider) throws -> String? {
        switch provider {
        case .codex:
            let client = try Child(.codex,args:["app-server","--listen","stdio://"],home:nil,seconds:10)
            defer { client.stop() }
            try initialize(client)
            return Parse.codex(response:try codexAccount(client),limits:[:]).identity
        case .claude:
            return Parse.claude(auth:try claudeAccount(at:nil),usage:"",now:Date()).identity
        case .agy:
            return Reading(plan:nil,windows:[]).identifying(.agy,email:try antigravityAccount(at:nil)).identity
        }
    }

    private static func initialize(_ client:Child) throws {
        _ = try client.request(1, "initialize", params:["clientInfo":["name":"quotabar","title":"QuotaBar","version":appVersion]])
        try client.send(["method":"initialized","params":[:]])
    }

    private static func codexAccount(_ client:Child) throws -> Object {
        let auth = try client.request(3,"account/read",params:["refreshToken":false])
        guard let acct = auth["account"] as? Object else { throw ReadIssue.signedOut }
        guard (acct["type"] as? String)?.lowercased().hasPrefix("chatgpt") == true else { throw ReadIssue.unsupported }
        return auth
    }

    private static func claudeAccount(at home:URL?) throws -> Object {
        let status = try Child(.claude,args:["auth","status","--json"],home:home,seconds:home == nil ? 10 : 30)
        let text = try status.finish()
        guard status.task.terminationStatus == 0 else { throw ReadIssue.signedOut }
        let auth = try Parse.object(text)
        guard auth["loggedIn"] as? Bool == true else { throw ReadIssue.signedOut }
        guard auth["authMethod"] as? String == "claude.ai" else { throw ReadIssue.unsupported }
        // A stored login can still be listed after its absolute end date.
        if let raw = auth["loginExpiresAt"] as? String,
           let end = (try? Date(raw,strategy:.iso8601.time(includingFractionalSeconds:true))) ?? (try? Date(raw,strategy:.iso8601)),
           end <= Date() { throw ReadIssue.signedOut }
        return auth
    }

    private static func antigravityAccount(at home:URL?) throws -> String? {
        let status = try Child(.agy,args:["login","--status"],home:home,seconds:home == nil ? 10 : 30)
        let text = try status.finish()
        guard status.task.terminationStatus == 0 else { throw ReadIssue.signedOut }
        return Parse.antigravityEmail(String(decoding:text,as:UTF8.self))
    }

    static func codex(at location: URL?, login: (@Sendable (URL) -> Void)? = nil) throws -> Reading {
        if login != nil && location == nil { throw ReadIssue.unavailable }
        let client = try Child(.codex, args:["app-server","--listen","stdio://"], home:location, seconds: login == nil ? 30 : 300)
        defer { client.stop() }
        try initialize(client)
        if let login {
            let answer = try client.request(2,"account/login/start",params:["type":"chatgpt"])
            guard let raw = answer["authUrl"] as? String, let url = URL(string:raw),
                  url.scheme == "https", let host = url.host,
                  ["auth.openai.com", "chatgpt.com", "auth0.openai.com"].contains(host),
                  let loginID = answer["loginId"] as? String else { throw ReadIssue.badData }
            login(url)
            try client.awaitLogin(loginID)
        }
        let response = try codexAccount(client)
        do {
            let limits = try client.request(4,"account/rateLimits/read")
            return Parse.codex(response:response,limits:limits)
        } catch {
            // The sign-in was verified even if the separate quota request failed.
            var reading = Parse.codex(response:response,limits:[:])
            reading.issue = error as? ReadIssue ?? .unavailable
            return reading
        }
    }

    static func claude(at home:URL?) throws -> Reading {
        let auth = try claudeAccount(at:home)
        let reading:Reading
        do {
            let bytes = try Child.call(.claude, ["--safe-mode","--strict-mcp-config","--settings",
                #"{"remoteControlAtStartup":false,"disableAllHooks":true}"#, "--no-session-persistence","/usage"],at:home)
            reading = Parse.claude(auth:auth,usage:String(decoding:bytes,as:UTF8.self),now:Date())
        } catch {
            var failure = Parse.claude(auth:auth,usage:"",now:Date())
            failure.issue = error as? ReadIssue ?? .unavailable
            reading = failure
        }
        if home == nil {
            // /usage has no account field. Compare the login lifetime as well
            // as the identity so a sign-out and return to A invalidates the sample.
            let current = try claudeAccount(at:nil)
            guard let id = reading.identity,
                  Parse.claude(auth:current,usage:"",now:Date()).identity == id,
                  (auth["loginExpiresAt"] as? String) == (current["loginExpiresAt"] as? String)
            else { return .failed(.unavailable) }
        }
        return reading
    }

    static func antigravity(at home:URL?) throws -> Reading {
        guard let email = try antigravityAccount(at:home) else { throw ReadIssue.unidentified }
        let reading: Reading
        do { reading = try antigravityQuota(at:home,email:email) }
        catch ReadIssue.wrongAccount { return .failed(.unavailable) }
        catch { reading = .failed(error as? ReadIssue ?? .unavailable) }
        return reading.identifying(.agy,email:email)
    }

    // The official statusLine includes both plan_tier and quota.
    // Its command applies to this process only. No input, prompt or project is sent.
    private static func antigravityQuota(at home:URL?,email:String) throws -> Reading {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path:"QuotaBar-" + UUID().uuidString, directoryHint:.isDirectory)
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:folder) }
        let response = folder.appending(path:"quota.json")
        let path = response.path.replacingOccurrences(of:"'",with:"'\\''")
        let command = "/usr/bin/jq -ce 'select(.quota | type == \"object\" and length > 0) | if (.email // \"\" | ascii_downcase) == (env.QUOTABAR_EXPECTED_EMAIL | ascii_downcase) then {plan_tier,quota} else {mismatch:true} end' > '\(path)'"
        // A separate title command would also receive the full status payload.
        let options: Object = [
            "title":["enabled":false],
            "statusLine":["command":command,"type":"command","enabled":true]
        ]
        let arg = String(decoding:try JSONSerialization.data(withJSONObject:options),as:UTF8.self)
        var master:Int32 = -1, slave:Int32 = -1
        var size = winsize(ws_row:35,ws_col:135,ws_xpixel:0,ws_ypixel:0)
        guard openpty(&master,&slave,nil,nil,&size) == 0 else { throw ReadIssue.unavailable }
        let screen = FileHandle(fileDescriptor:master, closeOnDealloc:true)
        let terminal = FileHandle(fileDescriptor:slave,closeOnDealloc:true)
        let child = try Child(.agy,args:["--no-server","--settings",arg],home:home,seconds:18,terminal:terminal,expectedEmail:email,directory:folder)
        defer { child.stop(); try? screen.close(); try? terminal.close() }
        let deadline = DispatchTime.now() + .seconds(16)
        var latest: Reading?
        while child.task.isRunning && DispatchTime.now() < deadline {
            var fd = pollfd(fd:master,events:Int16(POLLIN),revents:0)
            if poll(&fd,1,160) > 0 && (fd.revents & Int16(POLLIN)) != 0 {
                var discard = [UInt8](repeating:0,count:8192)
                _ = Darwin.read(master,&discard,discard.count)
            }
            if let data = try? Data(contentsOf:response), data.last == 10 {
                if try Parse.object(data)["mismatch"] as? Bool == true { throw ReadIssue.wrongAccount }
                let sample = try Parse.antigravity(data)
                if sample.plan != nil && sample.issue == nil { return sample }
                latest = sample
            }
        }
        if let latest { return latest }
        throw ReadIssue.unavailable
    }

    static func load(_ provider: Provider, index: Int, profile:UUID?) -> Reading {
        guard let location = home(provider,index,profile:profile), FileManager.default.fileExists(atPath:location.path) else { return .failed(.signedOut) }
        return read(provider,at:location)
    }

    static func loadCurrent(_ provider:Provider) -> Reading {
        let result = read(provider,at:nil)
        guard let id = result.identity else {
            return .failed(result.issue ?? .unidentified)
        }
        // Claude already rechecked the session and identity together.
        if provider == .claude { return result }
        do {
            guard try currentIdentity(provider) == id else { return .failed(.unavailable) }
            return result
        } catch let issue as ReadIssue { return .failed(issue) }
        catch { return .failed(.unavailable) }
    }

    private static func read(_ provider:Provider,at location:URL?) -> Reading {
        do {
            switch provider {
            case .codex: return try codex(at:location)
            case .claude: return try claude(at:location)
            case .agy: return try antigravity(at:location)
            }
        } catch let error as ReadIssue { return .failed(error) }
        catch { return .failed(.unavailable) }
    }
}
