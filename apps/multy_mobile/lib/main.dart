import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:multy_zapi/multy_zapi.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'connectivity_banner.dart';
import 'error_view.dart';
import 'lan_scan.dart';
import 'mac_vendor.dart';
import 'manage_screen.dart';
import 'mesh_screen.dart';
import 'native_xmpp_transport.dart';
import 'openmulty_mark.dart';
import 'parental_screen.dart';
import 'port_templates.dart';
import 'router_history.dart';
import 'signal_quality.dart';
import 'site_switcher.dart';
import 'tab_refresh.dart';
import 'local_cache.dart';
import 'wifi_qr.dart';
import 'ui_tokens.dart';
import 'zapi_service.dart';

void main() => runApp(const MultyApp());

class MultyApp extends StatelessWidget {
  const MultyApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Shared seed: cyan→blue from the OpenMulty mark. Light and dark
    // both derive from it so the brand stays recognisable when the
    // system switches at dusk; themeMode: system defers to the OS
    // (dark follows automatically on Android 10+ / iOS 13+).
    const seed = Color(0xFF3B82F6);
    return MaterialApp(
      title: 'Open Multy',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: seed),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      themeMode: ThemeMode.system,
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
    // Mock mode: skip the sign-in gate and synthesize a placeholder
    // session so a dev build can reach HomeShell with no MyZyxel
    // credentials at all. ZapiService also honours MOCK_HOST and
    // routes writes through the local mock_zyxel instead of the
    // cloud, so nothing actually touches Zyxel's servers.
    const mockHost = String.fromEnvironment('MOCK_HOST');
    if (mockHost.isNotEmpty) {
      await _saveRouterJid('mock@mock.zyxel.local/device');
      setState(() {
        _session = CloudSession(
          tokens: AccessTokens(
              accessToken: 'mock',
              refreshToken: 'mock',
              expiresIn: 3600,
              createdAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
              tokenType: 'bearer'),
          uuid: 'mock-uuid',
          account: CloudAccountInfo(
              cloudId: 'mock',
              email: 'mock@mock.local',
              authenticationToken: 'mock',
              xmppJid: 'mock@mock.zyxel.local',
              xmppPassword: 'mock',
              xmppIpAddresses: const []),
          savedAt: DateTime.now(),
        );
        _loaded = true;
      });
      return;
    }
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
      debugPrint('[error] open browser: $e');
      setState(() => _error = 'Could not open browser');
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
              Center(
                child: OpenMultyMark(
                  size: 160,
                  foreground: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 18),
              Text('Open-source client for Zyxel Multy',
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
              Center(
                  child: FilledButton.icon(
                onPressed: _busy ? null : _startLogin,
                icon: _busy
                    ? const SizedBox(
                        width: 20, height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.login),
                label: const Text('Sign in with MyZyxel'),
              )),
              const SizedBox(height: 12),
              Center(
                  child: OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const LanScanScreen())),
                icon: const Icon(Icons.wifi_find),
                label: const Text('Scan LAN (no login)'),
              )),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }
}

/// Signing out is one icon in a corner, and getting back in means the
/// MyZyxel sign-in again, so a stray tap must not be enough.
Future<void> confirmSignOut(
    BuildContext context, VoidCallback signOut) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dctx) => AlertDialog(
      title: const Text('Sign out?'),
      content: const Text(
          'You will need to sign in with MyZyxel again to reach your '
          'routers. Nothing on the routers changes.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(dctx, true),
            child: const Text('Sign out')),
      ],
    ),
  );
  if (ok == true) signOut();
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
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  ZapiService? _service;

  @override
  void initState() {
    super.initState();
    activeTab.value = _tab;
    _initRouter();
  }

  void _selectTab(int i) {
    setState(() => _tab = i);
    activeTab.value = i;
  }

  Future<void> _initRouter() async {
    await RouterHistoryStore.load();
    final saved = await _loadRouterJid();
    if (saved != null && mounted) {
      setState(() {
        _routerJid = saved;
        _routerCtrl.text = saved;
      });
      await RouterHistoryStore.touch(saved);
    }
    final paired = await _fetchPaired();
    if (paired == null || !mounted) return;
    // Routers added before names were stored still show their raw code;
    // give them the name the cloud reports.
    await RouterHistoryStore.applyNames({
      for (final p in paired)
        if (p.xmppAccount.isNotEmpty) bareJid(p.xmppAccount): p.displayName,
    });
    // First run with a single router on the account: there is nothing
    // to choose, so use it straight away.
    final usable = paired.where((p) => p.xmppAccount.isNotEmpty).toList();
    if (saved == null && _routerJid == null && usable.length == 1 && mounted) {
      await _switchRouter(usable.first.xmppAccount,
          name: usable.first.displayName);
    }
  }

  Future<List<PairedDevice>?> _fetchPaired() async {
    final auth = ZyxelCloudAuth();
    try {
      return await auth.fetchPairedDevices(
        authenticationToken: widget.session.account.authenticationToken,
        cloudId: widget.session.account.cloudId,
      );
    } catch (_) {
      return null;
    } finally {
      auth.close();
    }
  }

  Future<void> _switchRouter(String jid, {String? name}) async {
    await _saveRouterJid(jid);
    await RouterHistoryStore.touch(jid, name: name);
    if (mounted) {
      setState(() {
        _routerJid = jid;
        _routerCtrl.text = jid;
      });
    }
  }

  Future<void> _promptRouterJid() async {
    // Try the cloud-side paired-device list first — the stock app uses
    // this to populate the router picker. Falls back to a manual JID
    // field if the cloud call fails or the account has no pucks.
    List<PairedDevice>? paired;
    String? listError;
    final auth = ZyxelCloudAuth();
    try {
      paired = await auth.fetchPairedDevices(
        authenticationToken: widget.session.account.authenticationToken,
        cloudId: widget.session.account.cloudId,
      );
    } catch (e) {
      listError = e.toString();
    } finally {
      auth.close();
    }
    if (!mounted) return;
    final picked = await showModalBottomSheet<_PickedRouter>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _RouterPickerSheet(
        paired: paired ?? const [],
        error: listError,
        manualCtrl: _routerCtrl,
      ),
    );
    if (picked != null && picked.jid.isNotEmpty) {
      await _switchRouter(picked.jid, name: picked.name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final jid = _routerJid;
    if (jid == null) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Open Multy'),
          actions: [
            IconButton(
                tooltip: 'Sign out',
                onPressed: () => confirmSignOut(context, widget.onLogout),
                icon: const Icon(Icons.logout)),
          ],
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.router_outlined,
                    size: 56,
                    color: Theme.of(context).colorScheme.primary),
                const SizedBox(height: 20),
                Text('Connect your router',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center),
                const SizedBox(height: 12),
                Text(
                  'You are signed in. Choose which Multy router to manage '
                  'from the ones linked to your MyZyxel account. You can '
                  'add more or switch between them later.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                    onPressed: _promptRouterJid,
                    icon: const Icon(Icons.add),
                    label: const Text('Choose router')),
              ],
            ),
          ),
        ),
      );
    }

    // One service per router, kept across rebuilds so its connectivity
    // state (which drives the offline banner) is not reset every frame.
    if (_service == null || _service!.routerJid != jid) {
      _service = ZapiService(session: widget.session, routerJid: jid);
    }
    final service = _service!;
    // Keyed by router so a switch remounts each tab: it then shows that
    // router's own cached snapshot and refetches, instead of keeping the
    // previous router's data on screen.
    final screens = <Widget>[
      SiteScreen(
        key: ValueKey('site:$jid'),
        service: service,
        currentJid: jid,
        onSwitchRouter: _switchRouter,
        onAddRouter: _promptRouterJid,
        onLogout: widget.onLogout,
      ),
      MeshScreen(key: ValueKey('mesh:$jid'), service: service),
      DevicesScreen(key: ValueKey('devices:$jid'), service: service),
      WifiScreen(key: ValueKey('wifi:$jid'), service: service),
    ];
    return Scaffold(
      key: _scaffoldKey,
      drawer: RouterHistoryDrawer(
        currentJid: jid,
        onSwitch: _switchRouter,
        onManage: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => RouterHistoryScreen(currentJid: jid))),
        onAddRouter: _promptRouterJid,
      ),
      // IndexedStack keeps all four tabs mounted so switching does not
      // dispose their state and re-trigger fetches; the previously
      // loaded Mesh/Devices snapshots stay instantly visible on return.
      // The connectivity banner floats as an overlay just above the
      // NavigationBar so the content does not shift down when it
      // appears.
      body: Stack(
        children: [
          Positioned.fill(
            child: IndexedStack(index: _tab, children: screens),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ConnectivityBanner(service: service),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: _selectTab,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Site'),
          NavigationDestination(icon: Icon(Icons.hub_outlined), selectedIcon: Icon(Icons.hub), label: 'Mesh'),
          NavigationDestination(icon: Icon(Icons.devices_other_outlined), selectedIcon: Icon(Icons.devices_other), label: 'Devices'),
          NavigationDestination(icon: Icon(Icons.wifi_outlined), selectedIcon: Icon(Icons.wifi), label: 'WiFi'),
        ],
      ),
    );
  }
}

// ───── Router picker (paired-device list from cloud) ───────────────────────

class _PickedRouter {
  const _PickedRouter(this.jid, this.name);
  final String jid;
  final String? name; // null when the JID was typed by hand
}

