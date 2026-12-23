// The known-service list behind the port forward form.

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/port_templates.dart';

void main() {
  test('every template is something the router can store', () {
    final names = <String>{};
    for (final t in portTemplates) {
      expect(t.name.length, inInclusiveRange(1, 32), reason: t.name);
      expect(const ['tcp', 'udp', 'tcpandudp'], contains(t.protocol),
          reason: t.name);
      expect(t.port, inInclusiveRange(1, 65535), reason: t.name);
      expect(names.add(t.name), isTrue, reason: 'duplicate ${t.name}');
      expect(t.name.contains('\u2014'), isFalse);
    }
  });

  test('nothing typed offers the whole list', () {
    expect(matchPortTemplates('  '), portTemplates);
  });

  test('a name prefix comes before a mere mention', () {
    final got = matchPortTemplates('mine');
    expect(got.map((t) => t.name).take(2),
        ['Minecraft Java', 'Minecraft Bedrock']);
    // "http" starts HTTPS and HTTP, and is only a keyword of Web (8080).
    final http = matchPortTemplates('http').map((t) => t.name).toList();
    expect(http.indexOf('HTTP'), lessThan(http.indexOf('Web (8080)')));
  });

  test('found by keyword or by port number', () {
    expect(matchPortTemplates('vpn').map((t) => t.name),
        containsAll(['WireGuard', 'OpenVPN', 'Tailscale']));
    expect(matchPortTemplates('3389').single.name, 'Remote Desktop');
    expect(matchPortTemplates('zzzz'), isEmpty);
  });
}
