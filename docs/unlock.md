# Unlocking local control on a WSQ50

Written 2026-12-12. Status column below reflects what has been verified.

The firmware's access control returns `4147` to anonymous callers on every
`/zapi` module except `basic-system-info` while the device is cloud-paired.
This page catalogs every known way to unlock local management, in order
from safest to most invasive.

## Confirmed options

### A — Factory reset + install without cloud pairing *(works, invasive)*

Verified safe but rewrites user state (SSID, Wi-Fi password, client lists,
parental-control rules). Procedure (one unit at a time):

1. Hold the reset button on the back for about 10 seconds with the unit
   powered on until the LED cycles.
2. Open the official Multy app (or our multyctl once Phase 1 ships) and
   go through the wizard.
3. When the app asks for a MyZyxel sign-in, **quit the app** or decline.
   The router stays unpaired and `/zapi` works for everyone on the LAN.
4. Verify with `multyctl probe --host <router>`: most modules should
   return `ok` instead of `4147`.

Trade-offs:
- You keep stock firmware and all hardware functions.
- You lose the ability to manage the mesh from outside your home network
  (the cloud XMPP relay is how that worked).
- You lose a Zyxel firmware notification channel (minor — this device is
  no longer receiving real updates).

### B — Recovery-mode root shell *(research; see risks)*

The openwrt port author in [PR #25476](https://github.com/openwrt/openwrt/pull/25476)
states the WSQ50 can be booted with telnet reachable:

> Hold the factory reset button while powering on the device. Connect via
> telnet to 192.168.212.5 and login (root / 1234).

Caveats, all unresolved:

- **No independent source confirms this** or gives a signal (LED pattern,
  console timing) that lets you tell you entered this mode without first
  trying telnet.
- **Data preservation is undocumented.** The same repo's for_openwrt notes
  mention a 2026-11-16 change that explicitly added
  "reset button support to erase rootfs_data (hold during boot when
  plugging power adapter)" — but only in their OpenWrt U-Boot, **not the
  stock firmware**. Stock behavior is not stated.
- **No documented file to flip.** We do not yet know where cloud pairing
  state lives on the stock firmware; `/dev/mtdblock4` ("dualflag") is the
  A/B slot switch, not the pairing flag.

If you attempt this on your own device:

- Only one unit at a time, in case something goes wrong.
- Have a USB stick with the stock firmware image ready
  (`220ABKJ8C0.bin` per the PR).
- Treat any shell commands you run as research, not a repeatable procedure.

Deliverable we owe before recommending this: a step-by-step wizard that
knows exactly what to inspect and what to change, verified on at least
one Multy X.

### C — Serial console + bootloader unlock *(documented, needs hardware)*

The OpenWrt port repository documents a TTL-UART serial header inside the
device: 4 pins, 3.3V, 115200 8N1. Login root/1234. From that shell you can
`cat /proc/mtd`, inspect all partitions, and read the entire stock root
filesystem to find where the pairing state is kept. This is how Phase B
of our work can actually be made reliable — one of us opens a Multy X,
maps the config.

Trade-off: needs opening the case and a USB-UART cable. Reversible. No
soldering if the pins are a 0.1" header, which the PR states.

## Not working

### D — Software unlock via `/zapi`
Tried every operation (`get`, `get-config`, `rpc`), every port variant
(80/443/8080/8443), every URL path mentioned in the app (`/UserLogin`,
`/PCloudLogin`, `/ParentalCtrl`, `/api/v1/*`). All return `4147` or `404`.
See `tools/probe_softtricks.py` for the full probe. The ACL is enforced
inside the zapi daemon; HTTP-layer tricks cannot bypass it.

Also tried, 2026-12-12, after harvesting the Zyxel app's real tokens
from a fresh sign-in in an Android emulator: `Authorization: Bearer
<SSO authentication_token>`, `Cookie: authentication_token=...;
cloud_id=...`, `X-Zyxel-Authentication-Token`, `X-Zyxel-Cloud-Id`,
`X-Zyxel-Xmpp-Account`, `X-Xmpp-Agent: 1`, `User-Agent: zyxel-agent/1.0`,
`X-Internal-Request: 1 / X-Source: zyxel-ipc`. All returned the same
`4147`. **Proof the ACL is not header- or token-based** — it allowlists
the on-device UNIX socket the `xmpp-agent` process speaks over, not any
network-layer identity. No bearer the user could obtain unlocks local
HTTP access.

### E — Default local admin password
The WSQ50 never asks for one at install; `basic-system-info` reports
`enable-local-login-in-operation-mode: false` and
`should-change-local-gui-pw-during-installation: false`. There is no
local login prompt to attack.

## What we recommend for now

If you need local control today: go with **A** on a spare unit and start
using the multyctl CLI against it. Phase 1 (Flutter app, unpaired mode)
will do everything the official app did on the LAN, minus remote-from-
anywhere.

If you have time to help the project: **C** on one of your three units
will unlock **B** for everyone. Open a GitHub issue with the serial
console output of `cat /proc/mtd`, `find /etc -type f`, and `mount` once
you have shell.
