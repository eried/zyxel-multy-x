// Shared design tokens + primitives used across every screen.
//
// One palette, one leading-badge shape, one protocol pill, one dialog
// skeleton, one empty-state slate, one error card, one key-value row.
// If something looks slightly different between screens, fix it here
// first and then at the call sites.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'port_templates.dart';

// ─── Palette ────────────────────────────────────────────────────────────
//
// The source of truth for every hand-picked color. Everywhere else
// should reach for Theme.of(context).colorScheme.* first; only the
// band / status / protocol swatches live here.

class AppPalette {
  // Accent (mesh units, primary chips, FAB).
  static const Color accent = Color(0xFF4F46E5); // indigo-600
  static const Color accentSoft = Color(0xFF818CF8); // indigo-400

  // Status.
  static const Color online = Color(0xFF22C55E); // emerald-500
  static const Color warn = Color(0xFFF59E0B); // amber-500
  static const Color danger = Color(0xFFEF4444); // red-500
  static const Color offline = Color(0xFF94A3B8); // slate-400

  // WiFi bands + Ethernet.
  static const Color band5 = Color(0xFF2563EB); // blue-600
  static const Color band24 = Color(0xFF64748B); // slate-500
  static const Color bandEth = Color(0xFF334155); // slate-700
  static const Color bandGuest = Color(0xFFDB2777); // pink-600

  // Protocol pills.
  static const Color protoTcp = Color(0xFF2563EB); // blue-600
  static const Color protoUdp = Color(0xFFF59E0B); // amber-500
  static const Color protoBoth = Color(0xFF8B5CF6); // violet-500
  static const Color protoIcmp = Color(0xFF14B8A6); // teal-500

  // Backhaul link quality.
  static const Color linkStrong = Color(0xFF22C55E);
  static const Color linkOk = Color(0xFFF59E0B);
  static const Color linkWeak = Color(0xFFF43F5E);

  // Convenience — soft (12% alpha) variants for badge backgrounds.
  static Color soft(Color base) => base.withValues(alpha: 0.12);
}

// ─── Leading badge ──────────────────────────────────────────────────────
//
// The 44x44 / radius-12 soft-tinted badge every list row gets as its
// leading slot. Replaces the mix of CircleAvatar, Container(width:44)
// and raw Icon that existed before.

class LeadingBadge extends StatelessWidget {
  const LeadingBadge({
    super.key,
    required this.icon,
    this.tint,
    this.dim = false,
    this.size = 44,
    this.iconSize = 22,
  });

  final IconData icon;
  final Color? tint;
  final bool dim;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = tint ?? cs.primary;
    final fg = dim ? cs.onSurfaceVariant : t;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: dim
            ? cs.surfaceContainerHighest.withValues(alpha: 0.6)
            : AppPalette.soft(t),
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Icon(icon, color: fg, size: iconSize),
    );
  }
}

// ─── Protocol pill ──────────────────────────────────────────────────────
//
// Shows TCP / UDP / TCP+UDP / ICMP with the band colors from AppPalette.
// Used in port-forward row subtitles and delete dialog so users never
// see raw "TCPANDUDP" again.

class ProtocolPill extends StatelessWidget {
  const ProtocolPill(this.protocol, {super.key, this.dense = false});

  final String protocol;
  final bool dense;

  Color _bg() {
    switch (protocol.toLowerCase()) {
      case 'tcp':
        return AppPalette.protoTcp;
      case 'udp':
        return AppPalette.protoUdp;
      case 'tcpandudp':
      case 'both':
        return AppPalette.protoBoth;
      case 'icmp':
        return AppPalette.protoIcmp;
      default:
        return AppPalette.offline;
    }
  }

