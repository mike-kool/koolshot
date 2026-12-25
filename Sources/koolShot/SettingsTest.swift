#if !STORE || CHECKS
import AppKit
import SwiftUI

extension SelfTest {
    /// Changes settings in a store of their own and saves into a scratch folder, never the real ones.
    static func settingsChecks(_ output: URL) {
        let fm = FileManager.default, suite = "koolShot.settings.\(UUID().uuidString)"
        let was = Prefs.defaults
        Prefs.defaults = UserDefaults(suiteName: suite)!
        let mine = output.appendingPathComponent("my shots"), films = output.appendingPathComponent("my films")
        defer { try? Prefs.screenshots.choose(nil); try? Prefs.recordings.choose(nil); Prefs.defaults.removePersistentDomain(forName: suite); Prefs.defaults = was; [mine, films].forEach { try? fm.removeItem(at: $0) } }
        for f in [mine, films] { try? fm.removeItem(at: f); try? fm.createDirectory(at: f, withIntermediateDirectories: true) }
        func same(_ a: URL, _ b: URL) -> Bool { a.resolvingSymlinksInPath().path == b.resolvingSymlinksInPath().path }

        check(Prefs.folder(video: false).url == Prefs.standardFolder && Prefs.folder(video: true).url == Prefs.standardFolder, "files go to Pictures until a folder is chosen")
        // Outside the sandbox, macOS refuses these bookmarks to a translated Intel program. The sandboxed app gets them: scripts/sandboxtest.sh intel checks that.
        var refused = false
        do { try Prefs.screenshots.choose(mine) } catch {
            #if arch(x86_64)
            refused = true
            #endif
            print("      choosing a folder: \(error)")
        }
        func folders(_ ok: Bool, _ what: String) { if refused { print("skip  \(what)") } else { check(ok, what) } }
        folders(same(Prefs.folder(video: false).url, mine) && same(Prefs.folder(video: true).url, mine), "recordings follow the screenshots folder")
        try? Prefs.recordings.choose(films)
        folders(same(Prefs.folder(video: true).url, films) && same(Prefs.folder(video: false).url, mine), "recordings can have their own folder")
        folders(SaveFolder("saveFolderBookmark").url.map { same($0, mine) } == true, "the folder is remembered after a restart")

        // The real Save, with JPEG and closing turned on.
        Prefs.defaults.set("jpeg", forKey: "imageFormat"); Prefs.defaults.set(true, forKey: "closeAfterSaving")
        let e = EditorWindowController(image: sample(), scale: 2, screen: nil)
        var closed = false
        e.onClose = { _ in closed = true }
        e.model.markUnsaved(); e.saveImage(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let files = (try? fm.contentsOfDirectory(at: mine, includingPropertiesForKeys: nil)) ?? []
        let rep = files.first.flatMap { try? Data(contentsOf: $0) }.flatMap { NSBitmapImageRep(data: $0) }
        folders(files.count == 1 && files[0].pathExtension == "jpg" && rep?.pixelsWide == 1800 && rep?.size.width == 900, "Save uses the chosen folder and file type")
        check(closed, "the editor closes after saving when asked to")
        let e2 = EditorWindowController(image: sample(), scale: 2, screen: nil)
        var closed2 = false
        e2.onClose = { _ in closed2 = true }
        e2.model.markUnsaved(); e2.model.onCopy()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(!closed2, "copying leaves the editor open unless asked to close it")
        Prefs.defaults.set(true, forKey: "closeAfterCopying")
        e2.model.markUnsaved(); e2.model.onCopy()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(closed2 && EditorModel.pasteboard.data(forType: .png) != nil, "the editor closes after copying when asked to")
        Prefs.defaults.removeObject(forKey: "closeAfterCopying")
        let clear = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        check(clear.jpeg(scale: 1).flatMap { NSBitmapImageRep(data: $0) }?.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB).map { $0.redComponent > 0.98 } == true, "see-through corners come out white in a JPEG")

        try? fm.removeItem(at: films)
        let gone = Prefs.folder(video: true)
        folders(gone.missing && gone.url == Prefs.standardFolder, "a folder that's gone is noticed")

        check(HotKeyCenter.stored(.area) == CaptureAction.area.standard, "hotkeys start as standard")
        HotKeyCenter.store(nil, for: .area); check(HotKeyCenter.stored(.area) == nil, "a hotkey can be turned off, and stays off")
        let k = HotKey(keyCode: 0, modifiers: 256, label: "A")
        HotKeyCenter.store(k, for: .area); check(HotKeyCenter.stored(.area) == k, "a changed hotkey is remembered")
        check(Prefs.showPointer && Prefs.framesPerSecond == 30, "recordings start with the pointer shown at 30 frames a second")
        Prefs.defaults.set(false, forKey: "recordPointer"); Prefs.defaults.set(60, forKey: "recordRate")
        check(!Prefs.showPointer && Prefs.framesPerSecond == 60, "recording choices are used")

        check(Updates.isNewer("1.10.0", than: "1.9.2") && Updates.isNewer("2.0", than: "1.99.9") && Updates.isNewer("1.1.1", than: "1.1") && !Updates.isNewer("1.1.0", than: "1.1") && !Updates.isNewer("1.0.9", than: "1.1.0"), "version numbers are compared part by part")
        check((try? Updates.read(Data(#"{"version":"1.2.0","notes":"New things"}"#.utf8))) == Updates.Latest(version: "1.2.0", notes: "New things") && (try? Updates.read(Data(#"{"version":"<b>"}"#.utf8))) == nil && (try? Updates.read(Data("oops".utf8))) == nil, "the site's version file is read, and nonsense is refused")
        if Store.edition {
            check(!Updates.available && !Updates.isDue(), "the store edition never checks for updates itself")
        } else {
        check(Updates.automatic && Updates.isDue(), "the daily update check is on to begin with, and due")
        Prefs.defaults.set(Date(), forKey: "lastUpdateCheck"); check(!Updates.isDue() && Updates.isDue(now: Date().addingTimeInterval(90_000)), "it checks once a day at most")
        }
        Prefs.defaults.set(false, forKey: "checkForUpdates"); check(!Updates.isDue(now: Date().addingTimeInterval(90_000)), "the daily check can be turned off")
        Prefs.defaults.removeObject(forKey: "checkForUpdates")
        check(Welcome.isDue, "the tour is due the first time")
        Welcome.markShown(); check(!Welcome.isDue, "the tour doesn't come back by itself")
        Welcome.folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Resources")
        check(["tour-poster.jpg"].allSatisfy { Welcome.file($0) != nil } && Welcome.pages.allSatisfy { $0.picture.map { Welcome.file($0) != nil } ?? true }, "the tour's film and pictures are there")
        let tw = Welcome.make(onTry: {}, onSettings: {}), tour = (tw.contentViewController as! NSHostingController<WelcomeView>).rootView.tour
        for i in Welcome.pages.indices {
            tour.page = i
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            snapshot(tw.contentView!, output.appendingPathComponent("tour-\(i + 1).png"))
        }
        check(tw.contentLayoutRect.size == Welcome.size, "the tour opens at its size on every page")
        tour.page = 0; tour.play(); check(tour.player == nil, "with no film on the site, nothing plays")
        let feed = #"{"version":"1.2.0","tour":{"video":"https://media.example.com/koolshot/howto.mp4","poster":"https://media.example.com/koolshot/howto.jpg","length":"1:45"}}"#
        let told = try? Updates.read(Data(feed.utf8))
        check(told?.tour?.video.lastPathComponent == "howto.mp4" && told?.tour?.length == "1:45", "the site says where the how-to film is")
        check((try? Updates.read(Data(#"{"version":"1.2.0","tour":{"video":"http://media.example.com/howto.mp4"}}"#.utf8)))?.tour == nil
              && (try? Updates.read(Data(#"{"version":"1.2.0","tour":{"video":"https://media.example.com/howto.html"}}"#.utf8)))?.tour == nil
              && (try? Updates.read(Data(#"{"version":"1.2.0","tour":{"video":"file:///etc/howto.mp4"}}"#.utf8)))?.tour == nil, "only a film at a secure web address is accepted")
        tour.film = Updates.Film(video: URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build/v/camera-saved.mp4"), length: "1:45")
        RunLoop.main.run(until: Date().addingTimeInterval(0.15)); snapshot(tw.contentView!, output.appendingPathComponent("tour-film.png"))
        tour.play(); check(tour.player != nil, "the tour's film starts when asked")
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        tour.page = 1; check(tour.player == nil, "the film stops when the page changes")
        tw.close(); Welcome.folder = nil

        let w = SettingsWindow.make(), c = w.contentViewController as! NSTabViewController
        for (i, t) in SettingsWindow.tabs.enumerated() {
            c.selectedTabViewItemIndex = i
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            snapshot(w.contentView!.superview!, output.appendingPathComponent("settings-\(t.title.lowercased()).png"))
            check(w.contentLayoutRect.size == CGSize(width: SettingsWindow.size.width, height: SettingsWindow.height(i)) && w.title == t.title, "the \(t.title) tab opens")
        }
    }
}
#endif
