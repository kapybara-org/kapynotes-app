import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/theme_cards.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // 16 with a pointer and 24 on touch in the row of six, 11 in Settings.
  for (final size in [11.0, 16.0, 24.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('each look can be told from the others by its swatch at '
          '$size, in ${brightness.name} (KAP-1104)', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: brightness == Brightness.dark
                ? KapyTheme.dark()
                : KapyTheme.light(),
            home: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final theme in AppTheme.values)
                    RepaintBoundary(
                      key: ValueKey(theme),
                      child: ThemeSwatch(theme, size: size),
                    ),
                ],
              ),
            ),
          ),
        );

        final coins = <AppTheme, ByteData>{};
        await tester.runAsync(() async {
          for (final theme in AppTheme.values) {
            final image = await tester
                .renderObject<RenderRepaintBoundary>(
                  find.byKey(ValueKey(theme)),
                )
                .toImage(pixelRatio: 4);
            coins[theme] = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
          }
        });

        for (final a in AppTheme.values) {
          for (final b in AppTheme.values.skip(a.index + 1)) {
            expect(
              _shareApart(coins[a]!, coins[b]!, (size * 4).toInt()),
              greaterThan(0.2),
              reason: '${a.label} and ${b.label}',
            );
          }
        }
      });
    }
  }
}

/// How much of the coin is plainly another colour in [b] than in [a]: more
/// than 15 apart in CIE Lab, where 2 is about the least an eye can see.
double _shareApart(ByteData a, ByteData b, int side) {
  var inside = 0;
  var apart = 0;
  final middle = (side - 1) / 2;
  for (var y = 0; y < side; y++) {
    for (var x = 0; x < side; x++) {
      if (math.sqrt(math.pow(x - middle, 2) + math.pow(y - middle, 2)) >
          middle - 1) {
        continue;
      }
      inside++;
      final at = (y * side + x) * 4;
      final (l1, a1, b1) = _lab(a, at);
      final (l2, a2, b2) = _lab(b, at);
      final distance = math.sqrt(
        math.pow(l1 - l2, 2) + math.pow(a1 - a2, 2) + math.pow(b1 - b2, 2),
      );
      if (distance > 15) apart++;
    }
  }
  return apart / inside;
}

(double, double, double) _lab(ByteData pixels, int at) {
  double linear(int offset) {
    final c = pixels.getUint8(at + offset) / 255;
    return c <= 0.04045
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  final r = linear(0), g = linear(1), b = linear(2);
  double f(double t) =>
      t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
  final x = f((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.9505);
  final y = f(0.2126 * r + 0.7152 * g + 0.0722 * b);
  final z = f((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.089);
  return (116 * y - 16, 500 * (x - y), 200 * (y - z));
}
