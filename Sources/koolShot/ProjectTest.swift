#if !STORE || CHECKS
import AppKit
import AVFoundation

/// Saves projects, opens them again, and checks nothing was lost on the way.
extension SelfTest {
    private static func wait(_ limit: Double = 40, _ done: () -> Bool) { let end = Date().addingTimeInterval(limit); while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
    private static func save(_ e: EditorWindowController, _ url: URL, fresh: Bool) -> Bool {
        var ok: Bool?
        e.writeProject(to: url, fresh: fresh) { ok = $0 }
        wait { ok != nil }
        return ok == true
    }
    private static func open(_ url: URL) -> EditorWindowController? { waitFor { try await EditorWindowController.open(project: url) } }
    private static func list(_ e: EditorWindowController) -> Project.File { Project.file(e.model.state, scale: e.model.scale, media: "", video: e.model.clip != nil) }

    static func projectChecks(_ output: URL) {
        let fm = FileManager.default, folder = output.appendingPathComponent("projects")
        try? fm.removeItem(at: folder); try? fm.createDirectory(at: folder, withIntermediateDirectories: true)

        // A screenshot with one of nearly everything on it.
        let e = EditorWindowController(image: sample(), scale: 2, screen: nil), m = e.model
        var arrow = Annotation(tool: .arrow, points: [CGPoint(x: 200, y: 200), CGPoint(x: 600, y: 420)], color: EditorModel.palette[4], level: 2)
        arrow.angle = 0.4; arrow.grow = 1.5
        var text = Annotation(tool: .text, points: [CGPoint(x: 300, y: 600)], color: EditorModel.palette[6], level: 1)
        text.text = "Ünïcode ✓ \"quoted\"\nsecond line"; text.look = .label
        var count = Annotation(tool: .counter, points: [CGPoint(x: 900, y: 300)], color: EditorModel.palette[0], level: 0); count.number = 7
        var box = Annotation(tool: .rect, points: [CGPoint(x: 1000, y: 500), CGPoint(x: 1400, y: 800)], color: EditorModel.palette[3], level: 1); box.fill = .tint
        let pen = Annotation(tool: .pen, points: (0..<40).map { CGPoint(x: 100 + Double($0) * 9.5, y: 900 + sin(Double($0) / 3) * 40) }, color: EditorModel.palette[1], level: 1)
        let blur = Annotation(tool: .blur, points: [CGPoint(x: 50, y: 440), CGPoint(x: 420, y: 520)], color: EditorModel.palette[0], level: 1)
        for a in [arrow, text, count, box, pen, blur] { m.update(a) }
        let pasted = sample().cropping(to: CGRect(x: 0, y: 0, width: 300, height: 200))!
        m.add(pasted, scale: 2, below: false)
        let pastedID = m.state.marks.last!.id
        m.setCrop(CGRect(x: 20, y: 30, width: 1700, height: 1050)); m.pick(backdrop: 1); m.pick(size: OutputSize(width: 1280))
        m.markUnsaved()
        let before = list(e), picture = m.png, url = folder.appendingPathComponent("Shot.koolshot")
        check(before.marks.count == 7 && save(e, url, fresh: true) && !m.dirty && e.project == url && e.window?.title == "Shot", "a screenshot saves as a project")
        check(fm.fileExists(atPath: url.appendingPathComponent("picture.png").path) && fm.fileExists(atPath: url.appendingPathComponent("images/\(pastedID.uuidString).png").path), "the project holds the untouched picture and the pasted one")
        e.window?.orderOut(nil)

        guard let again = open(url) else { check(false, "a screenshot project opens"); return }
        var want = before; want.media = ""
        check(list(again) == want && !again.model.dirty && !again.model.canUndo && again.project == url, "it opens with every mark, the crop, backdrop and size as they were, and nothing to save")
        check(again.model.png == picture && picture != nil, "and the picture it makes is the same, dot for dot")
        check(again.canvas.frame.size == e.canvas.frame.size, "at the same size on screen")

        // The marks can still be changed, and saving again goes to the same place without asking.
        var moved = again.model.state.marks.first { $0.tool == .text }!
        moved.text = "Changed"; moved.points = [CGPoint(x: 500, y: 640)]
        again.model.checkpoint(); again.model.update(moved)
        again.model.selected = pastedID; again.model.deleteSelected()
        check(again.model.dirty && again.model.state.marks.count == 6, "a reopened mark can be changed")
        let changed = list(again)
        again.saveProject(nil)
        wait { !again.saving }
        check(!again.model.dirty && !fm.fileExists(atPath: url.appendingPathComponent("images/\(pastedID.uuidString).png").path), "saving again needs no questions, and a deleted picture leaves the project")
        again.window?.close()
        let third = open(url)
        check(third.map { list($0) == changed && $0.model.state.marks.contains { $0.text == "Changed" } } == true, "and those changes are there the next time")
        third?.window?.close()

        // Projects that can't be opened say why, and don't crash.
        func broken(_ name: String, _ change: (URL) throws -> Void) -> String {
            let u = folder.appendingPathComponent(name + ".koolshot")
            try? fm.removeItem(at: u)
            do { try fm.copyItem(at: url, to: u); try change(u); _ = try Project.read(u); return "opened" } catch { return error.localizedDescription }
        }
        func edit(_ u: URL, _ change: (inout [String: Any]) -> Void) throws {
            let f = u.appendingPathComponent("project.json")
            var j = try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as! [String: Any]
            change(&j)
            try JSONSerialization.data(withJSONObject: j).write(to: f)
        }
        check(broken("newer") { try edit($0) { $0["version"] = 99 } }.contains("newer version"), "a project from a newer version says so")
        check(broken("no-picture") { try fm.removeItem(at: $0.appendingPathComponent("picture.png")) }.contains("picture is missing"), "a project without its picture says so")
        check(broken("garbage") { try Data("not a list".utf8).write(to: $0.appendingPathComponent("project.json")) }.contains("can't be read"), "a project with a spoiled list says so")
        check(broken("outside") { try edit($0) { $0["media"] = "../Shot.koolshot/picture.png" } }.contains("outside itself"), "a project can't point at files outside itself")
        let odd = broken("unknown-tool") { try edit($0) { j in
            var marks = j["marks"] as! [[String: Any]]
            marks[0]["tool"] = "hologram"; j["marks"] = marks
        } }
        check(odd == "opened" && (try? Project.read(folder.appendingPathComponent("unknown-tool.koolshot")))?.state.marks.count == 5, "a mark this version doesn't know is skipped, and the rest opens")
    }

    static func videoProjectChecks(_ output: URL) {
        let fm = FileManager.default, folder = output.appendingPathComponent("projects")
        try? fm.removeItem(at: folder); try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // A copy stands in for a fresh recording, which goes away when its window closes.
        let fresh = folder.appendingPathComponent("11111111-both.mov")
        try? fm.copyItem(at: output.appendingPathComponent("recording-both.mov"), to: fresh)
        guard let (clip, first) = waitFor(40, { try await Clip.load(fresh, owned: true) }) else { check(false, "the recording opens"); return }
        let e = EditorWindowController(image: first, scale: 2, screen: nil, clip: clip), m = e.model
        var box = Annotation(tool: .rect, points: [CGPoint(x: 1200, y: 200), CGPoint(x: 1600, y: 400)], color: EditorModel.palette[0], level: 1)
        box.fill = .solid; box.span = 2...3; m.update(box)
        m.setTrim(1...3.5)
        m.setSound(0) { $0.volume = 0.5; $0.fadeIn = true }; m.setSound(1) { $0.muted = true; $0.span = 2...3 }
        m.markUnsaved()
        let before = list(e), url = folder.appendingPathComponent("Demo.koolshot")
        check(save(e, url, fresh: true) && !m.dirty, "a recording saves as a project")
        let inside = url.appendingPathComponent("recording-both.mov")
        check((try? fm.attributesOfItem(atPath: inside.path)[.size] as? Int) == (try? fm.attributesOfItem(atPath: fresh.path)[.size] as? Int), "the project holds the whole untouched recording")
        e.window?.close()
        check(!fm.fileExists(atPath: fresh.path) && fm.fileExists(atPath: inside.path), "closing the window removes the temporary recording, not the project's")

        guard let again = open(url), let c = again.model.clip else { check(false, "a recording project opens"); return }
        var want = before; want.media = ""
        check(list(again) == want && !again.model.dirty && abs(c.duration - clip.duration) < 0.01, "it opens with its marks, trim and sound changes, and the full recording behind them")
        check(c.sounds.map(\.name) == ["Computer", "Microphone"] && again.timeline?.rows.count == 2, "the two sounds keep their names")
        again.model.setTrim(0.5...3.5)
        check(again.model.kept == 0.5...3.5, "what was trimmed off can be brought back")

        // It still makes a video, with the mark where it was.
        let out = folder.appendingPathComponent("from-project.mp4")
        var ok: Bool?
        again.saveVideo(to: out, plan: again.plan(.online, 25, .mp4)) { ok = $0 }
        wait { ok != nil }
        let made = waitFor { () -> (Double, CGImage, CGImage) in
            let a = AVURLAsset(url: out), g = AVAssetImageGenerator(asset: a)
            g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
            return (try await a.load(.duration).seconds, try await g.image(at: CMTime(seconds: 2, preferredTimescale: 600)).image, try await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image)
        }
        func red(_ i: CGImage) -> Bool { NSBitmapImageRep(cgImage: i).colorAt(x: i.width * 1400 / 1800, y: i.height * 300 / 1120)?.usingColorSpace(.sRGB).map { $0.redComponent > 0.75 && $0.greenComponent < 0.4 } == true }
        check(ok == true && made.map { abs($0.0 - 3) < 0.1 && red($0.1) && !red($0.2) } == true, "a video saved from the project has the mark in its time")
        check(fm.fileExists(atPath: inside.path) && again.project != nil, "saving a video leaves the project as it was")
        again.model.markUnsaved()
        again.saveProject(nil)
        wait { !again.saving }
        check(!again.model.dirty && (try? Project.read(url))?.state.trim == 0.5...3.5, "saving the project again keeps the new trim")
        again.window?.close()
        check(fm.fileExists(atPath: inside.path), "closing a project never removes its recording")
    }
}
#endif
