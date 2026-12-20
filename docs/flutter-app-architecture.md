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

## Testing

Pure Dart modules get unit tests in
`apps/multy_mobile/test/*_test.dart`. The widget-test harness
hangs locally (the OpenMultyMark painter triggers a layout loop
in test mode) so CI runs the unit files explicitly, not the whole
directory. See `.github/workflows/flutter.yml`.

## Notes on parity

Writes that have landed and been verified on hardware:

- `set-wifi` (SSID / passphrase, main and guest together)
- Port-forward add / delete

Writes wired but round-trip not confirmed:

- DHCP reservations (reservation accepted, visibility pending)
- Firewall enable
- Reboot
- Batch block / batch reserve

For anything not in either list — WiFi radio per band, channel
picker, parental control editor, QoS rules, WAN mode, IPv6 — the
wire shape has not been lifted from the decompiled stock app yet.
Lift it from `research/jadx-out/sources/com/zyxel/...` and verify
on a live router before shipping a UI switch.
