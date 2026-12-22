// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'connectivity_banner.dart';
import 'error_view.dart';
import 'ui_tokens.dart';
import 'zapi_service.dart';

/// Persistent MAC-filter rule shown in the parental-control rules table.
/// Thin wrapper over the raw zapi map so screens and tests have a stable
/// shape without knowing the on-wire keys.
class MacFilterRule {
  const MacFilterRule({required this.mac, required this.action, this.name});
  final String mac;
  final String action; // 'deny' blocks, 'allow' whitelists
  final String? name;

  bool get isBlock => action.toLowerCase() == 'deny';

  factory MacFilterRule.fromJson(Map<String, dynamic> j) => MacFilterRule(
        mac: (j['mac-address'] ?? j['mac'] ?? '').toString(),
        action: (j['action'] ?? 'deny').toString(),
        name: j['name']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'mac-address': mac,
        'action': action,
        if (name != null && name!.isNotEmpty) 'name': name,
      };
}

/// Parse the raw map returned by `ZapiService.getMacFilter()` into the
/// (enabled, rules) tuple the UI consumes. Tolerates an empty sub-object
/// (returned on a fresh router that has never saved a rule) and the
/// stock app's two historical shapes for `rule` — either a bare list or
/// a wrapper object with a `rule` array inside it.
({bool enabled, List<MacFilterRule> rules}) parseMacFilter(
    Map<String, dynamic> raw) {
  final enabled = raw['enabled'] == true;
  dynamic ruleField = raw['rule'];
  if (ruleField is Map && ruleField['rule'] is List) {
    ruleField = ruleField['rule'];
  }
  final list = (ruleField is List) ? ruleField : const [];
  return (
    enabled: enabled,
    rules: [
      for (final e in list)
        if (e is Map) MacFilterRule.fromJson(e.cast<String, dynamic>()),
    ],
  );
}

class ParentalControlScreen extends StatefulWidget {
  const ParentalControlScreen({super.key, required this.service});
  final ZapiService service;

  @override
  State<ParentalControlScreen> createState() => _ParentalControlScreenState();
}

