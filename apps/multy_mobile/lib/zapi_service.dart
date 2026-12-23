import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:multy_zapi/multy_zapi.dart';
import 'package:path_provider/path_provider.dart';

import 'native_xmpp_transport.dart';

/// Reachability snapshot the whole app subscribes to via
/// `ZapiService.connectivity`. `lastOkAt` is wall-clock from the last
/// successful _send; `lastErrorAt` + `lastError` set the moment one fails
/// and clear on the next success. Screens use this to render an offline
/// banner over whatever cached data they still have on screen.
@immutable
class ConnectivityState {
  const ConnectivityState({this.lastOkAt, this.lastErrorAt, this.lastError});
  final DateTime? lastOkAt;
  final DateTime? lastErrorAt;
  final String? lastError;

  /// true when the most recent _send failed and no newer one succeeded.
  bool get isOffline =>
      lastErrorAt != null &&
      (lastOkAt == null || lastErrorAt!.isAfter(lastOkAt!));
}

/// High-level wrapper: hides session refresh, XMPP transport lifecycle, and
/// request-body framing for every zapi module we talk to. Features screens
/// call `ZapiService.get(…)` or `ZapiService.rpc(…)` or `ZapiService.editConfig(…)`
/// and never touch the transport directly.
class ZapiService {
  ZapiService({
    required this.session,
    required this.routerJid,
    this.transportOverride,
  });

  final CloudSession session;
  final String routerJid;

  /// Testing hook: when set, every `_send` goes through this transport
  /// instead of refreshing the cloud session and opening a real XMPP
  /// socket. Lets wire-shape tests assert exactly what the router would
  /// receive without a network round-trip. Never set in production
  /// builds — production always refreshes the session first.
  final ZapiTransport Function()? transportOverride;

  /// Live reachability. Flipped on every _send; see ConnectivityState.
  final ValueNotifier<ConnectivityState> connectivity =
      ValueNotifier<ConnectivityState>(const ConnectivityState());

  /// Bumped when a retry asked for by the user reaches the router
  /// again, so every tab can swap its cached snapshot for live data.
  final ValueNotifier<int> reconnected = ValueNotifier<int>(0);

  /// One cheap read to see whether the router answers again. True when
  /// it does; the tabs then reload themselves.
  Future<bool> retryConnection() async {
    try {
      await fetchSystemState();
    } catch (_) {
      return false;
    }
    reconnected.value++;
    return true;
  }

