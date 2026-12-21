# Changelog

All notable changes to the OpenMulty Android app. Follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and loose
semver — we're pre-1.0 so breaking changes land in 0.x minor bumps.

## Unreleased

### Added
- **iOS target scaffolded.** `flutter create --platforms=ios`
  generates the Runner Xcode project; Info.plist is rebranded to
  OpenMulty and declares `NSLocalNetworkUsageDescription` so iOS 14+
  will permit the LAN scan. The XMPP MethodChannel
  (`cl.ried.multyx/xmpp`) is registered in `AppDelegate.swift` but
  every call currently returns a `not_implemented` FlutterError —
  the Swift XMPP client (to match the Kotlin bridge on Android)
  is the remaining iOS work before the app is functional in the
  simulator or on a device.
- **Launcher icon source** (`lib/openmulty_mark.dart`): the chosen
  mark (lineless cyan→blue ring with OPEN stacked above MULTY,
  no disc behind — the adaptive-icon background shows through)
  as a Dart CustomPainter. The Pillow pipeline in
  `tool/gen_icon.py` matches the Dart painter and regenerates the
  Android launcher PNGs on demand.
- **Firmware tile** in All settings. Reads `system-devices-state`
  (RPC, read-only) and shows the controller firmware version plus
  the extender count.
- **Signal legend** on the Mesh canvas — Strong/Good/Weak/Very weak
  colour pill, same four RGB bands the link colorer uses.
- **Export router snapshot** tile in All settings: dumps every
  probed module to a timestamped JSON file in the app's documents
  directory, with a Copy-path dialog so the file is easy to pull
  off via Files or adb.
- **Dark theme**. A second `ThemeData` seeded from the ring colour
  (#3B82F6); `themeMode: system` means the app now follows the OS
  dark-mode switch on Android 10+ / iOS 13+.

### Changed
- Login-screen heading is now the painted icon (160 px) instead of
  the plain "OpenMulty" display text.
- **Bottom-nav tabs stay mounted.** The scaffold body is now an
  `IndexedStack`, so switching tabs no longer disposes the previous
  tab's state and re-fires its data load. Mesh and Devices feel
  instant on return after the first load.
- **Mesh refresh fans out.** `fetchSystemState` resolves first and
  unblocks the UI; extenders and network-devices then run in parallel
  via `Future.wait`. The first load still shows a full-screen spinner;
  a soft refresh keeps the cached mesh on screen.
- **Mesh offline filter rebuilt.** The chip now actually hides
  offline clients (the old build pre-filtered them out of
  `_devices`, so the chip was a no-op). Default is **on**. Added a
  "Near only (≥50%)" chip that keeps only Strong+Good clients. The
  signal legend's <30% band is labelled **Very weak** (used to be
  "Offline", which collided with the operational "device is offline"
  wording elsewhere in the app).
- **Mesh layout breathes.** Client-vs-client repulsion in the
  force-directed layout now bakes in the caption footprint
  (~95×30 px), so labels no longer pile on top of each other when
  the house has many clients on the same puck.

### Fixed
- **Extender list drops the main router's own row by model-match
  instead of a WSQ5x string heuristic.** `fetchExtenders` now takes
  `mainRouterModel` (threaded from `fetchSystemState().model`); the
  legacy heuristic still backs it up when the anchor is missing. The
  dedupe logic moved into a top-level pure `dedupeExtenderList` and is
  pinned by 9 unit tests, including the edge cases the old code got
  wrong (lone main router, two-same-model extenders, non-WSQ5x mains).
- **WiFi `enabled` status now reads the real field.** `WifiBss.fromJson`
  was looking for a boolean `enabled` that ietf-interfaces doesn't emit —
  the actual field is `admin-status: "up"/"down"` (per the stock app's
  `StructInterfaceElement`). Every SSID was parsing as disabled, which
  flipped the WiFi list icons and the edit-dialog default. Now reads
  `admin-status` first, with a boolean `enabled` fallback for firmware
  that adds it as an extension.
- Several snackbars rephrased to a warmer tone (no change in
  behaviour; chasing a design-director decision from the last
  branding pass).

### Tooling
- **Unit tests** at `apps/multy_mobile/test/`: 12 cases for the
  device classifier + 10 cases on WiFi (6 pinning
  `groupWifiBssByNetwork` — SSID collapse across radios, band
  dedupe, enabled-OR, sort order main/guest/backhaul, alphabetical
  fallback, empty-SSID drop — and 4 pinning `WifiBss.fromJson`
  admin-status parsing) + 9 cases pinning `ConnectedDevice.fromJson`
  (mesh-unit nested device, displayName fallback priority, `*`
  placeholder, radio/is5G, guest). All pass in under a second.
- **GitHub Actions workflow** (`.github/workflows/flutter.yml`):
  pub get + `flutter analyze` + both unit suites + Android debug
  build on every push/PR touching the app or the zapi package.
- `flutter_launcher_icons` wired in `pubspec.yaml` for the next
  pass that has a rasteriser available.

## 0.2.0 — 2026-12-20

### Added
- **OpenMulty branding.** App name, splash screen, Android label, and
  pubspec description all read "OpenMulty" instead of the old "Multy X"
  working title. Tagline: "Open-source client for Zyxel Multy".
- **About row** in All settings, opens the GitHub repo in the system
  browser.
- **Play Store listing draft** at `docs/play-store-draft.md` — short
  description, long description, data-safety answers, and privacy
  policy boilerplate ready for whoever publishes first.
- **Design Director decisions** wired into the app shell:
  - Empty DHCP / port-forward lists now show just a single centered
    action button instead of the old icon + title + subtitle slate.
  - Destructive confirm dialogs fire `HapticFeedback.mediumImpact()`
    when the red button is tapped.
  - Six error snackbars rewritten in a friendlier voice ("Couldn't
    add that: …" instead of "Add failed: …"). Exception text still
    travels so debugging is unchanged.

### Fixed
- **Port-forward add no longer duplicates.** The XMPP transport was
  retrying on any `xmpp_error`, including the 30-second reply timeout
  — so every add fired twice with the same message-id and the router
  stored two rules. Retry now fires only on genuine SASL auth failures.
- **Port-forward external-port no longer lands as 0.** The router
  silently discards `external-port` when the single-rule RPC payload
  also carries `external-port-end`. The add path now matches the stock
  app's `m8019c` helper exactly (external-port + internal-port, no
  end field).
- **Port-forward delete** sends the field name the router actually
  reads (`index`, not `service-index`).
- **Protocol pill** reads "TCP+UDP" instead of the raw "BOTH"
  enum value.
- **Destructive confirm** no longer stacks a tinted icon above the
  title — the red button carries enough weight on its own.
- **Batch AlertDialog** (Reserve / Block from multi-select) now
  actually renders its body instead of showing a bare scrim.
- Plural grammar on "N device(s) selected".

## 0.1.0 — earlier

Internal-only working builds. See git history for the full trail.
