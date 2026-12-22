import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/wan_screen.dart';

void main() {
  test('parses the live router shape', () {
    final info = WanInfo.fromJson({
      'wan-settings': [
        {
          'name': 'wan1',
          'ipv4-dns-server': {
            'first-dns-server': {
              'dns-server': 'User-Defined',
              'dns-server-ip': '8.8.4.4'
            },
            'second-dns-server': {
              'dns-server': 'User-Defined',
              'dns-server-ip': '8.8.8.8'
            },
            'third-dns-server': {'dns-server': 'None'},
          },
          'wan-encapsulation': 'IPoE',
          'ip-address': {'ip-address-setting': 'DHCP Client', 'mtu': 1500},
          'ipv4-ipv6': 'Dual Stack',
        }
      ]
    })!;
    expect(info.dns, ['8.8.4.4', '8.8.8.8']);
    expect(info.dnsFromIsp, isFalse);
    expect(info.mtu, 1500);
    expect(info.summary, 'Automatic (DHCP) · DNS 8.8.4.4, 8.8.8.8');
  });

  test('provider DNS and missing tree', () {
    final info = WanInfo.fromJson({
      'wan-settings': [
        {
          'ipv4-dns-server': {
            'first-dns-server': {'dns-server': 'Obtain from ISP'},
          },
          'wan-encapsulation': 'PPPoE',
        }
      ]
    })!;
    expect(info.dnsFromIsp, isTrue);
    expect(info.summary, 'PPPoE · DNS from provider');
    expect(WanInfo.fromJson(const {}), isNull);
  });
}
