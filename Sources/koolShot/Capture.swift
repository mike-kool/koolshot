import AppKit
import ScreenCaptureKit

struct Shot { let image: CGImage; let scale: CGFloat; let screen: NSScreen? }

/// One display, frozen at the moment the hotkey was pressed.
struct FrozenDisplay { let id: CGDirectDisplayID; let image: CGImage; let scale: CGFloat; let screen: NSScreen }

/// A window on screen, in global coordinates with y going down. Front to back.
struct WindowInfo { let id: CGWindowID; let frame: CGRect }

/// The area captured or recorded last, in points from the top left of its screen. Kept between launches.
struct LastArea: Codable, Equatable {
    var rect: CGRect, display: CGDirectDisplayID, screen: CGSize
    @MainActor static var defaults = UserDefaults.standard
    @MainActor static var saved: LastArea? {
        get { defaults.data(forKey: "lastArea").flatMap { try? JSONDecoder().decode(LastArea.self, from: $0) } }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "lastArea") }
    }
    /// Its screen, if that's still connected and the same size.
    @MainActor var place: NSScreen? { NSScreen.screens.first { $0.displayID == display && $0.frame.size == screen } }
}

enum Selection { case area(CGRect), window(WindowInfo) }

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }
}

@MainActor
final class CaptureController {
    private(set) var overlays: [OverlayPanel] = []
    private var busy = false
    private var prompts: Timer?
    /// The selection screen is hidden for a moment because macOS is asking something.
    private(set) var steppedAside = false
    private var session = 0
    private var follower: Timer?
    private var frozen: [CGDirectDisplayID: FrozenDisplay] = [:]
    private var content: SCShareableContent?
    /// The app to go back to when a capture is cancelled.
    private var previousApp: NSRunningApplication?
    /// A selection made before its picture was ready.
    private var waiting: (CGDirectDisplayID, Selection)?
    var onShot: (Shot) -> Void = { _ in }
    var onCancel: () -> Void = {}
    /// An area chosen for recording, in points from the top left of its screen.
    var onRecord: (CGRect, NSScreen) -> Void = { _, _ in }
    /// An area chosen for a scrolling capture, the same way.
    var onScroll: (CGRect, NSScreen) -> Void = { _, _ in }
    private var recording = false, scrolling = false
    /// Stands in for the real screen in tests.
    var fakeScreens: (() async -> [FrozenDisplay])?

