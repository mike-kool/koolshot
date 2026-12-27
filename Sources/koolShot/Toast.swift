import AppKit
import SwiftUI

/// A short message that floats over the editor for two seconds, then fades. It takes no clicks and is never in a capture.
/// It's a window of its own, so it stays up when the editor closes after copying.
@MainActor
enum Toast {
    static let seconds = 2.0
    /// Tests keep messages off the screen, and read them here.
    static var quiet = false
    private(set) static var last = ""
    private(set) static var panel: NSPanel?
    private static var turn = 0
    static var windowID: CGWindowID? { panel.flatMap { CGWindowID(exactly: $0.windowNumber) } }

    static func show(_ text: String, symbol: String = "checkmark.circle.fill", over window: NSWindow? = nil) {
        last = text
        guard !quiet else { return }
        hide()
        let view = NSHostingView(rootView: ToastView(text: text, symbol: symbol, theme: ToolbarPrefs.shared.theme))
        let size = view.fittingSize
        let mouse = NSEvent.mouseLocation
        let screen = window?.screen ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let room = screen?.visibleFrame else { return }
        // Low in the picture, just above the buttons. Without an editor, low on the screen.
        let area = (window?.windowController as? EditorWindowController)?.pictureArea ?? CGRect(x: room.minX, y: room.minY + 60, width: room.width, height: room.height - 60)
        var at = CGPoint(x: area.midX - size.width / 2, y: area.minY + 4)
        at.x = min(max(at.x, room.minX), room.maxX - size.width); at.y = min(max(at.y, room.minY), room.maxY - size.height)
        let p = NSPanel(contentRect: CGRect(origin: at, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.ignoresMouseEvents = true; p.hidesOnDeactivate = false; p.canHide = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = view
        p.alphaValue = 0
        panel = p; turn += 1
        let mine = turn
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; p.animator().alphaValue = 1 }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds - 0.25) {
            guard turn == mine, panel === p else { return }
            NSAnimationContext.runAnimationGroup { $0.duration = 0.25; p.animator().alphaValue = 0 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { if turn == mine { hide() } }
    }
    static func hide() { panel?.orderOut(nil); panel = nil }
}

struct ToastView: View {
    let text: String, symbol: String, theme: ToolbarTheme
    var body: some View {
        let line = Color(nsColor: theme.pointer.line)
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(line)
            Text(text).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
        }
        .padding(.horizontal, 18).frame(height: 42)
        .background(Color(red: 0.04, green: 0.07, blue: 0.08).opacity(0.94), in: Capsule())
        .overlay(Capsule().strokeBorder(line.opacity(0.7), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .padding(16).fixedSize()
    }
}
