import 'catalog.dart';
import 'errors.dart';
import 'http_transport.dart';
import 'transport.dart';

/// High-level client for a Zyxel Multy X site.
///
/// Wraps a [ZapiTransport] — either direct HTTPS to the router on the LAN or
/// Zyxel's XMPP cloud relay. Same NETCONF-over-JSON wire format either way,
/// so callers don't care.
class ZapiClient {
  /// Convenience: build a client that talks to the router's `/zapi` endpoint
  /// over HTTPS. Shorthand kept to preserve `ZapiClient('192.168.212.1')`.
  factory ZapiClient(String host,
          {int port = 443,
          bool useHttps = true,
          Duration timeout = const Duration(seconds: 20)}) =>
      ZapiClient.withTransport(HttpZapiTransport(host,
          port: port, useHttps: useHttps, timeout: timeout));

  ZapiClient.withTransport(this.transport);

  final ZapiTransport transport;
  int _messageId = DateTime.now().millisecondsSinceEpoch ~/ 1000;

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
    final parsed = await transport.send(body);
    final rpcReply = parsed['rpc-reply'];
    if (rpcReply is Map && rpcReply['rpc-error'] != null) {
      throw ZapiError.fromReply(parsed);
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

  Future<void> close() => transport.close();
}
