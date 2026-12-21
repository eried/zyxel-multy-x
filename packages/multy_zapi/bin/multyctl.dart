// multyctl — open-source CLI for the Zyxel Multy X (WSQ50).
//
// Replaces Zyxel's dying cloud app for both LAN and cloud control.
//
// LAN commands (direct /zapi on 192.168.212.1, work only unpaired):
//   info, get <module>, modules [filter], probe
//
// Cloud commands (through Zyxel's XMPP relay, work on paired devices):
//   cloud-login                 OAuth2 to MyZyxel SSO, saves session
//   cloud devices               list connected end devices
//   cloud get <module>          any module over XMPP
//   cloud whoami                prints the cached session summary
//
// Exit codes: 0 ok, 2 user error, 3 router refused (ACL), 4 transport error.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:multy_zapi/multy_zapi.dart';

const _defaultHost = '192.168.212.1';
const _xmppHost = 'xmpp.zyxel.com';
const _xmppDomain = 'xmpp.zyxel.com';
const _xmppPort = 443;

Future<int> main(List<String> argv) async {
  final args = _Args.parse(argv);
  if (args.help || args.command == null) {
    _printUsage();
    return args.help ? 0 : 2;
  }

  // Cloud subcommands don't need a ZapiClient up front.
  switch (args.command) {
    case 'cloud-login':
      return _cmdCloudLogin();
    case 'cloud':
      return _cmdCloud(args);
  }

  final client = ZapiClient(
    args.host,
    port: args.port,
    useHttps: !args.http,
    timeout: Duration(seconds: args.timeout),
  );
  try {
    return switch (args.command) {
      'info' => await _cmdInfo(client),
      'get' => await _cmdGet(client, args.positional),
      'modules' => _cmdModules(args.positional),
      'probe' => await _cmdProbe(client),
      _ => _unknown(),
    };
  } on ZapiError catch (e) {
    stderr.writeln('router refused: ${_explainCode(e.code)} (${e.code})');
    if (args.verbose) stderr.writeln(jsonEncode(e.rawReply));
    return 3;
  } on ZapiTransportError catch (e) {
    stderr.writeln('transport: ${e.message}');
    return 4;
  } finally {
    await client.close();
  }
}

int _unknown() {
  _printUsage();
  return 2;
}

String _explainCode(String code) => switch (code) {
      '4147' => 'access denied — this unit is cloud-paired; see docs/unlock.md',
      '2005' => 'invalid JSON — probably a bug in multyctl',
      _ => 'see zapi-catalog.md',
    };

// ─── LAN commands ────────────────────────────────────────────────────────

Future<int> _cmdInfo(ZapiClient c) async {
  final info = await c.getConfig(ZapiModules.basicSystemInfo);
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(info));
  return 0;
}

Future<int> _cmdGet(ZapiClient c, List<String> pos) async {
  if (pos.isEmpty) {
    stderr.writeln('usage: multyctl get <module-id>   (see `multyctl modules`)');
    return 2;
  }
  final mod = ZapiModule.all[pos.first];
  if (mod == null) {
    stderr.writeln('unknown module: ${pos.first}');
    return 2;
  }
  final data = await c.getConfig(mod);
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(data));
  return 0;
}

int _cmdModules(List<String> pos) {
  final q = pos.isEmpty ? '' : pos.first.toLowerCase();
  final all = ZapiModule.all.values.toList()
    ..sort((a, b) => a.id.compareTo(b.id));
  for (final m in all) {
    if (q.isNotEmpty &&
        !m.id.toLowerCase().contains(q) &&
        !m.root.contains(q) &&
        !m.namespace.contains(q)) {
      continue;
    }
    stdout.writeln('${m.id.padRight(42)}  ${m.kind.padRight(6)} ${m.root}');
  }
  return 0;
}

