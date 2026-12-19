import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'mac_vendor.dart';
import 'zapi_service.dart';

// Mesh topology view. v2: physics-based layout. Every node has:
//   - a target angle on its sector (5 GHz upper arc, 2.4 lower,
//     Ethernet short spokes),
//   - a target distance from the router (RSSI stronger = closer),
//   - velocity + position integrated once per frame,
//   - pairwise repulsion so circles never overlap,
//   - a soft angular spring + radial spring back to its target.
// The router sits at center, immovable. Dragging a node pins it to
// the finger; neighbours feel its repulsion and slide out of the way.
// On release the spring pulls it back to its natural slot, unless
// the user long-pressed to pin it there permanently.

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
              icon: const Icon(Icons.refresh)),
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
          : _system == null
              ? const Center(child: CircularProgressIndicator())
              : _MeshWorld(
                  system: _system!,
                  extenders: _extenders ?? const [],
                  devices: _devices ?? const [],
                  onTapNode: _openSheet,
                ),
    );
  }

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
              Icon(_iconForKind(n), size: 28, color: n.color),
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
              _kv('CPU · mem',
                  '${_system?.cpuPercent}% · ${_system?.memPercent}%'),
            ] else if (n.kind == _Kind.extender) ...[
              _kv('Role', 'Mesh extender'),
              _kv('Model', n.label),
              if (n.rssi != null) _kv('Backhaul', '${n.rssi}%'),
            ] else ...[
              _kv('Vendor', _vendorLabel(n.mac, n.label)),
              _kv('IP', n.ip),
              _kv('MAC', n.mac),
              _kv('Band',
                  n.wired ? 'Ethernet' : (n.is5G ? '5 GHz' : '2.4 GHz')),
              if (n.rssi != null) _kv('Signal', '${n.rssi}%'),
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
              width: 100,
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

  IconData _iconForKind(_Node n) => switch (n.kind) {
        _Kind.router => Icons.router,
        _Kind.extender => Icons.hub,
        _Kind.wired => Icons.cable,
        _Kind.wireless => _wifiIconFor(n),
      };

  IconData _wifiIconFor(_Node n) {
    final k = lookupMac(n.mac).kind ?? inferKindFromName(n.label);
    return switch (k) {
      'phone' => Icons.smartphone,
      'laptop' => Icons.laptop_mac,
      'tv' => Icons.tv,
      'speaker' => Icons.speaker,
      'printer' => Icons.print,
      'nas' => Icons.storage,
      'camera' => Icons.videocam,
      'iot' => Icons.light,
      _ => Icons.wifi,
    };
  }
}

// ───── Node model ──────────────────────────────────────────────────────────

enum _Kind { router, extender, wired, wireless }

class _Node {
  _Node({
    required this.id,
    required this.kind,
    required this.label,
    required this.color,
    required this.radius,
    required this.targetAngle,
    required this.targetDist,
    required this.pos,
    this.rssi,
    this.wired = false,
    this.is5G = false,
    this.ip = '',
    this.mac = '',
  });
  final String id;
  final _Kind kind;
  final String label;
  final Color color;
  final double radius;
  double targetAngle; // ideal angle from router, radians
  double targetDist; // ideal distance from router
  Offset pos;
  Offset vel = Offset.zero;
  bool pinned = false; // user is actively dragging
  bool anchored = false; // user long-pressed to fix in place
  final int? rssi;
  final bool wired;
  final bool is5G;
  final String ip;
  final String mac;
}

class _MeshWorld extends StatefulWidget {
  const _MeshWorld({
    required this.system,
    required this.extenders,
    required this.devices,
    required this.onTapNode,
  });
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
  late Offset _center;
  Size _size = Size.zero;
  late final Ticker _ticker;
  double _phase = 0;
  Duration _lastTick = Duration.zero;

