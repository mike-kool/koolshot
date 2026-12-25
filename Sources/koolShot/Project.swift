import AppKit
import UniformTypeIdentifiers

/// A screenshot or recording kept with its markup still editable.
/// It's a folder that Finder shows as one file: the untouched picture or recording, any pasted pictures, and a list of the changes.
enum Project {
    static let ext = "koolshot"
    /// What projects were called before the app was renamed. They still open.
    static let oldExt = "shotcraft"
    static let type = UTType(exportedAs: "com.mikekool.koolshot.project")
    static let version = 1

    struct File: Codable, Equatable {
        var version = Project.version
        /// The picture or recording, by its name inside the project.
        var media: String
        var video: Bool
        var scale: Double
        var crop: [Double]
        var backdrop: Int
        var trim: [Double]?
        var size: OutputSize
        var sounds: [Sound]
        var marks: [Mark]
        /// The camera recorded with it, by its name inside the project. Its clock is the recording's.
        var camera: String?
        /// Parts cut out of the middle, each as its start and end.
        var cuts: [[Double]]?
    }
    struct Sound: Codable, Equatable { var volume: Double, muted: Bool, span: [Double]?, fadeIn: Bool, fadeOut: Bool }
    struct Mark: Codable, Equatable {
        var id: UUID, tool: String, points: [[Double]]
        /// Red, green, blue and alpha in sRGB.
        var color: [Double]
        var level: Int, text: String, number: Int, fill: Int, look: Int
        /// A pasted picture, by its name inside the project.
        var image: String?
        var angle: Double, grow: Double, span: [Double]?
        /// From the layers list. Left out when they're off, so older projects read the same.
        var hidden: Bool?, locked: Bool?
        /// A picture from the logo library, with its name. Left out otherwise.
        var logo: String?
    }
    enum Problem: LocalizedError {
        case newer, damaged(String)
        var errorDescription: String? {
            switch self {
            case .newer: "This project was made with a newer version of koolShot. Update koolShot to open it."
            case .damaged(let what): "This project can't be opened: \(what)."
            }
        }
    }

    private static func pair(_ r: ClosedRange<Double>?) -> [Double]? { r.map { [$0.lowerBound, $0.upperBound] } }
    private static func range(_ p: [Double]?) -> ClosedRange<Double>? { p.flatMap { $0.count == 2 && $0[0] <= $0[1] ? $0[0]...$0[1] : nil } }

    /// The changes, as they are written down. Pasted pictures go in files of their own.
    static func file(_ state: EditorModel.State, scale: CGFloat, media: String, video: Bool, camera: String? = nil) -> File {
        var f = File(media: media, video: video, scale: scale,
             crop: [state.crop.minX, state.crop.minY, state.crop.width, state.crop.height], backdrop: state.backdrop, trim: pair(state.trim), size: state.size,
             sounds: state.sounds.map { Sound(volume: $0.volume, muted: $0.muted, span: pair($0.span), fadeIn: $0.fadeIn, fadeOut: $0.fadeOut) },
             marks: state.marks.map { m in
                 let c = m.color.usingColorSpace(.sRGB) ?? .black
                 var k = Mark(id: m.id, tool: m.tool.rawValue, points: m.points.map { [$0.x, $0.y] }, color: [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent],
                             level: m.level, text: m.text, number: m.number, fill: m.fill.rawValue, look: m.look.rawValue,
                             image: m.image == nil ? nil : "images/\(m.id.uuidString).png", angle: m.angle, grow: m.grow, span: pair(m.span), hidden: m.hidden ? true : nil, locked: m.locked ? true : nil)
                 if m.logo { k.logo = m.text; k.text = "" }
                 return k
             }, camera: camera)
        if !state.cuts.isEmpty { f.cuts = state.cuts.map { [$0.lowerBound, $0.upperBound] } }
        return f
    }

