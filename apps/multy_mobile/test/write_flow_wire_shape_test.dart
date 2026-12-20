import 'package:flutter_test/flutter_test.dart';
import 'package:multy_zapi/multy_zapi.dart';
import 'package:multy_mobile/zapi_service.dart';

/// Exercises every ZapiService write flow end-to-end through the public
/// API and asserts the JSON body that reaches the transport. These are
/// the exact bytes the Kotlin bridge would frame as `data_model` and the
/// mock_zyxel server would route.
///
/// Why bother with this *and* mock_zyxel? Together they're the full
/// equivalence of a hardware test:
///   - these tests prove the Dart layer builds the right wire
///   - mock_zyxel's smoke test proves the bridge speaks real XMPP
///   - a captured fixture proves the router accepts that wire
/// Three cheap tests substitute for one brittle HTC tap.

class _CapturingTransport implements ZapiTransport {
  final sent = <Map<String, dynamic>>[];
  Map<String, dynamic> reply = const {'rpc-reply': {'status': 'SUCCESS'}};

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
    sent.add(body);
    return reply;
  }

  @override
  Future<void> close() async {}
}

ZapiService _mkService(_CapturingTransport t) {
  // transportOverride wins before any session field is read, so these
  // are purely placeholders to satisfy the ctor.
  final session = CloudSession(
    tokens: AccessTokens(
        accessToken: '', refreshToken: '', expiresIn: 0, createdAt: 0, tokenType: 'bearer'),
    uuid: 'test',
    account: CloudAccountInfo(
        cloudId: '',
        email: '',
        authenticationToken: '',
        xmppJid: 'x@test',
        xmppPassword: '',
        xmppIpAddresses: const []),
    savedAt: DateTime.now(),
  );
  return ZapiService(
    session: session,
    routerJid: 'router@test/x',
    transportOverride: () => t,
  );
}

