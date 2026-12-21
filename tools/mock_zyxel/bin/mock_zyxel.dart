import 'dart:convert';
import 'dart:io';

/// Mock XMPP server that pretends to be xmpp.zyxel.com + a paired WSQ50
/// for OpenMulty tests.
///
/// The real cloud path is:
///   Flutter → Kotlin bridge → TLS1.2+AES256-SHA → xmpp.zyxel.com:443
///   → SASL PLAIN → stream bind → <message> with data_model JSON
///   → router processes → <message> reply with data_model JSON
///
/// This mock replicates every step **except** the legacy TLS cipher
/// (which exists only because Zyxel's broker never got updated). The
/// bridge is taught to skip STARTTLS when it sees the `mockHost` arg,
/// so the stream goes plain-text over a loopback port the OS chooses.
/// Everything above that — SASL, bind, session, message framing — is
/// the exact wire that Zyxel speaks, so a Flutter write that lands here
/// is the same write that would land on the real router.
///
/// Zapi payloads are routed by (operation, root) to a fixture under
/// fixtures/. A fixture is JSON; its filename names the trigger, e.g.
/// `get-config.lan.json`. Writes default to `{"data_model":{"status":
/// "SUCCESS"}}` unless a fixture overrides. Add a fixture to teach it a
/// new case — no code change needed.
///
///   dart run tools/mock_zyxel/bin/mock_zyxel.dart --port 5222
Future<void> main(List<String> args) async {
  final port = _intArg(args, '--port', 5222);
  // Default to `<script>/../fixtures` so `dart run` works from any CWD.
  // Previously the default was CWD-relative and silently resolved to
  // nothing when launched from `tools/mock_zyxel/`.
  final scriptDir =
      File.fromUri(Platform.script).parent.parent.path.replaceAll('\\', '/');
  final fixturesDir =
      _strArg(args, '--fixtures', '$scriptDir/fixtures');
  // Bind to any IPv4 so an Android device on the same LAN can reach it.
  // Loopback-only was fine for the dart test but blocks the HTC.
  final server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
  stderr.writeln('mock_zyxel listening on ${server.address.address}:$port');
  stderr.writeln('fixtures from: $fixturesDir');
  // Shared mutable state across sessions so a write in one session is
  // visible to a read in the next. Resets on restart.
  final state = _MutableState(fixturesDir);
  await for (final client in server) {
    _MockSession(client, fixturesDir, state).run();
  }
}

int _intArg(List<String> args, String flag, int fallback) {
  final i = args.indexOf(flag);
  if (i < 0 || i + 1 >= args.length) return fallback;
  return int.tryParse(args[i + 1]) ?? fallback;
}

String _strArg(List<String> args, String flag, String fallback) {
  final i = args.indexOf(flag);
  if (i < 0 || i + 1 >= args.length) return fallback;
  return args[i + 1];
}

class _MockSession {
  _MockSession(this.socket, this.fixturesDir, this.state);
  final Socket socket;
  final String fixturesDir;
  final _MutableState state;
  final _buf = StringBuffer();
  bool _bound = false;
  String _jid = 'anon@mock.zyxel.local/x';

  Future<void> run() async {
    stderr.writeln('session ${socket.remoteAddress.address}:${socket.remotePort} open');
    socket.listen(
      (bytes) => _onData(utf8.decode(bytes, allowMalformed: true)),
      onDone: () =>
          stderr.writeln('session ${socket.remotePort} closed'),
      onError: (e) =>
          stderr.writeln('session ${socket.remotePort} error: $e'),
      cancelOnError: true,
    );
  }

  void _write(String s) {
    socket.add(utf8.encode(s));
  }

  void _onData(String chunk) {
    _buf.write(chunk);
    // Chomp stanzas as they complete. The bridge sends one at a time, so
    // we don't need a real XML parser — a regex over the buffer catches
    // each top-level tag in order.
    while (true) {
      final s = _buf.toString();
      final stanza = _nextStanza(s);
      if (stanza == null) break;
      _buf
        ..clear()
        ..write(s.substring(stanza.end));
      _handle(stanza.text);
    }
  }

