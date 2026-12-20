// Pure-Dart unit tests for the device classifier. Runs without a
// Flutter engine, so this is the test file to turn to when the
// widget-test harness is slow or hangs.
//
// The classifier has a specific priority order: host-type > os-type
// (+iPad disambiguation) > manufacturer > OUI > hostname regex.
// These tests pin that order down so later edits can't quietly
// reshuffle it.

import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/mac_vendor.dart';

DeviceInfo classify({
  String hostType = '',
  String osType = '',
  String manufacturer = '',
  String mac = '',
  String hostName = '',
  String displayName = '',
}) =>
    classifyDevice(
      hostType: hostType,
      osType: osType,
      manufacturer: manufacturer,
      mac: mac,
      hostName: hostName,
      displayName: displayName,
    );

void main() {
  group('router host-type', () {
    test('phone', () {
      expect(classify(hostType: 'Phone').kind, DeviceKind.phone);
    });
    test('iPad routes through host-type synonym', () {
      expect(classify(hostType: 'iPad').kind, DeviceKind.tablet);
    });
    test('printer', () {
      expect(classify(hostType: 'Printer').kind, DeviceKind.printer);
    });
  });

  group('os-type refines host-type', () {
    test('iPad os-type upgrades a phone guess to tablet', () {
      // host-type says phone, but os-type says iPad: the iPad check must
      // win. This is the specific bug the classifier was written to fix.
      final info = classify(hostType: 'Phone', osType: 'iPadOS');
      expect(info.kind, DeviceKind.tablet);
    });
    test('iOS without any host-type falls to phone', () {
      expect(classify(osType: 'iOS').kind, DeviceKind.phone);
    });
    test('Windows without host-type is laptop (safer default than desktop)',
        () {
      expect(classify(osType: 'Windows 11').kind, DeviceKind.laptop);
    });
  });

  group('manufacturer vs OUI', () {
    test('router-supplied manufacturer wins over OUI', () {
      // 5c:a6:e6 is in the Espressif OUI table, but the router gave us
      // "Shelly". We keep "Shelly" as the vendor label.
      final info = classify(
          mac: '5c:a6:e6:11:22:33', manufacturer: 'Shelly, Inc.');
      expect(info.vendor, 'Shelly, Inc.');
      // Kind still comes from the OUI since host-type/os are empty.
      expect(info.kind, DeviceKind.iot);
    });
    test('OUI fills the vendor when manufacturer is empty', () {
      final info = classify(mac: '5c:a6:e6:11:22:33');
      expect(info.vendor, 'Espressif');
    });
  });

  group('hostname regex is a last resort', () {
    test('hostname "iphone" marks phone when nothing earlier did', () {
      expect(classify(hostName: 'erins-iphone').kind, DeviceKind.phone);
    });
    test('hostname does not override host-type', () {
      // host-type: printer should hold even if the hostname looks IoT-ish
      // ("shelly-office-printer" in real deployments).
      final info =
          classify(hostType: 'Printer', hostName: 'shelly-office-printer');
      expect(info.kind, DeviceKind.printer);
    });
    test('unknown everything', () {
      expect(classify(mac: '00:00:00').kind, DeviceKind.unknown);
    });
  });

  group('short/malformed MAC', () {
    test('OUI lookup does not blow up on a short MAC', () {
      // The OUI table keys are 8 chars ("aa:bb:cc"); a shorter MAC used
      // to throw. Keep this pinned so the substring guard stays in.
      expect(() => classify(mac: 'ab:cd'), returnsNormally);
    });
  });
}
