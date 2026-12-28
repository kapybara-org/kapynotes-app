import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/calendar/add_to_calendar.dart'
    show copyToCalendarLabel;
import 'package:kapy_notes/ui/tasks/task_menu.dart';
import 'package:kapy_notes/ui/tasks/task_place.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'task-menu-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The one task menu (KAP-1031): its lines for a task timed, on a day with
/// no hour, with no day, done, repeating and in a note shared to view
/// only, on a computer and on a phone, and what each place-changing line
/// does, with Undo.
void main() {
  setUpAll(loadTestFonts);
  tearDown(TaskUndo.debugReset);

  late DateTime clock;
  late NotesStore notes;
  late TasksController tasks;
  final today = DateTime(2026, 11, 17);
  final tomorrow = DateTime(2026, 11, 18);
  final friday = DateTime(2026, 11, 20);
  DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));

  Future<void> setUpTasks({bool editable = true}) async {
    clock = DateTime(2026, 11, 17, 9);
    final store = _MemoryStore();
    notes = NotesStore(store);
    final library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: tick,
    );
    await notes.load();
    await library.load();
    notes.create(body: 'Errands\n☐ Send the deck\n☐ Call the bank');
    tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: (_) => editable,
      now: tick,
    );
    await tasks.reconcileNow();
    addTearDown(() {
      tasks.dispose();
      library.dispose();
    });
  }

  TaskItem deck() =>
      tasks.read().open.firstWhere((item) => item.words == 'Send the deck');
  TaskEntry entry() => tasks.index.byId(deck().id)!;

  final opened = <String>[];

  /// The menu for Send the deck, as the Calendar opens it, from a button.
  Future<void> openMenu(
    WidgetTester tester, {
    bool phone = false,
    Size size = const Size(1000, 900),
    TaskItem Function()? of,
  }) async {
    opened.clear();
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Align(
              alignment: Alignment.topLeft,
              child: TextButton(
                onPressed: () {
                  final item = (of ?? deck)();
                  showTaskMenu(
                    context,
                    const Offset(40, 40),
                    item,
                    taskMenu(
                      context,
                      tasks: tasks,
                      item: item,
                      place: TaskMenuPlace(
                        phone: phone,
                        openTask: () => opened.add('task'),
                        showNote: () => opened.add('note'),
                        openInNotes: () => opened.add('notes'),
                        openInTasks: () => opened.add('tasks'),
                      ),
                    ),
                    phone: phone,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder line(String label) => find.byKey(ValueKey('task-menu-$label'));

  List<String> lines(WidgetTester tester) => [
    for (final element
        in find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith('task-menu-'),
            )
            .evaluate())
      (element.widget.key! as ValueKey<String>).value.substring(10),
  ];

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
  }

  group('on a computer', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    testWidgets('a timed task on today: every line in its group, and Move '
        'to leaves out the day it is on', (tester) async {
      await setUpTasks();
      tasks.setTime(deck(), TaskTime(today, 720, alert: false));
      await openMenu(tester);
      expect(lines(tester), [
        'Mark done',
        'Open task',
        'Show note',
        'Open in Notes',
        'Open in Tasks',
        'Change time…',
        'Move to',
        'Repeat…',
        'Remove time',
        'Remove from calendar',
        'Do now',
        'Pick',
        'Move to the end',
        'Copy text',
        copyToCalendarLabel,
        'Delete',
      ]);
      await tester.tap(line('Move to'));
      await tester.pumpAndSettle();
      expect(line('Today'), findsNothing, reason: 'it is on today');
      expect(line('Tomorrow'), findsOneWidget);
      expect(line('Another day…'), findsOneWidget);
      await tester.tap(line('Tomorrow'));
      await tester.pumpAndSettle();
      expect(entry().time.v, TaskTime(tomorrow, 720, alert: false));
      expect(find.text('Moved to Tomorrow'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(entry().time.v, TaskTime(today, 720, alert: false));
      await settle(tester);
    });

    testWidgets('Open task, Show note, Open in Notes and Open in Tasks go '
        'where the place says', (tester) async {
      await setUpTasks();
      for (final (label, place) in [
        ('Open task', 'task'),
        ('Show note', 'note'),
        ('Open in Notes', 'notes'),
        ('Open in Tasks', 'tasks'),
      ]) {
        await openMenu(tester);
        await tester.tap(line(label));
        await tester.pumpAndSettle();
        expect(opened, [place], reason: label);
      }
      await settle(tester);
    });

    testWidgets('Remove time keeps the day, with Undo in the toast; ⌘Z takes '
        'back the next one', (tester) async {
      await setUpTasks();
      tasks.setTime(deck(), TaskTime(friday, 720, alert: true));
      await openMenu(tester);
      await tester.tap(line('Remove time'));
      await tester.pumpAndSettle();
      expect(entry().time.v, isNull);
      expect(entry().onDay, friday);
      expect(find.text('Reminder removed'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(entry().time.v, TaskTime(friday, 720, alert: true));
      expect(entry().onDay, isNull);

      await openMenu(tester);
      await tester.tap(line('Remove time'));
      await tester.pumpAndSettle();
      expect(TaskUndo.pending, isTrue);
      final undo = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyZ,
        logicalKey: LogicalKeyboardKey.keyZ,
        timeStamp: Duration.zero,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      expect(TaskUndo.isUndoKey(undo), isTrue);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      expect(TaskUndo.isUndoKey(undo), isFalse, reason: 'Z alone');
      expect(TaskUndo.undo(), isTrue);
      await tester.pumpAndSettle();
      expect(entry().time.v, TaskTime(friday, 720, alert: true));
      expect(TaskUndo.undo(), isFalse, reason: 'once only');
      await settle(tester);
    });

    testWidgets('a task on a day with no hour: Add a time…, Remove from '
        'calendar and no Remove time; Remove from calendar sends it to plan, '
        'with Undo', (tester) async {
      await setUpTasks();
      tasks.setDay(deck(), friday);
      await openMenu(tester);
      expect(line('Add a time…'), findsOneWidget);
      expect(line('Change time…'), findsNothing);
      expect(line('Remove time'), findsNothing);
      expect(line(copyToCalendarLabel), findsOneWidget);
      await tester.tap(line('Remove from calendar'));
      await tester.pumpAndSettle();
      expect(entry().placedDay, isNull);
      expect(find.text('Removed from the calendar'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(entry().onDay, friday);
      await settle(tester);
    });

    testWidgets('a task with no day: Add a time…, all three days to move to, '
        'nothing to remove and nothing to copy; Today puts it on today with '
        'no hour', (tester) async {
      await setUpTasks();
      await openMenu(tester);
      expect(line('Add a time…'), findsOneWidget);
      expect(line('Change time…'), findsNothing);
      expect(line('Remove time'), findsNothing);
      expect(line('Remove from calendar'), findsNothing);
      expect(line(copyToCalendarLabel), findsNothing);
      await tester.tap(line('Move to'));
      await tester.pumpAndSettle();
      expect(line('Today'), findsOneWidget);
      await tester.tap(line('Today'));
      await tester.pumpAndSettle();
      expect(entry().time.v, isNull);
      expect(entry().onDay, today);
      expect(find.text('Moved to Today'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('a repeating task offers Skip; a done one Not done, Copy text '
        'and Delete only', (tester) async {
      await setUpTasks();
      tasks.setWhen(
        deck(),
        TaskTime(today, 720, alert: false),
        repeat: TaskRepeat.weekly(today),
      );
      await openMenu(tester);
      expect(line('Skip'), findsOneWidget);
      await tester.tapAt(const Offset(900, 800));
      await tester.pumpAndSettle();

      tasks.setWhen(deck(), TaskTime(today, 720, alert: false), repeat: null);
      await tasks.setDone(deck(), done: true);
      await tasks.reconcileNow();
      await openMenu(tester, of: () => tasks.read().done.single);
      expect(lines(tester), [
        'Not done',
        'Open task',
        'Show note',
        'Open in Notes',
        'Open in Tasks',
        'Copy text',
        'Delete',
      ]);
      await tester.tap(line('Not done'));
      await tester.pumpAndSettle();
      await tasks.reconcileNow();
      expect(
        tasks.read().open.map((item) => item.words),
        contains('Send the deck'),
      );
      await settle(tester);
    });

    testWidgets('Delete takes the line out, with Undo; in a note shared to '
        'view only the menu reads and offers Remove from my list', (
      tester,
    ) async {
      await setUpTasks();
      await openMenu(tester);
      await tester.tap(line('Delete'));
      await tester.pumpAndSettle();
      expect(notes.allNotes.first.body, isNot(contains('Send the deck')));
      expect(find.text('Task deleted'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(notes.allNotes.first.body, contains('☐ Send the deck'));
      await settle(tester);
    });

    testWidgets('a note shared to view only: no Mark done, no time or place '
        'lines, and Remove from my list', (tester) async {
      await setUpTasks(editable: false);
      tasks.setTime(deck(), TaskTime(today, 720, alert: false));
      await openMenu(tester);
      final shown = lines(tester);
      for (final label in [
        'Mark done',
        'Change time…',
        'Move to',
        'Repeat…',
        'Remove time',
        'Remove from calendar',
        'Delete',
      ]) {
        expect(shown, isNot(contains(label)), reason: label);
      }
      expect(shown, contains('Copy text'));
      expect(shown.last, 'Remove from my list');
      await settle(tester);
    });
  });

  group('on a phone', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    testWidgets('the menu is a sheet of 44 pt rows with the days to move to '
        'in its group and no Open task, and Delete shows without scrolling '
        'on a phone 844 high', (tester) async {
      await setUpTasks();
      tasks.setTime(deck(), TaskTime(today, 720, alert: false));
      await openMenu(tester, phone: true, size: const Size(390, 844));
      final shown = lines(tester);
      expect(shown, hasLength(15));
      expect(shown, isNot(contains('Open task')));
      expect(shown, isNot(contains('Move to')));
      expect(shown, isNot(contains('Move to today')));
      expect(
        shown,
        containsAllInOrder(['Move to tomorrow', 'Move to another day…']),
      );
      expect(shown, contains('Open note'));
      for (final label in shown) {
        expect(tester.getSize(line(label)).height, 44, reason: label);
      }
      expect(tester.getRect(line('Delete')).bottom, lessThanOrEqualTo(844));
      expect(line('Delete').hitTestable(), findsOneWidget);
      await tester.tap(line('Move to tomorrow'));
      await tester.pumpAndSettle();
      expect(entry().time.v?.day, tomorrow);
      await settle(tester);
    });
  });
}
