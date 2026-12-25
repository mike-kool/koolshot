import AppKit
import Darwin

// What the signal handler needs, ready before anything goes wrong: it may not allocate or call into Swift's runtime.
private var crashFile: Int32 = -1
private var crashHead: UnsafeMutablePointer<CChar>? = nil
private var crashHeadLength = 0
private var crashFrames = [UnsafeMutableRawPointer?](repeating: nil, count: 64)

private func crashWrite(_ s: StaticString) { _ = write(crashFile, s.utf8Start, s.utf8CodeUnitCount) }
private func crashHandler(_ sig: Int32) {
    if crashFile >= 0 {
        if let h = crashHead { _ = write(crashFile, h, crashHeadLength) }
        switch sig {
        case SIGTRAP: crashWrite("Stopped by: a failed check (SIGTRAP)\n")
        case SIGSEGV: crashWrite("Stopped by: a bad memory address (SIGSEGV)\n")
        case SIGBUS: crashWrite("Stopped by: a bad memory address (SIGBUS)\n")
        case SIGILL: crashWrite("Stopped by: an illegal instruction (SIGILL)\n")
        case SIGFPE: crashWrite("Stopped by: arithmetic (SIGFPE)\n")
        default: crashWrite("Stopped by: abort (SIGABRT)\n")
        }
        crashWrite("Where:\n")
        let n = crashFrames.withUnsafeMutableBufferPointer { backtrace($0.baseAddress, 64) }
        crashFrames.withUnsafeMutableBufferPointer { backtrace_symbols_fd($0.baseAddress, n, crashFile) }
        close(crashFile); crashFile = -1
    }
    signal(sig, SIG_DFL)
    raise(sig)
}

/// If koolShot stops unexpectedly, a short note of where is left in its own folder. The next time it opens, it asks
/// whether to send that note to the developer. Nothing is ever sent without a click on Send.
@MainActor
enum Crash {
    static let address = URL(string: "https://koolshot.app/crash")!
    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("koolShot") }
    static var asks: Bool { get { Prefs.defaults.object(forKey: "crashAsk") as? Bool ?? true } set { Prefs.defaults.set(newValue, forKey: "crashAsk") } }

    /// The first lines of every report. Nothing in it says who or where the person is.
    static func head() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let chip = "Apple silicon"
        #else
        let chip = "Intel"
        #endif
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        // The slide lets the developer turn the addresses below into line numbers.
        return "koolShot \(Updates.current) (\(build))\nmacOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion), \(chip)\nSlide: \(String(_dyld_get_image_vmaddr_slide(0), radix: 16))\n"
    }
    /// Starts watching, and returns what the last run left behind, if it stopped unexpectedly.
    @discardableResult static func install(at file: URL) -> String? {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let last = (try? String(contentsOf: file, encoding: .utf8)).flatMap { $0.count >= 20 ? String($0.prefix(16000)) : nil }
        crashFile = open(file.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        let h = head()
        crashHead = strdup(h); crashHeadLength = h.utf8.count
        NSSetUncaughtExceptionHandler { e in
            // An exception has a name and a reason worth keeping; the abort that follows adds the rest.
            guard crashFile >= 0 else { return }
            let t = "Exception: \(e.name.rawValue): \((e.reason ?? "").prefix(300))\n" + e.callStackSymbols.prefix(40).joined(separator: "\n") + "\n"
            t.withCString { _ = write(crashFile, $0, strlen($0)) }
        }
        for s in [SIGTRAP, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT] { signal(s, crashHandler) }
        return last
    }
    /// Home folder names are the one personal thing a report could carry: they're taken out.
    static func tidy(_ report: String) -> String {
        report.replacingOccurrences(of: #"/Users/[^/\s]+"#, with: "/Users/…", options: .regularExpression)
    }
    static func request(_ report: String) -> URLRequest {
        var r = URLRequest(url: address)
        r.httpMethod = "POST"; r.timeoutInterval = 15
        r.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(tidy(report).prefix(16000).utf8)
        return r
    }
    nonisolated static func send(_ r: URLRequest) async -> Bool {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCache = nil
        guard let (_, response) = try? await URLSession(configuration: c).data(for: r) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
    /// The question, with the whole report in view.
    static func alert(_ report: String) -> NSAlert {
        let a = NSAlert()
        a.messageText = "koolShot quit unexpectedly last time"
        a.informativeText = "Send a crash report to help fix it? This is everything that would be sent: the versions of koolShot and macOS, and where inside koolShot it stopped. Nothing about you, your files or your screen."
        a.addButton(withTitle: "Send Report"); a.addButton(withTitle: "Don’t Send")
        a.showsSuppressionButton = true; a.suppressionButton?.title = "Don’t ask again"
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 440, height: 150))
        scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false; text.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular); text.string = tidy(report)
        text.autoresizingMask = [.width]; text.textContainerInset = CGSize(width: 4, height: 6)
        text.setAccessibilityLabel("Crash report")
        scroll.documentView = text
        a.accessoryView = scroll
        return a
    }
    /// At launch: watch for trouble, and ask about last time's if there was any.
    static func start() {
        guard let report = install(at: folder.appendingPathComponent("crash.txt")), asks else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            NSApp.activate(ignoringOtherApps: true)
            let a = alert(report), answer = a.runModal()
            if a.suppressionButton?.state == .on { asks = false }
            guard answer == .alertFirstButtonReturn else { return }
            Task { if await send(request(report)) == false { Updates.say("The report couldn’t be sent", "Check your connection. koolShot won’t try again by itself.") } }
        }
    }
}
