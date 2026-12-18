# Junction (formerly End Game)

A lightweight native macOS companion app for Sagar's Creality Ender 3 V2. It shows live
print progress, layer, time remaining, finish time, filament use and temperatures, and
will grow into a full host for the printer. Keep it small: SwiftUI, no third-party
dependencies, no bloat.

## Hardware and environment

- **Printer:** Creality Ender 3 V2, BLTouch, direct-drive hotend, Marlin firmware (exact
  build and board version 4.2.2 vs 4.2.7 not yet confirmed; check before any firmware work).
- **Connection:** USB (CH340) at 115200 baud, shows up as `/dev/cu.usbserial-1320`.
  Confirmed: opening the port does **not** reset the board (STM32), so connecting
  mid-print is safe.
- **Host Mac:** "mohanmacbook", a MacBook Air M2 that is Sagar's always-on home server
  (clamshell; runs Scrypted, a Time Machine server, and the House Agent MQTT collector).
  Don't change system settings, power settings or services on this Mac. It has a history
  of kernel panics (Oct 21–23), so nothing critical should depend on it staying up mid-print.
- **Other printer:** Bambu Lab P1S (not part of this project).
- **Current workflow:** prints are started from the printer's SD card. End Game watches
  them over USB.

## How v0.1 works

- `SerialPort.swift`: POSIX termios serial, raw 8N1, line-based reads on a private queue.
- `PrinterModel.swift` (`@Observable`, `@MainActor`): on connect it sends `M155 S2`
  (temperature auto-report) and `M27 S3` (SD progress auto-report), and polls
  `M105`/`M27` as a fallback. It parses `T:`/`B:` temperatures and
  `SD printing byte X/Y`. It also has a simulate mode that plays a file back at 60–1000×.
- `GCodeFile.swift`: parses the same .gcode that's on the SD card into per-line tables
  (byte offset → layer, cumulative filament, slicer remaining time), so Marlin's byte
  position maps exactly to progress. It uses `M73 R` hints when present. Otherwise it uses
  a distance-over-feedrate motion-time model scaled to the slicer's total estimate. It
  warns when the loaded file's size doesn't match the SD job's.
- ETA: the slicer's remaining time × a pace factor (wall time vs. slicer time since
  watching began, after more than 120 s of slicer time).
- `ContentView.swift`: sidebar (port, job, simulate, console) and main area (progress
  ring, stat tiles, temperature chart, placeholder for the 3D view).

## Build

- `swift build`, or `./make-app.sh` to build `build/Junction.app` (ad-hoc signed) and install it in
  `/Applications`. `--no-install` skips the install. Code lives on the Mac in `~/Development/Junction`.
- **Ask Sagar before installing while Junction is running** over /Applications/Junction.app (installing quits
  and relaunches it). If Junction isn't running (`pgrep -x Junction` finds nothing), install without asking. Building, CI and
  `./make-app.sh --no-install` are fine without asking. `./make-app.sh` itself stops if
  Junction is open; after Sagar OKs it, use `./make-app.sh --replace-running`, which quits
  Junction politely (its own print/upload prompt applies), installs and reopens it. It never
  installs while a USB print is running.
