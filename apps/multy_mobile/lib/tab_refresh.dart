// Keeps the four home tabs from showing old data.
//
// The tabs stay mounted (IndexedStack), so each one reads the router
// once at start and then sits on that snapshot. Coming back to a tab,
// or back to the app, after a while showed data that could be an hour
// old with no sign that it was. A tab now reads again when it is
// shown and its last read is older than [tabStaleAfter], and keeps
// doing so for as long as it stays on screen.

import 'dart:async';

import 'package:flutter/widgets.dart';

/// Index of the bottom tab on screen.
final activeTab = ValueNotifier<int>(0);

/// How old a tab's data may get before showing the tab reads again.
const tabStaleAfter = Duration(minutes: 1);

bool isStale(DateTime? readAt, DateTime now) =>
    readAt == null || now.difference(readAt) >= tabStaleAfter;

mixin RefreshWhenShown<T extends StatefulWidget> on State<T> {
  /// This tab's position in the bottom bar.
  int get tabIndex;

  /// When the router was last read; null if never, or if the screen
  /// is still showing a saved copy.
  DateTime? get lastRead;

  /// A read is already running.
  bool get refreshing;

  void refreshNow();

  late final AppLifecycleListener _lifecycle;

  // While a tab stays on screen it keeps itself current, so nobody
  // has to ask for a refresh (the mesh map cannot even be pulled down).
  Timer? _keepCurrent;

  @override
  void initState() {
    super.initState();
    activeTab.addListener(refreshIfStale);
    _lifecycle = AppLifecycleListener(onResume: refreshIfStale);
    _keepCurrent = Timer.periodic(const Duration(seconds: 20), (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) {
        refreshIfStale();
      }
    });
  }

  @override
  void dispose() {
    activeTab.removeListener(refreshIfStale);
    _lifecycle.dispose();
    _keepCurrent?.cancel();
    super.dispose();
  }

  void refreshIfStale() {
    if (!mounted || refreshing || activeTab.value != tabIndex) return;
    // A dialog or another screen is on top: leave the router to it.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (isStale(lastRead, DateTime.now())) refreshNow();
  }
}