  Future<File> _sessionFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/multy_session.json');
  }

  /// How long one set of rotated cloud tokens is reused.
  static const accountReuse = Duration(seconds: 40);
  static CloudSession? _accountFor;
  static DateTime? _accountAt;

  static CloudAccountInfo? _recentAccount(CloudSession session) {
    final at = _accountAt;
    if (at == null || !identical(_accountFor, session)) return null;
    if (DateTime.now().difference(at) > accountReuse) return null;
    return session.account;
  }

  static void _forgetAccount() => _accountAt = null;

  Future<ZapiTransport> _openTransport() async {
    final override = transportOverride;
    if (override != null) return override();
    // MOCK_HOST / MOCK_PORT come from --dart-define and route the
    // Kotlin bridge at a local mock_zyxel instance in plain text.
    // The real cloud path (xmpp.zyxel.com:443 + AES256-SHA) stays the
    // only path a production build ever takes — the defines just
    // don't fire. When MOCK_HOST is set we also skip the cloud auth
    // refresh so the dev build runs with no MyZyxel credentials at
    // all; placeholder user/password/token/cloudId are fine because
    // the mock accepts anything.
    const mockHost = String.fromEnvironment('MOCK_HOST');
    const mockPort = int.fromEnvironment('MOCK_PORT', defaultValue: 0);
    final bool mockMode = mockHost.isNotEmpty;

    if (mockMode) {
      return NativeXmppTransport(
        username: 'mock',
        password: 'mock',
        routerJid: routerJid,
        authenticationToken: 'mock',
        cloudId: 'mock',
        mockHost: mockHost,
        mockPort: mockPort == 0 ? null : mockPort,
      );
    }

    // Zyxel rotates both xmpp password and authentication_token on every
    // /api/v1/my/info call, and the router validates against the live
    // tokens — refresh before every request.
    // ...but not more often than needed: the tokens stay valid until
    // the next my/info call, so a burst of requests shares one set.
    // Anything that fails drops them (see [_sendNow]), which also
    // covers another phone or the stock app rotating them under us.
    var account = _recentAccount(session);
    if (account == null) {
      final auth = ZyxelCloudAuth();
      try {
        // Also renews an expired access token with the refresh token.
        account = await session.refreshAccount(auth);
      } finally {
        auth.close();
      }
      await session.save(file: await _sessionFile());
      _accountFor = session;
      _accountAt = DateTime.now();
    }
    return NativeXmppTransport(
      username: account.xmppJid.split('@').first,
      password: account.xmppPassword,
      routerJid: routerJid,
      authenticationToken: account.authenticationToken,
      cloudId: account.cloudId,
    );
  }

  /// get-config: returns the body under `rpc-reply.data[0][<root>]` or throws.
  Future<Map<String, dynamic>> getConfig(String root, String namespace) async {
    final body = {
      'rpc': {
        'xmlns': 'urn:ietf:params:xml:ns:netconf:base:1.0',
        'message-id': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'operation': 'get-config',
        'params': {
          'filter': [
            {root: {}, 'xmlns': namespace, 'type': 'subtree', 'root': root}
          ],
          'source': 'running',
        },
      },
    };
    final reply = await _send(body);
    return _unwrapGet(reply, root);
  }

  /// RPC call (operation: "rpc") with an empty body (`{<root>: {}}`).
  /// Works for every verified read-side RPC — basic-system-info aside, which
  /// the router stubbornly answers only via get-config.
  Future<Map<String, dynamic>> rpc(String root, String namespace,
      {Map<String, dynamic>? input}) async {
    final body = {
      'rpc': {
        'xmlns': 'urn:ietf:params:xml:ns:netconf:base:1.0',
        'message-id': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'operation': 'rpc',
        'params': {
          root: input == null ? const <String, dynamic>{} : {'input': input},
          'xmlns': namespace,
          'root': root,
        },
      },
    };
    final reply = await (input == null ? _send(body) : _write(body));
    return _unwrapGet(reply, root);
  }

  /// RPC that changes something. Unlike [rpc] it does not insist on a
  /// `data` payload in the reply (many write RPCs answer with a bare
  /// status); it only turns an `rpc-error` into an exception.
  Future<Map<String, dynamic>> rpcWrite(String root, String namespace,
      {required Map<String, dynamic> input}) async {
    final reply = await _write({
      'rpc': {
        'xmlns': 'urn:ietf:params:xml:ns:netconf:base:1.0',
        'message-id': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'operation': 'rpc',
        'params': {
          root: {'input': input},
          'xmlns': namespace,
          'root': root,
        },
      },
    });
    _throwOnRpcError(reply);
    return reply;
  }

  static void _throwOnRpcError(Map<String, dynamic> reply) {
    final rr = reply['rpc-reply'];
    if (rr is Map && rr['rpc-error'] is Map) {
      final err = rr['rpc-error'] as Map;
      final code = (err['error-message'] as Map?)?['text']?.toString() ?? '?';
      throw ZapiTransportError('router error $code: $err');
    }
  }

  /// edit-config: write a module. `config` is whatever goes under `<root>: ...`.
  ///
  /// `op` defaults to `merge` — the router keeps fields you don't send and
  /// overwrites those you do. Pass `"replace"` when you need the wire value
  /// to become the full new state of the subtree (for example to delete an
  /// item from a list by sending the shorter list); `edit-config-operation`
  /// sits on `rpc`, matching `StructRpc` in the stock APK.
  Future<Map<String, dynamic>> editConfig(
    String root,
    String namespace,
    Map<String, dynamic> config, {
    String op = 'merge',
  }) async {
    final body = {
      'rpc': {
        'xmlns': 'urn:ietf:params:xml:ns:netconf:base:1.0',
        'message-id': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'operation': 'edit-config',
        if (op != 'merge') 'edit-config-operation': op,
        'params': {
          'target': 'running',
          'error-option': 'stop-on-error',
          'config': [
            {root: config, 'xmlns': namespace, 'root': root}
          ],
        },
      },
    };
    return _write(body);
  }

  // The four home tabs overlap: Site, Mesh and Devices all want the
  // client list, Site and WiFi both want the SSIDs. With one request
  // at a time, asking the router for each copy made a cold start take
  // several times longer than it had to, and left the tabs showing
  // different counts meanwhile. A read listed here is shared: callers
  // get the request already in flight, or its answer if it is under
  // [sharedReadFor] old. Any write drops everything held.
  static const sharedReadFor = Duration(seconds: 15);
  final _sharedReads = <String, _SharedRead>{};

  Future<Map<String, dynamic>> _shared(
      String key, Future<Map<String, dynamic>> Function() read) {
    final held = _sharedReads[key];
    if (held != null &&
        (held.doneAt == null ||
            DateTime.now().difference(held.doneAt!) < sharedReadFor)) {
      return held.result;
    }
    final entry = _SharedRead(read());
    _sharedReads[key] = entry;
    entry.result.then((_) {
      entry.doneAt = DateTime.now();
    }, onError: (_) {
      if (identical(_sharedReads[key], entry)) _sharedReads.remove(key);
    });
    return entry.result;
  }

  /// Forget shared reads: something was written, so they may be stale.
  void _forgetSharedReads() => _sharedReads.clear();

  Future<Map<String, dynamic>> _write(Map<String, dynamic> body) {
    _forgetSharedReads();
    return _send(body).whenComplete(_forgetSharedReads);
  }

  // One request at a time, app-wide. Every request signs in to the XMPP
  // relay with credentials that rotate on each account-info call, so two
  // requests in flight (four tabs refreshing at once) invalidate each
  // other and the loser fails with SASL <not-authorized/>. Static so
  // every ZapiService instance shares the queue.
  static Future<void> _queue = Future<void>.value();

  Future<Map<String, dynamic>> _send(Map<String, dynamic> body) {
    final done = Completer<void>();
    final prev = _queue;
    _queue = done.future;
    return prev.then((_) => _sendNow(body)).whenComplete(done.complete);
  }

  Future<Map<String, dynamic>> _sendNow(Map<String, dynamic> body) async {
    // Retry only on SASL auth failures (xmpp password rotates on
    // every /api/v1/my/info call). Any *other* error — including
    // reply timeout — must not retry: the write may have landed on
    // the router and a blind resend duplicates it. This is why
    // add-rule and friends used to create two records per tap.
    for (var attempt = 0; attempt < 3; attempt++) {
      final sw = Stopwatch()..start();
      final t = await _openTransport();
      final authMs = sw.elapsedMilliseconds;
      try {
        final reply = await t.send(body);
        debugPrint('[zapi] auth ${authMs}ms, total ${sw.elapsedMilliseconds}ms');
        connectivity.value = ConnectivityState(lastOkAt: DateTime.now());
        return reply;
      } catch (e) {
        _forgetAccount();
        final s = e.toString();
        final isAuthFailure = s.contains('not-authorized') ||
            s.contains('SASL failed');
        // Auth failures happen before the request is delivered, so
        // retrying them is safe. Give the relay a moment between tries.
        if (isAuthFailure && attempt < 2) {
          await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
        }
        if (!isAuthFailure || attempt == 2) {
          connectivity.value = ConnectivityState(
            lastOkAt: connectivity.value.lastOkAt,
            lastErrorAt: DateTime.now(),
            lastError: s,
          );
          rethrow;
        }
      } finally {
        await t.close();
      }
    }
    throw ZapiTransportError('send failed');
  }

  Map<String, dynamic> _unwrapGet(Map<String, dynamic> reply, String root) {
    final rr = reply['rpc-reply'];
    if (rr is! Map) throw ZapiTransportError('no rpc-reply: $reply');
    final err = rr['rpc-error'];
    if (err is Map) {
      // The router answered, so the stream and its sign-in are fine:
      // keep them for the next request.
      final code = (err['error-message'] as Map?)?['text']?.toString() ?? '?';
      throw ZapiTransportError('router error $code: $err');
    }
    final data = rr['data'];
    if (data is! List || data.isEmpty) {
      throw ZapiTransportError('empty data in reply: $reply');
    }
    final first = data.first;
    if (first is Map && first[root] is Map) {
      return Map<String, dynamic>.from(first[root] as Map);
    }
    throw ZapiTransportError('root $root missing in reply: $reply');
  }
}

