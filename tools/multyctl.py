#!/usr/bin/env python3
"""
multyctl.py — open-source CLI replacement for the Zyxel Multy app.

Talks to a Zyxel Multy X (WSQ50) mesh over Zyxel's cloud XMPP relay.
For the local LAN `/zapi` endpoint, use the Dart `multyctl` in
`packages/multy_zapi/bin/multyctl.dart` (it works today on unpaired units).

This Python version exists because Zyxel's XMPP server only speaks TLS 1.2
with the legacy RSA cipher `AES256-SHA`, which modern BoringSSL / Dart
refuses. Python's OpenSSL accepts it with SECLEVEL=0.

Commands
--------
  cloud-login                           OAuth2 to MyZyxel SSO; saves session
  cloud whoami                          print cached session
  cloud devices [--router <jid>]        list connected end devices (shortcut)
  cloud get <module> [--router <jid>]   any module in the catalog
  cloud modules [filter]                list every known module
  cloud raw <json>                      send a hand-crafted zapi JSON body

Config: `~/.multyx/session.json` (OAuth tokens + xmpp creds + saved_at).
Module catalog: `docs/zapi-catalog.json`.
"""

from __future__ import annotations

import argparse
import base64
import html
import http.server
import json
import os
import re
import secrets
import socket
import ssl
import sys
import time
import urllib.parse
import urllib.request
import uuid
import webbrowser
from pathlib import Path
from typing import Any

# ─── constants from the official Multy X APK (decompiled; public identifiers) ──

CLIENT_ID = "378d32da0c5d28be004a0c76cd33654413a282a2544d4ef2ea49c73c3335e338"
CLIENT_SECRET = "3f2117dec6ea01a49d989d036986eec197b37f47994ed1d242771367af042aa6"
REDIRECT_URI = "multyauth://callback.rb"

SSO_BASE = "https://mycloud-sso.zyxel.com"
XMPP_HOST = "xmpp.zyxel.com"
XMPP_PORT = 443

HOME = Path(os.environ.get("USERPROFILE") or os.environ.get("HOME") or ".")
SESSION_PATH = HOME / ".multyx" / "session.json"
REPO_ROOT = Path(__file__).resolve().parent.parent
CATALOG_PATH = REPO_ROOT / "docs" / "zapi-catalog.json"


# ─── catalog ───────────────────────────────────────────────────────────────────


def load_catalog() -> dict[str, dict]:
    raw = json.loads(CATALOG_PATH.read_text(encoding="utf-8"))
    by_root: dict[str, dict] = {}
    for m in raw:
        by_root[m["root"]] = m
    return by_root


# ─── session ───────────────────────────────────────────────────────────────────


def load_session() -> dict:
    if not SESSION_PATH.exists():
        raise SystemExit("no session. run: multyctl cloud-login")
    return json.loads(SESSION_PATH.read_text(encoding="utf-8"))


def save_session(session: dict) -> None:
    SESSION_PATH.parent.mkdir(parents=True, exist_ok=True)
    session["saved_at"] = time.strftime("%Y-%m-%dT%H:%M:%S")
    SESSION_PATH.write_text(json.dumps(session, indent=2), encoding="utf-8")
    try:
        os.chmod(SESSION_PATH, 0o600)
    except OSError:
        pass


# ─── OAuth2 flow ──────────────────────────────────────────────────────────────


def _authorize_url(locale: str = "en") -> str:
    return (
        f"{SSO_BASE}/oauth/authorize?"
        + urllib.parse.urlencode(
            {
                "client_id": CLIENT_ID,
                "redirect_uri": REDIRECT_URI,
                "response_type": "code",
                "theme": "blue",
                "locale": locale,
            }
        )
    )


def _exchange_code(code: str) -> dict:
    data = urllib.parse.urlencode(
        {
            "grant_type": "authorization_code",
            "code": code,
            "client_id": CLIENT_ID,
            "client_secret": CLIENT_SECRET,
            "redirect_uri": REDIRECT_URI,
        }
    ).encode()
    with urllib.request.urlopen(f"{SSO_BASE}/oauth/token/", data=data, timeout=15) as r:
        return json.loads(r.read())


