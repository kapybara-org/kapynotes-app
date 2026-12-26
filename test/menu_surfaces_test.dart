import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:kapy_notes/ui/floating_surface.dart';
import 'package:kapy_notes/ui/tag_ui.dart';
import 'package:material_ui/material_ui.dart';

/// Files in lib/ui that paint [CalcPalette.menuBackground] and leave the
/// floating shadow to something else, and why.
const Map<String, String> notMenus = {
  'lib/ui/note_hover_preview.dart':
      'The preview card stands on FloatingSurface, which casts the shadow; '
      'the fill is named again only for the fade at its foot.',
  'lib/ui/draw/drawing_canvas.dart':
      'The drawing dock, a toolbar with its own edge and shadow (step 1).',
  'lib/ui/spaces_rail.dart':
      "The rail's popovers move to the tokens with the rail in KAP-1008 "
      'step 3.',
};

/// The box decorations at and under [surface], outermost first. A
/// [Container] paints through a [DecoratedBox] of its own, so these are all.
List<BoxDecoration> _decorations(WidgetTester tester, Finder surface) => [
  for (final box in tester.widgetList<DecoratedBox>(
    find.descendant(
      of: surface,
      matching: find.byType(DecoratedBox),
      matchRoot: true,
    ),
  ))
    if (box.decoration case final BoxDecoration decoration) decoration,
];

void main() {
  final surfaces = <String, Widget>{
    'a menu': const KapyContextMenuSurface(child: Text('Pin note')),
    'a floating panel': const FloatingSurface(child: Text('Pin note')),
    'a tag popover': const TagPopover(child: Text('Pin note')),
  };

  for (final MapEntry(key: name, value: surface) in surfaces.entries) {
    for (final side in Brightness.values) {
      testWidgets('$name floats on the one shadow with a pointer and keeps '
          'its ring on touch, ${side.name}', (tester) async {
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        for (final pointer in [true, false]) {
          AppPlatform.debugTargetPlatformOverride = pointer
              ? TargetPlatform.macOS
              : TargetPlatform.iOS;
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(
            MaterialApp(
              theme: side == Brightness.dark
                  ? KapyTheme.dark()
                  : KapyTheme.light(),
              home: Center(child: surface),
            ),
          );
          final root = find.byWidget(surface);
          final palette = tester.element(root).palette;
          final decorations = _decorations(tester, root);
          final shadows = [
            for (final decoration in decorations)
              if (decoration.boxShadow?.isNotEmpty ?? false)
                decoration.boxShadow,
          ];
          if (pointer) {
            expect(shadows, [palette.desk.floating], reason: name);
          } else {
            expect(shadows, isEmpty, reason: '$name is flat on touch');
            final ringed =
                decorations.any(
                  (decoration) =>
                      decoration.border ==
                      Border.fromBorderSide(palette.menuEdge),
                ) ||
                tester
                    .widgetList<Material>(
                      find.descendant(
                        of: root,
                        matching: find.byType(Material),
                      ),
                    )
                    .any(
                      (material) =>
                          material.shape is RoundedRectangleBorder &&
                          (material.shape! as RoundedRectangleBorder).side ==
                              palette.menuEdge,
                    );
            expect(ringed, isTrue, reason: '$name keeps its hairline ring');
            expect(palette.menuEdge.width, 1);
          }
        }
      });
    }
  }

  test('every surface in lib/ui on the menu fill casts the menu shadow, so '
      'no menu or popover is left flat beside a pointer', () {
    final flat = <String>[];
    for (final entity in Directory('lib/ui').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      final source = entity.readAsStringSync();
      if (!source.contains('palette.menuBackground')) continue;
      if (notMenus.containsKey(path)) continue;
      if (!source.contains('menuShadow') && !source.contains('desk.floating')) {
        flat.add(path);
      }
    }
    expect(flat, isEmpty, reason: 'these draw a menu with no shadow');
    for (final path in notMenus.keys) {
      expect(
        File(path).readAsStringSync(),
        contains('palette.menuBackground'),
        reason: '$path no longer needs its place in notMenus',
      );
    }
  });
}
