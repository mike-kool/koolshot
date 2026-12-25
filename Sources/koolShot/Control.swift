import AppKit
import Network
import SwiftUI

/// AI control: lets an AI tool on this Mac (Claude, or anything else that speaks MCP) drive koolShot.
/// It is off until it's switched on in Settings, listens only on this Mac (127.0.0.1), and every request needs the token.
/// Nothing here goes online: there is no server anywhere else.
enum ControlFeature { static let included = true }

@MainActor
enum ControlPrefs {
    static let standardPort = 9890
    static var on: Bool {
        get { ControlFeature.included && Prefs.defaults.bool(forKey: "aiControl") }
        set { Prefs.defaults.set(newValue, forKey: "aiControl") }
    }
    static var port: Int {
        get { let p = Prefs.defaults.integer(forKey: "aiControlPort"); return (1024...65535).contains(p) ? p : standardPort }
        set { Prefs.defaults.set(newValue, forKey: "aiControlPort") }
    }
    static var held: String?
    /// The secret an AI tool must send with every request. Made the first time it's needed, and kept in the Keychain.
    static var token: String {
        if let held { return held }
        if let t = Secrets.get(.control), t.count >= 32 { held = t; return t }
        return renew()
    }
    /// A new token: anything set up with the old one stops working.
    @discardableResult static func renew() -> String {
        var b = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        let t = b.map { String(format: "%02x", $0) }.joined()
        Secrets.set(t, for: .control)
        held = t
        return t
    }
    static var address: String { "http://127.0.0.1:\(port)/mcp" }
    /// What to paste into Terminal to connect Claude Code.
    static var claudeCommand: String { "claude mcp add --transport http koolshot \(address) --header \"Authorization: Bearer \(token)\"" }
    /// The same connection for tools that take a settings file.
    static var json: String {
        """
        {
          "mcpServers": {
            "koolshot": { "type": "http", "url": "\(address)", "headers": { "Authorization": "Bearer \(token)" } }
          }
        }
        """
    }
}

extension Secrets.Key { static let control = Secrets.Key(rawValue: "control") }

