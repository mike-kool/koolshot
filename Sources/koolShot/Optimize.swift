import AppKit
import AVFoundation
import SwiftUI
import VideoToolbox

/// What a saved video is for, which decides how much it's squeezed.
enum Optimize: String, CaseIterable, Identifiable {
    case best, online, small, limit
    var id: String { rawValue }
    var title: String { ["Best quality", "Share online", "Small file", "Under a size limit"][Self.allCases.firstIndex(of: self)!] }
    func about(_ f: VideoFormat) -> String {
        switch (self, f == .gif) {
        case (.best, false): "Full detail, for keeping or editing more. The largest file."
        case (.online, false): "Sharp up to 1080p. Good for websites, YouTube and documentation."
        case (.small, false): "Up to 720p. Quick to send in chat or email."
        case (.best, true): "Up to 1280 wide, with the smoothest motion."
        case (.online, true): "Up to 960 wide. Good for documentation and READMEs."
        case (.small, true): "Up to 640 wide. Quick to send in chat."
        case (.limit, _): "As good as it can be while staying under the size you set."
        }
    }
    static let limits = 1...2000
    @MainActor static var standard: Optimize {
        get { Prefs.defaults.string(forKey: "videoOptimize").flatMap(Self.init) ?? .best }
        set { Prefs.defaults.set(newValue.rawValue, forKey: "videoOptimize") }
    }
    @MainActor static var megabytes: Int {
        get { let n = Prefs.defaults.integer(forKey: "videoLimit"); return limits.contains(n) ? n : 25 }
        set { Prefs.defaults.set(newValue, forKey: "videoLimit") }
    }
    @MainActor static var asks: Bool { Prefs.defaults.object(forKey: "videoAsk") as? Bool ?? true }
}

/// The kind of file a video is saved as.
enum VideoFormat: String, CaseIterable, Identifiable {
    case mp4, hevc, mov, gif
    var id: String { rawValue }
    var title: String { ["MP4", "MP4, smaller", "MOV", "GIF"][Self.allCases.firstIndex(of: self)!] }
    var about: String {
        switch self {
        case .mp4: "Plays everywhere: the web, Windows, phones. The safe choice."
        case .hevc: "A smaller file at the same quality (HEVC). Some older PCs and web tools can't play it."
        case .mov: "For editing in Final Cut, Premiere or iMovie. Each sound stays on its own track."
        case .gif: "A silent, looping picture for documentation and chat. Best for short clips."
        }
    }
    static let longestGIF = 60.0
    var ext: String { self == .mov ? "mov" : self == .gif ? "gif" : "mp4" }
    @MainActor static var standard: VideoFormat {
        get { Prefs.defaults.string(forKey: "videoFormat").flatMap(Self.init) ?? .mp4 }
        set { Prefs.defaults.set(newValue.rawValue, forKey: "videoFormat") }
    }
}

/// Exactly how a video will be written.
struct VideoPlan: Equatable {
    var format = VideoFormat.mp4
    var size: CGSize
    /// Bits a second. Nil leaves it to macOS, at its highest quality.
    var video: Double?
    var sound = 0.0
    var frame: Double
    var limit: Int?
    /// Whether the picture may be made smaller. Not when the user chose its size.
    var free = false
    /// About the most the file should come to, in bytes.
    var estimate: Double?