def _fetch_my_info(uuid_: str, access_token: str) -> dict:
    url = (
        f"{SSO_BASE}/api/v1/my/info?"
        + urllib.parse.urlencode({"uuid": uuid_, "access_token": access_token})
    )
    with urllib.request.urlopen(url, timeout=15) as r:
        return json.loads(r.read())


def _extract_code(s: str) -> str | None:
    s = s.strip().lstrip("\ufeff")  # BOM from Windows-captured file
    try:
        return urllib.parse.urlparse(s).query and urllib.parse.parse_qs(
            urllib.parse.urlparse(s).query
        ).get("code", [None])[0]
    except Exception:
        pass
    m = re.search(r"code=([^&\s]+)", s)
    return m.group(1) if m else None


def cmd_cloud_login(argv: list[str]) -> int:
    url = _authorize_url()
    print("Open this URL in a browser and sign in with your MyZyxel account:\n")
    print(f"  {url}\n")
    print("After signing in, your browser will try to open")
    print("'multyauth://callback.rb?code=...' and fail — that's expected.")
    print("Copy the entire address-bar URL and paste it below.\n")
    try:
        webbrowser.open(url)
    except Exception:
        pass
    line = input("redirected URL (or just the code=... value): ").strip()
    if not line:
        print("aborted.")
        return 2
    code = _extract_code(line)
    if not code:
        print("could not find ?code=... in the input.")
        return 2
    print("exchanging code for tokens…")
    tokens = _exchange_code(code)
    uuid_ = secrets.token_hex(8)
    print("fetching account info…")
    account = _fetch_my_info(uuid_, tokens["access_token"])
    session = {"tokens": tokens, "uuid": uuid_, "account": account}
    save_session(session)
    print()
    print(f"signed in as {account.get('email')} (cloud_id={account.get('id')})")
    print(f"session saved to: {SESSION_PATH}")
    print(f"xmpp jid: {account.get('xmpp_account', {}).get('id')}")
    print("try:  multyctl cloud devices --router <router_jid>")
    return 0


# ─── XMPP transport ───────────────────────────────────────────────────────────


def _tls_ctx() -> ssl.SSLContext:
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    # Zyxel's XMPP accepts only TLSv1.2 + legacy ciphers (RSA / SHA1).
    ctx.set_ciphers("ALL:@SECLEVEL=0")
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.maximum_version = ssl.TLSVersion.TLSv1_2
    return ctx


def _drain(sock: socket.socket | ssl.SSLSocket, want: bytes, timeout: float = 10.0) -> bytes:
    sock.settimeout(timeout)
    buf = b""
    deadline = time.monotonic() + timeout
    while want not in buf and time.monotonic() < deadline:
        try:
            chunk = sock.recv(65536)
        except socket.timeout:
            break
        if not chunk:
            break
        buf += chunk
    return buf


def _wait_message(sock: ssl.SSLSocket, timeout: float = 30.0) -> str:
    sock.settimeout(timeout)
    buf = b""
    deadline = time.monotonic() + timeout
    want = b"<x xmlns='jabber:x:data' type='result'"
    end = b"</message>"
    while True:
        if time.monotonic() > deadline:
            break
        try:
            chunk = sock.recv(65536)
        except socket.timeout:
            continue
        if not chunk:
            break
        buf += chunk
        if want in buf:
            after = buf.index(want)
            if end in buf[after:]:
                break
    return buf.decode("utf-8", "replace")


STREAM_OPEN = (
    b"<?xml version='1.0'?>"
    b"<stream:stream to='xmpp.zyxel.com' "
    b"xmlns='jabber:client' "
    b"xmlns:stream='http://etherx.jabber.org/streams' "
    b"version='1.0'>"
)