/// One request off the wire.
struct ControlRequest {
    var method = "", path = "", headers: [String: String] = [:], body = Data()
    /// Nil until the whole request has arrived.
    init?(_ d: Data) {
        guard let end = d.range(of: Data("\r\n\r\n".utf8)), let head = String(data: d[d.startIndex..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n"), first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        method = String(first[0]); path = String(first[1])
        for l in lines.dropFirst() {
            guard let c = l.firstIndex(of: ":") else { continue }
            headers[l[..<c].lowercased()] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "") ?? 0
        guard length >= 0, d.count - end.upperBound >= length else { return nil }
        body = d.subdata(in: end.upperBound..<(end.upperBound + length))
    }
}

@MainActor
final class ControlServer: ObservableObject {
    static let shared = ControlServer()
    /// What Settings shows under the switch.
    @Published private(set) var note = ""
    @Published private(set) var listening = false
    /// When an AI tool last asked for something, for Settings.
    @Published private(set) var lastUse: Date?
    private var listener: NWListener?
    /// The port it's really on, once it's listening.
    private(set) var port: Int?
    let tools = ControlTools()
    func stop() { listener?.cancel(); listener = nil; listening = false; port = nil; note = "" }

    /// Starts or stops listening, to match the switch in Settings.
    func apply() {
        stop()
        guard ControlPrefs.on else { return }
        start(ControlPrefs.port)
    }
    func start(_ port: Int) {
        guard let p = NWEndpoint.Port(rawValue: UInt16(port)) else { note = "That port can't be used."; return }
        let params = NWParameters.tcp
        // This Mac only: other computers on the network can't reach it.
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: p)
        params.allowLocalEndpointReuse = true
        do {
            let l = try NWListener(using: params)
            l.stateUpdateHandler = { [weak self] s in
                Task { @MainActor in
                    guard let self, self.listener === l else { return }
                    switch s {
                    case .ready: self.port = l.port.map { Int($0.rawValue) }; self.listening = true; self.note = "Listening on this Mac only, at \(ControlPrefs.address)"
                    case .failed(let e), .waiting(let e):
                        self.listening = false
                        self.note = "\(e)".contains("48") || "\(e)".lowercased().contains("in use") ? "Port \(port) is being used by something else. Choose another port." : "Couldn't start listening: \(e.localizedDescription)"
                    default: break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] c in Task { @MainActor in c.start(queue: .main); self?.read(c, Data()) } }
            l.start(queue: .main)
            listener = l
        } catch { note = "Couldn't start listening: \(error.localizedDescription)" }
    }

    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self else { c.cancel(); return }
                var buf = had
                if let data { buf.append(data) }
                if let r = ControlRequest(buf) {
                    let (status, headers, body) = await self.answer(r)
                    self.send(c, status, headers, body)
                } else if error != nil || done || buf.count > 8_000_000 { c.cancel() } else { self.read(c, buf) }
            }
        }
    }
    private func send(_ c: NWConnection, _ status: String, _ headers: [String: String], _ body: Data) {
        var head = "HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        for (k, v) in headers { head += "\(k): \(v)\r\n" }
        c.send(content: Data((head + "\r\n").utf8) + body, completion: .contentProcessed { _ in c.cancel() })
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
    private static func local(_ host: String) -> Bool {
        let h = host.lowercased()
        return ["127.0.0.1", "localhost"].contains { h == $0 || h.hasPrefix($0 + ":") }
    }

    /// Answers one request. Also what the checks call, so no network is needed to test it.
    func answer(_ r: ControlRequest) async -> (status: String, headers: [String: String], body: Data) {
        func plain(_ status: String, _ text: String, _ more: [String: String] = [:]) -> (String, [String: String], Data) {
            (status, ["Content-Type": "text/plain; charset=utf-8"].merging(more) { $1 }, Data(text.utf8))
        }
        guard r.path == "/mcp" || r.path.hasPrefix("/mcp?") else { return plain("404 Not Found", "koolShot's AI control is at /mcp") }
        // A web page must never be able to reach this, even one that tricks the browser about where it's sending.
        guard Self.local(r.headers["host"] ?? "") else { return plain("403 Forbidden", "Only this Mac can use koolShot's AI control.") }
        if let o = r.headers["origin"], !o.isEmpty, !(URL(string: o)?.host.map(Self.local) ?? false) { return plain("403 Forbidden", "Web pages can't use koolShot's AI control.") }
        let sent = r.headers["authorization"] ?? ""
        guard sent.lowercased().hasPrefix("bearer "), Self.same(String(sent.dropFirst(7)).trimmingCharacters(in: .whitespaces), ControlPrefs.token) else {
            return plain("401 Unauthorized", "The token is missing or wrong. Copy the connection again from koolShot's Settings, under AI Control.", ["WWW-Authenticate": "Bearer"])
        }
        guard r.method == "POST" else { return plain("405 Method Not Allowed", "Send a POST.", ["Allow": "POST"]) }
        guard let msg = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any], let method = msg["method"] as? String else {
            return reply(nil, error: (-32700, "That wasn't a JSON-RPC request."))
        }
        // A notice with nothing to answer.
        guard let id = msg["id"], !(id is NSNull) else { return ("202 Accepted", [:], Data()) }
        lastUse = Date()
        let params = msg["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let known = ["2025-06-18", "2025-03-26", "2024-11-05"], asked = params["protocolVersion"] as? String ?? ""
            return reply(id, result: ["protocolVersion": known.contains(asked) ? asked : known[0], "capabilities": ["tools": [String: Any]()],
                                      "serverInfo": ["name": "koolShot", "title": "koolShot", "version": Updates.current], "instructions": ControlTools.guide])
        case "ping": return reply(id, result: [String: Any]())
        case "tools/list": return reply(id, result: ["tools": ControlTools.list])
        case "tools/call":
            guard let name = params["name"] as? String else { return reply(id, error: (-32602, "Which tool?")) }
            do { return reply(id, result: ["content": try await tools.call(name, params["arguments"] as? [String: Any] ?? [:]), "isError": false]) }
            catch let p as ControlTools.Problem { return reply(id, result: ["content": [["type": "text", "text": p.text]], "isError": true]) }
            catch { return reply(id, result: ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]) }
        default: return reply(id, error: (-32601, "koolShot doesn't know \(method)."))
        }
    }
    private func reply(_ id: Any?, result: Any? = nil, error: (Int, String)? = nil) -> (String, [String: String], Data) {
        var o: [String: Any] = ["jsonrpc": "2.0", "id": id ?? NSNull()]
        if let error { o["error"] = ["code": error.0, "message": error.1] } else { o["result"] = result ?? [String: Any]() }
        return ("200 OK", ["Content-Type": "application/json"], (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8))
    }
}

