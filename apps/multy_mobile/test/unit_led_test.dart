import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/manage_screen.dart';

void main() {
  // Trimmed from a live WSQ50 + WSQ20 system-devices-state reply.
  final body = <String, dynamic>{
    'device': [
      {
        'role': 'Extender',
        'led': {'switch': 'Off'},
        'mac': 'BC:CF:4F:F4:5D:EC',
        'name': 'Repeater',
        'model-name': 'WSQ20',
      },
      {
        'role': 'Router',
        'led': {'switch': 'On'},
        'mac': 'BC:CF:4F:F4:A3:F8',
        'name': 'Main',
        'model-name': 'WSQ50',
      },
      {'role': 'Extender', 'mac': 'AA:AA:AA:AA:AA:AA', 'name': 'No led'},
    ],
  };

  test('one entry per unit that reports an LED switch, main router first', () {
    final units = unitLeds(body);
    expect(units.map((u) => u.label), ['Main (WSQ50)', 'Repeater (WSQ20)']);
    expect(units.map((u) => u.on), [true, false]);
    expect(units.first.mac, 'BC:CF:4F:F4:A3:F8');
  });

  test('no device list means no switches', () {
    expect(unitLeds(const {}), isEmpty);
  });
}
