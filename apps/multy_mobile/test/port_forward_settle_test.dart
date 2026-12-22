// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/main.dart';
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

Map<String, dynamic> _list(List<String> names) => {
      'rpc-reply': {
        'data': [
          {
            'top': {
              'port-forward-enable': true,
              'port-forward-rules': [
                for (var i = 0; i < names.length; i++)
                  {
                    'service-index': i + 1,
                    'service': names[i],
                    'protocol': 'tcp',
                    'external-port': 4000 + i,
                    'internal-port': 4000 + i,
                    'local-ip': '192.168.1.5',
                    'enable': true,
                  }
              ],
            }
          }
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
  testWidgets('a deleted rule leaves the list at once and rows unlock when the router agrees',
      (tester) async {
    portForwardSettleDelay = const Duration(milliseconds: 50);
    addTearDown(
        () => portForwardSettleDelay = const Duration(seconds: 6));
    final t = _Scripted([
      _list(['keep', 'gone']), // first load
      {
        'rpc-reply': {
          'data': [
            {'remove-rule': {'status': 'SUCCESS'}}
          ]
        }
      },
      _list(['keep', 'gone']), // router list still stale
      _list(['keep', 'gone']), // and again
      _list(['keep']), // caught up
    ]);
    final service = _service(t);

    await tester.pumpWidget(
        MaterialApp(home: PortForwardScreen(service: service)));
    await tester.pumpAndSettle();
    expect(find.text('gone'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete rule').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));

    // The router's list is still stale, but the screen already shows
    // the result, with the remaining rows locked while indexes may shift.
    expect(find.text('gone'), findsNothing);
    expect(find.text('keep'), findsOneWidget);
    expect(find.text('Removed "gone"'), findsOneWidget);
    expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(
                IconButton, Icons.delete_outline))
            .onPressed,
        isNull);

    // Once the router agrees, its own list is shown and rows unlock.
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('gone'), findsNothing);
    expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(
                IconButton, Icons.delete_outline))
            .onPressed,
        isNotNull);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });
}