    /// The first request to the capture service is slow; make it before it matters.
    func warmUp() {
        guard CGPreflightScreenCaptureAccess() else { return }
        Task { _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
    }

    func start(_ action: CaptureAction) {
        guard !busy else { Trace.log("hotkey ignored: a capture is already running"); return }
        Trace.begin(action.title)
        guard CGPreflightScreenCaptureAccess() else { onCancel(); askForPermission(); return }
        if action == .again, let last = LastArea.saved, last.place != nil { captureAgain(last); return }
        if action != .screen { selectArea(recording: action == .record || action == .scroll, scrolling: action == .scroll); return }
        busy = true
        Task {
            do {
                let mouse = NSEvent.mouseLocation
                let current = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                var shot: FrozenDisplay?
                try await freeze(content, only: current?.displayID) { shot = $0 }
                busy = false
                if let f = shot { onShot(Shot(image: f.image, scale: f.scale, screen: f.screen)) }
            } catch { fail(error) }
        }
    }

    /// Captures the same spot with nothing to select. koolShot's own windows are left out,
    /// since the last picture is often still open on top.
    func captureAgain(_ last: LastArea) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                var shot: FrozenDisplay?
                if let fakeScreens { shot = await fakeScreens().first { $0.id == last.display } } else {
                    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    let own = Set(NSApp.windows.filter { $0.isVisible && !($0 is PinPanel) }.map { CGWindowID($0.windowNumber) })
                    try await freeze(content, only: last.display, without: own) { shot = $0 }
                }
                busy = false
                if let shot { deliver(shot, last.rect) } else { onCancel() }
            } catch { fail(error) }
        }
    }

    /// Takes over the mouse at once and photographs the screen behind the scenes,
    /// so a drag that begins right after the hotkey is never lost.
    func selectArea(recording: Bool = false, scrolling: Bool = false) {
        busy = true
        self.recording = recording; self.scrolling = scrolling
        session += 1
        let mine = session
        let windows = Self.windowsOnScreen()
        overlays = NSScreen.screens.map { s in
            OverlayPanel(screen: s, windows: windows, recording: recording) { [weak self] sel in self?.selected(s.displayID, sel) }
        }
        if let last = LastArea.saved, last.place != nil {
            overlays.forEach { $0.overlay.onLast = { [weak self] in self?.selected(last.display, .area(last.rect)) } }
        }
        overlays.forEach { $0.overlay.scrolling = scrolling; $0.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        (overlays.first { NSMouseInRect(mouse, $0.frame, false) } ?? overlays.first)?.makeKey()
        KCursor.shared.set()
        Trace.log("selection screen shown")
        followMouse()
        // A permission pop-up from macOS would be underneath: get out of its way until it's answered.
        prompts?.invalidate()
        prompts = SystemPrompt.watch { [weak self] showing in
            guard let self, self.session == mine, !self.overlays.isEmpty else { return }
            self.steppedAside = showing
            if showing {
                Trace.log("a system pop-up is showing: selection screen hidden")
                self.overlays.forEach { $0.orderOut(nil) }
                NSCursor.arrow.set()
            } else {
                self.overlays.forEach { $0.orderFrontRegardless() }
                let at = NSEvent.mouseLocation
                (self.overlays.first { NSMouseInRect(at, $0.frame, false) } ?? self.overlays.first)?.makeKey()
                KCursor.shared.set()
            }
        }
        if recording { return } // the live screen stays in view
        let own = Set(overlays.map { CGWindowID($0.windowNumber) })
        let ready: (FrozenDisplay) -> Void = { [weak self] d in
            guard let self, self.session == mine, self.busy else { return }
            self.frozen[d.id] = d
            Trace.log("screen picture ready")
            self.overlays.first { $0.displayID == d.id }?.overlay.show(d.image, scale: d.scale)
            if let (id, sel) = self.waiting, id == d.id { self.deliver(d, sel); return }
            // Become the active app while the selection is still being made, so the editor can open in front.
            // Not before the picture is taken: that would show the user's window as inactive.
            if self.waiting == nil, self.overlays.allSatisfy({ self.frozen[$0.displayID] != nil }), !NSApp.isActive {
                self.previousApp = NSWorkspace.shared.frontmostApplication
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        Task {
            do {
                if let fakeScreens { await fakeScreens().forEach(ready); return }
                let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard session == mine, busy else { return }
                content = c
                try await freeze(c, only: nil, without: own, each: ready)
                if session == mine, busy, waiting != nil { throw CocoaError(.featureUnsupported) }
            } catch { if session == mine, busy { fail(error) } }
        }
    }

    private func followMouse() {
        follower?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let mouse = NSEvent.mouseLocation, down = NSEvent.pressedMouseButtons & 1 != 0
                // A drag stays with the screen it began on.
                guard let o = self.overlays.first(where: { $0.overlay.isPressed }) ?? self.overlays.first(where: { NSMouseInRect(mouse, $0.frame, false) }) else { return }
                o.overlay.follow(down: down, at: CGPoint(x: mouse.x - o.frame.minX, y: o.frame.maxY - mouse.y))
            }
        }
        RunLoop.main.add(t, forMode: .common)
        follower = t
    }

    private func selected(_ id: CGDirectDisplayID, _ sel: Selection?) {
        switch sel {
        case .area?: Trace.log("area selected")
        case .window?: Trace.log("window clicked")
        case nil: Trace.log("cancelled")
        }
        follower?.invalidate()
        overlays.forEach { $0.orderOut(nil) }
        NSCursor.arrow.set()
        guard let sel else {
            let back = previousApp
            finish(); onCancel()
            if let back { NSApp.yieldActivation(to: back); back.activate() }
            return
        }
        let screen = NSScreen.screens.first { $0.displayID == id }
        var spot: CGRect?
        if let screen {
            let whole = CGRect(origin: .zero, size: screen.frame.size), o = CGDisplayBounds(id).origin
            let r = switch sel { case .area(let r): r.intersection(whole); case .window(let w): w.frame.offsetBy(dx: -o.x, dy: -o.y).intersection(whole) }
            if !r.isEmpty { spot = r; LastArea.saved = LastArea(rect: r, display: id, screen: whole.size) }
        }
        if recording {
            let scroll = scrolling
            finish()
            if let screen, let spot { if scroll { onScroll(spot, screen) } else { onRecord(spot, screen) } } else { onCancel() }
            return
        }
        if let d = frozen[id] { deliver(d, sel) } else { waiting = (id, sel) }
    }

    private func fail(_ error: Error) {
        Trace.log("failed: \(error.localizedDescription)")
        finish()
        onCancel()
        NSApp.activate(ignoringOtherApps: true)
        NSAlert(error: error).runModal()
    }

    /// A capture asked for by an AI tool: nothing to select, and koolShot's own windows are left out.
    func take(display: CGDirectDisplayID?, area: CGRect?, window: CGWindowID?) async throws -> Shot {
        typealias Problem = ControlTools.Problem
        func part(_ d: FrozenDisplay) throws -> Shot {
            guard let r = area else { return Shot(image: d.image, scale: d.scale, screen: d.screen) }
            guard let img = Self.crop(d.image, points: r, scale: d.scale) else { throw Problem("That area is off the screen.") }
            return Shot(image: img, scale: d.scale, screen: d.screen)
        }
        if let fakeScreens {
            guard let d = await fakeScreens().first(where: { display == nil || $0.id == display }) else { throw Problem("That screen wasn't found.") }
            return try part(d)
        }
        guard CGPreflightScreenCaptureAccess() else {
            throw Problem("koolShot isn't allowed to record the screen yet. Ask the person to take one screenshot in koolShot by hand and allow it in System Settings, under Privacy & Security, Screen & System Audio Recording.")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        if let window {
            guard let w = content.windows.first(where: { $0.windowID == window }) else { throw Problem("There's no window \(window) on screen. list_windows shows the ones there are.") }
            let filter = SCContentFilter(desktopIndependentWindow: w)
            return Shot(image: try await Self.grab(filter), scale: CGFloat(filter.pointPixelScale), screen: NSScreen.main)
        }
        let own = Set(NSApp.windows.filter { $0.isVisible && !($0 is PinPanel) }.map { CGWindowID($0.windowNumber) })
        var shot: FrozenDisplay?
        try await freeze(content, only: display ?? CGMainDisplayID(), without: own) { shot = $0 }
        guard let shot else { throw Problem("That screen couldn't be captured.") }
        return try part(shot)
    }

    private func freeze(_ content: SCShareableContent, only: CGDirectDisplayID?, without own: Set<CGWindowID> = [],
                        each: (FrozenDisplay) -> Void) async throws {
        var any = false
        let hidden = content.windows.filter { own.contains($0.windowID) }
        // The screen being pointed at first; it's the one about to be used.
        let mouse = NSEvent.mouseLocation, here = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }?.displayID
        for d in content.displays.sorted(by: { $0.displayID == here && $1.displayID != here }) where only == nil || d.displayID == only {
            guard let screen = NSScreen.screens.first(where: { $0.displayID == d.displayID }) else { continue }
            let filter = SCContentFilter(display: d, excludingWindows: hidden)
            each(FrozenDisplay(id: d.displayID, image: try await Self.grab(filter), scale: CGFloat(filter.pointPixelScale), screen: screen))
            any = true
        }
        if !any { throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "No display could be captured."]) }
    }

    private static func grab(_ filter: SCContentFilter) async throws -> CGImage {
        let c = SCStreamConfiguration()
        c.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        c.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        c.showsCursor = false
        c.captureResolution = .best
        c.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c)
    }

    private static func windowsOnScreen() -> [WindowInfo] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard w[kCGWindowLayer as String] as? Int == 0, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b as CFDictionary),
                  r.width > 40, r.height > 40 else { return nil }
            return WindowInfo(id: id, frame: r)
        }
    }

    private func deliver(_ d: FrozenDisplay, _ sel: Selection) {
        let windowList = content?.windows ?? []
        finish()
        switch sel {
        case .area(let r): deliver(d, r)
        case .window(let w):
            let o = CGDisplayBounds(d.id).origin
            let local = w.frame.offsetBy(dx: -o.x, dy: -o.y)
            guard let sc = windowList.first(where: { $0.windowID == w.id }) else { deliver(d, local); return }
            Task {
                // On its own, the window comes out whole even when something covers it.
                let filter = SCContentFilter(desktopIndependentWindow: sc)
                if let img = try? await Self.grab(filter) {
                    onShot(Shot(image: img, scale: CGFloat(filter.pointPixelScale), screen: d.screen))
                } else { deliver(d, local) }
            }
        }
    }

    private func deliver(_ d: FrozenDisplay, _ r: CGRect) {
        guard let img = Self.crop(d.image, points: r, scale: d.scale) else { onCancel(); return }
        onShot(Shot(image: img, scale: d.scale, screen: d.screen))
    }

    static func crop(_ image: CGImage, points r: CGRect, scale s: CGFloat) -> CGImage? {
        let px = CGRect(x: r.minX * s, y: r.minY * s, width: r.width * s, height: r.height * s).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return px.isEmpty ? nil : image.cropping(to: px)
    }

    private func finish() {
        follower?.invalidate()
        prompts?.invalidate(); prompts = nil; steppedAside = false
        overlays.forEach { $0.orderOut(nil) }
        overlays = []
        frozen = [:]
        content = nil
        waiting = nil
        recording = false; scrolling = false
        previousApp = nil
        busy = false
        NSCursor.arrow.set()
    }

    private func askForPermission() {
        _ = CGRequestScreenCaptureAccess() // adds koolShot to the list in System Settings
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "koolShot needs permission to see your screen"
        a.informativeText = "In System Settings, open Privacy & Security, then Screen & System Audio Recording, and turn on koolShot. Then quit and reopen koolShot."
        a.addButton(withTitle: "Open System Settings")
        a.addButton(withTitle: "Not Now")
        if a.runModal() == .alertFirstButtonReturn,
           let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(u) }
    }
}

