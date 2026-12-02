// KAPY-130's ink probe on this host (flutter test): the same specimen.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/type_ink_specimen.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  testWidgets('ink probe on the host', (tester) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final out = Directory(Platform.environment['INK_OUT'] ?? 'build/ink')
      ..createSync(recursive: true);
    for (final dark in [true, false]) {
      for (final sample in inkSamples) {
        final key = GlobalKey();
        await tester.pumpWidget(
          Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: inkSpecimen(sample, dark: dark),
            ),
          ),
        );
        for (final ratio in [1.0, 2.0]) {
          await tester.runAsync(() async {
            final boundary =
                key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: ratio);
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            File(
              '${out.path}/ink-${sample.name}-${dark ? 'dark' : 'light'}-${ratio.round()}x.png',
            ).writeAsBytesSync(png!.buffer.asUint8List());
          });
        }
      }
    }
  });
}