  void _handle(String stanza) {
    // Opening stream header — reply with server features and move on.
    if (stanza.startsWith('<?xml') ||
        stanza.startsWith('<stream:stream')) {
      _write(
        "<?xml version='1.0'?>"
        "<stream:stream from='mock.zyxel.local' id='mocksid' "
        "xmlns='jabber:client' xmlns:stream='http://etherx.jabber.org/streams' "
        "version='1.0'>"
        "<stream:features>"
        "<mechanisms xmlns='urn:ietf:params:xml:ns:xmpp-sasl'>"
        "<mechanism>PLAIN</mechanism></mechanisms>"
        "${_bound ? '' : "<bind xmlns='urn:ietf:params:xml:ns:xmpp-bind'/>"}"
        "</stream:features>",
      );
      return;
    }
    if (stanza.startsWith('<auth')) {
      _write("<success xmlns='urn:ietf:params:xml:ns:xmpp-sasl'/>");
      return;
    }
    if (stanza.startsWith('<iq') && stanza.contains('xmpp-bind')) {
      final resource = _tagValue(stanza, 'resource') ?? 'mock';
      _jid = 'mocker@mock.zyxel.local/$resource';
      _bound = true;
      _write(
        "<iq id='${_attr(stanza, 'id') ?? 'b1'}' type='result'>"
        "<bind xmlns='urn:ietf:params:xml:ns:xmpp-bind'>"
        "<jid>$_jid</jid></bind></iq>",
      );
      return;
    }
    if (stanza.startsWith('<iq') && stanza.contains('xmpp-session')) {
      _write(
        "<iq id='${_attr(stanza, 'id') ?? 's1'}' type='result'/>",
      );
      return;
    }
    if (stanza.startsWith('<presence')) {
      _write("<presence from='$_jid' to='$_jid'/>");
      return;
    }
    if (stanza.startsWith('<message')) {
      _handleMessage(stanza);
      return;
    }
    if (stanza.startsWith('</stream:stream>')) {
      socket.destroy();
      return;
    }
  }

  void _handleMessage(String stanza) {
    final thread = _tagValue(stanza, 'thread') ?? 't-mock';
    final to = _attr(stanza, 'to') ?? 'router@mock.zyxel.local/device';
    final from = to;
    final dataModelRaw = _cdataField(stanza, 'data_model');
    if (dataModelRaw == null) {
      stderr.writeln('message with no data_model field, ignoring');
      return;
    }
    Map<String, dynamic> body;
    try {
      body = jsonDecode(dataModelRaw) as Map<String, dynamic>;
    } catch (e) {
      stderr.writeln('bad data_model json: $e');
      body = const {};
    }
    final reply = _route(body);
    final encoded = const JsonEncoder().convert(reply);
    // Real Zyxel replies put the JSON in <value>…</value> with the
    // standard XML entities escaped — no CDATA. The Kotlin bridge
    // runs htmlUnescape on the captured group, so mirror that so a
    // mock reply round-trips the same way.
    _write(
      "<message from='${_xmlEscape(from)}' to='${_xmlEscape(_jid)}' type='normal'>"
      "<thread>${_xmlEscape(thread)}</thread>"
      "<x xmlns='jabber:x:data' type='result'>"
      "<title>app_recv_data_model</title>"
      "<field type='text-single' var='data_model'>"
      "<value>${_xmlEscape(encoded)}</value></field>"
      "<field type='hidden' var='total'><value>1</value></field>"
      "<field type='hidden' var='number'><value>1</value></field>"
      "</x></message>",
    );
  }

