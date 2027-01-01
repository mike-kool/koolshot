#if !STORE || CHECKS
import AppKit
import AVFoundation
import SwiftUI

/// Drives the real editor and overlay with synthetic mouse and key events on a made-up picture.
/// Needs no screen permission: koolShot --selftest <folder>
@MainActor
enum SelfTest {
    private static var failures = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "ok    \(what)" : "FAIL  \(what)"); if !ok { failures += 1 } }
    private static func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

    private static func mouse(_ v: NSView, _ type: NSEvent.EventType, _ p: CGPoint, _ mods: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: v.convert(p, to: nil), modifierFlags: mods, timestamp: 0,
                           windowNumber: v.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    private static func drag(_ v: NSView, _ pts: [CGPoint], _ mods: NSEvent.ModifierFlags = []) {
        v.mouseDown(with: mouse(v, .leftMouseDown, pts[0], mods))
        for p in pts.dropFirst() { v.mouseDragged(with: mouse(v, .leftMouseDragged, p, mods)) }
        v.mouseUp(with: mouse(v, .leftMouseUp, pts.last!, mods))
        settle()
    }
    private static func key(_ v: NSView, _ s: String, _ code: UInt16 = 0) {
        v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: v.window?.windowNumber ?? 0,
                                         context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!)
        settle()
    }
    static func snapshot(_ v: NSView, _ url: URL) {
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
    /// Nil only when the system's text reader fails twice, which is not the same as finding nothing.
    private static func ocr(_ image: CGImage) -> String? {
        for _ in 0..<2 {
            do { return try recognizeText(in: image) } catch { print("      text reader error: \(error.localizedDescription)") }
        }
        return nil
    }
    private static func pixels(_ cg: CGImage) -> NSBitmapImageRep { NSBitmapImageRep(cgImage: cg) }

    /// A fake web page, 900 × 560 points at 2x.
    static func sample() -> CGImage {
        let w = 1800, h = 1120
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        // The website's pictures are made with a more lifelike page: KOOLSHOT_SAMPLE names a 1800 x 1120 picture to use instead.
        if let path = ProcessInfo.processInfo.environment["KOOLSHOT_SAMPLE"], let own = NSImage(contentsOfFile: path) {
            own.draw(in: CGRect(x: 0, y: 0, width: 900, height: 560))
            NSGraphicsContext.restoreGraphicsState()
            return ctx.makeImage()!
        }
        NSColor.white.setFill(); CGRect(x: 0, y: 0, width: 900, height: 560).fill()
        NSColor(white: 0.93, alpha: 1).setFill(); CGRect(x: 0, y: 0, width: 900, height: 56).fill()
        func t(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
            (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.darkGray])
        }
        t("Sample page", 24, 16, 18); t("Order summary", 40, 90, 28)
        for i in 0..<6 { t("Line item \(i + 1): a sentence of ordinary body text to mark up.", 40, 150 + CGFloat(i) * 34, 15) }
        t("Account 1234 5678 9012", 40, 400, 20); t("Total $128.40", 40, 460, 24)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    // MARK: Video. Runs as its own part: KOOLSHOT_TEST=video

    static func waitFor<T>(_ limit: Double = 40, _ body: @escaping () async throws -> T) -> T? {
        var out: T?, over = false
        Task { do { out = try await body() } catch { print("      error: \(error)") }; over = true }
        let end = Date().addingTimeInterval(limit)
        while !over, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return out
    }
    private static func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    /// Four seconds of the fake page, with a square in the corner that gets brighter as time passes.
    static func movie(_ url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let base = sample(), w = base.width, h = base.height
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for i in 0..<120 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, feed.pixelBufferPool!, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!),
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(gray: CGFloat(i) / 120, alpha: 1); c.fill(CGRect(x: w - 100, y: 0, width: 100, height: 100))
            CVPixelBufferUnlockBaseAddress(b!, [])
            feed.append(b!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }

    private static func video(_ output: URL) -> Int32 {
        let url = output.appendingPathComponent("made-up.mp4")
        _ = waitFor { try await movie(url) }
        guard let (clip, first) = waitFor(40, { try await Clip.load(url, owned: false) }) else { check(false, "a video loads"); return 1 }
        check(abs(clip.duration - 4) < 0.05 && first.width == 1800, "a video loads with its length and size")
        let e = EditorWindowController(image: first, scale: 2, screen: nil, clip: clip)
        let c = e.canvas, m = e.model, tl = e.timeline!
        settle()
        m.pick(color: 0); m.pick(level: 1); m.pick(fill: .outline)
        func value(_ i: CGImage, _ x: Int, _ y: Int) -> NSColor { pixels(i).colorAt(x: x, y: y)!.usingColorSpace(.sRGB)! }
        func square() -> CGFloat { value(m.renderer.image, 1750, 1070).redComponent }
        let source = AVAssetImageGenerator(asset: clip.asset)
        source.requestedTimeToleranceBefore = .zero; source.requestedTimeToleranceAfter = .zero
        /// How bright the square is in the untouched video.
        func truth(_ t: Double) -> CGFloat { waitFor { try await source.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }.map { value($0, 1750, 1070).redComponent } ?? -1 }
        let levels = [0.5, 1, 1.5, 2, 3].map(truth)
        print("      square: \(levels.map { String(format: "%.3f", $0) }.joined(separator: " "))")
        check(zip(levels, levels.dropFirst()).allSatisfy { $1 - $0 > 0.08 }, "frames can be told apart")
        clip.seek(3); spin(0.5)
        check(abs(square() - truth(3)) < 0.01, "scrubbing shows the frame at the playhead")
        for t in [0.2, 0.5, 0.9, 1.0] { clip.seek(t) }
        spin(0.6)
        check(abs(square() - truth(1)) < 0.01, "scrubbing fast ends on the right frame")

        key(c, "r"); drag(c, [CGPoint(x: 600, y: 100), CGPoint(x: 800, y: 200)])
        let box = m.state.marks[0].id
        func mark() -> Annotation { m.state.marks.first { $0.id == box }! }
        check(mark().span == 1...4, "a new mark starts at the playhead")
        key(c, "b"); drag(c, [CGPoint(x: 36, y: 396), CGPoint(x: 270, y: 430)])
        check(m.state.marks[1].span == nil, "blur covers the whole video")
        key(c, "v"); clip.seek(0.5); settle()
        check(m.visibleMarks.count == 1 && m.topmost(at: CGPoint(x: 1200, y: 300)) == nil, "a mark can't be seen or picked before its time")

        let bar = tl.bars()[0].rect
        drag(tl, [CGPoint(x: bar.maxX - 2, y: bar.midY), CGPoint(x: tl.x(2), y: bar.midY)])
        check(abs(mark().span!.upperBound - 2) < 0.02 && mark().span!.lowerBound == 1 && m.selected == box, "dragging a bar's end changes when it stops")
        let mid = tl.bars()[0].rect
        drag(tl, [CGPoint(x: mid.midX, y: mid.midY), CGPoint(x: mid.midX + tl.x(1) - tl.x(0), y: mid.midY)])
        check(abs(mark().span!.lowerBound - 2) < 0.02 && abs(mark().span!.upperBound - 3) < 0.02, "dragging a bar moves it in time")
        m.undo(); check(abs(mark().span!.lowerBound - 1) < 0.02, "timing changes undo")
        drag(tl, [CGPoint(x: tl.x(4) + 5, y: tl.track.midY), CGPoint(x: tl.x(3), y: tl.track.midY)])
        drag(tl, [CGPoint(x: tl.x(0) - 5, y: tl.track.midY), CGPoint(x: tl.x(0.5), y: tl.track.midY)])
        check(abs(m.kept.lowerBound - 0.5) < 0.02 && abs(m.kept.upperBound - 3) < 0.02, "both ends trim")
        check(tl.saveTitle == "Save Trimmed Video" && tl.message.contains("0:02.5"), "trimming changes the save button and shows the new length")
        clip.seek(0.2); settle(); check(tl.message.contains("cut"), "the cut part says so")
        clip.seek(1.5); m.selected = box; spin(0.4)
        snapshot(e.window!.contentView!, output.appendingPathComponent("video.png"))

        var frames = 0
        let draw = clip.onFrame; clip.onFrame = { frames += 1; draw($0) }
        clip.seek(0.5); spin(0.4); frames = 0
        key(c, " ", 49); check(clip.playing, "space plays")
        spin(1.2)
        print("      \(frames) frames drawn in 1.2 s of playing, playhead at \(clip.time)")
        check(frames >= 20 && clip.time > 1.2 && clip.time < 1.9, "playback keeps up")
        key(c, " ", 49); check(!clip.playing, "space pauses")
        clip.seek(2.9); clip.play(m.kept); spin(0.6)
        check(!clip.playing && abs(clip.time - 3) < 0.05, "playback stops where it was trimmed")

        // Save, then look at the file itself.
        func save(_ name: String) -> (AVURLAsset, AVAssetImageGenerator)? {
            let out = output.appendingPathComponent(name)
            var ok: Bool?
            let began = Date()
            e.saveVideo(to: out) { ok = $0 }
            let end = Date().addingTimeInterval(45)
            while ok == nil, Date() < end { spin(0.02) }
            print(String(format: "      \(name) took %.1f s", Date().timeIntervalSince(began)))
            guard ok == true else { return nil }
            let a = AVURLAsset(url: out), g = AVAssetImageGenerator(asset: a)
            g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            return (a, g)
        }
        func frame(_ g: AVAssetImageGenerator, _ t: Double) -> CGImage? { waitFor { try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image } }
        func contrast(_ i: CGImage) -> CGFloat {
            let r = pixels(i), v = stride(from: 80, to: 520, by: 2).map { r.colorAt(x: $0, y: 826)!.usingColorSpace(.sRGB)!.redComponent }
            return zip(v, v.dropFirst()).map { abs($0 - $1) }.max()!
        }
        m.markUnsaved()
        guard let (a, g) = save("marked.mp4") else { check(false, "a marked-up video saves"); return 1 }
        check(!m.dirty, "a marked-up video saves")
        settle()
        check(tl.shown == m.kept && tl.message.hasPrefix("✓ Saved") && tl.x(m.kept.upperBound) == tl.track.maxX, "after saving, the timeline is just the trimmed video")
        do {
            let was = e.window!.contentView!.frame.size
            for x in [560, 700, 1000] {
                e.window!.setContentSize(CGSize(width: x, height: 420)); e.window!.contentView!.layoutSubtreeIfNeeded(); settle()
                let b = tl.subviews.filter { !$0.isHidden && $0.frame.width > 0 && $0.frame.minY >= tl.bounds.height - 50 }.map(\.frame).sorted { $0.minX < $1.minX }
                check(tl.bounds.width == CGFloat(x) && b.allSatisfy { $0.minX >= 0 && $0.maxX <= CGFloat(x) } && zip(b, b.dropFirst()).allSatisfy { $0.maxX <= $1.minX }, "a recording's buttons fit, without overlapping, \(x) wide")
                snapshot(e.window!.contentView!, output.appendingPathComponent("video-\(x).png"))
            }
            e.window!.setContentSize(was); e.window!.contentView!.layoutSubtreeIfNeeded(); settle()
        }
        spin(0.3); snapshot(e.window!.contentView!, output.appendingPathComponent("saved.png"))
        m.undo(); m.undo(); settle()
        check(tl.shown == 0...clip.duration && !tl.isTrimmed, "undoing the trim brings the rest back")
        m.redo(); m.redo(); settle()
        check(abs((waitFor { try await a.load(.duration).seconds } ?? 0) - 2.5) < 0.1, "the saved video is trimmed")
        // The box shows from 1 to 2, which is 0.5 to 1.5 after trimming.
        if let before = frame(g, 0.2), let during = frame(g, 1), let after = frame(g, 1.8) {
            print(String(format: "      mark: green %.2f, red %.2f", value(during, 1200, 300).greenComponent, value(during, 1200, 300).redComponent))
            check(value(during, 1200, 300).greenComponent < 0.45 && value(during, 1200, 300).redComponent > 0.7, "the mark is in the saved frames")
            check(value(before, 1200, 300).greenComponent > 0.9 && value(after, 1200, 300).greenComponent > 0.9, "and only while it should be")
            let worst = [before, during, after].map(contrast).max()!
            print("      text contrast: \(contrast(first)) before, \(worst) after blur")
            check(worst < contrast(first) * 0.4, "blur hides text in every saved frame checked")
            print("      square at 1.5: \(value(during, 1750, 1070).redComponent) saved, \(truth(1.5)) original")
            check(abs(value(during, 1750, 1070).redComponent - truth(1.5)) < 0.02, "marks and picture stay in step")
            check(before.width == 1800 && before.height == 1120, "the saved video keeps full resolution")
        } else { check(false, "saved frames can be read") }

        // Without blur the marks are drawn once and laid over the frames; that has to line up too, cropped as well.
        m.state.marks.filter { $0.tool == .blur }.forEach { b in m.selected = b.id; m.deleteSelected() }
        m.setCrop(CGRect(x: 1000, y: 100, width: 700, height: 500)); settle()
        if let (_, g) = save("cropped.mp4"), let f = frame(g, 1), let q = frame(g, 0.2) {
            check(f.width == 700 && f.height == 500, "a cropped video is the cropped size")
            check(value(f, 200, 200).greenComponent < 0.45 && value(q, 200, 200).greenComponent > 0.9, "marks line up in a cropped video")
            try? f.png(scale: 1)?.write(to: output.appendingPathComponent("cropped-frame.png"))
        } else { check(false, "a cropped video saves") }

        let mine = output.appendingPathComponent("recording.mp4")
        // The same sizes, for video.
        func dims(_ a: AVURLAsset) -> CGSize? { waitFor { try await a.loadTracks(withMediaType: .video)[0].load(.naturalSize) } }
        m.setTrim(0...1)
        m.setCrop(CGRect(x: 100, y: 200, width: 1500, height: 842)) // a drag to 16:9, a pixel or two out
        m.pick(size: OutputSize(width: 1280, height: 720))
        if let (v, g) = save("sized.mp4") {
            check(dims(v) == CGSize(width: 1280, height: 720), "a video saves at exactly the set size")
            check(frame(g, 0.5).map { $0.width == 1280 && value($0, 1275, 715).greenComponent > 0.9 } == true, "and the picture fills it")
        } else { check(false, "a video saves at a set size") }
        m.pick(size: OutputSize(percent: 50))
        check(save("half.mp4").flatMap { dims($0.0) } == CGSize(width: 750, height: 420), "a video saves at 50%")
        try? FileManager.default.removeItem(at: mine)
        try? FileManager.default.copyItem(at: url, to: mine)
        clip.close()
        check(FileManager.default.fileExists(atPath: url.path), "closing never deletes a video the user opened")
        _ = waitFor { try await Clip.load(mine, owned: true).clip.close() }
        check(!FileManager.default.fileExists(atPath: mine.path), "a discarded recording is removed")
        soundChecks(output, url)
        optimizeChecks(output, url)
        soundEditChecks(output)
        formatChecks(output)
        videoProjectChecks(output)
        cameraChecks(output, url)
        liveChecks(output, url)
        tapChecks(output)
        zoomChecks(output, url)
        cutChecks(output, url)
        narrationChecks(output, url)
        print(failures == 0 ? "Video checks passed" : "\(failures) failed")
        return failures == 0 ? 0 : 1
    }

    /// The window opens the size of the capture, can be made any size, and nothing in the toolbar goes missing when it's narrow.
    private static func windowSizeChecks(_ output: URL, _ image: CGImage) {
        let suite = "koolShot.size.\(UUID().uuidString)", shared = ToolbarPrefs.shared
        ToolbarPrefs.shared = ToolbarPrefs(UserDefaults(suiteName: suite)!)
        defer { ToolbarPrefs.shared = shared; UserDefaults.standard.removePersistentDomain(forName: suite) }
        let e = EditorWindowController(image: image, scale: 2, screen: nil), w = e.window!, m = e.model
        defer { w.close() }
        w.setFrameOrigin(CGPoint(x: -6000, y: -6000)); w.orderFrontRegardless(); settle()
        let room = (NSScreen.main?.visibleFrame.size) ?? CGSize(width: 1280, height: 800), opened = w.contentView!.frame.size
        let want = CGSize(width: min(e.canvas.frame.width + 48, room.width * 0.9), height: min(e.canvas.frame.height + 48 + EditorToolbar.height + BottomBar.height, room.height * 0.88))
        check(abs(opened.width - want.width) < 2 && abs(opened.height - want.height) < 2, "the window opens the size of the capture (\(Int(opened.width))×\(Int(opened.height)))")
        check(!e.view.across && !e.view.down, "no scroll bars while the whole picture shows")
        for s in [CGSize(width: 400, height: 260), CGSize(width: 640, height: 400), CGSize(width: 800, height: 900), CGSize(width: 1300, height: 300)] {
            w.setContentSize(s); settle()
            check(w.contentView!.frame.size == s, "the window can be \(Int(s.width))×\(Int(s.height)) (\(w.contentView!.frame.size))")
            let doc = e.canvas.frame.size, left = CGSize(width: s.width - 24, height: s.height - EditorToolbar.height - BottomBar.height - 24)
            check(abs(e.view.zoom - min(1, left.width / doc.width, left.height / doc.height)) < 0.002 && !e.view.across && !e.view.down, "the whole picture shrinks or grows to fit, without scroll bars, at \(Int(s.width))×\(Int(s.height)) (\(Int(e.view.zoom * 100))%)")
            snapshot(w.contentView!, output.appendingPathComponent("size-\(Int(s.width)).png"))
        }
        // However small it's drawn, what's copied and saved is the original, pixel for pixel.
        w.setContentSize(CGSize(width: 1200, height: 800)); settle()
        let large = m.png
        w.setContentSize(CGSize(width: 400, height: 260)); settle()
        EditorModel.pasteboard.clearContents(); e.copyImage()
        let file = output.appendingPathComponent("shrunk-\(UUID().uuidString).png"); try? e.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let copied = EditorModel.pasteboard.data(forType: .png), saved = try? Data(contentsOf: file)
        for (d, how) in [(copied, "copied"), (saved, "saved")] {
            let size = d.flatMap { NSBitmapImageRep(data: $0) }.map { ($0.pixelsWide, $0.pixelsHigh) } ?? (0, 0)
            check(e.view.zoom < 0.2 && size == (image.width, image.height) && d == large, "drawn at \(Int(e.view.zoom * 100))%, it's \(how) at its original size (\(size.0)×\(size.1))")
        }
        m.onZoom(1); w.setContentSize(CGSize(width: 640, height: 400)); settle()
        check(e.view.zoom == 1 && e.view.across && e.view.down, "a zoom you chose stays when the window changes, with scroll bars")
        m.onZoom(nil); settle()
        check(e.view.zoom < 1 && !e.view.across && !e.view.down, "Fit in Window shows all of it again")
        // Open each overflow menu with a real click, and choose something from it.
        w.setContentSize(CGSize(width: 400, height: 260)); settle()
        func choose(_ y: CGFloat, _ title: String) -> [String] {
            var seen: [String] = [], timer: Timer?
            let watch = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in
                guard let menu = n.object as? NSMenu else { return }
                // Once the menu is up: it can't be closed while it's still opening.
                let t = Timer(timeInterval: 0.2, repeats: true) { t in
                    MainActor.assumeIsolated {
                        if seen.isEmpty {
                            seen = menu.items.map(\.title)
                            if let i = menu.items.firstIndex(where: { $0.title.hasPrefix(title) }) { menu.performActionForItem(at: i) }
                        }
                        menu.cancelTrackingWithoutAnimation()
                    }
                }
                RunLoop.main.add(t, forMode: .eventTracking); RunLoop.main.add(t, forMode: .common)
                timer = t
            }
            defer { NotificationCenter.default.removeObserver(watch) }
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                w.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: 373, y: 260 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                settle()
            }
            settle(); timer?.invalidate(); return seen
        }
        let layers = m.showsLayers, first = choose(22, "Blur ("), second = choose(64, "Layers List")
        check(first.contains { $0.hasPrefix("Pin on Top") } && first.contains("Zoom") && m.tool == .blur, "a tool can be chosen from the overflow menu (\(first.joined(separator: ", ")))")
        check(second.contains("Shapes") && second.contains("Settings") && m.showsLayers != layers, "and a button from the second one (\(second.joined(separator: ", ")))")
        m.showsLayers = layers; m.tool = .arrow; settle()
        var wide: [String] = [], lost: [String] = []
        for size in 0..<3 {
            ToolbarPrefs.shared.size = size
            let everything = ToolbarPlan(model: m, prefs: .shared, width: 3000)
            check(!everything.topSpills && !everything.lowSpills, "a wide window has no overflow menu")
            for x in stride(from: 400, through: 1400, by: 20) {
                let p = ToolbarPlan(model: m, prefs: .shared, width: CGFloat(x))
                let need = NSHostingView(rootView: ToolbarRows(model: m, width: CGFloat(x))).fittingSize.width
                if need > CGFloat(x) { wide.append("\(size): \(need) in \(x)") }
                if p.tools + p.toolsOut != everything.tools || p.top.union(p.topOut).union([.dragOut]) != everything.top || p.low.union(p.lowOut) != everything.low { lost.append("\(size) at \(x)") }
            }
        }
        check(wide.isEmpty, "the toolbar fits every width \(wide.prefix(6))")
        check(lost.isEmpty, "whatever doesn't fit is in the overflow menus \(lost.prefix(6))")
    }

    static func run(output: URL) -> Int32 {
        Toast.quiet = true
        // Never the person's own keys: a copy built for checking would make macOS ask for them.
        Secrets.service = "com.mikekool.koolshot.ai.check"
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        // Tests must not touch the real preferences.
        let suite = "koolShot.selftest.\(UUID().uuidString)"
        SavedSizes.shared = SavedSizes(UserDefaults(suiteName: suite)!)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let saved = ["color", "level", "highlightColor", "splatColor", "fill", "textLook"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (k, v) in saved { UserDefaults.standard.set(v, forKey: k) } }

        if ProcessInfo.processInfo.environment["KOOLSHOT_TEST"] == "video" { return video(output) }
        if ProcessInfo.processInfo.environment["KOOLSHOT_TEST"] == "speed" { return speed(output) }
        let image = sample()
        let e = EditorWindowController(image: image, scale: 2, screen: nil)
        let c = e.canvas, m = e.model
        let board = NSPasteboard.withUniqueName()
        EditorModel.pasteboard = board
        defer { board.releaseGlobally(); EditorModel.pasteboard = .general }
        m.pick(look: .plain)
        settle()
        check(!m.dirty && !Prefs.copyOnCaptureDefault, "nothing is copied or saved by default")
        board.clearContents(); m.onCopy()
        check(board.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }.map { $0.pixelsWide == 1800 && $0.pixelsHigh == 1120 } == true && m.status == "Copied", "Copy works before anything is drawn")
        snapshot(e.window!.contentView!, output.appendingPathComponent("copied.png"))
        if let root = e.window?.contentView, let foot = root.subviews.first(where: { $0 is NSHostingView<BottomBar> }) {
            root.layoutSubtreeIfNeeded()
            check(foot.frame == CGRect(x: 0, y: 0, width: root.bounds.width, height: BottomBar.height), "Share, Cancel, Copy and Save are in a bar along the bottom")
            check(foot.frame.contains(BottomBar.shareBox(in: root.bounds)), "the share menu opens from that bar")
            // The real bar, in a window just off the screen: buttons take no clicks in a window that isn't open.
            let w = NSWindow(contentRect: CGRect(x: -6000, y: -6000, width: 1000, height: BottomBar.height), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: BottomBar(model: m)); w.orderFrontRegardless(); settle()
            func press(fromRight x: CGFloat) {
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    w.sendEvent(NSEvent.mouseEvent(with: t, location: CGPoint(x: 1000 - x, y: BottomBar.height / 2), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                    settle()
                }
            }
            var pressed: [String] = []
            let (save, copy, share, cancel) = (m.onSave, m.onCopy, m.onShare, m.onCancel)
            m.onSave = { pressed.append("save") }; m.onCopy = { pressed.append("copy") }; m.onShare = { pressed.append("share") }; m.onCancel = { pressed.append("cancel") }
            press(fromRight: 60); press(fromRight: 210); press(fromRight: BottomBar.edge + 2 * (BottomBar.wide + BottomBar.gap) + BottomBar.narrow / 2); press(fromRight: 1000 - BottomBar.shareBox(in: CGRect(x: 0, y: 0, width: 1000, height: 400)).midX)
            (m.onSave, m.onCopy, m.onShare, m.onCancel) = (save, copy, share, cancel)
            w.close()
            check(pressed == ["save", "copy", "cancel", "share"], "clicking Save, Copy, Cancel and Share does each one (\(pressed.joined(separator: ", ")))")
        } else { check(false, "a screenshot has its bar at the bottom") }
        check(Toast.last == "Copied to clipboard" && Toast.panel == nil, "copying says so")
        windowSizeChecks(output, image)
        do {
            let kept = output.appendingPathComponent("kept-\(UUID().uuidString)"); try? Data().write(to: kept)
            defer { try? FileManager.default.removeItem(at: kept) }
            func editor(_ recent: URL?) -> (EditorWindowController, () -> Bool) {
                let x = EditorWindowController(image: image, scale: 2, screen: nil); var closed = false
                x.onClose = { _ in closed = true }; x.recent = recent; x.model.markUnsaved()
                x.window?.setFrameOrigin(NSPoint(x: -6000, y: -6000)); x.window?.orderFrontRegardless()
                return (x, { closed })
            }
            let (a, aClosed) = editor(kept); a.model.onCancel(); settle()
            check(aClosed() && a.window?.attachedSheet == nil, "Cancel closes a screenshot at once when it's among the recent captures")
            let (b, bClosed) = editor(nil); b.model.onCancel(); settle()
            check(!bClosed() && b.window?.attachedSheet != nil, "Cancel asks first when nothing else keeps the picture")
            if let s = b.window?.attachedSheet { b.window?.endSheet(s, returnCode: .alertSecondButtonReturn) }
            settle(); check(!bClosed(), "Keep Editing leaves it open"); b.window?.close()
            let (d, dClosed) = editor(kept); d.project = kept; d.model.onCancel(); settle()
            check(!dClosed() && d.window?.attachedSheet != nil, "Cancel asks first about changes to a project")
            if let s = d.window?.attachedSheet { d.window?.endSheet(s, returnCode: .alertSecondButtonReturn) }
            settle(); d.window?.close()
        }
        Toast.quiet = false
        let began = Date()
        Toast.show("Copied to clipboard", over: e.window)
        let toast = Toast.panel
        RunLoop.main.run(until: began.addingTimeInterval(0.4))
        if let toast, let v = toast.contentView {
            check(toast.isVisible && toast.alphaValue == 1 && toast.ignoresMouseEvents && !toast.canBecomeKey, "the message shows at once, and takes no clicks or typing")
            check(e.pictureArea.map { $0.insetBy(dx: 0, dy: -20).contains(CGPoint(x: toast.frame.midX, y: toast.frame.midY)) } == true, "it sits over the picture, above the buttons")
            snapshot(v, output.appendingPathComponent("toast.png"))
        } else { check(false, "the message shows at once") }
        RunLoop.main.run(until: began.addingTimeInterval(1.6)); check(Toast.panel != nil, "it stays long enough to read")
        RunLoop.main.run(until: began.addingTimeInterval(2.3)); check(Toast.panel == nil && toast?.isVisible == false, "it's gone after two seconds")
        Toast.quiet = true
        m.status = ""
        let fresh = EditorModel(image: image, scale: 2)
        fresh.markUnsaved(); fresh.checkpoint(); fresh.rollback()
        check(fresh.dirty, "a stray click doesn't make an unsaved capture look saved")
        check(c.frame.size == CGSize(width: 900, height: 560), "2x picture opens at its on-screen size")
        m.pick(color: 0); m.pick(level: 1); m.pick(fill: .outline)

        key(c, "a"); drag(c, [CGPoint(x: 560, y: 300), CGPoint(x: 450, y: 250), CGPoint(x: 260, y: 108)])
        check(m.state.marks.count == 1 && m.state.marks[0].points[1] == CGPoint(x: 520, y: 216), "arrow lands where it was dragged")
        key(c, "r"); drag(c, [CGPoint(x: 30, y: 452), CGPoint(x: 220, y: 500)])
        key(c, "5"); check(m.selectedMark?.color == EditorModel.palette[4], "color key restyles the selected mark")
        key(c, "o"); drag(c, [CGPoint(x: 600, y: 90), CGPoint(x: 700, y: 130)], .shift)
        let oval = m.selectedMark!.bounds(2)
        check(oval.width == oval.height, "shift makes a circle")
        key(c, "3"); key(c, "h"); drag(c, [CGPoint(x: 40, y: 193), CGPoint(x: 400, y: 193)], .shift)
        key(c, "4"); key(c, "p"); drag(c, (0...40).map { CGPoint(x: 560 + CGFloat($0) * 6, y: 420 + sin(CGFloat($0) / 4) * 24) })
        key(c, "1"); key(c, "n")
        for y in [160, 228, 296] { drag(c, [CGPoint(x: 500, y: y)]) }
        check(m.state.marks.filter { $0.tool == .counter }.map(\.number) == [1, 2, 3], "numbers count up")
        key(c, "b"); drag(c, [CGPoint(x: 36, y: 396), CGPoint(x: 270, y: 430)])
        key(c, "l"); drag(c, [CGPoint(x: 600, y: 200), CGPoint(x: 820, y: 210)], .shift)
        check(m.selectedMark.map { $0.points[0].y == $0.points[1].y } == true, "shift makes a level line")

        key(c, "t"); drag(c, [CGPoint(x: 566, y: 310)])
        if let tv = c.subviews.compactMap({ $0 as? NSTextView }).first {
            tv.insertText(ProcessInfo.processInfo.environment["KOOLSHOT_NOTE"] ?? "Check this heading", replacementRange: NSRange(location: 0, length: 0))
            snapshot(e.window!.contentView!, output.appendingPathComponent("typing.png"))
            c.commitText()
        }
        check(m.selectedMark?.text == "Check this heading", "typed text is kept")
        let count = m.state.marks.count
        drag(c, [CGPoint(x: 700, y: 520)]); c.commitText()
        check(m.state.marks.count == count, "empty text leaves nothing behind")
        key(c, "a"); drag(c, [CGPoint(x: 800, y: 500)])
        check(m.state.marks.count == count, "a stray click draws nothing")

        key(c, "v"); drag(c, [CGPoint(x: 32, y: 454)])
        check(m.selectedMark?.tool == .rect, "select tool picks the rectangle")
        let before = m.selectedMark!.points
        drag(c, [CGPoint(x: 100, y: 470), CGPoint(x: 104, y: 480)])
        check(m.selectedMark!.points[0] == CGPoint(x: before[0].x + 8, y: before[0].y + 20), "dragging moves a mark")
        drag(c, [CGPoint(x: 224, y: 510), CGPoint(x: 240, y: 516)])
        check(m.selectedMark!.points[1] == CGPoint(x: 480, y: 1032), "dragging a handle resizes")
        m.undo(); m.undo()
        check(m.state.marks.first { $0.tool == .rect }!.points == before, "undo steps back one change at a time")
        m.redo(); m.redo(); m.undo(); m.undo()
        settle()
        snapshot(e.window!.contentView!, output.appendingPathComponent("editor.png"))

        let plain = pixels(image), marked = pixels(m.renderer.export(m.state.marks, crop: m.state.crop)!)
        check(marked.pixelsWide == 1800 && marked.pixelsHigh == 1120, "export keeps full resolution")
        check(marked.colorAt(x: 1700, y: 1000) == plain.colorAt(x: 1700, y: 1000), "unmarked pixels are untouched")
        func contrast(_ r: NSBitmapImageRep) -> CGFloat {
            let v = stride(from: 80, to: 520, by: 2).map { r.colorAt(x: $0, y: 826)!.usingColorSpace(.sRGB)!.redComponent }
            return zip(v, v.dropFirst()).map { abs($0 - $1) }.max()!
        }
        check(contrast(marked) < contrast(plain) * 0.4, "blur hides the text under it")
        try? m.png!.write(to: output.appendingPathComponent("export.png"))
        check(NSBitmapImageRep(data: m.png!)?.size == NSSize(width: 900, height: 560), "PNG keeps its Retina size")

        let depth = m.state.marks.count
        key(c, "r"); drag(c, [CGPoint(x: 600, y: 440), CGPoint(x: 860, y: 540)])
        let box = m.selectedMark!
        m.tool = .rect; drag(c, [CGPoint(x: 660, y: 470), CGPoint(x: 760, y: 510)])
        check(m.state.marks.count == depth + 2 && m.state.marks.first { $0.id == box.id }!.points == box.points, "a mark can be drawn inside a selected shape")
        m.undo(); m.undo()
        key(c, "t"); drag(c, [CGPoint(x: 640, y: 480)])
        c.subviews.compactMap { $0 as? NSTextView }.first?.insertText("Hi", replacementRange: NSRange(location: 0, length: 0))
        m.pick(color: 5); settle(); c.commitText()
        check(m.selectedMark?.text == "Hi" && m.selectedMark?.color == EditorModel.palette[5], "color can change while typing")
        m.undo(); m.pick(color: 0)

        for (k, name) in [("p", "pen"), ("h", "highlighter")] {
            let had = m.state.marks.count
            let stroke = [CGPoint(x: 600, y: 440), CGPoint(x: 680, y: 480), CGPoint(x: 760, y: 440)]
            key(c, k); drag(c, stroke)
            check(m.state.marks.count == had + 1 && m.selectedMark == nil, "\(name) stroke leaves no box around it")
            let first = m.state.marks.last!.points
            drag(c, stroke.reversed())
            check(m.state.marks.count == had + 2 && m.state.marks[had].points == first, "\(name) can draw over its own stroke")
            if k == "p" { snapshot(e.window!.contentView!, output.appendingPathComponent("freehand.png")) }
            key(c, "v"); drag(c, [CGPoint(x: 680, y: 480)])
            check(m.selectedMark != nil, "select tool still picks up a \(name) stroke")
            m.undo(); m.undo()
        }

        // Every kind of mark can be picked up, moved, scaled and turned.
        func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 1.5 }
        func view(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / 2, y: p.y / 2) }
        let clean = m.state.marks.count
        for k in ["r", "o", "p", "h", "t"] {
            key(c, k)
            if k == "t" {
                drag(c, [CGPoint(x: 620, y: 470)])
                c.subviews.compactMap { $0 as? NSTextView }.first?.insertText("Turn me", replacementRange: NSRange(location: 0, length: 0)); c.commitText()
            } else { drag(c, [CGPoint(x: 620, y: 450), CGPoint(x: 700, y: 500), CGPoint(x: 740, y: 460)]) }
            let id = m.state.marks.last!.id, name = m.state.marks.last!.tool.title
            key(c, "v"); m.selected = id; settle()
            func now() -> Annotation { m.state.marks.first { $0.id == id }! }
            let was = now(), h = was.handles(2)
            drag(c, [view(h[1]), CGPoint(x: view(h[1]).x + 30, y: view(h[1]).y + 20)])
            let big = now()
            check(big.box(2).width > was.box(2).width + 10 && near(big.handles(2)[0], h[0]), "\(name) scales from a corner")
            check(big.scalesWhole == (big.grow > 1.05), "\(name) line or letter size is right after scaling")
            let b = big.box(2), mid = view(big.center(2)), top = CGPoint(x: b.midX / 2, y: b.minY / 2 - 26)
            drag(c, [top, CGPoint(x: mid.x + 60, y: mid.y - 60), CGPoint(x: mid.x + 80, y: mid.y)])
            check(abs(now().angle - .pi / 2) < 0.001 && near(now().center(2), big.center(2)), "\(name) turns around its middle")
            let turned = now(), far = turned.handles(2)[0], grab = view(turned.handles(2)[1])
            drag(c, [grab, CGPoint(x: grab.x - 12, y: grab.y + 14)])
            check(near(now().handles(2)[0], far) && now().angle == turned.angle, "\(name) scales while turned")
            let at = now().center(2), spot = view(at)
            drag(c, [spot, CGPoint(x: spot.x - 20, y: spot.y - 10)])
            check(near(now().center(2), CGPoint(x: at.x - 40, y: at.y - 20)), "\(name) moves while turned")
            for _ in 0..<4 { m.undo() }
            check(now().points == was.points && now().angle == 0 && now().grow == 1, "\(name) changes undo one at a time")
            m.undo()
        }
        check(m.state.marks.count == clean, "adjusting leaves nothing extra behind")
        do { // A picture of the handles, on a turned label and a turned box.
            var box = Annotation(tool: .rect, points: [CGPoint(x: 1220, y: 760), CGPoint(x: 1560, y: 860)], color: m.color, level: 1); box.angle = 0.35
            var label = Annotation(tool: .text, points: [CGPoint(x: 1240, y: 960)], color: m.color, level: 1); label.text = "Turned"; label.angle = -0.3; label.grow = 1.6
            m.checkpoint(); m.update(box); m.update(label); m.tool = .select; m.selected = label.id; settle()
            snapshot(e.window!.contentView!, output.appendingPathComponent("handles.png"))
            m.selected = box.id; settle()
            snapshot(e.window!.contentView!, output.appendingPathComponent("handles-box.png"))
            m.undo()
        }

        // Several marks at once, and copies of marks.
        func all() -> [Annotation] { m.state.marks }
        let old = all()
        key(c, "r"); drag(c, [CGPoint(x: 600, y: 440), CGPoint(x: 660, y: 480)])
        key(c, "o"); drag(c, [CGPoint(x: 700, y: 440), CGPoint(x: 760, y: 480)])
        let pair = all().suffix(2).map { $0 }, ids = Set(pair.map(\.id))
        m.tool = .select; m.selection = []
        drag(c, [CGPoint(x: 590, y: 465), CGPoint(x: 720, y: 500)])
        check(m.selection.isSuperset(of: ids), "dragging a box selects several marks")
        m.selection = []
        drag(c, [CGPoint(x: 600, y: 470)], .shift); drag(c, [CGPoint(x: 700, y: 460)], .shift)
        check(m.selection == ids, "shift-click adds a mark")
        snapshot(e.window!.contentView!, output.appendingPathComponent("several.png"))
        drag(c, [CGPoint(x: 600, y: 470), CGPoint(x: 610, y: 490)])
        check(all().suffix(2).map(\.points) == pair.map { $0.points.map { CGPoint(x: $0.x + 20, y: $0.y + 40) } }, "selected marks move together")
        m.undo(); check(all().suffix(2).map(\.points) == pair.map(\.points), "moving several is one undo")
        m.selection = ids; m.pick(color: 3)
        check(all().suffix(2).allSatisfy { $0.color == EditorModel.palette[3] }, "a color applies to all selected marks")
        m.undo(); m.pick(color: 0); m.selection = ids
        drag(c, [CGPoint(x: 700, y: 460)], .shift); check(m.selection == [pair[0].id], "shift-click again removes a mark")
        m.selection = ids; c.duplicate(nil); settle()
        check(all().count == old.count + 4 && m.selection == Set(all().suffix(2).map(\.id)) && m.selection.isDisjoint(with: ids)
              && all().last!.points[0] == CGPoint(x: pair[1].points[0].x + 28, y: pair[1].points[0].y + 28), "duplicate copies the selection beside itself")
        key(c, "", 51); check(all().count == old.count + 2, "delete removes all selected marks")
        m.undo(); check(all().count == old.count + 4, "and one undo brings them back")
        m.undo(); m.selection = ids
        check(e.copyImage() && board.data(forType: .png) != nil, "copy still gives other apps the picture")
        c.paste(nil); check(all().count == old.count + 4 && !all().contains { $0.tool == .image }, "paste gives back the copied marks")
        let once = all().last!.points[0]
        c.paste(nil); check(all().count == old.count + 6 && all().last!.points[0] != once, "pasting again doesn't stack copies exactly")
        m.undo(); m.undo()
        m.selection = []; _ = e.copyImage(); c.paste(nil)
        check(all().last?.tool == .image && all().count == old.count + 3, "with nothing selected, paste adds the picture")
        m.undo()
        let badge = all().first { $0.tool == .counter }!
        m.selected = badge.id; c.duplicate(nil); check(all().last?.number == 4, "a duplicated number counts on")
        m.undo()
        m.selection = ids; c.cut(nil); check(all().count == old.count, "cut takes marks away")
        c.paste(nil); check(all().count == old.count + 2, "and paste brings them back")
        c.selectAll(nil); check(m.selection.count == all().count, "select all")
        for _ in 0..<4 { m.undo() }
        check(all().map(\.id) == old.map(\.id), "all of that undoes")

        // Text looks.
        key(c, "t")
        for (i, l) in TextLook.allCases.enumerated() {
            m.selected = nil // or the label just typed would change too
            m.pick(look: l)
            drag(c, [CGPoint(x: 80, y: 180 + CGFloat(i) * 70)])
            let tv = c.subviews.compactMap { $0 as? NSTextView }.first
            tv?.insertText("Milky Way", replacementRange: NSRange(location: 0, length: 0))
            check(tv?.drawsBackground == (l == .label), "typing shows the \(l) look")
            c.commitText()
        }
        let looks = all().suffix(3).map { $0 }
        check(looks.map(\.look) == TextLook.allCases, "new text uses the chosen look")
        var tag = looks[2]; tag.angle = 0.2; tag.grow = 1.4; m.update(tag); m.selected = nil
        snapshot(e.window!.contentView!, output.appendingPathComponent("text.png"))
        m.update(looks[2]); let flat = pixels(m.picture!)
        let inPad = flat.colorAt(x: Int(looks[2].box(2).minX) + 5, y: Int(looks[2].box(2).midY))!.usingColorSpace(.sRGB)!
        check(inPad.redComponent > 0.8 && inPad.greenComponent < 0.4, "a label has a solid background")
        m.selected = looks[0].id; m.pick(look: .label)
        check(all().first { $0.id == looks[0].id }?.look == .label, "existing text can change look")
        for _ in 0..<4 { m.undo() }
        check(all().map(\.id) == old.map(\.id), "text looks undo")
        m.pick(look: .plain)

        let n = m.state.marks.count
        key(c, "s"); drag(c, [CGPoint(x: 30, y: 80), CGPoint(x: 480, y: 440)])
        key(c, "m"); drag(c, [CGPoint(x: 90, y: 350), CGPoint(x: 210, y: 470)])
        key(c, "u"); drag(c, [CGPoint(x: 560, y: 520), CGPoint(x: 760, y: 520)])
        let extra = pixels(m.renderer.export(m.state.marks, crop: m.state.crop)!)
        func red(_ r: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat { r.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.redComponent }
        check(red(extra, 1700, 1000) < 0.6 && red(extra, 900, 180) > 0.95, "spotlight dims only what's outside it")
        let lens = stride(from: 230, to: 370, by: 2).map { red(extra, $0, 822) }
        check(zip(lens, lens.dropFirst()).map { abs($0 - $1) }.max()! < 0.3, "magnifier doesn't reveal blurred text")
        snapshot(e.window!.contentView!, output.appendingPathComponent("tools.png"))
        m.undo(); m.undo(); m.undo()
        check(m.state.marks.count == n, "new tools undo cleanly")
        // Text recognition is slow, so it runs as its own part: KOOLSHOT_TEST=text
        if ProcessInfo.processInfo.environment["KOOLSHOT_TEST"] == "text" {
        let read = ocr(image) ?? ""
        check(read.contains("Order summary"), "text can be read from the picture")
        let hiddenText = ocr(m.renderer.export(m.state.marks, crop: m.state.crop)!)
        // The unblurred lines must be found, or the reader wasn't working and the result means nothing.
        check(hiddenText?.contains("Order summary") == true, "text reader works on the blurred picture")
        check(hiddenText.map { !$0.contains("1234") && !$0.contains("5678") && !$0.contains("9012") } == true, "blurred text can't be read back")
        // Finding private text and blurring it.
        let re = EditorWindowController(image: image, scale: 2, screen: nil)
        var found: [Redact.Found]?
        re.redact { found = $0 }
        let until = Date().addingTimeInterval(60)
        while found == nil, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        print("      private text found: \((found ?? []).map { "\($0.kind) \($0.text)" })")
        check(found?.count == 1 && found?.first?.kind == "number" && found?.first?.text.contains("5678") == true && re.model.state.marks.map(\.tool) == [.blur], "the account number is found and blurred, and nothing else")
        let after = ocr(re.model.renderer.export(re.model.state.marks, crop: re.model.state.crop)!)
        check(after?.contains("Order summary") == true && after.map { !$0.contains("1234") && !$0.contains("5678") && !$0.contains("9012") } == true && after?.contains("128") == true, "it can't be read afterwards, and the rest still can")
        snapshot(re.window!.contentView!, output.appendingPathComponent("redacted.png"))
        re.model.undo()
        check(re.model.state.marks.isEmpty, "one Undo brings it back")
        re.close()
            print(failures == 0 ? "Text checks passed" : "\(failures) failed")
            return failures == 0 ? 0 : 1
        }

        let start = m.state.marks.count
        UserDefaults.standard.removeObject(forKey: "highlightColor")
        m.tool = .select; m.tool = .highlighter
        check(m.color == EditorModel.palette[2], "highlighter starts yellow")
        UserDefaults.standard.removeObject(forKey: "splatColor")
        m.tool = .splat; check(m.color == EditorModel.pearl, "the splat starts pearl white")
        drag(c, [CGPoint(x: 700, y: 120)])
        let splat = m.state.marks.last, sb = splat?.bounds(2) ?? .zero
        check(m.state.marks.count == start + 1 && splat?.tool == .splat && abs(sb.midX - 1400) < 1 && abs(sb.midY - 240) < 1 && abs(sb.width - 280) < 1, "one click puts a splat there")
        let pearl = pixels(m.picture!).colorAt(x: 1400, y: 240)!.usingColorSpace(.sRGB)!
        check(pearl.redComponent > 0.9 && pearl.blueComponent > 0.8 && pearl.blueComponent < pearl.redComponent - 0.02, "the splat covers what's under it in pearl white")
        snapshot(e.window!.contentView!, output.appendingPathComponent("splat.png"))
        let shape = splat.map { Splat.shapes(seed: $0.number, in: sb).map(\.boundingBoxOfPath) } ?? []
        check(shape.count > 1 && shape.allSatisfy { sb.insetBy(dx: -1, dy: -1).contains($0) } && shape == splat.map { Splat.shapes(seed: $0.number, in: sb).map(\.boundingBoxOfPath) }, "a splat keeps its shape and stays inside its box")
        m.pick(color: 0); check(m.state.marks.last?.color == EditorModel.palette[0], "a splat can change color")
        m.undo(); m.undo(); check(m.state.marks.count == start, "a splat can be undone")
        UserDefaults.standard.removeObject(forKey: "splatColor")
        m.tool = .rect; check(m.color == EditorModel.palette[0], "other tools keep their own color")
        m.pick(fill: .solid); drag(c, [CGPoint(x: 600, y: 440), CGPoint(x: 860, y: 540)])
        let solid = pixels(m.picture!).colorAt(x: 1500, y: 1000)!.usingColorSpace(.sRGB)!
        check(solid.greenComponent < 0.3, "solid shapes cover what's under them")
        m.undo(); m.pick(fill: .outline)
        check(m.renderer.color(at: CGPoint(x: 1700, y: 1000))?.hex == "#FFFFFF", "color readout matches the picture")

        let page = m.state.crop
        m.add(image, scale: 2, below: true); settle()
        check(m.state.crop == CGRect(x: 0, y: 0, width: 1800, height: 2240) && c.frame.height == 1120, "an added capture goes below and the page grows")
        m.tool = .blur; drag(c, [CGPoint(x: 36, y: 560 + 396), CGPoint(x: 270, y: 560 + 430)])
        let both = pixels(m.picture!)
        let under = stride(from: 80, to: 520, by: 2).map { red(both, $0, 1120 + 826) }
        check(zip(under, under.dropFirst()).map { abs($0 - $1) }.max()! < 0.3, "blur works on added pictures too")
        m.pick(backdrop: 0); settle()
        check(m.picture!.width == 1992 && c.frame.width == 996, "backdrop adds a border")
        m.tool = .rect; drag(c, [CGPoint(x: 148, y: 148), CGPoint(x: 248, y: 248)])
        let corner = m.selectedMark?.points[0] ?? .zero
        print("      corner: \(corner), zoom \(m.readout.zoom)")
        check(hypot(corner.x - 200, corner.y - 200) < 0.01, "marks line up with a backdrop on")
        snapshot(e.window!.contentView!, output.appendingPathComponent("backdrop.png"))
        for _ in 0..<4 { m.undo() }
        settle()
        check(m.state.crop == page && m.state.marks.count == start && m.state.backdrop < 0, "added pictures and backdrops undo")

        key(c, "c"); drag(c, [CGPoint(x: 20, y: 70), CGPoint(x: 420, y: 370)])
        check(m.state.crop == CGRect(x: 40, y: 140, width: 800, height: 600) && c.frame.size == CGSize(width: 400, height: 300), "crop trims the picture")
        key(c, "r"); drag(c, [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 60)])
        check(m.selectedMark?.points[0] == CGPoint(x: 60, y: 160), "marks line up after a crop")
        try? m.png!.write(to: output.appendingPathComponent("cropped.png"))
        m.undo(); m.undo(); settle()
        check(c.frame.size == CGSize(width: 900, height: 560), "undo brings the cropped part back")

        // Sizes
        let sizeOf = { (d: Data?) -> CGSize in d.flatMap { NSBitmapImageRep(data: $0) }.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? .zero }
        let shade = pixels(m.picture!).colorAt(x: 1700, y: 1000), points = m.state.marks.map(\.points)
        m.pick(size: OutputSize(percent: 50)); settle()
        check(sizeOf(m.png) == CGSize(width: 900, height: 560), "50% halves the saved picture")
        check(pixels(m.picture!).colorAt(x: 850, y: 500) == shade && m.state.marks.map(\.points) == points && c.frame.width == 900, "a smaller size leaves the marks and the view alone")
        snapshot(e.window!.contentView!, output.appendingPathComponent("size.png"))
        try? m.png!.write(to: output.appendingPathComponent("half.png"))
        check(m.fullPicture!.width == 1800, "pins stay full size")
        m.pick(size: OutputSize(width: 1280)); check(sizeOf(m.png) == CGSize(width: 1280, height: 796), "a set width keeps the shape")
        m.pick(size: OutputSize(width: 1000, height: 300)); check(sizeOf(m.png) == CGSize(width: 482, height: 300), "width and height together fit inside")
        m.pick(size: OutputSize(height: 2240)); check(sizeOf(m.png) == CGSize(width: 3600, height: 2240), "a bigger size enlarges")
        e.copyImage()
        check(sizeOf(EditorModel.pasteboard.data(forType: .png)) == CGSize(width: 3600, height: 2240), "copy uses the size")
        check(SavedSizes.shared.current == OutputSize(height: 2240), "the size stays on for new captures")
        for _ in 0..<4 { m.undo() }
        check(m.state.size == .full && SavedSizes.shared.current == .full && sizeOf(m.png) == CGSize(width: 1800, height: 1120), "sizes undo")
        let own = suite + ".sizes", d = UserDefaults(suiteName: own)!
        let mine = OutputSize.make(name: " Blog ", percent: "", width: "1200", height: "", byPercent: false)!
        let sizes = SavedSizes(d); sizes.add(mine); sizes.add(OutputSize(percent: 33.3))
        check(SavedSizes(d).list == [OutputSize(name: "Blog", width: 1200), OutputSize(percent: 33.3)], "saved sizes are kept")
        sizes.add(OutputSize(name: "Web", width: 1200)); check(sizes.list.count == 2 && sizes.list[0].title == "Web (1200 wide)", "saving a size again renames it")
        sizes.remove(sizes.list[0]); check(SavedSizes(d).list == [OutputSize(percent: 33.3)], "saved sizes can be removed")
        d.removePersistentDomain(forName: own)
        check([("", "", false), ("0", "", false), ("abc", "", false), ("99999", "", false)].allSatisfy { OutputSize.make(name: "", percent: "", width: $0.0, height: $0.1, byPercent: $0.2) == nil }
              && OutputSize.make(name: "", percent: "0", width: "", height: "", byPercent: true) == nil, "sizes that make no sense are refused")
        let form = NSHostingView(rootView: AddSize(page: CGSize(width: 1800, height: 1120)) { _ in })
        form.frame = CGRect(origin: .zero, size: form.fittingSize)
        let formWindow = NSWindow(contentRect: form.frame, styleMask: .borderless, backing: .buffered, defer: false)
        formWindow.contentView = form; settle(); snapshot(form, output.appendingPathComponent("addsize.png"))

        var picked: Selection?, calls = 0
        let win = WindowInfo(id: 7, frame: CGRect(x: 100, y: 100, width: 300, height: 200))
        let o = OverlayView(size: CGSize(width: 900, height: 560), scale: 2, windows: [win]) { picked = $0; calls += 1 }
        o.adjusts = true
        let host = NSWindow(contentRect: o.frame, styleMask: .borderless, backing: .buffered, defer: false)
        host.contentView = o
        o.show(image, scale: 2)
        o.mouseDown(with: mouse(o, .leftMouseDown, CGPoint(x: 420, y: 330)))
        o.mouseDragged(with: mouse(o, .leftMouseDragged, CGPoint(x: 30, y: 80)))
        snapshot(o, output.appendingPathComponent("overlay.png"))
        o.mouseUp(with: mouse(o, .leftMouseUp, CGPoint(x: 30, y: 80)))
        check(picked == nil && calls == 0 && o.adjusting, "letting go leaves the area up, to be adjusted")
        key(o, "\r", 36)
        if case .area(let r)? = picked {
            check(r == CGRect(x: 30, y: 80, width: 390, height: 250), "dragging any direction selects the area")
            let cut = CaptureController.crop(image, points: r, scale: 2)!
            check(cut.width == 780 && cut.height == 500, "area is cut at full resolution")
            check(pixels(cut).colorAt(x: 100, y: 100) == plain.colorAt(x: 160, y: 260), "area is cut from the right place")
        } else { check(false, "dragging selects an area") }
        let o2 = OverlayView(size: CGSize(width: 900, height: 560), scale: 2, windows: [win]) { picked = $0; calls += 1 }
        o2.adjusts = true
        host.contentView = o2
        drag(o2, [CGPoint(x: 150, y: 150)])
        if case .window(let w)? = picked { check(w.id == 7, "clicking picks the window") } else { check(false, "clicking picks the window") }
        key(o2, "\u{1b}", 53)
        check(picked == nil && calls == 3, "Esc cancels")

        let o3 = OverlayView(size: CGSize(width: 900, height: 560), scale: 2, windows: [win]) { picked = $0; calls += 1 }
        o3.adjusts = true
        for p in [CGPoint(x: 50, y: 60), CGPoint(x: 50, y: 60), CGPoint(x: 120, y: 90), CGPoint(x: 350, y: 260)] { o3.follow(down: true, at: p) }
        for _ in 0..<5 { o3.follow(down: false, at: CGPoint(x: 350, y: 260)) }
        o3.confirm()
        if case .area(let r)? = picked { check(r == CGRect(x: 50, y: 60, width: 300, height: 200) && calls == 4, "a drag macOS never delivered still selects its area") }
        else { check(false, "a drag macOS never delivered still selects its area") }

        // The page inside a browser: made-up windows whose bars and pages have all sorts of colors.
        func browser(bar: CGFloat, page: CGFloat, line: CGFloat?, tall: CGFloat = 1, header: CGFloat? = nil, scale: Int = 2, top: CGFloat = 86, message: Bool = false, sidebar: Bool = false) -> CGImage {
            let w = 900 * scale, h = 600 * scale, s = CGFloat(scale)
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            func fill(_ g: CGFloat, _ x: CGFloat, _ y: CGFloat, _ wide: CGFloat, _ high: CGFloat) { c.setFillColor(CGColor(srgbRed: g, green: g, blue: g, alpha: 1)); c.fill(CGRect(x: x * s, y: CGFloat(h) - (y + high) * s, width: wide * s, height: high * s)) }
            fill(page, 0, 0, 900, 600); fill(bar * 0.85, 0, 0, 900, 40); fill(bar, 0, 40, 900, top - 40); fill(bar * 0.9, 100, 48, 700, 28)
            var y = top
            if let line { fill(line, 0, y, 900, tall); y += tall }
            if message { fill(bar, 0, y, 900, 56); fill(0.5, 200, y + 20, 300, 12); y += 56; fill(line ?? 0, 0, y, 900, tall); y += tall }
            if let header { fill(header, 0, y, 900, 64); fill(0.7, 0, y + 64, 900, 1) }
            fill(0.4, 0, y + 8, 60, 14)
            if sidebar { fill(bar, 0, 40, 200, 560) }
            return c.makeImage()!
        }
        func top(_ i: CGImage, _ s: CGFloat = 2) -> Int? { BrowserPage.top(of: i, scale: s, least: 60) }
        check(top(browser(bar: 1, page: 1, line: 0.9)) == 174 && top(browser(bar: 0.3, page: 0.3, line: 0.34)) == 174, "a page the same color as the browser's bars is still found, by the line between them")
        check(top(browser(bar: 1, page: 0.1, line: nil)) == 172 && top(browser(bar: 0.2, page: 1, line: 0.25, tall: 0.5)) == 173, "a page of another color is found, with or without a line")
        check(top(browser(bar: 1, page: 1, line: 0.9, header: 1)) == 174 && top(browser(bar: 1, page: 1, line: 0.9, header: 0.1)) == 174, "a page's own header stays part of the page")
        check(top(browser(bar: 1, page: 1, line: 0.9, top: 120)) == 242 && top(browser(bar: 1, page: 1, line: 0.9, message: true)) == 288, "bookmarks and a message bar are left out of the page")
        check(top(browser(bar: 1, page: 0.5, line: 0.9, scale: 1), 1) == 87, "the page is found on an ordinary screen too")
        check(top(browser(bar: 1, page: 1, line: nil)) == nil && top(browser(bar: 1, page: 0.2, line: 0.9, sidebar: true)) == nil, "when the page can't be told apart, nothing is guessed")
        check(BrowserPage.least("com.google.Chrome") == 60 && BrowserPage.least("com.apple.Safari") == 44 && BrowserPage.least("com.apple.finder") == nil && BrowserPage.least(nil) == nil, "browsers are known by name")
        do {
            let web = WindowInfo(id: 8, frame: CGRect(x: 100, y: 100, width: 700, height: 420), least: 60), page = CGRect(x: 100, y: 187, width: 700, height: 333)
            func fresh() -> OverlayView { let v = OverlayView(size: CGSize(width: 900, height: 560), scale: 2, windows: [web]) { picked = $0; calls += 1 }; host.contentView = v; v.show(image, scale: 2); return v }
            func gotPage() -> Bool { if case .page(let w)? = picked { return w.page == page }; return false }
            func gotWindow() -> Bool { if case .window(let w)? = picked { return w.id == 8 }; return false }
            let v = fresh()
            v.follow(down: false, at: CGPoint(x: 300, y: 300))
            check(v.offered == web.frame && v.choiceFrames.isEmpty, "the window under a still pointer is picked out exactly, with no choices until its page is found")
            v.found(page: page, in: 8)
            check(v.offered == web.frame && v.choiceFrames.count == 2, "over a browser the whole window comes first, and the page is offered")
            snapshot(v, output.appendingPathComponent("browser-window.png"))
            key(v, "\t", 48); check(v.offered == page, "Tab switches to only the page")
            snapshot(v, output.appendingPathComponent("browser-page.png"))
            let mid = v.choiceFrames.map { CGPoint(x: $0.midX, y: $0.midY) }
            guard mid.count == 2 else { check(false, "both choices are there to click"); return 1 }
            picked = nil; drag(v, [CGPoint(x: 300, y: 120)]); check(gotPage(), "then a click anywhere in the window takes the page")
            key(v, "\t", 48); check(v.offered == web.frame, "Tab goes back to the whole window")
            picked = nil; drag(v, [CGPoint(x: 300, y: 300)]); check(gotWindow(), "a click takes the whole window")
            v.refresh(); picked = nil; drag(v, [mid[1]]); check(gotPage(), "clicking Page only takes the page")
            key(v, "\t", 48); picked = nil; drag(v, [mid[0]]); check(gotWindow(), "clicking Whole window takes the window")
            picked = nil; let u = fresh(); u.found(page: page, in: 8); u.adjusts = false
            drag(u, [CGPoint(x: 200, y: 250), CGPoint(x: 400, y: 350)])
            if case .area(let r)? = picked { check(r == CGRect(x: 200, y: 250, width: 200, height: 100), "dragging over a browser still draws an area") } else { check(false, "dragging over a browser still draws an area") }
        }

        // Before it's used, an area can be resized and moved.
        func freshOverlay(recording: Bool = false) -> OverlayView {
            let v = OverlayView(size: CGSize(width: 900, height: 560), scale: 2, windows: [win], recording: recording) { picked = $0; calls += 1 }
        v.adjusts = true
            host.contentView = v
            v.show(image, scale: 2)
            return v
        }
        func spot4(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        picked = nil
        let callsBefore = calls, oa = freshOverlay()
        drag(oa, [CGPoint(x: 200, y: 150), CGPoint(x: 500, y: 350)])
        check(oa.adjusting && oa.area == spot4(200, 150, 300, 200), "a drawn area waits with its handles")
        snapshot(oa, output.appendingPathComponent("overlay-adjust.png"))
        drag(oa, [CGPoint(x: 500, y: 350), CGPoint(x: 540, y: 380)])
        check(oa.area == spot4(200, 150, 340, 230), "a corner handle resizes it")
        drag(oa, [CGPoint(x: 200, y: 265), CGPoint(x: 180, y: 300)])
        check(oa.area == spot4(180, 150, 360, 230), "a side handle moves that side only")
        drag(oa, [CGPoint(x: 300, y: 250), CGPoint(x: 250, y: 220)])
        check(oa.area == spot4(130, 120, 360, 230), "dragging inside moves it")
        drag(oa, [CGPoint(x: 300, y: 250), CGPoint(x: -500, y: -500)])
        check(oa.area == spot4(0, 0, 360, 230), "it stays on the screen")
        drag(oa, [CGPoint(x: 360, y: 230), CGPoint(x: 0, y: 0)])
        check(oa.area == spot4(0, 0, AreaEdit.least, AreaEdit.least), "it can't be turned inside out")
        key(oa, "", 124); key(oa, "", 125)
        check(oa.area == spot4(1, 1, AreaEdit.least, AreaEdit.least) && picked == nil && calls == callsBefore, "the arrow keys nudge it, and nothing is captured yet")
        key(oa, "\r", 36)
        if case .area(let r)? = picked { check(r == spot4(1, 1, AreaEdit.least, AreaEdit.least) && calls == callsBefore + 1, "Return captures the adjusted area") } else { check(false, "Return captures the adjusted area") }
        picked = nil
        let ob = freshOverlay()
        drag(ob, [CGPoint(x: 500, y: 300), CGPoint(x: 700, y: 450)])
        drag(ob, [CGPoint(x: 600, y: 400)])
        check(picked == nil, "one click inside captures nothing")
        drag(ob, [CGPoint(x: 600, y: 400)])
        if case .area(let r)? = picked { check(r == spot4(500, 300, 200, 150), "a double-click inside captures it") } else { check(false, "a double-click inside captures it") }
        picked = nil
        let oc = freshOverlay()
        drag(oc, [CGPoint(x: 500, y: 300), CGPoint(x: 700, y: 450)])
        drag(oc, [CGPoint(x: 150, y: 150)])
        check(picked == nil && !oc.adjusting && oc.area == nil, "a click off the area lets go of it, and doesn't capture the window there")
        drag(oc, [CGPoint(x: 520, y: 310), CGPoint(x: 700, y: 450)])
        drag(oc, [CGPoint(x: oc.captureButton.midX, y: oc.captureButton.midY)])
        if case .area(let r)? = picked { check(r == spot4(520, 310, 180, 140), "the Capture button captures it") } else { check(false, "the Capture button captures it") }
        picked = nil
        drag(freshOverlay(recording: true), [CGPoint(x: 500, y: 300), CGPoint(x: 700, y: 450)])
        if case .area(let r)? = picked { check(r == spot4(500, 300, 200, 150), "an area to record goes straight to the Record button, where it has handles") } else { check(false, "an area to record is chosen on release") }
        picked = nil
        do {
            let was = Prefs.defaults.object(forKey: Dim.key)
            defer { Prefs.defaults.set(was, forKey: Dim.key) }
            Prefs.defaults.set(20.0, forKey: Dim.key); let low = (Dim.waiting, Dim.chosen)
            Prefs.defaults.set(400.0, forKey: Dim.key); let high = Dim.chosen
            Prefs.defaults.set(0.0, forKey: Dim.key); let off = Dim.chosen
            Prefs.defaults.removeObject(forKey: Dim.key)
            check(low.1 == 0.2 && low.0 == 0.1 && high == 0.9 && off == 0 && Dim.chosen == 0.65, "how dark it goes can be set, from none to 90%, and is 65% to begin with")
            let v = NSHostingView(rootView: Form { DimSettings() }.formStyle(.grouped)); v.frame = CGRect(x: 0, y: 0, width: 520, height: 320)
            v.layoutSubtreeIfNeeded(); v.display(); snapshot(v, output.appendingPathComponent("dimming.png"))
            // The area keeps its own colors and everything around it goes clearly dark.
            let o = freshOverlay(); let waiting = o.dimming
            o.press(CGPoint(x: 500, y: 300)); o.drag(to: CGPoint(x: 700, y: 450))
            let r = o.area ?? .zero
            func covers(_ p: CGPoint) -> CGFloat { o.subviews.filter { !$0.isHidden && $0.frame.contains(p) && $0.layer?.contents == nil }.compactMap { $0.layer?.backgroundColor?.alpha }.max() ?? 0 }
            check(waiting < 0.4 && o.dimming >= 0.6 && covers(CGPoint(x: r.midX, y: r.midY)) < 0.02 && [CGPoint(x: r.midX, y: r.minY - 9), CGPoint(x: r.midX, y: r.maxY + 40), CGPoint(x: r.minX - 9, y: r.midY), CGPoint(x: r.maxX + 9, y: r.midY)].allSatisfy { covers($0) >= 0.6 }, "while an area is chosen it keeps its colors, and everything around it is clearly darker than before")
            let line = o.subviews.compactMap { $0 as? AreaOutline }.first
            check(line?.isHidden == false && line?.frame == r.insetBy(dx: -AreaOutline.width, dy: -AreaOutline.width) && line?.isRunning == AreaOutline.moves, "a dashed outline goes just outside the area, with its light running")
            let lit = Prefs.defaults.object(forKey: AreaOutline.key)
            Prefs.defaults.set(false, forKey: AreaOutline.key); o.drag(to: CGPoint(x: 710, y: 460))
            check(line?.isRunning == false && line?.isHidden == false, "the light can be turned off, leaving the dashes still")
            Prefs.defaults.set(true, forKey: AreaOutline.key); o.drag(to: CGPoint(x: 700, y: 450))
            Prefs.defaults.set(lit, forKey: AreaOutline.key)
        }
        picked = nil
        let quick = freshOverlay(); quick.adjusts = false
        drag(quick, [CGPoint(x: 500, y: 300), CGPoint(x: 700, y: 450)])
        if case .area(let r)? = picked { check(r == spot4(500, 300, 200, 150) && !Prefs.adjustArea, "with adjusting off, as it is to begin with, letting go captures at once") } else { check(false, "with adjusting off, letting go captures at once") }
        let ring = spot4(100, 100, 300, 200)
        check(AreaEdit.grip(at: CGPoint(x: 180, y: 101), on: ring, shaped: false, inside: false) == .body && AreaEdit.grip(at: CGPoint(x: 250, y: 200), on: ring, shaped: false, inside: false) == nil
              && AreaEdit.grip(at: CGPoint(x: 398, y: 302), on: ring, shaped: false, inside: false) == .bottomRight && AreaEdit.grip(at: CGPoint(x: 250, y: 100), on: ring, shaped: true) == .body,
              "a recording's outline is held by its line and handles, leaving the inside free")
        let wide = AreaEdit.move(.bottomRight, spot4(100, 100, 320, 180), by: CGPoint(x: 5, y: 300), in: spot4(0, 0, 900, 560), shape: CGSize(width: 16, height: 9))
        check(wide.origin == CGPoint(x: 100, y: 100) && abs(wide.width / wide.height - 16.0 / 9) < 0.001 && wide.maxY <= 560 && wide.height > 400, "with a set size, a corner keeps the shape")
        do {
            // The pointers to choose from. Each is measured, large, against the exact spot it promises.
            let was = Prefs.defaults.object(forKey: AreaPointer.key)
            defer { Prefs.defaults.set(was, forKey: AreaPointer.key) }
            Prefs.defaults.removeObject(forKey: AreaPointer.key)
            check(AreaPointer.chosen == .k && AreaPointer.now().hotSpot == KCursor.tip, "the k is the pointer to begin with, and its spot is the tip of the arrow")
            Prefs.defaults.set("gone", forKey: AreaPointer.key)
            check(AreaPointer.chosen == .k, "a pointer that isn't known is the k")
            /// Whether there's ink at a place in the picture, in the pointer's own points.
            func ink(_ p: AreaPointer, _ c: Grip = .topLeft) -> (CGFloat, CGFloat) -> Bool {
                let k: CGFloat = 8, n = Int(p.size * k), rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                p.image(at: c, scale: k).draw(in: NSRect(x: 0, y: 0, width: n, height: n)); NSGraphicsContext.restoreGraphicsState()
                return { x, y in let i = Int(x * k), j = Int(y * k); return i >= 0 && j >= 0 && i < n && j < n && (rep.colorAt(x: i, y: j)?.alphaComponent ?? 0) > 0.5 }
            }
            for p in [AreaPointer.crosshair, .target, .viewfinder, .bright, .classic] {
                let on = ink(p), c = p.size / 2
                func reach(_ dx: CGFloat, _ dy: CGFloat) -> CGFloat { stride(from: c - 0.1, to: 0, by: -0.1).first { d in stride(from: -c + 0.1, to: c, by: 0.4).contains { on(c + dx * d + dy * $0, c + dy * d + dx * $0) } } ?? 0 }
                let all = [reach(1, 0), reach(-1, 0), reach(0, 1), reach(0, -1)]
                check(p.cursor().hotSpot == CGPoint(x: c, y: c) && on(c, c) && all.max()! - all.min()! < 0.25 && all.min()! > 5 && all.max()! < c, "the \(p.title) pointer is exactly centred on its spot, and nothing is cut off")
            }
            do {
                let on = ink(.k), t = KCursor.tip, along = stride(from: CGFloat(0.4), to: 22, by: 0.4)
                // Nothing of the k is past the corner but the two short lines, which start clear of it, and nothing is cut off.
                let outside = along.allSatisfy { !on(t.x - 1.8 - $0, t.y - 0.3) && !on(t.x + 0.3, t.y + 1.8 + $0) }
                let edges = stride(from: CGFloat(0), to: KCursor.size, by: 0.2).allSatisfy { !on($0, 0.05) && !on($0, KCursor.size - 0.05) && !on(0.05, $0) && !on(KCursor.size - 0.05, $0) }
                check(on(t.x - 0.3, t.y + 0.3) && on(t.x - 5, t.y + 0.3) && on(t.x - 0.3, t.y + 5) && outside && edges, "the corner of the k's arrow is exactly the corner of the area")
            }
            for g in [Grip.topLeft, .topRight, .bottomRight, .bottomLeft] {
                let on = ink(.corner, g), s = AreaPointer.corner.spot(at: g), h: CGFloat = g.dx > 0 ? -1 : 1, v: CGFloat = g.dy > 0 ? -1 : 1
                let clear = stride(from: CGFloat(0.3), to: 20, by: 0.5).allSatisfy { a in stride(from: CGFloat(0.3), to: 20, by: 0.5).allSatisfy { b in !on(s.x + h * a, s.y + v * b) } }
                check(clear && on(s.x - h * 0.3, s.y + v * 5) && on(s.x + h * 5, s.y - v * 0.3), "the Corner pointer touches the \(g) corner from outside, covering nothing inside")
            }
            let tip = ink(.arrow), at = AreaPointer.arrow.spot()
            check(tip(at.x + 0.3, at.y + 0.9) && !tip(at.x - 1.6, at.y) && !tip(at.x, at.y - 1.6), "the Arrow's tip is its spot")
            check(AreaPointer.allCases.allSatisfy { p in let i = p.cursor().image.size; return i.width == p.size && i.width <= 64 }, "every pointer can be made")
            // Their colors go with the toolbar's look, and changing it changes them.
            let look = ToolbarPrefs.shared.theme
            func light(_ c: NSColor) -> CGFloat { func f(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }; let c = c.usingColorSpace(.sRGB)!; return 0.2126 * f(c.redComponent) + 0.7152 * f(c.greenComponent) + 0.0722 * f(c.blueComponent) }
            func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat { let x = light(a), y = light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
            check(ToolbarTheme.all.allSatisfy { contrast($0.pointer.edge, $0.pointer.body) > 7 && contrast($0.pointer.edge, $0.pointer.line) > 3.5 }, "in every look the pointer has a dark edge and a light body, so it shows on any screen")
            var arrows: [NSCursor] = []
            for t in ToolbarTheme.all { ToolbarPrefs.shared.theme = t; arrows.append(AreaPointer.now()) }
            ToolbarPrefs.shared.theme = ToolbarTheme.all[1]
            let tipColor = NSBitmapImageRep(data: AreaPointer.k.image(scale: 8).tiffRepresentation!)!, scaleX = CGFloat(tipColor.pixelsWide) / KCursor.size
            let seen = tipColor.colorAt(x: Int((KCursor.tip.x - 2.6) * scaleX), y: Int((KCursor.tip.y + 2.6) * scaleX))?.usingColorSpace(.sRGB)
            check(Set(arrows.map(ObjectIdentifier.init)).count == ToolbarTheme.all.count && (seen.map { $0.redComponent > 0.9 && $0.greenComponent < 0.35 && $0.blueComponent > 0.7 } ?? false), "changing the toolbar's look changes the pointer's colors with it")
            let shots = NSHostingView(rootView: Form { PointerSettings() }.formStyle(.grouped)); shots.frame = CGRect(x: 0, y: 0, width: 520, height: 320)
            shots.layoutSubtreeIfNeeded(); shots.display(); snapshot(shots, output.appendingPathComponent("pointers-neon.png"))
            ToolbarPrefs.shared.theme = look
            // The area's corners are exactly where the button went down and where it came up, whichever way it's dragged.
            Prefs.defaults.set("corner", forKey: AreaPointer.key)
            var exact = true, turned: [Grip] = []
            for to in [CGPoint(x: 640.5, y: 470.5), CGPoint(x: 210.5, y: 480), CGPoint(x: 230, y: 90.5), CGPoint(x: 700, y: 101)] {
                let o = freshOverlay(recording: true), from = CGPoint(x: 400.5, y: 300)
                func event(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: o.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: o.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
                picked = nil
                o.mouseDown(with: event(.leftMouseDown, from)); o.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)))
                o.mouseUp(with: event(.leftMouseUp, to)); turned.append(o.corner)
                if case .area(let r)? = picked { exact = exact && r == CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y)) } else { exact = false }
            }
            check(exact, "the area runs exactly from where the button went down to where it was let go, to the half point")
            check(turned == [.bottomRight, .bottomLeft, .topLeft, .topRight], "the Corner pointer turns to the corner being dragged")
            picked = nil
            let far = freshOverlay(recording: true)
            drag(far, [CGPoint(x: 500, y: 300), CGPoint(x: far.bounds.maxX - 0.5, y: far.bounds.maxY - 0.5)])
            if case .area(let r)? = picked { check(r.maxX == far.bounds.maxX && r.maxY == far.bounds.maxY, "the last pixels at the screen's edges can be chosen") } else { check(false, "the last pixels at the screen's edges can be chosen") }
            picked = nil
            let v = NSHostingView(rootView: Form { PointerSettings() }.formStyle(.grouped)); v.frame = CGRect(x: 0, y: 0, width: 520, height: 320)
            v.layoutSubtreeIfNeeded(); v.display(); snapshot(v, output.appendingPathComponent("pointers.png"))
        }
        if let big = KCursor.image(size: 256).tiffRepresentation, let rep = NSBitmapImageRep(data: big) {
            try? rep.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("cursor.png"))
        }
        picked = nil

        // A set size: every capture has the same shape and comes out the same.
        SavedSizes.shared.current = OutputSize(width: 1280, height: 720)
        func result(_ r: CGRect) -> CGSize {
            let model = EditorModel(image: CaptureController.crop(image, points: r, scale: 2)!, scale: 2)
            model.startAtCurrentSize()
            return sizeOf(model.png)
        }
        let target = CGSize(width: 1280, height: 720)
        func overlay() -> OverlayView {
            let v = OverlayView(size: CGSize(width: 900, height: 560), scale: 2, windows: [win]) { picked = $0; calls += 1 }
        v.adjusts = true
            host.contentView = v
            v.show(image, scale: 2)
            return v
        }
        for (a, b) in [(CGPoint(x: 30, y: 40), CGPoint(x: 430, y: 90)), (CGPoint(x: 800, y: 500), CGPoint(x: 333, y: 471)), (CGPoint(x: 700, y: 400), CGPoint(x: 899, y: 559)), (CGPoint(x: 11, y: 13), CGPoint(x: 74, y: 30))] {
            picked = nil
            let v = overlay()
            drag(v, [a, b]); v.confirm()
            if case .area(let r)? = picked {
                check(CGRect(x: 0, y: 0, width: 900, height: 560).insetBy(dx: -0.01, dy: -0.01).contains(r) && result(r) == target, "a drag to \(Int(b.x)),\(Int(b.y)) comes out 1280×720")
            } else { check(false, "a drag selects an area with a set size") }
        }
        picked = nil
        let o4 = overlay(); o4.follow(down: false, at: CGPoint(x: 880, y: 20)); snapshot(o4, output.appendingPathComponent("overlay-size.png"))
        drag(o4, [CGPoint(x: 880, y: 20)])
        if let was = o4.area {
            drag(o4, [CGPoint(x: was.minX, y: was.maxY), CGPoint(x: was.minX + 60, y: was.maxY - 10)])
            let now = o4.area ?? .zero
            check(now.width < was.width && abs(now.width / now.height - 16.0 / 9) < 0.001 && now.maxX == 900 && now.minY == 0, "a corner of a set-size box resizes it in shape")
        } else { check(false, "a click with a set size places the box to adjust") }
        o4.confirm()
        if case .area(let r)? = picked { check(r.maxX == 900 && r.minY == 0 && result(r) == target, "a click captures the box, kept on the screen") } else { check(false, "a click captures the box") }
        SavedSizes.shared.current = OutputSize(width: 400, height: 300); picked = nil
        let o7 = overlay()
        drag(o7, [CGPoint(x: 450, y: 280)]); o7.confirm()
        if case .area(let r)? = picked { check(r == CGRect(x: 250, y: 130, width: 400, height: 300) && result(r) == CGSize(width: 400, height: 300), "the box is centered on the pointer") } else { check(false, "the box is centered") }
        let o5 = overlay()
        SavedSizes.shared.current = .full
        key(o5, "", 124); check(SavedSizes.shared.current == OutputSize.common[0], "right arrow picks the next size")
        key(o5, "", 123); key(o5, "", 123); check(SavedSizes.shared.current == SavedSizes.shared.all.last, "left arrow goes back and around")
        SavedSizes.shared.current = .full; snapshot(overlay(), output.appendingPathComponent("overlay-free.png"))

        let o6 = overlay(); var repeats = 0
        key(o6, "r"); o6.onLast = { repeats += 1 }; key(o6, "r")
        check(repeats == 1, "R picks the last area, when there is one")
        snapshot(o6, output.appendingPathComponent("overlay-again.png"))
        LastArea.defaults = UserDefaults(suiteName: suite)!
        check(LastArea.saved == nil, "no last area to begin with")
        let spot = LastArea(rect: CGRect(x: 10.5, y: 20, width: 640, height: 360), display: 0xFFFF_FFF0, screen: CGSize(width: 1, height: 1))
        LastArea.saved = spot
        check(LastArea.saved == spot && spot.place == nil, "the last area is kept, and not used if its screen is gone")

        m.pick(size: OutputSize(width: 1280, height: 720))
        key(c, "c"); drag(c, [CGPoint(x: 20, y: 70), CGPoint(x: 420, y: 100)])
        check(m.state.crop.width == 800 && m.state.crop.height == 450 && sizeOf(m.png) == target, "cropping keeps the set shape")
        m.undo(); m.undo()

        settingsChecks(output)
        projectChecks(output)
        logoChecks(output)
        recentChecks(output)
        countdownChecks(output)
        redactChecks()
        print(failures == 0 ? "All checks passed" : "\(failures) failed")
        return failures == 0 ? 0 : 1
    }
}
#endif
