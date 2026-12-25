import AppKit
import AVKit
import SwiftUI

/// The tour that opens the first time koolShot runs, and from the menu after that: where things are and how to use them.
@MainActor
enum Welcome {
    static let size = CGSize(width: 840, height: 580)
    /// Tests point this at the project's Resources folder; the app finds the files inside itself.
    static var folder: URL?
    static func file(_ name: String) -> URL? {
        guard let folder else { return Bundle.main.url(forResource: name, withExtension: nil) }
        let u = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    /// True until the tour has been shown once.
    static var isDue: Bool { !Prefs.defaults.bool(forKey: "welcomeShown") }
    static func markShown() { Prefs.defaults.set(true, forKey: "welcomeShown") }

    /// One highlighted part of a picture, as fractions of its width and height.
    enum Corner { case left, right, topRight }
    /// The number sits where it hides nothing: at the left or right end of the box, or on its top edge.
    struct Spot { let box: CGRect, text: String; var tag: Corner = .left }
    struct Page {
        let title: String, lead: String
        var picture: String? = nil, spots: [Spot] = [], notes: [String] = []
    }
    static let pages: [Page] = [
        Page(title: "Welcome to koolShot", lead: "Capture the screen, mark it up, and save or copy it. Here's a short tour of where everything is."),
        Page(title: "Capture", lead: "Use a hotkey from anywhere, or click the koolShot icon in the menu bar at the top of your screen.",
             notes: ["Drag over an area, or click a window. The tip of the arrow on the k pointer is the exact spot.",
                     "The editor opens the moment you let go. To resize or move the area first, turn that on in Settings, under General.",
                     "The first time, macOS asks you to let koolShot see the screen. Turn it on in System Settings, then capture again."]),
        Page(title: "Mark up", lead: "Every capture opens here. Nothing is saved until you press Save.", picture: "tour-editor.png",
             spots: [Spot(box: CGRect(x: 0.010, y: 0.007, width: 0.692, height: 0.050), text: "Tools: arrow, line, box, circle, free drawing, highlighter, text, numbered steps, blur, spotlight, magnifier, ruler and splat.", tag: .right),
                     Spot(box: CGRect(x: 0.010, y: 0.070, width: 0.605, height: 0.046), text: "Colour, thickness and style for the tool you're using, then undo and redo.", tag: .right),
                     Spot(box: CGRect(x: 0.790, y: 0.008, width: 0.135, height: 0.047), text: "The size the picture is saved at."),
                     Spot(box: CGRect(x: 0.853, y: 0.073, width: 0.140, height: 0.040), text: "Copy puts it on the clipboard. Save writes the file.")],
             notes: ["Click anything you've drawn to move, resize or rotate it.",
                     "The crossed-out eye finds and blurs email addresses, keys and long numbers. Share sends the picture to Messages, Mail or AirDrop."]),
        Page(title: "Record", lead: "Choose an area, then press the Record button when you're ready. Press it again to stop.", picture: "tour-recording.png",
             spots: [Spot(box: CGRect(x: 0.118, y: 0.779, width: 0.773, height: 0.036), text: "Drag the ends of the bar to trim the start and end."),
                     Spot(box: CGRect(x: 0.006, y: 0.860, width: 0.988, height: 0.084), text: "Computer sound and the microphone are separate. Mute, trim or change the volume of each.", tag: .topRight),
                     Spot(box: CGRect(x: 0.788, y: 0.948, width: 0.204, height: 0.046), text: "Save Video asks for the format (MP4, MOV, GIF and more) and how small to make it.")],
             notes: ["Before you press Record, drag the handles on the red outline to resize the area, or the line itself to move it.",
                     "The camera button puts you in a corner of the recording. Move, resize or remove it afterwards.",
                     "Draw as you record with the floating tools; “Use the app” or Esc gives the mouse back. Every drawing can be changed afterwards.",
                     "Afterwards, Cut Out removes a part from the middle, and the zoom tool moves the video in on a detail."]),
        Page(title: "Same size every time", lead: "For a series of screenshots or recordings that must match, pick a size from the menu bar icon. Every capture then comes out at that size.",
             picture: "tour-size.png",
             notes: ["“Same area again” repeats your last capture in exactly the same place.",
                     "A screenshot you closed without saving is in the menu bar icon, under Recent Captures.",
                     "Folders, hotkeys, file types and recording choices are in Settings.",
                     "This tour is always in the menu bar icon, under Show Tour."])]

    static func make(onTry: @escaping () -> Void, onSettings: @escaping () -> Void) -> NSWindow {
        let tour = Tour()
        tour.look()
        let w = NSWindow(contentViewController: NSHostingController(rootView: WelcomeView(tour: tour, onTry: onTry, onSettings: onSettings)))
        w.title = "koolShot Tour"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.setContentSize(size)
        w.center()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { tour.stop() }
        }
        return w
    }
}

