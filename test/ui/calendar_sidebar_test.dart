import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_board.dart' show TaskItem;
import 'package:kapy_notes/data/task_folds.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_sidebar.dart';
import 'package:kapy_notes/ui/sidebar.dart' show SidebarWindowBar;
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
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
  }) async {
    final memory = memoryAt(calendarNow)..showDay(calendarToday);
    final board = tasks.read();
    final agenda = agendaOf(
      open: board.open,
      done: board.done,
      notes: notes.notes.toList(),
    );
    await pumpCalendar(
      tester,
      region: region,
      size: size,
      SizedBox(
        width: width,
        child: ListenableBuilder(
          // As the page has it: Today follows the list as tasks join it.
          listenable: live ? tasks : const AlwaysStoppedAnimation(0),
          builder: (context, _) => CalendarSidebar(
            memory: memory,
            source: null,
            agenda: agenda,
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
      final view = tester.getRect(key('calendar-groups-scroll'));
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
}
