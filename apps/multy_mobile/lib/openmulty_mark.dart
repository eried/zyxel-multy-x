// OpenMulty wordmark: a single multicolor ring with OPEN stacked above
// MULTY inside it. No horizontal line between the words. No disc behind
// the ring; on the launcher the adaptive icon's flat background shows
// through, which matches the stock Multy look (one ring only).

// ignore: deprecated_member_use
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

    final ringRadius = s * (29 / 68);
    final ringWidth = ringThin ? s * (3 / 68) : s * (4 / 68);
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

    // OPEN (regular) over MULTY (bold), tight gap, whole block centered.
    const openFont = 10.5 / 68;
    const multyFont = 17.5 / 68;
    const gap = 1.2 / 68;
    const targetW = 38 / 68;

    final openH = s * openFont;    // approximate cap+descender span
    final multyH = s * multyFont;
    final span = openH + s * gap + multyH;
    final top = center.dy - span / 2;
    final openCy = top + openH / 2;
    final multyCy = top + openH + s * gap + multyH / 2;

    _drawWord(canvas, "OPEN",
        center: Offset(center.dx, openCy),
        fontSize: s * openFont,
        weight: FontWeight.w400,
        targetWidth: s * targetW);
    _drawWord(canvas, "MULTY",
        center: Offset(center.dx, multyCy),
        fontSize: s * multyFont,
        weight: FontWeight.w700,
        targetWidth: s * targetW);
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