class _ParentalControlScreenState extends State<ParentalControlScreen> {
  bool _loading = false;
  String? _error;
  bool _enabled = false;
  List<MacFilterRule>? _rules;
  List<ConnectedDevice>? _devices;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await widget.service.getMacFilter();
      final parsed = parseMacFilter(raw);
      final devices = await widget.service.fetchNetworkDevices();
      devices.sort((a, b) => a.displayName
          .toLowerCase()
          .compareTo(b.displayName.toLowerCase()));
      if (!mounted) return;
      setState(() {
        _enabled = parsed.enabled;
        _rules = parsed.rules;
        _devices = devices;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggle(bool next) async {
    final rules = _rules ?? const <MacFilterRule>[];
    setState(() {
      _enabled = next;
      _loading = true;
    });
    try {
      await widget.service.setMacFilter(
        enabled: next,
        rules: [for (final r in rules) r.toJson()],
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Parental control ${next ? 'enabled' : 'disabled'}')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(failureMessage("Couldn't change state", e))));
      setState(() => _enabled = !next);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addRule() async {
    final devices = _devices ?? const <ConnectedDevice>[];
    if (devices.isEmpty) return;
    final blockedMacs = {
      for (final r in _rules ?? const <MacFilterRule>[])
        r.mac.toLowerCase()
    };
    final chosen = await showModalBottomSheet<ConnectedDevice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final avail = devices
            .where((d) => !blockedMacs.contains(d.mac.toLowerCase()))
            .toList();
        return SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.7,
          child: avail.isEmpty
              ? const Center(child: Text('Every device is already blocked.'))
              : ListView.builder(
                  itemCount: avail.length + 1,
                  itemBuilder: (c, i) {
                    if (i == 0) {
                      return const Padding(
                        padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Text('Pick a device to block:',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                      );
                    }
                    final d = avail[i - 1];
                    return ListTile(
                      leading: LeadingBadge(
                        icon: d.ethernet
                            ? Icons.cable
                            : (d.is5G ? Icons.wifi : Icons.wifi_2_bar),
                        tint: d.ethernet
                            ? AppPalette.bandEth
                            : (d.is5G ? AppPalette.band5 : AppPalette.band24),
                      ),
                      title: Text(d.displayName),
                      subtitle: Text(
                          '${d.ipv4.isEmpty ? '-' : d.ipv4} · ${d.mac}'),
                      onTap: () => Navigator.pop(ctx, d),
                    );
                  },
                ),
        );
      },
    );
    if (chosen == null || !mounted) return;
    final current = _rules ?? const <MacFilterRule>[];
    final next = <MacFilterRule>[
      ...current,
      MacFilterRule(
          mac: chosen.mac, action: 'deny', name: chosen.displayName),
    ];
    await _writeRules(next,
        snack: '${chosen.displayName} blocked', rollback: current);
  }

  Future<void> _removeRule(MacFilterRule r) async {
    final label = r.name?.isNotEmpty == true ? r.name! : r.mac;
    final ok = await showDestructiveConfirm(
      context,
      title: 'Unblock $label?',
      confirmLabel: 'Unblock',
      content: Text('$label will be able to reach the internet again.',
          textAlign: TextAlign.center),
    );
    if (!ok || !mounted) return;
    final current = _rules ?? const <MacFilterRule>[];
    final next = [
      for (final x in current)
        if (x.mac.toLowerCase() != r.mac.toLowerCase()) x
    ];
    await _writeRules(next, snack: '$label unblocked', rollback: current);
  }

  Future<void> _writeRules(List<MacFilterRule> next,
      {required String snack,
      required List<MacFilterRule> rollback}) async {
    setState(() {
      _loading = true;
      _rules = next;
    });
    try {
      await widget.service.setMacFilter(
        enabled: _enabled,
        rules: [for (final r in next) r.toJson()],
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(snack)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(failureMessage("Couldn't save", e)),
          duration: const Duration(seconds: 7)));
      setState(() => _rules = rollback);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Parental control'),
        actions: [
          IconButton(
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh)),
        ],
      ),
      floatingActionButton: _rules == null || _devices == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _loading ? null : _addRule,
              icon: const Icon(Icons.block),
              label: const Text('Block a device'),
            ),
      body: Column(
        children: [
          ConnectivityBanner(service: widget.service),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_error != null) {
      return RouterErrorView(error: _error!, onRetry: _refresh);
    }
    final rules = _rules;
    if (rules == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 90),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SwitchListTile(
            value: _enabled,
            onChanged: _loading ? null : _toggle,
            title: const Text('Parental control enabled'),
            subtitle: Text(_enabled
                ? (rules.isEmpty
                    ? 'No rules yet. Tap Block a device to add one.'
                    : rules.length == 1
                        ? 'The rule below is active.'
                        : 'The ${rules.length} rules below are active.')
                : 'Rules are saved but not enforced until you turn this on.'),
            secondary: Icon(
              _enabled ? Icons.verified_user : Icons.verified_user_outlined,
              color: _enabled ? AppPalette.accent : null,
            ),
          ),
          const Divider(height: 1),
          if (rules.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 60),
              child: Center(
                child: Text('No devices blocked',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color:
                            Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
            ),
          for (final r in rules)
            ListTile(
              leading: LeadingBadge(
                icon: r.isBlock ? Icons.block : Icons.check_circle_outline,
                tint: r.isBlock
                    ? Colors.redAccent
                    : AppPalette.accent,
              ),
              title: Text(
                r.name?.isNotEmpty == true ? r.name! : r.mac,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              subtitle: Text(
                  '${r.mac}${r.name?.isNotEmpty == true ? '' : ''} · ${r.isBlock ? 'blocked' : 'allowed'}'),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Remove rule',
                onPressed: () => _removeRule(r),
              ),
            ),
        ],
      ),
    );
  }
}
