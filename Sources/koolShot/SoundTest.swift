#if !STORE || CHECKS
import AppKit
import AVFoundation

/// Made-up sound only; the microphone is never opened.
extension SelfTest {
    /// A steady tone from one moment to another, in a file as long as the test video.
    private static func tone(_ hz: Double, from: Double, _ url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!, n = 48000 * 4
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        for i in 0..<n { let t = Double(i) / 48000; b.floatChannelData![0][i] = t < from ? 0 : Float(0.3 * sin(2 * .pi * hz * t)) }
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1])
        try file.write(from: b)
    }
    /// How strong a tone is over a stretch of samples.
    static func strength(_ s: ArraySlice<Float>, _ hz: Double) -> Double {
        var a = 0.0, b = 0.0
        for (i, v) in s.enumerated() { let w = 2 * .pi * hz * Double(i) / 48000; a += Double(v) * cos(w); b += Double(v) * sin(w) }
        return 2 * hypot(a, b) / Double(max(1, s.count))
    }

    static func soundChecks(_ output: URL, _ silent: URL) {
        // Like a recording with both switched on: the picture and two separate sound tracks.
        let both = output.appendingPathComponent("two-sounds.mov"), saved = output.appendingPathComponent("two-sounds-saved.mp4"), quiet = output.appendingPathComponent("silent-saved.mp4")
        for u in [both, saved, quiet] { try? FileManager.default.removeItem(at: u) }
        let result: (tracks: Int, saved: Int, length: Double, samples: [Float], none: Int)? = waitFor {
            let comp = AVMutableComposition(), all = CMTimeRange(start: .zero, duration: CMTime(seconds: 4, preferredTimescale: 600))
            let v = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
            try v.insertTimeRange(all, of: try await AVURLAsset(url: silent).loadTracks(withMediaType: .video)[0], at: .zero)
            for (hz, from) in [(440.0, 0.0), (1000, 2)] {
                let u = output.appendingPathComponent("tone\(Int(hz)).m4a")
                try tone(hz, from: from, u)
                try comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
                    .insertTimeRange(all, of: try await AVURLAsset(url: u).loadTracks(withMediaType: .audio)[0], at: .zero)
            }
            let pass = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough)!
            try await pass.export(to: both, as: .mov)
            let (clip, first) = try await Clip.load(both, owned: false)
            let m = EditorModel(image: first, scale: 2)
            m.setTrim(1...3.5)
            try await VideoExport.run(clip.asset, state: m.state, scale: 2, step: clip.step, to: saved) { _ in }
            try await VideoExport.run(AVURLAsset(url: silent), state: m.state, scale: 2, step: clip.step, to: quiet) { _ in }
            let out = AVURLAsset(url: saved), voices = try await out.loadTracks(withMediaType: .audio)
            var samples: [Float] = []
            if let voice = voices.first {
                let reader = try AVAssetReader(asset: out)
                let o = AVAssetReaderTrackOutput(track: voice, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
                                                                                AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1])
                reader.add(o); reader.startReading()
                while let s = o.copyNextSampleBuffer() {
                    guard let d = s.dataBuffer else { continue }
                    let data = try d.dataBytes()
                    data.withUnsafeBytes { samples += Array($0.bindMemory(to: Float.self)) }
                }
            }
            return (try await clip.asset.loadTracks(withMediaType: .audio).count, voices.count, try await out.load(.duration).seconds, samples,
                    try await AVURLAsset(url: quiet).loadTracks(withMediaType: .audio).count)
        }
        guard let r = result, r.samples.count > 48000 * 2 else { check(false, "a recording with sound saves"); return }
        check(r.tracks == 2 && r.saved == 1, "the microphone and computer audio are saved as one sound track")
        check(abs(r.length - 2.5) < 0.1, "sound is trimmed with the picture")
        // The second tone began at 2 s, so 1 s after the trim.
        let early = r.samples[12000..<36000], late = r.samples[60000..<84000]
        print(String(format: "      tones before: %.3f %.3f, after: %.3f %.3f", strength(early, 440), strength(early, 1000), strength(late, 440), strength(late, 1000)))
        check(strength(late, 440) > 0.1 && strength(late, 1000) > 0.1, "both sounds can be heard")
        check(strength(early, 440) > 0.1 && strength(early, 1000) < 0.02, "sound stays in step after trimming")
        check(r.none == 0, "a recording without sound still saves without sound")

        let suite = "koolShot.sound.\(UUID().uuidString)"
        Recorder.defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite); Recorder.defaults = .standard }
        check(!Recorder.microphone && !Recorder.computerAudio, "sound is off until it's turned on")
        var got: [RecordPanel.Target] = []
        let p = RecordPanel(key: "⌃⇧5") { got.append($0) }
        func picture(_ n: String) { snapshot(p.contentView!, output.appendingPathComponent(n)) }
        picture("sound-off.png")
        for x in [139.0, 177, 215, 307, 22] { if let t = p.target(at: NSPoint(x: p.frame.minX + x, y: p.frame.minY + 26)) { got.append(t) } }
        check(got == [.microphone, .computer, .camera, .main, .close], "each button is where the pointer finds it")
        p.show(.ready, "", microphone: true, computer: true, camera: true); picture("sound-on.png")
        p.show(.recording, "0:07", microphone: true, computer: false, camera: false); picture("sound-recording.png")
        // The area can be changed while it waits for the Record button.
        guard let screen = NSScreen.main else { return }
        let rec = Recorder(), k = screen.backingScaleFactor
        rec.prepare(CGRect(x: 200, y: 150, width: 400, height: 300), on: screen, to: output)
        check(rec.area == CGRect(x: 200, y: 150, width: 400, height: 300) && rec.border?.ignoresMouseEvents == false, "the area to record waits with handles")
        do {
            let up = Recorder.onScreen(rec.area ?? .zero, screen), here = rec.dims.first { $0.frame == screen.frame }
            check(rec.dims.count == NSScreen.screens.count && here?.isVisible == true && here?.ignoresMouseEvents == true && here?.hole == up.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY), "everything around the area to record is dimmed, the area isn't, and clicks go through")
        }
        if let v = rec.border?.contentView { v.display(); snapshot(v, output.appendingPathComponent("record-area.png")) }
        let bar = rec.pill?.frame ?? .zero
        rec.reshape(to: CGRect(x: 260, y: 190, width: 301.5, height: 260))
        let now = rec.area ?? .zero, bar2 = rec.pill?.frame ?? .zero
        check(now.minX == 260 && now.minY == 190 && now.height == 260 && abs(now.width - 301.5) <= 1 && (now.width * k).truncatingRemainder(dividingBy: 2) == 0, "the changed area is kept, at an even number of pixels")
        check(abs(bar2.midX - (screen.frame.minX + now.midX)) < 1 && bar2.midX != bar.midX, "the Record button follows the area")
        let frame = rec.border?.frame ?? .zero
        check(frame.contains(CGRect(x: screen.frame.minX + now.minX, y: screen.frame.maxY - now.maxY, width: now.width, height: now.height)), "the outline follows the area")
        rec.cancel()
        check(rec.phase == .idle && rec.area == nil, "cancelling lets go of the area")
    }
}
#endif
