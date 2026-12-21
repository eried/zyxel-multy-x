// Single source for signal-quality color and labels. The mesh canvas
// (link-stroke color, client ring color), the floating legend on that
// canvas, and anywhere else that eyeballs RSSI go through here — so
// we can't ship a legend that disagrees with what the user sees on
// the graph.
//
// Thresholds come from the Multy stock app's own bars-to-RSSI mapping:
// 70+ = full, 50+ = good, 30+ = weak, otherwise "very weak". The <30%
// band used to be called "Offline" here, but that clashed with the
// operational "device is offline" concept used elsewhere in the app;
// kept the enum tag `offline` to avoid churn, surface label is
// "Very weak".

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

enum SignalBand { strong, good, weak, offline }

class SignalBandSpec {
  const SignalBandSpec({
    required this.band,
    required this.label,
    required this.color,
  });
  final SignalBand band;
  final String label;
  final Color color;
}

const signalBands = <SignalBandSpec>[
  SignalBandSpec(
      band: SignalBand.strong,
      label: 'Strong',
      color: Color(0xFF16A34A)),
  SignalBandSpec(
      band: SignalBand.good,
      label: 'Good',
      color: Color(0xFFCA8A04)),
  SignalBandSpec(
      band: SignalBand.weak,
      label: 'Weak',
      color: Color(0xFFE11D48)),
  SignalBandSpec(
      band: SignalBand.offline,
      label: 'Very weak',
      color: Color(0xFF9CA3AF)),
];

SignalBand signalBandFor(int? rssi) {
  final v = rssi ?? 0;
  if (v >= 70) return SignalBand.strong;
  if (v >= 50) return SignalBand.good;
  if (v >= 30) return SignalBand.weak;
  return SignalBand.offline;
}

SignalBandSpec signalSpecFor(int? rssi) =>
    signalBands.firstWhere((s) => s.band == signalBandFor(rssi));

Color signalColorFor(int? rssi) => signalSpecFor(rssi).color;
