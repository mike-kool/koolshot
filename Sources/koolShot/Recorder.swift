import AppKit
import AVFoundation
import ScreenCaptureKit

/// Records part of a screen to a file, with a small Stop control that stays out of the video.
@MainActor
final class Recorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    enum Phase { case idle, ready, starting, recording, stopping }
    private(set) var phase = Phase.idle { didSet { onPhase() } }
    var onPhase: () -> Void = {}
    /// The finished file and how many pixels it has per point.
    /// The last is where the camera picture was on screen, as parts of the recorded area, when the camera was on.
    /// Then whatever was drawn over it as it was made, timed from its first frame.
    var onDone: (URL, CGFloat, CGRect?, [Annotation]) -> Void = { _, _, _, _ in }
    var onFail: (Error) -> Void = { _ in }
    var stopKey = ""
    /// Tells the user why the microphone can't be turned on.
    static var onNoMicrophone: (_ blocked: Bool) -> Void = { _ in }
    static var onNoCamera: (_ blocked: Bool) -> Void = { _ in }
    /// What to record besides the picture. Both start off, and are remembered.
    static var defaults = UserDefaults.standard
    static var microphone: Bool { get { defaults.bool(forKey: "recordMicrophone") } set { defaults.set(newValue, forKey: "recordMicrophone") } }
    static var computerAudio: Bool { get { defaults.bool(forKey: "recordComputerAudio") } set { defaults.set(newValue, forKey: "recordComputerAudio") } }

    static var camera: Bool { get { defaults.bool(forKey: "recordCamera") } set { defaults.set(newValue, forKey: "recordCamera") } }

    private var cam: CameraRecorder?, bubble: CameraBubble?, placed: CGRect?
    /// The drawing tools beside a recording, and what was drawn once they're put away.
    private(set) var live: LiveDraw?
    /// Click rings and key presses, which are part of the recording.
    private(set) var taps: TapOverlay?
    private var drawn: [Annotation] = [], startedAt: Double?
    private var chosen: (px: CGRect, r: CGRect, screen: NSScreen, folder: URL)?
    private var lastPress = Date.distantPast, lastSwitch = Date.distantPast
    private var stream: SCStream?
    private var mic: MicRecorder?
    private let firstFrame = FirstFrame()
    /// For measuring what the microphone hears without echo cancelling.
    static var testPlain = false
    private var output: SCRecordingOutput?
    private var file: URL?
    private var scale: CGFloat = 2
    private var began: Date?
    private(set) var border: AreaFrame?
    /// Darkens everything around the area until recording starts.
    private(set) var dims: [DimPanel] = []
    /// The part of the outline being dragged, before recording starts.
    private var held: (grip: Grip, from: CGPoint, was: CGRect)?
    /// What will be recorded, in points from the top left of its screen.
    var area: CGRect? { chosen?.r }
    private(set) var pill: RecordPanel?
    private var clock: Timer?
    private var pressed: RecordPanel.Target?, wasDown = false

    nonisolated static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("koolShot/Recordings")
    var elapsed: String { Clip.stamp(began.map { Date().timeIntervalSince($0) } ?? 0) }

    /// Outlines the area and waits for the Record button. The area is in points from the top left of the screen.
    func prepare(_ area: CGRect, on screen: NSScreen, to folder: URL = Recorder.folder) {
        guard phase == .idle else { return }
        // Permission can be taken away in System Settings. Show it as off, rather than record silence.
        if Self.microphone, AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { Self.microphone = false }
        if Self.camera, AVCaptureDevice.authorizationStatus(for: .video) != .authorized { Self.camera = false }
        placed = nil
        phase = .ready
        watchPrompts(true)
        scale = screen.backingScaleFactor
        let (px, r) = fit(area)
        chosen = (px, r, screen, folder)
        showControls(r, screen)
    }
    /// Video needs an even number of pixels each way.
    private func fit(_ area: CGRect) -> (px: CGRect, r: CGRect) {
        let px = CGRect(x: (area.minX * scale).rounded(), y: (area.minY * scale).rounded(),
                        width: max(2, (area.width * scale / 2).rounded(.down) * 2), height: max(2, (area.height * scale / 2).rounded(.down) * 2))
        return (px, CGRect(x: px.minX / scale, y: px.minY / scale, width: px.width / scale, height: px.height / scale))
    }
    /// Changes what will be recorded, while it still waits for the Record button. The controls and the camera picture follow.
    func reshape(to area: CGRect, moved: Bool = false) {
        guard phase == .ready, let (_, old, screen, folder) = chosen else { return }
        let (px, r) = fit(area)
        guard r != old else { return }
        chosen = (px, r, screen, folder)
        let up = Self.onScreen(r, screen), was = Self.onScreen(old, screen)
        border?.show(up, on: screen.frame, grips: AreaEdit.grips(shaped: SavedSizes.shared.current.shape != nil))
        dims.forEach { $0.show(around: up) }
        if let pill { place(pill, under: up, on: screen) }
        if let bubble {
            // Carried along when the area moves, and kept inside it when it shrinks.
            let f = moved ? bubble.frame.offsetBy(dx: up.minX - was.minX, dy: up.minY - was.minY) : bubble.frame
            bubble.setFrameOrigin(NSPoint(x: max(up.minX, min(f.minX, up.maxX - f.width)), y: max(up.minY, min(f.minY, up.maxY - f.height))))
        }
    }

    /// The one button: records when ready, stops when recording.
    func press() {
        // One click can arrive twice, from macOS and from watching the button.
        guard Date().timeIntervalSince(lastPress) > 0.5 else { return }
        lastPress = Date()
        if phase == .ready { begin() } else { stop() }
    }
    func cancel() { if phase == .ready { reset() } }

    private func press(_ t: RecordPanel.Target) {
        switch t {
        case .main: press()
        case .close: cancel()
        case .microphone, .computer, .camera:
            guard phase == .ready, Date().timeIntervalSince(lastSwitch) > 0.25 else { return } // one click can arrive twice
            lastSwitch = Date()
            if t == .camera { if Self.camera { Self.camera = false } else { Self.turnOnCamera() }; return }
            if t == .computer { Self.computerAudio.toggle() } else if Self.microphone { Self.microphone = false } else { Self.turnOnMicrophone() }
        }
    }
    /// macOS is asking for the microphone or the camera, or has stopped asking.
    static var onAsking: @MainActor (Bool) -> Void = { _ in }
    private var asking = false, popUp = false, prompts: Timer?
    /// The outline and the controls are out of the way because macOS is asking something.
    private(set) var steppedAside = false
    /// Before recording starts, the outline and the controls make way for a pop-up from macOS, and come back when it's answered.
    private func makeWay() {
        let aside = phase == .ready && (asking || popUp)
        guard aside != steppedAside else { return }
        steppedAside = aside
        let mine: [NSWindow?] = dims + [border, pill, bubble]
        if aside { mine.forEach { $0?.orderOut(nil) } } else if phase == .ready {
            mine.forEach { $0?.orderFrontRegardless() }
            pill?.makeKey()
        }
    }
    private func watchPrompts(_ on: Bool) {
        prompts?.invalidate(); prompts = nil
        asking = false; popUp = false
        if on {
            Self.onAsking = { [weak self] a in self?.asking = a; self?.makeWay() }
            prompts = SystemPrompt.watch { [weak self] p in self?.popUp = p; self?.makeWay() }
        } else { Self.onAsking = { _ in }; steppedAside = false }
    }
    static func turnOnMicrophone() {
        guard AVCaptureDevice.default(for: .audio) != nil else { onNoMicrophone(false); return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphone = true
        case .notDetermined: Task { onAsking(true); let ok = await AVCaptureDevice.requestAccess(for: .audio); onAsking(false); if ok { microphone = true } }
        default: onNoMicrophone(true)
        }
    }

    static func turnOnCamera() {
        guard CameraRecorder.device(CameraPrefs.device) != nil else { onNoCamera(false); return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: camera = true
        case .notDetermined: Task { onAsking(true); let ok = await AVCaptureDevice.requestAccess(for: .video); onAsking(false); if ok { camera = true } }
        default: onNoCamera(true)
        }
    }
    /// Shows or hides the live camera picture to match the switch. It starts in the corner chosen in Settings.
    private func showCamera() {
        guard phase == .ready, Self.camera != (cam != nil), let (_, r, screen, _) = chosen else { return }
        guard Self.camera else { hideCamera(); return }
        guard let device = CameraRecorder.device(CameraPrefs.device) else { Self.camera = false; Self.onNoCamera(false); return }
        let c = CameraRecorder()
        do { try c.open(device, mirrored: CameraPrefs.mirrored) } catch { Self.camera = false; Self.onNoCamera(false); return }
        let up = Self.onScreen(r, screen), box = CameraPrefs.box(in: r.size)
        let b = CameraBubble(c.session, frame: CGRect(x: up.minX + box.minX, y: up.maxY - box.maxY, width: box.width, height: box.height), shape: CameraPrefs.shape, mirrored: CameraPrefs.mirrored)
        b.orderFrontRegardless()
        cam = c; bubble = b
    }
    private func hideCamera() {
        cam?.cancel(); cam = nil
        bubble?.orderOut(nil); bubble = nil
    }
    static func onScreen(_ r: CGRect, _ screen: NSScreen) -> CGRect {
        let f = screen.frame
        return CGRect(x: f.minX + r.minX, y: f.maxY - r.maxY, width: r.width, height: r.height)
    }

    private func begin() {
        Toast.hide()
        guard let (px, r, screen, folder) = chosen else { return }
        held = nil
        clearDims() // the rest of the screen is needed again, and is never recorded dark
        // Locked in from here: the handles go, and "same area again" means this one.
        if r.width >= screen.frame.width, r.height >= screen.frame.height { border?.orderOut(nil); border = nil }
        else { border?.show(Self.onScreen(r, screen), on: screen.frame, grips: nil) }
        LastArea.saved = LastArea(rect: r, display: screen.displayID, screen: screen.frame.size)
        drawn = []; startedAt = nil
        if Prefs.showClicks || Prefs.showKeys {
            taps = TapOverlay(area: Self.onScreen(r, screen), clicks: Prefs.showClicks, keys: Prefs.showKeys)
            taps?.orderFrontRegardless()
        }
        if Prefs.drawWhileRecording {
            live = LiveDraw(px: px.size, scale: scale, area: Self.onScreen(r, screen), on: screen)
            // The Record bar and the camera picture stay above the sheet that's drawn on.
            bubble?.orderFrontRegardless(); pill?.orderFrontRegardless()
        }
        watchPrompts(false)
        phase = .starting
        Task {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                // Kept in the name so the editor can tell the sounds apart, even after a crash.
                let id = UUID().uuidString, url = folder.appendingPathComponent(id + (Self.computerAudio ? "-computer" : "") + ".mp4")
                let filter = try await filter(for: screen.displayID)
                let c = SCStreamConfiguration()
                c.sourceRect = r
                c.width = Int(px.width); c.height = Int(px.height)
                c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(Prefs.framesPerSecond))
                c.showsCursor = Prefs.showPointer
                c.captureResolution = .best
                c.colorSpaceName = CGColorSpace.sRGB
                c.capturesAudio = Self.computerAudio
                c.excludesCurrentProcessAudio = true
                c.captureMicrophone = false // recorded separately, so the speakers' sound can be taken out of it
                let o = Self.outputSettings()
                o.outputURL = url
                o.outputFileType = .mp4
                o.videoCodecType = .hevc // screens can be wider than H.264 allows
                let out = SCRecordingOutput(configuration: o, delegate: self)
                let s = SCStream(filter: filter, configuration: c, delegate: self)
                try s.addRecordingOutput(out)
                firstFrame.clear()
                try s.addStreamOutput(firstFrame, type: .screen, sampleHandlerQueue: firstFrame.queue)
                if Self.microphone {
                    let m = MicRecorder()
                    try m.start(to: folder.appendingPathComponent(id + ".m4a"), cancelEcho: Prefs.cancelEcho && !Self.testPlain)
                    mic = m
                }
                cam?.start(to: folder.appendingPathComponent(id + ".camera-raw.mov"))
                stream = s; output = out; file = url
                try await s.startCapture()
            } catch { fail(error) }
        }
    }

    static func outputSettings() -> SCRecordingOutputConfiguration {
        let o = SCRecordingOutputConfiguration()
        // Otherwise macOS mixes the two sounds into one track, and they can't be pulled apart afterwards.
        if #available(macOS 27.0, *) { o.mixesAudioWithMicrophone = false }
        return o
    }

    func stop() {
        guard phase == .recording, let stream else { return }
        phase = .stopping
        hideControls()
        Task { do { try await stream.stopCapture() } catch { finish() } }
        // The file normally closes at once; don't wait forever if it doesn't.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in if self?.phase == .stopping, self?.stream === stream { self?.finish() } }
    }

    /// Everything on the display except the Stop control and the outline.
    private func filter(for id: CGDirectDisplayID) async throws -> SCContentFilter {
        let mine = Set((([border, pill, bubble] as [NSWindow?]).compactMap { $0 } + (live?.windows ?? [])).compactMap { CGWindowID(exactly: $0.windowNumber) })
        for tries in 0..<10 {
            let c = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let d = c.displays.first(where: { $0.displayID == id }) else { break }
            let found = c.windows.filter { mine.contains($0.windowID) }
            if found.count == mine.count { return SCContentFilter(display: d, excludingWindows: found) }
            if tries == 9 { return SCContentFilter(display: d, excludingApplications: c.applications.filter { $0.processID == getpid() }, exceptingWindows: []) }
            try await Task.sleep(for: .milliseconds(50)) // they were only just put on screen
        }
        throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "That screen can't be recorded."])
    }

    private func started() {
        guard phase == .starting else { return }
        began = Date(); startedAt = CACurrentMediaTime()
        phase = .recording
    }
    private func finish() {
        guard phase != .idle else { return }
        let url = file, s = scale, voice = mic?.stop(), first = firstFrame.time, camera = cam
        // Drawings are timed by the same clock as the frames, so they land where they were made.
        let marks = (first ?? startedAt).map { LiveDraw.timed(drawn, from: $0) } ?? []
        mic = nil; cam = nil
        reset()
        let at = placed
        guard let url else { camera?.cancel(); return }
        Task {
            // The camera is lined up first, while the recording still has the name it was made with.
            var mine: URL?
            if let shot = await camera?.stop() { mine = await CameraRecorder.align(shot, to: url, firstFrame: first) }
            // If the microphone can't be put in, the recording is still kept.
            var done = url
            if let voice { done = await MicRecorder.merge(video: url, voice: voice, firstFrame: first) ?? url }
            onDone(done, s, mine == nil ? nil : at, marks)
        }
    }
    private func fail(_ error: Error) {
        guard phase != .idle else { return }
        reset()
        onFail(error)
    }
    private func reset() {
        watchPrompts(false)
        hideControls()
        mic?.cancel(); mic = nil
        cam?.cancel(); cam = nil
        stream = nil; output = nil; file = nil; began = nil; chosen = nil; drawn = []; startedAt = nil
        phase = .idle
    }

    nonisolated func recordingOutputDidStartRecording(_ o: SCRecordingOutput) { Task { @MainActor in if o === output { started() } } }
    nonisolated func recordingOutputDidFinishRecording(_ o: SCRecordingOutput) { Task { @MainActor in if o === output { finish() } } }
    nonisolated func recordingOutput(_ o: SCRecordingOutput, didFailWithError error: Error) { Task { @MainActor in if o === output { fail(error) } } }
    /// Also how macOS reports its own Stop button in the menu bar. Keep what was recorded.
    nonisolated func stream(_ s: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard s === stream else { return }
            if phase == .starting { fail(error); return }
            try? await Task.sleep(for: .seconds(1))
            if s === stream { finish() }
        }
    }

    // MARK: Controls

    private func showControls(_ r: CGRect, _ screen: NSScreen) {
        let f = screen.frame, up = Self.onScreen(r, screen)
        dims = NSScreen.screens.map { DimPanel(screen: $0) }
        dims.forEach { $0.show(around: up); $0.orderFrontRegardless() }
        let b = AreaFrame()
        b.show(up, on: f, grips: AreaEdit.grips(shaped: SavedSizes.shared.current.shape != nil))
        b.orderFrontRegardless()
        border = b
        let p = RecordPanel(key: stopKey, press: { [weak self] in self?.press($0) })
        place(p, under: up, on: screen)
        p.orderFrontRegardless()
        p.makeKey() // so Esc cancels
        pill = p
        wasDown = true
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }
    /// Under the area if it fits, else just inside its bottom edge.
    private func place(_ p: NSPanel, under up: CGRect, on screen: NSScreen) {
        let room = screen.visibleFrame, size = p.frame.size
        let y = up.minY - size.height - 14 >= room.minY ? up.minY - size.height - 14 : max(up.minY, room.minY) + 14
        p.setFrameOrigin(NSPoint(x: min(max(up.midX - size.width / 2, room.minX + 8), room.maxX - size.width - 8), y: y))
    }
    private func clearDims() { dims.forEach { $0.orderOut(nil) }; dims = [] }
    private func hideControls() {
        held = nil
        clearDims()
        clock?.invalidate(); clock = nil
        // Where the camera picture was left is where it starts out in the editor.
        if let bubble, let (_, r, screen, _) = chosen { placed = bubble.place(in: Self.onScreen(r, screen)) }
        bubble?.orderOut(nil); bubble = nil
        if let live { drawn = live.finish(); self.live = nil }
        taps?.finish(); taps = nil
        border?.orderOut(nil); border = nil
        pill?.orderOut(nil); pill = nil
        pressed = nil
    }
    private func tick() {
        guard let pill else { return }
        live?.tick()
        showCamera()
        pill.show(phase, elapsed, microphone: Self.microphone, computer: Self.computerAudio, camera: Self.camera)
        // Clicks don't always reach koolShot on their own, so watch the button as well.
        let down = NSEvent.pressedMouseButtons & 1 != 0, over = pill.target(at: NSEvent.mouseLocation)
        // The outline is followed the same way: a handle resizes the area, and the line between handles moves it.
        if phase == .ready, let (_, r, screen, _) = chosen {
            let f = screen.frame, m = NSEvent.mouseLocation, p = CGPoint(x: m.x - f.minX, y: f.maxY - m.y)
            let shape = SavedSizes.shared.current.shape
            if !down { held = nil }
            else if let h = held {
                reshape(to: AreaEdit.move(h.grip, h.was, by: CGPoint(x: p.x - h.from.x, y: p.y - h.from.y), in: CGRect(origin: .zero, size: f.size), shape: shape), moved: h.grip == .body)
            } else if !wasDown, !pill.frame.contains(m), bubble?.frame.contains(m) != true,
                      let g = AreaEdit.grip(at: p, on: r, shaped: shape != nil, reach: 9, inside: false) { held = (g, p, r) }
        }
        if down, !wasDown { pressed = over }
        if !down, wasDown, let was = pressed { pressed = nil; if over == was { press(was) } }
        wasDown = down
    }

    static func panel(_ r: NSRect) -> NSPanel {
        let p = NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        dress(p)
        return p
    }
    static func dress(_ p: NSPanel) {
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
    }
}

