import AppKit
import ScreenCaptureKit
import Vision

/// What the control channel needs from the app. The checks stand in for it with made-up screens.
@MainActor
protocol ControlHost: AnyObject {
    var controlEditors: [EditorWindowController] { get }
    func controlShot(display: CGDirectDisplayID?, area: CGRect?, window: CGWindowID?) async throws -> EditorWindowController
    var controlPhase: Recorder.Phase { get }
    func controlRecord(_ area: CGRect, on screen: NSScreen) throws
    func controlStop() async throws -> EditorWindowController
}

/// The things an AI tool can ask koolShot to do. Each one does what the person could do by hand, and nothing more.
@MainActor
final class ControlTools {
    struct Problem: Error { let text: String; init(_ t: String) { text = t } }
    weak var host: ControlHost?
    /// Where saving goes instead of the person's folder, in the checks.
    var folder: URL?

    static let guide = """
    koolShot takes screenshots and screen recordings on this Mac, marks them up and saves them. \
    Screen positions are in points from the top left of a screen (see list_screens). \
    Positions in a capture are in pixels of the full-size picture, from its top left, with y going down. \
    A usual run: screenshot (or record_start, then record_stop) gives a capture id and a preview; find_text gives exact boxes for words in it; \
    add_mark draws arrows, boxes, numbered steps, text, highlights and blurs; view shows the result; save writes it to the person's koolShot folder and returns the path. \
    Blur anything private before saving. Close captures you are finished with.
    """

    // MARK: The list

    private static func tool(_ name: String, _ about: String, _ props: [String: Any] = [:], required: [String] = [], reads: Bool = false) -> [String: Any] {
        ["name": name, "description": about, "inputSchema": ["type": "object", "properties": props, "required": required] as [String: Any],
         "annotations": ["readOnlyHint": reads, "openWorldHint": false] as [String: Any]]
    }
    private static let num: [String: Any] = ["type": "number"]
    private static func text(_ about: String) -> [String: Any] { ["type": "string", "description": about] }
    private static func number(_ about: String) -> [String: Any] { ["type": "number", "description": about] }
    private static let capture = text("The capture's id, such as c1.")
    private static let area: [String: Any] = ["type": "object", "description": "A rectangle on the screen, in points from the screen's top left.",
                                              "properties": ["x": num, "y": num, "width": num, "height": num], "required": ["x", "y", "width", "height"]]
    static let list: [[String: Any]] = [
        tool("status", "Whether koolShot may record the screen, whether a recording is under way, where files are saved, and the captures that are open.", reads: true),
        tool("list_screens", "The Mac's screens, with their size in points and their number for the other tools.", reads: true),
        tool("list_windows", "The windows on screen: id, app, title, and where each is on its screen in points.", reads: true),
        tool("screenshot", "Takes a screenshot and opens it in koolShot. With window, that window alone (whole, even if something covers it). With area, that part of a screen. With neither, the whole screen. koolShot's own windows are left out. Returns the new capture's id and a preview.",
             ["screen": number("Which screen, from list_screens. Leave out for the main screen."), "area": area, "window": number("A window id from list_windows.")]),
        tool("record_start", "Starts recording a screen, or part of one, as video. It runs until record_stop. The microphone, camera and computer sound follow the person's koolShot settings.",
             ["screen": number("Which screen, from list_screens. Leave out for the main screen."), "area": area]),
        tool("record_stop", "Stops the recording and opens it in koolShot. Returns the new capture's id."),
        tool("list_captures", "The screenshots and recordings open in koolShot, with their size, their marks and whether they have unsaved changes.", reads: true),
        tool("view", "Shows a capture as it looks now, marks included. The answer says how to turn a spot in the preview into picture pixels.",
             ["capture": capture, "max_side": number("The preview's longest side in pixels, 300 to 3000. 1400 if left out."), "time": number("For a recording: which moment to show, in seconds.")], required: ["capture"], reads: true),
        tool("find_text", "Reads the text in a capture and says where each line is, in picture pixels, so marks can point exactly at it. For a recording it reads the moment being shown.",
             ["capture": capture, "text": text("Only lines containing this. Leave out for every line.")], required: ["capture"], reads: true),
        tool("add_mark", "Draws one mark on a capture. arrow, line and ruler go from (x1,y1) to (x2,y2); an arrow points at (x2,y2). rect, oval, blur, spotlight and magnifier cover the box between (x1,y1) and (x2,y2); blur hides what's under it, spotlight dims everything else. text puts its top left at (x1,y1). counter is a numbered step centered on (x1,y1). highlighter and pen follow points, or the line from (x1,y1) to (x2,y2). Returns the mark's id.",
             ["capture": capture, "tool": ["type": "string", "enum": ["arrow", "line", "rect", "oval", "highlighter", "pen", "text", "counter", "blur", "spotlight", "magnifier", "ruler"]],
              "x1": num, "y1": num, "x2": num, "y2": num,
              "points": ["type": "array", "description": "For highlighter and pen: the path, as [x, y] pairs.", "items": ["type": "array", "items": num]] as [String: Any],
              "text": text("The words, for the text tool."), "number": number("For counter: the number to show. Leave out for the next one."),
              "color": text("red, orange, yellow, green, blue, purple, black, white, or a hex color such as #ff5a3c. Red if left out; yellow for the highlighter."),
              "size": ["type": "string", "enum": ["small", "medium", "large"]],
              "style": text("For rect and oval: outline, rounded, tint or solid. For text: plain, outline or label."),
              "from": number("For a recording: when the mark appears, in seconds. Leave out both to show it the whole time."), "to": number("For a recording: when the mark goes away, in seconds.")],
             required: ["capture", "tool", "x1", "y1"]),
        tool("remove_mark", "Takes a mark off a capture.", ["capture": capture, "mark": text("The mark's id, or all for every mark.")], required: ["capture", "mark"]),
        tool("crop", "Crops a capture to a box, in picture pixels. Marks stay where they are.", ["capture": capture, "x": num, "y": num, "width": num, "height": num], required: ["capture", "x", "y", "width", "height"]),
        tool("trim", "For a recording: keeps only the part between two moments, in seconds.", ["capture": capture, "from": num, "to": num], required: ["capture", "from", "to"]),
        tool("undo", "Undoes the last change to a capture.", ["capture": capture], required: ["capture"]),
        tool("save", "Saves a capture, marks included, into the person's koolShot folder, and returns the file's path. A screenshot saves as png or jpg; a recording as mp4, mov or gif, which can take a while.",
             ["capture": capture, "format": text("png or jpg for a screenshot; mp4, mov or gif for a recording. The person's usual format if left out."), "name": text("The file's name, without the ending. A dated name if left out.")], required: ["capture"]),
        tool("copy", "Copies a screenshot, marks included, to the clipboard. For a recording, the moment being shown.", ["capture": capture], required: ["capture"]),
        tool("close", "Closes a capture. One with unsaved changes closes only with discard set to true, and those changes are then lost.", ["capture": capture, "discard": ["type": "boolean"]], required: ["capture"]),
    ]

