import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/local_cache.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  test('clearing saved copies removes them but keeps the map arrangement',
      () async {
    final tmp = await Directory.systemTemp.createTemp('clear_copies_test_');
    PathProviderPlatform.instance = _FakePathProvider(tmp.path);
    LocalCache.resetForTest();

    await LocalCache.save('wifi:router@test/x', [
      {'ssid': 'Home', 'psk': 'secret'}
    ]);
    await LocalCache.save('meshlayout:router@test/x', {'a': 1}, always: true);
    expect(await LocalCache.load('wifi:router@test/x'), isNotNull);

    await LocalCache.clearSnapshots();

    expect(await LocalCache.load('wifi:router@test/x'), isNull);
    expect(await LocalCache.load('meshlayout:router@test/x', always: true),
        isNotNull);
    // Saved copies are still switched on for the next sign-in.
    expect(await LocalCache.isEnabled(), isTrue);

    // A read that lands after sign-out must not put a copy back.
    await LocalCache.save('wifi:router@test/x', [
      {'ssid': 'Home', 'psk': 'secret'}
    ]);
    expect(await LocalCache.load('wifi:router@test/x'), isNull);
    // The next session saves again.
    LocalCache.signedIn();
    await LocalCache.save('wifi:router@test/x', [
      {'ssid': 'Home', 'psk': 'secret'}
    ]);
    expect(await LocalCache.load('wifi:router@test/x'), isNotNull);

    try {
      await tmp.delete(recursive: true);
    } on FileSystemException {
      // Windows can hold the file a moment longer.
    }
  });
}
