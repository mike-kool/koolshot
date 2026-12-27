import AppKit

/// What the pointer is over; kept apart so moving the mouse doesn't redraw the picture.
@MainActor
final class Readout: ObservableObject {
    @Published var color: NSColor?
    @Published var zoom: CGFloat = 1
}

@MainActor
final class EditorModel: ObservableObject {
    struct State { var marks: [Annotation] = []; var crop: CGRect; var backdrop = -1; var trim: ClosedRange<Double>?; var cuts: [ClosedRange<Double>] = []; var size = OutputSize.full; var sounds: [SoundEdit] = [] }

    static let palette: [NSColor] = [
        NSColor(srgbRed: 0.93, green: 0.20, blue: 0.18, alpha: 1), NSColor(srgbRed: 1.00, green: 0.58, blue: 0.00, alpha: 1),
        NSColor(srgbRed: 1.00, green: 0.84, blue: 0.04, alpha: 1), NSColor(srgbRed: 0.18, green: 0.72, blue: 0.33, alpha: 1),
        NSColor(srgbRed: 0.04, green: 0.48, blue: 1.00, alpha: 1), NSColor(srgbRed: 0.60, green: 0.30, blue: 0.88, alpha: 1),
        .black, .white, pearl]
    /// A warm off-white, the splat's own color to begin with.
    static let pearl = NSColor(srgbRed: 0.96, green: 0.94, blue: 0.89, alpha: 1)

    let renderer: Renderer
    let readout = Readout()
    var scale: CGFloat { renderer.scale }
    @Published var tool: Tool = .arrow { didSet {
        guard tool != oldValue else { return }
        if tool != .select { selected = nil } // so the mark just drawn can be adjusted
        colorIndex = Self.savedColor(for: tool)
    } }
    @Published private(set) var colorIndex: Int
    @Published private(set) var level: Int
    @Published private(set) var fill: Fill
    @Published var status = ""
    @Published private(set) var state: State
    @Published var selection: Set<UUID> = []
    /// The selected mark, when there's exactly one.
    var selected: UUID? {
        get { selection.count == 1 ? selection.first : nil }
        set { selection = newValue.map { [$0] } ?? [] }
    }
    @Published private(set) var look: TextLook
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    private(set) var dirty = false
    /// Goes up with every change, to tell whether anything changed during a long save.
    private(set) var revision = 0
    /// Set when marking up a video.
    var clip: Clip? { didSet { state.sounds = clip?.sounds.map { _ in SoundEdit() } ?? [] } }
    /// Whether anything will be heard in the saved video.
    var hasSound: Bool { state.sounds.contains { $0.heard(in: kept) != nil } }
    func setSound(_ i: Int, _ change: (inout SoundEdit) -> Void) { change(&state.sounds[i]) }
    var visibleMarks: [Annotation] { let t = clip?.time ?? live?.clock(); return state.marks.filter { $0.shows(at: t) } }
    /// Set while drawing over a recording as it's made: the time now, and how long a finished mark stays.
    var live: (clock: () -> Double, stay: Double)?
    /// A mark still being drawn has no end yet.
    static let open = 1e12
    /// Gives finished marks their end, counted from when the mouse was let go. True if any were waiting.
    @discardableResult func closeLive() -> Bool {
        guard let live else { return false }
        let now = live.clock()
        var any = false
        for i in state.marks.indices {
            if let s = state.marks[i].span, s.upperBound >= Self.open { state.marks[i].span = s.lowerBound...(max(now, s.lowerBound) + live.stay); any = true }
        }
        return any
    }
    /// Marks drawn while recording arrive with the recording. They aren't a change to undo.
    func addRecorded(_ marks: [Annotation]) {
        guard let clip, !marks.isEmpty else { return }
        let fitted = marks.compactMap { m -> Annotation? in
            guard let s = m.span, s.upperBound > 0, s.lowerBound < clip.duration else { return nil }
            var m = m
            m.span = max(0, s.lowerBound)...max(min(s.upperBound, clip.duration), max(0, s.lowerBound))
            return m
        }
        state.marks.insert(contentsOf: fitted, at: state.marks.firstIndex { $0.tool == .camera } ?? state.marks.count)
    }

