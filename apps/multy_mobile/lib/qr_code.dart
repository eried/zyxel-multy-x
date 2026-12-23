// A small QR code encoder, enough for a "scan to join this WiFi" code.
//
// Byte mode, error correction level M, versions 1 to 10 (up to 213
// bytes), which covers any SSID and WPA passphrase. Written here
// instead of pulled in as a package so the app keeps its short
// dependency list. The layout follows ISO/IEC 18004; the test suite
// pins known-good output and the codes were read back with two
// independent decoders.

import 'dart:convert';

/// A finished code: [size] modules a side, true is dark.
class QrCode {
  QrCode._(this.version, this.size, this._modules);

  final int version;
  final int size;
  final List<List<bool>> _modules;

  bool dark(int x, int y) => _modules[y][x];

  /// Encodes [text] as UTF-8. Throws [ArgumentError] past 213 bytes.
  factory QrCode.encode(String text) {
    final bytes = utf8.encode(text);
    var version = 1;
    for (;; version++) {
      if (version > 10) {
        throw ArgumentError('Too long for a QR code here: ${bytes.length} bytes');
      }
      final countBits = version < 10 ? 8 : 16;
      if (4 + countBits + bytes.length * 8 <= _dataCodewords[version - 1] * 8) {
        break;
      }
    }
    final data = _dataBytes(bytes, version);
    final all = _withErrorCorrection(data, version);
    final size = version * 4 + 17;
    final base = _Grid(size)..drawFunctionPatterns(version);
    base.placeData(all);

    _Grid? best;
    var bestPenalty = 1 << 30;
    for (var mask = 0; mask < 8; mask++) {
      final g = base.copy()
        ..applyMask(mask)
        ..drawFormatBits(mask);
      final p = g.penalty();
      if (p < bestPenalty) {
        bestPenalty = p;
        best = g;
      }
    }
    return QrCode._(version, size, best!.modules);
  }
}

/// The text a phone camera understands as "join this network".
/// [password] empty means an open network.
String wifiQrText({required String ssid, required String password}) {
  String esc(String s) => s.replaceAllMapped(
      RegExp(r'[\\;,:"]'), (m) => '\\${m[0]}');
  return password.isEmpty
      ? 'WIFI:T:nopass;S:${esc(ssid)};;'
      : 'WIFI:T:WPA;S:${esc(ssid)};P:${esc(password)};;';
}

// Level M, versions 1..10.
const _totalCodewords = [26, 44, 70, 100, 134, 172, 196, 242, 292, 346];
const _ecPerBlock = [10, 16, 26, 18, 24, 16, 18, 22, 22, 26];
const _blocks = [1, 1, 1, 2, 2, 4, 4, 4, 5, 5];
const _dataCodewords = [16, 28, 44, 64, 86, 108, 124, 154, 182, 216];
const _alignment = [
  <int>[],
  [6, 18],
  [6, 22],
  [6, 26],
  [6, 30],
  [6, 34],
  [6, 22, 38],
  [6, 24, 42],
  [6, 26, 46],
  [6, 28, 50],
];

List<int> _dataBytes(List<int> bytes, int version) {
  final bits = <int>[];
  void put(int value, int length) {
    for (var i = length - 1; i >= 0; i--) {
      bits.add((value >> i) & 1);
    }
  }

  put(4, 4); // byte mode
  put(bytes.length, version < 10 ? 8 : 16);
  for (final b in bytes) {
    put(b, 8);
  }
  final capacity = _dataCodewords[version - 1] * 8;
  put(0, (capacity - bits.length).clamp(0, 4)); // terminator
  put(0, (8 - bits.length % 8) % 8);
  for (var pad = 0xEC; bits.length < capacity; pad ^= 0xEC ^ 0x11) {
    put(pad, 8);
  }
  return [
    for (var i = 0; i < bits.length; i += 8)
      bits.sublist(i, i + 8).fold(0, (a, b) => (a << 1) | b)
  ];
}

int _gfMul(int x, int y) {
  var z = 0;
  for (var i = 7; i >= 0; i--) {
    z = (z << 1) ^ ((z >> 7) * 0x11D);
    z ^= ((y >> i) & 1) * x;
  }
  return z;
}

