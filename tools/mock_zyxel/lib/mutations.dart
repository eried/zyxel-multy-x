/// Pure mutation helpers the mock applies to cached subtrees.
///
/// These used to live as private methods on `_MockSession`, which pinned
/// every regression check to the full XMPP dance through smoke_test.dart.
/// Lifting them to top-level lets a plain Dart unit test exercise the
/// mutation logic in microseconds and gives a sharper failure message
/// when the mutation is wrong.
///
/// Each function takes the current subtree and returns a new one (never
/// mutates the input). The mock calls these and hands the returned map
/// back to its _MutableState.
library;

/// Apply a NAT port-forward `add-rule` or `remove-rule` RPC to the
/// cached `top` subtree.
///
///   kind: 'add-rule' or 'remove-rule'
///   top : current cached subtree (may be null; treated as empty)
///
/// Returns the new top subtree. Adds always place the new rule at a
/// service-index one past the current maximum, so a delete in the
/// middle of the list followed by an add doesn't reuse the deleted
/// index (an earlier bug that broke the HTC's port-forward flow).
Map<String, dynamic> applyNatRuleMutation(
  Map<String, dynamic> rpc,
  String kind,
  Map<String, dynamic>? top,
) {
  final input = ((rpc['params'] as Map?)?[kind] as Map?)?['input'];
  final out = Map<String, dynamic>.from(top ?? const {});
  if (input is! Map) return out;

  final rules = <Map<String, dynamic>>[
    for (final r in (out['port-forward-rules'] as List? ?? const []))
      if (r is Map) Map<String, dynamic>.from(r),
  ];

  if (kind == 'add-rule') {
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

  out['port-forward-rules'] = rules;
  out.putIfAbsent('port-forward-enable', () => true);
  return out;
}

/// Apply an easy123 `set-wifi` RPC to the cached `interfaces` subtree.
///
///   interfaces: current cached subtree (may be null; returns null then)
///
/// Returns the new interfaces subtree, or null if the input lacked the
/// expected shape or there was nothing to mutate against. Matching rule
/// is the same the real router uses: `network: "guest"` targets BSSes
/// whose SSID contains "guest" (case-insensitive); anything else is
/// Main. Within the matched set, `ssid-5g` overrides `ssid` on 5G
/// radios (the base-interface name contains "1"); `ssid` applies to
/// 2.4G and falls back to 5G when `ssid-5g` is absent.
Map<String, dynamic>? applySetWifi(
  Map<String, dynamic> rpc,
  Map<String, dynamic>? interfaces,
) {
  final input = ((rpc['params'] as Map?)?['set-wifi'] as Map?)?['input'];
  if (input is! Map) return null;
  if (interfaces == null) return null;

  final network = input['network']?.toString() ?? '';
  final newSsid = input['ssid']?.toString();
  final newSsid5g = input['ssid-5g']?.toString();
  final enabled = input['enabled'];
  final newPsk = (((input['psk'] as Map?)?['case_key-passphrase']
          as Map?)?['key-passphrase'])
      ?.toString();

  final out = Map<String, dynamic>.from(interfaces);
  final list = (out['interface'] as List? ?? const [])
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

    final isFiveGhz =
        (bss['if-ssid:base-interface']?.toString() ?? '').contains('1');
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

  out['interface'] = list;
  return out;
}


/// `add-static-ip` RPC: the client sends the whole reservation list as
/// `static-ip-list[] = {mac-addr, ipv4-addr, is-static-ip}`. Rows with
/// `is-static-ip: false` are removals. Returns a new `lan` subtree whose
/// static-dhcp-table holds the surviving rows as `{mac, ip}`; the input
/// is not mutated. A malformed request returns [lan] unchanged.
Map<String, dynamic> applyAddStaticIp(
    Map<String, dynamic> rpc, Map<String, dynamic>? lan) {
  final base = lan ?? const <String, dynamic>{};
  final params = rpc['params'];
  final call = params is Map ? params['add-static-ip'] : null;
  final input = call is Map ? call['input'] : null;
  final list = input is Map ? input['static-ip-list'] : null;
  if (list is! List) return base;
  final table = <Map<String, dynamic>>[
    for (final e in list)
      if (e is Map && e['is-static-ip'] == true)
        {'mac': '${e['mac-addr']}'.toLowerCase(), 'ip': '${e['ipv4-addr']}'},
  ];
  Map<String, dynamic> copy(Object? m) =>
      m is Map ? Map<String, dynamic>.from(m) : <String, dynamic>{};
  final out = copy(base);
  final networks = [
    for (final n in (out['network'] as List? ?? const [])) copy(n)
  ];
  if (networks.isEmpty) networks.add(<String, dynamic>{'name': 'lan'});
  final net = networks.first;
  final opmode = copy(net['opmode']);
  final router = copy(opmode['case_Router']);
  final sd = copy(router['static-dhcp']);
  sd['static-dhcp-table'] = table;
  router['static-dhcp'] = sd;
  opmode['case_Router'] = router;
  net['opmode'] = opmode;
  out['network'] = networks;
  return out;
}
