# What's New

One section per build, newest first. Junction shows the sections newer than the build you
last opened, once, the first time a new build launches. Help › What's New in Junction
shows them again.

## Build 161

- **Watch folders.** Settings › Watch Folders: any app that can save a file can now send
  Junction a print. Save G-code into a watch folder and it joins the Print Queue; save an
  STL, 3MF or OBJ and it opens in Slice. The original moves into "Added to Junction" so
  it's never added twice. Nothing prints until you press Print.
- **Open .gcode files with Junction**, and `junction://queue?file=…` links, add the file to
  the Print Queue.

## Build 153

- **Every window now has the Printer Control look,** including Update Firmware.
- **Safer installs.** A new build is never installed while a USB print is running, and
  Junction is quit the normal way (so it can ask about a print or upload) and reopened.

## Build 148

- **Credit for Professional Firmware.** Update Firmware names the people who make it and
  links to their website, wiki, forum, Reddit and release notes.
- **Printer Control rows stay together.** Buttons such as Set, Off, Refresh and Filament
  change no longer drift to the far edge of a wide card, and the fan slider has no tick
  marks.

## Build 145

- **Printer Control has modern controls.** The buttons, steppers and sliders in each card
  have a cleaner new look to go with the sketches, in light and dark mode (with stronger contrast in light mode), with every row
  lined up. They do the same things, with the same locks during a print.

## Build 136

- **Printer Control sketches are easier to see.** Each card now shows its drawing in its
  own column on the left, with the controls on the right, so the buttons no longer cover
  it. The window is wider to make room.

## Build 133

- **Update the printer's firmware.** Printer › Update Firmware… finds new firmware for
  your board, downloads it, puts it on an SD card in your Mac's card reader and walks you
  through switching the printer off and on to install it. Junction then checks the printer
  really runs the new version. It never installs firmware over USB.
- **Printer Control looks friendlier.** Each card has a faint hand-drawn sketch of what it
  controls behind its buttons, fading out towards the controls.
- **Try a Sample Print.** Help › Try a Sample Print plays a built-in 20 mm cube in
  Simulate, so you can see the print view with no printer or files.

## Build 111

- **Fixed: opening the tour video crashed Junction.** If a print was running over USB,
  the crash stopped it. The tour is now online: Watch the tour opens it in your browser,
  and Junction is about 25 MB smaller.
- **Quitting during a USB print asks first.** A USB print stops if Junction quits, so
  Junction now asks before quitting, and stops the print properly (heaters off, nozzle
  lifted) if you go ahead. Prints on the SD card aren't affected: they keep going without
  Junction.
- **A USB print cut off by a crash shows in History.** It's listed as failed, with the
  layer and height it reached.

## Build 109

- **Getting Started cards.** New to Junction? Seven short cards, each with a hand-drawn
  sketch, show how to set up: plug in the USB cable, add an empty SD card, connect, ask
  Claude for something to print, and print it. Slicing your own models is there too, as
  an option. They open by themselves the first time Junction
  is installed. To see them now, choose **Help › Getting Started**.

## Build 103

- **Send feedback.** Help › Send Feedback… opens a short form for a problem, an idea or a
  question, then puts it in a new email for you to send. You choose whether to add your
  app and Mac version and the recent printer log.
- **Rate Junction.** A new button in About. After your second successful print, macOS may
  also ask once whether you'd like to rate Junction.
- **About has a new order.** User Guide comes first, then The Story, Release Notes and
  Future Features. The Spec tab is gone.
- Junction now calls the printer the **Ender 3 V2 3D Printer** throughout.

## Build 101

- **Settings fits on screen.** Settings is now split into tabs: General, Printer, Print
  Queue, Slicer, Claude and Marketplace. Each tab scrolls if it needs to, so the slicer's
  **Test it** button is never cut off. Settings remembers the tab you used last.

## Build 92

- **Sliced files have a home.** Settings › Matching G-code now uses Junction's own folder
  instead of None, and **Choose…** opens there rather than Downloads. Export G-code there
  and Junction finds the file the printer is running. **Show in Finder** opens it, and
  **Default** puts it back after you pick another folder.

## Build 91

- **The Marketplace is now an optional Beta.** It's hidden unless you want it. To bring
  it back, open Settings (⌘,) and turn on **Show the Model Marketplace**. It then shows
  in the sidebar with a BETA tag. Your favourites and downloads are still there.

