# Changelog

All notable changes to Junction. Each version gets a `## [x.y.z] - YYYY-MM-DD` section;
the release workflow copies that section into the GitHub Release notes.

## [0.1.1] - 2026-12-08

### Changed
- Renamed the app from End Game to Junction (window title, bundle id `com.sagarmohan.junction`).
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
