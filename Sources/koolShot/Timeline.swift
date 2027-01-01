import AppKit
import Combine

/// Under a video: play, scrub, trim the ends, and choose when each mark shows.
final class TimelineView: NSView {
    private static let row: CGFloat = 38
    /// Taller by a row for each sound.
    static func height(_ clip: Clip) -> CGFloat { 126 + CGFloat(clip.sounds.count) * row }
    private var foot: CGFloat { 76 + CGFloat(clip.sounds.count) * Self.row }
    private(set) var rows: [SoundRow] = []
    private enum Drag { case none, scrub, trim(Bool), cut(Int, Bool), edge(Bool, Annotation), slide(Double, Annotation), sound(Int, Bool) }
    private let model: EditorModel, clip: Clip
    private let playButton = NSButton(), whole = NSButton(title: "Whole video", target: nil, action: nil)
    private let label = NSTextField(labelWithString: "")
    private let save = NSButton(title: "", target: nil, action: nil), full = NSButton(title: "Show Full Length", target: nil, action: nil), reveal = NSButton(title: "Show in Finder", target: nil, action: nil)
    /// For the saved file: hand it to another app, put it on the clipboard, or drag it out.
    let cutButton = NSButton(title: "Cut Out", target: nil, action: nil)
    let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    let share = NSButton(title: "Share…", target: nil, action: nil), copyFile = NSButton(title: "Copy Video", target: nil, action: nil), dragFile = FileDragView()
    private let info = NSTextField(labelWithString: "")
    private var drag = Drag.none, moved = false
    /// The stretch of video on show. After saving a trimmed video, that's just what was kept.
    private(set) var shown: ClosedRange<Double>
    private var savedFile: URL?, savedRevision = -1, savedSize = ""
    /// Nil when not saving.
    var progress: Double? { didSet { refresh() } }
    private var watch: AnyCancellable?
    /// Finishes any typing before the picture moves on.
    var beforeMove: () -> Void = {}
    var onShare: () -> Void = {}

