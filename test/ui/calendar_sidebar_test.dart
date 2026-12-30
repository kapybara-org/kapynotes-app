import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_agenda.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/calendar_times.dart';
import 'package:kapy_notes/core/theme.dart' show AppFonts;
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_board.dart' show TaskBoard, TaskItem;
import 'package:kapy_notes/data/task_folds.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_parts.dart' show CalendarTap;
import 'package:kapy_notes/ui/calendar/calendar_sidebar.dart';
import 'package:kapy_notes/ui/sidebar.dart' show SidebarWindowBar;
import 'package:kapy_notes/ui/tasks/task_marks.dart' show NoteDot;
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart' show FakeCalendarTimes;
import '../test_fonts.dart';
import 'calendar_harness.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'calendar-sidebar-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The Calendar's sidebar over real Tasks: four notes' to-dos, one of
/// them in a note this person can only read.
void main() {
  setUpAll(loadTestFonts);
  Finder key(String name) => find.byKey(ValueKey(name));

  late NotesStore notes;
  late TasksController tasks;
  late Note shared;

  Future<void> setUpTasks() async {
    var clock = DateTime(2026, 12, 10, 9);
    DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));
    final store = _MemoryStore();
    LayoutPrefs(store).load();
    notes = NotesStore(store, now: tick);
    final library = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: tick,
    );
    await notes.load();
    await library.load();
    notes.create(
      body:
          'Lisbon trip\n☐ Check our passport dates\n'
          '☐ Book the Sintra train tickets\n☐ Ask Ana which palace to see',
    );
    notes.create(
      body: "Birthdays\n☐ Order Ana's birthday cake\n☐ Wrap the gift",
    );
    notes.create(body: 'Home\n☐ Buy stamps\n☐ Return the library books');
    shared = notes.create(body: 'Shared with me\n☐ Bring the projector');
    tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: (note) => note.id != shared.id,
      now: tick,
    );
    await tasks.reconcileNow();
    addTearDown(() {
      tasks.dispose();
      library.dispose();
    });
  }

  TaskItem item(String words) => [
    ...tasks.read().open,
    ...tasks.read().done,
  ].firstWhere((item) => item.words == words);

  Future<CalendarMemory> pump(
    WidgetTester tester, {
    TaskFolds? folds,
    List<TaskItem>? today,
    Size size = const Size(1440, 900),
    double width = 340,
    CalendarRegion region = monday24,
    bool live = false,
    CalendarTimes? times,
    double textScale = 1,
  }) async {
    final memory = memoryAt(calendarNow)..showDay(calendarToday);
    final board = tasks.read();
    CalendarAgenda agendaNow(TaskBoard board) => agendaOf(
      open: board.open,
      done: board.done,
      notes: notes.notes.toList(),
      times: times,
    );
    final agenda = agendaNow(board);
    await pumpCalendar(
      tester,
      region: region,
      size: size,
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: ListenableBuilder(
                // As the page has it: Today follows the list as tasks join it.
                listenable: live ? tasks : const AlwaysStoppedAnimation(0),
                builder: (context, _) => CalendarSidebar(
                  memory: memory,
                  source: null,
                  agenda: live ? agendaNow(tasks.read()) : agenda,
                  actions: ActionLog().actions,
                  now: () => calendarNow,
                  tasks: CalendarSidebarTasks(
                    controller: tasks,
                    today: today ?? (live ? tasks.read().open : board.open),
                    labelOf: (note) => note.title,
                    folds: folds,
                  ),
                  windowBar: SidebarWindowBar(
                    title: 'Calendar',
                    count: 0,
                    noun: 'task',
                    countLabel: 'to plan',
                    onHide: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return memory;
  }

  testWidgets('Today, To plan and Done count what Tasks counts: Today is '
      'Tasks\' own Today, Done its ticked tasks', (tester) async {
    await setUpTasks();
    await tester.runAsync(
      () => tasks.setDone(item('Wrap the gift'), done: true),
    );
    await tasks.reconcileNow();
    final today = [item('Buy stamps'), item('Check our passport dates')];
    final memory = await pump(tester, today: today);
    String count(String list) => tester
        .widgetList<Text>(
          find.descendant(
            of: key('calendar-list-$list'),
            matching: find.byType(Text),
          ),
        )
        .last
        .data!;
    expect(count('today'), '2');
    expect(count('done'), '1');
    expect(find.text('Buy stamps'), findsOneWidget);
    expect(find.text('Order Ana\'s birthday cake'), findsNothing);
    memory.showTaskList(CalendarTaskList.done);
    await tester.pumpAndSettle();
    expect(find.text('Wrap the gift'), findsOneWidget);
  }, variant: onMac);

  group('the first list belongs to the day Day shows (KAP-1104)', () {
    final newYear = DateTime(2027, 1, 1);
    List<String> tab(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: key('calendar-list-today'),
          matching: find.byType(Text),
        ),
      ))
        text.data!,
    ];

    testWidgets('another day is named on its tab and holds its own tasks, '
        'and today is Today again', (tester) async {
      await setUpTasks();
      await tester.runAsync(
        () => tasks.setDone(item('Wrap the gift'), done: true),
      );
      await tasks.reconcileNow();
      final memory = await pump(
        tester,
        today: [item('Check our passport dates')],
        times: FakeCalendarTimes(
          tasks: {'Buy stamps': (day: newYear, minute: 540, alert: false)},
          days: {'Return the library books': newYear, 'Wrap the gift': newYear},
        ),
      );
      expect(tab(tester), ['Today', '1']);

      memory.showDay(newYear);
      await tester.pumpAndSettle();
      expect(tab(tester), ['Fri 1', '2']);
      expect(find.text('Return the library books'), findsOneWidget);
      expect(find.text('Buy stamps'), findsOneWidget);
      expect(find.text('Wrap the gift'), findsNothing);
      expect(find.text('Check our passport dates'), findsNothing);
      expect(
        tester.widget<CalendarTap>(key('calendar-list-today')).label,
        'Fri 1, 2 tasks',
      );

      memory.showDay(DateTime(2027, 1, 2));
      await tester.pumpAndSettle();
      expect(tab(tester), ['Sat 2', '0']);
      expect(find.text('No tasks for Saturday 2 January'), findsOneWidget);

      memory.showToday();
      await tester.pumpAndSettle();
      expect(tab(tester), ['Today', '1']);
      expect(find.text('Check our passport dates'), findsOneWidget);
    }, variant: onMac);

    testWidgets('with nothing today: No tasks for today, and Week, which '
        'shows no one day, keeps it', (tester) async {
      await setUpTasks();
      final memory = await pump(tester, today: []);
      expect(find.text('No tasks for today'), findsOneWidget);
      memory.showDay(newYear);
      await tester.pumpAndSettle();
      expect(find.text('No tasks for Friday 1 January'), findsOneWidget);
      memory.setView(CalendarView.week);
      await tester.pumpAndSettle();
      expect(tab(tester), ['Today', '0']);
      expect(find.text('No tasks for today'), findsOneWidget);
    }, variant: onMac);

    testWidgets('the longest day and month fit at every sidebar width, with '
        'large text', (tester) async {
      await setUpTasks();
      for (final width in [
        LayoutPrefs.minSidebarWidth,
        LayoutPrefs.defaultSidebarWidth,
        LayoutPrefs.maxSidebarWidth,
      ]) {
        final memory = await pump(tester, width: width, textScale: 1.3);
        memory.showDay(DateTime(2026, 9, 30));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tab(tester).first, 'Wed 30');
        expect(
          tester.getRect(key('calendar-list-today')).right,
          lessThanOrEqualTo(width),
        );
        final empty = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text('No tasks for Wednesday 30 September'),
            matching: find.byType(RichText),
          ),
        );
        expect(empty.didExceedMaxLines, isFalse);
      }
    }, variant: onMac);

    testWidgets('its rows leave the day to the tab: an hour alone, nothing '
        'for a day alone, gone by as before', (tester) async {
      await setUpTasks();
      final yesterday = DateTime(2026, 12, 9);
      final memory = await pump(
        tester,
        times: FakeCalendarTimes(
          tasks: {
            'Buy stamps': (day: newYear, minute: 540, alert: false),
            'Wrap the gift': (day: yesterday, minute: 540, alert: false),
          },
          days: {
            'Return the library books': newYear,
            "Order Ana's birthday cake": yesterday,
          },
        ),
      );
      Finder when(String words) => key('calendar-side-when-${item(words).id}');
      Color color(String words) =>
          tester.widget<Text>(when(words)).style!.color!;

      memory.showDay(newYear);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(when('Buy stamps')).data, '9:00');
      expect(find.text('Return the library books'), findsOneWidget);
      expect(when('Return the library books'), findsNothing);
      final coming = color('Buy stamps');

      memory.showDay(yesterday);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(when('Wrap the gift')).data, '9:00');
      expect(color('Wrap the gift'), isNot(coming));
      expect(find.text("Order Ana's birthday cake"), findsOneWidget);
      expect(when("Order Ana's birthday cake"), findsNothing);
    }, variant: onMac);
  });

  group('Add a task says where the task went', () {
    Future<void> add(WidgetTester tester, String words, {DateTime? on}) async {
      await tester.enterText(key('tasks-add-field'), words);
      await tester.pump();
      if (on != null) {
        await tester.tap(key('tasks-add-when'));
        await tester.pumpAndSettle();
        await tester.tap(key('when-day-${on.month}-${on.day}'));
        await tester.pump();
        await tester.tap(key('when-time-${9 * 60}'));
        await tester.pump();
        await tester.tap(key('when-save'));
        await tester.pumpAndSettle();
        await tester.showKeyboard(key('tasks-add-field'));
      }
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }

    testWidgets('in Today\'s list: Added to Today, from To plan', (
      tester,
    ) async {
      await setUpTasks();
      final memory = await pump(tester);
      memory.showTaskList(CalendarTaskList.toPlan);
      await tester.pumpAndSettle();
      await add(tester, 'Buy milk');
      expect(find.text('Added to Today'), findsOneWidget);
    }, variant: onMac);

    testWidgets('over another day\'s list: no message for a task set on that '
        'day, and Added to Today without a day over one gone by', (
      tester,
    ) async {
      await setUpTasks();
      final memory = await pump(tester);
      final saturday = DateTime(2026, 12, 12);
      memory.showDay(saturday);
      await tester.pumpAndSettle();
      await add(tester, 'Pack the charger', on: saturday);
      expect(find.textContaining('Added'), findsNothing);
      memory.showDay(DateTime(2026, 12, 8));
      await tester.pumpAndSettle();
      await add(tester, 'Buy milk');
      expect(find.text('Added to Today'), findsOneWidget);
      expect(item('Buy milk').entry.placedDay, isNull);
    }, variant: onMac);

    testWidgets('under a coming day: a task with no time belongs to that day, '
        'in its list with the wash and no toast; a picked time wins, and from '
        'To plan it goes to Today', (tester) async {
      await setUpTasks();
      // As the page has it: a task on a later day waits for it.
      tasks.waits = (item) =>
          item.entry.placedDay?.isAfter(DateTime(2026, 12, 10)) ?? false;
      final memory = await pump(
        tester,
        live: true,
        times: KeptCalendarTimes(null, tasks: tasks),
      );
      final newYear = DateTime(2027, 1, 1);
      memory.showDay(newYear);
      await tester.pumpAndSettle();
      await add(tester, 'Buy milk');
      await tester.pump();
      expect(item('Buy milk').entry.onDay, newYear);
      expect(find.text('Buy milk'), findsOneWidget);
      expect(key('calendar-side-wash'), findsOneWidget);
      expect(find.textContaining('Added'), findsNothing);
      await tester.pumpAndSettle();

      final tomorrow = DateTime(2026, 12, 11);
      await add(tester, 'Post the parcel', on: tomorrow);
      expect(find.text('Added for tomorrow'), findsOneWidget);
      expect(item('Post the parcel').entry.time.v!.day, tomorrow);
      await tester.pumpAndSettle(const Duration(seconds: 6));

      memory.showTaskList(CalendarTaskList.toPlan);
      await tester.pumpAndSettle();
      await add(tester, 'Water the plants');
      expect(find.text('Added to Today'), findsOneWidget);
      expect(item('Water the plants').entry.placedDay, isNull);
    }, variant: onMac);

    testWidgets('on a day: Added for tomorrow, or for the day by its name', (
      tester,
    ) async {
      await setUpTasks();
      // As the page has it: a task on a later day waits for it.
      tasks.waits = (item) =>
          item.entry.due?.day.isAfter(DateTime(2026, 12, 10)) ?? false;
      await pump(tester);
      await add(tester, 'Post the parcel', on: DateTime(2026, 12, 11));
      expect(find.text('Added for tomorrow'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 6));
      await add(tester, 'Water the plants', on: DateTime(2026, 12, 12));
      expect(find.text('Added for Sat 12 Dec'), findsOneWidget);
    }, variant: onMac);

    testWidgets('in a Today list longer than the sidebar, the new row comes '
        'into view with the wash Tasks gives it, and no toast (KAP-1090)', (
      tester,
    ) async {
      await setUpTasks();
      notes.create(
        body: [
          'Errands',
          for (var i = 1; i <= 24; i++) '☐ Errand $i',
        ].join('\n'),
      );
      await tester.runAsync(tasks.reconcileNow);
      final memory = await pump(
        tester,
        size: const Size(1000, 625),
        live: true,
      );
      await add(tester, 'Buy milk');
      await tester.pump();
      expect(key('calendar-side-wash'), findsOneWidget);
      await tester.pumpAndSettle();
      final row = find.text('Buy milk');
      expect(row, findsOneWidget);
      // The open Add a task… may leave the list too little room, so that
      // the whole sidebar scrolls instead: the row is in view either way.
      final whole = key('calendar-sidebar-scrolls');
      final view = tester.getRect(
        whole.evaluate().isEmpty ? key('calendar-groups-scroll') : whole,
      );
      final at = tester.getRect(row);
      expect(at.top, greaterThanOrEqualTo(view.top));
      expect(at.bottom, lessThanOrEqualTo(view.bottom));
      expect(find.text('Added to Today'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(
        key('calendar-side-wash'),
        findsNothing,
        reason: 'the wash has faded after two seconds',
      );
      memory.showTaskList(CalendarTaskList.toPlan);
      await tester.pumpAndSettle();
      memory.showTaskList(CalendarTaskList.today);
      await tester.pump();
      expect(key('calendar-side-wash'), findsNothing, reason: 'it washes once');
    }, variant: onMac);

    testWidgets('with no day, off today\'s list: Added to To plan', (
      tester,
    ) async {
      await setUpTasks();
      tasks.waits = (item) => item.words == 'Pack the tent';
      await pump(tester);
      await add(tester, 'Pack the tent');
      expect(find.text('Added to To plan'), findsOneWidget);
    }, variant: onMac);
  });

  testWidgets('a note folded in the sidebar stays folded on this device, '
      'and only here: the note itself is untouched', (tester) async {
    await setUpTasks();
    final folds = TaskFolds(_MemoryStore());
    final lisbon = notes.notes.firstWhere((n) => n.title == 'Lisbon trip');
    final before = lisbon.body;
    await pump(tester, folds: folds);
    expect(find.text('Check our passport dates'), findsOneWidget);
    await tester.tap(key('calendar-group-${lisbon.id}'));
    await tester.pumpAndSettle();
    expect(find.text('Check our passport dates'), findsNothing);
    expect(
      find.text('Lisbon trip'),
      findsOneWidget,
      reason: 'its heading stays',
    );
    expect(notes.byId(lisbon.id)!.body, before);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, folds: folds);
    expect(
      find.text('Check our passport dates'),
      findsNothing,
      reason: 'as it was left, the next time',
    );
    await tester.pumpWidget(const SizedBox());
    await pump(tester, folds: TaskFolds(_MemoryStore()));
    expect(
      find.text('Check our passport dates'),
      findsOneWidget,
      reason: 'another device has its own folds',
    );
  }, variant: onMac);

  testWidgets('a note this person can only read keeps its to-dos in sight '
      'with no tick, and Add a task never writes into it', (tester) async {
    await setUpTasks();
    await pump(tester);
    final projector = item('Bring the projector');
    final tick = find.byKey(ValueKey('calendar-tick-${projector.id}'));
    expect(find.text('Bring the projector'), findsOneWidget);
    expect(tick, findsOneWidget, reason: 'its box shows, faint');
    await tester.tap(tick, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(item('Bring the projector').line.done, isFalse);
    await tester.tap(find.byKey(const ValueKey('tasks-note-picker')));
    await tester.pumpAndSettle();
    expect(
      find.text('Lisbon trip'),
      findsNWidgets(2),
      reason: 'its heading, and a note to add into',
    );
    expect(
      find.text('Shared with me'),
      findsOneWidget,
      reason: 'only its heading: the picker leaves it out',
    );
  }, variant: onMac);

  testWidgets('in a 1000 by 625 window the small month stays while the '
      'notes scroll under it, two open notes at least in view', (tester) async {
    await setUpTasks();
    await pump(tester, size: const Size(1000, 625));
    expect(key('calendar-sidebar-scrolls'), findsNothing);
    final scroll = key('calendar-groups-scroll');
    expect(scroll, findsOneWidget);
    final view = tester.getRect(scroll);
    final heads = find.byWidgetPredicate(
      (w) => '${w.key}'.contains('calendar-group-'),
    );
    final shown = heads.evaluate().where((element) {
      final box = element.renderObject! as RenderBox;
      final top = box.localToGlobal(Offset.zero).dy;
      return top >= view.top && top + box.size.height <= view.bottom;
    });
    expect(shown.length, greaterThanOrEqualTo(2));
    await tester.drag(scroll, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('December 2026'), findsOneWidget, reason: 'it stays');
    expect(find.text('Bring the projector'), findsOneWidget);
  }, variant: onMac);

  testWidgets('in a 400 by 400 window the whole sidebar scrolls, so the '
      'small month, the lists and every note stay in reach', (tester) async {
    await setUpTasks();
    await pump(tester, size: const Size(400, 400), width: 260);
    final scroll = key('calendar-sidebar-scrolls');
    expect(scroll, findsOneWidget);
    expect(find.text('December 2026'), findsOneWidget);
    await tester.dragUntilVisible(
      find.text('Bring the projector'),
      scroll,
      const Offset(0, -120),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text('Bring the projector')).bottom,
      lessThanOrEqualTo(400),
    );
    expect(tester.takeException(), isNull);
  }, variant: onMac);

  testWidgets('the small month starts its weeks where the region does, '
      'Monday or Sunday', (tester) async {
    await setUpTasks();
    double x(int day) => tester.getCenter(key('calendar-small-12-$day')).dx;
    await pump(tester);
    expect(x(7), lessThan(x(6)), reason: 'Sunday the 6th ends its week');
    expect(x(7), lessThan(x(8)));
    await tester.pumpWidget(const SizedBox());
    await pump(tester, region: sunday12);
    expect(x(6), lessThan(x(7)), reason: 'Sunday the 6th starts its week');
    expect(x(6), lessThan(x(12)));
  }, variant: onMac);

  group('one grid, three sizes and steady rows (KAP-1094)', () {
    const long = 'A very long note name about the club, the garden and the van';
    const ladder =
        'Book the van for Saturday morning and ask whether they can '
        'bring the long ladder as well';

    Future<Note> setUpLong(WidgetTester tester) async {
      await setUpTasks();
      final note = notes.create(body: '$long\n☐ $ladder\n☐ Sweep the patio');
      await tester.runAsync(tasks.reconcileNow);
      return note;
    }

    Note named(String title) =>
        notes.notes.firstWhere((note) => note.title == title);

    testWidgets('a note\'s mark and a task\'s box share a centre, its name '
        'and the task\'s words a left edge, and counts and times end on '
        'one right edge', (tester) async {
      Rect rect(Finder finder) => tester.getRect(finder);
      await setUpTasks();
      await pump(
        tester,
        times: FakeCalendarTimes(
          tasks: {
            'Buy stamps': (
              day: calendarToday,
              minute: 16 * 60 + 30,
              alert: false,
            ),
          },
        ),
      );
      final home = named('Home');
      final stamps = item('Buy stamps');
      final head = key('calendar-group-${home.id}');
      final dot = find.descendant(of: head, matching: find.byType(NoteDot));
      expect(
        tester.getCenter(dot).dx,
        closeTo(tester.getCenter(key('calendar-tick-${stamps.id}')).dx, 0.01),
      );
      expect(rect(find.text('Home')).left, rect(find.text('Buy stamps')).left);
      expect(
        rect(key('calendar-group-count-${home.id}')).right,
        closeTo(rect(key('calendar-side-when-${stamps.id}')).right, 0.01),
      );

      // The tabs, the lit week, Add a task… and a row share both edges,
      // and what is read inside starts on one inner edge.
      final column = rect(key('tasks-add-row'));
      for (final part in [
        rect(key('calendar-small-lit')),
        rect(head),
        rect(key('calendar-side-${stamps.id}')),
      ]) {
        expect(part.left, column.left);
        expect(part.right, column.right);
      }
      expect(rect(key('calendar-list-today')).left, column.left);
      final inner = rect(find.text('December 2026')).left - column.left;
      expect(inner, greaterThan(0));
      expect(
        rect(
          find.descendant(
            of: key('calendar-list-today'),
            matching: find.text('Today'),
          ),
        ).left,
        column.left + inner,
      );
    }, variant: onMac);

    testWidgets('every one-line row is one height, and a task of two lines '
        'keeps its box on its first line', (tester) async {
      Rect rect(Finder finder) => tester.getRect(finder);
      final note = await setUpLong(tester);
      await pump(tester, width: 300);
      final home = named('Home');
      final row = rect(key('calendar-group-${home.id}')).height;
      expect(rect(key('calendar-group-${note.id}')).height, row);
      expect(rect(key('calendar-side-${item('Buy stamps').id}')).height, row);
      expect(
        rect(key('calendar-side-${item('Sweep the patio').id}')).height,
        row,
      );

      final words = rect(find.text(ladder));
      final tick = rect(key('calendar-tick-${item(ladder).id}'));
      final rowRect = rect(key('calendar-side-${item(ladder).id}'));
      expect(words.height, greaterThan(row / 1.4), reason: 'two lines');
      expect(
        tick.center.dy,
        lessThan(words.top + words.height / 2),
        reason: 'on its first line, not between the two',
      );
      expect(
        words.top - rowRect.top,
        closeTo(rowRect.bottom - words.bottom, 0.01),
        reason: 'the same air over and under it',
      );
      expect(tester.takeException(), isNull);
    }, variant: onMac);

    testWidgets('a note\'s name stays on one line, ending in … with the '
        'whole of it in a tooltip, and a short one has none', (tester) async {
      await setUpLong(tester);
      await pump(tester, width: 300);
      final name = tester.widget<Text>(find.text(long));
      expect(name.maxLines, 1);
      expect(name.overflow, TextOverflow.ellipsis);
      expect(
        find.byWidgetPredicate((w) => w is Tooltip && w.message == long),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate((w) => w is Tooltip && w.message == 'Home'),
        findsNothing,
      );
    }, variant: onMac);

    testWidgets('under the title, three text sizes at most', (tester) async {
      await setUpLong(tester);
      await pump(
        tester,
        times: FakeCalendarTimes(
          tasks: {
            'Buy stamps': (
              day: calendarToday,
              minute: 16 * 60 + 30,
              alert: false,
            ),
          },
        ),
      );
      final bar = find.byType(SidebarWindowBar);
      final inBar = find
          .descendant(of: bar, matching: find.byType(RichText))
          .evaluate()
          .map((element) => element.renderObject)
          .toSet();
      final sizes = <double>{};
      for (final element
          in find
              .descendant(
                of: find.byType(CalendarSidebar),
                matching: find.byType(RichText),
              )
              .evaluate()) {
        final paragraph = element.renderObject! as RenderParagraph;
        if (inBar.contains(paragraph)) continue;
        paragraph.text.visitChildren((span) {
          final style = (span as TextSpan).style;
          if (style?.fontFamily == AppFonts.ui && style?.fontSize != null) {
            sizes.add(style!.fontSize!);
          }
          return true;
        });
      }
      expect(sizes.length, lessThanOrEqualTo(3), reason: '$sizes');
    }, variant: onMac);

    testWidgets('Add a task… is one calm line: No note has no tile until the '
        'pointer is over it', (tester) async {
      await setUpTasks();
      await pump(tester);
      Color? tile() => tester
          .widgetList<Container>(
            find.descendant(
              of: key('tasks-note-picker'),
              matching: find.byType(Container),
            ),
          )
          .map((box) => (box.decoration as BoxDecoration?)?.color)
          .first;
      expect(tile(), isNull);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(key('tasks-note-picker')));
      await tester.pumpAndSettle();
      expect(tile(), isNotNull);
    }, variant: onMac);

    testWidgets('at the narrowest sidebar and large text nothing overflows: '
        'No note goes under the words', (tester) async {
      Rect rect(Finder finder) => tester.getRect(finder);
      await setUpLong(tester);
      await pump(tester, width: LayoutPrefs.minSidebarWidth, textScale: 1.2);
      expect(tester.takeException(), isNull);
      expect(
        rect(key('tasks-note-picker')).top,
        greaterThanOrEqualTo(rect(key('tasks-add-field')).bottom),
      );
    }, variant: onMac);

    testWidgets('the month and the list read as two parts: the widest gap '
        'is under the month, and a note\'s first task sits closer to its '
        'name than to the group before', (tester) async {
      Rect rect(Finder finder) => tester.getRect(finder);
      await setUpTasks();
      await pump(tester);
      final lastWeek = rect(key('calendar-small-12-31'));
      // With no calendar connected, Connect a calendar ends the month.
      final connect = rect(key('calendar-connect'));
      final tabs = rect(key('calendar-list-today'));
      final field = rect(key('tasks-add-row'));
      final lisbon = named('Lisbon trip');
      final birthdays = named('Birthdays');
      final firstHead = rect(key('calendar-group-${lisbon.id}'));
      final underMonth = tabs.top - connect.bottom;
      final underTabs = field.top - tabs.bottom;
      final underField = firstHead.top - field.bottom;
      expect(underMonth, 28);
      expect(connect.top - lastWeek.bottom, 16);
      expect(underTabs, 16);
      expect(underField, 20);
      expect(underMonth, greaterThan(underField));

      final head = rect(key('calendar-group-${birthdays.id}'));
      final lastBefore = rect(
        key('calendar-side-${item('Ask Ana which palace to see').id}'),
      );
      final firstUnder = rect(
        key('calendar-side-${item("Order Ana's birthday cake").id}'),
      );
      expect(head.height, 36);
      expect(head.top - lastBefore.bottom, 16);
      expect(
        firstUnder.top - head.bottom,
        lessThan(head.top - lastBefore.bottom),
      );
    }, variant: onMac);
  });
}
