import AppKit
import Combine

final class CanvasView: NSView, NSTextViewDelegate {
    private enum Drag { case none, drawing(CGPoint), moving(CGPoint, [Annotation]), marquee(CGPoint, Set<UUID>), handle(Int, Annotation), cropping(CGPoint), turning(CGPoint, Annotation, Int) }

    let model: EditorModel
    private var drag = Drag.none
    private var moved = false
    private var cropRect: CGRect?
    private var marquee: CGRect?
    private var editor: NSTextView?
    private var editing: Annotation?
    private var editingIsNew = false
    private var editorStyle = (color: 0, level: 0, look: TextLook.plain)
    private var watch: AnyCancellable?
    var onResize: () -> Void = {}
    var onPlay: () -> Void = {}

    init(model: EditorModel) {
        self.model = model
        super.init(frame: CGRect(x: 0, y: 0, width: model.outer.width / model.scale, height: model.outer.height / model.scale))
        watch = model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.modelChanged() }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func modelChanged() {
        let size = CGSize(width: model.outer.width / model.scale, height: model.outer.height / model.scale)
        if size != frame.size { setFrameSize(size); onResize() }
        if editor != nil {
            if model.tool != .text, model.tool != .select { commitText() } else { restyleEditor() }
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    // MARK: Coordinates

    private func pixel(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x * model.scale + model.outer.minX, y: p.y * model.scale + model.outer.minY)
    }
    private func viewPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - model.outer.minX) / model.scale, y: (p.y - model.outer.minY) / model.scale)
    }
    private var zoom: CGFloat { enclosingScrollView?.magnification ?? 1 }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: model.tool == .select ? .arrow : model.tool == .text ? .iBeam : .crosshair)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.scaleBy(x: 1 / model.scale, y: 1 / model.scale)
        ctx.translateBy(x: -model.outer.minX, y: -model.outer.minY)
        // While it plays, a zoom is shown as it will be saved. Paused, its box is shown instead, to change.
        let playing = model.clip?.playing == true
        model.renderer.guides = !playing
        if playing, let clip = model.clip, let v = ZoomMove.view(model.state.marks, page: model.outer, at: clip.time) {
            let k = model.outer.width / v.width
            ctx.translateBy(x: model.outer.minX, y: model.outer.minY); ctx.scaleBy(x: k, y: k); ctx.translateBy(x: -v.minX, y: -v.minY)
        }
        model.renderer.drawPage(model.visibleMarks, crop: model.state.crop, backdrop: model.state.backdrop, hiding: editing?.id)
        ctx.restoreGState()

        if let c = cropRect {
            let r = CGRect(origin: viewPoint(c.origin), size: CGSize(width: c.width / model.scale, height: c.height / model.scale))
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
            ctx.addRect(bounds); ctx.addRect(r); ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1 / zoom); ctx.stroke(r)
        }
        if model.selection.count > 1 {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.5 / zoom); ctx.setLineDash(phase: 0, lengths: [4 / zoom, 3 / zoom])
            for m in model.selectedMarks {
                var b = m.box(model.scale)
                if [.arrow, .line, .ruler].contains(m.tool) { b = b.insetBy(dx: -6 * model.scale, dy: -6 * model.scale) }
                let c = m.center(model.scale)
                ctx.addLines(between: [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)]
                    .map { viewPoint(turn($0, around: c, by: m.angle)) })
                ctx.closePath()
            }
            ctx.strokePath()
            ctx.restoreGState()
        }
        if let q = marquee {
            let r = CGRect(origin: viewPoint(q.origin), size: CGSize(width: q.width / model.scale, height: q.height / model.scale))
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor); ctx.fill(r)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor); ctx.setLineWidth(1 / zoom); ctx.stroke(r)
        }
        if let m = model.selectedMark, editing == nil, !model.tool.isFreehand {
            let handles = m.handles(model.scale).map(viewPoint)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            if m.scalesWhole {
                ctx.saveGState()
                ctx.setLineWidth(1 / zoom); ctx.setLineDash(phase: 0, lengths: [4 / zoom, 3 / zoom])
                ctx.addLines(between: [handles[0], handles[2], handles[1], handles[3]]); ctx.closePath(); ctx.strokePath()
                ctx.restoreGState()
            }
            if let k = knob(m) {
                ctx.setLineWidth(1 / zoom); ctx.strokeLineSegments(between: [k.from, k.at])
                let s = 13 / zoom, r = CGRect(x: k.at.x - s / 2, y: k.at.y - s / 2, width: s, height: s)
                ctx.setFillColor(NSColor.controlAccentColor.cgColor); ctx.fillEllipse(in: r)
                ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1.5 / zoom); ctx.strokeEllipse(in: r)
            }
            for h in handles {
                let s = 9 / zoom, r = CGRect(x: h.x - s / 2, y: h.y - s / 2, width: s, height: s)
                ctx.setFillColor(NSColor.white.cgColor); ctx.fillEllipse(in: r)
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor); ctx.setLineWidth(1.5 / zoom); ctx.strokeEllipse(in: r)
            }
        }
    }

    /// Where the knob for turning a mark goes, in view points: above it, or wherever there's room.
    private func knob(_ m: Annotation) -> (at: CGPoint, from: CGPoint, spot: Int)? {
        guard model.tool == .select, m.canTurn else { return nil }
        let b = m.box(model.scale), c = m.center(model.scale), gap = 26 * model.scale / zoom
        let spots = [(b.minY, -gap), (b.maxY, gap), (b.minY, gap)].map { y, d in
            (viewPoint(turn(CGPoint(x: b.midX, y: y + d), around: c, by: m.angle)), viewPoint(turn(CGPoint(x: b.midX, y: y), around: c, by: m.angle)))
        }
        var spot = spots.firstIndex { bounds.insetBy(dx: 7 / zoom, dy: 7 / zoom).contains($0.0) } ?? 2
        if case .turning(_, _, let held) = drag { spot = held }
        return (spots[spot].0, spots[spot].1, spot)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        model.clip?.pause()
        let wasEditing = editor != nil
        commitText()
        window?.makeFirstResponder(self)
        let p = pixel(event), s = model.scale
        moved = false
        drag = .none

        // The selected mark can be adjusted with any tool that isn't for drawing freehand.
        if !model.tool.isFreehand, let m = model.selectedMark {
            let v = viewPoint(p)
            if let k = knob(m), hypot(k.at.x - v.x, k.at.y - v.y) <= 11 / zoom { drag = .turning(p, m, k.spot); return }
            if let i = m.handles(s).firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= 9 * s / zoom }) { drag = .handle(i, m); return }
            if !(model.tool == .select && event.modifierFlags.contains(.shift)), m.hit(p, scale: s, edgeOnly: model.tool != .select), model.tool != .crop {
                if m.tool == .text, event.clickCount == 2 { beginText(m, isNew: false); return }
                drag = .moving(p, [m]); return
            }
        }
        // Shift adds and removes marks: click one, or drag a box around several.
        if model.tool == .select, event.modifierFlags.contains(.shift) { drag = .marquee(p, model.selection); needsDisplay = true; return }
        let last = model.selectedMark, group = model.selection
        model.selected = nil

        switch model.tool {
        case .select:
            // A thin stroke can be dragged by any part of its box once it's selected.
            func inBox(_ m: Annotation) -> Bool { m.scalesWhole && m.box(s).contains(turn(p, around: m.center(s), by: -m.angle)) }
            guard let m = model.topmost(at: p) ?? last.flatMap({ inBox($0) ? $0 : nil }) else { drag = .marquee(p, []); return }
            if group.count > 1, group.contains(m.id) { model.selection = group } else { model.selected = m.id }
            drag = .moving(p, model.selectedMarks)
        case .text:
            if let m = model.visibleMarks.last(where: { $0.tool == .text && $0.hit(p, scale: s) }) { beginText(m, isNew: false); return }
            if wasEditing { return } // the click that ends one label shouldn't start another
            var m = Annotation(tool: .text, points: [p], color: model.color, level: model.level)
            m.points[0].y -= m.font(s).pointSize * 0.6
            m.look = model.look
            beginText(m, isNew: true)
        case .counter:
            var m = Annotation(tool: .counter, points: [p], color: model.color, level: model.level)
            m.number = model.nextNumber
            model.checkpoint(); model.update(m); model.selected = m.id
            moved = true
            drag = .moving(p, [m])
        case .crop: drag = .cropping(p)
        default:
            var m = Annotation(tool: model.tool, points: [p, p], color: model.color, level: model.level)
            m.fill = model.fill
            if m.tool == .splat { m.number = Int.random(in: 1...Int(Int32.max)) } // which splat it is
            model.checkpoint(); model.update(m); model.selected = m.id
            drag = .drawing(p)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        var p = pixel(event)
        let shift = event.modifierFlags.contains(.shift)
        switch drag {
        case .none: return
        case .drawing(let start):
            guard var m = model.selectedMark else { return }
            if m.tool == .pen || (m.tool == .highlighter && !shift) {
                m.points.append(p)
            } else {
                if shift { p = constrain(p, from: start, tool: m.tool) }
                m.points = [start, p]
            }
            model.update(m)
        case .moving(let start, let originals):
            if !moved {
                guard hypot(p.x - start.x, p.y - start.y) > 2 * model.scale else { return }
                model.checkpoint(); moved = true
            }
            for var m in originals { m.move(by: CGPoint(x: p.x - start.x, y: p.y - start.y)); model.update(m) }
        case .marquee(let start, let base):
            guard marquee != nil || hypot(p.x - start.x, p.y - start.y) > 3 * model.scale else { return }
            let r = rectBetween(start, p)
            marquee = r
            let found = model.visibleMarks.filter { m in
                if m.locked { return false }
                let b = m.handles(model.scale).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -1, dy: -1)
                // Big areas are only picked up when the box goes right around them.
                return [.image, .blur, .spotlight, .camera].contains(m.tool) ? r.contains(b) : r.intersects(b)
            }.map(\.id)
            let new = base.union(found)
            if new != model.selection { model.selection = new }
        case .handle(let i, let original):
            if !moved { model.checkpoint(); moved = true }
            var m = original
            let anchor = original.handles(model.scale)[Annotation.opposite(i)]
            // Work out proportions as if the mark weren't turned.
            p = turn(p, around: anchor, by: -original.angle)
            if m.tool == .image || m.tool == .camera {
                let b = original.bounds(model.scale), k = max(abs(p.x - anchor.x) / b.width, abs(p.y - anchor.y) / b.height, 0.05)
                p = CGPoint(x: anchor.x + (p.x < anchor.x ? -1 : 1) * b.width * k, y: anchor.y + (p.y < anchor.y ? -1 : 1) * b.height * k)
            } else if shift, !m.scalesWhole { p = constrain(p, from: anchor, tool: m.tool) }
            m.moveHandle(i, to: turn(p, around: anchor, by: original.angle), scale: model.scale)
            model.update(m)
        case .turning(let start, let original, _):
            if !moved { model.checkpoint(); moved = true }
            var m = original
            let c = original.center(model.scale), step = CGFloat.pi / 12
            var a = original.angle + atan2(p.y - c.y, p.x - c.x) - atan2(start.y - c.y, start.x - c.x)
            // Shift: 15° steps. Otherwise settle on level and upright when close.
            let square = (a / (.pi / 2)).rounded() * .pi / 2
            if shift { a = (a / step).rounded() * step } else if abs(a - square) < 0.035 { a = square }
            a = atan2(sin(a), cos(a))
            m.angle = abs(a) < 1e-6 ? 0 : a
            model.update(m)
        case .cropping(let start):
            if let shape = model.state.size.shape { cropRect = rectBetween(start, p, shape: shape, in: model.state.crop).integral.intersection(model.state.crop) }
            else { cropRect = rectBetween(start, p).intersection(model.state.crop).integral }
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        switch drag {
        case .drawing:
            if var m = model.selectedMark, m.isTiny(model.scale) {
                // A click with the splat is enough: it lands there at a standard size. Dragging chooses the size instead.
                if m.tool == .splat {
                    let h = Splat.click / 2 * model.scale, p = m.points[0]
                    m.points = [CGPoint(x: p.x - h, y: p.y - h), CGPoint(x: p.x + h, y: p.y + h)]
                    model.update(m)
                } else { model.rollback(); model.selected = nil }
            }
            if model.tool.isFreehand { model.selected = nil }
        case .cropping:
            if let c = cropRect, !c.isNull, c.width >= 8, c.height >= 8 { model.setCrop(c); model.tool = .select }
            cropRect = nil
        case .marquee(let start, _):
            if marquee == nil, event.modifierFlags.contains(.shift), let m = model.topmost(at: start) { model.selection.formSymmetricDifference([m.id]) }
            marquee = nil
        default: break
        }
        drag = .none
        needsDisplay = true
    }

    /// Shift: 45° steps for lines, squares and circles for shapes.
    private func constrain(_ p: CGPoint, from a: CGPoint, tool: Tool) -> CGPoint {
        let dx = p.x - a.x, dy = p.y - a.y
        if [.arrow, .line, .ruler, .highlighter].contains(tool) {
            let step = CGFloat.pi / 4, angle = (atan2(dy, dx) / step).rounded() * step, len = hypot(dx, dy)
            return CGPoint(x: a.x + cos(angle) * len, y: a.y + sin(angle) * len)
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: a.x + (dx < 0 ? -side : side), y: a.y + (dy < 0 ? -side : side))
    }

    // MARK: Text

    private func beginText(_ m: Annotation, isNew: Bool) {
        editing = m; editingIsNew = isNew
        editorStyle = (model.colorIndex, model.level, model.look)
        model.selected = nil
        let tv = NSTextView(frame: CGRect(origin: viewPoint(m.points[0]), size: CGSize(width: 40, height: 20)))
        tv.delegate = self
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = m.font(1)
        dress(tv, m)
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.size = CGSize(width: 10_000, height: 10_000)
        tv.isHorizontallyResizable = true
        tv.maxSize = CGSize(width: 10_000, height: 10_000)
        tv.string = m.text
        addSubview(tv)
        editor = tv
        fitEditor()
        window?.makeFirstResponder(tv)
        needsDisplay = true
    }

    private func fitEditor() {
        guard let tv = editor, let m = editing else { return }
        let size = ((tv.string.isEmpty ? " " : tv.string + " ") as NSString).size(withAttributes: m.textAttributes(1))
        tv.setFrameSize(CGSize(width: max(size.width + 12, 40), height: size.height + 4))
    }
    /// Applies a color or size picked while typing.
    private func restyleEditor() {
        guard let tv = editor, editorStyle != (model.colorIndex, model.level, model.look) else { return }
        editorStyle = (model.colorIndex, model.level, model.look)
        editing?.look = model.look
        editing?.color = model.color
        editing?.level = model.level
        tv.font = editing?.font(1)
        if let m = editing { dress(tv, m) }
        fitEditor()
    }
    private func dress(_ tv: NSTextView, _ m: Annotation) {
        let ink = m.look == .label ? m.color.readable : m.color
        tv.textColor = ink
        tv.insertionPointColor = ink
        tv.drawsBackground = m.look == .label
        tv.backgroundColor = m.color
    }
    func textDidChange(_ notification: Notification) { fitEditor() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { return false }
            commitText(); return true
        case #selector(NSResponder.cancelOperation(_:)): commitText(); return true
        default: return false
        }
    }

    func commitText() {
        guard let tv = editor, var m = editing else { return }
        editor = nil; editing = nil
        let corner = m.handles(model.scale)[0]
        m.text = tv.string
        if m.angle != 0 { m.pin(0, at: corner, scale: model.scale) }
        let hadFocus = window?.firstResponder === tv
        tv.removeFromSuperview()
        if hadFocus { window?.makeFirstResponder(self) }
        if m.isTiny(model.scale) {
            if !editingIsNew { model.selected = m.id; model.deleteSelected() }
        } else if let old = model.state.marks.first(where: { $0.id == m.id }),
                  old.text == m.text, old.color == m.color, old.level == m.level, old.look == m.look {
            model.selected = m.id
        } else {
            model.checkpoint(); model.update(m); model.selected = m.id
        }
        if model.tool.isFreehand { model.selected = nil }
        needsDisplay = true
    }

    // MARK: Keys and menu actions

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        let step: CGFloat = (event.modifierFlags.contains(.shift) ? 10 : 1) * model.scale
        switch event.keyCode {
        case 51, 117: model.deleteSelected(); return
        case 48: copyColor(); return
        case 49 where model.clip != nil: onPlay(); return
        case 123 where model.selection.isEmpty && model.clip != nil: stepFrame(-1); return
        case 124 where model.selection.isEmpty && model.clip != nil: stepFrame(1); return
        case 53: if !model.selection.isEmpty { model.selected = nil } else { model.tool = .select }; return
        case 123: nudge(-step, 0); return
        case 124: nudge(step, 0); return
        case 125: nudge(0, step); return
        case 126: nudge(0, -step); return
        default: break
        }
        let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods.isEmpty, let t = Tool.allCases.first(where: { $0.key == ch }) { model.tool = t; return }
        if mods.isEmpty, let n = Int(ch), (1...EditorModel.palette.count).contains(n) { model.pick(color: n - 1); return }
        if mods.isEmpty, ch == "[" || ch == "]" { model.pick(level: min(max(model.level + (ch == "]" ? 1 : -1), 0), 2)); return }
        super.keyDown(with: event)
    }

    private func stepFrame(_ n: Double) { if let c = model.clip { c.seek(c.time + n * c.step) } }
    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        let marks = model.selectedMarks
        guard !marks.isEmpty else { return }
        model.checkpoint()
        for var m in marks { m.move(by: CGPoint(x: dx, y: dy)); model.update(m) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { model.readout.color = model.renderer.color(at: pixel(event)) }
    override func mouseExited(with event: NSEvent) { model.readout.color = nil }
    private func copyColor() {
        guard let hex = model.readout.color?.hex else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
        Toast.show("\(hex) copied to clipboard", over: window)
    }

    /// Marks copied here come back as marks; anything else is a picture.
    @objc func paste(_ sender: Any?) { if !model.pasteMarks() { pastePicture() } }
    @objc func duplicate(_ sender: Any?) { model.duplicateSelected() }
    @objc func cut(_ sender: Any?) {
        guard !model.selectedMarks.isEmpty else { return }
        EditorModel.pasteboard.clearContents()
        model.rememberMarks()
        model.deleteSelected()
    }
    override func selectAll(_ sender: Any?) {
        model.tool = .select
        model.selection = Set(model.visibleMarks.filter { !$0.locked }.map(\.id))
    }
    func pastePicture() {
        guard let data = EditorModel.pasteboard.data(forType: .png) ?? EditorModel.pasteboard.data(forType: .tiff),
              let rep = NSBitmapImageRep(data: data), let cg = rep.cgImage else { model.status = "No picture on the clipboard"; return }
        model.add(cg, scale: max(1, CGFloat(rep.pixelsWide) / max(rep.size.width, 1)), below: false)
    }
    @objc func undo(_ sender: Any?) { model.undo() }
    @objc func redo(_ sender: Any?) { model.redo() }
    @objc func copy(_ sender: Any?) { model.onCopy() }
    @objc func delete(_ sender: Any?) { model.deleteSelected() }
}
