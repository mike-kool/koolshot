#if !STORE || CHECKS
import AppKit
import AVFoundation
import SwiftUI

extension SelfTest {
    static func optimizeChecks(_ output: URL, _ silent: URL) {
        let suite = "koolShot.optimize.\(UUID().uuidString)", was = Prefs.defaults
        Prefs.defaults = UserDefaults(suiteName: suite)!
        defer { Prefs.defaults.removePersistentDomain(forName: suite); Prefs.defaults = was }
        check(Optimize.standard == .best && Optimize.asks && Optimize.megabytes == 25, "saving a video asks, starting on best quality")

        let screen = CGSize(width: 4480, height: 2520), tall = CGSize(width: 1000, height: 3000)
        func plan(_ o: Optimize, _ page: CGSize, _ s: OutputSize = .full, _ seconds: Double = 60, _ mb: Int = 25) -> VideoPlan? {
            VideoPlan.make(o, megabytes: mb, page: page, chosen: s, seconds: seconds, step: 1.0 / 60, hasSound: true)
        }
        check(plan(.online, screen)?.size == CGSize(width: 1920, height: 1080) && plan(.small, screen)?.size == CGSize(width: 1280, height: 720), "a big screen comes down to 1080p or 720p")
        check(plan(.online, tall)!.size.height <= 1920 && plan(.online, CGSize(width: 800, height: 600))?.size == CGSize(width: 800, height: 600), "tall videos fit too, and small ones aren't enlarged")
        let mine = OutputSize(width: 1600, height: 900)
        check(Optimize.allCases.allSatisfy { plan($0, screen, mine)?.size == CGSize(width: 1600, height: 900) }, "a size the user chose is kept at every level")
        check(plan(.limit, screen, .full, 3600, 5) == nil && plan(.limit, screen, .full, 600, 25)!.size.width < 2000, "a limit makes a long video smaller, and says when it can't work")

        // Real files: a two-tone recording, trimmed, with a mark, at each level.
        let source = output.appendingPathComponent("two-sounds.mov")
        struct Made { var bytes = 0, size = CGSize.zero, seconds = 0.0, voices = 0, early: CGImage?, late: CGImage?, truth: CGImage? }
        func make(_ o: Optimize, _ mb: Int = 25, noisy: URL? = nil) -> Made? {
            let out = output.appendingPathComponent("optimized-\(o.rawValue)\(noisy == nil ? "" : "-noisy").mp4"), from = noisy ?? source
            try? FileManager.default.removeItem(at: out)
            return waitFor {
                let (clip, first) = try await Clip.load(from, owned: false)
                let m = EditorModel(image: first, scale: 2)
                var a = Annotation(tool: .rect, points: [CGPoint(x: 1200, y: 200), CGPoint(x: 1600, y: 400)], color: .red, level: 1)
                a.fill = .solid; a.span = 2...3; m.update(a)
                m.setTrim(1...3.5)
                let p = VideoPlan.make(o, megabytes: mb, page: m.outer.size, chosen: .full, seconds: 2.5, step: clip.step, hasSound: !clip.sounds.isEmpty)
                try await VideoExport.run(clip.asset, state: m.state, scale: 2, step: clip.step, plan: p, to: out) { _ in }
                let asset = AVURLAsset(url: out), g = AVAssetImageGenerator(asset: asset), g0 = AVAssetImageGenerator(asset: clip.asset)
                for g in [g, g0] { g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero }
                func at(_ g: AVAssetImageGenerator, _ t: Double) async throws -> CGImage { try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image }
                return Made(bytes: try FileManager.default.attributesOfItem(atPath: out.path)[.size] as! Int, size: try await asset.loadTracks(withMediaType: .video)[0].load(.naturalSize),
                            seconds: try await asset.load(.duration).seconds, voices: try await asset.loadTracks(withMediaType: .audio).count,
                            early: try await at(g, 0.5), late: try await at(g, 1.5), truth: try await at(g0, 1.5))
            }
        }
        func color(_ i: CGImage?, _ x: Double, _ y: Double) -> NSColor { i.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: Int(Double($0.width) * x), y: Int(Double($0.height) * y)) }?.usingColorSpace(.sRGB) ?? .clear }
        let made = Optimize.allCases.map { make($0) }
        print("      " + zip(Optimize.allCases, made).map { "\($0): \(($1?.bytes ?? 0) / 1000) KB, \($1?.size ?? .zero)" }.joined(separator: "; "))
        for (o, r) in zip(Optimize.allCases, made) {
            guard let r else { check(false, "\(o.title) saves"); continue }
            check(abs(r.seconds - 2.5) < 0.1 && r.voices == 1, "\(o.title): right length, with sound")
            let on = color(r.late, 1400 / 1800, 300 / 1120), off = color(r.early, 1400 / 1800, 300 / 1120)
            check(on.redComponent > 0.8 && on.greenComponent < 0.35 && off.greenComponent > 0.9, "\(o.title): the mark shows only in its time")
            let a = color(r.early, 1750 / 1800, 1070 / 1120).redComponent, b = color(r.truth, 1750 / 1800, 1070 / 1120).redComponent
            check(abs(a - b) < 0.03, "\(o.title): same moment, same colors (\(String(format: "%.3f, %.3f", a, b)))")
        }
        if let best = made[0], let small = made[2] { check(small.size == CGSize(width: 1156, height: 720) && small.bytes < best.bytes, "a small file is smaller") }

        // Random speckle is the hardest thing there is to squeeze, so it shows whether the limit really holds.
        let noise = output.appendingPathComponent("noise.mp4")
        // Slow when the Intel half runs translated on an Apple silicon Mac.
        let began = Date()
        let ready = waitFor(180) { () -> Bool in try await speckle(noise); return true }
        print("      made the hardest case in \(Int(Date().timeIntervalSince(began))) s, \(ready == true)")
        let r = make(.limit, 1, noisy: noise)
        print("      hardest case with a 1 MB limit: \((r?.bytes ?? 0) / 1000) KB")
        check(r.map { $0.bytes <= 1_000_000 && $0.bytes > 150_000 } == true, "the size limit holds even for the hardest video")

        for (level, format, name) in [(Optimize.online, VideoFormat.mp4, "ask"), (.limit, .mp4, "ask-limit"), (.online, .gif, "ask-gif")] {
            let v = NSHostingView(rootView: SaveOptions(plan: { VideoPlan.make($0, megabytes: $1, format: $2, page: screen, chosen: .full, seconds: format == .gif ? 20 : 95, step: 1.0 / 60, hasSound: true) }, done: { _, _, _ in }, level: level, megabytes: 25, format: format))
            let w = NSWindow(contentRect: CGRect(origin: .zero, size: v.fittingSize), styleMask: .titled, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.contentView = v
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            snapshot(v, output.appendingPathComponent("\(name).png"))
        }
        // The real Save button brings up the question, and nothing is written until it's answered.
        guard let (clip, first) = waitFor(40, { try await Clip.load(source, owned: false) }) else { check(false, "reload"); return }
        let e = EditorWindowController(image: first, scale: 2, screen: nil, clip: clip)
        e.model.onSave()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        check(e.window?.attachedSheet != nil && !e.saving, "Save asks before writing anything")
        if let s = e.window?.attachedSheet { e.window?.endSheet(s) }
        e.window?.orderOut(nil); clip.close()
    }

    private static func speckle(_ url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let w = 1800, h = 1120, writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 60_000_000]])
        let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for i in 0..<120 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var b: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, feed.pixelBufferPool!, &b)
            CVPixelBufferLockBaseAddress(b!, [])
            arc4random_buf(CVPixelBufferGetBaseAddress(b!)!, CVPixelBufferGetBytesPerRow(b!) * h)
            CVPixelBufferUnlockBaseAddress(b!, [])
            feed.append(b!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }
}
#endif