class _RouterPickerSheet extends StatelessWidget {
  const _RouterPickerSheet({
    required this.paired,
    required this.error,
    required this.manualCtrl,
  });
  final List<PairedDevice> paired;
  final String? error;
  final TextEditingController manualCtrl;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
            left: 16, right: 16, bottom: MediaQuery.of(context).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Pick a router',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (paired.isEmpty) ...[
              Text(
                error == null
                    ? 'No routers on your MyZyxel account yet.'
                    : 'Could not reach the cloud: $error',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
            ] else ...[
              for (final p in paired)
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.router,
                      color: p.isOnline
                          ? Theme.of(context).colorScheme.primary
                          : AppPalette.offline,
                    ),
                    title: Text(p.displayName),
                    subtitle: Text(
                      '${p.model} · ${p.isOnline ? "online" : "offline"}'
                      '${p.firmwareVersion.isNotEmpty ? " · fw ${p.firmwareVersion}" : ""}',
                    ),
                    onTap: p.xmppAccount.isEmpty
                        ? null
                        : () => Navigator.pop(context,
                            _PickedRouter(p.xmppAccount, p.displayName)),
                  ),
                ),
              const SizedBox(height: 16),
            ],
            Text('Or enter the router address (JID) by hand',
                style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            TextField(
              controller: manualCtrl,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'xxxx-S000000000@xmpp.zyxel.com',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel')),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.pop(
                      context, _PickedRouter(manualCtrl.text.trim(), null)),
                  child: const Text('Use address'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ───── Site / Overview ──────────────────────────────────────────────────────

class SiteScreen extends StatefulWidget {
  const SiteScreen({
    super.key,
    required this.service,
    required this.currentJid,
    required this.onSwitchRouter,
    required this.onAddRouter,
    required this.onLogout,
  });
  final ZapiService service;
  final String currentJid;
  final ValueChanged<String> onSwitchRouter;
  final VoidCallback onAddRouter;
  final VoidCallback onLogout;
  @override
  State<SiteScreen> createState() => _SiteScreenState();
}

class _SiteScreenState extends State<SiteScreen>
    with RefreshWhenShown<SiteScreen> {
  @override
  int get tabIndex => 0;
  @override
  DateTime? get lastRead => _fromCache ? null : _fetchedAt;
  @override
  bool get refreshing => _loading;
  @override
  void refreshNow() => _refresh();

  bool _loading = false;
  String? _error;
  SystemState? _state;
  List<WifiNetwork>? _wifiNetworks;
  List<MeshNode>? _extenders;
  int? _onlineDevices;
  int? _totalDevices;
  DateTime? _fetchedAt;
  // True until the first successful live fetch after a cache hydrate.
  bool _fromCache = false;
  String get _cacheKey => 'site:${widget.service.routerJid}';

  /// How many addresses are reserved and ports open, for the rows that
  /// lead to those lists. Read from their saved copies, so it costs
  /// the router nothing; null until those screens have been opened.
  int? _reservedCount;
  int? _portCount;

  Future<void> _loadCounts() async {
    final jid = widget.service.routerJid;
    final dhcp = (await LocalCache.load('dhcp:$jid'))?.data;
    final ports = (await LocalCache.load('portfw:$jid'))?.data;
    if (!mounted) return;
    setState(() {
      _reservedCount = dhcp is List ? dhcp.length : null;
      final rules = ports is Map ? ports['port-forward-rules'] : null;
      _portCount = rules is List ? rules.length : null;
    });
  }

  @override
  void initState() {
    super.initState();
    _hydrateFromCache();
    _refresh();
    _loadCounts();
    // A port or reservation added from another tab changes the counts.
    activeTab.addListener(_onTabShown);
    widget.service.reconnected.addListener(_onReconnected);
  }

  void _onTabShown() {
    if (activeTab.value == 0) _loadCounts();
  }

  void _onReconnected() {
    if (mounted && !_loading) _refresh();
  }

  @override
  void dispose() {
    activeTab.removeListener(_onTabShown);
    widget.service.reconnected.removeListener(_onReconnected);
    super.dispose();
  }

  Future<void> _hydrateFromCache() async {
    final entry = await LocalCache.load(_cacheKey);
    if (!mounted || entry == null) return;
    if (_state != null && !_fromCache) return;
    try {
      final d = (entry.data as Map).cast<String, dynamic>();
      final sys = SystemState.fromJson(
          (d['system'] as Map).cast<String, dynamic>());
      final ext = [
        for (final e in (d['extenders'] as List? ?? const []))
          if (e is Map) MeshNode.fromJson(e.cast<String, dynamic>())
      ];
      final bss = [
        for (final e in (d['wifi'] as List? ?? const []))
          if (e is Map) WifiBss.fromJson(e.cast<String, dynamic>())
      ];
      setState(() {
        _state = sys;
        _extenders = ext;
        _wifiNetworks = bss.isEmpty ? null : groupWifiBssByNetwork(bss);
        _onlineDevices = (d['onlineDevices'] as num?)?.toInt();
        _totalDevices = (d['totalDevices'] as num?)?.toInt();
        _fetchedAt = entry.at;
        _fromCache = true;
      });
    } catch (_) {}
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    // Sys first, so the header stops saying "Connecting…" as soon as the
    // router replied at all. Then surface each follow-up card the moment
    // its own call returns and don't let a slow or wedged one block the
    // rest. 45 s per call covers the 60 s XMPP data_model drain worst
    // case with headroom.
    const t = Duration(seconds: 45);
    debugPrint('[Site] refresh start jid=${widget.service.routerJid}');
    try {
      final sys = await widget.service.fetchSystemState().timeout(t);
      debugPrint('[Site] fetchSystemState ok model=${sys.model}');
      if (!mounted) return;
      setState(() {
        _state = sys;
        _fetchedAt = DateTime.now();
        _fromCache = false;
      });

      List<WifiBss> wifiBss = const [];
      Future<void> wifi() async {
        try {
          final bss = await widget.service.fetchWifiBssList().timeout(t);
          if (!mounted) return;
          wifiBss = bss;
          setState(() => _wifiNetworks = groupWifiBssByNetwork(bss));
        } catch (e) {
          debugPrint('[Site] fetchWifiBssList failed: $e');
        }
      }

      Future<void> mesh() async {
        try {
          final ext = await widget.service
              .fetchExtenders(mainRouterModel: sys.model)
              .timeout(t);
          if (!mounted) return;
          setState(() => _extenders = ext);
        } catch (e) {
          debugPrint('[Site] fetchExtenders failed: $e');
        }
      }

      Future<void> devices() async {
        try {
          final devs = await widget.service.fetchNetworkDevices().timeout(t);
          if (!mounted) return;
          setState(() {
            _onlineDevices = devs.where((d) => d.online).length;
            _totalDevices = devs.length;
          });
        } catch (e) {
          debugPrint('[Site] fetchNetworkDevices failed: $e');
        }
      }

      // Serial, not Future.wait: the Zyxel XMPP broker returns SASL
      // <not-authorized/> when the same user auths twice in parallel,
      // so overlapping calls kill each other even though the router
      // would happily answer any single one.
      await wifi();
      await mesh();
      await devices();

      // Persist whatever came back so the next cold open can paint
      // the router card, extender list, wifi card and device counts
      // instantly. If any follow-up card's fetch failed (wifi, mesh or
      // devices), keep its previous cached value instead of overwriting
      // it with nothing: a single flaky call shouldn't erase a card
      // the user had a moment ago.
      final prev = await LocalCache.load(_cacheKey);
      final prevMap = (prev?.data is Map)
          ? (prev!.data as Map).cast<String, dynamic>()
          : <String, dynamic>{};
      // Fall back on `null` only (fetch never landed), not on empty
      // (fetch legitimately returned zero): the user might have just
      // removed every extender and we shouldn't keep painting ghosts.
      // ignore: discarded_futures
      LocalCache.save(_cacheKey, {
        'system': sys.toJson(),
        if (_extenders != null)
          'extenders': [for (final e in _extenders!) e.toJson()]
        else if (prevMap['extenders'] != null)
          'extenders': prevMap['extenders'],
        if (wifiBss.isNotEmpty)
          'wifi': [for (final b in wifiBss) b.toJson()]
        else if (prevMap['wifi'] != null)
          'wifi': prevMap['wifi'],
        if (_onlineDevices != null)
          'onlineDevices': _onlineDevices
        else if (prevMap['onlineDevices'] != null)
          'onlineDevices': prevMap['onlineDevices'],
        if (_totalDevices != null)
          'totalDevices': _totalDevices
        else if (prevMap['totalDevices'] != null)
          'totalDevices': prevMap['totalDevices'],
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Short one-liner the switcher header shows under the nickname.
  /// Prefers "`<model>` · online N min ago" when the Site refresh has
  /// a snapshot; falls back to the JID or a generic status when the
  /// screen is still loading or an error is in play.
  String _switcherStatusLine() {
    final s = _state;
    if (s == null) {
      return _loading ? 'Connecting…' : 'Not reached yet';
    }
    final model = s.model.isEmpty ? 'Zyxel router' : s.model;
    final at = _fetchedAt;
    if (at == null) return model;
    return _fromCache
        ? '$model · cached ${relativeAge(at)}'
        : '$model · ${relativeAge(at)}';
  }

  Future<void> _confirmReboot() async {
    final ok = await showDestructiveConfirm(
      context,
      title: 'Reboot router?',
      confirmLabel: 'Reboot',
      content: const Text(
        'Offline for about 90 seconds. Every device disconnects.',
        textAlign: TextAlign.center,
      ),
    );
    if (!ok || !mounted) return;
    setState(() => _loading = true);
    try {
      await widget.service.rebootMainRouter();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Reboot requested. The router will be back in ~90 s.')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(failureMessage("Reboot didn't go through", e))));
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
        bottom: loadingBar(_loading),
        actions: [
          IconButton(
              tooltip: 'Sign out',
              onPressed: () => confirmSignOut(context, widget.onLogout),
              icon: const Icon(Icons.logout)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // The switcher always renders, even when the current router
            // is unreachable - otherwise a user with a dead main router
            // would have no way to switch to a different one.
            SiteSwitcherHeader(
              currentJid: widget.currentJid,
              statusLine: _switcherStatusLine(),
              onSwitch: widget.onSwitchRouter,
              onAddRouter: widget.onAddRouter,
            ),
            if (_error != null && _state == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: RouterErrorView(
                  error: _error!,
                  onRetry: _refresh,
                ),
              ),
            if (_error != null && _state != null)
              Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: RouterErrorView(
                  error: _error!,
                  onRetry: _refresh,
                  compact: true,
                ),
              ),
            if (_state != null) _routerCard(context, _state!),
            if (_wifiNetworks != null) _wifiCard(context, _wifiNetworks!),
            if (_extenders != null) _meshCard(context, _extenders!),
            if (_onlineDevices != null) _devicesCard(context),
            Card(
              child: ListTile(
                leading: const Icon(Icons.pin),
                title: const Text('DHCP reservations'),
                subtitle: Text(reservedSummary(_reservedCount)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(
                        builder: (_) => DhcpScreen(service: widget.service)))
                    .then((_) => _loadCounts()),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: const Text('Port forwarding'),
                subtitle: Text(portSummary(_portCount)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(
                        builder: (_) =>
                            PortForwardScreen(service: widget.service)))
                    .then((_) => _loadCounts()),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.block),
                title: const Text('Parental control'),
                subtitle: const Text('Cut a device off from the internet'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) =>
                        ParentalControlScreen(service: widget.service))),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.tune),
                title: const Text('All settings'),
                subtitle: const Text('Firewall, internet, UPnP, firmware'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => ManageScreen(service: widget.service))),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _loading ? null : _confirmReboot,
                icon: const Icon(Icons.restart_alt, size: 18),
                label: const Text('Reboot main router'),
              ),
            ),
            const SizedBox(height: 8),
            if (_fetchedAt != null)
              Text(
                _fromCache
                    ? 'Cached snapshot, ${relativeAge(_fetchedAt!)}'
                    : 'Last refreshed ${relativeAge(_fetchedAt!)}',
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
          ],
        ),
      ),
    );
  }

  Widget _routerCard(BuildContext ctx, SystemState s) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showRouterDetails(s),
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
      ),
    );
  }

  Widget _wifiCard(BuildContext ctx, List<WifiNetwork> nets) {
    final visible = nets.where((n) => !n.isBackhaul).toList();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _goTab(3),
        child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.wifi),
              const SizedBox(width: 12),
              Expanded(
                child: Text('WiFi (${visible.length})',
                    style: Theme.of(ctx).textTheme.titleLarge),
              ),
              const Icon(Icons.chevron_right),
            ]),
            const SizedBox(height: 8),
            for (final n in visible)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Icon(n.enabled ? Icons.wifi : Icons.wifi_off,
                      size: 20, color: n.enabled ? null : AppPalette.offline),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(n.ssid,
                            style: const TextStyle(fontWeight: FontWeight.w500)),
                        Text('${n.bands.join(" + ")} · ${n.security}',
                            style: Theme.of(ctx).textTheme.bodySmall),
                      ],
                    ),
                  ),
                  if (n.isGuest)
                    Chip(
                      label: const Text('guest'),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      backgroundColor:
                          Theme.of(ctx).colorScheme.secondaryContainer,
                    ),
                ]),
              ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _meshCard(BuildContext ctx, List<MeshNode> ext) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showMeshDetails(ext),
        child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.hub),
              const SizedBox(width: 12),
              Expanded(
                child: Text('Mesh (${ext.length})',
                    style: Theme.of(ctx).textTheme.titleLarge),
              ),
              const Icon(Icons.chevron_right),
            ]),
            const SizedBox(height: 8),
            for (final e in ext)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  const Icon(Icons.circle, size: 10, color: AppPalette.online),
                  const SizedBox(width: 8),
                  Text(e.model),
                ]),
              ),
          ],
        ),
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
        onTap: () => _goTab(2),
      ),
    );
  }

  /// Switch the bottom tab: 1 Mesh, 2 Devices, 3 WiFi.
  void _goTab(int i) {
    final shell = context.findAncestorStateOfType<_HomeShellState>();
    shell?._selectTab(i);
  }

  Widget _detailRow(BuildContext ctx, String k, String v, {bool copy = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        SizedBox(
            width: 92,
            child: Text(k,
                style: TextStyle(
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                    fontSize: 13))),
        Expanded(child: Text(v.isEmpty ? '-' : v)),
        if (copy && v.isNotEmpty)
          IconButton(
            tooltip: 'Copy $k',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.copy, size: 16),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: v));
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('$k copied')));
            },
          ),
      ]),
    );
  }

  void _showRouterDetails(SystemState s) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(s.model),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          _detailRow(ctx, 'Serial', s.serial, copy: true),
          _detailRow(ctx, 'Firmware', s.firmware, copy: true),
          _detailRow(ctx, 'Uptime', s.uptimeHuman),
          _detailRow(ctx, 'Router time', s.datetime),
          _detailRow(ctx, 'CPU', '${s.cpuPercent}%'),
          _detailRow(ctx, 'Memory', '${s.memPercent}%'),
        ]),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ManageScreen(service: widget.service)));
            },
            child: const Text('All settings'),
          ),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  void _showMeshDetails(List<MeshNode> ext) {
    final backhaul = (_wifiNetworks ?? const <WifiNetwork>[])
        .where((n) => n.isBackhaul)
        .toList();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Mesh'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _detailRow(ctx, 'Main unit', _state?.model ?? ''),
            for (final e in ext)
              _detailRow(
                  ctx,
                  'Extender',
                  e.backhaulRssi == null
                      ? e.model
                      : '${e.model} · link ${e.backhaulRssi}%'),
            if (ext.isEmpty) _detailRow(ctx, 'Extenders', 'None'),
            if (backhaul.isNotEmpty) ...[
              const Divider(height: 20),
              Text('Link between units',
                  style: Theme.of(ctx).textTheme.titleSmall),
              const SizedBox(height: 4),
              for (final n in backhaul) ...[
                _detailRow(ctx, 'Network', n.ssid),
                _detailRow(ctx, 'Bands', n.bands.join(' + ')),
                _detailRow(ctx, 'Security', n.security),
              ],
              const SizedBox(height: 6),
              Text(
                'The units use this hidden network to talk to each other. '
                'The router manages it, so there is nothing to set.',
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _goTab(1);
            },
            child: const Text('Show map'),
          ),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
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

}