/// Pause between read-backs after a DHCP write. Tests shorten it.
Duration dhcpVerifyDelay = const Duration(milliseconds: 1500);

/// Convenience readers — all the queries we need for the overview screen.
extension ZapiFeatures on ZapiService {
  Future<SystemState> fetchSystemState() async {
    final r = await _shared('system-state',
        () => getConfig('system-state', 'urn:zyxel:cpe:system:zyxel-system'));
    return SystemState.fromJson(r);
  }

  /// Fetch every SSID BSS from the authoritative ietf-interfaces YANG config.
  /// This is the real source; the easy123 `get-wifi-configuration` RPC
  /// returns the setup-wizard's cached placeholders.
  Future<List<WifiBss>> fetchWifiBssList() async {
    final r = await _shared(
        'interfaces',
        () => getConfig(
            'interfaces', 'urn:ietf:params:xml:ns:yang:ietf-interfaces'));
    final list = (r['interface'] as List?) ?? const [];
    final out = <WifiBss>[];
    for (final e in list) {
      if (e is! Map) continue;
      final m = e.cast<String, dynamic>();
      if (m['if-ssid:ssid'] == null) continue;
      out.add(WifiBss.fromJson(m));
    }
    return out;
  }

  /// set-wifi: easy123 shortcut — only updates the easy-wizard writers
  /// (which propagate to Main/Guest on both bands). Prefer edit-config
  /// on the real interface for per-band changes, but this is simpler for
  /// the common cases: rename both bands at once, change the passphrase.
  Future<void> setWifi({
    required String network,
    String? ssid,
    String? ssid5g,
    String? passphrase,
    bool? enabled,
  }) async {
    final input = <String, dynamic>{'network': network};
    if (ssid != null) input['ssid'] = ssid;
    if (ssid5g != null) input['ssid-5g'] = ssid5g;
    if (enabled != null) input['enabled'] = enabled;
    if (passphrase != null) {
      input['psk'] = {
        'current-case': 'case_key-passphrase',
        'case_key-passphrase': {'key-passphrase': passphrase},
      };
    }
    await rpc('set-wifi', 'urn:zyxel:cpe:system:zyxel-system-easy123',
        input: input);
  }

  Future<List<MeshNode>> fetchExtenders({String? mainRouterModel}) async {
    final r = await _shared(
        'support-extender',
        () => rpc('support-extender',
            'urn:zyxel:cpe:system:zyxel-system-wifi-system'));
    final out = (r['output'] as Map?)?.cast<String, dynamic>() ?? const {};
    final list = (out['extender-list'] as List?) ?? const [];
    final all = [
      for (final e in list)
        if (e is Map) MeshNode.fromJson(e.cast<String, dynamic>())
    ];
    return dedupeExtenderList(all, mainRouterModel: mainRouterModel);
  }

  Future<List<ConnectedDevice>> fetchNetworkDevices() async {
    final r = await _shared(
        'network-devices',
        () => getConfig('network-devices',
            'urn:zyxel:cpe:system:zyxel-system-network-device'));
    final list = (r['device'] as List?) ?? const [];
    return [
      for (final e in list)
        if (e is Map) ConnectedDevice.fromJson(e.cast<String, dynamic>())
    ];
  }

  /// MACs of the WiFi clients attached to the main unit's own radios,
  /// from `interfaces-state`. The client list never says which unit a
  /// device is on, so this is the only hint: an online WiFi client that
  /// is not in here is on an extender.
  Future<Set<String>> fetchMainUnitStations() async {
    return mainUnitStations(await _shared(
        'interfaces-state',
        () => getConfig('interfaces-state',
            'urn:ietf:params:xml:ns:yang:ietf-interfaces')));
  }

  /// RPC: reboot the main router. Returns when the router has acknowledged
  /// the request; the box will take ~60-90 s to come back.
  Future<void> rebootMainRouter() async {
    await rpc('system-restart', 'urn:zyxel:cpe:system:zyxel-system');
  }

  /// Turn one unit's status LEDs on or off. [mac] is the unit's `mac`
  /// from system-devices-state; the router answers error 2586 without
  /// it. The value is `On` / `Off` exactly as the stock app's
  /// EnumLedSwitch spells it (upper-case is refused too).
  Future<void> setLedSwitch(bool on, {required String mac}) async {
    // rpcWrite: the reply is a bare ok with no data block.
    await rpcWrite('switch-led',
        'urn:zyxel:cpe:system:zyxel-system-wifi-system',
        input: {'mac': mac, 'led-switch': on ? 'On' : 'Off'});
  }

  /// RPC: block a MAC address at the IPv4 firewall for `lastingTime`
  /// seconds. Zyxel's stock app defaults to 3600 (1 hour). Pattern +
  /// namespace reversed from StructInputBlock in the stock app.
  Future<Map<String, dynamic>> blockDeviceMac(
    String mac, {
    int lastingTimeSeconds = 3600,
  }) async {
    return await rpc(
      'block',
      'urn:zyxel:cpe:applications:zyxel-applications-ipv4-firewall',
      input: {
        'mac-address': mac,
        'lasting-time': lastingTimeSeconds,
      },
    );
  }

  /// RPC: lift the block on a previously blocked MAC address.
  Future<Map<String, dynamic>> unblockDeviceMac(String mac) async {
    return await rpc(
      'unblock',
      'urn:zyxel:cpe:applications:zyxel-applications-ipv4-firewall',
      input: {'mac-address': mac},
    );
  }

  /// Non-destructive feature probes — each returns the raw JSON config if
  /// the module exists, or null if the router refuses it (ACL / absent).
  // Namespaces come from the stock app's EnumNamespace.java. Root names
  // come from EnumRoot.java in the same package. "cyber-security" on
  // newer firmware replaced "parental-control" (per a migration RPC in
  // the enum called replace-original-parental-control-config-...).
  // "top" is Zyxel's catch-all root for modules that otherwise lack a
  // single named root; used here for NAT (upnp lives under it).
  Future<Map<String, dynamic>?> probeFirewall() => _probeConfig(
      'firewall', 'urn:zyxel:cpe:applications:zyxel-applications-ipv4-firewall');
  Future<Map<String, dynamic>?> probeQos() => _probeConfig(
      'top', 'urn:zyxel:cpe:applications:zyxel-applications-bandwidth');
  Future<Map<String, dynamic>?> probeParentalControl() => _probeConfig(
      'cyber-security',
      'urn:zyxel:cpe:applications:zyxel-applications-cyber-security');
  Future<Map<String, dynamic>?> probeDdns() => _probeConfig(
      'top', 'urn:zyxel:cpe:applications:zyxel-applications-ddns');
  Future<Map<String, dynamic>?> probeWanStatus() => _probeConfig(
      'wan', 'urn:zyxel:cpe:system:zyxel-system-wan-profile');
  Future<Map<String, dynamic>?> probeUpnp() => _probeConfig(
      'top', 'urn:zyxel:cpe:applications:zyxel-applications-upnp');

