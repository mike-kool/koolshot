import AVFoundation

/// Changes to one sound track. The recording itself is never touched.
struct SoundEdit: Equatable {
    static let loudest = 2.0
    var volume = 1.0
    var muted = false
    /// The part that's heard, in seconds of the video. Nil means all of it.
    var span: ClosedRange<Double>?
    var fadeIn = false, fadeOut = false
    var isHeard: Bool { !muted && volume > 0 }

    /// Where it's heard once the video is trimmed too, and how long each fade takes there.
    func heard(in kept: ClosedRange<Double>) -> (range: ClosedRange<Double>, fade: Double)? {
        let a = max(span?.lowerBound ?? 0, kept.lowerBound), b = min(span?.upperBound ?? .infinity, kept.upperBound)
        return isHeard && b > a ? (a...b, min(1, (b - a) / 2)) : nil
    }
    /// How loud it is at a moment, for drawing it.
    func level(at t: Double, kept: ClosedRange<Double>) -> Double {
        guard let (r, fade) = heard(in: kept), r.contains(t) else { return 0 }
        return volume * (fadeIn ? min(1, (t - r.lowerBound) / fade) : 1) * (fadeOut ? min(1, (r.upperBound - t) / fade) : 1)
    }
    func parameters(_ track: AVAssetTrack, kept: ClosedRange<Double>) -> AVAudioMixInputParameters {
        let p = AVMutableAudioMixInputParameters(track: track), v = Float(volume)
        // Every stretch is spelled out. Between two lone volume points macOS slides from one to the other.
        func stretch(_ a: Double, _ b: Double, _ from: Float, _ to: Float) {
            let r = CMTimeRange(start: CMTime(seconds: a, preferredTimescale: 48000), end: CMTime(seconds: b, preferredTimescale: 48000))
            if r.duration > .zero { p.setVolumeRamp(fromStartVolume: from, toEndVolume: to, timeRange: r) }
        }
        let forever = 1_000_000.0
        guard let (r, fade) = heard(in: kept) else { stretch(0, forever, 0, 0); return p }
        let a = r.lowerBound, b = r.upperBound, c = fadeIn ? a + fade : a, d = fadeOut ? b - fade : b
        stretch(0, a, 0, 0)
        stretch(a, c, 0, v)
        stretch(c, d, v, v)
        stretch(d, b, v, 0)
        stretch(b, forever, 0, 0)
        return p
    }
    /// All the tracks together, in the order they are in the file.
    static func mix(_ tracks: [AVAssetTrack], _ edits: [SoundEdit], kept: ClosedRange<Double>) -> AVAudioMix {
        let m = AVMutableAudioMix()
        m.inputParameters = tracks.enumerated().map { i, t in (edits.indices.contains(i) ? edits[i] : SoundEdit()).parameters(t, kept: kept) }
        return m
    }
}

/// A sound track in a video, with the shape of its sound for drawing.
@MainActor
final class SoundTrack {
    nonisolated static let perSecond = 100
    /// Can be swapped by the user, for a recording where it can't be told for certain which is which.
    var name: String
    let track: AVAssetTrack
    private(set) var peaks: [Float] = []
    init(name: String, track: AVAssetTrack) { self.name = name; self.track = track }

    static func load(_ asset: AVAsset, _ url: URL) async throws -> [SoundTrack] {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        var channels: [Int] = []
        for t in tracks { channels.append(Int(try await t.load(.formatDescriptions).first?.audioStreamBasicDescription?.mChannelsPerFrame ?? 0)) }
        return zip(names(url, channels), tracks).map { SoundTrack(name: $0, track: $1) }
    }
    /// The recorder notes in the file's name what was switched on.
    static func names(_ url: URL, _ channels: [Int]) -> [String] {
        let file = url.deletingPathExtension().lastPathComponent
        // A recording with narration added has it as its last sound; the others are named as they were.
        if file.hasSuffix(Narrator.suffix), !channels.isEmpty {
            let before = url.deletingLastPathComponent().appendingPathComponent(String(file.dropLast(Narrator.suffix.count)) + ".mp4")
            return (channels.count > 1 ? names(before, Array(channels.dropLast())) : []) + ["Narration"]
        }
        if channels.count == 1 { return [file.hasSuffix("-microphone") ? "Microphone" : file.hasSuffix("-computer") ? "Computer" : file.hasSuffix("-both") ? "Both mixed" : "Sound"] }
        // The computer's audio is always recorded in stereo, and a microphone usually isn't. If both are, this is a guess, and the user can swap them.
        if channels.count == 2, file.hasSuffix("-both") { return channels[0] == 1 && channels[1] != 1 ? ["Microphone", "Computer"] : ["Computer", "Microphone"] }
        return channels.indices.map { "Sound \($0 + 1)" }
    }
    func measure(_ asset: AVAsset) async {
        let job = Job(asset, track)
        peaks = await Task.detached(priority: .utility) { job.run() }.value
    }
    private final class Job: @unchecked Sendable {
        let asset: AVAsset, track: AVAssetTrack
        init(_ a: AVAsset, _ t: AVAssetTrack) { asset = a; track = t }
        /// The loudest moment in each hundredth of a second.
        func run() -> [Float] {
            let rate = 8000, each = rate / SoundTrack.perSecond
            guard let r = try? AVAssetReader(asset: asset) else { return [] }
            let o = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            guard r.canAdd(o) else { return [] }
            r.add(o)
            guard r.startReading() else { return [] }
            var out: [Float] = []
            while let s = o.copyNextSampleBuffer() {
                guard let d = s.dataBuffer, let data = try? d.dataBytes() else { continue }
                let first = Int((s.presentationTimeStamp.seconds * Double(rate)).rounded())
                data.withUnsafeBytes { raw in
                    for (i, v) in raw.bindMemory(to: Int16.self).enumerated() where first + i >= 0 {
                        let n = (first + i) / each
                        while out.count <= n { out.append(0) }
                        out[n] = max(out[n], abs(Float(v)) / 32768)
                    }
                }
            }
            return out
        }
    }
}
