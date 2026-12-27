import AppKit

/// Finds the page inside a browser window: everything under the tabs, the address bar and any bookmarks.
/// It reads the window's picture, so nobody has to give koolShot the Accessibility permission. When it isn't sure, it says nothing, and only the whole window is offered.
enum BrowserPage {
    /// The least height the bars at the top can have, in points, for each browser koolShot knows. Nil for any other app.
    static func least(_ bundle: String?) -> CGFloat? {
        guard let b = bundle?.lowercased() else { return nil }
        if ["com.apple.safari", "com.apple.safaritechnologypreview"].contains(b) { return 44 } // one row, when there's a single tab
        return others.contains(b) ? 60 : nil // a row of tabs and a row for the address
    }
    private static let others: Set<String> = [
        "com.google.chrome", "com.google.chrome.beta", "com.google.chrome.dev", "com.google.chrome.canary", "com.google.chrome.for.testing", "org.chromium.chromium",
        "com.microsoft.edgemac", "com.microsoft.edgemac.beta", "com.microsoft.edgemac.dev", "com.brave.browser", "com.brave.browser.beta", "com.vivaldi.vivaldi", "com.operasoftware.opera",
        "company.thebrowser.browser", "company.thebrowser.dia", "ai.perplexity.comet", "com.openai.atlas",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "app.zen-browser.zen", "com.duckduckgo.macos.browser", "com.kagi.kagimacos"]

    /// How many pixels down the page begins. The bars end in a strip of one plain color, and right under it a line or the page itself starts, all the way across.
    static func top(of image: CGImage, scale: CGFloat, least: CGFloat) -> Int? {
        let w = image.width, h = min(image.height, Int(260 * scale)), s = Int(scale.rounded(.up))
        guard w > 200 * s, h > Int(least * scale) + 8 * s,
              let strip = image.cropping(to: CGRect(x: 0, y: 0, width: w, height: h)),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(strip, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = c.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        // Both edges, where the bars have no buttons, and then points all the way across.
        let sides = [3 * s, 5 * s, w - 1 - 5 * s, w - 1 - 3 * s], across = sides + (1..<60).map { $0 * w / 60 }
        func far(_ x: Int, _ y: Int, _ x2: Int, _ y2: Int, _ by: Int = 3) -> Bool {
            let a = (y * w + x) * 4, b = (y2 * w + x2) * 4
            return (0..<3).contains { abs(Int(px[a + $0]) - Int(px[b + $0])) > by }
        }
        func share(_ test: (Int) -> Bool) -> Double { Double(across.count(where: test)) / Double(across.count) }
        func plain(_ y: Int) -> Bool { share { !far($0, y, sides[0], y) } > 0.95 }
        /// The next place down from `from` where a plain strip ends.
        func end(from: Int, to: Int) -> Int? {
            (max(from, 3)..<max(from, to, 3)).first { y in sides.allSatisfy { far($0, y, $0, y - 1) } && plain(y - 1) && plain(y - 2) && share { far($0, y, $0, y - 1) } > 0.85 }
        }
        /// Below the thin line that starts at `y`, or `y` itself when there's no line.
        func below(_ y: Int) -> Int {
            guard plain(y) else { return y }
            return (y + 1...y + s).first { n in n < h && share { far($0, n, $0, y, 1) } > 0.5 } ?? y
        }
        let limit = h - 4 * s
        guard let line = end(from: Int(least * scale), to: limit) else { return nil }
        var page = below(line)
        // A message bar under the address bar has the same color as the bars and ends in the very same line.
        if page > line, page + 70 * s < limit, !far(sides[0], page + s, sides[0], line - 1, 1),
           let next = end(from: page + 24 * s, to: page + 70 * s), !far(sides[0], next, sides[0], line, 1), !far(sides[0], next - 1, sides[0], line - 1, 1), below(next) > next { page = below(next) }
        return page
    }
}
