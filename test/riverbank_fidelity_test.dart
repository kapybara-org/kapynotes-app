import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/checklist_pie.dart';
import 'package:kapy_notes/ui/hugged_text.dart';
import 'package:kapy_notes/ui/keycap.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/settings/settings_glyphs.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_test.dart' show goldenNotes, pumpForGolden, tapSettings;
import 'test_fonts.dart';

/// Where the running app drifted from the final Paper design (5TS-0, 6EV-0).
void main() {
  setUpAll(loadTestFonts);

  Future<void> pumpWindow(WidgetTester tester, List<String> bodies) async {
    await pumpForGolden(
      tester,
      size: const Size(1440, 900),
      brightness: Brightness.dark,
      withNote: false,
    );
    for (final body in bodies) {
      goldenNotes.create(body: body);
    }
    await tester.pumpAndSettle();
  }

  /// Cards are Home's pinned row, so a note is pinned to be one.
  Future<void> pinAll(WidgetTester tester) async {
    for (final note in goldenNotes.notes) {
      goldenNotes.togglePinned(note.id);
    }
    await tester.pumpAndSettle();
  }

  Finder onCard(String title, Finder finder) => find.descendant(
    of: find.byWidgetPredicate(
      (widget) => widget is NoteCardFace && widget.note.title == title,
    ),
    matching: finder,
  );

  testWidgets('a long title over a checklist keeps clear of its progress', (
    tester,
  ) async {
    const title = 'SnowSEO Issues backlog for the launch';
    await pumpWindow(tester, ['$title\n☑ crawl\n☐ fix titles']);
    await pinAll(tester);

    final card = tester.renderObject<RenderBox>(
      find.byWidgetPredicate(
        (widget) => widget is NoteCardFace && widget.note.title == title,
      ),
    );
    Rect inCard(Finder finder) {
      final box = tester.renderObject<RenderBox>(finder);
      return box.localToGlobal(Offset.zero, ancestor: card) & box.size;
    }

    final heading = inCard(
      onCard(
        title,
        find.byWidgetPredicate(
          (widget) =>
              widget is HuggedText && widget.span.toPlainText() == title,
        ),
      ),
    );
    final pie = inCard(onCard(title, find.byType(ChecklistPie)));
    // Every card keeps three fixed lines, so the title takes one.
    expect(heading.height, 18);
    expect(pie.top - heading.bottom, greaterThanOrEqualTo(6));
  });

  testWidgets('an amount on a card is a line as written: 12/16 at 400 in '
      'T2, with tabular figures', (tester) async {
    await pumpWindow(tester, ['land\n₹75,60,000']);
    await pinAll(tester);

    final style = tester
        .widget<Text>(onCard('land', find.text('₹75,60,000')))
        .style!;
    expect(style.fontFamily, AppFonts.ui);
    expect(style.fontSize, 12);
    expect(style.height, 16 / 12);
    expect(style.fontVariations, AppWeight.variations(AppWeight.regular));
    expect(style.color, KapyTheme.darkPalette.textSecondary);
    expect(style.fontFeatures, const [
      FontFeature.tabularFigures(),
      FontFeature.liningFigures(),
    ]);
  });

  testWidgets('View all sits at the end of the Pinned heading', (tester) async {
    await pumpWindow(tester, [for (var i = 0; i < 5; i++) 'Pinned $i']);
    await pinAll(tester);

    expect(
      tester
          .getRect(find.byKey(const ValueKey('sidebar-view-all-pinned')))
          .right,
      tester
              .getRect(find.byKey(const ValueKey('sidebar-pinned-heading')))
              .right -
          4,
    );
  });

  testWidgets('the settings search shows no edge in focus, only its caret', (
    tester,
  ) async {
    await pumpWindow(tester, ['Groceries']);
    await tapSettings(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-search')));
    await tester.pumpAndSettle();

    final decoration = tester
        .widget<TextField>(find.byKey(const ValueKey('settings-search')))
        .decoration!;
    expect(
      WidgetStateProperty.resolveAs<InputBorder>(decoration.border!, const {
        WidgetState.focused,
      }).borderSide,
      const BorderSide(color: Colors.transparent, width: 0),
    );
  });

  testWidgets('the settings search carries no key hint, and the text size '
      'steps with icons', (tester) async {
    await pumpWindow(tester, ['Groceries']);
    await tapSettings(tester);
    await tester.pumpAndSettle();

    final clear = find.byKey(const ValueKey('settings-search-clear'));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('settings-search')),
        matching: find.byType(Keycap),
      ),
      findsNothing,
    );
    expect(clear, findsNothing);
    await tester.enterText(find.byKey(const ValueKey('settings-search')), 'x');
    await tester.pumpAndSettle();
    expect(clear, findsOneWidget);
    await tester.tap(clear);
    await tester.pumpAndSettle();

    for (final (section, row) in const [
      ('notes', 'note-text-size-setting'),
      ('appearance', 'zoom-setting'),
    ]) {
      await tester.tap(find.byKey(ValueKey('settings-section-$section')));
      await tester.pumpAndSettle();
      for (final key in const ['stepper-down', 'stepper-up']) {
        expect(
          find.descendant(
            of: find.descendant(
              of: find.byKey(ValueKey(row)),
              matching: find.byKey(ValueKey(key)),
            ),
            matching: find.byType(SettingsGlyphIcon),
          ),
          findsOneWidget,
          reason: '$row $key',
        );
      }
    }
  });

  testWidgets('a drawing reads "Edited today", and its tool dock sits as '
      'Paper sets it', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1440, 900),
      brightness: Brightness.dark,
      withNote: false,
      withDrawings: true,
    );
    await tester.tap(find.byKey(const ValueKey('rail-drawings')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Garden plan').first);
    await tester.pumpAndSettle();

    expect(find.textContaining('Edited today, 15:38 · '), findsOneWidget);
    // One bar: tools, a rule, then the colour, with only the dock's 2 px gap
    // either side of the rule.
    final eraser = tester.getRect(
      find.byKey(const ValueKey('draw-tool-eraser')),
    );
    final colour = tester.getRect(find.byKey(const ValueKey('draw-style')));
    expect(colour.left - eraser.right, closeTo(5, 0.5));
  });
}
