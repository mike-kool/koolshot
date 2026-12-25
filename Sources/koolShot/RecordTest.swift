#if !STORE || CHECKS
import AppKit
import AVFoundation

/// Records a small window of its own for three seconds with the real recorder, and reports what's in the file.
/// Records nothing else on the screen: open -g -n dist/koolShot.app --args --rectest <folder>
@MainActor
enum RecordTest {
    private static var hold: [Any] = []
    static func run(_ recorder: Recorder, _ folder: URL) {
        var log = ""
        // With --sound, records the microphone and computer too and measures a 1000 Hz tone in each. Numbers only are kept.
        let sound = CommandLine.arguments.contains("--sound")
        if sound {
            Recorder.defaults = UserDefaults(suiteName: "koolShot.rectest")!
            Recorder.microphone = true; Recorder.computerAudio = true
            Recorder.testPlain = CommandLine.arguments.contains("--plain")
        }
        // With --camera, records the real camera too, if macOS already allows it. Only numbers are kept; its file is removed.
        if CommandLine.arguments.contains("--camera") {
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            log += "camera permission: \(status == .authorized ? "allowed" : status == .notDetermined ? "not asked yet" : "refused"), cameras: \(CameraRecorder.devices().count)\n"
            Recorder.defaults = UserDefaults(suiteName: "koolShot.rectest")!
            Recorder.camera = status == .authorized
        }
        func done() { try? log.write(to: folder.appendingPathComponent("r.txt"), atomically: true, encoding: .utf8); exit(0) }
        let screen = NSScreen.screens[0], size = CGSize(width: 400, height: 300)
        let w = Recorder.panel(NSRect(x: screen.frame.maxX - 460, y: screen.frame.minY + 160, width: size.width, height: size.height))
        w.isOpaque = true; w.backgroundColor = .red
        w.orderFrontRegardless()
        let colors: [NSColor] = [.red, .green, .blue]
        var began: Date?
        let t = Timer(timeInterval: 0.02, repeats: true) { _ in
            guard let began else { return }
            w.backgroundColor = colors[min(2, Int(Date().timeIntervalSince(began)))]
        }
        RunLoop.main.add(t, forMode: .common)
        hold = [w, t]
        var asked = Date()
        recorder.onPhase = {
            guard recorder.phase == .recording, began == nil else { return }
            began = Date()
            log += String(format: "recording after %.2f s\n", Date().timeIntervalSince(asked))
            DispatchQueue.main.asyncAfter(deadline: .now() + (sound ? 6 : 3)) { recorder.stop() }
        }
        recorder.onFail = { log += "failed: \($0.localizedDescription)\n"; done() }
        recorder.onDone = { url, scale, placed, _ in
            Task {
                do {
                    let mine = CameraRecorder.file(for: url)
                    if FileManager.default.fileExists(atPath: mine.path) {
                        let a = AVURLAsset(url: mine)
                        if let t = try await a.loadTracks(withMediaType: .video).first {
                            let size = try await t.load(.naturalSize), r = try await t.load(.timeRange), from = await CameraTrack.firstPicture(t) ?? -1
                            log += String(format: "camera: %.0f x %.0f, first picture at %.3f s, ends %.3f s, %.1f pictures a second, %d KB\n", size.width, size.height, from, r.end.seconds,
                                          Double(try await t.load(.nominalFrameRate)), (try Data(contentsOf: mine)).count / 1024)
                            let g = AVAssetImageGenerator(asset: a)
                            g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
                            // Whether there's a real picture in it: how much its brightness varies, not what it shows.
                            let f = NSBitmapImageRep(cgImage: try await g.image(at: CMTime(seconds: max(from, 0) + 1, preferredTimescale: 600)).image)
                            var v: [CGFloat] = []
                            for y in stride(from: 10, to: f.pixelsHigh, by: 40) { for x in stride(from: 10, to: f.pixelsWide, by: 40) { v.append(f.colorAt(x: x, y: y)?.brightnessComponent ?? 0) } }
                            let mean = v.reduce(0, +) / CGFloat(max(v.count, 1)), spread = (v.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / CGFloat(max(v.count, 1))).squareRoot()
                            log += String(format: "camera picture: brightness %.3f, varying by %.3f\n", mean, spread)
                        }
                        try? FileManager.default.removeItem(at: mine)
                    } else if CommandLine.arguments.contains("--camera") { log += "camera: no file\n" }
                    if let placed { log += String(format: "camera placed at %.3f %.3f, %.3f x %.3f of the area\n", placed.minX, placed.minY, placed.width, placed.height) }
                    let (clip, first) = try await Clip.load(url, owned: false)
                    log += String(format: "%d x %d at %.0fx, %.2f s long, %d KB\n", first.width, first.height, scale, clip.duration, (try Data(contentsOf: url)).count / 1024)
                    let g = AVAssetImageGenerator(asset: clip.asset)
                    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
                    for s in [0.5, 1.5, 2.5] {
                        let f = NSBitmapImageRep(cgImage: try await g.image(at: CMTime(seconds: s, preferredTimescale: 600)).image)
                        let c = [(20, 20), (f.pixelsWide / 2, f.pixelsHigh - 40), (f.pixelsWide - 20, f.pixelsHigh / 2)].map { f.colorAt(x: $0.0, y: $0.1)?.hex ?? "-" }
                        log += "at \(s) s: \(c.joined(separator: " "))\n"
                    }
                    log += MicRecorder.notes.joined(separator: "\n") + "\n"
                    log += "file \(url.lastPathComponent.suffix(20)), rows: \(clip.sounds.map(\.name))\n"
                    for t in try await clip.asset.loadTracks(withMediaType: .audio) {
                        let r = try AVAssetReader(asset: clip.asset)
                        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
                                                                                    AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1])
                        r.add(o); r.startReading()
                        var s: [Float] = []
                        while let b = o.copyNextSampleBuffer() { if let d = b.dataBuffer, let data = try? d.dataBytes() { data.withUnsafeBytes { s += Array($0.bindMemory(to: Float.self)) } } }
                        let levels = stride(from: 0, to: max(0, s.count - 2400), by: 2400).map { SelfTest.strength(s[$0..<$0 + 2400], 1000) }
                        let top = levels.max() ?? 0, start = try await t.load(.timeRange).start.seconds
                        let onset = levels.firstIndex { $0 > top / 2 }.map { Double($0) * 0.05 + start } ?? -1
                        let ch = try await t.load(.formatDescriptions).first?.audioStreamBasicDescription?.mChannelsPerFrame ?? 0
                        // Once the echo canceller has had a second to settle.
                        let after = levels.dropFirst(Int((onset - start + 1) / 0.05)).sorted(), steady = after.isEmpty ? -1 : after[after.count / 2]
                        log += String(format: "sound track: %d channels, starts %.3f, %.2f s, loudest tone %.5f, steady tone %.5f, tone begins %.2f\n", ch, start, Double(s.count) / 48000, top, steady, onset)
                    }
                } catch { log += "unreadable: \(error.localizedDescription)\n" }
                done()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { log += "timed out, phase \(recorder.phase)\n"; done() }
        recorder.stopKey = "⌃⇧5"
        recorder.prepare(CGRect(x: w.frame.minX - screen.frame.minX, y: screen.frame.maxY - w.frame.maxY, width: size.width, height: size.height), on: screen, to: folder)
        func picture(_ name: String) {
            guard let v = recorder.pill?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { $0.hasSuffix("mp4") }.count ?? 0
            log += "1 s after choosing an area: \(recorder.phase), \(files) files\n"
            picture("ready.png")
            asked = Date()
            recorder.press()
            recorder.press() // the same click arriving twice must not stop it
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { picture("recording.png") }
    }
}
#endif
