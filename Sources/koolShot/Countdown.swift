import AppKit
import SwiftUI

/// A few seconds' wait before a screenshot, to open a menu or hover over something first.
@MainActor
final class Countdown: ObservableObject {
    static let choices = [0, 3, 5, 10]
    /// Seconds to wait before a screenshot. 0 takes it at once.
    static var delay: Int {
        get { let n = Prefs.defaults.integer(forKey: "captureDelay"); return choices.contains(n) ? n : 0 }
        set { Prefs.defaults.set(newValue, forKey: "captureDelay") }
    }
    static func title(_ s: Int) -> String { s == 0 ? "None" : "\(s) seconds" }

    @Published private(set) var left = 0
    private(set) var panel: NSPanel?
    private var timer: Timer?, then: (() -> Void)?
    var running: Bool { then != nil }

    /// Counts down on the screen under the pointer, then runs `then` once the number is off the screen.
    func start(_ seconds: Int, timed: Bool = true, then: @escaping () -> Void) {
        cancel()
        guard seconds > 0 else { then(); return }
        left = seconds; self.then = then
        let host = FirstClickHost(rootView: CountdownView(count: self))
        let size = host.fittingSize
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Recorder.dress(p)
        p.contentView = host
        p.setAccessibilityLabel("Capture countdown")
        let mouse = NSEvent.mouseLocation, screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let f = screen?.visibleFrame { p.setFrameOrigin(NSPoint(x: f.maxX - size.width - 24, y: f.maxY - size.height - 24)) }
        panel = p
        if timed {
            p.orderFrontRegardless()
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.advance() } }
        }
    }
    /// One second gone.
    func advance() {
        guard running else { return }
        left -= 1
        guard left <= 0 else { return }
        let go = then
        close()
        // A moment for the number to leave the screen, so it isn't in the picture.
        if timer == nil, panel == nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { go?() } }
    }
    func cancel() { close() }
    private func close() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
        then = nil; left = 0
    }
}

struct CountdownView: View {
    @ObservedObject var count: Countdown
    var body: some View {
        Button { count.cancel() } label: {
            VStack(spacing: 2) {
                Text("\(max(count.left, 1))").font(.system(size: 54, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(.white)
                Text("Click to cancel").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.8))
            }
            .frame(width: 124, height: 104)
            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Cancel this capture")
    }
}
