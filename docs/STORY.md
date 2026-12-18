# Why Junction exists

_Last updated: build 154, version 0.6.0 (18 December 2026)._

## The gap

I own two kinds of 3D printer. One is a modern, connected machine: it tells me from
anywhere how a print is going, how long is left and whether something went wrong. The
other is a Creality Ender 3 V2 3D Printer, one of the most popular printers ever made, and it tells
me almost nothing unless I walk over and read its small screen. Prints start from an SD
card. There's no network connection, no reliable time remaining, and no way to know that
a long print has finished or failed.

A huge number of these printers are still out there doing good work. They don't need replacing.
They need a better companion.

## A Mac and a USB cable

Most people with an Ender already have the one thing it's missing: a computer that can sit
next to it. Junction runs on a Mac connected to the printer by its ordinary USB cable. No
add-on boards, no Raspberry Pi, no firmware to flash.

The first version simply listened. The printer will say which byte of its SD card file
it's on and how hot it is, and asking for that is safe even mid-print. With the same
G-code file on the Mac, that one number turns into the layer, the filament used and the
time left, and the print keeps running from the card no matter what the Mac does.

I called it End Game at first, and I built it in one conversation with Claude. Then it
became **Junction**, after the junctions in biology that connect neighbouring cells and
let them pass signals to each other. That's the job: connect the computer and the printer
so they can talk.

## From watching to printing

Once Junction could watch, it was obvious what it should do next:

- **See the print:** a 3D view of the model building up layer by layer, in the filament's
  colour, plus a menu bar status and notifications when a print finishes or fails.
- **Drive the printer:** home, move, heat, level and fine-tune from the Mac, with locks
  while a print runs and a confirmation for anything risky.
- **Print from the Mac:** a queue of prints, sent to the printer's SD card over USB (or
  streamed directly for quick jobs), so starting a print no longer means carrying a card
  across the room.
- **Go from idea to print in one place:** find a model on MakerWorld or Printables, slice
  it with a free slicer Junction sets up for you, and send it to the queue.
- **Remember and explain:** a history of every print, tips that explain each choice as you
  make it, a narrated tour, a sample print to try with no printer, and a check that notices when the printer's power is off even
  though the computer still answers.
- **Look after the bed:** BLTouch controls for the probe's Z offset and a colour map of
  the bed's shape.
- **Feel friendly:** hand-drawn sketches and clean, modern controls in every window, in
  light and dark mode.
- **Keep the printer current:** a guided firmware update that finds the right file for the
  board, puts it on an SD card and checks the printer came back on the new version.

It started as a wish list of what an Ender should be able to do. Most of it is now in
Junction, and the rest is on the roadmap. If something's missing for you, Help › Send
Feedback tells me.

## What it's for

**Simplifying 3D printing for the masses.** A printer you already own shouldn't need a new
board, a new hobby or a cloud account to tell you how your print is going. It should be as
easy as the newest machines, from the computer you already have.

Junction stays small and native, and it never puts a print at risk. See **Future Features**
for what's next.
