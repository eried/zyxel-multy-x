import 'package:flutter_test/flutter_test.dart';
import 'package:multy_mobile/qr_code.dart';

String _rows(QrCode q) => [
      for (var y = 0; y < q.size; y++)
        [for (var x = 0; x < q.size; x++) q.dark(x, y) ? '1' : '0'].join()
    ].join('\n');

void main() {
  test('the code for "A" is the one two outside decoders read back', () {
    // Pinned from a run whose output zbar and OpenCV both decoded.
    const expected = '''
111111101001001111111
100000101111101000001
101110100010101011101
101110101101101011101
101110100111001011101
100000100101101000001
111111101010101111111
000000001101100000000
101101110011101001011
010110010101111001000
110011101101000001101
101101000001001111100
100111100100100100100
000000001011001001001
111111101001100101000
100000101100000110110
101110100110111110001
101110101111001111110
101110101010101100000
100000100010010100101
111111101000010010000''';
    final q = QrCode.encode('A');
    expect(q.version, 1);
    expect(q.size, 21);
    expect(_rows(q), expected.trim());
  });

  test('picks the smallest size that fits', () {
    // Byte capacity at level M for versions 1 to 10.
    const caps = [14, 26, 42, 62, 84, 106, 122, 152, 180, 213];
    for (var v = 1; v <= 10; v++) {
      final q = QrCode.encode('x' * caps[v - 1]);
      expect(q.version, v);
      expect(q.size, v * 4 + 17);
      if (v < 10) expect(QrCode.encode('x' * (caps[v - 1] + 1)).version, v + 1);
    }
  });

  test('refuses text that does not fit', () {
    expect(() => QrCode.encode('x' * 214), throwsArgumentError);
  });

  test('every code has its three finder corners and the fixed dark dot', () {
    for (final text in ['A', 'x' * 60, 'x' * 200]) {
      final q = QrCode.encode(text);
      final n = q.size;
      for (final c in [
        [0, 0],
        [n - 7, 0],
        [0, n - 7]
      ]) {
        for (var i = 0; i < 7; i++) {
          expect(q.dark(c[0] + i, c[1]), isTrue);
          expect(q.dark(c[0] + i, c[1] + 6), isTrue);
          expect(q.dark(c[0], c[1] + i), isTrue);
          expect(q.dark(c[0] + 6, c[1] + i), isTrue);
        }
        expect(q.dark(c[0] + 1, c[1] + 1), isFalse);
        expect(q.dark(c[0] + 3, c[1] + 3), isTrue);
      }
      expect(q.dark(8, n - 8), isTrue);
    }
  });

  test('WiFi text names the network and escapes special characters', () {
    expect(wifiQrText(ssid: 'Home', password: 'secret123'),
        'WIFI:T:WPA;S:Home;P:secret123;;');
    expect(wifiQrText(ssid: 'Cafe', password: ''), 'WIFI:T:nopass;S:Cafe;;');
    expect(wifiQrText(ssid: 'a;b', password: r'p:a\ss,w"d'),
        r'WIFI:T:WPA;S:a\;b;P:p\:a\\ss\,w\"d;;');
  });
}
