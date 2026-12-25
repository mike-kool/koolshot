import AppKit

/// A step-by-step log of each capture, for finding timing and window-order problems.
/// Holds app names and window positions only, never what's on screen: ~/Library/Logs/koolShot.log
@MainActor
enum Trace {
    static let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/koolShot.log")
    /// Off in the App Store version, unless turned on to look into a problem: defaults write com.mikekool.koolshot log -bool true
    private static let on = !Prefs.sandboxed || UserDefaults.standard.bool(forKey: "log")
    private static var began = Date()

    static func begin(_ what: String) {
        guard on else { return }
        began = Date()
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 500_000 { try? FileManager.default.removeItem(at: url) }
        write("\n=== \(began.formatted(.iso8601)) \(what)\n")
        log("start")
    }
    static func log(_ what: String) {
        guard on else { return }
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"
        write(String(format: "%6d ms  ", Int(Date().timeIntervalSince(began) * 1000)) + "\(what)  [front app: \(front), koolShot active: \(NSApp.isActive)]\n")
    }
    /// Where a window really is among everything on screen.
    static func place(_ w: NSWindow, _ when: String) {
        guard on else { return }
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let i = all.firstIndex { $0[kCGWindowNumber as String] as? Int == w.windowNumber }
        let above = all.prefix(i ?? 8).map { "\($0[kCGWindowOwnerName as String] ?? "?")@\($0[kCGWindowLayer as String] ?? "?")" }
        log("editor \(when): \(i == nil ? "NOT ON SCREEN" : "on screen"), visible \(w.occlusionState.contains(.visible)), key \(w.isKeyWindow), level \(w.level.rawValue), "
            + "on active space \(w.isOnActiveSpace), above it: \(above.joined(separator: ", "))")
    }
    private static func write(_ s: String) {
        let data = Data(s.utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try? data.write(to: url) }
    }
}
