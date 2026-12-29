import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/rendering.dart' show RenderAnimatedOpacity;
import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsAction, SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/audio/voice_recording_controller.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/system_region.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/editor_workspace.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:kapy_notes/data/writing_streak.dart';
import 'package:kapy_notes/print/print_fonts.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/ui/calendar/phone_calendar.dart';
import 'package:kapy_notes/ui/day_strip.dart' show DayPicker;
import 'package:kapy_notes/ui/editor/note_editor.dart'
    show NoteEditor, NoteEditorState;
import 'package:kapy_notes/ui/editor/note_field.dart'
    show NoteField, NoteFieldState;
import 'package:kapy_notes/ui/editor/note_header.dart' show NoteMetaRow;
import 'package:kapy_notes/ui/empty_state.dart' show EmptyState;
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:kapy_notes/ui/home_page.dart' show HomePage;
import 'package:kapy_notes/ui/notebook_paper.dart';
import 'package:kapy_notes/ui/page_turn.dart' show PageTurn;
import 'package:kapy_notes/ui/phone_note_header.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:kapy_notes/ui/sidebar_timestamp.dart' show SidebarTimestamp;
import 'package:kapy_notes/ui/spaces_rail.dart' show PhoneSpaces, PhoneTab;
import 'package:kapy_notes/ui/notes_list.dart' show NoteListRowFace;
import 'package:kapy_notes/ui/reminders/reminder_notices.dart'
    show ReminderIcons;
import 'package:kapy_notes/ui/tag_ui.dart' show TagPicker;
import 'package:kapy_notes/ui/tasks/task_sheet.dart' show TaskEditor;
import 'package:kapy_notes/ui/tasks/tasks_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore, openNoteBody, openNoteField, pickDay;
import 'kapy_icon_finder.dart';
import 'notify/fakes.dart' show FakeHost;
import 'support/note_driver.dart';
import 'sync/fake_server.dart';
import 'test_fonts.dart';
import 'support/ask_bar.dart';

/// Wed 19 Nov 2025, 9:41, the week M09's phone draws.
final _now = DateTime(2025, 11, 19, 9, 41);

late MemoryStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late TagStore tags;
late FolderStore folders;
late NoteDayStore days;
late TaskLibrary tasks;

Map<String, Object?> _note(String id, String body, DateTime edited) => {
  'id': id,
  'body': body,
  'createdAt': edited.millisecondsSinceEpoch,
  'updatedAt': edited.millisecondsSinceEpoch,
};

final header = find.byKey(const ValueKey('phone-note-header'));
final tasksLine = find.byKey(const ValueKey('page-tasks-line'));

class _OpenGate implements HiddenNotesGate {
  @override
  Future<bool> ensureConfigured(BuildContext context) async => true;

  @override
  Future<bool> unlock(BuildContext context) async => true;

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<bool> usesPin() async => false;

  @override
  Future<bool> changePin(BuildContext context) async => false;
}

Finder day(int date) => find.byKey(ValueKey('day-strip-2025-11-$date'));