/// The outline of what is recorded. It is never in the recording. Until Record is pressed it has handles and takes the mouse
/// along its line, so the area can be resized or moved; what's inside the area stays clickable.
final class AreaFrame: NSPanel {
    private let view = FrameView()
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Recorder.dress(self)
        contentView = view
        setAccessibilityLabel("Recording area")
    }
    /// `up` is the area in screen coordinates. With no grips it is only a line.
    func show(_ up: CGRect, on screen: CGRect, grips: [Grip]?) {
        let f = up.insetBy(dx: -10, dy: -10).intersection(screen)
        setFrame(f, display: false)
        view.area = CGRect(x: up.minX - f.minX, y: f.maxY - up.maxY, width: up.width, height: up.height)
        view.grips = grips
        view.refresh()
        ignoresMouseEvents = grips == nil
    }
    /// Where the line and the handles are drawn, for checking.
    var line: CGRect { view.line }
}
private final class FrameView: NSView {
    var area = CGRect.zero, grips: [Grip]?
    override var isFlipped: Bool { true }
    /// Just outside the area, or just inside the screen's edge where the area reaches it.
    var line: CGRect { area.insetBy(dx: -2, dy: -2).intersection(bounds.insetBy(dx: 1, dy: 1)) }
    /// The dashes and their light show while the area can still be changed. Once it's recording, it's a still red line.
    private let outline = AreaOutline(), handles = (0..<8).map { _ in NSView() }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addSubview(outline)
        for h in handles {
            h.wantsLayer = true; h.layer?.backgroundColor = NSColor.white.cgColor; h.layer?.cornerRadius = 2.5; h.layer?.borderWidth = 1.5
            addSubview(h)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    func refresh() {
        outline.isHidden = grips == nil
        if grips != nil { outline.show(AreaOutline.box(around: area, in: bounds)) }
        let spots = (grips ?? []).filter { $0 != .body }
        for (i, h) in handles.enumerated() {
            h.isHidden = i >= spots.count
            guard i < spots.count else { continue }
            let c = AreaEdit.point(spots[i], on: line)
            h.frame = NSRect(x: c.x - 5.5, y: c.y - 5.5, width: 11, height: 11)
            h.layer?.borderColor = ToolbarPrefs.shared.theme.pointer.edge.cgColor
        }
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let r = line
        if grips != nil {
            // Barely there, but enough that a press on the line stays with koolShot instead of the app behind.
            let band = NSBezierPath(rect: r); band.lineWidth = 14
            NSColor.black.withAlphaComponent(0.02).setStroke(); band.stroke()
            return
        }
        let path = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4); path.lineWidth = 2
        NSColor.systemRed.setStroke(); path.stroke()
    }
}