Future<int> _cmdProbe(ZapiClient c) async {
  final all = ZapiModule.all.values.toList()
    ..sort((a, b) => a.id.compareTo(b.id));
  var ok = 0;
  for (final m in all) {
    try {
      final data = await c.getConfig(m);
      stdout.writeln(
          'ok     ${m.id.padRight(42)}  ${data.isEmpty ? '(empty)' : '${data.length} field(s)'}');
      ok++;
    } on ZapiError catch (e) {
      stdout.writeln('${e.code.padRight(6)} ${m.id}');
    } on ZapiTransportError catch (e) {
      stderr.writeln('transport: ${e.message} on ${m.id}');
      return 4;
    }
  }
  stdout.writeln('--- $ok / ${all.length} modules readable');
  return 0;
}

// ─── Cloud commands ──────────────────────────────────────────────────────

Future<int> _cmdCloudLogin() async {
  final auth = ZyxelCloudAuth();
  final url = auth.authorizeUrl();
  stdout.writeln('Open this URL in a browser and sign in with your MyZyxel account:');
  stdout.writeln('');
  stdout.writeln('  $url');
  stdout.writeln('');
  stdout.writeln('After signing in, the browser will try to open a');
  stdout.writeln('"multyauth://callback.rb?code=..." URL and fail — that is');
  stdout.writeln('expected. Copy the WHOLE address bar URL and paste it here.');
  stdout.writeln('');
  stdout.write('Paste redirected URL (or just the code=... value): ');
  final line = stdin.readLineSync()?.trim() ?? '';
  if (line.isEmpty) {
    stderr.writeln('aborted.');
    return 2;
  }
  final code = _extractCode(line);
  if (code == null) {
    stderr.writeln('could not find ?code=... in that URL.');
    return 2;
  }

  stdout.writeln('exchanging code for tokens…');
  final tokens = await auth.exchangeCode(code);
  final uuid = ZyxelCloudAuth.randomUuid();
  stdout.writeln('fetching account info…');
  final info = await auth.fetchAccountInfo(
      accessToken: tokens.accessToken, uuid: uuid);

  final session = CloudSession(
      tokens: tokens, uuid: uuid, account: info, savedAt: DateTime.now());
  await session.save();
  final f = CloudSession.defaultFile();
  stdout.writeln('');
  stdout.writeln('Signed in as ${info.email} (cloud_id=${info.cloudId}).');
  stdout.writeln('Session saved to: ${f.path}');
  stdout.writeln('XMPP JID: ${info.xmppJid}');
  stdout.writeln('Try:  multyctl cloud devices');
  auth.close();
  return 0;
}

String? _extractCode(String s) {
  final uri = Uri.tryParse(s);
  if (uri != null) {
    final c = uri.queryParameters['code'];
    if (c != null && c.isNotEmpty) return c;
  }
  final m = RegExp(r'code=([^&\s]+)').firstMatch(s);
  return m?.group(1);
}

Future<int> _cmdCloud(_Args args) async {
  final sub = args.positional.isEmpty ? '' : args.positional.first;
  final rest = args.positional.length > 1
      ? args.positional.sublist(1)
      : const <String>[];

  final session = await CloudSession.load();
  if (session == null) {
    stderr.writeln(
        'no cloud session. Run:  multyctl cloud-login');
    return 2;
  }

  switch (sub) {
    case 'whoami':
      stdout.writeln(const JsonEncoder.withIndent('  ').convert({
        'email': session.account.email,
        'cloud_id': session.account.cloudId,
        'xmpp_jid': session.account.xmppJid,
        'token_expires_at': session.tokens.expiresAt.toIso8601String(),
        'saved_at': session.savedAt.toIso8601String(),
      }));
      return 0;

    case 'devices':
      return _runCloudGet(session, args, ZapiModules.networkDevices);

    case 'get':
      if (rest.isEmpty) {
        stderr.writeln('usage: multyctl cloud get <module>');
        return 2;
      }
      final mod = ZapiModule.all[rest.first];
      if (mod == null) {
        stderr.writeln('unknown module: ${rest.first}');
        return 2;
      }
      return _runCloudGet(session, args, mod);

    default:
      stderr.writeln(
          'cloud subcommands: whoami, devices, get <module>');
      return 2;
  }
}

