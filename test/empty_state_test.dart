import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/empty_state.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  // KAP-1049: Hidden Notes is a place of its own, so a computer's list button
  // names the list; phones and tablets keep their words.
  for (final (platform, show, hide) in [
    (TargetPlatform.macOS, 'Show list', 'Hide list'),
    (TargetPlatform.windows, 'Show list', 'Hide list'),
    (TargetPlatform.linux, 'Show list', 'Hide list'),
    (TargetPlatform.iOS, 'Show notes', 'Hide notes'),
    (TargetPlatform.android, 'Show notes', 'Hide notes'),
  ]) {
    test('the list button says $show and $hide on ${platform.name}', () {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      expect(showListWords, show);
      expect(hideListWords, hide);
      expect(
        ShortcutAction.toggleSidebar.label,
        show == 'Show list' ? 'Toggle list' : 'Toggle notes list',
      );
    });
  }

  setUpAll(loadTestFonts);

  testWidgets('an empty page says what belongs there, and its button does '
      'the next step, from a narrow pane to a wide one', (tester) async {
    var created = 0;
    for (final width in [320.0, 420.0, 760.0]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: EmptyState(
              title: 'Start your first drawing',
              detail:
                  'Sketches, diagrams and wireframes live here, apart from '
                  'your notes.',
              action: EmptyAction(
                key: const ValueKey('empty-new-drawing'),
                label: 'New drawing',
                shortcut: '⌘N',
                onPressed: () => created++,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Start your first drawing'), findsOneWidget);
      expect(find.textContaining('Sketches, diagrams'), findsOneWidget);
      expect(find.text('⌘N'), findsOneWidget, reason: '$width');
      expect(tester.takeException(), isNull, reason: '$width');

      final before = created;
      await tester.tap(find.byKey(const ValueKey('empty-new-drawing')));
      expect(created, before + 1, reason: '$width');
    }
    expect(find.byType(FilledButton), findsNothing);
    final semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.byKey(const ValueKey('empty-new-drawing'))),
      isSemantics(label: 'New drawing', isButton: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets('with the list hidden it offers the list back, after the main '
      'button, and Return does nothing unless asked to', (tester) async {
    var created = 0;
    var shown = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: EmptyState(
            title: 'No drawing open',
            action: EmptyAction(
              key: const ValueKey('empty-new-drawing'),
              label: 'New drawing',
              onPressed: () => created++,
            ),
            showList: EmptyAction(
              key: const ValueKey('empty-show-list'),
              label: 'Show drawings',
              onPressed: () => shown++,
            ),
          ),
        ),
      ),
    );
    final create = find.byKey(const ValueKey('empty-new-drawing'));
    final show = find.byKey(const ValueKey('empty-show-list'));
    expect(tester.getCenter(create).dx, lessThan(tester.getCenter(show).dx));
    await tester.tap(show);
    expect((created, shown), (0, 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(created, 0);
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

  testWidgets("an empty day's page says what goes there, with New note's "
      'key and, when asked, Show notes', (tester) async {
    var shown = 0;
    Future<void> pump({VoidCallback? onShowList}) => tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: EmptyState.day(
            day: 'Friday, 4 December',
            onCreate: () {},
            shortcut: '⌘N',
            onShowList: onShowList,
          ),
        ),
      ),
    );
    await pump();
    expect(
      find.text('Notes you write on this day show up here.'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('empty-new-note')),
        matching: find.text('⌘N'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('empty-show-list')), findsNothing);

    await pump(onShowList: () => shown++);
    await tester.tap(find.text(showListWords));
    expect(shown, 1);
  });

  testWidgets('the recent drawings show as many as fit, four at most, each '
      'opening on a tap', (tester) async {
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
    Future<void> pumpAt(double width) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: EmptyState(
              title: 'No drawing open',
              below: RecentDrawings(recent: recent, onOpen: opened.add),
            ),
          ),
        ),
      );
    }

    Finder card(int i) => find.byKey(ValueKey('recent-drawing-d$i'));

    await pumpAt(900);
    expect(find.text('Recent'), findsOneWidget);
    for (var i = 1; i <= 4; i++) {
      expect(card(i), findsOneWidget, reason: 'drawing $i');
    }
    expect(card(5), findsNothing, reason: 'four at most');
    await tester.tap(card(2));
    expect(opened, ['d2']);
    final semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(card(3)),
      isSemantics(label: 'Sketch 3', isButton: true, hasTapAction: true),
    );
    semantics.dispose();

    await pumpAt(300);
    expect(tester.takeException(), isNull);
    expect(card(1), findsOneWidget);
    expect(card(2), findsNothing, reason: 'only what fits the pane');
  });

  testWidgets('an empty list says what is missing, a quieter line, and its '
      'one button', (tester) async {
    var shared = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: EmptyState.list(
            title: 'Nothing shared yet',
            hand: true,
            detail: 'Pick notes and someone to share them with.',
            action: EmptyAction(
              key: const ValueKey('sidebar-empty-share'),
              label: 'Share with someone',
              onPressed: () => shared++,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Nothing shared yet'), findsOneWidget);
    expect(find.text('Pick notes and someone to share them with.'), findsOne);
    await tester.tap(find.byKey(const ValueKey('sidebar-empty-share')));
    expect(shared, 1);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    testWidgets('its button is 44 tall to tap on a touch screen, and stays a '
        'small chip under a pointer: ${platform.name}', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: EmptyState.list(
              title: 'No drawings yet',
              action: EmptyAction(
                key: const ValueKey('sidebar-empty-new-drawing'),
                label: 'New drawing',
                onPressed: () {},
              ),
            ),
          ),
        ),
      );
      final height = tester
          .getSize(find.byKey(const ValueKey('sidebar-empty-new-drawing')))
          .height;
      if (platform == TargetPlatform.iOS) {
        expect(height, 44);
      } else {
        expect(height, lessThan(44));
      }
    });
  }
}
