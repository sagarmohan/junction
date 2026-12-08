# The story of Junction

_Last updated: build 18, version 0.2.5 (8 December 2026). Refreshed every 10 builds or
with each major feature._

> **Draft.** The line marked _[to confirm]_ is Claude's best guess. Sagar will replace
> them with the real story.

## The problem

Sagar has two printers. The Bambu Lab P1S tells you everything from anywhere: progress,
time left, a live view. The Creality Ender 3 V2 tells you almost nothing unless you
walk over and read its small screen. Prints start from the SD card, and the printer has
no network connection, no reliable time remaining and no way to know a long print is
done or has failed. _[to confirm: that this gap is what started it]_

Sitting next to the printer is "mohanmacbook", a MacBook Air M2 that already runs as
the house's always-on server. It's connected to the Ender over USB. The question was
simple: could that Mac watch the Ender and tell Sagar what Bambu tells him for free?

## End Game (v0.1)

The first version was called **End Game**. Sagar built it in a single conversation with
Claude in Claude chat, then downloaded the Swift files and compiled them by hand on the
Mac. It worked the first time it was connected to the printer.

The key idea was to avoid sending print commands at all. Marlin will report which byte
of the SD card file it's on (`M27`) and its temperatures (`M155`), and both are
read-only and safe mid-print. If Junction has the same .gcode file the card has, that
byte position maps exactly to the layer, filament used and time left. Prints keep
starting from the SD card, so nothing about the print itself depends on the Mac staying
up.

## Junction (v0.1.1 onwards)

The project moved to Claude Code in December 2026 and was renamed **Junction**.
The name comes from cell biology: cell junctions are the structures that connect
neighbouring cells and let them pass signals between them, which is what the app does
for the Mac and the printer.
It got a private GitHub repository, a build check on a Mac runner for every change, a
one-command build that installs into /Applications, a .dmg installer and release notes
for every release.

Version 0.2 filled in what a day of real use asked for: a 3D view of the print,
automatically finding the right G-code file, a menu bar status, notifications for
finished and failed prints, reconnecting by itself, and an icon: arrows diverging from a single stem, in an orange
gradient on graphite. The print view went through several colour schemes before
settling on the filament's own colour, starting with Bambu green.

## Where it's going

Junction should become the Ender's full host: starting prints over USB, a safety
watchdog that can cut power, camera snapshots and filament-aware profiles. The guiding
rule stays the same as on day one: small, native, and never risky for a print in
progress. See **Future features**.
