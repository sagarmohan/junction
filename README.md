# Junction

<img src="docs/icon.png" width="128" alt="Junction icon">

Version 0.6.0.

A small companion Mac app for the Ender 3 V2 3D Printer. It watches a print over USB and shows
progress, layer, time remaining, finish time, filament used and temperatures.

## How it works

You still start prints from the SD card. Over USB, Marlin reports which byte of the
file it's on (`M27`) and the temperatures (`M155`). Load the **same .gcode file** you
copied to the card and Junction maps that byte position to layer, filament and time.
If the file you load isn't the same size as the one printing, it warns you.

## Build and install

Requires macOS 14+ and Xcode (or the Command Line Tools).

```bash
cd Junction              # your clone of this repository
git pull                 # get the latest changes
./make-app.sh            # builds and installs /Applications/Junction.app
```

## Releases

Release notes live in `CHANGELOG.md`. To cut a release: bump `VERSION`, add a
`## [x.y.z]` section to the changelog, commit, then in GitHub go to Actions → Release → **Run workflow** (or push a `vx.y.z` tag). GitHub Actions
builds `Junction-x.y.z.dmg` and publishes a GitHub Release with that changelog section.
The app is ad-hoc signed, not notarized, so the first launch needs System Settings →
Privacy & Security → Open Anyway.

`./make-app.sh --no-install` only builds `build/Junction.app`. If Junction is open the
install stops; `./make-app.sh --replace-running` quits it politely, installs and reopens it
(never during a USB print). `swift run` runs it
straight from Terminal. GitHub Actions builds every push on a Mac runner.

You can also open `Package.swift` in Xcode and press Run.

## Use

1. Plug the Ender into the Mac over USB, pick the port (`cu.usbserial-…`), Connect.
   Junction remembers the port and reconnects by itself next time.
2. Drop the .gcode file onto the window (or Open G-code…), or choose your sliced-files
   folder once and let Junction pick the file that matches the SD card print.
3. Try **Simulate print** first, with no printer connected, to see the interface and
   the 3D view move.
4. Close the window to keep watching from the menu bar. Allow notifications to hear
   when a print finishes or fails.

Don't connect for the first time in the middle of a print you care about.

## Print queue and Claude

Printer → Print Queue… (⌘J) holds prints waiting to go. Print from it by uploading to the
printer's SD card (default), streaming over USB, or copying to a card in the Mac.

Claude can add files to the queue through `junction-mcp`, an MCP server inside the app.
Junction → **Connect to Claude…** sets up Claude Desktop and Claude Code for you. By hand:

```bash
claude mcp add --scope user junction /Applications/Junction.app/Contents/MacOS/junction-mcp
```

For Claude Desktop, add this to `~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{ "mcpServers": { "junction": { "command": "/Applications/Junction.app/Contents/MacOS/junction-mcp" } } }
```

Claude can add, list and remove queue items. Only you can start a print.

## Files

- `Sources/Junction/SerialPort.swift`: USB serial (POSIX, no dependencies)
- `Sources/Junction/GCodeFile.swift`: parses G-code into per-byte layer, filament and time tables
- `Sources/Junction/PrinterModel.swift`: Marlin parsing, ETA, simulation
- `Sources/Junction/ContentView.swift`: the window
- `Sources/Junction/ToolpathScene.swift`: the 3D print view (SceneKit)
- `Sources/Junction/MenuBar.swift`: menu bar status
- `Sources/Junction/Notifier.swift`: notifications
- `Sources/Junction/AboutView.swift`: About window (User Guide, The Story, Release Notes, Future Features)
- `Sources/Junction/Feedback.swift`: Help › Send Feedback (a pre-filled email)
- `Sources/Junction/RatingPrompt.swift`: the App Store rating prompt and Rate Junction
- `docs/`: `USER-GUIDE.md`, `STORY.md`, `ROADMAP.md` (shown in About), `SPEC.md` (the full spec, repo only)
- `ender3v2_bltouch_dd_pla.ini`: PrusaSlicer profile (BLTouch, direct drive, PLA), with
  remaining-time hints (`M73`) turned on so ETAs are exact for future slices

## Roadmap

See `CHANGELOG.md` for what's shipped and `docs/ROADMAP.md` for what's next.
