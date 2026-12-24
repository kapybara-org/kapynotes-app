import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/add_to_calendar.dart';
import 'package:kapy_notes/calendar/calendar_agenda.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/core/iconography.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/ui/calendar/add_to_calendar.dart';
import 'package:kapy_notes/ui/calendar/calendar_details.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/phone_calendar.dart';
import 'package:kapy_notes/ui/calendars_pane.dart' show CalendarScope;
import 'package:kapy_notes/ui/reminders/when_picker.dart';
import 'package:kapy_notes/ui/reminders/when_route.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart';
import '../calendar/recording_handoff.dart';
import '../test_fonts.dart';
import 'calendar_harness.dart';

void main() {
  setUpAll(loadTestFonts);

  Finder key(String name) => find.byKey(ValueKey(name));
  final add = key('calendar-details-add-to-calendar');

  /// A source with [accounts] connected and the device's own calendars
  /// [deviceOn].
  Future<CalendarSource> sourceWith(
    WidgetTester tester,
    List<CalendarAccount> accounts, {
    bool deviceOn = false,
  }) async {
    final keychain = MemorySecureStore();
    await tester.runAsync(() => connectAccounts(keychain, accounts));
    final source = fakeSource(
      keychain: keychain,
      store: MemoryLocalStore(),
      now: () => calendarNow,
    );
    source.prefs.deviceCalendarsOn = deviceOn;
    addTearDown(source.dispose);
    return source;
  }

  /// [pick]'s Details as the panel and the page show them, under
  /// [source]'s scope when there is one.
  Future<ActionLog> details(
    WidgetTester tester,
    CalendarPick pick, {
    CalendarSource? source,
    CalendarAgenda? agenda,
  }) async {
    final log = ActionLog();
    final card = SizedBox(
      width: CalendarDetails.width,
      child: CalendarDetails(
        pick: pick,
        agenda: agenda ?? boardAgenda().agenda,
        events: const [],
        source: source,
        actions: log.actions,
        now: calendarNow,
        back: 'Today',
        onBack: () {},
      ),
    );
    await pumpCalendar(
      tester,
      source == null ? card : CalendarScope(source: source, child: card),
    );
    return log;
  }

  testWidgets('a timed task\'s Details offers Add to calendar beside Open in '
      'Tasks, and with nothing connected a Mac offers four calendars', (
    tester,
  ) async {
    final handoff = RecordingHandoff().install();
    await details(tester, const TaskPick('call:Send the deck'));
    expect(add, findsOneWidget);
    expect(find.text(addToCalendarLabel), findsOneWidget);
    expect(
      tester.getTopLeft(add).dx,
      greaterThan(tester.getTopRight(key('calendar-details-open-in-tasks')).dx),
    );

    await tester.tap(add);
    await tester.pumpAndSettle();
    for (final name in [
      'Apple Calendar',
      'Google Calendar',
      'Outlook',
      'Outlook for work',
    ]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    for (var i = 0; i < 4; i++) {
      expect(
        find.descendant(
          of: key('add-to-calendar-$i'),
          matching: find.byType(KapyIcon),
        ),
        findsNothing,
      );
    }
    expect(handoff.opened, isEmpty);
    await tester.tap(find.text('Google Calendar'));
    await tester.pumpAndSettle();
    final (choice, draft) = handoff.opened.single;
    expect(choice, const CalendarChoice(CalendarApp.google));
    expect(draft.title, 'Send the deck');
    expect(draft.start, DateTime(2026, 12, 10, 12));
    expect(draft.end, DateTime(2026, 12, 10, 12, 30));
    expect(draft.from, 'From “Call with Arjun” in Kapy Notes');
  }, variant: onMac);

  testWidgets('a click outside closes the choice and nothing opens', (
    tester,
  ) async {
    final handoff = RecordingHandoff().install();
    await details(tester, const TaskPick('call:Send the deck'));
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(1400, 880));
    await tester.pumpAndSettle();
    expect(find.text('Google Calendar'), findsNothing);
    expect(handoff.opened, isEmpty);
  }, variant: onMac);

  testWidgets('a note with a time offers it under Open note, handing over '
      'its name', (tester) async {
    final handoff = RecordingHandoff().install();
    final source = await sourceWith(tester, [googleAccount()]);
    await details(tester, const NotePick('quote'), source: source);
    await tester.tap(add);
    await tester.pumpAndSettle();
    final (choice, draft) = handoff.opened.single;
    expect(
      choice,
      const CalendarChoice(CalendarApp.google, account: 'sam@rivera.studio'),
    );
    expect(draft.title, 'Quote for the deck');
    expect(draft.start, DateTime(2026, 12, 10, 16));
    expect(draft.from, 'From “Quote for the deck” in Kapy Notes');
  }, variant: onMac);

  testWidgets('a repeating task\'s Details offers Add once to calendar, and '
      'one that doesn\'t repeat Add to calendar', (tester) async {
    RecordingHandoff().install();
    final call = agendaNote(
      'call',
      'Call with Arjun\nSend the deck',
      DateTime(2026, 12, 9, 15),
    );
    final item = agendaItem(call, 'Send the deck');
    final daily = TaskItem(
      entry: item.entry.copyWith(
        time: Stamped(TaskTime(calendarToday, 720, alert: false), 1),
        repeat: Stamped(
          TaskRepeat(every: RepeatEvery.day, start: calendarToday),
          1,
        ),
      ),
      note: item.note,
      words: item.words,
      line: item.line,
    );
    await details(
      tester,
      TaskPick(daily.entry.id),
      agenda: agendaOf(
        open: [daily],
        notes: [call],
        times: FakeCalendarTimes(
          tasks: {
            'Send the deck': (day: calendarToday, minute: 720, alert: false),
          },
        ),
      ),
    );
    expect(
      find.descendant(of: add, matching: find.text(addOnceToCalendarLabel)),
      findsOneWidget,
    );
    await details(tester, const TaskPick('call:Send the deck'));
    expect(
      find.descendant(of: add, matching: find.text(addToCalendarLabel)),
      findsOneWidget,
    );
  }, variant: onMac);

  testWidgets('a task or note with no time, or a task done, has no Add to '
      'calendar', (tester) async {
    RecordingHandoff().install();
    await details(tester, const TaskPick('call:Book the train'));
    expect(key('calendar-details-open-in-tasks'), findsOneWidget);
    expect(add, findsNothing);
    await details(tester, const NotePick('call'));
    expect(key('calendar-details-open-note'), findsOneWidget);
    expect(add, findsNothing);
    final agenda = boardAgenda(
      times: FakeCalendarTimes(
        tasks: {
          'Move the notes into the release page': (
            day: calendarToday,
            minute: 540,
            alert: false,
          ),
        },
      ),
    ).agenda;
    final ticked = agenda
        .tasksOn(calendarToday)
        .firstWhere((task) => task.done);
    expect(ticked.time, isNotNull);
    await details(tester, TaskPick(ticked.id), agenda: agenda);
    expect(key('calendar-details-open-in-tasks'), findsOneWidget);
    expect(add, findsNothing);
  }, variant: onMac);

  testWidgets('the one calendar connected opens straight away, with no '
      'choice', (tester) async {
    final handoff = RecordingHandoff().install();
    final source = await sourceWith(tester, const [], deviceOn: true);
    await details(tester, const TaskPick('call:Send the deck'), source: source);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('Google Calendar'), findsNothing);
    expect(handoff.opened.single.$1, const CalendarChoice(CalendarApp.device));
  }, variant: onMac);

  testWidgets('with several connected, only those are offered, the device\'s '
      'own first, and an Outlook at a work address as both Outlooks', (
    tester,
  ) async {
    final handoff = RecordingHandoff().install();
    final source = await sourceWith(tester, [
      googleAccount(),
      outlookAccount,
    ], deviceOn: true);
    await details(tester, const TaskPick('call:Send the deck'), source: source);
    await tester.tap(add);
    await tester.pumpAndSettle();
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(y('Apple Calendar'), lessThan(y('Google Calendar')));
    expect(y('Google Calendar'), lessThan(y('Outlook for work')));
    expect(y('Outlook for work'), lessThan(y('Outlook')));
    await tester.tap(find.text('Outlook for work'));
    await tester.pumpAndSettle();
    expect(
      handoff.opened.single.$1,
      const CalendarChoice(CalendarApp.outlookWork, account: 'sam@acme.com'),
    );
  }, variant: onMac);

  testWidgets('on Linux the choice has Google Calendar and both Outlooks, '
      'and no device calendar', (tester) async {
    RecordingHandoff(canAdd: false).install();
    await details(tester, const TaskPick('call:Send the deck'));
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('Apple Calendar'), findsNothing);
    expect(find.text('Google Calendar'), findsOneWidget);
    expect(find.text('Outlook'), findsOneWidget);
    expect(find.text('Outlook for work'), findsOneWidget);
  }, variant: onLinux);

  testWidgets('a calendar that doesn\'t open says so', (tester) async {
    RecordingHandoff(opens: false).install();
    final source = await sourceWith(tester, const [], deviceOn: true);
    await details(tester, const TaskPick('call:Send the deck'), source: source);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text(addToCalendarFailed), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }, variant: onMac);

  testWidgets('on a phone, Details\' sheet offers it and the choice is a '
      'sheet, the phone\'s own calendar first', (tester) async {
    final handoff = RecordingHandoff().install();
    final log = ActionLog();
    await pumpCalendar(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => showCalendarDetails(
              context,
              pick: const TaskPick('call:Send the deck'),
              agenda: boardAgenda().agenda,
              events: const [],
              source: null,
              actions: log.actions,
              now: () => calendarNow,
            ),
            child: const Text('open'),
          ),
        ),
      ),
      size: const Size(390, 844),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(add, findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    final phone = defaultTargetPlatform == TargetPlatform.android
        ? "This phone's calendar"
        : 'Apple Calendar';
    expect(find.text(addToCalendarLabel), findsWidgets);
    expect(
      tester.getTopLeft(find.text(phone)).dy,
      lessThan(tester.getTopLeft(find.text('Google Calendar')).dy),
    );
    await tester.tap(find.text(phone));
    await tester.pumpAndSettle();
    expect(handoff.opened.single.$1, const CalendarChoice(CalendarApp.device));
  }, variant: onPhones);

  group('a note\'s When', () {
    final day = DateTime(2026, 12, 10);
    final draft = CalendarDraft(
      title: 'Quote for the deck',
      day: day,
      minute: 960,
      noteName: 'Quote for the deck',
      sourceId: 'quote',
    );

    Future<void> openWhen(
      WidgetTester tester, {
      ({DateTime day, int minute, bool alert})? current,
    }) async {
      RegionTime.current.value = const RegionTime(use24Hour: true);
      addTearDown(() => RegionTime.current.value = const RegionTime());
      await pumpCalendar(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showWhen(
                context,
                kind: WhenFor.note,
                now: () => calendarNow,
                noteDay: day,
                current: current,
                calendarDraft: current == null ? null : draft,
                onSave: (_) {},
                onRemove: () {},
              ),
              child: const Text('open'),
            ),
          ),
        ),
        size: AppPlatform.hasPointer
            ? const Size(1440, 900)
            : const Size(390, 844),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'with a time, a quiet Add to calendar over Remove and Save '
      'closes When and hands over the saved time',
      (tester) async {
        final handoff = RecordingHandoff().install();
        await openWhen(tester, current: (day: day, minute: 960, alert: true));
        final button = key('when-add-to-calendar');
        expect(button, findsOneWidget);
        expect(
          tester.getBottomLeft(button).dy,
          lessThanOrEqualTo(tester.getTopLeft(key('when-save')).dy),
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(key('when-save'), findsNothing);
        await tester.tap(find.text('Google Calendar'));
        await tester.pumpAndSettle();
        expect(handoff.opened.single.$2, draft);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      }),
    );

    testWidgets(
      'a change not saved yet hides it, and putting the time back shows it '
      'again',
      (tester) async {
        RecordingHandoff().install();
        await openWhen(tester, current: (day: day, minute: 960, alert: true));
        final button = key('when-add-to-calendar');
        expect(button, findsOneWidget);
        await tester.tap(find.text('Tomorrow'));
        await tester.pumpAndSettle();
        expect(button, findsNothing);
        await tester.tap(find.text('Today'));
        await tester.pumpAndSettle();
        expect(button, findsOneWidget);
        await tester.tap(key('when-remind'));
        await tester.pumpAndSettle();
        expect(button, findsNothing);
        await tester.tap(key('when-remind'));
        await tester.pumpAndSettle();
        expect(button, findsOneWidget);
        await tester.tap(find.text('18:00'));
        await tester.pumpAndSettle();
        expect(button, findsNothing);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      }),
    );

    testWidgets(
      'with no time yet there is none',
      (tester) async {
        RecordingHandoff().install();
        await openWhen(tester);
        expect(key('when-save'), findsOneWidget);
        expect(key('when-add-to-calendar'), findsNothing);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      }),
    );

    testWidgets('a task\'s When has none: its Details carry it', (
      tester,
    ) async {
      await pumpCalendar(
        tester,
        WhenPicker(
          kind: WhenFor.task,
          now: () => calendarNow,
          current: (day: day, minute: 960, alert: false),
          onSave: (_) {},
          askPermission: () {},
          onRemove: () {},
        ),
      );
      expect(key('when-remove'), findsOneWidget);
      expect(key('when-add-to-calendar'), findsNothing);
    }, variant: onMac);
  });

  group('goldens', () {
    for (final brightness in Brightness.values) {
      final name = brightness.name;
      testWidgets('a timed task\'s Details with the choice open, $name', (
        tester,
      ) async {
        RecordingHandoff().install();
        final log = ActionLog();
        await pumpCalendar(
          tester,
          Padding(
            padding: const EdgeInsets.all(24),
            child: SizedBox(
              width: CalendarDetails.width,
              child: CalendarDetails(
                pick: const TaskPick('call:Send the deck'),
                agenda: boardAgenda().agenda,
                events: const [],
                source: null,
                actions: log.actions,
                now: calendarNow,
                back: 'Today',
                onBack: () {},
              ),
            ),
          ),
          brightness: brightness,
          size: const Size(480, 420),
        );
        await tester.tap(add);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/add_to_calendar_details_macos_$name.png'),
        );
      }, variant: onMac);
    }

    testWidgets('a phone\'s choice over a task\'s Details, dark', (
      tester,
    ) async {
      RecordingHandoff().install();
      final log = ActionLog();
      await pumpCalendar(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showCalendarDetails(
                context,
                pick: const TaskPick('call:Send the deck'),
                agenda: boardAgenda().agenda,
                events: const [],
                source: null,
                actions: log.actions,
                now: () => calendarNow,
              ),
              child: const Text('open'),
            ),
          ),
        ),
        size: const Size(390, 844),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/add_to_calendar_details_phone_dark.png'),
      );
      await tester.tap(add);
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/add_to_calendar_choice_phone_dark.png'),
      );
    }, variant: onIPhone);

    for (final (platform, size, file) in [
      (TargetPlatform.macOS, const Size(480, 520), 'macos'),
      (TargetPlatform.iOS, const Size(390, 844), 'phone'),
    ]) {
      testWidgets('a note\'s When with a time, $file, dark', (tester) async {
        RecordingHandoff().install();
        RegionTime.current.value = const RegionTime(use24Hour: true);
        addTearDown(() => RegionTime.current.value = const RegionTime());
        final day = DateTime(2026, 12, 10);
        await pumpCalendar(
          tester,
          Builder(
            builder: (context) => Align(
              alignment: Alignment.topLeft,
              child: TextButton(
                onPressed: () => showWhen(
                  context,
                  kind: WhenFor.note,
                  now: () => calendarNow,
                  noteDay: day,
                  current: (day: day, minute: 960, alert: true),
                  calendarDraft: CalendarDraft(
                    title: 'Quote for the deck',
                    day: day,
                    minute: 960,
                    noteName: 'Quote for the deck',
                    sourceId: 'quote',
                  ),
                  onSave: (_) {},
                  onRemove: () {},
                ),
                child: const Text('open'),
              ),
            ),
          ),
          size: size,
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/add_to_calendar_when_${file}_dark.png'),
        );
      }, variant: TargetPlatformVariant.only(platform));
    }
  });
}
