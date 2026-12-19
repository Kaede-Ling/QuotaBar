import Foundation

private final class Child {
    let task = Process()
    private let timeout: DispatchWorkItem
    private let input = Pipe()
    private let output = Pipe()
    private var pending = Data()

    init(_ provider: Provider, args: [String], home: URL? = nil, seconds: Int = 30, terminal: FileHandle? = nil) throws {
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
        if provider == .codex { env["CODEX_HOME"] = home?.path ?? inherited["CODEX_HOME"] }
        task.environment = env
        task.currentDirectoryURL = fm.temporaryDirectory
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

    static func call(_ provider: Provider, _ args: [String]) throws -> Data {
        let child = try Child(provider, args: args)
        defer { child.stop() }
        try child.input.fileHandleForWriting.close()
        let result = try child.output.fileHandleForReading.readToEnd() ?? Data()
        child.task.waitUntilExit()
        if child.task.terminationReason == .uncaughtSignal { throw ReadIssue.timeout }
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
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path:"QuotaBar/Codex",directoryHint:.isDirectory)
    }
    static func home(_ index: Int) -> URL? {
        index == 0 ? nil : root.appending(path: String(index + 1),directoryHint:.isDirectory)
    }

    static func configured(_ settings: UserDefaults = .standard) -> [Int] {
        let connected = settings.array(forKey:"connectedAccounts") as? [Int] ?? []
        return [0] + [1,2].filter(connected.contains)
    }

    static func codex(at location: URL?, login: (@Sendable (URL) -> Void)? = nil) throws -> Reading {
        let client = try Child(.codex, args:["app-server","--listen","stdio://"], home:location, seconds: login == nil ? 30 : 300)
        defer { client.stop() }
        _ = try client.request(1, "initialize", params:["clientInfo":["name":"quotabar","title":"QuotaBar","version":"1.0"]])
        try client.send(["method":"initialized","params":[:]])
        if let login {
            let answer = try client.request(2,"account/login/start",params:["type":"chatgpt"])
            guard let raw = answer["authUrl"] as? String, let url = URL(string:raw),
                  url.scheme == "https", let host = url.host,
                  ["auth.openai.com", "chatgpt.com", "auth0.openai.com"].contains(host),
                  let loginID = answer["loginId"] as? String else { throw ReadIssue.badData }
            login(url)
            try client.awaitLogin(loginID)
        }
        let auth = try client.request(3,"account/read",params:["refreshToken":false])
        guard let acct = auth["account"] as? Object else { throw ReadIssue.signedOut }
        guard (acct["type"] as? String)?.lowercased().hasPrefix("chatgpt") == true else { throw ReadIssue.unsupported }
        do {
            let limits = try client.request(4,"account/rateLimits/read")
            return Parse.codex(account:acct,limits:limits)
        } catch {
            // The sign-in was verified even if the separate quota request failed.
            var reading = Parse.codex(account:acct,limits:[:])
            reading.issue = error as? ReadIssue ?? .unavailable
            return reading
        }
    }

    static func claude() throws -> Reading {
        let auth = try Parse.object(Child.call(.claude, ["auth","status","--json"]))
        guard auth["loggedIn"] as? Bool == true else { throw ReadIssue.signedOut }
        guard auth["authMethod"] as? String == "claude.ai" else { throw ReadIssue.unsupported }
        let bytes = try Child.call(.claude, ["--safe-mode","--strict-mcp-config","--settings",
            #"{"remoteControlAtStartup":false,"disableAllHooks":true}"#, "--no-session-persistence","/usage"])
        return Parse.claude(auth: auth, usage:String(decoding:bytes,as:UTF8.self), now:Date())
    }

    // The official statusLine is the only agy response containing both plan_tier and quota.
    // Its command applies to this process only. No input, prompt or project is sent.
    static func antigravity() throws -> Reading {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path:"QuotaBar-" + UUID().uuidString, directoryHint:.isDirectory)
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:folder) }
        let response = folder.appending(path:"quota.json")
        let path = response.path.replacingOccurrences(of:"'",with:"'\\''")
        let command = "/usr/bin/jq -ce 'select(.quota | type == \"object\" and length > 0) | {plan_tier,quota}' > '\(path)'"
        let options: Object = ["statusLine":["command":command,"type":"command","enabled":true]]
        let arg = String(decoding:try JSONSerialization.data(withJSONObject:options),as:UTF8.self)
        var master:Int32 = -1, slave:Int32 = -1
        var size = winsize(ws_row:35,ws_col:135,ws_xpixel:0,ws_ypixel:0)
        guard openpty(&master,&slave,nil,nil,&size) == 0 else { throw ReadIssue.unavailable }
        let screen = FileHandle(fileDescriptor:master, closeOnDealloc:true)
        let terminal = FileHandle(fileDescriptor:slave,closeOnDealloc:true)
        let child = try Child(.agy,args:["--settings",arg],seconds:18,terminal:terminal)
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
                let sample = try Parse.antigravity(data)
                if sample.plan != nil && sample.issue == nil { return sample }
                latest = sample
            }
        }
        if let latest { return latest }
        throw ReadIssue.unavailable
    }

    static func load(_ provider: Provider, index: Int = 0) -> Reading {
        do {
            switch provider {
            case .codex: return try codex(at:home(index))
            case .claude: return try claude()
            case .agy: return try antigravity()
            }
        } catch let error as ReadIssue { return .failed(error) }
        catch { return .failed(.unavailable) }
    }
}
