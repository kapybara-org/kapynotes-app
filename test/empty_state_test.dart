import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_drawing.dart';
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

  testWidgets('Drawings with nothing open offers New drawing, and as many of '
      'the recent drawings as fit, each opening on a tap', (tester) async {
    var created = 0;
    final opened = <String>[];
    final recent = [
      for (var i = 1; i <= 5; i++)
        (
          note: Note(
            id: 'd$i',
            body: 'Sketch $i',
            createdAt: DateTime(2026, 12, 4),
            updatedAt: DateTime(2026, 12, 4),
            drawing: NoteDrawing.empty,
          ),
          date: '9:4$i',
        ),
    ];
    Future<void> pumpAt(double width, List<RecentDrawing> recent) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: EmptyState.drawings(
              onCreate: () => created++,
              recent: recent,
              onOpen: opened.add,
            ),
          ),
        ),
      );
    }

    Finder card(int i) => find.byKey(ValueKey('recent-drawing-d$i'));

    await pumpAt(900, recent);
    expect(find.text('No drawing open'), findsOneWidget);
    expect(find.text('Recent'), findsOneWidget);
    for (var i = 1; i <= 4; i++) {
      expect(card(i), findsOneWidget, reason: 'drawing $i');
    }
    expect(card(5), findsNothing, reason: 'four at most');

    await tester.tap(find.byKey(const ValueKey('empty-new-drawing')));
    expect(created, 1);
    await tester.tap(card(2));
    expect(opened, ['d2']);
    final semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(card(3)),
      isSemantics(label: 'Sketch 3', isButton: true, hasTapAction: true),
    );
    semantics.dispose();

    await pumpAt(300, recent);
    expect(tester.takeException(), isNull);
    expect(card(1), findsOneWidget);
    expect(card(2), findsNothing, reason: 'only what fits the pane');

    await pumpAt(900, const []);
    expect(find.text('Recent'), findsNothing);
    expect(find.byKey(const ValueKey('empty-new-drawing')), findsOneWidget);
  });

  testWidgets('Drawings with no New drawing leaves the button to the list, '
      'and keeps its Recent', (tester) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: EmptyState.drawings(
            recent: [
              (
                note: Note(
                  id: 'd1',
                  body: 'Sketch',
                  createdAt: DateTime(2026, 12, 4),
                  updatedAt: DateTime(2026, 12, 4),
                  drawing: NoteDrawing.empty,
                ),
                date: '9:41',
              ),
            ],
            onOpen: opened.add,
          ),
        ),
      ),
    );
    expect(find.text('No drawing open'), findsOneWidget);
    expect(find.byKey(const ValueKey('empty-new-drawing')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('recent-drawing-d1')));
    expect(opened, ['d1']);
  });
}
