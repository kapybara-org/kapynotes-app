import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/tasks/task_sheet.dart';
import 'package:kapy_notes/ui/tasks/task_marks.dart' show TaskFilter;
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:kapy_notes/ui/tasks/tasks_screen.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'show-in-calendar-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// Show in Calendar › in a task's Details in Tasks (V08, P04): under a
/// task's time, opening its day.
void main() {
  late LayoutPrefs prefs;
  setUpAll(loadTestFonts);

  late TasksController tasks;
  late List<DateTime> shown;
  final friday = DateTime(2026, 11, 20);

  Future<void> setUpTasks() async {
    var clock = DateTime(2026, 11, 17, 9);
    DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));
    final store = _MemoryStore();
    prefs = LayoutPrefs(store)..load();
    final notes = NotesStore(store);
    final library = TaskLibrary(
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
    shown = [];
    addTearDown(() {
      tasks.dispose();
      library.dispose();
    });
  }

  TaskItem room() =>
      tasks.read().open.firstWhere((item) => item.words == 'Book the room');

  Future<void> pump(
    WidgetTester tester, {
    bool phone = false,
    bool calendar = true,
  }) async {
    AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
    RegionTime.current.value = const RegionTime(use24Hour: true);
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      RegionTime.current.value = const RegionTime();
    });
    await tester.binding.setSurfaceSize(
      phone ? const Size(402, 874) : const Size(1200, 900),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: TasksScreen(
            prefs: prefs,
            controller: tasks,
            filter: const TaskFilter.all(),
            addFocus: focus,
            labelOf: (note) => note.title,
            onOpenNote: (_) {},
            onOpenDone: () {},
            onShowInCalendar: calendar ? shown.add : null,
            phone: phone,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder show() => find.byKey(const ValueKey('task-show-in-calendar'));

  testWidgets('a task with a time offers Show in Calendar, which opens its '
      'day', (tester) async {
    await setUpTasks();
    tasks.setTime(room(), TaskTime(friday, 600, alert: false));
    await pump(tester);
    tasks.requestSheet(room().id);
    await tester.pumpAndSettle();
    expect(find.byType(TaskEditor), findsOneWidget);
    expect(find.text('Show in Calendar ›'), findsOneWidget);
    await tester.tap(show());
    await tester.pumpAndSettle();
    expect(shown, [friday]);
    await tester.pump(const Duration(seconds: 6));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a task with no time, or a build with no calendar, has none', (
    tester,
  ) async {
    await setUpTasks();
    await pump(tester);
    tasks.requestSheet(room().id);
    await tester.pumpAndSettle();
    expect(find.text('Pick a day…'), findsOneWidget);
    expect(show(), findsNothing);

    tasks.setTime(room(), TaskTime(friday, 600, alert: false));
    await pump(tester, calendar: false);
    tasks.requestSheet(room().id);
    await tester.pumpAndSettle();
    expect(show(), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets("on a phone, the task's page leaves for its day", (tester) async {
    await setUpTasks();
    tasks.setTime(room(), TaskTime(friday, 600, alert: true));
    await pump(tester, phone: true);
    tasks.requestSheet(room().id);
    await tester.pumpAndSettle();
    expect(find.byType(TaskEditor), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('task-time-row')),
        matching: show(),
      ),
      findsNothing,
      reason: 'the row has no room for it beside the time',
    );
    expect(
      tester.getTopLeft(show()).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.byKey(const ValueKey('task-time-row'))).dy,
      ),
    );
    await tester.tap(show());
    await tester.pumpAndSettle();
    expect(shown, [friday]);
    expect(find.byType(TaskEditor), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('golden: a timed task\'s Details on a computer, dark', (
    tester,
  ) async {
    await setUpTasks();
    tasks.setTime(room(), TaskTime(friday, 600, alert: true));
    await pump(tester);
    tasks.requestSheet(room().id);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(TaskEditor),
      matchesGoldenFile('goldens/task_details_show_in_calendar_macos_dark.png'),
    );
    await tester.pump(const Duration(seconds: 6));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('golden: a timed task\'s page on a phone, dark', (tester) async {
    await setUpTasks();
    tasks.setTime(room(), TaskTime(friday, 600, alert: true));
    await pump(tester, phone: true);
    tasks.requestSheet(room().id);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(TaskEditor),
      matchesGoldenFile('goldens/task_details_show_in_calendar_phone_dark.png'),
    );
    await tester.pump(const Duration(seconds: 6));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
