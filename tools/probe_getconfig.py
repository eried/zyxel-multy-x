"""Read-only probe: send a NETCONF get-config for every catalog entry.

Usage: python -I tools/probe_getconfig.py <router-ip> <catalog.json> <out-dir>

Only `get-config` is sent: it reads the running configuration and changes
nothing. Replies may contain secrets (Wi-Fi keys), so keep <out-dir> private.
"""
import json
import ssl
import sys
import urllib.request
from pathlib import Path

CTX = ssl.create_default_context()
CTX.check_hostname = False
CTX.verify_mode = ssl.CERT_NONE  # routers use a self-signed certificate


def get_config(host: str, xmlns: str, root: str, msg_id: int) -> dict:
    body = {"rpc": {
        "xmlns": "urn:ietf:params:xml:ns:netconf:base:1.0",
        "message-id": msg_id,
        "operation": "get-config",
        "params": {"source": "running",
                   "filter": [{root: {}, "xmlns": xmlns, "type": "subtree", "root": root}]},
    }}
    req = urllib.request.Request(f"https://{host}/zapi", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"}, method="POST")
    with urllib.request.urlopen(req, context=CTX, timeout=20) as r:
        return json.loads(r.read().decode("utf-8", "replace"))


def main(host: str, catalog: Path, out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    seen = set()
    summary = []
    for i, e in enumerate(json.loads(catalog.read_text(encoding="utf-8"))):
        key = (e.get("namespace"), e.get("root"))
        if None in key or key in seen:
            continue
        seen.add(key)
        try:
            reply = get_config(host, key[0], key[1], 1000 + i)
            result = reply.get("rpc-reply", {}).get("result", "?")
        except Exception as ex:  # noqa: BLE001 - record and continue
            reply, result = {"error": str(ex)}, "exception"
        fname = f"{key[0].split(':')[-1]}__{key[1]}.json"
        (out / fname).write_text(json.dumps(reply, indent=1), encoding="utf-8")
        size = len(json.dumps(reply))
        summary.append({"namespace": key[0], "root": key[1], "result": result, "bytes": size})
        print(f"{result:9} {size:7}  {key[0]}  {key[1]}")
    (out / "_summary.json").write_text(json.dumps(summary, indent=1), encoding="utf-8")


if __name__ == "__main__":
    main(sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3]))
