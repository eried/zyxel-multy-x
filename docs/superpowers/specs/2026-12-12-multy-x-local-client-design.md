# Multy X local client — design

Status: draft, awaiting owner approval (Erwin)
Target hardware: Zyxel Multy X (WSQ50), 2 main units + 1 repeater on the owner's LAN

## Intent & why

Keep an end-of-life Zyxel Multy X mesh usable after the official Android app
and MyZyxel cloud fail. Zyxel staff give conflicting EOL answers for the WSQ50,
the cloud has had multi-day outages in 2025 and 2026, and the app depends
entirely on a cloud XMPP relay (`xmpp.zyxel.com`). When that relay goes away,
the router keeps working as a Wi-Fi mesh but the owner loses every way to
manage it: devices list, Wi-Fi changes, parental controls, reboot, firmware,
LED, port forwarding — all gone.

This project builds an **open-source local client** that speaks directly to the
router on the owner's LAN, bypassing Zyxel entirely. Public repo, so other
Multy X owners can use or improve it.

## Goals

- Manage a Multy X site fully offline on the local network: list devices, see
  Wi-Fi config, see WAN status, change SSID/password, toggle guest Wi-Fi,
  kick/block clients, reboot, read logs, update parental-control rules.
- Works on Android (owner's phone, primary) and desktop (Windows/macOS/Linux).
- One codebase other owners can clone and build without special knowledge.
- Readable protocol documentation so the work survives the specific app.

## Non-goals

- Remote access from outside the home. The cloud XMPP relay is what enabled
  that, and reimplementing it is a separate research project (listed below).
- Supporting other Zyxel mesh models beyond the Multy X / WSQ50. The WSQ65
  (Multy Pro, OPAL REST on port 20443) is adjacent and could be added later,
  but is not in scope now.
- Replacing the stock firmware. OpenWrt works on this hardware ([community PR
  25476](https://github.com/openwrt/openwrt/pull/25476)) but flashing risks
  bricking the device; the owner wants to keep stock firmware.

## Anti-goals (would be failure even if it technically worked)

- A tool that requires command-line comfort to use for routine Wi-Fi changes.
- A tool that depends on any Zyxel server to work.
- A tool that ships Zyxel's private keys (kept out of the public repo under
  `research/`, which is `.gitignore`d).

## Constraints discovered during research

1. **Local `/zapi` is locked while cloud-paired.** The router exposes a full
   NETCONF-over-JSON API at `https://<router>/zapi` (any port: 80/443/8080/
   8443). It answers `basic-system-info` to anyone on the LAN, but every other
   command returns `rpc-error` text **4147** (access denied) once the device
   is set up and paired with a Zyxel account. Verified by probing all 192
   catalog entries on the owner's running router.
2. **There is no local-login endpoint on the WSQ50.** Newer Multy models (e.g.
   WSQ65) have `/UserLogin` on port 20443 with a `sessionkey` cookie flow.
   WSQ50 does not — port 20443 is closed, `/UserLogin` 404s on every other
   port. Confirmed on the owner's device.
3. **The owner never set a local admin password.** The device's own
   `basic-system-info` feature flags say `enable-local-login-in-operation-mode:
   false` and `should-change-local-gui-pw-during-installation: false`. The
   setup flow never asks for one on this model.
4. **The official app's day-to-day transport is cloud XMPP.** It logs in via
   Zyxel SSO, receives XMPP JID + password + host list from
   `api-mycloud.zyxel.com`, connects to `xmpp.zyxel.com:443`, and sends
   NETCONF frames wrapped in a stanza that carries `authentication_token` and
   `cloud_id`. On-device, an "xmpp-agent" service relays those frames to the
   zapi daemon with full privilege — bypassing the 4147 lock. Killing Zyxel's
   cloud kills this path.
5. **No telnet/SSH is open on the running router.** Ports 22 and 23 are
   closed in normal operation. Zyxel's own OpenWrt-port notes document a root
   shell at `root/1234` over telnet, but only after physically holding the
   reset button while powering the unit on — i.e. recovery mode.
6. **The router fully speaks `/zapi` when unpaired.** The app's setup code
   (`C1467XJ.java`, "RestfulInstallController") sends plain unauthenticated
   zapi POSTs during installation. Factory-reset + install-without-cloud-
   pairing is therefore the one guaranteed way to a working local API.

## Approaches considered

### A — Local-first against unpaired state  *(fallback base; always works)*
Reset the router, run through setup without creating/signing into a Zyxel
account, keep the device unpaired forever. Our app then has unlimited
anonymous `/zapi` access. **Pro:** guaranteed; well-understood; needs no
exploit work. **Con:** requires a one-time factory reset of all three units,
which rewrites Wi-Fi SSID/password; cloud remote access is permanently lost
(dying anyway).

### B — Recovery-mode unlock without a full reset  *(preferred unlock path)*
Each unit is physically booted into recovery (hold reset while powering on,
LED pattern per the OpenWrt PR), the owner telnets to it as `root/1234`, we
run a small script that **disables the cloud-pairing ACL in place** —
specifically, flips the NACM rule or the "paired" state file that gates
`/zapi` — then boots back into normal mode. This may keep the current Wi-Fi
config intact. **Pro:** no full reset needed, no SSID rewrite, user keeps
their current site. **Con:** needs physical access to each of the 3 units;
we don't yet know the exact file/flag to flip; one wrong write bricks the
unit until reflash. Treat as research with a fallback.

### C — Software unlock (app-level)  *(preferred, cheap to try)*
A few things to try that need only HTTP and cost nothing: hit `/UserLogin`
on every port variant; look for a WSQ50-specific setup-mode re-entry zapi
RPC (`StructClearSetting`, `StructAccessEasy123`, `StructFinishSetup`);
inspect what the app does at the moment of local-vs-cloud decision for any
non-XMPP local fallback that's gated by a feature flag. If any of these
works, we skip B entirely.

### D — Local cloud emulation  *(research, later)*
Point the router's DNS at a local server that impersonates
`api-mycloud.zyxel.com` and `xmpp.zyxel.com`, keep the device "paired," and
relay commands through our own XMPP broker. **Pro:** keeps everything
working with no reset and preserves remote-from-anywhere if ported. **Con:**
hardest; may need a valid TLS chain the router trusts; can break during
firmware updates. Not v1.

### Recommendation / chosen approach
Build the **Flutter client** against the `/zapi` protocol now. On first run
it probes the router: if full `/zapi` answers (unpaired), great. If 4147,
the app walks the owner through the unlock options in this order:

1. **Try C** (free, no physical access needed). Attempt documented-but-unused
   endpoints. If any works, the owner clicks "unlock" in the app.
2. **Guide the owner through B** (recovery-mode root shell) with a
   step-by-step wizard and one safe write. Still protects the existing
   Wi-Fi config.
3. **Offer A** as the guaranteed last resort (full reset, re-setup without
   cloud pairing).

This matches the owner's "try hardest to avoid a reset" choice while never
being blocked on unlock research: everyone can at least use A.

## Technology & platforms

- **Language/UI:** Flutter + Dart. One codebase, builds Android + Windows +
  macOS + Linux. Flutter is already installed on this machine. The protocol
  is just HTTPS + JSON, trivial in Dart.
- **Protocol crate** (pure Dart library): typed wrappers around the
  192-command `/zapi` catalog, derived from the decompiled app's zapi
  package. Serialized to JSON matching the NETCONF-over-JSON shape.
- **Repo layout** (public, MIT-licensed):
  - `app/` — Flutter app (Android + desktop)
  - `packages/multy_zapi/` — pure-Dart zapi client library
  - `docs/` — generated protocol docs + the design doc + the catalog
  - `tools/` — Python helpers already written: `extract_catalog.py`,
    `probe_getconfig.py`
  - `research/` — gitignored; holds the decompiled APK and Zyxel's
    private keys; never published

## Build plan (phases, each ends in a shippable thing)

1. **Phase 0 — protocol & CLI** (~2-3 small iterations):
   `multy_zapi` library + a `multyctl` Dart CLI that connects to a router
   over `/zapi`, reads basic-system-info (works today), and in **unpaired**
   setup reads the full config. Tests use a recorded fixture of responses
   captured from an unpaired unit. Deliverable: a CLI anyone with an
   unpaired Multy X can already use.

2. **Phase 1 — Flutter app, unpaired mode:**
   Device list, Wi-Fi settings (view + edit), connected clients, reboot
   unit. Android APK via `flutter build apk`. Desktop builds via standard
   Flutter desktop targets. Deliverable: install the APK, join Wi-Fi, see
   and manage an unpaired mesh.

3. **Phase 2 — unlock wizard:**
   The three-step unlock flow (C → B → A) described above, starting with
   the cheap software attempts. If any of C works, remove the manual steps
   from the owner's path.

4. **Phase 3 — remaining features:**
   Parental controls, port forwarding, LED, firmware status, logs. All
   already in the catalog — mostly adapter work.

5. **Phase 4 (stretch) — cloud emulation (D):**
   Only if there is appetite; separate repo and design doc when the time
   comes.

## What's left to the builder

- Choice of Flutter state management (Riverpod vs Provider — my call: Riverpod).
- UI look (a minimal single-site theme, responsive to phone vs desktop; see a
  frontend-design pass before Phase 1 polish).
- Test strategy details for the Dart library (property-based for JSON round
  trips; snapshot tests against recorded fixtures).
- Exact file/flag that recovery-mode unlock writes — to be determined once we
  can look at `/etc/` on a recovery shell.

## Security & publishing

The public repo must not contain any Zyxel copyrighted material:
- `research/` (decompiled APK, Zyxel's private keys) is gitignored.
- The protocol library documents shapes and field names derived from the
  app's zapi classes, which are machine-generated from an openly-standard
  schema (YANG / NETCONF). Public reimplementation is fine.
- The router's local `/zapi` has no authentication in unpaired mode. Our
  README warns owners that any device on their Wi-Fi can control it, and
  recommends segmenting management from the guest network.

## Open questions for the owner

None blocking: Phase 0 can start as soon as this doc is approved.