  /// system-devices-state: firmware-version + system-firmware-version
  /// for every paired puck (main router and each extender). The stock app
  /// reads it with get-config; asking for it as an RPC makes the router
  /// answer error 2002. Read-only, no cloud round-trip.
  Future<Map<String, dynamic>?> probeFirmware() async {
    final r = await getConfig('system-devices-state',
        'urn:zyxel:cpe:system:zyxel-system-wifi-system');
    return r.isEmpty ? null : r;
  }

  /// Flip the IPv4 firewall master switch. The read side exposes
  /// enable-firewall; the write just sends that one field via
  /// edit-config - no other keys needed (verified against the stock
  /// app's FirewallFragment payload).
  Future<void> setFirewallEnabled(bool enabled) async {
    await editConfig('firewall',
        'urn:zyxel:cpe:applications:zyxel-applications-ipv4-firewall',
        {'enable-firewall': enabled});
  }

  /// Turn UPnP on or off. Same shape as the stock app's Settings
  /// switch (`C3276gY.m6927t`): edit-config on `top` in the upnp
  /// namespace carrying only `enabled`.
  Future<void> setUpnpEnabled(bool enabled) async {
    await editConfig('top',
        'urn:zyxel:cpe:applications:zyxel-applications-upnp',
        {'enabled': enabled});
  }

  // ─── Firmware upgrade — read side only ────────────────────────────
  // The read RPCs below are safe to call from any screen. The write
  // RPCs (on-line-download, on-line-upgrade, on-line-cancel) are
  // documented in docs/write-flow-wire-shapes.md but intentionally
  // NOT wired here: an interrupted on-line-upgrade can brick the
  // router, and Open Multy does not attempt to replicate the stock
  // app's resumable download state machine. Catalog entries onLine*
  // on urn:zyxel:cpe:system:zyxel-system-firmware-upgrade.
  static const _fwNs =
      'urn:zyxel:cpe:system:zyxel-system-firmware-upgrade';

  /// Ask the router to poll Zyxel's cloud for a newer build. Output:
  /// `version`, `firmware-name`, `release-date`, `release-note`,
  /// `note`, `firmware-size`, `result`. Read-only: no download starts.
  Future<Map<String, dynamic>> checkFirmware() =>
      rpc('on-line-check', _fwNs);

  /// What Zyxel currently offers for each model in the mesh, the way
  /// the stock app's Information screen asks: `on-line-check-rms`
  /// (one `firmware-list[]` row per model), falling back to the older
  /// `on-line-check` (main unit only). Read-only.
  Future<List<FirmwareOffer>> checkFirmwareUpdates() async {
    try {
      final r = await rpc('on-line-check-rms', _fwNs,
          input: const {'zapi-version': '5'});
      final out = r['output'] is Map ? r['output'] as Map : r;
      final offers = [
        for (final e in (out['firmware-list'] as List?) ?? const [])
          if (e is Map) FirmwareOffer.fromJson(e)
      ].where((o) => o.version.isNotEmpty).toList();
      if (offers.isNotEmpty) return offers;
    } on ZapiTransportError {
      // Older firmware has no -rms variant; ask the plain one.
    }
    final r = await checkFirmware();
    final out = r['output'] is Map ? r['output'] as Map : r;
    final o = FirmwareOffer.fromJson(out);
    return o.version.isEmpty ? const [] : [o];
  }

  /// Progress of an in-flight download started by the stock app or
  /// a previous session; we never start one ourselves. Output:
  /// `download-percent` and `result`.
  Future<Map<String, dynamic>> firmwareDownloadStatus() =>
      rpc('on-line-download-status', _fwNs);

  // ─── MAC filter (persistent list under firewall) ───────────────────
  // Not wired into any UI yet; see the Parental Control editor
  // scaffolding for how the rules table will consume this. Wire shape
  // lifted from StructFirewall's mac-filter sub-object — a live read
  // on hardware will confirm the exact nested structure. The ad-hoc
  // one-off `block` RPC above is a separate, time-bound mechanism.
  static const _fwNsIpv4 =
      'urn:zyxel:cpe:applications:zyxel-applications-ipv4-firewall';

  /// Read the persistent MAC-filter list. Returns the raw sub-object
  /// (enabled + rule[]) rather than a typed class because the exact
  /// nested shape is still a guess until we confirm it on a live
  /// router. Callers map it to typed rules once the shape is pinned.
  Future<Map<String, dynamic>> getMacFilter() async {
    final r = await getConfig('firewall', _fwNsIpv4);
    final mf = (r['mac-filter'] as Map?)?.cast<String, dynamic>();
    return mf ?? const {};
  }

  /// Replace the whole persistent MAC-filter list. Pass the full
  /// desired state — ietf-netconf edit-config has no array-index
  /// primitive, so a read-modify-write is the expected flow.
  ///
  /// `rules` entries should be shaped like
  /// `{'mac-address': '…', 'action': 'deny'|'allow', 'name': '…'}`.
  Future<void> setMacFilter({
    required bool enabled,
    required List<Map<String, dynamic>> rules,
  }) async {
    // `op: 'replace'` so the router treats `rules` as the full new
    // list — under the default merge, removing a rule has no effect
    // (the router keeps the entries we no longer send; see the DHCP
    // reserve fix for the same gotcha).
    await editConfig(
      'firewall',
      _fwNsIpv4,
      {
        'mac-filter': {
          'enabled': enabled,
          'rule': rules,
        }
      },
      op: 'replace',
    );
  }

  Future<Map<String, dynamic>?> _probeConfig(String root, String ns) async {
    // Returns the parsed config on success; throws on failure so the
    // UI can surface the actual error (missing module, ACL refusal,
    // unknown-element) instead of a bland "Not exposed".
    return await getConfig(root, ns);
  }

