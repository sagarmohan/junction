# Changelog

All notable changes to Junction. Each version gets a `## [x.y.z] - YYYY-MM-DD` section;
the release workflow copies that section into the GitHub Release notes.

## [Unreleased]

### Added
- **Update Firmware.** Printer › Update Firmware… (also in Printer Control) is a guided
  firmware update for the Ender 3 V2. Junction reads which firmware the printer runs
  (`M115`, on every connect), checks once a day for a new release of the community
  Professional Firmware and downloads the right file for your main board (4.2.2 or 4.2.7)
  and probe, or takes a file you downloaded from Creality. It copies the file to an SD
  card in your Mac's card reader under a fresh name (older firmware files on the card are
  moved into an old-firmware folder, nothing is deleted), then walks you through the
  power-cycle that installs it, and tells you whether the printer came back with the new
  version. Junction never installs firmware over USB. Professional Firmware is credited
  to mriscoc and its contributors, with links to their website, wiki, forum, Reddit and
  release notes.

### Fixed
- **Opening the tour video crashed Junction** (build 90 and later), which also stopped any
  USB print. The tour now lives online (an unlisted YouTube video) and Watch the tour opens
  it in your browser, so the app no longer plays video itself and is about 25 MB smaller.
- **Quitting during a USB print or an upload asks first.** Stop Print and Quit stops the
  print the same way the Stop button does (heaters off, nozzle lifted) before quitting.
- **USB prints cut off by a crash are recorded.** While a USB print runs, Junction saves its
  progress every 10 seconds; if Junction closes unexpectedly, the next launch adds the
  print to History as failed with the layer and Z height it reached.
- Closing the serial port no longer drops DTR (HUPCL is cleared), so quitting or a crash
  can't reset boards that restart on DTR and kill an SD print.

### Added
- **Open .gcode files with Junction, and junction:// links.** Double-click a .gcode file
  (or Open With › Junction) and it joins the Print Queue. Any AI agent, Muse included, can
  queue a file it made by opening `junction://queue?file=~/path/print.gcode` (optional
  `&name=`, `&note=` and `&source=Muse`). Nothing prints until you press Print.
- **Watch folders: any app can send Junction a print.** Settings › Watch Folders: add one
  or more folders (or press **Use Junction Inbox** to make one in your home folder) and
  give each a label. Anything that can save a file can then hand Junction a print with no
  setup: a slicer's export folder, a browser download, an AI agent like the Muse app, or a
  Dropbox or iCloud folder. Junction waits until a file stops changing, then G-code joins
  the Print Queue marked "From" the folder's label, and STL, 3MF and OBJ models open in
  Slice. Junction keeps its own copy and moves the original into "Added to Junction" (or
  the Trash, if you choose). A file it can't use, such as a sliced .gcode.3mf project,
  moves into "Couldn't Add" with a note saying why. Settings shows what was picked up
  recently, and a notification says when a file arrives. Nothing prints until you press
  Print.
- **Muse Code can use Junction too.** Connect to Claude now has a fourth, optional step for
  Muse Code, Meta's AI agent that runs in Terminal. Press **Connect** and Junction adds
  itself to Muse Code's settings (keeping a backup), so Muse can add G-code to your Print
  Queue, list it and remove items, just like Claude. Like Claude, it can never start a
  print. Files Muse adds are marked "From Muse". For the Muse app, use a watch folder.
- **Try a Sample Print** (Help menu). Plays a built-in 20 mm cube, sliced for the Ender 3 V2
  3D Printer, in Simulate at 300×, so you can see the print view with no printer or files.
- **Getting Started cards.** The first time Junction opens, seven cards with hand-drawn
  sketches walk through setup: plug the printer in over USB with an empty SD card in it,
  connect, ask Claude for something to print (the easiest start, no slicing needed),
  print from the queue (on the card, then print), and optionally slice your own models.
  Buttons on the cards open Connect to Claude, the Print Queue, Settings › Slicer, the
  tour video and the Guide. Reopen them from Help › Getting Started. On a fresh install
  they take the place of the launch screen and What's New.
- **Send Feedback.** Help › Send Feedback… (also in About and the Junction Guide) opens a
  short form for a problem, an idea or a question. It opens a pre-filled email in your
  mail app, with your app and Mac version (on by default) and the recent printer log
  (off unless you tick it, with a preview). Junction sends nothing itself.
- **Rate Junction.** After your second successful print, macOS may ask once per version
  whether you'd like to rate Junction on the App Store. Rate Junction in About does it
  any time.