    /// The eraser beside a recording: what's on screen goes now, and stays in the recording up to this moment.
    func clearLive() {
        guard let live else { return }
        let now = live.clock()
        let on = state.marks.indices.filter { state.marks[$0].shows(at: now) && state.marks[$0].span != nil }
        guard !on.isEmpty else { return }
        checkpoint()
        for i in on { let s = state.marks[i].span!; state.marks[i].span = s.lowerBound...max(s.lowerBound, now - 0.01) } // just before now, so it's gone at once
        selection = []
    }

    /// Blurs each box, as one step that Undo takes back. The boxes are in the picture's own pixels.
    func blur(_ boxes: [CGRect]) {
        guard !boxes.isEmpty else { return }
        checkpoint()
        for b in boxes { state.marks.append(Annotation(tool: .blur, points: [b.origin, CGPoint(x: b.maxX, y: b.maxY)], color: Self.palette[colorIndex], level: level)) }
        selection = []
    }

    // MARK: Layers

    /// Whether the layers list is open beside the picture. Remembered.
    @Published var showsLayers = Prefs.defaults.bool(forKey: "showLayers") { didSet { Prefs.defaults.set(showsLayers, forKey: "showLayers") } }

    /// The marks as the layers list shows them: the one in front first.
    var layers: [Annotation] { state.marks.reversed() }
    func setHidden(_ id: UUID, _ on: Bool) {
        guard let i = state.marks.firstIndex(where: { $0.id == id }), state.marks[i].hidden != on else { return }
        checkpoint(); state.marks[i].hidden = on
        if on { selection.remove(id) }
    }
    func setLocked(_ id: UUID, _ on: Bool) {
        guard let i = state.marks.firstIndex(where: { $0.id == id }), state.marks[i].locked != on else { return }
        checkpoint(); state.marks[i].locked = on
        if on { selection.remove(id) }
    }
    /// Moves rows of the layers list, where the first row is in front.
    func moveLayers(_ from: IndexSet, to: Int) {
        var list = layers
        let moving = from.sorted().map { list[$0] }, before = from.filter { $0 < to }.count
        for i in from.sorted().reversed() { list.remove(at: i) }
        list.insert(contentsOf: moving, at: min(max(to - before, 0), list.count))
        guard list.map(\.id) != layers.map(\.id) else { return }
        checkpoint(); state.marks = list.reversed()
    }
    /// Picks a mark from the list, moving to a moment it shows if it's out of view.
    func pickLayer(_ id: UUID, adding: Bool = false) {
        guard let m = state.marks.first(where: { $0.id == id }), !m.hidden, !m.locked else { return }
        if let clip, let s = m.span, !s.contains(clip.time) { clip.seek(s.lowerBound) }
        tool = .select
        if adding { selection.formSymmetricDifference([id]) } else { selected = id }
    }
    /// The part of the video left after trimming.
    var kept: ClosedRange<Double> { state.trim ?? 0...(clip?.duration ?? 0) }
    func setTrim(_ r: ClosedRange<Double>) { state.trim = r }
    /// The parts cut out of the middle, tidied.
    var cuts: [ClosedRange<Double>] { Cuts.tidy(state.cuts, in: kept) }
    /// How long the saved video will be.
    var savedLength: Double { Cuts.length(kept, state.cuts) }
    /// Cuts a part out around the playhead. Returns false when there's no room.
    @discardableResult func cutHere() -> Bool {
        guard let clip, let c = Cuts.new(at: clip.time, in: kept, with: state.cuts) else { return false }
        checkpoint()
        state.cuts = Cuts.tidy(state.cuts + [c], in: kept)
        return true
    }
    func setCut(_ i: Int, _ r: ClosedRange<Double>) { var c = cuts; guard c.indices.contains(i) else { return }; c[i] = r; state.cuts = c }
    func removeCut(_ i: Int) { var c = cuts; guard c.indices.contains(i) else { return }; checkpoint(); c.remove(at: i); state.cuts = c }
    /// Marks that have gone from view are let go, so nothing unseen gets changed.
    func timeChanged() {
        let seen = selection.intersection(visibleMarks.map(\.id))
        if seen != selection { selection = seen }
    }
    /// New marks show for three seconds from the playhead. Blur starts out covering the whole video.
    private func timed(_ m: Annotation) -> Annotation {
        if let live, m.span == nil { var m = m; m.span = live.clock()...Self.open; return m }
        guard let clip, m.span == nil, m.tool != .blur, m.tool != .camera else { return m }
        var m = m
        let end = clip.time <= kept.upperBound ? kept.upperBound : clip.duration, a = max(0, min(clip.time, end - 0.5))
        m.span = a...min(a + 3, end)
        return m
    }
    private var dirtyBefore = false
    private var past: [State] = [], future: [State] = []
    var onCopy: () -> Void = {}, onSave: () -> Void = {}, onReadText: () -> Void = {}, onSaveProject: () -> Void = {}
    var onShare: () -> Void = {}, onCancel: () -> Void = {}, onRedact: () -> Void = {}, onNarrate: () -> Void = {}
    var onPin: () -> Void = {}, onAddCapture: () -> Void = {}, onPasteImage: () -> Void = {}, onZoom: (CGFloat?) -> Void = { _ in }

