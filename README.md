# Їжак (the hedgehog)

A teleprompter for the Mac that sits right under the camera (below the notch), so you look at the lens while reading.

**Download and install:** https://gauthiervasseur.github.io/ixak/

## Build

- `./build.sh` builds `build/Їжак.app` (Apple silicon + Intel, macOS 13 or later) and redraws the icon.
- `./build.sh install` also copies it to /Applications.
- `./release.sh 1.1` builds, zips and publishes a GitHub release. The website's download button always points to the latest release.

The app is one Swift file, [Sources/main.swift](Sources/main.swift) (AppKit, no dependencies). The pixel-art icon is drawn by [Icon/make_icon.swift](Icon/make_icon.swift). The website is in [docs/](docs/) (GitHub Pages).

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

## Script format

Markdown. `#` headings show in yellow, `> quotes` show dimmed in italics (use them for stage directions),
lists, **bold**, *italic*. Line breaks are kept. YAML front matter and `<!-- comments -->` are hidden.

By default the window is hidden from screen sharing and screen recording (View menu to change).
