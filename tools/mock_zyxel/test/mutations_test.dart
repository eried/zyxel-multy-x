import 'package:mock_zyxel/mutations.dart';
import 'package:test/test.dart';

Map<String, dynamic> addRuleRpc({
  String service = 'ssh',
  String protocol = 'TCP',
  int externalPort = 22,
  int internalPort = 22,
  String localIp = '192.168.212.5',
  bool enable = true,
}) =>
    {
      'operation': 'rpc',
      'params': {
        'add-rule': {
          'input': {
            'service': service,
            'protocol': protocol,
            'external-port': externalPort,
            'internal-port': internalPort,
            'local-ip': localIp,
            'enable': enable,
          },
        },
      },
    };

Map<String, dynamic> removeRuleRpc(int index) => {
      'operation': 'rpc',
      'params': {
        'remove-rule': {
          'input': {'index': index},
        },
      },
    };

Map<String, dynamic> setWifiRpc({
  String network = 'Main',
  String? ssid,
  String? ssid5g,
  String? passphrase,
  bool? enabled,
}) =>
    {
      'operation': 'rpc',
      'params': {
        'set-wifi': {
          'input': <String, dynamic>{
            'network': network,
            if (ssid != null) 'ssid': ssid,
            if (ssid5g != null) 'ssid-5g': ssid5g,
            if (enabled != null) 'enabled': enabled,
            if (passphrase != null)
              'psk': {
                'case_key-passphrase': {'key-passphrase': passphrase},
              },
          },
        },
      },
    };

Map<String, dynamic> wifiFixture() => {
      'interface': [
        {
          'name': 'ath0',
          'if-ssid:base-interface': 'wifi0',
          'if-ssid:ssid': 'Mock-WiFi',
          'admin-status': 'up',
          'if-ssid:psk-setting': {
            'if-ssid:psk': {
              'case_if-ssid:key-passphrase': {
                'if-ssid:key-passphrase': 'oldpass',
              },
            },
          },
        },
        {
          'name': 'ath1',
          'if-ssid:base-interface': 'wifi1',
          'if-ssid:ssid': 'Mock-WiFi',
          'admin-status': 'up',
        },
        {
          'name': 'ath2',
          'if-ssid:base-interface': 'wifi1',
          'if-ssid:ssid': 'Mock-Guest',
          'admin-status': 'down',
        },
      ],
    };

