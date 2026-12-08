# Junction specification

_Version 0.3.2. Describes what the app does today and how. Kept up to date with every
release._

## 1. Purpose

Junction is a native macOS companion for a Creality Ender 3 V2 running Marlin. It watches
prints that were started from the printer's SD card over USB and shows progress, layer,
time remaining, finish time, filament used and temperatures, with a 3D view of the
print. On its own it only sends read-only commands; the Control window sends motion,
heating and print commands when Sagar presses a button.

## 2. Platform

| | |
|---|---|
| OS | macOS 14 Sonoma or later, Apple silicon or Intel |
| Language | Swift 5 mode, SwiftUI, Charts, SceneKit, UserNotifications |
| Dependencies | None outside Apple frameworks |
| Distribution | Ad-hoc signed `Junction.app`; `.dmg` on GitHub Releases |
| Bundle id | `com.sagarmohan.junction` |

## 3. Hardware assumptions

- Ender 3 V2 with BLTouch and direct drive, Marlin firmware.
- USB serial through a CH340 chip at 115200 baud, 8N1, no flow control. It appears as
  `/dev/cu.usbserial-*` (usually `cu.usbserial-1320`).
- Opening the port doesn't reset the board, so connecting mid-print is safe.
- Bed: 220 × 220 mm.

## 4. Printer communication

**Commands Junction sends** (all read-only, safe at any time):

| Command | When | Purpose |
|---|---|---|
| `M155 S2` | 2 s after connecting, after a board reboot | Temperature report every 2 s |
| `M27 S3` | Same | SD progress report every 3 s |
| `M105` | Fallback, if no temperatures for 6 s | One temperature report |
| `M27` | Fallback, if no SD report for 8 s | One SD progress report |

If no line arrives for 20 s, the auto-report commands are sent again.

**Lines Junction reads:**

| Line | Meaning |
|---|---|
| `T:205.1 /205.0 B:60.0 /60.0 …` | Nozzle and bed, current / target |
| `SD printing byte X/Y` | Position X in a Y-byte file |
| `Not SD printing` | No print running (paused, stopped or idle) |
| `Done printing file` | Print finished |
| `start` | Board rebooted; re-arm auto-reports |
| `Error:…`, `!!…` | Printer error; triggers a notification |

**Control window commands** (sent only when pressed):

| Area | Commands | Locked while a job is active |
|---|---|---|
| Motion | `G28 [X Y Z]`, `G91`/`G0 … F`/`G90` jog, `M84`, `M114` | Yes; jog also needs the axis homed |
| Temperature | `M104 S` (≤ 260), `M140 S` (≤ 100), `M106 S`/`M107` | No |
| Extruder | `M83`/`G1 E… F180`/`M82` (nozzle ≥ 180°) | Yes |
| Filament change | `M600` (confirm) | No |
| Live tuning | `M220 S`, `M221 S`, `M290 Z` | No |
| SD printing | `M20 L`, `M21`, `M23`+`M24` (confirm), `M25`, `M24`, `M524` (confirm) | Start and mount: yes |
| Leveling | `G28`+`G29`+`M420 S1` (confirm), `M420 V`, `M500` (confirm), `M115`, `M503` | Level and save: yes |
| Custom | anything; non-read-only commands need confirmation | No |

A job is active when the printer is SD printing, or a paused job hasn't finished.
Claude never presses these or sends such commands itself.

## 5. Progress and time

1. The loaded .gcode is parsed into per-line tables: byte offset → layer, cumulative
   filament and the slicer's remaining time.
2. Layers come from `;LAYER_CHANGE` / `;Z:` comments. Remaining time comes from `M73 R`
   hints when present, otherwise from a distance ÷ feedrate model scaled to the
   slicer's total estimate.
3. The printer's byte position is looked up in those tables (binary search).
4. **Pace:** wall-clock time is compared with the slicer's time since Junction started
   watching. After 120 s of slicer time, ETA = slicer remaining × pace (clamped to
   0.5–3×).
5. If the loaded file's size doesn't match the SD job, Junction warns and shows no
   file-based numbers.
