import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:multy_zapi/multy_zapi.dart';

/// Dart-side wrapper around the Kotlin method channel in MainActivity.
///
/// Why this exists: Zyxel's XMPP server at xmpp.zyxel.com:443 only accepts
/// TLS 1.2 with the legacy `TLS_RSA_WITH_AES_256_CBC_SHA` cipher. Modern
/// BoringSSL (Dart) and Android's default SSLContext both refuse to
/// negotiate it unless you explicitly enable it. Kotlin exposes
/// `setEnabledCipherSuites`; Dart does not. So all of the XMPP + TLS work
/// is in `MainActivity.kt`, and this class just marshals a single
/// `sendZapi` call across the method channel.
class NativeXmppTransport implements ZapiTransport {
  NativeXmppTransport({
    required this.username,
    required this.password,
    required this.routerJid,
    required this.authenticationToken,
    required this.cloudId,
    this.mockHost,
    this.mockPort,
  });

  final String username;
  final String password;
  final String routerJid;
  final String authenticationToken;
  final String cloudId;

  /// When set, the Kotlin bridge connects to `mockHost:mockPort` in
  /// plain text instead of xmpp.zyxel.com:443 with TLS. Used only by
  /// the mock_zyxel integration tests; TLS stays on for every real run.
  final String? mockHost;
  final int? mockPort;

  static const _ch = MethodChannel('cl.ried.multyx/xmpp');

  /// Stop waiting for the request in flight by closing its socket. The
  /// request may already have reached the router. A no-op where there
  /// is no native bridge (tests, desktop).
  static Future<void> abortInFlight() async {
    try {
      await _ch.invokeMethod<void>('abort');
    } catch (_) {}
  }

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
    final String raw;
    try {
      raw = await _ch.invokeMethod<String>('sendZapi', {
        'user': username,
        'password': password,
        'routerJid': routerJid,
        'authToken': authenticationToken,
        'cloudId': cloudId,
        'zapiJson': jsonEncode(body),
        if (mockHost != null) 'mockHost': mockHost,
        if (mockPort != null) 'mockPort': mockPort,
      }) ?? '';
    } on PlatformException catch (e) {
      throw ZapiTransportError('native XMPP failed: ${e.message}', e);
    }
    if (raw.isEmpty) {
      throw ZapiTransportError('native XMPP returned empty body');
    }
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (e) {
      final snip = raw.substring(0, raw.length < 300 ? raw.length : 300);
      throw ZapiTransportError('reply was not JSON: $snip', e);
    }
  }

  @override
  Future<void> close() async {
    // The native side owns the socket: it keeps one stream open for
    // follow-up requests and closes it after a short idle period.
  }
}
