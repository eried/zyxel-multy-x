import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:xml/xml.dart';

import 'errors.dart';
import 'transport.dart';

/// Minimal XMPP client that just does what Zyxel needs:
///   TLS → stream open → SASL PLAIN → stream restart → resource bind → send
///   <message> wrapping a jabber:x:data form with a NETCONF-over-JSON payload,
///   then wait for the matching <message> reply and extract the JSON.
///
/// No roster, no presence, no MUC. ~300 LOC on purpose. Non-goal: being an
/// XMPP library. Goal: speaking just enough to reach a WSQ50 over Zyxel's
/// cloud relay.
class XmppZapiTransport implements ZapiTransport {
  XmppZapiTransport({
    required this.host,
    required this.port,
    required this.domain,
    required this.username,
    required this.password,
    required this.routerJid,
    required this.authenticationToken,
    required this.cloudId,
    String? resource,
    Duration connectTimeout = const Duration(seconds: 15),
    Duration replyTimeout = const Duration(seconds: 30),
    bool verboseLog = false,
  })  : resource = resource ?? 'multyctl-${_randHex(6)}',
        _connectTimeout = connectTimeout,
        _replyTimeout = replyTimeout,
        _verbose = verboseLog;

  final String host; // e.g. xmpp.zyxel.com or an IP
  final int port; // 443 for Zyxel
  final String domain; // xmpp.zyxel.com — the XMPP service/domain JID
  final String username; // local-part of our JID, e.g. "d000000000000-..."
  final String password; // XMPP password from CloudAccountInfo
  final String routerJid; // bare JID of the router, e.g. "dbccf...@xmpp.zyxel.com"
  final String authenticationToken; // Zyxel REST auth token
  final String cloudId; // Zyxel cloud id for this account
  final String resource;
  final Duration _connectTimeout;
  final Duration _replyTimeout;
  final bool _verbose;

  Socket? _socket;
  final _buffer = StringBuffer();
  final _pending = <String, Completer<Map<String, dynamic>>>{};
  int _msgCounter = 0;
  Completer<void>? _starttlsReady;
  StreamSubscription<List<int>>? _socketSub;

  Future<void> _connect() async {
    if (_socket != null) return;
    _log('TCP to $host:$port');
    _socket = await Socket.connect(host, port, timeout: _connectTimeout);
    _socketSub = _socket!.listen(_onBytes, onError: _onError, onDone: _onDone);

    // Open plain stream, then STARTTLS, then re-open on the upgraded socket.
    await _openStream();
    await _starttls();
    await _openStream();
    await _authenticate();
    await _openStream(); // stream restart after SASL success
    await _bindResource();
    _log('ready');
  }

  Future<void> _starttls() async {
    _starttlsReady = Completer<void>();
    _write('<starttls xmlns="urn:ietf:params:xml:ns:xmpp-tls"/>');
    await _starttlsReady!.future.timeout(_connectTimeout);
    _log('upgrading to TLS (SNI=$host)');
    await _socketSub?.cancel();
    _buffer.clear();
    try {
      final secure = await SecureSocket.secure(
        _socket!,
        host: domain, // SNI = the XMPP service, not the connection host
        onBadCertificate: (c) {
          _log('server cert: subject=${c.subject} issuer=${c.issuer}');
          return true;
        },
      );
      _socket = secure;
      _socketSub =
          secure.listen(_onBytes, onError: _onError, onDone: _onDone);
    } catch (e, st) {
      _log('TLS upgrade failed: $e\n$st');
      rethrow;
    }
  }

  // ─── incoming bytes → stanzas ──────────────────────────────────────────

  void _onBytes(List<int> bytes) {
    _buffer.write(utf8.decode(bytes, allowMalformed: true));
    _drainStanzas();
  }

  void _onError(Object e, StackTrace st) {
    _log('socket error $e');
    _failAll(e);
  }

  void _onDone() {
    _log('socket closed');
    _failAll(const SocketException('XMPP stream closed'));
  }

  void _drainStanzas() {
    while (true) {
      final s = _buffer.toString();
      final hit = _nextStanza(s);
      if (hit == null) return;
      _buffer.clear();
      _buffer.write(s.substring(hit.end));
      _handleStanza(hit.text);
    }
  }

  /// Finds the next top-level element in [s]. Streams start with
  /// `<?xml ...?><stream:stream ...>` which never closes; we treat the
  /// opening `<stream:stream ...>` as a stanza so our caller can see features.
  _Hit? _nextStanza(String s) {
    var i = 0;
    while (i < s.length) {
      if (s.codeUnitAt(i) == 0x3C) break; // '<'
      i++;
    }
    if (i == s.length) return null;
    // XML prolog <?xml ...?>
    if (s.startsWith('<?xml', i)) {
      final end = s.indexOf('?>', i);
      if (end < 0) return null;
      return _Hit(s.substring(i, end + 2), end + 2);
    }
    // Comment
    if (s.startsWith('<!--', i)) {
      final end = s.indexOf('-->', i);
      if (end < 0) return null;
      return _Hit(s.substring(i, end + 3), end + 3);
    }
    // Opening of stream:stream (never closes until teardown).
    final nameEnd = _findTagNameEnd(s, i + 1);
    if (nameEnd < 0) return null;
    final rawName = s.substring(i + 1, nameEnd);
    if (rawName == 'stream:stream') {
      final close = s.indexOf('>', nameEnd);
      if (close < 0) return null;
      // Self-closing is impossible for a stream header.
      return _Hit('${s.substring(i, close + 1)}</stream:stream>', close + 1);
    }
    // General element: scan with a depth counter, respecting "<![CDATA[..]]>".
    return _scanElement(s, i);
  }