// ───── Devices ──────────────────────────────────────────────────────────────

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.service});
  final ZapiService service;
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen>
    with RefreshWhenShown<DevicesScreen> {
  @override
  int get tabIndex => 2;
  @override
  DateTime? get lastRead => _fromCache ? null : _fetchedAt;
  @override
  bool get refreshing => _loading;
  @override
  void refreshNow() => _refresh();

  bool _loading = false;
  String? _error;
  List<ConnectedDevice>? _devices;
  DateTime? _fetchedAt;
  // True when the list is showing the disk-cached snapshot and no fresh
  // fetch has landed yet.
  bool _fromCache = false;
  String get _cacheKey => 'devices:${widget.service.routerJid}';

  // Filters.
  String _query = '';
  bool _hideOffline = false;
  bool _only5G = false;
  bool _only24 = false;
  bool _onlyEth = false;
  bool _onlyGuest = false;

  // Multi-select state: set of MACs. When non-empty the AppBar switches
  // to contextual mode showing batch actions.
  final Set<String> _selected = {};

  bool get _selectMode => _selected.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _hydrateFromCache();
    _refresh();
    widget.service.reconnected.addListener(_onReconnected);
  }

  void _onReconnected() {
    if (mounted && !_loading) _refresh();
  }

  @override
  void dispose() {
    widget.service.reconnected.removeListener(_onReconnected);
    super.dispose();
  }

  Future<void> _hydrateFromCache() async {
    final entry = await LocalCache.load(_cacheKey);
    if (!mounted || entry == null) return;
    // A fresh fetch may have beaten us here.
    if (_devices != null && !_fromCache) return;
    try {
      final devs = [
        for (final e in (entry.data as List? ?? const []))
          if (e is Map) ConnectedDevice.fromJson(e.cast<String, dynamic>())
      ];
      setState(() {
        _devices = devs;
        _fetchedAt = entry.at;
        _fromCache = true;
      });
    } catch (_) {}
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      var devs = await widget.service.fetchNetworkDevices();
      // Online first, then named devices A to Z, then the ones the
      // router has no name for (shown by MAC), by address.
      bool unnamed(ConnectedDevice d) =>
          d.displayName.isEmpty || d.displayName == '*';
      devs.sort((a, b) {
        if (a.online != b.online) return a.online ? -1 : 1;
        final ua = unnamed(a), ub = unnamed(b);
        if (ua != ub) return ua ? 1 : -1;
        if (ua) return a.mac.toLowerCase().compareTo(b.mac.toLowerCase());
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      });
      if (!mounted) return;
      // With a list already on screen, work out the mesh units before
      // swapping it in, so the "Mesh unit" line does not blink away
      // and back. A first load shows the list at once and marks after.
      final hadList = _devices != null;
      if (hadList) {
        devs = await _withExtenderClients(devs);
        if (!mounted) return;
      }
      final shown = devs;
      setState(() {
        _devices = shown;
        _fetchedAt = DateTime.now();
        _fromCache = false;
      });
      // ignore: discarded_futures
      LocalCache.save(_cacheKey, [for (final d in shown) d.toJson()]);
      if (!hadList) {
        // ignore: discarded_futures
        _markExtenderClients(shown);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// [devs] with the extender's clients marked (see
  /// [assignToExtender]). Quiet: a failure returns the list as it was,
  /// which only costs the details dialog its "Mesh unit" row.
  Future<List<ConnectedDevice>> _withExtenderClients(
      List<ConnectedDevice> devs) async {
    final units = devs.where((d) => d.isMeshUnit).toList();
    if (units.length != 1) return devs;
    try {
      final stations = await widget.service.fetchMainUnitStations();
      return assignToExtender(devs, stations, units.single.mac.toLowerCase());
    } catch (_) {
      return devs;
    }
  }

  /// Marks a list that is already on screen.
  Future<void> _markExtenderClients(List<ConnectedDevice> devs) async {
    final marked = await _withExtenderClients(devs);
    if (!mounted || identical(marked, devs) || !identical(_devices, devs)) {
      return;
    }
    setState(() => _devices = marked);
    // ignore: discarded_futures
    LocalCache.save(_cacheKey, [for (final d in marked) d.toJson()]);
  }

  String? _unitOf(ConnectedDevice d) =>
      meshUnitLabel(_devices ?? const <ConnectedDevice>[], d);

  List<ConnectedDevice> _filtered() {
    final src = _devices ?? const <ConnectedDevice>[];
    final q = _query.trim().toLowerCase();
    return src.where((d) {
      if (_hideOffline && !d.online) return false;
      if (_only5G && !(d.is5G && !d.ethernet)) return false;
      if (_only24 && !(!d.is5G && !d.ethernet)) return false;
      if (_onlyEth && !d.ethernet) return false;
      if (_onlyGuest && !d.guest) return false;
      if (q.isEmpty) return true;
      final hay = '${d.displayName} ${d.hostName} ${d.mac} ${d.ipv4} '
              '${d.manufacturer} ${d.hostType}'
          .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  void _toggle(String mac) {
    setState(() {
      if (!_selected.remove(mac)) _selected.add(mac);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_selectMode
            ? '${_selected.length} selected'
            : 'Devices'),
        leading: _selectMode
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(_selected.clear))
            : null,
        actions: _selectMode
            ? [
                IconButton(
                  tooltip: 'Batch actions',
                  icon: const Icon(Icons.more_vert),
                  onPressed: _openBatchSheet,
                ),
              ]
            : null,
        bottom: loadingBar(_loading),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_error != null && _devices == null) {
      return RouterErrorView(error: _error!, onRetry: _refresh);
    }
    final devices = _devices;
    if (devices == null) return const Center(child: CircularProgressIndicator());
    final list = _filtered();
    final online = devices.where((d) => d.online).length;

    return Column(
      children: [
        _filterBar(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Row(children: [
            Text(
              '${list.length} shown · $online online · ${devices.length} total',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const Spacer(),
            if (_fetchedAt != null)
              Text(
                _fromCache
                    ? 'cached · ${relativeAge(_fetchedAt!)}'
                    : relativeAge(_fetchedAt!),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: _fromCache
                          ? Theme.of(context).colorScheme.onSurfaceVariant
                          : null,
                    ),
              ),
          ]),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: list.length,
              itemBuilder: (ctx, i) => _deviceTile(list[i]),
            ),
          ),
        ),
      ],
    );
  }

  Widget _filterBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(children: [
        TextField(
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search, size: 20),
            hintText: 'Filter by name, IP, MAC, vendor...',
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
            contentPadding: const EdgeInsets.symmetric(vertical: 10),
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _chip('Online', _hideOffline, (v) => setState(() => _hideOffline = v)),
              const SizedBox(width: 6),
              _chip('5 GHz', _only5G, (v) => setState(() {
                    _only5G = v;
                    if (v) {
                      _only24 = false;
                      _onlyEth = false;
                    }
                  })),
              const SizedBox(width: 6),
              _chip('2.4 GHz', _only24, (v) => setState(() {
                    _only24 = v;
                    if (v) {
                      _only5G = false;
                      _onlyEth = false;
                    }
                  })),
              const SizedBox(width: 6),
              _chip('Ethernet', _onlyEth, (v) => setState(() {
                    _onlyEth = v;
                    if (v) {
                      _only5G = false;
                      _only24 = false;
                    }
                  })),
              const SizedBox(width: 6),
              _chip('Guest', _onlyGuest, (v) => setState(() => _onlyGuest = v)),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _chip(String label, bool selected, ValueChanged<bool> on) =>
      FilterChip(
        label: Text(label),
        selected: selected,
        onSelected: on,
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );

  Widget _deviceTile(ConnectedDevice d) {
    final info = classifyDevice(
      hostType: d.hostType,
      osType: d.osType,
      manufacturer: d.manufacturer,
      mac: d.mac,
      hostName: d.hostName,
      displayName: d.displayName,
    );
    final selected = _selected.contains(d.mac);
    final cs = Theme.of(context).colorScheme;
    final accent = d.ethernet
        ? AppPalette.bandEth
        : d.is5G
            ? AppPalette.band5
            : AppPalette.band24;

    return ListTile(
      selected: selected,
      selectedTileColor: cs.primaryContainer.withValues(alpha: 0.35),
      onLongPress: () => _toggle(d.mac),
      onTap: _selectMode ? () => _toggle(d.mac) : () => _openDeviceSheet(d),
      leading: Stack(clipBehavior: Clip.none, children: [
        LeadingBadge(icon: iconForKind(info.kind), tint: accent, dim: !d.online),
        if (selected)
          Positioned(
            right: -2, top: -2,
            child: Container(
              width: 18, height: 18,
              decoration: BoxDecoration(
                color: cs.primary,
                shape: BoxShape.circle,
                border: Border.all(color: cs.surface, width: 2),
              ),
              child: const Icon(Icons.check, size: 12, color: Colors.white),
            ),
          ),
      ]),
      title: Text(
        d.displayName.isEmpty || d.displayName == '*' ? d.mac : d.displayName,
        style: TextStyle(
          color: d.online ? null : cs.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Text([
        labelForKind(info.kind),
        d.ipv4.isEmpty ? d.mac : d.ipv4,
        if (d.radio.isNotEmpty) d.radio else if (d.ethernet) 'Ethernet',
      ].join(' · ')),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (d.guest)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Chip(
                label: const Text('guest'),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                backgroundColor: cs.secondaryContainer,
              ),
            ),
          // Wireless clients get a small signal dot in the Strong/Good/
          // Weak palette the Mesh canvas uses. Ethernet has no RSSI to
          // grade, so nothing shows there.
          if (!d.ethernet && d.rssi != null && d.online)
            Container(
              width: 10, height: 10,
              decoration: BoxDecoration(
                color: signalColorFor(d.rssi),
                shape: BoxShape.circle,
              ),
            ),
        ],
      ),
    );
  }

  String _nameOf(ConnectedDevice d) =>
      d.displayName.isEmpty || d.displayName == '*' ? d.mac : d.displayName;

  void _copy(String what, String value) {
    Clipboard.setData(ClipboardData(text: value));
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('$what copied')));
  }

  /// Details and actions for one device. Long-press a row instead to
  /// pick several and act on them together.
  void _openDeviceSheet(ConnectedDevice d) {
    final info = classifyDevice(
      hostType: d.hostType,
      osType: d.osType,
      manufacturer: d.manufacturer,
      mac: d.mac,
      hostName: d.hostName,
      displayName: d.displayName,
    );
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accent = d.ethernet
        ? AppPalette.bandEth
        : d.is5G
            ? AppPalette.band5
            : AppPalette.band24;
    final hasIp = d.ipv4.isNotEmpty;
    // What the router already has for this device. Read while the
    // sheet is open; the actions work without it.
    final reserved = widget.service
        .fetchDhcpReservations()
        .then<String?>((l) {
      for (final r in l) {
        if (r.mac.toLowerCase() == d.mac.toLowerCase()) return r.ip;
      }
      return '';
    }).catchError((_) => null);
    final ports = !hasIp
        ? Future<List<PortForwardRule>?>.value(const [])
        : widget.service
            .fetchPortForwards()
            .then<List<PortForwardRule>?>((s) =>
                [for (final r in s.rules) if (r.localIp == d.ipv4) r])
            .catchError((_) => null);
    Widget kv(String k, String v, {VoidCallback? onCopy}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            SizedBox(
                width: 96,
                child: Text(k,
                    style:
                        TextStyle(color: cs.onSurfaceVariant, fontSize: 13))),
            Expanded(child: Text(v.isEmpty ? '-' : v)),
            if (onCopy != null && v.isNotEmpty)
              IconButton(
                tooltip: 'Copy $k',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy, size: 16),
                onPressed: onCopy,
              ),
          ]),
        );
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Row(children: [
                  LeadingBadge(
                      icon: iconForKind(info.kind),
                      tint: accent,
                      dim: !d.online),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_nameOf(d),
                            style: theme.textTheme.titleLarge,
                            overflow: TextOverflow.ellipsis),
                        Text(d.online ? 'Online' : 'Offline',
                            style: theme.textTheme.bodySmall?.copyWith(
                                color: d.online
                                    ? AppPalette.online
                                    : cs.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 4, 4),
                child: Column(children: [
                  kv('Type', labelForKind(info.kind)),
                  kv('Vendor', info.vendor),
                  kv('IP', d.ipv4, onCopy: () => _copy('IP', d.ipv4)),
                  kv('MAC', d.mac.toUpperCase(),
                      onCopy: () => _copy('MAC', d.mac.toUpperCase())),
                  kv(
                      'Connection',
                      d.ethernet
                          ? 'Ethernet'
                          : (d.radio.isNotEmpty ? d.radio : 'WiFi')),
                  if (_unitOf(d) != null) kv('Mesh unit', _unitOf(d)!),
                  if (d.guest) kv('Network', 'Guest'),
                ]),
              ),
              const Divider(height: 12),
              FutureBuilder<String?>(
                future: reserved,
                builder: (_, snap) {
                  final ip = snap.data ?? '';
                  if (ip.isNotEmpty) {
                    return ListTile(
                      leading: const Icon(Icons.push_pin),
                      title: Text('IP is reserved: $ip'),
                      subtitle: const Text('Change or remove it'),
                      onTap: () {
                        Navigator.pop(ctx);
                        Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) =>
                                DhcpScreen(service: widget.service)));
                      },
                    );
                  }
                  return ListTile(
                    leading: const Icon(Icons.push_pin_outlined),
                    title: const Text('Keep this IP (DHCP reservation)'),
                    subtitle: Text(hasIp
                        ? 'Always give this device ${d.ipv4}'
                        : 'The device has no IP yet'),
                    enabled: hasIp,
                    onTap: () {
                      Navigator.pop(ctx);
                      _confirmReserveDhcp([d.mac]);
                    },
                  );
                },
              ),
              FutureBuilder<List<PortForwardRule>?>(
                future: ports,
                builder: (_, snap) {
                  final open = snap.data ?? const <PortForwardRule>[];
                  return ListTile(
                    leading: const Icon(Icons.swap_horiz),
                    title: const Text('Open a port to this device'),
                    subtitle: Text(!hasIp
                        ? 'The device has no IP yet'
                        : open.isEmpty
                            ? 'New port forward to ${d.ipv4}'
                            : 'Already open: ${[
                                for (final r in open)
                                  '${r.service} ${r.externalPort}'
                              ].join(', ')}'),
                    enabled: hasIp,
                    onTap: () {
                      Navigator.pop(ctx);
                      openPortTo(context, widget.service, d.ipv4, mac: d.mac);
                    },
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.block),
                title: const Text('Block internet for a while'),
                onTap: () {
                  Navigator.pop(ctx);
                  _confirmBlock([d.mac]);
                },
              ),
              ListTile(
                leading: const Icon(Icons.checklist),
                title: const Text('Select several devices'),
                subtitle: const Text(
                    'Starts with this one. Long-press a row does the same.'),
                onTap: () {
                  Navigator.pop(ctx);
                  _toggle(d.mac);
                },
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openBatchSheet() {
    final macs = _selected.toList();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: Text('${macs.length} ${macs.length == 1 ? 'device' : 'devices'} selected',
                    style: Theme.of(context).textTheme.titleMedium),
              ),
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('Copy MACs to clipboard'),
                onTap: () {
                  Navigator.pop(ctx);
                  _copyMacs(macs);
                },
              ),
              ListTile(
                leading: const Icon(Icons.bookmark_add),
                title: const Text('Reserve DHCP for selected'),
                subtitle: Text(
                    'Pin each device to its current IP (${macs.length})'),
                onTap: () {
                  Navigator.pop(ctx);
                  _confirmReserveDhcp(macs);
                },
              ),
              ListTile(
                leading: const Icon(Icons.block),
                title: const Text('Block in firewall'),
                subtitle: Text(
                    'Temporarily block internet for ${macs.length} devices'),
                onTap: () {
                  Navigator.pop(ctx);
                  _confirmBlock(macs);
                },
              ),
              ListTile(
                leading: const Icon(Icons.deselect),
                title: const Text('Clear selection'),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(_selected.clear);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _copyMacs(List<String> macs) {
    final text = macs.join('\n');
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${macs.length} MACs copied')),
    );
  }

  List<ConnectedDevice> _resolve(List<String> macs) {
    final src = _devices ?? const <ConnectedDevice>[];
    final idx = {for (final d in src) d.mac.toLowerCase(): d};
    return [for (final m in macs) if (idx[m.toLowerCase()] != null) idx[m.toLowerCase()]!];
  }

  Future<void> _confirmReserveDhcp(List<String> macs) async {
    final targets = _resolve(macs).where((d) => d.ipv4.isNotEmpty).toList();
    final skipped = macs.length - targets.length;

    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:
            Text('None of the selected devices have an IP to pin yet.'),
      ));
      return;
    }

    final cs = Theme.of(context).colorScheme;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        icon: Icon(Icons.push_pin_outlined, color: cs.primary, size: 30),
        title: const Text('Reserve DHCP', textAlign: TextAlign.center),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  'Pin each device below to the IP it currently holds. '
                  'This writes ${targets.length} reservation${targets.length == 1 ? '' : 's'}.'),
              if (skipped > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '$skipped selected device(s) have no IP and will be skipped.',
                    style: TextStyle(color: AppPalette.warn),
                  ),
                ),
              const SizedBox(height: 12),
              for (final d in targets)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Expanded(
                        child: Text(_nameOf(d),
                            style: const TextStyle(fontSize: 13))),
                    Icon(Icons.arrow_right_alt,
                        size: 16, color: cs.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text(d.ipv4,
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        )),
                  ]),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('Reserve')),
        ],
      ),
    );
    if (confirm != true) return;

    var ok = 0, fail = 0;
    for (final d in targets) {
      try {
        await widget.service.setDhcpReservation(mac: d.mac, ipv4: d.ipv4);
        ok++;
      } catch (_) {
        fail++;
      }
    }
    if (!mounted) return;
    setState(_selected.clear);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Reserved $ok ${ok == 1 ? 'device' : 'devices'}'
          '${fail > 0 ? ' · $fail failed' : ''}'),
      duration: const Duration(seconds: 6),
    ));
    await _refresh();
  }

  Future<void> _confirmBlock(List<String> macs) async {
    final targets = _resolve(macs);
    if (targets.isEmpty) return;

    int durationMinutes = 60;
    final cs = Theme.of(context).colorScheme;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dctx) => StatefulBuilder(
        builder: (dctx, setDlg) => AlertDialog(
          icon: Icon(Icons.block, color: cs.error, size: 30),
          title: const Text('Block in firewall', textAlign: TextAlign.center),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Block ${targets.length} device${targets.length == 1 ? '' : 's'} '
                    'from reaching the internet for the chosen window. '
                    'The router lifts the block automatically when the timer runs out.'),
                const SizedBox(height: 12),
                const Text('Duration', style: TextStyle(fontWeight: FontWeight.w600)),
                Wrap(
                  spacing: 6,
                  children: [15, 30, 60, 120, 240, 480].map((m) {
                    return ChoiceChip(
                      label: Text(m < 60 ? '${m}m' : '${m ~/ 60}h'),
                      selected: durationMinutes == m,
                      onSelected: (_) => setDlg(() => durationMinutes = m),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                for (final d in targets)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Expanded(
                          child: Text(_nameOf(d),
                              style: const TextStyle(fontSize: 13))),
                      Text(d.mac,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          )),
                    ]),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dctx, false),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(dctx, true),
              style: FilledButton.styleFrom(
                backgroundColor: cs.error,
                foregroundColor: cs.onError,
              ),
              child: const Text('Block'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;

    final seconds = durationMinutes * 60;
    var ok = 0, fail = 0;
    for (final d in targets) {
      try {
        await widget.service.blockDeviceMac(d.mac, lastingTimeSeconds: seconds);
        ok++;
      } catch (_) {
        fail++;
      }
    }
    if (!mounted) return;
    setState(_selected.clear);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Blocked $ok ${ok == 1 ? 'device' : 'devices'}'
          '${fail > 0 ? ' · $fail failed' : ''} for '
          '${durationMinutes < 60 ? '${durationMinutes}m' : '${durationMinutes ~/ 60}h'}'),
      duration: const Duration(seconds: 6),
    ));
  }
}

