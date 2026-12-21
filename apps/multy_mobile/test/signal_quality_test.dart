// Pins the four RSSI thresholds and the colors they map to. The mesh
// legend and the link coloring both go through signalBandFor/
// signalColorFor; if the thresholds move the test fails loudly rather
// than the UI silently lying to a user watching bars.

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/signal_quality.dart';

void main() {
  test('threshold edges', () {
    expect(signalBandFor(100), SignalBand.strong);
    expect(signalBandFor(70), SignalBand.strong);   // boundary
    expect(signalBandFor(69), SignalBand.good);
    expect(signalBandFor(50), SignalBand.good);     // boundary
    expect(signalBandFor(49), SignalBand.weak);
    expect(signalBandFor(30), SignalBand.weak);     // boundary
    expect(signalBandFor(29), SignalBand.offline);
    expect(signalBandFor(0), SignalBand.offline);
    expect(signalBandFor(null), SignalBand.offline); // unknown → offline
  });

  test('colors are the stock-app palette', () {
    expect(signalColorFor(80), const Color(0xFF16A34A));
    expect(signalColorFor(60), const Color(0xFFCA8A04));
    expect(signalColorFor(40), const Color(0xFFE11D48));
    expect(signalColorFor(10), const Color(0xFF9CA3AF));
  });

  test('legend list order is strong → very weak (left-to-right)', () {
    expect(signalBands.map((s) => s.band).toList(),
        [SignalBand.strong, SignalBand.good, SignalBand.weak, SignalBand.offline]);
  });

  test('legend labels avoid the "Offline" collision with operational state', () {
    // The <30% band used to be labeled "Offline", which collided with
    // the operational "device is offline" concept the Mesh filter chip
    // uses. If anyone retitles it back to "Offline" this test fails so
    // the terminology stays consistent across the app.
    expect(signalBands.map((s) => s.label).toList(),
        ['Strong', 'Good', 'Weak', 'Very weak']);
  });
}
