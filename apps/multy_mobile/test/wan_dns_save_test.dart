// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/wan_screen.dart';
import 'package:multy_mobile/zapi_service.dart';
import 'package:multy_zapi/multy_zapi.dart';

/// Replies in order; the last one repeats once the script runs out.
class _Scripted implements ZapiTransport {
  _Scripted(this.replies);
  final List<Map<String, dynamic>> replies;
  int sent = 0;

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
    final r = replies[sent < replies.length ? sent : replies.length - 1];
    sent++;
    if (r.containsKey('throw')) throw ZapiTransportError(r['throw'] as String);
    return r;
  }

  @override
  Future<void> close() async {}
}

Map<String, dynamic> _wan(String second) => {
      'wan-settings': [
        {
          'name': 'wan1',
          'wan-encapsulation': 'IPoE',
          'ipv4-ipv6': 'Dual Stack',
          'ip-address': {'ip-address-setting': 'DHCP Client', 'mtu': 1500},
          'ipv4-dns-server': {
            'first-dns-server': {
              'dns-server': 'User-Defined',
              'dns-server-ip': '8.8.4.4'
            },
            'second-dns-server': {
              'dns-server': 'User-Defined',
              'dns-server-ip': second
            },
            'third-dns-server': {'dns-server': 'None'},
          },
        }
      ]
    };

Map<String, dynamic> _reply(String second) => {
      'rpc-reply': {
        'data': [
          {'wan': _wan(second)}
        ]
      }
    };

ZapiService _service(ZapiTransport t) {
  return ZapiService(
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
}

void main() {
  testWidgets('a DNS save waits out the reconnect and confirms by reading',
      (tester) async {
    wanSettleDelay = const Duration(milliseconds: 50);
    addTearDown(() => wanSettleDelay = const Duration(seconds: 6));
    final t = _Scripted([
      // The write: the router drops the connection while applying it.
      {'throw': 'native XMPP failed: Software caused connection abort'},
      {'throw': 'native XMPP failed: Failed host lookup'}, // still down
      _reply('8.8.8.8'), // back, old value still reported
      _reply('1.1.1.1'), // applied
    ]);
    await tester.pumpWidget(MaterialApp(
        home: WanScreen(service: _service(t), initial: _wan('8.8.8.8'))));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Server 2 (optional)'), '1.1.1.1');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));

    // Waiting, not failing.
    expect(find.textContaining('Saving. The router restarts'), findsOneWidget);
    expect(find.textContaining('Something went wrong'), findsNothing);

    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.text('DNS servers saved'), findsOneWidget);
    expect(find.textContaining('1.1.1.1'), findsOneWidget);
    expect(find.textContaining('Saving. The router restarts'), findsNothing);
    expect(t.sent, 4);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });
}
