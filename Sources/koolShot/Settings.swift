import AppKit
import ServiceManagement
import SwiftUI

/// Where files are saved. In the App Store's sandbox a chosen folder is only reachable through a bookmark, so that's what's kept.
@MainActor
final class SaveFolder {
    private let key: String
    private var open: URL?
    init(_ key: String) { self.key = key }

    var isChosen: Bool { Prefs.defaults.data(forKey: key) != nil }
    /// The chosen folder, or nil if there isn't one or it can't be reached, such as on a disk that's unplugged.
    var url: URL? {
        if let open, FileManager.default.fileExists(atPath: open.path) { return open }
        var stale = false
        guard let b = Prefs.defaults.data(forKey: key),
              let u = try? URL(resolvingBookmarkData: b, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
              u.startAccessingSecurityScopedResource() else { return nil }
        guard FileManager.default.fileExists(atPath: u.path) else { u.stopAccessingSecurityScopedResource(); return nil }
        if stale, let fresh = try? u.bookmarkData(options: .withSecurityScope) { Prefs.defaults.set(fresh, forKey: key) }
        open?.stopAccessingSecurityScopedResource()
        open = u
        return u
    }
    /// Nil goes back to the standard folder.
    func choose(_ u: URL?) throws {
        let b = try u?.bookmarkData(options: .withSecurityScope)
        open?.stopAccessingSecurityScopedResource(); open = nil
        if let b { Prefs.defaults.set(b, forKey: key) } else { Prefs.defaults.removeObject(forKey: key) }
    }
}

@MainActor
enum Prefs {
    /// Tests use their own.
    static var defaults = UserDefaults.standard
    static let screenshots = SaveFolder("saveFolderBookmark"), recordings = SaveFolder("recordingFolderBookmark")
    nonisolated static var standardFolder: URL { FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("koolShot") }
    /// Recordings go with the screenshots unless they have a folder of their own.
    static func folder(video: Bool) -> (url: URL, missing: Bool) {
        let own = video && recordings.isChosen ? recordings : screenshots
        return (own.url ?? standardFolder, own.isChosen && own.url == nil)
    }
    static var jpeg: Bool { defaults.string(forKey: "imageFormat") == "jpeg" }
    static var closeAfterSaving: Bool { defaults.bool(forKey: "closeAfterSaving") }
    static var closeAfterCopying: Bool { defaults.bool(forKey: "closeAfterCopying") }
    /// Whether a screenshot's area waits with handles before it's taken. Off to begin with: the editor opens the moment the mouse is let go.
    static var adjustArea: Bool { defaults.bool(forKey: "adjustArea") }
    static let copyOnCaptureDefault = false
    static var copyOnCapture: Bool { defaults.object(forKey: "copyOnCapture") as? Bool ?? copyOnCaptureDefault }
    /// Whether the drawing tools float beside a recording while it's made, and how long each drawing stays.
    /// Whether clicks and key presses are shown in a recording, and which keys.
    static var showClicks: Bool { defaults.bool(forKey: "recordClicks") }
    static var showKeys: Bool { !Store.edition && defaults.bool(forKey: "recordKeys") }
    static var keysShown: KeyText.Show { KeyText.Show(rawValue: defaults.integer(forKey: "recordKeysShown")) ?? .shortcuts }
    static var drawWhileRecording: Bool { defaults.object(forKey: "recordDraw") as? Bool ?? true }
    static var drawingStays: Double { let s = defaults.double(forKey: "recordDrawStay"); return s >= 1 ? min(s, 60) : 5 }
    static var showPointer: Bool { defaults.object(forKey: "recordPointer") as? Bool ?? true }
    static var framesPerSecond: Int { defaults.integer(forKey: "recordRate") == 60 ? 60 : 30 }
    /// Takes what the speakers play out of the microphone.
    static var cancelEcho: Bool { defaults.object(forKey: "recordCancelEcho") as? Bool ?? true }
    nonisolated static var sandboxed: Bool { ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil }
}

/// The settings window: a tab for each subject, as in other Mac apps. Changes take effect at once.
@MainActor
enum SettingsWindow {
    static let size = CGSize(width: 520, height: 400), tall: CGFloat = 780
    static let tabs: [(title: String, symbol: String, view: AnyView)] = [
        ("General", "gearshape", AnyView(GeneralSettings())), ("Screenshots", "camera.viewfinder", AnyView(ScreenshotSettings())),
        ("Recording", "record.circle", AnyView(RecordingSettings())), ("Camera", "video", AnyView(CameraSettings())), ("Toolbar", "paintpalette", AnyView(ToolbarSettings())), ("Logos", "seal", AnyView(LogoSettings())), ("Sizes", "aspectratio", AnyView(SizeSettings())),
        ("Hotkeys", "keyboard", AnyView(HotKeySettings()))]
        + (NarrationFeature.included ? [("AI Narration", "waveform.badge.exclamationmark", AnyView(NarrationSettings()))] : [])
    static func height(_ tab: Int) -> CGFloat { tabs[tab].title == "Recording" ? tall : tabs[tab].title == "Camera" ? 440 : tabs[tab].title == "General" ? 620 : tabs[tab].title == "Screenshots" ? 600 : tabs[tab].title == "AI Narration" ? 640 : tabs[tab].title == "Logos" ? 520 : tabs[tab].title == "Toolbar" ? 700 : size.height }
    static func page(_ v: AnyView, _ height: CGFloat) -> some View { v.formStyle(.grouped).frame(width: size.width, height: height) }

