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

What has to happen before Junction can go to other people, first as a signed download
and then on the Mac App Store. **Blocker** means the store (or macOS) won't accept the
app without it. **Nice to have** means it would make the release better but won't stop it.

### Step 1: a signed, notarised download (comes first)

Same Apple developer membership as the App Store, but no App Sandbox, so every feature
keeps working. Ship this first and run it alongside the store version later.

- **Blocker: join the Apple Developer Program** (yearly fee) and pick the name buyers
  will see as the seller. An individual account shows a personal name; a company account
  needs a D-U-N-S number.
- **Blocker: Developer ID signing with the hardened runtime** for the app and its
  `junction-mcp` helper, signed inside-out, replacing today's ad-hoc signature.
- **Blocker: notarise and staple** every .dmg, so the first launch no longer needs
  "Open Anyway".
- **Blocker: signing in CI.** Keep the certificate and a notary API key as encrypted
  GitHub secrets, import them into a throwaway keychain in the Release workflow, then
  sign, notarise, staple and publish.
- **Blocker: work with anyone's Ender 3 V2.** Remove the one-printer assumptions:
  no fixed serial port, a printer profile (bed size, firmware) instead of built-in
  values, neutral wording in the Claude tools ("your printer"), and a bundle ID that
  isn't tied to a person.
- **Nice to have: update check** for the download version, pointing at the latest
  release. The store version must update through the store only.
- **Nice to have: a licence for Junction itself** and a public support page.

### Step 2: the Mac App Store

- **Blocker: App Sandbox.** Every store app is sandboxed, including bundled helpers.
  USB printing needs the serial-device entitlement (`com.apple.security.device.serial`),
  which Apple's developer support has said is fine for store apps. Marketplace and slicer
  setup need outgoing network access. Test a real print end to end under the sandbox.
- **Blocker: remembered folders.** The watch folder and the done folder must be saved as
  security-scoped bookmarks and reopened on launch, or the app loses access after a
  restart. Same for any SD card in a Mac card reader.
- **Blocker: no slicer installer.** Store apps may not download or install other apps
  (guideline 2.4.5). The store version links to the PrusaSlicer and OrcaSlicer download
  pages instead, and only finds a slicer the user installed themselves.
- **Blocker: decide how slicing works in the sandbox.** A sandboxed app can run a slicer
  from /Applications, but the slicer inherits the sandbox and App Review may treat running
  another app as against guideline 2.5.2. Options, in order: (a) try it, with a clear
  fallback; (b) "Open in PrusaSlicer" and pick up the exported G-code from the watch
  folder; (c) keep built-in slicing for the download version only. The slicers' AGPL
  licence is fine while they stay separate programs, but rules out building one into a
  store app.
- **Blocker: Connect to Claude without touching Claude's files.** A sandboxed app can't
  edit Claude's settings files or run the `claude` command. Ship a Claude desktop
  extension (.mcpb) the user opens with one click, and a copy-and-paste command for
  Claude Code.
- **Blocker: share the queue with `junction-mcp`.** When Claude starts the helper it runs
  in its own sandbox and can't see the app's private folder. Move the queue into a shared
  App Group folder. The helper can also only read files the sandbox allows, so Claude
  should send G-code contents (or use the Downloads folder), not any path on the Mac.
  Whether App Review accepts a helper started by another app is unclear: ask Apple
  through a "Meet with Apple" session or a review note before building it.
- **Blocker: Marketplace permission.** Guideline 5.2.2 says an app that shows a
  third-party service's content must be allowed to by that service's terms, with proof
  on request. Get written permission from MakerWorld and Printables, or leave the
  Marketplace out of the store version. Don't use their logos without permission.
- **Blocker: privacy.** A privacy policy at a public web address, linked from the app
  and the store listing (no data leaves the Mac except the sites the user opens). A
  privacy manifest (`PrivacyInfo.xcprivacy`) declaring the "required reason" APIs Junction
  uses, such as UserDefaults and file dates. App Privacy answers in App Store Connect
  ("Data not collected" if that stays true).
- **Blocker: store packaging.** An App Store provisioning profile, Mac App Distribution
  and Installer certificates, a signed .pkg uploaded with Apple's tools,
  `LSApplicationCategoryType` (Utilities or Productivity), the export-compliance flag
  (standard HTTPS only), and a build number that always goes up.
- **Blocker: a way for App Review to test without a printer.** Reviewers won't have an
  Ender 3 V2. Explain Simulate in the review notes and include a short video of a real
  print.
- **Blocker: the store listing.** Screenshots, description, keywords, support and
  privacy URLs, age rating, and names of other companies' products used only to say what
  Junction works with ("for the Creality Ender 3 V2"), never as if Junction were theirs.
- **Nice to have: move existing data** from the old Application Support folder into the
  sandbox on first launch.
- **Nice to have: price.** Free, or a one-time price. Apple takes 15% under the Small
  Business Program. No accounts, license keys or in-app purchases are needed.
- **Nice to have: a printer safety note** at first connect: Junction heats and moves a
  real machine, so stay nearby. Universal (Apple silicon and Intel) builds, and
  translations.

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
