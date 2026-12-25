#if !STORE || CHECKS
import AppKit

extension SelfTest {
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
        check(CaptureAction.allCases.count == 4 && Set(CaptureAction.allCases.map(\.standard.label)).count == 4, "each kind of capture has its own key")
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
#endif