  // Gesture state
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
  }

  @override
  void didUpdateWidget(covariant _MeshWorld old) {
    super.didUpdateWidget(old);
    if (old.devices.length != widget.devices.length ||
        old.extenders.length != widget.extenders.length) {
      _rebuildNodes();
    }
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
    _phase = d.inMilliseconds / 1200;
    if (_size != Size.zero) _step(dtMs / 1000.0);
    setState(() {});
  }

  void _rebuildNodes() {
    if (_size == Size.zero) return;
    _center = Offset(_size.width / 2, _size.height * 0.5);
    final minSide = math.min(_size.width, _size.height);
    final maxR = minSide * 0.44;

    _nodes = [
      _Node(
        id: 'router',
        kind: _Kind.router,
        label: widget.system.model.isEmpty ? 'Router' : widget.system.model,
        color: const Color(0xFF6366F1),
        radius: 30,
        targetAngle: 0,
        targetDist: 0,
        pos: _center,
      ),
    ];

    // Extenders: inner ring, radius ∝ 1 / backhaul RSSI (default 70%).
    for (var i = 0; i < widget.extenders.length; i++) {
      final e = widget.extenders[i];
      final rssi = (e.backhaulRssi ?? 70).clamp(10, 100);
      final r = minSide * 0.17 + (100 - rssi) * 0.6;
      final a = widget.extenders.length == 1
          ? math.pi * 0.25
          : (i * 2 * math.pi / widget.extenders.length);
      _nodes.add(_Node(
        id: 'ext:$i',
        kind: _Kind.extender,
        label: e.model,
        color: const Color(0xFF818CF8),
        radius: 22,
        rssi: rssi,
        targetAngle: a,
        targetDist: r,
        pos: _center + Offset(math.cos(a) * r, math.sin(a) * r),
      ));
    }

    final wired = widget.devices.where((c) => c.ethernet).toList();
    final b5 = widget.devices.where((c) => !c.ethernet && c.is5G).toList();
    final b24 = widget.devices.where((c) => !c.ethernet && !c.is5G).toList();

    // Ethernet nodes on short spokes to the right of the router.
    for (var i = 0; i < wired.length; i++) {
      final a = math.pi * 1.6 + i * 0.25;
      final r = minSide * 0.1 + i * 10;
      _nodes.add(_mkClient(
          wired[i], _Kind.wired, const Color(0xFF475569), a, r));
    }

    // 5 GHz on the upper hemisphere, 2.4 on the lower; each sorted by
    // RSSI so the strongest sit closest to the router sector centre.
    _distributeArc(b5, startAngle: -math.pi + 0.3, endAngle: -0.3,
        minR: minSide * 0.16, maxR: maxR,
        color: const Color(0xFF14B8A6), is5G: true);
    _distributeArc(b24, startAngle: 0.3, endAngle: math.pi - 0.3,
        minR: minSide * 0.16, maxR: maxR,
        color: const Color(0xFFF59E0B), is5G: false);
  }

  _Node _mkClient(ConnectedDevice c, _Kind kind, Color color,
      double angle, double radius) {
    final named = c.displayName != c.mac && c.displayName != c.ipv4;
    final rssi = c.rssi;
    String label;
    if (named) {
      label = c.displayName;
    } else {
      final oui = lookupMac(c.mac);
      label = oui.vendor.isNotEmpty ? oui.vendor : c.ipv4;
    }
    return _Node(
      id: c.mac,
      kind: kind,
      label: label,
      color: color,
      radius: named ? 22 : 18,
      rssi: rssi,
      wired: c.ethernet,
      is5G: !c.ethernet && c.is5G,
      ip: c.ipv4,
      mac: c.mac,
      targetAngle: angle,
      targetDist: radius,
      pos: _center + Offset(math.cos(angle) * radius, math.sin(angle) * radius),
    );
  }

  void _distributeArc(
    List<ConnectedDevice> items, {
    required double startAngle,
    required double endAngle,
    required double minR,
    required double maxR,
    required Color color,
    required bool is5G,
  }) {
    if (items.isEmpty) return;
    final sorted = [...items]
      ..sort((a, b) => (b.rssi ?? 0).compareTo(a.rssi ?? 0));
    for (var i = 0; i < sorted.length; i++) {
      final frac = sorted.length == 1 ? 0.5 : i / (sorted.length - 1);
      final angle = startAngle + (endAngle - startAngle) * frac;
      final rssi = (sorted[i].rssi ?? 50).clamp(0, 100);
      final rssiDist = ((100 - rssi) / 100).clamp(0.0, 1.0);
      final r = minR + rssiDist * (maxR - minR) * 0.85;
      _nodes.add(_mkClient(sorted[i], _Kind.wireless, color, angle, r));
    }
  }

  // ───── Physics step ────────────────────────────────────────────────────

  void _step(double dt) {
    final router = _nodes.first;
    // Angular spring + radial spring to the ideal slot. Not applied to
    // router (fixed), nor to pinned/anchored nodes.
    for (var i = 1; i < _nodes.length; i++) {
      final n = _nodes[i];
      if (n.pinned) continue;
      final delta = n.pos - router.pos;
      final double dist = delta.distance.clamp(0.1, 10000.0).toDouble();
      final angle = math.atan2(delta.dy, delta.dx);

      // Radial correction toward targetDist. delta/dist is the
      // outward unit vector; force points outward when node is too
      // close, inward when too far.
      final outward = delta / dist;
      final radialErr = n.targetDist - dist;
      final radialForce = outward * radialErr * 8.0;

      // Angular correction toward targetAngle; anchored nodes keep
      // their current angle instead.
      final tgtAngle = n.anchored ? angle : n.targetAngle;
      final angleErr = _wrapAngle(tgtAngle - angle);
      final tangent = Offset(-delta.dy / dist, delta.dx / dist);
      final angularForce = tangent * angleErr * dist * 3.0;

      // Pairwise repulsion vs every other node — wider collision
      // bubble + stronger push, so icons never touch.
      Offset repel = Offset.zero;
      for (var j = 0; j < _nodes.length; j++) {
        if (i == j) continue;
        final o = _nodes[j];
        final dd = n.pos - o.pos;
        final d2 = dd.distanceSquared;
        final minD = (n.radius + o.radius) * 1.45;
        if (d2 < minD * minD && d2 > 0.01) {
          final d = math.sqrt(d2);
          final overlap = (minD - d);
          repel += (dd / d) * overlap * 80.0;
        }
      }

      final force = radialForce + angularForce + repel;
      n.vel = (n.vel + force * dt) * 0.72; // damping
      // Cap per-tick travel so settle doesn't overshoot on first ticks.
      var step = n.vel * dt;
      final maxStep = n.radius * 1.5;
      if (step.distance > maxStep) {
        step = step / step.distance * maxStep;
      }
      n.pos += step;
    }
    // Pinned node follows its pos exactly; zero velocity so it does
    // not jitter when neighbours push into it.
    for (final n in _nodes) {
      if (n.pinned) n.vel = Offset.zero;
    }
  }

  static double _wrapAngle(double a) {
    while (a > math.pi) a -= 2 * math.pi;
    while (a < -math.pi) a += 2 * math.pi;
    return a;
  }

  // ───── Gestures ────────────────────────────────────────────────────────

  Offset _screenToWorld(Offset s) => (s - _pan) / _zoom;

  _Node? _hitTest(Offset w) {
    for (final n in _nodes.reversed) {
      final r = n.radius * 1.4;
      if ((n.pos - w).distanceSquared < r * r) return n;
    }
    return null;
  }

  void _onScaleStart(ScaleStartDetails d) {
    _startZoom = _zoom;
    _startPan = _pan;
    _startFocal = d.localFocalPoint;
    _pinching = false;
    final hit = _hitTest(_screenToWorld(d.localFocalPoint));
    if (hit != null && hit.kind != _Kind.router) {
      _dragNode = hit;
      hit.pinned = true;
    } else {
      _dragNode = null;
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount >= 2) {
      _pinching = true;
      if (_dragNode != null) {
        _dragNode!.pinned = false;
        _dragNode = null;
      }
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
    if (_dragNode != null) {
      _dragNode!.pos = _screenToWorld(d.localFocalPoint);
    } else {
      setState(() =>
          _pan = _startPan + (d.localFocalPoint - _startFocal));
    }
  }

  void _onScaleEnd(ScaleEndDetails _) {
    if (_dragNode != null) {
      _dragNode!.pinned = false;
      _dragNode = null;
    }
    _pinching = false;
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
        onTapDown: (d) {
          final hit = _hitTest(_screenToWorld(d.localPosition));
          if (hit != null) widget.onTapNode(hit);
        },
        onLongPressStart: (d) {
          final hit = _hitTest(_screenToWorld(d.localPosition));
          if (hit != null && hit.kind != _Kind.router) {
            setState(() => hit.anchored = !hit.anchored);
          }
        },
        onScaleStart: _onScaleStart,
        onScaleUpdate: _onScaleUpdate,
        onScaleEnd: _onScaleEnd,
        child: CustomPaint(
          size: Size.infinite,
          painter: _MeshPainter(
            nodes: _nodes,
            router: _nodes.isNotEmpty ? _nodes.first : null,
            zoom: _zoom,
            pan: _pan,
            phase: _phase,
          ),
        ),
      );
    });
  }
}

