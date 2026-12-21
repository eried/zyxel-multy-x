// Exports the OpenMulty mark to tool/icon_1024.png so
// flutter_launcher_icons can rasterise it down to every Android/iOS
// density. Not a real test — just a one-shot, run with:
//   flutter test test/export_icon_test.dart
//
// It's phrased as a widget test because that gives us a RenderObject
// we can call toImage() on without any dart:io/dart:ui plumbing.

import 'dart:io';
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:multy_mobile/openmulty_mark.dart';

void main() {
  testWidgets('export OpenMulty icon to tool/icon_1024.png', tags: ['tool'],
      (tester) async {
    final key = GlobalKey();
    tester.view.physicalSize = const Size(1024, 1024);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: RepaintBoundary(
            key: key,
            child: const OpenMultyMark(size: 1024),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final boundary = key.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    expect(data, isNotNull);

    final outFile = File('tool/icon_1024.png');
    outFile.parent.createSync(recursive: true);
    await outFile.writeAsBytes(data!.buffer.asUint8List());

    // ignore: avoid_print
    print('Wrote ${outFile.absolute.path} (${data.lengthInBytes} bytes)');
  });
}