    /// Nil when the video is too long to fit under the limit.
    static func make(_ level: Optimize, megabytes: Int = 25, format: VideoFormat = .mp4, page: CGSize, chosen: OutputSize, seconds: Double, step: Double, hasSound: Bool) -> VideoPlan? {
        let want = chosen.pixels(for: page)
        // The widest that ordinary H.264 players accept.
        var k = min(1, 4096 / want.width, 2304 / want.height)
        // A size the user picked is kept exactly; only a full-size video is made smaller to suit.
        let long = max(want.width, want.height), short = min(want.width, want.height), free = chosen == .full
        if free, level == .online { k = min(k, 1920 / long, 1080 / short) }
        if free, level == .small { k = min(k, 1280 / long, 720 / short) }
        func even(_ k: CGFloat) -> CGSize { CGSize(width: max(2, (want.width * k / 2).rounded(.down) * 2), height: max(2, (want.height * k / 2).rounded(.down) * 2)) }
        if format == .gif {
            // Every picture of a GIF is held in memory until it's written, so a long one could use it all up.
            guard seconds <= VideoFormat.longestGIF else { return nil }
            // Small and slow by video standards, or the file gets enormous. Delays are whole hundredths of a second, as GIF needs.
            let (side, delay): (CGFloat, Double) = level == .best ? (1280, 0.07) : level == .small ? (640, 0.1) : (960, 0.08)
            var p = VideoPlan(format: .gif, size: even(free ? min(k, side / long) : k), frame: delay)
            if level == .limit { p.limit = megabytes * 1_000_000; p.free = free }
            return p
        }
        let frame = level == .small || level == .limit ? max(step, 1.0 / 30) : step
        func rate(_ perPixel: Double, _ s: CGSize) -> Double { max(200_000, Double(s.width * s.height) / frame * perPixel) }
        var p = VideoPlan(format: format, size: even(k), frame: frame)
        // HEVC needs fewer bits for the same picture.
        let lean = format == .hevc ? 0.6 : 1.0
        switch level {
        case .best: return p
        case .online: p.video = rate(0.08 * lean, p.size); p.sound = hasSound ? 128_000 : 0
        case .small: p.video = rate(0.05 * lean, p.size); p.sound = hasSound ? 96_000 : 0
        case .limit:
            p.sound = hasSound ? 96_000 : 0
            p.limit = megabytes * 1_000_000
            p.free = free
            let room = Double(megabytes) * 8_000_000 * 0.92 / max(seconds, 0.1) - p.sound
            guard room >= 100_000 else { return nil }
            // Fewer, better pixels beat a big blocky picture.
            let needed = Double(p.size.width * p.size.height) / frame * 0.035 * lean
            if free, room < needed { k *= max(CGFloat((room / needed).squareRoot()), min(1, 480 / (long * k))); p.size = even(k) }
            p.video = min(room, rate(0.12 * lean, p.size))
        }
        p.estimate = (p.video! + p.sound) * seconds / 8 * 1.03
        return p
    }
    /// For another try after the file came out too big, given how much of it would have fitted.
    func smaller(by fit: Double) -> VideoPlan {
        var p = self
        p.video = video.map { $0 * min(0.93, fit * 0.93) }
        if format == .gif, !free {
            // The size was chosen by the user, so give up smoothness instead.
            p.frame = min(0.5, ((frame / max(fit * 0.9, 0.3)) * 100).rounded(.up) / 100)
            return p
        }
        if free, format == .gif || fit < 0.9 {
            let k = CGFloat((fit * 0.9).squareRoot())
            p.size = CGSize(width: max(2, (size.width * k / 2).rounded(.down) * 2), height: max(2, (size.height * k / 2).rounded(.down) * 2))
        }
        return p
    }
    var about: String {
        let s = "\(Int(size.width))×\(Int(size.height))"
        if format == .gif { return "\(s), \(Int((1 / frame).rounded())) pictures a second, no sound" }
        guard let estimate else { return s }
        return "\(s), up to about \(Self.bytes(estimate))"
    }
    static func bytes(_ n: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(max(n, 100_000)), countStyle: .file) }
}

/// Asked each time a recording is saved. Starts on the defaults from Settings.
struct SaveOptions: View {
    let plan: (Optimize, Int, VideoFormat) -> VideoPlan?
    let done: (Optimize?, Int, VideoFormat) -> Void
    @State var level: Optimize
    @State var megabytes: Int
    @State var format: VideoFormat
    @State private var keep = false

