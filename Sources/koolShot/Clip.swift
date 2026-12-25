import AppKit
import AVFoundation
import VideoToolbox

/// A video being marked up: where the playhead is, and the frame that's there.
@MainActor
final class Clip {
    let url: URL
    let asset: AVURLAsset
    let duration: Double
    /// Seconds from one frame to the next.
    let step: Double
    let sounds: [SoundTrack]
    /// The camera recorded alongside, if there was one, and its picture for the moment being shown.
    let camera: CameraTrack?
    private(set) var cameraFrame: CGImage?
    /// Called when the shape of a sound is ready to draw.
    var onSounds: () -> Void = {}
    /// Parts to jump over as it plays: they've been cut out.
    var skips: [ClosedRange<Double>] = []
    private var mixed: ([SoundEdit], ClosedRange<Double>)?
    /// Plays with these changes to the sound.
    func hear(_ edits: [SoundEdit], kept: ClosedRange<Double>) {
        guard !sounds.isEmpty, mixed == nil || mixed! != (edits, kept) else { return }
        mixed = (edits, kept)
        player.currentItem?.audioMix = SoundEdit.mix(sounds.map(\.track), edits, kept: kept)
    }
    private(set) var time = 0.0
    private(set) var playing = false
    /// True for a fresh recording, whose file goes away with its window. Never for a file the user opened.
    private let owned: Bool
    private let player: AVPlayer
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    private let still: AVAssetImageGenerator
    private var ticker: Timer?
    private var playEnd = 0.0
    private var loading = false, wanted: Double?
    var onFrame: (CGImage) -> Void = { _ in }
    var onTime: () -> Void = {}

    static func load(_ url: URL, owned: Bool, camera: URL? = nil) async throws -> (clip: Clip, first: CGImage) {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
        let rate = Double(try await track.load(.nominalFrameRate)), length = try await track.load(.timeRange).end.seconds
        guard length > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let c = Clip(url: url, asset: asset, duration: length, step: 1 / min(max(rate.rounded(), 30), 60), sounds: try await SoundTrack.load(asset, url), camera: await CameraTrack.load(camera), owned: owned)
        let first = try await c.still.image(at: .zero).image
        c.cameraFrame = await c.camera?.frame(at: 0)
        return (c, first)
    }
    private init(url: URL, asset: AVURLAsset, duration: Double, step: Double, sounds: [SoundTrack], camera: CameraTrack?, owned: Bool) {
        self.url = url; self.asset = asset; self.duration = duration; self.step = step; self.sounds = sounds; self.camera = camera; self.owned = owned
        let item = AVPlayerItem(asset: asset)
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        still = AVAssetImageGenerator(asset: asset)
        still.appliesPreferredTrackTransform = true
        still.requestedTimeToleranceBefore = .zero; still.requestedTimeToleranceAfter = .zero
        for s in sounds { Task { [weak self] in await s.measure(asset); self?.onSounds() } }
    }

    func seek(_ t: Double) {
        if playing { halt() }
        time = min(max(t, 0), duration)
        onTime()
        wanted = time
        guard !loading else { return }
        loading = true
        Task {
            // Only the latest place asked for matters while scrubbing.
            while let t = wanted {
                wanted = nil
                let at = CMTime(seconds: min(t, max(0, duration - 0.001)), preferredTimescale: 6000)
                let f = try? await still.image(at: at).image, mine = await camera?.frame(at: t)
                if let f, !playing { cameraFrame = mine; onFrame(f) }
            }
            loading = false
        }
    }

    func play(_ range: ClosedRange<Double>) {
        guard !playing else { return }
        if time < range.lowerBound || time >= range.upperBound - step { time = range.lowerBound }
        if let c = skips.first(where: { time >= $0.lowerBound && time < $0.upperBound }) { time = min(c.upperBound, range.upperBound) }
        playEnd = range.upperBound
        // The microphone and the computer's audio are separate tracks; play both.
        player.currentItem?.tracks.filter { $0.assetTrack?.mediaType == .audio }.forEach { $0.isEnabled = true }
        playing = true
        onTime()
        player.seek(to: CMTime(seconds: time, preferredTimescale: 6000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { if self?.playing == true { self?.player.play(); self?.camera?.player.play() } }
        }
        camera?.player.seek(to: CMTime(seconds: time, preferredTimescale: 6000), toleranceBefore: .zero, toleranceAfter: .zero)
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }
    func pause() { if playing { seek(time) } }
    private func halt() { playing = false; player.pause(); camera?.player.pause(); ticker?.invalidate(); ticker = nil }
    private func tick() {
        guard player.rate != 0 || player.currentTime().seconds >= duration - step else { return }
        let now = player.currentTime()
        if now.seconds >= playEnd - 0.005 { seek(playEnd); return }
        if let c = skips.first(where: { now.seconds >= $0.lowerBound - 0.005 && now.seconds < $0.upperBound - step / 2 }) {
            let to = CMTime(seconds: min(c.upperBound, playEnd), preferredTimescale: 6000)
            time = to.seconds
            player.seek(to: to, toleranceBefore: .zero, toleranceAfter: .zero)
            camera?.player.seek(to: to, toleranceBefore: .zero, toleranceAfter: .zero)
            onTime(); return
        }
        time = max(time, now.seconds)
        if let camera {
            let its = camera.player.currentTime()
            // The two players start together; put the camera back in step if it wanders.
            if camera.player.rate != 0, abs(its.seconds - now.seconds) > 0.12 { camera.player.seek(to: now, toleranceBefore: .zero, toleranceAfter: .zero) }
            if camera.output.hasNewPixelBuffer(forItemTime: its), let b = camera.output.copyPixelBuffer(forItemTime: its, itemTimeForDisplay: nil) {
                var f: CGImage?
                VTCreateCGImageFromCVPixelBuffer(b, options: nil, imageOut: &f)
                if let f { cameraFrame = f }
            }
        }
        if output.hasNewPixelBuffer(forItemTime: now), let b = output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) {
            var f: CGImage?
            VTCreateCGImageFromCVPixelBuffer(b, options: nil, imageOut: &f)
            if let f { onFrame(f) }
        }
        onTime()
    }

