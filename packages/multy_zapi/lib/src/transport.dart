/// Wire-level transport for the Zyxel NETCONF-over-JSON protocol.
///
/// Two implementations exist:
/// - [HttpZapiTransport] — direct HTTPS to the router's `/zapi` endpoint.
///   Works only when the router allows ACL (i.e. not cloud-paired, or on
///   recovery-opened firmware). See [docs/unlock.md].
/// - [XmppZapiTransport] — Zyxel's cloud XMPP relay. Works while the device
///   is paired to a MyZyxel account and Zyxel's servers are up.
///
/// Both accept the SAME JSON request body and produce the SAME JSON reply body
/// (the `rpc-reply` envelope documented in [docs/protocol.md]), so the high-
/// level [ZapiClient] never cares which one it holds.
abstract class ZapiTransport {
  Future<Map<String, dynamic>> send(Map<String, dynamic> body);
  Future<void> close();
}
