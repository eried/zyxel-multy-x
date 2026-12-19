import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'errors.dart';
import 'transport.dart';

/// Direct-to-router HTTPS transport. Trusts the router's self-signed cert.
class HttpZapiTransport implements ZapiTransport {
  HttpZapiTransport(
    this.host, {
    this.port = 443,
    this.useHttps = true,
    Duration timeout = const Duration(seconds: 20),
    HttpClient? httpClient,
  })  : _timeout = timeout,
        _http = httpClient ?? _defaultClient();

  final String host;
  final int port;
  final bool useHttps;
  final Duration _timeout;
  final HttpClient _http;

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

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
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
    req.contentLength = payload.length; // lighttpd on the router requires it
    req.add(payload);
    final resp = await req.close().timeout(_timeout);
    final text = await resp.transform(utf8.decoder).join();
    try {
      return jsonDecode(text) as Map<String, dynamic>;
    } catch (e) {
      throw ZapiTransportError(
          'response was not JSON (http ${resp.statusCode})', e);
    }
  }

  @override
  Future<void> close() async {
    _http.close(force: true);
  }
}
