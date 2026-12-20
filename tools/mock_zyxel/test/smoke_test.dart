import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';

/// Pretends to be the Kotlin bridge: stream open → SASL PLAIN → bind →
/// session → <message> with a `data_model` JSON → expects a reply.
/// Proves the mock really does the XMPP dance end-to-end so a Flutter
/// write that lands here would round-trip cleanly.

void main() {
  late Process mock;
  late Socket client;
  final out = StringBuffer();
  final completer = Completer<void>();
  late StreamSubscription sub;

  setUpAll(() async {
    mock = await Process.start('dart',
        ['run', 'bin/mock_zyxel.dart', '--port', '15222', '--fixtures', 'fixtures'],
        workingDirectory: '.');
    // Wait for "listening" line so the socket is accepting connections.
    final ready = Completer<void>();
    mock.stderr
        .transform(utf8.decoder)
        .listen((line) {
      if (!ready.isCompleted && line.contains('listening')) {
        ready.complete();
      }
    });
    await ready.future.timeout(const Duration(seconds: 10));
    client = await Socket.connect(InternetAddress.loopbackIPv4, 15222);
    sub = client.listen((bytes) {
      out.write(utf8.decode(bytes, allowMalformed: true));
      if (out.toString().contains('</message>')) {
        if (!completer.isCompleted) completer.complete();
      }
    });
  });

  tearDownAll(() async {
    await sub.cancel();
    await client.close();
    mock.kill();
  });

  test('round-trips an edit-config write', () async {
    client.add(utf8.encode(
        "<?xml version='1.0'?><stream:stream to='mock.zyxel.local' "
        "xmlns='jabber:client' xmlns:stream='http://etherx.jabber.org/streams' "
        "version='1.0'>"));
    await Future.delayed(const Duration(milliseconds: 100));
    client.add(utf8.encode(
        "<auth xmlns='urn:ietf:params:xml:ns:xmpp-sasl' mechanism='PLAIN'>AA==</auth>"));
    await Future.delayed(const Duration(milliseconds: 100));
    client.add(utf8.encode(
        "<?xml version='1.0'?><stream:stream to='mock.zyxel.local' "
        "xmlns='jabber:client' xmlns:stream='http://etherx.jabber.org/streams' "
        "version='1.0'>"));
    await Future.delayed(const Duration(milliseconds: 100));
    client.add(utf8.encode(
        "<iq id='b1' type='set'><bind xmlns='urn:ietf:params:xml:ns:xmpp-bind'>"
        "<resource>test</resource></bind></iq>"));
    await Future.delayed(const Duration(milliseconds: 100));
    client.add(utf8.encode(
        "<iq id='s1' type='set'><session xmlns='urn:ietf:params:xml:ns:xmpp-session'/></iq>"));
    await Future.delayed(const Duration(milliseconds: 100));
    client.add(utf8.encode("<presence/>"));
    await Future.delayed(const Duration(milliseconds: 100));

    final zapi = jsonEncode({
      'rpc': {
        'operation': 'edit-config',
        'params': {
          'config': [
            {
              'lan': {'network': []},
              'xmlns': 'urn:zyxel:cpe:system:zyxel-system-lan-profile',
              'root': 'lan',
            }
          ],
        },
      },
    });
    client.add(utf8.encode(
        "<message to='router@mock.zyxel.local/device' type='normal'>"
        "<thread>t-1</thread>"
        "<x xmlns='jabber:x:data' type='submit'>"
        "<field type='text-single' var='data_model'>"
        "<value><![CDATA[$zapi]]></value></field>"
        "</x></message>"));

    await completer.future.timeout(const Duration(seconds: 5));
    expect(out.toString(), contains('<success'));
    expect(out.toString(), contains('<bind'));
    expect(out.toString(), contains('<jid>'));
    // Reply carries the SUCCESS envelope for the edit-config write.
    // Real Zyxel escapes the JSON inside <value>…</value>; mirror that.
    final msg = out.toString();
    final valRe = RegExp(
        r"var=['\x22]data_model['\x22][^>]*>\s*<value>(.*?)</value>",
        dotAll: true);
    final m = valRe.firstMatch(msg);
    expect(m, isNotNull);
    final escaped = m!.group(1)!;
    final payload = escaped
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');
    final decoded = jsonDecode(payload) as Map<String, dynamic>;
    final rr = decoded['rpc-reply'] as Map;
    expect(rr['status'], 'SUCCESS');
    // edit-config now echoes back the root with an empty inner.
    final data = (rr['data'] as List).first as Map;
    expect(data.containsKey('lan'), isTrue);
  });
}
