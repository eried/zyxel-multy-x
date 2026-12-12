# Multy X `/zapi` protocol

The Zyxel Multy X (WSQ50) exposes a NETCONF-over-JSON API on its LAN
address. This document describes everything we have confirmed by reading
the official app's code and talking to a live router.

Last verified: 2026-12-12 against firmware observed on a WSQ50.

## Endpoint

- URL: `https://<router-ip>/zapi` (also on `:8443`, `http://…:80`, `http://…:8080`).
- Method: `POST`.
- TLS: self-signed certificate. Pin or ignore — your choice.
- Headers: `Content-Type: application/json` and `Content-Length` are both
  required. lighttpd returns `411 Length Required` without `Content-Length`.
- Auth: none in the HTTP layer. Access control lives inside the NETCONF
  layer and is driven by the device's pairing state (see below).

## Wire shape

### get-config (read running config)

```json
{
  "rpc": {
    "xmlns": "urn:ietf:params:xml:ns:netconf:base:1.0",
    "message-id": 102,
    "operation": "get-config",
    "params": {
      "source": "running",
      "filter": [
        {
          "<root>": {},
          "xmlns": "<module-namespace>",
          "type": "subtree",
          "root": "<root>"
        }
      ]
    }
  }
}
```

### edit-config (change running config) — write path

```json
{
  "rpc": {
    "xmlns": "urn:ietf:params:xml:ns:netconf:base:1.0",
    "message-id": 103,
    "operation": "edit-config",
    "edit-config-operation": "replace",
    "params": {
      "target": "running",
      "error-option": "stop-on-error",
      "config": [
        {
          "<root>": { ...payload... },
          "xmlns": "<module-namespace>",
          "root": "<root>"
        }
      ]
    }
  }
}
```

### rpc (actions: reboot, restart service, …)

```json
{
  "rpc": {
    "xmlns": "urn:ietf:params:xml:ns:netconf:base:1.0",
    "message-id": 104,
    "operation": "rpc",
    "params": {
      "<root>": { ...input... },
      "xmlns": "<module-namespace>",
      "root": "<root>"
    }
  }
}
```

### reply shape

Success:

```json
{
  "rpc-reply": {
    "xmlns": "...",
    "result": "ok",
    "message-id": 102,
    "data": [{"<root>": { ...payload... }, "xmlns": "...", "type":"subtree", "root":"..."}]
  }
}
```

Error:

```json
{
  "rpc-reply": {
    "xmlns": "...",
    "result": "error",
    "rpc-error": {
      "error-type": "rpc",
      "error-severity": "error",
      "error-tag": "operation_failed",
      "error-message": {"text": "<code>", "xml:lang": "EN"}
    }
  }
}
```

## Known error codes

Values come from the app's `com.zyxel.zapi.ZapiErrorCode` enum. A few are
firmware-side codes not in that enum.

| Code | Meaning | Seen when |
|------|---------|-----------|
| 0    | ok      | success  |
| 2005 | invalid JSON | request body doesn't match the operation's schema |
| 4142 | generic error | validation failed server-side |
| 4147 | access denied | *firmware-side ACL; the device is cloud-paired and the caller is anonymous* |
| 499x-50xx | per-type validation failures | input didn't match a YANG type |

## Module catalog

The app ships 192 Struct classes, one per module. Each maps a YANG
namespace to a root element name:

- Dart source of truth: `packages/multy_zapi/lib/src/catalog.dart`
- Human-readable: [`zapi-catalog.md`](zapi-catalog.md)
- Machine-readable: [`zapi-catalog.json`](zapi-catalog.json)

Regenerate from the decompiled app with:

```bash
python -I tools/extract_catalog.py research/jadx-out/sources docs
python -I tools/generate_dart_catalog.py docs/zapi-catalog.json packages/multy_zapi/lib/src/catalog.dart
```

## Access-control notes

Our WSQ50 (firmware baseline) answers `basic-system-info` to any caller and
returns `4147` for every other module while cloud-paired. The app's
operational transport in this state is **not** direct `/zapi` but XMPP
through Zyxel's cloud; the on-device XMPP agent forwards NETCONF frames to
`/zapi` with full privileges, bypassing the ACL.

Unpaired units (fresh out of the box, or after a factory reset with
cloud-pairing declined) accept the full module catalog with no
authentication. This is the protocol state multyctl targets.