    /// Makes the window fit whichever tab is open.
    private final class Tabs: NSTabViewController {
        override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
            super.tabView(tabView, didSelect: item)
            guard let w = view.window, let item else { return }
            let i = tabView.indexOfTabViewItem(item)
            guard SettingsWindow.tabs.indices.contains(i) else { return }
            var f = w.frameRect(forContentRect: CGRect(origin: .zero, size: CGSize(width: SettingsWindow.size.width, height: SettingsWindow.height(i))))
            f.origin = CGPoint(x: w.frame.minX, y: w.frame.maxY - f.height) // the top stays put
            w.setFrame(f, display: true)
        }
    }


    static func make() -> NSWindow {
        let c = Tabs()
        c.tabStyle = .toolbar
        for (n, t) in tabs.enumerated() {
            let h = NSHostingController(rootView: page(t.view, height(n)))
            h.title = t.title
            let i = NSTabViewItem(viewController: h)
            i.label = t.title
            i.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title)
            c.addTabViewItem(i)
        }
        let w = NSWindow(contentViewController: c)
        w.styleMask = [.titled, .closable]
        w.toolbarStyle = .preference
        w.isReleasedWhenClosed = false
        w.setContentSize(CGSize(width: size.width, height: height(0)))
        w.center()
        return w
    }
}

private struct GeneralSettings: View {
    @AppStorage("copyOnCapture", store: Prefs.defaults) private var copyOnCapture = Prefs.copyOnCaptureDefault
    @AppStorage("closeAfterSaving", store: Prefs.defaults) private var closeAfterSaving = false
    @AppStorage("closeAfterCopying", store: Prefs.defaults) private var closeAfterCopying = false
    @AppStorage("adjustArea", store: Prefs.defaults) private var adjustArea = false
    @AppStorage("checkForUpdates", store: Prefs.defaults) private var checkForUpdates = true
    @AppStorage("crashAsk", store: Prefs.defaults) private var crashAsk = true
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open koolShot when I log in", isOn: $atLogin).onChange(of: atLogin) { _, on in
                    guard on != (SMAppService.mainApp.status == .enabled) else { return }
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginError = nil }
                    catch { loginError = error.localizedDescription; atLogin = SMAppService.mainApp.status == .enabled }
                }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            }
            Section {
                Toggle("Let me resize or move the area before it's captured", isOn: $adjustArea)
            } header: { Text("After dragging over an area") } footer: {
                Text(adjustArea ? "The area waits with handles. Press Return, double-click it, or click Capture." : "The screenshot is taken the moment you let go of the mouse.").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            PointerSettings()
            DimSettings()
            Section("After taking a screenshot") { Toggle("Copy it to the clipboard right away", isOn: $copyOnCapture) }
            Section("After saving") { Toggle("Close the editor", isOn: $closeAfterSaving) }
            Section("After copying a screenshot") { Toggle("Close the editor", isOn: $closeAfterCopying) }
            if Updates.available {
                Section {
                    Toggle("Check for a newer koolShot once a day", isOn: $checkForUpdates)
                } header: { Text("Updates") } footer: {
                    Text("koolShot asks koolshot.pages.dev for the newest version number. Nothing about you or your Mac is sent, and nothing is downloaded until you choose to.").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Section("If koolShot quits unexpectedly") { Toggle("Ask to send a crash report", isOn: $crashAsk) }
        }
    }
}

