import AppKit

/// Asks the koolShot site for the newest version number and says when there's a newer one. It never downloads or installs anything itself.
@MainActor
enum Updates {
    static let feed = URL(string: "https://koolshot.pages.dev/version.json")!
    /// Where the download buttons are. Fixed here, so nothing the site sends can point people elsewhere.
    static let page = URL(string: "https://koolshot.app/#get")!
    static let site = URL(string: "https://koolshot.app")!
    /// What people are sent when koolShot is shared. The store edition has nothing to share until it has a page there.
    static let home: URL? = Store.edition ? Store.page : site
    /// What goes out when someone shares koolShot: a line about it, and the link.
    static let shareItems: [Any] = ["koolShot: a free Mac app for screenshots and screen recordings you can mark up right away."] + (home.map { [$0] } ?? [])
    static func copyLink() { guard let home else { return }; let p = NSPasteboard.general; p.clearContents(); p.setString(home.absoluteString, forType: .string) }
    static let donate = URL(string: "https://koolshot.app/#donate")!
    struct Latest: Decodable, Equatable {
        let version: String
        var notes: String?, tour: Film?
        init(version: String, notes: String? = nil, tour: Film? = nil) { self.version = version; self.notes = notes; self.tour = tour }
        enum Keys: String, CodingKey { case version, notes, tour }
        /// A mistake in the film's details must never break the update check.
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: Keys.self)
            version = try c.decode(String.self, forKey: .version)
            notes = try? c.decodeIfPresent(String.self, forKey: .notes)
            tour = try? c.decodeIfPresent(Film.self, forKey: .tour)
        }
    }
    /// The how-to film for the tour's first page. It is kept on the web, so every version shows the current one.
    struct Film: Decodable, Equatable {
        let video: URL
        var poster: URL?, length: String?
        /// Only a film or picture file at a secure web address is ever opened.
        var usable: Bool {
            func ok(_ u: URL, _ kinds: [String]) -> Bool { u.scheme == "https" && u.host?.isEmpty == false && kinds.contains(u.pathExtension.lowercased()) }
            return ok(video, ["mp4", "mov", "m4v"]) && (poster.map { ok($0, ["jpg", "jpeg", "png"]) } ?? true) && (length?.count ?? 0) <= 8
        }
    }

    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    /// A copy from the Mac App Store is updated by the store, so it leaves this alone.
    static var available: Bool { !Store.edition && !(Bundle.main.appStoreReceiptURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false) }
    static var automatic: Bool { Prefs.defaults.object(forKey: "checkForUpdates") as? Bool ?? true }

    /// Compares the numbers part by part, so 1.10 is newer than 1.9. Anything that isn't a number counts as 0.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }
    nonisolated static func read(_ data: Data) throws -> Latest {
        var l = try JSONDecoder().decode(Latest.self, from: data)
        guard l.version.first?.isNumber == true, l.version.count <= 20 else { throw URLError(.cannotParseResponse) }
        if l.tour?.usable != true { l.tour = nil }
        return l
    }
    /// Sends nothing but the request itself: no cookies, no stored data, no details of this Mac.
    nonisolated static func fetch() async throws -> Latest {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10; c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCache = nil
        let (data, response) = try await URLSession(configuration: c).data(from: feed)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 10_000 else { throw URLError(.badServerResponse) }
        return try read(data)
    }

    /// From the menu: always says what it found. Quietly: speaks up only for a version it hasn't offered before.
    static func check(quietly: Bool) {
        Task {
            do {
                let latest = try await fetch()
                Prefs.defaults.set(Date(), forKey: "lastUpdateCheck")
                guard isNewer(latest.version, than: current) else { if !quietly { say("koolShot is up to date", "Version \(current) is the newest.") }; return }
                if quietly, Prefs.defaults.string(forKey: "offeredVersion") == latest.version { return }
                Prefs.defaults.set(latest.version, forKey: "offeredVersion")
                NSApp.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.messageText = "koolShot \(latest.version) is available"
                a.informativeText = "You have \(current)." + (latest.notes.map { "\n\n" + String($0.prefix(400)) } ?? "")
                a.addButton(withTitle: "Download"); a.addButton(withTitle: "Later")
                if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(page) }
            } catch {
                if !quietly { say("koolShot couldn't check for updates", "\(error.localizedDescription)\n\nYou can also look at koolshot.app.") }
            }
        }
    }
    static func say(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title; a.informativeText = text
        a.runModal()
    }
    static func isDue(now: Date = Date()) -> Bool {
        guard available, automatic else { return false }
        return (Prefs.defaults.object(forKey: "lastUpdateCheck") as? Date).map { now.timeIntervalSince($0) > 86_400 } ?? true
    }
    /// Once a day at most, for as long as koolShot stays open.
    static func startChecking() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { if isDue() { check(quietly: true) } }
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in MainActor.assumeIsolated { if isDue() { check(quietly: true) } } }
    }
}