/// Record, then Stop, with the time beside it.
final class RecordPanel: NSPanel {
    enum Target { case main, close, microphone, computer, camera }
    private let time = NSTextField(labelWithString: "Ready"), dot = NSView()
    private let button = NSButton(title: "", target: nil, action: nil), close = NSButton()
    private let mic = NSButton(), computer = NSButton(), camera = NSButton()
    private let key: String, onPress: (Target) -> Void
    private var shown: Recorder.Phase?, sound: [Bool]?

    init(key: String, press: @escaping (Target) -> Void) {
        self.key = key; onPress = press
        let size = NSSize(width: 382, height: 52)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Recorder.dress(self)
        isMovableByWindowBackground = true
        let v = NSView(frame: NSRect(origin: .zero, size: size))
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.96).cgColor; v.layer?.cornerRadius = 13
        v.appearance = NSAppearance(named: .darkAqua)
        close.frame = NSRect(x: 10, y: 14, width: 24, height: 24)
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Cancel")
        close.toolTip = "Cancel (Esc)"
        close.target = self; close.action = #selector(tapCancel)
        dot.frame = NSRect(x: 18, y: 21, width: 10, height: 10)
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor; dot.layer?.cornerRadius = 5
        time.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        time.textColor = .white
        time.frame = NSRect(x: 42, y: 16, width: 76, height: 20)
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 9
        button.target = self; button.action = #selector(tap)
        button.frame = NSRect(x: 240, y: 8, width: 134, height: 36)
        for (b, x, a) in [(mic, 122.0, #selector(tapMic)), (computer, 160, #selector(tapComputer)), (camera, 198, #selector(tapCamera))] {
            b.frame = NSRect(x: x, y: 10, width: 34, height: 32)
            b.isBordered = false; b.imagePosition = .imageOnly
            b.wantsLayer = true; b.layer?.cornerRadius = 8
            b.target = self; b.action = a
        }
        [close, dot, time, mic, computer, camera, button].forEach(v.addSubview)
        contentView = v
        show(.ready, "", microphone: Recorder.microphone, computer: Recorder.computerAudio, camera: Recorder.camera)
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onPress(.close) }
    @objc private func tap() { onPress(.main) }
    @objc private func tapCancel() { onPress(.close) }
    @objc private func tapMic() { onPress(.microphone) }
    @objc private func tapComputer() { onPress(.computer) }
    @objc private func tapCamera() { onPress(.camera) }

