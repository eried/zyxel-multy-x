// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Readable view of the router's `cyber-security` config, which is what
/// the stock app calls AiShield. Read-only: the service is licensed by
/// Zyxel, so the switches on the router do nothing once it lapses.
class SecurityInfo {
  const SecurityInfo({required this.status, required this.features});

  /// Overall state as the router reports it: `enabled`, `disabled` or
  /// `disabled-by-license-expired`.
  final String status;
  final List<SecurityFeature> features;

  bool get licenceExpired => status.contains('license-expired');
  bool get active => status == 'enabled';

  static const _labels = <String, String>{
    'device-identification': 'Device identification',
    'anti-virus': 'Antivirus',
    'content-filter': 'Web content filter',
    'ips': 'Intrusion prevention',
    'ip-reputation': 'Malicious address blocking',
    'application-control': 'App control',
    'web-safe-browsing': 'Safe browsing',
  };

  static SecurityInfo? fromJson(Map<String, dynamic> body) {
    final status = body['status'];
    final features = <SecurityFeature>[];
    for (final e in body.entries) {
      final v = e.value;
      if (v is! Map || v['status'] is! String) continue;
      features.add(SecurityFeature(
        label: _labels[e.key] ?? _humanise(e.key),
        on: v['status'] == 'enabled',
      ));
    }
    if (status is! String && features.isEmpty) return null;
    return SecurityInfo(
        status: status is String ? status : 'unknown', features: features);
  }

  static String _humanise(String key) {
    final s = key.replaceAll('-', ' ');
    return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  }

  /// One line for the All settings row.
  String get summary {
    if (licenceExpired) return 'Off - licence expired';
    final on = features.where((f) => f.on).length;
    if (active) {
      return features.isEmpty ? 'On' : 'On · $on of ${features.length} features';
    }
    return status == 'disabled' ? 'Off' : 'Status: $status';
  }
}

class SecurityFeature {
  const SecurityFeature({required this.label, required this.on});
  final String label;

  /// What the feature's own switch is set to. It only takes effect while
  /// the service as a whole is active.
  final bool on;
}

class SecuritySheet extends StatelessWidget {
  const SecuritySheet({super.key, required this.info});
  final SecurityInfo info;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text('AiShield security', style: text.titleLarge),
          const SizedBox(height: 12),
          Card(
            color: info.active ? cs.primaryContainer : cs.surfaceContainerHighest,
            child: ListTile(
              leading: Icon(
                  info.active ? Icons.verified_user : Icons.shield_outlined),
              title: Text(
                  info.active ? 'Protection is on' : 'Protection is off'),
              subtitle: Text(info.licenceExpired
                  ? 'The AiShield licence for this router has expired, so '
                      'none of the features below are running.'
                  : info.active
                      ? 'The router is filtering traffic with the features '
                          'switched on below.'
                      : 'The service is switched off on the router.'),
            ),
          ),
          const SizedBox(height: 8),
          for (final f in info.features)
            ListTile(
              dense: true,
              title: Text(f.label),
              trailing: Text(
                !info.active
                    ? (f.on ? 'Set on, not running' : 'Off')
                    : (f.on ? 'On' : 'Off'),
                style: TextStyle(
                    color: info.active && f.on
                        ? cs.primary
                        : cs.onSurfaceVariant),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            'This is the paid Zyxel service. Open Multy only shows its '
            'state. Blocking devices works without a licence: see '
            'Parental control on the Site tab.',
            style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
