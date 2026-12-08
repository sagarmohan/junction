# Junction

(Formerly End Game.) Version 0.1.1.

A small companion Mac app for the Ender 3 V2. It watches a print over USB and shows
progress, layer, time remaining, finish time, filament used and temperatures.

## How it works

You still start prints from the SD card. Over USB, Marlin reports which byte of the
file it's on (`M27`) and the temperatures (`M155`). Load the **same .gcode file** you
copied to the card and Junction maps that byte position to layer, filament and time.
If the file you load isn't the same size as the one printing, it warns you.

## Build and install

Requires macOS 14+ and Xcode (or the Command Line Tools). The code lives in
`~/Development/Junction`.

```bash
cd ~/Development/Junction
git pull                 # get the latest changes
./make-app.sh            # builds and installs /Applications/Junction.app
```

## Releases

Release notes live in `CHANGELOG.md`. To cut a release: bump `VERSION`, add a
`## [x.y.z]` section to the changelog, commit, then in GitHub go to Actions → Release → **Run workflow** (or push a `vx.y.z` tag). GitHub Actions
builds `Junction-x.y.z.dmg` and publishes a GitHub Release with that changelog section.
The app is ad-hoc signed, not notarized, so the first launch needs System Settings →
Privacy & Security → Open Anyway.

`./make-app.sh --no-install` only builds `build/Junction.app`. `swift run` runs it
straight from Terminal. GitHub Actions builds every push on a Mac runner.

You can also open `Package.swift` in Xcode and press Run.

## Use

1. Plug the Ender into the Mac over USB, pick the port (`cu.usbserial-…`), Connect.
2. Drop the .gcode file onto the window (or Open G-code…).
3. Try **Simulate print** first, with no printer connected, to see the interface move.

Don't connect for the first time in the middle of a print you care about.

## Files

- `Sources/Junction/SerialPort.swift`: USB serial (POSIX, no dependencies)
- `Sources/Junction/GCodeFile.swift`: parses G-code into per-byte layer, filament and time tables
- `Sources/Junction/PrinterModel.swift`: Marlin parsing, ETA, simulation
- `Sources/Junction/ContentView.swift`: the window
- `ender3v2_bltouch_dd_pla.ini`: PrusaSlicer profile (BLTouch, direct drive, PLA), with
  remaining-time hints (`M73`) turned on so ETAs are exact for future slices

## Roadmap

- v0.2: 3D view of the G-code, with printed vs. remaining parts
- v0.3: menu bar icon, finish and failure notifications
- v0.4: print over USB from the app; folder mailbox for Claude; camera
