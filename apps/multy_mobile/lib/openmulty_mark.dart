// OpenMulty wordmark: a single multicolor ring with OPEN/line/MULTY
// stacked inside it. No disc behind the ring; on the launcher the
// adaptive icon's flat background shows through, which matches the
// stock Multy look (one ring only, no extra circle around it).

import 'package:flutter/material.dart';

class OpenMultyMark extends StatelessWidget {
  const OpenMultyMark({
    super.key,
    this.size = 96,
    this.ringThin = true,
    this.foreground,
  });
  final double size;
  final bool ringThin;
  // Dark by default (so the exported launcher PNG keeps the same colour
  // over its light adaptive-icon background). In-app callers should pass
  // Theme.of(context).colorScheme.onSurface so the text stays readable
  // in both light and dark modes.
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _OpenMultyPainter(
          ringThin: ringThin,
          foreground: foreground ?? const Color(0xFF1A1F2E),
        ),
      ),
    );
  }
}

class _OpenMultyPainter extends CustomPainter {
  _OpenMultyPainter({required this.ringThin, required this.foreground});
  final bool ringThin;
  final Color foreground;

  static const _ringStart = Color(0xFF67E8F9);
  static const _ringEnd = Color(0xFF3B82F6);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = Offset(size.width / 2, size.height / 2);

    final ringRadius = s * (33 / 68);
    final ringWidth = ringThin ? s * (4 / 68) : s * (7 / 68);
    final ringRect = Rect.fromCircle(center: center, radius: ringRadius);
    final ringPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_ringStart, _ringEnd],
      ).createShader(ringRect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, ringRadius, ringPaint);

    final linePaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [_ringStart, _ringEnd],
      ).createShader(Rect.fromCenter(
        center: center,
        width: s * (38 / 68),
        height: 1,
      ))
      ..strokeWidth = s * (1.1 / 68)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(center.dx - s * (19 / 68), center.dy),
      Offset(center.dx + s * (19 / 68), center.dy),
      linePaint,
    );

    _drawWord(canvas, "OPEN",
        center: Offset(center.dx, center.dy - s * (7 / 68)),
        fontSize: s * (10 / 68),
        weight: FontWeight.w600,
        targetWidth: s * (44 / 68));
    _drawWord(canvas, "MULTY",
        center: Offset(center.dx, center.dy + s * (10 / 68)),
        fontSize: s * (18 / 68),
        weight: FontWeight.w900,
        targetWidth: s * (44 / 68));
  }

  void _drawWord(
    Canvas canvas,
    String text, {
    required Offset center,
    required double fontSize,
    required FontWeight weight,
    required double targetWidth,
  }) {
    final span = TextSpan(
      text: text,
      style: TextStyle(
        color: foreground,
        fontSize: fontSize,
        fontWeight: weight,
        fontFamily: 'Roboto',
        letterSpacing: 0.4,
      ),
    );
    final tp = TextPainter(text: span, textDirection: TextDirection.ltr)
      ..layout();
    final scale = targetWidth / tp.width;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(scale, 1.0);
    final offset = Offset(-tp.width / 2, -tp.height / 2);
    tp.paint(canvas, offset);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OpenMultyPainter oldDelegate) =>
      oldDelegate.ringThin != ringThin ||
      oldDelegate.foreground != foreground;
}