void main() {
  setUpAll(loadTestFonts);

  setUp(() async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    store = MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data['notes.v1'] = [
      _note('mon-a', 'Gym plan\nLegs', DateTime(2025, 11, 17, 7, 30)),
      _note('mon-b', 'Budget\nRent', DateTime(2025, 11, 17, 18, 10)),
      _note('tue', 'Standup notes\nShip it', DateTime(2025, 11, 18, 10, 5)),
      _note(
        'renewal',
        'Renewal notes\nScope and contract\n☐ Send the renewal\n'
            '☐ Read the signed copy',
        DateTime(2025, 11, 17, 21, 0),
      ),
      _note('errands', 'Errands\n☐ Buy milk', DateTime(2025, 11, 19, 8, 0)),
      _note(
        'arjun',
        'Call with Arjun\nPricing page by Friday.\n☐ Send the deck',
        DateTime(2025, 11, 19, 8, 55),
      ),
    ];
    notes = NotesStore(store, now: () => _now);
    prefs = LayoutPrefs(store);
    tags = TagStore(store, now: () => _now);
    await tags.load();
    folders = FolderStore(store, now: () => _now);
    await folders.load();
    days = NoteDayStore(store, now: () => _now);
    await days.load();
    tasks = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
      now: () => _now,
    );
  });

  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  /// Files Call with Arjun in Work › Clients › Acme, with two tags, and
  /// gives Renewal notes Fri 21.
  void seed({List<String> path = const ['Work', 'Clients', 'Acme']}) {
    String? parent;
    for (final name in path) {
      parent = folders.create(name, parentId: parent)!.id;
    }
    folders.file(['arjun'], parent);
    tags.setTags('arjun', [tags.create('Work')!.id, tags.create('Acme')!.id]);
    days.setDay('renewal', DateTime(2025, 11, 21));
  }

  Future<void> pump(
    WidgetTester tester, {
    double width = 390,
    double height = 844,
    bool withTasks = true,
    Account? account,
    VoiceRecordingController? recording,
    ReminderScheduler? reminders,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.reset);
    await notes.load();
    prefs.load();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        tags: tags,
        folders: folders,
        days: days,
        tasks: withTasks ? tasks : null,
        account: account,
        recording: recording,
        reminders: reminders,
        hiddenNotesGate: _OpenGate(),
      ),
    );
    if (withTasks) await tester.runAsync(tasks.reconcileNow);
    await tester.pumpAndSettle();
  }

  /// Taps [date] in the week, which shows that day's tabs: on its first
  /// visit its notes, the earliest started in front.
  Future<void> open(WidgetTester tester, int date) async {
    await tester.tap(day(date));
    await tester.pumpAndSettle();
  }

  /// Taps [date], a day with no notes, and then New note on its page.
  Future<void> writeOn(WidgetTester tester, int date) async {
    await tester.tap(day(date));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New note'));
    await tester.pumpAndSettle();
  }

  /// Three tabs in today's row, as a person can leave it, Call with Arjun,
  /// Standup notes and Gym plan, with Standup notes open.
  Future<void> threeTabs(WidgetTester tester) async {
    seed();
    store.data[EditorWorkspace.storeKey] = {
      'shown': WritingStreak.dayOf(_now),
      'tabs': [
        {
          'panes': ['arjun'],
        },
        {
          'panes': ['tue'],
        },
        {
          'panes': ['mon-a'],
        },
      ],
      'tab': 1,
    };
    await pump(tester, width: 430);
  }

  Future<void> openMore(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
  }

  group("a note's time in the notes list", () {
    for (final mac in [true, false]) {
      final where = mac ? 'desktop' : 'phone';
      testWidgets("a time still to come takes the edit time's place, with a "
          'grey bell when it reminds and a grey clock when it does not; a '
          'time gone by gives it back ($where)', (tester) async {
        if (mac) AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        final today = DateTime(2025, 11, 19);
        days.setTime('errands', today, 900, alert: true);
        days.setTime('tue', today, 1080, alert: false);
        days.setTime('arjun', today, 540, alert: true);
        await pump(tester, width: mac ? 1200 : 390);
        if (!mac) {
          await tester.tap(find.byKey(const ValueKey('note-back')));
          await tester.pumpAndSettle();
        }

        String dateOf(String id) => tester
            .widgetList<NoteListRowFace>(find.byType(NoteListRowFace))
            .firstWhere((face) => face.note.id == id)
            .date;
        expect(dateOf('errands'), '15:00');
        expect(dateOf('tue'), '18:00');
        expect(dateOf('arjun'), '8:55', reason: '9:00 has gone by at 9:41');
        final marked = find.byKey(const ValueKey('note-row-time'));
        expect(marked, findsNWidgets(2));
        Finder markOf(String time) => find.ancestor(
          of: find.descendant(of: marked, matching: find.text(time)),
          matching: marked,
        );
        expect(
          find.descendant(
            of: markOf('15:00'),
            matching: findKapyIcon(ReminderIcons.bell),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: markOf('18:00'),
            matching: findKapyIcon(KapyIcons.scheduleRounded),
          ),
          findsOneWidget,
          reason: "a time that doesn't remind is a clock, not an edit time",
        );
      });
    }
  });

  group('a tapped reminder, once the page is up', () {
    Future<ReminderScheduler> pumpWithReminders(WidgetTester tester) async {
      final reminders = ReminderScheduler(
        host: FakeHost(),
        read: () => const [],
        store: MemoryStore(),
        now: () => _now,
      );
      addTearDown(reminders.dispose);
      await pump(tester, reminders: reminders);
      return reminders;
    }

    void tap(ReminderScheduler reminders, ReminderTap tap) =>
        reminders.taps.offer(tap.payload(at: _now, exact: true));

    testWidgets("a task's opens Tasks with the task's page", (tester) async {
      final reminders = await pumpWithReminders(tester);
      final deck = tasks.index.entries.firstWhere(
        (entry) => entry.noteId == 'arjun',
      );
      tap(
        reminders,
        ReminderTap(ReminderKind.task, recordId: deck.id, noteId: 'arjun'),
      );
      await tester.pumpAndSettle();
      expect(reminders.taps.pending, isNull);
      expect(find.byType(TaskEditor), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TaskEditor),
          matching: find.text('Send the deck'),
        ),
        findsOneWidget,
      );
    });

    testWidgets("a meeting's no longer in the calendar opens its day in "
        'Calendar, and makes no note', (tester) async {
      seed();
      final reminders = await pumpWithReminders(tester);
      final count = notes.allNotes.length;
      final start = DateTime(2025, 11, 19, 10).toUtc().millisecondsSinceEpoch;
      tap(
        reminders,
        ReminderTap(
          ReminderKind.meeting,
          recordId: 'google\u0000work\u0000gone\u0000@$start',
          noteId: '',
        ),
      );
      await tester.pumpAndSettle();
      expect(reminders.taps.pending, isNull);
      expect(find.byType(PhoneCalendar), findsOneWidget);
      expect(notes.allNotes, hasLength(count));
    });

    testWidgets("a note's opens the note", (tester) async {
      final reminders = await pumpWithReminders(tester);
      tap(
        reminders,
        const ReminderTap(ReminderKind.note, recordId: 'tue', noteId: 'tue'),
      );
      await tester.pumpAndSettle();
      expect(reminders.taps.pending, isNull);
      expect(openNoteBody(tester), startsWith('Standup notes'));
    });
  });

  testWidgets("a day's own page, with no note, is the colour of a note's "
      'page, not white (KAP-1049)', (tester) async {
    seed();
    await pump(tester);
    await open(tester, 20);
    final page = find.descendant(
      of: find.byType(EmptyState),
      matching: find.byType(Container),
    );
    final colours = [
      for (final box in tester.widgetList<Container>(page)) box.color,
    ].whereType<Color>();
    expect(colours, isNotEmpty);
    // What a note's page stands on (_phoneNoteArea).
    expect(colours.first, tester.element(header).palette.sidebarColor);
  });

  group('the header', () {
    testWidgets('has Back, the day, and More, with no Home and no sage '
        'Share', (tester) async {
      seed();
      await pump(tester);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));

      final back = find.byKey(const ValueKey('note-back'));
      expect(
        find.descendant(of: back, matching: find.text('Back')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('page-day')),
          matching: find.text('19'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('page-more')), findsOneWidget);
      expect(find.byKey(const ValueKey('page-share')), findsNothing);
      expect(find.text('Home'), findsNothing);
      expect(find.text('Notes'), findsNothing);
      for (final key in ['note-back', 'page-day', 'page-more']) {
        final size = tester.getSize(find.byKey(ValueKey(key)));
        expect(size.height, greaterThanOrEqualTo(44), reason: key);
        expect(size.width, greaterThanOrEqualTo(44), reason: key);
      }

      // ← is the app's own back arrow, as the phone's other pages draw it.
      expect(
        find.descendant(
          of: back,
          matching: findKapyIcon(KapyIcons.arrowBackRounded),
        ),
        findsOneWidget,
      );

      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
    });

    testWidgets('a note with a calculation has its switch in More alone, at '
        'any width, saying what it does (KAP-601, KAP-1049)', (tester) async {
      final seeded = store.data['notes.v1']! as List;
      final arjun = seeded.indexWhere((n) => (n as Map)['id'] == 'arjun');
      seeded[arjun] = _note(
        'arjun',
        'Call with Arjun\n40 × 12\n☐ Send the deck',
        DateTime(2025, 11, 19, 8, 55),
      );
      for (final width in [430.0, 375.0, 320.0]) {
        await pump(tester, width: width);
        expect(openNoteBody(tester), startsWith('Call with Arjun'));
        expect(
          find.byKey(const ValueKey('note-calculations')),
          findsNothing,
          reason: 'no lone calculator in the header at $width',
        );
      }
      await openMore(tester);
      expect(find.text('Hide calculations'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('page-more-calculations')));
      await tester.pumpAndSettle();
      expect(notes.calculationsHidden('arjun'), isTrue);
      await openMore(tester);
      await tester.tap(find.byKey(const ValueKey('page-more-calculations')));
      await tester.pumpAndSettle();
      expect(notes.calculationsHidden('arjun'), isFalse);
    });

    testWidgets('the whole page lies on the canvas, not the pane, the header '
        'with it, and its paper is told so (N1, 2IW2-0 / 2J0E-0)', (
      tester,
    ) async {
      seed();
      await pump(tester);
      final editor = find.byType(NoteEditor);
      final palette = tester.element(editor).palette;
      expect(palette.sidebarColor, isNot(palette.paperColor));
      expect(
        find.descendant(
          of: editor,
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.color == palette.sidebarColor,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: editor,
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.color == palette.paperColor,
          ),
        ),
        findsNothing,
      );
      expect(
        tester.widget<NotebookPaper>(find.byType(NotebookPaper)).canvas,
        isTrue,
      );

      // The header, the week and the tasks line are on the same ground: the
      // page's Scaffold, and nothing between it and the note in pane grey.
      final scaffold = find.ancestor(
        of: header,
        matching: find.byType(Scaffold),
      );
      expect(
        tester.widget<Scaffold>(scaffold.first).backgroundColor,
        palette.sidebarColor,
      );
      for (final of in [header, editor]) {
        expect(
          find.ancestor(
            of: of,
            matching: find.byWidgetPredicate(
              (w) =>
                  (w is ColoredBox && w.color == palette.paperColor) ||
                  (w is Scaffold && w.backgroundColor == palette.paperColor),
            ),
          ),
          findsNothing,
        );
      }
    });

    testWidgets('the day is a 30 chip on the control fill, its figure in '
        'the text colour on today too (2IW2-0), in a 44 pt target', (
      tester,
    ) async {
      seed();
      await pump(tester);
      final palette = tester.element(header).palette;
      final chip = find.byKey(const ValueKey('page-day-chip'));
      Color figure(String date) => tester
          .widget<Text>(find.descendant(of: chip, matching: find.text(date)))
          .style!
          .color!;

      final size = tester.getSize(chip);
      expect(size.width, inInclusiveRange(30, 34));
      expect(size.height, 30);
      expect(
        tester.getSize(find.byKey(const ValueKey('page-day'))),
        const Size(44, 44),
      );
      expect(
        (tester.widget<Container>(chip).decoration! as BoxDecoration).color,
        palette.controlBackground,
      );
      expect(figure('19'), palette.textPrimary);

      await open(tester, 21);
      expect(
        (tester.widget<Container>(chip).decoration! as BoxDecoration).color,
        palette.controlBackground,
      );
      expect(figure('21'), palette.textPrimary);
    });

    testWidgets('the day button opens Go to a day, and a day picked there '
        'opens (KAP-1049)', (tester) async {
      seed();
      await pump(tester);
      expect(day(19), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('page-day')));
      await tester.pumpAndSettle();
      expect(find.text('Go to a day'), findsOneWidget);
      expect(day(19), findsOneWidget, reason: 'the week stays');
      await tester.tap(find.byKey(const ValueKey('day-month-2025-11-18')));
      await tester.pumpAndSettle();
      expect(find.text('Go to a day'), findsNothing);
      expect(openNoteBody(tester), startsWith('Standup notes'));
    });

    testWidgets('Go to a day marks the days with notes and counts them as '
        'the week does (KAP-1049)', (tester) async {
      final semantics = tester.ensureSemantics();
      seed();
      await pump(tester);
      final weekSays = tester.getSemantics(day(17)).label;
      await tester.tap(find.byKey(const ValueKey('page-day')));
      await tester.pumpAndSettle();
      final monday = find.byKey(const ValueKey('day-month-2025-11-17'));
      final empty = find.byKey(const ValueKey('day-month-2025-11-27'));
      expect(tester.getSemantics(monday).label, weekSays);
      expect(weekSays, endsWith('notes'));
      expect(
        tester.getSemantics(empty).label,
        'Thursday, 27 November, No notes',
      );
      Color? figure(Finder day) =>
          tester.widget<TextButton>(day).style!.foregroundColor!.resolve({});
      expect(figure(monday), isNot(figure(empty)));
      semantics.dispose();
    });

    testWidgets("More's Hide week puts the week and its tasks line away, "
        'remembered, and Show week brings them back (KAP-1049)', (
      tester,
    ) async {
      seed();
      await pump(tester);
      expect(day(19), findsOneWidget);
      expect(tasksLine, findsOneWidget);

      await openMore(tester);
      await tester.tap(find.text('Hide week'));
      await tester.pumpAndSettle();
      expect(day(19), findsNothing);
      expect(tasksLine, findsNothing);
      expect(prefs.phoneWeekShown, isFalse);
      expect(LayoutPrefs(store).phoneWeekShown, isTrue, reason: 'unloaded');
      expect((LayoutPrefs(store)..load()).phoneWeekShown, isFalse);

      await openMore(tester);
      expect(find.text('Hide week'), findsNothing);
      await tester.tap(find.text('Show week'));
      await tester.pumpAndSettle();
      expect(day(19), findsOneWidget);
      expect(tasksLine, findsOneWidget);
      expect((LayoutPrefs(store)..load()).phoneWeekShown, isTrue);
    });

    testWidgets('a week hidden before stays hidden on the next start', (
      tester,
    ) async {
      seed();
      store.data['phoneWeekShown.v1'] = false;
      await pump(tester);
      expect(day(19), findsNothing);
      expect(find.byKey(const ValueKey('page-day')), findsOneWidget);
    });

    testWidgets(
      'a screen reader hears Back and the day in plain words, and presses '
      'each as a tap does (KAP-361)',
      (tester) async {
        final semantics = tester.ensureSemantics();
        AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
        seed();
        await pump(tester);
        SemanticsNode node(String key) =>
            tester.getSemantics(find.byKey(ValueKey(key)));
        Future<void> press(String key) async {
          final id = node(key).id;
          tester.semantics.tap(find.semantics.byPredicate((n) => n.id == id));
          await tester.pumpAndSettle();
        }

        expect(
          node('page-day'),
          isSemantics(label: 'Pick a day', isButton: true, hasTapAction: true),
        );
        await press('page-day');
        expect(find.text('Go to a day'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('day-month-2025-11-18')));
        await tester.pumpAndSettle();
        expect(find.text('Go to a day'), findsNothing);
        expect(openNoteBody(tester), startsWith('Standup notes'));

        expect(
          node('note-back'),
          isSemantics(label: 'Back', isButton: true, hasTapAction: true),
        );
        await press('note-back');
        expect(header, findsNothing);
        expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
        semantics.dispose();
      },
      variant: TargetPlatformVariant(const {
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );

    testWidgets('while the keyboard is up its buttons stay at full strength, '
        'and the week, its tasks line and the path stay (M08, KAP-1049)', (
      tester,
    ) async {
      seed();
      await pump(tester);
      final row = find.byKey(const ValueKey('phone-note-header-row'));
      Finder dimmed() => find.ancestor(
        of: row,
        matching: find.byWidgetPredicate(
          (widget) => widget is Opacity || widget is AnimatedOpacity,
        ),
      );
      expect(dimmed(), findsNothing);

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      expect(dimmed(), findsNothing);
      expect(day(19), findsOneWidget);
      expect(tasksLine, findsOneWidget);
      expect(find.byKey(const ValueKey('note-path')), findsOneWidget);
    });
  });

  group('the week', () {
    testWidgets('is seven days from the first weekday, across the width, '
        'with today marked', (tester) async {
      seed();
      await pump(tester);
      // The app's weeks start on Sunday, as the Mac's calendar does.
      for (var date = 16; date <= 22; date++) {
        expect(
          find.descendant(of: header, matching: day(date)),
          findsOneWidget,
          reason: 'Nov $date',
        );
      }
      expect(day(15), findsNothing);
      expect(day(23), findsNothing);
      expect(
        tester.getSemantics(day(19)),
        isSemantics(label: 'Today, Wednesday, 19 November, 2 notes'),
      );
      final first = tester.getRect(day(16));
      final last = tester.getRect(day(22));
      expect(first.width, greaterThanOrEqualTo(44));
      expect(first.height, greaterThanOrEqualTo(44));
      expect(last.right - first.left, greaterThan(390 - 2 * 28 - 1));
    });

    testWidgets("a pinned note sits under Pinned, so the week's dots count "
        'only the notes the list shows under its day (KAP-820)', (
      tester,
    ) async {
      await pump(tester);
      Finder dots(int date) => find.descendant(
        of: day(date),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration! as BoxDecoration).shape == BoxShape.circle,
        ),
      );
      expect(dots(17), findsNWidgets(3));
      expect(dots(18), findsOneWidget);

      notes.pinAll(['mon-b', 'tue'], pinned: true);
      await tester.pumpAndSettle();
      // Gym plan and Renewal notes; Budget and Standup notes are under
      // Pinned.
      expect(dots(17), findsNWidgets(2));
      expect(dots(18), findsNothing);
    });

    testWidgets('a note given a day in another week opens on that week, '
        'with its day picked and filled', (tester) async {
      seed();
      days.setDay('arjun', DateTime(2025, 11, 14));
      await pump(tester);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      expect(find.descendant(of: header, matching: day(14)), findsOneWidget);
      expect(day(19), findsNothing);
      expect(tester.getSemantics(day(14)), isSemantics(isSelected: true));
      final shown = tester.widget(day(14)) as dynamic;
      expect(shown.filled, isTrue);
    });

    testWidgets('the keyboard sliding in rebuilds the page, not the whole '
        'app (M08)', (tester) async {
      seed();
      await pump(tester);
      var rebuilds = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is HomePage) rebuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      for (var step = 1; step <= 10; step++) {
        tester.view.viewInsets = FakeViewPadding(bottom: 30.0 * step);
        await tester.pump();
      }
      expect(rebuilds, 0);
    });

    testWidgets('a day with none opens a blank page: no title and no time, '
        'only "Start typing…", and the first words give it that day (M11)', (
      tester,
    ) async {
      seed();
      await pump(tester);
      await writeOn(tester, 20);
      expect(openNoteBody(tester), isEmpty);
      expect(
        find.descendant(
          of: find.byType(NoteEditor),
          matching: find.text('New Note'),
        ),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('note-edited')), findsNothing);
      expect(find.text('Start typing…'), findsOneWidget);

      await tester.enterNote('Lunch');
      await tester.pumpAndSettle();
      final lunch = notes
          .search('')
          .singleWhere((note) => note.body.startsWith('Lunch'));
      expect(days.dayOf(lunch.id), DateTime(2025, 11, 20));
      expect(find.text('Start typing…'), findsNothing);
    });

    testWidgets('a day with none, tapped while a New Note is still blank, '
        'writes an empty page of its own, and the New Note waits in its own '
        "day's tab (M11)", (tester) async {
      seed();
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone-new')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone-new-note')));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'New Note');
      final count = notes.notes.length;

      await writeOn(tester, 20);
      expect(notes.notes.length, count + 1);
      expect(openNoteBody(tester), isEmpty);
      expect(
        find.descendant(
          of: find.byType(NoteEditor),
          matching: find.text('New Note'),
        ),
        findsNothing,
      );
      expect(find.text('Start typing…'), findsOneWidget);

      await tester.tap(day(19));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'New Note');
    });

    testWidgets('has no ‹ or ›, which read as Back, and at 360 every day '
        'keeps 44 to tap (KAP-488)', (tester) async {
      seed();
      await pump(tester, width: 360);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('day-strip-back')), findsNothing);
      expect(find.byKey(const ValueKey('day-strip-forward')), findsNothing);
      expect(findKapyIcon(KapyIcons.chevronLeftRounded), findsNothing);
      for (var date = 16; date <= 22; date++) {
        expect(tester.getSize(day(date)).width, greaterThanOrEqualTo(44));
      }
    });

    /// The days the week shows, by their keys' dates, oldest first.
    List<String> shown() => [
      for (final element
          in find
              .byWidgetPredicate(
                (widget) => switch (widget.key) {
                  ValueKey<String>(:final value) => value.startsWith(
                    'day-strip-2',
                  ),
                  _ => false,
                },
              )
              .evaluate())
        (element.widget.key! as ValueKey<String>).value.substring(
          'day-strip-'.length,
        ),
    ];

    /// The seven days from [sunday], as [shown] gives them.
    List<String> weekFrom(DateTime sunday) => [
      for (var index = 0; index < 7; index++)
        switch (DateTime(sunday.year, sunday.month, sunday.day + index)) {
          final day => '${day.year}-${day.month}-${day.day}',
        },
    ];

    testWidgets('a swipe on the days turns them under the finger, and let go '
        'they rest on the nearest whole week (KAP-340)', (tester) async {
      seed();
      await pump(tester);
      final slot = tester.getRect(day(16));
      final gesture = await tester.startGesture(tester.getCenter(day(19)));
      await gesture.moveBy(const Offset(-30, 0));
      await gesture.moveBy(const Offset(-100, 0));
      await tester.pump();
      expect(tester.getRect(day(16)).left, moreOrLessEquals(slot.left - 100));
      expect(day(23), findsOneWidget, reason: 'the next week follows it in');

      // Let go short of half a week, it goes back.
      await gesture.up();
      await tester.pumpAndSettle();
      expect(shown(), weekFrom(DateTime(2025, 11, 16)));
      expect(tester.getRect(day(16)), slot);

      // Past half a week, it goes on to the next, and the note stays.
      await tester.drag(day(19), const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(shown(), weekFrom(DateTime(2025, 11, 23)));
      expect(tester.getRect(day(23)), slot);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));

      await tester.drag(day(26), const Offset(220, 0));
      await tester.pumpAndSettle();
      expect(shown(), weekFrom(DateTime(2025, 11, 16)));
    });

    testWidgets(
      'a fling carries the days on a week or a few, as hard as it is, to '
      'rest on a whole one (KAP-340)',
      (tester) async {
        seed();
        await pump(tester);
        final slot = tester.getRect(day(16));
        await tester.fling(day(19), const Offset(-150, 0), 3000);
        await tester.pumpAndSettle();
        expect(shown(), weekFrom(DateTime(2025, 11, 30)));
        expect(tester.getRect(day(30)), slot);

        // The hardest fling there is goes four weeks on, not months.
        await tester.fling(day(30), const Offset(-150, 0), 8000);
        await tester.pumpAndSettle();
        expect(shown(), weekFrom(DateTime(2025, 12, 28)));
        expect(
          tester.getRect(find.byKey(const ValueKey('day-strip-2025-12-28'))),
          slot,
        );
      },
      variant: TargetPlatformVariant(const {
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );

    testWidgets(
      'a short slow fling still turns one week, either way (KAP-340)',
      (tester) async {
        seed();
        await pump(tester);
        await tester.fling(day(19), const Offset(-60, 0), 400);
        await tester.pumpAndSettle();
        expect(shown(), weekFrom(DateTime(2025, 11, 23)));
        await tester.fling(day(26), const Offset(60, 0), 400);
        await tester.pumpAndSettle();
        expect(shown(), weekFrom(DateTime(2025, 11, 16)));
      },
      variant: TargetPlatformVariant(const {
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );

    testWidgets('a day on the week a swipe turned to opens its note, and the '
        "note moved to another week brings that week", (tester) async {
      seed();
      days.setDay('tue', DateTime(2025, 11, 25));
      await pump(tester);
      await tester.drag(day(19), const Offset(-220, 0));
      await tester.pumpAndSettle();
      await open(tester, 25);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expect(shown(), weekFrom(DateTime(2025, 11, 23)));
      expect(tester.getSemantics(day(25)), isSemantics(isSelected: true));

      await openMore(tester);
      await tester.tap(find.byKey(const ValueKey('page-more-day')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('day-month-2025-11-14')));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expect(shown(), weekFrom(DateTime(2025, 11, 9)));
      expect(tester.getSemantics(day(14)), isSemantics(isSelected: true));
    });

    testWidgets('a drag up or down leaves the week', (tester) async {
      seed();
      await pump(tester);
      await tester.drag(day(19), const Offset(0, 150));
      await tester.pumpAndSettle();
      expect(shown(), weekFrom(DateTime(2025, 11, 16)));
      expect(find.byKey(const ValueKey('day-list-errands')), findsNothing);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
    });

    testWidgets('on an iPhone, a swipe in from the left edge over the week '
        'goes back, and one just inside it turns the week', (tester) async {
      seed();
      await pump(tester);
      await open(tester, 18);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      final y = tester.getCenter(day(18)).dy;

      // Just inside it: the week before, on the same note.
      await tester.dragFrom(Offset(24, y), const Offset(220, 0));
      await tester.pumpAndSettle();
      expect(shown(), weekFrom(DateTime(2025, 11, 9)));
      expect(openNoteBody(tester), startsWith('Standup notes'));

      // From the edge: Home, not the note the week opened it from.
      await tester.dragFrom(Offset(4, y), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a screen reader turns the weeks with Previous week and Next '
        'week, quickly a week each, and with animations off at once '
        '(KAP-488)', (tester) async {
      final semantics = tester.ensureSemantics();
      seed();
      await pump(tester);
      final node = tester.getSemantics(
        find.byKey(const ValueKey('day-strip-weeks')),
      );
      final weeks = find.semantics.byPredicate((each) => each.id == node.id);
      const next = CustomSemanticsAction(label: 'Next week');
      const previous = CustomSemanticsAction(label: 'Previous week');
      expect(
        node.getSemanticsData().customSemanticsActionIds,
        containsAll([
          CustomSemanticsAction.getIdentifier(previous),
          CustomSemanticsAction.getIdentifier(next),
        ]),
      );
      tester.semantics.customAction(weeks, next);
      await tester.pump(const Duration(milliseconds: 40));
      tester.semantics.customAction(weeks, next);
      await tester.pump(const Duration(milliseconds: 40));
      tester.semantics.customAction(weeks, next);
      await tester.pumpAndSettle();
      expect(shown(), weekFrom(DateTime(2025, 12, 7)));
      expect(openNoteBody(tester), startsWith('Call with Arjun'));

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      tester.semantics.customAction(weeks, previous);
      await tester.pump();
      expect(shown(), weekFrom(DateTime(2025, 11, 30)));
      semantics.dispose();
    });

    testWidgets('a screen reader also turns the weeks with a scroll over the '
        'days', (tester) async {
      final semantics = tester.ensureSemantics();
      seed();
      await pump(tester);
      final weeks = find.semantics.byPredicate(
        (node) => node.getSemanticsData().hasAction(SemanticsAction.scrollLeft),
      );
      tester.semantics.scrollLeft(scrollable: weeks);
      await tester.pumpAndSettle();
      expect(shown(), weekFrom(DateTime(2025, 11, 23)));
      tester.semantics.scrollRight(scrollable: weeks);
      await tester.pumpAndSettle();
      expect(shown(), weekFrom(DateTime(2025, 11, 16)));
      semantics.dispose();
    });

    testWidgets('at large text the days stay whole, and a swipe still turns '
        'the week', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      seed();
      await pump(tester, width: 375);
      expect(tester.takeException(), isNull);
      final strip = tester.getRect(find.byType(PageView));
      expect(tester.getSize(day(19)).height, strip.height);
      expect(strip.height, greaterThan(52));
      await tester.drag(day(19), const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(shown(), weekFrom(DateTime(2025, 11, 23)));
    });
  });

  group('the open tabs under the note (KAPY-129)', () {
    Finder tab(String id) => find.byKey(ValueKey('phone-tab-$id'));
    Finder close(String id) => find.byKey(ValueKey('close-phone-tab-$id'));
    final row = find.byKey(const ValueKey('phone-tabs'));
    final count = find.byKey(const ValueKey('phone-tabs-count'));
    final sheet = find.byKey(const ValueKey('notes-sheet'));
    final closes = find.byWidgetPredicate(
      (widget) => '${widget.key}'.contains('close-phone-tab-'),
    );
    final tabs = find.byWidgetPredicate(
      (widget) => switch (widget.key) {
        ValueKey<String>(:final value) =>
          value.startsWith('phone-tab-') && !value.startsWith('phone-tabs'),
        _ => false,
      },
    );

    /// Glides the row until the tab of [id] is in view: the tabs of notes
    /// from other days name their day, so three don't all fit a phone.
    Future<void> showTab(WidgetTester tester, String id) async {
      await tester.ensureVisible(tab(id));
      await tester.pumpAndSettle();
    }

    /// [ids] as the row shows them, from the left.
    List<String> shown(WidgetTester tester, List<String> ids) => [...ids]
      ..sort(
        (a, b) =>
            tester.getRect(tab(a)).left.compareTo(tester.getRect(tab(b)).left),
      );

    testWidgets('a note on the page shows its tab even when it is the only '
        'one, lit and with its ×, and + for a new note', (tester) async {
      seed();
      await pump(tester);
      await open(tester, 18);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expect(row, findsOneWidget);
      expect(tabs, findsOneWidget);
      expect(tester.getSemantics(tab('tue')), isSemantics(isSelected: true));
      expect(close('tue'), findsOneWidget);
      expect(count, findsNothing);
      expect(find.byTooltip('New note'), findsOneWidget);
      expect(
        tester.getRect(row).top,
        greaterThanOrEqualTo(tester.getRect(find.byType(PageView)).bottom),
      );
    });

    testWidgets('the edge fades melt into the page painted behind the row, '
        'not the paper, over a hairline kept whole (KAP-813)', (tester) async {
      seed();
      store.data[EditorWorkspace.storeKey] = {
        'shown': WritingStreak.dayOf(_now),
        'tabs': [
          for (final id in ['arjun', 'tue', 'mon-a', 'mon-b', 'errands'])
            {
              'panes': [id],
            },
        ],
        'tab': 2,
      };
      await pump(tester, width: 360);

      final palette = tester.element(row).palette;
      final ground = tester
          .element(row)
          .findAncestorWidgetOfExactType<ColoredBox>();
      expect(ground?.color, palette.sidebarColor);
      final end = find.ancestor(
        of: row,
        matching: find.byType(PhoneNoteHeaderEnd),
      );
      final hairline =
          (tester
                      .widget<DecoratedBox>(
                        find
                            .descendant(
                              of: end,
                              matching: find.byType(DecoratedBox),
                            )
                            .first,
                      )
                      .decoration
                  as BoxDecoration)
              .border!
              .bottom;
      expect(hairline.color, palette.pageBorder);
      final fades = [
        for (final element
            in find
                .descendant(of: row, matching: find.byType(DecoratedBox))
                .evaluate())
          if ((element.widget as DecoratedBox).decoration
              case final BoxDecoration box when box.gradient != null)
            (box, tester.getRect(find.byElementPredicate((e) => e == element))),
      ];
      expect(fades, hasLength(2), reason: 'tabs past both ends');
      for (final (box, rect) in fades) {
        final gradient = box.gradient! as LinearGradient;
        expect(gradient.colors.last, ground!.color);
        expect(gradient.colors.first, ground.color.withValues(alpha: 0));
        // The line the header draws under the row, painted again over the
        // fade, opaque so it reads the same along the whole row.
        final line = (box.border! as Border).bottom;
        expect(line.color, Color.alphaBlend(hairline.color, ground.color));
        expect(line.width, hairline.width);
        expect(rect.bottom, tester.getRect(end).bottom);
      }
    });

    testWidgets("a past day's note, once typed in, takes the page to today: "
        "today's tabs with its own in front, the same page and editor, "
        'still typing (KAPY-220)', (tester) async {
      seed();
      await pump(tester);
      await open(tester, 18);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expect(tester.getSemantics(day(18)), isSemantics(isSelected: true));
      final field = tester.state<NoteFieldState>(noteField);

      await tester.enterNote('Standup notes\nShip it today');
      await tester.pumpAndSettle();
      expect(tester.state<NoteFieldState>(noteField), same(field));
      expect(days.dayOf('tue'), isNull);
      expect(tester.getSemantics(day(19)), isSemantics(isSelected: true));
      expect(tester.getSemantics(day(18)), isSemantics(isSelected: false));
      expect(tester.getSemantics(tab('tue')), isSemantics(isSelected: true));
      expect(find.byKey(const ValueKey('phone-day-of-tab-tue')), findsNothing);
      expect(tab('arjun'), findsOneWidget, reason: "today's own tabs are back");
      expect(header, findsOneWidget, reason: 'the page was not opened again');
      expect(notes.byId('tue')!.body, endsWith(' today'));

      final typed = tester.widget<NoteField>(noteField).controller.text;
      tester.testTextInput.enterText('$typed, 4pm');
      await tester.pumpAndSettle();
      expect(notes.byId('tue')!.body, endsWith(' today, 4pm'));
      expect(tester.state<NoteFieldState>(noteField), same(field));

      await open(tester, 18);
      expect(tab('tue'), findsNothing, reason: 'the day it left keeps no tab');
    });

    testWidgets('only the open tab has the ×, which follows the open note', (
      tester,
    ) async {
      await threeTabs(tester);
      expect(tabs, findsNWidgets(3));
      expect(closes, findsOneWidget);
      expect(close('tue'), findsOneWidget);

      await showTab(tester, 'mon-a');
      await tester.tap(tab('mon-a'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Gym plan'));
      expect(closes, findsOneWidget);
      expect(close('mon-a'), findsOneWidget);
      expect(find.byTooltip('Close tab'), findsOneWidget);
    });

    testWidgets("a drawing's page has no tabs, and the note's tabs wait for "
        'Notes as they were', (tester) async {
      (store.data['notes.v1']! as List).add({
        'id': 'sketch',
        'body': 'Floor plan',
        'createdAt': _now.millisecondsSinceEpoch,
        'updatedAt': _now.millisecondsSinceEpoch,
        'drawing': {'elements': <Object?>[]},
      });
      await threeTabs(tester);
      expect(tabs, findsNWidgets(3));
      Future<void> press(String key) async {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }

      await press('note-back');
      await press('sidebar-menu');
      await press('sidebar-place-drawings');
      await tester.tap(find.widgetWithText(NoteRow, 'Floor plan'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('drawing-sketch')), findsOneWidget);
      expect(row, findsNothing);
      expect(tabs, findsNothing);

      await press('note-back');
      await press('bar-notes');
      await press('home-title-notes');
      await tester.tap(find.widgetWithText(NoteRow, 'Call with Arjun'));
      await tester.pumpAndSettle();
      expect(tabs, findsNWidgets(3));
      expect(tab('sketch'), findsNothing);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
    });

    testWidgets('the × closes the open tab and shows the tab on its right, or '
        'on its left for the last, and closing the last tab goes back to '
        'the list', (tester) async {
      await threeTabs(tester);

      await tester.tap(close('tue'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Gym plan'));
      expect(tab('tue'), findsNothing);
      expect(shown(tester, ['mon-a', 'arjun']), ['arjun', 'mon-a']);

      await tester.tap(close('mon-a'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      expect(tabs, findsOneWidget);

      await tester.tap(close('arjun'));
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
      expect(notes.byId('arjun'), isNotNull, reason: 'a tab closes no note');
    });

    testWidgets("tapping a day in the week shows that day's tabs, its notes "
        'earliest first with the one edited last open, and each day comes '
        'back as it was left', (tester) async {
      seed();
      await pump(tester);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      expect(shown(tester, ['errands', 'arjun']), ['errands', 'arjun']);

      await tester.tap(day(17));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(openNoteBody(tester), startsWith('Budget'));
      expect(shown(tester, ['mon-a', 'mon-b']), ['mon-a', 'mon-b']);
      expect(tab('arjun'), findsNothing);
      expect(tester.getSemantics(day(17)), isSemantics(isSelected: true));
      await tester.tap(tab('mon-a'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Gym plan'));

      await tester.tap(day(19));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      expect(tabs, findsNWidgets(2));
      expect(tab('mon-a'), findsNothing);

      await tester.tap(day(17));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Gym plan'));
      expect(tabs, findsNWidgets(2));
    });

    testWidgets('the day already shown, tapped again in the week, opens '
        'Calendar at that day', (tester) async {
      seed();
      await pump(tester);
      await tester.tap(day(17));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Budget'));

      await tester.tap(day(17));
      await tester.pumpAndSettle();
      expect(find.byType(PhoneCalendar), findsOneWidget);
      expect(
        tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab,
        PhoneTab.calendar,
      );
      expect(find.text('Monday'), findsOneWidget);
      expect(find.textContaining('17 Nov'), findsOneWidget);
    });

    testWidgets('a later day tapped in the week shows its notes, which wait '
        'off Home until their day', (tester) async {
      seed();
      await pump(tester);
      await tester.tap(day(21));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Renewal'));
      expect(tabs, findsOneWidget);
    });

    testWidgets("a day with no notes shows its own page, with the day's name "
        'and New note, which writes a page on that day', (tester) async {
      seed();
      await pump(tester);
      await tester.tap(day(20));
      await tester.pumpAndSettle();
      expect(header, findsOneWidget);
      expect(find.byType(NoteEditor), findsNothing);
      expect(tabs, findsNothing);
      expect(
        find.text(SidebarTimestamp.fullDay(DateTime(2025, 11, 20))),
        findsOneWidget,
      );
      expect(find.text('No notes tomorrow'), findsNothing);
      expect(tester.getSemantics(day(20)), isSemantics(isSelected: true));

      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), isEmpty);
      expect(tabs, findsOneWidget);
      expect(tab('arjun'), findsNothing);

      await tester.tap(day(19));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
    });

    testWidgets("Back from a day's own page goes to the list", (tester) async {
      seed();
      await pump(tester);
      await tester.tap(day(20));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('empty-show-list')),
        findsNothing,
        reason: 'a phone goes back to the list by Back, never Show notes',
      );
      await tester.tap(find.byKey(const ValueKey('note-back')));
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
    });

    testWidgets("+ starts a note in a new tab right after the open one, ready "
        'to type', (tester) async {
      await threeTabs(tester);
      await tester.tap(find.byKey(const ValueKey('phone-tabs-new')));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), 'New Note');
      expect(tabs, findsNWidgets(4));
      final fresh = find.descendant(of: row, matching: find.text('New Note'));
      expect(fresh, findsOneWidget);
      expect(
        tester.getRect(fresh).left,
        greaterThan(tester.getRect(tab('tue')).left),
      );
      expect(
        tester.getRect(fresh).right,
        lessThan(tester.getRect(tab('mon-a')).right),
      );
      expect(shown(tester, ['arjun', 'tue', 'mon-a']), [
        'arjun',
        'tue',
        'mon-a',
      ]);
    });

    testWidgets('a hold, let go, offers Keep tab on every day and Close tab; '
        'Keep tab on every day moves the tab to the front with a pin, and held '
        'again offers Keep tab on this day only', (tester) async {
      await threeTabs(tester);
      await showTab(tester, 'mon-a');
      await tester.longPress(tab('mon-a'));
      await tester.pumpAndSettle();
      expect(find.text('Close tab'), findsOneWidget);
      await tester.tap(find.text('Keep tab on every day'));
      await tester.pumpAndSettle();
      expect(shown(tester, ['arjun', 'tue', 'mon-a']), [
        'mon-a',
        'arjun',
        'tue',
      ]);
      expect(
        find.descendant(
          of: tab('mon-a'),
          matching: findKapyIcon(KapyIcons.pinOutlined),
        ),
        findsOneWidget,
      );
      expect(openNoteBody(tester), startsWith('Standup notes'));

      await showTab(tester, 'mon-a');
      await tester.longPress(tab('mon-a'));
      await tester.pumpAndSettle();
      expect(find.text('Keep tab on every day'), findsNothing);
      await tester.tap(find.text('Keep tab on this day only'));
      await tester.pumpAndSettle();
      expect(findKapyIcon(KapyIcons.pinOutlined), findsNothing);
      expect(openNoteBody(tester), startsWith('Standup notes'));
    });

    testWidgets('a hold, let go, on a tab behind offers Close tab, which '
        'closes it and leaves the open note alone', (tester) async {
      await threeTabs(tester);
      await tester.longPress(tab('arjun'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close tab'));
      await tester.pumpAndSettle();
      expect(tab('arjun'), findsNothing);
      expect(tabs, findsNWidgets(2));
      expect(openNoteBody(tester), startsWith('Standup notes'));
    });

    testWidgets('a hold and a slide drags a tab along the row, and the order '
        'stays', (tester) async {
      await threeTabs(tester);
      await showTab(tester, 'mon-a');
      final gesture = await tester.startGesture(tester.getCenter(tab('mon-a')));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      for (var i = 0; i < 20; i++) {
        await gesture.moveBy(const Offset(-20, 0));
        await tester.pump();
      }
      expect(find.byKey(const ValueKey('phone-tab-dragged')), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        find.text('Keep tab on every day'),
        findsNothing,
        reason: 'a drag has no menu',
      );
      expect(shown(tester, ['arjun', 'tue', 'mon-a']), [
        'mon-a',
        'arjun',
        'tue',
      ]);
      expect(openNoteBody(tester), startsWith('Standup notes'));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NoteRow, 'Gym plan'));
      await tester.pumpAndSettle();
      expect(shown(tester, ['arjun', 'tue', 'mon-a']), [
        'mon-a',
        'arjun',
        'tue',
      ]);
    });

    testWidgets("a crowded row glides to keep the open tab in view, and its "
        'count lists every tab, the open one ticked, and a tab picked there '
        'opens', (tester) async {
      seed();
      await pump(tester);
      for (var i = 0; i < 12; i++) {
        await tester.tap(find.byKey(const ValueKey('phone-tabs-new')));
        await tester.pumpAndSettle();
      }
      expect(find.descendant(of: count, matching: find.text('14')), findsOne);
      final rowRect = tester.getRect(row);
      expect(tester.getRect(tab('arjun')).right, lessThan(rowRect.left));
      final fresh = tabs.last;
      expect(
        tester.getRect(fresh).right,
        lessThanOrEqualTo(tester.getRect(count).left),
      );

      await tester.tap(count);
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('Open tabs')),
        findsOneWidget,
      );
      final first = find.byKey(const ValueKey('notes-sheet-arjun'));
      await tester.scrollUntilVisible(
        first,
        -100,
        scrollable: find.descendant(
          of: sheet,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      expect(tester.getRect(tab('arjun')).left, greaterThan(rowRect.left));
    });

    testWidgets("a pinned note's tab on its own day says it is pinned, and "
        'one from another day names its day (KAP-820)', (tester) async {
      await threeTabs(tester);
      Finder why(String id) => find.byKey(ValueKey('phone-day-of-tab-$id'));
      expect(why('arjun'), findsNothing);
      expect(tester.widget<Text>(why('tue')).data, ' · Yesterday');

      notes.pinAll(['arjun', 'tue'], pinned: true);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(why('arjun')).data, ' · Pinned');
      expect(tester.widget<Text>(why('tue')).data, ' · Pinned');
    });

    testWidgets("a tab tells a screen reader it's open, and offers Keep tab "
        'on every day, Close tab and a move', (tester) async {
      final semantics = tester.ensureSemantics();
      await threeTabs(tester);
      expect(
        tester.getSemantics(tab('tue')),
        isSemantics(
          label: 'Standup notes, Yesterday',
          isButton: true,
          isSelected: true,
          hasTapAction: true,
          customActions: const [
            CustomSemanticsAction(label: 'Keep tab on every day'),
            CustomSemanticsAction(label: 'Close tab'),
            CustomSemanticsAction(label: 'Move left'),
            CustomSemanticsAction(label: 'Move right'),
          ],
        ),
      );
      semantics.dispose();
    });
  });

  group('the tasks line', () {
    testWidgets("counts today's tasks and opens the tasks sheet", (
      tester,
    ) async {
      seed();
      await pump(tester);
      // Send the deck and Buy milk; Renewal notes' two wait for Fri 21.
      expect(
        find.descendant(of: tasksLine, matching: find.text('2 tasks today')),
        findsOneWidget,
      );
      expect(tester.getSize(tasksLine).height, greaterThanOrEqualTo(44));

      await tester.tap(tasksLine);
      await tester.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('phone-tasks-sheet'));
      expect(sheet, findsOneWidget);
      expect(
        tester.widget<TasksScreen>(
          find.descendant(of: sheet, matching: find.byType(TasksScreen)),
        ),
        isA<TasksScreen>().having((screen) => screen.sheet, 'sheet', isTrue),
      );
      // Choosing in the sheet reaches Do now over Up next, as M15 shows it.
      await tester.tap(find.byKey(const ValueKey('tasks-pair-right')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tasks-do-now')), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('phone-tasks-sheet-close')));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    });

    testWidgets('on a note given Fri 21 it counts that day\'s tasks', (
      tester,
    ) async {
      seed();
      await pump(tester);
      await open(tester, 21);
      expect(openNoteBody(tester), startsWith('Renewal notes'));
      expect(
        find.descendant(
          of: tasksLine,
          matching: find.text('2 tasks on Fri 21'),
        ),
        findsOneWidget,
      );
    });

    testWidgets("is left out on an earlier day's note, where today would be "
        'the wrong word (KAP-1049)', (tester) async {
      seed();
      await pump(tester);
      await open(tester, 18);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expect(tasksLine, findsNothing);
      expect(day(18), findsOneWidget);
    });

    testWidgets('counts as Tasks does: a task given a later day of its own '
        'waits for that day (KAP-1049)', (tester) async {
      seed();
      final controller = TasksController(
        notes: notes,
        library: tasks,
        canEdit: (_) => true,
        now: () => _now,
      );
      addTearDown(controller.dispose);
      await notes.load();
      await tester.runAsync(controller.reconcileNow);
      final milk = controller.read().open.singleWhere(
        (item) => item.words == 'Buy milk',
      );
      controller.setDay(milk, DateTime(2025, 11, 21));

      await pump(tester);
      expect(
        find.descendant(of: tasksLine, matching: find.text('1 task today')),
        findsOneWidget,
      );
      await open(tester, 21);
      expect(
        find.descendant(
          of: tasksLine,
          matching: find.text('3 tasks on Fri 21'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('is left out on a day with no tasks', (tester) async {
      seed();
      days.setDay('tue', DateTime(2025, 11, 22));
      await pump(tester);
      await open(tester, 22);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expect(tasksLine, findsNothing);
      expect(day(22), findsOneWidget);
    });

    testWidgets('is left out where the app has no Tasks', (tester) async {
      seed();
      await pump(tester, withTasks: false);
      expect(tasksLine, findsNothing);
      expect(day(19), findsOneWidget);
    });
  });

  group('under the title', () {
    testWidgets('the folder path, then the time and the tags, with no + Tag', (
      tester,
    ) async {
      seed();
      await pump(tester);
      final path = find.byKey(const ValueKey('note-path'));
      for (final name in ['Work', 'Clients', 'Acme']) {
        expect(
          find.descendant(of: path, matching: find.text(name)),
          findsOneWidget,
        );
      }
      final edited = find.byKey(const ValueKey('note-edited'));
      expect(tester.widget<Text>(edited).data, '8:55');
      expect(find.byKey(const ValueKey('note-day-pill')), findsNothing);
      expect(find.byKey(const ValueKey('note-add-tag')), findsNothing);
      expect(find.text('Acme'), findsNWidgets(2));
      expect(tester.getRect(path).bottom, lessThan(tester.getRect(edited).top));
    });

    testWidgets("an earlier day's note says its day and time, and a note "
        'given another day says the day alone', (tester) async {
      seed();
      await pump(tester);
      String edited() =>
          tester.widget<Text>(find.byKey(const ValueKey('note-edited'))).data!;

      await open(tester, 18);
      expect(edited(), 'Tue 18 · 10:05');

      // Written Mon 17 at 21:00 and given Fri 21: that time is not Friday's.
      await open(tester, 21);
      expect(edited(), 'Fri 21');
      expect(find.byKey(const ValueKey('note-path')), findsNothing);
    });

    testWidgets('a note comes back from another day at the place it was '
        'scrolled to, with the caret where it was (KAP-699)', (tester) async {
      (store.data['notes.v1']! as List)[2] = _note(
        'tue',
        'Standup notes\n${[for (var i = 1; i <= 200; i++) 'Line $i'].join('\n')}',
        DateTime(2025, 11, 18, 10, 5),
      );
      await pump(tester);
      await open(tester, 18);
      NoteFieldState field() =>
          tester.state<NoteFieldState>(find.byType(NoteField));
      ScrollPosition position() => field().widget.scrollController.position;
      position().jumpTo(1200);
      await tester.pumpAndSettle();
      final left = field().layout.heights!.lineAt(position().pixels);
      double into() => position().pixels - field().layout.heights!.topOf(left);
      final seen = into();
      final caret = openNoteField(tester).controller.selection;

      await open(tester, 17);
      expect(openNoteBody(tester), isNot(startsWith('Standup')));
      await open(tester, 18);

      expect(openNoteBody(tester), startsWith('Standup'));
      expect(field().layout.heights!.lineAt(position().pixels), left);
      expect(into(), moreOrLessEquals(seen, epsilon: 2));
      expect(openNoteField(tester).controller.selection, caret);
    });

    testWidgets("the line under the title gives the note's last edit, the "
        'day and time the list and its tab give it, and an edit moves it '
        '(KAP-820)', (tester) async {
      final arjun = (store.data['notes.v1']! as List).last as Map;
      arjun['updatedAt'] = DateTime(2025, 11, 19, 9, 30).millisecondsSinceEpoch;
      seed();
      await pump(tester);
      String edited() =>
          tester.widget<Text>(find.byKey(const ValueKey('note-edited'))).data!;
      expect(edited(), contains('9:30'));
      expect(edited(), isNot(contains('8:55')));

      await tester.enterNote(
        openNoteField(
          tester,
        ).controller.text.replaceFirst('Friday.', 'Friday. Then Finance.'),
      );
      await tester.pumpAndSettle();
      expect(notes.byId('arjun')!.updatedAt, _now);
      expect(edited(), contains('9:41'));
    });

    testWidgets("a Mac's line keeps the note's last edit (D01)", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final arjun = (store.data['notes.v1']! as List).last as Map;
      arjun['updatedAt'] = DateTime(2025, 11, 19, 9, 30).millisecondsSinceEpoch;
      seed();
      await pump(tester, width: 1400);
      await tester.tap(find.widgetWithText(NoteRow, 'Call with Arjun'));
      await tester.pumpAndSettle();
      final line = tester
          .widget<Text>(find.byKey(const ValueKey('note-edited')))
          .data!;
      expect(line, contains('9:30'));
      expect(line, isNot(contains('8:55')));
    });

    for (final (width, count) in [(360.0, 5), (390.0, 6)]) {
      testWidgets('$count tags at $width wrap onto a line of their own, and '
          'the writing starts under them', (tester) async {
        seed();
        for (final name in ['Travel', 'Money', 'Home', 'Errands']) {
          if (tags.tagsOf('arjun').length >= count) break;
          tags.addTag('arjun', tags.create(name)!.id);
        }
        await pump(tester, width: width);
        expect(tester.takeException(), isNull);
        final facts = tester.getRect(find.byKey(const ValueKey('note-facts')));
        final meta = tester.getRect(find.byType(NoteMetaRow));
        expect(meta.bottom, greaterThan(facts.bottom + 10), reason: 'wrapped');
        expect(meta.right, lessThanOrEqualTo(width));
        final body = openNoteBody(tester);
        final driver = NoteDriver(tester);
        final at = body.indexOf('Pricing');
        final first = driver
            .boxesFor(TextSelection(baseOffset: at, extentOffset: at + 1))
            .first;
        // The gap under the row stays, rather than the second line eating
        // into it.
        expect(
          driver.state.box!.localToGlobal(Offset(0, first.top)).dy -
              meta.bottom,
          greaterThanOrEqualTo(EditorMetrics.metaBottom - 4),
        );
      });
    }

    testWidgets('a long path folds its middle at 375 and nothing overflows', (
      tester,
    ) async {
      seed(
        path: const [
          'Work and everything around it',
          'Clients we look after',
          'Acme Corporation',
          'Renewals for next year',
        ],
      );
      await pump(tester, width: 375);
      expect(find.byKey(const ValueKey('note-path-fold')), findsOneWidget);
      final path = tester.getRect(find.byKey(const ValueKey('note-path')));
      expect(path.right, lessThanOrEqualTo(375));
      expect(tester.takeException(), isNull);
      for (var date = 16; date <= 22; date++) {
        expect(day(date), findsOneWidget);
      }
    });
  });

  group('More', () {
    Future<Account> signedOut(WidgetTester tester) async {
      final syncState = SyncState(store);
      final account = Account(
        auth: FakeAuth(),
        syncApi: (_) =>
            FakeApi(FakeServer(), device: 'device-1', userId: 'user-1'),
        keys: KeyStore(InMemorySecureStore()),
        notes: notes,
        state: syncState,
        store: store,
        tags: tags,
        tasks: tasks,
      );
      addTearDown(account.dispose);
      await tester.runAsync(account.restore);
      expect(account.state, AccountState.signedOut);
      return account;
    }

    const order = [
      'day',
      'undate',
      'pin',
      'share',
      'print',
      'folder',
      'tags',
      'hide',
      'archive',
      'delete',
    ];
    Finder item(String value) => find.byKey(ValueKey('page-more-$value'));

    testWidgets("lists M09's nine and Print in their four groups, Move to "
        'another day first and one Share, with Print, among them', (
      tester,
    ) async {
      seed();
      await pump(tester, account: await signedOut(tester));
      await open(tester, 21);
      await openMore(tester);

      final tops = [for (final value in order) tester.getRect(item(value)).top];
      expect(tops, orderedEquals([...tops]..sort()));
      expect(find.byType(PopupMenuDivider), findsNWidgets(3));
      double divider(int index) =>
          tester.getRect(find.byType(PopupMenuDivider).at(index)).center.dy;
      expect(divider(0), inExclusiveRange(tops[1], tops[2]));
      expect(divider(1), inExclusiveRange(tops[6], tops[7]));
      expect(divider(2), inExclusiveRange(tops[7], tops[8]));
      for (final (value, label) in [
        ('day', 'Move to another day'),
        ('undate', 'Remove day'),
        ('pin', 'Pin note'),
        ('share', 'Share'),
        ('print', 'Print'),
        ('folder', 'Move to notebook…'),
        ('tags', 'Tags…'),
        ('hide', 'Move to Hidden Notes'),
        ('archive', 'Archive note'),
        ('delete', 'Delete note'),
      ]) {
        expect(
          find.descendant(of: item(value), matching: find.text(label)),
          findsOneWidget,
        );
        expect(tester.getSize(item(value)).height, greaterThanOrEqualTo(44));
      }
    });

    testWidgets('each item does what it says', (tester) async {
      seed();
      await pump(tester, account: await signedOut(tester));
      await open(tester, 21);
      Future<void> pick(String value) async {
        await openMore(tester);
        await tester.tap(item(value));
        await tester.pumpAndSettle();
      }

      await pick('day');
      expect(find.byType(DayPicker), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('day-month-2025-11-25')));
      await tester.pumpAndSettle();
      expect(days.dayOf('renewal'), DateTime(2025, 11, 25));

      await pick('undate');
      expect(days.dayOf('renewal'), isNull);

      await pick('pin');
      expect(notes.isPinned('renewal'), isTrue);

      await pick('tags');
      expect(find.byType(TagPicker), findsOneWidget);
      await tester.tapAt(const Offset(10, 800));
      await tester.pumpAndSettle();

      await pick('folder');
      expect(find.text('Work'), findsWidgets);
      await tester.tapAt(const Offset(10, 800));
      await tester.pumpAndSettle();

      // Signed out, Share still copies and saves, and its Sign in opens
      // Account & sync, saying why.
      await pick('share');
      expect(find.byKey(const ValueKey('share-copy-text')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('share-sign-in-button')));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsDialog), findsOneWidget);
      expect(find.text('Sign in first to share this note'), findsOneWidget);
    });

    testWidgets('Print hands the note to the print window', (tester) async {
      const printing = MethodChannel('net.nfet.printing');
      final messenger = tester.binding.defaultBinaryMessenger;
      final names = <Object?>[];
      messenger.setMockMethodCallHandler(printing, (call) async {
        switch (call.method) {
          case 'printingInfo':
            return {'canPrint': true};
          case 'printPdf':
            final args = call.arguments as Map;
            names.add(args['name']);
            scheduleMicrotask(
              () => messenger.handlePlatformMessage(
                printing.name,
                printing.codec.encodeMethodCall(
                  MethodCall('onCompleted', {
                    'job': args['job'],
                    'completed': false,
                  }),
                ),
                (_) {},
              ),
            );
            return 1;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(
        SystemRegion.channel,
        (_) async => null,
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(printing, null);
        messenger.setMockMethodCallHandler(SystemRegion.channel, null);
      });
      await tester.runAsync(PrintFonts.load);
      seed();
      await pump(tester);
      await open(tester, 21);
      await openMore(tester);
      await tester.tap(item('print'));
      await tester.runAsync(() async {
        for (var wait = 0; wait < 500 && names.isEmpty; wait++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(names, [notes.notes.firstWhere((n) => n.id == 'renewal').title]);
    });

    testWidgets('Share’s Save as a file opens the four formats, to save or '
        'to share', (tester) async {
      seed();
      await pump(tester);
      await open(tester, 21);
      await openMore(tester);
      await tester.tap(item('share'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('share-save-file')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('note-export-chooser')), findsOneWidget);
      for (final label in ['PDF', 'Word document', 'Markdown', 'Plain text']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('note-export-save')), findsOneWidget);
      expect(find.byKey(const ValueKey('note-export-share')), findsOneWidget);
    });

    testWidgets('Move to another day is a sheet under its name, with the '
        "month, Today, and the note's day filled (M12)", (tester) async {
      seed();
      await pump(tester);
      await open(tester, 21);
      await openMore(tester);
      await tester.tap(item('day'));
      await tester.pumpAndSettle();

      final sheet = find.byKey(const ValueKey('day-sheet'));
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('Move to another day')),
        findsOneWidget,
      );
      final month = find.byKey(const ValueKey('day-month-name'));
      expect(tester.widget<Text>(month).data, 'November');
      expect(find.byKey(const ValueKey('day-month-back')), findsNothing);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('day-month-2025-11-21'))),
        isSemantics(isSelected: true),
      );

      for (var date = 16; date <= 22; date++) {
        expect(
          tester
              .getSize(find.byKey(ValueKey('day-month-2025-11-$date')))
              .height,
          greaterThanOrEqualTo(44),
        );
      }

      await tester.fling(
        find.byKey(const ValueKey('day-month-2025-11-12')),
        const Offset(-300, 0),
        1000,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(month).data, 'December');

      await tester.tap(find.byKey(const ValueKey('day-month-today')));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(days.dayOf('renewal'), DateTime(2025, 11, 19));
    });

    for (final use24Hour in [true, false]) {
      final clock = use24Hour ? '24-hour' : '12-hour';
      testWidgets('Remind me… opens When as a sheet; Save sets a reminder on '
          "the note's day, with a toast and a bell in the info line ($clock)", (
        tester,
      ) async {
        RegionTime.current.value = RegionTime(use24Hour: use24Hour);
        addTearDown(() => RegionTime.current.value = const RegionTime());
        seed();
        await pump(tester);
        await open(tester, 21);
        expect(find.byKey(const ValueKey('note-time')), findsNothing);
        await openMore(tester);
        expect(
          find.descendant(of: item('when'), matching: find.text('Remind me…')),
          findsOneWidget,
        );
        await tester.tap(item('when'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('when-sheet')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('when-time-540')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('when-save')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('when-sheet')), findsNothing);
        expect(days.dayOf('renewal'), DateTime(2025, 11, 21));
        final time = days.timeOf('renewal')!;
        expect((time.minute, time.alert), (540, true));
        final nine = use24Hour ? '9:00' : '9:00 AM';
        expect(find.text('Reminder set for Fri 21 at $nine'), findsOneWidget);
        final mark = find.byKey(const ValueKey('note-time'));
        expect(
          find.descendant(of: mark, matching: find.text(nine)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: mark, matching: findKapyIcon(ReminderIcons.bell)),
          findsOneWidget,
        );

        await openMore(tester);
        expect(
          find.descendant(
            of: item('when'),
            matching: find.text('Change reminder…'),
          ),
          findsOneWidget,
        );
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 6));
      });
    }

    testWidgets('with Remind me off the note keeps a time with no bell and no '
        'toast, and Remove from its info line says "Time removed"', (
      tester,
    ) async {
      seed();
      await pump(tester);
      await open(tester, 21);
      await openMore(tester);
      await tester.tap(item('when'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('when-time-720')));
      await tester.tap(find.byKey(const ValueKey('when-remind')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('when-save')));
      await tester.pumpAndSettle();

      final time = days.timeOf('renewal')!;
      expect((time.minute, time.alert), (720, false));
      expect(find.textContaining('Reminder set'), findsNothing);
      await openMore(tester);
      expect(
        find.descendant(of: item('when'), matching: find.text('Change time…')),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      final mark = find.byKey(const ValueKey('note-time'));
      expect(
        find.descendant(of: mark, matching: find.text('12:00')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: mark, matching: findKapyIcon(ReminderIcons.bell)),
        findsNothing,
      );

      await tester.tap(mark);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('when-remove')));
      await tester.pumpAndSettle();
      expect(days.timeOf('renewal'), isNull);
      expect(days.dayOf('renewal'), DateTime(2025, 11, 21));
      expect(find.text('Time removed'), findsOneWidget);
      expect(find.byKey(const ValueKey('note-time')), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(days.timeOf('renewal')?.minute, 720);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets("the info line's When reads the app's clock, not the "
        "device's: Today, Tomorrow and the note's Fri 21, with Fri 21 lit "
        'and no past-time line', (tester) async {
      seed();
      days.setTime('renewal', DateTime(2025, 11, 21), 600, alert: true);
      await pump(tester);
      await open(tester, 21);
      await tester.tap(find.byKey(const ValueKey('note-time')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('when-sheet')), findsOneWidget);
      for (final (date, label) in [
        (19, 'Today'),
        (20, 'Tomorrow'),
        (21, 'Fri 21'),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('when-day-11-$date')),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }
      expect(
        tester.getSemantics(find.byKey(const ValueKey('when-day-11-21'))),
        isSemantics(isSelected: true),
      );
      expect(find.text('That time has passed.'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('when-save')))
            .onPressed,
        isNotNull,
      );
    });

    testWidgets('a narrow Mac window gives Move to another day the popover, '
        'not the sheet', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      seed();
      await pump(tester, width: 600);
      await tester.tap(find.byKey(const ValueKey('page-more')).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('page-more-day')));
      await tester.pumpAndSettle();
      expect(find.byType(DayPicker), findsOneWidget);
      expect(find.byKey(const ValueKey('day-sheet')), findsNothing);
    });

    testWidgets('Archive and Delete note take the note away, the delete at '
        'once with Undo (KAP-1049)', (tester) async {
      seed();
      await pump(tester);
      await openMore(tester);
      await tester.tap(item('archive'));
      await tester.pumpAndSettle();
      expect(notes.byId('arjun')!.isArchived, isTrue);

      await tester.tap(find.text('Errands').first);
      await tester.pumpAndSettle();
      await openMore(tester);
      await tester.tap(item('delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete note?'), findsNothing);
      expect(find.text('Moved to Recently deleted'), findsOneWidget);
      expect(notes.byId('errands')!.isTrashed, isTrue);
    });

    testWidgets('Move to Hidden Notes hides the note', (tester) async {
      seed();
      await pump(tester);
      await openMore(tester);
      await tester.tap(item('hide'));
      await tester.pumpAndSettle();
      expect(notes.byId('arjun')!.isHidden, isTrue);
    });

    testWidgets('with no account at all, Share still offers what needs none, '
        'and no Sign in', (tester) async {
      seed();
      await pump(tester);
      await openMore(tester);
      expect(item('share'), findsOneWidget);
      expect(item('day'), findsOneWidget);
      expect(item('undate'), findsNothing);
      await tester.tap(item('share'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('share-copy-text')), findsOneWidget);
      expect(find.byKey(const ValueKey('share-sign-in')), findsNothing);
    });
  });

  group('Back to the list (KAP-488)', () {
    Future<void> tap(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    /// Opens [title] from the list on screen and comes Back, to that list.
    Future<void> backFrom(WidgetTester tester, String title) async {
      final row = find.widgetWithText(NoteRow, title);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(header, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('note-back')),
          matching: find.text('Back'),
        ),
        findsOneWidget,
      );
      await tap(tester, 'note-back');
      expect(header, findsNothing);
      expect(row, findsOneWidget);
    }

    for (final filter in ['archive', 'hidden', 'trash']) {
      testWidgets('from a note in the $filter list, Back says Back and goes '
          'back to that list (KAP-442)', (tester) async {
        seed();
        await pump(tester);
        switch (filter) {
          case 'archive':
            notes.archive('mon-a');
          case 'hidden':
            notes.hide('mon-a');
          default:
            notes.trashAll(['mon-a']);
        }
        await tap(tester, 'note-back');
        await openPageFilters(tester);
        await tap(tester, 'sidebar-notes-filter');
        await tap(tester, 'notes-filter-$filter');
        await backFrom(tester, 'Gym plan');
        expect(find.byKey(const ValueKey('home-title-notes')), findsNothing);
      });
    }

    for (final filter in ['archive', 'hidden']) {
      testWidgets('a note in the $filter list has no Share, and still saves '
          'as a file in the four formats', (tester) async {
        seed();
        await pump(tester);
        if (filter == 'archive') {
          notes.archive('mon-a');
        } else {
          notes.hide('mon-a');
        }
        await tap(tester, 'note-back');
        await openPageFilters(tester);
        await tap(tester, 'sidebar-notes-filter');
        await tap(tester, 'notes-filter-$filter');
        await tester.tap(find.widgetWithText(NoteRow, 'Gym plan'));
        await tester.pumpAndSettle();
        await openMore(tester);
        Finder item(String value) => find.byKey(ValueKey('page-more-$value'));
        expect(item('share'), findsNothing);
        expect(
          find.descendant(
            of: item('export'),
            matching: find.text('Save as a file'),
          ),
          findsOneWidget,
        );
        await tester.tap(item('export'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('note-export-chooser')),
          findsOneWidget,
        );
        for (final label in [
          'PDF',
          'Word document',
          'Markdown',
          'Plain text',
        ]) {
          expect(find.text(label), findsOneWidget);
        }
      });
    }

    testWidgets("from a notebook's note goes back to the notebook", (
      tester,
    ) async {
      seed(path: const ['Work']);
      await pump(tester);
      final work = folders.tree.top.single;
      await tap(tester, 'note-back');
      await tap(tester, 'sidebar-menu');
      await tap(tester, 'sidebar-notebook-${work.id}');
      await backFrom(tester, 'Call with Arjun');
      expect(find.byKey(ValueKey('phone-folder-${work.id}')), findsOneWidget);
      expect(
        tester.widget<PhoneSpaces>(find.byType(PhoneSpaces)).tab,
        PhoneTab.notes,
      );
    });

    testWidgets("a note moved to a later day leaves Home's list, and its "
        "day in the week opens it", (tester) async {
      seed();
      await pump(tester);
      final arjun = find.widgetWithText(NoteRow, 'Call with Arjun');
      await tap(tester, 'note-back');
      expect(arjun, findsOneWidget);
      await tester.tap(arjun);
      await tester.pumpAndSettle();

      await openMore(tester);
      await tap(tester, 'page-more-day');
      await tap(tester, 'day-month-2025-11-25');
      expect(days.dayOf('arjun'), DateTime(2025, 11, 25));

      await tap(tester, 'note-back');
      expect(arjun, findsNothing);
      await tester.tap(find.byType(NoteRow).first);
      await tester.pumpAndSettle();
      if (day(25).evaluate().isEmpty) {
        await tester.drag(
          find.byKey(const ValueKey('day-strip-weeks')),
          const Offset(-220, 0),
        );
        await tester.pumpAndSettle();
      }
      await open(tester, 25);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
    });

    testWidgets('from a drawing goes back to Drawings', (tester) async {
      (store.data['notes.v1']! as List).add({
        'id': 'sketch',
        'body': 'Floor plan',
        'createdAt': DateTime(2025, 11, 18, 9).millisecondsSinceEpoch,
        'updatedAt': DateTime(2025, 11, 18, 9).millisecondsSinceEpoch,
        'drawing': {'elements': <Object?>[]},
      });
      seed();
      await pump(tester);
      await tap(tester, 'note-back');
      await tap(tester, 'sidebar-menu');
      await tap(tester, 'sidebar-place-drawings');
      await backFrom(tester, 'Floor plan');
      expect(find.byKey(const ValueKey('home-title-notes')), findsNothing);
    });
  });

  group('large text', () {
    for (final scale in [2.0, 3.1]) {
      testWidgets('at $scale× nothing overflows and the title keeps its '
          'words whole', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        seed();
        await pump(tester, width: 375);
        expect(tester.takeException(), isNull);
        final back = tester.getRect(find.text('Back'));
        expect(back.height, lessThan(2 * 20 * 1.3));
        for (var date = 16; date <= 22; date++) {
          expect(day(date), findsOneWidget);
        }
        final boxes = NoteDriver(
          tester,
        ).boxesFor(const TextSelection(baseOffset: 0, extentOffset: 4));
        expect(
          boxes.map((box) => box.top).toSet(),
          hasLength(1),
          reason: '"Call" sits on one line',
        );

        await openMore(tester);
        expect(tester.takeException(), isNull);
      });
    }
  });

  test('the tasks line says one task, several, and another day', () {
    final wed = DateTime(2025, 11, 19);
    final fri = DateTime(2025, 11, 21);
    expect(PhoneNoteHeader.tasksLine(1, wed, wed), '1 task today');
    expect(PhoneNoteHeader.tasksLine(6, wed, wed), '6 tasks today');
    expect(PhoneNoteHeader.tasksLine(2, fri, wed), '2 tasks on Fri 21');
  });
  group('Back (KAP-305, KAP-488)', () {
    Future<void> tap(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    Future<void> back(WidgetTester tester, {required bool swipe}) async {
      if (swipe) {
        await tester.dragFrom(const Offset(5, 400), const Offset(300, 0));
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
    }

    for (final how in [
      "the page's Back",
      "Android's Back",
      "an iPhone's edge "
          'swipe',
    ]) {
      final swipe = how.contains('swipe');
      final TestVariant<Object?> variant = swipe
          ? TargetPlatformVariant.only(TargetPlatform.iOS)
          : const DefaultTestVariant();

      testWidgets('$how from notes the week opened, one in place of the '
          'other, goes straight to Home', (tester) async {
        if (how.startsWith('Android')) {
          AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
        }
        seed();
        await pump(tester);
        expect(openNoteBody(tester), startsWith('Call with Arjun'));
        await open(tester, 18);
        await open(tester, 21);
        expect(openNoteBody(tester), startsWith('Renewal notes'));
        expect(header, findsOneWidget, reason: 'no note stacked under it');

        if (how.startsWith('the page')) {
          await tap(tester, 'note-back');
        } else {
          await back(tester, swipe: swipe);
        }
        expect(header, findsNothing);
        expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
      }, variant: variant);
    }

    group('Back while a recording into the note finishes (KAP-306)', () {
      late _LateRecording recording;

      // The recording's bar keeps a frame waiting, so time goes on by hand.
      Future<void> settle(WidgetTester tester) async {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      testWidgets('Back from Standup notes, opened from its week and '
          'recording, goes Home, and stays there once the recording lands', (
        tester,
      ) async {
        seed();
        recording = _LateRecording('tue');
        addTearDown(recording.dispose);
        await pump(tester, recording: recording);
        await open(tester, 18);
        expect(openNoteBody(tester), startsWith('Standup notes'));
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(header, findsNothing);

        recording.finish.complete();
        await tester.pumpAndSettle();
        expect(header, findsNothing);
        expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
      });
    });

    testWidgets('on an iPhone, a part swipe from the left edge of a note the '
        'week opened follows the finger over the list, and let go early it '
        'stays (KAP-306)', (tester) async {
      seed();
      await pump(tester);
      await open(tester, 18);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      final left = tester.getTopLeft(header).dx;

      final gesture = await tester.startGesture(const Offset(5, 400));
      await gesture.moveBy(
        const Offset(20, 0),
        timeStamp: const Duration(milliseconds: 100),
      );
      await gesture.moveBy(
        const Offset(100, 0),
        timeStamp: const Duration(milliseconds: 900),
      );
      await tester.pump();
      expect(header, findsOneWidget, reason: 'the list is under it');
      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
      expect(tester.getTopLeft(header).dx, greaterThan(left + 80));
      expect(tester.getTopLeft(header).dx, lessThan(left + 125));

      await gesture.up(timeStamp: const Duration(milliseconds: 1700));
      await tester.pumpAndSettle();
      expect(header, findsOneWidget);
      expect(tester.getTopLeft(header).dx, left);
      expect(openNoteBody(tester), startsWith('Standup notes'));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('on an iPhone, a stroke in from the left edge of a drawing '
        "draws rather than leaving, and Back and the page's Back still "
        'leave', (tester) async {
      (store.data['notes.v1']! as List).add({
        'id': 'sketch',
        'body': 'Floor plan',
        'createdAt': DateTime(2025, 11, 19, 9, 30).millisecondsSinceEpoch,
        'updatedAt': DateTime(2025, 11, 19, 9, 30).millisecondsSinceEpoch,
        'drawing': {'elements': <Object?>[]},
      });
      seed();
      await pump(tester);
      await tap(tester, 'note-back');
      await tap(tester, 'sidebar-menu');
      await tap(tester, 'sidebar-place-drawings');
      await tester.tap(find.widgetWithText(NoteRow, 'Floor plan'));
      await tester.pumpAndSettle();
      expect(header, findsOneWidget);

      await back(tester, swipe: true);
      expect(header, findsOneWidget);

      await back(tester, swipe: false);
      expect(header, findsNothing);

      await tester.tap(find.widgetWithText(NoteRow, 'Floor plan'));
      await tester.pumpAndSettle();
      await tap(tester, 'note-back');
      expect(header, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    testWidgets('after Back, a note opened from the list has nothing behind '
        'it', (tester) async {
      seed();
      await pump(tester);
      await open(tester, 18);
      await tap(tester, 'note-back');
      await tester.tap(find.widgetWithText(NoteRow, 'Errands'));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Errands'));

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
    });

    testWidgets("Back closes the slash menu on a note the week opened, and "
        'keeps that note', (tester) async {
      seed();
      await pump(tester);
      await open(tester, 18);
      final field = openNoteField(tester);
      field.focusNode.requestFocus();
      await tester.pump();
      const text = 'Standup notes\nShip it\n/';
      field.controller.selection = const TextSelection.collapsed(
        offset: text.length - 2,
      );
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        ),
      );
      await tester.pump();
      await tester.pump();
      final menu = find.byKey(const ValueKey('slash-command-menu'));
      expect(menu, findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
      expect(openNoteBody(tester), startsWith('Standup notes'));
    });

    testWidgets('after a shared note goes from under its page, the next note '
        'from the list has nothing behind it', (tester) async {
      final data = store.data['notes.v1']! as List;
      final tue = data.indexWhere((note) => (note as Map)['id'] == 'tue');
      final synced = data[tue] as Map<String, Object?>;
      data[tue] = {
        ...synced,
        'spaceId': 'space-1',
        'syncedAt': synced['updatedAt'],
      };
      seed();
      await pump(tester);
      await open(tester, 18);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      notes.forgetSpace('space-1');
      await tester.pumpAndSettle();
      expect(header, findsNothing);

      await tester.tap(find.widgetWithText(NoteRow, 'Errands'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(find.byKey(const ValueKey('home-title-notes')), findsOneWidget);
    });

    testWidgets('on an iPhone, a drawing with words opened from Home opens '
        'as its words and keeps the back swipe', (tester) async {
      (store.data['notes.v1']! as List).add({
        'id': 'sketch',
        'body': 'Floor plan\nMeasure the hall',
        'createdAt': DateTime(2025, 11, 19, 9, 30).millisecondsSinceEpoch,
        'updatedAt': DateTime(2025, 11, 19, 9, 30).millisecondsSinceEpoch,
        'drawing': {'elements': <Object?>[]},
      });
      seed();
      await pump(tester);
      await tap(tester, 'note-back');
      await tester.tap(find.widgetWithText(NoteRow, 'Floor plan'));
      await tester.pumpAndSettle();
      expect(header, findsOneWidget);

      await back(tester, swipe: true);
      expect(header, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('a tab turn (KAPY-129)', () {
    Future<void> turn(WidgetTester tester, Offset from, double dx) async {
      await tester.timedDragFrom(
        from,
        Offset(dx, 0),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
    }

    Offset onHeader(WidgetTester tester) =>
        tester.getCenter(find.byKey(const ValueKey('page-day'))) +
        const Offset(60, 0);
    Offset onText(WidgetTester tester) =>
        tester.getCenter(find.byType(NoteEditor)) + const Offset(0, 120);

    void keyboardDown() => FocusManager.instance.primaryFocus?.unfocus();

    testWidgets('a drag on the header turns to the tab before and after, in '
        "the row's order, in place, so Back still goes Home", (tester) async {
      await threeTabs(tester);
      expect(openNoteBody(tester), startsWith('Standup notes'));

      await turn(tester, onHeader(tester), 200);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      await turn(tester, onHeader(tester), 200);
      expect(
        openNoteBody(tester),
        startsWith('Call with Arjun'),
        reason: 'the first tab has none before it',
      );

      await turn(tester, onHeader(tester), -200);
      await turn(tester, onHeader(tester), -200);
      expect(openNoteBody(tester), startsWith('Gym plan'));
      await turn(tester, onHeader(tester), -200);
      expect(
        openNoteBody(tester),
        startsWith('Gym plan'),
        reason: 'the last tab has none after it',
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('phone-tab-mon-a'))),
        isSemantics(isSelected: true),
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(find.widgetWithText(NoteRow, 'Call with Arjun'), findsOneWidget);
    });

    testWidgets('with one tab open there is nothing to turn to', (
      tester,
    ) async {
      seed();
      await pump(tester);
      await open(tester, 18);
      await turn(tester, onHeader(tester), 200);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      await turn(tester, onHeader(tester), -200);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expect(find.byType(NoteEditor), findsOneWidget);
    });

    testWidgets('the note follows the finger under a header that stays put, '
        'with the tab coming in beside it, which becomes the page as it was '
        'drawn', (tester) async {
      await threeTabs(tester);
      keyboardDown();
      await tester.pumpAndSettle();
      final left = tester.getTopLeft(header).dx;
      final note = tester.getTopLeft(find.byType(NoteEditor)).dx;
      final drag = await tester.startGesture(onHeader(tester));
      await drag.moveBy(const Offset(30, 0));
      await drag.moveBy(const Offset(70, 0));
      await tester.pump();
      expect(header, findsOneWidget);
      expect(tester.getTopLeft(header).dx, left);
      expect(tester.getTopLeft(find.byType(NoteEditor).first).dx, isNot(note));
      expect(
        tester
            .widgetList<NoteEditor>(find.byType(NoteEditor))
            .map((editor) => editor.initialBody.split('\n').first),
        containsAll(['Standup notes', 'Call with Arjun']),
      );
      final editors = tester
          .stateList<NoteEditorState>(find.byType(NoteEditor))
          .toList();
      expect(editors, hasLength(2));
      await drag.moveBy(const Offset(60, 0));
      await drag.up();
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      expect(
        tester.state<NoteEditorState>(find.byType(NoteEditor)),
        isIn(editors),
        reason: 'the page coming in is kept, not drawn again',
      );
    });

    testWidgets("a turn keeps the week's fill on the day whose tabs these "
        'are, whichever day the note came from', (tester) async {
      await threeTabs(tester);
      final fill = find.byKey(const ValueKey('day-strip-fill'));
      double x(Finder finder) => tester.getCenter(finder).dx;
      await tester.timedDragFrom(
        onHeader(tester),
        const Offset(200, 0),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      expect(x(fill), moreOrLessEquals(x(day(19)), epsilon: 0.5));
      await turn(tester, onHeader(tester), -200);
      await turn(tester, onHeader(tester), -200);
      expect(openNoteBody(tester), startsWith('Gym plan'));
      expect(x(fill), moreOrLessEquals(x(day(19)), epsilon: 0.5));
    });

    testWidgets('the tab row and the header keep their height as the note '
        'turns, and the lit tab follows it', (tester) async {
      await threeTabs(tester);
      final height = tester.getSize(header).height;
      final row = find.byKey(const ValueKey('phone-tabs'));
      final rowHeight = tester.getSize(row).height;
      final drag = await tester.startGesture(onHeader(tester));
      await drag.moveBy(const Offset(40, 0));
      await drag.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(tester.getSize(header).height, height);
      await drag.moveBy(const Offset(60, 0));
      await drag.up();
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      expect(tester.getSize(header).height, height);
      expect(tester.getSize(row).height, rowHeight);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('phone-tab-arjun'))),
        isSemantics(isSelected: true),
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('phone-tab-tue'))),
        isSemantics(isSelected: false),
      );
    });

    testWidgets('a short slow drag springs back on the same tab', (
      tester,
    ) async {
      await threeTabs(tester);
      await tester.timedDragFrom(
        onHeader(tester),
        const Offset(70, 0),
        const Duration(milliseconds: 700),
      );
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expect(find.byType(NoteEditor), findsOneWidget);
    });

    testWidgets("a drag on the note's text never turns the tab, with the "
        'keyboard down, the caret in it or the keyboard up; the header does', (
      tester,
    ) async {
      await threeTabs(tester);
      keyboardDown();
      await tester.pumpAndSettle();
      await turn(tester, onText(tester), 200);
      expect(openNoteBody(tester), startsWith('Standup notes'));

      await tester.tap(find.byType(NoteEditor));
      await tester.pumpAndSettle();
      expect(
        tester.state<NoteEditorState>(find.byType(NoteEditor)).writing,
        isTrue,
      );
      await turn(tester, onText(tester), 200);
      expect(openNoteBody(tester), startsWith('Standup notes'));

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await turn(tester, onText(tester) - const Offset(0, 120), 200);
      expect(openNoteBody(tester), startsWith('Standup notes'));

      await turn(tester, onHeader(tester), 200);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets("on Android too, a drag on the note's text never turns the "
        'tab, and the header does', (tester) async {
      await threeTabs(tester);
      keyboardDown();
      await tester.pumpAndSettle();
      await turn(tester, onText(tester), 200);
      expect(openNoteBody(tester), startsWith('Standup notes'));
      await turn(tester, onHeader(tester), 200);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('a scroll down the note, drifting sideways, never turns', (
      tester,
    ) async {
      await threeTabs(tester);
      keyboardDown();
      await tester.pumpAndSettle();
      await tester.timedDragFrom(
        onText(tester),
        const Offset(150, -200),
        const Duration(milliseconds: 400),
      );
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Standup notes'));
    });

    testWidgets("with the keyboard up, the keyboard's bar fades as a turn "
        'starts, in its own room, and comes back once the turn has sprung '
        'back', (tester) async {
      await threeTabs(tester);
      await tester.tapAt(onText(tester));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('phone-format-bar'));
      expect(bar, findsOneWidget);
      double shown() => tester
          .renderObject<RenderAnimatedOpacity>(
            find.ancestor(of: bar, matching: find.byType(AnimatedOpacity)),
          )
          .opacity
          .value;
      expect(shown(), 1);
      final room = tester.getRect(bar);
      final drag = await tester.startGesture(onHeader(tester));
      await drag.moveBy(const Offset(30, 0));
      await drag.moveBy(const Offset(30, 0));
      await tester.pump();
      expect(tester.getRect(bar), room, reason: 'it fades where it stands');
      await tester.pump(PageTurn.fade ~/ 2);
      expect(shown(), inExclusiveRange(0, 1));
      expect(tester.getRect(bar), room);
      await tester.pump(PageTurn.fade);
      expect(shown(), 0);
      expect(tester.getSize(bar), room.size);
      await drag.moveBy(const Offset(-60, 0));
      await drag.up();
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expect(shown(), 1);
      expect(tester.getRect(bar), room);
    });

    testWidgets("on an iPhone, a drag from the left edge is iOS's back, not "
        'a turn', (tester) async {
      await threeTabs(tester);
      await turn(tester, Offset(4, tester.getCenter(header).dy), 300);
      expect(header, findsNothing);
      expect(find.widgetWithText(NoteRow, 'Call with Arjun'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('a day opened (KAPY-192)', () {
    NoteField field(WidgetTester tester) => tester.widget<NoteField>(
      find.descendant(
        of: find.byType(NoteEditor),
        matching: find.byType(NoteField),
      ),
    );

    void expectDown(WidgetTester tester, String how) {
      expect(field(tester).focusNode.hasFocus, isFalse, reason: how);
      expect(tester.testTextInput.isVisible, isFalse, reason: how);
      expect(
        tester.testTextInput.log.map((call) => call.method),
        isNot(contains('TextInput.show')),
        reason: how,
      );
    }

    for (final putBack in [false, true]) {
      testWidgets(
        '${putBack ? 'with the cursor put back on, ' : ''}a day picked in '
        'the week, and a tab picked, show the day with the keyboard down; a '
        'tap in the text brings it up there',
        (tester) async {
          AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
          if (putBack) store.data['readyToTypeOnOpen.v1'] = true;
          await pump(tester);
          tester.testTextInput.hide();
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();

          tester.testTextInput.log.clear();
          await open(tester, 17);
          expect(header, findsOneWidget);
          expect(find.byKey(const ValueKey('phone-tab-mon-a')), findsOneWidget);
          expect(find.byKey(const ValueKey('phone-tab-mon-b')), findsOneWidget);
          expectDown(tester, 'a day in the week');

          tester.testTextInput.log.clear();
          await tester.tap(find.byKey(const ValueKey('phone-tab-mon-b')));
          await tester.pumpAndSettle();
          expect(openNoteBody(tester), startsWith('Budget'));
          expectDown(tester, 'a tab');

          tester.testTextInput.log.clear();
          await open(tester, 18);
          expect(openNoteBody(tester), startsWith('Standup notes'));
          expectDown(tester, 'another day in the week');

          final driver = NoteDriver(tester);
          const at = 'Standup'.length;
          await tester.tapAt(
            driver.toGlobal(
              driver.caretRect(const TextPosition(offset: at)).center,
            ),
          );
          await tester.pumpAndSettle();
          expect(field(tester).focusNode.hasFocus, isTrue);
          expect(tester.testTextInput.isVisible, isTrue);
          expect(field(tester).controller.selection.isCollapsed, isTrue);
          expect(field(tester).controller.selection.baseOffset, at);
        },
        variant: TargetPlatformVariant({
          TargetPlatform.iOS,
          TargetPlatform.android,
        }),
      );
    }

    testWidgets('a day picked from Go to a day, on an unfolded phone, shows '
        'the day with the keyboard down', (tester) async {
      store.data['readyToTypeOnOpen.v1'] = true;
      await pump(tester, width: 700);
      FocusManager.instance.primaryFocus?.unfocus();
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      tester.testTextInput.log.clear();

      await tester.tap(find.byKey(const ValueKey('page-day')));
      await tester.pumpAndSettle();
      expect(find.text('Go to a day'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('day-month-2025-11-18')));
      await tester.pumpAndSettle();
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expectDown(tester, 'a day from Go to a day');
    });

    testWidgets('a desktop opens on its note ready to type, and a day '
        'picked in the week keeps the caret out of its note, as before', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      await pump(tester, width: 1200);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      expect(field(tester).focusNode.hasFocus, isTrue);

      await pickDay(tester, DateTime(2025, 11, 18));
      expect(openNoteBody(tester), startsWith('Standup notes'));
      expect(field(tester).focusNode.hasFocus, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a phone held sideways, in the desktop layout, opens on its '
        'note with the keyboard down too', (tester) async {
      await pump(tester, width: 844, height: 390);
      expect(find.byType(PhoneNoteHeader), findsNothing);
      expect(openNoteBody(tester), startsWith('Call with Arjun'));
      expect(field(tester).focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('+ on the tab row makes a note to type in, keyboard up', (
      tester,
    ) async {
      await pump(tester);
      await open(tester, 17);
      expectDown(tester, 'a day in the week');

      await tester.tap(find.byKey(const ValueKey('phone-tabs-new')));
      await tester.pumpAndSettle();
      expect(field(tester).focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    });

    testWidgets('a day with nothing on it shows its page with the keyboard '
        'down, and New note on it starts typing', (tester) async {
      await pump(tester);
      tester.testTextInput.log.clear();
      await tester.tap(day(20));
      await tester.pumpAndSettle();
      expect(find.byType(NoteEditor), findsNothing);
      expect(find.text('New note'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      expect(field(tester).focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    });
  });
}

/// A recording into [noteId] that lands only when [finish] completes, as a
/// long one being written out does.
class _LateRecording extends VoiceRecordingController {
  _LateRecording(this.noteId);

  String? noteId;
  final finish = Completer<void>();

  @override
  bool get isRecording => noteId != null;

  @override
  VoiceRecordingSession? get session => switch (noteId) {
    final id? => VoiceRecordingSession(noteId: id),
    null => null,
  };

  @override
  Future<bool> finishRecordingAndFlush({bool discardSilent = false}) =>
      finish.future.then((_) {
        noteId = null;
        notifyListeners();
        return false;
      });
}