// ───── Painter ─────────────────────────────────────────────────────────────

class _MeshPainter extends CustomPainter {
  _MeshPainter({
    required this.nodes,
    required this.router,
    required this.zoom,
    required this.pan,
    required this.phase,
  });
  final List<_Node> nodes;
  final _Node? router;
  final double zoom;
  final Offset pan;
  final double phase;

  Offset _p(Offset w) => w * zoom + pan;

  @override
  void paint(Canvas canvas, Size size) {
    if (router == null) return;
    final rpos = _p(router!.pos);

    // Signal rings around router: concentric gradients that hint at
    // how strong signal is at that distance. Teal at the inside,
    // amber mid, red far.
    final ringColors = [
      const Color(0xFF14B8A6).withValues(alpha: 0.12),
      const Color(0xFFF59E0B).withValues(alpha: 0.10),
      const Color(0xFFEF4444).withValues(alpha: 0.08),
    ];
    final minSide = math.min(size.width, size.height);
    for (var i = 0; i < 3; i++) {
      canvas.drawCircle(
        rpos,
        minSide * (0.18 + i * 0.12) * zoom,
        Paint()..color = ringColors[i],
      );
    }

    // Edges to router (and wired straight line / wireless dashed).
    for (var i = 1; i < nodes.length; i++) {
      final n = nodes[i];
      final a = rpos;
      final b = _p(n.pos);
      final rssi = (n.rssi ?? 80).clamp(0, 100);
      final edgeColor = Color.lerp(
        const Color(0xFFEF4444),
        n.wired
            ? const Color(0xFF475569)
            : (n.is5G ? const Color(0xFF14B8A6) : const Color(0xFFF59E0B)),
        rssi / 100,
      )!
          .withValues(alpha: 0.55);
      final paint = Paint()
        ..color = edgeColor
        ..strokeWidth = n.kind == _Kind.extender ? 2.5 : 1.3;
      if (n.wired || n.kind == _Kind.extender) {
        canvas.drawLine(a, b, paint);
      } else {
        _dashedLine(canvas, a, b, paint,
            dashLen: 4 + rssi * 0.08, gap: 3, offset: phase * 6);
      }
    }

    // Nodes.
    for (final n in nodes) {
      _paintNode(canvas, n);
    }
  }