    init(model: EditorModel, clip: Clip) {
        self.model = model; self.clip = clip
        shown = 0...clip.duration
        super.init(frame: CGRect(x: 0, y: 0, width: 960, height: Self.height(clip)))
        playButton.isBordered = false; playButton.target = self; playButton.action = #selector(togglePlay)
        playButton.toolTip = "Play or pause (Space)"
        whole.bezelStyle = .rounded; whole.controlSize = .small; whole.font = .systemFont(ofSize: 11)
        whole.target = self; whole.action = #selector(showWhole)
        whole.toolTip = "Show the selected marks from start to finish"
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium); label.textColor = .secondaryLabelColor
        info.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        info.lineBreakMode = .byTruncatingMiddle
        for (b, a) in [(cancel, #selector(cancelVideo)), (full, #selector(showFull)), (reveal, #selector(showFile)), (share, #selector(shareVideo)), (copyFile, #selector(copySaved))] { b.bezelStyle = .rounded; b.target = self; b.action = a }
        share.toolTip = "Save this video and share it with Messages, Mail, AirDrop and more"
        copyFile.toolTip = "Copy the saved video, to paste into Slack, Teams, a chat or a folder"
        dragFile.toolTip = "Drag this to drop the saved video into another app"
        cancel.toolTip = "Close without saving (⌘W)"
        [cancel, share, copyFile, dragFile].forEach(addSubview)
        cutButton.bezelStyle = .rounded; cutButton.controlSize = .small; cutButton.target = self; cutButton.action = #selector(cutHere)
        cutButton.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil); cutButton.imagePosition = .imageLeading
        cutButton.toolTip = "Cut a part out of the video around the playhead. Drag the ends of the striped part to change it; click its ✕ to bring it back."
        addSubview(cutButton)
        full.toolTip = "Bring the trimmed parts back into view, so you can change where it's cut"
        save.isBordered = false; save.wantsLayer = true; save.layer?.cornerRadius = 8
        save.target = self; save.action = #selector(saveVideo)
        save.toolTip = "Save with markup (⌘S)"
        [playButton, whole, label, info, full, reveal, save].forEach(addSubview)
        rows = clip.sounds.enumerated().map { i, s in SoundRow(i, s, model) }
        rows.forEach { $0.views.forEach(addSubview) }
        clip.onSounds = { [weak self] in self?.needsDisplay = true }
        watch = model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func layout() {
        super.layout()
        playButton.frame = CGRect(x: 12, y: 6, width: 34, height: 30)
        label.frame = CGRect(x: 12, y: 44, width: 104, height: 16)
        whole.frame = CGRect(x: bounds.width - 104, y: 40, width: 94, height: 22)
        cutButton.frame = CGRect(x: bounds.width - 110, y: 9, width: 100, height: 24)
        save.frame = CGRect(x: bounds.width - 212, y: foot + 6, width: 200, height: 36)
        var right = save.frame.minX - 12
        // In a narrow window the least needed buttons give up their place.
        var room = right - 14 - 84 - 90
        func fits(_ v: NSView, _ w: CGFloat) -> Bool { guard !v.isHidden, w + 6 <= room else { return false }; room -= w + 6; return true }
        let roomy = [(full as NSView, 134.0), (copyFile, 104), (dragFile, 30), (reveal, 124)].filter { fits($0.0, $0.1) }.map(\.0)
        for v in [full, copyFile, dragFile, reveal] as [NSView] where !roomy.contains(v) { v.frame = .zero }
        for (b, w) in [(cancel, 84.0), (share, 84), (copyFile, 104), (reveal, 124), (full, 134)] where b === cancel || b === share || roomy.contains(b) { b.frame = CGRect(x: right - w, y: foot + 10, width: w, height: 28); right -= w + 6 }
        if roomy.contains(dragFile) { dragFile.frame = CGRect(x: right - 30, y: foot + 10, width: 30, height: 28); right -= 36 }
        info.frame = CGRect(x: 14, y: foot + 15, width: max(0, right - 22), height: 18)
        for (i, r) in rows.enumerated() { r.place(lane(i), width: bounds.width) }
    }
    var isTrimmed: Bool { model.kept.lowerBound > 0.001 || model.kept.upperBound < clip.duration - 0.001 }
    private var isCollapsed: Bool { shown != 0...clip.duration }
    var saveTitle: String { progress.map { "Saving… \(Int($0 * 100))%" } ?? (isTrimmed ? "Save Trimmed Video" : "Save Video") }
    var message: String {
        let k = model.kept, length = Clip.stamp(model.savedLength, tenths: true)
        if progress != nil { return "Saving \(length) of video" }
        if let savedFile, savedRevision == model.revision { return "✓ Saved, \(length) long, \(savedSize): \(savedFile.lastPathComponent)" }
        if !k.contains(clip.time) || model.cuts.contains(where: { clip.time > $0.lowerBound && clip.time < $0.upperBound }) { return "This part is cut and won't be saved" }
        return isTrimmed || !model.cuts.isEmpty ? "✂ New length \(length), was \(Clip.stamp(clip.duration, tenths: true))" : "Drag the orange ends to trim"
    }
    /// Called once the file is written: the timeline becomes the video that was saved.
    func didSave(_ url: URL) {
        savedFile = url; savedRevision = model.revision
        savedSize = VideoPlan.bytes(Double((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0))
        shown = model.kept
        if !shown.contains(clip.time) { clip.seek(shown.lowerBound) }
        refresh()
    }
    @objc private func showFull() { shown = 0...clip.duration; refresh() }
    /// The saved file, while it still matches what's in the editor.
    var savedNow: URL? { savedFile.flatMap { savedRevision == model.revision && FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } }
    @objc private func shareVideo() { onShare() }
    @objc func copySaved() {
        guard let u = savedNow else { return }
        let pb = EditorModel.pasteboard
        pb.clearContents()
        // The Mac can accept the copy and still put nothing there, so look.
        let ok = pb.writeObjects([u as NSURL]) && pb.types?.contains(.fileURL) == true
        model.status = ok ? "" : "Couldn't copy the video. Drag it from Finder instead."
        if ok { Toast.show("Video copied to clipboard", over: window) }
    }
    @objc func cutHere() {
        beforeMove(); clip.pause()
        model.status = model.cutHere() ? "Drag the ends of the striped part. Its ✕ brings it back." : "There's no room to cut here"
        refresh()
    }
    /// Where each cut is drawn, and its ✕ when there's room for one.
    func cutBands() -> [(rect: CGRect, close: CGRect?)] {
        model.cuts.map { c in
            let r = CGRect(x: x(c.lowerBound), y: track.minY - 2, width: x(c.upperBound) - x(c.lowerBound), height: track.height + 4)
            return (r, r.width >= 22 ? CGRect(x: r.midX - 7, y: r.midY - 7, width: 14, height: 14) : nil)
        }
    }
    @objc private func showFile() { if let savedFile { NSWorkspace.shared.activateFileViewerSelecting([savedFile]) } }
    @objc private func cancelVideo() { model.onCancel() }
    @objc private func saveVideo() { model.onSave() }

    func refresh() {
        // Undoing a trim brings the rest back into view.
        if model.kept.lowerBound < shown.lowerBound - 0.001 || model.kept.upperBound > shown.upperBound + 0.001 { shown = 0...clip.duration }
        let saved = savedFile != nil && savedRevision == model.revision && progress == nil
        full.isHidden = !isCollapsed; reveal.isHidden = !saved
        share.isEnabled = progress == nil; cancel.isEnabled = progress == nil
        for v in [copyFile, dragFile] as [NSView] { v.isHidden = !saved }
        dragFile.file = saved ? savedFile : nil
        needsLayout = true
        info.stringValue = message
        info.textColor = saved ? .systemGreen : model.kept.contains(clip.time) && isTrimmed ? .labelColor : .secondaryLabelColor
        save.attributedTitle = NSAttributedString(string: saveTitle, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: progress == nil ? ToolbarPrefs.shared.theme.onAccent : .white])
        save.layer?.backgroundColor = (progress == nil ? NSColor(ToolbarPrefs.shared.theme.accent) : .systemGray).cgColor
        save.isEnabled = progress == nil
        clip.hear(model.state.sounds, kept: model.kept)
        clip.skips = model.cuts
        rows.forEach { $0.refresh() }
        needsLayout = true
        playButton.image = NSImage(systemSymbolName: clip.playing ? "pause.fill" : "play.fill", accessibilityDescription: clip.playing ? "Pause" : "Play")?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .medium))
        label.stringValue = "\(Clip.stamp(max(0, clip.time - shown.lowerBound), tenths: true)) / \(Clip.stamp(length, tenths: true))"
        whole.isHidden = !model.selectedMarks.contains { $0.span != nil }
        needsDisplay = true
    }
    @objc func togglePlay() { beforeMove(); if clip.playing { clip.pause() } else { clip.play(model.kept) } }
    @objc private func showWhole() {
        model.checkpoint()
        for var m in model.selectedMarks { m.span = nil; model.update(m) }
    }

    // MARK: Layout

    var track: CGRect { CGRect(x: 134, y: 10, width: max(50, bounds.width - 134 - 124), height: 22) }
    private var length: Double { shown.upperBound - shown.lowerBound }
    func x(_ t: Double) -> CGFloat { track.minX + track.width * (min(max(t, shown.lowerBound), shown.upperBound) - shown.lowerBound) / length }
    private func time(_ x: CGFloat) -> Double { shown.lowerBound + min(max(Double((x - track.minX) / track.width), 0), 1) * length }
    /// One thin bar per mark, sharing three rows.
    func bars() -> [(mark: Annotation, rect: CGRect)] {
        model.state.marks.enumerated().compactMap { i, m in
            let s = m.span ?? 0...clip.duration
            guard s.overlaps(shown) else { return nil }
            return (m, CGRect(x: x(s.lowerBound), y: 40 + CGFloat(i % 3) * 11, width: max(6, x(s.upperBound) - x(s.lowerBound)), height: 8))
        }
    }

    /// Where a sound is drawn.
    func lane(_ i: Int) -> CGRect { CGRect(x: track.minX, y: 80 + CGFloat(i) * Self.row, width: track.width, height: Self.row - 6) }
    /// The part of a sound that's heard, as drawn.
    func soundBar(_ i: Int) -> CGRect {
        let s = model.state.sounds[i].span ?? 0...clip.duration, l = lane(i)
        return CGRect(x: x(s.lowerBound), y: l.minY, width: x(s.upperBound) - x(s.lowerBound), height: l.height)
    }
    private func drawSound(_ i: Int, _ ctx: CGContext) {
        let l = lane(i), bar = soundBar(i), edit = model.state.sounds[i], peaks = clip.sounds[i].peaks, per = Double(SoundTrack.perSecond)
        ctx.setFillColor(NSColor.labelColor.withAlphaComponent(0.05).cgColor); ctx.fill(l)
        let color = edit.isHeard ? NSColor.systemTeal : .systemGray
        ctx.setFillColor(color.withAlphaComponent(0.16).cgColor); ctx.fill(bar)
        let quiet = CGMutablePath(), loud = CGMutablePath()
        for px in stride(from: l.minX, to: l.maxX, by: 2) {
            let t = time(px), a = Int(t * per), b = max(a + 1, Int(time(px + 2) * per))
            guard a < peaks.count else { continue }
            let p = Double(peaks[a..<min(b, peaks.count)].max() ?? 0), k = edit.level(at: t, kept: model.kept)
            // Grey where it won't be heard, at its recorded loudness.
            let h = max(1, min(1, (k > 0 ? p * k : p).squareRoot()) * (l.height - 4))
            (k > 0 ? loud : quiet).addRect(CGRect(x: px, y: l.midY - h / 2, width: 1.4, height: h))
        }
        ctx.setFillColor(NSColor.labelColor.withAlphaComponent(0.22).cgColor); ctx.addPath(quiet); ctx.fillPath()
        ctx.setFillColor(color.cgColor); ctx.addPath(loud); ctx.fillPath()
        for h in [CGRect(x: bar.minX, y: l.minY, width: 5, height: l.height), CGRect(x: bar.maxX - 5, y: l.minY, width: 5, height: l.height)] {
            ctx.setFillColor(color.cgColor); ctx.addPath(CGPath(roundedRect: h, cornerWidth: 2, cornerHeight: 2, transform: nil)); ctx.fillPath()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        NSColor.separatorColor.setFill(); CGRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        let keep = CGRect(x: x(model.kept.lowerBound), y: track.minY, width: x(model.kept.upperBound) - x(model.kept.lowerBound), height: track.height)
        func pill(_ r: CGRect, _ c: NSColor, _ radius: CGFloat = 4) {
            ctx.setFillColor(c.cgColor)
            let k = min(radius, r.width / 2, r.height / 2)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)); ctx.fillPath()
        }
        pill(track, NSColor.labelColor.withAlphaComponent(0.06))
        // What's been cut is struck through, so what's left stands out.
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: track, cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.clip()
        ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.22).cgColor); ctx.setLineWidth(1)
        for x in stride(from: track.minX - track.height, to: track.maxX, by: 7) {
            ctx.move(to: CGPoint(x: x, y: track.maxY)); ctx.addLine(to: CGPoint(x: x + track.height, y: track.minY))
        }
        ctx.strokePath()
        ctx.restoreGState()
        NSColor.windowBackgroundColor.setFill(); keep.fill()
        pill(keep, NSColor.systemOrange.withAlphaComponent(0.35), 0)
        pill(CGRect(x: keep.minX - 4, y: keep.minY - 2, width: keep.width + 8, height: 2), .systemOrange, 0)
        pill(CGRect(x: keep.minX - 4, y: keep.maxY, width: keep.width + 8, height: 2), .systemOrange, 0)
        // Parts cut out of the middle: struck through in red, with an end to drag on each side.
        for (r, close) in cutBands() {
            ctx.saveGState()
            ctx.clip(to: r)
            NSColor.windowBackgroundColor.setFill(); r.fill()
            ctx.setFillColor(NSColor.systemRed.withAlphaComponent(0.12).cgColor); ctx.fill(r)
            ctx.setStrokeColor(NSColor.systemRed.withAlphaComponent(0.6).cgColor); ctx.setLineWidth(1)
            for x in stride(from: r.minX - r.height, to: r.maxX, by: 6) { ctx.move(to: CGPoint(x: x, y: r.maxY)); ctx.addLine(to: CGPoint(x: x + r.height, y: r.minY)) }
            ctx.strokePath()
            ctx.restoreGState()
            pill(CGRect(x: r.minX - 1.5, y: r.minY, width: 3, height: r.height), .systemRed, 1)
            pill(CGRect(x: r.maxX - 1.5, y: r.minY, width: 3, height: r.height), .systemRed, 1)
            if let close {
                ctx.setFillColor(NSColor.systemRed.cgColor); ctx.fillEllipse(in: close)
                ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1.5)
                let q = close.insetBy(dx: 4.5, dy: 4.5)
                ctx.move(to: q.origin); ctx.addLine(to: CGPoint(x: q.maxX, y: q.maxY)); ctx.move(to: CGPoint(x: q.minX, y: q.maxY)); ctx.addLine(to: CGPoint(x: q.maxX, y: q.minY)); ctx.strokePath()
            }
        }
        if (isTrimmed || isCollapsed) && model.cuts.isEmpty {
            let t = Clip.stamp(model.kept.upperBound - model.kept.lowerBound, tenths: true) as NSString
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.labelColor]
            let z = t.size(withAttributes: a)
            if keep.width > z.width + 12 { t.draw(at: CGPoint(x: keep.midX - z.width / 2, y: keep.midY - z.height / 2), withAttributes: a) }
        }
        NSColor.separatorColor.setFill(); CGRect(x: 0, y: 75, width: bounds.width, height: 1).fill()
        if !rows.isEmpty { CGRect(x: 0, y: foot - 1, width: bounds.width, height: 1).fill() }
        clip.sounds.indices.forEach { drawSound($0, ctx) }
        for r in [CGRect(x: keep.minX - 9, y: keep.minY - 2, width: 9, height: keep.height + 4), CGRect(x: keep.maxX, y: keep.minY - 2, width: 9, height: keep.height + 4)] {
            pill(r, .systemOrange, 3)
            pill(CGRect(x: r.midX - 0.75, y: r.midY - 5, width: 1.5, height: 10), .white, 1)
        }
        for (m, r) in bars() {
            let on = model.selection.contains(m.id)
            let c = m.tool == .camera ? NSColor.systemTeal : [.blur, .spotlight, .image].contains(m.tool) ? NSColor.systemGray : m.color
            pill(r, c.withAlphaComponent(on ? 1 : 0.55))
            ctx.setStrokeColor((on ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.25)).cgColor)
            ctx.setLineWidth(on ? 2 : 1)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: min(4, r.width / 2), cornerHeight: 4, transform: nil)); ctx.strokePath()
        }
        let p = x(clip.time)
        pill(CGRect(x: p - 1, y: 4, width: 2, height: foot - 8), .labelColor, 1)
        ctx.setFillColor(NSColor.labelColor.cgColor); ctx.fillEllipse(in: CGRect(x: p - 5, y: 1, width: 10, height: 10))
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        beforeMove()
        let p = convert(event.locationInWindow, from: nil), all = bars()
        moved = false
        if track.insetBy(dx: -14, dy: -8).contains(p) {
            // The trim handles sit outside the kept part, so they never cover the playhead.
            if (-13 ... -1).contains(p.x - x(model.kept.lowerBound)) { drag = .trim(true); return }
            if (1...13).contains(p.x - x(model.kept.upperBound)) { drag = .trim(false); return }
            for (i, band) in cutBands().enumerated() {
                if let close = band.close, close.insetBy(dx: -3, dy: -3).contains(p) { model.removeCut(i); model.status = "The part is back"; refresh(); return }
                if abs(p.x - band.rect.minX) <= 5 { drag = .cut(i, true); return }
                if abs(p.x - band.rect.maxX) <= 5 { drag = .cut(i, false); return }
            }
            drag = .scrub; clip.seek(time(p.x)); return
        }
        if let i = clip.sounds.indices.first(where: { lane($0).insetBy(dx: -8, dy: 0).contains(p) }) {
            let bar = soundBar(i), near = min(10, bar.width / 3)
            if abs(p.x - bar.minX) <= near { drag = .sound(i, true) } else if abs(p.x - bar.maxX) <= near { drag = .sound(i, false) } else { drag = .scrub; clip.seek(time(p.x)) }
            return
        }
        // The selected bar first, then the one drawn on top.
        let hit = all.filter { $0.rect.insetBy(dx: -5, dy: -2).contains(p) }
        guard let (m, r) = hit.last(where: { model.selection.contains($0.mark.id) }) ?? hit.last else { model.selected = nil; return }
        let s = m.span ?? 0...clip.duration
        if !s.contains(clip.time) { clip.seek(s.lowerBound) } else { clip.pause() }
        model.tool = .select
        model.selected = m.id
        let near = min(6, r.width / 3)
        drag = p.x <= r.minX + near ? .edge(true, m) : p.x >= r.maxX - near ? .edge(false, m) : .slide(time(p.x), m)
    }
    override func mouseDragged(with event: NSEvent) {
        let t = time(convert(event.locationInWindow, from: nil).x), least = min(0.2, clip.duration)
        func first() { if !moved { model.checkpoint(); moved = true } }
        switch drag {
        case .none: break
        case .scrub: clip.seek(t)
        case .trim(let start):
            first()
            let k = model.kept
            let r = start ? min(t, k.upperBound - least)...k.upperBound : k.lowerBound...max(t, k.lowerBound + least)
            model.setTrim(r)
            clip.seek(start ? r.lowerBound : r.upperBound)
        case .cut(let i, let start):
            let all = model.cuts
            guard all.indices.contains(i) else { break }
            first()
            // Between its neighbours, or the ends of what's kept.
            let c = all[i], low = (i > 0 ? all[i - 1].upperBound : model.kept.lowerBound) + Cuts.least, high = (i + 1 < all.count ? all[i + 1].lowerBound : model.kept.upperBound) - Cuts.least
            let r = start ? min(max(t, low), c.upperBound - Cuts.least)...c.upperBound : c.lowerBound...max(min(t, high), c.lowerBound + Cuts.least)
            model.setCut(i, r)
            clip.seek(start ? r.lowerBound : r.upperBound)
        case .sound(let i, let start):
            first()
            let s = model.state.sounds[i].span ?? 0...clip.duration
            let new = start ? max(0, min(t, s.upperBound - least))...s.upperBound : s.lowerBound...min(clip.duration, max(t, s.lowerBound + least))
            model.setSound(i) { $0.span = new == 0...clip.duration ? nil : new }
            clip.seek(start ? new.lowerBound : new.upperBound)
        case .edge(let start, var m):
            first()
            let s = m.span ?? 0...clip.duration
            m.span = start ? max(0, min(t, s.upperBound - least))...s.upperBound : s.lowerBound...min(clip.duration, max(t, s.lowerBound + least))
            model.update(m)
            clip.seek(start ? m.span!.lowerBound : m.span!.upperBound) // see what's there as it moves
        case .slide(let from, var m):
            guard let s = m.span, moved || abs(x(t) - x(from)) > 2 else { return }
            first()
            let d = min(max(t - from, -s.lowerBound), clip.duration - s.upperBound)
            m.span = (s.lowerBound + d)...(s.upperBound + d)
            model.update(m)
            if !m.span!.contains(clip.time) { clip.seek(d < 0 ? m.span!.upperBound : m.span!.lowerBound) }
        }
        refresh()
    }
    override func mouseUp(with event: NSEvent) { drag = .none; refresh() }
}