  /// Decide what the fake router sends back. Writes default to a success
  /// envelope; reads look up `fixtures/<op>.<root>.json` and surface its
  /// contents under `data[0][<root>]`. The lookup key is (operation,
  /// root), matching the real router's addressing — so a captured
  /// fixture is a drop-in replay. Every reply is wrapped in an
  /// `rpc-reply` envelope because that is what ZapiService._unwrapGet
  /// expects.
  Map<String, dynamic> _route(Map<String, dynamic> body) {
    final rpc = (body['rpc'] as Map?)?.cast<String, dynamic>();
    if (rpc == null) {
      return _ok(const {});
    }
    final op = (rpc['operation'] ?? '').toString();
    final root = _firstRoot(rpc);

    // edit-config: remember the new subtree keyed by root so subsequent
    // get-config returns it (DHCP delete actually shrinks the list on
    // reload, port-forward add actually shows up on reload, etc).
    if (op == 'edit-config') {
      final newSubtree = _editSubtree(rpc, root);
      if (newSubtree != null) {
        state.put(root, newSubtree);
      }
      return _ok({root: const {}});
    }

    // rpc add-rule / remove-rule on NAT general: apply the change to the
    // cached `top` subtree so a port-forward add shows up on next reload
    // and a delete actually disappears. Keeps the mock behaving like a
    // dev-grade router, not a replay.
    if (op == 'rpc' && (root == 'add-rule' || root == 'remove-rule')) {
      _applyNatRuleMutation(rpc, root);
      return _ok({root: {'status': 'SUCCESS'}});
    }

    // rpc set-wifi on easy123: propagate SSID / passphrase / enabled to
    // the matching BSS entries in the cached `interfaces` subtree so a
    // WiFi edit sticks across reload. Network groups:
    //   Main  → every BSS whose current SSID does NOT contain "guest"
    //   Guest → every BSS whose current SSID DOES contain "guest"
    // The real router carries an explicit group field per BSS; we lean
    // on the SSID-name convention which matches every seed fixture.
    if (op == 'rpc' && root == 'set-wifi') {
      _applySetWifi(rpc);
      return _ok({root: {'status': 'SUCCESS'}});
    }

    // get-config: prefer mutated state, fall back to the fixture file.
    final cached = state.get(root);
    if (cached != null) {
      return _ok({root: cached});
    }

    final fixture = File('$fixturesDir/$op.$root.json');
    Map<String, dynamic>? fixtureBody;
    if (fixture.existsSync()) {
      try {
        fixtureBody = jsonDecode(fixture.readAsStringSync())
            as Map<String, dynamic>;
      } catch (e) {
        stderr.writeln('bad fixture ${fixture.path}: $e');
      }
    } else {
      stderr.writeln('no fixture for $op.$root — synthesising empty');
    }
    // Fixture file may carry just the subtree (the preferred shape: no
    // envelope cruft) or the full response. Peel the envelope off if
    // present, then re-wrap uniformly so callers see one shape.
    if (fixtureBody != null && fixtureBody.containsKey('data')) {
      fixtureBody = (fixtureBody['data'] as Map?)?.cast<String, dynamic>() ??
          fixtureBody;
    }
    // Seed the cache so the first get-config result stays stable across
    // reloads until the next edit-config.
    if (fixtureBody != null) state.put(root, fixtureBody);
    return _ok({root: fixtureBody ?? const {}});
  }

  /// Pull the payload the client wrote out of an edit-config stanza:
  ///   params.config[0].<root>  →  the subtree the router would apply.
  Map<String, dynamic>? _editSubtree(Map<String, dynamic> rpc, String root) {
    final params = (rpc['params'] as Map?)?.cast<String, dynamic>();
    final config = params?['config'];
    if (config is! List || config.isEmpty) return null;
    final first = config.first;
    if (first is! Map) return null;
    final body = first[root];
    if (body is Map) return body.cast<String, dynamic>();
    return null;
  }

