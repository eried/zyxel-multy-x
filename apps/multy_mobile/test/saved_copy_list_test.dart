import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/local_cache.dart';
import 'package:multy_mobile/main.dart';
import 'package:multy_mobile/zapi_service.dart';
import 'package:multy_zapi/multy_zapi.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

/// A router that cannot be reached.
class _Down implements ZapiTransport {
  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> body) async =>
      throw ZapiTransportError('native XMPP failed: timeout');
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
  testWidgets('port forwards show the saved copy, read-only, when offline',
      (tester) async {
    late Directory tmp;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('saved_copy_test_');
      PathProviderPlatform.instance = _FakePathProvider(tmp.path);
      LocalCache.resetForTest();
      await LocalCache.save(
          'portfw:router@test/x',
          PortForwardStatus(enabled: true, rules: [
            PortForwardRule(
                index: 1,
                service: 'print',
                protocol: 'TCP',
                externalPort: 9100,
                internalPort: 9100,
                localIp: '192.168.1.40',
                enabled: true),
          ]).toJson());
      // The Devices tab's saved list names the rule's target.
      await LocalCache.save('devices:router@test/x', [
        ConnectedDevice(
            online: true,
            name: '',
            hostName: 'Office printer',
            mac: 'aa:bb:cc:00:00:40',
            ipv4: '192.168.1.40',
            deviceType: '',
            connectionType: 'ethernet',
            radioBand: '',
            rssi: 0,
            guest: false,
            alMac: '',
            hostType: '',
            manufacturer: '',
            osType: '').toJson(),
      ]);
    });

    await tester.pumpWidget(
        MaterialApp(home: PortForwardScreen(service: _service(_Down()))));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(seconds: 1));
    }

    expect(find.textContaining('print'), findsWidgets);
    expect(find.text('Office printer · 192.168.1.40'), findsOneWidget);
    expect(find.textContaining('Saved copy from'), findsOneWidget);
    expect(find.textContaining("Can't reach the router"), findsOneWidget);
    final add = tester.widget<FloatingActionButton>(
        find.byType(FloatingActionButton));
    expect(add.onPressed, isNull);

    await tester.runAsync(() async {
      try {
        await tmp.delete(recursive: true);
      } on FileSystemException {
        // Windows can hold the file a moment longer.
      }
    });
  });
}
