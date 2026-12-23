// The home tabs overlap in what they read (Site, Mesh and Devices all
// want the client list). The service shares one answer between them
// instead of asking the router once per tab, and forgets it on a write.

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_zapi/multy_zapi.dart';
import 'package:multy_mobile/zapi_service.dart';

class _Transport implements ZapiTransport {
  final sent = <Map<String, dynamic>>[];
  bool fail = false;

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
    sent.add(body);
    if (fail) throw ZapiTransportError('down');
    return {
      'rpc-reply': {
        'status': 'SUCCESS',
        'data': [
          {
            'network-devices': {
              'device': [
                {'id': 'aa:aa:aa:00:00:01', 'alive-status': true},
              ],
            },
          },
        ],
      },
    };
  }

  @override
  Future<void> close() async {}
}

ZapiService _mk(ZapiTransport t) => ZapiService(
      session: CloudSession(
        tokens: AccessTokens(
            accessToken: '',
            refreshToken: '',
            expiresIn: 0,
            createdAt: 0,
            tokenType: 'bearer'),
        uuid: 'test',
        account: CloudAccountInfo(
            cloudId: '',
            email: '',
            authenticationToken: '',
            xmppJid: 'x@test',
            xmppPassword: '',
            xmppIpAddresses: const []),
        savedAt: DateTime.now(),
      ),
      routerJid: 'router@test/x',
      transportOverride: () => t,
    );

void main() {
  test('tabs asking for the client list together share one request',
      () async {
    final t = _Transport();
    final s = _mk(t);
    final got = await Future.wait(
        [s.fetchNetworkDevices(), s.fetchNetworkDevices()]);
    expect(t.sent, hasLength(1));
    expect(got[0].single.mac, got[1].single.mac);

    // A tab that asks a moment later gets the same answer too.
    await s.fetchNetworkDevices();
    expect(t.sent, hasLength(1));
  });

  test('a write makes the next read ask the router again', () async {
    final t = _Transport();
    final s = _mk(t);
    await s.fetchNetworkDevices();
    await s.setUpnpEnabled(true);
    final before = t.sent.length;
    await s.fetchNetworkDevices();
    expect(t.sent, hasLength(before + 1));
  });

  test('a failed read is not kept', () async {
    final t = _Transport()..fail = true;
    final s = _mk(t);
    await expectLater(s.fetchNetworkDevices(), throwsA(anything));
    t.fail = false;
    expect(await s.fetchNetworkDevices(), hasLength(1));
  });
}
