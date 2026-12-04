import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/empty_state.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  testWidgets('with no note open it says so, points at the list, and its New '
      'note button creates one, from a narrow pane to a wide one', (
    tester,
  ) async {
    var created = 0;
    for (final width in [320.0, 420.0, 760.0]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(body: EmptyState(onCreate: () => created++)),
        ),
      );
      expect(find.text('No note open'), findsOneWidget, reason: '$width');
      expect(
        find.text('Pick a note on the left to open it.'),
        findsOneWidget,
        reason: '$width',
      );
      expect(find.text('Start writing'), findsNothing, reason: '$width');
      expect(tester.takeException(), isNull, reason: '$width');

      final before = created;
      await tester.tap(find.text('New note'));
      expect(created, before + 1, reason: '$width');
    }
  });

  testWidgets('with no notes in the list it leaves out the hint at the list, '
      'and New note is a quiet chip rather than a filled button', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(body: EmptyState(onCreate: () {}, hint: false)),
      ),
    );
    expect(find.text('No note open'), findsOneWidget);
    expect(find.text('Pick a note on the left to open it.'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byKey(const ValueKey('empty-new-note')), findsOneWidget);
    final semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.byKey(const ValueKey('empty-new-note'))),
      isSemantics(label: 'New note', isButton: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets("a day's own page names the day, with New note in the middle, "
      'and Return makes the note too', (tester) async {
    var created = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: EmptyState.day(
            day: 'Friday, 4 December',
            onCreate: () => created++,
          ),
        ),
      ),
    );
    expect(find.text('Friday, 4 December'), findsOneWidget);
    expect(find.text('No note open'), findsNothing);
    expect(find.text('Pick a note on the left to open it.'), findsNothing);
    expect(
      tester.getCenter(find.text('Friday, 4 December')).dx,
      tester.getCenter(find.byType(Scaffold)).dx,
    );

    await tester.tap(find.text('New note'));
    expect(created, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(created, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    expect(created, 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(created, 3);
  });
}
