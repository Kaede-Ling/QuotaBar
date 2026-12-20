import AppKit

// The status item is a template image. Its glyphs use the same outlines as the panel.
@MainActor enum ServiceIcons {
    private static let light = make(dark:false)
    private static let dark = make(dark:true)

    static func image(_ provider: Provider, dark useDark: Bool = false) -> NSImage {
        (useDark ? dark : light)[provider]!
    }

    private static func make(dark: Bool) -> [Provider:NSImage] {
        let blue = dark ? "#8acfff" : "#085bd7"
        let orange = dark ? "#ff9266" : "#cf653e"
        func icon(_ content: String) -> NSImage {
            let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
            \(content)
            </svg>
            """
            return NSImage(data:Data(svg.utf8))!
        }
        let rays = (0..<12).map { n in
            let angle = n*30 + (n%3 - 1)*3
            let length = [1.1,0.3,2.2,1.3][n%4]
            return """
            <path transform="rotate(\(angle) 12 12)" d="M10.85 12 L10.96 \(length) l1.05 -.27 1.1 .46 L13.3 12 Z"/>
            """
        }.joined()
        return [
            .codex:icon("""
            <g stroke="\(blue)" fill="none" stroke-width="1.65" stroke-linejoin="round" stroke-linecap="round">
            <path d="M5.3 7.3 A4.6 4.6 0 0 1 14 4 Q20.5 3.9 20.4 10 A4.8 4.8 0 0 1 18 18.7 Q16.4 23 11 21.1 Q4.6 22.6 4 16 A5.2 5.2 0 0 1 5.3 7.3 Z"/>
            <path d="M8.4 9.4 10.3 12 8.4 14.6 M13 14.6h3"/>
            </g>
            """),
            .claude:icon("""
            <g fill="\(orange)" transform="rotate(11 12 12)">\(rays)<circle cx="12" cy="12" r="2.8"/></g>
            """),
            .agy:icon("""
            <linearGradient id="brand" x1="22%" y1="68%" x2="55%" y2="0%">
            <stop stop-color="#4285ff"/><stop offset=".48" stop-color="#51b3ae"/>
            <stop offset=".71" stop-color="#a8c34b"/><stop offset=".88" stop-color="#ffbe17"/><stop offset="1" stop-color="#fa5547"/>
            </linearGradient>
            <path fill="url(#brand)" d="M1 21C.4 20.4.75 19.7 1.6 18.7 4.6 15.2 5.4 7 8.1 3.7 10.3.8 13.8.8 16 3.7c2.9 3.8 3.4 11.7 6.6 15.1 1.5 1.6.2 3.1-1.4 2.1C17.8 19 16.8 12 12 12s-5.8 7-9.2 9c-.7.4-1.3.4-1.8 0Z"/>
            """)
        ]
    }
}
