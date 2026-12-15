# Їжак (the hedgehog)

A teleprompter for the Mac that sits right under the camera (below the notch), so you look at the lens while reading.
It can record you while you read: 1080p H.264 video with AAC sound, saved as MP4 in `~/Movies/Їжак/`.

**Download and install:** https://gauthiervasseur.github.io/ixak/

## Build

- `./build.sh` builds `build/Їжак.app` (Apple silicon + Intel, macOS 13 or later) and redraws the icon.
- `./build.sh install` also copies it to /Applications.
- `./release.sh 1.1` builds, zips and publishes a GitHub release. The website's download button always points to the latest release.

The app is plain Swift with AppKit and AVFoundation, no dependencies: [Sources/main.swift](Sources/main.swift) (prompter),
[Sources/Recorder.swift](Sources/Recorder.swift) (camera recording), [Sources/HotKeys.swift](Sources/HotKeys.swift) (global hotkeys). The pixel-art icon is drawn by [Icon/make_icon.swift](Icon/make_icon.swift). The website is in [docs/](docs/) (GitHub Pages).

## Keys

| Key | Action |
|---|---|
| Space | Start / stop scrolling |
| ↑ / ↓ | Faster / slower (Shift for fine steps) |
| Two-finger swipe | Scroll by hand (also while it plays) |
| + / − | Text size |
| Home | Back to top |
| Page Down / Page Up, → / ← | Jump (works with presentation clickers) |
| ⌘O / ⌘R | Open / reload a file (it also reloads by itself when saved) |
| ⌘E | Center the text |
| ⌘[ / ⌘] | Lighter / darker background |
| ⌘0 | Put the window back under the camera |
| R | Record (after a 3-2-1 countdown) / stop and save |
| P | Pause / resume the recording (the file has no gap) |
| ⌘P | Camera preview, mirrored, to frame yourself |
| Esc | Cancel the countdown |
| ⌃⌥R / ⌃⌥P / ⌃⌥S | From any app: record-stop / pause / scroll |

The Record menu also chooses the camera and microphone, and turns off the countdown or the
"scroll while recording" link (by default the text starts scrolling when the recording starts and pauses with it).

## Script format

Markdown. `#` headings show in yellow, `> quotes` show dimmed in italics (use them for stage directions),
lists, **bold**, *italic*. Line breaks are kept. YAML front matter and `<!-- comments -->` are hidden.

By default the window is hidden from screen sharing and screen recording (View menu to change).
