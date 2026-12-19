import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:multy_zapi/multy_zapi.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'lan_scan.dart';
import 'zapi_service.dart';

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
    return HomeShell(session: _session!, onLogout: _onLogout);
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
        tokens: tokens, uuid: uuid, account: account, savedAt: DateTime.now());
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
                            color: Theme.of(context).colorScheme.onErrorContainer)),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              FilledButton.icon(
                onPressed: _busy ? null : _startLogin,
                icon: _busy
                    ? const SizedBox(
                        width: 20, height: 20,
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

// ───── Home shell (bottom nav) ──────────────────────────────────────────────

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.session, required this.onLogout});
  final CloudSession session;
  final VoidCallback onLogout;
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  String? _routerJid;
  final _routerCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initRouter();
  }

  Future<void> _initRouter() async {
    final saved = await _loadRouterJid();
    if (saved != null && mounted) {
      setState(() {
        _routerJid = saved;
        _routerCtrl.text = saved;
      });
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
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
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
      if (mounted) setState(() => _routerJid = jid);
    }
  }

  @override
  Widget build(BuildContext context) {
    final jid = _routerJid;
    if (jid == null) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Multy X'),
          actions: [
            IconButton(
                onPressed: widget.onLogout, icon: const Icon(Icons.logout)),
          ],
        ),
        body: Center(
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
        ),
      );
    }

    final service = ZapiService(session: widget.session, routerJid: jid);
    final screens = <Widget>[
      SiteScreen(service: service, onEditRouter: _promptRouterJid, onLogout: widget.onLogout),
      DevicesScreen(service: service),
      WifiScreen(service: service),
    ];
    return Scaffold(
      body: screens[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Site'),
          NavigationDestination(icon: Icon(Icons.devices_other_outlined), selectedIcon: Icon(Icons.devices_other), label: 'Devices'),
          NavigationDestination(icon: Icon(Icons.wifi_outlined), selectedIcon: Icon(Icons.wifi), label: 'WiFi'),
        ],
      ),
    );
  }
}

// ───── Site / Overview ──────────────────────────────────────────────────────

class SiteScreen extends StatefulWidget {
  const SiteScreen({super.key, required this.service, required this.onEditRouter, required this.onLogout});
  final ZapiService service;
  final VoidCallback onEditRouter;
  final VoidCallback onLogout;
  @override
  State<SiteScreen> createState() => _SiteScreenState();
}