    var body: some View {
        let now = plan(level, megabytes, format)
        VStack(alignment: .leading, spacing: 14) {
            Text("Save as").font(.headline)
            Picker("Format", selection: $format) { ForEach(VideoFormat.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            Text(format == .gif && now == nil && level != .limit ? "Too long for a GIF. Trim it to a minute or less, or pick another format." : format.about).font(.caption)
                .foregroundStyle(format == .gif && now == nil && level != .limit ? .red : .secondary).frame(height: 30, alignment: .topLeading)
            Text("What is it for?").font(.headline)
            VStack(spacing: 6) {
                ForEach(Optimize.allCases) { o in
                    Button { level = o } label: { row(o) }.buttonStyle(.plain)
                        .accessibilityElement(children: .combine).accessibilityAddTraits(level == o ? [.isButton, .isSelected] : .isButton)
                }
            }
            // Always takes up its room, so the window never has to change size.
            HStack {
                Text("Keep it under")
                TextField("", value: $megabytes, format: .number).frame(width: 60).multilineTextAlignment(.trailing).accessibilityLabel("Size limit in megabytes")
                Text("MB")
                Text(!Optimize.limits.contains(megabytes) ? "Enter 1 to 2000." : now == nil ? format == .gif ? "Too long. Trim to a minute or less." : "Too long to fit. Raise it or trim." : "").font(.caption).foregroundStyle(.red)
            }.textFieldStyle(.roundedBorder).opacity(level == .limit ? 1 : 0).disabled(level != .limit).accessibilityHidden(level != .limit)
            Toggle("Make this my default", isOn: $keep)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { done(nil, megabytes, format) }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if keep { Optimize.standard = level; VideoFormat.standard = format; if level == .limit { Optimize.megabytes = megabytes } }
                    done(level, megabytes, format)
                }.keyboardShortcut(.defaultAction).disabled(now == nil || (level == .limit && !Optimize.limits.contains(megabytes)))
            }
        }
        .padding(20).frame(width: 460)
    }
    private func row(_ o: Optimize) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: level == o ? "largecircle.fill.circle" : "circle").foregroundStyle(level == o ? Color.accentColor : .secondary).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(o.title).fontWeight(.medium)
                Text(o.about(format)).font(.caption).foregroundStyle(.secondary)
                if let p = plan(o, megabytes, format) {
                    Text(o == .limit ? "\(format == .gif ? "Starts at " : "")\(Int(p.size.width))×\(Int(p.size.height)), under \(megabytes) MB" : p.about).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(level == o ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}

extension VideoExport {
    /// Writes with a set number of bits a second, which the ordinary exporter can't do.
    static func squeeze(_ asset: AVAsset, _ comp: AVVideoComposition, _ sounds: [([AVAssetTrack], AVAudioMix)], _ plan: VideoPlan, bits: Double, range: CMTimeRange, to url: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        let reader = try AVAssetReader(asset: asset), writer = try AVAssetWriter(outputURL: url, fileType: plan.format == .mov ? .mov : .mp4)
        reader.timeRange = range
        writer.shouldOptimizeForNetworkUse = true
        let from = AVAssetReaderVideoCompositionOutput(videoTracks: try await asset.loadTracks(withMediaType: .video),
                                                       videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        from.videoComposition = comp
        from.alwaysCopiesSampleData = false
        let hevc = plan.format == .hevc
        var squeezing: [String: Any] = [AVVideoAverageBitRateKey: Int(bits), AVVideoMaxKeyFrameIntervalDurationKey: 4, AVVideoExpectedSourceFrameRateKey: Int((1 / plan.frame).rounded())]
        if !hevc { squeezing[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        let into = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : .h264, AVVideoWidthKey: Int(plan.size.width), AVVideoHeightKey: Int(plan.size.height), AVVideoColorPropertiesKey: colors,
            AVVideoCompressionPropertiesKey: squeezing])
        reader.add(from); writer.add(into)
        var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(from, into)]
        for (tracks, mix) in sounds {
            let o = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
                                                                                     AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
            o.audioMix = mix
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: Int(plan.sound > 0 ? plan.sound : 192_000)])
            reader.add(o); writer.add(i); pairs.append((o, i))
        }
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        guard writer.startWriting() else { reader.cancelReading(); throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: range.start)
        let job = Job(reader, writer)
        await withTaskGroup(of: Void.self) { group in
            for (n, p) in pairs.enumerated() {
                let one = Feed(p.0, p.1)
                group.addTask {
                    var last = -1.0
                    while job.writer.status == .writing {
                        guard one.input.isReadyForMoreMediaData else { try? await Task.sleep(for: .milliseconds(3)); continue }
                        guard let s = one.output.copyNextSampleBuffer() else { break }
                        guard one.input.append(s) else { break }
                        let done = (s.presentationTimeStamp - range.start).seconds / range.duration.seconds
                        if n == 0, done - last > 0.02 { last = done; await progress(min(max(done, 0), 1)) }
                    }
                    one.input.markAsFinished()
                }
            }
        }
        guard reader.status == .completed, writer.status == .writing else {
            let error = writer.error ?? reader.error ?? CocoaError(.fileWriteUnknown)
            reader.cancelReading(); writer.cancelWriting()
            throw error
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
    /// A looping GIF. It has no sound, and every picture is kept in memory until the end, so it suits short clips.
    static func gif(_ asset: AVAsset, _ comp: AVVideoComposition, _ plan: VideoPlan, range: CMTimeRange, to url: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let from = AVAssetReaderVideoCompositionOutput(videoTracks: try await asset.loadTracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        from.videoComposition = comp
        reader.add(from)
        // The file has to be told how many pictures to expect, and then get exactly that many.
        let count = max(1, Int((range.duration.seconds / plan.frame).rounded()))
        guard let file = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, count, nil), reader.startReading() else { throw reader.error ?? CocoaError(.fileWriteUnknown) }
        CGImageDestinationSetProperties(file, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let each = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: plan.frame, kCGImagePropertyGIFUnclampedDelayTime: plan.frame]] as CFDictionary
        var added = 0, last: CGImage?
        while added < count, let s = from.copyNextSampleBuffer() {
            // Pictures are picked by their time, since they may arrive at the recording's own rate.
            let t = s.presentationTimeStamp.seconds - range.start.seconds
            guard t >= Double(added) * plan.frame - 0.001, let b = s.imageBuffer else { continue }
            var picture: CGImage?
            VTCreateCGImageFromCVPixelBuffer(b, options: nil, imageOut: &picture)
            guard let picture else { continue }
            // A still stretch arrives as one picture; it is repeated to fill its time.
            while let last, added < count - 1, Double(added + 1) * plan.frame <= t + 0.001 { CGImageDestinationAddImage(file, last, each); added += 1 }
            CGImageDestinationAddImage(file, picture, each)
            added += 1; last = picture
            if added % 5 == 0 { await progress(Double(added) / Double(count) * 0.9) }
        }
        reader.cancelReading()
        guard let last else { throw reader.error ?? CocoaError(.fileWriteUnknown) }
        while added < count { CGImageDestinationAddImage(file, last, each); added += 1 }
        guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
    }
    static let colors = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]

    // Each is used by one task at a time.
    private final class Feed: @unchecked Sendable {
        let output: AVAssetReaderOutput, input: AVAssetWriterInput
        init(_ o: AVAssetReaderOutput, _ i: AVAssetWriterInput) { output = o; input = i }
    }
    private final class Job: @unchecked Sendable {
        let reader: AVAssetReader, writer: AVAssetWriter
        init(_ r: AVAssetReader, _ w: AVAssetWriter) { reader = r; writer = w }
    }
}
