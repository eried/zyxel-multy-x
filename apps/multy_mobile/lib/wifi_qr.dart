// The "scan to join" code for a WiFi network.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'qr_code.dart';

/// Shows [ssid]'s join code. A phone camera pointed at it offers to
/// join the network, so nobody has to type the password.
Future<void> showWifiQr(BuildContext context,
    {required String ssid, required String password}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ssid, textAlign: TextAlign.center),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        QrView(text: wifiQrText(ssid: ssid, password: password), size: 232),
        const SizedBox(height: 16),
        Text('Point a phone camera at this code to join.',
            textAlign: TextAlign.center,
            style: TextStyle(
                color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
      ],
    ),
  );
}

/// A QR code for [text], always dark on white with the quiet border
/// scanners need, whatever the app theme.
class QrView extends StatelessWidget {
  const QrView({super.key, required this.text, required this.size});

  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'QR code',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CustomPaint(
          size: Size.square(size),
          painter: _QrPainter(QrCode.encode(text)),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.code);

  final QrCode code;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    // Four modules of white all round, as the standard asks.
    final cell = size.shortestSide / (code.size + 8);
    final dark = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var y = 0; y < code.size; y++) {
      for (var x = 0; x < code.size; x++) {
        if (!code.dark(x, y)) continue;
        // Edges land on whole pixels' worth of the same grid, and each
        // cell overlaps the next a hair so no white seams show.
        canvas.drawRect(
            Rect.fromLTWH((x + 4) * cell, (y + 4) * cell, cell + 0.3, cell + 0.3),
            dark);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.code != code;
}
