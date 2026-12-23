# Changelog

All notable changes to the OpenMulty Android app. Follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and loose
semver — we're pre-1.0 so breaking changes land in 0.x minor bumps.

## Unreleased

### Added
- **Known services in the port forward form.** The Service field
  suggests about 45 common services as you type (SSH, WireGuard, Plex,
  Home Assistant, Minecraft, cameras, mail and more). Picking one fills
  in the name, protocol and port. Protocol now sits beside the name.

- **DNS presets.** The DNS editor offers Cloudflare, Google, Quad9,
  AdGuard, Cloudflare Family and OpenDNS as one-tap choices, with a
  line on what each is for. The one in use is highlighted.

- **Reserve the address with the port.** Opening a port from a device
  that has no DHCP reservation offers "Keep this address for the
  device" (ticked by default), so the rule cannot break when the
  router hands the device a different address.

- **Port rules name their device.** Each rule in Port forwarding shows
  which device it opens a port to (name and address), taken from the
  saved device list. The Internet screen names the DNS provider when
  the servers match a known one, such as Google.
- **Scan to join.** Each network on the WiFi tab has a QR button: a
  guest points their phone camera at the code and joins, with no
  password to type. The code is drawn by the app itself, with no new
  dependency.
- **Show and copy the WiFi password.** Each network on the WiFi tab
  has an eye button to show its password and a copy button, for when
  someone asks for the WiFi.

### Changed
- **One way to say "saved copy".** Site, Mesh, Devices and WiFi each
  marked a saved copy differently (small "cached" text beside the big
  title, or a footer). All four now show the same quiet line under the
  title, "Saved copy from 5 min ago", which goes away when the router
  answers.
- **Site rows say what is set.** DHCP reservations and Port forwarding
  show a count ("3 devices keep their address", "5 ports open") once
  their lists have been opened, in place of "Static IP per device" and
  "WAN to LAN rules". Parental control reads "Cut a device off from
  the internet". The Internet row names the DNS provider.
- **Plainer wording.** DHCP reservations lead with the device's name
  (address and MAC beneath) and drop the extra pencil button, since
  tapping the row edits. Parental control's switch says "Blocking is
  on" or "Blocking is off" instead of "enabled" beside an off switch.
  "Cache Mesh and Devices on disk" is now "Saved copies".
- **"Open a port to this device"** goes straight to the form. The rule
  list no longer flashes by first, and backing out returns to where
  you were.
- **Port rules show progress on the row.** A rule being added, saved
  or deleted has a spinner on its own row from the moment you confirm,
  instead of the list sitting still for several seconds.
- **No more refresh buttons.** Every list refreshes by pulling down,
  and the four tabs re-read on their own about once a minute while
  open. A thin line under the title shows when a read is running. The
  mesh map, which cannot be pulled, has "Read again" under Filters.
  Internet (WAN) and LAN Scan gained pull-to-refresh.
- **Smaller buttons.** The full-width "Add rule", WiFi "Save",
  "Reboot main router" and the two sign-in screen buttons are now
  compact. Empty lists say so in
  words instead of repeating the Add button.
- **Mesh map names.** Long device names next to each other no longer
  run into one another. The signal ring labels and the backhaul
  marker move to a clear spot instead of sitting on a name.

### Fixed
- **Nothing goes into phone backups.** Android would include the
  sign-in token and the saved copies in Google backups and in
  phone-to-phone transfers. Both are now switched off; a new phone
  signs in again.
- **Signing out removes saved copies.** The copies that make screens
  open quickly (WiFi names and passwords, the device list, port rules)
  stayed on the phone after sign-out. They are now deleted with the
  session; the mesh map arrangement is kept.
- **A late answer could put a saved copy back after sign-out.** A
  read still on its way to the router when you signed out wrote its
  copy to the phone a moment after the copies were deleted. Nothing is
  saved now until the next sign-in.
- **Leftover "cache" wording.** The offline bar said "cached data",
  the router picker said "cached", and the Saved copies switch answered
  "Cache on". They now use the same words as the rest of the app; the
  offline bar says when the router was last reached.
- **Sign out on a single tap.** The sign-out icon in the corner of
  the Site tab signed you out at once. It now asks first.
- **Slow start, tabs disagreeing.** Site, Mesh and Devices each asked
  the router for the same client list, one request at a time, so a
  start took about a minute and Site could show an older device count
  than Devices meanwhile. Tabs now share one answer (kept for 15
  seconds, dropped on any change you make): 5 requests at start
  instead of about 10, done in roughly 20 seconds.