    /// Writes the changes into a project folder. The picture or recording is only put in when the project is new.
    static func write(_ state: EditorModel.State, scale: CGFloat, picture: CGImage?, recording: URL?, camera: URL? = nil, into folder: URL, fresh: Bool) async throws {
        let fm = FileManager.default, images = folder.appendingPathComponent("images")
        try fm.createDirectory(at: images, withIntermediateDirectories: true)
        let before = (try? read(folder))?.file
        var media = before?.media ?? "", mine = before?.camera
        if fresh {
            if let recording {
                // The ending of the name says which sounds are in it.
                let name = recording.deletingPathExtension().lastPathComponent
                media = "recording" + (["-both", "-microphone", "-computer"].first { name.hasSuffix($0) } ?? "") + "." + recording.pathExtension
                let to = folder.appendingPathComponent(media)
                // A big recording on another disk takes a while; on the same disk it takes no room and no time.
                try await Task.detached { try FileManager.default.copyItem(at: recording, to: to) }.value
                mine = nil
                if let camera {
                    let its = folder.appendingPathComponent("camera.mov")
                    try await Task.detached { try FileManager.default.copyItem(at: camera, to: its) }.value
                    mine = "camera.mov"
                }
            } else {
                media = "picture.png"
                guard let data = picture?.png(scale: scale) else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: folder.appendingPathComponent(media))
            }
        }
        let f = file(state, scale: scale, media: media, video: recording != nil, camera: mine)
        for m in state.marks {
            guard let image = m.image else { continue }
            let to = images.appendingPathComponent("\(m.id.uuidString).png")
            guard !fm.fileExists(atPath: to.path) else { continue } // a pasted picture never changes
            guard let data = image.png(scale: 1) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: to, options: .atomic)
        }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(f).write(to: folder.appendingPathComponent("project.json"), options: .atomic)
        // Only once the list no longer mentions them.
        let used = Set(f.marks.compactMap(\.image).map { ($0 as NSString).lastPathComponent })
        for name in (try? fm.contentsOfDirectory(atPath: images.path)) ?? [] where !used.contains(name) { try? fm.removeItem(at: images.appendingPathComponent(name)) }
    }

    /// Reads a project. The recording of a video project is opened by the caller.
    static func read(_ folder: URL) throws -> (file: File, state: EditorModel.State, picture: CGImage?, recording: URL?, camera: URL?) {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("project.json")) else { throw Problem.damaged("its list of changes is missing") }
        struct Version: Codable { var version: Int }
        guard let v = try? JSONDecoder().decode(Version.self, from: data) else { throw Problem.damaged("its list of changes can't be read") }
        guard v.version <= version else { throw Problem.newer }
        guard let f = try? JSONDecoder().decode(File.self, from: data), f.crop.count == 4, f.scale > 0 else { throw Problem.damaged("its list of changes can't be read") }
        // Names come from a file that could have been edited, so they must stay inside the project.
        func inside(_ name: String) throws -> URL {
            guard !name.isEmpty, !name.hasPrefix("/"), !name.components(separatedBy: "/").contains("..") else { throw Problem.damaged("it points outside itself") }
            return folder.appendingPathComponent(name)
        }
        func load(_ url: URL) -> CGImage? { CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }
        let media = try inside(f.media)
        guard FileManager.default.fileExists(atPath: media.path) else { throw Problem.damaged(f.video ? "its recording is missing" : "its picture is missing") }
        var picture: CGImage?
        if !f.video {
            picture = load(media)
            if picture == nil { throw Problem.damaged("its picture can't be read") }
        }
        var state = EditorModel.State(crop: CGRect(x: f.crop[0], y: f.crop[1], width: f.crop[2], height: f.crop[3]))
        state.backdrop = min(f.backdrop, Renderer.backdrops.count - 1); state.trim = range(f.trim); state.size = f.size
        state.cuts = (f.cuts ?? []).compactMap(range)
        state.sounds = f.sounds.map { SoundEdit(volume: min(max($0.volume, 0), SoundEdit.loudest), muted: $0.muted, span: range($0.span), fadeIn: $0.fadeIn, fadeOut: $0.fadeOut) }
        for m in f.marks {
            // Anything this version doesn't know is left out, and the rest still opens.
            guard let tool = Tool(rawValue: m.tool), tool != .select, tool != .crop, m.color.count == 4, !m.points.isEmpty, tool != .camera || m.points.count == 2, m.points.allSatisfy({ $0.count == 2 }) else { continue }
            var a = Annotation(tool: tool, points: m.points.map { CGPoint(x: $0[0], y: $0[1]) },
                               color: NSColor(srgbRed: m.color[0], green: m.color[1], blue: m.color[2], alpha: m.color[3]), level: min(max(m.level, 0), 2))
            a.id = m.id; a.text = m.text; a.number = m.number
            a.fill = Fill(rawValue: m.fill) ?? .outline; a.look = TextLook(rawValue: m.look) ?? .plain
            a.angle = m.angle; a.grow = m.grow > 0 ? m.grow : 1; a.span = range(m.span); a.hidden = m.hidden ?? false; a.locked = m.locked ?? false
            if tool == .image {
                guard let name = m.image, let image = load(try inside(name)) else { continue }
                a.image = image
                if let name = m.logo { a.logo = true; a.text = name }
            }
            state.marks.append(a)
        }
        return (f, state, picture, f.video ? media : nil, f.video ? try f.camera.map(inside) : nil)
    }
}
