import Foundation
@main enum Live {
    static func main() {
        var missing = false
        for p in Provider.allCases where CommandLine.arguments.count == 1 || CommandLine.arguments.contains(p.tool) {
            let value = Clients.load(p)
            print(p.rawValue, value.plan ?? "—", value.issue?.message(for:p) ?? "", value.windows.count)
            for w in value.windows { print(w.group, w.period, w.value(.used), w.countdown(at:Date()) ?? "—") }
            if value.windows.isEmpty || value.plan == nil { missing = true }
        }
        if missing { exit(1) }
    }
}
