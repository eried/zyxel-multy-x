import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'error_view.dart';
import 'local_cache.dart';
import 'mac_vendor.dart';
import 'main.dart' show PortForwardScreen;
import 'signal_quality.dart';
import 'ui_tokens.dart';
import 'zapi_service.dart';

// Mesh topology view - v3. Each client orbits the mesh node it is
// actually associated with (al-mac in the network-devices RPC), so you
// see which puck is carrying which half of the house. Clients render
// as Material icons picked from the router's own host-type + the
// classifier; palette is muted and single-accent so the view reads as
// infrastructure, not a toy.

class MeshScreen extends StatefulWidget {
  const MeshScreen({super.key, required this.service});
  final ZapiService service;
  @override
  State<MeshScreen> createState() => _MeshScreenState();
}

class _MeshScreenState extends State<MeshScreen> {
  bool _loading = false;
  String? _error;
  SystemState? _system;
  List<MeshNode>? _extenders;
  List<ConnectedDevice>? _devices;
  String _routerAlMac = '';

  // Set when the screen is hydrated from the disk cache and no fresh
  // fetch has landed yet. Drives the "cached · N min ago" badge.
  DateTime? _cachedAt;
  String get _cacheKey => 'mesh:${widget.service.routerJid}';

  // View filters.
  String _query = '';
  bool _hideOffline = true;   // default ON - offline clients clutter the view
  bool _hideWeak = false;     // drop clients with RSSI < 30
  bool _nearOnly = false;     // only clients with RSSI >= 50 (good/strong)
  bool _only5G = false;
  bool _only24 = false;
  bool _onlyEth = false;
  bool _onlyBackhaul = false; // only clients attached to an extender

  // Set by the world when it layouts; used by the "fit" action.
  final GlobalKey<_MeshWorldState> _worldKey = GlobalKey<_MeshWorldState>();

  // The signal legend auto-hides so the mesh canvas is not permanently
  // obscured. Any pointer event (tap, pan, pinch) shows it; a timer
  // fades it back out after a short idle window.
  final ValueNotifier<bool> _legendVisible = ValueNotifier<bool>(true);
  Timer? _legendTimer;

