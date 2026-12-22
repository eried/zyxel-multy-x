import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:multy_zapi/multy_zapi.dart';
import 'package:test/test.dart';

AccessTokens _tokens(String access, {required bool expired}) =>
    AccessTokens.fromJson({
      'access_token': access,
      'refresh_token': 'refresh-1',
      'expires_in': 7200,
      'created_at': (DateTime.now().millisecondsSinceEpoch ~/ 1000) -
          (expired ? 9000 : 0),
      'token_type': 'bearer',
    });

CloudSession _session(AccessTokens t) => CloudSession(
      tokens: t,
      uuid: 'abcd',
      account: CloudAccountInfo.fromJson(const {}),
      savedAt: DateTime.now(),
    );

/// Fake SSO: only `goodToken` is accepted by my/info; a refresh hands
/// out `goodToken`. Records the calls it saw.
MockClient _sso(List<String> calls,
    {String goodToken = 'new', int badStatus = 401}) {
  return MockClient((req) async {
    if (req.url.path.startsWith('/oauth/token')) {
      calls.add('refresh:${req.bodyFields['refresh_token']}');
      return http.Response(
          jsonEncode({
            'access_token': goodToken,
            'refresh_token': 'refresh-2',
            'expires_in': 7200,
            'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
            'token_type': 'bearer',
          }),
          200);
    }
    final token = req.url.queryParameters['access_token'];
    calls.add('info:$token');
    if (token != goodToken) {
      return http.Response('{"code":"401.1"}', badStatus);
    }
    return http.Response(
        jsonEncode({
          'id': 'cloud-1',
          'xmpp_account': {'id': 'u@xmpp.zyxel.com', 'password': 'pw'},
        }),
        200);
  });
}

void main() {
  test('valid token: no refresh', () async {
    final calls = <String>[];
    final s = _session(_tokens('new', expired: false));
    final acct =
        await s.refreshAccount(ZyxelCloudAuth(httpClient: _sso(calls)));
    expect(calls, ['info:new']);
    expect(acct.cloudId, 'cloud-1');
    expect(s.account.xmppPassword, 'pw');
  });

  test('locally expired token: refresh first, then fetch', () async {
    final calls = <String>[];
    final s = _session(_tokens('old', expired: true));
    await s.refreshAccount(ZyxelCloudAuth(httpClient: _sso(calls)));
    expect(calls, ['refresh:refresh-1', 'info:new']);
    expect(s.tokens.accessToken, 'new');
    expect(s.tokens.refreshToken, 'refresh-2');
  });

  test('401 on a token that looks valid: refresh once and retry', () async {
    final calls = <String>[];
    final s = _session(_tokens('old', expired: false));
    await s.refreshAccount(ZyxelCloudAuth(httpClient: _sso(calls)));
    expect(calls, ['info:old', 'refresh:refresh-1', 'info:new']);
    expect(s.account.cloudId, 'cloud-1');
  });

  test('non-401 failure is not retried', () async {
    final calls = <String>[];
    final s = _session(_tokens('old', expired: false));
    await expectLater(
        s.refreshAccount(
            ZyxelCloudAuth(httpClient: _sso(calls, badStatus: 500))),
        throwsA(isA<CloudAuthError>()));
    expect(calls, ['info:old']);
  });
}