  /// DHCP reservations live under
  /// `lan.network[0].opmode.case_Router.static-dhcp.static-dhcp-table[]` —
  /// the subtree only shows up when there is at least one reservation.
  Future<List<DhcpReservation>> fetchDhcpReservations() async {
    final r = await getConfig('lan', 'urn:zyxel:cpe:system:zyxel-system-lan-profile');
    final networks = (r['network'] as List?) ?? const [];
    if (networks.isEmpty) return const [];
    final first = networks.first;
    if (first is! Map) return const [];
    final opmode = (first['opmode'] as Map?) ?? const {};
    final router = (opmode['case_Router'] as Map?) ?? const {};
    final staticDhcp = (router['static-dhcp'] as Map?) ?? const {};
    final table = (staticDhcp['static-dhcp-table'] as List?) ?? const [];
    return [
      for (final e in table)
        if (e is Map) DhcpReservation.fromJson(e.cast<String, dynamic>())
    ];
  }

  /// Set the WAN IPv4 DNS servers. An empty [servers] list means
  /// "use the provider's DNS".
  ///
  /// Same body as the stock app (`C4126qY.m8035t`, called from
  /// `DNSIPSetupFragment`): edit-config on `wan` carrying only the
  /// entry's `name` and its `ipv4-dns-server` block. Filled slots are
  /// `User-Defined` + address, empty ones `None`; automatic mode sets
  /// all three to `Obtain from ISP`.
  ///
  /// Sent as a merge on purpose. A `replace` with this partial entry
  /// could drop the rest of the WAN settings, and the app reaches the
  /// router over that very connection. All three slots are always
  /// sent, so a merge still clears a slot the user emptied.
  Future<void> setWanDns({
    required List<String> servers,
    String wanName = 'wan1',
  }) async {
    if (servers.length > 3) {
      throw ArgumentError('at most three DNS servers');
    }
    Map<String, dynamic> slot(int i) => servers.isEmpty
        ? {'dns-server': 'Obtain from ISP'}
        : (i < servers.length
            ? {'dns-server': 'User-Defined', 'dns-server-ip': servers[i]}
            : {'dns-server': 'None'});
    final reply = await editConfig(
      'wan',
      'urn:zyxel:cpe:system:zyxel-system-wan-profile',
      {
        'wan-settings': [
          {
            'name': wanName,
            'ipv4-dns-server': {
              'first-dns-server': slot(0),
              'second-dns-server': slot(1),
              'third-dns-server': slot(2),
            },
          }
        ]
      },
    );
    ZapiService._throwOnRpcError(reply);
  }

  static const String _dhcpNs =
      'urn:zyxel:cpe:applications:zyxel-applications-dhcp-server';

  /// Add, change or remove one DHCP reservation.
  ///
  /// Mirrors the stock app (`DetailEndDeviceInfoFragment` toggle handler
  /// -> `add-static-ip` RPC): it sends the WHOLE reservation list as
  /// `static-ip-list[] = {mac-addr, ipv4-addr, is-static-ip}`, seeded
  /// from the `lan` static-dhcp-table. A row with `is-static-ip: false`
  /// is how a reservation is removed. Changing the IP of a reserved
  /// device is the same call with the new address.
  ///
  /// History: writing the table with edit-config `replace` on `lan` is
  /// rejected by the router (error 4991, missing `network` key `name`),
  /// and a replace on that tree would be dangerous anyway.
  ///
  /// The result is read back, because this router has accepted writes
  /// it then ignored. Throws if the table does not show the change.
  Future<void> setDhcpReservation({
    required String mac,
    required String ipv4,
    bool enabled = true,
  }) async {
    final normMac = mac.toLowerCase();
    final current = await fetchDhcpReservations();
    final list = <Map<String, dynamic>>[
      for (final r in current)
        if (r.mac.toLowerCase() != normMac)
          {'mac-addr': r.mac, 'ipv4-addr': r.ip, 'is-static-ip': true},
      {'mac-addr': mac, 'ipv4-addr': ipv4, 'is-static-ip': enabled},
    ];
    await rpcWrite('add-static-ip', _dhcpNs, input: {'static-ip-list': list});

    // The table can lag the RPC by a moment, so look more than once.
    for (var attempt = 0; ; attempt++) {
      final after = await fetchDhcpReservations();
      final row = after.where((r) => r.mac.toLowerCase() == normMac);
      final applied =
          enabled ? row.any((r) => r.ip == ipv4) : row.isEmpty;
      if (applied) return;
      if (attempt == 2) {
        throw ZapiTransportError(enabled
            ? 'the router accepted the reservation but did not store it'
            : 'the router accepted the removal but kept the reservation');
      }
      await Future<void>.delayed(dhcpVerifyDelay);
    }
  }

  Future<PortForwardStatus> fetchPortForwards() async {
    final r = await getConfig(
        'top', 'urn:zyxel:cpe:applications:zyxel-applications-nat-general');
    return PortForwardStatus.fromJson(r);
  }

  /// Payload shape matches StructInputAddRule in the stock app -
  /// previous attempt was missing `enable` and used a bool for
  /// `support-service` where the router demands an array (an empty
  /// list means "no system-reserved service").
  Future<void> addPortForward({
    required String service,
    required String protocol, // "tcp" | "udp" | "tcpandudp"
    required int externalPort,
    required int internalPort,
    required String localIp,
    int? externalPortEnd,
    int? serviceIndex,
    bool enable = true,
  }) async {
    // Match the stock app's `m8019c` path (add via RPC): sets
    // enable / protocol / service / local-ip / external-port /
    // internal-port. Deliberately omits external-port-end — the
    // RPC path drops it. Earlier observations: when the router
    // receives external-port *with* external-port-end it quietly
    // discards both; without external-port-end it stores both ports.
    final input = <String, dynamic>{
      'enable': enable,
      'protocol': protocol,
      'service': service,
      'local-ip': localIp,
      'external-port': externalPort,
      'internal-port': internalPort,
    };
    await rpc('add-rule',
        'urn:zyxel:cpe:applications:zyxel-applications-nat-general',
        input: input);
  }

