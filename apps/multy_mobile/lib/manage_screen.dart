import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'local_cache.dart';
import 'ui_tokens.dart';
import 'firmware_screen.dart';
import 'security_info.dart';
import 'wan_screen.dart';
import 'error_view.dart';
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
  bool? _cacheEnabled; // null until we've read the preference once
  // MACs of units whose LED switch is being written right now.
  final Set<String> _ledBusy = {};

  @override
  void initState() {
    super.initState();
    _refresh();
    LocalCache.isEnabled().then((v) {
      if (mounted) setState(() => _cacheEnabled = v);
    });
  }

  /// What the user just asked for, per unit MAC, shown until the router
  /// reports it.
  final Map<String, bool> _ledWant = {};

  Future<void> _toggleLed(UnitLed unit, bool v) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _ledBusy.add(unit.mac);
      _ledWant[unit.mac] = v;
    });
    try {
      await widget.service.setLedSwitch(v, mac: unit.mac);
      // The main unit reports the new state at once; an extender takes
      // several seconds to pass it back, so read until it agrees.
      Map<String, dynamic>? fresh;
      UnitLed? now;
      for (var i = 0; i < 6; i++) {
        await Future.delayed(ledSettleDelay);
        if (!mounted) return;
        try {
          fresh = await widget.service.probeFirmware() ?? fresh;
        } catch (_) {
          // The next read will do.
        }
        if (!mounted) return;
        now = unitLeds(fresh ?? const {})
            .where((u) => u.mac == unit.mac)
            .firstOrNull;
        if (now?.on == v) break;
      }
      setState(() {
        _ledBusy.remove(unit.mac);
        _ledWant.remove(unit.mac);
        if (fresh != null) {
          _results['firmware'] =
              _ProbeResult(ok: true, body: fresh, error: null);
        }
      });
      messenger.showSnackBar(SnackBar(
        content: Text(now?.on == v
            ? '${unit.label} LEDs turned ${v ? 'on' : 'off'}'
            : 'The router accepted the change but ${unit.label} LEDs '
                'still read ${now?.on == true ? 'on' : 'off'}.'),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ledBusy.remove(unit.mac);
        _ledWant.remove(unit.mac);
      });
      messenger.showSnackBar(
          SnackBar(content: Text(failureMessage('LED change failed', e))));
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _results.clear();
    });
    // No QoS or dynamic DNS here: the Multy X answers error 2477 for
    // both, and the stock app has no screen for either.
    final probes = <String, Future<Map<String, dynamic>?> Function()>{
      'firewall': widget.service.probeFirewall,
      'parental': widget.service.probeParentalControl,
      'wan': widget.service.probeWanStatus,
      'upnp': widget.service.probeUpnp,
      'firmware': widget.service.probeFirmware,
    };
    // One at a time. Requests also wait in the app-wide queue behind
    // whatever the tabs are refreshing, so the budget has to cover
    // that wait too; the transport has its own, tighter reply timeout.
    const budget = Duration(seconds: 60);
    for (final e in probes.entries) {
      if (!mounted) return;
      try {
        final r = await e.value().timeout(budget);
        if (!mounted) return;
        setState(() => _results[e.key] =
            _ProbeResult(ok: r != null, body: r, error: null));
      } catch (err) {
        if (!mounted) return;
        setState(() => _results[e.key] =
            _ProbeResult(ok: false, body: null, error: err.toString()));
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
            _firewallTile(),
            _tile('parental', Icons.verified_user_outlined,
                'AiShield security', _securitySubtitle(_results['parental'])),
            _tile('wan', Icons.cable, 'Internet (WAN)',
                _wanSubtitle(_results['wan'])),
            _upnpTile(),
            _tile('firmware', Icons.system_update, 'Firmware',
                _firmwareSubtitle(_results['firmware'])),
            ..._ledTiles(),
            Card(
              child: ListTile(
                leading: const Icon(Icons.save_alt),
                title: const Text('Export router snapshot'),
                subtitle: Text(
                  'Dump every probed module + firmware state to a JSON file.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                trailing: _exporting
                    ? const SizedBox(
                        width: 20, height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.chevron_right, size: 20),
                onTap: _exporting ? null : _exportSnapshot,
              ),
            ),
            const SizedBox(height: 8),
            if (_results.values.any((r) => !r.ok))
              Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
              child: Text(
                'A row with a blocked icon is something this router did not '
                'answer for. Tap it to see why.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: SwitchListTile(
                secondary: const Icon(Icons.save_outlined),
                title: const Text('Cache Mesh and Devices on disk'),
                subtitle: Text(
                  _cacheEnabled == false
                      ? 'Off - every open refetches from the router.'
                      : 'On - last snapshot shows instantly on open. '
                          'Turn off if you want the view to always reflect '
                          'the router live.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                value: _cacheEnabled ?? true,
                onChanged: _cacheEnabled == null
                    ? null
                    : (v) async {
                        setState(() => _cacheEnabled = v);
                        final messenger = ScaffoldMessenger.of(context);
                        await LocalCache.setEnabled(v);
                        if (!mounted) return;
                        messenger.showSnackBar(SnackBar(
                          content: Text(v
                              ? 'Cache on. Mesh and Devices will remember '
                                  'their last snapshot.'
                              : 'Cache off. Snapshots cleared.'),
                        ));
                      },
              ),
            ),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('About Open Multy'),
                subtitle: Text(
                  'Open-source client for Zyxel Multy. Tap to view on GitHub.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () async {
                  final uri = Uri.parse(
                      'https://github.com/eried/zyxel-multy-x');
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // The Firewall row stays as a tile for layout parity, but its
  // trailing control is a Switch bound to enable-firewall so the
  // user can flip it without diving into the raw-JSON sheet.
  Widget _firewallTile() {
    final r = _results['firewall'];
    final enabled = r?.ok == true;
    final bool? current = enabled ? _firewallEnabled(r!.body!) : null;
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: ListTile(
        leading: Icon(Icons.security,
            color: enabled ? cs.primary : AppPalette.offline),
        title: const Text('Firewall'),
        subtitle: Text(
            _firewallBusy
                ? 'Applying, this can take half a minute'
                : _firewallSubtitle(r),
            style: TextStyle(
                color: enabled ? null : cs.onSurfaceVariant, fontSize: 12)),
        trailing: r == null
            ? const SizedBox(
                width: 20, height: 20,
                child: CircularProgressIndicator(strokeWidth: 2))
            : (enabled
                ? Switch(
                    value: current ?? false,
                    onChanged: _firewallBusy ? null : _toggleFirewall,
                  )
                : Icon(Icons.block, color: cs.onSurfaceVariant, size: 20)),
        // Tapping the row works the switch, like the other rows.
        onTap: r == null
            ? null
            : !enabled
                ? () => _showWhy('Firewall', r.error)
                : (_firewallBusy || current == null)
                    ? null
                    : () => _toggleFirewall(!current),
      ),
    );
  }

  bool? _firewallEnabled(Map<String, dynamic> body) {
    final v = body['enable-firewall'];
    if (v is bool) return v;
    return null;
  }

  /// One switch per unit: the router keeps LED state per puck, and
  /// reports it in system-devices-state (the Firmware probe).
  List<Widget> _ledTiles() {
    final r = _results['firmware'];
    final cs = Theme.of(context).colorScheme;
    final units = r?.ok == true ? unitLeds(r!.body!) : const <UnitLed>[];
    if (units.isEmpty) {
      return [
        Card(
          child: ListTile(
            leading: Icon(Icons.lightbulb_outline, color: AppPalette.offline),
            title: const Text('Status LEDs'),
            subtitle: Text(
                r == null
                    ? 'Checking…'
                    : r.ok
                        ? 'The router did not report its LED state'
                        : unavailableReason(r.error),
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
          ),
        ),
      ];
    }
    return [
      for (final u in units)
        Card(
          child: SwitchListTile(
            secondary: Icon((_ledWant[u.mac] ?? u.on)
                ? Icons.lightbulb
                : Icons.lightbulb_outline),
            title: Text('LEDs: ${u.label}'),
            subtitle: Text(
              _ledBusy.contains(u.mac)
                  ? 'Applying'
                  : u.on
                      ? 'On'
                      : 'Off - status lights dark',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
            value: _ledWant[u.mac] ?? u.on,
            onChanged:
                _ledBusy.contains(u.mac) ? null : (v) => _toggleLed(u, v),
          ),
        ),
    ];
  }

  bool _firewallBusy = false;
  bool _upnpBusy = false;

  Widget _upnpTile() {
    final r = _results['upnp'];
    final ok = r?.ok == true;
    final on = ok ? r!.body!['enabled'] : null;
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: ListTile(
        leading: Icon(Icons.swap_vert,
            color: ok ? cs.primary : AppPalette.offline),
        title: const Text('UPnP'),
        subtitle: Text(
            r == null
                ? 'Checking…'
                : _upnpBusy
                    ? 'Applying'
                : !ok
                    ? 'Not exposed'
                    : on == true
                        ? 'On - devices can open their own ports'
                        : on == false
                            ? 'Off'
                            : 'Available',
            style: TextStyle(
                color: ok ? null : cs.onSurfaceVariant, fontSize: 12)),
        trailing: r == null
            ? const SizedBox(
                width: 20, height: 20,
                child: CircularProgressIndicator(strokeWidth: 2))
            : (on is bool
                ? Switch(
                    value: on,
                    onChanged: _upnpBusy ? null : _toggleUpnp,
                  )
                : Icon(Icons.block, color: cs.onSurfaceVariant, size: 20)),
        // The whole row works the switch, not just the small control.
        onTap: on is bool && !_upnpBusy ? () => _toggleUpnp(!on) : null,
      ),
    );
  }

  Future<void> _toggleUpnp(bool next) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(next ? 'Turn UPnP on?' : 'Turn UPnP off?'),
        content: Text(next
            ? 'Devices on your network will be able to open ports on the '
                'router by themselves. Game consoles and some apps rely '
                'on this.'
            : 'Devices will no longer be able to open ports by '
                'themselves. Online games and some apps may stop '
                'connecting until you turn it back on.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(next ? 'Turn on' : 'Turn off')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _upnpBusy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.service.setUpnpEnabled(next);
      await Future.delayed(const Duration(milliseconds: 1500));
      final fresh = await widget.service.probeUpnp();
      if (!mounted) return;
      setState(() {
        _upnpBusy = false;
        _results['upnp'] =
            _ProbeResult(ok: fresh != null, body: fresh, error: null);
      });
      messenger.showSnackBar(SnackBar(
        content: Text(fresh?['enabled'] == next
            ? (next ? 'UPnP turned on' : 'UPnP turned off')
            : 'The router accepted the change but UPnP still reads '
                '${fresh?['enabled'] == true ? 'on' : 'off'}.'),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _upnpBusy = false);
      messenger.showSnackBar(
          SnackBar(content: Text(failureMessage('UPnP change failed', e))));
    }
  }
  bool _exporting = false;

  /// Serialise everything we already probed to a JSON file in the app's
  /// documents dir; show the path with a Copy action so the user can
  /// paste it into Files/adb and send it on. No new deps (path_provider
  /// is already in). The dump is read-only — writes are out of scope.
  Future<void> _exportSnapshot() async {
    setState(() => _exporting = true);
    try {
      final dir = await getApplicationDocumentsDirectory();
      final ts = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      final file = File('${dir.path}/openmulty-snapshot-$ts.json');
      final payload = <String, dynamic>{
        'exportedAt': DateTime.now().toIso8601String(),
        'app': 'OpenMulty',
        'probes': {
          for (final e in _results.entries)
            e.key: {
              'ok': e.value.ok,
              'error': e.value.error,
              if (e.value.body != null) 'body': e.value.body,
            }
        },
      };
      await file.writeAsString(
          const JsonEncoder.withIndent('  ').convert(payload));
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Snapshot saved'),
          content: SelectableText(file.path),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: file.path));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Copy path'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(e is FileSystemException
                  ? "Couldn't export. The file could not be written."
                  : failureMessage("Couldn't export", e))));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _toggleFirewall(bool next) async {
    final current = _firewallEnabled(_results['firewall']!.body!);
    if (current == next) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(next ? 'Enable firewall?' : 'Disable firewall?'),
        content: Text(next
            ? 'The router will start enforcing its IPv4 firewall rules.'
            : 'The router will stop enforcing IPv4 firewall rules. Only turn this off if you know why.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: next ? null : FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(next ? 'Enable' : 'Disable'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _firewallBusy = true);
    try {
      await widget.service.setFirewallEnabled(next);
      await Future.delayed(const Duration(milliseconds: 1500));
      if (!mounted) return;
      final fresh = await widget.service.probeFirewall();
      if (!mounted) return;
      setState(() {
        _firewallBusy = false;
        _results['firewall'] =
            _ProbeResult(ok: fresh != null, body: fresh, error: null);
      });
      final landed = _firewallEnabled(fresh ?? const {}) == next;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(landed
            ? (next ? 'Firewall enabled' : 'Firewall disabled')
            : 'The router took the change but has not applied it yet. '
                'Pull down to refresh in a moment.'),
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _firewallBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(failureMessage('Firewall change failed', e))));
    }
  }

  Widget _tile(String key, IconData icon, String title, String subtitle) {
    final r = _results[key];
    final enabled = r?.ok == true;
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: ListTile(
        leading: Icon(icon,
            color: enabled ? cs.primary : AppPalette.offline),
        title: Text(title),
        subtitle: Text(subtitle,
            style: TextStyle(
                color: enabled ? null : cs.onSurfaceVariant, fontSize: 12)),
        trailing: r == null
            ? const SizedBox(
                width: 20, height: 20,
                child: CircularProgressIndicator(strokeWidth: 2))
            : (enabled
                ? const Icon(Icons.chevron_right)
                : Icon(Icons.block, color: cs.onSurfaceVariant, size: 20)),
        onTap: r == null
            ? null
            : !enabled
                ? () => _showWhy(title, r.error)
                : (key == 'parental' &&
                        SecurityInfo.fromJson(r.body!) != null)
                    ? () => showModalBottomSheet<void>(
                        context: context,
                        showDragHandle: true,
                        isScrollControlled: true,
                        builder: (_) => SecuritySheet(
                            info: SecurityInfo.fromJson(r.body!)!))
                    : (key == 'wan'
                ? () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => WanScreen(
                        service: widget.service, initial: r.body!)))
                : key == 'firmware'
                    ? () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => FirmwareScreen(
                            service: widget.service, initial: r.body!)))
                    : () => _showRaw(title, r.body!)),
      ),
    );
  }

  String _firewallSubtitle(_ProbeResult? r) {
    if (r == null) return 'Checking…';
    if (!r.ok) return unavailableReason(r.error);
    final b = r.body!;
    final status = b['enable-firewall'] ?? b['firewall']?['enable-firewall'];
    if (status == true) return 'Enabled';
    if (status == false) return 'Disabled';
    return 'Configured';
  }

  String _wanSubtitle(_ProbeResult? r) {
    if (r == null) return 'Checking…';
    if (!r.ok) return unavailableReason(r.error);
    return WanInfo.fromJson(r.body!)?.summary ?? 'No WAN settings reported';
  }

  String _firmwareSubtitle(_ProbeResult? r) {
    if (r == null) return 'Checking…';
    if (!r.ok) return unavailableReason(r.error);
    final b = r.body!;
    // system-devices-state returns the controller version at the top
    // level; each extender's version is in device[].firmware-version.
    final top = (b['firmware-version'] ?? b['system-firmware-version'])
        ?.toString()
        .trim();
    final devs = (b['device'] as List?) ?? const [];
    final count = devs.length;
    if (top != null && top.isNotEmpty) {
      return count > 1 ? '$top · ${count - 1} extender${count == 2 ? '' : 's'}' : top;
    }
    return count > 0 ? '$count device${count == 1 ? '' : 's'}' : 'Available';
  }

  String _securitySubtitle(_ProbeResult? r) {
    if (r == null) return 'Checking…';
    if (!r.ok) return unavailableReason(r.error);
    return SecurityInfo.fromJson(r.body!)?.summary ?? 'Available';
  }

  void _showWhy(String title, String? error) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(unavailableReason(error)),
              if (error != null) ...[
                const SizedBox(height: 12),
                SelectableText(error,
                    style: const TextStyle(
                        fontFamily: 'monospace', fontSize: 11)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      ),
    );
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