- CI: GitHub Actions builds on a macOS runner (`.github/workflows/build.yml`).
- Releases: bump `VERSION`, add a `CHANGELOG.md` section, then Actions → Release → Run workflow
  (Claude can't push tags from the cloud; Sagar clicks it). `release.yml` builds
  the .dmg (`scripts/make-dmg.sh`) and publishes a GitHub Release. Always update CHANGELOG.md
  with user-visible changes.
- Docs shown in the About window (bundled by `make-app.sh`; tabs in this order: User Guide,
  The Story, Release Notes, Future Features): `CHANGELOG.md` (every
  user-visible change), `docs/SPEC.md` (repo only, not in the app; update with every feature change),
  `docs/ROADMAP.md` (future features; move shipped items out), `docs/USER-GUIDE.md`
  (the public user guide, one `##` section per feature; with every build, update the
  sections for anything a user sees that changed, add a section for a new feature, and bump
  its "Last updated" line; keep the ⌘? topics in `Guide.swift` in step), `docs/STORY.md` (why the
  app exists, for the public: first person in Sagar's voice, no personal details such as
  his Mac, home setup or accounts, no build-process history; refresh every 10 builds or
  with each major feature, and update its "Last updated" line. Build number = `git rev-list --count HEAD`. Story last refreshed at
  build 154, so next at build 164. Items marked [to confirm] await Sagar's own words).
- **Before every install or release, check the docs against what the build contains:**
  1. `docs/ROADMAP.md` (About › Future features) lists only unbuilt work. Remove anything
     this build ships (or that already shipped) and make sure CHANGELOG.md has it.
  2. `docs/USER-GUIDE.md` describes every user-visible change in the build (new or
     renamed buttons, menus, shortcuts, settings, behaviour) and nothing that's gone.
  3. `docs/SPEC.md` and the in-app tips (`Guide.swift`) match too.
  4. `docs/WHATS-NEW.md` has a `## Build N` section at the top for the build being
     installed (N = `git rev-list --count HEAD` of the installed commit, or close above
     the last one), in plain words for Sagar. Junction shows it on first launch.
  Say in the hand-off message that this check was done.
- macOS 14+, swift-tools-version 5.9 (Swift 5 language mode).
- Always build after changes and fix all errors and warnings before handing back.

## Printer safety rules (for Claude)

- **Safe any time, including mid-print:** `M105`, `M27`, `M27 S<n>`, `M155 S<n>`, `M115`, `M503`.
- **Ask Sagar first** before anything that heats, moves, extrudes, homes, probes, starts
  or stops a print, or changes settings (`G28`, `G29`, `M104`, `M140`, `M109`, `M190`,
  `M303`, `G1`, `M24`, `M25`, `M500`, `M502`, `M851`, …). Never send these while a print
  is running unless he asks.
- Nothing personal in anything that ships (UI strings, docs bundled in the app, junction-mcp
  text, release notes): no names, home setup, Mac details or port names from this Mac.
  The feedback/support address junction@sagarmohan.com is the deliberate exception.
- Never flash firmware or write the printer's stored settings (EEPROM) without explicit approval.
- The Control window (`PrinterControl.swift`) sends motion/heat/print commands only when
  Sagar presses a button, with locks during a job and confirmations for risky actions.
  Keep those locks when changing it. Claude never triggers those commands while testing.
- A long-running process must own the serial port during host-driven prints. Never
  reopen the port mid-print.

## Slicing

- PrusaSlicer profile: `ender3v2_bltouch_dd_pla.ini` (PLA 210/205 °C, bed 60 °C, 0.2 mm
  layers, retraction 0.8 mm @ 35 mm/s with 0.2 mm Z-hop, start G-code heats the bed, then
  `G28`, `G29` with the nozzle at 150 °C). `remaining_times = 1` so files carry `M73` hints.
- Built-in slicing (0.5.0, `Sources/Junction/Slicing/`): Junction drives a separately
  installed PrusaSlicer (default) or OrcaSlicer through its CLI, behind `SlicerEngine`.
  Never bundle a slicer in Junction.app (both are AGPL-3.0); Settings › Slicer downloads
  the official release for the user instead. See docs/SPEC.md §6a.
- Test file: 3DBenchy, 240 layers, about 1h51m, 13.06 g. Its G-code has no `M73` lines
  (sliced before that setting was on).

## Roadmap

- **v0.2 (done, 0.2.0):** 3D G-code view (SceneKit, `ToolpathScene.swift`), auto-match
  file from a watch folder, remember port/file, auto-reconnect, finished state, Pace fix.
  Menu bar status and notifications (`MenuBar.swift`, `Notifier.swift`) from v0.3 also shipped.
- **v0.6 (0.6.0):** Print History (`PrintHistory.swift`, `HistoryView.swift`), done folder,
  start time, print view colour from `; filament_colour`, heat-tinted temperature tiles,
  guidance (`Guide.swift`), launch screen with the tagline "Simplifying 3D printing
  for the masses" (exact wording, Sagar's choice), power check (heaters that don't warm), background G-code loading
  with `GCodeCache`. Next: Slice writes the filament colour; MQTT events to House Agent.
- **v0.4 (0.4.0):** Print Queue (`PrintQueue.swift`, `QueueView.swift`) with three print
  methods: upload to the printer's SD over USB with M28/M29 then print (Sagar's default),
  stream over USB (optional; `HostJob.swift` does line numbers, checksums, resend and `ok`
  flow control), copy to an SD card in a USB reader on the Mac. Claude adds files through
  `junction-mcp` (`Sources/JunctionMCP`), a stdio MCP server that only writes to the
  queue's inbox and can't start prints.
- **Firmware (M115, 2026-12-08):** Creality "Marlin V1.0.7" (Oct 25 2022). SDCARD, SD_WRITE,
  LONG_FILENAME, EMERGENCY_PARSER, AUTOREPORT_TEMP, AUTOLEVEL, Z_PROBE, ARCS, BABYSTEPPING,
  EEPROM = 1. BINARY_FILE_TRANSFER, AUTOREPORT_SD_STATUS, AUTOREPORT_POS, PROGRESS,
  HOST_ACTION_COMMANDS, RUNOUT = 0. So uploads use ASCII M28 with 8.3 names, and SD
  progress comes from polling M27 (`M27 S3` does nothing).
- **Later:** a separate safety watchdog with power-cut authority (smart plug);
  camera snapshots (UniFi Protect via Scrypted); calibration loops; per-filament profiles.

## Design principles

- Small and native. Prefer Apple frameworks (SwiftUI, Charts, SceneKit) over dependencies.
- Keep the safety logic simple and separate from the clever parts.
- Iterate in small, working versions.
