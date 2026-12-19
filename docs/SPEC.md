# Junction specification

_Version 0.6.0. Describes what the app does today and how. Kept up to date with every
release._

## 1. Purpose

Junction is a native macOS companion for a Creality Ender 3 V2 3D Printer running Marlin. It watches
prints that were started from the printer's SD card over USB and shows progress, layer,
time remaining, finish time, filament used and temperatures, with a 3D view of the
print. It keeps a print queue that Claude can add files to, and prints from it by
uploading to the printer's SD card or streaming over USB. On its own it only sends
read-only commands; the Control and Queue windows send motion, heating and print commands
when the user presses a button and confirms.

## 2. Platform

| | |
|---|---|
| OS | macOS 14 Sonoma or later, Apple silicon or Intel |
| Language | Swift 5 mode, SwiftUI, Charts, SceneKit, UserNotifications |
| Dependencies | None outside Apple frameworks |
| Distribution | Ad-hoc signed `Junction.app`; `.dmg` on GitHub Releases |
| Bundle id | `com.junctionprint.junction` (was `com.sagarmohan.junction`; settings are copied over on first launch) |

## 3. Hardware assumptions

- Ender 3 V2 3D Printer with BLTouch and direct drive, Marlin firmware.
- USB serial through a CH340 chip at 115200 baud, 8N1, no flow control. It appears as
  `/dev/cu.usbserial-*` (for example `cu.usbserial-110`).
- Opening the port doesn't reset the board, so connecting mid-print is safe.
- Bed: 220 × 220 mm.

## 4. Printer communication

The port is opened `O_RDWR | O_NOCTTY | O_NONBLOCK`, then claimed with `ioctl(TIOCEXCL)`
so no other process can open it while Junction is connected; an open that fails with
`EBUSY` shows "The port is in use by another app…".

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
| BLTouch | `M503` (read offset), `M851 Z` (±0.05/0.1, clamped −6…+2), `M500` (confirm), `M280 P0 S120/S10/S90/S160` (self-test confirms) | Yes |
| Custom | anything; non-read-only commands need confirmation | No |

A job is active when the printer is SD printing, or a paused job hasn't finished.
Claude never presses these or sends such commands itself.

**Printing from the queue** (sent only after Print is pressed and confirmed):

Every line goes out as `N<n> <command>*<checksum>` (checksum = XOR of the bytes before
`*`), one line in flight, the next sent on `ok`. `Resend: n` sends line *n* again;
line-number and checksum errors are recovered this way. If nothing at all arrives for
30 s, the same line is sent again (Marlin skips a line number it has already run); after
five tries the job fails. `start`, `!!` and any other `Error:` stop the job. Comments,
blank lines and extra spaces are stripped before sending; lines over 80 characters are
refused. While a job runs, all other commands (temperature, speed, flow from the
Control window) go through the same numbered stream; the fallback polls stop. The Mac is
kept from idle-sleeping (`ProcessInfo` activity) until the job ends.

| Method | Sequence |
|---|---|
| Put on card and print (default) | `M110 N0`, `M27 S0`, `M28 NAME.GCO`, file lines, `M29`, `M23 NAME.GCO`, `M24` |
| Put on card | Same without `M23`/`M24` |
| Print from card (queue item already on the card) | `M23 NAME.GCO`, `M24` (no upload) |
| Print over USB | `M110 N0`, `M27 S0`, file lines, `M400` |
| Stop a USB print | Stop sending, `M410` (quick stop of queued moves), then `M104 S0`, `M140 S0`, `M107`, `G91`, `G1 Z10 F600`, `G90`, `M84` |
| Cancel an upload | `M29`, `M30 NAME.GCO` (deletes the partial file) |

Uploads only start once Marlin answers `M28` with `Writing to file`, so the file can never
be run as commands by mistake, and are refused if any line contains `M29`. Nothing else
can be sent during an upload (it would be written into the file). Names are 8.3, made from
the queue item's name (`Cable clip` → `CABLECLI.GCO`), with a digit added if the SD list
already has that name. Marlin writes each line plus CR LF, so the SD file is smaller than
the original; Junction keeps a map from SD bytes back to the original file, so layers,
time and the 3D view still work.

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
   file-based numbers. Near matches still count: a file Junction uploaded whose card size
   is within 2% of the expected size (`SDByteMap`), or a loaded file within 0.5% of the
   card's size. Positions are then scaled by size (`fileFollowsApproximately`), the
   dashboard says it's following by progress, and the Console notes both sizes once.
6. **Finished:** on `Done printing file` or byte = total. Total time is measured if
   Junction watched from the first 2 % of the file, otherwise estimated.

## 6. Features

- **Connection:** port picker and rescan. Remembers the last port and connects at launch.
  Reconnects automatically every 3 s after an unplug, to the same port or to the only
  printer-like port. One checkbox turns both off.
- **Job:** open or drop a .gcode file. The last file reloads at launch. Files are parsed
  on a background task (`loadFile(_:completion:)`; the sidebar and print view show
  "Reading…"), and `GCodeCache` keeps the last 3 parses keyed by path, size and
  modification date, so queue files (read ahead by the queue) open instantly.
