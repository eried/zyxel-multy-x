# mock_zyxel

A local XMPP/zapi mock that pretends to be `xmpp.zyxel.com` plus a paired
WSQ50. Lets OpenMulty's write flows run end-to-end on the laptop without
touching the real router — the only thing you can brick here is a JSON
fixture.

## Why

Three concrete problems the live router gives us:
- **Delete-side writes** on `lan.static-dhcp-table` and `firewall.mac-filter`
  are shaped like destructive operations, and automated clicks on them
  get classifier-blocked.
- **Firmware upload / admin password / reboot** are one tap away from
  bricking the only WSQ50 in the house. The user explicitly deferred them.
- **Port-forward add** hit a native-bridge race ("no data_model in reply")
  that only shows up on slower edit-config paths. We need a reproducible
  harness to prove the bridge fix.

Mocking the server solves all three.

## Scope

The mock speaks every XMPP step the real cloud uses — stream open, SASL
PLAIN, resource bind, session, presence, `app_send_data_model` envelope —
with one exception: no TLS. Zyxel's broker still negotiates
`AES256-SHA`, which modern BoringSSL refuses; we skip it here and run the
stream plain-text over a loopback port. The Kotlin bridge grows a
test-mode arg that drops STARTTLS in exchange.

Zapi payloads are routed by (operation, root) to a fixture under
`fixtures/<op>.<root>.json`. Drop a new one in and the mock replays it
with no code change. Writes with no fixture reply `{"status":"SUCCESS"}`
so screens treat them as successful.

## Mutable state

The mock keeps the "current config" per root in memory so writes
actually affect later reads — delete-flow verification, re-reads after
add, cache round-trips all depend on this:

- **edit-config** stores the new subtree in the state map keyed by
  root. The next get-config returns the stored subtree instead of the
  fixture (so a DHCP delete really shrinks the list, a port-forward
  add shows up on reload, and so on).
- **rpc add-rule / remove-rule on NAT general** mutate the cached
  `top` subtree's `port-forward-rules` list. The max `service-index`
  is computed for new rules, not the last one, so an add after a
  mid-list delete doesn't reuse an index.
- **rpc set-wifi on easy123** finds the BSS entries in the cached
  `interfaces` subtree whose SSID matches the requested Main or
  Guest network group (by "guest" substring) and rewrites
  `if-ssid:ssid`, `if-ssid:psk-setting` and `admin-status`. This
  mirrors how the real router propagates the easy123 shortcut to
  the per-interface config.

State resets on process restart — stop and start the mock to reset
to the on-disk fixtures.

What's NOT covered (deliberate, for a later pass):
- TLS (needs a dev CA and the Kotlin cipher list)
- Multi-device roster (mock pretends one router per session)
- Firmware binary upload (the XMPP side is stubbed; the actual
  byte-pipe to the router's `/zcfg-upgrade` HTTP endpoint is next)

## Run

```
cd tools/mock_zyxel
dart pub get
dart run bin/mock_zyxel.dart --port 5222
```

Then point the Flutter app at it (ZapiService test-mode toggle, TBD —
needs the Kotlin bridge override).

## Adding a fixture

Capture one real reply from the live router (look at the Kotlin bridge's
raw `reply` string, or paste the `data_model` JSON straight into a file)
and save it as `fixtures/<operation>.<root>.json`. `operation` is the
NETCONF op (`get-config`, `edit-config`, `rpc`); `root` is the top-level
subtree (`lan`, `firewall`, `mac-filter`…).