/// Shows where files go, with buttons to change it.
private struct FolderRow: View {
    let title: String, folder: SaveFolder, video: Bool, standard: String
    @State private var error: String?
    @State private var changes = 0

    var body: some View {
        let now = Prefs.folder(video: video), _ = changes
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent(title) {
                HStack(spacing: 5) {
                    Image(nsImage: NSWorkspace.shared.icon(for: .folder)).resizable().frame(width: 16, height: 16)
                    Text(folder.isChosen || !video ? now.url.lastPathComponent : standard).lineLimit(1).truncationMode(.middle)
                }.help(now.url.resolvingSymlinksInPath().path)
            }
            HStack {
                Spacer()
                if folder.isChosen { Button(video ? "Use Screenshots Folder" : "Use Pictures") { set(nil) } }
                Button("Show in Finder") {
                    try? FileManager.default.createDirectory(at: now.url, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(now.url)
                }
                Button("Choose…") { choose() }
            }
            if folder.isChosen, folder.url == nil {
                Text("Your folder can't be reached, so files go to Pictures › koolShot for now.").font(.caption).foregroundStyle(.red)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }
    private func choose() {
        let p = NSOpenPanel()
        p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        p.prompt = "Choose"
        p.directoryURL = Prefs.folder(video: video).url
        if p.runModal() == .OK, let u = p.url { set(u) }
    }
    private func set(_ u: URL?) {
        do { try folder.choose(u); error = nil } catch { self.error = "That folder can't be used: \(error.localizedDescription)" }
        changes += 1
    }
}

private struct ScreenshotSettings: View {
    @AppStorage("imageFormat", store: Prefs.defaults) private var format = "png"
    @AppStorage("recentCount", store: Prefs.defaults) private var recent = 10
    @AppStorage("captureDelay", store: Prefs.defaults) private var delay = 0
    var body: some View {
        Form {
            Section("Where to save") { FolderRow(title: "Screenshots folder", folder: Prefs.screenshots, video: false, standard: "koolShot") }
            Section {
                Picker("File type", selection: $format) { Text("PNG").tag("png"); Text("JPEG").tag("jpeg") }
            } footer: {
                Text("PNG keeps text perfectly sharp. JPEG is often smaller for photos.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("Wait before capturing", selection: $delay) { ForEach(Countdown.choices, id: \.self) { Text(Countdown.title($0)).tag($0) } }
            } footer: {
                Text("Time to open a menu or point at something first. A number counts down in the corner; click it, or press the hotkey again, to cancel.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("Keep the last", selection: $recent) { ForEach(Recents.choices, id: \.self) { Text($0 == 0 ? "None" : "\($0)").tag($0) } }
                    .onChange(of: recent) { _ in Recents.trim() }
                Button("Clear Recent Captures") { Recents.clear() }
            } header: { Text("Recent captures") } footer: {
                Text("A screenshot you close without saving can be opened again from the koolShot menu, with its markup. They stay on this Mac.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct RecordingSettings: View {
    @AppStorage("recordMicrophone", store: Recorder.defaults) private var microphone = false
    @AppStorage("recordComputerAudio", store: Recorder.defaults) private var computer = false
    @AppStorage("recordPointer", store: Prefs.defaults) private var pointer = true
    @AppStorage("recordDraw", store: Prefs.defaults) private var draws = true
    @AppStorage("recordClicks", store: Prefs.defaults) private var clicks = false
    @AppStorage("recordKeys", store: Prefs.defaults) private var keys = false
    @AppStorage("recordKeysShown", store: Prefs.defaults) private var keysShown = 0
    @AppStorage("recordDrawStay", store: Prefs.defaults) private var stays = 5.0
    @AppStorage("recordRate", store: Prefs.defaults) private var rate = 30
    @AppStorage("recordCancelEcho", store: Prefs.defaults) private var cancelEcho = true
    @AppStorage("videoOptimize", store: Prefs.defaults) private var level = Optimize.best
    @AppStorage("videoLimit", store: Prefs.defaults) private var megabytes = 25
    @AppStorage("videoAsk", store: Prefs.defaults) private var asks = true
    @AppStorage("videoFormat", store: Prefs.defaults) private var format = VideoFormat.mp4

    var body: some View {
        Form {
            Section("Where to save") { FolderRow(title: "Recordings folder", folder: Prefs.recordings, video: true, standard: "Same as screenshots") }
            Section {
                Picker("Format", selection: $format) { ForEach(VideoFormat.allCases) { Text($0.title).tag($0) } }
                Picker("Optimize for", selection: $level) { ForEach(Optimize.allCases) { Text($0.title).tag($0) } }
                if level == .limit {
                    TextField("Size limit in MB", value: Binding(get: { megabytes }, set: { megabytes = min(max($0, Optimize.limits.lowerBound), Optimize.limits.upperBound) }), format: .number)
                }
                Toggle("Ask me each time I save", isOn: $asks)
            } header: { Text("Saving") } footer: { Text("\(format.about) \(level.about(format))").font(.caption).foregroundStyle(.secondary) }
            Section {
                // Turning it on can need permission, so the switch only moves once that's settled.
                Toggle("Record my microphone", isOn: Binding(get: { microphone }, set: { $0 ? Recorder.turnOnMicrophone() : (microphone = false) }))
                Toggle("Record the computer's audio", isOn: $computer)
                Toggle("Keep speaker sound out of my microphone", isOn: $cancelEcho)
            } header: { Text("Sound") } footer: {
                Text("So your voice and the computer's audio stay separate, even without headphones.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show the drawing tools", isOn: $draws)
                Picker("Each drawing stays for", selection: $stays) { Text("3 seconds").tag(3.0); Text("5 seconds").tag(5.0); Text("8 seconds").tag(8.0); Text("15 seconds").tag(15.0) }.disabled(!draws)
            } header: { Text("Drawing while recording") } footer: {
                Text("Arrows, boxes and the rest that you draw as you record aren't part of the picture. They open in the editor as marks you can move, restyle, retime or delete.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show a ring where I click", isOn: $clicks)
                #if !STORE
                // macOS has to allow it first, and asks the first time.
                Toggle("Show the keys I press", isOn: Binding(get: { keys }, set: { on in keys = on; if on, !TapOverlay.mayWatchKeys { CGRequestListenEventAccess() } }))
                Picker("Which keys", selection: $keysShown) { Text("Shortcuts only").tag(0); Text("Everything I type").tag(1) }.disabled(!keys)
                #endif
            } header: { Text(Store.edition ? "Clicks" : "Clicks and keys") } footer: {
                Text(Store.edition ? "Rings are drawn into the recording itself." : keys && !TapOverlay.mayWatchKeys
                     ? "Keys can't be shown yet. Allow koolShot under System Settings › Privacy & Security › Input Monitoring, then open koolShot again."
                     : "These are drawn into the recording itself. Keys are only watched while you record, and never while a password is being typed.")
                    .font(.caption).foregroundStyle(keys && !TapOverlay.mayWatchKeys ? Color.red : Color.secondary)
            }
            Section("Picture") {
                Toggle("Show the pointer", isOn: $pointer)
                Picker("Motion", selection: $rate) { Text("Standard (30 frames a second)").tag(30); Text("Smoother (60), larger files").tag(60) }
            }
        }
    }
}

private struct CameraSettings: View {
    @AppStorage("recordCamera", store: Recorder.defaults) private var camera = false
    @AppStorage("cameraDevice", store: Prefs.defaults) private var cameraDevice = ""
    @AppStorage("cameraShape", store: Prefs.defaults) private var cameraShape = 0
    @AppStorage("cameraSize", store: Prefs.defaults) private var cameraSize = 1
    @AppStorage("cameraCorner", store: Prefs.defaults) private var cameraCorner = 0
    @AppStorage("cameraMirror", store: Prefs.defaults) private var cameraMirror = true

    var body: some View {
        Form {
            Section {
                Toggle("Record me with the camera", isOn: Binding(get: { camera }, set: { $0 ? Recorder.turnOnCamera() : (camera = false) }))
                Picker("Camera", selection: $cameraDevice) {
                    Text("The Mac's own").tag("")
                    ForEach(CameraRecorder.devices(), id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                }
                Picker("Shape", selection: $cameraShape) { ForEach(CameraShape.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
                Picker("Size", selection: $cameraSize) { Text("Small").tag(0); Text("Medium").tag(1); Text("Large").tag(2) }
                Picker("Starts in the", selection: $cameraCorner) { Text("Bottom right").tag(0); Text("Bottom left").tag(1); Text("Top right").tag(2); Text("Top left").tag(3) }
                Toggle("Show me as in a mirror", isOn: $cameraMirror)
            } header: { Text("Camera") } footer: {
                Text("You appear in a small picture over the recording. It's kept separately, so afterwards you can move it, resize it, change its shape or take it out.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SizeSettings: View {
    @ObservedObject private var saved = SavedSizes.shared
    @State private var adding = false

    var body: some View {
        Form {
            Section {
                Picker("Size for new captures", selection: $saved.current) {
                    Text(OutputSize.full.title).tag(OutputSize.full)
                    Section("Common Sizes") { ForEach(OutputSize.common, id: \.self) { Text($0.title).tag($0) } }
                    if !saved.list.isEmpty { Section("My Sizes") { ForEach(saved.list, id: \.self) { Text($0.title).tag($0) } } }
                }
            } footer: { Text("Used for screenshots and recordings until you change it.").font(.caption).foregroundStyle(.secondary) }
            Section("My sizes") {
                if saved.list.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                ForEach(saved.list, id: \.self) { s in
                    LabeledContent(s.title) {
                        Button { saved.remove(s) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Remove").accessibilityLabel("Remove \(s.title)")
                    }
                }
                Button("Add My Own Size…") { adding = true }
                    .popover(isPresented: $adding, arrowEdge: .bottom) { AddSize { s in saved.add(s); adding = false } }
            }
        }
    }
}

private struct HotKeySettings: View {
    @ObservedObject private var center = HotKeyCenter.shared
    var body: some View {
        Form {
            Section {
                ForEach(CaptureAction.allCases, id: \.self) { HotKeyRow(action: $0) }
            } footer: { Text("Click a hotkey, then press the new keys. Include ⌃, ⌥ or ⌘. Esc cancels.").font(.caption).foregroundStyle(.secondary) }
            Section { HStack { Spacer(); Button("Restore Defaults") { center.restore() }.disabled(center.isStandard) } }
        }
    }
}

private struct HotKeyRow: View {
    let action: CaptureAction
    @ObservedObject private var center = HotKeyCenter.shared
    @State private var monitor: Any?

    var body: some View {
        LabeledContent(action.title) {
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 6) {
                    Button(monitor == nil ? center.keys[action]?.display ?? "None" : "Press keys…") { monitor == nil ? start() : stop() }
                        .frame(minWidth: 90, alignment: .trailing)
                    Button { center.set(nil, for: action) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(center.keys[action] == nil)
                        .help("Use no hotkey").accessibilityLabel("Remove the hotkey for \(action.title)")
                }
                if center.failed.contains(action) {
                    Text("Already in use. Choose another.").font(.caption).foregroundStyle(.red)
                }
            }
        }
        .onDisappear { if monitor != nil { stop() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in if monitor != nil { stop() } }
    }
    private func start() {
        center.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop() } else if let k = HotKey(event: e) { center.set(k, for: action); stop() } else { NSSound.beep() }
            return nil
        }
    }
    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        center.resume()
    }
}