  void _paintNode(Canvas canvas, _Node n) {
    final pos = _p(n.pos);
    final r = n.radius * zoom;

    if (n.kind == _Kind.router) {
      _paintRouter(canvas, pos, r, n.label);
      return;
    }
    if (n.kind == _Kind.extender) {
      _paintExtender(canvas, pos, r, n.label);
      return;
    }

    // Client: a soft-shadowed badge with an icon letter + a radius
    // scaled chip for RSSI.
    canvas.drawCircle(
      pos,
      r + 2,
      Paint()..color = Colors.black.withValues(alpha: 0.08),
    );
    canvas.drawCircle(pos, r, Paint()..color = n.color);
    canvas.drawCircle(
      pos,
      r,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Glyph in the center: first letter of vendor (or kind letter).
    final glyph = _glyphFor(n);
    final tp = TextPainter(
      text: TextSpan(
          text: glyph,
          style: TextStyle(
            color: Colors.white,
            fontSize: r * 0.75,
            fontWeight: FontWeight.w700,
          )),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));

    // Anchor pin for user-locked nodes.
    if (n.anchored) {
      canvas.drawCircle(
        pos + Offset(r * 0.7, -r * 0.7),
        r * 0.25,
        Paint()..color = const Color(0xFFF59E0B),
      );
    }

    // Label below (only when zoomed in or named).
    final showLabel = (n.label != '*' && n.label.isNotEmpty) &&
        ((n.rssi ?? 100) >= 40 || zoom >= 1.1);
    if (showLabel) {
      final lp = TextPainter(
        text: TextSpan(
            text: n.label,
            style: TextStyle(
              color: Colors.black87,
              fontSize: 10 * zoom.clamp(0.85, 1.4),
              fontWeight: FontWeight.w500,
            )),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 100 * zoom);
      // White back-shadow so labels stay legible over edges.
      final bg = Paint()..color = Colors.white.withValues(alpha: 0.75);
      final rect = Rect.fromCenter(
        center: pos + Offset(0, r + 10),
        width: lp.width + 6,
        height: lp.height + 2,
      );
      canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(4)), bg);
      lp.paint(canvas, pos + Offset(-lp.width / 2, r + 10 - lp.height / 2));
    }
  }

  void _paintRouter(Canvas canvas, Offset pos, double r, String label) {
    // Stylised WSQ "mesh node": pill with a glowing halo. The real
    // Multy X / WSQ50 is a tall rounded puck; we approximate it as a
    // vertical pill with a soft glow and the model name inside.
    final glow = Paint()
      ..color = const Color(0xFF6366F1).withValues(alpha: 0.35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16);
    canvas.drawCircle(pos, r * 1.6, glow);

    final rect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: pos, width: r * 1.6, height: r * 2.4),
      Radius.circular(r * 0.6),
    );
    // Body with soft gradient.
    final grad = Paint()
      ..shader = LinearGradient(
        colors: const [Color(0xFF8B96FF), Color(0xFF4F46E5)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(rect.outerRect);
    canvas.drawRRect(rect, grad);
    // Indicator dot (like the LED on the real router).
    canvas.drawCircle(
      pos + Offset(0, -r * 0.6),
      r * 0.14,
      Paint()..color = const Color(0xFF34D399),
    );
    // Vent slits on bottom for flavour.
    final slit = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..strokeWidth = 1.5;
    for (var i = 0; i < 3; i++) {
      final y = pos.dy + r * (0.4 + i * 0.18);
      canvas.drawLine(
          Offset(pos.dx - r * 0.5, y), Offset(pos.dx + r * 0.5, y), slit);
    }

    // Model label.
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: Colors.white,
          fontSize: r * 0.42,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
  }

  void _paintExtender(Canvas canvas, Offset pos, double r, String label) {
    // Smaller version of the router: short pill, no glow, cool tint.
    final rect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: pos, width: r * 1.5, height: r * 2.0),
      Radius.circular(r * 0.5),
    );
    final grad = Paint()
      ..shader = LinearGradient(
        colors: const [Color(0xFF93A3FF), Color(0xFF6B78EC)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(rect.outerRect);
    canvas.drawRRect(rect, grad);
    canvas.drawCircle(
      pos + Offset(0, -r * 0.6),
      r * 0.11,
      Paint()..color = const Color(0xFF34D399),
    );
    final tp = TextPainter(
      text: TextSpan(
          text: label,
          style: TextStyle(
            color: Colors.white,
            fontSize: r * 0.42,
            fontWeight: FontWeight.w700,
          )),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
  }

  // One-letter glyph for a client badge, picked from OUI vendor or
  // inferred device kind.
  String _glyphFor(_Node n) {
    final oui = lookupMac(n.mac);
    if (oui.vendor.isNotEmpty) {
      return oui.vendor[0].toUpperCase();
    }
    final kind = inferKindFromName(n.label);
    switch (kind) {
      case 'phone':
        return 'P';
      case 'laptop':
        return 'L';
      case 'tv':
        return 'T';
      case 'iot':
        return 'I';
      case 'speaker':
        return 'S';
      case 'printer':
        return 'P';
      case 'camera':
        return 'C';
      case 'nas':
        return 'N';
      default:
        return n.label.isNotEmpty ? n.label[0].toUpperCase() : '?';
    }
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
