# Junction User Guide

Junction is a Mac app for the Creality Ender 3 V2 3D Printer. It connects over the printer's USB
cable, shows what the printer is doing, keeps a queue of prints, and can send prints to
the printer. This guide covers everything in Junction 0.6. For short help on one topic,
press ⌘? or any ? button in the app. For a narrated ten-minute walk-through, see
**The Junction tour** below.

_Last updated for version 0.6.0, build 161._

## Contents

- Getting Started
- The Junction tour
- Before you start
- Connecting to the printer
- Watching a print
- The print queue
- Four ways to print
- Simulate
- Slicing models
- The Model Marketplace (Beta)
- Connecting Claude
- Watch folders
- Print History and the done folder
- The power-off check
- Printer Control and the Console
- The BLTouch
- Updating the firmware
- Settings
- About Junction
- Feedback and ratings
- Keyboard shortcuts
- Troubleshooting

---

## Getting Started

The first time you open Junction, a set of **Getting Started** cards walks you through
setup, each with a sketch:

1. **Welcome**: what Junction does.
2. **Plug in the printer and add an SD card**: connect the printer to the Mac with a USB
   data cable, switch it on, and push an empty microSD card into the printer's card slot.
3. **Connect to the printer**: choose the `usbserial-…` port and press **Connect**.
4. **Ask Claude for something to print**: the easiest way to start. Claude designs a
   model and sends ready-to-print G-code to your Print Queue, with no slicing needed.
   **Connect to Claude…** sets it up. Claude can't start a print; you press Print.
5. **Print from the queue**: Junction puts the file on the card, then prints from it.
   **Open Print Queue** opens the queue.
6. **Slice your own models (optional)**: for model files of your own. **Set Up Slicer…**
   opens Settings › Slicer, where you pick PrusaSlicer or OrcaSlicer and Junction
   downloads it. You don't need a slicer to print what Claude makes.
7. **You're ready to print**: **Watch the Tour** or **Open the Guide**.

Use **Next** and **Back**, the arrow keys, or the dots to move between cards. **Skip** or
Esc closes them. Open them again any time from **Help › Getting Started**. People
updating from an earlier build see What's New instead.

## The Junction tour

A narrated video, about ten minutes long, walks through Junction: connecting, watching a
print, the Print Queue and the ways to print. Open it from **Help › Watch the Junction
Tour**, the **Watch the tour** button at the top of the About window, or **Watch the tour**
in the Junction Guide (⌘?). It opens on YouTube in your web browser, so you need to be
online to watch it.

## Before you start

- **Mac:** macOS 14 Sonoma or later, Apple silicon or Intel.
- **Printer:** a Creality Ender 3 V2 3D Printer running Marlin firmware, connected with a USB cable.
  Junction is set up for a BLTouch and a 220 × 220 mm bed.
- **First launch:** builds aren't notarised yet, so macOS may block the first launch. Open
  System Settings › Privacy & Security and press **Open Anyway** next to Junction.

Junction never heats, moves or starts anything on its own. Every action that does asks
you first, and movement is locked while a print is running.

## Connecting to the printer

1. Plug the printer into the Mac with its USB cable and turn the printer on.
2. Open the connection row at the bottom of the sidebar.
3. Pick the printer's port. It is named `usbserial-…`. Press the rescan arrow if the
   list is empty.
4. Press **Connect**. The row turns green and temperatures start to arrive.

Connecting doesn't restart the printer, so it's safe to connect while a print is
already running. Junction remembers the port, connects at launch, and reconnects by
itself within a few seconds if the cable comes out. Turn that off in Settings › Printer.

Only one app can use the port at a time. If Junction says "The port is in use by another
app", quit the other app (for example a slicer or terminal that has the printer open).

## Watching a print

Start a print from the printer's own screen or from Junction, and the main window shows:

