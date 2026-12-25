import AppKit

/// Scrolling capture: pictures of a made-up page at different scroll positions must join back into the page.
extension SelfTest {
    private static func canvas(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // y down, like the screen
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1)
        let g = NSGraphicsContext(cgContext: c, flipped: true)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = g
        draw(c)
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()!
    }
    private static func raw(_ i: CGImage) -> Data {
        var d = Data(count: i.width * i.height * 4)
        d.withUnsafeMutableBytes { p in
            let c = CGContext(data: p.baseAddress, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.interpolationQuality = .none
            c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        }
        return d
    }
    /// A long page of numbered lines, none like another, with a few blank stretches and coloured blocks.
    private static func page(_ w: Int, _ h: Int) -> CGImage {
        canvas(w, h) { c in
            c.setFillColor(NSColor.white.cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            var y = 12, n = 1
            while y < h - 30 {
                if n % 17 == 0 { y += 90 } // a blank stretch
                if n % 11 == 0 {
                    c.setFillColor(NSColor(hue: CGFloat(n % 10) / 10, saturation: 0.5, brightness: 0.9, alpha: 1).cgColor)
                    c.fill(CGRect(x: 30, y: y, width: 140 + (n * 37) % 300, height: 46)); y += 60
                }
                let text = "Line \(n): " + String(repeating: "lorem ipsum ", count: 1 + (n * 7) % 4) + "\(n * n % 977)"
                (text as NSString).draw(at: CGPoint(x: 24 + (n * 13) % 40, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.black])
                y += 26; n += 1
            }
        }
    }
    /// What the area shows with the page scrolled down by `at`, under a bar at the top and above one at the bottom if asked for.
    private static func view(_ page: CGImage, at: Int, height: Int, header: Int = 0, footer: Int = 0) -> CGImage {
        canvas(page.width, height) { c in
            let part = page.cropping(to: CGRect(x: 0, y: at, width: page.width, height: height))!
            NSImage(cgImage: part, size: CGSize(width: page.width, height: height)).draw(in: CGRect(x: 0, y: 0, width: page.width, height: height))
            if header > 0 {
                c.setFillColor(NSColor(white: 0.15, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: 0, width: page.width, height: header))
                ("My site   Docs   Pricing" as NSString).draw(at: CGPoint(x: 20, y: 10), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: NSColor.white])
            }
            if footer > 0 {
                c.setFillColor(NSColor.systemBlue.cgColor); c.fill(CGRect(x: 0, y: height - footer, width: page.width, height: footer))
                ("Chat with us" as NSString).draw(at: CGPoint(x: 400, y: CGFloat(height - footer) + 6), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white])
            }
        }
    }
    /// Whether rows `a..<b` of one picture are the same as the rows of another starting at `from`.
    private static func alike(_ x: Data, _ a: Int, _ b: Int, _ y: Data, from: Int, width: Int) -> Bool {
        guard a <= b, b * width * 4 <= x.count, (from + b - a) * width * 4 <= y.count, from >= 0 else { return false }
        return x.subdata(in: a * width * 4..<b * width * 4) == y.subdata(in: from * width * 4..<(from + b - a) * width * 4)
    }

    static func scrollChecks(_ output: URL) {
        let w = 600, h = 500, long = 3200
        let p = page(w, long), whole = raw(p)
        var s = Stitcher(width: w, height: h)
        var steps: [Stitcher.Step] = []
        for at in [0, 0, 130, 131, 380, 380, 700, 1010, 1200] { steps.append(s.add(view(p, at: at, height: h))) }
        check(steps == [.first, .same, .added(130), .added(1), .added(249), .same, .added(320), .added(310), .added(190)], "each picture is placed by how far the page moved")
        check(s.rows == 1700 && s.image().map { alike(raw($0), 0, 1700, whole, from: 0, width: w) } == true, "the pictures join into the page exactly")
        check(s.add(view(p, at: 1100, height: h)) == .back && s.rows == 1700, "scrolling back up adds nothing")
        check(s.add(view(p, at: 2400, height: h)) == .lost && s.rows == 1700, "a jump past what was seen is noticed, and nothing wrong is added")
        check(s.add(view(p, at: 1500, height: h)) == .added(300) && s.rows == 2000 && s.image().map { alike(raw($0), 0, 2000, whole, from: 0, width: w) } == true, "going back to where it left off carries on")

        // A bar that stays at the top and one at the bottom are kept once each.
        var bars = Stitcher(width: w, height: h)
        let head = 44, foot = 30
        var all = true
        for at in [0, 150, 420, 760, 1000] { let r = bars.add(view(p, at: at, height: h, header: head, footer: foot)); if r == .lost || r == .back { all = false } }
        let joined = bars.image().map(raw) ?? Data(), first = raw(view(p, at: 0, height: h, header: head, footer: foot))
        check(all && bars.rows == 1500, "a page with bars that stay put joins up")
        check(alike(joined, 0, head, first, from: 0, width: w) && alike(joined, head, 1500 - foot, whole, from: head, width: w) && alike(joined, 1500 - foot, 1500, first, from: h - foot, width: w),
              "the bar at the top is kept once, then the page, then the bar at the bottom")
        if let i = bars.image() { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("scroll-joined.png")) }

        var tiny = Stitcher(width: 100, height: 100)
        check(tiny.most == 40_000 && Stitcher(width: 4000, height: 2000).most == 12_500, "there's a limit to how tall it gets")
        _ = tiny.add(view(p, at: 0, height: 100).cropping(to: CGRect(x: 0, y: 0, width: 100, height: 100))!)
        check(tiny.rows == 100, "the first picture is kept whole")

        // The controls: pictures arrive, the bar counts, Done opens the result.
        guard let screen = NSScreen.main else { return }
        let sc = ScrollCapture(), k = screen.backingScaleFactor
        var feed = [0, 0, 200, 450, 450, 800].map { view(p, at: $0, height: h) }
        var got: Shot?, cancelled = 0
        sc.pictures = { feed.isEmpty ? nil : feed.removeFirst() }
        sc.onShot = { got = $0 }; sc.onCancel = { cancelled += 1 }
        sc.begin(CGRect(x: 100, y: 100, width: CGFloat(w) / k, height: CGFloat(h) / k), on: screen)
        let end = Date().addingTimeInterval(10)
        while !feed.isEmpty, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(sc.active && sc.tall == 1300 && !sc.trouble && sc.note == "Scroll down slowly", "the bar counts how tall the picture is so far")
        if let v = sc.bar?.contentView { v.layoutSubtreeIfNeeded(); v.display(); snapshot(v, output.appendingPathComponent("scroll-bar.png")) }
        check(sc.took(view(p, at: 2600, height: h)) == .lost && sc.trouble && sc.note.hasPrefix("Too fast"), "scrolling too fast is said at once")
        if let v = sc.bar?.contentView { v.layoutSubtreeIfNeeded(); v.display(); snapshot(v, output.appendingPathComponent("scroll-bar-fast.png")) }
        sc.done()
        check(!sc.active && sc.bar == nil && got?.image.height == 1300 && got?.image.width == w && got?.scale == k && cancelled == 0, "Done opens the tall picture")
        check(got.map { alike(raw($0.image), 0, 1300, whole, from: 0, width: w) } == true, "and it is the page")
        sc.pictures = { nil }
        sc.begin(CGRect(x: 100, y: 100, width: 300, height: 200), on: screen)
        sc.cancel()
        check(!sc.active && cancelled == 1, "Cancel throws it away")
        sc.begin(CGRect(x: 100, y: 100, width: 10, height: 10), on: screen)
        check(!sc.active && cancelled == 2, "an area too small to scroll isn't started")
        check(CaptureAction.allCases.count == 5 && CaptureAction.scroll.standard.label == "7" && CaptureAction.scroll.title == "Scrolling capture", "scrolling capture has its own key")
    }

    /// Recent captures: kept as they're taken, updated with their markup, the oldest making way.
    static func recentChecks(_ output: URL) {
        let fm = FileManager.default, d = Prefs.defaults, old = d.object(forKey: "recentCount"), was = Recents.folder
        Recents.folder = output.appendingPathComponent("recent-check")
        try? fm.removeItem(at: Recents.folder)
        defer { d.set(old, forKey: "recentCount"); try? fm.removeItem(at: Recents.folder); Recents.folder = was }
        d.set(3, forKey: "recentCount")
        let shot = sample(), e = EditorWindowController(image: shot, scale: 2, screen: nil), m = e.model
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var urls: [URL] = []
        for i in 0..<4 { if let u = waitFor(40, { await Recents.add(shot, scale: 2, state: m.state, at: t0.addingTimeInterval(Double(i) * 60)) }) ?? nil { urls.append(u) } }
        let list = Recents.list
        print("      recent: made \(urls.map(\.lastPathComponent)) listed \(list.map(\.url.lastPathComponent)) gone \(urls.first.map { !fm.fileExists(atPath: $0.path) } ?? false) same \(list.map(\.url) == Array(urls.reversed().prefix(3)))")
        check(urls.count == 4 && list.count == 3 && list.map(\.url) == Array(urls.reversed().prefix(3)) && !fm.fileExists(atPath: urls[0].path), "the newest few captures are kept, and the oldest makes way")
        check(list.first?.size == CGSize(width: shot.width, height: shot.height) && Recents.thumb(list[0]).map { max($0.size.width, $0.size.height) <= 240 } == true, "each has a small picture for the menu")
        check(Recents.title(list[0], now: t0).hasPrefix("Today ") && Recents.title(list[0], now: t0.addingTimeInterval(86400 * 3)).contains(","), "each is named by when it was taken")
        // Markup made before closing is kept with it.
        m.tool = .arrow
        e.canvas.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: e.canvas.convert(CGPoint(x: 60, y: 60), to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        e.canvas.mouseDragged(with: NSEvent.mouseEvent(with: .leftMouseDragged, location: e.canvas.convert(CGPoint(x: 240, y: 160), to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        e.canvas.mouseUp(with: NSEvent.mouseEvent(with: .leftMouseUp, location: e.canvas.convert(CGPoint(x: 240, y: 160), to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        let look = m.png.flatMap { NSBitmapImageRep(data: $0)?.cgImage }
        _ = waitFor(40, { await Recents.update(urls[3], state: m.state, scale: 2, look: look) })
        let back = try? Project.read(urls[3])
        check(m.state.marks.count == 1 && back?.state.marks.count == 1 && back?.state.marks.first?.tool == .arrow && back?.picture?.width == shot.width, "its markup is kept when the editor closes")
        d.set(0, forKey: "recentCount")
        let none = waitFor(40, { await Recents.add(shot, scale: 2, state: m.state) }) ?? nil
        check(none == nil && Recents.list.count == 3, "set to keep none, nothing new is kept")
        Recents.trim()
        check(Recents.list.isEmpty, "and what was kept is removed")
        d.set(3, forKey: "recentCount")
        _ = waitFor(40, { await Recents.add(shot, scale: 2, state: m.state) })
        Recents.clear()
        check(Recents.list.isEmpty, "Clear removes them all")
        e.close()
    }

    /// The wait before a screenshot.
    static func countdownChecks(_ output: URL) {
        let d = Prefs.defaults, old = d.object(forKey: "captureDelay")
        defer { d.set(old, forKey: "captureDelay") }
        d.removeObject(forKey: "captureDelay")
        check(Countdown.delay == 0, "screenshots are taken at once unless a wait is chosen")
        Countdown.delay = 5; let five = Countdown.delay
        d.set(7, forKey: "captureDelay")
        check(five == 5 && Countdown.delay == 0 && Countdown.title(0) == "None" && Countdown.title(3) == "3 seconds", "the wait is one of the offered lengths")
        let c = Countdown()
        var fired = 0
        c.start(0, timed: false) { fired += 1 }
        check(fired == 1 && !c.running && c.panel == nil, "with no wait the capture starts at once")
        c.start(3, timed: false) { fired += 1 }
        check(c.running && c.left == 3 && c.panel != nil && fired == 1, "with a wait a number is shown first")
        if let v = c.panel?.contentView { v.layoutSubtreeIfNeeded(); v.display(); snapshot(v, output.appendingPathComponent("countdown.png")) }
        c.advance(); c.advance()
        check(c.left == 1 && fired == 1, "it counts down a second at a time")
        c.advance()
        check(!c.running && c.panel == nil && fired == 1, "at zero the number leaves the screen first")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        check(fired == 2, "then the capture starts")
        c.start(5, timed: false) { fired += 1 }
        c.advance(); c.cancel(); c.advance()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(!c.running && fired == 2, "cancelled, nothing is captured")
    }

    /// Telling private text from ordinary text.
    static func redactChecks() {
        func kinds(_ s: String) -> [String] { Redact.matches(in: s).map { "\($0.kind):\(s[$0.range])" } }
        check(kinds("Mail jo.smith+work@example.co.uk today") == ["email:jo.smith+work@example.co.uk"], "an email address is found")
        check(kinds("Card 4111 1111 1111 1111 exp 12/27") == ["number:4111 1111 1111 1111"] && kinds("Acct 123-456-789") == ["number:123-456-789"], "a card or account number is found")
        check(kinds("export KEY=sk-proj_abcDEF1234567890xyz") == ["key:sk-proj_abcDEF1234567890xyz"] && kinds("AKIAIOSFODNN7EXAMPLE") == ["key:AKIAIOSFODNN7EXAMPLE"]
              && kinds("ghp_abcdefghijklmnopqrstuvwxyz0123456789") == ["key:ghp_abcdefghijklmnopqrstuvwxyz0123456789"], "keys for well-known services are found")
        check(kinds("password: hunter2!") == ["password:hunter2!"] && kinds("API key = abc123") == ["password:abc123"], "what follows the word password or key is found")
        check(kinds("Call (555) 123-4567 or +1 555-123-4567") == ["phone:(555) 123-4567", "phone:+1 555-123-4567"] && kinds("Server 192.168.1.20 up") == ["address:192.168.1.20"], "phone numbers and network addresses are found")
        check(kinds("Order summary, Total $128.40 on 2026-12-24 at 10:15, version 1.2.0, 3 items").isEmpty && kinds("internationalization of the supercalifragilistic kind").isEmpty && kinds("Build 999.999.999.999").isEmpty,
              "ordinary words, prices, dates and versions are left alone")
        check(Redact.summary([]) == "No private text found" && Redact.summary([Redact.Found(text: "x", kind: "key", box: .zero)]) == "Blurred 1 private item", "it says what it did")
    }
}
