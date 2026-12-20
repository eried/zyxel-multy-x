// Pins PairedDevice.fromJson and its displayName fallback. This parser
// reads the api-mycloud.zyxel.com /resource/1/device_list response, which
// drives the "pick your router" screen in the add-router flow. Zyxel
// does not document these field names, so the tests exist mostly so a
// field-name shift during a cloud upgrade is caught here instead of in
// a broken login flow.

import 'package:multy_zapi/multy_zapi.dart';
import 'package:test/test.dart';

PairedDevice _parse(Map<String, dynamic> j) => PairedDevice.fromJson(j);

void main() {
  group('PairedDevice.fromJson', () {
    test('populates every field verbatim', () {
      final d = _parse({
        'host_name': 'MyRouter',
        'model': 'WSQ50',
        'mac_address': 'AA:BB:CC:DD:EE:FF',
        'xmpp_account': 'abc@xmpp.zyxel.com',
        'firmware_ver': 'V2.20(ABKJ.8)C0',
        'wan_ip': '8.8.8.8',
        'online_status': 1,
        'is_owner': true,
      });
      expect(d.hostName, 'MyRouter');
      expect(d.model, 'WSQ50');
      expect(d.macAddress, 'AA:BB:CC:DD:EE:FF');
      expect(d.xmppAccount, 'abc@xmpp.zyxel.com');
      expect(d.firmwareVersion, 'V2.20(ABKJ.8)C0');
      expect(d.wanIp, '8.8.8.8');
      expect(d.onlineStatus, 1);
      expect(d.isOwner, isTrue);
      expect(d.isOnline, isTrue);
    });

    test('online_status == 0 → isOnline false', () {
      final d = _parse({'online_status': 0});
      expect(d.isOnline, isFalse);
    });

    test('online_status numeric non-zero → isOnline true', () {
      // Observed: sometimes 2 or 3 (per sync state). Anything non-zero counts.
      expect(_parse({'online_status': 2}).isOnline, isTrue);
    });

    test('missing fields coerce to empty strings and 0, not null', () {
      final d = _parse(const {});
      expect(d.hostName, isEmpty);
      expect(d.model, isEmpty);
      expect(d.macAddress, isEmpty);
      expect(d.xmppAccount, isEmpty);
      expect(d.firmwareVersion, isEmpty);
      expect(d.wanIp, isEmpty);
      expect(d.onlineStatus, 0);
      expect(d.isOwner, isFalse);
    });

    test('is_owner only honors boolean true (not string "true")', () {
      expect(_parse({'is_owner': true}).isOwner, isTrue);
      expect(_parse({'is_owner': 'true'}).isOwner, isFalse);
      expect(_parse({'is_owner': 1}).isOwner, isFalse);
    });
  });

  group('PairedDevice.displayName', () {
    test('user-set host_name wins', () {
      expect(_parse({'host_name': 'Kitchen', 'model': 'WSQ50'}).displayName,
          'Kitchen');
    });

    test('fallback is "<model>-<last-4-of-MAC>"', () {
      expect(
          _parse({'model': 'WSQ50', 'mac_address': 'AA:BB:CC:DD:EE:FF'})
              .displayName,
          'WSQ50-EEFF');
    });

    test('MAC-last-4 is uppercase even when the input is mixed case', () {
      expect(
          _parse({'model': 'WSQ20', 'mac_address': 'aa:bb:cc:dd:ab:cd'})
              .displayName,
          'WSQ20-ABCD');
    });

    test('model only, no MAC → model alone', () {
      expect(_parse({'model': 'WSQ50'}).displayName, 'WSQ50');
    });

    test('nothing at all → MAC (even if also empty)', () {
      expect(_parse(const {}).displayName, isEmpty);
    });

    test('short MAC (under 4 hex) falls back to model alone', () {
      // Should not substring out of range.
      expect(_parse({'model': 'WSQ50', 'mac_address': 'AB'}).displayName,
          'WSQ50');
    });
  });
}