List<int> _rsDivisor(int degree) {
  final result = List<int>.filled(degree, 0)..[degree - 1] = 1;
  var root = 1;
  for (var i = 0; i < degree; i++) {
    for (var j = 0; j < degree; j++) {
      result[j] = _gfMul(result[j], root);
      if (j + 1 < degree) result[j] ^= result[j + 1];
    }
    root = _gfMul(root, 2);
  }
  return result;
}

List<int> _rsRemainder(List<int> data, List<int> divisor) {
  final result = List<int>.filled(divisor.length, 0, growable: true);
  for (final b in data) {
    final factor = b ^ result.removeAt(0);
    result.add(0);
    for (var i = 0; i < result.length; i++) {
      result[i] ^= _gfMul(divisor[i], factor);
    }
  }
  return result;
}

/// Splits the data into blocks, appends each block's error correction
/// and interleaves them the way the standard lays them out.
List<int> _withErrorCorrection(List<int> data, int version) {
  final numBlocks = _blocks[version - 1];
  final ecLen = _ecPerBlock[version - 1];
  final raw = _totalCodewords[version - 1];
  final numShort = numBlocks - raw % numBlocks;
  final shortLen = raw ~/ numBlocks;
  final divisor = _rsDivisor(ecLen);

  final blocks = <List<int>>[];
  var k = 0;
  for (var i = 0; i < numBlocks; i++) {
    final len = shortLen - ecLen + (i < numShort ? 0 : 1);
    final dat = data.sublist(k, k + len);
    k += len;
    final ecc = _rsRemainder(dat, divisor);
    blocks.add([...dat, if (i < numShort) 0, ...ecc]);
  }
  final out = <int>[];
  for (var i = 0; i < blocks[0].length; i++) {
    for (var j = 0; j < blocks.length; j++) {
      // The padding byte of a short block is not part of the code.
      if (i != shortLen - ecLen || j >= numShort) out.add(blocks[j][i]);
    }
  }
  return out;
}

class _Grid {
  _Grid(this.size)
      : modules = List.generate(size, (_) => List<bool>.filled(size, false)),
        function = List.generate(size, (_) => List<bool>.filled(size, false));

  final int size;
  final List<List<bool>> modules;
  final List<List<bool>> function;

  _Grid copy() {
    final g = _Grid(size);
    for (var y = 0; y < size; y++) {
      g.modules[y].setAll(0, modules[y]);
      g.function[y].setAll(0, function[y]);
    }
    return g;
  }

  void _fn(int x, int y, bool dark) {
    modules[y][x] = dark;
    function[y][x] = true;
  }

  void drawFunctionPatterns(int version) {
    for (var i = 0; i < size; i++) {
      _fn(6, i, i.isEven);
      _fn(i, 6, i.isEven);
    }
    for (final c in [
      [3, 3],
      [size - 4, 3],
      [3, size - 4]
    ]) {
      for (var dy = -4; dy <= 4; dy++) {
        for (var dx = -4; dx <= 4; dx++) {
          final x = c[0] + dx, y = c[1] + dy;
          if (x < 0 || x >= size || y < 0 || y >= size) continue;
          final dist = dx.abs() > dy.abs() ? dx.abs() : dy.abs();
          _fn(x, y, dist != 2 && dist != 4);
        }
      }
    }
    final pos = _alignment[version - 1];
    for (var i = 0; i < pos.length; i++) {
      for (var j = 0; j < pos.length; j++) {
        // Not where the three finder patterns are.
        if ((i == 0 && j == 0) ||
            (i == 0 && j == pos.length - 1) ||
            (i == pos.length - 1 && j == 0)) {
          continue;
        }
        for (var dy = -2; dy <= 2; dy++) {
          for (var dx = -2; dx <= 2; dx++) {
            final dist = dx.abs() > dy.abs() ? dx.abs() : dy.abs();
            _fn(pos[i] + dx, pos[j] + dy, dist != 1);
          }
        }
      }
    }
    drawFormatBits(0); // reserves the cells; redrawn per mask
    _drawVersion(version);
  }

