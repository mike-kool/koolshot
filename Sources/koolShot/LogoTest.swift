#if !STORE || CHECKS
import AppKit
import SwiftUI

/// The logo library, checked with a made-up logo in a folder of its own.
extension SelfTest {
    /// A wide coral badge with a see-through corner, standing in for a company logo.
    private static func badge(_ w: Int = 400, _ h: Int = 160) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 1, green: 0.35, blue: 0.24, alpha: 1))
        c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: CGFloat(h) / 2, cornerHeight: CGFloat(h) / 2, transform: nil)); c.fillPath()
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        ("ACME" as NSString).draw(at: CGPoint(x: CGFloat(w) * 0.22, y: CGFloat(h) * 0.2), withAttributes: [.font: NSFont.systemFont(ofSize: CGFloat(h) * 0.5, weight: .heavy), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()!
    }
    static func logoChecks(_ output: URL) {
        let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent("koolShot-logos-\(UUID().uuidString)"), suite = "koolShot.logotest.\(UUID().uuidString)"
        let real = Logos.shared, logos = Logos(folder: folder.appendingPathComponent("logos"), defaults: UserDefaults(suiteName: suite)!)
        Logos.shared = logos
        defer { Logos.shared = real; try? fm.removeItem(at: folder); UserDefaults.standard.removePersistentDomain(forName: suite) }
        func red(_ cg: CGImage?, _ x: Int, _ y: Int) -> (r: CGFloat, g: CGFloat, a: CGFloat) {
            guard let cg, let c = NSBitmapImageRep(cgImage: cg).colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return (0, 0, 0) }
            return (c.redComponent, c.greenComponent, c.alphaComponent)
        }
        func coral(_ cg: CGImage?, _ x: Int, _ y: Int) -> Bool { let c = red(cg, x, y); return c.r > 0.9 && c.g > 0.25 && c.g < 0.45 && c.a > 0.9 }

        check(logos.items.isEmpty && logos.always.isEmpty && logos.corner == 3 && logos.size == 1, "the logo library starts empty, with nothing added by itself")
        let a = try? logos.add(badge(), named: "ACME"), b = try? logos.add(badge(300, 300), named: "../ACME"), c = try? logos.add(badge(4000, 1600), named: "Big one")
        check(a == "ACME" && b == "ACME 2" && logos.items.count == 3 && logos.items.allSatisfy { $0.url.deletingLastPathComponent().standardizedFileURL.path == logos.folder.standardizedFileURL.path }
              && (try? logos.add(badge(), named: "ACME")) == "ACME 3", "any number of pictures can be saved, each under its own name, inside koolShot's folder")
        check(logos.picture("ACME")?.width == 400 && logos.picture(c ?? "")?.width == 1600 && logos.picture("nope") == nil, "a saved picture reads back, and a huge one is made smaller")
        let bad = folder.appendingPathComponent("notes.txt"); try? Data("hello".utf8).write(to: bad)
        let refused = (try? logos.add(from: bad)) == nil
        if !refused || logos.items.count != 4 { print("      \(refused) \(logos.items.map(\.name))") }
        check(refused && logos.items.count == 4, "a file that isn't a picture is refused")
        logos.remove("ACME 2"); logos.remove("ACME 3")
        check(logos.items.map(\.name) == ["ACME", "Big one"], "a picture can be removed from the library")

        // On a screenshot: in its corner, on top, selected, movable and resizable.
        let e = EditorWindowController(image: sample(), scale: 2, screen: nil), m = e.model
        check(m.addLogo("ACME") && !m.addLogo("nope"), "a saved picture goes onto a capture")
        guard let k = m.logoMarks.first else { check(false, "the logo is there"); return }
        let r = rectBetween(k.points[0], k.points[1])
        check(abs(r.width - 288) <= 1 && abs(r.width / r.height - 2.5) < 0.05 && abs(r.maxX - (1800 - 40)) <= 1 && abs(r.maxY - (1120 - 40)) <= 1 && m.selected == k.id && m.tool == .select && k.span == nil,
              "it starts in the bottom right corner at its own shape, selected and ready to drag")
        let before = m.fullPicture
        check(coral(before, Int(r.midX) - 100, Int(r.midY) + 28) && !coral(before, 200, 200), "the logo is drawn into the picture")
        m.checkpoint(); m.update(Annotation(tool: .blur, points: [CGPoint(x: r.minX - 40, y: r.minY - 40), CGPoint(x: r.maxX + 40, y: r.maxY + 40)], color: .red, level: 1))
        m.checkpoint(); m.update(Annotation(tool: .spotlight, points: [CGPoint(x: 100, y: 100), CGPoint(x: 600, y: 500)], color: .red, level: 1))
        check(coral(m.fullPicture, Int(r.midX) - 100, Int(r.midY) + 28), "a blur or a spotlight elsewhere never hides the logo")
        m.undo(); m.undo()
        check(m.topmost(at: CGPoint(x: r.midX, y: r.midY))?.id == k.id, "a click on the logo picks it up")
        var moved = k; moved.move(by: CGPoint(x: -900, y: -600)); m.checkpoint(); m.update(moved)
        check(coral(m.fullPicture, Int(r.midX) - 1000, Int(r.midY) - 572) && !coral(m.fullPicture, Int(r.midX) - 100, Int(r.midY) + 28), "it can be moved anywhere on the picture")
        let h = moved.handles(2)
        var bigger = moved; bigger.moveHandle(0, to: CGPoint(x: h[0].x - 288, y: h[0].y - 115.2), scale: 2); m.checkpoint(); m.update(bigger)
        let grown = rectBetween(bigger.points[0], bigger.points[1])
        check(abs(grown.width - 576) <= 2 && abs(grown.width / grown.height - 2.5) < 0.05, "dragging a corner makes it bigger")
        e.window?.setFrame(CGRect(x: 0, y: 0, width: 1100, height: 760), display: true); m.selected = bigger.id
        e.window?.contentView?.layoutSubtreeIfNeeded(); e.window?.contentView?.display()
        snapshot(e.window!.contentView!, output.appendingPathComponent("logo-editor.png"))
        check(m.addLogo("Big one") && m.logoMarks.count == 2, "more than one can go on the same capture")
        m.removeLogos()
        check(m.logoMarks.isEmpty && m.canUndo, "Remove takes them off, and it can be undone")
        m.undo()
        // A project keeps them as logos.
        let project = folder.appendingPathComponent("p.\(Project.ext)")
        let state = m.state, base = m.renderer.image
        _ = waitFor { try await Project.write(state, scale: 2, picture: base, recording: nil, into: project, fresh: true) }
        let back = try? Project.read(project)
        check(back?.state.marks.filter(\.logo).count == 2 && back?.state.marks.first { $0.logo }?.image != nil && back?.state.marks.first { $0.logo }?.text == "ACME", "a project brings its logos back as logos")
        e.close()

        // On every new capture, when that's chosen.
        let f = EditorWindowController(image: sample(), scale: 2, screen: nil)
        f.model.startLogo()
        check(f.model.logoMarks.isEmpty, "nothing is added by itself unless a logo is chosen for that")
        logos.always = "ACME"; logos.corner = 0; logos.size = 2
        f.model.startLogo(); f.model.startLogo()
        let top = f.model.logoMarks.first.map { rectBetween($0.points[0], $0.points[1]) } ?? .zero
        check(f.model.logoMarks.count == 1 && top.minX == 40 && top.minY == 40 && abs(top.width - 432) <= 1 && !f.model.canUndo, "the chosen logo is on a new capture from the start, in the corner and size set")
        // In a recording it's part of what's drawn over every frame.
        let over = f.model.renderer.overlay(f.model.state.marks, page: f.model.state.crop)
        check(coral(over, 60, Int(top.midY) + 40) && red(over, 900, 600).a < 0.05, "in a video the logo is drawn over every frame, and nothing else is covered")
        f.close()
        logos.remove("ACME")
        check(logos.always.isEmpty, "removing the chosen logo stops it being added")
        _ = try? logos.add(badge(), named: "ACME"); logos.always = "ACME"
        let page = NSHostingView(rootView: SettingsWindow.page(AnyView(LogoSettings()), 520)); page.frame = CGRect(x: 0, y: 0, width: 520, height: 520)
        page.layoutSubtreeIfNeeded(); page.display(); snapshot(page, output.appendingPathComponent("logo-settings.png"))

        // The toolbar: its look, its size and its tools.
        let tsuite = "koolShot.toolbartest.\(UUID().uuidString)", realBar = ToolbarPrefs.shared, bar = ToolbarPrefs(UserDefaults(suiteName: tsuite)!)
        ToolbarPrefs.shared = bar
        defer { ToolbarPrefs.shared = realBar; UserDefaults.standard.removePersistentDomain(forName: tsuite) }
        check(bar.theme.id == "koolshot" && bar.size == 1 && bar.tools(video: true) == Tool.buttons && !bar.tools(video: false).contains(.zoom) && bar.isStandard && bar.preset == 0,
              "the toolbar starts in koolShot's own colors with every tool showing")
        bar.hidden = [.select, .splat, .ruler]
        var moved2 = bar.order; moved2.removeAll { $0 == .text }; moved2.insert(.text, at: 1); bar.order = moved2
        check(bar.tools(video: false).prefix(2) == [.select, .text] && !bar.tools(video: false).contains(.splat) && bar.tools(video: false).contains(.select) && bar.preset == nil && !bar.isStandard,
              "tools can be hidden and moved, but never the pointer")
        bar.use(1)
        check(bar.tools(video: true) == ToolbarPrefs.presets[1].tools && bar.preset == 1 && Set(bar.order) == Set(Tool.buttons), "a preset shows just its tools, in its order")
        bar.theme = ToolbarTheme.all[1]; bar.size = 2
        let g = EditorWindowController(image: sample(), scale: 2, screen: nil)
        check(g.window?.appearance?.name == .darkAqua && ToolbarPrefs(UserDefaults(suiteName: tsuite)!).theme.id == "neon", "the chosen look is remembered, and the whole editor follows it")
        bar.theme = ToolbarTheme.all.first { $0.id == "paper" }!
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        check(g.window?.appearance?.name == .aqua, "an open editor changes its look right away")
        bar.reset()
        check(bar.isStandard && bar.theme == ToolbarTheme.standard, "Reset to Default puts the toolbar back")
        g.window?.setFrame(CGRect(x: 0, y: 0, width: 1100, height: 420), display: true)
        for t in ToolbarTheme.all {
            bar.theme = t; bar.size = t.id == "neon" ? 2 : 1
            g.model.tool = .arrow
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            g.window?.contentView?.layoutSubtreeIfNeeded(); g.window?.contentView?.display()
            snapshot(g.window!.contentView!, output.appendingPathComponent("toolbar-\(t.id).png"))
        }
        bar.reset(); g.close()
        let tp = NSHostingView(rootView: SettingsWindow.page(AnyView(ToolbarSettings()), 700)); tp.frame = CGRect(x: 0, y: 0, width: 520, height: 700)
        tp.layoutSubtreeIfNeeded(); tp.display(); snapshot(tp, output.appendingPathComponent("toolbar-settings.png"))

        // Crash reports.
        let crashFile = folder.appendingPathComponent("crash.txt")
        try? Data("koolShot 1.3.2 (11)\nmacOS 27.0.0, Apple silicon\nSlide: 0\nStopped by: a failed check (SIGTRAP)\nWhere:\n0 koolShot 0x1 thing + 4 /Users/somebody/x\n".utf8).write(to: crashFile)
        let found = Crash.install(at: crashFile), after = (try? Data(contentsOf: crashFile))?.count
        check(found?.hasPrefix("koolShot 1.3.2") == true && after == 0 && Crash.install(at: crashFile) == nil, "a crash leaves a report that's found once, the next time koolShot opens")
        let rq = Crash.request(found ?? "")
        let sent = String(data: rq.httpBody ?? Data(), encoding: .utf8) ?? ""
        check(rq.httpMethod == "POST" && rq.url?.absoluteString == "https://koolshot.app/crash" && sent.contains("/Users/…/x") && !sent.contains("somebody") && Crash.request(String(repeating: "x", count: 50000)).httpBody!.count <= 16000,
              "a report goes only to koolshot.app, with home folder names taken out, and never grows large")
        check(Crash.head().hasPrefix("koolShot ") && Crash.head().contains("macOS ") && !Crash.head().contains(NSUserName()), "a report starts with the versions, and says nothing about who")
        let ca = Crash.alert(found ?? "")
        check(ca.buttons.map(\.title) == ["Send Report", "Don’t Send"] && ca.showsSuppressionButton && ((ca.accessoryView as? NSScrollView)?.documentView as? NSTextView)?.string.contains("SIGTRAP") == true,
              "the question shows the whole report, and can be turned off")
        ca.layout(); snapshot(ca.window.contentView!, output.appendingPathComponent("crash-ask.png"))

        // Help.
        let topics = Help.topics
        check(topics.count >= 20 && Set(topics.map(\.id)).count == topics.count && topics.allSatisfy { !$0.steps.isEmpty && $0.steps.allSatisfy { !$0.isEmpty } }, "Help has \(topics.count) topics, each with steps")
        check(topics.filter { $0.matches("blur") }.contains { $0.id == "blur" } && topics.filter { $0.matches("GIF save") }.map(\.id) == ["video-save"] && topics.filter { $0.matches("zzzz") }.isEmpty
              && topics.first { $0.id == "keys" }?.steps.count == CaptureAction.allCases.count, "Help can be searched, and lists the hotkeys as they're set")
        for (name, id, q) in [("help", "shot", ""), ("help-logo", "logo", ""), ("help-search", "blur", "private")] {
            let h = NSHostingView(rootView: HelpView(topics: topics, picked: id, search: q)); h.frame = CGRect(origin: .zero, size: Help.size)
            h.layoutSubtreeIfNeeded(); h.display(); snapshot(h, output.appendingPathComponent(name + ".png"))
        }
    }
}
#endif
