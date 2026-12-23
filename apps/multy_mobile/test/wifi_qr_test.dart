// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/wifi_qr.dart';

void main() {
  testWidgets('the join code opens with the network name and closes',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () =>
              showWifiQr(context, ssid: 'Test Net', password: 'hunter22'),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Test Net'), findsOneWidget);
    expect(find.byType(QrView), findsOneWidget);
    expect(tester.getSize(find.byType(QrView)), const Size.square(232));
    // The password itself is never written on the dialog.
    expect(find.textContaining('hunter22'), findsNothing);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(QrView), findsNothing);
  });
}
