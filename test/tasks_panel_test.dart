import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/add_to_calendar.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/editor/image_insertion.dart';
import 'package:kapy_notes/ui/editor/task_details_editing.dart';
import 'package:kapy_notes/ui/calendar/add_to_calendar.dart'
    show copyToCalendarLabel;
import 'package:kapy_notes/ui/page_toolbar.dart';
import 'package:kapy_notes/ui/window_drag_area.dart';
import 'package:kapy_notes/ui/tasks/task_sheet.dart';
import 'package:kapy_notes/ui/tasks/task_marks.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:kapy_notes/ui/tasks/tasks_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'calendar/recording_handoff.dart';
import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'tasks-details-sheet-test.json');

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
  late String errandsId;
  late FocusNode addFocus;

  DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));

  Future<void> setUpTasks(
    WidgetTester tester,
    String body, {
    bool editable = true,
  }) async {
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
    errandsId = notes.create(body: body).id;
    tasks = TasksController(
      notes: notes,
      library: library,
      canEdit: (_) => editable,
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

  Future<void> pumpScreen(
    WidgetTester tester, {
    String? noteId,
    ValueChanged<String>? onOpenNote,
    Widget? toolbar,
    Size size = const Size(1200, 1000),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: TasksScreen(
            prefs: prefs,
            controller: tasks,
            filter: noteId == null
                ? const TaskFilter.all()
                : TaskFilter.note(noteId),
            addFocus: addFocus,
            labelOf: (note) => note.title,
            onOpenNote: onOpenNote ?? (_) {},
            onOpenDone: () {},
            newTaskShortcut: '⌘N',
            toolbar: toolbar,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String noteBody() => notes.byId(errandsId)!.body;

  /// Lets the store's own writes land, so no timer outlives the test.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
  }

  Finder rowOf(String id) => find.byKey(ValueKey(id));

  Finder nameIn(String id, String words) =>
      find.descendant(of: rowOf(id), matching: find.text(words));

  final description = find.byKey(const ValueKey('task-description'));

  /// What the panel is showing: the words of the task's description.
  String sheetDetails(WidgetTester tester) =>
      tester.widget<TextField>(description).controller!.text;

  bool sheetOpen() => find.byType(TaskEditor).evaluate().isNotEmpty;

  testWidgets('clicking a task name opens its panel, read from the note', (
    tester,
  ) async {
    await setUpTasks(
      tester,
      'Errands\n☐ Hide the menu\n  It shrinks to a pill after a few seconds.\n☐ Book flights',
    );
    await pumpScreen(tester);
    final hide = tasks.read().open.first;

    expect(sheetOpen(), isFalse);
    await tester.tap(nameIn(hide.id, 'Hide the menu'));
    await tester.pumpAndSettle();

    expect(sheetOpen(), isTrue);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('task-title')))
          .controller!
          .text,
      'Hide the menu',
    );
    expect(find.byKey(const ValueKey('task-note-row')), findsOneWidget);
    expect(sheetDetails(tester), 'It shrinks to a pill after a few seconds.');
    await settle(tester);
  });

  testWidgets('a note nobody named goes by its first words in the panel\'s '
      'Note row', (tester) async {
    await setUpTasks(tester, '${Note.untitled}\nErrands\n☐ Hide the menu');
    await pumpScreen(tester);
    await tester.tap(nameIn(tasks.read().open.first.id, 'Hide the menu'));
    await tester.pumpAndSettle();

    final row = find.byKey(const ValueKey('task-note-row'));
    expect(
      find.descendant(of: row, matching: find.text('Errands')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.text(Note.untitled)),
      findsNothing,
    );
    expect(find.bySemanticsLabel('Note, Errands'), findsOneWidget);
    await settle(tester);
  });

  testWidgets('the Note row keeps a short name beside Move', (tester) async {
    await setUpTasks(tester, 'Errands\n☐ Hide the menu');
    await pumpScreen(tester, size: const Size(1400, 1000));
    await tester.tap(nameIn(tasks.read().open.first.id, 'Hide the menu'));
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('task-note-row'));
    final under = find.byKey(const ValueKey('task-note-name-under'));
    expect(under, findsNothing);
    final move = tester.getRect(find.byKey(const ValueKey('task-move')));
    final name = tester.getRect(
      find.descendant(of: row, matching: find.text('Errands')),
    );
    expect(name.center.dy, moreOrLessEquals(move.center.dy, epsilon: 1));
    await settle(tester);
  });

  testWidgets('the Note row puts a name too long for its room whole on a '
      'line of its own under Move', (tester) async {
    final row = find.byKey(const ValueKey('task-note-row'));
    final under = find.byKey(const ValueKey('task-note-name-under'));
    const long = 'Everything to sort out before the trip to Lisbon in March';
    await setUpTasks(tester, '$long\n☐ Hide the menu');
    await pumpScreen(tester, size: const Size(1400, 1000));
    await tester.tap(nameIn(tasks.read().open.first.id, 'Hide the menu'));
    await tester.pumpAndSettle();
    expect(under, findsOneWidget);
    final words = find.descendant(of: under, matching: find.text(long));
    expect(words, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: words, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      tester.getRect(words).top,
      greaterThan(
        tester.getRect(find.byKey(const ValueKey('task-move'))).bottom,
      ),
    );
    expect(
      tester.getRect(words).right,
      lessThanOrEqualTo(tester.getRect(row).right),
    );
    expect(find.bySemanticsLabel('Note, $long'), findsOneWidget);
    await settle(tester);
  });

  testWidgets('Desktop 3: the panel is a column the page\'s full height at '
      'its right edge where the page\'s column ends short of it, with its '
      'header in the bar\'s row, a hairline on its left, the words flush and '
      'When under them', (tester) async {
    await setUpTasks(
      tester,
      'Errands\n☐ Hide the menu\n    It shrinks to a pill.\n      Then fades.\n'
      '☐ Book flights',
    );
    const bar = ValueKey('test-bar');
    await pumpScreen(
      tester,
      toolbar: const SizedBox(key: bar, height: 51),
      size: const Size(1400, 1000),
    );
    final hide = tasks.read().open.first;
    final second = tester.getRect(rowOf(tasks.read().open[1].id));
    await tester.tap(nameIn(hide.id, 'Hide the menu'));
    await tester.pumpAndSettle();

    final column = find.byKey(const ValueKey('task-panel'));
    expect(tester.getRect(column), const Rect.fromLTRB(1100, 0, 1400, 1000));
    final palette = tester.element(column).palette;
    expect(
      (tester.widget<DecoratedBox>(column).decoration as BoxDecoration).border,
      Border(left: BorderSide(color: palette.railBorder)),
    );
    final toolbar = tester.getRect(find.byKey(bar));
    expect(toolbar.right, 1100, reason: 'the bar narrows beside it');
    for (final words in ['Task', 'Done']) {
      final at = tester.getCenter(
        find.descendant(of: column, matching: find.text(words)),
      );
      expect(at.dy, inExclusiveRange(toolbar.top, toolbar.bottom));
    }
    expect(sheetDetails(tester), 'It shrinks to a pill.\n  Then fades.');
    final field = tester.getRect(description);
    final when = tester.getRect(find.byKey(const ValueKey('task-time-row')));
    expect(when.top - field.bottom, inInclusiveRange(0, 24));
    final repeat = tester.getRect(
      find.byKey(const ValueKey('task-repeat-row')),
    );
    expect(repeat.top, when.bottom, reason: 'Repeat always follows When');
    expect(
      tester.getRect(find.byKey(const ValueKey('task-note-row'))).top,
      repeat.bottom,
    );
    expect(
      tester.getRect(rowOf(tasks.read().open[1].id)),
      second,
      reason: 'the list stays where it was',
    );
    expect(second.right, lessThanOrEqualTo(1100));
    await settle(tester);
  });

  testWidgets('the Task header is as tall as the bar at a larger text '
      'size, and drags the window everywhere but ⋯ and Done', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await setUpTasks(tester, 'Errands\n☐ Hide the menu\n☐ Book flights');
    await pumpScreen(tester);
    await tester.tap(nameIn(tasks.read().open.first.id, 'Hide the menu'));
    await tester.pumpAndSettle();

    final header = find.byKey(const ValueKey('task-panel-header'));
    expect(
      tester.getSize(header).height,
      closeTo(PageToolbar.height * 1.2, .01),
    );
    final drag = find.descendant(
      of: header,
      matching: find.byType(WindowDragArea),
    );
    expect(drag, findsOneWidget);
    final area = tester.getRect(drag);
    final details = tester.getRect(
      find.descendant(of: header, matching: find.text('Task')),
    );
    final more = tester.getRect(
      find.descendant(
        of: header,
        matching: find.byKey(const ValueKey('task-more')),
      ),
    );
    final close = tester.getRect(
      find.descendant(of: header, matching: find.byType(TextButton)),
    );
    expect(area.left, closeTo(details.right, .01));
    expect(area.right, closeTo(more.left, .01));
    expect(more.right, lessThanOrEqualTo(close.left));
    expect(area.height, closeTo(tester.getSize(header).height - 1, 1));
    final done = find.descendant(of: header, matching: find.text('Done'));
    expect(done.hitTestable(), findsOneWidget);
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(sheetOpen(), isFalse);
    await settle(tester);
  });

  testWidgets('with the details open, a long title shows in full and its '
      'note\'s name sits to its right', (tester) async {
    await setUpTasks(
      tester,
      'Lisbon trip\n☐ Hide the menu\n☐ Renew passport before the trip',
    );
    await pumpScreen(tester);
    final open = tasks.read().open;
    await tester.tap(nameIn(open.first.id, 'Hide the menu'));
    await tester.pumpAndSettle();
    expect(sheetOpen(), isTrue);

    final renew = open.firstWhere(
      (item) => item.words == 'Renew passport before the trip',
    );
    final title = nameIn(renew.id, 'Renew passport before the trip');
    final paragraph = tester.renderObject<RenderParagraph>(title);
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      paragraph.size.width,
      greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity)),
    );
    expect(
      tester.getRect(nameIn(renew.id, 'Lisbon trip')).left,
      greaterThan(tester.getRect(title).right),
    );
    await settle(tester);
  });

  testWidgets(
    'a task with details shows the lines mark, and one without shows none',
    (tester) async {
      await setUpTasks(
        tester,
        'Errands\n☐ Hide the menu\n  It shrinks to a pill.\n☐ Book flights',
      );
      await pumpScreen(tester);
      final open = tasks.read().open;

      Finder markIn(String id) => find.descendant(
        of: rowOf(id),
        matching: find.byWidgetPredicate(
          (widget) => widget is KapyIcon && widget.icon == KapyIcons.alignLeft,
        ),
      );
      expect(markIn(open[0].id), findsOneWidget);
      expect(markIn(open[1].id), findsNothing);
      await settle(tester);
    },
  );

  testWidgets(
    'a note shared to view only shows its details and takes nothing',
    (tester) async {
      await setUpTasks(
        tester,
        'Errands\n☐ Hide the menu\n  It shrinks to a pill.\n☐ Book flights',
        editable: false,
      );
      await pumpScreen(tester);
      final open = tasks.read().open;

      await tester.tap(nameIn(open[0].id, 'Hide the menu'));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(description);
      expect(field.readOnly, isTrue);
      expect(field.decoration?.hintText, isNull);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('task-title')))
            .readOnly,
        isTrue,
      );
      expect(sheetDetails(tester), 'It shrinks to a pill.');
      expect(
        find.text('You can view this note, not change it.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('task-move')), findsNothing);
      expect(find.byKey(const ValueKey('task-move-to-end')), findsNothing);
      expect(find.text('Remove from my list'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('task-box')),
          matching: find.byWidgetPredicate(
            (widget) => widget is Opacity && widget.opacity == lockedBoxOpacity,
          ),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('task-done')));
      await tester.pumpAndSettle();
      await tester.tap(nameIn(open[1].id, 'Book flights'));
      await tester.pumpAndSettle();
      expect(description, findsNothing);
      await settle(tester);
    },
  );

  testWidgets('the arrows move the sheet, Space marks done, Esc closes it', (
    tester,
  ) async {
    await setUpTasks(
      tester,
      'Errands\n☐ One\n  First detail\n☐ Two\n  Second detail',
    );
    await pumpScreen(tester);
    final open = tasks.read().open;

    await tester.tap(nameIn(open[0].id, 'One'));
    await tester.pumpAndSettle();
    expect(sheetDetails(tester), 'First detail');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(sheetDetails(tester), 'Second detail');

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(noteBody(), contains('☑ Two'));
    expect([
      for (final item in tasks.read().open) item.words,
    ], isNot(contains('Two')));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(sheetOpen(), isFalse);
    expect(
      noteBody(),
      'Errands\n☐ One\n  First detail\n☑ Two\n  Second detail',
    );
    await settle(tester);
  });

  testWidgets('a description written in the panel goes under the task, in '
      'its note', (tester) async {
    await setUpTasks(tester, 'Errands\n☐ Book flights');
    await pumpScreen(tester);
    final task = tasks.read().open.first;

    await tester.tap(nameIn(task.id, 'Book flights'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(description).decoration?.hintText,
      'Add a description',
    );
    expect(noteBody(), 'Errands\n☐ Book flights');

    await tester.enterText(description, 'Before Friday.');
    await tester.pumpAndSettle();
    expect(noteBody(), 'Errands\n☐ Book flights\n  Before Friday.');
    await settle(tester);
  });

  testWidgets('an ask made before the screen opened still opens its sheet', (
    tester,
  ) async {
    await setUpTasks(
      tester,
      'Errands\n☐ One\n  First detail\n☐ Two\n  Second detail',
    );
    final two = tasks.read().open[1];
    // The menu bar click that happens while the app is still showing Notes.
    tasks.requestSheet(two.id);
    await pumpScreen(tester);

    expect(sheetOpen(), isTrue);
    expect(sheetDetails(tester), 'Second detail');

    // The same task asked for again still arrives.
    tasks.requestSheet(two.id);
    await tester.pumpAndSettle();
    expect(sheetOpen(), isTrue);
    await settle(tester);
  });

  testWidgets(
    'typing in the sheet leaves a dropped picture exactly as it was',
    (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Hide the menu\n☐ Book flights');
      final note = notes.byId(errandsId)!;
      final caret = note.body.indexOf('\n☐ Book');
      final dropped = attachMediaUnderTask(
        bodyBefore: note.body,
        inserted: insertImagesIntoBody(
          body: note.body,
          existing: note.attachments,
          caret: caret,
          incoming: [
            NoteImageRef(
              offset: 0,
              hash: 'menu-picture',
              key: Uint8List(32),
              mime: 'image/png',
              width: 10,
              height: 10,
              bytes: 8,
            ),
          ],
        ),
      );
      notes.updateDocument(
        note.id,
        dropped.body,
        note.formats,
        dropped.attachments,
      );
      await tasks.reconcileNow();
      final hide = tasks.read().open.first;
      await pumpScreen(tester);

      await tester.tap(nameIn(hide.id, 'Hide the menu'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(TaskDetailPicture),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is KapyIcon && widget.icon == KapyIcons.imageOutlined,
          ),
        ),
        findsOneWidget,
      );

      await tester.enterText(
        description,
        'The menu stays up, then shrinks.\n${sheetDetails(tester)}',
      );
      await tester.pumpAndSettle();

      final body = noteBody();
      expect(
        body,
        'Errands\n☐ Hide the menu\n  The menu stays up, then shrinks.\n  ￼\n\n'
        '☐ Book flights',
      );
      final picture = notes.byId(errandsId)!.attachments.single as NoteImageRef;
      expect(picture.hash, 'menu-picture');
      expect(picture.offset, body.indexOf('￼'));
      await settle(tester);
    },
  );

  group('typing in a parent\'s sheet keeps the nesting inside its details', () {
    const before =
        'Errands\n☐ Pack\n  Bring the big bag\n  \n  ☐ Socks\n'
        '    three pairs\n      • wool ones\n  ☑ Charger\n☐ Book flights';
    final cases = <String, (String Function(String), String)>{
      'an edit in the middle': (
        (words) => words.replaceFirst('three pairs', 'four pairs'),
        before.replaceFirst('    three pairs', '    four pairs'),
      ),
      'a new line': (
        (words) => words.replaceFirst('big bag', 'big bag\nand a lock'),
        before.replaceFirst('big bag\n', 'big bag\n  and a lock\n'),
      ),
      'a deleted line': (
        (words) => words.replaceFirst('\n    • wool ones', ''),
        before.replaceFirst('\n      • wool ones', ''),
      ),
    };
    for (final MapEntry(key: name, value: (edit, after)) in cases.entries) {
      testWidgets(name, (tester) async {
        await setUpTasks(tester, before);
        await pumpScreen(tester);
        final pack = tasks.read().open.first;
        await tester.tap(nameIn(pack.id, 'Pack  1 of 3'));
        await tester.pumpAndSettle();
        expect(
          sheetDetails(tester),
          'Bring the big bag\n\n☐ Socks\n  three pairs\n    • wool ones\n'
          '☑ Charger',
        );

        await tester.enterText(description, edit(sheetDetails(tester)));
        await tester.pumpAndSettle();

        expect(noteBody(), after);
        expect(
          tasks
              .read()
              .open
              .where((item) => item.note.id == errandsId)
              .map((item) => item.words),
          ['Pack', 'Book flights'],
        );
        expect(tasks.read().open.first.groupTotal, 3);
        await settle(tester);
      });
    }
  });

  for (final scale in [1.3, 2.0]) {
    testWidgets('at ${scale}x text, the panel scrolls to its note and '
        'nothing overflows', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final lines = [
        for (var i = 1; i <= 9; i++) '  Line $i of the details',
      ].join('\n');
      await setUpTasks(
        tester,
        'Errands\n☐ Ask the landlord about the boiler service, the latch on '
        'the back bedroom window, the parking permit and spare keys\n  ￼\n'
        '$lines',
      );
      final opened = <String>[];
      await pumpScreen(tester, onOpenNote: opened.add);
      final item = tasks.read().open.firstWhere(
        (item) => item.note.id == errandsId,
      );
      await tester.tap(
        find
            .descendant(
              of: rowOf(item.id),
              matching: find.textContaining('Ask the landlord'),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final open = find.byKey(const ValueKey('task-note-row'));
      await tester.ensureVisible(open);
      await tester.pumpAndSettle();
      final sheet = tester.getRect(find.byType(TaskEditor));
      expect(sheet.contains(tester.getCenter(open)), isTrue);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(opened, [item.note.id]);
      expect(tester.takeException(), isNull);
      await settle(tester);
    });
  }

  testWidgets('a smaller task inside the details counts on its parent', (
    tester,
  ) async {
    await setUpTasks(tester, 'Errands\n☐ Pack\n  ☐ Socks\n  ☑ Charger');
    await pumpScreen(tester);
    final pack = tasks.read().open.first;

    expect(
      find.descendant(
        of: rowOf(pack.id),
        matching: find.textContaining('1 of 3'),
      ),
      findsOneWidget,
    );
    expect(find.text('Socks'), findsNothing);
    expect(pack.groupTotal, 3);
    await settle(tester);
  });

  testWidgets(
    'on a note shared to view only, a row\'s box is faint and takes no tap',
    (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Hide the menu', editable: false);
      await pumpScreen(tester);
      final faint = find.descendant(
        of: rowOf(tasks.read().open.first.id),
        matching: find.byWidgetPredicate(
          (widget) => widget is Opacity && widget.opacity == lockedBoxOpacity,
        ),
      );
      expect(faint, findsOneWidget);
      expect(
        tester
            .widget<GestureDetector>(
              find
                  .ancestor(of: faint, matching: find.byType(GestureDetector))
                  .first,
            )
            .onTap,
        isNull,
      );
      expect(
        tester
            .widget<Semantics>(
              find.ancestor(
                of: faint,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Semantics && widget.properties.checked != null,
                ),
              ),
            )
            .properties
            .enabled,
        isFalse,
      );
      await settle(tester);
    },
  );

  testWidgets('a row\'s box on a note you can change is drawn in full', (
    tester,
  ) async {
    await setUpTasks(tester, 'Errands\n☐ Hide the menu');
    await pumpScreen(tester);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Opacity && widget.opacity == lockedBoxOpacity,
      ),
      findsNothing,
    );
    await settle(tester);
  });

  testWidgets('a Do now task in a note shared to view only has no Done', (
    tester,
  ) async {
    await setUpTasks(tester, 'Errands\n☐ Hide the menu', editable: false);
    tasks.doNow(tasks.read().open.first);
    await pumpScreen(tester);
    expect(tasks.read().open.first.doNow, isTrue);
    expect(find.text('Not finished'), findsOneWidget);
    expect(find.byKey(const ValueKey('tasks-done')), findsNothing);
    await settle(tester);
  });

  testWidgets('adding a task refuses a note shared to view only', (
    tester,
  ) async {
    await setUpTasks(tester, 'Errands\n☐ Hide the menu', editable: false);
    expect(await tasks.add('Book flights', noteId: errandsId), isNull);
    expect(noteBody(), 'Errands\n☐ Hide the menu');
    await settle(tester);
  });

  for (final editable in [true, false]) {
    testWidgets(
      'the Add into list ${editable ? 'offers a note you can change' : 'leaves out a note shared to view only'}',
      (tester) async {
        await setUpTasks(
          tester,
          'Errands\n☐ Hide the menu',
          editable: editable,
        );
        await pumpScreen(tester);
        await tester.tap(find.byKey(const ValueKey('tasks-note-picker')));
        await tester.pumpAndSettle();
        // No note, then Errands and Elsewhere while they can be changed.
        expect(
          find.byType(PopupMenuItem<String>),
          findsNWidgets(editable ? 3 : 1),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
      },
    );

    testWidgets(
      'Tasks narrowed to ${editable ? 'a note you can change has' : 'a note shared to view only has no'} add row',
      (tester) async {
        await setUpTasks(
          tester,
          'Errands\n☐ Hide the menu',
          editable: editable,
        );
        await pumpScreen(tester, noteId: errandsId);
        expect(
          find.byKey(const ValueKey('tasks-add-row')),
          editable ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('You can view this note, not change it.'),
          editable ? findsNothing : findsOneWidget,
        );
        await settle(tester);
      },
    );
  }

  testWidgets(
    'removing a task from a note shared to view only says it only leaves '
    'your list',
    (tester) async {
      await setUpTasks(
        tester,
        'Errands\n☐ Hide the menu\n☐ Book flights',
        editable: false,
      );
      await pumpScreen(tester);
      final before = tasks.read().open.length;
      await tester.tap(
        find.text('Book flights').first,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('task-menu-Remove from my list')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Removed from your list'), findsOneWidget);
      expect(tasks.read().open, hasLength(before - 1));
      expect(noteBody(), 'Errands\n☐ Hide the menu\n☐ Book flights');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(tasks.read().open, hasLength(before));
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
    },
  );

  group('editing in the list (Desktop 3)', () {
    Finder field() => find.byKey(const ValueKey('task-row-field'));

    Future<void> doubleClick(WidgetTester tester, Finder words) async {
      final at = tester.getCenter(words);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
    }

    testWidgets('a double-click edits a row\'s words in place, and Return '
        'writes them into the note', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights\n☐ Call the bank');
      await pumpScreen(tester);
      final book = tasks.read().open.first;
      await doubleClick(tester, nameIn(book.id, 'Book flights'));
      expect(field(), findsOneWidget);
      expect(find.text('↵ save · esc'), findsOneWidget);
      await tester.enterText(field(), 'Book flights to Lisbon');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(field(), findsNothing);
      expect(noteBody(), 'Errands\n☐ Book flights to Lisbon\n☐ Call the bank');
      await settle(tester);
    });

    testWidgets('esc leaves the words as they were', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights');
      await pumpScreen(tester);
      final book = tasks.read().open.first;
      await doubleClick(tester, nameIn(book.id, 'Book flights'));
      await tester.enterText(field(), 'Something else');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(field(), findsNothing);
      expect(noteBody(), 'Errands\n☐ Book flights');
      await settle(tester);
    });

    testWidgets('a row in a note shared to view only does not edit', (
      tester,
    ) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights', editable: false);
      await pumpScreen(tester);
      final book = tasks.read().open.first;
      await doubleClick(tester, nameIn(book.id, 'Book flights'));
      expect(field(), findsNothing);
      await settle(tester);
    });

    testWidgets('a second click on the strip the panel has just covered '
        'edits the row, and one elsewhere on the panel works at once', (
      tester,
    ) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights');
      await pumpScreen(tester);
      final book = tasks.read().open.first;
      final row = tester.getRect(rowOf(book.id));
      await tester.tap(nameIn(book.id, 'Book flights'));
      await tester.pumpAndSettle();
      final panel = tester.getRect(find.byKey(const ValueKey('task-panel')));
      final strip = row.intersect(panel);
      expect(
        strip.isEmpty,
        isFalse,
        reason: 'the panel covers none of the row',
      );
      final done = tester.getRect(find.byKey(const ValueKey('task-done')));
      expect(
        strip.contains(done.center),
        isFalse,
        reason: 'Done stands on the covered strip',
      );
      await tester.tap(find.byKey(const ValueKey('task-done')));
      await tester.pumpAndSettle();
      expect(field(), findsNothing);
      expect(sheetOpen(), isFalse);

      final again = tester.getRect(rowOf(book.id));
      await tester.tap(nameIn(book.id, 'Book flights'));
      await tester.pumpAndSettle();
      final covered = again.intersect(
        tester.getRect(find.byKey(const ValueKey('task-panel'))),
      );
      expect(covered.isEmpty, isFalse);
      await tester.tapAt(covered.center);
      await tester.pumpAndSettle();
      expect(field(), findsOneWidget);
      await settle(tester);
    });
  });

  group('the Task panel', () {
    testWidgets('the title written in the panel goes into the task\'s line', (
      tester,
    ) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights\n  Before Friday.');
      await pumpScreen(tester);
      await tester.tap(nameIn(tasks.read().open.first.id, 'Book flights'));
      await tester.pumpAndSettle();
      final title = find.byKey(const ValueKey('task-title'));
      await tester.enterText(title, 'Book the train');
      await tester.tap(find.byKey(const ValueKey('task-done')));
      await tester.pumpAndSettle();
      expect(sheetOpen(), isFalse);
      expect(noteBody(), 'Errands\n☐ Book the train\n  Before Friday.');
      await settle(tester);
    });

    testWidgets('Move takes the task, with its description, to another '
        'note, and Undo brings it back', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights\n  Before Friday.');
      await pumpScreen(tester);
      final elsewhere = notes.notes.firstWhere(
        (note) => note.body.startsWith('Elsewhere'),
      );
      await tester.tap(nameIn(tasks.read().open.first.id, 'Book flights'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('task-move')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(ValueKey('task-note-choice-${elsewhere.id}')).last,
      );
      await tester.pumpAndSettle();
      expect(noteBody(), 'Errands');
      expect(
        notes.byId(elsewhere.id)!.body,
        contains('☐ Book flights\n  Before Friday.'),
      );
      expect(find.text('Moved to “Elsewhere”'), findsOneWidget);
      expect(sheetOpen(), isTrue, reason: 'the panel follows the task');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(noteBody(), 'Errands\n☐ Book flights\n  Before Friday.');
      expect(notes.byId(elsewhere.id)!.body, isNot(contains('Book flights')));
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
    });

    testWidgets('Delete takes the task out at once, with Undo and no '
        'question', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights\n☐ Call the bank');
      await pumpScreen(tester);
      await tester.tap(nameIn(tasks.read().open.first.id, 'Book flights'));
      await tester.pumpAndSettle();
      final red = tester
          .element(find.byKey(const ValueKey('task-delete')))
          .palette
          .dangerText;
      expect(tester.widget<Text>(find.text('Delete')).style?.color, red);
      await tester.tap(find.byKey(const ValueKey('task-delete')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(sheetOpen(), isFalse);
      expect(find.text('Task deleted'), findsOneWidget);
      expect(noteBody(), 'Errands\n☐ Call the bank');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(noteBody(), 'Errands\n☐ Book flights\n☐ Call the bank');
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
    });

    testWidgets('on a touch screen laid out as a window, a task opens in '
        'its Task sheet, its box 44 pt to tap as the rows\' are', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      await setUpTasks(tester, 'Errands\n☐ Book flights');
      await pumpScreen(tester);
      await tester.tap(nameIn(tasks.read().open.first.id, 'Book flights'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-sheet')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('task-box'))),
        const Size.square(44),
      );
      await tester.tap(find.byKey(const ValueKey('task-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-sheet')), findsNothing);
      await settle(tester);
    });

    testWidgets('a note shared to view only keeps Do now in the panel', (
      tester,
    ) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights', editable: false);
      await pumpScreen(tester);
      await tester.tap(nameIn(tasks.read().open.first.id, 'Book flights'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-do-now')), findsOneWidget);
      expect(find.byKey(const ValueKey('task-move-to-end')), findsNothing);
      await settle(tester);
    });
  });

  group('the composer (Desktop 3)', () {
    final words = find.byKey(const ValueKey('tasks-add-field'));
    final more = find.byKey(const ValueKey('tasks-add-description'));
    final add = find.byKey(const ValueKey('tasks-add-button'));

    testWidgets('rests as one row, and opens into Description, When, the '
        'note and Add once it is being written', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights');
      await pumpScreen(tester);
      expect(more, findsNothing);
      expect(find.text('⌘N'), findsOneWidget);
      addFocus.requestFocus();
      await tester.pumpAndSettle();
      expect(more, findsOneWidget);
      expect(find.byKey(const ValueKey('tasks-add-when')), findsOneWidget);
      expect(find.byKey(const ValueKey('tasks-note-picker')), findsOneWidget);
      expect(
        tester
            .widget<Semantics>(
              find.ancestor(of: add, matching: find.byType(Semantics)).first,
            )
            .properties
            .enabled,
        isFalse,
        reason: 'Add waits for words',
      );
      await tester.enterText(words, 'Pack');
      await tester.pump();
      expect(
        tester
            .widget<Semantics>(
              find.ancestor(of: add, matching: find.byType(Semantics)).first,
            )
            .properties
            .enabled,
        isTrue,
      );
      await settle(tester);
    });

    testWidgets('Return in the description adds the task with it, and the '
        'composer stays for the next one', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights');
      await pumpScreen(tester, noteId: errandsId);
      addFocus.requestFocus();
      await tester.pumpAndSettle();
      await tester.enterText(words, 'Pack');
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.enterText(more, 'The big bag');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(noteBody(), 'Errands\n☐ Book flights\n☐ Pack\n  The big bag');
      expect(tester.widget<TextField>(words).controller!.text, isEmpty);
      expect(tester.widget<TextField>(more).controller!.text, isEmpty);
      expect(addFocus.hasFocus, isTrue);
      await settle(tester);
    });

    testWidgets('Return in the title adds at once, as before', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights');
      await pumpScreen(tester, noteId: errandsId);
      addFocus.requestFocus();
      await tester.pumpAndSettle();
      await tester.enterText(words, 'Pack');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(noteBody(), 'Errands\n☐ Book flights\n☐ Pack');
      await settle(tester);
    });

    testWidgets('↵ Add adds what is written', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Book flights');
      await pumpScreen(tester, noteId: errandsId);
      addFocus.requestFocus();
      await tester.pumpAndSettle();
      await tester.enterText(words, 'Pack');
      await tester.pump();
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(noteBody(), 'Errands\n☐ Book flights\n☐ Pack');
      await settle(tester);
    });
  });

  group('copy to another calendar', () {
    final tuesday = DateTime(2026, 11, 17);
    final copy = find.byKey(const ValueKey('task-menu-$copyToCalendarLabel'));

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('task-more')));
      await tester.pumpAndSettle();
    }

    testWidgets('a task with a time has Copy to another calendar… in its ⋯, '
        'handing its time and note to the calendar picked', (tester) async {
      final handoff = RecordingHandoff().install();
      await setUpTasks(tester, 'Errands\n☐ Send the report\n☐ Book flights');
      final item = tasks.read().open.firstWhere((i) => i.note.id == errandsId);
      tasks.setTime(item, TaskTime(tuesday, 16 * 60, alert: false));
      await pumpScreen(tester);
      await tester.tap(nameIn(item.id, 'Send the report'));
      await tester.pumpAndSettle();
      expect(find.text(copyToCalendarLabel), findsNothing);
      await openMenu(tester);
      expect(copy, findsOneWidget);
      await tester.tap(copy);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apple Calendar'));
      await tester.pumpAndSettle();
      final (choice, draft) = handoff.opened.single;
      expect(choice, const CalendarChoice(CalendarApp.device));
      expect(draft.title, 'Send the report');
      expect(draft.start, DateTime(2026, 11, 17, 16));
      expect(draft.from, 'From “Errands” in Kapy Notes');
      await settle(tester);
    });

    testWidgets('a task with no day, or done, has none', (tester) async {
      RecordingHandoff().install();
      await setUpTasks(tester, 'Errands\n☐ Send the report\n☐ Book flights');
      await pumpScreen(tester);
      final item = tasks.read().open.firstWhere(
        (i) => i.words == 'Book flights',
      );
      await tester.tap(nameIn(item.id, 'Book flights'));
      await tester.pumpAndSettle();
      await openMenu(tester);
      expect(copy, findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      tasks.setTime(item, TaskTime(tuesday, 9 * 60, alert: false));
      await tester.pumpAndSettle();
      await openMenu(tester);
      expect(copy, findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('task-box')));
      await tester.pumpAndSettle();
      await openMenu(tester);
      expect(copy, findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      await settle(tester);
    });
  });

  group('repeating', () {
    final tuesday = DateTime(2026, 11, 17);

    /// Makes the first open task of the note repeat every Tuesday at 16:00,
    /// with [ticks].
    TaskItem repeatFirst({Map<String, int> ticks = const {}}) {
      final item = tasks.read().open.firstWhere((i) => i.note.id == errandsId);
      tasks.setWhen(
        item,
        TaskTime(tuesday, 16 * 60, alert: true),
        repeat: TaskRepeat.weekly(tuesday),
      );
      final entry = tasks.index.byId(item.id)!;
      tasks.index.update(entry.copyWith(ticks: ticks));
      return tasks.read().open.firstWhere((i) => i.id == item.id);
    }

    testWidgets('the panel shows Repeat under When, with Last done and Skip '
        'for a task that repeats, and the row its mark', (tester) async {
      await setUpTasks(tester, 'Errands\n☐ Send the report\n☐ Book flights');
      final item = repeatFirst(
        ticks: {
          '2026-11-10': DateTime(2026, 11, 10, 16).millisecondsSinceEpoch,
        },
      );
      await pumpScreen(tester);
      expect(
        find.descendant(of: rowOf(item.id), matching: find.byType(RepeatMark)),
        findsOneWidget,
      );
      await tester.tap(nameIn(item.id, 'Send the report'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-repeat-row')), findsOneWidget);
      expect(find.text('Every Tuesday'), findsOneWidget);
      expect(find.text('Last done Tue 10 Nov'), findsOneWidget);
      // The When row carries no mark: Repeat follows it.
      expect(
        find.descendant(
          of: find.byType(TaskEditor),
          matching: find.byType(RepeatMark),
        ),
        findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey('task-skip')));
      await tester.pumpAndSettle();
      expect(tasks.index.byId(item.id)!.time.v!.day, DateTime(2026, 11, 24));
      expect(find.text('Skipped to Tue 24 Nov'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(tasks.index.byId(item.id)!.time.v!.day, tuesday);
      expect(tasks.index.byId(item.id)!.repeating, TaskRepeat.weekly(tuesday));

      final other = tasks.read().open.firstWhere(
        (i) => i.words == 'Book flights',
      );
      await tester.tap(nameIn(other.id, 'Book flights'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('task-repeat-row')),
          matching: find.text('Never'),
        ),
        findsOneWidget,
        reason: 'Repeat shows for every task, Never until it is set',
      );
      await settle(tester);
    });

    testWidgets('the panel\'s box ticks through the one tick: the panel '
        'stays, When shows the next date, and the toast says it with Undo', (
      tester,
    ) async {
      await setUpTasks(tester, 'Errands\n☐ Send the report');
      final item = repeatFirst();
      await pumpScreen(tester);
      await tester.tap(nameIn(item.id, 'Send the report'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('task-box')));
      await tester.pumpAndSettle();
      expect(find.text('Next: Tue 24 Nov'), findsOneWidget);
      expect(noteBody(), 'Errands\n☐ Send the report');
      expect(tasks.index.byId(item.id)!.time.v!.day, DateTime(2026, 11, 24));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(tasks.index.byId(item.id)!.time.v!.day, tuesday);
      await settle(tester);
    });

    testWidgets('golden: the Task panel with Repeat, dark', (tester) async {
      await setUpTasks(
        tester,
        'Errands\n☐ Send the report\n  Numbers from Friday.',
      );
      final item = repeatFirst(
        ticks: {
          '2026-11-10': DateTime(2026, 11, 10, 16).millisecondsSinceEpoch,
        },
      );
      await pumpScreen(tester);
      await tester.tap(nameIn(item.id, 'Send the report'));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(TaskEditor),
        matchesGoldenFile('goldens/task_panel_repeat_dark.png'),
      );
      await settle(tester);
    });

    testWidgets('on a note shared to view only, Repeat reads without Skip', (
      tester,
    ) async {
      await setUpTasks(tester, 'Errands\n☐ Send the report', editable: false);
      final item = repeatFirst();
      await pumpScreen(tester);
      await tester.tap(nameIn(item.id, 'Send the report'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-repeat-row')), findsOneWidget);
      expect(find.byKey(const ValueKey('task-skip')), findsNothing);
      await settle(tester);
    });
  });
}