    init(image: CGImage, scale: CGFloat) {
        renderer = Renderer(image: image, scale: scale)
        state = State(crop: renderer.full)
        let d = UserDefaults.standard
        colorIndex = Self.savedColor(for: .arrow)
        fill = Fill(rawValue: d.integer(forKey: "fill")) ?? .outline
        look = TextLook(rawValue: d.integer(forKey: "textLook")) ?? .plain
        level = min(max(d.object(forKey: "level") as? Int ?? 1, 0), 2)
    }

    private static func colorKey(_ t: Tool) -> String { t == .highlighter ? "highlightColor" : t == .splat ? "splatColor" : "color" }
    /// The highlighter and the splat each remember their own color: yellow and pearl white to begin with.
    private static func savedColor(for t: Tool) -> Int {
        let i = UserDefaults.standard.object(forKey: colorKey(t)) as? Int ?? (t == .highlighter ? 2 : t == .splat ? palette.count - 1 : 0)
        return min(max(i, 0), palette.count - 1)
    }
    /// Everything that will be exported, backdrop included.
    var outer: CGRect { renderer.outer(state.crop, state.backdrop) }
    var color: NSColor { Self.palette[colorIndex] }
    var selectedMark: Annotation? { state.marks.first { $0.id == selected } }
    var selectedMarks: [Annotation] { state.marks.filter { selection.contains($0.id) } }
    var nextNumber: Int { (state.marks.filter { $0.tool == .counter }.map(\.number).max() ?? 0) + 1 }

    /// Call once before a change; the change is then one undo step.
    func checkpoint() {
        dirtyBefore = dirty
        past.append(state)
        if past.count > 200 { past.removeFirst() }
        future = []
        changed()
    }
    /// Drops the last checkpoint and its change, for a drag that came to nothing.
    func rollback() {
        guard let s = past.popLast() else { return }
        let was = dirtyBefore
        state = s
        changed()
        dirty = was
    }
    private func changed() { canUndo = !past.isEmpty; canRedo = !future.isEmpty; dirty = true; status = ""; revision += 1 }

    func undo() {
        guard let s = past.popLast() else { return }
        let old = state.size
        future.append(state); state = s; selected = nil; changed(); sizeCameBack(from: old)
    }
    func redo() {
        guard let s = future.popLast() else { return }
        let old = state.size
        past.append(state); state = s; selected = nil; changed(); sizeCameBack(from: old)
    }

    func update(_ m: Annotation) {
        if let i = state.marks.firstIndex(where: { $0.id == m.id }) { state.marks[i] = m } else { state.marks.append(timed(m)) }
    }
    func deleteSelected() {
        guard !selectedMarks.isEmpty else { return }
        checkpoint()
        state.marks.removeAll { selection.contains($0.id) }
        selected = nil
    }

    // MARK: Copies of marks

    /// Tests use their own, so they never touch what the user has copied.
    static var pasteboard = NSPasteboard.general
    private static var copied: (marks: [Annotation], scale: CGFloat, change: Int)?

