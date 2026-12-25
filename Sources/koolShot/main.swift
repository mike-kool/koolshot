import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, ControlHost {
    private var statusItem: NSStatusItem!
    private let capture = CaptureController()
    private let recorder = Recorder()
    private let scroller = ScrollCapture()
    private let countdown = Countdown()
    private var editors: [EditorWindowController] = []
    private var settings: NSWindow?, welcome: NSWindow?, help: NSWindow?
    private var sizeWindow: NSWindow?
    private var addingTo: EditorWindowController?
    private var handles = 0

    // What an AI tool may do through the control channel: the same things as the menu, without the selection screen.
    var controlEditors: [EditorWindowController] { editors }
    var controlPhase: Recorder.Phase { recorder.phase }
    func controlShot(display: CGDirectDisplayID?, area: CGRect?, window: CGWindowID?) async throws -> EditorWindowController {
        open(try await capture.take(display: display, area: area, window: window), quietly: true)
    }
    func controlRecord(_ area: CGRect, on screen: NSScreen) throws {
        recorder.prepare(area, on: screen)
        guard recorder.phase == .ready else { throw ControlTools.Problem("The recording couldn't be set up.") }
        recorder.begin()
    }
    func controlStop() async throws -> EditorWindowController {
        let before = Set(editors.map(ObjectIdentifier.init))
        var waited = 0
        while recorder.phase == .starting, waited < 50 { try await Task.sleep(nanoseconds: 100_000_000); waited += 1 }
        if recorder.phase == .recording { recorder.stop() } else if recorder.phase == .ready { recorder.cancel(); throw ControlTools.Problem("The recording hadn't started, so there is nothing to open.") }
        for _ in 0..<600 {
            if let e = editors.first(where: { !before.contains(ObjectIdentifier($0)) && $0.model.clip != nil }) { return e }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw ControlTools.Problem("The recording stopped but didn't open. Open koolShot to see why.")
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        // The test copy must never run as if it were the app.
        if Bundle.main.bundleIdentifier?.hasSuffix(".flowtest") == true, !CommandLine.arguments.contains("--flowtest") { exit(0) }
        NSApp.mainMenu = makeMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = MenuIcon.image(); statusItem.button?.setAccessibilityLabel("koolShot")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        capture.onShot = { [weak self] shot in
            guard let self else { return }
            guard let e = addingTo else { open(shot); return }
            e.model.add(shot.image, scale: shot.scale, below: true)
            returnToEditor()
        }
        capture.onCancel = { [weak self] in self?.returnToEditor() }
        capture.onScroll = { [weak self] r, screen in
            guard let self else { return }
            scroller.doneKey = HotKeyCenter.shared.keys[.scroll]?.display ?? ""
            scroller.begin(r, on: screen)
        }
        scroller.onShot = { [weak self] in self?.capture.onShot($0) }
        scroller.onCancel = { [weak self] in self?.returnToEditor() }
        HotKeyCenter.shared.onPress = { [weak self] in self?.start($0) }
        capture.onRecord = { [weak self] r, screen in
            guard let self else { return }
            recorder.stopKey = HotKeyCenter.shared.keys[.record]?.display ?? ""
            recorder.prepare(r, on: screen)
        }
        recorder.onPhase = { [weak self] in self?.showStatus() }
        recorder.onDone = { [weak self] url, scale, camera, marks in self?.openVideo(url, scale: scale, owned: true, camera: camera, marks: marks) }
        Recorder.onNoCamera = { blocked in
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = blocked ? "koolShot isn't allowed to use the camera" : "No camera was found"
            a.informativeText = blocked ? "In System Settings, open Privacy & Security, then Camera, and turn on koolShot." : "Connect one, or record without it."
            if blocked { a.addButton(withTitle: "Open System Settings"); a.addButton(withTitle: "Not Now") }
            if a.runModal() == .alertFirstButtonReturn, blocked,
               let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") { NSWorkspace.shared.open(u) }
        }
        Recorder.onNoMicrophone = { blocked in
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = blocked ? "koolShot isn't allowed to use the microphone" : "No microphone was found"
            a.informativeText = blocked ? "In System Settings, open Privacy & Security, then Microphone, and turn on koolShot." : "Connect one, or record without it."
            if blocked { a.addButton(withTitle: "Open System Settings"); a.addButton(withTitle: "Not Now") }
            if a.runModal() == .alertFirstButtonReturn, blocked,
               let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(u) }
        }
        recorder.onFail = { error in
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert(error: error)
            a.messageText = "The recording didn't work"
            a.informativeText = error.localizedDescription
            a.runModal()
        }
        if let i = CommandLine.arguments.firstIndex(of: "--rectest"), CommandLine.arguments.count > i + 1 {
            RecordTest.run(recorder, URL(fileURLWithPath: CommandLine.arguments[i + 1])); return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--flowtest"), CommandLine.arguments.count > i + 1 {
            flowTest(URL(fileURLWithPath: CommandLine.arguments[i + 1]))
        } else {
            HotKeyCenter.shared.resume(); capture.warmUp(); recover()
            ControlServer.shared.tools.host = self; ControlServer.shared.apply()
            if Welcome.isDue { showWelcome(nil) }
            Updates.startChecking()
        }
    }

    private func start(_ a: CaptureAction) {
        // Once an area is chosen, the recording key does the same as the button.
        if a == .record, recorder.phase != .idle { recorder.press(); return }
        // While a scrolling capture is under way its key finishes it, and nothing else starts.
        if scroller.active { if a == .scroll { scroller.done() }; return }
        // Pressing a capture key during the countdown calls it off.
        if countdown.running { countdown.cancel(); return }
        // The wait is for screenshots: a recording has its own Record button to press when ready.
        let wait = a == .record || a == .scroll ? 0 : Countdown.delay
        countdown.start(wait) { [weak self] in self?.capture.start(a) }
    }
    private func showStatus() {
        let on = recorder.phase == .recording || recorder.phase == .stopping
        statusItem.button?.image = on ? NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "koolShot, recording") : MenuIcon.image()
        statusItem.button?.setAccessibilityLabel(on ? "koolShot, recording" : "koolShot")
    }
    /// Recordings left behind by a crash come back, rather than sitting on disk unseen.
    private func recover() {
        let left = (try? FileManager.default.contentsOfDirectory(at: Recorder.folder, includingPropertiesForKeys: nil)) ?? []
        // A microphone file left by a crash was never finished, so it can't be used.
        for u in left where u.pathExtension == "m4a" || u.lastPathComponent.hasSuffix(".camera-raw.mov") { try? FileManager.default.removeItem(at: u) }
        // A camera picture is only kept with the recording it belongs to.
        let kept = Set(left.filter { $0.pathExtension == "mp4" }.map { CameraRecorder.file(for: $0).lastPathComponent })
        for u in left where u.lastPathComponent.hasSuffix(".camera.mov") && !kept.contains(u.lastPathComponent) { try? FileManager.default.removeItem(at: u) }
        for u in left where u.pathExtension == "mp4" { openVideo(u, scale: NSScreen.main?.backingScaleFactor ?? 2, owned: true, quietly: true) }
    }
    private func openVideo(_ url: URL, scale: CGFloat?, owned: Bool, quietly: Bool = false, camera: CGRect? = nil, marks: [Annotation] = []) {
        Task {
            do {
                let (clip, first) = try await Clip.load(url, owned: owned, camera: owned ? CameraRecorder.file(for: url) : nil)
                let e = EditorWindowController(image: first, scale: scale ?? (first.width > 2000 ? 2 : 1), screen: NSScreen.main, clip: clip)
                e.model.startCamera(at: camera)
                // What was drawn while recording: listed in the layers panel, ready to change.
                e.model.addRecorded(marks)
                if e.model.state.marks.contains(where: { $0.tool != .camera }) { e.model.showsLayers = true }
                if owned, !quietly { e.model.startAtCurrentSize(); e.model.startLogo() }
                show(e, unsaved: owned)
            } catch {
                guard !quietly else { return }
                NSApp.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.messageText = owned ? "Nothing was recorded" : "This video can't be opened"
                a.informativeText = error.localizedDescription
                a.runModal()
            }
        }
    }

    /// Releases the mouse on a made-up frozen screen and reports how soon the editor is in front.
    /// Run in the background: open -g -n dist/koolShot.app --args --flowtest <file>
    private func flowTest(_ out: URL) {
        let screen = NSScreen.screens[0], slow = CommandLine.arguments.contains("--slow")
        var log = "front app before: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"), active: \(NSApp.isActive)\n"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            // The picture takes longer to arrive than the whole drag, as it can on a big screen.
            capture.fakeScreens = {
                if slow { try? await Task.sleep(for: .milliseconds(500)) }
                return [FrozenDisplay(id: screen.displayID, image: SelfTest.sample(), scale: 2, screen: screen)]
            }
            capture.selectArea()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (slow ? 0.52 : 0.9)) { [self] in
            guard let o = capture.overlays.first else { exit(1) }
            for (t, p) in [(NSEvent.EventType.leftMouseDown, CGPoint(x: 100, y: o.frame.height - 100)), (.leftMouseDragged, CGPoint(x: 500, y: o.frame.height - 400)), (.leftMouseUp, CGPoint(x: 500, y: o.frame.height - 400))] {
                o.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: o.windowNumber, context: nil,
                                               eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            log += "editor created on release: \(!editors.isEmpty)\n"
            for d in [0.05, 0.3, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + d) { [self] in
                    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
                    let normal = list.filter { $0[kCGWindowLayer as String] as? Int == 0 }
                    let place = normal.firstIndex { $0[kCGWindowNumber as String] as? Int == editors.first?.window?.windowNumber }
                    log += "+\(d)s windows in front: \(place.map(String.init) ?? "not on screen"), active: \(NSApp.isActive), key: \(editors.first?.window?.isKeyWindow ?? false)\n"
                    guard d == 1.0 else { return }
                    let first = editors.first?.model.renderer.image
                    if let last = LastArea.saved { capture.captureAgain(last) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + (slow ? 1.2 : 0.6)) { [self] in
                        let second = editors.last?.model.renderer.image
                        let same = editors.count == 2 && first?.dataProvider?.data != nil && first?.width == second?.width && first?.height == second?.height
                            && first.flatMap { NSBitmapImageRep(cgImage: $0).tiffRepresentation } == second.flatMap { NSBitmapImageRep(cgImage: $0).tiffRepresentation }
                        log += "same area again gives the same picture: \(same), in front: \(editors.last?.window?.isKeyWindow ?? false)\n"
                        try? log.write(to: out, atomically: true, encoding: .utf8); exit(0)
                    }
                }
            }
        }
    }

    func application(_ sender: NSApplication, open urls: [URL]) { urls.forEach(openFile) }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if scroller.active {
            _ = add(menu, "Finish Scrolling Capture", #selector(finishScroll(_:)))
            _ = add(menu, "Cancel Scrolling Capture", #selector(cancelScroll(_:)))
            menu.addItem(.separator())
        }
        if recorder.phase == .ready {
            _ = add(menu, "Start Recording", #selector(pressRecord(_:)))
            _ = add(menu, "Cancel Recording", #selector(cancelRecording(_:)))
            menu.addItem(.separator())
        } else if recorder.phase != .idle { _ = add(menu, "Stop Recording   \(recorder.elapsed)", #selector(pressRecord(_:))); menu.addItem(.separator()) }
        for a in CaptureAction.allCases where a != .record || recorder.phase == .idle {
            let i = add(menu, "\(a.title)   \(HotKeyCenter.shared.keys[a]?.display ?? "")", #selector(captureFromMenu(_:)))
            i.tag = Int(a.rawValue)
        }
        let sizes = NSMenu(), now = SavedSizes.shared.current
        func section(_ list: [OutputSize]) {
            for s in list {
                let i = add(sizes, s.title, #selector(pickSize(_:)))
                i.representedObject = s
                i.state = s == now ? .on : .off
            }
        }
        section([.full]); sizes.addItem(.separator()); section(OutputSize.common); sizes.addItem(.separator())
        section(SavedSizes.shared.list); _ = add(sizes, "Add My Own Size…", #selector(addSize(_:)))
        let sizeItem = NSMenuItem(title: "Size: \(now.title)", action: nil, keyEquivalent: "")
        sizeItem.submenu = sizes
        menu.addItem(sizeItem)
        let delays = NSMenu()
        for s in Countdown.choices {
            let i = add(delays, Countdown.title(s), #selector(pickDelay(_:)))
            i.tag = s; i.state = s == Countdown.delay ? .on : .off
        }
        let delayItem = NSMenuItem(title: "Delay: \(Countdown.title(Countdown.delay))", action: nil, keyEquivalent: "")
        delayItem.submenu = delays
        menu.addItem(delayItem)
        let kept = Recents.list
        if !kept.isEmpty {
            let recent = NSMenu()
            for e in kept {
                let i = add(recent, Recents.title(e), #selector(pickRecent(_:)))
                i.representedObject = e.url
                if let t = Recents.thumb(e) {
                    let k = min(64 / t.size.width, 40 / t.size.height, 1)
                    t.size = CGSize(width: t.size.width * k, height: t.size.height * k)
                    i.image = t
                }
            }
            recent.addItem(.separator())
            _ = add(recent, "Clear Recent Captures", #selector(clearRecent(_:)))
            let item = NSMenuItem(title: "Recent Captures", action: nil, keyEquivalent: "")
            item.submenu = recent
            menu.addItem(item)
        }
        menu.addItem(.separator())
        _ = add(menu, "Open…", #selector(openImage(_:)))
        _ = add(menu, "Show Saved Files", #selector(showFolder(_:)))
        menu.addItem(.separator())
        _ = add(menu, "koolShot Help", #selector(showHelp(_:)))
        _ = add(menu, "Show Tour", #selector(showWelcome(_:)))
        if Updates.available { _ = add(menu, "Check for Updates…", #selector(checkForUpdates(_:))) }
        // Telling someone about koolShot: the Mac's own share menu (Messages, Mail, AirDrop and the rest), or the link on the clipboard.
        let share = NSSharingServicePicker(items: Updates.shareItems).standardShareMenuItem
        share.title = "Share koolShot"
        share.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        menu.addItem(share)
        _ = add(menu, "Copy Link to koolShot", #selector(copyAppLink(_:)))
        if Updates.available { _ = add(menu, "Support koolShot…", #selector(showDonate(_:))) }
        _ = add(menu, "Settings…", #selector(showSettings(_:)))
        menu.addItem(withTitle: "Quit koolShot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        menu.addItem(i)
        return i
    }

    @objc private func pickSize(_ i: NSMenuItem) { if let s = i.representedObject as? OutputSize { SavedSizes.shared.current = s } }
    @objc private func addSize(_ s: Any?) {
        sizeWindow?.close()
        let w = NSWindow(contentViewController: NSHostingController(rootView: AddSize { [weak self] s in
            SavedSizes.shared.add(s); SavedSizes.shared.current = s; self?.sizeWindow?.close()
        }))
        w.title = "koolShot"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        sizeWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
    @objc private func pickRecent(_ i: NSMenuItem) { if let u = i.representedObject as? URL { openRecent(u) } }
    @objc private func clearRecent(_ s: Any?) { Recents.clear() }
    /// Opens a recent capture as it was left, as an unsaved screenshot again.
    func openRecent(_ u: URL) {
        if let e = editors.first(where: { $0.recent == u }) { bringForward(e); return }
        guard let p = try? Project.read(u), let picture = p.picture else { NSSound.beep(); return }
        let e = EditorWindowController(image: picture, scale: p.file.scale, screen: NSScreen.main)
        e.model.restore(p.state)
        e.recent = u
        show(e, unsaved: true)
    }
    /// Makes a copy of the recording with the narration as one more sound, and opens it in place of the one without, with everything as it was.
    private func addNarration(_ sound: URL, to old: EditorWindowController, dropped: Int) {
        guard let clip = old.model.clip else { return }
        Task {
            defer { try? FileManager.default.removeItem(at: sound) }
            do {
                let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent("koolShot/narration")
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let out = folder.appendingPathComponent(clip.url.deletingPathExtension().lastPathComponent + Narrator.suffix + ".mp4")
                try await Narrator.add(sound, to: clip.asset, as: out)
                var camera: URL?
                if let c = clip.camera?.url { let to = CameraRecorder.file(for: out); try? fm.removeItem(at: to); try fm.copyItem(at: c, to: to); camera = to }
                let (new, first) = try await Clip.load(out, owned: true, camera: camera)
                let e = EditorWindowController(image: first, scale: old.model.scale, screen: old.window?.screen ?? NSScreen.main, clip: new)
                var state = old.model.state
                state.sounds.append(SoundEdit())
                e.model.restore(state)
                e.model.showsLayers = old.model.showsLayers
                show(e, unsaved: true)
                e.model.status = dropped == 0 ? "Narration added as its own sound. Save Video when you're happy with it." : "Narration added. \(dropped) \(dropped == 1 ? "line" : "lines") didn't fit before the end."
                // The one without narration closes without asking: nothing in it is lost.
                old.model.exported(""); old.window?.close()
            } catch {
                old.model.status = "Couldn't add the narration"
                NSApp.activate(ignoringOtherApps: true)
                NSAlert(error: error).runModal()
            }
        }
    }
    /// Opens the website's donate section. It's only ever in the menu: koolShot never asks.
    @objc func copyAppLink(_ sender: Any?) { Updates.copyLink() }
    @objc func showDonate(_ sender: Any?) { NSWorkspace.shared.open(Updates.donate) }
    @objc private func pickDelay(_ i: NSMenuItem) { Countdown.delay = i.tag }
    @objc private func finishScroll(_ s: Any?) { scroller.done() }
    @objc private func cancelScroll(_ s: Any?) { scroller.cancel() }
    @objc private func pressRecord(_ s: Any?) { recorder.press() }
    @objc private func cancelRecording(_ s: Any?) { recorder.cancel() }
    @objc private func captureFromMenu(_ i: NSMenuItem) {
        guard let a = CaptureAction(rawValue: UInt32(i.tag)) else { return }
        // Let the menu fade out first, so it isn't in the picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.start(a) }
    }
    @objc private func openImage(_ s: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image, .movie, Project.type] + [UTType(filenameExtension: Project.oldExt)].compactMap { $0 }
        if p.runModal() == .OK, let u = p.url { openFile(u) }
    }
    private func openFile(_ u: URL) {
        if [Project.ext, Project.oldExt].contains(u.pathExtension.lowercased()) { openProject(u); return }
        if UTType(filenameExtension: u.pathExtension)?.conforms(to: .movie) == true { openVideo(u, scale: nil, owned: false); return }
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { NSSound.beep(); return }
        let dpi = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])?[kCGImagePropertyDPIWidth] as? Double ?? 72
        open(Shot(image: img, scale: dpi >= 143 ? 2 : 1, screen: NSScreen.main), copy: false)
    }
    /// Opens a project with everything as it was left, ready to change.
    private func openProject(_ u: URL) {
        let u = u.standardizedFileURL
        if let e = editors.first(where: { $0.project == u }) { bringForward(e); return }
        Task {
            do { show(try await EditorWindowController.open(project: u), unsaved: false) } catch {
                NSApp.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.messageText = "This project can't be opened"
                a.informativeText = error.localizedDescription
                a.runModal()
            }
        }
    }
    @objc private func showFolder(_ s: Any?) {
        let folder = Prefs.folder(video: false).url
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
    @objc func showSettings(_ s: Any?) {
        if settings == nil { settings = SettingsWindow.make() }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    /// Help: short answers to "how do I…", with a search box.
    @objc func showHelp(_ s: Any?) {
        if help == nil { help = Help.make(onTour: { [weak self] in self?.showWelcome(nil) }, onSettings: { [weak self] in self?.showSettings(nil) }) }
        NSApp.activate(ignoringOtherApps: true)
        help?.makeKeyAndOrderFront(nil)
    }
    /// The tour. It opens by itself only the first time koolShot runs.
    @objc func checkForUpdates(_ s: Any?) { Updates.check(quietly: false) }
    @objc func showWelcome(_ s: Any?) {
        welcome?.close()
        welcome = Welcome.make(onTry: { [weak self] in
            self?.welcome?.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.start(.area) }
        }, onSettings: { [weak self] in self?.showSettings(nil) })
        Welcome.markShown()
        NSApp.activate(ignoringOtherApps: true)
        welcome?.makeKeyAndOrderFront(nil)
    }

    private func addCapture(to e: EditorWindowController) {
        guard addingTo == nil else { return }
        addingTo = e
        e.window?.orderOut(nil) // out of the way of what's being captured
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.capture.start(.area) }
    }
    /// Puts an editor on top of everything, even if macOS is slow or unwilling to make koolShot the active app.
    private func bringForward(_ e: EditorWindowController) {
        guard let w = e.window else { return }
        w.collectionBehavior.insert(.moveToActiveSpace)
        w.level = .floating
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        func settle(_ tries: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak w] in
                guard let w, w.isVisible else { return }
                if NSApp.isActive { w.level = .normal; w.makeKeyAndOrderFront(nil); return }
                NSApp.activate(ignoringOtherApps: true)
                // Still refused: stay on top until the user clicks it.
                if tries > 0 { settle(tries - 1) }
            }
        }
        settle(10)
        Trace.place(w, "opened")
        for d in [0.1, 0.5, 1.5, 4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak w] in if let w { Trace.place(w, "after \(d) s") } }
        }
    }
    func applicationDidResignActive(_ note: Notification) { Trace.log("koolShot stopped being the active app") }
    func applicationDidBecomeActive(_ note: Notification) {
        Trace.log("koolShot became the active app")
        editors.forEach { $0.window?.level = .normal } }

    private func returnToEditor() {
        guard let e = addingTo else { return }
        addingTo = nil
        bringForward(e)
    }

    @discardableResult private func open(_ shot: Shot, copy: Bool = true, quietly: Bool = false) -> EditorWindowController {
        let e = EditorWindowController(image: shot.image, scale: shot.scale, screen: shot.screen)
        if copy { e.model.startAtCurrentSize(); e.model.startLogo() }
        show(e, unsaved: copy, quietly: quietly)
        // A new capture is kept among the recent ones, in case it's closed without saving.
        if copy { let state = e.model.state; Task { e.recent = await Recents.add(shot.image, scale: shot.scale, state: state) } }
        if copy, Prefs.copyOnCapture, !quietly { e.copyImage() }
        return e
    }
    private func show(_ e: EditorWindowController, unsaved: Bool, quietly: Bool = false) {
        handles += 1; e.handle = "c\(handles)"
        e.onClose = { [weak self] c in
            if let r = c.recent, c.model.clip == nil {
                let state = c.model.state, scale = c.model.scale, look = c.model.png.flatMap { NSBitmapImageRep(data: $0)?.cgImage }
                Task { await Recents.update(r, state: state, scale: scale, look: look) }
            }
            self?.editors.removeAll { $0 === c }
            if self?.editors.isEmpty == true { NSApp.setActivationPolicy(.accessory) }
        }
        e.onAddCapture = { [weak self] in self?.addCapture(to: $0) }
        e.onNarrated = { [weak self] e, sound, dropped in self?.addNarration(sound, to: e, dropped: dropped) }
        editors.append(e)
        NSApp.setActivationPolicy(.regular) // in the Dock and ⌘-Tab only while an editor is open
        // One an AI tool asked for opens behind whatever the person is doing, so it doesn't take over or get into the next capture.
        if quietly { e.window?.orderBack(nil) } else { bringForward(e) }
        if unsaved { e.model.markUnsaved() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        recorder.cancel()
        if recorder.phase != .idle { recorder.stop(); return .terminateCancel } // the recording opens instead of being lost
        guard editors.contains(where: { $0.model.dirty || $0.saving }) else { return .terminateNow }
        let a = NSAlert()
        a.messageText = "Quit without saving?"
        a.informativeText = "Some screenshots or recordings haven't been saved."
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Quit").hasDestructiveAction = true
        return a.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ note: Notification) { editors.forEach { $0.model.clip?.close() } }

    func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func sub(_ title: String, _ items: [(String, Selector, String, NSEvent.ModifierFlags)]) {
            let m = NSMenu(title: title)
            for (t, a, k, f) in items { m.addItem(withTitle: t, action: a, keyEquivalent: k).keyEquivalentModifierMask = f }
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            i.submenu = m
            main.addItem(i)
        }
        sub("koolShot", [("Show Tour", #selector(showWelcome(_:)), "", []), ("Check for Updates…", #selector(checkForUpdates(_:)), "", []), ("Settings…", #selector(showSettings(_:)), ",", .command), ("Hide koolShot", #selector(NSApplication.hide(_:)), "h", .command),
                         ("Quit koolShot", #selector(NSApplication.terminate(_:)), "q", .command)])
        sub("File", [("Open…", #selector(openImage(_:)), "o", .command), ("Save", #selector(EditorWindowController.saveImage(_:)), "s", .command),
                     ("Save As…", #selector(EditorWindowController.saveImageAs(_:)), "s", [.command, .shift]),
                     ("Save Project…", #selector(EditorWindowController.saveProject(_:)), "s", [.command, .option]),
                     ("Close", #selector(NSWindow.performClose(_:)), "w", .command)])
        sub("Edit", [("Undo", #selector(CanvasView.undo(_:)), "z", .command), ("Redo", #selector(CanvasView.redo(_:)), "z", [.command, .shift]),
                     ("Cut", #selector(NSText.cut(_:)), "x", .command), ("Copy", #selector(NSText.copy(_:)), "c", .command),
                     ("Paste", #selector(NSText.paste(_:)), "v", .command), ("Duplicate", #selector(CanvasView.duplicate(_:)), "d", .command),
                     ("Select All", #selector(NSText.selectAll(_:)), "a", .command)])
        sub("View", [("Zoom In", #selector(EditorWindowController.zoomIn(_:)), "=", .command), ("Zoom Out", #selector(EditorWindowController.zoomOut(_:)), "-", .command),
                     ("Actual Size", #selector(EditorWindowController.zoomActual(_:)), "0", .command), ("Fit in Window", #selector(EditorWindowController.zoomToFit(_:)), "9", .command)])
        sub("Help", [("koolShot Help", #selector(showHelp(_:)), "?", .command), ("Show Tour", #selector(showWelcome(_:)), "", [])])
        return main
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    // Asks the site for the newest version, as the app itself would: koolShot --updatetest
    if CommandLine.arguments.contains("--updatetest") {
        app.setActivationPolicy(.prohibited)
        Task {
            do { let l = try await Updates.fetch(); print("site has \(l.version), this is \(Updates.current), newer: \(Updates.isNewer(l.version, than: Updates.current)), sandboxed: \(Prefs.sandboxed)"); exit(0) }
            catch { print("check failed: \(error.localizedDescription), sandboxed: \(Prefs.sandboxed)"); exit(1) }
        }
        app.run()
    }
    if CommandLine.arguments.contains("--mictest") { app.setActivationPolicy(.prohibited); exit(MicTest.run()) }
    if CommandLine.arguments.contains("--sandboxtest") { app.setActivationPolicy(.prohibited); exit(SelfTest.sandbox()) }
    if let i = CommandLine.arguments.firstIndex(of: "--selftest"), CommandLine.arguments.count > i + 1 {
        app.setActivationPolicy(.prohibited)
        exit(SelfTest.run(output: URL(fileURLWithPath: CommandLine.arguments[i + 1])))
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
