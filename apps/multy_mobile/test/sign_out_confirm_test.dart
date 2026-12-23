// Sign out sits alone in the top corner. A stray tap must not sign the
// user out, because getting back in needs the MyZyxel sign-in again.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/main.dart';

void main() {
  Future<int Function()> pump(WidgetTester tester) async {
    var signedOut = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => IconButton(
          icon: const Icon(Icons.logout),
          onPressed: () => confirmSignOut(context, () => signedOut++),
        ),
      ),
    ));
    await tester.tap(find.byIcon(Icons.logout));
    await tester.pumpAndSettle();
    return () => signedOut;
  }

  testWidgets('the icon alone does not sign out', (tester) async {
    final count = await pump(tester);
    expect(find.text('Sign out?'), findsOneWidget);
    expect(count(), 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(count(), 0);
  });

  testWidgets('confirming signs out once', (tester) async {
    final count = await pump(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(count(), 1);
  });
}