  /// Change an existing rule in place. The stock app's edit screen
  /// (C4126qY.m8022g) sends an edit-config merge on `top` carrying just
  /// the one rule, keyed by `service-index`, without `enable`.
  Future<void> updatePortForward({
    required int serviceIndex,
    required String service,
    required String protocol, // "tcp" | "udp" | "tcpandudp"
    required int externalPort,
    required int internalPort,
    required String localIp,
  }) async {
    await editConfig(
        'top', 'urn:zyxel:cpe:applications:zyxel-applications-nat-general', {
      'port-forward-rules': [
        {
          'service-index': serviceIndex,
          'service': service,
          'protocol': protocol,
          'local-ip': localIp,
          'external-port': externalPort,
          'internal-port': internalPort,
        }
      ],
    });
  }

  Future<void> removePortForward(int serviceIndex) async {
    // The stock app's StructInputRemoveRule writes the field as
    // `index`, not `service-index`. Sending the latter was silently
    // accepted but removed nothing. Range is 1..32.
    await rpc('remove-rule',
        'urn:zyxel:cpe:applications:zyxel-applications-nat-general',
        input: {'index': serviceIndex});
  }
}

class SystemState {
  SystemState({
    required this.model,
    required this.firmware,
    required this.serial,
    required this.uptimeSeconds,
    required this.datetime,
    required this.cpuPercent,
    required this.memPercent,
  });
  final String model;
  final String firmware;
  final String serial;
  final int uptimeSeconds;
  final String datetime;
  final int cpuPercent;
  final int memPercent;

  factory SystemState.fromJson(Map<String, dynamic> j) {
    final clock = (j['clock'] as Map?)?.cast<String, dynamic>() ?? const {};
    final plat = (j['platform'] as Map?)?.cast<String, dynamic>() ?? const {};
    final use = (j['usage'] as Map?)?.cast<String, dynamic>() ?? const {};
    return SystemState(
      model: plat['model-name']?.toString() ?? '?',
      firmware: plat['software-version']?.toString() ?? '?',
      serial: plat['serial-number']?.toString() ?? '?',
      uptimeSeconds: (clock['uptime'] as num?)?.toInt() ?? 0,
      datetime: clock['current-datetime']?.toString() ?? '',
      cpuPercent: (use['cpu'] as num?)?.toInt() ?? 0,
      memPercent: (use['memory'] as num?)?.toInt() ?? 0,
    );
  }

  String get uptimeHuman {
    final s = uptimeSeconds;
    final d = s ~/ 86400;
    final h = (s % 86400) ~/ 3600;
    final m = (s % 3600) ~/ 60;
    if (d > 0) return '${d}d ${h}h';
    if (h > 0) return '${h}h ${m}m';
    return '${m}m';
  }

  /// Round-trip shape: fromJson(toJson(x)) == x. Used by the disk cache.
  Map<String, dynamic> toJson() => {
        'platform': {
          'model-name': model,
          'software-version': firmware,
          'serial-number': serial,
        },
        'clock': {
          'uptime': uptimeSeconds,
          'current-datetime': datetime,
        },
        'usage': {
          'cpu': cpuPercent,
          'memory': memPercent,
        },
      };
}

/// One SSID broadcast interface (ath0, ath1, …) — the authoritative
/// unit of WiFi config. A phone sees a SSID; a BSS is how the router
/// serves it on one radio.
class WifiBss {
  WifiBss({
    required this.interfaceName,
    required this.ssid,
    required this.passphrase,
    required this.security,
    required this.baseRadio,
    required this.ssidMode,
    required this.enabled,
  });
  final String interfaceName; // ath0, ath1, …
  final String ssid;
  final String passphrase;
  final String security; // WPA2-Personal, …
  final String baseRadio; // wifi0 (2.4), wifi1 or wifi2 (5)
  final String ssidMode; // ap | station
  final bool enabled;

  bool get is5G => baseRadio != 'wifi0';
  bool get isStation => ssidMode == 'station';
  bool get isBackhaul => isStation || ssid.startsWith('WSQ');
  String get bandLabel => is5G ? '5 GHz' : '2.4 GHz';

