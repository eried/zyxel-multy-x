import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

/// One past router the user has reached from this install. Rank is by
/// `lastUsed` DESC so the most recently used sits at the top of the
/// drawer and switcher.
class RouterHistoryEntry {
  RouterHistoryEntry({
    required this.jid,
    this.label,
    this.name,
    DateTime? lastUsed,
  }) : lastUsed = lastUsed ?? DateTime.now();

  final String jid;
  String? label; // user-set nickname; wins over everything else
  String? name; // name the cloud reports for the router, e.g. WSQ50-A3F8
  DateTime lastUsed;

  String get displayName {
    if (label != null && label!.isNotEmpty) return label!;
    if (name != null && name!.isNotEmpty) return name!;
    return shortRouterName(jid);
  }

  Map<String, dynamic> toJson() => {
        'jid': jid,
        if (label != null) 'label': label,
        if (name != null) 'name': name,
        'lastUsed': lastUsed.toIso8601String(),
      };

  factory RouterHistoryEntry.fromJson(Map<String, dynamic> j) =>
      RouterHistoryEntry(
        jid: (j['jid'] ?? '').toString(),
        label: j['label']?.toString(),
        name: j['name']?.toString(),
        lastUsed: DateTime.tryParse((j['lastUsed'] ?? '').toString()) ??
            DateTime.now(),
      );
}

/// A router JID without its `/resource` suffix, lowercased, so the same
/// router compares equal however the JID was entered.
String bareJid(String jid) {
  final slash = jid.indexOf('/');
  return (slash < 0 ? jid : jid.substring(0, slash)).trim().toLowerCase();
}

/// Readable fallback for a router we have no name for. Zyxel router JIDs
/// look like `d<12-hex MAC>-S<serial>@xmpp.zyxel.com`; show `Multy-A3F8`
/// (last four of the MAC) instead of that whole code.
String shortRouterName(String jid) {
  final at = jid.indexOf('@');
  final local = at <= 0 ? jid : jid.substring(0, at);
  final m = RegExp(r'^[a-zA-Z]?([0-9a-fA-F]{12})-').firstMatch(local);
  if (m == null) return local;
  return 'Multy-${m.group(1)!.substring(8).toUpperCase()}';
}

/// On-disk store for router history. Kept intentionally tiny: a single
/// JSON array in the app documents directory, loaded on demand. Shared
/// via a static ValueNotifier so a rename in the settings screen
/// triggers a rebuild of the drawer without plumbing.
class RouterHistoryStore {
  RouterHistoryStore._();

  static final entries =
      ValueNotifier<List<RouterHistoryEntry>>(<RouterHistoryEntry>[]);

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/multy_router_history.json');
  }

  /// Populate `entries` from disk. Safe to call multiple times.
  static Future<void> load() async {
    final f = await _file();
    if (!await f.exists()) {
      entries.value = <RouterHistoryEntry>[];
      return;
    }
    try {
      final j = jsonDecode(await f.readAsString());
      if (j is List) {
        entries.value = [
          for (final e in j)
            if (e is Map) RouterHistoryEntry.fromJson(e.cast<String, dynamic>())
        ]..sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
      }
    } catch (_) {
      entries.value = <RouterHistoryEntry>[];
    }
  }

  static Future<void> _write() async {
    final f = await _file();
    await f.writeAsString(
        jsonEncode([for (final e in entries.value) e.toJson()]));
  }

  /// Insert-or-bump: a JID the user just switched to moves to the top
  /// with a fresh timestamp, keeping any previously set label.
  static Future<void> touch(String jid, {String? name}) async {
    final list = [...entries.value];
    final i = list.indexWhere((e) => e.jid == jid);
    if (i >= 0) {
      list[i].lastUsed = DateTime.now();
      if (name != null && name.isNotEmpty) list[i].name = name;
    } else {
      list.insert(0, RouterHistoryEntry(jid: jid, name: name));
    }
    list.sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
    entries.value = list;
    await _write();
  }

  static Future<void> rename(String jid, String? label) async {
    final list = [
      for (final e in entries.value) e,
    ];
    for (final e in list) {
      if (e.jid == jid) {
        e.label = (label?.isEmpty ?? true) ? null : label;
      }
    }
    entries.value = list;
    await _write();
  }

  /// Fill in cloud-reported names (keyed by bare JID) for routers already
  /// in the history. User-set labels are left alone.
  static Future<void> applyNames(Map<String, String> namesByBareJid) async {
    var changed = false;
    final list = [...entries.value];
    for (final e in list) {
      final n = namesByBareJid[bareJid(e.jid)];
      if (n != null && n.isNotEmpty && e.name != n) {
        e.name = n;
        changed = true;
      }
    }
    if (!changed) return;
    entries.value = list;
    await _write();
  }

  static Future<void> remove(String jid) async {
    entries.value = [
      for (final e in entries.value)
        if (e.jid != jid) e,
    ];
    await _write();
  }
}

