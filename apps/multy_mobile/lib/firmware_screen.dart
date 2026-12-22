// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'error_view.dart';
import 'zapi_service.dart';

/// Firmware installed on one model in the mesh.
class InstalledFirmware {
  const InstalledFirmware({required this.model, required this.version});
  final String model; // "WSQ50"; empty when the router did not say
  final String version; // "V2.20(ABKJ.8)C0"

  /// Reads `system-devices-state`: one `system-firmware-version[]` row
  /// per model, or just the top-level `firmware-version` on firmware
  /// that reports nothing else.
  static List<InstalledFirmware> listFromJson(Map<String, dynamic> j) {
    final out = <InstalledFirmware>[];
    final rows = j['system-firmware-version'];
    if (rows is List) {
      for (final e in rows) {
        if (e is! Map) continue;
        final v = (e['version'] ?? '').toString().trim();
        if (v.isEmpty) continue;
        out.add(InstalledFirmware(
            model: (e['model'] ?? '').toString().trim(), version: v));
      }
    }
    if (out.isEmpty) {
      final top = (j['firmware-version'] ?? '').toString().trim();
      if (top.isNotEmpty) out.add(InstalledFirmware(model: '', version: top));
    }
    return out;
  }
}

/// The offer for [fw] if it differs from what is installed, else null.
/// Offers without a model (old single-model check) apply to the first
/// installed entry only, which is the main unit.
FirmwareOffer? pendingOffer(InstalledFirmware fw, int index,
    List<FirmwareOffer> offers) {
  for (final o in offers) {
    final matches = o.model.isEmpty
        ? index == 0
        : o.model.toLowerCase() == fw.model.toLowerCase();
    if (matches && o.version.toLowerCase() != fw.version.toLowerCase()) {
      return o;
    }
  }
  return null;
}

bool _covered(InstalledFirmware fw, int index, List<FirmwareOffer> offers) =>
    offers.any((o) => o.model.isEmpty
        ? index == 0
        : o.model.toLowerCase() == fw.model.toLowerCase());

class FirmwareScreen extends StatefulWidget {
  const FirmwareScreen(
      {super.key, required this.service, required this.initial});
  final ZapiService service;
  final Map<String, dynamic> initial;
  @override
  State<FirmwareScreen> createState() => _FirmwareScreenState();
}

class _FirmwareScreenState extends State<FirmwareScreen> {
  bool _busy = false;
  String? _error;
  List<FirmwareOffer>? _offers; // null until a check has run

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final offers = await widget.service.checkFirmwareUpdates();
      if (mounted) setState(() => _offers = offers);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final installed = InstalledFirmware.listFromJson(widget.initial);
    final offers = _offers;
    final pending = offers == null
        ? const <FirmwareOffer>[]
        : [
            for (var i = 0; i < installed.length; i++)
              if (pendingOffer(installed[i], i, offers) != null)
                pendingOffer(installed[i], i, offers)!
          ];
    return Scaffold(
      appBar: AppBar(title: const Text('Firmware')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (installed.isEmpty)
            const Card(
              child: ListTile(
                title: Text('The router did not report a firmware version.'),
              ),
            )
          else
            Card(
              child: Column(children: [
                for (var i = 0; i < installed.length; i++)
                  ListTile(
                    leading: Icon(i == 0 ? Icons.router : Icons.hub_outlined,
                        color: cs.primary),
                    title: Text(installed[i].model.isEmpty
                        ? 'Installed version'
                        : installed[i].model),
                    subtitle: Text(installed[i].version),
                    // No mark for a unit the answer said nothing about.
                    trailing: offers == null ||
                            !_covered(installed[i], i, offers)
                        ? null
                        : (pendingOffer(installed[i], i, offers) == null
                            ? Icon(Icons.check_circle, color: cs.primary)
                            : Icon(Icons.new_releases, color: cs.tertiary)),
                  ),
              ]),
            ),
          if (_error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: RouterErrorView(
                    error: _error!, onRetry: _check, compact: true),
              ),
            ),
          if (offers != null && _error == null)
            Card(
              child: ListTile(
                leading: Icon(
                    pending.isEmpty
                        ? Icons.check_circle_outline
                        : Icons.new_releases_outlined,
                    color: pending.isEmpty ? cs.primary : cs.tertiary),
                title: Text(pending.isEmpty
                    ? 'Up to date'
                    : 'Newer firmware is available'),
                subtitle: Text(pending.isEmpty
                    ? (offers.isEmpty
                        ? "Zyxel's update server offers nothing for this "
                            'router.'
                        : "This matches what Zyxel's update server offers.")
                    : [
                        for (final o in pending)
                          [
                            if (o.model.isNotEmpty) o.model,
                            o.version,
                            if (o.releaseDate.isNotEmpty) o.releaseDate,
                          ].join(' · ')
                      ].join('\n')),
              ),
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: _busy ? null : _check,
              icon: const Icon(Icons.cloud_sync_outlined, size: 18),
              label: Text(offers == null ? 'Check for updates' : 'Check again'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
            child: Text(
              'Checking only asks the router what Zyxel offers. Open Multy '
              'does not install firmware: an interrupted update can leave '
              'the router unusable.',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
