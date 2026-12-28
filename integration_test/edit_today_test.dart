// A note last edited on an earlier day is stamped today once it is edited,
// and keeps its row in the list, and the page its day, while it stays open;
// once another note opens, it moves under Today (KAPY-220, KAP-1049). On the
// desktop the person actually runs: the real window, clock and time zone, and on Windows keys
// from the system's own keyboard input, so the words reach the editor the way
// typing does. Elsewhere the words come through the editor's controller: a
// Mac runner has no keyboard to send, and xdotool under Xvfb loses keys.
//
//   flutter test integration_test/edit_today_test.dart -d windows
//   xvfb-run -a flutter test integration_test/edit_today_test.dart -d linux
//   flutter test integration_test/edit_today_test.dart -d macos
import 'dart:io' show Platform, Process;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/notes_grouping.dart' show dayShown;
import 'package:kapy_notes/ui/notes_list.dart' show NotesGroupHeading;
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/fake_kapy_ai.dart';
import 'offline_binding.dart';
import 'rates_support.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'edit-today-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  offlineBinding();

  late NotesStore notes;
  late NoteDayStore days;
  late LayoutPrefs prefs;

  DateTime today() => dayShown(DateTime.now(), prefs.displayTime);

  /// The app over two notes: Groceries, last edited yesterday morning, and
  /// Plan, edited just now.
  Future<void> launch(
    WidgetTester tester, {
    Size size = const Size(1100, 640),
    bool list = true,
  }) async {
    await windowManager.ensureInitialized();
    await windowManager.setBounds(const Offset(40, 40) & size);
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1, 10);
    Map<String, Object?> note(String body, DateTime at) => {
      'id': body.split('\n').first,
      'body': body,
      'createdAt': at.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
      'updatedAt': at.millisecondsSinceEpoch,
    };
    store.data['notes.v1'] = [
      note('Plan\nWrite the report', now.subtract(const Duration(seconds: 5))),
      note('Groceries\nEggs', yesterday),
    ];
    notes = NotesStore(store);
    days = NoteDayStore(store);
    prefs = LayoutPrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    final tags = TagStore(store);
    await notes.load();
    await tags.load();
    await days.load();
    final tasks = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
    );
    await tasks.load();
    if (prefs.sidebarVisible != list) prefs.toggleSidebar();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: shortcuts,
        tags: tags,
        days: days,
        tasks: tasks,
        kapyAi: FakeKapyAi(),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    // ignore: avoid_print
    print(
      'edit_today: ${Platform.operatingSystem}, now ${DateTime.now()} '
      '${DateTime.now().timeZoneName} ${DateTime.now().timeZoneOffset}, '
      'today shown ${today()}',
    );
  }

  /// The list's day headings, newest first.
  final dayHeadings = find.byWidgetPredicate(
    (widget) =>
        widget is NotesGroupHeading &&
        widget.key is ValueKey<String> &&
        (widget.key! as ValueKey<String>).value.startsWith('day-heading-'),
  );

  DateTime dayOf(NotesGroupHeading heading) {
    final [year, month, day] = (heading.key! as ValueKey<String>).value
        .substring('day-heading-'.length)
        .split('-')
        .map(int.parse)
        .toList();
    return DateTime(year, month, day);
  }

  /// The days the list heads, newest first.
  List<DateTime> listedDays(WidgetTester tester) => [
    for (final heading in tester.widgetList<NotesGroupHeading>(dayHeadings))
      dayOf(heading),
  ];

  final field = find.byType(NoteField);

  /// Types [words] into the note on screen, through the system's keyboard
  /// input on Windows: after a click in the note that takes
  /// the caret to its end, or with [click] false, at the caret as it is.
  Future<void> type(
    WidgetTester tester,
    String words, {
    bool click = true,
  }) async {
    if (click) {
      final box = tester.getRect(field);
      await tester.tapAt(
        Offset(box.right - 24, box.bottom - 12),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }
    final controller = tester.widget<NoteField>(field).controller;
    final before = controller.text;
    if (Platform.isWindows) {
      await windowManager.focus();
      final keys = words.replaceAllMapped(
        RegExp(r'[+^%~(){}\[\]]'),
        (m) => '{${m[0]}}',
      );
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        'Add-Type -AssemblyName System.Windows.Forms; '
            "${click ? "[System.Windows.Forms.SendKeys]::SendWait('^{END}'); " : ''}"
            "[System.Windows.Forms.SendKeys]::SendWait('$keys')",
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    } else {
      controller.value = TextEditingValue(
        text: '$before$words',
        selection: TextSelection.collapsed(
          offset: before.length + words.length,
        ),
      );
    }
    for (var i = 0; i < 40 && !controller.text.endsWith(words); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(
      controller.text,
      endsWith(words),
      reason:
          'the keys reached the editor (it held "$before"; the notes are '
          '${[for (final note in notes.allNotes) note.body]})',
    );
  }

  /// The days the list's strong headings name: the page's own day.
  List<DateTime> pageDays(WidgetTester tester) => [
    for (final heading in tester.widgetList<NotesGroupHeading>(dayHeadings))
      if (heading.strong) dayOf(heading),
  ];

  DateTime yesterday() {
    final day = today().subtract(const Duration(days: 1));
    return DateTime(day.year, day.month, day.day);
  }

  /// [id] was edited today and still sits under yesterday, on yesterday's
  /// page, while it is the note open.
  void expectHeld(WidgetTester tester, String id) {
    final note = notes.byId(id)!;
    final shown = dayShown(note.updatedAt, prefs.displayTime);
    // ignore: avoid_print
    print(
      'edit_today: $id updatedAt ${note.updatedAt} shows on $shown, '
      'own day ${days.shownDayOf(id)}, list heads ${listedDays(tester)}',
    );
    expect(shown, today(), reason: 'the edit is stamped today');
    expect(days.shownDayOf(id), isNull, reason: 'it has no day of its own');
    expect(listedDays(tester), [
      today(),
      yesterday(),
    ], reason: 'the open note keeps its row under yesterday');
    expect(
      pageDays(tester),
      contains(yesterday()),
      reason: 'the page keeps its day while the note is open',
    );
  }

  /// Plan opened, yesterday's note has gone under Today, and the page with
  /// it.
  Future<void> expectOnTodayAfterAnother(WidgetTester tester) async {
    await tester.tap(
      find.widgetWithText(NoteRow, 'Plan'),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(tester.widget<NoteField>(field).controller.text, startsWith('Plan'));
    expect(listedDays(tester), [
      today(),
    ], reason: "yesterday's only note is under Today now");
    expect(pageDays(tester), [today()], reason: 'the page shows today');
  }

  testWidgets("a note of yesterday's, picked by its day, once typed in, keeps "
      'its row and the page its day, and moves under Today once another note '
      'opens', (tester) async {
    await launch(tester);
    final yesterday = today().subtract(const Duration(days: 1));
    expect(listedDays(tester), [
      today(),
      DateTime(yesterday.year, yesterday.month, yesterday.day),
    ]);
    // Picked from the day in the toolbar, whose three days open from its
    // date at any window width.
    if (find.byKey(const ValueKey('day-navigator')).evaluate().isEmpty) {
      await tester.tap(
        find.byKey(const ValueKey('day-strip-date')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(
      find
          .byKey(
            ValueKey(
              'day-strip-${yesterday.year}-${yesterday.month}-${yesterday.day}',
            ),
          )
          .hitTestable()
          .first,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<NoteField>(field).controller.text,
      startsWith('Groceries'),
    );
    await type(tester, ' and milk');
    expectHeld(tester, 'Groceries');
    // The editor kept the keyboard and the caret.
    await type(tester, ', eggs', click: false);
    expectHeld(tester, 'Groceries');
    await expectOnTodayAfterAnother(tester);
  });

  testWidgets("a note opened from yesterday's heading in the list, once typed "
      'in, keeps its row and the page its day, and moves under Today once '
      'another note opens', (tester) async {
    await launch(tester);
    await tester.tap(
      find.widgetWithText(NoteRow, 'Groceries'),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<NoteField>(field).controller.text,
      startsWith('Groceries'),
    );
    await type(tester, ' and bread');
    expectHeld(tester, 'Groceries');
    // The editor kept the keyboard and the caret.
    await type(tester, ', eggs', click: false);
    expectHeld(tester, 'Groceries');
    await expectOnTodayAfterAnother(tester);
  });

  testWidgets("in a new window, 600 wide with the list hidden, a note of "
      "yesterday's picked from the calendar, once typed in, keeps the page on "
      'its day', (tester) async {
    await launch(tester, size: const Size(600, 720), list: false);
    final date = find.byKey(const ValueKey('day-strip-date'));
    String dateShown() => tester
        .widgetList<Text>(
          find.descendant(of: date, matching: find.byType(Text)),
        )
        .map((text) => text.data)
        .join();
    // The day button names the day the page shows, today's at first.
    final todayShown = dateShown();
    await tester.tap(date, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    // The navigator opens on the days around the one shown, yesterday among
    // them.
    final yesterday = today().subtract(const Duration(days: 1));
    final yesterdayCell = find.byKey(
      ValueKey(
        'day-strip-${yesterday.year}-${yesterday.month}-${yesterday.day}',
      ),
    );
    // A click there lands on the day, not on the chrome beside the page
    // (KAP-884).
    expect(yesterdayCell.hitTestable(), findsOneWidget);
    await tester.tap(yesterdayCell, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(dateShown(), isNot(todayShown));
    expect(
      tester.widget<NoteField>(field).controller.text,
      startsWith('Groceries'),
    );
    await type(tester, ' and milk');
    expect(dateShown(), isNot(todayShown), reason: 'the page keeps its day');
    expect(days.shownDayOf('Groceries'), isNull);
    expect(
      dayShown(notes.byId('Groceries')!.updatedAt, prefs.displayTime),
      today(),
    );
    await type(tester, ', eggs', click: false);
    expect(dateShown(), isNot(todayShown));
    expect(dateShown(), contains('${yesterday.day}'), reason: "yesterday's");
  });
}
