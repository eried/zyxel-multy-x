// Pins PortForwardStatus.fromJson + PortForwardRule.fromJson, the
// parsers behind the port-forward list. The rules list is rendered in
// service-index order so toggling one does not reshuffle the view.

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/zapi_service.dart';

void main() {
  group('PortForwardRule.fromJson', () {
    test('every field populated', () {
      final r = PortForwardRule.fromJson({
        'service-index': 3,
        'service': 'HTTPS',
        'protocol': 'TCP',
        'external-port': 443,
        'internal-port': 8443,
        'local-ip': '192.168.212.42',
        'enable': true,
      });
      expect(r.index, 3);
      expect(r.service, 'HTTPS');
      expect(r.protocol, 'TCP');
      expect(r.externalPort, 443);
      expect(r.internalPort, 8443);
      expect(r.localIp, '192.168.212.42');
      expect(r.enabled, isTrue);
    });

    test('missing fields coerce to 0 / empty / false', () {
      final r = PortForwardRule.fromJson(const {});
      expect(r.index, 0);
      expect(r.service, isEmpty);
      expect(r.enabled, isFalse);
    });

    test('enable: only honours boolean true', () {
      expect(PortForwardRule.fromJson({'enable': true}).enabled, isTrue);
      expect(PortForwardRule.fromJson({'enable': 'true'}).enabled, isFalse);
      expect(PortForwardRule.fromJson({'enable': 1}).enabled, isFalse);
    });
  });

  group('PortForwardStatus.fromJson', () {
    test('rules sort by service-index regardless of input order', () {
      final s = PortForwardStatus.fromJson({
        'port-forward-enable': true,
        'port-forward-rules': [
          {'service-index': 7, 'service': 'G'},
          {'service-index': 2, 'service': 'B'},
          {'service-index': 5, 'service': 'E'},
        ],
      });
      expect(s.rules.map((r) => r.index), [2, 5, 7]);
      expect(s.rules.map((r) => r.service), ['B', 'E', 'G']);
      expect(s.enabled, isTrue);
    });

    test('non-list rules field → empty list, no crash', () {
      final s = PortForwardStatus.fromJson({
        'port-forward-enable': false,
        'port-forward-rules': null,
      });
      expect(s.rules, isEmpty);
      expect(s.enabled, isFalse);
    });

    test('non-map entries in rules list are skipped', () {
      final s = PortForwardStatus.fromJson({
        'port-forward-rules': ['not a map', 42, null],
      });
      expect(s.rules, isEmpty);
    });

    test('missing port-forward-enable → enabled: false', () {
      final s = PortForwardStatus.fromJson(const {});
      expect(s.enabled, isFalse);
    });
  });
}
