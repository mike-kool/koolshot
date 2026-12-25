import AppKit
import AVFoundation
import CoreImage

/// The outline of the camera picture laid over a recording.
enum CameraShape: Int, CaseIterable {
    case circle, rounded, rectangle
    var title: String { ["Circle", "Rounded", "Rectangle"][rawValue] }
    var symbol: String { ["circle", "app", "rectangle"][rawValue] }
    /// Width over height. A circle keeps the middle of the camera's wide picture.
    var aspect: CGFloat { self == .circle ? 1 : 4.0 / 3 }
    func path(_ r: CGRect) -> CGPath {
        switch self {
        case .circle: return CGPath(ellipseIn: r, transform: nil)
        case .rounded: let c = min(r.width, r.height) * 0.12; return CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil)
        case .rectangle: return CGPath(rect: r, transform: nil)
        }
    }
}

/// What the user chose for the camera, and where it starts out.
@MainActor
enum CameraPrefs {
    static var shape: CameraShape { CameraShape(rawValue: Prefs.defaults.integer(forKey: "cameraShape")) ?? .circle }
    /// 0 small, 1 medium, 2 large: its height as part of the recording's shorter side.
    static var size: CGFloat { [0.2, 0.28, 0.38][min(max(Prefs.defaults.object(forKey: "cameraSize") as? Int ?? 1, 0), 2)] }
    /// 0 bottom right, 1 bottom left, 2 top right, 3 top left.
    static var corner: Int { min(max(Prefs.defaults.object(forKey: "cameraCorner") as? Int ?? 0, 0), 3) }
    static var mirrored: Bool { Prefs.defaults.object(forKey: "cameraMirror") as? Bool ?? true }
    static var device: String { Prefs.defaults.string(forKey: "cameraDevice") ?? "" }

    /// Where it sits in an area of this size, with y going down from the top.
    static func box(in area: CGSize, shape given: CameraShape? = nil) -> CGRect {
        let shape = given ?? shape
        let side = min(area.width, area.height), h = min(max(side * size, min(64, side)), area.height), w = min(h * shape.aspect, area.width)
        let gap = min(side * 0.04, max(0, (area.width - w) / 2), max(0, (area.height - h) / 2))
        return CGRect(x: corner % 2 == 0 ? area.width - w - gap : gap, y: corner < 2 ? area.height - h - gap : gap, width: w, height: h)
    }
}

/// Draws the camera picture into its box. The window and the saved video share this, so they match.
enum CameraLook {
    static func border(_ scale: CGFloat) -> CGFloat { 2 * scale }
    /// The part of the box a camera picture of this size covers, so it fills the box without being squashed.
    static func fill(_ r: CGRect, picture: CGSize) -> CGRect {
        guard picture.width > 0, picture.height > 0 else { return r }
        let k = max(r.width / picture.width, r.height / picture.height), w = picture.width * k, h = picture.height * k
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    /// The shape to cut the camera to and the white edge around it, made once for a whole video.
    final class Stamp: @unchecked Sendable {
        let mask: CIImage, ring: CIImage
        init?(_ shape: CameraShape, size: CGSize, scale: CGFloat) {
            let w = max(1, Int(size.width.rounded(.up))), h = max(1, Int(size.height.rounded(.up))), r = CGRect(origin: .zero, size: size)
            func draw(_ body: (CGContext) -> Void) -> CIImage? {
                guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
                body(c)
                return c.makeImage().map { CIImage(cgImage: $0) }
            }
            let line = CameraLook.border(scale)
            guard let m = draw({ $0.setFillColor(.white); $0.addPath(shape.path(r)); $0.fillPath() }),
                  let e = draw({ $0.setStrokeColor(CGColor(gray: 1, alpha: 0.9)); $0.setLineWidth(line); $0.addPath(shape.path(r.insetBy(dx: line / 2, dy: line / 2))); $0.strokePath() }) else { return nil }
            mask = m; ring = e
        }
    }
    /// Lays one camera picture over a frame. The frame's bottom left corner is the page's.
    static func place(_ picture: CIImage, in box: CGRect, page: CGRect, over frame: CIImage, stamp: Stamp) -> CIImage {
        let at = CGAffineTransform(translationX: box.minX - page.minX, y: page.maxY - box.maxY)
        let e = picture.extent, f = fill(CGRect(origin: .zero, size: box.size), picture: e.size)
        let fitted = picture.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: f.width / e.width, y: f.height / e.height))
            .transformed(by: CGAffineTransform(translationX: f.minX, y: f.minY)).transformed(by: at)
        let cut = fitted.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: frame, kCIInputMaskImageKey: stamp.mask.transformed(by: at)])
        return stamp.ring.transformed(by: at).composited(over: cut)
    }
}