- a progress ring with the percent done,
- the current layer and total layers,
- time left, the finish time, the start time and time elapsed,
- filament used so far,
- **Pace**, how fast the print is running against the slicer's estimate,
- nozzle and bed temperatures, tinted from blue (cold) to red (hot). Click a temperature
  tile for a 15-minute chart.
- a 3D view of the print. Printed layers are solid, the rest a faint ghost, and a red dot
  marks the nozzle. Drag to orbit, scroll to zoom, and use the layer slider to look
  inside.

For layers and times, Junction needs the same G-code file the printer is running. Prints
sent from Junction load it automatically. For prints started from the printer's screen,
open the file with **Open** in the toolbar (or drop it on the window), or set a sliced-files
folder in Settings and Junction finds the file whose size matches. If the sizes don't
match, Junction says so and shows only the printer's own progress.

The toolbar along the top of the main window has **Open** (load a G-code file),
**Simulate**, **Control**, **Slice**, **Queue**, **History** and **Console**.

The **Now printing** card in the sidebar has **Pause**, **Resume** and **Stop**. Stop
always asks first.

Closing the window keeps Junction running in the menu bar, where its icon shows the
percent and time left. Click it for layer, finish time and temperatures. Junction also
sends a notification when a print finishes or stops, when the connection drops mid-print,
and when the printer reports an error.

## The Print Queue

The **Print Queue**, in the sidebar and as a window (⌘J), is one list that knows what's
on the printer's SD card. It has three groups:

- **Ready on the card:** queued files already on the printer's card. **Print** starts one
  straight away, with no copying.
- **Waiting to go on the card:** queued files that aren't on the card yet. **Put on card**
  copies one without printing; **Upload all to card** copies them all, one after another.
  **Put on card and print** does both. Print over USB is in the right-click menu.
- **Only on the card:** files on the card that aren't in the queue, for example ones you
  copied another way. Print them, or delete them to tidy up.

The top item in each group is next.

- **Add prints** by pressing + or dragging .gcode files onto the main window or the Print
  Queue window, by double-clicking a .gcode file in Finder (or right-click › Open With ›
  Junction), by slicing a model with Slice, by downloading G-code from the
  Marketplace (Beta), or by asking Claude.
- **Links for AI agents.** Any agent that can write a G-code file and open a link can queue
  it, with no setup: `junction://queue?file=~/Downloads/cube.gcode`. Optional extras:
  `&name=` (what the queue calls it), `&note=`, and `&source=Muse` (shows "From Muse").
  Agents can also just open the file with Junction (`open -a Junction cube.gcode`). Either
  way the file only joins the queue; nothing prints until you press Print. In the App Store
  version, Junction asks you to confirm the file the first time a link points at it.
- **Reorder** by grabbing a row by its ≡ handle and dragging it up or down within its
  group, in the sidebar or the Print Queue window. Or right-click a file and choose
  **Move to Top**, **Move Up**, **Move Down** or **Move to Bottom**. In the Print Queue
  window, the selected file also has **Move Up** and **Move Down** buttons (⌥⌘↑ and ⌥⌘↓)
  and shows its place in its group. Files move within their group: Ready on the card or
  Waiting to go on the card.
- **Rename** by editing the title. Add a note if you like.
- **Remove** with right-click › Remove, the trash button or the Delete key.
- **Print** by selecting an item and pressing Print, or right-click it. Junction confirms
  before anything heats or moves.

The printer can't write to its card while it's printing from it, so uploads wait until
the printer is free. To keep work lined up, put files on the card between prints (Upload
all to card), and leave **Put the next file on the card when a print finishes** on (in
the Print Queue window and Settings › Print Queue): when a print ends, Junction copies the
next waiting file while you clear the bed.

Junction reads the card when it connects and after every upload, print and delete; the
refresh button reads it again. Each item shows its layers, the slicer's time, filament,
where it came from and a 3D preview. The printer must be connected and idle to print or
upload.

When a print from the queue finishes, it leaves the Print Queue, its file is deleted from
the card and its G-code moves to the done folder. Print History can put it back in the
queue.

