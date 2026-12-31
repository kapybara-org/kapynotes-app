import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/checklist_pie.dart';
import 'package:kapy_notes/ui/keycap.dart';
import 'package:kapy_notes/ui/note_day_scope.dart';
import 'package:kapy_notes/ui/reminders/when_picker.dart' show WhenPicker;
import 'package:kapy_notes/ui/sidebar.dart' show SidebarSearchField;
import 'package:kapy_notes/ui/tasks/task_choice.dart';
import 'package:kapy_notes/ui/tasks/task_choice_cards.dart';
import 'package:kapy_notes/ui/tasks/task_sheet.dart';
import 'package:kapy_notes/ui/tasks/task_marks.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:kapy_notes/ui/tasks/tasks_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'support/haptics.dart';
import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'tasks-screen-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  late DateTime clock;
  late NotesStore notes;
  late TaskLibrary library;
  late TasksController tasks;
  late LayoutPrefs prefs;
  late FocusNode addFocus;

  Future<void> pumpScreen(
    WidgetTester tester, {
    TaskFilter filter = const TaskFilter.all(),
    ThemeData? theme,
    bool phone = false,
    ValueChanged<String>? onOpenNote,
    ValueChanged<TaskItem>? onOpenTask,
    VoidCallback? onOpenDone,
    ValueChanged<TaskFilter>? onFilter,
    NoteDayStore? days,
    double textScale = 1,
    Size? size,
    Widget? above,
  }) async {
    await tester.binding.setSurfaceSize(
      size ?? (phone ? const Size(393, 852) : const Size(900, 1000)),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final screen = withNoteDays(
      days,
      TasksScreen(
        prefs: prefs,
        controller: tasks,
        filter: filter,
        addFocus: addFocus,
        labelOf: (note) => note.title,
        onOpenNote: onOpenNote ?? (_) {},
        onOpenTask: onOpenTask,
        onOpenDone: onOpenDone ?? () {},
        onFilter: onFilter,
        newTaskShortcut: '⌘N',
        phone: phone,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? KapyTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: above == null
              ? screen
              : Column(
                  children: [
                    above,
                    Expanded(child: screen),
                  ],
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));

  Future<void> setUpTasks(
    WidgetTester tester,
    String body, {
    DateTime? at,
    bool editable = true,
  }) async {
    clock = at ?? DateTime(2026, 11, 17, 9);
    final store = _MemoryStore();
    prefs = LayoutPrefs(store)..load();
    notes = NotesStore(store);
    library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: tick,
    );
    await notes.load();
    await library.load();
    notes.create(body: body);
    tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: (_) => editable,
      now: tick,
    );
    await tasks.reconcileNow();
    addFocus = FocusNode();
    addTearDown(() {
      addFocus.dispose();
      tasks.dispose();
      library.dispose();
    });
  }

  Finder box(String words) => find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        w.properties.checked != null &&
        w.properties.label == words,
  );

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
  }

  TaskItem item(String words) =>
      tasks.read().open.firstWhere((item) => item.words == words);

  Finder inPair(String key, String text) => find.descendant(
    of: find.byKey(ValueKey('tasks-pair-$key')),
    matching: find.text(text),
  );

  Future<void> hoverOn(WidgetTester tester, Finder target) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(target));
    await tester.pump();
  }

  const errands =
      'Errands\n☐ Send the report\n☐ Book flights\n☐ Call the garage\n'
      '☐ Pay the rent';

  group('search, the filter and Later (M13, M13a, D09)', () {
    Future<void> addNotes(List<String> bodies) async {
      for (final body in bodies) {
        notes.create(body: body);
      }
      await tasks.reconcileNow();
    }

    Future<NoteDayStore> waitingFor(String title, DateTime day) async {
      final days = NoteDayStore(_MemoryStore(), now: () => clock);
      await days.load();
      days.setDay(notes.allNotes.firstWhere((n) => n.title == title).id, day);
      return days;
    }

    Finder phoneRow(String words) =>
        find.byKey(ValueKey('phone-task-${item(words).id}'));

    testWidgets('a phone has no search over the page: the ask bar finds '
        'tasks (KAP-1000)', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, phone: true, onFilter: (_) {});
      expect(find.byKey(const ValueKey('tasks-search-field')), findsNothing);
      expect(find.byType(SidebarSearchField), findsNothing);
      expect(find.byKey(const ValueKey('tasks-filter-chip')), findsNothing);
      await settle(tester);
    });

    testWidgets('a desktop has no Filtered chip over the page', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(
        tester,
        filter: TaskFilter.note(item('Pay the rent').note.id),
        onFilter: (_) {},
      );
      expect(find.byKey(const ValueKey('tasks-filter-chip')), findsNothing);
      await settle(tester);
    });

    testWidgets('Find a task (KAP-1090): every word in a task, its '
        'description or its note name; open ones in list order, then Later '
        'with its day, then Done; esc puts the page back', (tester) async {
      await setUpTasks(tester, errands);
      await addNotes([
        'Lisbon trip\n☐ Book the Sintra train\n☐ Pack adapters',
        'Garage\n☐ Ask about the brakes\n  call them before noon',
      ]);
      final days = await waitingFor('Lisbon trip', DateTime(2026, 11, 20));
      await tester.runAsync(
        () => tasks.setDone(item('Call the garage'), done: true),
      );
      await pumpScreen(tester, days: days);
      final screen = tester.state<TasksScreenState>(find.byType(TasksScreen));
      screen.openFind();
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('tasks-find-field'));
      expect(
        tester.widget<TextField>(field).decoration?.hintText,
        'Find a task…',
      );
      expect(find.byKey(const ValueKey('tasks-add-row')), findsNothing);

      await tester.enterText(field, 'the');
      await tester.pump();
      double y(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(find.text('Book flights'), findsNothing);
      expect(find.text('Send the report'), findsOneWidget);
      expect(y('Send the report'), lessThan(y('Ask about the brakes')));
      expect(y('Ask about the brakes'), lessThan(y('Later')));
      expect(y('Later'), lessThan(y('Book the Sintra train')));
      expect(y('Book the Sintra train'), lessThan(y('Done')));
      expect(y('Done'), lessThan(y('Call the garage')));

      await tester.enterText(field, 'lisbon pack');
      await tester.pump();
      expect(find.text('Pack adapters'), findsOneWidget);
      expect(find.text('Book the Sintra train'), findsNothing);

      await tester.enterText(field, 'noon');
      await tester.pump();
      await hoverOn(tester, find.text('Ask about the brakes'));
      await tester.tap(
        find.byKey(ValueKey('task-do-now-${item('Ask about the brakes').id}')),
      );
      await settle(tester);
      expect(field, findsNothing);
      expect(
        (tasks.choiceIn(null).stage as DoNowStage).item.words,
        'Ask about the brakes',
      );

      screen.openFind();
      await tester.pumpAndSettle();
      await tester.enterText(field, 'report');
      await tester.pump();
      await tester.tap(box('Send the report'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(tester);
      expect(find.text('Send the report'), findsOneWidget);
      expect(
        tasks.read().done.any((i) => i.words == 'Send the report'),
        isTrue,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(field, findsNothing);
      expect(find.byKey(const ValueKey('tasks-add-row')), findsOneWidget);
    });

    testWidgets('Find a task with nothing found says so and offers to add the '
        'words as a task', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);
      tester.state<TasksScreenState>(find.byType(TasksScreen)).openFind();
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tasks-find-field')),
        'Renew passport',
      );
      await tester.pump();
      expect(find.text('No tasks match “Renew passport”'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tasks-find-add')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(tester);
      expect(find.byKey(const ValueKey('tasks-find-field')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tasks-just-added')),
          matching: find.text('Renew passport'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a phone gets the same results, from Search\'s "Show all N in '
        'Tasks"', (tester) async {
      await setUpTasks(tester, errands);
      await addNotes(['Lisbon trip\n☐ Book the Sintra train\n☐ Pack adapters']);
      await pumpScreen(tester, phone: true, onFilter: (_) {});
      tasks.requestFind('book');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tasks-find-results')), findsOneWidget);
      expect(phoneRow('Book flights'), findsOneWidget);
      expect(phoneRow('Book the Sintra train'), findsOneWidget);
      expect(phoneRow('Pay the rent'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('tasks-find-close')));
      await settle(tester);
      expect(phoneRow('Pay the rent'), findsOneWidget);
    });

    for (final phone in [true, false]) {
      testWidgets('a ${phone ? 'phone' : 'desktop'} Tasks only 30 pt wide '
          'lays out without an error', (tester) async {
        await setUpTasks(tester, errands);
        await pumpScreen(
          tester,
          phone: phone,
          onFilter: (_) {},
          size: const Size(30, 600),
        );
        expect(tester.takeException(), isNull);
        await settle(tester);
      });
    }

    testWidgets('the filter offers Today, Done and each note with its count, '
        'ticks the one showing, and narrows to the one picked', (tester) async {
      await setUpTasks(tester, errands);
      await addNotes([
        'Lisbon trip\n☐ Book the Sintra train\n☐ Pack adapters',
        'Tasks\n☐ Call Arjun',
      ]);
      final picked = <TaskFilter>[];
      await pumpScreen(tester, phone: true, onFilter: picked.add);
      tester.state<TasksScreenState>(find.byType(TasksScreen)).openFilters();
      await settle(tester);

      String row(String key) => [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byKey(ValueKey('tasks-filter-menu-$key')),
            matching: find.byType(Text),
          ),
        ))
          text.data!,
      ].join(' ');
      final lisbon = item('Pack adapters').note.id;
      final errandsNote = item('Pay the rent').note.id;
      expect(row('all'), 'Today 7');
      expect(row('done'), 'Done 0');
      expect(row(errandsNote), 'Errands 4');
      expect(row(lisbon), 'Lisbon trip 2');
      expect(row('no-note'), 'No note 1');
      expect(
        tester
            .getSize(find.byKey(const ValueKey('tasks-filter-menu-all')))
            .height,
        greaterThanOrEqualTo(44),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tasks-filter-menu-all')),
          matching: find.byType(KapyIcon),
        ),
        findsNWidgets(2),
        reason: 'Today\'s mark and its tick',
      );

      await tester.tap(find.byKey(ValueKey('tasks-filter-menu-$lisbon')));
      await settle(tester);
      expect(picked, [TaskFilter.note(lisbon)]);

      await pumpScreen(
        tester,
        phone: true,
        filter: TaskFilter.note(lisbon),
        onFilter: picked.add,
      );
      expect(phoneRow('Pay the rent'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('tasks-filter-chip-open')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-filter-menu-done')));
      await settle(tester);
      expect(picked.last, const TaskFilter.done());
    });

    testWidgets('Later counts the tasks whose note waits for its day, names '
        'the soonest day, and opens that note', (tester) async {
      await setUpTasks(tester, errands);
      await addNotes(['Renewal notes\n☐ Renew the domain\n☐ Renew the van']);
      final days = await waitingFor('Renewal notes', DateTime(2026, 11, 20));
      final opened = <String>[];
      await pumpScreen(tester, days: days, onOpenNote: opened.add);

      expect(find.text('Later'), findsOneWidget);
      expect(find.text('2 tasks wait for their day'), findsOneWidget);
      expect(find.text('Fri 20'), findsOneWidget);
      expect(find.text('Renew the domain'), findsNothing);
      expect(
        tester.getSize(find.byKey(const ValueKey('tasks-later'))).height,
        36,
      );
      await tester.tap(find.byKey(const ValueKey('tasks-later')));
      await settle(tester);
      expect(opened, [item('Renew the domain').note.id]);
    });

    testWidgets('a phone\'s Later is a 44 pt row', (tester) async {
      await setUpTasks(tester, errands);
      await addNotes(['Renewal notes\n☐ Renew the domain']);
      final days = await waitingFor('Renewal notes', DateTime(2026, 11, 20));
      await pumpScreen(tester, phone: true, days: days);
      final later = find.byKey(const ValueKey('tasks-later'));
      await tester.ensureVisible(later);
      expect(find.text('1 task waits for its day'), findsOneWidget);
      expect(tester.getSize(later).height, 44);
      await settle(tester);
    });

    testWidgets('Later with two waiting notes names the soonest day and '
        'opens the soonest note', (tester) async {
      await setUpTasks(tester, errands);
      await addNotes([
        'Renewal notes\n☐ Renew the domain',
        'Garden\n☐ Plant the bulbs',
      ]);
      final days = await waitingFor('Renewal notes', DateTime(2026, 11, 24));
      days.setDay(
        notes.allNotes.firstWhere((n) => n.title == 'Garden').id,
        DateTime(2026, 11, 20),
      );
      final opened = <String>[];
      await pumpScreen(tester, days: days, onOpenNote: opened.add);
      expect(find.text('2 tasks wait for their day'), findsOneWidget);
      expect(find.text('Fri 20'), findsOneWidget);
      expect(find.text('Tue 24'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('tasks-later')));
      await settle(tester);
      expect(opened, [item('Plant the bulbs').note.id]);
    });

    testWidgets('a screen reader hears Later open a note nobody named by its '
        'first words', (tester) async {
      final semantics = tester.ensureSemantics();
      await setUpTasks(tester, errands);
      await addNotes(['${Note.untitled}\nRenewal notes\n☐ Renew the domain']);
      final days = await waitingFor(Note.untitled, DateTime(2026, 11, 20));
      await pumpScreen(tester, days: days);
      final later = find.byKey(const ValueKey('tasks-later'));
      await tester.ensureVisible(later);
      await settle(tester);
      expect(
        tester.getSemantics(later).hintOverrides?.onTapHint,
        'Open Renewal notes',
      );
      semantics.dispose();
    });

    for (final (platform, phone) in [
      (TargetPlatform.macOS, false),
      (TargetPlatform.windows, false),
      (TargetPlatform.iOS, true),
      (TargetPlatform.android, true),
    ]) {
      testWidgets('on ${platform.name} a screen reader opens the soonest note '
          'from Later as a tap does (KAP-365)', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        final semantics = tester.ensureSemantics();
        await setUpTasks(tester, errands);
        await addNotes(['Renewal notes\n☐ Renew the domain\n☐ Renew the van']);
        final days = await waitingFor('Renewal notes', DateTime(2026, 11, 20));
        final opened = <String>[];
        await pumpScreen(
          tester,
          phone: phone,
          days: days,
          onOpenNote: opened.add,
        );
        final later = find.byKey(const ValueKey('tasks-later'));
        await tester.ensureVisible(later);
        await settle(tester);
        final node = tester.getSemantics(later);
        expect(
          node,
          isSemantics(
            label: '2 tasks wait for their day, the first on Fri 20',
            isButton: true,
            hasTapAction: true,
          ),
        );
        expect(node.hintOverrides?.onTapHint, 'Open Renewal notes');
        tester.semantics.tap(
          find.semantics.byPredicate((each) => each.id == node.id),
        );
        await settle(tester);
        expect(opened, [item('Renew the domain').note.id]);
        semantics.dispose();
      });
    }

    testWidgets("every task's box is one circle, open or ticked on the page "
        'and ticked in the Done view: 20 px on a phone, as its board draws '
        'it, and 16 px on the desktop', (tester) async {
      await setUpTasks(tester, errands);
      await tester.runAsync(
        () => tasks.setDone(item('Pay the rent'), done: true),
      );
      for (final phone in [true, false]) {
        for (final (filter, done) in [
          (const TaskFilter.all(), {false, true}),
          (const TaskFilter.done(), {true}),
        ]) {
          await pumpScreen(
            tester,
            phone: phone,
            filter: filter,
            onFilter: (_) {},
          );
          final ticks = find.byType(TaskTick).evaluate();
          final reason = 'phone: $phone, filter: $filter';
          expect(
            {for (final tick in ticks) (tick.widget as TaskTick).done},
            done,
            reason: reason,
          );
          for (final tick in ticks) {
            expect(tick.size, Size.square(phone ? 20 : 16), reason: reason);
          }
        }
      }
    });

    testWidgets('while a filter is on, a Filtered chip names it, opens the '
        'filters, and its × clears it', (tester) async {
      await setUpTasks(tester, errands);
      final chip = find.byKey(const ValueKey('tasks-filter-chip'));
      final picked = <TaskFilter>[];
      await pumpScreen(tester, phone: true, onFilter: picked.add);
      expect(chip, findsNothing);
      await pumpScreen(
        tester,
        phone: true,
        filter: const TaskFilter.done(),
        onFilter: picked.add,
      );
      expect(chip, findsOneWidget);
      expect(find.text('Filtered: Done'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tasks-filter-chip-open')));
      await settle(tester);
      expect(
        find.byKey(const ValueKey('tasks-filter-menu-all')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('tasks-filter-menu-all')));
      await settle(tester);
      expect(picked, [const TaskFilter.all()]);
      await tester.tap(find.byKey(const ValueKey('tasks-filter-chip-clear')));
      await settle(tester);
      expect(picked.last, const TaskFilter.all());
    });

    testWidgets('a phone marks each pick in Up next with its dot, and the '
        'tasks after them with none', (tester) async {
      await setUpTasks(tester, '$errands\n☐ Water the plants\n☐ Fix the bike');
      await pumpScreen(tester, phone: true);
      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-start')));
      await settle(tester);
      final choice = tasks.choiceIn(null);
      expect(choice.upNext, hasLength(2));
      Finder dotIn(TaskItem task) => find.descendant(
        of: find.byKey(ValueKey('phone-task-${task.id}')),
        matching: find.byKey(const ValueKey('task-row-picked')),
      );
      for (final pick in choice.upNext) {
        expect(dotIn(pick), findsOneWidget);
      }
      for (final other in choice.rest) {
        expect(dotIn(other), findsNothing);
      }
      expect(
        tester.getTopLeft(phoneRow(choice.rest.first.words)).dy,
        greaterThan(tester.getTopLeft(phoneRow(choice.upNext.last.words)).dy),
        reason: 'the picks come first',
      );
    });
  });

  group('the pair', () {
    testWidgets(
      'with nothing chosen: the first task on the list against the '
      'next with "or" between, the count, Stop choosing, and the rest below',
      (tester) async {
        await setUpTasks(tester, errands);
        await pumpScreen(tester);

        expect(find.text('Which is more important?'), findsOneWidget);
        expect(inPair('left', 'First on your list'), findsOneWidget);
        expect(inPair('left', 'Send the report'), findsOneWidget);
        expect(inPair('left', 'Pick'), findsOneWidget);
        expect(inPair('right', 'Next on your list'), findsOneWidget);
        expect(inPair('right', 'Book flights'), findsOneWidget);
        expect(inPair('right', 'Pick'), findsOneWidget);
        expect(find.text('or'), findsOneWidget);
        expect(find.text('2 of 4 seen'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('tasks-pair-explain')),
          findsOneWidget,
        );
        expect(
          find.text('Nothing comes off your list.'),
          findsOneWidget,
          reason: 'Up next has nothing in it until the first pick',
        );
        expect(find.text('Stop choosing'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Stop choosing and start Send the report'),
          findsOneWidget,
        );
        expect(find.text('↵'), findsOneWidget);
        expect(find.text('esc'), findsNothing);
        expect(
          find.text('Up next'),
          findsOneWidget,
          reason: 'it heads what comes next, picked or not',
        );
        expect(find.byKey(const ValueKey('task-row-picked')), findsNothing);
        expect(box('Call the garage'), findsOneWidget);
        expect(box('Send the report'), findsNothing);
        expect(find.text('←'), findsOneWidget);
        expect(find.text('→'), findsOneWidget);
        await settle(tester);
      },
    );

    testWidgets('a click on the left keeps your choice; a click on the right '
        'makes it your choice and the old one waits in Up next', (
      tester,
    ) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);

      await tester.tap(find.byKey(const ValueKey('tasks-pair-left')));
      await settle(tester);
      expect(inPair('left', 'Most important so far'), findsOneWidget);
      expect(inPair('right', 'Call the garage'), findsOneWidget);
      expect(find.text('3 of 4 seen'), findsOneWidget);
      expect(
        find.text(
          'Nothing comes off your list. Earlier picks wait in Up next.',
        ),
        findsOneWidget,
      );
      expect(box('Book flights'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await settle(tester);
      expect(inPair('left', 'Call the garage'), findsOneWidget);
      expect(inPair('right', 'Pay the rent'), findsOneWidget);
      expect(find.text('Up next'), findsOneWidget);
      expect(box('Send the report'), findsOneWidget);
      expect(
        tester.getTopLeft(box('Send the report')).dy,
        lessThan(tester.getTopLeft(box('Book flights')).dy),
      );
      await settle(tester);
    });

    testWidgets('the keys: ← keeps, → takes, ↵ starts with your choice', (
      tester,
    ) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);
      final screen = tester.state<TasksScreenState>(find.byType(TasksScreen));
      expect(screen.takeNext(), isTrue);
      await settle(tester);
      expect(inPair('left', 'Book flights'), findsOneWidget);
      tasks.chooseAgain();
      await settle(tester);

      expect(screen.keepChoice(), isTrue);
      await settle(tester);
      expect(inPair('right', 'Call the garage'), findsOneWidget);
      expect(screen.startEarly(), isTrue);
      await settle(tester);
      expect(find.byKey(const ValueKey('tasks-do-now')), findsOneWidget);
      expect(item('Send the report').doNow, isTrue);
      expect(screen.keepChoice(), isFalse);
      expect(screen.takeNext(), isFalse);
      expect(screen.startEarly(), isFalse);
      await settle(tester);
    });

    testWidgets('on the last pair Stop choosing stays, the count says Last '
        'one and the foot says the pick becomes Do now', (tester) async {
      final semantics = tester.ensureSemantics();
      await setUpTasks(tester, 'Errands\n☐ One\n☐ Two');
      await pumpScreen(tester);
      expect(find.text('Stop choosing'), findsOneWidget);
      expect(find.semantics.byLabel('Stop choosing and start One'), findsOne);
      expect(
        find.text('Nothing comes off your list. Your pick becomes Do now.'),
        findsOneWidget,
      );
      expect(find.text('Last one'), findsOneWidget);
      expect(find.semantics.byLabel(RegExp(' seen')), findsNothing);
      expect(find.semantics.byLabel(RegExp('Last one')), findsOne);
      semantics.dispose();

      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await settle(tester);
      expect(find.byKey(const ValueKey('tasks-do-now')), findsOneWidget);
      expect(item('Two').doNow, isTrue);
      expect(find.text('Up next'), findsOneWidget);
      await settle(tester);
    });

    testWidgets(
      'Stop choosing is one semibold line in ink, under the foot on a '
      'desktop with ↵ and beside it on a phone as a 44 pt target; screen '
      'readers hear the whole task it starts',
      (tester) async {
        await setUpTasks(
          tester,
          'Errands\n☐ Ask Ana which Sintra palace to skip\n☐ B\n☐ C',
        );
        tester.view.physicalSize =
            const Size(1200, 1000) * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        for (final phone in [false, true]) {
          await pumpScreen(tester, phone: phone);
          final start = find.byKey(const ValueKey('tasks-start'));
          final label = find.descendant(
            of: start,
            matching: find.text('Stop choosing'),
          );
          final reason = 'phone: $phone';
          expect(label, findsOneWidget, reason: reason);
          expect(
            find.bySemanticsLabel(
              'Stop choosing and start Ask Ana which Sintra palace to skip',
            ),
            findsOneWidget,
            reason: reason,
          );
          expect(
            tester.widget<Text>(label).style!.color,
            TaskInk.of(tester.element(label)).text,
            reason: reason,
          );
          expect(tester.getSize(label).height, phone ? 18 : 16, reason: reason);
          expect(tester.getSize(start).height, phone ? 44 : 28, reason: reason);
          if (phone) {
            expect(
              tester.getRect(start).right,
              tester
                  .getRect(find.byKey(const ValueKey('tasks-pair-right')))
                  .right,
              reason: 'beside the foot, at the pair\'s right edge',
            );
            expect(
              tester.getCenter(start).dy,
              moreOrLessEquals(
                tester.getCenter(find.textContaining('Nothing comes off')).dy,
                epsilon: 1,
              ),
            );
          } else {
            expect(
              tester.getTopLeft(label).dx,
              tester.getTopLeft(find.textContaining('Nothing comes off')).dx,
              reason: reason,
            );
          }
          expect(
            find.descendant(of: start, matching: find.text('↵')),
            phone ? findsNothing : findsOneWidget,
            reason: reason,
          );
        }
        await settle(tester);
      },
    );

    testWidgets('on a phone Pick stands beside the task, at the card\'s '
        'middle; past 1.3x text it goes under it, so the words keep the '
        'card\'s width', (tester) async {
      await setUpTasks(tester, errands);
      for (final (scale, beside) in [(1.0, true), (1.3, true), (2.0, false)]) {
        await pumpScreen(tester, phone: true, textScale: scale);
        final card = find.byKey(const ValueKey('tasks-pair-left'));
        final pick = find.descendant(of: card, matching: find.text('Pick'));
        final words = find
            .descendant(of: card, matching: find.byType(Text))
            .at(1);
        final reason = 'at ${scale}x';
        if (beside) {
          expect(
            tester.getRect(pick).left,
            greaterThan(tester.getRect(words).right),
            reason: reason,
          );
          expect(
            tester.getCenter(pick).dy,
            moreOrLessEquals(tester.getCenter(card).dy, epsilon: 2),
            reason: reason,
          );
        } else {
          expect(
            tester.getRect(pick).top,
            greaterThan(tester.getRect(words).bottom),
            reason: reason,
          );
        }
      }
      await settle(tester);
    });

    for (final theme in [KapyTheme.light(), KapyTheme.dark()]) {
      testWidgets('${theme.brightness.name}: the "seen" ring is drawn whole in '
          'its wedge\'s ink, so it stands out on the grey panel, and Pick '
          'wears the "No note" pill\'s fill, so it shows on its card', (
        tester,
      ) async {
        await setUpTasks(tester, errands);
        for (final phone in [false, true]) {
          await pumpScreen(tester, phone: phone, theme: theme);
          final pie = find.descendant(
            of: find.byKey(const ValueKey('tasks-pair')),
            matching: find.byType(ChecklistPie),
          );
          final ink = TaskInk.of(tester.element(pie.last));
          expect(
            tester.renderObject(
              find.descendant(of: pie.last, matching: find.byType(CustomPaint)),
            ),
            paints..circle(
              color: ink.quiet,
              strokeWidth: 1.5,
              style: PaintingStyle.stroke,
            ),
            reason: 'phone: $phone',
          );
          final pick = tester.widget<Container>(
            find
                .ancestor(
                  of: find.descendant(
                    of: find.byKey(const ValueKey('tasks-pair-left')),
                    matching: find.text('Pick'),
                  ),
                  matching: find.byType(Container),
                )
                .first,
          );
          final fill = (pick.decoration! as BoxDecoration).color!;
          expect(fill, ink.fill, reason: 'phone: $phone');
          double contrast(Color a, Color b) {
            final x = a.computeLuminance(), y = b.computeLuminance();
            return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
          }

          expect(
            contrast(fill, ink.card),
            greaterThanOrEqualTo(1.1),
            reason: 'Pick stands off its card, phone: $phone',
          );
        }
        await settle(tester);
      });
    }

    testWidgets('in a narrow, low window the pair gets tighter: Stop choosing '
        'beside the foot, and at 1.5x text the sentence under the heading '
        'goes first', (tester) async {
      await setUpTasks(tester, errands);
      for (final scale in [1.0, 1.5]) {
        await pumpScreen(tester, size: const Size(400, 720), textScale: scale);
        final reason = 'at ${scale}x';
        expect(
          tester.getCenter(find.byKey(const ValueKey('tasks-start'))).dy,
          moreOrLessEquals(
            tester.getCenter(find.textContaining('Nothing comes off')).dy,
            epsilon: 12 * scale,
          ),
          reason: reason,
        );
        expect(
          find.byKey(const ValueKey('tasks-pair-explain')),
          scale == 1 ? findsOneWidget : findsNothing,
          reason: reason,
        );
        final words = tester.getRect(
          find.descendant(
            of: find.byKey(const ValueKey('tasks-pair-left')),
            matching: find.text('First on your list'),
          ),
        );
        final card = tester.getRect(
          find.byKey(const ValueKey('tasks-pair-left')),
        );
        expect(words.top - card.top, lessThan(14 * scale), reason: reason);
      }
      await settle(tester);
    });

    testWidgets('every round\'s first pair says how choosing works until a '
        'pick', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);
      const line =
          'Tasks shows two at a time. Pick the more important one. The most '
          'important becomes Do now.';
      expect(find.text(line), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tasks-pair-left')));
      await settle(tester);
      expect(find.text(line), findsNothing);

      tasks.chooseAgain();
      await pumpScreen(tester);
      expect(inPair('left', 'First on your list'), findsOneWidget);
      expect(find.text(line), findsOneWidget);
      await settle(tester);
    });

    testWidgets(
      'hovering or focusing Stop choosing outlines the task it starts, and ↵ '
      'on it starts that task',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await setUpTasks(tester, errands);
        await pumpScreen(tester);
        final ink = TaskInk.of(tester.element(find.byType(TasksScreen)));
        final line = tester.element(find.byType(TasksScreen)).palette.desk.line;
        Color edgeOf(String side) {
          final box = tester.widget<Container>(
            find
                .descendant(
                  of: find.byKey(ValueKey('tasks-pair-$side')),
                  matching: find.byType(Container),
                )
                .first,
          );
          return ((box.decoration! as BoxDecoration).border! as Border)
              .top
              .color;
        }

        final start = find.byKey(const ValueKey('tasks-start'));
        expect(edgeOf('left'), line);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(start));
        await tester.pump();
        expect(edgeOf('left'), ink.mark);
        expect(edgeOf('right'), line);
        await mouse.moveTo(Offset.zero);
        await tester.pump();
        expect(edgeOf('left'), line);

        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        addTearDown(
          () => FocusManager.instance.highlightStrategy =
              FocusHighlightStrategy.automatic,
        );
        Focus.of(
          tester.element(
            find.descendant(of: start, matching: find.byType(GestureDetector)),
          ),
        ).requestFocus();
        // Focus lands in a microtask, so the outline it asks for paints on the
        // frame after.
        await tester.pump();
        await tester.pump();
        expect(edgeOf('left'), ink.mark);
        expect(edgeOf('right'), line);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(tester);
        expect(find.byKey(const ValueKey('tasks-do-now')), findsOneWidget);
        expect(item('Send the report').doNow, isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets('screen readers hear what each card is and what a tap does', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await setUpTasks(tester, errands);
      await pumpScreen(tester);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('tasks-pair-left'))),
        matchesSemantics(
          label: 'First on your list: Send the report',
          hint: 'Pick',
          isButton: true,
          hasTapAction: true,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('tasks-pair-left')));
      await settle(tester);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('tasks-pair-right'))),
        matchesSemantics(
          label: 'Next on your list: Call the garage',
          hint: 'Pick',
          isButton: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
      await settle(tester);
    });
  });

  group('Do now', () {
    testWidgets('Done ticks it in its note; with nothing new, the first task '
        'in Up next is Do now', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ One\n☐ Two\n☐ Three');
      final open = tasks.read().open;
      tasks.dot(open[0]);
      tasks.doNow(open[1]);
      await pumpScreen(tester);
      expect(find.text('Do now'), findsOneWidget);
      expect(find.text('⌘↵'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tasks-done')));
      await settle(tester);
      expect(notes.notes.single.body, 'Errands\n☐ One\n☑ Two\n☐ Three');
      expect(item('One').doNow, isTrue);
      expect(find.text('Three'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('on a note shared to view only, Do now shows no Done and ⌘↵ '
        'leaves the task to do', (tester) async {
      await setUpTasks(tester, errands, editable: false);
      final first = tasks.read().open.first;
      tasks.doNow(first);
      await pumpScreen(tester);
      expect(find.byKey(const ValueKey('tasks-do-now')), findsOneWidget);
      expect(find.byKey(const ValueKey('tasks-done')), findsNothing);
      expect(find.text('⌘↵'), findsNothing);

      tester.state<TasksScreenState>(find.byType(TasksScreen)).completeDoNow();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(tester);
      expect(notes.notes.single.body, errands);
      expect(tasks.read().done, isEmpty);
      expect(item('Send the report').doNow, isTrue);
      expect(tasks.justDone, isNull);
      await settle(tester);
    });

    testWidgets('after Done, a task added since you chose comes back as a '
        'pair, under a line saying what was done', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ One\n☐ Two\n☐ Three');
      final open = tasks.read().open;
      tasks.dot(open[0]);
      tasks.doNow(open[1]);
      await pumpScreen(tester);
      await tester.runAsync(() => tasks.add('Four', noteId: open[0].note.id));
      await tester.pump();

      tester.state<TasksScreenState>(find.byType(TasksScreen)).completeDoNow();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(tester);
      expect(find.text('Two is done.'), findsOneWidget);
      expect(inPair('left', 'Most important so far'), findsOneWidget);
      expect(inPair('left', 'One'), findsOneWidget);
      expect(inPair('right', 'New since you started'), findsOneWidget);
      expect(find.text('Last one'), findsOneWidget);
      expect(inPair('right', 'Four'), findsOneWidget);
      expect(find.textContaining('added 9:'), findsOneWidget);
      await settle(tester);
    });

    for (final phone in [false, true]) {
      testWidgets("Do now shows the task's time and day in its row's words "
          '(${phone ? 'phone' : 'computer'}, KAP-1091)', (tester) async {
        await setUpTasks(tester, 'Errands\n☐ One\n☐ Two\n☐ Three');
        void timeBoth(DateTime day, int hour) {
          for (final words in ['One', 'Two']) {
            tasks.setWhen(
              item(words),
              TaskTime(day, hour * 60, alert: false),
              repeat: null,
            );
          }
        }

        timeBoth(DateTime(2026, 11, 17), 18);
        tasks.doNow(item('One'));
        await pumpScreen(tester, phone: phone, size: const Size(900, 900));
        Finder cardTime() => find.descendant(
          of: find.byKey(const ValueKey('tasks-do-now')),
          matching: find.byKey(const ValueKey('task-card-time')),
        );
        String rowTime() => tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(ValueKey(item('Two').id)),
                matching: find.byKey(const ValueKey('task-time')),
              ),
            )
            .data!
            .replaceFirst('·  ', '');
        final palette = tester.element(find.byType(TasksScreen)).palette;
        expect(rowTime(), '18:00');
        expect(tester.widget<Text>(cardTime()).data, '·  18:00');
        expect(
          tester.widget<Text>(cardTime()).style!.color,
          isNot(palette.desk.overdue),
        );

        timeBoth(DateTime(2026, 11, 13), 8);
        await settle(tester);
        expect(rowTime(), isNot('08:00'));
        expect(tester.widget<Text>(cardTime()).data, '·  ${rowTime()}');
        expect(
          tester.widget<Text>(cardTime()).style!.color,
          palette.desk.overdue,
        );

        tasks.setWhen(item('One'), null, repeat: null);
        await settle(tester);
        expect(find.byKey(const ValueKey('tasks-do-now')), findsOneWidget);
        expect(cardTime(), findsNothing);
      });

      testWidgets("Which is more important? shows each task's time as its "
          'row does (${phone ? 'phone' : 'computer'}, KAP-1091)', (
        tester,
      ) async {
        await setUpTasks(tester, 'Errands\n☐ One\n☐ Two');
        tasks.setWhen(
          item('One'),
          TaskTime(DateTime(2026, 11, 17), 18 * 60, alert: false),
          repeat: null,
        );
        await pumpScreen(tester, phone: phone, size: const Size(900, 900));
        Finder timeIn(String side) => find.descendant(
          of: find.byKey(ValueKey('tasks-pair-$side')),
          matching: find.byKey(const ValueKey('task-card-time')),
        );
        expect(tester.widget<Text>(timeIn('left')).data, '·  18:00');
        expect(timeIn('right'), findsNothing);
        await settle(tester);
      });
    }

    testWidgets('Not finished sends Do now to the end of the list with ↺', (
      tester,
    ) async {
      await setUpTasks(tester, 'Errands\n☐ One\n☐ Two\n☐ Three');
      final open = tasks.read().open;
      tasks.dot(open[1]);
      tasks.doNow(open[0]);
      await pumpScreen(tester);

      await tester.tap(find.byKey(const ValueKey('tasks-not-finished')));
      await settle(tester);
      expect(
        [for (final i in tasks.read().open) i.words],
        ['Two', 'Three', 'One'],
      );
      expect(item('Two').doNow, isTrue);
      expect(
        find.byWidgetPredicate(
          (w) => w is Tooltip && w.message == 'Not finished, moved to the end',
        ),
        findsOneWidget,
      );
      await settle(tester);
    });

    testWidgets('Not finished and Done sit at the right edge of the card, '
        'with the note on the left', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ One\n☐ Two');
      tasks.doNow(tasks.read().open[0]);
      await pumpScreen(tester);

      final card = tester.getRect(find.byKey(const ValueKey('tasks-do-now')));
      final done = tester.getRect(find.byKey(const ValueKey('tasks-done')));
      final notFinished = tester.getRect(
        find.byKey(const ValueKey('tasks-not-finished')),
      );
      final note = tester.getRect(
        find.descendant(
          of: find.byKey(const ValueKey('tasks-do-now')),
          matching: find.text('Errands'),
        ),
      );
      expect(card.right - done.right, lessThan(24));
      expect(notFinished.right, lessThanOrEqualTo(done.left));
      expect(note.left - card.left, lessThan(40));
      expect(
        tester.getSemantics(find.byKey(const ValueKey('tasks-done'))),
        matchesSemantics(label: 'Done', isButton: true, hasTapAction: true),
      );
      await settle(tester);
    });

    for (final theme in [KapyTheme.dark(), KapyTheme.light()]) {
      testWidgets("${theme.brightness.name}: Done's tick is the accent, as "
          'the board draws it (2L9H-0, 2L2Y-0)', (tester) async {
        await setUpTasks(tester, 'Errands\n☐ One\n☐ Two');
        tasks.doNow(tasks.read().open[0]);
        await pumpScreen(tester, theme: theme);

        final tick = tester.widget<KapyIcon>(
          find.descendant(
            of: find.byKey(const ValueKey('tasks-done')),
            matching: find.byType(KapyIcon),
          ),
        );
        expect(tick.icon, KapyIcons.checkRounded);
        expect(tick.color, theme.extension<CalcPalette>()!.accent);
        await settle(tester);
      });
    }
  });

  testWidgets('in the evening, with something finished and nothing chosen, '
      'the day closes; Keep going brings the pair back, and the finished '
      'line opens Done', (tester) async {
    await setUpTasks(
      tester,
      'Errands\n☐ Done one\n☐ Left one\n☐ Left two',
      at: DateTime(2026, 11, 19, 18, 30),
    );
    await tester.runAsync(
      () => tasks.setDone(tasks.read().open.first, done: true),
    );
    var opened = false;
    await pumpScreen(tester, onOpenDone: () => opened = true);

    expect(find.text('Done for today.'), findsOneWidget);
    expect(
      find.text(
        '1 finished. The 2 left wait here for tomorrow, in this order.',
      ),
      findsOneWidget,
    );
    expect(find.text('1 finished today'), findsOneWidget);
    expect(
      find.text('Done one'),
      findsOneWidget,
      reason: 'the done row names it, so the finished line does not',
    );
    expect(box('Done one'), findsOneWidget);
    expect(find.byKey(const ValueKey('tasks-pair')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('tasks-finished-today')));
    expect(opened, isTrue);

    await tester.tap(find.byKey(const ValueKey('tasks-keep-going')));
    await settle(tester);
    expect(find.byKey(const ValueKey('tasks-pair')), findsOneWidget);
    await settle(tester);
  });

  group('Up next and old tasks (KAP-959)', () {
    String list(int count) =>
        ['Errands', for (var i = 1; i <= count; i++) '☐ Errand $i'].join('\n');

    Finder row(String words) => find.byKey(ValueKey(item(words).id));

    TasksScreenState screen(WidgetTester tester) =>
        tester.state<TasksScreenState>(find.byType(TasksScreen));

    testWidgets('Up next shows the next five, picks first with their dot; '
        'the rest folds under one line that opens in place', (tester) async {
      await setUpTasks(tester, list(12));
      tasks.dot(item('Errand 9'));
      await pumpScreen(tester);
      expect(find.text('Up next'), findsOneWidget);
      // The pair shows Errand 9 against Errand 10; Up next starts with the
      // list after the pair's two: Errand 1 is first on it no more, since a
      // pick leads the round.
      final shown = [
        for (final words in [for (var i = 1; i <= 12; i++) 'Errand $i'])
          if (row(words).evaluate().isNotEmpty) words,
      ];
      expect(shown, hasLength(5));
      final more = find.byKey(const ValueKey('tasks-more'));
      expect(find.text('5 more tasks'), findsOneWidget);
      final line = tester.getTopLeft(more);
      await tester.tap(more);
      await settle(tester);
      expect(tester.getTopLeft(more), line, reason: 'it opens in place');
      for (var i = 1; i <= 12; i++) {
        final words = 'Errand $i';
        final staged = [
          for (final side in ['left', 'right'])
            if (inPair(side, words).evaluate().isNotEmpty) side,
        ];
        expect(
          row(words),
          staged.isEmpty ? findsOneWidget : findsNothing,
          reason: words,
        );
      }
      expect(
        tester.getTopLeft(row(shown.last)).dy,
        lessThan(line.dy),
        reason: 'the five stay above the line',
      );
      await tester.tap(more);
      await settle(tester);
      expect(find.text('5 more tasks'), findsOneWidget);
      expect(row('Errand 12'), findsNothing);
    });

    testWidgets('a pick in Up next has its dot, and a search lists every '
        'match without folding', (tester) async {
      await setUpTasks(tester, list(12));
      await pumpScreen(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await settle(tester);
      final picks = tasks.choiceIn(null).upNext;
      expect(picks, isNotEmpty);
      for (final pick in picks) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey(pick.id)),
            matching: find.byKey(const ValueKey('task-row-picked')),
          ),
          findsOneWidget,
        );
      }
      expect(
        find.byKey(const ValueKey('task-row-picked')),
        findsNWidgets(picks.length),
      );
    });

    for (final old in [false, true]) {
      testWidgets('in the evening, over only today\'s done tasks, there is no '
          '"Up next"${old ? ', and the old-tasks offer stands alone' : ''}', (
        tester,
      ) async {
        await setUpTasks(
          tester,
          'Errands\n☐ Done one\n☐ Left one\n☐ Left two',
          at: old ? DateTime(2026, 11, 1, 9) : DateTime(2026, 11, 19, 9),
        );
        clock = DateTime(2026, 11, 19, 18, 30);
        await tester.runAsync(
          () => tasks.setDone(tasks.read().open.first, done: true),
        );
        await pumpScreen(tester);
        expect(find.byKey(const ValueKey('tasks-evening')), findsOneWidget);
        expect(find.text('Done one'), findsOneWidget);
        expect(find.text('Up next'), findsNothing);
        expect(
          find.byKey(const ValueKey('tasks-old-offer')),
          old ? findsOneWidget : findsNothing,
        );
        if (old) {
          expect(
            find.text('2 tasks are more than two\u00A0weeks\u00A0old'),
            findsOneWidget,
          );
        }
        await settle(tester);
      });
    }

    for (final narrow in [false, true]) {
      testWidgets(
        'a task\'s time follows its words${narrow ? ', or its note where the note goes under them' : ''} (KAP-971)',
        (tester) async {
          await setUpTasks(tester, list(6));
          final timed = item('Errand 4');
          tasks.setWhen(
            timed,
            TaskTime(DateTime(2026, 11, 17), 18 * 60, alert: false),
            repeat: null,
          );
          await pumpScreen(
            tester,
            size: narrow ? const Size(380, 900) : const Size(900, 900),
          );
          final time = find.descendant(
            of: row('Errand 4'),
            matching: find.byKey(const ValueKey('task-time')),
          );
          expect(time, findsOneWidget);
          final words = tester.getRect(
            find.descendant(
              of: row('Errand 4'),
              matching: find.text('Errand 4'),
            ),
          );
          final note = tester.getRect(
            find.descendant(
              of: row('Errand 4'),
              matching: find.text('Errands'),
            ),
          );
          final at = tester.getRect(time);
          if (narrow) {
            expect(note.top, greaterThan(words.bottom - 1));
            expect(at.center.dy, closeTo(note.center.dy, 1));
            expect(at.left, greaterThan(note.right));
            expect(tester.widget<Text>(time).data, '·  18:00');
          } else {
            expect(at.center.dy, closeTo(words.center.dy, 1));
            expect(at.left, greaterThan(words.right));
            expect(at.right, lessThan(note.left));
            expect(tester.widget<Text>(time).data, '18:00');
          }
          await settle(tester);
        },
      );
    }

    for (final phone in [false, true]) {
      testWidgets('a time gone by with the task still open reads in the '
          'danger colour, as on the calendar; one still to come stays quiet '
          '(${phone ? 'phone' : 'computer'}, KAP-1067)', (tester) async {
        await setUpTasks(tester, list(4));
        tasks.setWhen(
          item('Errand 3'),
          TaskTime(DateTime(2026, 11, 17), 8 * 60, alert: false),
          repeat: null,
        );
        tasks.setWhen(
          item('Errand 4'),
          TaskTime(DateTime(2026, 11, 17), 18 * 60, alert: false),
          repeat: null,
        );
        await pumpScreen(tester, phone: phone);
        if (row('Errand 4').evaluate().isEmpty) {
          await tester.tap(find.byKey(const ValueKey('tasks-more')));
          await settle(tester);
        }
        Color colourOf(String words) => tester
            .widget<Text>(
              find.descendant(
                of: row(words),
                matching: find.byKey(const ValueKey('task-time')),
              ),
            )
            .style!
            .color!;
        final palette = tester.element(find.byType(TasksScreen)).palette;
        expect(colourOf('Errand 3'), palette.desk.overdue);
        expect(colourOf('Errand 4'), isNot(palette.desk.overdue));
        await settle(tester);
      });
    }

    testWidgets('each note\'s mark is a round dot, grey without a coloured '
        'tag, which turns into a pie once one of its to-dos is done '
        '(KAP-1067)', (tester) async {
      await setUpTasks(tester, list(3));
      await pumpScreen(tester);
      final palette = tester.element(find.byType(TasksScreen)).palette;
      final dot = tester.widget<Container>(
        find.byKey(const ValueKey('note-dot')).first,
      );
      expect((dot.decoration! as BoxDecoration).color, palette.checkboxBorder);
      expect((dot.decoration! as BoxDecoration).shape, BoxShape.circle);
      expect(find.byKey(const ValueKey('note-dot-pie')), findsNothing);
      await tasks.setDone(item('Errand 1'), done: true);
      await settle(tester);
      expect(find.byKey(const ValueKey('note-dot-pie')), findsWidgets);
      await settle(tester);
    });

    for (final phone in [false, true]) {
      testWidgets('a task ticked today shows no time '
          '(${phone ? 'phone' : 'computer'}, KAP-971)', (tester) async {
        await setUpTasks(tester, list(3));
        final timed = item('Errand 3');
        tasks.setWhen(
          timed,
          TaskTime(DateTime(2026, 11, 17), 18 * 60, alert: false),
          repeat: null,
        );
        await pumpScreen(tester, phone: phone);
        final rowOf = find.byKey(ValueKey(timed.id));
        Finder time() => find.descendant(
          of: rowOf,
          matching: find.byKey(const ValueKey('task-time')),
        );
        expect(time(), findsOneWidget);
        await tasks.setDone(item('Errand 3'), done: true);
        await settle(tester);
        if (rowOf.evaluate().isEmpty) {
          await tester.tap(find.byKey(const ValueKey('tasks-more')));
          await settle(tester);
        }
        expect(rowOf, findsOneWidget);
        expect(time(), findsNothing);
      });
    }

    testWidgets("on a phone, a task's time in its own note's list leads the "
        'line under it, with no dot before it (KAP-971)', (tester) async {
      await setUpTasks(tester, list(6));
      final timed = item('Errand 5');
      tasks.setWhen(
        timed,
        TaskTime(DateTime(2026, 11, 17), 18 * 60, alert: false),
        repeat: null,
      );
      await pumpScreen(
        tester,
        phone: true,
        filter: TaskFilter.note(timed.note.id),
      );
      final time = find.descendant(
        of: find.byKey(ValueKey(timed.id)),
        matching: find.byKey(const ValueKey('task-time')),
      );
      expect(time, findsOneWidget);
      expect(tester.widget<Text>(time).data, '18:00');
      await settle(tester);
    });

    testWidgets('a task on a day with no hour shows its day and no time, '
        'and one on a later day waits for it', (tester) async {
      await setUpTasks(tester, list(6));
      final today = item('Errand 4');
      final tomorrow = item('Errand 5');
      tasks.setDay(today, DateTime(2026, 11, 17));
      tasks.setDay(tomorrow, DateTime(2026, 11, 18));
      await pumpScreen(tester, size: const Size(900, 900));
      final time = find.descendant(
        of: row('Errand 4'),
        matching: find.byKey(const ValueKey('task-time')),
      );
      expect(tester.widget<Text>(time).data, 'Today');
      expect(row('Errand 5'), findsNothing);
      expect(find.text('1 task waits for its day'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('where the offer of old tasks stacks, its action lines up '
        'with the words above it, and "weeks old" stays together', (
      tester,
    ) async {
      await setUpTasks(tester, list(4));
      clock = clock.add(const Duration(days: 15));
      await pumpScreen(tester, size: const Size(340, 900));
      final words = find.text('4 tasks are more than two\u00A0weeks\u00A0old');
      expect(words, findsOneWidget);
      final action = find.descendant(
        of: find.byKey(const ValueKey('tasks-old-offer')),
        matching: find.text('Go through them'),
      );
      expect(
        tester.getTopLeft(action).dy,
        greaterThan(tester.getBottomLeft(words).dy - 1),
      );
      expect(tester.getTopLeft(action).dx, tester.getTopLeft(words).dx);
      await settle(tester);
    });

    testWidgets('five picks in view show no dots, and opening the rest, '
        'where picks and the rest mix, shows them', (tester) async {
      await setUpTasks(tester, list(12));
      await pumpScreen(tester);
      for (var i = 0; i < 7; i++) {
        final right = find.byKey(const ValueKey('tasks-pair-right'));
        if (right.evaluate().isEmpty) break;
        await tester.tap(right);
        await settle(tester);
      }
      final picks = tasks.choiceIn(null).upNext;
      expect(picks.length, greaterThanOrEqualTo(5));
      expect(find.byKey(const ValueKey('task-row-picked')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('tasks-more')));
      await settle(tester);
      expect(
        find.byKey(const ValueKey('task-row-picked')),
        findsNWidgets(picks.length),
      );
    });

    testWidgets('old tasks ask nothing on their rows; one line offers to go '
        'through them, one at a time, Keep and Remove, Undo and Stop', (
      tester,
    ) async {
      await setUpTasks(tester, list(4));
      clock = clock.add(const Duration(days: 15));
      notes.create(body: 'Fresh\n☐ New today');
      await tasks.reconcileNow();
      await pumpScreen(tester);
      expect(find.text('Still want this?'), findsNothing);
      expect(find.text('Keep'), findsNothing);
      expect(
        find.text('4 tasks are more than two\u00A0weeks\u00A0old'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('tasks-old-offer')));
      await settle(tester);
      final card = find.byKey(const ValueKey('tasks-review'));
      Finder onCard(String text) =>
          find.descendant(of: card, matching: find.text(text));
      expect(onCard('Still want this?'), findsOneWidget);
      expect(onCard('Errand 1'), findsOneWidget);
      expect(onCard('1 of 4'), findsOneWidget);
      expect(onCard('Added Tue 17 Nov'), findsOneWidget);
      expect(find.byKey(const ValueKey('tasks-old-offer')), findsNothing);
      expect(find.byKey(const ValueKey('tasks-review-undo')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('tasks-review-keep')));
      await settle(tester);
      expect(taskIsStale(item('Errand 1'), tasks.now()), isFalse);
      expect(onCard('Errand 2'), findsOneWidget);
      expect(onCard('2 of 4'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tasks-review-remove')));
      await settle(tester);
      expect(notes.allNotes.first.body, isNot(contains('Errand 2')));
      expect(onCard('Errand 3'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);

      await tester.tap(find.byKey(const ValueKey('tasks-review-undo')));
      await settle(tester);
      expect(notes.allNotes.first.body, contains('☐ Errand 2'));
      expect(onCard('Errand 2'), findsOneWidget);
      expect(onCard('2 of 4'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tasks-review-stop')));
      await settle(tester);
      expect(card, findsNothing);
      expect(prefs.oldTasksAsked, isNotNull);
      expect(
        find.byKey(const ValueKey('tasks-old-offer')),
        findsNothing,
        reason: 'it keeps quiet for a while after a stop',
      );
      expect(item('Errand 2').line.done, isFalse);

      clock = clock.add(const Duration(days: 8));
      await pumpScreen(tester, size: const Size(900, 1001));
      expect(find.byKey(const ValueKey('tasks-old-offer')), findsOneWidget);
    });

    testWidgets('the arrows answer and esc stops, as the pair\'s keys do, '
        'and the last answer ends the round with how it went', (tester) async {
      await setUpTasks(tester, list(3));
      clock = clock.add(const Duration(days: 15));
      await pumpScreen(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-old-offer')));
      await settle(tester);
      final card = find.byKey(const ValueKey('tasks-review'));
      Finder count(String text) =>
          find.descendant(of: card, matching: find.text(text));
      expect(count('1 of 3'), findsOneWidget);
      expect(find.text('←'), findsWidgets);
      expect(screen(tester).keepChoice(), isTrue);
      await settle(tester);
      expect(taskIsStale(item('Errand 1'), tasks.now()), isFalse);
      expect(
        tasks.choiceIn(null).chosen,
        isFalse,
        reason: '← answered the card, not the pair',
      );
      expect(count('2 of 3'), findsOneWidget);
      expect(screen(tester).takeNext(), isTrue);
      await settle(tester);
      expect(count('3 of 3'), findsOneWidget);
      expect(notes.allNotes.first.body, isNot(contains('Errand 2')));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester);
      expect(count('2 of 3'), findsOneWidget, reason: '⌘Z went back one');
      expect(notes.allNotes.first.body, contains('☐ Errand 2'));
      expect(screen(tester).keepChoice(), isTrue);
      await settle(tester);
      expect(screen(tester).keepChoice(), isTrue);
      await tester.pump();
      expect(card, findsNothing);
      expect(find.text('That’s all of them. You kept 3.'), findsOneWidget);
      expect(prefs.oldTasksAsked, isNotNull);
      Toast.debugTimeUp();
      await settle(tester);

      prefs.oldTasksAsked = null;
      await pumpScreen(tester, size: const Size(900, 1001));
      expect(
        find.byKey(const ValueKey('tasks-old-offer')),
        findsNothing,
        reason: 'what was kept is not old any more',
      );
    });

    testWidgets('a round whose last answer removed a task still lets it be '
        'undone, from the toast that ends the round', (tester) async {
      await setUpTasks(tester, list(3));
      clock = clock.add(const Duration(days: 15));
      await pumpScreen(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-old-offer')));
      await settle(tester);
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const ValueKey('tasks-review-keep')));
        await settle(tester);
      }
      await tester.tap(find.byKey(const ValueKey('tasks-review-remove')));
      await settle(tester);
      expect(find.byKey(const ValueKey('tasks-review')), findsNothing);
      expect(notes.allNotes.first.body, isNot(contains('Errand 3')));
      await tester.tap(find.text('Undo'));
      await settle(tester);
      expect(notes.allNotes.first.body, contains('☐ Errand 3'));
      Toast.debugTimeUp();
      await settle(tester);
    });

    testWidgets('the round passes over a task finished meanwhile, and keeps '
        'its place when a line is added above', (tester) async {
      await setUpTasks(tester, list(4));
      clock = clock.add(const Duration(days: 15));
      await pumpScreen(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-old-offer')));
      await settle(tester);
      final card = find.byKey(const ValueKey('tasks-review'));
      Finder onCard(String text) =>
          find.descendant(of: card, matching: find.text(text));
      expect(onCard('Errand 1'), findsOneWidget);

      await tasks.setDone(item('Errand 2'), done: true);
      await tasks.reconcileNow();
      await tester.tap(find.byKey(const ValueKey('tasks-review-keep')));
      await settle(tester);
      expect(onCard('Errand 3'), findsOneWidget);
      expect(onCard('3 of 4'), findsOneWidget);

      final note = notes.allNotes.first;
      notes.updateBody(
        note.id,
        note.body.replaceFirst('Errands\n', 'Errands\nShops first\n'),
      );
      await tasks.reconcileNow();
      await settle(tester);
      expect(onCard('Errand 3'), findsOneWidget);
      expect(onCard('3 of 4'), findsOneWidget);
    });

    testWidgets('only ⌘Z steps back an answer: Z alone and ⇧⌘Z do not', (
      tester,
    ) async {
      await setUpTasks(tester, list(4));
      clock = clock.add(const Duration(days: 15));
      await pumpScreen(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-old-offer')));
      await settle(tester);
      expect(screen(tester).takeNext(), isTrue);
      await settle(tester);
      final count = find.descendant(
        of: find.byKey(const ValueKey('tasks-review')),
        matching: find.text('2 of 4'),
      );
      expect(count, findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await settle(tester);
      expect(count, findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester);
      expect(count, findsOneWidget);
      expect(notes.allNotes.first.body, isNot(contains('Errand 1')));
    });

    testWidgets('esc stops going through old tasks', (tester) async {
      await setUpTasks(tester, list(4));
      clock = clock.add(const Duration(days: 15));
      await pumpScreen(tester);
      await tester.tap(find.byKey(const ValueKey('tasks-old-offer')));
      await settle(tester);
      expect(screen(tester).stopReview(), isTrue);
      await settle(tester);
      expect(find.byKey(const ValueKey('tasks-review')), findsNothing);
      expect(
        find.byKey(const ValueKey('tasks-pair')),
        findsOneWidget,
        reason: 'esc stopped the round, not the choosing',
      );
    });

    testWidgets('Do now is never asked about, and a note shared to view only '
        'offers to take the task off your list alone', (tester) async {
      await setUpTasks(tester, list(2), editable: false);
      tasks.doNow(item('Errand 1'));
      clock = clock.add(const Duration(days: 15));
      await pumpScreen(tester);
      expect(
        find.text('1 task is more than two\u00A0weeks\u00A0old'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('tasks-old-offer')));
      await settle(tester);
      expect(find.text('Remove from my list'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tasks-review-remove')));
      await settle(tester);
      expect(notes.allNotes.first.body, contains('☐ Errand 2'));
      expect(tasks.read().open.map((open) => open.words), ['Errand 1']);
      Toast.debugTimeUp();
      await settle(tester);
    });

    testWidgets('on a phone the offer and the card work by tap, with 44 pt '
        'answers', (tester) async {
      await setUpTasks(tester, list(8));
      clock = clock.add(const Duration(days: 15));
      await pumpScreen(tester, phone: true);
      final offer = find.byKey(const ValueKey('tasks-old-offer'));
      await tester.ensureVisible(offer);
      await tester.pumpAndSettle();
      expect(tester.getSize(offer).height, greaterThanOrEqualTo(44));
      await tester.tap(offer);
      await settle(tester);
      for (final key in ['tasks-review-keep', 'tasks-review-remove']) {
        expect(
          tester.getSize(find.byKey(ValueKey(key))).height,
          greaterThanOrEqualTo(44),
        );
      }
      expect(find.text('esc'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('tasks-review-keep')));
      await settle(tester);
      expect(find.text('2 of 8'), findsOneWidget);
      expect(find.text('1 more task'), findsOneWidget);
    });
  });

  group('rows', () {
    testWidgets('a hovered row says when it was added and offers its menu', (
      tester,
    ) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);
      await hoverOn(tester, find.text('Pay the rent'));
      expect(find.text('Added Tue 17 Nov'), findsOneWidget);

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      for (final entry in [
        'Show note',
        'Open in Notes',
        'Do now',
        'Pick',
        'Move to the end',
        'Mark done',
        'Edit',
        'Copy text',
        'Open task',
        'Delete',
      ]) {
        expect(find.byKey(ValueKey('task-menu-$entry')), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('task-menu-Pick')));
      await settle(tester);
      expect(item('Pay the rent').dotted, isTrue);
      await settle(tester);
    });

    testWidgets("a window's Open in Notes opens the note at the task, not as "
        'a note opened from the list (KAP-1049)', (tester) async {
      await setUpTasks(tester, errands);
      final notes = <String>[];
      final tasks = <String>[];
      await pumpScreen(
        tester,
        onOpenNote: notes.add,
        onOpenTask: (item) => tasks.add(item.words),
      );
      await hoverOn(tester, find.text('Pay the rent'));
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('task-menu-Open in Notes')));
      await settle(tester);

      expect(tasks, ['Pay the rent']);
      expect(notes, isEmpty);
    });

    testWidgets('an Up next row offers Clear pick, from a right-click', (
      tester,
    ) async {
      await setUpTasks(tester, errands);
      tasks.dot(tasks.read().open[0]);
      tasks.doNow(tasks.read().open[1]);
      await pumpScreen(tester);
      final mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await mouse.addPointer(
        location: tester.getCenter(find.text('Send the report')),
      );
      await mouse.down(tester.getCenter(find.text('Send the report')));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(ValueKey(item('Send the report').id)),
          matching: find.byKey(const ValueKey('task-row-picked')),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('task-menu-Clear pick')));
      await settle(tester);
      expect(item('Send the report').dotted, isFalse);
      expect(find.byKey(const ValueKey('task-row-picked')), findsNothing);
    });

    testWidgets('a task card opens its menu on the first right-click, as a '
        'row does: either side of the pair, and Do now (KAP-725)', (
      tester,
    ) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);

      Future<void> rightClick(Finder finder) async {
        final mouse = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await mouse.addPointer(location: tester.getCenter(finder));
        await mouse.down(tester.getCenter(finder));
        await mouse.up();
        await mouse.removePointer();
        await tester.pumpAndSettle();
      }

      const rowMenu = [
        'Show note',
        'Open in Notes',
        'Do now',
        'Pick',
        'Move to the end',
        'Mark done',
        'Copy text',
        'Open task',
        'Delete',
      ];
      for (final side in ['left', 'right']) {
        await rightClick(find.byKey(ValueKey('tasks-pair-$side')));
        for (final entry in rowMenu) {
          expect(find.byKey(ValueKey('task-menu-$entry')), findsOneWidget);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('task-menu-Do now')), findsNothing);
        expect(find.byKey(const ValueKey('tasks-pair')), findsOneWidget);
      }

      await rightClick(find.byKey(const ValueKey('tasks-pair-right')));
      await tester.tap(find.byKey(const ValueKey('task-menu-Pick')));
      await settle(tester);
      expect(item('Book flights').dotted, isTrue);

      final left = find.byKey(const ValueKey('tasks-pair-left'));
      final open = tasks.read().open.map((item) => item.words).toSet();
      final picked = tester
          .widgetList<Text>(
            find.descendant(of: left, matching: find.byType(Text)),
          )
          .map((text) => text.data)
          .firstWhere(open.contains)!;
      await rightClick(left);
      await tester.tap(find.byKey(const ValueKey('task-menu-Do now')));
      await settle(tester);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tasks-do-now')),
          matching: find.text(picked),
        ),
        findsOneWidget,
      );

      await rightClick(
        find.descendant(
          of: find.byKey(const ValueKey('tasks-do-now')),
          matching: find.text('Do now'),
        ),
      );
      for (final entry in rowMenu) {
        expect(find.byKey(ValueKey('task-menu-$entry')), switch (entry) {
          'Do now' || 'Pick' || 'Move to the end' => findsNothing,
          _ => findsOneWidget,
        }, reason: 'Not finished already sets where Do now goes');
      }
      await tester.tap(find.byKey(const ValueKey('task-menu-Mark done')));
      await settle(tester);
      expect(
        tasks.read().open.map((item) => item.words),
        isNot(contains(picked)),
      );
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a task card opens its menu from the keyboard, the menu key or '
        'Shift+F10 on the focused card, and ↵ on it does what its click does '
        '(KAP-738)', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);

      Future<void> focus(Finder card) async {
        bool inside() {
          var found = false;
          FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
            element,
          ) {
            found = found || element == card.evaluate().single;
            return !found;
          });
          return found;
        }

        for (var press = 0; press < 30 && !inside(); press++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(inside(), isTrue, reason: 'Tab reaches the card');
      }

      Finder menu(String entry) => find.byKey(ValueKey('task-menu-$entry'));
      final left = find.byKey(const ValueKey('tasks-pair-left'));
      final right = find.byKey(const ValueKey('tasks-pair-right'));

      await focus(left);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.pumpAndSettle();
      expect(menu('Do now'), findsNothing, reason: 'F10 alone is not the menu');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(menu('Do now'), findsOneWidget);
      expect(menu('Delete'), findsOneWidget);
      final card = tester.getRect(left);
      final shown = tester.getRect(
        find.byKey(const ValueKey('kapy-context-menu')),
      );
      expect(shown.overlaps(card), isTrue, reason: 'it opens at the card');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(menu('Do now'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(menu('Pick'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await focus(right);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      await tester.tap(menu('Pick'));
      await settle(tester);
      expect(item('Book flights').dotted, isTrue);

      String rightWords() =>
          (tasks.choiceIn(null).stage as PairStage).right.words;
      final before = rightWords();
      await focus(find.byKey(const ValueKey('tasks-pair-left')));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(
        rightWords(),
        isNot(before),
        reason: '↵ keeps it, as a click does',
      );

      tasks.doNow(tasks.read().open.first);
      await pumpScreen(tester);
      await focus(
        find.ancestor(
          of: find.byKey(const ValueKey('tasks-do-now')),
          matching: find.byType(TaskCardMenu),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(menu('Mark done'), findsOneWidget);
      expect(menu('Do now'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('on a phone a long press on a task card opens the row menu, '
        'as on a row (KAP-738)', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, phone: true);
      await tester.longPress(find.byKey(const ValueKey('tasks-pair-right')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-menu-Pick')), findsOne);
      await tester.tap(find.byKey(const ValueKey('task-menu-Pick')));
      await settle(tester);
      expect(item('Book flights').dotted, isTrue);

      await tester.longPress(find.byKey(const ValueKey('tasks-pair-left')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('task-menu-Do now')));
      await settle(tester);
      await tester.longPress(
        find.descendant(
          of: find.byKey(const ValueKey('tasks-do-now')),
          matching: find.text('Do now'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-menu-Mark done')), findsOne);
      expect(find.byKey(const ValueKey('task-menu-Do now')), findsNothing);
    });

    testWidgets(
      'on a touch screen laid out as a window, an iPad or a phone '
      'on its side, a long press opens a row\'s or a card\'s menu and each '
      'box is 44 pt to tap',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
        await setUpTasks(tester, errands);
        await pumpScreen(tester, size: const Size(874, 402));
        Finder menu(String entry) => find.byKey(ValueKey('task-menu-$entry'));
        await tester.longPress(find.byKey(const ValueKey('tasks-pair-right')));
        await tester.pumpAndSettle();
        await tester.tap(menu('Pick'));
        await settle(tester);
        expect(item('Book flights').dotted, isTrue);

        final rent = find.text('Pay the rent');
        await tester.ensureVisible(rent);
        await tester.pumpAndSettle();
        expect(tester.getSize(box('Pay the rent')), const Size.square(44));
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('tasks-add-field'))).dx,
          tester.getTopLeft(rent).dx,
          reason: 'what is typed starts where the tasks above it do',
        );
        await tester.longPress(rent);
        await tester.pumpAndSettle();
        expect(menu('Delete'), findsOneWidget);
        await tester.tap(menu('Do now'));
        await settle(tester);
        expect(item('Pay the rent').doNow, isTrue);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets('with a pointer a long press opens no menu, and the circle '
        'is 28 pt to click', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, size: const Size(874, 402));
      final rent = find.text('Pay the rent');
      await tester.ensureVisible(rent);
      await tester.pumpAndSettle();
      final target = tester.getSize(box('Pay the rent'));
      expect(target.height, 28);
      expect(target.width, greaterThanOrEqualTo(28));
      await tester.longPress(rent);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-menu-Delete')), findsNothing);
      await tester.longPress(find.byKey(const ValueKey('tasks-pair-right')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-menu-Do now')), findsNothing);
      await settle(tester);
    });

    testWidgets('the menu reads out to screen readers as actions', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await setUpTasks(tester, errands);
      await pumpScreen(tester);
      final node = tester.getSemantics(
        find
            .ancestor(
              of: find.text('Pay the rent'),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Semantics &&
                    w.properties.customSemanticsActions != null,
              ),
            )
            .first,
      );
      final labels = [
        for (final id in node.getSemanticsData().customSemanticsActionIds!)
          CustomSemanticsAction.getAction(id)!.label,
      ];
      expect(labels, [
        'Mark done',
        'Open task',
        'Show note',
        'Open in Notes',
        'Add a time…',
        'Move to Today',
        'Move to Tomorrow',
        'Move to Another day…',
        'Repeat…',
        'Do now',
        'Pick',
        'Move to the end',
        'Edit',
        'Copy text',
        'Delete',
      ]);
      semantics.dispose();
      await settle(tester);
    });

    testWidgets('a row is one task: a click on its circle ticks it, a click '
        'anywhere else on it opens its details', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);
      final rent = item('Pay the rent');
      final row = find.byKey(ValueKey(rent.id));
      await tester.tapAt(tester.getTopRight(row) + const Offset(-60, 12));
      await settle(tester);
      expect(find.byType(TaskEditor), findsOneWidget);
      expect(item('Pay the rent').line.done, isFalse);
      // The task's panel has its own box now; this is the row's.
      final listRow = find.byWidgetPredicate(
        (widget) =>
            widget.runtimeType.toString() == '_TaskRow' &&
            widget.key == ValueKey(rent.id),
      );
      await tester.tap(
        find.descendant(of: listRow, matching: box('Pay the rent')),
      );
      await settle(tester);
      expect(
        tasks.read().done.map((done) => done.words),
        contains('Pay the rent'),
      );
    });

    testWidgets('a row ticked in Tasks leaves the list for Done, and unticking '
        'it there brings it back at the end', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);

      await tester.tap(box('Pay the rent'));
      await settle(tester);
      expect(item('Call the garage').words, 'Call the garage');
      expect(tasks.read().open.length, 3);

      await pumpScreen(tester, filter: const TaskFilter.done());
      expect(find.text('1 completed'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);

      clock = clock.add(const Duration(minutes: 5));
      await tester.tap(box('Pay the rent'));
      await settle(tester);
      expect(tasks.read().open.last.words, 'Pay the rent');
      await settle(tester);
    });
  });

  testWidgets('on a phone a tick is felt as a light tap, an untick in Done '
      'as a selection tick, and a hold that opens the menu once', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    await setUpTasks(tester, errands);
    await pumpScreen(tester, phone: true);
    final felt = listenForHaptics();

    await tester.tap(box('Pay the rent'));
    await settle(tester);
    expect(felt, [Felt.light]);

    await tester.longPress(find.byKey(const ValueKey('tasks-pair-right')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('task-menu-Pick')), findsOne);
    expect(felt, [Felt.light, Felt.medium]);
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);

    await pumpScreen(tester, phone: true, filter: const TaskFilter.done());
    clock = clock.add(const Duration(minutes: 5));
    await tester.tap(box('Pay the rent'));
    await settle(tester);
    expect(tasks.read().open.last.words, 'Pay the rent');
    expect(felt, [Felt.light, Felt.medium, Felt.selection]);
  });

  testWidgets('the pair shows ← → and ↵ only while they choose: with the add '
      'field focused the arrows move its cursor and ↵ adds a task, so only the '
      'add row shows ↵ (KAP-912)', (tester) async {
    await setUpTasks(tester, errands);
    await pumpScreen(tester);
    final stopEnter = find.descendant(
      of: find.byKey(const ValueKey('tasks-start')),
      matching: find.text('↵'),
    );
    // Focused, the add row opens with its own ↵ Add.
    final addEnter = find.descendant(
      of: find.byKey(const ValueKey('tasks-add-row')),
      matching: find.textContaining('↵'),
    );
    expect(stopEnter, findsOneWidget);
    expect(addEnter, findsNothing);
    expect(find.text('←'), findsOneWidget);
    expect(find.text('→'), findsOneWidget);
    Size size(String key) => tester.getSize(find.byKey(ValueKey(key)));
    final keyed = [
      for (final k in ['tasks-pair', 'tasks-pair-left', 'tasks-pair-right'])
        (k, size(k)),
    ];

    addFocus.requestFocus();
    await tester.pump();
    await tester.pump();
    for (final (k, before) in keyed) {
      expect(size(k), before, reason: '$k keeps its size without its key');
    }
    expect(find.byKey(const ValueKey('tasks-pair')), findsOneWidget);
    expect(stopEnter, findsNothing);
    expect(addEnter, findsOneWidget);
    expect(find.text('←'), findsNothing);
    expect(find.text('→'), findsNothing);
    expect(find.text('Pick'), findsNWidgets(2));
    expect(find.text('Stop choosing'), findsOneWidget);

    addFocus.unfocus();
    await tester.pump();
    await tester.pump();
    expect(stopEnter, findsOneWidget);
    expect(addEnter, findsNothing);
    expect(find.text('←'), findsOneWidget);
    expect(find.text('→'), findsOneWidget);
    for (final (k, before) in keyed) {
      expect(size(k), before);
    }
    await settle(tester);
  });

  testWidgets('the pair hides ← → and ↵ while any text field has the keys, the '
      'sidebar search included, with its cards keeping their size '
      '(KAP-912)', (tester) async {
    await setUpTasks(tester, errands);
    await pumpScreen(
      tester,
      above: const SizedBox(
        height: 40,
        child: TextField(key: ValueKey('beside')),
      ),
    );
    final pair = tester.getSize(find.byKey(const ValueKey('tasks-pair')));
    expect(find.text('←'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('beside')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('tasks-pair')), findsOneWidget);
    expect(find.text('←'), findsNothing);
    expect(find.text('→'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tasks-start')),
        matching: find.text('↵'),
      ),
      findsNothing,
    );
    expect(tester.getSize(find.byKey(const ValueKey('tasks-pair'))), pair);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump();
    expect(find.text('←'), findsOneWidget);
    expect(find.text('→'), findsOneWidget);
    await settle(tester);
  });

  testWidgets('the pair opens without ← → and ↵ when a text field already '
      'has the keys (KAP-912)', (tester) async {
    await setUpTasks(tester, errands);
    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final shown = ValueNotifier(false);
    addTearDown(shown.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Column(
            children: [
              const SizedBox(
                height: 40,
                child: TextField(key: ValueKey('beside')),
              ),
              Expanded(
                child: ValueListenableBuilder<bool>(
                  valueListenable: shown,
                  builder: (context, on, _) => on
                      ? TasksScreen(
                          prefs: prefs,
                          controller: tasks,
                          filter: const TaskFilter.all(),
                          addFocus: addFocus,
                          labelOf: (note) => note.title,
                          onOpenNote: (_) {},
                          onOpenDone: () {},
                          newTaskShortcut: '⌘N',
                        )
                      : const SizedBox(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('beside')));
    await tester.pump();
    shown.value = true;
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tasks-pair')), findsOneWidget);
    expect(find.text('←'), findsNothing);
    expect(find.text('→'), findsNothing);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.text('←'), findsOneWidget);
    await settle(tester);
  });

  group('When from a task\'s menu (KAP-1098)', () {
    for (final size in const [Size(900, 1000), Size(900, 520)]) {
      testWidgets('opens where the menu was asked, inside a window '
          '${size.height.toInt()} high', (tester) async {
        await setUpTasks(tester, errands);
        await pumpScreen(tester, size: size);

        Future<void> expectBeside(Finder target, String line) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          final at = tester.getCenter(target);
          await tester.tapAt(
            at,
            buttons: kSecondaryMouseButton,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(ValueKey('task-menu-$line')));
          await tester.pumpAndSettle();
          final panel = tester.getRect(find.byType(WhenPicker));
          final asked = '$line at $at opened $panel';
          expect(panel.inflate(5).contains(at), isTrue, reason: asked);
          expect((Offset.zero & size).contains(panel.topLeft), isTrue);
          expect(panel.right, lessThanOrEqualTo(size.width), reason: asked);
          expect(panel.bottom, lessThanOrEqualTo(size.height), reason: asked);
          // Repeat… has its own menu open over the panel.
          for (var i = 0; i < (line == 'Repeat…' ? 2 : 1); i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
          }
          expect(find.byType(WhenPicker), findsNothing);
        }

        Future<void> expectAll(Finder target, {required bool timed}) async {
          await expectBeside(target, timed ? 'Change time…' : 'Add a time…');
          await expectBeside(target, 'Repeat…');
        }

        void giveTime(String words) => tasks.setWhen(
          item(words),
          TaskTime(DateTime(2026, 11, 17), 17 * 60, alert: false),
          repeat: null,
        );

        final row = find.text('Call the garage');
        final side = find.byKey(const ValueKey('tasks-pair-right'));
        await expectAll(row, timed: false);
        await expectAll(side, timed: false);
        giveTime('Call the garage');
        giveTime('Book flights');
        await settle(tester);
        await expectBeside(row, 'Change time…');
        await expectBeside(inPair('right', 'Book flights'), 'Change time…');

        tasks.makeDoNow(item('Send the report'));
        await settle(tester);
        final card = find.descendant(
          of: find.byKey(const ValueKey('tasks-do-now')),
          matching: find.text('Send the report'),
        );
        await expectAll(card, timed: false);
        giveTime('Send the report');
        await settle(tester);
        await expectBeside(card, 'Change time…');
      }, variant: TargetPlatformVariant.desktop());
    }
  });

  group('picking a note in the add row (KAP-912)', () {
    Future<void> openPicker(WidgetTester tester, {required bool phone}) async {
      await setUpTasks(tester, '$errands\n');
      notes.create(body: 'Sprint notes\n☐ Plan the sprint');
      await tasks.reconcileNow();
      await pumpScreen(tester, phone: phone);
      addFocus.requestFocus();
      await tester.pump();
      await tester.pump();
      if (tester.any(find.byKey(const ValueKey('tasks-add-field')))) {
        await tester.enterText(
          find.byKey(const ValueKey('tasks-add-field')),
          'Task from test',
        );
      }
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tasks-note-picker')));
      await tester.pumpAndSettle();
    }

    Future<void> submit(WidgetTester tester) async {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    for (final platform in [
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      final phone =
          platform == TargetPlatform.iOS || platform == TargetPlatform.android;
      testWidgets('on ${platform.name}${phone ? ' (phone)' : ''}, a picked '
          'note sends focus back to the title, and Enter adds the task to '
          'it', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        AppPlatform.debugTargetPlatformOverride = platform;
        try {
          await openPicker(tester, phone: phone);
          await tester.tap(find.text('Sprint notes').last);
          await tester.pumpAndSettle();

          expect(find.byType(PopupMenuItem<String>), findsNothing);
          expect(addFocus.hasPrimaryFocus, isTrue);
          final cursor = tester
              .widget<TextField>(find.byKey(const ValueKey('tasks-add-field')))
              .controller!
              .selection;
          expect(cursor, const TextSelection.collapsed(offset: 14));
          await submit(tester);
          final added = tasks.read().open.where(
            (item) => item.words == 'Task from test',
          );
          expect(added.length, 1);
          expect(added.single.note.title, 'Sprint notes');
          await settle(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    for (final platform in [
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      final phone =
          platform == TargetPlatform.iOS || platform == TargetPlatform.android;
      testWidgets('on ${platform.name}${phone ? ' (phone)' : ''}, a note '
          'picked while the description has the keys gives them back to the '
          'description, its cursor where it was (KAP-914)', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        AppPlatform.debugTargetPlatformOverride = platform;
        try {
          await setUpTasks(tester, '$errands\n');
          notes.create(body: 'Sprint notes\n☐ Plan the sprint');
          await tasks.reconcileNow();
          await pumpScreen(tester, phone: phone);
          addFocus.requestFocus();
          await tester.pump();
          await tester.pump();
          await tester.enterText(
            find.byKey(const ValueKey('tasks-add-field')),
            'Task from test',
          );
          final described = find.byKey(const ValueKey('tasks-add-description'));
          await tester.tap(described);
          await tester.pump();
          await tester.enterText(described, 'Bring the slides');
          final field = tester.widget<TextField>(described);
          field.controller!.selection = const TextSelection.collapsed(
            offset: 5,
          );
          await tester.pump();
          expect(field.focusNode!.hasPrimaryFocus, isTrue);

          await tester.tap(find.byKey(const ValueKey('tasks-note-picker')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Sprint notes').last);
          await tester.pumpAndSettle();

          expect(find.byType(PopupMenuItem<String>), findsNothing);
          expect(field.focusNode!.hasPrimaryFocus, isTrue);
          expect(addFocus.hasFocus, isFalse);
          expect(
            field.controller!.selection,
            const TextSelection.collapsed(offset: 5),
          );
          await settle(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    for (final platform in [
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    ]) {
      for (final pick in [true, false]) {
        testWidgets('on ${platform.name}, ${pick ? 'picking' : 'closing'} the '
            'menu from an add row that was not focused leaves the keys where '
            'they were', (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          AppPlatform.debugTargetPlatformOverride = platform;
          try {
            await setUpTasks(tester, '$errands\n');
            notes.create(body: 'Sprint notes\n☐ Plan the sprint');
            await tasks.reconcileNow();
            await pumpScreen(tester);
            expect(addFocus.hasFocus, isFalse);
            await tester.tap(find.byKey(const ValueKey('tasks-note-picker')));
            await tester.pumpAndSettle();
            if (pick) {
              await tester.tap(find.text('Sprint notes').last);
            } else {
              await tester.tapAt(const Offset(8, 8));
            }
            await tester.pumpAndSettle();

            expect(find.byType(PopupMenuItem<String>), findsNothing);
            expect(addFocus.hasFocus, isFalse);
            await settle(tester);
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        });
      }
    }

    testWidgets('closing the menu without a pick also sends focus back to the '
        'title, and an empty title adds nothing', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      try {
        await openPicker(tester, phone: false);
        final before = tasks.read().open.length;
        await tester.enterText(
          find.byKey(const ValueKey('tasks-add-field')),
          '',
        );
        await tester.tapAt(const Offset(8, 8));
        await tester.pumpAndSettle();

        expect(find.byType(PopupMenuItem<String>), findsNothing);
        expect(addFocus.hasPrimaryFocus, isTrue);
        await submit(tester);
        expect(tasks.read().open.length, before);
        await settle(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  testWidgets('the add row adds at the end and keeps the field for the next '
      'one; a new row in sight shows where it went by its wash alone, so '
      'nothing moves; Escape leaves it', (tester) async {
    await setUpTasks(tester, 'Errands\n☐ One\n☐ Two');
    await pumpScreen(tester);
    expect(addFocus.hasFocus, isFalse);
    expect(find.text('No note'), findsOneWidget);
    expect(find.text('⌘N'), findsOneWidget);

    addFocus.requestFocus();
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('tasks-add-field')),
      'Book the dentist',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump();

    expect(find.text('Added to the end of the list'), findsNothing);
    expect(addFocus.hasFocus, isTrue);
    expect(
      [for (final i in tasks.read().open) i.words],
      ['One', 'Two', 'Book the dentist'],
    );
    expect(tasks.read().home?.body, 'Tasks\n☐ Book the dentist');
    final added = tester.getTopLeft(box('Book the dentist'));

    await settle(tester);
    expect(tester.getTopLeft(box('Book the dentist')), added);
    expect(find.text('Added to the end of the list'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(addFocus.hasFocus, isFalse);
    await settle(tester);
  });

  testWidgets('a task added to a long list shows in sight under Just added '
      '(KAP-1090), with no toast, and the list stays where it is', (
    tester,
  ) async {
    await setUpTasks(
      tester,
      ['Errands', for (var i = 1; i <= 14; i++) '☐ Errand $i'].join('\n'),
    );
    await pumpScreen(tester, size: const Size(900, 420));

    // The add row opens into the composer as it takes focus.
    addFocus.requestFocus();
    await tester.pumpAndSettle();
    final first = tester.getTopLeft(find.text('Errand 1').first);
    await tester.enterText(
      find.byKey(const ValueKey('tasks-add-field')),
      'Book the dentist',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump();

    expect(find.text('Added to the end of the list'), findsNothing);
    expect(tester.getTopLeft(find.text('Errand 1').first), first);
    final added = tester.getRect(find.text('Book the dentist'));
    expect(added.bottom, lessThanOrEqualTo(420));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tasks-just-added')),
        matching: find.text('Book the dentist'),
      ),
      findsOneWidget,
    );
    await settle(tester);
  });

  testWidgets('a task added while the page is scrolled down is brought into '
      'view under Just added', (tester) async {
    await setUpTasks(
      tester,
      ['Errands', for (var i = 1; i <= 14; i++) '☐ Errand $i'].join('\n'),
    );
    await pumpScreen(tester, size: const Size(900, 420));
    await tester.ensureVisible(find.textContaining('more task'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('more task'));
    await settle(tester);
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -900),
    );
    await settle(tester);
    expect(find.text('Errand 1').hitTestable(), findsNothing);
    addFocus.requestFocus();
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('tasks-add-field')),
      'Book the dentist',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    final added = tester.getRect(find.text('Book the dentist'));
    expect(added.top, greaterThanOrEqualTo(0));
    expect(added.bottom, lessThanOrEqualTo(420));
    expect(find.text('Added to the end of the list'), findsNothing);
    await settle(tester);
  });

  group('a task done today stays in Today', () {
    Future<void> tick(WidgetTester tester, String words) async {
      await tester.tap(box(words));
      await settle(tester);
    }

    double top(WidgetTester tester, String words) =>
        tester.getTopLeft(box(words)).dy;

    testWidgets('ticked, a row keeps its place for the visit, checked in the '
        'quiet ink, and nothing under the pointer moves', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);
      final rows = {
        for (final words in ['Call the garage', 'Pay the rent'])
          words: top(tester, words),
      };

      await tick(tester, 'Call the garage');
      expect(tasks.read().open.length, 3);
      expect(
        tester.widget<Semantics>(box('Call the garage')).properties.checked,
        isTrue,
      );
      final ink = TaskInk.of(tester.element(box('Call the garage')));
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(ValueKey(tasks.read().done.single.id)),
                matching: find.text('Call the garage'),
              ),
            )
            .style
            ?.color,
        ink.quiet,
      );
      for (final MapEntry(key: words, value: y) in rows.entries) {
        expect(top(tester, words), y, reason: words);
      }

      await tick(tester, 'Call the garage');
      expect(tasks.read().open.length, 4);
      for (final MapEntry(key: words, value: y) in rows.entries) {
        expect(top(tester, words), y, reason: words);
      }
      await settle(tester);
    });

    testWidgets('on the next visit the day\'s done tasks sit at the end, '
        'earliest first, until the day ends; unticking one brings it back', (
      tester,
    ) async {
      await setUpTasks(tester, '$errands\n☐ Book flights again');
      await pumpScreen(tester);
      await tick(tester, 'Pay the rent');
      clock = clock.add(const Duration(minutes: 5));
      await tick(tester, 'Call the garage');

      await pumpScreen(tester, filter: const TaskFilter.done());
      await pumpScreen(tester);
      final garage = top(tester, 'Call the garage');
      final rent = top(tester, 'Pay the rent');
      expect(rent, lessThan(garage));
      for (final item in tasks.read().open) {
        if (box(item.words).evaluate().isEmpty) continue;
        expect(top(tester, item.words), lessThan(rent), reason: item.words);
      }

      await tick(tester, 'Pay the rent');
      expect(tasks.read().open.map((i) => i.words), contains('Pay the rent'));
      expect(top(tester, 'Pay the rent'), rent);

      clock = DateTime(clock.year, clock.month, clock.day + 1, 8);
      await pumpScreen(tester, filter: const TaskFilter.done());
      await pumpScreen(tester);
      expect(box('Call the garage'), findsNothing);
      await settle(tester);
    });

    testWidgets('the visit ends when the app goes to the background', (
      tester,
    ) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);
      final rent = top(tester, 'Pay the rent');
      await tick(tester, 'Call the garage');
      expect(top(tester, 'Pay the rent'), rent);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await settle(tester);
      expect(top(tester, 'Pay the rent'), lessThan(rent));
      expect(top(tester, 'Call the garage'), greaterThan(rent - 1));
      await settle(tester);
    });

    testWidgets('with everything done, the done rows stay under "Nothing left '
        'to do today."', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ One');
      await pumpScreen(tester);
      await tasks.finish(tasks.read().open.single);
      await settle(tester);
      expect(find.text('Nothing left to do today.'), findsOneWidget);
      expect(find.text('No tasks yet'), findsNothing);
      expect(box('One'), findsOneWidget);
      await settle(tester);
    });
  });

  testWidgets('nothing on the list says No tasks yet in Geist, with no pair', (
    tester,
  ) async {
    await setUpTasks(tester, 'Errands\n☑ Done');
    await pumpScreen(tester);
    final empty = find.text('No tasks yet');
    expect(empty, findsOneWidget);
    expect(tester.widget<Text>(empty).style!.fontFamily, AppFonts.ui);
    expect(find.text('Nothing on the list.'), findsNothing);
    expect(find.byKey(const ValueKey('tasks-pair')), findsNothing);
    await settle(tester);
  });

  testWidgets('the add row and Do now sit in the card colour, Do now with a '
      '0.5 px ring around it at radius 14 and a faint shadow in light '
      '(2L9H-0, 2L2Y-0)', (tester) async {
    await setUpTasks(tester, errands);
    tasks.doNow(item('Book flights'));
    for (final (theme, ring, shadow) in [
      (KapyTheme.dark(), const Color(0x12FFFFFF), false),
      (KapyTheme.light(), const Color(0x0F000000), true),
    ]) {
      await pumpScreen(tester, theme: theme);
      final palette = theme.extension<CalcPalette>()!;
      final add =
          tester
                  .widget<Container>(
                    find.byKey(const ValueKey('tasks-add-row')),
                  )
                  .decoration!
              as BoxDecoration;
      expect(add.color, palette.cardBackground);
      final card =
          tester
                  .widget<Container>(find.byKey(const ValueKey('tasks-do-now')))
                  .decoration!
              as BoxDecoration;
      expect(card.color, palette.cardBackground);
      expect(card.borderRadius, BorderRadius.circular(14));
      expect(card.boxShadow!.last, BoxShadow(color: ring, spreadRadius: 0.5));
      expect(card.boxShadow, hasLength(shadow ? 2 : 1));
      final doNow = tester.widget<Text>(find.text('Do now'));
      expect(
        doNow.style!.fontVariations!.firstWhere((v) => v.axis == 'wght').value,
        AppWeight.drawn(AppWeight.regular),
      );
    }
    await settle(tester);
  });

  group('Just added and Do now out of turn (KAP-1090)', () {
    Finder justAdded(String text) => find.descendant(
      of: find.byKey(const ValueKey('tasks-just-added')),
      matching: find.text(text),
    );
    Finder doNowOf(String words) =>
        find.byKey(ValueKey('task-do-now-${item(words).id}'));
    String? onDoNow() => switch (tasks.choiceIn(null).stage) {
      DoNowStage(:final item) => item.words,
      _ => null,
    };

    Future<void> add(WidgetTester tester, String words) async {
      addFocus.requestFocus();
      await tester.pump();
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('tasks-add-field')),
        words,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('a new task shows once, under Just added between the card '
        'and Up next, newest first and three at most, with Do now always '
        'there; "N more tasks" counts only the list, and it is still there '
        'after leaving Tasks', (tester) async {
      await setUpTasks(
        tester,
        ['Errands', for (var i = 1; i <= 8; i++) '☐ Errand $i'].join('\n'),
      );
      await pumpScreen(tester);
      for (final words in ['One', 'Two', 'Three', 'Four']) {
        await add(tester, words);
      }
      await settle(tester);
      expect(find.text('Just added'), findsOneWidget);
      final group = find.byKey(const ValueKey('tasks-just-added'));
      final rows = [
        for (final words in ['Four', 'Three', 'Two'])
          tester.getTopLeft(justAdded(words)).dy,
      ];
      expect(rows, orderedEquals([...rows]..sort()));
      expect(justAdded('One'), findsNothing);
      for (final words in ['Four', 'Three', 'Two']) {
        expect(find.text(words), findsOneWidget);
        expect(
          find.descendant(of: group, matching: doNowOf(words)),
          findsOneWidget,
        );
      }
      expect(
        tester.getRect(group).top,
        greaterThan(
          tester.getRect(find.byKey(const ValueKey('tasks-pair'))).bottom,
        ),
      );
      expect(
        tester.getRect(group).bottom,
        lessThan(tester.getTopLeft(find.text('Up next')).dy),
      );
      // 8 errands and One: two on the card, five in Up next, two folded.
      expect(find.text('2 more tasks'), findsOneWidget);
      expect(find.text('Added to the end of the list'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await pumpScreen(tester);
      expect(justAdded('Four'), findsOneWidget);

      await tester.tap(doNowOf('Four'));
      await settle(tester);
      expect(onDoNow(), 'Four');
      expect(justAdded('Four'), findsNothing);
      expect(justAdded('Three'), findsOneWidget);
    });

    testWidgets('Do now while adding: its button beside ↵ Add, and ⌘↵ in the '
        'field, add the task as Do now; with the field empty ⌘↵ there '
        'finishes nothing', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester);
      addFocus.requestFocus();
      await tester.pump();
      expect(find.byKey(const ValueKey('tasks-add-do-now')), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('tasks-add-field')),
        'Call the bank',
      );
      await tester.pump();
      final add = tester.getRect(
        find.byKey(const ValueKey('tasks-add-button')),
      );
      final doNow = tester.getRect(
        find.byKey(const ValueKey('tasks-add-do-now')),
      );
      expect(doNow.right, lessThanOrEqualTo(add.left));
      expect(doNow.center.dy, closeTo(add.center.dy, 1));
      expect(find.text('⌘↵ Do now'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tasks-add-do-now')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(tester);
      expect(onDoNow(), 'Call the bank');
      expect(find.text('Just added'), findsNothing);

      addFocus.requestFocus();
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('tasks-add-field')),
        'Water the plants',
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(tester);
      expect(onDoNow(), 'Water the plants');
      expect(item('Call the bank').dotted, isTrue);

      final open = tasks.read().open.length;
      addFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(tester);
      expect(onDoNow(), 'Water the plants');
      expect(tasks.read().open.length, open);
    });

    testWidgets('on a computer Do now shows on a row on hover, quietly, and '
        'starts it; the old Do now comes back once it is done', (tester) async {
      await setUpTasks(tester, errands);
      tasks.startWith(item('Send the report'));
      await pumpScreen(tester);
      expect(doNowOf('Pay the rent'), findsNothing);
      await hoverOn(tester, find.text('Pay the rent'));
      expect(doNowOf('Pay the rent'), findsOneWidget);
      expect(
        find.descendant(
          of: doNowOf('Pay the rent'),
          matching: find.text('Do now'),
        ),
        findsOneWidget,
      );
      await tester.tap(doNowOf('Pay the rent'));
      await settle(tester);
      expect(onDoNow(), 'Pay the rent');
      await tester.runAsync(() => tasks.finish(item('Pay the rent')));
      await settle(tester);
      expect(onDoNow(), 'Send the report');
    });

    testWidgets('a phone shows Just added with its Do now, and keeps Do now '
        'off the other rows', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, phone: true);
      await add(tester, 'Buy stamps');
      addFocus.unfocus();
      await settle(tester);
      expect(justAdded('Buy stamps'), findsOneWidget);
      expect(doNowOf('Buy stamps'), findsOneWidget);
      expect(doNowOf('Pay the rent'), findsNothing);
      await tester.tap(doNowOf('Buy stamps'));
      await settle(tester);
      expect(onDoNow(), 'Buy stamps');
    });
  });

  group('a new task the card shows has no toast (KAP-1095)', () {
    Future<void> add(WidgetTester tester, String words) async {
      addFocus.requestFocus();
      await tester.pump();
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('tasks-add-field')),
        words,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump();
    }

    for (final phone in [false, true]) {
      final on = phone ? 'a phone' : 'a computer';

      testWidgets('on $on, a first task is Do now, with no toast', (
        tester,
      ) async {
        await setUpTasks(tester, 'Errands');
        await pumpScreen(tester, phone: phone);
        await add(tester, 'Book the dentist');
        await settle(tester);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('tasks-do-now')),
            matching: find.text('Book the dentist'),
          ),
          findsOneWidget,
        );
        expect(find.text('Added to the end of the list'), findsNothing);
      });

      testWidgets('on $on, a second task is one of the pair, with no toast', (
        tester,
      ) async {
        await setUpTasks(tester, 'Errands\n☐ Pay the rent');
        await pumpScreen(tester, phone: phone);
        await add(tester, 'Book the dentist');
        await settle(tester);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('tasks-pair')),
            matching: find.text('Book the dentist'),
          ),
          findsOneWidget,
        );
        expect(find.text('Added to the end of the list'), findsNothing);
      });

      testWidgets('on $on, a task for a note the filter hides keeps the '
          'toast', (tester) async {
        await setUpTasks(tester, 'Errands\n☐ Pay the rent');
        notes.create(body: 'Garden\n☐ Weed the beds');
        await tasks.reconcileNow();
        final errands = item('Pay the rent').note.id;
        final garden = item('Weed the beds').note.id;
        await pumpScreen(
          tester,
          phone: phone,
          filter: TaskFilter.note(errands),
          onFilter: (_) {},
        );
        addFocus.requestFocus();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tasks-note-picker')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('task-note-choice-$garden')));
        await tester.pumpAndSettle();
        await add(tester, 'Buy compost');
        expect(item('Buy compost').note.id, garden);
        expect(find.text('Added to the end of the list'), findsOneWidget);
        await settle(tester);
      });
    }
  });

  group('the band', () {
    Future<void> pumpBand(WidgetTester tester, {ThemeData? theme}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme ?? KapyTheme.dark(),
          home: Scaffold(
            body: Row(
              children: [
                TasksTodayCrumb(title: 'Today', now: clock),
                const Spacer(),
                TasksBandActions(
                  controller: tasks,
                  filter: const TaskFilter.all(),
                  onChooseAgain: () => tasks.chooseAgain(),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('Find a task sits beside the count, with its tooltip '
        '(KAP-1090)', (tester) async {
      await setUpTasks(tester, errands);
      var found = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Row(
              children: [
                const Spacer(),
                TasksBandActions(
                  controller: tasks,
                  filter: const TaskFilter.all(),
                  onChooseAgain: () {},
                  onFind: () => found++,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      final button = find.byKey(const ValueKey('tasks-find'));
      expect(find.byTooltip('Find a task'), findsOneWidget);
      expect(
        tester.getTopLeft(button).dx,
        greaterThan(
          tester.getTopRight(find.byKey(const ValueKey('tasks-done-today'))).dx,
        ),
      );
      await tester.tap(button);
      expect(found, 1);
    });

    testWidgets('Today and the date, how much is done today, and Choose again '
        'only while something is chosen', (tester) async {
      await setUpTasks(tester, errands);
      await pumpBand(tester);
      expect(find.text('Tue 17'), findsOneWidget);
      expect(find.text('0 of 4 done today'), findsOneWidget);
      expect(find.byKey(const ValueKey('tasks-choose-again')), findsNothing);

      tasks.keepChoice(tasks.choiceIn(null).stage as PairStage);
      await tester.pump();
      expect(find.byKey(const ValueKey('tasks-choose-again')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tasks-choose-again')));
      await tester.pump();
      expect(tasks.read().open.any((i) => i.dotted), isFalse);
      expect(find.byKey(const ValueKey('tasks-choose-again')), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
    });

    testWidgets('with less room than it needs whole, the date gives way, and '
        "a note's name shortens no further than Today", (tester) async {
      final now = DateTime(2026, 11, 17, 9);
      late BuildContext context;
      var shortest = 0.0;
      Future<void> band(TasksTodayCrumb crumb, double less) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: Builder(
                builder: (inside) {
                  context = inside;
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        final width = crumb.leastWidth(context) - less;
        shortest = crumb.shortestWidth(context);
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(width: width, child: crumb),
              ),
            ),
          ),
        );
      }

      final today = TasksTodayCrumb(title: 'Today', now: now);
      await band(today, 0);
      expect(find.text('Tue 17'), findsOneWidget);
      await band(today, 1);
      expect(find.text('Tue 17'), findsNothing);
      expect(find.text('Today'), findsOneWidget);
      expect(
        tester.getSize(find.text('Today')).width,
        greaterThanOrEqualTo(shortest - 1),
      );

      const name = 'Quarterly planning with the whole team';
      final named = TasksTodayCrumb(title: name, now: now);
      for (final less in [0.0, 1.0]) {
        await band(named, less);
        expect(find.text('Tue 17'), less == 0 ? findsOneWidget : findsNothing);
        expect(
          tester.getSize(find.text(name)).width,
          greaterThanOrEqualTo(shortest - 1),
        );
      }
    });

    for (final theme in [KapyTheme.dark(), KapyTheme.light()]) {
      testWidgets("${theme.brightness.name}: the pie's ring is the board's, "
          '1.5 wide, the quiet ink on dark, where the off track vanished on '
          'the page, and the secondary ink on light (2L9H-0, 2L2Y-0)', (
        tester,
      ) async {
        await setUpTasks(tester, errands);
        await pumpBand(tester, theme: theme);

        final palette = theme.extension<CalcPalette>()!;
        expect(
          tester.renderObject(
            find.descendant(
              of: find.byType(ChecklistPie),
              matching: find.byType(CustomPaint),
            ),
          ),
          paints..circle(
            radius: 6.25,
            color: theme.brightness == Brightness.dark
                ? palette.textTertiary
                : palette.textSecondary,
            strokeWidth: 1.5,
            style: PaintingStyle.stroke,
          ),
        );
        await settle(tester);
      });
    }
  });

  group('over an empty list', () {
    const bandCount = ValueKey('tasks-done-today');
    const phoneCount = ValueKey('tasks-done-count');

    testWidgets('the band has no count or pie, and the first task brings '
        'them back', (tester) async {
      await setUpTasks(tester, 'Errands\n☑ Done');
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: TasksBandActions(
              controller: tasks,
              filter: const TaskFilter.all(),
              onChooseAgain: () {},
            ),
          ),
        ),
      );
      expect(find.byKey(bandCount), findsNothing);
      expect(find.byType(ChecklistPie), findsNothing);

      notes.create(body: 'Chores\n☐ One');
      await tester.runAsync(tasks.reconcileNow);
      await tester.pump();
      expect(find.text('0 of 1 done today'), findsOneWidget);
      expect(find.byType(ChecklistPie), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
    });

    testWidgets("a phone's blank page has no Today line, only No tasks yet "
        'in Geist in the middle, and the first task brings Today and its '
        'count back (2O5P-0)', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await setUpTasks(tester, 'Errands\n☑ Done');
      await pumpScreen(tester, phone: true, size: const Size(393, 752));
      expect(find.text('Today'), findsNothing);
      expect(find.byKey(phoneCount), findsNothing);
      expect(find.textContaining('of 0 done'), findsNothing);
      expect(find.text('Nothing on the list.'), findsNothing);
      final title = find.text('No tasks yet');
      final hint = find.text('Tap + to add a task.');
      expect(title, findsOneWidget);
      expect(hint, findsOneWidget);
      final style = tester.widget<Text>(title).style!;
      expect(style.fontFamily, AppFonts.ui);
      expect(style.fontSize, 17);
      final screen = tester.getRect(find.byType(TasksScreen));
      expect(screen.height, 752);
      expect(tester.getCenter(title).dx, closeTo(screen.center.dx, 0.5));
      expect(tester.getCenter(hint).dx, closeTo(screen.center.dx, 0.5));
      final middle =
          (tester.getRect(title).top + tester.getRect(hint).bottom) / 2;
      expect(
        middle,
        closeTo((screen.top + screen.bottom - 40) / 2, 1),
        reason:
            "centred on the page, with no search row now (KAP-1000), over 40 "
            "of padding at the page's foot (2O9L-0)",
      );

      notes.create(body: 'Chores\n☐ One');
      await tester.runAsync(tasks.reconcileNow);
      await settle(tester);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('0 of 1 done'), findsOneWidget);
      expect(title, findsNothing);
    });

    testWidgets('with the keyboard up over a page shorter than half the '
        'screen, No tasks yet stays on it, centred, and a drag that starts '
        'on it still reaches the list', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 500);
      addTearDown(tester.view.reset);
      await setUpTasks(tester, 'Errands\n☑ Done');
      await pumpScreen(tester, phone: true, size: const Size(393, 852));

      final page = tester.getRect(find.byType(TasksScreen));
      expect(page.height, lessThan(852 / 2));
      final title = tester.getRect(find.text('No tasks yet'));
      final hint = tester.getRect(find.text('Tap + to add a task.'));
      expect(title.top, greaterThanOrEqualTo(page.top));
      expect(hint.bottom, lessThanOrEqualTo(page.bottom));
      expect(
        (title.top + hint.bottom) / 2,
        closeTo((page.top + page.bottom - 40) / 2, 1),
      );
      expect(title.center.dx, closeTo(page.center.dx, 0.5));

      final scrollable = find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      final hits = tester
          .hitTestOnBinding(title.center)
          .path
          .map((entry) => entry.target)
          .toList();
      expect(
        hits,
        contains(
          tester.renderObject(
            find
                .descendant(
                  of: scrollable,
                  matching: find.byType(RawGestureDetector),
                )
                .first,
          ),
        ),
      );
      await settle(tester);
    });
  });

  for (final width in [400.0, 640.0]) {
    testWidgets('the window composer at $width wide, with a time and a long '
        'note, keeps ↵ Add inside its card at the right end, Do now beside '
        'it, and the note its full 200 where there is room', (tester) async {
      const title = 'Weekly planning with the design and product teams';
      await setUpTasks(tester, '$title\n☐ One');
      await pumpScreen(tester, size: Size(width, 800), textScale: 1.5);
      addFocus.requestFocus();
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('tasks-add-field')),
        'Pack',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tasks-note-picker')));
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .byKey(ValueKey('task-note-choice-${notes.allNotes.first.id}'))
            .last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tasks-add-when')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('when-save')).first);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final row = tester.getRect(find.byKey(const ValueKey('tasks-add-row')));
      final add = tester.getRect(
        find.byKey(const ValueKey('tasks-add-button')),
      );
      expect(add.right, row.right - 8);
      final picker = tester.getRect(
        find.byKey(const ValueKey('tasks-note-picker')),
      );
      final doNow = tester.getRect(
        find.byKey(const ValueKey('tasks-add-do-now')),
      );
      expect(doNow.right, lessThanOrEqualTo(add.left));
      expect(picker.right, lessThanOrEqualTo(doNow.left));
      if (width == 640) expect(picker.width, 200);
      await settle(tester);
    });
  }

  group('on a phone', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);

    Finder phoneBox(TaskItem item) =>
        find.byKey(ValueKey('phone-task-box-${item.id}'));

    Finder words(TaskItem item) => find.descendant(
      of: find.byKey(ValueKey('phone-task-${item.id}')),
      matching: find.text(item.words),
    );

    testWidgets("Up next's circles line up with its heading and the pair's "
        'panel, at the start of their 44 pt targets, and a tap at the '
        'target\'s outer edge ticks', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, phone: true);
      final heading = tester.getRect(find.text('Up next'));
      final panel = tester.getRect(find.byKey(const ValueKey('tasks-pair')));
      final open = tasks.read().open.firstWhere(
        (item) => phoneBox(item).evaluate().isNotEmpty,
      );
      final tick = tester.getRect(
        find.descendant(of: phoneBox(open), matching: find.byType(TaskTick)),
      );
      expect(tick.left, moreOrLessEquals(heading.left, epsilon: 0.5));
      expect(tick.size, const Size(20, 20), reason: "the board's circle");
      expect(tick.left, moreOrLessEquals(panel.left, epsilon: 0.5));
      final target = tester.getRect(phoneBox(open));
      expect(target.size, const Size(44, 44));
      expect(target.left, moreOrLessEquals(panel.left, epsilon: 0.5));
      expect(
        tester.getRect(find.byKey(ValueKey('phone-task-${open.id}'))).right,
        moreOrLessEquals(panel.right, epsilon: 0.5),
        reason: "the row's end stays at the page's",
      );
      await tester.tapAt(target.centerLeft + const Offset(2, 0));
      await settle(tester);
      expect(tasks.read().done.map((item) => item.id), contains(open.id));
    });

    testWidgets("Done's untick is the open rows' 44 pt target, in their "
        'place, with the words where theirs start', (tester) async {
      await setUpTasks(tester, errands);
      final rent = item('Pay the rent');
      await tester.runAsync(() => tasks.setDone(rent, done: true));
      await pumpScreen(tester, phone: true);
      final open = tasks.read().open.firstWhere(
        (item) => phoneBox(item).evaluate().isNotEmpty,
      );
      final openBox = tester.getRect(phoneBox(open));
      final openWords = tester.getRect(words(open)).left;

      await pumpScreen(tester, phone: true, filter: const TaskFilter.done());
      final doneBox = tester.getRect(box('Pay the rent'));
      expect(doneBox.size, const Size(44, 44));
      expect(doneBox.left, openBox.left);
      expect(tester.getRect(find.text('Pay the rent')).left, openWords);
      await tester.tap(box('Pay the rent'));
      await settle(tester);
      expect(tasks.read().open.last.words, 'Pay the rent');
    });

    testWidgets('a task sent to the end shows ↺ with what it means', (
      tester,
    ) async {
      await setUpTasks(tester, errands);
      final item = tasks.read().open.first;
      tasks.doNow(item);
      tasks.notFinished(item);
      tasks.doNow(tasks.read().open.firstWhere((other) => other.id != item.id));
      await pumpScreen(tester, phone: true);
      expect(
        find.descendant(
          of: find.byKey(ValueKey('phone-task-${item.id}')),
          matching: find.byTooltip('Not finished, moved to the end'),
        ),
        findsOneWidget,
      );
      await settle(tester);
    });

    testWidgets('Today with its date and count, the pair as two stacked cards '
        'you tap with "or" between, and Stop choosing under them; no keys', (
      tester,
    ) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, phone: true);

      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Tue 17'), findsOneWidget);
      expect(find.text('0 of 4 done'), findsOneWidget);
      expect(find.byType(Keycap), findsNothing);
      expect(find.text('←'), findsNothing);
      expect(find.text('esc'), findsNothing);
      expect(find.text('↵'), findsNothing);
      expect(find.text('Pick'), findsNWidgets(2));
      expect(find.text('2 of 4 seen'), findsOneWidget);
      expect(
        find.text(
          'Tasks shows two at a time. Tap the more important one. The most '
          'important becomes Do now.',
        ),
        findsOneWidget,
      );
      expect(find.text('Nothing comes off your list.'), findsOneWidget);
      final left = tester.getRect(
        find.byKey(const ValueKey('tasks-pair-left')),
      );
      final right = tester.getRect(
        find.byKey(const ValueKey('tasks-pair-right')),
      );
      final start = tester.getRect(find.byKey(const ValueKey('tasks-start')));
      expect(right.top, greaterThan(left.bottom));
      expect(start.top, greaterThan(right.bottom));
      expect(start.height, greaterThanOrEqualTo(44));

      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await settle(tester);
      expect(inPair('left', 'Book flights'), findsOneWidget);
      expect(find.text('Up next'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('in the sheet over a note: Today and the count, then Do now '
        'first and the list, with Add a task resting at its foot', (
      tester,
    ) async {
      await setUpTasks(tester, errands);
      tasks.dot(tasks.read().open[2]);
      tasks.doNow(tasks.read().open[0]);
      await tester.binding.setSurfaceSize(const Size(393, 520));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: TasksScreen(
              prefs: prefs,
              controller: tasks,
              filter: const TaskFilter.all(),
              addFocus: addFocus,
              labelOf: (note) => note.title,
              onOpenNote: (_) {},
              onOpenDone: () {},
              phone: true,
              sheet: true,
              scrollController: scroll,
            ),
          ),
        ),
      );
      await settle(tester);
      final add = find.byKey(const ValueKey('tasks-add-row'));
      expect(add, findsOneWidget);
      expect(tester.getRect(add).bottom, greaterThan(520 - 60));
      expect(find.byKey(const ValueKey('tasks-add-description')), findsNothing);
      expect(find.text('0 of 4 done'), findsOneWidget);
      final today = tester.getRect(find.text('Today'));
      final card = tester.getRect(find.byKey(const ValueKey('tasks-do-now')));
      expect(today.top, lessThan(8));
      expect(card.top - today.bottom, lessThan(24));
      expect(find.text('Up next'), findsOneWidget);
      expect(scroll.hasClients, isTrue);
      await settle(tester);
    });

    testWidgets(
      'the pair is a grey panel at radius 18 with no ring, its two cards '
      'on it, 16 in at the top, sides and bottom (KAP-1067)',
      (tester) async {
        await setUpTasks(tester, errands);
        await pumpScreen(tester, phone: true);

        final pair = find.byKey(const ValueKey('tasks-pair'));
        expect(
          find.descendant(of: pair, matching: find.text('First on your list')),
          findsOneWidget,
        );
        final card = tester.widget<Container>(pair);
        expect(
          card.padding,
          const EdgeInsets.fromLTRB(16, 16, 16, 3),
          reason:
              'Stop choosing\'s 44 pt target holds the other 13 at the bottom',
        );
        expect(
          tester.getRect(pair).bottom -
              tester.getRect(find.text('Stop choosing')).bottom,
          16,
        );
        final fill = card.decoration! as BoxDecoration;
        expect(fill.borderRadius, BorderRadius.circular(18));
        expect(fill.color, KapyTheme.darkPalette.trackBackground);
        expect(fill.boxShadow, isNull);
        final option = tester.widget<Container>(
          find
              .descendant(
                of: find.byKey(const ValueKey('tasks-pair-left')),
                matching: find.byType(Container),
              )
              .first,
        );
        expect(
          (option.decoration! as BoxDecoration).color,
          KapyTheme.darkPalette.cardBackground,
          reason: 'each card on the panel',
        );
        await settle(tester);
      },
    );

    testWidgets('the composer over the keyboard (Phone 2): the title, a '
        'quiet Description, then When and the note on a 30 high, radius 7 '
        'control fill, and the arrow at the right end, grey until there are '
        'words', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, phone: true);
      addFocus.requestFocus();
      await tester.pump();
      await tester.pump();

      final palette = KapyTheme.darkPalette;
      final row = find.byKey(const ValueKey('tasks-add-row'));
      final field = find.byKey(const ValueKey('tasks-add-field'));
      final description = find.byKey(const ValueKey('tasks-add-description'));
      final when = find.byKey(const ValueKey('tasks-add-when'));
      final picker = find.byKey(const ValueKey('tasks-note-picker'));
      final add = find.byKey(const ValueKey('tasks-add-button'));
      expect(
        tester.widget<TextField>(description).decoration?.hintText,
        'Description',
      );
      expect(
        tester.getRect(description).top,
        greaterThanOrEqualTo(tester.getRect(field).bottom),
      );
      expect(
        tester.getRect(when).top,
        greaterThanOrEqualTo(tester.getRect(description).bottom),
      );
      expect(
        tester.getCenter(picker).dy,
        closeTo(tester.getCenter(when).dy, 1),
      );
      expect(
        find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (w) => w is KapyIcon && w.icon == KapyIcons.addRounded,
          ),
        ),
        findsNothing,
      );
      final chip = find
          .descendant(of: picker, matching: find.byType(Container))
          .first;
      final control =
          tester.widget<Container>(chip).decoration! as BoxDecoration;
      expect(tester.getSize(chip).height, 30);
      expect(control.borderRadius, BorderRadius.circular(7));
      expect(control.color, palette.controlBackground);
      expect(tester.getSize(add), const Size.square(44));
      expect(
        tester.getRect(row).right - tester.getRect(add).right,
        lessThanOrEqualTo(8),
      );
      Color arrow() =>
          (tester
                      .widget<Container>(
                        find
                            .descendant(
                              of: add,
                              matching: find.byType(Container),
                            )
                            .first,
                      )
                      .decoration!
                  as BoxDecoration)
              .color!;
      expect(arrow(), isNot(palette.accentFill));
      await tester.enterText(field, 'Pack');
      await tester.pump();
      expect(arrow(), palette.accentFill);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(tasks.read().open.map((item) => item.words), contains('Pack'));
      expect(addFocus.hasFocus, isTrue, reason: 'ready for the next one');
      await settle(tester);
    });

    testWidgets('a phone composer keeps its field, and so the keyboard, as '
        'it opens around the + focus', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, phone: true);
      addFocus.requestFocus();
      await tester.pump();
      final field = find.descendant(
        of: find.byKey(const ValueKey('tasks-add-field'), skipOffstage: false),
        matching: find.byType(EditableText, skipOffstage: false),
        skipOffstage: false,
      );
      final first = tester.state(field);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('tasks-add-description')), findsOne);
      expect(tester.state(field), same(first));
      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      await settle(tester);
    });

    testWidgets('When on a phone hands the composer back with its words, '
        'though the keyboard went down under the sheet', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, phone: true);
      final keyboard = FakeViewPadding(
        bottom: 300 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
      final field = find.byKey(const ValueKey('tasks-add-field'));
      addFocus.requestFocus();
      await tester.pump();
      tester.view.viewInsets = keyboard;
      await tester.pumpAndSettle();
      await tester.enterText(field, 'Pack');
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('tasks-add-when')));
      await tester.pump();
      expect(addFocus.hasFocus, isFalse, reason: 'the sheet takes the keys');
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('when-save')).first);
      await tester.pump();
      await tester.pump();
      tester.view.viewInsets = keyboard;
      await tester.pumpAndSettle();
      expect(addFocus.hasFocus, isTrue);
      expect(field.hitTestable(), findsOneWidget);
      expect(tester.widget<TextField>(field).controller!.text, 'Pack');

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(addFocus.hasFocus, isFalse, reason: 'the keyboard put away');
      await settle(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    for (final scale in [2.0, 3.1]) {
      testWidgets('at $scale× text the note picker keeps its whole name, under '
          'the field inside the row (KAP-468)', (tester) async {
        await setUpTasks(tester, errands);
        await pumpScreen(
          tester,
          phone: true,
          textScale: scale,
          size: const Size(393, 2600),
        );
        addFocus.requestFocus();
        await tester.pump();
        await tester.pump();

        final row = tester.getRect(find.byKey(const ValueKey('tasks-add-row')));
        final field = tester.getRect(
          find.byKey(const ValueKey('tasks-add-field')),
        );
        final picker = find.byKey(const ValueKey('tasks-note-picker'));
        final label = tester.renderObject<RenderParagraph>(
          find.descendant(of: picker, matching: find.byType(RichText)).first,
        );
        final whole = TextPainter(
          text: label.text,
          textDirection: TextDirection.ltr,
          textScaler: label.textScaler,
        )..layout();
        expect(tester.takeException(), isNull);
        expect(label.size.width, greaterThanOrEqualTo(whole.width - 0.5));
        expect(tester.getRect(picker).top, greaterThanOrEqualTo(field.bottom));
        expect(tester.getRect(picker).right, lessThanOrEqualTo(row.right));
        expect(tester.getRect(picker).bottom, lessThanOrEqualTo(row.bottom));
        final fill = find
            .descendant(of: picker, matching: find.byType(Container))
            .first;
        expect(
          row.bottom - tester.getRect(fill).bottom,
          greaterThanOrEqualTo(6),
          reason: 'the chip floats inside the row',
        );
        whole.dispose();
        await settle(tester);
      });
    }

    for (final scale in [1.0, 2.0, 3.1]) {
      testWidgets('at $scale× text the pair heading wraps only between words, '
          'with its count beside it up to 1.5× and under it above (KAP-478)', (
        tester,
      ) async {
        await setUpTasks(tester, errands);
        await pumpScreen(
          tester,
          phone: true,
          textScale: scale,
          size: const Size(393, 2600),
        );

        final pair = find.byKey(const ValueKey('tasks-pair'));
        final card = tester.getRect(pair);
        final title = find.descendant(
          of: pair,
          matching: find.text('Which is more important?'),
        );
        final heading = tester.renderObject<RenderParagraph>(title);
        final count = tester.getRect(
          find
              .descendant(of: pair, matching: find.textContaining(' seen'))
              .last,
        );
        final headingRect = tester.getRect(title);
        final longest = TextPainter(
          text: TextSpan(text: 'important?', style: heading.text.style),
          textDirection: TextDirection.ltr,
          textScaler: heading.textScaler,
        )..layout();
        expect(tester.takeException(), isNull);
        expect(
          heading.size.width,
          greaterThanOrEqualTo(longest.width),
          reason: 'the heading has room for its longest word',
        );
        expect(count.right, lessThanOrEqualTo(card.right));
        if (scale <= 1.5) {
          expect(count.left, greaterThanOrEqualTo(headingRect.right));
          expect(count.top, lessThan(headingRect.bottom));
        } else {
          expect(count.top, greaterThanOrEqualTo(headingRect.bottom - 0.5));
          expect(
            count.left,
            lessThan(headingRect.left + 24),
            reason: 'the count starts under the heading, after its pie',
          );
        }
        longest.dispose();
        await settle(tester);
      });
    }

    testWidgets('at SE width a tap moves nothing on the card: the last pair '
        'keeps Stop choosing and its foot wraps like the one before; then a '
        'new task in sight shows by its wash alone, with no notice line', (
      tester,
    ) async {
      await setUpTasks(tester, 'Errands\n☐ Zero\n☐ One\n☐ Two\n☐ Three');
      // SE width, a little taller than an SE, so the new task's row clears
      // the add field under Up next's heading.
      await pumpScreen(tester, phone: true, size: const Size(320, 620));
      await tester.tap(find.byKey(const ValueKey('tasks-pair-left')));
      await settle(tester);
      final pair = find.byKey(const ValueKey('tasks-pair'));
      final start = find.byKey(const ValueKey('tasks-start'));
      Finder foot(String text) =>
          find.descendant(of: pair, matching: find.text(text));
      final before = foot(
        'Nothing comes off your list. Earlier picks wait in Up next.',
      );
      expect(before, findsOneWidget);
      final card = tester.getRect(pair);
      final footHeight = tester.getSize(before).height;
      final startRect = tester.getRect(start);

      await tester.tap(find.byKey(const ValueKey('tasks-pair-left')));
      await settle(tester);
      expect(find.text('Last one'), findsOneWidget);
      final last = foot(
        'Nothing comes off your list. Your pick becomes Do now.',
      );
      expect(last, findsOneWidget);
      expect(tester.getSize(last).height, footHeight);
      expect(tester.getRect(start), startRect);
      expect(tester.getRect(pair), card);

      await tester.tap(find.byKey(const ValueKey('tasks-pair-left')));
      await settle(tester);
      await tester.runAsync(() => tasks.setDone(item('Three'), done: true));
      await settle(tester);
      final doNow = tester.getRect(find.byKey(const ValueKey('tasks-do-now')));
      final rows = {
        for (final i in tasks.read().open)
          if (!i.doNow) i.id: tester.getTopLeft(words(i)),
      };

      addFocus.requestFocus();
      await tester.pump();
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('tasks-add-field')),
        'Four',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump();
      expect(find.text('Added to the end of the list'), findsNothing);
      expect(tester.getRect(find.byKey(const ValueKey('tasks-do-now'))), doNow);
      // Just added stands between the card and Up next (KAP-1090), so the
      // rows under it move down together, each its own height.
      final shift =
          tester
              .getTopLeft(
                words(
                  tasks.read().open.firstWhere((i) => i.id == rows.keys.first),
                ),
              )
              .dy -
          rows.values.first.dy;
      for (final MapEntry(:key, :value) in rows.entries) {
        final row = tasks.read().open.firstWhere((i) => i.id == key);
        expect(tester.getTopLeft(words(row)), value.translate(0, shift));
      }
      expect(words(item('Four')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tasks-just-added')),
          matching: find.text('Four'),
        ),
        findsOneWidget,
      );
      await settle(tester);
    });

    testWidgets('Do now puts Done first, then Not finished', (tester) async {
      await setUpTasks(tester, errands);
      tasks.doNow(tasks.read().open[0]);
      await pumpScreen(tester, phone: true);
      final done = tester.getRect(find.byKey(const ValueKey('tasks-done')));
      final notFinished = tester.getRect(
        find.byKey(const ValueKey('tasks-not-finished')),
      );
      expect(done.left, lessThan(notFinished.left));
      expect(done.height, greaterThanOrEqualTo(44));
      expect(find.text('⌘↵'), findsNothing);
      await settle(tester);
    });

    testWidgets('a checked row stays in its place, checked in the quiet ink, '
        'and unchecks again where it is', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, phone: true);
      final rent = item('Pay the rent');
      final at = tester.getTopLeft(phoneBox(rent));
      final ink = TaskInk.of(tester.element(phoneBox(rent)));

      await tester.tap(phoneBox(rent));
      await settle(tester);
      expect(tasks.read().open.length, 3);
      final done = tester.widget<Text>(words(rent));
      expect(done.style?.decoration, isNot(TextDecoration.lineThrough));
      expect(done.style?.color, ink.quiet);
      expect(tester.getTopLeft(phoneBox(rent)), at);

      await tester.tap(phoneBox(rent));
      await settle(tester);
      expect(tasks.read().open.length, 4);
      expect(tasks.read().open.last.words, 'Pay the rent');
      expect(tester.getTopLeft(phoneBox(item('Pay the rent'))), at);
      await settle(tester);
    });

    testWidgets('the rows lose their lines, and the note reads 13 on 18 in '
        'the quiet ink', (tester) async {
      await setUpTasks(tester, errands);
      await pumpScreen(tester, phone: true);
      final row = find.byKey(ValueKey('phone-task-${item('Pay the rent').id}'));
      final palette = tester.element(row).palette;

      expect([
        for (final box in tester.widgetList<Container>(
          find.descendant(of: row, matching: find.byType(Container)),
        ))
          if (box.decoration case BoxDecoration(
            border: Border(:final top, :final bottom),
          ) when top == BorderSide.none && bottom != BorderSide.none)
            box,
      ], isEmpty);
      final note = tester
          .widgetList<Text>(
            find.descendant(of: row, matching: find.byType(Text)),
          )
          .firstWhere((text) => text.data == 'Errands')
          .style!;
      expect(note.fontFamily, AppFonts.ui);
      expect(note.fontSize, 13);
      expect(note.height, 18 / 13);
      expect(note.color, palette.textTertiary);
      await settle(tester);
    });

    testWidgets('a tap on the words opens its Task sheet, its Note row opens '
        'the note; a long press opens the row menu', (tester) async {
      await setUpTasks(tester, errands);
      String? opened;
      await pumpScreen(tester, phone: true, onOpenNote: (id) => opened = id);
      final rent = item('Pay the rent');

      await tester.tap(words(rent));
      await settle(tester);
      expect(find.byType(TaskEditor), findsOneWidget);
      expect(opened, isNull);

      await tester.tap(find.byKey(const ValueKey('task-note-row')));
      await settle(tester);
      expect(find.byType(TaskEditor), findsNothing);
      expect(opened, rent.note.id);

      await tester.longPress(words(rent));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-menu-Open task')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('task-menu-Pick')));
      await settle(tester);
      expect(item('Pay the rent').dotted, isTrue);
      await settle(tester);
    });

    for (final scale in [1.0, 1.3, 2.0]) {
      for (final size in [const Size(393, 852), const Size(320, 568)]) {
        testWidgets('holds at ${scale}x text on ${size.width.toInt()} points', (
          tester,
        ) async {
          await setUpTasks(
            tester,
            'Errands\n☐ Ask Ana which Sintra palace to skip before the trip\n'
            '☐ Renew passport before the trip\n☐ Book the Sintra train '
            'tickets\n☐ Call Arjun',
          );
          await pumpScreen(tester, phone: true, textScale: scale, size: size);
          await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
          await settle(tester);
          clock = clock.add(const Duration(days: 15));
          tasks.startWith(item('Renew passport before the trip'));
          await settle(tester);
          expect(find.byKey(const ValueKey('tasks-do-now')), findsOneWidget);
          expect(find.text('Still want this?'), findsNothing);
          expect(tester.takeException(), isNull);
          await settle(tester);
        });
      }
    }
  });

  group('goldens', () {
    Future<void> canonical(WidgetTester tester, {DateTime? at}) async {
      final morning = at ?? DateTime(2026, 11, 19, 9);
      await setUpTasks(
        tester,
        'Lisbon trip\n☐ Ask Ana which Sintra palace to skip\n'
        '☐ Renew passport before the trip\n☐ Book the Sintra train tickets',
        at: DateTime(2026, 11, 3, 10),
      );
      clock = morning;
      tasks.keep(item('Ask Ana which Sintra palace to skip'));
      tasks.keep(item('Book the Sintra train tickets'));
      notes.create(body: 'Tasks\n☐ Call Arjun');
      await tester.runAsync(tasks.reconcileNow);
      notes.create(body: 'Quote for the deck\n☐ Book the room');
      await tester.runAsync(tasks.reconcileNow);
      notes.create(
        body:
            'Call with Arjun\n☐ Send the deck\n'
            '  Slides 1 to 6 are done. The charts need the new numbers from '
            'Finance.',
      );
      await tester.runAsync(tasks.reconcileNow);
    }

    Future<void> golden(WidgetTester tester, String name) async {
      await pumpScreen(tester, size: const Size(760, 900));
      await settle(tester);
      await expectLater(
        find.byType(TasksScreen),
        matchesGoldenFile('goldens/tasks_$name.png'),
      );
    }

    PairStage pair() => tasks.choiceIn(null).stage as PairStage;

    testWidgets('D1 morning, the first pair', (tester) async {
      await canonical(tester);
      await golden(tester, 'd1_first_pair');
      await settle(tester);
    });

    for (final increaseContrast in [false, true]) {
      testWidgets('D1 on a phone in Midnight, increaseContrast: '
          '$increaseContrast', (tester) async {
        await canonical(tester);
        await pumpScreen(
          tester,
          phone: true,
          theme: KapyTheme.dark(
            theme: AppTheme.midnight,
            increaseContrast: increaseContrast,
          ),
        );
        await settle(tester);
        await expectLater(
          find.byType(TasksScreen),
          matchesGoldenFile(
            'goldens/tasks_pair_midnight${increaseContrast ? '_contrast' : ''}.png',
          ),
        );
        await settle(tester);
      });
    }

    testWidgets('on a phone, Increase contrast turns the hairline round the '
        'pair\'s choices into the theme\'s contrast line, and moves nothing', (
      tester,
    ) async {
      await canonical(tester);
      final rects = <bool, List<Rect>>{};
      for (final increaseContrast in [false, true]) {
        final theme = KapyTheme.dark(
          theme: AppTheme.midnight,
          increaseContrast: increaseContrast,
        );
        await pumpScreen(tester, phone: true, theme: theme);
        await settle(tester);
        final palette = theme.extension<CalcPalette>()!;
        final line = increaseContrast
            ? palette.controlBorder
            : palette.desk.line;
        rects[increaseContrast] = [];
        for (final side in ['tasks-pair-left', 'tasks-pair-right']) {
          final card = find.descendant(
            of: find.byKey(ValueKey(side)),
            matching: find.byType(Container),
          );
          final box = tester.widget<Container>(card.first);
          final borders = [
            (box.decoration as BoxDecoration?)?.border,
            (box.foregroundDecoration as BoxDecoration?)?.border,
          ].nonNulls;
          expect(borders, [
            Border.all(color: line),
          ], reason: '$side, increaseContrast: $increaseContrast');
          rects[increaseContrast]!.addAll([
            tester.getRect(card.first),
            tester.getRect(
              find
                  .descendant(of: card.first, matching: find.byType(Text))
                  .first,
            ),
          ]);
        }
      }
      expect(rects[true], rects[false]);
      await settle(tester);
    });

    testWidgets('on a desktop, Increase contrast adds no outline over the '
        'pair\'s choices: their own border stays the only one', (tester) async {
      await canonical(tester);
      final theme = KapyTheme.dark(
        theme: AppTheme.midnight,
        increaseContrast: true,
      );
      await pumpScreen(tester, theme: theme);
      await settle(tester);
      final line = theme.extension<CalcPalette>()!.controlBorder;
      for (final side in ['tasks-pair-left', 'tasks-pair-right']) {
        final box = tester.widget<Container>(
          find
              .descendant(
                of: find.byKey(ValueKey(side)),
                matching: find.byType(Container),
              )
              .first,
        );
        expect(box.foregroundDecoration, isNull, reason: side);
        expect(
          (box.decoration as BoxDecoration?)?.border,
          Border.all(color: line),
          reason: side,
        );
      }
      await settle(tester);
    });

    testWidgets('Increase contrast outlines the add row and its note chip in '
        "the theme's contrast line, and moves nothing; a phone's add bar is a "
        'plain strip, so only its chip is outlined', (tester) async {
      await canonical(tester);
      for (final phone in [false, true]) {
        final rects = <bool, List<Rect>>{};
        for (final increaseContrast in [false, true]) {
          final theme = KapyTheme.dark(
            theme: AppTheme.midnight,
            increaseContrast: increaseContrast,
          );
          await pumpScreen(tester, phone: phone, theme: theme);
          await settle(tester);
          if (phone) {
            addFocus.requestFocus();
            await tester.pump();
            await tester.pump();
          }
          final line = theme.extension<CalcPalette>()!.controlBorder;
          rects[increaseContrast] = [];
          for (final key in [
            if (!phone) 'tasks-add-row',
            'tasks-note-picker',
          ]) {
            final control = find
                .descendant(
                  of: find.byKey(ValueKey(key)),
                  matching: find.byType(Container),
                  matchRoot: true,
                )
                .first;
            final box = tester.widget<Container>(control);
            final reason =
                '$key, phone: $phone, '
                'increaseContrast: $increaseContrast';
            expect(
              (box.decoration as BoxDecoration?)?.border,
              isNull,
              reason: reason,
            );
            // With it off, the add row keeps its thin line, drawn over it
            // as the contrast line is, so nothing moves between them.
            final thin = key == 'tasks-add-row' && !increaseContrast;
            expect(
              (box.foregroundDecoration as BoxDecoration?)?.border,
              increaseContrast
                  ? Border.all(color: line)
                  : thin
                  ? Border.all(
                      color: theme.extension<CalcPalette>()!.separator,
                      width: 1 / tester.view.devicePixelRatio,
                    )
                  : isNull,
              reason: reason,
            );
            expect(
              (box.foregroundDecoration as BoxDecoration?)?.borderRadius,
              increaseContrast || thin
                  ? (box.decoration as BoxDecoration?)?.borderRadius
                  : isNull,
              reason: reason,
            );
            rects[increaseContrast]!.addAll([
              tester.getRect(control),
              tester.getRect(
                find.descendant(of: control, matching: find.byType(Text)).first,
              ),
            ]);
          }
        }
        expect(rects[true], rects[false], reason: 'phone: $phone');
      }
      await settle(tester);
    });

    testWidgets('D2 morning, mid-pair', (tester) async {
      await canonical(tester);
      tasks.keepChoice(pair());
      tasks.takeNext(pair());
      tasks.keepChoice(pair());
      await golden(tester, 'd2_mid_pair');
      await settle(tester);
    });

    testWidgets('D3 during the day, Do now', (tester) async {
      await canonical(tester);
      tasks.keepChoice(pair());
      tasks.takeNext(pair());
      tasks.keepChoice(pair());
      tasks.keepChoice(pair());
      tasks.takeNext(pair());
      await pumpScreen(tester, size: const Size(760, 900));
      await hoverOn(tester, find.text('Book the room'));
      await settle(tester);
      await expectLater(
        find.byType(TasksScreen),
        matchesGoldenFile('goldens/tasks_d3_do_now.png'),
      );
      await settle(tester);
    });

    testWidgets('D4 after Done, a new task', (tester) async {
      await canonical(tester);
      tasks.keepChoice(pair());
      tasks.takeNext(pair());
      tasks.keepChoice(pair());
      tasks.keepChoice(pair());
      tasks.takeNext(pair());
      clock = DateTime(2026, 11, 19, 9, 58);
      await tester.runAsync(
        () => tasks.add(
          'Split the Acme invoice in two',
          noteId: item('Send the deck').note.id,
        ),
      );
      clock = DateTime(2026, 11, 19, 10, 2);
      final doNow = (tasks.choiceIn(null).stage as DoNowStage).item;
      await tester.runAsync(() => tasks.finish(doNow));
      await golden(tester, 'd4_after_done');
      await settle(tester);
    });

    for (final phone in [false, true]) {
      for (final dark in [true, false]) {
        final name =
            'd6_done_today_${phone ? 'phone' : 'desktop'}_'
            '${dark ? 'dark' : 'light'}';
        testWidgets('D6 the day\'s done tasks stay at the end of Today, '
            'checked and quiet: $name', (tester) async {
          await canonical(tester);
          clock = DateTime(2026, 11, 19, 9, 30);
          await tester.runAsync(
            () => tasks.setDone(item('Call Arjun'), done: true),
          );
          clock = DateTime(2026, 11, 19, 9, 40);
          await tester.runAsync(
            () => tasks.setDone(item('Book the room'), done: true),
          );
          await pumpScreen(
            tester,
            phone: phone,
            theme: dark ? KapyTheme.dark() : KapyTheme.light(),
            size: phone ? null : const Size(760, 900),
          );
          await settle(tester);
          await expectLater(
            find.byType(TasksScreen),
            matchesGoldenFile('goldens/tasks_$name.png'),
          );
          await settle(tester);
        });
      }
    }

    testWidgets('D5 evening, done for today', (tester) async {
      await canonical(tester, at: DateTime(2026, 11, 19, 18, 40));
      for (final words in [
        'Send the deck',
        'Call Arjun',
        'Book the room',
        'Ask Ana which Sintra palace to skip',
      ]) {
        await tester.runAsync(() => tasks.setDone(item(words), done: true));
      }
      tasks.sendToEnd(item('Book the Sintra train tickets'));
      await golden(tester, 'd5_evening');
      await settle(tester);
    });
  });

  testWidgets('with no tasks, Today says where tasks come from, and an empty '
      'Done says what fills it', (tester) async {
    await setUpTasks(tester, 'Groceries\nMilk and eggs');
    await pumpScreen(tester);
    expect(find.text('No tasks yet'), findsOneWidget);
    expect(
      find.text('Type one above, or add a checklist to any note.'),
      findsOneWidget,
    );

    await pumpScreen(tester, filter: const TaskFilter.done());
    expect(find.text('Nothing done yet'), findsOneWidget);
    expect(find.text('Tasks you tick off show up here.'), findsOneWidget);
  });

  testWidgets('a Done with tasks in it says nothing about an empty Done', (
    tester,
  ) async {
    await setUpTasks(tester, 'Errands\n☐ Pay the rent');
    await tester.runAsync(
      () => tasks.setDone(tasks.read().open.first, done: true),
    );
    await pumpScreen(tester, filter: const TaskFilter.done());
    expect(find.text('Nothing done yet'), findsNothing);
    await settle(tester);
  });
}