/// Which page is showing, and the film on the first one.
@MainActor
final class Tour: ObservableObject {
    @Published var page = 0 { didSet { if page != 0 { stop() } } }
    @Published private(set) var player: AVPlayer?
    /// The how-to film, once the koolShot site has said where it is. Until there is one, nothing offers to play.
    @Published var film: Updates.Film? { didSet { if film != oldValue { poster = nil; loadPoster() } } }
    @Published private(set) var poster: NSImage?
    /// Asks the site whether there's a film. Like the update check, the request carries nothing about this Mac.
    func look() {
        Task { if let f = try? await Updates.fetch().tour { film = f } }
    }
    private func loadPoster() {
        guard let u = film?.poster else { return }
        Task {
            let c = URLSessionConfiguration.ephemeral
            c.timeoutIntervalForRequest = 10; c.httpCookieStorage = nil; c.httpShouldSetCookies = false
            guard let (data, _) = try? await URLSession(configuration: c).data(from: u), data.count < 3_000_000, film?.poster == u else { return }
            poster = NSImage(data: data)
        }
    }
    func play() {
        guard let film else { return }
        let p = AVPlayer(url: film.video)
        player = p
        p.play()
    }
    func stop() { player?.pause(); player = nil }
}

private let teal = Color(red: 0.07, green: 0.42, blue: 0.44), orange = Color(red: 1, green: 0.35, blue: 0.24)

struct WelcomeView: View {
    @ObservedObject var tour: Tour
    let onTry: () -> Void, onSettings: () -> Void
    private var last: Bool { tour.page == Welcome.pages.count - 1 }

    var body: some View {
        let p = Welcome.pages[tour.page]
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(p.title).font(.system(size: 26, weight: .bold))
                Text(tour.page == 0 && tour.film != nil ? "Capture the screen, mark it up, and save or copy it. Watch how it works, then take a short tour." : p.lead).font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.top, 22)
            Group {
                switch tour.page {
                case 0: Film(tour: tour)
                case 1: Keys(notes: p.notes)
                default: Pictured(page: p)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 28).padding(.vertical, 16)
            Divider()
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    ForEach(Welcome.pages.indices, id: \.self) { i in
                        Circle().fill(i == tour.page ? teal : Color.secondary.opacity(0.3)).frame(width: 8, height: 8)
                            .onTapGesture { tour.page = i }
                    }
                }.accessibilityLabel("Page \(tour.page + 1) of \(Welcome.pages.count)")
                Spacer()
                if last { Button("Open Settings", action: onSettings) }
                if tour.page > 0 { Button("Back") { tour.page -= 1 } }
                if last { Button("Take a Screenshot Now", action: onTry).keyboardShortcut(.defaultAction) }
                else { Button(tour.page == 0 ? "Start the Tour" : "Next") { tour.page += 1 }.keyboardShortcut(.defaultAction) }
            }.controlSize(.large).padding(.horizontal, 20).padding(.vertical, 12)
        }.frame(width: Welcome.size.width, height: Welcome.size.height)
    }
}

/// The film playing in place, with the usual controls and a button to fill the screen.
private struct Screen: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .floating
        v.showsFullScreenToggleButton = true
        v.videoGravity = .resizeAspect
        v.player = player
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) { if v.player !== player { v.player = player } }
    static func dismantleNSView(_ v: AVPlayerView, coordinator: ()) { v.player = nil }
}