  /// Translate an add-rule / remove-rule RPC into a mutation of the
  /// cached `top` subtree so port-forward CRUD is reflected on reload.
  /// Seeds `top` from fixture if empty so the first write has a list
  /// to extend.
  void _applyNatRuleMutation(Map<String, dynamic> rpc, String kind) {
    final input = ((rpc['params'] as Map?)?[kind] as Map?)?['input'];
    if (input is! Map) return;
    final cached = state.get('top') ?? _loadFixture('get-config', 'top');
    final top = Map<String, dynamic>.from(cached ?? {});
    final rules = <Map<String, dynamic>>[
      for (final r in (top['port-forward-rules'] as List? ?? const []))
        if (r is Map) Map<String, dynamic>.from(r)
    ];
    if (kind == 'add-rule') {
      // Take the real max so an add after a mid-list delete does not
      // reuse an existing index. Earlier `(m, r) => r['service-index']
      // ?? m` returned the last rule's index rather than the max.
      final maxIdx = rules.fold<int>(0, (m, r) {
        final idx = (r['service-index'] as num?)?.toInt() ?? 0;
        return idx > m ? idx : m;
      });
      rules.add({
        'service-index': maxIdx + 1,
        'service': input['service'] ?? '',
        'protocol': input['protocol'] ?? 'TCP',
        'external-port': input['external-port'] ?? 0,
        'internal-port': input['internal-port'] ?? 0,
        'local-ip': input['local-ip'] ?? '',
        'enable': input['enable'] == true,
      });
    } else {
      final idx = (input['index'] as num?)?.toInt();
      rules.removeWhere((r) => (r['service-index'] as num?)?.toInt() == idx);
    }
    top['port-forward-rules'] = rules;
    top.putIfAbsent('port-forward-enable', () => true);
    state.put('top', top);
  }

