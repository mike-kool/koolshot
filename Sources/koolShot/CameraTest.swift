#if !STORE || CHECKS
import AppKit
import AVFoundation

/// The camera picture: lined up with the recording, shown in the editor, saved into the video, and kept in a project.
/// The camera itself isn't used; a made-up camera file stands in for it.
extension SelfTest {
    private static func wait(_ limit: Double = 60, _ done: () -> Bool) { let end = Date().addingTimeInterval(limit); while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
    private static let frames = 135

    /// 4.5 seconds from a camera: all one gray, getting lighter over a second and a half and then starting again. Its clock starts at an arbitrary moment, as a real one's does.
    private static func cameraMovie(_ url: URL, startingAt start: Double) async throws {
        try? FileManager.default.removeItem(at: url)
        let w = 640, h = 480
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoColorPropertiesKey: VideoExport.colors])
        let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        let zero = CMTime(seconds: start, preferredTimescale: 600)
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: zero)
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, feed.pixelBufferPool!, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!),
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.setFillColor(gray: shade(i), alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            CVPixelBufferUnlockBaseAddress(b!, [])
            feed.append(b!, withPresentationTime: zero + CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }
    private static func shade(_ i: Int) -> CGFloat { 0.1 + 0.7 * CGFloat(i % 45) / 45 }
    /// How each of its pictures looks once decoded, which isn't quite what was drawn.
    private static var seen: [CGFloat] = []
    private static func measure(_ url: URL) {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        seen = (0..<frames).map { i in color(waitFor { try await g.image(at: CMTime(value: CMTimeValue(i * 20 + 10), timescale: 600)).image }, 0.5, 0.5)?.redComponent ?? -1 }
    }
    /// The gray a camera picture should have at a moment of the recording, when the camera started `lead` seconds before it.
    private static func red(_ t: Double, lead: Double) -> CGFloat { seen[Int(min(max(((t + lead) * 30 + 0.001).rounded(.down), 0), Double(frames - 1)))] }
    private static func color(_ i: CGImage?, _ x: CGFloat, _ y: CGFloat) -> NSColor? {
        i.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(x * CGFloat($0.width)), y: Int(y * CGFloat($0.height)))?.usingColorSpace(.sRGB) }
    }
    private static func isCamera(_ c: NSColor?, _ want: CGFloat) -> Bool {
        guard let c else { return false }
        return abs(c.redComponent - c.blueComponent) < 0.05 && abs(c.redComponent - c.greenComponent) < 0.05 && abs(c.redComponent - want) < 0.035
    }

    static func cameraChecks(_ output: URL, _ movie: URL) {
        let fm = FileManager.default, folder = output.appendingPathComponent("camera")
        try? fm.removeItem(at: folder); try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let d = Prefs.defaults, old = ["cameraCorner", "cameraSize", "cameraShape"].map { ($0, d.object(forKey: $0)) }
        defer { for (k, v) in old { d.set(v, forKey: k) } }
        d.set(0, forKey: "cameraCorner"); d.set(1, forKey: "cameraSize"); d.set(0, forKey: "cameraShape")
        let id = UUID().uuidString, rec = folder.appendingPathComponent(id + "-both.mp4"), raw = folder.appendingPathComponent(id + ".camera-raw.mov")
        try? fm.copyItem(at: movie, to: rec)

        // The camera started half a second before the screen's first picture.
        _ = waitFor { try await cameraMovie(raw, startingAt: 1000) }
        measure(raw)
        print("      camera grays: " + [0, 15, 44, 45, 75, 134].map { String(format: "%.3f", seen[$0]) }.joined(separator: " "))
        guard let cam = waitFor(40, { await CameraRecorder.align((raw, 1000), to: rec, firstFrame: 1000.5) }) ?? nil else { check(false, "the camera is lined up with the recording"); return }
        check(cam == CameraRecorder.file(for: rec) && cam.lastPathComponent == id + ".camera.mov" && !fm.fileExists(atPath: raw.path), "the camera is lined up and kept beside its recording")
        guard let (clip, first) = waitFor(40, { try await Clip.load(rec, owned: true, camera: cam) }), clip.camera != nil else { check(false, "a recording loads with its camera"); return }
        let e = EditorWindowController(image: first, scale: 2, screen: nil, clip: clip), m = e.model
        let unit = CGRect(x: 0.7, y: 0.6, width: 0.2, height: 0.3)
        m.startCamera(at: unit)
        func place(_ a: Annotation?) -> CGRect { a.map { rectBetween($0.points[0], $0.points[1]) } ?? .zero }
        let box = place(m.cameraMark), tall = 0.3 * CGFloat(first.height)
        let placed: Bool = abs(box.minX - 1260) < 1 && abs(box.height - tall) < 1
        check(placed && !m.canUndo && m.cameraMark?.span == nil,
              "the camera picture starts where it was on screen, for the whole recording")
        func shown(_ x: CGFloat, _ y: CGFloat) -> NSColor? { color(m.fullPicture, x, y) }
        clip.seek(2); wait(5) { isCamera(shown(0.8, 0.75), red(2, lead: 0.5)) }
        check(isCamera(shown(0.8, 0.75), red(2, lead: 0.5)), "the editor shows the camera's picture for the moment at the playhead")
        check(!isCamera(shown(0.703, 0.605), red(2, lead: 0.5)), "a round camera picture leaves its corners clear")
        clip.seek(0); wait(5) { isCamera(shown(0.8, 0.75), red(0, lead: 0.5)) }
        check(isCamera(shown(0.8, 0.75), red(0, lead: 0.5)), "what the camera took before the recording began is skipped")

        // Shape, removing, putting back.
        m.pick(camera: .rounded)
        let wide = place(m.cameraMark)
        let kept: Bool = abs(wide.width - wide.height * 4 / 3) < 1 && abs(wide.midX - box.midX) < 1
        check(m.cameraMark?.cameraShape == CameraShape.rounded && kept, "changing its shape keeps it where it is")
        m.undo()
        check(m.cameraMark?.cameraShape == CameraShape.circle, "and can be undone")
        m.toggleCamera()
        check(m.cameraMark == nil && !isCamera(shown(0.8, 0.75), red(0, lead: 0.5)), "the camera picture can be taken out")
        m.undo()
        check(m.cameraMark != nil, "and put back")
        m.selected = m.cameraMark?.id
        m.duplicateSelected()
        check(m.state.marks.filter { $0.tool == .camera }.count == 1, "there is only ever one camera picture")
        m.pick(color: 3); m.pick(level: 2)
        check(place(m.cameraMark) == box, "colors and sizes for other marks leave it alone")
        m.selected = nil

        // Playing.
        clip.seek(1); wait(3) { false }
        clip.play(0...4); wait(1.2) { false }
        let at = clip.time, live = color(clip.cameraFrame, 0.5, 0.5)
        clip.pause()
        let inStep: Bool = abs((live?.redComponent ?? -1) - red(at, lead: 0.5)) < 0.1
        check(clip.playing == false && inStep, "while playing, the camera keeps in step")
        print(String(format: "      playing at %.2f s: camera red %.3f, expected %.3f", at, live?.redComponent ?? -1, red(at, lead: 0.5)))

        // Saved into the video.
        func save(_ name: String, _ ed: EditorWindowController, _ format: VideoFormat = .mp4) -> AVAssetImageGenerator? {
            let out = folder.appendingPathComponent(name)
            var ok: Bool?
            ed.saveVideo(to: out, plan: ed.plan(.online, 25, format)) { ok = $0 }
            wait { ok != nil }
            guard ok == true else { return nil }
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: out))
            g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            return g
        }
        func frame(_ g: AVAssetImageGenerator?, _ t: Double) -> CGImage? { g.flatMap { g in waitFor { try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image } } }
        let whole = save("with-camera.mp4", e)
        let f2 = frame(whole, 2), f35 = frame(whole, 3.5)
        let a1 = isCamera(color(f2, 0.8, 0.75), red(2, lead: 0.5)), a2 = isCamera(color(f35, 0.8, 0.75), red(3.5, lead: 0.5))
        check(a1 && a2, "the saved video has the camera picture, in step")
        let b1 = isCamera(color(f2, 0.703, 0.605), red(2, lead: 0.5)), b2 = isCamera(color(f2, 0.3, 0.3), red(2, lead: 0.5))
        check(!b1 && !b2, "and only inside its shape")
        if let f = f2 { try? f.png(scale: 1)?.write(to: output.appendingPathComponent("camera-saved.png")) }
        if let f = m.fullPicture { try? f.png(scale: 1)?.write(to: output.appendingPathComponent("camera-editor.png")) }
        snapshot(e.window!.contentView!, output.appendingPathComponent("camera-window.png"))

        // Hidden for part of the time, with the ends trimmed off.
        if var c = m.cameraMark { m.checkpoint(); c.span = 1.5...3; m.update(c) }
        m.setTrim(1...3.5)
        let part = save("camera-part.mp4", e)
        let p1 = isCamera(color(frame(part, 0.2), 0.8, 0.75), red(1.2, lead: 0.5)), p2 = isCamera(color(frame(part, 1), 0.8, 0.75), red(2, lead: 0.5))
        let p3 = isCamera(color(frame(part, 2.3), 0.8, 0.75), red(3.3, lead: 0.5))
        check(!p1 && p2 && !p3,
              "it shows only for the time it's set to, and stays in step when the start is trimmed")
        let gif = folder.appendingPathComponent("camera.gif")
        var made: Bool?
        e.saveVideo(to: gif, plan: e.plan(.online, 25, .gif)) { made = $0 }
        wait { made != nil }
        let pictures = CGImageSourceCreateWithURL(gif as CFURL, nil)
        let middle = pictures.flatMap { CGImageSourceCreateImageAtIndex($0, CGImageSourceGetCount($0) / 2, nil) }
        let g = color(middle, 0.8, 0.75)
        let gray: Bool = (g?.redComponent ?? 1) < 0.9 && abs((g?.redComponent ?? 0) - (g?.blueComponent ?? 1)) < 0.1
        check(made == true && gray, "a GIF has the camera picture too")

        // In a project.
        let project = folder.appendingPathComponent("with-camera.koolshot")
        var ok: Bool?
        e.writeProject(to: project, fresh: true) { ok = $0 }
        wait { ok != nil }
        let inside = project.appendingPathComponent("camera.mov")
        check(ok == true && fm.fileExists(atPath: inside.path) && (try? Project.read(project))?.camera == inside, "a project keeps the camera's own recording")
        e.window?.close()
        check(!fm.fileExists(atPath: cam.path) && !fm.fileExists(atPath: rec.path) && fm.fileExists(atPath: inside.path), "closing the window removes the temporary camera file, not the project's")
        if let again = waitFor(40, { try await EditorWindowController.open(project: project) }) {
            let c = again.model.cameraMark
            let same: Bool = c?.span == 1.5...3 && place(c) == box
            check(again.model.clip?.camera != nil && same && !again.model.dirty, "it opens with the camera picture where it was left")
            again.model.setTrim(0...4)
            let fromProject = frame(save("camera-from-project.mp4", again), 2)
            check(isCamera(color(fromProject, 0.8, 0.75), red(2, lead: 0.5)), "and still saves a video with it")
            again.window?.close()
            check(fm.fileExists(atPath: inside.path), "closing a project never removes its camera recording")
        } else { check(false, "a project with a camera opens") }
        // Without its camera file, the rest still opens.
        try? fm.removeItem(at: inside)
        if let bare = waitFor(40, { try await EditorWindowController.open(project: project) }) {
            check(bare.model.clip?.camera == nil && bare.model.cameraMark == nil, "a project whose camera file is gone opens without the camera picture")
            bare.window?.close()
        } else { check(false, "a project whose camera file is gone still opens") }

        // The camera started after the recording did.
        let late = folder.appendingPathComponent("late.mp4"), lateRaw = folder.appendingPathComponent("late.camera-raw.mov")
        try? fm.copyItem(at: movie, to: late)
        _ = waitFor { try await cameraMovie(lateRaw, startingAt: 500.75) }
        measure(lateRaw)
        if let u = waitFor(40, { await CameraRecorder.align((lateRaw, 500.75), to: late, firstFrame: 500) }) ?? nil, let t = waitFor(40, { await CameraTrack.load(u) }) ?? nil {
            let early = waitFor { await t.frame(at: 0.2) } ?? nil, later = waitFor { await t.frame(at: 2.75) } ?? nil
            print(String(format: "      late: early %.3f later %.3f, want %.3f %.3f", color(early, 0.5, 0.5)?.redComponent ?? -1, color(later, 0.5, 0.5)?.redComponent ?? -1, seen[0], red(2.75, lead: -0.75)))
            let l1 = isCamera(color(early, 0.5, 0.5), seen[0]), l2 = isCamera(color(later, 0.5, 0.5), red(2.75, lead: -0.75))
            check(l1 && l2, "a camera that started late is lined up too")
            if let feed = waitFor(40, { await CameraFeed(u, from: 0) }) ?? nil {
                let ctx = CIContext()
                func at(_ s: Double) -> CGImage? { feed.frame(at: s).flatMap { ctx.createCGImage($0, from: $0.extent) } }
                // Its grays climb for 45 pictures and then drop back, so one picture out of place shows.
                func gray(_ t: Double) -> CGFloat { color(at(t), 0.5, 0.5)?.redComponent ?? -1 }
                let before = gray(0.1), firstOne = gray(0.76), top = gray(0.75 + 44.0 / 30 + 0.012), bottom = gray(0.75 + 45.0 / 30 + 0.012), after = gray(9)
                print(String(format: "      feed: %.3f %.3f %.3f %.3f %.3f", before, firstOne, top, bottom, after))
                let s1: Bool = abs(before - firstOne) < 0.005 && firstOne > 0.05 && firstOne < 0.2
                let s2: Bool = top > 0.7 && bottom < 0.2 && after > 0.7
                check(s1 && s2, "while saving, each moment gets the camera picture taken then: its first before it starts, its last after it ends")
            } else { check(false, "the camera file can be read for saving") }
            t.close()
        } else { check(false, "a camera that started late is lined up") }

        // Where it starts on screen.
        let area = CGSize(width: 1200, height: 700)
        var corners: [CGRect] = []
        for c in 0..<4 { d.set(c, forKey: "cameraCorner"); corners.append(CameraPrefs.box(in: area)) }
        let whole2 = CGRect(origin: .zero, size: area)
        let fits: Bool = corners.allSatisfy { whole2.contains($0) && abs($0.width - $0.height) < 0.5 }
        let where1: Bool = corners[0].minX > 600 && corners[0].minY > 350 && corners[1].minX < 100
        let where2: Bool = corners[2].minY < 100 && corners[3].minX < 100 && corners[3].minY < 100
        check(fits && where1 && where2,
              "the camera starts in the corner chosen in Settings, inside the area")
        d.set(2, forKey: "cameraSize"); d.set(1, forKey: "cameraShape")
        let tiny = CameraPrefs.box(in: CGSize(width: 90, height: 60))
        check(CGRect(x: 0, y: 0, width: 90, height: 60).contains(tiny) && tiny.width > 10, "even a tiny area holds it")
        let bubble = CameraBubble(AVCaptureSession(), frame: CGRect(x: 950, y: 80, width: 200, height: 200), shape: .circle, mirrored: true)
        let put = bubble.place(in: CGRect(x: 100, y: 100, width: 1000, height: 500))
        let edge: Bool = abs(put.maxX - 1) < 0.001 && abs(put.maxY - 1) < 0.001
        let sized: Bool = abs(put.width - 0.2) < 0.001 && abs(put.height - 0.4) < 0.001
        check(edge && sized, "a preview dragged off the area still lands inside the recording")
    }
}
#endif
