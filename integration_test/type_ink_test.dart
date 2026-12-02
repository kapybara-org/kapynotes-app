// KAPY-130's ink probe on the Mac: inkSpecimen drawn by the app's own
// renderer at 1x and 2x, dark and light, saved as screenshots.
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:window_manager/window_manager.dart';

import 'type_ink_specimen.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ink probe', (tester) async {
    await windowManager.ensureInitialized();
    await windowManager.setBounds(const Offset(0, 0) & const Size(800, 800));
    final view = tester.view;
    // ignore: avoid_print
    print('KAPY130 dpr=${view.devicePixelRatio} size=${view.physicalSize}');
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
        await tester.pumpAndSettle();
        for (final ratio in [1.0, 2.0, 3.0]) {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: ratio);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final reportData = binding.reportData ??= <String, dynamic>{};
          ((reportData['screenshots'] ??= <dynamic>[]) as List<dynamic>).add(<
            String,
            dynamic
          >{
            'screenshotName':
                'ink-${const String.fromEnvironment('INK_TAG')}-${sample.name}-${dark ? 'dark' : 'light'}-${ratio.round()}x',
            'bytes': png!.buffer.asUint8List(),
          });
        }
      }
    }
  });
}
