import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/firmware_screen.dart';
import 'package:multy_mobile/zapi_service.dart';

void main() {
  test('reads one installed row per model', () {
    final fw = InstalledFirmware.listFromJson({
      'firmware-version': 'V2.20(ABKJ.8)C0',
      'system-firmware-version': [
        {'model': 'WSQ50', 'version': 'V2.20(ABKJ.8)C0', 'build-number': '1'},
        {'model': 'WSQ20', 'version': 'V2.20(ABKK.8)C0', 'build-number': '1'},
      ],
    });
    expect(fw.map((f) => '${f.model} ${f.version}'),
        ['WSQ50 V2.20(ABKJ.8)C0', 'WSQ20 V2.20(ABKK.8)C0']);
  });

  test('falls back to the top-level version', () {
    final fw = InstalledFirmware.listFromJson(
        {'firmware-version': 'V2.20(ABKJ.8)C0'});
    expect(fw.single.model, '');
    expect(fw.single.version, 'V2.20(ABKJ.8)C0');
  });

  test('an offer counts only when its version differs for that model', () {
    const main = InstalledFirmware(model: 'WSQ50', version: 'V2.20(ABKJ.8)C0');
    const ext = InstalledFirmware(model: 'WSQ20', version: 'V2.20(ABKK.8)C0');
    const offers = [
      FirmwareOffer(model: 'wsq50', version: 'V2.20(ABKJ.8)C0'),
      FirmwareOffer(model: 'WSQ20', version: 'V2.20(ABKK.9)C0'),
    ];
    expect(pendingOffer(main, 0, offers), isNull);
    expect(pendingOffer(ext, 1, offers)?.version, 'V2.20(ABKK.9)C0');
  });

  test('a model-less offer applies to the main unit only', () {
    const main = InstalledFirmware(model: 'WSQ50', version: 'A');
    const ext = InstalledFirmware(model: 'WSQ20', version: 'B');
    const offers = [FirmwareOffer(model: '', version: 'C')];
    expect(pendingOffer(main, 0, offers)?.version, 'C');
    expect(pendingOffer(ext, 1, offers), isNull);
  });
}
