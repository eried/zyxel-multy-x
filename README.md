# multy-x

Open-source local client for the Zyxel Multy X (WSQ50) mesh router, built
because the official app and MyZyxel cloud are failing and unsupported.

The router exposes a complete NETCONF-over-JSON management API at
`https://<router>/zapi`. This repository is a clean-room reimplementation of
that protocol, with a Dart library, a cross-platform CLI, and (soon) a
Flutter app for Android and desktop. No Zyxel code, keys, or copyrighted
assets ship here.

**Status:** early. Phase 0 (protocol library + CLI) runs. Phase 1 (Flutter
app) in progress. See
[`docs/superpowers/specs/2026-12-12-multy-x-local-client-design.md`](docs/superpowers/specs/2026-12-12-multy-x-local-client-design.md).

## What works today

- `multyctl info` — read `basic-system-info` on any WSQ50, no auth needed.
- `multyctl modules [filter]` — browse all 192 known modules.
- `multyctl get <module>` — read a module's running config (only on an
  **unpaired** / factory-reset unit — see below).
- `multyctl probe` — inventory which modules the current device will serve.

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

See [`docs/unlock.md`](docs/unlock.md) (to be written) for step-by-step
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
| `app/` | Flutter GUI (Phase 1, in progress). |
| `docs/` | Protocol docs and the design doc; `zapi-catalog.md` lists every module. |
| `tools/` | Python helpers: APK-to-catalog extractor, Dart catalog generator, read-only router probes. |
| `research/` | **Gitignored.** Decompiled APK and Zyxel's private keys live here and must not be published. |

## Security

The WSQ50's local `/zapi` has no authentication in unpaired mode: anything
on your Wi-Fi can control it. Put your mesh on its own network separate
from guests, or restrict access with firewall rules on another router.

## Legal

Independent project. Not affiliated with, endorsed by, or supported by
Zyxel. The Multy X and WSQ50 names belong to Zyxel. This client only
contacts a router it is pointed at and does not talk to any external
service. MIT license.