void main() {
  group('applyNatRuleMutation', () {
    test('seeds port-forward-rules on an empty top', () {
      final out = applyNatRuleMutation(addRuleRpc(), 'add-rule', null);
      expect(out['port-forward-rules'], hasLength(1));
      final rule = (out['port-forward-rules'] as List).first as Map;
      expect(rule['service-index'], 1);
      expect(rule['service'], 'ssh');
      expect(rule['enable'], true);
      expect(out['port-forward-enable'], true);
    });

    test('add-rule appends with max+1 even after a mid-list delete', () {
      final seeded = {
        'port-forward-rules': [
          {'service-index': 1, 'service': 'a'},
          {'service-index': 2, 'service': 'b'},
          {'service-index': 3, 'service': 'c'},
        ],
      };
      final afterDelete =
          applyNatRuleMutation(removeRuleRpc(2), 'remove-rule', seeded);
      final afterAdd = applyNatRuleMutation(
        addRuleRpc(service: 'd'),
        'add-rule',
        afterDelete,
      );
      final rules = (afterAdd['port-forward-rules'] as List).cast<Map>();
      expect(rules, hasLength(3));
      expect(rules.last['service-index'], 4,
          reason: 'next index is max+1 (4), not reused 2');
    });

    test('remove-rule on an unknown index is a no-op', () {
      final seeded = {
        'port-forward-rules': [
          {'service-index': 1, 'service': 'a'},
        ],
      };
      final out = applyNatRuleMutation(removeRuleRpc(99), 'remove-rule', seeded);
      expect((out['port-forward-rules'] as List), hasLength(1));
    });

    test('does not mutate the input top map', () {
      final seeded = {
        'port-forward-rules': [
          {'service-index': 1, 'service': 'a'},
        ],
      };
      applyNatRuleMutation(addRuleRpc(), 'add-rule', seeded);
      expect((seeded['port-forward-rules'] as List), hasLength(1),
          reason: 'input was mutated; functions should be pure');
    });

    test('bad rpc shape returns the current top untouched', () {
      final seeded = {
        'port-forward-rules': [
          {'service-index': 7},
        ],
      };
      final out = applyNatRuleMutation(
        {'operation': 'rpc', 'params': {}},
        'add-rule',
        seeded,
      );
      expect((out['port-forward-rules'] as List), hasLength(1));
    });
  });

  group('applySetWifi', () {
    test('rename of Main updates every non-guest BSS', () {
      final out = applySetWifi(setWifiRpc(ssid: 'HomeNet'), wifiFixture())!;
      final list = (out['interface'] as List).cast<Map>();
      final mains = list.where((e) => e['if-ssid:ssid'] != 'Mock-Guest');
      expect(mains, hasLength(2));
      expect(mains.map((e) => e['if-ssid:ssid']),
          everyElement(equals('HomeNet')));
      expect(list.firstWhere((e) => e['name'] == 'ath2')['if-ssid:ssid'],
          'Mock-Guest',
          reason: 'guest BSS untouched when network=Main');
    });

    test('ssid-5g wins for 5G BSS when both ssid and ssid-5g are set', () {
      final out = applySetWifi(
        setWifiRpc(ssid: 'TwoFourOnly', ssid5g: 'FiveNet'),
        wifiFixture(),
      )!;
      final list = (out['interface'] as List).cast<Map>();
      expect(
          list.firstWhere((e) => e['name'] == 'ath0')['if-ssid:ssid'],
          'TwoFourOnly');
      expect(
          list.firstWhere((e) => e['name'] == 'ath1')['if-ssid:ssid'],
          'FiveNet');
    });

    test('rename of Guest only touches the guest BSS', () {
      final out = applySetWifi(
        setWifiRpc(network: 'guest', ssid: 'VisitorNet'),
        wifiFixture(),
      )!;
      final list = (out['interface'] as List).cast<Map>();
      final guest = list.firstWhere((e) => e['name'] == 'ath2');
      expect(guest['if-ssid:ssid'], 'VisitorNet');
      expect(list.firstWhere((e) => e['name'] == 'ath0')['if-ssid:ssid'],
          'Mock-WiFi');
    });

    test('passphrase rewrite lands in the stock-shaped psk-setting map', () {
      final out = applySetWifi(
        setWifiRpc(passphrase: 'newpass123'),
        wifiFixture(),
      )!;
      final ath0 = (out['interface'] as List)
          .cast<Map>()
          .firstWhere((e) => e['name'] == 'ath0');
      final psk = ((((ath0['if-ssid:psk-setting'] as Map)['if-ssid:psk']
              as Map)['case_if-ssid:key-passphrase']
          as Map)['if-ssid:key-passphrase']);
      expect(psk, 'newpass123');
    });

    test('enabled: false flips admin-status to "down"', () {
      final out = applySetWifi(
        setWifiRpc(enabled: false),
        wifiFixture(),
      )!;
      final mains = (out['interface'] as List)
          .cast<Map>()
          .where((e) => e['if-ssid:ssid'] != 'Mock-Guest');
      expect(mains.map((e) => e['admin-status']),
          everyElement(equals('down')));
    });

    test('null interfaces subtree returns null (no crash)', () {
      expect(applySetWifi(setWifiRpc(ssid: 'x'), null), isNull);
    });

    test('bad rpc shape returns null', () {
      expect(applySetWifi({'operation': 'rpc'}, wifiFixture()), isNull);
    });
  });

  group('applyAddStaticIp', () {
    Map<String, dynamic> rpc(List<Map<String, dynamic>> list) => {
          'params': {
            'add-static-ip': {
              'input': {'static-ip-list': list}
            }
          }
        };
    final lan = {
      'network': [
        {
          'name': 'lan',
          'enabled': true,
          'opmode': {
            'case_Router': {
              'static-dhcp': {
                'static-dhcp-table': [
                  {'mac': 'aa:aa:aa:aa:aa:aa', 'ip': '192.168.1.5'}
                ]
              }
            }
          }
        }
      ]
    };
    List table(Map<String, dynamic> l) => (l['network'] as List).first['opmode']
        ['case_Router']['static-dhcp']['static-dhcp-table'] as List;

    test('list becomes the table; false rows are dropped', () {
      final out = applyAddStaticIp(
          rpc([
            {
              'mac-addr': 'AA:AA:AA:AA:AA:AA',
              'ipv4-addr': '192.168.1.5',
              'is-static-ip': false
            },
            {
              'mac-addr': 'BB:BB:BB:BB:BB:BB',
              'ipv4-addr': '192.168.1.6',
              'is-static-ip': true
            },
          ]),
          lan);
      expect(table(out), [
        {'mac': 'bb:bb:bb:bb:bb:bb', 'ip': '192.168.1.6'}
      ]);
      // other lan fields survive, input untouched
      expect((out['network'] as List).first['enabled'], true);
      expect(table(lan), hasLength(1));
      expect(table(lan).first['mac'], 'aa:aa:aa:aa:aa:aa');
    });

    test('null lan seeds a network; malformed rpc changes nothing', () {
      final out = applyAddStaticIp(
          rpc([
            {
              'mac-addr': 'cc:cc:cc:cc:cc:cc',
              'ipv4-addr': '10.0.0.2',
              'is-static-ip': true
            }
          ]),
          null);
      expect(table(out), hasLength(1));
      expect(applyAddStaticIp(const {'params': {}}, lan), same(lan));
    });
  });
}
