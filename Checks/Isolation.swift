import Foundation

@main enum Isolation {
    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path:"QuotaBar-Check-" + UUID().uuidString,directoryHint:.isDirectory)
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:folder) }
        for i in [1,2] {
            let isolated = folder.appending(path:String(i),directoryHint:.isDirectory)
            try fm.createDirectory(at:isolated,withIntermediateDirectories:false)
            do {
                _ = try Clients.codex(at:isolated)
                throw ReadIssue.badData
            } catch ReadIssue.signedOut {
                print("Isolated account \(i+1) did not inherit login")
            }
        }
    }
}
