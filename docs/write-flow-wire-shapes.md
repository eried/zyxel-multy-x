# Write-flow wire shapes (lifted from the stock APK)

A pointer file. For the write RPCs and edit-config bodies we have NOT
wired into OpenMulty yet, this is the JSON payload shape reverse-
engineered from the decompiled stock app
(`research/jadx-out/sources/com/zyxel/zapi/Struct*.java`). Each entry
gives the module (use `rpc()` for `kind: rpc`, `editConfig()` for
`kind: config`), its namespace + root, and the fields a working
request carries. **None of these have been exercised on real
hardware** — they are starting points for whichever write-flow
ticket picks them up next, not verified behaviour.

Convention: body field names are the JSON keys the stock app writes.
Field-level filter metadata (`fEnabled`, `fSsid`, etc.) is skipped —
set a field only when you mean to change it; omit it otherwise.

## Reboot / shutdown / factory reset

Already wired in `ZapiService.rebootMainRouter()` but kept here so the
whole system-level set reads together.

| Action | Kind | Namespace | Root | Input |
|---|---|---|---|---|
| Reboot | rpc | `urn:zyxel:cpe:system:zyxel-system` | `system-restart` | — (empty) |
| Shutdown | rpc | `urn:zyxel:cpe:system:zyxel-system` | `system-shutdown` | — (empty) |
| Factory reset | rpc | `urn:zyxel:cpe:system:zyxel-system` | `system-reset-to-default` | — (empty) |

Source: `StructSystemRestart.java`, `StructSystemShutdown.java`,
`StructSystemResetToDefault.java` — all three serialize to `{}`.

Factory reset is unauthenticated once the socket is open — the
router will wipe and reboot the moment the ack lands. Guard it
behind a typed-confirmation dialog, never a plain tap.

## Admin password

Changes the GUI's root password (the one the local HTTP admin uses).

- Kind: `rpc`
- Namespace: `urn:zyxel:cpe:system:zyxel-system`
- Root: `set-root-password`
- Input fields (both required):
  - `current-password`: the currently-set password as a plain string
  - `new-password`: the new password as a plain string

A sibling `system-factory-password` RPC exists for the factory-reset
wizard flow — it takes only `{password}` and sets the password for
first-run devices with no current password.

Source: `StructSetRootPassword.java`, `StructInputSystemFactoryPassword.java`.

## Time zone / NTP

The stock app writes the whole system-level config via `edit-config`
on the `system` tree, scoped to the sub-objects under it. For time
zone + NTP that is:

- Kind: `config` (edit-config)
- Namespace: `urn:zyxel:cpe:system:zyxel-system`
- Root: `system`
- Config body (nest under the root):
  - `clock`: `{timezone: "<city-id>", time-setting: "<ISO-8601>", mode: "ENUM_NTP"|"ENUM_MANUAL"}`
  - `ntp`: `{enabled: true, server: ["pool.ntp.org", …]}`
  - `daylight-savings`: on devices that support it (see
    `StructDaylightSavings.java`)

`StructClock.timezone` is an enum per city; see
`EnumModeClock.java` for the full set.

Source: `StructClock.java`, `StructNtp.java`.

## WiFi radio on/off per band

Two write paths exist; pick by what the UI is changing:

**Shortcut (both bands, SSID + password + enable at once):** the
easy123 `set-wifi` RPC we already use for rename+passphrase.
Add `enabled: true|false` and `network: "ENUM_MAIN"|"ENUM_GUEST"` to
the input. Already wired in `ZapiService.setWifi(enabled: …)`; just
needs a UI toggle to drive it.

**Per-radio precision (one band only):** `edit-config` on the
`ietf-interfaces` tree, selecting the BSS by its `name`
(`ath0`/`ath1`/`ath2`):

- Kind: `config` (edit-config)
- Namespace: `urn:ietf:params:xml:ns:yang:ietf-interfaces`
- Root: `interfaces`
- Config body: `{interface: [{name: "ath0", admin-status: "up"|"down"}]}`

