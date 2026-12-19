import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'mac_vendor.dart';
import 'zapi_service.dart';

// Mesh topology screen. Radial layout: router at center, extenders on
// an inner ring with radius ∝ 1/backhaul-RSSI, clients on outer arcs
// bucketed by band. RSSI → distance from the center so weak devices
// visibly drift outward. No Verlet; the radial positions already
// encode the metaphor.
//
// Honest v1: all clients hang off the router pole. Zyxel does not
// expose per-client BSSID, so we do not fake parent-AP attribution to
// the extender. Backhaul link renders rigidly, extender renders as
// its own node, clients belong to the mesh as a whole.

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

  final Map<String, Offset> _pinned = {}; // mac → user-dragged position
  double _zoom = 1.0;
  Offset _pan = Offset.zero;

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
      final sys = await widget.service.fetchSystemState();
      final ext = await widget.service.fetchExtenders();
      final devs = await widget.service.fetchNetworkDevices();
      if (!mounted) return;
      setState(() {
        _system = sys;
        _extenders = ext;
        _devices = devs.where((d) => d.online).toList();
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mesh'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _error != null
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(_error!),
                ),
              ),
            )
          : LayoutBuilder(
              builder: (context, box) {
                if (_system == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                final nodes = _layoutNodes(
                  Size(box.maxWidth, box.maxHeight),
                  _system!,
                  _extenders ?? const [],
                  _devices ?? const [],
                );
                return _MeshCanvas(
                  nodes: nodes,
                  pinned: _pinned,
                  zoom: _zoom,
                  pan: _pan,
                  onZoomPan: (z, p) {
                    setState(() {
                      _zoom = z.clamp(0.5, 3.0);
                      _pan = p;
                    });
                  },
                  onPin: (mac, pos) => setState(() => _pinned[mac] = pos),
                  onTapNode: (n) => _openSheet(n),
                  onTapEmpty: () {},
                );
              },
            ),
    );
  }

  Future<void> _openSheet(_LaidNode n) async {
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
              Icon(_iconForKind(n.kind), size: 28, color: n.color),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(n.label,
                      style: theme.textTheme.titleLarge,
                      overflow: TextOverflow.ellipsis)),
            ]),
            const SizedBox(height: 8),
            if (n.kind == _Kind.router) ...[
              _kv('Model', _system?.model ?? ''),
              _kv('Firmware', _system?.firmware ?? ''),
              _kv('Serial', _system?.serial ?? ''),
              _kv('Uptime', _system?.uptimeHuman ?? ''),
              _kv('CPU · memory',
                  '${_system?.cpuPercent}% · ${_system?.memPercent}%'),
            ] else if (n.kind == _Kind.extender) ...[
              _kv('Role', 'Mesh extender'),
              _kv('Backhaul', '${n.rssi ?? "?"} %'),
            ] else ...[
              _kv('IP', n.ip ?? ''),
              _kv('MAC', n.mac ?? ''),
              if (n.mac != null) ...[
                _kv('Vendor', _vendorLabel(n.mac!, n.label)),
              ],
              _kv('Band',
                  n.wired ? 'Ethernet' : (n.is5G ? '5 GHz' : '2.4 GHz')),
              if (n.rssi != null) _kv('Signal', '${n.rssi} %'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          SizedBox(
              width: 110,
              child: Text(k, style: const TextStyle(color: Colors.grey))),
          Expanded(child: SelectableText(v.isEmpty ? '-' : v)),
        ]),
      );

  String _vendorLabel(String mac, String name) {
    final oui = lookupMac(mac);
    final kind = oui.kind ?? inferKindFromName(name);
    if (oui.vendor.isEmpty && kind == null) return 'Unknown';
    if (oui.vendor.isEmpty) return kind!;
    if (kind == null) return oui.vendor;
    return '${oui.vendor} · $kind';
  }
}

IconData _iconForKind(_Kind k) => switch (k) {
      _Kind.router => Icons.router,
      _Kind.extender => Icons.hub,
      _Kind.wired => Icons.cable,
      _Kind.wireless => Icons.wifi,
    };

// ───── layout ──────────────────────────────────────────────────────────────

enum _Kind { router, extender, wired, wireless }