/// Gap between reads while a unit's LED change is settling.
Duration ledSettleDelay = const Duration(milliseconds: 2500);

/// LED state of one mesh unit, from system-devices-state `device[]`.
class UnitLed {
  const UnitLed(
      {required this.mac,
      required this.name,
      required this.model,
      required this.on});
  final String mac;
  final String name;
  final String model;
  final bool on;

  /// "Main (WSQ50)", or whichever half the router filled in.
  String get label => name.isEmpty
      ? (model.isEmpty ? mac : model)
      : (model.isEmpty ? name : '$name ($model)');
}

/// Units that report an LED switch, main router first.
List<UnitLed> unitLeds(Map<String, dynamic> body) {
  final out = <UnitLed>[];
  for (final d in (body['device'] as List?) ?? const []) {
    if (d is! Map) continue;
    final mac = d['mac']?.toString() ?? '';
    final sw = (d['led'] as Map?)?['switch']?.toString();
    if (mac.isEmpty || sw == null) continue;
    final unit = UnitLed(
      mac: mac,
      name: d['name']?.toString() ?? '',
      model: d['model-name']?.toString() ?? '',
      on: sw.toLowerCase() != 'off',
    );
    if (d['role']?.toString().toLowerCase() == 'router') {
      out.insert(0, unit);
    } else {
      out.add(unit);
    }
  }
  return out;
}

/// One short line for a settings row the router did not answer for.
String unavailableReason(String? error) {
  if (error == null) return 'Not offered by this router';
  if (error.contains('TimeoutException')) return 'No reply from the router';
  final code = RegExp(r'router error (\d+)').firstMatch(error)?.group(1);
  if (code != null) return 'Not offered by this router (error $code)';
  if (error.contains('empty data')) return 'Not set up on this router';
  if (error.contains('not-authorized') || error.contains('SASL')) {
    return 'Sign-in to the relay failed, pull to retry';
  }
  return 'Could not read it, tap for details';
}

class _ProbeResult {
  _ProbeResult({required this.ok, this.body, this.error});
  final bool ok;
  final Map<String, dynamic>? body;
  final String? error;
}