// ───── WiFi screen (Main + Guest, with edit) ────────────────────────────────

class WifiScreen extends StatefulWidget {
  const WifiScreen({super.key, required this.service});
  final ZapiService service;
  @override
  State<WifiScreen> createState() => _WifiScreenState();
}

class _WifiScreenState extends State<WifiScreen>
    with RefreshWhenShown<WifiScreen> {
  @override
  int get tabIndex => 3;
  @override
  DateTime? get lastRead => _fromCache ? null : _fetchedAt;
  @override
  bool get refreshing => _loading;
  @override
  void refreshNow() => _refresh();

  bool _loading = false;
  String? _error;
  List<WifiNetwork>? _networks;
  DateTime? _fetchedAt;
  bool _fromCache = false;
  String get _cacheKey => 'wifi:${widget.service.routerJid}';

  @override
  void initState() {
    super.initState();
    _hydrateFromCache();
    _refresh();
    widget.service.reconnected.addListener(_onReconnected);
  }

  void _onReconnected() {
    if (mounted && !_loading) _refresh();
  }

  @override
  void dispose() {
    widget.service.reconnected.removeListener(_onReconnected);
    super.dispose();
  }

  Future<void> _hydrateFromCache() async {
    final entry = await LocalCache.load(_cacheKey);
    if (!mounted || entry == null) return;
    if (_networks != null && !_fromCache) return;
    try {
      final bss = [
        for (final e in (entry.data as List? ?? const []))
          if (e is Map) WifiBss.fromJson(e.cast<String, dynamic>())
      ];
      setState(() {
        _networks = groupWifiBssByNetwork(bss);
        _fetchedAt = entry.at;
        _fromCache = true;
      });
    } catch (_) {}
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bss = await widget.service.fetchWifiBssList();
      if (!mounted) return;
      setState(() {
        _networks = groupWifiBssByNetwork(bss);
        _fetchedAt = DateTime.now();
        _fromCache = false;
      });
      // ignore: discarded_futures
      LocalCache.save(_cacheKey, [for (final b in bss) b.toJson()]);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit(WifiNetwork n) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => EditWifiScreen(service: widget.service, network: n)));
    if (changed == true) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          const Text('WiFi'),
          if (_fromCache && _fetchedAt != null) ...[
            const SizedBox(width: 10),
            Text(
              'cached · ${relativeAge(_fetchedAt!)}',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ]),
        bottom: loadingBar(_loading),
      ),
      body: _error != null && _networks == null
          ? RouterErrorView(error: _error!, onRetry: _refresh)
          : RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
        padding: const EdgeInsets.all(16),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (_error != null)
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: RouterErrorView(
                error: _error!,
                onRetry: _refresh,
                compact: true,
              ),
            ),
          if (_networks != null) ...[
            for (final n in _networks!.where((e) => !e.isBackhaul))
              _wifiCard(context, n),
          ],
        ],
      ),
      ),
    );
  }

  Widget _wifiCard(BuildContext ctx, WifiNetwork n) {
    return Card(
      child: InkWell(
        onTap: () => _edit(n),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(n.enabled ? Icons.wifi : Icons.wifi_off,
                    color: n.enabled
                        ? Theme.of(ctx).colorScheme.primary
                        : AppPalette.offline),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(n.ssid,
                      style: Theme.of(ctx).textTheme.titleLarge,
                      overflow: TextOverflow.ellipsis),
                ),
                if (n.isGuest) const Chip(label: Text('guest')),
                const SizedBox(width: 8),
                const Icon(Icons.edit, size: 18),
              ]),
              const SizedBox(height: 8),
              _kv('Bands', n.bands.join(' + ')),
              _kv('Security', n.security),
              _kv('Status', n.enabled ? 'Enabled' : 'Disabled'),
              if (n.passphrase.isEmpty)
                _kv('Password', '(none)')
              else
                _passwordRow(n),
            ],
          ),
        ),
      ),
    );
  }

  // Networks whose password is shown in clear, by name. Hidden again
  // when the tab is rebuilt from scratch, never saved.
  final _shown = <String>{};

  /// The password, hidden until asked for, with a way to copy it: the
  /// usual reason to open this tab is to give someone the WiFi.
  Widget _passwordRow(WifiNetwork n) {
    final cs = Theme.of(context).colorScheme;
    final shown = _shown.contains(n.ssid);
    return Row(children: [
      SizedBox(
          width: 90,
          child: Text('Password', style: TextStyle(color: cs.onSurfaceVariant))),
      Expanded(
        child: Text(shown ? n.passphrase : '•' * n.passphrase.length,
            overflow: TextOverflow.ellipsis),
      ),
      IconButton(
        tooltip: shown ? 'Hide password' : 'Show password',
        visualDensity: VisualDensity.compact,
        iconSize: 20,
        icon: Icon(shown ? Icons.visibility_off : Icons.visibility),
        onPressed: () => setState(() {
          shown ? _shown.remove(n.ssid) : _shown.add(n.ssid);
        }),
      ),
      IconButton(
        tooltip: 'Show a code to scan',
        visualDensity: VisualDensity.compact,
        iconSize: 20,
        icon: const Icon(Icons.qr_code_2),
        onPressed: () =>
            showWifiQr(context, ssid: n.ssid, password: n.passphrase),
      ),
      IconButton(
        tooltip: 'Copy password',
        visualDensity: VisualDensity.compact,
        iconSize: 20,
        icon: const Icon(Icons.copy),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: n.passphrase));
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Password for ${n.ssid} copied')));
        },
      ),
    ]);
  }

  Widget _kv(String k, String v) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        SizedBox(width: 90, child: Text(k, style: TextStyle(color: cs.onSurfaceVariant))),
        Expanded(child: Text(v.isEmpty ? '-' : v)),
      ]),
    );
  }
}

