// Pins the WiFi-network grouping rules: same SSID across radios
// collapses to one network, guest sorts after main, backhaul sorts
// last. The stock app and OpenMulty's WiFi screen both depend on
// this ordering — reshuffling it mid-list looks like a bug on the
// router's end.
//
// Also pins WifiBss.fromJson's admin-status parsing: ietf-interfaces
// emits "up"/"down" strings, not a boolean `enabled` — reading the
// wrong key made every network look disabled.

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/zapi_service.dart';

WifiBss _bss({
  required String ssid,
  required String baseRadio,
  String mode = 'ap',
  bool enabled = true,
  String passphrase = 'secret',
}) =>
    WifiBss(
      interfaceName: 'ath$ssid',
      ssid: ssid,
      passphrase: passphrase,
      security: 'WPA2-Personal',
      baseRadio: baseRadio,
      ssidMode: mode,
      enabled: enabled,
    );

void main() {
  test('same SSID on 2.4 + 5 GHz collapses to one network', () {
    final out = groupWifiBssByNetwork([
      _bss(ssid: 'Home', baseRadio: 'wifi0'),
      _bss(ssid: 'Home', baseRadio: 'wifi1'),
    ]);
    expect(out, hasLength(1));
    expect(out.first.ssid, 'Home');
    expect(out.first.bands, ['2.4 GHz', '5 GHz']);
  });

  test('both 5 GHz radios dedupe to a single "5 GHz" band label', () {
    final out = groupWifiBssByNetwork([
      _bss(ssid: 'Home', baseRadio: 'wifi1'),
      _bss(ssid: 'Home', baseRadio: 'wifi2'),
    ]);
    expect(out.first.bands, ['5 GHz']);
  });

  test('"enabled" is any-true across the group (OR, not AND)', () {
    final out = groupWifiBssByNetwork([
      _bss(ssid: 'Home', baseRadio: 'wifi0', enabled: false),
      _bss(ssid: 'Home', baseRadio: 'wifi1', enabled: true),
    ]);
    expect(out.first.enabled, isTrue);
  });

  test('sort order: main first, guest next, backhaul last', () {
    // Shuffled input to prove the sort does the work (not insertion).
    final out = groupWifiBssByNetwork([
      _bss(ssid: 'WSQ50-backhaul', baseRadio: 'wifi1', mode: 'station'),
      _bss(ssid: 'Home-Guest', baseRadio: 'wifi0'),
      _bss(ssid: 'Home', baseRadio: 'wifi0'),
    ]);
    expect(out.map((n) => n.ssid).toList(),
        ['Home', 'Home-Guest', 'WSQ50-backhaul']);
    expect(out.last.isBackhaul, isTrue);
  });

  test('alphabetical fallback among peers of the same category', () {
    final out = groupWifiBssByNetwork([
      _bss(ssid: 'Zebra', baseRadio: 'wifi0'),
      _bss(ssid: 'Alpha', baseRadio: 'wifi0'),
      _bss(ssid: 'Mango', baseRadio: 'wifi0'),
    ]);
    expect(out.map((n) => n.ssid).toList(), ['Alpha', 'Mango', 'Zebra']);
  });

  test('empty SSID entries are dropped (hidden/unused BSSes)', () {
    final out = groupWifiBssByNetwork([
      _bss(ssid: '', baseRadio: 'wifi0'),
      _bss(ssid: 'Home', baseRadio: 'wifi0'),
    ]);
    expect(out, hasLength(1));
    expect(out.first.ssid, 'Home');
  });

  group('WifiBss.fromJson admin-status', () {
    Map<String, dynamic> base({
      String? adminStatus,
      bool? legacyEnabled,
    }) => <String, dynamic>{
          'name': 'ath0',
          'if-ssid:ssid': 'Home',
          'if-ssid:base-interface': 'wifi0',
          'if-ssid:security': 'WPA2-Personal',
          'if-ssid:ssid-mode': 'ap',
          'admin-status': ?adminStatus,
          'enabled': ?legacyEnabled,
        };

    test('admin-status "up" → enabled: true', () {
      expect(WifiBss.fromJson(base(adminStatus: 'up')).enabled, isTrue);
    });

    test('admin-status "down" → enabled: false', () {
      expect(WifiBss.fromJson(base(adminStatus: 'down')).enabled, isFalse);
    });

    test('legacy boolean enabled: true still honored (firmware extension)', () {
      expect(WifiBss.fromJson(base(legacyEnabled: true)).enabled, isTrue);
    });

    test('neither field present → enabled: false (safe default)', () {
      expect(WifiBss.fromJson(base()).enabled, isFalse);
    });
  });

  group('WifiBss.toJson', () {
    test('round-trips SSID, passphrase, security, radio, mode, enabled', () {
      final original = _bss(
        ssid: 'Home',
        baseRadio: 'wifi1',
        mode: 'ap',
        enabled: true,
        passphrase: 'correct-horse-battery-staple',
      );
      final round = WifiBss.fromJson(original.toJson());
      expect(round.ssid, original.ssid);
      expect(round.baseRadio, original.baseRadio);
      expect(round.ssidMode, original.ssidMode);
      expect(round.enabled, original.enabled);
      expect(round.passphrase, original.passphrase);
      expect(round.security, original.security);
    });

    test('disabled BSS round-trips as admin-status down', () {
      final original = _bss(ssid: 'Guest', baseRadio: 'wifi1', enabled: false);
      final round = WifiBss.fromJson(original.toJson());
      expect(round.enabled, isFalse);
    });
  });
}
