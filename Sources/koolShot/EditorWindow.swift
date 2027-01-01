import AppKit
import Combine
import SwiftUI

private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let doc = documentView else { return r }
        if r.width > doc.frame.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if r.height > doc.frame.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}

/// Scroll bars stay in sight whenever you zoom in past its part of the window, whatever the Mac's own setting is.
private final class PictureScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style { get { .legacy } set { super.scrollerStyle = .legacy } }
}

private struct ReadoutView: View {
    @ObservedObject var readout: Readout
    let model: EditorModel
    let page: CGSize
    let chosen: OutputSize
    var shown: Set<ToolbarItem> = [.colorReadout, .size, .zoom]

    var body: some View {
        HStack(spacing: 12) {
            if shown.contains(.colorReadout) { HStack(spacing: 6) {
                Circle().fill(readout.color.map(Color.init(nsColor:)) ?? .clear)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.3))).frame(width: 14, height: 14)
                stat(readout.color?.hex ?? "–", "Tab to copy", 62)
            } }
            if shown.contains(.size) { SizeMenu(model: model, page: page, chosen: chosen) }
            if shown.contains(.zoom) {
                Menu { ZoomItems(model: model) } label: { Text("\(Int((readout.zoom * 100).rounded()))%").monospacedDigit() }
                    .menuStyle(.borderlessButton).fixedSize().frame(width: 62, alignment: .trailing).help("Zoom")
            }
        }
    }
    private func stat(_ value: String, _ name: String, _ width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 11, weight: .medium).monospacedDigit())
            Text(name).font(.system(size: 9)).foregroundStyle(.secondary)
        }.frame(width: width, alignment: .leading)
    }
}

private struct ZoomItems: View {
    let model: EditorModel
    var body: some View {
        Button("Fit in Window") { model.onZoom(nil) }
        ForEach([50, 100, 200, 400], id: \.self) { z in Button("\(z)%") { model.onZoom(CGFloat(z) / 100) } }
    }
}
private struct BackdropItems: View {
    let model: EditorModel
    var body: some View {
        Button("None") { model.pick(backdrop: -1) }
        ForEach(Renderer.backdrops.indices, id: \.self) { i in Button(Renderer.backdrops[i].name) { model.pick(backdrop: i) } }
    }
}

/// Drag this into Finder, Mail or a chat to drop the marked-up picture there.
private struct DragOut: NSViewRepresentable {
    let model: EditorModel
    func makeNSView(context: Context) -> DragOutView { DragOutView(model: model) }
    func updateNSView(_ v: DragOutView, context: Context) {}
}
final class DragOutView: NSView, NSDraggingSource {
    let model: EditorModel
    init(model: EditorModel) {
        self.model = model
        super.init(frame: CGRect(x: 0, y: 0, width: 30, height: 28))
        let icon = NSImageView(image: NSImage(systemSymbolName: "square.and.arrow.up.on.square", accessibilityDescription: "Drag picture out")!)
        icon.frame = bounds; icon.autoresizingMask = [.width, .height]
        icon.unregisterDraggedTypes()
        addSubview(icon)
        toolTip = "Drag this to drop the picture into another app"
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        guard let picture = model.picture, let png = picture.png(scale: model.scale) else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("koolShot")
        let url = folder.appendingPathComponent(EditorWindowController.fileName() + ".png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: url)
        } catch { model.status = "Couldn't drag the picture"; return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let k = 120 / CGFloat(max(picture.width, picture.height))
        let size = CGSize(width: CGFloat(picture.width) * k, height: CGFloat(picture.height) * k), p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height),
                              contents: NSImage(cgImage: picture, size: size))
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
}

/// A picture that floats above other windows. Double-click or press Esc to close it.
final class PinPanel: NSPanel {
    private static var open: [PinPanel] = []
    init(image: CGImage, scale: CGFloat, near: NSRect) {
        let size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let k = min(1, 700 / size.width, 500 / size.height)
        super.init(contentRect: CGRect(x: near.midX - size.width * k / 2, y: near.midY - size.height * k / 2, width: size.width * k, height: size.height * k),
                   styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentAspectRatio = size
        let v = PinView(frame: CGRect(origin: .zero, size: frame.size))
        v.image = NSImage(cgImage: image, size: size)
        v.imageScaling = .scaleProportionallyUpOrDown
        v.toolTip = "Double-click to close"
        contentView = v
        Self.open.append(self)
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { close() }
    override func close() { super.close(); Self.open.removeAll { $0 === self } }
}
private final class PinView: NSImageView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { window?.close() } else { window?.performDrag(with: event) } }
}

struct EditorToolbar: View {
    static let height: CGFloat = 84
    let model: EditorModel
    var body: some View { GeometryReader { g in ToolbarRows(model: model, width: g.size.width) } }
}

/// The two rows of the toolbar, for a window this wide. What doesn't fit is in a menu at the end of its row.
struct ToolbarRows: View {
    @ObservedObject var model: EditorModel
    let width: CGFloat
    @ObservedObject private var prefs = ToolbarPrefs.shared
    @State private var addingSize = false
    private var theme: ToolbarTheme { prefs.theme }

