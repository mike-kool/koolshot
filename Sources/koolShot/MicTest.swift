#if !STORE || CHECKS
import AVFoundation

/// Measures how much of a 1000 Hz tone from the speakers reaches the microphone, with and without echo cancelling.
/// Keeps numbers only, never sound: open -n -g dist/koolShot.app --args --mictest
enum MicTest {
    private final class Box: @unchecked Sendable { let lock = NSLock(); var s: [Float] = [] }

    static func listen(cancel: Bool, seconds: Double) -> String {
        let e = AVAudioEngine(), input = e.inputNode, box = Box()
        do {
            if cancel {
                try input.setVoiceProcessingEnabled(true)
                input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            }
            let f = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 4096, format: f) { b, _ in
                guard let p = b.floatChannelData?[0] else { return }
                box.lock.lock(); box.s += UnsafeBufferPointer(start: p, count: Int(b.frameLength)); box.lock.unlock()
            }
            e.prepare(); try e.start()
            Thread.sleep(forTimeInterval: seconds)
            e.stop(); input.removeTap(onBus: 0)
            if cancel { try? input.setVoiceProcessingEnabled(false) }
            let rate = f.sampleRate, all = box.s, part = all.suffix(Int(rate * 2))
            var a = 0.0, b = 0.0, sq = 0.0
            for (i, v) in part.enumerated() { let w = 2 * .pi * 1000 * Double(i) / rate; a += Double(v) * cos(w); b += Double(v) * sin(w); sq += Double(v) * Double(v) }
            let n = Double(max(1, part.count))
            return String(format: "%@: tone %.5f, all sound %.5f, %d samples at %.0f Hz, %d channels", cancel ? "cancelling" : "plain", 2 * hypot(a, b) / n, (sq / n).squareRoot(), all.count, rate, Int(f.channelCount))
        } catch { return "\(cancel ? "cancelling" : "plain"): failed, \(error.localizedDescription)" }
    }

    static func run() -> Int32 {
        var log = ["microphone permission: \(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)"]
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            log.append(listen(cancel: false, seconds: 3))
            log.append(listen(cancel: true, seconds: 5))
            log.append(listen(cancel: false, seconds: 3))
        }
        let folder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("koolShot")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? log.joined(separator: "\n").write(to: folder.appendingPathComponent("mictest.txt"), atomically: true, encoding: .utf8)
        return 0
    }
}
#endif