final class OverlayPanel: NSPanel {
    let displayID: CGDirectDisplayID
    let overlay: OverlayView

    init(screen: NSScreen, windows: [WindowInfo], recording: Bool = false, done: @escaping (Selection?) -> Void) {
        displayID = screen.displayID
        let origin = CGDisplayBounds(displayID).origin
        let local = windows.map { WindowInfo(id: $0.id, frame: $0.frame.offsetBy(dx: -origin.x, dy: -origin.y)) }
        overlay = OverlayView(size: screen.frame.size, scale: screen.backingScaleFactor, windows: local, recording: recording) { sel in
            // Hand windows back in global coordinates.
            if case .window(let w) = sel { done(windows.first { $0.id == w.id }.map { .window($0) }) } else { done(sel) }
        }
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above everything, including other apps' full-screen overlays.
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = false // take clicks even while see-through
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        contentView = overlay
        setFrame(screen.frame, display: false)
        makeFirstResponder(overlay)
    }
    override var canBecomeKey: Bool { true }
}

/// The frozen screen: drag for an area, click for the window under the pointer, Esc to cancel.
/// When that's turned on in Settings, a screenshot's area then stays up with handles, to be resized or moved, until Return, a double-click or the Capture button.
/// (An area to record is adjusted on the live screen instead, beside the Record button.)
final class OverlayView: NSView {
    /// Everything here is a plain layer that the graphics chip puts together. Painting a whole big screen for each
    /// step of a drag took longer than one frame.
    private let picture = Pane(), clear = Pane(), edge = Pane(), shades = (0..<4).map { _ in Pane() }
    private let hint = Chip(size: 15, pad: CGSize(width: 16, height: 9), corner: 9), measure = Chip(size: 12, pad: CGSize(width: 6, height: 3), corner: 4)
    /// False until the screen has been photographed; the live screen shows through until then.
    private var frozen = false
    private var scale: CGFloat
    private let windows: [WindowInfo]
    private let done: (Selection?) -> Void
    private var start: CGPoint?
    private let handles = AreaEdit.grips(shaped: false).map { _ in Pane() }, go = Chip(size: 13, pad: CGSize(width: 12, height: 7), corner: 8)
    /// True once an area has been drawn and is waiting to be adjusted or used.
    private(set) var adjusting = false
    /// Whether a screenshot's area waits to be adjusted at all. A choice in Settings.
    var adjusts = Prefs.adjustArea
    private var held: (grip: Grip, from: CGPoint, was: CGRect)?
    private var lastTap = Date.distantPast, redo = false
    private(set) var area: CGRect?
    var isPressed: Bool { start != nil || held != nil }
    /// Chooses the same area as last time. Nil when there isn't one.
    var onLast: (() -> Void)? { didSet { refresh() } }
    private var hover: WindowInfo?
    private var ticksDown = 0, ticksUp = 0
    private var firstDown = CGPoint.zero

