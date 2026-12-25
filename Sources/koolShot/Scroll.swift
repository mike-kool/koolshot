import AppKit
import ScreenCaptureKit
import SwiftUI

/// Joins pictures of the same area, taken as its contents scroll up, into one tall picture.
/// A bar that stays put at the top or bottom of the area (a sticky header or footer) is kept once.
struct Stitcher {
    enum Step: Equatable { case first, same, added(Int), back, lost, full }
    let width: Int, height: Int
    /// The most rows it will hold: about 200 MB of picture.
    let most: Int
    private(set) var data = Data()
    private var last: [Float] = []
    private static let bins = 24
    var rows: Int { width > 0 ? data.count / (width * 4) : 0 }

    init(width: Int, height: Int) {
        self.width = width; self.height = height
        most = max(height, min(40_000, 200_000_000 / max(1, width * 4)))
    }

    private func bytes(_ image: CGImage) -> Data? {
        var d = Data(count: width * height * 4)
        let ok = d.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .none
            c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? d : nil
    }
    /// A short description of each row: how bright it is in each of a few stretches across it.
    private func describe(_ d: Data) -> [Float] {
        var out = [Float](repeating: 0, count: height * Self.bins)
        d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            let b = p.bindMemory(to: UInt8.self)
            for y in 0..<height {
                for k in 0..<Self.bins {
                    let x0 = k * width / Self.bins, x1 = max(x0 + 1, (k + 1) * width / Self.bins)
                    var sum = 0, n = 0, x = x0
                    while x < x1 { let i = (y * width + x) * 4; sum += Int(b[i]) + Int(b[i + 1]) + Int(b[i + 2]); n += 1; x += 2 }
                    out[y * Self.bins + k] = Float(sum) / Float(n * 3)
                }
            }
        }
        return out
    }
    private func differ(_ a: [Float], _ i: Int, _ b: [Float], _ j: Int) -> Float {
        var s: Float = 0
        let x = i * Self.bins, y = j * Self.bins
        for k in 0..<Self.bins { s += abs(a[x + k] - b[y + k]) }
        return s / Float(Self.bins)
    }
    /// How unlike the new picture is to the last one moved up by `d` rows, between the bars that stay put. Stops early once it's worse than `limit`.
    private func cost(_ new: [Float], moved d: Int, top: Int, bottom: Int, step: Int, limit: Float) -> Float {
        // Moved up by d, the new row y shows what the old row y + d did. Moved down (d below zero), the other way round.
        let from = max(top, top - d), to = min(height - bottom, height - bottom - d)
        guard to - from >= 8 else { return .infinity }
        var s: Float = 0, n: Float = 0
        let stop = limit * Float((to - from + step - 1) / step)
        var y = from
        while y < to { s += differ(last, y + d, new, y); n += 1; if s > stop { return .infinity }; y += step }
        return s / n
    }

    mutating func add(_ image: CGImage) -> Step {
        guard let d = bytes(image) else { return .lost }
        let new = describe(d)
        if last.isEmpty { data = d; last = new; return .first }
        guard rows < most else { return .full }
        var whole: Float = 0
        for y in 0..<height { whole += differ(last, y, new, y) }
        if whole / Float(height) < 0.35 { return .same }
        // Rows that didn't change at the top and bottom: bars that stay put, or blank space. Either way they're the same in both.
        let same: Float = 1.0, cap = height / 3
        var top = 0, bottom = 0
        while top < cap, differ(last, top, new, top) < same { top += 1 }
        while bottom < cap, differ(last, height - 1 - bottom, new, height - 1 - bottom) < same { bottom += 1 }
        let room = height - top - bottom, keep = max(16, room / 10), good: Float = 1.6
        guard room - keep >= 1 else { return .lost }
        let step = max(1, room / 160)
        var best = 0, least = good
        for move in 1...(room - keep) {
            let c = cost(new, moved: move, top: top, bottom: bottom, step: step, limit: least)
            if c < least - 0.02 { least = c; best = move }
        }
        if best > 0, cost(new, moved: best, top: top, bottom: bottom, step: 1, limit: good) < good {
            let w = width * 4
            data.removeLast(bottom * w)
            data.append(d.subdata(in: (height - bottom - best) * w..<height * w))
            last = new
            if rows > most { data.removeLast((rows - most) * w); return .full }
            return .added(best)
        }
        for move in 1...(room - keep) where cost(new, moved: -move, top: top, bottom: bottom, step: step, limit: good) < good { return .back }
        return .lost
    }

    func image() -> CGImage? {
        guard rows > 0, let p = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// Scrolling capture: you scroll, koolShot keeps taking pictures of the area and joins them into one tall one.
@MainActor
final class ScrollCapture: ObservableObject {
    @Published private(set) var tall = 0
    @Published private(set) var note = "Scroll down slowly"
    @Published private(set) var trouble = false
    private(set) var active = false
    var onShot: (Shot) -> Void = { _ in }
    var onCancel: () -> Void = {}
    /// Stands in for the screen in checks.
    var pictures: (() async -> CGImage?)?
    private var stitcher: Stitcher?
    private(set) var border: AreaFrame?, bar: NSPanel?
    private var screen: NSScreen?, scale: CGFloat = 2, run = 0
    var doneKey = ""

    /// `r` is in points from the top left of the screen.
    func begin(_ r: CGRect, on screen: NSScreen) {
        guard !active else { return }
        let s = screen.backingScaleFactor
        // Whole pixels, so every picture lines up with the one before.
        let r = CGRect(x: (r.minX * s).rounded() / s, y: (r.minY * s).rounded() / s, width: (r.width * s).rounded() / s, height: (r.height * s).rounded() / s)
        guard r.width * s >= 40, r.height * s >= 60 else { onCancel(); return }
        active = true; self.screen = screen; scale = s; run += 1
        tall = 0; note = "Scroll down slowly"; trouble = false
        stitcher = Stitcher(width: Int(r.width * s), height: Int(r.height * s))
        let up = CGRect(x: screen.frame.minX + r.minX, y: screen.frame.maxY - r.maxY, width: r.width, height: r.height)
        let b = AreaFrame()
        b.setAccessibilityLabel("Scrolling capture area")
        // No outline when the area fills the screen: there's nowhere outside it to draw one.
        if r.width < screen.frame.width - 1 || r.height < screen.frame.height - 1 { b.show(up, on: screen.frame, grips: nil); b.orderFrontRegardless() }
        border = b
        let host = FirstClickHost(rootView: ScrollBar(capture: self))
        let size = host.fittingSize
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Recorder.dress(p)
        p.hasShadow = true; p.isMovableByWindowBackground = true
        host.wantsLayer = true; host.layer?.cornerRadius = 12; host.layer?.masksToBounds = true
        p.contentView = host
        p.setAccessibilityLabel("Scrolling capture")
        let room = screen.visibleFrame
        let y = up.minY - size.height - 14 >= room.minY ? up.minY - size.height - 14 : max(up.minY, room.minY) + 14
        p.setFrameOrigin(NSPoint(x: min(max(up.midX - size.width / 2, room.minX + 8), room.maxX - size.width - 8), y: y))
        if pictures == nil { p.orderFrontRegardless() }
        bar = p
        let mine = run
        Task {
            do {
                var take = pictures
                if take == nil {
                    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                    guard let d = content.displays.first(where: { $0.displayID == screen.displayID }) else { throw CocoaError(.featureUnsupported) }
                    let own = Set(NSApp.windows.filter { $0.isVisible && !($0 is PinPanel) }.map { CGWindowID($0.windowNumber) })
                    let filter = SCContentFilter(display: d, excludingWindows: content.windows.filter { own.contains($0.windowID) })
                    let c = SCStreamConfiguration()
                    c.sourceRect = r
                    c.width = Int(r.width * s); c.height = Int(r.height * s)
                    c.showsCursor = false; c.captureResolution = .best
                    take = { try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c) }
                }
                while active, run == mine {
                    if let image = await take?(), active, run == mine { took(image) }
                    try? await Task.sleep(for: .milliseconds(pictures == nil ? 110 : 1))
                }
            } catch {
                guard active, run == mine else { return }
                cancel()
                NSApp.activate(ignoringOtherApps: true)
                NSAlert(error: error).runModal()
            }
        }
    }

    /// Adds one picture of the area. Returns what became of it.
    @discardableResult func took(_ image: CGImage) -> Stitcher.Step {
        guard active, var s = stitcher else { return .lost }
        stitcher = nil // so the picture isn't copied while it's added to
        let step = s.add(image)
        stitcher = s
        tall = s.rows
        switch step {
        case .first, .added: note = "Scroll down slowly"; trouble = false
        case .same: if !trouble { note = "Scroll down slowly" }
        case .back: note = "Scroll down to carry on"; trouble = false
        case .lost: note = "Too fast. Scroll back up a little."; trouble = true
        case .full: note = "That's as tall as it goes. Press Done."; trouble = true
        }
        return step
    }

    func done() {
        guard active else { return }
        let image = stitcher?.image(), screen = screen, s = scale
        close()
        if let image { onShot(Shot(image: image, scale: s, screen: screen)) } else { onCancel() }
    }
    func cancel() { guard active else { return }; close(); onCancel() }
    private func close() {
        active = false; run += 1
        border?.orderOut(nil); border = nil
        bar?.orderOut(nil); bar = nil
        stitcher = nil
    }
}

/// The small bar under a scrolling capture.
struct ScrollBar: View {
    @ObservedObject var capture: ScrollCapture
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: capture.trouble ? "exclamationmark.triangle.fill" : "arrow.down.circle.fill").font(.system(size: 18))
                .foregroundStyle(capture.trouble ? Color.orange : Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(capture.note).font(.system(size: 13, weight: .semibold))
                Text(capture.tall > 0 ? "\(capture.tall.formatted()) px tall so far" : "Starting…").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }.frame(width: 226, alignment: .leading)
            Button("Cancel") { capture.cancel() }.help("Throw this capture away")
            Button { capture.done() } label: { Text("Done").fontWeight(.semibold).padding(.horizontal, 6) }
                .buttonStyle(.borderedProminent).help(capture.doneKey.isEmpty ? "Open the tall picture in the editor" : "Open the tall picture in the editor (\(capture.doneKey))")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.bar)
        .fixedSize()
    }
}