  int _findTagNameEnd(String s, int from) {
    var i = from;
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c == 0x20 || c == 0x2F || c == 0x3E || c == 0x09 || c == 0x0A) {
        return i;
      }
      i++;
    }
    return -1;
  }

  _Hit? _scanElement(String s, int start) {
    var depth = 0;
    var i = start;
    while (i < s.length) {
      final lt = s.indexOf('<', i);
      if (lt < 0) return null;
      if (s.startsWith('<![CDATA[', lt)) {
        final end = s.indexOf(']]>', lt + 9);
        if (end < 0) return null;
        i = end + 3;
        continue;
      }
      if (s.startsWith('<!--', lt)) {
        final end = s.indexOf('-->', lt + 4);
        if (end < 0) return null;
        i = end + 3;
        continue;
      }
      final gt = s.indexOf('>', lt + 1);
      if (gt < 0) return null;
      final isClose = s.codeUnitAt(lt + 1) == 0x2F; // '/'
      final selfClosing = s.codeUnitAt(gt - 1) == 0x2F;
      if (isClose) {
        depth--;
      } else if (!selfClosing) {
        depth++;
      }
      i = gt + 1;
      if (depth == 0) return _Hit(s.substring(start, i), i);
    }
    return null;
  }

  void _handleStanza(String text) {
    _log('<<< $text');
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(text);
    } catch (e) {
      _log('stanza parse failed: $e');
      return;
    }
    final root = doc.rootElement;
    final name = root.name.local;
    switch (name) {
      case 'stream':
        // stream:stream header with features inside our synthesized wrapper.
        // Nothing to do here: real <features> arrives as its own stanza.
        break;
      case 'features':
        _featuresReady?.complete(root);
        _featuresReady = null;
        break;
      case 'success':
        _authReady?.complete();
        _authReady = null;
        break;
      case 'proceed':
        _starttlsReady?.complete();
        _starttlsReady = null;
        break;
      case 'failure':
        if (_starttlsReady != null) {
          _starttlsReady!
              .completeError(ZapiTransportError('STARTTLS failure: $text'));
          _starttlsReady = null;
        } else {
          _authReady
              ?.completeError(ZapiTransportError('SASL failure: $text'));
          _authReady = null;
        }
        break;
      case 'iq':
        _handleIq(root);
        break;
      case 'message':
        _handleMessage(root);
        break;
      default:
        break;
    }
  }

  Completer<XmlElement>? _featuresReady;
  Completer<void>? _authReady;
  final _iqResponses = <String, Completer<XmlElement>>{};

  void _handleIq(XmlElement iq) {
    final id = iq.getAttribute('id');
    if (id != null) {
      final c = _iqResponses.remove(id);
      if (c != null) {
        if (iq.getAttribute('type') == 'error') {
          c.completeError(ZapiTransportError('IQ error: ${iq.toString()}'));
        } else {
          c.complete(iq);
        }
      }
    }
  }

  void _handleMessage(XmlElement msg) {
    final thread = msg.findElements('thread').firstOrNull?.innerText.trim();
    final x = msg.findElements('x').firstOrNull;
    if (thread == null || x == null) return;
    final c = _pending.remove(thread);
    if (c == null) return;
    final fields = x.findElements('field');
    String? dataModel;
    for (final f in fields) {
      if (f.getAttribute('var') == 'data_model') {
        dataModel = f.findElements('value').firstOrNull?.innerText;
        break;
      }
    }
    if (dataModel == null) {
      c.completeError(ZapiTransportError('reply had no data_model'));
      return;
    }
    try {
      c.complete(jsonDecode(dataModel) as Map<String, dynamic>);
    } catch (e) {
      c.completeError(ZapiTransportError('data_model was not JSON', e));
    }
  }

  // ─── outbound ──────────────────────────────────────────────────────────

  Future<void> _openStream() async {
    _featuresReady = Completer<XmlElement>();
    final hdr = "<?xml version='1.0'?>"
        '<stream:stream to="$domain" '
        'xmlns="jabber:client" '
        'xmlns:stream="http://etherx.jabber.org/streams" '
        'version="1.0">';
    _write(hdr);
    await _featuresReady!.future.timeout(_connectTimeout);
  }

  Future<void> _authenticate() async {
    _authReady = Completer<void>();
    final auth = base64Encode(
        utf8.encode('\u0000$username\u0000$password'));
    _write(
        '<auth xmlns="urn:ietf:params:xml:ns:xmpp-sasl" mechanism="PLAIN">$auth</auth>');
    await _authReady!.future.timeout(_connectTimeout);
  }

  Future<void> _bindResource() async {
    final id = 'bind-${_nextId()}';
    final c = Completer<XmlElement>();
    _iqResponses[id] = c;
    _write('<iq id="$id" type="set">'
        '<bind xmlns="urn:ietf:params:xml:ns:xmpp-bind">'
        '<resource>${_xmlEscape(resource)}</resource>'
        '</bind></iq>');
    await c.future.timeout(_connectTimeout);
  }

  /// Fetches the XMPP roster. For a Zyxel cloud user, every entry whose JID
  /// looks like `<something>-S<serial>@xmpp.zyxel.com` is a paired router —
  /// no need to ask the user to type anything.
  Future<List<RosterItem>> queryRoster() async {
    await _connect();
    final id = 'roster-${_nextId()}';
    final c = Completer<XmlElement>();
    _iqResponses[id] = c;
    _write(
        '<iq id="$id" type="get"><query xmlns="jabber:iq:roster"/></iq>');
    final iq = await c.future.timeout(_replyTimeout);
    final query = iq.findElements('query').firstOrNull;
    if (query == null) return const [];
    final out = <RosterItem>[];
    for (final it in query.findElements('item')) {
      final jid = it.getAttribute('jid');
      if (jid == null || jid.isEmpty) continue;
      out.add(RosterItem(
        jid: jid,
        name: it.getAttribute('name'),
        subscription: it.getAttribute('subscription') ?? '',
      ));
    }
    return out;
  }

  void _write(String s) {
    _log('>>> $s');
    _socket!.add(utf8.encode(s));
  }

  // ─── public: ZapiTransport ─────────────────────────────────────────────

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
    await _connect();
    final payload = jsonEncode(body);
    final thread = 'zapi-${_nextId()}';
    final c = Completer<Map<String, dynamic>>();
    _pending[thread] = c;
    final msg = '<message '
        'to="${_xmlEscape(routerJid)}" '
        'type="normal" xml:lang="en">'
        '<thread>${_xmlEscape(thread)}</thread>'
        '<x xmlns="jabber:x:data" type="submit">'
        '<title>app_send_data_model</title>'
        '<field type="hidden" var="authentication_token">'
        '<value>${_xmlEscape(authenticationToken)}</value></field>'
        '<field type="hidden" var="cloud_id">'
        '<value>${_xmlEscape(cloudId)}</value></field>'
        '<field type="text-single" var="data_model">'
        '<value><![CDATA[$payload]]></value></field>'
        '<field type="hidden" var="timeout"><value>120</value></field>'
        '<field type="hidden" var="api_version"><value>2</value></field>'
        '<field type="hidden" var="total"><value>1</value></field>'
        '<field type="hidden" var="number"><value>1</value></field>'
        '</x></message>';
    _write(msg);
    try {
      return await c.future.timeout(_replyTimeout);
    } on TimeoutException catch (e) {
      _pending.remove(thread);
      throw ZapiTransportError('XMPP reply timed out', e);
    }
  }

  @override
  Future<void> close() async {
    _failAll(const SocketException('closed by caller'));
    try {
      _socket?.add(utf8.encode('</stream:stream>'));
      await _socket?.close();
    } catch (_) {}
    _socket = null;
  }

  // ─── helpers ───────────────────────────────────────────────────────────

  String _nextId() => '${++_msgCounter}-${DateTime.now().millisecondsSinceEpoch}';

  void _failAll(Object error) {
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(error);
    }
    _pending.clear();
    for (final c in _iqResponses.values) {
      if (!c.isCompleted) c.completeError(error);
    }
    _iqResponses.clear();
  }

  void _log(String s) {
    if (_verbose) {
      final t = DateTime.now().toIso8601String();
      stderr.writeln('[xmpp $t] $s');
    }
  }

  static String _randHex(int n) {
    final r = Random.secure();
    final b = List<int>.generate(n, (_) => r.nextInt(256));
    return b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  }
}

String _xmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

class _Hit {
  _Hit(this.text, this.end);
  final String text;
  final int end;
}

/// One entry from the user's XMPP roster.
class RosterItem {
  const RosterItem({required this.jid, required this.subscription, this.name});
  final String jid;
  final String subscription;
  final String? name;

  /// Zyxel mesh router JIDs end in `-S<serial>@xmpp.zyxel.com`.
  bool get looksLikeRouter {
    final at = jid.indexOf('@');
    if (at < 0) return false;
    final local = jid.substring(0, at);
    final dash = local.lastIndexOf('-S');
    return dash > 0 &&
        local.length - dash >= 4 &&
        jid.toLowerCase().endsWith('@xmpp.zyxel.com');
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
