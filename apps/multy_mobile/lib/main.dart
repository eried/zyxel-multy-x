import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:multy_zapi/multy_zapi.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'lan_scan.dart';
import 'native_xmpp_transport.dart';

void main() => runApp(const MultyApp());

class MultyApp extends StatelessWidget {
  const MultyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Multy X',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      home: const _Bootstrap(),
    );
  }
}

Future<File> _sessionFile() async {
  final dir = await getApplicationDocumentsDirectory();
  return File('${dir.path}/multy_session.json');
}

Future<String?> _loadRouterJid() async {
  final dir = await getApplicationDocumentsDirectory();
  final f = File('${dir.path}/multy_router.txt');
  if (!await f.exists()) return null;
  final s = (await f.readAsString()).trim();
  return s.isEmpty ? null : s;
}

Future<void> _saveRouterJid(String jid) async {
  final dir = await getApplicationDocumentsDirectory();
  final f = File('${dir.path}/multy_router.txt');
  await f.writeAsString(jid.trim());
}

/// Decides whether to show login or the main screen.
class _Bootstrap extends StatefulWidget {
  const _Bootstrap();

  @override
  State<_Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<_Bootstrap> {
  CloudSession? _session;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final f = await _sessionFile();
    final s = await CloudSession.load(file: f);
    if (!mounted) return;
    setState(() {
      _session = s;
      _loaded = true;
    });
  }

  void _onLoggedIn(CloudSession s) {
    setState(() => _session = s);
  }

  void _onLogout() async {
    final f = await _sessionFile();
    if (await f.exists()) await f.delete();
    if (!mounted) return;
    setState(() => _session = null);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_session == null) {
      return LoginScreen(onLoggedIn: _onLoggedIn);
    }
    return DevicesScreen(session: _session!, onLogout: _onLogout);
  }
}

// ───── Login ────────────────────────────────────────────────────────────────

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.onLoggedIn});

  final ValueChanged<CloudSession> onLoggedIn;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final AppLinks _links;
  StreamSubscription<Uri>? _sub;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _links = AppLinks();
    _sub = _links.uriLinkStream.listen(_onLink);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _startLogin() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = ZyxelCloudAuth();
    try {
      final ok = await launchUrl(
        auth.authorizeUrl(),
        mode: LaunchMode.externalApplication,
      );
      if (!ok) setState(() => _error = 'Could not open browser');
    } catch (e) {
      setState(() => _error = 'Could not open browser: $e');
    } finally {
      auth.close();
    }
  }

  Future<void> _onLink(Uri uri) async {
    final code = uri.queryParameters['code'];
    if (code == null || code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = ZyxelCloudAuth();
    try {
      final tokens = await auth.exchangeCode(code);
      final uuid = ZyxelCloudAuth.randomUuid();
      final account = await auth.fetchAccountInfo(
          accessToken: tokens.accessToken, uuid: uuid);
      final session = CloudSession(
        tokens: tokens,
        uuid: uuid,
        account: account,
        savedAt: DateTime.now(),
      );
      await session.save(file: await _sessionFile());
      if (!mounted) return;
      widget.onLoggedIn(session);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      auth.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              Text('Multy X',
                  style: Theme.of(context).textTheme.displaySmall,
                  textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text('Open-source client for Zyxel mesh',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                  textAlign: TextAlign.center),
              const Spacer(),
              if (_error != null) ...[
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(_error!,
                        style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onErrorContainer)),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              FilledButton.icon(
                onPressed: _busy ? null : _startLogin,
                icon: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.login),
                label: const Text('Sign in with MyZyxel'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const LanScanScreen())),
                icon: const Icon(Icons.wifi_find),
                label: const Text('Scan LAN (no login)'),
              ),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }
}

