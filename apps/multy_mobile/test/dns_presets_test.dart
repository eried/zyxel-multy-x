import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/dns_presets.dart';

void main() {
  final ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');

  test('every preset is two valid, distinct IPv4 servers', () {
    final seen = <String>{};
    for (final p in dnsPresets) {
      expect(p.servers, hasLength(2), reason: p.name);
      for (final s in p.servers) {
        expect(ipv4.hasMatch(s), isTrue, reason: '${p.name} $s');
        expect(s.split('.').every((o) => int.parse(o) <= 255), isTrue);
        expect(seen.add(s), isTrue, reason: 'duplicate $s');
      }
    }
  });

  test('servers are recognised as their preset in any order', () {
    expect(dnsPresetFor(['1.0.0.1', ' 1.1.1.1 ', ''])?.name, 'Cloudflare');
    expect(dnsPresetFor(['9.9.9.9', '149.112.112.112'])?.name, 'Quad9');
  });

  test('a custom or partial set is no preset', () {
    expect(dnsPresetFor(['1.1.1.1']), isNull);
    expect(dnsPresetFor(['1.1.1.1', '8.8.8.8']), isNull);
    expect(dnsPresetFor(['1.1.1.1', '1.0.0.1', '8.8.8.8']), isNull);
    expect(dnsPresetFor(const []), isNull);
  });
}