/// Drawer shown from HomeShell. Lists every past router with the
/// current one highlighted; tapping another one fires `onSwitch`.
/// A footer entry opens the full history settings screen.
class RouterHistoryDrawer extends StatelessWidget {
  const RouterHistoryDrawer({
    super.key,
    required this.currentJid,
    required this.onSwitch,
    required this.onManage,
    required this.onAddRouter,
  });

  final String currentJid;
  final ValueChanged<String> onSwitch;
  final VoidCallback onManage;
  final VoidCallback onAddRouter;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      child: SafeArea(
        child: ValueListenableBuilder<List<RouterHistoryEntry>>(
          valueListenable: RouterHistoryStore.entries,
          builder: (ctx, entries, _) {
            final cs = Theme.of(ctx).colorScheme;
            return Column(
              children: [
                Padding(
                  padding:
                      const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Row(
                    children: [
                      Icon(Icons.router_outlined,
                          size: 22, color: cs.primary),
                      const SizedBox(width: 10),
                      const Text('Routers',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    children: [
                      for (final e in entries)
                        _entryTile(context, e, cs),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.add),
                        title: const Text('Add another router'),
                        onTap: () {
                          Navigator.of(context).pop();
                          onAddRouter();
                        },
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.settings_outlined),
                  title: const Text('Manage router history'),
                  onTap: () {
                    Navigator.of(context).pop();
                    onManage();
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _entryTile(
      BuildContext context, RouterHistoryEntry e, ColorScheme cs) {
    final isCurrent = e.jid == currentJid;
    return ListTile(
      selected: isCurrent,
      selectedTileColor: cs.primaryContainer.withValues(alpha: 0.4),
      leading: Icon(isCurrent ? Icons.wifi_tethering : Icons.router,
          color: isCurrent ? cs.primary : null),
      title: Text(e.displayName,
          style: TextStyle(
              fontWeight:
                  isCurrent ? FontWeight.w700 : FontWeight.w500)),
      subtitle: Text(
        isCurrent ? 'Connected now' : _ago(e.lastUsed),
        style: const TextStyle(fontSize: 12),
      ),
      onTap: isCurrent
          ? null
          : () {
              Navigator.of(context).pop();
              onSwitch(e.jid);
            },
    );
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 2) return 'Last used just now';
    if (d.inHours < 1) return 'Last used ${d.inMinutes}m ago';
    if (d.inDays < 1) return 'Last used ${d.inHours}h ago';
    if (d.inDays < 30) return 'Last used ${d.inDays}d ago';
    return 'Last used ${(d.inDays / 30).floor()}mo ago';
  }
}

/// Settings screen for pruning the history or renaming an entry.
/// Opened from the drawer footer.
class RouterHistoryScreen extends StatelessWidget {
  const RouterHistoryScreen({super.key, required this.currentJid});
  final String currentJid;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Router history')),
      body: ValueListenableBuilder<List<RouterHistoryEntry>>(
        valueListenable: RouterHistoryStore.entries,
        builder: (ctx, entries, _) {
          if (entries.isEmpty) {
            return const Center(child: Text('No routers yet.'));
          }
          return ListView(
            children: [
              for (final e in entries)
                ListTile(
                  leading: Icon(e.jid == currentJid
                      ? Icons.wifi_tethering
                      : Icons.router_outlined),
                  title: Text(e.displayName),
                  subtitle: Text(e.jid,
                      style: const TextStyle(fontSize: 11)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        tooltip: 'Rename',
                        onPressed: () => _rename(context, e),
                      ),
                      if (e.jid != currentJid)
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: 'Remove from history',
                          onPressed: () => _delete(context, e),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _rename(
      BuildContext context, RouterHistoryEntry e) async {
    final ctrl = TextEditingController(text: e.label ?? '');
    final name = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename router'),
        content: TextField(
          controller: ctrl,
          decoration: InputDecoration(
            labelText: 'Label',
            hintText: e.displayName,
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('Reset'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null) return;
    await RouterHistoryStore.rename(e.jid, name);
  }

  Future<void> _delete(
      BuildContext context, RouterHistoryEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${e.displayName}?'),
        content: const Text(
            'Only clears it from this app. The router stays paired to your Zyxel cloud account.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await RouterHistoryStore.remove(e.jid);
  }
}
