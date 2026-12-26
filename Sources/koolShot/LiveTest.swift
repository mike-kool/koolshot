#if !STORE || CHECKS
import AppKit
import AVFoundation
import SwiftUI

/// Drawing while recording, and the layers list. No screen is recorded: the drawing sheet is made off screen with a clock the checks turn by hand.
extension SelfTest {
    private static func event(_ v: NSView, _ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: v.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: v.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    private static func stroke(_ v: NSView, _ a: CGPoint, _ b: CGPoint) {
        v.mouseDown(with: event(v, .leftMouseDown, a)); v.mouseDragged(with: event(v, .leftMouseDragged, b)); v.mouseUp(with: event(v, .leftMouseUp, b))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    private static func esc(_ v: NSView) {
        v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: v.window?.windowNumber ?? 0, context: nil,
                                         characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    static func liveChecks(_ output: URL, _ movie: URL) {
        guard let screen = NSScreen.main else { return }
        var now = 100.0
        let live = LiveDraw(px: CGSize(width: 800, height: 600), scale: 2, area: CGRect(x: 200, y: 200, width: 400, height: 300), on: screen, clock: { now }, stay: 5, shown: false)
        let m = live.model, c = live.canvas
        check(m.tool == .select && live.sheet.ignoresMouseEvents, "the drawing sheet starts by letting the mouse through to the app")
        check(c.frame.size == CGSize(width: 400, height: 300) && live.sheet.frame == CGRect(x: 200, y: 200, width: 400, height: 300), "the sheet covers the recorded area exactly")
        check(!LiveDraw.tools.contains(.select) && !LiveDraw.tools.contains(.crop) && LiveDraw.tools.contains(.arrow) && LiveDraw.tools.contains(.text) && LiveDraw.tools.count == Tool.buttons.count - 5, "the floating toolbar has every tool that works on a live screen")
        m.tool = .arrow
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        check(!live.sheet.ignoresMouseEvents, "picking a tool makes the mouse draw")
        stroke(c, CGPoint(x: 50, y: 50), CGPoint(x: 200, y: 150))
        let first = m.state.marks.first
        check(m.state.marks.count == 1 && first?.tool == .arrow && first?.points == [CGPoint(x: 100, y: 100), CGPoint(x: 400, y: 300)], "a drawing is kept in the recording's own pixels")
        check(first?.span?.lowerBound == 100 && (first?.span?.upperBound ?? 0) >= EditorModel.open, "it's timed from the moment it was begun")
        now = 101; live.tick()
        check(m.state.marks.first?.span == 100...106, "once the mouse is let go it stays for the chosen time")
        if let v = live.bar.contentView { v.layoutSubtreeIfNeeded(); v.display(); snapshot(v, output.appendingPathComponent("live-toolbar.png")) }
        snapshot(c, output.appendingPathComponent("live-sheet.png"))
        now = 105.9; live.tick(); let late = m.visibleMarks.count
        now = 106.1; live.tick()
        check(late == 1 && m.visibleMarks.isEmpty && m.selection.isEmpty, "then it leaves the screen")
        now = 110; m.tool = .rect
        stroke(c, CGPoint(x: 220, y: 40), CGPoint(x: 380, y: 140))
        now = 111; m.clearLive(); live.tick()
        check(m.state.marks.count == 2 && m.state.marks[1].span == 110...110.99 && m.visibleMarks.isEmpty, "the eraser clears the screen and keeps the drawing up to that moment")
        now = 120; m.tool = .pen
        stroke(c, CGPoint(x: 30, y: 200), CGPoint(x: 90, y: 260))
        m.undo()
        check(m.state.marks.count == 2, "undo takes back the last drawing")
        m.tool = .oval; m.selected = nil; esc(c)
        check(m.tool == .select && live.sheet.ignoresMouseEvents, "Esc goes back to using the app")
        let got = LiveDraw.timed(live.finish(), from: 99.5)
        check(got.count == 2 && got[0].span == 0.5...6.5 && got[1].span.map { abs($0.lowerBound - 10.5) < 0.001 && abs($0.upperBound - 11.49) < 0.001 } == true, "drawings are timed from the recording's first frame")

        // In the editor they are ordinary marks, listed as layers.
        guard let (clip, frame) = waitFor(40, { try await Clip.load(movie, owned: false) }) else { check(false, "a recording loads"); return }
        let e = EditorWindowController(image: frame, scale: 2, screen: nil, clip: clip), em = e.model
        var early = got[0]; early.id = UUID(); early.span = -3...(-1)
        var after = got[0]; after.id = UUID(); after.span = (clip.duration + 1)...(clip.duration + 2)
        // The second one was drawn ten seconds in, past the end of this short video: that one is left out.
        em.addRecorded(got + [early, after])
        check(em.state.marks.count == 1 && em.state.marks[0].span == 0.5...clip.duration && !em.canUndo, "drawings arrive with the recording, cut to its length, with nothing to undo")
        var box = got[1]; box.span = 1...3
        em.addRecorded([box])
        guard em.state.marks.count == 2 else { check(false, "a second drawing arrives"); return }
        let arrow = em.state.marks[0].id, rect = em.state.marks[1].id
        check(em.layers.map(\.id) == [rect, arrow] && em.layers[0].layerName == "Rectangle" && em.layers[1].layerName == "Arrow", "the layers list has the one in front first")
        em.moveLayers(IndexSet(integer: 0), to: 2)
        check(em.state.marks.map(\.id) == [rect, arrow] && em.canUndo, "dragging a row changes what's in front")
        em.undo()
        check(em.state.marks.map(\.id) == [arrow, rect], "and that can be undone")
        clip.seek(2); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let both = em.visibleMarks.count
        em.setHidden(rect, true)
        check(both == 2 && em.visibleMarks.map(\.id) == [arrow] && em.state.marks.count == 2, "a hidden layer isn't drawn, and isn't lost")
        em.setHidden(rect, false)
        let onArrow = CGPoint(x: 250, y: 200)
        let hit = em.topmost(at: onArrow)?.id
        em.setLocked(arrow, true)
        e.canvas.selectAll(nil)
        check(hit == arrow && em.topmost(at: onArrow) == nil && em.selection == [rect], "a locked layer can't be clicked or picked up with the rest")
        let file = Project.file(em.state, scale: 2, media: "media.mp4", video: true)
        let back = (try? JSONEncoder().encode(file)).flatMap { try? JSONDecoder().decode(Project.File.self, from: $0) }
        check(back?.marks.map(\.locked) == [true, nil] && back?.marks.map(\.hidden) == [nil, nil], "a project remembers which layers are locked or hidden")
        em.setLocked(arrow, false)
        clip.seek(3.8); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        em.pickLayer(rect); RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        check(em.selected == rect && abs(clip.time - 1) < 0.1, "picking a layer that's out of view goes to where it shows")
        em.showsLayers = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        check(e.layers?.isHidden == false && abs((e.layers?.frame.width ?? 0) - LayersPanel.width) < 1, "the layers list opens beside the picture")
        if let v = e.window?.contentView { v.layoutSubtreeIfNeeded(); snapshot(v, output.appendingPathComponent("layers-window.png")) }
        em.showsLayers = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(e.layers?.isHidden == true, "and closes again")
        // Sharing a saved video: the buttons appear with the saved file, and Copy Video puts the file itself on the clipboard.
        let was = EditorModel.pasteboard
        let board = NSPasteboard.withUniqueName()
        EditorModel.pasteboard = board
        defer { board.releaseGlobally(); EditorModel.pasteboard = was }
        if let t = e.timeline {
            check(!t.share.isHidden && t.share.isEnabled && t.copyFile.isHidden && t.dragFile.isHidden, "Share is there before a video is saved; Copy Video and dragging wait for the file")
            t.layoutSubtreeIfNeeded(); snapshot(t, output.appendingPathComponent("share-unsaved.png"))
            if let v = e.window?.contentView { v.layoutSubtreeIfNeeded(); snapshot(v, output.appendingPathComponent("share-window.png")) }
            // A file koolShot made itself, as a saved video is.
            let made = FileManager.default.temporaryDirectory.appendingPathComponent("koolShot-share-check.mp4")
            try? FileManager.default.removeItem(at: made); try? FileManager.default.copyItem(at: movie, to: made)
            defer { try? FileManager.default.removeItem(at: made) }
            let movie = made
            t.didSave(movie)
            check(!t.share.isHidden && !t.copyFile.isHidden && !t.dragFile.isHidden && t.dragFile.file == movie && t.savedNow == movie, "a saved video can be shared, copied or dragged out")
            t.copySaved()
            let pb = EditorModel.pasteboard
            print("      clipboard types: \(pb.types?.map(\.rawValue) ?? []) text \(pb.string(forType: .fileURL) ?? "none") objects \(pb.readObjects(forClasses: [NSURL.self])?.count ?? -1)")
            let got = pb.string(forType: .fileURL).flatMap { URL(string: $0) }.map { [$0] }
            print("      clipboard: \(got?.first?.path ?? "nothing") want \(movie.path) status \(em.status)")
            check(got?.first?.resolvingSymlinksInPath().path == movie.resolvingSymlinksInPath().path, "Copy Video puts the saved file on the clipboard")
            t.layoutSubtreeIfNeeded(); snapshot(t, output.appendingPathComponent("share-video.png"))
            em.setHidden(rect, true); t.refresh()
            check(t.copyFile.isHidden && t.savedNow == nil, "after a change, the old file is no longer offered")
            // Share on its own: it saves first, asks nothing, and opens the menu with the new file. The window stays, even when Settings closes it after saving.
            let prefs = Prefs.defaults, suite = "koolShot.sharetest", folder = FileManager.default.temporaryDirectory.appendingPathComponent("koolShot-share-folder")
            Prefs.defaults = UserDefaults(suiteName: suite)!
            defer { Prefs.defaults.removePersistentDomain(forName: suite); Prefs.defaults = prefs; try? FileManager.default.removeItem(at: folder) }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? Prefs.screenshots.choose(folder)) != nil, Prefs.folder(video: true).url.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path {
                Prefs.defaults.set(true, forKey: "closeAfterSaving")
                var sent: [URL] = [], closed = false
                let wasClose = e.onClose
                e.onClose = { _ in closed = true }
                e.showShareMenu = { u, _, _ in sent.append(u) }
                func wait(_ n: Int) { let end = Date().addingTimeInterval(120); while (sent.count < n || e.saving), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
                t.share.performClick(nil)
                check(e.saving && !t.share.isEnabled && e.window?.attachedSheet == nil, "Share starts saving at once, without a question")
                wait(1)
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                check(sent.count == 1 && sent.first == t.savedNow && files.count == 1 && sent.first?.pathExtension == "mp4" && !closed, "then opens the share menu with the saved video, and keeps the window open")
                em.onShare(); wait(2)
                check(sent.count == 2 && sent[1] == sent[0] && ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).count == 1, "sharing again from the toolbar uses the same file")
                e.onClose = wasClose
            } else { print("skip  sharing a video: this build can't choose a test folder") }
        }
        e.close()
        let shot = EditorWindowController(image: frame, scale: 2, screen: nil)
        if let u = shot.shareFile(), let rep = NSBitmapImageRep(data: (try? Data(contentsOf: u)) ?? Data()) {
            check(rep.pixelsWide == frame.width && u.pathExtension == (Prefs.jpeg ? "jpg" : "png"), "a screenshot is shared as a picture file with its markup")
            try? FileManager.default.removeItem(at: u)
        } else { check(false, "a screenshot can be shared") }
        shot.close()
    }
}

/// Click rings and key presses shown in a recording.
extension SelfTest {
    static func tapChecks(_ output: URL) {
        func l(_ code: Int, _ base: String, _ f: NSEvent.ModifierFlags = [], _ show: KeyText.Show = .shortcuts) -> String? { KeyText.label(code: code, base: base, flags: f, show: show)?.text }
        check(l(8, "c", .command) == "⌘C" && l(21, "4", [.control, .shift]) == "⌃⇧4" && l(36, "\r", [.command, .option]) == "⌥⌘⏎", "a shortcut is written with its symbols")
        check(l(0, "a") == nil && l(49, " ") == nil && l(36, "\r") == nil && l(0, "a", .shift) == nil, "with shortcuts only, typing isn't shown")
        check(l(53, "") == "Esc" && l(48, "\t") == "⇥" && l(96, "") == "F5", "Esc, Tab and the F keys are shown on their own")
        check(l(0, "a", [], .everything) == "a" && l(0, "a", .shift, .everything) == "A" && l(49, " ", [], .everything) == "Space" && l(51, "", [], .everything) == "⌫", "with everything, typing is shown too")
        var cap = KeyCaption()
        for (i, ch) in ["h", "e", "y"].enumerated() { cap.press(ch, plain: true, at: 10 + Double(i) * 0.2) }
        let word = cap.shown(at: 10.5)
        cap.press("⌘S", plain: false, at: 11)
        let combo = cap.shown(at: 11.1)
        cap.press("x", plain: true, at: 11.2)
        check(word == "hey" && combo == "⌘S" && cap.shown(at: 11.3) == "x" && cap.shown(at: 11.2 + KeyCaption.stays + 0.1) == nil, "typed letters run together, a shortcut stands alone, and both fade")
        cap.press("a", plain: true, at: 20); cap.press("b", plain: true, at: 20 + KeyCaption.stays + 1)
        check(cap.shown(at: 22.5) == "b", "after a pause the words start again")

        var now = 50.0
        let area = CGRect(x: 300, y: 200, width: 480, height: 320)
        let o = TapOverlay(area: area, clicks: true, keys: true, show: .everything, clock: { now }, watching: false)
        check(o.frame == area && o.ignoresMouseEvents, "the overlay covers the recorded area and never takes a click")
        o.click(at: CGPoint(x: 100, y: 100))
        check(o.view.rings.isEmpty, "a click outside the area isn't shown")
        o.click(at: CGPoint(x: 420, y: 330)); now = 50.2
        o.click(at: CGPoint(x: 640, y: 420), right: true)
        o.key(code: 1, base: "s", flags: .command); now = 50.3; o.tick()
        check(o.view.rings.count == 2 && o.view.rings[0].at == CGPoint(x: 120, y: 130) && o.view.words == "⌘S", "clicks and keys inside it are drawn where they happened")
        o.view.display(); snapshot(o.view, output.appendingPathComponent("taps.png"))
        now = 50.6; o.tick(); let one = o.view.rings.count
        now = 52.5; o.tick()
        check(one == 1 && o.view.rings.isEmpty && o.view.words == nil, "rings and keys fade away")
        o.finish()
        check(!Prefs.showClicks || Prefs.defaults.bool(forKey: "recordClicks"), "clicks and keys are off until turned on")
    }

    /// Zooming in on part of a recording.
    static func zoomChecks(_ output: URL, _ movie: URL) {
        let page = CGRect(x: 0, y: 0, width: 1600, height: 900)
        check(ZoomMove.amount(2...6, at: 1.9) == 0 && ZoomMove.amount(2...6, at: 2) == 0 && abs(ZoomMove.amount(2...6, at: 2.25) - 0.5) < 0.001 && ZoomMove.amount(2...6, at: 4) == 1 && ZoomMove.amount(2...6, at: 6.1) == 0,
              "a zoom moves in over half a second, holds, and moves out")
        check(ZoomMove.amount(2...2.4, at: 2.2) == 1 && ZoomMove.amount(2...2.4, at: 2.1) < 1, "a short zoom still gets all the way in")
        let f = ZoomMove.fitted(CGRect(x: 100, y: 100, width: 400, height: 100), to: page)
        check(f == CGRect(x: 100, y: 37.5, width: 400, height: 225), "the box is widened or heightened to the video's shape around its middle")
        let edge = ZoomMove.fitted(CGRect(x: 1500, y: 850, width: 80, height: 40), to: page), tiny = ZoomMove.fitted(CGRect(x: 800, y: 450, width: 2, height: 2), to: page)
        check(edge.maxX == 1600 && edge.maxY == 900 && edge.width == 200 && tiny.width == 200 && ZoomMove.fitted(page.insetBy(dx: -50, dy: -50), to: page) == page, "it stays inside the video, and never zooms in more than eight times")
        var z = Annotation(tool: .zoom, points: [CGPoint(x: 400, y: 225), CGPoint(x: 1200, y: 675)], color: .systemBlue, level: 1)
        z.span = 1...3
        check(ZoomMove.view([z], page: page, at: 0.5) == nil && ZoomMove.view([z], page: page, at: 2) == CGRect(x: 400, y: 225, width: 800, height: 450), "at its height the view is the box")
        var off = z; off.hidden = true
        check(ZoomMove.view([off], page: page, at: 2) == nil, "a hidden zoom does nothing")

        // In a saved video: the middle of the zoom shows the box filling the picture.
        guard let (clip, frame) = waitFor(40, { try await Clip.load(movie, owned: false) }) else { check(false, "a recording loads"); return }
        let e = EditorWindowController(image: frame, scale: 2, screen: nil, clip: clip), m = e.model
        defer { e.close() }
        let w = CGFloat(frame.width), h = CGFloat(frame.height)
        func grab(_ url: URL, _ t: Double) -> NSBitmapImageRep? {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            return waitFor(40, { try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }).map { NSBitmapImageRep(cgImage: $0) }
        }
        func shade(_ r: NSBitmapImageRep?, _ x: CGFloat, _ y: CGFloat) -> CGFloat {
            guard let r, let c = r.colorAt(x: min(r.pixelsWide - 1, Int(x * CGFloat(r.pixelsWide))), y: min(r.pixelsHigh - 1, Int(y * CGFloat(r.pixelsHigh))))?.usingColorSpace(.sRGB) else { return -1 }
            return (c.redComponent + c.greenComponent + c.blueComponent) / 3
        }
        let plain = output.appendingPathComponent("zoom-plain.mp4"), zoomed = output.appendingPathComponent("zoom-in.mp4")
        _ = waitFor(120, { try await VideoExport.run(clip.asset, state: m.state, scale: 2, step: clip.step, to: plain) { _ in } })
        let before = grab(plain, 2)
        // Find something dark in the picture to zoom in on.
        var spot = CGPoint(x: 0.5, y: 0.5), darkest: CGFloat = 2
        for i in 1..<24 { for j in 1..<24 { let p = CGPoint(x: CGFloat(i) / 24, y: CGFloat(j) / 24), s = shade(before, p.x, p.y); if s >= 0, s < darkest { darkest = s; spot = p } } }
        let box = CGRect(x: spot.x * w - w / 10, y: spot.y * h - h / 10, width: w / 5, height: h / 5)
        m.tool = .zoom
        var mark = Annotation(tool: .zoom, points: [box.origin, CGPoint(x: box.maxX, y: box.maxY)], color: .systemBlue, level: 1)
        mark.span = 1...3
        m.addRecorded([mark])
        check(m.state.marks.count == 1 && m.layers.first?.layerName == "Zoom", "a zoom is a mark like the others, listed among the layers")
        _ = waitFor(120, { try await VideoExport.run(clip.asset, state: m.state, scale: 2, step: clip.step, to: zoomed) { _ in } })
        let mid = grab(zoomed, 2), early = grab(zoomed, 0.5)
        let view = ZoomMove.fitted(box, to: CGRect(x: 0, y: 0, width: w, height: h))
        // Where a point of the picture ends up once zoomed in.
        func moved(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x * w - view.minX) / view.width, y: (p.y * h - view.minY) / view.height) }
        let at = moved(spot), centre = CGPoint(x: view.midX / w, y: view.midY / h)
        print(String(format: "      zoom: darkest %.2f at %.2f,%.2f; zoomed there %.2f; centre before %.2f zoomed centre %.2f; early %.2f vs %.2f", darkest, spot.x, spot.y, shade(mid, at.x, at.y), shade(before, centre.x, centre.y), shade(mid, 0.5, 0.5), shade(early, spot.x, spot.y), darkest))
        check(mid?.pixelsWide == before?.pixelsWide && mid?.pixelsHigh == before?.pixelsHigh, "a zoomed video keeps its size")
        check(abs(shade(mid, at.x, at.y) - darkest) < 0.12 && abs(shade(mid, 0.5, 0.5) - shade(before, centre.x, centre.y)) < 0.12, "in the middle of a zoom the box fills the picture")
        check(abs(shade(early, spot.x, spot.y) - darkest) < 0.08 && abs(shade(early, 0.5, 0.5) - shade(before, 0.5, 0.5)) < 0.08, "before it, the picture is as it was")
        if let cg = mid?.cgImage { try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("zoom-mid.png")) }
        // The guide box is for the editor only.
        clip.seek(2); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        e.canvas.display(); if let v = e.window?.contentView { snapshot(v, output.appendingPathComponent("zoom-editor.png")) }
        let still = m.renderer.export(m.visibleMarks, crop: m.state.crop).map { NSBitmapImageRep(cgImage: $0) }
        check(m.renderer.guides && abs(shade(still, 0.5, 0.5) - shade(NSBitmapImageRep(cgImage: frame), 0.5, 0.5)) < 0.2, "its dashed box shows in the editor and never in a saved picture")
        let shotEditor = EditorWindowController(image: frame, scale: 2, screen: nil)
        check(Tool.buttons.contains(.zoom) && shotEditor.model.clip == nil, "zoom is offered for recordings")
        shotEditor.close()
    }

    /// Cutting a part out of the middle of a recording.
    static func cutChecks(_ output: URL, _ movie: URL) {
        let kept = 1.0...9.0
        check(Cuts.tidy([6...7, 2...3, 2.5...4, 0...1.2, 8.5...12], in: kept) == [1...1.2, 2...4, 6...7, 8.5...9], "cuts are put in order, joined where they overlap, and kept inside the video")
        check(Cuts.segments(kept, [2...4, 6...7]) == [1...2, 4...6, 7...9] && Cuts.length(kept, [2...4, 6...7]) == 5, "what's left is the stretches between them")
        check(Cuts.saved(1.5, kept, [2...4, 6...7]) == 0.5 && Cuts.saved(3, kept, [2...4, 6...7]) == 1 && Cuts.saved(5, kept, [2...4, 6...7]) == 2 && Cuts.saved(9, kept, [2...4, 6...7]) == 5, "a moment of the recording has its place in the saved video")
        check(Cuts.source(0.5, kept, [2...4, 6...7]) == 1.5 && Cuts.source(1, kept, [2...4, 6...7]) == 4 && Cuts.source(3.5, kept, [2...4, 6...7]) == 7.5 && Cuts.source(99, kept, [2...4, 6...7]) == 9, "and the other way round")
        let fresh = Cuts.new(at: 5, in: kept, with: [])
        check(fresh.map { abs(($0.lowerBound + $0.upperBound) / 2 - 5) < 0.001 && abs(($0.upperBound - $0.lowerBound) - 8.0 / 6) < 0.001 } == true && Cuts.new(at: 1, in: kept, with: [])?.lowerBound == 1.2 && Cuts.new(at: 5, in: 0...0.5, with: []) == nil,
              "a new cut is made around the playhead, clear of the ends, and not in a video too short for one")

        guard let (clip, frame) = waitFor(40, { try await Clip.load(movie, owned: false) }) else { check(false, "a recording loads"); return }
        let e = EditorWindowController(image: frame, scale: 2, screen: nil, clip: clip), m = e.model
        defer { e.close() }
        clip.seek(1.5); RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(m.cutHere() && m.cuts.count == 1 && m.canUndo, "Cut Out removes a part around the playhead")
        m.setCut(0, 1...2)
        check(m.cuts == [1...2] && abs(m.savedLength - (clip.duration - 1)) < 0.001, "its ends can be moved, and the video is that much shorter")
        e.timeline?.refresh()
        check(e.timeline?.message == "This part is cut and won't be saved", "with the playhead in a cut, it says so")
        clip.seek(0.5); RunLoop.main.run(until: Date().addingTimeInterval(0.2)); e.timeline?.refresh()
        check(clip.skips == [1...2] && e.timeline?.cutBands().count == 1 && e.timeline?.cutBands().first?.close != nil && e.timeline?.message.hasPrefix("✂ New length") == true, "the timeline shows the cut and plays past it")
        if let t = e.timeline { t.layoutSubtreeIfNeeded(); snapshot(t, output.appendingPathComponent("cut-timeline.png")) }
        let file = Project.file(m.state, scale: 2, media: "media.mp4", video: true)
        let back = (try? JSONEncoder().encode(file)).flatMap { try? JSONDecoder().decode(Project.File.self, from: $0) }
        check(back?.cuts == [[1, 2]], "a project remembers the cuts")
        // A solid box that shows from 2.5 to 3.5 of the recording: a second earlier in the saved video.
        let w = CGFloat(frame.width), h = CGFloat(frame.height)
        var box = Annotation(tool: .rect, points: [CGPoint(x: w * 0.4, y: h * 0.4), CGPoint(x: w * 0.6, y: h * 0.6)], color: .systemRed, level: 1)
        box.fill = .solid; box.span = 2.5...3.5
        m.addRecorded([box])
        let out = output.appendingPathComponent("cut-out.mp4")
        _ = waitFor(120, { try await VideoExport.run(clip.asset, state: m.state, scale: 2, step: clip.step, to: out) { _ in } })
        let made = AVURLAsset(url: out), long = waitFor(40, { try await made.load(.duration).seconds }) ?? 0
        check(abs(long - (clip.duration - 1)) < 0.12, "the saved video leaves the cut part out")
        func red(_ t: Double) -> Bool {
            let g = AVAssetImageGenerator(asset: made)
            g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            guard let i = waitFor(40, { try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }),
                  let c = NSBitmapImageRep(cgImage: i).colorAt(x: i.width / 2, y: i.height / 2)?.usingColorSpace(.sRGB) else { return false }
            return c.redComponent > 0.6 && c.greenComponent < 0.45
        }
        let seen = [0.5, 1.2, 2.0, 2.8].map(red)
        print("      cut: saved \(String(format: "%.2f", long)) s of \(String(format: "%.2f", clip.duration)); box seen at 0.5, 1.2, 2.0, 2.8: \(seen)")
        check(seen == [false, false, true, false], "marks after a cut still show at their own moments")
        let tracks = waitFor(40, { try await made.loadTracks(withMediaType: .video).count }) ?? 0
        check(tracks == 1, "it's an ordinary video")
        m.removeCut(0)
        check(m.cuts.isEmpty && abs(m.savedLength - clip.duration) < 0.001, "its ✕ brings the part back")
        m.undo()
        check(m.cuts == [1...2], "and that can be undone")
    }
}
#endif
