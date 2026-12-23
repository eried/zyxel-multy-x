// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'dns_presets.dart';
import 'error_view.dart';
import 'zapi_service.dart';

/// Gap between reads while waiting for the router to apply a change.
Duration wanSettleDelay = const Duration(seconds: 6);

/// Parsed view of the first entry in the router's `wan.wan-settings[]`.
class WanInfo {
  WanInfo({
    required this.name,
    required this.encapsulation,
    required this.ipMode,
    required this.ipStack,
    required this.mtu,
    required this.staticIp,
    required this.dns,
    required this.dnsFromIsp,
  });

  final String name; // "wan1"
  final String encapsulation; // IPoE | PPPoE | PPTP
  final String ipMode; // DHCP Client | Static IP
  final String ipStack; // IPv4 Only | Dual Stack | IPv6 Only
  final int? mtu;
  final Map<String, String> staticIp; // ip / subnet / gateway when static
  final List<String> dns; // user-defined servers, in order
  final bool dnsFromIsp;

  /// One-line summary for the settings list.
  String get summary {
    final how = encapsulation == 'PPPoE'
        ? 'PPPoE'
        : (ipMode == 'Static IP' ? 'Static IP' : 'Automatic (DHCP)');
    final d = dnsFromIsp
        ? 'DNS from provider'
        : (dns.isEmpty
            ? 'no DNS set'
            : 'DNS ${dnsPresetFor(dns)?.name ?? dns.join(', ')}');
    return '$how · $d';
  }

  static WanInfo? fromJson(Map<String, dynamic> wan) {
    final list = wan['wan-settings'];
    if (list is! List || list.isEmpty || list.first is! Map) return null;
    final w = (list.first as Map).cast<String, dynamic>();
    final ip = (w['ip-address'] as Map?) ?? const {};
    final st = (ip['static-ip'] as Map?) ?? const {};
    final dnsTree = (w['ipv4-dns-server'] as Map?) ?? const {};
    final servers = <String>[];
    var fromIsp = false;
    for (final slot in const [
      'first-dns-server',
      'second-dns-server',
      'third-dns-server'
    ]) {
      final s = (dnsTree[slot] as Map?) ?? const {};
      final kind = s['dns-server']?.toString() ?? '';
      if (kind == 'Obtain from ISP') fromIsp = true;
      final addr = s['dns-server-ip']?.toString() ?? '';
      if (kind == 'User-Defined' && addr.isNotEmpty) servers.add(addr);
    }
    return WanInfo(
      name: w['name']?.toString() ?? 'wan1',
      encapsulation: w['wan-encapsulation']?.toString() ?? '',
      ipMode: ip['ip-address-setting']?.toString() ?? '',
      ipStack: w['ipv4-ipv6']?.toString() ?? '',
      mtu: ip['mtu'] is int ? ip['mtu'] as int : null,
      staticIp: {
        for (final k in const ['ip', 'subnet', 'gateway'])
          if ((st[k]?.toString() ?? '').isNotEmpty) k: st[k].toString(),
      },
      dns: servers,
      dnsFromIsp: fromIsp && servers.isEmpty,
    );
  }
}

final _ipv4 = RegExp(
    r'^((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)$');

/// Internet (WAN) settings: a readable summary plus a DNS editor.
///
/// Only DNS is editable. It is the one WAN setting the stock app changes
/// on a router that is already set up. Switching between DHCP, static IP
/// and PPPoE is left out on purpose: the app reaches the router through
/// its internet connection, so a wrong value there would cut the router
/// off with no way to undo it from here.
class WanScreen extends StatefulWidget {
  const WanScreen({super.key, required this.service, required this.initial});
  final ZapiService service;
  final Map<String, dynamic> initial;
  @override
  State<WanScreen> createState() => _WanScreenState();
}

class _WanScreenState extends State<WanScreen> {
  late Map<String, dynamic> _raw = widget.initial;
  bool _busy = false;

  /// True while a DNS change is being applied and confirmed.
  bool _saving = false;
  String? _error;

  Future<void> _reload() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.service.probeWanStatus();
      if (!mounted) return;
      setState(() => _raw = r ?? _raw);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editDns(WanInfo info) async {
    final result = await showDialog<_DnsChoice>(
      context: context,
      builder: (_) => _DnsDialog(info: info),
    );
    if (result == null || !mounted) return;
    final want = result.fromIsp ? const <String>[] : result.servers;
    bool applied(WanInfo w) => result.fromIsp
        ? w.dnsFromIsp
        : !w.dnsFromIsp && w.dns.join(',') == want.join(',');
    setState(() {
      _busy = true;
      _saving = true;
      _error = null;
    });
    try {
      await widget.service.setWanDns(wanName: info.name, servers: want);
    } catch (e) {
      if (!mounted) return;
      if (e.toString().contains('router error')) {
        setState(() {
          _busy = false;
          _saving = false;
          _error = e.toString();
        });
        return;
      }
      // Anything else is most likely the connection dropping while the
      // router applies the change, so it is checked rather than reported.
      debugPrint('[wan] no answer to the DNS change, verifying: $e');
    }
    // The router restarts its internet connection to apply new DNS
    // servers, which cuts this app off for a few seconds. Read the
    // setting back until it shows the change.
    var confirmed = false;
    for (var i = 0; i < 10 && !confirmed; i++) {
      if (i > 0) await Future<void>.delayed(wanSettleDelay);
      if (!mounted) return;
      try {
        final r = await widget.service.probeWanStatus();
        if (!mounted) return;
        if (r != null) {
          setState(() => _raw = r);
          final w = WanInfo.fromJson(r);
          confirmed = w != null && applied(w);
        }
      } catch (_) {
        // Still reconnecting; the next read will do.
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _saving = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(confirmed
            ? 'DNS servers saved'
            : 'The router did not confirm the DNS change. '
                'This shows what it has now.')));
  }