- **Auto-match:** the "sliced files" folder (default `~/Library/Application Support/Junction/Slicing/Output`,
  where Junction's slicer saves; Settings can choose another) is scanned (at most every 15 s) for a
  .gcode/.gco/.g file whose size equals the SD job's; the newest match is loaded.
- **Dashboard:** progress ring, layer, remaining, started at (with "… ago" or "took …";
  "about" when estimated as now − elapsed because Junction joined mid-print; measured when
  first seen below 2 %), finishes / finished at, filament used (g or m), pace vs. slicer,
  temperature tiles and a 15-minute chart. Temperature tiles are tinted by `HeatColor`:
  fraction = (T − 25 °C) / (hot − 25 °C) with hot = 220 °C (nozzle) or 65 °C (bed), mapped
  blue → amber → orange → red; the chart's plot area has the same scale bottom to top.
- **3D print view (SceneKit):** every extrusion move is drawn as a lit bead with the
  slicer's width and height (`;WIDTH:`, `;HEIGHT:`). Printed layers are solid, remaining
  ones a faint ghost, the current layer splits at the nozzle, and a red sphere marks the
  nozzle. Orbit, zoom, layer slider, "Hide remaining", reset view. Colour schemes:
  *Filament* (default; the model in the filament colour, Bambu green #00AE42 by default,
  current layer in a contrasting colour) and *Line type* (by `;TYPE:`). In *Filament* mode
  the colour comes from the file's `; filament_colour = #RRGGBB` (first entry; PrusaSlicer's
  stock #29B2B2 is ignored) when *From G-code* is ticked (`filamentFromGCode`, default off, so files show
  Bambu green or the picked colour unless the user opts in),
  else from the colour picker.
- **Simulate:** plays the loaded file back at 60×, 300× or 1000× using the slicer's
  timing. Disabled during a real print, when the button reads "Printer in use".
- **Menu bar:** Junction icon with percent and time left; a panel with layer, ETA and
  temperatures. Closing the window keeps Junction running there.
- **Notifications:** print finished, stopped early, connection lost mid-print, printer
  error. The same alert isn't repeated within a minute. Not sent for simulations.
- **About window:** tabs in this order: User Guide (the default), The Story, Release
  Notes, Future Features. This spec isn't bundled or shown in the app. `AboutWindow.open(_:_:)`
  opens it at a section (What's New's All Release Notes… opens Release Notes). Its header
  has **Watch the tour**, **Rate Junction** and **Send feedback** buttons.
- **Send Feedback** (`Feedback.swift`, window id `feedback`, Help › Send Feedback… and
  About): pick Something's wrong / An idea / A question, write a message, and choose
  **Include app and Mac version** (on; Junction version and build, macOS version, Mac
  model identifier) and **Include the recent printer log** (off; the last 200 Console
  lines with the home folder shown as `~`, previewable). **Open in Mail** composes the
  email with `NSSharingService(.composeEmail)`, falling back to a `mailto:` link, then
  to copying it. Junction itself sends nothing, so it works in the App Sandbox and
  collects no data. Address: `Feedback.address`, junction@sagarmohan.com.
- **Rating prompt** (`RatingPrompt.swift`): each real print that finishes (not a
  simulation) adds to `successfulPrintCount`. From the second one, Junction calls
  `SKStoreReviewController.requestReview()` once per app version
  (`ratingPromptVersion`), 3 s after Junction is next the active app. Apple decides
  whether the prompt appears (at most three times a year, App Store copies only).
  **Rate Junction** in About opens the App Store review page when
  `RatingPrompt.appStoreID` is set, otherwise asks StoreKit.
- **Tour video:** a narrated walk-through (source `docs/junction-professional-voiceover.mp4`,
  about 24.6 MB, 9 m 48 s), hosted as an unlisted YouTube video. `VideoWindow.url` in
  `VideoView.swift` holds the link; Help → Watch the Junction Tour, About's header, the
  Guide window's sidebar and Getting Started open it in the default browser. Not bundled:
  build 90's in-app SwiftUI `VideoPlayer` aborted the app (AVKit wasn't linked).
- **User Guide:** `docs/USER-GUIDE.md`, bundled and shown in About › User Guide and by
  Help → Junction User Guide (and "Full User Guide" in the Guide window). One `##`
  section per feature, written for the public. Updated with every build that changes
  something a user sees, and its "Last updated" line bumped.
