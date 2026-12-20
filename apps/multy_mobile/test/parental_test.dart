import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/parental_screen.dart';

void main() {
  group('parseMacFilter', () {
    test('empty object → disabled, no rules', () {
      final r = parseMacFilter({});
      expect(r.enabled, false);
      expect(r.rules, isEmpty);
    });

    test('bare rule list', () {
      final r = parseMacFilter({
        'enabled': true,
        'rule': [
          {
            'mac-address': 'aa:bb:cc:dd:ee:ff',
            'action': 'deny',
            'name': 'Kid tablet',
          },
          {'mac-address': '11:22:33:44:55:66', 'action': 'deny'},
        ],
      });
      expect(r.enabled, true);
      expect(r.rules, hasLength(2));
      expect(r.rules.first.mac, 'aa:bb:cc:dd:ee:ff');
      expect(r.rules.first.name, 'Kid tablet');
      expect(r.rules.first.isBlock, true);
      expect(r.rules[1].name, isNull);
    });

    test('wrapped rule list (stock-app shape)', () {
      final r = parseMacFilter({
        'enabled': true,
        'rule': {
          'rule': [
            {'mac-address': 'aa:bb:cc:dd:ee:ff', 'action': 'deny'}
          ]
        }
      });
      expect(r.rules, hasLength(1));
      expect(r.rules.first.mac, 'aa:bb:cc:dd:ee:ff');
    });

    test('tolerates `mac` alias key', () {
      final r = parseMacFilter({
        'enabled': false,
        'rule': [
          {'mac': 'de:ad:be:ef:00:01', 'action': 'allow'}
        ],
      });
      expect(r.rules.first.mac, 'de:ad:be:ef:00:01');
      expect(r.rules.first.isBlock, false);
    });

    test('toJson round-trip preserves mac/action/name', () {
      const rule = MacFilterRule(
          mac: 'aa:bb:cc:dd:ee:ff', action: 'deny', name: 'Kid');
      final back = MacFilterRule.fromJson(rule.toJson());
      expect(back.mac, rule.mac);
      expect(back.action, rule.action);
      expect(back.name, rule.name);
    });
  });
}
