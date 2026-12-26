import AppKit

/// The last few screenshots, kept on this Mac so one closed without saving can be opened again, markup and all.
/// Each is a small project in koolShot's own folder; the oldest make way for new ones.
@MainActor
enum Recents {
    struct Entry: Equatable { let url: URL; let date: Date; let size: CGSize }
    static let choices = [0, 5, 10, 25]
    /// How many are kept. 0 keeps none.
    static var keep: Int { let n = Prefs.defaults.object(forKey: "recentCount") as? Int ?? 10; return min(max(n, 0), 50) }
    /// Changed by checks, so they never touch the real ones.
    static var folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("koolShot/Recent", isDirectory: true)
    }()
    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss-SSS"; return f
    }()

    /// One spelling of an address, so two for the same place compare equal.
    private static func plain(_ u: URL) -> URL { URL(fileURLWithPath: u.standardizedFileURL.path, isDirectory: true) }
    /// Newest first.
    static var list: [Entry] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return found.filter { $0.pathExtension == Project.ext }.compactMap { u -> Entry? in
            let name = u.deletingPathExtension().lastPathComponent, parts = name.split(separator: "_")
            guard parts.count == 3, let d = stamp.date(from: String(parts[0])), let w = Int(parts[1]), let h = Int(parts[2]) else { return nil }
            return Entry(url: plain(u), date: d, size: CGSize(width: w, height: h))
        }.sorted { $0.date > $1.date }
    }
    static func thumb(_ e: Entry) -> NSImage? { NSImage(contentsOf: e.url.appendingPathComponent("thumb.png")) }
    static func title(_ e: Entry, now: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDate(e.date, inSameDayAs: now) ? "'Today' h:mm a" : "MMM d, h:mm a"
        return "\(f.string(from: e.date))   \(Int(e.size.width))×\(Int(e.size.height))"
    }

    /// Keeps a new screenshot. Returns where, so its markup can be added when the editor closes.
    @discardableResult
    static func add(_ image: CGImage, scale: CGFloat, state: EditorModel.State, at date: Date = Date()) async -> URL? {
        guard keep > 0 else { return nil }
        let url = plain(folder.appendingPathComponent("\(stamp.string(from: date))_\(image.width)_\(image.height).\(Project.ext)"))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await Project.write(state, scale: scale, picture: image, recording: nil, into: url, fresh: true)
            write(thumb: image, to: url)
        } catch { try? FileManager.default.removeItem(at: url); return nil }
        trim()
        return plain(url) // now that it exists: macOS spells an address under /private/tmp differently once there's a file there
    }
    /// Records the markup as it was when the editor closed, and how it looked.
    static func update(_ url: URL, state: EditorModel.State, scale: CGFloat, look: CGImage?) async {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? await Project.write(state, scale: scale, picture: nil, recording: nil, into: url, fresh: false)
        if let look { write(thumb: look, to: url) }
    }
    private static func write(thumb image: CGImage, to url: URL) {
        let most: CGFloat = 240, k = min(1, most / CGFloat(max(image.width, image.height)))
        let w = max(1, Int(CGFloat(image.width) * k)), h = max(1, Int(CGFloat(image.height) * k))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.interpolationQuality = .high
        // A very tall picture shows its top.
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        if let small = c.makeImage() { try? NSBitmapImageRep(cgImage: small).representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("thumb.png")) }
    }
    /// Removes the oldest beyond the number kept.
    static func trim() { for e in list.dropFirst(keep) { try? FileManager.default.removeItem(at: e.url) } }
    static func clear() { for e in list { try? FileManager.default.removeItem(at: e.url) } }
}