6. **Finished:** on `Done printing file` or byte = total. Total time is measured if
   Junction watched from the first 2 % of the file, otherwise estimated.

## 6. Features

- **Connection:** port picker and rescan. Remembers the last port and connects at launch.
  Reconnects automatically every 3 s after an unplug, to the same port or to the only
  printer-like port. One checkbox turns both off.
- **Job:** open or drop a .gcode file. The last file reloads at launch.
- **Auto-match:** a chosen "sliced files" folder is scanned (at most every 15 s) for a
  .gcode/.gco/.g file whose size equals the SD job's; the newest match is loaded.
- **Dashboard:** progress ring, layer, remaining, elapsed / total time, finishes / finished
  at, filament used (g or m), pace vs. slicer, temperature readouts and a 15-minute chart.
- **3D print view (SceneKit):** every extrusion move is drawn as a lit bead with the
  slicer's width and height (`;WIDTH:`, `;HEIGHT:`). Printed layers are solid, remaining
  ones a faint ghost, the current layer splits at the nozzle, and a red sphere marks the
  nozzle. Orbit, zoom, layer slider, "Hide remaining", reset view. Colour schemes:
  *Filament* (default; the model in the filament colour, Bambu green #00AE42 by default,
  current layer in a contrasting colour) and *Line type* (by `;TYPE:`).
- **Simulate:** plays the loaded file back at 60×, 300× or 1000× using the slicer's
  timing. Disabled during a real print, when the button reads "Printer in use".
- **Menu bar:** Junction icon with percent and time left; a panel with layer, ETA and
  temperatures. Closing the window keeps Junction running there.
- **Notifications:** print finished, stopped early, connection lost mid-print, printer
  error. The same alert isn't repeated within a minute. Not sent for simulations.
- **About window:** release notes, the story, this spec and future features.
- **Print panel (main window):** SD card file list (listed on connect, Refresh, Mount
  card), Start (confirm), Pause, Resume, Stop (confirm).
- **Printer Control window:** motion, temperature and fan, extruder, live tuning,
  leveling and settings; see section 4.
- **Console window:** terminal style (green on black) log of everything sent and
  received (last 1,000 lines), with a `>` prompt. Read-only commands send straight away;
  others confirm. Status polling is hidden by default; Auto-scroll, Copy and Clear.
- **Report sheets:** Firmware info (M115), settings (M503) and bed mesh (M420 V) replies
  are collected until "ok" (5 s timeout) and shown in a sheet with Copy.

## 7. Stored settings (UserDefaults)

`lastPort`, `lastFilePath`, `autoConnect`, `watchFolderPath`, `printViewColors`,
`filamentColor` (hex).

## 8. Code layout

| File | Role |
|---|---|
| `JunctionApp.swift` | App, main window, menu bar extra, About window and menu |
| `PrinterModel.swift` | Connection, Marlin parsing, timing, auto-match, simulation, events |
| `SerialPort.swift` | POSIX serial port, line reader |
| `GCodeFile.swift` | G-code parser, per-line tables, toolpath and feature types |
| `ToolpathScene.swift` | SceneKit print view, colour schemes, legend |
| `ContentView.swift` | Main window UI |
| `MenuBar.swift` | Menu bar label and panel |
| `Notifier.swift` | Notifications |
| `AboutView.swift` | About window and a small Markdown renderer |
| `PrinterControl.swift` | Control commands, locks, SD file list |
| `ControlPanelView.swift` | Printer Control window |
| `PrintJobPanel.swift` | Print panel in the main window |
| `ConsoleView.swift` | Console window |

## 9. Build and release

- `./make-app.sh` builds `build/Junction.app` and installs it in `/Applications`.
  The version comes from `VERSION`; the build number is the git commit count.
- GitHub Actions builds every push on macOS. "Run workflow" on the Release action builds
  `Junction-x.y.z.dmg` and publishes a GitHub Release with that version's changelog.
- `CHANGELOG.md`, `docs/STORY.md`, `docs/SPEC.md` and `docs/ROADMAP.md` are bundled into
  the app and shown in About.

## 10. Non-goals (for now)

Network access, streaming prints over USB (the SD card does the printing), firmware
changes, other printers.