/// The controls beside a sound: mute, its name with more choices, and how loud it is.
@MainActor
final class SoundRow: NSObject {
    private let i: Int, model: EditorModel, sound: SoundTrack
    private var name: String { sound.name }
    let mute = NSButton(), more = NSPopUpButton(frame: .zero, pullsDown: true), volume = NSSlider(value: 1, minValue: 0, maxValue: SoundEdit.loudest, target: nil, action: nil)
    private let percent = NSTextField(labelWithString: "")
    private var sliding = false
    var views: [NSView] { [mute, more, volume, percent] }
    private var edit: SoundEdit { model.state.sounds[i] }

    init(_ i: Int, _ sound: SoundTrack, _ model: EditorModel) {
        self.i = i; self.model = model; self.sound = sound
        super.init()
        mute.isBordered = false; mute.target = self; mute.action = #selector(toggleMute)
        more.isBordered = false; more.font = .systemFont(ofSize: 11, weight: .medium); more.controlSize = .small
        more.autoenablesItems = false
        volume.controlSize = .small; volume.target = self; volume.action = #selector(slide)
        percent.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular); percent.textColor = .secondaryLabelColor; percent.alignment = .right
        more.addItem(withTitle: name)
        for (t, a) in [("Fade In", #selector(fadeIn)), ("Fade Out", #selector(fadeOut)), ("Swap Microphone and Computer", #selector(swap)), ("Reset", #selector(reset))] {
            if t.hasPrefix("Swap"), !["Microphone", "Computer"].contains(name) || model.clip?.sounds.count != 2 { continue }
            if t == "Reset" { more.menu?.addItem(.separator()) }
            let m = NSMenuItem(title: t, action: a, keyEquivalent: "")
            m.target = self
            more.menu?.addItem(m)
        }
    }
    func place(_ l: CGRect, width: CGFloat) {
        mute.frame = CGRect(x: 8, y: l.midY - 12, width: 26, height: 24)
        more.frame = CGRect(x: 32, y: l.midY - 11, width: 98, height: 22)
        volume.frame = CGRect(x: l.maxX + 10, y: l.midY - 10, width: 72, height: 20)
        percent.frame = CGRect(x: l.maxX + 80, y: l.midY - 7, width: 36, height: 14)
    }
    func refresh() {
        more.item(at: 0)?.title = name
        more.toolTip = "More for \(name.lowercased())"
        volume.setAccessibilityLabel("\(name) volume")
        let e = edit, says = "\(e.muted ? "Unmute" : "Mute") \(name.lowercased())"
        mute.image = NSImage(systemSymbolName: e.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", accessibilityDescription: says)
        mute.contentTintColor = e.muted ? .systemRed : .labelColor
        mute.toolTip = says; mute.setAccessibilityLabel(says)
        if volume.doubleValue != e.volume { volume.doubleValue = e.volume }
        volume.isEnabled = !e.muted
        percent.stringValue = "\(Int((e.volume * 100).rounded()))%"
        volume.toolTip = "Volume: \(percent.stringValue)"
        more.menu?.item(withTitle: "Fade In")?.state = e.fadeIn ? .on : .off
        more.menu?.item(withTitle: "Fade Out")?.state = e.fadeOut ? .on : .off
        more.menu?.item(withTitle: "Reset")?.isEnabled = e != SoundEdit()
    }
    private func change(_ body: (inout SoundEdit) -> Void) { model.checkpoint(); model.setSound(i, body) }
    @objc func toggleMute() { change { $0.muted.toggle() } }
    @objc func fadeIn() { change { $0.fadeIn.toggle() } }
    @objc func fadeOut() { change { $0.fadeOut.toggle() } }
    /// Only the names were the wrong way round, so nothing about the sound changes.
    @objc func swap() {
        for s in model.clip?.sounds ?? [] { s.name = s.name == "Microphone" ? "Computer" : "Microphone" }
        model.objectWillChange.send()
    }
    @objc func reset() { change { $0 = SoundEdit() } }
    /// A whole drag is one undo step.
    @objc func slide() {
        var v = volume.doubleValue
        if abs(v - 1) < 0.05 { v = 1 } // easy to get back to normal
        if !sliding { model.checkpoint() }
        sliding = [.leftMouseDown, .leftMouseDragged].contains(NSApp.currentEvent?.type)
        model.setSound(i) { $0.volume = v }
    }
}

/// A handle that drags a finished file into Finder, Mail or a chat.
final class FileDragView: NSView, NSDraggingSource {
    var file: URL?
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 30, height: 28))
        let icon = NSImageView(image: NSImage(systemSymbolName: "square.and.arrow.up.on.square", accessibilityDescription: "Drag the video out")!)
        icon.frame = bounds; icon.autoresizingMask = [.width, .height]
        icon.unregisterDraggedTypes()
        addSubview(icon)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        let p = convert(event.locationInWindow, from: nil), icon = NSWorkspace.shared.icon(forFile: file.path)
        item.setDraggingFrame(CGRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
}