// ───── WiFi edit screen ─────────────────────────────────────────────────────

class EditWifiScreen extends StatefulWidget {
  const EditWifiScreen({super.key, required this.service, required this.network});
  final ZapiService service;
  final WifiNetwork network;
  @override
  State<EditWifiScreen> createState() => _EditWifiScreenState();
}

class _EditWifiScreenState extends State<EditWifiScreen> {
  late final TextEditingController _ssid =
      TextEditingController(text: widget.network.ssid);
  late final TextEditingController _psk =
      TextEditingController(text: widget.network.passphrase);
  late bool _enabled = widget.network.enabled;
  bool _showPsk = false;
  bool _saving = false;

  // easy123 set-wifi groups per "network" (Main / Guest). The YANG name of
  // the group is the first word from the SSID; good enough mapping for
  // this stock-app flow and matches what the real router does.
  String get _easyNetwork => widget.network.isGuest ? 'Guest' : 'Main';

  @override
  void dispose() {
    _ssid.dispose();
    _psk.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ssid = _ssid.text.trim();
    final psk = _psk.text;
    if (ssid.isEmpty || ssid.length > 32) {
      _snack('SSID must be 1-32 chars');
      return;
    }
    if (psk.length < 8 || psk.length > 63) {
      _snack('Password must be 8-63 chars');
      return;
    }
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.wifi, color: cs.primary, size: 30),
        title: Text('Apply $_easyNetwork WiFi changes?',
            textAlign: TextAlign.center),
        content: Text(
            'Devices on ${widget.network.ssid} will reconnect shortly.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.service.setWifi(
        network: _easyNetwork,
        ssid: ssid == widget.network.ssid ? null : ssid,
        ssid5g: ssid == widget.network.ssid ? null : ssid,
        enabled: _enabled == widget.network.enabled ? null : _enabled,
        passphrase: psk == widget.network.passphrase ? null : psk,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Saved. Devices will reconnect in a few seconds.')));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack(failureMessage("Couldn't save", e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String s) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.network;
    return Scaffold(
      appBar: AppBar(title: Text('Edit ${n.ssid}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                const Icon(Icons.info_outline, size: 18),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(
                        '${n.bands.join(" + ")} · ${n.security}${n.isGuest ? " · guest" : ""}',
                        style: Theme.of(context).textTheme.bodySmall)),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            title: const Text('WiFi enabled'),
            value: _enabled,
            onChanged: (v) => setState(() => _enabled = v),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _ssid,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'SSID',
              helperText:
                  'The same name is broadcast on every band (2.4 GHz + 5 GHz).',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _psk,
            obscureText: !_showPsk,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: 'Password',
              helperText: '8-63 characters',
              suffixIcon: IconButton(
                icon: Icon(_showPsk ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showPsk = !_showPsk),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.save),
            label: const Text('Save'),
          ),
          ),
        ],
      ),
    );
  }
}

// ───── DHCP reservations ────────────────────────────────────────────────────

