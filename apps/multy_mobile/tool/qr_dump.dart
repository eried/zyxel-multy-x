// ignore_for_file: avoid_print
// Prints QR codes as rows of 0/1, one code per block, for checking
// with an outside decoder. Usage: dart run tool/qr_dump.dart <text>...
import 'package:multy_mobile/qr_code.dart';

void main(List<String> args) {
  for (final text in args) {
    final q = QrCode.encode(text);
    print('# v${q.version} ${q.size}');
    for (var y = 0; y < q.size; y++) {
      print([for (var x = 0; x < q.size; x++) q.dark(x, y) ? '1' : '0'].join());
    }
  }
}
