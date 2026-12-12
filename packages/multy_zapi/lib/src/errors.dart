/// Error codes returned by the router in `rpc-error.error-message.text`.
///
/// Values from the app's `com.zyxel.zapi.ZapiErrorCode` enum plus firmware
/// codes observed on a running WSQ50 (2026-12). Only the ones a caller is
/// likely to see are given friendly names; everything else surfaces as
/// [ZapiError.unknown].
enum ZapiErrorKind {
  /// Request JSON was malformed or did not match the schema for the operation.
  invalidJson,

  /// Access denied. On WSQ50 this is firmware code 4147 and fires when the
  /// device is cloud-paired and the caller is anonymous. See
  /// `docs/superpowers/specs/2026-12-12-multy-x-local-client-design.md`.
  accessDenied,

  /// Generic router-reported error that did not match any known code.
  unknown,
}

/// Mapped error returned from `/zapi`.
class ZapiError implements Exception {
  ZapiError({
    required this.code,
    required this.kind,
    required this.rawReply,
    this.httpStatus = 200,
  });

  /// The firmware's own error code, e.g. "4147", "2005".
  final String code;
  final ZapiErrorKind kind;
  final Map<String, dynamic> rawReply;
  final int httpStatus;

  static ZapiError fromReply(Map<String, dynamic> reply, {int httpStatus = 200}) {
    final rpc = (reply['rpc-reply'] as Map?) ?? const {};
    final err = (rpc['rpc-error'] as Map?) ?? const {};
    final msg = (err['error-message'] as Map?) ?? const {};
    final code = (msg['text'] ?? '').toString();
    return ZapiError(
      code: code,
      kind: switch (code) {
        '4147' => ZapiErrorKind.accessDenied,
        '2005' => ZapiErrorKind.invalidJson,
        _ => ZapiErrorKind.unknown,
      },
      rawReply: Map<String, dynamic>.from(reply),
      httpStatus: httpStatus,
    );
  }

  @override
  String toString() => 'ZapiError($code, $kind)';
}

/// Transport-level failure (socket, TLS, JSON parse).
class ZapiTransportError implements Exception {
  ZapiTransportError(this.message, [this.cause]);
  final String message;
  final Object? cause;
  @override
  String toString() => 'ZapiTransportError($message${cause == null ? '' : ', $cause'})';
}