class DhcpScreen extends StatefulWidget {
  const DhcpScreen({super.key, required this.service});
  final ZapiService service;
  @override
  State<DhcpScreen> createState() => _DhcpScreenState();
}

class _DhcpScreenState extends State<DhcpScreen> {
  bool _loading = false;
  String? _error;
  List<DhcpReservation>? _reservations;
  List<ConnectedDevice>? _devices;

  /// Set while the list on screen is a saved copy; null once the
  /// router's own list is showing. Rows are read-only until then.
  DateTime? _cachedAt;
  String get _cacheKey => 'dhcp:${widget.service.routerJid}';

  @override
  void initState() {
    super.initState();
    _hydrate();
    _refresh();
  }

  Future<void> _hydrate() async {
    final entry = await LocalCache.load(_cacheKey);
    if (!mounted || entry == null || _reservations != null) return;
    final data = entry.data;
    if (data is! List) return;
    setState(() {
      _reservations = [
        for (final e in data)
          if (e is Map) DhcpReservation.fromJson(e.cast<String, dynamic>())
      ];
      _cachedAt = entry.at;
    });
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.service.fetchDhcpReservations();
      final d = await widget.service.fetchNetworkDevices();
      d.sort((a, b) => a.ipv4.compareTo(b.ipv4));
      if (!mounted) return;
      setState(() {
        _reservations = r;
        _devices = d;
        _cachedAt = null;
      });
      // ignore: discarded_futures
      LocalCache.save(_cacheKey, [for (final e in r) e.toJson()]);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickDeviceAndReserve() async {
    final devices = _devices ?? const <ConnectedDevice>[];
    final reservedMacs = {
      for (final r in _reservations ?? const <DhcpReservation>[])
        r.mac.toLowerCase()
    };
    final avail = devices
        .where((d) =>
            !reservedMacs.contains(d.mac.toLowerCase()) && d.ipv4.isNotEmpty)
        .toList()
      // By address, numerically: as text, .100 would sort before .51.
      ..sort((a, b) => _ipKey(a.ipv4).compareTo(_ipKey(b.ipv4)));
    if (avail.isEmpty) {
      if (!mounted) return;
      final msg = devices.isEmpty
          ? 'No devices reported by the router yet. Pull to refresh.'
          : 'All known devices are already reserved.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(msg)));
      return;
    }
    final chosen = await showModalBottomSheet<ConnectedDevice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        return SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.7,
          child: ListView.builder(
            itemCount: avail.length + 1,
            itemBuilder: (c, i) {
              if (i == 0) {
                return const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text('Pick a device to reserve its current IP:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                );
              }
              final d = avail[i - 1];
              return ListTile(
                leading: LeadingBadge(
                  icon: d.ethernet
                      ? Icons.cable
                      : (d.is5G ? Icons.wifi : Icons.wifi_2_bar),
                  tint: d.ethernet
                      ? AppPalette.bandEth
                      : (d.is5G ? AppPalette.band5 : AppPalette.band24),
                ),
                // The router reports '*' for devices with no hostname.
                title: Text(d.displayName.isEmpty || d.displayName == '*'
                    ? 'Unnamed device'
                    : d.displayName),
                subtitle: Text('${d.ipv4} · ${d.mac}'),
                onTap: () => Navigator.pop(ctx, d),
              );
            },
          ),
        );
      },
    );
    if (chosen == null || !mounted) return;
    final ip = await _askIp(
      title: 'Reserve an address',
      who: chosen.displayName,
      initial: chosen.ipv4,
      confirmLabel: 'Reserve',
    );
    if (ip == null || !mounted) return;
    await _write(chosen.mac, ip, done: '${chosen.displayName}: $ip reserved');
  }

  static int _ipKey(String ip) {
    var k = 0;
    for (final part in ip.split('.')) {
      k = k * 256 + (int.tryParse(part) ?? 0);
    }
    return k;
  }

  Future<void> _edit(DhcpReservation r) async {
    final name = _nameFor(r.mac);
    final ip = await _askIp(
      title: 'Change reserved address',
      who: name.isEmpty ? r.mac : name,
      initial: r.ip,
      confirmLabel: 'Save',
    );
    if (ip == null || ip == r.ip || !mounted) return;
    await _write(r.mac, ip, done: 'Reservation changed to $ip');
  }

  Future<void> _write(String mac, String ip, {required String done}) async {
    setState(() => _loading = true);
    try {
      // The service reads the table back and throws if the router did
      // not store the change, so success here means it really landed.
      await widget.service.setDhcpReservation(mac: mac, ipv4: ip);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(done)));
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text("Couldn't save the reservation"),
          content: RouterErrorView(
              error: e.toString(),
              compact: true,
              onRetry: () {
                Navigator.pop(ctx);
                _write(mac, ip, done: done);
              }),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close')),
          ],
        ),
      );
    }
  }

  static final _ipv4 = RegExp(
      r'^((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)$');

  /// Ask for the IPv4 address to reserve. Returns null on cancel.
  Future<String?> _askIp({
    required String title,
    required String who,
    required String initial,
    required String confirmLabel,
  }) {
    final ctrl = TextEditingController(text: initial);
    String? error;
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          icon: Icon(Icons.push_pin_outlined,
              color: Theme.of(ctx).colorScheme.primary, size: 30),
          title: Text(title, textAlign: TextAlign.center),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$who will always get this address from the router.'),
              const SizedBox(height: 16),
              TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: 'IP address',
                  errorText: error,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () {
                  final v = ctrl.text.trim();
                  if (!_ipv4.hasMatch(v)) {
                    setLocal(() => error = 'Enter an address like 192.168.1.20');
                    return;
                  }
                  final taken = (_reservations ?? const <DhcpReservation>[])
                      .any((r) => r.ip == v && v != initial);
                  if (taken) {
                    setLocal(() =>
                        error = 'Already reserved for another device');
                    return;
                  }
                  Navigator.pop(ctx, v);
                },
                child: Text(confirmLabel)),
          ],
        ),
      ),
    );
  }

  Future<void> _remove(DhcpReservation r) async {
    final ok = await showDestructiveConfirm(
      context,
      title: 'Remove reservation ${r.ip}?',
      confirmLabel: 'Remove',
      content: Text(
        '${_nameFor(r.mac).isEmpty ? r.mac.toUpperCase() : _nameFor(r.mac)} '
            'will go back to getting a random IP from the DHCP pool.',
        textAlign: TextAlign.center,
      ),
    );
    if (!ok || !mounted) return;
    setState(() => _loading = true);
    try {
      await widget.service
          .setDhcpReservation(mac: r.mac, ipv4: r.ip, enabled: false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Reservation removed')));
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(failureMessage("Couldn't remove it", e))));
        setState(() => _loading = false);
      }
    }
  }

  String _nameFor(String mac) {
    final devs = _devices;
    if (devs == null) return '';
    for (final d in devs) {
      if (d.mac.toLowerCase() == mac.toLowerCase()) return d.displayName;
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('DHCP reservations'),
        bottom: loadingBar(_loading),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : _pickDeviceAndReserve,
        icon: const Icon(Icons.add),
        label: const Text('Reserve a device'),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final list = _reservations;
    if (_error != null && (list == null || _cachedAt == null)) {
      return RouterErrorView(error: _error!, onRetry: _refresh);
    }
    if (list == null) return const Center(child: CircularProgressIndicator());
    // A saved copy is for reading; changes wait for the router's list.
    final busy = _loading || _cachedAt != null;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 90),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (_cachedAt != null)
            SavedCopyNote(
                at: _cachedAt!, reading: _loading, onRetry: _refresh),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 60),
              child: Center(
                child: Text('No reservations',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color:
                            Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
            ),
          for (final r in list)
            ListTile(
              leading: LeadingBadge(
                icon: Icons.push_pin_outlined,
                tint: AppPalette.accent,
              ),
              // The device's name leads, as on every other list; the
              // row itself opens the editor.
              title: Text(
                  _nameFor(r.mac).isEmpty
                      ? r.mac.toUpperCase()
                      : _nameFor(r.mac),
                  style: const TextStyle(fontWeight: FontWeight.w500),
                  overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  _nameFor(r.mac).isEmpty
                      ? r.ip
                      : '${r.ip} · ${r.mac.toUpperCase()}',
                  overflow: TextOverflow.ellipsis),
              onTap: busy ? null : () => _edit(r),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: busy ? null : () => _remove(r),
                tooltip: 'Remove reservation',
              ),
            ),
        ],
      ),
    );
  }
}

// ───── Port forwarding ──────────────────────────────────────────────────────

/// The Site row for DHCP reservations: how many there are, or what the
/// screen is for while the count is not known yet.
String reservedSummary(int? count) => switch (count) {
      null => 'Keep a device on the same address',
      0 => 'No device has a fixed address',
      1 => '1 device keeps its address',
      final n => '$n devices keep their address',
    };

/// The Site row for port forwarding, likewise.
String portSummary(int? count) => switch (count) {
      null => 'Let the internet reach a device',
      0 => 'No ports open',
      1 => '1 port open',
      final n => '$n ports open',
    };

/// How long to wait for the router's answer to a rule edit.
Duration portForwardReplyWait = const Duration(seconds: 12);

/// Gap between quiet re-reads of the rule list after a change.
Duration portForwardSettleDelay = const Duration(seconds: 6);

/// "Open a port to this device": straight to the form with the address
/// filled in, then on to the rule list, which adds the rule as soon as
/// it has the router's list. Backing out of the form goes back to
/// where the user was.
///
/// With the device's [mac], the form also offers to reserve the address
/// when the router has no reservation for it: a forwarded port points
/// at an address, and without a reservation the device can be handed a
/// different one.
Future<void> openPortTo(BuildContext context, ZapiService service, String ip,
    {String? mac}) async {
  final nav = Navigator.of(context);
  final unreserved = mac == null || mac.isEmpty
      ? null
      : service
          .fetchDhcpReservations()
          .then((l) => !l.any((r) => r.mac.toLowerCase() == mac.toLowerCase()))
          .catchError((_) => false);
  final rule = await nav.push<_NewPortForward>(MaterialPageRoute(
      builder: (_) => EditPortForwardScreen(
          presetIp: ip, reserveMac: mac, unreserved: unreserved)));
  if (rule == null) return;
  await nav.push(MaterialPageRoute(
      builder: (_) => PortForwardScreen._adding(service, rule)));
}

class PortForwardScreen extends StatefulWidget {
  const PortForwardScreen({super.key, required this.service})
      : _addOnOpen = null;
  const PortForwardScreen._adding(this.service, _NewPortForward rule)
      : _addOnOpen = rule;

  /// A rule to add as soon as the router's list is in.
  final _NewPortForward? _addOnOpen;
  final ZapiService service;
  @override
  State<PortForwardScreen> createState() => _PortForwardScreenState();
}

class _PortForwardScreenState extends State<PortForwardScreen> {
  bool _loading = false;
  String? _error;
  PortForwardStatus? _status;

