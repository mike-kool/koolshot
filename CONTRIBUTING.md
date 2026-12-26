# Contributing to koolShot

Thanks for helping. Fixes, features, better wording and bug reports are all welcome.

## Build it

You need a Mac with macOS 15 or later, and Xcode. There is nothing else to install.

```bash
git clone https://github.com/mike-kool/koolshot.git
cd koolshot
./build.sh                 # makes dist/koolShot.app
open dist/koolShot.app
```

You don't need a paid Apple developer account. Without a certificate the app is signed for your Mac only, and macOS asks for Screen Recording again after each build.

Quit any other copy of koolShot first: they'd share the same hotkeys and settings.

## Send a change

1. For anything big, [open an issue](https://github.com/mike-kool/koolshot/issues) first, so nobody does work that doesn't fit.
2. Fork the repository on GitHub, and make a branch in your fork.
3. Make the change. Keep it to one thing.
4. Run the checks (below).
5. Open a pull request that says what changed and why. For anything you can see, add a before and after picture.

Mike reads every pull request and decides what goes in. Not everything will, and it can take a while. A merged change reaches people in the next release.

## Run the checks

```bash
./build.sh
scripts/test.sh            # takes a few minutes; prints FAIL beside anything that's wrong
```

They need no screen permission. The sandbox check is skipped if you have no Apple Development certificate. They do use koolShot's saved tool settings while they run, so quit koolShot first.

If you fix a bug or add a feature, add a check for it. They're in the files ending in `Test.swift`.

## What fits koolShot

- **Simple first.** One click beats three. A new option needs a good reason.
- **Private.** No account, no analytics, no tracking. Nothing leaves the Mac unless the person chooses it.
- **Nothing is saved until the person asks for it.**
- **Free.** No paid tier and no locked features.
- **No outside packages** without talking about it first.
- It has to work on Apple silicon and Intel Macs, and inside the App Sandbox.

## Where things are

| Files | What they do |
| --- | --- |
| `Capture`, `Recorder`, `HotKeys` | Taking screenshots and recordings |
| `EditorWindow`, `EditorModel`, `CanvasView`, `Annotation` | The editor and its marks |
| `Timeline`, `Clip`, `Sound`, `Cuts`, `Optimize` | Video, sound, and saving |
| `Narration`, `NarrationUI`, `Prompts` | AI narration |
| `Settings`, `Help`, `Welcome` | Settings, help and the tour |

All are in `Sources/koolShot`.

## Never put these in a pull request

API keys, passwords, certificates, or screenshots showing private information.

## Making your own version

You're free to change koolShot and keep your build, or give it to other people, under either license. If you give it to other people, please use your own name, icon and bundle identifier (`CFBundleIdentifier` in `build.sh`), so nobody takes it for the one from koolshot.app.

## License

Unless you say otherwise, what you contribute is licensed under both the [MIT license](LICENSE-MIT) and the [Apache License 2.0](LICENSE-APACHE), like the rest of koolShot.
