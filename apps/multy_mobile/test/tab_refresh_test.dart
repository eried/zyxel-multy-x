// A home tab reads the router again when it is shown with old data.
// The tabs stay mounted, so without this a tab left alone for an hour
// came back showing the hour-old list.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/tab_refresh.dart';

class _Tab extends StatefulWidget {
  const _Tab({super.key});
  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> with RefreshWhenShown<_Tab> {
  int reads = 0;
  DateTime? readAt;
  bool busy = false;

  @override
  int get tabIndex => 2;
  @override
  DateTime? get lastRead => readAt;
  @override
  bool get refreshing => busy;
  @override
  void refreshNow() => reads++;

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  test('isStale: never read, or read a minute or more ago', () {
    final now = DateTime(2026, 1, 1, 12);
    expect(isStale(null, now), isTrue);
    expect(isStale(now.subtract(const Duration(seconds: 59)), now), isFalse);
    expect(isStale(now.subtract(tabStaleAfter), now), isTrue);
  });

  testWidgets('showing a tab with old data reads again, fresh data does not',
      (tester) async {
    activeTab.value = 0;
    final key = GlobalKey<_TabState>();
    await tester.pumpWidget(MaterialApp(home: _Tab(key: key)));
    final s = key.currentState!;

    // Old data, but another tab is showing.
    s.readAt = DateTime.now().subtract(const Duration(minutes: 58));
    activeTab.value = 1;
    expect(s.reads, 0);

    // This tab is shown: old data is read again.
    activeTab.value = 2;
    expect(s.reads, 1);

    // Fresh data is left alone.
    s.readAt = DateTime.now();
    activeTab.value = 0;
    activeTab.value = 2;
    expect(s.reads, 1);

    // A read already running is not doubled.
    s.readAt = null;
    s.busy = true;
    activeTab.value = 0;
    activeTab.value = 2;
    expect(s.reads, 1);
  });

  testWidgets('coming back to the app reads the shown tab again',
      (tester) async {
    activeTab.value = 2;
    final key = GlobalKey<_TabState>();
    await tester.pumpWidget(MaterialApp(home: _Tab(key: key)));
    final s = key.currentState!;
    s.readAt = DateTime.now().subtract(const Duration(minutes: 5));

    for (final st in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(st);
    }
    expect(s.reads, 1);
  });

  testWidgets('a dialog on top holds the read back', (tester) async {
    activeTab.value = 0;
    final key = GlobalKey<_TabState>();
    await tester.pumpWidget(MaterialApp(home: _Tab(key: key)));
    final s = key.currentState!;
    showDialog<void>(
        context: key.currentContext!,
        builder: (_) => const AlertDialog(title: Text('Details')));
    await tester.pumpAndSettle();

    activeTab.value = 2;
    expect(s.reads, 0);
  });
}