  /// Set while the list on screen is a saved copy; null once the
  /// router's own list is showing. Rows are read-only until then,
  /// because a rule is changed by its position in the router's list.
  DateTime? _cachedAt;
  String get _cacheKey => 'portfw:${widget.service.routerJid}';

  @override
  void initState() {
    super.initState();
    _hydrate();
    _refresh();
    _loadNames();
  }

  /// Device names by address, so a rule can say which device it opens
  /// a port to. Taken from the Devices tab's saved list, which costs
  /// the router nothing; without one the rows show the address.
  Map<String, String> _names = const {};

  Future<void> _loadNames() async {
    final entry =
        await LocalCache.load('devices:${widget.service.routerJid}');
    final data = entry?.data;
    if (!mounted || data is! List) return;
    final names = <String, String>{};
    for (final j in data) {
      if (j is! Map) continue;
      final d = ConnectedDevice.fromJson(j.cast<String, dynamic>());
      if (d.ipv4.isNotEmpty) names[d.ipv4] = d.displayName;
    }
    setState(() => _names = names);
  }

  /// Waiting for the router's list before this rule can be added. A
  /// failed read keeps it, so Retry carries on with the add.
  late _NewPortForward? _pendingAdd = widget._addOnOpen;

  Future<void> _hydrate() async {
    final entry = await LocalCache.load(_cacheKey);
    if (!mounted || entry == null || _status != null) return;
    final data = entry.data;
    if (data is! Map) return;
    setState(() {
      _status = PortForwardStatus.fromJson(data.cast<String, dynamic>());
      _cachedAt = entry.at;
    });
  }

  void _remember(PortForwardStatus s) {
    // ignore: discarded_futures
    LocalCache.save(_cacheKey, s.toJson());
  }

  Future<void> _refresh() async {
    _settleRun++; // a manual refresh shows the router's own list
    setState(() {
      _loading = true;
      _error = null;
      _settling = false;
      _lockRows = false;
    });
    try {
      final s = await widget.service.fetchPortForwards();
      if (!mounted) return;
      setState(() {
        _status = s;
        _cachedAt = null;
      });
      _remember(s);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    final pending = _pendingAdd;
    if (mounted && pending != null && _status != null && _cachedAt == null) {
      setState(() => _pendingAdd = null);
      // ignore: unawaited_futures
      _addRule(pending);
    }
  }

  // The router applies an add or delete at once, but its rule list can
  // lag by up to a minute (measured on a WSQ50). Say so, and keep
  // re-reading quietly until the list has the expected number of rules.
  int _settleRun = 0;

  /// True while the list on screen is the app's prediction, not yet the
  /// router's own list.
  bool _settling = false;

  /// Set after a delete: indexes shift once the router catches up, so
  /// every row stays locked until then. After an add or an edit only
  /// the row without a real index (the new one) is locked.
  bool _lockRows = false;

  /// Rules with a change on its way to the router: they show a
  /// spinner from the moment the user confirms.
  final _busyRows = <int>{};

  bool _locked(PortForwardRule r) =>
      _loading ||
      _busyRows.contains(r.index) ||
      _cachedAt != null ||
      r.index < 0 ||
      (_settling && _lockRows);

  void _afterChange(
    String done,
    bool Function(PortForwardStatus) applied, {
    required PortForwardStatus predicted,
    bool lockRows = false,
    String? unconfirmed,
  }) {
    if (!mounted) return;
    final s = _status;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(done)));
    if (s != null && applied(s)) return;
    // Show the result now and swap in the router's list when it agrees.
    setState(() {
      _status = predicted;
      _lockRows = lockRows;
    });
    _settle(applied, unconfirmed: unconfirmed);
  }

  /// Saving a rule makes the router reload its NAT table, which can cut
  /// the app's own connection before the answer arrives. The change has
  /// usually landed, so that is "unknown", not "failed": the list is
  /// re-read until it shows the change or the wait runs out.
  static bool _replyLost(Object e) {
    return answerWasLost(e) || e is TimeoutException;
  }

  /// Sends one rule change. Returns false when the router answered,
  /// true when the answer was lost (the change probably landed), and
  /// null when it failed outright, after telling the user.
  Future<bool?> _send(Future<void> Function() write, String failed) async {
    setState(() => _loading = true);
    bool? lost = false;
    try {
      // The router applies a rule change within a second or two; an
      // answer that has not come by then was cut off by the NAT reload.
      await write().timeout(portForwardReplyWait);
    } catch (e) {
      if (e is TimeoutException) await NativeXmppTransport.abortInFlight();
      if (_replyLost(e)) {
        debugPrint('[portfw] reply lost, verifying: $e');
        lost = true;
      } else {
        lost = null;
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(failureMessage(failed, e))));
        }
      }
    }
    if (mounted) setState(() => _loading = false);
    return mounted ? lost : null;
  }

  Future<void> _settle(bool Function(PortForwardStatus) applied,
      {String? unconfirmed}) async {
    final run = ++_settleRun;
    setState(() => _settling = true);
    PortForwardStatus? last;
    try {
      for (var i = 0; i < 25; i++) {
        await Future<void>.delayed(portForwardSettleDelay);
        if (!mounted || run != _settleRun) return;
        try {
          final s = await widget.service.fetchPortForwards();
          if (!mounted || run != _settleRun) return;
          last = s;
          if (applied(s)) {
            unconfirmed = null;
            break;
          }
        } catch (_) {
          // A failed quiet re-read is not worth an error; the next one
          // or a manual refresh will do.
        }
      }
    } finally {
      if (mounted && run == _settleRun) {
        setState(() {
          _settling = false;
          _lockRows = false;
          // Whatever the router last said wins, even if it never agreed.
          if (last != null) _status = last;
        });
        if (last != null) _remember(last);
        if (unconfirmed != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(unconfirmed)));
        }
      }
    }
  }

  Future<void> _edit(PortForwardRule r) async {
    final rule = await Navigator.of(context).push<_NewPortForward>(
        MaterialPageRoute(builder: (_) => EditPortForwardScreen(initial: r)));
    if (rule == null || !mounted) return;
    final now = _status;
    if (now == null) return;
    final saved = PortForwardRule(
      index: r.index,
      service: rule.service,
      protocol: rule.protocol,
      externalPort: rule.externalPort,
      internalPort: rule.internalPort,
      localIp: rule.localIp,
      enabled: r.enabled,
    );
    final predicted = PortForwardStatus(enabled: now.enabled, rules: [
      for (final x in now.rules) x.index == r.index ? saved : x
    ]);
    bool applied(PortForwardStatus s) => s.rules.any((x) =>
        x.index == r.index &&
        x.service == rule.service &&
        x.protocol.toLowerCase() == rule.protocol &&
        x.externalPort == rule.externalPort &&
        x.internalPort == rule.internalPort &&
        x.localIp == rule.localIp);

    setState(() {
      _status = predicted;
      _busyRows.add(r.index);
    });
    final lost = await _send(
        () => widget.service.updatePortForward(
              serviceIndex: r.index,
              service: rule.service,
              protocol: rule.protocol,
              externalPort: rule.externalPort,
              internalPort: rule.internalPort,
              localIp: rule.localIp,
            ),
        "Couldn't save the rule");
    if (!mounted) return;
    setState(() {
      _busyRows.remove(r.index);
      if (lost == null) _status = now;
    });
    if (lost == null) return;
    // _afterChange compares against what the router last said.
    setState(() => _status = now);
    _afterChange(
      lost
          ? 'Sent "${rule.service}", waiting for the router to confirm'
          : 'Saved "${rule.service}"',
      // After a lost reply only the router's list counts as proof.
      lost ? (s) => !identical(s, now) && applied(s) : applied,
      predicted: predicted,
      unconfirmed: 'The router did not confirm the change to '
          '"${rule.service}". The list shows what it has now.',
    );
  }

  Future<void> _add() async {
    final rule = await Navigator.of(context).push<_NewPortForward>(
        MaterialPageRoute(builder: (_) => const EditPortForwardScreen()));
    if (rule == null || !mounted) return;
    await _addRule(rule);
  }

  Future<void> _addRule(_NewPortForward rule) async {
    final now = _status;
    if (now == null) return;
    final before = now.rules.length;
    // The new rule is on screen at once, marked as in progress, and is
    // taken back if the router refuses it.
    setState(() {
      _status = PortForwardStatus(enabled: now.enabled, rules: [
        ...now.rules,
        PortForwardRule(
          index: -1,
          service: rule.service,
          protocol: rule.protocol,
          externalPort: rule.externalPort,
          internalPort: rule.internalPort,
          localIp: rule.localIp,
          enabled: true,
        ),
      ]);
      _lockRows = false;
    });
    // The reservation goes first: adding the rule makes the router
    // reload its NAT table, which cuts the connection for a moment.
    final mac = rule.reserveMac;
    if (mac != null) {
      setState(() => _loading = true);
      String note;
      try {
        await widget.service.setDhcpReservation(mac: mac, ipv4: rule.localIp);
        note = '${rule.localIp} is now reserved for the device';
      } catch (e) {
        note = failureMessage("Couldn't reserve ${rule.localIp}", e);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(note)));
    }
    final lost = await _send(
        () => widget.service.addPortForward(
              service: rule.service,
              protocol: rule.protocol,
              externalPort: rule.externalPort,
              internalPort: rule.internalPort,
              localIp: rule.localIp,
            ),
        "Couldn't add that");
    if (!mounted) return;
    if (lost == null) {
      setState(() => _status = now);
      return;
    }
    if (!lost) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Added "${rule.service}"')));
    }
    // The router's own list catches up within a minute or two; the row
    // keeps its spinner until it does.
    // ignore: unawaited_futures
    _settle((s) => s.rules.length == before + 1,
        unconfirmed: 'The router did not confirm "${rule.service}". '
            'The list shows what it has now.');
  }

  Future<void> _remove(PortForwardRule r) async {
    final cs = Theme.of(context).colorScheme;
    final ok = await showDestructiveConfirm(
      context,
      title: 'Delete "${r.service}"?',
      confirmLabel: 'Delete',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ProtocolPill(r.protocol),
              const SizedBox(width: 10),
              Text('${r.externalPort}',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              Icon(Icons.arrow_right_alt, size: 20, color: cs.onSurfaceVariant),
              const SizedBox(width: 6),
              Text('${r.localIp}:${r.internalPort}',
                  style: const TextStyle(fontSize: 15)),
            ],
          ),
          const SizedBox(height: 12),
          Text('This removes the rule on the router.',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              textAlign: TextAlign.center),
        ],
      ),
    );
    if (!ok || !mounted) return;
    final now = _status;
    if (now == null) return;
    final before = now.rules.length;
    setState(() => _busyRows.add(r.index));
    final lost = await _send(
        () => widget.service.removePortForward(r.index), "Couldn't delete it");
    if (!mounted) return;
    setState(() => _busyRows.remove(r.index));
    if (lost == null) return;
    _afterChange(
      lost
          ? 'Removing "${r.service}", waiting for the router to confirm'
          : 'Removed "${r.service}"',
      (s) => s.rules.length == before - 1,
      predicted: PortForwardStatus(enabled: now.enabled, rules: [
        for (final x in now.rules)
          if (x.index != r.index) x
      ]),
      lockRows: true,
      unconfirmed: 'The router did not confirm removing "${r.service}". '
          'The list shows what it has now.',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Port forwarding'),
        bottom: loadingBar(_loading),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading || _cachedAt != null ? null : _add,
        icon: const Icon(Icons.add),
        label: const Text('Add rule'),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final s = _status;
    if (_error != null && (s == null || _cachedAt == null)) {
      return RouterErrorView(error: _error!, onRetry: _refresh);
    }
    final pending = _pendingAdd;
    if (s == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          if (pending != null) ...[
            const SizedBox(height: 16),
            Text('Adding "${pending.service}"...'),
          ],
        ]),
      );
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 90),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (_cachedAt != null && (pending == null || !_loading))
            SavedCopyNote(
                at: _cachedAt!, reading: _loading, onRetry: _refresh),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(children: [
              Icon(
                s.enabled ? Icons.check_circle : Icons.cancel_outlined,
                color: s.enabled ? AppPalette.online : AppPalette.offline,
              ),
              const SizedBox(width: 8),
              Text(s.enabled
                  ? 'Port forwarding enabled'
                  : 'Port forwarding disabled'),
            ]),
          ),
          if (s.rules.isEmpty && pending == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 60),
              child: Center(
                child: Text('No ports open',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color:
                            Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
            ),
          for (final r in s.rules) _ruleTile(r),
          // A rule waiting for the router's list is already shown, in
          // progress, so the screen does not change shape when it goes.
          if (pending != null)
            _ruleTile(PortForwardRule(
              index: -1,
              service: pending.service,
              protocol: pending.protocol,
              externalPort: pending.externalPort,
              internalPort: pending.internalPort,
              localIp: pending.localIp,
              enabled: true,
            )),
        ],
      ),
    );
  }

  Widget _ruleTile(PortForwardRule r) {
    final cs = Theme.of(context).colorScheme;
    final icon = iconForPortForward(name: r.service, externalPort: r.externalPort);
    final device = _names[r.localIp] ?? '';
    final tint = r.enabled
        ? tintForPortForward(name: r.service, externalPort: r.externalPort)
        : cs.onSurfaceVariant;
    return ListTile(
      leading: LeadingBadge(icon: icon, tint: tint, dim: !r.enabled),
      title: Text(
        r.service.isEmpty ? '(unnamed)' : r.service,
        style: TextStyle(
          color: r.enabled ? null : cs.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
         Row(
          children: [
            ProtocolPill(r.protocol, dense: true),
            const SizedBox(width: 8),
            Flexible(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${r.externalPort}',
                      style: TextStyle(
                        color: cs.onSurface,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      )),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(Icons.arrow_right_alt,
                        size: 16, color: cs.onSurfaceVariant),
                  ),
                  Flexible(
                    child: Text(
                      // With the device named below, the address
                      // moves there and only the port stays here.
                      device.isEmpty
                          ? '${r.localIp}:${r.internalPort}'
                          : '${r.internalPort}',
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
         ),
         if (device.isNotEmpty)
           Padding(
             padding: const EdgeInsets.only(top: 3),
             child: Text('$device · ${r.localIp}',
                 style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                 overflow: TextOverflow.ellipsis),
           ),
        ]),
      ),
      onTap: _locked(r) ? null : () => _edit(r),
      // A rule the router has not listed yet shows that it is on its way.
      trailing: r.index < 0 || _busyRows.contains(r.index)
          ? const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.4)),
            )
          : IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: _locked(r) ? null : () => _remove(r),
              tooltip: 'Delete rule',
            ),
    );
  }
}

