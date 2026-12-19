/// Local client for the Zyxel Multy X (WSQ50) /zapi API.
///
/// The router speaks NETCONF-over-JSON on `https://<router>/zapi`. This
/// package wraps the three operations an owner needs — read config, read
/// operational state, change config — and exposes typed helpers for every
/// module the official app controls (see `catalog.dart`).
///
/// See `docs/protocol.md` for the wire format.
library multy_zapi;

export 'src/catalog.dart';
export 'src/client.dart';
export 'src/cloud_auth.dart';
export 'src/cloud_session.dart';
export 'src/errors.dart';
export 'src/http_transport.dart';
export 'src/transport.dart';
export 'src/xmpp_transport.dart';