    private let recording: Bool
    /// Choosing the part of the screen for a scrolling capture, which is picked from the live screen as a recording's is.
    var scrolling = false { didSet { refresh() } }
    private var pointer: CGPoint?
    private var shape: CGSize? { SavedSizes.shared.current.shape }
    /// With a set size, the box that a click would capture.
    private var placed: CGRect? { if let shape, let pointer { boxed(shape, around: pointer, in: bounds) } else { nil } }

    init(size: CGSize, scale: CGFloat, windows: [WindowInfo], recording: Bool = false, done: @escaping (Selection?) -> Void) {
        self.scale = scale
        self.windows = windows
        self.recording = recording
        self.done = done
        super.init(frame: CGRect(origin: .zero, size: size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        wantsLayer = true
        picture.frame = bounds
        shades.forEach { $0.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor }
        clear.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor // so clicks stay here
        for h in handles {
            h.layer?.backgroundColor = NSColor.white.cgColor
            h.layer?.borderColor = NSColor.black.withAlphaComponent(0.7).cgColor; h.layer?.borderWidth = 1; h.layer?.cornerRadius = 2
        }
        go.fill = .controlAccentColor
        go.text = "Capture  ⏎"
        ([picture, clear] + shades + [edge] + handles + [hint, measure, go]).forEach(addSubview)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ cg: CGImage, scale s: CGFloat) {
        scale = s
        frozen = true
        picture.layer?.contents = cg
        refresh()
    }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// While an area is being adjusted the pointer changes with what's under it, which is set as it moves.
    override func resetCursorRects() { if !adjusting { addCursorRect(bounds, cursor: KCursor.shared) } }
    private func cursor(at p: CGPoint) -> NSCursor {
        if let held { return held.grip == .body ? .closedHand : held.grip.cursor }
        guard let r = area else { return KCursor.shared }
        if go.frame.contains(p) { return .pointingHand }
        return AreaEdit.grip(at: p, on: r, shaped: shape != nil)?.cursor ?? KCursor.shared
    }

    /// Moves the pieces to match what's selected.
    func refresh() {
        let bright = area ?? (shape == nil ? hover?.frame.intersection(bounds) : placed)
        let b = bright ?? .zero, full = bounds
        // Above, below, left and right of the bright part.
        shades[0].frame = bright == nil ? full : CGRect(x: 0, y: 0, width: full.width, height: b.minY)
        shades[1].frame = bright == nil ? .zero : CGRect(x: 0, y: b.maxY, width: full.width, height: max(0, full.height - b.maxY))
        shades[2].frame = CGRect(x: 0, y: b.minY, width: b.minX, height: b.height)
        shades[3].frame = CGRect(x: b.maxX, y: b.minY, width: bright == nil ? 0 : max(0, full.width - b.maxX), height: b.height)
        clear.isHidden = frozen || bright == nil
        clear.frame = b

        hint.isHidden = area != nil && !adjusting
        let spots = AreaEdit.grips(shaped: shape != nil)
        for (h, g) in zip(handles, AreaEdit.grips(shaped: false)) {
            h.isHidden = !adjusting || !spots.contains(g)
            let c = AreaEdit.point(g, on: b)
            h.frame = CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)
        }
        go.isHidden = !adjusting
        if adjusting {
            hint.text = "Drag a handle to resize, or drag inside to move.     Return or double-click to capture     Esc to cancel"
            // Kept off the area when that is near the top.
            hint.setFrameOrigin(CGPoint(x: (full.midX - hint.frame.width / 2).rounded(), y: b.minY < 110 && b.maxY < full.maxY - 120 ? full.maxY - 100 : 60))
        } else if area == nil {
            let how = shape != nil ? "Click to \(recording ? "choose" : "capture") this box, or drag to choose how much fits in it."
                : scrolling ? "Drag over the part that scrolls, or click a window. Then scroll down."
                : recording ? "Drag over what you want to record, or click a window.  Return records the whole screen." : "Drag over an area, or click a window."
            hint.text = "\(how)     Size: \(SavedSizes.shared.current.title)   ← → to change\(onLast == nil ? "" : "     R: same area again")"
            hint.setFrameOrigin(CGPoint(x: (full.midX - hint.frame.width / 2).rounded(), y: 60))
        }
        edge.isHidden = bright == nil
        measure.isHidden = bright == nil || (area == nil && shape == nil)
        guard bright != nil else { return }
        let window = area == nil && shape == nil, line: CGFloat = window ? 3 : 1
        edge.frame = b.insetBy(dx: -line / 2, dy: -line / 2)
        edge.layer?.borderWidth = line
        edge.layer?.borderColor = (window ? NSColor.controlAccentColor : .white).cgColor
        guard !measure.isHidden else { return }
        let px = CGSize(width: b.width * scale, height: b.height * scale), out = SavedSizes.shared.current.pixels(for: px)
        measure.text = "\(Int(out.width)) × \(Int(out.height))\(out.width > px.width + 4 ? "  enlarged, may look soft" : "")"
        let size = measure.frame.size
        measure.setFrameOrigin(CGPoint(x: max(b.maxX - size.width, 4), y: b.maxY + 6 + size.height > full.maxY ? b.maxY - size.height - 6 : b.maxY + 6))
        guard adjusting else { return }
        let button = go.frame.size, under = b.maxY + 6 + button.height <= full.maxY
        // Beside the size, on whichever side has room.
        let x = b.width >= size.width + button.width + 10 ? b.minX + (under ? 0 : 6) : measure.frame.minX - button.width - 8 >= 4 ? measure.frame.minX - button.width - 8 : measure.frame.maxX + 8
        go.setFrameOrigin(CGPoint(x: x, y: under ? b.maxY + 6 : b.maxY - button.height - 6))
    }

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    override func mouseEntered(with event: NSEvent) { window?.makeKey() }
    override func mouseExited(with event: NSEvent) { hover = nil; pointer = nil; refresh() }
    override func mouseMoved(with event: NSEvent) {
        let p = point(event)
        point(at: p)
        let w = windows.first { $0.frame.contains(p) }
        if w?.id != hover?.id { hover = w; refresh() }
    }
    private func point(at p: CGPoint) {
        if adjusting { cursor(at: p).set() }
        if p != pointer { pointer = p; if shape != nil { refresh() } }
    }
    override func mouseDown(with event: NSEvent) { if !isPressed { Trace.log("mouse down"); press(point(event)) } }
    override func mouseDragged(with event: NSEvent) { drag(to: point(event)) }
    override func mouseUp(with event: NSEvent) { if isPressed { Trace.log("mouse up"); release() } }

    /// Follows the button itself. macOS sometimes gives a press to the app underneath, and the drag was then lost.
    /// Called many times a second with the button's real state and the pointer in this view's coordinates.
    func follow(down: Bool, at p: CGPoint) {
        if down {
            ticksUp = 0
            if isPressed { drag(to: p); return }
            // Give the normal event a moment to arrive first.
            if ticksDown == 0 { firstDown = p }
            ticksDown += 1
            if ticksDown == 3 { Trace.log("PRESS WASN'T DELIVERED; following the button instead"); press(firstDown); drag(to: p) }
        } else {
            ticksDown = 0
            guard isPressed else { point(at: p); return }
            ticksUp += 1
            if ticksUp == 3 { Trace.log("RELEASE WASN'T DELIVERED; the button is up"); release() }
        }
    }

    func press(_ p: CGPoint) {
        if adjusting, let r = area {
            if go.frame.contains(p) { confirm(); return }
            if let g = AreaEdit.grip(at: p, on: r, shaped: shape != nil) {
                if g == .body, Date().timeIntervalSince(lastTap) < 0.4 { confirm(); return }
                held = (g, p, r)
                cursor(at: p).set()
                return
            }
            // A press anywhere else starts over.
            adjusting = false; area = nil; redo = true
            window?.invalidateCursorRects(for: self)
            KCursor.shared.set()
        }
        start = p
        pointer = p
        hover = windows.first { $0.frame.contains(p) }
        refresh()
    }
    func drag(to p: CGPoint) {
        if let h = held {
            let r = AreaEdit.move(h.grip, h.was, by: CGPoint(x: p.x - h.from.x, y: p.y - h.from.y), in: bounds, shape: shape)
            if r != area { area = r; refresh() }
            return
        }
        guard let start else { return }
        let r = shape.map { rectBetween(start, p, shape: $0, in: bounds) } ?? rectBetween(start, p).intersection(bounds)
        guard area != nil || hypot(p.x - start.x, p.y - start.y) > 4, r != area else { return }
        if area == nil { Trace.log("drag began") }
        area = r
        refresh()
    }
    private func release() {
        if let h = held {
            held = nil
            // Two presses on the same spot, close together, are a double-click.
            if h.grip == .body, area == h.was { lastTap = Date() }
            if let pointer { cursor(at: pointer).set() }
            return
        }
        guard start != nil else { return }
        start = nil
        let again = redo
        redo = false
        if let r = area {
            if r.width >= 2, r.height >= 2 { adjust(r) } else { area = nil; refresh() }
        } else if let placed { adjust(placed) } else if again { refresh() } // a click off the area only lets go of it
        else if let hover { done(.window(hover)) } else if recording { done(.area(bounds)) }
    }
    /// A screenshot's area waits here to be resized or moved. An area to record gets its handles beside the Record button.
    private func adjust(_ r: CGRect) {
        if recording || !adjusts { done(.area(r)); return }
        area = r
        adjusting = true
        refresh()
        window?.invalidateCursorRects(for: self)
    }
    func confirm() { if let r = area { done(.area(r)) } }
    /// Where the Capture button is, for checking.
    var captureButton: CGRect { go.frame }
    override func rightMouseDown(with event: NSEvent) { done(nil) }
    override func keyDown(with event: NSEvent) { 
        if event.keyCode == 53 { done(nil); return }
        if adjusting, let r = area {
            if event.keyCode == 36 || event.keyCode == 76 { confirm(); return }
            // The arrow keys nudge it, ten times as far with Shift.
            let by: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            let d: CGPoint? = switch event.keyCode { case 123: CGPoint(x: -by, y: 0); case 124: CGPoint(x: by, y: 0); case 125: CGPoint(x: 0, y: by); case 126: CGPoint(x: 0, y: -by); default: nil }
            if let d { area = AreaEdit.move(.body, r, by: d, in: bounds); refresh() }
            return
        }
        if area == nil, start == nil, event.charactersIgnoringModifiers?.lowercased() == "r" { onLast?(); return }
        if event.keyCode == 123 || event.keyCode == 124, area == nil {
            SavedSizes.shared.step(event.keyCode == 124 ? 1 : -1)
            for w in NSApp.windows { (w as? OverlayPanel)?.overlay.refresh() }
            refresh()
        }
        if recording, event.keyCode == 36 || event.keyCode == 76 { done(.area(bounds)) }
    }
    override func cancelOperation(_ sender: Any?) { done(nil) }
}

/// A piece of the selection screen. Never takes the mouse.
private class Pane: NSView {
    init() { super.init(frame: .zero); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
/// White text on a dark rounded box that fits it.
private final class Chip: Pane {
    private let attributes: [NSAttributedString.Key: Any], pad: CGSize, corner: CGFloat
    init(size: CGFloat, pad: CGSize, corner: CGFloat) {
        attributes = [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white]
        self.pad = pad; self.corner = corner
        super.init()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    var fill = NSColor.black.withAlphaComponent(0.8)
    var text = "" { didSet {
        guard text != oldValue else { return }
        let s = (text as NSString).size(withAttributes: attributes)
        setFrameSize(CGSize(width: ceil(s.width) + pad.width * 2, height: ceil(s.height) + pad.height * 2))
        needsDisplay = true
    } }
    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: corner, yRadius: corner).fill()
        (text as NSString).draw(at: CGPoint(x: pad.width, y: pad.height), withAttributes: attributes)
    }
}