## Four ways to print

| Method | Best for | Mac needed during the print? |
|---|---|---|
| Put on card and print | Almost everything (the default) | No, once it has started |
| Put on card | Lining up prints for later | No |
| Print over USB | Short prints and quick tests | Yes, awake and connected |
| SD card in a Mac card reader | Very large files | No |

### Put on card and print (recommended)

Junction copies the file onto the printer's SD card over USB, then starts it from the
card. The copy is slow, a few KB a second, so a large file can take several minutes; the
banner shows the speed and time left. Once the print starts it runs from the card, so it
carries on if the Mac sleeps, restarts or the cable comes out. Junction gives files on the
card short names (for example `CABLECLI.GCO`) because the printer needs them.

### Put on card

The same copy, without starting the print. The file moves to **Ready on the card**, where
Print starts it at once. **Upload all to card** does this for every waiting file. The
confirmation for Put on card and print also offers this option.

### Print over USB (streaming)

Junction sends the G-code line by line as the printer works, with checksums and automatic
resends, and keeps the Mac awake until it ends. It starts at once with no upload wait,
but the Mac must stay on and connected for the whole print, and Junction must keep
running: a sleep, crash, quit or loose cable stops it. If you quit Junction during a USB
print, it asks first, and **Stop Print and Quit** stops the print properly before quitting.
If Junction closes unexpectedly, the next time it opens, History lists the print as
failed with the layer and height it reached. Stopping a USB print turns the heaters off, lifts the nozzle and turns the
motors off. Find it in the right-click menu, or under **More** in the Print Queue window.

### SD card in a Mac card reader

If the printer's SD card is in a card reader on the Mac, choose **Copy to an SD card in
the Mac** under More. Junction copies the file at full speed and ejects the card. Put the
card back in the printer and start the print from the printer's screen. Junction still
follows it over USB and loads the right file by itself.

### The SD card in the Print Queue

There's no separate SD card list: the Print Queue shows the card. Hidden files that a
Mac or PC leaves on the card (the Mac Trash, `._` files, Spotlight and similar) aren't
shown. Tick **Show hidden files** under Only on the card (or in the Print Queue window's
top bar) to see them, dimmed with a crossed-out eye. When a print that Junction started or
uploaded finishes, Junction deletes that file from the card so it doesn't fill up.
Stopped or failed prints are kept, and files you start from the printer's own screen are
never deleted. Turn this off in Settings › Printer.

- **Delete:** under Only on the card, right-click a file and choose **Delete…**, or use
  **Delete all…**. To delete several, ⌘-click or ⇧-click to pick them, then right-click
  one of them. Junction asks before deleting, and deleting can't be undone. You can't
  delete while a print or upload is running.
- **Delete all and hidden files:** Delete all asks **Delete 12 files?** with a checkbox,
  **Also delete 35 hidden files (Mac Trash, ._ files, Spotlight)**. It's off unless you
  tick it. If the card holds only hidden files, Delete all offers to delete those.
