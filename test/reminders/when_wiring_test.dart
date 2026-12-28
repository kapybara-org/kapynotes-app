import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/reminders/when_route.dart'
    show NotAdded, addChosen, showWhen;
import 'package:kapy_notes/ui/reminders/when_picker.dart'
    show WhenChoice, WhenFor;
import 'package:kapy_notes/ui/reminders/reminder_scope.dart';
import 'package:kapy_notes/ui/reminders/reminder_notices.dart';
import 'package:kapy_notes/ui/reminders/reminder_time.dart';
import 'package:kapy_notes/ui/tasks/task_sheet.dart';
import 'package:kapy_notes/ui/tasks/task_marks.dart' show TaskFilter;
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:kapy_notes/ui/tasks/tasks_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../kapy_icon_finder.dart';
import '../notify/fakes.dart' show FakeHost;
import '../test_fonts.dart';

/// Days that refuse every time, as a full account would.
class _RefusingDays extends NoteDayStore {
  _RefusingDays(super.store);

  @override
  bool setTime(
    String noteId,
    DateTime day,
    int minute, {
    required bool alert,
  }) => false;
}

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'when-wiring-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  late LayoutPrefs prefs;
  setUpAll(loadTestFonts);
  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    RegionTime.current.value = const RegionTime();
  });

  late DateTime clock;
  late NotesStore notes;
  late TaskLibrary library;
  late TasksController tasks;
  late FocusNode addFocus;

  DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));

  Future<void> setUpTasks({bool use24Hour = true}) async {
    RegionTime.current.value = RegionTime(use24Hour: use24Hour);
    // Tuesday 17 November, 9:00.
    clock = DateTime(2026, 11, 17, 9);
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
    notes.create(body: 'Quote for the deck\n☐ Book the room\n☐ Call Arjun');
    tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: (_) => true,
      now: tick,
    );
    await tasks.reconcileNow();
    // Something else is Do now, so the tasks under test sit in the list.
    notes.create(body: 'Elsewhere\n☐ Doing now');
    await tasks.reconcileNow();
    tasks.doNow(tasks.read().open.last);
    addFocus = FocusNode();
    addTearDown(() {
      addFocus.dispose();
      tasks.dispose();
      library.dispose();
    });
  }

  Future<void> pumpScreen(WidgetTester tester, {bool phone = false}) async {
    AppPlatform.debugTargetPlatformOverride = phone
        ? TargetPlatform.iOS
        : TargetPlatform.macOS;
    await tester.binding.setSurfaceSize(
      phone ? const Size(402, 874) : const Size(1200, 900),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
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
            newTaskShortcut: '⌘N',
            phone: phone,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Lets toasts and the store's writes run out, so no timer outlives a test.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  TaskItem room() =>
      tasks.read().open.firstWhere((item) => item.words == 'Book the room');

  TaskTime? timeOf(TaskItem item) => tasks.index.byId(item.id)?.time.v;

  Finder timeIn(TaskItem item) => find.descendant(
    of: find.byKey(ValueKey(item.id)),
    matching: find.byKey(const ValueKey('task-time')),
  );

  String textOf(WidgetTester tester, Finder finder) =>
      tester.widget<Text>(finder).data!;

  group('a task\'s Time row in Details opens When', () {
    for (final use24Hour in [true, false]) {
      final clockName = use24Hour ? '24-hour' : '12-hour';
      testWidgets('saving a time with Remind me on sets it and says so '
          '($clockName)', (tester) async {
        await setUpTasks(use24Hour: use24Hour);
        await pumpScreen(tester);
        tasks.requestSheet(room().id);
        await tester.pumpAndSettle();
        expect(find.byType(TaskEditor), findsOneWidget);
        expect(find.text('Pick a day…'), findsOneWidget);
        expect(timeIn(room()), findsNothing);

        await tester.tap(find.text('When'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('when-popover')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('when-time-900')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('when-save')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('when-popover')), findsNothing);
        expect(
          timeOf(room()),
          TaskTime(DateTime(2026, 11, 17), 900, alert: true),
        );
        final time = use24Hour ? '15:00' : '3:00 PM';
        expect(find.text('Reminder set for today at $time'), findsOneWidget);
        expect(find.text('Today at $time'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('task-time-row')),
            matching: findKapyIcon(ReminderIcons.bell),
          ),
          findsOneWidget,
        );
        expect(textOf(tester, timeIn(room())), time);
        await settle(tester);
      });
    }

    testWidgets('with Remind me off the time has no bell and no toast', (
      tester,
    ) async {
      await setUpTasks();
      await pumpScreen(tester);
      tasks.requestSheet(room().id);
      await tester.pumpAndSettle();
      await tester.tap(find.text('When'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('when-time-720')));
      await tester.tap(find.byKey(const ValueKey('when-remind')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('when-save')));
      await tester.pumpAndSettle();

      expect(
        timeOf(room()),
        TaskTime(DateTime(2026, 11, 17), 720, alert: false),
      );
      expect(find.textContaining('Reminder set'), findsNothing);
      expect(find.text('Today at 12:00'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('task-time-row')),
          matching: findKapyIcon(ReminderIcons.bell),
        ),
        findsNothing,
      );
      await settle(tester);
    });

    testWidgets('✕ takes the time away, keeping the day, and Undo puts it '
        'back', (tester) async {
      await setUpTasks();
      final time = TaskTime(DateTime(2026, 11, 17), 900, alert: true);
      tasks.setTime(room(), time);
      await pumpScreen(tester);
      tasks.requestSheet(room().id);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('task-time-clear')));
      await tester.pumpAndSettle();
      expect(timeOf(room()), isNull);
      expect(tasks.index.byId(room().id)!.onDay, DateTime(2026, 11, 17));
      expect(find.byKey(const ValueKey('task-time-day')), findsOneWidget);
      expect(find.text('Add a time'), findsOneWidget);
      expect(find.text('Reminder removed'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(timeOf(room()), time);
      expect(find.text('Today at 15:00'), findsOneWidget);
      await settle(tester);
    });

    testWidgets('Remove in When says "Time removed" for a time that does not '
        'remind', (tester) async {
      await setUpTasks();
      tasks.setTime(
        room(),
        TaskTime(DateTime(2026, 11, 17), 900, alert: false),
      );
      await pumpScreen(tester);
      tasks.requestSheet(room().id);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('task-time-row')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('when-remove')));
      await tester.pumpAndSettle();
      expect(timeOf(room()), isNull);
      expect(find.text('Time removed'), findsOneWidget);
      await settle(tester);
    });
  });

  group('a task\'s time in its row', () {
    testWidgets('desktop: before the note, quiet, without a bell', (
      tester,
    ) async {
      await setUpTasks();
      tasks.setTime(room(), TaskTime(DateTime(2026, 11, 17), 900, alert: true));
      await pumpScreen(tester);
      final time = timeIn(room());
      expect(textOf(tester, time), '15:00');
      final note = find.descendant(
        of: find.byKey(ValueKey(room().id)),
        matching: find.text('Quote for the deck'),
      );
      expect(tester.getRect(time).right, lessThan(tester.getRect(note).left));
      expect(
        find.descendant(
          of: find.byKey(ValueKey(room().id)),
          matching: findKapyIcon(ReminderIcons.bell),
        ),
        findsNothing,
      );
      await settle(tester);
    });

    for (final use24Hour in [true, false]) {
      testWidgets('phone: after the note\'s name '
          '(${use24Hour ? '24' : '12'}-hour)', (tester) async {
        await setUpTasks(use24Hour: use24Hour);
        tasks.setTime(
          room(),
          TaskTime(DateTime(2026, 11, 17), 900, alert: false),
        );
        await pumpScreen(tester, phone: true);
        final time = timeIn(room());
        expect(textOf(tester, time), use24Hour ? '·  15:00' : '·  3:00 PM');
        final note = find.descendant(
          of: find.byKey(ValueKey(room().id)),
          matching: find.text('Quote for the deck'),
        );
        expect(
          tester.getRect(time).left,
          greaterThan(tester.getRect(note).right),
        );
        await settle(tester);
      });
    }

    testWidgets('a past day reads with its weekday', (tester) async {
      await setUpTasks();
      tasks.setTime(room(), TaskTime(DateTime(2026, 11, 16), 540, alert: true));
      await pumpScreen(tester);
      expect(textOf(tester, timeIn(room())), 'Mon 9:00');
      await settle(tester);
    });

    testWidgets('a time on a later day keeps the task under Later', (
      tester,
    ) async {
      await setUpTasks();
      tasks.setTime(room(), TaskTime(DateTime(2026, 11, 20), 540, alert: true));
      await pumpScreen(tester);
      expect(find.byKey(ValueKey(room().id)), findsNothing);
      expect(find.text('Later'), findsOneWidget);
      expect(find.text('1 task waits for its day'), findsOneWidget);
      expect(find.text('Fri 20'), findsOneWidget);

      tasks.setTime(room(), TaskTime(DateTime(2026, 11, 17), 540, alert: true));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(room().id)), findsOneWidget);
      expect(find.text('Later'), findsNothing);
      await settle(tester);
    });

    testWidgets('a phone asked for a task\'s Details opens its page', (
      tester,
    ) async {
      await setUpTasks();
      await pumpScreen(tester, phone: true);
      tasks.requestSheet(room().id);
      await tester.pumpAndSettle();
      expect(find.byType(TaskEditor), findsOneWidget);
      expect(find.text('Pick a day…'), findsOneWidget);
      await settle(tester);
    });
  });

  group('addChosen makes what an empty hour chose', () {
    late NoteDayStore days;

    Future<void> setUpAdding() async {
      await setUpTasks();
      days = NoteDayStore(_MemoryStore(), now: tick);
      await days.load();
    }

    WhenChoice chose(WhenFor kind, String title, {bool alert = true}) => (
      kind: kind,
      day: DateTime(2026, 11, 18),
      minute: 15 * 60,
      alert: alert,
      title: title,
      repeat: null,
    );

    Future<({String? id, NotAdded? why})> add(
      WhenChoice choice, {
      NoteDayStore? on,
    }) => addChosen(choice, tasks: tasks, notes: notes, days: on ?? days);

    List<String> bodies() => [for (final note in notes.notes) note.body];

    test('a task is added and given the time', () async {
      await setUpAdding();
      final before = notes.notes.length;
      final added = await add(chose(WhenFor.task, ' Call the bank '));
      expect(added.why, isNull);
      final item = tasks.read().byId(added.id!)!;
      expect(item.words, 'Call the bank');
      expect(timeOf(item), TaskTime(DateTime(2026, 11, 18), 900, alert: true));
      expect(notes.notes.length, before + 1, reason: 'the tasks note, made');
      expect(days.times, isEmpty);
    });

    test(
      'a note is made, named by the title, on the day at the time',
      () async {
        await setUpAdding();
        final added = await add(
          chose(WhenFor.note, 'Plan the offsite', alert: false),
        );
        final id = added.id!;
        expect(notes.byId(id)!.title, 'Plan the offsite');
        expect(days.dayOf(id), DateTime(2026, 11, 18));
        expect(days.timeOf(id)!.minute, 900);
        expect(days.timeOf(id)!.alert, isFalse);
        expect(
          tasks.read().open.map((item) => item.words),
          isNot(contains('Plan the offsite')),
        );
      },
    );

    test(
      'without a title, or with no room for a day, nothing is made',
      () async {
        await setUpAdding();
        final before = bodies();
        for (final kind in [WhenFor.task, WhenFor.note]) {
          expect(await add(chose(kind, '   ')), (
            id: null,
            why: NotAdded.unavailable,
          ));
        }
        days.hold();
        for (var i = 0; i < noteDayRecordsMax; i++) {
          days.setDay('held-$i', DateTime(2026, 11, 17));
        }
        days.release();
        expect(days.room, 0);
        expect(await add(chose(WhenFor.note, 'Plan the offsite')), (
          id: null,
          why: NotAdded.dayLimit,
        ));
        expect(bodies(), before);
      },
    );

    test('past the free plan\'s note limit, no note is made, and a task '
        'still is', () async {
      await setUpAdding();
      final before = bodies();
      Future<({String? id, NotAdded? why})> limited(WhenChoice choice) =>
          addChosen(
            choice,
            tasks: tasks,
            notes: notes,
            days: days,
            canCreateNote: () => false,
          );
      expect(await limited(chose(WhenFor.note, 'Plan the offsite')), (
        id: null,
        why: NotAdded.noteLimit,
      ));
      expect(bodies(), before);
      expect(days.times, isEmpty);
      expect(
        (await limited(chose(WhenFor.task, 'Call the bank'))).id,
        isNotNull,
      );
    });

    test('a note whose time is refused is taken back', () async {
      await setUpAdding();
      final before = bodies();
      final refusing = _RefusingDays(_MemoryStore());
      expect(await add(chose(WhenFor.note, 'Plan the offsite'), on: refusing), (
        id: null,
        why: NotAdded.dayLimit,
      ));
      expect(bodies(), before);
    });

    test(
      'a task the index never takes in leaves no line and no note behind',
      () async {
        await setUpAdding();
        library.attachSync(() async {});
        final before = bodies();
        expect(await add(chose(WhenFor.task, 'Call the bank')), (
          id: null,
          why: NotAdded.refused,
        ));
        expect(bodies(), before, reason: 'the tasks note it made is gone');
        library.detachSync();
        final home = notes.create(body: '${TaskBoard.homeTitle}\n☐ First');
        await tasks.reconcileNow();
        library.attachSync(() async {});
        expect(await add(chose(WhenFor.task, 'Call the bank')), (
          id: null,
          why: NotAdded.refused,
        ));
        expect(notes.byId(home.id)!.body, '${TaskBoard.homeTitle}\n☐ First');
        library.detachSync();
      },
    );
  });

  group('listWhen', () {
    final today = DateTime(2026, 11, 17);
    test('the time alone today, the weekday within a week, else the date', () {
      RegionTime.current.value = const RegionTime(use24Hour: true);
      expect(listWhen(today, 600, today: today), '10:00');
      expect(listWhen(DateTime(2026, 11, 20), 600, today: today), 'Fri 10:00');
      expect(listWhen(DateTime(2026, 11, 12), 600, today: today), 'Thu 10:00');
      expect(
        listWhen(DateTime(2026, 11, 30), 600, today: today),
        '30 Nov 10:00',
      );
      RegionTime.current.value = const RegionTime(use24Hour: false);
      expect(
        listWhen(DateTime(2026, 11, 20), 600, today: today),
        'Fri 10:00 AM',
      );
    });
  });

  group('a note\'s row shows its time to come', () {
    Future<void> pumpRow(
      WidgetTester tester, {
      required bool touch,
      KapyIconData? timeMark,
    }) async {
      AppPlatform.debugTargetPlatformOverride = touch
          ? TargetPlatform.iOS
          : TargetPlatform.macOS;
      final note = Note(
        id: 'note-1',
        body: 'Call with Arjun\nPricing page',
        createdAt: DateTime(2026, 11, 1),
        updatedAt: DateTime(2026, 11, 17, 11, 15),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: SizedBox(
              width: 340,
              child: NoteListRowFace(
                note: note,
                glance: NoteGlance.of(note, null),
                date: 'Fri 10:00',
                timeMark: timeMark,
                selected: false,
                hovering: false,
                touch: touch,
              ),
            ),
          ),
        ),
      );
    }

    for (final touch in [false, true]) {
      final where = touch ? 'phone' : 'desktop';
      for (final (mark, what) in [
        (ReminderIcons.bell, 'a bell when it reminds'),
        (KapyIcons.scheduleRounded, "a clock when it doesn't"),
      ]) {
        testWidgets('a grey glyph before the time: $what ($where)', (
          tester,
        ) async {
          await pumpRow(tester, touch: touch, timeMark: mark);
          final marked = find.byKey(const ValueKey('note-row-time'));
          expect(marked, findsOneWidget);
          expect(
            find.descendant(of: marked, matching: find.text('Fri 10:00')),
            findsOneWidget,
          );
          final icon = tester.widget<KapyIcon>(
            find.descendant(of: marked, matching: findKapyIcon(mark)),
          );
          final palette = tester.element(marked).palette;
          expect(icon.color, palette.textTertiary);
          final bellSize = icon.size;

          await pumpRow(tester, touch: touch, timeMark: ReminderIcons.bell);
          expect(
            tester.widget<KapyIcon>(findKapyIcon(ReminderIcons.bell)).size,
            bellSize,
            reason: 'the clock takes the bell\'s size',
          );

          await pumpRow(tester, touch: touch);
          expect(find.byKey(const ValueKey('note-row-time')), findsNothing);
          expect(find.text('Fri 10:00'), findsOneWidget);
        });
      }
    }
  });

  testWidgets("on Linux, When's Keep running… closes When and opens Settings "
      'at that row', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    final reminders = ReminderScheduler(
      host: FakeHost(),
      read: () => const [],
      store: _MemoryStore(),
    );
    addTearDown(reminders.dispose);
    final opened = <String>[];
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        builder: (context, child) => ReminderScope(
          reminders: reminders,
          syncOn: () => false,
          keepsRunning: () => false,
          openKeepRunning: () => opened.add('keep running'),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showWhen(
                context,
                kind: WhenFor.task,
                now: () => DateTime(2026, 11, 17, 9),
                onSave: (_) {},
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('when-popover')), findsOneWidget);
    expect(
      find.text(
        'Kapy Notes needs to be running on this computer to remind you.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Keep running\u2026'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('when-popover')), findsNothing);
    expect(opened, ['keep running']);
  });
}
