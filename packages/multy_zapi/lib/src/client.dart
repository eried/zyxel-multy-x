import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'catalog.dart';
import 'errors.dart';

/// NETCONF-over-JSON client for a Zyxel Multy X (WSQ50) router on the LAN.
///
/// Usage:
///   final client = ZapiClient('192.168.212.1');
///   final info = await client.getConfig(ZapiModule.basicSystemInfo);
///   await client.close();
class ZapiClient {
  ZapiClient(
    this.host, {
    this.port = 443,
    this.useHttps = true,
    Duration timeout = const Duration(seconds: 20),
    HttpClient? httpClient,
  })  : _timeout = timeout,
        _http = httpClient ?? _defaultClient();

  /// Hostname or IP of the router. `192.168.212.1` is the WSQ50 default LAN IP.
  final String host;
  final int port;
  final bool useHttps;
  final Duration _timeout;
  final HttpClient _http;
  int _messageId = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// Build an [HttpClient] that trusts the router's self-signed certificate.
  /// In production, pin the router's cert fingerprint via `httpClient`.
  static HttpClient _defaultClient() {
    final c = HttpClient();
    c.badCertificateCallback = (cert, host, port) => true;
    return c;
  }

  Uri get _endpoint => Uri(
        scheme: useHttps ? 'https' : 'http',
        host: host,
        port: port,
        path: '/zapi',
      );

  int _nextMsgId() => ++_messageId;

  /// Read running config of [module]. Returns the inner data payload (the
  /// contents of `rpc-reply.data[0].<root>`), not the whole envelope.
  Future<Map<String, dynamic>> getConfig(ZapiModule module) async {
    final body = <String, dynamic>{
      'rpc': {
        'xmlns': 'urn:ietf:params:xml:ns:netconf:base:1.0',
        'message-id': _nextMsgId(),
        'operation': 'get-config',
        'params': {
          'filter': [
            {
              module.root: <String, dynamic>{},
              'xmlns': module.namespace,
              'type': 'subtree',
              'root': module.root,
            },
          ],
          'source': 'running',
        },
      },
    };
    final reply = await _send(body);
    return _unwrapData(reply, module);
  }

  /// Low-level send. Returns the parsed reply JSON. Raises [ZapiError] when
  /// the router returns `rpc-error`, or [ZapiTransportError] for socket/TLS
  /// issues.
  Future<Map<String, dynamic>> send(Map<String, dynamic> body) => _send(body);

  Future<Map<String, dynamic>> _send(Map<String, dynamic> body) async {
    HttpClientRequest req;
    try {
      req = await _http.postUrl(_endpoint).timeout(_timeout);
    } on TimeoutException catch (e) {
      throw ZapiTransportError('connect timeout', e);
    } on SocketException catch (e) {
      throw ZapiTransportError('connect failed', e);
    }
    req.headers.contentType = ContentType.json;
    req.headers.set('Connection', 'keep-alive');
    req.headers.set('Cache-Control', 'no-cache');
    final payload = utf8.encode(jsonEncode(body));
    req.contentLength = payload.length; // the router (lighttpd) requires it
    req.add(payload);
    final resp = await req.close().timeout(_timeout);
    final text = await resp.transform(utf8.decoder).join();
    final Map<String, dynamic> parsed;
    try {
      parsed = jsonDecode(text) as Map<String, dynamic>;
    } catch (e) {
      throw ZapiTransportError(
          'response was not JSON (http ${resp.statusCode})', e);
    }
    final rpcReply = parsed['rpc-reply'];
    if (rpcReply is Map && rpcReply['rpc-error'] != null) {
      throw ZapiError.fromReply(parsed, httpStatus: resp.statusCode);
    }
    return parsed;
  }

  Map<String, dynamic> _unwrapData(Map<String, dynamic> reply, ZapiModule m) {
    final data = (reply['rpc-reply'] as Map?)?['data'];
    if (data is List && data.isNotEmpty && data[0] is Map) {
      final inner = (data[0] as Map)[m.root];
      if (inner is Map) return Map<String, dynamic>.from(inner);
    }
    return const {};
  }

  Future<void> close() async {
    _http.close(force: true);
  }
}