- **Main window layout:** native sidebar (Print: Now printing card with progress and
  Pause/Resume/Stop or Print for the selection; Print Queue (see below), whose "Only on
  the card" group is its own scroll area 5 rows tall, hiding system files
  (`SDFile.isSystemFile`: any folder whose 8.3 name starts TRASHE~, SPOTLI~, FSEVEN~,
  SYSTEM~, TEMPOR~ or DOCUME~, any long-path part starting with `.`, or an 8.3 name
  starting `_` when there's no long name) into `sdHiddenFiles`, shown dimmed when **Show
  hidden files** (`showHiddenSDFiles`) is on; ⌘/⇧-click multi-select; right-click
  Print… or Delete…, Delete all… (a sheet, `SDDeleteAllSheet`, with "Also delete N hidden
  files", off by default; only when connected with no print or upload running).
  `SDDeletion` sends one M30 at a time: it waits for "File deleted" or "Deletion failed" /
  "open failed", then the next `ok`, or 30 s; Junction's own M105/M27 fallback polling
  pauses during the batch (auto-reports stay on). Failed or unanswered files are retried
  once, then M20 L T checks the card and the report lists deleted, failed (with Marlin's
  message) and still-present files (`SDDeletionStatus` in the sidebar and Print Queue
  window; details also in the Console). Marlin can't delete folders, so empty hidden
  folders stay; + adds files to the queue; Marketplace (only when turned on, header marked BETA); dates from
  the `0x…` FAT timestamp that `M20 T` adds on firmware that supports it, else the upload
  time Junction stored in `sdUploadDates`); Watching = tracked G-code; each section
  collapses, state kept in `sidebar.*Expanded`) with a collapsible connection row at the bottom showing status. Toolbar:
  Open, Simulate (speed menu), Control, Slice, Print Queue, History, Console, each with icon and title. Detail: progress ring, stat
  tiles (layer, remaining, finishes at, elapsed, nozzle, bed, filament, pace; temperature
  tiles open a 15-minute chart) and the 3D print view. Start and Stop confirm first.
- **Slicing:** see section 6a.
- **Print History** (window `history`, ⌘Y, toolbar): `PrintHistory` stores `PrintRecord`s
  (name, start/end, whether the start was measured, outcome finished/stopped/failed, SD
  card or USB, progress, layers, slicer estimate, filament, G-code path, note) in
  `~/Library/Application Support/Junction/History/history.json`, newest first. During a USB
  stream, `checkpointStream` writes the would-be record (outcome failed, layer and Z in the
  note) to `History/usb-print-in-progress.json` every 10 s; `recordHistory` deletes it, and
  `PrintHistory` adds a leftover one at launch (Junction crashed or was killed mid-print).
  Quitting with an active host job asks first (`applicationShouldTerminate`) and cancels the
  job before quitting. A record is
  added once per print by `recordHistory` on finish (`markFinished`), stop (Stop button,
  "Not SD printing" mid-print, USB cancel) and USB failure; never for simulations. Table
  with search, totals, "vs. slicer", Print Again (adds the G-code back to the queue with
  source "History"; never starts a print), Show in Finder, Remove.
- **Done folder:** when a print from the queue finishes (`currentQueueItemID`, set when
  Junction starts or recognises a queue print), its G-code is copied to the done folder
  (`doneFolderPath`, default `~/Library/Application Support/Junction/Done/`) as
  `<name>.gcode` and the item leaves the queue (`moveFinishedToDone`, default on).
- **Guidance:** `Guide.swift`. Topics: getting started, which way to print, managing the
  queue, Simulate, history and the done folder, the SD card list, slicing, the
  Marketplace, connecting Claude, printer power. `TipCard`
  shows a topic's summary inline until dismissed (`tip.dismissed.<topic>`; all hidden by
  `tips.allHidden`); `GuideButton` (?) and Help → Junction Guide (⌘?) open the Guide
  window (`guide`) at a topic. Tips appear on the dashboard (getting started, or Simulate
  while simulating), the Queue window (queue, print methods) and History.
- **Power check:** the board runs on USB 5 V with the printer's mains off, so it answers
  but can't heat. `checkHeaters()` runs on every temperature report: when a heater's
  target is above 40 °C and more than 8 °C above its reading, it must rise 2 °C within
  40 s (re-armed after each rise). On USB power the board usually browns out and reboots
  as soon as a heater switches on, which also clears its targets, so a Marlin boot
  (`isBootLine`: "start", possibly garbled, "HMI_flag.language", "echo:Marlin") within
  10 s of a heat command (`isHeatCommand`: M104/M140/M109/M190 above 0) counts too. Either
  way `powerWarning` is set (red `PowerWarningBanner` in the main and Control windows,
  notification), and Junction sends M108 + M524 for an SD print waiting to
  heat, cancels a USB print, records it as failed in History, and sends M104 S0 and
  M140 S0. "Heating failed", "Printer halted" and "MINTEMP" lines set a similar warning.
  Cleared when a heater warms, on dismiss, or on disconnect. With no heater target the
  printer's power can't be detected.
- **What's New:** `WhatsNew.swift`. `docs/WHATS-NEW.md` (bundled) has one `## Build N`
  section per installed build, newest first. On launch, if `CFBundleVersion` is above
  `whatsNew.lastSeenBuild` and there are newer sections, a sheet shows them (up to 6; only
  the newest when nothing was recorded) instead of the launch screen, and the build is
  recorded. Help › What's New in Junction shows it again.
