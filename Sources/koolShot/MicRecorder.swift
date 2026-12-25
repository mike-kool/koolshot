import AVFoundation
import ScreenCaptureKit

/// Records the microphone to a file of its own, with what the speakers are playing taken out of it.
/// macOS's own microphone capture can't do that, so music from the speakers ended up in the voice.
final class MicRecorder: @unchecked Sendable {
    private let engine = AVAudioEngine(), lock = NSLock()
    private var file: AVAudioFile?, mono: AVAudioFormat?, began: Double?, url: URL?, cancelling = false
    private var written = 0, watch: NSObjectProtocol?
    /// What happened, for tests.
    nonisolated(unsafe) static var notes: [String] = []

    func start(to url: URL, cancelEcho: Bool) throws {
        let input = engine.inputNode
        if cancelEcho {
            try input.setVoiceProcessingEnabled(true)
            // Turn other sound down as little as macOS allows.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            cancelling = true
        }
        let f = input.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0, let mono = AVAudioFormat(standardFormatWithSampleRate: f.sampleRate, channels: 1) else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "The microphone can't be used right now."])
        }
        file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: f.sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000])
        self.mono = mono; self.url = url
        Self.notes = []
        listen()
        // Plugging in headphones, or another app taking the microphone, stops the engine. Carry on with the new setup.
        watch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self, url == self.url else { return }
            Self.notes.append("sound hardware changed")
            engine.inputNode.removeTap(onBus: 0)
            listen()
            engine.prepare()
            try? engine.start()
        }
        engine.prepare()
        try engine.start()
    }
    private func listen() {
        let input = engine.inputNode, f = input.outputFormat(forBus: 0)
        // A different sample rate can't go in the same file; the rest of the recording then has no microphone.
        guard let mono, f.channelCount > 0, f.sampleRate == mono.sampleRate else { Self.notes.append("microphone lost"); return }
        input.installTap(onBus: 0, bufferSize: 4096, format: f) { [weak self] b, when in
            // The voice is in the first channel, however many the microphone gives.
            guard let self, let from = b.floatChannelData?[0], let copy = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: b.frameLength) else { return }
            copy.frameLength = b.frameLength
            copy.floatChannelData![0].update(from: from, count: Int(b.frameLength))
            lock.lock(); defer { lock.unlock() }
            guard let file else { return }
            if when.isHostTimeValid {
                let now = AVAudioTime.seconds(forHostTime: when.hostTime)
                if began == nil { began = now - Double(written) / mono.sampleRate }
                // Sound that went missing is replaced by silence, so what follows stays in step with the picture.
                let missing = Int(((now - began!) * mono.sampleRate).rounded()) - written
                if missing > Int(mono.sampleRate / 20), let quiet = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(min(missing, 48000 * 600))) {
                    quiet.frameLength = quiet.frameCapacity // new buffers are all zeros
                    if (try? file.write(from: quiet)) != nil { written += Int(quiet.frameLength) }
                    Self.notes.append(String(format: "filled %.2f s of missing sound", Double(missing) / mono.sampleRate))
                }
            }
            if (try? file.write(from: copy)) != nil { written += Int(copy.frameLength) }
        }
    }
    /// The file, and when its first sound was heard, on the same clock as the video.
    func stop() -> (url: URL, began: Double?)? {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if cancelling { try? engine.inputNode.setVoiceProcessingEnabled(false); cancelling = false }
        lock.lock(); defer { lock.unlock() }
        Self.notes.append(String(format: "microphone: %.2f s written", Double(written) / (mono?.sampleRate ?? 48000)))
        file?.close(); file = nil
        defer { url = nil }
        return url.map { ($0, began) }
    }
    func cancel() { if let (u, _) = stop() { try? FileManager.default.removeItem(at: u) } }

    /// Puts the microphone into the recording as a track of its own, in step with the picture. Nothing is re-encoded.
    static func merge(video: URL, voice: (url: URL, began: Double?), firstFrame: Double?) async -> URL? {
        defer { try? FileManager.default.removeItem(at: voice.url) }
        do {
            let a = AVURLAsset(url: video), b = AVURLAsset(url: voice.url)
            guard let v = try await a.loadTracks(withMediaType: .video).first, let m = try await b.loadTracks(withMediaType: .audio).first else { return nil }
            let comp = AVMutableComposition(), picture = try await v.load(.timeRange)
            for t in try await a.load(.tracks) {
                guard let c = comp.addMutableTrack(withMediaType: t.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                let r = try await t.load(.timeRange)
                try c.insertTimeRange(r, of: t, at: r.start)
                if t.mediaType == .video { c.preferredTransform = try await t.load(.preferredTransform) }
            }
            let sound = try await m.load(.timeRange)
            // Where the first microphone sound belongs in the video. It usually starts a moment before the picture.
            let offset = (voice.began ?? 0) - (firstFrame ?? voice.began ?? 0) + picture.start.seconds
            let skip = max(0, -offset), at = max(0, offset), length = sound.duration.seconds - skip // not cut at the last picture: a still screen writes none, and the voice goes on
            notes.append(String(format: "merge: mic file %.2f s from %.3f, began %.3f, first frame %.3f, picture %.3f to %.3f, offset %.3f, skip %.3f, length %.3f", sound.duration.seconds, sound.start.seconds, voice.began ?? -1, firstFrame ?? -1, picture.start.seconds, picture.end.seconds, offset, skip, length))
            guard length > 0, let c = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 48000) }
            try c.insertTimeRange(CMTimeRange(start: sound.start + time(skip), duration: time(length)), of: m, at: time(at))
            // The name tells the editor which sounds are in it.
            let name = video.deletingPathExtension().lastPathComponent
            let out = video.deletingLastPathComponent().appendingPathComponent((name.hasSuffix("-computer") ? name.dropLast(9) + "-both" : name + "-microphone") + ".mp4")
            guard let e = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { return nil }
            try await e.export(to: out, as: .mp4)
            try? FileManager.default.removeItem(at: video)
            return out
        } catch { return nil }
    }
}

/// Notes when the first picture of a recording was taken, so the microphone can be lined up with it.
final class FirstFrame: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "koolShot.first-frame")
    private let lock = NSLock()
    private var at: Double?
    var time: Double? { lock.lock(); defer { lock.unlock() }; return at }
    func clear() { lock.lock(); at = nil; lock.unlock() }
    func stream(_ stream: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, b.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
        lock.lock(); if at == nil { at = b.presentationTimeStamp.seconds }; lock.unlock()
    }
}
