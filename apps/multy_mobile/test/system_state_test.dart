// Pins SystemState.fromJson and the uptimeHuman formatter. The former
// drives the "About this router" surface (model/firmware/serial on the
// overview + the Firmware tile), the latter the single-line summary
// on that card.

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/zapi_service.dart';

void main() {
  group('SystemState.fromJson', () {
    test('populates every field from a fully-formed system-state tree', () {
      final s = SystemState.fromJson({
        'platform': {
          'model-name': 'WSQ50',
          'software-version': 'V2.20(ABKJ.8)C0',
          'serial-number': 'S19Z0000001',
        },
        'clock': {
          'uptime': 93784, // 1d 2h 3m 4s
          'current-datetime': '2026-12-20T13:45:00Z',
        },
        'usage': {'cpu': 14, 'memory': 68},
      });
      expect(s.model, 'WSQ50');
      expect(s.firmware, 'V2.20(ABKJ.8)C0');
      expect(s.serial, 'S19Z0000001');
      expect(s.uptimeSeconds, 93784);
      expect(s.datetime, '2026-12-20T13:45:00Z');
      expect(s.cpuPercent, 14);
      expect(s.memPercent, 68);
    });

    test('missing nested objects coerce safely to "?" / 0 / empty', () {
      final s = SystemState.fromJson(const {});
      expect(s.model, '?');
      expect(s.firmware, '?');
      expect(s.serial, '?');
      expect(s.uptimeSeconds, 0);
      expect(s.datetime, isEmpty);
      expect(s.cpuPercent, 0);
      expect(s.memPercent, 0);
    });

    test('numeric usage fields accept both int and double', () {
      final s = SystemState.fromJson({
        'usage': {'cpu': 12.7, 'memory': 50.4},
      });
      // Truncates (toInt), not rounds — pins the current behaviour.
      expect(s.cpuPercent, 12);
      expect(s.memPercent, 50);
    });
  });

  group('SystemState.uptimeHuman', () {
    SystemState withUptime(int s) => SystemState.fromJson({
          'clock': {'uptime': s},
        });

    test('days present → "Xd Yh" (minutes dropped)', () {
      expect(withUptime(1 * 86400 + 5 * 3600 + 30 * 60).uptimeHuman, '1d 5h');
    });

    test('hours only → "Xh Ym"', () {
      expect(withUptime(5 * 3600 + 30 * 60).uptimeHuman, '5h 30m');
    });

    test('under an hour → "Xm"', () {
      expect(withUptime(45 * 60).uptimeHuman, '45m');
    });

    test('exactly 0 → "0m" (acceptable; router never reports mid-boot)', () {
      expect(withUptime(0).uptimeHuman, '0m');
    });
  });

  group('SystemState.toJson', () {
    test('round-trips through fromJson without losing a field', () {
      final original = SystemState.fromJson({
        'platform': {
          'model-name': 'WSQ50',
          'software-version': 'V2.20(ABKJ.8)C0',
          'serial-number': 'S19Z0000001',
        },
        'clock': {'uptime': 93784, 'current-datetime': '2026-12-20T13:45:00Z'},
        'usage': {'cpu': 14, 'memory': 68},
      });
      final round = SystemState.fromJson(original.toJson());
      expect(round.model, original.model);
      expect(round.firmware, original.firmware);
      expect(round.serial, original.serial);
      expect(round.uptimeSeconds, original.uptimeSeconds);
      expect(round.datetime, original.datetime);
      expect(round.cpuPercent, original.cpuPercent);
      expect(round.memPercent, original.memPercent);
    });
  });
}
