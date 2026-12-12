"""Non-destructive probes for WSQ50 local-API locks.

Tries, in order, operations that *might* not be gated by the cloud-pairing ACL:
  - NETCONF `get` (operational state) vs `get-config` (config)
  - RPCs that look public (capability, api-version)
  - endpoints other than /zapi observed in the app (/UserLogin on every port,
    /PCloudLogin, /ParentalCtrl)
  - /zapi on each port variant

NEVER tried from here (destructive): /Romreset, edit-config, pair/unpair,
server-control start/stop, firmware upgrade.
"""
import json
import ssl
import sys
import urllib.request
from pathlib import Path

CTX = ssl.create_default_context()
CTX.check_hostname = False
CTX.verify_mode = ssl.CERT_NONE


def post(url, body, timeout=8):
    data = json.dumps(body).encode() if isinstance(body, dict) else body.encode()
    req = urllib.request.Request(url, data=data,
                                 headers={"Content-Type": "application/json"},
                                 method="POST")
    try:
        with urllib.request.urlopen(req, context=CTX, timeout=timeout) as r:
            return r.status, r.read().decode("utf-8", "replace")[:800]
    except urllib.error.HTTPError as e:
        try:
            body = e.read().decode("utf-8", "replace")[:300]
        except Exception:
            body = ""
        return e.code, body
    except Exception as e:
        return 0, repr(e)[:200]


def rpc(router, port, scheme, op, inner, msg_id):
    url = f"{scheme}://{router}:{port}/zapi"
    body = {"rpc": {
        "xmlns": "urn:ietf:params:xml:ns:netconf:base:1.0",
        "message-id": msg_id,
        "operation": op,
        "params": inner,
    }}
    return post(url, body)


def main(router):
    print(f"Target: {router}")

    print("\n=== /zapi: `get` (operational state) on basic-system-info-adjacent roots ===")
    for ns, root in [
        ("urn:zyxel:cpe:system:zyxel-system", "basic-system-info"),
        ("urn:zyxel:cpe:system:zyxel-system-capability", "capability"),
        ("urn:zyxel:cpe:system:zyxel-system", "api-version"),
        ("urn:zyxel:cpe:system:zyxel-system-network-device", "network-devices"),
        ("urn:zyxel:cpe:system:zyxel-system-opmode", "top"),
        ("urn:zyxel:cpe:system:zyxel-system-entitlement", "setup-state"),
        ("urn:zyxel:cpe:system:zyxel-system-entitlement", "support-extender"),
    ]:
        inner = {"filter": [{root: {}, "xmlns": ns, "type": "subtree", "root": root}]}
        code, body = rpc(router, 443, "https", "get", inner, 2001)
        tag = "ok" if '"ok"' in body else ("4147" if "4147" in body else body[:80])
        print(f"  get {root:30} -> {code} {tag}")

    print("\n=== /zapi: `rpc` operation on public-looking RPCs (api-version, capability) ===")
    for ns, root in [
        ("urn:zyxel:cpe:system:zyxel-system", "api-version"),
        ("urn:zyxel:cpe:system:zyxel-system-capability", "capability"),
        ("urn:zyxel:cpe:system:zyxel-system-network-device", "is-wan-port-connected"),
        ("urn:zyxel:cpe:system:zyxel-system-network-device", "access-internet-status"),
        ("urn:zyxel:cpe:system:zyxel-system", "basic-system-info"),
    ]:
        inner = {"xmlns": ns, "root": root, root: {}}
        code, body = rpc(router, 443, "https", "rpc", inner, 3001)
        tag = "ok" if '"ok"' in body else ("4147" if "4147" in body else body[:60])
        print(f"  rpc {root:30} -> {code} {tag}")

    print("\n=== /zapi: `get-config` basic-system-info on every port variant ===")
    for scheme, port in [("http", 80), ("http", 8080), ("https", 443), ("https", 8443)]:
        inner = {"filter": [{"basic-system-info": {}, "xmlns": "urn:zyxel:cpe:system:zyxel-system",
                             "type": "subtree", "root": "basic-system-info"}],
                 "source": "running"}
        code, body = rpc(router, port, scheme, "get-config", inner, 4001)
        tag = "ok" if '"ok"' in body else body[:60]
        print(f"  {scheme}:{port:<5} -> {code} {tag}")

    print("\n=== alternative URL endpoints referenced in the app (read-only HEAD/POST) ===")
    for scheme, port in [("http", 80), ("http", 8080), ("https", 443), ("https", 8443)]:
        for path in ["/UserLogin", "/PCloudLogin", "/ParentalCtrl", "/zapi"]:
            url = f"{scheme}://{router}:{port}{path}"
            code, body = post(url, {}, timeout=4)
            print(f"  POST {url:48} -> {code}")

    print("\n=== /zapi: NETCONF `hello` (RFC6241 capability exchange) ===")
    for body in [
        {"hello": {"capabilities": {"capability": ["urn:ietf:params:netconf:base:1.0"]}}},
        {"rpc": {"message-id": 1, "operation": "hello"}},
    ]:
        code, resp = post(f"https://{router}/zapi", body)
        print(f"  hello -> {code} {resp[:120]}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "192.168.212.1")