Future<int> _runCloudGet(
    CloudSession session, _Args args, ZapiModule module) async {
  // 1. Refresh tokens if needed.
  final auth = ZyxelCloudAuth();
  try {
    await session.ensureFresh(auth);
  } catch (e) {
    stderr.writeln('refresh failed: $e');
    return 4;
  }
  auth.close();

  // 2. Which router? For MVP, take the first cached router from the XMPP JID
  // the user already knows. Caller can override with --router-jid.
  final routerJid = args.routerJid;
  if (routerJid == null || routerJid.isEmpty) {
    stderr.writeln(
        'router JID not set. Pass --router-jid <bare_jid>@xmpp.zyxel.com');
    stderr.writeln(
        '(you can find it in the Zyxel app logs or in docs — looks like');
    stderr.writeln(' "d<mac-hex>-<serial>@xmpp.zyxel.com")');
    return 2;
  }

  final transport = XmppZapiTransport(
    host: _xmppHost,
    port: _xmppPort,
    domain: _xmppDomain,
    username: session.account.xmppJid.split('@').first,
    password: session.account.xmppPassword,
    routerJid: routerJid,
    authenticationToken: session.account.authenticationToken,
    cloudId: session.account.cloudId,
    verboseLog: args.verbose,
  );
  final client = ZapiClient.withTransport(transport);
  try {
    final data = await client.getConfig(module);
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(data));
    return 0;
  } on ZapiError catch (e) {
    stderr.writeln('router refused: ${_explainCode(e.code)} (${e.code})');
    if (args.verbose) stderr.writeln(jsonEncode(e.rawReply));
    return 3;
  } on ZapiTransportError catch (e) {
    stderr.writeln('transport: ${e.message}');
    return 4;
  } finally {
    await client.close();
  }
}

// ─── CLI framework ───────────────────────────────────────────────────────

void _printUsage() {
  stdout.writeln('''multyctl — open-source control for Zyxel Multy X (WSQ50)

LAN (works only on unpaired units):
  multyctl info
  multyctl get <module-id>
  multyctl modules [filter]
  multyctl probe

Cloud (works on paired units while Zyxel servers are up):
  multyctl cloud-login
  multyctl cloud whoami
  multyctl cloud devices       --router-jid <jid>@xmpp.zyxel.com
  multyctl cloud get <module>  --router-jid <jid>@xmpp.zyxel.com

Global options:
  --host <ip>       LAN host (default: $_defaultHost)
  --port <n>        LAN port (default: 443 / 80 with --http)
  --http            use http:// instead of https://
  --timeout <s>     default: 20
  --router-jid <j>  target router (cloud mode)
  -v, --verbose     dump raw replies / XMPP traffic''');
}

class _Args {
  _Args({
    required this.command,
    required this.positional,
    required this.host,
    required this.port,
    required this.http,
    required this.timeout,
    required this.verbose,
    required this.help,
    required this.routerJid,
  });

  final String? command;
  final List<String> positional;
  final String host;
  final int port;
  final bool http;
  final int timeout;
  final bool verbose;
  final bool help;
  final String? routerJid;

  static _Args parse(List<String> argv) {
    String? command;
    final pos = <String>[];
    String host = _defaultHost;
    int port = 0;
    bool http = false;
    int timeout = 20;
    bool verbose = false;
    bool help = false;
    String? routerJid;
    for (var i = 0; i < argv.length; i++) {
      final a = argv[i];
      if (a == '--help' || a == '-h') {
        help = true;
      } else if (a == '--host' && i + 1 < argv.length) {
        host = argv[++i];
      } else if (a == '--port' && i + 1 < argv.length) {
        port = int.parse(argv[++i]);
      } else if (a == '--http') {
        http = true;
      } else if (a == '--timeout' && i + 1 < argv.length) {
        timeout = int.parse(argv[++i]);
      } else if (a == '--router-jid' && i + 1 < argv.length) {
        routerJid = argv[++i];
      } else if (a == '--verbose' || a == '-v') {
        verbose = true;
      } else if (a.startsWith('-')) {
        stderr.writeln('unknown option: $a');
      } else if (command == null) {
        command = a;
      } else {
        pos.add(a);
      }
    }
    if (port == 0) port = http ? 80 : 443;
    return _Args(
      command: command,
      positional: pos,
      host: host,
      port: port,
      http: http,
      timeout: timeout,
      verbose: verbose,
      help: help,
      routerJid: routerJid,
    );
  }
}