    // MARK: Reading what was sent

    private func num(_ a: [String: Any], _ k: String) -> Double? { (a[k] as? NSNumber)?.doubleValue ?? (a[k] as? String).flatMap(Double.init) }
    private func need(_ a: [String: Any], _ k: String) throws -> Double {
        guard let v = num(a, k), v.isFinite else { throw Problem("\(k) is missing, or isn't a number.") }
        return v
    }
    private func editor(_ a: [String: Any]) throws -> EditorWindowController {
        guard let id = a["capture"] as? String else { throw Problem("Which capture? Give its id, such as c1. list_captures shows them.") }
        guard let e = host?.controlEditors.first(where: { $0.handle == id }) else { throw Problem("There's no capture \(id) open. list_captures shows the ones that are.") }
        return e
    }
    private func screen(_ a: [String: Any]) throws -> NSScreen {
        let all = NSScreen.screens
        guard let i = num(a, "screen").map({ Int($0) }) else {
            guard let s = all.first(where: { $0.displayID == CGMainDisplayID() }) ?? all.first else { throw Problem("No screen was found.") }
            return s
        }
        guard all.indices.contains(i) else { throw Problem("There's no screen \(i). list_screens shows the ones there are.") }
        return all[i]
    }
    private func rect(_ a: [String: Any], in s: NSScreen) throws -> CGRect? {
        guard let o = a["area"] as? [String: Any] else { return nil }
        let r = CGRect(x: try need(o, "x"), y: try need(o, "y"), width: try need(o, "width"), height: try need(o, "height")).intersection(CGRect(origin: .zero, size: s.frame.size))
        guard r.width >= 8, r.height >= 8 else { throw Problem("That area is off the screen or too small. The screen is \(Int(s.frame.width)) by \(Int(s.frame.height)) points.") }
        return r
    }
    static func color(_ s: String?, for tool: Tool) throws -> NSColor {
        let names = ["red", "orange", "yellow", "green", "blue", "purple", "black", "white", "pearl"]
        guard let s = s?.lowercased().trimmingCharacters(in: .whitespaces), !s.isEmpty else { return EditorModel.palette[tool == .highlighter ? 2 : 0] }
        if let i = names.firstIndex(of: s) { return EditorModel.palette[i] }
        let hex = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { throw Problem("\(s) isn't a color koolShot knows. Use \(names.dropLast().joined(separator: ", ")) or a hex color such as #ff5a3c.") }
        return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    // MARK: Saying what happened

    private func text(_ s: String) -> [String: Any] { ["type": "text", "text": s] }
    private func json(_ o: Any) -> [String: Any] {
        text((try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}")
    }
    private func round1(_ v: CGFloat) -> Double { (Double(v) * 10).rounded() / 10 }
    private func about(_ e: EditorWindowController) -> [String: Any] {
        let m = e.model, img = m.renderer.image
        var o: [String: Any] = ["capture": e.handle, "kind": m.clip == nil ? "screenshot" : "recording", "width": img.width, "height": img.height,
                                "pixels_per_point": round1(m.scale), "unsaved_changes": m.dirty,
                                "marks": m.state.marks.filter { $0.tool != .camera }.map { k -> [String: Any] in
                                    var d: [String: Any] = ["mark": k.id.uuidString, "tool": k.tool.rawValue, "points": k.points.prefix(8).map { [round1($0.x), round1($0.y)] }]
                                    if !k.text.isEmpty { d["text"] = k.text }
                                    if k.tool == .counter { d["number"] = k.number }
                                    if let s = k.span { d["from"] = round1(s.lowerBound); d["to"] = round1(s.upperBound) }
                                    return d
                                }]
        let c = m.state.crop
        if c != CGRect(x: 0, y: 0, width: img.width, height: img.height) { o["crop"] = ["x": round1(c.minX), "y": round1(c.minY), "width": round1(c.width), "height": round1(c.height)] }
        if let clip = m.clip { o["seconds"] = round1(clip.duration); o["kept_seconds"] = [round1(m.kept.lowerBound), round1(m.kept.upperBound)]; o["showing_second"] = round1(clip.time) }
        return o
    }
    /// The capture as it looks now, small enough to send, and how to get from it back to picture pixels.
    private func preview(_ e: EditorWindowController, side: Double = 1400) throws -> [[String: Any]] {
        e.canvas.commitText()
        guard let full = e.model.fullPicture else { throw Problem("The picture couldn't be drawn.") }
        let k = min(1, CGFloat(min(max(side, 300), 3000)) / CGFloat(max(full.width, full.height)))
        guard let small = full.resized(to: CGSize(width: max(1, (CGFloat(full.width) * k).rounded()), height: max(1, (CGFloat(full.height) * k).rounded()))), let data = small.jpeg(scale: 1) else {
            throw Problem("The picture couldn't be drawn.")
        }
        let o = e.model.outer.origin, f = Double(full.width) / Double(small.width)
        let how = f == 1 && o == .zero ? "This preview is full size: a spot in it is the same spot in picture pixels."
            : "This preview is \(small.width) by \(small.height). To turn a spot in it into picture pixels, multiply x and y by \(String(format: "%.4g", f))" + (o == .zero ? "." : ", then add \(Int(o.x)) to x and \(Int(o.y)) to y.")
        return [text(how), ["type": "image", "data": data.base64EncodedString(), "mimeType": "image/jpeg"]]
    }

    // MARK: The tools

    func call(_ name: String, _ a: [String: Any]) async throws -> [[String: Any]] {
        guard let host else { throw Problem("koolShot isn't ready yet.") }
        switch name {
        case "status":
            return [json(["version": Updates.current, "may_record_the_screen": CGPreflightScreenCaptureAccess(), "recording": host.controlPhase == .recording || host.controlPhase == .starting,
                          "screenshots_folder": Prefs.folder(video: false).url.path, "recordings_folder": Prefs.folder(video: true).url.path,
                          "captures": host.controlEditors.map(about)] as [String: Any])]
        case "list_screens":
            return [json(NSScreen.screens.enumerated().map { i, s in
                ["screen": i, "width": Int(s.frame.width), "height": Int(s.frame.height), "pixels_per_point": round1(s.backingScaleFactor), "main": s.displayID == CGMainDisplayID(), "name": s.localizedName] as [String: Any]
            })]
        case "list_windows":
            try allowed()
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let mine = Bundle.main.bundleIdentifier
            let rows: [[String: Any]] = content.windows.compactMap { w in
                guard w.windowLayer == 0, w.isOnScreen, w.frame.width > 40, w.frame.height > 40, let app = w.owningApplication, app.bundleIdentifier != mine else { return nil }
                let mid = CGPoint(x: w.frame.midX, y: w.frame.midY)
                let i = NSScreen.screens.firstIndex { CGDisplayBounds($0.displayID).contains(mid) } ?? 0
                let o = NSScreen.screens.indices.contains(i) ? CGDisplayBounds(NSScreen.screens[i].displayID).origin : .zero
                return ["window": Int(w.windowID), "app": app.applicationName, "title": w.title ?? "", "screen": i,
                        "x": Int(w.frame.minX - o.x), "y": Int(w.frame.minY - o.y), "width": Int(w.frame.width), "height": Int(w.frame.height)]
            }
            return [json(rows)]
        case "screenshot":
            let s = try screen(a), r = try rect(a, in: s)
            let e = try await host.controlShot(display: s.displayID, area: r, window: num(a, "window").map { CGWindowID($0) })
            return [json(about(e))] + (try preview(e))
        case "record_start":
            try allowed()
            guard host.controlPhase == .idle else { throw Problem("A recording is already under way. Stop it with record_stop first.") }
            let s = try screen(a)
            try host.controlRecord(try rect(a, in: s) ?? CGRect(origin: .zero, size: s.frame.size), on: s)
            // It takes a moment to begin; say so only once it has.
            var waited = 0
            while host.controlPhase != .recording, host.controlPhase != .idle, waited < 50 { try await Task.sleep(nanoseconds: 100_000_000); waited += 1 }
            guard host.controlPhase == .recording else { throw Problem("The recording didn't start. Open koolShot to see why.") }
            return [text("Recording. Call record_stop when you're done.")]
        case "record_stop":
            guard host.controlPhase != .idle else { throw Problem("Nothing is being recorded.") }
            let e = try await host.controlStop()
            return [json(about(e))] + (try preview(e))
        case "list_captures": return [json(host.controlEditors.map(about))]
        case "view":
            let e = try editor(a)
            if let t = num(a, "time") {
                guard let clip = e.model.clip else { throw Problem("time is for recordings; this is a screenshot.") }
                clip.seek(t)
                try await Task.sleep(nanoseconds: 600_000_000)
            }
            return try preview(e, side: num(a, "max_side") ?? 1400)
        case "find_text":
            let e = try editor(a), image = e.model.renderer.image, want = (a["text"] as? String ?? "").lowercased()
            let found = try await Task.detached { try Self.lines(in: image) }.value
            let rows = found.filter { want.isEmpty || $0.text.lowercased().contains(want) }.map { l -> [String: Any] in
                ["text": l.text, "x": Int(l.box.minX), "y": Int(l.box.minY), "width": Int(l.box.width), "height": Int(l.box.height)]
            }
            var out: [String: Any] = ["found": rows]
            if rows.isEmpty { out["note"] = want.isEmpty ? "No text could be read in this capture." : "No line contains that. Leave text out to see every line." }
            return [json(out)]
        case "add_mark":
            let e = try editor(a), m = e.model
            guard let t = (a["tool"] as? String).flatMap(Tool.init(rawValue:)), [.arrow, .line, .rect, .oval, .highlighter, .pen, .text, .counter, .blur, .spotlight, .magnifier, .ruler].contains(t) else {
                throw Problem("tool must be one of arrow, line, rect, oval, highlighter, pen, text, counter, blur, spotlight, magnifier, ruler.")
            }
            let p1 = CGPoint(x: try need(a, "x1"), y: try need(a, "y1"))
            var pts: [CGPoint]
            switch t {
            case .text, .counter: pts = [p1]
            case .highlighter, .pen:
                if let list = a["points"] as? [[Any]], list.count >= 2 {
                    pts = try list.map { p in
                        guard p.count == 2, let x = (p[0] as? NSNumber)?.doubleValue, let y = (p[1] as? NSNumber)?.doubleValue else { throw Problem("points must be [x, y] pairs.") }
                        return CGPoint(x: x, y: y)
                    }
                } else { pts = [p1, CGPoint(x: try need(a, "x2"), y: try need(a, "y2"))] }
            default: pts = [p1, CGPoint(x: try need(a, "x2"), y: try need(a, "y2"))]
            }
            let img = m.renderer.image, page = CGRect(x: 0, y: 0, width: img.width, height: img.height).insetBy(dx: -200, dy: -200)
            guard pts.allSatisfy({ page.contains($0) }) else { throw Problem("That's outside the picture, which is \(img.width) by \(img.height) pixels.") }
            let sizes = ["small": 0, "medium": 1, "large": 2]
            var k = Annotation(tool: t, points: pts, color: try Self.color(a["color"] as? String, for: t), level: sizes[a["size"] as? String ?? "medium"] ?? 1)
            if t == .text {
                k.text = (a["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !k.text.isEmpty else { throw Problem("The text tool needs text.") }
                k.look = ["plain": .plain, "outline": .outline, "label": .label][a["style"] as? String ?? "label"] ?? .label
            }
            if t == .counter { k.number = num(a, "number").map { Int($0) } ?? m.nextNumber }
            if t == .rect || t == .oval { k.fill = ["outline": .outline, "rounded": .rounded, "tint": .tint, "solid": .solid][a["style"] as? String ?? "outline"] ?? .outline }
            if let clip = m.clip, num(a, "from") != nil || num(a, "to") != nil {
                let from = min(max(num(a, "from") ?? 0, 0), clip.duration), to = min(max(num(a, "to") ?? clip.duration, from), clip.duration)
                k.span = from...to
            }
            e.canvas.commitText()
            m.checkpoint()
            m.update(k)
            // When it shows is what was asked for, not the editor's usual few seconds.
            if m.clip != nil, var made = m.state.marks.first(where: { $0.id == k.id }) { made.span = k.span; m.update(made) }
            return [json(["mark": k.id.uuidString, "tool": t.rawValue] as [String: Any])]
        case "remove_mark":
            let e = try editor(a), m = e.model
            guard let which = a["mark"] as? String else { throw Problem("Which mark? Give its id, or all.") }
            let ids = which == "all" ? m.state.marks.filter { $0.tool != .camera }.map(\.id) : m.state.marks.filter { $0.id.uuidString.caseInsensitiveCompare(which) == .orderedSame }.map(\.id)
            guard !ids.isEmpty else { throw Problem(which == "all" ? "There are no marks to remove." : "There's no mark with that id. list_captures shows the marks.") }
            e.canvas.commitText()
            m.selection = Set(ids)
            m.deleteSelected()
            return [text("Removed \(ids.count) \(ids.count == 1 ? "mark" : "marks").")]
        case "crop":
            let e = try editor(a), img = e.model.renderer.image
            let r = CGRect(x: try need(a, "x"), y: try need(a, "y"), width: try need(a, "width"), height: try need(a, "height")).integral.intersection(CGRect(x: 0, y: 0, width: img.width, height: img.height))
            guard r.width >= 8, r.height >= 8 else { throw Problem("That box is outside the picture or too small. The picture is \(img.width) by \(img.height) pixels.") }
            e.model.setCrop(r)
            return [json(about(e))]
        case "trim":
            let e = try editor(a)
            guard let clip = e.model.clip else { throw Problem("Only a recording can be trimmed; this is a screenshot.") }
            let from = max(0, try need(a, "from")), to = min(clip.duration, try need(a, "to"))
            guard to - from >= 0.2 else { throw Problem("Keep at least a fifth of a second. The recording is \(round1(clip.duration)) seconds long.") }
            e.model.checkpoint()
            e.model.setTrim(from...to)
            return [json(about(e))]
        case "undo":
            let e = try editor(a)
            guard e.model.canUndo else { throw Problem("There's nothing to undo.") }
            e.model.undo()
            return [json(about(e))]
        case "save":
            let e = try editor(a)
            let url = try await e.saveQuietly(format: a["format"] as? String, name: a["name"] as? String, into: folder)
            return [json(["saved": url.path, "bytes": (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0] as [String: Any])]
        case "copy":
            guard try editor(a).copyImage() else { throw Problem("The picture couldn't be copied.") }
            return [text("Copied to the clipboard.")]
        case "close":
            let e = try editor(a)
            guard !e.saving else { throw Problem("It's still being saved. Close it when that's done.") }
            guard !e.model.dirty || a["discard"] as? Bool == true else { throw Problem("This capture has changes that haven't been saved. Save it first, or close it with discard set to true to lose them.") }
            e.window?.close()
            return [text("Closed.")]
        default: throw Problem("koolShot has no tool called \(name).")
        }
    }

    private func allowed() throws {
        guard host is AppDelegate else { return } // the checks use made-up screens
        guard CGPreflightScreenCaptureAccess() else {
            throw Problem("koolShot isn't allowed to record the screen yet. Ask the person to take one screenshot in koolShot by hand and allow it in System Settings, under Privacy & Security, Screen & System Audio Recording.")
        }
    }

    /// Each line of text and where it is, in the picture's pixels with y going down.
    nonisolated static func lines(in image: CGImage) throws -> [(text: String, box: CGRect)] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return (request.results ?? []).compactMap { o in
            guard let s = o.topCandidates(1).first?.string else { return nil }
            let b = o.boundingBox
            return (s, CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h))
        }
    }
}
