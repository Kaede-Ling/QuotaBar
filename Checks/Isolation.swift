import Foundation

@main enum Isolation {
    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path:"QuotaBar-Check-" + UUID().uuidString,directoryHint:.isDirectory)
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:folder) }
        for service in Provider.allCases {
            for i in [1,4] {
                let isolated = folder.appending(path:"\(service.tool)-\(i)",directoryHint:.isDirectory)
                try fm.createDirectory(at:isolated,withIntermediateDirectories:false)
                do {
                    switch service {
                    case .codex: _ = try Clients.codex(at:isolated)
                    case .claude: _ = try Clients.claude(at:isolated)
                    case .agy: _ = try Clients.antigravity(at:isolated)
                    }
                    throw ReadIssue.badData
                } catch ReadIssue.signedOut {
                    print("\(service.rawValue) account \(i+1) did not inherit login")
                }
            }
        }
    }
}