## Build 90

- **BLTouch controls.** Printer Control has a new BLTouch card. It shows the probe's Z
  offset, lets you nudge it in 0.05 or 0.1 mm steps and save it to the printer, and has
  buttons to self-test, drop and lift the pin, and clear a red alarm.
- **See your bed's shape.** Show mesh now draws the bed as a colour map, blue where it's
  low and red where it's high, with the spread in millimetres.

## Build 89

- **The power-off warning now works when you preheat.** With the printer switched off,
  the board restarts the moment it's asked to heat, so the old 40-second check never got
  to finish. Junction now treats a restart right after a heat command as "Printer power
  looks off". Switching the printer on doesn't count. The warning also shows in the
  Printer Control window. Junction never heats the printer just to test.

## Build 84

- **Delete all clears the whole card.** Junction now waits for the printer to finish each
  delete before sending the next, however long it takes, and tries any that failed once
  more. You'll see "Deleting 12 of 47…", then a report: how many went, and which failed
  and why.
- **Delete the hidden files too.** Files the Mac leaves on the card (Trash, `._` files,
  Spotlight) stay hidden, but Delete all now has a box, **Also delete 35 hidden files**.
  Tick **Show hidden files** to see them in the list. The printer can't delete folders,
  so empty ones like `.Trashes` may stay; they take no space.

## Build 82

- **Change the order of the Print Queue.** Each file now has a ≡ handle you can drag up or
  down. You can also right-click a file and pick Move to Top, Move Up, Move Down or Move to
  Bottom. In the Print Queue window, select a file and use the Move Up and Move Down
  buttons, or ⌥⌘↑ and ⌥⌘↓. Files move within their group (ready on the card, or waiting).
- **Deleting from the card shows progress.** Delete all now goes one file at a time and
  shows "Deleting 3 of 12…". Afterwards Junction checks the card and tells you whether
  every file went, or which ones are still there.

## Build 79

- **Watch the Junction tour.** A narrated video walk-through of Junction is now built
  into the app. Open it from Help › Watch the Junction Tour, the Watch the tour button in
  About, or the Junction Guide (⌘?).

## Build 78

- **The print view follows your print again.** When the copy on the printer's SD card
  wasn't exactly the size Junction expected, the 3D model stood still during the print.
  Now it follows along, and so do the layer, time left and filament. If the sizes differ
  a little, a short note under the progress says so.

## Build 77

- **One Print Queue.** The sidebar's Up next and SD card sections are now a single
  **Print Queue** that checks the printer's card. It shows what's **Ready on the card**
  (Print starts it at once, no copying), what's **Waiting to go on the card**, and files
  that are **Only on the card** so you can print or delete them.
- **Put on card** (was Upload to SD only) and **Upload all to card**, which copies every
  waiting file one after another while the printer is free.
- **Next file on the card.** When a print finishes, Junction puts the next waiting file on
  the card while you clear the bed. Turn it off in the Print Queue window or Settings.
- Printing a queued file that's already on the card no longer copies it again.
- **Claude's files stay in Junction.** Claude now sends the G-code it makes straight to
  Junction instead of saving a copy in your folders first. Files you point it at are
  copied, and your original is left alone.

## Build 75

- **Manage the SD card.** Right-click a file in the sidebar's SD card list to delete it.
  ⌘-click or ⇧-click to pick several and delete them together. Junction always asks
  first, and won't delete anything while a print or upload is running.
- **Upload from the Mac.** The **+** in the SD card header copies a G-code file to the
  printer's card without starting it.
- **File dates.** The SD card list shows when each file was put on the card, where it's
  known: files Junction uploads, or every file if the printer reports dates.
- **What's New.** This window. It appears once after each new build, and Help › What's New
  in Junction brings it back.

## Build 73

- **Toolbar names.** Every toolbar button shows its name beside its icon.
- **User Guide.** The full guide is in About › User guide and the Help menu.
- **The story** in About now explains why Junction exists.
- **Future features** lists only what isn't built yet.

## Build 67

- **Power check.** If a heater is told to heat but doesn't warm up, Junction says the
  printer's power looks off, turns the heaters off and stops the print that was waiting.
- **Upload to SD only** has its own button in the Queue window and the sidebar.
- The print view stays the default green unless you pick a colour, or tick *From G-code*.
- The launch screen reads "Simplifying 3D printing for the masses".
