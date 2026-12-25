import AppKit

/// How a key press is written on screen.
enum KeyText {
    enum Show: Int { case shortcuts = 0, everything = 1 }
    private static let named: [Int: String] = [36: "⏎", 76: "⏎", 48: "⇥", 49: "Space", 51: "⌫", 117: "⌦", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
    /// Keys that count as typing when nothing is held with them.
    private static let typing: Set<Int> = [36, 76, 49, 51, 117, 123, 124, 125, 126]

    /// What to show for a key, or nil to show nothing. `plain` is true for an ordinary typed character, which joins the ones before it.
    /// `base` is what the key types with nothing held.
    static func label(code: Int, base: String, flags: NSEvent.ModifierFlags, show: Show) -> (text: String, plain: Bool)? {
        let held = flags.intersection([.command, .control, .option])
        var mods = ""
        if flags.contains(.control) { mods += "⌃" }
        if flags.contains(.option) { mods += "⌥" }
        if flags.contains(.shift) { mods += "⇧" }
        if flags.contains(.command) { mods += "⌘" }
        let name = named[code]
        if !held.isEmpty {
            guard let key = name ?? (base.isEmpty ? nil : base.uppercased()) else { return nil }
            return (mods + key, false)
        }
        if let name {
            // Esc, Tab and the F keys are worth showing on their own. The rest is typing.
            if typing.contains(code), show == .shortcuts { return nil }
            return ((flags.contains(.shift) ? "⇧" : "") + name, false)
        }
        guard show == .everything, let c = base.first, !c.isNewline, c.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) else { return nil }
        return (flags.contains(.shift) || flags.contains(.capsLock) ? base.uppercased() : base, true)
    }
}

/// The words under a recording that say which keys were pressed. Typed letters run together; a shortcut stands alone.
struct KeyCaption {
    static let stays = 1.4, most = 28
    private(set) var text = "", last = -Double.infinity
    private var typed = false
    mutating func press(_ label: String, plain: Bool, at t: Double) {
        let fresh = t - last > Self.stays
        if plain, typed, !fresh { text = String((text + label).suffix(Self.most)) } else { text = label }
        typed = plain; last = t
    }
    func shown(at t: Double) -> String? { t - last <= Self.stays && !text.isEmpty ? text : nil }
}

/// Rings where the mouse is clicked and the keys that are pressed, drawn over the recorded area so they are part of the recording.
@MainActor
final class TapOverlay: NSPanel {
    static let ringLife = 0.5
    let view: TapView
    private var monitors: [Any] = [], tap: CFMachPort?, source: CFRunLoopSource?, timer: Timer?
    private let clock: () -> Double, show: KeyText.Show
    /// Whether macOS lets koolShot see key presses in other apps.
    #if STORE
    static let mayWatchKeys = false
    #else
    static var mayWatchKeys: Bool { CGPreflightListenEventAccess() }
    #endif

    /// `up` is the recorded area in screen coordinates.
    init(area up: CGRect, clicks: Bool, keys: Bool, show: KeyText.Show? = nil, clock: @escaping () -> Double = { CACurrentMediaTime() }, watching: Bool = true) {
        view = TapView(frame: CGRect(origin: .zero, size: up.size))
        self.clock = clock; self.show = show ?? Prefs.keysShown
        super.init(contentRect: up, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Recorder.dress(self)
        ignoresMouseEvents = true
        contentView = view
        setAccessibilityLabel("Clicks and keys")
        guard watching else { return }
        if clicks {
            // Only clicks in other apps: a click on koolShot's own controls or a drawing isn't shown.
            if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] e in
                let p = NSEvent.mouseLocation, right = e.type == .rightMouseDown
                Task { @MainActor in self?.click(at: p, right: right) }
            }) { monitors.append(m) }
        }
        if keys, Self.mayWatchKeys { watchKeys() }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    }

    /// A click at a point in screen coordinates. Outside the area nothing is drawn.
    func click(at p: CGPoint, right: Bool = false) {
        guard frame.contains(p) else { return }
        view.rings.append((CGPoint(x: p.x - frame.minX, y: p.y - frame.minY), clock(), right))
        tick()
    }
    func key(code: Int, base: String, flags: NSEvent.ModifierFlags) {
        guard let l = KeyText.label(code: code, base: base, flags: flags, show: show) else { return }
        view.caption.press(l.text, plain: l.plain, at: clock())
        tick()
    }
    func tick() {
        let now = clock()
        view.rings.removeAll { now - $0.at0 > Self.ringLife }
        let words = view.caption.shown(at: now)
        if view.now != now || words != view.words { view.now = now; view.words = words; view.needsDisplay = true }
    }

    private func watchKeys() {
        #if !STORE
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, info in
            guard type == .keyDown, let info, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return Unmanaged.passUnretained(event) }
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode)), flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
            // What the key types with nothing held, in the keyboard layout in use.
            var base = ""
            if let bare = event.copy() {
                bare.flags = []
                var n = 0; var chars = [UniChar](repeating: 0, count: 4)
                bare.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &n, unicodeString: &chars)
                base = String(utf16CodeUnits: chars, count: n)
            }
            let overlay = Unmanaged<TapOverlay>.fromOpaque(info).takeUnretainedValue()
            DispatchQueue.main.async { overlay.key(code: code, base: base, flags: flags) }
            return Unmanaged.passUnretained(event)
        }, userInfo: me) else { return }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        #endif
    }

    /// Stops watching and takes it off the screen.
    func finish() {
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        timer?.invalidate(); timer = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        orderOut(nil)
    }
}

final class TapView: NSView {
    var rings: [(at: CGPoint, at0: Double, right: Bool)] = []
    var caption = KeyCaption(), words: String?, now = 0.0
    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        for r in rings {
            let t = CGFloat(min(max((now - r.at0) / TapOverlay.ringLife, 0), 1))
            let radius = 10 + 20 * t, fade = 1 - t
            let color = r.right ? NSColor.systemBlue : NSColor.systemYellow
            c.setFillColor(color.withAlphaComponent(0.35 * fade).cgColor)
            c.setStrokeColor(color.withAlphaComponent(0.95 * fade).cgColor)
            c.setLineWidth(3)
            let box = CGRect(x: r.at.x - radius, y: r.at.y - radius, width: radius * 2, height: radius * 2)
            c.fillEllipse(in: box); c.strokeEllipse(in: box)
        }
        guard let words else { return }
        let text = NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor.white, .kern: 1.0])
        let size = text.size(), w = min(bounds.width - 16, size.width + 36), h = size.height + 16
        let pill = CGRect(x: (bounds.width - w) / 2, y: 22, width: w, height: h)
        c.setFillColor(NSColor.black.withAlphaComponent(0.72).cgColor)
        c.addPath(CGPath(roundedRect: pill, cornerWidth: min(12, w / 2), cornerHeight: min(12, h / 2), transform: nil)); c.fillPath()
        text.draw(with: pill.insetBy(dx: 18, dy: 8), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