- **Getting Started:** `GettingStarted.swift`. Seven cards in a sheet (640×600): welcome,
  plug in USB + empty SD card, connect, ask Claude (the novice path: Claude makes the
  G-code, no slicing), print from the queue, slice your own (optional), ready. Shown at launch only on a fresh install (`gettingStarted.seen` false and no
  `whatsNew.lastSeenBuild`), in place of the launch screen and What's New, which is then
  marked seen. Help › Getting Started reopens it. Next/Back, arrow keys, the dots, Skip and
  Esc; card buttons open Settings › Slicer (`SettingsLink` after `SettingsTab.slicer.select()`), the Print Queue, Connect to Claude,
  the tour and the Guide. The sketches: plain SVG in `design/getting-started/`, turned by
  `scripts/sketch-art.py` into wobbled point lists in `GettingStartedArt.swift`, drawn by
  `SketchArt.swift` (Canvas, two pen passes, light and dark colours, small looping slide
  and blink animations, still under Reduce Motion). A generic bed-slinger printer, no
  maker's branding.
- **Launch screen:** an overlay on the main window once per launch with the icon, name,
  version and "Simplifying 3D printing for the masses"; fades after 2.2 s or on a click or
  key. `showLaunchScreen` (default on).
- **Settings window (⌘,):** a `TabView` of six panes, each a grouped `Form` 560 pt wide
  with a fixed height (240–560 pt) that scrolls when its content is taller, so no pane can
  outgrow the screen. The selected tab is stored in `settings.tab` (`SettingsTab`);
  Slice's "change in Settings" link sets it to Slicer and calls `openSettings`.
  General: appearance (launch screen, tips, show all tips again), default simulation speed.
  Printer: auto-connect, delete files from the SD card after they print, sliced-files
  folder. Print Queue: next file on the card, queue folder, done folder (move finished
  prints, Choose…, Show in Finder). Slicer: slicer setup. Claude: connection status and
  Set Up…. Marketplace: BETA; Show the Model Marketplace switch, off by default, with its
  options below while on.
