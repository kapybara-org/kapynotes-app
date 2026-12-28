import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/tag_colours.dart';
import 'package:kapy_notes/ui/tasks/task_choice_cards.dart' show TaskCardMeta;
import 'package:kapy_notes/ui/tasks/task_marks.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:kapy_notes/ui/tasks/tasks_screen.dart';
import 'package:kapy_notes/ui/tasks/tasks_sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'tasks-sidebar-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The Tasks sidebar as D09 draws it, and the note's coloured marker.
void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  late NotesStore notes;
  late TasksController tasks;
  late LayoutPrefs prefs;

  Future<void> setUpTasks() async {
    var clock = DateTime(2026, 11, 19, 9);
    final store = _MemoryStore();
    prefs = LayoutPrefs(store)..load();
    notes = NotesStore(store);
    final library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => clock = clock.add(const Duration(milliseconds: 1)),
    );
    await notes.load();
    await library.load();
    for (final body in [
      'Lisbon trip\n☐ Ask Ana which Sintra palace to skip\n'
          '☐ Renew passport before the trip\n☐ Book the Sintra train tickets',
      'Tasks\n☐ Call Arjun',
      'Quote for the deck\n☐ Book the room',
      'Call with Arjun\n☐ Send the deck',
      'Renewal notes\n☐ Renew the domain\n☐ Renew the van insurance',
    ]) {
      notes.create(body: body);
    }
    tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: (_) => true,
      now: () => clock,
    );
    await tasks.reconcileNow();
    addTearDown(() {
      tasks.dispose();
      library.dispose();
    });
  }

  Note note(String title) => notes.allNotes.firstWhere((n) => n.title == title);

  List<TagMark> marksOf(String noteId) => switch (notes.byId(noteId)?.title) {
    'Lisbon trip' => const [(name: 'Travel', colour: TagColour.sage)],
    'Quote for the deck' => const [(name: 'Work', colour: TagColour.mustard)],
    _ => const [],
  };

  Future<void> pumpSidebar(WidgetTester tester) async {
    final renewal = note('Renewal notes').id;
    tasks.waits = (item) => item.note.id == renewal;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: TagMarks(
            marksOf: marksOf,
            child: SizedBox(
              width: 344,
              child: TasksSidebar(
                board: tasks.read(),
                today: tasks.openIn(null),
                filter: const TaskFilter.all(),
                onFilter: (_) {},
                labelOf: (note) => note.title,
                windowBar: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
  }

  String row(WidgetTester tester, String key) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(
        of: find.byKey(ValueKey('tasks-filter-$key')),
        matching: find.byType(Text),
      ),
    ))
      text.data!,
  ].join(' ');

  testWidgets('Today counts today\'s list, and a note whose tasks all wait '
      'for a later day is not under From notes', (tester) async {
    await setUpTasks();
    await pumpSidebar(tester);

    expect(row(tester, 'all'), 'Today 6');
    expect(row(tester, 'done'), 'Done 0');
    expect(row(tester, note('Lisbon trip').id), 'Lisbon trip 3');
    expect(row(tester, 'no-note'), 'No note 1');
    expect(find.text('Renewal notes'), findsNothing);
    expect(find.text('All tasks'), findsNothing);
  });

  testWidgets('rows are 30 tall in 13 on 18 with no gap, From notes is a '
      '12 on 16 heading, and the credit reads 12 on 16 at 16 in', (
    tester,
  ) async {
    await setUpTasks();
    await pumpSidebar(tester);

    final today = find.byKey(const ValueKey('tasks-filter-all'));
    final done = find.byKey(const ValueKey('tasks-filter-done'));
    expect(tester.getSize(today).height, 30);
    expect(tester.getTopLeft(done).dy, tester.getBottomLeft(today).dy);
    final label = tester.widget<Text>(
      find.descendant(of: today, matching: find.text('Today')),
    );
    expect(label.style!.fontSize, 13);
    expect(label.style!.height! * 13, closeTo(18, 0.01));
    final heading = tester.widget<Text>(find.text('From notes'));
    expect(heading.style!.fontSize, 12);
    expect(heading.style!.height! * 12, closeTo(16, 0.01));
    final credit = find.text(
      'Based on Final Version Perfected by Mark Forster',
    );
    expect(tester.widget<Text>(credit).style!.fontSize, 12);
    expect(
      tester.getTopLeft(credit).dx -
          tester.getTopLeft(find.byType(TasksSidebar)).dx,
      16,
    );
    expect(
      tester.getTopLeft(today).dx -
          tester.getTopLeft(find.byType(TasksSidebar)).dx,
      8,
    );
  });

  testWidgets('the credit opens How Tasks works on a click or Enter, never '
      'under a passing pointer, and a second click, Esc or a click elsewhere '
      'puts it away', (tester) async {
    await setUpTasks();
    await pumpSidebar(tester);
    final credit = find.byKey(const ValueKey('tasks-method-line'));
    final card = find.byWidgetPredicate(
      (widget) => widget is HowTasksWorksCard && widget.floating,
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(credit));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(card, findsNothing, reason: 'resting on it opens nothing');

    await tester.tap(credit);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    await tester.tap(credit);
    await tester.pumpAndSettle();
    expect(card, findsNothing);

    await tester.tap(credit);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(card, findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget, reason: 'the keyboard stayed on the credit');
    await tester.tapAt(tester.getCenter(find.text('From notes')));
    await tester.pumpAndSettle();
    expect(card, findsNothing);

    await tester.tap(credit);
    await tester.pumpAndSettle();
    await tester.tap(credit);
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(
      await tester.sendKeyEvent(LogicalKeyboardKey.escape),
      isFalse,
      reason: 'with the card away, Esc goes on to Tasks (KAPY-330 L4)',
    );
  });

  testWidgets('the chosen list sits on the selected fill and the others on '
      'none', (tester) async {
    await setUpTasks();
    await pumpSidebar(tester);
    final palette = tester.element(find.byType(TasksSidebar)).palette;
    final today = find.byKey(const ValueKey('tasks-filter-all'));
    Color? fill(Finder row) =>
        (tester
                    .widget<Container>(
                      find
                          .descendant(of: row, matching: find.byType(Container))
                          .first,
                    )
                    .decoration
                as BoxDecoration?)
            ?.color;

    expect(fill(today), palette.desk.selected);
    expect(fill(find.byKey(const ValueKey('tasks-filter-done'))), isNull);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(
      location: tester.getCenter(
        find.byKey(const ValueKey('tasks-filter-done')),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      fill(find.byKey(const ValueKey('tasks-filter-done'))),
      palette.desk.hover,
    );
    expect(fill(today), palette.desk.selected);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(fill(find.byKey(const ValueKey('tasks-filter-done'))), isNull);
    expect(
      fill(find.byKey(ValueKey('tasks-filter-${note('Lisbon trip').id}'))),
      isNull,
    );
    expect(
      tester.renderObject(today),
      paints..rrect(color: palette.desk.selected),
    );
  });

  Color swatchColour(WidgetTester tester, Finder swatch) {
    final box = tester.widget<Container>(
      find.descendant(of: swatch, matching: find.byType(Container)),
    );
    return (box.decoration! as BoxDecoration).color!;
  }

  testWidgets('a note\'s marker takes its first tag\'s colour, and a note '
      'without one stays grey', (tester) async {
    await setUpTasks();
    await pumpSidebar(tester);
    final palette = tester.element(find.byType(TasksSidebar)).palette;

    Finder swatchIn(String title) => find.descendant(
      of: find.byKey(ValueKey('tasks-filter-${note(title).id}')),
      matching: find.byType(NoteSwatch),
    );
    expect(
      swatchColour(tester, swatchIn('Lisbon trip')),
      TagColour.sage.dot(palette),
    );
    expect(
      swatchColour(tester, swatchIn('Quote for the deck')),
      TagColour.mustard.dot(palette),
    );
    expect(
      swatchColour(tester, swatchIn('Call with Arjun')),
      palette.switchTrackOff,
    );
    expect(tester.getSize(swatchIn('Lisbon trip')), const Size.square(8));
  });

  testWidgets('the same colours mark the rows and the pair on the page; a row '
      'of a note with no colour shows its name alone', (tester) async {
    await setUpTasks();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: TagMarks(
            marksOf: marksOf,
            child: TasksScreen(
              prefs: prefs,
              controller: tasks,
              filter: const TaskFilter.all(),
              addFocus: focus,
              labelOf: (note) => note.title,
              onOpenNote: (_) {},
              onOpenDone: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tasks-more')));
    await tester.pumpAndSettle();
    final palette = tester.element(find.byType(TasksScreen)).palette;
    final colours = {
      for (final swatch in tester.widgetList<NoteSwatch>(
        find.byType(NoteSwatch),
      ))
        if (swatch.note case final note?)
          note.title: swatchColour(tester, find.byWidget(swatch)),
    };
    expect(colours['Lisbon trip'], TagColour.sage.dot(palette));
    expect(colours['Quote for the deck'], TagColour.mustard.dot(palette));
    final plain = [
      for (final words in [
        'Send the deck',
        'Renew the domain',
        'Renew the van insurance',
      ])
        ...find
            .ancestor(
              of: find.text(words),
              matching: find.byWidgetPredicate(
                (widget) => widget.runtimeType.toString() == '_TaskRow',
              ),
            )
            .evaluate(),
    ];
    expect(plain, isNotEmpty);
    for (final row in plain) {
      expect(
        find.descendant(
          of: find.byWidget(row.widget),
          matching: find.byType(NoteSwatch),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byWidget(row.widget),
          matching: find.textContaining(
            RegExp('Call with Arjun|Renewal notes'),
          ),
        ),
        findsOneWidget,
      );
    }
    await tester.pump(const Duration(seconds: 3));
  });
  for (final coloured in [false, true]) {
    testWidgets(
      'on "Which is more important?" a note '
      '${coloured ? 'with a colour has its swatch before its name' : 'without a colour starts its name flush with the task'}',
      (tester) async {
        await setUpTasks();
        final focus = FocusNode();
        addTearDown(focus.dispose);
        await tester.binding.setSurfaceSize(const Size(900, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: TagMarks(
                marksOf: (_) => coloured
                    ? const [(name: 'Travel', colour: TagColour.sage)]
                    : const [(name: 'Travel', colour: null)],
                child: TasksScreen(
                  prefs: prefs,
                  controller: tasks,
                  filter: const TaskFilter.all(),
                  addFocus: focus,
                  labelOf: (note) => note.title,
                  onOpenNote: (_) {},
                  onOpenDone: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        var named = 0;
        for (final side in ['left', 'right']) {
          final card = find.byKey(ValueKey('tasks-pair-$side'));
          expect(card, findsOneWidget);
          final swatch = find.descendant(
            of: card,
            matching: find.byType(NoteSwatch),
          );
          final meta = tester.widget<TaskCardMeta>(
            find.descendant(of: card, matching: find.byType(TaskCardMeta)),
          );
          // Which two tasks the pair shows is up to the order they were
          // stamped in, and a task in Tasks' own note has no name to show.
          if (meta.label == null) {
            expect(swatch, findsNothing);
            continue;
          }
          named++;
          expect(swatch, coloured ? findsOneWidget : findsNothing);
          final words = tester.getRect(
            find.descendant(of: card, matching: find.text(meta.item.words)),
          );
          final name = tester.getRect(
            find.descendant(
              of: find.descendant(
                of: card,
                matching: find.byType(TaskCardMeta),
              ),
              matching: find.textContaining(meta.label!),
            ),
          );
          if (coloured) {
            expect(name.left, greaterThan(words.left + 8));
          } else {
            expect(name.left, words.left, reason: 'a gap before the name');
          }
        }
        expect(named, greaterThan(0));
        await tester.pump(const Duration(seconds: 3));
      },
    );
  }
  for (final phone in [false, true]) {
    testWidgets("a note's own list leaves the note's name off its rows"
        "${phone ? ' on a phone' : ''}", (tester) async {
      await setUpTasks();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.binding.setSurfaceSize(const Size(900, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: TasksScreen(
              prefs: prefs,
              controller: tasks,
              filter: TaskFilter.note(note('Lisbon trip').id),
              phone: phone,
              addFocus: focus,
              labelOf: (note) => note.title,
              onOpenNote: (_) {},
              onOpenDone: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder rowOf(String words) => find.ancestor(
        of: find.text(words),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget.runtimeType.toString() ==
              (phone ? '_PhoneTaskRow' : '_TaskRow'),
        ),
      );
      final rows = [
        for (final words in [
          'Ask Ana which Sintra palace to skip',
          'Renew passport before the trip',
          'Book the Sintra train tickets',
        ])
          if (rowOf(words).evaluate().isNotEmpty) rowOf(words),
      ];
      expect(rows, isNotEmpty);
      for (final row in rows) {
        expect(
          find.descendant(of: row, matching: find.text('Lisbon trip')),
          findsNothing,
        );
        expect(
          find.descendant(of: row, matching: find.text('No note')),
          findsNothing,
        );
      }
      await tester.pump(const Duration(seconds: 3));
    });
  }
}