    func close() {
        halt()
        player.replaceCurrentItem(with: nil)
        camera?.close()
        if owned { try? FileManager.default.removeItem(at: url); if let c = camera?.url { try? FileManager.default.removeItem(at: c) } }
    }

    static func stamp(_ s: Double, tenths: Bool = false) -> String {
        let t = Int((s * 10).rounded(.down))
        return String(format: "%d:%02d", t / 600, t / 10 % 60) + (tenths ? ".\(t % 10)" : "")
    }
}

/// Draws the marks into every frame and writes a video that plays anywhere.
enum VideoExport {
    private final class Overlays: @unchecked Sendable {
        private let lock = NSLock()
        private var key: [UUID]?, picture: CIImage?
        func get(_ marks: [Annotation], _ make: () -> CGImage?) -> CIImage? {
            lock.lock(); defer { lock.unlock() }
            let k = marks.map(\.id)
            if k != key { key = k; picture = make().map { CIImage(cgImage: $0) } }
            return picture
        }
    }

    /// With a size limit, writes again until the file really is under it.
    static func run(_ asset: AVAsset, state: EditorModel.State, scale: CGFloat, step: Double, plan: VideoPlan? = nil, camera: URL? = nil, to url: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        guard var p = plan, let limit = p.limit else { try await write(asset, state: state, scale: scale, step: step, plan: plan, camera: camera, to: url, progress: progress); return }
        for _ in 0..<5 {
            try? FileManager.default.removeItem(at: url)
            try await write(asset, state: state, scale: scale, step: step, plan: p, camera: camera, to: url, progress: progress)
            let got = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? .max
            if got <= limit { return }
            let next = p.smaller(by: Double(limit) / Double(got))
            if next == p { break } // nothing left to give up
            p = next
        }
        throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "This recording couldn't be made small enough. Raise the limit or trim it."])
    }

    private static func write(_ whole: AVAsset, state before: EditorModel.State, scale: CGFloat, step: Double, plan given: VideoPlan? = nil, camera: URL? = nil, to url: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        // The camera is laid over each finished frame, on top of the marks.
        // With parts cut out, what's saved is the kept stretches joined end to end. Marks, the camera and the zoom still go by the recording's own time.
        var edited = before, asset = whole, moment: @Sendable (Double) -> Double = { $0 }
        let length = try await whole.load(.duration).seconds, keptAll = before.trim ?? 0...length, gone = Cuts.tidy(before.cuts, in: keptAll)
        if !gone.isEmpty {
            asset = try await Cuts.joined(whole, keptAll, gone)
            moment = { Cuts.source($0, keptAll, gone) }
            edited.trim = nil; edited.cuts = []
            edited.sounds = before.sounds.map { s in
                var s = s
                let span = s.heard(in: keptAll)?.range ?? s.span ?? keptAll
                s.span = Cuts.saved(span.lowerBound, keptAll, gone)...max(Cuts.saved(span.lowerBound, keptAll, gone), Cuts.saved(span.upperBound, keptAll, gone))
                return s
            }
        }
        var state = edited
        state.marks.removeAll { $0.tool == .camera }
        let me = before.marks.first { $0.tool == .camera && $0.points.count > 1 }, box = me.map { rectBetween($0.points[0], $0.points[1]) } ?? .zero
        var feed: CameraFeed?, stamp: CameraLook.Stamp?
        if let me, let camera, box.width > 1, box.height > 1 {
            feed = await CameraFeed(camera, from: before.trim?.lowerBound ?? 0)
            stamp = CameraLook.Stamp(me.cameraShape, size: box.size, scale: scale)
        }
        let context = CIContext(), srgb = CGColorSpace(name: CGColorSpace.sRGB)!, overlays = Overlays()
        let page = Renderer.outer(state.crop, state.backdrop, scale).integral
        let plan = given ?? VideoPlan.make(.best, page: page.size, chosen: state.size, seconds: 1, step: step, hasSound: true)!, size = plan.size
        // Rounding to even numbers trims an edge by a pixel at most; it must not squash the picture.
        let want = state.size.pixels(for: page.size), k = max(size.width / want.width, size.height / want.height)
        let kx = want.width * k / page.width, ky = want.height * k / page.height

        let comp = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            let source = request.sourceImage, t = moment(request.compositionTime.seconds)
            // A zoom isn't drawn: it moves the picture.
            let marks = state.marks.filter { $0.shows(at: t) && $0.tool != .zoom }
            var out: CIImage
            let height = source.extent.height
            if state.backdrop < 0, marks.allSatisfy({ $0.tool.standsAlone }) {
                // These don't depend on what's under them, so one drawing serves many frames.
                out = source.transformed(by: CGAffineTransform(translationX: -page.minX, y: page.maxY - height))
                if !marks.isEmpty {
                    guard let o = overlays.get(marks, { Renderer(size: source.extent.size, scale: scale).overlay(marks, page: page) }) else {
                        request.finish(with: CocoaError(.fileWriteUnknown)); return
                    }
                    out = o.composited(over: out)
                }
            } else {
                // Never pass a frame through unmarked: it could show something meant to be blurred.
                guard let frame = context.createCGImage(source, from: source.extent, format: .BGRA8, colorSpace: srgb),
                      let drawn = Renderer(image: frame, scale: scale).export(marks, crop: state.crop, backdrop: state.backdrop) else {
                    request.finish(with: CocoaError(.fileWriteUnknown)); return
                }
                out = CIImage(cgImage: drawn)
            }
            if let v = ZoomMove.view(state.marks, page: page, at: t) {
                // From the page's own measure (y down) to the picture's (y up, starting at its corner).
                let r = CGRect(x: v.minX - page.minX, y: page.maxY - v.maxY, width: v.width, height: v.height), k = page.width / v.width
                out = out.cropped(to: r).transformed(by: CGAffineTransform(scaleX: k, y: k).translatedBy(x: -r.minX, y: -r.minY))
            }
            // The camera stays where it is, on top.
            if let me, let feed, let stamp, me.shows(at: t), let picture = feed.frame(at: t) {
                out = CameraLook.place(picture, in: box, page: page, over: out, stamp: stamp)
            }
            if kx != 1 || ky != 1 { out = out.transformed(by: CGAffineTransform(scaleX: kx, y: ky), highQualityDownsample: kx < 1) }
            request.finish(with: out.cropped(to: CGRect(origin: .zero, size: size)), context: context)
        }
        comp.renderSize = size
        comp.frameDuration = CMTime(seconds: plan.frame, preferredTimescale: 6000)
        let trim = state.trim.map { CMTimeRange(start: CMTime(seconds: $0.lowerBound, preferredTimescale: 6000), end: CMTime(seconds: $0.upperBound, preferredTimescale: 6000)) }
        let all = try await asset.load(.duration), range = trim ?? CMTimeRange(start: .zero, duration: all)
        if plan.format == .gif { try await gif(asset, comp, plan, range: range, to: url, progress: progress); return }
        let voices = try await asset.loadTracks(withMediaType: .audio), kept = state.trim ?? 0...all.seconds
        // One mixed track, since most players only play the first.
        let mix = voices.isEmpty ? nil : SoundEdit.mix(voices, state.sounds, kept: kept)
        if plan.video != nil || plan.format == .mov {
            comp.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2; comp.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2; comp.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            var sounds: [([AVAssetTrack], AVAudioMix)] = []
            if plan.format == .mov {
                // For editing: each sound that's heard stays a track of its own, with its changes already made.
                for (i, t) in voices.enumerated() {
                    let e = state.sounds.indices.contains(i) ? state.sounds[i] : SoundEdit()
                    guard e.heard(in: kept) != nil else { continue }
                    let one = AVMutableAudioMix()
                    one.inputParameters = [e.parameters(t, kept: kept)]
                    sounds.append(([t], one))
                }
            } else if let mix, plan.sound > 0 { sounds = [(voices, mix)] }
            let bits = plan.video ?? Double(size.width * size.height) / plan.frame * 0.2
            try await squeeze(asset, comp, sounds, plan, bits: bits, range: range, to: url, progress: progress)
            return
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: plan.format == .hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality) else { throw CocoaError(.fileWriteUnknown) }
        session.videoComposition = comp
        session.audioMix = mix
        session.shouldOptimizeForNetworkUse = true
        if let trim { session.timeRange = trim }
        let watch = Task { for await s in session.states(updateInterval: 0.25) { if case .exporting(let p) = s { await progress(p.fractionCompleted) } } }
        defer { watch.cancel() }
        try await session.export(to: url, as: .mp4)
    }
}
