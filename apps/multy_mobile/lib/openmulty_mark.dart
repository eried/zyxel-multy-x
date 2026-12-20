// OpenMulty wordmark — matches the chosen icon in the Design Director
// (classic_cyan ring with thin stroke, OPEN/line/MULTY stacked). Drawn
// from code so the exact spec is in one place and we can later rasterise
// it to PNG for the Android/iOS launcher icons.

import 'package:flutter/material.dart';

class OpenMultyMark extends StatelessWidget {
  const OpenMultyMark({super.key, this.size = 96, this.ringThin = true});
  final double size;
  final bool ringThin;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _OpenMultyPainter(ringThin: ringThin)),
    );
  }
}

class _OpenMultyPainter extends CustomPainter {
  _OpenMultyPainter({required this.ringThin});
  final bool ringThin;

  static const _ringStart = Color(0xFF67E8F9);
  static const _ringEnd = Color(0xFF3B82F6);
  static const _fg = Color(0xFF1A1F2E);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = Offset(size.width / 2, size.height / 2);

    final discPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.3, -0.4),
        colors: const [Color(0xFFFFFFFF), Color(0xFFEEF0F6), Color(0xFFD8DDE8)],
        stops: const [0.0, 0.65, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: s / 2));
    canvas.drawCircle(center, s / 2, discPaint);

    final ringRadius = s * (28 / 68);
    final ringWidth = ringThin ? s * (2 / 68) : s * (6 / 68);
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
        width: s * (32 / 68),
        height: 1,
      ))
      ..strokeWidth = s * (0.9 / 68)
      ..strokeCap = StrokeCap.round;
    final lineY = center.dy + s * ((34 - 34) / 68);
    canvas.drawLine(
      Offset(center.dx - s * (16 / 68), lineY),
      Offset(center.dx + s * (16 / 68), lineY),
      linePaint,
    );

    _drawWord(canvas, "OPEN",
        center: Offset(center.dx, center.dy + s * ((32 - 34) / 68)),
        fontSize: s * (8 / 68),
        weight: FontWeight.w600,
        targetWidth: s * (36 / 68));
    _drawWord(canvas, "MULTY",
        center: Offset(center.dx, center.dy + s * ((44 - 34) / 68)),
        fontSize: s * (14 / 68),
        weight: FontWeight.w900,
        targetWidth: s * (36 / 68));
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
        color: _fg,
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
      oldDelegate.ringThin != ringThin;
}
