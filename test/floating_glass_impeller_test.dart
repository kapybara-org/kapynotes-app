import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:material_ui/material_ui.dart';

/// The glass as Impeller draws it, inside a layer that moves it, as the
/// toolbar row's fade puts every capsule: it blurs the page under it, and
/// over a flat page it is even to its edge. Flutter 3.47's Impeller drew a
/// bounded blur there from the wrong place, so the page showed through
/// clear and, near the window's top left, a hard band of nothing sat at the
/// capsule's foot (the iPad's Tasks, 1.36.0 and 1.37.0).
///
/// Only Impeller draws this, so the tests run under
/// `flutter test --enable-impeller` and are skipped otherwise.
void main() {
  final impeller = ui.ImageFilter.isShaderFilterSupported;
  const window = Size(1376, 1032);
  const capsule = Size(102, 52);

  /// The window as an iPad draws it, with the bar's glass at [at] inside a
  /// fade, over [page], and the green channel of what it draws.
  Future<(ByteData, int)> draw(
    WidgetTester tester,
    Offset at,
    Widget page,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = window * 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Stack(
          children: [
            Positioned.fill(child: page),
            Positioned(
              left: at.dx,
              top: at.dy,
              width: capsule.width,
              height: capsule.height,
              child: const FadeTransition(
                opacity: AlwaysStoppedAnimation(1),
                child: FloatingGlass(
                  role: GlassRole.bar,
                  look: GlassLook.glass,
                  child: SizedBox.expand(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final view = tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = (await tester.runAsync(
      () => layer.toImage(view.paintBounds),
    ))!;
    final data = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    final width = image.width;
    image.dispose();
    return (data, width);
  }

  int green(ByteData data, int width, int x, int y) =>
      data.getUint8((y * width + x) * 4 + 1);

  testWidgets('blurs stripes under it wherever the fade puts it', (
    tester,
  ) async {
    for (final at in const [
      Offset(80, 38),
      Offset(300, 300),
      Offset(600, 900),
      Offset(1200, 40),
    ]) {
      final (data, width) = await draw(
        tester,
        at,
        Column(
          children: [
            for (var stripe = 0; stripe < 129; stripe++)
              Container(
                height: 8,
                color: stripe.isEven
                    ? const Color(0xFF000000)
                    : const Color(0xFFFFFFFF),
              ),
          ],
        ),
      );
      final column = ((at.dx + capsule.width / 2) * 2).round();
      final values = [
        for (
          var y = ((at.dy + 10) * 2).round();
          y < ((at.dy + 42) * 2).round();
          y++
        )
          green(data, width, column, y),
      ];
      final spread =
          values.reduce((a, b) => a > b ? a : b) -
          values.reduce((a, b) => a < b ? a : b);
      expect(spread, lessThan(30), reason: 'stripes show through at $at');
    }
  }, skip: !impeller);

  testWidgets('is even to its foot over a flat page near the window\'s top '
      'left', (tester) async {
    const at = Offset(80, 38);
    final (data, width) = await draw(
      tester,
      at,
      const ColoredBox(color: Color(0xFF131313)),
    );
    var worst = 0;
    for (
      var y = ((at.dy + 4) * 2).ceil();
      y < ((at.dy + 48) * 2).floor();
      y++
    ) {
      final row = Uint8List.fromList([
        for (
          var x = ((at.dx + 30) * 2).ceil();
          x < ((at.dx + 72) * 2).floor();
          x++
        )
          green(data, width, x, y),
      ])..sort();
      final middle = row[row.length ~/ 2];
      for (final value in row) {
        if ((value - middle).abs() > worst) worst = (value - middle).abs();
      }
    }
    expect(worst, lessThanOrEqualTo(6));
  }, skip: !impeller);
}