    var body: some View {
        let plan = ToolbarPlan(model: model, prefs: prefs, width: width)
        let page = model.outer.integral.size
        return VStack(spacing: 0) {
            topRow(plan, page)
            Divider()
            lowRow(plan)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .frame(height: EditorToolbar.height)
        .foregroundStyle(theme.ink)
        .background(theme.backdrop)
        .overlay(alignment: .bottom) { if theme.glow { LinearGradient(colors: theme.on, startPoint: .leading, endPoint: .trailing).frame(height: 1.5).opacity(0.8) } }
        .environment(\.colorScheme, theme.dark.map { $0 ? .dark : .light } ?? scheme)
    }
    private func topRow(_ plan: ToolbarPlan, _ page: CGSize) -> some View {
        let top = plan.top
        return HStack(spacing: 2) {
            // Pictures have a big Copy button beside Save, in the bar at the bottom.
            if top.contains(.copyFrame) { Button { model.onCopy() } label: { icon("doc.on.doc") }.help("Copy this frame with markup (⌘C)").accessibilityLabel("Copy this frame") }
            if top.contains(.pin) { Button { model.onPin() } label: { icon("pin") }.help("Pin on top of other windows").accessibilityLabel("Pin") }
            if top.contains(.dragOut) { DragOut(model: model).frame(width: 30, height: 28) }
            if top.contains(.pin) { gap }
            ForEach(plan.tools, id: \.self) { t in
                Button { model.tool = t } label: { icon(t.symbol, on: model.tool == t) }
                    .help("\(t.title) (\(t.key.uppercased()))").accessibilityLabel(t.title)
            }
            if top.contains(.paste) { gap }
            if top.contains(.addCapture) { Button { model.onAddCapture() } label: { icon("plus.viewfinder") }.help("Add another capture below this one").accessibilityLabel("Add capture") }
            if top.contains(.paste) { Button { model.onPasteImage() } label: { icon("photo.badge.plus") }.help("Paste a picture (⌘V)").accessibilityLabel("Paste picture") }
            if top.contains(.logo) { LogoMenu(model: model) }
            if top.contains(.backdrop) {
                Menu { BackdropItems(model: model) } label: { Image(systemName: "photo.artframe") }
                    .menuStyle(.borderlessButton).frame(width: 40).help("Backdrop").accessibilityLabel("Backdrop")
            }
            if top.contains(.readText) { Button { model.onReadText() } label: { icon("text.viewfinder") }.help("Copy the text in this picture").accessibilityLabel("Copy text from picture") }
            if top.contains(.redact) { Button { model.onRedact() } label: { icon("eye.slash") }.help("Find and blur email addresses, keys, passwords and long numbers").accessibilityLabel("Blur private text") }
            Spacer(minLength: 8)
            ReadoutView(readout: model.readout, model: model,
                        page: page, chosen: model.state.size, shown: top)
            if plan.topSpills { moreTools(plan, page) }
        }.frame(height: 44)
    }
    private func lowRow(_ plan: ToolbarPlan) -> some View {
        let low = plan.low
        return HStack(spacing: 10) {
            if low.contains(.colors) { colorsGroup; Divider().frame(height: 20) }
            if low.contains(.sizes) { sizesGroup; Divider().frame(height: 20) }
            if low.contains(.looks) { looksGroup; Divider().frame(height: 20) }
            if low.contains(.fills) { fillsGroup; Divider().frame(height: 20) }
            if low.contains(.camera) { cameraGroup; Divider().frame(height: 20) }
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!model.canUndo).help("Undo (⌘Z)")
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(!model.canRedo).help("Redo (⇧⌘Z)")
            Spacer(minLength: 8)
            // A picture's messages are in the bar at the bottom.
            Text(model.clip == nil ? "" : model.status).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            // A video has its own, bigger Save button by the timeline.
            if low.contains(.project) { Button { model.onSaveProject() } label: { icon("square.and.arrow.down.on.square") }
                .help("Save as a project, to keep editing later (⌥⌘S)").accessibilityLabel("Save project") }
            if low.contains(.narrate) {
                Button { model.onNarrate() } label: { icon("waveform.badge.mic") }.help("Narrate this recording with AI").accessibilityLabel("Narrate")
            }
            if low.contains(.help) { Button { (NSApp.delegate as? AppDelegate)?.showHelp(nil) } label: { icon("questionmark.circle") }.help("koolShot Help").accessibilityLabel("Help") }
            if low.contains(.layers) { Button { model.showsLayers.toggle() } label: { icon("square.3.layers.3d", on: model.showsLayers) }
                .help(model.showsLayers ? "Hide the layers list" : "Show the layers list: every mark, to reorder, hide or lock").accessibilityLabel("Layers") }
            if low.contains(.settings) { Button { NSApp.sendAction(#selector(AppDelegate.showSettings(_:)), to: nil, from: nil) } label: { icon("gearshape") }.help("Settings (⌘,)").accessibilityLabel("Settings") }
            if low.contains(.share) {
                Button { model.onShare() } label: { icon("square.and.arrow.up") }
                    .help("Save this video and share it with Messages, Mail, AirDrop and more").accessibilityLabel("Share")
            }
            if plan.lowSpills { moreOptions(plan) }
        }.frame(height: 39)
    }
    private var colorsGroup: some View {
        HStack(spacing: 5) {
            ForEach(EditorModel.palette.indices, id: \.self) { i in
                Button { model.pick(color: i) } label: {
                    Circle().fill(Color(nsColor: EditorModel.palette[i]))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                        .frame(width: 16, height: 16).padding(3)
                        .overlay(Circle().strokeBorder(model.colorIndex == i ? Color.accentColor : .clear, lineWidth: 2))
                        .contentShape(Rectangle())
                }
                .help("Color \(i + 1) (\(i + 1))").accessibilityLabel("Color \(i + 1)")
            }
        }
    }
    private var sizesGroup: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { l in
                Button { model.pick(level: l) } label: {
                    Circle().fill(Color.primary).frame(width: [5, 9, 13][l], height: [5, 9, 13][l]).frame(width: 26, height: 26)
                        .background(model.level == l ? Color.primary.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .help(["Small", "Medium", "Large"][l] + " ([ and ])").accessibilityLabel(["Small", "Medium", "Large"][l])
            }
        }
    }
    private var looksGroup: some View {
        HStack(spacing: 2) {
            ForEach(TextLook.allCases, id: \.self) { l in
                Button { model.pick(look: l) } label: {
                    Image(systemName: l.symbol).frame(width: 26, height: 26)
                        .background(model.look == l ? Color.primary.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.help("Text: \(l.title)").accessibilityLabel("Text: \(l.title)")
            }
        }
    }
    private var fillsGroup: some View {
        HStack(spacing: 2) {
            ForEach(Fill.allCases, id: \.self) { f in
                Button { model.pick(fill: f) } label: {
                    Image(systemName: f.symbol).frame(width: 26, height: 26)
                        .background(model.fill == f ? Color.primary.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.help("Shapes: \(f.title)").accessibilityLabel(f.title)
            }
        }
    }
    private var cameraGroup: some View {
        HStack(spacing: 2) {
            let on = model.cameraMark != nil
            Button { model.toggleCamera() } label: {
                Image(systemName: on ? "video.fill" : "video.slash").frame(width: 26, height: 26).contentShape(Rectangle())
            }.help(on ? "Take the camera picture out of the video" : "Put the camera picture back").accessibilityLabel(on ? "Remove camera" : "Show camera")
            ForEach(CameraShape.allCases, id: \.self) { s in
                Button { model.pick(camera: s) } label: {
                    Image(systemName: s.symbol).frame(width: 26, height: 26)
                        .background(model.cameraMark?.cameraShape == s ? Color.primary.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.disabled(!on).help("Camera: \(s.title)").accessibilityLabel("Camera: \(s.title)")
            }
        }
    }
    @Environment(\.colorScheme) private var scheme
    private var gap: some View { Divider().frame(height: 22).padding(.horizontal, 6) }
    /// The end of the top row: the tools and buttons there's no room for. It shows the chosen tool when that's one of them.
    private func moreTools(_ plan: ToolbarPlan, _ page: CGSize) -> some View {
        let out = plan.topOut, chosen = plan.toolsOut.first { $0 == model.tool }
        return Menu {
            ForEach(plan.toolsOut, id: \.self) { t in
                Toggle(isOn: Binding(get: { model.tool == t }, set: { _ in model.tool = t })) { Label("\(t.title) (\(t.key.uppercased()))", systemImage: t.symbol) }
            }
            if !plan.toolsOut.isEmpty { Divider() }
            if out.contains(.copyFrame) { Button { model.onCopy() } label: { Label("Copy This Frame", systemImage: "doc.on.doc") } }
            if out.contains(.pin) { Button { model.onPin() } label: { Label("Pin on Top", systemImage: "pin") } }
            if out.contains(.addCapture) { Button { model.onAddCapture() } label: { Label("Add Another Capture", systemImage: "plus.viewfinder") } }
            if out.contains(.paste) { Button { model.onPasteImage() } label: { Label("Paste a Picture", systemImage: "photo.badge.plus") } }
            if out.contains(.logo) { Menu { LogoItems(model: model) } label: { Label("Logo", systemImage: "seal") } }
            if out.contains(.backdrop) { Menu { BackdropItems(model: model) } label: { Label("Backdrop", systemImage: "photo.artframe") } }
            if out.contains(.readText) { Button { model.onReadText() } label: { Label("Copy the Text in This Picture", systemImage: "text.viewfinder") } }
            if out.contains(.redact) { Button { model.onRedact() } label: { Label("Blur Private Text", systemImage: "eye.slash") } }
            if out.contains(.size) { Menu { SizeItems(model: model, page: page, chosen: model.state.size, adding: $addingSize) } label: { Label("Size", systemImage: "arrow.up.left.and.arrow.down.right") } }
            if out.contains(.zoom) { Menu { ZoomItems(model: model) } label: { Label("Zoom", systemImage: "magnifyingglass") } }
        } label: { icon(chosen?.symbol ?? "chevron.right.2", on: chosen != nil) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("More tools").accessibilityLabel(chosen.map { "More tools, \($0.title) chosen" } ?? "More tools")
            .popover(isPresented: $addingSize, arrowEdge: .bottom) {
                AddSize(page: page) { s in SavedSizes.shared.add(s); model.pick(size: s); addingSize = false }
            }
    }
    /// The end of the second row: colors, sizes and buttons there's no room for.
    private func moreOptions(_ plan: ToolbarPlan) -> some View {
        let out = plan.lowOut
        func pick(_ title: String, _ symbol: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
            Toggle(isOn: Binding(get: { on }, set: { _ in act() })) { Label(title, systemImage: symbol) }
        }
        return Menu {
            if out.contains(.colors) { Menu("Color") { ForEach(EditorModel.palette.indices, id: \.self) { i in
                Toggle(isOn: Binding(get: { model.colorIndex == i }, set: { _ in model.pick(color: i) })) { Label { Text("Color \(i + 1)") } icon: { Image(nsImage: Self.dot(EditorModel.palette[i])) } }
            } } }
            if out.contains(.sizes) { Menu("Thickness") { ForEach(0..<3, id: \.self) { l in Toggle(["Small", "Medium", "Large"][l], isOn: Binding(get: { model.level == l }, set: { _ in model.pick(level: l) })) } } }
            if out.contains(.looks) { Menu("Text Style") { ForEach(TextLook.allCases, id: \.self) { l in pick(l.title, l.symbol, model.look == l) { model.pick(look: l) } } } }
            if out.contains(.fills) { Menu("Shapes") { ForEach(Fill.allCases, id: \.self) { f in pick(f.title, f.symbol, model.fill == f) { model.pick(fill: f) } } } }
            if out.contains(.camera) { Menu("Camera") {
                let on = model.cameraMark != nil
                Button(on ? "Remove Camera" : "Show Camera") { model.toggleCamera() }
                ForEach(CameraShape.allCases, id: \.self) { s in pick(s.title, s.symbol, model.cameraMark?.cameraShape == s) { model.pick(camera: s) }.disabled(!on) }
            } }
            Divider()
            if out.contains(.project) { Button { model.onSaveProject() } label: { Label("Save as a Project", systemImage: "square.and.arrow.down.on.square") } }
            if out.contains(.narrate) { Button { model.onNarrate() } label: { Label("Narrate with AI", systemImage: "waveform.badge.mic") } }
            if out.contains(.share) { Button { model.onShare() } label: { Label("Share", systemImage: "square.and.arrow.up") } }
            if out.contains(.layers) { pick("Layers List", "square.3.layers.3d", model.showsLayers) { model.showsLayers.toggle() } }
            if out.contains(.settings) { Button { NSApp.sendAction(#selector(AppDelegate.showSettings(_:)), to: nil, from: nil) } label: { Label("Settings", systemImage: "gearshape") } }
            if out.contains(.help) { Button { (NSApp.delegate as? AppDelegate)?.showHelp(nil) } label: { Label("koolShot Help", systemImage: "questionmark.circle") } }
        } label: { icon("chevron.right.2") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("More options").accessibilityLabel("More options")
    }
    private static func dot(_ c: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { r in c.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill(); return true }
    }
    private func icon(_ name: String, on: Bool = false) -> some View { theme.face(name, on: on, prefs: prefs) }
}

/// The Logo button: pick one of your saved pictures to put on this capture.
struct LogoMenu: View {
    let model: EditorModel
    var body: some View {
        Menu { LogoItems(model: model) } label: {
            Image(systemName: "seal").font(.system(size: 14, weight: .medium)).frame(width: 28, height: 26).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Put your logo, or another saved picture, on this capture").accessibilityLabel("Logo")
    }
}
struct LogoItems: View {
    @ObservedObject var model: EditorModel
    @ObservedObject private var logos = Logos.shared
    var body: some View {
            ForEach(logos.items) { i in Button(i.name) { if !model.addLogo(i.name) { model.status = "That picture couldn't be read" } } }
            if !logos.items.isEmpty { Divider() }
            Button("Add Pictures…") { if let n = logos.choose().first { model.addLogo(n) } }
            if !model.logoMarks.isEmpty { Button(model.logoMarks.count == 1 ? "Remove the Logo" : "Remove All Logos") { model.removeLogos() } }
            Divider()
            Button("Logo Settings…") { (NSApp.delegate as? AppDelegate)?.showSettings(nil) }
            Button("How Logos Work") { (NSApp.delegate as? AppDelegate)?.showHelp(nil) }
    }
}

final class EditorWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    private var themeWatch: AnyCancellable?
    /// The whole editor follows the toolbar's theme: light or dark, and the color around the picture.
    func applyTheme() {
        let t = ToolbarPrefs.shared.theme
        window?.appearance = t.dark.map { NSAppearance(named: $0 ? .darkAqua : .aqua) } ?? nil
        scroll.backgroundColor = t.canvas ?? .underPageBackgroundColor
        timeline?.refresh()
    }
    let model: EditorModel
    let canvas: CanvasView
    fileprivate let scroll = PictureScrollView()
    /// How far in the picture is, and whether its two scroll bars show. For the checks.
    var view: (zoom: CGFloat, across: Bool, down: Bool) { (scroll.magnification, scroll.horizontalScroller?.isHidden == false, scroll.verticalScroller?.isHidden == false) }
    var onClose: (EditorWindowController) -> Void = { _ in }
    /// A narration was made for this recording: the sound file, and how many lines didn't fit.
    var onNarrated: (EditorWindowController, [(AddedSound, URL)], Int) -> Void = { _, _, _ in }
    private(set) var narration: NarrationJob?
    /// Where this screenshot is kept among the recent captures, if it is.
    var recent: URL?
    var onAddCapture: (EditorWindowController) -> Void = { _ in }

    let timeline: TimelineView?
    private var layersWidth: NSLayoutConstraint?, layersWatch: AnyCancellable?
    private(set) var layers: NSView?
    private(set) var saving = false
    private var closeAfterSave = false
    /// Set once this is saved as a project, or opened from one. Saving the project again goes straight there.
    var project: URL? { didSet { if let project { window?.title = project.deletingPathExtension().lastPathComponent; window?.representedURL = project } } }

    init(image: CGImage, scale: CGFloat, screen: NSScreen?, clip: Clip? = nil) {
        model = EditorModel(image: image, scale: scale)
        model.clip = clip
        timeline = clip.map { [model] in TimelineView(model: model, clip: $0) }
        let strip = clip.map(TimelineView.height) ?? BottomBar.height
        canvas = CanvasView(model: model)
        let room = (screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let want = CGSize(width: canvas.frame.width + 48, height: canvas.frame.height + 48 + EditorToolbar.height + strip)
        // It opens the size of what was captured. From there it can be any size, down to where the buttons at the bottom still fit.
        let least = CGSize(width: clip == nil ? 400 : 560, height: EditorToolbar.height + strip + 80)
        let size = CGSize(width: min(max(want.width, least.width), room.width * 0.9), height: min(max(want.height, least.height), room.height * 0.88))
        let w = NSWindow(contentRect: CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: w)
        w.title = clip == nil ? "Screenshot" : "Screen Recording"
        w.contentMinSize = least
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.tabbingMode = .disallowed

        // No sizing options: the bars fit the window, never the other way round.
        let bar = NSHostingView(rootView: EditorToolbar(model: model)); bar.sizingOptions = []
        let root = NSView()
        scroll.contentView = CenteringClipView()
        scroll.documentView = canvas
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .legacy
        scroll.allowsMagnification = true; scroll.minMagnification = 0.01; scroll.maxMagnification = 8
        applyTheme()
        themeWatch = ToolbarPrefs.shared.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.applyTheme() } }
        let bottom: NSView = timeline ?? { let b = NSHostingView(rootView: BottomBar(model: model)); b.sizingOptions = []; return b }()
        let side = NSHostingView(rootView: LayersPanel(model: model))
        side.clipsToBounds = true; side.sizingOptions = []
        layers = side
        for v in [bar, scroll, side, bottom] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        let wide = side.widthAnchor.constraint(equalToConstant: model.showsLayers ? LayersPanel.width : 0)
        layersWidth = wide; side.isHidden = !model.showsLayers
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: root.topAnchor), bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor), bar.heightAnchor.constraint(equalToConstant: EditorToolbar.height),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor), scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: side.leadingAnchor), scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -strip),
            wide, side.trailingAnchor.constraint(equalTo: root.trailingAnchor), side.topAnchor.constraint(equalTo: bar.bottomAnchor), side.bottomAnchor.constraint(equalTo: scroll.bottomAnchor)])
        NSLayoutConstraint.activate([bottom.leadingAnchor.constraint(equalTo: root.leadingAnchor), bottom.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                                     bottom.bottomAnchor.constraint(equalTo: root.bottomAnchor), bottom.heightAnchor.constraint(equalToConstant: strip)])
        w.contentView = root
        w.setContentSize(size)
        root.layoutSubtreeIfNeeded()
        canvas.onResize = { [weak self] in self?.zoomToFit(nil) }
        zoomToFit(nil)
        w.makeFirstResponder(canvas)
        model.onCopy = { [weak self] in
            guard let self, copyImage() else { return }
            // Only a screenshot with nothing left unsaved: a recording stays open (Copy takes one frame of it), and so does a project with unsaved changes.
            if Prefs.closeAfterCopying, model.clip == nil { DispatchQueue.main.async { [weak self] in if let self, !model.dirty { window?.close() } } }
        }
        model.onSave = { [weak self] in self?.saveImage(nil) }
        model.onCancel = { [weak self] in self?.cancel() }
        model.onSaveProject = { [weak self] in self?.saveProject(nil) }
        model.onPin = { [weak self] in self?.pin() }
        model.onShare = { [weak self] in self?.share() }
        timeline?.onShare = { [weak self] in self?.shareVideo(from: self?.timeline?.share) }
        model.onAddCapture = { [weak self] in if let self { canvas.commitText(); onAddCapture(self) } }
        model.onPasteImage = { [weak self] in self?.canvas.commitText(); self?.canvas.pastePicture() }
        model.onZoom = { [weak self] z in if let z { self?.zoom(z) } else { self?.zoomToFit(nil) } }
        if let clip {
            model.renderer.camera = clip.cameraFrame
            clip.onFrame = { [weak self] f in
                guard let self else { return }
                model.renderer.quick = clip.playing
                model.renderer.camera = clip.cameraFrame
                model.renderer.show(f)
                canvas.needsDisplay = true
            }
            clip.onTime = { [weak self] in
                guard let self else { return }
                model.timeChanged()
                canvas.needsDisplay = true
                timeline?.refresh()
            }
            timeline?.beforeMove = { [weak self] in self?.canvas.commitText() }
            canvas.onPlay = { [weak self] in self?.timeline?.togglePlay() }
        }
        layersWatch = model.$showsLayers.removeDuplicates().dropFirst().sink { [weak self] on in
            guard let self else { return }
            layers?.isHidden = !on
            layersWidth?.constant = on ? LayersPanel.width : 0
            window?.contentView?.layoutSubtreeIfNeeded()
            zoomToFit(nil)
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(roomChanged), name: NSView.frameDidChangeNotification, object: scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(pinched), name: NSScrollView.willStartLiveMagnifyNotification, object: scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        scrolled()
        model.onReadText = { [weak self] in self?.copyText() }
        model.onRedact = { [weak self] in self?.redact() }
        model.onNarrate = { [weak self] in self?.narrate() }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func scrolled() { if model.readout.zoom != scroll.magnification { model.readout.zoom = scroll.magnification } }
    func pin() {
        canvas.commitText()
        guard let picture = model.fullPicture else { return }
        PinPanel(image: picture, scale: model.scale, near: window?.frame ?? .zero).orderFrontRegardless()
    }

    /// The marked-up picture as a file other apps can take. It's a copy in koolShot's temporary folder, not a save.
    func shareFile() -> URL? {
        canvas.commitText()
        guard model.clip == nil, let data = Prefs.jpeg ? model.picture?.jpeg(scale: model.scale) : model.png else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("koolShot/share")
        let url = folder.appendingPathComponent(Self.fileName() + (Prefs.jpeg ? ".jpg" : ".png"))
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); try data.write(to: url) } catch { return nil }
        return url
    }
    func share() {
        if model.clip != nil { shareVideo(from: nil); return }
        guard let url = shareFile(), let v = window?.contentView else { model.status = "Couldn't share the picture"; return }
        // The menu opens above the Share button, in the bar at the bottom.
        NSSharingServicePicker(items: [url]).show(relativeTo: BottomBar.shareBox(in: v.bounds), of: v, preferredEdge: .maxY)
    }
    /// Opens the Mac's share menu for a saved video. Tests put their own here.
    var showShareMenu: (URL, NSView, CGRect) -> Void = { url, view, box in
        NSSharingServicePicker(items: [url]).show(relativeTo: box, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
    }
    /// One click: saves the video if it isn't saved as it is now, then opens the share menu.
    /// It asks nothing on the way: without a default of the person's own, it's made for sharing online.
    func shareVideo(from button: NSView?) {
        canvas.commitText()
        guard !saving, let window, window.attachedSheet == nil else { NSSound.beep(); return }
        let show = { [weak self] (url: URL) in
            guard let self, let v = window.contentView else { return }
            // Under the button that was clicked: the timeline's, or the last one in the toolbar.
            if let button { showShareMenu(url, button, button.bounds) }
            else { showShareMenu(url, v, CGRect(x: v.bounds.maxX - 42, y: v.bounds.maxY - EditorToolbar.height, width: 30, height: 30)) }
        }
        if let url = timeline?.savedNow { show(url); return }
        let own = Optimize.asks ? nil : plan(Optimize.standard, Optimize.megabytes, VideoFormat.standard)
        saveToFolder(own ?? plan(.online, Optimize.megabytes), sharing: true) { [weak self] ok in
            guard let self, ok else { return }
            if let url = timeline?.savedNow { show(url) } else { model.status = "The video changed while it was saving. Click Share again." }
        }
    }

    /// Where the picture is on the screen, between the tools and the buttons.
    var pictureArea: CGRect? { window.map { $0.convertToScreen(scroll.convert(scroll.bounds, to: nil)) } }
    @objc func zoomToFit(_ sender: Any?) {
        let room = scroll.frame.size, doc = canvas.frame.size
        guard doc.width > 0, doc.height > 0 else { return }
        fits = true
        scroll.magnification = min(1, max(1, room.width - 24) / doc.width, max(1, room.height - 24) / doc.height)
    }
    /// The whole picture stays in view as the window changes size, until someone picks a zoom of their own. Fit in Window goes back to it.
    private var fits = true
    private func zoom(_ z: CGFloat) { fits = false; scroll.magnification = z }
    @objc private func pinched() { fits = false }
    @objc private func roomChanged() { if fits { zoomToFit(nil) } }
    @objc func zoomActual(_ sender: Any?) { zoom(1) }
    @objc func zoomIn(_ sender: Any?) { zoom(scroll.magnification * 1.25) }
    @objc func zoomOut(_ sender: Any?) { zoom(scroll.magnification / 1.25) }

    @discardableResult func copyImage() -> Bool {
        canvas.commitText()
        guard let png = model.png else { model.status = "Couldn't copy the image"; return false }
        let pb = EditorModel.pasteboard
        pb.clearContents()
        guard pb.setData(png, forType: .png) else { model.status = "Couldn't copy the image"; return false }
        model.rememberMarks()
        if model.clip == nil { model.exported("Copied") } else { model.status = "" }
        Toast.show(model.clip == nil ? "Copied to clipboard" : "Frame copied to clipboard", over: window)
        return true
    }

    func copyText() {
        canvas.commitText()
        guard let image = model.renderer.export(model.visibleMarks, crop: model.state.crop) else { return }
        model.status = "Reading text…"
        Task { [model, weak self] in
            let text = try? await Task.detached { try recognizeText(in: image) }.value
            guard let text, !text.isEmpty else { model.status = "No text found"; return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            model.status = ""
            Toast.show("Text copied to clipboard", over: self?.window)
        }
    }

    /// Opens the narration sheet, or says what's still needed.
    func narrate() {
        guard let clip = model.clip, let window, window.attachedSheet == nil, !saving, NarrationPrefs.on else { return }
        guard NarrationPrefs.ready else {
            let a = NSAlert()
            a.messageText = "AI narration isn't set up yet"
            a.informativeText = "It needs a key for the script service, a key for the voice service and a voice. Add them in Settings, under AI Narration."
            a.addButton(withTitle: "Open Settings"); a.addButton(withTitle: "Cancel")
            a.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { NSApp.sendAction(#selector(AppDelegate.showSettings(_:)), to: nil, from: nil) } }
            return
        }
        clip.pause(); canvas.commitText()
        let job = NarrationJob(asset: clip.asset, marks: model.state.marks, kept: model.kept, cuts: model.cuts, duration: clip.duration)
        let sheet = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: NarrationView.height), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.contentView = NSHostingView(rootView: NarrationView(job: job))
        job.onClose = { [weak self, weak sheet] in job.stop(); if let sheet { window.endSheet(sheet) }; self?.narration = nil }
        job.onDone = { [weak self, weak sheet] sounds, dropped in
            if let sheet { window.endSheet(sheet) }
            guard let self else { return }
            narration = nil
            model.status = "Adding the narration…"
            onNarrated(self, sounds, dropped)
        }
        narration = job
        window.beginSheet(sheet)
    }

    /// Looks for private text in what's showing and blurs it.
    func redact(then: @escaping ([Redact.Found]) -> Void = { _ in }) {
        canvas.commitText()
        // Read the page as it looks now: text already hidden isn't found again, and pasted pictures are read too.
        let page = model.renderer.outer(model.state.crop, -1).integral
        guard let image = model.renderer.export(model.visibleMarks, crop: model.state.crop) else { return }
        model.status = "Looking for private text…"
        Task { [model] in
            let found = (try? await Task.detached { try Redact.find(in: image) }.value) ?? []
            model.blur(found.map { $0.box.offsetBy(dx: page.minX, dy: page.minY) })
            model.status = Redact.summary(found)
            then(found)
        }
    }

    @objc func saveImage(_ sender: Any?) {
        canvas.commitText()
        if model.clip != nil { askThenSave { [weak self] in self?.saveToFolder($0) } } else { saveToFolder(nil) }
    }
    private func saveToFolder(_ plan: VideoPlan?, sharing: Bool = false, then: @escaping (Bool) -> Void = { _ in }) {
        let video = model.clip != nil, (folder, missing) = Prefs.folder(video: video)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let ext = video ? "." + (plan?.format ?? .mp4).ext : Prefs.jpeg ? ".jpg" : ".png", base = Self.fileName(video: video)
            var url = folder.appendingPathComponent(base + ext), n = 2
            while FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent("\(base) \(n)\(ext)"); n += 1 }
            if video { saveVideo(to: url, plan: plan, sharing: sharing, then: then) } else { try write(to: url) }
            if missing { model.status = "Your folder can't be reached. Saving to Pictures › koolShot." } else if !video { closeIfWanted() }
        } catch { closeAfterSave = false; NSAlert(error: error).runModal() }
    }

    @objc func saveImageAs(_ sender: Any?) {
        canvas.commitText()
        if model.clip != nil { askThenSave { [weak self] in self?.saveWithPanel($0) } } else { saveWithPanel(nil) }
    }
    private func saveWithPanel(_ plan: VideoPlan?) {
        let panel = NSSavePanel()
        let video = model.clip != nil
        panel.allowedContentTypes = video ? [plan?.format == .mov ? .quickTimeMovie : plan?.format == .gif ? .gif : .mpeg4Movie] : Prefs.jpeg ? [.jpeg, .png] : [.png, .jpeg]
        panel.nameFieldStringValue = Self.fileName(video: video)
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, let url = panel.url else { return }
            if video { self?.saveVideo(to: url, plan: plan); return }
            do { try self?.write(to: url); self?.closeIfWanted() } catch { NSAlert(error: error).runModal() }
        }
    }

    func plan(_ level: Optimize, _ megabytes: Int, _ format: VideoFormat = .mp4) -> VideoPlan? {
        guard let clip = model.clip else { return nil }
        return VideoPlan.make(level, megabytes: megabytes, format: format, page: model.outer.integral.size, chosen: model.state.size,
                              seconds: model.savedLength, step: clip.step, hasSound: model.hasSound)
    }
    /// Asks what the video is for, unless Settings says not to. A default that can't work, such as a limit that's too small, asks anyway.
    private func askThenSave(_ save: @escaping (VideoPlan?) -> Void) {
        guard !saving, let window, window.attachedSheet == nil else { NSSound.beep(); return }
        model.clip?.pause()
        if !Optimize.asks, let p = plan(Optimize.standard, Optimize.megabytes, VideoFormat.standard) { save(p); return }
        let sheet = NSWindow(contentViewController: NSHostingController(rootView: SaveOptions(plan: { [weak self] in self?.plan($0, $1, $2) }, done: { [weak self, weak window] level, mb, format in
            guard let self, let window, let sheet = window.attachedSheet else { return }
            window.endSheet(sheet)
            if let level, let p = plan(level, mb, format) { save(p) } else { closeAfterSave = false }
        }, level: Optimize.standard, megabytes: Optimize.megabytes, format: VideoFormat.standard)))
        sheet.styleMask = [.titled]
        window.beginSheet(sheet)
    }

    /// A window on a project, with everything as it was left. Not yet shown.
    @MainActor static func open(project u: URL) async throws -> EditorWindowController {
        let p = try Project.read(u), e: EditorWindowController
        if let recording = p.recording {
            let (clip, first) = try await Clip.load(recording, owned: false, camera: p.camera)
            e = EditorWindowController(image: first, scale: p.file.scale, screen: NSScreen.main, clip: clip)
        } else {
            guard let picture = p.picture else { throw Project.Problem.damaged("its picture is missing") }
            e = EditorWindowController(image: picture, scale: p.file.scale, screen: NSScreen.main)
        }
        e.model.restore(p.state)
        e.project = u
        return e
    }
    /// Keeps the untouched picture or recording with the markup, so it can be changed later.
    @objc func saveProject(_ sender: Any?) {
        canvas.commitText()
        guard !saving, let window, window.attachedSheet == nil else { NSSound.beep(); return }
        model.clip?.pause()
        if let project { writeProject(to: project, fresh: false); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Project.type]
        panel.nameFieldStringValue = Self.fileName(video: model.clip != nil)
        panel.message = "A project keeps the original and your markup, so you can change it later."
        panel.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, var url = panel.url else { self?.closeAfterSave = false; return }
            if url.pathExtension != Project.ext { url.appendPathExtension(Project.ext) }
            self?.writeProject(to: url, fresh: true)
        }
    }
    /// A new project is put together elsewhere and moved in whole, so a half-made one never turns up.
    func writeProject(to url: URL, fresh: Bool, then: @escaping (Bool) -> Void = { _ in }) {
        guard !saving else { return }
        saving = true
        let state = model.state, revision = model.revision, scale = model.scale, picture = model.clip == nil ? model.renderer.image : nil, recording = model.clip?.url, camera = model.clip?.camera?.url
        model.status = "Saving the project…"
        Task {
            var ok = false
            do {
                if fresh {
                    let temp = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
                    defer { try? FileManager.default.removeItem(at: temp) }
                    let part = temp.appendingPathComponent(url.lastPathComponent)
                    try await Project.write(state, scale: scale, picture: picture, recording: recording, camera: camera, into: part, fresh: true)
                    if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: part) }
                    else { try FileManager.default.moveItem(at: part, to: url) }
                    project = url
                } else {
                    try await Project.write(state, scale: scale, picture: nil, recording: recording, into: url, fresh: false)
                }
                ok = true
                if model.revision == revision { model.exported("Saved project \(url.deletingPathExtension().lastPathComponent)") } else { model.status = "Saved, without your latest changes" }
            } catch {
                model.status = "Couldn't save the project"
                NSAlert(error: error).runModal()
            }
            saving = false
            let close = closeAfterSave
            closeAfterSave = false
            then(ok)
            if close, ok, !model.dirty { window?.close() }
        }
    }

    private func closeIfWanted() {
        // Not in the middle of the click that asked for it.
        if Prefs.closeAfterSaving { DispatchQueue.main.async { [weak self] in if let self, !model.dirty { window?.close() } } }
    }

    /// Always from the capture itself, never from how big it's drawn in the window.
    func write(to url: URL) throws {
        let jpeg = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        guard let data = jpeg ? model.picture?.jpeg(scale: model.scale) : model.png else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
        model.exported("Saved \(url.lastPathComponent)")
    }

    /// Draws the marks into the video. It's written elsewhere first, so a half-finished file never turns up in the folder.
    func saveVideo(to url: URL, plan: VideoPlan? = nil, sharing: Bool = false, then: @escaping (Bool) -> Void = { _ in }) {
        guard let clip = model.clip, !saving else { return }
        clip.pause()
        saving = true
        let state = model.state, revision = model.revision, scale = model.scale, camera = clip.camera?.url
        timeline?.progress = 0
        Task {
            var ok = false
            do {
                let temp = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
                defer { try? FileManager.default.removeItem(at: temp) }
                let part = temp.appendingPathComponent("video.mp4")
                try await VideoExport.run(clip.asset, state: state, scale: scale, step: clip.step, plan: plan, camera: camera, to: part) { p in
                    if self.saving { self.timeline?.progress = p }
                }
                if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: part) }
                else { try FileManager.default.moveItem(at: part, to: url) }
                ok = true
                // Anything changed since Save was clicked isn't in the file.
                timeline?.progress = nil
                if model.revision == revision { model.exported(""); timeline?.didSave(url) } else { model.status = "Saved, without your latest changes" }
            } catch {
                timeline?.progress = nil
                model.status = "Couldn't save"
                NSAlert(error: error).runModal()
            }
            saving = false
            // The share menu needs its window, so sharing never closes it.
            let close = !sharing && (closeAfterSave || Prefs.closeAfterSaving)
            closeAfterSave = false
            then(ok)
            if close, ok, !model.dirty { window?.close() }
        }
    }

    static func fileName(video: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return (video ? "Recording " : "Screenshot ") + f.string(from: Date())
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool { true }

    /// Closes without saving. A screenshot goes at once, since it stays under Recent Captures with its marks.
    /// Anything that would be lost for good, such as a recording, asks first.
    func cancel() {
        guard let window, window.attachedSheet == nil else { return }
        canvas.commitText()
        let kept = model.clip == nil && project == nil && recent.map { FileManager.default.fileExists(atPath: $0.path) } == true
        if kept || windowShouldClose(window) { window.close() }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.commitText()
        guard !saving else { NSSound.beep(); model.status = "Still saving. Close it when that's done."; return false }
        guard model.dirty else { return true }
        let video = model.clip != nil
        let a = NSAlert()
        let inProject = project != nil
        a.messageText = "Close without saving this \(inProject ? "project" : video ? "recording" : "screenshot")?"
        a.informativeText = inProject || video ? "It hasn't been saved since your last change." : "It hasn't been saved or copied since your last change."
        a.addButton(withTitle: "Save and Close")
        a.addButton(withTitle: "Keep Editing").keyEquivalent = "\u{1b}"
        a.addButton(withTitle: "Discard").hasDestructiveAction = true
        a.beginSheetModal(for: sender) { [weak self] r in
            if r == .alertFirstButtonReturn, inProject {
                self?.closeAfterSave = true
                DispatchQueue.main.async { self?.saveProject(nil) }
                return
            }
            if r == .alertFirstButtonReturn, video {
                self?.closeAfterSave = true
                sender.attachedSheet.map(sender.endSheet) // the alert, so the next question can take its place
                DispatchQueue.main.async { self?.saveImage(nil) }
                return
            }
            if r == .alertFirstButtonReturn { self?.saveImage(nil); if self?.model.dirty != false { return } }
            if r != .alertSecondButtonReturn { sender.close() }
        }
        return false
    }
    func windowWillClose(_ notification: Notification) { model.clip?.close(); onClose(self) }
}
