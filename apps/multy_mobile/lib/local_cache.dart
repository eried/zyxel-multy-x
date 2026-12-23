import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

// Disk cache for things that are expensive to fetch over XMPP: the mesh
// topology and the device list each take 2-10 s on a cold open because
// their RPCs are chatty and the broker is slow. Caching the last-known
// snapshot per router lets those screens paint instantly on relaunch;
// the real fetch still runs in the background and replaces the view
// once it lands.
//
// The user can turn this off — some setups want the view to always
// reflect the router's live state and not a snapshot from an hour ago.
// Toggle lives on the "All settings" screen; the preference persists
// in the same cache dir as a tiny JSON file.
//
// Cache keys look like `mesh:<routerJid>` and `devices:<routerJid>`.
// Keys are slugified to a safe filename before hitting disk.
class LocalCache {
  LocalCache._();

  static const _enabledFile = 'cache_enabled.json';
  static Directory? _cached;
  // Cache the toggle in memory so a single refresh (load + save) doesn't
  // open the preference file twice. The file read still happens on the
  // first call per session.
  static bool? _enabledCached;
  // Set by sign-out. A read that was still on its way to the router when
  // the user signed out would otherwise write its copy back a moment
  // after the copies were deleted.
  static bool _signedOut = false;

  static Future<Directory> _dir() async {
    if (_cached != null) return _cached!;
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}/cache');
    if (!d.existsSync()) d.createSync(recursive: true);
    _cached = d;
    return d;
  }

  /// Default ON — most people want a fast cold start.
  static Future<bool> isEnabled() async {
    if (_enabledCached != null) return _enabledCached!;
    try {
      final f = File('${(await _dir()).path}/$_enabledFile');
      if (!f.existsSync()) return _enabledCached = true;
      final j = jsonDecode(await f.readAsString()) as Map;
      return _enabledCached = (j['enabled'] == true);
    } catch (_) {
      return _enabledCached = true;
    }
  }

  static Future<void> setEnabled(bool v) async {
    _enabledCached = v;
    try {
      final f = File('${(await _dir()).path}/$_enabledFile');
      await f.writeAsString(jsonEncode({'enabled': v}));
      if (!v) await _clearSnapshots();
    } catch (_) {
      // Settings failures are silent — a failed toggle just means the
      // user has to re-tap; it should never crash the manage screen.
    }
  }

  static String _slug(String key) =>
      key.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  /// Returns null when caching is off, the key has never been written,
  /// or the on-disk file is corrupt. Shape is {at: ISO, data: ...}.
  ///
  /// [always] is for things the user set by hand (the mesh map
  /// arrangement): they are kept and read even with caching off.
  static Future<CacheEntry?> load(String key, {bool always = false}) async {
    if (!always && !await isEnabled()) return null;
    try {
      final f = File('${(await _dir()).path}/${_slug(key)}.json');
      if (!f.existsSync()) return null;
      final j = jsonDecode(await f.readAsString()) as Map;
      final at = DateTime.tryParse(j['at']?.toString() ?? '');
      if (at == null) return null;
      return CacheEntry(at: at, data: j['data']);
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(String key, Object? data,
      {bool always = false}) async {
    if (!always && (_signedOut || !await isEnabled())) return;
    try {
      final f = File('${(await _dir()).path}/${_slug(key)}.json');
      await f.writeAsString(jsonEncode({
        'at': DateTime.now().toIso8601String(),
        'data': data,
      }));
      // Signed out, or saved copies switched off, while the file was
      // being written.
      if (!always &&
          (_signedOut || _enabledCached == false) &&
          f.existsSync()) {
        f.deleteSync();
      }
    } catch (_) {
      // Non-fatal — the view already has fresh data.
    }
  }

  /// Removes every saved copy. Called on sign-out: the copies hold WiFi
  /// passwords and the list of devices, which should not outlive the
  /// session on the phone. The map arrangement and the switch stay.
  /// Nothing is saved again until [signedIn] is called.
  static Future<void> clearSnapshots() {
    _signedOut = true;
    return _clearSnapshots();
  }

  /// Saving starts again: a session is open.
  static void signedIn() => _signedOut = false;

  static Future<void> _clearSnapshots() async {
    try {
      final d = await _dir();
      for (final f in d.listSync()) {
        final name = f.uri.pathSegments.last;
        // Not snapshots: the switch itself and what the user arranged.
        if (f is File &&
            name != _enabledFile &&
            !name.startsWith('meshlayout_')) {
          try {
            f.deleteSync();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Clear the in-memory handles so the next call re-resolves the
  /// cache dir and the enabled flag from disk. Used by unit tests
  /// that swap the path_provider platform instance between runs.
  @visibleForTesting
  static void resetForTest() {
    _cached = null;
    _enabledCached = null;
    _signedOut = false;
  }
}

class CacheEntry {
  const CacheEntry({required this.at, required this.data});
  final DateTime at;
  final Object? data;
}
