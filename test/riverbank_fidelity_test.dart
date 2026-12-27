import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/keycap.dart';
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
            matching: find.byType(KapyIcon),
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
