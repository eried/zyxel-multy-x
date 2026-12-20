import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

/// OAuth2 + account-info client for Zyxel's MyCloud SSO, the same backend the
/// stock Multy X app talks to. Opened up here so a replacement client can get
/// the XMPP credentials needed to reach the router over Zyxel's cloud relay.
///
/// The OAuth2 `client_id` / `client_secret` and `redirect_uri` are those shipped
/// in the official com.zyxel.multyx APK (version 2.6.5.261030, decompiled).
/// They are not secrets in the OAuth2 sense: they are embedded in millions of
/// app installs and used solely to identify this application to Zyxel SSO.
class ZyxelCloudAuth {
  ZyxelCloudAuth({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final http.Client _http;

  static const String ssoBase = 'https://mycloud-sso.zyxel.com';
  static const String deviceListBase = 'https://api-mycloud.zyxel.com';
  static const String clientId =
      '378d32da0c5d28be004a0c76cd33654413a282a2544d4ef2ea49c73c3335e338';
  static const String clientSecret =
      '3f2117dec6ea01a49d989d036986eec197b37f47994ed1d242771367af042aa6';
  static const String redirectUri = 'multyauth://callback.rb';

  /// Build the OAuth2 authorize URL. Open this in a WebView. When the user
  /// signs in, Zyxel redirects to `multyauth://callback.rb?code=XXX`.
  Uri authorizeUrl({String locale = 'en', String theme = 'blue'}) =>
      Uri.parse('$ssoBase/oauth/authorize').replace(queryParameters: {
        'client_id': clientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'theme': theme,
        'locale': locale,
      });

  /// Exchange the auth code from the redirect for access/refresh tokens.
  Future<AccessTokens> exchangeCode(String code) async {
    final r = await _http.post(Uri.parse('$ssoBase/oauth/token/'), body: {
      'grant_type': 'authorization_code',
      'code': code,
      'client_id': clientId,
      'client_secret': clientSecret,
      'redirect_uri': redirectUri,
    });
    return _parseTokenResponse(r);
  }

  /// Use a saved refresh_token to get fresh access tokens.
  Future<AccessTokens> refresh(String refreshToken) async {
    final r = await _http.post(Uri.parse('$ssoBase/oauth/token/'), body: {
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
      'client_id': clientId,
      'client_secret': clientSecret,
      'redirect_uri': redirectUri,
    });
    return _parseTokenResponse(r);
  }

  /// Fetch the user's cloud account info — this is the call that returns the
  /// XMPP JID + password needed to open a Zyxel XMPP session.
  Future<CloudAccountInfo> fetchAccountInfo({
    required String accessToken,
    required String uuid,
  }) async {
    final r = await _http.get(Uri.parse('$ssoBase/api/v1/my/info')
        .replace(queryParameters: {'uuid': uuid, 'access_token': accessToken}));
    if (r.statusCode != 200) {
      throw CloudAuthError(
          'my/info failed: HTTP ${r.statusCode}: ${r.body}', r.statusCode);
    }
    return CloudAccountInfo.fromJson(
        jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// Fetch the list of routers (Multy pucks) paired with this cloud account.
  /// Backs the "pick your router" screen in the add-router flow: no more
  /// asking the user to dig a JID out of adb logcat.
  Future<List<PairedDevice>> fetchPairedDevices({
    required String authenticationToken,
    required String cloudId,
  }) async {
    final r = await _http.get(Uri.parse('$deviceListBase/resource/1/device_list')
        .replace(queryParameters: {
      'authentication_token': authenticationToken,
      'cloud_id': cloudId,
    }));
    if (r.statusCode != 200) {
      throw CloudAuthError(
          'device_list failed: HTTP ${r.statusCode}: ${r.body}', r.statusCode);
    }
    final decoded = jsonDecode(r.body);
    // Response: either a dict keyed by device id -> info, or a list of infos.
    final entries = <Map<String, dynamic>>[];
    if (decoded is Map) {
      for (final v in decoded.values) {
        if (v is Map) entries.add(v.cast<String, dynamic>());
      }
    } else if (decoded is List) {
      for (final v in decoded) {
        if (v is Map) entries.add(v.cast<String, dynamic>());
      }
    }
    return [for (final e in entries) PairedDevice.fromJson(e)];
  }

  /// A stable per-install UUID, mimicking the Android `settings.secure
  /// ANDROID_ID` value the stock app sends. Any 16-hex-char string works.
  static String randomUuid([Random? rng]) {
    final r = rng ?? Random.secure();
    final bytes = List<int>.generate(8, (_) => r.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  void close() => _http.close();

  AccessTokens _parseTokenResponse(http.Response r) {
    if (r.statusCode != 200) {
      throw CloudAuthError(
          'oauth/token failed: HTTP ${r.statusCode}: ${r.body}', r.statusCode);
    }
    final json = jsonDecode(r.body) as Map<String, dynamic>;
    return AccessTokens.fromJson(json);
  }
}

class AccessTokens {
  AccessTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
    required this.createdAt,
    required this.tokenType,
  });

  final String accessToken;
  final String refreshToken;
  final int expiresIn;
  final int createdAt;
  final String tokenType;

  DateTime get expiresAt =>
      DateTime.fromMillisecondsSinceEpoch((createdAt + expiresIn) * 1000);

  bool get isExpired => DateTime.now().isAfter(expiresAt);

  factory AccessTokens.fromJson(Map<String, dynamic> json) => AccessTokens(
        accessToken: json['access_token'] as String,
        refreshToken: json['refresh_token'] as String,
        expiresIn: (json['expires_in'] as num).toInt(),
        createdAt: (json['created_at'] as num).toInt(),
        tokenType: json['token_type'] as String? ?? 'bearer',
      );

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_in': expiresIn,
        'created_at': createdAt,
        'token_type': tokenType,
      };
}

class CloudAccountInfo {
  CloudAccountInfo({
    required this.cloudId,
    required this.email,
    required this.authenticationToken,
    required this.xmppJid,
    required this.xmppPassword,
    required this.xmppIpAddresses,
  });

  final String cloudId;
  final String email;

  /// Bearer-style token used against Zyxel REST endpoints (oss.zyxel.com etc.)
  final String authenticationToken;

  /// Bare JID for the user's own XMPP account.
  final String xmppJid;
  final String xmppPassword;

  /// Candidate XMPP server IPs returned by the SSO. The hostname is
  /// `xmpp.zyxel.com` but the SSO sometimes points at specific nodes.
  final List<String> xmppIpAddresses;

  factory CloudAccountInfo.fromJson(Map<String, dynamic> json) {
    final xmpp = json['xmpp_account'] as Map<String, dynamic>?;
    return CloudAccountInfo(
      cloudId: json['id'] as String? ?? '',
      email: json['email'] as String? ?? '',
      authenticationToken: json['authentication_token'] as String? ?? '',
      xmppJid: xmpp?['id'] as String? ?? '',
      xmppPassword: xmpp?['password'] as String? ?? '',
      xmppIpAddresses: ((json['xmpp_ip_addresses'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(growable: false),
    );
  }
}

/// One Multy puck paired with the MyZyxel cloud account — populated from
/// the api-mycloud.zyxel.com device_list endpoint.
class PairedDevice {
  PairedDevice({
    required this.hostName,
    required this.model,
    required this.macAddress,
    required this.xmppAccount,
    required this.firmwareVersion,
    required this.wanIp,
    required this.onlineStatus,
    required this.isOwner,
  });

  final String hostName;
  final String model;
  final String macAddress;
  final String xmppAccount;
  final String firmwareVersion;
  final String wanIp;
  final int onlineStatus;
  final bool isOwner;

  bool get isOnline => onlineStatus != 0;

  /// Prefer the user-set hostname, fall back to model + last 4 of MAC so the
  /// picker never shows an empty label.
  String get displayName {
    if (hostName.isNotEmpty) return hostName;
    final mac = macAddress.replaceAll(':', '');
    if (model.isNotEmpty && mac.length >= 4) {
      return '$model-${mac.substring(mac.length - 4).toUpperCase()}';
    }
    return model.isNotEmpty ? model : macAddress;
  }

  factory PairedDevice.fromJson(Map<String, dynamic> j) => PairedDevice(
        hostName: j['host_name']?.toString() ?? '',
        model: j['model']?.toString() ?? '',
        macAddress: j['mac_address']?.toString() ?? '',
        xmppAccount: j['xmpp_account']?.toString() ?? '',
        firmwareVersion: j['firmware_ver']?.toString() ?? '',
        wanIp: j['wan_ip']?.toString() ?? '',
        onlineStatus: (j['online_status'] as num?)?.toInt() ?? 0,
        isOwner: j['is_owner'] == true,
      );
}

class CloudAuthError implements Exception {
  CloudAuthError(this.message, this.httpStatus);
  final String message;
  final int httpStatus;
  @override
  String toString() => 'CloudAuthError($httpStatus): $message';
}