- **"Mesh unit" line blinking** in the device details while the list
  refreshed.
- **Tabs showing old data.** Each tab read the router once at start
  and then kept that snapshot, so a tab could show an hour-old list.
  A tab now reads again when you come back to it, or back to the app,
  and its data is more than a minute old.
- **Mesh unit snapped back when dragged.** Resting a finger on it
  before moving counted as a long-press, which sent it home. The
  long-press is gone; "Undo all moves" is now a button in Filters.
- **Extender drawn twice on the mesh map.** The router lists it among
  the clients as "Repeater"; it is no longer shown as a device.
- **"Connected devices" on the Site tab** opened the Mesh tab. It now
  opens Devices.
- **Tapping the Firewall row** showed raw router data. It now works
  the switch, and explains why when the router did not answer.
- **Mesh arrangement lost with the cache off.** Where you placed
  devices and units is now remembered whatever the cache setting.
- **LED switch never worked.** The router refused it (error 2586)
  because the request lacked the unit's MAC and spelled the value
  `ON`/`OFF` instead of `On`/`Off`. Each mesh unit now has its own
  switch showing the state the router reports.
- **Port forwarding list after a change.** The router applies an add,
  edit or delete at once but its own list can lag by a minute or two.
  The list now shows the change immediately and swaps in the router's
  list once it agrees.
- **"Couldn't save" on changes that had worked.** Saving a port
  forward makes the router reload its NAT table, which often cuts the
  app's connection before the answer arrives. A lost answer is now
  checked against the router's list instead of reported as a failure,
  and the app stops waiting after 12 seconds instead of 60.
- **Raw error text in two messages.** A failed snapshot export and a
  failed browser launch at sign-in showed the technical error. Both
  now show a plain sentence; the detail goes to the log.
- **DNS save showed an error although it was saved.** The router
  restarts its internet connection to apply new DNS servers. The app
  now waits for it to come back and reads the setting to confirm.
- **Clearer messages when the connection drops.** A save whose answer
  was lost now says the connection dropped and that the change may
  still have gone through, and being offline says "No internet
  connection" instead of "Something went wrong".
- **Devices list order.** Devices the router has no name for (shown
  by MAC address) no longer sit at the top; named devices come first.
- **Mesh backhaul label** is drawn above the device icons, so a device
  sitting on the link no longer covers it.
- **Extender LED switch looked stuck.** The change landed but the
  row kept the old state until a manual refresh, because an extender
  reports it a few seconds late. The switch now shows "Applying" and
  waits for the unit to report the new state.
- **UPnP row.** Tapping anywhere on the row works the switch, and it
  says "Applying" during the 15 to 20 seconds the router takes.
- **Firewall switch** says "Applying, this can take half a minute"
  while the router works (it takes about 27 seconds to answer).
- **DHCP reservations** show every MAC address in the same style, and
  the remove dialog names the device.
- **DNS save is now a merge.** It was sent as a `replace` of the WAN
  entry carrying only the DNS block, which risked dropping the other
  internet settings. Only the DNS fields are touched now.
- **Release builds could not reach the network.** The main Android
  manifest had no `INTERNET` permission (Flutter only adds it to debug
  builds), so sign-in failed with "Failed host lookup".
- **Expired sign-in is renewed automatically.** An expired access token
  is now swapped with the saved refresh token instead of every screen
  failing with "Access Token Expired".
- **Switching router shows that router's data at once** instead of the
  previous router's cards.

- **Reserving an address works again.** Reservations are now written
  the way the stock app does it (`add-static-ip` RPC with the full
  list) and read back to confirm. The previous edit-config `replace`
  on `lan` was rejected with router error 4991.
- **Firmware row no longer shows error 2002.** `system-devices-state`
  is read with get-config instead of as an RPC.
- **No more random "Router refused the login" on Mesh or Devices.**
  Requests are queued app-wide, so tabs refreshing at the same time no
  longer invalidate each other's sign-in.

- **All settings rows no longer time out while waiting their turn.**
  The per-row budget now covers time spent in the request queue.

### Changed
- **Signal colour legend removed** from the mesh map.
- **Start-up screen is white** in light and dark mode, so the logo
  sits on white as it does on the launcher.
- **Device details open as a dialog** on the Devices tab instead of a
  sliding sheet. The mesh map keeps its sheet.