/// The AI Control tab in Settings. Kept apart from everything else, and off until it's switched on.
struct ControlSettings: View {
    @AppStorage("aiControl", store: Prefs.defaults) private var on = false
    @ObservedObject private var server = ControlServer.shared
    @State private var port = String(ControlPrefs.port)
    @State private var copied = ""
    @State private var asking = false

    private func copy(_ s: String, _ what: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        copied = what
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { if copied == what { copied = "" } }
    }
    var body: some View {
        Form {
            Section {
                Label("AI control lets an AI tool on this Mac, such as Claude, take screenshots and recordings with koolShot, mark them up and save them. It's off unless you turn it on here.", systemImage: "wand.and.stars")
                    .font(.system(size: 12.5)).foregroundStyle(.primary)
                Toggle("Let AI tools on this Mac control koolShot", isOn: $on)
                    .onChange(of: on) { _ in ControlServer.shared.apply() }
                if on, !server.note.isEmpty {
                    Label(server.note, systemImage: server.listening ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 12)).foregroundStyle(server.listening ? Color.green : Color.orange)
                }
            } footer: {
                Text("It stays on this Mac: there's no account and no server online, and other computers can't reach it. A tool needs the token below, so only tools you connect yourself can use it. A connected tool can see what's on your screen through koolShot, so connect only tools you trust.")
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            if on {
                Section("Connect a tool") {
                    HStack {
                        Button("Copy Command for Claude Code") { copy(ControlPrefs.claudeCommand, "Paste it into Terminal, then start a new Claude Code session.") }
                        Button("Copy Settings for Other Tools") { copy(ControlPrefs.json, "Paste it into the tool's MCP settings file.") }
                    }
                    HStack {
                        Button("Copy Address") { copy(ControlPrefs.address, "Address copied.") }
                        Button("Copy Token") { copy(ControlPrefs.token, "Token copied. Treat it like a password.") }
                    }
                    if !copied.isEmpty { Text(copied).font(.system(size: 12)).foregroundStyle(.secondary) }
                    if let t = server.lastUse { Text("Last used \(t.formatted(date: .omitted, time: .standard)).").font(.system(size: 12)).foregroundStyle(.secondary) }
                }
                Section {
                    HStack {
                        Text("Port")
                        TextField("", text: $port).frame(width: 80).multilineTextAlignment(.trailing)
                            .onSubmit {
                                if let p = Int(port), (1024...65535).contains(p) { ControlPrefs.port = p; ControlServer.shared.apply() } else { port = String(ControlPrefs.port) }
                            }
                        Spacer()
                        Button("New Token…") { asking = true }
                    }
                } footer: { Text("A new token disconnects every tool until you connect it again.").multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }
                .confirmationDialog("Make a new token?", isPresented: $asking) {
                    Button("Make a New Token") { ControlPrefs.renew(); copied = "New token made. Connect your tools again." }
                } message: { Text("Tools you've connected stop working until you copy the connection to them again.") }
            }
        }
    }
}
