import AppKit
import AVFoundation

/// Times the slow-prone parts on a made-up screen the size of this Mac's: KOOLSHOT_TEST=speed koolShot --selftest <folder>
extension SelfTest {
    static func bigScreen(_ w: Int, _ h: Int) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let page = sample()
        for x in stride(from: 0, to: w, by: page.width) { for y in stride(from: 0, to: h, by: page.height) { c.draw(page, in: CGRect(x: x, y: y, width: page.width, height: page.height)) } }
        return c.makeImage()!
    }

    static func speed(_ output: URL) -> Int32 {
        let w = 4480, h = 2520, image = bigScreen(w, h), size = CGSize(width: w / 2, height: h / 2)
        func time(_ name: String, _ n: Int = 20, _ body: () -> Void) {
            body()
            var t: [Double] = []
            for _ in 0..<n { let a = CACurrentMediaTime(); autoreleasepool { body() }; t.append((CACurrentMediaTime() - a) * 1000) }
            t.sort()
            print(String(format: "%-58@ median %7.1f ms   worst %7.1f ms", name as NSString, t[n / 2], t[n - 1]))
        }
        var last: CGContext?
        func keep(_ name: String) { try? last?.makeImage()?.png(scale: 1)?.write(to: output.appendingPathComponent(name)) }
        /// Draws as the window would, into the same kind of picture the screen uses. Zoom below 1 shrinks to fit.
        func render(_ v: NSView, _ zoom: CGFloat = 1, _ r: CGRect? = nil) -> () -> Void {
            let r = r ?? v.bounds, k = 2 * zoom, wide = Int(r.width * k), high = Int(r.height * k)
            let c = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.translateBy(x: 0, y: CGFloat(high)); c.scaleBy(x: k, y: -k); c.translateBy(x: -r.minX, y: -r.minY)
            let g = NSGraphicsContext(cgContext: c, flipped: true)
            return { NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g; c.saveGState(); v.draw(r); c.restoreGState(); NSGraphicsContext.restoreGraphicsState(); last = c }
        }

        // Selecting an area: one step of a drag.
        let o = OverlayView(size: size, scale: 2, windows: []) { _ in }
        let ow = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        ow.isReleasedWhenClosed = false; ow.contentView = o
        o.show(image, scale: 2)
        ow.orderBack(nil); ow.alphaValue = 0
        var x: CGFloat = 0
        o.press(CGPoint(x: 100, y: 100))
        time("selection screen, one step of a drag", 120) { x += 7; o.drag(to: CGPoint(x: 300 + x, y: 300 + x / 2)); ow.displayIfNeeded(); CATransaction.flush() }
        ow.orderOut(nil)

        time("open the editor", 8) { _ = EditorWindowController(image: image, scale: 2, screen: nil) }
        let e = EditorWindowController(image: image, scale: 2, screen: nil), m = e.model
        func redraws(_ what: String) {
            time("editor, \(what), whole picture shrunk to fit", 20, render(e.canvas, 0.45))
            time("editor, \(what), part of it at 100%", 20, render(e.canvas, 1, CGRect(x: 200, y: 100, width: 1100, height: 700)))
        }
        redraws("no marks")
        for i in 0..<8 { m.update(Annotation(tool: [.arrow, .rect, .oval, .text][i % 4], points: [CGPoint(x: 300 + i * 400, y: 300), CGPoint(x: 600 + i * 400, y: 900)], color: .red, level: 1, text: "Note")) }
        redraws("8 marks")
        m.update(Annotation(tool: .blur, points: [CGPoint(x: 100, y: 100), CGPoint(x: 900, y: 500)], color: .red, level: 1))
        redraws("8 marks and blur"); keep("editor.png")
        // A dragged mark changes every time, so nothing can be reused from the last redraw.
        var step = 0
        let draw = render(e.canvas, 0.45)
        time("editor, dragging a mark", 40) { step += 1; var a = m.state.marks[0]; a.points[1].x += CGFloat(step % 9); m.update(a); draw() }
        keep("editor-fit.png")
        time("draw the final picture", 8) { _ = m.picture }
        let p = m.picture!
        time("write it as PNG", 5) { _ = p.png(scale: 2) }
        print("      PNG is \(p.png(scale: 2)!.count / 1024) KB")
        return 0
    }

    /// Run by the sandboxed app itself, to see that everything it needs is allowed.
    static func sandbox() -> Int32 {
        let fm = FileManager.default
        var bad = 0
        func check(_ what: String, _ body: () throws -> Bool) {
            var ok = false, why = ""
            do { ok = try body() } catch { why = " (\(error.localizedDescription))" }
            if !ok { bad += 1 }
            print("\(ok ? "ok  " : "FAIL")  \(what)\(why)")
        }
        check("runs in the sandbox") { Prefs.sandboxed }
        check("can't read the rest of the home folder") { (try? fm.contentsOfDirectory(atPath: "/Users/\(NSUserName())/Documents")) == nil }
        check("saves to Pictures") {
            let made = !fm.fileExists(atPath: Prefs.standardFolder.path)
            try fm.createDirectory(at: Prefs.standardFolder, withIntermediateDirectories: true)
            let u = Prefs.standardFolder.appendingPathComponent("sandbox-test-\(UUID().uuidString).png")
            try sample().png(scale: 2)!.write(to: u)
            let there = fm.fileExists(atPath: u.path)
            try fm.removeItem(at: u)
            if made { rmdir(Prefs.standardFolder.path) } // only goes if it's empty
            return there
        }
        // Stands in for a folder picked by the user, which only a real click in the Open panel can grant.
        check("remembers a folder after a restart") {
            let u = fm.temporaryDirectory.appendingPathComponent("chosen")
            try fm.createDirectory(at: u, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: u) }
            var stale = false
            let back = try URL(resolvingBookmarkData: try u.bookmarkData(options: .withSecurityScope), options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
            return back.startAccessingSecurityScopedResource() && back.lastPathComponent == "chosen"
        }
        check("makes and reads a recording's folder") {
            try fm.createDirectory(at: Recorder.folder, withIntermediateDirectories: true)
            let u = Recorder.folder.appendingPathComponent("test.txt")
            try Data("x".utf8).write(to: u); try fm.removeItem(at: u)
            return true
        }
        check("exports a marked-up video") {
            let folder = fm.temporaryDirectory.appendingPathComponent("video-test")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: folder) }
            let from = folder.appendingPathComponent("a.mp4"), to = folder.appendingPathComponent("b.mp4")
            return waitFor {
                try await movie(from)
                let (clip, first) = try await Clip.load(from, owned: false)
                let m = EditorModel(image: first, scale: 2)
                m.update(Annotation(tool: .blur, points: [.zero, CGPoint(x: 600, y: 600)], color: .red, level: 1))
                try await VideoExport.run(clip.asset, state: m.state, scale: 2, step: clip.step, to: to) { _ in }
                return fm.fileExists(atPath: to.path)
            } == true
        }
        check("an AI tool on this Mac can reach AI control") { controlReach() }
        check("reads text in a picture") { try recognizeText(in: sample()).contains("Order summary") }
        check("sees windows for click-to-capture") { !(CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).isEmpty }
        return bad == 0 ? 0 : 1
    }
}
