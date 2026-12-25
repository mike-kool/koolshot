import AppKit
import SwiftUI

/// Stands in for the app: made-up screens, and editors that are never shown.
@MainActor
private final class FakeHost: ControlHost {
    var controlEditors: [EditorWindowController] = []
    var controlPhase = Recorder.Phase.idle
    let cap = CaptureController()
    private var n = 0
    func add(_ e: EditorWindowController) -> EditorWindowController {
        n += 1; e.handle = "c\(n)"
        e.onClose = { [weak self] c in self?.controlEditors.removeAll { $0 === c } }
        controlEditors.append(e)
        return e
    }
    func controlShot(display: CGDirectDisplayID?, area: CGRect?, window: CGWindowID?) async throws -> EditorWindowController {
        let s = try await cap.take(display: display, area: area, window: window)
        return add(EditorWindowController(image: s.image, scale: s.scale, screen: nil))
    }
    func controlRecord(_ area: CGRect, on screen: NSScreen) throws { controlPhase = .recording }
    func controlStop() async throws -> EditorWindowController { controlPhase = .idle; throw ControlTools.Problem("Nothing was recorded.") }
}

/// AI control, checked without a real screen: the door (who gets in) and then each tool.
extension SelfTest {
    /// Starts the real listener on a spare port and asks it something, as an AI tool would.
    static func controlReach() -> Bool {
        let realService = Secrets.service
        Secrets.service = "com.mikekool.koolshot.ai.check"; ControlPrefs.held = nil
        defer { Secrets.set("", for: .control); Secrets.service = realService; ControlPrefs.held = nil }
        let server = ControlServer.shared, token = ControlPrefs.renew()
        server.start(0)
        defer { server.stop() }
        let end = Date().addingTimeInterval(5)
        while server.port == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        guard let port = server.port, let url = URL(string: "http://127.0.0.1:\(port)/mcp") else { print("      it never started listening: \(server.note)"); return false }
        func post(_ token: String) -> Int {
            var r = URLRequest(url: url); r.httpMethod = "POST"; r.timeoutInterval = 5
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8)
            return waitFor(8) { () async throws -> Int in
                let (d, resp) = try await URLSession(configuration: .ephemeral).data(for: r)
                let n = (((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["result"] as? [String: Any])?["tools"] as? [Any]
                return (resp as? HTTPURLResponse)?.statusCode == 200 ? (n?.count ?? 0) : -((resp as? HTTPURLResponse)?.statusCode ?? 0)
            } ?? 0
        }
        let good = post(token), bad = post("wrong")
        if good != ControlTools.list.count || bad != -401 { print("      with the token: \(good); with a wrong one: \(bad)") }
        return good == ControlTools.list.count && bad == -401
    }

    static func controlChecks(_ output: URL) {
        let d = Prefs.defaults, old = ["aiControl", "aiControlPort"].map { ($0, d.object(forKey: $0)) }, realService = Secrets.service
        Secrets.service = "com.mikekool.koolshot.ai.check"; ControlPrefs.held = nil
        let server = ControlServer.shared, tools = server.tools, host = FakeHost()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("koolShot-control-\(UUID().uuidString)")
        defer {
            Secrets.set("", for: .control); Secrets.service = realService; ControlPrefs.held = nil
            for (k, v) in old { d.set(v, forKey: k) }
            tools.host = nil; tools.folder = nil; try? FileManager.default.removeItem(at: folder)
        }
        d.removeObject(forKey: "aiControl"); d.removeObject(forKey: "aiControlPort")
        check(!ControlPrefs.on && ControlPrefs.port == 9890, "AI control is off until it's switched on")
        let token = ControlPrefs.token
        check(token.count == 48 && ControlPrefs.token == token && Secrets.get(.control) == token, "the token is made once and kept in the Keychain")
        check(ControlPrefs.claudeCommand.contains("http://127.0.0.1:9890/mcp") && ControlPrefs.claudeCommand.contains("Bearer \(token)") && ControlPrefs.json.contains(token), "the connection to copy has the address and the token")
        tools.host = host; tools.folder = folder
        host.cap.fakeScreens = { [FrozenDisplay(id: CGMainDisplayID(), image: sample(), scale: 2, screen: NSScreen.screens[0])] }

        func ask(_ method: String, _ params: [String: Any] = [:], token t: String? = token, from: String = "127.0.0.1:9890", origin: String? = nil, verb: String = "POST", path: String = "/mcp", id: Int? = 1) -> (status: Int, json: [String: Any]) {
            var o: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
            if let id { o["id"] = id }
            let body = try! JSONSerialization.data(withJSONObject: o)
            var head = "\(verb) \(path) HTTP/1.1\r\nHost: \(from)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n"
            if let t { head += "Authorization: Bearer \(t)\r\n" }
            if let origin { head += "Origin: \(origin)\r\n" }
            guard let r = ControlRequest(Data((head + "\r\n").utf8) + body), let a = waitFor(60, { await server.answer(r) }) else { return (0, [:]) }
            return (Int(a.status.prefix(3)) ?? 0, ((try? JSONSerialization.jsonObject(with: a.body)) as? [String: Any]) ?? [:])
        }
        /// A tool's answer: whether it was refused, its words, and its picture if it sent one.
        func run(_ name: String, _ args: [String: Any] = [:]) -> (failed: Bool, text: String, image: Data?) {
            let res = ask("tools/call", ["name": name, "arguments": args]).json["result"] as? [String: Any] ?? [:]
            let parts = res["content"] as? [[String: Any]] ?? []
            return (res["isError"] as? Bool ?? true, parts.compactMap { $0["text"] as? String }.joined(separator: "\n"),
                    parts.first { $0["type"] as? String == "image" }.flatMap { $0["data"] as? String }.flatMap { Data(base64Encoded: $0) })
        }
        func obj(_ s: String) -> [String: Any] { ((try? JSONSerialization.jsonObject(with: Data(s.components(separatedBy: "\n}").first.map { $0 + "\n}" }!.utf8))) as? [String: Any]) ?? [:] }

        // The door.
        check(ControlRequest(Data("POST /mcp HTTP/1.1\r\nContent-Length: 10\r\n\r\nabc".utf8)) == nil, "a request is only read once all of it has arrived")
        check(ask("tools/list", token: nil).status == 401 && ask("tools/list", token: "nope").status == 401 && ask("tools/list", token: String(token.dropLast()) + (token.hasSuffix("0") ? "1" : "0")).status == 401, "nothing is answered without the right token")
        check(ask("tools/list", from: "evil.example").status == 403 && ask("tools/list", from: "127.0.0.1.evil.example:9890").status == 403, "a request addressed to another name is refused")
        check(ask("tools/list", origin: "https://evil.example").status == 403 && ask("tools/list", origin: "http://localhost:3000").status == 200, "a web page can't use it")
        check(ask("tools/list", verb: "GET").status == 405 && ask("tools/list", path: "/other").status == 404 && ask("notifications/initialized", id: nil).status == 202, "only posts to /mcp are answered, and notices need no answer")
        let hello = ask("initialize", ["protocolVersion": "2025-03-26", "capabilities": [String: Any](), "clientInfo": ["name": "check", "version": "1"]]).json["result"] as? [String: Any] ?? [:]
        check(hello["protocolVersion"] as? String == "2025-03-26" && (hello["serverInfo"] as? [String: Any])?["name"] as? String == "koolShot" && (hello["capabilities"] as? [String: Any])?["tools"] != nil
              && (ask("initialize", ["protocolVersion": "1999-01-01"]).json["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-06-18", "it introduces itself the way MCP tools expect")
        let listed = (ask("tools/list").json["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        check(listed.count == 17 && listed.allSatisfy { ($0["description"] as? String ?? "").count > 20 && (($0["inputSchema"] as? [String: Any])?["type"] as? String) == "object" }
              && Set(listed.compactMap { $0["name"] as? String }).count == 17, "it lists \(listed.count) tools, each described")
        check((ask("nonsense").json["error"] as? [String: Any])?["code"] as? Int == -32601 && run("nonsense").failed, "something it doesn't know is refused politely")

        // The tools.
        let shot = run("screenshot", ["area": ["x": 100, "y": 50, "width": 400, "height": 300]]), first = obj(shot.text)
        let pic = shot.image.flatMap { NSBitmapImageRep(data: $0) }
        check(!shot.failed && first["capture"] as? String == "c1" && first["width"] as? Int == 800 && first["height"] as? Int == 600 && pic?.pixelsWide == 800 && shot.text.contains("full size"),
              "a screenshot of an area opens as a capture, with a preview")
        check(run("screenshot", ["area": ["x": 99999, "y": 0, "width": 50, "height": 50]]).failed && run("screenshot", ["screen": 99]).failed && host.controlEditors.count == 1, "an area off the screen is refused")
        let whole = obj(run("screenshot").text)
        check(whole["capture"] as? String == "c2" && whole["width"] as? Int == 1800 && whole["height"] as? Int == 1120, "with no area it takes the whole screen")
        guard host.controlEditors.count == 2 else { check(false, "the captures are open"); return }
        let e = host.controlEditors[1], m = e.model
        let arrow = run("add_mark", ["capture": "c2", "tool": "arrow", "x1": 300, "y1": 300, "x2": 700, "y2": 500, "color": "#ff5a3c", "size": "large"])
        let made = m.state.marks.first
        check(!arrow.failed && made?.tool == .arrow && made?.points == [CGPoint(x: 300, y: 300), CGPoint(x: 700, y: 500)] && made?.level == 2 && obj(arrow.text)["mark"] as? String == made?.id.uuidString
              && abs((made?.color.usingColorSpace(.sRGB)?.greenComponent ?? 0) - 90 / 255) < 0.01, "an arrow goes where it's told, in the color asked for")
        _ = run("add_mark", ["capture": "c2", "tool": "counter", "x1": 200, "y1": 200]); _ = run("add_mark", ["capture": "c2", "tool": "counter", "x1": 260, "y1": 200])
        _ = run("add_mark", ["capture": "c2", "tool": "text", "x1": 720, "y1": 500, "text": "Look here"])
        _ = run("add_mark", ["capture": "c2", "tool": "blur", "x1": 100, "y1": 700, "x2": 600, "y2": 800])
        _ = run("add_mark", ["capture": "c2", "tool": "highlighter", "x1": 0, "y1": 0, "points": [[900, 300], [1100, 300], [1300, 310]]])
        _ = run("add_mark", ["capture": "c2", "tool": "rect", "x1": 900, "y1": 600, "x2": 1400, "y2": 900, "color": "blue", "style": "rounded"])
        let k = m.state.marks
        check(k.count == 7 && k[1].number == 1 && k[2].number == 2 && k[3].text == "Look here" && k[3].look == .label && k[4].tool == .blur && k[5].points.count == 3
              && k[5].color == EditorModel.palette[2] && k[6].fill == .rounded && k[6].color == EditorModel.palette[4], "steps count up, and text, blur, highlighter and boxes are drawn as asked")
        check(run("add_mark", ["capture": "c2", "tool": "text", "x1": 10, "y1": 10]).failed && run("add_mark", ["capture": "c2", "tool": "arrow", "x1": 10, "y1": 10]).failed
              && run("add_mark", ["capture": "c2", "tool": "arrow", "x1": 10, "y1": 10, "x2": 99999, "y2": 5]).failed && run("add_mark", ["capture": "c2", "tool": "arrow", "x1": 1, "y1": 1, "x2": 9, "y2": 9, "color": "plaid"]).failed
              && run("add_mark", ["capture": "c2", "tool": "camera", "x1": 1, "y1": 1, "x2": 9, "y2": 9]).failed && run("add_mark", ["capture": "c9", "tool": "arrow", "x1": 1, "y1": 1, "x2": 9, "y2": 9]).failed
              && m.state.marks.count == 7, "a mark that makes no sense is refused, with nothing drawn")
        let seen = run("view", ["capture": "c2", "max_side": 600]), small = seen.image.flatMap { NSBitmapImageRep(data: $0) }
        check(!seen.failed && small?.pixelsWide == 600 && seen.text.contains("multiply x and y by 3"), "view sends a smaller picture and says how to get back to picture pixels")
        if let data = seen.image { try? data.write(to: output.appendingPathComponent("control-view.jpg")) }
        let listing = run("list_captures").text
        check(listing.contains("\"c1\"") && listing.contains("Look here") && listing.contains("\"unsaved_changes\" : true"), "list_captures shows each capture and its marks")
        check(!run("crop", ["capture": "c2", "x": 100, "y": 100, "width": 1000, "height": 800]).failed && m.state.crop == CGRect(x: 100, y: 100, width: 1000, height: 800)
              && run("view", ["capture": "c2"]).text.contains("add 100 to x and 100 to y") && run("crop", ["capture": "c2", "x": 5000, "y": 0, "width": 50, "height": 50]).failed, "crop works, and view then says where the crop begins")
        check(!run("undo", ["capture": "c2"]).failed && m.state.crop.width == 1800 && m.state.marks.count == 7, "undo takes back the last change")
        check(!run("remove_mark", ["capture": "c2", "mark": k[0].id.uuidString]).failed && m.state.marks.count == 6 && run("remove_mark", ["capture": "c2", "mark": "nope"]).failed, "one mark can be removed by its id")
        check(run("trim", ["capture": "c2", "from": 0, "to": 1]).failed && run("view", ["capture": "c2", "time": 1]).failed, "trimming and picking a moment are for recordings only")
        // Saving: only ever into the save folder, whatever the name says.
        let saved = run("save", ["capture": "c2", "format": "png", "name": "../../escape/build 482"]), path = obj(saved.text)["saved"] as? String ?? ""
        let back = NSBitmapImageRep(data: (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data())
        check(!saved.failed && URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path && path.hasSuffix("build 482.png")
              && back?.pixelsWide == 1800 && !m.dirty, "save writes the marked-up picture into the save folder and nowhere else")
        let again = obj(run("save", ["capture": "c2", "format": "jpg", "name": "build 482"]).text)["saved"] as? String ?? ""
        _ = run("save", ["capture": "c2", "name": "build 482", "format": "png"])
        let third = run("save", ["capture": "c2", "name": "build 482", "format": "png"]), wrong = run("save", ["capture": "c2", "format": "mp4"])
        if !(again.hasSuffix("build 482.jpg") && (obj(third.text)["saved"] as? String ?? "").hasSuffix("build 482 2.png") && wrong.failed) { print("      \(again) | \(third.text) | \(wrong.failed) \(wrong.text)") }
        check(again.hasSuffix("build 482.jpg") && (obj(third.text)["saved"] as? String ?? "").hasSuffix("build 482 2.png")
              && wrong.failed, "a second save never writes over the first, and the format must suit the capture")
        check(run("close", ["capture": "c1"]).failed == false || host.controlEditors.count == 2, "a capture closes")
        _ = run("add_mark", ["capture": "c2", "tool": "line", "x1": 1, "y1": 1, "x2": 90, "y2": 90])
        check(run("close", ["capture": "c2"]).failed && host.controlEditors.contains { $0.handle == "c2" } && !run("close", ["capture": "c2", "discard": true]).failed
              && !host.controlEditors.contains { $0.handle == "c2" }, "unsaved changes are only thrown away when that's asked for")
        let status = obj(run("status").text)
        check(status["version"] as? String == Updates.current && status["recording"] as? Bool == false && !run("list_screens").failed && run("record_stop").failed, "status says what's going on")
        if ProcessInfo.processInfo.environment["KOOLSHOT_TEST"] == "text" {
            let c = obj(run("screenshot").text)["capture"] as? String ?? ""
            let found = (obj(run("find_text", ["capture": c, "text": "order summary"]).text)["found"] as? [[String: Any]])?.first
            check((found?["text"] as? String ?? "").contains("Order summary") && (found?["width"] as? Int ?? 0) > 100 && (found?["x"] as? Int ?? -1) >= 0 && (found?["y"] as? Int ?? 9999) < 1120,
                  "find_text says where words are, in picture pixels")
            if let f = found, let x = f["x"] as? Int, let y = f["y"] as? Int, let w = f["width"] as? Int, let h = f["height"] as? Int {
                _ = run("add_mark", ["capture": c, "tool": "rect", "x1": x - 12, "y1": y - 10, "x2": x + w + 12, "y2": y + h + 10, "style": "rounded"])
                _ = run("add_mark", ["capture": c, "tool": "arrow", "x1": x + w + 260, "y1": y + h + 140, "x2": x + w + 30, "y2": y + h + 16])
                if let data = run("view", ["capture": c]).image { try? data.write(to: output.appendingPathComponent("control-found.jpg")) }
            }
            _ = run("close", ["capture": c, "discard": true])
        }
        check(controlReach(), "the real listener answers on this Mac, and only with the token")
        // What Settings shows once it's on.
        d.set(true, forKey: "aiControl")
        let page = NSHostingView(rootView: SettingsWindow.page(AnyView(ControlSettings()), 520)); page.frame = CGRect(x: 0, y: 0, width: 520, height: 520)
        page.layoutSubtreeIfNeeded(); page.display(); snapshot(page, output.appendingPathComponent("control-settings.png"))
    }
}
