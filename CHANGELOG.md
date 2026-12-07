# Changelog

## Unreleased

- Added `redline init --local`, which hides the companion folder through the clone's `.git/info/exclude`.
- Added `redline preview --in-app` for previews in `*.redline.dart` files inside the app. It adds redline through a
  temporary `pubspec_overrides.yaml` and restores `pubspec.lock` when it stops, so git sees no change.

## 0.1.0

- Added Flutter preview scenarios, GetX injectors and comment pins with source locations and screenshots.
- Added the local HTTP sidecar, comment event store and MCP comment tools.
- Added `redline preview` with dependency overrides and companion reload watching.
- Added fresh browser captures through MCP, queued in the sidecar with request expiry.
- Added companion app asset remapping, density variants and font loading.
- Added companion setup snippets, generated-file ignores and `Scenario.alignTop` for compact widgets.
- Added a Claude Code plugin, Codex configuration example and stable Flutter CI.

Packages are installed from this checkout; pub.dev publication is pending.