// ───── Devices ──────────────────────────────────────────────────────────────

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({
    super.key,
    required this.session,
    required this.onLogout,
  });

  final CloudSession session;
  final VoidCallback onLogout;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  bool _loading = false;
  String? _error;
  List<_Device>? _devices;
  DateTime? _fetchedAt;
  String? _routerJid;
  final _routerCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initRouter();
  }

  Future<void> _initRouter() async {
    final saved = await _loadRouterJid();
    if (saved != null) {
      setState(() {
        _routerJid = saved;
        _routerCtrl.text = saved;
      });
      _refresh();
    }
  }

  Future<void> _promptRouterJid() async {
    final jid = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Router JID'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'Looks like `xxxx-S<serial>@xmpp.zyxel.com`. Find it in the official app or check adb logs from a paired device.',
                  style: TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              TextField(
                controller: _routerCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'xxxx-S000000000@xmpp.zyxel.com',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, _routerCtrl.text.trim()),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    if (jid != null && jid.isNotEmpty) {
      await _saveRouterJid(jid);
      setState(() => _routerJid = jid);
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final jid = _routerJid;
    if (jid == null || jid.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Refresh my/info — Zyxel rotates both tokens on every call and the
      // router validates against the latest.
      final auth = ZyxelCloudAuth();
      final account = await auth.fetchAccountInfo(
        accessToken: widget.session.tokens.accessToken,
        uuid: widget.session.uuid,
      );
      auth.close();
      widget.session.account = account;
      await widget.session.save(file: await _sessionFile());

      // Native Kotlin path: Dart's TLS stack refuses the legacy cipher that
      // Zyxel's XMPP demands, so the transport is MainActivity.kt's method
      // channel, not XmppZapiTransport (which is still used on desktop once
      // we have the FFI/proxy workaround).
      final transport = NativeXmppTransport(
        username: account.xmppJid.split('@').first,
        password: account.xmppPassword,
        routerJid: jid,
        authenticationToken: account.authenticationToken,
        cloudId: account.cloudId,
      );
      try {
        final body = {
          'rpc': {
            'xmlns': 'urn:ietf:params:xml:ns:netconf:base:1.0',
            'message-id':
                DateTime.now().millisecondsSinceEpoch ~/ 1000,
            'operation': 'get-config',
            'params': {
              'filter': [
                {
                  'network-devices': {},
                  'xmlns':
                      'urn:zyxel:cpe:system:zyxel-system-network-device',
                  'type': 'subtree',
                  'root': 'network-devices',
                }
              ],
              'source': 'running',
            },
          },
        };
        final reply = await transport.send(body);
        final devices = _parseDevices(reply);
        if (!mounted) return;
        setState(() {
          _devices = devices;
          _fetchedAt = DateTime.now();
        });
      } finally {
        await transport.close();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<_Device> _parseDevices(Map<String, dynamic> reply) {
    try {
      final rr = reply['rpc-reply'] as Map<String, dynamic>;
      final data = rr['data'] as List?;
      if (data == null || data.isEmpty) return const [];
      final nd =
          (data.first as Map<String, dynamic>)['network-devices']
              as Map<String, dynamic>?;
      final list = (nd?['device'] as List?) ?? const [];
      final out = <_Device>[];
      for (final raw in list) {
        if (raw is Map) {
          out.add(_Device.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
      out.sort((a, b) {
        if (a.online != b.online) return a.online ? -1 : 1;
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      });
      return out;
    } catch (e) {
      throw Exception('Could not parse reply: $e\n$reply');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connected Devices'),
        actions: [
          IconButton(
            tooltip: 'Router JID',
            onPressed: _promptRouterJid,
            icon: const Icon(Icons.router),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: widget.onLogout,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _loading ? null : _refresh,
        child: _loading
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.refresh),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_routerJid == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Add your router before anything works.',
                  textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                  onPressed: _promptRouterJid,
                  child: const Text('Add router')),
            ],
          ),
        ),
      );
    }
    if (_error != null && _devices == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.error_outline,
                  size: 48, color: Theme.of(context).colorScheme.error),
              const SizedBox(height: 16),
              SelectableText(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry')),
            ],
          ),
        ),
      );
    }
    final devices = _devices;
    if (devices == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final online = devices.where((d) => d.online).length;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: devices.length + 1,
        itemBuilder: (ctx, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Text('$online online · ${devices.length} total',
                      style: Theme.of(context).textTheme.labelLarge),
                  const Spacer(),
                  if (_fetchedAt != null)
                    Text(_shortTime(_fetchedAt!),
                        style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            );
          }
          final d = devices[i - 1];
          return ListTile(
            leading: Icon(
              d.ethernet
                  ? Icons.cable
                  : d.is5G
                      ? Icons.wifi
                      : Icons.wifi_2_bar,
              color: d.online
                  ? (d.is5G ? Colors.teal : Colors.indigo)
                  : Colors.grey,
            ),
            title: Text(d.displayName,
                style: TextStyle(
                    color: d.online ? null : Colors.grey,
                    fontWeight: FontWeight.w500)),
            subtitle: Text(
                '${d.ipv4.isEmpty ? '—' : d.ipv4} · ${d.mac}${d.radio.isEmpty ? '' : ' · ${d.radio}'}'),
            trailing: d.guest
                ? Chip(
                    label: const Text('guest'),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    backgroundColor:
                        Theme.of(context).colorScheme.secondaryContainer,
                  )
                : null,
          );
        },
      ),
    );
  }
}

