// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/connectivity_banner.dart';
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

// In its own file: the service's request queue is static and does not
// carry cleanly from one fake-async widget test to the next.
void main() {
  testWidgets('tapping the offline bar retries and reports back',
      (tester) async {
    final t = _Scripted([
      {'throw': 'failed to connect'},
      {'throw': 'failed to connect'},
      {
        'rpc-reply': {
          'data': [
            {'system-state': <String, dynamic>{}}
          ]
        }
      },
    ]);
    final service = _service(t);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ConnectivityBanner(service: service))));

    // Online: the bar takes no room.
    expect(find.textContaining('retry'), findsNothing);

    // A failed read turns it on.
    try {
      await service.fetchSystemState();
    } catch (_) {}
    await tester.pumpAndSettle();
    expect(find.textContaining('Tap to retry'), findsOneWidget);

    // Still down: says so and stays.
    await tester.tap(find.byType(InkWell));
    await tester.pumpAndSettle();
    expect(find.textContaining('Still offline'), findsOneWidget);
    expect(service.reconnected.value, 0);

    // Back: the bar goes away and the tabs are told to reload.
    await tester.tap(find.byType(InkWell));
    await tester.pumpAndSettle();
    expect(find.textContaining('retry'), findsNothing);
    expect(service.reconnected.value, 1);
  });
}
