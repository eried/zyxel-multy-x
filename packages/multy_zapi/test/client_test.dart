import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:multy_zapi/multy_zapi.dart';
import 'package:test/test.dart';

/// Minimal in-process HTTPS server that plays back fixtures, so tests don't
/// need a real router. We keep the request body around for assertions.
class _FakeRouter {
  _FakeRouter(this._responses);
  final Map<String, Map<String, dynamic>> _responses; // key: root
  HttpServer? _server;
  late String host;
  late int port;
  final List<Map<String, dynamic>> requests = [];

  Future<void> start() async {
    _server = await HttpServer.bind('127.0.0.1', 0);
    host = '127.0.0.1';
    port = _server!.port;
    _server!.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      final parsed = jsonDecode(body) as Map<String, dynamic>;
      requests.add(parsed);
      final filter = ((parsed['rpc'] as Map)['params'] as Map)['filter'] as List;
      final root = (filter.first as Map)['root'] as String;
      final inner = _responses[root] ?? {'error': 'no fixture for $root'};
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'rpc-reply': {
          'xmlns': 'urn:ietf:params:xml:ns:netconf:base:1.0',
          'result': 'ok',
          'message-id': (parsed['rpc'] as Map)['message-id'],
          'data': [
            {root: inner, 'xmlns': 'test', 'type': 'subtree', 'root': root},
          ],
        },
      }));
      await req.response.close();
    });
  }

  Future<void> stop() async {
    await _server?.close(force: true);
  }
}

class _FakeAclRouter extends _FakeRouter {
  _FakeAclRouter() : super(const {});

  @override
  Future<void> start() async {
    _server = await HttpServer.bind('127.0.0.1', 0);
    host = '127.0.0.1';
    port = _server!.port;
    _server!.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      requests.add(jsonDecode(body) as Map<String, dynamic>);
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'rpc-reply': {
          'xmlns': 'urn:ietf:params:xml:ns:netconf:base:1.0',
          'rpc-error': {
            'error-type': 'rpc',
            'error-severity': 'error',
            'error-tag': 'operation_failed',
            'error-message': {'text': '4147', 'xml:lang': 'EN'},
          },
          'result': 'error',
        },
      }));
      await req.response.close();
    });
  }
}

void main() {
  group('ZapiClient.getConfig', () {
    late _FakeRouter fake;
    late ZapiClient client;

    setUp(() async {
      fake = _FakeRouter({
        'basic-system-info': {
          'model-name': 'WSQ50',
          'features': {'enable-local-login-in-operation-mode': false},
        },
      });
      await fake.start();
      client = ZapiClient(fake.host, port: fake.port, useHttps: false);
    });

    tearDown(() async {
      await client.close();
      await fake.stop();
    });

    test('unwraps the data payload', () async {
      final info = await client.getConfig(ZapiModules.basicSystemInfo);
      expect(info['model-name'], 'WSQ50');
      expect(info['features']['enable-local-login-in-operation-mode'], false);
    });

    test('sends NETCONF-shaped request', () async {
      await client.getConfig(ZapiModules.basicSystemInfo);
      final rpc = fake.requests.single['rpc'] as Map;
      expect(rpc['operation'], 'get-config');
      expect(rpc['xmlns'], 'urn:ietf:params:xml:ns:netconf:base:1.0');
      final params = rpc['params'] as Map;
      expect(params['source'], 'running');
      final filter = (params['filter'] as List).single as Map;
      expect(filter['root'], 'basic-system-info');
      expect(filter['type'], 'subtree');
      expect(filter['xmlns'], 'urn:zyxel:cpe:system:zyxel-system');
    });

    test('message-id is unique per call', () async {
      await client.getConfig(ZapiModules.basicSystemInfo);
      await client.getConfig(ZapiModules.basicSystemInfo);
      final ids = fake.requests
          .map((r) => ((r['rpc'] as Map)['message-id'] as int))
          .toList();
      expect(ids.toSet().length, 2);
    });
  });

  test('getConfig raises ZapiError.accessDenied on 4147', () async {
    final fake = _FakeAclRouter();
    await fake.start();
    final client = ZapiClient(fake.host, port: fake.port, useHttps: false);
    try {
      await expectLater(
        client.getConfig(ZapiModules.wan),
        throwsA(isA<ZapiError>()
            .having((e) => e.code, 'code', '4147')
            .having((e) => e.kind, 'kind', ZapiErrorKind.accessDenied)),
      );
    } finally {
      await client.close();
      await fake.stop();
    }
  });

  group('catalog', () {
    test('has 192 modules', () {
      expect(ZapiModule.all.length, 192);
    });

    test('basicSystemInfo has the correct namespace (regression)', () {
      // The extractor originally picked the wrong namespace because of
      // reassigned local-variable aliases in Zapi.java. Guard that.
      final m = ZapiModules.basicSystemInfo;
      expect(m.namespace, 'urn:zyxel:cpe:system:zyxel-system');
      expect(m.root, 'basic-system-info');
    });

    test('a few well-known modules are reachable', () {
      expect(ZapiModules.wan.root, 'wan');
      expect(ZapiModules.networkDevices.root, 'network-devices');
      expect(ZapiModule.all['serverControl'], isNotNull);
    });
  });
}
