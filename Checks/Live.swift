import Foundation
@main enum Live {
    static func main() {
        let defaults = UserDefaults(suiteName:"local.kaede.QuotaBar")!
        var failed = false
        for p in Provider.allCases where CommandLine.arguments.count == 1 || CommandLine.arguments.contains(p.tool) {
            let accounts = Clients.configured(p,defaults)
            if accounts.isEmpty { print(p.rawValue,"skipped (no added accounts)") }
            for index in accounts {
                let value = Clients.load(p,index:index,profile:Clients.profile(p,index,defaults))
                let ok = value.issue == nil && !value.windows.isEmpty && value.identity != nil
                print(p.rawValue,"account",index,ok ? "verified" : "failed",value.windows.count,"periods")
                if !ok { failed = true }
            }
        }
        if failed { exit(1) }
    }
}