/// Records the camera to a file of its own, and shows it live while it does.
final class CameraRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "koolShot.camera"), lock = NSLock()
    private var writer: AVAssetWriter?, input: AVAssetWriterInput?, url: URL?, began: Double?, failed = false

    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
    }
    /// The one chosen in Settings, or the Mac's own.
    static func device(_ id: String) -> AVCaptureDevice? { devices().first { $0.uniqueID == id } ?? AVCaptureDevice.default(for: .video) ?? devices().first }

    /// Turns the camera on. Nothing is kept until `start`.
    func open(_ device: AVCaptureDevice, mirrored: Bool) throws {
        let i = try AVCaptureDeviceInput(device: device), o = AVCaptureVideoDataOutput()
        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        guard session.canAddInput(i), session.canAddOutput(o) else {
            session.commitConfiguration()
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "The camera can't be used right now."])
        }
        session.addInput(i)
        o.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        o.alwaysDiscardsLateVideoFrames = true
        o.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(o)
        // As in a mirror, which is how people expect to see themselves.
        if let c = o.connection(with: .video), c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = mirrored }
        session.commitConfiguration()
        queue.async { self.session.startRunning() }
    }
    func start(to url: URL) { lock.lock(); self.url = url; began = nil; failed = false; lock.unlock() }

    func captureOutput(_ output: AVCaptureOutput, didOutput s: CMSampleBuffer, from connection: AVCaptureConnection) {
        lock.lock(); defer { lock.unlock() }
        guard let url, !failed, let b = s.imageBuffer else { return }
        if writer == nil {
            let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b)
            guard let made = try? AVAssetWriter(outputURL: url, fileType: .mov) else { failed = true; return }
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoColorPropertiesKey: VideoExport.colors,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: w * h * 4, AVVideoMaxKeyFrameIntervalDurationKey: 2]])
            i.expectsMediaDataInRealTime = true
            guard made.canAdd(i) else { failed = true; return }
            made.add(i)
            guard made.startWriting() else { failed = true; return }
            made.startSession(atSourceTime: s.presentationTimeStamp)
            // On the same clock as the screen's pictures, so the two can be lined up.
            began = CMSyncConvertTime(s.presentationTimeStamp, from: session.synchronizationClock ?? CMClockGetHostTimeClock(), to: CMClockGetHostTimeClock()).seconds
            writer = made; input = i
        }
        if let input, input.isReadyForMoreMediaData, !input.append(s) { failed = true }
    }

    /// The file, and when its first picture was taken. The camera goes off.
    func stop() async -> (url: URL, began: Double)? {
        let (w, i, u, t) = take()
        queue.async { self.session.stopRunning() }
        guard let w, let u else { return nil }
        i?.markAsFinished()
        await w.finishWriting()
        guard w.status == .completed, let t else { try? FileManager.default.removeItem(at: u); return nil }
        return (u, t)
    }
    private func take() -> (AVAssetWriter?, AVAssetWriterInput?, URL?, Double?) {
        lock.lock(); defer { lock.unlock() }
        let all = (writer, input, url, began)
        writer = nil; input = nil; url = nil
        return all
    }
    func cancel() {
        let (w, _, u, _) = take()
        queue.async { self.session.stopRunning() }
        w?.cancelWriting()
        if let u { try? FileManager.default.removeItem(at: u) }
    }

    /// Where a recording's camera picture is kept: beside it, under the same name.
    static func file(for recording: URL) -> URL {
        recording.deletingLastPathComponent().appendingPathComponent(String(recording.deletingPathExtension().lastPathComponent.prefix(36)) + ".camera.mov")
    }
    /// Shifts the camera so its clock is the recording's: a moment in one is the same moment in the other. Nothing is re-encoded.
    static func align(_ shot: (url: URL, began: Double), to video: URL, firstFrame: Double?) async -> URL? {
        defer { try? FileManager.default.removeItem(at: shot.url) }
        do {
            let a = AVURLAsset(url: video), b = AVURLAsset(url: shot.url)
            guard let v = try await a.loadTracks(withMediaType: .video).first, let c = try await b.loadTracks(withMediaType: .video).first else { return nil }
            let picture = try await v.load(.timeRange), mine = try await c.load(.timeRange)
            let offset = shot.began - (firstFrame ?? shot.began) + picture.start.seconds
            let skip = max(0, -offset), at = max(0, offset), length = mine.duration.seconds - skip
            let comp = AVMutableComposition()
            guard length > 0, let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 6000) }
            try t.insertTimeRange(CMTimeRange(start: mine.start + time(skip), duration: time(length)), of: c, at: time(at))
            let out = file(for: video)
            try? FileManager.default.removeItem(at: out)
            guard let e = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { return nil }
            try await e.export(to: out, as: .mov)
            return out
        } catch { return nil }
    }
}

