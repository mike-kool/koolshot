import AppKit
import Combine
import SwiftUI

/// Drawing over a recording while it's being made. The drawings are shown on screen but left out of the recording:
/// each is kept with the moment it was drawn, and arrives in the editor as a mark that can still be changed.
@MainActor
final class LiveDraw {
    let model: EditorModel
    let canvas: CanvasView
    let sheet: LiveSheet
    let bar: NSPanel
    private var watch: AnyCancellable?
    private var shown: [UUID] = []
    /// The tools that make sense over a live screen. Crop, blur and the magnifier need the finished picture.
    static let tools = Tool.buttons.filter { ![.select, .crop, .blur, .magnifier, .zoom].contains($0) }

    /// `px` is the recording's size in pixels and `up` the recorded area in screen coordinates.
    init(px: CGSize, scale: CGFloat, area up: CGRect, on screen: NSScreen, clock: @escaping () -> Double = { CACurrentMediaTime() }, stay: Double? = nil, shown: Bool = true) {
        let c = CGContext(data: nil, width: max(1, Int(px.width)), height: max(1, Int(px.height)), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        model = EditorModel(image: c.makeImage()!, scale: scale)
        model.tool = .select
        model.live = (clock, stay ?? Prefs.drawingStays)
        canvas = CanvasView(model: model)
        sheet = LiveSheet(up, canvas: canvas)
        let host = FirstClickHost(rootView: LiveToolbar(model: model))
        let size = host.fittingSize
        bar = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Recorder.dress(bar)
        bar.hasShadow = true
        bar.isMovableByWindowBackground = true
        host.wantsLayer = true
        host.layer?.cornerRadius = 12; host.layer?.masksToBounds = true
        bar.contentView = host
        bar.setAccessibilityLabel("Drawing tools")
        // Above the area when there's room, else just inside its top edge.
        let room = screen.visibleFrame
        let y = up.maxY + 12 + size.height <= room.maxY ? up.maxY + 12 : min(up.maxY, room.maxY) - size.height - 12
        bar.setFrameOrigin(NSPoint(x: min(max(up.midX - size.width / 2, room.minX + 8), room.maxX - size.width - 8), y: y))
        watch = model.$tool.removeDuplicates().sink { [weak self] t in self?.switched(to: t) }
        // Checks make one without putting it on the screen.
        if shown { sheet.orderFrontRegardless(); bar.orderFrontRegardless() }
    }

    /// The pointer tool means "use the app": the sheet lets the mouse through. Any other tool draws.
    private func switched(to tool: Tool) {
        let passes = tool == .select
        guard sheet.ignoresMouseEvents != passes else { return }
        if passes { canvas.commitText() }
        sheet.ignoresMouseEvents = passes
        if passes {
            // Taking the sheet off and putting it back gives the keyboard back to the app being recorded.
            if sheet.isKeyWindow { sheet.orderOut(nil); sheet.orderFrontRegardless(); bar.orderFrontRegardless() }
        } else { sheet.makeKey(); sheet.makeFirstResponder(canvas) } // so Esc and the tools' keys work at once
    }

    /// Called many times a second: finished drawings get their end time, and ones whose time is up leave the screen.
    func tick() {
        if NSEvent.pressedMouseButtons & 1 == 0 { model.closeLive() }
        model.timeChanged()
        let now = model.visibleMarks.map(\.id)
        if now != shown { shown = now; canvas.needsDisplay = true }
    }

    /// Takes everything off the screen and hands back what was drawn, timed by the same clock as the recording's frames.
    func finish() -> [Annotation] {
        canvas.commitText()
        model.closeLive()
        watch = nil
        sheet.orderOut(nil); bar.orderOut(nil)
        return model.state.marks
    }
    /// The drawings with their times counted from the recording's first frame.
    static func timed(_ marks: [Annotation], from start: Double) -> [Annotation] {
        marks.compactMap { m in
            guard let s = m.span else { return nil }
            var m = m
            m.span = (s.lowerBound - start)...(s.upperBound - start)
            return m
        }
    }
    var windows: [NSWindow] { [sheet, bar] }
}

/// The see-through sheet over the recorded area that the drawings are made on.
final class LiveSheet: NSPanel {
    init(_ up: CGRect, canvas: CanvasView) {
        super.init(contentRect: up, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Recorder.dress(self)
        ignoresMouseEvents = true
        let v = NSView(frame: CGRect(origin: .zero, size: up.size))
        v.wantsLayer = true
        // Barely there, but enough that a press stays with koolShot instead of going to the app underneath.
        v.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        canvas.frame = v.bounds
        v.addSubview(canvas)
        contentView = v
        setAccessibilityLabel("Drawing over the recording")
    }
    override var canBecomeKey: Bool { true }
}

/// Buttons in a panel that isn't the active app's still answer to the first click.
final class FirstClickHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The editor's tools, colours, sizes and styles, floating beside a recording.
struct LiveToolbar: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 2) {
                Button { model.tool = .select } label: {
                    Label("Use the app", systemImage: "cursorarrow").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 9).frame(height: 28)
                        .foregroundStyle(model.tool == .select ? Color.white : Color.primary)
                        .background(model.tool == .select ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.help("Stop drawing and use the app you're recording (Esc)").accessibilityLabel("Use the app")
                Divider().frame(height: 22).padding(.horizontal, 5)
                ForEach(LiveDraw.tools, id: \.self) { t in
                    Button { model.tool = t } label: {
                        Image(systemName: t.symbol).font(.system(size: 14, weight: .medium)).frame(width: 30, height: 28)
                            .foregroundStyle(model.tool == t ? Color.white : Color.primary)
                            .background(model.tool == t ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.help("\(t.title) (\(t.key.uppercased()))").accessibilityLabel(t.title)
                }
            }
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach(EditorModel.palette.indices, id: \.self) { i in
                        Button { model.pick(color: i) } label: {
                            Circle().fill(Color(nsColor: EditorModel.palette[i]))
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                                .frame(width: 16, height: 16).padding(3)
                                .overlay(Circle().strokeBorder(model.colorIndex == i ? Color.accentColor : .clear, lineWidth: 2))
                                .contentShape(Rectangle())
                        }.help("Color \(i + 1)").accessibilityLabel("Color \(i + 1)")
                    }
                }
                Divider().frame(height: 18)
                group(0..<3, on: { model.level == $0 }, pick: { model.pick(level: $0) }) { l in
                    Circle().fill(Color.primary).frame(width: [5, 9, 13][l], height: [5, 9, 13][l])
                } name: { ["Small", "Medium", "Large"][$0] }
                Divider().frame(height: 18)
                group(TextLook.allCases, on: { model.look == $0 }, pick: { model.pick(look: $0) }) { Image(systemName: $0.symbol) } name: { "Text: \($0.title)" }
                Divider().frame(height: 18)
                group(Fill.allCases, on: { model.fill == $0 }, pick: { model.pick(fill: $0) }) { Image(systemName: $0.symbol) } name: { "Shapes: \($0.title)" }
                Divider().frame(height: 18)
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .disabled(!model.canUndo).help("Undo the last drawing").accessibilityLabel("Undo")
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .disabled(!model.canRedo).help("Redo").accessibilityLabel("Redo")
                Button { model.clearLive() } label: { Image(systemName: "eraser").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .help("Clear the screen now. The drawings stay in the recording up to this moment.").accessibilityLabel("Clear the screen")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.bar)
        .fixedSize()
    }

