# OpenMulty — Flutter app architecture

Short orientation for anyone poking at `apps/multy_mobile/`.

## Where the pieces live

```
apps/multy_mobile/
├── lib/
│   ├── main.dart              OAuth, bootstrap, bottom-tab shell,
│   │                          Devices tab, WiFi edit, DHCP reserve,
│   │                          port-forward, reboot, _RouterPickerSheet.
│   ├── manage_screen.dart     "All settings" screen: probes +
│   │                          firewall toggle + export snapshot.
│   ├── mesh_screen.dart       Physics-driven mesh canvas with its
│   │                          own painter and the floating legend.
│   ├── zapi_service.dart      Thin wrapper over multy_zapi:
│   │                          get-config / rpc / edit-config helpers
│   │                          plus the model classes
│   │                          (SystemState, WifiBss, ConnectedDevice …)
│   │                          and groupWifiBssByNetwork.
│   ├── lan_scan.dart          IPv4 /24 TCP sweep + mDNS enrich.
│   ├── mac_vendor.dart        Pure Dart: OUI table + device classifier.
│   ├── signal_quality.dart    Single source for the four RSSI bands
│   │                          (strong / good / weak / offline),
│   │                          their colors and labels.
│   ├── openmulty_mark.dart    Brand mark as a CustomPainter.
│   ├── native_xmpp_transport.dart  MethodChannel to the Kotlin XMPP
│   │                               bridge on Android (Swift is a
│   │                               stub so far).
│   ├── local_cache.dart       Per-router JSON snapshots on disk
│   │                          (see "Disk cache" below).
│   └── ui_tokens.dart         Palette constants, shared dialogs.
├── test/                       Pure-Dart unit tests (classifier,
│                               WiFi grouping, signal thresholds).
├── android/                    Kotlin XMPP bridge in app/src/main/
│                               kotlin/cl/ried/multyx/ .
├── ios/                        Scaffolded Runner; Swift XMPP bridge
│                               not yet implemented.
└── tool/                       Launcher-icon SVG; rasterised PNG is
                                a build artifact (gitignored).

packages/multy_zapi/             Dart library — XMPP transport, the
                                 catalog of known modules, cloud auth.
                                 No Flutter dependency, so this and
                                 the multyctl CLI run anywhere.
```

## How a request actually flows

1. **Sign-in.** `_Bootstrap` in `main.dart` runs the MyZyxel OAuth
   via `ZyxelCloudAuth` (in `multy_zapi/cloud_auth.dart`).
2. **Pick a router.** `_RouterPickerSheet` lists paired pucks
   from `api-mycloud.zyxel.com/resource/1/device_list` (see
   `cloud_auth.dart`). The chosen JID is saved to
   `multy_router.txt`.
3. **Open a session.** `ZapiService` holds no live socket — every
   call opens a fresh XMPP connection via
   `NativeXmppTransport` (Kotlin on Android), runs a single
   `get-config` / `rpc` / `edit-config`, and closes.
4. **Serialise the reply.** `_unwrapGet` pulls `rpc-reply.<root>`
   out of the response; model classes (e.g. `WifiBss.fromJson`)
   do the per-feature parsing.

The one-shot connect model exists because the Zyxel cloud rotates
the XMPP password on every `my/info` call; holding a session open
longer risks SASL failures after a rotation.

## Disk cache

Site, Mesh, Devices and WiFi each hydrate from a JSON snapshot in
`getApplicationSupportDirectory()/cache` on cold start, paint it
immediately, and swap to live data once the XMPP fetch lands. A
muted "cached · N min ago" badge rides the title/header while the
view is stale. When the router is unreachable the full-page error
view is replaced by a compact error card above the cached cards,
so navigation and prior state stay reachable.

- Snapshots are keyed `{screen}:{routerJid}` (slugified before
  hitting disk). One file per key, format `{at: ISO, data: ...}`.
- The toggle lives on the All settings screen ("Cache Mesh and
  Devices on disk", default ON). Flipping it off wipes every
  snapshot and makes further `save()` calls a no-op.
- The four model classes that back these screens — `SystemState`,
  `MeshNode`, `ConnectedDevice`, `WifiBss` — expose `toJson` that
  round-trips through their own `fromJson`, pinned by unit tests.
- The Site cache merges with its previous entry on save so one
  flaky follow-up fetch (wifi, mesh, or device-count) doesn't
  erase fields that landed earlier.

## Testing

Pure Dart modules get unit tests in
`apps/multy_mobile/test/*_test.dart`. `flutter test` finishes in
about a second — `dart_test.yaml` skips the `tool` tag, which is
carried by `test/export_icon_test.dart` (a widget-test that is
really a one-shot icon rasteriser and would otherwise hang in
`pumpAndSettle`). To regenerate the launcher icon:
`flutter test --tags tool test/export_icon_test.dart`.

`test/local_cache_test.dart` points `LocalCache` at a temp
directory through `_FakePathProvider` (uses
`path_provider_platform_interface`) and verifies round-trips,
corruption handling, slug normalisation, the default-on
preference and the disabled-is-noop behaviour.

## Notes on parity

Writes wired and round-tripped against the mock
(`tools/mock_zyxel`):

- `set-wifi` (SSID / passphrase, Main and Guest groups)
- DHCP reservations: add + delete
- Port-forward add + delete
- Parental control block + unblock (temporary firewall ban)

Verified on hardware too:

- `set-wifi`
- Port-forward add / delete

Writes wired but hardware round-trip not confirmed:

- Firewall enable
- Reboot
- Batch block / batch reserve

For anything not in either list — WiFi radio per band, channel
picker, full parental control editor (schedules), QoS rules,
WAN mode, IPv6 — the wire shape has not been lifted from the
decompiled stock app yet. Lift it from
`research/jadx-out/sources/com/zyxel/...` and verify on the mock
first, then on a live router before shipping a UI switch.
