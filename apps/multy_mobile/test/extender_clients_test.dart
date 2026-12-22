// Which unit a client is on. The WSQ50's client list never says, so
// the mesh map works it out from the main unit's own station lists.

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/zapi_service.dart';

ConnectedDevice _d(String mac,
        {bool online = true, String conn = 'wifi', String type = 'client'}) =>
    ConnectedDevice.fromJson({
      'id': mac,
      'alive-status': online,
      'connection-type': conn,
      'device-type': type,
    });

void main() {
  test('mainUnitStations collects every SSID client list, lower-case', () {
    final got = mainUnitStations({
      'interface': [
        {'name': 'wifi0'},
        {
          'name': 'ath0',
          'if-ssid:client-list': [
            {'if-ssid:macaddress': 'AA:AA:AA:00:00:01'},
            {'if-ssid:macaddress': 'aa:aa:aa:00:00:02'},
          ],
        },
        {
          'name': 'ath10',
          'if-ssid:client-list': [
            {'if-ssid:macaddress': 'aa:aa:aa:00:00:03'},
          ],
        },
      ],
    });
    expect(got,
        {'aa:aa:aa:00:00:01', 'aa:aa:aa:00:00:02', 'aa:aa:aa:00:00:03'});
  });

  test('online WiFi clients the main unit does not list go to the extender',
      () {
    final out = assignToExtender(
      [
        _d('aa:aa:aa:00:00:01'), // on the main unit
        _d('AA:AA:AA:00:00:09'), // not listed: on the extender
        _d('aa:aa:aa:00:00:08', online: false), // offline: unknown
        _d('aa:aa:aa:00:00:07', conn: 'ethernet'), // wired
        _d('aa:aa:aa:00:00:ec', type: 'l2-device'), // the extender itself
      ],
      {'aa:aa:aa:00:00:01'},
      'aa:aa:aa:00:00:ec',
    );
    expect([for (final d in out) d.alMac],
        ['', 'aa:aa:aa:00:00:ec', '', '', '']);
  });

  test('no station list from the router leaves everyone where they were', () {
    final devs = [_d('aa:aa:aa:00:00:09')];
    expect(assignToExtender(devs, const {}, 'aa:aa:aa:00:00:ec').single.alMac,
        '');
  });
}