- **Every card on the Site tab does something.** The router card
  opens its details (serial, firmware, uptime, router time), WiFi
  opens the WiFi tab, Mesh opens the units and the link between them.
- **Mesh backhaul network moved** from the WiFi tab to the Mesh
  details, since it has no settings.
- **One "Block a device" button** on Parental control.
- **No dot on devices you moved** on the mesh map. It looked like a
  selection but did nothing.

### Added
- **Mesh map shows which devices are on the extender.** The router's
  client list does not say, so the app compares it with the WiFi
  clients attached to the main unit's own radios: an online WiFi
  device that is not among them is on the extender. Works with one
  extender; wired and offline devices stay on the main unit.
  The device details on the Devices tab show the same as a "Mesh
  unit" line.
- **Port forwards and DHCP reservations open instantly.** The last
  list the router gave is shown at once, marked "Saved copy", and is
  read-only until the router's own list replaces it. Changes always
  go to the router, never to the saved copy. With the router out of
  reach you can still read the list.
- **Tap a device for details and actions.** The Devices list opens a
  sheet with type, vendor, IP, MAC and connection, plus: keep this IP,
  open a port to this device (the port forward form opens with the
  address filled in), block internet for a while, and start a
  multi-selection. Long-press still selects several at once.
- **Arrange the mesh map.** Drag a device around its router or
  extender: it stays where you drop it and keeps its distance, since
  distance is its signal. Drag the main router or an extender
  anywhere; its own devices move with it. Long-press a moved node to
  send it back, or long-press the main router to undo every move.
  The arrangement is remembered per router. A device's sheet on the
  map can also open a port to it. The Filters sheet explains the
  gestures. Mesh units no longer get pushed around by the devices
  near them.
- **Device sheet shows what the router already has.** If the device's
  IP is reserved it says so and links to the reservations; ports
  already open to it are listed by name and number.
- **Tap the offline bar to retry.** It shows "Reconnecting..." and,
  once the router answers, every tab reloads.
- **Edit a port forward.** Tap a rule to change its name, protocol,
  ports or target address. Verified on a live router for every field.
- **Edit a DHCP reservation.** Tap a row (or the pencil) to change its
  address; the address is also editable when reserving.
