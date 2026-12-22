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

/// Replies in order; the last one repeats once the script runs out.
class _ScriptedTransport implements ZapiTransport {
  _ScriptedTransport(this.replies);
  final List<Map<String, dynamic>> replies;
  final sent = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
    sent.add(body);
    return replies[sent.length <= replies.length
        ? sent.length - 1
        : replies.length - 1];
  }

  @override
  Future<void> close() async {}
}

ZapiService _mkService(ZapiTransport t) {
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
    // Stock app path: RPC add-static-ip carrying the WHOLE list, then a
    // read-back of the lan table to confirm the router stored it.
    Map<String, dynamic> lanReply(List<Map<String, String>> table) => {
          'rpc-reply': {
            'data': [
              {
                'lan': {
                  'network': [
                    {
                      'name': 'lan',
                      'opmode': {
                        'case_Router': {
                          'static-dhcp': {'static-dhcp-table': table}
                        }
                      }
                    }
                  ]
                }
              }
            ]
          }
        };
    const a = {'mac': 'aa:aa:aa:aa:aa:aa', 'ip': '192.168.212.5'};
    const b = {'mac': 'bb:bb:bb:bb:bb:bb', 'ip': '192.168.212.6'};

    List<dynamic> sentList(_ScriptedTransport t) {
      final rpc = t.sent[1]['rpc'] as Map<String, dynamic>;
      expect(rpc['operation'], 'rpc');
      expect(rpc.containsKey('edit-config-operation'), isFalse);
      final params = rpc['params'] as Map;
      expect(params['root'], 'add-static-ip');
      expect(params['xmlns'],
          'urn:zyxel:cpe:applications:zyxel-applications-dhcp-server');
      return (params['add-static-ip'] as Map)['input']['static-ip-list']
          as List;
    }

    setUp(() => dhcpVerifyDelay = Duration.zero);

    test('add sends every existing row plus the new one', () async {
      final t = _ScriptedTransport([
        lanReply([a]),
        const {'rpc-reply': {'status': 'SUCCESS'}},
        lanReply([a, b]),
      ]);
      await _mkService(t).setDhcpReservation(
          mac: 'BB:BB:BB:BB:BB:BB', ipv4: '192.168.212.6');
      expect(t.sent, hasLength(3));
      expect(sentList(t), [
        {
          'mac-addr': 'aa:aa:aa:aa:aa:aa',
          'ipv4-addr': '192.168.212.5',
          'is-static-ip': true
        },
        {
          'mac-addr': 'BB:BB:BB:BB:BB:BB',
          'ipv4-addr': '192.168.212.6',
          'is-static-ip': true
        },
      ]);
    });

    test('changing the IP replaces the row instead of adding a second',
        () async {
      const b2 = {'mac': 'bb:bb:bb:bb:bb:bb', 'ip': '192.168.212.99'};
      final t = _ScriptedTransport([
        lanReply([a, b]),
        const {'rpc-reply': {'status': 'SUCCESS'}},
        lanReply([a, b2]),
      ]);
      await _mkService(t).setDhcpReservation(
          mac: 'bb:bb:bb:bb:bb:bb', ipv4: '192.168.212.99');
      final list = sentList(t);
      expect(list, hasLength(2));
      expect(list[1]['ipv4-addr'], '192.168.212.99');
    });

    test('remove keeps the row but marks is-static-ip false', () async {
      final t = _ScriptedTransport([
        lanReply([a, b]),
        const {'rpc-reply': {'status': 'SUCCESS'}},
        lanReply([a]),
      ]);
      await _mkService(t).setDhcpReservation(
          mac: 'BB:BB:BB:BB:BB:BB', ipv4: '192.168.212.6', enabled: false);
      final list = sentList(t);
      expect(list, hasLength(2));
      expect(list[0]['is-static-ip'], true);
      expect(list[1]['is-static-ip'], false);
    });

    test('throws when the router accepts the write but does not store it',
        () async {
      final t = _ScriptedTransport([
        lanReply([a]),
        const {'rpc-reply': {'status': 'SUCCESS'}},
        lanReply([a]),
      ]);
      await expectLater(
          _mkService(t).setDhcpReservation(
              mac: 'bb:bb:bb:bb:bb:bb', ipv4: '192.168.212.6'),
          throwsA(isA<ZapiTransportError>()));
    });

    test('a router error on the write surfaces with its code', () async {
      final t = _ScriptedTransport([
        lanReply([a]),
        const {
          'rpc-reply': {
            'rpc-error': {
              'error-message': {'text': '4991'}
            }
          }
        },
      ]);
      await expectLater(
          _mkService(t).setDhcpReservation(
              mac: 'bb:bb:bb:bb:bb:bb', ipv4: '192.168.212.6'),
          throwsA(predicate((e) => e.toString().contains('4991'))));
    });
  });

  test('firmware is read with get-config, not as an RPC', () async {
    final t = _ScriptedTransport([
      const {
        'rpc-reply': {
          'data': [
            {
              'system-devices-state': {'firmware-version': 'V2.20(ABKJ.8)C0'}
            }
          ]
        }
      }
    ]);
    final r = await _mkService(t).probeFirmware();
    expect(r?['firmware-version'], 'V2.20(ABKJ.8)C0');
    final rpc = t.sent.single['rpc'] as Map;
    expect(rpc['operation'], 'get-config');
    expect(((rpc['params'] as Map)['filter'] as List).first['root'],
        'system-devices-state');
  });

  test('setUpnpEnabled edits only `enabled` on the upnp top node', () async {
    final t = _CapturingTransport();
    await _mkService(t).setUpnpEnabled(false);
    final rpc = t.sent.single['rpc'] as Map;
    expect(rpc['operation'], 'edit-config');
    final cfg = ((rpc['params'] as Map)['config'] as List).single as Map;
    expect(cfg['root'], 'top');
    expect(cfg['xmlns'], 'urn:zyxel:cpe:applications:zyxel-applications-upnp');
    expect(cfg['top'], {'enabled': false});
  });

  group('WAN DNS write', () {
    Map<String, dynamic> wanEntry(_ScriptedTransport t) {
      final rpc = t.sent.single['rpc'] as Map<String, dynamic>;
      expect(rpc['operation'], 'edit-config');
      // A merge: a replace with this partial entry could drop the rest
      // of the WAN settings.
      expect(rpc.containsKey('edit-config-operation'), isFalse);
      final cfg = ((rpc['params'] as Map)['config'] as List).single as Map;
      expect(cfg['root'], 'wan');
      expect(cfg['xmlns'], 'urn:zyxel:cpe:system:zyxel-system-wan-profile');
      return ((cfg['wan'] as Map)['wan-settings'] as List).single
          as Map<String, dynamic>;
    }

    test('custom servers: filled slots User-Defined, the rest None',
        () async {
      final t = _ScriptedTransport([
        const {'rpc-reply': {'status': 'SUCCESS'}}
      ]);
      await _mkService(t).setWanDns(servers: ['1.1.1.1', '8.8.8.8']);
      final e = wanEntry(t);
      // Only the key and the DNS block: nothing else of the WAN config
      // may ride along on a replace.
      expect(e.keys.toSet(), {'name', 'ipv4-dns-server'});
      expect(e['name'], 'wan1');
      expect(e['ipv4-dns-server'], {
        'first-dns-server': {
          'dns-server': 'User-Defined',
          'dns-server-ip': '1.1.1.1'
        },
        'second-dns-server': {
          'dns-server': 'User-Defined',
          'dns-server-ip': '8.8.8.8'
        },
        'third-dns-server': {'dns-server': 'None'},
      });
    });

    test('no servers means Obtain from ISP on all three', () async {
      final t = _ScriptedTransport([
        const {'rpc-reply': {'status': 'SUCCESS'}}
      ]);
      await _mkService(t).setWanDns(servers: const []);
      final dns = wanEntry(t)['ipv4-dns-server'] as Map;
      for (final v in dns.values) {
        expect(v, {'dns-server': 'Obtain from ISP'});
      }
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

  // Hardware exercise of these three is deferred by the user ("for the
  // firmware and admin we need to be sure to not brik the router").
  // The wire-shape tests still pin them so the moment the user says go,
  // every byte on the socket is pre-verified against the stock app's
  // StructInput* shapes. Running them against the mock also stays safe.

  group('Reboot', () {
    test('rebootMainRouter hits system-restart on zyxel-system', () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'data': [
              {'system-restart': {'status': 'SUCCESS'}}
            ]
          }
        };
      await _mkService(t).rebootMainRouter();
      final write = t.sent[0]['rpc'] as Map<String, dynamic>;
      expect(write['operation'], 'rpc');
      final params = write['params'] as Map;
      expect(params['root'], 'system-restart');
      expect(params['xmlns'], 'urn:zyxel:cpe:system:zyxel-system');
      // system-restart takes no input — body under the root should be
      // the empty `{}` the rpc() helper sends for input-less calls.
      expect(params['system-restart'], isEmpty);
    });
  });

  group('Port forward edit', () {
    test('updatePortForward merges one rule keyed by service-index', () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {'result': 'ok'}
        };
      await _mkService(t).updatePortForward(
        serviceIndex: 7,
        service: 'ssh',
        protocol: 'udp',
        externalPort: 2222,
        internalPort: 22,
        localIp: '192.168.212.76',
      );
      final rpc = t.sent[0]['rpc'] as Map;
      expect(rpc['operation'], 'edit-config');
      // Default merge: a replace here would wipe every other rule.
      expect(rpc.containsKey('edit-config-operation'), isFalse);
      final params =
          ((rpc['params'] as Map)['config'] as List).single as Map;
      expect(params['root'], 'top');
      expect(params['xmlns'],
          'urn:zyxel:cpe:applications:zyxel-applications-nat-general');
      expect((params['top'] as Map)['port-forward-rules'], [
        {
          'service-index': 7,
          'service': 'ssh',
          'protocol': 'udp',
          'local-ip': '192.168.212.76',
          'external-port': 2222,
          'internal-port': 22,
        }
      ]);
    });
  });

  group('LED switch', () {
    Future<Map> sent(bool on) async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {'result': 'ok'}
        };
      await _mkService(t).setLedSwitch(on, mac: 'BC:CF:4F:F4:A3:F8');
      final params = (t.sent[0]['rpc'] as Map)['params'] as Map;
      expect(params['root'], 'switch-led');
      expect(params['xmlns'], 'urn:zyxel:cpe:system:zyxel-system-wifi-system');
      return (params['switch-led'] as Map)['input'] as Map;
    }

    // The router answers error 2586 for ON / OFF or a missing mac.
    test('sends On with the unit mac, spelled like the stock app', () async {
      expect(await sent(true),
          {'mac': 'BC:CF:4F:F4:A3:F8', 'led-switch': 'On'});
    });

    test('sends Off', () async {
      expect((await sent(false))['led-switch'], 'Off');
    });

    test('a router refusal is an error, not a silent success', () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'rpc-error': {
              'error-message': {'text': '2586'}
            }
          }
        };
      expect(() => _mkService(t).setLedSwitch(true, mac: 'AA'),
          throwsA(isA<ZapiTransportError>()));
    });
  });

  group('MAC block (temporary firewall ban)', () {
    test('blockDeviceMac defaults to 1 hour and uses the firewall ns',
        () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'data': [
              {'block': {'status': 'SUCCESS'}}
            ]
          }
        };
      await _mkService(t).blockDeviceMac('AA:BB:CC:DD:EE:FF');
      final params = (t.sent[0]['rpc'] as Map)['params'] as Map;
      expect(params['root'], 'block');
      expect(params['xmlns'], contains('ipv4-firewall'));
      final input = (params['block'] as Map)['input'] as Map;
      expect(input['mac-address'], 'AA:BB:CC:DD:EE:FF');
      expect(input['lasting-time'], 3600,
          reason: 'stock-app default is one hour');
    });

    test('unblockDeviceMac lifts the ban via the sibling RPC', () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'data': [
              {'unblock': {'status': 'SUCCESS'}}
            ]
          }
        };
      await _mkService(t).unblockDeviceMac('AA:BB:CC:DD:EE:FF');
      final params = (t.sent[0]['rpc'] as Map)['params'] as Map;
      expect(params['root'], 'unblock');
      final input = (params['unblock'] as Map)['input'] as Map;
      expect(input['mac-address'], 'AA:BB:CC:DD:EE:FF');
    });
  });

  group('Firmware read-side probes', () {
    test('checkFirmware polls on-line-check without input', () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'data': [
              {'on-line-check': {'has-update': false}}
            ]
          }
        };
      await _mkService(t).checkFirmware();
      final params = (t.sent[0]['rpc'] as Map)['params'] as Map;
      expect(params['root'], 'on-line-check');
      expect(params['xmlns'], contains('firmware-upgrade'));
      expect(params['on-line-check'], isEmpty,
          reason: 'read-side probe — no download kicks off');
    });

    test('checkFirmwareUpdates asks on-line-check-rms like the stock app',
        () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'data': [
              {
                'on-line-check-rms': {
                  'output': {
                    'result': 0,
                    'firmware-list': [
                      {'index': 1, 'model-name': 'WSQ50', 'version': 'V2.20(ABKJ.9)C0'},
                      {'index': 2, 'model-name': 'WSQ20', 'version': 'V2.20(ABKK.8)C0'},
                    ]
                  }
                }
              }
            ]
          }
        };
      final offers = await _mkService(t).checkFirmwareUpdates();
      final params = (t.sent.single['rpc'] as Map)['params'] as Map;
      expect(params['root'], 'on-line-check-rms');
      expect(params['on-line-check-rms'], {
        'input': {'zapi-version': '5'}
      });
      expect(offers.map((o) => '${o.model} ${o.version}'),
          ['WSQ50 V2.20(ABKJ.9)C0', 'WSQ20 V2.20(ABKK.8)C0']);
    });

    test('firmwareDownloadStatus polls the sibling status RPC', () async {
      final t = _CapturingTransport()
        ..reply = const {
          'rpc-reply': {
            'data': [
              {'on-line-download-status': {'download-percent': 0, 'result': 0}}
            ]
          }
        };
      await _mkService(t).firmwareDownloadStatus();
      final params = (t.sent[0]['rpc'] as Map)['params'] as Map;
      expect(params['root'], 'on-line-download-status');
      expect(params['xmlns'], contains('firmware-upgrade'));
    });
  });
}