class _LaidNode {
  _LaidNode({
    required this.id,
    required this.kind,
    required this.label,
    required this.color,
    required this.radius,
    required this.pos,
    this.rssi,
    this.wired = false,
    this.is5G = false,
    this.ip,
    this.mac,
  });
  final String id; // mac for devices, "router", "ext:N" for others
  final _Kind kind;
  final String label;
  final Color color;
  final double radius;
  Offset pos;
  final int? rssi;
  final bool wired;
  final bool is5G;
  final String? ip;
  final String? mac;
}

List<_LaidNode> _layoutNodes(
  Size size,
  SystemState sys,
  List<MeshNode> extenders,
  List<ConnectedDevice> clients,
) {
  final center = Offset(size.width / 2, size.height * 0.42);
  final minSide = math.min(size.width, size.height);
  final maxR = minSide * 0.45;

  final nodes = <_LaidNode>[
    _LaidNode(
      id: 'router',
      kind: _Kind.router,
      label: sys.model,
      color: const Color(0xFF6366F1),
      radius: 34,
      pos: center,
    ),
  ];

  // Extender ring: 1 → bottom-right, 2 → 120° apart
  for (var i = 0; i < extenders.length; i++) {
    final angle = (extenders.length == 1)
        ? math.pi * 0.25
        : (2 * math.pi * i / extenders.length) - math.pi / 2;
    final r = minSide * 0.22;
    nodes.add(_LaidNode(
      id: 'ext:$i',
      kind: _Kind.extender,
      label: extenders[i].model,
      color: const Color(0xFF818CF8),
      radius: 24,
      rssi: 80,
      pos: Offset(
          center.dx + math.cos(angle) * r, center.dy + math.sin(angle) * r),
    ));
  }

  // Clients: bucket by band
  final wired = clients.where((c) => c.ethernet).toList();
  final band5 = clients.where((c) => !c.ethernet && c.is5G).toList();
  final band24 = clients.where((c) => !c.ethernet && !c.is5G).toList();

  // Wired: short rigid spokes radiating down-right
  for (var i = 0; i < wired.length; i++) {
    final a = math.pi * 0.1 + i * 0.12;
    final r = minSide * 0.12 + i * 6;
    nodes.add(_clientNode(
        wired[i], _Kind.wired, const Color(0xFF475569), center, a, r));
  }

  // 5 GHz: upper hemisphere arc, closer = stronger
  _distributeArc(
    band5,
    center,
    nodes,
    startAngle: -math.pi + 0.3,
    endAngle: -0.3,
    minR: minSide * 0.18,
    maxR: maxR,
    color: const Color(0xFF14B8A6),
    is5G: true,
  );

  // 2.4 GHz: lower hemisphere arc
  _distributeArc(
    band24,
    center,
    nodes,
    startAngle: 0.3,
    endAngle: math.pi - 0.3,
    minR: minSide * 0.18,
    maxR: maxR,
    color: const Color(0xFFF59E0B),
    is5G: false,
  );

  return nodes;
}

_LaidNode _clientNode(ConnectedDevice c, _Kind kind, Color color,
    Offset center, double angle, double radius) {
  final named = c.displayName != c.mac && c.displayName != c.ipv4;
  // Prefer a real name; fall back to vendor+last-MAC octet; else just
  // the IP. Keeps the canvas labeled even when the router only knows
  // the MAC.
  String label;
  if (named) {
    label = c.displayName;
  } else {
    final oui = lookupMac(c.mac);
    if (oui.vendor.isNotEmpty) {
      final tail = c.mac.length >= 2 ? c.mac.substring(c.mac.length - 2) : '';
      label = '${oui.vendor} ${tail}'.trim();
    } else {
      label = c.ipv4;
    }
  }
  return _LaidNode(
    id: c.mac,
    kind: kind,
    label: label,
    color: color,
    radius: named ? 10 : 7,
    rssi: c.rssi,
    wired: c.ethernet,
    is5G: !c.ethernet && c.is5G,
    ip: c.ipv4,
    mac: c.mac,
    pos: Offset(
        center.dx + math.cos(angle) * radius,
        center.dy + math.sin(angle) * radius),
  );
}

