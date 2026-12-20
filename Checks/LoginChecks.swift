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
        if [ "$CLAUDE_CONFIG_DIR" = "$HOME/claude-cli" ]; then
            if [ "$1 $2" = "auth status" ]; then
                [ -f "$HOME/active" ] || exit 1
                email="$(cat "$HOME/active")"
                if [ -f "$HOME/hold-status" ] && [ -f "$HOME/usage-complete" ] && [ ! -f "$HOME/status-captured" ]; then
                    touch "$HOME/status-captured"
                    while [ -f "$HOME/hold-status" ]; do sleep 0.02; done
                fi
                expires="2099-01-01T00:00:00Z"
                if [ -f "$HOME/new-login" ]; then expires="2099-01-02T00:00:00Z"; fi
                if [ -f "$HOME/expired" ]; then expires="2000-01-01T00:00:00.000Z"; fi
                printf '{"loggedIn":true,"authMethod":"claude.ai","email":"%s","loginExpiresAt":"%s"}\n' "$email" "$expires"
            elif [ "${!#}" = /usage ]; then
                if [ -f "$HOME/hold-current" ]; then
                    touch "$HOME/queried"
                    while [ -f "$HOME/hold-current" ]; do sleep 0.02; done
                fi
                [ ! -f "$HOME/switch" ] || cp "$HOME/switch" "$HOME/active"
                if [ -f "$HOME/hold-status" ]; then touch "$HOME/usage-complete"; fi
                if [ -f "$HOME/round-trip" ]; then
                    touch "$HOME/new-login"
                    echo "Current session: 83% used"
                else
                    echo "Current session: 42% used"
                fi
            else
                touch "$HOME/unexpected"
                exit 1
            fi
            exit 0
        fi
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
        check(old.indices(.claude) == [1] && old.timeLabel == "账号已添加" && old.guide == nil &&
              Clients.profile(.claude,2,oldPrefs) == nil,"reject a duplicate that finishes ahead of the first refresh")

        let active = root.appending(path:"active")
        let change = root.appending(path:"switch")
        let current = Monitor.Slot.current(.claude)
        try "cli@example.invalid".write(to:active,atomically:true,encoding:.utf8)
        reopened.selected = .claude
        func refresh() async throws {
            reopened.refresh(.claude)
            while !reopened.busy.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        }
        try await refresh()
        check(reopened.visibleSlots == [current,slot] && reopened.visibleWindows(current).first?.used == 42 &&
              reopened.visibleWindows(slot).first?.used == 24,"default usage and managed directory are isolated")
        try account.write(to:active,atomically:true,encoding:.utf8)
        reopened.checkIdentity(.claude)
        for _ in 0..<200 {
            if reopened.isCurrent(slot) { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(reopened.visibleSlots == [slot] && reopened.isCurrent(slot),"minute probe follows a switch before the next full refresh")
        try Data().write(to:pause)
        old.refresh(.claude)
        for _ in 0..<200 {
            if !old.busy.contains(current) { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(old.isCurrent(slot) && old.busy.contains(slot),"simulate an outstanding independent quota request")
        try "switched@example.invalid".write(to:active,atomically:true,encoding:.utf8)
        old.checkIdentity(.claude)
        for _ in 0..<200 {
            if old.readings[current]?.email == "switched@example.invalid" { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(old.busy.contains(slot) && old.readings[current]?.email == "switched@example.invalid" &&
              old.visibleWindows(current).first?.used == 42,"new CLI quota must not wait behind a blocked managed request")
        try fm.removeItem(at:active)
        old.checkIdentity(.claude)
        for _ in 0..<200 {
            if old.readings[current]?.issue == .signedOut { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(old.busy.contains(slot) && old.readings[current]?.issue == .signedOut,"sign-out is detected even while a managed client is blocked")
        try account.write(to:active,atomically:true,encoding:.utf8)
        check(!old.isBusy,"manual refresh must remain enabled while only an independent account is busy")
        old.refresh(.claude)
        check(old.isBusy,"prevent repeated clicks while reading the current account")
        for _ in 0..<200 {
            if !old.isBusy { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(old.busy.contains(slot) && old.isCurrent(slot) && old.visibleWindows(slot).first?.used == 42,
              "manual refresh restores the CLI reading before the managed query finishes")
        try fm.removeItem(at:pause)
        while !old.busy.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        try account.write(to:active,atomically:true,encoding:.utf8)
        let hold = root.appending(path:"hold-current")
        try Data().write(to:hold)
        reopened.refresh(.claude)
        for _ in 0..<200 {
            if fm.fileExists(atPath:root.appending(path:"queried").path) { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        try "later@example.invalid".write(to:active,atomically:true,encoding:.utf8)
        reopened.checkIdentity(.claude)
        for _ in 0..<200 {
            if reopened.readings[current] == nil { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(reopened.readings[current] == nil && reopened.isBusy,"clear old quota before the obsolete request finishes")
        try fm.removeItem(at:hold)
        while !reopened.busy.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        check(reopened.readings[current]?.email == "later@example.invalid","a switch during the current query schedules the new reading")
        let holdStatus = root.appending(path:"hold-status")
        try Data().write(to:holdStatus)
        reopened.refresh(.claude)
        let captured = root.appending(path:"status-captured")
        for _ in 0..<200 {
            if fm.fileExists(atPath:captured.path) { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(fm.fileExists(atPath:captured.path),"pause the last identity response after sampling the old session")
        try fm.removeItem(at:active)
        reopened.checkIdentity(.claude)
        for _ in 0..<200 {
            if reopened.readings[current]?.issue == .signedOut { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(reopened.readings[current]?.issue == .signedOut,"probe reports logout while old response is outstanding")
        try fm.removeItem(at:holdStatus)
        while !reopened.busy.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        check(reopened.readings[current]?.issue == .signedOut && reopened.visibleSlots == [slot],
              "late successful response must not revive the previous CLI session")
        try account.write(to:active,atomically:true,encoding:.utf8)
        try await refresh()
        try fm.removeItem(at:captured)
        try fm.removeItem(at:root.appending(path:"usage-complete"))
        try "intermediate@example.invalid".write(to:active,atomically:true,encoding:.utf8)
        try Data().write(to:holdStatus)
        reopened.refresh(.claude)
        for _ in 0..<200 {
            if fm.fileExists(atPath:captured.path) { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(fm.fileExists(atPath:captured.path),"hold a query for the intermediate account")
        try account.write(to:active,atomically:true,encoding:.utf8)
        reopened.checkIdentity(.claude)
        try fm.removeItem(at:holdStatus)
        while !reopened.busy.isEmpty { try await Task.sleep(for:.milliseconds(20)) }
        check(reopened.isCurrent(slot) && reopened.visibleSlots == [slot],"switching back to the cached identity invalidates the intermediate result")
        let expired = root.appending(path:"expired")
        try Data().write(to:expired)
        reopened.checkIdentity(.claude)
        for _ in 0..<200 {
            if reopened.readings[current]?.issue == .signedOut { break }
            try await Task.sleep(for:.milliseconds(20))
        }
        check(reopened.readings[current]?.issue == .signedOut && !reopened.isCurrent(slot),
              "absolute Claude login expiry overrides a stale loggedIn flag")
        let freshLogin = Monitor(defaults:UserDefaults(suiteName:domain)!)
        freshLogin.accounts[.claude] = []
        freshLogin.selected = .claude
        freshLogin.refresh(.claude)
        while freshLogin.isBusy { try await Task.sleep(for:.milliseconds(20)) }
        check(freshLogin.readings[current]?.issue == .signedOut && freshLogin.visibleSlots.isEmpty &&
              freshLogin.selected.loginCommand == "claude auth login","expired CLI login leads to the terminal login instructions")
        try fm.removeItem(at:expired)
        let trip = root.appending(path:"round-trip")
        try Data().write(to:trip)
        try await refresh()
        check(reopened.readings[current]?.issue == .unavailable && reopened.visibleWindows(current).isEmpty &&
              reopened.visibleWindows(slot).first?.used == 24,"same Claude identity with a replaced session cannot claim an intermediate reading")
        try fm.removeItem(at:trip)
        try "switch@example.invalid".write(to:change,atomically:true,encoding:.utf8)
        try await refresh()
        check(reopened.readings[current]?.issue == .unavailable && !reopened.isCurrent(slot),"do not attach usage across a mid-query switch")
        try fm.removeItem(at:active)
        reopened.checkIdentity(.claude)
        try await refresh()
        check(reopened.readings[current]?.issue == .signedOut && reopened.visibleSlots == [slot],"logout preserves independent logins")

        // The inexpensive identity check must not request login or usage.
        let tools = #"""
        #!/bin/bash
        set -eu
        case "$(basename "$0") $*" in
            'codex app-server --listen stdio://')
                test "$CODEX_HOME" = "$HOME/codex-cli"
                while IFS= read -r request; do
                    case "$request" in
                        *'"initialize"'*) echo '{"id":1,"result":{}}' ;;
                        *'"initialized"'*) ;;
                        *'"refreshToken":false'*)
                            echo '{"id":3,"result":{"account":{"type":"chatgpt","email":"a@example.invalid","workspaceName":"team"}}}' ;;
                        *'"account'*'/rateLimits'*'/read"'*)
                            touch "$HOME/quota"
                            echo '{"id":4,"result":{"rateLimits":{"primary":{"usedPercent":42,"windowDurationMins":300}}}}' ;;
                        *) touch "$HOME/unexpected"; exit 1 ;;
                    esac
                done ;;
            'claude auth status --json')
                test "$CLAUDE_CONFIG_DIR" = "$HOME/claude-cli"
                echo '{"loggedIn":true,"authMethod":"claude.ai","email":"a@example.invalid","orgId":"team"}' ;;
            'claude --safe-mode '*'/usage')
                test "$CLAUDE_CONFIG_DIR" = "$HOME/claude-cli"
                touch "$HOME/quota"
                echo "Current session: 42% used" ;;
            'agy --no-server --settings '*)
                touch "$HOME/quota"
                printf %s "$3" | /usr/bin/jq -e '.title.enabled == false and .statusLine.enabled == true' >/dev/null
                file="$(printf %s "$3" | /usr/bin/jq -r '.statusLine.command | split(" > ") | last | .[1:-1]')"
                [[ "$file" == */QuotaBar-*/quota.json ]] || exit 1
                test "$(cd "$(dirname "$file")" && pwd -P)" = "$(pwd -P)"
                touch "$HOME/isolated-status"
                filter="$(printf %s "$3" | /usr/bin/jq -r '.statusLine.command' | cut -d "'" -f 2)"
                if [ -f "$HOME/other-user" ]; then
                    echo '{"email":"b@example.invalid","plan_tier":"Pro","quota":{"gemini-5h":{"remaining_fraction":0.17}}}'
                else
                    echo '{"email":"a@example.invalid","plan_tier":"Pro","quota":{"gemini-5h":{"remaining_fraction":0.58}}}'
                fi | /usr/bin/jq -ce "$filter" > "$file"
                sleep 1 ;;
            'agy login --status')
                if [ -f "$HOME/no-identity" ]; then echo "Unknown"; exit 0; fi
                echo "Signed in as a@example.invalid (Google OAuth)." ;;
            *) touch "$HOME/unexpected"; exit 1 ;;
        esac
        """#
        for provider in Provider.allCases {
            let executable = bin.appending(path:provider.tool)
            try tools.write(to:executable,atomically:true,encoding:.utf8)
            try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:executable.path)
            let expected = Reading(plan:nil,windows:[]).identifying(provider,email:account,workspace:provider == .agy ? nil:"team")
            let marker = root.appending(path:"quota")
            let actual = try Clients.currentIdentity(provider)
            check(actual == expected.identity && actual != nil && !fm.fileExists(atPath:marker.path),"default client reports only \(provider) identity")
            let reading = Clients.loadCurrent(provider)
            check(reading.identity == actual && reading.summary?.value(.used) == "42%" &&
                  fm.fileExists(atPath:marker.path),"read \(provider) quota using the current client environment")
            try fm.removeItem(at:marker)
        }
        check(fm.fileExists(atPath:root.appending(path:"isolated-status").path),
              "Antigravity queries from a private folder with the terminal title command disabled")
        try Data().write(to:root.appending(path:"other-user"))
        let mismatch = Clients.loadCurrent(.agy)
        check(mismatch.issue == .unavailable && mismatch.windows.isEmpty && mismatch.identity == nil,
              "Antigravity status-line email must match even when both status checks agree")
        try fm.removeItem(at:root.appending(path:"quota"))
        try Data().write(to:root.appending(path:"no-identity"))
        check(Clients.loadCurrent(.agy).issue == .unidentified && !fm.fileExists(atPath:root.appending(path:"quota").path),
              "do not open Antigravity when CLI identity cannot be confirmed")
        check(!fm.fileExists(atPath:root.appending(path:"unexpected").path),"no automatic login or unexpected identity probe")
    }
}
