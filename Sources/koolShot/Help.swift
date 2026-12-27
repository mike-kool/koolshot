import AppKit
import SwiftUI

/// koolShot Help: short answers to "how do I…", with a search box. It's all inside the app; nothing is fetched.
struct HelpTopic: Identifiable, Equatable {
    let id: String, group: String, symbol: String, title: String
    /// What to do, one step a line.
    let steps: [String]
    var tip = ""
    func matches(_ q: String) -> Bool {
        let words = q.lowercased().split(separator: " ")
        let all = ([title, group, tip] + steps).joined(separator: " ").lowercased()
        return words.allSatisfy { all.contains($0) }
    }
}

@MainActor
enum Help {
    static let size = CGSize(width: 820, height: 560)
    private static func key(_ a: CaptureAction) -> String { HotKeyCenter.shared.keys[a]?.display ?? a.standard.display }
    /// Made when asked for, so hotkeys read as they're set now.
    static var topics: [HelpTopic] {
        var t = [
            HelpTopic(id: "shot", group: "Start here", symbol: "camera.viewfinder", title: "Take a screenshot",
                      steps: ["Press \(key(.area)), or click the koolShot icon in the menu bar and choose Capture area or window.", "Drag over what you want. To take one window, just click it.", "The editor opens with your capture. Nothing is saved until you click Save."],
                      tip: "Press Esc to call it off. \(key(.screen)) takes the whole screen."),
            HelpTopic(id: "window", group: "Start here", symbol: "macwindow", title: "Capture one window, or only a web page",
                      steps: ["Press \(key(.area)) for a screenshot, or \(key(.record)) for a recording.", "Point at a window. The outline goes round it exactly, with its size. Click to take it.", "Over a web browser there are two choices: Whole window, and Page only, which leaves out the tabs, address bar and bookmarks. Click one, or press Tab to switch and then click anywhere in the window."],
                      tip: "You can still drag over any area instead. If Page only isn't offered, koolShot couldn't tell where the page begins, for example with tabs down the side."),
            HelpTopic(id: "markup", group: "Start here", symbol: "pencil.tip.crop.circle", title: "Mark it up",
                      steps: ["Pick a tool in the row at the top: arrow, box, text, numbered step, highlighter and more.", "Drag on the picture to draw. For text or a numbered step, click where it goes.", "Choose the color, the size and the style next to the tools."],
                      tip: "Each tool has a letter: A for arrow, R for rectangle, T for text, N for a numbered step, B for blur. Hold the mouse over a tool to see its letter."),
            HelpTopic(id: "save", group: "Start here", symbol: "square.and.arrow.down", title: "Save, copy or share it",
                      steps: ["Share, Cancel, Copy and Save are at the bottom right. Save (⌘S) puts it in your koolShot folder. Save As (⇧⌘S) lets you choose where.", "Copy (⌘C) puts it on the clipboard and says so, ready to paste into a message or a document.", "Share sends it to Messages, Mail, AirDrop and the rest. You can also drag the picture straight out of the editor into another app.", "Cancel closes a screenshot without saving. It stays under Recent Captures in the menu bar icon for a while, in case you want it back."],
                      tip: "Choose your folder, and PNG or JPEG, in Settings under Screenshots."),
            HelpTopic(id: "change", group: "Marking up", symbol: "cursorarrow", title: "Move, resize, turn or delete a mark",
                      steps: ["Choose the pointer tool (V) and click a mark.", "Drag it to move it. Drag a handle to resize it, or the round handle above it to turn it.", "Press Delete to remove it. ⌘Z undoes, ⇧⌘Z redoes, ⌘D makes a copy."],
                      tip: "Hold Shift while clicking to pick several marks at once."),
            HelpTopic(id: "blur", group: "Marking up", symbol: "eye.slash", title: "Hide private information",
                      steps: ["Choose Blur (B) and drag over what should be hidden.", "Or click the crossed-out eye: koolShot finds email addresses, keys, passwords and long numbers and blurs them for you.", "Check the result before you share it."],
                      tip: "A blur can't be undone by whoever receives the picture: what's under it is gone from the saved file."),
            HelpTopic(id: "crop", group: "Marking up", symbol: "crop", title: "Crop, or set an exact size",
                      steps: ["Choose Crop (C) and drag over the part to keep.", "To make every capture the same size, pick one from the Size menu in the editor or in the menu bar.", "Add sizes of your own in Settings under Sizes."],
                      tip: "\(key(.again)) captures the same area again, so a series lines up."),
            HelpTopic(id: "steps", group: "Marking up", symbol: "1.circle.fill", title: "Number the steps",
                      steps: ["Choose Number (N).", "Click once for each step, in order. They count up by themselves.", "Add text beside each with the Text tool (T)."]),
            HelpTopic(id: "layers", group: "Marking up", symbol: "square.3.layers.3d", title: "Use the layers list",
                      steps: ["Click the layers button at the right of the toolbar.", "Every mark is listed. Click one to select it, the eye to hide it, the lock to stop it being moved.", "Drag a row up or down to change what's on top."]),
            HelpTopic(id: "logo", group: "Marking up", symbol: "seal", title: "Add your logo",
                      steps: ["Click the Logo button in the editor (the seal) and choose Add Pictures… to save your logo. You can save as many pictures as you like.", "Pick one from the same menu to put it on the capture.", "Drag it anywhere. Drag a corner to make it bigger or smaller. On a recording it shows the whole time."],
                      tip: "To have a logo on every new capture, choose it in Settings under Logos, with the corner and size it starts at."),
            HelpTopic(id: "toolbar", group: "Make it yours", symbol: "paintpalette", title: "Change the toolbar",
                      steps: ["Open Settings and choose Toolbar.", "Pick a look: koolShot, Neon, Sunset, Aurora, Paper or Classic. The whole editor follows it. Choose compact, regular or large buttons.", "Switch off tools you never use, and move the rest with the arrows. Or start from a preset such as Essentials or Bug reports."],
                      tip: "Reset to Default puts everything back. A hidden tool still works from its letter key."),
            HelpTopic(id: "area-look", group: "Make it yours", symbol: "viewfinder", title: "Change the pointer and the dimming",
                      steps: ["Open Settings and choose General.", "Click a pointer to use it when choosing an area. The K is koolShot's own, and the standard one.", "Under Chosen area, drag Dimming to set how dark everything around the area goes, from none to 90%.", "Switch off Moving light around the outline if you'd rather it stayed still."],
                      tip: "The pointer and the outline take their colors from the look you pick in Settings under Toolbar."),
            HelpTopic(id: "crash", group: "Make it yours", symbol: "ladybug", title: "Crash reports",
                      steps: ["If koolShot ever quits unexpectedly, it asks the next time it opens whether to send a report.", "The whole report is shown before you decide: the koolShot and macOS versions, and where inside koolShot it stopped.", "Click Send Report or Don’t Send. Nothing is sent without your click."],
                      tip: "Turn the question off in Settings under General."),
            HelpTopic(id: "recent", group: "More captures", symbol: "clock.arrow.circlepath", title: "Get back a capture you closed",
                      steps: ["Click the koolShot icon in the menu bar.", "Open Recent Captures and pick it. It comes back with its marks, ready to change."],
                      tip: "Turn this off, or clear the list, in Settings."),
            HelpTopic(id: "pin", group: "More captures", symbol: "pin", title: "Keep a capture on screen",
                      steps: ["Click the pin in the editor.", "The picture floats above your other windows while you work. Drag it where you like.", "Double-click it, or press Esc, to put it away."]),
            HelpTopic(id: "record", group: "Recording", symbol: "record.circle", title: "Record the screen",
                      steps: ["Press \(key(.record)) and drag over the area to record.", "Adjust the area if you need to, then click Record. Turn the microphone or camera on or off beside it.", "Click Stop, or press \(key(.record)) again. The recording opens in the editor."],
                      tip: "Choose the microphone, computer sound, and whether \(Store.edition ? "clicks" : "clicks and key presses") show, in Settings under Recording."),
            HelpTopic(id: "draw-live", group: "Recording", symbol: "scribble", title: "Draw while you record",
                      steps: ["While recording, pick a tool from the small toolbar beside the area.", "Draw on the screen as you talk. Each drawing fades after a few seconds.", "Press Esc, or choose the pointer, to use your Mac normally again."],
                      tip: "Everything you drew is in the layers list afterwards, where you can change or remove it."),
            HelpTopic(id: "trim", group: "Recording", symbol: "scissors", title: "Trim it, or cut out the middle",
                      steps: ["Drag the ends of the timeline under the video to trim the start and the end.", "To cut out a dull part, move to where it begins and click Cut, then drag the cut's edges.", "Marks show only for the seconds you choose: drag a mark's bar in the timeline."]),
            HelpTopic(id: "sound", group: "Recording", symbol: "speaker.wave.2", title: "Change the sound",
                      steps: ["Your voice and the computer's sound sit on separate rows under the video.", "Mute a row, change its volume, or fade it in and out.", "Trim a row on its own by dragging its ends."]),
            HelpTopic(id: "video-save", group: "Recording", symbol: "film", title: "Save a recording as MP4, MOV or GIF",
                      steps: ["Click Save Video. To send it to someone, click Share: it saves the video, then opens the share menu.", "Choose what it's for: best quality, sharing online, a small file, or under a size limit. Then choose MP4, MOV or GIF.", "Save Project instead keeps everything editable, to open again later."],
                      tip: "A GIF drops straight into a README or a chat, and plays by itself."),
            HelpTopic(id: "narrate", group: "AI", symbol: "waveform", title: "Have AI narrate a recording",
                      steps: ["In Settings under AI Narration, agree to the terms, turn it on, and add your own keys: one for the script, and one from ElevenLabs or Grok for the voice.", "Open a recording and click Narrate. Type what the video is for, or click the microphone and say it.", "Read the script, change any line, pick a voice and listen. Every script and take is kept until you're done, so you can compare them and use the best one.", "Save a key for as many services as you like in Settings. In the Narrate window, choose who writes the script, which model, and whose voice speaks it.", "Click the star beside a voice to make it a favorite. Favorites are always at the top of the list."],
                      tip: "Only what you type, the text on screen and your marks are sent to write the script. The video and your own sound are never sent."),
            HelpTopic(id: "backing", group: "AI", symbol: "music.note.list", title: "Add music and sound effects to a narration",
                      steps: ["ElevenLabs makes these, even when Grok speaks. Your ElevenLabs key needs access to Music and Sound Effects. Music also needs a paid ElevenLabs plan.", "Click Narrate, tick Suggest background music or Suggest sound effects, then click Write Script.", "Change the music's description or pick a style, or click My File… to use your own music. Change, move or remove any effect.", "Click Make Voice, then Play It All Together. Click Use This Narration to keep it.", "Voice, music and effects each get their own sound row under the video. Mute one, fade it, trim it or change how loud it is."],
                      tip: "Music starts out quiet so the voice stays clear. Choose what's ticked to begin with in Settings under AI Narration."),
            HelpTopic(id: "usage", group: "AI", symbol: "gauge.with.dots.needle.33percent", title: "See what AI narration has used",
                      steps: ["While you make a narration, the tokens, ElevenLabs credits and Grok characters it has used so far are shown under the script.", "In Settings under AI Narration, Used This Month adds them up for each service.", "Click Check Balance to see how many ElevenLabs credits you have left. Asking is free."],
                      tip: "These are the services' own counts. If the balance can't be shown, give your ElevenLabs key access to read your user details."),
            HelpTopic(id: "keys", group: "Shortcuts", symbol: "keyboard", title: "Hotkeys",
                      steps: CaptureAction.allCases.map { "\(key($0))  \($0.title)" },
                      tip: "Change them in Settings under Hotkeys."),
            HelpTopic(id: "editor-keys", group: "Shortcuts", symbol: "command", title: "In the editor",
                      steps: ["⌘S Save   ⇧⌘S Save As   ⌥⌘S Save Project", "⌘C Copy   ⌘V Paste a picture   ⌘D Duplicate a mark", "⌘Z Undo   ⇧⌘Z Redo   Delete removes a mark", "⌘= Zoom in   ⌘- Zoom out   ⌘0 Actual size   ⌘9 Fit", "V pointer, A arrow, L line, R rectangle, O oval, P pen, H highlighter, T text, N number, B blur, S spotlight, M magnifier, U ruler, X splat, C crop"]),
        ]
        if !NarrationFeature.included { t.removeAll { ["narrate", "backing", "usage"].contains($0.id) } }
        return t
    }
    static func make(onTour: @escaping () -> Void, onSettings: @escaping () -> Void, opening: String? = nil) -> NSWindow {
        let w = NSWindow(contentViewController: NSHostingController(rootView: HelpView(topics: topics, picked: opening ?? "shot", onTour: onTour, onSettings: onSettings)))
        w.title = "koolShot Help"
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.isReleasedWhenClosed = false
        w.setContentSize(size)
        w.center()
        return w
    }
}