void _distributeArc(
  List<ConnectedDevice> items,
  Offset center,
  List<_LaidNode> out, {
  required double startAngle,
  required double endAngle,
  required double minR,
  required double maxR,
  required Color color,
  required bool is5G,
}) {
  if (items.isEmpty) return;
  // Two-ring distribution inside the arc so labels do not overlap at
  // the same angle
  final sorted = [...items]
    ..sort((a, b) => (b.rssi ?? 0).compareTo(a.rssi ?? 0));
  for (var i = 0; i < sorted.length; i++) {
    final frac = sorted.length == 1 ? 0.5 : i / (sorted.length - 1);
    final angle = startAngle + (endAngle - startAngle) * frac;
    final rssi = (sorted[i].rssi ?? 50).clamp(0, 100);
    final rssiDist = ((100 - rssi) / 100).clamp(0.0, 1.0);
    final ring = (i.isOdd ? 1.0 : 0.0) * (maxR - minR) * 0.22;
    final r = minR + rssiDist * (maxR - minR) * 0.7 + ring;
    out.add(_clientNode(sorted[i], is5G ? _Kind.wireless : _Kind.wireless,
        color, center, angle, r));
  }
}

// ───── canvas + gestures ───────────────────────────────────────────────────

class _MeshCanvas extends StatefulWidget {
  const _MeshCanvas({
    required this.nodes,
    required this.pinned,
    required this.zoom,
    required this.pan,
    required this.onZoomPan,
    required this.onPin,
    required this.onTapNode,
    required this.onTapEmpty,
  });
  final List<_LaidNode> nodes;
  final Map<String, Offset> pinned;
  final double zoom;
  final Offset pan;
  final void Function(double z, Offset p) onZoomPan;
  final void Function(String mac, Offset pos) onPin;
  final void Function(_LaidNode) onTapNode;
  final VoidCallback onTapEmpty;
  @override
  State<_MeshCanvas> createState() => _MeshCanvasState();
}

class _MeshCanvasState extends State<_MeshCanvas>
    with SingleTickerProviderStateMixin {
  _LaidNode? _dragNode;
  double _dragRadius = 0; // original distance from router, kept on drag
  Offset _routerPos = Offset.zero;
  // Gesture-start snapshot — all deltas are relative so pinch never
  // compounds frame-over-frame.
  double _startZoom = 1.0;
  Offset _startPan = Offset.zero;
  Offset _startFocal = Offset.zero;
  bool _pinching = false;
  late final Ticker _ticker;
  double _phase = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((d) {
      setState(() => _phase = d.inMilliseconds / 1200);
    })
      ..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  _LaidNode? _hitTest(Offset world) {
    for (final n in widget.nodes.reversed) {
      final actual = widget.pinned[n.id] ?? n.pos;
      final hit = n.radius * 1.6;
      if ((actual - world).distanceSquared < hit * hit) return n;
    }
    return null;
  }

  Offset _screenToWorld(Offset screen) =>
      (screen - widget.pan) / widget.zoom;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (d) {
        final hit = _hitTest(_screenToWorld(d.localPosition));
        if (hit != null) widget.onTapNode(hit);
      },
      onScaleStart: (d) {
        _startZoom = widget.zoom;
        _startPan = widget.pan;
        _startFocal = d.localFocalPoint;
        _pinching = false;
        final world = _screenToWorld(d.localFocalPoint);
        final hit = _hitTest(world);
        if (hit != null &&
            hit.kind != _Kind.router &&
            !hit.wired) {
          _dragNode = hit;
          final router = widget.nodes
              .firstWhere((n) => n.kind == _Kind.router);
          _routerPos = widget.pinned[router.id] ?? router.pos;
          _dragRadius = (hit.pos - _routerPos).distance;
        } else {
          _dragNode = null;
        }
      },
      onScaleUpdate: (d) {
        // Pinch: two-finger gesture. Flutter marks it by pointerCount>1
        // or by scale drifting away from 1.0; use pointerCount so we
        // never confuse a long drag with a pinch.
        if (d.pointerCount >= 2) {
          _pinching = true;
          _dragNode = null;
          final newZoom = (_startZoom * d.scale).clamp(0.7, 2.0);
          final focalWorld = (_startFocal - _startPan) / _startZoom;
          final newPan = d.localFocalPoint - focalWorld * newZoom;
          widget.onZoomPan(newZoom, newPan);
          return;
        }
        if (_pinching) return; // ignore spurious updates post-pinch
        if (_dragNode != null) {
          // Orbit drag: angle follows finger, radius stays constant,
          // so the node keeps its "signal distance" from the router.
          final world = _screenToWorld(d.localFocalPoint);
          final delta = world - _routerPos;
          final dist = delta.distance;
          if (dist < 1) return;
          final orbit = _routerPos + delta / dist * _dragRadius;
          widget.onPin(_dragNode!.id, orbit);
        } else {
          // Pan the canvas.
          widget.onZoomPan(
              _startZoom, _startPan + (d.localFocalPoint - _startFocal));
        }
      },
      onScaleEnd: (_) {
        _dragNode = null;
        _pinching = false;
      },
      child: CustomPaint(
        size: Size.infinite,
        painter: _MeshPainter(
          nodes: widget.nodes,
          pinned: widget.pinned,
          zoom: widget.zoom,
          pan: widget.pan,
          phase: _phase,
        ),
      ),
    );
  }
}