- **Internet (WAN) screen** with a readable summary and a DNS editor
  (custom servers or the provider's). Connection type and MTU are
  read-only on purpose.
- **Signal rings on the Mesh map.** Distance from a mesh unit is now
  the signal reading, with labelled 75 / 50 / 25% rings; each device
  keeps a fixed direction, so filters no longer reshuffle the map.
- **Firmware screen.** Shows the installed version of each unit and a
  read-only "Check for updates" (the stock app's `on-line-check-rms`).
  Installing firmware stays out of the app.
- **UPnP switch** in All settings, showing whether UPnP is on and
  letting you turn it on or off (asks first).
- **AiShield security sheet.** The row that used to say "Parental
  control: Available" and open raw JSON now names the service, shows
  whether its licence has expired, and lists each feature's state.
- **Reasons for unavailable rows.** A greyed-out row in All settings
  says why in one line and opens the router's full answer on tap.
- **Router names.** Routers show the cloud name (for example
  WSQ50-A3F8) instead of the raw JID, and a single router on the
  account is selected automatically after sign-in.

### Removed

- **Traffic / QoS and Dynamic DNS rows** in All settings. The Multy X
  refuses both (error 2477) and the stock app never offered them, so
  they only added two slow, always-blocked rows.

### Changed

- **Plain failure messages.** A failed save, delete or switch now says
  what went wrong in one sentence (for example "Couldn't save. The
  router refused it (error 4991).") instead of printing the raw
  exception in the snackbar.
- **Router requests are about three times faster on Android.** The
  app keeps one connection to the router open for follow-up requests
  (closed after 45 s idle) and reuses its sign-in tokens for up to
  40 s instead of renewing them every time. A typical request went
  from about 6 s to about 2 s.
- App is now named **Open Multy**, and the Android launcher icon is an
  adaptive icon on white so the ring fills the tile.

### Added
- **Disk cache for Site, Mesh, Devices and WiFi.** Each of those
  screens now hydrates from a per-router JSON snapshot on cold start,
  paints instantly, and swaps to the live data once the XMPP fetch
  lands. A muted "cached · N min ago" badge rides along until it does.
  Cache lives under `getApplicationSupportDirectory()/cache` as one
  file per `{screen}:{routerJid}` key, with a toggle on the All
  settings screen ("Cache Mesh and Devices on disk", default on) that
  wipes every snapshot when flipped off. When the router is
  unreachable the full-screen "Can't reach the router" cloud no
  longer takes over usable cached data — a compact error card sits
  above the cached cards instead. The Site cache merges with its
  previous entry on save so a half-failed refresh (one card's RPC
  flaked) doesn't erase the fields that did land.
- `toJson` methods on `SystemState`, `MeshNode`, `ConnectedDevice`
  and `WifiBss`, each round-trip-pinned by unit tests — these back
  the new disk cache.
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

### Removed

- **Traffic / QoS and Dynamic DNS rows** in All settings. The Multy X
  refuses both (error 2477) and the stock app never offered them, so
  they only added two slow, always-blocked rows.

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
- **Parental control subtitle is grammatical on empty state.** Used
  to read "The 0 rules below are active." the moment the last rule
  was deleted; now reads "No rules yet. Tap Block a device to add
  one." for zero, "The rule below is active." for one, and
  "The N rules below are active." for N≥2.
- **Mesh captions readable in dark mode.** The caption pill that
  rides under each puck/client was pinned to near-white regardless
  of theme, which washed out the slate-100 label text against a
  slate-50 pill. Now theme-aware (dark surface in dark mode), and
  the caption max-width grew from 95 px → 160 px zoom-relative so
  labels like "WSQ20 (mock extender)" and "Extender · backhaul 85%"
  no longer ellipsise mid-word.
- **Pull-to-refresh on the WiFi tab.** Every other list screen
  (Site, Devices, Parental, All settings) already responded to the
  swipe-down gesture; WiFi now joins them with
  `AlwaysScrollableScrollPhysics` so the pull works even on short
  lists. The AppBar refresh button stays. Mesh keeps its tap-to-
  refresh since the canvas eats vertical pan.
- **Router LED toggle** on the All settings screen. Flips the status
  lights via the `switch-led` RPC (namespace
  `urn:zyxel:cpe:system:zyxel-system-wifi-system`, wire shape lifted
  from `StructInputSwitchLed` in the stock app). Default assumes on;
  the last user action persists per router in LocalCache so a relaunch
  shows the state the user set, not a stale fetch. Failures revert the
  switch and surface a snackbar. The router doesn't expose a cheap
  read for LED state, so we trust the last action.

### Tooling
- **Unit tests** at `apps/multy_mobile/test/`: 12 cases for the
  device classifier + 10 cases on WiFi (6 pinning
  `groupWifiBssByNetwork` — SSID collapse across radios, band
  dedupe, enabled-OR, sort order main/guest/backhaul, alphabetical
  fallback, empty-SSID drop — and 4 pinning `WifiBss.fromJson`
  admin-status parsing) + 9 cases pinning `ConnectedDevice.fromJson`
  (mesh-unit nested device, displayName fallback priority, `*`
  placeholder, radio/is5G, guest). All pass in under a second.
- **Analyzer is clean** (`flutter analyze` → "No issues found!").
  Per-file `// ignore: deprecated_member_use` on each
  `package:flutter/material.dart` import silences the phantom
  "whole package is deprecated" warning current analyzer emits
  against Flutter 3.50's generated material barrel, without
  turning off real deprecations.
- **dart_test.yaml** skips `tags: [tool]` by default; the icon
  export widget-test (`export_icon_test.dart`) now carries that
  tag so a routine `flutter test` finishes in ~1 s instead of
  occasionally hitting the 10-minute timeout from its cold
  `pumpAndSettle`. To regenerate the launcher icon:
  `flutter test --tags tool test/export_icon_test.dart`.
- **mock_zyxel: set-wifi RPC mutates the interfaces subtree.**
  A WiFi rename or password change via the stock-shaped Main /
  Guest editor now sticks across reload, grouping BSS entries by
  SSID-name convention. Earlier behaviour was to log SUCCESS and
  silently drop the write, so the edit flow never round-tripped
  against the mock.
- **GitHub Actions workflow** (`.github/workflows/flutter.yml`)
  tightened: `flutter analyze` is now fatal (was `|| true`),
  `flutter test` runs the whole directory instead of a hand-picked
  file list (so parental / router-history / write-flow /
  local-cache tests actually get checked), mock_zyxel joins the
  matrix with `dart analyze` + `dart test`, and the workflow
  triggers watch `tools/mock_zyxel/**` too. Stale comment about
  the widget-test harness hanging is gone — dart_test.yaml fixes
  that already.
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