- **Printer Control window:** motion, temperature and fan, extruder, live tuning,
  leveling and settings; see section 4 Each card has a faded line drawing of what it
  controls in a 150 pt column on its left, beside the controls (`ControlCardArt`: the same
  sketch pipeline as Getting Started, SVGs in `design/controls/`, generated into
  `ControlsArt.swift`; 20% opacity in light mode, 34% in dark, not clickable, hidden from
  VoiceOver, never animated). The window's minimum size is 1360 × 700 pt. Every row is a
  `ControlRow`: a 64 pt grey label column (empty when the row has no label), then its
  controls, so controls line up across rows; notes (`ControlNote`) indent to match. Light mode
  is tuned for WCAG AA contrast: grey-filled buttons, pills and jog buttons with a 28%
  black outline on near-white cards, a deeper green (#00873A) and amber (#A65200), and
  muted text at #5C5C5C (`ControlTheme`'s adaptive colours). Disabled controls show at
  50%. Every window's root gets `.junctionStyle()` (in `JunctionApp`): that button
  style as the default, `PanelGroupBoxStyle` for group boxes, the rounded font and the
  green tint. Segmented pickers outside toolbars are `ChipPicker`s and the Slice
  window's steppers are `ValuePill`s. Its look lives
  in `ControlStyles.swift`: soft rounded cards (`ControlCard`), rounded outlined buttons
  (`ControlButtonStyle`: solid green for each card's main action, orange outline for
  writes to EEPROM), chip rows (`ChipPicker`, `ChipButtonStyle`) for step, amount and Z
  nudges, −/+ value pills (`ValuePill`, clamped to the old stepper ranges) for heater
  targets, speed and flow, a round XY jog pad with a Z column, SF Symbols on buttons,
  and the rounded system font.
- **Console window:** terminal style (green on black) log of everything sent and
  received (last 1,000 lines), with a `>` prompt. Read-only commands send straight away;
  others confirm. Status polling is hidden by default; Auto-scroll, Copy and Clear.
- **Report sheets:** Firmware info (M115), settings (M503) and bed mesh (M420 V) replies
  are collected until "ok" (5 s timeout) and shown in a sheet with Copy. The mesh sheet
  also draws the bilinear grid as a colour map (`BLTouch.swift`, `BedMesh`).
- **Update Firmware window** (`Firmware.swift`, `FirmwareUpdateView.swift`; Printer ›
  Update Firmware…, and a button in Control's Bed mesh and settings card). `M115` is sent
  on every connect (read-only); any `FIRMWARE_NAME:` line is parsed into
  `FirmwareIdentity` (name, source URL, machine, build date from Marlin's `__DATE__`
  or a `YYYYMMDD` tag) and remembered in UserDefaults. Professional Firmware
  (`mriscoc/Ender3V2S1`) is the only Ender 3 V2 firmware with a release feed: Junction
  reads `releases/latest` from the GitHub API on opening the window and at most once a
  day after connecting (toggle in the window, on by default), and compares the release
  tag date with the installed build date (36 h slack). Asset choice: `Ender3V2-<422|427>-`
  plus `BLT` with a probe or `MM` without, preferring non-UBL and `.bin`. Creality
  firmware: link to Creality's download page plus Choose Downloaded File…. A credits box
  under Professional Firmware names mriscoc and contributors (built on Marlin) and links
  the repo, wiki, GitHub Discussions, r/Ender3v2Firmware and the releases page. `.zip` files
  are unpacked with `ditto`. Downloads go to `~/Library/Application Support/Junction/Firmware/<tag>/`.
  The board (4.2.2/4.2.7) is the user's choice, saved; the printer can't report it.
  Copy to card (FAT32 checked, >32 GB warned): other top-level `.bin` files move to
  `old-firmware/`, the file is copied as `FW<ddHHmm>.bin` (the bootloader skips a name it
  has flashed), the `._` sidecar is removed, optional eject. A pending flash is saved; the
  next M115 reply with a different `FIRMWARE_NAME` line reports success, the same line
  after 60 s reports that it didn't take. Junction never flashes or sends the `.bin` over
  USB (`M28` is text-only and `BINARY_FILE_TRANSFER` is 0 on stock firmware).
- **BLTouch card** (`BLTouch.swift`): the probe Z offset comes from the `M851` line of
  `M503`, sent when the Control window opens (not during an upload, stream or SD delete).
  Leveling on/off comes from `M420 S` / "Bed Leveling ON". "Settings Stored" clears the
  Not saved flag. `M280` only moves the pin; `M401`/`M402` are avoided because they can
  raise Z.
- **Print Queue** (sidebar section and window: Printer → Print Queue…, ⌘J, toolbar, menu
  bar): one ordered list, kept in step with the printer's SD card, in three groups.
  An item is *on the card* when it has an `sdName` (set by a Junction upload) and the
  last `M20 L` list has that 8.3 name (and the same size when both are known).
  **Ready on the card:** Print sends `M23`/`M24` at once. **Waiting to go on the
  card:** Put on card (upload only), Put on card and print, **Upload all to card**
  (uploads each waiting item in order, 2 s apart, stopping on a failure or cancel), Print
  over USB. **Only on the card:** `sdFiles` not claimed by any item; Print, Delete, Delete
  all. Drag reorders within a group (the group's slots in the full list are refilled); rows
  show a ≡ handle. Context menus have Move to Top / Up / Down / to Bottom (`PrintQueue.nudge`),
  and the Print Queue window's detail has Move Up / Move Down (⌥⌘↑ / ⌥⌘↓) with "Place n of m".
  **Put the next file on the card when a print finishes** (`autoUploadNext`, on by
  default): 10 s after a print finishes (after the finished file's M30), the first waiting
  item is uploaded. Uploads are refused while a print runs, because Marlin can't write to
  the card while printing from it. After an upload the new file is added to `sdFiles` at
  once, then M20 confirms. The card is read on connect, after uploads, prints and
  deletes, and from the refresh button. Window: same groups with a 3D preview per item,
  layers, slicer time, filament, source and note; rename by editing the title; a card-only
  file shows its size and date with Print and Delete. Under More: Print over USB, Copy to
  an SD card in the Mac and eject, Show in Dashboard, Show in Finder, Delete from the Card. A
  banner shows upload or print progress, speed and time left, with pause/resume (USB) and
  cancel. Printing needs the printer connected and idle; every print asks for
  confirmation.
- **Following queued prints:** a print Junction uploaded is recognised by its SD file size
  (exact, or the closest upload within 2%) and the original file loaded automatically; a file copied to a card on the Mac keeps
  its size and is matched the same way. A USB print drives the dashboard directly.
- **Claude integration (MCP):** `junction-mcp`, bundled in the app, is a stdio MCP server
  (JSON-RPC 2.0, newline-delimited, no dependencies). Tools: `add_to_queue` (`path` or
  `gcode`, optional `name` and `note`; checks it looks like G-code, 500 MB limit),
  `list_queue`, `remove_from_queue` (`id`). The tool description tells Claude to send G-code
  it made as `gcode` text and not to save it to disk first; `path` is for a file the user
  already has, which is copied and left where it is. It writes only to the queue's inbox
  (`Junction/Queue/Inbox`); the app moves files to `Queue/Files` and, after a print, to the
  Done folder. It never touches the printer.
- **Opening files and links** (`OpenHandler.swift`, `AppDelegate.application(_:open:)`):
  Info.plist (make-app.sh) imports UTI `com.junctionprint.gcode` (.gcode/.gco/.g, conforms
  to public.plain-text) with a Viewer document type at rank Default, and registers URL
  scheme `junction`. A file URL is added with source "Finder". `junction://queue?file=`
  takes a path (`~` expanded) or a `file://` URL, plus optional `name` (≤120 chars), `note`
  (≤500) and `source` (≤30, default "Link"). Missing files and other hosts show an alert.
  If the file can't be read (App Store sandbox), an Open panel at that file asks the user to
  confirm, which grants access. The last added item is selected, the app comes forward and
  the Print Queue window opens (ContentView stores its `openWindow` action in
  `OpenHandler.openWindow`). Never starts a print.
- **Watch folders** (Settings › Watch Folders, `WatchFolders.swift`, `WatchFoldersView.swift`):
  hand-off with no integration for any app that can save a file (slicer export folders,
  downloads, the Muse app, synced Dropbox/iCloud folders). A list of `WatchFolder`
  (`path`, `label`, `enabled`, `accessKey`; JSON in `watchFolders.list`), each remembered
  through `FolderAccess` under its own key (security-scoped in the App Store build). PR 14's
  single `queue.inboxFolder`/`queue.inboxFolderSource` is moved into the list once.
  `WatchFolders.shared.start()` (at launch) checks every enabled folder every 2 s, top level
  only, skipping hidden files, partial downloads (`.part`, `.crdownload`, `.download`,
  `.tmp`…) and folders. A file is taken once its size is non-zero and its size and
  modification date match the previous check. G-code → `PrintQueue.add(source: label)`;
  STL/OBJ/3MF → copied to `Slicing/Imported/` and opened with `SliceSession.open`, Slice
  window opened (setting `watchFolders.openModelsInSlice`, default on; when off, left in
  place); `.gcode.3mf` → refused with a reason. After a success the original moves to
  `Added to Junction/` (`name 2.ext` if taken) or the Trash (`watchFolders.afterAdding`);
  after a failure it moves to `Couldn't Add/` with a `.txt` note. A file that can't be
  moved is remembered for the session instead of deleted. The last 30 outcomes are kept
  in `watchFolders.recent`; `watchFolders.notify` (default on) posts a notification per
  file. Junction's own folders (queue, Slicing, done folder and anything inside them) are
  refused. Queue items whose source is a folder label get a "From …" badge with a tray icon.
- **Connect to Claude** (Junction menu, Queue window): four steps. (1) Runs
  `junction-mcp` with `initialize` and `tools/list` to check it answers. (2) Claude Desktop
  (bundle id `com.anthropic.claudefordesktop`): adds `mcpServers.junction.command` to
  `~/Library/Application Support/Claude/claude_desktop_config.json`, keeping other keys and
  a `.junction-backup` copy; refuses to touch a file that isn't valid JSON; offers to
  restart Claude if it's running. (3) Claude Code: finds `claude` in `~/.local/bin`,
  `~/.claude/local`, `/opt/homebrew/bin` or `/usr/local/bin` and runs
  `claude mcp add --scope user junction <path>` (removing an older entry first); without
  the CLI it offers the command to copy. Status is read from those config files and
  `~/.claude.json`. (4) Muse Code (Meta's terminal agent): shown when `muse` is in
  `~/.local/bin`, `~/.muse/bin`, `/opt/homebrew/bin` or `/usr/local/bin`, or
  `~/.config/muse/` exists. Adds `mcp_servers.junction` = `{transport: "stdio", command:
  <path>, args: []}` to `~/.config/muse/settings.json`, sets `schema_version: 1` if missing
  (Muse Code won't start without it), keeps a `.junction-backup` copy and refuses invalid
  JSON. The App Store build offers the snippet to copy instead. The Muse app has no MCP
  server setting, so it saves into a watch folder.
  `junction-mcp` reads `clientInfo.name` on `initialize`; a client whose name contains
  "muse" marks queued files with source "Muse", otherwise "Claude".
- **Model Marketplace (Beta)** (Printer → Model Marketplace (Beta)…, ⇧⌘L, or Marketplace in the
  sidebar). Hidden unless Settings › Marketplace › Show the Model Marketplace is on
  (`marketplace.enabled`, default off); with it off the sidebar section and menu item are
  gone, the window closes, and nothing else changes (Slice hand-off, downloads, favourites
  kept). While shown, the sidebar header, the Settings header, the window title, the
  window's toolbar and its Sites list carry an orange BETA badge (`BetaBadge`). Details: MakerWorld and Printables in Junction's own browser (WKWebView), one per site,
  each keeping its page and history. Sign-ins use the app's normal website data store, so
  they persist. Neither site has a public API and MakerWorld's terms forbid robots and
  scraping, so Junction never loads pages or files on its own: it only keeps files the user
  downloads with the site's own buttons. "Open in Bambu Studio / PrusaSlicer" links
  (`bambustudio://`, `prusaslicer://`, `orcaslicer://` with a `file=` address) download that
  file instead. Downloads go to `~/Library/Application Support/Junction/Marketplace/Downloads/`;
  zips are unpacked with `ditto` and searched for STL, 3MF, OBJ and G-code. A card offers
  **Open in Slice** (opens window `slice` and posts `JunctionOpenModelForSlicing` with
  `url`, `name`, `source`) or, for G-code, **Add to Print Queue**. Sidebar:
  sites, favourites (☆ in the toolbar) and the last 30 downloads. The address field takes a
  URL or a search on the current site. Sign-in pop-ups open in their own window. Google
  sign-in may refuse embedded browsers; email or Apple sign-in works.

## 6a. Slicing

Junction doesn't contain a slicer. It runs a slicer the user installed, PrusaSlicer
(recommended) or OrcaSlicer, through its command line. Everything slicer-specific is behind
the `SlicerEngine` protocol (`Slicing/SlicerEngine.swift`), so engines can be added or
removed without touching the UI.

**Licence.** PrusaSlicer and OrcaSlicer are AGPL-3.0. Junction only launches a separately
installed copy as another program and reads the G-code it writes, so Junction's own
licence isn't affected and Junction can be distributed without either slicer. Bundling a
slicer inside Junction.app would mean distributing AGPL software alongside it (offering
its source and keeping its licence), so don't bundle one.

**Settings › Slicer** (three steps, like Connect to Claude):
1. Choose PrusaSlicer or OrcaSlicer (`slicerKind` in UserDefaults).
2. Install: finds the app by bundle id or in `/Applications` and `~/Applications`, or the
   user picks one (`slicerApp.<kind>`). *Download and install* reads
   `api.github.com/repos/<repo>/releases/latest` (`prusa3d/PrusaSlicer`,
   `SoftFever/OrcaSlicer`), downloads the macOS .dmg (universal, else arm64/x86_64),
   mounts it with `hdiutil`, checks the app with `codesign --verify`, and copies it with
   `ditto` to `/Applications` (or `~/Applications`). An existing copy goes to the Trash.
3. Test: slices a 20 mm cube with the Standard preset and checks it has more than 10 layers.

**Base profile.** `ender3v2_bltouch_dd_pla.ini` (bundled in the app) holds everything the
panel doesn't show. Junction writes the panel's values into it:

| Panel | PrusaSlicer keys | OrcaSlicer keys |
|---|---|---|
| Layer height (0.12, 0.16, 0.20, 0.28) | `layer_height` | `layer_height` |
| Walls | `perimeters` | `wall_loops` |
| Infill %, pattern | `fill_density`, `fill_pattern` | `sparse_infill_density`, `sparse_infill_pattern` |
| Supports: none, from bed, everywhere | `support_material`, `support_material_buildplate_only`, organic style | `enable_support`, `support_on_build_plate_only`, `tree(auto)` |
| Adhesion: none, skirt, brim | `skirts`, `brim_width` (5 mm) | `skirt_loops`, `brim_type`, `brim_width` |
| Nozzle, bed °C | `temperature`, `bed_temperature`, first layer keeps the profile's offset (+5 °C nozzle) | `nozzle_temperature(_initial_layer)`, `*_plate_temp(_initial_layer)` |
| Speed: gentle 0.7×, normal, fast 1.25× | print speeds in mm/s scaled | wall, infill, top, support, gap, bridge speeds |

PrusaSlicer also gets `remaining_times = 1` (M73 hints) and `binary_gcode = 0`. It runs as
`PrusaSlicer --export-gcode --load junction.ini --output <name>.gcode model1.stl …`.
OrcaSlicer gets three JSON profiles that inherit its system profiles (`Creality Ender-3 V2
0.4 nozzle`, `0.20mm Standard @Creality Ender3V2`, `Generic PLA @Creality`),
with the BLTouch start G-code translated from the PrusaSlicer profile, and runs as
`OrcaSlicer --datadir … --slice 0 --arrange 1 --load-settings "machine.json;process.json"
--load-filaments filament.json --outputdir out --export-3mf junction.gcode.3mf models…`;
Junction takes `plate_1.gcode` from the folder or from the 3MF. Orca resolves `inherits`
in `<datadir>/system`, which the Orca app fills on its first launch, so Junction passes
`--datadir ~/Library/Application Support/OrcaSlicer` and, before slicing, checks that
`system/` exists and has the Creality profiles; if not, Settings › Slicer asks the user to
open OrcaSlicer once and pick Creality › Ender-3 V2. Error messages show the slicer's most
specific output line (not Orca's generic "run found error, exit"); the full output is
under "Show slicer output" in the Slice window.

**Slice window** (`slice`): models (STL binary/ASCII, OBJ, 3MF via `unzip` and the
`3D/3dmodel.model` mesh with build transforms) are drawn on the 210 × 220 mm printable area
in the filament colour; a model that doesn't fit (210 × 220 × 250 mm) turns red and
blocks slicing. Rotate in 90° steps about each axis, scale 50–200 %, reset, remove. Each
model is written as a binary STL standing on the bed, and the slicer arranges them.
Presets: Standard (the profile), Fine 0.12, Draft 0.28, Strong (4 walls, 40 % gyroid);
saved presets go to `~/Library/Application Support/Junction/Slicing/presets.json`. Output
G-code goes to `…/Slicing/Output/<name>.gcode`; *Slice and add to queue* adds it with
source "Junction" and a note listing the settings. Changing a model or setting clears the
last result. Other windows hand models over with `SliceSession.shared.open(url, name:,
source:)` or by posting `JunctionOpenModelForSlicing` with `url`, `name` and `source`.

## 7. Stored settings (UserDefaults)

`lastPort`, `lastFilePath`, `autoConnect`, `watchFolderPath`, `printViewColors`,
`filamentColor` (hex), `deleteSDAfterPrint` (default on: after a print Junction
started from the sidebar or an upload finishes, and the job's size matches that file,
send `M30 <name>` 3 s later; stopped jobs clear it), `slicerKind`, `slicerApp.prusa`, `slicerApp.orca`,
`marketplace.enabled` (default off), `marketplace.site`, `marketplace.favorites`, `marketplace.recent` (JSON), `marketplace.autoSlice`,
`filamentFromGCode`, `moveFinishedToDone`, `doneFolderPath`, `showLaunchScreen`,
`tips.allHidden`, `tip.dismissed.<topic>`, `watchFolders.*` (list, recent, afterAdding, openModelsInSlice, notify), `sidebar.*Expanded`, `successfulPrintCount`, `ratingPromptVersion`.

The queue lives in `~/Library/Application Support/Junction/Queue/`: `queue.json` (the
ordered items; written only by the app), `Files/` (a copy of each item's G-code) and
`Inbox/` (where `junction-mcp` drops `<id>.gcode` then `<id>.json`, or `<id>.remove`;
the app checks it every 2 s).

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
| `VideoView.swift` | Tour video window (AVKit) |
| `Feedback.swift` | Send Feedback window (pre-filled email) |
| `RatingPrompt.swift` | App Store rating prompt and Rate Junction |
| `PrinterControl.swift` | Control commands, locks, SD file list |
| `ControlPanelView.swift` | Printer Control window |
| `SettingsView.swift` | Settings window |
| `ConsoleView.swift` | Console window |
| `PrintQueue.swift` | Queue items, storage, Claude's inbox, file analysis and previews |
| `HostJob.swift` | Line sender (numbers, checksums, resend, ok flow) and G-code preparation |
| `PrinterQueue.swift` | Upload/stream/copy-to-card actions, SD byte mapping, 8.3 names |
| `QueueView.swift` | Print Queue window, job banner, 3D preview |
| `ClaudeSetupView.swift` | Connect to Claude setup, connection status |
| `OpenHandler.swift` | Opening .gcode files and `junction://queue` links |
| `WatchFolders.swift`, `WatchFoldersView.swift` | Watch folders: checking, ingesting, moving originals; Settings tab |
| `Slicing/SlicerEngine.swift` | Engine protocol, slicer kinds, process runner, chosen slicer and test |
| `Slicing/PrusaSlicerEngine.swift`, `OrcaSlicerEngine.swift` | The two engines |
| `Slicing/SlicerInstaller.swift` | Download, verify and install a slicer from GitHub |
| `Slicing/SliceSettings.swift` | Panel settings, presets, base profile |
| `Slicing/Mesh.swift` | STL/OBJ/3MF loading, transforms, binary STL writing |
| `Slicing/SliceSession.swift`, `SliceView.swift`, `BedScene.swift` | Slice window |
| `Slicing/SlicerSetupView.swift` | Settings › Slicer |
| `Marketplace.swift` | Model Marketplace sites, favourites, downloads, unzip |
| `MarketplaceBrowser.swift` | One site's WKWebView, download capture, sign-in pop-ups |
| `MarketplaceView.swift` | Marketplace window, download card, hand-off to Slice/queue, sidebar rows, Settings section |
| `PrintHistory.swift` | Print records, storage, reprint, done folder |
| `HistoryView.swift` | Print History window |
| `Guide.swift` | Guide topics, tip cards, Guide window |
| `LaunchScreen.swift` | Launch screen |
| `GettingStarted.swift` | Getting Started cards and Help menu item |
| `SketchArt.swift`, `GettingStartedArt.swift` | Sketch drawing and the generated card art |
| `JunctionMCP/main.swift` | `junction-mcp`, the MCP server for Claude |

## 9. Build and release

- `./make-app.sh` builds `build/Junction.app` and installs it in `/Applications`. It stops if
  Junction is open unless given `--replace-running` (then it quits Junction with an Apple
  event, so Junction's own print/upload prompt applies, waits up to 20 s, installs and
  reopens it), and it never installs while `usb-print-in-progress.json` exists.
  The version comes from `VERSION`; the build number is the git commit count.
- GitHub Actions builds every push on macOS. "Run workflow" on the Release action builds
  `Junction-x.y.z.dmg` and publishes a GitHub Release with that version's changelog.
- `CHANGELOG.md`, `docs/USER-GUIDE.md`, `docs/STORY.md` and `docs/ROADMAP.md` are bundled
  into the app and shown in About (with `docs/WHATS-NEW.md` for the What's New sheet).
  `docs/SPEC.md` stays in the repository only. The tour video is online, not bundled.

## 10. Non-goals (for now)

Network access beyond downloading a slicer from GitHub when asked and checking GitHub for firmware releases (the MCP server is local stdio only), flashing firmware over USB, other printers.