def xmpp_connect(user: str, password: str, resource: str, verbose: bool = False) -> ssl.SSLSocket:
    def log(s: str) -> None:
        if verbose:
            sys.stderr.write(f"[xmpp] {s}\n")

    s = socket.create_connection((XMPP_HOST, XMPP_PORT), timeout=15)
    log(f"TCP to {XMPP_HOST}:{XMPP_PORT}")
    s.sendall(STREAM_OPEN)
    _drain(s, b"</stream:features>")
    s.sendall(b"<starttls xmlns='urn:ietf:params:xml:ns:xmpp-tls'/>")
    if b"<proceed" not in _drain(s, b"<proceed"):
        raise RuntimeError("STARTTLS: no <proceed>")
    log("STARTTLS: upgrading")
    s = _tls_ctx().wrap_socket(s, server_hostname=XMPP_HOST)
    s.sendall(STREAM_OPEN)
    _drain(s, b"</stream:features>")
    auth = base64.b64encode(f"\0{user}\0{password}".encode()).decode()
    s.sendall(
        f"<auth xmlns='urn:ietf:params:xml:ns:xmpp-sasl' mechanism='PLAIN'>{auth}</auth>".encode()
    )
    sasl = _drain(s, b"<success", 6.0)
    if b"<success" not in sasl:
        raise RuntimeError(f"SASL failure: {sasl.decode('utf-8', 'replace')[:300]}")
    log("SASL PLAIN ok")
    s.sendall(STREAM_OPEN)
    _drain(s, b"</stream:features>")
    bid = f"bind-{uuid.uuid4().hex[:8]}"
    s.sendall(
        f"<iq id='{bid}' type='set'>"
        f"<bind xmlns='urn:ietf:params:xml:ns:xmpp-bind'>"
        f"<resource>{html.escape(resource)}</resource></bind></iq>".encode()
    )
    _drain(s, f"id='{bid}'".encode(), 5.0)
    sid = f"sess-{uuid.uuid4().hex[:8]}"
    s.sendall(
        f"<iq id='{sid}' type='set'>"
        f"<session xmlns='urn:ietf:params:xml:ns:xmpp-session'/></iq>".encode()
    )
    _drain(s, f"id='{sid}'".encode(), 5.0)
    s.sendall(b"<presence/>")
    time.sleep(0.3)
    log("ready")
    return s


def build_zapi_body(root: str, namespace: str, kind: str) -> dict:
    msg_id = int(time.time())
    if kind == "config":
        return {
            "rpc": {
                "xmlns": "urn:ietf:params:xml:ns:netconf:base:1.0",
                "message-id": msg_id,
                "operation": "get-config",
                "params": {
                    "filter": [
                        {
                            root: {},
                            "xmlns": namespace,
                            "type": "subtree",
                            "root": root,
                        }
                    ],
                    "source": "running",
                },
            }
        }
    return {
        "rpc": {
            "xmlns": "urn:ietf:params:xml:ns:netconf:base:1.0",
            "message-id": msg_id,
            "operation": "rpc",
            "params": {root: {}, "xmlns": namespace, "root": root},
        }
    }


def send_zapi(
    sock: ssl.SSLSocket,
    router_jid: str,
    auth_token: str,
    cloud_id: str,
    body: dict,
) -> dict:
    thread = f"t-{uuid.uuid4().hex[:10]}"
    payload = json.dumps(body)
    msg = (
        f"<message to='{router_jid}' type='normal' xml:lang='en'>"
        f"<thread>{thread}</thread>"
        f"<x xmlns='jabber:x:data' type='submit'>"
        f"<title>app_send_data_model</title>"
        f"<field type='hidden' var='authentication_token'><value>{html.escape(auth_token)}</value></field>"
        f"<field type='hidden' var='cloud_id'><value>{html.escape(cloud_id)}</value></field>"
        f"<field type='text-single' var='data_model'><value><![CDATA[{payload}]]></value></field>"
        f"<field type='hidden' var='timeout'><value>120</value></field>"
        f"<field type='hidden' var='api_version'><value>2</value></field>"
        f"<field type='hidden' var='total'><value>1</value></field>"
        f"<field type='hidden' var='number'><value>1</value></field>"
        f"</x></message>"
    ).encode()
    sock.sendall(msg)
    reply = _wait_message(sock, 30.0)
    m = re.search(
        r"var=['\"]data_model['\"]\s*>\s*<value>(.*?)</value>", reply, re.S
    )
    if not m:
        raise RuntimeError(f"no data_model in reply: {reply[:800]}")
    raw = html.unescape(m.group(1).strip())
    try:
        return json.loads(raw)
    except json.JSONDecodeError as e:
        raise RuntimeError(f"data_model not JSON ({e}): {raw[:600]}")