class _NewPortForward {
  _NewPortForward({
    required this.service,
    required this.protocol,
    required this.externalPort,
    required this.internalPort,
    required this.localIp,
    this.reserveMac,
  });
  final String service;
  final String protocol;
  final int externalPort;
  final int internalPort;
  final String localIp;

  /// Set when [localIp] should also be reserved for this device.
  final String? reserveMac;
}

class EditPortForwardScreen extends StatefulWidget {
  const EditPortForwardScreen(
      {super.key,
      this.initial,
      this.presetIp,
      this.reserveMac,
      this.unreserved});

  /// The device the rule is for, when opened from that device.
  final String? reserveMac;

  /// Completes true when the router has no reservation for
  /// [reserveMac], which is when the form offers to make one.
  final Future<bool>? unreserved;

  /// Target address to start a new rule with.
  final String? presetIp;

  /// The rule being changed, or null when adding a new one.
  final PortForwardRule? initial;
  @override
  State<EditPortForwardScreen> createState() => _EditPortForwardScreenState();
}

class _EditPortForwardScreenState extends State<EditPortForwardScreen> {
  final _service = TextEditingController();
  final _externalPort = TextEditingController();
  final _internalPort = TextEditingController();
  final _localIp = TextEditingController();
  String _protocol = 'tcp';

  bool get _editing => widget.initial != null;

  /// Whether to offer the reservation, and the user's answer.
  bool _offerReserve = false;
  bool _reserve = true;

  @override
  void initState() {
    super.initState();
    final r = widget.initial;
    if (r == null) {
      _localIp.text = widget.presetIp ?? '';
      widget.unreserved?.then((v) {
        if (mounted && v) setState(() => _offerReserve = true);
      });
      return;
    }
    _service.text = r.service;
    _externalPort.text = '${r.externalPort}';
    _internalPort.text = '${r.internalPort}';
    _localIp.text = r.localIp;
    final p = r.protocol.toLowerCase();
    _protocol = const ['tcp', 'udp', 'tcpandudp'].contains(p) ? p : 'tcp';
  }

  @override
  void dispose() {
    _service.dispose();
    _serviceFocus.dispose();
    _externalPort.dispose();
    _internalPort.dispose();
    _localIp.dispose();
    super.dispose();
  }

  void _save() {
    final name = _service.text.trim();
    if (name.isEmpty || name.length > 32) {
      return _snack('Service name must be 1-32 chars');
    }
    final ext = int.tryParse(_externalPort.text.trim()) ?? 0;
    final int_ = int.tryParse(_internalPort.text.trim()) ?? 0;
    if (ext <= 0 || ext > 65535 || int_ <= 0 || int_ > 65535) {
      return _snack('Ports must be 1-65535');
    }
    final ip = _localIp.text.trim();
    if (!RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(ip)) {
      return _snack('Local IP must be like 192.168.212.X');
    }
    Navigator.pop(context,
        _NewPortForward(
          service: name, protocol: _protocol,
          externalPort: ext, internalPort: int_, localIp: ip,
          // Only for the address the form was opened with.
          reserveMac: _offerReserve && _reserve && ip == widget.presetIp
              ? widget.reserveMac
              : null,
        ));
  }

  void _snack(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  final _serviceFocus = FocusNode();

  /// Fills the form from a known service.
  void _useTemplate(PortTemplate t) {
    setState(() {
      _service.text = t.name;
      _protocol = t.protocol;
      _externalPort.text = '${t.port}';
      _internalPort.text = '${t.port}';
    });
    _serviceFocus.unfocus();
  }

  Widget _serviceField() {
    return RawAutocomplete<PortTemplate>(
      textEditingController: _service,
      focusNode: _serviceFocus,
      displayStringForOption: (t) => t.name,
      optionsBuilder: (v) => matchPortTemplates(v.text),
      onSelected: _useTemplate,
      fieldViewBuilder: (context, ctrl, focus, onSubmit) => TextField(
        controller: ctrl,
        focusNode: focus,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(
          border: OutlineInputBorder(),
          labelText: 'Service',
          hintText: 'Pick one or type a name',
        ),
      ),
      optionsViewBuilder: (context, onSelected, options) {
        final cs = Theme.of(context).colorScheme;
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 6,
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: 264,
                maxWidth: MediaQuery.of(context).size.width - 32,
              ),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, i) {
                  final t = options.elementAt(i);
                  return ListTile(
                    dense: true,
                    leading: Icon(
                        iconForPortForward(
                            name: t.name, externalPort: t.port),
                        size: 20,
                        color: cs.onSurfaceVariant),
                    title: Text(t.name),
                    trailing: Text('${t.protocolLabel} ${t.port}',
                        style: TextStyle(
                            color: cs.onSurfaceVariant, fontSize: 13)),
                    onTap: () => onSelected(t),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(_editing ? 'Edit port forward' : 'Add port forward')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Name and protocol share a row: a known service sets both.
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _serviceField()),
            const SizedBox(width: 12),
            SizedBox(
              width: 132,
              child: DropdownButtonFormField<String>(
                // Rebuilt when a template changes the protocol.
                key: ValueKey(_protocol),
                initialValue: _protocol,
                isExpanded: true,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'Protocol',
                ),
                items: const [
                  DropdownMenuItem(value: 'tcp', child: Text('TCP')),
                  DropdownMenuItem(value: 'udp', child: Text('UDP')),
                  DropdownMenuItem(
                      value: 'tcpandudp', child: Text('TCP + UDP')),
                ],
                onChanged: (v) => setState(() => _protocol = v ?? 'tcp'),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _externalPort,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'WAN port',
                ),
              ),
            ),
            const SizedBox(width: 12),
            const Icon(Icons.arrow_forward),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _internalPort,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'LAN port',
                ),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: _localIp,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Local IP',
              hintText: '192.168.212.100',
            ),
          ),
          if (_offerReserve)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _reserve,
              onChanged: (v) => setState(() => _reserve = v ?? false),
              title: const Text('Keep this address for the device'),
              subtitle: const Text(
                  'Otherwise the router may give it another address '
                  'later and the rule stops working.'),
            ),
          const SizedBox(height: 20),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _save,
              icon: Icon(_editing ? Icons.check : Icons.add),
              label: Text(_editing ? 'Save' : 'Add rule'),
            ),
          ),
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
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_error != null) {
      return RouterErrorView(error: _error!, onRetry: _run);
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
              : RefreshIndicator(
                  onRefresh: () async {
                    if (!_running) await _run();
                  },
                  child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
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
                )),
        ),
      ],
    );
  }
}

/// Line above a list that is a saved copy, not yet the router's own.
/// Rows under it are read-only until the router answers.
class SavedCopyNote extends StatelessWidget {
  const SavedCopyNote(
      {super.key, required this.at, required this.reading, this.onRetry});
  final DateTime at;
  final bool reading;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHighest,
      child: InkWell(
        onTap: reading ? null : onRetry,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(children: [
            Icon(Icons.history, size: 18, color: cs.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                reading
                    ? 'Saved copy from ${relativeAge(at)}. Reading the router...'
                    : 'Saved copy from ${relativeAge(at)}. '
                        "Can't reach the router, tap to retry.",
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ),
            if (reading)
              const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2)),
          ]),
        ),
      ),
    );
  }
}