class _SiteScreenState extends State<SiteScreen> {
  bool _loading = false;
  String? _error;
  SystemState? _state;
  WifiConfig? _wifi;
  List<MeshNode>? _extenders;
  int? _onlineDevices;
  int? _totalDevices;
  DateTime? _fetchedAt;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Sequential — Kotlin bridge opens/closes its own socket per call; cheap
      // enough for a one-shot refresh, and keeps the Zyxel rate-limiter happy.
      final sys = await widget.service.fetchSystemState();
      final wifi = await widget.service.fetchWifiConfig();
      final ext = await widget.service.fetchExtenders();
      final devs = await widget.service.fetchNetworkDevices();
      if (!mounted) return;
      setState(() {
        _state = sys;
        _wifi = wifi;
        _extenders = ext;
        _onlineDevices = devs.where((d) => d.online).length;
        _totalDevices = devs.length;
        _fetchedAt = DateTime.now();
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirmReboot() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reboot router?'),
        content: const Text(
            'The router will go offline for about 60-90 seconds. '
            'Everyone on the network will be disconnected.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reboot'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _loading = true);
    try {
      await widget.service.rebootMainRouter();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Reboot requested. The router will be back in ~90 s.')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Reboot failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Site'),
        actions: [
          IconButton(
              onPressed: _loading ? null : _refresh,
              icon: _loading
                  ? const SizedBox(
                      width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh)),
          IconButton(
              onPressed: widget.onEditRouter, icon: const Icon(Icons.router)),
          IconButton(
              onPressed: widget.onLogout, icon: const Icon(Icons.logout)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_error != null)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.onErrorContainer)),
                ),
              ),
            if (_state != null) _routerCard(context, _state!),
            if (_wifi != null) _wifiCard(context, _wifi!),
            if (_extenders != null) _meshCard(context, _extenders!),
            if (_onlineDevices != null) _devicesCard(context),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: _loading ? null : _confirmReboot,
              icon: const Icon(Icons.restart_alt),
              label: const Text('Reboot main router'),
            ),
            const SizedBox(height: 8),
            if (_fetchedAt != null)
              Text('Last refreshed ${_fetchedAt!.toLocal().toIso8601String().substring(11, 19)}',
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  Widget _routerCard(BuildContext ctx, SystemState s) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.router, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.model,
                          style: Theme.of(ctx).textTheme.titleLarge),
                      Text('SN ${s.serial} · ${s.firmware}',
                          style: Theme.of(ctx).textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(children: [
              _statChip(ctx, 'Uptime', s.uptimeHuman),
              _statChip(ctx, 'CPU', '${s.cpuPercent}%'),
              _statChip(ctx, 'Memory', '${s.memPercent}%'),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _wifiCard(BuildContext ctx, WifiConfig w) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(w.enabled ? Icons.wifi : Icons.wifi_off),
              const SizedBox(width: 12),
              Text('WiFi', style: Theme.of(ctx).textTheme.titleLarge),
            ]),
            const SizedBox(height: 8),
            _kv('2.4 GHz SSID', w.ssid24),
            _kv('5 GHz SSID', w.ssid5),
          ],
        ),
      ),
    );
  }

  Widget _meshCard(BuildContext ctx, List<MeshNode> ext) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.hub),
              const SizedBox(width: 12),
              Text('Mesh (${ext.length})', style: Theme.of(ctx).textTheme.titleLarge),
            ]),
            const SizedBox(height: 8),
            for (final e in ext)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  const Icon(Icons.circle, size: 10, color: Colors.green),
                  const SizedBox(width: 8),
                  Text(e.model),
                ]),
              ),
          ],
        ),
      ),
    );
  }

  Widget _devicesCard(BuildContext ctx) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.devices_other),
        title: const Text('Connected devices'),
        subtitle: Text('$_onlineDevices online · $_totalDevices total'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => (context.findAncestorStateOfType<_HomeShellState>()!)
            .setState(() {
          (context.findAncestorStateOfType<_HomeShellState>()!)._tab = 1;
        }),
      ),
    );
  }

  Widget _statChip(BuildContext ctx, String label, String value) {
    return Expanded(
      child: Column(
        children: [
          Text(value,
              style: Theme.of(ctx)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          Text(label,
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          SizedBox(width: 110, child: Text(k, style: const TextStyle(color: Colors.grey))),
          Expanded(child: SelectableText(v.isEmpty ? '—' : v)),
        ]),
      );
}

// ───── Devices ──────────────────────────────────────────────────────────────

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.service});
  final ZapiService service;
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  bool _loading = false;
  String? _error;
  List<ConnectedDevice>? _devices;
  DateTime? _fetchedAt;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final devs = await widget.service.fetchNetworkDevices();
      devs.sort((a, b) {
        if (a.online != b.online) return a.online ? -1 : 1;
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      });
      if (!mounted) return;
      setState(() {
        _devices = devs;
        _fetchedAt = DateTime.now();
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connected Devices'),
        actions: [
          IconButton(
              onPressed: _loading ? null : _refresh,
              icon: _loading
                  ? const SizedBox(
                      width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh)),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_error != null && _devices == null) {
      return Center(
          child: Padding(
              padding: const EdgeInsets.all(24),
              child: SelectableText(_error!, textAlign: TextAlign.center)));
    }
    final devices = _devices;
    if (devices == null) return const Center(child: CircularProgressIndicator());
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
              child: Row(children: [
                Text('$online online · ${devices.length} total',
                    style: Theme.of(context).textTheme.labelLarge),
                const Spacer(),
                if (_fetchedAt != null)
                  Text(_fetchedAt!.toLocal().toIso8601String().substring(11, 19),
                      style: Theme.of(context).textTheme.bodySmall),
              ]),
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
                    backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
                  )
                : null,
          );
        },
      ),
    );
  }
}

// ───── WiFi screen (view only for now) ──────────────────────────────────────

class WifiScreen extends StatefulWidget {
  const WifiScreen({super.key, required this.service});
  final ZapiService service;
  @override
  State<WifiScreen> createState() => _WifiScreenState();
}

class _WifiScreenState extends State<WifiScreen> {
  bool _loading = false;
  String? _error;
  WifiConfig? _wifi;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final w = await widget.service.fetchWifiConfig();
      if (!mounted) return;
      setState(() => _wifi = w);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('WiFi'),
        actions: [
          IconButton(
              onPressed: _loading ? null : _refresh,
              icon: _loading
                  ? const SizedBox(
                      width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_error != null)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(_error!,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onErrorContainer)),
              ),
            ),
          if (_wifi != null) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(_wifi!.enabled ? Icons.wifi : Icons.wifi_off),
                      const SizedBox(width: 12),
                      Text(_wifi!.enabled ? 'WiFi enabled' : 'WiFi disabled',
                          style: Theme.of(context).textTheme.titleMedium),
                    ]),
                    const SizedBox(height: 12),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('2.4 GHz SSID'),
                      subtitle: SelectableText(_wifi!.ssid24),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('5 GHz SSID'),
                      subtitle: SelectableText(_wifi!.ssid5),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
                'Editing WiFi (change SSID or password) will land in the next version. Reading works end-to-end.',
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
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
      final hosts = await _scanner.scanSubnet(ip,
          onProgress: (p) => mounted ? setState(() => _progress = p) : null);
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
          IconButton(onPressed: _running ? null : _run, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Padding(padding: const EdgeInsets.all(24), child: SelectableText(_error!));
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
              if (p != null) LinearProgressIndicator(value: p.done / p.total),
              if (p != null)
                Text('${p.done}/${p.total} probed · ${p.alive} alive',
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
                      subtitle:
                          h.hostname != null && h.hostname != h.ipv4 ? Text(h.ipv4) : null,
                    );
                  },
                ),
        ),
      ],
    );
  }
}
