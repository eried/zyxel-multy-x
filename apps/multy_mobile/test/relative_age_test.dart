import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/ui_tokens.dart';

/// Pure-function tests for the freshness label used by 8 screens
/// (Site, Mesh, Devices, WiFi + the cached-snapshot and
/// router-picker subtitle paths). Boundary cases that a future
/// refactor could regress silently, since the only existing
/// validation was "looks fine when I ran it".
void main() {
  group('relativeAge', () {
    DateTime secondsAgo(int s) =>
        DateTime.now().subtract(Duration(seconds: s));

    test('<60s renders as "just now"', () {
      expect(relativeAge(secondsAgo(0)), 'just now');
      expect(relativeAge(secondsAgo(1)), 'just now');
      expect(relativeAge(secondsAgo(59)), 'just now');
    });

    test('future timestamps also fall under "just now" (no negative labels)',
        () {
      expect(
          relativeAge(DateTime.now().add(const Duration(seconds: 30))),
          'just now');
    });

    test('60s is the "1 min ago" boundary', () {
      expect(relativeAge(secondsAgo(60)), '1 min ago');
    });

    test('minutes bucket: 1..59', () {
      expect(relativeAge(secondsAgo(120)), '2 min ago');
      expect(relativeAge(secondsAgo(1500)), '25 min ago');
      expect(relativeAge(secondsAgo(3599)), '59 min ago');
    });

    test('3600s is the "1 h ago" boundary', () {
      expect(relativeAge(secondsAgo(3600)), '1 h ago');
    });

    test('hours bucket beyond 24 keeps counting in hours', () {
      expect(relativeAge(secondsAgo(7200)), '2 h ago');
      expect(relativeAge(secondsAgo(86400)), '24 h ago');
      expect(relativeAge(secondsAgo(180000)), '50 h ago');
    });
  });
}
