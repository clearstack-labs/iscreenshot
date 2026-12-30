# iScreenshot

A small macOS menu bar app: take a screenshot, mark it up, copy or save it.

<img src="docs/screenshot.png" width="780" alt="The iScreenshot editor with an arrow, text, a rectangle, numbered steps, a highlight and a blurred API key">

## Use

1. Press **Ctrl+Shift+C** and select an area, or press Space to pick a window. Full-screen capture is in the menu bar icon's menu.
2. The editor opens next to your mouse. Add arrows, rectangles, ellipses, text, highlights, numbered steps or blur, or crop the image. With the crop tool, drag a corner or side to resize; dragging outward brings back what was cropped.
3. Press **⌘C** to copy it or **⌘S** to save it as PNG or JPEG.

You can also open an existing image and turn on Launch at Login from the menu bar icon.

## Install

Download the zip from the [latest release](https://github.com/clearstack-labs/iscreenshot/releases/latest), unzip it and move iScreenshot to your Applications folder. It needs macOS 15 or later and runs on Apple silicon and Intel Macs.

On the first capture, macOS asks for Screen Recording permission. Turn on iScreenshot under **System Settings → Privacy & Security → Screen & System Audio Recording**, then quit and reopen the app.

### Build it yourself

You need macOS 15 or later, Xcode 16 or later, and an "Apple Development" signing certificate (Xcode → Settings → Accounts → Manage Certificates).

```sh
git clone https://github.com/clearstack-labs/iscreenshot.git
cd iscreenshot
./build.sh
```

This runs the tests, then builds, signs, installs and opens `/Applications/iScreenshot.app`, replacing any copy already there.

## Contribute

Open a pull request: fork the repo, make your change on a branch, and run `swift test` before you submit. Only the maintainer, Clearstack Labs, commits directly to `main`.

## For agents

### Installation

- Run `./build.sh`. It quits the running app and replaces the installed one. If a screenshot is unsaved, the app asks the user first, and the script gives up after about 30 seconds.
- If signing fails, check `security find-identity -v -p codesigning` for an "Apple Development" identity. Do not switch to ad-hoc signing: a stable identity keeps the Screen Recording permission across rebuilds.
- Only the user can create the certificate and grant Screen Recording permission. Ask them to.

### Releasing (maintainer only)

1. Raise `version` in `build.sh`.
2. Run `./build.sh release`. It needs Clearstack Labs' Developer ID Application certificate and a `notarytool` keychain profile named `iscreenshot`. Never sign with another company's certificate.
3. Publish `build/iScreenshot-<version>.zip` as a GitHub release, only when the user asks.

### Contributing

- Working for the maintainer (Clearstack Labs): commit directly on `main`, no branches. Working for anyone else: use a branch and open a pull request, never push to `main`.
- Run `swift test` before committing. The GitHub Actions workflow is started by hand because macOS minutes are expensive.
- Add a test for new behavior. Tests must not touch the real clipboard or preferences: use `editor.pasteboard = .withUniqueName()` and `MemoryPreferences`.
- There are no third-party dependencies. Keep it that way unless the user agrees.

| File in `Sources/iScreenshot` | What it does |
|---|---|
| `AppDelegate.swift` | Menus, hotkey, permission, opening editors |
| `ScreenCapture.swift` | Runs Apple's `screencapture` tool |
| `EditorWindowController.swift` | Editor window, toolbar, zoom, copy and save |
| `CanvasView.swift` | Mouse, keyboard and text editing |
| `MarkupEditor.swift` | Markup changes, selection, undo and redo |
| `Screenshot.swift` | Markings, and the one renderer for screen and export |
| `Style.swift` | Color, thickness and shadow |

## License

[MIT](LICENSE)
