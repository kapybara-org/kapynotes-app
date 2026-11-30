import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/notes_list.dart' show listCardEdge;
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final scale in [1.0, 2.0, 3.1]) {
    testWidgets('a phone search well holds its placeholder whole at '
        '$scale× text', (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SidebarSearchField(
                phone: true,
                placeholder: 'Search notes and tasks',
                onSearch: () {},
                trailing: const SizedBox.square(dimension: 44),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final well = tester.getRect(
        find.byKey(const ValueKey('sidebar-search-box')),
      );
      final target = tester.getRect(
        find.byKey(const ValueKey('sidebar-search-target')),
      );
      final placeholder = find.text('Search notes and tasks');
      final words = tester.getRect(placeholder);
      final paragraph = tester.renderObject<RenderParagraph>(placeholder);
      expect(well.height, scale == 1 ? 40 : greaterThanOrEqualTo(40));
      expect(target.height, well.height + 4);
      expect(target.center, well.center);
      // The line is given its whole height, so no letter is cut at the
      // bottom, and it sits inside the well.
      expect(
        paragraph.size.height,
        greaterThanOrEqualTo(
          paragraph.getMaxIntrinsicHeight(paragraph.size.width) - 0.5,
        ),
      );
      expect(words.top, greaterThanOrEqualTo(well.top));
      expect(words.bottom, lessThanOrEqualTo(well.bottom));
      expect(tester.takeException(), isNull);
    });
  }

  for (final theme in [KapyTheme.dark(), KapyTheme.light()]) {
    testWidgets('a phone search well is a 40 card on the canvas, its '
        'placeholder 15/18 in T3, and the button beside it ends 10 in '
        '(2MF7-0, ${theme.brightness.name})', (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SidebarSearchField(
                phone: true,
                placeholder: 'Search notes',
                onSearch: () {},
                trailing: const SizedBox.square(
                  key: ValueKey('beside'),
                  dimension: 44,
                ),
              ),
            ),
          ),
        ),
      );
      final box = find.byKey(const ValueKey('sidebar-search-box'));
      final palette = tester.element(box).palette;
      final decoration =
          tester.widget<Container>(box).decoration! as BoxDecoration;
      expect(decoration.color, palette.cardBackground);
      expect(decoration.boxShadow, listCardEdge(palette));
      expect(decoration.borderRadius, BorderRadius.circular(12));
      final well = tester.getRect(box);
      expect(well.left, 20);
      expect(well.height, 40);
      final style = tester.widget<Text>(find.text('Search notes')).style!;
      expect(style.fontSize, 15);
      expect(style.height, 18 / 15);
      expect(style.color, palette.textTertiary);
      expect(tester.getTopLeft(find.text('Search notes')).dx - well.left, 36);
      final beside = tester.getRect(find.byKey(const ValueKey('beside')));
      expect(beside.left, well.right);
      expect(393 - beside.right, 10);
    });
  }
}
