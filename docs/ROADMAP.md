# Future features

What's planned, roughly in order. Shipped items move to the release notes.

## Planned for 0.6.0

- **Print history.** Every print kept with its file, start and finish times, how long it
  took against the slicer's estimate, filament used and how it ended (finished, stopped,
  failed). Reprint from history in one click. The main window also shows when the current
  print started, next to the finish time.
- **Done folder.** Finished jobs move their G-code from the queue into a "done" folder
  you choose in Settings, next to the watch folder.
- **Print view follows the filament.** Read the slicer's filament colour from the G-code
  (`; filament_colour = #RRGGBB`) so the model shows in the real colour of the spool.
- **Built-in guidance.** Short tips and walkthroughs where you need them: which print
  method to pick (upload to the printer's SD card, stream over USB, or a card in the
  Mac) and why, how Simulate works, and how to manage the queue. Shown the first time and
  always reachable from a help button.
- **Richer, heat-aware look.** Temperature tiles and the temperature chart get background
  gradients that warm with the heat: cool blue near room temperature, through orange, to
  red-hot at printing temperatures, so you can see how hot things are at a glance.
- **Launch screen.** A brief splash with the icon and the tagline Sagar and Sagar's son came
  up with: "Don't use my tokens to patronize me!" It fades on its own after a moment,
  a click dismisses it, and it never slows down opening the app.
- **Faster big files.** Parse G-code and build the 3D view in the background, so large
  files open as quickly as the Benchy (about 4–5 s today).

## Software, later

- **Thingiverse in the Model Marketplace**, alongside MakerWorld and Printables.
- **More than one printer.** Add several printers, each with its own connection, and
  split one queue across them.
- **Marketplace extras.** Show a model's print profile and licence on the download card,
  and remember which marketplace model each queued print came from.
- **Filament inventory.** Spools with brand, material, colour, weight left and cost.
  Each print subtracts what it used. Pairs with spool scanning.
- **Scan the spool's barcode.** Scan the barcode or QR code on a spool (Mac camera or an
  iPhone via Continuity Camera) to look up brand, material and colour, so Junction knows
  what's loaded and colours the print view to match.
- **Per-filament profiles.** Temperatures, colours and costs per spool.
- **Calibration wizards.** Guided PID tuning, e-steps, flow, first layer, temperature and
  retraction tests. Each step that heats or moves asks first.
- **Queue, round two.** Print the next item after the bed is cleared (with a
  confirmation), park the nozzle when a USB print is paused, and faster uploads where the
  firmware has binary file transfer.
- **Slicing, round two.** Drag models around the bed, lay a model flat on a chosen face,
  free rotation, per-model settings, and a filament picker that sets temperatures and
  the print view's colour.
- **Claude, round two.** Claude reads the queue's status and print history in the same
  chat.
- **iPhone and Apple Watch apps.** Native companions showing progress, layer,
  temperatures and time left, with notifications and a watch complication.
- **House Agent events.** Optional MQTT messages for print started, progress, finished
  and failed, so the rest of the house can react.
- **Signed and notarised builds**, so the first launch doesn't need "Open Anyway".

## Needs new hardware

- **Camera and timelapse.** Snapshots from UniFi Protect via Scrypted (or a USB webcam),
  in the app and in notifications, and a timelapse of each print saved with its history.
- **AI failure detection.** Watch the camera for spaghetti and detached prints, then
  notify and offer to pause. Needs the camera first.
- **No printing with something on the bed.** Use the camera to check the bed is clear
  before a print starts, and refuse to start if an object is detected. Pairs with
  failure detection.
- **Smart spool holder.** A load cell under the spool that weighs how much filament is
  left. Pairs with the filament inventory.
- **Filament runout sensor.** Pause and notify when filament runs out. The printer's
  firmware has runout support turned off, so this needs a sensor and a firmware flash.
- **Safety watchdog with a smart plug.** A small separate process that can cut power if
  temperatures run away or the printer stops responding, and that pauses safely after a
  power cut.

## Not planned

- **Multi-colour (AMS-style) printing.** The Ender 3 V2 has one extruder; it would need
  a hardware add-on that isn't worth it on this printer.
- **Lidar first-layer scanning.** Needs hardware the Ender doesn't have; the BLTouch mesh
  covers bed levelling.
- **Bambu-class speeds.** Limited by the Ender's frame, motion system and firmware
  (no input shaping in this Marlin build), not by Junction.

## Sagar's son's list

The original feature list, and where each item stands:

| Feature | Status |
|---|---|
| Directly print with the app | Shipped (0.4, Print Queue) |
| Queue, rearrange and delete from the queue | Shipped (0.4, and Up next in the 0.5 sidebar) |
| Print history | Planned for 0.6.0 |
| Print, pause, quit | Shipped (main window and Control) |
| Slicer | Shipped (0.5, Slice with PrusaSlicer or OrcaSlicer) |
| Camera feed and detection | Needs new hardware |
| Smart outlet for emergency shutoff | Needs new hardware (safety watchdog) |
| No printing while an object is on the bed | Needs new hardware (camera) |
| Print time, start time, end time, estimation | Shipped, except start time (0.6.0) |
| Directly drag a G-code file | Shipped |
| Watch folder, printing folder, done folder | Watch and queue folders shipped; done folder in 0.6.0 |
| Connect Thingiverse | Later |
| Presets that turn an STL into G-code | Shipped (0.5, Slice presets) |
| Multiple printers, one queue split between them | Later |
| Spool holder that knows how much filament is left | Needs new hardware |
| Ender screen controls such as homing and preheating | Shipped (Control window) |
| Filament detection with a QR code | Later (spool scanning) |