    /// Call after writing to the clipboard. Pasting here then gives the marks; other apps get the picture.
    func rememberMarks() {
        let marks = selectedMarks.filter { $0.tool != .camera } // there's only one camera
        Self.copied = marks.isEmpty ? nil : (marks, scale, Self.pasteboard.changeCount)
    }
    /// False when something else has been copied since.
    func pasteMarks() -> Bool {
        guard let c = Self.copied, c.change == Self.pasteboard.changeCount else { return false }
        let k = scale / c.scale
        let marks = c.marks.map { m in var m = m; m.points = m.points.map { CGPoint(x: $0.x * k, y: $0.y * k) }; return m }
        Self.copied = (insertCopies(marks), scale, c.change) // so the next paste lands a step further on
        return true
    }
    func duplicateSelected() {
        let marks = selectedMarks.filter { $0.tool != .camera }
        if !marks.isEmpty { insertCopies(marks) }
    }
    @discardableResult private func insertCopies(_ marks: [Annotation]) -> [Annotation] {
        var d = CGPoint(x: 14 * scale, y: 14 * scale)
        let area = marks.flatMap { $0.handles(scale) }.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        // Copies that would land off the picture go to its middle.
        if !state.crop.insetBy(dx: 10 * scale, dy: 10 * scale).intersects(area.offsetBy(dx: d.x, dy: d.y).insetBy(dx: -1, dy: -1)) {
            d = CGPoint(x: state.crop.midX - area.midX, y: state.crop.midY - area.midY)
        }
        var number = nextNumber
        let copies = marks.map { m in
            var m = m
            m.id = UUID(); m.hidden = false; m.locked = false
            m.move(by: d)
            if !m.shows(at: clip?.time) { m.span = nil; m = timed(m) }
            if m.tool == .counter { m.number = number; number += 1 }
            return m
        }
        checkpoint()
        state.marks += copies
        tool = .select
        selection = Set(copies.map(\.id))
        return copies
    }
    func setCrop(_ r: CGRect) { checkpoint(); state.crop = r }

    func pick(color i: Int) {
        colorIndex = i
        UserDefaults.standard.set(i, forKey: Self.colorKey(selectedMark?.tool ?? tool))
        restyle { $0.color = color }
    }
    func pick(level l: Int) {
        level = l
        UserDefaults.standard.set(l, forKey: "level")
        restyle { $0.level = l }
    }
    func pick(fill f: Fill) {
        fill = f
        UserDefaults.standard.set(f.rawValue, forKey: "fill")
        restyle([.rect, .oval]) { $0.fill = f }
    }
    func pick(look l: TextLook) {
        look = l
        UserDefaults.standard.set(l.rawValue, forKey: "textLook")
        restyle([.text]) { $0.look = l }
    }
    func pick(backdrop b: Int) { guard b != state.backdrop else { return }; checkpoint(); state.backdrop = b }

    func pick(size s: OutputSize) { guard s != state.size else { return }; checkpoint(); state.size = s; SavedSizes.shared.current = s }
    /// For a new capture: the size in use, without it counting as a change.
    func startAtCurrentSize() { state.size = SavedSizes.shared.current }
    private func sizeCameBack(from old: OutputSize) { if state.size != old { SavedSizes.shared.current = state.size } }

    /// What a click lands on, in the order things are drawn.
    func topmost(at p: CGPoint) -> Annotation? {
        func layer(_ m: Annotation) -> Int { m.logo ? 3 : m.tool == .image ? 0 : m.tool == .blur ? 1 : m.tool == .spotlight ? 2 : m.tool == .camera ? 4 : 3 }
        return (0...4).reversed().lazy.compactMap { l in self.visibleMarks.last { layer($0) == l && !$0.locked && $0.hit(p, scale: self.scale) } }.first
    }

