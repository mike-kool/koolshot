import AppKit

/// macOS's own pop-ups: asking permission for the microphone, the camera or the screen, a password, a warning about a file.
/// koolShot's selection screen and recording controls float above nearly everything, these included, so while one is showing
/// koolShot steps out of the way. Otherwise it would sit underneath, where it can't be answered.
@MainActor
enum SystemPrompt {
    /// The parts of macOS that put those pop-ups up.
    static let owners: Set<String> = ["UserNotificationCenter", "CoreServicesUIAgent", "SecurityAgent", "universalAccessAuthWarn", "ScreenCaptureApprovalAgent", "tccd", "coreautha"]
    /// Whether one of them has a window on screen. The list is given in checks.
    static func showing(_ windows: [[String: Any]]? = nil) -> Bool {
        let all = windows ?? (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        return all.contains { w in
            guard let owner = w[kCGWindowOwnerName as String] as? String, owners.contains(owner), (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let b = w[kCGWindowBounds as String] as? [String: Any], let width = (b["Width"] as? NSNumber)?.doubleValue, let height = (b["Height"] as? NSNumber)?.doubleValue else { return false }
            return width >= 150 && height >= 80 // a pop-up, not a menu bar item
        }
    }
    /// Stands in for the screen in checks.
    static var fake: (() -> Bool)?
    /// Tells `change` when a pop-up appears and when it has gone. Stop it with `invalidate()`.
    static func watch(_ change: @escaping @MainActor (Bool) -> Void) -> Timer {
        var was = false
        let t = Timer(timeInterval: 0.3, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now = fake?() ?? showing()
                if now != was { was = now; change(now) }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        return t
    }
}