  /// Translate a set-wifi RPC into a mutation of the cached `interfaces`
  /// subtree so a WiFi SSID / password / enabled change sticks across
  /// reload. See `_route` for the Main vs Guest grouping heuristic.
  void _applySetWifi(Map<String, dynamic> rpc) {
    final input = ((rpc['params'] as Map?)?['set-wifi'] as Map?)?['input'];
    if (input is! Map) return;
    final network = input['network']?.toString() ?? '';
    final newSsid = input['ssid']?.toString();
    final newSsid5g = input['ssid-5g']?.toString();
    final enabled = input['enabled'];
    final newPsk = (((input['psk'] as Map?)?['case_key-passphrase'] as Map?)
        ?['key-passphrase'])?.toString();

    final cached = state.get('interfaces') ??
        _loadFixture('get-config', 'interfaces');
    if (cached == null) return;
    final interfaces = Map<String, dynamic>.from(cached);
    final list = (interfaces['interface'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    bool isGuest(Map<String, dynamic> bss) =>
        (bss['if-ssid:ssid']?.toString() ?? '')
            .toLowerCase()
            .contains('guest');
    final wantGuest = network.toLowerCase() == 'guest';

    for (final bss in list) {
      if (isGuest(bss) != wantGuest) continue;

      // SSID: real router's easy123 propagates `ssid` to 2.4G BSS and
      // `ssid-5g` to 5G. Fall back to `ssid` for both when only one
      // was sent, which is what the stock app does for a rename.
      final isFiveGhz = (bss['if-ssid:base-interface']?.toString() ?? '')
          .contains('1');
      final target = isFiveGhz ? (newSsid5g ?? newSsid) : newSsid;
      if (target != null) bss['if-ssid:ssid'] = target;

      if (newPsk != null) {
        bss['if-ssid:psk-setting'] = {
          'if-ssid:psk': {
            'case_if-ssid:key-passphrase': {
              'if-ssid:key-passphrase': newPsk,
            },
          },
        };
      }

      if (enabled is bool) {
        bss['admin-status'] = enabled ? 'up' : 'down';
      }
    }

    interfaces['interface'] = list;
    state.put('interfaces', interfaces);
  }

  Map<String, dynamic>? _loadFixture(String op, String root) {
    final f = File('$fixturesDir/$op.$root.json');
    if (!f.existsSync()) return null;
    try {
      var body = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      if (body.containsKey('data')) {
        body = (body['data'] as Map).cast<String, dynamic>();
      }
      return body;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _ok(Map<String, dynamic> inner) => {
        'rpc-reply': {
          'status': 'SUCCESS',
          'data': [inner],
        }
      };

  String _firstRoot(Map<String, dynamic> rpc) {
    final params = (rpc['params'] as Map?)?.cast<String, dynamic>();
    if (params == null) return 'unknown';
    // get-config path: params.filter[0].root
    final filter = params['filter'];
    if (filter is List && filter.isNotEmpty) {
      final first = filter.first;
      if (first is Map) {
        final r = first['root']?.toString();
        if (r != null) return r;
      }
    }
    // edit-config path: params.config[0].root
    final config = params['config'];
    if (config is List && config.isNotEmpty) {
      final first = config.first;
      if (first is Map) {
        final r = first['root']?.toString();
        if (r != null) return r;
        for (final k in first.keys) {
          if (k != 'root' && k != 'xmlns') return k.toString();
        }
      }
    }
    // rpc path: params.root
    final r = params['root']?.toString();
    if (r != null) return r;
    return 'unknown';
  }

  _Stanza? _nextStanza(String s) {
    if (s.isEmpty) return null;
    if (s.startsWith('<?xml')) {
      final end = s.indexOf('?>');
      if (end < 0) return null;
      return _Stanza(s.substring(0, end + 2), end + 2);
    }
    if (s.startsWith('<stream:stream')) {
      final end = s.indexOf('>');
      if (end < 0) return null;
      return _Stanza(s.substring(0, end + 1), end + 1);
    }
    final lt = s.indexOf('<');
    if (lt < 0) return null;
    final tagEnd = s.indexOf(RegExp('[ />]'), lt + 1);
    if (tagEnd < 0) return null;
    final tag = s.substring(lt + 1, tagEnd);
    // Self-closing: find the next />
    final closeSelf = s.indexOf('/>', lt);
    final openEnd = s.indexOf('>', lt);
    if (openEnd < 0) return null;
    if (closeSelf >= 0 && closeSelf < openEnd + 1) {
      return _Stanza(s.substring(0, closeSelf + 2), closeSelf + 2);
    }
    final closeTag = '</$tag>';
    final closeAt = s.indexOf(closeTag, openEnd);
    if (closeAt < 0) return null;
    return _Stanza(
        s.substring(0, closeAt + closeTag.length), closeAt + closeTag.length);
  }

  String? _tagValue(String s, String tag) {
    final o = s.indexOf('<$tag>');
    if (o < 0) return null;
    final c = s.indexOf('</$tag>', o);
    if (c < 0) return null;
    return s.substring(o + tag.length + 2, c);
  }

  String? _attr(String s, String name) {
    final re = RegExp("$name=['\"]([^'\"]*)['\"]");
    return re.firstMatch(s)?.group(1);
  }

  String? _cdataField(String s, String name) {
    final re = RegExp(
        "var=['\"]$name['\"][^>]*>\\s*<value>\\s*<!\\[CDATA\\[(.*?)\\]\\]>",
        dotAll: true);
    return re.firstMatch(s)?.group(1);
  }

  String _xmlEscape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll("'", '&apos;')
      .replaceAll('"', '&quot;');
}

class _Stanza {
  _Stanza(this.text, this.end);
  final String text;
  final int end;
}

/// In-memory keyed state so writes in one session are visible to reads
/// in the next. Lives for the lifetime of the mock process; no disk.
class _MutableState {
  _MutableState(this.fixturesDir);
  final String fixturesDir;
  final _byRoot = <String, Map<String, dynamic>>{};

  Map<String, dynamic>? get(String root) => _byRoot[root];

  void put(String root, Map<String, dynamic> value) {
    _byRoot[root] = value;
  }
}