  void drawFormatBits(int mask) {
    final data = mask; // level M is 00
    var rem = data;
    for (var i = 0; i < 10; i++) {
      rem = (rem << 1) ^ ((rem >> 9) * 0x537);
    }
    final bits = ((data << 10) | rem) ^ 0x5412;
    bool bit(int i) => ((bits >> i) & 1) != 0;

    for (var i = 0; i <= 5; i++) {
      _fn(8, i, bit(i));
    }
    _fn(8, 7, bit(6));
    _fn(8, 8, bit(7));
    _fn(7, 8, bit(8));
    for (var i = 9; i < 15; i++) {
      _fn(14 - i, 8, bit(i));
    }
    for (var i = 0; i < 8; i++) {
      _fn(size - 1 - i, 8, bit(i));
    }
    for (var i = 8; i < 15; i++) {
      _fn(8, size - 15 + i, bit(i));
    }
    _fn(8, size - 8, true);
  }

  void _drawVersion(int version) {
    if (version < 7) return;
    var rem = version;
    for (var i = 0; i < 12; i++) {
      rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
    }
    final bits = (version << 12) | rem;
    for (var i = 0; i < 18; i++) {
      final dark = ((bits >> i) & 1) != 0;
      final a = size - 11 + i % 3, b = i ~/ 3;
      _fn(a, b, dark);
      _fn(b, a, dark);
    }
  }

  void placeData(List<int> data) {
    var i = 0;
    for (var right = size - 1; right >= 1; right -= 2) {
      if (right == 6) right = 5;
      for (var vert = 0; vert < size; vert++) {
        for (var j = 0; j < 2; j++) {
          final x = right - j;
          final upward = ((right + 1) & 2) == 0;
          final y = upward ? size - 1 - vert : vert;
          if (!function[y][x] && i < data.length * 8) {
            modules[y][x] = ((data[i >> 3] >> (7 - (i & 7))) & 1) != 0;
            i++;
          }
        }
      }
    }
  }

  void applyMask(int mask) {
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        if (function[y][x]) continue;
        final invert = switch (mask) {
          0 => (x + y) % 2 == 0,
          1 => y % 2 == 0,
          2 => x % 3 == 0,
          3 => (x + y) % 3 == 0,
          4 => (x ~/ 3 + y ~/ 2) % 2 == 0,
          5 => x * y % 2 + x * y % 3 == 0,
          6 => (x * y % 2 + x * y % 3) % 2 == 0,
          _ => ((x + y) % 2 + x * y % 3) % 2 == 0,
        };
        if (invert) modules[y][x] = !modules[y][x];
      }
    }
  }

  /// How hard this pattern is to read; lower is better. The standard's
  /// four rules: long runs, 2x2 blocks, finder look-alikes, and an
  /// uneven share of dark modules.
  int penalty() {
    var result = 0;
    for (var pass = 0; pass < 2; pass++) {
      for (var a = 0; a < size; a++) {
        var run = 0;
        var colour = false;
        var history = 0; // last 11 modules as bits, for the finder rule
        for (var b = 0; b < size; b++) {
          final m = pass == 0 ? modules[a][b] : modules[b][a];
          if (b > 0 && m == colour) {
            run++;
            if (run == 5) {
              result += 3;
            } else if (run > 5) {
              result++;
            }
          } else {
            colour = m;
            run = 1;
          }
          history = ((history << 1) | (m ? 1 : 0)) & 0x7FF;
          if (b >= 10 && (history == 0x05D || history == 0x5D0)) {
            result += 40;
          }
        }
      }
    }
    var dark = 0;
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        if (modules[y][x]) dark++;
        if (x + 1 < size && y + 1 < size) {
          final c = modules[y][x];
          if (c == modules[y][x + 1] &&
              c == modules[y + 1][x] &&
              c == modules[y + 1][x + 1]) {
            result += 3;
          }
        }
      }
    }
    final total = size * size;
    final k = ((dark * 20 - total * 10).abs() + total - 1) ~/ total - 1;
    return result + k * 10;
  }
}
