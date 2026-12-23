// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/ui_tokens.dart';

void main() {
  testWidgets('the strip under a title names a saved copy, or is just the bar',
      (tester) async {
    Widget app(DateTime? at) => MaterialApp(
        home: Scaffold(
            appBar: AppBar(
                title: const Text('WiFi'),
                bottom: loadingBar(false, savedAt: at))));

    await tester.pumpWidget(
        app(DateTime.now().subtract(const Duration(minutes: 5))));
    expect(find.textContaining('Saved copy from'), findsOneWidget);
    // Beside nothing: the title stands alone.
    expect(find.text('WiFi'), findsOneWidget);

    expect(savedCopyLabel(DateTime.now()), 'Saved copy from a moment ago');

    await tester.pumpWidget(app(null));
    expect(find.textContaining('Saved copy'), findsNothing);
  });
}
