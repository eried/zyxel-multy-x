import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/main.dart';

void main() {
  test('reservation row counts, or says what the screen is for', () {
    expect(reservedSummary(null), 'Keep a device on the same address');
    expect(reservedSummary(0), 'No device has a fixed address');
    expect(reservedSummary(1), '1 device keeps its address');
    expect(reservedSummary(3), '3 devices keep their address');
  });

  test('port row counts, or says what the screen is for', () {
    expect(portSummary(null), 'Let the internet reach a device');
    expect(portSummary(0), 'No ports open');
    expect(portSummary(1), '1 port open');
    expect(portSummary(5), '5 ports open');
  });
}
