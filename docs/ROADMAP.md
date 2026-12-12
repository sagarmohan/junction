# Future features

Only what isn't built yet, roughly in order. Everything that has shipped is in the
release notes. Several of these ideas came from a wish list my son and I wrote.

## Next

- **Slicer colour from your filament.** When Junction slices, write the chosen filament
  colour into the G-code, so the print view and History show the real spool colour.
- **Guidance in Slice and the Marketplace**, matching the tips elsewhere.
- **3D view built in the background** for very large files (parsing already is).

## Software, later

- **Marketplace out of Beta.** Rework the Model Marketplace so browsing and downloading
  feel smoother, then turn it on for everyone and drop the Beta tag.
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
- **Queue, round three.** Start the next print after the bed is cleared (with a
  confirmation), park the nozzle when a USB print is paused, and faster uploads where the
  firmware has binary file transfer.
- **Slicing, round two.** Drag models around the bed, lay a model flat on a chosen face,
  free rotation, per-model settings, and a filament picker that sets temperatures and
  the print view's colour.
- **Claude, round two.** Claude can already add to, list and remove from the queue; next,
  it reads print history and the printer's live status in the same chat.
- **iPhone and Apple Watch apps.** Native companions showing progress, layer,
  temperatures and time left, with notifications and a watch complication.
- **Smart-home events.** Optional MQTT messages for print started, progress, finished
  and failed, so the rest of the house can react.
- **Signed and notarised builds**, so the first launch doesn't need "Open Anyway".

## Needs new hardware

- **Camera and timelapse.** Snapshots from a home camera system or a USB webcam,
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