/// The live camera picture on screen while recording. It's left out of the recording itself:
/// the camera is kept separately and laid over afterwards, where this was.
final class CameraBubble: NSPanel {
    init(_ session: AVCaptureSession, frame: CGRect, shape: CameraShape, mirrored: Bool) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        hidesOnDeactivate = false; isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        let v = NSView(frame: CGRect(origin: .zero, size: frame.size)), live = AVCaptureVideoPreviewLayer(session: session)
        live.videoGravity = .resizeAspectFill
        live.backgroundColor = NSColor(white: 0.15, alpha: 1).cgColor
        live.cornerRadius = shape == .circle ? frame.height / 2 : shape == .rounded ? min(frame.width, frame.height) * 0.12 : 0
        live.masksToBounds = true
        live.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor; live.borderWidth = 2
        if let c = live.connection, c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = mirrored }
        v.layer = live; v.wantsLayer = true
        v.toolTip = "You, as you'll appear in the recording. Drag to move. You can move, resize or remove it afterwards too."
        contentView = v
        setAccessibilityLabel("Camera preview")
    }
    /// Where it is in an area of the screen, as parts of that area, with y going down from the top. Kept inside it.
    func place(in area: CGRect) -> CGRect {
        let w = min(frame.width, area.width), h = min(frame.height, area.height)
        let x = min(max(frame.minX, area.minX), area.maxX - w), y = min(max(frame.minY, area.minY), area.maxY - h)
        return CGRect(x: (x - area.minX) / area.width, y: (area.maxY - y - h) / area.height, width: w / area.width, height: h / area.height)
    }
}

/// A recording's camera picture, read in step with it.
@MainActor
final class CameraTrack {
    let url: URL
    private let asset: AVURLAsset, still: AVAssetImageGenerator, range: ClosedRange<Double>
    let player: AVPlayer
    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])

    /// When the camera's first picture belongs in the recording. A camera that started late has nothing before that.
    nonisolated static func firstPicture(_ track: AVAssetTrack) async -> Double? {
        guard let r = try? await track.load(.timeRange) else { return nil }
        let parts = (try? await track.load(.segments)) ?? []
        return parts.first { !$0.isEmpty }?.timeMapping.target.start.seconds ?? r.start.seconds
    }
    /// Nil when there's no usable camera file.
    static func load(_ url: URL?) async -> CameraTrack? {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        let a = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let t = try? await a.loadTracks(withMediaType: .video).first, let r = try? await t.load(.timeRange), r.duration.seconds > 0,
              let from = await firstPicture(t), from < r.end.seconds else { return nil }
        return CameraTrack(url, a, from...r.end.seconds)
    }
    private init(_ url: URL, _ asset: AVURLAsset, _ range: ClosedRange<Double>) {
        self.url = url; self.asset = asset; self.range = range
        still = AVAssetImageGenerator(asset: asset)
        still.appliesPreferredTrackTransform = true
        still.requestedTimeToleranceBefore = .zero; still.requestedTimeToleranceAfter = .zero
        let item = AVPlayerItem(asset: asset)
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        player.isMuted = true
    }
    /// The picture at a moment of the recording. Before it starts or after it ends, its first or last.
    func frame(at t: Double) async -> CGImage? {
        let at = min(max(t, range.lowerBound + 0.002), max(range.lowerBound + 0.002, range.upperBound - 0.05))
        return try? await still.image(at: CMTime(seconds: at, preferredTimescale: 6000)).image
    }
    func close() { player.pause(); player.replaceCurrentItem(with: nil) }
}

/// Hands out the camera's pictures in order while a video is being saved.
final class CameraFeed: @unchecked Sendable {
    private let reader: AVAssetReader, output: AVAssetReaderTrackOutput, lock = NSLock()
    private var held: (time: Double, picture: CIImage)?, ahead: (time: Double, picture: CIImage)?, ended = false
    /// When the camera's first picture was taken. A camera that started late has blank filler before it.
    private let first: Double

    init?(_ url: URL, from start: Double) async {
        let a = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let t = try? await a.loadTracks(withMediaType: .video).first, let r = try? AVAssetReader(asset: a), let all = try? await a.load(.duration),
              let its = await CameraTrack.firstPicture(t) else { return nil }
        first = its
        let o = AVAssetReaderTrackOutput(track: t, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        guard r.canAdd(o) else { return nil }
        r.add(o)
        // A little early, so the picture for the first moment is there.
        let from = max(0, start - 1)
        if from > 0, from < all.seconds { r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 6000), end: all) }
        guard r.startReading() else { return nil }
        reader = r; output = o
    }
    /// The latest picture taken at or before this moment; the first one, before that. Times must not go backwards.
    func frame(at t: Double) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        while !ended, ahead == nil || ahead!.time <= t {
            if let a = ahead { held = a; ahead = nil }
            guard let s = output.copyNextSampleBuffer() else { ended = true; break }
            guard let b = s.imageBuffer, s.presentationTimeStamp.isNumeric, s.presentationTimeStamp.seconds >= first - 0.001 else { continue }
            ahead = (s.presentationTimeStamp.seconds, CIImage(cvPixelBuffer: b))
        }
        if let a = ahead, a.time <= t { held = a; ahead = nil }
        return (held ?? ahead)?.picture
    }
    deinit { reader.cancelReading() }
}