# ─── cloud commands ────────────────────────────────────────────────────────────


def open_xmpp(session: dict, verbose: bool = False) -> ssl.SSLSocket:
    # Zyxel rotates both the XMPP password AND the authentication_token on
    # every `/api/v1/my/info` call. The router validates against the live
    # cloud, so we must call my/info freshly before each XMPP session and
    # use whatever it returns verbatim.
    acc = _fetch_my_info(session["uuid"], session["tokens"]["access_token"])
    session["account"] = acc
    save_session(session)
    jid = acc["xmpp_account"]["id"]
    pw = acc["xmpp_account"]["password"]
    user = jid.split("@", 1)[0]
    resource = f"multyctl-{uuid.uuid4().hex[:6]}"
    return xmpp_connect(user, pw, resource, verbose=verbose)


def cmd_cloud_whoami(_: list[str]) -> int:
    session = load_session()
    acc = session["account"]
    print(
        json.dumps(
            {
                "email": acc.get("email"),
                "cloud_id": acc.get("id"),
                "xmpp_jid": acc.get("xmpp_account", {}).get("id"),
                "saved_at": session.get("saved_at"),
                "token_expires_in": session["tokens"].get("expires_in"),
            },
            indent=2,
        )
    )
    return 0


def cmd_cloud_modules(argv: list[str]) -> int:
    catalog = load_catalog()
    q = argv[0].lower() if argv else ""
    for root, m in sorted(catalog.items()):
        if q and q not in root and q not in m["namespace"]:
            continue
        print(f"{root:42s}  {m['kind']:6s} {m['namespace']}")
    return 0


def _cmd_cloud_get_module(
    router_jid: str, module: dict, verbose: bool = False
) -> int:
    session = load_session()
    body = build_zapi_body(module["root"], module["namespace"], module["kind"])
    sock = open_xmpp(session, verbose=verbose)
    # open_xmpp refreshes session["account"] with the live tokens.
    auth = session["account"]["authentication_token"]
    cloud = session["account"]["id"]
    try:
        reply = send_zapi(sock, router_jid, auth, cloud, body)
    finally:
        try:
            sock.sendall(b"</stream:stream>")
            sock.close()
        except Exception:
            pass
    # Unwrap: {rpc-reply:{data:[{<root>:<payload>,...}]}}
    if isinstance(reply, dict) and "rpc-reply" in reply:
        rr = reply["rpc-reply"]
        if isinstance(rr, dict) and rr.get("rpc-error"):
            err = rr["rpc-error"]
            code = err.get("error-message", {}).get("text", "?")
            print(f"router refused: code {code}", file=sys.stderr)
            print(json.dumps(reply, indent=2))
            return 3
        data = rr.get("data")
        if isinstance(data, list) and data and isinstance(data[0], dict):
            inner = data[0].get(module["root"])
            if inner is not None:
                print(json.dumps(inner, indent=2, ensure_ascii=False))
                return 0
    print(json.dumps(reply, indent=2, ensure_ascii=False))
    return 0


def cmd_cloud_get(argv: list[str], router_jid: str, verbose: bool) -> int:
    if not argv:
        print("usage: multyctl cloud get <module>   (see cloud modules)", file=sys.stderr)
        return 2
    catalog = load_catalog()
    key = argv[0]
    mod = catalog.get(key)
    if not mod:
        print(f"unknown module: {key}", file=sys.stderr)
        return 2
    return _cmd_cloud_get_module(router_jid, mod, verbose=verbose)