  void _pokeLegend() {
    _legendTimer?.cancel();
    if (!_legendVisible.value) _legendVisible.value = true;
    _legendTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) _legendVisible.value = false;
    });
  }

  @override
  void initState() {
    super.initState();
    _hydrateFromCache();
    _refresh();
    widget.service.reconnected.addListener(_onReconnected);
    // Show on first paint, then let the idle timer fade it out.
    WidgetsBinding.instance.addPostFrameCallback((_) => _pokeLegend());
  }

  void _onReconnected() {
    if (mounted && !_loading) _refresh();
  }

  Future<void> _hydrateFromCache() async {
    final entry = await LocalCache.load(_cacheKey);
    if (!mounted || entry == null) return;
    // Don't overwrite a fresh fetch that landed first.
    if (_devices != null && _cachedAt == null) return;
    try {
      final d = (entry.data as Map).cast<String, dynamic>();
      final sys = SystemState.fromJson(
          (d['system'] as Map).cast<String, dynamic>());
      final ext = [
        for (final e in (d['extenders'] as List? ?? const []))
          if (e is Map) MeshNode.fromJson(e.cast<String, dynamic>())
      ];
      final devs = [
        for (final e in (d['devices'] as List? ?? const []))
          if (e is Map) ConnectedDevice.fromJson(e.cast<String, dynamic>())
      ];
      setState(() {
        _system = sys;
        _extenders = ext;
        _devices = devs;
        _routerAlMac = d['routerAlMac']?.toString() ?? '';
        _cachedAt = entry.at;
      });
    } catch (_) {
      // Shape drift between versions — ignore, fresh fetch will replace.
    }
  }

  @override
  void dispose() {
    widget.service.reconnected.removeListener(_onReconnected);
    _legendTimer?.cancel();
    _legendVisible.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    // Soft refresh: keep whatever is already on screen and just mark
    // loading. Only the first-ever load shows the full-screen spinner.
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // System first (fast + unblocks the UI), then extenders and devices
      // SERIALLY. Future.wait on the latter two triggers a SASL
      // <not-authorized/> from the Zyxel XMPP broker because the same user
      // auths twice in parallel and the second auth kills the first - the
      // Site screen has the same note at its own refresh. The topology
      // join (al-mac bucketing, mesh-unit dedupe from the client list)
      // needs both lists together so they are only flushed into state
      // once both calls have returned.
      final sys = await widget.service.fetchSystemState();
      if (!mounted) return;
      setState(() => _system = sys);

      final extModels =
          await widget.service.fetchExtenders(mainRouterModel: sys.model);
      if (!mounted) return;
      var devs = await widget.service.fetchNetworkDevices();
      if (!mounted) return;
      // Which WiFi clients sit on the main unit itself. A failure only
      // costs the grouping, so it is not an error.
      var mainStations = const <String>{};
      try {
        mainStations = await widget.service.fetchMainUnitStations();
      } catch (_) {}
      if (!mounted) return;

      // Topology recovery:
      //   (1) The support-extender RPC reports how many extenders
      //       exist and their model names. Show one puck per entry.
      //   (2) The YANG schema has no role field per device, so we
      //       recover WHICH clients are on each puck by bucketing on
      //       al-mac: every client's al-mac is the AL-MAC of the mesh
      //       node it associates with. Only online clients contribute
      //       to the bucket (offline ones have stale al-mac).
      final onlineForBuckets = devs.where((d) => d.online);
      final byAl = <String, int>{};
      for (final d in onlineForBuckets) {
        final a = d.alMac.toLowerCase();
        if (a.isEmpty) continue;
        byAl[a] = (byAl[a] ?? 0) + 1;
      }
      final sortedBuckets = byAl.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final routerAlMac = sortedBuckets.isNotEmpty ? sortedBuckets.first.key : '';
      final extenderAlMacs = [
        for (var i = 1; i < sortedBuckets.length; i++) sortedBuckets[i].key,
      ];

      final ext = <MeshNode>[
        for (var i = 0; i < extModels.length; i++)
          MeshNode(
            model: extModels[i].model,
            mac: i < extenderAlMacs.length ? extenderAlMacs[i] : '',
            backhaulRssi: extModels[i].backhaulRssi,
          ),
      ];

      // This firmware leaves al-mac empty, so with a single extender
      // its clients are the online WiFi ones the main unit does not
      // list as its own stations.
      if (ext.length == 1 && byAl.isEmpty) {
        var mac = ext.first.mac;
        if (mac.isEmpty) {
          for (final d in devs) {
            if (d.isMeshUnit) mac = d.mac.toLowerCase();
          }
        }
        if (mac.isEmpty) mac = 'extender';
        ext[0] = MeshNode(
            model: ext.first.model,
            mac: mac,
            backhaulRssi: ext.first.backhaulRssi);
        devs = assignToExtender(devs, mainStations, mac);
      }

      // Mesh units can also appear in network-devices (as "Repeater"
      // or a Zyxel entry). Hide those from the client list to avoid
      // drawing them twice. Keep offline clients here - the filter
      // chip decides whether to show them.
      final meshMacs = {
        routerAlMac,
        ...extenderAlMacs,
        ...ext.map((e) => e.mac.toLowerCase()),
      };
      final clients = devs
          .where((d) =>
              !d.isMeshUnit && !meshMacs.contains(d.mac.toLowerCase()))
          .toList();

      if (!mounted) return;
      setState(() {
        _extenders = ext;
        _devices = clients;
        _routerAlMac = routerAlMac;
        _cachedAt = null;
      });
      // Persist the just-landed snapshot so the next cold open paints
      // instantly. Any failure is swallowed by LocalCache.save itself.
      // ignore: discarded_futures
      LocalCache.save(_cacheKey, {
        'system': sys.toJson(),
        'extenders': [for (final e in ext) e.toJson()],
        'devices': [for (final d in clients) d.toJson()],
        'routerAlMac': routerAlMac,
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<ConnectedDevice> _filteredDevices() {
    final src = _devices ?? const <ConnectedDevice>[];
    final q = _query.trim().toLowerCase();
    return src.where((d) {
      if (_hideOffline && !d.online) return false;
      // Ethernet clients have no RSSI; let them through unconditionally.
      // Unknown-RSSI wireless clients ALSO stay visible, because
      // "unknown" usually means the router didn't report — not that the
      // link is weak. Only hide clients that actually reported a
      // below-weak reading.
      if (_hideWeak &&
          !d.ethernet &&
          d.rssi != null &&
          signalBandFor(d.rssi) == SignalBand.offline) {
        return false;
      }
      // "Near only": keep only clients whose signal is good or strong,
      // or whose link is ethernet. Wireless clients with no RSSI are
      // treated as unknown and hidden - "near" is a strict filter.
      if (_nearOnly && !d.ethernet) {
        if (d.rssi == null) return false;
        final b = signalBandFor(d.rssi);
        if (b != SignalBand.strong && b != SignalBand.good) return false;
      }
      if (_only5G && !(d.is5G && !d.ethernet)) return false;
      if (_only24 && !(!d.is5G && !d.ethernet)) return false;
      if (_onlyEth && !d.ethernet) return false;
      if (_onlyBackhaul &&
          d.alMac.toLowerCase() == _routerAlMac &&
          _routerAlMac.isNotEmpty) {
        return false;
      }
      if (q.isEmpty) return true;
      final hay = '${d.displayName} ${d.hostName} ${d.mac} ${d.ipv4} '
              '${d.manufacturer} ${d.hostType} ${d.osType}'
          .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  // "Active" means anything that differs from the default (which hides
  // offline). The dot on the Filters icon tracks this.
  bool get _anyFilterActive =>
      _query.isNotEmpty ||
      !_hideOffline ||
      _hideWeak ||
      _nearOnly ||
      _only5G ||
      _only24 ||
      _onlyEth ||
      _onlyBackhaul;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final palette = _MeshPalette.of(context);
    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        surfaceTintColor: Colors.transparent,
        title: Row(children: [
          const Text('Mesh'),
          if (_cachedAt != null) ...[
            const SizedBox(width: 10),
            Text(
              'cached · ${relativeAge(_cachedAt!)}',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.label,
                  ),
            ),
          ],
        ]),
        actions: [
          IconButton(
            tooltip: 'Fit to view',
            onPressed: () => _worldKey.currentState?.fitAll(),
            icon: const Icon(Icons.fit_screen),
          ),
          IconButton(
            tooltip: 'Filters',
            onPressed: _openFilters,
            icon: Stack(clipBehavior: Clip.none, children: [
              const Icon(Icons.tune),
              if (_anyFilterActive)
                Positioned(
                  right: -2, top: -2,
                  child: Container(
                    width: 8, height: 8,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ]),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: (_error != null && _devices == null)
          ? RouterErrorView(error: _error!, onRetry: _refresh)
          : _system == null
              ? const Center(child: CircularProgressIndicator())
              : Stack(
                  children: [
                    // Any pointer activity on the canvas reveals the
                    // legend; Listener fires before children so the
                    // world's own gestures still work.
                    Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (_) => _pokeLegend(),
                      onPointerMove: (_) => _pokeLegend(),
                      child: _MeshWorld(
                        key: _worldKey,
                        layoutKey: 'meshlayout:${widget.service.routerJid}',
                        system: _system!,
                        extenders: _extenders ?? const [],
                        devices: _filteredDevices(),
                        onTapNode: _openSheet,
                      ),
                    ),
                    Positioned(
                      left: 12, right: 12, bottom: 12,
                      child: _SignalLegend(visible: _legendVisible),
                    ),
                  ],
                ),
    );
  }

  void _openFilters() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              left: 16, right: 16, top: 4,
              bottom: 16 + MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Mesh filters',
                    style: Theme.of(ctx).textTheme.titleMedium),
                const SizedBox(height: 12),
                TextField(
                  autofocus: false,
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 20),
                    hintText: 'Name, IP, MAC, vendor…',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  controller: TextEditingController(text: _query)
                    ..selection = TextSelection.collapsed(offset: _query.length),
                  onChanged: (v) {
                    setSheet(() {});
                    setState(() => _query = v);
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _filterChip('Hide offline', _hideOffline, (v) {
                      setSheet(() => _hideOffline = v);
                      setState(() => _hideOffline = v);
                    }),
                    _filterChip('Near only (>=50%)', _nearOnly, (v) {
                      setSheet(() => _nearOnly = v);
                      setState(() => _nearOnly = v);
                    }),
                    _filterChip('Hide very weak (<30%)', _hideWeak, (v) {
                      setSheet(() => _hideWeak = v);
                      setState(() => _hideWeak = v);
                    }),
                    _filterChip('5 GHz', _only5G, (v) {
                      setSheet(() {
                        _only5G = v;
                        if (v) {
                          _only24 = false;
                          _onlyEth = false;
                        }
                      });
                      setState(() {});
                    }),
                    _filterChip('2.4 GHz', _only24, (v) {
                      setSheet(() {
                        _only24 = v;
                        if (v) {
                          _only5G = false;
                          _onlyEth = false;
                        }
                      });
                      setState(() {});
                    }),
                    _filterChip('Ethernet', _onlyEth, (v) {
                      setSheet(() {
                        _onlyEth = v;
                        if (v) {
                          _only5G = false;
                          _only24 = false;
                        }
                      });
                      setState(() {});
                    }),
                    _filterChip('Backhaul only', _onlyBackhaul, (v) {
                      setSheet(() => _onlyBackhaul = v);
                      setState(() => _onlyBackhaul = v);
                    }),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Drag a device or a mesh unit to arrange the map. '
                  'Long-press one to send it back, or the main router to '
                  'undo every move.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  TextButton.icon(
                    onPressed: _anyFilterActive
                        ? () {
                            setSheet(() {
                              _query = '';
                              _hideOffline = true; // reset = default on
                              _hideWeak = false;
                              _nearOnly = false;
                              _only5G = false;
                              _only24 = false;
                              _onlyEth = false;
                              _onlyBackhaul = false;
                            });
                            setState(() {});
                          }
                        : null,
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('Reset'),
                  ),
                  const Spacer(),
                  FilledButton.tonal(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Done'),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _filterChip(String label, bool selected, ValueChanged<bool> on) =>
      FilterChip(
        label: Text(label),
        selected: selected,
        onSelected: on,
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );

  Future<void> _openSheet(_Node n) async {
    final theme = Theme.of(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                width: 44, height: 44,
                decoration: BoxDecoration(
                  color: n.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Icon(n.icon, color: n.accent, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(n.label,
                        style: theme.textTheme.titleLarge,
                        overflow: TextOverflow.ellipsis),
                    Text(n.sublabel,
                        style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 12),
            if (n.kind == _Kind.router) ...[
              _kv('Model', _system?.model ?? ''),
              _kv('Firmware', _system?.firmware ?? ''),
              _kv('Serial', _system?.serial ?? ''),
              _kv('Uptime', _system?.uptimeHuman ?? ''),
              _kv('CPU · memory',
                  '${_system?.cpuPercent}% · ${_system?.memPercent}%'),
            ] else if (n.kind == _Kind.extender) ...[
              _kv('Role', 'Mesh extender'),
              _kv('Model', n.label),
              if (n.rssi != null) _kv('Backhaul', '${n.rssi}%'),
            ] else ...[
              _kv('Type', labelForKind(n.devKind)),
              _kv('Vendor', n.vendor.isEmpty ? '-' : n.vendor),
              _kv('IP', n.ip),
              _kv('MAC', n.mac),
              _kv('Via', n.uplinkLabel.isEmpty ? '-' : n.uplinkLabel),
              if (n.viaBackhaul)
                _kv('Backhaul',
                    n.backhaulRssi != null ? '${n.backhaulRssi}%' : 'unknown'),
              _kv('Band',
                  n.wired ? 'Ethernet' : (n.is5G ? '5 GHz' : '2.4 GHz')),
              if (n.rssi != null) _kv('Signal', '${n.rssi}%'),
              if (n.ip.isNotEmpty) ...[
                const Divider(height: 20),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.swap_horiz),
                  title: const Text('Open a port to this device'),
                  subtitle: Text('New port forward to ${n.ip}'),
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => PortForwardScreen(
                            service: widget.service, newRuleForIp: n.ip)));
                  },
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        SizedBox(
            width: 100,
            child: Text(k,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13))),
        Expanded(child: SelectableText(v.isEmpty ? '-' : v)),
      ]),
    );
  }
}

// ───── Palette ──────────────────────────────────────────────────────────────

/// Mesh canvas palette. "Paper, inverted (both themes)": light mode is an
/// off-white sheet with deep text; dark mode inverts the sheet to deep
/// slate while keeping the brand accents close to their light-mode hues
/// (just the one shade of lift so they still read on a near-black field).
/// Pick with `_MeshPalette.of(context)`. The brand accents stay static —
/// they identify the hardware, not the mood.
class _MeshPalette {
  const _MeshPalette._({
    required this.canvas,
    required this.canvasHighlight,
    required this.surface,
    required this.label,
    required this.labelStrong,
    required this.muted,
    required this.clientBorder,
  });

  final Color canvas;
  final Color canvasHighlight; // centre of the soft radial gradient
  final Color surface;
  final Color label;
  final Color labelStrong; // darker than `label` for primary readouts
  final Color muted;
  final Color clientBorder;

  // Brand accents (same in both themes — identify the hardware).
  static const router = Color(0xFF4F46E5);   // indigo-600
  static const extender = Color(0xFF818CF8); // indigo-400
  static const band5 = Color(0xFF2563EB);    // blue-600
  static const band24 = Color(0xFF64748B);   // slate-500
  static const bandEth = Color(0xFF334155);  // slate-700
  static const online = Color(0xFF22C55E);   // emerald-500

  static const _light = _MeshPalette._(
    canvas: Color(0xFFF5F6FA),
    canvasHighlight: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    label: Color(0xFF475569),       // slate-600
    labelStrong: Color(0xFF1F2937), // slate-800
    muted: Color(0xFF94A3B8),       // slate-400
    clientBorder: Color(0xFFCBD5E1),
  );

  static const _dark = _MeshPalette._(
    canvas: Color(0xFF0B1220),          // near-black slate
    canvasHighlight: Color(0xFF1F2A44), // lifts the centre of the gradient
    surface: Color(0xFF1E293B),         // slate-800
    label: Color(0xFFCBD5E1),           // slate-300
    labelStrong: Color(0xFFF1F5F9),     // slate-100
    muted: Color(0xFF64748B),           // slate-500
    clientBorder: Color(0xFF334155),
  );

  static _MeshPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? _dark : _light;
}

// ───── Node model ──────────────────────────────────────────────────────────

enum _Kind { router, extender, wired, wireless }

class _Node {
  _Node({
    required this.id,
    required this.kind,
    required this.label,
    required this.sublabel,
    required this.accent,
    required this.icon,
    required this.radius,
    required this.targetAngle,
    required this.targetDist,
    required this.pos,
    required this.orbitCenterId,
    this.rssi,
    this.wired = false,
    this.is5G = false,
    this.ip = '',
    this.mac = '',
    this.vendor = '',
    this.devKind = DeviceKind.unknown,
    this.uplinkLabel = '',
    this.viaBackhaul = false,
    this.backhaulRssi,
  })  : homeAngle = targetAngle,
        homeDist = targetDist;
  final String id;
  final _Kind kind;
  final String label;
  final String sublabel;
  final Color accent;
  final IconData icon;
  final double radius;
  double targetAngle;      // from orbit center
  double targetDist;       // from orbit center
  Offset pos;
  Offset vel = Offset.zero;
  bool pinned = false;
  /// The user dropped this node somewhere; it stays there instead of
  /// drifting back to its computed spot. Long-press releases it.
  bool anchored = false;
  /// Computed spot, kept so a long-press can send the node back.
  double homeAngle;
  double homeDist;
  final int? rssi;
  final bool wired;
  final bool is5G;
  final String ip;
  final String mac;
  final String vendor;
  final DeviceKind devKind;
  final String uplinkLabel;
  /// ID of the mesh node this client orbits. Router for clients
  /// attached to the main unit; extender id for the extender's clients;
  /// 'router' for the extenders themselves.
  final String orbitCenterId;
  /// True when traffic traverses backhaul (the client's uplink is an
  /// extender, not the main router). End-to-end quality depends on both
  /// the client-to-extender link AND the extender-to-router backhaul.
  final bool viaBackhaul;
  /// Backhaul RSSI of this client's uplink extender, when viaBackhaul.
  final int? backhaulRssi;
}

class _Ring {
  const _Ring(this.centerId, this.radius, this.label);
  final String centerId;
  final double radius;
  final String label;
}

class _MeshWorld extends StatefulWidget {
  const _MeshWorld({
    super.key,
    required this.layoutKey,
    required this.system,
    required this.extenders,
    required this.devices,
    required this.onTapNode,
  });
  /// Where this router's hand-made arrangement is remembered.
  final String layoutKey;
  final SystemState system;
  final List<MeshNode> extenders;
  final List<ConnectedDevice> devices;
  final void Function(_Node) onTapNode;
  @override
  State<_MeshWorld> createState() => _MeshWorldState();
}

class _MeshWorldState extends State<_MeshWorld>
    with SingleTickerProviderStateMixin {
  late List<_Node> _nodes;
  Size _size = Size.zero;
  late final Ticker _ticker;
  double _phase = 0;
  Duration _lastTick = Duration.zero;

  // Lookup for orbit centers by id (so _step is O(n) not O(n²)).
  final Map<String, _Node> _byId = {};

  _Node? _dragNode;
  double _zoom = 1.0;
  double _startZoom = 1.0;
  Offset _pan = Offset.zero;
  Offset _startPan = Offset.zero;
  Offset _startFocal = Offset.zero;
  bool _pinching = false;

  @override
  void initState() {
    super.initState();
    _nodes = [];
    _ticker = createTicker(_onTick)..start();
    _loadLayout();
  }

  // ───── Remembered arrangement ────────────────────────────────────────
  //
  // node id -> [angle, distance] from its uplink for a node the user
  // placed; 'router' -> [dx, dy] from the middle of the canvas. Devices
  // that are filtered out or offline keep their entry for when they
  // come back.
  final Map<String, List<double>> _saved = {};

  Future<void> _loadLayout() async {
    final entry = await LocalCache.load(widget.layoutKey, always: true);
    if (!mounted || entry == null || entry.data is! Map) return;
    (entry.data as Map).forEach((k, v) {
      if (v is List && v.length == 2 && v.every((e) => e is num)) {
        _saved['$k'] = [for (final e in v) (e as num).toDouble()];
      }
    });
    if (_saved.isEmpty) return;
    setState(() => _applySaved(_nodes));
  }

  void _saveLayout() {
    for (final n in _nodes) {
      if (n.kind == _Kind.router) {
        final off = n.pos - _home;
        if (off.distance < 1) {
          _saved.remove(n.id);
        } else {
          _saved[n.id] = [off.dx, off.dy];
        }
      } else if (n.anchored) {
        _saved[n.id] = [n.targetAngle, n.targetDist];
      } else {
        _saved.remove(n.id);
      }
    }
    // ignore: discarded_futures
    LocalCache.save(widget.layoutKey, _saved, always: true);
  }

  Offset get _home => Offset(_size.width / 2, _size.height * 0.5);

  /// Puts [fresh] nodes where the user last left them. Units first, so
  /// the devices hanging off them land around the right spot.
  void _applySaved(List<_Node> fresh) {
    if (_saved.isEmpty || fresh.isEmpty) return;
    void shiftClients(_Node unit, Offset delta) {
      for (final o in _nodes) {
        if (o.orbitCenterId == unit.id && !_isUnit(o)) o.pos += delta;
      }
    }

    for (final n in fresh.where((n) => n.kind == _Kind.router)) {
      final v = _saved[n.id];
      if (v == null) continue;
      final to = _home + Offset(v[0], v[1]);
      shiftClients(n, to - n.pos);
      n.pos = to;
    }
    for (final n in fresh.where((n) => n.kind == _Kind.extender)) {
      final v = _saved[n.id];
      final c = _byId[n.orbitCenterId];
      if (v == null || c == null) continue;
      n.targetAngle = v[0];
      n.targetDist = v[1];
      n.anchored = true;
      final to = c.pos + Offset(math.cos(v[0]), math.sin(v[0])) * v[1];
      shiftClients(n, to - n.pos);
      n.pos = to;
    }
    for (final n in fresh.where((n) => !_isUnit(n))) {
      final v = _saved[n.id];
      final c = _byId[n.orbitCenterId];
      if (v == null || c == null) continue;
      n.targetAngle = v[0];
      n.anchored = true;
      n.pos = c.pos +
          Offset(math.cos(v[0]), math.sin(v[0])) * n.targetDist;
    }
  }

  @override
  void didUpdateWidget(covariant _MeshWorld old) {
    super.didUpdateWidget(old);
    final sig = _signature();
    if (sig != _lastSignature) {
      _lastSignature = sig;
      _rebuildNodes();
    }
  }

  String _lastSignature = '';

  // Changes whenever the set of nodes, their uplink or their signal does.
  String _signature() => [
        for (final e in widget.extenders) 'e${e.mac}:${e.backhaulRssi}',
        for (final d in widget.devices)
          '${d.mac}:${d.rssi}:${d.alMac}:${d.ethernet}:${d.is5G}',
      ].join('|');

  // Guide rings drawn behind the nodes: (orbit center id, radius, label).
  List<_Ring> _rings = const [];

  // Signal percent -> distance from the uplink. Linear, so the guide
  // rings are evenly spaced and distance reads directly as signal.
  static double _distFor(num signal, double baseR, double outerR) =>
      baseR + (100 - signal.clamp(0, 100)) / 100 * (outerR - baseR);

  // Stable 0..1 value per device, so a device keeps its direction from
  // the uplink no matter which other devices are shown or filtered out.
  static double _unitHash(String s) {
    var h = 0x811c9dc5;
    for (final c in s.toLowerCase().codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return (h & 0xffffff) / 0x1000000;
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _onTick(Duration d) {
    final dtMs = (_lastTick == Duration.zero
            ? 16
            : (d - _lastTick).inMilliseconds)
        .clamp(1, 32);
    _lastTick = d;
    _phase = d.inMilliseconds / 1500;
    if (_size != Size.zero) _step(dtMs / 1000.0);
    setState(() {});
  }

  // ───── Scene build ───────────────────────────────────────────────────

  void _rebuildNodes() {
    if (_size == Size.zero) return;
    final center = Offset(_size.width / 2, _size.height * 0.5);
    final minSide = math.min(_size.width, _size.height);

    final nodes = <_Node>[];

    final router = _Node(
      id: 'router',
      kind: _Kind.router,
      label: widget.system.model.isEmpty ? 'Router' : widget.system.model,
      sublabel: 'Main unit',
      accent: _MeshPalette.router,
      icon: Icons.router,
      radius: 36,
      targetAngle: 0,
      targetDist: 0,
      pos: center,
      orbitCenterId: '',
    );
    nodes.add(router);

    // Same scale for every uplink: 100% signal sits on the inner ring,
    // 0% on the outer one. The world is larger than the screen on
    // purpose; pan, pinch or use "fit" to see the weak end.
    final baseR = minSide * 0.22;
    final outerR = minSide * 0.90;
    final rings = <_Ring>[];
    void addRings(String centerId) {
      for (final pct in const [75, 50, 25]) {
        rings.add(_Ring(centerId, _distFor(pct, baseR, outerR), '$pct%'));
      }
    }

    addRings(router.id);

    // Extenders sit at their backhaul signal on that scale, pushed out
    // by a fixed margin so their own clients have room.
    final extNodes = <_Node>[];
    for (var i = 0; i < widget.extenders.length; i++) {
      final e = widget.extenders[i];
      final rssi = (e.backhaulRssi ?? 70).clamp(10, 100);
      final r = _distFor(rssi, baseR, outerR) + minSide * 0.35;
      final a = widget.extenders.length == 1
          ? -math.pi / 2  // directly above the router
          : (-math.pi / 2 + i * 2 * math.pi / widget.extenders.length);
      final n = _Node(
        id: 'ext:${e.mac.isEmpty ? i : e.mac}',
        kind: _Kind.extender,
        label: e.model,
        sublabel: 'Extender · backhaul $rssi%',
        accent: _MeshPalette.extender,
        icon: Icons.hub,
        radius: 28,
        rssi: rssi,
        targetAngle: a,
        targetDist: r,
        pos: center + Offset(math.cos(a) * r, math.sin(a) * r),
        orbitCenterId: router.id,
      );
      nodes.add(n);
      extNodes.add(n);
    }

    // Group clients by the mesh node they are attached to. al-mac on
    // the client matches the mesh unit's mac when the client associates
    // through an extender. Normalize both sides (strip separators and
    // lowercase) so a mixed-case or colon/dash mismatch doesn't drop
    // everyone onto the main unit.
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^0-9a-f]'), '');
    final extendersByMac = <String, _Node>{};
    for (var i = 0; i < widget.extenders.length; i++) {
      final mac = norm(widget.extenders[i].mac);
      if (mac.isNotEmpty && i < extNodes.length) {
        extendersByMac[mac] = extNodes[i];
      }
    }

    final ringed = <String>{router.id};
    for (final d in widget.devices) {
      final centerNode = extendersByMac[norm(d.alMac)] ?? router;
      // Rings only around units that have clients to read against them.
      if (ringed.add(centerNode.id)) addRings(centerNode.id);
      final isRouter = identical(centerNode, router);
      // Direction: fixed per device (hash of its MAC). Router clients
      // may sit anywhere around it; an extender's clients keep to the
      // side facing away from the router so the two groups stay apart.
      final h = _unitHash(d.mac);
      double angle;
      if (isRouter) {
        angle = -math.pi + h * 2 * math.pi;
      } else {
        final away = math.atan2(
            centerNode.pos.dy - center.dy, centerNode.pos.dx - center.dx);
        angle = away + (h - 0.5) * math.pi * 1.3;
      }
      // Distance: signal only. Wired clients have no signal, so they
      // sit just inside the 100% ring.
      final r = d.ethernet
          ? baseR * 0.8
          : _distFor(d.rssi ?? 50, baseR, outerR);
      final accent = d.ethernet
          ? _MeshPalette.bandEth
          : (d.is5G ? _MeshPalette.band5 : _MeshPalette.band24);
      nodes.add(_mkClient(
          d, centerNode, angle, r, accent, !d.ethernet && d.is5G));
    }

    // Nodes that were already on screen stay where they are, so a
    // filter or refresh does not reshuffle the picture.
    final fresh = <_Node>[];
    for (final n in nodes) {
      final was = _byId[n.id];
      if (was == null) fresh.add(n);
      if (was != null && was.orbitCenterId == n.orbitCenterId) {
        n.homeAngle = n.targetAngle;
        n.homeDist = n.targetDist;
        n.pos = was.pos;
        n.anchored = was.anchored;
        if (n.anchored) {
          n.targetAngle = was.targetAngle;
          // A mesh unit also keeps the distance it was dropped at; a
          // client's distance always follows its signal.
          if (n.kind == _Kind.extender) n.targetDist = was.targetDist;
        }
      }
    }

    _rings = rings;
    _nodes = nodes;
    _byId
      ..clear()
      ..addEntries(_nodes.map((n) => MapEntry(n.id, n)));
    _applySaved(fresh);
  }

  _Node _mkClient(ConnectedDevice c, _Node centerNode, double angle,
      double r, Color accent, bool is5G) {
    final info = classifyDevice(
      hostType: c.hostType,
      osType: c.osType,
      manufacturer: c.manufacturer,
      mac: c.mac,
      hostName: c.hostName,
      displayName: c.displayName,
    );
    final named = c.displayName.isNotEmpty &&
        c.displayName != c.mac &&
        c.displayName != c.ipv4 &&
        c.displayName != '*';
    final primary =
        named ? c.displayName : (info.vendor.isEmpty ? labelForKind(info.kind) : info.vendor);
    final viaBackhaul = centerNode.kind == _Kind.extender;
    final backhaulRssi = viaBackhaul ? centerNode.rssi : null;
    final secondary = [
      labelForKind(info.kind),
      if (c.ethernet) 'Ethernet' else (is5G ? '5 GHz' : '2.4 GHz'),
      if (c.rssi != null && !c.ethernet) '${c.rssi}%',
      if (viaBackhaul)
        'via ${centerNode.label}${backhaulRssi != null ? ' · bh $backhaulRssi%' : ''}',
    ].where((s) => s.isNotEmpty).join(' · ');

    return _Node(
      id: c.mac,
      kind: c.ethernet ? _Kind.wired : _Kind.wireless,
      label: primary,
      sublabel: secondary,
      accent: accent,
      icon: iconForKind(info.kind),
      radius: 20,
      rssi: c.rssi,
      wired: c.ethernet,
      is5G: !c.ethernet && c.is5G,
      ip: c.ipv4,
      mac: c.mac,
      vendor: info.vendor,
      devKind: info.kind,
      uplinkLabel: centerNode.label,
      viaBackhaul: viaBackhaul,
      backhaulRssi: backhaulRssi,
      targetAngle: angle,
      targetDist: r,
      pos: centerNode.pos + Offset(math.cos(angle) * r, math.sin(angle) * r),
      orbitCenterId: centerNode.id,
    );
  }

  // ───── Physics step ───────────────────────────────────────────────────

  void _step(double dt) {
    for (final n in _nodes) {
      if (n.kind == _Kind.router) continue;
      if (n.pinned) continue;

      final center = _byId[n.orbitCenterId]?.pos ?? _nodes.first.pos;
      final delta = n.pos - center;
      final dist = delta.distance.clamp(0.1, 10000.0).toDouble();
      final angle = math.atan2(delta.dy, delta.dx);

      final outward = delta / dist;
      final radialErr = n.targetDist - dist;
      final radialForce = outward * radialErr * 14.0;

      final angleErr = _wrapAngle(n.targetAngle - angle);
      final tangent = Offset(-delta.dy / dist, delta.dx / dist);
      // Weak pull back to the device's own direction; neighbours
      // pushing sideways win, so crowded rings spread along the ring.
      // A node the user placed pulls harder, so it stays put.
      final angularForce =
          tangent * angleErr * dist * (n.anchored ? 6.0 : 0.8);

      // Pairwise repulsion - clients get a wide bubble that includes
      // room for the caption underneath, and an even wider one around
      // mesh units. Settles in ~1 s with 200.0 push strength.
      // Collision radius bakes in the label footprint (~95px wide, ~30px
      // tall) so captions have room to breathe. Without this, icons do
      // not overlap but captions overwrite each other.
      Offset repel = Offset.zero;
      for (final o in _nodes) {
        if (identical(o, n)) continue;
        final dd = n.pos - o.pos;
        final d2 = dd.distanceSquared;
        final otherIsUnit =
            o.kind == _Kind.router || o.kind == _Kind.extender;
        // A node the user placed holds its ground: loose clients make
        // room for it, not the other way round.
        if (n.anchored && !otherIsUnit && !o.anchored) continue;
        // Mesh units are the landmarks: devices make room for them.
        if (n.kind == _Kind.extender && !otherIsUnit) continue;
        // 3.2 for client-client gives ~128px gap between icon centers
        // (icon 40 + 80 caption column + 8 breathing room). 2.3 for
        // unit neighbours keeps mesh units well clear.
        final minD = (n.radius + o.radius) * (otherIsUnit ? 2.3 : 3.0);
        if (d2 < minD * minD && d2 > 0.01) {
          final d = math.sqrt(d2);
          repel += (dd / d) * (minD - d) * 200.0;
        }
      }

      final force = radialForce + angularForce + repel;
      n.vel = (n.vel + force * dt) * 0.72;
      var step = n.vel * dt;
      final maxStep = n.radius * 1.5;
      if (step.distance > maxStep) {
        step = step / step.distance * maxStep;
      }
      n.pos += step;

      // Distance is the signal reading: neighbours may nudge a node
      // sideways along its ring, but only a few pixels in or out.
      final rel = n.pos - center;
      final d = rel.distance;
      if (d > 0.1) {
        final tol = n.kind == _Kind.extender ? 0.0 : _radialSlack;
        final clamped = d.clamp(n.targetDist - tol, n.targetDist + tol);
        if (clamped != d) n.pos = center + rel / d * clamped.toDouble();
      }
    }
    for (final n in _nodes) {
      if (n.pinned) n.vel = Offset.zero;
    }
  }

  // How far a client may sit off its signal ring to make room for a
  // neighbour's caption. About one ring-label step is 5% of signal.
  static const double _radialSlack = 34;

  static double _wrapAngle(double a) {
    while (a > math.pi) {
      a -= 2 * math.pi;
    }
    while (a < -math.pi) {
      a += 2 * math.pi;
    }
    return a;
  }

  // ───── Gestures ──────────────────────────────────────────────────────

  Offset _screenToWorld(Offset s) => (s - _pan) / _zoom;

  _Node? _hitTest(Offset w) {
    for (final n in _nodes.reversed) {
      final r = n.radius * 1.3;
      if ((n.pos - w).distanceSquared < r * r) return n;
    }
    return null;
  }

  void _onScaleStart(ScaleStartDetails d) {
    _startZoom = _zoom;
    _startPan = _pan;
    _startFocal = d.localFocalPoint;
    _pinching = false;
    _dragMoved = false;
    final hit = _hitTest(_screenToWorld(d.localFocalPoint));
    _dragNode = hit;
    if (hit != null) hit.pinned = true;
  }

  bool _dragMoved = false;

  bool _isUnit(_Node n) => n.kind == _Kind.router || n.kind == _Kind.extender;

  /// Where a node sits relative to the unit it hangs off.
  void _retarget(_Node n) {
    final c = _byId[n.orbitCenterId];
    if (c == null) return;
    final rel = n.pos - c.pos;
    n.targetAngle = math.atan2(rel.dy, rel.dx);
    if (n.kind == _Kind.extender) n.targetDist = rel.distance;
  }

  /// Moves a dragged node to world point [w].
  ///
  /// A client slides around its uplink but keeps its distance, since
  /// distance is its signal. A mesh unit goes anywhere and carries its
  /// own clients along; other units stay where they are.
  void _dragTo(_Node n, Offset w) {
    if (!_isUnit(n)) {
      final c = _byId[n.orbitCenterId]?.pos ?? _nodes.first.pos;
      final rel = w - c;
      final d = rel.distance;
      if (d < 0.1) return;
      n.pos = c + rel / d * n.targetDist;
      n.vel = Offset.zero;
      return;
    }
    final delta = w - n.pos;
    n.pos = w;
    for (final o in _nodes) {
      if (o.orbitCenterId != n.id) continue;
      if (_isUnit(o)) {
        _retarget(o); // stays put; only its bearing from n changes
        o.anchored = true;
      } else {
        o.pos += delta;
      }
    }
    if (n.kind == _Kind.extender) _retarget(n);
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount >= 2) {
      _pinching = true;
      _dropDrag();
      final newZoom = (_startZoom * d.scale).clamp(0.6, 2.2);
      final focalWorld = (_startFocal - _startPan) / _startZoom;
      final newPan = d.localFocalPoint - focalWorld * newZoom;
      setState(() {
        _zoom = newZoom;
        _pan = newPan;
      });
      return;
    }
    if (_pinching) return;
    final n = _dragNode;
    if (n != null) {
      // A finger resting on a node is a tap, not a move.
      if (!_dragMoved &&
          (d.localFocalPoint - _startFocal).distance < 6) {
        return;
      }
      _dragMoved = true;
      _dragTo(n, _screenToWorld(d.localFocalPoint));
    } else {
      setState(() => _pan = _startPan + (d.localFocalPoint - _startFocal));
    }
  }

  void _dropDrag() {
    final n = _dragNode;
    if (n == null) return;
    n.pinned = false;
    if (_dragMoved && n.kind != _Kind.router) {
      _retarget(n);
      n.anchored = true;
    }
    _dragNode = null;
    if (_dragMoved) _saveLayout();
  }

  void _onScaleEnd(ScaleEndDetails _) {
    _dropDrag();
    _pinching = false;
  }

  /// Long-press on the main router: undo every move.
  void _resetLayout() {
    setState(() {
      final router = _nodes.first;
      final home = _home;
      final delta = home - router.pos;
      router.pos = home;
      for (final n in _nodes.skip(1)) {
        n.anchored = false;
        n.targetAngle = n.homeAngle;
        n.targetDist = n.homeDist;
        if (n.orbitCenterId == router.id && !_isUnit(n)) n.pos += delta;
      }
      // Units jump straight home with their devices; left to the
      // physics they would crawl back through the crowd.
      for (final n in _nodes.where((n) => n.kind == _Kind.extender)) {
        final c = _byId[n.orbitCenterId] ?? router;
        final to = c.pos +
            Offset(math.cos(n.homeAngle), math.sin(n.homeAngle)) * n.homeDist;
        final d = to - n.pos;
        n.pos = to;
        for (final o in _nodes) {
          if (o.orbitCenterId == n.id) o.pos += d;
        }
      }
    });
    _saved.clear();
    _saveLayout();
  }

  /// Long-press: send a node the user placed back to its computed spot,
  /// or hold one where it is now.
  void _toggleAnchor(_Node n) {
    if (n.kind == _Kind.router) return _resetLayout();
    setState(() {
      if (n.anchored) {
        n.anchored = false;
        n.targetAngle = n.homeAngle;
        n.targetDist = n.homeDist;
        final c = _byId[n.orbitCenterId];
        if (n.kind == _Kind.extender && c != null) {
          final to = c.pos +
              Offset(math.cos(n.homeAngle), math.sin(n.homeAngle)) *
                  n.homeDist;
          final d = to - n.pos;
          n.pos = to;
          for (final o in _nodes) {
            if (o.orbitCenterId == n.id) o.pos += d;
          }
        }
      } else {
        _retarget(n);
        n.anchored = true;
      }
    });
    _saveLayout();
  }

  /// Zoom and pan so every node fits in the visible area, with a small
  /// margin for captions. Called from the AppBar's "fit to view" button.
  void fitAll() {
    if (_nodes.isEmpty || _size == Size.zero) return;
    double minX = double.infinity, minY = double.infinity;
    double maxX = -double.infinity, maxY = -double.infinity;
    for (final n in _nodes) {
      final r = n.radius;
      if (n.pos.dx - r < minX) minX = n.pos.dx - r;
      if (n.pos.dy - r < minY) minY = n.pos.dy - r;
      if (n.pos.dx + r > maxX) maxX = n.pos.dx + r;
      if (n.pos.dy + r > maxY) maxY = n.pos.dy + r;
    }
    const captionPad = 30.0;
    final worldW = (maxX - minX) + captionPad * 2;
    final worldH = (maxY - minY) + captionPad * 2;
    if (worldW <= 0 || worldH <= 0) return;
    final zx = _size.width / worldW;
    final zy = _size.height / worldH;
    final z = math.min(zx, zy).clamp(0.5, 2.2).toDouble();
    final worldCx = (minX + maxX) / 2;
    final worldCy = (minY + maxY) / 2;
    final newPan = Offset(
      _size.width / 2 - worldCx * z,
      _size.height / 2 - worldCy * z,
    );
    setState(() {
      _zoom = z;
      _pan = newPan;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (ctx, box) {
      final newSize = Size(box.maxWidth, box.maxHeight);
      if (newSize != _size) {
        _size = newSize;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _rebuildNodes();
          setState(() {});
        });
      }
      return GestureDetector(
        // On release, so starting a drag does not open the sheet.
        onTapUp: (d) {
          final hit = _hitTest(_screenToWorld(d.localPosition));
          if (hit != null) widget.onTapNode(hit);
        },
        onLongPressStart: (d) {
          final hit = _hitTest(_screenToWorld(d.localPosition));
          if (hit != null) _toggleAnchor(hit);
        },
        onScaleStart: _onScaleStart,
        onScaleUpdate: _onScaleUpdate,
        onScaleEnd: _onScaleEnd,
        child: CustomPaint(
          size: Size.infinite,
          painter: _MeshPainter(
            nodes: _nodes,
            byId: _byId,
            rings: _rings,
            zoom: _zoom,
            pan: _pan,
            phase: _phase,
            palette: _MeshPalette.of(ctx),
          ),
        ),
      );
    });
  }
}

// ───── Painter ───────────────────────────────────────────────────────────────

class _MeshPainter extends CustomPainter {
  _MeshPainter({
    required this.nodes,
    required this.byId,
    required this.rings,
    required this.zoom,
    required this.pan,
    required this.phase,
    required this.palette,
  });
  final List<_Ring> rings;
  final List<_Node> nodes;
  final Map<String, _Node> byId;
  final double zoom;
  final Offset pan;
  final double phase;
  final _MeshPalette palette;

  Offset _p(Offset w) => w * zoom + pan;

  @override
  void paint(Canvas canvas, Size size) {
    if (nodes.isEmpty) return;
    final pills = <VoidCallback>[];

    // Soft radial background so the view feels like a canvas, not a sheet.
    final bgRect = Offset.zero & size;
    final bgPaint = Paint()
      ..shader = RadialGradient(
        colors: [palette.canvasHighlight, palette.canvas],
        radius: 0.9,
      ).createShader(bgRect);
    canvas.drawRect(bgRect, bgPaint);

    // Signal guide rings around each mesh unit: a client on the 50%
    // ring has a 50% link to that unit. Labelled on the main router
    // only, to keep the canvas quiet.
    // Labels are painted last so node captions cannot cover them.
    final ringLabels = <VoidCallback>[];
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = palette.muted.withValues(alpha: 0.16);
    for (final ring in rings) {
      final c = byId[ring.centerId];
      if (c == null) continue;
      final cp = _p(c.pos);
      canvas.drawCircle(cp, ring.radius * zoom, ringPaint);
      if (c.kind != _Kind.router) continue;
      final tp = TextPainter(
        text: TextSpan(
          text: '${ring.label} signal',
          style: TextStyle(
            color: palette.muted.withValues(alpha: 0.75),
            fontSize: 9.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      // Lower-right of the ring, clear of the extender above.
      final at = cp +
          Offset(math.cos(math.pi / 4), math.sin(math.pi / 4)) *
              (ring.radius * zoom);
      final box = RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: at, width: tp.width + 10, height: tp.height + 4),
          const Radius.circular(6));
      ringLabels.add(() {
        canvas.drawRRect(
            box, Paint()..color = palette.canvas.withValues(alpha: 0.85));
        tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
      });
    }

    // Edges: each client to its orbit center. Extender-to-router drawn
    // as a solid thicker tie so the two clusters feel linked.
    for (final n in nodes) {
      if (n.kind == _Kind.router) continue;
      final center = byId[n.orbitCenterId];
      if (center == null) continue;
      final a = _p(center.pos);
      final b = _p(n.pos);

      if (n.kind == _Kind.extender) {
        // Backhaul tie: colored by backhaul RSSI (green >=70, amber
        // >=50, rose <50) and thickness scaled with quality so the
        // weakest links read as thin.
        final rssi = (n.rssi ?? 50).clamp(0, 100);
        final col = rssi >= 70
            ? const Color(0xFF16A34A)
            : rssi >= 50
                ? const Color(0xFFCA8A04)
                : const Color(0xFFE11D48);
        final p = Paint()
          ..color = col.withValues(alpha: 0.75)
          ..strokeWidth = 2.0 + (rssi / 100) * 2.5
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(a, b, p);

        // "backhaul XX%" pill at the tie midpoint, painted after the
        // nodes so a client sitting on the line cannot cover it.
        final mid = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
        pills.add(() => _paintPill(canvas, mid, 'bh $rssi%', col));
        continue;
      }

      final rssi = (n.rssi ?? 80).clamp(0, 100);
      final edgePaint = Paint()
        ..color = n.accent.withValues(alpha: 0.25 + rssi / 180)
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round;
      if (n.wired) {
        canvas.drawLine(a, b, edgePaint);
      } else {
        _dashedLine(canvas, a, b, edgePaint,
            dashLen: 4.5, gap: 3.5, offset: phase * 5);
      }
    }

    // Draw nodes: router + extenders last so they sit on top.
    for (final n in nodes.where((n) => n.kind != _Kind.router && n.kind != _Kind.extender)) {
      _paintClient(canvas, n);
    }
    for (final n in nodes.where((n) => n.kind == _Kind.extender)) {
      _paintMeshUnit(canvas, n, isMain: false);
    }
    for (final n in nodes.where((n) => n.kind == _Kind.router)) {
      _paintMeshUnit(canvas, n, isMain: true);
    }
    for (final paintLabel in ringLabels) {
      paintLabel();
    }
    for (final paintPill in pills) {
      paintPill();
    }
  }

  // Router / extender: a filled rounded tile with the device icon, a
  // live-online dot, and a small caption below.
  void _paintMeshUnit(Canvas canvas, _Node n, {required bool isMain}) {
    final pos = _p(n.pos);
    final r = n.radius * zoom;
    final w = r * 2.1;
    final h = r * 2.1;
    final rect = Rect.fromCenter(center: pos, width: w, height: h);
    final rr = RRect.fromRectAndRadius(rect, Radius.circular(r * 0.45));

    // Soft shadow.
    canvas.drawRRect(
      rr.shift(const Offset(0, 2)),
      Paint()..color = Colors.black.withValues(alpha: 0.08)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );

    // Body with subtle gradient.
    canvas.drawRRect(
      rr,
      Paint()
        ..shader = LinearGradient(
          colors: isMain
              ? [_MeshPalette.router, _MeshPalette.router.withValues(alpha: 0.85)]
              : [_MeshPalette.extender, _MeshPalette.extender.withValues(alpha: 0.75)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(rect),
    );

    _paintIcon(canvas, n.icon, pos, color: Colors.white, size: r * 1.0);

    // Online LED.
    canvas.drawCircle(
      pos + Offset(r * 0.75, -r * 0.75),
      r * 0.14,
      Paint()..color = _MeshPalette.online,
    );
    canvas.drawCircle(
      pos + Offset(r * 0.75, -r * 0.75),
      r * 0.14,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    _paintCaption(canvas, pos + Offset(0, r + 10),
        primary: n.label, secondary: n.sublabel, strong: true);
  }

  // Client: round badge with a tinted Material icon, a tiny band chip
  // at the bottom-right, and a two-line caption below.
  void _paintClient(Canvas canvas, _Node n) {
    final pos = _p(n.pos);
    final r = n.radius * zoom;

    // Fade weak-signal clients. 70+ RSSI is full opacity, 20 bottoms
    // out at 0.45 so the icon is still readable.
    final signal = (n.rssi ?? 80).clamp(0, 100);
    final fade = n.wired
        ? 1.0
        : (0.45 + (signal / 100) * 0.55).clamp(0.45, 1.0).toDouble();

    // Shadow.
    canvas.drawCircle(
      pos + const Offset(0, 1.5),
      r + 2,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.07 * fade)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );

    // Base.
    canvas.drawCircle(
        pos, r, Paint()..color = palette.surface.withValues(alpha: fade));
    canvas.drawCircle(
      pos,
      r,
      Paint()
        ..color = palette.clientBorder.withValues(alpha: fade)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Icon in the client accent color. Sized to visually fill the
    // badge: Material Icons bake ~25% padding into their em box, so
    // r*1.4 puts the glyph flush with the border without clipping.
    _paintIcon(canvas, n.icon, pos,
        color: n.accent.withValues(alpha: fade), size: r * 1.4);

    // Band chip at bottom-right: thin ring + tiny dot.
    final chipPos = pos + Offset(r * 0.7, r * 0.7);
    final chipR = r * 0.26;
    canvas.drawCircle(
      chipPos,
      chipR,
      Paint()..color = palette.surface,
    );
    canvas.drawCircle(
      chipPos,
      chipR,
      Paint()..color = n.accent,
    );

    // Backhaul marker: small chain-link icon at the upper-left, tinted
    // by backhaul quality (green/amber/rose). Clients on the main unit
    // skip this mark.
    if (n.viaBackhaul) {
      final bhRssi = (n.backhaulRssi ?? 50).clamp(0, 100);
      final col = bhRssi >= 70
          ? const Color(0xFF16A34A)
          : bhRssi >= 50
              ? const Color(0xFFCA8A04)
              : const Color(0xFFE11D48);
      final badgeCenter = pos + Offset(-r * 0.75, -r * 0.75);
      canvas.drawCircle(
        badgeCenter,
        r * 0.35,
        Paint()..color = palette.surface,
      );
      canvas.drawCircle(
        badgeCenter,
        r * 0.35,
        Paint()
          ..color = col
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      _paintIcon(canvas, Icons.link, badgeCenter,
          color: col, size: r * 0.5);
    }

    // Captions only for clients with a real name. A bare MAC, IP or
    // "*" placeholder contributes noise but no information.
    final hasRealName = n.label.isNotEmpty &&
        n.label != '*' &&
        !RegExp(r'^[0-9a-fA-F]{2}([:-][0-9a-fA-F]{2}){5}$').hasMatch(n.label) &&
        !RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(n.label) &&
        RegExp(r'[A-Za-z]').hasMatch(n.label);
    if (hasRealName || zoom >= 1.3) {
      _paintCaption(canvas, pos + Offset(0, r + 10),
          primary: n.label,
          secondary: n.sublabel,
          strong: false,
          fade: fade);
    }
  }

  void _paintIcon(Canvas canvas, IconData icon, Offset center,
      {required Color color, required double size}) {
    final tp = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          color: color,
          fontSize: size,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
        ),
      ),
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  void _paintCaption(Canvas canvas, Offset pos,
      {required String primary,
      required String secondary,
      required bool strong,
      double fade = 1.0}) {
    final primaryStyle = TextStyle(
      color: (strong ? palette.labelStrong : palette.label)
          .withValues(alpha: fade),
      fontSize: 10.5 * zoom.clamp(0.8, 1.4),
      fontWeight: strong ? FontWeight.w700 : FontWeight.w600,
      height: 1.1,
    );
    final secondaryStyle = TextStyle(
      color: palette.muted.withValues(alpha: fade),
      fontSize: 9 * zoom.clamp(0.9, 1.3),
      height: 1.1,
    );

    // Enough room for ~22 chars at the base font, which covers model
    // names like "WSQ20 (mock extender)" and sublabels like
    // "Extender · backhaul 85%" without an ellipsis.
    final maxCaptionW = 160 * zoom;
    final primaryTp = TextPainter(
      text: TextSpan(text: primary, style: primaryStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxCaptionW);

    TextPainter? secondaryTp;
    // Zoomed out (the fit view) there is no room for a second line per
    // client, so only mesh units keep theirs.
    if (secondary.isNotEmpty && (strong || zoom >= 0.8)) {
      secondaryTp = TextPainter(
        text: TextSpan(text: secondary, style: secondaryStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: maxCaptionW);
    }

    final totalH = primaryTp.height + (secondaryTp?.height ?? 0);
    const padX = 7.0;
    const padY = 3.0;
    final maxW = math.max(primaryTp.width, secondaryTp?.width ?? 0);

    final bgRect = Rect.fromCenter(
      center: pos + Offset(0, totalH / 2),
      width: maxW + padX * 2,
      height: totalH + padY * 2,
    );
    // Pill background follows the theme: in light mode a near-opaque
    // white sticker over the canvas, in dark mode the surface colour so
    // the near-white label text has something dark to sit on. Earlier
    // this was `Colors.white @ 0.85` in both themes, which washed the
    // dark-mode labels out against the canvas.
    final isDark = palette.canvas.computeLuminance() < 0.5;
    final pillColor = isDark
        ? palette.surface.withValues(alpha: 0.92 * fade)
        : Colors.white.withValues(alpha: 0.92 * fade);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bgRect, const Radius.circular(6)),
      Paint()..color = pillColor,
    );

    primaryTp.paint(canvas, pos + Offset(-primaryTp.width / 2, 0));
    if (secondaryTp != null) {
      secondaryTp.paint(
          canvas, pos + Offset(-secondaryTp.width / 2, primaryTp.height));
    }
  }

  void _paintPill(Canvas canvas, Offset center, String text, Color accent) {
    final tp = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: accent,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
        ),
      ),
    )..layout();
    final padX = 7.0;
    final padY = 3.0;
    final rect = Rect.fromCenter(
      center: center,
      width: tp.width + padX * 2,
      height: tp.height + padY * 2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(10)),
      Paint()..color = Colors.white,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(10)),
      Paint()
        ..color = accent.withValues(alpha: 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  void _dashedLine(Canvas canvas, Offset a, Offset b, Paint paint,
      {required double dashLen, required double gap, double offset = 0}) {
    final total = (b - a).distance;
    if (total < 1) return;
    final dir = (b - a) / total;
    var t = -(offset % (dashLen + gap));
    while (t < total) {
      final start = t.clamp(0.0, total);
      final end = (t + dashLen).clamp(0.0, total);
      if (end > start) canvas.drawLine(a + dir * start, a + dir * end, paint);
      t += dashLen + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _MeshPainter old) => true;
}

// Four colored dots in a pill. Reads straight from signalBands in
// signal_quality.dart so the legend can't drift from the thresholds
// the mesh canvas actually paints with. Appears on interaction and
// fades out after `fadeAfter` of idle, so the mesh canvas is not
// obscured by a permanent legend.
class _SignalLegend extends StatelessWidget {
  const _SignalLegend({required this.visible});

  final ValueListenable<bool> visible;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = [
      for (final s in signalBands) (s.color, s.label),
    ];
    return IgnorePointer(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (ctx, show, child) => AnimatedOpacity(
            opacity: show ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            child: child,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              // surfaceContainerHigh is tuned for both light and dark; the
              // earlier `surface * 0.9` was nearly invisible on dark mode.
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outlineVariant, width: 0.5),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x1F000000),
                  blurRadius: 10,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Container(
                    width: 10, height: 10,
                    decoration: BoxDecoration(
                      color: items[i].$1,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    items[i].$2,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: cs.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