void main() {
  group('DHCP reservation writes', () {
    test('add passes op:replace with merged list including new entry',
        () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'data': [
              {
                'lan': {
                  'network': [
                    {
                      'opmode': {
                        'case_Router': {
                          'static-dhcp': {
                            'static-dhcp-table': [
                              {'mac': 'aa:aa:aa:aa:aa:aa', 'ip': '192.168.212.5'}
                            ]
                          }
                        }
                      }
                    }
                  ]
                }
              }
            ]
          }
        };
      final svc = _mkService(t);
      await svc.setDhcpReservation(
          mac: 'BB:BB:BB:BB:BB:BB', ipv4: '192.168.212.6', enabled: true);
      // first send = fetchDhcpReservations read, second = edit-config write
      expect(t.sent, hasLength(2));
      final write = t.sent[1]['rpc'] as Map<String, dynamic>;
      expect(write['operation'], 'edit-config');
      expect(write['edit-config-operation'], 'replace');
      final cfg = (write['params'] as Map)['config'] as List;
      final lan = cfg.first as Map<String, dynamic>;
      expect(lan['root'], 'lan');
      final table = (((lan['lan'] as Map)['network'] as List).first
              as Map)['opmode']['case_Router']['static-dhcp']['static-dhcp-table']
          as List;
      expect(table, hasLength(2));
      // Lowercases the MAC and preserves pre-existing entries.
      expect(table[0], {'mac': 'aa:aa:aa:aa:aa:aa', 'ip': '192.168.212.5'});
      expect(table[1], {'mac': 'bb:bb:bb:bb:bb:bb', 'ip': '192.168.212.6'});
    });

    test('remove passes op:replace with target entry filtered out',
        () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'data': [
              {
                'lan': {
                  'network': [
                    {
                      'opmode': {
                        'case_Router': {
                          'static-dhcp': {
                            'static-dhcp-table': [
                              {'mac': 'aa:aa:aa:aa:aa:aa', 'ip': '192.168.212.5'},
                              {'mac': 'bb:bb:bb:bb:bb:bb', 'ip': '192.168.212.6'},
                            ]
                          }
                        }
                      }
                    }
                  ]
                }
              }
            ]
          }
        };
      final svc = _mkService(t);
      await svc.setDhcpReservation(
          mac: 'BB:BB:BB:BB:BB:BB', ipv4: '192.168.212.6', enabled: false);
      final write = t.sent[1]['rpc'] as Map<String, dynamic>;
      expect(write['edit-config-operation'], 'replace',
          reason: 'default merge keeps removed entries → delete must use replace');
      final table = ((((write['params'] as Map)['config'] as List).first
                  as Map)['lan']['network'] as List)
          .first['opmode']['case_Router']['static-dhcp']['static-dhcp-table']
          as List;
      expect(table, hasLength(1));
      expect(table.first, {'mac': 'aa:aa:aa:aa:aa:aa', 'ip': '192.168.212.5'});
    });
  });

  group('Mac filter writes', () {
    test('setMacFilter uses op:replace on firewall namespace', () async {
      final t = _CapturingTransport();
      final svc = _mkService(t);
      await svc.setMacFilter(enabled: true, rules: [
        {'mac-address': 'aa:aa:aa:aa:aa:aa', 'action': 'deny', 'name': 'Kid'}
      ]);
      expect(t.sent, hasLength(1));
      final write = t.sent[0]['rpc'] as Map<String, dynamic>;
      expect(write['operation'], 'edit-config');
      expect(write['edit-config-operation'], 'replace');
      final cfg = ((write['params'] as Map)['config'] as List).first as Map;
      expect(cfg['root'], 'firewall');
      expect(cfg['firewall']['mac-filter']['enabled'], true);
      expect(cfg['firewall']['mac-filter']['rule'], hasLength(1));
      expect((cfg['firewall']['mac-filter']['rule'] as List).first,
          {'mac-address': 'aa:aa:aa:aa:aa:aa', 'action': 'deny', 'name': 'Kid'});
    });

    test('setMacFilter with empty rules clears the list', () async {
      final t = _CapturingTransport();
      await _mkService(t).setMacFilter(enabled: false, rules: const []);
      final write = t.sent[0]['rpc'] as Map<String, dynamic>;
      expect(write['edit-config-operation'], 'replace');
      final rules = (((((write['params'] as Map)['config'] as List)
              .first as Map)['firewall'] as Map)['mac-filter'] as Map)['rule']
          as List;
      expect(rules, isEmpty);
    });
  });

  group('Port-forward writes', () {
    test('addPortForward goes through the NAT add-rule RPC', () async {
      // rpc() unwraps `data[0][<root>]`, so give it a well-formed reply.
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'data': [
              {'add-rule': {'status': 'SUCCESS'}}
            ]
          }
        };
      await _mkService(t).addPortForward(
        service: 'openmulty-test',
        protocol: 'tcp',
        externalPort: 48080,
        internalPort: 48080,
        localIp: '192.168.212.39',
      );
      final write = t.sent[0]['rpc'] as Map<String, dynamic>;
      expect(write['operation'], 'rpc');
      // stock-app parity: NAT general namespace, add-rule root
      final params = write['params'] as Map;
      expect(params['root'], 'add-rule');
      expect(params['xmlns'], contains('nat-general'));
      final input = (params['add-rule'] as Map)['input'] as Map;
      expect(input['enable'], true);
      expect(input['protocol'], 'tcp');
      expect(input['service'], 'openmulty-test');
      expect(input['local-ip'], '192.168.212.39');
      expect(input['external-port'], 48080);
      expect(input['internal-port'], 48080);
      expect(input.containsKey('external-port-end'), isFalse,
          reason: 'router silently discards both ports when end is set');
    });

    test('removePortForward uses index, not service-index', () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'data': [
              {'remove-rule': {'status': 'SUCCESS'}}
            ]
          }
        };
      await _mkService(t).removePortForward(3);
      final params = (t.sent[0]['rpc'] as Map)['params'] as Map;
      expect(params['root'], 'remove-rule');
      final input = (params['remove-rule'] as Map)['input'] as Map;
      expect(input['index'], 3,
          reason: 'service-index was silently accepted but removed nothing');
    });
  });
}
