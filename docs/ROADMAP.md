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

## App Store readiness

What's left before Junction goes to other people: first as a signed download, then on
the Mac App Store. **Blocker** means Apple (or macOS) won't accept the app without it.
**Nice to have** would make the release better but won't stop it.

### Step 1: a signed, notarised download

No App Sandbox here, so every feature keeps working. It ships first and stays alongside
the store version.

- **Blocker: certificates and keys.** A Developer ID Application certificate and an App
  Store Connect API key, stored as encrypted GitHub secrets.
- **Blocker: sign with the hardened runtime.** Sign `junction-mcp` first, then the app,
  with the hardened runtime and a timestamp, in place of today's ad-hoc signature.
- **Blocker: notarise and staple** each .dmg in the Release workflow, so the first launch
  no longer needs "Open Anyway". Then drop the "Open Anyway" steps from the README and
  User Guide.
- **Blocker: work with anyone's Ender 3 V2.** No fixed serial port name, a printer profile
  (bed size, firmware) in place of built-in values, and no personal names in the app.
- **Nice to have: update check** for the download version, pointing at the latest release.
- **Nice to have: a licence for Junction** and a public support page.

### Step 2: the Mac App Store

- **Blocker: App Sandbox.** Every store app and its helpers are sandboxed. USB printing
  needs the serial-device entitlement (`com.apple.security.device.serial`), which Apple's
  developer support says is fine for store apps. Network access is needed for slicer
  links and the Marketplace. Test a real print end to end under the sandbox.
- **Blocker: folders the user picks.** The sliced files folder and the done folder must be
  kept as security-scoped bookmarks when they're outside Junction's own folder, or access
  is lost after a restart. An SD card in a Mac card reader needs a one-time "allow" for
  the card before Junction can copy to it and eject it.
- **Blocker: no slicer installer.** Store apps may not download or install other apps
  (guideline 2.4.5). The store version links to the PrusaSlicer and OrcaSlicer download
  pages and finds a slicer the user installed themselves.
- **Blocker: slicing in the sandbox.** A sandboxed app can run a slicer from
  /Applications, but the slicer inherits the sandbox and App Review may treat it as
  running another app (guideline 2.5.2). Plan: try it, and if review objects, fall back to
  "Open in PrusaSlicer" and pick up the exported G-code from the sliced files folder.
  The slicers' AGPL licence is fine while they stay separate programs.
- **Blocker: Connect to Claude without touching Claude's files.** A sandboxed app can't
  edit Claude's settings or run the `claude` command. Ship a Claude desktop extension
  (.mcpb) the user opens with one click, plus a copy-and-paste command for Claude Code.
- **Blocker: share the queue with `junction-mcp`.** When Claude starts the helper, it runs
  in its own sandbox. Move the queue into a shared App Group folder (Claude already sends
  G-code as text, so the helper doesn't need to read files elsewhere). Ask Apple first
  whether a helper started by another app is acceptable.
- **Blocker: leave the embedded Marketplace out of the store version** until MakerWorld
  and Printables give written permission (guideline 5.2.2). It's already an optional
  Beta, off by default, so the store build compiles it out. Plain links that open the
  sites in the user's own browser are fine, and downloaded files can still be dragged
  into Slice or the queue.
- **Blocker: privacy.** A privacy policy at a public web address, linked from the app and
  the store listing. A privacy manifest (`PrivacyInfo.xcprivacy`) for the "required reason"
  APIs Junction uses (UserDefaults, file dates). App Privacy answers: "Data not collected".
- **Blocker: store packaging.** App Store provisioning profile, Mac App Distribution and
  Mac Installer Distribution certificates, a signed .pkg uploaded from CI,
  `LSApplicationCategoryType`, the export-compliance flag (standard HTTPS only), and a
  build number that always goes up.
- **Blocker: testing without a printer.** Reviewers won't have an Ender 3 V2. Review notes
  explain Simulate, with the tour video and a short clip of a real print.
- **Blocker: version 1.0.** The first store release is Junction 1.0: set `VERSION` to
  1.0.0 when the store build is cut. Build numbers keep counting up, and earlier releases
  stay under their 0.x headings in the release notes.
- **Blocker: the app name.** The store name "Junction: 3D Print from Claude" uses another
  company's product name, which App Review can reject without that company's approval
  (guidelines 4.1(c) and 5.2.1). Fallback: "Junction: 3D Print with AI".
- **Blocker: the store listing.** A name that isn't taken in the store, screenshots,
  description, keywords, support and privacy links, an age rating, and a price of Free
  (no accounts, licence keys or in-app purchases). Other companies'
  product names only say what Junction works with ("for the Creality Ender 3 V2").
- **Blocker: a sample print for reviewers.** A small sliced cube built into the app and
  shown in the Queue as a sample, so Simulate works with no printer and no files.
- **Blocker: support page and privacy policy** on a small public website, with a
  contact address made just for Junction.
- **Nice to have: Send Feedback** in the app, and Apple's rating prompt after the first
  couple of successful prints, plus a Rate Junction button in About (store version only,
  never during a print).
- **Nice to have: a safety note** at first connect (Junction heats and moves a real
  machine, so stay nearby), Universal builds for Intel Macs, and translations.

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
