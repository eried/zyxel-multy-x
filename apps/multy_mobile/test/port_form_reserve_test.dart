// Opening a port from a device offers to reserve its address when the
// router has no reservation for it: the rule points at an address, and
// an unreserved device can be handed another one.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/main.dart';

Future<dynamic> _fillAndSave(WidgetTester tester,
    {required Future<bool>? unreserved,
    bool untick = false,
    String? changeIpTo}) async {
  dynamic result;
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          result = await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => EditPortForwardScreen(
                  presetIp: '192.168.212.50',
                  reserveMac: 'aa:bb:cc:00:00:01',
                  unreserved: unreserved)));
        },
        child: const Text('open'),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await tester.enterText(find.widgetWithText(TextField, 'Service'), 'Test');
  await tester.enterText(find.widgetWithText(TextField, 'WAN port'), '8080');
  await tester.enterText(find.widgetWithText(TextField, 'LAN port'), '80');
  if (changeIpTo != null) {
    await tester.enterText(
        find.widgetWithText(TextField, 'Local IP'), changeIpTo);
  }
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  if (untick) {
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
  }
  await tester.tap(find.text('Add rule'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('an unreserved device gets the offer, ticked by default',
      (tester) async {
    final r = await _fillAndSave(tester, unreserved: Future.value(true));
    expect(r.reserveMac, 'aa:bb:cc:00:00:01');
    expect(r.localIp, '192.168.212.50');
  });

  testWidgets('unticking it adds the rule alone', (tester) async {
    final r = await _fillAndSave(tester,
        unreserved: Future.value(true), untick: true);
    expect(r.reserveMac, isNull);
    expect(r.externalPort, 8080);
  });

  testWidgets('a device that is already reserved is not asked',
      (tester) async {
    final r = await _fillAndSave(tester, unreserved: Future.value(false));
    expect(find.byType(Checkbox), findsNothing);
    expect(r.reserveMac, isNull);
  });

  testWidgets('a different address is never reserved for the device',
      (tester) async {
    final r = await _fillAndSave(tester,
        unreserved: Future.value(true), changeIpTo: '192.168.212.99');
    expect(r.reserveMac, isNull);
    expect(r.localIp, '192.168.212.99');
  });
}
