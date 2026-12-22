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
  testWidgets('tapping a device opens its details and actions',
      (tester) async {
    final t = _Scripted([
      {
        'rpc-reply': {
          'data': [
            {
              'network-devices': {
                'device': [
                  {
                    'alive-status': true,
                    'device-name': 'Printer',
                    'id': 'aa:bb:cc:00:11:22',
                    'ipv4-address': '192.168.1.40',
                    'connection-type': 'ethernet',
                  },
                  {
                    'alive-status': false,
                    'device-name': 'Ghost',
                    'id': 'aa:bb:cc:00:11:33',
                    'ipv4-address': '',
                    'connection-type': 'wifi',
                  },
                ]
              }
            }
          ]
        }
      },
      // Reservations: none for the printer.
      {
        'rpc-reply': {
          'data': [
            {'lan': <String, dynamic>{}}
          ]
        }
      },
      // Port forwards: none.
      {
        'rpc-reply': {
          'data': [
            {
              'top': {
                'port-forward-enable': true,
                'port-forward-rules': <dynamic>[],
              }
            }
          ]
        }
      },
      // Second look, after the router has both for this device.
      {
        'rpc-reply': {
          'data': [
            {
              'lan': {
                'network': [
                  {
                    'opmode': {
                      'case_Router': {
                        'static-dhcp': {
                          'static-dhcp-table': [
                            {
                              'mac-addr': 'AA:BB:CC:00:11:22',
                              'ipv4-addr': '192.168.1.40',
                            }
                          ]
                        }
                      }
                    }
                  }
                ]
              }
            }
          ]
        }
      },
      {
        'rpc-reply': {
          'data': [
            {
              'top': {
                'port-forward-enable': true,
                'port-forward-rules': [
                  {
                    'service-index': 1,
                    'service': 'print',
                    'protocol': 'tcp',
                    'external-port': 9100,
                    'internal-port': 9100,
                    'local-ip': '192.168.1.40',
                    'enable': true,
                  },
                  {
                    'service-index': 2,
                    'service': 'other',
                    'protocol': 'tcp',
                    'external-port': 22,
                    'internal-port': 22,
                    'local-ip': '192.168.1.99',
                    'enable': true,
                  },
                ],
              }
            }
          ]
        }
      },
    ]);
    await tester.pumpWidget(
        MaterialApp(home: DevicesScreen(service: _service(t))));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Printer'));
    await tester.pumpAndSettle();
    expect(find.text('AA:BB:CC:00:11:22'), findsOneWidget);
    expect(find.text('New port forward to 192.168.1.40'), findsOneWidget);
    expect(find.text('Always give this device 192.168.1.40'), findsOneWidget);

    // Close and reopen: now the router has a reservation and a port.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Printer'));
    await tester.pumpAndSettle();
    expect(find.text('IP is reserved: 192.168.1.40'), findsOneWidget);
    expect(find.text('Already open: print 9100'), findsOneWidget);

    // "Select several devices" starts a selection with this one.
    await tester.tap(find.text('Select several devices'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
  });
}