  factory WifiBss.fromJson(Map<String, dynamic> j) {
    final psk = (j['if-ssid:psk-setting'] as Map?)?.cast<String, dynamic>();
    final pskOuter = (psk?['if-ssid:psk'] as Map?)?.cast<String, dynamic>();
    final pskCase =
        (pskOuter?['case_if-ssid:key-passphrase'] as Map?)?.cast<String, dynamic>();
    return WifiBss(
      interfaceName: j['name']?.toString() ?? '?',
      ssid: j['if-ssid:ssid']?.toString() ?? '',
      passphrase: pskCase?['if-ssid:key-passphrase']?.toString() ?? '',
      security: j['if-ssid:security']?.toString() ?? '',
      baseRadio: j['if-ssid:base-interface']?.toString() ?? '',
      ssidMode: j['if-ssid:ssid-mode']?.toString() ?? 'ap',
      // ietf-interfaces YANG emits `admin-status` as "up"/"down"
      // (StructInterfaceElement in the stock app). Some firmware also
      // adds a boolean `enabled` extension — honour either so we don't
      // misread every SSID as disabled on a build that only has one.
      enabled: j['admin-status']?.toString() == 'up' || j['enabled'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': interfaceName,
        'if-ssid:ssid': ssid,
        'if-ssid:security': security,
        'if-ssid:base-interface': baseRadio,
        'if-ssid:ssid-mode': ssidMode,
        'admin-status': enabled ? 'up' : 'down',
        'if-ssid:psk-setting': {
          'if-ssid:psk': {
            'case_if-ssid:key-passphrase': {
              'if-ssid:key-passphrase': passphrase,
            },
          },
        },
      };
}

/// A user-facing WiFi network — one SSID that may span multiple BSSes
/// (same SSID on 2.4 + two 5 GHz radios).
class WifiNetwork {
  WifiNetwork({
    required this.ssid,
    required this.passphrase,
    required this.security,
    required this.enabled,
    required this.bands,
    required this.isGuest,
    required this.isBackhaul,
  });
  final String ssid;
  final String passphrase;
  final String security;
  final bool enabled;
  final List<String> bands; // e.g. ["2.4 GHz", "5 GHz"]
  final bool isGuest;
  final bool isBackhaul;
}

/// Collapse the per-interface BSS list into user-facing networks.
List<WifiNetwork> groupWifiBssByNetwork(List<WifiBss> bss) {
  final byKey = <String, List<WifiBss>>{};
  for (final b in bss) {
    if (b.ssid.isEmpty) continue;
    byKey.putIfAbsent(b.ssid, () => []).add(b);
  }
  return [
    for (final e in byKey.entries)
      WifiNetwork(
        ssid: e.key,
        passphrase: e.value.first.passphrase,
        security: e.value.first.security,
        enabled: e.value.any((b) => b.enabled),
        bands: {
          for (final b in e.value) b.bandLabel,
        }.toList()..sort(),
        isGuest: e.key.toLowerCase().contains('guest'),
        isBackhaul: e.value.any((b) => b.isBackhaul),
      )
  ]..sort((a, b) {
      if (a.isBackhaul != b.isBackhaul) return a.isBackhaul ? 1 : -1;
      if (a.isGuest != b.isGuest) return a.isGuest ? 1 : -1;
      return a.ssid.compareTo(b.ssid);
    });
}

class MeshNode {
  MeshNode({required this.model, this.mac = '', this.backhaulRssi});
  final String model;
  final String mac;
  final int? backhaulRssi;
  factory MeshNode.fromJson(Map<String, dynamic> j) => MeshNode(
        model: j['extender']?.toString() ?? '?',
        mac: j['mac-address']?.toString() ?? j['mac']?.toString() ?? '',
        backhaulRssi: int.tryParse(j['rssi']?.toString() ?? ''),
      );

  Map<String, dynamic> toJson() => {
        'extender': model,
        'mac-address': mac,
        if (backhaulRssi != null) 'rssi': backhaulRssi.toString(),
      };
}

/// The support-extender RPC returns one row per puck in the mesh —
/// including the main router — so we filter the main router's own row
/// out before showing the list. When [mainRouterModel] is known (passed
/// in from `fetchSystemState().model`), we match on it precisely. When
/// it is not (anchor is empty or just "?"), we fall back to the
/// legacy heuristic: dedupe by model name, then drop any WSQ5x entry
/// if at least one non-router row remains. The MAC would be a safer
/// anchor than the model, but the router returns an AL-MAC here that
/// does not match the main router's own `represent-mac`.
List<MeshNode> dedupeExtenderList(
  List<MeshNode> all, {
  String? mainRouterModel,
}) {
  if (all.isEmpty) return const [];
  final anchor = mainRouterModel?.trim() ?? '';
  if (anchor.isNotEmpty && anchor != '?') {
    final filtered = [for (final n in all) if (n.model != anchor) n];
    // Still dedupe repeated extender models (rare, but a two-WSQ20 mesh
    // would otherwise show one puck as two).
    final seen = <String>{};
    return [
      for (final n in filtered)
        if (seen.add(n.model)) n
    ];
  }
  final seen = <String>{};
  final deduped = [
    for (final n in all)
      if (seen.add(n.model)) n
  ];
  if (deduped.length >= 2 && deduped.any((n) => n.model.startsWith('WSQ5'))) {
    deduped.removeWhere((n) => n.model.startsWith('WSQ5'));
  }
  return deduped;
}

class DhcpReservation {
  DhcpReservation({required this.mac, required this.ip});
  final String mac;
  final String ip;
  factory DhcpReservation.fromJson(Map<String, dynamic> j) => DhcpReservation(
        mac: j['mac']?.toString() ?? j['mac-addr']?.toString() ?? '',
        ip: j['ip']?.toString() ?? j['ipv4-addr']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {'mac': mac, 'ip': ip};
}

class PortForwardStatus {
  PortForwardStatus({required this.enabled, required this.rules});
  final bool enabled;
  final List<PortForwardRule> rules;

  Map<String, dynamic> toJson() => {
        'port-forward-enable': enabled,
        'port-forward-rules': [for (final r in rules) r.toJson()],
      };

  factory PortForwardStatus.fromJson(Map<String, dynamic> j) {
    final list = (j['port-forward-rules'] as List?) ?? const [];
    return PortForwardStatus(
      enabled: j['port-forward-enable'] == true,
      rules: [
        for (final e in list)
          if (e is Map) PortForwardRule.fromJson(e.cast<String, dynamic>())
      ]..sort((a, b) => a.index.compareTo(b.index)),
    );
  }
}

class PortForwardRule {
  PortForwardRule({
    required this.index,
    required this.service,
    required this.protocol,
    required this.externalPort,
    required this.internalPort,
    required this.localIp,
    required this.enabled,
  });
  final int index;
  final String service;
  final String protocol;
  final int externalPort;
  final int internalPort;
  final String localIp;
  final bool enabled;

  factory PortForwardRule.fromJson(Map<String, dynamic> j) => PortForwardRule(
        index: (j['service-index'] as num?)?.toInt() ?? 0,
        service: j['service']?.toString() ?? '',
        protocol: j['protocol']?.toString() ?? '',
        externalPort: (j['external-port'] as num?)?.toInt() ?? 0,
        internalPort: (j['internal-port'] as num?)?.toInt() ?? 0,
        localIp: j['local-ip']?.toString() ?? '',
        enabled: j['enable'] == true,
      );

  Map<String, dynamic> toJson() => {
        'service-index': index,
        'service': service,
        'protocol': protocol,
        'external-port': externalPort,
        'internal-port': internalPort,
        'local-ip': localIp,
        'enable': enabled,
      };
}

class ConnectedDevice {
  ConnectedDevice({
    required this.online,
    required this.name,
    required this.hostName,
    required this.mac,
    required this.ipv4,
    required this.deviceType,
    required this.connectionType,
    required this.radioBand,
    required this.rssi,
    required this.guest,
    required this.alMac,
    required this.hostType,
    required this.manufacturer,
    required this.osType,
    this.meshRole = '',
    this.meshModel = '',
    this.representMac = '',
  });

  /// True for an entry that is one of the mesh units themselves. The
  /// WSQ50 lists its extender among the clients as an `l2-device`.
  bool get isMeshUnit => meshRole.isNotEmpty || deviceType == 'l2-device';
  final bool online;
  final String name;
  final String hostName;
  final String mac;
  final String ipv4;
  final String deviceType;
  final String connectionType;
  final String radioBand;
  final int? rssi;
  final bool guest;

  /// MAC of the mesh node this client is attached to (router or
  /// an extender). Lets the mesh view cluster clients around their
  /// uplink. Empty on Ethernet clients.
  final String alMac;
  final String hostType;      // "phone", "computer", "iot-device", ...
  final String manufacturer;  // "Apple", "Samsung", ... (router-detected)
  final String osType;        // "ios", "android", "windows", ...

  /// When this entry is itself a mesh node (router or extender), the
  /// nested `device` object carries role + model + represent-mac.
  /// Clients' al-mac points at the mesh unit's represent-mac (not its
  /// id/mac), so the mesh view uses this to group clients around their
  /// uplink puck. All three are empty for ordinary clients.
  final String meshRole;      // "ROUTER", "EXTENDER", or empty
  final String meshModel;     // "WSQ50" / "WSQ20" / "", for unit entries
  final String representMac;  // AL-MAC of the mesh unit, matches clients' al-mac

  /// The same device, attached to the mesh unit with this MAC.
  ConnectedDevice onUnit(String unitMac) =>
      ConnectedDevice.fromJson(toJson()..['al-mac'] = unitMac);

  bool get ethernet => connectionType == 'ethernet';
  bool get is5G => radioBand.toLowerCase().contains('5g');
  String get displayName {
    final n = name.trim();
    if (n.isNotEmpty && n != '*') return n;
    final h = hostName.trim();
    if (h.isNotEmpty) return h;
    return mac;
  }

  String get radio {
    if (ethernet) return 'Ethernet';
    final r = radioBand;
    if (r.isEmpty && rssi == null) return '';
    return rssi == null ? r : '$r · $rssi%';
  }

  factory ConnectedDevice.fromJson(Map<String, dynamic> j) {
    final wifi =
        (j['wifi-status'] as Map?)?.cast<String, dynamic>() ?? const {};
    // The nested `device` object only appears on entries that ARE
    // mesh units (router / extender). Clients have no `device` field.
    final unit = (j['device'] as Map?)?.cast<String, dynamic>() ?? const {};
    return ConnectedDevice(
      online: j['alive-status'] == true,
      name: (j['device-name'] as String?) ?? '',
      hostName: (j['host-name'] as String?) ?? '',
      mac: (j['id'] as String?) ?? '',
      ipv4: (j['ipv4-address'] as String?) ?? '',
      deviceType: (j['device-type'] as String?) ?? '',
      connectionType: (j['connection-type'] as String?) ?? '',
      radioBand: (wifi['radio'] as String?) ?? '',
      rssi: (wifi['rssi'] as num?)?.toInt(),
      guest: j['guest'] == true,
      alMac: j['al-mac']?.toString() ?? '',
      hostType: j['host-type']?.toString() ?? '',
      manufacturer: j['manufacturer']?.toString() ?? '',
      osType: j['os-type']?.toString() ?? '',
      meshRole: unit['role']?.toString() ?? '',
      meshModel: unit['model-name']?.toString() ?? '',
      representMac: unit['represent-mac']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'alive-status': online,
        'device-name': name,
        'host-name': hostName,
        'id': mac,
        'ipv4-address': ipv4,
        'device-type': deviceType,
        'connection-type': connectionType,
        'wifi-status': {
          'radio': radioBand,
          if (rssi != null) 'rssi': rssi,
        },
        'guest': guest,
        'al-mac': alMac,
        'host-type': hostType,
        'manufacturer': manufacturer,
        'os-type': osType,
        if (meshRole.isNotEmpty || meshModel.isNotEmpty || representMac.isNotEmpty)
          'device': {
            'role': meshRole,
            'model-name': meshModel,
            'represent-mac': representMac,
          },
      };
}

/// One firmware build Zyxel's update server offers. [model] is empty
/// when the router answered with the single-model `on-line-check`.
class FirmwareOffer {
  const FirmwareOffer(
      {required this.model, required this.version, this.releaseDate = ''});
  final String model;
  final String version;
  final String releaseDate;

  static FirmwareOffer fromJson(Map<dynamic, dynamic> j) => FirmwareOffer(
        model: (j['model-name'] ?? '').toString().trim(),
        version: (j['version'] ?? '').toString().trim(),
        releaseDate: (j['release-date'] ?? '').toString().trim(),
      );
}

/// Station MACs (lower-case) from an `interfaces-state` reply: every
/// `if-ssid:client-list` entry of the main unit's SSID interfaces.
Set<String> mainUnitStations(Map<String, dynamic> ifState) {
  final out = <String>{};
  for (final i in (ifState['interface'] as List?) ?? const []) {
    if (i is! Map) continue;
    for (final c in (i['if-ssid:client-list'] as List?) ?? const []) {
      if (c is! Map) continue;
      final mac = c['if-ssid:macaddress']?.toString().toLowerCase() ?? '';
      if (mac.isNotEmpty) out.add(mac);
    }
  }
  return out;
}

/// Marks the online WiFi clients the main unit does not list as its own
/// stations as attached to the extender [extenderMac]. Only sound with
/// one extender; with more, nothing says which one a client is on.
List<ConnectedDevice> assignToExtender(List<ConnectedDevice> devices,
    Set<String> mainStations, String extenderMac) {
  // An empty list more likely means the router did not report it than
  // that every client is on the extender.
  if (mainStations.isEmpty || extenderMac.isEmpty) return devices;
  return [
    for (final d in devices)
      d.online &&
              !d.ethernet &&
              !d.isMeshUnit &&
              d.alMac.isEmpty &&
              !mainStations.contains(d.mac.toLowerCase())
          ? d.onUnit(extenderMac)
          : d
  ];
}

/// "WSQ20 (extender)" or "Main unit" for an online WiFi device, once
/// [assignToExtender] has marked the list; null when it is not known
/// (wired, offline, a mesh unit itself, or an unmarked list).
String? meshUnitLabel(List<ConnectedDevice> all, ConnectedDevice d) {
  if (!d.online || d.ethernet || d.isMeshUnit) return null;
  if (!all.any((e) => e.alMac.isNotEmpty)) return null;
  if (d.alMac.isEmpty) return 'Main unit';
  for (final u in all) {
    if (u.isMeshUnit && u.mac.toLowerCase() == d.alMac.toLowerCase()) {
      final name = u.hostName.isNotEmpty ? u.hostName : u.displayName;
      return '$name (extender)';
    }
  }
  return null;
}

class _SharedRead {
  _SharedRead(this.result);
  final Future<Map<String, dynamic>> result;
  DateTime? doneAt; // null while the request is still out
}