- **BLTouch card in Printer Control.** Shows the probe's Z offset (read from `M503`),
  adjusts it in 0.05 or 0.1 mm steps (`M851`), and saves it to the printer (`M500`, with
  a "Not saved" reminder until you do). Probe buttons run the self-test, deploy and stow
  the pin, and clear a BLTouch alarm (`M280`). Locked while a job is active.
- **Bed mesh colour map.** Show mesh draws the `M420 V` grid from above, blue for low and
  red for high, with the lowest, highest and spread.
- **The Junction tour video.** A narrated walk-through of Junction (about ten minutes)
  opens in your browser (it's an unlisted YouTube video). Watch it from Help › Watch the Junction Tour, the Watch the tour
  button in About, or the Junction Guide (⌘?).
- **Delete hidden files from the SD card.** Delete all asks "Delete 12 files?" with a
  checkbox, **Also delete 35 hidden files (Mac Trash, ._ files, Spotlight)**, off unless
  you tick it. **Show hidden files** lists them, dimmed. The printer can't delete folders,
  so empty hidden folders such as `.Trashes` may stay on the card; they take no space.

### Changed
- **Printer Control looks friendlier.** Each card has a faint hand-drawn sketch of what it
  controls on its left, beside the buttons: the moving print head, a thermometer, hotend
  and fan, sliders and a speed dial, the filament spool and extruder gears, the BLTouch
  probe touching the bed, and a bed mesh. The window is wider to make room.
- **Printer Control has modern controls to match.** Cards are soft rounded panels;
  buttons are rounded with icons, with each card's main action in green and saves to the
  printer's memory in orange. Step size, extrude amount and Z nudges are chips;
  temperatures, speed and flow use −/+ pills; jogging uses a round arrow pad with a
  separate Z column. Every button still sends the same command, with the same locks.
- **The same look in every window.** The main window, Print Queue, History, Slice,
  Settings, Connect to Claude, Guide, Marketplace, Feedback, About, the Console and the
  menu bar panel now use the rounded buttons, soft panels, green chips and −/+ pills
  from Printer Control. Light mode uses deeper colours so text stays easy to read.
- **About has a new order.** Its tabs are now User Guide (shown first), The Story,
  Release Notes and Future Features. The Spec tab is gone; the full spec stays with the
  source code.
- **Ready for other people's printers.** Personal details and names were taken out of the
  app, The Story, Future Features and the release notes, and the print view's reset
  button now says "Back to the default green". The printer is called the "Ender 3 V2 3D
  Printer" throughout the app, its documents and the Claude connection.
- **New app ID for public release.** Junction's bundle ID is now
  `com.junctionprint.junction`. Your settings are copied over the first time it opens.
  macOS may ask again to allow notifications, and Marketplace sites may ask you to sign
  in again.
- **Settings now has tabs and fits any screen.** It was one long page that could run past
  the bottom of the display with no way to scroll, hiding the slicer's Test it step.
  Settings now has General, Printer, Print Queue, Slicer, Claude and Marketplace tabs, like
  other Mac apps. Each tab is a modest size and scrolls if its content is taller. Settings
  reopens on the last tab you used, and Slice's "change in Settings" link opens the Slicer tab.
- **The sliced files folder now defaults to Junction's own folder** instead of None
  (`~/Library/Application Support/Junction/Slicing/Output`, where Junction's slicer saves).
  In Settings › Printer › Matching G-code, **Choose…** opens there instead of Downloads, **Default**
  goes back to it, and **Show in Finder** opens it.
- **The Model Marketplace is now an optional Beta, off by default.** Turn it on in
  Settings › Marketplace › Show the Model Marketplace. While it's on, it appears in
  the sidebar and the Printer menu (⇧⌘L) with a BETA badge, and its window is marked
  Beta too. Turning it off hides it again and closes its window; favourites, downloads
  and sign-ins stay.
- The leveling card is now **Bed mesh and settings** and says that every print probes a
  fresh mesh. Live tuning's Z offset (babystep) help says how to keep a change for later.
- **Reordering the Print Queue is easier to find.** Rows show a ≡ drag handle. Right-click
  a file for Move to Top, Move Up, Move Down and Move to Bottom. The Print Queue window
  shows the selected file's place in its group with Move Up / Move Down buttons (⌥⌘↑ / ⌥⌘↓).

### Fixed
- **The power-off check now catches preheating with the printer switched off.** On USB
  power alone the printer restarts the moment it's asked to heat, which wiped the heat
  target before the 40-second check could finish, so no warning appeared. Junction now
  treats a restart right after a heat command as "Printer power looks off", and the
  warning also shows in the Printer Control window.
- **Delete all on the SD card now deletes everything.** Junction deletes one file at a
  time and waits for the printer to finish each one, up to 30 seconds (a full card can
  take several seconds per file), instead of moving on after 6 seconds. Its background
  status checks pause while it deletes, so a reply to one can't be mistaken for the
  delete's. Files that fail are tried once more. Progress shows as "Deleting 12 of 47…",
  and the report at the end says how many were deleted, which failed and why (in the
  printer's words), and anything still on the card.
- **Hidden files on the card stay hidden.** Mac Trash files on some cards (for example in
  a folder the printer calls TRASHE~7 rather than TRASHE~1) showed up in the list as if
  they were prints.
- **The print view now follows prints Junction put on the SD card.** It needed the card's
  copy to be exactly the size Junction worked out, and when it wasn't, the model sat
  still while the print ran. A size within 2% now counts as the same file, and positions
  are scaled to fit, so the view, layer, time left and filament follow the print. A note
  under the progress says when it's following by progress, and the Console records the
  card's real size.
- A file Junction started is still deleted from the card after it finishes when the
  card's size is slightly different.

## [0.6.0] - 2026-12-08

### Added
- **Print History** (toolbar History, Printer → Print History…, ⌘Y). Every print that
  finishes, stops or fails is kept with its start time, how long it took against the
  slicer's estimate, filament used and how far it got. Totals at the top. **Print Again**
  puts a print back in Up next.
- **Done folder.** When a print from the queue finishes, its G-code leaves Up next and
  moves to the done folder. Choose the folder or turn this off in Settings › Print queue.
- **Start time** on the dashboard, next to the finish time, with how long ago it began
  (marked "about" when Junction joined a print already running).
- **Print view can follow the G-code's filament colour.** Tick *From G-code* under the
  print view to draw a file in the colour its slicer wrote (`filament_colour`). It's off
  by default, so the model stays Bambu green, or the colour you pick.
- **Built-in guidance.** Tips appear the first time you meet a feature (getting started,
  which way to print, managing the queue, Simulate, History) and the **Junction Guide**
  (Help menu, ⌘?) explains each in full, including when to upload to the printer's card,
  when to stream over USB and when to use a card in the Mac. Hide or bring back tips in
  Settings › Appearance.
- **User Guide.** A full guide to Junction for new users: connecting, the four ways to
  print, the queue, Simulate, slicing, the Marketplace, Connecting Claude, History, the
  power-off check, Settings, shortcuts and troubleshooting. Read it in About › User guide
  or Help › Junction User Guide. The Junction Guide (⌘?) gained topics for the
  Marketplace, Claude and the power check, and links to the full guide.
- **Launch screen** with the icon and the tagline "Simplifying 3D printing for the masses".
  It fades after a moment or with a click, and can be turned off in Settings › Appearance.

### Changed
- **One Print Queue.** The sidebar's Up next and SD card sections, and the Queue window,
  are now one **Print Queue** that checks the printer's card. It groups items as **Ready
  on the card** (Print starts them at once, with no copying), **Waiting to go on the card**
  (Put on card, Put on card and print, Upload all to card, Print over USB) and **Only on
  the card** (files the queue doesn't know, to print or delete).
- **Upload all to card** copies every waiting file, one after another, while the printer is
  free. **Put the next file on the card when a print finishes** (on by default) copies the
  next one while you clear the bed. The printer can't write to its card mid-print, so
  uploads always wait for it to be free.
- "Upload to SD only" is now **Put on card**, and printing a queued file that's already on
  the card no longer copies it again.
- **Upload to SD only** is now a button next to Upload to SD and print in the Queue
  window (it was under More), and the print confirmation offers it too, so you can put a
  file on the card without starting it. The sidebar has it too: right-click an Up next
  item, or select one and press Upload to SD Only in the Now printing card.
- **Connect to Claude, step 3** is now "Claude Code (optional)" and says plainly that
  it's only for Claude in Terminal. When Claude Code isn't installed the step shows as
  skipped instead of offering a command.
- **SD card file management.** Right-click a file on the printer's card to delete it, or
  ⌘-click and ⇧-click to pick several and delete them together (always with a
  confirmation, never during a print). The **+** in the SD card header uploads a G-code
  file from the Mac to the card without starting it. Files show the date they were put on
  the card where it's known (files Junction uploaded, or all files on firmware that
  reports dates).
- **What's New** appears once after each new build with what changed since the build you
  last opened; Help › What's New in Junction shows it again.
- **Toolbar buttons show their names** next to their icons (Open, Simulate, Control,
  Slice, Queue, History, Console), in the main, Queue and History windows, so you don't
  have to hover to find out what they do.
- **The story** in About is rewritten for anyone who uses Junction: why it exists.
- **Power check.** With the printer switched off, its board still runs on the USB
  cable's power, so it looked connected and ready. Now, if a heater is told to heat and
  hasn't warmed by 2° within 40 seconds, Junction shows "Printer power looks off", turns
  the heaters off so nothing heats by surprise when power returns, stops a print that was
  waiting to heat, and sends a notification. It also explains the printer's own "Heating
  failed" stop.
- **Junction keeps the printer's port to itself** while connected. Another app that tries
  to open it gets "port busy" instead of quietly sharing the connection, which could
  scramble a print Junction is sending. If another app already has the port, Junction
  says so plainly.
- **Temperature tiles warm up with the heat:** a cool blue wash at room temperature turns
  amber, orange and then red as the nozzle or bed reaches printing temperature. The
  temperature chart has the same scale behind it.
- **Big files open faster.** G-code is read in the background (the window stays usable and
  shows "Reading…"), a file read recently opens instantly (queue files are read ahead),
  and building the 3D view does far less work.

### Fixed
- **OrcaSlicer slicing** failed with "run found error, exit". Orca only sets up its
  printer profiles the first time its app is opened, so Settings › Slicer now says when
  that's still needed, with Open OrcaSlicer and Check again buttons. Junction also points
  Orca at its data folder and uses the right PLA profile for the Ender 3 V2 3D Printer.
- Slicer errors now show the slicer's own explanation instead of a generic last line.

## [0.5.0] - 2026-12-08

### Added
- **Slicing** (toolbar Slice button, Printer → Slice a Model…, ⇧⌘S). Drop in an STL, 3MF
  or OBJ and it appears on the Ender 3 V2 3D Printer's bed. Rotate it in quarter turns, scale it,
  or remove it, and add more models. A short settings panel covers layer height, walls,
  infill and pattern, supports, skirt or brim, nozzle and bed temperatures and speed.
  Presets (Standard, Fine, Draft, Strong) can be changed and saved under your own names.
  **Slice and add to queue** puts the G-code straight into the Print Queue. Layers preview
  shows the sliced result, with the time, filament and layer count. "More settings in
  PrusaSlicer…" opens the models in the slicer itself.
- **Settings › Slicer:** pick PrusaSlicer (recommended) or OrcaSlicer, let Junction
  download the official release from GitHub and install it (or point it at one you
  already have), then slice a test cube. Junction doesn't include a slicer; it runs the
  one you install.
- **Model Marketplace** (Printer → Model Marketplace…, ⇧⌘L, or Marketplace in the
  sidebar): browse MakerWorld and Printables inside Junction. Sign in as usual and click a
  model's Download button; Junction keeps the file and offers **Open in Slice** (or **Add
  to Up Next** for G-code). Zips are unpacked so you can pick the part. Star pages to keep
  them as favourites; recent downloads are listed in the sidebar. Settings has a switch to
  open downloads in Slice right away, the downloads folder and Sign Out.

### Changed
- **Redesigned main window** in the standard macOS style:
  - A native sidebar with **Print** at the top: a *Now printing* card (progress, layer,
    time left, Pause/Resume/Stop, or Print for the selected file), then **Up next** (the
    queue; right-click to print, show or remove, drag to reorder), **Marketplace**,
    **SD card** (the card's files in their own scrolling area, about five rows tall, with
    system files such as the Mac's hidden Trash folder left out; right-click to print), and **Watching** (the G-code Junction tracks). Each section
    collapses from its header and remembers how you left it.
  - The printer connection is one row at the bottom of the sidebar showing its status
    ("Connected · usbserial-110"). Click it to expand the port picker, Connect and
    auto-connect.
  - Open G-code, Simulate (with a speed menu), Control, Queue and Console are in the
    window toolbar.
  - Nozzle and bed temperatures are tiles on the dashboard; click one for the 15-minute
    chart.
- **Tidy SD card:** when a print Junction started or uploaded finishes, Junction deletes
  the file from the card. Stopped or failed prints are kept, and prints started from the
  printer's own screen are never touched. Turn it off in Settings › Printer.
- **Settings window** (Junction → Settings…, ⌘,): auto-connect, the sliced-files folder
  (Choose…/Clear), the print queue's folder (Show in Finder), the Claude connection
  (status and Set Up…) and the default simulation speed.

## [0.4.0] - 2026-12-08

### Added
- **Print Queue** (Printer → Print Queue…, ⌘J, the sidebar or the menu bar). Prints wait
  here in order. Drag to reorder, delete, rename, add with + or by dropping files. Each
  one shows layers, slicer time, filament and a 3D preview.
- **Print from the queue**, three ways:
  - **Upload to SD and print** (default): Junction writes the file onto the printer's SD
    card over USB, then starts it from the card. The print doesn't depend on the Mac,
    and the file stays on the card. Copying is slow (about 2–4 KB/s), so a Benchy takes
    roughly 15–30 minutes before it starts.
  - **Print over USB**: starts straight away and streams the file. The Mac must stay on
    and connected; Junction keeps it awake until the print ends. Pause, resume and stop
    (stop halts the queued moves at once, turns the heaters off and lifts the nozzle).
  - **Copy to an SD card in the Mac** (a USB card reader) and eject it, to carry over.
  Every print asks for confirmation first. Uploads use 8.3 file names, like
  `CABLECLI.GCO`.
- **Claude can add prints to the queue.** Junction ships `junction-mcp`, a small local
  MCP server. **Junction → Connect to Claude…** (also in the Queue window) walks through
  it: it checks the server works, connects Claude Desktop (adding Junction to its config,
  with a backup, and offering to restart Claude) and Claude Code (for all projects), and
  shows an example to try. Claude can add G-code (from a file or text), list the queue
  and remove items. Items from Claude are marked "From Claude". Claude can't start a
  print.
- Prints Junction uploaded, or copied to a card, are recognised when they run and the
  dashboard follows them with the right file automatically.

## [0.3.2] - 2026-12-08

### Fixed
- **Console no longer floods with polling.** Temperature and SD progress reports, the
  polls that ask for them and bare "ok" lines are hidden by default ("Hide status
  reports"). An Auto-scroll checkbox stops the scrolling so you can read, and Copy puts
  the shown lines on the clipboard. Clear empties it. The console keeps 1,000 lines.

### Added
- **Report sheets.** In the Control Panel, Firmware info (M115), Show settings (M503) and
  Show mesh (M420 V) open a sheet with just the printer's reply (no polling noise) and a
  Copy button, instead of writing into the console.

## [0.3.1] - 2026-12-08

### Changed
- **Print controls moved to the main window.** A Print panel under the dashboard lists
  the SD card (refreshed automatically on connect) with Start, Pause, Resume and Stop.
  They're no longer in the Control Panel.
- **One console, terminal style.** The console is now its own window, with green text on
  black and a `>` prompt. Open it with the Console button at the bottom left of the main
  window or Printer → Console (⇧⌘K). The Control Panel and sidebar no longer have their
  own console.

## [0.3.0] - 2026-12-08

### Added
- **Printer Control window** (Printer → Control Panel…, ⌘K, the sidebar or the menu bar):
  - **Motion:** home all or one axis, jog X/Y/Z by 0.1, 1, 10 or 50 mm, move to the bed
    centre, motors off, live position.
  - **Temperature and fan:** set or turn off nozzle and bed, preheat PLA (210°/60°) or
    PETG (235°/80°), cool down, fan speed.
  - **Extruder:** extrude or retract 5–50 mm once the nozzle is at 180°, and filament
    change (M600).
  - **Live tuning:** print speed, flow and Z offset (babystepping), usable mid-print.
  - **Print from the SD card:** list files, start, pause, resume and stop.
  - **Bed leveling and settings:** BLTouch auto-level, show the mesh, save settings to the
    printer, firmware info and settings report.
  - **Console** with a command box.
- **Safety:** while a print is running or paused, motion, homing, extrusion, leveling and
  starting another print are locked. Jogging unlocks per axis only after homing. Starting
  or stopping a print, auto-leveling, saving to the printer, filament change and any
  non-read-only custom command ask for confirmation. Temperatures are capped at 260° and
  100°.

## [0.2.5] - 2026-12-08

### Added
- **About Junction** (app menu and menu bar panel) now has four sections: release notes,
  the story of how Junction came about, the full spec, and future features. They're read
  from `CHANGELOG.md`, `docs/STORY.md`, `docs/SPEC.md` and `docs/ROADMAP.md`, which are
  bundled into the app.
- A build number: the git commit count, shown in About as "Version x.y.z (build n)".

## [0.2.4] - 2026-12-08

### Changed
- The print view's main scheme is now **Filament**: the model is drawn in your filament
  colour, Bambu green (#00AE42) by default, shaded darker at the bottom. The layer being
  printed shows in a contrasting colour picked automatically (pink for green).
- A colour picker under the view sets the filament colour; Reset goes back to green.
  The choice is remembered.

### Planned
- Match the print view to the loaded filament automatically, from the slicer's
  `filament_colour` in the G-code, and later from per-filament profiles.

## [0.2.3] - 2026-12-08

### Changed
- **Print view colours.** New default "Orange" scheme: the whole model in Junction
  orange, darker at the bottom and brighter at the top, with the layer being printed
  in cyan so it stands out. A switch under the view picks "Line type" instead.
- "Line type" colours: inner walls are now near-white instead of pale yellow, which was
  hard to see. Gap fill and skirt are muted grey.

## [0.2.2] - 2026-12-08

### Changed
- **Higher-fidelity print view.** Every extrusion line is now drawn as a lit 3D bead at
  the slicer's real line width and layer height, so you can see individual perimeters and
  infill lines. Lines are coloured by type (external perimeter, perimeter, infill, solid
  infill, top, bridge, skirt, support…) with a colour key under the view. Walls are warm
  (orange outer, yellow inner) and everything inside is cool (cyan infill, blue solid
  infill, light blue top), so outlines stand out. Remaining lines
  show as a faint ghost.
- While a print is running on the printer, the Simulate button reads **Printer in use**.

### Added
- **App icon:** an orange gradient junction mark on graphite, plus a matching menu bar
  icon that adapts to light and dark menu bars.

## [0.2.1] - 2026-12-08

### Fixed
- **Simulate print works while connected.** It was greyed out whenever the printer was
  connected. Now it's only unavailable during a real print: the simulation pauses the
  printer connection and reconnects when it ends or you stop it.
- 3D view frames the model instead of the model plus the purge line, so it fills more of
  the view.
- Layer slider no longer draws a tick for every layer.

### Changed
- 3D view shades layers from dark (bottom) to light (top), with a subtle alternation, so
  the shape reads better.
- Stat tiles stretch to fill the window width.
- Simulations don't post a "Print finished" notification.

## [0.2.0] - 2026-12-08

### Added
- **3D print view.** The G-code's extrusion moves in 3D: printed layers solid, remaining
  layers faint, the current layer split where the nozzle is, and a red nozzle marker.
  Drag to orbit, scroll or pinch to zoom, a layer slider, a "Hide remaining" toggle and
  a reset-view button.
- **Auto-match the G-code file.** Choose your sliced-files folder once. When a print is
  running, Junction loads the .gcode there whose size matches the SD card job.
- **Menu bar status.** Shows percent done and time left; click it for layer, ETA and
  temperatures. Closing the window keeps Junction running in the menu bar.
- **Notifications** when a print finishes, stops early, loses its USB connection, or the
  printer reports an error (such as thermal runaway).
- Junction remembers the last port and G-code file, and connects at launch.
- Automatic reconnect after an unplug, and auto-reports are re-armed after the printer
  reboots. A checkbox turns this off.
- A clear finished state, with the finish time and total print time.

### Fixed
- "Pace vs. slicer" shows "—" when no matching file is loaded (it said "On estimate").

## [0.1.1] - 2026-12-08

### Changed
- Renamed the app from End Game to Junction (window title and bundle ID).
- `./make-app.sh` now builds `build/Junction.app` and installs it in `/Applications`
  (`--no-install` to skip).

### Added
- Private GitHub repo with a macOS build check on every push.
- Release workflow: running it from the Actions tab (or tagging `vX.Y.Z`) builds a `Junction-X.Y.Z.dmg` installer and
  publishes a GitHub Release with these notes.

## [0.1.0] - 2026-12-08

First version, built in Claude chat as End Game.

### Added
- Watches an SD-card print over USB (Marlin `M27`/`M155` auto-reports).
- Maps the printer's byte position in the loaded G-code to progress, layer, filament
  used, time left and finish time, with a pace-adjusted ETA.
- Live nozzle and bed temperatures with a chart, a console, and a simulate mode.
