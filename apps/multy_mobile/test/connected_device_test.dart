// Pins ConnectedDevice.fromJson — the parser that drives the Devices
// screen and the per-node client clusters on the Mesh canvas. Routinely
// reshaped as we learn more fields (meshRole, representMac, …); these
// cases guard the shape we rely on.

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/zapi_service.dart';

ConnectedDevice _parse(Map<String, dynamic> j) => ConnectedDevice.fromJson(j);

void main() {
  group('ConnectedDevice.fromJson', () {
    test('mesh unit carries role/model/represent-mac from nested device', () {
      final d = _parse({
        'id': 'AA:BB:CC:DD:EE:01',
        'ipv4-address': '192.168.212.1',
        'alive-status': true,
        'device-name': 'Multy',
        'host-name': 'multy',
        'device-type': 'router',
        'connection-type': 'ethernet',
        'device': {
          'role': 'ROUTER',
          'model-name': 'WSQ50',
          'represent-mac': 'AA:BB:CC:DD:EE:FE',
        },
      });
      expect(d.isMeshUnit, isTrue);
      expect(d.meshRole, 'ROUTER');
      expect(d.meshModel, 'WSQ50');
      expect(d.representMac, 'AA:BB:CC:DD:EE:FE');
    });

    test('ordinary client has empty meshRole/meshModel/representMac', () {
      final d = _parse({
        'id': '11:22:33:44:55:66',
        'alive-status': true,
        'connection-type': 'wifi',
        'wifi-status': {'radio': '5g', 'rssi': 72},
      });
      expect(d.isMeshUnit, isFalse);
      expect(d.meshRole, isEmpty);
      expect(d.representMac, isEmpty);
    });

    test('displayName prefers device-name over host-name over MAC', () {
      expect(
          _parse({'id': 'MAC', 'device-name': 'Erwin iPhone'}).displayName,
          'Erwin iPhone');
      expect(_parse({'id': 'MAC', 'host-name': 'erwin-mbp'}).displayName,
          'erwin-mbp');
      expect(_parse({'id': 'MAC'}).displayName, 'MAC');
    });

    test('displayName skips a "*" placeholder in device-name', () {
      // Router's own synthetic placeholder for "unknown" — fall through.
      expect(
          _parse({'id': 'MAC', 'device-name': '*', 'host-name': 'hostname'})
              .displayName,
          'hostname');
    });

    test('radio getter: ethernet short-circuits to "Ethernet"', () {
      expect(_parse({'id': 'MAC', 'connection-type': 'ethernet'}).radio,
          'Ethernet');
    });

    test('radio getter: wifi with band + rssi reads "5g · 72%"', () {
      expect(
          _parse({
            'id': 'MAC',
            'connection-type': 'wifi',
            'wifi-status': {'radio': '5g', 'rssi': 72},
          }).radio,
          '5g · 72%');
    });

    test('is5G reads the radioBand (not the SSID)', () {
      expect(_parse({'id': 'M', 'wifi-status': {'radio': '5g'}}).is5G, isTrue);
      expect(_parse({'id': 'M', 'wifi-status': {'radio': '2.4g'}}).is5G,
          isFalse);
    });

    test('guest flag honored only when `guest: true` is set', () {
      expect(_parse({'id': 'M', 'guest': true}).guest, isTrue);
      expect(_parse({'id': 'M'}).guest, isFalse);
      // non-boolean truthy value does not count — the router emits a real bool.
      expect(_parse({'id': 'M', 'guest': 'true'}).guest, isFalse);
    });

    test('missing wifi-status does not crash', () {
      final d = _parse({'id': 'MAC', 'connection-type': 'wifi'});
      expect(d.radioBand, '');
      expect(d.rssi, isNull);
    });
  });

  group('ConnectedDevice.toJson', () {
    test('mesh unit round-trips including nested device subtree', () {
      final original = _parse({
        'id': 'AA:BB:CC:DD:EE:01',
        'ipv4-address': '192.168.212.1',
        'alive-status': true,
        'device-name': 'Multy',
        'host-name': 'multy',
        'device-type': 'router',
        'connection-type': 'ethernet',
        'host-type': 'router',
        'manufacturer': 'Zyxel',
        'os-type': 'linux',
        'al-mac': 'AA:BB:CC:DD:EE:FE',
        'device': {
          'role': 'ROUTER',
          'model-name': 'WSQ50',
          'represent-mac': 'AA:BB:CC:DD:EE:FE',
        },
      });
      final round = _parse(original.toJson());
      expect(round.mac, original.mac);
      expect(round.online, original.online);
      expect(round.name, original.name);
      expect(round.hostName, original.hostName);
      expect(round.ipv4, original.ipv4);
      expect(round.connectionType, original.connectionType);
      expect(round.alMac, original.alMac);
      expect(round.meshRole, original.meshRole);
      expect(round.meshModel, original.meshModel);
      expect(round.representMac, original.representMac);
    });

    test('wifi client with band + rssi round-trips', () {
      final original = _parse({
        'id': '11:22:33:44:55:66',
        'alive-status': true,
        'device-name': 'Phone',
        'connection-type': 'wifi',
        'host-type': 'phone',
        'manufacturer': 'Apple',
        'wifi-status': {'radio': '5g', 'rssi': 72},
      });
      final round = _parse(original.toJson());
      expect(round.radioBand, '5g');
      expect(round.rssi, 72);
      expect(round.hostType, 'phone');
      expect(round.manufacturer, 'Apple');
      expect(round.meshRole, isEmpty);
    });
    test('the extender listed among the clients counts as a mesh unit', () {
      final unit = _parse({
        'id': 'aa:bb:cc:00:00:ec',
        'alive-status': true,
        'device-name': 'Repeater',
        'host-name': 'WSQ20',
        'device-type': 'l2-device',
        'connection-type': 'wifi',
      });
      final client = _parse({
        'id': '11:22:33:44:55:66',
        'alive-status': true,
        'device-type': 'client',
      });
      expect(unit.isMeshUnit, isTrue);
      expect(_parse(unit.toJson()).isMeshUnit, isTrue);
      expect(client.isMeshUnit, isFalse);
    });
  });
}