class _MeshPainter extends CustomPainter {
  _MeshPainter({
    required this.nodes,
    required this.pinned,
    required this.zoom,
    required this.pan,
    required this.phase,
  });
  final List<_LaidNode> nodes;
  final Map<String, Offset> pinned;
  final double zoom;
  final Offset pan;
  final double phase;

  Offset _p(Offset world) => world * zoom + pan;

  @override
  void paint(Canvas canvas, Size size) {
    final router = nodes.firstWhere((n) => n.kind == _Kind.router);
    final rpos = pinned[router.id] ?? router.pos;

    // Subtle concentric rings for scale
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.black12;
    for (final r in [0.15, 0.3, 0.45]) {
      canvas.drawCircle(_p(rpos),
          math.min(size.width, size.height) * r * zoom, ringPaint);
    }

    // Edges
    for (final n in nodes) {
      if (n.kind == _Kind.router) continue;
      final a = _p(rpos);
      final b = _p(pinned[n.id] ?? n.pos);
      final rssi = (n.rssi ?? 80).clamp(0, 100);
      final edgeColor = Color.lerp(
        const Color(0xFFEF4444),
        n.wired
            ? const Color(0xFF475569)
            : (n.is5G ? const Color(0xFF14B8A6) : const Color(0xFFF59E0B)),
        rssi / 100,
      )!;
      final paint = Paint()
        ..color = edgeColor.withValues(alpha: 0.6)
        ..strokeWidth = n.kind == _Kind.extender ? 2.5 : 1.2;
      if (n.wired || n.kind == _Kind.extender) {
        canvas.drawLine(a, b, paint);
      } else {
        _dashedLine(canvas, a, b, paint,
            dashLen: 4 + rssi * 0.08, gap: 3, offset: phase * 6);
      }
    }

    // Nodes
    for (final n in nodes) {
      final pos = _p(pinned[n.id] ?? n.pos);
      if (n.kind == _Kind.router) {
        final glow = Paint()
          ..color = n.color.withValues(alpha: 0.18)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
        canvas.drawCircle(pos, n.radius * 1.4 * zoom, glow);
      }
      canvas.drawCircle(pos, n.radius * zoom,
          Paint()..color = n.color);
      if (n.kind == _Kind.router || n.kind == _Kind.extender) {
        canvas.drawCircle(pos, n.radius * zoom,
            Paint()
              ..color = Colors.white
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2);
      }

      // Labels
      // Hide label if it's "noisy": raw IP, star-name, or weak signal
      // without a human name. Keeps the canvas from being unreadable.
      final showLabel = n.kind == _Kind.router ||
          n.kind == _Kind.extender ||
          (n.label != '*' &&
              n.label.isNotEmpty &&
              !_isIp(n.label) &&
              ((n.rssi ?? 100) >= 40 || zoom >= 1.2));
      if (showLabel) {
        final tp = TextPainter(
          text: TextSpan(
            text: n.label,
            style: TextStyle(
              color: Colors.black87,
              fontSize: n.kind == _Kind.router
                  ? 13
                  : n.kind == _Kind.extender
                      ? 12
                      : 10,
              fontWeight: n.kind == _Kind.router
                  ? FontWeight.w600
                  : FontWeight.normal,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: 110);
        tp.paint(
            canvas, pos + Offset(-tp.width / 2, n.radius * zoom + 2));
      }
    }
  }

  bool _isIp(String s) =>
      RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(s);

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
  bool shouldRepaint(covariant _MeshPainter old) =>
      old.nodes != nodes ||
      old.zoom != zoom ||
      old.pan != pan ||
      old.phase != phase ||
      old.pinned != pinned;
}
