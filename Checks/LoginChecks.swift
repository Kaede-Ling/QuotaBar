import Foundation

extension Verify {
    // Exercise the client process against private, disposable directories.
    static func checkLogin() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true).resolvingSymlinksInPath()
        let bin = root.appending(path:".local/bin")
        guard fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == root.path,
              Clients.home(.claude,1)?.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") == true,
              !fm.fileExists(atPath:bin.path) else { throw ReadIssue.unavailable }
        try fm.createDirectory(at:bin,withIntermediateDirectories:true)
        let stub = bin.appending(path:"claude")
        let script = #"""
        #!/bin/bash
        set -eu
        file="$CLAUDE_CONFIG_DIR/account"
        if [ "$1 $2" = 'auth login' ]; then
            cp "$HOME/next" "$file"
            [ "$(cat "$file")" != cancel ] || exit 1
        elif [ "$1 $2" = 'auth status' ]; then
            if [ "$(basename "$CLAUDE_CONFIG_DIR")" = 2 ]; then
                while [ -f "$HOME/pause" ]; do sleep 0.02; done
            fi
            printf '{"loggedIn":true,"authMethod":"claude.ai","email":"%s"}\n' "$(cat "$file")"
        else
            if [ -f "$HOME/pause" ]; then touch "$HOME/callback"; fi
            echo "Current session: 24% used"
        fi
        """#
        try script.write(to:stub,atomically:true,encoding:.utf8)
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:stub.path)
        let domain = "QuotaBar.LoginCheck." + UUID().uuidString
        let prefs = UserDefaults(suiteName:domain)!
        defer { prefs.removePersistentDomain(forName:domain) }
        let model = Monitor(defaults:prefs)
        model.selected = .claude
        let slot = Monitor.Slot(.claude)
        func attempt(_ index:Int,_ name:String) async throws {
            try name.write(to:root.appending(path:"next"),atomically:true,encoding:.utf8)
            model.connect(index)
            while model.login != nil { try await Task.sleep(for:.milliseconds(20)) }
        }
        let account = "a@example.invalid"
        try await attempt(1,account)
        guard let first = Clients.profile(.claude,1,prefs),
              let dir = Clients.home(.claude,1,profile:first) else { throw ReadIssue.badData }
        check(model.readings[slot]?.email == account,"verified process login")
        model.accept(slot,.failed(.timeout))
        for rejected in ["b@example.invalid","cancel",""] {
            try await attempt(1,rejected)
            let saved = try String(contentsOf:dir.appending(path:"account"),encoding:.utf8)
            check(saved == account && Clients.profile(.claude,1,prefs) == first,"rejected attempt preserves the active directory")
        }
        try await attempt(2,account)
        let dirs = try fm.contentsOfDirectory(atPath:dir.deletingLastPathComponent().path)
        check(dirs == [first.uuidString] && model.indices(.claude) == [1],"discard unsuccessful and duplicate attempts")
        try await attempt(1,account)
        check(Clients.profile(.claude,1,prefs) != first && model.readings[slot]?.email == account,"adopt a verified relogin")
        let reopened = Monitor(defaults:prefs)
        reopened.refresh(.claude)
        while !reopened.busy.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        check(reopened.readings[slot]?.email == account,"relaunch uses the verified directory")

        // A new login returns before the old client has identified the same account.
        let oldDomain = "QuotaBar.Upgrade." + UUID().uuidString
        let oldPrefs = UserDefaults(suiteName:oldDomain)!
        defer { oldPrefs.removePersistentDomain(forName:oldDomain) }
        oldPrefs.set([1],forKey:Provider.claude.accountsKey)
        let old = Monitor(defaults:oldPrefs)
        old.selected = .claude
        let legacy = Clients.home(.claude,1)!
        try fm.createDirectory(at:legacy,withIntermediateDirectories:true)
        try account.write(to:legacy.appending(path:"account"),atomically:true,encoding:.utf8)
        let pause = root.appending(path:"pause")
        try Data().write(to:pause)
        old.refresh(.claude)
        old.connect(2)
        let callback = root.appending(path:"callback")
        for _ in 0..<200 {
            if fm.fileExists(atPath:callback.path) { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        try await Task.sleep(for:.milliseconds(80))
        check(fm.fileExists(atPath:callback.path) && old.login != nil && old.indices(.claude) == [1],"wait for older identities before registering")
        try fm.removeItem(at:pause)
        while old.login != nil || !old.busy.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        check(old.indices(.claude) == [1] && old.timeLabel == "账号已添加" && old.showUpgradeNotice &&
              Clients.profile(.claude,2,oldPrefs) == nil,"reject a duplicate that finishes ahead of the first refresh")

        // The default client may report identity, but must never be asked to
        // log in, export credentials, or read usage for the current marker.
        let identityOnly = #"""
        #!/bin/bash
        set -eu
        case "$(basename "$0") $*" in
            'codex app-server --listen stdio://')
                test -z "${CODEX_HOME+x}"
                while IFS= read -r request; do
                    case "$request" in
                        *'"initialize"'*) echo '{"id":1,"result":{}}' ;;
                        *'"initialized"'*) ;;
                        *'"refreshToken":false'*)
                            echo '{"id":3,"result":{"account":{"type":"chatgpt","email":"a@example.invalid","workspaceName":"team"}}}' ;;
                        *) touch "$HOME/unexpected"; exit 1 ;;
                    esac
                done ;;
            'claude auth status --json')
                test -z "${CLAUDE_CONFIG_DIR+x}"
                echo '{"loggedIn":true,"authMethod":"claude.ai","email":"a@example.invalid","orgId":"team"}' ;;
            'agy login --status') echo "Signed in as a@example.invalid (Google OAuth)." ;;
            *) touch "$HOME/unexpected"; exit 1 ;;
        esac
        """#
        for provider in Provider.allCases {
            let executable = bin.appending(path:provider.tool)
            try identityOnly.write(to:executable,atomically:true,encoding:.utf8)
            try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:executable.path)
            let expected = Reading(plan:nil,windows:[]).identifying(provider,email:account,workspace:provider == .agy ? nil:"team")
            let actual = try Clients.currentIdentity(provider)
            check(actual == expected.identity && actual != nil,"default client reports only \(provider) identity")
        }
        check(!fm.fileExists(atPath:root.appending(path:"unexpected").path),"no default quota or login command")
    }
}