    func target(at p: NSPoint) -> Target? {
        func has(_ b: NSView) -> Bool { !b.isHidden && convertToScreen(b.convert(b.bounds, to: nil)).contains(p) }
        return has(button) ? .main : has(close) ? .close : has(mic) ? .microphone : has(computer) ? .computer : has(camera) ? .camera : nil
    }
    func show(_ phase: Recorder.Phase, _ elapsed: String, microphone: Bool, computer wantsComputer: Bool, camera wantsCamera: Bool) {
        if sound != [microphone, wantsComputer, wantsCamera] || phase != shown {
            sound = [microphone, wantsComputer, wantsCamera]
            for (b, on, name, yes, no) in [(mic, microphone, "Microphone", "mic.fill", "mic.slash"), (computer, wantsComputer, "Computer audio", "speaker.wave.2.fill", "speaker.slash"), (camera, wantsCamera, "Camera", "video.fill", "video.slash")] {
                let says = "\(name): \(on ? "on" : "off")"
                b.image = NSImage(systemSymbolName: on ? yes : no, accessibilityDescription: says)?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
                b.contentTintColor = on ? .white : NSColor(white: 0.6, alpha: 1)
                b.layer?.backgroundColor = (on ? NSColor.systemGreen.withAlphaComponent(0.75) : NSColor(white: 0.24, alpha: 1)).cgColor
                b.toolTip = phase == .ready ? "\(says). Click to turn \(on ? "off" : "on")." : says
                b.setAccessibilityLabel(says)
            }
        }
        let s = phase == .recording ? elapsed : phase == .ready ? "Ready" : phase == .starting ? "Starting…" : "Stopping…"
        if time.stringValue != s { time.stringValue = s }
        guard phase != shown else { return }
        shown = phase
        let ready = phase == .ready
        close.isHidden = !ready; dot.isHidden = ready
        let label = NSMutableAttributedString(string: ready ? "●  Record" : "■  Stop", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white])
        if !key.isEmpty { label.append(NSAttributedString(string: "  \(key)", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.white.withAlphaComponent(0.75)])) }
        button.attributedTitle = label
        button.layer?.backgroundColor = (ready ? NSColor.systemRed : NSColor(white: 0.35, alpha: 1)).cgColor
        button.toolTip = ready ? "Start recording" : "Stop recording"
    }
}