// ───── LAN scan (offline mode) ──────────────────────────────────────────────

class LanScanScreen extends StatefulWidget {
  const LanScanScreen({super.key});
  @override
  State<LanScanScreen> createState() => _LanScanScreenState();
}

class _LanScanScreenState extends State<LanScanScreen> {
  final _scanner = LanScanner();
  bool _running = false;
  String? _error;
  String? _subnet;
  LanScanProgress? _progress;
  List<LanHost>? _hosts;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _error = null;
      _progress = null;
    });
    try {
      final ip = await _scanner.localIpv4();
      if (ip == null) throw Exception('Could not find local IPv4 interface');
      final parts = ip.split('.');
      final subnet = '${parts[0]}.${parts[1]}.${parts[2]}.0/24';
      setState(() => _subnet = subnet);
      final hosts = await _scanner.scanSubnet(
        ip,
        onProgress: (p) => mounted ? setState(() => _progress = p) : null,
      );
      if (!mounted) return;
      setState(() => _hosts = hosts);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('LAN Scan'),
        actions: [
          IconButton(
              onPressed: _running ? null : _run,
              icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: SelectableText(_error!),
      );
    }
    final hosts = _hosts;
    final p = _progress;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_subnet == null ? '…' : 'Subnet: $_subnet',
                  style: Theme.of(context).textTheme.labelLarge),
              if (p != null)
                LinearProgressIndicator(value: p.done / p.total),
              if (p != null)
                Text(
                    '${p.done}/${p.total} probed · ${p.alive} alive',
                    style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: hosts == null
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  itemCount: hosts.length,
                  itemBuilder: (ctx, i) {
                    final h = hosts[i];
                    return ListTile(
                      leading: const Icon(Icons.devices),
                      title: Text(h.displayName),
                      subtitle: h.hostname != null && h.hostname != h.ipv4
                          ? Text(h.ipv4)
                          : null,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

String _shortTime(DateTime t) {
  String two(int x) => x.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

class _Device {
  _Device({
    required this.online,
    required this.name,
    required this.hostName,
    required this.mac,
    required this.ipv4,
    required this.deviceType,
    required this.connectionType,
    required this.radioBand,
    required this.rssi,
    required this.guest,
  });

  final bool online;
  final String name;
  final String hostName;
  final String mac;
  final String ipv4;
  final String deviceType;
  final String connectionType;
  final String radioBand;
  final int? rssi;
  final bool guest;

  bool get ethernet => connectionType == 'ethernet';
  bool get is5G => radioBand.toLowerCase().contains('5g');
  String get displayName {
    final n = name.trim();
    if (n.isNotEmpty && n != '*') return n;
    final h = hostName.trim();
    if (h.isNotEmpty) return h;
    return mac;
  }

  String get radio {
    if (ethernet) return 'Ethernet';
    final r = radioBand;
    if (r.isEmpty && rssi == null) return '';
    return rssi == null ? r : '$r · ${rssi}%';
  }

  factory _Device.fromJson(Map<String, dynamic> j) {
    final wifi =
        (j['wifi-status'] as Map?)?.cast<String, dynamic>() ?? const {};
    return _Device(
      online: j['alive-status'] == true,
      name: (j['device-name'] as String?) ?? '',
      hostName: (j['host-name'] as String?) ?? '',
      mac: (j['id'] as String?) ?? '',
      ipv4: (j['ipv4-address'] as String?) ?? '',
      deviceType: (j['device-type'] as String?) ?? '',
      connectionType: (j['connection-type'] as String?) ?? '',
      radioBand: (wifi['radio'] as String?) ?? '',
      rssi: (wifi['rssi'] as num?)?.toInt(),
      guest: j['guest'] == true,
    );
  }
}