def cmd_cloud_devices(argv: list[str], router_jid: str, verbose: bool) -> int:
    as_json = "--json" in argv
    catalog = load_catalog()
    mod = catalog.get("network-devices")
    if not mod:
        print("catalog missing network-devices", file=sys.stderr)
        return 2
    # Force get-config kind — the router returns a cleaner shape than the rpc variant.
    mod = {**mod, "kind": "config"}
    if as_json:
        return _cmd_cloud_get_module(router_jid, mod, verbose=verbose)

    # Pretty table path: fetch, parse, format.
    session = load_session()
    body = build_zapi_body(mod["root"], mod["namespace"], mod["kind"])
    sock = open_xmpp(session, verbose=verbose)
    auth = session["account"]["authentication_token"]
    cloud = session["account"]["id"]
    try:
        reply = send_zapi(sock, router_jid, auth, cloud, body)
    finally:
        try:
            sock.sendall(b"</stream:stream>")
            sock.close()
        except Exception:
            pass
    try:
        devices = reply["rpc-reply"]["data"][0]["network-devices"]["device"]
    except (KeyError, IndexError, TypeError):
        print(json.dumps(reply, indent=2))
        return 3
    _print_device_table(devices)
    return 0


def _print_device_table(devices: list[dict]) -> None:
    def radio(d: dict) -> str:
        if d.get("connection-type") == "ethernet":
            return "eth"
        w = d.get("wifi-status") or {}
        r = w.get("radio") or ""
        rssi = w.get("rssi")
        return f"{r:>5s}/{rssi}" if r else ""

    def dtype(d: dict) -> str:
        t = d.get("device-type", "")
        if d.get("guest"):
            t += "*"
        return t

    rows = []
    for d in devices:
        rows.append(
            (
                "up" if d.get("alive-status") else "--",
                d.get("device-type", "")[:10],
                d.get("ipv4-address", ""),
                d.get("id", ""),
                radio(d),
                d.get("device-name") or d.get("host-name") or "",
            )
        )
    rows.sort(key=lambda r: (r[0] != "up", r[1], r[2]))
    # Alive + guest totals
    alive = sum(1 for d in devices if d.get("alive-status"))
    header = ("st", "type", "ipv4", "mac", "radio", "name")
    widths = [
        max(len(str(x)) for x in col) for col in zip(header, *rows)
    ]
    fmt = "  ".join(f"{{:<{w}}}" for w in widths)
    print(fmt.format(*header))
    print(fmt.format(*("-" * w for w in widths)))
    for r in rows:
        print(fmt.format(*r))
    print(f"\n{alive}/{len(devices)} devices online.")


# ─── argv ──────────────────────────────────────────────────────────────────────


def _usage() -> None:
    print(__doc__)


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)

    # Global flags
    router_jid = os.environ.get("MULTY_ROUTER_JID", "")
    verbose = False
    out: list[str] = []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--router", "--router-jid") and i + 1 < len(argv):
            router_jid = argv[i + 1]
            i += 2
            continue
        if a in ("-v", "--verbose"):
            verbose = True
            i += 1
            continue
        if a in ("-h", "--help"):
            _usage()
            return 0
        out.append(a)
        i += 1
    argv = out

    if not argv:
        _usage()
        return 2
    cmd = argv[0]

    if cmd == "cloud-login":
        return cmd_cloud_login(argv[1:])
    if cmd != "cloud":
        print(f"unknown command: {cmd}", file=sys.stderr)
        _usage()
        return 2
    if len(argv) < 2:
        print("usage: multyctl cloud {whoami|devices|get <module>|modules [filter]|raw <json>}", file=sys.stderr)
        return 2
    sub = argv[1]
    rest = argv[2:]
    if sub == "whoami":
        return cmd_cloud_whoami(rest)
    if sub == "modules":
        return cmd_cloud_modules(rest)
    if sub == "devices":
        if not router_jid:
            print("--router <jid>@xmpp.zyxel.com required", file=sys.stderr)
            return 2
        return cmd_cloud_devices(rest, router_jid, verbose)
    if sub == "get":
        if not router_jid:
            print("--router <jid>@xmpp.zyxel.com required", file=sys.stderr)
            return 2
        return cmd_cloud_get(rest, router_jid, verbose)

    print(f"unknown cloud subcommand: {sub}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        sys.exit(130)
