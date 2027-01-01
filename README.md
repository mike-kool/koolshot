<img src="docs/icon.png" alt="koolShot icon" width="96">

# koolShot

Take a screenshot or record your screen on a Mac, mark it up right away, and save it when you're ready.

- **Press a hotkey, drag, let go.** The editor opens with your capture in it. Its window fits the capture, and you can make it any size: the picture scales to fit, and tools that don't fit move into a » menu.
- **Nothing goes into your save folder until you click Save.**
- **Share, Cancel, Copy and Save are at the bottom right.** A short message tells you when something is on the clipboard. A canceled screenshot stays under Recent Captures for a while.
- **Record the screen, then draw on the video.** Each mark shows only when you want it to.

**[Download it free at koolshot.app](https://koolshot.app)**, or [build it yourself](#building-it). Want to fix or add something? See [CONTRIBUTING.md](CONTRIBUTING.md).

![Marking up a screenshot](docs/screenshot-editor.png)

## Hotkeys

You can change these, or turn them off, in Settings (⌘, or the gear in the editor). Settings also has the folders for screenshots and recordings, PNG or JPEG, sound, the pointer, your own sizes, and what happens after a capture or a save.

| Keys | What it does |
| --- | --- |
| ⌃⇧4 | Capture an area, or click a window |
| ⌃⇧6 | Capture the same area again |
| ⌃⇧3 | Capture the whole screen |
| ⌃⇧5 | Choose an area to record; press again to start, and again to stop |

## Choosing an area

Point at a window and the outline goes round it exactly; click to take it. Over a web browser there are two choices: the
whole window, or only the page, without the tabs, address bar and bookmarks. Click one, or press Tab to switch. koolShot finds
the page by looking at the window's picture, on your Mac, so it needs no extra permission.

The area you drag keeps its own colors while everything around it goes dark, inside a dashed outline with a soft moving
light. None of it is in the capture. In Settings under General you can choose the pointer (the K, or one of seven others), set the
dimming from none to 90%, and turn the light off. The pointer and the outline match your toolbar look.

## Marking up

| Tool | Key | Tool | Key |
| --- | --- | --- | --- |
| Select | V | Text | T |
| Crop | C | Number | N |
| Arrow | A | Blur | B |
| Line | L | Spotlight | S |
| Rectangle | R | Magnifier | M |
| Oval | O | Ruler | U |
| Pen | P | Highlighter | H |

- Keys 1 to 8 pick a color; `[` and `]` change the size.
- With Select, drag a mark to move it, drag a corner to scale it, or drag the round knob to rotate it.
- Shift-click or drag a box to select several marks. ⌘D duplicates them.
- ⌘C copies the finished picture. You can also pin it on screen, or drag it out into another app.
- You can copy the text in a picture, add another capture below the first, or put a backdrop behind it.

## Your logo

- The Logo button in the editor (the seal) keeps a library of your pictures: a company logo, a badge, anything
  you use often. **Add Pictures…** saves as many as you like.
- Pick one to put it on the capture. Drag it anywhere; drag a corner to make it bigger or smaller.
- On a recording it shows for the whole video.
- In Settings under Logos you can choose one to be on every new capture, with its corner and size.

## Help

⌘? opens koolShot Help: short step-by-step answers with a search box. It is also in the menu bar menu and
behind the question mark in the editor. Nothing is fetched; it is all inside the app.

## Keeping a series the same size

Pick a size and every new screenshot and recording uses it until you change it.

- Choose it with ← and → while capturing, from the menu bar, or from the size in the editor's toolbar.
- With a width and a height, such as 1280×720, the selection keeps that shape. Click to capture the box, or drag to choose how much fits in it. It comes out at exactly that size.
- With only a width, or a percentage, you can capture any shape. Nothing is ever stretched.
- **Add My Own Size…** saves a size you use often, with a name if you like.

To capture the exact same spot again, press ⌃⇧6. koolShot's own editor windows are left out of the picture, so they can stay open.
To record that spot, press ⌃⇧5 and then R.

Whole-screen captures, backdrops and opened files can have a different shape, so they're made to fit inside the size.

## Recording

1. Press ⌃⇧5 and choose an area. Return chooses the whole screen.
2. Click **Record**, then **Stop**. The controls don't appear in the video.
3. Go to a moment in the video and draw. A new mark shows for three seconds; drag its bar to change that.
4. Drag the orange ends to trim, then save.

When you save a recording you choose its format:

| Format | Use it for |
|---|---|
| **MP4** | Sharing anywhere. Plays on the web, Windows and phones. |
| **MP4, smaller** | A smaller file at the same quality (HEVC). Some older PCs and web tools can't play it. |
| **MOV** | Editing in Final Cut, Premiere or iMovie. The microphone and the computer's audio stay on separate tracks. |
| **GIF** | A silent, looping picture for documentation and chat. A minute at most. |

The default is under **Recording** in Settings.

## Projects

Saving a picture or video bakes the markup in. To keep it editable, save a **project** instead: click the project button beside the gear, or choose **File › Save Project…** (⌥⌘S).

A project is one `.koolshot` file holding the untouched screenshot or recording, anything you pasted in, and your marks, crop, backdrop, size, trim and sound changes. Open it again with **File › Open…** or by double-clicking it, change anything, and save a picture or video from it in any format, as often as you like. Saving the project again goes to the same file without asking.

Undo history isn't kept in a project. A recording's project is as big as the recording.

![Marking up a video](docs/video-editor.png)

The two switches beside **Record** add your microphone and the computer's audio. Both start off, and koolShot remembers your choice. Set them before you click **Record**. The first time you turn on the microphone, macOS asks for permission.

koolShot takes what your speakers are playing out of the microphone, so your voice and the computer's audio stay separate without headphones. It needs about a second to settle at the start of a sound, and macOS turns the computer's audio down somewhat while it works. You can switch it off under **Recording** in Settings.

In the editor, the microphone and the computer's audio each have their own row. You can mute one or both, set each volume from 0 to 200%, drag the ends to trim just that sound, and fade it in or out from the menu by its name. They're mixed together only when you save.

When you save a video, koolShot asks what it's for:

- **Best quality** keeps full detail.
- **Share online** goes up to 1080p.
- **Small file** goes up to 720p.
- **Under a size limit** fits the megabytes you type in.

A size you picked yourself is always kept. Set the default, or stop it asking, under **Recording** in Settings.

## Hiding private information

Blur softens and pixelates what's under it, but no blur is a guarantee. For anything that matters, cover it with a **solid** rectangle.
In a video, a blur stays in one place. If the page scrolls, what you hid can move out from under it, so watch the video before you share it.

## AI narration

Off until you agree to its terms and turn it on in Settings, under AI Narration, with your own keys.

- Say what a recording is for; koolShot gets a script timed to it, and ElevenLabs or Grok speaks it in the voice you pick.
- Star the voices you like. Favorites are always at the top of the list.
- Background music and sound effects are optional. Change what's suggested, or use your own music file.
- Voice, music and effects each get their own sound row, to mute, fade, trim or level separately.
- The tokens, ElevenLabs credits and Grok characters used are shown for each narration and for the month.
- Save a key for each service you use and switch between them in the Narrate window. Every script and take is kept so you can compare them before using one.
- Music and sound effects always come from ElevenLabs. That key needs access to Text to Speech and Voices, plus Music (a paid plan) and Sound Effects if you use them, and User to show your balance.

## Privacy

koolShot has no account and no analytics. It goes online only to check koolshot.app for a newer version, for AI narration if you turn that on with your own keys, and to send a crash report if you read it and click Send. Reading text from a picture happens on your Mac.
It keeps a small log of capture timings and app names, never what's on your screen, in `~/Library/Logs/koolShot.log`. The sandboxed app, which is what `build.sh` makes, only does this after `defaults write com.mikekool.koolshot log -bool true`, and keeps it in its own container.

## Requirements

macOS 15 or later, on a Mac with Apple silicon or Intel. The first time, macOS asks you to allow Screen Recording; then quit koolShot and open it again.

## Building it

You need Xcode with Swift 5.9 or later.

```bash
git clone https://github.com/mike-kool/koolshot.git
cd koolshot
./build.sh        # makes dist/koolShot.app
scripts/test.sh   # runs the checks; none of them needs screen permission
```

Without an Apple Development certificate the app is signed for your Mac only, and macOS asks for Screen Recording again after each build.

## Contributing

Pull requests are welcome: [CONTRIBUTING.md](CONTRIBUTING.md) has the steps. Report bugs and suggest features in [Issues](https://github.com/mike-kool/koolshot/issues).

## License

Licensed under either the [MIT license](LICENSE-MIT) or the [Apache License 2.0](LICENSE-APACHE), whichever you prefer.
Unless you say otherwise, anything you contribute is licensed the same way.
The icon is drawn by `scripts/icon.swift` and is covered by the same licenses.
