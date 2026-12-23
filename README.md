# OpenMulty

Open-source local client for the Zyxel Multy X (WSQ50) mesh router, built
because the official app and MyZyxel cloud are failing and unsupported.
Ships as **OpenMulty**, an Android (and, soon, iOS) Flutter app plus a
Dart library and a cross-platform CLI.

The router exposes a complete NETCONF-over-JSON management API at
`https://<router>/zapi`. This repository is a clean-room reimplementation
of that protocol. No Zyxel code, keys, or copyrighted assets ship here.

**Status:** Phase 0 (protocol library + CLI) runs. Phase 1 (Android app,
`apps/multy_mobile/`) is where the active work is — the app signs into
MyZyxel, picks a paired router, reaches it via the cloud XMPP relay, and
exposes site info, the device list, Mesh view, WiFi editing, DHCP
reservations, port-forward rules, firewall toggle, firmware check and a
read-only snapshot export. iOS target is scaffolded; the Swift XMPP
bridge is still a stub (`cl.ried.multyx/xmpp`). CI runs the unit tests
and an Android debug build on every push.
See [`apps/multy_mobile/CHANGELOG.md`](apps/multy_mobile/CHANGELOG.md).

## What works today

**`multyctl` CLI**

- `multyctl info` — read `basic-system-info` on any WSQ50, no auth needed.
- `multyctl modules [filter]` — browse all 192 known modules.
- `multyctl get <module>` — read a module's running config (only on an
  **unpaired** / factory-reset unit — see below).
- `multyctl probe` — inventory which modules the current device will serve.

**Open Multy Android app** (`apps/multy_mobile/`)

- MyZyxel OAuth sign-in and paired-device listing.
- Site view: devices online, mesh nodes and their uplinks.
- Mesh map: every device around the unit it is connected to, with
  signal strength, filters and a layout you can arrange by dragging.
- WiFi SSID + passphrase edit (main and guest, both bands at once).
  Show or copy a network's password, or show a QR code a guest scans
  to join.
- DHCP reservations: add, change, remove.
- Port forwarding: add, change, remove. The form suggests about 45
  known services (games, VPNs, home servers) and fills in protocol and
  ports; it opens straight from a device and can reserve the device's
  address in the same step.
- DNS servers with one-tap presets (Cloudflare, Google, Quad9 and
  others), UPnP and LED switches.
- Parental control: block or unblock a device by MAC.
- Firewall master toggle, reboot.
- All-settings probe: firewall / AiShield / WAN / UPnP /
  firmware, each shown with its status and a readable screen on tap.
- Export a JSON snapshot of every probed module.
- **Opens at once:** Site, Mesh, Devices, WiFi, DHCP and port
  forwarding keep a saved copy of their last reading per router and
  show it straight away, with a "Saved copy from N min ago" line under
  the title until the router answers. Switch it off under All settings.
  The copies are deleted at sign-out and never leave the phone.
- Material 3 with a brand seed colour, dark theme follows the OS.

## The access problem (please read before resetting anything)

Your WSQ50's `/zapi` is fully functional on the LAN, but while the device
is **cloud-paired with a Zyxel account**, the firmware's access-control
rules return `error-message: "4147"` for everything except
`basic-system-info`.

To regain local control, in order from cheapest to costliest:

1. **If you haven't set up this unit yet:** finish setup via the Multy app
   but **skip the Zyxel-account step**, or quit setup there. The device
   stays unpaired and `/zapi` works fully.
2. **If the unit is already paired:** recovery-mode unlock is the planned
   no-reset path. Documentation is pending (we need to confirm the exact
   file/flag). Until then, the fallback is a **factory reset followed by a
   cloud-free setup**.

See [`docs/unlock.md`](docs/unlock.md) for step-by-step
guides.

## Build

```bash
cd packages/multy_zapi
dart pub get
dart test
dart run bin/multyctl.dart info --host 192.168.212.1
```

Requires Dart 3+. The Android/desktop GUI will live under `app/` and use
Flutter.

## Repository layout

| Path | What's inside |
|---|---|
| `packages/multy_zapi/` | Pure-Dart library and `multyctl` CLI. |
| `apps/multy_mobile/` | Flutter app (OpenMulty) — Android target shipping, iOS target scaffolded. |
| `docs/` | Protocol docs and the design doc; `zapi-catalog.md` lists every module. |
| `tools/` | Python helpers: APK-to-catalog extractor, Dart catalog generator, read-only router probes. |
| `research/` | **Gitignored.** Decompiled APK and Zyxel's private keys live here and must not be published. |
| `.github/workflows/` | CI: pub get, `flutter analyze`, unit tests, Android debug build on every PR. |

## Security

The WSQ50's local `/zapi` has no authentication in unpaired mode: anything
on your Wi-Fi can control it. Put your mesh on its own network separate
from guests, or restrict access with firewall rules on another router.

## Legal

Independent project. Not affiliated with, endorsed by, or supported by
Zyxel. The Multy X and WSQ50 names belong to Zyxel. This client only
contacts a router it is pointed at and does not talk to any external
service. MIT license.
