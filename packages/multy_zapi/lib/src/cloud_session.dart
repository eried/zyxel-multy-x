import 'dart:convert';
import 'dart:io';

import 'cloud_auth.dart';

/// Caches the OAuth2 tokens + XMPP credentials fetched from MyZyxel SSO so a
/// CLI invocation doesn't have to re-prompt every time.
///
/// File format on disk (`~/.multyx/session.json`):
/// ```
/// {
///   "tokens": {...AccessTokens.toJson()},
///   "uuid":   "<random, stable per install>",
///   "account": {...CloudAccountInfo flattened},
///   "saved_at": "<ISO8601>"
/// }
/// ```
class CloudSession {
  CloudSession({
    required this.tokens,
    required this.uuid,
    required this.account,
    required this.savedAt,
  });

  AccessTokens tokens;
  final String uuid;
  CloudAccountInfo account;
  DateTime savedAt;

  Map<String, dynamic> toJson() => {
        'tokens': tokens.toJson(),
        'uuid': uuid,
        'account': {
          'id': account.cloudId,
          'email': account.email,
          'authentication_token': account.authenticationToken,
          'xmpp_account': {
            'id': account.xmppJid,
            'password': account.xmppPassword,
          },
          'xmpp_ip_addresses': account.xmppIpAddresses,
        },
        'saved_at': savedAt.toIso8601String(),
      };

  factory CloudSession.fromJson(Map<String, dynamic> j) => CloudSession(
        tokens: AccessTokens.fromJson(j['tokens'] as Map<String, dynamic>),
        uuid: j['uuid'] as String,
        account: CloudAccountInfo.fromJson(j['account'] as Map<String, dynamic>),
        savedAt: DateTime.parse(j['saved_at'] as String),
      );

  static File defaultFile() {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    return File('$home/.multyx/session.json');
  }

  static Future<CloudSession?> load({File? file}) async {
    final f = file ?? defaultFile();
    if (!await f.exists()) return null;
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return CloudSession.fromJson(j);
    } catch (_) {
      return null;
    }
  }

  Future<void> save({File? file}) async {
    final f = file ?? defaultFile();
    await f.parent.create(recursive: true);
    savedAt = DateTime.now();
    await f.writeAsString(jsonEncode(toJson()), flush: true);
    // Owner-only perms where the OS supports them.
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', f.path]);
      } catch (_) {}
    }
  }

  /// Fetch fresh account info (which rotates the XMPP credentials) and
  /// store it on the session. An access token that has expired, or that
  /// the cloud rejects with 401, is swapped once with the saved refresh
  /// token first. The caller persists the session.
  Future<CloudAccountInfo> refreshAccount(ZyxelCloudAuth auth) async {
    Future<CloudAccountInfo> fetch() => auth.fetchAccountInfo(
        accessToken: tokens.accessToken, uuid: uuid);
    if (tokens.isExpired) {
      tokens = await auth.refresh(tokens.refreshToken);
      return account = await fetch();
    }
    try {
      return account = await fetch();
    } on CloudAuthError catch (e) {
      if (e.httpStatus != 401) rethrow;
      tokens = await auth.refresh(tokens.refreshToken);
      return account = await fetch();
    }
  }

  /// Refresh the access token if it's close to expiring, and if that invalidates
  /// the XMPP credentials, refetch account info too.
  Future<void> ensureFresh(ZyxelCloudAuth auth) async {
    if (!tokens.isExpired &&
        tokens.expiresAt.difference(DateTime.now()).inMinutes > 5) {
      return;
    }
    tokens = await auth.refresh(tokens.refreshToken);
    account = await auth.fetchAccountInfo(
        accessToken: tokens.accessToken, uuid: uuid);
    await save();
  }
}