- **How deleting works:** Junction deletes one file at a time and waits for the printer
  to finish each one, however long it takes (up to 30 seconds a file; a full card can
  take several seconds each). It shows **Deleting 12 of 47…** under the Print Queue in
  the sidebar and at the top of the Print Queue window. Any file that failed is tried
  once more at the end. Then Junction reads the card again and reports how it went: for
  example **Deleted all 47 files from the card**, or how many were deleted, which failed
  and why (with the printer's own message), and any that are still there.
- **Folders stay behind:** the printer can delete files but not folders. After deleting
  hidden files, empty folders such as `.Trashes` may remain on the card. They take no
  space and stay hidden. To remove them, put the card in a Mac and delete them there.
- **Print:** right-click a file and choose **Print…**.

Each file shows its size and, where it's known, the date it was put on the card. The
printer's firmware may not report dates, so Junction remembers the date of every file it
uploads; other files show just their size. Files can't be renamed over USB.

## Simulate

Simulate plays a G-code file back on screen at 60×, 300× or 1000× without a printer.
Use it to check the layers, the time and the 3D view before you print.

1. Load a file with **Open** in the toolbar, by dropping it on the window, or by choosing a queue item.
2. Press **Simulate** in the toolbar, or pick a speed from its menu.
3. Press **Stop Simulation** whenever you like.

No G-code yet? Choose **Help › Try a Sample Print**. Junction loads a 20 mm cube sliced
for the Ender 3 V2 3D Printer and plays it back at 300×.

Nothing is sent to the printer, temperatures are made up, and simulations aren't
recorded in History. While a real print is running the button reads "Printer in use".
If the printer is connected, Junction steps away from it during the simulation and
reconnects afterwards. Set the default speed in Settings › General.

## Slicing models

Junction doesn't include a slicer. It drives a free slicer that you install, through its
command line, and adds the result to the queue.

### Set up a slicer (once)

Open Settings › Slicer and follow the three steps:

1. **Choose** PrusaSlicer (recommended) or OrcaSlicer.
2. **Install.** Junction finds an installed copy, or press **Download and install** to get
   the latest release from the slicer's official GitHub page. It checks the app's
   signature before copying it to Applications.
3. **Test.** Junction slices a 20 mm cube to make sure everything works.

**OrcaSlicer must be opened once first.** OrcaSlicer sets up its printer profiles the first
time it runs. Press **Open OrcaSlicer**, choose Creality › Ender-3 V2 in its setup, then
quit it and come back. Until then the test and slicing won't work. PrusaSlicer needs no
extra step.

### Slice a model

1. Open **Slice** (⇧⌘S) and drop in STL, 3MF or OBJ files, or press **Open in Slice** on a
   Marketplace download.
2. Turn or scale the models if needed. A model that doesn't fit the bed turns red.
3. Pick a preset: **Standard** (0.2 mm), **Fine** (0.12 mm), **Draft** (0.28 mm) or
   **Strong** (4 walls, 40% gyroid infill). Adjust layer height, walls, infill, supports,
   adhesion, temperatures and speed, and save your own presets.
4. Press **Slice and add to queue**. The G-code lands in the Print Queue, ready to put on the card.

If slicing fails, Junction shows the slicer's own message; **Show slicer output** has the
full log.

## The Model Marketplace (Beta)

The Marketplace is a Beta feature: it works, but it's still rough, so it's hidden at
first. To use it, open Settings (⌘,) and turn on **Model Marketplace › Show the Model
Marketplace**. It then appears in the sidebar and in the Printer menu, marked **BETA**.
Turn the switch off to hide it again; your favourites and downloads stay.

The Marketplace (⇧⌘L, or Marketplace in the sidebar) opens MakerWorld and Printables
inside Junction. Each site keeps its own page and history, and sign-ins are remembered.
Type a web address, or words to search the current site, in the address field.

Download a model with the site's own button (including "Open in Bambu Studio" or "Open in
PrusaSlicer" links). Junction keeps the file, unpacks zips, and shows a card:

- **Open in Slice** for STL, 3MF and OBJ models,
- **Add to Print Queue** for G-code.

Star a page with ☆ to keep it under Favorites. The sidebar also lists your last 30
downloads. The Marketplace tab in Settings can open downloaded models in Slice straight away.

Junction never browses or downloads on its own; it only keeps files you download. Respect
each site's terms and each model's licence. Google sign-in may refuse to work inside an
app; signing in with email or Apple works.

## Connecting Claude

Junction can let Claude, Anthropic's AI assistant, add G-code to your print queue. Claude
can add files, list the queue and remove items. **Claude can never start a print or
control the printer.** Only you can.

Open **Junction › Connect to Claude…** (also in Settings › Claude and the Queue window).
The window shows four steps:

1. **Junction's Claude tools.** Junction checks its built-in connector works. Nothing to do.
2. **Claude Desktop.** If the Claude app is installed, press **Connect**. Junction adds
   itself to Claude's settings (keeping a backup of the old file), then offers to restart
   Claude so it notices.
3. **Claude Code (optional).** Only for people who use Claude Code, Anthropic's
   command-line tool. If it's installed, press **Connect**; if not, this step shows a dash
   and you can ignore it. Claude Desktop alone is enough.
4. **Muse Code (optional).** Only for people who use Muse Code, Meta's AI agent that runs
   in Terminal. Press **Connect** and Junction adds itself to Muse Code's settings
   (`~/.config/muse/settings.json`, keeping a backup). New Muse Code sessions can then use
   Junction; type `/mcp` in Muse to check. For the Muse app, use a watch folder (below).

### The Muse app and other agents

Some AI agents, like the Muse app from Meta, can save files on your Mac but don't use
Junction's connector. They can send prints through a [watch folder](#watch-folders): add
one such as **Junction Inbox** in Settings › Watch Folders, label it **Muse**, and ask the
agent to save the G-code it makes there, for example "Save it as cube.gcode in
~/Junction Inbox". The file appears in the Print Queue marked "From Muse".

Once connected, try asking Claude: "Add ~/Downloads/cube.gcode to my Junction print
queue." The file appears in the Print Queue marked as coming from Claude (or Muse), and you decide
when to print it.

### Where Claude's files go

Junction keeps everything in its own folder, `~/Library/Application Support/Junction/`,
not in your folders:

1. When Claude makes G-code (for example "make me a 20 mm test cube"), it hands the text
   straight to Junction, which saves it in **Queue/Inbox**. Claude is asked not to save a
   copy anywhere else.
2. If you point Claude at a file you already have, Junction **copies** it into the Inbox
   and leaves your original where it is.
3. Within a couple of seconds Junction moves it into **Queue/Files** and it appears in the
   Print Queue, marked as coming from Claude.
4. When the print finishes, the file is deleted from the printer's card and the G-code
   moves to the **Done** folder (Settings › Print Queue). Print History can put it back.

Settings › Print Queue shows these folders and opens them in Finder.

## Watch folders

A watch folder lets any app send Junction a file, with no setup in that app: a slicer's
export folder, your browser's downloads, an AI agent such as the Muse app, or a Dropbox or
iCloud folder that another computer saves into. Nothing prints until you press Print.

**Add a folder.** Open **Settings › Watch Folders** and press **Add Folder…** (you can make
a new folder in the panel), or press **Use Junction Inbox** to make a Junction Inbox folder
in your home folder. You can watch several folders. Each one has:

- a **switch** to pause it without removing it,
- a **label**, shown as "From …" on the queue items it adds (it starts as the folder's
  name; type something like **Muse** or **PrusaSlicer**),
- **Show** to open it in Finder, and **Remove** to stop watching it (nothing in it is
  deleted).

Junction's own folders (the queue, the sliced-files folder and the done folder) can't be
watch folders, so Junction never picks up its own files.

**What Junction does with a file.** Every couple of seconds Junction looks in each folder.
It waits until a new file's size stops changing, so a big download or a file still syncing
isn't read half-written. Then:

| File | What happens |
|---|---|
| G-code (`.gcode`, `.gco`, `.g`) | Joins the Print Queue, marked "From" the folder's label. |
| A model (`.stl`, `.3mf`, `.obj`) | Opens in the Slice window, so you can pick settings and slice it. Turn off **Open STL, 3MF and OBJ models in Slice** to leave models alone. |
| A sliced `.gcode.3mf` project (Bambu Studio, OrcaSlicer) | Not used: export plain G-code from the slicer instead. |
| Anything else, and hidden or half-downloaded files | Left alone. |

Junction keeps its own copy of every file it takes, then moves the original into an
**Added to Junction** folder inside the watch folder, so it's never added twice. Choose
**Move it to the Trash** under **After Junction takes a file** if you'd rather not keep
the originals. A file Junction can't use moves into **Couldn't Add**, next to a short
note saying why.

**Recent** in Settings lists the last files picked up and what happened to each, and a
notification tells you when a file arrives (turn it off with **Notify me when a file is
picked up**). Junction only watches while it's open; files saved while it's closed are
picked up the next time it opens.

## Print History and the done folder

**History** (⌘Y) lists every print that finished, stopped or failed while Junction was
connected: when it started, how long it took against the slicer's estimate, how much
filament it used, and whether it ran from the SD card or over USB. Search it, see totals,
and select a print to:

- **Print Again**, which puts its G-code back in the Print Queue (it never starts by itself),
- **Show in Finder**,
- **Remove** it from History.

If Junction closed unexpectedly during a USB print, the print shows as failed the next time
Junction opens, with the layer and height (Z) it reached.

A start time marked ≈ is estimated, because Junction connected after the print began.

When a queue print finishes, its G-code moves to the **done folder** and leaves the Print Queue.
Choose the folder, or turn this off, in Settings › Print Queue.

## The power-off check

The Ender 3 V2 3D Printer's control board can run on USB power alone. With the printer's power switch
off, it still answers Junction but can't heat. Junction watches for this: when a heater
is asked to warm and hasn't risen within 40 seconds, or the printer restarts within a few
seconds of being asked to heat (on USB power alone, switching a heater on usually makes
the board brown out and reboot, and you may hear a click or two), Junction shows a red
**Printer power looks off** banner in the main and Printer Control windows and a
notification, turns the heaters off, and stops the job (a USB
print is cancelled, and an SD print waiting to heat is aborted). The print is recorded as
failed in History.

Junction never heats the printer just to test, so it only notices while a heater has
been asked to heat. Switching the printer on also restarts it, but that doesn't count,
because Junction hadn't just asked it to heat.

Turn the printer on and start again. The banner clears once a heater warms, when you
dismiss it, or when you disconnect. Junction also warns when the printer itself reports
"Heating failed", "Printer halted" or "MINTEMP".

Junction can only spot this while a heater has a target, so it can't tell whether an
idle printer is switched on.

## Printer Control and the Console

**Control** (⌘K) is for hands-on jobs:

- **Motion:** home, jog the axes, turn the motors off.
- **Temperature and fan:** set nozzle (up to 260 °C) and bed (up to 100 °C), fan speed.
- **Extruder:** extrude and retract (the nozzle must be at least 180 °C).
- **Filament change** and **live tuning** of speed, flow and Z offset during a print.
- **SD printing:** list, start, pause, resume and stop SD prints.
- **BLTouch:** see and adjust the probe's **Z offset**, save it to the printer, and check
  the probe (below).
- **Bed mesh and settings:** home and probe the bed with the BLTouch (**Auto-level…**),
  **Show mesh** as a colour map, save settings to the printer.

Movement, extruding, leveling and starting prints are locked while a job is active.
Risky actions ask for confirmation.

Each card has a faint sketch of what it controls on its left, so you can find the
right card at a glance. The sketches are only pictures: clicking them does nothing.

The **Console** (⇧⌘K) shows everything sent to and received from the printer. You can type
commands at the `>` prompt; read-only ones go straight away, anything else asks first.
Firmware info, settings and bed mesh reports open in a sheet with a Copy button.

## The BLTouch

Junction is set up for a BLTouch probe. You don't need to level by hand: every print's
start G-code heats the bed, homes Z with the probe, probes a fresh bed mesh (`G29`) and
turns leveling on (`M420 S1`).

The **BLTouch** card in Printer Control (⌘K) has two parts:

- **Z offset** is the distance between the probe and the nozzle tip, read from the
  printer when the window opens (**Refresh** reads it again). The buttons change it in
  steps of 0.05 or 0.1 mm. More negative brings the nozzle closer to the bed: use it if
  the first layer doesn't stick, and go the other way if the nozzle scrapes. The new
  offset is used from the next homing, which every print does. It shows **Not saved**
  until you press **Save…**, which writes it to the printer's memory (`M500`) so it
  survives a restart. For a nudge during a print, use **Z offset** under Live tuning
  instead.
- **Probe** checks the pin. **Self-test** drops and lifts it 10 times; **Deploy** and
  **Stow** drop and lift it once; **Reset alarm** clears a blinking red light (stow
  afterwards). Only the pin moves. Keep the nozzle 10 mm or more above the bed first.

**Show mesh** in the Bed mesh card draws the bed as a grid seen from above, back at the
top: blue where the bed is low, red where it's high, with the spread between the lowest
and highest point. A spread under about 0.2 mm is normal; much more and the bed may need
its knobs adjusting.

The BLTouch controls are locked while a print or upload is running.

## Updating the firmware

The Ender 3 V2 installs new firmware from its SD card when you switch it on. Junction
can't install firmware over USB (the printer's USB upload only carries text, and a
firmware file isn't text), so it does everything around that step for you. Open
**Printer › Update Firmware…** or **Update firmware…** in Printer Control.

1. **Your printer.** Junction asks the printer which firmware it runs (`M115`, which is
   safe at any time) every time it connects. Choose your **main board**, 4.2.2 or 4.2.7:
   the printer can't report it, so look at the board under the bed's bottom cover, where
   the version is printed next to the Creality logo. Leave **A BLTouch or CR Touch probe
   is fitted** on if you have one.
2. **Get the firmware.** Pick one:
   - **Professional Firmware** is a free, community-maintained build that's updated a few
     times a year. Junction checks its releases (once a day after connecting, or **Check
     Now**) and says whether the release is newer than what your printer runs. **Download**
     fetches the file for your board and probe. It replaces the printer's menus with its
     own. It's made by mriscoc and a community of contributors, building on Marlin; the
     window links to their website, wiki, forum, Reddit and release notes, which are the
     places to thank them, ask questions and report problems. Builds marked UBL use Unified Bed Leveling: make and save a mesh once from the
     printer's menu, because the `G29` in Junction's start G-code doesn't probe a new
     mesh on UBL.
   - **Creality firmware** is what the printer came with. **Open Creality's Download
     Page**, download the file for your board (and BLTouch, if fitted), then **Choose
     Downloaded File…**. A .zip is fine; Junction finds the .bin inside.
3. **Copy it to an SD card.** Put a card in your Mac's card reader. It must be FAT32
   (MS-DOS FAT); 8 GB or smaller is safest. **Copy Firmware to Card…** puts the file in
   the card's top folder with a new short name, such as `FW161523.bin`. The printer skips
   a file name it has installed before, so every copy gets a fresh one. Other `.bin` files
   in the top folder move into an `old-firmware` folder so the wrong one can't be
   installed. Nothing is deleted.
4. **Install it.** Wait until nothing is printing. Press **Disconnect**, unplug the USB
   cable from the printer (the board keeps running on USB power otherwise, and won't
   restart), switch the printer off, put the card in and switch it on. The screen stays
   dark for 10 to 30 seconds while it installs; don't switch it off then. When the normal
   screen appears, plug the USB cable back in and connect: Junction reads the version and
   says whether the update worked. Then restore the default settings from the printer's
   menu, set the BLTouch Z offset again and level the bed.

If the screen stays dark or the version didn't change, copy the file to the card again
(it gets a new name) and repeat step 4. A file for the wrong board doesn't damage the
printer: install the right one the same way.

## Settings

Open Junction › Settings… (⌘,). Settings has seven tabs along the top. Each one scrolls if
it holds more than fits, and Settings opens on the tab you used last.

| Tab | What it does |
|---|---|
| General | **Appearance:** show the launch screen, show tips, and **Show All Tips Again**. **Simulation:** default Simulate speed, 60×, 300× or 1000×. |
| Printer | **Connection:** connect at launch and reconnect automatically. **SD card:** delete files from the card after they print. **Matching G-code:** the sliced-files folder Junction searches for the file the printer is running. It starts as Junction's own folder, where Junction's slicer saves; **Choose…** opens there, **Default** goes back to it, and **Show in Finder** opens it. |
| Print Queue | Put the next file on the card when a print finishes. Show the queue folder. Move finished prints to the done folder, and choose that folder. |
| Slicer | Choose, install and test PrusaSlicer or OrcaSlicer. Slice's **change in Settings** link opens this tab. |
| Claude | Connection status and **Set Up…** for Connect to Claude. |
| Watch Folders | Folders other apps save prints into, each with a switch and a label; what to do with the original after Junction takes it; whether models open in Slice; notifications; recent activity. See [Watch folders](#watch-folders). |
| Marketplace (Beta) | Show the Model Marketplace (off at first). While it's on: open downloaded models in Slice straight away, show the downloads folder, sign out of the sites. |

The print view's colour is set in the 3D view itself: **Filament** draws the model in
one colour (green by default, or pick your own, or tick **From G-code** to use the
colour the slicer wrote), and **Line type** colours walls, infill and supports separately.

## What's New

The first time you open a new build of Junction, a **What's New** window lists what changed
since the build you used last. Press **Continue** to carry on, or **All Release Notes…**
for the full history in About. Help › **What's New in Junction** shows it again any time.

## About Junction

Junction › **About Junction** opens a window with four tabs: **User Guide** (this guide),
**The Story** (why Junction exists), **Release Notes** (every change, newest first) and
**Future Features** (what isn't built yet). Its header has **Watch the tour**, **Rate
Junction** and **Send feedback**.

## Feedback and ratings

**Send feedback.** Help › **Send Feedback…** (also in About and the Junction Guide) opens a
short form. Pick **Something's wrong**, **An idea** or **A question** and write your
message. Two boxes decide what goes with it:

- **Include app and Mac version** (on): Junction's version and build, your macOS version
  and your Mac's model, such as `Mac14,2`. No names or serial numbers.
- **Include the recent printer log** (off): the last 200 lines from the Console, mostly
  temperatures, progress and SD card file names. Press **Preview** to read it first.

**Open in Mail** puts it all in a new email in your mail app, so you can read or change it
before you send it. Junction doesn't send anything itself. No mail app? **Copy** copies the
message and the address to paste anywhere.

**Rating Junction.** After your second successful print, macOS may ask once whether you'd
like to rate Junction on the App Store. You can ignore it, and it won't ask again for that
version. You can also rate it any time with **Rate Junction** in About.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘J | Print Queue |
| ⌘K | Printer Control |
| ⇧⌘K | Console |
| ⌘Y | Print History |
| ⇧⌘S | Slice |
| ⇧⌘L | Model Marketplace (when turned on in Settings) |
| ⌘, | Settings |
| ⌘? | Junction Guide (short help) |

## Troubleshooting

- **No printer in the port list.** Check the cable carries data (some charge-only cables
  don't), try another USB port, and press rescan.
- **"The port is in use by another app".** Quit any slicer or terminal that has the
  printer open.
- **Layers and time are blank.** Load the same G-code the printer is running, or set a
  sliced-files folder in Settings.
- **"Following by progress" note.** The copy on the SD card is a little different in size
  from what Junction expected. The print view, layer and time still follow the print but
  can be slightly off. Nothing is wrong with the print.
- **"Printer power looks off".** Turn the printer's power switch on; USB alone can't heat.
- **The upload is slow.** That's the printer's USB speed. For big files, use an SD card
  in a Mac card reader.
- **OrcaSlicer test fails.** Open OrcaSlicer once, add Creality › Ender-3 V2, quit it,
  then test again.
- **Claude doesn't see Junction.** Restart the Claude app after connecting, and press
  **Check again** in Connect to Claude.