  String _label() {
    switch (protocol.toLowerCase()) {
      case 'tcpandudp':
        return 'TCP+UDP';
      case 'tcp':
        return 'TCP';
      case 'udp':
        return 'UDP';
      case 'icmp':
        return 'ICMP';
      default:
        return protocol.toUpperCase();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _bg();
    final padH = dense ? 6.0 : 8.0;
    final padV = dense ? 2.0 : 3.0;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        _label(),
        style: TextStyle(
          color: Colors.white,
          fontSize: dense ? 10 : 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

// ─── Service icon heuristic ─────────────────────────────────────────────
//
// Port-forward rows and the "trailing dot of icon" overlay pick an
// icon from the service name + external port. Falls back to the generic
// public-server glyph. Extend freely; order matters (first match wins).

IconData iconForPortForward({required String name, required int externalPort}) {
  final n = name.toLowerCase();
  // Name-based first — people name the rule for the service.
  if (n.contains('ssh')) return Icons.terminal;
  if (n.contains('rdp')) return Icons.desktop_windows;
  if (n.contains('vnc')) return Icons.cast;
  if (n.contains('wireguard') || n.contains('wg') || n.contains('vpn')) {
    return Icons.shield_outlined;
  }
  if (n.contains('plex') || n.contains('jellyfin') || n.contains('emby')) {
    return Icons.movie_filter_outlined;
  }
  if (n.contains('nas') || n.contains('synology') || n.contains('unraid')) {
    return Icons.storage;
  }
  if (n.contains('nextcloud') || n.contains('owncloud')) return Icons.cloud;
  if (n.contains('homeassistant') || n.contains('hass')) {
    return Icons.home_work_outlined;
  }
  if (n.contains('minecraft')) return Icons.grass;
  if (n.contains('game') ||
      n.contains('xbox') ||
      n.contains('ps4') ||
      n.contains('ps5')) {
    return Icons.sports_esports;
  }
  if (n.contains('torrent') ||
      n.contains('qbit') ||
      n.contains('transmission')) {
    return Icons.download_for_offline;
  }
  if (n.contains('cam') || n.contains('rtsp')) return Icons.videocam_outlined;
  if (n.contains('ftp')) return Icons.folder_shared_outlined;
  if (n.contains('mqtt')) return Icons.podcasts;
  if (n.contains('git')) return Icons.merge;

  // A rule made from a known service gets that kind's glyph.
  for (final t in portTemplates) {
    if (t.name.toLowerCase() != n) continue;
    final k = t.keywords;
    if (k.contains('game')) return Icons.sports_esports;
    if (k.contains('voice')) return Icons.headset_mic_outlined;
    if (k.contains('database')) return Icons.storage;
    if (k.contains('email')) return Icons.mail_outline;
    if (k.contains('vpn')) return Icons.shield_outlined;
    if (k.contains('media')) return Icons.movie_filter_outlined;
    if (k.contains('dashboard') || k.contains('docker')) {
      return Icons.dashboard_outlined;
    }
    break;
  }

  // Port-based fallback: well-known ports.
  switch (externalPort) {
    case 22:
      return Icons.terminal;
    case 21:
      return Icons.folder_shared_outlined;
    case 25:
    case 465:
    case 587:
      return Icons.mail_outline;
    case 80:
    case 8080:
      return Icons.http;
    case 443:
    case 8443:
      return Icons.lock_outline;
    case 53:
      return Icons.dns;
    case 3389:
      return Icons.desktop_windows;
    case 51820:
      return Icons.shield_outlined;
    case 25565:
      return Icons.grass;
  }
  return Icons.public;
}

Color tintForPortForward({required String name, required int externalPort}) {
  final n = name.toLowerCase();
  if (n.contains('vpn') ||
      n.contains('wireguard') ||
      n.contains('ssh') ||
      externalPort == 51820 ||
      externalPort == 22) {
    return AppPalette.online;
  }
  if (n.contains('torrent')) return AppPalette.warn;
  if (n.contains('cam') || n.contains('rtsp')) return AppPalette.danger;
  if (externalPort == 443 || externalPort == 80) return AppPalette.band5;
  return AppPalette.accent;
}

// ─── KeyValue row ───────────────────────────────────────────────────────
//
// Three _kv copies (main 758, 1411; mesh 411) are consolidated here.

class KvRow extends StatelessWidget {
  const KvRow({super.key, required this.label, required this.value, this.labelWidth = 100});
  final String label;
  final String value;
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: labelWidth,
            child: Text(label,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

// ─── Empty slate ────────────────────────────────────────────────────────
//
// Used by DHCP, port-forward, LAN scan, and any list that can be empty.
// Icon + line + optional CTA.

class EmptySlate extends StatelessWidget {
  const EmptySlate({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 56, color: cs.onSurfaceVariant.withValues(alpha: 0.5)),
          const SizedBox(height: 14),
          Text(title,
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(subtitle!,
                style: TextStyle(color: cs.onSurfaceVariant),
                textAlign: TextAlign.center),
          ],
          if (action != null) ...[
            const SizedBox(height: 16),
            action!,
          ],
        ],
      ),
    );
  }
}

// ─── Error card ─────────────────────────────────────────────────────────
//
// Used by Login, Site, WiFi, Mesh. Replaces the four hand-rolled copies.

class ErrorCard extends StatelessWidget {
  const ErrorCard({super.key, required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Card(
        color: cs.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.error_outline, color: cs.onErrorContainer),
                const SizedBox(width: 10),
                Expanded(
                    child: Text('Something didn\'t work',
                        style: TextStyle(
                            color: cs.onErrorContainer,
                            fontWeight: FontWeight.w600))),
              ]),
              const SizedBox(height: 8),
              SelectableText(message,
                  style: TextStyle(color: cs.onErrorContainer, fontSize: 13)),
              if (onRetry != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Destructive confirm dialog ─────────────────────────────────────────
//
// Returns true when the user confirms. All destructive confirmations
// should go through this instead of hand-rolling AlertDialog so the
// title layout and error-tinted button stay uniform. No icon above
// the title — the title + red button already carry enough weight,
// and the extra chrome made every delete dialog feel heavy.

Future<bool> showDestructiveConfirm(
  BuildContext context, {
  required String title,
  required Widget content,
  required String confirmLabel,
}) async {
  final cs = Theme.of(context).colorScheme;
  final r = await showDialog<bool>(
    context: context,
    builder: (dctx) => AlertDialog(
      title: Text(title),
      content: content,
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: cs.error,
            foregroundColor: cs.onError,
          ),
          onPressed: () {
            HapticFeedback.mediumImpact();
            Navigator.pop(dctx, true);
          },
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return r == true;
}

// ─── Freshness indicator ────────────────────────────────────────────────
//
// Short relative label for "last refreshed just now / 5 min ago / 2 h ago".
// Site and Devices both show when their snapshot was taken; before this
// Devices rendered the raw clock time (e.g. "13:25:07") which required
// mental math to read. Keep both screens on one voice.

String relativeAge(DateTime at) {
  final secs = DateTime.now().difference(at).inSeconds;
  if (secs < 60) return 'just now';
  if (secs < 3600) return '${secs ~/ 60} min ago';
  return '${secs ~/ 3600} h ago';
}

/// "Saved copy from 5 min ago"; a copy under a minute old reads
/// "from a moment ago" ("from just now" is not a sentence).
String savedCopyLabel(DateTime at) {
  final age = relativeAge(at);
  return 'Saved copy from ${age == 'just now' ? 'a moment ago' : age}';
}

/// The strip under a screen's title. Screens refresh by pulling down
/// (and by themselves), so there is no refresh button to show that a
/// read is running; the thin bar here does, and its space is kept when
/// idle so the page does not shift. While the screen shows a saved copy
/// ([savedAt] set) one quiet line above the bar says so, the same way
/// on every tab; it goes away when the router's answer lands.
PreferredSizeWidget loadingBar(bool loading, {DateTime? savedAt}) =>
    PreferredSize(
      preferredSize: Size.fromHeight(savedAt == null ? 2 : 28),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (savedAt != null)
          SizedBox(
            height: 26,
            child: Builder(builder: (context) {
              final c = Theme.of(context).colorScheme.onSurfaceVariant;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(children: [
                  Icon(Icons.history, size: 14, color: c),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(savedCopyLabel(savedAt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: c, fontSize: 12)),
                  ),
                ]),
              );
            }),
          ),
        loading
            ? const LinearProgressIndicator(minHeight: 2)
            : const SizedBox(height: 2),
      ]),
    );
