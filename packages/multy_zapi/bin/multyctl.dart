// multyctl — open-source local CLI for the Zyxel Multy X (WSQ50).
//
// Replaces Zyxel's dying cloud app for local control.
//
// Works today for:
//   - `info`               (always: unauthenticated basic-system-info)
//   - every other command  (only on unpaired / factory-reset units; the paired
//                           ACL returns "access denied" 4147)
//
// Usage:
//   dart run multyctl info [--host 192.168.212.1] [--port 443] [--http]
//   dart run multyctl get <module>        # e.g. `get wan` or `get networkDevices`
//   dart run multyctl modules [filter]    # list every known module
//   dart run multyctl probe               # which modules this router will answer
//
// Exit codes: 0 ok, 2 user error, 3 router refused (ACL), 4 transport error.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:multy_zapi/multy_zapi.dart';

const _defaultHost = '192.168.212.1';

Future<int> main(List<String> argv) async {
  final args = _Args.parse(argv);
  if (args.help || args.command == null) {
    _printUsage();
    return args.help ? 0 : 2;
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
  final all = ZapiModule.all.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  for (final m in all) {
    if (q.isNotEmpty &&
        !m.id.toLowerCase().contains(q) &&
        !m.root.contains(q) &&
        !m.namespace.contains(q)) continue;
    stdout.writeln('${m.id.padRight(42)}  ${m.kind.padRight(6)} ${m.root}');
  }
  return 0;
}

Future<int> _cmdProbe(ZapiClient c) async {
  // Walks every module with get-config, prints per-module result code.
  // Safe: get-config is read-only; empty filter never modifies anything.
  final all = ZapiModule.all.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  var ok = 0;
  for (final m in all) {
    try {
      final data = await c.getConfig(m);
      stdout.writeln('ok     ${m.id.padRight(42)}  ${data.isEmpty ? '(empty)' : '${data.length} field(s)'}');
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

void _printUsage() {
  stdout.writeln('''multyctl — local control for Zyxel Multy X (WSQ50)

Usage:
  multyctl info [--host H] [--port P] [--http]
  multyctl get <module-id>
  multyctl modules [filter]
  multyctl probe
  multyctl --help

Options (global):
  --host <ip>       default: $_defaultHost
  --port <n>        default: 443 (or 80 with --http)
  --http            use http:// instead of https://
  --timeout <s>     default: 20
  -v, --verbose     dump raw replies on errors

Examples:
  multyctl info                     # works on every WSQ50 (no auth)
  multyctl modules wifi             # list wifi-related modules
  multyctl get wan                  # only on an unpaired unit
  multyctl probe --verbose          # inventory what this unit will answer''');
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
  });

  final String? command;
  final List<String> positional;
  final String host;
  final int port;
  final bool http;
  final int timeout;
  final bool verbose;
  final bool help;

  static _Args parse(List<String> argv) {
    String? command;
    final pos = <String>[];
    String host = _defaultHost;
    int port = 0;
    bool http = false;
    int timeout = 20;
    bool verbose = false;
    bool help = false;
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
    );
  }
}
