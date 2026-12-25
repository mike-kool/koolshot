#if !STORE || CHECKS
import AppKit
import AVFoundation

/// Saves the same marked-up, trimmed recording as each kind of file and looks inside.
extension SelfTest {
    private static func sound(_ url: URL, track: Int) async throws -> [Float] {
        let a = AVURLAsset(url: url), r = try AVAssetReader(asset: a)
        let o = AVAssetReaderTrackOutput(track: try await a.loadTracks(withMediaType: .audio)[track], outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2])
        r.add(o); r.startReading()
        var s: [Float] = []
        while let b = o.copyNextSampleBuffer() { if let d = b.dataBuffer { try d.dataBytes().withUnsafeBytes { s += Array($0.bindMemory(to: Float.self)) } } }
        // The left channel, as it is in the file.
        return stride(from: 0, to: s.count, by: 2).map { s[$0] }
    }

    static func formatChecks(_ output: URL) {
        let page = CGSize(width: 4480, height: 2520)
        func plan(_ o: Optimize, _ f: VideoFormat, _ s: OutputSize = .full) -> VideoPlan? { VideoPlan.make(o, format: f, page: page, chosen: s, seconds: 20, step: 1.0 / 60, hasSound: true) }
        check(plan(.best, .gif)?.size == CGSize(width: 1280, height: 720) && plan(.small, .gif)?.size == CGSize(width: 640, height: 360) && plan(.small, .gif)?.frame == 0.1, "a GIF is made small and slow enough to share")
        check(plan(.online, .gif, OutputSize(width: 800, height: 450))?.size == CGSize(width: 800, height: 450), "a GIF keeps a size the user chose")
        check(plan(.online, .hevc)!.video! < plan(.online, .mp4)!.video! * 0.7 && plan(.online, .mov)?.size == plan(.online, .mp4)?.size, "the smaller MP4 uses fewer bits for the same picture")
        check(VideoPlan.make(.online, format: .gif, page: page, chosen: .full, seconds: 61, step: 1.0 / 60, hasSound: true) == nil && plan(.online, .gif) != nil, "a GIF longer than a minute is refused")
        check(VideoFormat.allCases.map(\.ext) == ["mp4", "mp4", "mov", "gif"], "each format has the right file ending")

        // 440 Hz throughout is the computer, 1000 Hz from 2 s is the microphone.
        guard let (clip, first) = waitFor(40, { try await Clip.load(output.appendingPathComponent("recording-both.mov"), owned: false) }) else { check(false, "the recording opens"); return }
        let e = EditorWindowController(image: first, scale: 2, screen: nil, clip: clip), m = e.model
        defer { e.window?.orderOut(nil); clip.close() }
        var a = Annotation(tool: .rect, points: [CGPoint(x: 1200, y: 200), CGPoint(x: 1600, y: 400)], color: EditorModel.palette[0], level: 1)
        a.fill = .solid; a.span = 2...3; m.update(a)
        m.setTrim(1...3.5)
        func save(_ name: String, _ level: Optimize, _ f: VideoFormat, megabytes: Int = 25) -> URL? {
            let out = output.appendingPathComponent("format-\(name).\(f.ext)")
            try? FileManager.default.removeItem(at: out)
            var ok: Bool?
            let began = Date()
            e.saveVideo(to: out, plan: e.plan(level, megabytes, f)) { ok = $0 }
            let end = Date().addingTimeInterval(40)
            while ok == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            print(String(format: "      \(name): %.1f s, %d KB", Date().timeIntervalSince(began), ((try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0) / 1000))
            return ok == true ? out : nil
        }
        struct Movie { var codec: FourCharCode = 0, seconds = 0.0, voices = 0, size = CGSize.zero, on: CGImage?, off: CGImage? }
        func look(_ url: URL) -> Movie? {
            waitFor {
                let a = AVURLAsset(url: url), v = try await a.loadTracks(withMediaType: .video)[0], g = AVAssetImageGenerator(asset: a)
                g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
                return Movie(codec: try await v.load(.formatDescriptions)[0].mediaSubType.rawValue, seconds: try await a.load(.duration).seconds, voices: try await a.loadTracks(withMediaType: .audio).count,
                             size: try await v.load(.naturalSize), on: try await g.image(at: CMTime(seconds: 1.5, preferredTimescale: 600)).image, off: try await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image)
            }
        }
        func color(_ i: CGImage?, _ x: Double, _ y: Double) -> NSColor { i.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(Double($0.width) * x), y: Int(Double($0.height) * y)) }?.usingColorSpace(.sRGB) ?? .clear }
        func marked(_ on: CGImage?, _ off: CGImage?) -> Bool {
            let a = color(on, 1400 / 1800, 300 / 1120), b = color(off, 1400 / 1800, 300 / 1120)
            return a.redComponent > 0.75 && a.greenComponent < 0.4 && b.greenComponent > 0.85
        }

        for level in [Optimize.best, .small] {
            let r = save("hevc-\(level.rawValue)", level, .hevc).flatMap(look)
            check(r.map { $0.codec == kCMVideoCodecType_HEVC && abs($0.seconds - 2.5) < 0.1 && $0.voices == 1 && marked($0.on, $0.off) } == true, "MP4, smaller, \(level.title.lowercased()): HEVC, trimmed, marked, one sound track")
        }
        for level in [Optimize.best, .online] {
            let url = save("mov-\(level.rawValue)", level, .mov), r = url.flatMap(look)
            check(r.map { $0.codec == kCMVideoCodecType_H264 && abs($0.seconds - 2.5) < 0.1 && marked($0.on, $0.off) } == true && url?.pathExtension == "mov", "MOV, \(level.title.lowercased()): a QuickTime movie, trimmed and marked")
            let tones = url.flatMap { u in waitFor { [try await sound(u, track: 0), try await sound(u, track: 1)] } }?.map { s in (strength(s[72000..<115000], 440), strength(s[72000..<115000], 1000)) }
            check(r?.voices == 2 && tones.map { $0[0].0 > 0.25 && $0[0].1 < 0.01 && $0[1].0 < 0.01 && $0[1].1 > 0.25 } == true, "MOV, \(level.title.lowercased()): each sound is on a track of its own")
        }
        m.setSound(0) { $0.muted = true }; m.setSound(1) { $0.volume = 0.5 }
        let quiet = save("mov-one", .online, .mov)
        let half = quiet.flatMap { u in waitFor { try await sound(u, track: 0) } }.map { strength($0[72000..<115000], 1000) } ?? 0
        check(quiet.flatMap(look)?.voices == 1 && abs(half - 0.15) < 0.03, "MOV leaves out a muted sound and keeps the other's volume")
        m.setSound(0) { $0.muted = false }; m.setSound(1) { $0.volume = 1 }

        func frames(_ url: URL) -> (count: Int, size: CGSize, delays: Set<Double>, loops: Int, at: (Int) -> CGImage?)? {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetType(src) as String? == "com.compuserve.gif" else { return nil }
            let n = CGImageSourceGetCount(src), one = CGImageSourceCreateImageAtIndex(src, 0, nil)
            let delays = Set((0..<n).compactMap { ((CGImageSourceCopyPropertiesAtIndex(src, $0, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double })
            let loops = ((CGImageSourceCopyProperties(src, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int ?? -1
            return (n, CGSize(width: one?.width ?? 0, height: one?.height ?? 0), delays, loops, { CGImageSourceCreateImageAtIndex(src, $0, nil) })
        }
        if let g = save("gif-small", .small, .gif).flatMap(frames) {
            check(g.count == 25 && g.size == CGSize(width: 640, height: 398) && g.delays == [0.1] && g.loops == 0, "GIF: 2.5 s is 25 pictures, a tenth of a second apart, looping (\(g.count), \(g.size), \(g.delays), \(g.loops))")
            check(marked(g.at(15), g.at(5)), "GIF: the mark shows only in its time")
        } else { check(false, "a GIF saves") }
        m.pick(size: OutputSize(width: 800, height: 450)); m.setCrop(CGRect(x: 0, y: 0, width: 1800, height: 1012))
        check(save("gif-sized", .best, .gif).flatMap(frames).map { $0.size == CGSize(width: 800, height: 450) && $0.count == 36 } == true, "GIF: a chosen size is kept")
        m.undo(); m.undo()

        // Speckle, the hardest thing to squeeze, has to come in under the limit too.
        guard let (noisy, still) = waitFor(40, { try await Clip.load(output.appendingPathComponent("noise.mp4"), owned: false) }) else { check(false, "the hardest video opens"); return }
        let hard = EditorWindowController(image: still, scale: 2, screen: nil, clip: noisy)
        defer { hard.window?.orderOut(nil); noisy.close() }
        hard.model.setTrim(0...1.5)
        let out = output.appendingPathComponent("format-gif-limit.gif")
        try? FileManager.default.removeItem(at: out)
        var ok: Bool?
        hard.saveVideo(to: out, plan: hard.plan(.limit, 2, .gif)) { ok = $0 }
        let end = Date().addingTimeInterval(40)
        while ok == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
        print("      hardest GIF with a 2 MB limit: \(bytes / 1000) KB, \(frames(out)?.size ?? .zero)")
        check(ok == true && bytes > 100_000 && bytes <= 2_000_000, "GIF: the size limit holds")
    }
}
#endif