  @override
  Widget build(BuildContext context) {
    final info = WanInfo.fromJson(_raw);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Internet (WAN)'),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          if (!_busy) await _reload();
        },
        child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_saving)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Text(
                  'Saving. The router restarts its internet connection '
                  'to apply this, so it can take about a minute.',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
            ),
          if (_error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: RouterErrorView(
                    error: _error!, onRetry: _reload, compact: true),
              ),
            ),
          if (info == null)
            const Card(
              child: ListTile(
                title: Text('The router did not report any WAN settings.'),
              ),
            )
          else ...[
            Card(
              child: Column(children: [
                _row('Connection type',
                    info.encapsulation == 'PPPoE' ? 'PPPoE' : 'Ethernet (IPoE)'),
                _row(
                    'Address',
                    info.ipMode == 'Static IP'
                        ? 'Static IP'
                        : 'Automatic (DHCP)'),
                for (final e in info.staticIp.entries)
                  _row(
                      switch (e.key) {
                        'ip' => 'IP address',
                        'subnet' => 'Subnet mask',
                        _ => 'Gateway',
                      },
                      e.value),
                if (info.ipStack.isNotEmpty)
                  _row('IP version', info.ipStack),
                if (info.mtu != null) _row('MTU', '${info.mtu}'),
              ]),
            ),
            Card(
              child: Column(children: [
                ListTile(
                  title: const Text('DNS servers'),
                  subtitle: Text(info.dnsFromIsp
                      ? 'Provided by your internet provider'
                      : (info.dns.isEmpty
                          ? 'None set'
                          : [
                              if (dnsPresetFor(info.dns) != null)
                                dnsPresetFor(info.dns)!.name,
                              ...info.dns
                            ].join('\n'))),
                  trailing: FilledButton.tonalIcon(
                    onPressed: _busy ? null : () => _editDns(info),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Text(
                'Connection type, address mode and MTU are shown for '
                'reference. They cannot be changed from here: this app '
                'reaches the router over its internet connection, so a '
                'wrong value would cut the router off with no way back.',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
            ),
          ],
        ],
      )),
    );
  }

  Widget _row(String label, String value) => ListTile(
        dense: true,
        title: Text(label),
        trailing: Text(value,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
      );
}

class _DnsChoice {
  const _DnsChoice({required this.fromIsp, required this.servers});
  final bool fromIsp;
  final List<String> servers;
}

class _DnsDialog extends StatefulWidget {
  const _DnsDialog({required this.info});
  final WanInfo info;
  @override
  State<_DnsDialog> createState() => _DnsDialogState();
}

class _DnsDialogState extends State<_DnsDialog> {
  late bool _fromIsp = widget.info.dnsFromIsp;
  late final List<TextEditingController> _ctrls = [
    for (var i = 0; i < 3; i++)
      TextEditingController(
          text: i < widget.info.dns.length ? widget.info.dns[i] : ''),
  ];
  String? _error;

  @override
  void dispose() {
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  /// The known service the fields hold right now, if any.
  DnsPreset? get _preset => dnsPresetFor([for (final c in _ctrls) c.text]);

  void _usePreset(DnsPreset p) {
    setState(() {
      for (var i = 0; i < _ctrls.length; i++) {
        _ctrls[i].text = i < p.servers.length ? p.servers[i] : '';
      }
      _error = null;
    });
  }

  void _save() {
    if (_fromIsp) {
      Navigator.pop(context, const _DnsChoice(fromIsp: true, servers: []));
      return;
    }
    final servers = [
      for (final c in _ctrls)
        if (c.text.trim().isNotEmpty) c.text.trim()
    ];
    if (servers.isEmpty) {
      setState(() => _error = 'Enter at least one server');
      return;
    }
    for (final s in servers) {
      if (!_ipv4.hasMatch(s)) {
        setState(() => _error = '"$s" is not an IPv4 address');
        return;
      }
    }
    Navigator.pop(context, _DnsChoice(fromIsp: false, servers: servers));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('DNS servers'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Use my provider\'s DNS'),
              value: _fromIsp,
              onChanged: (v) => setState(() {
                _fromIsp = v;
                _error = null;
              }),
            ),
            if (!_fromIsp) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final p in dnsPresets)
                    ChoiceChip(
                      label: Text(p.name),
                      tooltip: p.note,
                      selected: identical(_preset, p),
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => _usePreset(p),
                    ),
                ]),
              ),
              if (_preset != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 2),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(_preset!.note,
                        style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant)),
                  ),
                ),
            ],
            if (!_fromIsp)
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: TextField(
                    controller: _ctrls[i],
                    onChanged: (_) => setState(() {}),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      isDense: true,
                      labelText: 'Server ${i + 1}${i == 0 ? '' : ' (optional)'}',
                      hintText: const ['1.1.1.1', '8.8.8.8', ''][i],
                    ),
                  ),
                ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