Source: `StructInputSetWifi.java`, `StructInterfaceElement.java`.
The `admin-status` field is what OpenMulty now reads for the display
side (see CHANGELOG 0.3.0 / commit a167283).

## Channel + bandwidth (per radio)

Edit-config on the radio interface (not the BSS):

- Kind: `config`
- Namespace: `urn:ietf:params:xml:ns:yang:ietf-interfaces`
- Root: `interfaces`
- Config body: `{interface: [{name: "wifi0"|"wifi1"|"wifi2", if-radio:channel: <int>}]}`

The channel must be valid for that band and regulatory domain. The
stock app caches the allowed list from a capability RPC (see the
`capability` entry in the catalog, root `capability`, fields include
`capability-info`).

Source: `StructInterfaceElement.java` (field `if-radio:channel`).

## UPnP / DDNS toggles

Both already have read-side probes (`probeUpnp`, `probeDdns`). The
write side is `edit-config` on the same root.

- UPnP: namespace `urn:zyxel:cpe:applications:zyxel-applications-upnp`,
  root `top`, config `{upnp: {enabled: true|false}}`.
- DDNS: namespace `urn:zyxel:cpe:applications:zyxel-applications-ddns`,
  root `top`, config
  `{ddns: {service-provider: "...", user-name: "...", password: "...", FQDN: "..."}}`.

Source: `StructTopUrnZyxelCpeApplicationsUpnp.java`,
`StructTopUrnZyxelCpeApplicationsDdns.java`.

## MAC filter CRUD

The stock app overloads the IPv4-firewall `block` RPC for ad-hoc
blocks (already wired as `blockDeviceMac`) but keeps the persistent
MAC-filter list under the firewall config itself.

- Kind: `config`
- Namespace: `urn:zyxel:cpe:applications:zyxel-applications-ipv4-firewall`
- Root: `firewall`
- Config body: `{mac-filter: {enabled: true|false, rule: [{mac-address: "...", action: "deny"|"allow", name: "..."}, …]}}`

Replace the whole `rule` array to add/remove entries — ietf-netconf
edit-config has no array-index primitive, so a read-modify-write is
the expected flow.

Source: pattern from `StructFirewall.java` family (need a cross-check
on a live router; this is the shape consistent with how the stock
app writes other list-valued configs).

## WAN mode / IPv6 / static routes / DNS override

These are big trees. For ticket planning, the roots to read first:

- WAN mode: namespace `urn:zyxel:cpe:system:zyxel-system-wan-profile`,
  root `wan` — write with edit-config and the appropriate `wan-type`
  sub-object (`dhcp-client`, `pppoe-client`, `static-ip`).
- IPv6: shares the same WAN root; the `ipv6` sub-object carries DHCPv6
  vs SLAAC vs static.
- Static routes: namespace
  `urn:zyxel:cpe:applications:zyxel-applications-routing`, root
  `routing`, config `{static-route: [...]}`.
- DNS override: within the `system` root above, sub-object
  `dns-resolver: {server-list: [...], override-dhcp: true|false}`.

Source: enum list in `EnumRoot.java` cross-referenced with the
same-named `Struct*` files.

## Firmware check / update

Three cooperating RPCs on `urn:zyxel:cpe:system:zyxel-system-firmware-upgrade`:

- `on-line-check`: polls Zyxel's cloud for the latest build
- `on-line-download`: starts the download
- `on-line-download-status`: poll between `download` and `upgrade`
- `on-line-upgrade`: applies the downloaded build and reboots
- `on-line-cancel`: aborts an in-flight download

All five are `rpc` kind with empty inputs; `on-line-check` and
`on-line-download-status` carry their result under `output`.

The firmware tile in All settings currently reads
`system-devices-state` (no input) for the version already installed —
no changes needed there, just a new row that triggers the sequence
above with a progress indicator.

Source: catalog entries named `onLineCheck`, `onLineDownload`,
`onLineDownloadStatus`, `onLineUpgrade`, `onLineCancel` — their JSON
field lists are in `catalog.dart`.

A sibling `upload-firmware-by-chunk` RPC is the manual-firmware path
if the user already has a `.bin`; `upgrade-after-upload` runs after.