/// The film waits behind its poster until asked for, so nothing makes a sound by itself.
private struct Film: View {
    @ObservedObject var tour: Tour
    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.black)
                if let player = tour.player { Screen(player: player).clipShape(RoundedRectangle(cornerRadius: 10)) }
                else if let img = tour.poster ?? Welcome.file("tour-poster.jpg").flatMap({ NSImage(contentsOf: $0) }) {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 10))
                    if let film = tour.film { VStack {
                        Spacer()
                        Button(action: tour.play) {
                            Label("Watch how it works" + (film.length.map { " · \($0)" } ?? ""), systemImage: "play.fill").font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 16).padding(.vertical, 9).background(orange, in: Capsule()).foregroundStyle(.white)
                        }.buttonStyle(.plain).padding(.bottom, 14)
                    } }
                } else { Image(nsImage: MenuIcon.image(size: 96)).renderingMode(.template).foregroundStyle(.white) }
            }.aspectRatio(16.0 / 9, contentMode: .fit)
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(nsImage: MenuIcon.image(size: 26)).renderingMode(.template).padding(7).background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    Text("koolShot lives in the menu bar").font(.system(size: 14, weight: .semibold))
                }
                Text("Look for this icon at the top right of your screen. Everything is in its menu.").font(.system(size: 13)).foregroundStyle(.secondary)
                Text("There's no Dock icon until a screenshot or recording is open.").font(.system(size: 13)).foregroundStyle(.secondary)
            }.frame(width: 210, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The capture hotkeys as they are set right now.
private struct Keys: View {
    let notes: [String]
    @ObservedObject private var keys = HotKeyCenter.shared
    private static let about: [CaptureAction: String] = [
        .area: "Drag over part of the screen, or click a window.", .again: "The same place as last time, with no dragging.",
        .screen: "Everything on the screen under the pointer.", .scroll: "Choose the part that scrolls, scroll down, and get one tall picture.", .record: "Choose an area, then press Record."]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(CaptureAction.allCases, id: \.rawValue) { a in
                HStack(spacing: 16) {
                    Text(keys.keys[a]?.display ?? "Off").font(.system(size: 20, weight: .semibold, design: .rounded))
                        .frame(width: 96, height: 44).background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.15)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(.system(size: 15, weight: .semibold))
                        Text(Self.about[a] ?? "").font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                }
            }
            Text("⌃ is Control and ⇧ is Shift. Change any of these in Settings, under Hotkeys.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 2)
            Spacer(minLength: 0)
            Notes(notes: notes)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Notes: View {
    let notes: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(notes, id: \.self) { n in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(teal).font(.system(size: 12))
                    Text(n).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A picture of the real window with numbered boxes round the parts being explained.
private struct Pictured: View {
    let page: Welcome.Page
    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            if let name = page.picture, let u = Welcome.file(name), let img = NSImage(contentsOf: u) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.15)))
                    .overlay { GeometryReader { g in
                        ForEach(Array(page.spots.enumerated()), id: \.offset) { i, s in
                            let r = CGRect(x: s.box.minX * g.size.width, y: s.box.minY * g.size.height, width: s.box.width * g.size.width, height: s.box.height * g.size.height)
                            RoundedRectangle(cornerRadius: 5).strokeBorder(orange, lineWidth: 2).frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                            Badge(n: i + 1).position(s.tag == .left ? CGPoint(x: r.minX, y: r.midY) : s.tag == .right ? CGPoint(x: r.maxX, y: r.midY) : CGPoint(x: r.maxX - 14, y: r.minY - 5))
                        }
                    } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(page.spots.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .top, spacing: 9) {
                        Badge(n: i + 1)
                        Text(s.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Notes(notes: page.notes)
            }.frame(width: 270, alignment: .leading)
        }
    }
}

private struct Badge: View {
    let n: Int
    var body: some View {
        Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 18, height: 18).background(orange, in: Circle())
    }
}
