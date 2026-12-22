// Pins the per-router disk cache the Site, Mesh, Devices and WiFi
// screens hydrate from on cold start. Mocks path_provider onto a
// temp directory so the test never touches the real support dir.
//
// Covers the four behaviours the screens depend on:
// (1) save/load round-trip preserves the payload shape and `at`
//     timestamp;
// (2) load returns null for an unknown key;
// (3) setEnabled(false) clears every snapshot it had on disk, and
//     subsequent saves become no-ops until setEnabled(true) flips
//     it back on;
// (4) key slug normalisation lets jid-shaped keys collide-free.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/local_cache.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  // Everything else just points at the same temp dir — we only use
  // getApplicationSupportDirectory in production.
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
  @override
  Future<String?> getLibraryPath() async => root;
  @override
  Future<String?> getDownloadsPath() async => root;
  @override
  Future<List<String>?> getExternalCachePaths() async => [root];
  @override
  Future<String?> getExternalStoragePath() async => root;
  @override
  Future<List<String>?> getExternalStoragePaths(
          {StorageDirectory? type}) async =>
      [root];
}

void main() {
  late Directory tmp;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('local_cache_test_');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    LocalCache.resetForTest();
  });

  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } on FileSystemException {
      // Windows holds some files briefly; not worth retrying in a test.
    }
  });

  group('LocalCache.save + load', () {
    test('round-trips a map payload including the `at` timestamp', () async {
      await LocalCache.save('mesh:jid-1', {'devices': 3, 'rssi': 85});
      final e = await LocalCache.load('mesh:jid-1');
      expect(e, isNotNull);
      final data = (e!.data as Map).cast<String, dynamic>();
      expect(data['devices'], 3);
      expect(data['rssi'], 85);
      // Timestamp is "now-ish". Loose window to avoid flake.
      expect(DateTime.now().difference(e.at).inSeconds, lessThan(5));
    });

    test('load returns null for a key that was never written', () async {
      expect(await LocalCache.load('never-written'), isNull);
    });

    test('load returns null when the stored JSON is corrupt', () async {
      await LocalCache.save('junk', {'ok': true});
      // Overwrite with garbage.
      final f = File('${tmp.path}/cache/junk.json');
      await f.writeAsString('{not json');
      expect(await LocalCache.load('junk'), isNull);
    });

    test('keys with `:` and `/` slugify to the same safe filename', () async {
      await LocalCache.save('devices:jid-1@xmpp/dev', ['a']);
      final e = await LocalCache.load('devices:jid-1@xmpp/dev');
      expect(e, isNotNull);
      expect(e!.data, ['a']);
      // No file keeps the raw colon/slash — those aren't valid on Windows.
      final files = Directory('${tmp.path}/cache')
          .listSync()
          .whereType<File>()
          .map((f) => f.path.split(RegExp(r'[\\/]')).last)
          .toList();
      expect(files.any((n) => n.contains(':')), isFalse);
      expect(files.any((n) => n.contains('/')), isFalse);
    });
  });

  group('LocalCache.setEnabled', () {
    test('default is on when cache_enabled.json never existed', () async {
      // tmp is fresh; no preference file yet.
      expect(await LocalCache.isEnabled(), isTrue);
    });

    test('setEnabled(false) wipes every snapshot', () async {
      await LocalCache.save('mesh:jid-1', ['a']);
      await LocalCache.save('devices:jid-1', ['b']);
      expect(await LocalCache.load('mesh:jid-1'), isNotNull);
      await LocalCache.setEnabled(false);
      expect(await LocalCache.isEnabled(), isFalse);
      expect(await LocalCache.load('mesh:jid-1'), isNull);
      expect(await LocalCache.load('devices:jid-1'), isNull);
    });

    test('the mesh arrangement survives turning the cache off', () async {
      await LocalCache.save('meshlayout:jid-1', {'a': [1.0, 2.0]},
          always: true);
      await LocalCache.save('mesh:jid-1', ['snapshot']);
      await LocalCache.setEnabled(false);
      expect(await LocalCache.load('mesh:jid-1', always: true), isNull);
      final kept = await LocalCache.load('meshlayout:jid-1', always: true);
      expect((kept!.data as Map)['a'], [1.0, 2.0]);
      // And a move made while the cache is off is still remembered.
      await LocalCache.save('meshlayout:jid-1', {'a': [3.0, 4.0]},
          always: true);
      final moved = await LocalCache.load('meshlayout:jid-1', always: true);
      expect((moved!.data as Map)['a'], [3.0, 4.0]);
    });

    test('save is a no-op while disabled; writes resume once re-enabled',
        () async {
      await LocalCache.setEnabled(false);
      await LocalCache.save('mesh:jid-1', ['wont-stick']);
      await LocalCache.setEnabled(true);
      // Still nothing on disk from the disabled save.
      expect(await LocalCache.load('mesh:jid-1'), isNull);
      await LocalCache.save('mesh:jid-1', ['stuck']);
      final e = await LocalCache.load('mesh:jid-1');
      expect(e, isNotNull);
      expect(e!.data, ['stuck']);
    });
  });
}