struct HelpView: View {
    let topics: [HelpTopic]
    @State var picked: String
    @State var search = ""
    var onTour: () -> Void = {}, onSettings: () -> Void = {}
    private var shown: [HelpTopic] { search.trimmingCharacters(in: .whitespaces).isEmpty ? topics : topics.filter { $0.matches(search) } }
    private var groups: [String] { var seen: [String] = []; for t in shown where !seen.contains(t.group) { seen.append(t.group) }; return seen }
    private var topic: HelpTopic? { shown.first { $0.id == picked } ?? shown.first }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search: blur, GIF, logo…", text: $search).textFieldStyle(.plain).accessibilityLabel("Search help")
                    if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search") }
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor))).padding(12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if shown.isEmpty { Text("Nothing matches. Try one word, such as “blur”.").font(.system(size: 12.5)).foregroundStyle(.secondary).padding(12) }
                        ForEach(groups, id: \.self) { g in
                            Text(g.uppercased()).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
                            ForEach(shown.filter { $0.group == g }) { t in
                                Button { picked = t.id } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: t.symbol).frame(width: 20)
                                        Text(t.title).font(.system(size: 13)).lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 6).contentShape(Rectangle())
                                    .foregroundStyle(topic?.id == t.id ? Color.white : Color.primary)
                                    .background(topic?.id == t.id ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                                }.buttonStyle(.plain).padding(.horizontal, 6)
                            }
                        }
                    }.padding(.bottom, 12)
                }
            }
            .frame(width: 280).background(Color(nsColor: .windowBackgroundColor))
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                if let t = topic {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(spacing: 12) {
                                Image(systemName: t.symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(Color.accentColor).frame(width: 34)
                                Text(t.title).font(.system(size: 24, weight: .bold))
                            }
                            let numbered = t.group != "Shortcuts"
                            ForEach(Array(t.steps.enumerated()), id: \.offset) { i, s in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    if numbered {
                                        Text("\(i + 1)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white).frame(width: 22, height: 22).background(Circle().fill(Color.accentColor))
                                    }
                                    Text(s).font(.system(size: 14.5, design: numbered ? .default : .monospaced)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                }
                            }
                            if !t.tip.isEmpty {
                                Label(t.tip, systemImage: "lightbulb").font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 10).fill(Color.yellow.opacity(0.12)))
                            }
                        }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else { Spacer() }
                Divider()
                HStack {
                    Button("Show the Tour") { onTour() }
                    Button("Open Settings") { onSettings() }
                    Spacer()
                    Link("Privacy Policy", destination: Store.privacy).font(.system(size: 11))
                    Link("Support", destination: Store.support).font(.system(size: 11))
                    Text("koolShot \(Updates.current)").font(.system(size: 11)).foregroundStyle(.secondary)
                }.padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .textBackgroundColor).opacity(0.5))
        }
        .frame(width: Help.size.width, height: Help.size.height)
    }
}
