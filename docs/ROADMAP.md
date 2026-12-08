# Future features

What's planned, roughly in order. Shipped items move to the release notes.

## Next

- **Print view follows the filament.** Read the slicer's filament colour from the G-code
  (`; filament_colour = #RRGGBB`) so the model shows in the real colour of the spool,
  then per-filament profiles.
- **Scan the spool's barcode.** Scan the barcode or QR code on a filament spool (with
  the Mac's camera or an iPhone via Continuity Camera) to look up its brand, material and
  colour, so Junction knows what's loaded and colours the print view to match.
- **House Agent events.** Optional MQTT messages for print started, progress, finished
  and failed, so the rest of the house can react.
- **Faster big files.** Parse G-code and build the 3D view in the background, so large
  files open as quickly as the Benchy (about 4–5 s today).

## v0.4 and later

- **Print over USB from Junction.** Upload and start prints without the SD card, with
  line numbers and checksums, resend handling and `ok` flow control. A long-running
  process owns the serial port for the whole print.
- **Safety watchdog.** A small separate process with authority to cut power through a
  smart plug if temperatures run away or the printer stops responding.
- **Camera snapshots.** Pictures of the print from UniFi Protect via Scrypted, in the app
  and in notifications.
- **Calibration loops.** Guided e-steps, flow, temperature and retraction tests.
- **Per-filament profiles.** Temperatures, colours and costs per spool.
- **Signed and notarised builds**, so the first launch doesn't need "Open Anyway".