    /// Adds a picture: in the middle, or below everything with the page grown to fit.
    func add(_ image: CGImage, scale s: CGFloat, below: Bool) {
        var size = CGSize(width: CGFloat(image.width) * scale / s, height: CGFloat(image.height) * scale / s)
        let page = state.crop
        if !below {
            let fit = min(1, page.width * 0.8 / size.width, page.height * 0.8 / size.height)
            size = CGSize(width: size.width * fit, height: size.height * fit)
        }
        let at = below ? CGPoint(x: page.minX, y: page.maxY) : CGPoint(x: page.midX - size.width / 2, y: page.midY - size.height / 2)
        let r = CGRect(origin: at, size: size).integral
        var m = Annotation(tool: .image, points: [r.origin, CGPoint(x: r.maxX, y: r.maxY)], color: color, level: level)
        m.image = image
        checkpoint()
        if below { state.crop = page.union(r) }
        state.marks.append(timed(m))
        tool = .select
        selected = m.id
    }
    /// Adds a mark that shows for the whole of a recording, not just a few seconds.
    func addWhole(_ m: Annotation) { state.marks.append(m) }
    private func restyle(_ tools: [Tool]? = nil, _ change: (inout Annotation) -> Void) {
        let marks = selectedMarks.filter { m in tools?.contains(m.tool) ?? ![.blur, .spotlight, .image, .camera].contains(m.tool) }
        guard !marks.isEmpty else { return }
        checkpoint()
        for var m in marks { change(&m); update(m) }
    }

    // MARK: The camera picture

    var cameraMark: Annotation? { state.marks.first { $0.tool == .camera } }
    /// Where the camera goes for a box given as parts of the picture, or in the corner chosen in Settings.
    private func cameraBox(_ unit: CGRect?, _ shape: CameraShape) -> CGRect {
        let page = renderer.full
        guard let u = unit else { return CameraPrefs.box(in: page.size, shape: shape).offsetBy(dx: page.minX, dy: page.minY) }
        return CGRect(x: page.minX + u.minX * page.width, y: page.minY + u.minY * page.height, width: u.width * page.width, height: u.height * page.height)
    }
    /// For a fresh recording: the camera where it was on screen. It isn't a change to undo.
    func startCamera(at unit: CGRect?) {
        guard clip?.camera != nil, cameraMark == nil else { return }
        let r = cameraBox(unit, CameraPrefs.shape)
        var m = Annotation(tool: .camera, points: [r.origin, CGPoint(x: r.maxX, y: r.maxY)], color: .white, level: 1)
        m.cameraShape = CameraPrefs.shape
        state.marks.append(m)
    }
    /// Takes the camera out of the video, or puts it back.
    func toggleCamera() {
        guard clip?.camera != nil else { return }
        checkpoint()
        if let m = cameraMark { state.marks.removeAll { $0.id == m.id }; selection.remove(m.id); return }
        let r = cameraBox(nil, CameraPrefs.shape)
        var m = Annotation(tool: .camera, points: [r.origin, CGPoint(x: r.maxX, y: r.maxY)], color: .white, level: 1)
        m.cameraShape = CameraPrefs.shape
        state.marks.append(m)
        tool = .select; selected = m.id
    }
    /// Keeps its middle and height; a circle is as wide as it is tall.
    func pick(camera shape: CameraShape) {
        guard var m = cameraMark, m.cameraShape != shape else { return }
        checkpoint()
        let b = rectBetween(m.points[0], m.points[1]), w = b.height * shape.aspect
        m.points = [CGPoint(x: b.midX - w / 2, y: b.minY), CGPoint(x: b.midX + w / 2, y: b.maxY)]
        m.cameraShape = shape
        update(m)
    }

    /// A fresh capture isn't in a file yet, so closing it should ask.
    func markUnsaved() { dirty = true }
    /// Puts back what a project held. Nothing counts as changed, and there is nothing to undo.
    func restore(_ s: State) {
        var s = s
        // A project's sounds only fit the recording they were made for.
        if s.sounds.count != state.sounds.count { s.sounds = state.sounds }
        if clip?.camera == nil { s.marks.removeAll { $0.tool == .camera } }
        if let d = clip?.duration { s.trim = s.trim.flatMap { $0.lowerBound < d ? $0.clamped(to: 0...d) : nil }; s.cuts = Cuts.tidy(s.cuts, in: s.trim ?? 0...d) } else { s.cuts = [] }
        state = s; past = []; future = []; selection = []
        changed(); dirty = false
    }
    func exported(_ message: String) { dirty = false; status = message }
    /// Everything drawn, before it's made the chosen size.
    var fullPicture: CGImage? { renderer.export(visibleMarks, crop: state.crop, backdrop: state.backdrop) }
    var picture: CGImage? { fullPicture.flatMap { $0.resized(to: state.size.pixels(for: CGSize(width: $0.width, height: $0.height))) } }
    var png: Data? { picture?.png(scale: scale) }
}
