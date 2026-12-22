import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/manage_screen.dart';
import 'package:multy_mobile/zapi_service.dart';
import 'package:multy_zapi/multy_zapi.dart';

/// Answers firewall reads with its current state, takes firewall
/// writes, and fails everything else.
class _Router implements ZapiTransport {
  bool firewall = false;
  int writes = 0;

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
    final text = jsonEncode(body);
    if (!text.contains('ipv4-firewall')) {
      throw ZapiTransportError('router error 2477');
    }
    if (text.contains('edit-config')) {
      writes++;
      firewall = text.contains('"enable-firewall":true');
      return {
        'rpc-reply': {'ok': <String, dynamic>{}}
      };
    }
    return {
      'rpc-reply': {
        'data': [
          {
            'firewall': {'enable-firewall': firewall}
          }
        ]
      }
    };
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
  testWidgets('tapping the Firewall row works its switch', (tester) async {
    final router = _Router();
    await tester.pumpWidget(
        MaterialApp(home: ManageScreen(service: _service(router))));
    await tester.pumpAndSettle();

    expect(find.text('Disabled'), findsOneWidget);
    await tester.tap(find.text('Firewall'));
    await tester.pumpAndSettle();

    // Asks first, and shows no raw router data.
    expect(find.text('Enable firewall?'), findsOneWidget);
    expect(find.textContaining('enable-firewall'), findsNothing);
    expect(router.writes, 0);

    await tester.tap(find.text('Enable'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(router.writes, 1);
    expect(find.text('Enabled'), findsOneWidget);
    expect(find.text('Firewall enabled'), findsOneWidget);
  });
}