    private func group<T: Hashable, L: View>(_ all: some RandomAccessCollection<T>, on: @escaping (T) -> Bool, pick: @escaping (T) -> Void,
                                             @ViewBuilder label: @escaping (T) -> L, name: @escaping (T) -> String) -> some View {
        HStack(spacing: 1) {
            ForEach(Array(all), id: \.self) { v in
                Button { pick(v) } label: {
                    label(v).frame(width: 24, height: 24)
                        .background(on(v) ? Color.primary.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.help(name(v)).accessibilityLabel(name(v))
            }
        }
    }
}

/// Every mark in the picture or video, the one in front first. Drag to reorder; the eye hides one, the lock keeps it from being nudged.
struct LayersPanel: View {
    static let width: CGFloat = 236
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Layers").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(model.state.marks.count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }.padding(.horizontal, 12).frame(height: 30)
            Divider()
            if model.state.marks.isEmpty {
                Text("Everything you draw is listed here, the one in front first.").font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(16).frame(maxHeight: .infinity, alignment: .top)
            } else {
                List {
                    ForEach(model.layers) { m in row(m) }.onMove { model.moveLayers($0, to: $1) }
                }.listStyle(.plain).environment(\.defaultMinListRowHeight, 34)
            }
        }
        .frame(width: Self.width)
        .background(.bar)
    }

    private func row(_ m: Annotation) -> some View {
        HStack(spacing: 7) {
            Image(systemName: m.tool.symbol).font(.system(size: 12)).frame(width: 18)
                .foregroundStyle(m.tool == .camera || m.tool == .image ? Color.primary : Color(nsColor: m.color))
            VStack(alignment: .leading, spacing: 0) {
                Text(m.layerName).font(.system(size: 12)).lineLimit(1)
                if model.clip != nil {
                    Text(m.span.map { "\(Clip.stamp($0.lowerBound)) to \(Clip.stamp($0.upperBound))" } ?? "The whole video").font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 2)
            Button { model.setLocked(m.id, !m.locked) } label: {
                Image(systemName: m.locked ? "lock.fill" : "lock.open").font(.system(size: 11)).frame(width: 20, height: 22).contentShape(Rectangle())
                    .foregroundStyle(m.locked ? Color.primary : Color.secondary.opacity(0.6))
            }.buttonStyle(.plain).help(m.locked ? "Unlock" : "Lock, so it can't be moved by accident").accessibilityLabel(m.locked ? "Unlock \(m.layerName)" : "Lock \(m.layerName)")
            Button { model.setHidden(m.id, !m.hidden) } label: {
                Image(systemName: m.hidden ? "eye.slash" : "eye").font(.system(size: 11)).frame(width: 20, height: 22).contentShape(Rectangle())
                    .foregroundStyle(m.hidden ? Color.secondary.opacity(0.6) : Color.primary)
            }.buttonStyle(.plain).help(m.hidden ? "Show" : "Hide. A hidden mark isn't saved into the picture.").accessibilityLabel(m.hidden ? "Show \(m.layerName)" : "Hide \(m.layerName)")
        }
        .opacity(m.hidden ? 0.55 : 1)
        .contentShape(Rectangle())
        .onTapGesture { model.pickLayer(m.id, adding: NSEvent.modifierFlags.contains(.shift)) }
        .listRowBackground(model.selection.contains(m.id) ? Color.accentColor.opacity(0.22) : Color.clear)
        .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 8))
    }
}
