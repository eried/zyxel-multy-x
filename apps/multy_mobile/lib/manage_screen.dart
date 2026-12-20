import 'dart:convert';

import 'package:flutter/material.dart';

import 'zapi_service.dart';

// "All settings" screen: discovers which optional features the router
// exposes to our JID and lists them. Each tile fetches its own module
// in parallel; a module whose RPC the ACL refuses is shown greyed-out
// with the error line so we don't pretend it does not exist.
//
// Everything on this screen is read-only — the goal is parity with
// the stock Multy app's feature set, surfaced where the user can see
// it. Writes land on dedicated screens as they get implemented.

class ManageScreen extends StatefulWidget {
  const ManageScreen({super.key, required this.service});
  final ZapiService service;
  @override
  State<ManageScreen> createState() => _ManageScreenState();
}

class _ManageScreenState extends State<ManageScreen> {
  final Map<String, _ProbeResult> _results = {};
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _results.clear();
    });
    final probes = <String, Future<Map<String, dynamic>?> Function()>{
      'firewall': widget.service.probeFirewall,
      'qos': widget.service.probeQos,
      'parental': widget.service.probeParentalControl,
      'ddns': widget.service.probeDdns,
      'wan': widget.service.probeWanStatus,
      'upnp': widget.service.probeUpnp,
    };
    // Sequential — six parallel XMPP opens trip the router's rate
    // limit and we see nothing but SASL failures. Each probe gets
    // 12 s, enough for a cold my/info rotation + SASL retry.
    for (final e in probes.entries) {
      if (!mounted) return;
      // WAN carries sub-objects and routinely takes ~20 s on cold calls.
      final budget = e.key == 'wan'
          ? const Duration(seconds: 25)
          : const Duration(seconds: 12);
      try {
        final r = await e.value().timeout(budget);
        if (!mounted) return;
        setState(() => _results[e.key] =
            _ProbeResult(ok: r != null, body: r, error: null));
      } catch (err) {
        if (!mounted) return;
        final msg = err.toString();
        final short = msg.length > 90 ? '${msg.substring(0, 90)}…' : msg;
        setState(() => _results[e.key] =
            _ProbeResult(ok: false, body: null, error: short));
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('All settings'),
        actions: [
          // Hide the appbar spinner while first-load tiles already
          // show their own spinner; only re-enable when refreshing.
          IconButton(
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _tile('firewall', Icons.security, 'Firewall',
                _firewallSubtitle(_results['firewall'])),
            _tile('qos', Icons.network_check, 'Traffic / QoS',
                _resultSubtitle(_results['qos'],
                    ok: 'Configured', missing: 'Not exposed')),
            _tile('parental', Icons.family_restroom, 'Parental control',
                _resultSubtitle(_results['parental'],
                    ok: 'Available', missing: 'Not exposed')),
            _tile('ddns', Icons.public, 'Dynamic DNS',
                _resultSubtitle(_results['ddns'],
                    ok: 'Configured', missing: 'Not configured')),
            _tile('wan', Icons.cable, 'WAN / internet',
                _wanSubtitle(_results['wan'])),
            _tile('upnp', Icons.swap_vert, 'UPnP',
                _resultSubtitle(_results['upnp'],
                    ok: 'Available', missing: 'Not exposed')),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
              child: Text(
                'Tap an available row to see raw config.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(String key, IconData icon, String title, String subtitle) {
    final r = _results[key];
    final enabled = r?.ok == true;
    return Card(
      child: ListTile(
        leading: Icon(icon,
            color: enabled ? Theme.of(context).colorScheme.primary : Colors.grey),
        title: Text(title),
        subtitle: Text(subtitle,
            style: TextStyle(
                color: enabled ? null : Colors.grey, fontSize: 12)),
        trailing: r == null
            ? const SizedBox(
                width: 20, height: 20,
                child: CircularProgressIndicator(strokeWidth: 2))
            : (enabled
                ? const Icon(Icons.chevron_right)
                : Icon(Icons.block, color: Colors.grey.shade400, size: 20)),
        onTap: enabled ? () => _showRaw(title, r!.body!) : null,
      ),
    );
  }

  String _firewallSubtitle(_ProbeResult? r) {
    if (r == null) return 'Checking…';
    if (!r.ok) return r.error ?? 'Not exposed';
    final b = r.body!;
    final status = b['enable-firewall'] ?? b['firewall']?['enable-firewall'];
    if (status == true) return 'Enabled';
    if (status == false) return 'Disabled';
    return 'Configured';
  }

  String _wanSubtitle(_ProbeResult? r) {
    if (r == null) return 'Checking…';
    if (!r.ok) return r.error ?? 'Not exposed';
    final b = r.body!;
    final conns = (b['connection'] as List?) ?? const [];
    if (conns.isEmpty) return 'No active connection';
    final first = conns.first;
    if (first is Map) {
      final name = first['name'] ?? first['ip'] ?? '';
      return 'WAN · $name';
    }
    return 'Configured';
  }

  String _resultSubtitle(_ProbeResult? r,
      {required String ok, required String missing}) {
    if (r == null) return 'Checking…';
    if (!r.ok) return r.error == null ? missing : (r.error!.length > 60 ? missing : r.error!);
    return ok;
  }

  void _showRaw(String title, Map<String, dynamic> body) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (_, scrollCtrl) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 8),
              Expanded(
                child: SingleChildScrollView(
                  controller: scrollCtrl,
                  child: SelectableText(
                    const JsonEncoder.withIndent('  ').convert(body),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProbeResult {
  _ProbeResult({required this.ok, this.body, this.error});
  final bool ok;
  final Map<String, dynamic>? body;
  final String? error;
}
